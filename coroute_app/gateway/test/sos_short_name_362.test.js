'use strict';
/**
 * v3.62 QA5: "SOS from QA" / "Navigate to QA" showed for both "QA Captain" and "QA Rookie". The ride names in
 * src/convoys.js (SOS texts, join requests, responders) use one rule, the same as social_routes firstNameOf and the
 * app's StatusText. v3.62 privacy review: never a surname: "QA Rookie" -> "QA R.", "Jo Smith" -> "Jo S.", an
 * initial gives the next word ("K. Srinivas Rao" -> "Srinivas"); otherwise only the first word.
 */
process.env.NODE_ENV = 'test';
require('./_helpers');
const { test } = require('node:test');
const assert = require('node:assert/strict');
const C = require('../src/convoys');
const S = require('../src/social_routes');

test('ride names: two letters take the next word\'s initial, an initial gives the next word, never a surname', () => {
  assert.equal(C.firstNameOfUser('QA Captain'), 'QA C.');
  assert.equal(C.firstNameOfUser('QA Rookie'), 'QA R.');
  assert.equal(C.firstNameOfUser('Jo Smith'), 'Jo S.');
  assert.equal(C.firstNameOfUser('K. Srinivas Rao'), 'Srinivas');
  assert.equal(C.firstNameOfUser('K Srinivas'), 'Srinivas');
  assert.equal(C.firstNameOfUser('Santhosh Kumar Bukka'), 'Santhosh');
  assert.equal(C.firstNameOfUser('Asha'), 'Asha');
  assert.equal(C.firstNameOfUser('Jo'), 'Jo');
  assert.equal(C.firstNameOfUser(''), 'Rider');
  assert.equal(C.firstNameOfUser('   '), 'Rider');
  for (const n of ['Santhosh Kumar Bukka', 'Asha']) assert.equal(C.firstNameOfUser(n), S.firstNameOf(n));
});

// v3.62 review: the app's safety texts use the same name (StatusText.safetyName): never cut to "Chandrase.".
test('ride names: a long first word is kept whole (as the app safety texts)', () => {
  assert.equal(C.firstNameOfUser('Chandrasekhar Rao'), 'Chandrasekhar');
  assert.equal(C.firstNameOfUser('Venkatasubramanian Iyer'), 'Venkatasubramanian');
  assert.equal(C.firstNameOfUser('K. Chandrasekhar'), 'Chandrasekhar');
  assert.equal(C.firstNameOfUser('రమేష్ కుమార్'), 'రమేష్');
  assert.equal(C.firstNameOfUser('राजेश शर्मा'), 'राजेश');
});

// v3.62 review: a lone "." or "-" was returned as the name, so the 'Rider' / 'A rider' fallbacks never applied.
test('ride names: punctuation alone falls back to "Rider"; with a next word, that word', () => {
  for (const n of ['.', '-', ' - ', '...']) assert.equal(C.firstNameOfUser(n), 'Rider', JSON.stringify(n));
  assert.equal(C.firstNameOfUser('- Ravi'), 'Ravi');
  assert.equal(C.firstNameOfUser('- Ravi Kumar'), 'Ravi');
});
