'use strict';
/**
 * v3.62 local QA gateway: the full gateway in memory (MemorySoda, NODE_ENV=test) with sample data for every v3.62
 * screen, so the Android emulator can be tested against http://10.0.2.2:3000. Local only: nothing here talks to a
 * real database, mail server, SMS gateway or push service, and everything is gone when the process stops.
 *
 * ---------------------------------------------------------------------------------------------------------------
 * README
 * ---------------------------------------------------------------------------------------------------------------
 * Start (from coroute_app/gateway):
 *     node scripts/local_qa_v362.js
 *   It listens on 0.0.0.0:3000 (Windows may ask once to allow Node through the firewall: allow "Private networks").
 *   Seeding takes about 2 minutes (the one real ride needs real time for its GPS track). Wait for the line
 *   "LOCAL QA READY". Stop with Ctrl+C.
 *
 * Reach it from:
 *   - this PC:            http://127.0.0.1:3000
 *   - Android emulator:   http://10.0.2.2:3000   (the emulator's alias for the host PC)
 *
 * The app build must point at that address and must allow plain HTTP to it:
 *   - flutter run --dart-define=COROUTE_API=http://10.0.2.2:3000   (debug or profile build; release builds ignore
 *     a non-https COROUTE_API and fall back to production, lib/core/config/app_config.dart)
 *   - android/app/src/main/res/xml/network_security_config.xml forbids cleartext HTTP in every build type, and Dart's
 *     HttpClient obeys it ("Insecure HTTP is not allowed by platform"). A local debug build needs a debug-only override
 *     that permits cleartext for 10.0.2.2 (not part of this script; it does not change the app).
 *
 * Sign in (app: Sign in screen, "E-mail or callsign" + password). Riders sign in with a PASSWORD: the gateway has no
 * e-mail-code sign-in for riders (e-mail codes exist only for operator / admin 2-step and the ride-lock override).
 * Sign in with the e-mail or the callsign ("QA Captain"); the @username is NOT accepted by /auth/login.
 * Local test values only, never used anywhere else:
 *     qa.captain@coroute.test   QaLocal-362!    (callsign "QA Captain",  username qa_captain)
 *     qa.rookie@coroute.test    QaLocal-362!    (callsign "QA Rookie",   username qa_rookie)
 *     qa.private@coroute.test   QaLocal-362!    (callsign "QA Private",  username qa_private)
 * Any e-mail the server would send (new-device notice, a ride-lock or 2-step code, a verify link) is printed to this
 * console as "[mail] ..." instead of being sent, so a code asked for in the app appears here.
 *
 * Switches: every admin switch that ships OFF is turned ON through FeatureFlags.set (the same store and validation
 * as PUT /api/admin/features/:id), except advisoryAlertToggles, which stays OFF. Locked safety switches are not
 * touched (they are always on). The v3.62 switches are set ON explicitly as well.
 *
 * What is seeded (all through the HTTP API with real sign-in tokens, or through gateway service functions):
 *   - three riders (register + e-mail verify link + password sign-in), fake phone and emergency numbers
 *     (+91 90000 0000x), qa.private's riding privacy all "only me";
 *   - captain and rookie are friends;
 *   - two clubs (look, city, cover picture, house rules that must be accepted, join conditions); a pending join
 *     request from qa.rookie, who does not meet the touring club's conditions; a pinned club chat message;
 *   - riding history for Road cred: past rides recorded through RoadCred.onTripFinished, the hook the ride finish
 *     path calls (a real ride cannot be back-dated: the server keeps only GPS points recorded while the rider was in
 *     the ride), giving qa.captain Road captain, ~6,000 verified km and 60 rides;
 *   - one real finished ride (planned trip -> start -> club ride invite -> GPS tracks -> end), so the report, the
 *     after-ride wrap-up and its Road points come from the normal finish path; one patch is left unrevealed;
 *   - one planned trip four days ahead with RSVPs (going / maybe), a checklist and a trip chat;
 *   - three places near Nandi Hills (fuel and chai stop, a stay with stay answers, a restaurant) with reviews and
 *     helpful votes.
 * Anything that could not be seeded is printed as "NOT SEEDED: <what> - <why>"; the server keeps running.
 * ---------------------------------------------------------------------------------------------------------------
 */
process.env.NODE_ENV = 'test';
process.env.PORT = '3000';
process.env.HOST = '0.0.0.0';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'local_qa_v362_secret_0123456789abcdefghij';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'admin@coroute.test';
process.env.PUBLIC_ORIGIN = process.env.PUBLIC_ORIGIN || 'http://10.0.2.2:3000';

const zlib = require('zlib');
const { createApp } = require('../src/app');
const { MemorySoda } = require('../src/oracle/memory_soda');
const { CATALOG } = require('../src/feature_flags');
const { passwordProblem } = require('../src/password_policy');
const { encodePolyline } = require('../src/geo_math');

const PORT = 3000;
const HOST = '0.0.0.0';
const BASE = `http://127.0.0.1:${PORT}/api`;
const BUILD = '10052';
const PASSWORD = 'QaLocal-362!'; // local test value only (see the header)
const KEEP_OFF = new Set(['advisoryAlertToggles']);
const V362 = ['roadCred', 'ridingPrivacy', 'clubJoinRules', 'reviewsV2', 'redesignV362', 'declutterMerge', 'findAnything', 'homeNextSteps', 'settingsSearch'];

const RIDERS = {
  captain: { name: 'QA Captain', email: 'qa.captain@coroute.test', username: 'qa_captain', phone: '+91 90000 00001', ecName: 'Asha Captain', ec: '+91 90000 00002', vehicleType: 'Motorcycle', vehicleNo: 'KA01QA0362' },
  rookie: { name: 'QA Rookie', email: 'qa.rookie@coroute.test', username: 'qa_rookie', phone: '+91 90000 00003', ecName: 'Ravi Rookie', ec: '+91 90000 00004', vehicleType: 'Scooter', vehicleNo: 'KA02QA0001' },
  priv: { name: 'QA Private', email: 'qa.private@coroute.test', username: 'qa_private', phone: '+91 90000 00005', ecName: 'Meera Private', ec: '+91 90000 00006', vehicleType: 'Motorcycle', vehicleNo: 'KA03QA0005' },
};

const notSeeded = [];
const log = (...a) => console.log('[qa362]', ...a);
const miss = (what, why) => { notSeeded.push(`${what} - ${why}`); console.warn(`[qa362] NOT SEEDED: ${what} - ${why}`); };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const DAY = 864e5;
const IST = 5.5 * 3600e3;

// ------------------------------------------------------------------ captured e-mail (never sent)
const mails = [];
const mailTransport = {
  async sendMail(m) {
    const body = `${m.text || ''}\n${m.html || ''}`;
    mails.push({ to: String(m.to || ''), subject: String(m.subject || ''), body, at: Date.now() });
    const code = (String(m.text || '').match(/\b\d{6}\b/) || [])[0];
    console.log(`[mail] to ${m.to}: "${m.subject}"${code ? `  code: ${code}` : ''}`);
    return { messageId: `local-${mails.length}` };
  },
};

// ------------------------------------------------------------------ HTTP helper (real routes, real tokens)
async function api(method, path, body, token, { headers = {}, raw = null } = {}) {
  const h = { 'X-CoRoute-Build': BUILD, ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers };
  let payload;
  if (raw) payload = raw;
  else if (body !== undefined) { h['Content-Type'] = 'application/json'; payload = JSON.stringify(body); }
  const res = await fetch(`${BASE}${path}`, { method, headers: h, body: payload });
  const text = await res.text();
  let json = null;
  try { json = text ? JSON.parse(text) : null; } catch { json = { raw: text.slice(0, 200) }; }
  return { status: res.status, json };
}
/** Throws unless the status is one of `ok`. */
async function must(method, path, body, token, ok = [200, 201, 202], opts) {
  const r = await api(method, path, body, token, opts);
  if (!ok.includes(r.status)) throw new Error(`${method} ${path} -> ${r.status} ${JSON.stringify(r.json).slice(0, 300)}`);
  return r.json;
}
async function step(what, fn) {
  try { return await fn(); } catch (e) { miss(what, e.message); return null; }
}

// ------------------------------------------------------------------ a small PNG (club covers), no image library
const CRC_TABLE = (() => { const t = new Uint32Array(256); for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; t[n] = c >>> 0; } return t; })();
function crc32(buf) { let c = 0xffffffff; for (const b of buf) c = CRC_TABLE[(c ^ b) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; }
function pngChunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type, 'ascii'), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(td));
  return Buffer.concat([len, td, crc]);
}
/** A w x h gradient (from rgb a to rgb b, left to right, with a darker road band) as PNG bytes. */
function coverPng(w, h, a, b) {
  const rows = Buffer.alloc((w * 3 + 1) * h);
  for (let y = 0; y < h; y++) {
    const o = y * (w * 3 + 1);
    rows[o] = 0;
    const band = y > h * 0.62 && y < h * 0.72 ? 0.55 : 1;
    for (let x = 0; x < w; x++) {
      const f = x / (w - 1); const g = 1 - (y / h) * 0.35;
      for (let k = 0; k < 3; k++) rows[o + 1 + x * 3 + k] = Math.round((a[k] + (b[k] - a[k]) * f) * g * band);
    }
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 2; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), pngChunk('IHDR', ihdr), pngChunk('IDAT', zlib.deflateSync(rows, { level: 9 })), pngChunk('IEND', Buffer.alloc(0))]);
}

// ------------------------------------------------------------------ places near Nandi Hills (Bengaluru)
const NANDI = { lat: 13.3702, lng: 77.6835 };
const PLACES = {
  fuel: { placeId: 'qa362:nandi_fuel_chai', placeName: 'Sultanpet Fuel & Chai Stop', category: 'fuel', lat: 13.3448, lng: 77.6932 },
  stay: { placeId: 'qa362:nandi_valley_stay', placeName: 'Nandi Valley Riders Homestay', category: 'stay', lat: 13.3561, lng: 77.6729 },
  food: { placeId: 'qa362:hill_view_dhaba', placeName: 'Hill View Dhaba', category: 'food', lat: 13.3329, lng: 77.6981 },
};

async function run() {
  const soda = new MemorySoda();
  const logger = {
    info: (...a) => { if (process.env.QA_VERBOSE) console.log('[gw]', ...a); },
    warn: (...a) => console.warn('[gw]', ...a),
    error: (...a) => console.error('[gw]', ...a),
  };
  const gw = await createApp({ soda, logger, mailTransport });
  await new Promise((ok, fail) => { gw.server.once('error', fail); gw.server.listen(PORT, HOST, ok); });
  log(`gateway listening on ${HOST}:${PORT} (NODE_ENV=test, in memory). Seeding...`);

  const rc = gw.convoys.roadCred;

  // ---------------------------------------------------------------- 1. switches (same store as PUT /admin/features/:id)
  const turnedOn = [];
  for (const e of CATALOG) {
    if (e.locked || KEEP_OFF.has(e.id)) continue;
    if (e.defaultOn === false || V362.includes(e.id)) {
      await step(`switch ${e.id}`, async () => { await gw.featureFlags.set(e.id, true, { by: 'local-qa-v362', reason: 'Local QA v3.62' }); turnedOn.push(e.id); });
    }
  }
  log(`switches ON (${turnedOn.length}): ${turnedOn.join(', ')}`);
  log(`switches kept OFF: ${[...KEEP_OFF].join(', ')} (locked safety switches untouched: ${CATALOG.filter((e) => e.locked).map((e) => e.id).join(', ')})`);

  // ---------------------------------------------------------------- 2. riders: register -> verify link -> password sign-in
  const S = {}; // key -> { token, userId, username }
  for (const [key, r] of Object.entries(RIDERS)) {
    await step(`rider ${r.email}`, async () => {
      const weak = passwordProblem(PASSWORD, { email: r.email, name: r.name });
      if (weak) throw new Error(`password refused by policy: ${weak}`);
      const reg = await api('POST', '/auth/register', {
        name: r.name, email: r.email, password: PASSWORD, phone: r.phone, vehicleType: r.vehicleType, vehicleNo: r.vehicleNo,
        emergencyContact: r.ec, emergencyContactName: r.ecName,
      });
      if (reg.status !== 202) throw new Error(`register -> ${reg.status} ${JSON.stringify(reg.json)}`);
      let token = null;
      for (let i = 0; i < 50 && !token; i++) {
        const m = mails.find((x) => x.to === r.email && /#verify=/.test(x.body));
        if (m) token = (m.body.match(/#verify=([A-Za-z0-9_-]+)/) || [])[1];
        else await sleep(100);
      }
      if (!token) throw new Error('no verification mail captured');
      await must('POST', '/auth/email/verify', { token });
      const login = await must('POST', '/auth/login', { identifier: r.email, password: PASSWORD });
      S[key] = { token: login.token, userId: login.user && login.user.userId, username: login.user && login.user.username };
      const u = await api('PATCH', '/me/username', { username: r.username }, login.token);
      if (u.status === 200) S[key].username = u.json.username;
      else miss(`username ${r.username}`, `${u.status} ${JSON.stringify(u.json)}`);
      if (!S[key].userId) S[key].userId = (await gw.repo.findUserByEmail(r.email)).userId;
    });
  }
  if (!S.captain || !S.rookie || !S.priv) throw new Error('the three riders could not be created; nothing else can be seeded');
  const { captain: C, rookie: R, priv: P } = S;
  log(`riders: ${C.username}, ${R.username}, ${P.username}`);

  await step('qa.private riding privacy (only me)', () => must('PUT', '/me/road-cred/privacy', { level: 'me', roadPoints: 'me', badges: 'me', awards: 'me', rideStats: 'me' }, P.token));

  // ---------------------------------------------------------------- 3. friends: captain <-> rookie
  await step('friends captain + rookie', async () => {
    await must('POST', '/friends/requests', { username: R.username }, C.token);
    const list = await must('GET', '/friends', undefined, R.token);
    const all = JSON.stringify(list);
    const id = (all.match(/"requestId":"([^"]+)"/) || [])[1];
    if (!id) throw new Error(`no incoming request in GET /friends: ${all.slice(0, 200)}`);
    await must('POST', `/friends/requests/${id}/accept`, {}, R.token);
  });

  // ---------------------------------------------------------------- 4. clubs: look, city, cover, house rules; members
  const clubs = {};
  const clubDefs = {
    A: {
      create: { name: 'Nandi Dawn Riders', description: 'Easy sunrise rides from north Bengaluru to Nandi Hills and back before breakfast.', visibility: 'public' },
      patch: { look: { stampInk: 'rust', ringText: 'NANDI DAWN RIDERS', accent: 'sunrise' }, city: 'Bengaluru',
        houseRules: ['Full gear on every ride, no exceptions', 'Keep your place in the pack and wait at every turn', 'Leave no rider behind', 'Be kind in the chat'], requireRulesAccept: true },
      cover: [[255, 153, 90], [60, 120, 150]], crop: '?zoom=1.2&x=0.5&y=0.45',
      rules: { minRides: 2, minKm: 50, allowApprovalOverride: true },
    },
    B: {
      create: { name: 'Ghat Captains Touring Club', description: 'Multi-day touring through the Western Ghats for experienced riders.', visibility: 'private' },
      patch: { look: { stampInk: 'gold', ringText: 'GHAT CAPTAINS', accent: 'monsoon' }, city: 'Bengaluru',
        houseRules: ['Experienced touring riders only', 'Sweep and lead in turns', 'Plan fuel together before every ghat'], requireRulesAccept: true },
      cover: [[30, 90, 70], [20, 40, 80]], crop: '?zoom=1&x=0.5&y=0.5',
      rules: { minLevel: 3, minKm: 2000, minRides: 20, badgeIds: ['sweeper'], leadMinLevel: 4, allowApprovalOverride: true },
    },
  };
  for (const [k, d] of Object.entries(clubDefs)) {
    await step(`club ${d.create.name}`, async () => {
      const c = await must('POST', '/crews', d.create, C.token);
      clubs[k] = c.crew.crewId;
      await must('PATCH', `/crews/${clubs[k]}`, d.patch, C.token);
      await step(`club cover ${d.create.name}`, () => must('POST', `/crews/${clubs[k]}/cover${d.crop}`, undefined, C.token, [201],
        { raw: coverPng(1200, 480, d.cover[0], d.cover[1]), headers: { 'Content-Type': 'image/png' } }));
    });
  }
  if (clubs.A) {
    await step('rookie joins Nandi Dawn Riders', () => must('POST', `/communities/${clubs.A}/join`, { acceptRules: true }, R.token));
    await step('private joins Nandi Dawn Riders', () => must('POST', `/communities/${clubs.A}/join`, { acceptRules: true }, P.token));
  }
  if (clubs.B) {
    await step('private joins Ghat Captains (request + approve)', async () => {
      await must('POST', `/communities/${clubs.B}/join`, { acceptRules: true }, P.token);
      await must('POST', `/crews/${clubs.B}/requests/${P.username}/approve`, {}, C.token);
    });
  }

  // ---------------------------------------------------------------- 5. riding history through the ride-finish hook
  // RoadCred.onTripFinished is what TimelineEngine.finishTrip calls with the analysed report; past rides go in with
  // the hook's clock set to each ride's end, so the ledger, patches, streaks and monthly club awards carry real dates.
  await step('riding history (Road cred)', async () => {
    const realNow = rc.now;
    let n = 0;
    const histRide = async ({ riders, km, start, hours = 4, lead = null, sweep = null, name, dest = 'Nandi Hills', tripDay = 1, crewId = null }) => {
      n++;
      const gid = `GRP-QAHIST${String(n).padStart(3, '0')}`;
      const end = start + hours * 3600e3;
      const members = {}; const arrivals = {};
      for (const uid of riders) {
        members[uid] = { userId: uid, role: uid === lead ? 'LEAD' : uid === sweep ? 'SWEEPER' : 'PACK' };
        arrivals[uid] = { arrivedAt: end - 1800e3 };
      }
      const meta = {
        groupId: gid, name, destinationName: dest, members, createdByUserId: riders[0], tripOwnerUserId: riders[0], tripDay,
        startedAtEpochMs: start, createdAtEpochMs: start, endedAtEpochMs: end, tripStatus: 'ENDED',
        destinationLat: NANDI.lat, destinationLng: NANDI.lng, destinationArrivals: arrivals, destinationAllReachedAt: end - 1800e3,
        ...(crewId ? { crewId } : {}),
      };
      const perMember = riders.map((uid) => ({
        userId: uid, tripDoc: { tripId: `TRIP-${gid.slice(4)}-${uid}` },
        stats: { userId: uid, distanceM: Math.round(km * 1000), statsSource: 'server', firstFixAt: start, lastFixAt: end },
      }));
      rc.now = () => end + 600e3;
      try { await rc.onTripFinished({ meta, perMember, events: [] }); } finally { rc.now = realNow; }
    };
    // IST clock time -> epoch ms
    const at = (iso, hhmm) => Date.parse(`${iso}T${hhmm}:00+05:30`);
    const GHATS = ['Nandi Hills sunrise loop', 'Kemmangundi ghat run', 'Charmadi ghat day ride', 'Agumbe ghat ride', 'Horsley Hills ride'];
    const PLAIN = ['Skandagiri breakfast ride', 'Ramanagara loop', 'Kanakapura chai run', 'Lepakshi day ride', 'Mekedatu ride', 'Shivanasamudra ride', 'Hogenakkal ride', 'Bheemeshwari ride'];

    // a) Captain + Private group rides (25): Captain leads 20 and sweeps 5; 14 for Nandi Dawn Riders, 3 for Ghat Captains.
    const shared = [];
    for (let i = 0; i < 25; i++) {
      const d = new Date(Date.parse('2026-03-01T00:00:00Z') + i * 9 * DAY).toISOString().slice(0, 10);
      const sunrise = i % 3 === 0;
      shared.push({ d, sunrise, i });
    }
    for (const s of shared) {
      const capLeads = s.i % 5 !== 4;
      await histRide({
        riders: [C.userId, P.userId], km: 85 + (s.i % 4) * 5, start: at(s.d, s.sunrise ? '05:30' : '07:30'), hours: 5,
        lead: capLeads ? C.userId : P.userId, sweep: capLeads ? P.userId : C.userId,
        name: s.i % 4 === 0 ? GHATS[s.i % GHATS.length] : PLAIN[s.i % PLAIN.length],
        crewId: s.i < 14 ? clubs.A || null : s.i < 17 ? clubs.B || null : null,
      });
    }
    // b) Captain solo rides (34): one 2-day 520 km Coorg trip, monsoon rides, night rides, weekly rides in November.
    await histRide({ riders: [C.userId], km: 520, start: at('2026-05-16', '06:00'), hours: 30, name: 'Coorg two-day tour', dest: 'Madikeri', tripDay: 2 });
    const solo = [];
    for (let i = 0; i < 29; i++) solo.push(new Date(Date.parse('2026-02-02T00:00:00Z') + i * 9 * DAY + 4 * DAY).toISOString().slice(0, 10));
    for (const d of ['2026-11-07', '2026-11-14', '2026-11-21', '2026-11-28']) solo.push(d);
    for (let i = 0; i < solo.length; i++) {
      const night = i % 7 === 3;
      await histRide({
        riders: [C.userId], km: 98 + (i % 5) * 4, start: at(solo[i], night ? '16:30' : i % 4 === 0 ? '05:40' : '08:00'), hours: night ? 5 : 4,
        name: i % 6 === 0 ? GHATS[(i + 1) % GHATS.length] : PLAIN[(i + 3) % PLAIN.length],
      });
    }
    // c) Rookie: two short solo rides (still a Rookie, meets the Nandi Dawn Riders conditions only).
    await histRide({ riders: [R.userId], km: 34, start: at('2026-11-08', '08:30'), hours: 2, name: 'Hebbal to Devanahalli', dest: 'Devanahalli' });
    await histRide({ riders: [R.userId], km: 38, start: at('2026-11-22', '08:30'), hours: 2, name: 'Yelahanka loop', dest: 'Yelahanka' });
    log(`history: ${n} past rides recorded through the ride-finish hook`);
  });

  // ---------------------------------------------------------------- 6. join conditions (after the history) + pending request
  if (clubs.A) await step('join conditions Nandi Dawn Riders', () => must('PUT', `/crews/${clubs.A}/join-rules`, clubDefs.A.rules, C.token));
  if (clubs.B) {
    await step('join conditions Ghat Captains', () => must('PUT', `/crews/${clubs.B}/join-rules`, clubDefs.B.rules, C.token));
    await step('rookie asks to join Ghat Captains (not eligible -> pending)', async () => {
      const j = await must('POST', `/communities/${clubs.B}/join`, { acceptRules: true }, R.token, [202]);
      if (j.status !== 'REQUESTED') throw new Error(`expected REQUESTED, got ${JSON.stringify(j)}`);
      await api('POST', `/crews/${clubs.B}/eligibility/remind`, {}, R.token);
    });
  }

  // ---------------------------------------------------------------- 7. one real finished ride (normal finish path)
  let rideGid = null;
  await step('finished ride (planned trip -> live ride -> tracks -> end)', async () => {
    const plan = await must('POST', '/convoys', {
      startMode: 'later', name: 'QA warm-up: Nandi foothills chai run', rideKind: 'together',
      start: { lat: 13.3355, lng: 77.6905, name: 'Sultanpet junction' }, destination: { lat: 13.3560, lng: 77.6800, name: 'Nandi Hills foothills' },
      checklist: [{ text: 'Helmet and gloves', required: true }, { text: 'Tyre pressure checked', required: true }, { text: 'Rain liner packed' }],
    }, C.token, [201]);
    const tripId = plan.tripId;
    const trip = await must('GET', `/trips/${tripId}`, undefined, C.token);
    const items = (trip.trip.checklist || []).map((i) => i.id);
    await must('PUT', `/trips/${tripId}/checks`, { checks: Object.fromEntries(items.map((id) => [id, true])) }, C.token);
    if (clubs.A) await step('warm-up invite rookie', async () => {
      await must('POST', `/trips/${tripId}/invite`, { usernames: [R.username] }, C.token);
      await must('POST', `/trips/${tripId}/rsvp`, { rsvp: 'going' }, R.token);
      await must('PUT', `/trips/${tripId}/checks`, { checks: Object.fromEntries(items.map((id) => [id, true])) }, R.token);
    });
    const started = await must('POST', `/trips/${tripId}/start`, {}, C.token);
    rideGid = started.convoy.groupId;
    // The rookie joins through a club ride invite, so it counts as a Nandi Dawn Riders club ride.
    let joined = false;
    if (clubs.A) {
      await step('club ride invite', async () => {
        await must('POST', `/crews/${clubs.A}/ride-invites`, { groupId: rideGid, usernames: [R.username] }, C.token);
        const mine = await must('GET', '/me/ride-invites', undefined, R.token);
        const inv = (JSON.stringify(mine).match(/"inviteId":"([^"]+)"/) || [])[1];
        if (!inv) throw new Error('no ride invite for the rookie');
        await must('POST', `/ride-invites/${inv}/accept`, {}, R.token);
        joined = true;
      });
    }
    if (!joined) await must('POST', `/trips/${tripId}/join-live`, {}, R.token);
    const joinedAt = Date.now();
    // The server keeps only points recorded while each rider was in the ride (from a minute before joining to a
    // minute after the end), so the track is real time: ~3 km over about 3 minutes.
    log('ride in progress: recording about 3 minutes of GPS track...');
    await sleep(85000);
    const t0 = joinedAt - 45000;
    const t1 = Date.now() + 45000;
    const track = (dLat, dLng) => {
      const pts = [];
      const from = { lat: 13.3355 + dLat, lng: 77.6905 + dLng }; const to = { lat: 13.3560 + dLat, lng: 77.6800 + dLng };
      const n = Math.floor((t1 - t0) / 2000);
      for (let i = 0; i <= n; i++) {
        const f = i / n;
        const wob = Math.sin(f * Math.PI * 3) * 0.0012; // a few gentle bends
        pts.push({ ts: t0 + i * 2000, lat: from.lat + (to.lat - from.lat) * f + wob * 0.3, lng: from.lng + (to.lng - from.lng) * f + wob, v: 48 + Math.round(Math.sin(f * 9) * 6) });
      }
      return pts;
    };
    const upload = async (who, pts) => {
      const chunks = [];
      for (let i = 0, seq = 0; i < pts.length; i += 60, seq++) {
        const part = pts.slice(i, i + 60);
        chunks.push({ seq, startTs: part[0].ts, enc: encodePolyline(part), t: part.map((p) => p.ts - part[0].ts), v: part.map((p) => p.v), acc: part.map(() => 6) });
      }
      const up = await must('POST', `/convoys/${rideGid}/tracks`, { chunks }, who.token);
      if (up.rejected && up.rejected.length) throw new Error(`track chunks rejected: ${JSON.stringify(up.rejected)}`);
    };
    await upload(C, track(0, 0));
    await upload(R, track(0.00008, -0.00006));
    await must('POST', `/convoys/${rideGid}/status`, { status: 'ENDED' }, C.token);
    // The report and the ride points are built in the background: wait for them.
    let done = false;
    for (let i = 0; i < 60 && !done; i++) {
      await sleep(500);
      const h = await api('GET', '/me/road-cred/history', undefined, C.token);
      done = h.status === 200 && JSON.stringify(h.json).includes(rideGid);
    }
    if (!done) throw new Error('the ride ended but no ride points appeared within 30 s');
    const meta = await gw.repo.getConvoyMeta(rideGid);
    const row = meta && meta.report && meta.report.members.find((m) => m.userId === C.userId);
    log(`finished ride ${rideGid}: captain ${row ? (row.distanceM / 1000).toFixed(1) : '?'} km, statsSource ${row ? row.statsSource : '?'}`);
  });

  // ---------------------------------------------------------------- 8. planned trip four days ahead
  let futureTrip = null;
  await step('planned trip (RSVPs, checklist, chat)', async () => {
    const d = new Date(Date.now() + 4 * DAY + IST).toISOString().slice(0, 10);
    const scheduledAt = Date.parse(`${d}T05:30:00+05:30`);
    const plan = await must('POST', '/convoys', {
      startMode: 'later', name: 'Nandi Hills sunrise ride', rideKind: 'together', scheduledAt,
      start: { lat: 13.0358, lng: 77.5970, name: 'Hebbal flyover' }, destination: { lat: NANDI.lat, lng: NANDI.lng, name: 'Nandi Hills top' },
      stops: [{ lat: PLACES.fuel.lat, lng: PLACES.fuel.lng, name: PLACES.fuel.placeName }],
    }, C.token, [201]);
    futureTrip = plan.tripId;
    await must('PUT', `/trips/${futureTrip}/checklist`, { items: [
      { text: 'Full tank the night before', required: true }, { text: 'Riding jacket and gloves', required: true },
      { text: 'Rain liner', required: false }, { text: 'Breakfast cash for the dhaba', required: false },
    ] }, C.token);
    if (clubs.A) await must('POST', `/trips/${futureTrip}/invite`, { crewId: clubs.A }, C.token);
    else await must('POST', `/trips/${futureTrip}/invite`, { usernames: [R.username, P.username] }, C.token);
    await must('POST', `/trips/${futureTrip}/rsvp`, { rsvp: 'going' }, R.token);
    await must('POST', `/trips/${futureTrip}/rsvp`, { rsvp: 'maybe' }, P.token);
    const t = await must('GET', `/trips/${futureTrip}`, undefined, C.token);
    const ids = (t.trip.checklist || []).map((i) => i.id);
    await must('PUT', `/trips/${futureTrip}/checks`, { checks: Object.fromEntries(ids.map((id) => [id, true])) }, C.token);
    if (ids.length) await must('PUT', `/trips/${futureTrip}/checks`, { checks: { [ids[0]]: true } }, R.token);
    await must('POST', `/trips/${futureTrip}/message`, { text: 'Meet at the Hebbal flyover petrol bunk. Wheels roll at five thirty sharp.' }, C.token);
    const chatId = `tc_${futureTrip.slice(4).toLowerCase()}`;
    await must('POST', `/chats/${chatId}/messages`, { text: 'Count me in. Bringing my rain liner just in case.' }, R.token);
    await must('POST', `/chats/${chatId}/messages`, { text: 'Maybe. Will confirm by Friday evening.' }, P.token);
    await must('POST', `/chats/${chatId}/messages`, { text: 'Great. Breakfast at the Hill View Dhaba after the top.' }, C.token);
  });

  // ---------------------------------------------------------------- 9. places, reviews, helpful votes
  const reviewIds = {};
  await step('place reviews', async () => {
    const write = async (who, p, extra) => {
      const r = await must('POST', '/places/reviews', { placeId: p.placeId, placeName: p.placeName, category: p.category, lat: p.lat, lng: p.lng, ...extra }, who.token, [200, 201]);
      reviewIds[`${p.placeId}|${who.username}`] = r.review.reviewId;
    };
    await write(C, PLACES.fuel, { rating: 5, text: 'Clean fuel, strong ginger chai and shade to park the bikes. Our usual first stop on the Nandi run.', chips: ['fuel_quality', 'rider_friendly', 'shade', 'good_for_pack'] });
    await write(R, PLACES.fuel, { rating: 4, text: 'Quick fill and good chai. Gets busy on Sunday mornings.', chips: ['worth_stop', 'shade'] });
    await write(P, PLACES.fuel, { rating: 4, text: 'Reliable stop, the air pump works.', chips: ['fuel_quality'] });
    await write(C, PLACES.stay, { rating: 5, text: 'Bikes parked inside a covered yard, hot water early in the morning and a quiet garden. Hosts dry wet gear for you.', chips: ['covered_parking', 'hot_water', 'gear_drying', 'quiet', 'rider_friendly'], stay: { roomForRiders: 'plenty', bikesSlept: 'inside_covered', stayAgain: 'yes' } });
    await write(P, PLACES.stay, { rating: 4, text: 'Comfortable rooms, a bit far from the main road.', chips: ['quiet', 'hot_water'], stay: { roomForRiders: 'tight', bikesSlept: 'open_watched', stayAgain: 'maybe' } });
    await write(C, PLACES.food, { rating: 4, text: 'Big breakfast plates after the climb. Room for the whole pack and they stay open late.', chips: ['good_for_pack', 'open_late', 'worth_stop'] });
    await write(R, PLACES.food, { rating: 5, text: 'Best masala dosa on the route. Friendly to riders in full gear.', chips: ['rider_friendly', 'worth_stop'] });
    const vote = async (who, key) => { if (reviewIds[key]) await must('POST', `/places/reviews/${reviewIds[key]}/helpful`, {}, who.token, [200, 201]); };
    await vote(R, `${PLACES.fuel.placeId}|${C.username}`);
    await vote(P, `${PLACES.fuel.placeId}|${C.username}`);
    await vote(R, `${PLACES.stay.placeId}|${C.username}`);
    await vote(P, `${PLACES.stay.placeId}|${C.username}`);
    await vote(C, `${PLACES.food.placeId}|${R.username}`);
    await vote(P, `${PLACES.food.placeId}|${R.username}`);
    await vote(C, `${PLACES.fuel.placeId}|${R.username}`);
  });

  // ---------------------------------------------------------------- 10. club chat pin, patches, pins, a challenge
  if (clubs.A) {
    await step('club chat + pinned message', async () => {
      const chatId = `cc_${clubs.A.slice(3)}`;
      const m = await must('POST', `/chats/${chatId}/messages`, { text: 'Sunday sunrise ride is on. Read the house rules before you join.' }, C.token);
      await must('POST', `/chats/${chatId}/messages`, { text: 'See you all at Hebbal.' }, R.token);
      await must('PUT', `/crews/${clubs.A}/chat/pin`, { messageId: m.message.messageId }, C.token);
    });
  }
  let unrevealed = null;
  await step('patches: reveal all but one, pin three', async () => {
    const me = await must('GET', '/me/road-cred', undefined, C.token);
    const earned = me.badges.filter((b) => b.state === 'earned');
    unrevealed = (earned.find((b) => b.id === 'km5000') || earned.find((b) => b.tier === 'epic') || earned[0] || {}).id || null;
    for (const b of earned) if (b.id !== unrevealed && !b.revealSeen) await must('POST', `/me/road-cred/reveal/${b.id}`, {}, C.token);
    const pins = ['tail_gunner', 'ghats_explorer', 'sweeper'].filter((id) => earned.some((b) => b.id === id));
    if (pins.length) await must('PUT', '/me/road-cred/pins', { badgeIds: pins }, C.token);
    for (const who of [R, P]) {
      const v = await must('GET', '/me/road-cred', undefined, who.token);
      for (const b of v.badges.filter((x) => x.state === 'earned' && !x.revealSeen).slice(1)) await must('POST', `/me/road-cred/reveal/${b.id}`, {}, who.token);
    }
  });
  await step('captain joins a monthly challenge', () => must('POST', '/me/challenges/group_4/join', {}, C.token));

  // ---------------------------------------------------------------- 11. summary, then sign the script's sessions out
  const summary = {};
  await step('summary', async () => {
    for (const [k, who] of Object.entries(S)) {
      const v = await must('GET', '/me/road-cred', undefined, who.token);
      summary[k] = `${v.level.name} (level ${v.level.n}), ${v.roadPoints} RP, ${v.counters.km} km, ${v.counters.rides} rides, ${v.badges.filter((b) => b.state === 'earned').length} patches`;
    }
  });
  for (const who of Object.values(S)) await api('POST', '/auth/logout', {}, who.token).catch(() => {});

  console.log('\n================================================================================');
  console.log(' LOCAL QA READY  (CoRoute v3.62, in memory, NODE_ENV=test)');
  console.log(`   this PC:   http://127.0.0.1:${PORT}      emulator: http://10.0.2.2:${PORT}`);
  console.log(`   sign in (Sign in screen, e-mail + password; password for all three: ${PASSWORD})`);
  for (const [k, r] of Object.entries(RIDERS)) console.log(`     ${r.email.padEnd(26)} @${(S[k] && S[k].username) || r.username}  ${summary[k] || ''}`);
  console.log(`   clubs:   Nandi Dawn Riders ${clubs.A || '-'} (public), Ghat Captains Touring Club ${clubs.B || '-'} (private, rookie pending)`);
  console.log(`   rides:   finished ${rideGid || '-'}  planned ${futureTrip || '-'}   patch to reveal: ${unrevealed || '-'}`);
  console.log(`   places:  ${Object.values(PLACES).map((p) => p.placeName).join(', ')} (Nandi Hills)`);
  console.log('   e-mails the server would send are printed here as [mail] lines (codes included).');
  if (notSeeded.length) { console.log(`   NOT SEEDED (${notSeeded.length}):`); for (const x of notSeeded) console.log(`     - ${x}`); }
  console.log('   Ctrl+C stops the server (all data is in memory and is lost).');
  console.log('================================================================================\n');

  const stop = async () => { try { await gw.shutdown(); } catch { /* exiting anyway */ } process.exit(0); };
  process.once('SIGINT', stop);
  process.once('SIGTERM', stop);
}

run().catch((err) => {
  console.error('[qa362] fatal:', err && err.stack ? err.stack : err);
  process.exit(1);
});
