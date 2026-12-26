@echo off
setlocal
rem Existing matching VS2026 Developer environment, official SDK only.
set "ARCH=%~1"
if /I not "%ARCH%"=="arm64" if /I not "%ARCH%"=="x64" exit /b 2
if /I not "%VSCMD_ARG_TGT_ARCH%"=="%ARCH%" exit /b 3
if not "%WindowsSDKVersion%"=="10.0.26100.0\" exit /b 4
for %%I in ("%~dp0..\..") do set "ROOT=%%~fI"
set "BUILD=%ROOT%\.build\windows-%ARCH%"
set "NATIVE=%BUILD%\native-playback"
if not exist "%NATIVE%" mkdir "%NATIVE%"
pushd "%NATIVE%"
cl.exe /nologo /std:c++20 /EHsc /O2 /MT /LD /Brepro /I"%WindowsSdkDir%Include\%WindowsSDKVersion%cppwinrt" "%~dp0native-playback\Playback.cpp" /link /Brepro windowsapp.lib shlwapi.lib shcore.lib /OUT:KatPlaybackRuntime.dll || (popd& exit /b 5)
cl.exe /nologo /std:c++20 /EHsc /O2 /MT /DKAT_PLAYBACK_TEST /Brepro /I"%WindowsSdkDir%Include\%WindowsSDKVersion%cppwinrt" "%~dp0native-playback\Playback.cpp" /link /Brepro windowsapp.lib shlwapi.lib shcore.lib /OUT:KatPlaybackProbe.exe || (popd& exit /b 6)
popd
if not exist "%BUILD%\desktop" exit /b 7
for %%D in (desktop) do if exist "%BUILD%\%%D" copy /Y "%NATIVE%\KatPlaybackRuntime.dll" "%BUILD%\%%D\KatPlaybackRuntime.dll" >nul || exit /b 8
echo WINDOWS_PLAYBACK_BUILD_PASS %ARCH%
exit /b 0
