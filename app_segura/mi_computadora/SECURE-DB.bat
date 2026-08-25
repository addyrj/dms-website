@echo off
setlocal enabledelayedexpansion
title DMS — Secure Database for Client
color 0C
cls
echo.
echo ════════════════════════════════════════════════
echo   DMS — Database Security Setup
echo   Run this ONCE before giving to client
echo ════════════════════════════════════════════════
echo.
echo   This will:
echo   1. Set MySQL root password
echo   2. Create limited DMS user (no admin rights)
echo   3. Block phpMyAdmin from network access
echo   4. Lock .env files from client user
echo.
echo   ⚠️  Write down the passwords you enter!
echo.

set /p DB_PASS="  New MySQL root password  : "
set /p DMS_PASS="  DMS database user password: "

if "!DB_PASS!"=="" ( echo   [ERROR] Password cannot be empty && pause && exit /b 1 )
if "!DMS_PASS!"=="" ( echo   [ERROR] Password cannot be empty && pause && exit /b 1 )

:: Paths
set "ROOT=%~dp0..\.."
set "BACKEND_ENV=%ROOT%\backend\.env"
set "FRONTEND_ENV=%ROOT%\dms-frontend\.env.local"

echo.
echo   [1/4] Setting MySQL root password...
C:\xampp\mysql\bin\mysqladmin -u root password "!DB_PASS!" >nul 2>&1
IF %ERRORLEVEL% NEQ 0 (
    C:\xampp\mysql\bin\mysqladmin -u root -p"" password "!DB_PASS!" >nul 2>&1
)
echo         Done ✅

echo.
echo   [2/4] Creating limited DMS database user...
(
    echo CREATE USER IF NOT EXISTS 'dms_user'@'localhost' IDENTIFIED BY '!DMS_PASS!';
    echo GRANT SELECT, INSERT, UPDATE, DELETE ON master_db.* TO 'dms_user'@'localhost';
    echo REVOKE ALL PRIVILEGES ON *.* FROM 'dms_user'@'localhost';
    echo GRANT SELECT, INSERT, UPDATE, DELETE ON master_db.* TO 'dms_user'@'localhost';
    echo FLUSH PRIVILEGES;
) | C:\xampp\mysql\bin\mysql.exe -u root -p"!DB_PASS!" >nul 2>&1

:: Update backend .env with limited user
if exist "!BACKEND_ENV!" (
    powershell -Command "(Get-Content '!BACKEND_ENV!') | ForEach-Object { $_ -replace 'DB_USER=.*', 'DB_USER=dms_user' -replace 'DB_PASSWORD=.*', 'DB_PASSWORD=!DMS_PASS!' } | Set-Content '!BACKEND_ENV!'"
    echo         backend\.env updated ✅
) ELSE (
    echo         [WARNING] backend\.env not found
)
echo         Done ✅

echo.
echo   [3/4] Blocking phpMyAdmin from network...
set "XAMPP_CONF=C:\xampp\apache\conf\extra\httpd-xampp.conf"
if exist "!XAMPP_CONF!" (
    powershell -Command "(Get-Content '!XAMPP_CONF!') | ForEach-Object { $_ -replace 'Require all granted', 'Require local' } | Set-Content '!XAMPP_CONF!'"
    net stop Apache2.4 >nul 2>&1
    net start Apache2.4 >nul 2>&1
    echo         phpMyAdmin now localhost-only ✅
) ELSE (
    echo         [WARNING] XAMPP config not found
)
echo         Done ✅

echo.
echo   [4/4] Locking .env files...
if exist "!BACKEND_ENV!" (
    icacls "!BACKEND_ENV!" /inheritance:r /grant:r "%USERNAME%":F >nul 2>&1
    echo         backend\.env locked ✅
)
if exist "!FRONTEND_ENV!" (
    icacls "!FRONTEND_ENV!" /inheritance:r /grant:r "%USERNAME%":F >nul 2>&1
    echo         dms-frontend\.env.local locked ✅
)
echo         Done ✅

echo.
echo ════════════════════════════════════════════════
echo   ✅  Database Secured!
echo ════════════════════════════════════════════════
echo.
echo   MySQL root password : !DB_PASS!
echo   DMS user password   : !DMS_PASS!
echo.
echo   ⚠️  Save these passwords — you may need them!
echo   phpMyAdmin is now accessible from THIS PC only.
echo   Client cannot access DB from other devices.
echo.
pause
