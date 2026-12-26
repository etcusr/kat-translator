@echo off
setlocal
set "DOTNET_CLI_TELEMETRY_OPTOUT=1"
set "ARCH=%~1"
if /I "%ARCH%"=="arm64" (
 set "TARGET=aarch64-pc-windows-msvc"
 set "PROCESSOR=arm64"
 set "REGION=true"
 set "SELFCONTAINED=false"
) else if /I "%ARCH%"=="x64" (
 set "TARGET=x86_64-pc-windows-msvc"
 set "PROCESSOR=x86_64"
 set "REGION=false"
 set "SELFCONTAINED=true"
) else exit /b 2
if "%~2"=="" exit /b 2
if "%~3"=="" exit /b 2
if "%~4"=="" exit /b 2
if "%~5"=="" exit /b 2
for %%I in ("%~dp0..\..") do set "ROOT=%%~fI"
set "SOURCE=%ROOT%\apps\windows"
set "BUILD=%ROOT%\.build\windows-%ARCH%"
set "NATIVE=%BUILD%\native-tiny"
set "TINY_SOURCE=%~f2"
set "VAD=%~f3"
set "FILES=%~f4"
set "RUST=%~f5"
set "RUSTUP_HOME=%RUST%\rustup"
set "CARGO_HOME=%RUST%\cargo"
set "CARGO_TARGET_DIR=%BUILD%\tiny-rust"
set "CARGO_NET_OFFLINE=true"
set "RUSTFLAGS=--remap-path-prefix=%TINY_SOURCE%=upstream/tinyasr"
if not exist "%BUILD%\desktop\KatVoxRuntime.dll" exit /b 3
cmake "-DSRC=%TINY_SOURCE%" "-DFILES=%FILES%" "-DVAD=%VAD%" -P "%SOURCE%\native-tiny\verify.cmake" || exit /b 4
pushd "%TINY_SOURCE%"
"%CARGO_HOME%\bin\cargo.exe" +1.99.1-aarch64-pc-windows-msvc build --release --offline --features c-api --target %TARGET% || (popd& exit /b 5)
popd
cmake -S "%SOURCE%\native-tiny" -B "%NATIVE%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_CXX_COMPILER_TARGET=%TARGET% -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=%PROCESSOR% "-DKAT_TINY_SOURCE=%TINY_SOURCE%" "-DKAT_TINY_LIB=%CARGO_TARGET_DIR%\%TARGET%\release\tinyasr.lib" || exit /b 6
cmake --build "%NATIVE%" --target KatTinyWorker --parallel 4 || exit /b 7
dotnet publish "%SOURCE%\Kat.Desktop\Kat.Desktop.csproj" -c Release -r win-%ARCH% --self-contained %SELFCONTAINED% -p:KatRegionCandidate=%REGION% -o "%BUILD%\desktop" --artifacts-path "%BUILD%\dotnet" || exit /b 8
dotnet publish "%SOURCE%\Kat.Smoke\Kat.Smoke.csproj" -c Release -r win-%ARCH% --self-contained %SELFCONTAINED% -o "%BUILD%\smoke" --artifacts-path "%BUILD%\dotnet" || exit /b 9
for %%D in (desktop smoke) do (
 if exist "%BUILD%\%%D" (
  if not exist "%BUILD%\%%D\tiny-asr-worker" mkdir "%BUILD%\%%D\tiny-asr-worker" || exit /b 10
  copy /Y "%NATIVE%\runtime\KatTinyWorker.exe" "%BUILD%\%%D\tiny-asr-worker\" >nul || exit /b 11
  copy /Y "%VAD%" "%BUILD%\%%D\tiny-asr-worker\tinyasr-vad.onnx" >nul || exit /b 11
  copy /Y "%TINY_SOURCE%\LICENSE" "%BUILD%\%%D\tiny-asr-worker\TinyASR-LICENSE.txt" >nul || exit /b 11
  copy /Y "%TINY_SOURCE%\README.md" "%BUILD%\%%D\tiny-asr-worker\TinyASR-README.md" >nul || exit /b 11
  copy /Y "%TINY_SOURCE%\SILERO-LICENSE" "%BUILD%\%%D\tiny-asr-worker\Silero-LICENSE.txt" >nul || exit /b 11
  copy /Y "%SOURCE%\native-tiny\NOTICE.txt" "%BUILD%\%%D\tiny-asr-worker\NOTICE.txt" >nul || exit /b 11
 )
)
"%NATIVE%\runtime\KatTinyWorker.exe" --probe || exit /b 12
echo WINDOWS_TINY_BUILD_PASS %ARCH%
exit /b 0
