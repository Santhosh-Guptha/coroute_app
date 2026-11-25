/// v3.64 field fix ("on 4G the app is not working properly"): on 21 Nov the gateway's proxy answered
/// "no upstreams available" (502) in short bursts and the phones showed failures at once. A read (GET) is safe
/// to repeat, so it is tried once more after a short, jittered pause when the failure looks temporary.
/// Writes (POST / PUT / PATCH / DELETE) are never repeated blindly: the first one may have reached the server.
class HttpRetryPolicy {
  const HttpRetryPolicy._();

  /// The most repeats of one read.
  static const int maxRetries = 1;

  /// The pause before repeating attempt [attempt] (0 = the first try failed), or null for "do not repeat".
  /// [status]: the HTTP status when an answer came; [timeout]: no answer in time; [network]: the connection
  /// failed (socket / TLS / DNS). [retryAfterS]: the server's Retry-After seconds, if any. [jitter01]: 0..1.
  static Duration? delayFor({
    required String method,
    required int attempt,
    int? status,
    bool timeout = false,
    bool network = false,
    int? retryAfterS,
    double jitter01 = 0.5,
  }) {
    if (method.toUpperCase() != 'GET') return null;
    if (attempt >= maxRetries) return null;
    final temporary = timeout || network || status == 502 || status == 503 || status == 504 || status == 429;
    if (!temporary) return null;
    if (status == 429 && retryAfterS != null) {
      // Only short waits are worth it in front of a rider; a long Retry-After is reported instead.
      if (retryAfterS > 3) return null;
      return Duration(milliseconds: retryAfterS * 1000 + (jitter01.clamp(0.0, 1.0) * 300).round());
    }
    // 600 ms .. 1500 ms: long enough for a proxy health flap or a 4G handover, short enough not to feel stuck.
    return Duration(milliseconds: 600 + (jitter01.clamp(0.0, 1.0) * 900).round());
  }
}
