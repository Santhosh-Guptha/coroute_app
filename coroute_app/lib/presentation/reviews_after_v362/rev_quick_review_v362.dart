// v3.62 wave 5 boards Rev_QuickReview and Rev_StayReview: one tap on the stars, then the chips of this place type.
//
// Opened by showPlaceReviewSheet while `redesignV362` is on (the old PlaceReviewSheet is unchanged). The v2 chips and
// the stay answers ("Room for riders", "Where did the bikes sleep?", "Would you stay again?") need `reviewsV2`; with it
// off the sheet shows the old chips of the category. A Road points number shows only with `roadCred` on, from the
// gateway's values: a stay review earns the normal review points (the board's "+25" has no reason in the ledger).
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/place_review_service.dart';
import '../../domain/places/place_poi.dart';
import '../../domain/places/poi_category.dart';
import '../../domain/places/review_v2.dart';
import '../map_places/place_review_sheet.dart';
import '../map_places/place_style.dart';
import 'rev_kit_v362.dart';

class QuickReviewSheetV362 extends StatefulWidget {
  const QuickReviewSheetV362({super.key, required this.place, required this.service, this.dwellMin = 0, this.mine});
  final PlacePoi place;
  final PlaceReviewService service;
  final int dwellMin;
  final PlaceReviewItem? mine;

  @override
  State<QuickReviewSheetV362> createState() => _QuickReviewSheetV362State();
}

class _QuickReviewSheetV362State extends State<QuickReviewSheetV362> {
  late int _rating = widget.mine?.rating ?? 0;
  late final TextEditingController _text = TextEditingController(text: widget.mine?.text ?? '');
  final TextEditingController _name = TextEditingController();
  late final Set<String> _chips = {...?widget.mine?.chips};
  late StayRoom? _room = widget.mine?.stay?.room;
  late StayParking? _parking = widget.mine?.stay?.parking;
  late StayAgain? _again = widget.mine?.stay?.again;
  Uint8List? _photo;
  String? _photoMime;
  String? _photoNote;
  bool _sending = false;
  String? _error;

  PlacePoi get _p => widget.place;
  bool get _isStay => _p.category == PoiCategory.stay;
  bool get _unmapped => _p.id.startsWith('cell:') && !_p.hasName;

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    String? problem;
    Uint8List? bytes;
    String? mime;
    try {
      final f = await ImagePicker().pickImage(source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 75, requestFullMetadata: false);
      if (f != null) {
        bytes = await f.readAsBytes();
        mime = PlaceReviewSheet.photoMimeOf(bytes);
        if (mime == null) {
          problem = 'Use a JPEG, PNG or WebP photo.';
          bytes = null;
        } else if (bytes.length > PlaceReviewSheet.maxPhotoBytes) {
          problem = 'This photo is too large. Pick a smaller one.';
          bytes = null;
        }
      }
    } catch (_) {
      problem = source == ImageSource.camera ? 'Could not open the camera.' : 'Could not open your photos.';
    }
    if (!mounted) return;
    setState(() {
      if (bytes != null) {
        _photo = bytes;
        _photoMime = mime;
      }
      _photoNote = problem;
    });
  }

  Future<void> _send(bool v2) async {
    if (_rating < 1 || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    var photoFailed = false;
    try {
      final chips = v2 ? ReviewChipsV2.toSend(_chips, _p.category.name) : _chips.toList();
      final review = await widget.service.submit(
        place: _p,
        rating: _rating,
        text: _text.text,
        dwellMin: widget.dwellMin,
        chips: chips,
        placeName: _unmapped ? _name.text : null,
        stay: v2 && _isStay ? StayFields(room: _room, parking: _parking, again: _again) : null,
      );
      final photo = _photo, mime = _photoMime;
      if (photo != null && mime != null && review != null) {
        try {
          await widget.service.uploadPhoto(review.reviewId, photo, mime);
        } catch (_) {
          photoFailed = true;
        }
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.statusCode == 0 ? 'No connection. Try again when you have signal.' : e.message;
        });
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = 'Could not send your rating. Please try again.';
        });
      }
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop(true);
    messenger?.showSnackBar(SnackBar(
      content: Text(photoFailed
          ? 'Thanks! Your rating is in, but the photo did not upload.'
          : (_photo != null ? 'Thanks! Your photo appears after a quick check.' : 'Thanks! Your rating helps the riders coming after you.')),
    ));
  }

  Widget _question<T>(String key, String title, String? sub, List<T> values, String Function(T) label, String Function(T) wire, T? picked, ValueChanged<T?> onPick) => Padding(
        key: ValueKey(key),
        padding: const EdgeInsets.only(top: Space.s12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
          if (sub != null) Text(sub, style: AppText.caption.copyWith(color: AppTheme.muted)),
          const SizedBox(height: Space.s4),
          Wrap(spacing: Space.s8, runSpacing: Space.s4, children: [
            for (final v in values)
              ChoiceChip(
                key: ValueKey('${key}_${wire(v)}'),
                label: Text(label(v)),
                selected: picked == v,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: _sending ? null : (on) => onPick(on ? v : null),
              ),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final v2 = context.revV2;
    final pts = reviewPointsOf(context);
    final name = _p.hasName ? _p.displayName : _p.category.singular;
    final askStay = v2 && _isStay;
    final chips = v2 ? RevChips.v2For(_p.category.name) : PlaceReviewSheet.tagsFor(_p.category);
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      key: const Key('rev_quick_review'),
      padding: EdgeInsets.fromLTRB(Space.s24, Space.s16, Space.s24, Space.s24 + bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 22, backgroundColor: _p.category.color, child: Icon(_p.category.icon, color: Colors.white)),
            const SizedBox(width: Space.s12),
            Expanded(
              child: askStay
                  ? RevHeading(revT('v362.rev.stay.title'), sub: '$name · ${revT('v362.rev.stay.sub').toLowerCase()}')
                  : RevHeading(revT('v362.rev.quick.title', {'name': name}),
                      sub: widget.dwellMin > 0 ? 'You spent ${widget.dwellMin} min here · ${_p.category.singular}' : _p.category.singular),
            ),
          ]),
          const SizedBox(height: Space.s12),
          if (askStay) Text('Overall', style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
          RevStars(value: _rating, enabled: !_sending, onChanged: (v) => setState(() => _rating = v)),
          const SizedBox(height: Space.s8),
          Text('${revT('v362.rev.chips.title')} ${revT('v362.rev.chips.sub')}', style: AppText.label.copyWith(fontWeight: FontWeight.w800, color: AppTheme.text)),
          const SizedBox(height: Space.s4),
          RevChips(chips: chips, selected: _chips, enabled: !_sending, onToggle: (id, on) => setState(() => on ? _chips.add(id) : _chips.remove(id))),
          if (askStay) ...[
            _question<StayRoom>('stayRoom', 'Room for riders', 'Space for helmets, jackets and wet boots', StayRoom.values, (v) => v.label, (v) => v.wire, _room,
                (v) => setState(() => _room = v)),
            _question<StayParking>('stayBikes', 'Where did the bikes sleep?', null, StayParking.values, (v) => v.label, (v) => v.wire, _parking,
                (v) => setState(() => _parking = v)),
            _question<StayAgain>('stayAgain', 'Would you stay again?', null, StayAgain.values, (v) => v.label, (v) => v.wire, _again,
                (v) => setState(() => _again = v)),
          ],
          if (_unmapped) ...[
            const SizedBox(height: Space.s12),
            TextField(
              key: const ValueKey('placeReviewName'),
              controller: _name,
              enabled: !_sending,
              maxLength: 80,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name of the place (optional)', border: OutlineInputBorder()),
            ),
          ],
          const SizedBox(height: Space.s12),
          TextField(
            key: const ValueKey('rev_words'),
            controller: _text,
            enabled: !_sending,
            maxLength: PlaceReviewService.maxTextChars,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: revT('v362.rev.words'), helperText: revT('v362.rev.words.hint'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: Space.s8),
          if (_photo != null)
            Row(children: [
              ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(_photo!, width: 64, height: 64, fit: BoxFit.cover)),
              const SizedBox(width: Space.s12),
              Expanded(child: Text(_isStay ? 'Show the parking, not number plates or faces.' : revT('v362.rev.photoNote'), style: AppText.caption.copyWith(color: AppTheme.text2))),
              IconButton(tooltip: 'Remove photo', onPressed: _sending ? null : () => setState(() => _photo = null), icon: const Icon(Icons.close_rounded)),
            ])
          else ...[
            FitRow(gap: Space.s12, children: [
              OutlinedButton.icon(
                key: const ValueKey('rev_camera'),
                onPressed: _sending ? null : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(_isStay ? 'Parking photo' : 'Camera'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              ),
              OutlinedButton.icon(
                key: const ValueKey('rev_gallery'),
                onPressed: _sending ? null : () => _pick(ImageSource.gallery),
                icon: const Icon(Icons.photo_outlined),
                label: const Text('Photo'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              ),
            ]),
            Padding(
              padding: const EdgeInsets.only(top: Space.s4),
              child: Text(_isStay ? 'Show the parking, not number plates or faces. Photos appear after a quick check.' : revT('v362.rev.photoNote'),
                  style: AppText.caption.copyWith(color: AppTheme.muted)),
            ),
          ],
          if (_photoNote != null) Text(_photoNote!, style: AppText.caption.copyWith(color: AppTheme.warnText)),
          const SizedBox(height: Space.s12),
          Row(children: [
            Icon(Icons.lock_outline_rounded, size: 16, color: AppTheme.muted),
            const SizedBox(width: Space.s8),
            Expanded(child: Text(revT('v362.rev.firstName'), style: AppText.caption.copyWith(color: AppTheme.muted))),
          ]),
          if (_error != null) ...[
            const SizedBox(height: Space.s12),
            Container(
              key: const ValueKey('placeReviewError'),
              padding: const EdgeInsets.all(Space.s12),
              decoration: BoxDecoration(color: AppTheme.warnTint, borderRadius: BorderRadius.circular(12), border: Border.all(color: AppTheme.warnBorder)),
              child: Text(_error!, style: AppText.body.copyWith(color: AppTheme.warnText)),
            ),
          ],
          const SizedBox(height: Space.s16),
          Row(children: [
            Expanded(
              child: FilledButton(
                key: const ValueKey('rev_send'),
                onPressed: _rating < 1 || _sending ? null : () => _send(v2),
                // v3.62 polish: white-on-teal in dark mode too (theme onPrimary is near-black there).
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: AppTheme.brand, foregroundColor: Colors.white),
                child: _sending
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : Text(_rating < 1
                        ? 'Tap the stars to rate'
                        : (widget.mine != null ? 'Update rating' : revT(askStay ? 'v362.rev.sendStay' : 'v362.rev.send'))),
              ),
            ),
            if (pts != null) ...[const SizedBox(width: Space.s8), RevRpTag(pts)],
          ]),
        ]),
      ),
    );
  }
}
