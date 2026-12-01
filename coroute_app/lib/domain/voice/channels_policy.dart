// Phase 1 Talk, build 3: Friends Channel + Opt-in Nearby Riders Channel policy & state.
//
// Pure Dart: zero Flutter/platform dependencies so every arbitration, gate, colour,
// duration limit, quick-card and stopped-tap rule is unit tested in `test/voice_channels_test.dart`.
library;

/// Active talk channel selected by the rider on the single intercom control.
enum TalkChannel {
  ride,
  friends,
  nearby,
}

/// Quick safety/help cards allowed on the Nearby channel (no free text or photos).
enum NearbyQuickCard {
  needHelp('need_help', 'Need help?'),
  fuelNearby('fuel_nearby', 'Fuel nearby?'),
  roadAheadOk('road_ahead_ok', 'Road ahead OK?'),
  thanks('thanks', 'Thanks');

  const NearbyQuickCard(this.id, this.label);
  final String id;
  final String label;

  static NearbyQuickCard? byId(String? id) {
    if (id == null) return null;
    for (final c in values) {
      if (c.id == id) return c;
    }
    return null;
  }
}

class NearbySpeakerMeta {
  const NearbySpeakerMeta({
    required this.userId,
    required this.firstName,
    required this.distanceLabel,
    this.bikeType,
  });

  final String userId;
  final String firstName;
  final String distanceLabel;
  final String? bikeType;

  String? get safeBikeType => ChannelsPolicy.normalizePublicBikeType(bikeType);

  String get displayLine {
    final first = firstName.trim().isEmpty ? 'Rider' : firstName.trim().split(RegExp(r'\s+')).first;
    final bike = safeBikeType;
    if (bike != null) return '$first · $bike · $distanceLabel';
    return '$first · $distanceLabel';
  }
}

class ChannelsPolicy {
  ChannelsPolicy._();

  static const int friendsMaxDurationMs = 30000;
  static const int nearbyMaxDurationMs = 20000;
  static const double stoppedSpeedKmh = 5.0;

  /// Fixed public bike-type allowlist shown on Nearby and Friends lines (never free text).
  static const List<String> publicBikeTypes = [
    'scooter',
    'commuter',
    'sport',
    'cruiser',
    'adventure',
    'tourer',
    'EV',
  ];

  static const Map<String, String> _publicBikeByKey = {
    'scooter': 'scooter',
    'commuter': 'commuter',
    'sport': 'sport',
    'cruiser': 'cruiser',
    'adventure': 'adventure',
    'tourer': 'tourer',
    'ev': 'EV',
  };

  /// Returns the canonical public bike type or `null` if missing / not in [publicBikeTypes].
  static String? normalizePublicBikeType(String? raw) {
    final key = raw?.trim().toLowerCase() ?? '';
    if (key.isEmpty) return null;
    return _publicBikeByKey[key];
  }

  /// Short 1-word label on the talk button / channel pill.
  static String pillLabel(TalkChannel ch) => switch (ch) {
        TalkChannel.ride => 'Ride',
        TalkChannel.friends => 'Friends',
        TalkChannel.nearby => 'Nearby',
      };

  /// Receiver line for Friends channel (never includes location, ride info, or free-text bike).
  static String friendReceiverLine(String? speakerName, {String? bikeType}) {
    final first = (speakerName ?? '').trim().split(RegExp(r'\s+')).first;
    final who = first.isEmpty ? 'Rider' : first;
    final safeBike = normalizePublicBikeType(bikeType);
    if (safeBike != null) return '$who · $safeBike (friend)';
    return '$who (friend)';
  }

  /// Max allowed TX duration per talk (Data only for Friends/Nearby).
  static int maxTxMsForChannel(TalkChannel ch, {required int rideMaxMs}) => switch (ch) {
        TalkChannel.ride => rideMaxMs,
        TalkChannel.friends => friendsMaxDurationMs,
        TalkChannel.nearby => nearbyMaxDurationMs,
      };

  /// Only Ride channel supports hands-free VOX; Friends & Nearby are strictly PTT.
  static bool supportsVox(TalkChannel ch) => ch == TalkChannel.ride;

  /// Only Ride channel may use Close or Mesh paths; Friends & Nearby are strictly Data.
  static bool dataPathOnly(TalkChannel ch) => ch != TalkChannel.ride;

  /// Changing channel by tap is allowed ONLY when stopped; voice commands work anytime.
  static bool canChangeByTap({required double speedKmh}) => speedKmh <= stoppedSpeedKmh;

  /// Stopped-only rule for Nearby Block & Report sheet.
  static bool canOpenBlockReportSheet({required double speedKmh}) => speedKmh <= stoppedSpeedKmh;

  /// Available channel pills based on admin switches and rider opt-ins.
  ///
  /// When both `friendsChannel` and `nearbyChannel` are OFF, returns only `[TalkChannel.ride]`,
  /// keeping the UI hidden cleanly (same as today).
  static List<TalkChannel> visibleChannels({
    required bool inGroupRide,
    required bool friendsFlagOn,
    required bool friendsOptIn,
    required bool nearbyFlagOn,
    required bool nearbyOptIn,
  }) {
    final out = <TalkChannel>[];
    if (inGroupRide) out.add(TalkChannel.ride);
    if (friendsFlagOn && friendsOptIn) out.add(TalkChannel.friends);
    if (nearbyFlagOn && nearbyOptIn) out.add(TalkChannel.nearby);
    return out;
  }

  /// Playback priority inside a group ride:
  /// Emergency/SOS > TurnPrompt/Safety > Lead > Ride > Friends > Nearby.
  ///
  /// In a group ride, `Ride` always wins over `Friends` / `Nearby`, and `Friends` / `Nearby`
  /// must never play over active Ride chatter, Lead talk, turn prompts or safety alerts.
  static int priorityOf({
    required bool isEmergency,
    required bool isLead,
    required TalkChannel channel,
  }) {
    if (isEmergency) return 100;
    if (isLead && channel == TalkChannel.ride) return 80;
    return switch (channel) {
      TalkChannel.ride => 60,
      TalkChannel.friends => 40,
      TalkChannel.nearby => 20,
    };
  }

  /// Whether an incoming [incoming] stream should play right now given current state.
  static bool shouldAcceptIncoming({
    required TalkChannel incomingChannel,
    required bool incomingEmergency,
    required bool incomingLead,
    required bool rideGroupActive,
    required bool activeAudioPlaying,
    required TalkChannel activeChannel,
    required bool activeEmergency,
    required bool activeLead,
    required bool safetyOrTurnSpeaking,
  }) {
    if (incomingEmergency) return true;
    // Never interrupt safety speech / turn prompts with Friends or Nearby!
    if (safetyOrTurnSpeaking && incomingChannel != TalkChannel.ride) return false;
    if (activeAudioPlaying) {
      final inPrio = priorityOf(isEmergency: incomingEmergency, isLead: incomingLead, channel: incomingChannel);
      final curPrio = priorityOf(isEmergency: activeEmergency, isLead: activeLead, channel: activeChannel);
      return inPrio > curPrio;
    }
    return true;
  }
}
