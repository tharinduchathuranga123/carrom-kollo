// End-to-end smoke test: OTP login for 2 users + online match flow. Run: npm test
process.env.PORT = process.env.PORT || '4555';
process.env.MONGO_URI = '';
process.env.OTP_GATEWAY = 'console';
process.env.OTP_RESEND_SECONDS = '0';
process.env.DEV_DB_FILE = ''; // don't touch the dev database file
process.env.ADMIN_PHONES = '0719981665';
const assert = require('assert');
const { io: ioc } = require('socket.io-client');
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
const req = async (method, path, token, body) => {
  const r = await fetch(base + path, {
    method,
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: r.status, body: await r.json() };
};
const once = (s, ev) => new Promise((res) => s.once(ev, res));
const emitAck = (s, ev, data) => new Promise((res) => s.emit(ev, data, res));

async function login(phone) {
  const a = await post('/api/auth/request-otp', { phone });
  assert.equal(a.status, 200, JSON.stringify(a.body));
  const bad = await post('/api/auth/verify-otp', { phone, code: '000000' === a.body.devCode ? '111111' : '000000' });
  assert.equal(bad.status, 401);
  const ok = await post('/api/auth/verify-otp', { phone, code: a.body.devCode });
  assert.equal(ok.status, 200, JSON.stringify(ok.body));
  return ok.body;
}

(async () => {
  await start();
  const bad = await post('/api/auth/request-otp', { phone: '12' });
  assert.equal(bad.status, 400);

  const A = await login('0771234567');
  const B = await login('+94 71 765 4321');
  assert.equal(A.user.phone, '+94771234567');
  console.log('✓ OTP login works for both users');

  const sa = ioc(base, { auth: { token: A.token } });
  const sb = ioc(base, { auth: { token: B.token } });
  await Promise.all([once(sa, 'connect'), once(sb, 'connect')]);

  const created = await emitAck(sa, 'room:create', {});
  assert.ok(created.code);
  const startA = once(sa, 'game:start');
  const joined = await emitAck(sb, 'room:join', { code: created.code });
  assert.ok(joined.roomId);
  const g = await startA;
  assert.equal(g.players.length, 2);
  console.log('✓ private room created & joined, game started');

  const notTurn = await emitAck(sb, 'shot', { strikerX: 0.5, angle: 1, power: 0.5 });
  assert.equal(notTurn.error, 'Not your turn');
  const gotShot = once(sb, 'shot');
  await emitAck(sa, 'shot', { strikerX: 0.5, angle: 1.2, power: 0.8 });
  const shot = await gotShot;
  assert.equal(shot.angle, 1.2);
  console.log('✓ shot relayed to opponent, turn enforced');

  const sync = once(sb, 'turn:sync');
  sa.emit('turn:end', { state: { pieces: [] }, scores: [20, 0], nextTurn: 1 });
  const s = await sync;
  assert.equal(s.turn, 1);
  const over = once(sa, 'game:over');
  sb.emit('turn:end', { state: { pieces: [] }, scores: [20, 160], nextTurn: 0, winner: 1 });
  const o = await over;
  assert.equal(o.winner, 1);
  console.log('✓ turn sync + game over');

  const me = await fetch(base + '/api/users/me', { headers: { Authorization: 'Bearer ' + B.token } }).then((r) => r.json());
  assert.equal(me.user.wins, 1);
  assert.equal(me.user.coins, 500 - 100 + 200);
  console.log('✓ stats & coins updated:', me.user);

  // ---- admin: settings + users list ----
  assert.equal(A.user.isAdmin, false);
  assert.equal((await req('GET', '/api/admin/users', A.token)).status, 403);
  const admin = await login('0719981665');
  assert.equal(admin.user.isAdmin, true);
  const list = await req('GET', '/api/admin/users', admin.token);
  assert.ok(list.body.users.some((u) => u.phone === '+94771234567'));
  const added = await req('POST', '/api/admin/users', admin.token, { phone: '0761112233' });
  assert.equal(added.status, 201);
  console.log('✓ admin sees users list and can add a number; non-admin blocked');

  // ---- OTP switched off: number alone logs in, admin still needs OTP ----
  const off = await req('PATCH', '/api/admin/settings', admin.token, { otpEnabled: false });
  assert.equal(off.body.settings.otpEnabled, false);
  const direct = await post('/api/auth/request-otp', { phone: '0751234567' });
  assert.equal(direct.body.otpRequired, false);
  assert.ok(direct.body.token);
  const adminAgain = await post('/api/auth/request-otp', { phone: '0719981665' });
  assert.equal(adminAgain.body.otpRequired, true);
  const list2 = await req('GET', '/api/admin/users', admin.token);
  assert.ok(list2.body.users.some((u) => u.phone === '+94751234567'));
  await req('PATCH', '/api/admin/settings', admin.token, { otpEnabled: true });
  assert.equal((await post('/api/auth/request-otp', { phone: '0751234567' })).body.otpRequired, true);
  console.log('✓ OTP on/off switch works (admin always uses OTP)');

  // ---- delete account ----
  const gone = await login('0781234567');
  assert.equal((await req('GET', '/api/users/me', gone.token)).status, 200);
  assert.equal((await req('DELETE', '/api/users/me')).status, 401);
  assert.equal((await req('DELETE', '/api/users/me', gone.token)).status, 200);
  assert.equal((await req('GET', '/api/users/me', gone.token)).status, 401);
  const relist = await req('GET', '/api/admin/users', admin.token);
  assert.ok(!relist.body.users.some((u) => u.phone === '+94781234567'));
  console.log('✓ delete account: needs login, removes the player');

  // ---- logout (unsubscribe) + full ranking ----
  const L = await login('0791234567');
  const seen = async () => (await req('GET', '/api/admin/users', admin.token)).body.users.find((u) => u.phone === '+94791234567');
  assert.equal((await seen()).loggedIn, true);
  const lb = await req('GET', '/api/users/leaderboard');
  assert.ok(lb.body.players.some((p) => p.id === L.user.id));
  assert.equal(lb.body.players.length, (await req('GET', '/api/admin/users', admin.token)).body.users.length);
  assert.equal((await post('/api/users/me/logout', {})).status, 401);
  const out = await post('/api/users/me/logout', {}, L.token);
  assert.equal(out.status, 200);
  assert.equal(out.body.unsubscribed, false);
  assert.equal((await seen()).loggedIn, false);
  console.log('✓ logout marks the player logged out; ranking lists every player');

  // ---- login message ----
  const message = async () => (await req('GET', '/api/auth/login-message')).body.message;
  assert.equal(await message(), '');
  assert.equal((await req('PATCH', '/api/admin/settings', A.token, { loginMessage: 'x' })).status, 403);
  assert.equal(await message(), '');
  await req('PATCH', '/api/admin/settings', admin.token, { loginMessage: '  Hello players  ' });
  assert.equal(await message(), 'Hello players');
  await req('PATCH', '/api/admin/settings', admin.token, { loginMessage: 'y'.repeat(300) });
  assert.equal((await message()).length, 200);
  await req('PATCH', '/api/admin/settings', admin.token, { loginMessage: '' });
  assert.equal(await message(), '');
  console.log('✓ login message: admin sets it, everyone can read it, non-admin blocked');

  // ---- test numbers ----
  const t1 = await req('POST', '/api/admin/test-phones', admin.token, { phone: '0701234567' });
  assert.deepEqual(t1.body.settings.testPhones, ['+94701234567']);
  assert.equal((await req('POST', '/api/admin/test-phones', admin.token, { phone: '0719981665' })).status, 400);
  const t2 = await req('DELETE', '/api/admin/test-phones/0701234567', admin.token);
  assert.deepEqual(t2.body.settings.testPhones, []);
  console.log('✓ test numbers can be added/removed; admin number refused');

  // ---- admin unsubscribe button ----
  assert.equal((await post(`/api/admin/users/${A.user.id}/unsubscribe`, {}, B.token)).status, 403);
  assert.equal((await post(`/api/admin/users/${A.user.id}/unsubscribe`, {}, admin.token)).status, 400);
  assert.equal((await post('/api/admin/users/nope/unsubscribe', {}, admin.token)).status, 404);
  console.log('✓ unsubscribe route: admin only, clear errors');

  sa.close(); sb.close(); io.close(); server.close();
  console.log('\nALL TESTS PASSED');
  process.exit(0);
})().catch((e) => { console.error('TEST FAILED', e); process.exit(1); });
