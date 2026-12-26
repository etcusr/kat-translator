@echo off
setlocal
set "DOTNET_CLI_TELEMETRY_OPTOUT=1"
set "ARCH=%~1"
if /I "%ARCH%"=="arm64" (
 set "TARGET=aarch64-pc-windows-msvc"
 set "PROCESSOR=arm64"
 set "REGION=true"
) else if /I "%ARCH%"=="x64" (
 set "TARGET=x86_64-pc-windows-msvc"
 set "PROCESSOR=x86_64"
 set "REGION=false"
) else exit /b 2
if "%~2"=="" exit /b 2
for %%I in ("%~dp0..\..") do set "ROOT=%%~fI"
set "SOURCE=%ROOT%\apps\windows"
set "BUILD=%ROOT%\.build\windows-%ARCH%"
set "NATIVE=%BUILD%\native-index"
set "DOT_NATIVE=%BUILD%\native-index-dot"
if not exist "%BUILD%\desktop\KatVoxRuntime.dll" exit /b 3
if not exist "%BUILD%\desktop\KatWhisperRuntime.dll" exit /b 3
if not exist "%BUILD%\desktop\KatOCRRuntime.dll" exit /b 3
if not exist "%BUILD%\desktop\KatLanguageRuntime.dll" exit /b 3
cmake -S "%SOURCE%\native-index" -B "%NATIVE%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER_TARGET=%TARGET% -DCMAKE_CXX_COMPILER_TARGET=%TARGET% -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=%PROCESSOR% -DKAT_INDEX_ARM_DOT=OFF "-DKAT_INDEX_ARCHIVE=%~f2" || exit /b 4
cmake --build "%NATIVE%" --target KatIndexRuntime --parallel 4 || exit /b 5
if /I "%ARCH%"=="arm64" (
 cmake -S "%SOURCE%\native-index" -B "%DOT_NATIVE%" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_C_COMPILER_TARGET=%TARGET% -DCMAKE_CXX_COMPILER_TARGET=%TARGET% -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=%PROCESSOR% -DKAT_INDEX_ARM_DOT=ON "-DKAT_INDEX_ARCHIVE=%~f2" || exit /b 13
 cmake --build "%DOT_NATIVE%" --target KatIndexRuntime --parallel 4 || exit /b 14
)

dotnet publish "%SOURCE%\Kat.Desktop\Kat.Desktop.csproj" -c Release -r win-%ARCH% --self-contained false -p:KatRegionCandidate=%REGION% -o "%BUILD%\desktop" --artifacts-path "%BUILD%\dotnet" || exit /b 6
for %%D in (desktop smoke) do (
 if exist "%BUILD%\%%D" copy /Y "%NATIVE%\runtime\KatIndexRuntime.dll" "%BUILD%\%%D\KatIndexRuntime.dll" >nul || exit /b 8
 if /I "%ARCH%"=="arm64" if exist "%BUILD%\%%D" copy /Y "%DOT_NATIVE%\runtime\KatIndexRuntimeDot.dll" "%BUILD%\%%D\KatIndexRuntimeDot.dll" >nul || exit /b 15
)
copy /Y "%ROOT%\.build\windows-index-source\LICENSE" "%BUILD%\desktop\Index-ENGINE-LICENSE.txt" >nul || exit /b 9
for %%I in ("%~f2") do set "LEGAL=%%~dpI"
copy /Y "%LEGAL%Index-Model-LICENSE.txt" "%BUILD%\desktop\Index-Model-LICENSE.txt" >nul || exit /b 10
copy /Y "%LEGAL%Index-Model-Card.md" "%BUILD%\desktop\Index-Model-Card.md" >nul || exit /b 11
copy /Y "%SOURCE%\native-index\NOTICE.txt" "%BUILD%\desktop\Index-NOTICE.txt" >nul || exit /b 12
echo WINDOWS_INDEX_BUILD_PASS %ARCH%
exit /b 0
