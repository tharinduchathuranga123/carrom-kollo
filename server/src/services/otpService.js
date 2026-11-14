const crypto = require('crypto');
const config = require('../config');
const { otps, settings, users } = require('../models');
const { sendOtpSms } = require('./smsGateway');
const ideamart = require('./ideamart');

// ideamart: the operator creates and sends the code; other gateways: we create it here
const providerOtp = () => config.otp.gateway === 'ideamart';

class OtpError extends Error {
  constructor(message, status = 400, extra = {}) { super(message); this.status = status; this.extra = extra; }
}

const hash = (phone, code) =>
  crypto.createHmac('sha256', config.jwtSecret).update(`${phone}:${code}`).digest('hex');

// Accepts 0771234567, 771234567, 94771234567, +94771234567
function normalizePhone(raw) {
  let p = String(raw || '').replace(/[\s\-()]/g, '');
  if (!p) throw new OtpError('Mobile number is required');
  if (p.startsWith('+')) p = p.slice(1);
  else if (p.startsWith('00')) p = p.slice(2);
  else if (p.startsWith('0')) p = config.otp.defaultCountryCode + p.slice(1);
  else if (p.length <= 9) p = config.otp.defaultCountryCode + p;
  if (!/^\d{10,15}$/.test(p)) throw new OtpError('Invalid mobile number');
  return '+' + p;
}

function generateCode(len) {
  let s = '';
  for (let i = 0; i < len; i++) s += crypto.randomInt(0, 10);
  return s;
}

const ALREADY_SUBSCRIBED = 'E1351';

// Wrong admin PINs/codes: 10 in a row lock admin login for an hour (this server process).
const PIN_MAX_FAILS = 10;
const pinLock = { fails: 0, until: 0 };
const pinLocked = () => Date.now() < pinLock.until;

// Returning subscriber: our own code by SMS, keeping the subscription. Null if that isn't possible.
async function sendToSubscriber(phone, user) {
  const code = generateCode(config.otp.length);
  const message = config.otp.messageTemplate.replace('{{otp}}', code);
  try {
    await ideamart.sendSms(ideamart.platformFor(phone), user.subscriberId, message);
  } catch (e) {
    console.error('[otp] subscriber sms error:', e.code || '', e.message);
    return null;
  }
  await otps.replace(phone, hash(phone, code), config.otp.ttl);
  return { phone, expiresIn: config.otp.ttl, resendIn: config.otp.resendSeconds, length: config.otp.length };
}

async function requestOtp(rawPhone, meta = {}) {
  const phone = normalizePhone(rawPhone);
  if (config.review.code && config.review.phone && normalizePhone(config.review.phone) === phone) {
    await otps.replace(phone, hash(phone, config.review.code), config.otp.ttl);
    return { phone, expiresIn: config.otp.ttl, resendIn: config.otp.resendSeconds, length: config.otp.length };
  }
  const existing = await otps.latest(phone);
  // a one-time admin code is waiting: open the code screen without calling the operator
  if (existing?.adminCode && !pinLocked()) {
    const expiresIn = Math.ceil((new Date(existing.expiresAt).getTime() - Date.now()) / 1000);
    return { phone, expiresIn, resendIn: config.otp.resendSeconds, length: config.otp.length };
  }
  // admin number with ADMIN_PIN: the admin types the PIN in the code boxes, no SMS
  if (config.adminPin && config.adminPhones.map(normalizePhone).includes(phone)) {
    if (pinLocked()) throw new OtpError('Too many wrong PINs. Try again in an hour.', 429);
    await otps.replace(phone, hash(phone, config.adminPin), config.otp.ttl, { adminCode: true });
    return { phone, expiresIn: config.otp.ttl, resendIn: config.otp.resendSeconds, length: config.otp.length };
  }
  if (existing) {
    const age = (Date.now() - new Date(existing.createdAt).getTime()) / 1000;
    if (age < config.otp.resendSeconds) {
      const wait = Math.ceil(config.otp.resendSeconds - age);
      throw new OtpError(`Please wait ${wait}s before requesting a new code`, 429, { retryAfter: wait });
    }
  }
  // admin-added test numbers get a code shown on screen instead of an operator SMS
  // never in production: anyone typing the number would see its code
  let isTest = !config.isProd && (await settings.get()).testPhones.includes(phone);
  // OTP_DEBUG: show the operator's answer in the app; if it refused, fall back to an on-screen code
  let provider;
  if (providerOtp() && !isTest) {
    let ref;
    try {
      try {
        ref = await ideamart.requestOtp(phone, meta);
      } catch (e) {
        if (e.code !== ALREADY_SUBSCRIBED) throw e;
        // The operator only accepts its masked id here, never the plain number. Without a saved
        // id this number has to be unsubscribed at the operator before it can log in again.
        const user = await users.findByPhone(phone);
        if (!user?.subscriberId) throw e;
        const sent = await sendToSubscriber(phone, user);
        if (sent) return sent;
        await ideamart.unsubscribe(ideamart.platformFor(phone), user.subscriberId);
        ref = await ideamart.requestOtp(phone, meta);
      }
    } catch (e) {
      console.error('[otp] ideamart error:', e.code || '', e.message);
      provider = { platform: ideamart.platformFor(phone), sent: false, statusCode: e.code || null, statusDetail: e.message };
      // provider detail (e.g. E1313 bad credentials) is logged above, not shown to players
      if (!config.otp.debug) throw new OtpError('Could not send the code right now. Please try again later.', 502);
      isTest = true; // debug fallback: local code shown on screen
    }
    if (ref) {
      await otps.replace(phone, '-', config.otp.ttl, { platform: ref.platform, referenceNo: ref.referenceNo });
      return {
        phone, expiresIn: config.otp.ttl, resendIn: config.otp.resendSeconds, length: config.otp.length,
        ...(config.otp.debug ? { provider: { platform: ref.platform, sent: true, statusCode: ref.statusCode, statusDetail: ref.statusDetail } } : {}),
      };
    }
  }
  const code = generateCode(config.otp.length);
  await otps.replace(phone, hash(phone, code), config.otp.ttl);
  try {
    if (!isTest) await sendOtpSms(phone, code);
  } catch (e) {
    await otps.remove(phone);
    console.error('[otp] gateway error:', e.message);
    throw new OtpError('Could not send SMS. Please try again.', 502);
  }
  return {
    phone,
    expiresIn: config.otp.ttl,
    resendIn: config.otp.resendSeconds,
    length: config.otp.length,
    // only exposed in console mode or for admin test numbers, so you can test without SMS
    ...(config.otp.gateway === 'console' || isTest ? { devCode: code } : {}),
    ...(provider ? { provider } : {}),
  };
}

async function verifyOtp(rawPhone, code) {
  const phone = normalizePhone(rawPhone);
  const o = await otps.latest(phone);
  if (!o) throw new OtpError('Code expired. Please request a new one.', 410);
  if (o.attempts >= config.otp.maxAttempts) {
    await otps.remove(phone);
    throw new OtpError('Too many attempts. Request a new code.', 429);
  }
  let ok;
  let subscriberId;
  if (o.referenceNo) {
    let r;
    try {
      r = await ideamart.verifyOtp(o.platform, o.referenceNo, code || '');
    } catch (e) {
      console.error('[otp] ideamart verify error:', e.message);
      throw new OtpError('Could not verify the code. Please try again.', 502);
    }
    ok = r.ok;
    subscriberId = r.subscriberId;
  } else {
    ok = crypto.timingSafeEqual(Buffer.from(o.codeHash), Buffer.from(hash(phone, String(code || ''))));
  }
  if (o.adminCode && pinLocked()) {
    await otps.remove(phone);
    throw new OtpError('Too many wrong PINs. Try again in an hour.', 429);
  }
  if (!ok && o.adminCode && ++pinLock.fails >= PIN_MAX_FAILS) {
    pinLock.fails = 0;
    pinLock.until = Date.now() + 60 * 60 * 1000;
    await otps.remove(phone);
    console.warn('[otp] admin login locked for an hour after repeated wrong PINs');
    throw new OtpError('Too many wrong PINs. Try again in an hour.', 429);
  }
  if (ok && o.adminCode) pinLock.fails = 0;
  if (!ok) {
    await otps.addAttempt(o);
    const left = config.otp.maxAttempts - o.attempts;
    throw new OtpError(`Incorrect code. ${left} attempt(s) left.`, 401, { attemptsLeft: left });
  }
  await otps.remove(phone);
  return { phone, subscriberId };
}

// Server-side only (scripts/admin-code.js): one-time login code for an admin number the operator
// cannot reach. Used through the normal verify step, so attempts are limited and it works once.
const ADMIN_CODE_MINUTES = 15;
async function createAdminCode(rawPhone) {
  const phone = normalizePhone(rawPhone);
  if (!config.adminPhones.map(normalizePhone).includes(phone)) throw new OtpError('Not an admin number');
  const code = generateCode(config.otp.length);
  await otps.replace(phone, hash(phone, code), ADMIN_CODE_MINUTES * 60, { adminCode: true });
  console.log(`[otp] one-time admin code created for ${phone}`);
  return { code, minutes: ADMIN_CODE_MINUTES };
}

// Admin: unsubscribe a player at the operator. Needs the masked id saved at verify.
async function unsubscribeUser(user) {
  if (!user.subscriberId) {
    throw new OtpError('No saved subscriber ID for this number. Ask the operator to unsubscribe it.', 400);
  }
  try {
    await ideamart.unsubscribe(ideamart.platformFor(user.phone), user.subscriberId);
  } catch (e) {
    console.error('[otp] unsubscribe error:', e.code || '', e.message);
    throw new OtpError(`Operator refused: ${e.code || ''} ${e.message}`.trim(), 502);
  }
  await users.update(user._id, { subscriberId: null });
}

// Logout: unsubscribe the number at the operator with its masked id, then mark logged out.
// The player is logged out even if the operator refuses; the reason is returned.
async function logoutUser(user) {
  let unsubscribed = false;
  let message = null;
  if (user.subscriberId) {
    try {
      await unsubscribeUser(user);
      unsubscribed = true;
    } catch (e) {
      message = e.message;
    }
  } else {
    message = 'No saved subscriber ID for this number, so it was not unsubscribed.';
  }
  await users.update(user._id, { loggedIn: false });
  console.log(`[account] logout ${user.phone} unsubscribed=${unsubscribed}`);
  return { ok: true, unsubscribed, message };
}

// Player deletes their own account: leave the operator subscription first, so they stop being charged.
async function deleteAccount(user) {
  if (user.subscriberId) await unsubscribeUser(user);
  await otps.remove(user.phone);
  await users.remove(user._id);
  console.log(`[account] deleted ${user.phone}`);
}

module.exports = { requestOtp, verifyOtp, unsubscribeUser, logoutUser, deleteAccount, createAdminCode, normalizePhone, OtpError };
