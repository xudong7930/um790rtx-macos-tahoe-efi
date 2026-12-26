@echo off
cd /d "%~dp0"
title UM790 EFI Restore

net session >nul 2>&1
if %errorLevel% neq 0 (
    echo Requesting administrator privileges...
    powershell -NoProfile -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0restore-efi.ps1"
if errorlevel 1 pause
