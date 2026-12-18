#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef AppVersionInfo
  #define AppVersionInfo "1.0.0.1"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\release-windows"
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "CyShineMusic-win-v" + AppVersion + "-x64-setup"
#endif

[Setup]
AppId={{B7D5F8A2-4C3E-4E91-9A6B-1F8E2D7C5A43}
AppName=CyShineMusic
AppVersion={#AppVersion}
AppVerName=CyShineMusic {#AppVersion}
VersionInfoVersion={#AppVersionInfo}
AppPublisher=CyShineMusic
AppPublisherURL=https://github.com/KevinllBin/CyShineMusic
AppSupportURL=https://github.com/KevinllBin/CyShineMusic/issues
AppUpdatesURL=https://github.com/KevinllBin/CyShineMusic/releases
DefaultDirName={autopf}\CyShineMusic
DefaultGroupName=CyShineMusic
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
RestartApplications=no
AppMutex=Local\CyshineMusicSingleInstance
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\CyShineMusic.exe
UninstallDisplayName=CyShineMusic
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
#if FileExists(CompilerPath + "Languages\ChineseSimplified.isl")
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\CyShineMusic"; Filename: "{app}\CyShineMusic.exe"
Name: "{autodesktop}\CyShineMusic"; Filename: "{app}\CyShineMusic.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\CyShineMusic.exe"; Description: "{cm:LaunchProgram,CyShineMusic}"; Flags: nowait postinstall skipifsilent
