#define KelebekVersion Trim(FileRead(FileOpen("version.txt")))
[Setup]
AppName=Kelebek
AppVersion={#KelebekVersion}
AppId=tr.kelebek.indir
DefaultDirName={localappdata}\Programs\Kelebek
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\build
OutputBaseFilename=Kelebek-{#KelebekVersion}-Windows-x64
[Languages]
Name: "turkish"; MessagesFile: "compiler:Languages\Turkish.isl"
[Files]
Source: "..\dist\Kelebek\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs
[Icons]
Name: "{userprograms}\Kelebek"; Filename: "{app}\Kelebek.exe"; AppUserModelID: "tr.kelebek.indir"
