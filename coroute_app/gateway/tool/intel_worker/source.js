'use strict';
/**
 * Where the worker reads raw export files from (docs/intel_worker_runbook_v364.md):
 *   dir  INTEL_RAW_DIR: a folder laid out like the bucket (raw/<type>/dt=YYYY-MM-DD/hh=HH/*.ndjson.gz),
 *        e.g. filled by `oci os object bulk-download --prefix raw/ ...`
 *   par  INTEL_RAW_READ_PAR_URL: a READ + LIST pre-authenticated request on the raw bucket (never the gateways'
 *        write-only one). The URL is a secret: it is never logged.
 */
const fs = require('fs');
const path = require('path');

const MAX_FILE = 64 * 1024 * 1024;

function dirSource(root) {
  const base = path.resolve(root);
  const inside = (p) => p === base || p.startsWith(base + path.sep);
  return {
    kind: 'dir',
    async list(prefix) {
      const dir = path.join(base, prefix);
      if (!inside(dir)) return [];
      const out = [];
      const walk = async (d) => {
        let ents = [];
        try { ents = await fs.promises.readdir(d, { withFileTypes: true }); } catch { return; }
        for (const e of ents) {
          const p = path.join(d, e.name);
          if (e.isDirectory()) await walk(p);
          else if (e.isFile() && e.name.endsWith('.ndjson.gz')) out.push(path.relative(base, p).split(path.sep).join('/'));
        }
      };
      await walk(dir);
      return out.sort();
    },
    async read(name) {
      const p = path.join(base, name);
      if (!inside(p)) throw new Error('bad object name');
      const st = await fs.promises.stat(p);
      if (st.size > MAX_FILE) throw new Error('raw file too large');
      return fs.promises.readFile(p);
    },
  };
}

function parSource(url, { fetchImpl = globalThis.fetch, timeoutMs = 60000 } = {}) {
  if (!/^https:\/\//i.test(url) && !/^http:\/\/127\.0\.0\.1/.test(url)) throw new Error('INTEL_RAW_READ_PAR_URL must be https://');
  const base = url.replace(/\/?$/, '/');
  const scrub = (m) => String(m).replace(/https?:\/\/\S+/g, '<url>');
  return {
    kind: 'par',
    async list(prefix) {
      const out = [];
      let start = '';
      for (let page = 0; page < 1000; page++) {
        const q = new URLSearchParams({ prefix, limit: '1000', ...(start ? { start } : {}) });
        const res = await fetchImpl(`${base}?${q}`, { signal: AbortSignal.timeout(timeoutMs) });
        if (!res.ok) throw new Error(scrub(`list ${res.status}`));
        const j = await res.json();
        for (const o of j.objects || []) if (typeof o.name === 'string' && o.name.endsWith('.ndjson.gz')) out.push(o.name);
        if (!j.nextStartWith) break;
        start = j.nextStartWith;
      }
      return out.sort();
    },
    async read(name) {
      const res = await fetchImpl(base + name.split('/').map(encodeURIComponent).join('/'), { signal: AbortSignal.timeout(timeoutMs) });
      if (!res.ok) throw new Error(scrub(`read ${res.status}`));
      const buf = Buffer.from(await res.arrayBuffer());
      if (buf.length > MAX_FILE) throw new Error('raw file too large');
      return buf;
    },
  };
}

function sourceFromEnv(env = process.env, opts = {}) {
  if (env.INTEL_RAW_READ_PAR_URL) return parSource(env.INTEL_RAW_READ_PAR_URL, opts);
  if (env.INTEL_RAW_DIR) return dirSource(env.INTEL_RAW_DIR);
  throw new Error('Set INTEL_RAW_DIR or INTEL_RAW_READ_PAR_URL.');
}

module.exports = { dirSource, parSource, sourceFromEnv };
