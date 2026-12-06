import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import '../../data/services/club_rides_service.dart';
import '../../domain/club_rides/club_ride_models.dart';
import '../../domain/club_rides/club_ride_words.dart';
import '../../domain/home/home_v3_stories.dart' show HomeStory;
import 'club_ride_host_flow.dart';
import 'club_ride_page.dart';
import 'club_ride_widgets.dart';

// v3.62 club-hosted rides: ready-made pieces for the screens other agents own (club page Rides tab, Community "Coming
// up", Explore, Home stories). Each hides itself while `communityRides` + `clubRidesV2` are off, so wiring them in is
// one line and safe on an old gateway.

// v3.62 wiring: null without an ApiClient (signed out, tests); the pieces then hide themselves.
ClubRidesService? _svcOf(BuildContext context) {
  final api = context.read<ApiClient?>();
  return api == null ? null : ClubRidesService.of(api);
}

/// Both switches on and an ApiClient to ask.
bool _usable(BuildContext context) => ClubRidesService.enabled && context.read<ApiClient?>() != null;

/// The club page Rides tab: this club's upcoming club rides, and "Host a ride" for members who may host.
class ClubRidesSection extends StatefulWidget {
  const ClubRidesSection({super.key, required this.crewId, this.clubName = '', this.canHost = false, this.canPublic = false, this.showHeader = true});
  final String crewId;
  final String clubName;

  /// The viewer may create rides here (club admins / hosts: the club page knows).
  final bool canHost;

  /// Club level 2+ or an approved operator (Public is offered in the host flow).
  final bool canPublic;
  final bool showHeader;

  @override
  State<ClubRidesSection> createState() => _ClubRidesSectionState();
}

class _ClubRidesSectionState extends State<ClubRidesSection> {
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didUpdateWidget(covariant ClubRidesSection old) {
    super.didUpdateWidget(old);
    if (old.crewId != widget.crewId) _load();
  }

  Future<void> _load() async {
    final svc = mounted && ClubRidesService.enabled ? _svcOf(context) : null;
    if (svc == null) return;
    await svc.loadClub(widget.crewId, clubName: widget.clubName);
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _host() async {
    final svc = ClubRidesService.enabled ? _svcOf(context) : null;
    final canPublic = widget.canPublic || (svc?.canPublicOf(widget.crewId) ?? false);
    // v3.62 community rides: crew words; a member host (the crew lets members host) never gets Public.
    await ClubRideHostFlow.open(context, widget.crewId, clubName: widget.clubName, canPublic: canPublic, isCrew: svc?.isCrewOf(widget.crewId) ?? false, publicAdminsOnly: !widget.canHost);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!_usable(context)) return const SizedBox.shrink();
    final svc = _svcOf(context)!;
    return ListenableBuilder(
      key: const Key('cr_club_section'),
      listenable: svc,
      builder: (context, _) {
        final now = DateTime.now();
        final rides = svc.ridesOf(widget.crewId).where((r) => !r.cancelled && (r.endAt ?? r.startAt).isAfter(now.subtract(const Duration(hours: 12)))).toList();
        // v3.62 community rides: the gateway's "who can host" answer wins (members may host when the crew allows it);
        // crew words for crews.
        final canHost = svc.canHostOf(widget.crewId) ?? widget.canHost;
        final word = svc.isCrewOf(widget.crewId) ? 'crew' : 'club';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.showHeader)
              DsSectionHeader(
                '${word.toUpperCase()} RIDES',
                trailing: rides.isEmpty ? null : Text('${rides.length}', style: AppText.caption.copyWith(color: AppTheme.text2)),
              ),
            if (!_loaded && rides.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (rides.isEmpty)
              DsCard(
                dashed: true,
                child: Text(
                  canHost ? 'No $word rides yet. Host the first one.' : 'No $word rides coming up.',
                  style: AppText.body.copyWith(color: AppTheme.text2),
                ),
              ),
            for (final r in rides)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: ClubRideCard(
                  ride: r,
                  showClub: false,
                  onTap: () async {
                    await ClubRidePage.open(context, r.crewId, r.rideId);
                    await _load();
                  },
                ),
              ),
            if (canHost) ...[
              const SizedBox(height: 12),
              DsButton(key: const Key('cr_host_open'), label: 'Host a $word ride', icon: Icons.add_road_rounded, tone: DsButtonTone.outline, onPressed: _host),
              if (svc.needsCheckOf(widget.crewId))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('An admin checks your ride before the $word sees it.', style: AppText.caption.copyWith(color: AppTheme.text2)),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// Community "Coming up": my next club rides across the clubs loaded so far (in, held seat, asked, waitlist).
class MyClubRidesComingUp extends StatelessWidget {
  const MyClubRidesComingUp({super.key, this.max = 3, this.header, this.bold = false, this.hide = const {}});
  final int max;

  /// Shown above the cards only when there is at least one (a band title, a gap).
  final Widget? header;

  /// The Bold card (picture) or the Calm one.
  final bool bold;

  /// Ride ids already shown by the screen (not listed twice).
  final Set<String> hide;

  @override
  Widget build(BuildContext context) {
    if (!_usable(context)) return const SizedBox.shrink();
    final svc = _svcOf(context)!;
    return ListenableBuilder(
      listenable: svc,
      builder: (context, _) {
        final mine = svc.myUpcoming().where((r) => !hide.contains(r.rideId)).take(max).toList();
        if (mine.isEmpty) return const SizedBox.shrink();
        return Column(
          key: const Key('cr_coming_up'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?header,
            for (final r in mine)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ClubRideCard(ride: r, bold: bold, onTap: () => ClubRidePage.open(context, r.crewId, r.rideId)),
              ),
          ],
        );
      },
    );
  }
}

/// Explore: public club rides near the rider (area and rounded km only). Hidden when there are none.
class PublicClubRidesStrip extends StatefulWidget {
  const PublicClubRidesStrip({super.key, this.lat, this.lng, this.city, this.title = 'Club rides near you', this.bold = true, this.header});
  final double? lat;
  final double? lng;
  final String? city;
  final String title;

  /// Bold picture cards (default) or Calm cards.
  final bool bold;

  /// The screen's own section title (replaces the default header); shown only when there are rides.
  final Widget? header;

  @override
  State<PublicClubRidesStrip> createState() => _PublicClubRidesStripState();
}

class _PublicClubRidesStripState extends State<PublicClubRidesStrip> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  // v3.62 wiring: the screen's fix often comes after the first build (last known position, "Use my location"): ask
  // again for the new point (the 60 s cache is not per place).
  @override
  void didUpdateWidget(covariant PublicClubRidesStrip old) {
    super.didUpdateWidget(old);
    if (old.lat != widget.lat || old.lng != widget.lng || old.city != widget.city) _load(force: true);
  }

  void _load({bool force = false}) {
    final svc = mounted && ClubRidesService.enabled ? _svcOf(context) : null;
    svc?.loadExplore(lat: widget.lat, lng: widget.lng, city: widget.city, force: force);
  }

  @override
  Widget build(BuildContext context) {
    if (!_usable(context)) return const SizedBox.shrink();
    final svc = _svcOf(context)!;
    return ListenableBuilder(
      listenable: svc,
      builder: (context, _) {
        final now = DateTime.now();
        final rides = svc.exploreRides.where((r) => !r.cancelled && r.startAt.isAfter(now)).toList();
        if (rides.isEmpty) return const SizedBox.shrink();
        return Column(
          key: const Key('cr_explore'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            widget.header ?? DsSectionHeader(widget.title.toUpperCase()),
            // v3.62 wiring: large text (above x1.15) does not fit a 280 dp card in a fixed-height row: the first three
            // rides stack full width instead.
            if (MediaQuery.textScalerOf(context).scale(1) > 1.15)
              for (final r in rides.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ClubRideCard(
                    key: ValueKey('cr_explore_${r.rideId}'),
                    ride: r,
                    bold: widget.bold,
                    onTap: () => ClubRidePage.open(context, r.crewId, r.rideId),
                  ),
                )
            else
              SizedBox(
                height: 300,
                child: ListView.separated(
                  key: const Key('cr_explore_strip'),
                  scrollDirection: Axis.horizontal,
                  itemCount: rides.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) => SizedBox(
                    width: 280,
                    child: ClubRideCard(ride: rides[i], bold: widget.bold, onTap: () => ClubRidePage.open(context, rides[i].crewId, rides[i].rideId)),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Home "Pack stories": rings for my club rides in the next 14 days, and the tap.
class ClubRideStories {
  ClubRideStories._();

  /// The rings (kind StoryKind.clubRide, id `clubride:<rideId>`, targetId `crewId/rideId`). Empty while off.
  static List<HomeStory> of(BuildContext context, {DateTime? now, int max = 3}) {
    final svc = ClubRidesService.enabled ? _svcOf(context) : null;
    if (svc == null) return const [];
    return ClubRideWords.stories(
      svc.myUpcoming(now: now),
      now: now ?? DateTime.now(),
      max: max,
    );
  }

  /// Opens the ride of a club ride story; false when [story] is not one (the caller handles it).
  static bool open(BuildContext context, HomeStory story) {
    if (!story.id.startsWith('clubride:')) return false;
    final t = ClubRideWords.target(story.targetId);
    if (t == null) return false;
    ClubRidePage.open(context, t.$1, t.$2);
    return true;
  }

  /// Opens a ride from a push (`CLUB_RIDE_*` with crewId and rideId in the data).
  static bool openFromPush(BuildContext context, Map<String, dynamic> data) {
    final crew = '${data['crewId'] ?? ''}';
    final ride = '${data['rideId'] ?? ''}';
    if (crew.isEmpty || !RegExp(r'^crd_[a-f0-9]{16}$').hasMatch(ride)) return false;
    ClubRidePage.open(context, crew, ride);
    return true;
  }
}

/// Kept so a list of cards can be shown without the service (tests, previews).
class ClubRideCardList extends StatelessWidget {
  const ClubRideCardList({super.key, required this.rides, required this.onOpen});
  final List<ClubRideCardData> rides;
  final void Function(ClubRideCardData) onOpen;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final r in rides)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: ClubRideCard(ride: r, onTap: () => onOpen(r)),
        ),
    ],
  );
}
