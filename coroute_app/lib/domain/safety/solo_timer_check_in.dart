/// v3.64 C18: check-in timer for a solo ride WITHOUT a destination (pure).
///
/// A solo ride with a destination already has the ETA check-in ([EtaCheckIn]). Without one there is no arrival
/// to check, so the rider may choose a timer once per ride: "Check in every 60 min? If you miss it, your contact
/// gets your last location" (30 / 60 / 90 min, or No thanks). Steps for each period:
///   armed -> [remindBefore] before the time: a gentle reminder (spoken at duck priority) -> at the time: "Are you
///   OK?" prompt -> [grace] later with no answer: a loud last prompt -> [grace] after that: MISSED, the emergency
///   contacts get one text with the last good position (its own incident, never an SOS, never closes one).
/// "I'm OK" at any step starts a new period. A fresh fix at riding speed at the time counts as a check-in (a rider
/// riding along is alive; texting the contact then would be a false alarm, as in the ETA check-in review).
/// Nothing is asked, spoken or sent while an SOS / crash alarm is open: the steps wait and continue after it.
/// Group rides are never offered (the group watches over the rider: silent-rider watch).
enum SoloTimerAction { remind, ask, lastCall, missed }

enum SoloTimerPhase { off, armed, reminded, asking, lastCall, missed }

class SoloTimerCheckIn {
  SoloTimerCheckIn({this.remindBefore = const Duration(minutes: 5), this.grace = const Duration(minutes: 5)});

  final Duration remindBefore;
  final Duration grace;

  static const List<int> choices = [30, 60, 90];

  SoloTimerPhase _phase = SoloTimerPhase.off;
  int _periodMs = 0;
  int _dueAt = 0;
  int _askedAt = 0;
  int _missedCount = 0;
  final Set<String> _offeredFor = <String>{};

  SoloTimerPhase get phase => _phase;
  bool get active => _phase != SoloTimerPhase.off;
  int get dueAtMs => _dueAt;
  int get periodMinutes => _periodMs ~/ 60000;

  /// How many check-ins were missed in this ride (each missed one is its own text incident).
  int get missedCount => _missedCount;

  /// Only a solo ride with no destination, with an emergency contact, not in a group.
  static bool eligible({required bool solo, required bool hasDestination, required bool hasContact}) =>
      solo && !hasDestination && hasContact;

  /// True once per ride: show the offer now.
  bool shouldOffer(String rideKey) {
    if (rideKey.isEmpty || active || _offeredFor.contains(rideKey)) return false;
    _offeredFor.add(rideKey);
    return true;
  }

  static int cleanMinutes(int m) => choices.contains(m) ? m : 60;

  void arm({required int nowMs, required int minutes}) {
    _periodMs = cleanMinutes(minutes) * 60000;
    _dueAt = nowMs + _periodMs;
    _askedAt = 0;
    _phase = SoloTimerPhase.armed;
  }

  /// The rider is fine (I'm OK, or riding along at the time). Returns true when a missed text had gone out
  /// (then the contacts get "fine now").
  bool imOk(int nowMs) {
    if (!active) return false;
    final wasMissed = _phase == SoloTimerPhase.missed;
    _dueAt = nowMs + _periodMs;
    _askedAt = 0;
    _phase = SoloTimerPhase.armed;
    return wasMissed;
  }

  void stop() {
    _phase = SoloTimerPhase.off;
    _dueAt = 0;
    _askedAt = 0;
  }

  /// End of the ride: everything is forgotten (a new ride is offered again).
  void reset() {
    stop();
    _missedCount = 0;
    _offeredFor.clear();
  }

  /// Every ~30 s. [ridingNow]: a fresh fix (<= 30 s) at riding speed. [emergency]: an SOS / crash alarm is open.
  SoloTimerAction? tick({required int nowMs, required bool ridingNow, required bool emergency}) {
    if (!active || _phase == SoloTimerPhase.missed) return null;
    if (emergency) return null; // waits; never asks or texts during an SOS
    if (nowMs >= _dueAt && ridingNow && (_phase == SoloTimerPhase.armed || _phase == SoloTimerPhase.reminded ||
        _phase == SoloTimerPhase.asking || _phase == SoloTimerPhase.lastCall)) {
      imOk(nowMs);
      return null;
    }
    switch (_phase) {
      case SoloTimerPhase.armed:
        if (nowMs >= _dueAt) {
          _phase = SoloTimerPhase.asking;
          _askedAt = nowMs;
          return SoloTimerAction.ask;
        }
        if (nowMs >= _dueAt - remindBefore.inMilliseconds) {
          _phase = SoloTimerPhase.reminded;
          return SoloTimerAction.remind;
        }
        return null;
      case SoloTimerPhase.reminded:
        if (nowMs >= _dueAt) {
          _phase = SoloTimerPhase.asking;
          _askedAt = nowMs;
          return SoloTimerAction.ask;
        }
        return null;
      case SoloTimerPhase.asking:
        if (nowMs - _askedAt >= grace.inMilliseconds) {
          _phase = SoloTimerPhase.lastCall;
          return SoloTimerAction.lastCall;
        }
        return null;
      case SoloTimerPhase.lastCall:
        if (nowMs - _askedAt >= 2 * grace.inMilliseconds) {
          _phase = SoloTimerPhase.missed;
          _missedCount++;
          return SoloTimerAction.missed;
        }
        return null;
      case SoloTimerPhase.off:
      case SoloTimerPhase.missed:
        return null;
    }
  }
}
