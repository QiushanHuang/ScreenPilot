@echo off
setlocal EnableExtensions DisableDelayedExpansion
call "%~dp0Launcher.cmd" --prepare
set "SP_OUT=%TEMP%\ScreenPilot-diagnostics.txt"
(
 if defined SP_ZH (echo 屏幕管家本机诊断。只读检查，不发送显示器命令。) else (echo ScreenPilot local diagnostics. Read-only, no display commands sent.)
 reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v ScreenPilotBridge >nul 2>&1
 if errorlevel 1 (
  if defined SP_ZH (echo 未登记登录启动。) else (echo Startup not registered.)
 ) else (
  if defined SP_ZH (echo 已登记登录启动。) else (echo Startup registered.)
 )
 if defined SP_ZH (echo 切换时可能短暂出现第二个进程。) else (echo A second process may run briefly during a switch.)
 tasklist /fi "IMAGENAME eq ScreenPilotBridge.exe"
 if defined SP_ZH (echo 操作日志。分享前请检查网络地址和设备信息。) else (echo Event logs. Check addresses and device details before sharing.)
 type "%APPDATA%\ScreenPilotBridge\events-*.log"
) > "%SP_OUT%" 2>&1
call "%~dp0Launcher.cmd" --restore
notepad "%SP_OUT%"
