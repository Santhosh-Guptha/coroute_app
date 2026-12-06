
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/geo_service.dart';
import '../../data/services/saved_places_store.dart';
import '../../domain/commute/saved_places.dart';
import '../../domain/ride/ride_kind.dart';
import '../diagnostics/pre_ride_compat_gate.dart';
import '../garage/complete_bike_sheet.dart';
import '../home/ride_start_view.dart' show RideStartView;
import '../home_trips_v362/ht_widgets_v362.dart';
import '../map_picker/map_picker_screen.dart';
import '../ride_ready/ride_ready_screen.dart'; // v3.62 fix C

part 'commute_v362.dart';

/// v3.57.7 daily commute (design board 3): saved places with a one-tap Start. Ridden alone and quietly: no group
/// alerts; crash detection, SOS and emergency texts ride along as in every ride. The places stay on this phone.
class CommuteScreen extends StatefulWidget {
  const CommuteScreen({super.key});

  @override
  State<CommuteScreen> createState() => _CommuteScreenState();
}

class _CommuteScreenState extends State<CommuteScreen> {
  double? _lat, _lng;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    Geolocator.getLastKnownPosition().then((p) {
      if (p != null && mounted) {
        setState(() {
          _lat = p.latitude;
          _lng = p.longitude;
        });
      }
    }).catchError((Object _) {});
  }

  String get _greeting {
    final h = DateTime.now().hour;
    return h < 12 ? 'Good morning' : (h < 17 ? 'Good afternoon' : 'Good evening');
  }

  static IconData iconOf(SavedPlaceKind k) => switch (k) {
        SavedPlaceKind.home => Icons.home_rounded,
        SavedPlaceKind.office => Icons.work_outline_rounded,
        SavedPlaceKind.gym => Icons.fitness_center_rounded,
        SavedPlaceKind.other => Icons.place_rounded,
      };

  double? _distance(SavedPlace p) => _lat == null ? null : SavedPlaces.distanceM(_lat!, _lng!, p.lat, p.lng);

  Future<void> _start(SavedPlace p) async {
    if (_starting) return;
    final auth = context.read<AuthService>();
    // v3.62 fix C: one "Ready to ride" screen with redesignV362 on; off, the old two gates unchanged.
    final gate = await RideReadyGate.run(context, legacy: () async {
      if (!await PreRideCompatGate.ensure(context)) return BikeGateResult.cancelled;
      if (!mounted) return BikeGateResult.cancelled;
      return BikeGate.ensureReady(context, pillionAccount: auth.isPillion, allowPillion: false);
    });
    if (gate == BikeGateResult.cancelled || !mounted) return;
    setState(() => _starting = true);
    final convoys = context.read<ConvoyService>();
    convoys.setCommuteArrivalPlace(p.tellOnArrival ? p.label : null);
    try {
      await convoys.createConvoy(
        name: 'Commute to ${p.label}',
        creatorId: auth.currentUserId ?? '',
        creatorName: auth.currentUserName ?? 'Rider',
        startPoint: '',
        destination: p.address.isNotEmpty ? p.address : p.label,
        destLat: p.lat,
        destLng: p.lng,
        vehicleType: auth.vehicleType ?? 'Motorcycle',
        vehicleNo: auth.vehicleNo ?? '',
        phone: auth.phone ?? '',
        startMode: 'now',
        rideKind: RideKind.commute,
      );
      HapticFeedback.mediumImpact();
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (!mounted) return;
      setState(() => _starting = false);
      if (e is! ApiException || e.isOffline) {
        // No data: crash detection and SOS by text on this phone (the offline solo ride).
        await RideStartView.startOfflineSolo(context);
      } else {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.isServerBusy ? ApiException.serverBusyMessage : e.message)));
      }
    }
  }

  Future<void> _edit([SavedPlace? place]) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SavedPlaceSheet(place: place),
    );
  }

  bool _isReturnFromHere(SavedPlace p, List<SavedPlace> places) =>
      places.any((x) => x.id != p.id && (_distance(x) ?? double.infinity) <= SavedPlaces.hereM);

  @override
  Widget build(BuildContext context) {
    if (htV362On(context)) return buildV362(context);
    final store = context.watch<SavedPlacesStore>();
    final places = store.places;
    final first = SavedPlaces.suggest(places, DateTime.now(), lat: _lat, lng: _lng);
    final rest = SavedPlaces.ordered(places, first: first).skip(first == null ? 0 : 1).toList();
    final name = (context.read<AuthService>().currentUserName ?? '').split(' ').first;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
            child: DsScreenHeader(title: 'Where to today?', subtitle: name.isEmpty ? _greeting : '$_greeting, $name', onBack: () => Navigator.of(context).maybePop()),
          ),
          Expanded(
            child: !store.loaded
                ? const Padding(padding: EdgeInsets.all(16), child: SkeletonRows(count: 4))
                : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (first != null) _featured(first, isReturn: _isReturnFromHere(first, places)) else _emptyCard(),
                    for (final p in rest) ...[const SizedBox(height: 10), _row(p, isReturn: _isReturnFromHere(p, places))],
                    const SizedBox(height: 12),
                    if (places.length < SavedPlaces.maxPlaces)
                      OutlinedButton.icon(
                        key: const Key('commute_add_place'),
                        onPressed: () => _edit(),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Save a place'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      ),
                  ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Text('Solo and quiet: no group alerts. Crash detection and SOS stay on.', style: AppText.caption, textAlign: TextAlign.center),
          ),
        ]),
      ),
    );
  }

  Widget _emptyCard() => DsCard(
        tinted: true,
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Save Office or Home once', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Then start your daily ride with one tap, with crash detection on.', style: AppText.label),
          const SizedBox(height: 12),
          DsButton(label: 'Save a place', icon: Icons.add_location_alt_rounded, height: 52, onPressed: () => _edit()),
        ]),
      );

  Widget _featured(SavedPlace p, {bool isReturn = false}) {
    final d = _distance(p);
    final sub = [
      if (isReturn) 'Return trip',
      if (p.address.isNotEmpty) p.address,
      if (d != null) SavedPlaces.distanceLabel(d),
      if (d != null) 'about ${SavedPlaces.etaMinutes(d)} min',
    ].join(' · ');
    return Container(
      key: ValueKey('commute_featured_${p.id}'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppTheme.primary, borderRadius: BorderRadius.circular(22)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: AppTheme.onPrimary.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(14)),
            child: Icon(iconOf(p.kind), color: AppTheme.onPrimary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.label, style: AppText.title.copyWith(color: AppTheme.onPrimary)),
              if (sub.isNotEmpty) Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(color: AppTheme.onPrimary.withValues(alpha: 0.9))),
            ]),
          ),
          IconButton(tooltip: 'Edit ${p.label}', onPressed: () => _edit(p), icon: Icon(Icons.edit_outlined, color: AppTheme.onPrimary)),
        ]),
        if (p.usualMinute != null) ...[
          const SizedBox(height: 8),
          Text('Usual time ${SavedPlaces.timeLabel(p.usualMinute!)}${p.remind ? ' · reminder on weekdays' : ''}', style: AppText.label.copyWith(color: AppTheme.onPrimary.withValues(alpha: 0.9))),
        ],
        const SizedBox(height: 12),
        SizedBox(
          height: 56,
          child: FilledButton.icon(
            key: const Key('commute_start_featured'),
            onPressed: _starting ? null : () => _start(p),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.onPrimary, foregroundColor: AppTheme.primary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            icon: _starting ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.play_arrow_rounded),
            label: Text('Start to ${p.label}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
        ),
      ]),
    );
  }

  Widget _row(SavedPlace p, {bool isReturn = false}) {
    final d = _distance(p);
    final sub = [
      if (isReturn) 'Return trip',
      if (p.address.isNotEmpty) p.address,
      if (d != null) SavedPlaces.distanceLabel(d),
    ].join(' · ');
    return DsCard(
      key: ValueKey('commute_place_${p.id}'),
      onTap: () => _edit(p),
      semanticsLabel: '${p.label}. $sub. Edit',
      padding: const EdgeInsets.all(14),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: AppTheme.soft, borderRadius: BorderRadius.circular(12)),
          child: Icon(iconOf(p.kind), color: AppTheme.text),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.label, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
            if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label),
          ]),
        ),
        OutlinedButton(
          onPressed: _starting ? null : () => _start(p),
          style: OutlinedButton.styleFrom(minimumSize: const Size(72, 48)),
          child: const Text('Start'),
        ),
      ]),
    );
  }
}

/// Add / edit a saved place: name, kind, the place on the map, usual time and the weekday reminder.
class SavedPlaceSheet extends StatefulWidget {
  final SavedPlace? place;
  const SavedPlaceSheet({super.key, this.place});

  @override
  State<SavedPlaceSheet> createState() => _SavedPlaceSheetState();
}

class _SavedPlaceSheetState extends State<SavedPlaceSheet> {
  late final TextEditingController _label = TextEditingController(text: widget.place?.label ?? '');
  late SavedPlaceKind _kind = widget.place?.kind ?? SavedPlaceKind.office;
  PickedPlace? _where;
  int? _usual;
  bool _remind = false;
  bool _tellOnArrival = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final p = widget.place;
    if (p != null) {
      _where = PickedPlace(lat: p.lat, lng: p.lng, name: p.address);
      _usual = p.usualMinute;
      _remind = p.remind;
      _tellOnArrival = p.tellOnArrival;
    }
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  static String kindLabel(SavedPlaceKind k) => switch (k) {
        SavedPlaceKind.home => 'Home',
        SavedPlaceKind.office => 'Office',
        SavedPlaceKind.gym => 'Gym',
        SavedPlaceKind.other => 'Other',
      };

  Future<void> _pick() async {
    final p = await MapPickerScreen.pick(context, title: _label.text.trim().isEmpty ? 'Saved place' : _label.text.trim(), initial: _where);
    if (p != null && mounted) setState(() => _where = p);
  }

  Future<void> _pickTime() async {
    final u = _usual ?? 9 * 60;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: u ~/ 60, minute: u % 60));
    if (t != null && mounted) setState(() => _usual = t.hour * 60 + t.minute);
  }

  Future<void> _save() async {
    final w = _where;
    final store = context.read<SavedPlacesStore>();
    final place = SavedPlace(
      id: widget.place?.id ?? 'p${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
      label: _label.text.trim(),
      kind: _kind,
      lat: w?.lat ?? 0,
      lng: w?.lng ?? 0,
      address: w?.name ?? '',
      usualMinute: _usual,
      remind: _remind && _usual != null,
      tellOnArrival: _tellOnArrival,
    );
    final err = await store.put(place);
    if (!mounted) return;
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final p = widget.place;
    if (p == null) return;
    await context.read<SavedPlacesStore>().remove(p.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final w = _where;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(widget.place == null ? 'Save a place' : 'Edit ${widget.place!.label}', style: AppText.title),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in SavedPlaceKind.values)
              ChoiceChip(
                label: Text(kindLabel(k)),
                selected: _kind == k,
                onSelected: (_) => setState(() {
                  final wasDefault = _label.text.trim().isEmpty || SavedPlaceKind.values.any((x) => kindLabel(x) == _label.text.trim());
                  _kind = k;
                  if (wasDefault && k != SavedPlaceKind.other) _label.text = kindLabel(k);
                }),
              ),
          ]),
          const SizedBox(height: 12),
          TextField(controller: _label, maxLength: 30, decoration: const InputDecoration(labelText: 'Name', hintText: 'Office')),
          DsCard(
            onTap: _pick,
            semanticsLabel: w == null ? 'Pick the place on the map' : 'Place: ${w.name}. Change',
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Icon(Icons.place_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(w == null ? 'Pick the place on the map' : (w.name.isEmpty ? 'Place picked' : w.name), style: AppText.body)),
              Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
            ]),
          ),
          const SizedBox(height: 8),
          DsCard(
            onTap: _pickTime,
            semanticsLabel: 'Usual time: ${_usual == null ? 'not set' : SavedPlaces.timeLabel(_usual!)}',
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Icon(Icons.schedule_rounded, color: AppTheme.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(_usual == null ? 'Usual time (optional)' : 'Usual time ${SavedPlaces.timeLabel(_usual!)}', style: AppText.body)),
              if (_usual != null) IconButton(tooltip: 'Clear the time', onPressed: () => setState(() {
                    _usual = null;
                    _remind = false;
                  }), icon: const Icon(Icons.close_rounded)),
            ]),
          ),
          DsSwitchRow(
            label: 'Remind me on weekdays',
            subtitle: _usual == null ? 'Set a usual time first.' : '10 minutes before ${SavedPlaces.timeLabel(_usual!)}, Monday to Friday.',
            value: _remind && _usual != null,
            divider: true,
            onChanged: _usual == null ? null : (v) => setState(() => _remind = v),
          ),
          DsSwitchRow(
            label: 'Text contact on arrival',
            subtitle: 'Offers a prefilled "Reached safely" message to your emergency contact when you arrive.',
            value: _tellOnArrival,
            divider: false,
            onChanged: (v) => setState(() => _tellOnArrival = v),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: AppText.label.copyWith(color: AppTheme.sos))),
          DsButton(label: 'Save', icon: Icons.check_rounded, height: 52, onPressed: _save),
          if (widget.place != null)
            TextButton(onPressed: _delete, style: TextButton.styleFrom(foregroundColor: AppTheme.sos, minimumSize: const Size.fromHeight(48)), child: const Text('Remove this place')),
        ]),
      ),
    );
  }
}
