[Setup]
AppName=RESONANCE
AppVersion=1.0.0
DefaultDirName={autopf}\RESONANCE
PrivilegesRequired=lowest
OutputDir=..
OutputBaseFilename=RESONANCE-Setup
SetupIconFile=windows\runner\resources\app_icon.ico
ArchitecturesInstallIn64BitMode=x64
[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs
[Icons]
Name: "{autoprograms}\RESONANCE"; Filename: "{app}\mixtape_deck.exe"
Name: "{autodesktop}\RESONANCE"; Filename: "{app}\mixtape_deck.exe"
[Run]
Filename: "{app}\mixtape_deck.exe"; Flags: nowait postinstall skipifsilent
