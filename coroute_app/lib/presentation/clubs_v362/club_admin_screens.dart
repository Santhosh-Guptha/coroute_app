import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/club_join_rules_service.dart';
import '../../data/services/crews_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/road_cred_service.dart';
import '../../domain/road_cred/badges.dart';
import '../../domain/road_cred/club_eligibility.dart';
import '../../domain/road_cred/road_cred_levels.dart';
import '../../domain/social/club_fields.dart';
import '../../domain/social/community_hub.dart';
import '../../domain/social/crew_rules.dart';
import '../map_places/place_review_sheet.dart' show PlaceReviewSheet;
import '../road_cred/road_cred_widgets.dart';
import '../social/community_widgets.dart';
import '../widgets/feature_switch.dart';
import 'club_join_screens.dart';
import 'club_widgets_v362.dart';

/// v3.62 "Club look" on Club_EditClub and Club_CreateClub (switch `redesignV362`): the stamp ink (the gateway's
/// `teal | rust | gold`, or the default), the ring text (up to 28 characters; empty uses the club name) and the page
/// accent (`sunrise | monsoon | night`, or the default). Controlled: [onChanged] gets the new look.
class ClubLookEditor extends StatelessWidget {
  const ClubLookEditor({super.key, required this.look, required this.ring, required this.onChanged, this.ringError});
  final ClubLook look;
  final TextEditingController ring;
  final ValueChanged<ClubLook> onChanged;
  final String? ringError;

  Widget _chip(String key, String label, bool selected, VoidCallback onTap, {Color? dot}) => ChoiceChip(
        key: Key(key),
        avatar: dot == null ? null : Container(width: 16, height: 16, decoration: BoxDecoration(shape: BoxShape.circle, color: dot)),
        label: Text(label),
        selected: selected,
        // v3.62 polish: the checkmark replaced the colour dot; chips with a dot keep the dot.
        showCheckmark: dot == null,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onTap(),
      );

  @override
  Widget build(BuildContext context) => Column(
        key: const Key('club_look'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(rcT('v362.club.look.ink'), style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            _chip('club_look_ink_default', rcT('v362.club.look.default'), look.ink == null, () => onChanged(look.copyWith(clearInk: true)), dot: clubInkColor(null)),
            for (final i in ClubInk.values) _chip('club_look_ink_${i.wire}', i.label, look.ink == i, () => onChanged(look.copyWith(ink: i)), dot: clubInkColor(i)),
          ]),
          const SizedBox(height: Space.s12),
          TextField(
            key: const Key('club_look_ring'),
            controller: ring,
            maxLength: ClubLook.ringTextMax,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(labelText: rcT('v362.club.look.ring'), helperText: rcT('v362.club.look.ringHint'), helperMaxLines: 2, errorText: ringError, errorMaxLines: 2),
          ),
          const SizedBox(height: Space.s8),
          Text(rcT('v362.club.look.accent'), style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            _chip('club_look_accent_default', rcT('v362.club.look.default'), look.accent == null, () => onChanged(look.copyWith(clearAccent: true))),
            for (final a in ClubAccent.values) _chip('club_look_accent_${a.wire}', a.label, look.accent == a, () => onChanged(look.copyWith(accent: a)), dot: clubAccentColors(a)[1]),
          ]),
        ],
      );
}

/// The look with the ring text typed so far (empty = the club name).
ClubLook clubLookWithRing(ClubLook look, String ring) => ring.trim().isEmpty ? look.copyWith(clearRing: true) : look.copyWith(ringText: ring.trim().toUpperCase());

/// v3.62 picks a cover from the gallery, frames it (Club_AdjustCover) and sends it with POST /crews/:id/cover. The
/// same path as the club picture (gallery, up to 2048 px, no location metadata), JPEG / PNG / WebP up to 2 MB.
/// Returns the new cover, or null (cancelled or refused; the reason is shown).
Future<ClubCover?> pickAndUploadCover(BuildContext context, String crewId) async {
  final crews = context.read<CrewsService>();
  Uint8List bytes;
  try {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048, imageQuality: 85, requestFullMetadata: false);
    if (f == null) return null;
    bytes = await f.readAsBytes();
  } catch (_) {
    if (context.mounted) showAppToast(context, 'Could not open your photos.', error: true);
    return null;
  }
  if (!context.mounted) return null;
  final mime = PlaceReviewSheet.photoMimeOf(bytes);
  if (mime == null || bytes.length > PlaceReviewSheet.maxPhotoBytes) {
    showAppToast(context, ClubFieldError.from(status: mime == null ? 415 : 413, code: mime == null ? 'UNSUPPORTED_PHOTO' : 'PHOTO_TOO_LARGE', fallback: '').message, error: true);
    return null;
  }
  final crop = await Navigator.of(context).push<CoverCrop>(MaterialPageRoute(builder: (_) => ClubAdjustCoverScreen.fromBytes(bytes)));
  if (crop == null || !context.mounted) return null;
  final (cover, err) = await crews.uploadCover(crewId, bytes, mime, crop: crop);
  if (!context.mounted) return cover;
  showAppToast(context, err?.message ?? rcT('v362.club.cover.saved'), error: err != null);
  return cover;
}

/// v3.62 Club_Eligibility opened with the club's saved conditions read back first (GET /crews/:id/join-rules,
/// switch `clubJoinRules`); without an answer (off, offline, not a member) it opens with [fallback]. Read before the
/// screen opens, so a late answer never overwrites what the admin has started to change. Pops the saved rules.
Future<JoinRules?> openClubEligibility(BuildContext context, {required String crewId, required String clubName, JoinRules fallback = JoinRules.none, int members = 0}) async {
  // v3.62 read (not watched): this runs from a tap, outside build.
  final jr = context.featureOnNow(FeatureFlagsService.clubJoinRulesFlag) ? context.read<ClubJoinRulesService?>() : null;
  final saved = await jr?.loadRules(crewId);
  if (!context.mounted) return null;
  return Navigator.of(context).push<JoinRules>(MaterialPageRoute(
    builder: (_) => ClubEligibilityScreen(crewId: crewId, clubName: clubName, initial: saved?.rules ?? fallback, members: members),
  ));
}

/// v3.62 Club_EditClub ("Tune up the club"), admins and co-admins (switch `redesignV362`):
///  * the cover (add, adjust the framing, remove) and the club picture with a live stamp preview;
///  * name and about (the admin only, and not for an operator's club: the gateway keeps those for them);
///  * the club look (ink, ring text, accent), saved with PATCH /crews/:id;
///  * house rules (up to 10 × 140, edit, reorder, remove with undo) and "Riders accept the rules to join";
///  * "Who can join" (switch `clubJoinRules`).
/// The club fields go in their own PATCH, never mixed with name or about (a mixed body needs the admin). The
/// gateway's 400 codes are shown in plain words, a bad rule under that rule. Pops true when anything was saved.
class ClubEditScreen extends StatefulWidget {
  const ClubEditScreen({super.key, required this.crew, this.eligibility});
  final CrewDetail crew;
  final EligibilityResult? eligibility;

  @override
  State<ClubEditScreen> createState() => _ClubEditScreenState();
}

class _ClubEditScreenState extends State<ClubEditScreen> {
  late final TextEditingController _name = TextEditingController(text: widget.crew.name);
  late final TextEditingController _about = TextEditingController(text: widget.crew.description);
  late final TextEditingController _ring = TextEditingController(text: widget.crew.look.ringText ?? '');
  late JoinRules _rules = widget.eligibility?.rules ?? JoinRules.none;
  late ClubLook _look = widget.crew.look;
  late HouseRulesDraft _house = HouseRulesDraft(widget.crew.houseRules.rules);
  late bool _requireAccept = widget.crew.houseRules.requireAccept;
  late ClubCover? _cover = widget.crew.cover;
  final Map<int, String> _ruleErrors = {};
  String? _ringError;
  bool _busy = false;
  bool _coverBusy = false;
  bool _changed = false;

  bool get _canEditBasics => widget.crew.isAdmin && !widget.crew.club;

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    _ring.dispose();
    super.dispose();
  }

  ClubLook get _lookNow => clubLookWithRing(_look, _ring.text);

  Future<void> _save() async {
    final c = widget.crew;
    final crews = context.read<CrewsService>();
    final name = CrewRules.clean(_name.text);
    final about = CrewRules.clean(_about.text);
    final basics = _canEditBasics && (name != c.name || about != c.description);
    if (basics) {
      final err = CrewRules.checkName(_name.text) ?? CrewRules.checkDescription(_about.text);
      if (err != null) return showAppToast(context, err, error: true);
    }
    final ringErr = ClubLook.ringProblem(_ring.text);
    final ruleErrs = {for (var i = 0; i < _house.rules.length; i++) i: ?HouseRule.problem(_house.rules[i])};
    setState(() {
      _ringError = ringErr;
      _ruleErrors
        ..clear()
        ..addAll(ruleErrs);
    });
    if (ringErr != null || ruleErrs.isNotEmpty) return showAppToast(context, ringErr ?? 'Rule ${ruleErrs.keys.first + 1}: ${ruleErrs.values.first}', error: true);
    final look = _lookNow;
    final lookChanged = look != c.look;
    final rulesChanged = !_house.sameAs(c.houseRules.rules);
    final requireChanged = _requireAccept != c.houseRules.requireAccept;
    setState(() => _busy = true);
    if (basics) {
      final res = await crews.update(c.crewId, name: name == c.name ? null : name, description: about == c.description ? null : about);
      if (!mounted) return;
      if (res != null) {
        setState(() => _busy = false);
        return showAppToast(context, res, error: true);
      }
      _changed = true;
    }
    if (lookChanged || rulesChanged || requireChanged) {
      final (_, err) = await crews.updateClub(
        c.crewId,
        look: lookChanged ? look : null,
        houseRules: rulesChanged ? _house.rules : null,
        requireRulesAccept: requireChanged ? _requireAccept : null,
      );
      if (!mounted) return;
      if (err != null) {
        setState(() {
          _busy = false;
          // v3.62: TEXT_NOT_ALLOWED (abusive words) also marks its rule / the ring text.
          if ((err.code == 'BAD_RULE' || err.code == 'TEXT_NOT_ALLOWED') && err.index != null) _ruleErrors[err.index!] = err.message;
          if (err.code == 'RING_TEXT' || ((err.code == 'BAD_LOOK' || err.code == 'TEXT_NOT_ALLOWED') && err.key == 'ringText')) _ringError = err.message;
        });
        return showAppToast(context, err.message, error: true);
      }
      _changed = true;
    }
    setState(() => _busy = false);
    showAppToast(context, rcT('v362.club.edit.saved'));
    Navigator.pop(context, _changed);
  }

  Future<void> _photo() async {
    final err = await pickCommunityPhoto(context, widget.crew.crewId);
    if (!mounted) return;
    if (err != null) showAppToast(context, err, error: true);
    _changed = true;
  }

  Future<void> _whoCanJoin() async {
    final saved = await openClubEligibility(context, crewId: widget.crew.crewId, clubName: widget.crew.name, fallback: _rules, members: widget.crew.members.length);
    if (saved != null && mounted) {
      setState(() => _rules = saved);
      _changed = true;
    }
  }

  // ---- cover ----

  Future<void> _addCover() async {
    setState(() => _coverBusy = true);
    final cover = await pickAndUploadCover(context, widget.crew.crewId);
    if (!mounted) return;
    setState(() {
      _coverBusy = false;
      if (cover != null) {
        _cover = cover;
        _changed = true;
      }
    });
  }

  Future<void> _adjustCover() async {
    final cover = _cover;
    final api = context.read<ApiClient?>();
    if (cover == null || api == null) return;
    final crews = context.read<CrewsService>();
    final crop = await Navigator.of(context).push<CoverCrop>(MaterialPageRoute(
      builder: (_) => ClubAdjustCoverScreen(image: NetworkImage(api.apiUrlOf(cover.url.substring(4)), headers: api.authHeaders), initial: cover.crop),
    ));
    if (crop == null || !mounted) return;
    setState(() => _coverBusy = true);
    final (fresh, err) = await crews.setCoverCrop(widget.crew.crewId, crop);
    if (!mounted) return;
    setState(() {
      _coverBusy = false;
      if (err == null) {
        _cover = fresh ?? ClubCover(url: cover.url, crop: crop, updatedAt: cover.updatedAt);
        _changed = true;
      }
    });
    showAppToast(context, err?.message ?? rcT('v362.club.cover.saved'), error: err != null);
  }

  Future<void> _removeCover() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove the cover?'),
        content: const Text('The club page goes back to the plain band.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          TextButton(key: const Key('club_cover_remove_confirm'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final crews = context.read<CrewsService>();
    setState(() => _coverBusy = true);
    final err = await crews.deleteCover(widget.crew.crewId);
    if (!mounted) return;
    setState(() {
      _coverBusy = false;
      if (err == null) {
        _cover = null;
        _changed = true;
      }
    });
    showAppToast(context, err?.message ?? rcT('v362.club.cover.removed'), error: err != null);
  }

  // ---- house rules ----

  Future<void> _editRule(int i) async {
    final isNew = i >= _house.rules.length;
    final text = await showAppSheet<String>(
      context,
      title: rcT('v362.club.houseRules.title'),
      isScrollControlled: true,
      builder: (ctx) => ClubRuleSheet(
        index: i,
        initial: isNew ? '' : _house.rules[i],
        onMoveUp: isNew || i == 0 ? null : () => Navigator.pop(ctx, '\u0000up'),
        onMoveDown: isNew || i >= _house.rules.length - 1 ? null : () => Navigator.pop(ctx, '\u0000down'),
      ),
    );
    if (text == null || !mounted) return;
    if (text == '\u0000up') return _move(i, -1);
    if (text == '\u0000down') return _move(i, 1);
    if (text.isEmpty) {
      if (!isNew) _remove(i);
      return;
    }
    setState(() {
      _house = isNew ? _house.add(text) : _house.replace(i, text);
      _ruleErrors.remove(i);
    });
  }

  void _move(int i, int by) => setState(() {
        _house = _house.move(i, by);
        _ruleErrors.clear();
      });

  void _remove(int i) {
    final removed = _house.rules[i];
    setState(() {
      _house = _house.removeAt(i);
      _ruleErrors.clear();
    });
    showAppToast(context, rcT('v362.club.houseRules.removed'), actionLabel: 'Undo', onAction: () {
      if (mounted) setState(() => _house = _house.insertAt(i, removed));
    });
  }

  Widget _ruleRow(int i) {
    final r = _house.rules[i];
    final err = _ruleErrors[i];
    return Padding(
      key: Key('club_rule_row_$i'),
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Semantics(
              button: true,
              label: 'Rule ${i + 1}: $r. Edit',
              excludeSemantics: true,
              onTap: () => _editRule(i),
              child: InkWell(
                key: Key('club_rule_edit_$i'),
                onTap: () => _editRule(i),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 24, child: Text('${i + 1}.', style: AppText.body.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText))),
                      Expanded(child: Text(r, style: AppText.body)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
          IconButton(key: Key('club_rule_up_$i'), tooltip: 'Move rule ${i + 1} up', icon: const Icon(Icons.arrow_upward_rounded), onPressed: i == 0 ? null : () => _move(i, -1)),
          IconButton(key: Key('club_rule_down_$i'), tooltip: 'Move rule ${i + 1} down', icon: const Icon(Icons.arrow_downward_rounded), onPressed: i >= _house.rules.length - 1 ? null : () => _move(i, 1)),
          IconButton(key: Key('club_rule_remove_$i'), tooltip: 'Remove rule ${i + 1}', icon: const Icon(Icons.delete_outline_rounded), onPressed: () => _remove(i)),
        ]),
        if (err != null) Text(err, key: Key('club_rule_error_$i'), style: AppText.caption.copyWith(color: AppTheme.sos)),
      ]),
    );
  }

  Widget _coverCard() {
    final cover = _cover;
    return DsCard(
      key: const Key('club_edit_cover'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(rcT('v362.club.edit.cover'), style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (cover != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.md),
            child: AspectRatio(
              aspectRatio: CoverCrop.aspect,
              child: ClubCoverImage(url: cover.url, crop: cover.crop, fallback: Container(color: AppTheme.tint)),
            ),
          )
        else
          Text(rcT('v362.club.cover.none'), style: AppText.caption),
        Wrap(spacing: 8, children: [
          TextButton(
            key: const Key('club_cover_add'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _coverBusy ? null : _addCover,
            child: Text(cover == null ? rcT('v362.club.cover.add') : rcT('v362.club.cover.change')),
          ),
          if (cover != null) ...[
            TextButton(key: const Key('club_cover_adjust'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _coverBusy ? null : _adjustCover, child: Text(rcT('v362.club.cover.adjust'))),
            TextButton(key: const Key('club_cover_remove'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _coverBusy ? null : _removeCover, child: Text(rcT('v362.club.cover.remove'))),
          ],
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.crew;
    final lines = _rules.previewLines(badgeNames: clubBadgeNames(context));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: RcPage(
        title: rcT('v362.club.rules.title'),
        subtitle: rcT('v362.club.edit.sub'),
        bottom: DsButton(key: const Key('club_edit_save'), label: _busy ? 'Saving…' : 'Save', icon: Icons.check_rounded, onPressed: _busy ? null : _save),
        children: [
          _coverCard(),
          const SizedBox(height: Space.s12),
          DsCard(
            child: Row(children: [
              ListenableBuilder(
                listenable: Listenable.merge([_name, _ring]),
                builder: (_, _) => ClubStamp(key: const Key('club_edit_stamp'), name: _name.text, photoUrl: c.photoUrl, size: 80, look: _lookNow),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(rcT('v362.club.edit.picture'), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  Text(rcT('v362.club.edit.pictureSub'), style: AppText.caption),
                  TextButton(key: const Key('club_edit_picture'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _photo, child: const Text('Change')),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: Space.s12),
          TextField(
            key: const Key('club_edit_name'),
            controller: _name,
            enabled: _canEditBasics,
            maxLength: CrewLimits.nameMax,
            decoration: InputDecoration(labelText: rcT('v362.club.edit.name')),
          ),
          const SizedBox(height: Space.s8),
          TextField(
            key: const Key('club_edit_about'),
            controller: _about,
            enabled: _canEditBasics,
            maxLength: CrewLimits.descriptionMax,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(labelText: rcT('v362.club.edit.about')),
          ),
          if (!_canEditBasics) Text(rcT('v362.club.edit.adminOnly'), key: const Key('club_edit_admin_only'), style: AppText.caption),
          const SizedBox(height: Space.s12),
          DsCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rcT('v362.club.look.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              ClubLookEditor(look: _look, ring: _ring, ringError: _ringError, onChanged: (l) => setState(() => _look = l)),
            ]),
          ),
          const SizedBox(height: Space.s12),
          DsCard(
            key: const Key('club_edit_rules'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rcT('v362.club.houseRules.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              Text(rcT('v362.club.houseRules.count', {'n': _house.rules.length}), style: AppText.caption),
              const SizedBox(height: 6),
              if (_house.rules.isEmpty) Text(rcT('v362.club.houseRules.empty'), style: AppText.body.copyWith(color: AppTheme.text2)),
              for (var i = 0; i < _house.rules.length; i++) _ruleRow(i),
              TextButton.icon(
                key: const Key('club_rule_add'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _house.full ? null : () => _editRule(_house.rules.length),
                icon: const Icon(Icons.add_rounded),
                label: Text(rcT('v362.club.houseRules.add')),
              ),
              DsSwitchRow(
                key: const Key('club_rules_require'),
                label: rcT('v362.club.houseRules.require'),
                subtitle: rcT('v362.club.houseRules.requireSub'),
                value: _requireAccept,
                divider: false,
                onChanged: (v) => setState(() => _requireAccept = v),
              ),
            ]),
          ),
          if (clubJoinRulesOn(context)) ...[
            const SizedBox(height: Space.s12),
            DsCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: RcRow(
                key: const Key('club_edit_who'),
                icon: Icons.verified_user_outlined,
                title: rcT('v362.club.who.title'),
                sub: lines.isEmpty ? rcT('v362.club.who.anyone') : lines.join(' · '),
                onTap: _whoCanJoin,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The minimum km choices on Club_Eligibility (0 = any).
const List<int> kEligKmChoices = [0, 500, 1000, 2000, 5000];

/// v3.62 wave 2 Club_Eligibility ("Who can join"), club admins and co-admins, switch `clubJoinRules`. Only the
/// allowed keys are offered: minimum level, verified km, finished rides, Common or Rare patches (up to 5), the level
/// to lead club rides, and whether admins can still approve anyone. Nothing about SOS, crashes, alerts, speed or
/// medical data can be picked, and the body is built by [JoinRules.toJson], which cannot carry anything else.
/// Pops with the saved rules.
class ClubEligibilityScreen extends StatefulWidget {
  const ClubEligibilityScreen({super.key, required this.crewId, required this.clubName, this.initial = JoinRules.none, this.members = 0});
  final String crewId;
  final String clubName;
  final JoinRules initial;
  final int members;

  /// The option keys the editor offers, one per allowed join-rule key (tests pin this list).
  static const List<String> optionKeys = ['minLevel', 'minKm', 'minRides', 'badgeIds', 'leadMinLevel', 'allowApprovalOverride'];

  /// The level a rider needs to lead club rides when "lead" is on (Road captain).
  static const int leadLevel = 4;

  @override
  State<ClubEligibilityScreen> createState() => _ClubEligibilityScreenState();
}

class _ClubEligibilityScreenState extends State<ClubEligibilityScreen> {
  late int _level = widget.initial.minLevel ?? 1;
  late int _km = widget.initial.minKm ?? 0;
  late int _rides = widget.initial.minRides ?? 0;
  late final Set<String> _badges = {...widget.initial.badgeIds};
  late bool _lead = (widget.initial.leadMinLevel ?? 1) > 1;
  late bool _approval = widget.initial.allowApprovalOverride;
  String _q = '';
  bool _busy = false;
  JoinRules? _saved;

  JoinRules get _rules => JoinRules(
        minLevel: _level > 1 ? _level : null,
        minKm: _km > 0 ? _km : null,
        minRides: _rides > 0 ? _rides : null,
        badgeIds: _badges.toList(),
        leadMinLevel: _lead ? ClubEligibilityScreen.leadLevel : null,
        allowApprovalOverride: _approval,
      );

  /// Common and Rare patches only (Epic and Legendary stay a surprise).
  List<RiderBadge> _catalogue(BuildContext context) {
    final all = context.watch<RoadCredService?>()?.summary?.badges ?? const <RiderBadge>[];
    return [for (final b in all) if (!b.tier.isMysteryTier) b];
  }

  Future<void> _customKm() async {
    final ctrl = TextEditingController(text: _km > 0 ? '$_km' : '');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Minimum verified km'),
        content: TextField(key: const Key('elig_km_custom_field'), controller: ctrl, keyboardType: TextInputType.number, autofocus: true, decoration: const InputDecoration(suffixText: 'km')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())), child: const Text('Set')),
        ],
      ),
    );
    ctrl.dispose();
    if (v != null && mounted) setState(() => _km = v.clamp(0, 100000));
  }

  Future<void> _save(List<RiderBadge> catalogue) async {
    final svc = context.read<ClubJoinRulesService?>();
    if (svc == null) return;
    setState(() => _busy = true);
    final rules = _rules;
    final err = await svc.saveRules(widget.crewId, rules, catalogue: catalogue.isEmpty ? null : catalogue);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (err == null) _saved = rules;
    });
    showAppToast(context, err ?? rcT('v362.club.elig.saved'), error: err != null);
  }

  Widget _section(String key, String title, List<Widget> children, {String? sub}) => Padding(
        key: Key('elig_opt_$key'),
        padding: const EdgeInsets.only(bottom: Space.s12),
        child: DsCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            if (sub != null) Text(sub, style: AppText.caption),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );

  Widget _chip(String key, String label, bool selected, VoidCallback onTap) => ChoiceChip(
        key: Key(key),
        label: Text(label),
        selected: selected,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => onTap(),
      );

  @override
  Widget build(BuildContext context) {
    final catalogue = _catalogue(context);
    final q = _q.trim().toLowerCase();
    final shown = [for (final b in catalogue) if (q.isEmpty || b.displayName.toLowerCase().contains(q) || b.hint.toLowerCase().contains(q)) b];
    final names = {for (final b in catalogue) b.id: b.displayName};
    final lines = _rules.previewLines(badgeNames: names);
    final would = context.watch<ClubJoinRulesService?>()?.wouldQualify(widget.crewId);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_saved);
      },
      child: RcPage(
        title: rcT('v362.club.elig.title'),
        subtitle: rcT('v362.club.elig.sub', {'club': widget.clubName}),
        // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text.
        bottom: FitRow(gap: 8, runGap: 8, children: [
          DsButton(
            key: const Key('elig_clear'),
            label: 'Clear all',
            tone: DsButtonTone.outline,
            onPressed: () => setState(() {
              _level = 1;
              _km = 0;
              _rides = 0;
              _badges.clear();
              _lead = false;
              _approval = true;
            }),
          ),
          DsButton(key: const Key('elig_save'), label: _busy ? 'Saving…' : rcT('v362.club.elig.save'), onPressed: _busy ? null : () => _save(catalogue)),
        ]),
        children: [
          _section('minLevel', 'Minimum rider level', [
            Wrap(spacing: 8, runSpacing: 4, children: [
              _chip('elig_level_1', 'Anyone', _level == 1, () => setState(() => _level = 1)),
              for (final r in RoadLevels.rider.skip(1)) _chip('elig_level_${r.n}', 'L${r.n} ${r.name}', _level == r.n, () => setState(() => _level = r.n)),
            ]),
            if (_level > 1 && RoadLevels.rider[_level - 1].note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(RoadLevels.rider[_level - 1].note, style: AppText.caption)),
          ]),
          _section('minKm', 'Minimum verified km', [
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final k in kEligKmChoices) _chip('elig_km_$k', k == 0 ? 'Any' : fmtThousands(k), _km == k, () => setState(() => _km = k)),
              _chip('elig_km_custom', kEligKmChoices.contains(_km) ? 'Custom' : '${fmtThousands(_km)} km', !kEligKmChoices.contains(_km), _customKm),
            ]),
          ]),
          _section('minRides', 'Minimum finished rides', [
            Row(children: [
              IconButton(key: const Key('elig_rides_minus'), tooltip: 'Fewer rides', icon: const Icon(Icons.remove_rounded), onPressed: _rides <= 0 ? null : () => setState(() => _rides = (_rides - 1).clamp(0, 1000))),
              Expanded(child: Text('$_rides finished rides', key: const Key('elig_rides_value'), textAlign: TextAlign.center, style: AppText.title)),
              IconButton(key: const Key('elig_rides_plus'), tooltip: 'More rides', icon: const Icon(Icons.add_rounded), onPressed: () => setState(() => _rides = (_rides + 1).clamp(0, 1000))),
            ]),
          ]),
          _section('badgeIds', 'Required patches', sub: 'Optional · up to ${JoinRules.maxBadges}', [
            TextField(
              key: const Key('elig_badge_search'),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search the patch list'),
              onChanged: (v) => setState(() => _q = v),
            ),
            if (catalogue.isEmpty) ClubLaterNote(rcT('v362.club.elig.noPatches')),
            for (final b in shown)
              CheckboxListTile(
                key: Key('elig_badge_${b.id}'),
                contentPadding: EdgeInsets.zero,
                value: _badges.contains(b.id),
                title: Text(b.displayName),
                subtitle: Text('${b.tier.label} · ${b.hint}'),
                onChanged: !_badges.contains(b.id) && _badges.length >= JoinRules.maxBadges
                    ? null
                    : (v) => setState(() => v == true ? _badges.add(b.id) : _badges.remove(b.id)),
              ),
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(rcT('v362.club.rules.mystery'), style: AppText.caption)),
          ]),
          _section('leadMinLevel', 'Leading club rides', [
            DsSwitchRow(
              key: const Key('elig_lead'),
              label: '${RoadLevels.riderName(ClubEligibilityScreen.leadLevel)} or above to lead club rides',
              subtitle: 'Others can still join and ride',
              value: _lead,
              divider: false,
              onChanged: (v) => setState(() => _lead = v),
            ),
          ]),
          _section('allowApprovalOverride', 'Approval', [
            DsSwitchRow(
              key: const Key('elig_approval'),
              label: 'Admins can still let anyone in by approval',
              subtitle: "Riders who don't qualify can ask",
              value: _approval,
              divider: false,
              onChanged: (v) => setState(() => _approval = v),
            ),
          ]),
          DsCard(
            key: const Key('elig_preview'),
            tinted: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(rcT('v362.club.elig.preview'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              if (lines.isEmpty) Text(rcT('v362.club.who.anyone'), style: AppText.body) else Wrap(spacing: 6, runSpacing: 6, children: [for (final l in lines) DsChip(l)]),
              const SizedBox(height: 6),
              Text(rcT('v362.club.elig.previewSub'), style: AppText.caption),
            ]),
          ),
          const SizedBox(height: Space.s12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.shield_outlined, size: 18, color: AppTheme.accentText),
            const SizedBox(width: 8),
            Expanded(child: Text(rcT('v362.club.elig.safety'), key: const Key('elig_safety'), style: AppText.caption.copyWith(color: AppTheme.text2))),
          ]),
          const SizedBox(height: Space.s12),
          if (would != null)
            Text(rcT('v362.club.elig.would', {'n': fmtThousands(would.qualify), 'of': fmtThousands(would.members)}), key: const Key('elig_would'), style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
          Text(rcT('v362.club.elig.stayIn'), style: AppText.caption),
        ],
      ),
    );
  }
}

/// v3.62 Club_CreateClub ("Ink your club stamp"), step 2 of 3 after the crew is made: the live stamp with the club
/// look (ink, ring text, accent; saved with PATCH /crews/:id on Next), the club picture and the cover (saved at once),
/// and who can join (switch `clubJoinRules`, saved). House rules are added later from Edit club. Pops when the rider
/// goes on (or skips).
class ClubCreateLookScreen extends StatefulWidget {
  const ClubCreateLookScreen({super.key, required this.crewId, required this.name});
  final String crewId;
  final String name;

  @override
  State<ClubCreateLookScreen> createState() => _ClubCreateLookScreenState();
}

class _ClubCreateLookScreenState extends State<ClubCreateLookScreen> {
  bool _picture = false;
  bool _cover = false;
  bool _busy = false;
  JoinRules _rules = JoinRules.none;
  ClubLook _look = ClubLook.none;
  final TextEditingController _ring = TextEditingController();
  String? _ringError;

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  Future<void> _photo() async {
    final err = await pickCommunityPhoto(context, widget.crewId);
    if (!mounted) return;
    if (err != null) return showAppToast(context, err, error: true);
    setState(() => _picture = true);
  }

  Future<void> _addCover() async {
    final c = await pickAndUploadCover(context, widget.crewId);
    if (c != null && mounted) setState(() => _cover = true);
  }

  Future<void> _who() async {
    final r = await openClubEligibility(context, crewId: widget.crewId, clubName: widget.name, fallback: _rules);
    if (r != null && mounted) setState(() => _rules = r);
  }

  /// Next: the look is saved when the rider picked one (a refusal stays on this step with the reason).
  Future<void> _next() async {
    final look = clubLookWithRing(_look, _ring.text);
    if (look.isDefault) return Navigator.pop(context, true);
    final p = ClubLook.ringProblem(_ring.text);
    if (p != null) return setState(() => _ringError = p);
    setState(() => _busy = true);
    final (_, err) = await context.read<CrewsService>().updateClub(widget.crewId, look: look);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ringError = err != null && (err.code == 'RING_TEXT' || err.key == 'ringText') ? err.message : null;
    });
    if (err != null) return showAppToast(context, err.message, error: true);
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final lines = _rules.previewLines(badgeNames: clubBadgeNames(context));
    return RcPage(
      title: rcT('v362.club.create.title'),
      subtitle: rcT('v362.club.create.step'),
      trailing: TextButton(key: const Key('club_create_skip'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => Navigator.pop(context, true), child: const Text('Skip')),
      bottom: DsButton(key: const Key('club_create_next'), label: _busy ? 'Saving…' : rcT('v362.club.create.next'), icon: Icons.arrow_forward_rounded, onPressed: _busy ? null : _next),
      children: [
        Text(rcT('v362.club.create.later'), style: AppText.caption),
        const SizedBox(height: Space.s12),
        DsCard(
          key: const Key('club_create_preview'),
          tinted: true,
          child: Column(children: [
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _ring,
              builder: (_, v, _) => ClubStamp(key: const Key('club_create_stamp'), name: widget.name, size: 120, look: clubLookWithRing(_look, v.text)),
            ),
            const SizedBox(height: 8),
            Text(rcT('v362.club.create.inked'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            Text(widget.name, style: AppText.body),
            const SizedBox(height: 4),
            Text(rcT('v362.club.create.inkedSub'), textAlign: TextAlign.center, style: AppText.caption),
          ]),
        ),
        const SizedBox(height: Space.s12),
        DsCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(rcT('v362.club.look.title'), style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            ClubLookEditor(look: _look, ring: _ring, ringError: _ringError, onChanged: (l) => setState(() => _look = l)),
          ]),
        ),
        const SizedBox(height: Space.s12),
        DsCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(children: [
            RcRow(key: const Key('club_create_picture'), icon: Icons.photo_camera_outlined, title: rcT('v362.club.edit.picture'), sub: _picture ? 'Added' : rcT('v362.club.edit.pictureSub'), onTap: _photo),
            RcRow(key: const Key('club_create_cover'), icon: Icons.panorama_outlined, title: rcT('v362.club.edit.cover'), sub: _cover ? 'Added' : rcT('v362.club.cover.none'), onTap: _addCover),
            if (clubJoinRulesOn(context))
              RcRow(key: const Key('club_create_who'), icon: Icons.verified_user_outlined, title: rcT('v362.club.who.title'), sub: lines.isEmpty ? rcT('v362.club.create.whoSub') : lines.join(' · '), onTap: _who),
          ]),
        ),
        const SizedBox(height: Space.s12),
        Text(rcT('v362.club.houseRules.title'), style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
        Text(rcT('v362.club.houseRules.empty'), style: AppText.caption),
      ],
    );
  }
}

/// v3.62 Club_AdjustCover ("Frame the view"): drag and zoom the photo inside the cover frame, with the circle where
/// the stamp sits. Opens on [initial] (the saved framing when adjusting) and pops the framing as the gateway takes
/// it ([CoverCrop]: zoom, and the frame's centre as a share of the picture), or null.
class ClubAdjustCoverScreen extends StatefulWidget {
  const ClubAdjustCoverScreen({super.key, required this.image, this.initial = CoverCrop.centre});
  final ImageProvider image;
  final CoverCrop initial;

  /// The slider and pinch stop here (the gateway takes up to [CoverCrop.maxZoom]).
  static const double maxZoom = 3;

  static ClubAdjustCoverScreen fromBytes(Uint8List bytes) => ClubAdjustCoverScreen(image: MemoryImage(bytes));

  @override
  State<ClubAdjustCoverScreen> createState() => _ClubAdjustCoverScreenState();
}

class _ClubAdjustCoverScreenState extends State<ClubAdjustCoverScreen> {
  final TransformationController _t = TransformationController();
  late double _zoom = widget.initial.zoom.clamp(1.0, ClubAdjustCoverScreen.maxZoom);
  Size _frame = Size.zero;
  bool _placed = false;

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  void _apply(CoverCrop c) {
    if (_frame.isEmpty) return;
    final v = c.toView(_frame.width, _frame.height);
    _t.value = Matrix4.translationValues(v.tx, v.ty, 0)..multiply(Matrix4.diagonal3Values(v.scale, v.scale, 1));
  }

  CoverCrop get _crop {
    if (_frame.isEmpty) return CoverCrop.clamped(_zoom, widget.initial.x, widget.initial.y);
    final m = _t.value;
    final tr = m.getTranslation();
    return CoverCrop.fromView(scale: m.getMaxScaleOnAxis(), tx: tr.x, ty: tr.y, w: _frame.width, h: _frame.height);
  }

  /// Zooms around the middle of the frame (the framing's centre stays where it is).
  void _setZoom(double z) {
    final c = _crop;
    setState(() => _zoom = z);
    _apply(CoverCrop.clamped(z, c.x, c.y));
  }

  @override
  Widget build(BuildContext context) => RcPage(
        title: rcT('v362.club.cover.title'),
        subtitle: rcT('v362.club.cover.sub'),
        bottom: DsButton(key: const Key('cover_use'), label: 'Use photo', onPressed: () => Navigator.pop(context, _crop)),
        children: [
          Semantics(
            label: 'Cover photo. Drag to move, pinch to zoom.',
            child: AspectRatio(
              aspectRatio: CoverCrop.aspect,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.md),
                child: LayoutBuilder(builder: (context, box) {
                  final size = Size(box.maxWidth, box.maxHeight);
                  if (size != _frame) {
                    _frame = size;
                    if (!_placed) {
                      _placed = true;
                      final start = CoverCrop.clamped(_zoom, widget.initial.x, widget.initial.y);
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _apply(start);
                      });
                    }
                  }
                  return Stack(fit: StackFit.expand, children: [
                    InteractiveViewer(
                      key: const Key('cover_viewer'),
                      transformationController: _t,
                      minScale: 1,
                      maxScale: ClubAdjustCoverScreen.maxZoom,
                      onInteractionEnd: (_) => setState(() => _zoom = _t.value.getMaxScaleOnAxis().clamp(1.0, ClubAdjustCoverScreen.maxZoom)),
                      child: SizedBox(width: size.width, height: size.height, child: Image(image: widget.image, fit: BoxFit.cover, errorBuilder: (_, _, _) => ColoredBox(color: AppTheme.tint))),
                    ),
                    IgnorePointer(
                      child: Align(
                        alignment: const Alignment(-0.8, 0.9),
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppTheme.onPrimary, width: 2)),
                        ),
                      ),
                    ),
                  ]);
                }),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(rcT('v362.club.cover.hint'), style: AppText.caption),
          const SizedBox(height: Space.s12),
          Row(children: [
            Text('Zoom', style: AppText.label),
            Expanded(child: Slider(key: const Key('cover_zoom'), min: 1, max: ClubAdjustCoverScreen.maxZoom, value: _zoom.clamp(1, ClubAdjustCoverScreen.maxZoom), label: 'Zoom', onChanged: _setZoom)),
          ]),
          Wrap(spacing: 8, children: [
            TextButton(
              key: const Key('cover_reset'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () {
                setState(() => _zoom = 1);
                _apply(CoverCrop.centre);
              },
              child: const Text('Reset'),
            ),
            TextButton(key: const Key('cover_another'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => Navigator.pop(context), child: const Text('Choose another')),
          ]),
        ],
      );
}

/// v3.62 wave 2 Club_RuleSheet ("Edit a rule"): one house rule, plain and short (no phone numbers or links), move up
/// or down, remove. v3.62: opened from Edit club's house rules (saved with PATCH /crews/:id, `houseRules`).
/// Pops with the edited text, '' to remove, or null.
class ClubRuleSheet extends StatefulWidget {
  const ClubRuleSheet({super.key, required this.index, this.initial = '', this.onMoveUp, this.onMoveDown});
  final int index;
  final String initial;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  State<ClubRuleSheet> createState() => _ClubRuleSheetState();
}

class _ClubRuleSheetState extends State<ClubRuleSheet> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done() {
    final p = HouseRule.problem(_c.text);
    if (p != null) return setState(() => _error = p);
    Navigator.pop(context, _c.text.trim());
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Rule ${widget.index + 1}', style: AppText.title.copyWith(fontWeight: FontWeight.w800)),
          Text(rcT('v362.club.houseRules.title'), style: AppText.caption),
          const SizedBox(height: 8),
          TextField(
            key: const Key('rule_text'),
            controller: _c,
            maxLength: HouseRule.maxLength,
            maxLines: 3,
            decoration: InputDecoration(labelText: 'What riders should do', errorText: _error),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          Text(rcT('v362.club.rule.hint'), style: AppText.caption),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            TextButton(key: const Key('rule_up'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: widget.onMoveUp, child: const Text('Move up')),
            TextButton(key: const Key('rule_down'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: widget.onMoveDown, child: const Text('Move down')),
          ]),
          DsButton(key: const Key('rule_done'), label: 'Done', onPressed: _done),
          const SizedBox(height: 8),
          DsButton(key: const Key('rule_remove'), label: 'Remove this rule', tone: DsButtonTone.outline, onPressed: () => Navigator.pop(context, '')),
        ],
      );
}
