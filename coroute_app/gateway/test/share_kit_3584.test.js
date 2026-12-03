'use strict';
process.env.NODE_ENV = 'test';
process.env.PUBLIC_ORIGIN = 'https://coroute.test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'share.admin@coroute.test';
process.env.GUARDIAN_ENABLED = 'true';

const { test, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');

const { boot } = require('./_helpers');
const { CATALOG } = require('../src/feature_flags');
const { TemplateStore, validateFields } = require('../src/templates');
const { renderBrandedEmail } = require('../src/email_layout');
const { SHARE_KIT_DEFINITIONS } = require('../src/share_kit_definitions');
const { buildShareKitEmail, TEMPLATE_BY_KIND } = require('../src/share_kit_emails');
const { buildOfferEmail } = require('../src/offer_emails');
const { render: renderSecurityEmail } = require('../src/security_emails');
const { LifecycleEmails } = require('../src/lifecycle_emails');
const { WeeklySummary } = require('../src/business/summary');
const { OgRenderer, sanitizeOgSpec, MAX_PNG_BYTES } = require('../src/og_renderer');

const cleanup = [];
after(async () => {
  for (const fn of cleanup) await fn().catch(() => {});
});

test('pure: 4 Share Kit feature flags exist & default ON (switchable)', () => {
  for (const id of ['shareKit', 'dynamicOgImages', 'tripCardCustom', 'brandedEmails']) {
    const f = CATALOG.find((x) => x.id === id);
    assert.ok(f, `Missing feature flag ${id}`);
    // ON by default (owner, 3 Dec 2026); still an admin switch, not locked.
    assert.equal(f.defaultOn, true, `${id} must default ON`);
    assert.equal(f.locked, false, `${id} must stay switchable`);
  }
});

test('pure: Share Kit template definitions cover all 7 items × 3 languages and enforce rules', async () => {
  const store = new TemplateStore();
  for (const [id, def] of Object.entries(SHARE_KIT_DEFINITIONS)) {
    const en = await store.fields(id, { lang: 'en' });
    const hi = await store.fields(id, { lang: 'hi' });
    const te = await store.fields(id, { lang: 'te' });
    assert.ok(en && Object.keys(en).length > 0, `${id} en missing`);
    assert.ok(hi && Object.keys(hi).length > 0, `${id} hi missing`);
    assert.ok(te && Object.keys(te).length > 0, `${id} te missing`);
    assert.equal(validateFields(id, en).errors.length, 0, `${id} en invalid`);
    assert.equal(validateFields(id, hi).errors.length, 0, `${id} hi invalid`);
    assert.equal(validateFields(id, te).errors.length, 0, `${id} te invalid`);
    if (def.channel === 'message') {
      assert.ok(/^\*[^*\n]+\*/.test(en.text), `${id} en must start bold`);
      assert.ok(/^\*[^*\n]+\*/.test(hi.text), `${id} hi must start bold`);
      assert.ok(/^\*[^*\n]+\*/.test(te.text), `${id} te must start bold`);
      assert.ok(en.text.split('\n').length <= 5, `${id} en too many lines`);
    }
  }
  assert.equal(SHARE_KIT_DEFINITIONS.share_guardian_image, undefined, 'Guardian must have no image template');

  // Reject unknown variable and Play-restricted terms on share messages
  const badVar = validateFields('share_ride_invite_msg', { text: '*Ride*\n{{hackVar}}\n{{link}}' });
  assert.ok(badVar.errors.some((e) => e.includes('unknown variable')), 'must refuse unknown variable');
  const badPrice = validateFields('share_ride_invite_msg', { text: '*Ride*\nBuy pass ₹99\n{{link}}' });
  assert.ok(badPrice.errors.length > 0, 'must refuse price/buy terms in share messages');
  const badFormat = validateFields('share_ride_invite_msg', { text: 'Not bold line\n{{link}}' });
  assert.ok(badFormat.errors.length > 0, 'must require bold first line');
});

test('pure: unified email_layout & all Share Kit + security + marketing + summary email builders', async () => {
  const mkt = renderBrandedEmail({
    subject: 'Weekend plans',
    preheader: 'Fresh offer for crews',
    heading: 'Group rides',
    intro: 'Save on group passes.',
    cta: { label: 'Open plans', url: 'https://coroute.in/plans' },
    unsubscribeUrl: 'https://coroute.in/email/unsubscribe?t=1',
    origin: 'https://coroute.in',
    category: 'marketing',
  });
  assert.ok(mkt.html.includes('max-width:600px'));
  assert.ok(mkt.html.includes('<!--[if mso]>'));
  assert.ok(mkt.html.includes('prefers-color-scheme: dark'));
  assert.ok(mkt.html.includes('Unsubscribe'));
  assert.ok(mkt.text.includes('Open plans: https://coroute.in/plans'));

  // Transactional / security never carry an unsubscribe link even if passed
  const sec = renderBrandedEmail({
    subject: 'Code',
    heading: 'Code',
    intro: 'Your code is 123456',
    unsubscribeUrl: 'https://coroute.in/email/unsubscribe?bad=1',
    category: 'security',
  });
  assert.ok(!sec.html.includes('unsubscribe?bad=1'));

  // Security template branded ON vs OFF (OFF keeps legacy no-<img> contract)
  const secLegacy = renderSecurityEmail('ride_signin_code', { name: 'Asha', device: 'Pixel', otherDevice: 'OnePlus', code: '654321', minutes: 10 }, { origin: 'https://coroute.in', branded: false });
  assert.ok(!/<img/i.test(secLegacy.html));
  const secBranded = renderSecurityEmail('ride_signin_code', { name: 'Asha', device: 'Pixel', otherDevice: 'OnePlus', code: '654321', minutes: 10 }, { origin: 'https://coroute.in', branded: true });
  assert.ok(secBranded.html.includes('<!--[if mso]>'));
  assert.ok(secBranded.html.includes('654321'));

  // Offer email branded ON
  const offer = buildOfferEmail({
    subject: 'Save 30%',
    heading: 'Weekend Offer',
    content: [{ type: 'p', text: 'Plan your next trip.' }],
    coupon: { code: 'RIDE30', headline: '30% off' },
    origin: 'https://coroute.in',
    unsubscribeUrl: 'https://coroute.in/email/unsubscribe',
    accountUrl: 'https://coroute.in/account',
    branded: true,
  });
  assert.ok(offer.html.includes('RIDE30'));
  assert.ok(offer.html.includes('Unsubscribe'));
  assert.ok(offer.html.includes('<!--[if mso]>'));

  // Share Kit emails for every kind (F3: all required vars present + *Url CTA verified + missing var refused)
  const tpls = new TemplateStore();
  const fullVars = {
    host: 'Anu',
    name: 'Asha',
    firstName: 'Asha',
    riderFirstName: 'Asha',
    rideName: 'Nandi sunrise',
    tripName: 'Chikmagalur Weekend',
    destination: 'Nandi Hills',
    date: 'Sun 7 Dec, 5:30 AM',
    summary: 'Starts 30 min later',
    note: 'Rescheduling to next Sunday due to rain',
    code: 'K7M42Q',
    clubName: 'Deccan Riders',
    badgeName: '1,000 km Club',
    milestone: '10 sunrise rides completed safely',
    factsLine: '128 km · 3 h 25 min · 5 riders',
    joinUrl: 'https://coroute.in/join/K7M42Q',
    tripUrl: 'https://coroute.in/trips/TRP-K7M42Q',
    inviteUrl: 'https://coroute.in/join/friend/FRND84',
    clubUrl: 'https://coroute.in/clubs/join/DMC2026',
    watchUrl: 'https://coroute.in/watch#token=watchtok1',
    reportUrl: 'https://coroute.in/trip/T1',
    accountUrl: 'https://coroute.in/account',
  };
  const expectedUrlByKind = {
    ride_invite: fullVars.joinUrl,
    trip_invite: fullVars.tripUrl,
    trip_reminder: fullVars.tripUrl,
    trip_change: fullVars.tripUrl,
    trip_cancel: fullVars.tripUrl,
    friend_invite: fullVars.inviteUrl,
    club_invite: fullVars.clubUrl,
    guardian: fullVars.watchUrl,
    ride_report: fullVars.reportUrl,
    badge: fullVars.accountUrl,
  };
  for (const kind of Object.keys(TEMPLATE_BY_KIND)) {
    const built = await buildShareKitEmail(tpls, kind, fullVars, {
      origin: 'https://coroute.in',
      supportEmail: 'help@coroute.in',
    });
    assert.ok(built.subject.length > 0);
    assert.ok(built.html.includes('max-width:600px'));
    assert.ok(built.text.length > 10);
    assert.ok(
      built.html.includes(`href="${expectedUrlByKind[kind]}"`),
      `${kind} button must link to ${expectedUrlByKind[kind]} (never generic home '/')`,
    );
    if (kind === 'guardian') {
      assert.ok(!built.html.includes('12.97') && !built.html.includes('lat'), 'guardian email never includes coords');
    }
  }
  await assert.rejects(
    () => buildShareKitEmail(tpls, 'ride_invite', { host: '', rideName: 'Nandi', destination: 'Nandi Hills', date: 'Sun', code: 'ABC123', joinUrl: 'https://coroute.in/join/ABC123' }, { origin: 'https://coroute.in' }),
    (e) => e && e.code === 'MISSING_TEMPLATE_VAR',
    'empty required variable must be refused',
  );

  // Lifecycle welcome + summary branded
  const le = new LifecycleEmails({
    templates: tpls,
    mailer: { enabled: false },
    config: { publicOrigin: 'https://coroute.in' },
    branded: true,
    soda: null,
  });
  le.prefsOf = async () => ({ rideSummaries: true, tipsNews: true });
  le.settings = async () => ({ welcomeCoupon: '' });
  const wMail = await le.buildWelcome({ userId: 'u1', name: 'Ravi', username: 'ravi1' }, { preview: true });
  assert.ok(wMail.html.includes('<!--[if mso]>'));
  assert.ok(wMail.html.includes('Manage e-mails'));

  // Weekly owner summary branded
  const ws = new WeeklySummary({
    brain: { getAgg: async () => null },
    soda: null,
    repo: null,
    mailer: { enabled: false },
    templates: tpls,
    branded: true,
    alerts: async () => ({}),
    config: { publicOrigin: 'https://coroute.in' },
  });
  ws.alerts = async () => ({ sos: 0, crash: 0, resolved: 0, falseAlarm: 0, cancelled: 0, peerVerifiedSafe: 0, open: 0, calm: { checkingTotal: 0 } });
  const sumMail = await ws.render(Date.now());
  assert.ok(sumMail.html.includes('<!--[if mso]>'));
  assert.ok(sumMail.html.includes('Weekly CoRoute owner summary'));

  // Verify the 3 sample HTML files exist, have zero missing blanks, and Manrope OFL is shipped (F3c + F4)
  const samplesDir = path.join(__dirname, '..', '..', 'docs', 'design', 'share_kit', 'samples');
  for (const f of ['ride_invite_sample.html', 'trip_memory_sample.html', 'purchase_receipt_sample.html']) {
    const content = fs.readFileSync(path.join(samplesDir, f), 'utf8');
    assert.ok(content.includes('<!doctype html>'), `${f} is valid HTML`);
    assert.ok(content.includes('max-width:600px'), `${f} has unified 600 px layout`);
    assert.ok(!content.includes('Join  on'), `${f} must not have missing host blank`);
    assert.ok(!content.includes(' to  on .'), `${f} must not have missing destination/date blanks`);
  }
  const rideSample = fs.readFileSync(path.join(samplesDir, 'ride_invite_sample.html'), 'utf8');
  assert.ok(rideSample.includes('href="https://coroute.in/join/K7M42Q"'), 'ride sample CTA points to joinUrl');
  assert.ok(fs.existsSync(path.join(__dirname, '..', 'assets', 'fonts', 'OFL.txt')), 'Manrope OFL.txt must ship alongside font files');
});

test('pure: OgRenderer generates <=300KB PNGs, caches by SHA-256, and enforces privacy & no red', async () => {
  const og = new OgRenderer({ diskCache: false });
  const guardianSpec = sanitizeOgSpec('guardian', { host: 'SecretHost', rider: 'Asha', lat: 17.38, lng: 78.48, groupId: 'g1' });
  assert.equal(guardianSpec.title, 'Follow the ride, live');
  assert.ok(!JSON.stringify(guardianSpec).includes('Asha'));
  assert.ok(!JSON.stringify(guardianSpec).includes('17.38'));

  const friendSpec = sanitizeOgSpec('friend', { host: 'SecretFriend', username: 'ravi99' });
  assert.equal(friendSpec.title, 'Ride with me on CoRoute');
  assert.ok(!JSON.stringify(friendSpec).includes('SecretFriend'));

  // Red colour never used on any Share Kit OG SVG
  for (const kind of ['ride', 'trip', 'friend', 'club', 'guardian', 'report', 'badge']) {
    const res = await og.render(kind, {
      host: 'Anu',
      ride: 'Nandi Hills sunrise',
      destination: 'Nandi Hills',
      whenText: 'Sun 7 Dec, 5:30 am',
      riders: 6,
      distanceText: '212 km',
      durationText: '5 h 40',
      badgeName: '1,000 km Club',
      points: Array.from({ length: 60 }, (_, i) => ({ lat: 13.0 + i * 0.005, lng: 77.5 + i * 0.003 })),
    });
    assert.ok(Buffer.isBuffer(res.png));
    assert.equal(res.png.subarray(0, 4).toString('hex'), '89504e47', `${kind} PNG signature`);
    assert.ok(res.png.length <= MAX_PNG_BYTES, `${kind} PNG size ${res.png.length} > 300 KB`);
    const svg = og.renderSvg(res.spec);
    assert.ok(!/#e53935|#ff0000|rgb\(255,\s*0,\s*0\)/i.test(svg), `${kind} SVG must never use emergency red`);
    assert.ok(!svg.toLowerCase().includes('km/h'), `${kind} SVG must never show speed`);

    const warm = await og.render(kind, {
      host: 'Anu',
      ride: 'Nandi Hills sunrise',
      destination: 'Nandi Hills',
      whenText: 'Sun 7 Dec, 5:30 am',
      riders: 6,
      distanceText: '212 km',
      durationText: '5 h 40',
      badgeName: '1,000 km Club',
      points: Array.from({ length: 60 }, (_, i) => ({ lat: 13.0 + i * 0.005, lng: 77.5 + i * 0.003 })),
    });
    assert.equal(warm.cached, 'memory');
  }
});

test('F4: OgRenderer disk cache sweeps expired >7d TTL files and enforces maxDiskFiles cap', () => {
  const os = require('os');
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'og-sweep-'));
  try {
    let now = 10_000_000_000;
    const oldFile = path.join(tmpDir, 'expired_old.png');
    const keep1 = path.join(tmpDir, 'fresh_1.png');
    const keep2 = path.join(tmpDir, 'fresh_2.png');
    const keep3 = path.join(tmpDir, 'fresh_3.png');
    for (const f of [oldFile, keep1, keep2, keep3]) fs.writeFileSync(f, Buffer.from([1, 2, 3]));
    const eightDaysAgo = new Date(now - 8 * 24 * 60 * 60 * 1000);
    const t1 = new Date(now - 30000);
    const t2 = new Date(now - 20000);
    const t3 = new Date(now - 10000);
    fs.utimesSync(oldFile, eightDaysAgo, eightDaysAgo);
    fs.utimesSync(keep1, t1, t1);
    fs.utimesSync(keep2, t2, t2);
    fs.utimesSync(keep3, t3, t3);

    const og = new OgRenderer({ cacheDir: tmpDir, diskCache: true, maxDiskFiles: 2, clock: () => now });
    const res = og.sweepDiskCache(now);
    assert.equal(res.expired, 1);
    assert.equal(res.evicted, 1);
    assert.equal(fs.existsSync(oldFile), false);
    assert.equal(fs.existsSync(keep1), false, 'oldest non-expired file evicted to stay <= maxDiskFiles (2)');
    assert.equal(fs.existsSync(keep2), true);
    assert.equal(fs.existsSync(keep3), true);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('server integration: Share Kit switches, /og/:kind/:key, /watch OG generic, test-send, and POST /api/share/email-invite', async () => {
  const sent = [];
  const t = await boot({
    mailTransport: {
      sendMail: async (msg) => {
        sent.push(msg);
        return { messageId: `<test-${sent.length}@coroute.test>`, accepted: [msg.to], rejected: [] };
      },
    },
  });
  cleanup.push(() => t.gw.shutdown());

  const admin = await t.register('Share Admin', 'share.admin@coroute.test');
  const rider = await t.register('Anu Sharma', 'anu@coroute.test');
  const convoy = await t.api('POST', '/convoys', { name: 'Nandi Sunrise', destinationName: 'Nandi Hills' }, rider.token);
  const code = convoy.json.convoy ? convoy.json.convoy.joinCode : convoy.json.joinCode;

  // 1. dynamicOgImages OFF -> /join/:code uses static /assets/og/ride.png, /og returns static PNG.
  // The Share Kit switches are ON by default (owner, 3 Dec 2026): switch them off explicitly for this part.
  for (const id of ['dynamicOgImages', 'brandedEmails', 'shareKit', 'tripCardCustom']) {
    const r = await t.api('PUT', `/admin/features/${id}`, { enabled: false, reason: 'share_kit_test' }, admin.token);
    assert.equal(r.status, 200);
  }
  const joinOff = await fetch(`${t.origin}/join/${code}`);
  assert.equal(joinOff.status, 200);
  const joinOffHtml = await joinOff.text();
  assert.ok(joinOffHtml.includes('/assets/og/ride.png'), 'switched OFF uses static OG image');

  const ogOffRes = await fetch(`${t.origin}/og/ride/${code}.png`);
  assert.equal(ogOffRes.status, 200);
  assert.equal(ogOffRes.headers.get('content-type'), 'image/png');

  // 2. Enable dynamicOgImages & brandedEmails via admin
  for (const id of ['dynamicOgImages', 'brandedEmails', 'shareKit', 'tripCardCustom']) {
    const r = await t.api('PUT', `/admin/features/${id}`, { enabled: true, reason: 'share_kit_test' }, admin.token);
    assert.equal(r.status, 200);
  }

  // /join/:code now references /og/ride/:code.png
  const joinOn = await fetch(`${t.origin}/join/${code}`);
  const joinOnHtml = await joinOn.text();
  assert.ok(joinOnHtml.includes(`/og/ride/${code}.png`), 'dynamicOgImages ON links dynamic OG PNG');

  const dynPngRes = await fetch(`${t.origin}/og/ride/${code}.png`);
  assert.equal(dynPngRes.status, 200);
  const dynBuf = Buffer.from(await dynPngRes.arrayBuffer());
  assert.equal(dynBuf.subarray(0, 4).toString('hex'), '89504e47');
  assert.ok(dynBuf.length <= MAX_PNG_BYTES);

  // /watch has strictly generic guardian OG metadata
  const watchRes = await fetch(`${t.origin}/watch`);
  assert.equal(watchRes.status, 200);
  const watchHtml = await watchRes.text();
  assert.ok(watchHtml.includes('/og/guardian/live.png'));
  assert.ok(!watchHtml.includes('Nandi'));

  // 3. Admin Templates multi-lang preview + test-send (preview button uses joinUrl variable)
  const pv = await t.api('POST', '/admin/templates/share_ride_invite_email/preview', { lang: 'hi' }, admin.token);
  assert.equal(pv.status, 200);
  assert.equal(pv.json.lang, 'hi');
  assert.ok(pv.json.mail && pv.json.mail.html && pv.json.mail.htmlDark);
  assert.ok(pv.json.mail.html.includes('href="https://coroute.example/join/ANUHILLS"'), 'admin preview button resolves *Url variable');

  const msgPv = await t.api('POST', '/admin/templates/share_ride_invite_msg/preview', { lang: 'te' }, admin.token);
  assert.equal(msgPv.status, 200);
  assert.ok(msgPv.json.messageBubble && msgPv.json.messageBubble.headline.length > 0);

  const ts = await t.api('POST', '/admin/templates/share_ride_invite_email/test-send', { lang: 'en' }, admin.token);
  assert.equal(ts.status, 200);
  assert.equal(ts.json.sent, true);
  const testMails = sent.filter((m) => m.headers && m.headers['X-CoRoute-Mail'] === 'template-test');
  assert.equal(testMails.length, 1);
  assert.equal(testMails[0].to, 'share.admin@coroute.test');
  assert.ok(testMails[0].subject.startsWith('[Test]'));

  // 4. F3a: POST /api/share/email-invite: host-only check, feature flag gate, *Url CTA, 10/ride/day cap
  const other = await t.register('Pack Rider', 'pack@coroute.test');
  const gid = convoy.json.convoy ? convoy.json.convoy.groupId : convoy.json.groupId;
  await t.api('POST', '/convoys/join', { code }, other.token);

  // Non-host refused (403)
  const forbidden = await t.api('POST', '/share/email-invite', {
    kind: 'ride_invite',
    groupId: gid,
    emails: ['friend1@coroute.test'],
  }, other.token);
  assert.equal(forbidden.status, 403);

  // Host sends 2 invites -> 2 emails dispatched with joinUrl CTA
  const sentOk = await t.api('POST', '/share/email-invite', {
    kind: 'ride_invite',
    groupId: gid,
    emails: ['friend1@coroute.test', 'friend2@coroute.test'],
    lang: 'en',
  }, rider.token);
  assert.equal(sentOk.status, 200);
  assert.equal(sentOk.json.sent, 2);
  assert.equal(sentOk.json.remaining, 8);
  const inviteMails = sent.filter((m) => m.headers && m.headers['X-CoRoute-Mail'] === 'share-ride_invite');
  assert.equal(inviteMails.length, 2);
  assert.ok(inviteMails[0].html.includes(`/join/${code}`), 'sent invite email CTA points to ride joinUrl');

  // Exceeding 10/ride/day cap rejected (429)
  const batch8 = Array.from({ length: 8 }, (_, i) => `b${i}@coroute.test`);
  assert.equal((await t.api('POST', '/share/email-invite', { kind: 'ride_invite', groupId: gid, emails: batch8 }, rider.token)).status, 200);
  const capped = await t.api('POST', '/share/email-invite', { kind: 'ride_invite', groupId: gid, emails: ['b9@coroute.test'] }, rider.token);
  assert.equal(capped.status, 429);

  // Flag OFF blocks endpoint
  await t.api('PUT', '/admin/features/brandedEmails', { enabled: false, reason: 'f3_test' }, admin.token);
  const flagOffRes = await t.api('POST', '/share/email-invite', {
    kind: 'friend_invite',
    code: 'FRND11',
    emails: ['pal@coroute.test'],
  }, rider.token);
  assert.equal(flagOffRes.status, 403);
});
