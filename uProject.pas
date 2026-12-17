unit uProject;
{ 프로젝트 폴더 생성과 .mproj 읽기. 컴파일러별 차이는 이 유닛에 모은다. }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

function CreateProject(const Root, Name: UnicodeString; Prof: Integer; Gui: Boolean;
  out MainPath, Err: UnicodeString): Boolean;
function ProjectProfile(const FilePath: UnicodeString): Integer;
function ProjectMain(const ProjFile: UnicodeString): UnicodeString;
{ FilePath 가 프로젝트 파일이면 빌드할 메인 소스, 아니면 '' }
function ProjectBuildFile(const FilePath: UnicodeString): UnicodeString;
{ 빌드 명령의 "메인" 뒤에 같은 폴더의 다른 소스를 덧붙인다 }
function AddSources(const Cmd, MainFile: UnicodeString; Prof: Integer): UnicodeString;
function AddFileFilter(Prof: Integer; out DefExt: UnicodeString): UnicodeString;
function NewFileText(const Path: UnicodeString): RawByteString;
function ProjectOutPath(const FilePath: UnicodeString): UnicodeString;

var
  BuildConfig: UnicodeString = 'Release';   { 또는 'Debug' }

implementation

uses
  SysUtils, uUtil, uIni, uProfile, uNewProject;

procedure Layout(const Exe: UnicodeString; out Ext, SubDir, Ignore: UnicodeString);
var
  e: UnicodeString;
begin
  e := LowerCase(Exe);
  SubDir := '';
  Ignore := '*.exe';
  if e = 'fpc.exe' then begin Ext := 'pas'; SubDir := 'units'; Ignore := '*.exe *.o *.ppu'; end
  else if e = 'fbc.exe' then begin Ext := 'bas'; SubDir := 'inc'; Ignore := '*.exe *.o'; end
  else if e = 'bcc32.exe' then begin Ext := 'c'; SubDir := 'include'; Ignore := '*.exe *.obj *.tds'; end
  else if (e = 'g95.exe') or (e = 'gfortran.exe') then begin Ext := 'f90'; Ignore := '*.exe *.o *.mod'; end
  else if e = 'javac.exe' then begin Ext := 'java'; Ignore := '*.class *.jar'; end
  else if e = 'python.exe' then begin Ext := 'py'; Ignore := '__pycache__/ build/ dist/ *.spec'; end
  else if e = 'cobc.exe' then begin Ext := 'cob'; SubDir := 'copy'; end
  else if e = 'csc.exe' then Ext := 'cs'
  else if e = 'vbc.exe' then Ext := 'vb'
  else Ext := 'txt';
end;

function CreateProject(const Root, Name: UnicodeString; Prof: Integer; Gui: Boolean;
  out MainPath, Err: UnicodeString): Boolean;
var
  dir, ext, sub, ign: UnicodeString;
  src: UnicodeString;
  ini: TIni;
  ok: Boolean;
begin
  Result := False;
  Err := '';
  dir := IncludeTrailingPathDelimiter(Root) + Name;
  if DirectoryExists(dir) or FileExists(dir) then
  begin
    Err := '같은 이름의 폴더가 이미 있습니다:' + #13#10 + dir;
    Exit;
  end;
  Layout(Profiles[Prof].ExeName, ext, sub, ign);
  ok := ForceDirectories(dir + '\assets');
  if ok and (sub <> '') then ok := ForceDirectories(dir + '\' + sub);
  if not ok then
  begin
    Err := '폴더를 만들 수 없습니다:' + #13#10 + dir;
    Exit;
  end;

  if Gui then MainPath := dir + '\' + Name + '.mfm'
  else if (ext = 'c') then MainPath := dir + '\main.c'
  else if (ext = 'cs') or (ext = 'vb') then MainPath := dir + '\Program.' + ext
  else MainPath := dir + '\' + Name + '.' + ext;

  ini := TIni.Create;
  try
    ini.SetValue('Project', 'Name', Name);
    ini.SetValue('Project', 'Compiler', Profiles[Prof].Id);
    if Gui then ini.SetValue('Project', 'Type', 'gui')
    else ini.SetValue('Project', 'Type', 'console');
    ini.SetValue('Project', 'Main', ExtractFileName(MainPath));
    ok := WriteFileBytes(dir + '\' + Name + '.mproj', ini.SaveToBytes);
  finally
    ini.Free;
  end;

  ok := ok and WriteFileBytes(dir + '\.gitignore',
    UTF8Encode(UnicodeString(StringReplace(ign, ' ', #13#10, [rfReplaceAll])) + #13#10 + 'bin/' + #13#10 + 'obj/' + #13#10));

  if ok and not Gui then   { GUI 의 .mfm 과 소스는 폼 저장 기능이 만든다 }
  begin
    src := UnicodeString(ConsoleTemplate(Profiles[Prof].ExeName));
    src := StringReplace(src, '// Save as Main.java' + #13#10, '', []);
    src := StringReplace(src, 'class Main', 'class ' + Name, []);
    src := StringReplace(src, 'project1', Name, [rfReplaceAll, rfIgnoreCase]);
    if ext = 'pas' then
      src := StringReplace(src, 'begin', '{$UNITPATH units}' + #13#10 + 'begin', []);
    if ext = 'c' then src := '#include "main.h"' + #13#10 + src;
    ok := WriteFileBytes(MainPath, UTF8Encode(src));
  end;

  { 컴파일러별 동반 파일 }
  if ok and (ext = 'c') then
  begin
    if Gui then src := dir + '\' + Name + '.h' else src := dir + '\main.h';
    ok := WriteFileBytes(src, NewFileText(src));
  end;
  if ok and (ext = 'vb') then
    ok := WriteFileBytes(dir + '\Module1.bas', NewFileText(dir + '\Module1.bas'));

  if not ok then Err := '프로젝트 파일을 저장할 수 없습니다:' + #13#10 + dir;
  Result := ok;
end;

function ReadProject(const ProjFile, Key: UnicodeString): UnicodeString;
var
  ini: TIni;
  raw: RawByteString;
begin
  Result := '';
  if not ReadFileBytes(ProjFile, raw) then Exit;
  ini := TIni.Create;
  try
    ini.LoadFromBytes(raw);
    Result := ini.Get('Project', Key);
  finally
    ini.Free;
  end;
end;

function ProjectProfile(const FilePath: UnicodeString): Integer;
var
  dir, id: UnicodeString;
  sr: TUnicodeSearchRec;
  i: Integer;
begin
  Result := -1;
  dir := ExtractFilePath(FilePath);
  if FindFirst(dir + '*.mproj', faAnyFile, sr) <> 0 then Exit;
  id := ReadProject(dir + sr.Name, 'Compiler');
  FindClose(sr);
  for i := 0 to High(Profiles) do
    if SameText(Profiles[i].Id, id) then Exit(i);
end;

function ProjectMain(const ProjFile: UnicodeString): UnicodeString;
var
  m: UnicodeString;
begin
  Result := '';
  m := ReadProject(ProjFile, 'Main');
  if m <> '' then Result := ExtractFilePath(ProjFile) + m;
end;

function ProjectBuildFile(const FilePath: UnicodeString): UnicodeString;
var
  sr: TUnicodeSearchRec;
  main, ext, sub, ign: UnicodeString;
  p: Integer;
begin
  Result := '';
  p := ProjectProfile(FilePath);
  if p < 0 then Exit;
  if FindFirst(ExtractFilePath(FilePath) + '*.mproj', faAnyFile, sr) <> 0 then Exit;
  main := ProjectMain(ExtractFilePath(FilePath) + sr.Name);
  FindClose(sr);
  if LowerCase(ExtractFileExt(main)) = '.mfm' then
  begin
    ext := Profiles[p].CodeExt;
    if ext = '' then Layout(Profiles[p].ExeName, ext, sub, ign);
    main := ChangeFileExt(main, '.' + ext);
  end;
  if FileExists(main) then Result := main;
end;

function IsNative(const e: UnicodeString): Boolean;
begin
  Result := (e = 'fpc.exe') or (e = 'fbc.exe') or (e = 'bcc32.exe') or (e = 'g95.exe') or
    (e = 'gfortran.exe') or (e = 'cobc.exe') or (e = 'csc.exe') or (e = 'vbc.exe');
end;

{ C#/VB 는 .mproj 의 Platform(기본 x64), 나머지는 설치된 컴파일러 경로로 판단 }
function PlatformOf(const FilePath: UnicodeString; Prof: Integer): UnicodeString;
var
  e, p: UnicodeString;
  sr: TUnicodeSearchRec;
begin
  e := LowerCase(Profiles[Prof].ExeName);
  if (e = 'csc.exe') or (e = 'vbc.exe') then
  begin
    Result := 'x64';
    if FindFirst(ExtractFilePath(FilePath) + '*.mproj', faAnyFile, sr) = 0 then
    begin
      if SameText(ReadProject(ExtractFilePath(FilePath) + sr.Name, 'Platform'), 'x86') then
        Result := 'x86';
      FindClose(sr);
    end;
    Exit;
  end;
  p := LowerCase(Profiles[Prof].ExePath);
  if (e <> 'bcc32.exe') and ((Pos('x86_64', p) > 0) or (Pos('x64', p) > 0) or
     (Pos('win64', p) > 0) or (Pos('mingw64', p) > 0) or (Pos('ucrt64', p) > 0)) then
    Result := 'x64'
  else
    Result := 'x86';
end;

function ProjectOutPath(const FilePath: UnicodeString): UnicodeString;
var
  p: Integer;
begin
  Result := '';
  p := ProjectProfile(FilePath);
  if (p < 0) or not IsNative(LowerCase(Profiles[p].ExeName)) then Exit;
  Result := ExtractFilePath(FilePath) + 'bin\' + PlatformOf(FilePath, p) + '\' + BuildConfig +
    '\' + ChangeFileExt(ExtractFileName(FilePath), '.exe');
end;

function AddSources(const Cmd, MainFile: UnicodeString; Prof: Integer): UnicodeString;
var
  e, list, dir, x, outp, obj, opt: UnicodeString;
  sr: TUnicodeSearchRec;
  use: Boolean;
begin
  Result := Cmd;
  if ProjectProfile(MainFile) <> Prof then Exit;
  e := LowerCase(Profiles[Prof].ExeName);
  dir := ExtractFilePath(MainFile);
  list := '';
  if FindFirst(dir + '*', faAnyFile, sr) <> 0 then Exit;
  repeat
    x := LowerCase(ExtractFileExt(sr.Name));
    if e = 'bcc32.exe' then use := (x = '.c') or (x = '.cpp')
    else if e = 'csc.exe' then use := x = '.cs'
    else if e = 'vbc.exe' then use := (x = '.vb') or (x = '.bas')
    else if (e = 'g95.exe') or (e = 'gfortran.exe') then use := (x = '.f90') or (x = '.f95') or (x = '.f') or (x = '.for')
    else use := False;   { FPC, Java, Python 등은 컴파일러가 참조를 따라간다 }
    if use and ((sr.Attr and faDirectory) = 0) and
       not SameText(sr.Name, ExtractFileName(MainFile)) then
      list := list + ' "' + dir + sr.Name + '"';
  until FindNext(sr) <> 0;
  FindClose(sr);
  opt := '';
  outp := ProjectOutPath(MainFile);
  if outp <> '' then
  begin
    obj := dir + 'obj\' + PlatformOf(MainFile, Prof) + '\' + BuildConfig;
    ForceDirectories(ExtractFileDir(outp));
    ForceDirectories(obj);
    if e = 'fpc.exe' then opt := '-FE"' + ExtractFileDir(outp) + '" -FU"' + obj + '" '
    else if e = 'bcc32.exe' then opt := '-e"' + outp + '" -n"' + obj + '" '
    else if e = 'fbc.exe' then opt := '-x "' + outp + '" '
    else if e = 'gfortran.exe' then opt := '-J"' + obj + '" '
    else if e = 'g95.exe' then opt := '-fmod="' + obj + '" '
    else if (e = 'csc.exe') or (e = 'vbc.exe') then
      opt := '/platform:' + PlatformOf(MainFile, Prof) + ' ';
  end;
  Result := UnicodeStringReplace(Cmd, '"' + MainFile + '"', opt + '"' + MainFile + '"' + list, []);
end;

function AddFileFilter(Prof: Integer; out DefExt: UnicodeString): UnicodeString;
var
  e, mask, sub, ign: UnicodeString;
begin
  e := LowerCase(Profiles[Prof].ExeName);
  Layout(e, DefExt, sub, ign);
  if e = 'bcc32.exe' then mask := '*.c;*.cpp;*.h;*.hpp'
  else if e = 'vbc.exe' then mask := '*.vb;*.bas'
  else if (e = 'g95.exe') or (e = 'gfortran.exe') then mask := '*.f90;*.f95;*.f;*.for'
  else if e = 'fpc.exe' then mask := '*.pas;*.pp;*.inc'
  else if e = 'fbc.exe' then mask := '*.bas;*.bi'
  else if e = 'cobc.exe' then mask := '*.cob;*.cbl;*.cpy'
  else mask := '*.' + DefExt;
  Result := Profiles[Prof].Name + ' (' + mask + ')' + #0 + mask + #0 +
    '모든 파일 (*.*)' + #0 + '*.*' + #0 + #0;
end;

function NewFileText(const Path: UnicodeString): RawByteString;
var
  n, x, s: UnicodeString;
  nl: UnicodeString;
begin
  nl := #13#10;
  x := LowerCase(ExtractFileExt(Path));
  n := ChangeFileExt(ExtractFileName(Path), '');
  if (x = '.h') or (x = '.hpp') then
    s := '#pragma once' + nl
  else if x = '.pas' then
    s := 'unit ' + n + ';' + nl + 'interface' + nl + 'implementation' + nl + 'end.' + nl
  else if x = '.cs' then
    s := 'class ' + n + nl + '{' + nl + '}' + nl
  else if x = '.java' then
    s := 'class ' + n + ' {' + nl + '}' + nl
  else if (x = '.vb') or ((x = '.bas') and FileExists(ExtractFilePath(Path) + 'Module1.bas')) then
    s := 'Module ' + n + nl + 'End Module' + nl
  else if (x = '.bas') and (n = 'Module1') then
    s := 'Module Module1' + nl + 'End Module' + nl
  else
    s := '';
  Result := UTF8Encode(s);
end;

end.
