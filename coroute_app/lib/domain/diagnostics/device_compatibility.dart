import 'dart:convert';

/// Canonical Android/mobile OEM families, baseline mobile requirements, model-specific
/// compatibility rule matching/validation, and safe local/remote overrides.
///
/// Pure Dart (no Flutter imports) so rules are shared across diagnostics, safety services,
/// pre-ride checks, and admin rule authoring with exhaustive unit tests.
class CanonicalOem {
  CanonicalOem._();

  static const String xiaomi = 'xiaomi';
  static const String samsung = 'samsung';
  static const String oneplus = 'oneplus';
  static const String oppo = 'oppo';
  static const String vivo = 'vivo';
  static const String huawei = 'huawei';
  static const String motorola = 'motorola';
  static const String transsion = 'transsion';
  static const String google = 'google';
  static const String other = 'other';

  static const Map<String, List<String>> _aliases = {
    xiaomi: ['xiaomi', 'redmi', 'poco', 'blackshark'],
    samsung: ['samsung'],
    oneplus: ['oneplus'],
    oppo: ['oppo', 'realme'],
    vivo: ['vivo', 'iqoo'],
    huawei: ['huawei', 'honor'],
    motorola: ['motorola', 'moto', 'lenovo'],
    transsion: ['tecno', 'infinix', 'itel'],
    google: ['google'],
  };

  static const Set<String> aggressiveBackgroundFamilies = {
    xiaomi,
    samsung,
    oneplus,
    oppo,
    vivo,
    huawei,
    transsion,
  };

  /// Normalizes free-form OEM/model strings into clean lowercase comparison tokens.
  static String normalizeToken(String? value) {
    if (value == null) return '';
    return value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Resolves a canonical OEM family checking both `Build.MANUFACTURER` and `Build.BRAND`
  /// so sub-brands (e.g. POCO/Redmi, iQOO, realme, HONOR, Tecno/Infinix/itel) match consistently.
  static String resolve({String? manufacturer, String? brand}) {
    final m = normalizeToken(manufacturer);
    final b = normalizeToken(brand);
    for (final entry in _aliases.entries) {
      if (entry.value.any((tok) => m.contains(tok) || b.contains(tok))) {
        return entry.key;
      }
    }
    if (m.isNotEmpty) return m;
    if (b.isNotEmpty) return b;
    return other;
  }

  static bool isAggressiveBackground({String? manufacturer, String? brand}) =>
      aggressiveBackgroundFamilies.contains(resolve(manufacturer: manufacturer, brand: brand));
}

/// Safe hardware/platform quirk overrides applicable either by server rule or locally.
class DeviceQuirk {
  DeviceQuirk._();

  static const String disableWakeUpAccel = 'disableWakeUpAccel';
  static const String relaxAccelHzThreshold = 'relaxAccelHzThreshold';
  static const String disableBleCodedPhy = 'disableBleCodedPhy';
  static const String disableBleL2cap = 'disableBleL2cap';
  static const String requireOemBatterySteps = 'requireOemBatterySteps';
  static const String preferStandardSmsComposer = 'preferStandardSmsComposer';
  static const String bypassNonCriticalWarnings = 'bypassNonCriticalWarnings';

  static const Set<String> all = {
    disableWakeUpAccel,
    relaxAccelHzThreshold,
    disableBleCodedPhy,
    disableBleL2cap,
    requireOemBatterySteps,
    preferStandardSmsComposer,
    bypassNonCriticalWarnings,
  };

  static String labelFor(String quirk) {
    switch (quirk) {
      case disableWakeUpAccel:
        return 'Use standard motion sensor mode';
      case relaxAccelHzThreshold:
        return 'Allow lower motion sampling rate';
      case disableBleCodedPhy:
        return 'Use standard Bluetooth mesh mode';
      case disableBleL2cap:
        return 'Use GATT fallback for mesh link';
      case requireOemBatterySteps:
        return 'Require manufacturer battery steps';
      case preferStandardSmsComposer:
        return 'Use standard SMS composer fallback';
      case bypassNonCriticalWarnings:
        return 'Silence non-critical hardware warnings';
      default:
        return quirk;
    }
  }
}

enum CompatAction {
  allow('allow'),
  warn('warn'),
  block('block');

  final String wire;
  const CompatAction(this.wire);

  static CompatAction fromWire(Object? raw) {
    final s = raw?.toString().trim().toLowerCase();
    switch (s) {
      case 'block':
        return CompatAction.block;
      case 'warn':
        return CompatAction.warn;
      default:
        return CompatAction.allow;
    }
  }
}

/// CoRoute baseline mobile requirements (Android 7.0+ / API 24, ABI, GPS, accelerometer).
class MobileRequirements {
  static const int minSdkFloor = 24;
  static const double minAccelHzFloor = 10.0;
  static const Set<String> supportedAndroidAbis = {'arm64-v8a', 'armeabi-v7a', 'x86_64'};

  final int minSdk;
  final double minAccelHz;
  final double recommendedAccelHz;
  final bool requireAccelerometer;
  final bool allow32BitAbi;
  final bool warnOnMissingGyro;

  const MobileRequirements({
    this.minSdk = minSdkFloor,
    this.minAccelHz = 15.0,
    this.recommendedAccelHz = 40.0,
    this.requireAccelerometer = true,
    this.allow32BitAbi = true,
    this.warnOnMissingGyro = true,
  });

  factory MobileRequirements.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const MobileRequirements();
    final rawSdk = (json['minSdk'] as num?)?.toInt() ?? minSdkFloor;
    final rawMinHz = (json['minAccelHz'] as num?)?.toDouble() ?? 15.0;
    final rawRecHz = (json['recommendedAccelHz'] as num?)?.toDouble() ?? 40.0;
    final clampedMinHz = rawMinHz < minAccelHzFloor ? minAccelHzFloor : rawMinHz;
    return MobileRequirements(
      minSdk: rawSdk < minSdkFloor ? minSdkFloor : rawSdk,
      minAccelHz: clampedMinHz,
      recommendedAccelHz: rawRecHz < clampedMinHz ? clampedMinHz : rawRecHz,
      requireAccelerometer: json['requireAccelerometer'] != false,
      allow32BitAbi: json['allow32BitAbi'] != false,
      warnOnMissingGyro: json['warnOnMissingGyro'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'minSdk': minSdk,
        'minAccelHz': minAccelHz,
        'recommendedAccelHz': recommendedAccelHz,
        'requireAccelerometer': requireAccelerometer,
        'allow32BitAbi': allow32BitAbi,
        'warnOnMissingGyro': warnOnMissingGyro,
      };
}

/// Server or admin-defined manufacturer/model rule.
class DeviceCompatRule {
  final String id;
  final CompatAction action;
  final String manufacturer;
  final String brand;
  final String model;
  final String modelPrefix;
  final String canonicalOem;
  final String abi;
  final int? minSdk;
  final int? maxSdk;
  final int? minAppBuild;
  final int? maxAppBuild;
  final List<String> quirks;
  final String message;
  final int priority;
  final bool enabled;

  const DeviceCompatRule({
    required this.id,
    this.action = CompatAction.warn,
    this.manufacturer = '',
    this.brand = '',
    this.model = '',
    this.modelPrefix = '',
    this.canonicalOem = '',
    this.abi = '',
    this.minSdk,
    this.maxSdk,
    this.minAppBuild,
    this.maxAppBuild,
    this.quirks = const [],
    this.message = '',
    this.priority = 0,
    this.enabled = true,
  });

  static String _norm(Object? v) => CanonicalOem.normalizeToken(v?.toString());

  factory DeviceCompatRule.fromJson(Map<String, dynamic> json) {
    final rawQuirks = (json['quirks'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where(DeviceQuirk.all.contains)
        .toSet()
        .toList();
    int? intOrNull(Object? v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
    return DeviceCompatRule(
      id: json['id']?.toString().trim() ?? '',
      action: CompatAction.fromWire(json['action']),
      manufacturer: json['manufacturer']?.toString().trim() ?? '',
      brand: json['brand']?.toString().trim() ?? '',
      model: json['model']?.toString().trim() ?? '',
      modelPrefix: json['modelPrefix']?.toString().trim() ?? '',
      canonicalOem: _norm(json['canonicalOem']),
      abi: _norm(json['abi']),
      minSdk: intOrNull(json['minSdk']),
      maxSdk: intOrNull(json['maxSdk']),
      minAppBuild: intOrNull(json['minAppBuild']),
      maxAppBuild: intOrNull(json['maxAppBuild']),
      quirks: rawQuirks,
      message: json['message']?.toString().trim() ?? '',
      priority: (json['priority'] as num?)?.toInt() ?? 0,
      enabled: json['enabled'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'action': action.wire,
        if (manufacturer.isNotEmpty) 'manufacturer': manufacturer,
        if (brand.isNotEmpty) 'brand': brand,
        if (model.isNotEmpty) 'model': model,
        if (modelPrefix.isNotEmpty) 'modelPrefix': modelPrefix,
        if (canonicalOem.isNotEmpty) 'canonicalOem': canonicalOem,
        if (abi.isNotEmpty) 'abi': abi,
        if (minSdk != null) 'minSdk': minSdk,
        if (maxSdk != null) 'maxSdk': maxSdk,
        if (minAppBuild != null) 'minAppBuild': minAppBuild,
        if (maxAppBuild != null) 'maxAppBuild': maxAppBuild,
        if (quirks.isNotEmpty) 'quirks': quirks,
        if (message.isNotEmpty) 'message': message,
        'priority': priority,
        'enabled': enabled,
      };

  /// Deterministic match specificity: exact model overrides modelPrefix/OEM/SDK defaults.
  int get specificity {
    var score = 0;
    if (model.isNotEmpty) score += 40;
    if (modelPrefix.isNotEmpty) score += 25;
    if (manufacturer.isNotEmpty) score += 15;
    if (brand.isNotEmpty) score += 15;
    if (canonicalOem.isNotEmpty) score += 10;
    if (abi.isNotEmpty) score += 10;
    if (minSdk != null || maxSdk != null) score += 8;
    if (minAppBuild != null || maxAppBuild != null) score += 6;
    return score;
  }

  /// Validates the rule configuration to block ambiguous/wildcard rules.
  List<String> validate() {
    final errors = <String>[];
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{1,47}$').hasMatch(id)) {
      errors.add('Rule id must be 2-48 lowercase letters, digits, hyphens, or underscores.');
    }
    if (minSdk != null && maxSdk != null && minSdk! > maxSdk!) {
      errors.add('minSdk cannot exceed maxSdk.');
    }
    if (minAppBuild != null && maxAppBuild != null && minAppBuild! > maxAppBuild!) {
      errors.add('minAppBuild cannot exceed maxAppBuild.');
    }
    for (final q in quirks) {
      if (!DeviceQuirk.all.contains(q)) errors.add('Unknown device quirk: $q');
    }
    final hasAnyMatcher = manufacturer.isNotEmpty ||
        brand.isNotEmpty ||
        model.isNotEmpty ||
        modelPrefix.isNotEmpty ||
        canonicalOem.isNotEmpty ||
        abi.isNotEmpty ||
        minSdk != null ||
        maxSdk != null ||
        minAppBuild != null ||
        maxAppBuild != null;
    if (!hasAnyMatcher) {
      errors.add('Rule must match at least one manufacturer, brand, model, ABI, SDK, or build.');
    }
    if (action == CompatAction.block) {
      final narrowEnough = model.isNotEmpty ||
          modelPrefix.isNotEmpty ||
          abi.isNotEmpty ||
          maxSdk != null ||
          maxAppBuild != null;
      if (!narrowEnough) {
        errors.add('A block rule must scope by model, modelPrefix, abi, maxSdk, or maxAppBuild.');
      }
    }
    return errors;
  }

  bool matches(DeviceCompatSnapshot device) {
    if (!enabled) return false;
    final dm = CanonicalOem.normalizeToken(device.manufacturer);
    final db = CanonicalOem.normalizeToken(device.brand);
    final dModel = CanonicalOem.normalizeToken(device.model);
    final dOem = device.canonicalOem;
    final dAbi = CanonicalOem.normalizeToken(device.cpuAbi);

    if (canonicalOem.isNotEmpty && dOem != canonicalOem) return false;
    if (manufacturer.isNotEmpty && !_matchesToken(dm, manufacturer)) return false;
    if (brand.isNotEmpty && !_matchesToken(db, brand)) return false;
    if (model.isNotEmpty && dModel != CanonicalOem.normalizeToken(model)) return false;
    if (modelPrefix.isNotEmpty && !dModel.startsWith(CanonicalOem.normalizeToken(modelPrefix))) return false;
    if (abi.isNotEmpty && dAbi != CanonicalOem.normalizeToken(abi)) return false;
    if (minSdk != null && device.sdkInt > 0 && device.sdkInt < minSdk!) return false;
    if (maxSdk != null && (device.sdkInt <= 0 || device.sdkInt > maxSdk!)) return false;
    if (minAppBuild != null && device.appBuild > 0 && device.appBuild < minAppBuild!) return false;
    if (maxAppBuild != null && (device.appBuild <= 0 || device.appBuild > maxAppBuild!)) return false;
    return true;
  }

  static bool _matchesToken(String actual, String target) {
    final t = CanonicalOem.normalizeToken(target);
    if (t.isEmpty) return true;
    return actual == t || actual.contains(t);
  }
}

/// Snapshot of runtime hardware, identity, and measured sensor capabilities.
class DeviceCompatSnapshot {
  final String platform;
  final String manufacturer;
  final String brand;
  final String model;
  final String device;
  final String hardware;
  final int sdkInt;
  final String osVersion;
  final String cpuAbi;
  final int appBuild;
  final bool hasAccel;
  final double? accelHz;
  final bool accelWakeUp;
  final bool hasGyro;
  final bool hasLocation;
  final bool hasTelephony;
  final bool hasBle;
  final bool bleCodedPhy;
  final bool bleExtendedAdv;

  const DeviceCompatSnapshot({
    this.platform = 'android',
    this.manufacturer = '',
    this.brand = '',
    this.model = '',
    this.device = '',
    this.hardware = '',
    this.sdkInt = 0,
    this.osVersion = '',
    this.cpuAbi = '',
    this.appBuild = 0,
    this.hasAccel = true,
    this.accelHz,
    this.accelWakeUp = false,
    this.hasGyro = true,
    this.hasLocation = true,
    this.hasTelephony = true,
    this.hasBle = true,
    this.bleCodedPhy = false,
    this.bleExtendedAdv = false,
  });

  String get canonicalOem => CanonicalOem.resolve(manufacturer: manufacturer, brand: brand);

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'manufacturer': manufacturer,
        if (brand.isNotEmpty) 'brand': brand,
        'model': model,
        if (device.isNotEmpty) 'device': device,
        if (hardware.isNotEmpty) 'hardware': hardware,
        'canonicalOem': canonicalOem,
        'sdkInt': sdkInt,
        'osVersion': osVersion,
        'cpuAbi': cpuAbi,
        'appBuild': appBuild,
        'hasAccel': hasAccel,
        if (accelHz != null) 'accelHz': accelHz,
        'accelWakeUp': accelWakeUp,
        'hasGyro': hasGyro,
        'hasLocation': hasLocation,
        'hasTelephony': hasTelephony,
        'hasBle': hasBle,
        'bleCodedPhy': bleCodedPhy,
        'bleExtendedAdv': bleExtendedAdv,
      };
}

/// Local rider/device overrides persisted in preferences.
///
/// Safety invariant: critical permission, location, emergency contact, and missing-accelerometer
/// checks are NEVER overridable via [acknowledgedChecks].
class LocalDeviceCompatOverride {
  static const Set<String> nonOverridableChecks = {
    'location_service',
    'permission_in_use',
    'permission_background',
    'accel_hardware',
    'emergency_contact',
    'notif_sos_channel',
  };

  final Set<String> forcedQuirks;
  final Set<String> disabledQuirks;
  final Set<String> acknowledgedChecks;
  final bool allowWarnOverride;
  final int updatedAtMs;

  const LocalDeviceCompatOverride({
    this.forcedQuirks = const {},
    this.disabledQuirks = const {},
    this.acknowledgedChecks = const {},
    this.allowWarnOverride = false,
    this.updatedAtMs = 0,
  });

  static const LocalDeviceCompatOverride empty = LocalDeviceCompatOverride();

  bool get hasAnyOverride =>
      forcedQuirks.isNotEmpty ||
      disabledQuirks.isNotEmpty ||
      acknowledgedChecks.isNotEmpty ||
      allowWarnOverride;

  bool isCheckOverridable(String checkKey) => !nonOverridableChecks.contains(checkKey);

  bool isCheckAcknowledged(String checkKey) =>
      isCheckOverridable(checkKey) && acknowledgedChecks.contains(checkKey);

  LocalDeviceCompatOverride copyWith({
    Set<String>? forcedQuirks,
    Set<String>? disabledQuirks,
    Set<String>? acknowledgedChecks,
    bool? allowWarnOverride,
    int? updatedAtMs,
  }) =>
      LocalDeviceCompatOverride(
        forcedQuirks: forcedQuirks ?? this.forcedQuirks,
        disabledQuirks: disabledQuirks ?? this.disabledQuirks,
        acknowledgedChecks: acknowledgedChecks ?? this.acknowledgedChecks,
        allowWarnOverride: allowWarnOverride ?? this.allowWarnOverride,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );

  factory LocalDeviceCompatOverride.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    Set<String> readSet(String key, bool Function(String) filter) =>
        (json[key] as List<dynamic>? ?? const [])
            .map((e) => e.toString().trim())
            .where(filter)
            .toSet();
    return LocalDeviceCompatOverride(
      forcedQuirks: readSet('forcedQuirks', DeviceQuirk.all.contains),
      disabledQuirks: readSet('disabledQuirks', DeviceQuirk.all.contains),
      acknowledgedChecks: readSet('acknowledgedChecks', (k) => k.isNotEmpty && !nonOverridableChecks.contains(k)),
      allowWarnOverride: json['allowWarnOverride'] == true,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  String toJsonString() => jsonEncode({
        'forcedQuirks': forcedQuirks.toList()..sort(),
        'disabledQuirks': disabledQuirks.toList()..sort(),
        'acknowledgedChecks': acknowledgedChecks.toList()..sort(),
        'allowWarnOverride': allowWarnOverride,
        'updatedAtMs': updatedAtMs,
      });

  static LocalDeviceCompatOverride fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return LocalDeviceCompatOverride.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {}
    return empty;
  }
}

/// Complete compatibility policy configuration synced from the gateway (`/api/meta` / admin).
class DeviceCompatConfig {
  final int version;
  final MobileRequirements requirements;
  final List<DeviceCompatRule> rules;
  final int updatedAtMs;

  const DeviceCompatConfig({
    this.version = 1,
    this.requirements = const MobileRequirements(),
    this.rules = const [],
    this.updatedAtMs = 0,
  });

  static const DeviceCompatConfig empty = DeviceCompatConfig();

  factory DeviceCompatConfig.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    final rawRules = json['rules'] as List<dynamic>? ?? const [];
    final rules = <DeviceCompatRule>[
      for (final r in rawRules)
        if (r is Map) DeviceCompatRule.fromJson(Map<String, dynamic>.from(r)),
    ];
    return DeviceCompatConfig(
      version: (json['version'] as num?)?.toInt() ?? 1,
      requirements: MobileRequirements.fromJson(
        json['requirements'] is Map ? Map<String, dynamic>.from(json['requirements'] as Map) : null,
      ),
      rules: rules,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'requirements': requirements.toJson(),
        'rules': [for (final r in rules) r.toJson()],
        'updatedAtMs': updatedAtMs,
      };
}

class DeviceCompatEvaluation {
  final CompatAction effectiveAction;
  final String canonicalOem;
  final bool meetsMobileRequirements;
  final List<String> requirementFailures;
  final List<String> requirementWarnings;
  final DeviceCompatRule? matchedRule;
  final Set<String> activeQuirks;
  final bool overriddenLocally;
  final String summary;

  const DeviceCompatEvaluation({
    required this.effectiveAction,
    required this.canonicalOem,
    required this.meetsMobileRequirements,
    required this.requirementFailures,
    required this.requirementWarnings,
    required this.matchedRule,
    required this.activeQuirks,
    required this.overriddenLocally,
    required this.summary,
  });

  bool hasQuirk(String quirk) => activeQuirks.contains(quirk);

  bool get isBlocked => effectiveAction == CompatAction.block;
}

class DeviceCompatEvaluator {
  DeviceCompatEvaluator._();

  /// Evaluates mobile baseline requirements, server manufacturer/model rules, and local overrides.
  static DeviceCompatEvaluation evaluate(
    DeviceCompatSnapshot device, {
    DeviceCompatConfig config = DeviceCompatConfig.empty,
    LocalDeviceCompatOverride localOverride = LocalDeviceCompatOverride.empty,
  }) {
    final oem = device.canonicalOem;
    final req = config.requirements;

    // 1. Find the best-matching server/admin rule by (specificity DESC, priority DESC).
    final matching = config.rules.where((r) => r.matches(device)).toList()
      ..sort((a, b) {
        final spec = b.specificity.compareTo(a.specificity);
        if (spec != 0) return spec;
        return b.priority.compareTo(a.priority);
      });
    final rule = matching.isEmpty ? null : matching.first;

    // 2. Merge active quirks from matched rule + local forced quirks - local disabled quirks.
    final quirks = <String>{
      if (rule != null) ...rule.quirks,
      ...localOverride.forcedQuirks,
    }..removeAll(localOverride.disabledQuirks);

    // 3. Validate against CoRoute mobile requirements baseline.
    final failures = <String>[];
    final warnings = <String>[];

    if (device.platform == 'android' && device.sdkInt > 0 && device.sdkInt < req.minSdk) {
      failures.add('Android API ${device.sdkInt} is below required API ${req.minSdk} (Android 7.0+).');
    }

    final normAbi = switch (CanonicalOem.normalizeToken(device.cpuAbi)) {
      'arm64' => 'arm64-v8a',
      'armeabi' || 'arm32' => 'armeabi-v7a',
      final other => other,
    };
    if (device.platform == 'android' && normAbi.isNotEmpty) {
      final supported = MobileRequirements.supportedAndroidAbis.contains(normAbi);
      if (!supported) {
        failures.add('Processor ABI "${device.cpuAbi}" is not supported (${MobileRequirements.supportedAndroidAbis.join(', ')}).');
      } else if (!req.allow32BitAbi && normAbi == 'armeabi-v7a') {
        failures.add('64-bit processor ABI is required.');
      }
    }

    if (!device.hasLocation && device.sdkInt > 0) {
      failures.add('GPS / location hardware is missing on this device.');
    }

    if (req.requireAccelerometer && !device.hasAccel && (device.platform != 'android' || device.sdkInt > 0)) {
      failures.add('Hardware accelerometer is missing (needed for crash detection).');
    }

    final minHz = quirks.contains(DeviceQuirk.relaxAccelHzThreshold)
        ? MobileRequirements.minAccelHzFloor
        : req.minAccelHz;
    if (device.hasAccel && device.accelHz != null) {
      final hz = device.accelHz!;
      if (hz > 0 && hz < minHz) {
        if (quirks.contains(DeviceQuirk.bypassNonCriticalWarnings) ||
            localOverride.isCheckAcknowledged('accel_sampling_rate')) {
          warnings.add('Motion sensor rate (${hz.toStringAsFixed(0)} Hz) allowed by override.');
        } else {
          warnings.add('Motion sensor rate (${hz.toStringAsFixed(0)} Hz) is below ${minHz.toStringAsFixed(0)} Hz.');
        }
      } else if (hz >= minHz && hz < req.recommendedAccelHz && !quirks.contains(DeviceQuirk.bypassNonCriticalWarnings)) {
        warnings.add('Motion sensor running at ${hz.toStringAsFixed(0)} Hz (40+ Hz recommended).');
      }
    }

    if (req.warnOnMissingGyro &&
        !device.hasGyro &&
        !quirks.contains(DeviceQuirk.bypassNonCriticalWarnings) &&
        !localOverride.isCheckAcknowledged('gyroscope_hardware')) {
      warnings.add('No gyroscope detected: crash tilt confirmation uses accelerometer fallback.');
    }

    if (device.hasBle && !device.bleCodedPhy && !quirks.contains(DeviceQuirk.disableBleCodedPhy)) {
      // Informational compatibility note only: LongRangeBle automatically falls back to 1M PHY.
      if (device.sdkInt >= 26 && device.bleExtendedAdv) {
        warnings.add('BLE Coded PHY unsupported; offline mesh uses 1M BLE fallback.');
      }
    }

    final meetsReq = failures.isEmpty;

    // 4. Determine effective verdict (baseline failures > block rule > warn rule / warnings > allow).
    var action = CompatAction.allow;
    var overriddenLocally = false;

    if (!meetsReq) {
      action = CompatAction.block;
    } else if (rule != null) {
      if (rule.action == CompatAction.block) {
        action = CompatAction.block;
      } else if (rule.action == CompatAction.warn) {
        if (localOverride.allowWarnOverride || localOverride.isCheckAcknowledged('model_compatibility')) {
          action = CompatAction.allow;
          overriddenLocally = true;
        } else {
          action = CompatAction.warn;
        }
      } else {
        // Explicit allow rule from admin can waive non-critical compatibility warnings.
        action = CompatAction.allow;
      }
    } else if (warnings.isNotEmpty) {
      if (localOverride.allowWarnOverride || localOverride.isCheckAcknowledged('model_compatibility')) {
        action = CompatAction.allow;
        overriddenLocally = true;
      } else {
        action = CompatAction.warn;
      }
    }

    final summary = _buildSummary(
      device: device,
      action: action,
      failures: failures,
      warnings: warnings,
      rule: rule,
      overriddenLocally: overriddenLocally,
    );

    return DeviceCompatEvaluation(
      effectiveAction: action,
      canonicalOem: oem,
      meetsMobileRequirements: meetsReq,
      requirementFailures: failures,
      requirementWarnings: warnings,
      matchedRule: rule,
      activeQuirks: quirks,
      overriddenLocally: overriddenLocally,
      summary: summary,
    );
  }

  static String _buildSummary({
    required DeviceCompatSnapshot device,
    required CompatAction action,
    required List<String> failures,
    required List<String> warnings,
    required DeviceCompatRule? rule,
    required bool overriddenLocally,
  }) {
    if (failures.isNotEmpty) return failures.first;
    if (rule != null && rule.message.isNotEmpty) {
      return overriddenLocally ? '${rule.message} (Verified locally)' : rule.message;
    }
    if (overriddenLocally) {
      return 'Compatibility warning overridden on ${device.manufacturer} ${device.model}.';
    }
    if (action == CompatAction.warn && warnings.isNotEmpty) return warnings.first;
    final label = '${device.manufacturer.isEmpty ? 'Device' : device.manufacturer} ${device.model}'.trim();
    return '$label meets CoRoute mobile requirements.';
  }
}

/// Describes a specific app feature impacted by device compatibility, hardware, settings, or permissions.
class FeatureCompatIssue {
  final String featureKey;
  final String featureName;
  final String impact;
  final bool willNotWork;
  final String? fixKey;
  final String? fixLabel;
  final bool mandatory;

  const FeatureCompatIssue({
    required this.featureKey,
    required this.featureName,
    required this.impact,
    required this.willNotWork,
    this.fixKey,
    this.fixLabel,
    this.mandatory = false,
  });
}

/// Complete pre-ride feature-support & required-settings report shown BEFORE starting a ride.
class PreRideFeatureReport {
  final DeviceCompatSnapshot device;
  final DeviceCompatEvaluation compatEval;
  final List<FeatureCompatIssue> unavailableFeatures;
  final List<FeatureCompatIssue> requiredPrompts;

  const PreRideFeatureReport({
    required this.device,
    required this.compatEval,
    required this.unavailableFeatures,
    required this.requiredPrompts,
  });

  bool get hasAnyIssue =>
      compatEval.isBlocked || unavailableFeatures.isNotEmpty || requiredPrompts.isNotEmpty;

  bool get isHardBlocked =>
      compatEval.isBlocked || requiredPrompts.any((p) => p.mandatory);
}

/// Pure Dart pre-ride advisor that predicts which features will not work on the rider's
/// exact manufacturer/model and which permissions/settings need user action before starting.
class DeviceCompatFeatureAdvisor {
  DeviceCompatFeatureAdvisor._();

  static PreRideFeatureReport assess({
    required DeviceCompatSnapshot device,
    required DeviceCompatEvaluation compatEval,
    bool locationServiceOn = true,
    bool locationGranted = true,
    bool locationAlwaysGranted = true,
    bool notificationGranted = true,
    bool microphoneGranted = true,
    bool bluetoothGranted = true,
    bool batteryExempt = true,
    bool bgRestricted = false,
    bool dataSaverRestricted = false,
    bool smsCapable = true,
    bool smsGranted = true,
    bool smsDefaultSimSet = true,
    bool fullScreenAllowed = true,
  }) {
    final features = <FeatureCompatIssue>[];
    final prompts = <FeatureCompatIssue>[];
    final phoneLabel = '${device.manufacturer} ${device.model}'.trim();
    final isRealAndroid = device.platform == 'android' && device.sdkInt > 0;
    final bypassNonCritical = compatEval.hasQuirk(DeviceQuirk.bypassNonCriticalWarnings);

    if (!locationServiceOn) {
      const issue = FeatureCompatIssue(
        featureKey: 'live_tracking',
        featureName: 'Live GPS & group map',
        impact: 'Location service is off, so live tracking and SOS coordinates will not work.',
        willNotWork: true,
        fixKey: 'locationService',
        fixLabel: 'Turn on location',
        mandatory: true,
      );
      features.add(issue);
      prompts.add(issue);
    }
    if (!locationGranted) {
      const issue = FeatureCompatIssue(
        featureKey: 'location_permission',
        featureName: 'Location tracking',
        impact: 'Location permission is required for riding, routing, and emergency SOS location.',
        willNotWork: true,
        fixKey: 'location',
        fixLabel: 'Allow location',
        mandatory: true,
      );
      features.add(issue);
      prompts.add(issue);
    }
    if (!locationAlwaysGranted) {
      const issue = FeatureCompatIssue(
        featureKey: 'background_tracking',
        featureName: 'Screen-off group tracking',
        impact: 'Without "Allow all the time", group location stops as soon as the screen locks.',
        willNotWork: true,
        fixKey: 'locationAlways',
        fixLabel: 'Allow all the time',
        mandatory: true,
      );
      features.add(issue);
      prompts.add(issue);
    }
    if (!notificationGranted) {
      final mandatory = !isRealAndroid || device.sdkInt >= 33;
      final issue = FeatureCompatIssue(
        featureKey: 'alerts_notifications',
        featureName: 'SOS & ride alerts',
        impact: 'Notifications are disabled: group SOS, crash countdown, and background alerts cannot show.',
        willNotWork: true,
        fixKey: 'notification',
        fixLabel: 'Allow alerts',
        mandatory: mandatory,
      );
      features.add(issue);
      if (mandatory) prompts.add(issue);
    }

    if (bgRestricted) {
      const issue = FeatureCompatIssue(
        featureKey: 'background_execution',
        featureName: 'Background safety & tracking',
        impact: 'Android is blocking background execution for CoRoute. Tracking and crash detection stop in pocket.',
        willNotWork: true,
        fixKey: 'bgRestricted',
        fixLabel: 'Allow background use',
        mandatory: true,
      );
      features.add(issue);
      prompts.add(issue);
    } else if (!batteryExempt &&
        isRealAndroid &&
        (compatEval.hasQuirk(DeviceQuirk.requireOemBatterySteps) ||
            CanonicalOem.isAggressiveBackground(manufacturer: device.manufacturer, brand: device.brand))) {
      final oemName = device.manufacturer.isNotEmpty ? device.manufacturer : compatEval.canonicalOem;
      final issue = FeatureCompatIssue(
        featureKey: 'oem_battery',
        featureName: 'Long-ride background survival',
        impact: '$oemName battery management can close CoRoute mid-ride unless unrestricted battery is enabled.',
        willNotWork: false,
        fixKey: 'oemBattery',
        fixLabel: 'Fix battery steps',
      );
      features.add(issue);
      prompts.add(issue);
    }

    if (dataSaverRestricted) {
      const issue = FeatureCompatIssue(
        featureKey: 'background_data',
        featureName: 'Background live data',
        impact: 'Data Saver is blocking background mobile data for CoRoute when the screen is off.',
        willNotWork: true,
        fixKey: 'dataSaver',
        fixLabel: 'Allow data',
      );
      features.add(issue);
      prompts.add(issue);
    }

    // Hardware & model-specific feature compatibility
    if (isRealAndroid && !device.hasAccel) {
      features.add(FeatureCompatIssue(
        featureKey: 'crash_detection',
        featureName: 'Automatic crash detection',
        impact: 'Will not work on ${phoneLabel.isEmpty ? 'this phone' : phoneLabel}: no accelerometer hardware detected. Manual SOS still works.',
        willNotWork: true,
      ));
    } else if (device.accelHz != null &&
        device.accelHz! > 0 &&
        device.accelHz! < (compatEval.hasQuirk(DeviceQuirk.relaxAccelHzThreshold)
            ? MobileRequirements.minAccelHzFloor
            : 15.0) &&
        !bypassNonCritical) {
      features.add(FeatureCompatIssue(
        featureKey: 'crash_detection',
        featureName: 'Automatic crash detection',
        impact: 'Motion sensor rate (${device.accelHz!.round()} Hz) is below minimum; impacts may be missed unless safe sensor mode is enabled.',
        willNotWork: true,
        fixKey: 'safeFallback',
        fixLabel: 'Enable safe mode',
      ));
    } else if (isRealAndroid && !device.hasGyro && !bypassNonCritical) {
      features.add(FeatureCompatIssue(
        featureKey: 'crash_tilt',
        featureName: 'Gyroscope tilt confirmation',
        impact: '${phoneLabel.isEmpty ? 'This phone' : phoneLabel} has no gyroscope: crash detection falls back to accelerometer-only tilt estimation.',
        willNotWork: false,
      ));
    }

    if (isRealAndroid && device.hasBle && device.sdkInt >= 26 && (!device.bleCodedPhy || compatEval.hasQuirk(DeviceQuirk.disableBleCodedPhy))) {
      features.add(FeatureCompatIssue(
        featureKey: 'mesh_coded_phy',
        featureName: 'Long-range BLE Coded PHY mesh',
        impact: 'Long-range Coded PHY is unavailable on ${phoneLabel.isEmpty ? 'this model' : phoneLabel}; offline mesh uses standard 1M Bluetooth range.',
        willNotWork: true,
      ));
    }

    if (!bluetoothGranted && isRealAndroid) {
      const issue = FeatureCompatIssue(
        featureKey: 'bluetooth_peripherals',
        featureName: 'Bluetooth remote, helmet audio & BLE mesh',
        impact: 'Handlebar remote, helmet headset routing, and BLE offline mesh will not connect without Bluetooth permission.',
        willNotWork: true,
        fixKey: 'bluetooth',
        fixLabel: 'Allow Bluetooth',
      );
      features.add(issue);
      prompts.add(issue);
    }

    if (!microphoneGranted && isRealAndroid) {
      const issue = FeatureCompatIssue(
        featureKey: 'intercom_siren',
        featureName: 'Voice intercom & siren detector',
        impact: 'Push-to-talk intercom and siren detection will not hear audio without Microphone permission.',
        willNotWork: true,
        fixKey: 'microphone',
        fixLabel: 'Allow mic',
      );
      features.add(issue);
      prompts.add(issue);
    }

    if (isRealAndroid && !device.hasTelephony) {
      features.add(const FeatureCompatIssue(
        featureKey: 'emergency_sms',
        featureName: 'Automatic SIM emergency texts',
        impact: 'This device has no cellular telephony radio; offline SIM SMS fallback will not work.',
        willNotWork: true,
      ));
    } else if (smsCapable && !smsGranted && isRealAndroid) {
      const issue = FeatureCompatIssue(
        featureKey: 'emergency_sms_auto',
        featureName: 'Automatic SIM SOS texts',
        impact: 'Without SMS permission, SOS texts open in your Messages app requiring a manual tap to send.',
        willNotWork: false,
        fixKey: 'sms',
        fixLabel: 'Allow SMS',
      );
      features.add(issue);
      prompts.add(issue);
    } else if (smsCapable && smsGranted && !smsDefaultSimSet && isRealAndroid) {
      features.add(const FeatureCompatIssue(
        featureKey: 'emergency_sms_sim',
        featureName: 'Default SMS SIM not selected',
        impact: 'Your phone asks which SIM to use for SMS. Pick a default SMS SIM in Android Settings so automatic SOS texts do not fail.',
        willNotWork: true,
      ));
    }

    if (device.sdkInt >= 34 && !fullScreenAllowed) {
      const issue = FeatureCompatIssue(
        featureKey: 'lock_screen_alarm',
        featureName: 'Full-screen lock-screen crash alarm',
        impact: 'Full-screen alarm permission is off; alarms appear only as notifications when locked.',
        willNotWork: true,
        fixKey: 'fullScreen',
        fixLabel: 'Allow alarm screen',
      );
      features.add(issue);
      prompts.add(issue);
    }

    if (compatEval.matchedRule != null && compatEval.effectiveAction != CompatAction.allow) {
      features.add(FeatureCompatIssue(
        featureKey: 'model_rule',
        featureName: 'Device rule (${compatEval.matchedRule!.id})',
        impact: compatEval.summary,
        willNotWork: compatEval.effectiveAction == CompatAction.block,
        fixKey: compatEval.effectiveAction == CompatAction.warn ? 'safeFallback' : null,
        fixLabel: compatEval.effectiveAction == CompatAction.warn ? 'Enable safe mode' : null,
      ));
    }

    return PreRideFeatureReport(
      device: device,
      compatEval: compatEval,
      unavailableFeatures: features,
      requiredPrompts: prompts,
    );
  }
}
