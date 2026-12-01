[Setup]
AppName=Kelebek
AppVersion=0.1.0
AppId=tr.kelebek.indir
DefaultDirName={localappdata}\Programs\Kelebek
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\build
OutputBaseFilename=Kelebek-0.1.0-Windows-x64
[Languages]
Name: "turkish"; MessagesFile: "compiler:Languages\Turkish.isl"
[Files]
Source: "..\dist\Kelebek\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs
[Icons]
Name: "{userprograms}\Kelebek"; Filename: "{app}\Kelebek.exe"
