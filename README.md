# 🎯 Carrom Kollo — Android Carrom Game (Flutter + Node.js)

| Part | Tech |
|---|---|
| **App** (`app/`) | Flutter (Android), custom physics engine, AI opponent, Socket.IO client |
| **Backend** (`server/`) | Node.js, Express, MongoDB, JWT, Socket.IO, pluggable SMS/OTP gateway |

## Features
- **Login popup:** the player taps any PLAY button → popup asks for a **mobile number** → an OTP popup opens (6 boxes, auto-verify, resend timer, change number) → first-time players pick a name and avatar. The login is saved on the phone, so the popups only appear once.
- **Single player:** play against the computer (Easy / Medium / Hard). The AI finds cut shots and tests them in a simulation before it shoots.
- **Multiplayer:**
  - **Online:** Quick Match, or Create/Join a private room with a 4-digit code. 100-coin entry, winner gets 200. 25-second turn timer, live view of the opponent's aim, reconnects after a disconnect, rating and leaderboard.
  - **Pass & Play:** two players on one phone. The board rotates for each turn.
- **Rules:** white and black coins, the queen (must be covered), striker foul with a penalty coin, and the "queen before your last coin" rule. Coin = 10 points, queen = 50 points.

---

## 1. Run the backend
```bash
cd server
cp .env.example .env        # edit values
npm install
npm start                   # http://localhost:4000
npm test                    # end-to-end test (OTP + online match)
```
- If `MONGO_URI` is empty, the server uses an in-memory store (for testing only).
- With `OTP_GATEWAY=console`, the OTP is printed in the server log. It also shows in the app as "Dev mode code". This lets you test without SMS.

## 2. Plug in your OTP gateway
Open `server/.env`:

**Ideamart / mSpace subscription OTP (`OTP_GATEWAY=ideamart`)**: the operator generates and sends the code and the server verifies it with the `referenceNo`. Mobitel numbers (`MSPACE_PREFIXES`, default 070/071) use `MSPACE_APP_ID`/`MSPACE_APP_PASSWORD`. Other numbers use `DIALOG_APP_ID`/`DIALOG_APP_PASSWORD`. If only one platform is filled in, every number uses that one. Verifying the OTP **subscribes the number to your Ideamart app**. Your server's public IP usually has to be whitelisted in the Ideamart/mSpace portal.

**Admin:** numbers in `ADMIN_PHONES` always log in with OTP and are taken to a **Settings** page (also in the ⋮ menu). From there they can:
- turn OTP on or off for all players (when it is off, players only type their number),
- see every registered phone number,
- add a number by hand.

**Option A – any HTTP SMS provider** (Notify.lk, Text.lk, Dialog eSMS, Mobitel…)
```
OTP_GATEWAY=http
SMS_HTTP_URL=https://app.notify.lk/api/v1/send
SMS_HTTP_METHOD=POST
SMS_HTTP_HEADERS={"Content-Type":"application/json"}
SMS_HTTP_BODY={"user_id":"XXX","api_key":"XXX","sender_id":"NotifyDEMO","to":"{{phoneNoPlus}}","message":"{{message}}"}
```
Placeholders: `{{phone}}` (+9477…), `{{phoneNoPlus}}` (9477…), `{{message}}`, `{{otp}}`. They also work in the URL for GET-style gateways.

**Option B – Twilio:** set `OTP_GATEWAY=twilio` and fill `TWILIO_*`.

**Option C – custom code:** add a function in `server/src/services/smsGateway.js` → `gateways`.

## 3. Run the Android app
```bash
cd app
flutter create --org com.carromking --platforms android .   # generates android/ files (keeps our manifest)
flutter pub get
flutter run                                                   # emulator uses http://10.0.2.2:4000
flutter run --dart-define=API_URL=http://192.168.1.10:4000    # real phone (use your PC's IP)
```
Release APK:
```bash
flutter build apk --release --dart-define=API_URL=https://your-server.com
```
Requires Flutter 3.24 or newer.

## 4. Deploy
- Backend: any Node host (Render, Railway, VPS + PM2) and MongoDB Atlas. Socket.IO needs WebSocket support (enabled on these hosts).
- Set a strong `JWT_SECRET`. Plain HTTP is only allowed in debug builds; release builds must use an HTTPS `API_URL`.

---

## Project structure
```
server/src
  index.js                 Express + Socket.IO bootstrap
  config/index.js          env config
  models/index.js          User + OTP (MongoDB, in-memory fallback)
  services/otpService.js   OTP create/verify (hashed, TTL, attempts, resend cooldown)
  services/smsGateway.js   ★ SMS gateway plug-in point
  routes/auth.js           POST /api/auth/request-otp, /api/auth/verify-otp
  routes/user.js           /api/users/me, leaderboard, single-player result
  socket/game.js           matchmaking, rooms, turns, timer, results
app/lib
  main.dart, theme.dart, config.dart
  widgets/login_flow.dart  ★ mobile number → OTP → name popups
  game/models.dart         board constants, pieces, layout
  game/engine.dart         physics + carrom rules
  game/ai.dart             computer player
  game/board_painter.dart  board / coin rendering
  screens/home_screen.dart, game_screen.dart, online_lobby_screen.dart
```

## API
| Method | Path | Body | Returns |
|---|---|---|---|
| POST | `/api/auth/request-otp` | `{phone}` | `{phone, expiresIn, resendIn, length}` |
| POST | `/api/auth/verify-otp` | `{phone, code}` | `{token, isNew, user}` |
| GET | `/api/users/me` | – (Bearer) | `{user}` |
| PATCH | `/api/users/me` | `{name, avatar}` | `{user}` |
| GET | `/api/users/leaderboard` | – | `{players}` |

Socket events: `match:quick`, `room:create`, `room:join`, `match:cancel`, `aim`, `shot`, `turn:end`, `game:leave` → `game:start`, `shot`, `turn:sync`, `turn:timeout`, `game:over`, `player:disconnected`.
