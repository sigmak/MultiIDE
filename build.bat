@echo off
rem MultiIDE build script (Free Pascal). Run from this folder.
rem   build.bat        -> release build (small exe)
rem   build.bat debug  -> debug build (symbols kept)
if not exist obj mkdir obj
if /I "%1"=="debug" (
  fpc -g -FUobj MultiIDE.pas
) else (
  fpc -O2 -Xs -XX -CX -FUobj MultiIDE.pas
)
if errorlevel 1 (
  echo.
  echo *** BUILD FAILED ***
  pause
  exit /b 1
)
echo.
echo Done: MultiIDE.exe   (put Scintilla.dll next to it - see README.md)
