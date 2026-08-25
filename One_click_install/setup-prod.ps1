# DMS Production Mode
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ROOT     = (Get-Item "$PSScriptRoot\..").FullName
$BACKEND  = "$ROOT\backend"
$FRONTEND = "$ROOT\dms-frontend"

function Kill-Port($port) {
    $lines = netstat -ano | Select-String ":$port "
    foreach ($line in $lines) {
        $pid2 = ($line -split "\s+")[-1]
        if ($pid2 -match "^\d+$" -and [int]$pid2 -gt 0) {
            Stop-Process -Id ([int]$pid2) -Force -ErrorAction SilentlyContinue
        }
    }
}

Write-Host ""
Write-Host "================================================" -ForegroundColor Blue
Write-Host "  DMS - Production Mode" -ForegroundColor Blue
Write-Host "================================================" -ForegroundColor Blue
Write-Host ""

# Admin
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (!$isAdmin) { Write-Host "[ERROR] Run as Administrator" -ForegroundColor Red; Read-Host; exit 1 }
Write-Host "[OK] Administrator" -ForegroundColor Green

# Node check
try { node --version | Out-Null }
catch { Write-Host "[ERROR] Node.js not found. Run START.bat first." -ForegroundColor Red; Read-Host; exit 1 }

# MySQL
Write-Host "Starting MySQL..." -NoNewline
foreach ($svc in @("MYSQL80","mysql80","MySQL","mysql")) {
    $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
    if ($s) {
        if ($s.Status -ne "Running") { Start-Service $svc -ErrorAction SilentlyContinue | Out-Null; Start-Sleep 3 }
        break
    }
}
$ping = & "C:\xampp\mysql\bin\mysqladmin.exe" -u root ping 2>$null
if ($ping -notmatch "alive") {
    Start-Process "C:\xampp\mysql\bin\mysqld.exe" -ArgumentList "--defaults-file=C:\xampp\mysql\bin\my.ini" -WindowStyle Hidden
    Start-Sleep 4
}
Write-Host " OK" -ForegroundColor Green

# Apache
foreach ($svc in @("Apache2.4","apache2.4","Apache","apache")) {
    $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
    if ($s) { Start-Service $svc -ErrorAction SilentlyContinue; break }
}
Write-Host "phpMyAdmin: http://localhost/phpmyadmin" -ForegroundColor Gray

# Mosquitto
Write-Host "Starting Mosquitto..." -NoNewline
$env:Path += ";C:\Program Files\Mosquitto"
$mqttConf = "C:\Program Files\Mosquitto\mosquitto-dms.conf"
if (!(Test-Path $mqttConf)) {
    $t = "listener 1883 0.0.0.0`r`nprotocol mqtt`r`nallow_anonymous true`r`n`r`nlistener 9001 0.0.0.0`r`nprotocol websockets`r`nallow_anonymous true`r`n"
    [System.IO.File]::WriteAllText($mqttConf, $t, [System.Text.Encoding]::ASCII)
}
Stop-Process -Name mosquitto -Force -ErrorAction SilentlyContinue
Start-Sleep 1
$mqSvc = Get-Service -Name mosquitto -ErrorAction SilentlyContinue
if ($mqSvc) { Start-Service mosquitto -ErrorAction SilentlyContinue }
else { Start-Process "C:\Program Files\Mosquitto\mosquitto.exe" -ArgumentList "-c `"$mqttConf`"" -WindowStyle Hidden }
Start-Sleep 2
Write-Host " OK (TCP:1883 WS:9001)" -ForegroundColor Green

# IP
$localIP = "localhost"
try {
    $ip = (Get-NetIPAddress -AddressFamily IPv4 |
        Where-Object { $_.IPAddress -notmatch "^127\." -and $_.IPAddress -notmatch "^169\.254\." -and $_.IPAddress -notmatch "^172\." } |
        Select-Object -First 1).IPAddress
    if ($ip) { $localIP = $ip }
} catch { }

# Kill old processes
Write-Host "Clearing ports 3000 and 5004..."
Kill-Port 3000
Kill-Port 5004
Start-Sleep 1

# Build frontend if needed
$needsBuild = !(Test-Path "$FRONTEND\.next\BUILD_ID")
if ($needsBuild) {
    Write-Host "Building frontend for production (~3 min)..." -ForegroundColor Yellow
    Set-Location $FRONTEND
    npm run build
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[WARN] Build failed, using dev mode instead" -ForegroundColor Yellow
        $useDev = $true
    } else {
        Write-Host "[OK] Frontend built" -ForegroundColor Green
        $useDev = $false
    }
} else {
    Write-Host "[OK] Frontend already built" -ForegroundColor Green
    $useDev = $false
}

Start-Job -ScriptBlock { Start-Sleep 8; Start-Process "http://localhost:3000" } | Out-Null

Write-Host ""
Write-Host "================================================" -ForegroundColor Green
Write-Host "  PRODUCTION SERVER RUNNING" -ForegroundColor Green
Write-Host "  http://localhost:3000" -ForegroundColor White
Write-Host "  http://${localIP}:3000" -ForegroundColor White
Write-Host "================================================" -ForegroundColor Green
Write-Host ""

# Launch backend
$backendCmd = "/k title DMS Backend :5004 && color 0B && cd /d `"$BACKEND`" && node server.js"
Start-Process "cmd.exe" -ArgumentList $backendCmd
Start-Sleep 2

# Launch frontend
if ($useDev) {
    $frontendCmd = "/k title DMS Frontend DEV :3000 && color 0E && cd /d `"$FRONTEND`" && npm run dev"
} else {
    $frontendCmd = "/k title DMS Frontend PROD :3000 && color 0E && cd /d `"$FRONTEND`" && npm start"
}
Start-Process "cmd.exe" -ArgumentList $frontendCmd

Write-Host "Servers launched. Browser opening in 8 seconds..." -ForegroundColor Cyan
Write-Host ""
Read-Host "Press Enter to close"
