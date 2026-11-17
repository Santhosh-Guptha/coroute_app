'use strict';
/**
 * v3.64 tester checklist (website /testers, web admin > Tester reports).
 * Closed testers (Play's 14-day test, friends, riders from Reddit) work through the checks on their own phone and
 * send one report; nobody needs a CoRoute account for the page. The checks are the parts of the release QA a tester
 * can do safely (docs/NEXT_AGENT_PROMPT_v3.55_round25_26_10035.md section 5). Testers NEVER dial emergency numbers
 * and never send a real SOS to people who do not know about the test (the page says so on every SOS check).
 *
 *   GET  /api/public/tester-checks     the checklist (public, cached 5 min)
 *   POST /api/public/tester-report     one report (public, 5 per hour per network, honeypot, every field capped)
 *   GET  /api/admin/tester-reports     reports + a per-check summary (MASTER_ADMIN)
 *   DELETE /api/admin/tester-reports/:id
 * Stored in the `tester_reports` collection. No IP address, no account id; contact is optional and admin-only.
 */
const crypto = require('crypto');
const rateLimit = require('express-rate-limit');

const COLL = 'tester_reports';
const RESULTS = Object.freeze(['pass', 'fail', 'skip']);

/** [id, group, title, how, safety]. Ids are stable (reports keep them); text may change. */
const CHECKS = Object.freeze([
  ['install', 'Install and permissions', 'Install and open', 'Install CoRoute from the Play test link (or the website download). Open it. It opens without a crash.', false],
  ['permissions', 'Install and permissions', 'Permission prompts', 'Allow location "All the time", notifications, microphone and nearby devices. Each prompt explains why. Deny one once: the app tells you clearly and keeps working.', false],
  ['signup', 'Sign-in', 'Create an account', 'Sign up with e-mail (open the verification mail) or Google. You land on the home screen.', false],
  ['stay_signed_in', 'Sign-in', 'Stay signed in', 'Create your first ride, start it, press Home, lock the phone for 10 minutes, open the app again. You are still signed in and the ride screen shows. Write in the note if the sign-in screen ever appeared.', false],
  ['restart', 'Sign-in', 'After closing the app', 'During a ride swipe the app away, then open it again. The ride comes back and you are still signed in.', false],
  ['big_text', 'Every phone and text size', 'Largest text size', 'Phone Settings > Display > Font size to the largest (and Display size larger if you can). Open Explore > any place. No text sits under the clock or battery when you scroll; "Ride solo" and "Plan group ride" are fully readable; nothing is cut off.', false],
  ['big_text_sos', 'Every phone and text size', 'SOS screen with big text', 'With the largest text, open the SOS screen (do not hold the button). The 112, 108, 100 and 1033 buttons are fully readable. Do NOT call any of them.', true],
  ['big_text_ride', 'Every phone and text size', 'Ride screen with big text', 'With the largest text, start a ride. The map, the buttons and the SOS button are readable and nothing covers the SOS button.', true],
  ['dark_mode', 'Every phone and text size', 'Dark mode', 'Turn on dark mode. The home, ride, SOS and profile screens are easy to read.', false],
  ['join_ride', 'Group ride (with a friend)', 'Join a friend\'s ride', 'One phone creates a ride and shares the code; the other joins. The host taps "Let in". Within a few seconds both see each other on the map.', false],
  ['positions', 'Group ride (with a friend)', 'Positions move', 'Walk or ride about 1 km apart. Each phone sees the other move at least every few seconds.', false],
  ['browser_join', 'Group ride (with a friend)', 'Join from a browser (iPhone)', 'Open the ride invite on an iPhone or any browser and choose "Join in your browser". After "Let in" the browser shows the map.', false],
  ['whatsapp_preview', 'Group ride (with a friend)', 'Invite preview', 'Paste a ride invite link into WhatsApp. The preview shows the host\'s first name, the ride name and the day.', false],
  ['host_leaves', 'Group ride (with a friend)', 'Host leaves', 'With 2+ riders in a started ride, the host leaves. Another rider becomes the owner and can end the ride, without restarting the app.', false],
  ['sos_group', 'Safety (tell your emergency contact first)', 'SOS to the group', 'TELL YOUR EMERGENCY CONTACT FIRST (they may get a text). In a ride with a friend, hold SOS for 3 seconds. The friend\'s phone alarms within about 2 seconds. Then mark yourself safe.', true],
  ['sos_closed_app', 'Safety (tell your emergency contact first)', 'SOS with the app closed', 'Your friend swipes CoRoute away. You raise SOS. The friend\'s phone still alarms (notification with sound).', true],
  ['sos_sms', 'Safety (tell your emergency contact first)', 'SOS text with no internet', 'TELL YOUR EMERGENCY CONTACT FIRST. Turn mobile data and Wi-Fi off, raise SOS. Your emergency contact gets a text with your name, the time and a map position. Then send "I am safe".', true],
  ['crash_test', 'Safety (tell your emergency contact first)', 'Crash test mode', 'Use the crash test in the app settings. The countdown shows with sound and vibration; "I\'m OK" stops it. A test never texts anyone.', true],
  ['privacy_zone', 'Safety (tell your emergency contact first)', 'Privacy zone', 'Save Home with 500 m in Profile > Privacy zones. Start a ride at home: your friend sees "Location hidden near a saved place". If you raise SOS inside the zone, your friend sees your exact position.', true],
  ['lock_screen', 'Safety (tell your emergency contact first)', 'Lock-screen cockpit', 'Lock the phone during a ride. The ride view shows on the lock screen and the SOS button there works.', true],
  ['siren', 'Riding features', 'Ambulance siren alert', 'During a ride, when an ambulance or police siren is near (or play a siren video loudly from another device 5-10 m away), CoRoute warns you within a few seconds. Write in the note if music or a horn ever caused a false alert.', false],
  ['fuel', 'Riding features', 'Fuel stop ask', 'With your bike\'s fuel range set and a long route, CoRoute asks "Go there / Not now" before taking you to a fuel station. Nothing changes until you tap "Go there".', true],
  ['reroute', 'Riding features', 'Rerouting', 'Leave the planned route on purpose. A new route appears within about 10 seconds. In a tunnel or with no signal the route stays.', false],
  ['intercom', 'Riding features', 'Talk to the group', 'Hold to talk with a friend over mobile data. The voice is clear with little delay. With a helmet headset both talking and the siren alert are audible.', false],
  ['offline_link', 'Riding features', 'Offline link (no internet)', 'Two phones, mobile data off, offline link on. They find each other within 30 seconds at 50 m. An SOS still reaches the other phone. Write the longest distance that worked.', true],
  ['expenses', 'Trip tools', 'Split expenses', 'In a ride add "Fuel 600" split 3 ways. Every rider sees it and the "who pays whom" list is right.', false],
  ['checklist', 'Trip tools', 'Pre-ride checklist', 'The checklist opens before you start or join a ride, "All good" ticks everything, and it never stops you from riding.', false],
  ['ride_card', 'Trip tools', 'Share the ride card', 'Finish a ride, open the trip report, share the ride card to WhatsApp or Instagram. The route never shows near your start, end or a saved privacy zone.', false],
  ['battery', 'Battery and phone', 'Battery during a ride', 'Ride (or keep a ride running) for 1 hour with the screen off. Write in the note how much battery CoRoute used.', false],
  ['samsung_battery', 'Battery and phone', 'Background on Samsung / Xiaomi / Oppo / Vivo', 'Phone settings > Battery: CoRoute is not in "Sleeping apps" or restricted. With the screen off for 5 minutes during a ride, positions keep updating for your friend.', false],
].map(([id, group, title, how, safety]) => Object.freeze({ id, group, title, how, safety })));
const CHECK_IDS = new Set(CHECKS.map((c) => c.id));

const clean = (v, max) => String(v == null ? '' : v).replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max);

/** Validates a report body. Throws {status, code, message}. Returns the document to store. */
function parseReport(b, now = Date.now()) {
  const bad = (code, message) => Object.assign(new Error(message), { status: 400, code });
  if (!b || typeof b !== 'object') throw bad('INVALID', 'Send the checklist.');
  const name = clean(b.name, 40);
  if (name.length < 2) throw bad('NAME', 'Enter your first name or a nickname.');
  const d = b.device && typeof b.device === 'object' ? b.device : {};
  const device = { brand: clean(d.brand, 30), model: clean(d.model, 40), android: clean(d.android, 12), appBuild: clean(d.appBuild, 20) };
  if (!device.brand && !device.model) throw bad('DEVICE', 'Enter your phone brand or model.');
  const r = b.results && typeof b.results === 'object' ? b.results : {};
  const n = b.notes && typeof b.notes === 'object' ? b.notes : {};
  const results = {}; const notes = {};
  for (const id of Object.keys(r)) {
    if (!CHECK_IDS.has(id)) continue;
    const v = String(r[id]).toLowerCase();
    if (RESULTS.includes(v)) results[id] = v;
  }
  for (const id of Object.keys(n)) {
    if (!CHECK_IDS.has(id)) continue;
    const t = clean(n[id], 500);
    if (t) notes[id] = t;
  }
  const answered = Object.values(results).filter((v) => v !== 'skip').length;
  if (answered < 1) throw bad('EMPTY', 'Mark at least one check as Works or Problem.');
  const contact = clean(b.contact, 80);
  return {
    reportId: `tr_${crypto.randomBytes(9).toString('base64url')}`,
    name, contact, device,
    bigText: b.bigText === true,
    results, notes,
    general: clean(b.general, 1500),
    at: now,
    fails: Object.values(results).filter((v) => v === 'fail').length,
    safetyFails: CHECKS.filter((c) => c.safety && results[c.id] === 'fail').map((c) => c.id),
  };
}

/** Per-check totals over reports. */
function summarise(reports) {
  return CHECKS.map((c) => {
    const s = { id: c.id, title: c.title, group: c.group, safety: c.safety, pass: 0, fail: 0, skip: 0, notes: [] };
    for (const r of reports) {
      const v = r.results && r.results[c.id];
      if (v) s[v]++;
      if (r.notes && r.notes[c.id]) s.notes.push({ reportId: r.reportId, name: r.name, device: [r.device.brand, r.device.model].filter(Boolean).join(' '), text: r.notes[c.id], result: v || '' });
    }
    return s;
  });
}

const readyOf = new WeakMap();
function ensureOf(soda) {
  return () => {
    let p = readyOf.get(soda);
    if (!p) {
      p = Promise.resolve(soda.ensureCollection ? soda.ensureCollection(COLL) : null).catch((e) => { readyOf.delete(soda); throw e; });
      readyOf.set(soda, p);
    }
    return p;
  };
}

/** The public part (before the router's sign-in check). */
function registerTesterPublicRoutes({ r, repo, wrap }) {
  const soda = repo.soda;
  const ensure = ensureOf(soda);
  const submitLimiter = rateLimit({
    windowMs: 60 * 60 * 1000, limit: 5, standardHeaders: 'draft-7', legacyHeaders: false,
    message: { error: 'Thanks! You sent several reports already. Try again in an hour.', code: 'RATE_LIMITED' },
  });

  r.get('/public/tester-checks', (req, res) => {
    res.set('Cache-Control', 'public, max-age=300').json({ ok: true, checks: CHECKS });
  });

  r.post('/public/tester-report', submitLimiter, wrap(async (req, res) => {
    const b = req.body && typeof req.body === 'object' ? req.body : {};
    // Honeypot: a hidden field people never fill. Bots get a normal-looking answer and nothing is stored.
    if (typeof b.website === 'string' && b.website.trim()) return res.status(201).json({ ok: true });
    let doc;
    try { doc = parseReport(b); } catch (e) { return res.status(e.status || 400).json({ error: e.message, code: e.code || 'INVALID' }); }
    await ensure();
    await soda.insert(COLL, doc);
    res.status(201).json({ ok: true, reportId: doc.reportId });
  }));
}

/** The admin part (after the sign-in check; MASTER_ADMIN). */
function registerTesterAdminRoutes({ r, repo, wrap, requireAdmin }) {
  const soda = repo.soda;
  const ensure = ensureOf(soda);
  r.get('/admin/tester-reports', requireAdmin, wrap(async (req, res) => {
    await ensure();
    const rows = (await soda.query(COLL, {}, { limit: 1000 })).map((x) => x.value).sort((a, b) => (b.at || 0) - (a.at || 0));
    res.set('Cache-Control', 'no-store').json({ ok: true, total: rows.length, reports: rows, summary: summarise(rows), checks: CHECKS });
  }));

  r.delete('/admin/tester-reports/:id', requireAdmin, wrap(async (req, res) => {
    await ensure();
    const id = String(req.params.id || '');
    const row = await soda.findOne(COLL, { reportId: id });
    if (!row) return res.status(404).json({ error: 'Report not found.', code: 'NOT_FOUND' });
    await soda.remove(COLL, row.key);
    if (typeof repo.addAuditEntry === 'function') {
      await repo.addAuditEntry({ by: req.user.email || req.user.userId, byUserId: req.user.userId, action: 'tester.report.delete', target: id, at: Date.now() }).catch(() => {});
    }
    res.json({ ok: true });
  }));
}

module.exports = { registerTesterPublicRoutes, registerTesterAdminRoutes, parseReport, summarise, CHECKS, COLL };
