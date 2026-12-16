unit uComplete;
{ 에디터 자동완성 후보 수집/매칭 (순수 함수 모음, Windows API 없음).
  후보는 ASCII 식별자 기준이다. COBOL처럼 하이픈이 들어가는 언어는
  AllowHyphen 으로 'end-if' 같은 단어를 하나로 취급한다. }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

type
  TCompWords = array of UnicodeString;

function CompIsIdentStart(C: WideChar): Boolean;
function CompIsIdentPart(C: WideChar; AllowHyphen: Boolean): Boolean;
{ 대소문자 무시 비교 (ASCII 기준). 같으면 원래 문자열 순서로 가른다 }
function CompCompare(const A, B: UnicodeString): Integer;
procedure CompSortUnique(var Words: TCompWords);
{ 공백으로 나뉜 키워드 목록을 정렬/중복 제거한 후보로 만든다 }
function CompSplitWords(const S: UnicodeString; AllowHyphen: Boolean): TCompWords;
{ 소스 텍스트에서 식별자를 뽑아 정렬/중복 제거한다.
  숫자로 시작하는 토큰은 버리고, 너무 긴 토큰과 과도한 개수는 제한한다 }
function CompExtractIdentifiers(const Text: RawByteString;
  AllowHyphen: Boolean): TCompWords;
{ 정렬/중복 제거된 두 목록을 합친다. 대소문자만 다른 단어는 A 쪽 표기를 남긴다 }
function CompMergeUnique(const A, B: TCompWords): TCompWords;
{ 접두사(대소문자 무시)로 거른다. 입력 중인 단어와 같은 후보,
  접두사보다 길지 않은 후보는 제외하고 최대 MaxCount 개까지 돌려준다 }
function CompFilter(const Words: TCompWords; const Prefix, Exclude: UnicodeString;
  MaxCount: Integer): TCompWords;
{ Scintilla 자동완성 목록 문자열(공백 구분)로 만든다 }
function CompJoin(const Words: TCompWords): AnsiString;

implementation

uses
  SysUtils;

const
  COMP_MIN_IDENT = 2;        { 문서 식별자 최소 길이 }
  COMP_MAX_IDENT = 64;       { 이보다 긴 토큰은 식별자로 보지 않음 }
  COMP_MAX_TOKENS = 30000;   { 한 번 스캔에서 수집할 토큰 상한 (성능 보호) }

function CompIsIdentStart(C: WideChar): Boolean;
begin
  Result := ((C >= 'A') and (C <= 'Z')) or ((C >= 'a') and (C <= 'z')) or (C = '_');
end;

function CompIsIdentPart(C: WideChar; AllowHyphen: Boolean): Boolean;
begin
  Result := CompIsIdentStart(C) or ((C >= '0') and (C <= '9')) or
    (AllowHyphen and (C = '-'));
end;

function LowerAscii(C: WideChar): WideChar;
begin
  if (C >= 'A') and (C <= 'Z') then
    Result := WideChar(Ord(C) + 32)
  else
    Result := C;
end;

function CompCompare(const A, B: UnicodeString): Integer;
var
  i, n: Integer;
  ca, cb: WideChar;
begin
  n := Length(A);
  if Length(B) < n then n := Length(B);
  for i := 1 to n do
  begin
    ca := LowerAscii(A[i]);
    cb := LowerAscii(B[i]);
    if ca < cb then Exit(-1);
    if ca > cb then Exit(1);
  end;
  if Length(A) < Length(B) then Exit(-1);
  if Length(A) > Length(B) then Exit(1);
  { 대소문자만 다르면 원래 순서로 안정적으로 가른다 }
  if A < B then Exit(-1);
  if A > B then Exit(1);
  Result := 0;
end;

function SameWord(const A, B: UnicodeString): Boolean;
var
  i: Integer;
begin
  Result := False;
  if Length(A) <> Length(B) then Exit;
  for i := 1 to Length(A) do
    if LowerAscii(A[i]) <> LowerAscii(B[i]) then Exit;
  Result := True;
end;

{ 대소문자 무시 비교만 (원래 표기 순서로 가르지 않음) }
function CompareLower(const A, B: UnicodeString): Integer;
var
  i, n: Integer;
  ca, cb: WideChar;
begin
  n := Length(A);
  if Length(B) < n then n := Length(B);
  for i := 1 to n do
  begin
    ca := LowerAscii(A[i]);
    cb := LowerAscii(B[i]);
    if ca < cb then Exit(-1);
    if ca > cb then Exit(1);
  end;
  if Length(A) < Length(B) then Exit(-1);
  if Length(A) > Length(B) then Exit(1);
  Result := 0;
end;

{ 안정 병합 정렬: 대소문자만 다른 중복은 먼저 등장한 표기가 앞에 남는다 }
procedure MergeSortWords(var Words, Tmp: TCompWords; Lo, Hi: Integer);
var
  mid, i, j, k: Integer;
begin
  if Lo >= Hi then Exit;
  mid := (Lo + Hi) div 2;
  MergeSortWords(Words, Tmp, Lo, mid);
  MergeSortWords(Words, Tmp, mid + 1, Hi);
  i := Lo;
  j := mid + 1;
  k := Lo;
  while (i <= mid) and (j <= Hi) do
    if CompareLower(Words[i], Words[j]) <= 0 then
    begin
      Tmp[k] := Words[i];
      Inc(i);
      Inc(k);
    end
    else
    begin
      Tmp[k] := Words[j];
      Inc(j);
      Inc(k);
    end;
  while i <= mid do
  begin
    Tmp[k] := Words[i];
    Inc(i);
    Inc(k);
  end;
  while j <= Hi do
  begin
    Tmp[k] := Words[j];
    Inc(j);
    Inc(k);
  end;
  for i := Lo to Hi do
    Words[i] := Tmp[i];
end;

procedure CompSortUnique(var Words: TCompWords);
var
  i, n: Integer;
  tmp: TCompWords;
begin
  if Length(Words) = 0 then Exit;
  SetLength(tmp, Length(Words));
  MergeSortWords(Words, tmp, 0, High(Words));
  n := 1;
  for i := 1 to High(Words) do
    if not SameWord(Words[i], Words[n - 1]) then
    begin
      Words[n] := Words[i];
      Inc(n);
    end;
  SetLength(Words, n);
end;

{ 토큰 하나를 목록에 추가 (상한 도달 시 False) }
function AddToken(var Words: TCompWords; var Count: Integer;
  const Tok: UnicodeString): Boolean;
begin
  Result := Count < COMP_MAX_TOKENS;
  if not Result then Exit;
  if Count >= Length(Words) then
    SetLength(Words, Length(Words) * 2 + 256);
  Words[Count] := Tok;
  Inc(Count);
end;

function CompSplitWords(const S: UnicodeString; AllowHyphen: Boolean): TCompWords;
var
  i, st, cnt: Integer;
  tok: UnicodeString;
begin
  Result := nil;
  cnt := 0;
  i := 1;
  while i <= Length(S) do
  begin
    if not CompIsIdentStart(S[i]) then
    begin
      Inc(i);
      Continue;
    end;
    st := i;
    Inc(i);
    while i <= Length(S) do
    begin
      if CompIsIdentPart(S[i], False) then
        Inc(i)
      else if AllowHyphen and (S[i] = '-') and (i < Length(S)) and
        CompIsIdentPart(S[i + 1], False) then
        Inc(i)
      else
        Break;
    end;
    tok := Copy(S, st, i - st);
    if (Length(tok) <= COMP_MAX_IDENT) and not AddToken(Result, cnt, tok) then
      Break;
  end;
  SetLength(Result, cnt);
  CompSortUnique(Result);
end;

function CompExtractIdentifiers(const Text: RawByteString;
  AllowHyphen: Boolean): TCompWords;
var
  i, st, cnt: Integer;
  c: AnsiChar;
  tok: UnicodeString;
begin
  Result := nil;
  cnt := 0;
  i := 1;
  while i <= Length(Text) do
  begin
    c := Text[i];
    if not (((c >= 'A') and (c <= 'Z')) or ((c >= 'a') and (c <= 'z')) or (c = '_')) then
    begin
      { 숫자로 시작하는 토큰은 통째로 건너뛴다 (16진수, 지수 표기 등) }
      if (c >= '0') and (c <= '9') then
        while (i <= Length(Text)) and
          (((Text[i] >= 'A') and (Text[i] <= 'Z')) or
           ((Text[i] >= 'a') and (Text[i] <= 'z')) or
           ((Text[i] >= '0') and (Text[i] <= '9')) or (Text[i] = '_')) do
          Inc(i)
      else
        Inc(i);
      Continue;
    end;
    st := i;
    Inc(i);
    while i <= Length(Text) do
    begin
      c := Text[i];
      if ((c >= 'A') and (c <= 'Z')) or ((c >= 'a') and (c <= 'z')) or
        ((c >= '0') and (c <= '9')) or (c = '_') then
        Inc(i)
      else if AllowHyphen and (c = '-') and (i < Length(Text)) and
        (((Text[i + 1] >= 'A') and (Text[i + 1] <= 'Z')) or
         ((Text[i + 1] >= 'a') and (Text[i + 1] <= 'z')) or
         ((Text[i + 1] >= '0') and (Text[i + 1] <= '9'))) then
        Inc(i)
      else
        Break;
    end;
    if (i - st >= COMP_MIN_IDENT) and (i - st <= COMP_MAX_IDENT) then
    begin
      tok := UnicodeString(Copy(Text, st, i - st));
      if not AddToken(Result, cnt, tok) then
        Break;
    end;
  end;
  SetLength(Result, cnt);
  CompSortUnique(Result);
end;

function CompMergeUnique(const A, B: TCompWords): TCompWords;
var
  i, j, n, cmp: Integer;
begin
  Result := nil;
  SetLength(Result, Length(A) + Length(B));
  i := 0;
  j := 0;
  n := 0;
  while (i <= High(A)) and (j <= High(B)) do
  begin
    if SameWord(A[i], B[j]) then
    begin
      Result[n] := A[i];      { 키워드/폼 이름 표기를 우선 }
      Inc(n);
      Inc(i);
      Inc(j);
    end
    else
    begin
      cmp := CompCompare(A[i], B[j]);
      if cmp < 0 then
      begin
        Result[n] := A[i];
        Inc(i);
      end
      else
      begin
        Result[n] := B[j];
        Inc(j);
      end;
      Inc(n);
    end;
  end;
  while i <= High(A) do
  begin
    Result[n] := A[i];
    Inc(n);
    Inc(i);
  end;
  while j <= High(B) do
  begin
    Result[n] := B[j];
    Inc(n);
    Inc(j);
  end;
  SetLength(Result, n);
end;

function HasPrefix(const Word, Prefix: UnicodeString): Boolean;
var
  i: Integer;
begin
  Result := False;
  if Length(Word) < Length(Prefix) then Exit;
  for i := 1 to Length(Prefix) do
    if LowerAscii(Word[i]) <> LowerAscii(Prefix[i]) then Exit;
  Result := True;
end;

function CompFilter(const Words: TCompWords; const Prefix, Exclude: UnicodeString;
  MaxCount: Integer): TCompWords;
var
  i, n: Integer;
begin
  Result := nil;
  if MaxCount <= 0 then Exit;
  SetLength(Result, MaxCount);
  n := 0;
  for i := 0 to High(Words) do
  begin
    if Length(Words[i]) <= Length(Prefix) then Continue;
    if not HasPrefix(Words[i], Prefix) then Continue;
    if (Exclude <> '') and SameWord(Words[i], Exclude) then Continue;
    Result[n] := Words[i];
    Inc(n);
    if n >= MaxCount then Break;
  end;
  SetLength(Result, n);
end;

function CompJoin(const Words: TCompWords): AnsiString;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(Words) do
  begin
    if i > 0 then Result := Result + ' ';
    Result := Result + AnsiString(Words[i]);
  end;
end;

end.
