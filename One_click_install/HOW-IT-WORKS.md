# DMS Digital Signage — Setup Guide
## IOTtech Smart Products Pvt. Ltd.

---

## Folder Structure

```
dms/
├── One_click_install/
│   ├── START.bat          ← Double-click to install + run
│   ├── START-PROD.bat     ← Production mode (faster)
│   ├── STOP.bat           ← Stop all services
│   ├── HOW-IT-WORKS.md   ← This file
│   └── logs/              ← Auto-created, install logs here
│
├── app_segura/
│   ├── cliente/           ← Copy to client PC
│   │   ├── check-license.js
│   │   ├── license.key    ← YOU generate per client
│   │   └── GET-MAC.bat    ← Client runs to get MAC
│   └── mi_computadora/    ← YOUR machine only, never send
│       └── generate-license.js
│
├── backend/               ← Node.js API (port 5004)
│   ├── server.js
│   ├── .env               ← Auto-created by START.bat
│   └── .seeded            ← Auto-created after first run
│
└── dms-frontend/          ← Next.js UI (port 3000)
    └── .env.local         ← Auto-created by START.bat
```

---

## First-Time Client Setup

```
1. Client runs GET-MAC.bat → sends you their MAC address

2. You run on YOUR machine:
   cd dms/app_segura/mi_computadora
   node generate-license.js
   → Enter MAC, client name, max displays, expiry days
   → Creates license_ClientName.key

3. Rename to license.key
   Place in: dms/app_segura/cliente/

4. Copy full dms/ folder to client PC via USB/drive

5. Client right-clicks START.bat → Run as Administrator

6. First run takes 5-10 mins (downloads + installs):
   ✅ Node.js 20 LTS
   ✅ XAMPP (MySQL)
   ✅ Mosquitto MQTT
   ✅ All npm packages
   ✅ Database tables + admin user
   ✅ Opens browser at http://localhost:3000
```

---

## What START.bat Does (Step by Step)

```
[0/7] License check     → Blocks if invalid or expired
[1/7] Node.js           → Installs v20 LTS if missing
[2/7] XAMPP/MySQL       → Installs if missing, starts MySQL
[3/7] Mosquitto         → Installs if missing, starts MQTT
[4/7] Config files      → Creates .env if missing
[5/7] npm packages      → Installs backend + frontend (first time only)
[6/7] Database          → Seeds tables + superadmin (first time only)
[7/7] Launch            → Starts backend (5004) + frontend (3000)
```

---

## Services and Ports

```
Admin Panel   → http://localhost:3000
Backend API   → http://localhost:5004
phpMyAdmin    → http://localhost/phpmyadmin
MQTT TCP      → mqtt://localhost:1883
MQTT WS       → ws://localhost:9001
```

---

## TV App Settings (React Native)

Find your PC's IP in the START.bat output, then in the TV app .env:
```
LOCAL_API_URL=http://YOUR_PC_IP:5004
LOCAL_MQTT_HOST=YOUR_PC_IP
LOCAL_MQTT_PORT=9001
```

---

## Troubleshooting

**MySQL not starting**
→ Open XAMPP Control Panel (C:\xampp\xampp-control.exe)
→ Click START next to MySQL

**Port already in use**
→ Run STOP.bat first, then START.bat again

**MQTT WebSocket failing**
→ Check C:\Program Files\Mosquitto\mosquitto-dms.conf exists
→ Run STOP.bat then START.bat

**Check install log**
→ Open One_click_install\logs\ folder
→ Latest .log file has full details

**npm install fails**
→ Delete backend\node_modules and dms-frontend\node_modules
→ Run START.bat again

---

## Security Layers

```
MAC lock      → App only runs on licensed PC
Expiry        → App stops after license period
Display limit → Cannot exceed licensed display count
Hash verify   → Client cannot edit license.key
DB locked     → Client cannot access DB directly
```
