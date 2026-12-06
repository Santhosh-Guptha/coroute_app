import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/club_rides_service.dart';
import '../../data/services/pillion_seats_service.dart';
import '../../data/services/trip_planner_service.dart'; // v3.62 trip planner
import '../../domain/club_rides/club_ride_models.dart';
import '../../domain/club_rides/club_ride_rules.dart';
import '../../domain/club_rides/club_ride_words.dart';
import '../../domain/pillion_seats/pillion_seats.dart';
import '../map_picker/map_picker_screen.dart';
import 'club_ride_page.dart';
import 'club_ride_widgets.dart';

// v3.62 club-hosted rides: the host's 8-step flow (canvases ClubRide_Host_1..8). One draft kept while the screen is
// open; every step says what is missing before Next; host text is checked with the same rules as the gateway (no
// links, phone numbers, handles or asking for money). Public needs a level 2 club or an approved operator, and a
// club's first public ride is checked by the CoRoute team before it shows in Explore.

class ClubRideHostFlow extends StatefulWidget {
  const ClubRideHostFlow({super.key, required this.crewId, this.clubName = '', this.canPublic = false, this.isCrew = false, this.publicAdminsOnly = false});
  final String crewId;
  final String clubName;

  /// v3.62 community rides: crew words ("Crew only", "Crew ride"), and a member host (Public is for admins only).
  final bool isCrew;
  final bool publicAdminsOnly;

  /// Club level 2+ or an approved operator (the gateway decides again; off, Public is shown with the reason).
  final bool canPublic;

  static Future<void> open(BuildContext context, String crewId, {String clubName = '', bool canPublic = false, bool isCrew = false, bool publicAdminsOnly = false}) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ClubRideHostFlow(crewId: crewId, clubName: clubName, canPublic: canPublic && !publicAdminsOnly, isCrew: isCrew, publicAdminsOnly: publicAdminsOnly),
          settings: const RouteSettings(name: '/club-ride/new'),
        ),
      );

  @override
  State<ClubRideHostFlow> createState() => _ClubRideHostFlowState();
}

class _ClubRideHostFlowState extends State<ClubRideHostFlow> {
  final ClubRideDraft _d = ClubRideDraft();
  HostStep _step = HostStep.basics;
  String _problem = '';
  bool _busy = false;
  final Map<BudgetKind, TextEditingController> _budget = {for (final k in BudgetKind.values) k: TextEditingController()};
  final _faqQ = TextEditingController();
  final _faqA = TextEditingController();
  final _regroupName = TextEditingController();

  static const _arts = {'club': 'Club', 'hills': 'Hills', 'ghat': 'Ghat road', 'coast': 'Coast', 'forest': 'Forest', 'city': 'City', 'desert': 'Desert'};

  @override
  void dispose() {
    for (final c in _budget.values) {
      c.dispose();
    }
    _faqQ.dispose();
    _faqA.dispose();
    _regroupName.dispose();
    super.dispose();
  }

  void _next() {
    final p = _d.problemOf(_step);
    if (_step == HostStep.budget && _budgetProblem().isNotEmpty) {
      setState(() => _problem = _budgetProblem());
      return;
    }
    if (p.isNotEmpty) {
      setState(() => _problem = p);
      return;
    }
    setState(() {
      _problem = '';
      _step = HostStep.values[_step.index + 1];
    });
  }

  void _back() {
    if (_step == HostStep.basics) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _problem = '';
      _step = HostStep.values[_step.index - 1];
    });
  }

  String _budgetProblem() {
    for (final e in _budget.entries) {
      if (ClubRideBudget.parse(e.value.text) == null) return '${e.key.label}: a whole number up to ${ClubRideBudget.amount(ClubRideLimits.budgetAmountMax)}.';
    }
    return '';
  }

  void _syncBudget() {
    _d.budget = [
      for (final e in _budget.entries)
        if ((ClubRideBudget.parse(e.value.text) ?? 0) > 0) BudgetLine(e.key, ClubRideBudget.parse(e.value.text)!),
    ];
  }

  Future<void> _publish() async {
    _syncBudget();
    final p = _d.problemOf(HostStep.review);
    if (p.isNotEmpty) {
      setState(() => _problem = p);
      return;
    }
    setState(() => _busy = true);
    final r = await ClubRidesService.of(context.read<ApiClient>()).create(widget.crewId, _d);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      setState(() => _problem = r.error!);
      return;
    }
    final msg = r.code == 'PENDING'
        ? 'Checking your first public ride. Club members can see it now; it shows in Explore once the CoRoute team has looked at it.'
        : 'Your ride is published. Riders get a note.';
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
    final id = r.status;
    if (id != null && id.isNotEmpty) {
      Navigator.of(context).pushReplacement(ClubRidePage.route(widget.crewId, id));
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = _step == HostStep.review;
    return PopScope(
      canPop: _step == HostStep.basics,
      onPopInvokedWithResult: (did, _) {
        if (!did) _back();
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
              child: DsScreenHeader(
                title: widget.isCrew ? 'Host a crew ride' : 'Host a club ride',
                subtitle: widget.clubName.isEmpty ? null : widget.clubName,
                onBack: _back,
                backLabel: _step == HostStep.basics ? 'Close' : 'Back',
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Semantics(
                label: _step.progressLabel,
                excludeSemantics: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Step ${_step.index + 1} of ${HostStep.values.length}', style: AppText.overline.copyWith(color: AppTheme.accentText)),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(value: (_step.index + 1) / HostStep.values.length, minHeight: 6, backgroundColor: AppTheme.tint, color: AppTheme.primary),
                  ),
                  const SizedBox(height: 10),
                  Text(_step.title, style: AppText.headline),
                ]),
              ),
            ),
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
                ..._body(),
                if (_problem.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(liveRegion: true, child: Text(_problem, key: const Key('cr_host_problem'), style: AppText.body.copyWith(color: AppTheme.warnText, fontWeight: FontWeight.w600))),
                  ),
              ]),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(color: AppTheme.card, border: Border(top: BorderSide(color: AppTheme.border))),
              // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
              child: FitRow(gap: 10, runGap: 8, children: [
                if (_step != HostStep.basics) DsButton(key: const Key('cr_host_back'), label: 'Back', tone: DsButtonTone.outline, onPressed: _busy ? null : _back),
                DsButton(
                  key: Key(last ? 'cr_host_publish' : 'cr_host_next'),
                  label: last ? 'Publish the ride' : 'Next',
                  loading: _busy,
                  onPressed: _busy ? null : (last ? _publish : _next),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  List<Widget> _body() => switch (_step) {
        HostStep.basics => _basics(),
        HostStep.where => _where(),
        HostStep.who => _who(),
        HostStep.budget => _budgetStep(),
        HostStep.conditions => _conditions(),
        HostStep.about => _about(),
        HostStep.safety => _safety(),
        HostStep.review => _review(),
      };

  Widget _field(String key, String label, String value, int max, ValueChanged<String> onChanged, {int lines = 1, String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextFormField(
          key: Key(key),
          initialValue: value,
          maxLength: max,
          maxLines: lines,
          decoration: InputDecoration(labelText: label, helperText: hint),
          onChanged: (v) => setState(() {
            onChanged(v);
            _problem = '';
          }),
        ),
      );

  Widget _choice(String label, String hint, bool selected, VoidCallback onTap, {bool enabled = true}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Semantics(
          selected: selected,
          enabled: enabled,
          button: true,
          label: '$label. $hint',
          excludeSemantics: true,
          onTap: enabled ? onTap : null,
          child: DsCard(
            onTap: enabled ? onTap : null,
            accent: selected,
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: enabled ? AppTheme.primary : AppTheme.text2),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: AppText.title.copyWith(color: enabled ? AppTheme.text : AppTheme.text2)),
                  Text(hint, style: AppText.caption.copyWith(color: AppTheme.text2)),
                ]),
              ),
            ]),
          ),
        ),
      );

  Widget _stepper(String label, int value, int min, int max, ValueChanged<int> onChanged, {String Function(int)? show, int step = 1}) => Semantics(
        label: '$label, ${show == null ? value : show(value)}',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            Expanded(child: Text(label, style: AppText.body)),
            IconButton(tooltip: 'Less', onPressed: value > min ? () => setState(() => onChanged((value - step).clamp(min, max))) : null, icon: const Icon(Icons.remove_circle_outline_rounded)),
            ConstrainedBox(constraints: const BoxConstraints(minWidth: 48), child: Text(show == null ? '$value' : show(value), textAlign: TextAlign.center, style: AppText.title)),
            IconButton(tooltip: 'More', onPressed: value < max ? () => setState(() => onChanged((value + step).clamp(min, max))) : null, icon: const Icon(Icons.add_circle_outline_rounded)),
          ]),
        ),
      );

  // 1 -------------------------------------------------------------------------------------------------------------
  List<Widget> _basics() => [
        _field('cr_host_title', 'Ride name', _d.title, ClubRideLimits.titleMax, (v) => _d.title = v, hint: 'Like "Sunrise to Srisailam"'),
        const DsSectionHeader('KIND OF RIDE'),
        for (final k in ClubRideKind.values) _choice(k.label, k.hint, _d.kind == k, () => setState(() => _d.kind = k)),
        const DsSectionHeader('COVER'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in _arts.entries)
            ChoiceChip(
              key: Key('cr_art_${e.key}'),
              avatar: Icon(ClubRideCover.artIcon(e.key), size: 18),
              label: Text(e.value),
              selected: _d.coverArt == e.key,
              onSelected: (_) => setState(() => _d.coverArt = e.key),
            ),
        ]),
        const SizedBox(height: 6),
        Text('The club cover photo shows when the club has one.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      ];

  // 2 -------------------------------------------------------------------------------------------------------------
  Future<void> _pickStart({bool end = false}) async {
    final now = DateTime.now();
    final base = end ? (_d.endAt ?? _d.startAt ?? now) : (_d.startAt ?? now.add(const Duration(days: 3)));
    final day = await showDatePicker(context: context, initialDate: base.isBefore(now) ? now : base, firstDate: now, lastDate: now.add(const Duration(days: 180)));
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: end ? const TimeOfDay(hour: 18, minute: 0) : TimeOfDay.fromDateTime(_d.startAt ?? DateTime(2000, 1, 1, 5, 30)));
    if (time == null || !mounted) return;
    setState(() {
      final t = DateTime(day.year, day.month, day.day, time.hour, time.minute);
      if (end) {
        _d.endAt = t;
      } else {
        _d.startAt = t;
      }
      _problem = '';
    });
  }

  Future<void> _pickPoint() async {
    final p = await MapPickerScreen.pick(context, title: 'Exact meet point', confirmLabel: 'Use this meet point', initialQuery: _d.meetArea.isEmpty ? null : _d.meetArea);
    if (p == null || !mounted) return;
    setState(() {
      _d.meetLat = p.lat;
      _d.meetLng = p.lng;
      if (_d.meetPointName.isEmpty && ClubRideText.problem(p.name).isEmpty) _d.meetPointName = p.name.length > ClubRideLimits.placeMax ? p.name.substring(0, ClubRideLimits.placeMax) : p.name;
      _problem = '';
    });
  }

  List<Widget> _where() => [
        DsListRow(
          icon: Icons.event_rounded,
          label: _d.kind.hasMeetPoint ? 'Day and meet time' : 'Day and time at the destination',
          value: _d.startAt == null ? 'Pick' : ClubRideWords.when(_d.startAt!),
          onTap: () => _pickStart(),
        ),
        if (_d.kind == ClubRideKind.long)
          DsListRow(icon: Icons.event_available_rounded, label: 'Back on', value: _d.endAt == null ? 'Pick' : ClubRideWords.when(_d.endAt!), onTap: () => _pickStart(end: true)),
        Text('Up to 6 months ahead. Riders who are in get a trip plan with the checklist and chat closer to the day.', style: AppText.caption.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 12),
        if (_d.kind.hasMeetPoint) ...[
          _field('cr_host_area', 'Meet area (everyone sees this)', _d.meetArea, ClubRideLimits.placeMax, (v) => _d.meetArea = v, hint: 'Like "Gachibowli area"'),
          DsListRow(
            icon: Icons.push_pin_rounded,
            label: 'Exact meet point',
            value: _d.meetLat == null ? (_d.kind == ClubRideKind.meetup ? 'Needed' : 'Optional') : (_d.meetPointName.isEmpty ? 'Pinned' : _d.meetPointName),
            onTap: _pickPoint,
          ),
          Text('Only riders you let in see the exact point.', style: AppText.caption.copyWith(color: AppTheme.text2)),
          const SizedBox(height: 12),
        ],
        _field('cr_host_dest', 'Destination (optional)', _d.destName, ClubRideLimits.placeMax, (v) => _d.destName = v),
        if (_d.kind.hasMeetPoint) DsSwitchRow(label: 'Round trip', subtitle: 'Back to the meet area at the end', value: _d.roundTrip, onChanged: (v) => setState(() => _d.roundTrip = v)),
      ];

  // 3 -------------------------------------------------------------------------------------------------------------
  CommunityKind get _kind => widget.isCrew ? CommunityKind.crew : CommunityKind.club;

  List<Widget> _who() => [
        for (final a in ClubRideAudience.values)
          _choice(
            _kind.audienceLabel(a),
            a == ClubRideAudience.public && !widget.canPublic
                ? (widget.publicAdminsOnly ? PillionRules.errorText('PUBLIC_ADMINS_ONLY') : ClubRideStateMachine.errorText('PUBLIC_NOT_ALLOWED'))
                : _kind.audienceHint(a),
            _d.audience == a,
            () => setState(() => _d.audience = a),
            enabled: a != ClubRideAudience.public || widget.canPublic,
          ),
        if (_d.audience == ClubRideAudience.public)
          Text("A club's first public ride is checked by the CoRoute team before it shows in Explore.", style: AppText.caption.copyWith(color: AppTheme.text2)),
        const SizedBox(height: 8),
        _stepper('Seats', _d.seats, ClubRideLimits.seatsMin, ClubRideLimits.seatsMax, (v) => _d.seats = v),
        // v3.62 pillion seats: on for this ride (the crew's default until the host picks), and the people cap.
        if (PillionSeatsService.pillionOn) ...[
          DsSwitchRow(
            key: const Key('cr_host_pillions'),
            label: 'Pillion seats on this ride',
            subtitle: 'Riders can offer the seat behind them; the rider of each bike says yes or no',
            value: _d.pillionSeats ?? true,
            onChanged: (v) => setState(() => _d.pillionSeats = v),
          ),
          if (_d.pillionSeats ?? true)
            _stepper('People on the ride', _d.peopleMax <= 0 ? _d.seats * 2 : _d.peopleMax.clamp(_d.seats, _d.seats * 2), _d.seats, _d.seats * 2, (v) {
              _d.pillionSeats ??= true;
              _d.peopleMax = v;
            }),
        ],
        DsSwitchRow(
          label: 'Let riders in at once',
          subtitle: 'Off: you approve each request. Riders who miss a condition always wait for you.',
          value: _d.autoApproval,
          onChanged: (v) => setState(() => _d.autoApproval = v),
        ),
        DsSwitchRow(label: 'Keep a waitlist', subtitle: 'When a seat frees up, the next rider gets it for ${ClubRideLimits.holdHours} hours', value: _d.waitlist, onChanged: (v) => setState(() => _d.waitlist = v), divider: false),
      ];

  // 4 -------------------------------------------------------------------------------------------------------------
  List<Widget> _budgetStep() {
    _syncBudget();
    return [
      Text('What each rider will likely spend on the road. Leave a line empty to skip it.', style: AppText.body.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 8),
      for (final k in BudgetKind.values)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            key: Key('cr_budget_${k.id}'),
            controller: _budget[k],
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: '${k.label} per rider'),
            onChanged: (_) => setState(() => _problem = ''),
          ),
        ),
      if (ClubRideBudget.total(_d.budget) > 0) Text(ClubRideBudget.perRider(ClubRideBudget.total(_d.budget)), style: AppText.title.copyWith(color: AppTheme.accentText)),
      const SizedBox(height: 6),
      Text(ClubRideBudget.footnote, style: AppText.caption.copyWith(color: AppTheme.text2)),
    ];
  }

  // 5 -------------------------------------------------------------------------------------------------------------
  List<Widget> _conditions() {
    final c = _d.conditions;
    void set(ClubRideConditions n) => setState(() => _d.conditions = n);
    return [
      Text('CoRoute checks these from each rider\'s verified riding and Garage bike. Never speed, score, SOS or medical details.', style: AppText.body.copyWith(color: AppTheme.text2)),
      const SizedBox(height: 8),
      _stepper('Road level', c.minLevel, 1, 6, (v) => set(c.copyWith(minLevel: v)), show: (v) => v <= 1 ? 'Any' : ClubRideConditions.levelName(v)),
      _stepper('Verified km', c.minKm, 0, 50000, (v) => set(c.copyWith(minKm: v)), step: 500, show: (v) => v == 0 ? 'Any' : ClubRideBudget.amount(v)),
      _stepper('Finished rides', c.minRides, 0, 200, (v) => set(c.copyWith(minRides: v)), show: (v) => v == 0 ? 'Any' : '$v'),
      _stepper('Bike cc', c.minCc, 0, 1500, (v) => set(c.copyWith(minCc: v)), step: 50, show: (v) => v == 0 ? 'Any' : '$v'),
      const DsSectionHeader('BIKE TYPE'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in clubRideBikeTypes.entries)
          FilterChip(
            key: Key('cr_bike_${e.key}'),
            label: Text(e.value),
            selected: c.bikeTypes.contains(e.key),
            onSelected: (on) => set(c.copyWith(bikeTypes: on ? [...c.bikeTypes, e.key] : c.bikeTypes.where((b) => b != e.key).toList())),
          ),
      ]),
      const DsSectionHeader('RIDERS CONFIRM'),
      DsSwitchRow(label: 'Full riding gear', value: c.gearTick, onChanged: (v) => set(c.copyWith(gearTick: v))),
      DsSwitchRow(label: 'Licence, RC, insurance, PUC', value: c.papersTick, onChanged: (v) => set(c.copyWith(papersTick: v))),
      DsSwitchRow(label: 'Rain gear', value: c.rainTick, onChanged: (v) => set(c.copyWith(rainTick: v))),
      DsSwitchRow(
        label: 'Let riders ask anyway',
        subtitle: 'A rider who misses a condition can still ask; you decide',
        value: c.allowAskAnyway,
        onChanged: (v) => set(c.copyWith(allowAskAnyway: v)),
        divider: false,
      ),
    ];
  }

  // 6 -------------------------------------------------------------------------------------------------------------
  List<String> _items(String v) => v.split(RegExp(r'[,\n]')).map((e) => e.trim()).where((e) => e.isNotEmpty).take(ClubRideLimits.includedMax).toList();

  List<Widget> _about() => [
        _field('cr_host_about', 'Description', _d.about, ClubRideLimits.aboutMax, (v) => _d.about = v, lines: 5),
        const DsSectionHeader('PACE'),
        DsSegment<ClubRidePace>(values: ClubRidePace.values, selected: _d.pace, label: (p) => p.label, onChanged: (p) => setState(() => _d.pace = p)),
        const SizedBox(height: 12),
        _field('cr_host_incl', 'Included (comma between items)', _d.included.join(', '), 400, (v) => _d.included = _items(v), hint: 'Like "Breakfast stop, Group photos"'),
        _field('cr_host_notincl', 'Not included', _d.notIncluded.join(', '), 400, (v) => _d.notIncluded = _items(v)),
        if (_d.kind.hasDayPlan) ...[
          const DsSectionHeader('DAY PLAN'),
          // v3.62 trip planner (agent B): with the planner on, the days are planned on the ride page (Plan the days:
          // stops, stays, Plan B, carry list) once the ride exists; the old one-line-per-stop text stays for switch off.
          if (TripPlannerService.enabled)
            Text(
              'After the ride is listed, open it and tap "Plan the days" to add stops, overnight stays, a weather Plan B and a carry list.',
              key: const Key('cr_host_plan_days_note'),
              style: AppText.body.copyWith(color: AppTheme.text2),
            )
          else ...[
            Text('One line per stop, like "6:00 Leave the meet area". Start a new day with "Day 2".', style: AppText.caption.copyWith(color: AppTheme.text2)),
            _field('cr_host_dayplan', 'Day plan', _dayPlanText(), 1500, (v) => _d.dayPlan = _parseDayPlan(v), lines: 6),
          ],
        ],
        const DsSectionHeader('QUESTIONS RIDERS ASK'),
        for (final f in _d.faq)
          DsListRow(
            label: f.q,
            value: f.a,
            trailing: IconButton(tooltip: 'Remove question', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _d.faq = _d.faq.where((x) => x != f).toList())),
          ),
        if (_d.faq.length < ClubRideLimits.faqMax) ...[
          TextField(controller: _faqQ, maxLength: 120, decoration: const InputDecoration(labelText: 'Question')),
          TextField(controller: _faqA, maxLength: 180, decoration: const InputDecoration(labelText: 'Answer')),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                final q = _faqQ.text.trim(), a = _faqA.text.trim();
                if (q.isEmpty || a.isEmpty) return;
                setState(() {
                  _d.faq = [..._d.faq, FaqItem(q, a)];
                  _faqQ.clear();
                  _faqA.clear();
                });
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add the question'),
            ),
          ),
        ],
      ];

  String _dayPlanText() => [
        for (final d in _d.dayPlan) ...[d.day, for (final i in d.items) '${i.$1} ${i.$2}'.trim()],
      ].join('\n');

  static List<DayPlanDay> _parseDayPlan(String v) {
    final out = <DayPlanDay>[];
    String day = 'Day 1';
    var items = <(String, String)>[];
    for (final raw in v.split('\n')) {
      final l = raw.trim();
      if (l.isEmpty) continue;
      if (RegExp(r'^day\s*\d+', caseSensitive: false).hasMatch(l)) {
        if (items.isNotEmpty) out.add(DayPlanDay(day, items));
        day = l.length > 40 ? l.substring(0, 40) : l;
        items = [];
        continue;
      }
      final m = RegExp(r'^(\d{1,2}[:.]\d{2})\s+(.+)$').firstMatch(l);
      items.add(m == null ? ('', l) : (m.group(1)!.replaceAll('.', ':'), m.group(2)!));
    }
    if (items.isNotEmpty) out.add(DayPlanDay(day, items));
    return out.take(14).toList();
  }

  // 7 -------------------------------------------------------------------------------------------------------------
  List<Widget> _safety() => [
        Text('Name the lead, middle riders and sweeper from the roster once riders are in.', style: AppText.body.copyWith(color: AppTheme.text2)),
        const DsSectionHeader('REGROUP POINTS'),
        for (final r in _d.regroups)
          DsListRow(
            icon: Icons.flag_circle_rounded,
            label: r.name,
            trailing: IconButton(tooltip: 'Remove regroup point', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _d.regroups = _d.regroups.where((x) => x != r).toList())),
          ),
        if (_d.regroups.length < ClubRideLimits.stopsMax)
          Row(children: [
            Expanded(child: TextField(controller: _regroupName, maxLength: ClubRideLimits.placeMax, decoration: const InputDecoration(labelText: 'Regroup point'))),
            IconButton(
              tooltip: 'Add regroup point',
              icon: const Icon(Icons.add_circle_rounded),
              onPressed: () {
                final n = _regroupName.text.trim();
                if (n.isEmpty) return;
                final p = ClubRideText.problem(n);
                if (p.isNotEmpty) {
                  setState(() => _problem = p);
                  return;
                }
                setState(() {
                  _d.regroups = [..._d.regroups, RegroupPoint(n, 0)];
                  _regroupName.clear();
                });
              },
            ),
          ]),
        const SizedBox(height: 8),
        _field('cr_host_weather', 'Weather and cancel note', _d.weatherNote, ClubRideLimits.weatherMax, (v) => _d.weatherNote = v, lines: 2, hint: 'Like "If it rains hard at 5 am, we move to Sunday"'),
        Text('On ride day, SOS, crash alerts and Emergency work as on every CoRoute ride.', style: AppText.caption.copyWith(color: AppTheme.text2)),
      ];

  // 8 -------------------------------------------------------------------------------------------------------------
  List<Widget> _review() {
    _syncBudget();
    final total = ClubRideBudget.total(_d.budget);
    final preview = ClubRideCardData(
      rideId: 'crd_0000000000000000',
      crewId: widget.crewId,
      title: _d.title.trim().isEmpty ? _kind.label : _d.title.trim(),
      startAt: _d.startAt ?? DateTime.now(),
      endAt: _d.endAt,
      kind: _d.kind,
      audience: _d.audience,
      clubName: widget.clubName,
      coverArt: _d.coverArt,
      meetArea: _d.meetArea.trim(),
      destName: _d.destName.trim(),
      seats: _d.seats,
      budgetTotal: total,
      minLevel: _d.conditions.minLevel,
    );
    void jump(HostStep s) => setState(() {
          _problem = '';
          _step = s;
        });
    return [
      ExcludeSemantics(child: ClubRideCard(ride: preview, onTap: () {}, showClub: false)),
      const SizedBox(height: 12),
      DsListRow(label: 'Kind', value: _d.kind.label, onTap: () => jump(HostStep.basics)),
      DsListRow(label: 'When', value: _d.startAt == null ? 'Not set' : ClubRideWords.when(_d.startAt!, end: _d.endAt), onTap: () => jump(HostStep.where)),
      if (_d.kind.hasMeetPoint) DsListRow(label: 'Meet area', value: _d.meetArea.isEmpty ? 'Not set' : _d.meetArea, onTap: () => jump(HostStep.where)),
      DsListRow(label: 'Who can come', value: '${_kind.audienceLabel(_d.audience)}, ${_d.seats} seats', onTap: () => jump(HostStep.who)),
      DsListRow(label: 'Joining', value: _d.autoApproval ? 'At once' : 'You approve', onTap: () => jump(HostStep.who)),
      DsListRow(label: 'Budget', value: total > 0 ? ClubRideBudget.perRider(total) : 'No estimate', onTap: () => jump(HostStep.budget)),
      DsListRow(label: 'Conditions', value: _d.conditions.summary(), onTap: () => jump(HostStep.conditions)),
      DsListRow(label: 'Pace', value: _d.pace.label, onTap: () => jump(HostStep.about), divider: false),
      const SizedBox(height: 8),
      if (_d.audience == ClubRideAudience.public)
        Text("If this is the club's first public ride, the CoRoute team checks it before it shows in Explore.", style: AppText.caption.copyWith(color: AppTheme.text2)),
      Text(ClubRideBudget.footnote, style: AppText.caption.copyWith(color: AppTheme.text2)),
    ];
  }
}
