@echo off
chcp 65001 >nul
title AntiGem - Desactivar Split Tunnel de PIA
cd /d "%~dp0"

rem piactl necesita permisos de administrador para aplicar ajustes.
net session >nul 2>&1
if errorlevel 1 (
  echo Pidiendo permisos de administrador...
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%*' -Verb RunAs"
  exit /b
)

echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0PIA-SplitTunnel.ps1" %*

echo.
echo Pulsa una tecla para cerrar.
pause >nul
