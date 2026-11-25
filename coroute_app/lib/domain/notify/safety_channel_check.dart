/// v3.57.4 safety audit (S1): Android lets a rider silence ONE notification channel while the app's
/// notifications stay allowed. A rider who once muted "SOS alerts" (or lowered it to silent) would never
/// hear a group SOS again and nothing told them. The pre-ride phone check now reads the channels.
///
/// Pure: [importanceOf] maps channel id -> Android importance (0 none/blocked, 1 min, 2 low, 3 default,
/// 4 high, 5 max). A channel that does not exist yet (never used) is fine: it is created with the right
/// settings when first needed.
enum SafetyChannelState { ok, silenced, blocked }

class SafetyChannelCheck {
  const SafetyChannelCheck(this.state, this.channels);

  final SafetyChannelState state;

  /// The display names of the affected channels, worst first.
  final List<String> channels;

  bool get ok => state == SafetyChannelState.ok;

  String get detail => switch (state) {
        SafetyChannelState.ok => 'SOS and crash alerts can ring.',
        SafetyChannelState.blocked => '${_list()} ${channels.length == 1 ? 'is' : 'are'} turned off in Android settings. You will not get these alerts.',
        SafetyChannelState.silenced => '${_list()} ${channels.length == 1 ? 'is' : 'are'} set to silent in Android settings. Set ${channels.length == 1 ? 'it' : 'them'} to make sound.',
      };

  String _list() => channels.join(', ');

  /// The channels a rider must be able to hear (id -> name shown in Android settings).
  static const Map<String, String> safetyChannels = <String, String>{
    'coroute_sos_v2': 'SOS alerts',
    'coroute_alerts': 'Group alerts',
  };

  static SafetyChannelCheck of(Map<String, int> importanceOf, {Map<String, String> channels = safetyChannels}) {
    final blocked = <String>[];
    final silenced = <String>[];
    for (final e in channels.entries) {
      final imp = importanceOf[e.key];
      if (imp == null) continue; // not created yet
      if (imp <= 0) {
        blocked.add(e.value);
      } else if (imp < 3) {
        silenced.add(e.value); // min / low: no sound, no heads-up
      }
    }
    if (blocked.isNotEmpty) return SafetyChannelCheck(SafetyChannelState.blocked, [...blocked, ...silenced]);
    if (silenced.isNotEmpty) return SafetyChannelCheck(SafetyChannelState.silenced, silenced);
    return const SafetyChannelCheck(SafetyChannelState.ok, <String>[]);
  }
}
