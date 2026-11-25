import subprocess

node_script = """
const config = require('./src/config');
const { SodaClient } = require('./src/oracle/soda');
const { Repo } = require('./src/oracle/repo');
const { AuthService } = require('./src/auth');

(async () => {
  const soda = new SodaClient({ baseUrl: config.sodaUrl, user: config.oracleUser, password: config.oraclePassword, timeoutMs: 10000 });
  const repo = new Repo(soda);
  const auth = new AuthService({ repo, config });

  const hash = await auth.hasher.hash('Password#123');
  for (let i = 1; i <= 14; i++) {
    const pad = String(i).padStart(2, '0');
    const userId = `usr_qa_tester_${pad}`;
    const email = `qa_tester_${pad}@coroute.space`;
    const name = `QA Tester ${pad}`;
    const username = `qa_rider_${pad}`;
    const phone = `+9198765433${pad}`;
    const vehicleNo = `TS09QA1${pad}`;

    let existing = await repo.findUserByEmail(email);
    if (!existing) {
      await repo.createUser({
        userId,
        name,
        nameLower: name.toLowerCase(),
        username,
        usernameLower: username.toLowerCase(),
        callsign: username,
        email,
        passwordHash: hash,
        role: 'rider',
        provider: 'password',
        phone,
        vehicleType: 'Motorcycle',
        vehicleNo,
        emergencyContactName: 'QA Emergency Contact',
        emergencyContactPhone: '+919876543399',
        emailVerified: true,
        emailVerifiedAt: Date.now(),
        createdAt: Date.now(),
        qaTester: true,
        qaBatch: 'groups_14_testers'
      });
      console.log(`CREATED: ${userId} (${email})`);
    } else {
      await repo.updateUser(existing.key, {
        emailVerified: true,
        emailVerifiedAt: existing.emailVerifiedAt || Date.now(),
        passwordHash: hash,
        emergencyContactName: existing.emergencyContactName || 'QA Emergency Contact',
        emergencyContactPhone: existing.emergencyContactPhone || '+919876543399'
      });
      console.log(`VERIFIED_EXISTING: ${existing.userId} (${email})`);
    }
  }
  console.log('ALL_14_TESTERS_READY');
})();
"""

p = subprocess.Popen([
    "ssh", "vm2",
    "sudo bash -c 'set -a; [ -f /etc/coroute/gateway.env ] && source /etc/coroute/gateway.env; [ -f /run/coroute/secrets.env ] && source /run/coroute/secrets.env; cd /opt/coroute/gateway; node'"
], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

stdout, stderr = p.communicate(input=node_script)
print(stdout)
if stderr:
    print("STDERR:\n" + stderr)
