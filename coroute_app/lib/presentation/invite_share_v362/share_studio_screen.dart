import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/local/share_styles_store.dart';
import '../../data/services/share_kit_service.dart';
import '../../domain/share/share_v362.dart';
import '../clubs_v362/club_widgets_v362.dart';
import '../privacy/hide_ride_ends_sheet.dart';
import '../share/share_card_renderers.dart';
import 'inv_widgets_v362.dart';
import 'share_cards_v362.dart';
import 'studio_sources_v362.dart';

/// The editor's tabs (Share_Editor).
enum StudioTab {
  template('Template'),
  photo('Photo'),
  text('Text'),
  stats('Stats'),
  colours('Colours'),
  stickers('Stickers'),
  size('Size');

  const StudioTab(this.label);
  final String label;
}

/// The privacy line of Share_SizeExport, word for word.
const String studioPrivacyFirst =
    'Privacy first. Hide exact start location is on for every new card and cannot be saved off in a style. The mark can be hidden but is never stretched or recoloured.';

/// The rules line of Share_Templates, word for word.
const String studioRulesKept = 'Start area fuzzed on maps, home never shown. No speed figures. Clock time off unless you turn it on.';

/// Share_InviteTemplates "Private start", word for word.
const String studioPrivateStart = 'Route maps hide the first and last 500 m and your private places. The meet-up point is chosen by the host, not taken from GPS.';

/// v3.62 wave 4 share card studio (boards Share_Editor, Share_Templates, Share_FunTemplates, Share_ClubTemplates,
/// Share_InviteTemplates, Share_PhotoTools, Share_TextTools, Share_StatsColours, Share_ClubStamp, Share_SizeExport),
/// behind `redesignV362`. Template locks only with `roadCred` on. The card is a Flutter widget captured through a
/// RepaintBoundary and sent with ShareKitService.share, the existing share path.
class ShareStudioScreen extends StatefulWidget {
  const ShareStudioScreen({super.key, required this.input, this.initialTab = StudioTab.template, this.now});
  final StudioInput input;
  final StudioTab initialTab;
  final DateTime? now;

  static Future<void> open(BuildContext context, StudioInput input) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ShareStudioScreen(input: input)));

  @override
  State<ShareStudioScreen> createState() => ShareStudioScreenState();
}

class ShareStudioScreenState extends State<ShareStudioScreen> {
  final _boundary = GlobalKey();
  final _picker = ImagePicker();
  late StudioConfig _c;
  final List<StudioConfig> _undo = [];
  late StudioTab _tab = widget.initialTab;
  late StudioGroup _group;
  late final TextEditingController _title;
  late final TextEditingController _caption;
  String? _textProblem;
  bool _busy = false;
  int _shuffle = 0;

  StudioFacts get _f => widget.input.facts;

  /// v3.62 part D (item 16): drawn again (trimmed against the new zone) after "Hide start and end".
  late StudioInput _input = widget.input;
  StudioConfig get config => _c;

  @override
  void initState() {
    super.initState();
    _c = StudioConfig.startFor(widget.input.source, _f);
    _group = StudioTemplate.groupsFor(widget.input.source).first;
    _title = TextEditingController(text: _c.title);
    _caption = TextEditingController(text: _c.caption);
    _applyLastStyle();
  }

  Future<void> _applyLastStyle() async {
    if (widget.input.source != StudioSource.rideRecap || !await ShareStylesStore.useLast()) return;
    final s = await ShareStylesStore.last();
    if (s == null || !mounted) return;
    if (!StudioTemplate.groupsFor(widget.input.source).contains(s.template.group)) return;
    if (StudioLocks.locked(s.template, credOn: invCredOn(context), standing: invStanding(context))) return;
    setState(() => _c = _c.withStyle(s));
  }

  @override
  void dispose() {
    _title.dispose();
    _caption.dispose();
    super.dispose();
  }

  void _set(StudioConfig next) {
    if (identical(next, _c)) return;
    setState(() {
      _undo.add(_c);
      if (_undo.length > 30) _undo.removeAt(0);
      _c = next;
    });
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    setState(() {
      _c = _undo.removeLast();
      _title.text = _c.title;
      _caption.text = _c.caption;
    });
  }

  String? _lockOf(StudioTemplate t) => StudioLocks.lockLine(t, credOn: invCredOn(context), standing: invStanding(context));

  void _pickTemplate(StudioTemplate t) {
    final lock = _lockOf(t);
    final need = StudioAvailability.missing(t, _f);
    if (lock != null || need != null) {
      showAppToast(context, lock ?? need!);
      return;
    }
    _set(_c.copyWith(template: t, stampOn: t.forGroup ? true : null));
  }

  Future<void> _pickPhoto(ImageSource src) async {
    try {
      final x = await _picker.pickImage(source: src, maxWidth: 1600, imageQuality: 88);
      if (x == null || !mounted) return;
      _set(_c.copyWith(photoPath: x.path));
    } catch (_) {
      if (mounted) showAppToast(context, 'Could not open the photos.', error: true);
    }
  }

  void _setTitle(String v) {
    final p = StudioText.problem(v);
    setState(() => _textProblem = p);
    if (p == null) _set(_c.copyWith(title: v));
  }

  void _setCaption(String v) {
    final p = StudioText.problem(v);
    setState(() => _textProblem = p);
    if (p == null) _set(_c.copyWith(caption: v));
  }

  Future<void> _saveStyle() async {
    final name = await showAppSheet<String>(context, title: 'Save this design', isScrollControlled: true, builder: (_) => const _SaveStyleSheet());
    if (name == null || !mounted) return;
    final style = StudioStyle.from(name, _c);
    await ShareStylesStore.save(style);
    await ShareStylesStore.setLast(style);
    if (mounted) showAppToast(context, 'Saved as ${style.name}');
  }

  Future<void> _openStyles() async {
    final picked = await Navigator.of(context).push<StudioStyle>(MaterialPageRoute(builder: (_) => SavedStylesScreen(current: _c, club: _f.hasClub ? _f.clubName : null)));
    if (picked == null || !mounted) return;
    if (_lockOf(picked.template) != null || !StudioTemplate.groupsFor(widget.input.source).contains(picked.template.group)) {
      _set(_c.withStyle(StudioStyle(name: picked.name, template: _c.template, font: picked.font, colour: picked.colour, tone: picked.tone, filter: picked.filter, stickers: picked.stickers, showMark: picked.showMark)));
    } else {
      _set(_c.withStyle(picked));
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    if (_lockOf(_c.template) != null) {
      showAppToast(context, _lockOf(_c.template)!);
      return;
    }
    setState(() => _busy = true);
    try {
      // v3.62 part D (item 16): no privacy zone yet -> asked once whether to hide where the ride starts; a new zone is
      // applied to this card before it is captured.
      final start = widget.input.source == StudioSource.rideRecap ? _input.rawStart : null; // the rider's own ride only
      if (start != null && await maybeAskHideRideEnds(context, start: start)) {
        if (!mounted) return;
        setState(() => _input = _input.retrimmed());
        await WidgetsBinding.instance.endOfFrame;
      }
      if (!mounted) return;
      final svc = context.read<ShareKitService?>() ?? ShareKitService();
      final bytes = await svc.captureBoundaryPng(_boundary, targetWidthPx: _c.size.widthPx);
      if (!mounted) return;
      await ShareStylesStore.setLast(StudioStyle.from('Last', _c));
      if (!mounted) return;
      await showAppSheet<void>(context, title: 'Send it out', isScrollControlled: true, builder: (_) => StudioExportSheet(input: widget.input, config: _c, pngBytes: bytes));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sub = switch (widget.input.source) {
      StudioSource.rideRecap => 'Ride recap${_f.routeLine.isEmpty ? '' : ' · ${_f.routeLine}'}',
      StudioSource.rideInvite => 'Ride invite · ${_f.title}',
      StudioSource.clubInvite => 'Club card · ${_f.clubName}',
    };
    final h = MediaQuery.sizeOf(context).height;
    return Scaffold(
      key: const Key('share_studio_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            // v3.62 polish: the shared round back button of the design kit.
            Padding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 4), child: DsBackButton(key: const Key('studio_back'))),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Semantics(header: true, child: Text('Share card', style: AppText.title.copyWith(fontWeight: FontWeight.w800))),
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.caption),
              ]),
            ),
            IconButton(key: const Key('studio_undo'), tooltip: 'Undo', onPressed: _undo.isEmpty ? null : _undoLast, constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.undo_rounded)),
            IconButton(key: const Key('studio_styles'), tooltip: 'My card styles', onPressed: _openStyles, constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.bookmarks_outlined)),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: math.max(160, h * 0.36), maxWidth: 420),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: RepaintBoundary(
                    key: _boundary,
                    child: StudioCard(key: const Key('studio_card'), facts: _f, config: _c, trail: _input.trail, trailBreaks: _input.breaks, look: widget.input.look, clubPhotoUrl: widget.input.clubPhotoUrl, now: widget.now),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ClubTabs<StudioTab>(values: StudioTab.values, selected: _tab, label: (t) => t.label, keyOf: (t) => 'studio_tab_${t.name}', onChanged: (t) => setState(() => _tab = t)),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: _panel()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text. Size(0, 52)
            // instead of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
            child: FitRow(gap: 10, runGap: 8, children: [
              OutlinedButton(
                key: const Key('studio_save_style'),
                onPressed: _saveStyle,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                child: const Text('Save as my style', textAlign: TextAlign.center),
              ),
              DsButton(key: const Key('studio_share'), label: 'Share to…', loading: _busy, height: 52, onPressed: _busy ? null : _export),
            ]),
          ),
        ]),
      ),
    );
  }

  List<Widget> _panel() => switch (_tab) {
        StudioTab.template => _templateTab(),
        StudioTab.photo => _photoTab(),
        StudioTab.text => _textTab(),
        StudioTab.stats => _statsTab(),
        StudioTab.colours => _coloursTab(),
        StudioTab.stickers => _stickersTab(),
        StudioTab.size => _sizeTab(),
      };

  // ---------------------------------------------------------------- Template (Share_Templates and friends)

  List<Widget> _templateTab() {
    final groups = StudioTemplate.groupsFor(widget.input.source);
    final cred = invCredOn(context);
    return [
      if (groups.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(spacing: 8, children: [
            for (final g in groups)
              ChoiceChip(key: Key('studio_group_${g.name}'), label: Text(g.label), selected: g == _group, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => setState(() => _group = g)),
          ]),
        ),
      const SizedBox(height: 8),
      // v3.62 templates v2 (Share_Templates_v2): pick the size here too, so the thumbnails are the real card.
      _sizeToggle(),
      const SizedBox(height: 10),
      LayoutBuilder(builder: (ctx, box) {
        // Tall sizes fit three across on a phone, square and wide two across.
        final tall = _c.size.tall;
        final cols = box.maxWidth > 520 ? (tall ? 4 : 3) : (tall ? 3 : 2);
        final w = (box.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final t in StudioTemplate.of(_group)) SizedBox(width: w, child: _templateTile(t)),
        ]);
      }),
      const InvNote('Your photo, words and stats stay when you switch template.'),
      const InvNote(studioRulesKept, icon: Icons.shield_outlined),
      if (widget.input.source == StudioSource.rideInvite) const InvNote(studioPrivateStart, icon: Icons.shield_outlined),
      if (widget.input.source == StudioSource.clubInvite) const InvNote('Made from the club picture and name. Shown on every club card; members can move, size or tilt it.'),
      if (cred) const InvNote('Points come from finishing rides safely and helping the pack, never from speed.', icon: Icons.star_outline_rounded),
    ];
  }

  /// v3.62 templates v2: Story / Post / more sizes, on the Template tab (the same setting as the Size tab).
  Widget _sizeToggle() {
    final main = [StudioSize.story, StudioSize.post];
    final other = !main.contains(_c.size);
    return Wrap(spacing: 8, runSpacing: 4, children: [
      for (final s in main)
        ChoiceChip(
          key: Key('studio_pick_size_${s.name}'),
          label: Text('${s.label} ${s.ratio}'),
          selected: _c.size == s,
          materialTapTargetSize: MaterialTapTargetSize.padded,
          onSelected: (_) => _set(_c.copyWith(size: s)),
        ),
      ChoiceChip(
        key: const Key('studio_pick_size_more'),
        label: Text(other ? '${_c.size.label} ${_c.size.ratio}' : 'More sizes'),
        selected: other,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        onSelected: (_) => setState(() => _tab = StudioTab.size),
      ),
    ]);
  }

  Widget _templateTile(StudioTemplate t) {
    final lock = _lockOf(t);
    final need = StudioAvailability.missing(t, _f);
    final selected = t == _c.template;
    final off = lock != null || need != null;
    final label = '${t.label}. ${t.sub}.${lock != null ? ' $lock.' : ''}${need != null ? ' $need.' : ''}${selected ? ' Selected.' : ''}';
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: () => _pickTemplate(t),
      child: InkWell(
        key: Key('studio_template_${t.name}'),
        onTap: () => _pickTemplate(t),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            // v3.62 templates v2: selected = accent frame, a tint and a tick (not colour alone).
            color: selected ? AppTheme.tint : AppTheme.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? AppTheme.accentText : AppTheme.border, width: selected ? 2.5 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Stack(children: [
              Opacity(
                opacity: off ? 0.45 : 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  // v3.62 templates v2: the thumbnail is the real card at the chosen size (it was always 1:1).
                  child: AspectRatio(
                    aspectRatio: _c.size.aspect,
                    child: off && need != null
                        ? Container(color: AppTheme.tint, alignment: Alignment.center, child: Icon(Icons.image_not_supported_outlined, color: AppTheme.text2))
                        : StudioCard(facts: _f, config: _c.copyWith(template: t), trail: _input.trail, trailBreaks: _input.breaks, look: widget.input.look, now: widget.now),
                  ),
                ),
              ),
              if (selected)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    key: Key('studio_template_tick_${t.name}'),
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(color: AppTheme.accentText, shape: BoxShape.circle, border: Border.all(color: AppTheme.card, width: 2)),
                    child: Icon(Icons.check_rounded, size: 14, color: AppTheme.card),
                  ),
                ),
              if (lock != null) Positioned(top: 6, right: 6, child: Icon(Icons.lock_outline_rounded, size: 18, color: AppTheme.warnText)),
            ]),
            const SizedBox(height: 6),
            Text(t.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.label.copyWith(fontWeight: FontWeight.w800)),
            if (lock != null)
              Row(children: [
                Icon(Icons.lock_outline_rounded, size: 14, color: AppTheme.warnText),
                const SizedBox(width: 4),
                Expanded(child: Text(lock, style: AppText.caption.copyWith(color: AppTheme.warnText, fontWeight: FontWeight.w700))),
              ])
            else if (need != null)
              Text(need, style: AppText.caption)
            else
              Text(t.sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.caption),
          ]),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- Photo (Share_PhotoTools)

  List<Widget> _photoTab() {
    if (!_c.template.photo && _c.template.group != StudioGroup.club) {
      return const [InvNote('No photo? No problem. Templates without a photo (Map only, Odometer, Minimal) hide this tab\'s sliders.')];
    }
    return [
      InvLabel('Pick a photo'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(key: const Key('studio_photo_gallery'), onPressed: () => _pickPhoto(ImageSource.gallery), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), icon: const Icon(Icons.photo_library_outlined), label: const Text('Gallery')),
        OutlinedButton.icon(key: const Key('studio_photo_camera'), onPressed: () => _pickPhoto(ImageSource.camera), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Camera')),
        if (_c.photoPath != null)
          TextButton(key: const Key('studio_photo_reset'), onPressed: () => _set(_c.copyWith(photoZoom: 1, photoX: 0, photoY: 0, quarterTurns: 0, flip: false)), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('Reset')),
      ]),
      InvLabel('Adjust'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        ChoiceChip(label: const Text('Fit'), selected: !_c.fill, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(fill: false))),
        ChoiceChip(label: const Text('Fill'), selected: _c.fill, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(fill: true))),
        IconButton(tooltip: 'Rotate 90 degrees', onPressed: () => _set(_c.copyWith(quarterTurns: _c.quarterTurns + 1)), constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.rotate_90_degrees_cw_outlined)),
        IconButton(tooltip: 'Flip', onPressed: () => _set(_c.copyWith(flip: !_c.flip)), constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.flip_outlined)),
      ]),
      InvSlider(label: 'Zoom', value: _c.photoZoom, min: 1, max: 4, valueText: '${_c.photoZoom.toStringAsFixed(1)}×', onChanged: (v) => _set(_c.copyWith(photoZoom: v))),
      InvSlider(label: 'Move left or right', value: _c.photoX, min: -1, max: 1, valueText: (_c.photoX * 100).round().toString(), onChanged: (v) => _set(_c.copyWith(photoX: v))),
      InvSlider(label: 'Move up or down', value: _c.photoY, min: -1, max: 1, valueText: (_c.photoY * 100).round().toString(), onChanged: (v) => _set(_c.copyWith(photoY: v))),
      InvLabel('Filter'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final f in PhotoFilter.values)
          ChoiceChip(key: Key('studio_filter_${f.name}'), label: Text(_cap(f.name)), selected: _c.filter == f, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(filter: f))),
      ]),
      InvSlider(label: 'Brightness', value: _c.brightness, min: -50, max: 50, valueText: _signed(_c.brightness), onChanged: (v) => _set(_c.copyWith(brightness: v))),
      InvSlider(label: 'Contrast', value: _c.contrast, min: -50, max: 50, valueText: _signed(_c.contrast), onChanged: (v) => _set(_c.copyWith(contrast: v))),
      InvSlider(label: 'Photo behind text', value: _c.photoBehindText, min: 0, max: 100, valueText: '${_c.photoBehindText.round()}%', onChanged: (v) => _set(_c.copyWith(photoBehindText: v))),
      const InvNote('Text stays readable. Lowering "Photo behind text" darkens or lightens the photo under the words. Filters are applied when the card is saved; the original photo is never changed.'),
    ];
  }

  static String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
  static String _signed(double v) => v > 0 ? '+${v.round()}' : '${v.round()}';

  // ---------------------------------------------------------------- Text (Share_TextTools)

  List<Widget> _textTab() {
    final ideas = StudioText.titleIdeas(_f);
    return [
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            key: const Key('studio_title'),
            controller: _title,
            maxLength: StudioText.titleMax,
            decoration: const InputDecoration(labelText: 'Title'),
            onChanged: _setTitle,
          ),
        ),
        IconButton(
          key: const Key('studio_shuffle'),
          tooltip: 'Shuffle a title idea',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: () {
            final t = ideas[_shuffle++ % ideas.length];
            _title.text = t;
            _setTitle(t);
          },
          icon: const Icon(Icons.shuffle_rounded),
        ),
      ]),
      if (_textProblem != null) Text(_textProblem!, key: const Key('studio_text_problem'), style: AppText.label.copyWith(color: AppTheme.sos)),
      InvLabel('Position'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final p in TitlePosition.values)
          ChoiceChip(label: Text(switch (p) { TitlePosition.top => 'Top', TitlePosition.middle => 'Middle', TitlePosition.bottom => 'Bottom', TitlePosition.overPhoto => 'Over photo' }), selected: _c.titlePosition == p, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(titlePosition: p))),
      ]),
      InvLabel('Font style'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final f in StudioFont.values) ChoiceChip(label: Text(_cap(f.name)), selected: _c.font == f, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(font: f))),
      ]),
      InvSlider(label: 'Size', value: _c.textSize.toDouble(), min: 1, max: 7, divisions: 6, onChanged: (v) => _set(_c.copyWith(textSize: v.round()))),
      Wrap(spacing: 4, children: [
        for (final a in StudioAlign.values)
          IconButton(
            tooltip: switch (a) { StudioAlign.left => 'Align left', StudioAlign.centre => 'Align centre', StudioAlign.right => 'Align right' },
            isSelected: _c.align == a,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => _set(_c.copyWith(align: a)),
            icon: Icon(switch (a) { StudioAlign.left => Icons.format_align_left_rounded, StudioAlign.centre => Icons.format_align_center_rounded, StudioAlign.right => Icons.format_align_right_rounded }),
          ),
      ]),
      TextField(key: const Key('studio_caption'), controller: _caption, maxLength: StudioText.captionMax, decoration: const InputDecoration(labelText: 'Caption'), onChanged: _setCaption),
      InvLabel('Show on the card'),
      DsSwitchRow(label: 'Date', value: _c.showDate, onChanged: (v) => _set(_c.copyWith(showDate: v))),
      DsSwitchRow(label: 'Place (town names only)', value: _c.showPlace, onChanged: (v) => _set(_c.copyWith(showPlace: v))),
      DsSwitchRow(label: 'Riders count', value: _c.showRiders, onChanged: (v) => _set(_c.copyWith(showRiders: v))),
      if (_f.hasClub) DsSwitchRow(label: 'Club name', value: _c.showClub, onChanged: (v) => _set(_c.copyWith(showClub: v))),
      DsSwitchRow(key: const Key('studio_clock_time'), label: 'Clock time (off by default)', value: _c.clockTime, divider: false, onChanged: (v) => _set(_c.copyWith(clockTime: v))),
      InvLabel('Caption ideas'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final idea in StudioText.captionIdeas(_f))
          ActionChip(
            label: Text(idea),
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onPressed: () {
              _caption.text = idea;
              _setCaption(idea);
            },
          ),
      ]),
      const InvNote('Title 40 and caption 80 characters, same limits as today. No phone numbers or links on a card.'),
    ];
  }

  // ---------------------------------------------------------------- Stats (Share_StatsColours)

  List<Widget> _statsTab() => [
        InvLabel('Pick up to 4', trailing: Text('${_c.stats.length} of ${StudioStat.max}', style: AppText.caption)),
        for (final s in StudioStat.values)
          CheckboxListTile(
            key: Key('studio_stat_${s.name}'),
            value: _c.stats.contains(s),
            contentPadding: EdgeInsets.zero,
            title: Text(s.label),
            subtitle: Text(_f.statValue(s).isEmpty ? 'Not on this ride' : _f.statValue(s)),
            onChanged: _f.statValue(s).isEmpty && !_c.stats.contains(s) ? null : (_) => _set(_c.toggleStat(s)),
          ),
        Semantics(
          label: 'Top speed: never shared',
          excludeSemantics: true,
          child: ListTile(key: const Key('studio_no_speed'), contentPadding: EdgeInsets.zero, leading: Icon(Icons.block_rounded, color: AppTheme.text2), title: const Text('Top speed'), trailing: Text('Never shared', style: AppText.label)),
        ),
        if (_c.stats.length >= StudioStat.max) const InvNote('4 is the limit. Turn one off to add another.'),
        DsSwitchRow(label: 'Rider words for labels', value: _c.riderWords, divider: false, onChanged: (v) => _set(_c.copyWith(riderWords: v))),
      ];

  // ---------------------------------------------------------------- Colours (Share_StatsColours)

  List<Widget> _coloursTab() => [
        InvLabel('Card colour'),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final c in CardColour.values)
            if (c != CardColour.club || _f.hasClub || widget.input.look != null)
              ChoiceChip(key: Key('studio_colour_${c.name}'), label: Text(c.label), selected: _c.colour == c, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(colour: c))),
        ]),
        if (_f.hasClub) InvNote("Club colour comes from ${_f.clubName}'s style."),
        InvLabel('Text colour'),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final t in TextTone.values) ChoiceChip(label: Text(_cap(t.name)), selected: _c.tone == t, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(tone: t))),
        ]),
        const InvNote('Auto picks light or dark so words stay readable on your photo.'),
        InvSlider(label: 'Background blur', value: _c.blur, min: 0, max: 20, onChanged: (v) => _set(_c.copyWith(blur: v))),
        InvSlider(label: 'Shade behind text', value: _c.shade, min: 0, max: 100, valueText: '${_c.shade.round()}%', onChanged: (v) => _set(_c.copyWith(shade: v))),
      ];

  // ---------------------------------------------------------------- Stickers (Share_ClubStamp)

  List<Widget> _stickersTab() {
    final avail = StudioSticker.availableFor(_f);
    return [
      if (_f.hasClub) ...[
        InvLabel('Club stamp'),
        DsSwitchRow(key: const Key('studio_stamp_show'), label: 'Show ${_f.clubName} stamp', value: _c.stampOn, onChanged: (v) => _set(_c.copyWith(stampOn: v))),
        if (_c.stampOn) ...[
          Text('Position', style: AppText.label.copyWith(fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final p in StampCorner.values) ChoiceChip(label: Text(p.label), selected: _c.stampCorner == p, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(stampCorner: p))),
          ]),
          InvSlider(label: 'Size', value: _c.stampSize, min: 10, max: 40, onChanged: (v) => _set(_c.copyWith(stampSize: v))),
          InvSlider(label: 'Tilt', value: _c.stampTilt, min: -30, max: 30, valueText: '${_c.stampTilt.round()}°', onChanged: (v) => _set(_c.copyWith(stampTilt: v))),
        ],
        const InvNote('A round rubber stamp made from the club picture and name. The club admin picks the stamp ink and picture in Club style.'),
      ],
      InvLabel('More stickers'),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final s in avail)
          FilterChip(key: Key('studio_sticker_${s.name}'), label: Text(s.textFor(_f)!), selected: _c.stickers.contains(s), materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.toggleSticker(s))),
      ]),
      const InvNote('Numbers in stickers come from this ride, so they are always true.'),
    ];
  }

  // ---------------------------------------------------------------- Size (Share_SizeExport)

  List<Widget> _sizeTab() => [
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final s in StudioSize.values)
            ChoiceChip(key: Key('studio_size_${s.name}'), label: Text('${s.label} ${s.ratio}'), selected: _c.size == s, materialTapTargetSize: MaterialTapTargetSize.padded, onSelected: (_) => _set(_c.copyWith(size: s))),
        ]),
        const SizedBox(height: 8),
        Semantics(
          label: 'Hide exact start location: always on. Trims 500 m at both ends and your private places',
          excludeSemantics: true,
          child: ListTile(
            key: const Key('studio_hide_start'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.shield_outlined, color: AppTheme.accentText),
            title: const Text('Hide exact start location'),
            subtitle: const Text('Trims 500 m at both ends and your private places'),
            trailing: Text('Always on', style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.accentText)),
          ),
        ),
        DsSwitchRow(key: const Key('studio_mark'), label: 'Show CoRoute mark', subtitle: 'Small, in the corner', value: _c.showMark, onChanged: (v) => _set(_c.copyWith(showMark: v))),
        if (_f.link.isNotEmpty)
          DsSwitchRow(key: const Key('studio_join_link'), label: 'Add join link and QR', subtitle: 'For invites, so friends can tap in', value: _c.addJoinLink, divider: false, onChanged: (v) => _set(_c.copyWith(addJoinLink: v))),
        const InvNote(studioPrivacyFirst, icon: Icons.shield_outlined),
      ];
}

class _SaveStyleSheet extends StatefulWidget {
  const _SaveStyleSheet();
  @override
  State<_SaveStyleSheet> createState() => _SaveStyleSheetState();
}

class _SaveStyleSheetState extends State<_SaveStyleSheet> {
  final _name = TextEditingController(text: 'My sunrise look');
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(key: const Key('studio_style_name'), controller: _name, maxLength: StudioStyle.nameMax, decoration: const InputDecoration(labelText: 'Style name')),
          const InvNote('Saves template, filter, fonts, colours, stats and stickers. Not your photo or words.'),
          DsButton(key: const Key('studio_style_save'), label: 'Save as my style', onPressed: () => Navigator.of(context).pop(_name.text)),
        ]),
      );
}

/// Share_SizeExport "Send it out": the card image and its message through the existing Share Kit path.
class StudioExportSheet extends StatefulWidget {
  const StudioExportSheet({super.key, required this.input, required this.config, this.pngBytes});
  final StudioInput input;
  final StudioConfig config;
  final Uint8List? pngBytes;

  @override
  State<StudioExportSheet> createState() => _StudioExportSheetState();
}

class _StudioExportSheetState extends State<StudioExportSheet> {
  late final TextEditingController _msg = TextEditingController(text: StudioMessage.of(widget.input.source, widget.input.facts, link: widget.input.facts.link));
  bool _busy = false;

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    if (_busy) return;
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final problem = StudioText.problem(_msg.text.replaceAll(widget.input.facts.link, ''));
    if (problem != null && !problem.contains('links')) {
      showAppToast(context, problem, error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final svc = context.read<ShareKitService?>() ?? ShareKitService();
      await svc.share(widget.input.payload, customText: _msg.text, pngBytes: widget.pngBytes, sharePositionOrigin: origin);
      if (mounted) Navigator.of(context).maybePop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: widget.input.facts.link));
    if (mounted) showAppToast(context, 'Link copied');
  }

  void _qr() {
    final link = widget.input.facts.link;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(widget.input.facts.title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          QrCodeWidget(data: link, size: 220),
          if (widget.input.facts.hasCode) Padding(padding: const EdgeInsets.only(top: 12), child: Text('Code ${widget.input.facts.code}', style: AppText.headline.copyWith(letterSpacing: 1.5))),
        ]),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    final link = widget.input.facts.link;
    return Padding(
      padding: EdgeInsets.only(bottom: 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(key: const Key('studio_export'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${c.template.label} · ${c.size.label} ${c.ratio}', style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
        Text('${c.size.widthPx} × ${c.size.heightPx} · start hidden · CoRoute mark ${c.showMark ? 'on' : 'off'}', style: AppText.caption),
        const SizedBox(height: 10),
        TextField(key: const Key('studio_message'), controller: _msg, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Message sent with the card')),
        const SizedBox(height: 10),
        DsButton(key: const Key('studio_share_now'), label: 'Share card', icon: Icons.ios_share_rounded, loading: _busy, onPressed: _busy ? null : _share),
        const SizedBox(height: 6),
        Text("Opens your phone's share list: WhatsApp, WhatsApp status, Instagram story and more.", style: AppText.caption),
        if (link.isNotEmpty) ...[
          const SizedBox(height: 8),
          // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text. Size(0, 48)
          // instead of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
          FitRow(gap: 8, runGap: 8, children: [
            OutlinedButton(key: const Key('studio_copy_link'), onPressed: _copyLink, style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), child: const Text('Copy link')),
            OutlinedButton(key: const Key('studio_show_qr'), onPressed: _qr, style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), child: const Text('Show QR')),
          ]),
        ],
        const InvNote('Story picks Story size. Choosing Story or WhatsApp status makes a 9:16 card with safe margins, so app bars do not cover the title.'),
      ]),
    );
  }
}

extension on StudioConfig {
  String get ratio => size.ratio;
}

/// Share_SavedStyles: my card styles (on the phone), the club style note, and "Open new cards in my last style".
/// Returns the style picked to use.
class SavedStylesScreen extends StatefulWidget {
  const SavedStylesScreen({super.key, required this.current, this.club});
  final StudioConfig current;
  final String? club;

  @override
  State<SavedStylesScreen> createState() => _SavedStylesScreenState();
}

class _SavedStylesScreenState extends State<SavedStylesScreen> {
  List<StudioStyle>? _styles;
  bool _useLast = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await ShareStylesStore.load();
    final u = await ShareStylesStore.useLast();
    if (mounted) {
      setState(() {
        _styles = s;
        _useLast = u;
      });
    }
  }

  Future<void> _delete(StudioStyle s) async {
    final ok = await confirmAction(context, title: 'Delete ${s.name}?', message: 'Your cards keep their look. Only this saved style goes.', confirmLabel: 'Delete', destructive: true);
    if (!ok) return;
    final next = await ShareStylesStore.remove(s.name);
    if (mounted) setState(() => _styles = next);
  }

  @override
  Widget build(BuildContext context) {
    final styles = _styles;
    return Scaffold(
      key: const Key('saved_styles_v362'),
      backgroundColor: AppTheme.bg,
      // v3.62 QA: the design kit header, like the other v3.62 screens (was a Material AppBar).
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        DsScreenHeader(key: const Key('styles_header'), title: 'My card styles', onBack: () => Navigator.maybePop(context)),
        const SizedBox(height: 12),
        DsButton(
          key: const Key('styles_save_current'),
          label: 'Save this design',
          tone: DsButtonTone.outline,
          onPressed: () async {
            final name = await showAppSheet<String>(context, title: 'Save this design', isScrollControlled: true, builder: (_) => const _SaveStyleSheet());
            if (name == null) return;
            final next = await ShareStylesStore.save(StudioStyle.from(name, widget.current));
            if (mounted) setState(() => _styles = next);
          },
        ),
        if (widget.club != null) ...[
          const InvLabel('Club styles'),
          ClubLaterNote('Club styles set by the admin come later. ${widget.club} cards use the club look (ink and accent) from Edit club.'),
        ],
        const InvLabel('My styles'),
        if (styles == null)
          const SkeletonRows(count: 3)
        else if (styles.isEmpty)
          Text('No saved styles yet. Save one from the editor.', style: AppText.body.copyWith(color: AppTheme.text2))
        else
          for (final s in styles)
            DsCard(
              key: Key('style_${s.name}'),
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
              onTap: () => Navigator.of(context).pop(s),
              semanticsLabel: 'Use ${s.name}: ${s.summary}',
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.name, style: AppText.body.copyWith(fontWeight: FontWeight.w800)),
                    Text(s.summary, style: AppText.caption),
                  ]),
                ),
                IconButton(tooltip: 'Delete ${s.name}', onPressed: () => _delete(s), constraints: const BoxConstraints(minWidth: 48, minHeight: 48), icon: const Icon(Icons.delete_outline_rounded)),
              ]),
            ),
        const SizedBox(height: 12),
        DsSwitchRow(
          key: const Key('styles_use_last'),
          label: 'Open new cards in my last style',
          value: _useLast,
          divider: false,
          onChanged: (v) {
            setState(() => _useLast = v);
            ShareStylesStore.setUseLast(v);
          },
        ),
        const InvNote(studioPrivacyFirst, icon: Icons.shield_outlined),
      ]),
      ),
    );
  }
}
