import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../account/profile_form.dart';
import 'access_gate_screen.dart';
import '../onboarding_settings_v362/os_widgets_v362.dart';

/// Safety details that must be filled in before riding with a group.
/// With [forced] (after a Google sign-in) the screen cannot be left except by
/// saving or signing out. It uses the same form as the profile editor.
class CompleteProfileScreen extends StatelessWidget {
  final bool forced;
  final bool isGoogleUser;

  const CompleteProfileScreen({
    super.key,
    this.forced = false,
    this.isGoogleUser = false,
  });

  Future<void> _signOut(BuildContext context) async {
    await context.read<AuthService>().logout();
    if (!context.mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const AccessGateScreen()),
      (route) => false,
    );
  }

  /// v3.62 Start_Emergency / Start_Profile (switch `redesignV362`): a new header over the SAME [ProfileForm] (emergency
  /// contact, Medical ID, safety card and emergency texts, word for word, same save), same sign-out and back rules.
  Widget _buildV362(BuildContext context) {
    return PopScope(
      canPop: !forced,
      child: Scaffold(
        key: const Key('complete_profile_v362'),
        resizeToAvoidBottomInset: true,
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          bottom: false,
          child: ContentWidth(
            maxWidth: 600,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: DsScreenHeader(
                  title: 'Your safety details',
                  subtitle: 'Needed to ride with a group',
                  onBack: forced ? null : () => Navigator.maybePop(context),
                  trailing: forced
                      ? TextButton(onPressed: () => _signOut(context), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), child: const Text('Sign out'))
                      : null,
                ),
              ),
              Expanded(
                child: ProfileForm(
                  saveLabel: 'Save and continue',
                  header: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OsHero(
                      title: 'Your safety details',
                      sub: isGoogleUser ? 'One more step: who to call in an emergency.' : 'Who to call in an emergency.',
                      icon: Icons.health_and_safety_outlined,
                    ),
                  ),
                  onSaved: () => Navigator.of(context).pop(true),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // v3.62 wave 6: the new header while redesignV362 is on; the form and its rules are the same either way.
    if (osV362On(context)) return _buildV362(context);
    return PopScope(
      canPop: !forced,
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        backgroundColor: AppTheme.bg,
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                    child: DsScreenHeader(
                      title: 'Your safety details',
                      subtitle: 'Needed to ride with a group',
                      onBack: forced ? null : () => Navigator.maybePop(context),
                      trailing: forced
                          ? TextButton(
                              onPressed: () => _signOut(context),
                              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                              child: const Text('Sign out'),
                            )
                          : null,
                    ),
                  ),
                  Expanded(
                    child: ProfileForm(
                      saveLabel: 'Save and continue',
                      header: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: DsCard(
                          tinted: true,
                          borderColor: AppTheme.tint,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.health_and_safety_outlined, size: 22, color: AppTheme.primary),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  isGoogleUser ? 'One more step: who to call in an emergency.' : 'Who to call in an emergency.',
                                  style: AppText.body,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      onSaved: () => Navigator.of(context).pop(true),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
