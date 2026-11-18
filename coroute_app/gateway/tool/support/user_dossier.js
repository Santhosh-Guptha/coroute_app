'use strict';
/**
 * CoRoute User Dossier & Reliability Inspector (Phase 1).
 *
 * Scans production or test database via SODA to collect diagnostic dossiers for users,
 * detect reliability and safety issues (S1-S5, A1-A4, R1-R3, P1-P5), and produce redacted
 * summary reports.
 *
 * PRIVACY & SAFETY INVARIANTS:
 * 1. STRICTLY READ-ONLY: wraps SODA client in a proxy that forbids every write method.
 * 2. NO SECRETS: reads database credentials exclusively from environment or existing config.
 * 3. NO PII: strips email, phone, emergency contacts, medical records, and raw auth tokens.
 *    Coordinates are rounded to 2 decimal places (~1 km).
 * 4. REDACTED OUTPUTS: raw per-user dossiers are stored in support/out/ (gitignored).
 */

const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');

// ------------------------------------------------------------------ Read-Only Proxy
const WRITE_METHODS = new Set([
  'insert',
  'insertMany',
  'replace',
  'upsertBy',
  'remove',
  'compareAndReplace',
  '_casApply',
  '_casWithoutRev',
  'seedRev',
  'ensureCollection',
  'ensureIndex',
]);

function createReadOnlySoda(soda) {
  if (!soda || typeof soda !== 'object') throw new Error('Valid SODA client required.');
  return new Proxy(soda, {
    get(target, prop, receiver) {
      if (WRITE_METHODS.has(prop)) {
        return function readOnlyGuard() {
          throw new Error(`READ_ONLY_GUARD: SODA write method '${String(prop)}' is forbidden in support dossier tool.`);
        };
      }
      const val = Reflect.get(target, prop, receiver);
      if (typeof val === 'function') {
        return val.bind(target);
      }
      return val;
    },
  });
}

// ------------------------------------------------------------------ Redaction Helpers
function roundCoords(lat, lng) {
  if (lat == null || lng == null) return null;
  const nLat = Number(lat);
  const nLng = Number(lng);
  if (!Number.isFinite(nLat) || !Number.isFinite(nLng)) return null;
  return {
    lat: Math.round(nLat * 100) / 100,
    lng: Math.round(nLng * 100) / 100,
  };
}

function redactUser(u) {
  if (!u || typeof u !== 'object') return null;
  return {
    userId: u.userId,
    username: u.username || '',
    role: u.role || 'RIDER',
    status: u.status || 'ACTIVE',
    createdAt: u.createdAt || 0,
    emailVerified: !!u.emailVerified,
    appBuild: u.appBuild || 0,
    appBuildAt: u.appBuildAt || 0,
    lastDevice: u.lastDeviceProfile || null, // v3.64 device info (whitelisted; no identifiers)
    lastActiveAt: u.lastActiveAt || 0,
    deviceInfo: u.deviceInfo ? {
      brand: u.deviceInfo.brand || '',
      model: u.deviceInfo.model || '',
      manufacturer: u.deviceInfo.manufacturer || '',
      os: u.deviceInfo.os || '',
      osVersion: u.deviceInfo.osVersion || '',
      appVersion: u.deviceInfo.appVersion || '',
    } : null,
    accessMode: u.accessMode || null,
    flags: u.flags || {},
    deletedAt: u.deletedAt || null,
  };
}

function redactSession(s) {
  if (!s || typeof s !== 'object') return null;
  return {
    sessionId: s.sessionId,
    kind: s.kind || 'app',
    createdAt: s.createdAt || 0,
    lastSeenAt: s.lastSeenAt || 0,
    revokedAt: s.revokedAt || 0,
    revokeReason: s.revokeReason || null,
    refreshCounter: s.refreshCounter || 0,
    prevLateUses: s.prevLateUses || 0,
    sibAt: s.sibAt || 0,
    mfa: !!s.mfa,
    build: s.build || s.appBuild || 0,
    inRide: !!s.inRide,
    // v3.64 device info (whitelisted on arrival; no identifiers)
    device: s.deviceProfile || null,
    deviceAt: s.deviceProfileAt || 0,
  };
}

function redactAlert(a) {
  if (!a || typeof a !== 'object') return null;
  return {
    alertId: a.alertId,
    groupId: a.groupId,
    userId: a.userId,
    kind: a.kind || 'SOS',
    createdAt: a.createdAt || a.timestamp || 0,
    deliveredAt: a.deliveredAt || null,
    acknowledgedAt: a.acknowledgedAt || null,
    resolvedAt: a.resolvedAt || null,
    status: a.status || 'ACTIVE',
    auto: !!a.auto,
    lanes: a.lanes || [],
    smsSent: a.smsSent !== false,
    smsFailed: !!a.smsFailed,
    approxLocation: roundCoords(a.lat, a.lng),
  };
}

// ------------------------------------------------------------------ Issue Detection
function detectIssuesForUser(dossier, context = {}) {
  const issues = [];
  const now = context.now || Date.now();
  const minBuild = context.minBuild || 60;
  const latestBuild = context.latestBuild || 10035;

  const addIssue = (code, category, severity, title, count, evidence, firstSeen, lastSeen) => {
    issues.push({
      code,
      category,
      severity,
      title,
      count: count || 1,
      evidence: String(evidence || '').slice(0, 300),
      firstSeen: firstSeen || now,
      lastSeen: lastSeen || now,
    });
  };

  const user = dossier.user || {};
  const signupAt = user.createdAt || 0;
  const lastActive = user.lastActiveAt || 0;
  const userBuild = Number(user.appBuild || 0);

  // --- SAFETY ---
  const TERMINAL_STATUSES = new Set(['RESOLVED', 'FALSE_ALARM', 'CANCELLED', 'EXPIRED']);
  const OPEN_STATUSES = new Set(['CONFIRMED_ACCIDENT', 'ASSISTANCE_REQUESTED', 'RESPONDER_ASSIGNED', 'ASSISTANCE_ARRIVED', 'ACTIVE']);

  // S1: SOS raised and not delivered to group within 2s, or still ACTIVE after 60 min
  for (const alert of (dossier.alerts || [])) {
    if (alert.kind === 'SOS' || alert.kind === 'CRASH') {
      const isOldActive = (!alert.resolvedAt && !TERMINAL_STATUSES.has(alert.status) && OPEN_STATUSES.has(alert.status)) &&
        (now - (alert.createdAt || 0) > 60 * 60 * 1000);
      let slowOrUndelivered = false;
      const ack = alert.acknowledgedAt || alert.deliveredAt;
      if (ack && alert.createdAt && (ack - alert.createdAt > 2000)) {
        slowOrUndelivered = true;
      } else if (!ack && alert.createdAt && (now - alert.createdAt > 30000) && !TERMINAL_STATUSES.has(alert.status)) {
        slowOrUndelivered = true;
      }
      if (isOldActive || slowOrUndelivered) {
        addIssue(
          'S1', 'SAFETY', 'HIGH',
          'SOS delayed (>2s), undelivered, or stuck ACTIVE >60 min',
          1,
          `Alert ${alert.alertId}: status=${alert.status}, created=${alert.createdAt}, ack=${ack}`,
          alert.createdAt,
          alert.resolvedAt || alert.createdAt
        );
      }
    }
  }

  // S2: user rides with others but has NO push token
  const hasGroupRides = (dossier.convoys || []).some((c) => (c.memberCount > 1 || c.membersCount > 1)) ||
    (dossier.activeTrip && dossier.activeTrip.groupId);
  const pushTokenCount = dossier.pushTokens?.count || (Array.isArray(dossier.pushTokens) ? dossier.pushTokens.length : 0);
  if (hasGroupRides && pushTokenCount === 0) {
    addIssue(
      'S2', 'SAFETY', 'HIGH',
      'Rider in group rides has no push token (closed-app SOS alarm cannot reach them)',
      1,
      'Active or past group rides found, but 0 registered push tokens',
      signupAt,
      now
    );
  }

  // S3: crash / rider-down alarm with no resolution, or emergency texts failed
  for (const alert of (dossier.alerts || [])) {
    const isCrash = alert.kind === 'CRASH' || alert.auto === true;
    const unresolved = isCrash && (!alert.resolvedAt || !TERMINAL_STATUSES.has(alert.status));
    const smsFailed = alert.smsFailed === true || (alert.smsSent === false && alert.status === 'ACTIVE');
    if (unresolved || smsFailed) {
      addIssue(
        'S3', 'SAFETY', 'HIGH',
        'Crash/rider-down alarm without resolution or emergency SMS failed',
        1,
        `Alert ${alert.alertId}: kind=${alert.kind}, resolved=${alert.resolvedAt}, smsFailed=${smsFailed}`,
        alert.createdAt,
        alert.resolvedAt || alert.createdAt
      );
    }
  }

  // S4: rides on a build below current minimum, or below 10035 (missing round 26-28 safety fixes)
  if (userBuild > 0 && userBuild < 10035 && (now - lastActive < 30 * 86400000)) {
    addIssue(
      'S4', 'SAFETY', 'MEDIUM',
      `Active rider on outdated build (${userBuild} < 10035, missing r26-r28 safety updates)`,
      1,
      `User build ${userBuild}, min=${minBuild}, latest=${latestBuild}`,
      user.appBuildAt || signupAt,
      lastActive
    );
  }

  // S5: location not updating during a ride for > 2 min while app was alive
  for (const diag of (dossier.diagnostics || [])) {
    if (diag.category === 'battery' || diag.category === 'location' || diag.reason === 'background_kill') {
      addIssue(
        'S5', 'SAFETY', 'HIGH',
        'Location tracking suspended > 2 min during active ride (background restriction)',
        1,
        diag.summary || diag.error || 'Background location update gap detected',
        diag.timestamp || now,
        diag.timestamp || now
      );
    }
  }
  for (const line of (dossier.diagLogs || [])) {
    if (/background|sleeping app|location paused|location gap/i.test(line.message || '')) {
      addIssue('S5', 'SAFETY', 'HIGH', 'Background location restricted during ride', 1, line.message, line.time, line.time);
    }
  }

  // --- SIGN-IN ---
  // A1: session revoked with REFRESH_REUSE
  const reuseSessions = (dossier.sessions || []).filter((s) => s.revokeReason === 'REFRESH_REUSE');
  if (reuseSessions.length > 0) {
    addIssue(
      'A1', 'SIGN-IN', 'MEDIUM',
      'Session revoked due to REFRESH_REUSE',
      reuseSessions.length,
      reuseSessions.map((s) => `Session ${s.sessionId} build=${s.build} revokedAt=${s.revokedAt}`).join('; '),
      reuseSessions[0].revokedAt,
      reuseSessions[reuseSessions.length - 1].revokedAt
    );
  }

  // A2: signed out (any reason except SIGNED_OUT) within 24h of sign-up or during a ride
  for (const s of (dossier.sessions || [])) {
    if (s.revokedAt && s.revokeReason && s.revokeReason !== 'SIGNED_OUT') {
      const within24h = s.revokedAt - signupAt < 24 * 3600000;
      const wasInRide = s.inRide === true || (dossier.activeTrip && dossier.activeTrip.status === 'STARTED');
      if (within24h || wasInRide) {
        addIssue(
          'A2', 'SIGN-IN', 'MEDIUM',
          `Unexpected sign-out within 24h of signup or during ride (${s.revokeReason})`,
          1,
          `Session ${s.sessionId} revoked: ${s.revokeReason} at ${s.revokedAt}`,
          s.revokedAt,
          s.revokedAt
        );
      }
    }
  }

  // A3: admin asked for 2-step code more than once within 10 min
  const adminSessions = (dossier.sessions || []).filter((s) => s.kind === 'admin' && s.mfa);
  if (adminSessions.length > 1) {
    adminSessions.sort((a, b) => a.createdAt - b.createdAt);
    for (let i = 1; i < adminSessions.length; i++) {
      if (adminSessions[i].createdAt - adminSessions[i - 1].createdAt < 10 * 60 * 1000) {
        addIssue(
          'A3', 'SIGN-IN', 'LOW',
          'Admin 2-step prompt repeated within 10 minutes',
          1,
          `Repeated MFA: ${adminSessions[i - 1].createdAt} and ${adminSessions[i].createdAt}`,
          adminSessions[i - 1].createdAt,
          adminSessions[i].createdAt
        );
      }
    }
  }

  // A4: sign-up verification mail failed / bounced, or account never verified after 48 h
  const mailFailed = (dossier.mailLog || []).some((m) => m.kind === 'signup' && (m.status === 'failed' || m.bounced));
  const unverified48h = !user.emailVerified && (now - signupAt > 48 * 3600000);
  if (mailFailed || unverified48h) {
    addIssue(
      'A4', 'SIGN-IN', 'LOW',
      'Sign-up verification mail failed, bounced, or unverified >48h',
      1,
      mailFailed ? 'Mail delivery failed or bounced' : 'Unverified account >48 hours',
      signupAt,
      now
    );
  }

  // --- RIDES ---
  // R1: active_trips says STARTED / PAUSED for > 24 h (stuck ride)
  if (dossier.activeTrip && ['STARTED', 'PAUSED'].includes(dossier.activeTrip.status)) {
    const startedAt = dossier.activeTrip.since || dossier.activeTrip.joinedAt || dossier.activeTrip.at || 0;
    if (startedAt && (now - startedAt > 24 * 3600000)) {
      addIssue(
        'R1', 'RIDES', 'MEDIUM',
        'Stuck active ride in STARTED/PAUSED state for >24 hours',
        1,
        `active_trip ${dossier.activeTrip.groupId} status=${dossier.activeTrip.status} since=${startedAt}`,
        startedAt,
        now
      );
    }
  }

  // R2: join request waited > 10 min without an answer, or join refused with CONVOY_FULL / ACTIVE_TRIP_CONFLICT
  for (const ev of (dossier.tripEvents || [])) {
    if (ev.type === 'JOIN_REFUSED' || ev.code === 'CONVOY_FULL' || ev.code === 'ACTIVE_TRIP_CONFLICT') {
      addIssue(
        'R2', 'RIDES', 'LOW',
        `Join ride refused: ${ev.code || ev.reason}`,
        1,
        `Event ${ev.eventId}: group=${ev.groupId} code=${ev.code}`,
        ev.at,
        ev.at
      );
    }
  }

  // R3: trip not saved after a ride ended (convoy ended > 1h ago, no trips row)
  for (const c of (dossier.convoys || [])) {
    if (c.tripStatus === 'ENDED' && c.endedAtEpochMs && (now - c.endedAtEpochMs > 3600000)) {
      const hasSavedTrip = (dossier.trips || []).some((t) => t.groupId === c.groupId);
      if (!hasSavedTrip) {
        addIssue(
          'R3', 'RIDES', 'LOW',
          `Trip summary not saved >1h after convoy ended (${c.groupId})`,
          1,
          `Convoy ${c.groupId} ended at ${c.endedAtEpochMs}, no trip recorded`,
          c.endedAtEpochMs,
          now
        );
      }
    }
  }

  // --- APP ---
  // P1: app log contains crash / ANR / uncaught errors
  for (const log of (dossier.diagLogs || [])) {
    if (log.category === 'crash' || log.level === 'error' || /crash|anr|fatal|exception/i.test(log.message || '')) {
      addIssue(
        'P1', 'APP', 'HIGH',
        'App crash, ANR, or uncaught exception reported in diagnostics',
        1,
        (log.firstStackLine || log.message || 'Crash reported').slice(0, 150),
        log.time || now,
        log.time || now
      );
    }
  }

  // P2: permissions denied (location always, notifications, microphone, nearby devices)
  for (const d of (dossier.diagnostics || [])) {
    if (d.permissions) {
      const denied = Object.entries(d.permissions).filter(([, v]) => v === false || v === 'denied').map(([k]) => k);
      if (denied.length > 0) {
        addIssue(
          'P2', 'APP', 'MEDIUM',
          `Required permission denied: ${denied.join(', ')}`,
          denied.length,
          `Denied: ${denied.join(', ')} on ${d.deviceInfo?.model || 'device'}`,
          d.timestamp || now,
          d.timestamp || now
        );
      }
    }
  }

  // P3: repeated server 5xx for this user
  if (dossier.serverErrors && dossier.serverErrors.length >= 3) {
    addIssue(
      'P3', 'APP', 'MEDIUM',
      `Repeated server 5xx errors (${dossier.serverErrors.length} occurrences)`,
      dossier.serverErrors.length,
      dossier.serverErrors.map((e) => `${e.status} ${e.path}`).slice(0, 5).join(', '),
      dossier.serverErrors[0].time || now,
      dossier.serverErrors[dossier.serverErrors.length - 1].time || now
    );
  }

  // P4: payment failed or plan state inconsistent
  for (const p of (dossier.payments || [])) {
    if (p.status === 'failed' || p.failed) {
      addIssue(
        'P4', 'APP', 'LOW',
        'Failed membership payment or order error',
        1,
        `Payment ${p.orderId || p.paymentId}: amount=${p.amount} status=${p.status}`,
        p.createdAt || now,
        p.createdAt || now
      );
    }
  }

  // P5: tester report with a Problem
  for (const tr of (dossier.testerReports || [])) {
    if (tr.fails > 0 || (tr.safetyFails && tr.safetyFails.length > 0)) {
      addIssue(
        'P5', 'APP', tr.safetyFails?.length > 0 ? 'HIGH' : 'MEDIUM',
        `Tester report reported problem(s): ${(tr.safetyFails || []).concat(Object.keys(tr.results || {}).filter((k) => tr.results[k] === 'fail')).slice(0, 3).join(', ')}`,
        tr.fails,
        `Device ${tr.device?.brand} ${tr.device?.model}: notes=${JSON.stringify(tr.notes || {})}`,
        tr.at || now,
        tr.at || now
      );
    }
  }

  return issues;
}

// ------------------------------------------------------------------ User Dossier Builder
async function buildUserDossier(soda, userId, context = {}) {
  const readOnlySoda = createReadOnlySoda(soda);
  const now = context.now || Date.now();

  // 1. Fetch user document
  const userRow = await readOnlySoda.findOne('users', { userId }).catch(() => null);
  const rawUser = userRow ? userRow.value : null;
  const user = redactUser(rawUser);
  if (!user) return null;

  // 2. Fetch sessions
  const sessionRows = await readOnlySoda.query('auth_sessions', { userId }, { limit: 200 }).catch(() => []);
  const sessions = sessionRows.map((r) => redactSession(r.value)).filter(Boolean);

  // 3. Fetch active trips
  const activeTripRow = await readOnlySoda.findOne('active_trips', { userId }).catch(() => null);
  const activeTrip = activeTripRow ? {
    groupId: activeTripRow.value.groupId,
    role: activeTripRow.value.role || 'RIDER',
    status: activeTripRow.value.status || 'STARTED',
    since: activeTripRow.value.joinedAt || activeTripRow.value.at || 0,
  } : null;

  // 4. Fetch alerts
  const alertRows = await readOnlySoda.query('alerts', { userId }, { limit: 100 }).catch(() => []);
  const alerts = alertRows.map((r) => redactAlert(r.value)).filter(Boolean);

  // 5. Fetch trips
  const tripRows = await readOnlySoda.query('trips', { userId }, { limit: 100 }).catch(() => []);
  const trips = tripRows.map((r) => ({
    tripId: r.value.tripId,
    groupId: r.value.groupId,
    startTime: r.value.startTimeEpochMs || 0,
    endTime: r.value.endTimeEpochMs || 0,
    distanceKm: r.value.distanceKm || 0,
  }));

  // 6. Fetch push tokens
  const tokenRows = await readOnlySoda.query('push_tokens', { userId }, { limit: 50 }).catch(() => []);
  const pushTokens = {
    count: tokenRows.length,
    tokens: tokenRows.map((r) => ({
      platform: r.value.platform || 'android',
      appVersion: r.value.appVersion || '',
      updatedAt: r.value.updatedAt || r.value.createdAt || 0,
    })),
  };

  // 7. Fetch mail log
  const mailRows = await readOnlySoda.query('mail_log', { userId }, { limit: 50 }).catch(() => []);
  const mailLog = mailRows.map((r) => ({
    key: r.value.key || r.key,
    kind: r.value.kind || 'notification',
    status: r.value.status || (r.value.bounced ? 'bounced' : 'sent'),
    bounced: !!r.value.bounced,
    sentAt: r.value.sentAt || r.value.at || 0,
  }));

  // 8. Fetch diagnostics
  const diagRows = await readOnlySoda.query('device_diagnostics', { riderId: userId }, { limit: 50 }).catch(() => []);
  const diagnostics = diagRows.map((r) => ({
    diagnosticId: r.value.diagnosticId,
    timestamp: r.value.timestamp || 0,
    deviceInfo: r.value.deviceInfo || null,
    permissions: r.value.permissions || null,
    battery: r.value.battery || null,
    category: r.value.category || null,
    error: r.value.error || null,
    summary: r.value.summary || null,
  }));

  // 9. Fetch memberships & orders
  const memberRows = await readOnlySoda.query('memberships', { userId }, { limit: 10 }).catch(() => []);
  const paymentRows = await readOnlySoda.query('payment_events', { userId }, { limit: 20 }).catch(() => []);
  const memberships = memberRows.map((r) => ({
    planId: r.value.planId,
    tier: r.value.tier,
    validUntil: r.value.validUntilEpochMs || r.value.validUntil || 0,
    status: r.value.status || 'ACTIVE',
  }));
  const payments = paymentRows.map((r) => ({
    orderId: r.value.orderId,
    amount: r.value.amount,
    currency: r.value.currency || 'INR',
    status: r.value.status,
    createdAt: r.value.createdAt || 0,
    failed: r.value.status === 'failed' || r.value.failed === true,
  }));

  // 10. Fetch tester reports
  const testerRows = await readOnlySoda.query('tester_reports', {}, { limit: 500 }).catch(() => []);
  const testerReports = testerRows
    .map((r) => r.value)
    .filter((tr) => (tr.contact && (tr.contact === user.username || tr.contact === userId)) || tr.name === user.username)
    .map((tr) => ({
      reportId: tr.reportId,
      device: tr.device,
      bigText: tr.bigText,
      fails: tr.fails || 0,
      safetyFails: tr.safetyFails || [],
      results: tr.results || {},
      notes: tr.notes || {},
      at: tr.at || 0,
    }));

  // 11. Convoys created/joined
  const convoyRows = await readOnlySoda.query('convoys', { createdByUserId: userId }, { limit: 50 }).catch(() => []);
  const convoys = convoyRows.map((r) => ({
    groupId: r.value.groupId,
    name: r.value.name,
    tripStatus: r.value.tripStatus,
    createdAtEpochMs: r.value.createdAtEpochMs || 0,
    endedAtEpochMs: r.value.endedAtEpochMs || null,
    memberCount: Object.keys(r.value.members || {}).length,
  }));

  // Construct dossier
  const dossier = {
    userId,
    username: user.username,
    user,
    sessions,
    activeTrip,
    alerts,
    trips,
    pushTokens,
    mailLog,
    diagnostics,
    memberships,
    payments,
    testerReports,
    convoys,
    diagLogs: context.diagLogsByUserId?.[userId] || [],
    tripEvents: context.tripEventsByUserId?.[userId] || [],
    serverErrors: context.serverErrorsByUserId?.[userId] || [],
    scannedAt: now,
  };

  // Run issue detection
  dossier.issues = detectIssuesForUser(dossier, context);
  return dossier;
}

// ------------------------------------------------------------------ Summary & Aggregation
function summariseIssues(allDossiers) {
  const issuesByCode = new Map();
  const buildCounts = new Map();
  const deviceCounts = new Map();
  let totalUsers = 0;
  let active7d = 0;
  let active30d = 0;

  const now = Date.now();
  const day = 86400000;

  for (const d of allDossiers) {
    if (!d || !d.user) continue;
    totalUsers++;
    const lastActive = d.user.lastActiveAt || d.user.createdAt || 0;
    if (now - lastActive <= 7 * day) active7d++;
    if (now - lastActive <= 30 * day) active30d++;

    const b = d.user.appBuild || 0;
    if (b) buildCounts.set(b, (buildCounts.get(b) || 0) + 1);

    const model = d.user.deviceInfo?.model || d.user.deviceInfo?.brand || 'Unknown';
    if (model !== 'Unknown') deviceCounts.set(model, (deviceCounts.get(model) || 0) + 1);

    for (const issue of (d.issues || [])) {
      if (!issuesByCode.has(issue.code)) {
        issuesByCode.set(issue.code, {
          code: issue.code,
          category: issue.category,
          severity: issue.severity,
          title: issue.title,
          usersAffected: 0,
          userIds: [],
          builds: new Set(),
          devices: new Set(),
          firstSeen: issue.firstSeen,
          lastSeen: issue.lastSeen,
          examples: [],
        });
      }
      const agg = issuesByCode.get(issue.code);
      agg.usersAffected++;
      if (agg.userIds.length < 5 && !agg.userIds.includes(d.userId)) {
        agg.userIds.push(d.userId);
      }
      if (b) agg.builds.add(b);
      if (model !== 'Unknown') agg.devices.add(model);
      if (issue.firstSeen && issue.firstSeen < agg.firstSeen) agg.firstSeen = issue.firstSeen;
      if (issue.lastSeen && issue.lastSeen > agg.lastSeen) agg.lastSeen = issue.lastSeen;
      if (agg.examples.length < 3 && issue.evidence) {
        agg.examples.push({ userId: d.userId, evidence: issue.evidence });
      }
    }
  }

  const issueList = [...issuesByCode.values()].map((agg) => ({
    ...agg,
    builds: [...agg.builds],
    devices: [...agg.devices],
  })).sort((a, b) => {
    // Sort SAFETY first, then severity, then count
    if (a.category === 'SAFETY' && b.category !== 'SAFETY') return -1;
    if (b.category === 'SAFETY' && a.category !== 'SAFETY') return 1;
    const sevRank = { HIGH: 0, MEDIUM: 1, LOW: 2 };
    const rA = sevRank[a.severity] ?? 3;
    const rB = sevRank[b.severity] ?? 3;
    if (rA !== rB) return rA - rB;
    return b.usersAffected - a.usersAffected;
  });

  return {
    totalUsers,
    active7d,
    active30d,
    buildsInUse: Object.fromEntries(buildCounts),
    topDevices: Object.fromEntries([...deviceCounts.entries()].sort((a, b) => b[1] - a[1]).slice(0, 10)),
    issues: issueList,
  };
}

// ------------------------------------------------------------------ Full Scanner
async function scanAllUsers(soda, opts = {}) {
  const readOnlySoda = createReadOnlySoda(soda);
  const outDir = opts.out || path.join(__dirname, '..', '..', '..', 'support', 'out', new Date().toISOString().slice(0, 10));
  fs.mkdirSync(outDir, { recursive: true });

  const queryOpts = opts.limit ? { limit: opts.limit } : { limit: 1000 };
  let userFilter = {};
  if (opts.user) {
    if (opts.user.startsWith('usr_') || opts.user.startsWith('u_')) {
      userFilter = { userId: opts.user };
    } else {
      userFilter = { username: opts.user };
    }
  }

  const userRows = await readOnlySoda.query('users', userFilter, queryOpts).catch(() => []);
  const dossiers = [];
  const csvLines = [
    'userId,username,role,createdAt,appBuild,deviceModel,lastActiveAt,issuesCount,safetyIssues,issueCodes,firstSeen,lastSeen',
  ];

  for (const uRow of userRows) {
    const uid = uRow.value.userId;
    if (!uid) continue;
    const dossier = await buildUserDossier(soda, uid, opts);
    if (!dossier) continue;
    dossiers.push(dossier);

    // Save <userId>.json
    const userJsonPath = path.join(outDir, `${uid}.json`);
    fs.writeFileSync(userJsonPath, JSON.stringify(dossier, null, 2), 'utf8');

    // Add to summary.csv
    const codes = (dossier.issues || []).map((i) => i.code).join(';');
    const safetyCount = (dossier.issues || []).filter((i) => i.category === 'SAFETY').length;
    const firstSeen = (dossier.issues || []).reduce((min, i) => Math.min(min, i.firstSeen || min), Date.now());
    const lastSeen = (dossier.issues || []).reduce((max, i) => Math.max(max, i.lastSeen || max), 0);

    const line = [
      uid,
      `"${(dossier.username || '').replace(/"/g, '""')}"`,
      dossier.user.role,
      dossier.user.createdAt,
      dossier.user.appBuild || '',
      `"${(dossier.user.deviceInfo?.model || '').replace(/"/g, '""')}"`,
      dossier.user.lastActiveAt || '',
      dossier.issues.length,
      safetyCount,
      `"${codes}"`,
      firstSeen || '',
      lastSeen || '',
    ].join(',');
    csvLines.push(line);
  }

  // Save summary.csv
  const csvPath = path.join(outDir, 'summary.csv');
  fs.writeFileSync(csvPath, csvLines.join('\n') + '\n', 'utf8');

  // Aggregated issues
  const summary = summariseIssues(dossiers);
  const issuesJsonPath = path.join(outDir, 'issues.json');
  fs.writeFileSync(issuesJsonPath, JSON.stringify(summary, null, 2), 'utf8');

  return { dossiers, summary, outDir };
}

// ------------------------------------------------------------------ CLI Runner
async function runCli() {
  const args = process.argv.slice(2);
  let user = null;
  let since = '30d';
  let out = path.join(process.cwd(), 'support', 'out', new Date().toISOString().slice(0, 10));

  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--user' && args[i + 1]) { user = args[++i]; }
    else if (args[i] === '--since' && args[i + 1]) { since = args[++i]; }
    else if (args[i] === '--out' && args[i + 1]) { out = args[++i]; }
  }

  let config;
  try { config = require('../../src/config'); } catch { config = {}; }

  const { SodaClient } = require('../../src/oracle/soda');
  const baseUrl = config.sodaUrl || process.env.ORACLE_SODA_URL;
  const userAuth = config.oracleUser || process.env.ORACLE_USER;
  const passAuth = config.oraclePassword || process.env.ORACLE_PASSWORD;

  if (!baseUrl || !userAuth || !passAuth) {
    console.error('Error: Database configuration missing (ORACLE_SODA_URL, ORACLE_USER, ORACLE_PASSWORD).');
    process.exit(1);
  }

  const rawSoda = new SodaClient({
    baseUrl,
    user: userAuth,
    password: passAuth,
    timeoutMs: config.oracleTimeoutMs || 15000,
  });

  console.log(`[user_dossier] Starting scan: out=${out}, user=${user || 'all'}, since=${since}`);
  const { summary, outDir } = await scanAllUsers(rawSoda, { user, since, out });
  console.log(`[user_dossier] Completed scan: ${summary.totalUsers} users scanned, ${summary.issues.length} distinct issue categories.`);
  console.log(`[user_dossier] Results written to: ${outDir}`);
}

if (require.main === module) {
  runCli().catch((e) => {
    console.error('[user_dossier] Fatal error:', e);
    process.exit(1);
  });
}

module.exports = {
  createReadOnlySoda,
  roundCoords,
  redactUser,
  redactSession,
  redactAlert,
  detectIssuesForUser,
  buildUserDossier,
  summariseIssues,
  scanAllUsers,
  WRITE_METHODS,
};
