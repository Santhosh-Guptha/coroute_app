import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/auth_service.dart';
import '../../data/services/convoy_service.dart';
import '../../data/services/feature_flags_service.dart';
import '../../data/services/permissions_service.dart';
import '../../data/services/safety_native.dart';
import '../../data/services/settings_service.dart';
import '../account/edit_profile_screen.dart';
import '../checklist/pre_ride_checklist_screen.dart';
import '../diagnostics/pre_ride_phone_check_screen.dart';
import '../home_trips_v362/ht_widgets_v362.dart' show htV362On;
import '../ride/network_consent_sheet.dart';
import '../safety/oem_battery_guide.dart';
import '../safety/safety_settings_sheet.dart';

/// One automatic check on the pre-ride checklist (read once when the sheet opens).
class AutoCheck {
  final String key;
  final String title;
  final String okText;
  final String problemText;
  final bool ok;

  /// Info only: shown, but never amber (for example the microphone).
  final bool infoOnly;

  /// What "Fix" opens: a permission key of [PermissionsService], 'profile', 'oemGuide', or null (no fix button).
  final String? fix;

  const AutoCheck({
    required this.key,
    required this.title,
    required this.okText,
    required this.problemText,
    required this.ok,
    this.infoOnly = false,
    this.fix,
  });

  AutoCheck withOk(bool value) =>
      AutoCheck(key: key, title: title, okText: okText, problemText: problemText, ok: value, infoOnly: infoOnly, fix: fix);
}

/// Pre-ride checklist logic (no UI): the 24-hour skip and the automatic checks.
class PreRideChecklist {
  PreRideChecklist._();

  /// Things to tick by hand. Local only: never sent anywhere, reset for every ride.
  static const List<String> manualItems = [
    'Fuel tank filled',
    'Helmet and riding gear',
    'Licence, RC, insurance and PUC',
    'Phone mount and charger',
    'First-aid kit',
  ];

  static Future<bool> skipActive({int? nowMs}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final until = prefs.getInt(AppConstants.keyChecklistSkipUntil) ?? 0;
      return until > (nowMs ?? DateTime.now().millisecondsSinceEpoch);
    } catch (_) {
      return false;
    }
  }

  static Future<void> skipFor24Hours({int? nowMs}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
      await prefs.setInt(AppConstants.keyChecklistSkipUntil, now + AppConstants.checklistSkipFor.inMilliseconds);
    } catch (_) {}
  }

  /// Builds the automatic checks from what the phone already knows (no network, no GPS).
  static List<AutoCheck> checksFrom({
    required List<PermissionItem> permissions,
    int? batteryLevel,
    bool isCharging = false,
    bool? hasEmergencyContact,
    String? manufacturer,
    String? brand,
    bool oemGuideSeen = true,
  }) {
    PermissionItem? perm(String key) {
      for (final p in permissions) {
        if (p.key == key) return p;
      }
      return null;
    }

    final always = perm('locationAlways');
    final notif = perm('notification');
    final battery = perm('battery');
    final mic = perm('microphone');
    final fullScreen = perm('fullScreen');
    final mfg = (manufacturer ?? '').trim();
    final subBrand = (brand ?? '').trim();
    return [
      if (always != null)
        AutoCheck(
          key: 'locationAlways',
          title: 'Location "Allow all the time"',
          okText: 'Your group sees you with the screen off.',
          problemText: 'Without it your position stops when the screen is off.',
          ok: always.granted,
          fix: 'locationAlways',
        ),
      if (notif != null)
        AutoCheck(
          key: 'notification',
          title: 'Notifications',
          okText: 'SOS and group alerts can reach you.',
          problemText: 'You would not see SOS or group alerts.',
          ok: notif.granted,
          fix: 'notification',
        ),
      if (batteryLevel != null)
        AutoCheck(
          key: 'batteryLevel',
          title: 'Battery $batteryLevel%${isCharging ? ', charging' : ''}',
          okText: 'Enough for the ride.',
          problemText: 'Charge the phone or bring a power bank.',
          ok: isCharging || batteryLevel >= AppConstants.lowBatteryPercent,
        ),
      if (battery != null)
        AutoCheck(
          key: 'battery',
          title: 'Unrestricted battery use',
          okText: 'The phone will not close CoRoute on a long ride.',
          problemText: 'Some phones close CoRoute in the background without it.',
          ok: battery.granted,
          fix: 'battery',
        ),
      if (fullScreen != null)
        AutoCheck(
          key: 'fullScreen',
          title: 'Alarm on lock screen',
          okText: 'A crash alarm shows over the lock screen.',
          problemText: 'Allow it so you can stop a crash alarm without unlocking the phone.',
          ok: fullScreen.granted,
          fix: 'fullScreen',
        ),
      if ((mfg.isNotEmpty || subBrand.isNotEmpty) && !oemGuideSeen)
        AutoCheck(
          key: 'oemGuide',
          title: OemBatteryGuide.rowTitle(mfg, brand: subBrand),
          okText: 'You have seen the steps.',
          problemText: 'Some phones close CoRoute during a ride. See the steps that stop it.',
          ok: false,
          fix: 'oemGuide',
        ),
      if (hasEmergencyContact != null)
        AutoCheck(
          key: 'emergencyContact',
          title: 'Emergency contact',
          okText: 'Saved in your profile.',
          problemText: 'Add one so the SOS screen can call or text them.',
          ok: hasEmergencyContact,
          fix: 'profile',
        ),
      if (mic != null)
        AutoCheck(
          key: 'microphone',
          title: 'Microphone',
          okText: 'The intercom can be used.',
          problemText: 'Needed only if you want to talk on the intercom.',
          ok: mic.granted,
          infoOnly: true,
          fix: 'microphone',
        ),
    ];
  }
}

/// Shown before creating or joining a ride. It never blocks: "Start the ride" always works;
/// items that need attention are amber with a "Fix" button. The first line (3.16, item 9)
/// reminds about helmet, licence and documents. Crash detection shows its state; when it
/// is off it can be turned on here (turning it off is only in Settings, which asks first).
class PreRideChecklistSheet extends StatefulWidget {
  final List<AutoCheck> checks;

  static const String documentsLine = 'Helmet on, licence and documents with you?';

  /// Shown under the crash detection title when it is off.
  static const String crashOffLine = 'Off. If you crash, nobody is alerted. Turn it on for this ride.';

  /// Asks for a permission (tests pass a fake); defaults to [PermissionsService.request].
  final Future<bool> Function(String key)? requestPermission;
  const PreRideChecklistSheet({super.key, required this.checks, this.requestPermission});

  /// Opens the checklist unless it was skipped in the last 24 hours. Returns true to continue,
  /// false when the rider closed it without starting. Before it, once, the
  /// "Riders helping riders" explanation ([NetworkConsentSheet], also when
  /// the checklist itself is skipped).
  static Future<bool> show(BuildContext context) async {
    await NetworkConsentSheet.maybeShow(context);
    if (!context.mounted) return true;
    if (await PreRideChecklist.skipActive()) return true;
    if (!context.mounted) return true;
    final convoys = Provider.of<ConvoyService?>(context, listen: false);
    final auth = Provider.of<AuthService?>(context, listen: false);
    final settings = Provider.of<SettingsService?>(context, listen: false);
    List<PermissionItem> permissions = const [];
    var manufacturer = '';
    var brand = '';
    try {
      permissions = await PermissionsService.status();
      final info = await SafetyNative.deviceInfo();
      manufacturer = info.manufacturer;
      brand = info.brand;
    } catch (_) {}
    if (!context.mounted) return true;
    final checks = PreRideChecklist.checksFrom(
      permissions: permissions,
      batteryLevel: convoys?.currentBatteryLevel,
      isCharging: convoys?.isCharging ?? false,
      hasEmergencyContact: auth == null ? null : (auth.emergencyContact ?? '').trim().isNotEmpty,
      manufacturer: manufacturer,
      brand: brand,
      oemGuideSeen: settings?.oemGuideSeen ?? true,
    );
    if (FeatureFlagsService.on('declutterMerge')) {
      final result = await PreRideChecklistScreen.open(
        context,
        beforeRide: true,
        userKey: auth?.currentUserId ?? '',
        initialAutoChecks: checks,
      );
      return result ?? false;
    }
    final result = await showAppSheet<bool>(
      context,
      isScrollControlled: true,
      builder: (_) => PreRideChecklistSheet(checks: checks),
    );
    return result ?? false;
  }

  @override
  State<PreRideChecklistSheet> createState() => _PreRideChecklistSheetState();
}

class _PreRideChecklistSheetState extends State<PreRideChecklistSheet> with WidgetsBindingObserver {
  late List<AutoCheck> _checks;
  final Set<int> _ticked = {};
  bool _skip24h = false;

  Future<bool> _request(String key) => (widget.requestPermission ?? PermissionsService.request)(key);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checks = List.of(widget.checks);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // User returned from Android permission settings or a system dialog:
      // immediately re-check actual permission state from the OS.
      _recheckAllPermissions();
    }
  }

  Future<void> _recheckAllPermissions() async {
    try {
      final permissions = await PermissionsService.status();
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _checks.length; i++) {
          final c = _checks[i];
          final fix = c.fix;
          if (fix != null && fix != 'profile' && fix != 'oemGuide') {
            for (final p in permissions) {
              if (p.key == fix) {
                _checks[i] = c.withOk(p.granted);
                break;
              }
            }
          }
        }
      });
    } catch (_) {}
  }

  Future<void> _fix(int index) async {
    final c = _checks[index];
    final fix = c.fix;
    if (fix == null) return;
    bool ok;
    if (fix == 'profile') {
      await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const EditProfileScreen()));
      if (!mounted) return;
      final auth = Provider.of<AuthService?>(context, listen: false);
      ok = (auth?.emergencyContact ?? '').trim().isNotEmpty;
    } else if (fix == 'oemGuide') {
      await OemBatteryGuide.show(context);
      ok = true;
    } else {
      await _request(fix);
      // Immediately re-check actual permission state from OS; never assume granted
      ok = await PermissionsService.isPermissionGranted(fix);
    }
    if (!mounted) return;
    setState(() => _checks[index] = c.withOk(ok));
  }

  /// The full phone check (about 10 s: GPS fix, sensors, sound, battery, SOS reach). Optional.
  Future<void> _openPhoneCheck() async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const PreRidePhoneCheckScreen(autoRun: true)),
    );
  }

  Future<void> _start() async {
    if (_skip24h) await PreRideChecklist.skipFor24Hours();
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;
    if (htV362On(context)) return _buildV362(maxHeight);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppSheetHeader(title: 'Before you ride', subtitle: 'A quick check. Nothing here is sent anywhere.'),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: Space.s4, bottom: Space.s8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(12)),
                        child: Icon(Icons.sports_motorsports_rounded, size: 20, color: AppTheme.accentText),
                      ),
                      const SizedBox(width: Space.s12),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 7),
                          child: Text(PreRideChecklistSheet.documentsLine, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ),
                for (var i = 0; i < _checks.length; i++) _autoRow(i),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.phonelink_setup_rounded, size: 18),
                    label: const Text('Full phone check (GPS, sensors, sound)'),
                    onPressed: _openPhoneCheck,
                  ),
                ),
                ..._safetyRows(),
                const Divider(),
                for (var i = 0; i < PreRideChecklist.manualItems.length; i++)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _ticked.contains(i),
                    activeColor: AppTheme.brand,
                    checkboxShape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(6))),
                    side: BorderSide(color: AppTheme.border2, width: 2),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(PreRideChecklist.manualItems[i], style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        _ticked.add(i);
                      } else {
                        _ticked.remove(i);
                      }
                    }),
                  ),
                const Divider(),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _skip24h,
                  activeColor: AppTheme.brand,
                  checkboxShape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(6))),
                  side: BorderSide(color: AppTheme.border2, width: 2),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text('Do not show for 24 hours', style: AppText.body.copyWith(color: AppTheme.text2)),
                  onChanged: (v) => setState(() => _skip24h = v == true),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.s12),
          DsButton(label: 'Start the ride', icon: Icons.play_arrow_rounded, onPressed: _start),
        ],
      ),
    );
  }

  /// v3.62 wave 3 Trips_StartCheck ("Before you ride"): a layout restyle only. Every text is the same, word for word
  /// (the same constants), the same checks, fixes, ticks, 24-hour skip and Start. No slang and no points here.
  Widget _buildV362(double maxHeight) {
    Widget group(List<Widget> children, {Key? key}) => Padding(
          padding: const EdgeInsets.only(bottom: Space.s12),
          child: DsCard(key: key, padding: const EdgeInsets.symmetric(horizontal: Space.s12, vertical: Space.s4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
        );
    CheckboxListTile tick({required bool value, required String text, required ValueChanged<bool?> onChanged, bool muted = false}) => CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: value,
          activeColor: AppTheme.brand,
          checkboxShape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(6))),
          side: BorderSide(color: AppTheme.border2, width: 2),
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(text, style: muted ? AppText.body.copyWith(color: AppTheme.text2) : AppText.body.copyWith(fontWeight: FontWeight.w700)),
          onChanged: onChanged,
        );
    final safety = _safetyRows();
    return ConstrainedBox(
      key: const Key('start_check_v362'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppSheetHeader(title: 'Before you ride', subtitle: 'A quick check. Nothing here is sent anywhere.'),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(top: Space.s4),
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: Space.s12),
                  padding: const EdgeInsets.all(Space.s12),
                  decoration: BoxDecoration(color: AppTheme.tint, borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    Icon(Icons.sports_motorsports_rounded, size: 28, color: AppTheme.accentText),
                    const SizedBox(width: Space.s12),
                    Expanded(child: Text(PreRideChecklistSheet.documentsLine, maxLines: 3, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
                  ]),
                ),
                group([for (var i = 0; i < _checks.length; i++) _autoRowV362(i, last: i == _checks.length - 1)], key: const Key('start_check_auto')),
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s12),
                  child: OutlinedButton.icon(
                    key: const Key('start_check_phone'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    icon: const Icon(Icons.phonelink_setup_rounded, size: 18),
                    label: const Text('Full phone check (GPS, sensors, sound)'),
                    onPressed: _openPhoneCheck,
                  ),
                ),
                // The crash detection rows, unchanged (the divider before them is dropped inside the card).
                if (safety.isNotEmpty) group(safety.skip(1).toList(), key: const Key('start_check_safety')),
                group([
                  for (var i = 0; i < PreRideChecklist.manualItems.length; i++)
                    tick(
                      value: _ticked.contains(i),
                      text: PreRideChecklist.manualItems[i],
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          _ticked.add(i);
                        } else {
                          _ticked.remove(i);
                        }
                      }),
                    ),
                ], key: const Key('start_check_manual')),
                tick(value: _skip24h, text: 'Do not show for 24 hours', muted: true, onChanged: (v) => setState(() => _skip24h = v == true)),
              ],
            ),
          ),
          const SizedBox(height: Space.s12),
          DsButton(label: 'Start the ride', icon: Icons.play_arrow_rounded, onPressed: _start),
        ],
      ),
    );
  }

  /// v3.62 one automatic check: the same title, lines and fix as [_autoRow], with a 48 dp "Fix it" button.
  Widget _autoRowV362(int i, {bool last = false}) {
    final c = _checks[i];
    final attention = !c.ok && !c.infoOnly;
    final color = c.ok ? AppTheme.accentText : (attention ? AppTheme.warnText : AppTheme.muted);
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: AppTheme.border))),
      child: Row(
        children: [
          Icon(c.ok ? Icons.check_circle_rounded : (attention ? Icons.error_outline_rounded : Icons.info_outline_rounded), size: 24, color: color),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 1),
                Text(c.ok ? c.okText : c.problemText, style: AppText.caption.copyWith(color: attention ? AppTheme.warnText : AppTheme.muted)),
              ],
            ),
          ),
          if (!c.ok && c.fix != null) ...[
            const SizedBox(width: Space.s8),
            FilledButton(
              key: ValueKey('start_check_fix_$i'),
              style: FilledButton.styleFrom(backgroundColor: AppTheme.brand, foregroundColor: Colors.white, minimumSize: const Size(64, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              onPressed: () => _fix(i),
              child: const Text('Fix it', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ],
      ),
    );
  }

  /// Crash detection at a glance (shown when the settings service is available): on, or
  /// off with a "Turn on" button. Turning it off and emergency texts are in Settings.
  List<Widget> _safetyRows() {
    final s = Provider.of<SettingsService?>(context);
    if (s == null) return const [];
    final on = s.crashDetection;
    return [
      const Divider(),
      Padding(
        padding: const EdgeInsets.only(top: Space.s12, bottom: Space.s4),
        child: Semantics(header: true, child: Text('Ride safety', style: AppText.overline)),
      ),
      Container(
        key: const ValueKey('checklist_crash'),
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(vertical: Space.s8),
        child: Row(
          children: [
            Icon(on ? Icons.check_circle_rounded : Icons.car_crash_rounded, size: 22, color: on ? AppTheme.accentText : AppTheme.warnText),
            const SizedBox(width: Space.s12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(SafetyTexts.crashTitle, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                  Text(
                    on ? SafetyTexts.crashExplain : PreRideChecklistSheet.crashOffLine,
                    style: AppText.caption.copyWith(color: on ? null : AppTheme.warnText),
                  ),
                ],
              ),
            ),
            if (!on) ...[
              const SizedBox(width: Space.s8),
              TextButton(
                key: const ValueKey('checklist_crash_on'),
                onPressed: () => s.setCrashDetection(true),
                child: const Text('Turn on'),
              ),
            ],
          ],
        ),
      ),
    ];
  }

  /// One automatic check as a canvas list row: a 36 px status tile (teal when
  /// fine, amber when it needs attention), title, one line, and a "Fix" pill.
  Widget _autoRow(int i) {
    final c = _checks[i];
    final attention = !c.ok && !c.infoOnly;
    final color = c.ok ? AppTheme.accentText : (attention ? AppTheme.warnText : AppTheme.muted);
    final tile = c.ok ? AppTheme.tint : (attention ? AppTheme.warnTint : AppTheme.soft);
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppTheme.border))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: tile, borderRadius: BorderRadius.circular(12)),
            child: Icon(c.ok ? Icons.check_circle_rounded : (attention ? Icons.error_outline_rounded : Icons.info_outline_rounded), size: 20, color: color),
          ),
          const SizedBox(width: Space.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 1),
                Text(c.ok ? c.okText : c.problemText, style: AppText.caption.copyWith(color: attention ? AppTheme.warnText : AppTheme.muted)),
              ],
            ),
          ),
          if (!c.ok && c.fix != null) ...[
            const SizedBox(width: Space.s8),
            SizedBox(
              height: 40,
              child: Material(
                color: AppTheme.brand,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _fix(i),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: Center(
                      child: Text(
                        'Fix it',
                        style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
