@echo off
setlocal
set "DOTNET_CLI_TELEMETRY_OPTOUT=1"
set "ARCH=%~1"
if /I "%ARCH%"=="arm64" (
 set "TARGET=aarch64-pc-windows-msvc"
 set "PROCESSOR=arm64"
 set "SELFCONTAINED=false"
) else if /I "%ARCH%"=="x64" (
 set "TARGET=x86_64-pc-windows-msvc"
 set "PROCESSOR=x86_64"
 set "SELFCONTAINED=true"
) else exit /b 2
if "%~2"=="" exit /b 2
rem Native ARM64 region passed actual 100% and 125% UI acceptance.
rem x64 region is still opt-in until interactive acceptance.
set "REGION=false"
if /I "%ARCH%"=="arm64" set "REGION=true"
if /I "%~3"=="--region-candidate" set "REGION=true"
for %%I in ("%~dp0..\..") do set "ROOT=%%~fI"
set "SOURCE=%ROOT%\apps\windows"
set "BUILD=%ROOT%\.build\windows-%ARCH%"
set "NATIVE=%BUILD%\native-ocr"
set "ORT=%NATIVE%\onnxruntime-win-%ARCH%-1.28.3"
if not exist "%BUILD%\native\runtime\KatVoxRuntime.dll" exit /b 3
if not exist "%BUILD%\native-whisper\runtime\KatWhisperRuntime.dll" exit /b 3
cmake -S "%SOURCE%\native-ocr" -B "%NATIVE%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER_TARGET=%TARGET% -DCMAKE_CXX_COMPILER_TARGET=%TARGET% -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=%PROCESSOR% "-DKAT_ORT_ARCHIVE=%~f2" || exit /b 4
cmake --build "%NATIVE%" --target KatOCRRuntime --parallel 4 || exit /b 5
set "LID=%BUILD%\native-lid"
set "LIDRES=%ROOT%\shared\packages\OfflineCore\Sources\OfflineCore\Resources"
cmake -S "%SOURCE%\native-lid" -B "%LID%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_CXX_COMPILER_TARGET=%TARGET% -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=%PROCESSOR% || exit /b 19
cmake --build "%LID%" --target KatLanguageRuntime --parallel 4 || exit /b 20

dotnet publish "%SOURCE%\Kat.Desktop\Kat.Desktop.csproj" -c Release -r win-%ARCH% --self-contained %SELFCONTAINED% -p:KatRegionCandidate=%REGION% -o "%BUILD%\desktop" --artifacts-path "%BUILD%\dotnet" || exit /b 6
dotnet publish "%SOURCE%\Kat.Smoke\Kat.Smoke.csproj" -c Release -r win-%ARCH% --self-contained %SELFCONTAINED% -o "%BUILD%\smoke" --artifacts-path "%BUILD%\dotnet" || exit /b 7
for %%D in (desktop smoke) do (
 copy /Y "%LID%\runtime\KatLanguageRuntime.dll" "%BUILD%\%%D\KatLanguageRuntime.dll" >nul || exit /b 21
 copy /Y "%LIDRES%\lid.176.ftz" "%BUILD%\%%D\lid.176.ftz" >nul || exit /b 22
 copy /Y "%LIDRES%\LanguageIdentification-NOTICE.txt" "%BUILD%\%%D\LanguageIdentification-NOTICE.txt" >nul || exit /b 23
 copy /Y "%NATIVE%\runtime\KatOCRRuntime.dll" "%BUILD%\%%D\KatOCRRuntime.dll" >nul || exit /b 8
 copy /Y "%ORT%\lib\onnxruntime.dll" "%BUILD%\%%D\onnxruntime.dll" >nul || exit /b 9
 copy /Y "%ORT%\lib\onnxruntime_providers_shared.dll" "%BUILD%\%%D\onnxruntime_providers_shared.dll" >nul || exit /b 10
 copy /Y "%BUILD%\native\runtime\KatVoxRuntime.dll" "%BUILD%\%%D\KatVoxRuntime.dll" >nul || exit /b 11
 copy /Y "%BUILD%\native-whisper\runtime\KatWhisperRuntime.dll" "%BUILD%\%%D\KatWhisperRuntime.dll" >nul || exit /b 12
 copy /Y "%ROOT%\assets\bundled\OCR\ocr-english-characters.json" "%BUILD%\%%D\ocr-english-characters.json" >nul || exit /b 13
 copy /Y "%ROOT%\assets\bundled\OCR\ocr-eslav-characters.json" "%BUILD%\%%D\ocr-eslav-characters.json" >nul || exit /b 14
)
copy /Y "%ORT%\LICENSE" "%BUILD%\desktop\ORT-LICENSE.txt" >nul || exit /b 15
copy /Y "%ORT%\ThirdPartyNotices.txt" "%BUILD%\desktop\ORT-ThirdPartyNotices.txt" >nul || exit /b 16
copy /Y "%ORT%\Privacy.md" "%BUILD%\desktop\ORT-Privacy.md" >nul || exit /b 17
copy /Y "%ROOT%\assets\bundled\OCR\LICENSE.txt" "%BUILD%\desktop\PP-OCR-LICENSE.txt" >nul || exit /b 18
echo WINDOWS_OCR_BUILD_PASS %ARCH%
exit /b 0
