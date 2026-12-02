import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../presentation/report/ride_share_card.dart' show RideShareData;
import '../privacy/private_places.dart';
import 'ride_card.dart';

/// All 7 shareable item kinds covered by Share Kit (docs/NEXT_AGENT_PROMPT_share_kit.md).
enum ShareItemKind {
  rideInvite,
  plannedTrip,
  friendInvite,
  clubInvite,
  guardianLive,
  rideReport,
  badge,
}

enum ShareLanguage {
  en('en', 'English'),
  hi('hi', 'हिन्दी'),
  te('te', 'తెలుగు');

  final String code;
  final String label;
  const ShareLanguage(this.code, this.label);

  static ShareLanguage fromCode(String? raw) {
    final c = (raw ?? '').trim().toLowerCase();
    for (final v in values) {
      if (v.code == c || c.startsWith('${v.code}_') || c.startsWith('${v.code}-')) return v;
    }
    return ShareLanguage.en;
  }
}

enum TripCardLayout {
  photoFull('Photo'),
  photoStats('Photo + stats'),
  routeSketch('Route');

  final String label;
  const TripCardLayout(this.label);
}

enum TripCardThemeMode { light, dark }

enum WatermarkCorner { bottomLeft, bottomRight }

/// Selectable facts on customizable trip cards. Speed is NEVER an option (prompt §5 privacy rule).
enum TripCardFact {
  distance('Distance'),
  time('Time'),
  riders('Riders'),
  places('Places'),
  climb('Climb');

  final String label;
  const TripCardFact(this.label);
}

enum ShareCardSize {
  story(1080, 1920, 'Story · 9:16'),
  square(1080, 1080, 'Square · 1:1'),
  preview(1200, 630, 'Preview · 1.9:1');

  final int widthPx;
  final int heightPx;
  final String label;
  const ShareCardSize(this.widthPx, this.heightPx, this.label);

  double get aspectRatio => widthPx / heightPx;
}

/// Customizable trip-card state + non-bypassable rules (§5 & design canvas Main/CardPhoto/CardStats/CardSketch).
@immutable
class TripCardConfig {
  static const int maxTitleChars = 40;
  static const int maxCaptionChars = 80;
  static const double minWatermarkWidthFraction = 0.06;

  final TripCardLayout layout;
  final TripCardThemeMode theme;
  final ShareCardSize size;
  final WatermarkCorner watermarkCorner;
  final String? photoPath;
  final String title;
  final String caption;
  final Set<TripCardFact> facts;
  final bool includeTimeOfDay;

  /// v3.60.0 review (owner: "options to adjust the image"): how the photo sits in the card.
  final PhotoFraming framing;

  const TripCardConfig({
    this.layout = TripCardLayout.photoFull,
    this.theme = TripCardThemeMode.dark,
    this.size = ShareCardSize.story,
    this.watermarkCorner = WatermarkCorner.bottomRight,
    this.photoPath,
    this.title = 'My Ride',
    this.caption = '',
    this.facts = const {TripCardFact.distance, TripCardFact.time, TripCardFact.riders},
    this.includeTimeOfDay = false,
    this.framing = PhotoFraming.centred,
  });

  /// Mandatory CoRoute watermark width fraction (always >= 6% of card width, never removable).
  static double enforceWatermarkFraction(double requestedFraction) =>
      requestedFraction < minWatermarkWidthFraction ? minWatermarkWidthFraction : requestedFraction;

  bool get watermarkRequired => true;

  TripCardConfig copyWith({
    TripCardLayout? layout,
    TripCardThemeMode? theme,
    ShareCardSize? size,
    WatermarkCorner? watermarkCorner,
    Object? photoPath = _keep,
    String? title,
    String? caption,
    Set<TripCardFact>? facts,
    bool? includeTimeOfDay,
    PhotoFraming? framing,
  }) {
    final nextTitle = clampText(title ?? this.title, maxTitleChars, fallback: 'My Ride');
    final nextCaption = clampText(caption ?? this.caption, maxCaptionChars, fallback: '');
    final nextFacts = enforceNonEmptyFacts(facts ?? this.facts);
    final nextPhoto = identical(photoPath, _keep) ? this.photoPath : photoPath as String?;
    // A new (or no) photo starts centred again.
    final nextFraming = nextPhoto != this.photoPath ? (framing ?? PhotoFraming.centred) : (framing ?? this.framing);
    return TripCardConfig(
      layout: layout ?? this.layout,
      theme: theme ?? this.theme,
      size: size ?? this.size,
      watermarkCorner: watermarkCorner ?? this.watermarkCorner,
      photoPath: nextPhoto,
      title: nextTitle,
      caption: nextCaption,
      facts: nextFacts,
      includeTimeOfDay: includeTimeOfDay ?? this.includeTimeOfDay,
      framing: nextFraming.clamped(),
    );
  }

  /// Toggles [fact], refusing to turn off the last remaining fact (prompt §5: >= 1 fact always).
  TripCardConfig toggleFact(TripCardFact fact) {
    final next = Set<TripCardFact>.from(facts);
    if (next.contains(fact)) {
      if (next.length <= 1) return this;
      next.remove(fact);
    } else {
      next.add(fact);
    }
    return copyWith(facts: next);
  }

  static Set<TripCardFact> enforceNonEmptyFacts(Set<TripCardFact> raw) {
    if (raw.isEmpty) return const {TripCardFact.distance};
    return Set<TripCardFact>.unmodifiable(raw);
  }

  static String clampText(String s, int max, {required String fallback}) {
    final cleaned = s.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    if (cleaned.isEmpty) return fallback;
    return cleaned.length <= max ? cleaned : cleaned.substring(0, max);
  }
}

const Object _keep = Object();

/// v3.60.0 review (owner, 2 Dec 2026: "sharing trip having the image upload, give options to adjust the
/// image"): zoom and position of the photo inside a share card. The card is captured from the screen, so
/// the photo file itself is never changed. Pure numbers, tested without a device.
///
///  * [zoom] 1..[maxZoom]; 1 = the photo just covers its frame.
///  * [ax], [ay] -1..1: which part stays in view (as Flutter's `Alignment`: -1 = left / top edge).
@immutable
class PhotoFraming {
  static const double maxZoom = 4;
  static const PhotoFraming centred = PhotoFraming();

  final double zoom;
  final double ax;
  final double ay;
  const PhotoFraming({this.zoom = 1, this.ax = 0, this.ay = 0});

  bool get isCentred => this == centred;

  static double _fit(double v, double lo, double hi, double fallback) => v.isFinite ? v.clamp(lo, hi).toDouble() : fallback;

  /// Every number inside its limits (non-finite numbers fall back to centred).
  PhotoFraming clamped() => PhotoFraming(zoom: _fit(zoom, 1, maxZoom, 1), ax: _fit(ax, -1, 1, 0), ay: _fit(ay, -1, 1, 0));

  /// Drag by ([dx], [dy]) on a frame [viewW] x [viewH]: the photo follows the finger, so the part in
  /// view moves the other way. Zoomed in, the same drag moves less of the photo.
  PhotoFraming pan(double dx, double dy, double viewW, double viewH) {
    if (!(viewW > 0) || !(viewH > 0)) return clamped();
    final z = clamped().zoom;
    return PhotoFraming(zoom: z, ax: ax - 2 * dx / (viewW * z), ay: ay - 2 * dy / (viewH * z)).clamped();
  }

  PhotoFraming zoomTo(double z) => PhotoFraming(zoom: z, ax: ax, ay: ay).clamped();

  @override
  bool operator ==(Object other) =>
      other is PhotoFraming && (other.zoom - zoom).abs() < 1e-9 && (other.ax - ax).abs() < 1e-9 && (other.ay - ay).abs() < 1e-9;

  @override
  int get hashCode => Object.hash((zoom * 1e4).round(), (ax * 1e4).round(), (ay * 1e4).round());

  @override
  String toString() => 'PhotoFraming(zoom: $zoom, ax: $ax, ay: $ay)';
}

/// Privacy trimmer for customizable trip cards: hides 500 m from start & end + private zones.
class TripCardPrivacy {
  TripCardPrivacy._();

  static const double defaultTrimM = 500.0;

  static ({List<LatLng> points, Set<int> breaks}) sanitizeTrail(
    List<LatLng> raw, {
    Set<int> breaks = const {},
    List<PrivatePlace> zones = const [],
    double trimM = defaultTrimM,
  }) {
    final ends = RideCard.trimEnds(raw, breaks, meters: trimM);
    if (zones.isEmpty) return ends;
    return RideCard.withoutZones(
      ends.points,
      ends.breaks,
      (p) => PrivatePlaces.isNear(zones, p.latitude, p.longitude),
    );
  }
}

/// Unified payload passed to ShareKitSheet / ShareKitMessages across all 7 shareable items.
@immutable
class ShareItemPayload {
  final ShareItemKind kind;
  final String title;
  final String hostName;
  final String whenText;
  final String code;
  final String link;
  final String placeLabel;
  final int memberCount;
  final String city;
  final String badgeMetric;
  final String distanceText;
  final String durationText;
  final RideShareData? rideData;
  final TripCardConfig? cardConfig;
  final bool canEmailInvite;
  final String? groupId;

  const ShareItemPayload({
    required this.kind,
    required this.title,
    this.hostName = '',
    this.whenText = '',
    this.code = '',
    this.link = '',
    this.placeLabel = '',
    this.memberCount = 0,
    this.city = '',
    this.badgeMetric = '',
    this.distanceText = '',
    this.durationText = '',
    this.rideData,
    this.cardConfig,
    this.canEmailInvite = false,
    this.groupId,
  });

  /// Rule (§4 / §2): Guardian live link is strictly text-only and NEVER attaches an image.
  bool get allowImage => kind != ShareItemKind.guardianLive;

  factory ShareItemPayload.rideInvite({
    required String rideName,
    required String code,
    required String link,
    String hostName = '',
    String whenText = 'Today',
    int riders = 1,
    String? groupId,
    bool canEmailInvite = false,
  }) =>
      ShareItemPayload(
        kind: ShareItemKind.rideInvite,
        title: rideName,
        hostName: _firstName(hostName),
        whenText: whenText,
        code: code,
        link: link,
        memberCount: riders,
        groupId: groupId,
        canEmailInvite: canEmailInvite,
      );

  factory ShareItemPayload.plannedTrip({
    required String tripName,
    required String whenText,
    required String code,
    required String link,
    String hostName = '',
    int goingCount = 1,
    bool canEmailInvite = false,
  }) =>
      ShareItemPayload(
        kind: ShareItemKind.plannedTrip,
        title: tripName,
        hostName: _firstName(hostName),
        whenText: whenText,
        code: code,
        link: link,
        memberCount: goingCount,
        canEmailInvite: canEmailInvite,
      );

  factory ShareItemPayload.friendInvite({
    required String hostName,
    required String code,
    required String link,
    bool canEmailInvite = true,
  }) =>
      ShareItemPayload(
        kind: ShareItemKind.friendInvite,
        title: 'Ride with me on CoRoute',
        hostName: _firstName(hostName),
        code: code,
        link: link,
        canEmailInvite: canEmailInvite,
      );

  factory ShareItemPayload.clubInvite({
    required String clubName,
    required String code,
    required String link,
    String city = '',
    int members = 0,
    bool canEmailInvite = true,
  }) =>
      ShareItemPayload(
        kind: ShareItemKind.clubInvite,
        title: clubName,
        code: code,
        link: link,
        city: city,
        memberCount: members,
        canEmailInvite: canEmailInvite,
      );

  factory ShareItemPayload.guardianLive({
    required String link,
    bool canEmailInvite = true,
  }) =>
      ShareItemPayload(
        kind: ShareItemKind.guardianLive,
        title: 'Follow my CoRoute ride live',
        link: link,
        canEmailInvite: canEmailInvite,
      );

  factory ShareItemPayload.rideReport({
    required RideShareData data,
    TripCardConfig config = const TripCardConfig(),
    String link = '',
  }) =>
      ShareItemPayload(
        kind: ShareItemKind.rideReport,
        title: config.title.isNotEmpty ? config.title : data.tripName,
        whenText: _shortDate(data.date),
        distanceText: _kmLabel(data.distanceM),
        durationText: data.ridingMs != null ? _durLabel(data.ridingMs!) : '',
        placeLabel: data.to,
        memberCount: data.riders,
        link: link,
        rideData: data,
        cardConfig: config,
      );

  factory ShareItemPayload.badge({
    required String badgeTitle,
    required String metric,
    String dateText = '',
    String link = '',
  }) =>
      ShareItemPayload(
        kind: ShareItemKind.badge,
        title: badgeTitle,
        badgeMetric: metric,
        whenText: dateText,
        link: link,
      );

  static String _firstName(String full) {
    final parts = full.trim().split(RegExp(r'\s+'));
    return parts.isEmpty ? '' : parts.first;
  }

  static String _shortDate(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  static String _kmLabel(double? meters) {
    if (meters == null || meters <= 0) return '';
    final km = meters / 1000.0;
    return km >= 100 ? '${km.round()} km' : '${km.toStringAsFixed(1)} km';
  }

  static String _durLabel(int ms) {
    if (ms <= 0) return '';
    final mins = (ms / 60000).round();
    final h = mins ~/ 60;
    final m = mins % 60;
    if (h <= 0) return '$m min';
    return '$h h ${m.toString().padLeft(2, '0')}';
  }
}
