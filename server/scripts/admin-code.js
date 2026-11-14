// Creates a one-time admin login code, for when the operator cannot send an SMS to an admin number.
// Run on the server: cd /opt/carrom-king/server && node scripts/admin-code.js [phone]
const config = require('../src/config');
const db = require('../src/models');
const { createAdminCode, normalizePhone } = require('../src/services/otpService');

(async () => {
  await db.connect();
  const phone = process.argv[2] || config.adminPhones[0];
  if (!phone) throw new Error('ADMIN_PHONES is empty');
  const { code, minutes } = await createAdminCode(phone);
  console.log(`Admin code for ${normalizePhone(phone)}: ${code}  (one use, expires in ${minutes} minutes)`);
  process.exit(0);
})().catch((e) => { console.error('Failed:', e.message); process.exit(1); });
