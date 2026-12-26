@echo off
rem The calling wrapper uses setlocal. Restore the console code page on every exit.
if "%~1"=="--restore" goto restore
if not "%~1"=="--prepare" setlocal EnableExtensions DisableDelayedExpansion
set "SP_ORIGINAL_CP="
for /f "tokens=2 delims=:" %%A in ('chcp') do set "SP_ORIGINAL_CP=%%A"
if defined SP_ORIGINAL_CP chcp 65001 >nul
set "SP_ZH="
set "SP_LANGUAGE_FILE=%APPDATA%\ScreenPilotBridge\language.txt"
if not exist "%SP_LANGUAGE_FILE%" goto system
findstr /l /x /c:"zh-Hans" "%SP_LANGUAGE_FILE%" >nul 2>&1
if not errorlevel 1 goto chinese
findstr /l /x /c:"en" "%SP_LANGUAGE_FILE%" >nul 2>&1
if not errorlevel 1 goto ready
:system
powershell.exe -NoProfile -NonInteractive -Command "if ([Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'zh') { exit 7 }" >nul 2>&1
if not "%errorlevel%"=="7" goto ready
:chinese
set "SP_ZH=1"
:ready
if "%~1"=="--prepare" exit /b 0
set "SP_APP=%LOCALAPPDATA%\ScreenPilotBridge\ScreenPilotBridge.exe"
if not exist "%SP_APP%" goto missing
if "%~1"=="--local" goto local
if "%~1"=="--setup" goto setup
if "%~1"=="--enable-startup" goto enable
if "%~1"=="--disable-startup" goto disable
if "%~1"=="--pairing" goto pairing
start "" "%SP_APP%" --gui
goto restore
:local
start "" "%SP_APP%" --local
goto restore
:setup
start "" "%SP_APP%" --setup
goto restore
:enable
"%SP_APP%" --enable-startup
if errorlevel 1 goto failed
if defined SP_ZH (echo 已为当前账户启用登录启动。) else (echo ScreenPilot will start at sign-in for this account.)
goto wait
:disable
"%SP_APP%" --disable-startup
if errorlevel 1 goto failed
if defined SP_ZH (echo 已为当前账户取消登录启动。) else (echo ScreenPilot will no longer start at sign-in for this account.)
goto wait
:pairing
if defined SP_ZH (echo 请勿分享配对码。也可以在“配对与设置”中复制。) else (echo Keep the code private. You can also copy it in Pairing and settings.)
"%SP_APP%" --pairing 2>&1 | more
goto wait
:missing
if defined SP_ZH (echo 尚未安装。请先在完整包中运行 ScreenPilotBridge.exe 并安装到本机。) else (echo Run ScreenPilotBridge.exe from the full package and install it on this PC first.)
goto error
:failed
if defined SP_ZH (echo 操作失败。请检查账户权限和配置。) else (echo The operation failed. Check account access and settings.)
:error
pause
call :restore
exit /b 1
:wait
pause
:restore
if defined SP_ORIGINAL_CP chcp %SP_ORIGINAL_CP% >nul
exit /b 0
