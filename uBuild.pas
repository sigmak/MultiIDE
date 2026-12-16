unit uBuild;
{ 컴파일러를 별도 스레드에서 실행하고 출력(stdout+stderr)을 줄 단위로 큐에 쌓는다 }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  Windows;

const
  WM_BUILD_LINES = WM_APP + 1;   { 새 출력 줄이 있음 }
  WM_BUILD_DONE  = WM_APP + 2;   { 종료, wParam = 종료 코드 }

var
  BuildBusy: Boolean = False;

procedure StartCapture(Wnd: HWND; const CmdLine, Dir: UnicodeString);
procedure StopCapture;
function PopLine(out S: UnicodeString): Boolean;
function LaunchProgram(const CmdLine, Dir: UnicodeString; NewConsole: Boolean): Boolean;

implementation

uses
  SysUtils, uUtil;

var
  CS: TRTLCriticalSection;
  Q: array of UnicodeString;
  QHead: Integer = 0;
  QCount: Integer = 0;
  GWnd: HWND;
  GCmd, GDir: UnicodeString;
  GProc: THandle = 0;
  GExit: DWORD = 0;

procedure Push(const S: UnicodeString);
begin
  EnterCriticalSection(CS);
  try
    if QCount >= Length(Q) then
      SetLength(Q, Length(Q) + 256);
    Q[QCount] := S;
    Inc(QCount);
  finally
    LeaveCriticalSection(CS);
  end;
  PostMessageW(GWnd, WM_BUILD_LINES, 0, 0);
end;

function PopLine(out S: UnicodeString): Boolean;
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
  p: Integer;
  line: RawByteString;
begin
  repeat
    p := Pos(#10, Acc);
    if p = 0 then Break;
    line := Copy(Acc, 1, p - 1);
    Delete(Acc, 1, p);
    if (Length(line) > 0) and (line[Length(line)] = #13) then
      SetLength(line, Length(line) - 1);
    Push(BytesToWide(line));
  until False;
  if Final and (Length(Acc) > 0) then
  begin
    Push(BytesToWide(Acc));
    Acc := '';
  end;
end;

function RunCapture(const CmdLine, Dir: UnicodeString): DWORD;
var
  sa: TSecurityAttributes;
  hRead, hWrite, hNul: THandle;
  si: TStartupInfoW;
  pi: TProcessInformation;
  cl: UnicodeString;
  buf: array[0..4095] of Byte;
  n: DWORD;
  acc: RawByteString;
  ok: Boolean;
  piece: RawByteString;
begin
  Result := DWORD(-1);
  sa.nLength := SizeOf(sa);
  sa.bInheritHandle := True;
  sa.lpSecurityDescriptor := nil;
  if not CreatePipe(hRead, hWrite, @sa, 0) then
  begin
    Push('파이프를 만들 수 없습니다.');
    Exit;
  end;
  SetHandleInformation(hRead, HANDLE_FLAG_INHERIT, 0);
  hNul := CreateFileW('NUL', GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE, @sa,
    OPEN_EXISTING, 0, 0);
  FillChar(si, SizeOf(si), 0);
  si.cb := SizeOf(si);
  si.dwFlags := STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW;
  si.wShowWindow := SW_HIDE;
  si.hStdInput := hNul;
  si.hStdOutput := hWrite;
  si.hStdError := hWrite;
  FillChar(pi, SizeOf(pi), 0);
  cl := CmdLine;
  UniqueString(cl);                     { CreateProcessW 는 버퍼를 수정할 수 있음 }
  ok := CreateProcessW(nil, PWideChar(cl), nil, nil, True, CREATE_NO_WINDOW, nil,
    PWideChar(Dir), @si, @pi);
  CloseHandle(hWrite);
  if hNul <> INVALID_HANDLE_VALUE then CloseHandle(hNul);
  if not ok then
  begin
    Push('프로세스를 시작할 수 없습니다 (오류 ' + IntToStr(GetLastError) + ').');
    CloseHandle(hRead);
    Exit;
  end;
  EnterCriticalSection(CS);
  GProc := pi.hProcess;
  LeaveCriticalSection(CS);
  acc := '';
  while True do
  begin
    n := 0;
    if not ReadFile(hRead, buf[0], SizeOf(buf), n, nil) then Break;
    if n = 0 then Break;
    SetString(piece, PAnsiChar(@buf[0]), n);
    acc := acc + piece;
    FlushLines(acc, False);
  end;
  FlushLines(acc, True);
  WaitForSingleObject(pi.hProcess, INFINITE);
  n := 0;
  GetExitCodeProcess(pi.hProcess, n);
  Result := n;
  EnterCriticalSection(CS);
  GProc := 0;
  LeaveCriticalSection(CS);
  CloseHandle(pi.hProcess);
  CloseHandle(pi.hThread);
  CloseHandle(hRead);
end;

function CaptureThread(P: Pointer): PtrInt;
begin
  GExit := RunCapture(GCmd, GDir);
  BuildBusy := False;
  PostMessageW(GWnd, WM_BUILD_DONE, WPARAM(GExit), 0);
  Result := 0;
end;

procedure StartCapture(Wnd: HWND; const CmdLine, Dir: UnicodeString);
var
  tid: TThreadID;
  h: TThreadID;
begin
  GWnd := Wnd;
  GCmd := CmdLine;
  GDir := Dir;
  BuildBusy := True;
  h := BeginThread(@CaptureThread, nil, tid);
  if h = 0 then
  begin
    BuildBusy := False;
    Push('스레드를 시작할 수 없습니다.');
    PostMessageW(GWnd, WM_BUILD_DONE, WPARAM(DWORD(-1)), 0);
  end
  else
    CloseHandle(h);
end;

procedure StopCapture;
begin
  EnterCriticalSection(CS);
  try
    if GProc <> 0 then
      TerminateProcess(GProc, 1);
  finally
    LeaveCriticalSection(CS);
  end;
end;

{ 빌드 결과 실행: 새 콘솔 창에서 시작하고 기다리지 않는다 }
function LaunchProgram(const CmdLine, Dir: UnicodeString; NewConsole: Boolean): Boolean;
var
  si: TStartupInfoW;
  pi: TProcessInformation;
  cl: UnicodeString;
  fl: DWORD;
begin
  FillChar(si, SizeOf(si), 0);
  si.cb := SizeOf(si);
  FillChar(pi, SizeOf(pi), 0);
  cl := CmdLine;
  UniqueString(cl);
  fl := 0;
  if NewConsole then fl := CREATE_NEW_CONSOLE;
  Result := CreateProcessW(nil, PWideChar(cl), nil, nil, False, fl, nil,
    PWideChar(Dir), @si, @pi);
  if Result then
  begin
    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);
  end;
end;

initialization
  InitCriticalSection(CS);

finalization
  DoneCriticalSection(CS);

end.
