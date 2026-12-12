@echo off
chcp 65001 >nul
title AntiGem - Comprobar proxy y PIA
cd /d "%~dp0"

echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Comprobar-PIA-Proxy.ps1" %*

echo.
echo Pulsa una tecla para cerrar.
pause >nul
