'use strict';
/**
 * v3.64 Nightly encrypted export of curated intelligence tables to Object Storage.
 *
 *   node tool/intel_worker/backup_curated.js
 *
 * Backs up curated collections (intel_cur, intel_cur_meta, intel_cur_erased) to
 * Object Storage under curated-backup/YYYY/MM/DD/.
 * Encrypted with AES-256-GCM (INTEL_BACKUP_KEY or BACKUP_ENCRYPTION_KEY).
 * Retention is 14 days (enforced by bucket lifecycle rule delete-curated-backup-after-14d).
 */
const { SodaClient } = require('../../src/oracle/soda');
const { createParStore } = require('../../src/object_store');
const { exportCollections, encrypt, parseKey, sha256 } = require('../../src/backup_jobs');

const COLLECTIONS = ['intel_cur', 'intel_cur_meta', 'intel_cur_erased'];

async function main(env = process.env) {
  const sodaUrl = env.INTEL_SODA_URL;
  const user = env.INTEL_ORACLE_USER;
  const pass = env.INTEL_ORACLE_PASSWORD;
  const parUrl = env.INTEL_RAW_WRITE_PAR_URL || env.INTEL_RAW_PAR_URL || env.BACKUP_PAR_URL;
  const keyB64 = env.INTEL_BACKUP_KEY || env.BACKUP_ENCRYPTION_KEY;

  if (!sodaUrl || !user || !pass) throw new Error('Missing INTEL_SODA_URL, INTEL_ORACLE_USER, or INTEL_ORACLE_PASSWORD');
  if (!parUrl) throw new Error('Missing INTEL_RAW_PAR_URL / INTEL_RAW_WRITE_PAR_URL');
  if (!keyB64) throw new Error('Missing INTEL_BACKUP_KEY / BACKUP_ENCRYPTION_KEY');

  const key = parseKey(keyB64);
  const soda = new SodaClient({ baseUrl: sodaUrl, user, password: pass, timeoutMs: 30000 });
  const store = createParStore(parUrl);

  const now = Date.now();
  const d = new Date(now);
  const yyyy = d.getUTCFullYear();
  const mm = String(d.getUTCMonth() + 1).padStart(2, '0');
  const dd = String(d.getUTCDate()).padStart(2, '0');
  const hh = String(d.getUTCHours()).padStart(2, '0');

  const colls = await soda.listCollections().catch(() => []);
  const existing = COLLECTIONS.filter((c) => colls.includes(c));

  const { gz, counts, total } = await exportCollections(soda, existing.length ? existing : COLLECTIONS, { set: 'intel-curated', createdAt: now });
  const enc = encrypt(gz, key);

  const base = `curated-backup/${yyyy}/${mm}/${dd}/${hh}-intel-curated-${now}`;
  const encName = `${base}.json.gz.enc`;
  const manName = `${base}.manifest.json`;

  const manifest = {
    format: 'coroute-intel-curated-backup',
    version: 1,
    createdAt: d.toISOString(),
    object: encName,
    bytes: enc.length,
    gzipBytes: gz.length,
    sha256: sha256(gz),
    sha256Encrypted: sha256(enc),
    counts,
    total,
    collections: existing.length ? existing : COLLECTIONS,
    cipher: 'AES-256-GCM, HKDF-SHA256 per-file key'
  };

  await store.put(encName, enc, 'application/octet-stream');
  await store.put(manName, Buffer.from(JSON.stringify(manifest, null, 2)), 'application/json');

  const out = { object: encName, total, counts, bytes: enc.length };
  console.log(JSON.stringify(out));
  return out;
}

if (require.main === module) {
  main().catch((e) => {
    console.error('[curated-backup] failed:', e.message);
    process.exit(1);
  });
}

module.exports = { main };
