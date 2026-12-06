import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/safety_service.dart';
import '../../domain/events/event_card.dart';
import '../../domain/feed/feed_rules.dart';
import 'feed_widgets.dart';

// v3.62 Upcoming trips (canvas CommunityFeed_* boards 4-6): community rides and operator trips in one list or a month
// calendar, with filters (date, distance, kind, community, pillion seats open) and an "Operator trips" tab. Distance
// uses the last fix the phone already has (rounded to about 1 km by EventFilter.query); it never asks for location.

class UpcomingTripsView extends StatefulWidget {
  const UpcomingTripsView({super.key, this.bold = true, this.crewId, this.crewName, this.shrinkWrap = false});
  final bool bold;

  /// Only this community's trips (club page); null = everything I can see.
  final String? crewId;
  final String? crewName;

  /// Inside another scroll view (no own scrolling).
  final bool shrinkWrap;

  @override
  State<UpcomingTripsView> createState() => _UpcomingTripsViewState();
}

class _UpcomingTripsViewState extends State<UpcomingTripsView> {
  late EventFilter _filter = EventFilter(crewId: widget.crewId, crewName: widget.crewName);
  List<EventCard>? _cards;
  bool _failed = false;
  bool _calendar = false;
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime? _day;

  @override
  void initState() {
    super.initState();
    _load();
  }

  (double?, double?) get _fix {
    final f = context.read<SafetyService?>()?.lastFix;
    return f == null ? (null, null) : (f.lat, f.lng);
  }

  Future<void> _load({bool force = false}) async {
    final svc = feedServiceOf(context);
    if (svc == null) return setState(() => _cards = const []);
    final (lat, lng) = _fix;
    final list = await svc.loadEvents(_filter, lat: lat, lng: lng, force: force);
    if (!mounted) return;
    setState(() {
      _cards = list ?? _cards ?? const [];
      _failed = list == null;
    });
  }

  void _set(EventFilter f) {
    setState(() {
      _filter = f;
      _cards = null;
    });
    _load();
  }

  Future<void> _interest(EventCard c, bool on) async {
    final svc = feedServiceOf(context);
    if (svc == null) return;
    final r = await svc.setInterest(c, on);
    if (!mounted) return;
    if (!r.ok) return feedSay(context, r.error!);
    setState(() => _cards = [for (final x in _cards ?? const <EventCard>[]) x.eventId == c.eventId ? x.copyWith(myInterest: r.value!.$1, interestedCount: r.value!.$2) : x]);
    if (on) feedSay(context, 'You will hear when joining opens, if the date changes or seats run low.');
  }

  Future<T?> _menu<T>(String title, List<(T?, String)> items, T? current) => showAppSheet<T>(
        context,
        title: title,
        builder: (ctx) => ListView(shrinkWrap: true, children: [
          for (final (v, l) in items)
            ListTile(
              minTileHeight: 52,
              title: Text(l),
              leading: Icon(v == current ? Icons.radio_button_checked : Icons.radio_button_off, color: v == current ? AppTheme.primary : AppTheme.text2),
              onTap: () => Navigator.pop(ctx, v),
            ),
        ]),
      );

  Widget _chip(String key, String label, bool on, VoidCallback onTap) => FilterChip(
        key: Key('events_filter_$key'),
        label: Text(label),
        selected: on,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onTap(),
      );

  Widget _filters() {
    final f = _filter;
    final (lat, _) = _fix;
    return Wrap(spacing: 8, runSpacing: 4, children: [
      _chip('date', f.range.label, f.range != EventRange.any, () async {
        final v = await _menu<EventRange>('When', [for (final r in EventRange.values) (r, r.label)], f.range);
        if (v != null) _set(f.copyWith(range: v));
      }),
      _chip('km', f.maxKm == null ? 'Any distance' : 'Within ${f.maxKm} km', f.maxKm != null, () async {
        if (lat == null) return feedSay(context, 'Distance needs your location. Open the map once, then try again.');
        final v = await _menu<int>('Distance', [(null, 'Any distance'), for (final k in EventFilter.kmChoices) (k, 'Within $k km')], f.maxKm);
        if (!mounted) return;
        _set(v == null ? f.copyWith(clearKm: true) : f.copyWith(maxKm: v));
      }),
      _chip('kind', f.kind == null ? 'Any kind' : FeedWords.kindChoices[f.kind] ?? 'Kind', f.kind != null, () async {
        final v = await _menu<String>('Kind of ride', [(null, 'Any kind'), for (final e in FeedWords.kindChoices.entries) (e.key, e.value)], f.kind);
        if (!mounted) return;
        _set(v == null ? f.copyWith(clearKind: true) : f.copyWith(kind: v));
      }),
      if (widget.crewId == null && f.crewId != null) _chip('crew', f.crewName ?? 'Community', true, () => _set(f.copyWith(clearCrew: true))),
      _chip('pillion', 'Pillion seats open', f.pillion, () => _set(f.copyWith(pillion: !f.pillion))),
    ]);
  }

  Widget _calendarGrid(List<EventCard> cards) {
    final y = _month.year, m = _month.month;
    final by = EventCalendar.byDay(cards, year: y, month: m);
    final blanks = EventCalendar.leadingBlanks(y, m);
    final days = EventCalendar.daysIn(y, m);
    final cells = <Widget>[
      for (final w in const ['M', 'T', 'W', 'T', 'F', 'S', 'S']) Center(child: ExcludeSemantics(child: Text(w, style: AppText.caption.copyWith(color: AppTheme.text2)))),
      for (var i = 0; i < blanks; i++) const SizedBox.shrink(),
      for (var d = 1; d <= days; d++)
        Builder(builder: (_) {
          final day = DateTime(y, m, d);
          final n = by[day]?.length ?? 0;
          final sel = _day == day;
          return Semantics(
            button: true,
            selected: sel,
            label: EventCalendar.dayLabel(day, n),
            excludeSemantics: true,
            onTap: () => setState(() => _day = day),
            child: InkWell(
              key: Key('events_day_$d'),
              onTap: () => setState(() => _day = day),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                decoration: BoxDecoration(
                  color: sel ? AppTheme.primary : (n > 0 ? AppTheme.tint : null),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(2),
                child: FittedBox(fit: BoxFit.scaleDown, child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('$d', style: AppText.label.copyWith(fontWeight: n > 0 ? FontWeight.w800 : FontWeight.w400, color: sel ? AppTheme.onPrimary : AppTheme.text)),
                  if (n > 0) Text('$n', style: AppText.caption.copyWith(fontSize: 10, color: sel ? AppTheme.onPrimary : AppTheme.accentText)),
                ])),
              ),
            ),
          );
        }),
    ];
    final dayCards = _day == null ? const <EventCard>[] : (by[_day] ?? const <EventCard>[]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(tooltip: 'Previous month', onPressed: () => setState(() => _month = DateTime(y, m - 1)), icon: const Icon(Icons.chevron_left_rounded)),
        Expanded(child: Text('${EventCalendar.months[m - 1]} $y', textAlign: TextAlign.center, style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
        IconButton(tooltip: 'Next month', onPressed: () => setState(() => _month = DateTime(y, m + 1)), icon: const Icon(Icons.chevron_right_rounded)),
      ]),
      GridView.count(crossAxisCount: 7, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 4, crossAxisSpacing: 4, childAspectRatio: 0.9, children: cells),
      if (_day != null) ...[
        const SizedBox(height: 12),
        Text('${FeedWords.day(_day!)} · ${dayCards.length == 1 ? '1 trip' : '${dayCards.length} trips'}', style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        for (final c in dayCards) Padding(padding: const EdgeInsets.only(bottom: 10), child: EventCardTile(card: c, bold: widget.bold, onInterest: (on) => _interest(c, on))),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final cards = _cards;
    final children = <Widget>[
      if (widget.crewId == null)
        Wrap(key: const Key('events_source'), spacing: 8, runSpacing: 8, children: [
          for (final (v, l) in const [('all', 'All trips'), ('operator', 'Operator trips')])
            ChoiceChip(
              key: Key('events_source_$v'),
              label: Text(l),
              selected: (_filter.source == 'operator' ? 'operator' : 'all') == v,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => _set(_filter.copyWith(source: v)),
            ),
        ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: _filters()),
      ]),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const Key('events_view_toggle'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => setState(() => _calendar = !_calendar),
          icon: Icon(_calendar ? Icons.view_list_rounded : Icons.calendar_month_rounded),
          label: Text(_calendar ? 'List' : 'Calendar'),
        ),
      ),
      if (cards == null)
        const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
      else if (_calendar)
        _calendarGrid(cards)
      else if (cards.isEmpty)
        Padding(
          key: const Key('events_empty'),
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(
            _failed
                ? 'Could not load trips. Check your internet.'
                : _filter.source == 'operator'
                    ? 'No operator trips coming up with these filters.'
                    : 'No trips coming up with these filters. Follow communities to see their trips here.',
            style: AppText.body.copyWith(color: AppTheme.text2),
          ),
        )
      else
        for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 10), child: EventCardTile(card: c, bold: widget.bold, onInterest: (on) => _interest(c, on))),
    ];
    if (widget.shrinkWrap) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    return RefreshIndicator(
      onRefresh: () => _load(force: true),
      child: ListView(key: const Key('events_list'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: children),
    );
  }
}
