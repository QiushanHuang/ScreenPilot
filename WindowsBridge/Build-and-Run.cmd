@echo off
setlocal EnableExtensions DisableDelayedExpansion
call "%~dp0Launcher.cmd" --prepare
cd /d "%~dp0"
set "SP_CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%SP_CSC%" set "SP_CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%SP_CSC%" (
 if defined SP_ZH (echo 找不到 .NET Framework 编译器，未安装任何程序。) else (echo .NET Framework compiler not found. Nothing was installed.)
 goto failed
)
tasklist /fi "IMAGENAME eq ScreenPilotBridge.exe" | find /i "ScreenPilotBridge.exe" >nul
if not errorlevel 1 (
 if defined SP_ZH (echo 请先从系统托盘退出旧版屏幕管家，再更新。) else (echo Quit ScreenPilot from the system tray before updating.)
 goto failed
)
set "SP_DIR=%LOCALAPPDATA%\ScreenPilotBridge"
if not exist "%SP_DIR%" mkdir "%SP_DIR%"
"%SP_CSC%" /nologo /target:winexe /win32icon:"%~dp0ScreenPilot.ico" /resource:"%~dp0ScreenPilot.ico",ScreenPilot.ico /resource:"%~dp0ThirdPartyNotices.txt",ScreenPilot.ThirdPartyNotices.txt /codepage:65001 /reference:System.Security.dll /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /out:"%SP_DIR%\ScreenPilotBridge.exe" "%~dp0ScreenPilotBridge.cs" "%~dp0Localization.cs" "%~dp0LocalControlPanel.cs" "%~dp0DesktopSetup.cs" "%~dp0AboutPanel.cs"
if errorlevel 1 (
 if defined SP_ZH (echo 构建失败。请从托盘退出旧版本并检查编译器输出。) else (echo Build failed. Quit the app from the tray and check the compiler output.)
 goto failed
)
"%SP_DIR%\ScreenPilotBridge.exe" --self-test
if errorlevel 1 (
 if defined SP_ZH (echo 自检失败，程序不会启动。) else (echo Self-tests failed. The app will not start.)
 goto failed
)
start "" "%SP_DIR%\ScreenPilotBridge.exe" --gui
call "%~dp0Launcher.cmd" --restore
exit /b 0
:failed
pause
call "%~dp0Launcher.cmd" --restore
exit /b 1
