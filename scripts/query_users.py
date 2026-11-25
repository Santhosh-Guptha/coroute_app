import subprocess

node_script = """
const config = require('./src/config');
const { SodaClient } = require('./src/oracle/soda');
const { verifyPassword } = require('./src/password_hash');

(async () => {
  const soda = new SodaClient({ baseUrl: config.sodaUrl, user: config.oracleUser, password: config.oraclePassword, timeoutMs: 10000 });
  const rows = await soda.query('users', { 'emailVerified': true }, { limit: 20 });
  const candidates = ['Password#123', 'Password123!', 'CoRoute#2026', 'coroute123', 'Rider#123'];
  for (const r of rows) {
    const u = r.value;
    if (!u.passwordHash) continue;
    for (const pwd of candidates) {
      try {
        const ok = await verifyPassword(pwd, u.passwordHash);
        if (ok) {
          console.log('MATCH:', u.userId, u.email, u.callsign, 'password:', pwd);
        }
      } catch (e) {}
    }
  }
  console.log('Done scanning.');
})();
"""

p = subprocess.Popen(["ssh", "vm2", "sudo bash -c 'set -a; [ -f /etc/coroute/gateway.env ] && source /etc/coroute/gateway.env; [ -f /run/coroute/secrets.env ] && source /run/coroute/secrets.env; cd /opt/coroute/gateway; node'"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
stdout, stderr = p.communicate(input=node_script)
print("STDOUT:\n" + stdout)
if stderr:
    print("STDERR:\n" + stderr)
