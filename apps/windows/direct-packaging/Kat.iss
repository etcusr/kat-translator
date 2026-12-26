#ifndef KatSource
#error KatSource is required
#endif
#ifndef KatOutput
#error KatOutput is required
#endif
#ifndef KatVersion
#error KatVersion is required
#endif
#ifndef KatArch
#error KatArch is required
#endif
#if KatArch != "arm64" && KatArch != "x64"
#error Unsupported architecture
#endif
#ifdef KatFixture
#define KatName "Kat Direct Isolated Test " + KatArch
#define KatId "KatTranslator.DirectPreview.IsolatedTest." + KatArch
#else
#define KatName "Kat Translator Direct Preview " + KatArch
#define KatId "KatTranslator.DirectPreview." + KatArch
#endif
#ifndef KatAssetVersion
#ifdef KatFixture
#define KatAssetVersion KatVersion
#else
#error Canonical KatAssetVersion X.Y.Z-N is required for public packaging
#endif
#endif
[Setup]
AppId={#KatId}
AppName={#KatName}
AppVersion={#KatVersion}
AppPublisher=Kat Translator contributors
AppPublisherURL=https://etcusr.github.io/kat-translator/
AppUpdatesURL=https://etcusr.github.io/kat-translator/
DefaultDirName={localappdata}\Programs\{#KatName}
DisableDirPage=yes
UsePreviousAppDir=no
DefaultGroupName={#KatName}
DisableProgramGroupPage=yes
#ifdef KatFixture
AppMutex=Local\KatDirectPreviewIsolatedTest
#else
AppMutex=Local\KatDirectPreview
#endif
PrivilegesRequired=lowest
MinVersion=10.0.19041
#if KatArch == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif
OutputDir={#KatOutput}
OutputBaseFilename=kat-translator-{#KatAssetVersion}-{#KatArch}-setup
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern
VersionInfoVersion={#KatVersion}
VersionInfoProductName=Kat Translator Direct Preview {#KatArch}
VersionInfoProductVersion={#KatVersion}
UninstallDisplayIcon={app}\KatTranslator.exe
CloseApplications=no
RestartApplications=no
RestartIfNeededByRun=no
SetupLogging=yes
InfoBeforeFile=UNSIGNED-PREVIEW.txt
[Files]
Source: "{#KatSource}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "*.pdb"
[Icons]
Name: "{userprograms}\{#KatName}"; Filename: "{app}\KatTranslator.exe"
[Code]
function InitializeSetup(): Boolean;
var OldText: String; OldVersion, NewVersion: Int64;
begin
  Result := False;
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{#KatId}_is1', 'DisplayVersion', OldText) then begin
    if not StrToVersion(OldText, OldVersion) then begin
      MsgBox('The installed version cannot be verified. No changes were made.', mbError, MB_OK); exit;
    end;
    if not StrToVersion('{#KatVersion}', NewVersion) then exit;
    if ComparePackedVersion(NewVersion, OldVersion) < 0 then begin
      MsgBox('A newer Kat Direct Preview is installed. Downgrade is not allowed.', mbError, MB_OK); exit;
    end;
  end;
  Result := True;
end;
// No uninstall data deletion, registration, service, task, trust, firewall,
// command interpreter, execution-policy changes or forced application closing.
