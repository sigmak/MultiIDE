unit uDebug;
{ 디버거(gdb MI / Python pdb / Java jdb) 양방향 프로세스 채널과 응답 파서.
  stdin 파이프로 명령을 보내고 stdout 을 별도 스레드에서 줄 단위로 큐에 쌓는다.
  파서는 순수 함수로 분리해 샘플 문자열로 점검할 수 있게 했다. }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  Windows, SysUtils;

const
  WM_DEBUG_LINES = WM_APP + 11;   { 새 디버거 출력 줄이 있음 }
  WM_DEBUG_DONE  = WM_APP + 12;   { 디버거 프로세스 종료, wParam = 종료 코드 }

  { 개행 없이 오는 프롬프트를 명령 경계로 분리하는 방식 (드라이버별) }
  DBG_PROMPT_NONE = 0;            { gdb MI: 프롬프트 분리 없음 }
  DBG_PROMPT_PDB  = 1;            { '(Pdb) ' }
  DBG_PROMPT_JDB  = 2;            { '> ' 또는 'main[1] ' 같은 스레드 프롬프트 }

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

{ 디버거 프로세스 시작. 실패하면 False 와 오류 설명을 돌려준다.
  PromptMode 는 개행 없는 프롬프트 분리 방식 (DBG_PROMPT_*). }
function StartDebugChannel(Wnd: HWND; const CmdLine, Dir: UnicodeString;
  out Err: UnicodeString; PromptMode: Integer = DBG_PROMPT_NONE): Boolean;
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

{ ---- jdb 파서 (순수 함수) ---- }
{ 줄 앞 jdb 프롬프트('> ' 또는 'main[1] ' 등)의 길이. 프롬프트가 아니면 0 }
function JdbPromptLength(const Line: UnicodeString): Integer;
{ 줄 앞의 jdb 프롬프트를 제거한다 (프롬프트만 있는 줄은 빈 문자열) }
function JdbStripPrompt(const Line: UnicodeString): UnicodeString;
{ 중단 줄 파싱:
    Breakpoint hit: "thread=main", pkg.Class.method(), line=14 bci=20
    Step completed: "thread=main", pkg.Class.method(), line=15 bci=28
    "thread=main", pkg.Class.method(), line=10 bci=5   (예외 중단)
  Reason 은 breakpoint-hit / step / exception / method-exited,
  FileName 은 클래스 단순명 + '.java' (실제 경로는 호출 쪽에서 찾는다) }
function JdbParseStop(const Line: UnicodeString; out St: TMiStopped): Boolean;
{ where 출력의 프레임 줄 '  [1] pkg.Class.method (Class.java:14)' 파싱.
  Level 은 0부터 (gdb 와 맞춤). 소스 정보가 없으면 FileName/Line 은 비움 }
function JdbParseFrame(const Line: UnicodeString; out Fr: TMiFrame): Boolean;
{ locals 출력의 '이름 = 값' 줄 파싱 (머리말 줄은 False) }
function JdbParseVar(const Line: UnicodeString; out V: TMiVar): Boolean;
{ 중단점 응답에서 대상(클래스:줄) 추출.
  Kind: 1 = 설정/연기(Deferring/Set), 2 = 해제(Removed), 3 = 실패(Unable to set) }
function JdbBreakpointState(const Line: UnicodeString;
  out Target: UnicodeString; out Kind: Integer): Boolean;
{ 중단 직후 찍히는 소스 표시 줄('14            total = ...')의 줄 번호.
  그런 줄이 아니면 0 }
function JdbSourceLineNo(const Line: UnicodeString): Integer;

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
  GPromptMode: Integer = DBG_PROMPT_NONE;   { 프롬프트 분리 방식 }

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

{ 조각 전체가 jdb 프롬프트('> ' 또는 '스레드명[숫자] ')인지 검사한다.
  프롬프트 뒤에 출력이 붙은 조각('> 대상 출력')은 개행이 올 때까지 기다린다. }
function IsJdbPromptRaw(const Acc: RawByteString): Boolean;
var
  i, n: Integer;
begin
  Result := False;
  n := Length(Acc);
  if Acc = RawByteString('> ') then Exit(True);
  if (n < 5) or (Acc[n] <> ' ') or (Acc[n - 1] <> ']') then Exit;
  i := n - 2;
  if (Acc[i] < '0') or (Acc[i] > '9') then Exit;
  while (i >= 1) and (Acc[i] >= '0') and (Acc[i] <= '9') do
    Dec(i);
  if (i < 2) or (Acc[i] <> '[') then Exit;
  { '[' 앞은 스레드명 (공백 포함 가능: 'Reference Handler[1] ') }
  Dec(i);
  if Acc[i] = ' ' then Exit;
  while i >= 1 do
  begin
    if not (((Acc[i] >= 'a') and (Acc[i] <= 'z')) or
      ((Acc[i] >= 'A') and (Acc[i] <= 'Z')) or
      ((Acc[i] >= '0') and (Acc[i] <= '9')) or
      (Acc[i] = '_') or (Acc[i] = '-') or (Acc[i] = '.') or
      (Acc[i] = '$') or (Acc[i] = ' ')) then
      Exit;
    Dec(i);
  end;
  Result := True;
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
  { pdb/jdb 프롬프트는 개행 없이 오므로 명령 경계로 보고 따로 내보낸다.
    드라이버별로 나눠야 한다: pdb 중단 헤더('> 파일(줄)...')를 jdb 프롬프트로
    오인하거나, 대상 출력의 '(Pdb) '를 경계로 오인하면 안 된다. }
  if GPromptMode = DBG_PROMPT_PDB then
  begin
    { 프롬프트 뒤에 다음 출력이 붙어 한 조각으로 읽혀도 경계를 잃지 않게
      앞부분 프롬프트만 떼어 내고 나머지는 다음 줄로 남긴다. }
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
  end
  else if GPromptMode = DBG_PROMPT_JDB then
  begin
    { 조각 전체가 프롬프트일 때만 경계로 내보낸다. 프롬프트 뒤에 대상
      출력이 붙은 조각('> 출력')은 개행이 올 때 한 줄로 나가고,
      UI 쪽에서 프롬프트 접두사를 떼며 경계로 처리한다. }
    if IsJdbPromptRaw(Acc) then
    begin
      Push(BytesToWide(Acc));
      Acc := '';
    end;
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
  out Err: UnicodeString; PromptMode: Integer): Boolean;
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
  GPromptMode := PromptMode;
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

{ ---------------------------------------------------------------- jdb 파서 }

function JdbPromptLength(const Line: UnicodeString): Integer;
var
  i: Integer;
begin
  Result := 0;
  if Copy(Line, 1, 2) = '> ' then Exit(2);
  if Line = '>' then Exit(1);
  { 스레드 프롬프트: 스레드명[숫자] 뒤에 공백 (또는 줄 끝) }
  i := 1;
  while (i <= Length(Line)) and (Line[i] <> '[') do
  begin
    if not (((Line[i] >= 'a') and (Line[i] <= 'z')) or
      ((Line[i] >= 'A') and (Line[i] <= 'Z')) or
      ((Line[i] >= '0') and (Line[i] <= '9')) or
      (Line[i] = '_') or (Line[i] = '-') or (Line[i] = '.') or
      (Line[i] = '$') or (Line[i] = ' ')) then
      Exit;
    Inc(i);
  end;
  if (i < 2) or (i > Length(Line)) or (Line[i - 1] = ' ') then Exit;
  Inc(i);                               { '[' 다음 }
  if (i > Length(Line)) or (Line[i] < '0') or (Line[i] > '9') then Exit;
  while (i <= Length(Line)) and (Line[i] >= '0') and (Line[i] <= '9') do
    Inc(i);
  if (i > Length(Line)) or (Line[i] <> ']') then Exit;
  Inc(i);
  if i > Length(Line) then
    Result := Length(Line)              { 프롬프트만 있는 줄 }
  else if Line[i] = ' ' then
    Result := i                         { 공백까지 포함 }
  else
    Result := 0;
end;

function JdbStripPrompt(const Line: UnicodeString): UnicodeString;
var
  n: Integer;
begin
  n := JdbPromptLength(Line);
  if n > 0 then
    Result := Copy(Line, n + 1, MaxInt)
  else
    Result := Line;
end;

{ 'pkg.Class.method' 에서 소스 파일명 추정: 단순 클래스명(내부 클래스면
  바깥 클래스명) + '.java'. 패키지 경로는 호출 쪽에서 붙인다. }
function JdbClassFileName(const Func: UnicodeString): UnicodeString;
var
  cls: UnicodeString;
  i: Integer;
begin
  Result := '';
  cls := Func;
  { 마지막 '.' 뒤는 메서드명이라 버린다 }
  for i := Length(cls) downto 1 do
    if cls[i] = '.' then
    begin
      cls := Copy(cls, 1, i - 1);
      Break;
    end;
  { 패키지 부분 제거 }
  for i := Length(cls) downto 1 do
    if cls[i] = '.' then
    begin
      cls := Copy(cls, i + 1, MaxInt);
      Break;
    end;
  { 내부 클래스(Outer$Inner, Outer$1)는 바깥 클래스 파일에 있다 }
  i := Pos('$', cls);
  if i > 0 then
    cls := Copy(cls, 1, i - 1);
  if cls <> '' then
    Result := cls + '.java';
end;

function JdbParseStop(const Line: UnicodeString; out St: TMiStopped): Boolean;
var
  t, rest, num: UnicodeString;
  p, i: Integer;
begin
  Result := False;
  St.Reason := '';
  St.Func := '';
  St.FileName := '';
  St.Line := 0;
  St.ExitCode := '';
  t := Trim(JdbStripPrompt(Line));
  if Pos('Breakpoint hit: ', t) = 1 then
  begin
    St.Reason := 'breakpoint-hit';
    t := Copy(t, 17, MaxInt);
  end
  else if Pos('Step completed: ', t) = 1 then
  begin
    St.Reason := 'step';
    t := Copy(t, 17, MaxInt);
  end
  else if Pos('Method exited: ', t) = 1 then
  begin
    { 'Method exited: return value = 5, "thread=main", ...' }
    St.Reason := 'method-exited';
    p := Pos('"thread=', t);
    if p = 0 then Exit;
    t := Copy(t, p, MaxInt);
  end
  else if Pos('"thread=', t) = 1 then
    St.Reason := 'exception'            { 예외 중단의 위치 줄 }
  else
    Exit;
  { 남은 형식: "thread=main", pkg.Class.method(), line=14 bci=20 }
  p := Pos('", ', t);
  if p = 0 then Exit;
  rest := Copy(t, p + 3, MaxInt);
  p := Pos('(), line=', rest);
  if p = 0 then Exit;
  St.Func := Copy(rest, 1, p - 1);
  num := '';
  i := p + 9;                           { '(), line=' 다음 }
  while (i <= Length(rest)) and (rest[i] >= '0') and (rest[i] <= '9') do
  begin
    num := num + rest[i];
    Inc(i);
  end;
  St.Line := StrToIntDef(num, 0);
  St.FileName := JdbClassFileName(St.Func);
  Result := (St.Func <> '') and (St.Line > 0);
end;

function JdbParseFrame(const Line: UnicodeString; out Fr: TMiFrame): Boolean;
var
  t, inside, num: UnicodeString;
  i, p: Integer;
begin
  Result := False;
  Fr.Level := 0;
  Fr.Func := '';
  Fr.FileName := '';
  Fr.Line := 0;
  t := Trim(JdbStripPrompt(Line));
  if (Length(t) < 4) or (t[1] <> '[') then Exit;
  i := 2;
  num := '';
  while (i <= Length(t)) and (t[i] >= '0') and (t[i] <= '9') do
  begin
    num := num + t[i];
    Inc(i);
  end;
  if (num = '') or (i > Length(t)) or (t[i] <> ']') then Exit;
  Fr.Level := StrToIntDef(num, 1) - 1;  { jdb는 1부터, 표시는 0부터 }
  if Fr.Level < 0 then Fr.Level := 0;
  t := Trim(Copy(t, i + 1, MaxInt));
  p := Pos(' (', t);
  if p = 0 then
  begin
    Fr.Func := t;
    Exit(Fr.Func <> '');
  end;
  Fr.Func := Copy(t, 1, p - 1);
  inside := Copy(t, p + 2, MaxInt);
  if (inside <> '') and (inside[Length(inside)] = ')') then
    inside := Copy(inside, 1, Length(inside) - 1);
  { inside: 'Class.java:14' 또는 'Native method' / 'Unknown Source' 등 }
  p := 0;
  for i := Length(inside) downto 1 do
    if inside[i] = ':' then
    begin
      p := i;
      Break;
    end;
  if p > 0 then
  begin
    num := Copy(inside, p + 1, MaxInt);
    if (num <> '') and (StrToIntDef(num, 0) > 0) then
    begin
      Fr.FileName := Copy(inside, 1, p - 1);
      Fr.Line := StrToIntDef(num, 0);
    end;
  end;
  Result := Fr.Func <> '';
end;

function JdbParseVar(const Line: UnicodeString; out V: TMiVar): Boolean;
var
  t: UnicodeString;
  i: Integer;
begin
  Result := False;
  V.Name := '';
  V.Value := '';
  V.TypeName := '';
  t := Trim(JdbStripPrompt(Line));
  if t = '' then Exit;
  { 이름은 Java 식별자만 인정한다 ('Method arguments:' 같은 머리말 제외) }
  if not (((t[1] >= 'a') and (t[1] <= 'z')) or
    ((t[1] >= 'A') and (t[1] <= 'Z')) or (t[1] = '_') or (t[1] = '$')) then
    Exit;
  i := 2;
  while (i <= Length(t)) and
    (((t[i] >= 'a') and (t[i] <= 'z')) or ((t[i] >= 'A') and (t[i] <= 'Z')) or
     ((t[i] >= '0') and (t[i] <= '9')) or (t[i] = '_') or (t[i] = '$')) do
    Inc(i);
  if Copy(t, i, 3) <> ' = ' then Exit;
  V.Name := Copy(t, 1, i - 1);
  V.Value := Copy(t, i + 3, MaxInt);
  { 'instance of pkg.Class(id=123)' 에서는 타입을 따로 뽑는다 }
  if Pos('instance of ', V.Value) = 1 then
  begin
    V.TypeName := Copy(V.Value, 13, MaxInt);
    i := Pos('(', V.TypeName);
    if i > 0 then
      V.TypeName := Copy(V.TypeName, 1, i - 1);
    V.TypeName := Trim(V.TypeName);
  end;
  Result := True;
end;

function JdbBreakpointState(const Line: UnicodeString;
  out Target: UnicodeString; out Kind: Integer): Boolean;
var
  t: UnicodeString;
  p: Integer;
begin
  Result := False;
  Target := '';
  Kind := 0;
  t := Trim(JdbStripPrompt(Line));
  if Pos('Deferring breakpoint ', t) = 1 then
  begin
    Kind := 1;
    Target := Copy(t, 22, MaxInt);
  end
  else if Pos('Set breakpoint ', t) = 1 then
  begin
    Kind := 1;
    Target := Copy(t, 16, MaxInt);
  end
  else if Pos('Set deferred breakpoint ', t) = 1 then
  begin
    Kind := 1;
    Target := Copy(t, 25, MaxInt);
  end
  else if Pos('Removed: breakpoint ', t) = 1 then
  begin
    Kind := 2;
    Target := Copy(t, 21, MaxInt);
  end
  else if Pos('Unable to set breakpoint ', t) = 1 then
  begin
    Kind := 3;
    Target := Copy(t, 26, MaxInt);
  end
  else if Pos('Unable to set deferred breakpoint ', t) = 1 then
  begin
    Kind := 3;
    Target := Copy(t, 35, MaxInt);
  end
  else
    Exit;
  { 실패 응답은 '클래스:줄 : 이유' 형태라 이유 부분을 떼어 낸다 }
  p := Pos(' :', Target);
  if p > 0 then
    Target := Copy(Target, 1, p - 1);
  Target := Trim(Target);
  if (Target <> '') and (Target[Length(Target)] = '.') then
    Target := Copy(Target, 1, Length(Target) - 1);
  Result := Target <> '';
end;

function JdbSourceLineNo(const Line: UnicodeString): Integer;
var
  t, num: UnicodeString;
  i: Integer;
begin
  Result := 0;
  t := TrimLeft(JdbStripPrompt(Line));
  i := 1;
  num := '';
  while (i <= Length(t)) and (t[i] >= '0') and (t[i] <= '9') do
  begin
    num := num + t[i];
    Inc(i);
  end;
  if num = '' then Exit;
  { 줄 번호 뒤에 공백이 두 칸 이상 있어야 소스 표시 줄로 본다 }
  if Copy(t, i, 2) <> '  ' then Exit;
  Result := StrToIntDef(num, 0);
end;

initialization
  InitCriticalSection(CS);

finalization
  DoneCriticalSection(CS);

end.
