@echo off
chcp 65001 >nul 2>&1
title Pipeline de Projeto - TikTok
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0pipeline_projeto.ps1"
pause
