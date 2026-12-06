'use strict';
/**
 * v3.62 text guard (negative-scenario fixes 12, 13, 31): the one place for
 *   - abusive words (English + common Hindi / Telugu, transliterated and in script) in text other riders see:
 *     bio, city, club name / description / house rules / ring text / city, crew names  -> 422 TEXT_NOT_ALLOWED;
 *   - phone numbers in any disguise (digit words, spaced digits, keycap emoji, full-width / Devanagari / Telugu
 *     numerals), @handles and contact-platform ids in a bio                                -> 422 BIO_CONTACT;
 *   - a profile city that is an address (digits, pin codes, "2nd Cross", "Sector seventeen") -> 422 CITY_TOO_EXACT.
 *
 * The app mirrors the phone / handle / platform / city rules in lib/domain/profile/profile_about_v362.dart so it can
 * say what is wrong before Save; both are tested against gateway/test/fixtures/text_guard_cases_362.json. The word
 * list stays here only (the app shows the gateway's message). Never log the list or the word that matched.
 *
 * PHONE RULE (clear definition, so normal numbers pass):
 *   A "run" is digits and digit words (one..nine, ek..nau, okati..tommidi, in Latin, Devanagari or Telugu script,
 *   plus double / triple and the tens) joined only by spaces, . - _ ( ) + * / # ~ | or emoji (not ':', so "05:30-08:30" is a time). Any other word ends
 *   the run, and so does a comma followed by a space ("350, 650"). A run of 7 or more digits is a phone number,
 *   EXCEPT:
 *     - a comma-grouped amount ("1,20,000", "12,00,000 km"): up to 6 digits always, 7 to 9 digits only before a unit
 *       word (km, miles, rides, ...);
 *     - years only ("2015-2023", "2019 / 2021");
 *     - a date ("12.05.2019", "1/1/24").
 *   So "ridden 1,20,000 km", "since 2015", "Duke 390 and RC 200" pass; "98765 43210", "nine eight seven six five four
 *   three", "9️⃣8️⃣7️⃣6️⃣5️⃣4️⃣3️⃣", "９８７６５４３２１０" and "९८७६५४३२१०" are refused.
 */

// ------------------------------------------------------------------ normalisation
// Zero of each decimal-digit block mapped to ASCII (both apps use this same table; Dart has no NFKC).
const DIGIT_ZEROS = [0x0660, 0x06F0, 0x0966, 0x09E6, 0x0A66, 0x0AE6, 0x0B66, 0x0BE6, 0x0C66, 0x0CE6, 0x0D66, 0xFF10];

/** Lower case, other-script digits as ASCII, keycap / variation marks removed, circled digits as digits. */
function normaliseDigits(s) {
  let out = '';
  for (const ch of String(s)) {
    const cp = ch.codePointAt(0);
    let mapped = null;
    for (const z of DIGIT_ZEROS) if (cp >= z && cp <= z + 9) { mapped = String(cp - z); break; }
    if (mapped === null && cp >= 0x2460 && cp <= 0x2468) mapped = String(cp - 0x2460 + 1); // ① .. ⑨
    if (mapped === null && cp === 0x24EA) mapped = '0'; // ⓪
    if (mapped === null && (cp === 0xFE0F || cp === 0x20E3)) mapped = ''; // keycap 1️⃣ = 1 FE0F 20E3
    out += mapped === null ? ch : mapped;
  }
  return out.toLowerCase();
}

// ------------------------------------------------------------------ digit words
/** Digit words and how many digits each stands for. */
const DIGIT_WORDS = new Map([
  // English
  ['zero', 1], ['one', 1], ['two', 1], ['three', 1], ['four', 1], ['five', 1], ['six', 1], ['seven', 1], ['eight', 1], ['nine', 1],
  ['double', 1], ['triple', 2],
  ['ten', 2], ['twenty', 2], ['thirty', 2], ['forty', 2], ['fifty', 2], ['sixty', 2], ['seventy', 2], ['eighty', 2], ['ninety', 2],
  // Hindi (Latin)
  ['shunya', 1], ['shoonya', 1], ['sunya', 1], ['ek', 1], ['do', 1], ['teen', 1], ['tin', 1], ['char', 1], ['chaar', 1],
  ['panch', 1], ['paanch', 1], ['chhe', 1], ['chhah', 1], ['che', 1], ['cheh', 1], ['saat', 1], ['sat', 1],
  ['aath', 1], ['ath', 1], ['aat', 1], ['nau', 1], ['nav', 1],
  // Telugu (Latin)
  ['sunna', 1], ['soonya', 1], ['okati', 1], ['okkati', 1], ['rendu', 1], ['moodu', 1], ['mudu', 1], ['naalugu', 1], ['nalugu', 1],
  ['aidu', 1], ['ayidu', 1], ['aaru', 1], ['aru', 1], ['edu', 1], ['eedu', 1], ['enimidi', 1], ['enimidhi', 1], ['tommidi', 1], ['thommidi', 1],
  // Hindi (Devanagari)
  ['शून्य', 1], ['एक', 1], ['दो', 1], ['तीन', 1], ['चार', 1], ['पांच', 1], ['पाँच', 1], ['छह', 1], ['छः', 1], ['छे', 1], ['सात', 1], ['आठ', 1], ['नौ', 1],
  // Telugu (script)
  ['సున్నా', 1], ['సున్న', 1], ['ఒకటి', 1], ['రెండు', 1], ['మూడు', 1], ['నాలుగు', 1], ['ఐదు', 1], ['ఆరు', 1], ['ఏడు', 1], ['ఎనిమిది', 1], ['తొమ్మిది', 1],
]);

const UNIT_WORDS = new Set(['km', 'kms', 'kilometre', 'kilometres', 'kilometer', 'kilometers', 'mile', 'miles', 'mi',
  'k', 'ride', 'rides', 'rider', 'riders', 'member', 'members', 'ft', 'feet', 'm', 'metre', 'metres', 'meter', 'meters',
  'hrs', 'hours', 'days', 'trips', 'kmph']);

const PLACEHOLDER = '\uE000'; // ends a run (an allowed amount was here)
const COMMA_GROUPED = /(?<![\d,])\d{1,3}(?:,\d{2,3})+(?![\d,])/g;
const INDIAN_GROUPING = /^\d{1,2}(?:,\d{2})*,\d{3}$/;
const WESTERN_GROUPING = /^\d{1,3}(?:,\d{3})+$/;
const TOKEN = /(\d+)|([\p{L}\p{M}]+)|(\s+)|(.)/gsu;
const GLUE = /^[.\-‐-―_()+*/#~|•·]$/u;
const SYMBOL = /^\p{S}$/u; // symbols and emoji (same as the app)

/** Valid comma-grouped amounts swapped for a run breaker (see PHONE RULE). */
function dropAmounts(s) {
  return s.replace(COMMA_GROUPED, (m, offset, whole) => {
    if (!INDIAN_GROUPING.test(m) && !WESTERN_GROUPING.test(m)) return m;
    const digits = m.replace(/,/g, '').length;
    if (digits <= 6) return PLACEHOLDER;
    if (digits > 9) return m;
    const next = (whole.slice(offset + m.length).match(/^\s*([\p{L}]+)/u) || [])[1];
    return next && UNIT_WORDS.has(next) ? PLACEHOLDER : m;
  });
}

/** The runs in `s`: [{ digits, groups: ['2015', ...], words }] (see PHONE RULE). */
function runsOf(s) {
  const text = dropAmounts(normaliseDigits(s));
  const runs = [];
  let cur = null;
  const end = () => { if (cur && cur.digits > 0) runs.push(cur); cur = null; };
  const add = () => (cur = cur || { digits: 0, groups: [], words: 0, seps: [] });
  let m;
  TOKEN.lastIndex = 0;
  const tokens = [];
  while ((m = TOKEN.exec(text)) !== null) tokens.push(m);
  for (let i = 0; i < tokens.length; i++) {
    const [tok, num, word, space, other] = tokens[i];
    if (num) {
      add(); cur.digits += num.length; cur.groups.push(num);
    } else if (word) {
      const n = DIGIT_WORDS.get(word);
      if (n === undefined) { end(); continue; }
      add(); cur.digits += n; cur.words += 1;
    } else if (space) {
      // glue
    } else if (other === ',') {
      // "98765,43210" glues; "350, 650" and "2015, 1990" end the run.
      const prev = tokens[i - 1] && tokens[i - 1][1];
      const next = tokens[i + 1] && tokens[i + 1][1];
      if (!(prev && next)) end();
    } else if (GLUE.test(tok) || SYMBOL.test(tok)) {
      if (cur) cur.seps.push(tok);
    } else {
      end();
    }
  }
  end();
  return runs;
}

const isYear = (g) => /^(19|20)\d\d$/.test(g);
function isDate(run) {
  if (run.words || run.groups.length !== 3) return false;
  const [a, b, c] = run.groups;
  if (a.length > 2 || b.length > 2 || !(c.length === 2 || c.length === 4)) return false;
  const x = Number(a), y = Number(b);
  const dm = (d, mo) => d >= 1 && d <= 31 && mo >= 1 && mo <= 12;
  return dm(x, y) || dm(y, x);
}

/** True when `s` has a phone number in any disguise (see PHONE RULE). */
function hasPhoneLike(s) {
  return runsOf(s).some((r) => {
    if (r.digits < 7) return false;
    if (!r.words && r.groups.every(isYear)) return false;
    if (isDate(r)) return false;
    return true;
  });
}

// ------------------------------------------------------------------ handles and contact platforms
const HANDLE = /(^|[^\p{L}\p{N}_.@])@[\p{L}\p{N}_.]{2,}/u;
const PLATFORMS = new Set(['insta', 'instagram', 'ig', 'whatsapp', 'whatsap', 'watsapp', 'watsap', 'telegram',
  'snap', 'snapchat', 'fb', 'facebook', 'youtube', 'yt', 'twitter', 'threads', 'discord', 'signal', 'linkedin', 'sharechat', 'moj']);
const ID_WORDS = new Set(['id', 'handle', 'username', 'user', 'acc', 'account', 'no', 'number', 'num']);
const ID_SEP = /^[:=>\-–—]+$/;
const CONTACT_ME = /(^|[^\p{L}])(dm|pm|inbox|whatsapp|telegram|ping)\s+me\b/u;
/** A token that reads as an account id: letters with _ . or digits ("rider_raj", "raj.rides", "raj99"). */
const idLike = (t) => /[\p{L}]/u.test(t) && /[_.\d]/.test(t) && t.replace(/[^\p{L}\p{N}]/gu, '').length >= 3;

/** @handles, "<platform>: <id>", "<platform> rider_raj", "dm me". */
function hasContactHandle(s) {
  const text = normaliseDigits(s);
  if (HANDLE.test(text)) return true;
  if (CONTACT_ME.test(text)) return true;
  const toks = text.split(/\s+/).filter(Boolean);
  for (let i = 0; i < toks.length; i++) {
    // "insta:" / "ig-" / "(insta)" -> the word and what is glued after it.
    const mm = toks[i].match(/^[^\p{L}]*([\p{L}]+)(.*)$/u);
    if (!mm || !PLATFORMS.has(mm[1])) continue;
    // Glued id ("insta:rider_raj", "ig-raj99").
    if (/^[:=>\-–—]+[\p{L}\p{N}]/u.test(mm[2])) return true;
    let explicit = /[:=>\-–—]/.test(mm[2]);
    let j = i + 1;
    // Skip "id", "handle", ":", "-", "is", "at", "on": an id word or a separator makes the next token an id.
    while (j < toks.length) {
      const w = toks[j].replace(/[^\p{L}]/gu, '');
      if (ID_SEP.test(toks[j]) || ID_WORDS.has(w)) explicit = true;
      else if (!['is', 'at', 'on'].includes(w) || /[\p{N}_.]/u.test(toks[j])) break;
      if (/[:=]$/.test(toks[j])) explicit = true;
      j++;
    }
    const next = toks[j];
    if (!next) continue;
    if (idLike(next)) return true;
    if (explicit && /[\p{L}\p{N}]{3,}/u.test(next)) return true;
  }
  return false;
}

// ------------------------------------------------------------------ city
const ADDRESS_WORDS = new Set(['street', 'st', 'road', 'rd', 'lane', 'ln', 'cross', 'main', 'sector', 'sec', 'flat', 'flats',
  'apartment', 'apartments', 'apt', 'block', 'blk', 'plot', 'house', 'hno', 'door', 'floor', 'phase', 'stage', 'tower', 'wing',
  'gali', 'marg', 'galli']);
const NUMBER_HINTS = new Set(['no', 'number', 'num', 'first', 'second', 'third', 'fourth', 'fifth', 'sixth', 'seventh', 'eighth',
  'ninth', 'tenth', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen',
  'i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii', 'viii', 'ix', 'x', 'xi', 'xii', 'a', 'b', 'c', 'd']);

/** A profile city that is an address: any digit (pin, house or plot number) or an address word next to a number. */
function cityTooExact(s) {
  const text = normaliseDigits(s);
  if (/\d/.test(text) || /#/.test(text)) return true;
  const words = text.split(/[^\p{L}\p{M}]+/u).filter(Boolean);
  const numberish = (w) => w !== undefined && (NUMBER_HINTS.has(w) || DIGIT_WORDS.has(w));
  for (let i = 0; i < words.length; i++) {
    if (!ADDRESS_WORDS.has(words[i])) continue;
    if (numberish(words[i - 1]) || numberish(words[i + 1])) return true;
    // "h no", "d no", "house no"
  }
  return /(^|[^\p{L}])(h|d)\s*\.?\s*no\b/u.test(text);
}

// ------------------------------------------------------------------ abusive words
// Kept short on purpose. Whole words after normalisation (Scunthorpe-safe: "Kshitij", "cockpit", "Sussex",
// "dengue", "Scunthorpe" pass). Left out on purpose: kutta / kukka (dog), saala, gudda (Kannada: hill), chakka
// (cricket six), dick (a name), cock (rooster). Never log this list or the word that matched.
const ABUSE = [
  // English
  'fuck', 'fucker', 'fucking', 'fuckin', 'fucked', 'motherfucker', 'mofo', 'shit', 'shithead', 'bullshit', 'bitch',
  'bastard', 'asshole', 'arsehole', 'dickhead', 'cunt', 'twat', 'wanker', 'slut', 'whore', 'pussy', 'cocksucker',
  'nigger', 'nigga', 'faggot', 'fag', 'retard',
  // Hindi / Urdu (Latin)
  'madarchod', 'maderchod', 'madarchood', 'behenchod', 'bhenchod', 'benchod', 'bhanchod', 'behnchod', 'chutiya', 'chutia',
  'chutiye', 'chootiya', 'gandu', 'gaandu', 'randi', 'bhosdike', 'bhosadike', 'bhosdi', 'bhosda', 'lund', 'lauda', 'lavda',
  'lawda', 'loda', 'harami', 'haramkhor', 'kamina', 'kamine', 'bsdk', 'bkl', 'jhaatu', 'chodu',
  // Telugu (Latin)
  'dengu', 'dengey', 'dengei', 'denga', 'lanja', 'lanjakoduku', 'lanjakodaka', 'lanjodka', 'kojja', 'modda', 'pooku',
  'puku', 'erripuku', 'nakodaka',
  // Hindi (Devanagari)
  'मादरचोद', 'बहनचोद', 'भेनचोद', 'चूतिया', 'चुतिया', 'गांडू', 'गाँडू', 'रंडी', 'भोसड़ी', 'भोसडीके', 'भोसड़ीके', 'हरामी', 'लौड़ा',
  // Telugu (script)
  'లంజ', 'లంజకొడుకు', 'దెంగు', 'మొడ్డ', 'పూకు', 'కొజ్జ',
];
/** Never innocent inside a longer word: also refused as part of one ("fuckoff", "chutiyagiri"). */
// Not shit / cunt / nigg: they sit inside "Kshitij", "Scunthorpe", "Sniggle". Not chod: Hinglish "chod" = leave.
// 'tg' is not a platform word: it is the Telangana number-plate prefix.
const ABUSE_INSIDE = ['fuck', 'motherfucker', 'madarchod', 'behenchod', 'bhenchod', 'chutiya', 'chutia', 'bhosdike', 'lanjakoduku',
  'bitch', 'whore', 'asshole', 'gandu', 'bsdk'];
const SUFFIXES = ['', 's', 'es', 'er', 'ers', 'ing', 'in', 'ed', 'y', 'z'];
const ABUSE_SET = new Set(ABUSE);
const dedupe = (w) => w.replace(/(.)\1+/gu, '$1');
const ABUSE_DEDUPED = new Map(ABUSE.map((w) => [dedupe(w), w.length]));

// Look-alike letters (Cyrillic / Greek) and leetspeak, applied only to tokens that have a letter ("2015" stays).
const LOOKALIKE = { 'а': 'a', 'е': 'e', 'о': 'o', 'р': 'p', 'с': 'c', 'у': 'y', 'х': 'x', 'і': 'i', 'ѕ': 's', 'к': 'k', 'м': 'm', 'т': 't', 'ο': 'o', 'α': 'a', 'ν': 'v' };
const LEET = { 0: 'o', 3: 'e', 4: 'a', '@': 'a', 5: 's', $: 's', 7: 't', '!': 'i', '|': 'i', 8: 'b', 9: 'g', '+': 't' };

function matchesWord(w) {
  if (!w) return false;
  for (const suf of SUFFIXES) {
    if (suf && !w.endsWith(suf)) continue;
    const base = suf ? w.slice(0, -suf.length) : w;
    if (ABUSE_SET.has(base)) return true;
    // Stretched letters ("fuuuuck", "shiiit"): only when the word is longer than the listed one, so "moda" (late)
    // never matches "modda".
    const d = dedupe(base);
    if (ABUSE_DEDUPED.has(d) && base.length > ABUSE_DEDUPED.get(d)) return true;
  }
  return ABUSE_INSIDE.some((x) => w.includes(x) || dedupe(w).includes(dedupe(x)));
}

/** Variants of one raw token, letters only, for the word check (leet "1" read as both i and l). */
function forms(raw) {
  let t = raw.normalize('NFKD').replace(/[̀-ͯ]/g, '').normalize('NFC').toLowerCase();
  t = [...t].map((c) => LOOKALIKE[c] || c).join('');
  if (!/[\p{L}]/u.test(t)) return [];
  const leet = [...t].map((c) => (LEET[c] !== undefined ? LEET[c] : c)).join('');
  return [...new Set([leet.replace(/1/g, 'i'), leet.replace(/1/g, 'l')])]
    .map((x) => x.replace(/[^\p{L}\p{M}*]/gu, ''))
    .filter(Boolean);
}

/** True when `s` has an abusive word (see the list notes above). */
function hasAbuse(s) {
  if (typeof s !== 'string' || !s.trim()) return false;
  const raw = s.replace(/[\u200B-\u200D\u2060\uFEFF\u00AD]/g, '').split(/[\s,;:?"'()[\]{}<>/\\]+/).filter(Boolean);
  const words = [];
  for (const r of raw) for (const f of forms(r)) words.push(f);
  // Hyphen / dot inside a token was dropped by forms(); also check each part ("good-bitch" -> good, bitch).
  for (const r of raw) if (/[-._]/.test(r)) for (const part of r.split(/[-._]+/)) for (const f of forms(part)) words.push(f);
  for (const w of words) {
    if (w.includes('*')) {
      // Masked words ("f*ck", "sh**"): each * stands for one letter.
      const re = new RegExp(`^${w.replace(/[^\p{L}\p{M}*]/gu, '').replace(/\*/g, '\\p{L}')}$`, 'u');
      if (/\p{L}/u.test(w) && ABUSE.some((x) => re.test(x))) return true;
      continue;
    }
    if (matchesWord(w)) return true;
  }
  // Spaced-out letters ("f u c k", "s.h.i.t" split by spaces): join runs of one-letter tokens.
  const singles = [];
  const flush = () => { if (singles.length >= 3 && matchesWord(singles.join(''))) return true; singles.length = 0; return false; };
  for (const r of raw) {
    const f = forms(r)[0] || '';
    if ([...f].length === 1) singles.push(f);
    else if (flush()) return true;
  }
  return flush();
}

// ------------------------------------------------------------------ money asks (v3.62 club-hosted rides)
/**
 * v3.62 club rides (owner, 5 Dec 2026: "Nothing is collected in CoRoute"): a host's text may give a road-cost ESTIMATE
 * ("Fuel about 1,300"), never ask riders for money. Refused: UPI ids (name@bank), payment apps, bank words, and the
 * words advance / deposit / pay / payment / send money / booking or token amount. The app mirrors this list in
 * lib/domain/club_rides/club_ride_text.dart (its copy is built so the Play policy scan sees no banned literal).
 */
const UPI_ID = /[\p{L}\p{N}._-]{2,}@[a-z][a-z0-9]{1,}/iu;
const MONEY_WORDS = /(^|[^\p{L}])(advance|advances|deposit|deposits|prepay|prepaid|pay|pays|paying|paid|payment|payments|payable|upi|gpay|googlepay|phonepe|paytm|bhim|neft|imps|rtgs|ifsc|a\/c)(?![\p{L}])/iu;
const MONEY_PHRASES = /(google\s+pay|phone\s+pe|bank\s+(account|details|transfer)|account\s+(no|number)|send\s+(money|cash|the\s+amount)|transfer\s+(money|cash|the\s+amount)|money\s+transfer|booking\s+(amount|money)|token\s+(amount|money)|collect(ing)?\s+(money|cash)|cash\s+to\s+(me|us|the\s+host))/iu;

/** True when the text asks for money (or names a way to send it). Plain amounts and "fuel", "stay", "tolls" pass. */
function hasMoneyAsk(s) {
  const t = normaliseDigits(String(s || '')).normalize('NFKC');
  return UPI_ID.test(t) || MONEY_WORDS.test(t) || MONEY_PHRASES.test(t);
}

module.exports = { hasAbuse, hasPhoneLike, hasContactHandle, cityTooExact, normaliseDigits, runsOf, hasMoneyAsk };
