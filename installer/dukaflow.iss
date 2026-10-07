; Dukaflow shop installer (Inno Setup 6). Built by build-installer.ps1, which
; prepares out\payload and passes the version and control plane address:
;   ISCC.exe /DAppVersion=1.2.0 /DControlUrl=https://console.example.com dukaflow.iss
;
; Silent install for a technician:
;   DukaflowSetup.exe /VERYSILENT /OWNERNAME="Jane Wanjiku" /OWNEREMAIL=jane@shop.co.ke /OWNERPASSWORD=...

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef ControlUrl
  #define ControlUrl ""
#endif

[Setup]
AppId={{6B0E9C2A-4D7F-4E55-9B8E-2C1D5A7F3E10}
AppName=Dukaflow
AppVersion={#AppVersion}
AppVerName=Dukaflow {#AppVersion}
AppPublisher=Dukaflow
DefaultDirName={autopf}\Dukaflow
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir=out
OutputBaseFilename=DukaflowSetup-{#AppVersion}
SetupIconFile=out\payload\icons\inventory.ico
UninstallDisplayIcon={app}\icons\inventory.ico
UninstallDisplayName=Dukaflow
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=no

[Files]
Source: "out\payload\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Run]
Filename: "{commondesktop}\Dukaflow Inventory.lnk"; Description: "Open Dukaflow Inventory to sign in and activate the shop"; \
  Flags: postinstall shellexec nowait skipifsilent skipifdoesntexist

[Code]
var
  OwnerPage: TInputQueryWizardPage;

function DataDir(): String;
begin
  Result := ExpandConstant('{commonappdata}\Dukaflow');
end;

{ A shop installed before keeps its owner and data: only new installs ask. }
function IsFreshInstall(): Boolean;
begin
  Result := not FileExists(DataDir() + '\dukaflow.env');
end;

procedure InitializeWizard();
begin
  OwnerPage := CreateInputQueryPage(wpSelectDir,
    'Shop owner', 'Who will manage this shop in Dukaflow?',
    'The owner signs in to Dukaflow Inventory with this email and password, and activates the shop with the ' +
    'sign-up code from Dukaflow. Choose a password of at least 8 characters.');
  OwnerPage.Add('Owner''s name:', False);
  OwnerPage.Add('Email:', False);
  OwnerPage.Add('Password:', True);
  OwnerPage.Add('Password again:', True);
  OwnerPage.Values[0] := ExpandConstant('{param:OWNERNAME|}');
  OwnerPage.Values[1] := ExpandConstant('{param:OWNEREMAIL|}');
  OwnerPage.Values[2] := ExpandConstant('{param:OWNERPASSWORD|}');
  OwnerPage.Values[3] := ExpandConstant('{param:OWNERPASSWORD|}');
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (PageID = OwnerPage.ID) and not IsFreshInstall();
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if CurPageID = OwnerPage.ID then begin
    if Trim(OwnerPage.Values[0]) = '' then begin
      MsgBox('Enter the owner''s name.', mbError, MB_OK); Result := False;
    end else if Pos('@', OwnerPage.Values[1]) < 2 then begin
      MsgBox('Enter the owner''s email address.', mbError, MB_OK); Result := False;
    end else if Length(OwnerPage.Values[2]) < 8 then begin
      MsgBox('The password needs at least 8 characters.', mbError, MB_OK); Result := False;
    end else if OwnerPage.Values[2] <> OwnerPage.Values[3] then begin
      MsgBox('The two passwords are different.', mbError, MB_OK); Result := False;
    end;
  end;
end;

{ Stop the server before replacing its files on an upgrade. }
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  Exec(ExpandConstant('{sys}\sc.exe'), 'stop Dukaflow', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(2000);
  Result := '';
end;

function PowerShell(Script, Args: String; var Code: Integer): Boolean;
begin
  Result := Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    '-NoProfile -ExecutionPolicy Bypass -File "' + Script + '" ' + Args, '', SW_HIDE, ewWaitUntilTerminated, Code);
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Args, OwnerFile: String;
  Lines: TArrayOfString;
  Code: Integer;
begin
  if CurStep <> ssPostInstall then exit;
  WizardForm.StatusLabel.Caption := 'Setting up the shop database and server. This takes a minute...';
  Args := '-InstallDir "' + ExpandConstant('{app}') + '"';
  if '{#ControlUrl}' <> '' then Args := Args + ' -ControlUrl "{#ControlUrl}"';
  if IsFreshInstall() then begin
    { The password goes through a file only administrators can read, not the command line. }
    OwnerFile := ExpandConstant('{tmp}\owner.txt');
    SetArrayLength(Lines, 3);
    Lines[0] := Trim(OwnerPage.Values[1]);
    Lines[1] := OwnerPage.Values[2];
    Lines[2] := Trim(OwnerPage.Values[0]);
    SaveStringsToUTF8File(OwnerFile, Lines, False);
    Args := Args + ' -OwnerFile "' + OwnerFile + '"';
  end;
  if not PowerShell(ExpandConstant('{app}\scripts\setup-shop.ps1'), Args, Code) or (Code <> 0) then begin
    MsgBox('Dukaflow was copied, but setting up the shop server failed.' + #13#10 + #13#10 +
      'See ' + DataDir() + '\logs\setup.log, then run this installer again to retry.', mbError, MB_OK);
  end;
end;

function NeedRestart(): Boolean;
begin
  Result := False;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Args: String;
  Code: Integer;
begin
  if CurUninstallStep <> usUninstall then exit;
  Args := '';
  if not UninstallSilent() then
    if MsgBox('Also delete the shop''s data (sales, stock, settings and backups)?' + #13#10 + #13#10 +
      'Choose No to keep it, for example when reinstalling or moving to a new version.',
      mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      Args := '-RemoveData';
  PowerShell(ExpandConstant('{app}\scripts\remove-shop.ps1'), Args, Code);
end;
