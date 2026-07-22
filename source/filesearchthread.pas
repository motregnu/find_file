unit FileSearchThread;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, FileUtil, StrUtils, Masks, LazCollections, mtprocs;

type
  TMatchData = record
    FileName: string;
    HitCount: Integer;
    FileSize : Int64 ;
  end;

  TMatchQueue = specialize TLazThreadedQueue<TMatchData>;

  TFileSearchThread = class(TThread)
  private
    FDirectory: string;
    FMaskList: TStringList;
    FTargetString: string;
    FCaseSensitive: Boolean;
    FWholeWord: Boolean; // NEW
    FMatchQueue: TMatchQueue;
    FCollectedFiles: TStringList; // Stores files before parallel processing
    FFilesExaminedPtr: PInteger; // Add the pointer field

    function IsBinaryFile(const AFileName: string): Boolean;
    procedure ProcessFile(const AFileName: string);
    function FileMatchesMasks(const AFileName: string): Boolean;
    procedure FileFoundHandler(FileIterator: TFileIterator);
    procedure ParallelProcessFile(Index: PtrInt; Data: Pointer; Item: TMultiThreadProcItem);
  protected
    procedure Execute; override;
  public
    // UPDATED: Added AWholeWord parameter
    constructor Create(const ADirectory, AMask, ATargetString: string;
          ACaseSensitive, AWholeWord: Boolean; AMatchQueue: TMatchQueue;
          AFilesExaminedPtr: PInteger);
    destructor Destroy; override;
  end;

implementation

uses
  LazFileUtils;

const
  SEARCH_BUFFER_SIZE = 65536;

  constructor TFileSearchThread.Create(const ADirectory, AMask, ATargetString: string;
    ACaseSensitive, AWholeWord: Boolean; AMatchQueue: TMatchQueue;
    AFilesExaminedPtr: PInteger);
begin
  inherited Create(True);
  FreeOnTerminate := True;

  FDirectory := IncludeTrailingPathDelimiter(ADirectory);
  FTargetString := ATargetString;
  FCaseSensitive := ACaseSensitive;
  FWholeWord := AWholeWord; // NEW
  FMatchQueue := AMatchQueue;
  FFilesExaminedPtr := AFilesExaminedPtr; // Store the pointer
  FCollectedFiles := TStringList.Create;

  FMaskList := TStringList.Create;
  FMaskList.Delimiter := '|';
  FMaskList.StrictDelimiter := True;

  if AMask = '' then
    FMaskList.Add('*')
  else
    FMaskList.DelimitedText := AMask;
end;

destructor TFileSearchThread.Destroy;
begin
  FMaskList.Free;
  FCollectedFiles.Free;
  inherited Destroy;
end;

function TFileSearchThread.FileMatchesMasks(const AFileName: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to FMaskList.Count - 1 do
  begin
    if MatchesMask(AFileName, FMaskList[i]) then
    begin
      Result := True;
      Break;
    end;
  end;
end;

function TFileSearchThread.IsBinaryFile(const AFileName: string): Boolean;
var
  FS: TFileStream;
  Buffer: array[0..1024] of Byte;
  BytesRead, i: Integer;
begin
  Result := False;
  try
    FS := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
    try
      BytesRead := FS.Read(Buffer, SizeOf(Buffer));
      for i := 0 to BytesRead - 1 do
      begin
        if Buffer[i] = 0 then
        begin
          Result := True;
          Break;
        end;
      end;
    finally
      FS.Free;
    end;
  except
    Result := True;
  end;
end;

procedure TFileSearchThread.ProcessFile(const AFileName: string);
var
  FS: TFileStream;
  Buffer, SearchSpace, CarryOver: string;
  BytesRead, FoundInFile, MatchIdx, AdvanceIdx: Integer;
  OverlapLen: Integer;
  NewMatch: TMatchData;
  SearchOpts: TStringSearchOptions;
  MatchPtr: PChar;
begin
  if Terminated then Exit;

  if IsBinaryFile(AFileName) then Exit;
  if FTargetString = '' then Exit;

  FoundInFile := 0;

  // 1. Configure built-in search options based on user flags
  SearchOpts := [soDown];
  if FCaseSensitive then Include(SearchOpts, soMatchCase);
  if FWholeWord then Include(SearchOpts, soWholeWord);

  // 2. Adjust overlap to ensure chunk edges have enough context
  if FWholeWord then
    OverlapLen := Length(FTargetString)
  else
    OverlapLen := Length(FTargetString) - 1;

  CarryOver   := '';
  SetLength(Buffer, SEARCH_BUFFER_SIZE);

  try
    FS := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
    try
      while (FS.Position < FS.Size) and not Terminated do
      begin
        BytesRead := FS.Read(Buffer[1], SEARCH_BUFFER_SIZE);
        if BytesRead = 0 then Break;

        SearchSpace := CarryOver + Copy(Buffer, 1, BytesRead);
        AdvanceIdx := 0;

        while True do
        begin
          if Terminated then Break;

          // SearchBuf returns a pointer to the match, or nil if not found
          MatchPtr := SearchBuf(PChar(SearchSpace), Length(SearchSpace),
                                AdvanceIdx, 0, FTargetString, SearchOpts);

          if MatchPtr = nil then Break;

          // Calculate 0-based index of the match within our SearchSpace
          MatchIdx := MatchPtr - PChar(SearchSpace);

          // Boundary Safety for Chunks:
          // If we are looking for a whole word, and the match touches the very
          // end of our chunk, SearchBuf might falsely assume the chunk-end is a
          // word boundary. If there's more file to read, we skip it here and
          // let the next overlapping chunk process it fully.
          if FWholeWord and (FS.Position < FS.Size) and
             ((MatchIdx + Length(FTargetString)) = Length(SearchSpace)) then
          begin
            Break;
          end;

          Inc(FoundInFile);

          // Advance past this match for the next iteration
          AdvanceIdx := MatchIdx + Length(FTargetString);
        end;

        if (FS.Position < FS.Size) and (OverlapLen > 0) then
          CarryOver := RightStr(SearchSpace, OverlapLen)
        else
          CarryOver := '';
      end;
    finally
      FS.Free;
    end;

    if (FoundInFile > 0) and not Terminated then
    begin
       NewMatch.FileName := AFileName;
       NewMatch.HitCount := FoundInFile;
       NewMatch.FileSize := FileSize(AFileName);
       FMatchQueue.PushItem(NewMatch);
    end;
  except
    // Catch read locks/permissions
  end;
end;

procedure TFileSearchThread.ParallelProcessFile(Index: PtrInt; Data: Pointer; Item: TMultiThreadProcItem);
var
  FileName: string;
begin
  if Terminated then Exit;
  FileName := TStringList(Data)[Index];

  // Thread-safe atomic increment of the form's variable
  if Assigned(FFilesExaminedPtr) then
    InterlockedIncrement(FFilesExaminedPtr^);

  ProcessFile(FileName);
end;

procedure TFileSearchThread.FileFoundHandler(FileIterator: TFileIterator);
begin
  if Terminated then
  begin
    FileIterator.Stop;
    Exit;
  end;

  if FileMatchesMasks(FileIterator.FileInfo.Name) then
    FCollectedFiles.Add(FileIterator.FileName);
end;

procedure TFileSearchThread.Execute;
var
  Searcher: TFileSearcher;
begin
  Searcher := TFileSearcher.Create;
  try
    Searcher.FollowSymLink := False;
    Searcher.OnFileFound := @FileFoundHandler;

    // 1. Sequentially scan the directory tree to build the list
    Searcher.Search(FDirectory, '*', True);

    if Terminated or (FCollectedFiles.Count = 0) then Exit;

    // 2. Distribute the collected files across the CPU thread pool
    ProcThreadPool.DoParallel(
      @ParallelProcessFile,
      0,
      FCollectedFiles.Count - 1,FCollectedFiles);

  finally
    Searcher.Free;
  end;
end;

end.
