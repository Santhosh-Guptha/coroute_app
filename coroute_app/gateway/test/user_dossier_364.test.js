'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');

const { MemorySoda } = require('../src/oracle/memory_soda');
const {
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
} = require('../tool/support/user_dossier');

test('user_dossier: createReadOnlySoda blocks every write method', async () => {
  const soda = new MemorySoda();
  const readOnly = createReadOnlySoda(soda);

  for (const method of WRITE_METHODS) {
    assert.throws(
      () => {
        readOnly[method]();
      },
      /READ_ONLY_GUARD/,
      `Expected ${method} to be blocked with READ_ONLY_GUARD`
    );
  }

  // But read operations (findOne, query) are permitted
  await soda.insert('users', { userId: 'u_test1', username: 'rider_one' });
  const row = await readOnly.findOne('users', { userId: 'u_test1' });
  assert.equal(row?.value?.userId, 'u_test1');
  assert.equal(row?.value?.username, 'rider_one');
});

test('user_dossier: redaction strips all PII and rounds coordinates', () => {
  // Coords rounded to 2 decimals (~1 km)
  const c = roundCoords(17.439812, 78.384712);
  assert.deepEqual(c, { lat: 17.44, lng: 78.38 });
  assert.equal(roundCoords(null, 78.38), null);

  // User redaction: no email, phone, medical, emergency contacts
  const rawUser = {
    userId: 'u_123',
    username: 'roaddrifter',
    email: 'secret@rider.com',
    phone: '+919876543210',
    bloodGroup: 'O+',
    allergies: 'Penicillin',
    emergencyContacts: [{ name: 'Spouse', phone: '+919999999999' }],
    role: 'RIDER',
    status: 'ACTIVE',
    createdAt: 1700000000000,
    emailVerified: true,
    appBuild: 10035,
    deviceInfo: { model: 'Pixel 8', brand: 'Google' },
  };
  const safeUser = redactUser(rawUser);
  assert.equal(safeUser.userId, 'u_123');
  assert.equal(safeUser.username, 'roaddrifter');
  assert.equal(safeUser.email, undefined);
  assert.equal(safeUser.phone, undefined);
  assert.equal(safeUser.bloodGroup, undefined);
  assert.equal(safeUser.allergies, undefined);
  assert.equal(safeUser.emergencyContacts, undefined);
  assert.equal(safeUser.appBuild, 10035);

  // Session redaction: no tokens or hashes
  const rawSession = {
    sessionId: 'sess_123',
    userId: 'u_123',
    refreshTokenHash: 'hash_secret',
    tokenSignature: 'sig_secret',
    kind: 'app',
    createdAt: 1700000000000,
    revokedAt: 1700001000000,
    revokeReason: 'REFRESH_REUSE',
    refreshCounter: 3,
    build: 10034,
  };
  const safeSession = redactSession(rawSession);
  assert.equal(safeSession.sessionId, 'sess_123');
  assert.equal(safeSession.refreshTokenHash, undefined);
  assert.equal(safeSession.tokenSignature, undefined);
  assert.equal(safeSession.revokeReason, 'REFRESH_REUSE');
  assert.equal(safeSession.build, 10034);

  // Alert redaction: coordinates rounded, no exact lat/lng
  const rawAlert = {
    alertId: 'al_999',
    userId: 'u_123',
    kind: 'SOS',
    lat: 12.971598,
    lng: 77.594562,
    status: 'ACTIVE',
    createdAt: 1700000000000,
  };
  const safeAlert = redactAlert(rawAlert);
  assert.equal(safeAlert.alertId, 'al_999');
  assert.equal(safeAlert.lat, undefined);
  assert.equal(safeAlert.lng, undefined);
  assert.deepEqual(safeAlert.approxLocation, { lat: 12.97, lng: 77.59 });
});

test('user_dossier: detectIssuesForUser detects SAFETY issues (S1-S5)', () => {
  const now = 1700000000000;

  // S1: SOS slow or stuck active > 60 min
  const dossierS1 = {
    user: { userId: 'u_s1', createdAt: now - 3600000 },
    alerts: [
      { alertId: 'al_1', kind: 'SOS', status: 'ACTIVE', createdAt: now - 70 * 60 * 1000 },
    ],
  };
  const issuesS1 = detectIssuesForUser(dossierS1, { now });
  assert.ok(issuesS1.some((i) => i.code === 'S1'));

  // S2: in group rides but no push tokens
  const dossierS2 = {
    user: { userId: 'u_s2', createdAt: now - 3600000 },
    convoys: [{ groupId: 'grp_1', memberCount: 5 }],
    pushTokens: { count: 0, tokens: [] },
  };
  const issuesS2 = detectIssuesForUser(dossierS2, { now });
  assert.ok(issuesS2.some((i) => i.code === 'S2'));

  // S3: crash alarm unresolved or emergency SMS failed
  const dossierS3 = {
    user: { userId: 'u_s3', createdAt: now - 3600000 },
    alerts: [
      { alertId: 'al_crash', kind: 'CRASH', auto: true, status: 'ACTIVE', smsFailed: true, createdAt: now - 10000 },
    ],
  };
  const issuesS3 = detectIssuesForUser(dossierS3, { now });
  assert.ok(issuesS3.some((i) => i.code === 'S3'));

  // S4: active user on build < 10035
  const dossierS4 = {
    user: { userId: 'u_s4', appBuild: 10034, lastActiveAt: now - 1000, createdAt: now - 86400000 },
  };
  const issuesS4 = detectIssuesForUser(dossierS4, { now });
  assert.ok(issuesS4.some((i) => i.code === 'S4'));

  // S5: location suspended > 2 min during ride (battery/background kill)
  const dossierS5 = {
    user: { userId: 'u_s5', createdAt: now - 3600000 },
    diagnostics: [
      { category: 'battery', reason: 'background_kill', summary: 'OS terminated foreground service', timestamp: now - 2000 },
    ],
  };
  const issuesS5 = detectIssuesForUser(dossierS5, { now });
  assert.ok(issuesS5.some((i) => i.code === 'S5'));
});

test('user_dossier: detectIssuesForUser detects SIGN-IN, RIDES, and APP issues (A1-A4, R1-R3, P1-P5)', () => {
  const now = 1700000000000;

  // A1: session revoked with REFRESH_REUSE
  const dossierA1 = {
    user: { userId: 'u_a1', createdAt: now - 86400000 },
    sessions: [{ sessionId: 's_reuse', revokeReason: 'REFRESH_REUSE', revokedAt: now - 5000, build: 10035 }],
  };
  const issuesA1 = detectIssuesForUser(dossierA1, { now });
  assert.ok(issuesA1.some((i) => i.code === 'A1'));

  // A2: signed out unexpectedly within 24h of signup
  const dossierA2 = {
    user: { userId: 'u_a2', createdAt: now - 3600000 },
    sessions: [{ sessionId: 's_kick', revokeReason: 'SESSION_INVALID', revokedAt: now - 1800000 }],
  };
  const issuesA2 = detectIssuesForUser(dossierA2, { now });
  assert.ok(issuesA2.some((i) => i.code === 'A2'));

  // A3: repeated admin MFA within 10 min
  const dossierA3 = {
    user: { userId: 'u_a3', role: 'ADMIN', createdAt: now - 86400000 },
    sessions: [
      { sessionId: 's_mfa1', kind: 'admin', mfa: true, createdAt: now - 8 * 60 * 1000 },
      { sessionId: 's_mfa2', kind: 'admin', mfa: true, createdAt: now - 2 * 60 * 1000 },
    ],
  };
  const issuesA3 = detectIssuesForUser(dossierA3, { now });
  assert.ok(issuesA3.some((i) => i.code === 'A3'));

  // A4: signup verification mail bounced / unverified > 48h
  const dossierA4 = {
    user: { userId: 'u_a4', emailVerified: false, createdAt: now - 50 * 3600000 },
    mailLog: [{ kind: 'signup', status: 'failed', bounced: true }],
  };
  const issuesA4 = detectIssuesForUser(dossierA4, { now });
  assert.ok(issuesA4.some((i) => i.code === 'A4'));

  // R1: active trip stuck > 24h
  const dossierR1 = {
    user: { userId: 'u_r1' },
    activeTrip: { groupId: 'g_stuck', status: 'STARTED', since: now - 26 * 3600000 },
  };
  const issuesR1 = detectIssuesForUser(dossierR1, { now });
  assert.ok(issuesR1.some((i) => i.code === 'R1'));

  // R2: join refused with ACTIVE_TRIP_CONFLICT
  const dossierR2 = {
    user: { userId: 'u_r2' },
    tripEvents: [{ type: 'JOIN_REFUSED', code: 'ACTIVE_TRIP_CONFLICT', at: now - 1000 }],
  };
  const issuesR2 = detectIssuesForUser(dossierR2, { now });
  assert.ok(issuesR2.some((i) => i.code === 'R2'));

  // R3: convoy ended > 1h ago, no saved trip
  const dossierR3 = {
    user: { userId: 'u_r3' },
    convoys: [{ groupId: 'g_ended', tripStatus: 'ENDED', endedAtEpochMs: now - 2 * 3600000 }],
    trips: [],
  };
  const issuesR3 = detectIssuesForUser(dossierR3, { now });
  assert.ok(issuesR3.some((i) => i.code === 'R3'));

  // P1: crash in diag logs
  const dossierP1 = {
    user: { userId: 'u_p1' },
    diagLogs: [{ category: 'crash', level: 'error', message: 'Fatal crash in RideService', time: now - 2000 }],
  };
  const issuesP1 = detectIssuesForUser(dossierP1, { now });
  assert.ok(issuesP1.some((i) => i.code === 'P1'));

  // P2: permissions denied
  const dossierP2 = {
    user: { userId: 'u_p2' },
    diagnostics: [{ permissions: { location_always: false, notifications: false } }],
  };
  const issuesP2 = detectIssuesForUser(dossierP2, { now });
  assert.ok(issuesP2.some((i) => i.code === 'P2'));

  // P3: repeated server 5xx
  const dossierP3 = {
    user: { userId: 'u_p3' },
    serverErrors: [
      { status: 500, path: '/api/trips' },
      { status: 500, path: '/api/trips' },
      { status: 502, path: '/api/trips' },
    ],
  };
  const issuesP3 = detectIssuesForUser(dossierP3, { now });
  assert.ok(issuesP3.some((i) => i.code === 'P3'));

  // P4: payment failed
  const dossierP4 = {
    user: { userId: 'u_p4' },
    payments: [{ orderId: 'ord_123', amount: 499, status: 'failed' }],
  };
  const issuesP4 = detectIssuesForUser(dossierP4, { now });
  assert.ok(issuesP4.some((i) => i.code === 'P4'));

  // P5: tester report with fail
  const dossierP5 = {
    user: { userId: 'u_p5', username: 'tester_joe' },
    testerReports: [{ reportId: 'rep_1', name: 'tester_joe', fails: 2, safetyFails: ['S1_SOS_DELAY'] }],
  };
  const issuesP5 = detectIssuesForUser(dossierP5, { now });
  assert.ok(issuesP5.some((i) => i.code === 'P5'));
});

test('user_dossier: scanAllUsers writes dossiers, summary.csv and issues.json without writes to database', async () => {
  const soda = new MemorySoda();
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'dossier-test-'));

  try {
    const now = Date.now();
    // Seed 2 users
    await soda.insert('users', {
      userId: 'usr_safe',
      username: 'good_rider',
      role: 'RIDER',
      status: 'ACTIVE',
      createdAt: now - 86400000,
      emailVerified: true,
      appBuild: 10035,
      lastActiveAt: now - 1000,
      deviceInfo: { brand: 'Samsung', model: 'Galaxy S23' },
    });
    await soda.insert('push_tokens', {
      userId: 'usr_safe',
      platform: 'android',
      appVersion: '3.55.0+10035',
      createdAt: now - 86400000,
    });

    await soda.insert('users', {
      userId: 'usr_troubled',
      username: 'buggy_rider',
      role: 'RIDER',
      status: 'ACTIVE',
      createdAt: now - 86400000,
      emailVerified: false,
      appBuild: 10030, // Old build S4
      lastActiveAt: now - 5000,
      deviceInfo: { brand: 'OnePlus', model: 'Nord' },
    });
    // Give troubled user a session revoked with REFRESH_REUSE (A1)
    await soda.insert('auth_sessions', {
      sessionId: 'sess_bad',
      userId: 'usr_troubled',
      kind: 'app',
      revokeReason: 'REFRESH_REUSE',
      revokedAt: now - 3600000,
      build: 10030,
    });

    const res = await scanAllUsers(soda, { out: tmpDir, now });
    assert.equal(res.summary.totalUsers, 2);
    assert.equal(res.summary.active30d, 2);

    // Verify written files
    assert.ok(fs.existsSync(path.join(tmpDir, 'usr_safe.json')));
    assert.ok(fs.existsSync(path.join(tmpDir, 'usr_troubled.json')));
    assert.ok(fs.existsSync(path.join(tmpDir, 'summary.csv')));
    assert.ok(fs.existsSync(path.join(tmpDir, 'issues.json')));

    const summaryCsv = fs.readFileSync(path.join(tmpDir, 'summary.csv'), 'utf8');
    assert.match(summaryCsv, /usr_safe,"good_rider",RIDER/);
    assert.match(summaryCsv, /usr_troubled,"buggy_rider",RIDER/);
    assert.match(summaryCsv, /S4|A1/);

    const issuesJson = JSON.parse(fs.readFileSync(path.join(tmpDir, 'issues.json'), 'utf8'));
    assert.equal(issuesJson.totalUsers, 2);
    const codes = issuesJson.issues.map((i) => i.code);
    assert.ok(codes.includes('S4'));
    assert.ok(codes.includes('A1'));
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});
