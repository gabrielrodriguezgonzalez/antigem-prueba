@echo off
chcp 65001 >nul
title AntiGem - Proxy VPN
cd /d "%~dp0"

echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Proxy-VPN.ps1" %*

echo.
echo La ventana se puede cerrar.
pause
