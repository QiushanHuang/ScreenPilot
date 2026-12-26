@echo off
setlocal EnableExtensions DisableDelayedExpansion
call "%~dp0Launcher.cmd" --local
exit /b %errorlevel%
