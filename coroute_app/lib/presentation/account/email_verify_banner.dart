import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../domain/auth/email_verify_state.dart';

/// v3.64 mandatory e-mail verification: a quiet home banner for older accounts ("Confirm your e-mail by 25 Nov")
/// with a Send link button. Hidden when nothing is needed and while a ride is live (never on the cockpit).
class EmailVerifyBanner extends StatefulWidget {
  const EmailVerifyBanner({super.key});

  @override
  State<EmailVerifyBanner> createState() => _EmailVerifyBannerState();
}

class _EmailVerifyBannerState extends State<EmailVerifyBanner> {
  bool _sending = false;
  String? _note;

  Future<void> _send() async {
    if (_sending) return;
    setState(() => _sending = true);
    final msg = await context.read<AuthService>().sendEmailVerifyLink();
    if (!mounted) return;
    setState(() {
      _sending = false;
      _note = msg;
    });
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AuthService>().emailVerify;
    final riding = context.watch<ConvoyService?>()?.activeGroupId != null;
    if (!st.showBanner(onLiveRide: riding)) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        key: const Key('email_verify_banner'),
        color: st.blocked ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.mark_email_unread_outlined, color: AppTheme.accentText),
                const SizedBox(width: 10),
                Expanded(child: Text(st.bannerTitle(DateTime.now()), style: Theme.of(context).textTheme.titleSmall)),
              ]),
              const SizedBox(height: 6),
              Text(_note ?? st.bannerBody(), style: Theme.of(context).textTheme.bodySmall),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(spacing: 4, children: [
                  TextButton(
                    key: const Key('email_verify_done'),
                    onPressed: () => context.read<AuthService>().refreshEmailVerify(),
                    child: const Text('I confirmed it'),
                  ),
                  FilledButton.tonal(
                    key: const Key('email_verify_send'),
                    onPressed: _sending ? null : _send,
                    child: Text(_sending ? 'Sending…' : 'Send link'),
                  ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown when the gateway refuses a NEW ride with 403 EMAIL_VERIFY_REQUIRED (after the 7 days).
class EmailVerifyPrompt {
  static bool handles(String? code) => code == EmailVerifyState.blockedCode;

  static Future<void> show(BuildContext context) async {
    final auth = context.read<AuthService>();
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        String? note;
        var sending = false;
        return StatefulBuilder(builder: (ctx, setLocal) {
          return AlertDialog(
            key: const Key('email_verify_dialog'),
            title: const Text('Confirm your e-mail'),
            content: Text(note ??
                'To start or join a new ride, confirm your e-mail address. We will send a link to your inbox. '
                    'Your SOS, Medical ID and any ride in progress keep working.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              FilledButton(
                onPressed: sending
                    ? null
                    : () async {
                        setLocal(() => sending = true);
                        final msg = await auth.sendEmailVerifyLink();
                        setLocal(() {
                          sending = false;
                          note = msg;
                        });
                      },
                child: Text(sending ? 'Sending…' : 'Send link'),
              ),
            ],
          );
        });
      },
    );
  }
}
