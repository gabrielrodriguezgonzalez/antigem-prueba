@echo off
chcp 65001 >nul
title AntiGem - Parar proxy VPN
cd /d "%~dp0"

if not exist "proxy-vpn.pid" (
  echo El proxy no esta corriendo.
  timeout /t 2 >nul
  exit /b 0
)

set /p PID=<"proxy-vpn.pid"
echo Parando el proxy (PID %PID%)...
taskkill /PID %PID% /F >nul 2>&1
del "proxy-vpn.pid" >nul 2>&1
echo Listo.
timeout /t 2 >nul
