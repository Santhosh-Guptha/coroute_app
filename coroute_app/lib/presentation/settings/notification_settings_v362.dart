part of 'notification_settings_screen.dart';

// v3.62 wave 6 Set_Notifications (switch `redesignV362`): look only. The same category switches (Safety alerts locked
// on, with "Cannot be turned off."), the same quiet hours, the same Android permission card and the same keys and
// calls as the v3.64 screen. The board's Sound / Silent / Off per kind is not built: the gateway stores on / off only.
// v3.62 alerts vs notifications (owner, 4 Dec): a small header ("Notification settings") instead of the hero, the
// "off" card kept, and the same switches grouped. Ride alerts during a ride are not set here (they always ring).
extension _NotificationSettingsV362 on _NotificationSettingsScreenState {
  /// The switch groups, in order; every category is in exactly one (test/notification_center_v362_test.dart).
  static const List<(String, List<String>)> groups = [
    ('Safety', ['safety']),
    ('Rides and messages', ['rides', 'messages']),
    ('Friends and clubs', ['social', 'community', 'reviews']),
    ('Account and news', ['account', 'plan', 'updates']),
  ];

  Widget _buildV362(BuildContext context, NotificationPrefsService? svc, PushService? push, NotificationPrefsModel prefs, QuietHours q) {
    Widget card(List<Widget> rows) => DsCard(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var n = 0; n < rows.length; n++) ...[if (n > 0) Divider(height: 1, color: AppTheme.border), rows[n]],
          ]),
        );
    Widget head(String t) => Padding(
          padding: const EdgeInsets.only(top: Space.s24, bottom: Space.s8),
          child: Semantics(header: true, child: DsSectionHeader(t)),
        );
    return Scaffold(
      key: const Key('notif_v362'),
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ContentWidth(
          maxWidth: 640,
          child: ListView(
            padding: dsScreenPadding,
            children: [
              DsScreenHeader(
                title: NotificationSettingsScreen.headerTitle,
                subtitle: osT('v362.set.pings.sub'),
                onBack: () => Navigator.maybePop(context),
              ),
              const SizedBox(height: Space.s8),
              const PendingChangesNote(prefix: '/me/'),
              if (_permitted == false) ...[
                const SizedBox(height: Space.s12),
                DsCard(
                  key: const ValueKey('notif_permission_card'),
                  warning: true,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('Notifications are off for CoRoute', style: AppText.title.copyWith(color: AppTheme.warnText)),
                    const SizedBox(height: Space.s8),
                    Text('Turn them on so ride invites, Ride started, regroup calls and SOS alerts from your group reach you when the app is closed.', style: AppText.body),
                    const SizedBox(height: Space.s12),
                    DsButton(label: 'Turn on notifications', height: 48, onPressed: _turnOn),
                  ]),
                ),
              ],
              if (svc?.error != null) Padding(padding: const EdgeInsets.only(top: Space.s8), child: Text(svc!.error!, style: AppText.caption)),
              for (final g in groups) ...[
                head(g.$1),
                card([
                  for (final id in g.$2)
                    if (NotificationCategories.byId(id) case final c?)
                      SwitchListTile(
                        key: ValueKey('notif_cat_${c.id}'),
                        secondary: Icon(_NotificationSettingsScreenState._iconOf(c.id), color: c.locked ? AppTheme.sos : AppTheme.accentText),
                        title: Text(c.title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                        subtitle: Text(c.locked ? '${c.subtitle} Cannot be turned off.' : c.subtitle, style: AppText.caption),
                        value: prefs.isOn(c.id),
                        onChanged: c.locked || svc == null
                            ? null
                            : (on) {
                                svc.setCategory(c.id, on);
                                // The admin "News and updates" switch follows the Updates category (also dropped on the phone).
                                if (c.id == 'updates' && push != null && push.available) push.setNewsEnabled(on);
                              },
                      ),
                ]),
              ],
              head('Quiet hours'),
              card([
                SwitchListTile(
                  key: const ValueKey('notif_quiet_on'),
                  secondary: Icon(Icons.bedtime_outlined, color: AppTheme.accentText),
                  title: Text('Quiet hours', style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  subtitle: Text('No sound or vibration. Safety alerts, Ride started, regroup and security alerts still ring.', style: AppText.caption),
                  value: q.on,
                  onChanged: svc == null ? null : (on) => svc.setQuiet(q.copyWith(on: on)),
                ),
                if (q.on) ...[
                  ListTile(
                    key: const ValueKey('notif_quiet_start'),
                    leading: const SizedBox(width: 24),
                    title: const Text('From'),
                    trailing: Text(q.start, style: AppText.title),
                    onTap: svc == null ? null : () => _pickTime(q, start: true),
                  ),
                  ListTile(
                    key: const ValueKey('notif_quiet_end'),
                    leading: const SizedBox(width: 24),
                    title: const Text('Until'),
                    trailing: Text(q.end, style: AppText.title),
                    onTap: svc == null ? null : () => _pickTime(q, start: false),
                  ),
                ],
              ]),
              // v3.62 community feed: notices a day and per-community levels (hidden while `communityFeed` is off).
              const CommunityNoticesRow(),
              const SizedBox(height: Space.s16),
              Text(
                'Alerts during a ride (SOS, crash, stopped or separated riders) show in the ride and always ring. Everything '
                'else lands in Notifications on Home.',
                style: AppText.caption,
              ),
              const SizedBox(height: Space.s8),
              Text(
                'Notifications never show your location, phone number or medical details. Each kind also has its own '
                'channel in Android settings.',
                style: AppText.caption,
              ),
              const SizedBox(height: Space.s12),
              DsButton(
                key: const ValueKey('notif_android_settings'),
                label: 'Android notification settings',
                icon: Icons.open_in_new_rounded,
                tone: DsButtonTone.outline,
                height: 48,
                onPressed: () => openAppSettings(),
              ),
              const SizedBox(height: Space.s24),
            ],
          ),
        ),
      ),
    );
  }
}
