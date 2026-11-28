; TurkBot — Inno Setup installer (Windows)
[Setup]
AppName=TurkBot
AppVersion=0.1.0
DefaultDirName={autopf}\TurkBot
DefaultGroupName=TurkBot
OutputBaseFilename=TurkBot-Setup-0.1.0
Compression=lzma
SolidCompression=yes
[Files]
Source: "..\android\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs
[Icons]
Name: "{group}\TurkBot"; Filename: "{app}\aref_ai_hub.exe"
Name: "{autodesktop}\TurkBot"; Filename: "{app}\aref_ai_hub.exe"
[Run]
Filename: "{app}\aref_ai_hub.exe"; Description: "Run TurkBot"; Flags: postinstall nowait
