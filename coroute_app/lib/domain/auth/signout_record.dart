import 'dart:convert';

/// v3.64 sudden-logout evidence: why this phone was last signed out, kept on the phone and sent with the next
/// sign-in (`lastSignOut`, codes only; gateway audits it). Pure; tested in test/signout_record_364_test.dart.
class SignOutRecord {
  const SignOutRecord({required this.cause, this.code = '', this.path = '', required this.at, this.build = 0, this.riding = false});

  /// 'user' (pressed Sign out), 'server_ended' (the gateway answered a session-ending code), 'refresh_refused',
  /// 'forced_password', 'storage' (the phone could not read its saved session), 'unknown'.
  final String cause;
  final String code;
  final String path;
  final int at;
  final int build;
  final bool riding;

  /// Unexpected = the rider did not ask for it. Only those trigger the automatic log upload.
  bool get unexpected => cause != 'user' && cause != 'forced_password';

  /// The path without ids or query ("/convoys/G-123/status?x" -> "/convoys").
  static String cleanPath(String p) {
    final first = p.split('?').first.split('/').where((s) => s.isNotEmpty).toList();
    return first.isEmpty ? '' : '/${first.first}';
  }

  Map<String, Object> toJson() => {'cause': cause, 'code': code, 'path': cleanPath(path), 'at': at, 'build': build, 'riding': riding};

  String encode() => jsonEncode(toJson());

  static SignOutRecord? decode(String? s) {
    if (s == null || s.isEmpty) return null;
    try {
      final j = jsonDecode(s);
      if (j is! Map || j['cause'] is! String || j['at'] is! num) return null;
      return SignOutRecord(
        cause: j['cause'] as String,
        code: (j['code'] ?? '').toString(),
        path: (j['path'] ?? '').toString(),
        at: (j['at'] as num).toInt(),
        build: (j['build'] is num) ? (j['build'] as num).toInt() : 0,
        riding: j['riding'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Sent with a sign-in only when recent (7 days); older records are dropped.
  bool fresh(int nowMs) => nowMs - at >= 0 && nowMs - at <= const Duration(days: 7).inMilliseconds;
}
