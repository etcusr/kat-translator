@echo off
setlocal
rem Existing text build must already have been built for the same architecture.
set "DOTNET_CLI_TELEMETRY_OPTOUT=1"
set "ARCH=%~1"
if /I "%ARCH%"=="arm64" (
 set "TARGET=aarch64-pc-windows-msvc"
 set "PROCESSOR=arm64"
) else if /I "%ARCH%"=="x64" (
 set "TARGET=x86_64-pc-windows-msvc"
 set "PROCESSOR=x86_64"
) else exit /b 2
if "%~2"=="" exit /b 2
for %%I in ("%~dp0..\..") do set "ROOT=%%~fI"
set "SOURCE=%ROOT%\apps\windows"
set "BUILD=%ROOT%\.build\windows-%ARCH%"
set "NATIVE=%BUILD%\native-whisper"
if not exist "%BUILD%\native\runtime\KatVoxRuntime.dll" exit /b 3
cmake -S "%SOURCE%\native-whisper" -B "%NATIVE%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER_TARGET=%TARGET% -DCMAKE_CXX_COMPILER_TARGET=%TARGET% -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=%PROCESSOR% "-DKAT_WHISPER_ARCHIVE=%~f2" || exit /b 4
cmake --build "%NATIVE%" --target KatWhisperRuntime --parallel 4 || exit /b 5
dotnet publish "%SOURCE%\Kat.Desktop\Kat.Desktop.csproj" -c Release -r win-%ARCH% --self-contained false -o "%BUILD%\desktop" --artifacts-path "%BUILD%\dotnet" || exit /b 6
copy /Y "%BUILD%\native\runtime\KatVoxRuntime.dll" "%BUILD%\desktop\KatVoxRuntime.dll" >nul || exit /b 8
copy /Y "%NATIVE%\runtime\KatWhisperRuntime.dll" "%BUILD%\desktop\KatWhisperRuntime.dll" >nul || exit /b 9
copy /Y "%NATIVE%\whisper.cpp-96ec4d9823e9d0211944172da35f9f29134af990\LICENSE" "%BUILD%\desktop\Whisper-ENGINE.txt" >nul || exit /b 11
echo WINDOWS_VOICE_BUILD_PASS %ARCH%
exit /b 0
