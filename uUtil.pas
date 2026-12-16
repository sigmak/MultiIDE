unit uUtil;
{ 파일 입출력, 인코딩 판별, 경로 검색 등 Win32 유틸 }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  Windows, SysUtils;

function ReadFileBytes(const Path: UnicodeString; out Data: RawByteString;
  MaxBytes: DWORD = 0): Boolean;
function WriteFileBytes(const Path: UnicodeString; const Data: RawByteString): Boolean;
function IsValidUtf8(const S: RawByteString): Boolean;
function BytesToWide(const S: RawByteString): UnicodeString;
function GetEnvW(const Name: UnicodeString): UnicodeString;
function ExpandEnv(const S: UnicodeString): UnicodeString;
function GlobFirst(const Pattern: UnicodeString): UnicodeString;
function FindInPath(const ExeName, IgnoreSub: UnicodeString): UnicodeString;
function IsConsoleExe(const Path: UnicodeString): Boolean;
function DirOf(const Path: UnicodeString): UnicodeString;      { 끝 \ 없음 }
function NameOf(const Path: UnicodeString): UnicodeString;     { 파일명 }
function BaseOf(const Path: UnicodeString): UnicodeString;     { 확장자 없는 파일명 }
function ExtOf(const Path: UnicodeString): UnicodeString;      { 소문자, 점 없음 }
function FullPath(const Path: UnicodeString): UnicodeString;
function FileSizeOf(const Path: UnicodeString): Int64;     { 없으면 -1 }

implementation

function ReadFileBytes(const Path: UnicodeString; out Data: RawByteString;
  MaxBytes: DWORD): Boolean;
var
  h: THandle;
  sz, got: DWORD;
begin
  Result := False;
  Data := '';
  h := CreateFileW(PWideChar(Path), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE,
    nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if h = INVALID_HANDLE_VALUE then Exit;
  try
    sz := GetFileSize(h, nil);
    if sz = INVALID_FILE_SIZE then Exit;
    if (MaxBytes > 0) and (sz > MaxBytes) then sz := MaxBytes;
    SetLength(Data, sz);
    if sz > 0 then
    begin
      got := 0;
      if not ReadFile(h, Data[1], sz, got, nil) then Exit;
      if got < sz then SetLength(Data, got);
    end;
    Result := True;
  finally
    CloseHandle(h);
  end;
end;

function WriteFileBytes(const Path: UnicodeString; const Data: RawByteString): Boolean;
var
  h: THandle;
  wr: DWORD;
begin
  Result := False;
  h := CreateFileW(PWideChar(Path), GENERIC_WRITE, 0, nil, CREATE_ALWAYS,
    FILE_ATTRIBUTE_NORMAL, 0);
  if h = INVALID_HANDLE_VALUE then Exit;
  try
    wr := 0;
    if Length(Data) > 0 then
    begin
      if not WriteFile(h, Data[1], Length(Data), wr, nil) then Exit;
      if wr <> DWORD(Length(Data)) then Exit;
    end;
    Result := True;
  finally
    CloseHandle(h);
  end;
end;

function IsValidUtf8(const S: RawByteString): Boolean;
var
  i, n, need: Integer;
  c: Byte;
begin
  Result := True;
  n := Length(S);
  i := 1;
  while i <= n do
  begin
    c := Byte(S[i]);
    if c < $80 then
      need := 0
    else if (c >= $C2) and (c <= $DF) then
      need := 1
    else if (c >= $E0) and (c <= $EF) then
      need := 2
    else if (c >= $F0) and (c <= $F4) then
      need := 3
    else
      Exit(False);
    if i + need > n then Exit(False);
    while need > 0 do
    begin
      Inc(i);
      if (Byte(S[i]) and $C0) <> $80 then Exit(False);
      Dec(need);
    end;
    Inc(i);
  end;
end;

{ 컴파일러 출력 변환: UTF-8이면 UTF-8, 아니면 OEM 코드페이지 }
function BytesToWide(const S: RawByteString): UnicodeString;
var
  n: Integer;
begin
  Result := '';
  if Length(S) = 0 then Exit;
  if IsValidUtf8(S) then
  begin
    Result := UTF8Decode(S);
    Exit;
  end;
  n := MultiByteToWideChar(CP_OEMCP, 0, PAnsiChar(S), Length(S), nil, 0);
  if n <= 0 then Exit;
  SetLength(Result, n);
  MultiByteToWideChar(CP_OEMCP, 0, PAnsiChar(S), Length(S), PWideChar(Result), n);
end;

function GetEnvW(const Name: UnicodeString): UnicodeString;
var
  n: DWORD;
begin
  n := GetEnvironmentVariableW(PWideChar(Name), nil, 0);
  if n = 0 then Exit('');
  SetLength(Result, n);
  n := GetEnvironmentVariableW(PWideChar(Name), PWideChar(Result), n);
  SetLength(Result, n);
end;

function ExpandEnv(const S: UnicodeString): UnicodeString;
var
  n: DWORD;
begin
  n := ExpandEnvironmentStringsW(PWideChar(S), nil, 0);
  if n = 0 then Exit(S);
  SetLength(Result, n);
  n := ExpandEnvironmentStringsW(PWideChar(S), PWideChar(Result), n);
  if n = 0 then Exit(S);
  SetLength(Result, n - 1);
end;

type
  TWArr = array of UnicodeString;

function SplitBy(const P: UnicodeString; Sep: WideChar): TWArr;
var
  i, st: Integer;
begin
  SetLength(Result, 0);
  st := 1;
  for i := 1 to Length(P) + 1 do
    if (i > Length(P)) or (P[i] = Sep) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Copy(P, st, i - st);
      st := i + 1;
    end;
end;

function GlobRec(const Base: UnicodeString; const Segs: TWArr; Idx: Integer): UnicodeString;
var
  fd: TWin32FindDataW;
  h: THandle;
  names: TWArr;
  i, j: Integer;
  seg, nm, r: UnicodeString;
begin
  Result := '';
  if Idx > High(Segs) then
  begin
    if FileExists(Base) then Result := Base;
    Exit;
  end;
  seg := Segs[Idx];
  if (Pos('*', seg) = 0) and (Pos('?', seg) = 0) then
    Exit(GlobRec(Base + '\' + seg, Segs, Idx + 1));
  SetLength(names, 0);
  h := FindFirstFileW(PWideChar(Base + '\' + seg), fd);
  if h <> INVALID_HANDLE_VALUE then
  begin
    repeat
      nm := UnicodeString(PWideChar(@fd.cFileName[0]));
      if (nm <> '.') and (nm <> '..') then
      begin
        { 오름차순 삽입 정렬 }
        SetLength(names, Length(names) + 1);
        j := High(names);
        while (j > 0) and (UnicodeCompareText(names[j - 1], nm) > 0) do
        begin
          names[j] := names[j - 1];
          Dec(j);
        end;
        names[j] := nm;
      end;
    until not FindNextFileW(h, fd);
    Windows.FindClose(h);
  end;
  { 가장 높은(최신 버전) 항목부터 시도 }
  for i := High(names) downto 0 do
  begin
    r := GlobRec(Base + '\' + names[i], Segs, Idx + 1);
    if r <> '' then Exit(r);
  end;
end;

{ 경로 중 * ? 를 하나 이상의 폴더 단계에서 허용. 최신(사전순 마지막) 일치 반환 }
function GlobFirst(const Pattern: UnicodeString): UnicodeString;
var
  segs: TWArr;
begin
  segs := SplitBy(Pattern, '\');
  if Length(segs) < 2 then Exit('');
  Result := GlobRec(segs[0], segs, 1);
end;

function FindInPath(const ExeName, IgnoreSub: UnicodeString): UnicodeString;
var
  dirs: TWArr;
  i: Integer;
  cand: UnicodeString;
begin
  Result := '';
  dirs := SplitBy(GetEnvW('PATH'), ';');
  for i := 0 to High(dirs) do
  begin
    if dirs[i] = '' then Continue;
    cand := IncludeTrailingPathDelimiter(dirs[i]) + ExeName;
    if (IgnoreSub <> '') and (Pos(LowerCase(IgnoreSub), LowerCase(cand)) > 0) then Continue;
    if FileExists(cand) then Exit(cand);
  end;
end;

{ PE 헤더의 Subsystem 이 3(CUI) 이면 콘솔 프로그램 }
function IsConsoleExe(const Path: UnicodeString): Boolean;
var
  d: RawByteString;
  pe, o: Integer;
  function U32(off: Integer): Cardinal;
  begin
    Result := Byte(d[off + 1]) or (Cardinal(Byte(d[off + 2])) shl 8) or
      (Cardinal(Byte(d[off + 3])) shl 16) or (Cardinal(Byte(d[off + 4])) shl 24);
  end;
begin
  Result := False;
  if not ReadFileBytes(Path, d, 4096) then Exit;
  if Length(d) < $100 then Exit;
  if (d[1] <> 'M') or (d[2] <> 'Z') then Exit;
  pe := Integer(U32($3C));
  if (pe <= 0) or (pe + 100 > Length(d)) then Exit;
  if (d[pe + 1] <> 'P') or (d[pe + 2] <> 'E') then Exit;
  o := pe + 24 + 68;                  { OptionalHeader + 68 = Subsystem (PE32/PE32+ 공통) }
  Result := (Byte(d[o + 1]) or (Byte(d[o + 2]) shl 8)) = 3;
end;

function DirOf(const Path: UnicodeString): UnicodeString;
var
  i: Integer;
begin
  for i := Length(Path) downto 1 do
    if (Path[i] = '\') or (Path[i] = '/') then
      Exit(Copy(Path, 1, i - 1));
  Result := '';
end;

function NameOf(const Path: UnicodeString): UnicodeString;
var
  i: Integer;
begin
  for i := Length(Path) downto 1 do
    if (Path[i] = '\') or (Path[i] = '/') then
      Exit(Copy(Path, i + 1, MaxInt));
  Result := Path;
end;

function BaseOf(const Path: UnicodeString): UnicodeString;
var
  n: UnicodeString;
  i: Integer;
begin
  n := NameOf(Path);
  for i := Length(n) downto 2 do
    if n[i] = '.' then
      Exit(Copy(n, 1, i - 1));
  Result := n;
end;

function ExtOf(const Path: UnicodeString): UnicodeString;
var
  n: UnicodeString;
  i: Integer;
begin
  n := NameOf(Path);
  for i := Length(n) downto 2 do
    if n[i] = '.' then
      Exit(LowerCase(Copy(n, i + 1, MaxInt)));
  Result := '';
end;

function FullPath(const Path: UnicodeString): UnicodeString;
var
  buf: array[0..1023] of WideChar;
  n: DWORD;
  fp: PWideChar;
begin
  n := GetFullPathNameW(PWideChar(Path), Length(buf), @buf[0], fp);
  if (n = 0) or (n >= Length(buf)) then Exit(Path);
  Result := UnicodeString(PWideChar(@buf[0]));
end;

function FileSizeOf(const Path: UnicodeString): Int64;
var
  fd: TWin32FindDataW;
  h: THandle;
begin
  Result := -1;
  h := FindFirstFileW(PWideChar(Path), fd);
  if h = INVALID_HANDLE_VALUE then Exit;
  Result := (Int64(fd.nFileSizeHigh) shl 32) or fd.nFileSizeLow;
  Windows.FindClose(h);
end;

end.
