// Admin PIN login (no SMS for the admin number). Run: npm test
process.env.MONGO_URI = '';
process.env.DEV_DB_FILE = '';
process.env.OTP_GATEWAY = 'ideamart';
process.env.OTP_RESEND_SECONDS = '0';
process.env.OTP_DEBUG = 'false';
process.env.ADMIN_PHONES = '0719981665';
process.env.ADMIN_PIN = '482913';
process.env.MSPACE_APP_ID = 'APP_M';
process.env.MSPACE_APP_PASSWORD = 'pw';
const assert = require('assert');

let calls = 0;
global.fetch = async () => { calls++; throw new Error('operator must not be called'); };

const { requestOtp, verifyOtp } = require('../src/services/otpService');

(async () => {
  const info = await requestOtp('0719981665');
  assert.equal(calls, 0);
  assert.equal(info.devCode, undefined);
  assert.equal(info.length, 6);
  await assert.rejects(verifyOtp('0719981665', '000000'), /Incorrect code/);
  assert.equal((await verifyOtp('0719981665', '482913')).phone, '+94719981665');
  console.log('✓ admin PIN: no operator call, PIN never returned, wrong PIN refused, right PIN works');

  // 10 counted wrong PINs lock the admin login for an hour, even with the right PIN.
  // Every 6th try only clears the code (5 tries per code), so 12 rounds give 10 counted ones.
  for (let i = 0; i < 12; i++) {
    await requestOtp('0719981665').catch(() => {});
    await verifyOtp('0719981665', '111111').catch(() => {});
  }
  await assert.rejects(requestOtp('0719981665'), /Too many wrong PINs/);
  await assert.rejects(verifyOtp('0719981665', '482913'), /Code expired|Too many wrong PINs/);
  assert.equal(calls, 0);
  console.log('✓ admin PIN: locked after 10 wrong tries');

  console.log('\nALL TESTS PASSED');
  process.exit(0);
})().catch((e) => { console.error('TEST FAILED', e); process.exit(1); });
