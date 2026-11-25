import subprocess
import json

node_script = """
const config = require('./src/config');
const { SodaClient } = require('./src/oracle/soda');
const { Repo } = require('./src/oracle/repo');
const { AuthService } = require('./src/auth');

(async () => {
  const soda = new SodaClient({ baseUrl: config.sodaUrl, user: config.oracleUser, password: config.oraclePassword, timeoutMs: 10000 });
  const repo = new Repo(soda);
  const auth = new AuthService({ repo, config });

  const testUsers = [
    { name: 'QA Tester A', email: 'test_phone_a@coroute.space', phone: '+919876543201', vehicleType: 'Motorcycle', vehicleNo: 'TS09QA001' },
    { name: 'QA Tester B', email: 'test_phone_b@coroute.space', phone: '+919876543202', vehicleType: 'Motorcycle', vehicleNo: 'TS09QA002' }
  ];

  for (const t of testUsers) {
    let existing = await repo.findUserByEmail(t.email);
    if (!existing) {
      console.log('Creating user: ' + t.email);
      const hash = await auth.hasher.hash('Password#123');
      const userId = t.email.includes('_a') ? 'usr_qa_test_a' : 'usr_qa_test_b';
      existing = await repo.createUser({
        userId,
        name: t.name,
        nameLower: t.name.toLowerCase(),
        email: t.email,
        passwordHash: hash,
        role: 'rider',
        provider: 'password',
        phone: t.phone,
        vehicleType: t.vehicleType,
        vehicleNo: t.vehicleNo,
        emailVerified: true,
        emailVerifiedAt: Date.now(),
        createdAt: Date.now()
      });
      console.log('Created user:', userId);
    } else {
      console.log('User already exists:', existing.userId);
      if (!existing.emailVerified) {
        await repo.updateUser(existing.key, { emailVerified: true });
        console.log('Updated emailVerified to true');
      }
    }
  }
  console.log('Test users setup complete.');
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
