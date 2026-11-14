// ===================================================================
//  Ideamart subscription OTP (Dialog) + mSpace OTP (Mobitel)
//  The operator generates and sends the code and returns a referenceNo;
//  we verify the code the player typed against that referenceNo.
//  Success status code from both platforms is "S1000".
// ===================================================================
const config = require('../config');

class ProviderError extends Error {
  constructor(message, code) { super(message); this.code = code; }
}

// '+94719981665' -> 'mspace' (Mobitel 070/071) or 'dialog' (everything else).
// If only one platform has credentials, every number goes to that one.
function platformFor(phone) {
  const p = phone.replace(/^\+/, '');
  const { mspace, dialog, mspacePrefixes } = config.ideamart;
  if (mspace.appId && (!dialog.appId || mspacePrefixes.some((x) => p.startsWith(x)))) return 'mspace';
  return 'dialog';
}

async function call(platform, path, body) {
  const c = config.ideamart[platform];
  if (!c.appId || !c.password) throw new ProviderError(`${platform} credentials are not configured`);
  let res;
  try {
    res = await fetch(path.startsWith('http') ? path : c.baseUrl + path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
      body: JSON.stringify({ applicationId: c.appId, password: c.password, ...body }),
      signal: AbortSignal.timeout(15000),
    });
  } catch (e) {
    throw new ProviderError(`${platform} unreachable: ${e.message}`);
  }
  const text = await res.text();
  try {
    return JSON.parse(text);
  } catch {
    throw new ProviderError(`${platform} HTTP ${res.status}: ${text.slice(0, 200)}`);
  }
}

async function requestOtp(phone, meta = {}) {
  const platform = platformFor(phone);
  const d = await call(platform, '/otp/request', {
    subscriberId: `tel:${phone.replace(/^\+/, '')}`,
    applicationHash: config.ideamart.appHash,
    applicationMetaData: {
      client: 'MOBILEAPP',
      device: String(meta.device || 'unknown').slice(0, 60),
      os: String(meta.os || 'unknown').slice(0, 60),
      appCode: config.ideamart.appCode,
    },
  });
  console.log(`[ideamart] ${platform} otp/request ${phone}: ${d.statusCode} ${d.statusDetail || ''}`);
  if (d.statusCode !== 'S1000' || !d.referenceNo) {
    throw new ProviderError(d.statusDetail || 'OTP request failed', d.statusCode);
  }
  return { platform, referenceNo: d.referenceNo, statusCode: d.statusCode, statusDetail: d.statusDetail };
}

async function verifyOtp(platform, referenceNo, otp) {
  const d = await call(platform, '/otp/verify', { referenceNo, otp: String(otp) });
  // field names only (no values), to confirm the masked subscriberId comes back
  console.log(`[ideamart] ${platform} otp/verify ${referenceNo}: ${d.statusCode} ${d.statusDetail || ''} fields=${Object.keys(d).join(',')}`);
  return { ok: d.statusCode === 'S1000', code: d.statusCode, detail: d.statusDetail, subscriberId: d.subscriberId };
}

// Already-subscribed numbers cannot get otp/request (E1351). The SMS API reaches them, but it
// needs the masked subscriberId that otp/verify returned.
async function sendSms(platform, subscriberId, message) {
  const url = new URL('/sms/send', config.ideamart[platform].baseUrl).href;
  const d = await call(platform, url, { version: '1.0', message, destinationAddresses: [subscriberId] });
  const res = d.destinationResponses?.[0];
  const code = res?.statusCode || d.statusCode;
  console.log(`[ideamart] ${platform} sms/send: ${code} ${res?.statusDetail || d.statusDetail || ''}`);
  if (code !== 'S1000') throw new ProviderError(res?.statusDetail || d.statusDetail || 'SMS failed', code);
}

// Paths differ per platform: the Dialog base already ends in /subscription.
async function unsubscribe(platform, subscriberId) {
  const d = await call(platform, platform === 'dialog' ? '/send' : '/subscription/send', { version: '1.0', subscriberId, action: '0' });
  console.log(`[ideamart] ${platform} unsubscribe: ${d.statusCode} ${d.statusDetail || ''}`);
  if (d.statusCode !== 'S1000') throw new ProviderError(d.statusDetail || 'Unsubscribe failed', d.statusCode);
}

module.exports = { requestOtp, verifyOtp, sendSms, unsubscribe, platformFor, ProviderError };
