@echo off
setlocal
rem Existing matching VS2026 Developer environment, official SDK only.
set "ARCH=%~1"
if /I not "%ARCH%"=="arm64" if /I not "%ARCH%"=="x64" exit /b 2
if /I not "%VSCMD_ARG_TGT_ARCH%"=="%ARCH%" exit /b 3
if not "%WindowsSDKVersion%"=="10.0.26100.0\" exit /b 4
for %%I in ("%~dp0..\..") do set "ROOT=%%~fI"
set "BUILD=%ROOT%\.build\windows-%ARCH%"
set "NATIVE=%BUILD%\native-share"
if not exist "%NATIVE%" mkdir "%NATIVE%"
pushd "%NATIVE%"
cl.exe /nologo /std:c++20 /EHsc /O2 /MT /LD /Brepro /I"%WindowsSdkDir%Include\%WindowsSDKVersion%cppwinrt" "%~dp0native-share\Share.cpp" /link /Brepro windowsapp.lib user32.lib shlwapi.lib shcore.lib /OUT:KatShareRuntime.dll || (popd& exit /b 5)
popd
if not exist "%BUILD%\desktop" exit /b 6
for %%D in (desktop) do if exist "%BUILD%\%%D" copy /Y "%NATIVE%\KatShareRuntime.dll" "%BUILD%\%%D\KatShareRuntime.dll" >nul || exit /b 7
echo WINDOWS_SHARE_BUILD_PASS %ARCH%
exit /b 0
