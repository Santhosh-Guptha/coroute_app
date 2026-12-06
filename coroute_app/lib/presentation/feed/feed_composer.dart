import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/avatar_image_codec.dart';
import '../../data/services/private_places_store.dart';
import '../../domain/feed/feed_models.dart';
import '../../domain/feed/feed_rules.dart';
import 'feed_widgets.dart';
import 'photo_blur_screen.dart';

// v3.62 posting (canvases CommunityFeed_* board 3 "New post", RiderFeed_* boards 2-4). Community posts: admins and
// co-admins only, at most 3 sent as notices a day, a near-duplicate posts quietly or not at all. Rider posts: a finished
// ride with its route (ends and private places cut on the phone), photos (plates blurred on the phone), or a route
// question. Default audience followers and friends; Public per post. No speed, no money, no phone numbers or links.

/// A ride a rider can post (from the trip report). [track] is the raw track; it is cut here before anything is sent.
class RidePostInput {
  const RidePostInput({required this.track, this.title = '', this.durationMin});
  final List<(double, double)> track;
  final String title;
  final int? durationMin;
}

/// Photos picked and blurred, waiting to be uploaded with the post.
class _PickedPhoto {
  _PickedPhoto(this.pic);
  final EncodedPicture pic;
}

mixin _PhotoPicking<T extends StatefulWidget> on State<T> {
  final List<_PickedPhoto> photos = [];

  Future<void> addPhoto() async {
    if (photos.length >= FeedLimits.photosMax) return;
    XFile? f;
    try {
      f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048, imageQuality: 90, requestFullMetadata: false);
    } catch (_) {
      f = null;
    }
    if (f == null || !mounted) return;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    final pic = await PhotoBlurScreen.open(context, bytes, index: photos.length + 1, total: photos.length + 1);
    if (pic == null || !mounted) return;
    setState(() => photos.add(_PickedPhoto(pic)));
  }

  /// Uploads every photo; null when one failed (the words were shown).
  Future<List<String>?> uploadPhotos() async {
    final svc = feedServiceOf(context);
    if (svc == null) return null;
    final ids = <String>[];
    for (final p in photos) {
      final r = await svc.uploadPhoto(p.pic.bytes, mime: p.pic.mime);
      if (!mounted) return null;
      if (!r.ok) {
        feedSay(context, r.error!);
        return null;
      }
      ids.add(r.value!);
    }
    return ids;
  }

  Widget photoStrip() => Wrap(spacing: 8, runSpacing: 8, children: [
        for (var i = 0; i < photos.length; i++)
          Stack(key: Key('composer_photo_$i'), children: [
            ClipRRect(borderRadius: BorderRadius.circular(Radii.md), child: Image.memory(photos[i].pic.bytes, width: 88, height: 88, fit: BoxFit.cover, semanticLabel: 'Photo ${i + 1}, blurred where you chose')),
            Positioned(
              right: 0,
              top: 0,
              child: IconButton(
                tooltip: 'Remove photo ${i + 1}',
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                onPressed: () => setState(() => photos.removeAt(i)),
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 18),
              ),
            ),
          ]),
        if (photos.length < FeedLimits.photosMax)
          OutlinedButton.icon(key: const Key('composer_add_photo'), style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: addPhoto, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('Add photos')),
      ]);
}

/// "New post" for a community (admins and co-admins).
class CommunityPostComposer extends StatefulWidget {
  const CommunityPostComposer({super.key, required this.crewId, required this.crewName, this.notifiedToday = 0, this.notifiedMax = 3, this.publicCrew = true});
  final String crewId;
  final String crewName;
  final int notifiedToday;
  final int notifiedMax;
  final bool publicCrew;

  /// Pops the new post (or null).
  static Future<FeedPost?> open(BuildContext context, {required String crewId, required String crewName, CommunityFollow? follow, bool publicCrew = true}) =>
      Navigator.of(context).push<FeedPost>(MaterialPageRoute(
        builder: (_) => CommunityPostComposer(crewId: crewId, crewName: crewName, notifiedToday: follow?.notifiedToday ?? 0, notifiedMax: follow?.notifiedMax ?? FeedLimits.crewNotifiedPerDay, publicCrew: publicCrew),
      ));

  @override
  State<CommunityPostComposer> createState() => _CommunityPostComposerState();
}

class _CommunityPostComposerState extends State<CommunityPostComposer> with _PhotoPicking {
  final _text = TextEditingController();
  late bool _notify = widget.publicCrew && widget.notifiedToday < widget.notifiedMax;
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _canNotify => widget.publicCrew && widget.notifiedToday < widget.notifiedMax;

  Future<void> _post({bool force = false}) async {
    final svc = feedServiceOf(context);
    final kind = photos.isNotEmpty ? 'PHOTOS' : 'UPDATE';
    final p = FeedText.problem(_text.text, required: kind == 'UPDATE');
    setState(() => _problem = p);
    if (p != null || svc == null || _busy) return;
    setState(() => _busy = true);
    final ids = await uploadPhotos();
    if (ids == null || !mounted) return setState(() => _busy = false);
    final r = await svc.postToCommunity(widget.crewId, kind: kind, text: _text.text, photoIds: ids, notify: _notify && _canNotify, force: force);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.ok) {
      feedSay(context, r.value!.$2 ? 'Posted and sent to followers (${r.value!.$3} of ${r.value!.$4} today).' : 'Posted quietly to the feed.');
      return Navigator.of(context).pop(r.value!.$1);
    }
    if (r.code == 'DUPLICATE_POST' && !force) {
      final again = await confirmAction(context, title: 'Post this again?', message: '${r.error!}\n\nPosted again, it goes to the feed quietly, with no notice.', confirmLabel: 'Post quietly');
      if (again && mounted) return _post(force: true);
      return;
    }
    setState(() => _problem = r.error);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        key: const Key('community_composer'),
        appBar: AppBar(title: const Text('New post'), actions: const [Padding(padding: EdgeInsets.only(right: 8), child: Center(child: FeedEmergencyPill()))]),
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            Text('${widget.crewName} · to followers and members', style: AppText.label.copyWith(color: AppTheme.text2)),
            const SizedBox(height: 12),
            TextField(
              key: const Key('composer_text'),
              controller: _text,
              maxLength: FeedLimits.textMax,
              minLines: 3,
              maxLines: 8,
              decoration: InputDecoration(labelText: 'What is new?', errorText: _problem, errorMaxLines: 3),
            ),
            photoStrip(),
            const SizedBox(height: 12),
            DsSwitchRow(
              key: const Key('composer_notify'),
              label: 'Send as a notice',
              subtitle: !widget.publicCrew
                  ? 'Only public communities send notices to followers.'
                  : _canNotify
                      ? 'Post ${widget.notifiedToday + 1} of ${widget.notifiedMax} today. The rest go to the feed quietly.'
                      : 'You sent ${widget.notifiedMax} notices today. This one goes to the feed quietly.',
              value: _notify && _canNotify,
              onChanged: (v) => _canNotify ? setState(() => _notify = v) : null,
            ),
            const SizedBox(height: 8),
            Text('No phone numbers, links or asks for money. Trips you list are posted for you.', style: AppText.caption.copyWith(color: AppTheme.text2)),
            const SizedBox(height: 16),
            DsButton(key: const Key('composer_post'), label: 'Post', onPressed: _post, loading: _busy),
          ]),
        ),
      );
}

/// Post as a rider: a finished ride (with [ride]), photos, or a route question.
class RiderPostComposer extends StatefulWidget {
  const RiderPostComposer({super.key, this.ride, this.kind = 'PHOTOS'});
  final RidePostInput? ride;

  /// RIDE (needs [ride]) | PHOTOS | QUESTION
  final String kind;

  static Future<FeedPost?> open(BuildContext context, {RidePostInput? ride, String kind = 'PHOTOS'}) =>
      Navigator.of(context).push<FeedPost>(MaterialPageRoute(builder: (_) => RiderPostComposer(ride: ride, kind: ride != null ? 'RIDE' : kind)));

  @override
  State<RiderPostComposer> createState() => _RiderPostComposerState();
}

class _RiderPostComposerState extends State<RiderPostComposer> with _PhotoPicking {
  final _text = TextEditingController();
  late String _kind = widget.kind == 'RIDE' && widget.ride == null ? 'PHOTOS' : widget.kind;
  String _audience = 'followers';
  bool _busy = false;
  String? _problem;
  late final List<(double, double)> _route = widget.ride == null ? const [] : FeedRoutePrep.prepare(widget.ride!.track, PrivatePlacesStore.shared.places);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    final svc = feedServiceOf(context);
    final p = FeedText.problem(_text.text, required: _kind == 'QUESTION');
    setState(() => _problem = p);
    if (p != null || svc == null || _busy) return;
    if (_kind == 'PHOTOS' && photos.isEmpty) return setState(() => _problem = 'Add a photo.');
    if (_kind == 'RIDE' && _route.length < 2) return setState(() => _problem = 'This ride is too short to post its route.');
    setState(() => _busy = true);
    final ids = await uploadPhotos();
    if (ids == null || !mounted) return setState(() => _busy = false);
    final r = await svc.postAsRider(
      kind: _kind,
      text: _text.text,
      photoIds: ids,
      audience: _audience,
      route: _kind == 'RIDE' ? _route : null,
      routeTitle: widget.ride?.title ?? '',
      durationMin: widget.ride?.durationMin,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) return setState(() => _problem = r.error);
    feedSay(context, _audience == 'public' ? 'Posted for everyone.' : 'Posted to your followers and friends.');
    Navigator.of(context).pop(r.value);
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_kind) { 'RIDE' => 'Post your ride', 'QUESTION' => 'Ask about a route', _ => 'Post photos' };
    return Scaffold(
      key: const Key('rider_composer'),
      appBar: AppBar(title: Text(title), actions: const [Padding(padding: EdgeInsets.only(right: 8), child: Center(child: FeedEmergencyPill()))]),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          if (widget.ride == null)
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (k, l) in const [('PHOTOS', 'Photos or update'), ('QUESTION', 'Route question')])
                ChoiceChip(key: Key('composer_kind_$k'), label: Text(l), selected: _kind == k, onSelected: (_) => setState(() => _kind = k)),
            ]),
          if (_kind == 'RIDE') ...[
            if (_route.length >= 2) ...[
              FeedRoutePreview(points: _route, height: 150),
              const SizedBox(height: 6),
              Text('Start and end hidden (1 km and your private places)', style: AppText.label.copyWith(fontWeight: FontWeight.w700, color: AppTheme.accentText)),
              Text('The first and last kilometre and anything near your private places are cut before posting. Others never see where you start or end.', style: AppText.caption.copyWith(color: AppTheme.text2)),
              Wrap(spacing: 8, children: [
                DsChip(FeedWords.km(FeedRoutePrep.km(_route))),
                if (FeedWords.duration(widget.ride?.durationMin).isNotEmpty) DsChip(FeedWords.duration(widget.ride?.durationMin)),
              ]),
            ] else
              Text('This ride is too short to share its route once the ends are hidden. You can still post photos.', style: AppText.body.copyWith(color: AppTheme.text2)),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('composer_text'),
            controller: _text,
            maxLength: FeedLimits.textMax,
            minLines: 3,
            maxLines: 8,
            decoration: InputDecoration(
              labelText: _kind == 'QUESTION' ? 'Ask about a road (condition, closures, fuel)' : (_kind == 'RIDE' ? 'What was it like?' : 'Say something (optional)'),
              errorText: _problem,
              errorMaxLines: 3,
            ),
          ),
          if (_kind != 'QUESTION') photoStrip(),
          const SizedBox(height: 12),
          Text('WHO SEES IT', style: AppText.overline.copyWith(color: AppTheme.text2)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            ChoiceChip(key: const Key('composer_audience_followers'), label: const Text('Followers and friends'), selected: _audience == 'followers', onSelected: (_) => setState(() => _audience = 'followers')),
            ChoiceChip(key: const Key('composer_audience_public'), label: const Text('Public'), selected: _audience == 'public', onSelected: (_) => setState(() => _audience = 'public')),
          ]),
          const SizedBox(height: 8),
          Text('No phone numbers, links or asks for money. Photos: blur number plates first.', style: AppText.caption.copyWith(color: AppTheme.text2)),
          const SizedBox(height: 16),
          DsButton(key: const Key('composer_post'), label: 'Post', onPressed: _post, loading: _busy),
        ]),
      ),
    );
  }
}
