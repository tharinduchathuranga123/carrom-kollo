// Admin-only API (numbers listed in ADMIN_PHONES): app settings + registered players.
const router = require('express').Router();
const { users, settings } = require('../models');
const { requireAdmin, publicUser, isAdminPhone } = require('../middleware/auth');
const { normalizePhone, unsubscribeUser } = require('../services/otpService');
const ideamart = require('../services/ideamart');
const config = require('../config');

// what to do about common operator error codes
const HINTS = {
  E1303: "This server's public IP is not whitelisted. Add it under allowed host addresses in the portal.",
  E1313: 'App ID / password wrong, or the app is not active in the portal.',
};

router.use(requireAdmin);

router.get('/settings', async (_req, res) => res.json({ settings: await settings.get() }));

router.patch('/settings', async (req, res) => {
  const patch = {};
  if (typeof req.body.otpEnabled === 'boolean') patch.otpEnabled = req.body.otpEnabled;
  if (typeof req.body.loginMessage === 'string') patch.loginMessage = req.body.loginMessage.trim().slice(0, 200);
  console.log(`[admin] ${req.user.phone} updated settings`, patch);
  res.json({ settings: await settings.update(patch) });
});

router.get('/users', async (_req, res) => {
  const list = await users.all();
  res.json({
    users: list.map((u) => ({
      ...publicUser(u),
      createdAt: u.createdAt,
      loggedIn: !!u.loggedIn,
      lastLoginAt: u.lastLoginAt || null,
      subscribed: !!u.subscriberId,
    })),
  });
});

// add a number by hand; it shows in the list and can log in with it
router.post('/users', async (req, res, next) => {
  try {
    const phone = normalizePhone(req.body.phone);
    const { user, isNew } = await users.findOrCreateByPhone(phone);
    res.status(isNew ? 201 : 200).json({ user: { ...publicUser(user), createdAt: user.createdAt }, isNew });
  } catch (e) { next(e); }
});

router.post('/users/:id/unsubscribe', async (req, res, next) => {
  try {
    const user = await users.findById(req.params.id);
    if (!user) return res.status(404).json({ error: 'Player not found' });
    await unsubscribeUser(user);
    console.log(`[admin] ${req.user.phone} unsubscribed ${user.phone}`);
    res.json({ ok: true });
  } catch (e) { next(e); }
});

// Test numbers: the login code is shown on screen, no SMS is sent.
// Admin numbers are not allowed - anyone typing the number would see the code.
router.post('/test-phones', async (req, res, next) => {
  try {
    if (config.isProd) return res.status(400).json({ error: 'Test numbers are turned off on the live server. Every number gets a real SMS.' });
    const phone = normalizePhone(req.body.phone);
    if (isAdminPhone(phone)) return res.status(400).json({ error: 'Admin numbers cannot be test numbers' });
    const { testPhones } = await settings.get();
    const list = testPhones.includes(phone) ? testPhones : [...testPhones, phone];
    res.json({ settings: await settings.update({ testPhones: list }) });
  } catch (e) { next(e); }
});

router.delete('/test-phones/:phone', async (req, res, next) => {
  try {
    const phone = normalizePhone(req.params.phone);
    const { testPhones } = await settings.get();
    res.json({ settings: await settings.update({ testPhones: testPhones.filter((p) => p !== phone) }) });
  } catch (e) { next(e); }
});

// Send a real Ideamart / mSpace OTP to a number and report exactly what the operator answered.
router.post('/ideamart-test', async (req, res, next) => {
  try {
    const phone = normalizePhone(req.body.phone);
    const platform = ideamart.platformFor(phone);
    const appId = config.ideamart[platform].appId || '(not set)';
    try {
      await ideamart.requestOtp(phone, { device: 'admin-test', os: 'server' });
      res.json({ ok: true, platform, appId, statusCode: 'S1000', message: `OTP SMS sent to ${phone}. Check the phone.` });
    } catch (e) {
      res.json({ ok: false, platform, appId, statusCode: e.code || null, message: e.message, hint: HINTS[e.code] || null });
    }
  } catch (e) { next(e); }
});

module.exports = router;
