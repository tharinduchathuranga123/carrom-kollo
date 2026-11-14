// =====================================================================
//  Online multiplayer
//  - quick match (matchmaking queue) or private room with 4-digit code
//  - server owns turn order and validates who may shoot
//  - shooter's device simulates physics, server relays shot to opponent
//    and accepts the shooter's resulting board state as authoritative
// =====================================================================
const crypto = require('crypto');
const { verifyToken, publicUser } = require('../middleware/auth');
const { users } = require('../models');

const ENTRY_FEE = 100;
const TURN_SECONDS = 25;
const RECONNECT_SECONDS = 30;

const rooms = new Map(); // roomId -> room
const queue = []; // waiting sockets for quick match
const privateCodes = new Map(); // code -> roomId

function makeRoom(io, code = null) {
  const id = crypto.randomUUID();
  const room = {
    id, code, io,
    players: [], // { userId, socketId, user, color: 'white'|'black', score, connected }
    turn: 0, // index into players
    state: null, // board state sent by clients
    status: 'waiting',
    turnTimer: null, dcTimer: null, seq: 0,
  };
  rooms.set(id, room);
  return room;
}

const roomView = (r) => ({
  roomId: r.id, code: r.code, status: r.status, turn: r.turn, seq: r.seq,
  players: r.players.map((p) => ({ ...publicUser(p.user), color: p.color, score: p.score, connected: p.connected })),
});

function startTurnTimer(room) {
  clearTimeout(room.turnTimer);
  room.turnDeadline = Date.now() + TURN_SECONDS * 1000;
  room.turnTimer = setTimeout(() => {
    // time out -> pass turn
    room.turn = 1 - room.turn;
    room.seq++;
    room.io.to(room.id).emit('turn:timeout', { turn: room.turn, seq: room.seq });
    startTurnTimer(room);
  }, TURN_SECONDS * 1000 + 1500);
}

async function finishGame(room, winnerIdx, reason) {
  if (room.status === 'finished') return;
  room.status = 'finished';
  clearTimeout(room.turnTimer); clearTimeout(room.dcTimer);
  const w = room.players[winnerIdx], l = room.players[1 - winnerIdx];
  try {
    await users.inc(w.userId, { wins: 1, gamesPlayed: 1, coins: ENTRY_FEE * 2, rating: 25 });
    await users.inc(l.userId, { losses: 1, gamesPlayed: 1, rating: -20 });
  } catch (e) { console.error('[game] stats update failed', e.message); }
  room.io.to(room.id).emit('game:over', { winner: winnerIdx, reason, prize: ENTRY_FEE * 2 });
  if (room.code) privateCodes.delete(room.code);
  setTimeout(() => rooms.delete(room.id), 60_000);
}

async function startGame(room) {
  room.status = 'playing';
  room.players[0].color = 'white';
  room.players[1].color = 'black';
  room.turn = 0;
  for (const p of room.players) {
    try { await users.inc(p.userId, { coins: -ENTRY_FEE }); } catch {}
    room.io.sockets.sockets.get(p.socketId)?.join(room.id);
  }
  room.io.to(room.id).emit('game:start', { ...roomView(room), turnSeconds: TURN_SECONDS });
  startTurnTimer(room);
}

function addPlayer(room, socket) {
  room.players.push({ userId: String(socket.user._id), socketId: socket.id, user: socket.user, score: 0, connected: true });
  socket.data.roomId = room.id;
  socket.join(room.id);
}

function findRoomOf(userId) {
  for (const r of rooms.values()) {
    if (r.status !== 'finished' && r.players.some((p) => p.userId === userId)) return r;
  }
  return null;
}

module.exports = function attachGame(io) {
  io.use(async (socket, next) => {
    try {
      socket.user = await verifyToken(socket.handshake.auth?.token);
      next();
    } catch { next(new Error('unauthorized')); }
  });

  io.on('connection', (socket) => {
    const uid = String(socket.user._id);

    // ---- reconnect to running game ----
    const existing = findRoomOf(uid);
    if (existing && existing.status === 'playing') {
      const p = existing.players.find((x) => x.userId === uid);
      p.socketId = socket.id; p.connected = true;
      socket.data.roomId = existing.id; socket.join(existing.id);
      clearTimeout(existing.dcTimer);
      socket.emit('game:resume', { ...roomView(existing), state: existing.state });
      socket.to(existing.id).emit('player:reconnected', { userId: uid });
    }

    socket.on('match:quick', async (_, ack) => {
      const me = await users.findById(uid);
      if (me.coins < ENTRY_FEE) return ack?.({ error: `Need ${ENTRY_FEE} coins to play online` });
      socket.user = me;
      if (findRoomOf(uid)) return ack?.({ error: 'Already in a game' });
      // drop stale entries
      for (let i = queue.length - 1; i >= 0; i--) if (!queue[i].connected || queue[i].user._id == uid) queue.splice(i, 1);
      const opp = queue.shift();
      if (!opp) { queue.push(socket); return ack?.({ waiting: true }); }
      const room = makeRoom(io);
      addPlayer(room, opp); addPlayer(room, socket);
      ack?.({ roomId: room.id });
      startGame(room);
    });

    socket.on('match:cancel', () => {
      const i = queue.indexOf(socket); if (i >= 0) queue.splice(i, 1);
      const r = rooms.get(socket.data.roomId);
      if (r && r.status === 'waiting') { rooms.delete(r.id); privateCodes.delete(r.code); }
    });

    socket.on('room:create', async (_, ack) => {
      const me = await users.findById(uid);
      if (me.coins < ENTRY_FEE) return ack?.({ error: `Need ${ENTRY_FEE} coins to play online` });
      socket.user = me;
      let code;
      do { code = String(crypto.randomInt(1000, 10000)); } while (privateCodes.has(code));
      const room = makeRoom(io, code);
      privateCodes.set(code, room.id);
      addPlayer(room, socket);
      ack?.({ roomId: room.id, code });
    });

    socket.on('room:join', async ({ code } = {}, ack) => {
      const room = rooms.get(privateCodes.get(String(code)));
      if (!room || room.status !== 'waiting') return ack?.({ error: 'Room not found' });
      if (room.players[0].userId === uid) return ack?.({ error: 'You created this room' });
      const me = await users.findById(uid);
      if (me.coins < ENTRY_FEE) return ack?.({ error: `Need ${ENTRY_FEE} coins to play online` });
      socket.user = me;
      addPlayer(room, socket);
      ack?.({ roomId: room.id });
      startGame(room);
    });

    // live aim preview (striker position + angle) - relayed, throttled on client
    socket.on('aim', (data) => {
      const room = rooms.get(socket.data.roomId);
      if (!room || room.players[room.turn]?.userId !== uid) return;
      socket.to(room.id).volatile.emit('aim', data);
    });

    // shooter fires: { strikerX, angle, power }
    socket.on('shot', (data, ack) => {
      const room = rooms.get(socket.data.roomId);
      if (!room || room.status !== 'playing') return ack?.({ error: 'No game' });
      if (room.players[room.turn].userId !== uid) return ack?.({ error: 'Not your turn' });
      clearTimeout(room.turnTimer);
      room.seq++;
      socket.to(room.id).emit('shot', { ...data, seq: room.seq, by: room.turn });
      ack?.({ ok: true, seq: room.seq });
    });

    // shooter reports result after physics settled:
    // { pieces:[{id,x,y,pocketed}], scores:[a,b], nextTurn, winner? }
    socket.on('turn:end', (data = {}) => {
      const room = rooms.get(socket.data.roomId);
      if (!room || room.status !== 'playing') return;
      if (room.players[room.turn].userId !== uid) return;
      room.state = data.state || null;
      if (Array.isArray(data.scores)) room.players.forEach((p, i) => (p.score = data.scores[i] | 0));
      room.turn = data.nextTurn === 0 || data.nextTurn === 1 ? data.nextTurn : 1 - room.turn;
      room.seq++;
      io.to(room.id).emit('turn:sync', { state: room.state, scores: room.players.map((p) => p.score), turn: room.turn, seq: room.seq });
      if (data.winner === 0 || data.winner === 1) return finishGame(room, data.winner, 'board');
      startTurnTimer(room);
    });

    socket.on('chat', (msg) => {
      const room = rooms.get(socket.data.roomId);
      if (!room) return;
      const text = String(msg?.text || '').slice(0, 60);
      if (text) io.to(room.id).emit('chat', { from: uid, text });
    });

    socket.on('game:leave', () => {
      const room = rooms.get(socket.data.roomId);
      if (!room) return;
      if (room.status === 'playing') {
        const idx = room.players.findIndex((p) => p.userId === uid);
        finishGame(room, 1 - idx, 'opponent_left');
      } else if (room.status === 'waiting') { rooms.delete(room.id); privateCodes.delete(room.code); }
    });

    socket.on('disconnect', () => {
      const i = queue.indexOf(socket); if (i >= 0) queue.splice(i, 1);
      const room = rooms.get(socket.data.roomId);
      if (!room) return;
      if (room.status === 'waiting') { rooms.delete(room.id); privateCodes.delete(room.code); return; }
      if (room.status !== 'playing') return;
      const idx = room.players.findIndex((p) => p.socketId === socket.id);
      if (idx < 0) return;
      room.players[idx].connected = false;
      socket.to(room.id).emit('player:disconnected', { userId: uid, seconds: RECONNECT_SECONDS });
      room.dcTimer = setTimeout(() => finishGame(room, 1 - idx, 'opponent_left'), RECONNECT_SECONDS * 1000);
    });
  });
};

module.exports.ENTRY_FEE = ENTRY_FEE;
