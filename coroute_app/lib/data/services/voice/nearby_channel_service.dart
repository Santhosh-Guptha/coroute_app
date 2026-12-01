import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../../domain/voice/channels_policy.dart';
import '../feature_flags_service.dart';
import '../friends_service.dart';
import '../realtime_service.dart';

class NearbyQuickCardEvent {
  const NearbyQuickCardEvent({
    required this.card,
    required this.fromUserId,
    required this.firstName,
    required this.distanceLabel,
    required this.receivedAtMs,
    this.bikeType,
  });

  final NearbyQuickCard card;
  final String fromUserId;
  final String firstName;
  final String distanceLabel;
  final int receivedAtMs;
  final String? bikeType;

  NearbySpeakerMeta get speakerMeta => NearbySpeakerMeta(
        userId: fromUserId,
        firstName: firstName,
        distanceLabel: distanceLabel,
        bikeType: bikeType,
      );

  String get displayLine => '${speakerMeta.displayLine} · ${card.label}';
}

/// Manages Phase 1 Talk build 3 Friends & Opt-in Nearby Riders channels state.
class NearbyChannelService extends ChangeNotifier {
  NearbyChannelService({
    required RealtimeService realtime,
    FriendsService? friendsService,
    this.featureOn,
    int Function()? clock,
  })  : _rt = realtime,
        _friends = friendsService,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _eventSub = _rt.events.listen(_onEvent);
    _rt.addListener(_onRtChanged);
    _friends?.addListener(_onProfileChanged);
    _onProfileChanged();
  }

  final RealtimeService _rt;
  final FriendsService? _friends;
  final bool Function(String id)? featureOn;
  final int Function() _clock;

  StreamSubscription<Map<String, dynamic>>? _eventSub;
  bool _disposed = false;

  bool _friendsOptIn = false;
  bool _nearbyOptIn = false;
  bool _adultConfirmed = false;
  bool _nearbyDisabled = false;
  int _rateLimitUntilMs = 0;
  int _lastPosSentMs = 0;
  NearbyQuickCardEvent? _latestQuickCard;
  NearbySpeakerMeta? _lastNearbySpeaker;
  String? _lastNotice;

  bool get isFriendsFlagOn => featureOn?.call('friendsChannel') ?? FeatureFlagsService.on('friendsChannel');
  bool get isNearbyFlagOn => featureOn?.call('nearbyChannel') ?? FeatureFlagsService.on('nearbyChannel');
  bool get friendsOptIn => _friendsOptIn;
  bool get nearbyOptIn => _nearbyOptIn;
  bool get adultConfirmed => _adultConfirmed;
  bool get nearbyDisabled => _nearbyDisabled;
  NearbyQuickCardEvent? get latestQuickCard => _latestQuickCard;
  NearbySpeakerMeta? get lastNearbySpeaker => _lastNearbySpeaker;
  String? get lastNotice => _lastNotice;
  bool get isRateLimited => _clock() < _rateLimitUntilMs;
  int get rateLimitSecondsLeft {
    final rem = _rateLimitUntilMs - _clock();
    return rem <= 0 ? 0 : (rem / 1000).ceil();
  }

  bool get canUseFriends => isFriendsFlagOn && _friendsOptIn;
  bool get canUseNearby => isNearbyFlagOn && _nearbyOptIn && !_nearbyDisabled;

  void _onProfileChanged() {
    final p = _friends?.profile;
    if (p == null) return;
    var changed = false;
    if (_friendsOptIn != p.friendsChannelOn) {
      _friendsOptIn = p.friendsChannelOn;
      changed = true;
    }
    if (_adultConfirmed != p.adultConfirmed) {
      _adultConfirmed = p.adultConfirmed;
      changed = true;
    }
    if (_nearbyDisabled != p.nearbyDisabled) {
      _nearbyDisabled = p.nearbyDisabled;
      if (_nearbyDisabled) _nearbyOptIn = false;
      changed = true;
    }
    if (changed && !_disposed) notifyListeners();
  }

  void _onRtChanged() {
    if (!_rt.isConnected && _nearbyOptIn) {
      _nearbyOptIn = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _onEvent(Map<String, dynamic> e) {
    final type = e['type']?.toString();
    switch (type) {
      case 'FRIENDS_VOICE_PREFS_ACK':
        _friendsOptIn = e['enabled'] == true;
        _notify();
        break;
      case 'NEARBY_ADULT_CONFIRM_ACK':
        _adultConfirmed = e['adultConfirmed'] == true;
        _notify();
        break;
      case 'NEARBY_CHANNEL_ACK':
        _nearbyOptIn = e['enabled'] == true;
        if (!_nearbyOptIn) _latestQuickCard = null;
        _notify();
        break;
      case 'NEARBY_DISABLED':
        _nearbyDisabled = true;
        _nearbyOptIn = false;
        _lastNotice = 'Nearby channel paused for review.';
        _notify();
        break;
      case 'NEARBY_RESTORED':
        _nearbyDisabled = false;
        _notify();
        break;
      case 'NEARBY_QUICK_CARD':
        final card = NearbyQuickCard.byId(e['cardId']?.toString());
        if (card == null) return;
        final meta = NearbySpeakerMeta(
          userId: e['from']?.toString() ?? '',
          firstName: e['firstName']?.toString() ?? 'Rider',
          distanceLabel: e['distanceLabel']?.toString() ?? 'nearby',
          bikeType: ChannelsPolicy.normalizePublicBikeType(e['bikeType']?.toString()),
        );
        _lastNearbySpeaker = meta;
        _latestQuickCard = NearbyQuickCardEvent(
          card: card,
          fromUserId: meta.userId,
          firstName: meta.firstName,
          distanceLabel: meta.distanceLabel,
          bikeType: meta.bikeType,
          receivedAtMs: _clock(),
        );
        _notify();
        break;
      case 'SNAPSHOT':
        final convoy = e['convoy'];
        if (convoy is Map && convoy['tripStatus'] == 'ENDED') {
          disableNearbyForRideEnd();
        }
        break;
      case 'ALERT':
        disableNearbyForSafety();
        break;
      case 'TRIP_STATUS':
        if (e['tripStatus'] == 'ENDED') disableNearbyForRideEnd();
        break;
      case 'ERROR':
        final reason = e['reason']?.toString() ?? '';
        if (reason == 'RATE_LIMIT') {
          _rateLimitUntilMs = _clock() + 30000;
          _lastNotice = e['message']?.toString();
          _notify();
        } else if (reason == 'EMERGENCY_ACTIVE' || reason == 'NEARBY_DISABLED') {
          _nearbyOptIn = false;
          if (reason == 'NEARBY_DISABLED') _nearbyDisabled = true;
          _lastNotice = e['message']?.toString();
          _notify();
        }
        break;
    }
  }

  /// Sync latest incoming Nearby audio speaker for stopped-only Block / Report sheet.
  void noteIncomingNearbySpeaker(NearbySpeakerMeta meta) {
    _lastNearbySpeaker = meta;
    _notify();
  }

  /// Admin toggled feature switch off while active: drop local Nearby & switch cleanly.
  void featureSwitchesChanged() {
    var changed = false;
    if (!isNearbyFlagOn && _nearbyOptIn) {
      _nearbyOptIn = false;
      _latestQuickCard = null;
      changed = true;
    }
    if (changed) _notify();
  }

  void disableNearbyForRideEnd() {
    if (!_nearbyOptIn) return;
    _nearbyOptIn = false;
    _latestQuickCard = null;
    if (_rt.isConnected) {
      _rt.send({'type': 'NEARBY_CHANNEL_SET', 'enabled': false});
    }
    _notify();
  }

  void disableNearbyForSafety() {
    if (!_nearbyOptIn) return;
    _nearbyOptIn = false;
    _latestQuickCard = null;
    if (_rt.isConnected) {
      _rt.send({'type': 'NEARBY_CHANNEL_SET', 'enabled': false});
    }
    _notify();
  }

  Future<String?> confirmAdult18Plus() async {
    if (!isNearbyFlagOn) return 'Nearby channel is turned off.';
    final err = await _friends?.confirmNearbyAdult18Plus();
    if (err != null) return err;
    _adultConfirmed = true;
    if (_rt.isConnected) {
      _rt.send({'type': 'NEARBY_ADULT_CONFIRM', 'confirmed': true});
    }
    _notify();
    return null;
  }

  Future<String?> setFriendsEnabled(bool enabled) async {
    if (enabled && !isFriendsFlagOn) return 'Friends channel is turned off.';
    final err = await _friends?.setFriendsChannelOn(enabled);
    if (err != null) return err;
    _friendsOptIn = enabled;
    if (_rt.isConnected) {
      _rt.send({'type': 'FRIENDS_VOICE_PREFS', 'enabled': enabled});
    }
    _notify();
    return null;
  }

  String? setNearbyEnabled(
    bool enabled, {
    double? lat,
    double? lng,
    String? bikeType,
  }) {
    if (!enabled) {
      _nearbyOptIn = false;
      _latestQuickCard = null;
      if (_rt.isConnected) {
        _rt.send({'type': 'NEARBY_CHANNEL_SET', 'enabled': false});
      }
      _notify();
      return null;
    }
    if (!isNearbyFlagOn) return 'Nearby channel is turned off.';
    if (_nearbyDisabled) return 'Nearby channel is paused for review.';
    if (!_adultConfirmed) return 'Confirm 18+ first.';
    _nearbyOptIn = true;
    final safeBike = ChannelsPolicy.normalizePublicBikeType(bikeType);
    if (_rt.isConnected) {
      _rt.send({
        'type': 'NEARBY_CHANNEL_SET',
        'enabled': true,
        'lat': ?lat,
        'lng': ?lng,
        'bikeType': ?safeBike,
      });
    }
    _notify();
    return null;
  }

  void sendPositionIfOptedIn({
    required double lat,
    required double lng,
    double speedKmh = 0,
    String? bikeType,
  }) {
    if (!_nearbyOptIn || !isNearbyFlagOn || !_rt.isConnected) return;
    final now = _clock();
    if (now - _lastPosSentMs < 3000) return;
    _lastPosSentMs = now;
    final safeBike = ChannelsPolicy.normalizePublicBikeType(bikeType);
    _rt.send({
      'type': 'NEARBY_POSITION',
      'lat': lat,
      'lng': lng,
      'speedKmh': speedKmh,
      'bikeType': ?safeBike,
    });
  }

  String? sendQuickCard(NearbyQuickCard card) {
    if (!isNearbyFlagOn || !_nearbyOptIn) return 'Turn Nearby on first.';
    if (!_rt.isConnected) return 'Offline: Nearby needs signal.';
    if (isRateLimited) return 'Wait $rateLimitSecondsLeft s before sending another Nearby message.';
    _rateLimitUntilMs = _clock() + 30000;
    final ok = _rt.send({'type': 'NEARBY_QUICK_CARD', 'cardId': card.id});
    if (!ok) return 'Could not send quick card.';
    _notify();
    return null;
  }

  Future<String?> reportRider({
    required String targetUserId,
    String reason = 'nearby_voice',
    String note = '',
    bool blockAlso = true,
  }) async {
    if (!isNearbyFlagOn) return 'Nearby channel is turned off.';
    if (targetUserId.isEmpty) return 'No speaker to report.';
    if (_rt.isConnected) {
      _rt.send({
        'type': 'NEARBY_REPORT',
        'targetUserId': targetUserId,
        'reason': reason,
        if (note.trim().isNotEmpty) 'note': note.trim(),
        'block': blockAlso,
      });
      if (_lastNearbySpeaker?.userId == targetUserId) {
        _lastNearbySpeaker = null;
        _notify();
      }
      return null;
    }
    return _friends?.reportNearbyRider(
      targetUserId: targetUserId,
      reason: reason,
      note: note,
      blockAlso: blockAlso,
    );
  }

  void clearLatestQuickCard() {
    if (_latestQuickCard == null) return;
    _latestQuickCard = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _eventSub?.cancel();
    _rt.removeListener(_onRtChanged);
    _friends?.removeListener(_onProfileChanged);
    super.dispose();
  }
}
