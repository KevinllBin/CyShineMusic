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
ChangesAssociations=yes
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

[CustomMessages]
english.AssociateAudio=Add CyShineMusic to audio file "Open with" menu
#if FileExists(CompilerPath + "Languages\ChineseSimplified.isl")
chinesesimplified.AssociateAudio=添加到音频文件右键「打开方式」菜单
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "associateaudio"; Description: "{cm:AssociateAudio}"; GroupDescription: "{cm:AdditionalIcons}"

[Registry]
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\com.cyshine.music"; ValueType: string; ValueName: "DisplayName"; ValueData: "CyShineMusic"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\com.cyshine.music"; ValueType: string; ValueName: "IconUri"; ValueData: "{app}\data\flutter_assets\logo.png"
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "CyShineMusic"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\shell\open"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "CyShineMusic"; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\CyShineMusic.exe"" ""%1"""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".mp3"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".flac"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".m4a"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".alac"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".aac"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".ogg"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".opus"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".wav"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".aif"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".aiff"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".wma"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\Applications\CyShineMusic.exe\SupportedTypes"; ValueType: string; ValueName: ".m4b"; ValueData: ""; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.mp3\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.flac\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.m4a\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.alac\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.aac\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.ogg\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.opus\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.wav\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.aif\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.aiff\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.wma\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio
Root: HKA; Subkey: "Software\Classes\.m4b\OpenWithList\CyShineMusic.exe"; Flags: uninsdeletekey; Tasks: associateaudio

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\CyShineMusic"; Filename: "{app}\CyShineMusic.exe"; AppUserModelID: "com.cyshine.music"
Name: "{autodesktop}\CyShineMusic"; Filename: "{app}\CyShineMusic.exe"; AppUserModelID: "com.cyshine.music"; Tasks: desktopicon

[Run]
Filename: "{app}\CyShineMusic.exe"; Description: "{cm:LaunchProgram,CyShineMusic}"; Flags: nowait postinstall skipifsilent
