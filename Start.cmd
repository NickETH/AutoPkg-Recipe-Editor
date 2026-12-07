@echo off
rem Starts the AutoPkg Recipe Editor. Optional: a recipe as parameter (or drag & drop it onto this file).
if "%~1"=="" (
  start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0AutoPkgRecipeEditor.ps1"
) else (
  start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0AutoPkgRecipeEditor.ps1" -RecipePath "%~f1"
)
