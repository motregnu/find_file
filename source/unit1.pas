unit Unit1;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, Grids,
  EditBtn, ExtCtrls, ComCtrls, SyncObjs, FileSearchThread;

type

  { TForm1 }

  TForm1 = class(TForm)
    ButtonSearch: TButton;
    cbIgnoreCase: TCheckBox;
    cbWholeWord: TCheckBox;

    cmdTerminate: TButton;
    DirectoryEdit1: TDirectoryEdit;
    Label1: TLabel;
    leMask: TLabeledEdit;
    leTarget: TLabeledEdit;
    Panel1: TPanel;
    StatusBar1: TStatusBar;

    StringGrid1: TStringGrid;

    procedure cmdSearchClick(Sender: TObject);
    procedure cmdTerminateClick(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);

    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure leTargetKeyPress(Sender: TObject; var Key: char);

    procedure StringGrid1CompareCells(Sender: TObject; ACol, ARow, BCol,
      BRow: Integer; var Result: integer);
    procedure StringGrid1DblClick(Sender: TObject);
    procedure StringGrid1HeaderClick(Sender: TObject; IsColumn: Boolean;
      Index: Integer);
  private
    FThread : TFileSearchThread;
    FWasTerminated : boolean;
    FFilesFound : integer;
    FFilesExamined : integer;

    // Shared queue and UI timer
    FMatchQueue: TMatchQueue;
    FUpdateTimer: TTimer;

    procedure OnUpdateTimerTick(Sender: TObject);
    procedure addGridCol(Acaption: string; aWidth: integer);
    procedure ProcessMatch(const AFileName: string; AHitCount: Integer; AFileSize : Int64);
    procedure OnThreadComplete(Sender: TObject);
    procedure SaveSettings;
    procedure LoadSettings;
    procedure Updatstatus;
    procedure Show( AMessage : string);
  public

  end;

var
  Form1: TForm1;

implementation

uses
  UFile, IniFiles, FileUtil, Math, StrUtils;

{$R *.lfm}

{ TForm1 }

procedure TForm1.addGridCol(Acaption: string; aWidth: integer);
var
    colcount : integer;
begin
   StringGrid1.Columns.Add;
   colcount := StringGrid1.Columns.Count;
   StringGrid1.Columns.Items[colcount-1].Title.Caption := Acaption;
   StringGrid1.Columns.Items[colcount-1].Width:= aWidth;
end;

procedure TForm1.cmdSearchClick(Sender: TObject);
var
  sPath : string;
  sMask : string;
  CaseSensitive : boolean;
  WholeWord: boolean;
begin
   sMask := leMask.Text;
   sPath := DirectoryEdit1.Text;

   if StringGrid1.RowCount > 1 then
   begin
     StringGrid1.Clean(0, 1, StringGrid1.ColCount - 1, StringGrid1.RowCount - 1, [gzNormal]);
   end;

   StringGrid1.RowCount := 1;
   CaseSensitive := not cbIgnoreCase.Checked;
   WholeWord := cbWholeWord.Checked;

   FWasTerminated := false;
   FFilesFound    := 0;
   FFilesExamined := 0;
   StatusBar1.SimpleText := 'Searching...';

   // Start the batch-processing timer
   FUpdateTimer.Enabled := True;

   // UPDATED: Pass the new WholeWord parameter into the thread
   FThread := TFileSearchThread.Create(sPath, sMask,
                    leTarget.Text, CaseSensitive, WholeWord, FMatchQueue, @FFilesExamined);

   FThread.OnTerminate := @OnThreadComplete;
   FThread.Start;

   ButtonSearch.Enabled:= False;
end;

procedure TForm1.cmdTerminateClick(Sender: TObject);
begin
   if Assigned(FThread) then
     begin
        FWasTerminated := true;
        FThread.Terminate;
     end;
end;

procedure TForm1.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  SaveSettings;
  CloseAction := caFree;
end;

procedure TForm1.FormCreate(Sender: TObject);
begin
  // Initialize the Thread-Safe Queue. (QueueDepth: 100,000 matches)
  FMatchQueue := TMatchQueue.Create(100000);

  // Initialize the Update Timer dynamically
  FUpdateTimer := TTimer.Create(Self);
  FUpdateTimer.Interval := 50; // Milliseconds between UI updates
  FUpdateTimer.Enabled := False;
  FUpdateTimer.OnTimer := @OnUpdateTimerTick;

  StringGrid1.Columns.Clear;
  addGridCol('Hits', 60);
  addGridCol('File Name', 200);
  addGridCol('Path', 660);
  addGridCol('File Size', 140);
  StringGrid1.RowCount:=1;
  StringGrid1.ColumnClickSorts := True;

  DirectoryEdit1.Directory:= GetCurrentDir;
  LoadSettings;
end;

procedure TForm1.FormDestroy(Sender: TObject);
begin
  FUpdateTimer.Free;
  FMatchQueue.Free;
end;

procedure TForm1.FormResize(Sender: TObject);
begin
  StringGrid1.AutoSizeColumns;
end;

procedure TForm1.leTargetKeyPress(Sender: TObject; var Key: char);
begin
   if Key = #13 then // #13 is the ASCII value for Enter
  begin

    cmdSearchClick(Sender);

    Key := #0; // Clears the key to prevent the default system beep
  end;
end;

// Polling timer: Pops batches of items to prevent UI locking
procedure TForm1.OnUpdateTimerTick(Sender: TObject);
var
  Match: TMatchData;
  ItemsProcessed: Integer;
begin
  ItemsProcessed := 0;
  Match.FileName := '';
  Match.HitCount := 0;

  StringGrid1.BeginUpdate; // Freeze the grid UI
  try
    while (ItemsProcessed < 400) and
          (FMatchQueue.PopItemTimeout(Match, 0) = wrSignaled) do
    begin
      ProcessMatch(Match.FileName, Match.HitCount, Match.FileSize);
      Inc(ItemsProcessed);
    end;
  finally
    StringGrid1.EndUpdate; // Unfreeze and paint once
  end;

  if ItemsProcessed > 0 then
    Updatstatus;
end;

function ParseFileSize(const S: string): Double;
var
  TrimmedStr, ValueStr: string;
begin
  TrimmedStr := Trim(S);

  if Length(TrimmedStr) >= 2 then
    ValueStr := Trim(Copy(TrimmedStr, 1, Length(TrimmedStr) - 2))
  else
    ValueStr := TrimmedStr;

  Result := StrToFloatDef(ValueStr, 0.0);

  if EndsText('Mb', TrimmedStr) then
    Result := Result * 1000.0;
end;

procedure TForm1.StringGrid1CompareCells(Sender: TObject; ACol, ARow, BCol,
  BRow: Integer; var Result: integer);
var
  StrA, StrB: string;
begin
  StrA := StringGrid1.Cells[ACol, ARow];
  StrB := StringGrid1.Cells[BCol, BRow];

  case StringGrid1.SortColumn of
    0: Result := CompareValue(StrToIntDef(StrA, 0), StrToIntDef(StrB, 0));
    3: Result := CompareValue(ParseFileSize(StrA), ParseFileSize(StrB));
    else
      Result := AnsiCompareText(StrA, StrB);
  end;

  if StringGrid1.SortOrder = soDescending then
    Result := -Result;
end;

procedure TForm1.StringGrid1DblClick(Sender: TObject);
var
  fullPath : string;
  F: TFrmFile;
begin
  if StringGrid1.Row = 0 then exit;

  fullPath := StringGrid1.Cells[2,StringGrid1.Row] + DirectorySeparator;
  fullPath := fullPath + StringGrid1.Cells[1,StringGrid1.Row];

  F              := TFrmFile.Create(self);
  F.FileName     := fullPath;
  F.SearchTarget := leTarget.Text;
  F.Caption      := fullPath;
  F.top          := Self.Top + 250;
  F.left         := Self.Left -250;
  F.Show;
end;

procedure TForm1.StringGrid1HeaderClick(Sender: TObject; IsColumn: Boolean;
  Index: Integer);
begin
  if StringGrid1.RowCount > 1 then
   StringGrid1.Row:= 1;

end;


procedure TForm1.ProcessMatch(const AFileName: string;
                                    AHitCount: Integer; AFileSize : Int64);
var
  sName, sPath, sSize: string;
  SizeinKB   : single;
  NewRow     : Integer;
begin
  Inc(FFilesFound);

  SizeinKB := AFileSize / 1024;

  if SizeinKB > 1024 - 1 then
  begin
     SizeinKB := SizeinKB / 1024 ;
     sSize    := Format('%f Mb',[SizeinKB]);
  end
  else
     sSize := Format(' %f Kb',[SizeinKB]);

  sName := ExtractFileName(AFileName);
  sPath := ExtractFilePath(AFileName);

  // Faster direct cell assignment
  NewRow := StringGrid1.RowCount;
  StringGrid1.RowCount := NewRow + 1;
  StringGrid1.Cells[0, NewRow] := AHitCount.ToString;
  StringGrid1.Cells[1, NewRow] := sName;
  StringGrid1.Cells[2, NewRow] := sPath;
  StringGrid1.Cells[3, NewRow] := sSize;
end;

procedure TForm1.OnThreadComplete(Sender: TObject);
var
  Match: TMatchData;
  i : integer;
begin
  FThread := nil;
  Match.FileName := '';
  Match.HitCount := 0;
  Match.FileSize:= 0;

  FUpdateTimer.Enabled := False;


   i := 0;

   StringGrid1.BeginUpdate; // Freeze the grid UI
  try
    while (FMatchQueue.PopItemTimeout(Match, 0) = wrSignaled) do
    begin

      ProcessMatch(Match.FileName, Match.HitCount, Match.FileSize);

      inc(i);
      if i > 500 then
      begin
         Updatstatus;

         i := 0;
         StringGrid1.EndUpdate;
         Application.ProcessMessages;
         StringGrid1.BeginUpdate;
      end;
    end;
  finally
    StringGrid1.EndUpdate; // Unfreeze and paint once
  end;

  Updatstatus;

  StringGrid1.AutoSizeColumns;
  ButtonSearch.Enabled:= True;

  if FWasTerminated then
    Show('Search Terminated.')
  else
    Show('Search Complete.');
end;

procedure TForm1.SaveSettings;
var
  Ini: TIniFile;
begin
  Ini := TIniFile.Create(ExtractFilePath(Application.Exename) + 'config.ini');
  try
    Ini.WriteInteger('MainForm', 'Top', Self.Top);
    Ini.WriteInteger('MainForm', 'Left', Self.Left);
    Ini.WriteInteger('MainForm', 'Width', Self.Width);
    Ini.WriteInteger('MainForm', 'Height', Self.Height);
    Ini.WriteBool('MainForm', 'IgnoreCase',cbIgnoreCase.Checked);
    Ini.WriteBool('MainForm', 'WholeWord', cbWholeWord.Checked);
    Ini.WriteString('MainForm','leMask',leMask.Text);
    Ini.WriteString('MainForm', 'DirectoryEdit1.Text', DirectoryEdit1.Text);
  finally
    Ini.Free;
  end;
end;

procedure TForm1.LoadSettings;
var
  Ini: TIniFile;
begin
  Ini := TIniFile.Create(ExtractFilePath(Application.Exename) + 'config.ini');
  try
    Self.Top   := Ini.ReadInteger('MainForm', 'Top', Self.Top);
    Self.Left  := Ini.ReadInteger('MainForm', 'Left', Self.Left);
    Self.Width := Ini.ReadInteger('MainForm', 'Width', Self.Width);
    Self.Height := Ini.ReadInteger('MainForm', 'Height', Self.Height);
    cbIgnoreCase.Checked := Ini.ReadBool('MainForm','IgnoreCase',False);
    cbWholeWord.Checked := Ini.ReadBool('MainForm','WholeWord',False);
    leMask.Text := Ini.ReadString('MainForm','leMask',leMask.Text);
    DirectoryEdit1.Text := Ini.ReadString('MainForm','DirectoryEdit1.Text',DirectoryEdit1.Text);
  finally
    Ini.Free;
  end;
end;

procedure TForm1.Updatstatus;
begin
  StatusBar1.SimpleText:= Format(' %.0n Files found : %.0n Files examined',
                                 [FFilesFound * 1.0, FFilesExamined * 1.0]);
end;

procedure TForm1.Show(AMessage: string);
var
  DlgX, DlgY: Integer;
begin
  DlgX := Self.Left + (Self.Width div 2) - 150;
  DlgY := Self.Top + (Self.Height div 2) - 75;
  MessageDlgPos(AMessage, mtCustom, [mbOK], 0, DlgX, DlgY);
end;

end.
