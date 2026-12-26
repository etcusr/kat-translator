@echo off
setlocal
rem Run in the matching Visual Studio developer environment as a standard user.
set "DOTNET_CLI_TELEMETRY_OPTOUT=1"
set "DOTNET_NOLOGO=1"
set "ARCH=%~1"
if /I "%ARCH%"=="arm64" goto arch_arm
if /I "%ARCH%"=="x64" goto arch_x64
echo Usage: build.cmd arm64^|x64 [Vox checkout] [verified GGUF for smoke]
exit /b 2
:arch_arm
set "TARGET=aarch64-pc-windows-msvc"
set "PROCESSOR=arm64"
goto arch_ready
:arch_x64
set "TARGET=x86_64-pc-windows-msvc"
set "PROCESSOR=x86_64"
:arch_ready
for %%I in ("%~dp0..\..") do set "ROOT=%%~fI"
set "VOX=%~2"
if not defined VOX set "VOX=%ROOT%\Dependencies\vendor\voxnexus-mt-android"
for %%I in ("%VOX%") do set "VOX=%%~fI"
set "MODEL=%~3"
set "SOURCE=%ROOT%\apps\windows"
set "BUILD=%ROOT%\.build\windows-%ARCH%"
set "NATIVE=%BUILD%\native"
set "DESKTOP=%BUILD%\desktop"
set "SMOKE=%BUILD%\smoke"
set "SHARED=%ROOT%\shared\packages\OfflineCore\Sources\OfflineCore\VoxNexus.swift"
set "DESC=%SOURCE%\Kat.Core\VoxPackage.cs"
for %%V in ("VoxNexus-MT-0.6B-Q4_0.gguf" "8e5bb02399d158d5d4ddf0f9a705115b60d8c2af4f301de43d2bcea7e2b9cd97" "ar bn cs de en es fa fr gu he hi id it ja km ko mr ms my nl pl pt ru ta te th tl tr ur vi zh") do (
 findstr /L /C:"%%~V" "%SHARED%" >nul || exit /b 3
 findstr /L /C:"%%~V" "%DESC%" >nul || exit /b 3
)
findstr /L /C:"362_850_848" "%SHARED%" >nul || exit /b 3
findstr /L /C:"362850848" "%DESC%" >nul || exit /b 3
set "DOTNET_VERSION="
for /f "delims=" %%V in ('dotnet --version') do set "DOTNET_VERSION=%%V"
if not "%DOTNET_VERSION%"=="10.0.405" (
 echo Expected .NET SDK 10.0.405
 exit /b 4
)
if not exist "%VOX%\.git" exit /b 5
echo MANAGED_BUILD_START
dotnet publish "%SOURCE%\Kat.Desktop\Kat.Desktop.csproj" -c Release -r win-%ARCH% --self-contained false -o "%DESKTOP%" --artifacts-path "%BUILD%\dotnet" || exit /b 6
dotnet publish "%SOURCE%\Kat.Smoke\Kat.Smoke.csproj" -c Release -r win-%ARCH% --self-contained false -o "%SMOKE%" --artifacts-path "%BUILD%\dotnet" || exit /b 7
echo MANAGED_BUILD_PASS
call "%SOURCE%\build-share.cmd" %ARCH% || exit /b 16
call "%SOURCE%\build-playback.cmd" %ARCH% || exit /b 17
cmake -S "%SOURCE%\native" -B "%NATIVE%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER_TARGET=%TARGET% -DCMAKE_CXX_COMPILER_TARGET=%TARGET% -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=%PROCESSOR% "-DKAT_VOX_SOURCE=%VOX%" || exit /b 9
cmake --build "%NATIVE%" --target KatVoxRuntime --parallel 4 || exit /b 10
set "DLL=%NATIVE%\runtime\KatVoxRuntime.dll"
if not exist "%DLL%" exit /b 11
copy /Y "%DLL%" "%DESKTOP%\KatVoxRuntime.dll" >nul || exit /b 12
copy /Y "%DLL%" "%SMOKE%\KatVoxRuntime.dll" >nul || exit /b 13
copy /Y "%VOX%\LICENSE" "%DESKTOP%\VoxNexus-ENGINE.txt" >nul || exit /b 14
if not defined MODEL goto done
"%SMOKE%\Kat.Smoke.exe" "%MODEL%" || exit /b 15
:done
echo WINDOWS_BUILD_PASS %ARCH%
exit /b 0
