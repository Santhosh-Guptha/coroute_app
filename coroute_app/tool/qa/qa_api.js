// v3.62 QA helper: drive the LOCAL in-memory QA gateway (gateway/scripts/local_qa_v362.js on 127.0.0.1:3000) as the
// seed's local test riders, e.g. to make a second rider ask for a seat while you watch the host's screen.
// Usage, from coroute_app/gateway:  node ../tool/qa/qa_api.js ../tool/qa/qa_example_ask_seat.js
// Test passwords are read from the seed script's README at run time and never printed. Never point this at a real server.
const fs = require('fs'), path = require('path');
const seed = fs.readFileSync(path.join(__dirname, '..', '..', 'gateway', 'scripts', 'local_qa_v362.js'), 'utf8');
const pw = (e) => { const i = seed.indexOf(e) + e.length; return seed.slice(i).trim().split(/[ ]+/)[0]; };
const B = process.env.QA_API || 'http://127.0.0.1:3000/api';
if (!/^http:\/\/(127\.0\.0\.1|localhost)[:/]/.test(B)) { console.error('local QA gateway only'); process.exit(2); }
async function call(m, p, b, t) {
  const r = await fetch(B + p, { method: m, headers: { 'content-type': 'application/json', ...(t ? { authorization: 'Bearer ' + t } : {}) }, body: b ? JSON.stringify(b) : undefined });
  let j; try { j = await r.json(); } catch { j = null; }
  return { s: r.status, j };
}
async function login(e) { const r = await call('POST', '/auth/login', { identifier: e, email: e, password: pw(e) }); return r.j && (r.j.token || r.j.accessToken); }
module.exports = { call, login };
if (require.main === module) (async () => { await require(path.resolve(process.argv[2]))({ call, login }); })().catch((e) => { console.error('ERR', e.message); process.exit(1); });
