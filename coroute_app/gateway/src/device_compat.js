'use strict';
/**
 * Manufacturer/brand/model compatibility validation, mobile requirements baseline, and admin overrides.
 *
 * Stored in subscription_config (`k = 'device_compat_rules'`) with an in-memory 30 s cache (same
 * pattern as src/app_update.js) so GET /api/meta and evaluation routes answer fast without heavy DB load.
 */
const rateLimit = require('express-rate-limit');
const { COLLECTIONS: C } = require('./oracle/repo');

const DOC_KEY = 'device_compat_rules';
const TTL_MS = 30000;
const cache = new WeakMap();

const CANONICAL_OEM_ALIASES = Object.freeze([
  ['xiaomi', ['xiaomi', 'redmi', 'poco', 'blackshark']],
  ['samsung', ['samsung']],
  ['oneplus', ['oneplus']],
  ['oppo', ['oppo', 'realme']],
  ['vivo', ['vivo', 'iqoo']],
  ['huawei', ['huawei', 'honor']],
  ['motorola', ['motorola', 'moto', 'lenovo']],
  ['transsion', ['tecno', 'infinix', 'itel']],
  ['google', ['google']],
]);

const ALLOWED_ACTIONS = new Set(['allow', 'warn', 'block']);
const ALLOWED_QUIRKS = new Set([
  'disableWakeUpAccel',
  'relaxAccelHzThreshold',
  'disableBleCodedPhy',
  'disableBleL2cap',
  'requireOemBatterySteps',
  'preferStandardSmsComposer',
  'bypassNonCriticalWarnings',
]);

const SUPPORTED_ABIS = new Set(['arm64-v8a', 'armeabi-v7a', 'x86_64']);
const MIN_SDK_FLOOR = 24;
const MIN_ACCEL_HZ_FLOOR = 10;

const DEFAULT_REQUIREMENTS = Object.freeze({
  minSdk: 24,
  minAccelHz: 15,
  recommendedAccelHz: 40,
  requireAccelerometer: true,
  allow32BitAbi: true,
  warnOnMissingGyro: true,
});

function normToken(v) {
  if (v === undefined || v === null) return '';
  return String(v).trim().toLowerCase().replace(/\s+/g, ' ');
}

function canonicalOem(manufacturer = '', brand = '') {
  const m = normToken(manufacturer);
  const b = normToken(brand);
  for (const [canonical, tokens] of CANONICAL_OEM_ALIASES) {
    if (tokens.some((tok) => m.includes(tok) || b.includes(tok))) return canonical;
  }
  if (m) return m;
  if (b) return b;
  return 'other';
}

function cleanRequirements(raw) {
  const r = raw && typeof raw === 'object' ? raw : {};
  const rawSdk = Number.isInteger(Number(r.minSdk)) ? Number(r.minSdk) : DEFAULT_REQUIREMENTS.minSdk;
  const rawMinHz = Number.isFinite(Number(r.minAccelHz)) ? Number(r.minAccelHz) : DEFAULT_REQUIREMENTS.minAccelHz;
  const rawRecHz = Number.isFinite(Number(r.recommendedAccelHz)) ? Number(r.recommendedAccelHz) : DEFAULT_REQUIREMENTS.recommendedAccelHz;
  const minAccelHz = Math.max(MIN_ACCEL_HZ_FLOOR, Math.min(100, rawMinHz));
  return {
    minSdk: Math.max(MIN_SDK_FLOOR, Math.min(60, rawSdk)),
    minAccelHz,
    recommendedAccelHz: Math.max(minAccelHz, Math.min(200, rawRecHz)),
    requireAccelerometer: r.requireAccelerometer !== false,
    allow32BitAbi: r.allow32BitAbi !== false,
    warnOnMissingGyro: r.warnOnMissingGyro !== false,
  };
}

function intOrNull(v) {
  if (v === undefined || v === null || v === '') return null;
  const n = Number(v);
  return Number.isInteger(n) ? n : NaN;
}

function validateAndCleanRule(raw) {
  const errors = [];
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    return { rule: null, errors: ['Rule must be an object.'] };
  }
  const id = String(raw.id || '').trim().toLowerCase();
  if (!/^[a-z0-9][a-z0-9_-]{1,47}$/.test(id)) {
    errors.push('id must be 2-48 lowercase letters, digits, hyphens, or underscores.');
  }
  const action = String(raw.action || 'warn').trim().toLowerCase();
  if (!ALLOWED_ACTIONS.has(action)) {
    errors.push('action must be allow, warn, or block.');
  }
  const s = (k) => (typeof raw[k] === 'string' ? raw[k].trim().slice(0, 80) : '');
  const manufacturer = s('manufacturer');
  const brand = s('brand');
  const model = s('model');
  const modelPrefix = s('modelPrefix');
  const coem = normToken(s('canonicalOem'));
  const abi = normToken(s('abi'));

  const minSdk = intOrNull(raw.minSdk);
  const maxSdk = intOrNull(raw.maxSdk);
  const minAppBuild = intOrNull(raw.minAppBuild);
  const maxAppBuild = intOrNull(raw.maxAppBuild);

  for (const [label, n] of [['minSdk', minSdk], ['maxSdk', maxSdk]]) {
    if (n !== null && (Number.isNaN(n) || n < 0 || n > 100)) errors.push(`${label} must be an integer 0..100.`);
  }
  for (const [label, n] of [['minAppBuild', minAppBuild], ['maxAppBuild', maxAppBuild]]) {
    if (n !== null && (Number.isNaN(n) || n < 0 || n > 999999)) errors.push(`${label} must be an integer 0..999999.`);
  }
  if (minSdk !== null && maxSdk !== null && !Number.isNaN(minSdk) && !Number.isNaN(maxSdk) && minSdk > maxSdk) {
    errors.push('minSdk cannot exceed maxSdk.');
  }
  if (minAppBuild !== null && maxAppBuild !== null && !Number.isNaN(minAppBuild) && !Number.isNaN(maxAppBuild) && minAppBuild > maxAppBuild) {
    errors.push('minAppBuild cannot exceed maxAppBuild.');
  }

  let quirks = [];
  if (raw.quirks !== undefined) {
    if (!Array.isArray(raw.quirks)) {
      errors.push('quirks must be an array.');
    } else {
      for (const q of raw.quirks) {
        const key = String(q || '').trim();
        if (!ALLOWED_QUIRKS.has(key)) errors.push(`Unknown quirk: ${key}`);
        else if (!quirks.includes(key)) quirks.push(key);
      }
    }
  }

  const hasMatcher = Boolean(
    manufacturer || brand || model || modelPrefix || coem || abi ||
    minSdk !== null || maxSdk !== null || minAppBuild !== null || maxAppBuild !== null
  );
  if (!hasMatcher) {
    errors.push('Rule must specify at least one manufacturer, brand, model, abi, SDK, or build matcher.');
  }
  if (action === 'block') {
    const narrow = Boolean(model || modelPrefix || abi || maxSdk !== null || maxAppBuild !== null);
    if (!narrow) {
      errors.push('Block rules must target a model, modelPrefix, abi, maxSdk, or maxAppBuild.');
    }
  }

  const message = typeof raw.message === 'string' ? raw.message.trim().slice(0, 240) : '';
  const priorityRaw = raw.priority === undefined ? 0 : Number(raw.priority);
  const priority = Number.isInteger(priorityRaw) ? Math.max(-1000, Math.min(1000, priorityRaw)) : 0;
  const enabled = raw.enabled !== false;

  if (errors.length) return { rule: null, errors };

  return {
    rule: {
      id,
      action,
      ...(manufacturer ? { manufacturer } : {}),
      ...(brand ? { brand } : {}),
      ...(model ? { model } : {}),
      ...(modelPrefix ? { modelPrefix } : {}),
      ...(coem ? { canonicalOem: coem } : {}),
      ...(abi ? { abi } : {}),
      ...(minSdk !== null ? { minSdk } : {}),
      ...(maxSdk !== null ? { maxSdk } : {}),
      ...(minAppBuild !== null ? { minAppBuild } : {}),
      ...(maxAppBuild !== null ? { maxAppBuild } : {}),
      ...(quirks.length ? { quirks } : {}),
      ...(message ? { message } : {}),
      priority,
      enabled,
    },
    errors: [],
  };
}

function ruleSpecificity(rule) {
  let score = 0;
  if (rule.model) score += 40;
  if (rule.modelPrefix) score += 25;
  if (rule.manufacturer) score += 15;
  if (rule.brand) score += 15;
  if (rule.canonicalOem) score += 10;
  if (rule.abi) score += 10;
  if (rule.minSdk != null || rule.maxSdk != null) score += 8;
  if (rule.minAppBuild != null || rule.maxAppBuild != null) score += 6;
  return score;
}

function matchToken(actual, target) {
  const t = normToken(target);
  if (!t) return true;
  return actual === t || actual.includes(t);
}

function ruleMatchesDevice(rule, device) {
  if (!rule || rule.enabled === false) return false;
  const dm = normToken(device.manufacturer);
  const db = normToken(device.brand);
  const dModel = normToken(device.model);
  const dOem = canonicalOem(device.manufacturer, device.brand);
  const dAbi = normToken(device.cpuAbi);
  const sdkInt = Number(device.sdkInt) || 0;
  const appBuild = Number(device.appBuild) || 0;

  if (rule.canonicalOem && dOem !== rule.canonicalOem) return false;
  if (rule.manufacturer && !matchToken(dm, rule.manufacturer)) return false;
  if (rule.brand && !matchToken(db, rule.brand)) return false;
  if (rule.model && dModel !== normToken(rule.model)) return false;
  if (rule.modelPrefix && !dModel.startsWith(normToken(rule.modelPrefix))) return false;
  if (rule.abi && dAbi !== normToken(rule.abi)) return false;
  if (rule.minSdk != null && sdkInt > 0 && sdkInt < rule.minSdk) return false;
  if (rule.maxSdk != null && (sdkInt <= 0 || sdkInt > rule.maxSdk)) return false;
  if (rule.minAppBuild != null && appBuild > 0 && appBuild < rule.minAppBuild) return false;
  if (rule.maxAppBuild != null && (appBuild <= 0 || appBuild > rule.maxAppBuild)) return false;
  return true;
}

function evaluateDeviceCompat(rawDevice, cfg) {
  const d = rawDevice && typeof rawDevice === 'object' ? rawDevice : {};
  const device = {
    platform: normToken(d.platform) || 'android',
    manufacturer: String(d.manufacturer || '').trim().slice(0, 80),
    brand: String(d.brand || '').trim().slice(0, 80),
    model: String(d.model || '').trim().slice(0, 80),
    cpuAbi: String(d.cpuAbi || '').trim().slice(0, 40),
    sdkInt: Number(d.sdkInt) || 0,
    appBuild: Number(d.appBuild) || 0,
    hasAccel: d.hasAccel !== false,
    accelHz: d.accelHz !== undefined && d.accelHz !== null ? Number(d.accelHz) : null,
    hasGyro: d.hasGyro !== false,
    hasLocation: d.hasLocation !== false,
  };
  const oem = canonicalOem(device.manufacturer, device.brand);
  const req = cleanRequirements(cfg && cfg.requirements);
  const rules = Array.isArray(cfg && cfg.rules) ? cfg.rules : [];

  const matching = rules
    .filter((r) => ruleMatchesDevice(r, device))
    .sort((a, b) => (ruleSpecificity(b) - ruleSpecificity(a)) || ((b.priority || 0) - (a.priority || 0)));
  const matchedRule = matching[0] || null;
  const activeQuirks = matchedRule && Array.isArray(matchedRule.quirks) ? [...matchedRule.quirks] : [];

  const requirementFailures = [];
  const requirementWarnings = [];

  if (device.platform === 'android' && device.sdkInt > 0 && device.sdkInt < req.minSdk) {
    requirementFailures.push(`Android API ${device.sdkInt} is below required API ${req.minSdk}.`);
  }
  const normAbi = normToken(device.cpuAbi);
  if (device.platform === 'android' && normAbi) {
    if (!SUPPORTED_ABIS.has(normAbi)) {
      requirementFailures.push(`Processor ABI "${device.cpuAbi}" is unsupported.`);
    } else if (!req.allow32BitAbi && normAbi === 'armeabi-v7a') {
      requirementFailures.push('64-bit processor ABI is required.');
    }
  }
  if (!device.hasLocation) {
    requirementFailures.push('GPS / location hardware is missing on this device.');
  }
  if (req.requireAccelerometer && !device.hasAccel) {
    requirementFailures.push('Hardware accelerometer is missing (needed for crash detection).');
  }

  const minHz = activeQuirks.includes('relaxAccelHzThreshold') ? MIN_ACCEL_HZ_FLOOR : req.minAccelHz;
  if (device.hasAccel && device.accelHz !== null && Number.isFinite(device.accelHz) && device.accelHz > 0) {
    if (device.accelHz < minHz && !activeQuirks.includes('bypassNonCriticalWarnings')) {
      requirementWarnings.push(`Motion sensor rate (${Math.round(device.accelHz)} Hz) is below ${minHz} Hz.`);
    } else if (device.accelHz >= minHz && device.accelHz < req.recommendedAccelHz && !activeQuirks.includes('bypassNonCriticalWarnings')) {
      requirementWarnings.push(`Motion sensor running at ${Math.round(device.accelHz)} Hz (${req.recommendedAccelHz}+ Hz recommended).`);
    }
  }
  if (req.warnOnMissingGyro && !device.hasGyro && !activeQuirks.includes('bypassNonCriticalWarnings')) {
    requirementWarnings.push('No gyroscope detected: crash tilt uses accelerometer fallback.');
  }

  const meetsMobileRequirements = requirementFailures.length === 0;
  let effectiveAction = 'allow';
  if (!meetsMobileRequirements) effectiveAction = 'block';
  else if (matchedRule) effectiveAction = matchedRule.action;
  else if (requirementWarnings.length) effectiveAction = 'warn';

  const summary = requirementFailures[0]
    || (matchedRule && matchedRule.message)
    || (effectiveAction === 'warn' && requirementWarnings[0])
    || `${`${device.manufacturer} ${device.model}`.trim() || 'Device'} meets CoRoute mobile requirements.`;

  return {
    canonicalOem: oem,
    effectiveAction,
    meetsMobileRequirements,
    requirementFailures,
    requirementWarnings,
    matchedRule,
    activeQuirks,
    summary,
  };
}

function cleanConfig(raw) {
  const r = raw && typeof raw === 'object' ? raw : null;
  const rules = [];
  const seenIds = new Set();
  if (r && Array.isArray(r.rules)) {
    for (const item of r.rules) {
      const { rule } = validateAndCleanRule(item);
      if (rule && !seenIds.has(rule.id)) {
        seenIds.add(rule.id);
        rules.push(rule);
      }
    }
  }
  return {
    version: (r && Number.isInteger(r.version) && r.version > 0) ? r.version : 1,
    requirements: cleanRequirements(r && r.requirements),
    rules,
    saved: Boolean(r),
    updatedAt: (r && r.updatedAt) || 0,
    updatedBy: (r && r.updatedBy) || '',
  };
}

function forRepo(repo) {
  const soda = repo.soda;
  let st = cache.get(soda);
  if (!st) { st = { at: 0, v: cleanConfig(null) }; cache.set(soda, st); }
  const api = {
    now() {
      if (Date.now() - st.at > TTL_MS) api.get().catch(() => {});
      return st.v;
    },
    async get() {
      if (Date.now() - st.at < TTL_MS) return st.v;
      try {
        const r = await soda.findOne(C.subscriptionConfig, { k: DOC_KEY });
        st.v = cleanConfig(r ? r.value : null);
        st.at = Date.now();
      } catch {
        /* keep last known */
      }
      return st.v;
    },
    async save({ requirements, rules }, by) {
      const cur = await api.get();
      const nextRules = [];
      const errors = [];
      const ids = new Set();
      if (rules !== undefined) {
        if (!Array.isArray(rules)) errors.push('rules must be an array.');
        else if (rules.length > 200) errors.push('At most 200 device rules can be stored.');
        else {
          rules.forEach((raw, idx) => {
            const res = validateAndCleanRule(raw);
            if (res.errors.length) errors.push(`rules[${idx}]: ${res.errors.join(' ')}`);
            else if (ids.has(res.rule.id)) errors.push(`Duplicate rule id: ${res.rule.id}`);
            else {
              ids.add(res.rule.id);
              nextRules.push(res.rule);
            }
          });
        }
      } else {
        nextRules.push(...cur.rules);
      }
      if (errors.length) return { ok: false, errors };

      const doc = {
        k: DOC_KEY,
        version: (cur.version || 0) + 1,
        requirements: requirements !== undefined ? cleanRequirements(requirements) : cur.requirements,
        rules: nextRules,
        updatedAt: Date.now(),
        updatedBy: String(by || 'admin').slice(0, 120),
      };
      await soda.upsertBy(C.subscriptionConfig, { k: DOC_KEY }, doc);
      st.v = cleanConfig(doc);
      st.at = Date.now();
      return { ok: true, config: st.v };
    },
    async upsertRule(rawRule, by) {
      const { rule, errors } = validateAndCleanRule(rawRule);
      if (errors.length) return { ok: false, errors };
      const cur = await api.get();
      const rules = cur.rules.filter((x) => x.id !== rule.id);
      rules.push(rule);
      const saved = await api.save({ requirements: cur.requirements, rules }, by);
      return saved.ok ? { ok: true, rule, config: saved.config } : saved;
    },
    async deleteRule(ruleId, by) {
      const id = String(ruleId || '').trim().toLowerCase();
      const cur = await api.get();
      const rules = cur.rules.filter((x) => x.id !== id);
      if (rules.length === cur.rules.length) return { ok: false, notFound: true };
      const saved = await api.save({ requirements: cur.requirements, rules }, by);
      return saved.ok ? { ok: true, deletedId: id, config: saved.config } : saved;
    },
    _reset() { st.at = 0; },
  };
  return api;
}

function registerDeviceCompatPublicRoutes({ r, repo, wrap }) {
  const dc = forRepo(repo);
  const validateLim = rateLimit({
    windowMs: 60 * 1000,
    limit: 60,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    keyGenerator: (req) => `dcv:${req.user ? req.user.userId : req.ip}`,
  });

  // Public compatibility rules + validation endpoints (no PII).
  r.get('/device-compat', wrap(async (req, res) => {
    const cfg = await dc.get();
    res.set('Cache-Control', 'no-cache').json({
      ok: true,
      version: cfg.version,
      requirements: cfg.requirements,
      rules: cfg.rules,
      updatedAt: cfg.updatedAt,
    });
  }));

  r.post('/device-compat/validate', validateLim, wrap(async (req, res) => {
    const cfg = await dc.get();
    const device = req.body && typeof req.body === 'object' ? (req.body.device || req.body) : {};
    if (!device || typeof device !== 'object' || Array.isArray(device)) {
      return res.status(400).json({ error: 'Device object is required.', code: 'BAD_DEVICE' });
    }
    const evaluation = evaluateDeviceCompat(device, cfg);
    res.json({ ok: true, configVersion: cfg.version, requirements: cfg.requirements, evaluation });
  }));
}

function registerDeviceCompatAdminRoutes({ r, repo, wrap, requireAdmin }) {
  const dc = forRepo(repo);
  const writeLim = rateLimit({
    windowMs: 60 * 1000,
    limit: 30,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    keyGenerator: (req) => `dcw:${req.user ? req.user.userId : req.ip}`,
  });

  // Admin policy management (MASTER_ADMIN for mutations, audited).
  r.get('/admin/device-compat', requireAdmin, wrap(async (req, res) => {
    const cfg = await dc.get();
    res.set('Cache-Control', 'no-store').json({
      ok: true,
      ...cfg,
      allowedActions: [...ALLOWED_ACTIONS],
      allowedQuirks: [...ALLOWED_QUIRKS],
      floors: { minSdk: MIN_SDK_FLOOR, minAccelHz: MIN_ACCEL_HZ_FLOOR },
    });
  }));

  r.put('/admin/device-compat', requireAdmin, writeLim, wrap(async (req, res) => {
    if (!req.user || req.user.role !== 'MASTER_ADMIN') {
      return res.status(403).json({ error: 'Only a master admin can change device compatibility rules.', code: 'FORBIDDEN' });
    }
    const b = req.body && typeof req.body === 'object' ? req.body : {};
    if (b.requirements !== undefined && (!b.requirements || typeof b.requirements !== 'object' || Array.isArray(b.requirements))) {
      return res.status(400).json({ error: 'requirements must be an object.', code: 'BAD_REQUIREMENTS' });
    }
    const by = req.user.email || req.user.userId;
    const saved = await dc.save({ requirements: b.requirements, rules: b.rules }, by);
    if (!saved.ok) {
      return res.status(400).json({ error: saved.errors.join(' '), code: 'BAD_COMPAT_RULE', errors: saved.errors });
    }
    if (typeof repo.addAuditEntry === 'function') {
      await repo.addAuditEntry({
        by,
        byUserId: req.user.userId,
        action: 'device.compat.update',
        target: DOC_KEY,
        details: { version: saved.config.version, ruleCount: saved.config.rules.length, minSdk: saved.config.requirements.minSdk },
        at: Date.now(),
      }).catch(() => {});
    }
    res.json({ ok: true, ...saved.config });
  }));

  r.post('/admin/device-compat/rules', requireAdmin, writeLim, wrap(async (req, res) => {
    if (!req.user || req.user.role !== 'MASTER_ADMIN') {
      return res.status(403).json({ error: 'Only a master admin can change device compatibility rules.', code: 'FORBIDDEN' });
    }
    const by = req.user.email || req.user.userId;
    const saved = await dc.upsertRule(req.body, by);
    if (!saved.ok) {
      return res.status(400).json({ error: saved.errors.join(' '), code: 'BAD_COMPAT_RULE', errors: saved.errors });
    }
    if (typeof repo.addAuditEntry === 'function') {
      await repo.addAuditEntry({
        by,
        byUserId: req.user.userId,
        action: 'device.compat.rule.upsert',
        target: saved.rule.id,
        details: { action: saved.rule.action, manufacturer: saved.rule.manufacturer || null, model: saved.rule.model || null },
        at: Date.now(),
      }).catch(() => {});
    }
    res.json({ ok: true, rule: saved.rule, version: saved.config.version, rules: saved.config.rules });
  }));

  r.delete('/admin/device-compat/rules/:ruleId', requireAdmin, writeLim, wrap(async (req, res) => {
    if (!req.user || req.user.role !== 'MASTER_ADMIN') {
      return res.status(403).json({ error: 'Only a master admin can change device compatibility rules.', code: 'FORBIDDEN' });
    }
    const by = req.user.email || req.user.userId;
    const removed = await dc.deleteRule(req.params.ruleId, by);
    if (removed.notFound) return res.status(404).json({ error: 'Rule not found.', code: 'NOT_FOUND' });
    if (!removed.ok) return res.status(400).json({ error: 'Could not remove rule.', code: 'BAD_COMPAT_RULE' });
    if (typeof repo.addAuditEntry === 'function') {
      await repo.addAuditEntry({
        by,
        byUserId: req.user.userId,
        action: 'device.compat.rule.delete',
        target: removed.deletedId,
        at: Date.now(),
      }).catch(() => {});
    }
    res.json({ ok: true, deletedId: removed.deletedId, version: removed.config.version, rules: removed.config.rules });
  }));
}

module.exports = {
  DOC_KEY,
  ALLOWED_ACTIONS,
  ALLOWED_QUIRKS,
  DEFAULT_REQUIREMENTS,
  MIN_SDK_FLOOR,
  MIN_ACCEL_HZ_FLOOR,
  canonicalOem,
  cleanRequirements,
  validateAndCleanRule,
  cleanConfig,
  evaluateDeviceCompat,
  forRepo,
  registerDeviceCompatPublicRoutes,
  registerDeviceCompatAdminRoutes,
};
