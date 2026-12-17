unit uProfile;
{ 컴파일러 프로필(profiles\*.ini) 로드, 실행 파일 탐색, 명령어 치환 }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

const
  KIND_COMMENT  = 0;
  KIND_NUMBER   = 1;
  KIND_KEYWORD  = 2;
  KIND_KEYWORD2 = 3;
  KIND_STRING   = 4;
  KIND_PREPROC  = 5;
  KIND_OPERATOR = 6;

type
  TStyleRule = record
    Style, Kind: Integer;
  end;

  TProfile = record
    Id, Name, Exts, ExeName, Candidates, IgnorePath: UnicodeString;
    BuildCmd, RunCmd: UnicodeString;
    CodeGen: UnicodeString;               { 폼 디자이너 코드 생성기 id (없으면 폼 미지원) }
    CodeExt: UnicodeString;               { 폼에서 생성하는 소스의 확장자 (없으면 Exts 의 첫 항목) }
    RunGui: UnicodeString;                { 소스에 MIDE:GUI=1 이 있을 때 쓰는 실행 명령 }
    Flags: UnicodeString;                 { {flags} 기본값 (소스에 MIDE:FLAGS= 가 없을 때) }
    Pack, PackOut, PackNote, PackDone: UnicodeString;   { 배포용 exe 만들기 (없으면 빌드 결과가 이미 exe) }
    PackGui, PackConsole: UnicodeString;  { {guiflag} 값 }
    Pause: Integer;                       { 0 안 함, 1 항상, 2 자동(콘솔 exe 일 때) }
    ErrRe: UnicodeString;
    GFile, GLine, GCol: Integer;          { 정규식 그룹 번호 }
    Lexer: AnsiString;
    Keywords: array[0..3] of AnsiString;
    Styles: array of TStyleRule;
    TabWidth: Integer;
    UseTabs: Boolean;
    ExePath: UnicodeString;               { 확인된 컴파일러 경로 }
    Debugger: UnicodeString;              { 디버거 종류 (gdb 등, 없으면 디버깅 미지원) }
    DebugBuildCmd: UnicodeString;         { 디버그 정보 포함 빌드 명령 (없으면 Build 재사용) }
    DebugExeName: UnicodeString;          { 디버거 실행 파일명 (gdb.exe 등) }
    DebugCandidates: UnicodeString;       { 디버거 후보 경로 ({exedir}/{exeroot} 치환 가능) }
    DebugExePath: UnicodeString;          { 확인된 디버거 경로 }
    Icon: UnicodeString;                  { 컴파일러별 아이콘 (templates 기준 상대 경로, {icon} 치환) }
  end;

var
  Profiles: array of TProfile;
  ProfileAppDir: UnicodeString;         { MultiIDE.exe 폴더 (끝 \ 없음, {appdir} 치환용) }

procedure LoadProfiles(const Dir: UnicodeString);
function ProfileForExt(const Ext: UnicodeString): Integer;
function ResolveExe(var P: TProfile; const Saved: UnicodeString): Boolean;
function ResolveDebugExe(var P: TProfile): Boolean;
function ExpandCmd(const Tpl: UnicodeString; const P: TProfile;
  const FilePath: UnicodeString; const AFlags: UnicodeString = ''): UnicodeString;
{ 아이콘 파일이 없을 때 빌드가 깨지지 않게 아이콘 관련 인자를 명령에서 제거한다 }
function StripMissingIconArgs(const Cmd: UnicodeString): UnicodeString;
procedure ReadDirectives(const Path: UnicodeString; out HasFlags: Boolean;
  out Flags: UnicodeString; out Gui: Boolean; out AutoFlags: UnicodeString);
function OutExePath(const FilePath: UnicodeString): UnicodeString;
function AllExtsFilter: UnicodeString;

implementation

uses
  Windows, SysUtils, uIni, uUtil, uProject;

procedure ParseStyles(const S: UnicodeString; Kind: Integer; var P: TProfile);
var
  i, st, v: Integer;
  tok: UnicodeString;
begin
  st := 1;
  for i := 1 to Length(S) + 1 do
    if (i > Length(S)) or (S[i] = ',') then
    begin
      tok := Trim(Copy(S, st, i - st));
      st := i + 1;
      v := StrToIntDef(tok, -1);
      if v >= 0 then
      begin
        SetLength(P.Styles, Length(P.Styles) + 1);
        P.Styles[High(P.Styles)].Style := v;
        P.Styles[High(P.Styles)].Kind := Kind;
      end;
    end;
end;

function IniToProfile(Ini: TIni; const Id: UnicodeString): TProfile;
const
  S = 'Profile';
var
  i: Integer;
  ps: UnicodeString;
begin
  Result.Id := Id;
  Result.Name := Ini.Get(S, 'Name', Id);
  Result.Exts := ';' + LowerCase(Ini.Get(S, 'Exts', '')) + ';';
  Result.ExeName := Ini.Get(S, 'Exe', '');
  Result.Candidates := Ini.Get(S, 'Candidates', '');
  Result.IgnorePath := Ini.Get(S, 'IgnorePath', '');
  Result.CodeGen := Ini.Get(S, 'CodeGen', '');
  Result.CodeExt := LowerCase(Ini.Get(S, 'CodeExt', ''));
  Result.RunGui := Ini.Get(S, 'RunGui', '');
  Result.Flags := Ini.Get(S, 'Flags', '');
  Result.Pack := Ini.Get(S, 'Pack', '');
  Result.PackOut := Ini.Get(S, 'PackOut', '');
  Result.PackNote := Ini.Get(S, 'PackNote', '');
  Result.PackDone := Ini.Get(S, 'PackDone', '');
  Result.PackGui := Ini.Get(S, 'PackGui', '');
  Result.PackConsole := Ini.Get(S, 'PackConsole', '');
  Result.BuildCmd := Ini.Get(S, 'Build', '');
  Result.RunCmd := Ini.Get(S, 'Run', '');
  ps := LowerCase(Ini.Get(S, 'Pause', 'auto'));
  if (ps = '1') or (ps = 'yes') then Result.Pause := 1
  else if (ps = '0') or (ps = 'no') then Result.Pause := 0
  else Result.Pause := 2;
  Result.ErrRe := Ini.Get(S, 'ErrRe', '');
  Result.GFile := Ini.GetInt(S, 'ErrFile', 1);
  Result.GLine := Ini.GetInt(S, 'ErrLine', 2);
  Result.GCol := Ini.GetInt(S, 'ErrCol', 0);
  Result.Lexer := AnsiString(Ini.Get(S, 'Lexer', ''));
  for i := 0 to 3 do
    Result.Keywords[i] := AnsiString(Ini.Get(S, 'Keywords' + IntToStr(i), ''));
  Result.TabWidth := Ini.GetInt(S, 'TabWidth', 4);
  Result.UseTabs := Ini.GetInt(S, 'UseTabs', 0) <> 0;
  Result.ExePath := '';
  Result.Debugger := LowerCase(Ini.Get(S, 'Debugger', ''));
  Result.DebugBuildCmd := Ini.Get(S, 'DebugBuild', '');
  Result.DebugExeName := Ini.Get(S, 'DebugExe', '');
  Result.DebugCandidates := Ini.Get(S, 'DebugCandidates', '');
  Result.DebugExePath := '';
  Result.Icon := Ini.Get(S, 'Icon', '');
  SetLength(Result.Styles, 0);
  ParseStyles(Ini.Get(S, 'Style.Comment', ''), KIND_COMMENT, Result);
  ParseStyles(Ini.Get(S, 'Style.Number', ''), KIND_NUMBER, Result);
  ParseStyles(Ini.Get(S, 'Style.Keyword', ''), KIND_KEYWORD, Result);
  ParseStyles(Ini.Get(S, 'Style.Keyword2', ''), KIND_KEYWORD2, Result);
  ParseStyles(Ini.Get(S, 'Style.String', ''), KIND_STRING, Result);
  ParseStyles(Ini.Get(S, 'Style.Preproc', ''), KIND_PREPROC, Result);
  ParseStyles(Ini.Get(S, 'Style.Operator', ''), KIND_OPERATOR, Result);
end;

procedure LoadProfiles(const Dir: UnicodeString);
var
  fd: TWin32FindDataW;
  h: THandle;
  names: array of UnicodeString;
  i, j: Integer;
  nm: UnicodeString;
  raw: RawByteString;
  ini: TIni;
begin
  SetLength(Profiles, 0);
  SetLength(names, 0);
  h := FindFirstFileW(PWideChar(Dir + '\*.ini'), fd);
  if h <> INVALID_HANDLE_VALUE then
  begin
    repeat
      nm := UnicodeString(PWideChar(@fd.cFileName[0]));
      SetLength(names, Length(names) + 1);
      j := High(names);
      while (j > 0) and (UnicodeCompareText(names[j - 1], nm) > 0) do
      begin
        names[j] := names[j - 1];
        Dec(j);
      end;
      names[j] := nm;
    until not FindNextFileW(h, fd);
    Windows.FindClose(h);
  end;
  for i := 0 to High(names) do
  begin
    if not ReadFileBytes(Dir + '\' + names[i], raw) then Continue;
    ini := TIni.Create;
    try
      ini.LoadFromBytes(raw);
      SetLength(Profiles, Length(Profiles) + 1);
      Profiles[High(Profiles)] := IniToProfile(ini, BaseOf(names[i]));
    finally
      ini.Free;
    end;
  end;
end;

function ProfileForExt(const Ext: UnicodeString): Integer;
var
  i: Integer;
  e: UnicodeString;
begin
  e := ';' + LowerCase(Ext) + ';';
  for i := 0 to High(Profiles) do
    if Pos(e, Profiles[i].Exts) > 0 then
      Exit(i);
  Result := -1;
end;

function ResolveExe(var P: TProfile; const Saved: UnicodeString): Boolean;
var
  i, st: Integer;
  list, c, r: UnicodeString;
begin
  P.ExePath := '';
  if (Saved <> '') and FileExists(Saved) then
  begin
    P.ExePath := Saved;
    Exit(True);
  end;
  list := P.Candidates;
  st := 1;
  for i := 1 to Length(list) + 1 do
    if (i > Length(list)) or (list[i] = ';') then
    begin
      c := Trim(Copy(list, st, i - st));
      st := i + 1;
      if c = '' then Continue;
      c := ExpandEnv(c);
      r := '';
      if (Pos('*', c) > 0) or (Pos('?', c) > 0) then
        r := GlobFirst(c)
      else if FileExists(c) then
        r := c;
      if r <> '' then
      begin
        P.ExePath := r;
        Exit(True);
      end;
    end;
  if P.ExeName <> '' then
    P.ExePath := FindInPath(P.ExeName, P.IgnorePath);
  Result := P.ExePath <> '';
end;

{ 디버거 실행 파일 탐색: 컴파일러 폴더 -> DebugCandidates -> PATH 순서.
  후보 경로의 {exedir}/{exeroot} 는 컴파일러 경로 기준으로 치환한다. }
function ResolveDebugExe(var P: TProfile): Boolean;
var
  i, st: Integer;
  list, c, r: UnicodeString;
begin
  P.DebugExePath := '';
  if P.DebugExeName = '' then Exit(False);
  if P.ExePath <> '' then
  begin
    c := DirOf(P.ExePath) + '\' + P.DebugExeName;
    if FileExists(c) then
    begin
      P.DebugExePath := c;
      Exit(True);
    end;
  end;
  list := P.DebugCandidates;
  st := 1;
  for i := 1 to Length(list) + 1 do
    if (i > Length(list)) or (list[i] = ';') then
    begin
      c := Trim(Copy(list, st, i - st));
      st := i + 1;
      if c = '' then Continue;
      if P.ExePath <> '' then
      begin
        c := UnicodeStringReplace(c, '{exeroot}', DirOf(DirOf(P.ExePath)),
          [rfReplaceAll, rfIgnoreCase]);
        c := UnicodeStringReplace(c, '{exedir}', DirOf(P.ExePath),
          [rfReplaceAll, rfIgnoreCase]);
      end;
      c := ExpandEnv(c);
      r := '';
      if (Pos('*', c) > 0) or (Pos('?', c) > 0) then
        r := GlobFirst(c)
      else if FileExists(c) then
        r := c;
      if r <> '' then
      begin
        P.DebugExePath := r;
        Exit(True);
      end;
    end;
  P.DebugExePath := FindInPath(P.DebugExeName, '');
  Result := P.DebugExePath <> '';
end;

function OutExePath(const FilePath: UnicodeString): UnicodeString;
begin
  Result := ProjectOutPath(FilePath);
  if Result <> '' then Exit;   { 프로젝트: bin\<플랫폼>\<구성> }
  Result := DirOf(FilePath) + '\' + BaseOf(FilePath) + '.exe';
end;

// 자리표시자 치환: exe, exedir, exeroot, appdir, icon, file, dir, name, out (중괄호로 감쌈)
function ExpandCmd(const Tpl: UnicodeString; const P: TProfile;
  const FilePath: UnicodeString; const AFlags: UnicodeString): UnicodeString;
var
  exedir, exeroot: UnicodeString;
begin
  exedir := DirOf(P.ExePath);
  exeroot := DirOf(exedir);
  Result := Tpl;
  Result := UnicodeStringReplace(Result, '{flags}', AFlags, [rfReplaceAll, rfIgnoreCase]);
  Result := UnicodeStringReplace(Result, '{appdir}', ProfileAppDir, [rfReplaceAll, rfIgnoreCase]);
  if P.Icon <> '' then
    Result := UnicodeStringReplace(Result, '{icon}', ProfileAppDir + '\templates\' + P.Icon, [rfReplaceAll, rfIgnoreCase])
  else
    Result := UnicodeStringReplace(Result, '{icon}', '', [rfReplaceAll, rfIgnoreCase]);
  Result := UnicodeStringReplace(Result, '{exeroot}', exeroot, [rfReplaceAll, rfIgnoreCase]);
  Result := UnicodeStringReplace(Result, '{exedir}', exedir, [rfReplaceAll, rfIgnoreCase]);
  Result := UnicodeStringReplace(Result, '{exe}', P.ExePath, [rfReplaceAll, rfIgnoreCase]);
  Result := UnicodeStringReplace(Result, '{file}', FilePath, [rfReplaceAll, rfIgnoreCase]);
  Result := UnicodeStringReplace(Result, '{dir}', DirOf(FilePath), [rfReplaceAll, rfIgnoreCase]);
  Result := UnicodeStringReplace(Result, '{name}', BaseOf(FilePath), [rfReplaceAll, rfIgnoreCase]);
  Result := UnicodeStringReplace(Result, '{out}', OutExePath(FilePath), [rfReplaceAll, rfIgnoreCase]);
end;

{ 아이콘/리소스 파일이 없을 때 빌드가 깨지지 않게 관련 인자를 제거한다.
  대상: /win32icon:경로, --icon 경로, --add-data "경로;대상",
        따옴표로 감싼 .rc/.res 인자. 파일이 있으면 그대로 둔다. }
function StripMissingIconArgs(const Cmd: UnicodeString): UnicodeString;
var
  low, val, chk: UnicodeString;
  i, p, q, tstart, vstart, vend: Integer;

  { p 위치부터 값(따옴표 또는 공백 전까지)을 읽어 val/vend 를 채운다 }
  procedure ReadValue(FromPos: Integer);
  begin
    vstart := FromPos;
    while (vstart <= Length(Result)) and (Result[vstart] = ' ') do Inc(vstart);
    if (vstart <= Length(Result)) and (Result[vstart] = '"') then
    begin
      vend := vstart + 1;
      while (vend <= Length(Result)) and (Result[vend] <> '"') do Inc(vend);
      val := Copy(Result, vstart + 1, vend - vstart - 1);
      if vend <= Length(Result) then Inc(vend);   { 닫는 따옴표 다음 위치 }
    end
    else
    begin
      vend := vstart;
      while (vend <= Length(Result)) and (Result[vend] <> ' ') do Inc(vend);
      val := Copy(Result, vstart, vend - vstart);
    end;
  end;

  { tstart..vend-1 구간을 앞 공백 하나와 함께 지운다 }
  procedure DropToken;
  var
    a: Integer;
  begin
    a := tstart;
    if (a > 1) and (Result[a - 1] = ' ') then Dec(a);
    Delete(Result, a, vend - a);
    low := LowerCase(Result);
  end;

begin
  Result := Cmd;
  low := LowerCase(Result);
  { 키워드 인자: /win32icon: / --icon / --add-data }
  i := 1;
  while i <= Length(low) do
  begin
    p := 0;
    q := Pos('/win32icon:', Copy(low, i, MaxInt));
    if q > 0 then p := i + q - 1;
    q := Pos('--add-data', Copy(low, i, MaxInt));
    if (q > 0) and ((p = 0) or (i + q - 1 < p)) then p := i + q - 1;
    q := Pos('--icon', Copy(low, i, MaxInt));
    if (q > 0) and ((p = 0) or (i + q - 1 < p)) then p := i + q - 1;
    if p = 0 then Break;
    tstart := p;
    if Copy(low, p, 11) = '/win32icon:' then
      ReadValue(p + 11)
    else if Copy(low, p, 10) = '--add-data' then
    begin
      q := p + 10;
      if (q <= Length(Result)) and (Result[q] = '=') then Inc(q);
      ReadValue(q);
    end
    else
    begin
      q := p + 6;
      if (q <= Length(Result)) and (Result[q] = '=') then Inc(q);
      ReadValue(q);
    end;
    chk := val;
    q := Pos(';', chk);
    if q > 0 then chk := Copy(chk, 1, q - 1);   { --add-data 의 경로 부분만 }
    if (chk <> '') and FileExists(chk) then
      i := vend
    else
    begin
      DropToken;
      i := tstart;
      if i > Length(low) then Break;
    end;
  end;
  { 따옴표로 감싼 .rc/.res 인자 }
  i := 1;
  while i <= Length(Result) do
  begin
    p := Pos('"', Copy(Result, i, MaxInt));
    if p = 0 then Break;
    tstart := i + p - 1;
    ReadValue(tstart);
    low := LowerCase(val);
    if (((Length(low) >= 3) and (Copy(low, Length(low) - 2, 3) = '.rc')) or
        ((Length(low) >= 4) and (Copy(low, Length(low) - 3, 4) = '.res'))) and
       not FileExists(val) then
    begin
      { cobc 의 -Q "...res" 형태는 -Q 까지 함께 지워야 다음 인자를 먹지 않는다 }
      if (tstart > 3) and (Copy(Result, tstart - 3, 3) = '-Q ') then
        tstart := tstart - 3;
      DropToken;
    end
    else
      i := vend;
  end;
end;

{ 소스 앞부분의 지시문 읽기:  MIDE:FLAGS=<빌드 옵션>   MIDE:AUTOFLAGS=<디자이너가 정하는 추가 옵션>
  MIDE:GUI=1 (GUI 프로그램: 실행 후 대기하지 않음) }
function DirectiveValue(const D: RawByteString; const Key: RawByteString; out Found: Boolean): UnicodeString;
var
  p, q: Integer;
  line: RawByteString;
  t: UnicodeString;
begin
  Result := '';
  Found := False;
  p := Pos(Key, D);
  if p = 0 then Exit;
  Found := True;
  p := p + Length(Key);
  q := p;
  while (q <= Length(D)) and (D[q] <> #13) and (D[q] <> #10) do
    Inc(q);
  line := Copy(D, p, q - p);
  t := BytesToWide(line);
  q := Pos('*/', t);
  if q > 0 then t := Copy(t, 1, q - 1);
  Result := Trim(t);
end;

procedure ReadDirectives(const Path: UnicodeString; out HasFlags: Boolean;
  out Flags: UnicodeString; out Gui: Boolean; out AutoFlags: UnicodeString);
var
  d: RawByteString;
  f: Boolean;
begin
  HasFlags := False;
  Flags := '';
  AutoFlags := '';
  Gui := False;
  if not ReadFileBytes(Path, d, 8192) then Exit;
  Gui := Pos('MIDE:GUI=1', d) > 0;
  Flags := DirectiveValue(d, 'MIDE:FLAGS=', HasFlags);
  AutoFlags := DirectiveValue(d, 'MIDE:AUTOFLAGS=', f);
end;

// 열기 대화상자 필터 문자열(*.pas;*.pp;...) 생성
function AllExtsFilter: UnicodeString;
var
  i, j, st: Integer;
  e: UnicodeString;
begin
  Result := '';
  for i := 0 to High(Profiles) do
  begin
    e := Profiles[i].Exts;
    st := 1;
    for j := 1 to Length(e) do
      if e[j] = ';' then
      begin
        if j > st then
        begin
          if Result <> '' then Result := Result + ';';
          Result := Result + '*.' + Copy(e, st, j - st);
        end;
        st := j + 1;
      end;
  end;
  if Result = '' then Result := '*.*';
end;

end.
