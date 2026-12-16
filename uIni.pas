unit uIni;
{ 아주 작은 INI 파서 (UTF-8, 따옴표 제거 없음, 대소문자 무시) }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

type
  TWideArray = array of UnicodeString;

  TIniItem = record
    Sec, Key, Val: UnicodeString;
  end;

  TIni = class
  private
    FItems: array of TIniItem;
    function Find(const Sec, Key: UnicodeString): Integer;
  public
    procedure LoadFromBytes(const B: RawByteString);
    function SaveToBytes: RawByteString;
    function Get(const Sec, Key: UnicodeString; const Def: UnicodeString = ''): UnicodeString;
    function GetInt(const Sec, Key: UnicodeString; Def: Integer): Integer;
    procedure SetValue(const Sec, Key, Val: UnicodeString);
    procedure SetInt(const Sec, Key: UnicodeString; Val: Integer);
    function SectionList: TWideArray;     // 처음 나타난 순서의 섹션 이름들
  end;

implementation

uses
  SysUtils;

function LowerW(const S: UnicodeString): UnicodeString;
begin
  Result := LowerCase(S);
end;

function TIni.Find(const Sec, Key: UnicodeString): Integer;
var
  i: Integer;
  s, k: UnicodeString;
begin
  s := LowerW(Sec);
  k := LowerW(Key);
  for i := 0 to High(FItems) do
    if (LowerW(FItems[i].Sec) = s) and (LowerW(FItems[i].Key) = k) then
      Exit(i);
  Result := -1;
end;

procedure TIni.LoadFromBytes(const B: RawByteString);
var
  p, q, n: Integer;
  line: RawByteString;
  ws, sec, key, val: UnicodeString;
  e: Integer;
begin
  SetLength(FItems, 0);
  sec := '';
  n := Length(B);
  p := 1;
  if (n >= 3) and (B[1] = #$EF) and (B[2] = #$BB) and (B[3] = #$BF) then
    p := 4;
  while p <= n do
  begin
    q := p;
    while (q <= n) and (B[q] <> #10) do
      Inc(q);
    line := Copy(B, p, q - p);
    p := q + 1;
    ws := Trim(UTF8Decode(line));       { 양끝 공백/CR 제거 }
    if ws = '' then Continue;
    if (ws[1] = ';') or (ws[1] = '#') then Continue;
    if ws[1] = '[' then
    begin
      e := Pos(']', ws);
      if e > 1 then
        sec := Trim(Copy(ws, 2, e - 2));
      Continue;
    end;
    e := Pos('=', ws);
    if e < 2 then Continue;
    key := Trim(Copy(ws, 1, e - 1));
    val := Trim(Copy(ws, e + 1, MaxInt));
    SetValue(sec, key, val);
  end;
end;

function TIni.SaveToBytes: RawByteString;
var
  i, j: Integer;
  done: array of UnicodeString;
  seen: Boolean;
  out_: UnicodeString;
begin
  out_ := '';
  SetLength(done, 0);
  for i := 0 to High(FItems) do
  begin
    seen := False;
    for j := 0 to High(done) do
      if LowerW(done[j]) = LowerW(FItems[i].Sec) then seen := True;
    if seen then Continue;
    SetLength(done, Length(done) + 1);
    done[High(done)] := FItems[i].Sec;
    if out_ <> '' then out_ := out_ + #13#10;
    out_ := out_ + '[' + FItems[i].Sec + ']' + #13#10;
    for j := 0 to High(FItems) do
      if LowerW(FItems[j].Sec) = LowerW(FItems[i].Sec) then
        out_ := out_ + FItems[j].Key + '=' + FItems[j].Val + #13#10;
  end;
  Result := UTF8Encode(out_);
end;

function TIni.Get(const Sec, Key: UnicodeString; const Def: UnicodeString): UnicodeString;
var
  i: Integer;
begin
  i := Find(Sec, Key);
  if i < 0 then Result := Def else Result := FItems[i].Val;
end;

function TIni.GetInt(const Sec, Key: UnicodeString; Def: Integer): Integer;
begin
  Result := StrToIntDef(Get(Sec, Key, ''), Def);
end;

procedure TIni.SetValue(const Sec, Key, Val: UnicodeString);
var
  i: Integer;
begin
  i := Find(Sec, Key);
  if i < 0 then
  begin
    SetLength(FItems, Length(FItems) + 1);
    i := High(FItems);
    FItems[i].Sec := Sec;
    FItems[i].Key := Key;
  end;
  FItems[i].Val := Val;
end;

procedure TIni.SetInt(const Sec, Key: UnicodeString; Val: Integer);
begin
  SetValue(Sec, Key, IntToStr(Val));
end;

function TIni.SectionList: TWideArray;
var
  i, j: Integer;
  seen: Boolean;
begin
  SetLength(Result, 0);
  for i := 0 to High(FItems) do
  begin
    seen := False;
    for j := 0 to High(Result) do
      if LowerW(Result[j]) = LowerW(FItems[i].Sec) then seen := True;
    if not seen then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := FItems[i].Sec;
    end;
  end;
end;

end.
