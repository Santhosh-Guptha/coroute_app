import 'dart:async';
import 'dart:convert';
import 'dart:io' as io show Platform, TlsException;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../local/secure_store.dart';
import 'package:http/http.dart' as http;
import '../../core/config/app_config.dart';
import '../../domain/diag/diag_log.dart'; // 3.55 diagnostics log (no personal data)
import '../../domain/diag/diag_redact.dart';
import '../../domain/membership/plan_gate_messages.dart'; // Play payments policy: neutral plan refusals
import '../../domain/auth/session_policy.dart'; // 3.57 sessions: refresh once, end only on gateway codes
import '../../domain/auth/signout_record.dart'; // v3.64 why this phone was last signed out
import '../../domain/net/http_retry_policy.dart'; // v3.64 one repeat of a read after a short pause
import '../../domain/net/offline_policy.dart'; // v3.57.8 offline sync
import 'offline_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Thrown for any non-2xx gateway response.
class ApiException implements Exception {
  final int statusCode;
  final String message;

  /// Machine-readable cause sent by the gateway (for example SESSION_INVALID, ACCOUNT_GONE, NOT_MEMBER).
  /// Null when the response did not come from the gateway (captive portal, proxy, outage page).
  final String? code;

  /// Why the gateway refused a request it understood (for example COUPON_EXPIRED,
  /// PER_USER_LIMIT_REACHED, TIER_MISMATCH): the `reason` field of its error body.
  final String? reason;

  /// Round 4: the gateway's whole error body (for example `device` and `lockToken` of a 423 RIDE_ACTIVE_ELSEWHERE,
  /// `methods` of a 403 MFA_REQUIRED, `triesLeft` of a wrong code). Null when not from the gateway.
  final Map<String, dynamic>? body;
  const ApiException(this.statusCode, this.message, [this.code, this.reason, this.body]);

  bool get isUnauthorized => statusCode == 401;
  bool get isOffline => statusCode == 0;

  /// The gateway is full for new rides or new riders right now (HTTP 503, or a socket ERROR
  /// on JOIN, with this code). Not the rider's fault and never a removal from a ride.
  static const String serverBusyCode = 'SERVER_BUSY';

  /// What the app says for [serverBusyCode] (with a retry).
  static const String serverBusyMessage = 'Server busy. Try again in a few minutes.';

  bool get isServerBusy => code == serverBusyCode;

  /// v3.62 negative scenarios E-17: what the rider reads when the gateway could not be reached at all (no signal, DNS,
  /// connection refused). Plain words, never an exception class name.
  static const String noInternetMessage = 'No internet connection. Check your connection and try again.';

  /// v3.62 E-17: a TLS handshake that failed (most often a wrong date / time on the phone, or a Wi-Fi login page).
  static const String secureConnectionMessage = 'Secure connection failed. Check the date and time on your phone.';

  /// v3.62 E-17: the plain message for a failure below HTTP (SocketException, ClientException, HandshakeException...).
  /// The type stays in the diagnostics log only.
  static String networkMessage(Object error) {
    final t = '${error.runtimeType} $error';
    // HandshakeException is a TlsException; inside http's ClientException only the text names it.
    if (error is io.TlsException || t.contains('HandshakeException') || t.contains('CERTIFICATE_VERIFY_FAILED') || t.contains('TlsException')) {
      return secureConnectionMessage;
    }
    return noInternetMessage;
  }

  /// Gateway codes that end the session on this phone.
  static const sessionEndingCodes = {'SESSION_INVALID', 'ACCOUNT_GONE', 'ACCOUNT_ON_HOLD', 'ACCOUNT_BLOCKED'};

  /// True only when the gateway itself says the session is over (signed out elsewhere,
  /// account deleted, on hold or blocked). Network trouble, timeouts, server restarts
  /// and Wi-Fi login pages never count.
  bool get endsSession => code != null && sessionEndingCodes.contains(code);

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// Single HTTP client for the CoRoute gateway.
///
/// * Attaches the JWT (kept in the platform keystore via flutter_secure_storage).
/// * 3.57 sessions: asks for a short access token + rotating refresh token at sign-in (`X-CoRoute-Session: 2`);
///   a 401 `TOKEN_EXPIRED` is refreshed once (one refresh at a time) and the call repeated once. Only the
///   gateway's own session codes end the session; a failed refresh because of the network never does.
///   Builds before 10025 keep the long sliding token; a stored one keeps working (the gateway migrates it).
/// * Normalises errors into [ApiException].
/// * Notifies listeners when the session expires so the UI can return to login.
class ApiClient extends ChangeNotifier implements OfflineTransport {
  /// The message for a failed answer: the gateway's own words when it sent some; v3.62 QA: a 429 says to wait (it
  /// was "The server is not reachable right now", which is not what happened).
  static String errorMessageFor(int status, {required bool fromGateway, Object? decoded}) {
    if (fromGateway && decoded is Map && decoded['error'] != null) return decoded['error'].toString();
    if (status == 429) return 'Too many requests. Try again in a moment.';
    if (status >= 500 || !fromGateway) return 'The server is not reachable right now. Try again in a moment.';
    return 'Request failed ($status)';
  }

  /// This app's build number, sent with every request so the server knows
  /// which builds are still in use (set at start-up; 0 = unknown, not sent).
  static int appBuild = 0;

  ApiClient({http.Client? httpClient, FlutterSecureStorage? storage})
      : _http = httpClient ?? http.Client(),
        _storage = storage ?? kSecureStorage;

  static const _tokenKey = 'coroute_jwt';
  static const _refreshKey = 'coroute_refresh';
  final http.Client _http;
  final FlutterSecureStorage _storage;
  String? _token;
  String? _refreshToken;
  bool _loaded = false;

  @override
  String? get token => _token;
  bool get hasToken => _token != null && _token!.isNotEmpty;

  /// True when this phone holds a refresh token (signed in with a 3.57+ build).
  bool get hasRefreshToken => _refreshToken != null && _refreshToken!.isNotEmpty;

  /// The gateway's message when it last ended the session (for example "Your account has
  /// been blocked by the administrator."), so the sign-in screen can say why.
  String? lastSessionEndMessage;

  /// v3.62 (part B #21): the gateway's code when it last ended the session (ACCOUNT_GONE / ACCOUNT_ON_HOLD /
  /// ACCOUNT_BLOCKED / SESSION_INVALID), so the app can tell an account that is gone or held from a plain sign-out.
  String? lastSessionEndCode;

  /// v3.62 (part B #19): the gateway's `reason` with it (RIDE_HANDOVER: the ride moved to another phone).
  String? lastSessionEndReason;

  /// Called whenever the gateway itself answered (any status): the network is back, so the
  /// realtime socket can stop waiting out its backoff (see RealtimeService.retryNow).
  VoidCallback? onServerReached;

  /// v3.64 (4G / Wi-Fi handover): an HTTP call could not reach the network or timed out. The live socket may
  /// be a dead connection that still looks open after the phone changed network; RealtimeService.probeLinkNow
  /// checks it with a PING and reconnects at once when no answer comes (instead of after 50 s).
  VoidCallback? onNetworkTrouble;

  static const _sessionHeader = 'x-coroute-token';

  /// Loads the persisted token. Safe to call repeatedly.
  ///
  /// The Android keystore can be briefly unavailable (right after boot, while
  /// the phone is busy): retry instead of treating a failed read as "signed out".
  Future<void> init() async {
    if (_loaded) return;
    // v3.62: up to ~10 s (the keystore can be busy for seconds right after boot); nothing is wiped on a failure.
    storageReadFailed = true;
    for (var attempt = 0; attempt < 8; attempt++) {
      try {
        _token = await _storage.read(key: _tokenKey);
        _refreshToken = await _storage.read(key: _refreshKey);
        storageReadFailed = false;
        break;
      } catch (e) {
        debugPrint('Secure storage read note (attempt ${attempt + 1}): $e');
        await Future.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    _loaded = true;
    // A saved session counts as "signed in" for the services listening here (friends, crews,
    // feature switches, push token...). Without this, services created before the token was read
    // never loaded anything at a cold start (3.55: incoming friend requests stayed invisible).
    if (hasToken) notifyListeners();
  }

  /// v3.63: true when every keystore read at start-up failed (not "nothing saved"): the session may still be there.
  bool storageReadFailed = false;

  // ---- v3.64 sign-out record (sent with the next sign-in; see SignOutRecord) ----
  static const _signOutKey = 'coroute_last_signout_v364';

  /// True while a ride / SOS / crash runs (set by main.dart from SessionGuard; recorded with a server sign-out).
  static bool Function() ridingNow = () => false;

  Future<void> recordSignOut(String cause, {String code = '', String path = ''}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final r = SignOutRecord(cause: cause, code: code, path: path, at: DateTime.now().millisecondsSinceEpoch, build: appBuild, riding: ridingNow());
      await prefs.setString(_signOutKey, r.encode());
      DiagLog.warn(DiagCat.network, 'signed_out', {'cause': cause, 'code': code, 'path': SignOutRecord.cleanPath(path)});
    } catch (_) {}
  }

  /// The last sign-out record when it is recent (sent with the sign-in), else null.
  Future<SignOutRecord?> lastSignOut() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final r = SignOutRecord.decode(prefs.getString(_signOutKey));
      return r != null && r.fresh(DateTime.now().millisecondsSinceEpoch) ? r : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearSignOutRecord() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_signOutKey);
    } catch (_) {}
  }

  /// v3.63: reads the saved session again after [init] could not read the keystore. True when a token was found.
  /// Never clears anything.
  Future<bool> reloadFromStorage() async {
    if (!storageReadFailed) return hasToken;
    try {
      final t = await _storage.read(key: _tokenKey);
      final r = await _storage.read(key: _refreshKey);
      storageReadFailed = false;
      if (t != null && t.isNotEmpty && !hasToken) {
        _token = t;
        _refreshToken = r ?? _refreshToken;
        notifyListeners();
      }
      return hasToken;
    } catch (e) {
      debugPrint('Secure storage re-read note: $e');
      return false;
    }
  }

  Timer? _persistRetry;

  Future<void> setToken(String? token) async {
    if (token == null || (_token != null && SessionPolicy.sidOf(token) != SessionPolicy.sidOf(_token))) mfaGate.reset();
    // v3.57.8: signing out removes the saved offline answers (the queued changes stay encrypted for this rider).
    if (token == null && _token != null) offline?.onSignedOut().ignore();
    _token = token;
    if (token == null) _refreshToken = null; // the session is over: its refresh token goes too
    if (!await _persist()) _schedulePersist();
    notifyListeners();
  }

  /// Writes the session as held in memory now (token and refresh token, or their removal). False when the keystore
  /// refused every attempt.
  Future<bool> _persist() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final token = _token;
        if (token == null) {
          await _storage.delete(key: _tokenKey);
          await _storage.delete(key: _refreshKey);
        } else {
          await _storage.write(key: _tokenKey, value: token);
          final rt = _refreshToken;
          if (rt != null && rt.isNotEmpty) await _storage.write(key: _refreshKey, value: rt);
        }
        return true;
      } catch (e) {
        debugPrint('Secure storage write note (attempt ${attempt + 1}): $e');
        await Future.delayed(Duration(milliseconds: 250 * (attempt + 1)));
      }
    }
    return false;
  }

  /// v3.63: a session the keystore refused to save is written again later (every 5 s for 2 min). Before, a new
  /// account whose first write failed (a busy keystore right after sign-up / the first ride's service start) was
  /// signed out at the next app restart although the session was fine.
  void _schedulePersist() {
    _persistRetry?.cancel();
    var left = 24;
    _persistRetry = Timer.periodic(const Duration(seconds: 5), (t) async {
      if (--left <= 0) t.cancel();
      if (await _persist()) t.cancel();
    });
  }

  /// 3.57: stores a new session (sign-in or refresh). [refreshToken] null keeps the stored one.
  Future<void> setSession(String token, {String? refreshToken}) async {
    if (refreshToken != null && refreshToken.isNotEmpty) _refreshToken = refreshToken;
    await setToken(token); // writes the token and the refresh token (retried later if the keystore refuses)
  }

  Future<bool>? _refreshing;

  /// Refreshes the access token once (concurrent callers share one request). True when a new token is stored.
  /// A refused refresh (the gateway says the session is over) ends the session; a network failure keeps it.
  Future<bool> refreshSession() {
    final inFlight = _refreshing;
    if (inFlight != null) return inFlight;
    final f = _doRefresh().whenComplete(() => _refreshing = null);
    _refreshing = f;
    return f;
  }

  Future<bool> _doRefresh() async {
    final rt = _refreshToken;
    if (rt == null || rt.isEmpty) return false;
    http.Response res;
    try {
      res = await _http
          // v3.62 (part B #21): the (expired) access token goes along: once an account is deleted its session
          // records are gone, and the gateway can then still say ACCOUNT_GONE instead of a plain sign-out.
          .post(Uri.parse('${AppConfig.apiUrl}/auth/refresh'), headers: _headers(), body: jsonEncode({'refreshToken': rt}))
          .timeout(const Duration(seconds: 12));
    } catch (e) {
      DiagLog.warn(DiagCat.network, 'refresh_offline', {'type': e.runtimeType.toString()});
      return false; // offline: keep the session, try again on the next call
    }
    Map? body;
    try {
      final d = jsonDecode(res.body);
      if (d is Map) body = d;
    } catch (_) {}
    if (res.statusCode == 200 && body != null && body['token'] is String) {
      await setSession(body['token'] as String, refreshToken: body['refreshToken'] as String?);
      return true;
    }
    final code = body?['code']?.toString();
    if (body != null && SessionPolicy.actionFor(res.statusCode, code, canRefresh: false) == SessionAction.end && hasToken) {
      lastSessionEndMessage = body['error']?.toString() ?? 'You were signed out. Please sign in again.';
      lastSessionEndCode = code;
      lastSessionEndReason = body['reason']?.toString();
      await recordSignOut('refresh_refused', code: code ?? '', path: '/auth/refresh');
      await setToken(null);
    }
    return false;
  }

  /// Refreshes first when the access token has less than [minSeconds] left (before a socket reconnect).
  Future<void> ensureFreshToken({int minSeconds = 60}) async {
    if (!hasRefreshToken) return;
    final left = SessionPolicy.secondsLeft(_token);
    if (left != null && left < minSeconds) await refreshSession();
  }

  /// 3.57: ends this session on the gateway (best effort, short timeout; the phone forgets it either way).
  Future<void> revokeSession() async {
    if (!hasToken && !hasRefreshToken) return;
    try {
      await _http
          .post(Uri.parse('${AppConfig.apiUrl}/auth/logout'), headers: _headers(), body: jsonEncode({if (hasRefreshToken) 'refreshToken': _refreshToken}))
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      // Offline: the session ends on the server after 30 days without use, and this phone forgets it now.
    }
  }

  /// 3.57: "Sign out of all devices": every session and token of the account ends on the gateway.
  /// Throws [ApiException] when the gateway could not be reached (nothing was signed out anywhere).
  Future<void> revokeAllSessions() async {
    await post('/auth/logout-all', const {}, const Duration(seconds: 12));
  }

  Map<String, String> _headers({bool auth = true}) => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (auth && hasToken) 'Authorization': 'Bearer $_token',
        if (appBuild > 0) 'X-CoRoute-Build': '$appBuild',
        // 3.57: this build refreshes short access tokens (read by the gateway at sign-in).
        'X-CoRoute-Session': '2',
        'X-CoRoute-Client': 'app',
      };

  /// v3.57.8 offline sync (lib/data/services/offline_sync.dart; set by main.dart). Null in tests: no offline layer.
  OfflineSync? offline;

  /// No internet, or the gateway not reachable (a proxy / load balancer answering 502-504 without a gateway code).
  static bool looksOffline(ApiException e) => e.isOffline || (e.code == null && (e.statusCode == 502 || e.statusCode == 503 || e.statusCode == 504));

  Future<dynamic> get(String path, {Duration timeout = const Duration(seconds: 10)}) async {
    final o = offline;
    try {
      final res = await _send(() => _http.get(Uri.parse('${AppConfig.apiUrl}$path'), headers: _headers()), timeout, method: 'GET', path: path);
      if (o != null) {
        o.noteOnline();
        o.saveRead(path, res).ignore();
      }
      return res;
    } on ApiException catch (e) {
      // v3.57.8: without internet the last saved answer of the rider's own data is shown instead of an error.
      if (o != null && looksOffline(e)) {
        o.noteOffline();
        final cached = await o.readCached(path);
        if (cached != null) return cached;
      }
      rethrow;
    }
  }

  /// v3.57.8: a write that may wait offline (OfflinePolicy.writeRule) carries an Idempotency-Key from its first try
  /// (the answer can be lost after the gateway applied it), and is queued when the gateway cannot be reached, or
  /// when earlier changes are still waiting (order kept). Any other write is sent as before.
  Future<dynamic> _write(String method, String path, Object? body, Duration timeout) async {
    final o = offline;
    final rule = o == null || !hasToken ? null : OfflinePolicy.writeRule(method, path);
    if (o == null || rule == null) return _sendWrite(method, path, body, timeout, null);
    if (!o.online || o.hasWaiting) {
      final q = await o.enqueue(method, path, body, rule);
      if (q != null) return q;
      if (!o.online) throw const ApiException(0, 'No internet. Try again when you have signal.');
    }
    final key = o.newKey();
    try {
      final res = await _sendWrite(method, path, body, timeout, key);
      o.noteOnline();
      return res;
    } on ApiException catch (e) {
      if (!looksOffline(e)) rethrow;
      o.noteOffline();
      final q = await o.enqueue(method, path, body, rule, key: key);
      if (q != null) return q;
      rethrow;
    }
  }

  Future<dynamic> _sendWrite(String method, String path, Object? body, Duration timeout, String? idemKey, {bool auth = true}) {
    final uri = Uri.parse('${AppConfig.apiUrl}$path');
    Map<String, String> h() => {..._headers(auth: auth), 'Idempotency-Key': ?idemKey};
    return _send(() {
      switch (method) {
        case 'POST':
          return _http.post(uri, headers: h(), body: jsonEncode(body ?? {}));
        case 'PUT':
          return _http.put(uri, headers: h(), body: jsonEncode(body ?? {}));
        case 'PATCH':
          return _http.patch(uri, headers: h(), body: jsonEncode(body ?? {}));
        default:
          return _http.delete(uri, headers: h());
      }
    }, timeout, method: method, path: path);
  }

  /// OfflineTransport: one queued write, with its key, straight to the gateway.
  @override
  Future<(int, String?, String)> replay(PendingWrite w) async {
    try {
      await _sendWrite(w.method, w.path, w.body, const Duration(seconds: 15), w.id);
      return (200, null, '');
    } on ApiException catch (e) {
      return (looksOffline(e) ? 0 : e.statusCode, e.code, e.message);
    } catch (_) {
      return (0, null, '');
    }
  }

  /// OfflineTransport: is the gateway reachable? (GET /api/health/live, 5 s.)
  @override
  Future<bool> ping() async {
    try {
      final r = await _http.get(Uri.parse('${AppConfig.apiUrl}/health/live')).timeout(const Duration(seconds: 5));
      return r.statusCode >= 200 && r.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// GET for non-JSON bodies (for example a GPX file). Throws [ApiException] on failure.
  Future<String> getText(String path, {Duration timeout = const Duration(seconds: 20)}) async {
    await ensureFreshToken();
    http.Response res;
    try {
      res = await _http.get(Uri.parse('${AppConfig.apiUrl}$path'), headers: _headers()).timeout(timeout);
    } on TimeoutException {
      throw const ApiException(0, 'The server did not respond. Check your connection.');
    } catch (e) {
      throw ApiException(0, ApiException.networkMessage(e)); // v3.62 E-17: plain words, no type names
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return res.body;
    String? message;
    String? code;
    String? reason;
    try {
      final d = jsonDecode(res.body);
      if (d is Map) {
        message = d['error']?.toString();
        code = d['code']?.toString();
        reason = d['reason']?.toString();
      }
    } catch (_) {}
    final error = ApiException(res.statusCode, PlanGateMessages.neutral(code, reason, message ?? 'Request failed (${res.statusCode})'), code, reason);
    if (error.endsSession && hasToken) {
      // Same rule as JSON calls: only the gateway saying so ends the session (v3.64: confirmed by a refresh first).
      if (code == 'SESSION_INVALID' && hasRefreshToken && await refreshSession()) throw error; // still signed in
      if (hasToken) {
        lastSessionEndMessage = error.message;
        lastSessionEndCode = code;
        lastSessionEndReason = reason;
        await recordSignOut('server_ended', code: code ?? '', path: path);
        await setToken(null);
      }
    }
    throw error;
  }

  /// 3.55: GET for binary bodies (an admin downloading a diagnostics log bundle). Throws
  /// [ApiException] on failure (the body is not read as JSON).
  Future<Uint8List> getBytes(String path, {Duration timeout = const Duration(seconds: 60)}) async {
    await ensureFreshToken();
    http.Response res;
    try {
      res = await _http.get(Uri.parse('${AppConfig.apiUrl}$path'), headers: _headers()).timeout(timeout);
    } on TimeoutException {
      throw const ApiException(0, 'The server did not respond. Check your connection.');
    } catch (e) {
      throw ApiException(0, ApiException.networkMessage(e)); // v3.62 E-17: plain words, no type names
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return res.bodyBytes;
    String? message;
    try {
      final d = jsonDecode(res.body);
      if (d is Map) message = d['error']?.toString();
    } catch (_) {}
    throw ApiException(res.statusCode, message ?? 'Request failed (${res.statusCode})');
  }

  Future<dynamic> post(String path, [Object? body, Duration timeout = const Duration(seconds: 12), bool auth = true]) =>
      auth ? _write('POST', path, body, timeout) : _sendWrite('POST', path, body, timeout, null, auth: false);

  Future<dynamic> put(String path, [Object? body, Duration timeout = const Duration(seconds: 12)]) => _write('PUT', path, body, timeout);

  Future<dynamic> patch(String path, Object? body) => _write('PATCH', path, body, const Duration(seconds: 12));

  Future<dynamic> delete(String path) => _write('DELETE', path, null, const Duration(seconds: 12));

  // ---------- post-trip reviews ----------

  static Map<String, dynamic> _asMap(Object? res) => res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};

  /// The signed-in rider's review of [tripId] (a trip id or a convoy groupId) and whether they
  /// may review it: `{ok, canReview, code, feedback}`; `feedback` is null when there is none.
  Future<Map<String, dynamic>> getTripReview(String tripId) async =>
      _asMap(await get('/trips/${Uri.encodeComponent(tripId)}/feedback'));

  /// Creates or updates the rider's review (one per rider per trip). It stays pending until an
  /// admin approves it: `{ok, updated, feedback}`.
  Future<Map<String, dynamic>> submitTripReview(String tripId, Map<String, dynamic> review) async =>
      _asMap(await post('/trips/${Uri.encodeComponent(tripId)}/feedback', review, const Duration(seconds: 20)));

  /// Takes the rider's review down (it leaves the website at once).
  Future<Map<String, dynamic>> withdrawTripReview(String tripId) async =>
      _asMap(await delete('/trips/${Uri.encodeComponent(tripId)}/feedback'));

  /// Admin: trip reviews, optionally of one status (PENDING_REVIEW, APPROVED, REJECTED,
  /// CHANGES_REQUESTED, WITHDRAWN): `{ok, summary, reviews}`.
  Future<Map<String, dynamic>> adminListReviews({String? status}) async {
    final q = status == null || status.isEmpty ? '' : '?status=${Uri.encodeQueryComponent(status)}';
    return _asMap(await get('/admin/reviews$q', timeout: const Duration(seconds: 15)));
  }

  /// Admin: APPROVE, REJECT (needs `reason`), REQUEST_CHANGES (needs `reason`), WITHDRAW or EDIT,
  /// with an optional `formattedText` (public excerpt) and `selectedPhotos`: `{ok, feedback}`.
  Future<Map<String, dynamic>> adminModerateReview(String feedbackId, Map<String, dynamic> body) async =>
      _asMap(await put('/admin/reviews/${Uri.encodeComponent(feedbackId)}', body));

  /// Adds one photo (raw JPEG, PNG or WebP bytes, at most 2 MB) to the rider's review of [tripId].
  /// The review must already be sent with the photo consent ticked: `{ok, photo, feedback}`.
  Future<Map<String, dynamic>> uploadTripReviewPhoto(String tripId, Uint8List bytes, String contentType) async =>
      _asMap(await _send(
        () => _http.post(
          Uri.parse('${AppConfig.apiUrl}/trips/${Uri.encodeComponent(tripId)}/feedback/photos'),
          headers: {..._headers(), 'Content-Type': contentType},
          body: bytes,
        ),
        const Duration(seconds: 60),
      ));

  /// 3.55: POSTs raw bytes (a photo) to a gateway path, e.g. a place review photo. Throws
  /// [ApiException] like the JSON calls.
  Future<dynamic> postBytes(String path, Uint8List bytes, String contentType, {Duration timeout = const Duration(seconds: 60)}) =>
      _send(
        () => _http.post(Uri.parse('${AppConfig.apiUrl}$path'), headers: {..._headers(), 'Content-Type': contentType}, body: bytes),
        timeout,
        method: 'POST',
        path: path,
      );

  /// Full address of a gateway path such as `/admin/reviews/<id>/photos/<photoId>`.
  String apiUrlOf(String path) => '${AppConfig.apiUrl}$path';

  /// Headers for an image the gateway only shows to the signed-in rider or an admin (Image.network).
  Map<String, String> get authHeaders => {if (hasToken) 'Authorization': 'Bearer $_token'};

  /// Round 4: shows the 2-step prompt when an admin call answers 403 MFA_REQUIRED (set in main.dart); resolves true
  /// when the session passed the step-up (POST /auth/mfa/step-up), so the call is repeated once.
  Future<bool> Function(Map<String, dynamic> challenge)? onMfaRequired;

  /// v3.63: at most one 2-step prompt at a time and one per pass (lib/domain/auth/session_policy.dart).
  final MfaPromptGate mfaGate = MfaPromptGate();

  static final math.Random _rnd = math.Random();
  static double _jitter() => _rnd.nextDouble();

  /// v3.64 read repeats are off under `flutter test` (widget tests run fake timers; a pending pause would fail them).
  static final bool _retryReads = !_underFlutterTest();
  static bool _underFlutterTest() {
    try {
      return io.Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  static bool _looksJson(String body) {
    final t = body.trimLeft();
    return t.startsWith('{') || t.startsWith('[');
  }

  Future<dynamic> _send(Future<http.Response> Function() call, Duration timeout, {bool retried = false, bool refreshed = false, bool mfaRetried = false, String method = '?', String path = '', int attempt = 0}) async {
    http.Response res;
    // Domain move: the base this attempt used (call() reads AppConfig.apiUrl when it runs).
    final base = AppConfig.apiBaseUrl;
    final sw = Stopwatch()..start();
    final sentAt = DateTime.now();
    try {
      res = await call().timeout(timeout);
    } on TimeoutException catch (e) {
      AppConfig.gatewayHosts.reportFailure(base, e);
      DiagLog.warn(DiagCat.network, 'api_timeout', {'method': method, 'path': DiagRedact.pathTemplate(path), 'ms': sw.elapsedMilliseconds, 'attempt': attempt});
      onNetworkTrouble?.call();
      // v3.64: a read is repeated once after a short pause (4G handover, proxy flap); writes never are.
      final again = _retryReads ? HttpRetryPolicy.delayFor(method: method, attempt: attempt, timeout: true, jitter01: _jitter()) : null;
      if (again != null) {
        await Future<void>.delayed(again);
        return _send(call, timeout, retried: retried, refreshed: refreshed, mfaRetried: mfaRetried, method: method, path: path, attempt: attempt + 1);
      }
      throw const ApiException(0, 'The server did not respond. Check your connection.');
    } catch (e) {
      // The host could not be reached at all (DNS / TLS): try the other gateway host once.
      if (AppConfig.gatewayHosts.reportFailure(base, e) && !retried) return _send(call, timeout, retried: true, refreshed: refreshed, mfaRetried: mfaRetried, method: method, path: path, attempt: attempt);
      DiagLog.warn(DiagCat.network, 'api_offline', {'method': method, 'path': DiagRedact.pathTemplate(path), 'type': e.runtimeType.toString(), 'ms': sw.elapsedMilliseconds, 'attempt': attempt});
      onNetworkTrouble?.call();
      final again = _retryReads ? HttpRetryPolicy.delayFor(method: method, attempt: attempt, network: true, jitter01: _jitter()) : null;
      if (again != null) {
        await Future<void>.delayed(again);
        return _send(call, timeout, retried: retried, refreshed: refreshed, mfaRetried: mfaRetried, method: method, path: path, attempt: attempt + 1);
      }
      throw ApiException(0, ApiException.networkMessage(e)); // v3.62 E-17: plain words, no type names
    }
    // v3.64: the proxy's "no upstreams available" (502/503/504) or a short rate limit on a read: one more try.
    // Only an answer that is NOT the gateway's own JSON (a proxy page): the gateway's deliberate 503 SERVER_BUSY
    // and its JSON refusals are shown as they are.
    if (_retryReads && (res.statusCode == 502 || res.statusCode == 503 || res.statusCode == 504 || res.statusCode == 429) && !_looksJson(res.body)) {
      final again = HttpRetryPolicy.delayFor(
        method: method,
        attempt: attempt,
        status: res.statusCode,
        retryAfterS: int.tryParse(res.headers['retry-after'] ?? ''),
        jitter01: _jitter(),
      );
      if (again != null) {
        DiagLog.info(DiagCat.network, 'api_retry', {'method': method, 'path': DiagRedact.pathTemplate(path), 'status': res.statusCode, 'waitMs': again.inMilliseconds});
        await Future<void>.delayed(again);
        return _send(call, timeout, retried: retried, refreshed: refreshed, mfaRetried: mfaRetried, method: method, path: path, attempt: attempt + 1);
      }
    }
    final ms = sw.elapsedMilliseconds;
    if (res.statusCode >= 400) {
      // Method, path template (no ids, no query), status and time only: never bodies.
      DiagLog.log(res.statusCode >= 500 ? DiagLevel.error : DiagLevel.warn, DiagCat.network, 'api_error',
          {'method': method, 'path': DiagRedact.pathTemplate(path), 'status': res.statusCode, 'ms': ms, 'reqId': res.headers['x-request-id']});
    } else if (ms > 5000) {
      DiagLog.info(DiagCat.network, 'api_slow', {'method': method, 'path': DiagRedact.pathTemplate(path), 'status': res.statusCode, 'ms': ms});
    }

    dynamic decoded;
    var fromGateway = false;
    if (res.body.isNotEmpty) {
      try {
        decoded = jsonDecode(res.body);
        fromGateway = decoded is Map || decoded is List;
      } catch (_) {
        decoded = null; // HTML or text: a Wi-Fi login page, a proxy or an outage page, not our server
      }
    }
    if (fromGateway) {
      AppConfig.gatewayHosts.reportSuccess(base);
      onServerReached?.call();
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      // Sliding session: the server hands out a fresh token now and then.
      final fresh = res.headers[_sessionHeader];
      if (fresh != null && fresh.isNotEmpty && hasToken && fresh != _token) await setToken(fresh);
      return decoded;
    }

    final message = errorMessageFor(res.statusCode, fromGateway: fromGateway, decoded: decoded);
    final code = (fromGateway && decoded is Map && decoded['code'] != null) ? decoded['code'].toString() : null;
    final reason = (fromGateway && decoded is Map && decoded['reason'] != null) ? decoded['reason'].toString() : null;
    // 3.57: a short access token ran out: one refresh (shared), then this call once more. Never a loop.
    if (fromGateway && SessionPolicy.actionFor(res.statusCode, code, canRefresh: !refreshed && hasRefreshToken) == SessionAction.refresh) {
      if (await refreshSession()) return _send(call, timeout, retried: retried, refreshed: true, mfaRetried: mfaRetried, method: method, path: path);
    }
    // Round 4: an admin call answered MFA_REQUIRED: the app asks for the 2-step code (step-up), then repeats once.
    final mfa = onMfaRequired;
    if (fromGateway && res.statusCode == 403 && code == 'MFA_REQUIRED' && mfa != null && !mfaRetried) {
      // v3.63: one prompt at a time, shared by every admin call waiting on it (MfaPromptGate).
      final body = decoded is Map ? Map<String, dynamic>.from(decoded) : const <String, dynamic>{};
      final ok = await mfaGate.ask(() => mfa(body), sentAt: sentAt);
      if (ok) return _send(call, timeout, retried: retried, refreshed: refreshed, mfaRetried: true, method: method, path: path);
    }
    final error = ApiException(res.statusCode, PlanGateMessages.neutral(code, reason, message), code, reason,
        fromGateway && decoded is Map ? Map<String, dynamic>.from(decoded) : null);
    if (error.endsSession && hasToken) {
      // Only the gateway saying so ends the session; bad networks never sign anyone out.
      // v3.64: SESSION_INVALID is confirmed with one refresh first. A refresh that works means the session is fine
      // (the call is repeated once); a refresh that cannot reach the gateway keeps the session; only the gateway
      // refusing the refresh too ends it (_doRefresh records that).
      if (code == 'SESSION_INVALID' && hasRefreshToken && !refreshed) {
        if (await refreshSession()) return _send(call, timeout, retried: retried, refreshed: true, mfaRetried: mfaRetried, method: method, path: path);
        if (hasToken && hasRefreshToken) throw error; // the refresh could not reach the gateway: still signed in
      }
      if (hasToken) {
        lastSessionEndMessage = message;
        lastSessionEndCode = code;
        lastSessionEndReason = reason;
        await recordSignOut('server_ended', code: code ?? '', path: path);
        await setToken(null);
      }
    }
    throw error;
  }
}
