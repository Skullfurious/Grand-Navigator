@echo off
rem Double-click to run full-deploy.ps1. Switches such as -DryRun or -Clean are passed on.
rem -NoProfile: skip your PowerShell profile. -ExecutionPolicy Bypass: allow this unsigned script, this run only.
rem %~dp0 is the folder of this file.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0full-deploy.ps1" %*
rem keeps the window open so the result can be read
pause
