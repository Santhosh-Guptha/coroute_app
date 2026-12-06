import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/share/share_kit_models.dart';
import '../report/ride_share_card.dart';
import 'share_card_renderers.dart';

/// v3.60.0 review (owner, 2 Dec 2026: "sharing trip having the image upload, give options to adjust the
/// image"): move and zoom the photo inside the share card, on a large live preview of the card itself.
/// Drag to move, pinch or the slider to zoom, double tap or Reset to centre. Returns the new framing, or
/// null when closed without Done.
///
/// No package and no new file: only [PhotoFraming] numbers change; the card is captured from the screen.
class TripPhotoAdjustSheet extends StatefulWidget {
  final RideShareData data;
  final TripCardConfig config;
  const TripPhotoAdjustSheet({super.key, required this.data, required this.config});

  static const String title = 'Adjust photo';
  static const String hint = 'Drag to move. Pinch or slide to zoom.';

  static Future<PhotoFraming?> show(BuildContext context, {required RideShareData data, required TripCardConfig config}) {
    return showModalBottomSheet<PhotoFraming>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.bg,
      showDragHandle: true,
      builder: (_) => TripPhotoAdjustSheet(data: data, config: config),
    );
  }

  @override
  State<TripPhotoAdjustSheet> createState() => _TripPhotoAdjustSheetState();
}

class _TripPhotoAdjustSheetState extends State<TripPhotoAdjustSheet> {
  late PhotoFraming _f = widget.config.framing.clamped();
  double _zoomAtStart = 1;

  void _set(PhotoFraming f) => setState(() => _f = f.clamped());

  @override
  Widget build(BuildContext context) {
    final aspect = widget.config.size.aspectRatio;
    final screen = MediaQuery.sizeOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.s16, 0, Space.s16, Space.s16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(TripPhotoAdjustSheet.title, style: AppText.title),
          const SizedBox(height: Space.s4),
          Text(TripPhotoAdjustSheet.hint, style: AppText.caption.copyWith(color: AppTheme.text2)),
          const SizedBox(height: Space.s12),
          Center(
            child: ConstrainedBox(
              // The preview takes at most about half the screen height, so the controls stay in view.
              constraints: BoxConstraints(maxHeight: (screen.height * 0.5).clamp(200.0, 560.0).toDouble(), maxWidth: 420),
              child: AspectRatio(
                aspectRatio: aspect,
                child: LayoutBuilder(
                  builder: (context, box) => Semantics(
                    label: 'Photo preview. Drag to move, pinch to zoom, double tap to centre.',
                    image: true,
                    child: GestureDetector(
                      key: const Key('trip_photo_adjust_preview'),
                      onScaleStart: (_) => _zoomAtStart = _f.zoom,
                      onScaleUpdate: (d) {
                        var f = _f.pan(d.focalPointDelta.dx, d.focalPointDelta.dy, box.maxWidth, box.maxHeight);
                        if (d.pointerCount > 1 && d.scale != 1) f = f.zoomTo(_zoomAtStart * d.scale);
                        _set(f);
                      },
                      onDoubleTap: () => _set(PhotoFraming.centred),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(Radii.md),
                        child: TripCardArtwork(data: widget.data, config: widget.config.copyWith(framing: _f)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Space.s8),
          Row(children: [
            Icon(Icons.zoom_out_rounded, color: AppTheme.textSecondary, size: 22),
            Expanded(
              child: Slider(
                key: const Key('trip_photo_zoom_slider'),
                value: _f.zoom,
                min: 1,
                max: PhotoFraming.maxZoom,
                semanticFormatterCallback: (v) => 'Zoom ${v.toStringAsFixed(1)} times',
                onChanged: (v) => _set(_f.zoomTo(v)),
              ),
            ),
            Icon(Icons.zoom_in_rounded, color: AppTheme.textSecondary, size: 22),
          ]),
          // v3.62 QA: side by side only when both labels fit on one line; stacked full width with big text. Size(0, 48)
          // instead of a full-width minimum so FitRow can measure the label (FitRow sets the width itself).
          FitRow(gap: Space.s12, runGap: 8, children: [
            OutlinedButton.icon(
              key: const Key('trip_photo_reset'),
              onPressed: _f.isCentred
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      _set(PhotoFraming.centred);
                    },
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('Reset'),
            ),
            FilledButton.icon(
              key: const Key('trip_photo_done'),
              onPressed: () => Navigator.of(context).pop(_f),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Done'),
            ),
          ]),
        ],
      ),
    );
  }
}
