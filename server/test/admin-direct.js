// ADMIN_NO_CODE=true: the admin number alone logs in; everyone else still needs a code. Run: npm test
process.env.PORT = '4556';
process.env.MONGO_URI = '';
process.env.DEV_DB_FILE = '';
process.env.OTP_GATEWAY = 'console';
process.env.OTP_RESEND_SECONDS = '0';
process.env.ADMIN_PHONES = '0719981665';
process.env.ADMIN_NO_CODE = 'true';
const assert = require('assert');
const { start, server, io } = require('../src/index');
const base = `http://localhost:${process.env.PORT}`;

const post = async (path, body, token) => {
  const r = await fetch(base + path, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
    body: JSON.stringify(body),
  });
  return { status: r.status, body: await r.json() };
};

(async () => {
  await start();
  const a = await post('/api/auth/request-otp', { phone: '0719981665' });
  assert.equal(a.status, 200);
  assert.equal(a.body.otpRequired, false);
  assert.equal(a.body.user.isAdmin, true);
  const list = await fetch(base + '/api/admin/users', { headers: { Authorization: 'Bearer ' + a.body.token } });
  assert.equal(list.status, 200);
  console.log('✓ admin number alone opens the admin panel');

  const p = await post('/api/auth/request-otp', { phone: '0771234567' });
  assert.equal(p.body.otpRequired, true);
  assert.equal(p.body.token, undefined);
  console.log('✓ other numbers still need a code');

  io.close(); server.close();
  console.log('\nALL TESTS PASSED');
  process.exit(0);
})().catch((e) => { console.error('TEST FAILED', e); process.exit(1); });
