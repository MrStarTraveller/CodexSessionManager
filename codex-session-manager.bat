@echo off
setlocal
chcp 65001 >nul

set "PS_ARGS="
set "MODE_ARG="
if /i "%~1"=="--oneclick" set "PS_ARGS=-AutoCloseCodex"
if /i "%~1"=="--oneclick" set "MODE_ARG= --oneclick"

if /i "%~1"=="--elevated" goto after_elevate

net session >nul 2>nul
if not "%ERRORLEVEL%"=="0" (
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%ComSpec%' -ArgumentList '/c ""%~f0""%MODE_ARG% --elevated' -Verb RunAs"
    exit /b
)

:after_elevate
set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%codex-session-manager.ps1"
set "PS_HOST="

if not exist "%PS_SCRIPT%" (
    where pwsh >nul 2>nul
    if not errorlevel 1 (
        pwsh -NoLogo -NoProfile -EncodedCommand WwBDAG8AbgBzAG8AbABlAF0AOgA6AE8AdQB0AHAAdQB0AEUAbgBjAG8AZABpAG4AZwAgAD0AIABOAGUAdwAtAE8AYgBqAGUAYwB0ACAAUwB5AHMAdABlAG0ALgBUAGUAeAB0AC4AVQBUAEYAOABFAG4AYwBvAGQAaQBuAGcAKAAkAGYAYQBsAHMAZQApADsAIABXAHIAaQB0AGUALQBIAG8AcwB0ACAAJwAqZ35iMFI7ThqBLGcM//eLwGjlZ+52VV+HZfZOL2YmVIxbdGUCMCcAIAAtAEYAbwByAGUAZwByAG8AdQBuAGQAQwBvAGwAbwByACAAUgBlAGQAOwAgAFsAdgBvAGkAZABdACgAUgBlAGEAZAAtAEgAbwBzAHQAIAAnAAlj3lZmjy6VAJD6UScAKQA=
    ) else (
        powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -EncodedCommand WwBDAG8AbgBzAG8AbABlAF0AOgA6AE8AdQB0AHAAdQB0AEUAbgBjAG8AZABpAG4AZwAgAD0AIABOAGUAdwAtAE8AYgBqAGUAYwB0ACAAUwB5AHMAdABlAG0ALgBUAGUAeAB0AC4AVQBUAEYAOABFAG4AYwBvAGQAaQBuAGcAKAAkAGYAYQBsAHMAZQApADsAIABXAHIAaQB0AGUALQBIAG8AcwB0ACAAJwAqZ35iMFI7ThqBLGcM//eLwGjlZ+52VV+HZfZOL2YmVIxbdGUCMCcAIAAtAEYAbwByAGUAZwByAG8AdQBuAGQAQwBvAGwAbwByACAAUgBlAGQAOwAgAFsAdgBvAGkAZABdACgAUgBlAGEAZAAtAEgAbwBzAHQAIAAnAAlj3lZmjy6VAJD6UScAKQA=
    )
    exit /b 1
)

where pwsh >nul 2>nul
if not errorlevel 1 (
    set "PS_HOST=pwsh"
) else (
    set "PS_HOST=powershell.exe"
)

if /i "%PS_HOST%"=="pwsh" (
    pwsh -NoLogo -NoProfile -File "%PS_SCRIPT%" %PS_ARGS%
) else (
    powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %PS_ARGS%
)

set "EXIT_CODE=%ERRORLEVEL%"

if not "%EXIT_CODE%"=="0" (
    if /i "%PS_HOST%"=="pwsh" (
        pwsh -NoLogo -NoProfile -EncodedCommand WwBDAG8AbgBzAG8AbABlAF0AOgA6AE8AdQB0AHAAdQB0AEUAbgBjAG8AZABpAG4AZwAgAD0AIABOAGUAdwAtAE8AYgBqAGUAYwB0ACAAUwB5AHMAdABlAG0ALgBUAGUAeAB0AC4AVQBUAEYAOABFAG4AYwBvAGQAaQBuAGcAKAAkAGYAYQBsAHMAZQApADsAIABXAHIAaQB0AGUALQBIAG8AcwB0ACAAJwALeo9eAl84XgCQ+lEM//eL5WcLdwpOuWXhT29gAjAnACAALQBGAG8AcgBlAGcAcgBvAHUAbgBkAEMAbwBsAG8AcgAgAFIAZQBkADsAIABbAHYAbwBpAGQAXQAoAFIAZQBhAGQALQBIAG8AcwB0ACAAJwAJY95WZo8ulXNR7ZWXeuNTJwApAA==
    ) else (
        powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -EncodedCommand WwBDAG8AbgBzAG8AbABlAF0AOgA6AE8AdQB0AHAAdQB0AEUAbgBjAG8AZABpAG4AZwAgAD0AIABOAGUAdwAtAE8AYgBqAGUAYwB0ACAAUwB5AHMAdABlAG0ALgBUAGUAeAB0AC4AVQBUAEYAOABFAG4AYwBvAGQAaQBuAGcAKAAkAGYAYQBsAHMAZQApADsAIABXAHIAaQB0AGUALQBIAG8AcwB0ACAAJwALeo9eAl84XgCQ+lEM//eL5WcLdwpOuWXhT29gAjAnACAALQBGAG8AcgBlAGcAcgBvAHUAbgBkAEMAbwBsAG8AcgAgAFIAZQBkADsAIABbAHYAbwBpAGQAXQAoAFIAZQBhAGQALQBIAG8AcwB0ACAAJwAJY95WZo8ulXNR7ZWXeuNTJwApAA==
    )
)

exit /b %EXIT_CODE%
