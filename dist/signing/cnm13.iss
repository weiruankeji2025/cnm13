; cnm13 Windows 安装包（Inno Setup 6）
; CI 用法: ISCC /DMyAppVersion=<pubspec版本> /DSourceDir=<Release绝对路径> /DOutputDir=<输出目录> cnm13.iss
; 未签名状态: SignTool 行保持注释,安装包未签名,SmartScreen 会显示未知发布者,不要对外声称已签名
#ifndef MyAppVersion
  #define MyAppVersion "0.8.5"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "Output"
#endif

#define MyAppName "cnm13"
#define MyAppPublisher "威软科技"
#define MyAppExeName "cnm13.exe"
#define MyAppURL "https://github.com/weiruankeji2025/cnm13"

[Setup]
AppId={{8F3A2C41-6B7D-4E9A-9C15-C13000000001}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}/issues
AppUpdatesURL={#MyAppURL}/releases
VersionInfoVersion={#MyAppVersion}.0
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription=cnm13 多核心代理客户端安装程序
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}
OutputDir={#OutputDir}
SetupIconFile=..\..\assets\logo.ico
; 升级时若旧版在托盘运行,提示关闭后再装(不强杀、不自动重启)
CloseApplications=yes
RestartApplications=no
DefaultDirName={autopf}\cnm13
DefaultGroupName=cnm13
DisableProgramGroupPage=yes
OutputBaseFilename=cnm13-setup-v{#MyAppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}
; 签名预留(SignPath 审核中,未获批): 获批后 CI 配置 SignTool 并取消下行注释,
; 同时 SignedUninstaller=yes。当前保持注释=未签名,禁止假装已签名。
; SignTool=signpath
; SignedUninstaller=yes

[Languages]
Name: "chinesesimp"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务："; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\cnm13"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\卸载 cnm13"; Filename: "{uninstallexe}"
Name: "{autodesktop}\cnm13"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "立即运行 cnm13"; Flags: nowait postinstall skipifsilent

; 升级保留数据：用户数据在 %APPDATA%\cnm13（state.json 等），安装/卸载均不触碰
; 卸载只删程序目录，不删 AppData，节点与设置保留
[UninstallDelete]
Type: filesandordirs; Name: "{app}\logs"

; 卸载恢复系统代理（v1.0.2）：连着卸载/强杀残留时按备份恢复原设置；
; 无备份但代理指向本机端口则关闭。只动 Internet Settings，不删 AppData。
[Code]
procedure RestoreSystemProxyOnUninstall();
var
  ResultCode: Integer;
  Script: String;
begin
  Script := '$k=''HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'';'
    + '$b=Join-Path $env:APPDATA ''cnm13\system-proxy-backup.json'';'
    + 'function S($n,$v){if($null -eq $v){Remove-ItemProperty $k $n -EA SilentlyContinue}else{Set-ItemProperty $k $n $v}};'
    + 'if(Test-Path $b){try{$j=Get-Content $b -Raw|ConvertFrom-Json;'
    + 'S ''ProxyServer'' $j.server;S ''ProxyOverride'' $j.override;S ''AutoConfigURL'' $j.autoConfigUrl;'
    + '$e=$j.enable;if($null -eq $e){$e=0};Set-ItemProperty $k ProxyEnable ([int]$e) -Type DWord;'
    + 'Remove-Item $b -Force}catch{}}'
    + 'else{$s=(Get-ItemProperty $k -EA SilentlyContinue).ProxyServer;'
    + 'if($s -match ''127\.0\.0\.1:\d+''){Set-ItemProperty $k ProxyEnable 0 -Type DWord}}';
  Exec('powershell.exe', '-NoProfile -NonInteractive -Command "' + Script + '"',
    '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    RestoreSystemProxyOnUninstall();
end;
