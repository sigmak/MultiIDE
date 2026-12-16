unit uDebug;
{ 디버거(gdb MI / Python pdb) 양방향 프로세스 채널과 응답 파서.
  stdin 파이프로 명령을 보내고 stdout 을 별도 스레드에서 줄 단위로 큐에 쌓는다.
  파서는 순수 함수로 분리해 샘플 문자열로 점검할 수 있게 했다. }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  Windows, SysUtils;

const
  WM_DEBUG_LINES = WM_APP + 11;   { 새 디버거 출력 줄이 있음 }
  WM_DEBUG_DONE  = WM_APP + 12;   { 디버거 프로세스 종료, wParam = 종료 코드 }

type
  TMiStopped = record
    Reason: UnicodeString;        { breakpoint-hit, end-stepping-range, exited-normally 등 }
    Func: UnicodeString;
    FileName: UnicodeString;      { fullname 우선, 없으면 file }
    Line: Integer;                { 1부터, 없으면 0 }
    ExitCode: UnicodeString;
  end;

  TMiVar = record
    Name, Value, TypeName: UnicodeString;
  end;
  TMiVars = array of TMiVar;

  TMiFrame = record
    Level: Integer;
    Func: UnicodeString;
    FileName: UnicodeString;
    Line: Integer;
  end;
  TMiFrames = array of TMiFrame;

var
  DebugBusy: Boolean = False;     { 디버거 프로세스가 살아 있음 }

{ 디버거 프로세스 시작. 실패하면 False 와 오류 설명을 돌려준다. }
function StartDebugChannel(Wnd: HWND; const CmdLine, Dir: UnicodeString;
  out Err: UnicodeString): Boolean;
{ 명령 한 줄 전송 (끝에 개행 자동 추가) }
function SendDebugLine(const Line: UnicodeString): Boolean;
{ 디버거 프로세스 강제 종료 (정상 종료는 -gdb-exit 명령 사용) }
procedure KillDebugChannel;
function PopDebugLine(out S: UnicodeString): Boolean;
{ 아직 UI가 처리하지 않은 출력 줄 수 }
function DebugQueueCount: Integer;

{ ---- MI 파서 (순수 함수) ---- }
function MiQuote(const S: UnicodeString): UnicodeString;
function MiUnescape(const S: UnicodeString): UnicodeString;
function MiField(const Line, Key: UnicodeString): UnicodeString;
function MiParseStopped(const Line: UnicodeString; out St: TMiStopped): Boolean;
function MiParseVariables(const Line: UnicodeString; out Vars: TMiVars): Boolean;
function MiParseFrames(const Line: UnicodeString; out Frames: TMiFrames): Boolean;
{ ^done,bkpt=(number="3",...) 에서 중단점 번호 추출 (없으면 0) }
function MiBreakpointNumber(const Line: UnicodeString): Integer;
{ ~"..." @"..." &"..." 스트림 레코드 내용 추출. 스트림이 아니면 False }
function MiStreamText(const Line: UnicodeString; out Kind: WideChar;
  out Text: UnicodeString): Boolean;

{ ---- pdb 파서 (순수 함수) ---- }
{ 줄 앞의 (Pdb) 프롬프트를 반복 제거한다 }
function PdbStripPrompt(const Line: UnicodeString): UnicodeString;
{ 중단 헤더 '> 파일(줄)함수()' / '> 파일(줄)함수()->반환값' 파싱 }
function PdbParseStop(const Line: UnicodeString; out St: TMiStopped): Boolean;
{ where 출력의 프레임 줄 '  파일(줄)함수()' 또는 '> 파일(줄)함수()' 파싱 }
function PdbParseFrame(const Line: UnicodeString; out Fr: TMiFrame;
  out IsCurrent: Boolean): Boolean;
{ 'Breakpoint 3 at ...' / 'Deleted breakpoint 3 at ...' 에서 번호 추출 (없으면 0) }
function PdbBreakpointNumber(const Line: UnicodeString): Integer;
{ 변수 수집 명령이 찍는 'MIDE_VAR<TAB>이름<TAB>타입<TAB>값' 파싱 }
function PdbParseVar(const Line: UnicodeString; out V: TMiVar): Boolean;

implementation

uses
  uUtil;

var
  CS: TRTLCriticalSection;
  Q: array of UnicodeString;
  QHead: Integer = 0;
  QCount: Integer = 0;
  GWnd: HWND;
  GProc: THandle = 0;
  GStdin: THandle = 0;            { 디버거 stdin 쓰기 쪽 }
  GStdout: THandle = 0;           { 디버거 stdout 읽기 쪽 (스레드가 소유) }
  GAbandon: Boolean = False;      { 강제 종료 시 큐 역압 대기를 풀어 준다 }

const
  DEBUG_QUEUE_SOFT_MAX = 5000;    { 이보다 쌓이면 읽기 스레드가 잠시 쉰다 }

procedure Push(const S: UnicodeString);
var
  i, pending: Integer;
  wasEmpty: Boolean;
begin
  { 대상이 출력을 쏟아내도 큐와 메시지 큐가 무한히 불어나 UI를 굶기지 않게
    읽기 스레드 쪽에서 역압을 건다. 강제 종료하면 대기를 풀고 버린다. }
  while True do
  begin
    EnterCriticalSection(CS);
    pending := QCount - QHead;
    LeaveCriticalSection(CS);
    if (pending <= DEBUG_QUEUE_SOFT_MAX) or GAbandon then
      Break;
    Sleep(10);
  end;
  if GAbandon then Exit;
  EnterCriticalSection(CS);
  try
    wasEmpty := QHead >= QCount;
    { 앞쪽 빈 슬롯이 많이 쌓이면 당겨서 배열이 계속 커지지 않게 한다 }
    if QHead >= 1024 then
    begin
      for i := QHead to QCount - 1 do
        Q[i - QHead] := Q[i];
      for i := QCount - QHead to QCount - 1 do
        Q[i] := '';
      QCount := QCount - QHead;
      QHead := 0;
    end;
    if QCount >= Length(Q) then
      SetLength(Q, Length(Q) + 256);
    Q[QCount] := S;
    Inc(QCount);
  finally
    LeaveCriticalSection(CS);
  end;
  { 줄마다 메시지를 보내면 메시지 큐가 홍수가 된다. 빈 큐에서 첫 줄이
    들어올 때만 알리고, 상한까지 처리한 UI가 남은 줄을 다시 게시한다. }
  if wasEmpty and (GWnd <> 0) then
    PostMessageW(GWnd, WM_DEBUG_LINES, 0, 0);
end;

function DebugQueueCount: Integer;
begin
  EnterCriticalSection(CS);
  Result := QCount - QHead;
  if Result < 0 then Result := 0;
  LeaveCriticalSection(CS);
end;

function PopDebugLine(out S: UnicodeString): Boolean;
begin
  Result := False;
  S := '';
  EnterCriticalSection(CS);
  try
    if QHead < QCount then
    begin
      S := Q[QHead];
      Q[QHead] := '';
      Inc(QHead);
      if QHead >= QCount then
      begin
        QHead := 0;
        QCount := 0;
      end;
      Result := True;
    end;
  finally
    LeaveCriticalSection(CS);
  end;
end;

procedure FlushLines(var Acc: RawByteString; Final: Boolean);
var
  i, start: Integer;
  line: RawByteString;
begin
  { 줄마다 앞부분을 Delete 하면 큰 덩어리에서 제곱 시간이 된다.
    위치를 옮겨 가며 뽑고 소비한 앞부분은 한 번만 지운다. }
  start := 1;
  for i := 1 to Length(Acc) do
    if Acc[i] = #10 then
    begin
      line := Copy(Acc, start, i - start);
      if (Length(line) > 0) and (line[Length(line)] = #13) then
        SetLength(line, Length(line) - 1);
      Push(BytesToWide(line));
      start := i + 1;
    end;
  if start > 1 then
    Delete(Acc, 1, start - 1);
  if Final and (Length(Acc) > 0) then
  begin
    Push(BytesToWide(Acc));
    Acc := '';
  end;
  { pdb 프롬프트 '(Pdb) ' 는 개행 없이 오므로 명령 경계로 보고 따로 내보낸다.
    프롬프트 뒤에 다음 출력이 붙어 한 조각으로 읽혀도 경계를 잃지 않게
    앞부분 프롬프트만 떼어 내고 나머지는 다음 줄로 남긴다.
    (gdb MI 출력에는 나타나지 않음) }
  if Copy(Acc, 1, 6) = RawByteString('(Pdb) ') then
  begin
    Push(UnicodeString('(Pdb) '));
    Delete(Acc, 1, 6);
  end
  else if (Length(Acc) >= 6) and (Copy(Acc, Length(Acc) - 5, 6) = RawByteString('(Pdb) ')) then
  begin
    Push(BytesToWide(Acc));
    Acc := '';
  end;
end;

function ReaderThread(P: Pointer): PtrInt;
var
  buf: array[0..4095] of Byte;
  n, code: DWORD;
  acc, piece: RawByteString;
  hOut, hProc: THandle;
begin
  hOut := GStdout;
  hProc := GProc;
  acc := '';
  while True do
  begin
    n := 0;
    if not ReadFile(hOut, buf[0], SizeOf(buf), n, nil) then Break;
    if n = 0 then Break;
    SetString(piece, PAnsiChar(@buf[0]), n);
    acc := acc + piece;
    FlushLines(acc, False);
  end;
  FlushLines(acc, True);
  code := 0;
  if hProc <> 0 then
  begin
    WaitForSingleObject(hProc, INFINITE);
    GetExitCodeProcess(hProc, code);
  end;
  EnterCriticalSection(CS);
  if GStdin <> 0 then
  begin
    CloseHandle(GStdin);
    GStdin := 0;
  end;
  if GProc <> 0 then
  begin
    CloseHandle(GProc);
    GProc := 0;
  end;
  GStdout := 0;
  DebugBusy := False;
  LeaveCriticalSection(CS);
  CloseHandle(hOut);
  if GWnd <> 0 then
    PostMessageW(GWnd, WM_DEBUG_DONE, WPARAM(code), 0);
  Result := 0;
end;

function StartDebugChannel(Wnd: HWND; const CmdLine, Dir: UnicodeString;
  out Err: UnicodeString): Boolean;
var
  sa: TSecurityAttributes;
  hInR, hInW, hOutR, hOutW: THandle;
  si: TStartupInfoW;
  pi: TProcessInformation;
  cl: UnicodeString;
  tid: TThreadID;
  h: TThreadID;
begin
  Result := False;
  Err := '';
  if DebugBusy then
  begin
    Err := '이미 디버거가 실행 중입니다.';
    Exit;
  end;
  { 이전 큐 비우기 }
  EnterCriticalSection(CS);
  QHead := 0;
  QCount := 0;
  GAbandon := False;
  LeaveCriticalSection(CS);

  sa.nLength := SizeOf(sa);
  sa.bInheritHandle := True;
  sa.lpSecurityDescriptor := nil;
  if not CreatePipe(hInR, hInW, @sa, 0) then
  begin
    Err := 'stdin 파이프를 만들 수 없습니다.';
    Exit;
  end;
  if not CreatePipe(hOutR, hOutW, @sa, 0) then
  begin
    CloseHandle(hInR);
    CloseHandle(hInW);
    Err := 'stdout 파이프를 만들 수 없습니다.';
    Exit;
  end;
  SetHandleInformation(hInW, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(hOutR, HANDLE_FLAG_INHERIT, 0);

  FillChar(si, SizeOf(si), 0);
  si.cb := SizeOf(si);
  si.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  si.wShowWindow := SW_HIDE;
  si.hStdInput := hInR;
  si.hStdOutput := hOutW;
  si.hStdError := hOutW;
  FillChar(pi, SizeOf(pi), 0);
  cl := CmdLine;
  UniqueString(cl);                     { CreateProcessW 는 버퍼를 수정할 수 있음 }
  if not CreateProcessW(nil, PWideChar(cl), nil, nil, True, CREATE_NO_WINDOW, nil,
    PWideChar(Dir), @si, @pi) then
  begin
    Err := '디버거를 시작할 수 없습니다 (오류 ' + IntToStr(GetLastError) + '): ' + CmdLine;
    CloseHandle(hInR);
    CloseHandle(hInW);
    CloseHandle(hOutR);
    CloseHandle(hOutW);
    Exit;
  end;
  CloseHandle(hInR);
  CloseHandle(hOutW);
  CloseHandle(pi.hThread);

  GWnd := Wnd;
  EnterCriticalSection(CS);
  GProc := pi.hProcess;
  GStdin := hInW;
  GStdout := hOutR;
  DebugBusy := True;
  LeaveCriticalSection(CS);

  h := BeginThread(@ReaderThread, nil, tid);
  if h = 0 then
  begin
    Err := '디버거 읽기 스레드를 시작할 수 없습니다.';
    TerminateProcess(pi.hProcess, 1);
    EnterCriticalSection(CS);
    CloseHandle(GStdin);
    CloseHandle(GStdout);
    CloseHandle(GProc);
    GStdin := 0;
    GStdout := 0;
    GProc := 0;
    DebugBusy := False;
    LeaveCriticalSection(CS);
    Exit;
  end;
  CloseHandle(h);
  Result := True;
end;

function SendDebugLine(const Line: UnicodeString): Boolean;
var
  raw: RawByteString;
  n: DWORD;
  h: THandle;
begin
  Result := False;
  EnterCriticalSection(CS);
  h := GStdin;
  LeaveCriticalSection(CS);
  if h = 0 then Exit;
  raw := UTF8Encode(Line) + #10;
  Result := WriteFile(h, raw[1], Length(raw), n, nil) and (n = DWORD(Length(raw)));
end;

procedure KillDebugChannel;
var
  h: THandle;
begin
  EnterCriticalSection(CS);
  GAbandon := True;                     { 역압으로 멈춘 읽기 스레드를 풀어 준다 }
  h := GProc;
  LeaveCriticalSection(CS);
  if h <> 0 then
    TerminateProcess(h, 1);
end;

{ ---------------------------------------------------------------- MI 파서 }

function MiQuote(const S: UnicodeString): UnicodeString;
var
  i: Integer;
begin
  Result := '"';
  for i := 1 to Length(S) do
    case S[i] of
      '"': Result := Result + '\"';
      '\': Result := Result + '\\';
    else
      Result := Result + S[i];
    end;
  Result := Result + '"';
end;

function MiUnescape(const S: UnicodeString): UnicodeString;
var
  i, v, k: Integer;
begin
  Result := '';
  i := 1;
  while i <= Length(S) do
  begin
    if (S[i] = '\') and (i < Length(S)) then
    begin
      Inc(i);
      case S[i] of
        'n': Result := Result + #10;
        'r': Result := Result + #13;
        't': Result := Result + #9;
        'a': Result := Result + #7;
        'b': Result := Result + #8;
        'f': Result := Result + #12;
        'v': Result := Result + #11;
        '0'..'7':
          begin
            { 8진수 이스케이프 (최대 3자리) }
            v := Ord(S[i]) - Ord('0');
            k := 1;
            while (k < 3) and (i < Length(S)) and (S[i + 1] >= '0') and (S[i + 1] <= '7') do
            begin
              Inc(i);
              Inc(k);
              v := v * 8 + (Ord(S[i]) - Ord('0'));
            end;
            Result := Result + WideChar(v and $FF);
          end;
      else
        Result := Result + S[i];       { \" \\ 등 }
      end;
      Inc(i);
    end
    else
    begin
      Result := Result + S[i];
      Inc(i);
    end;
  end;
end;

{ key="값" 형태에서 값 추출. 키 앞 문자가 식별자 문자가 아닌 경우만 인정한다.
  (예: fullname 안에서 name 을 잘못 잡지 않게) }
function MiField(const Line, Key: UnicodeString): UnicodeString;
var
  pat: UnicodeString;
  i: Integer;
  esc: Boolean;
begin
  Result := '';
  pat := Key + '="';
  i := 1;
  while i + Length(pat) - 1 <= Length(Line) do
  begin
    if Copy(Line, i, Length(pat)) = pat then
    begin
      if (i = 1) or not (((Line[i - 1] >= 'a') and (Line[i - 1] <= 'z')) or
        ((Line[i - 1] >= 'A') and (Line[i - 1] <= 'Z')) or
        ((Line[i - 1] >= '0') and (Line[i - 1] <= '9')) or (Line[i - 1] = '_') or
        (Line[i - 1] = '-')) then
      begin
        Inc(i, Length(pat));
        esc := False;
        while i <= Length(Line) do
        begin
          if esc then
          begin
            Result := Result + '\' + Line[i];
            esc := False;
          end
          else if Line[i] = '\' then
            esc := True
          else if Line[i] = '"' then
            Exit(MiUnescape(Result))
          else
            Result := Result + Line[i];
          Inc(i);
        end;
        Exit(MiUnescape(Result));
      end;
    end;
    Inc(i);
  end;
end;

function MiParseStopped(const Line: UnicodeString; out St: TMiStopped): Boolean;
begin
  Result := Pos('*stopped', Line) > 0;
  St.Reason := '';
  St.Func := '';
  St.FileName := '';
  St.Line := 0;
  St.ExitCode := '';
  if not Result then Exit;
  St.Reason := MiField(Line, 'reason');
  St.Func := MiField(Line, 'func');
  St.FileName := MiField(Line, 'fullname');
  if St.FileName = '' then
    St.FileName := MiField(Line, 'file');
  St.Line := StrToIntDef(MiField(Line, 'line'), 0);
  St.ExitCode := MiField(Line, 'exit-code');
end;

type
  TStrArr = array of UnicodeString;

{ ListKey=[(...),(...)] 또는 ListKey=[frame=(...),...] 에서 객체 문자열들을 뽑는다 }
function MiObjects(const Line, ListKey: UnicodeString): TStrArr;
var
  p, i, depth: Integer;
  inStr, esc: Boolean;
  start: Integer;
begin
  SetLength(Result, 0);
  p := Pos(ListKey + '=[', Line);
  if p = 0 then Exit;
  i := p + Length(ListKey) + 2;         { '[' 다음 문자 }
  depth := 0;
  inStr := False;
  esc := False;
  start := 0;
  while i <= Length(Line) do
  begin
    if inStr then
    begin
      if esc then esc := False
      else if Line[i] = '\' then esc := True
      else if Line[i] = '"' then inStr := False;
    end
    else
      case Line[i] of
        '"': inStr := True;
        '{':
          begin
            if depth = 0 then start := i;
            Inc(depth);
          end;
        '}':
          begin
            Dec(depth);
            if (depth = 0) and (start > 0) then
            begin
              SetLength(Result, Length(Result) + 1);
              Result[High(Result)] := Copy(Line, start, i - start + 1);
              start := 0;
            end;
          end;
        ']':
          if depth = 0 then Exit;
      end;
    Inc(i);
  end;
end;

function MiParseVariables(const Line: UnicodeString; out Vars: TMiVars): Boolean;
var
  objs: TStrArr;
  i: Integer;
begin
  SetLength(Vars, 0);
  objs := MiObjects(Line, 'variables');
  Result := Length(objs) > 0;
  SetLength(Vars, Length(objs));
  for i := 0 to High(objs) do
  begin
    Vars[i].Name := MiField(objs[i], 'name');
    Vars[i].Value := MiField(objs[i], 'value');
    Vars[i].TypeName := MiField(objs[i], 'type');
  end;
end;

function MiParseFrames(const Line: UnicodeString; out Frames: TMiFrames): Boolean;
var
  objs: TStrArr;
  i: Integer;
begin
  SetLength(Frames, 0);
  objs := MiObjects(Line, 'stack');
  Result := Length(objs) > 0;
  SetLength(Frames, Length(objs));
  for i := 0 to High(objs) do
  begin
    Frames[i].Level := StrToIntDef(MiField(objs[i], 'level'), i);
    Frames[i].Func := MiField(objs[i], 'func');
    Frames[i].FileName := MiField(objs[i], 'fullname');
    if Frames[i].FileName = '' then
      Frames[i].FileName := MiField(objs[i], 'file');
    Frames[i].Line := StrToIntDef(MiField(objs[i], 'line'), 0);
  end;
end;

function MiBreakpointNumber(const Line: UnicodeString): Integer;
var
  p: Integer;
  sub: UnicodeString;
begin
  Result := 0;
  p := Pos('bkpt={', Line);
  if p = 0 then Exit;
  sub := Copy(Line, p, MaxInt);
  Result := StrToIntDef(MiField(sub, 'number'), 0);
end;

function MiStreamText(const Line: UnicodeString; out Kind: WideChar;
  out Text: UnicodeString): Boolean;
var
  i: Integer;
  esc: Boolean;
  raw: UnicodeString;
begin
  Result := False;
  Kind := #0;
  Text := '';
  if Length(Line) < 3 then Exit;
  if (Line[1] <> '~') and (Line[1] <> '@') and (Line[1] <> '&') then Exit;
  if Line[2] <> '"' then Exit;
  Kind := Line[1];
  raw := '';
  esc := False;
  i := 3;
  while i <= Length(Line) do
  begin
    if esc then
    begin
      raw := raw + '\' + Line[i];
      esc := False;
    end
    else if Line[i] = '\' then
      esc := True
    else if Line[i] = '"' then
      Break
    else
      raw := raw + Line[i];
    Inc(i);
  end;
  Text := MiUnescape(raw);
  Result := True;
end;

{ ---------------------------------------------------------------- pdb 파서 }

function PdbStripPrompt(const Line: UnicodeString): UnicodeString;
begin
  Result := Line;
  while Copy(Result, 1, 6) = '(Pdb) ' do
    Delete(Result, 1, 6);
  if Result = '(Pdb)' then
    Result := '';
end;

{ '파일(줄)함수()' 부분 파싱. 파일 경로에 괄호가 있어도 숫자 괄호를 찾는다 }
function PdbParseLoc(const S: UnicodeString; out FileName, Func: UnicodeString;
  out LineNo: Integer): Boolean;
var
  i, j, n: Integer;
  num: UnicodeString;
begin
  Result := False;
  FileName := '';
  Func := '';
  LineNo := 0;
  for i := 1 to Length(S) do
    if S[i] = '(' then
    begin
      j := i + 1;
      num := '';
      while (j <= Length(S)) and (S[j] >= '0') and (S[j] <= '9') do
      begin
        num := num + S[j];
        Inc(j);
      end;
      if (num <> '') and (j <= Length(S)) and (S[j] = ')') then
      begin
        FileName := Trim(Copy(S, 1, i - 1));
        LineNo := StrToIntDef(num, 0);
        Func := Copy(S, j + 1, MaxInt);
        { '함수()->반환값' 에서 반환값 부분 제거 }
        n := Pos('()', Func);
        if n > 0 then
          Func := Copy(Func, 1, n - 1);
        Result := (FileName <> '') and (LineNo > 0);
        Exit;
      end;
    end;
end;

function PdbParseStop(const Line: UnicodeString; out St: TMiStopped): Boolean;
var
  t: UnicodeString;
begin
  St.Reason := '';
  St.Func := '';
  St.FileName := '';
  St.Line := 0;
  St.ExitCode := '';
  t := PdbStripPrompt(Line);
  Result := (Copy(t, 1, 2) = '> ') and
    PdbParseLoc(Copy(t, 3, MaxInt), St.FileName, St.Func, St.Line);
end;

function PdbParseFrame(const Line: UnicodeString; out Fr: TMiFrame;
  out IsCurrent: Boolean): Boolean;
var
  t: UnicodeString;
begin
  Fr.Level := 0;
  Fr.Func := '';
  Fr.FileName := '';
  Fr.Line := 0;
  IsCurrent := False;
  t := PdbStripPrompt(Line);
  if Copy(t, 1, 2) = '> ' then
  begin
    IsCurrent := True;
    t := Copy(t, 3, MaxInt);
  end
  else
    t := TrimLeft(t);
  { 소스 표시 줄('-> ...')은 프레임이 아니다 }
  if Copy(t, 1, 3) = '-> ' then
    Exit(False);
  Result := PdbParseLoc(t, Fr.FileName, Fr.Func, Fr.Line);
end;

function PdbBreakpointNumber(const Line: UnicodeString): Integer;
var
  t, num: UnicodeString;
  i: Integer;
begin
  Result := 0;
  t := PdbStripPrompt(Line);
  if Copy(t, 1, 11) = 'Breakpoint ' then
    i := 12
  else if Copy(t, 1, 19) = 'Deleted breakpoint ' then
    i := 20
  else
    Exit;
  num := '';
  while (i <= Length(t)) and (t[i] >= '0') and (t[i] <= '9') do
  begin
    num := num + t[i];
    Inc(i);
  end;
  Result := StrToIntDef(num, 0);
end;

function PdbParseVar(const Line: UnicodeString; out V: TMiVar): Boolean;
var
  t, rest: UnicodeString;
  p: Integer;
begin
  V.Name := '';
  V.Value := '';
  V.TypeName := '';
  t := PdbStripPrompt(Line);
  Result := Copy(t, 1, 9) = 'MIDE_VAR' + #9;
  if not Result then Exit;
  rest := Copy(t, 10, MaxInt);
  p := Pos(#9, rest);
  if p = 0 then Exit(False);
  V.Name := Copy(rest, 1, p - 1);
  rest := Copy(rest, p + 1, MaxInt);
  p := Pos(#9, rest);
  if p = 0 then
  begin
    V.TypeName := rest;
    Exit;
  end;
  V.TypeName := Copy(rest, 1, p - 1);
  V.Value := Copy(rest, p + 1, MaxInt);
end;

initialization
  InitCriticalSection(CS);

finalization
  DoneCriticalSection(CS);

end.
