const http = require('http');
const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const { Server } = require('socket.io');
const config = require('./config');
const db = require('./models');
const { OtpError } = require('./services/otpService');

const app = express();
app.set('trust proxy', 1);
app.use(helmet());
const corsOrigin = config.corsOrigins.includes('*') ? '*' : config.corsOrigins;
app.use(cors({ origin: corsOrigin }));
app.use(express.json({ limit: '100kb' }));

app.get('/health', (_req, res) => res.json({ ok: true, gateway: config.otp.gateway }));
app.use('/api/auth', require('./routes/auth'));
app.use('/api/users', require('./routes/user'));
app.use('/api/admin', require('./routes/admin'));

app.use((req, res) => res.status(404).json({ error: 'Not found' }));
// eslint-disable-next-line no-unused-vars
app.use((err, req, res, _next) => {
  if (err instanceof OtpError) return res.status(err.status).json({ error: err.message, ...err.extra });
  console.error(err);
  res.status(500).json({ error: 'Server error' });
});

const server = http.createServer(app);
const io = new Server(server, { cors: { origin: corsOrigin }, pingInterval: 10000, pingTimeout: 8000 });
require('./socket/game')(io);

async function start() {
  await db.connect();
  return new Promise((resolve) =>
    server.listen(config.port, config.host, () => {
      console.log(`Carrom server running on :${config.port}  (OTP gateway: ${config.otp.gateway})`);
      resolve(server);
    })
  );
}

if (require.main === module) start().catch((e) => { console.error(e); process.exit(1); });
module.exports = { start, server, io };
