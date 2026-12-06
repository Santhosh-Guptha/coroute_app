import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants/safety_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../domain/auth/account_ended.dart';

/// v3.62 negative scenarios, part B #21: shown once after the app signed out because the account was deleted,
/// blocked or put on hold (the gateway's ACCOUNT_GONE / ACCOUNT_BLOCKED / ACCOUNT_ON_HOLD). Says why, what left the
/// phone, offers a help e-mail and the terms, and keeps "Call 112" in reach. It only ever appears after the sign-out
/// itself ran, which the session guard holds back until any ride, SOS or crash countdown is over.
class AccountEndedScreen extends StatelessWidget {
  const AccountEndedScreen({super.key, required this.kind, this.message, this.supportEmail = '', this.termsUrl = ''});

  final AccountEndKind kind;

  /// The gateway's own sentence ("Your account has been blocked by the administrator."), shown when present.
  final String? message;
  final String supportEmail;
  final String termsUrl;

  static Future<void> show(BuildContext context, {required AccountEndKind kind, String? message, String supportEmail = '', String termsUrl = ''}) {
    return Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => AccountEndedScreen(kind: kind, message: message, supportEmail: supportEmail, termsUrl: termsUrl),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final mail = AccountEnded.helpMail(supportEmail);
    final msg = message?.trim() ?? '';
    return Scaffold(
      key: const Key('account_ended_screen'),
      appBar: AppBar(title: const Text('Signed out')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(Space.s16),
          children: [
            Icon(kind == AccountEndKind.deleted ? Icons.person_off_outlined : Icons.block_outlined, size: 48, color: AppTheme.textSecondary),
            const SizedBox(height: Space.s16),
            Text(AccountEnded.title(kind), key: const Key('account_ended_title'), style: AppText.title),
            if (msg.isNotEmpty) ...[
              const SizedBox(height: Space.s8),
              Text(msg, style: AppText.body),
            ],
            const SizedBox(height: Space.s8),
            Text(AccountEnded.body(kind), style: AppText.body.copyWith(color: AppTheme.textSecondary)),
            const SizedBox(height: Space.s24),
            if (mail != null)
              FilledButton.icon(
                key: const Key('account_ended_help'),
                onPressed: () => launchUrl(mail),
                icon: const Icon(Icons.mail_outline),
                label: const Text('Get help'),
              ),
            if (termsUrl.isNotEmpty)
              TextButton(
                key: const Key('account_ended_terms'),
                onPressed: () => launchUrl(Uri.parse(termsUrl), mode: LaunchMode.externalApplication),
                child: const Text('Read the terms of use'),
              ),
            TextButton(
              key: const Key('account_ended_ok'),
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Sign in with another account'),
            ),
            const SizedBox(height: Space.s16),
            TextButton.icon(
              key: const Key('account_ended_call_112'),
              onPressed: () => launchUrl(Uri(scheme: 'tel', path: SafetyConstants.emergencyNumber)),
              icon: Icon(Icons.emergency_outlined, color: AppTheme.sos),
              label: Text('Emergency? Call ${SafetyConstants.emergencyNumber}', style: TextStyle(color: AppTheme.sos, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}
