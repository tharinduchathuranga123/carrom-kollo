const router = require('express').Router();
const { users } = require('../models');
const { requireAuth, publicUser } = require('../middleware/auth');
const { deleteAccount, logoutUser } = require('../services/otpService');

router.get('/me', requireAuth, (req, res) => res.json({ user: publicUser(req.user) }));

router.patch('/me', requireAuth, async (req, res) => {
  const patch = {};
  if (typeof req.body.name === 'string') patch.name = req.body.name.trim().slice(0, 20);
  if (Number.isInteger(req.body.avatar)) patch.avatar = Math.max(0, Math.min(11, req.body.avatar));
  const u = await users.update(req.user._id, patch);
  res.json({ user: publicUser(u) });
});

router.post('/me/logout', requireAuth, async (req, res, next) => {
  try {
    res.json(await logoutUser(req.user));
  } catch (e) { next(e); }
});

router.delete('/me', requireAuth, async (req, res, next) => {
  try {
    await deleteAccount(req.user);
    res.json({ ok: true });
  } catch (e) { next(e); }
});

// Single-player result (vs computer) - small reward
router.post('/me/single-result', requireAuth, async (req, res) => {
  const won = !!req.body.won;
  const u = await users.inc(req.user._id, won ? { coins: 50, gamesPlayed: 1 } : { gamesPlayed: 1 });
  res.json({ user: publicUser(u) });
});

router.get('/leaderboard', async (_req, res) => {
  // every player, best rating first; the list position is the rank
  const top = await users.top(1000);
  res.json({ players: top.map((u) => ({ id: String(u._id), name: u.name || 'Player', avatar: u.avatar, rating: u.rating, wins: u.wins })) });
});

module.exports = router;
