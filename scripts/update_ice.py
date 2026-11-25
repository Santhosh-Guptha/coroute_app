import subprocess

node_script = """
const config = require('./src/config');
const { SodaClient } = require('./src/oracle/soda');
const { Repo } = require('./src/oracle/repo');

(async () => {
  const soda = new SodaClient({ baseUrl: config.sodaUrl, user: config.oracleUser, password: config.oraclePassword, timeoutMs: 10000 });
  const repo = new Repo(soda);

  const testEmails = ['test_phone_a@coroute.space', 'test_phone_b@coroute.space'];

  for (const email of testEmails) {
    let u = await repo.findUserByEmail(email);
    if (u) {
      await repo.updateUser(u.key, {
        emergencyContactName: 'ICE Contact',
        emergencyContact: '+919876543299',
        emergencyContacts: [{ name: 'ICE Contact', phone: '+919876543299' }]
      });
      console.log('Updated emergency contact for', email);
    }
  }
})();
"""

p = subprocess.Popen([
    "ssh", "vm2",
    "sudo bash -c 'set -a; [ -f /etc/coroute/gateway.env ] && source /etc/coroute/gateway.env; [ -f /run/coroute/secrets.env ] && source /run/coroute/secrets.env; cd /opt/coroute/gateway; node'"
], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

stdout, stderr = p.communicate(input=node_script)
print("STDOUT:\n" + stdout)
if stderr:
    print("STDERR:\n" + stderr)
