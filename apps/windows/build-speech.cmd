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
for %%I in ("%~dp0..\..") do set "ROOT=%%~fI"
set "SOURCE=%ROOT%\apps\windows"
set "BUILD=%ROOT%\.build\windows-%ARCH%"
set "NATIVE=%BUILD%\native-speech"
set "VAD=%~f3"
if not exist "%BUILD%\desktop\KatVoxRuntime.dll" exit /b 3
if not exist "%BUILD%\desktop\KatLanguageRuntime.dll" exit /b 3
cmake -S "%SOURCE%\native-speech" -B "%NATIVE%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_CXX_COMPILER_TARGET=%TARGET% -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=%PROCESSOR% "-DKAT_SHERPA_ARCHIVE=%~f2" || exit /b 4
cmake --build "%NATIVE%" --target KatSpeechWorker KatRecognitionWorker --parallel 4 || exit /b 5
dotnet publish "%SOURCE%\Kat.Desktop\Kat.Desktop.csproj" -c Release -r win-%ARCH% --self-contained %SELFCONTAINED% -p:KatRegionCandidate=%REGION% -o "%BUILD%\desktop" --artifacts-path "%BUILD%\dotnet" || exit /b 6
dotnet publish "%SOURCE%\Kat.Smoke\Kat.Smoke.csproj" -c Release -r win-%ARCH% --self-contained %SELFCONTAINED% -o "%BUILD%\smoke" --artifacts-path "%BUILD%\dotnet" || exit /b 7
for %%D in (desktop smoke) do (
 if exist "%BUILD%\%%D" (
  if not exist "%BUILD%\%%D\speech-worker" mkdir "%BUILD%\%%D\speech-worker" || exit /b 8
  for %%F in (KatSpeechWorker.exe KatRecognitionWorker.exe onnxruntime.dll onnxruntime_providers_shared.dll sherpa-onnx-c-api.dll Sherpa-LICENSE.txt ORT-LICENSE.txt ORT-ThirdPartyNotices.txt) do copy /Y "%NATIVE%\runtime\%%F" "%BUILD%\%%D\speech-worker\%%F" >nul || exit /b 9
  copy /Y "%SOURCE%\native-speech\NOTICE.txt" "%BUILD%\%%D\speech-worker\Kat-Speech-NOTICE.txt" >nul || exit /b 9
 )
)
if not "%~3"=="" (
 cmake "-DVAD=%VAD%" -P "%SOURCE%\native-speech\verify-vad.cmake" || exit /b 10
 for %%D in (desktop smoke) do copy /Y "%VAD%" "%BUILD%\%%D\speech-worker\silero_vad.onnx" >nul || exit /b 10
)
echo WINDOWS_SPEECH_BUILD_PASS %ARCH%
exit /b 0
