@echo off
title Build DriverLoader.exe
echo.
echo ========================================
echo   Building DriverLoader.exe
echo ========================================
echo.

cd /d "%~dp0"

echo [1/2] Installing ps2exe module...
powershell.exe -ExecutionPolicy Bypass -Command "if (-not (Get-Module -ListAvailable -Name ps2exe)) { Install-Module ps2exe -Force -Scope CurrentUser }"

echo.
echo [2/2] Converting to .exe...
powershell.exe -ExecutionPolicy Bypass -Command "Invoke-PS2EXE -InputFile '%~dp0DriverLoader.ps1' -OutputFile '%~dp0DriverLoader.exe' -RequireAdmin -NoConsole -Title 'Driver Loader' -Description 'Windows kernel driver manager' -Company 'm-serafim' -Version '1.0.0'"

echo.
if exist "%~dp0DriverLoader.exe" (
    echo ========================================
    echo   Done! DriverLoader.exe created.
    for %%A in ("%~dp0DriverLoader.exe") do echo   Size: %%~zA bytes
    echo ========================================
) else (
    echo ERROR: Build failed.
)
echo.
pause
