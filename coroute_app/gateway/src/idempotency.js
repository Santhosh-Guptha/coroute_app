'use strict';
/**
 * v3.57.8 offline sync: safe replays of writes the app queued while it had no internet.
 *
 * The app sends `Idempotency-Key: <16-64 chars>` with every write it replays from its offline queue
 * (lib/data/services/offline_sync.dart). The first request with a key runs normally and its answer (status + JSON
 * body; never a 5xx) is kept for IDEMPOTENCY_TTL_MS per rider. A repeat with the same key (the phone lost the answer:
 * tunnel, timeout, app killed) gets the stored answer back with `Idempotent-Replayed: true` and does NOT run again, so
 * a chat message, an expense or an RSVP is never applied twice.
 *
 * - Only POST / PUT / PATCH / DELETE under /api with a valid signed-in token; anything else passes through untouched
 *   (requests without the header behave exactly as before).
 * - The same key still running on this node: 409 IDEMPOTENCY_IN_PROGRESS (the app retries later).
 * - The same key with another method / path: 422 IDEMPOTENCY_KEY_REUSED (a client bug, never silently replayed).
 * - Stored in the `idempotency_keys` collection (both gateway nodes see it), plus a small in-memory copy.
 *   Stored answers drop personal fields (phone, e-mail, emergency contact, medical, tokens): the app only reads a
 *   replay's status; bodies over 32 KB are stored as {ok:true} only. Expired rows are removed by sweep().
 * - Never used by SOS, crash or emergency text routes (those have their own delivery receipts and outbox).
 */
const crypto = require('crypto');
const { verifyToken } = require('./auth');

const COLLECTION = 'idempotency_keys';
const KEY_RE = /^[A-Za-z0-9_-]{16,64}$/;
const WRITE = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);
const TTL_MS = Number(process.env.IDEMPOTENCY_TTL_MS) > 0 ? Number(process.env.IDEMPOTENCY_TTL_MS) : 72 * 3600000;
const MAX_BODY = 32 * 1024;
const SKIP = [/^\/api\/auth\//, /^\/api\/convoys\/[^/]+\/sos/, /^\/api\/(v1\/)?sos\//, /^\/api\/admin\//];

// Personal fields never stored with a replay answer (users' medical / contact fields are encrypted at rest; a copy
// here would undo that). The app ignores a replay's body (it only needs the status).
const SENSITIVE = new Set(['phone', 'email', 'emergencyContact', 'emergencyContactName', 'emergencyContacts', 'bloodGroup', 'allergies',
  'medicalNotes', 'medical', 'medicalId', 'token', 'refreshToken', 'password', 'otp', 'secret']);
function strip(v, depth = 0) {
  if (depth > 20) return null;
  if (Array.isArray(v)) return v.map((x) => strip(x, depth + 1));
  if (v && typeof v === 'object') {
    const out = {};
    for (const [k, x] of Object.entries(v)) if (!SENSITIVE.has(k)) out[k] = strip(x, depth + 1);
    return out;
  }
  return v;
}

const hashOf = (userId, key) => crypto.createHash('sha256').update(`${userId}|${key}`).digest('hex').slice(0, 40);

function idempotency({ soda, clock = Date.now, logger = console, memoryMax = 2000 } = {}) {
  const memory = new Map(); // hash -> {status, body, method, path, at}
  const running = new Set();
  let ready = null;
  const ensure = () => {
    if (!ready) {
      ready = (async () => {
        await soda.ensureCollection(COLLECTION);
        await soda.ensureIndex(COLLECTION, { name: 'idempotency_keys_hash_ux', unique: true, fields: [{ path: 'hash' }] });
        await soda.ensureIndex(COLLECTION, { name: 'idempotency_keys_at_ix', fields: [{ path: 'at' }] });
      })().catch((e) => { ready = null; throw e; });
    }
    return ready;
  };
  const remember = (hash, row) => {
    memory.set(hash, row);
    if (memory.size > memoryMax) memory.delete(memory.keys().next().value);
  };
  const lookup = async (hash) => {
    const m = memory.get(hash);
    if (m && clock() - m.at < TTL_MS) return m;
    await ensure();
    const r = await soda.findOne(COLLECTION, { hash });
    if (!r || clock() - (r.value.at || 0) >= TTL_MS) return null;
    remember(hash, r.value);
    return r.value;
  };

  const middleware = async (req, res, next) => {
    try {
      const key = req.get('idempotency-key');
      if (!key || !WRITE.has(req.method)) return next();
      const path = (req.originalUrl || req.url || '').split('?')[0];
      if (!path.startsWith('/api/') || SKIP.some((re) => re.test(path))) return next();
      if (!KEY_RE.test(key)) return res.status(422).json({ error: 'Bad Idempotency-Key.', code: 'BAD_IDEMPOTENCY_KEY' });
      const auth = req.get('authorization') || '';
      const claims = auth.startsWith('Bearer ') ? verifyToken(auth.slice(7)) : null;
      if (!claims || !claims.sub) return next(); // the route's own auth answers
      const hash = hashOf(claims.sub, key);
      if (running.has(hash)) return res.status(409).json({ error: 'Still working on this. Try again in a moment.', code: 'IDEMPOTENCY_IN_PROGRESS' });
      const prev = await lookup(hash).catch(() => null);
      if (prev) {
        if (prev.method !== req.method || prev.path !== path) return res.status(422).json({ error: 'This key was used for another change.', code: 'IDEMPOTENCY_KEY_REUSED' });
        res.set('Idempotent-Replayed', 'true');
        return res.status(prev.status).json(prev.body);
      }
      running.add(hash);
      let settled = false;
      const done = () => { if (!settled) { settled = true; running.delete(hash); } };
      res.on('finish', done);
      res.on('close', done);
      const json = res.json.bind(res);
      res.json = (body) => {
        const status = res.statusCode;
        if (status < 500) {
          let text = '';
          try { text = JSON.stringify(body === undefined ? null : body); } catch { text = ''; }
          const stored = text && text.length <= MAX_BODY ? strip(body) : { ok: status < 400 };
          const row = { hash, method: req.method, path, status, body: stored, at: clock() };
          remember(hash, row);
          ensure().then(() => soda.insert(COLLECTION, row)).catch((e) => {
            if (!/unique|duplicate|exists/i.test(String(e && e.message))) logger.warn?.(`[idempotency] store failed: ${e.message}`);
          });
        }
        return json(body);
      };
      return next();
    } catch (e) {
      logger.warn?.(`[idempotency] ${e.message}`);
      return next();
    }
  };

  /** Removes rows older than the TTL (run by a leased job). Returns the count removed. */
  middleware.sweep = async (now = clock()) => {
    await ensure();
    let n = 0;
    for (const [h, row] of memory) if (now - row.at >= TTL_MS) memory.delete(h);
    if (typeof soda.removeWhere === 'function') n = await soda.removeWhere(COLLECTION, { at: { $lt: now - TTL_MS } }).catch(() => 0);
    return n || 0;
  };
  return middleware;
}

module.exports = { idempotency, strip, COLLECTION, KEY_RE, TTL_MS };
