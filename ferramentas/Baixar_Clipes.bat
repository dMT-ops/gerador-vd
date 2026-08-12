@echo off
chcp 65001 >nul 2>&1
title Downloader de Clipes - TikTok
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0baixar_clipes.ps1"
pause
