@echo off
setlocal

for %%I in ("%~dp0..") do set "AVIM_REPO=%%~fI"
for %%I in ("%AVIM_REPO%\..") do set "AVIM_PARENT=%%~fI"
for %%I in ("%AVIM_REPO%") do set "AVIM_DIRNAME=%%~nxI"

set "TARGET_APPNAME=%NVIM_APPNAME%"
if not defined TARGET_APPNAME set "TARGET_APPNAME=%AVIM_DIRNAME%"

set "CFG_BASE=%XDG_CONFIG_HOME%"
if not defined CFG_BASE set "CFG_BASE=%LOCALAPPDATA%"

set "EXISTING_TARGET="
if exist "%CFG_BASE%\%TARGET_APPNAME%\init.lua" (
  for %%I in ("%CFG_BASE%\%TARGET_APPNAME%") do set "EXISTING_TARGET=%%~fI"
)

if /I "%EXISTING_TARGET%"=="%AVIM_REPO%" (
  set "NVIM_APPNAME=%TARGET_APPNAME%"
) else (
  set "XDG_CONFIG_HOME=%AVIM_PARENT%"
  set "NVIM_APPNAME=%AVIM_DIRNAME%"
  if /I "%AVIM_DIRNAME%"=="nvim" (
    echo aVim notice: repo directory is named "nvim"; rename it ^(e.g. "aVim"^) to isolate data/state dirs. 1>&2
  )
)

nvim %*
endlocal
