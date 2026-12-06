import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/club_rides/club_ride_rules.dart';
import '../../domain/pillion_seats/pillion_seats.dart';
import 'pillion_widgets.dart';

// v3.62 pillion seats: the sheets. "How are you coming?", "Your pillion seat" (offer), "Ask for the seat" (safety
// ticks), "Looking for a seat" and the kudos sheet. Texts are checked with ClubRideText.problem (no links, numbers,
// contact handles or money asks). Pillions and riders who take one must be 18+ (the self-confirmation once).

/// "How are you coming?" Returns the chosen mode.
class HowComingSheet extends StatefulWidget {
  const HowComingSheet({super.key, this.current, this.subtitle = '', this.allowPillion = true});
  final ComingMode? current;
  final String subtitle;
  final bool allowPillion;

  static Future<ComingMode?> show(BuildContext context, {ComingMode? current, String subtitle = '', bool allowPillion = true}) => showAppSheet<ComingMode>(
        context,
        isScrollControlled: true,
        title: 'How are you coming?',
        builder: (_) => HowComingSheet(current: current, subtitle: subtitle, allowPillion: allowPillion),
      );

  @override
  State<HowComingSheet> createState() => _HowComingSheetState();
}

class _HowComingSheetState extends State<HowComingSheet> {
  late ComingMode? _mode = widget.current ?? ComingMode.solo;

  @override
  Widget build(BuildContext context) {
    final modes = ComingMode.values.where((m) => widget.allowPillion || m.withBike).toList();
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      if (widget.subtitle.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(widget.subtitle, style: AppText.body.copyWith(color: AppTheme.text2))),
      RadioGroup<ComingMode>(
        groupValue: _mode,
        onChanged: (v) => setState(() => _mode = v),
        child: Column(children: [
          for (final m in modes)
            RadioListTile<ComingMode>(
              key: Key('ps_mode_${m.id}'),
              value: m,
              contentPadding: EdgeInsets.zero,
              title: Text(m.label, style: AppText.title.copyWith(fontSize: 16)),
              subtitle: Text(m.hint, style: AppText.body.copyWith(color: AppTheme.text2)),
            ),
        ]),
      ),
      const SizedBox(height: 8),
      DsButton(key: const Key('ps_mode_next'), label: 'Next', onPressed: _mode == null ? null : () => Navigator.of(context).pop(_mode)),
    ]);
  }
}

/// Result of the offer sheet.
class OfferSeatResult {
  const OfferSeatResult(this.offer, {this.adult = false});
  final SeatOffer offer;
  final bool adult;
}

/// "Your pillion seat": helmet, what the pillion brings, pickup area / spot / time, who can ask, a note, 18+.
class OfferSeatSheet extends StatefulWidget {
  const OfferSeatSheet({super.key, this.initial, this.adultKnown = false, this.ownPillion = false});
  final SeatOffer? initial;
  final bool adultKnown;
  final bool ownPillion;

  static Future<OfferSeatResult?> show(BuildContext context, {SeatOffer? initial, bool adultKnown = false, bool ownPillion = false}) => showAppSheet<OfferSeatResult>(
        context,
        isScrollControlled: true,
        title: ownPillion ? 'With my own pillion' : 'Your pillion seat',
        builder: (_) => OfferSeatSheet(initial: initial, adultKnown: adultKnown, ownPillion: ownPillion),
      );

  @override
  State<OfferSeatSheet> createState() => _OfferSeatSheetState();
}

class _OfferSeatSheetState extends State<OfferSeatSheet> {
  late bool _helmet = widget.initial?.spareHelmet ?? false;
  late final Set<PillionGear> _gear = {...(widget.initial?.gear ?? const [PillionGear.jacket, PillionGear.gloves, PillionGear.shoes])};
  late final _area = TextEditingController(text: widget.initial?.pickupArea ?? '');
  late final _spot = TextEditingController(text: widget.initial?.pickupSpot ?? '');
  late final _time = TextEditingController(text: widget.initial?.pickupTime ?? '');
  late final _note = TextEditingController(text: widget.initial?.note ?? '');
  late SeatWho _who = widget.initial?.who ?? SeatWho.ride;
  late bool _adult = widget.adultKnown;

  @override
  void dispose() {
    for (final c in [_area, _spot, _time, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  SeatOffer get _offer => SeatOffer(spareHelmet: _helmet, gear: PillionGear.values.where(_gear.contains).toList(), pickupArea: _area.text, pickupSpot: _spot.text, pickupTime: _time.text, who: _who, note: _note.text);

  @override
  Widget build(BuildContext context) {
    final problem = _offer.problem();
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      if (widget.ownPillion) const PillionInfoLine('Your pillion asks for your seat from their own CoRoute account. Say yes when it comes.'),
      Text('Helmet', style: AppText.label),
      RadioGroup<bool>(
        groupValue: _helmet,
        onChanged: (v) => setState(() => _helmet = v ?? false),
        child: Column(children: [
          RadioListTile<bool>(key: const Key('ps_helmet_spare'), value: true, contentPadding: EdgeInsets.zero, title: Text('Spare full-face helmet', style: AppText.body)),
          RadioListTile<bool>(key: const Key('ps_helmet_own'), value: false, contentPadding: EdgeInsets.zero, title: Text('No spare, bring your own', style: AppText.body)),
        ]),
      ),
      const SizedBox(height: 4),
      Text('The pillion brings', style: AppText.label),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final g in PillionGear.values)
          FilterChip(
            key: Key('ps_gear_${g.id}'),
            label: Text(g.label),
            selected: _gear.contains(g),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: (v) => setState(() => v ? _gear.add(g) : _gear.remove(g)),
          ),
      ]),
      const SizedBox(height: 12),
      TextField(
        key: const Key('ps_area'),
        controller: _area,
        maxLength: PillionLimits.areaMax,
        decoration: const InputDecoration(labelText: 'Pickup on the way (area)', helperText: 'Everyone on the ride can see the area', helperMaxLines: 2),
        onChanged: (_) => setState(() {}),
      ),
      TextField(
        key: const Key('ps_spot'),
        controller: _spot,
        maxLength: PillionLimits.placeMax,
        decoration: const InputDecoration(labelText: 'Exact pickup spot (optional)', helperText: 'Only the pillion you say yes to, and the host, see it', helperMaxLines: 2),
        onChanged: (_) => setState(() {}),
      ),
      TextField(
        key: const Key('ps_time'),
        controller: _time,
        maxLength: 20,
        decoration: const InputDecoration(labelText: 'Pickup time (optional)', hintText: '5:00 am'),
        onChanged: (_) => setState(() {}),
      ),
      Text('Who can ask', style: AppText.label),
      RadioGroup<SeatWho>(
        groupValue: _who,
        onChanged: (v) => setState(() => _who = v ?? SeatWho.ride),
        child: Column(children: [
          for (final w in SeatWho.values)
            RadioListTile<SeatWho>(
              key: Key('ps_who_${w.id}'),
              value: w,
              contentPadding: EdgeInsets.zero,
              title: Text(w.label, style: AppText.body),
              subtitle: Text(w.hint, style: AppText.caption.copyWith(color: AppTheme.text2)),
            ),
        ]),
      ),
      TextField(
        key: const Key('ps_note'),
        controller: _note,
        maxLength: PillionLimits.noteMax,
        maxLines: 2,
        decoration: InputDecoration(labelText: 'A note for your pillion (optional)', errorText: problem.isEmpty ? null : problem, errorMaxLines: 3),
        onChanged: (_) => setState(() {}),
      ),
      if (!widget.adultKnown)
        DsSwitchRow(key: const Key('ps_adult'), label: 'I am 18 or older', subtitle: 'Riders who take a pillion must be 18+', value: _adult, onChanged: (v) => setState(() => _adult = v)),
      const PillionInfoLine('Who can ask only changes who sees your seat. Safety alerts reach everyone on the ride, always.', icon: Icons.health_and_safety_outlined),
      const SizedBox(height: 8),
      DsButton(
        key: const Key('ps_offer_save'),
        label: widget.ownPillion ? 'Save' : 'Offer my seat',
        onPressed: problem.isNotEmpty || !_adult ? null : () => Navigator.of(context).pop(OfferSeatResult(_offer, adult: _adult && !widget.adultKnown)),
      ),
    ]);
  }
}

/// Result of the ask sheet.
class AskSeatResult {
  const AskSeatResult(this.checks, {this.spareHelmet = false, this.note = ''});
  final PillionAskChecks checks;
  final bool spareHelmet;
  final String note;
}

/// "Ask Kiran for the seat": 18+ (required), Medical ID, emergency contact, gear (ticks from the pillion), helmet.
class AskSeatSheet extends StatefulWidget {
  const AskSeatSheet({super.key, required this.person, this.adultKnown = false});
  final SeatPerson person;
  final bool adultKnown;

  static Future<AskSeatResult?> show(BuildContext context, SeatPerson p, {bool adultKnown = false}) => showAppSheet<AskSeatResult>(
        context,
        isScrollControlled: true,
        title: 'Ask ${p.name} for the seat',
        builder: (_) => AskSeatSheet(person: p, adultKnown: adultKnown),
      );

  @override
  State<AskSeatSheet> createState() => _AskSeatSheetState();
}

class _AskSeatSheetState extends State<AskSeatSheet> {
  late bool _adult = widget.adultKnown;
  bool _medical = false;
  bool _contact = false;
  bool _gear = false;
  late bool _spare = widget.person.spareHelmet;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.person;
    final checks = PillionAskChecks(adult: _adult, medical: _medical, contact: _contact, gear: _gear);
    final problem = ClubRideText.problem(_note.text);
    final gearText = p.gear.isEmpty ? 'Riding jacket, gloves, closed shoes' : p.gear.map((g) => g.label).join(', ');
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      Text([if (p.bikeLine.isNotEmpty) p.bikeLine, ?p.levelName, if (p.pickupArea.isNotEmpty) 'pickup ${p.pickupArea}'].join(' · '), style: AppText.body.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 8),
      DsSwitchRow(key: const Key('ps_ask_adult'), label: 'I am 18 or older', subtitle: widget.adultKnown ? 'Confirmed once in your profile' : 'Needed to ride pillion', value: _adult, onChanged: widget.adultKnown ? (_) {} : (v) => setState(() => _adult = v)),
      DsSwitchRow(key: const Key('ps_ask_medical'), label: 'My Medical ID is filled in', subtitle: 'Shown on the lock screen if something happens', value: _medical, onChanged: (v) => setState(() => _medical = v)),
      DsSwitchRow(key: const Key('ps_ask_contact'), label: 'An emergency contact is set', subtitle: 'Your own SOS works from your phone', value: _contact, onChanged: (v) => setState(() => _contact = v)),
      DsSwitchRow(key: const Key('ps_ask_gear'), label: gearText, subtitle: '${p.name} asks for these. A tick from you', value: _gear, onChanged: (v) => setState(() => _gear = v)),
      if (p.spareHelmet) ...[
        const SizedBox(height: 6),
        Text('Helmet', style: AppText.label),
        RadioGroup<bool>(
          groupValue: _spare,
          onChanged: (v) => setState(() => _spare = v ?? false),
          child: Column(children: [
            RadioListTile<bool>(key: const Key('ps_ask_own_helmet'), value: false, contentPadding: EdgeInsets.zero, title: Text('I bring my own helmet', style: AppText.body)),
            RadioListTile<bool>(key: const Key('ps_ask_spare'), value: true, contentPadding: EdgeInsets.zero, title: Text('I would use the spare', style: AppText.body)),
          ]),
        ),
      ],
      for (final r in checks.reminders) PillionInfoLine(r, icon: Icons.health_and_safety_outlined),
      TextField(
        key: const Key('ps_ask_note'),
        controller: _note,
        maxLength: PillionLimits.noteMax,
        maxLines: 2,
        decoration: InputDecoration(labelText: 'Note to ${p.name} (optional)', errorText: problem.isEmpty ? null : problem, errorMaxLines: 3),
        onChanged: (_) => setState(() {}),
      ),
      DsButton(
        key: const Key('ps_ask_send'),
        label: 'Ask ${p.name}',
        onPressed: !checks.canSend || problem.isNotEmpty ? null : () => Navigator.of(context).pop(AskSeatResult(checks, spareHelmet: _spare, note: _note.text.trim())),
      ),
      const SizedBox(height: 6),
      Text('${p.name} decides. Talk in the ride chat. Phone numbers are never shared.', style: AppText.caption.copyWith(color: AppTheme.text2)),
    ]);
  }
}

/// "Looking for a seat": a pickup area and the gear I have. Returns (area, gear).
class LookingSheet extends StatefulWidget {
  const LookingSheet({super.key, this.area = ''});
  final String area;

  static Future<(String, List<String>)?> show(BuildContext context, {String area = ''}) =>
      showAppSheet<(String, List<String>)>(context, isScrollControlled: true, title: 'Looking for a pillion seat', builder: (_) => LookingSheet(area: area));

  @override
  State<LookingSheet> createState() => _LookingSheetState();
}

class _LookingSheetState extends State<LookingSheet> {
  late final _area = TextEditingController(text: widget.area);
  final Set<PillionGear> _gear = {};

  @override
  void dispose() {
    _area.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final problem = ClubRideText.problem(_area.text);
    return ListView(shrinkWrap: true, padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom), children: [
      Text('Riders with a free seat on this ride can offer you one. You say yes.', style: AppText.body.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 8),
      TextField(
        key: const Key('ps_look_area'),
        controller: _area,
        maxLength: PillionLimits.areaMax,
        decoration: InputDecoration(labelText: 'Pickup near (area)', errorText: problem.isEmpty ? null : problem, errorMaxLines: 3),
        onChanged: (_) => setState(() {}),
      ),
      Text('I have', style: AppText.label),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final g in PillionGear.values)
          FilterChip(key: Key('ps_look_gear_${g.id}'), label: Text(g.label), selected: _gear.contains(g), materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (v) => setState(() => v ? _gear.add(g) : _gear.remove(g))),
      ]),
      const SizedBox(height: 12),
      DsButton(key: const Key('ps_look_send'), label: 'Tell the ride', onPressed: problem.isNotEmpty ? null : () => Navigator.of(context).pop((_area.text.trim(), _gear.map((g) => g.id).toList()))),
    ]);
  }
}

/// Kudos after the ride: up to 3 tags, no stars. Returns the tag ids.
class KudosSheet extends StatefulWidget {
  const KudosSheet({super.key, required this.name, required this.tags});
  final String name;
  final Map<String, String> tags;

  static Future<List<String>?> show(BuildContext context, String name, Map<String, String> tags) =>
      showAppSheet<List<String>>(context, isScrollControlled: true, title: 'Thank $name', builder: (_) => KudosSheet(name: name, tags: tags));

  @override
  State<KudosSheet> createState() => _KudosSheetState();
}

class _KudosSheetState extends State<KudosSheet> {
  final Set<String> _picked = {};

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
        Text('Pick up to 3. No stars, no scores: a thank-you only. Up to 3 thank-yous a day.', style: AppText.body.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in widget.tags.entries)
            FilterChip(
              key: Key('ps_kudos_${e.key}'),
              label: Text(e.value),
              selected: _picked.contains(e.key),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (v) => setState(() => v ? (_picked.length < 3 ? _picked.add(e.key) : null) : _picked.remove(e.key)),
            ),
        ]),
        const SizedBox(height: 12),
        DsButton(key: const Key('ps_kudos_send'), label: 'Send thanks', onPressed: _picked.isEmpty ? null : () => Navigator.of(context).pop(_picked.toList())),
      ]);
}
