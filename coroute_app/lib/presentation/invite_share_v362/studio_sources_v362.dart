import 'package:latlong2/latlong.dart';

import '../../data/services/crews_service.dart';
import '../../data/services/private_places_store.dart';
import '../../domain/privacy/hide_ride_ends.dart';
import '../../domain/share/share_kit_models.dart';
import '../../domain/share/share_v362.dart';
import '../../domain/social/club_fields.dart';
import '../../domain/tracking/geo_math.dart';
import '../../domain/trips/trip_plan.dart';
import '../report/ride_share_card.dart' show RideShareData;

/// v3.62 wave 4: what a share card is drawn from, built from the data each entry point already has. Positions never
/// reach a card untrimmed: every route goes through TripCardPrivacy.sanitizeTrail (500 m at both ends, private places).
class StudioInput {
  const StudioInput({required this.source, required this.facts, required this.payload, this.trail = const [], this.breaks = const {}, this.look, this.clubPhotoUrl, this.rawTrail = const [], this.rawBreaks = const {}});

  final StudioSource source;
  final StudioFacts facts;

  /// The existing Share Kit payload: the share path, its message languages and the e-mail invite use it.
  final ShareItemPayload payload;
  final List<LatLng> trail;
  final Set<int> breaks;
  final ClubLook? look;
  final String? clubPhotoUrl;

  /// v3.62 part D (item 16): the rider's OWN untrimmed route (ride recaps only), kept on this phone (never drawn): its first point is where the
  /// "Hide where your ride starts and ends?" zone goes, and [retrimmed] draws the card again after a zone was added.
  final List<LatLng> rawTrail;
  final Set<int> rawBreaks;

  /// The ride's real start (first usable raw point), or null when the card has no route.
  (double, double)? get rawStart => HideRideEnds.startOf([for (final p in rawTrail) (p.latitude, p.longitude)]);

  /// The same input with the route trimmed again against the zones in use now (after "Hide start and end").
  StudioInput retrimmed() {
    if (rawTrail.isEmpty) return this;
    final t = _trim(rawTrail, rawBreaks);
    return StudioInput(source: source, facts: facts, payload: payload, trail: t.points, breaks: t.breaks, look: look, clubPhotoUrl: clubPhotoUrl, rawTrail: rawTrail, rawBreaks: rawBreaks);
  }

  static ({List<LatLng> points, Set<int> breaks}) _trim(List<LatLng> raw, Set<int> breaks) =>
      TripCardPrivacy.sanitizeTrail(raw, breaks: breaks, zones: PrivatePlacesStore.shared.places, trimM: TripCardPrivacy.defaultTrimM);

  /// A finished ride (the ride report's share data).
  static StudioInput rideRecap(RideShareData d, {String link = ''}) {
    final t = _trim(d.sketch, d.sketchBreaks);
    return StudioInput(
      source: StudioSource.rideRecap,
      facts: StudioFacts(
        title: d.tripName,
        from: d.from,
        to: d.to,
        date: d.date,
        distanceKm: d.hasDistance ? d.distanceM / 1000 : 0,
        rideMinutes: d.ridingMs == null ? 0 : (d.ridingMs! / 60000).round(),
        stops: d.stops,
        riders: d.riders,
        climbM: d.climbM, // v3.62 climb: 0 = not known, the cards leave it off
        nightRide: d.date.hour >= 19 || d.date.hour < 5,
      ),
      payload: ShareItemPayload.rideReport(data: d, link: link),
      trail: t.points,
      breaks: t.breaks,
      rawTrail: d.sketch,
      rawBreaks: d.sketchBreaks,
    );
  }

  /// A planned trip invite. The meet-up is the host's place name; the route line is trimmed like a ride.
  static StudioInput tripInvite(TripSummary s, {TripDetail? detail, required String link, String clubName = '', ClubLook? look}) {
    final raw = detail == null || detail.polyline.isEmpty ? const <(double, double)>[] : (GeoMath.decodePolyline(detail.polyline) ?? const <(double, double)>[]);
    final t = _trim([for (final p in raw) LatLng(p.$1, p.$2)], const {});
    return StudioInput(
      source: StudioSource.rideInvite,
      facts: StudioFacts(
        title: s.name,
        from: s.startName,
        to: s.destinationName,
        date: s.scheduledAt == null ? null : DateTime.fromMillisecondsSinceEpoch(s.scheduledAt!),
        distanceKm: s.distanceKm,
        stops: detail?.stops.length ?? 0,
        code: s.joinCode,
        link: link,
        meetAt: detail?.meetingPoint.isNotEmpty == true ? detail!.meetingPoint : s.meetingPointName,
        going: s.counts.going,
        riderLimit: s.riderLimit,
        clubName: clubName,
      ),
      payload: ShareItemPayload.plannedTrip(
        tripName: s.name,
        whenText: TripPlanRules.whenLabel(s.scheduledAt),
        code: s.joinCode,
        link: link,
        hostName: s.hostFirstName,
        goingCount: s.counts.going,
        canEmailInvite: s.myRole == TripRole.host,
      ),
      trail: t.points,
      breaks: t.breaks,
      // v3.62 part D: no rawTrail: a planned line starts where the host planned (often a meet-up), never the rider's
      // own start, so an invite never offers "Hide start and end" (a zone there would hide them from their group).
      look: look,
    );
  }

  /// A club or crew (the club page). Crews have no join code in the gateway, so code templates show "Needs a join code".
  static StudioInput club(CrewDetail c, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final monthStart = DateTime(n.year, n.month).millisecondsSinceEpoch;
    return StudioInput(
      source: StudioSource.clubInvite,
      facts: StudioFacts(
        title: c.name,
        clubName: c.name,
        city: c.city ?? '',
        members: c.memberCount,
        rules: c.houseRules.rules,
        newMembers: [
          for (final m in c.members)
            if (m.joinedAt >= monthStart && m.joinedAt > c.createdAt) (m.displayName.trim().isEmpty ? m.username : m.displayName.trim().split(' ').first),
        ],
      ),
      payload: ShareItemPayload.clubInvite(clubName: c.name, code: '', link: '', city: c.city ?? '', members: c.memberCount, canEmailInvite: false),
      look: c.look,
      clubPhotoUrl: c.photoUrl,
    );
  }

  /// Any other Share Kit payload that opens the studio (a planned trip shared from elsewhere, a club, a ride report).
  static StudioInput fromPayload(ShareItemPayload p) {
    final d = p.rideData;
    if (p.kind == ShareItemKind.rideReport && d != null) return rideRecap(d, link: p.link);
    final source = p.kind == ShareItemKind.clubInvite ? StudioSource.clubInvite : (p.kind == ShareItemKind.rideReport ? StudioSource.rideRecap : StudioSource.rideInvite);
    return StudioInput(
      source: source,
      facts: StudioFacts(
        title: p.title,
        to: p.placeLabel,
        code: p.code,
        link: p.link,
        clubName: p.kind == ShareItemKind.clubInvite ? p.title : '',
        city: p.city,
        members: p.memberCount,
        going: p.kind == ShareItemKind.plannedTrip ? p.memberCount : 0,
      ),
      payload: p,
    );
  }
}
