// ===================================================================
//  OTP / SMS GATEWAY  -  plug your provider in here
//  Set OTP_GATEWAY in .env to: console | http | twilio
//  To add another provider, add a function to `gateways` below.
// ===================================================================
const config = require('../config');

const fill = (tpl, vars) =>
  String(tpl).replace(/\{\{(\w+)\}\}/g, (_, k) => (vars[k] !== undefined ? vars[k] : ''));

const jsonEscape = (s) => JSON.stringify(String(s)).slice(1, -1);

const gateways = {
  // Development: OTP printed to the server console
  async console(phone, message, otp) {
    console.log(`\n[OTP] ---> ${phone} : ${otp}   (${message})\n`);
    return { ok: true, provider: 'console' };
  },

  // Generic HTTP gateway: works for Notify.lk, Text.lk, Dialog eSMS, Mobitel, etc.
  async http(phone, message, otp) {
    const { url, method, body, headers } = config.smsHttp;
    if (!url) throw new Error('SMS_HTTP_URL is not configured');
    const vars = {
      phone: jsonEscape(phone),
      phoneNoPlus: jsonEscape(phone.replace(/^\+/, '')),
      message: jsonEscape(message),
      otp,
    };
    const finalUrl = fill(url, {
      ...vars,
      phone: encodeURIComponent(phone),
      phoneNoPlus: encodeURIComponent(phone.replace(/^\+/, '')),
      message: encodeURIComponent(message),
    });
    const opts = { method, headers: headers ? JSON.parse(headers) : {} };
    if (method.toUpperCase() !== 'GET' && body) opts.body = fill(body, vars);
    const res = await fetch(finalUrl, opts);
    const text = await res.text();
    if (!res.ok) throw new Error(`SMS gateway HTTP ${res.status}: ${text}`);
    return { ok: true, provider: 'http', response: text };
  },

  async twilio(phone, message) {
    const { sid, token, from } = config.twilio;
    if (!sid || !token || !from) throw new Error('Twilio credentials missing');
    const res = await fetch(`https://api.twilio.com/2010-04-01/Accounts/${sid}/Messages.json`, {
      method: 'POST',
      headers: {
        Authorization: 'Basic ' + Buffer.from(`${sid}:${token}`).toString('base64'),
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: new URLSearchParams({ To: phone, From: from, Body: message }),
    });
    if (!res.ok) throw new Error(`Twilio error ${res.status}: ${await res.text()}`);
    return { ok: true, provider: 'twilio' };
  },
};

async function sendOtpSms(phone, otp) {
  const message = fill(config.otp.messageTemplate, { otp });
  const fn = gateways[config.otp.gateway];
  if (!fn) throw new Error(`Unknown OTP_GATEWAY "${config.otp.gateway}"`);
  return fn(phone, message, otp);
}

module.exports = { sendOtpSms };
