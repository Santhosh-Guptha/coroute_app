/// v3.64 "Older plan": a ride room still PLANNING, made by build 10036 (or an older gateway) before plans became
/// their own thing (pure; ConvoyService and My trips use it).
///
/// Decision: the room is left exactly as it is (no data is converted, so riders on older builds keep the behaviour
/// they had, and nothing can be lost in a migration). On this build it is simply not a live ride until it starts:
/// no cockpit, no tracking, no crash detection. My trips shows it as "Older plan" with Start / Cancel for its host
/// and Open ride / Leave for a rider who joined it. Starting it makes it the live ride as before.
class LegacyPlanRules {
  LegacyPlanRules._();

  static const String label = 'Older plan';

  /// A restored ride room stays out of the cockpit while it is PLANNING, unless this phone already had it open.
  static bool keepOutOfCockpit(String? tripStatus, {bool alreadyActive = false}) => tripStatus == 'PLANNING' && !alreadyActive;

  /// The two buttons of the card: host -> Start ride / Cancel plan; rider -> Open ride / Leave.
  static (String primary, String secondary) actions({required bool mine}) =>
      mine ? ('Start ride', 'Cancel plan') : ('Open ride', 'Leave');

  /// The line under the name.
  static String subtitle({required bool mine, int scheduledAtMs = 0, DateTime? now}) {
    final when = scheduledAtMs > 0 ? _when(DateTime.fromMillisecondsSinceEpoch(scheduledAtMs), now ?? DateTime.now()) : '';
    final who = mine ? 'Planned with the earlier app version' : 'You joined this plan';
    return when.isEmpty ? who : '$when · $who';
  }

  static String _when(DateTime at, DateTime now) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final m = at.minute.toString().padLeft(2, '0');
    return '${days[at.weekday - 1]} ${at.day} ${months[at.month - 1]} · $h:$m ${at.hour < 12 ? 'AM' : 'PM'}';
  }
}
