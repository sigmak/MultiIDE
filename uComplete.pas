unit uComplete;
{ 에디터 자동완성 후보 수집/매칭 (순수 함수 모음, Windows API 없음).
  후보는 ASCII 식별자 기준이다. COBOL처럼 하이픈이 들어가는 언어는
  AllowHyphen 으로 'end-if' 같은 단어를 하나로 취급한다. }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

const
  { 파라미터 힌트용 언어 구분 (프로필 렉서/코드 생성기에서 유도) }
  COMP_LANG_GENERIC = 0;
  COMP_LANG_PASCAL  = 1;
  COMP_LANG_PYTHON  = 2;
  COMP_LANG_C       = 3;    { C/C++ }
  COMP_LANG_JAVA    = 4;
  COMP_LANG_CSHARP  = 5;
  COMP_LANG_VB      = 6;
  COMP_LANG_BASIC   = 7;    { FreeBASIC }
  COMP_LANG_FORTRAN = 8;
  COMP_LANG_COBOL   = 9;

type
  TCompWords = array of UnicodeString;

  { 함수 시그니처 하나. ParamStarts/ParamEnds 는 Text 안의
    파라미터 구간(0부터 세는 바이트 오프셋, 끝은 포함하지 않음)으로
    Scintilla 콜팁 강조(SCI_CALLTIPSETHLT)에 그대로 쓴다 }
  TCompSignature = record
    Name: UnicodeString;                 { 'WriteLn', 'Console.WriteLine' 등 }
    Text: UnicodeString;                 { 'WriteLn(values...)' 표시 문자열 }
    ParamStarts: array of Integer;
    ParamEnds: array of Integer;
    Variadic: Boolean;                   { 가변 인자 구간이 있음 }
    VariadicParam: Integer;              { 가변 인자 파라미터 번호 (없으면 -1) }
  end;
  TCompSignatures = array of TCompSignature;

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

{ ---- 파라미터 힌트(콜팁) ---- }
{ 이름/파라미터 목록/접미사(반환형 등)로 시그니처를 만들고 강조 구간을 계산한다 }
function CompMakeSignature(const Name, Params, Suffix: UnicodeString): TCompSignature;
{ 현재 문서에 정의된 함수/메서드 시그니처를 언어별 패턴으로 뽑는다 }
function CompParseSignatures(const Text: RawByteString;
  Lang: Integer): TCompSignatures;
{ 언어별 내장 함수 시그니처 표 }
function CompBuiltinSignatures(Lang: Integer): TCompSignatures;
{ 이름으로 시그니처를 찾는다. 'Console.WriteLine' 같은 전체 이름이 우선이고,
  없으면 마지막 구간(WriteLine)으로도 찾는다. 오버로드가 여럿이면
  ParamIndex 번째 인자를 받을 수 있는 것을 우선한다 }
function CompFindSignature(const Sigs: TCompSignatures;
  const Name: UnicodeString; ParamIndex: Integer;
  out Sig: TCompSignature): Boolean;
{ ParamIndex 번째 파라미터의 강조 구간. 가변 인자는 마지막 구간을 반복한다 }
function CompSignatureParamRange(const Sig: TCompSignature;
  ParamIndex: Integer; out StartPos, EndPos: Integer): Boolean;
{ 캐럿 앞 텍스트에서 가장 안쪽 함수 호출을 찾는다. 중첩 괄호와
  문자열/주석 안의 괄호·쉼표는 세지 않는다.
  OpenOffset 은 Text 안에서 여는 괄호의 위치(0부터) }
function CompCallContext(const Text: RawByteString; Lang: Integer;
  out FuncName: UnicodeString; out ParamIndex, OpenOffset: Integer): Boolean;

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

{ ---------------------------------------------------------------- 파라미터 힌트 }

const
  COMP_MAX_SIGNATURES = 2000;  { 문서에서 뽑을 시그니처 상한 (성능 보호) }

function LowerU(const S: UnicodeString): UnicodeString;
var
  i: Integer;
begin
  Result := S;
  for i := 1 to Length(Result) do
    Result[i] := LowerAscii(Result[i]);
end;

function SameU(const A, B: UnicodeString): Boolean;
begin
  Result := SameWord(A, B);
end;

{ 공백/줄바꿈을 한 칸으로 줄이고 구두점 앞뒤 공백을 다듬는다 }
function TrimCollapse(const S: UnicodeString): UnicodeString;
var
  i: Integer;
  pendingSpace: Boolean;
  c: WideChar;
begin
  Result := '';
  pendingSpace := False;
  for i := 1 to Length(S) do
  begin
    c := S[i];
    if (c = ' ') or (c = #9) or (c = #10) or (c = #13) then
    begin
      if Result <> '' then pendingSpace := True;
      Continue;
    end;
    if pendingSpace then
    begin
      { 닫는 구두점 앞과 여는 괄호 뒤에는 공백을 넣지 않는다 }
      if not ((c = ',') or (c = ';') or (c = ')') or (c = ']') or (c = ':')) and
        (Result[Length(Result)] <> '(') and (Result[Length(Result)] <> '[') then
        Result := Result + ' ';
      pendingSpace := False;
    end;
    Result := Result + c;
  end;
end;

function IsSpaceU(C: WideChar): Boolean;
begin
  Result := (C = ' ') or (C = #9) or (C = #10) or (C = #13);
end;

{ S 의 Pos 위치(1부터)에서 Word 가 단어 경계로 시작하는지 }
function WordAtU(const S: UnicodeString; Pos: Integer;
  const Word: UnicodeString): Boolean;
var
  i: Integer;
begin
  Result := False;
  if (Pos < 1) or (Pos + Length(Word) - 1 > Length(S)) then Exit;
  if (Pos > 1) and CompIsIdentPart(S[Pos - 1], False) then Exit;
  for i := 1 to Length(Word) do
    if LowerAscii(S[Pos + i - 1]) <> LowerAscii(Word[i]) then Exit;
  i := Pos + Length(Word);
  if (i <= Length(S)) and CompIsIdentPart(S[i], False) then Exit;
  Result := True;
end;

{ StartPos 부터 Word 를 단어 경계로 찾는다. 없으면 0 }
function FindWordU(const S, Word: UnicodeString; StartPos: Integer): Integer;
var
  i: Integer;
begin
  Result := 0;
  if StartPos < 1 then StartPos := 1;
  for i := StartPos to Length(S) - Length(Word) + 1 do
    if WordAtU(S, i, Word) then Exit(i);
end;

{ 공백으로 토큰을 나눈다 }
function SplitTokensU(const S: UnicodeString): TCompWords;
var
  i, st, n: Integer;
begin
  Result := nil;
  n := 0;
  i := 1;
  while i <= Length(S) do
  begin
    while (i <= Length(S)) and IsSpaceU(S[i]) do Inc(i);
    if i > Length(S) then Break;
    st := i;
    while (i <= Length(S)) and not IsSpaceU(S[i]) do Inc(i);
    if n >= Length(Result) then SetLength(Result, Length(Result) * 2 + 8);
    Result[n] := Copy(S, st, i - st);
    Inc(n);
  end;
  SetLength(Result, n);
end;

{ 'Console.WriteLine' -> 'WriteLine', 'TForm::Click' -> 'Click' }
function LastSegmentU(const Name: UnicodeString): UnicodeString;
var
  i: Integer;
begin
  Result := Name;
  for i := Length(Name) downto 1 do
    if (Name[i] = '.') or (Name[i] = ':') then
    begin
      Result := Copy(Name, i + 1, MaxInt);
      Break;
    end;
end;

procedure AddSignature(var Sigs: TCompSignatures; const Sig: TCompSignature);
var
  i: Integer;
begin
  if (Sig.Name = '') or (Length(Sigs) >= COMP_MAX_SIGNATURES) then Exit;
  for i := 0 to High(Sigs) do
    if SameU(Sigs[i].Name, Sig.Name) and SameU(Sigs[i].Text, Sig.Text) then
      Exit;   { 선언과 구현이 겹치면 먼저 본 것을 남긴다 }
  SetLength(Sigs, Length(Sigs) + 1);
  Sigs[High(Sigs)] := Sig;
end;

function CompMakeSignature(const Name, Params, Suffix: UnicodeString): TCompSignature;
var
  p, suf, low: UnicodeString;
  i, depth, segStart, s, e, n: Integer;
  quote: WideChar;
begin
  Result.Name := Trim(Name);
  p := TrimCollapse(Params);
  suf := TrimCollapse(Suffix);
  Result.Text := Result.Name + '(' + p + ')';
  if suf <> '' then
    Result.Text := Result.Text + ' ' + suf;
  low := LowerU(p);
  Result.Variadic := (Pos('...', p) > 0) or (Pos('*args', low) > 0) or
    (Pos('**kwargs', low) > 0) or (Pos('*objects', low) > 0) or
    (Pos('*iterables', low) > 0) or (Pos('paramarray', low) > 0) or
    (Pos('params ', low) = 1) or (Pos(' params ', low) > 0);
  SetLength(Result.ParamStarts, 0);
  SetLength(Result.ParamEnds, 0);
  Result.VariadicParam := -1;
  if p = '' then Exit;
  { 최상위 쉼표/세미콜론으로 파라미터 구간을 나눈다 (문자열/중첩 괄호 제외) }
  depth := 0;
  quote := #0;
  segStart := 1;
  n := 0;
  for i := 1 to Length(p) + 1 do
  begin
    if i <= Length(p) then
    begin
      if quote <> #0 then
      begin
        if p[i] = quote then
        begin
          if (i < Length(p)) and (p[i + 1] = quote) then
            Continue;   { 따옴표 겹침은 아래에서 한 글자 더 건너뛰지 않아도 구간 계산에 영향 없음 }
          quote := #0;
        end;
        Continue;
      end;
      case p[i] of
        '''', '"': quote := p[i];
        '(', '[', '{': Inc(depth);
        ')', ']', '}': if depth > 0 then Dec(depth);
      end;
      if not ((depth = 0) and ((p[i] = ',') or (p[i] = ';'))) then
        Continue;
    end;
    { 구간 [segStart, i-1] 확정 }
    s := segStart;
    e := i - 1;
    while (s <= e) and IsSpaceU(p[s]) do Inc(s);
    while (e >= s) and IsSpaceU(p[e]) do Dec(e);
    if s <= e then
    begin
      if n >= Length(Result.ParamStarts) then
      begin
        SetLength(Result.ParamStarts, n + 8);
        SetLength(Result.ParamEnds, n + 8);
      end;
      Result.ParamStarts[n] := Length(Result.Name) + s;
      Result.ParamEnds[n] := Length(Result.Name) + e + 1;
      low := LowerU(Copy(p, s, e - s + 1));
      if (Result.VariadicParam < 0) and
        ((Pos('...', low) > 0) or (Pos('*args', low) > 0) or
         (Pos('**kwargs', low) > 0) or (Pos('*objects', low) > 0) or
         (Pos('*iterables', low) > 0) or (Pos('paramarray', low) > 0) or
         (Pos('params ', low) = 1)) then
        Result.VariadicParam := n;
      Inc(n);
    end;
    segStart := i + 1;
  end;
  SetLength(Result.ParamStarts, n);
  SetLength(Result.ParamEnds, n);
end;

function CompSignatureParamRange(const Sig: TCompSignature;
  ParamIndex: Integer; out StartPos, EndPos: Integer): Boolean;
var
  n: Integer;
begin
  Result := False;
  StartPos := 0;
  EndPos := 0;
  n := Length(Sig.ParamStarts);
  if n = 0 then Exit;
  if ParamIndex < 0 then ParamIndex := 0;
  if ParamIndex >= n then
  begin
    if not Sig.Variadic then Exit;
    if (Sig.VariadicParam >= 0) and (Sig.VariadicParam < n) then
      ParamIndex := Sig.VariadicParam
    else
      ParamIndex := n - 1;
  end;
  StartPos := Sig.ParamStarts[ParamIndex];
  EndPos := Sig.ParamEnds[ParamIndex];
  Result := EndPos > StartPos;
end;

function CompFindSignature(const Sigs: TCompSignatures;
  const Name: UnicodeString; ParamIndex: Integer;
  out Sig: TCompSignature): Boolean;
var
  pass, i, best, bestScore, score, cnt: Integer;
  last: UnicodeString;
begin
  Result := False;
  Sig.Name := '';
  Sig.Text := '';
  SetLength(Sig.ParamStarts, 0);
  SetLength(Sig.ParamEnds, 0);
  Sig.Variadic := False;
  Sig.VariadicParam := -1;
  last := LastSegmentU(Trim(Name));
  if last = '' then Exit;
  { 1차: 전체 이름 일치, 2차: 마지막 구간 일치 }
  for pass := 0 to 1 do
  begin
    best := -1;
    bestScore := MaxInt;
    for i := 0 to High(Sigs) do
    begin
      if pass = 0 then
      begin
        if not SameU(Sigs[i].Name, Trim(Name)) then Continue;
      end
      else if not SameU(LastSegmentU(Sigs[i].Name), last) then
        Continue;
      cnt := Length(Sigs[i].ParamStarts);
      if ParamIndex < cnt then
        score := 0
      else if Sigs[i].Variadic then
        score := 1
      else
        score := 2;
      { 점수가 같으면 파라미터가 많은 쪽을 남긴다 }
      if (score < bestScore) or
        ((score = bestScore) and (best >= 0) and
         (cnt > Length(Sigs[best].ParamStarts))) then
      begin
        best := i;
        bestScore := score;
      end;
    end;
    if best >= 0 then
    begin
      Sig := Sigs[best];
      Exit(True);
    end;
  end;
end;

procedure AddBuiltin(var Sigs: TCompSignatures;
  const Name, Params: UnicodeString; const Suffix: UnicodeString = '');
begin
  AddSignature(Sigs, CompMakeSignature(Name, Params, Suffix));
end;

function CompBuiltinSignatures(Lang: Integer): TCompSignatures;
begin
  Result := nil;
  case Lang of
    COMP_LANG_PASCAL:
      begin
        AddBuiltin(Result, 'WriteLn', '[values...]');
        AddBuiltin(Result, 'Write', '[values...]');
        AddBuiltin(Result, 'ReadLn', '[var values...]');
        AddBuiltin(Result, 'Read', '[var values...]');
        AddBuiltin(Result, 'Length', 'const S: string', ': Integer');
        AddBuiltin(Result, 'SetLength', 'var S: string; NewLength: Integer');
        AddBuiltin(Result, 'Copy', 'const S: string; Index, Count: Integer', ': string');
        AddBuiltin(Result, 'Pos', 'const Substr, S: string', ': Integer');
        AddBuiltin(Result, 'Delete', 'var S: string; Index, Count: Integer');
        AddBuiltin(Result, 'Insert', 'const Source: string; var S: string; Index: Integer');
        AddBuiltin(Result, 'Concat', 'const S1, S2: string', ': string');
        AddBuiltin(Result, 'IntToStr', 'Value: Integer', ': string');
        AddBuiltin(Result, 'StrToInt', 'const S: string', ': Integer');
        AddBuiltin(Result, 'StrToIntDef', 'const S: string; Default: Integer', ': Integer');
        AddBuiltin(Result, 'FloatToStr', 'Value: Double', ': string');
        AddBuiltin(Result, 'StrToFloat', 'const S: string', ': Double');
        AddBuiltin(Result, 'Format', 'const Format: string; const Args: array of const', ': string');
        AddBuiltin(Result, 'Trim', 'const S: string', ': string');
        AddBuiltin(Result, 'UpperCase', 'const S: string', ': string');
        AddBuiltin(Result, 'LowerCase', 'const S: string', ': string');
        AddBuiltin(Result, 'SameText', 'const S1, S2: string', ': Boolean');
        AddBuiltin(Result, 'CompareText', 'const S1, S2: string', ': Integer');
        AddBuiltin(Result, 'FileExists', 'const FileName: string', ': Boolean');
        AddBuiltin(Result, 'DirectoryExists', 'const Directory: string', ': Boolean');
        AddBuiltin(Result, 'CreateDir', 'const Dir: string', ': Boolean');
        AddBuiltin(Result, 'DeleteFile', 'const FileName: string', ': Boolean');
        AddBuiltin(Result, 'RenameFile', 'const OldName, NewName: string', ': Boolean');
        AddBuiltin(Result, 'ExtractFilePath', 'const FileName: string', ': string');
        AddBuiltin(Result, 'ExtractFileName', 'const FileName: string', ': string');
        AddBuiltin(Result, 'ExtractFileExt', 'const FileName: string', ': string');
        AddBuiltin(Result, 'ChangeFileExt', 'const FileName, Extension: string', ': string');
        AddBuiltin(Result, 'IncludeTrailingPathDelimiter', 'const S: string', ': string');
        AddBuiltin(Result, 'GetCurrentDir', '', ': string');
        AddBuiltin(Result, 'SetCurrentDir', 'const Dir: string', ': Boolean');
        AddBuiltin(Result, 'ParamStr', 'Index: Integer', ': string');
        AddBuiltin(Result, 'ParamCount', '', ': Integer');
        AddBuiltin(Result, 'Halt', '[ExitCode: Integer]');
        AddBuiltin(Result, 'Inc', 'var X: Integer; N: Integer = 1');
        AddBuiltin(Result, 'Dec', 'var X: Integer; N: Integer = 1');
        AddBuiltin(Result, 'Ord', 'X', ': Integer');
        AddBuiltin(Result, 'Chr', 'X: Byte', ': Char');
        AddBuiltin(Result, 'Low', 'X');
        AddBuiltin(Result, 'High', 'X');
        AddBuiltin(Result, 'SizeOf', 'X', ': Integer');
        AddBuiltin(Result, 'Assigned', 'P: Pointer', ': Boolean');
        AddBuiltin(Result, 'FreeAndNil', 'var Obj');
        AddBuiltin(Result, 'Now', '', ': TDateTime');
        AddBuiltin(Result, 'Date', '', ': TDateTime');
        AddBuiltin(Result, 'Time', '', ': TDateTime');
        AddBuiltin(Result, 'EncodeDate', 'Year, Month, Day: Word', ': TDateTime');
        AddBuiltin(Result, 'DecodeDate', 'Date: TDateTime; var Year, Month, Day: Word');
        AddBuiltin(Result, 'AssignFile', 'var F: Text; const FileName: string');
        AddBuiltin(Result, 'Reset', 'var F: Text');
        AddBuiltin(Result, 'Rewrite', 'var F: Text');
        AddBuiltin(Result, 'Append', 'var F: Text');
        AddBuiltin(Result, 'CloseFile', 'var F: Text');
        AddBuiltin(Result, 'Eof', 'var F: Text', ': Boolean');
        AddBuiltin(Result, 'Eoln', 'var F: Text', ': Boolean');
      end;
    COMP_LANG_PYTHON:
      begin
        AddBuiltin(Result, 'print', '*objects, sep=" ", end="\n"');
        AddBuiltin(Result, 'len', 'obj', '-> int');
        AddBuiltin(Result, 'range', 'start, stop, step=1');
        AddBuiltin(Result, 'open', 'file, mode="r", encoding=None');
        AddBuiltin(Result, 'input', 'prompt=""', '-> str');
        AddBuiltin(Result, 'int', 'x, base=10');
        AddBuiltin(Result, 'str', 'object=""');
        AddBuiltin(Result, 'float', 'x=0.0');
        AddBuiltin(Result, 'bool', 'x=False');
        AddBuiltin(Result, 'list', 'iterable=()');
        AddBuiltin(Result, 'dict', '**kwargs');
        AddBuiltin(Result, 'set', 'iterable=()');
        AddBuiltin(Result, 'tuple', 'iterable=()');
        AddBuiltin(Result, 'type', 'obj');
        AddBuiltin(Result, 'isinstance', 'obj, classinfo', '-> bool');
        AddBuiltin(Result, 'enumerate', 'iterable, start=0');
        AddBuiltin(Result, 'zip', '*iterables');
        AddBuiltin(Result, 'map', 'function, iterable');
        AddBuiltin(Result, 'filter', 'function, iterable');
        AddBuiltin(Result, 'sum', 'iterable, start=0');
        AddBuiltin(Result, 'min', '*args, key=None');
        AddBuiltin(Result, 'max', '*args, key=None');
        AddBuiltin(Result, 'abs', 'x');
        AddBuiltin(Result, 'sorted', 'iterable, key=None, reverse=False');
        AddBuiltin(Result, 'reversed', 'sequence');
        AddBuiltin(Result, 'any', 'iterable', '-> bool');
        AddBuiltin(Result, 'all', 'iterable', '-> bool');
        AddBuiltin(Result, 'round', 'number, ndigits=None');
        AddBuiltin(Result, 'repr', 'obj', '-> str');
        AddBuiltin(Result, 'format', 'value, format_spec=""', '-> str');
      end;
    COMP_LANG_CSHARP, COMP_LANG_VB:
      begin
        AddBuiltin(Result, 'Console.WriteLine', 'value');
        AddBuiltin(Result, 'Console.Write', 'value');
        AddBuiltin(Result, 'Console.ReadLine', '', ': string');
        AddBuiltin(Result, 'Console.ReadKey', '', ': ConsoleKeyInfo');
        AddBuiltin(Result, 'MessageBox.Show', 'text, caption');
        AddBuiltin(Result, 'Application.Run', 'mainForm');
        AddBuiltin(Result, 'Math.Abs', 'value');
        AddBuiltin(Result, 'Math.Max', 'val1, val2');
        AddBuiltin(Result, 'Math.Min', 'val1, val2');
        AddBuiltin(Result, 'Math.Pow', 'x, y', ': double');
        AddBuiltin(Result, 'Math.Sqrt', 'd', ': double');
        AddBuiltin(Result, 'Math.Round', 'value, digits');
        AddBuiltin(Result, 'String.Format', 'format, args...');
        AddBuiltin(Result, 'Convert.ToInt32', 'value', ': int');
        AddBuiltin(Result, 'Convert.ToString', 'value', ': string');
        AddBuiltin(Result, 'Convert.ToDouble', 'value', ': double');
        AddBuiltin(Result, 'int.Parse', 's', ': int');
        AddBuiltin(Result, 'double.Parse', 's', ': double');
        AddBuiltin(Result, 'Add', 'item');
        AddBuiltin(Result, 'Remove', 'item');
        AddBuiltin(Result, 'Contains', 'item', ': bool');
        if Lang = COMP_LANG_VB then
        begin
          AddBuiltin(Result, 'CInt', 'expression', 'As Integer');
          AddBuiltin(Result, 'CStr', 'expression', 'As String');
          AddBuiltin(Result, 'CDbl', 'expression', 'As Double');
          AddBuiltin(Result, 'MsgBox', 'prompt, buttons, title');
          AddBuiltin(Result, 'InputBox', 'prompt, title, defaultResponse', 'As String');
          AddBuiltin(Result, 'Len', 'expression', 'As Integer');
          AddBuiltin(Result, 'Trim', 'str', 'As String');
          AddBuiltin(Result, 'UCase', 'str', 'As String');
          AddBuiltin(Result, 'LCase', 'str', 'As String');
        end;
      end;
    COMP_LANG_JAVA:
      begin
        AddBuiltin(Result, 'System.out.println', 'x');
        AddBuiltin(Result, 'System.out.print', 'x');
        AddBuiltin(Result, 'System.out.printf', 'format, args...');
        AddBuiltin(Result, 'Math.abs', 'a');
        AddBuiltin(Result, 'Math.max', 'a, b');
        AddBuiltin(Result, 'Math.min', 'a, b');
        AddBuiltin(Result, 'Math.pow', 'a, b', ': double');
        AddBuiltin(Result, 'Math.sqrt', 'a', ': double');
        AddBuiltin(Result, 'String.format', 'format, args...', ': String');
        AddBuiltin(Result, 'Integer.parseInt', 's', ': int');
        AddBuiltin(Result, 'Double.parseDouble', 's', ': double');
        AddBuiltin(Result, 'String.valueOf', 'obj', ': String');
        AddBuiltin(Result, 'add', 'element');
        AddBuiltin(Result, 'get', 'index');
        AddBuiltin(Result, 'size', '', ': int');
        AddBuiltin(Result, 'length', '', ': int');
        AddBuiltin(Result, 'substring', 'beginIndex, endIndex', ': String');
        AddBuiltin(Result, 'indexOf', 'str', ': int');
        AddBuiltin(Result, 'equals', 'obj', ': boolean');
        AddBuiltin(Result, 'toString', '', ': String');
      end;
    COMP_LANG_BASIC:
      begin
        AddBuiltin(Result, 'Len', 's As String', 'As Integer');
        AddBuiltin(Result, 'Mid', 's As String, start As Integer, length As Integer', 'As String');
        AddBuiltin(Result, 'Left', 's As String, n As Integer', 'As String');
        AddBuiltin(Result, 'Right', 's As String, n As Integer', 'As String');
        AddBuiltin(Result, 'InStr', 'start As Integer, s As String, substr As String', 'As Integer');
        AddBuiltin(Result, 'Str', 'number', 'As String');
        AddBuiltin(Result, 'Val', 's As String', 'As Double');
        AddBuiltin(Result, 'Int', 'number', 'As Integer');
        AddBuiltin(Result, 'Abs', 'number');
        AddBuiltin(Result, 'Sqr', 'number', 'As Double');
        AddBuiltin(Result, 'Rnd', '', 'As Double');
        AddBuiltin(Result, 'UBound', 'array, dimension As Integer = 1', 'As Integer');
        AddBuiltin(Result, 'LBound', 'array, dimension As Integer = 1', 'As Integer');
        AddBuiltin(Result, 'Format', 'value, format As String', 'As String');
        AddBuiltin(Result, 'MessageBox', 'hWnd, text, caption, type', 'As Integer');
        AddBuiltin(Result, 'Input', 'prompt As String', 'As String');
        AddBuiltin(Result, 'Print', '[values...]');
      end;
    COMP_LANG_FORTRAN:
      begin
        AddBuiltin(Result, 'len', 'string', ': integer');
        AddBuiltin(Result, 'len_trim', 'string', ': integer');
        AddBuiltin(Result, 'trim', 'string');
        AddBuiltin(Result, 'adjustl', 'string');
        AddBuiltin(Result, 'adjustr', 'string');
        AddBuiltin(Result, 'index', 'string, substring', ': integer');
        AddBuiltin(Result, 'size', 'array, dim', ': integer');
        AddBuiltin(Result, 'shape', 'source');
        AddBuiltin(Result, 'allocated', 'array', ': logical');
        AddBuiltin(Result, 'present', 'a', ': logical');
        AddBuiltin(Result, 'int', 'a', ': integer');
        AddBuiltin(Result, 'real', 'a');
        AddBuiltin(Result, 'dble', 'a', ': double precision');
        AddBuiltin(Result, 'char', 'i', ': character');
        AddBuiltin(Result, 'ichar', 'c', ': integer');
        AddBuiltin(Result, 'sqrt', 'x');
        AddBuiltin(Result, 'abs', 'a');
        AddBuiltin(Result, 'max', 'a1, a2, ...');
        AddBuiltin(Result, 'min', 'a1, a2, ...');
        AddBuiltin(Result, 'mod', 'a, p');
        AddBuiltin(Result, 'sin', 'x');
        AddBuiltin(Result, 'cos', 'x');
        AddBuiltin(Result, 'write', 'unit, format');
        AddBuiltin(Result, 'read', 'unit, format');
        AddBuiltin(Result, 'print', 'format, values...');
      end;
    COMP_LANG_COBOL:
      begin
        AddBuiltin(Result, 'LENGTH', 'argument');
        AddBuiltin(Result, 'TRIM', 'argument');
        AddBuiltin(Result, 'UPPER-CASE', 'argument');
        AddBuiltin(Result, 'LOWER-CASE', 'argument');
        AddBuiltin(Result, 'NUMVAL', 'argument');
        AddBuiltin(Result, 'REVERSE', 'argument');
        AddBuiltin(Result, 'CURRENT-DATE', '');
      end;
  else
    { C/C++ 와 기타 }
    AddBuiltin(Result, 'printf', 'const char *format, ...', ': int');
    AddBuiltin(Result, 'scanf', 'const char *format, ...', ': int');
    AddBuiltin(Result, 'sprintf', 'char *buffer, const char *format, ...', ': int');
    AddBuiltin(Result, 'fprintf', 'FILE *stream, const char *format, ...', ': int');
    AddBuiltin(Result, 'strcpy', 'char *dest, const char *src', ': char*');
    AddBuiltin(Result, 'strcat', 'char *dest, const char *src', ': char*');
    AddBuiltin(Result, 'strlen', 'const char *str', ': size_t');
    AddBuiltin(Result, 'strcmp', 'const char *s1, const char *s2', ': int');
    AddBuiltin(Result, 'malloc', 'size_t size', ': void*');
    AddBuiltin(Result, 'free', 'void *ptr');
    AddBuiltin(Result, 'fopen', 'const char *filename, const char *mode', ': FILE*');
    AddBuiltin(Result, 'fclose', 'FILE *stream', ': int');
    AddBuiltin(Result, 'MessageBox', 'HWND hWnd, LPCTSTR text, LPCTSTR caption, UINT type', ': int');
    AddBuiltin(Result, 'SendMessage', 'HWND hWnd, UINT msg, WPARAM wParam, LPARAM lParam', ': LRESULT');
    AddBuiltin(Result, 'GetDlgItem', 'HWND hDlg, int id', ': HWND');
    AddBuiltin(Result, 'SetWindowText', 'HWND hWnd, LPCTSTR text', ': BOOL');
    AddBuiltin(Result, 'GetWindowText', 'HWND hWnd, LPTSTR buffer, int maxCount', ': int');
    AddBuiltin(Result, 'CreateWindowEx', 'DWORD exStyle, LPCTSTR className, LPCTSTR windowName, DWORD style, int x, int y, int width, int height, HWND parent, HMENU menu, HINSTANCE instance, LPVOID param', ': HWND');
  end;
end;

{ ---- 문서 정의 파싱 ---- }

function BytesToU(const Text: RawByteString): UnicodeString;
var
  i: Integer;
begin
  { 식별자/구두점은 ASCII 라 바이트를 그대로 옮겨도 구조가 유지된다 }
  SetLength(Result, Length(Text));
  for i := 1 to Length(Text) do
    Result[i] := WideChar(Ord(Text[i]));
end;

{ OpenPos 의 '(' 와 짝이 맞는 ')' 위치. 문자열/주석 안은 건너뛴다. 없으면 0 }
function FindMatchingParenU(const S: UnicodeString; OpenPos, Lang: Integer): Integer;
var
  i, depth: Integer;
  quote: WideChar;
begin
  Result := 0;
  depth := 0;
  quote := #0;
  i := OpenPos;
  while i <= Length(S) do
  begin
    if quote <> #0 then
    begin
      if S[i] = quote then
      begin
        if (i < Length(S)) and (S[i + 1] = quote) and
          (Lang in [COMP_LANG_PASCAL, COMP_LANG_VB, COMP_LANG_BASIC,
           COMP_LANG_FORTRAN, COMP_LANG_COBOL]) then
          Inc(i)
        else
          quote := #0;
      end
      else if (S[i] = '\') and
        (Lang in [COMP_LANG_C, COMP_LANG_JAVA, COMP_LANG_CSHARP, COMP_LANG_PYTHON]) then
        Inc(i);
      Inc(i);
      Continue;
    end;
    { 주석 건너뛰기 (논리 줄로 합쳐진 상태라 줄 주석은 끝까지로 본다) }
    if (Lang in [COMP_LANG_C, COMP_LANG_JAVA, COMP_LANG_CSHARP, COMP_LANG_PASCAL]) and
      (Copy(S, i, 2) = '//') then
      Exit(0);
    if (Lang in [COMP_LANG_C, COMP_LANG_JAVA, COMP_LANG_CSHARP]) and
      (Copy(S, i, 2) = '/*') then
    begin
      i := i + 2;
      while (i < Length(S)) and (Copy(S, i, 2) <> '*/') do Inc(i);
      Inc(i, 2);
      Continue;
    end;
    if (Lang = COMP_LANG_PASCAL) and (S[i] = '{') then
    begin
      while (i <= Length(S)) and (S[i] <> '}') do Inc(i);
      Inc(i);
      Continue;
    end;
    if (Lang = COMP_LANG_PASCAL) and (Copy(S, i, 2) = '(*') then
    begin
      i := i + 2;
      while (i < Length(S)) and (Copy(S, i, 2) <> '*)') do Inc(i);
      Inc(i, 2);
      Continue;
    end;
    if (Lang = COMP_LANG_PYTHON) and (S[i] = '#') then
      Exit(0);
    case S[i] of
      '''':
        if not (Lang in [COMP_LANG_VB, COMP_LANG_BASIC]) then
          quote := S[i]
        else
          Exit(0);   { VB/FreeBASIC 에서는 주석 시작 }
      '"': quote := S[i];
      '(':
        Inc(depth);
      ')':
        begin
          Dec(depth);
          if depth = 0 then Exit(i);
        end;
    end;
    Inc(i);
  end;
end;

{ Pos 부터 이름(점/:: 로 이어진 체인 포함)을 읽는다 }
function ReadNameChainU(const S: UnicodeString; Pos: Integer;
  AllowHyphen: Boolean; out Name: UnicodeString; out NextPos: Integer): Boolean;
var
  i, st: Integer;
begin
  Result := False;
  Name := '';
  i := Pos;
  while (i <= Length(S)) and IsSpaceU(S[i]) do Inc(i);
  if (i > Length(S)) or not CompIsIdentStart(S[i]) then
  begin
    NextPos := i;
    Exit;
  end;
  st := i;
  while i <= Length(S) do
  begin
    if CompIsIdentPart(S[i], AllowHyphen) then
      Inc(i)
    else if (S[i] = '.') and (i < Length(S)) and CompIsIdentStart(S[i + 1]) then
      Inc(i)
    else if (Copy(S, i, 2) = '::') and (i + 2 <= Length(S)) and
      CompIsIdentStart(S[i + 2]) then
      Inc(i, 2)
    else
      Break;
  end;
  Name := Copy(S, st, i - st);
  NextPos := i;
  Result := Name <> '';
end;

{ 이름 뒤의 괄호 파라미터와 그 뒤 문자열을 뽑는다. 괄호가 없으면 Params='' }
procedure ReadParamsU(const S: UnicodeString; Pos, Lang: Integer;
  out Params, Rest: UnicodeString);
var
  i, closePos: Integer;
begin
  Params := '';
  i := Pos;
  while (i <= Length(S)) and IsSpaceU(S[i]) do Inc(i);
  { 제네릭 표기 건너뛰기 }
  if (i <= Length(S)) and (S[i] = '<') then
  begin
    while (i <= Length(S)) and (S[i] <> '>') do Inc(i);
    Inc(i);
    while (i <= Length(S)) and IsSpaceU(S[i]) do Inc(i);
  end;
  if (i <= Length(S)) and (S[i] = '(') then
  begin
    closePos := FindMatchingParenU(S, i, Lang);
    if closePos = 0 then
    begin
      Params := Copy(S, i + 1, MaxInt);
      Rest := '';
      Exit;
    end;
    Params := Copy(S, i + 1, closePos - i - 1);
    Rest := Trim(Copy(S, closePos + 1, MaxInt));
  end
  else
    Rest := Trim(Copy(S, i, MaxInt));
end;

function CutAtU(const S: UnicodeString; const Delims: UnicodeString): UnicodeString;
var
  i: Integer;
begin
  Result := S;
  for i := 1 to Length(S) do
    if Pos(S[i], Delims) > 0 then
      Exit(Trim(Copy(S, 1, i - 1)));
end;

procedure ParsePascalDef(const S: UnicodeString; var Sigs: TCompSignatures);
var
  kwPos, i, nextPos: Integer;
  name, params, rest, suffix: UnicodeString;
  keywords: array[0..3] of UnicodeString;
begin
  keywords[0] := 'procedure';
  keywords[1] := 'function';
  keywords[2] := 'constructor';
  keywords[3] := 'destructor';
  kwPos := 0;
  for i := 0 to 3 do
  begin
    kwPos := FindWordU(S, keywords[i], 1);
    if kwPos > 0 then
    begin
      if not ReadNameChainU(S, kwPos + Length(keywords[i]), False, name, nextPos) then
        Exit;
      ReadParamsU(S, nextPos, COMP_LANG_PASCAL, params, rest);
      suffix := '';
      if (rest <> '') and (rest[1] = ':') then
        suffix := CutAtU(rest, ';=');
      AddSignature(Sigs, CompMakeSignature(name, params, suffix));
      Exit;
    end;
  end;
end;

procedure ParsePythonDef(const S: UnicodeString; var Sigs: TCompSignatures);
var
  kwPos, nextPos: Integer;
  name, params, rest, suffix: UnicodeString;
begin
  kwPos := FindWordU(S, 'def', 1);
  if kwPos = 0 then Exit;
  if not ReadNameChainU(S, kwPos + 3, False, name, nextPos) then Exit;
  ReadParamsU(S, nextPos, COMP_LANG_PYTHON, params, rest);
  suffix := '';
  if Copy(rest, 1, 2) = '->' then
    suffix := CutAtU(rest, ':');
  AddSignature(Sigs, CompMakeSignature(name, params, suffix));
end;

procedure ParseVbDef(const S: UnicodeString; Lang: Integer;
  var Sigs: TCompSignatures);
var
  kwPos, kwLen, nextPos: Integer;
  name, params, rest, suffix: UnicodeString;
begin
  kwPos := FindWordU(S, 'sub', 1);
  kwLen := 3;
  if kwPos = 0 then
  begin
    kwPos := FindWordU(S, 'function', 1);
    kwLen := 8;
  end;
  if kwPos = 0 then Exit;
  if Pos('=', Copy(S, 1, kwPos - 1)) > 0 then Exit;
  if not ReadNameChainU(S, kwPos + kwLen, False, name, nextPos) then Exit;
  ReadParamsU(S, nextPos, Lang, params, rest);
  suffix := '';
  if WordAtU(rest, 1, 'as') then
    suffix := CutAtU(rest, '''');
  AddSignature(Sigs, CompMakeSignature(name, params, suffix));
end;

procedure ParseFortranDef(const S: UnicodeString; var Sigs: TCompSignatures);
var
  kwPos, kwLen, nextPos: Integer;
  name, params, rest: UnicodeString;
begin
  if WordAtU(Trim(S), 1, 'end') then Exit;
  kwPos := FindWordU(S, 'subroutine', 1);
  kwLen := 10;
  if kwPos = 0 then
  begin
    kwPos := FindWordU(S, 'function', 1);
    kwLen := 8;
  end;
  if kwPos = 0 then Exit;
  if not ReadNameChainU(S, kwPos + kwLen, False, name, nextPos) then Exit;
  ReadParamsU(S, nextPos, COMP_LANG_FORTRAN, params, rest);
  AddSignature(Sigs, CompMakeSignature(name, params, ''));
end;

function IsModifierU(const Tok: UnicodeString): Boolean;
const
  MODS: array[0..27] of UnicodeString = (
    'public', 'private', 'protected', 'internal', 'static', 'virtual',
    'override', 'abstract', 'final', 'sealed', 'extern', 'inline',
    'async', 'partial', 'unsafe', 'volatile', 'transient', 'synchronized',
    'native', 'strictfp', 'constexpr', 'friend', 'explicit', 'new',
    'class', 'record', 'struct', 'interface');
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(MODS) do
    if SameU(Tok, MODS[i]) then Exit(True);
end;

procedure ParseCLikeDef(const S: UnicodeString; Lang: Integer;
  var Sigs: TCompSignatures);
const
  REJECT_FIRST: array[0..19] of UnicodeString = (
    'if', 'for', 'foreach', 'while', 'switch', 'catch', 'return', 'sizeof',
    'typeof', 'nameof', 'new', 'delete', 'throw', 'case', 'using', 'lock',
    'fixed', 'checked', 'unchecked', 'else');
var
  openPos, closePos, i: Integer;
  before, rest, name, params, suffix, retType: UnicodeString;
  toks: TCompWords;
begin
  openPos := Pos('(', S);
  if openPos = 0 then Exit;
  before := Trim(Copy(S, 1, openPos - 1));
  if (before = '') or (before[1] = '#') then Exit;
  if (Pos('=', before) > 0) or (Pos(';', before) > 0) or
    (Pos('->', before) > 0) or (Pos('?', before) > 0) or
    (Pos('+', before) > 0) then Exit;
  closePos := FindMatchingParenU(S, openPos, Lang);
  if closePos = 0 then Exit;
  params := Copy(S, openPos + 1, closePos - openPos - 1);
  rest := Trim(Copy(S, closePos + 1, MaxInt));
  { 닫는 괄호 뒤는 본문/선언 끝/수식어만 허용 (호출 뒤 연산자 등은 제외) }
  if rest <> '' then
    if not ((rest[1] = '{') or (rest[1] = ';') or (rest[1] = ':') or
      WordAtU(rest, 1, 'const') or WordAtU(rest, 1, 'override') or
      WordAtU(rest, 1, 'final') or WordAtU(rest, 1, 'throws') or
      WordAtU(rest, 1, 'noexcept') or WordAtU(rest, 1, 'where') or
      (Copy(rest, 1, 2) = '->') or (Copy(rest, 1, 2) = '= ')) then
      Exit;
  toks := SplitTokensU(before);
  if Length(toks) = 0 then Exit;
  for i := 0 to High(REJECT_FIRST) do
    if SameU(toks[0], REJECT_FIRST[i]) then Exit;
  name := toks[High(toks)];
  { 포인터/참조 반환 표기 분리 }
  retType := '';
  while (name <> '') and ((name[1] = '*') or (name[1] = '&')) do
  begin
    retType := retType + name[1];
    Delete(name, 1, 1);
  end;
  if (name = '') or not CompIsIdentStart(name[1]) then Exit;
  if WordAtU(name, 1, 'operator') then Exit;
  if Length(toks) = 1 then
  begin
    { 토큰 하나면 생성자 형태(이름이 대문자 시작 + 본문)만 인정 }
    if (rest = '') or (rest[1] <> '{') then Exit;
    if (name[1] < 'A') or (name[1] > 'Z') then Exit;
  end
  else
  begin
    { 이름 앞 토큰이 반환형/수식어여야 한다 (호출 문장과 구분) }
    if not IsModifierU(toks[High(toks) - 1]) then
      retType := toks[High(toks) - 1] + retType;
  end;
  suffix := '';
  if (retType <> '') and not SameU(retType, 'void') then
    suffix := ': ' + retType;
  AddSignature(Sigs, CompMakeSignature(name, params, suffix));
end;

function IsDefStartU(const Line: UnicodeString; Lang: Integer): Boolean;
var
  t: UnicodeString;
  kwPos: Integer;
  toks: TCompWords;
  i: Integer;
begin
  Result := False;
  t := Trim(Line);
  if t = '' then Exit;
  case Lang of
    COMP_LANG_PASCAL:
      Result := (FindWordU(t, 'procedure', 1) > 0) or
        (FindWordU(t, 'function', 1) > 0) or
        (FindWordU(t, 'constructor', 1) > 0) or
        (FindWordU(t, 'destructor', 1) > 0);
    COMP_LANG_PYTHON:
      Result := WordAtU(t, 1, 'def') or
        (WordAtU(t, 1, 'async') and (FindWordU(t, 'def', 1) > 0));
    COMP_LANG_VB, COMP_LANG_BASIC:
      begin
        kwPos := FindWordU(t, 'sub', 1);
        if kwPos = 0 then kwPos := FindWordU(t, 'function', 1);
        if kwPos = 0 then Exit;
        toks := SplitTokensU(Copy(t, 1, kwPos - 1));
        Result := True;
        for i := 0 to High(toks) do
          if not (IsModifierU(toks[i]) or SameU(toks[i], 'declare') or
            SameU(toks[i], 'shared') or SameU(toks[i], 'overloads') or
            SameU(toks[i], 'mustoverride') or SameU(toks[i], 'notoverridable') or
            SameU(toks[i], 'lib') or SameU(toks[i], 'alias')) then
            Result := False;
      end;
    COMP_LANG_FORTRAN:
      Result := not WordAtU(t, 1, 'end') and
        ((FindWordU(t, 'subroutine', 1) > 0) or
         (FindWordU(t, 'function', 1) > 0));
    COMP_LANG_COBOL:
      Result := False;
  else
    { C 계열: 괄호가 있고 대입/전처리가 아닌 줄을 후보로 본다 }
    Result := (Pos('(', t) > 0) and (t[1] <> '#') and
      (Pos('=', Copy(t, 1, Pos('(', t) - 1)) = 0);
  end;
end;

function IsLogicalCompleteU(const S: UnicodeString; Lang, Lines: Integer): Boolean;
var
  openPos, closePos: Integer;
  rest: UnicodeString;
begin
  openPos := Pos('(', S);
  if openPos = 0 then
    Exit(Lines >= 1);   { 파라미터 없는 정의 }
  closePos := FindMatchingParenU(S, openPos, Lang);
  if closePos = 0 then
    Exit(Lines >= 10);
  if Lang in [COMP_LANG_C, COMP_LANG_JAVA, COMP_LANG_CSHARP, COMP_LANG_GENERIC] then
  begin
    rest := Trim(Copy(S, closePos + 1, MaxInt));
    { 본문 중괄호가 다음 줄에 있을 수 있어 한 줄 더 기다린다 }
    Result := (rest <> '') or (Lines >= 3);
  end
  else
    Result := True;
end;

procedure ParseLogicalDef(const S: UnicodeString; Lang: Integer;
  var Sigs: TCompSignatures);
begin
  case Lang of
    COMP_LANG_PASCAL: ParsePascalDef(S, Sigs);
    COMP_LANG_PYTHON: ParsePythonDef(S, Sigs);
    COMP_LANG_VB, COMP_LANG_BASIC: ParseVbDef(S, Lang, Sigs);
    COMP_LANG_FORTRAN: ParseFortranDef(S, Sigs);
    COMP_LANG_COBOL: ;
  else
    ParseCLikeDef(S, Lang, Sigs);
  end;
end;

function CompParseSignatures(const Text: RawByteString;
  Lang: Integer): TCompSignatures;
var
  u, line, pending: UnicodeString;
  i, st, pendingLines: Integer;
begin
  Result := nil;
  u := BytesToU(Text);
  pending := '';
  pendingLines := 0;
  st := 1;
  for i := 1 to Length(u) + 1 do
  begin
    if (i <= Length(u)) and (u[i] <> #10) then Continue;
    line := Trim(Copy(u, st, i - st));
    st := i + 1;
    if pending = '' then
    begin
      if not IsDefStartU(line, Lang) then Continue;
      pending := line;
      pendingLines := 1;
    end
    else
    begin
      pending := pending + ' ' + line;
      Inc(pendingLines);
    end;
    if IsLogicalCompleteU(pending, Lang, pendingLines) or
      (pendingLines >= 10) then
    begin
      ParseLogicalDef(pending, Lang, Result);
      pending := '';
      pendingLines := 0;
    end;
    if Length(Result) >= COMP_MAX_SIGNATURES then Break;
  end;
  if pending <> '' then
    ParseLogicalDef(pending, Lang, Result);
end;

{ ---- 호출 맥락 계산 ---- }

type
  TCallFrame = record
    Name: UnicodeString;      { 빈 문자열이면 그룹 괄호 }
    ParamIndex: Integer;
    OpenOffset: Integer;      { 0부터 }
    OtherDepth: Integer;      { 대괄호/중괄호 중첩 깊이 (안의 쉼표는 세지 않음) }
  end;

function IsCallKeywordU(const Name: UnicodeString): Boolean;
const
  KW: array[0..23] of UnicodeString = (
    'if', 'for', 'foreach', 'while', 'switch', 'catch', 'return', 'sizeof',
    'typeof', 'nameof', 'checked', 'unchecked', 'lock', 'using', 'fixed',
    'with', 'until', 'repeat', 'begin', 'end', 'select', 'when', 'case',
    'function');
var
  i: Integer;
begin
  Result := False;
  for i := 0 to High(KW) do
    if SameU(Name, KW[i]) then Exit(True);
end;

{ '(' 바로 앞의 함수 이름(점/:: 체인 포함)을 뽑는다. 없으면 빈 문자열 }
function ExtractCallNameU(const Text: RawByteString; OpenPos, Lang: Integer): UnicodeString;
var
  j, st: Integer;
  c: AnsiChar;
  allowHyphen: Boolean;
begin
  Result := '';
  allowHyphen := Lang = COMP_LANG_COBOL;
  j := OpenPos - 1;
  while (j >= 1) and (Text[j] in [' ', #9, #10, #13]) do Dec(j);
  if j < 1 then Exit;
  st := j;
  while st >= 1 do
  begin
    c := Text[st];
    if ((c >= 'A') and (c <= 'Z')) or ((c >= 'a') and (c <= 'z')) or
      ((c >= '0') and (c <= '9')) or (c = '_') or (c = '.') or (c = ':') or
      (allowHyphen and (c = '-')) then
      Dec(st)
    else
      Break;
  end;
  Inc(st);
  while (st <= j) and ((Text[st] = '.') or (Text[st] = ':')) do Inc(st);
  while (j >= st) and ((Text[j] = '.') or (Text[j] = ':')) do Dec(j);
  if j < st then Exit;
  Result := UnicodeString(Copy(Text, st, j - st + 1));
  if not CompIsIdentStart(LastSegmentU(Result)[1]) then
    Result := ''
  else if IsCallKeywordU(LastSegmentU(Result)) then
    Result := '';
end;

function CompCallContext(const Text: RawByteString; Lang: Integer;
  out FuncName: UnicodeString; out ParamIndex, OpenOffset: Integer): Boolean;
const
  MODE_NORMAL = 0;
  MODE_STRING = 1;
  MODE_LINE_COMMENT = 2;
  MODE_BLOCK_COMMENT = 3;
var
  stack: array of TCallFrame;
  i, mode: Integer;
  quote: AnsiChar;
  triple: Boolean;
  blockEnd: RawByteString;
  c, c2: AnsiChar;
begin
  Result := False;
  FuncName := '';
  ParamIndex := 0;
  OpenOffset := -1;
  SetLength(stack, 0);
  mode := MODE_NORMAL;
  quote := #0;
  triple := False;
  blockEnd := '';
  i := 1;
  while i <= Length(Text) do
  begin
    c := Text[i];
    if i < Length(Text) then c2 := Text[i + 1] else c2 := #0;
    case mode of
      MODE_STRING:
        begin
          if triple then
          begin
            if (c = quote) and (Copy(Text, i, 3) = quote + quote + quote) then
            begin
              mode := MODE_NORMAL;
              triple := False;
              Inc(i, 3);
              Continue;
            end;
          end
          else if c = quote then
          begin
            if (c2 = quote) and
              (Lang in [COMP_LANG_PASCAL, COMP_LANG_VB, COMP_LANG_BASIC,
               COMP_LANG_FORTRAN, COMP_LANG_COBOL]) then
              Inc(i)   { 따옴표 겹침 이스케이프 }
            else
              mode := MODE_NORMAL;
          end
          else if (c = '\') and
            (Lang in [COMP_LANG_C, COMP_LANG_JAVA, COMP_LANG_CSHARP,
             COMP_LANG_PYTHON, COMP_LANG_GENERIC]) then
            Inc(i)
          else if (c = #10) and (Lang <> COMP_LANG_PYTHON) then
            mode := MODE_NORMAL;   { 닫히지 않은 문자열은 줄 끝에서 회복 }
        end;
      MODE_LINE_COMMENT:
        if c = #10 then mode := MODE_NORMAL;
      MODE_BLOCK_COMMENT:
        if Copy(Text, i, Length(blockEnd)) = blockEnd then
        begin
          mode := MODE_NORMAL;
          Inc(i, Length(blockEnd));
          Continue;
        end;
    else
      { 일반 모드: 문자열/주석 시작 판정 }
      if (Lang = COMP_LANG_PYTHON) and (i + 2 <= Length(Text)) and
        ((c = '''') or (c = '"')) and (Text[i + 1] = c) and (Text[i + 2] = c) then
      begin
        mode := MODE_STRING;
        quote := c;
        triple := True;
        Inc(i, 3);
        Continue;
      end;
      if (Lang in [COMP_LANG_C, COMP_LANG_JAVA, COMP_LANG_CSHARP,
          COMP_LANG_PASCAL, COMP_LANG_GENERIC]) and (c = '/') and (c2 = '/') then
      begin
        mode := MODE_LINE_COMMENT;
        Inc(i, 2);
        Continue;
      end;
      if (Lang in [COMP_LANG_C, COMP_LANG_JAVA, COMP_LANG_CSHARP,
          COMP_LANG_GENERIC]) and (c = '/') and (c2 = '*') then
      begin
        mode := MODE_BLOCK_COMMENT;
        blockEnd := '*/';
        Inc(i, 2);
        Continue;
      end;
      if (Lang = COMP_LANG_PASCAL) and (c = '{') then
      begin
        mode := MODE_BLOCK_COMMENT;
        blockEnd := '}';
        Inc(i);
        Continue;
      end;
      if (Lang = COMP_LANG_PASCAL) and (c = '(') and (c2 = '*') then
      begin
        mode := MODE_BLOCK_COMMENT;
        blockEnd := '*)';
        Inc(i, 2);
        Continue;
      end;
      if ((Lang = COMP_LANG_PYTHON) and (c = '#')) or
        ((Lang in [COMP_LANG_VB, COMP_LANG_BASIC]) and (c = '''')) or
        ((Lang = COMP_LANG_FORTRAN) and (c = '!')) or
        ((Lang = COMP_LANG_COBOL) and (c = '*') and (c2 = '>')) then
      begin
        mode := MODE_LINE_COMMENT;
        Inc(i);
        Continue;
      end;
      if ((c = '''') and not (Lang in [COMP_LANG_VB, COMP_LANG_BASIC])) or
        (c = '"') then
      begin
        mode := MODE_STRING;
        quote := c;
        triple := False;
        Inc(i);
        Continue;
      end;
      case c of
        '(':
          begin
            SetLength(stack, Length(stack) + 1);
            stack[High(stack)].Name := ExtractCallNameU(Text, i, Lang);
            stack[High(stack)].ParamIndex := 0;
            stack[High(stack)].OpenOffset := i - 1;
            stack[High(stack)].OtherDepth := 0;
          end;
        ')':
          if Length(stack) > 0 then
            SetLength(stack, Length(stack) - 1);
        '[', '{':
          if Length(stack) > 0 then
            Inc(stack[High(stack)].OtherDepth);
        ']', '}':
          if (Length(stack) > 0) and (stack[High(stack)].OtherDepth > 0) then
            Dec(stack[High(stack)].OtherDepth);
        ',':
          if (Length(stack) > 0) and (stack[High(stack)].Name <> '') and
            (stack[High(stack)].OtherDepth = 0) then
            Inc(stack[High(stack)].ParamIndex);
      end;
    end;
    Inc(i);
  end;
  { 가장 안쪽의 이름 있는 호출을 돌려준다 (그룹 괄호 안이면 바깥 호출) }
  for i := High(stack) downto 0 do
    if stack[i].Name <> '' then
    begin
      FuncName := stack[i].Name;
      ParamIndex := stack[i].ParamIndex;
      OpenOffset := stack[i].OpenOffset;
      Exit(True);
    end;
end;

end.
