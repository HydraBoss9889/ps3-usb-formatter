@echo off
setlocal
set "SCRIPT=%~dp0PS3_USB_Formatter.ps1"

if not exist "%SCRIPT%" (
    echo No se encontro PS3_USB_Formatter.ps1 en esta carpeta.
    pause
    exit /b 1
)

start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%SCRIPT%"
endlocal
