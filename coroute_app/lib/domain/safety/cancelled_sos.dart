import 'dart:convert';

/// v3.57.4 safety audit (S1): an SOS the rider cancelled BEFORE the server confirmed it.
///
/// The defect it closes: the SOS frame (or its HTTP copy) can already be on its way, or stored by the
/// server, while the phone still shows it as "waiting" (dead socket, slow link). "I am safe" then dropped
/// the waiting SOS on the phone and had no alert id to close, so the server's alert stayed open: the group
/// kept its alarm and kept riding back for a rider who had said they were fine.
///
/// The phone now remembers the clientId (and the reason) of such a cancel. When the server later shows an
/// open alert of mine with that clientId (ALERT echo or the SNAPSHOT after a reconnect), it is closed at
/// once with the same reason. Pure data: at most [maxEntries], each kept [ttlMs] (an alert older than
/// that is expired by the server anyway). Persisted by the caller ([encode] / [decode]).
class CancelledSosMemory {
  CancelledSosMemory({this.maxEntries = 8, this.ttlMs = 24 * 3600 * 1000});

  final int maxEntries;
  final int ttlMs;
  final Map<String, _Cancelled> _byClientId = <String, _Cancelled>{};

  bool get isEmpty => _byClientId.isEmpty;
  int get length => _byClientId.length;

  /// Remembers a cancel. [reasonWire]: RESOLVED / FALSE_ALARM / CANCELLED. An empty clientId is ignored.
  void remember(String clientId, String reasonWire, int nowMs) {
    if (clientId.isEmpty) return;
    _prune(nowMs);
    _byClientId.remove(clientId);
    _byClientId[clientId] = _Cancelled(reasonWire.isEmpty ? 'FALSE_ALARM' : reasonWire, nowMs);
    while (_byClientId.length > maxEntries) {
      _byClientId.remove(_byClientId.keys.first);
    }
  }

  /// The reason this clientId was cancelled with, or null (never cancelled, or too long ago).
  String? reasonFor(String? clientId, int nowMs) {
    if (clientId == null || clientId.isEmpty) return null;
    final c = _byClientId[clientId];
    if (c == null) return null;
    if (nowMs - c.at > ttlMs || nowMs < c.at - 60000) {
      _byClientId.remove(clientId);
      return null;
    }
    return c.reason;
  }

  /// The server closed it (or the phone sent its close and got the confirmation).
  bool forget(String? clientId) => clientId != null && _byClientId.remove(clientId) != null;

  void clear() => _byClientId.clear();

  void _prune(int nowMs) => _byClientId.removeWhere((_, c) => nowMs - c.at > ttlMs);

  String encode() => jsonEncode({
        for (final e in _byClientId.entries) e.key: {'r': e.value.reason, 'at': e.value.at},
      });

  /// Restores a stored memory; anything malformed is skipped (never throws).
  void decode(String? raw, int nowMs) {
    _byClientId.clear();
    if (raw == null || raw.isEmpty) return;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return;
      for (final e in j.entries) {
        final v = e.value;
        if (e.key is! String || v is! Map) continue;
        final at = v['at'];
        final r = v['r'];
        if (at is! int || r is! String) continue;
        if (nowMs - at > ttlMs) continue;
        _byClientId[e.key as String] = _Cancelled(r, at);
      }
      while (_byClientId.length > maxEntries) {
        _byClientId.remove(_byClientId.keys.first);
      }
    } catch (_) {
      _byClientId.clear();
    }
  }
}

class _Cancelled {
  const _Cancelled(this.reason, this.at);
  final String reason;
  final int at;
}
