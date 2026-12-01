import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/ui/ui.dart';
import '../../data/services/safety_native.dart';
import '../../data/services/settings_service.dart';
import '../../domain/diagnostics/device_compatibility.dart';

/// Phone brands with their own battery killers.
enum OemBrand { xiaomi, samsung, oneplus, oppo, vivo, huawei, motorola, transsion, generic }

/// One-time guide: the brand's settings that stop it from closing CoRoute
/// during a ride (autostart, background battery use). "Open settings" tries the
/// brand's page and falls back to CoRoute's app settings.
class OemBatteryGuide extends StatelessWidget {
  final OemBrand brand;
  const OemBatteryGuide({super.key, required this.brand});

  static OemBrand brandFor(String manufacturer, {String? brand}) {
    switch (CanonicalOem.resolve(manufacturer: manufacturer, brand: brand)) {
      case CanonicalOem.xiaomi:
        return OemBrand.xiaomi;
      case CanonicalOem.samsung:
        return OemBrand.samsung;
      case CanonicalOem.oneplus:
        return OemBrand.oneplus;
      case CanonicalOem.oppo:
        return OemBrand.oppo;
      case CanonicalOem.vivo:
        return OemBrand.vivo;
      case CanonicalOem.huawei:
        return OemBrand.huawei;
      case CanonicalOem.motorola:
        return OemBrand.motorola;
      case CanonicalOem.transsion:
        return OemBrand.transsion;
      default:
        return OemBrand.generic;
    }
  }

  static String brandLabel(OemBrand b) {
    switch (b) {
      case OemBrand.xiaomi:
        return 'Xiaomi, Redmi or POCO';
      case OemBrand.samsung:
        return 'Samsung';
      case OemBrand.oneplus:
        return 'OnePlus';
      case OemBrand.oppo:
        return 'Oppo or Realme';
      case OemBrand.vivo:
        return 'Vivo or iQOO';
      case OemBrand.huawei:
        return 'Huawei or Honor';
      case OemBrand.motorola:
        return 'Motorola';
      case OemBrand.transsion:
        return 'Tecno, Infinix or itel';
      case OemBrand.generic:
        return 'your phone';
    }
  }

  /// Short name for the checklist row: "Battery settings for Samsung".
  static String rowTitle(String manufacturer, {String? brand}) {
    final b = brandFor(manufacturer, brand: brand);
    if (b == OemBrand.generic) return 'Battery settings for your phone';
    final name = (manufacturer.trim().isNotEmpty ? manufacturer : (brand ?? '')).trim();
    return 'Battery settings for ${name.isEmpty ? brandLabel(b) : _capitalise(name)}';
  }

  static String _capitalise(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static List<String> stepsFor(OemBrand b) {
    switch (b) {
      case OemBrand.xiaomi:
        return const [
          'Tap Open settings. In Autostart, turn CoRoute on.',
          'Go to Settings > Apps > Manage apps > CoRoute > Battery saver and choose No restrictions.',
          'In the recent apps screen, press and hold CoRoute and tap the lock so it is not cleared.',
        ];
      case OemBrand.samsung:
        // v3.64 field report: riders on Samsung phones stopped sharing their position in the background.
        return const [
          'Go to Settings > Apps > CoRoute > Battery and choose Unrestricted.',
          'Go to Settings > Battery > Background usage limits: remove CoRoute from Sleeping apps and Deep sleeping apps, then add it to Never sleeping apps.',
          'In the same screen, turn off Put unused apps to sleep.',
          'In the recent apps screen, tap the CoRoute icon and choose Keep open, so Close all does not close it.',
          'During a ride, do not swipe CoRoute away from the recent apps screen: that stops your position for the group.',
        ];
      case OemBrand.oneplus:
        return const [
          'Go to Settings > Apps > CoRoute > Battery usage and allow background activity.',
          'Turn on Auto launch for CoRoute if your phone has it.',
          'In the recent apps screen, lock CoRoute so it is not cleared.',
        ];
      case OemBrand.oppo:
        return const [
          'Go to Settings > Apps > App management > CoRoute > Battery usage.',
          'Turn on Allow background activity and Allow auto launch.',
          'In the recent apps screen, lock CoRoute so it is not cleared.',
        ];
      case OemBrand.vivo:
        return const [
          'Go to Settings > Battery > Background power consumption management and allow CoRoute.',
          'Tap Open settings and turn on Autostart for CoRoute.',
        ];
      case OemBrand.huawei:
        return const [
          'Go to Settings > Battery > App launch and find CoRoute.',
          'Turn off Manage automatically, then turn on Auto-launch, Secondary launch and Run in background.',
        ];
      case OemBrand.motorola:
        return const [
          'Go to Settings > Apps > CoRoute > Battery and choose Unrestricted.',
          'During a ride, do not swipe CoRoute away from the recent apps screen: that stops your position for the group.',
        ];
      case OemBrand.transsion:
        return const [
          'Open Phone Master (or Battery Lab) > Auto-start management and allow CoRoute.',
          'Go to Settings > Apps > CoRoute > Battery and choose Unrestricted.',
          'In recent apps, lock CoRoute so cleaning memory does not close your ride.',
        ];
      case OemBrand.generic:
        return const [
          'Go to Settings > Apps > CoRoute > Battery and choose Unrestricted or Not optimised.',
          'If your phone has an Autostart or App launch list, allow CoRoute there.',
          'During a ride, do not swipe CoRoute away from the recent apps screen: that stops your position for the group.',
        ];
    }
  }

  /// Opens the guide for this phone's brand and marks it as seen.
  static Future<void> show(BuildContext context, {String? manufacturer, String? brand}) async {
    final info = manufacturer == null ? await SafetyNative.deviceInfo() : null;
    final m = manufacturer ?? info?.manufacturer ?? '';
    final b = brand ?? info?.brand ?? '';
    if (!context.mounted) return;
    final settings = Provider.of<SettingsService?>(context, listen: false);
    await showAppSheet<void>(
      context,
      isScrollControlled: true,
      title: 'Keep CoRoute running',
      builder: (_) => OemBatteryGuide(brand: brandFor(m, brand: b)),
    );
    await settings?.markOemGuideSeen();
  }

  @override
  Widget build(BuildContext context) {
    final steps = stepsFor(brand);
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Some phones close apps in the background to save battery. Then your group stops seeing you and crash detection stops. '
            'On ${brandLabel(brand)}:',
            style: AppText.body.copyWith(color: AppTheme.text2),
          ),
          const SizedBox(height: 18),
          DsCard(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < steps.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: AppTheme.tint, shape: BoxShape.circle),
                          child: Text('${i + 1}', style: AppText.label.copyWith(color: AppTheme.accentText, fontWeight: FontWeight.w800)),
                        ),
                        const SizedBox(width: Space.s12),
                        Expanded(child: Text(steps[i], style: AppText.body)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          DsButton(
            label: 'Open settings',
            icon: Icons.settings_outlined,
            onPressed: () async {
              final ok = await SafetyNative.openOemBatterySettings();
              if (!ok && context.mounted) {
                ScaffoldMessenger.maybeOf(context)
                  ?..clearSnackBars()
                  ..showSnackBar(
                    const SnackBar(content: Text('Open your phone settings and follow the steps above.')),
                  );
              }
            },
          ),
          const SizedBox(height: Space.s8),
          TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
