# Direct Preview packaging

The current release is a per-user Inno Setup installer. It includes a self-contained .NET Desktop runtime. The EXE has no Authenticode signature. The public update feed uses a separate P-256 signature.

## Package the app

Start with the [native and managed build](../README.md#build-from-source) in a clean checkout. Use Inno Setup 6.7.4 and .NET SDK 10.0.405. The commands below run in cmd.exe from the repository root on an ARM64 build host. Set ARCH to x64 to target x64. If using a different build host, set the RID for the **tool** to the host architecture.

```bat
set "ARCH=arm64"
set "NATIVE=.build\windows-%ARCH%\desktop"
set "CORE=%USERPROFILE%\.nuget\packages\microsoft.netcore.app.runtime.win-%ARCH%\10.0.16"
set "ISCC=%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe"
dotnet publish apps\windows\direct-packaging\Kat.DirectTool.csproj -c Release -r win-arm64 --self-contained true --artifacts-path .build\tool-obj -o .build\tool
.build\tool\Kat.DirectTool.exe test
if not exist "%NATIVE%\licenses" mkdir "%NATIVE%\licenses"
copy /Y "%CORE%\LICENSE.TXT" "%NATIVE%\licenses\dotnet-LICENSE.txt"
copy /Y "%CORE%\THIRD-PARTY-NOTICES.TXT" "%NATIVE%\licenses\dotnet-ThirdPartyNotices.txt"
copy /Y "%USERPROFILE%\.nuget\packages\microsoft.windowsdesktop.app.runtime.win-%ARCH%\10.0.16\LICENSE" "%NATIVE%\licenses\desktop-LICENSE.txt"
copy /Y "C:\Program Files\dotnet\ThirdPartyNotices.txt" "%NATIVE%\licenses\dotnet-AdditionalNotices.txt"
set /p PIN=<apps\windows\direct-packaging\preview-spki.txt
.build\tool\Kat.DirectTool.exe build %ARCH% 0.1.0.47 .build\dist "%NATIVE%" "%PIN%" "%ISCC%" --unsigned-preview-owner-approved
```

The build tool republishes the managed application in Release configuration. It selects only the listed native inputs, verifies their architectures, checks the compiler and produces an installer and a JSON file listing every packaged file with its SHA-256. It rejects duplicate output paths. The translation weights are excluded.

## Update verification

The installed application checks the fixed preview channel for its own architecture. It requires the public key in [preview-spki.txt](preview-spki.txt), a base64-encoded DER SubjectPublicKeyInfo. Its decoded SHA-256 is `fb0bccc52680fc615bac6e512c9131ca335c6a5aa6f11573edb986681986b574`. The app verifies the exact payload bytes with ECDSA P-256 and SHA-256, checks eligibility, then checks the downloaded EXE against the signed size, hash and version. Setup requires confirmation.

No private signing material is needed for a local build. Use a separate channel, installation identity and key for a fork. The isolated test transport and its fixture keys are only for test builds.

For each release, verify both installers and their inventories before signing. Publish the release assets on GitHub, verify their public URLs and checksums, then commit the signed files under `site/updates`. The Pages workflow builds the download links from the matching public assets. Check both the previous and current versions against the deployed feeds.
