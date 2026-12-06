import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/coroute_logo.dart' show CoRouteBrand;
import '../../core/ui/ui.dart';
import '../../data/services/avatar_image_codec.dart';
import '../../domain/feed/feed_rules.dart';

// v3.62 rider feed photos (canvas RiderFeed_* board 3): the rider drags a box over every number plate (or face) and
// the boxes are blurred ON THE PHONE before the photo leaves it. The photo is re-encoded with no location or camera
// details. Automatic plate finding needs an on-device detector the app does not ship yet: a follow-up. No face tags.

class PhotoBlurScreen extends StatefulWidget {
  const PhotoBlurScreen({super.key, required this.bytes, this.index = 1, this.total = 1});
  final Uint8List bytes;
  final int index;
  final int total;

  /// The blurred photo, or null when the rider skipped it.
  static Future<EncodedPicture?> open(BuildContext context, Uint8List bytes, {int index = 1, int total = 1}) =>
      Navigator.of(context).push<EncodedPicture>(MaterialPageRoute(builder: (_) => PhotoBlurScreen(bytes: bytes, index: index, total: total)));

  /// Draws [image] with every box blurred (pure drawing; also used by tests through [render]).
  static Future<ui.Image> blurred(ui.Image image, List<BlurBox> boxes) async {
    final w = image.width.toDouble(), h = image.height.toDouble();
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    canvas.drawImage(image, Offset.zero, Paint());
    for (final b in boxes) {
      final r = Rect.fromLTWH(b.left * w, b.top * h, b.width * w, b.height * h);
      final sigma = (r.shortestSide / 3).clamp(8.0, 80.0);
      canvas.save();
      canvas.clipRect(r);
      // Twice: one strong blur leaves no readable letters on a plate.
      for (var i = 0; i < 2; i++) {
        canvas.drawImage(image, Offset.zero, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp));
      }
      canvas.restore();
    }
    final pic = rec.endRecording();
    try {
      return await pic.toImage(image.width, image.height);
    } finally {
      pic.dispose();
    }
  }

  @override
  State<PhotoBlurScreen> createState() => _PhotoBlurScreenState();
}

class _PhotoBlurScreenState extends State<PhotoBlurScreen> {
  ui.Image? _image;
  bool _failed = false;
  bool _busy = false;
  final List<BlurBox> _boxes = [];
  int? _sel;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _decode() async {
    try {
      final img = await AvatarImageCodec.decode(widget.bytes);
      if (!mounted) return img.dispose();
      setState(() => _image = img);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _add() => setState(() {
        _boxes.add(BlurBox.plate(_boxes.length));
        _sel = _boxes.length - 1;
      });

  void _undo() => setState(() {
        if (_boxes.isNotEmpty) _boxes.removeLast();
        _sel = _boxes.isEmpty ? null : _boxes.length - 1;
      });

  void _resize(double d) {
    final i = _sel;
    if (i == null) return;
    setState(() => _boxes[i] = _boxes[i].resized(d, d * 0.4));
  }

  Future<void> _use() async {
    final img = _image;
    if (img == null || _busy) return;
    setState(() => _busy = true);
    try {
      final out = await PhotoBlurScreen.blurred(img, _boxes);
      final enc = await AvatarImageCodec.encodeOriginal(out);
      out.dispose();
      if (!mounted) return;
      if (enc == null) {
        setState(() => _busy = false);
        return feedSayHere('This photo is too large. Try another one.');
      }
      Navigator.of(context).pop(enc);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      feedSayHere('The photo could not be prepared. Try another one.');
    }
  }

  void feedSayHere(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  @override
  Widget build(BuildContext context) {
    final img = _image;
    return Scaffold(
      key: const Key('photo_blur'),
      appBar: AppBar(title: Text(widget.total > 1 ? 'Check your photo (${widget.index} of ${widget.total})' : 'Check your photo')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          Text('Drag a box over every number plate. Boxes are blurred on your phone before the photo leaves it. A face can be blurred the same way.', style: AppText.body.copyWith(color: AppTheme.text)),
          const SizedBox(height: 12),
          if (_failed)
            Text('This photo could not be opened.', style: AppText.body.copyWith(color: AppTheme.danger))
          else if (img == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else
            AspectRatio(
              aspectRatio: img.width / img.height,
              child: LayoutBuilder(builder: (context, c) {
                final w = c.maxWidth, h = c.maxHeight;
                return Stack(children: [
                  Positioned.fill(child: RawImage(image: img, fit: BoxFit.fill)),
                  for (var i = 0; i < _boxes.length; i++)
                    Positioned(
                      left: _boxes[i].left * w,
                      top: _boxes[i].top * h,
                      width: _boxes[i].width * w,
                      height: _boxes[i].height * h,
                      child: Semantics(
                        label: 'Blur box ${i + 1}${_sel == i ? ', selected' : ''}. Drag to move',
                        button: true,
                        onTap: () => setState(() => _sel = i),
                        child: GestureDetector(
                          key: Key('blur_box_$i'),
                          onTap: () => setState(() => _sel = i),
                          onPanStart: (_) => setState(() => _sel = i),
                          onPanUpdate: (d) => setState(() => _boxes[i] = _boxes[i].moved(d.delta.dx / w, d.delta.dy / h)),
                          child: ClipRect(
                            child: BackdropFilter(
                              filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.15),
                                  border: Border.all(color: _sel == i ? CoRouteBrand.amber : Colors.white, width: _sel == i ? 3 : 2),
                                ),
                                alignment: Alignment.bottomRight,
                                child: GestureDetector(
                                  onPanUpdate: (d) => setState(() => _boxes[i] = _boxes[i].resized(d.delta.dx / w, d.delta.dy / h)),
                                  child: const SizedBox(width: 28, height: 28, child: Icon(Icons.open_in_full_rounded, size: 18, color: Colors.white)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ]);
              }),
            ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(key: const Key('blur_add'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: img == null ? null : _add, icon: const Icon(Icons.blur_on_rounded), label: const Text('Add blur box')),
            OutlinedButton.icon(key: const Key('blur_undo'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: _boxes.isEmpty ? null : _undo, icon: const Icon(Icons.undo_rounded), label: const Text('Undo')),
            if (_sel != null) ...[
              IconButton(key: const Key('blur_smaller'), tooltip: 'Make the box smaller', onPressed: () => _resize(-0.04), icon: const Icon(Icons.zoom_in_map_rounded)),
              IconButton(key: const Key('blur_bigger'), tooltip: 'Make the box bigger', onPressed: () => _resize(0.04), icon: const Icon(Icons.zoom_out_map_rounded)),
            ],
          ]),
          const SizedBox(height: 8),
          Text('Location and camera details are removed. CoRoute never tags faces, and others cannot tag you.', style: AppText.caption.copyWith(color: AppTheme.text2)),
          const SizedBox(height: 16),
          DsButton(key: const Key('blur_use'), label: 'Use photo', onPressed: img == null ? null : _use, loading: _busy),
          const SizedBox(height: 8),
          TextButton(key: const Key('blur_skip'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => Navigator.of(context).pop(), child: const Text('Skip this photo')),
        ]),
      ),
    );
  }
}
