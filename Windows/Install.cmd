@echo off
setlocal
set "dest=%LOCALAPPDATA%\Programs\DeskPilot"
if not exist "%dest%" mkdir "%dest%" || goto fail
for %%F in (DeskPilot.exe DeskPilotLink.exe ThirdPartyNotices.txt) do (
  copy /Y "%~dp0%%F" "%dest%\%%F" >nul || goto fail
)
start "" "%dest%\DeskPilot.exe"
exit /b 0
:fail
echo Install failed. Extract the complete ZIP and quit existing DeskPilot instances before retrying.
pause
exit /b 1
