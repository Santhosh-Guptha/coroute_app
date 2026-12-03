import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/club_join_rules_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/club_eligibility.dart';
import '../../domain/social/club_fields.dart';
import '../road_cred/rew_levels_screen.dart';
import '../road_cred/road_cred_widgets.dart';
import 'club_page_screen.dart';
import 'club_widgets_v362.dart';

/// Patch names for the checklist ("Ghats explorer patch"), from my own Road cred when loaded.
Map<String, String> clubBadgeNames(BuildContext context) {
  final s = context.read<RoadCredService?>()?.summary;
  return {for (final b in s?.badges ?? const []) if (b.name != null && !b.isMystery) b.id: b.displayName};
}

/// One condition of the checklist: a tick or a gap, the plain need, and the rider's own number.
class ClubCheckRow extends StatelessWidget {
  const ClubCheckRow({super.key, required this.check, this.badgeNames = const {}});
  final EligibilityCheck check;
  final Map<String, String> badgeNames;

  @override
  Widget build(BuildContext context) {
    final label = check.label(badgeNames: badgeNames);
    final you = check.youLine;
    return Semantics(
      label: '${check.ok ? 'Met' : 'Not yet'}: $label${you.isEmpty ? '' : '. $you'}',
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Icon(check.ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: check.ok ? AppTheme.accentText : AppTheme.warnText),
            const SizedBox(width: 10),
            Expanded(child: Text(label, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
            if (you.isNotEmpty) ...[
              const SizedBox(width: 8),
              Flexible(child: Text(you, textAlign: TextAlign.end, style: AppText.caption.copyWith(color: check.ok ? AppTheme.text2 : AppTheme.warnText))),
            ],
          ]),
        ),
      ),
    );
  }
}

/// The club's stamp with its name and a line under it.
class _ClubHead extends StatelessWidget {
  const _ClubHead({required this.name, this.photoUrl, required this.line, this.look});
  final String name;
  final String? photoUrl;
  final String line;
  final ClubLook? look;
  @override
  Widget build(BuildContext context) => Row(children: [
        ClubStamp(name: name, photoUrl: photoUrl, size: 72, look: look),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            if (line.isNotEmpty) Text(line, style: AppText.caption),
          ]),
        ),
      ]);
}

Widget _leadRow(BuildContext context, EligibilityCheck lead, Map<String, String> names) => Padding(
      padding: const EdgeInsets.only(top: Space.s8),
      child: DsCard(
        key: const Key('club_join_lead'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(rcT('v362.club.join.lead', {'level': lead.label(badgeNames: names)}), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
          Text(lead.ok ? rcT('v362.club.join.leadOk') : rcT('v362.club.join.leadLater'), style: AppText.caption),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RewLevelsScreen())),
            child: Text(rcT('v362.club.join.howToEarn')),
          ),
        ]),
      ),
    );

/// v3.62 wave 2 Club_JoinRules ("Before you join"): the club's conditions with the rider's own ticks ("You qualify",
/// "4 of 4 met"), the separate level to lead club rides, then Join (public) or Ask to join (private). Behind
/// `clubJoinRules`. v3.62 round 2 (switch `redesignV362`): the club's house rules show under the checklist, and when
/// the club asks for it, Join waits for "I have read the house rules" and sends `{acceptRules: true}`. Pops with the
/// join status (MEMBER / REQUESTED) or null.
class ClubJoinRulesScreen extends StatefulWidget {
  const ClubJoinRulesScreen({
    super.key,
    required this.crewId,
    required this.clubName,
    this.photoUrl,
    this.riders = 0,
    required this.eligibility,
    this.isPublic = true,
    this.houseRules = ClubHouseRules.none,
    this.look,
  });
  final String crewId;
  final String clubName;
  final String? photoUrl;
  final int riders;
  final EligibilityResult eligibility;
  final bool isPublic;
  final ClubHouseRules houseRules;
  final ClubLook? look;

  @override
  State<ClubJoinRulesScreen> createState() => _ClubJoinRulesScreenState();
}

class _ClubJoinRulesScreenState extends State<ClubJoinRulesScreen> {
  bool _busy = false;
  bool _ticked = false;

  bool get _mustTick => widget.houseRules.mustAccept && clubsV362OnNow(context);

  Future<void> _join() async {
    setState(() => _busy = true);
    final status = await joinClub(context, widget.crewId, houseRules: widget.houseRules, clubName: widget.clubName, accepted: _mustTick && _ticked);
    if (!mounted) return;
    setState(() => _busy = false);
    if (status != null) Navigator.pop(context, status);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.eligibility;
    final names = clubBadgeNames(context);
    return RcPage(
      title: rcT('v362.club.join.title'),
      subtitle: rcT('v362.club.join.sub', {'club': widget.clubName}),
      bottom: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DsButton(
          key: const Key('club_join_confirm'),
          label: _busy ? 'Please wait…' : (widget.isPublic ? rcT('v362.club.join.cta') : rcT('v362.club.join.ask')),
          icon: Icons.group_add_rounded,
          onPressed: _busy || (_mustTick && !_ticked) ? null : _join,
        ),
        TextButton(style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => Navigator.pop(context), child: Text(rcT('v362.club.join.notNow'))),
      ]),
      children: [
        _ClubHead(name: widget.clubName, photoUrl: widget.photoUrl, look: widget.look, line: widget.riders > 0 ? '${widget.riders} ${widget.riders == 1 ? 'rider' : 'riders'}' : ''),
        const SizedBox(height: Space.s16),
        DsCard(
          key: const Key('club_join_checklist'),
          accent: e.qualifies,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(e.headline, key: const Key('club_join_headline'), style: AppText.title.copyWith(fontWeight: FontWeight.w800, color: e.qualifies ? AppTheme.accentText : AppTheme.text)),
              ),
              Text(e.countLine, style: AppText.label),
            ]),
            const SizedBox(height: 4),
            for (final c in [...e.met, ...e.missing]) ClubCheckRow(key: Key('club_check_${c.key}'), check: c, badgeNames: names),
          ]),
        ),
        if (e.lead != null) _leadRow(context, e.lead!, names),
        if (!widget.houseRules.isEmpty && clubsV362On(context)) ...[
          const SizedBox(height: Space.s12),
          DsCard(
            key: const Key('club_join_house_rules'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rcT('v362.club.houseRules.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              ClubHouseRulesList(rules: widget.houseRules.rules),
              if (_mustTick) ClubRulesCheckbox(value: _ticked, onChanged: (v) => setState(() => _ticked = v)),
            ]),
          ),
        ],
        const RcFairPlay(speed: false),
      ],
    );
  }
}

/// v3.62 wave 2 Club_NotYet ("Almost there"): what is met and what is still missing, with the rider's own numbers;
/// "Remind me when I qualify" and, when the admins allow it, "Ask the admin anyway" (sends a join request). The
/// board's "Rides that close the gap" needs a gateway list that does not exist yet, so it is not drawn. Pops with
/// the join status (REQUESTED) or null.
class ClubNotYetScreen extends StatefulWidget {
  const ClubNotYetScreen({super.key, required this.crewId, required this.clubName, this.photoUrl, required this.eligibility, this.houseRules = ClubHouseRules.none});
  final String crewId;
  final String clubName;
  final String? photoUrl;
  final EligibilityResult eligibility;

  /// v3.62: "Ask the admin anyway" asks for the house rules first when the club requires them.
  final ClubHouseRules houseRules;

  @override
  State<ClubNotYetScreen> createState() => _ClubNotYetScreenState();
}

class _ClubNotYetScreenState extends State<ClubNotYetScreen> {
  bool _busy = false;

  Future<void> _remind() async {
    final jr = context.read<ClubJoinRulesService?>();
    if (jr == null) return;
    final ok = await jr.remindWhenEligible(widget.crewId);
    if (!mounted) return;
    showAppToast(context, ok ? rcT('v362.club.notYet.reminded') : rcT('v362.rc.notSaved'), error: !ok);
  }

  Future<void> _ask() async {
    setState(() => _busy = true);
    final status = await joinClub(context, widget.crewId, houseRules: widget.houseRules, clubName: widget.clubName);
    if (!mounted) return;
    setState(() => _busy = false);
    if (status != null) Navigator.pop(context, status);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.eligibility;
    final names = clubBadgeNames(context);
    final reminded = context.watch<ClubJoinRulesService?>()?.remindSet(widget.crewId) ?? false;
    return RcPage(
      title: rcT('v362.club.notYet.title'),
      subtitle: widget.clubName,
      bottom: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DsButton(
          key: const Key('club_not_yet_remind'),
          label: reminded ? rcT('v362.club.notYet.reminded') : rcT('v362.club.notYet.remind'),
          icon: reminded ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
          onPressed: reminded ? null : _remind,
        ),
        if (e.allowApprovalOverride) ...[
          const SizedBox(height: 8),
          DsButton(
            key: const Key('club_not_yet_ask'),
            label: _busy ? 'Please wait…' : rcT('v362.club.notYet.ask'),
            tone: DsButtonTone.outline,
            onPressed: _busy ? null : _ask,
          ),
          const SizedBox(height: 4),
          Text(rcT('v362.club.notYet.approval'), textAlign: TextAlign.center, style: AppText.caption),
        ],
      ]),
      children: [
        _ClubHead(name: widget.clubName, photoUrl: widget.photoUrl, line: e.countLine),
        const SizedBox(height: Space.s16),
        RcVoice(title: e.headline, sub: rcT('v362.club.notYet.sub')),
        const SizedBox(height: Space.s12),
        DsCard(
          key: const Key('club_not_yet_checklist'),
          child: Column(children: [for (final c in [...e.met, ...e.missing]) ClubCheckRow(key: Key('club_check_${c.key}'), check: c, badgeNames: names)]),
        ),
        if (e.lead != null) _leadRow(context, e.lead!, names),
      ],
    );
  }
}

/// v3.62 wave 2 Club_AboutRules ("Know the pack"): the about text, when the club started, how to get in, who can
/// join, and (round 2, switch `redesignV362`) the house rules with "You accepted these on …" for a member, or an
/// "Accept the house rules" button when the rules changed since (POST /crews/:id/rules/accept).
class ClubAboutRulesScreen extends StatefulWidget {
  const ClubAboutRulesScreen({
    super.key,
    required this.clubName,
    this.photoUrl,
    this.description = '',
    this.isPublic = true,
    this.createdAt = 0,
    this.rules,
    this.crewId = '',
    this.houseRules = ClubHouseRules.none,
    this.member = false,
    this.rulesAcceptedAt = 0,
    this.rulesAccepted = false,
    this.look,
  });
  final String clubName;
  final String? photoUrl;
  final String description;
  final bool isPublic;
  final int createdAt;
  final JoinRules? rules;
  final String crewId;
  final ClubHouseRules houseRules;
  final bool member;
  final int rulesAcceptedAt;
  final bool rulesAccepted;
  final ClubLook? look;

  @override
  State<ClubAboutRulesScreen> createState() => _ClubAboutRulesScreenState();
}

class _ClubAboutRulesScreenState extends State<ClubAboutRulesScreen> {
  static const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  late int _acceptedAt = widget.rulesAcceptedAt;
  late bool _accepted = widget.rulesAccepted;
  bool _busy = false;

  Future<void> _accept() async {
    final crews = context.read<CrewsService?>();
    if (crews == null || widget.crewId.isEmpty) return;
    setState(() => _busy = true);
    final (at, err) = await crews.acceptRules(widget.crewId);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (err == null) {
        _acceptedAt = at;
        _accepted = true;
      }
    });
    showAppToast(context, err?.message ?? rcT('v362.club.houseRules.acceptedNow'), error: err != null);
  }

  Widget _houseRulesCard() {
    final hr = widget.houseRules;
    return DsCard(
      key: const Key('club_about_house_rules'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(rcT('v362.club.houseRules.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        ClubHouseRulesList(rules: hr.rules),
        if (widget.member && _accepted && _acceptedAt > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(children: [
              Icon(Icons.check_circle_rounded, size: 18, color: AppTheme.accentText),
              const SizedBox(width: 6),
              Expanded(child: Text(rcT('v362.club.houseRules.accepted', {'date': clubDate(_acceptedAt)}), key: const Key('club_rules_accepted_on'), style: AppText.label)),
            ]),
          )
        else if (widget.member) ...[
          if (_acceptedAt > 0) Padding(padding: const EdgeInsets.only(top: 6), child: Text(rcT('v362.club.houseRules.changed'), style: AppText.caption.copyWith(color: AppTheme.warnText))),
          const SizedBox(height: 6),
          DsButton(key: const Key('club_rules_accept'), label: _busy ? 'Please wait…' : rcT('v362.club.houseRules.accept'), tone: DsButtonTone.outline, onPressed: _busy ? null : _accept),
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final clubName = widget.clubName;
    final description = widget.description;
    final isPublic = widget.isPublic;
    final createdAt = widget.createdAt;
    final started = createdAt > 0 ? DateTime.fromMillisecondsSinceEpoch(createdAt) : null;
    final r = widget.rules;
    return RcPage(
      title: rcT('v362.club.aboutRules.screen'),
      subtitle: clubName,
      children: [
        Center(child: ClubStamp(name: clubName, photoUrl: widget.photoUrl, size: 96, look: widget.look)),
        const SizedBox(height: Space.s12),
        RcVoice(title: rcT('v362.club.aboutRules.title'), sub: rcT('v362.club.aboutRules.sub')),
        const SizedBox(height: Space.s12),
        DsCard(
          key: const Key('club_about_full'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(rcT('v362.club.about.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(description.isEmpty ? rcT('v362.club.about.empty') : description, style: AppText.body.copyWith(color: AppTheme.text2)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (started != null) DsChip('Started ${_months[started.month - 1]} ${started.year}'),
              DsChip(isPublic ? 'Open to join' : 'Riders ask to join'),
            ]),
          ]),
        ),
        if (r != null && !r.isEmpty) ...[
          const SizedBox(height: Space.s12),
          DsCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rcT('v362.club.who.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [for (final l in r.previewLines(badgeNames: clubBadgeNames(context))) DsChip(l)]),
              const SizedBox(height: 6),
              Text(rcT('v362.club.rules.only'), style: AppText.caption),
            ]),
          ),
        ],
        if (!widget.houseRules.isEmpty && clubsV362On(context)) ...[
          const SizedBox(height: Space.s12),
          _houseRulesCard(),
        ],
      ],
    );
  }
}
