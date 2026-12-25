@echo off
setlocal

for %%I in ("%~dp0..") do set "AVIM_REPO=%%~fI"
for %%I in ("%AVIM_REPO%\..") do set "AVIM_PARENT=%%~fI"
for %%I in ("%AVIM_REPO%") do set "AVIM_DIRNAME=%%~nxI"

if not defined NVIM_APPNAME set "NVIM_APPNAME=%AVIM_DIRNAME%"

if defined XDG_CONFIG_HOME (
  if not exist "%XDG_CONFIG_HOME%\%NVIM_APPNAME%\init.lua" (
    set "XDG_CONFIG_HOME=%AVIM_PARENT%"
  )
) else (
  if not exist "%LOCALAPPDATA%\%NVIM_APPNAME%\init.lua" (
    set "XDG_CONFIG_HOME=%AVIM_PARENT%"
  )
)

nvim %*
endlocal
