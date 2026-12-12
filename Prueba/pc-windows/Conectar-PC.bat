@echo off
title AntiGem PC Connector
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Conectar-PC.ps1" %*
