'use strict';
/**
 * v3.62 "Who sees what" (owner, 4 Dec 2026): ONE profile privacy model. It replaces the two overlapping settings
 * "Show my ride totals to everyone" (`publicStats`) and the Road cred per-item audiences (`ridingPrivacy`).
 *
 *  - Everyone (always, not configurable): total km, rides count, level, Road points, patch count, riding since, city.
 *  - Friends (each switch is the rider's choice, default ON): detailed ride stats (hours, longest ride, average ride,
 *    monthly chart), the ride list on the profile, garage, patches in detail (and awards), clubs, rider score,
 *    last ride. The bio is shown to everyone unless the rider turns "Show bio to everyone" off (then friends only).
 *  - Never shown to another rider: exact locations, home / commute places, speed rankings, phone, e-mail, medical.
 *
 * A stranger gets every friends item locked whatever the switch says, so the switch state itself never leaks.
 * A rider's stored choice is enforced whatever the admin switches say (a switch only hides the editing screen).
 *
 * Migration is lazy (never a bulk write to user documents): `shareOf(user)` reads the stored `friendsSee`; a rider who
 * never saved one gets it derived from the old settings (ridingPrivacy rideStats "me" -> ride stats off; badges or
 * awards "me" -> patches off). It is written only when the rider saves. `publicStats: false` has no friends
 * equivalent: ride totals are public under the owner's rule.
 *
 * Also the city and bio rules (plain text, checked before they are stored and shown to other riders).
 */

/** Friends items, in screen order. */
const FRIEND_KEYS = Object.freeze(['rideStats', 'rideList', 'garage', 'patches', 'clubs', 'riderScore', 'lastRide']);
const DEFAULT_FRIENDS = Object.freeze(Object.fromEntries(FRIEND_KEYS.map((k) => [k, true])));
/** Shown to everyone, always (documentation and the app's read-only list). */
const PUBLIC_ITEMS = Object.freeze(['totalKm', 'rides', 'level', 'roadPoints', 'patchCount', 'ridingSince', 'city']);

const CITY_MAX = 40;
const BIO_MAX = 160;

/** The rider's friends switches (stored, else derived from the old settings) and the bio switch. Pure. */
function shareOf(user) {
  const u = user || {};
  const out = { ...DEFAULT_FRIENDS };
  const stored = u.friendsSee;
  if (stored && typeof stored === 'object' && !Array.isArray(stored)) {
    for (const k of FRIEND_KEYS) if (typeof stored[k] === 'boolean') out[k] = stored[k];
  } else {
    const rp = u.ridingPrivacy && typeof u.ridingPrivacy === 'object' ? u.ridingPrivacy : {};
    if (rp.rideStats === 'me') out.rideStats = false;
    if (rp.badges === 'me' || rp.awards === 'me') out.patches = false;
  }
  return { friends: out, bioPublic: u.bioPublic !== false };
}

/**
 * Validates a `friendsSee` body (partial is fine) against the current switches. Returns { ok, friends } or
 * { ok:false, error, code }. Unknown keys and non-booleans are refused.
 */
function cleanFriendsSee(body, current = DEFAULT_FRIENDS) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'Send what friends may see.', code: 'BAD_SHARE' };
  const out = { ...DEFAULT_FRIENDS, ...current };
  for (const [k, v] of Object.entries(body)) {
    if (!FRIEND_KEYS.includes(k)) return { ok: false, error: `Unknown item: ${String(k).slice(0, 30)}.`, code: 'BAD_SHARE' };
    if (typeof v !== 'boolean') return { ok: false, error: 'Each item must be on or off.', code: 'BAD_SHARE' };
    out[k] = v;
  }
  return { ok: true, friends: out };
}

/**
 * What a viewer may see of `user`. rel = { self, friend }. Self: everything. Friend: their switches. Anyone else:
 * no friends item (whatever the switch says). `bio` follows "Show bio to everyone" for non-friends.
 */
function visibleTo(user, rel = {}) {
  const s = shareOf(user);
  const out = {};
  for (const k of FRIEND_KEYS) out[k] = !!rel.self || (!!rel.friend && s.friends[k]);
  out.bio = !!rel.self || !!rel.friend || s.bioPublic;
  return out;
}

/**
 * v3.62 audiences an older v3.62 build sends to PUT /me/road-cred/privacy, translated: "me" turns the matching
 * friends item off, anything else on. level and roadPoints are public now and are ignored. Returns the friends map.
 */
function friendsFromAudiences(body, current = DEFAULT_FRIENDS) {
  const out = { ...DEFAULT_FRIENDS, ...current };
  const b = body && typeof body === 'object' ? body : {};
  if (typeof b.rideStats === 'string') out.rideStats = b.rideStats !== 'me';
  const pat = [b.badges, b.awards].filter((x) => typeof x === 'string');
  if (pat.length) out.patches = !pat.includes('me');
  return out;
}

// ------------------------------------------------------------------ city and bio
const TG = require('./text_guard');
// Control, invisible and text-direction characters (as validate.js); joiners U+200C/U+200D stay (Indian scripts).
const INVISIBLE = /[\u0000-\u001F\u007F-\u009F\u2028\u2029\u200B\u200E\u200F\u202A-\u202E\u2060-\u2064\u2066-\u2069\uFEFF]/g;
const CITY_RE = /^[\p{L}\p{M}][\p{L}\p{M} .'-]*$/u;
const EMAIL_RE = /[^\s@]+@[^\s@]+\.[^\s@]+/;
const LINK_RE = /(https?:\/\/|\bwww\.|\b(wa|t)\.me\b|\bbit\.ly\b|\b[a-z0-9-]+\.(com|in|net|org|io|co|me|ly|app|link|xyz|info|biz|gg|to|site|online|shop|store)\b(\/|\s|$))/i;
const PAYMENT_RE = /(\u20B9|\binr\b|\brs\.?\s*\d|price|pricing|payment|\bpay\s*(me|now|via|on)\b|\bupi\b|paytm|gpay|google\s*pay|phonepe|coupon|discount|\bbuy\b|\bsell(ing)?\b|for\s+sale|\bcash\b)/i;

/**
 * v3.62 (negative-scenario fix 12): a phone number in any disguise: 7 or more digits in one run of digits and digit
 * words (English / Hindi / Telugu, spaced, dotted, keycap emoji, full-width / Devanagari / Telugu numerals). Amounts
 * ("1,20,000 km"), years ("2015-2023") and dates pass. The rule is text_guard.js hasPhoneLike (PHONE RULE there).
 */
function hasPhone(s) {
  return TG.hasPhoneLike(s);
}

const CITY_TOO_EXACT_MSG = 'Town or city only, please: no house numbers, pin codes or street names.';
const TEXT_NOT_ALLOWED_MSG = 'Please change the wording: some words are not allowed on CoRoute.';

/**
 * [value] or [null, message, code]. '' clears. A town or city name only: letters, spaces, . ' - ; never digits.
 * v3.62 (fixes 13, 31): digits (pin codes, house / plot numbers, any script) or an address word with a number
 * ("2nd Cross", "Sector seventeen", "Flat no") -> CITY_TOO_EXACT; abusive words -> TEXT_NOT_ALLOWED.
 */
function cleanCity(v) {
  if (v === null) return [''];
  if (typeof v !== 'string') return [null, 'This field must be text.', 'BAD_CITY'];
  const s = v.replace(INVISIBLE, ' ').trim().replace(/\s+/g, ' ');
  if (s === '') return [''];
  if (s.length > CITY_MAX) return [null, `Use at most ${CITY_MAX} characters for your city.`, 'BAD_CITY'];
  if (TG.cityTooExact(s)) return [null, CITY_TOO_EXACT_MSG, 'CITY_TOO_EXACT'];
  if (TG.hasAbuse(s)) return [null, TEXT_NOT_ALLOWED_MSG, 'TEXT_NOT_ALLOWED'];
  if (!CITY_RE.test(s)) return [null, 'Use a town or city name: letters only, no numbers.', 'BAD_CITY'];
  return [s];
}

/**
 * [value] or [null, message, code]. '' clears. Plain text on one line, at most 160 characters; no phone numbers,
 * e-mail addresses or links (riders are protected from contact scraping), no selling or money talk.
 */
function cleanBio(v) {
  if (v === null) return [''];
  if (typeof v !== 'string') return [null, 'This field must be text.', 'BAD_BIO'];
  const s = v.replace(INVISIBLE, ' ').trim().replace(/\s+/g, ' ');
  if (s === '') return [''];
  if ([...s].length > BIO_MAX) return [null, `Keep your bio to ${BIO_MAX} characters.`, 'BIO_TOO_LONG'];
  if (EMAIL_RE.test(s)) return [null, 'Leave e-mail addresses out of your bio. Riders reach you through CoRoute.', 'BIO_CONTACT'];
  if (hasPhone(s)) return [null, 'Leave phone numbers out of your bio. Riders reach you through CoRoute.', 'BIO_CONTACT'];
  if (LINK_RE.test(s)) return [null, 'Leave links out of your bio.', 'BIO_LINK'];
  // v3.62 (fix 12): @handles and "insta: rider_raj" / "dm me" (after links, so "wa.me/..." stays BIO_LINK).
  if (TG.hasContactHandle(s)) return [null, 'Leave social media handles and contact ids out of your bio. Riders reach you through CoRoute.', 'BIO_CONTACT'];
  if (TG.hasAbuse(s)) return [null, TEXT_NOT_ALLOWED_MSG, 'TEXT_NOT_ALLOWED'];
  if (PAYMENT_RE.test(s)) return [null, 'Keep your bio about riding: no selling or money talk.', 'BIO_SELLING'];
  return [s];
}

module.exports = {
  FRIEND_KEYS, DEFAULT_FRIENDS, PUBLIC_ITEMS, CITY_MAX, BIO_MAX,
  shareOf, cleanFriendsSee, visibleTo, friendsFromAudiences, cleanCity, cleanBio, hasPhone, CITY_TOO_EXACT_MSG, TEXT_NOT_ALLOWED_MSG,
};
