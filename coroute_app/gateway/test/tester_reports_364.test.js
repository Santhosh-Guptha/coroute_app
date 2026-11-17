'use strict';
/**
 * v3.64 tester checklist: the public page /testers and its two public routes, the admin list, validation, the
 * honeypot, the limit, and that nothing private leaks to the public routes.
 */
process.env.NODE_ENV = 'test';
process.env.BOOTSTRAP_ADMIN_EMAILS = 'tr.admin@coroute.test';
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { boot } = require('./_helpers');
const TR = require('../src/tester_reports');

let t; let ipSeq = 0;
const ip = () => ({ 'X-Forwarded-For': `10.67.${Math.floor(++ipSeq / 250)}.${ipSeq % 250}` });
before(async () => { t = await boot(); });
after(async () => { await t.gw.shutdown(); });

const good = (extra = {}) => ({
  name: 'Ravi', contact: 'u/ravi_rides', device: { brand: 'Samsung', model: 'Galaxy S24', android: '14', appBuild: '3.55.0 (10035)' },
  bigText: true, results: { install: 'pass', big_text: 'fail', sos_group: 'fail', siren: 'skip' },
  notes: { big_text: 'Plan group ride was cut', sos_group: 'Took 6 seconds' }, general: 'Nice app', ...extra,
});

test('checklist: every check has text; safety checks never ask to dial emergency numbers', () => {
  assert.ok(TR.CHECKS.length >= 25);
  const ids = new Set();
  for (const c of TR.CHECKS) {
    assert.ok(c.id && c.title && c.how && c.group, c.id);
    assert.ok(!ids.has(c.id), `duplicate ${c.id}`); ids.add(c.id);
    assert.ok(!/[–—]/.test(c.how + c.title), `no en/em dash in ${c.id}`);
    assert.ok(!/\b(call|dial) (112|108|100|1033)\b/i.test(c.how), `${c.id} must never ask to call an emergency number`);
  }
  for (const id of ['sos_group', 'sos_sms']) assert.match(TR.CHECKS.find((c) => c.id === id).how, /TELL YOUR EMERGENCY CONTACT FIRST/);
});

test('page and checklist are public; a report is stored; the admin sees it with a summary', async () => {
  const page = await fetch(`${t.origin}/testers`);
  assert.equal(page.status, 200);
  const html = await page.text();
  assert.match(html, /Tester checklist/);
  assert.match(html, /noindex/);
  assert.ok(page.headers.get('content-security-policy'), 'strict CSP');
  const ch = await t.api('GET', '/public/tester-checks', null, null, ip());
  assert.equal(ch.status, 200);
  assert.equal(ch.json.checks.length, TR.CHECKS.length);

  const r = await t.api('POST', '/public/tester-report', good(), null, ip());
  assert.equal(r.status, 201, JSON.stringify(r.json));
  assert.match(r.json.reportId, /^tr_/);

  const admin = await t.register('Tr Admin', 'tr.admin@coroute.test');
  const rider = await t.register('Tr Rider', 'tr.rider@coroute.test');
  assert.equal((await t.api('GET', '/admin/tester-reports', null, rider.token, ip())).status, 403);
  assert.equal((await t.api('GET', '/admin/tester-reports', null, null, ip())).status, 401);
  const l = await t.api('GET', '/admin/tester-reports', null, admin.token, ip());
  assert.equal(l.status, 200);
  const rep = l.json.reports.find((x) => x.reportId === r.json.reportId);
  assert.ok(rep);
  assert.deepEqual(rep.safetyFails, ['sos_group']);
  assert.equal(rep.fails, 2);
  const s = l.json.summary.find((x) => x.id === 'big_text');
  assert.equal(s.fail, 1);
  assert.equal(s.notes[0].text, 'Plan group ride was cut');
  assert.equal(rep.contact, 'u/ravi_rides', 'contact only for the admin');

  assert.equal((await t.api('DELETE', `/admin/tester-reports/${r.json.reportId}`, null, admin.token, ip())).status, 200);
  assert.equal((await t.api('DELETE', `/admin/tester-reports/${r.json.reportId}`, null, admin.token, ip())).status, 404);
});

test('validation: name, phone, at least one answer; unknown checks and values ignored; fields capped', async () => {
  assert.equal((await t.api('POST', '/public/tester-report', good({ name: 'x' }), null, ip())).json.code, 'NAME');
  assert.equal((await t.api('POST', '/public/tester-report', good({ device: {} }), null, ip())).json.code, 'DEVICE');
  assert.equal((await t.api('POST', '/public/tester-report', good({ results: { install: 'skip' } }), null, ip())).json.code, 'EMPTY');
  const doc = TR.parseReport(good({
    name: 'A'.repeat(200), results: { install: 'pass', made_up: 'pass', crash_test: 'maybe' }, notes: { install: 'n'.repeat(900), made_up: 'x' }, general: 'g'.repeat(5000),
  }));
  assert.equal(doc.name.length, 40);
  assert.deepEqual(Object.keys(doc.results), ['install']);
  assert.equal(doc.notes.install.length, 500);
  assert.equal(doc.notes.made_up, undefined);
  assert.equal(doc.general.length, 1500);
  assert.equal(JSON.stringify(doc).includes('\u0000'), false);
});

test('honeypot: a bot filling the hidden field gets 201 but nothing is stored', async () => {
  const before = (await t.gw.repo.soda.query(TR.COLL, {}, { limit: 1000 })).length;
  const r = await t.api('POST', '/public/tester-report', good({ website: 'http://spam' }), null, ip());
  assert.equal(r.status, 201);
  assert.equal((await t.gw.repo.soda.query(TR.COLL, {}, { limit: 1000 })).length, before);
});

test('limit: 5 reports an hour from one network, the 6th is refused politely', async () => {
  const same = { 'X-Forwarded-For': '10.67.250.250' };
  for (let i = 0; i < 5; i++) assert.equal((await t.api('POST', '/public/tester-report', good(), null, same)).status, 201);
  const sixth = await t.api('POST', '/public/tester-report', good(), null, same);
  assert.equal(sixth.status, 429);
  assert.match(sixth.json.error, /Try again in an hour/);
});

test('page assets: no inline script, text set as text, no dashes or emoji', () => {
  const fs = require('fs'); const path = require('path');
  const html = fs.readFileSync(path.join(__dirname, '../public/testers.html'), 'utf8');
  const js = fs.readFileSync(path.join(__dirname, '../public/assets/testers.js'), 'utf8');
  assert.ok(!/<script>(?!\s*<\/script>)/.test(html.replace(/<script src=[^>]+><\/script>/g, '')), 'no inline script');
  assert.ok(!/innerHTML|insertAdjacentHTML|outerHTML|document\.write/.test(js));
  for (const s of [html, js]) assert.ok(!/[–—]/.test(s));
});
