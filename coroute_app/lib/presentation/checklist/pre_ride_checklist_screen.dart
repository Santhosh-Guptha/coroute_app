import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/permissions_service.dart';
import '../../data/services/safety_native.dart';
import '../../data/services/settings_service.dart';
import '../../data/services/trip_plans_service.dart';
import '../../domain/expenses/pre_ride_checklist.dart';
import '../../domain/trips/trip_checklist.dart' as tc;
import '../../domain/trips/trip_plan.dart';
import '../account/edit_profile_screen.dart';
import '../home/ride_start_view.dart' show RideStartView;
import '../safety/oem_battery_guide.dart';
import '../trips/trip_checklist_screens.dart';
import '../widgets/pre_ride_checklist_sheet.dart' as sheet_legacy show AutoCheck, PreRideChecklist;

/// v3.63 + U3 unified pre-ride checklist (documents, bike, gear, phone and safety, plus optional trip list).
///
/// Optional and never blocks a ride start. Ticks are kept on the phone for one ride (18 h);
/// auto-ticks (Emergency contact, Medical ID) sync from the rider's profile.
/// When [tripId] is provided, displays & updates the trip's checklist alongside personal setup.
/// When [beforeRide] is true, shows live device/permission checks and a "Start the ride" button.
class PreRideChecklistScreen extends StatefulWidget {
  const PreRideChecklistScreen({
    super.key,
    this.openSafetySetup,
    this.userKey = '',
    this.tripId,
    this.beforeRide = false,
    this.initialAutoChecks,
  });

  final VoidCallback? openSafetySetup;

  /// Per rider on a shared phone (the signed-in user id); '' = this phone.
  final String userKey;

  /// Optional planned trip id for shared trip checklist & readiness sync.
  final String? tripId;

  /// True when opened right before starting/joining a ride.
  final bool beforeRide;

  /// Optional precomputed device checks (from [PreRideChecklistSheet.show]).
  final List<sheet_legacy.AutoCheck>? initialAutoChecks;

  static Future<bool?> open(
    BuildContext context, {
    VoidCallback? openSafetySetup,
    String userKey = '',
    String? tripId,
    bool beforeRide = false,
    List<sheet_legacy.AutoCheck>? initialAutoChecks,
  }) {
    return Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PreRideChecklistScreen(
          openSafetySetup: openSafetySetup,
          userKey: userKey,
          tripId: tripId,
          beforeRide: beforeRide,
          initialAutoChecks: initialAutoChecks,
        ),
      ),
    );
  }

  @override
  State<PreRideChecklistScreen> createState() => _PreRideChecklistScreenState();
}

class ChecklistStore {
  static String keyFor(String userKey) => 'pre_ride_checklist_v1${userKey.isEmpty ? '' : '_$userKey'}';

  static Future<PreRideChecklist> load(String userKey) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(keyFor(userKey));
      return PreRideChecklist.fromJson(raw == null ? null : jsonDecode(raw), nowMs: DateTime.now().millisecondsSinceEpoch);
    } catch (_) {
      return PreRideChecklist();
    }
  }

  static Future<void> save(String userKey, PreRideChecklist c) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(keyFor(userKey), jsonEncode(c.toJson(DateTime.now().millisecondsSinceEpoch)));
    } catch (_) {/* best effort */}
  }
}

class _PreRideChecklistScreenState extends State<PreRideChecklistScreen> with WidgetsBindingObserver {
  PreRideChecklist? _list;
  List<sheet_legacy.AutoCheck> _autoChecks = const [];
  bool _editing = false;
  bool _skip24h = false;
  bool _tripAutoSynced = false;
  final TextEditingController _add = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoChecks = List.of(widget.initialAutoChecks ?? const []);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _add.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.beforeRide && _autoChecks.isNotEmpty) {
      _loadDeviceChecks();
    }
  }

  Future<void> _init() async {
    var loaded = await ChecklistStore.load(widget.userKey);
    // Migrate saved local ticks from default storage when a user-scoped list is empty.
    if (widget.userKey.isNotEmpty && loaded.done.isEmpty) {
      final legacy = await ChecklistStore.load('');
      if (legacy.done.isNotEmpty || legacy.hidden.isNotEmpty) {
        loaded.done.addAll(legacy.done);
        loaded.hidden.addAll(legacy.hidden);
        await ChecklistStore.save(widget.userKey, loaded);
      }
    }
    if (!mounted) return;
    _syncLocalAutoTicks(loaded);
    setState(() => _list = loaded);
    if (widget.beforeRide && _autoChecks.isEmpty) {
      await _loadDeviceChecks();
    }
    if (widget.tripId != null) {
      await _syncTripChecklist(loaded);
    }
  }

  void _syncLocalAutoTicks(PreRideChecklist list) {
    try {
      final auth = Provider.of<AuthService?>(context, listen: false);
      if (auth == null) return;
      final hasContact = (auth.emergencyContact ?? '').trim().isNotEmpty;
      final hasMedical = auth.bloodGroup.trim().isNotEmpty ||
          auth.medicalNotes.trim().isNotEmpty ||
          auth.allergies.trim().isNotEmpty;
      if (hasContact) list.done.add('contacts');
      if (hasMedical) list.done.add('medical');
    } catch (_) {}
  }

  Future<void> _loadDeviceChecks() async {
    try {
      final convoys = Provider.of<ConvoyService?>(context, listen: false);
      final auth = Provider.of<AuthService?>(context, listen: false);
      final settings = Provider.of<SettingsService?>(context, listen: false);
      final permissions = await PermissionsService.status();
      var manufacturer = '';
      var brand = '';
      try {
        final info = await SafetyNative.deviceInfo();
        manufacturer = info.manufacturer;
        brand = info.brand;
      } catch (_) {}
      if (!mounted) return;
      final checks = sheet_legacy.PreRideChecklist.checksFrom(
        permissions: permissions,
        batteryLevel: convoys?.currentBatteryLevel,
        isCharging: convoys?.isCharging ?? false,
        hasEmergencyContact: auth == null ? null : (auth.emergencyContact ?? '').trim().isNotEmpty,
        manufacturer: manufacturer,
        brand: brand,
        oemGuideSeen: settings?.oemGuideSeen ?? true,
      );
      if (mounted) setState(() => _autoChecks = checks);
    } catch (_) {}
  }

  Future<void> _syncTripChecklist(PreRideChecklist localList) async {
    if (_tripAutoSynced || widget.tripId == null) return;
    _tripAutoSynced = true;
    try {
      final svc = Provider.of<TripPlansService?>(context, listen: false);
      final d = svc?.detail(widget.tripId!);
      final auth = Provider.of<AuthService?>(context, listen: false);
      if (svc == null || d == null || d.checklist.isEmpty) return;
      final updates = <String, bool>{};
      if (auth != null) {
        final auto = tc.TripChecklist.autoTicks(
          d.checklist,
          hasContact: (auth.emergencyContact ?? '').trim().isNotEmpty,
          hasMedical: auth.bloodGroup.trim().isNotEmpty || auth.medicalNotes.trim().isNotEmpty,
        );
        for (final id in auto) {
          if (d.myChecks[id] != true) updates[id] = true;
        }
      }
      // Migrate matching personal saved ticks into the trip's checklist once.
      for (final item in d.checklist) {
        if (d.myChecks[item.id] == true) continue;
        final lower = item.text.toLowerCase();
        if (localList.done.contains(item.id) ||
            localList.items.any((l) => localList.done.contains(l.id) && l.label.toLowerCase() == lower)) {
          updates[item.id] = true;
        }
      }
      if (updates.isNotEmpty) await svc.setChecks(widget.tripId!, updates);
    } catch (_) {}
  }

  Future<void> _fixAutoCheck(int index) async {
    final c = _autoChecks[index];
    final fix = c.fix;
    if (fix == null) return;
    bool ok;
    if (fix == 'profile') {
      await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const EditProfileScreen()));
      if (!mounted) return;
      final auth = Provider.of<AuthService?>(context, listen: false);
      ok = (auth?.emergencyContact ?? '').trim().isNotEmpty;
    } else if (fix == 'oemGuide') {
      await OemBatteryGuide.show(context);
      ok = true;
    } else {
      ok = await PermissionsService.request(fix);
    }
    if (!mounted) return;
    setState(() {
      _autoChecks[index] = c.withOk(ok);
      if (_list != null) _syncLocalAutoTicks(_list!);
    });
  }

  void _change(void Function(PreRideChecklist c) fn) {
    final c = _list;
    if (c == null) return;
    setState(() => fn(c));
    ChecklistStore.save(widget.userKey, c);
  }

  @override
  Widget build(BuildContext context) {
    final c = _list;
    TripPlansService? tripSvc;
    TripDetail? tripDetail;
    if (widget.tripId != null) {
      try {
        tripSvc = context.watch<TripPlansService?>();
        tripDetail = tripSvc?.detail(widget.tripId!);
      } catch (_) {}
    }
    final tripItems = tripDetail?.checklist ?? const <tc.ChecklistItem>[];
    final tripChecks = tripDetail?.myChecks ?? const <String, bool>{};
    final hasTripChecklist = widget.tripId != null && tripItems.isNotEmpty;
    final isHost = tripDetail?.summary.isHostish == true;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: Text(tripDetail?.summary.name ?? 'Before you ride'),
        actions: [
          if (hasTripChecklist && isHost && tripSvc != null)
            TextButton(
              key: const Key('checklist_edit_trip'),
              onPressed: () => TripChecklistEditScreen.open(context, widget.tripId!),
              child: const Text('Edit trip list'),
            )
          else if (!hasTripChecklist)
            TextButton(
              key: const Key('checklist_edit'),
              onPressed: () => setState(() => _editing = !_editing),
              child: Text(_editing ? 'Done' : 'Edit list'),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: c == null
            ? const Padding(padding: EdgeInsets.all(16), child: SkeletonRows(count: 4))
            : ListView(
                padding: EdgeInsets.fromLTRB(16, 12, 16, widget.beforeRide ? 96 : 32),
                children: [
                  if (_autoChecks.isNotEmpty) ...[
                    DsSectionHeader('Phone readiness'),
                    const SizedBox(height: 6),
                    for (var i = 0; i < _autoChecks.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: DsCard(
                          warning: !_autoChecks[i].ok && !_autoChecks[i].infoOnly,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          child: Row(children: [
                            Icon(
                              _autoChecks[i].ok
                                  ? Icons.check_circle_rounded
                                  : (_autoChecks[i].infoOnly ? Icons.info_outline_rounded : Icons.warning_amber_rounded),
                              color: _autoChecks[i].ok
                                  ? AppTheme.success
                                  : (_autoChecks[i].infoOnly ? AppTheme.muted : AppTheme.warnText),
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(_autoChecks[i].title, style: AppText.label),
                                Text(
                                  _autoChecks[i].ok ? _autoChecks[i].okText : _autoChecks[i].problemText,
                                  style: AppText.caption.copyWith(color: AppTheme.text2),
                                ),
                              ]),
                            ),
                            if (!_autoChecks[i].ok && _autoChecks[i].fix != null)
                              TextButton(onPressed: () => _fixAutoCheck(i), child: const Text('Fix')),
                          ]),
                        ),
                      ),
                    const SizedBox(height: 8),
                  ],
                  if (hasTripChecklist && tripSvc != null) ...[
                    ChecklistProgressCard(readiness: tc.TripChecklist.readinessOf(tripItems, tripChecks)),
                    const SizedBox(height: 12),
                    DsCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(children: [
                        for (final it in tripItems)
                          CheckboxListTile(
                            key: ValueKey('my_check_${it.id}'),
                            value: tripChecks[it.id] == true,
                            onChanged: (v) => tripSvc!.setChecks(widget.tripId!, {it.id: v == true}),
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(
                              it.text,
                              style: AppText.body.copyWith(
                                fontWeight: it.required && tripChecks[it.id] != true ? FontWeight.w700 : FontWeight.w400,
                              ),
                            ),
                            secondary: it.required
                                ? DsChip('Required', warning: tripChecks[it.id] != true)
                                : (it.auto.isNotEmpty ? const DsChip('Auto') : null),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Items CoRoute can check itself (emergency contact, Medical ID) tick automatically.',
                      style: AppText.caption,
                    ),
                  ] else ...[
                    DsCard(
                      child: Row(children: [
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(c.allDone ? 'All set. Ride safe.' : '${c.doneCount} of ${c.total} checked', style: AppText.title.copyWith(fontSize: 17)),
                            const SizedBox(height: 4),
                            Text('Optional: it never stops you from starting a ride.', style: AppText.caption),
                          ]),
                        ),
                        if (!c.allDone)
                          FilledButton(
                            key: const Key('checklist_all_good'),
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              _change((x) => x.allGood());
                            },
                            child: const Text('All good'),
                          )
                        else
                          TextButton(onPressed: () => _change((x) => x.reset()), child: const Text('Start over')),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    for (final g in checklistGroups) ..._group(c, g),
                    if (_editing) ...[
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(
                          child: TextField(
                            key: const Key('checklist_add_field'),
                            controller: _add,
                            maxLength: 50,
                            decoration: const InputDecoration(labelText: 'Add your own item', counterText: ''),
                            onSubmitted: (_) => _addItem(),
                          ),
                        ),
                        IconButton(tooltip: 'Add', constraints: const BoxConstraints(minWidth: 48, minHeight: 48), onPressed: _addItem, icon: const Icon(Icons.add_circle_outline_rounded)),
                      ]),
                      if (c.hidden.isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(onPressed: () => _change((x) => x.restoreDefaults()), child: const Text('Bring back removed items')),
                        ),
                    ],
                    if (widget.tripId != null && isHost) ...[
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        key: const Key('checklist_add_trip_list'),
                        onPressed: () => TripChecklistEditScreen.open(context, widget.tripId!),
                        icon: const Icon(Icons.playlist_add_check_rounded),
                        label: const Text('Create trip checklist for riders'),
                      ),
                    ],
                  ],
                ],
              ),
      ),
      bottomNavigationBar: widget.beforeRide
          ? Material(
              color: AppTheme.card,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: AppTheme.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('Do not show for 24 hours'),
                        value: _skip24h,
                        onChanged: (v) => setState(() => _skip24h = v),
                      ),
                      const SizedBox(height: 4),
                      DsButton(
                        key: const Key('checklist_start_ride'),
                        label: 'Start the ride',
                        icon: Icons.two_wheeler_rounded,
                        onPressed: () async {
                          if (_skip24h) await sheet_legacy.PreRideChecklist.skipFor24Hours();
                          if (context.mounted) Navigator.of(context).pop(true);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            )
          : null,
    );
  }

  void _addItem() {
    final t = _add.text;
    var ok = false;
    _change((x) => ok = x.addCustom(t));
    if (ok) _add.clear();
  }

  List<Widget> _group(PreRideChecklist c, String group) {
    final items = [for (final i in c.visible) if (i.group == group) i];
    if (items.isEmpty) return const [];
    return [
      const SizedBox(height: 12),
      DsSectionHeader(group),
      const SizedBox(height: 4),
      DsCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (final i in items)
            CheckboxListTile(
              key: Key('checklist_${i.id}'),
              value: c.done.contains(i.id),
              onChanged: _editing ? null : (_) => _change((x) => x.toggle(i.id)),
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(i.label, style: AppText.body),
              secondary: _editing
                  ? IconButton(
                      tooltip: 'Remove',
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      onPressed: () => _change((x) => x.remove(i.id)),
                      icon: Icon(Icons.remove_circle_outline_rounded, color: AppTheme.textMuted),
                    )
                  : ((i.id == 'contacts' || i.id == 'medical')
                      ? TextButton(onPressed: widget.openSafetySetup ?? () => RideStartView.openProfile(context), child: const Text('Set'))
                      : null),
            ),
        ]),
      ),
    ];
  }
}
