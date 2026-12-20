@echo off
rem Attach the STM32 board (ST-Link + USB-serial adapter) to WSL and keep it attached.
rem Run once from an admin PowerShell:  .\board-auto.bat
rem It opens two windows that re-attach a device whenever it reconnects
rem (after st-flash resets the board, or after a replug), so you can flash
rem again and again. Close those two windows to stop.
rem
rem Devices are found by hardware id, not bus id, so it works on any USB port.

rem the two windows run this same file with "loop <hardware id>"
if "%1"=="loop" goto loop

set STLINK=0483:374b
set SERIAL=067b:2303

rem make sure WSL is running, otherwise attach --wsl fails
wsl -e true

rem share the devices with WSL (needs admin; harmless if already shared)
usbipd bind --hardware-id %STLINK% 2>nul
usbipd bind --hardware-id %SERIAL% 2>nul

rem drop any old, stale attachment
usbipd detach --hardware-id %STLINK% 2>nul
usbipd detach --hardware-id %SERIAL% 2>nul

rem one window per device, each running the retry loop below
start "ST-Link auto-attach" cmd /k ""%~f0" loop %STLINK%"
start "Serial auto-attach" cmd /k ""%~f0" loop %SERIAL%"

rem give it a moment, then show the result
timeout /t 5 /nobreak >nul
usbipd list
goto :eof

:loop
rem After a detach (or a reset) the device disappears from Windows for a moment.
rem If attach runs right then it fails with "No devices found", so keep retrying.
rem Once it succeeds, --auto-attach keeps it attached until this window is closed.
:again
usbipd attach --wsl --hardware-id %2 --auto-attach
echo attach for %2 stopped, retrying in 2 seconds (close this window to stop)
timeout /t 2 /nobreak >nul
goto again
