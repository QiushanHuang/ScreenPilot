@echo off
setlocal EnableExtensions DisableDelayedExpansion
call "%~dp0Launcher.cmd" --setup
exit /b %errorlevel%
