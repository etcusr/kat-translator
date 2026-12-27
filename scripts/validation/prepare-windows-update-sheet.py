#!/usr/bin/env python3
"""Build a disposable Windows WPF regression test kit, never a release package.

Extract the kit into an empty directory on Windows with .NET 10 and cached
desktop runtime packs. Run test.cmd arm64 or test.cmd x64. No installer runs.
"""
from pathlib import Path
import subprocess
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[2]
DESKTOP = "apps/windows/Kat.Desktop/"
OUTPUT = ROOT / ".build" / "windows-sheet" / "fixture.zip"
INPUTS = [
    "apps/windows/Kat.Desktop", "apps/windows/Kat.Core",
    "apps/windows/ocr-dictionaries", "apps/android/app/src/main/assets/asr-calibration",
    "assets/bundled/VoicePreviews/sherpa-onnx-supertonic-3-tts-int8-2026-05-11-*.m4a",
    "assets/bundled/OCR", "assets/bundled/ThirdPartyNotices.txt", "LICENSE",
]
# Replace only the installer service and storage root in the generated copy.
# Keep the real WPF controls, confirmation, modal loop and shutdown sequence.
PATCHES = {
    DESKTOP + "MainWindow.xaml.cs": (
        "using SelectedWindowsUpdates = Kat.Desktop.DirectUpdates;",
        "using SelectedWindowsUpdates = Kat.Desktop.UpdateSheetService;",
    ),
    "apps/windows/Kat.Core/VoxPackage.cs": (
        "public static string StorageRoot => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), StorageFolder);",
        'public static string StorageRoot => Path.Combine(AppContext.BaseDirectory, "test-profile");',
    ),
    DESKTOP + "Kat.Desktop.csproj": (
        "<OutputType>WinExe</OutputType>",
        "<OutputType>WinExe</OutputType><StartupObject>Kat.Desktop.SheetProbe</StartupObject>",
    ),
}

RUN = r"""@echo off
setlocal
cd /d "%~dp0" || exit /b 50
if /i not "%~1"=="arm64" if /i not "%~1"=="x64" exit /b 51
set "DOTNET_CLI_TELEMETRY_OPTOUT=1"
set "DOTNET_NOLOGO=1"
set "DOTNET_GENERATE_ASPNET_CERTIFICATE=false"
dotnet publish apps\windows\Kat.Desktop\Kat.Desktop.csproj -c Release -r win-%1 --self-contained true -p:KatDirectPreview=true -p:KatDirectUpdateFixture=true --artifacts-path "%CD%\obj-%1" -o "%CD%\test-%1" > build-%1.log 2>&1 || exit /b 52
for %%M in (decline cancel failure launch-error success) do (
    "test-%1\KatTranslator.exe" %%M || exit /b 53
    findstr /b PASS "test-%1\fixture-%%M.txt" || exit /b 54
)
exit /b 0
"""


def main():
    files = subprocess.check_output(["git", "ls-files", "-z", "--", *INPUTS], cwd=ROOT)
    paths = files.decode().rstrip("\0").split("\0")
    if not PATCHES.keys() <= set(paths):
        raise SystemExit("Required WPF sources are missing")
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(OUTPUT, "w", ZIP_DEFLATED) as kit:
        for path in paths:
            data = (ROOT / path).read_bytes()
            if path in PATCHES:
                old, new = PATCHES[path]
                if data.count(old.encode()) != 1:
                    raise SystemExit(f"Test adaptation needs review in {path}")
                data = data.replace(old.encode(), new.encode())
            kit.writestr(path, data)
        kit.write(Path(__file__).with_name("WindowsDirectUpdateSheetFixture.cs"), DESKTOP + "SheetProbe.cs")
        kit.writestr("NuGet.Config", "<configuration><packageSources><clear/></packageSources></configuration>")
        kit.writestr("test.cmd", RUN.replace("\n", "\r\n"))
    print(OUTPUT)


if __name__ == "__main__":
    main()
