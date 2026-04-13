@echo off
title Driver Loader
echo Starting Driver Loader...
powershell.exe -ExecutionPolicy Bypass -File "%~dp0DriverLoader.ps1"
