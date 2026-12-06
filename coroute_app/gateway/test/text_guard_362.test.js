'use strict';
/**
 * v3.62 negative-scenario fixes 12, 13, 31 (src/text_guard.js):
 *  - bio: phone numbers in any disguise, @handles and contact-platform ids -> BIO_CONTACT; normal numbers pass;
 *  - city: pin codes, house / plot numbers, "2nd Cross"-style addresses -> 422 CITY_TOO_EXACT;
 *  - abusive words (leetspeak, masked, spaced, other scripts) in bio, city, crew / club name, description, house rules,
 *    ring text and club city -> 422 TEXT_NOT_ALLOWED; common words that contain one ("Kshitij", "Scunthorpe") pass.
 * The case table (fixtures/text_guard_cases_362.json) is shared with the app's pre-check test.
 */
process.env.NODE_ENV = 'test';
process.env.TIMELINE_TICK_MS = '3600000';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { boot } = require('./_helpers');
const PS = require('../src/profile_share');
const TG = require('../src/text_guard');

const CASES = JSON.parse(fs.readFileSync(path.join(__dirname, 'fixtures', 'text_guard_cases_362.json'), 'utf8')).cases;

test('shared case table: city and bio codes', () => {
  assert.ok(CASES.length >= 40);
  for (const c of CASES) {
    const out = c.field === 'bio' ? PS.cleanBio(c.text) : PS.cleanCity(c.text);
    if (c.code === null) assert.equal(out[1], undefined, `allowed: ${c.field} #${CASES.indexOf(c)} (${out[2]})`);
    else assert.equal(out[2], c.code, `${c.field} #${CASES.indexOf(c)} expected ${c.code}`);
  }
});

test('phone rule: runs of digits and digit words; amounts, years, dates pass', () => {
  for (const s of ['98765 43210', '98-765-43210', '98765,43210', '+91 98765 43210', '①②③④⑤⑥⑦', 'सात आठ नौ एक दो तीन चार',
    'ఒకటి రెండు మూడు నాలుగు ఐదు ఆరు ఏడు', 'nine🔥eight🔥seven🔥six🔥five🔥four🔥three', '9,876,543,210', '98 76 54 3']) {
    assert.equal(TG.hasPhoneLike(s), true, s);
  }
  for (const s of ['ridden 1,20,000 km', '10,00,000 kms in ten years', 'since 2015, 1,20,000 km', '2015 / 2019 / 2023',
    'born 1/1/1990', 'three rides, two crews, one love', 'Do 2 rides a week', '650 twin and 390', 'KA 05 MH 1234']) {
    assert.equal(TG.hasPhoneLike(s), false, s);
  }
  // A 7-digit comma-grouped number needs a unit word to count as an amount.
  assert.equal(TG.hasPhoneLike('98,76,543'), true);
  assert.equal(TG.hasPhoneLike('98,76,543 km'), false);
});

test('abuse: whole words after normalisation, no Scunthorpe false positives', () => {
  for (const s of ['Kshitij', 'Scunthorpe', 'cockpit crew', 'Sussex', 'dengue', 'moda aaya', 'kutta lover', 'Assam trips',
    'classic rider', 'shiitake', 'Hancock', 'analyst', 'Matsushita', 'Shitalpur', 'Mandalay', 'assassin', 'Penistone']) {
    assert.equal(TG.hasAbuse(s), false, s);
  }
  for (const s of ['sh1t', 'shiiiit', 'b!tch', 'f.u.c.k', 's h i t', 'f**k', 'ѕhit', 'fück', 'Bhench0d', 'lanjakoduku']) {
    assert.equal(TG.hasAbuse(s), true, s);
  }
});

let t; let seq = 0;
before(async () => {
  t = await boot();
  for (const f of ['redesignV362', 'clubJoinRules']) await t.gw.featureFlags.set(f, true, { reason: 'test' });
});
after(async () => { await t.gw.shutdown(); });

async function rider(name) {
  seq++;
  const r = await t.api('POST', '/auth/register', {
    name, email: `tg362_${seq}_${Date.now()}@coroute.test`, password: 'Password#123',
    phone: `+9195${String(10000000 + seq).slice(-8)}`, vehicleType: 'Motorcycle', vehicleNo: `TS07TG${String(1000 + seq).slice(-4)}`,
    emergencyContact: '+919000000001', emergencyContactName: 'Family Contact',
  }, null, { 'X-Forwarded-For': `198.51.101.${seq % 250}` });
  assert.equal(r.status, 201, JSON.stringify(r.json));
  return r.json;
}

test('PATCH /me: 422 with the refusal code and the field message', async () => {
  const a = await rider('Guard Rider');
  for (const [body, field, code] of [
    [{ bio: 'nine eight seven six five four three' }, 'bio', 'BIO_CONTACT'],
    [{ bio: 'insta: rider_raj' }, 'bio', 'BIO_CONTACT'],
    [{ bio: 'see www.myrides.in' }, 'bio', 'BIO_LINK'],
    [{ bio: 'you sh1t riders' }, 'bio', 'TEXT_NOT_ALLOWED'],
    [{ city: '500081' }, 'city', 'CITY_TOO_EXACT'],
    [{ city: '2nd Cross Indiranagar' }, 'city', 'CITY_TOO_EXACT'],
  ]) {
    const r = await t.api('PATCH', '/me', body, a.token);
    assert.equal(r.status, 422, JSON.stringify(body));
    assert.equal(r.json.code, code, JSON.stringify(body));
    assert.ok(r.json.fields[field], field);
  }
  const ok = await t.api('PATCH', '/me', { city: 'Hyderabad', bio: 'Ridden 1,20,000 km since 2015' }, a.token);
  assert.equal(ok.status, 200, JSON.stringify(ok.json));
  assert.equal(ok.json.bio, 'Ridden 1,20,000 km since 2015');
});

test('crews and clubs: TEXT_NOT_ALLOWED (422) for names, descriptions, rules, ring text; CITY_TOO_EXACT for club city', async () => {
  const admin = await rider('Club Guard Admin');
  const bad = await t.api('POST', '/crews', { name: 'Sh1t Riders', visibility: 'public' }, admin.token);
  assert.deepEqual([bad.status, bad.json.code], [422, 'TEXT_NOT_ALLOWED']);
  assert.equal((await t.api('POST', '/crews', { name: 'Scunthorpe Riders', visibility: 'public' }, admin.token)).status, 201);
  const crew = (await t.api('POST', '/crews', { name: 'Guarded Club', visibility: 'public' }, admin.token)).json.crew;
  const desc = await t.api('PATCH', `/crews/${crew.crewId}`, { description: 'All b!tches welcome' }, admin.token);
  assert.deepEqual([desc.status, desc.json.code], [422, 'TEXT_NOT_ALLOWED']);
  const rule = await t.api('PATCH', `/crews/${crew.crewId}`, { houseRules: ['Ride safe', 'No f*cking around'] }, admin.token);
  assert.deepEqual([rule.status, rule.json.code, rule.json.reason, rule.json.index], [422, 'TEXT_NOT_ALLOWED', 'LANGUAGE', 1]);
  const ring = await t.api('PATCH', `/crews/${crew.crewId}`, { look: { ringText: 'chutiya crew' } }, admin.token);
  assert.deepEqual([ring.status, ring.json.code, ring.json.key], [422, 'TEXT_NOT_ALLOWED', 'ringText']);
  const city = await t.api('PATCH', `/crews/${crew.crewId}`, { city: 'Sector seventeen' }, admin.token);
  assert.deepEqual([city.status, city.json.code], [422, 'CITY_TOO_EXACT']);
  assert.equal((await t.api('PATCH', `/crews/${crew.crewId}`, { city: 'Hyderabad', houseRules: ['Full gear on every ride.'] }, admin.token)).status, 200);
  // The error never names the word.
  for (const r of [bad, desc, rule, ring]) assert.ok(!/sh1t|b!tch|f\*ck|chutiya/i.test(r.json.error), r.json.error);
});
