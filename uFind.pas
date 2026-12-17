unit uFind;
{ 에디터 찾기/바꾸기, 줄 이동, 북마크의 순수 로직 (Windows API 없음).
  Scintilla 호출과 대화상자는 uMain 이 맡고, 여기서는 검색 범위 계획,
  옵션 플래그 조합, 기록 목록, 북마크 목록 계산만 한다. }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

const
  { Scintilla 검색 플래그 (SCI_SETSEARCHFLAGS) }
  SCFIND_WHOLEWORD = 2;
  SCFIND_MATCHCASE = 4;
  SCFIND_REGEXP    = $00200000;
  SCFIND_POSIX     = $00400000;   { ( ) 를 캡처 그룹으로, \1 로 참조 }

  FIND_HISTORY_MAX = 10;          { 찾기/바꾸기 기록 보관 개수 }

type
  TFindOptions = record
    MatchCase: Boolean;           { 대소문자 구분 }
    WholeWord: Boolean;           { 단어 단위 }
    Regex: Boolean;               { 정규식 }
  end;

  TFindHistory = array of UnicodeString;
  TBookmarkLines = array of Integer;   { 1부터 세는 줄 번호, 오름차순 }

{ 옵션 조합을 Scintilla 검색 플래그로 바꾼다.
  정규식이면 POSIX 방식(괄호 캡처, \1 참조)을 함께 켠다 }
function FindSearchFlags(const Opt: TFindOptions): Integer;

{ 검색 대상 범위 계획. Attempt 0 은 현재 선택 위치에서 문서 끝(또는 처음)
  방향, Attempt 1 은 반대쪽 끝에서 순환하는 범위다.
  뒤로 찾기는 TargetStart > TargetEnd 인 범위로 표현한다(Scintilla 규칙).
  시작과 끝이 같은 빈 범위도 True 다. 문서 끝(또는 빈 문서)에서
  빈 문자열과 일치하는 정규식(^, x* 등)을 찾을 수 있어야 하기 때문이다 }
function FindPlan(DocLen, SelStart, SelEnd: Integer; Forward: Boolean;
  Attempt: Integer; out TargetStart, TargetEnd: Integer): Boolean;

{ 모두 바꾸기에서 교체 후 다음 검색 시작 위치.
  빈 문자열과 일치한 경우(MatchLen = 0)는 무한 반복을 막기 위해
  한 칸 더 전진한다 }
function FindAdvanceAfterReplace(MatchStart, MatchLen,
  ReplacedLen: Integer): Integer;

{ 기록 목록 맨 앞에 항목을 넣는다. 같은 항목이 있으면 앞으로 옮기고,
  최대 개수를 넘으면 오래된 것부터 버린다. 빈 문자열은 넣지 않는다 }
procedure FindHistoryAdd(var History: TFindHistory;
  const Item: UnicodeString; MaxCount: Integer = FIND_HISTORY_MAX);

{ 줄 번호 입력 파싱. 양의 정수만 받고 1..LineCount 범위로 자른다.
  숫자가 아니거나 0 이하면 False }
function FindParseLineNo(const S: UnicodeString; LineCount: Integer;
  out LineNo: Integer): Boolean;

{ 북마크 토글. 추가했으면 True, 지웠으면 False. 목록은 오름차순 유지 }
function BookmarkToggle(var Lines: TBookmarkLines; Line: Integer): Boolean;
function BookmarkContains(const Lines: TBookmarkLines; Line: Integer): Boolean;
{ 현재 줄 다음(Forward) 또는 이전 북마크. 현재 줄 자체는 건너뛰고,
  끝에 닿으면 반대쪽 끝으로 순환하며 Wrapped 를 True 로 알린다.
  북마크가 없으면 False }
function BookmarkNext(const Lines: TBookmarkLines; CurrentLine: Integer;
  Forward: Boolean; out Line: Integer; out Wrapped: Boolean): Boolean;

implementation

function FindSearchFlags(const Opt: TFindOptions): Integer;
begin
  Result := 0;
  if Opt.WholeWord then Result := Result or SCFIND_WHOLEWORD;
  if Opt.MatchCase then Result := Result or SCFIND_MATCHCASE;
  if Opt.Regex then Result := Result or SCFIND_REGEXP or SCFIND_POSIX;
end;

function FindPlan(DocLen, SelStart, SelEnd: Integer; Forward: Boolean;
  Attempt: Integer; out TargetStart, TargetEnd: Integer): Boolean;
begin
  if SelStart < 0 then SelStart := 0;
  if SelEnd < SelStart then SelEnd := SelStart;
  if SelEnd > DocLen then SelEnd := DocLen;
  if Forward then
  begin
    if Attempt = 0 then
    begin
      TargetStart := SelEnd;
      TargetEnd := DocLen;
    end
    else
    begin
      { 순환: 문서 처음부터 다시. 현재 선택과 겹치는 일치도
        찾을 수 있게 전체 범위를 본다 }
      TargetStart := 0;
      TargetEnd := DocLen;
    end;
  end
  else
  begin
    if Attempt = 0 then
    begin
      TargetStart := SelStart;
      TargetEnd := 0;
    end
    else
    begin
      TargetStart := DocLen;
      TargetEnd := 0;
    end;
  end;
  Result := True;
end;

function FindAdvanceAfterReplace(MatchStart, MatchLen,
  ReplacedLen: Integer): Integer;
begin
  Result := MatchStart + ReplacedLen;
  if MatchLen = 0 then
    Inc(Result);
end;

procedure FindHistoryAdd(var History: TFindHistory;
  const Item: UnicodeString; MaxCount: Integer);
var
  i, n: Integer;
  tmp: TFindHistory;
begin
  if Item = '' then Exit;
  if MaxCount < 1 then MaxCount := 1;
  SetLength(tmp, 1);
  tmp[0] := Item;
  n := 1;
  for i := 0 to High(History) do
  begin
    if n >= MaxCount then Break;
    if History[i] = Item then Continue;
    SetLength(tmp, n + 1);
    tmp[n] := History[i];
    Inc(n);
  end;
  History := tmp;
end;

function FindParseLineNo(const S: UnicodeString; LineCount: Integer;
  out LineNo: Integer): Boolean;
var
  t: UnicodeString;
  i, v: Integer;
begin
  Result := False;
  LineNo := 0;
  t := S;
  while (t <> '') and ((t[1] = ' ') or (t[1] = #9)) do
    Delete(t, 1, 1);
  while (t <> '') and ((t[Length(t)] = ' ') or (t[Length(t)] = #9)) do
    SetLength(t, Length(t) - 1);
  if t = '' then Exit;
  v := 0;
  for i := 1 to Length(t) do
  begin
    if (t[i] < '0') or (t[i] > '9') then Exit;
    { 아주 긴 입력이 넘치지 않게 일정 값에서 멈춘다 (어차피 범위로 자른다) }
    if v < 100000000 then
      v := v * 10 + (Ord(t[i]) - Ord('0'));
  end;
  if v <= 0 then Exit;
  if LineCount < 1 then LineCount := 1;
  if v > LineCount then v := LineCount;
  LineNo := v;
  Result := True;
end;

function BookmarkContains(const Lines: TBookmarkLines; Line: Integer): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(Lines) do
    if Lines[i] = Line then Exit(True);
  Result := False;
end;

function BookmarkToggle(var Lines: TBookmarkLines; Line: Integer): Boolean;
var
  i, pos: Integer;
begin
  if Line < 1 then Exit(False);
  for i := 0 to High(Lines) do
    if Lines[i] = Line then
    begin
      for pos := i to High(Lines) - 1 do
        Lines[pos] := Lines[pos + 1];
      SetLength(Lines, Length(Lines) - 1);
      Exit(False);
    end;
  pos := Length(Lines);
  for i := 0 to High(Lines) do
    if Lines[i] > Line then
    begin
      pos := i;
      Break;
    end;
  SetLength(Lines, Length(Lines) + 1);
  for i := High(Lines) downto pos + 1 do
    Lines[i] := Lines[i - 1];
  Lines[pos] := Line;
  Result := True;
end;

function BookmarkNext(const Lines: TBookmarkLines; CurrentLine: Integer;
  Forward: Boolean; out Line: Integer; out Wrapped: Boolean): Boolean;
var
  i: Integer;
begin
  Result := False;
  Line := 0;
  Wrapped := False;
  if Length(Lines) = 0 then Exit;
  if Forward then
  begin
    for i := 0 to High(Lines) do
      if Lines[i] > CurrentLine then
      begin
        Line := Lines[i];
        Exit(True);
      end;
    Line := Lines[0];
    Wrapped := Line <> CurrentLine;
    Result := True;
  end
  else
  begin
    for i := High(Lines) downto 0 do
      if Lines[i] < CurrentLine then
      begin
        Line := Lines[i];
        Exit(True);
      end;
    Line := Lines[High(Lines)];
    Wrapped := Line <> CurrentLine;
    Result := True;
  end;
end;

end.
