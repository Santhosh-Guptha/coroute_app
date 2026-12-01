import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:share_plus/share_plus.dart';

import '../../domain/share/share_kit_messages.dart';
import '../../domain/share/share_kit_models.dart';
import 'api_client.dart';
import 'feature_flags_service.dart';

/// Callback that executes the native system share sheet (injectable for tests).
typedef NativeShareRunner = Future<void> Function({
  required String text,
  String? subject,
  Uint8List? pngBytes,
  String? fileName,
  Rect? sharePositionOrigin,
});

/// Coordinates Share Kit behavior across the app:
///   - Enforces server feature switches (`shareKit`, `tripCardCustom`, `dynamicOgImages`)
///   - Holds active share language (`en` / `hi` / `te`)
///   - Captures crisp card PNGs from [RepaintBoundary] keys
///   - Ensures Guardian live links NEVER send an image (`allowImage == false`)
class ShareKitService extends ChangeNotifier {
  final ApiClient? api;
  final bool Function(String flag) featureOn;
  final NativeShareRunner _runner;
  ShareLanguage _language;

  ShareKitService({
    this.api,
    bool Function(String flag)? featureOn,
    NativeShareRunner? runner,
    ShareLanguage initialLanguage = ShareLanguage.en,
  })  : featureOn = featureOn ?? FeatureFlagsService.on,
        _runner = runner ?? _defaultNativeShare,
        _language = initialLanguage;

  bool get enabled => featureOn('shareKit');
  bool get customTripCardEnabled => featureOn('tripCardCustom');
  bool get dynamicOgEnabled => featureOn('dynamicOgImages');
  bool get brandedEmailsEnabled => featureOn('brandedEmails');
  bool get hasEmailSender => api != null;

  /// Sends branded invite e-mails through `POST /api/share/email-invite`
  /// (host's own ride/trip, max 10 addresses per ride per day, behind `brandedEmails` + `shareKit`).
  Future<({bool ok, String message})> sendEmailInvite({
    required ShareItemPayload payload,
    required List<String> emails,
    ShareLanguage? lang,
  }) async {
    if (!enabled || !brandedEmailsEnabled) {
      return (ok: false, message: 'Email invites are currently switched off.');
    }
    if (api == null) {
      return (ok: false, message: 'Email sending is not available right now.');
    }
    final wireKind = switch (payload.kind) {
      ShareItemKind.rideInvite => 'ride_invite',
      ShareItemKind.plannedTrip => 'trip_invite',
      ShareItemKind.friendInvite => 'friend_invite',
      ShareItemKind.clubInvite => 'club_invite',
      ShareItemKind.guardianLive => 'guardian',
      ShareItemKind.rideReport => 'ride_report',
      ShareItemKind.badge => 'badge',
    };
    try {
      final res = await api!.post('/share/email-invite', {
        'kind': wireKind,
        'emails': emails,
        'lang': (lang ?? _language).name,
        if (payload.groupId != null) 'groupId': payload.groupId,
        if (payload.code.isNotEmpty) 'code': payload.code,
        if (payload.title.isNotEmpty) 'clubName': payload.title,
        if (payload.link.isNotEmpty) 'watchUrl': payload.link,
        if (payload.hostName.isNotEmpty) 'host': payload.hostName,
        if (payload.whenText.isNotEmpty) 'date': payload.whenText,
        if (payload.placeLabel.isNotEmpty) 'destination': payload.placeLabel,
      });
      final sent = (res is Map ? (res['sent'] as num?)?.toInt() : null) ?? emails.length;
      return (ok: true, message: 'Sent $sent invite e-mail${sent == 1 ? '' : 's'}.');
    } catch (e) {
      return (ok: false, message: e.toString().replaceFirst('Exception: ', ''));
    }
  }

  ShareLanguage get language => _language;

  void setLanguage(ShareLanguage lang) {
    if (_language == lang) return;
    _language = lang;
    notifyListeners();
  }

  String formatMessage(ShareItemPayload payload, {ShareLanguage? lang}) {
    return ShareKitMessages.format(payload, lang: lang ?? _language);
  }

  /// Captures a [RepaintBoundary] at a pixel ratio sized toward [targetWidthPx].
  Future<Uint8List?> captureBoundaryPng(
    GlobalKey key, {
    int targetWidthPx = 1080,
  }) async {
    final boundary = key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final logicalWidth = boundary.size.width;
    final ratio = logicalWidth > 0 ? (targetWidthPx / logicalWidth).clamp(1.0, 3.0) : 2.0;
    final image = await boundary.toImage(pixelRatio: ratio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// Shares [payload] (with [pngBytes] attached ONLY when [payload.allowImage] is true).
  Future<void> share(
    ShareItemPayload payload, {
    String? customText,
    Uint8List? pngBytes,
    Rect? sharePositionOrigin,
  }) async {
    final text = (customText ?? formatMessage(payload)).trim();
    final safeBytes = payload.allowImage ? pngBytes : null;
    final fileName = switch (payload.kind) {
      ShareItemKind.rideInvite => 'coroute_ride_invite.png',
      ShareItemKind.plannedTrip => 'coroute_trip_invite.png',
      ShareItemKind.friendInvite => 'coroute_friend_invite.png',
      ShareItemKind.clubInvite => 'coroute_club_invite.png',
      ShareItemKind.rideReport => 'coroute_trip_card.png',
      ShareItemKind.badge => 'coroute_milestone.png',
      ShareItemKind.guardianLive => null,
    };
    await _runner(
      text: text,
      subject: payload.title,
      pngBytes: safeBytes,
      fileName: fileName,
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  static Future<void> _defaultNativeShare({
    required String text,
    String? subject,
    Uint8List? pngBytes,
    String? fileName,
    Rect? sharePositionOrigin,
  }) async {
    if (pngBytes != null && pngBytes.isNotEmpty) {
      final name = fileName ?? 'coroute_share.png';
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(pngBytes, mimeType: 'image/png', name: name)],
          fileNameOverrides: [name],
          text: text,
          subject: subject,
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: subject,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  }
}
