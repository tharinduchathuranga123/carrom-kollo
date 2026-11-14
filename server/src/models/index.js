// Data layer: MongoDB (mongoose) when MONGO_URI is set, otherwise an in-memory store for dev.
const mongoose = require('mongoose');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const config = require('../config');

let User, Otp, Setting;
let useMemory = !config.mongoUri;

function defineSchemas() {
  const userSchema = new mongoose.Schema(
    {
      phone: { type: String, required: true, unique: true, index: true },
      name: { type: String, default: '' },
      avatar: { type: Number, default: 0 },
      coins: { type: Number, default: 500 },
      wins: { type: Number, default: 0 },
      losses: { type: Number, default: 0 },
      gamesPlayed: { type: Number, default: 0 },
      rating: { type: Number, default: 1000 },
      subscriberId: String, // operator's masked id from otp/verify, used for SMS to subscribers
      loggedIn: { type: Boolean, default: false },
      lastLoginAt: Date,
    },
    { timestamps: true }
  );
  const otpSchema = new mongoose.Schema({
    phone: { type: String, required: true, index: true },
    codeHash: { type: String, required: true },
    attempts: { type: Number, default: 0 },
    platform: String, // ideamart: 'dialog' | 'mspace'
    referenceNo: String, // ideamart: reference returned by otp/request
    adminCode: Boolean, // one-time code created on the server by scripts/admin-code.js
    createdAt: { type: Date, default: Date.now },
    expiresAt: { type: Date, required: true, index: { expires: 0 } }, // TTL index
  });
  const settingSchema = new mongoose.Schema({
    _id: String,
    otpEnabled: { type: Boolean, default: true },
    testPhones: { type: [String], default: [] }, // code shown on screen instead of SMS
    loginMessage: { type: String, default: '' }, // admin's text on the login screens
  });
  User = mongoose.models.User || mongoose.model('User', userSchema);
  Otp = mongoose.models.Otp || mongoose.model('Otp', otpSchema);
  Setting = mongoose.models.Setting || mongoose.model('Setting', settingSchema);
}

// ---------------- in-memory fallback ----------------
// Users + settings are also saved to DEV_DB_FILE so logins survive a server restart.
const DEFAULT_SETTINGS = { otpEnabled: true, testPhones: [], loginMessage: '' };
const mem = { users: new Map(), otps: new Map(), settings: { ...DEFAULT_SETTINGS } };
const MEM_FILE = config.devDbFile ? path.resolve(__dirname, '../..', config.devDbFile) : null;
let saveTimer = null;
function saveMem() {
  if (!MEM_FILE) return;
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    try {
      fs.mkdirSync(path.dirname(MEM_FILE), { recursive: true });
      fs.writeFileSync(MEM_FILE, JSON.stringify({ users: [...mem.users.values()], settings: mem.settings }, null, 2));
    } catch (e) { console.error('[db] could not save dev db', e.message); }
  }, 200);
}
function loadMem() {
  if (!MEM_FILE) return;
  try {
    const d = JSON.parse(fs.readFileSync(MEM_FILE, 'utf8'));
    for (const u of d.users || []) mem.users.set(u._id, u);
    Object.assign(mem.settings, d.settings);
  } catch { /* first run: no file yet */ }
}
const newUser = (phone) => ({
  _id: crypto.randomUUID(),
  phone, name: '', avatar: 0, coins: 500, wins: 0, losses: 0, gamesPlayed: 0, rating: 1000,
  createdAt: new Date(), updatedAt: new Date(),
});

const users = {
  async findById(id) {
    if (useMemory) return mem.users.get(String(id)) || null;
    if (!mongoose.isValidObjectId(id)) return null;
    return User.findById(id).lean();
  },
  async findByPhone(phone) {
    if (useMemory) {
      for (const u of mem.users.values()) if (u.phone === phone) return u;
      return null;
    }
    return User.findOne({ phone }).lean();
  },
  async findOrCreateByPhone(phone) {
    if (useMemory) {
      for (const u of mem.users.values()) if (u.phone === phone) return { user: u, isNew: false };
      const u = newUser(phone);
      mem.users.set(u._id, u);
      saveMem();
      return { user: u, isNew: true };
    }
    let u = await User.findOne({ phone }).lean();
    if (u) return { user: u, isNew: false };
    u = (await User.create({ phone })).toObject();
    return { user: u, isNew: true };
  },
  async update(id, patch) {
    if (useMemory) {
      const u = mem.users.get(String(id));
      if (!u) return null;
      Object.assign(u, patch, { updatedAt: new Date() });
      saveMem();
      return u;
    }
    return User.findByIdAndUpdate(id, patch, { new: true }).lean();
  },
  async inc(id, incs) {
    if (useMemory) {
      const u = mem.users.get(String(id));
      if (!u) return null;
      for (const [k, v] of Object.entries(incs)) u[k] = (u[k] || 0) + v;
      saveMem();
      return u;
    }
    return User.findByIdAndUpdate(id, { $inc: incs }, { new: true }).lean();
  },
  async remove(id) {
    if (useMemory) {
      mem.users.delete(String(id));
      saveMem();
      return;
    }
    await User.findByIdAndDelete(id);
  },
  async all(limit = 1000) {
    if (useMemory) {
      return [...mem.users.values()].sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt)).slice(0, limit);
    }
    return User.find().sort({ createdAt: -1 }).limit(limit).lean();
  },
  async top(limit = 20) {
    if (useMemory) {
      return [...mem.users.values()].sort((a, b) => b.rating - a.rating).slice(0, limit);
    }
    return User.find().sort({ rating: -1 }).limit(limit).lean();
  },
};

const otps = {
  async latest(phone) {
    if (useMemory) {
      const o = mem.otps.get(phone);
      if (o && o.expiresAt < new Date()) { mem.otps.delete(phone); return null; }
      return o || null;
    }
    return Otp.findOne({ phone, expiresAt: { $gt: new Date() } }).sort({ createdAt: -1 });
  },
  async replace(phone, codeHash, ttlSec, extra = {}) {
    const doc = { phone, codeHash, attempts: 0, createdAt: new Date(), expiresAt: new Date(Date.now() + ttlSec * 1000), ...extra };
    if (useMemory) { mem.otps.set(phone, doc); return doc; }
    await Otp.deleteMany({ phone });
    return Otp.create(doc);
  },
  async addAttempt(o) {
    if (useMemory) { o.attempts += 1; return o; }
    o.attempts += 1; await o.save(); return o;
  },
  async remove(phone) {
    if (useMemory) { mem.otps.delete(phone); return; }
    await Otp.deleteMany({ phone });
  },
};

// App-wide settings changed by the admin (single document)
const settings = {
  async get() {
    if (useMemory) return { ...mem.settings };
    const s = await Setting.findById('app').lean();
    return { ...DEFAULT_SETTINGS, ...(s || {}), _id: undefined };
  },
  async update(patch) {
    if (useMemory) {
      Object.assign(mem.settings, patch);
      saveMem();
      return { ...mem.settings };
    }
    await Setting.updateOne({ _id: 'app' }, { $set: patch }, { upsert: true });
    return settings.get();
  },
};

async function connect() {
  if (useMemory) {
    loadMem();
    console.warn(`[db] MONGO_URI not set -> IN-MEMORY store${MEM_FILE ? `, saved to ${config.devDbFile} (${mem.users.size} users loaded)` : ''}`);
    return;
  }
  defineSchemas();
  await mongoose.connect(config.mongoUri);
  console.log('[db] MongoDB connected');
}

module.exports = { connect, users, otps, settings };
