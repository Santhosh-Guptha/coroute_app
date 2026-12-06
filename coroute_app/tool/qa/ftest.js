// v3.62 QA helper. Usage (from anywhere): node tool/qa/ftest.js test/a_test.dart test/b_test.dart
// Runs `flutter test -j 1` from coroute_app, one run at a time across agents/sessions (a lock dir in the OS temp
// folder), because this PC has little memory. A lock older than 20 minutes is treated as stale.
const fs = require('fs'), os = require('os'), path = require('path'), { spawnSync } = require('child_process');
const app = path.resolve(__dirname, '..', '..');
const lock = path.join(os.tmpdir(), 'coroute_flutter_test.lock');
const wait = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
for (;;) {
  try { fs.mkdirSync(lock); break; } catch (e) {
    try { if (Date.now() - fs.statSync(lock).mtimeMs > 20 * 60e3) fs.rmdirSync(lock); } catch (_) {}
    wait(5000);
  }
}
try {
  const r = spawnSync('flutter', ['test', '-j', '1', ...process.argv.slice(2)], { cwd: app, stdio: 'inherit', shell: true });
  process.exitCode = r.status;
} finally { try { fs.rmdirSync(lock); } catch (_) {} }
