@echo off
setlocal EnableExtensions

set "PROJECT_DIR=%~dp0"

if defined GODOT_EXE (
  if exist "%GODOT_EXE%" goto :RUN
)

for %%F in ("%PROJECT_DIR%Godot*.exe") do (
  set "GODOT_EXE=%%~fF"
  goto :RUN
)

for %%F in ("%PROJECT_DIR%godot*.exe") do (
  set "GODOT_EXE=%%~fF"
  goto :RUN
)

if exist "C:\Program Files\Godot\Godot.exe" (
  set "GODOT_EXE=C:\Program Files\Godot\Godot.exe"
  goto :RUN
)

if exist "C:\Program Files\Godot Engine\Godot.exe" (
  set "GODOT_EXE=C:\Program Files\Godot Engine\Godot.exe"
  goto :RUN
)

if exist "C:\Program Files\Godot\Godot_v4.2-stable_win64.exe" (
  set "GODOT_EXE=C:\Program Files\Godot\Godot_v4.2-stable_win64.exe"
  goto :RUN
)

echo.
echo ما لقيت Godot.exe على جهازك.
echo 1) نزّل Godot 4.2+ (Standard) لو ما هو مثبت.
echo 2) بعد التحميل: حط ملف Godot.exe داخل هذا المجلد، او عيّن متغير GODOT_EXE لمساره.
echo.
echo مثال:
echo setx GODOT_EXE "C:\Path\To\Godot.exe"
echo.
pause
exit /b 1

:RUN
echo تشغيل المشروع...
"%GODOT_EXE%" --path "%PROJECT_DIR%"
if errorlevel 1 (
  echo.
  echo فشل التشغيل. تاكد ان Godot 4.2+ وان المسار صحيح.
  pause
  exit /b 1
)

exit /b 0
