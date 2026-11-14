require('dotenv').config();

const num = (v, d) => (v === undefined || v === '' ? d : Number(v));
const list = (v) => String(v || '').split(',').map((s) => s.trim()).filter(Boolean);
const isProd = process.env.NODE_ENV === 'production';

const config = {
  isProd,
  port: num(process.env.PORT, 4000),
  host: process.env.HOST || undefined, // 127.0.0.1 when running behind nginx
  mongoUri: process.env.MONGO_URI || '',
  // file used by the in-memory store (no MongoDB) so users survive restarts; empty = don't save
  devDbFile: process.env.DEV_DB_FILE ?? 'data/dev-db.json',
  jwtSecret: process.env.JWT_SECRET || 'dev-secret-change-me',
  jwtExpiresIn: process.env.JWT_EXPIRES_IN || '30d',
  corsOrigins: list(process.env.CORS_ORIGIN || '*'),
  // admin numbers (any format) - they always log in with OTP and can open the Settings page
  adminPhones: list(process.env.ADMIN_PHONES),
  // admin numbers log in with this PIN instead of an operator SMS (empty = SMS as usual)
  adminPin: process.env.ADMIN_PIN || '',
  // true: the admin number alone opens the admin panel, no OTP or PIN (anyone with the number can)
  adminNoCode: process.env.ADMIN_NO_CODE === 'true',
  // Google Play reviewers cannot receive an SMS: this one number logs in with this fixed code
  review: { phone: process.env.REVIEW_PHONE || '', code: process.env.REVIEW_CODE || '' },
  otp: {
    length: num(process.env.OTP_LENGTH, 6),
    ttl: num(process.env.OTP_TTL_SECONDS, 300),
    maxAttempts: num(process.env.OTP_MAX_ATTEMPTS, 5),
    resendSeconds: num(process.env.OTP_RESEND_SECONDS, 30),
    gateway: (process.env.OTP_GATEWAY || 'console').toLowerCase(),
    // testing only: show the operator's response in the app, and an on-screen code if it refused
    debug: process.env.OTP_DEBUG === 'true',
    defaultCountryCode: process.env.DEFAULT_COUNTRY_CODE || '94',
    messageTemplate:
      process.env.SMS_MESSAGE_TEMPLATE ||
      'Your Carrom Kollo verification code is {{otp}}. It expires in 5 minutes.',
  },
  // Ideamart subscription OTP: the operator generates + sends the code, we only verify it.
  // Numbers starting with MSPACE_PREFIXES go to Mobitel mSpace, all others to Dialog Ideamart.
  ideamart: {
    dialog: {
      appId: process.env.DIALOG_APP_ID,
      password: process.env.DIALOG_APP_PASSWORD,
      baseUrl: process.env.DIALOG_API_URL || 'https://api.dialog.lk/subscription',
    },
    mspace: {
      appId: process.env.MSPACE_APP_ID,
      password: process.env.MSPACE_APP_PASSWORD,
      baseUrl: process.env.MSPACE_API_URL || 'https://api.mspace.lk',
    },
    mspacePrefixes: list(process.env.MSPACE_PREFIXES || '9470,9471'),
    appHash: process.env.IDEAMART_APP_HASH || 'abcdefgh',
    appCode: process.env.IDEAMART_APP_CODE || 'https://play.google.com/store/apps/details?id=com.game.carromkollo',
  },
  smsHttp: {
    url: process.env.SMS_HTTP_URL,
    method: process.env.SMS_HTTP_METHOD || 'POST',
    body: process.env.SMS_HTTP_BODY,
    headers: process.env.SMS_HTTP_HEADERS,
  },
  twilio: {
    sid: process.env.TWILIO_ACCOUNT_SID,
    token: process.env.TWILIO_AUTH_TOKEN,
    from: process.env.TWILIO_FROM,
  },
};

// Refuse to start production with settings that would be unsafe.
if (isProd) {
  const problems = [];
  if (!process.env.JWT_SECRET || process.env.JWT_SECRET.length < 32) problems.push('JWT_SECRET must be at least 32 characters');
  if (config.otp.gateway === 'console') problems.push('OTP_GATEWAY=console exposes OTP codes; use ideamart, http or twilio');
  if (config.otp.debug) problems.push('OTP_DEBUG=true exposes OTP codes; remove it');
  if (config.adminPin && !new RegExp(`^\\d{${config.otp.length}}$`).test(config.adminPin)) {
    problems.push(`ADMIN_PIN must be ${config.otp.length} digits`);
  }
  if (!config.mongoUri) problems.push('MONGO_URI is required in production');
  if (problems.length) throw new Error('Unsafe production config:\n - ' + problems.join('\n - '));
}

module.exports = config;
