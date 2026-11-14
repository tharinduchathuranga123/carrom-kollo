const router = require('express').Router();
const rateLimit = require('express-rate-limit');
const { requestOtp, verifyOtp, normalizePhone } = require('../services/otpService');
const { users, settings } = require('../models');
const { sign, publicUser, isAdminPhone } = require('../middleware/auth');
const config = require('../config');

// Many mobile users share one carrier IP, so limit mainly per phone number (15-minute window).
const window = { windowMs: 15 * 60 * 1000, standardHeaders: true, legacyHeaders: false };
const tooMany = { error: 'Too many attempts. Please try again in a few minutes.' };
const perIp = rateLimit({ ...window, limit: Number(process.env.OTP_LIMIT_PER_IP) || 100, message: tooMany });
const perPhone = rateLimit({
  ...window,
  limit: Number(process.env.OTP_LIMIT_PER_PHONE) || 10,
  message: tooMany,
  keyGenerator: (req) => 'phone:' + String(req.body?.phone || '').replace(/\D/g, '').slice(-9),
});
const otpLimiter = [perIp, perPhone];

// Admin's message shown to everyone on the login screens (empty = hidden)
router.get('/login-message', async (_req, res, next) => {
  try {
    res.json({ message: (await settings.get()).loginMessage || '' });
  } catch (e) { next(e); }
});

// Step 1: user enters mobile number -> OTP is sent.
// If the admin switched OTP off, the number alone logs in. Admin numbers need OTP/PIN unless
// ADMIN_NO_CODE=true, in which case the admin number alone opens the admin panel.
router.post('/request-otp', otpLimiter, async (req, res, next) => {
  try {
    const phone = normalizePhone(req.body.phone);
    const { otpEnabled } = await settings.get();
    const admin = isAdminPhone(phone);
    if (admin ? config.adminNoCode : !otpEnabled) {
      if (admin) console.warn(`[auth] admin ${phone} logged in without a code (ADMIN_NO_CODE)`);
      const { user, isNew } = await users.findOrCreateByPhone(phone);
      await users.update(user._id, { loggedIn: true, lastLoginAt: new Date() });
      return res.json({ otpRequired: false, phone, token: sign(user), isNew, user: publicUser(user) });
    }
    const meta = { device: req.body.device, os: req.body.os };
    res.json({ otpRequired: true, ...(await requestOtp(phone, meta)) });
  } catch (e) { next(e); }
});

// Step 2: user enters OTP -> JWT + profile
router.post('/verify-otp', otpLimiter, async (req, res, next) => {
  try {
    const { phone, subscriberId } = await verifyOtp(req.body.phone, req.body.code);
    const { user, isNew } = await users.findOrCreateByPhone(phone);
    await users.update(user._id, { loggedIn: true, lastLoginAt: new Date(), ...(subscriberId ? { subscriberId } : {}) });
    res.json({ token: sign(user), isNew, user: publicUser(user) });
  } catch (e) { next(e); }
});

module.exports = router;
