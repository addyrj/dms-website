# DMS Digital Signage — Complete Master Guide
## Everything you need to know — read this if you forget anything

---

## Your Project Folder Structure

```
dms/
├── One_click_install/              ← Windows batch files (client gets this)
│   ├── START.bat                   ← main launcher — double-click to run
│   ├── STOP.bat                    ← stop all services
│   ├── START-PROD.bat              ← production mode (faster)
│   └── HOW-IT-WORKS.md            ← quick reference
│
├── app_segura/
│   ├── cliente/                    ← copy this to client PC
│   │   ├── check-license.js        ← auto-runs inside START.bat
│   │   ├── GET-MAC.bat             ← client runs to get their MAC
│   │   ├── RENEW-LICENSE.bat       ← client checks license status
│   │   ├── license.key             ← YOU generate this per client
│   │   └── license.key.SAMPLE      ← example of what license looks like
│   │
│   └── mi_computadora/             ← YOUR MAC ONLY — never send to client
│       ├── generate-license.js     ← generates license.key for each client
│       └── SECURE-DB.bat           ← locks DB before handing to client
│
├── backend/                        ← Node.js API server (port 5004)
│   ├── src/
│   ├── server.js
│   ├── package.json
│   ├── .env                        ← auto-created by START.bat
│   └── .seeded                     ← auto-created after first DB seed
│
└── dms-frontend/                   ← Next.js web admin (port 3000)
    ├── src/
    ├── next.config.js
    ├── package.json
    └── .env.local                  ← auto-created by START.bat
```

---

## Part 1 — What You Do (Your Mac)

### When you get a NEW client

```
STEP 1 — Give client GET-MAC.bat
─────────────────────────────────
Send client this file:
  app_segura/cliente/GET-MAC.bat

Client double-clicks it → sees their MAC address
Client screenshots it → sends to you via WhatsApp/email

Example MAC: A1-B2-C3-D4-E5-F6


STEP 2 — Generate their license on your Mac
─────────────────────────────────────────────
Open Terminal on your Mac:

  cd ~/Desktop/dms/app_segura/mi_computadora
  node generate-license.js

It will ask you 4 questions:
  ┌─────────────────────────────────────────────────┐
  │ Client MAC Address   → paste what client sent   │
  │ Client Name          → e.g. Jio_Mumbai          │
  │ Max Displays allowed → e.g. 5                   │
  │ License valid days   → e.g. 365 (for 1 year)    │
  └─────────────────────────────────────────────────┘

Script automatically:
  → Creates license_Jio_Mumbai_2024-01-15.key  (your archive copy)
  → Copies it to app_segura/cliente/license.key  (ready to send)


STEP 3 — Copy project to client PC
─────────────────────────────────────
Copy the ENTIRE dms/ folder to client PC via USB or network.
license.key is already inside app_segura/cliente/ — no need to do anything extra.


STEP 4 — Secure the database (run ONCE per client)
────────────────────────────────────────────────────
On the CLIENT PC, run as Administrator:
  app_segura/mi_computadora/SECURE-DB.bat

This will ask for 2 passwords:
  ┌─────────────────────────────────────────────────┐
  │ New MySQL root password   → e.g. Admin@DMS2024  │
  │ DMS database user password → e.g. DmsUser@2024  │
  └─────────────────────────────────────────────────┘

WRITE THESE DOWN — you will need them if something breaks.

What it does automatically:
  → Sets MySQL root password (client can't access DB as root)
  → Creates limited DMS user (can only SELECT/INSERT/UPDATE/DELETE)
  → Blocks phpMyAdmin from network (only localhost can open it)
  → Locks .env files (client can't see passwords)


STEP 5 — Tell client to run START.bat
───────────────────────────────────────
Client double-clicks:
  One_click_install/START.bat

First run auto-installs everything (~10 mins).
Browser opens at http://localhost:3000 ✅
```

---

### When client license EXPIRES

```
STEP 1 — Client tells you license expired
  OR
  Client runs RENEW-LICENSE.bat → sees expiry date → tells you

STEP 2 — You run generate-license.js again
  cd ~/Desktop/dms/app_segura/mi_computadora
  node generate-license.js

  Use same MAC address (client PC didn't change)
  New expiry days → e.g. 365 more days

STEP 3 — Send new license.key to client
  Found at: app_segura/cliente/license.key
  Send via WhatsApp or email

STEP 4 — Client replaces old license.key
  Old file: app_segura/cliente/license.key  → DELETE
  New file: paste the new license.key here

STEP 5 — Client runs START.bat → works again ✅
```

---

### When client wants MORE displays

```
STEP 1 — Client calls you saying they want 5 more displays

STEP 2 — Decide the new total
  e.g. was licensed for 5 → now allow 10

STEP 3 — Generate new license with higher display count
  node generate-license.js
  Same MAC, same client name
  MAX_DISPLAYS → 10
  EXPIRY DAYS  → remaining days on current license

STEP 4 — Send new license.key to client → done ✅
```

---

## Part 2 — What Client Does (Their Windows PC)

### First time setup

```
STEP 1 — Double-click One_click_install/START.bat

STEP 2 — Wait for auto-install (~10 mins first time)
  Installs: Node.js 24, XAMPP, Mosquitto MQTT, npm packages
  Creates: .env files, database tables, superadmin account

STEP 3 — Browser opens automatically at http://localhost:3000

STEP 4 — Login with superadmin credentials
  (check backend/src/database/seeders/seed_superadmin.js for defaults)

STEP 5 — Change password immediately after first login
```

### Every day usage

```
START the app:   double-click One_click_install/START.bat
STOP the app:    double-click One_click_install/STOP.bat
OR press Ctrl+C in the Backend and Frontend windows
```

### When client sees "LICENSE EXPIRED"

```
Client runs:  app_segura/cliente/RENEW-LICENSE.bat
              → shows expiry date and days remaining

Client contacts YOU to get new license.key
Replaces app_segura/cliente/license.key
Runs START.bat again → done ✅
```

### What client CANNOT do (security)

```
❌  Cannot copy app to another PC (MAC check blocks it)
❌  Cannot edit license.key (hash check blocks it)
❌  Cannot add more displays than licensed (count check blocks it)
❌  Cannot access MySQL from another device (phpMyAdmin localhost only)
❌  Cannot see .env passwords (file is locked)
❌  Cannot use app after license expires (date check blocks it)
```

---

## Part 3 — How START.bat Works (Step by Step)

```
Double-click One_click_install/START.bat
                │
                ▼
    ┌───────────────────────────────┐
    │  STEP 0: LICENSE CHECK        │ ← blocks immediately if invalid
    │  reads app_segura/cliente/    │
    │  license.key                  │
    │  checks MAC + expiry +        │
    │  display limit + hash         │
    └───────────────────────────────┘
                │ ✅ passed
                ▼
    ┌───────────────────────────────┐
    │  STEP 1: Node.js 24          │ ← auto-downloads if missing
    └───────────────────────────────┘
                │
                ▼
    ┌───────────────────────────────┐
    │  STEP 2: MySQL (XAMPP)       │ ← auto-downloads + installs
    │  starts MySQL + Apache        │   if XAMPP not found
    └───────────────────────────────┘
                │
                ▼
    ┌───────────────────────────────┐
    │  STEP 3: Mosquitto MQTT      │ ← auto-downloads if missing
    │  TCP:1883 + WebSocket:9001    │
    └───────────────────────────────┘
                │
                ▼
    ┌───────────────────────────────┐
    │  STEP 4: .env files          │ ← auto-created first run only
    │  backend/.env                 │
    │  dms-frontend/.env.local      │
    └───────────────────────────────┘
                │
                ▼
    ┌───────────────────────────────┐
    │  STEP 5: npm install         │ ← runs first time only
    │  backend + frontend packages  │   skipped if node_modules exists
    └───────────────────────────────┘
                │
                ▼
    ┌───────────────────────────────┐
    │  STEP 6: Database seed       │ ← runs first time only
    │  creates tables + superadmin  │   skipped if .seeded exists
    └───────────────────────────────┘
                │
                ▼
    ┌───────────────────────────────┐
    │  STEP 7: Launch servers      │
    │  Window 1: backend port 5004  │
    │  Window 2: frontend port 3000 │
    │  Opens browser automatically  │
    └───────────────────────────────┘
```

---

## Part 4 — How License Security Works

```
generate-license.js (YOUR MAC)          check-license.js (CLIENT PC)
──────────────────────────────          ──────────────────────────────
Takes:                                  Reads license.key and checks:
  - MAC address                           1. File exists?
  - Client name                           2. MAC matches this PC?
  - Max displays                          3. Not expired today?
  - Expiry date                           4. KEY hash valid?
                                          5. Display count within limit?
Creates HMAC hash:
  SHA256(MAC + EXPIRY +               If ANY check fails:
         MAX_DISPLAYS + SECRET)         → prints error message
                                        → exits with code 1
Saves license.key:                      → START.bat blocks app
  CLIENT=Jio_Mumbai
  MAC=A1-B2-C3-D4-E5-F6              If ALL checks pass:
  MAX_DISPLAYS=5                        → prints success
  ISSUED=2024-01-15                     → exits with code 0
  EXPIRY=2025-01-15                     → START.bat continues ✅
  KEY=A3F2C1D4-B5E6A7F8-...
```

---

## Part 5 — Service URLs Quick Reference

```
Web Admin Panel   →   http://localhost:3000
Network (WiFi)    →   http://YOUR_IP:3000
Backend API       →   http://localhost:5004
phpMyAdmin        →   http://localhost/phpmyadmin
MQTT TCP          →   mqtt://localhost:1883
MQTT WebSocket    →   ws://localhost:9001
```

TV App `.env` settings (shown every time START.bat runs):
```
LOCAL_API_URL=http://YOUR_IP:5004
LOCAL_MQTT_HOST=YOUR_IP
LOCAL_MQTT_PORT=9001
```

---

## Part 6 — Troubleshooting

```
Problem                          Fix
──────────────────────────────────────────────────────────────────
LICENSE NOT FOUND                Put license.key in
                                 app_segura/cliente/ folder

LICENSE INVALID — Wrong Machine  Client copied app to different PC
                                 Generate new license for their MAC

LICENSE EXPIRED                  Generate new license.key
                                 Send to client to replace old one

DISPLAY LIMIT EXCEEDED           Generate new license with higher
                                 MAX_DISPLAYS number

MySQL won't start                Open C:\xampp\xampp-control.exe
                                 Click Start on MySQL manually

Port 3000 in use                 Change PORT in dms-frontend/.env.local

Port 5004 in use                 Change PORT in backend/.env

npm install failed               Delete node_modules/ in backend/
                                 or dms-frontend/ then re-run START.bat

Database not seeded              Delete backend/.seeded
                                 Run START.bat again

TV app cannot connect            Note IP shown in START.bat output
                                 Set LOCAL_API_URL=http://THAT_IP:5004

Can't open phpMyAdmin            Only localhost can access it after
from another device              SECURE-DB.bat runs — this is correct

Forgot MySQL password            Run SECURE-DB.bat again to reset
```

---

## Part 7 — Files You Must NEVER Share with Client

```
app_segura/mi_computadora/generate-license.js  ← contains SECRET key
app_segura/mi_computadora/SECURE-DB.bat        ← contains DB commands
```

If client gets `generate-license.js` they can generate their own
license keys and remove all display limits.

---

## Part 8 — Your Checklist for Each New Client

```
Before delivery:
  □ Got client MAC address (from GET-MAC.bat)
  □ Ran generate-license.js with correct MAX_DISPLAYS
  □ license.key is in app_segura/cliente/
  □ Ran SECURE-DB.bat on client PC
  □ Tested START.bat works on client PC
  □ Browser opens at http://localhost:3000
  □ Login works with superadmin credentials
  □ Told client to change password
  □ Noted license expiry date in your calendar

After delivery:
  □ Saved license archive in mi_computadora/
    (file named license_ClientName_Date.key)
  □ Saved MySQL passwords somewhere safe
  □ Set calendar reminder 30 days before expiry
```

---

*DMS v1.0 — IOTtech Smart Products Pvt. Ltd.*
*Node.js 24 + Next.js + MySQL (XAMPP) + Mosquitto MQTT*
