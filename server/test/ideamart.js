// Ideamart OTP flows against a fake operator API. Run: npm test
process.env.MONGO_URI = '';
process.env.DEV_DB_FILE = '';
process.env.OTP_GATEWAY = 'ideamart';
process.env.OTP_RESEND_SECONDS = '0';
process.env.OTP_DEBUG = 'false';
process.env.ADMIN_PHONES = '0719981665';
process.env.REVIEW_PHONE = '0700000001';
process.env.REVIEW_CODE = '654321';
process.env.MSPACE_APP_ID = 'APP_M';
process.env.MSPACE_APP_PASSWORD = 'pw';
process.env.DIALOG_APP_ID = 'APP_D';
process.env.DIALOG_APP_PASSWORD = 'pw';
const assert = require('assert');

const subscribed = new Set();
let calls = [];
let smsBody = null;
let smsWorks = true;
const json = (o) => ({ status: 200, text: async () => JSON.stringify(o) });
global.fetch = async (url, opts) => {
  const b = JSON.parse(opts.body);
  const path = new URL(url).pathname;
  calls.push(path);
  if (path.endsWith('/otp/request')) {
    if (subscribed.has(b.subscriberId)) return json({ statusCode: 'E1351', statusDetail: 'user already registered' });
    return json({ statusCode: 'S1000', statusDetail: 'ok', referenceNo: 'REF' });
  }
  if (path.endsWith('/otp/verify')) {
    if (b.otp !== '123456') return json({ statusCode: 'E1850', statusDetail: 'Invalid OTP' });
    return json({ statusCode: 'S1000', subscriberId: 'tel:MASKED' });
  }
  if (path === '/sms/send') {
    smsBody = b;
    const statusCode = smsWorks ? 'S1000' : 'E1951';
    return json({ statusCode, destinationResponses: [{ statusCode, statusDetail: 'x' }] });
  }
  if (path.endsWith('/send')) {
    // like the real operator: only the masked id is accepted
    if (b.subscriberId !== 'tel:MASKED') return json({ statusCode: 'E1951', statusDetail: 'invalid address' });
    subscribed.clear();
    return json({ statusCode: 'S1000' });
  }
  throw new Error('unexpected ' + url);
};

const { requestOtp, verifyOtp, unsubscribeUser, logoutUser, deleteAccount, createAdminCode } = require('../src/services/otpService');
const { users } = require('../src/models');
const reset = () => { calls = []; smsBody = null; smsWorks = true; };

(async () => {
  // new number: operator OTP, and the masked id comes back on verify
  reset();
  await requestOtp('0711111111');
  await assert.rejects(verifyOtp('0711111111', '000000'), /Incorrect code/);
  const v = await verifyOtp('0711111111', '123456');
  assert.equal(v.subscriberId, 'tel:MASKED');
  console.log('✓ new number: operator OTP, masked id returned');

  // returning subscriber with a saved id: our code by SMS, not unsubscribed
  reset();
  subscribed.add('tel:94711111111');
  const { user } = await users.findOrCreateByPhone('+94711111111');
  await users.update(user._id, { subscriberId: 'tel:MASKED' });
  await requestOtp('0711111111');
  assert.deepEqual(smsBody.destinationAddresses, ['tel:MASKED']);
  assert.ok(!calls.includes('/subscription/send'));
  assert.ok(subscribed.has('tel:94711111111'));
  const code = smsBody.message.match(/\d{6}/)[0];
  await assert.rejects(verifyOtp('0711111111', code === '000000' ? '111111' : '000000'), /Incorrect code/);
  assert.equal((await verifyOtp('0711111111', code)).phone, '+94711111111');
  console.log('✓ returning subscriber: code by SMS, subscription kept, wrong code refused');

  // saved id no longer works: falls back to unsubscribe + operator OTP
  reset();
  smsWorks = false;
  await requestOtp('0711111111');
  assert.ok(calls.includes('/subscription/send'));
  assert.equal(calls.filter((c) => c === '/otp/request').length, 2);
  await verifyOtp('0711111111', '123456');
  console.log('✓ masked SMS refused: unsubscribe, then operator OTP');

  // subscribed but no saved id: refused, and no way to log in without a code
  reset();
  subscribed.add('tel:94771111111');
  await assert.rejects(requestOtp('0771111111'), /Could not send/);
  assert.ok(!calls.includes('/subscription/send'));
  await assert.rejects(verifyOtp('0771111111', '123456'), /Code expired/);
  subscribed.clear();
  console.log('✓ no saved id: refused, no login without a code');

  // admin unsubscribe: uses the masked id, then clears it
  reset();
  subscribed.add('tel:94711111111');
  await unsubscribeUser(await users.findByPhone('+94711111111'));
  assert.ok(calls.includes('/subscription/send'));
  assert.equal(subscribed.size, 0);
  const after = await users.findByPhone('+94711111111');
  assert.equal(after.subscriberId, null);
  await assert.rejects(unsubscribeUser(after), /No saved subscriber ID/);
  console.log('✓ admin unsubscribe: masked id used and cleared; no id refused');

  // one-time admin code: no operator call, single use, limited tries, admin numbers only
  reset();
  subscribed.add('tel:94719981665');
  await assert.rejects(createAdminCode('0771234567'), /Not an admin number/);
  let admin = await createAdminCode('0719981665');
  const info = await requestOtp('0719981665');
  assert.equal(info.devCode, undefined);
  assert.equal(info.length, 6);
  assert.equal(calls.length, 0);
  const wrong = admin.code === '000000' ? '111111' : '000000';
  await assert.rejects(verifyOtp('0719981665', wrong), /Incorrect code/);
  assert.equal((await verifyOtp('0719981665', admin.code)).phone, '+94719981665');
  await assert.rejects(verifyOtp('0719981665', admin.code), /Code expired/);
  await assert.rejects(requestOtp('0719981665'), /Could not send/);
  admin = await createAdminCode('0719981665');
  const bad = admin.code === '000000' ? '111111' : '000000';
  for (let i = 0; i < 5; i++) await assert.rejects(verifyOtp('0719981665', bad), /Incorrect code/);
  await assert.rejects(verifyOtp('0719981665', admin.code), /Too many attempts/);
  await assert.rejects(verifyOtp('0719981665', admin.code), /Code expired/);
  subscribed.clear();
  console.log('✓ admin code: no operator call, one use, 5 tries, admin numbers only');

  // logout: unsubscribes with the masked id; if the operator refuses, still logged out
  reset();
  const lo = (await users.findOrCreateByPhone('+94713333333')).user;
  await users.update(lo._id, { subscriberId: 'tel:WRONG', loggedIn: true });
  let r = await logoutUser(await users.findByPhone('+94713333333'));
  assert.equal(r.unsubscribed, false);
  assert.match(r.message, /Operator refused/);
  assert.equal((await users.findByPhone('+94713333333')).loggedIn, false);
  await users.update(lo._id, { subscriberId: 'tel:MASKED', loggedIn: true });
  r = await logoutUser(await users.findByPhone('+94713333333'));
  assert.equal(r.unsubscribed, true);
  assert.ok(calls.includes('/subscription/send'));
  assert.equal((await users.findByPhone('+94713333333')).subscriberId, null);
  console.log('✓ logout: unsubscribes with the masked id; logged out even if the operator refuses');

  // Play reviewer number: no operator call, code never returned, wrong code refused
  reset();
  const review = await requestOtp('0700000001');
  assert.equal(calls.length, 0);
  assert.equal(review.devCode, undefined);
  await assert.rejects(verifyOtp('0700000001', '111111'), /Incorrect code/);
  assert.equal((await verifyOtp('0700000001', '654321')).phone, '+94700000001');
  console.log('✓ reviewer login: fixed code, no operator call, code never returned');

  // delete account: operator unsubscribe first; if it refuses, the account stays
  reset();
  const del = (await users.findOrCreateByPhone('+94712222222')).user;
  await users.update(del._id, { subscriberId: 'tel:WRONG' });
  await assert.rejects(deleteAccount(await users.findByPhone('+94712222222')), /Operator refused/);
  assert.ok(await users.findByPhone('+94712222222'));
  await users.update(del._id, { subscriberId: 'tel:MASKED' });
  await deleteAccount(await users.findByPhone('+94712222222'));
  assert.ok(calls.includes('/subscription/send'));
  assert.equal(await users.findByPhone('+94712222222'), null);
  console.log('✓ delete account: unsubscribes first, kept if the operator refuses');

  // other operator errors still fail, with no login possible
  reset();
  global.fetch = async () => json({ statusCode: 'E1343', statusDetail: 'not whitelisted' });
  await assert.rejects(requestOtp('0772222222'), /Could not send/);
  console.log('✓ other operator errors still refused');

  console.log('\nALL TESTS PASSED');
  process.exit(0);
})().catch((e) => { console.error('TEST FAILED', e); process.exit(1); });
