@echo off
setlocal EnableDelayedExpansion
cd /d "%~dp0"

title Compile Godot with Tracy

echo ============================================
echo      Compile Godot (Tracy Profiler Build)
echo ============================================
echo.

:: Tracy source
set "TRACY_PATH=%~dp0tracy"

if not exist "%TRACY_PATH%\CMakeLists.txt" (
    echo Tracy source not found at "%TRACY_PATH%".
    echo Run setup_environment.bat first.
    pause
    exit /b 1
)

:: Godot engine source
set "GODOT_SRC=%~dp0godot-source"

if not exist "%GODOT_SRC%\SConstruct" (
    echo Godot source not found at "%GODOT_SRC%" - no SConstruct file there.
    pause
    exit /b 1
)

:: Always build the debug template
set "TARGET=template_debug"

:: Make sure the MSVC environment is loaded
if defined VSCMD_VER goto :vsready
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
for /f "usebackq tokens=*" %%i in (`"%VSWHERE%" -latest -property installationPath`) do set "VSINSTALL=%%i"
if not defined VSINSTALL (
    echo Visual Studio not found. Run setup_environment.bat first.
    pause
    exit /b 1
)
call "%VSINSTALL%\VC\Auxiliary\Build\vcvars64.bat"
:vsready

:: Find SCons (fall back to python -m SCons if scons.exe is not on PATH)
where scons >nul 2>&1
if errorlevel 1 (
    set "SCONS=python -m SCons"
) else (
    set "SCONS=scons"
)

echo Target: %TARGET%
echo.
echo Running (from %GODOT_SRC%):
echo %SCONS% platform=windows target=%TARGET% debug_symbols=yes profiler=tracy profiler_path="%TRACY_PATH%" disable_path_overrides=no profiler_track_memory=yes profiler_record_on_demand=no profiler_sample_callstack=yes
echo.

pushd "%GODOT_SRC%"
%SCONS% platform=windows target=%TARGET% debug_symbols=yes profiler=tracy profiler_path="%TRACY_PATH%" disable_path_overrides=no profiler_track_memory=yes profiler_record_on_demand=no profiler_sample_callstack=yes
popd

echo.
pause