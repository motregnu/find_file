unit UFile;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ExtCtrls, StdCtrls,
  SynEdit, SynPluginSyncroEdit, SynHighlighterPas, SynEditMarkupHighAll,
  SynHighlighterSQL,SynHighlighterIni, SynHighlighterPython, SynHighlighterTeX;

type

  { TFrmFile }

  TFrmFile = class(TForm)
    cbWholeWord: TCheckBox;
    cmdPerv: TButton;
    cmdFindNext: TButton;
    edTarget: TEdit;
    Panel1: TPanel;
    SaveDialog1: TSaveDialog;
    SynEdit1: TSynEdit;
    SynIniSyn1: TSynIniSyn;
    SynPasSyn1: TSynPasSyn;
    SynPluginSyncroEdit1: TSynPluginSyncroEdit;
    SynPythonSyn1: TSynPythonSyn;
    SynSQLSyn1: TSynSQLSyn;
    SynTeXSyn1: TSynTeXSyn;

    procedure cmdFindNextClick(Sender: TObject);
    procedure cmdPervClick(Sender: TObject);

    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormShow(Sender: TObject);
  private
    fMarkupHighAll: TSynEditMarkupHighlightAll;
  public
    FileName : string;
    SearchTarget : string;
  end;

var
  FrmFile: TFrmFile;

implementation

uses SynEditTypes;

{$R *.lfm}

{ TFrmFile }

procedure TFrmFile.FormShow(Sender: TObject);
var
  Ext : string;
  Options: TSynSearchOptions;
begin
   Caption := FileName;

   edTarget.Text:= SearchTarget;
   SynEdit1.Lines.LoadFromFile(FileName);
   fMarkupHighAll := TSynEditMarkupHighlightAll.Create(SynEdit1);
   SynEdit1.MarkupManager.AddMarkUp(fMarkupHighAll);

  fMarkupHighAll.MarkupInfo.Background := clYellow;
  fMarkupHighAll.MarkupInfo.Foreground:= clRed;

  fMarkupHighAll.SearchString:= SearchTarget;
  Ext := LowerCase(ExtractFileExt(FileName)) ;

  case lowercase(Ext) of
    '.pas', '.pp': SynEdit1.Highlighter := SynPasSyn1;
    '.sql': SynEdit1.Highlighter := SynSQLSyn1;
    '.py' : SynEdit1.Highlighter := SynPythonSyn1;
    '.txt' : SynEdit1.Highlighter := SynTeXSyn1;
    '.ini' : SynEdit1.Highlighter := SynIniSyn1;
    else
       SynEdit1.Highlighter := SynTeXSyn1;
  end;
  if Assigned(SynEdit1.Highlighter) then
    SynEdit1.Highlighter.Enabled:= True;
  Options := [ssoWholeWord];
  SynEdit1.SearchReplaceEx(SearchTarget,'',Options,SynEdit1.CaretXY);
end;

procedure TFrmFile.cmdFindNextClick(Sender: TObject);
var
  Options: TSynSearchOptions;
begin
  fMarkupHighAll.SearchString := edTarget.Text;
  if cbWholeWord.Checked then
    Options := [ssoWholeWord]
  else
    Options := [];
  SynEdit1.SearchReplaceEx(edTarget.Text,'',Options,SynEdit1.CaretXY);
end;



procedure TFrmFile.cmdPervClick(Sender: TObject);
var
  Options: TSynSearchOptions;
begin
  fMarkupHighAll.SearchString := edTarget.Text;

  if cbWholeWord.Checked then
    Options := [ssoWholeWord,ssoBackwards]
  else
    Options := [ssoBackwards];

  SynEdit1.SearchReplaceEx(edTarget.Text,'',Options,SynEdit1.CaretXY);

end;



procedure TFrmFile.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
end;

procedure TFrmFile.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  if SynEdit1.Modified then
   if MessageDlg('File contents have changed. Save changes?',
              mtConfirmation, [mbYes, mbNo], 0) = mrYes then
  begin
    SaveDialog1.DefaultExt := ExtractFileExt(FileName);
    SaveDialog1.FileName:= FileName;
    if SaveDialog1.Execute then
      SynEdit1.Lines.SaveToFile(SaveDialog1.FileName);
  end;
  CanClose := True;
end;

end.

