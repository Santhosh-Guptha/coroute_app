import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/services/crews_service.dart';
import '../clubs_v362/club_widgets_v362.dart' show clubsV362OnNow;
import '../clubs_v362/com_hub_screen.dart';
import '../rider/rider_home_screen.dart' show HomeTab, RiderHomeScreen;
import 'people_screen.dart';

/// 3.55 Crews now live in the People hub (people_screen.dart, segment Crews; crew invitations are
/// under Requests). Kept so existing entry points (crew pushes) keep working.
class CrewsScreen extends StatelessWidget {
  const CrewsScreen({super.key});

  static PeopleSegment _segmentFor(BuildContext context) =>
      hasInvites(context.read<CrewsService?>()) ? PeopleSegment.requests : PeopleSegment.crews;

  /// True when there is a crew invite to show (the hub's Invites section is asked for only then).
  static bool hasInvites(CrewsService? crews) => crews?.invites.isNotEmpty ?? false;

  /// v3.62 QA: with the clubs redesign on and the tab shell up, the People tab (Community hub) at its Invites;
  /// otherwise the 3.55 People hub as before.
  static Future<void> open(BuildContext context) async {
    if (clubsV362OnNow(context) && RiderHomeScreen.hasShell(context)) {
      // v3.62 review: only with an invite waiting (else the hub opens as the rider arranged it).
      if (hasInvites(context.read<CrewsService?>())) ComHubScreen.invitesRequested.value = true;
      RiderHomeScreen.selectTab(context, HomeTab.people);
      return;
    }
    await PeopleScreen.open(context, segment: _segmentFor(context));
  }

  @override
  Widget build(BuildContext context) => PeopleScreen(initial: _segmentFor(context));
}
