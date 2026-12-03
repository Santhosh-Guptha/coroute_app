import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/share_kit_service.dart';
import '../../domain/share/share_kit_models.dart';
import '../report/ride_share_card.dart';
import '../invite_share_v362/inv_widgets_v362.dart'; // v3.62 wave 4
import '../invite_share_v362/share_studio_screen.dart';
import '../invite_share_v362/studio_sources_v362.dart';
import 'share_card_renderers.dart';
import 'trip_photo_adjust_sheet.dart';
import 'share_kit_sheet.dart';

/// Customizer for post-ride share cards matching `docs/design/share_kit/Main.dc.html`.
///
/// Features:
///   - Photo from gallery / camera (`image_picker`) or illustration ("No photo")
///   - 3 layouts: Photo, Photo + stats, Route
///   - Light / Dark surface toggle + Story 9:16 / Square 1:1 toggle
///   - Editable title (max 40) & caption (max 80)
///   - Selectable facts (>= 1 mandatory, speed excluded by design)
///   - Non-removable CoRoute watermark corner selector (`Bottom left` / `Bottom right`)
class TripCardEditorScreen extends StatefulWidget {
  final RideShareData data;
  final String shareLink;

  const TripCardEditorScreen({
    super.key,
    required this.data,
    this.shareLink = '',
  });

  static Future<void> open(
    BuildContext context, {
    required RideShareData data,
    String shareLink = '',
  }) =>
      // v3.62 wave 4: the card studio (Share_Templates, Share_Editor) with `redesignV362` on; off, this editor unchanged.
      invV362OnNow(context)
          ? ShareStudioScreen.open(context, StudioInput.rideRecap(data, link: shareLink))
          : Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TripCardEditorScreen(data: data, shareLink: shareLink),
        ),
      );

  @override
  State<TripCardEditorScreen> createState() => _TripCardEditorScreenState();
}

class _TripCardEditorScreenState extends State<TripCardEditorScreen> {
  final _picker = ImagePicker();
  final _previewBoundaryKey = GlobalKey();
  late final TextEditingController _titleCtl;
  late final TextEditingController _captionCtl;
  late TripCardConfig _config;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final initialTitle = TripCardConfig.clampText(
      widget.data.tripName,
      TripCardConfig.maxTitleChars,
      fallback: 'My Ride',
    );
    _config = TripCardConfig(title: initialTitle);
    _titleCtl = TextEditingController(text: initialTitle);
    _captionCtl = TextEditingController();
  }

  @override
  void dispose() {
    _titleCtl.dispose();
    _captionCtl.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(source: source, maxWidth: 1600, imageQuality: 88);
      if (!mounted || picked == null) return;
      setState(() {
        _config = _config.copyWith(
          photoPath: picked.path,
          layout: _config.layout == TripCardLayout.routeSketch
              ? TripCardLayout.photoFull
              : _config.layout,
        );
      });
      // v3.60.0 review (owner: "options to adjust the image"): straight into move / zoom for the new photo.
      await _adjustPhoto();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not open photo picker.')),
        );
      }
    }
  }

  Future<void> _adjustPhoto() async {
    if (!mounted || _config.photoPath == null) return;
    final f = await TripPhotoAdjustSheet.show(context, data: widget.data, config: _config);
    if (!mounted || f == null) return;
    setState(() => _config = _config.copyWith(framing: f));
  }

  Future<void> _openShareSheet() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final kit = context.read<ShareKitService?>();
      final bytes = await kit?.captureBoundaryPng(
        _previewBoundaryKey,
        targetWidthPx: _config.size.widthPx,
      );
      if (!mounted) return;
      final payload = ShareItemPayload.rideReport(
        data: widget.data,
        config: _config,
        link: widget.shareLink,
      );
      await showShareKitSheet(context, payload: payload, initialPngBytes: bytes);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isStory = _config.size == ShareCardSize.story;
    final previewW = 148.0;
    final previewH = isStory ? 263.0 : 148.0;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 560,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).maybePop(),
                      style: IconButton.styleFrom(
                        backgroundColor: AppTheme.card,
                        fixedSize: const Size(48, 48),
                      ),
                      icon: Icon(Icons.close_rounded, color: AppTheme.textPrimary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Your trip card',
                        style: AppText.headline.copyWith(fontSize: 20, fontWeight: FontWeight.w800),
                      ),
                    ),
                    ActionChip(
                      label: Text(_config.size.label),
                      onPressed: () => setState(() {
                        _config = _config.copyWith(
                          size: isStory ? ShareCardSize.square : ShareCardSize.story,
                        );
                      }),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            width: previewW,
                            height: previewH,
                            child: RepaintBoundary(
                              key: _previewBoundaryKey,
                              child: TripCardArtwork(data: widget.data, config: _config),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text('Photo', style: AppText.label.copyWith(color: AppTheme.textSecondary)),
                              const SizedBox(height: 8),
                              FilledButton.icon(
                                onPressed: () => _pickPhoto(ImageSource.gallery),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                ),
                                icon: const Icon(Icons.photo_library_outlined, size: 18),
                                label: const Text('Gallery'),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () => _pickPhoto(ImageSource.camera),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                ),
                                icon: const Icon(Icons.camera_alt_outlined, size: 18),
                                label: const Text('Camera'),
                              ),
                              if (_config.photoPath != null) ...[
                                const SizedBox(height: 4),
                                TextButton.icon(
                                  key: const Key('trip_card_adjust_photo'),
                                  onPressed: _adjustPhoto,
                                  icon: const Icon(Icons.crop_rounded, size: 18),
                                  label: const Text(TripPhotoAdjustSheet.title),
                                ),
                              ],
                              const SizedBox(height: 4),
                              TextButton(
                                onPressed: () => setState(() {
                                  _config = _config.copyWith(
                                    photoPath: null,
                                    layout: TripCardLayout.routeSketch,
                                  );
                                }),
                                child: const Text('No photo'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        for (final l in TripCardLayout.values) ...[
                          Expanded(
                            child: ChoiceChip(
                              label: SizedBox(
                                width: double.infinity,
                                child: Text(l.label, textAlign: TextAlign.center),
                              ),
                              selected: _config.layout == l,
                              onSelected: (_) => setState(() => _config = _config.copyWith(layout: l)),
                            ),
                          ),
                          if (l != TripCardLayout.values.last) const SizedBox(width: 8),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('trip_card_title_field'),
                      controller: _titleCtl,
                      maxLength: TripCardConfig.maxTitleChars,
                      decoration: const InputDecoration(
                        labelText: 'Title',
                        counterText: '',
                      ),
                      onChanged: (v) => setState(() => _config = _config.copyWith(title: v)),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('trip_card_caption_field'),
                      controller: _captionCtl,
                      maxLength: TripCardConfig.maxCaptionChars,
                      decoration: const InputDecoration(
                        labelText: 'Caption (optional)',
                        hintText: 'Say something about the ride',
                        counterText: '',
                      ),
                      onChanged: (v) => setState(() => _config = _config.copyWith(caption: v)),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final f in TripCardFact.values)
                          FilterChip(
                            key: Key('trip_fact_${f.name}'),
                            label: Text(f.label),
                            selected: _config.facts.contains(f),
                            onSelected: (_) {
                              final updated = _config.toggleFact(f);
                              if (updated.facts == _config.facts && _config.facts.contains(f)) {
                                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                  const SnackBar(
                                    content: Text('Keep at least one fact on the card.'),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                                return;
                              }
                              setState(() => _config = updated);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DsCard(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Icon(Icons.lock_outline_rounded, size: 18, color: AppTheme.textSecondary),
                              const SizedBox(width: 10),
                              const Expanded(child: Text('CoRoute mark')),
                              TextButton(
                                key: const Key('watermark_left_btn'),
                                onPressed: () => setState(() =>
                                    _config = _config.copyWith(watermarkCorner: WatermarkCorner.bottomLeft)),
                                child: Text(
                                  'Left',
                                  style: TextStyle(
                                    fontWeight: _config.watermarkCorner == WatermarkCorner.bottomLeft
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                              TextButton(
                                key: const Key('watermark_right_btn'),
                                onPressed: () => setState(() =>
                                    _config = _config.copyWith(watermarkCorner: WatermarkCorner.bottomRight)),
                                child: Text(
                                  'Right',
                                  style: TextStyle(
                                    fontWeight: _config.watermarkCorner == WatermarkCorner.bottomRight
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_config.layout != TripCardLayout.photoFull)
                            Row(
                              children: [
                                Icon(Icons.contrast_rounded, size: 18, color: AppTheme.textSecondary),
                                const SizedBox(width: 10),
                                const Expanded(child: Text('Card style')),
                                ChoiceChip(
                                  label: const Text('Light'),
                                  selected: _config.theme == TripCardThemeMode.light,
                                  onSelected: (_) => setState(
                                      () => _config = _config.copyWith(theme: TripCardThemeMode.light)),
                                ),
                                const SizedBox(width: 6),
                                ChoiceChip(
                                  label: const Text('Dark'),
                                  selected: _config.theme == TripCardThemeMode.dark,
                                  onSelected: (_) => setState(
                                      () => _config = _config.copyWith(theme: TripCardThemeMode.dark)),
                                ),
                              ],
                            ),
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: _config.includeTimeOfDay,
                            title: const Text('Show clock time (hidden by default)'),
                            onChanged: (v) => setState(() => _config = _config.copyWith(includeTimeOfDay: v)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton(
                    key: const Key('trip_card_share_btn'),
                    onPressed: _busy ? null : _openShareSheet,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.textPrimary,
                      foregroundColor: AppTheme.bg,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: _busy
                        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Share card', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
