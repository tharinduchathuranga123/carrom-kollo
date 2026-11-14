const jwt = require('jsonwebtoken');
const config = require('../config');
const { users } = require('../models');
const { normalizePhone } = require('../services/otpService');

let adminSet = null;
function isAdminPhone(phone) {
  adminSet ??= new Set(config.adminPhones.map((p) => {
    try { return normalizePhone(p); } catch { console.warn('[auth] bad ADMIN_PHONES entry:', p); return null; }
  }));
  return adminSet.has(phone);
}

const sign = (user) =>
  jwt.sign({ sub: String(user._id), phone: user.phone }, config.jwtSecret, { expiresIn: config.jwtExpiresIn });

async function verifyToken(token) {
  const payload = jwt.verify(token, config.jwtSecret);
  const user = await users.findById(payload.sub);
  if (!user) throw new Error('User not found');
  return user;
}

async function requireAuth(req, res, next) {
  try {
    const h = req.headers.authorization || '';
    const token = h.startsWith('Bearer ') ? h.slice(7) : null;
    if (!token) return res.status(401).json({ error: 'Not logged in' });
    req.user = await verifyToken(token);
    next();
  } catch {
    res.status(401).json({ error: 'Session expired. Please log in again.' });
  }
}

function requireAdmin(req, res, next) {
  requireAuth(req, res, () => {
    if (!isAdminPhone(req.user.phone)) return res.status(403).json({ error: 'Admin only' });
    next();
  });
}

const publicUser = (u) => ({
  id: String(u._id), phone: u.phone, name: u.name, avatar: u.avatar, coins: u.coins,
  wins: u.wins, losses: u.losses, gamesPlayed: u.gamesPlayed, rating: u.rating,
  isAdmin: isAdminPhone(u.phone),
});

module.exports = { sign, verifyToken, requireAuth, requireAdmin, publicUser, isAdminPhone };
