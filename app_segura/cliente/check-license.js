// check-license.js
// Lives at: dms/app_segura/cliente/check-license.js
// Auto-runs inside START.bat — validates license before app starts

import crypto from 'crypto';
import fs from 'fs';
import { execSync } from 'child_process';
import path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

// ── MUST MATCH generate-license.js exactly ───────────────
const SECRET = 'DMS_IOTTECH_SALT_2024_PRIVATE_KEEP_SAFE';

// license.key sits next to this file in app_segura/cliente/
const LICENSE_FILE = path.join(__dirname, 'license.key');

// backend/.env is at dms/backend/.env
// __dirname = dms/app_segura/cliente/
// so go up 2 levels: ../.. = dms/
const DB_ENV_FILE = path.join(__dirname, '..', '..', 'backend', '.env');

// ── Helper: parse .env file ───────────────────────────────
const readEnv = (file) => {
  if (!fs.existsSync(file)) return {};
  return Object.fromEntries(
    fs.readFileSync(file, 'utf8').split('\n')
      .filter(l => l.includes('=') && !l.startsWith('#') && l.trim())
      .map(l => { const [k, ...v] = l.split('='); return [k.trim(), v.join('=').trim()]; })
  );
};

// ── Helper: get display count from DB ────────────────────
const getDisplayCount = () => {
  try {
    const env  = readEnv(DB_ENV_FILE);
    const host = env.DB_HOST || 'localhost';
    const port = env.DB_PORT || '3306';
    const user = env.DB_USER || 'root';
    const pass = env.DB_PASSWORD || '';
    const db   = env.DB_NAME || 'master_db';
    const passArg = pass ? `-p${pass}` : '';
    const cmd = `C:\\xampp\\mysql\\bin\\mysql.exe -h${host} -P${port} -u${user} ${passArg} -s -N -e "SELECT COUNT(*) FROM displays WHERE is_active=1;" ${db}`;
    const result = execSync(cmd, { encoding: 'utf8', timeout: 5000 }).trim();
    return parseInt(result) || 0;
  } catch {
    return -1; // DB not ready — skip display check
  }
};

// ── Helper: get MAC address of this PC ───────────────────
const getMAC = () => {
  try {
    const out = execSync('getmac /fo list', { encoding: 'utf8', timeout: 5000 });
    const match = out.match(/Physical Address[:\s]+([A-Fa-f0-9]{2}[-][A-Fa-f0-9]{2}[-][A-Fa-f0-9]{2}[-][A-Fa-f0-9]{2}[-][A-Fa-f0-9]{2}[-][A-Fa-f0-9]{2})/);
    if (match) return match[1].toUpperCase();
    return null;
  } catch { return null; }
};

// ─────────────────────────────────────────────────────────
// MAIN LICENSE CHECKS
// ─────────────────────────────────────────────────────────
console.log('');

// 1. License file exists?
if (!fs.existsSync(LICENSE_FILE)) {
  console.error('  ❌  LICENSE NOT FOUND');
  console.error('      Place license.key in app_segura/cliente/ folder.');
  console.error('      Contact: IOTtech Smart Products Pvt. Ltd.');
  console.error('');
  process.exit(1);
}

// 2. Read and parse license file
const lines = fs.readFileSync(LICENSE_FILE, 'utf8').trim().split('\n');
const lic = {};
lines.forEach(l => {
  const eq = l.indexOf('=');
  if (eq > -1) lic[l.substring(0, eq).trim()] = l.substring(eq + 1).trim();
});

const { CLIENT, MAC, MAX_DISPLAYS, EXPIRY, KEY } = lic;

if (!CLIENT || !MAC || !MAX_DISPLAYS || !EXPIRY || !KEY) {
  console.error('  ❌  LICENSE FILE CORRUPTED');
  console.error('      Contact: IOTtech Smart Products Pvt. Ltd.');
  console.error('');
  process.exit(1);
}

// 3. Check MAC address matches this PC
const realMAC = getMAC();
if (!realMAC) {
  console.error('  ❌  Cannot read MAC address.');
  console.error('      Contact: IOTtech Smart Products Pvt. Ltd.');
  console.error('');
  process.exit(1);
}
if (realMAC !== MAC) {
  console.error('  ❌  LICENSE INVALID — Wrong Machine');
  console.error(`      Licensed for : ${MAC}`);
  console.error(`      This machine : ${realMAC}`);
  console.error('      Contact: IOTtech Smart Products Pvt. Ltd.');
  console.error('');
  process.exit(1);
}

// 4. Check expiry date
const today = new Date().toISOString().split('T')[0];
if (today > EXPIRY) {
  console.error('  ❌  LICENSE EXPIRED');
  console.error(`      Expired on : ${EXPIRY}`);
  console.error('      Contact IOTtech to renew your license.');
  console.error('');
  process.exit(1);
}

// 5. Verify key hash (tamper detection)
const expectedKey = crypto
  .createHmac('sha256', SECRET)
  .update(`${MAC}|${EXPIRY}|${MAX_DISPLAYS}|${SECRET}`)
  .digest('hex')
  .toUpperCase()
  .substring(0, 32)
  .match(/.{1,8}/g).join('-');

if (expectedKey !== KEY) {
  console.error('  ❌  LICENSE TAMPERED — Key is invalid');
  console.error('      Contact: IOTtech Smart Products Pvt. Ltd.');
  console.error('');
  process.exit(1);
}

// 6. Check display limit (only if DB is ready)
const displayCount = getDisplayCount();
if (displayCount >= 0 && displayCount > parseInt(MAX_DISPLAYS)) {
  console.error(`  ❌  DISPLAY LIMIT EXCEEDED`);
  console.error(`      Licensed for : ${MAX_DISPLAYS} displays`);
  console.error(`      Currently    : ${displayCount} displays active`);
  console.error('      Contact IOTtech to upgrade your license.');
  console.error('');
  process.exit(1);
}

// ── ALL CHECKS PASSED ─────────────────────────────────────
const daysLeft    = Math.ceil((new Date(EXPIRY) - new Date()) / 86400000);
const displayInfo = displayCount >= 0
  ? `${displayCount} used / ${MAX_DISPLAYS} allowed`
  : `max ${MAX_DISPLAYS} allowed`;

console.log(`  ✅  License Valid`);
console.log(`      Client   : ${CLIENT}`);
console.log(`      Expires  : ${EXPIRY} (${daysLeft} days left)`);
console.log(`      Displays : ${displayInfo}`);
console.log('');
process.exit(0);
