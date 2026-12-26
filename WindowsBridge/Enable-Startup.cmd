@echo off
setlocal EnableExtensions DisableDelayedExpansion
call "%~dp0Launcher.cmd" --enable-startup
exit /b %errorlevel%
