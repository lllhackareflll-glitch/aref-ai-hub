; AREF AI HUB — Inno Setup installer (Windows)
[Setup]
AppName=AREF AI HUB
AppVersion=0.1.0
DefaultDirName={autopf}\AREF AI HUB
DefaultGroupName=AREF AI HUB
OutputBaseFilename=AREF-AI-HUB-Setup-0.1.0
Compression=lzma
SolidCompression=yes
[Files]
Source: "..\android\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs
[Icons]
Name: "{group}\AREF AI HUB"; Filename: "{app}\aref_ai_hub.exe"
Name: "{autodesktop}\AREF AI HUB"; Filename: "{app}\aref_ai_hub.exe"
[Run]
Filename: "{app}\aref_ai_hub.exe"; Description: "Run AREF AI HUB"; Flags: postinstall nowait
