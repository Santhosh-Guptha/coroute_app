'use strict';
/**
 * v3.62 operator web console (public/operator/console_v2.js): loaded by the console page, registers the v2 sections,
 * never shows a speed (the live board and the old live list), and has no money words (owner, 6 Dec 2026).
 */
const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');

const dir = path.join(__dirname, '..', 'public', 'operator');
const read = (f) => fs.readFileSync(path.join(dir, f), 'utf8');

test('the console page loads console_v2.js after operator.js and has the hidden v2 sections', () => {
  const html = read('index.html');
  const a = html.indexOf('/operator/operator.js');
  const b = html.indexOf('/operator/console_v2.js');
  assert.ok(a > 0 && b > a, 'console_v2.js after operator.js');
  for (const s of ['trips', 'requests', 'liveops', 'team', 'leads', 'account']) assert.match(html, new RegExp(`data-section="${s}"[^>]*data-v2|data-v2[^>]*data-section="${s}"`), s);
  assert.match(read('operator.js'), /window\.CoRouteOperator = \{/);
});

test('console_v2 registers every v2 section and parses', () => {
  const src = read('console_v2.js');
  assert.doesNotThrow(() => new Function(src));
  for (const s of ['overview', 'account', 'trips', 'requests', 'liveops', 'team', 'leads']) assert.match(src, new RegExp(`C\.sections\.${s} = `), s);
  assert.match(src, /The operator will share any trip arrangements with you directly\./);
});

test('no speed anywhere on the live views; no money words', () => {
  for (const f of ['console_v2.js', 'operator.js']) {
    const src = read(f);
    assert.ok(!/speedKmh|km\/h|\bkmh\b/i.test(src), `${f}: speed`);
  }
  const v2 = read('console_v2.js');
  for (const w of [/\bprice\b/i, /\bfees?\b/i, /\bpayments?\b/i, /\binvoice/i, /₹/, /\bbook now\b/i, /\bcheckout\b/i]) assert.ok(!w.test(v2), String(w));
});
