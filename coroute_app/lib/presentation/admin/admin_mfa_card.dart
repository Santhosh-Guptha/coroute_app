import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/api_client.dart';
import 'admin_payments_widgets.dart';
import 'admin_ui.dart';

/// v3.64 admin console > Settings > My account: the administrator's own 2-step verification (authenticator app),
/// on or off. Off needs the password AND a current code (audited, e-mailed). On: the key / authenticator link, a code,
/// then recovery codes. Same rules as the web admin "My account" page (gateway/public/admin/account_security.js).
class AdminMfaCard extends StatefulWidget {
  const AdminMfaCard({super.key});

  @override
  State<AdminMfaCard> createState() => _AdminMfaCardState();
}

class _AdminMfaCardState extends State<AdminMfaCard> {
  bool? _on;
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _setup; // {secret, otpauthUrl} while turning on
  List<String> _codes = const [];
  final _pw = TextEditingController();
  final _code = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _pw.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<ApiClient>().get('/me/security');
      if (!mounted) return;
      setState(() => _on = r is Map && r['mfaEnabled'] == true);
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : 'Could not load.');
    }
  }

  Future<void> _run(Future<void> Function(ApiClient api) f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f(context.read<ApiClient>());
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : 'Something went wrong. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _turnOff() async {
    if (_pw.text.isEmpty || _code.text.trim().isEmpty) {
      setState(() => _error = 'Enter your password and the current code.');
      return;
    }
    final ok = await confirmAction(context,
        title: 'Turn 2-step verification off?',
        message: 'Signing in will need only your password. You get an e-mail about this change and it is recorded in the audit log.',
        confirmLabel: 'Turn off',
        destructive: true);
    if (!ok) return;
    final v = _code.text.replaceAll(RegExp(r'\s+'), '');
    await _run((api) async {
      await api.post('/me/mfa/disable', {'currentPassword': _pw.text, if (RegExp(r'^\d{6}$').hasMatch(v)) 'code': v else 'recoveryCode': _code.text.trim()});
      _pw.clear();
      _code.clear();
      if (mounted) setState(() => _on = false);
      if (mounted) showAppToast(context, '2-step verification is off.');
    });
  }

  Future<void> _startOn() async {
    if (_pw.text.isEmpty) {
      setState(() => _error = 'Enter your password first.');
      return;
    }
    await _run((api) async {
      final r = await api.post('/me/mfa/setup', {'currentPassword': _pw.text});
      _pw.clear();
      if (mounted && r is Map) setState(() => _setup = Map<String, dynamic>.from(r));
    });
  }

  Future<void> _confirmOn() async {
    final v = _code.text.replaceAll(RegExp(r'\s+'), '');
    await _run((api) async {
      final r = await api.post('/me/mfa/confirm', {'code': v});
      _code.clear();
      if (!mounted) return;
      setState(() {
        _on = true;
        _setup = null;
        _codes = r is Map && r['recoveryCodes'] is List ? [for (final c in r['recoveryCodes'] as List) c.toString()] : const [];
      });
      showAppToast(context, '2-step verification is on.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final on = _on;
    return AdminCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: Text('2-step verification', style: AppText.title.copyWith(fontSize: 17))),
            if (on != null) DsChip(on ? 'On' : 'Off', warning: !on),
          ]),
          const SizedBox(height: 6),
          Text(
            on == true
                ? 'Signing in asks for a code from your authenticator app after the password.'
                : 'Signing in needs only your password. We recommend 2-step for the owner account.',
            style: AppText.body.copyWith(color: AppTheme.text2),
          ),
          const SizedBox(height: 12),
          if (on == null && _error == null) const LinearProgressIndicator(),
          if (_setup != null) ..._setupStep() else if (on == true) ..._offForm() else if (on == false) ..._onForm(),
          if (_codes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Save these recovery codes somewhere safe. Each works once if you lose your phone.', style: AppText.label),
            const SizedBox(height: 6),
            SelectableText(_codes.join('\n'), style: AppText.body.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: AppText.body.copyWith(color: AppTheme.sos)),
          ],
        ],
      ),
    );
  }

  List<Widget> _offForm() => [
        TextField(controller: _pw, obscureText: true, autofillHints: const [AutofillHints.password], decoration: adminInput('Your password')),
        const SizedBox(height: 8),
        TextField(controller: _code, keyboardType: TextInputType.number, autofillHints: const [AutofillHints.oneTimeCode], decoration: adminInput('Current code (or a recovery code)')),
        const SizedBox(height: 8),
        DsButton(label: _busy ? 'Please wait...' : 'Turn 2-step off', tone: DsButtonTone.outline, onPressed: _busy ? null : _turnOff),
      ];

  List<Widget> _onForm() => [
        TextField(controller: _pw, obscureText: true, autofillHints: const [AutofillHints.password], decoration: adminInput('Your password')),
        const SizedBox(height: 8),
        DsButton(label: _busy ? 'Please wait...' : 'Turn 2-step on', icon: Icons.verified_user_outlined, onPressed: _busy ? null : _startOn),
      ];

  List<Widget> _setupStep() {
    final secret = (_setup?['secret'] ?? '').toString();
    final url = (_setup?['otpauthUrl'] ?? '').toString();
    return [
      Text('1. Add CoRoute to your authenticator app (Google Authenticator, Microsoft Authenticator, Authy).', style: AppText.body),
      const SizedBox(height: 8),
      FitRow(gap: 8, children: [
        DsButton(
          label: 'Open authenticator',
          icon: Icons.open_in_new_rounded,
          tone: DsButtonTone.outline,
          height: 48,
          onPressed: url.isEmpty ? null : () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false),
        ),
        DsButton(
          label: 'Copy key',
          icon: Icons.copy_rounded,
          tone: DsButtonTone.outline,
          height: 48,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: secret));
            showAppToast(context, 'Key copied');
          },
        ),
      ]),
      const SizedBox(height: 6),
      SelectableText(secret.replaceAllMapped(RegExp(r'(.{4})'), (m) => '${m[1]} ').trim(), style: AppText.label),
      const SizedBox(height: 12),
      Text('2. Enter the 6-digit code the app shows.', style: AppText.body),
      const SizedBox(height: 8),
      TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6, autofillHints: const [AutofillHints.oneTimeCode], decoration: adminInput('6-digit code')),
      DsButton(label: _busy ? 'Please wait...' : 'Confirm', onPressed: _busy ? null : _confirmOn),
    ];
  }
}
