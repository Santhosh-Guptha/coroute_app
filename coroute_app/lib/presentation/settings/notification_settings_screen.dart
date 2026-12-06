import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/notification_prefs_service.dart';
import '../../data/services/push_service.dart';
import '../../domain/notify/notification_categories.dart';
import '../feed/feed_entry.dart' show CommunityNoticesRow; // v3.62 community feed
import '../widgets/offline_status.dart';
import '../onboarding_settings_v362/os_widgets_v362.dart';

// v3.62 wave 6: the Set_Notifications layout shares this State (same switches and calls).
part 'notification_settings_v362.dart';

/// v3.64 Settings > Notifications: one switch per category (Safety alerts locked on), quiet hours, and a prompt
/// when Android notifications are off for CoRoute. The gateway applies the choices to every push
/// (src/notification_prefs.js); inside quiet hours pushes arrive without sound, except time-critical ones.
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  static const String title = 'Notifications';

  /// v3.62 alerts vs notifications: the screen's own header says what it is (the inbox is "Notifications").
  static const String headerTitle = 'Notification settings';

  static Future<void> open(BuildContext context) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const NotificationSettingsScreen()));

  @override
  State<NotificationSettingsScreen> createState() => _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen> with WidgetsBindingObserver {
  bool? _permitted;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    context.read<NotificationPrefsService?>()?.load();
    _checkPermission();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkPermission(); // back from Android settings
  }

  Future<void> _checkPermission() async {
    try {
      final ok = (await Permission.notification.status).isGranted;
      if (mounted) setState(() => _permitted = ok);
    } catch (_) {/* no plugin in tests */}
  }

  Future<void> _turnOn() async {
    try {
      final r = await Permission.notification.request();
      if (!r.isGranted) await openAppSettings();
    } catch (_) {}
    await _checkPermission();
  }

  Future<void> _pickTime(QuietHours q, {required bool start}) async {
    final cur = QuietHours.minutesOf(start ? q.start : q.end);
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60));
    if (t == null || !mounted) return;
    final v = QuietHours.format(t.hour * 60 + t.minute);
    await context.read<NotificationPrefsService>().setQuiet(start ? q.copyWith(start: v) : q.copyWith(end: v));
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<NotificationPrefsService?>();
    final push = context.watch<PushService?>();
    final prefs = svc?.prefs ?? const NotificationPrefsModel();
    final q = prefs.quiet;
    // v3.62 wave 6 (board Set_Notifications): the new look while redesignV362 is on; the body below is unchanged.
    if (osV362On(context)) return _buildV362(context, svc, push, prefs, q);
    return Scaffold(
      appBar: AppBar(title: const Text(NotificationSettingsScreen.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: Space.s8),
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: Space.s16),
              child: PendingChangesNote(prefix: '/me/'),
            ),
            if (_permitted == false)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.s16, Space.s8, Space.s16, Space.s8),
                child: Card(
                  key: const ValueKey('notif_permission_card'),
                  color: AppTheme.hyperAmber.withValues(alpha: 0.15),
                  child: Padding(
                    padding: const EdgeInsets.all(Space.s16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Notifications are off for CoRoute', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: Space.s8),
                      const Text('Turn them on so ride invites, Ride started, regroup calls and SOS alerts from your group reach you when the app is closed.'),
                      const SizedBox(height: Space.s12),
                      FilledButton(onPressed: _turnOn, child: const Text('Turn on notifications')),
                    ]),
                  ),
                ),
              ),
            if (svc?.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.s16, vertical: Space.s4),
                child: Text(svc!.error!, style: TextStyle(color: AppTheme.textMuted)),
              ),
            _header(context, 'What to send me'),
            for (final c in NotificationCategories.all)
              SwitchListTile(
                key: ValueKey('notif_cat_${c.id}'),
                secondary: Icon(_iconOf(c.id), color: c.locked ? AppTheme.laserRed : AppTheme.primary),
                title: Text(c.title),
                subtitle: Text(c.locked ? '${c.subtitle} Cannot be turned off.' : c.subtitle),
                value: prefs.isOn(c.id),
                onChanged: c.locked || svc == null
                    ? null
                    : (on) {
                        svc.setCategory(c.id, on);
                        // The admin "News and updates" switch follows the Updates category (also dropped on the phone).
                        if (c.id == 'updates' && push != null && push.available) push.setNewsEnabled(on);
                      },
              ),
            _header(context, 'Quiet hours'),
            SwitchListTile(
              key: const ValueKey('notif_quiet_on'),
              secondary: const Icon(Icons.bedtime_outlined),
              title: const Text('Quiet hours'),
              subtitle: const Text('No sound or vibration. Safety alerts, Ride started, regroup and security alerts still ring.'),
              value: q.on,
              onChanged: svc == null ? null : (on) => svc.setQuiet(q.copyWith(on: on)),
            ),
            if (q.on) ...[
              ListTile(
                key: const ValueKey('notif_quiet_start'),
                leading: const SizedBox(width: 24),
                title: const Text('From'),
                trailing: Text(q.start, style: Theme.of(context).textTheme.titleMedium),
                onTap: svc == null ? null : () => _pickTime(q, start: true),
              ),
              ListTile(
                key: const ValueKey('notif_quiet_end'),
                leading: const SizedBox(width: 24),
                title: const Text('Until'),
                trailing: Text(q.end, style: Theme.of(context).textTheme.titleMedium),
                onTap: svc == null ? null : () => _pickTime(q, start: false),
              ),
            ],
            // v3.62 community feed: notices a day and per-community levels (hidden while `communityFeed` is off).
            const CommunityNoticesRow(),
            Padding(
              padding: const EdgeInsets.all(Space.s16),
              child: Text(
                'Notifications never show your location, phone number or medical details. Each kind also has its own '
                'channel in Android settings.',
                style: TextStyle(color: AppTheme.textMuted),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s16),
              child: OutlinedButton.icon(
                key: const ValueKey('notif_android_settings'),
                onPressed: () => openAppSettings(),
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Android notification settings'),
              ),
            ),
            const SizedBox(height: Space.s24),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(Space.s16, Space.s16, Space.s16, Space.s4),
        child: Text(text, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: AppTheme.textMuted)),
      );

  static IconData _iconOf(String id) {
    switch (id) {
      case 'safety':
        return Icons.sos_rounded;
      case 'rides':
        return Icons.two_wheeler_rounded;
      case 'messages':
        return Icons.chat_bubble_outline_rounded;
      case 'social':
        return Icons.group_outlined;
      case 'community':
        return Icons.groups_rounded;
      case 'reviews':
        return Icons.star_outline_rounded;
      case 'account':
        return Icons.shield_outlined;
      case 'plan':
        return Icons.card_membership_rounded;
      default:
        return Icons.campaign_outlined;
    }
  }
}
