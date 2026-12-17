unit uCodeGen;
{ 폼 모델 -> 소스 코드 생성기
  (FPC, Python, FreeBASIC, C(BCC), gfortran, Java, C#, VB.NET).
  소스 파일 안에 MIDE:HEAD:BEGIN/END 로 표시된 자동 생성 영역만 다시 만들고,
  그 밖의 사용자 코드는 건드리지 않는다. 이벤트 핸들러 골격은 없을 때만 추가한다.
  (gfortran 은 TAIL 영역도 모델에 따라 다시 만든다.) }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  SysUtils, uIni, uFormModel;

const
  GEN_FPC  = 'fpc-win32';
  GEN_PY   = 'python-tk';
  GEN_FB   = 'fb-win32';
  GEN_C    = 'c-win32';
  GEN_F90  = 'gfortran-win32';
  GEN_JAVA = 'java-swing';
  GEN_CS   = 'cs-winforms';
  GEN_VB   = 'vb-winforms';

function CodeGenKnown(const Id: UnicodeString): Boolean;
{ 이 컴파일러(코드 생성기)에서 만들 수 있는 컴포넌트인지 }
function KindSupported(const Backend: UnicodeString; K: TCompKind): Boolean;
{ 이 백엔드에서 속성창에 보여줄 속성인지 (ForeColor/FontName/TextAlign/Items/ReadOnly/MaxLength/TabStop 등) }
function PropSupported(const Backend: UnicodeString; K: TCompKind; const Prop: UnicodeString): Boolean;
{ 이 백엔드에서 연결할 수 있는 이벤트인지 }
function EventSupported(const Backend: UnicodeString; K: TCompKind; const Ev: UnicodeString): Boolean;
{ 새 소스 파일 전체 }
function NewSourceText(M: TFormModel): UnicodeString;
{ 기존 소스의 자동 생성 영역 갱신 + 없는 핸들러 골격 추가 }
function MergeSource(const Old: UnicodeString; M: TFormModel;
  out NewText, Err: UnicodeString): Boolean;
{ 핸들러 정의 줄을 찾기 위한 검색 문자열 (procedure X / def X / sub X ...) }
function HandlerDefKey(const Backend, Handler: UnicodeString): UnicodeString;
{ 정의 줄에서 본문(빈 줄)까지의 줄 수 }
function HandlerBodyOffset(const Backend: UnicodeString): Integer;

implementation

type
  TBk = (bkNone, bkFpc, bkPy, bkFb, bkC, bkF90, bkJava, bkCs, bkVb);

const
  TOK_HB = 'MIDE:HEAD:BEGIN';
  TOK_HE = 'MIDE:HEAD:END';
  TOK_TB = 'MIDE:TAIL:BEGIN';
  TOK_TE = 'MIDE:TAIL:END';
  TOK_ST = 'MIDE:STUBS';
  AUTO_MSG = '자동 생성 영역입니다. 디자이너가 다시 만들므로 직접 수정하지 마세요.';

function BkOf(const Id: UnicodeString): TBk;
begin
  if Id = GEN_FPC then Result := bkFpc
  else if Id = GEN_PY then Result := bkPy
  else if Id = GEN_FB then Result := bkFb
  else if Id = GEN_C then Result := bkC
  else if Id = GEN_F90 then Result := bkF90
  else if Id = GEN_JAVA then Result := bkJava
  else if Id = GEN_CS then Result := bkCs
  else if Id = GEN_VB then Result := bkVb
  else Result := bkNone;
end;

function CodeGenKnown(const Id: UnicodeString): Boolean;
begin
  Result := BkOf(Id) <> bkNone;
end;

function KindSupported(const Backend: UnicodeString; K: TCompKind): Boolean;
begin
  case BkOf(Backend) of
    bkFpc, bkFb, bkC, bkF90:
      Result := K in [ckButton, ckLabel, ckEdit, ckMemo, ckCheckBox, ckListBox, ckComboBox, ckGroupBox, ckPanel,
        ckRadioButton, ckProgressBar, ckTrackBar, ckTreeView, ckListView, ckTabControl, ckDateTime,
        ckNumeric, ckRichText, ckCustom];
    bkPy:
      Result := not (K in [ckDateTime, ckDataGridView, ckPictureBox, ckMaskedTextBox, ckCheckedListBox,
        ckLinkLabel, ckMonthCalendar]);
    bkJava:
      Result := not (K in [ckDataGridView, ckPictureBox, ckMaskedTextBox, ckCheckedListBox,
        ckLinkLabel, ckMonthCalendar]);
    bkCs, bkVb:
      Result := True;
  else
    Result := True;   { 백엔드 미정: 붙여넣기를 막지 않는다 }
  end;
end;


function IsWin32Bk(B: TBk): Boolean;
begin
  Result := B in [bkFpc, bkFb, bkC, bkF90];
end;

function PropSupported(const Backend: UnicodeString; K: TCompKind; const Prop: UnicodeString): Boolean;
var
  b: TBk;
begin
  b := BkOf(Backend);
  if Prop = 'ForeColor' then
    Result := (not IsWin32Bk(b)) and (K <> ckCustom)
  else if Prop = 'BackColor' then
    Result := (not IsWin32Bk(b)) and (K <> ckCustom)
  else if (Prop = 'FontName') or (Prop = 'FontBold') then
    Result := K <> ckCustom
  else if Prop = 'TextAlign' then
  begin
    Result := K in [ckButton, ckLabel, ckEdit, ckMemo, ckCheckBox, ckRadioButton, ckRichText, ckLinkLabel];
    if (b in [bkPy, bkJava]) and (K in [ckMemo, ckRichText]) then Result := False;
  end
  else if Prop = 'Items' then
    Result := K in [ckListBox, ckComboBox, ckCheckedListBox]
  else if Prop = 'ReadOnly' then
    Result := K in [ckEdit, ckMemo, ckRichText, ckMaskedTextBox, ckComboBox]
  else if Prop = 'MaxLength' then
  begin
    Result := K in [ckEdit, ckMemo, ckRichText, ckMaskedTextBox];
    if (b = bkPy) and (K <> ckEdit) then Result := False;
  end
  else if Prop = 'TabStop' then
    Result := not KindIsFrame(K)
  else
    Result := True;
end;

{ Win32 알림 코드. 지원하지 않으면 False }
function Win32Notify(K: TCompKind; const Ev: UnicodeString; out Code: Integer): Boolean;
begin
  Result := True;
  Code := 0;
  if Ev = KindPrimaryEvent(K) then
  begin
    case K of
      ckEdit, ckMemo, ckRichText: Code := 768;          { EN_CHANGE }
      ckListBox, ckComboBox: Code := 1;                 { LBN/CBN_SELCHANGE }
      ckTrackBar: Code := 1000;                         { WM_HSCROLL 전달 }
      ckTreeView: Code := -451;                         { TVN_SELCHANGEDW }
      ckListView: Code := -101;                         { LVN_ITEMCHANGED }
      ckTabControl: Code := -551;                       { TCN_SELCHANGE }
      ckNumeric: Code := -722;                          { UDN_DELTAPOS }
    else
      Code := 0;                                        { BN/STN_CLICKED }
    end;
  end
  else if Ev = 'Click' then
  begin
    if K in [ckButton, ckCheckBox, ckRadioButton, ckLabel] then Code := 0
    else Result := False;
  end
  else if Ev = 'CheckedChanged' then
  begin
    if K in [ckCheckBox, ckRadioButton] then Code := 0
    else Result := False;
  end
  else if Ev = 'DoubleClick' then
  begin
    case K of
      ckButton, ckCheckBox, ckRadioButton: Code := 5;   { BN_DBLCLK }
      ckLabel: Code := 1;                               { STN_DBLCLK }
      ckListBox, ckComboBox: Code := 2;                 { LBN/CBN_DBLCLK }
      ckTreeView, ckListView: Code := -3;               { NM_DBLCLK }
    else
      Result := False;
    end;
  end
  else if Ev = 'GotFocus' then
  begin
    case K of
      ckEdit, ckMemo, ckRichText: Code := 256;          { EN_SETFOCUS }
      ckListBox: Code := 4;                             { LBN_SETFOCUS }
      ckComboBox: Code := 3;                            { CBN_SETFOCUS }
    else
      Result := False;
    end;
  end
  else if Ev = 'LostFocus' then
  begin
    case K of
      ckEdit, ckMemo, ckRichText: Code := 512;          { EN_KILLFOCUS }
      ckListBox: Code := 5;                             { LBN_KILLFOCUS }
      ckComboBox: Code := 4;                            { CBN_KILLFOCUS }
    else
      Result := False;
    end;
  end
  else if Ev = 'TextChanged' then
  begin
    if K = ckComboBox then Code := 5                    { CBN_EDITCHANGE }
    else Result := False;
  end
  else if Ev = 'SelectedIndexChanged' then
  begin
    case K of
      ckTreeView: Code := -451;
      ckListView: Code := -101;
      ckTabControl: Code := -551;
    else
      Result := False;
    end;
  end
  else
    Result := False;
end;

function EventSupported(const Backend: UnicodeString; K: TCompKind; const Ev: UnicodeString): Boolean;
var
  code: Integer;
begin
  if IsWin32Bk(BkOf(Backend)) then
    Result := Win32Notify(K, Ev, code)
  else
    Result := True;
end;

{ 모델의 모든 핸들러 이름 (폼 이벤트 + 대표 + 추가, 중복 제거) }
function AllHandlers(M: TFormModel): TWideArray;
  procedure AddH(const H: UnicodeString);
  var
    i: Integer;
  begin
    if Trim(H) = '' then Exit;
    for i := 0 to High(Result) do
      if LowerCase(Result[i]) = LowerCase(Trim(H)) then Exit;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Trim(H);
  end;
var
  i, j: Integer;
  evs: TWideArray;
begin
  SetLength(Result, 0);
  evs := FormEventNames;
  for j := 0 to High(evs) do
    AddH(EventHandlerOf(M.FormEvents, evs[j]));
  for i := 0 to M.Count - 1 do
  begin
    AddH(M.Comps[i].Handler);
    evs := EventsForKind(M.Comps[i].Kind);
    for j := 0 to High(evs) do
      AddH(CompEventHandler(M.Comps[i], evs[j]));
  end;
end;

function FontPt(const C: TComp): Integer;
begin
  if C.FontSize > 0 then Result := C.FontSize else Result := 9;
end;

function FontFace(const C: TComp): UnicodeString;
begin
  if Trim(C.FontName) <> '' then Result := Trim(C.FontName) else Result := 'Segoe UI';
end;

function HasFontProp(const C: TComp): Boolean;
begin
  Result := (C.FontSize > 0) or (Trim(C.FontName) <> '') or C.FontBold;
end;

procedure L(var S: UnicodeString; const Line: UnicodeString = '');
begin
  S := S + Line + #10;
end;

function PasStr(const S: UnicodeString): UnicodeString;
begin
  Result := '''' + StringReplace(OneLine(S), '''', '''''', [rfReplaceAll]) + '''';
end;

function PyStr(const S: UnicodeString): UnicodeString;
begin
  Result := OneLine(S);
  Result := StringReplace(Result, '\', '\\', [rfReplaceAll]);
  Result := StringReplace(Result, '''', '\''', [rfReplaceAll]);
  Result := '''' + Result + '''';
end;

{ C: L"abc" L"\x548c" 처럼 ASCII 만 쓰는 와이드 문자열 (소스 인코딩과 무관) }
function CWide(const S: UnicodeString): UnicodeString;
var
  t, lit, r: UnicodeString;
  i, c: Integer;
  procedure Flush;
  begin
    if lit <> '' then
    begin
      if r <> '' then r := r + ' ';
      r := r + 'L"' + lit + '"';
      lit := '';
    end;
  end;
begin
  t := OneLine(S);
  lit := '';
  r := '';
  for i := 1 to Length(t) do
  begin
    c := Ord(t[i]);
    if (c >= 32) and (c < 127) and (c <> 34) and (c <> 92) and (c <> 63) then
      lit := lit + t[i]
    else
    begin
      Flush;
      lit := '\x' + IntToHex(c, 4);
      Flush;
    end;
  end;
  Flush;
  if r = '' then r := 'L""';
  Result := r;
end;

{ FreeBASIC: wstr(!"abc\u548c") }
function FbStr(const S: UnicodeString): UnicodeString;
var
  t, r: UnicodeString;
  i, c: Integer;
begin
  t := OneLine(S);
  r := '';
  for i := 1 to Length(t) do
  begin
    c := Ord(t[i]);
    if (c >= 32) and (c < 127) then
    begin
      if c = 34 then r := r + '\"'
      else if c = 92 then r := r + '\\'
      else r := r + t[i];
    end
    else
      r := r + '\u' + IntToHex(c, 4);
  end;
  Result := 'wstr(!"' + r + '")';
end;

{ Java: "abc\u548c" (소스 인코딩과 무관) }
function JStr(const S: UnicodeString): UnicodeString;
var
  t, r: UnicodeString;
  i, c: Integer;
begin
  t := OneLine(S);
  r := '';
  for i := 1 to Length(t) do
  begin
    c := Ord(t[i]);
    if (c >= 32) and (c < 127) then
    begin
      if c = 34 then r := r + '\"'
      else if c = 92 then r := r + '\\'
      else r := r + t[i];
    end
    else
      r := r + '\u' + IntToHex(c, 4);
  end;
  Result := '"' + r + '"';
end;

{ Fortran: UTF-16 코드 단위 배열 선언 (연속 줄 포함) }
function F90Arr(const Name, S: UnicodeString): UnicodeString;
var
  t, line, r: UnicodeString;
  i, v: Integer;
begin
  t := OneLine(S);
  r := '  integer(c_int16_t), target, save :: ' + Name + '(' + IntToStr(Length(t) + 1) + ') = [ &' + #10;
  line := '';
  for i := 1 to Length(t) do
  begin
    v := Ord(t[i]);
    if v >= 32768 then v := v - 65536;
    line := line + IntToStr(v) + '_c_int16_t, ';
    if (i mod 6) = 0 then
    begin
      r := r + '    ' + line + '&' + #10;
      line := '';
    end;
  end;
  r := r + '    ' + line + '0_c_int16_t]' + #10;
  Result := r;
end;

{ ---------------------------------------------------------------- FPC (Win32 API) }

function PasClass(K: TCompKind): UnicodeString;
begin
  case K of
    ckButton, ckCheckBox, ckGroupBox: Result := 'BUTTON';
    ckLabel, ckPanel: Result := 'STATIC';
    ckEdit, ckMemo: Result := 'EDIT';
    ckListBox: Result := 'LISTBOX';
    ckComboBox: Result := 'COMBOBOX';
    ckRadioButton: Result := 'BUTTON';
    ckProgressBar: Result := 'msctls_progress32';
    ckTrackBar: Result := 'msctls_trackbar32';
    ckTreeView: Result := 'SysTreeView32';
    ckListView: Result := 'SysListView32';
    ckTabControl: Result := 'SysTabControl32';
    ckDateTime: Result := 'SysDateTimePick32';
    ckNumeric: Result := 'msctls_updown32';
    ckRichText: Result := 'RichEdit20W';
  else
    Result := 'STATIC';
  end;
end;

function PasStyle(const C: TComp): UnicodeString;
begin
  Result := 'WS_CHILD or WS_VISIBLE';
  case C.Kind of
    ckButton: Result := Result + ' or WS_TABSTOP or BS_PUSHBUTTON';
    ckCheckBox: Result := Result + ' or WS_TABSTOP or BS_AUTOCHECKBOX';
    ckLabel:
      begin
        Result := Result + ' or SS_LEFT';
        if (C.Handler <> '') or (C.Events <> '') then Result := Result + ' or SS_NOTIFY';
      end;
    ckEdit: Result := Result + ' or WS_TABSTOP or ES_AUTOHSCROLL';
    ckMemo: Result := Result + ' or WS_TABSTOP or ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN or WS_VSCROLL';
    ckListBox: Result := Result + ' or WS_TABSTOP or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT or WS_VSCROLL';
    ckComboBox: Result := Result + ' or WS_TABSTOP or CBS_DROPDOWN or CBS_AUTOHSCROLL or WS_VSCROLL';
    ckGroupBox: Result := Result + ' or WS_CLIPSIBLINGS or BS_GROUPBOX';
    ckPanel: Result := Result + ' or WS_CLIPSIBLINGS or SS_ETCHEDFRAME';
    ckRadioButton: Result := Result + ' or WS_TABSTOP or BS_AUTORADIOBUTTON';
    ckProgressBar: ;
    ckTrackBar: Result := Result + ' or WS_TABSTOP or 1';           { TBS_AUTOTICKS }
    ckTreeView: Result := Result + ' or WS_TABSTOP or 39';          { TVS_HASBUTTONS|HASLINES|LINESATROOT|SHOWSELALWAYS }
    ckListView: Result := Result + ' or WS_TABSTOP or 1 or 8';      { LVS_REPORT|LVS_SHOWSELALWAYS }
    ckTabControl: Result := Result + ' or WS_TABSTOP';
    ckDateTime: Result := Result + ' or WS_TABSTOP';
    ckNumeric: Result := Result + ' or 2 or 4 or 16 or 32';        { UDS_SETBUDDYINT|ALIGNRIGHT|AUTOBUDDY|ARROWKEYS }
    ckRichText: Result := Result + ' or WS_TABSTOP or 4 or 64 or 4096 or WS_VSCROLL';  { ES_MULTILINE|AUTOVSCROLL|WANTRETURN }
  end;
end;

function PasNotify(K: TCompKind): UnicodeString;
begin
  case K of
    ckButton, ckCheckBox: Result := 'BN_CLICKED';
    ckLabel: Result := 'STN_CLICKED';
    ckEdit, ckMemo, ckRichText: Result := 'EN_CHANGE';
    ckListBox: Result := 'LBN_SELCHANGE';
    ckComboBox: Result := 'CBN_SELCHANGE';
    ckTrackBar: Result := '1000';          { WM_HSCROLL 을 1000 으로 전달 }
    ckTreeView: Result := '-451';          { TVN_SELCHANGEDW }
    ckListView: Result := '-101';          { LVN_ITEMCHANGED }
    ckTabControl: Result := '-551';        { TCN_SELCHANGE }
    ckNumeric: Result := '-722';           { UDN_DELTAPOS }
  else
    Result := 'BN_CLICKED';
  end;
end;

{ ---------------------------------------------------------------- Win32 공통 도우미 (새 컨트롤) }

type
  TInitMsg = record
    Msg: Integer;
    W, L: Int64;
  end;
  TInitMsgs = array of TInitMsg;
  TStrArr = array of UnicodeString;

function ClassOf(const C: TComp): UnicodeString;
begin
  case C.Kind of
    ckButton, ckCheckBox, ckGroupBox, ckRadioButton: Result := 'BUTTON';
    ckLabel, ckPanel: Result := 'STATIC';
    ckEdit, ckMemo: Result := 'EDIT';
    ckListBox: Result := 'LISTBOX';
    ckComboBox: Result := 'COMBOBOX';
    ckProgressBar: Result := 'msctls_progress32';
    ckTrackBar: Result := 'msctls_trackbar32';
    ckTreeView: Result := 'SysTreeView32';
    ckListView: Result := 'SysListView32';
    ckTabControl: Result := 'SysTabControl32';
    ckDateTime: Result := 'SysDateTimePick32';
    ckNumeric: Result := 'msctls_updown32';
    ckRichText: Result := 'RichEdit20W';
    ckCustom:
      if C.WinClass <> '' then Result := C.WinClass else Result := 'STATIC';
  else
    Result := 'STATIC';
  end;
end;

function CustomStyleDec(const C: TComp): Cardinal;
begin
  Result := Cardinal(StrToInt64Def('$' + Trim(C.StyleHex), $50000000));
end;

function PrevNonFrame(M: TFormModel; I: Integer): Integer;
var
  k: Integer;
begin
  for k := I - 1 downto 0 do
    if not KindIsFrame(M.Comps[k].Kind) then Exit(k);
  Result := -1;
end;

{ 라디오 버튼 그룹: 연속된 라디오 묶음의 첫 번째와, 묶음 바로 뒤의 첫 컨트롤에 WS_GROUP }
function GroupFlag(M: TFormModel; I: Integer): Boolean;
var
  p: Integer;
begin
  Result := False;
  if KindIsFrame(M.Comps[I].Kind) then Exit;
  p := PrevNonFrame(M, I);
  if M.Comps[I].Kind = ckRadioButton then
    Result := (p < 0) or (M.Comps[p].Kind <> ckRadioButton)
  else
    Result := (p >= 0) and (M.Comps[p].Kind = ckRadioButton);
end;

function SplitCommas(const S: UnicodeString): TStrArr;
var
  i, st: Integer;
  t: UnicodeString;
begin
  SetLength(Result, 0);
  t := Trim(OneLine(S));
  if t = '' then Exit;
  st := 1;
  for i := 1 to Length(t) + 1 do
    if (i > Length(t)) or (t[i] = ',') then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Trim(Copy(t, st, i - st));
      st := i + 1;
    end;
end;

{ 라디오 그룹 번호(1부터)와 그룹 안 순번(0부터) }
function RadioGroupNo(M: TFormModel; I: Integer): Integer;
var
  k: Integer;
begin
  Result := 0;
  for k := 0 to I do
    if (M.Comps[k].Kind = ckRadioButton) and GroupFlag(M, k) then Inc(Result);
end;

function RadioIndexInGroup(M: TFormModel; I: Integer): Integer;
var
  k: Integer;
begin
  Result := 0;
  for k := I - 1 downto 0 do
  begin
    if KindIsFrame(M.Comps[k].Kind) then Continue;
    if M.Comps[k].Kind <> ckRadioButton then Break;
    Inc(Result);
    if GroupFlag(M, k) then Break;
  end;
end;

function ClampMax(const C: TComp; Hi: Integer): Integer;
begin
  Result := C.MaxV;
  if Result < 1 then Result := 1;
  if Result > Hi then Result := Hi;
end;

function ClampVal(const C: TComp; Mx: Integer): Integer;
begin
  Result := C.Value;
  if Result < 0 then Result := 0;
  if Result > Mx then Result := Mx;
end;

{ Win32 컨트롤의 창 텍스트: 열/탭 목록은 텍스트가 아니고, NumericUpDown 버디는 초기값 }
function Win32Caption(const C: TComp): UnicodeString;
begin
  case C.Kind of
    ckListView, ckTabControl: Result := '';
    ckNumeric: Result := IntToStr(ClampVal(C, ClampMax(C, MaxInt)));
  else
    Result := C.Caption;
  end;
end;

{ NumericUpDown 버디 Edit 스타일 (업다운 자체 스타일은 StyleOf) }
function BuddyStyleOf(M: TFormModel; I: Integer): UnicodeString;
begin
  Result := 'WS_CHILD or WS_VISIBLE or WS_TABSTOP or ES_AUTOHSCROLL or 8192';   { ES_NUMBER }
  if not M.Comps[I].TabStop then
    Result := StringReplace(Result, ' or WS_TABSTOP', '', [rfReplaceAll]);
  if GroupFlag(M, I) then Result := Result + ' or WS_GROUP';
end;

function StyleOf(M: TFormModel; I: Integer): UnicodeString;
var
  c: TComp;
begin
  c := M.Comps[I];
  case c.Kind of
    ckRadioButton: Result := 'WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_AUTORADIOBUTTON';
    ckProgressBar: Result := 'WS_CHILD or WS_VISIBLE';
    ckTrackBar: Result := 'WS_CHILD or WS_VISIBLE or WS_TABSTOP or 1';           { TBS_AUTOTICKS }
    ckTreeView: Result := 'WS_CHILD or WS_VISIBLE or WS_TABSTOP or 39';          { TVS_HASBUTTONS|HASLINES|LINESATROOT|SHOWSELALWAYS }
    ckDateTime: Result := 'WS_CHILD or WS_VISIBLE or WS_TABSTOP';
    ckListView: Result := 'WS_CHILD or WS_VISIBLE or WS_TABSTOP or 1 or 8';   { LVS_REPORT|LVS_SHOWSELALWAYS }
    ckTabControl: Result := 'WS_CHILD or WS_VISIBLE or WS_TABSTOP';
    ckNumeric: Result := 'WS_CHILD or WS_VISIBLE or 2 or 4 or 16 or 32';     { UDS_SETBUDDYINT|ALIGNRIGHT|AUTOBUDDY|ARROWKEYS }
    ckRichText: Result := 'WS_CHILD or WS_VISIBLE or WS_TABSTOP or 4 or 64 or 4096 or WS_VSCROLL';  { ES_MULTILINE|AUTOVSCROLL|WANTRETURN }
    ckCustom: Result := 'WS_CHILD or WS_VISIBLE or ' + UIntToStr(CustomStyleDec(c));
  else
    Result := PasStyle(c);
  end;
  { TextAlign / ReadOnly / TabStop }
  if c.TextAlign = 1 then
  begin
    if c.Kind = ckLabel then Result := StringReplace(Result, 'SS_LEFT', '1', [])
    else if c.Kind in [ckEdit, ckMemo, ckRichText] then Result := Result + ' or 2'        { ES_CENTER }
    else if c.Kind in [ckButton, ckCheckBox, ckRadioButton] then Result := Result + ' or 768'; { BS_CENTER }
  end
  else if c.TextAlign = 2 then
  begin
    if c.Kind = ckLabel then Result := StringReplace(Result, 'SS_LEFT', '2', [])
    else if c.Kind in [ckEdit, ckMemo, ckRichText] then Result := Result + ' or 1'        { ES_RIGHT }
    else if c.Kind in [ckButton, ckCheckBox, ckRadioButton] then Result := Result + ' or 512'; { BS_RIGHT }
  end;
  if c.ReadOnly then
  begin
    if c.Kind in [ckEdit, ckMemo, ckRichText] then Result := Result + ' or 2048'          { ES_READONLY }
    else if c.Kind = ckComboBox then
      Result := StringReplace(Result, 'CBS_DROPDOWN', '3', []);                           { CBS_DROPDOWNLIST }
  end;
  if not c.TabStop then
    Result := StringReplace(Result, ' or WS_TABSTOP', '', [rfReplaceAll]);
  if GroupFlag(M, I) then Result := Result + ' or WS_GROUP';
end;

function ExStyleOf(const C: TComp): UnicodeString;
begin
  if C.Kind in [ckEdit, ckMemo, ckListBox, ckTreeView, ckListView, ckRichText, ckNumeric] then Result := 'WS_EX_CLIENTEDGE' else Result := '0';
end;

function InitMsgs(const C: TComp): TInitMsgs;
  procedure Add(AMsg: Integer; AW, AL: Int64);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Msg := AMsg;
    Result[High(Result)].W := AW;
    Result[High(Result)].L := AL;
  end;
var
  mx, v: Integer;
begin
  SetLength(Result, 0);
  case C.Kind of
    ckCheckBox, ckRadioButton:
      if C.Checked then Add(241, 1, 0);                    { BM_SETCHECK, BST_CHECKED }
    ckProgressBar:
      begin
        mx := C.MaxV;
        if mx < 1 then mx := 1;
        v := C.Value;
        if v < 0 then v := 0;
        if v > mx then v := mx;
        Add(1030, 0, mx);                                  { PBM_SETRANGE32 }
        Add(1026, v, 0);                                   { PBM_SETPOS }
      end;
    ckListView:
      Add(4150, 32, 32);                                   { LVM_SETEXTENDEDLISTVIEWSTYLE, LVS_EX_FULLROWSELECT }
    ckRichText:
      Add(1093, 0, 1);                                     { EM_SETEVENTMASK, ENM_CHANGE (EN_CHANGE 수신) }
    ckTrackBar:
      begin
        mx := C.MaxV;
        if mx < 1 then mx := 1;
        if mx > 32767 then mx := 32767;
        v := C.Value;
        if v < 0 then v := 0;
        if v > mx then v := mx;
        Add(1030, 1, Int64(mx) shl 16);                    { TBM_SETRANGE (min=0, max) }
        Add(1029, 1, v);                                   { TBM_SETPOS }
      end;
  end;
  if (C.MaxLength > 0) and (C.Kind in [ckEdit, ckMemo, ckRichText]) then
    Add(197, C.MaxLength, 0);                              { EM_LIMITTEXT }
end;

function NeedCC(M: TFormModel): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to M.Count - 1 do
    if M.Comps[i].Kind in [ckProgressBar, ckTrackBar, ckTreeView, ckListView, ckTabControl, ckDateTime, ckNumeric] then Exit(True);
end;

function HasKind(M: TFormModel; K: TCompKind): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to M.Count - 1 do
    if M.Comps[i].Kind = K then Exit(True);
end;

{ RichEdit20W 클래스는 riched20.dll 을 먼저 로드해야 한다 }
function NeedFont(M: TFormModel): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to M.Count - 1 do
    if HasFontProp(M.Comps[i]) then Exit(True);
end;

function NeedRich(M: TFormModel): Boolean;
begin
  Result := HasKind(M, ckRichText);
end;

{ ListView 열 / TabControl 탭 삽입 도우미가 필요한지 }
function NeedListTab(M: TFormModel): Boolean;
begin
  Result := HasKind(M, ckListView) or HasKind(M, ckTabControl);
end;

function NeedAtl(M: TFormModel): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to M.Count - 1 do
    if (M.Comps[i].Kind = ckCustom) and (Pos('atlaxwin', LowerCase(M.Comps[i].WinClass)) = 1) then
      Exit(True);
end;

function LibList(M: TFormModel): TStrArr;
var
  i, j: Integer;
  dup: Boolean;
begin
  SetLength(Result, 0);
  for i := 0 to M.Count - 1 do
    if (M.Comps[i].Kind = ckCustom) and (Trim(M.Comps[i].LibPath) <> '') then
    begin
      dup := False;
      for j := 0 to High(Result) do
        if LowerCase(Result[j]) = LowerCase(Trim(M.Comps[i].LibPath)) then dup := True;
      if not dup then
      begin
        SetLength(Result, Length(Result) + 1);
        Result[High(Result)] := Trim(M.Comps[i].LibPath);
      end;
    end;
end;

function PasHead(M: TFormModel): UnicodeString;
var
  s, hh: UnicodeString;
  i, id, h, k, j, mx, code: Integer;
  evs: TWideArray;
  c: TComp;
  ex: UnicodeString;
  libs, cols: TStrArr;
  im: TInitMsgs;
begin
  s := '';
  L(s, '{ ' + TOK_HB + ' - 자동 생성 영역입니다. 디자이너가 다시 만들므로 직접 수정하지 마세요. }');
  L(s, 'const');
  for i := 0 to M.Count - 1 do
    L(s, '  ID_' + M.Comps[i].Name + ' = ' + IntToStr(101 + i) + ';');
  if M.Count = 0 then L(s, '  ID_NONE = 0;');
  L(s);
  L(s, 'var');
  L(s, '  hForm: HWND;');
  for i := 0 to M.Count - 1 do
  begin
    L(s, '  h' + M.Comps[i].Name + ': HWND;');
    if M.Comps[i].Kind = ckNumeric then
      L(s, '  h' + M.Comps[i].Name + 'UpDown: HWND;   { NumericUpDown 업다운 (h' + M.Comps[i].Name + ' 은 버디 Edit) }');
  end;
  L(s);
  cols := AllHandlers(M);
  for i := 0 to High(cols) do
    L(s, 'procedure ' + cols[i] + '(Sender: HWND); forward;');
  L(s);
  L(s, 'function GetCtlText(h: HWND): UnicodeString;');
  L(s, 'var');
  L(s, '  n: Integer;');
  L(s, 'begin');
  L(s, '  n := GetWindowTextLengthW(h);');
  L(s, '  SetLength(Result, n);');
  L(s, '  if n > 0 then GetWindowTextW(h, PWideChar(Result), n + 1);');
  L(s, 'end;');
  L(s);
  L(s, 'procedure SetCtlText(h: HWND; const T: UnicodeString);');
  L(s, 'begin');
  L(s, '  SetWindowTextW(h, PWideChar(T));');
  L(s, 'end;');
  L(s);
  L(s, 'type');
  L(s, '  TMIDE_NmHdr = record');
  L(s, '    hwndFrom: HWND;');
  L(s, '    idFrom: PtrUInt;');
  L(s, '    code: UINT;');
  L(s, '  end;');
  L(s, '  PMIDE_NmHdr = ^TMIDE_NmHdr;');
  L(s);
  if NeedCC(M) then
  begin
    L(s, 'procedure InitCommonControls; stdcall; external ''comctl32.dll'' name ''InitCommonControls'';');
    L(s);
  end;
  if NeedAtl(M) then
  begin
    L(s, 'procedure MIDE_InitAtl;');
    L(s, 'type');
    L(s, '  TAtlInit = function: LongBool; stdcall;');
    L(s, 'var');
    L(s, '  hm: HMODULE;');
    L(s, '  p: TAtlInit;');
    L(s, 'begin');
    L(s, '  hm := LoadLibraryW(''atl.dll'');');
    L(s, '  if hm <> 0 then');
    L(s, '  begin');
    L(s, '    p := TAtlInit(GetProcAddress(hm, ''AtlAxWinInit''));');
    L(s, '    if Assigned(p) then p();');
    L(s, '  end;');
    L(s, 'end;');
    L(s);
  end;
  if NeedListTab(M) then
  begin
    L(s, '{$PACKRECORDS C}');
    L(s, 'type');
    L(s, '  TMIDE_LvColumn = record   { LVCOLUMNW }');
    L(s, '    mask: UINT;');
    L(s, '    fmt, cx: Integer;');
    L(s, '    pszText: PWideChar;');
    L(s, '    cchTextMax, iSubItem, iImage, iOrder, cxMin, cxDefault, cxIdeal: Integer;');
    L(s, '  end;');
    L(s, '  TMIDE_TcItem = record     { TCITEMW }');
    L(s, '    mask, dwState, dwStateMask: UINT;');
    L(s, '    pszText: PWideChar;');
    L(s, '    cchTextMax, iImage: Integer;');
    L(s, '    lParam: LPARAM;');
    L(s, '  end;');
    L(s, '{$PACKRECORDS DEFAULT}');
    L(s);
    L(s, 'procedure MIDE_AddLvColumn(h: HWND; Idx: Integer; const Txt: UnicodeString);');
    L(s, 'var');
    L(s, '  col: TMIDE_LvColumn;');
    L(s, 'begin');
    L(s, '  FillChar(col, SizeOf(col), 0);');
    L(s, '  col.mask := 1 or 2 or 4;   { LVCF_FMT|LVCF_WIDTH|LVCF_TEXT }');
    L(s, '  col.fmt := 0;              { LVCFMT_LEFT }');
    L(s, '  col.cx := 100;');
    L(s, '  col.pszText := PWideChar(Txt);');
    L(s, '  SendMessageW(h, 4193, WPARAM(Idx), LPARAM(@col));   { LVM_INSERTCOLUMNW }');
    L(s, 'end;');
    L(s);
    L(s, 'procedure MIDE_AddTab(h: HWND; Idx: Integer; const Txt: UnicodeString);');
    L(s, 'var');
    L(s, '  it: TMIDE_TcItem;');
    L(s, 'begin');
    L(s, '  FillChar(it, SizeOf(it), 0);');
    L(s, '  it.mask := 1;              { TCIF_TEXT }');
    L(s, '  it.pszText := PWideChar(Txt);');
    L(s, '  SendMessageW(h, 4926, WPARAM(Idx), LPARAM(@it));   { TCM_INSERTITEMW }');
    L(s, 'end;');
    L(s);
  end;
  if NeedFont(M) then
  begin
    L(s, 'function MIDE_MakeFont(Pt: Integer; Bold: Boolean; const Face: UnicodeString): HFONT;');
    L(s, 'var');
    L(s, '  w: Integer;');
    L(s, 'begin');
    L(s, '  if Bold then w := FW_BOLD else w := FW_NORMAL;');
    L(s, '  Result := CreateFontW(-MulDiv(Pt, 96, 72), 0, 0, 0, w, 0, 0, 0,');
    L(s, '    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY,');
    L(s, '    DEFAULT_PITCH or FF_DONTCARE, PWideChar(Face));');
    L(s, 'end;');
    L(s);
  end;
  L(s, 'procedure CreateControls(hParent: HWND);');
  L(s, 'var');
  L(s, '  fnt: HGDIOBJ;');
  L(s, 'begin');
  L(s, '  fnt := GetStockObject(DEFAULT_GUI_FONT);');
  libs := LibList(M);
  for i := 0 to High(libs) do
    L(s, '  LoadLibraryW(' + PasStr(libs[i]) + ');');
  if NeedRich(M) then L(s, '  LoadLibraryW(''riched20.dll'');   { RichEdit20W 클래스 등록 }');
  if NeedAtl(M) then L(s, '  MIDE_InitAtl;');
  for i := 0 to M.Count - 1 do
  begin
    c := M.Comps[i];
    id := 101 + i;
    h := c.Height;
    if c.Kind = ckComboBox then h := h + 120;       { 드롭다운 목록 높이 포함 }
    ex := ExStyleOf(c);
    if c.Kind = ckNumeric then
    begin
      { 버디 Edit 를 먼저 만들고, UDS_AUTOBUDDY 업다운이 바로 뒤에서 붙는다 }
      mx := ClampMax(c, MaxInt);
      L(s, '  h' + c.Name + ' := CreateWindowExW(' + ex + ', ''EDIT'', ' + PasStr(Win32Caption(c)) + ', ' +
        BuddyStyleOf(M, i) + ',');
      L(s, '    ' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' + IntToStr(c.Width) + ', ' +
        IntToStr(h) + ', hParent, HMENU(0), HInstance, nil);');
      L(s, '  SendMessageW(h' + c.Name + ', WM_SETFONT, WPARAM(fnt), 1);');
      L(s, '  h' + c.Name + 'UpDown := CreateWindowExW(0, ' + PasStr(ClassOf(c)) + ', '''', ' + StyleOf(M, i) + ',');
      L(s, '    ' + IntToStr(c.Left + c.Width - 16) + ', ' + IntToStr(c.Top) + ', 16, ' +
        IntToStr(h) + ', hParent, HMENU(PtrUInt(ID_' + c.Name + ')), HInstance, nil);');
      L(s, '  SendMessageW(h' + c.Name + 'UpDown, WM_SETFONT, WPARAM(fnt), 1);');
      L(s, '  SendMessageW(h' + c.Name + 'UpDown, 1135, 0, ' + IntToStr(mx) + ');   { UDM_SETRANGE32 }');
      L(s, '  SendMessageW(h' + c.Name + 'UpDown, 1137, 0, ' + IntToStr(ClampVal(c, mx)) + ');   { UDM_SETPOS32 }');
    end
    else
    begin
      L(s, '  h' + c.Name + ' := CreateWindowExW(' + ex + ', ' + PasStr(ClassOf(c)) + ', ' +
        PasStr(Win32Caption(c)) + ', ' + StyleOf(M, i) + ',');
      L(s, '    ' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' + IntToStr(c.Width) + ', ' +
        IntToStr(h) + ', hParent, HMENU(PtrUInt(ID_' + c.Name + ')), HInstance, nil);');
      L(s, '  SendMessageW(h' + c.Name + ', WM_SETFONT, WPARAM(fnt), 1);');
      im := InitMsgs(c);
      for k := 0 to High(im) do
        L(s, '  SendMessageW(h' + c.Name + ', ' + IntToStr(im[k].Msg) + ', ' + IntToStr(im[k].W) + ', ' +
          IntToStr(im[k].L) + ');');
      if c.Kind in [ckListView, ckTabControl] then
      begin
        cols := SplitCommas(c.Caption);
        for j := 0 to High(cols) do
          if c.Kind = ckListView then
            L(s, '  MIDE_AddLvColumn(h' + c.Name + ', ' + IntToStr(j) + ', ' + PasStr(cols[j]) + ');')
          else
            L(s, '  MIDE_AddTab(h' + c.Name + ', ' + IntToStr(j) + ', ' + PasStr(cols[j]) + ');');
      end;
      if c.Kind in [ckListBox, ckComboBox] then
      begin
        cols := SplitItems(c.Items);
        for j := 0 to High(cols) do
          if c.Kind = ckListBox then
            L(s, '  SendMessageW(h' + c.Name + ', 384, 0, LPARAM(PWideChar(' + PasStr(cols[j]) + ')));   { LB_ADDSTRING }')
          else
            L(s, '  SendMessageW(h' + c.Name + ', 323, 0, LPARAM(PWideChar(' + PasStr(cols[j]) + ')));   { CB_ADDSTRING }');
      end;
    end;
    if id < 0 then L(s);
    if HasFontProp(c) then
      L(s, '  SendMessageW(h' + c.Name + ', WM_SETFONT, WPARAM(MIDE_MakeFont(' + IntToStr(FontPt(c)) + ', ' +
        BoolToStr(c.FontBold, True) + ', ' + PasStr(FontFace(c)) + ')), 1);');
    if not c.Enabled then
    begin
      L(s, '  EnableWindow(h' + c.Name + ', False);');
      if c.Kind = ckNumeric then L(s, '  EnableWindow(h' + c.Name + 'UpDown, False);');
    end;
    if not c.Visible then
    begin
      L(s, '  ShowWindow(h' + c.Name + ', SW_HIDE);');
      if c.Kind = ckNumeric then L(s, '  ShowWindow(h' + c.Name + 'UpDown, SW_HIDE);');
    end;
  end;
  L(s, 'end;');
  L(s);
  L(s, 'procedure DispatchCommand(Id, Notify: Integer);');
  L(s, 'begin');
  L(s, '  case Id of');
  for i := 0 to M.Count - 1 do
  begin
    evs := EventsForKind(M.Comps[i].Kind);
    hh := '';
    for j := 0 to High(evs) do
      if (CompEventHandler(M.Comps[i], evs[j]) <> '') and Win32Notify(M.Comps[i].Kind, evs[j], code) then
        hh := hh + '      if Notify = ' + IntToStr(code) + ' then ' +
          CompEventHandler(M.Comps[i], evs[j]) + '(h' + M.Comps[i].Name + ');' + #10;
    if hh <> '' then
    begin
      L(s, '    ID_' + M.Comps[i].Name + ':');
      L(s, '      begin');
      s := s + hh;
      L(s, '      end;');
    end;
  end;
  L(s, '  else');
  L(s, '    ;');
  L(s, '  end;');
  L(s, 'end;');
  L(s);
  L(s, 'function FormWndProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;');
  L(s, 'begin');
  L(s, '  Result := 0;');
  L(s, '  case Msg of');
  L(s, '    WM_CREATE:');
  L(s, '      begin');
  L(s, '        hForm := Wnd;');
  L(s, '        CreateControls(Wnd);');
  if EventHandlerOf(M.FormEvents, 'Load') <> '' then
    L(s, '        ' + EventHandlerOf(M.FormEvents, 'Load') + '(Wnd);');
  L(s, '        Exit;');
  L(s, '      end;');
  L(s, '    WM_COMMAND:');
  L(s, '      begin');
  L(s, '        DispatchCommand(LoWord(WP), HiWord(WP));');
  L(s, '        Exit;');
  L(s, '      end;');
  L(s, '    WM_NOTIFY:');
  L(s, '      begin');
  L(s, '        DispatchCommand(Integer(PMIDE_NmHdr(LP)^.idFrom), Integer(PMIDE_NmHdr(LP)^.code));');
  L(s, '        Exit;');
  L(s, '      end;');
  L(s, '    WM_HSCROLL:');
  L(s, '      begin');
  L(s, '        DispatchCommand(GetDlgCtrlID(HWND(LP)), 1000);');
  L(s, '        Exit;');
  L(s, '      end;');
  if EventHandlerOf(M.FormEvents, 'Closing') <> '' then
  begin
    L(s, '    WM_CLOSE:');
    L(s, '      ' + EventHandlerOf(M.FormEvents, 'Closing') + '(Wnd);');
  end;
  L(s, '    WM_DESTROY:');
  L(s, '      begin');
  L(s, '        PostQuitMessage(0);');
  L(s, '        Exit;');
  L(s, '      end;');
  L(s, '  end;');
  L(s, '  Result := DefWindowProcW(Wnd, Msg, WP, LP);');
  L(s, 'end;');
  L(s);
  L(s, 'procedure RunForm;');
  L(s, 'var');
  L(s, '  wc: WNDCLASSW;');
  L(s, '  m: TMsg;');
  L(s, '  r: TRect;');
  L(s, 'begin');
  if NeedCC(M) then L(s, '  InitCommonControls;');
  L(s, '  FillChar(wc, SizeOf(wc), 0);');
  L(s, '  wc.lpfnWndProc := @FormWndProc;');
  L(s, '  wc.hInstance := HInstance;');
  L(s, '  wc.hIcon := LoadIcon(HInstance, MAKEINTRESOURCE(1));');
  L(s, '  wc.hCursor := LoadCursor(0, IDC_ARROW);');
  L(s, '  wc.hbrBackground := HBRUSH(COLOR_BTNFACE + 1);');
  L(s, '  wc.lpszClassName := ''' + M.Name + 'Class'';');
  L(s, '  RegisterClassW(wc);');
  L(s, '  r.Left := 0;');
  L(s, '  r.Top := 0;');
  L(s, '  r.Right := ' + IntToStr(M.Width) + ';');
  L(s, '  r.Bottom := ' + IntToStr(M.Height) + ';');
  L(s, '  AdjustWindowRect(r, WS_OVERLAPPEDWINDOW, False);');
  L(s, '  hForm := CreateWindowExW(0, ''' + M.Name + 'Class'', ' + PasStr(M.Caption) + ', WS_OVERLAPPEDWINDOW,');
  L(s, '    Integer(CW_USEDEFAULT), Integer(CW_USEDEFAULT), r.Right - r.Left, r.Bottom - r.Top,');
  L(s, '    0, 0, HInstance, nil);');
  L(s, '  ShowWindow(hForm, SW_SHOWNORMAL);');
  L(s, '  UpdateWindow(hForm);');
  L(s, '  while GetMessageW(m, 0, 0, 0) do');
  L(s, '  begin');
  L(s, '    TranslateMessage(m);');
  L(s, '    DispatchMessageW(m);');
  L(s, '  end;');
  L(s, 'end;');
  L(s, '{ ' + TOK_HE + ' }');
  Result := s;
end;

function PasStub(const Handler: UnicodeString): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, 'procedure ' + Handler + '(Sender: HWND);');
  L(s, 'begin');
  L(s, '  ');
  L(s, 'end;');
  Result := s;
end;

function PasNew(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
  i: Integer;
begin
  s := '';
  L(s, 'program ' + M.Name + ';');
  L(s, '{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}');
  L(s, '{$APPTYPE GUI}');
  L(s, '{$R appstyles.res}');
  L(s);
  L(s, 'uses');
  L(s, '  Windows;            // 필요한 유닛을 여기에 추가하세요 (예: SysUtils)');
  L(s);
  s := s + PasHead(M);
  L(s);
  L(s, '{ ===== 이벤트 핸들러 / 사용자 코드 ===== }');
  L(s);
  for i := 0 to High(AllHandlers(M)) do
  begin
    s := s + PasStub(AllHandlers(M)[i]);
    L(s);
  end;
  L(s, '{ ' + TOK_TB + ' }');
  L(s, 'begin');
  L(s, '  RunForm;');
  L(s, 'end.');
  L(s, '{ MIDE:TAIL:END }');
  Result := s;
end;

{ ---------------------------------------------------------------- Python (tkinter) }

function PyHead(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
  i, j, mx: Integer;
  c: TComp;
  cmd, ln, g, hh, seq: UnicodeString;
  evs: TWideArray;
  cols: TStrArr;
  p: Integer;
begin
  s := '';
  L(s, '# ' + TOK_HB + ' - 자동 생성 영역입니다. 디자이너가 다시 만들므로 직접 수정하지 마세요.');
  L(s, 'root = tk.Tk()');
  L(s, 'root.title(' + PyStr(M.Caption) + ')');
  L(s, 'root.geometry(''' + IntToStr(M.Width) + 'x' + IntToStr(M.Height) + ''')');
  L(s, 'try:');
  L(s, '    import os');
  L(s, '    _d = os.path.dirname(os.path.abspath(__file__))');
  L(s, '    _i = os.path.join(_d, ''app.ico'')');
  L(s, '    if not os.path.exists(_i): _i = os.path.join(_d, ''python.ico'')');
  L(s, '    root.iconbitmap(_i)');
  L(s, 'except Exception:');
  L(s, '    pass');
  L(s);
  for i := 0 to M.Count - 1 do
  begin
    c := M.Comps[i];
    cmd := '';
    if c.Handler <> '' then cmd := 'lambda: ' + c.Handler + '()';
    case c.Kind of
      ckButton:
        begin
          if cmd <> '' then
            L(s, c.Name + ' = tk.Button(root, text=' + PyStr(c.Caption) + ', command=' + cmd + ')')
          else
            L(s, c.Name + ' = tk.Button(root, text=' + PyStr(c.Caption) + ')');
        end;
      ckLabel:
        begin
          L(s, c.Name + ' = tk.Label(root, text=' + PyStr(c.Caption) + ', anchor=''w'')');
          if cmd <> '' then
            L(s, c.Name + '.bind(''<Button-1>'', lambda e: ' + c.Handler + '())');
        end;
      ckEdit:
        begin
          L(s, c.Name + ' = tk.Entry(root)');
          L(s, c.Name + '.insert(0, ' + PyStr(c.Caption) + ')');
          if cmd <> '' then
            L(s, c.Name + '.bind(''<KeyRelease>'', lambda e: ' + c.Handler + '())');
        end;
      ckMemo:
        begin
          L(s, c.Name + ' = tk.Text(root)');
          if c.Caption <> '' then
            L(s, c.Name + '.insert(''1.0'', ' + PyStr(c.Caption) + ')');
          if cmd <> '' then
            L(s, c.Name + '.bind(''<KeyRelease>'', lambda e: ' + c.Handler + '())');
        end;
      ckCheckBox:
        begin
          if c.Checked then
            L(s, c.Name + '_var = tk.BooleanVar(value=True)')
          else
            L(s, c.Name + '_var = tk.BooleanVar(value=False)');
          L(s, c.Name + ' = tk.Checkbutton(root, text=' + PyStr(c.Caption) + ', variable=' +
            c.Name + '_var, anchor=''w'')');
          { CheckedChanged: 클릭(command)이 아니라 변수 변경을 감지해 코드로 바꿔도 불린다 }
          if c.Handler <> '' then
            L(s, c.Name + '_var.trace_add(''write'', lambda *a: ' + c.Handler + '())');
        end;
      ckListBox:
        begin
          L(s, c.Name + ' = tk.Listbox(root, exportselection=False)');
          if cmd <> '' then
            L(s, c.Name + '.bind(''<<ListboxSelect>>'', lambda e: ' + c.Handler + '())');
        end;
      ckComboBox:
        begin
          L(s, c.Name + ' = ttk.Combobox(root)');
          L(s, c.Name + '.set(' + PyStr(c.Caption) + ')');
          if cmd <> '' then
            L(s, c.Name + '.bind(''<<ComboboxSelected>>'', lambda e: ' + c.Handler + '())');
        end;
      ckRadioButton:
        begin
          g := 'radio_group' + IntToStr(RadioGroupNo(M, i));
          if GroupFlag(M, i) then L(s, g + ' = tk.IntVar(value=-1)');
          ln := c.Name + ' = tk.Radiobutton(root, text=' + PyStr(c.Caption) + ', variable=' + g + ', value=' +
            IntToStr(RadioIndexInGroup(M, i)) + ', anchor=''w''';
          L(s, ln + ')');
          if c.Checked then L(s, g + '.set(' + IntToStr(RadioIndexInGroup(M, i)) + ')');
          { CheckedChanged: 그룹 변수 변경 감지 (초기값 설정 뒤에 연결해 시작 시 불리지 않게) }
          if c.Handler <> '' then
            L(s, g + '.trace_add(''write'', lambda *a: ' + c.Handler + '())');
        end;
      ckProgressBar:
        begin
          mx := ClampMax(c, MaxInt);
          L(s, c.Name + ' = ttk.Progressbar(root, maximum=' + IntToStr(mx) + ', value=' + IntToStr(ClampVal(c, mx)) + ')');
        end;
      ckTrackBar:
        begin
          mx := ClampMax(c, MaxInt);
          L(s, c.Name + ' = tk.Scale(root, from_=0, to=' + IntToStr(mx) + ', orient=''horizontal'')');
          L(s, c.Name + '.set(' + IntToStr(ClampVal(c, mx)) + ')');
          if cmd <> '' then L(s, c.Name + '.config(command=lambda v: ' + c.Handler + '())');
        end;
      ckTreeView:
        begin
          L(s, c.Name + ' = ttk.Treeview(root, show=''tree'')');
          if cmd <> '' then L(s, c.Name + '.bind(''<<TreeviewSelect>>'', lambda e: ' + c.Handler + '())');
        end;
      ckListView:
        begin
          cols := SplitCommas(c.Caption);
          ln := '';
          for j := 0 to High(cols) do
            ln := ln + '''c' + IntToStr(j + 1) + ''', ';
          L(s, c.Name + ' = ttk.Treeview(root, columns=(' + ln + '), show=''headings'')');
          for j := 0 to High(cols) do
          begin
            L(s, c.Name + '.heading(''c' + IntToStr(j + 1) + ''', text=' + PyStr(cols[j]) + ')');
            L(s, c.Name + '.column(''c' + IntToStr(j + 1) + ''', width=100)');
          end;
          if cmd <> '' then L(s, c.Name + '.bind(''<<TreeviewSelect>>'', lambda e: ' + c.Handler + '())');
        end;
      ckTabControl:
        begin
          cols := SplitCommas(c.Caption);
          L(s, c.Name + ' = ttk.Notebook(root)');
          for j := 0 to High(cols) do
          begin
            L(s, c.Name + '_tab' + IntToStr(j + 1) + ' = tk.Frame(' + c.Name + ')');
            L(s, c.Name + '.add(' + c.Name + '_tab' + IntToStr(j + 1) + ', text=' + PyStr(cols[j]) + ')');
          end;
          if cmd <> '' then L(s, c.Name + '.bind(''<<NotebookTabChanged>>'', lambda e: ' + c.Handler + '())');
        end;
      ckNumeric:
        begin
          mx := ClampMax(c, MaxInt);
          L(s, c.Name + ' = tk.Spinbox(root, from_=0, to=' + IntToStr(mx) + ')');
          L(s, c.Name + '.delete(0, ''end'')');
          L(s, c.Name + '.insert(0, ' + PyStr(IntToStr(ClampVal(c, mx))) + ')');
          if cmd <> '' then L(s, c.Name + '.config(command=lambda: ' + c.Handler + '())');
        end;
      ckRichText:
        begin
          L(s, c.Name + ' = tk.Text(root, wrap=''word'')');
          if c.Caption <> '' then L(s, c.Name + '.insert(''1.0'', ' + PyStr(c.Caption) + ')');
          if cmd <> '' then L(s, c.Name + '.bind(''<KeyRelease>'', lambda e: ' + c.Handler + '())');
        end;
      ckCustom:
        begin
          p := LastDelimiter('.', c.WinClass);
          if p > 1 then
            L(s, c.Name + ' = __import__(' + PyStr(Copy(c.WinClass, 1, p - 1)) + ', fromlist=[' +
              PyStr(Copy(c.WinClass, p + 1, MaxInt)) + ']).' + Copy(c.WinClass, p + 1, MaxInt) + '(root)')
          else if c.WinClass <> '' then
            L(s, c.Name + ' = ' + c.WinClass + '(root)')
          else
            L(s, c.Name + ' = tk.Frame(root)');
        end;
      ckDataGridView, ckPictureBox, ckMaskedTextBox, ckCheckedListBox, ckLinkLabel, ckMonthCalendar:
        L(s, c.Name + ' = tk.Frame(root)');   { .NET 전용: KindSupported 에서 차단됨 }
      ckGroupBox:
        L(s, c.Name + ' = tk.LabelFrame(root, text=' + PyStr(c.Caption) + ')');
      ckPanel:
        L(s, c.Name + ' = tk.Frame(root, relief=''groove'', bd=2)');
    end;
    L(s, c.Name + '.place(x=' + IntToStr(c.Left) + ', y=' + IntToStr(c.Top) + ', width=' +
      IntToStr(c.Width) + ', height=' + IntToStr(c.Height) + ')');
    if c.Kind in [ckListBox, ckComboBox] then
    begin
      cols := SplitItems(c.Items);
      if c.Kind = ckListBox then
        for j := 0 to High(cols) do
          L(s, c.Name + '.insert(''end'', ' + PyStr(cols[j]) + ')')
      else if Length(cols) > 0 then
      begin
        ln := '';
        for j := 0 to High(cols) do
          ln := ln + PyStr(cols[j]) + ', ';
        L(s, c.Name + '.config(values=(' + ln + '))');
      end;
    end;
    if NormalizeColor(c.ForeColor) <> '' then
    begin
      L(s, 'try:');
      L(s, '    ' + c.Name + '.config(fg=' + PyStr(NormalizeColor(c.ForeColor)) + ')');
      L(s, 'except Exception:');
      L(s, '    pass');
    end;
    if NormalizeColor(c.BackColor) <> '' then
    begin
      L(s, 'try:');
      L(s, '    ' + c.Name + '.config(bg=' + PyStr(NormalizeColor(c.BackColor)) + ')');
      L(s, 'except Exception:');
      L(s, '    pass');
    end;
    if HasFontProp(c) then
    begin
      L(s, 'try:');
      if c.FontBold then
        L(s, '    ' + c.Name + '.config(font=(' + PyStr(FontFace(c)) + ', ' + IntToStr(FontPt(c)) + ', ''bold''))')
      else
        L(s, '    ' + c.Name + '.config(font=(' + PyStr(FontFace(c)) + ', ' + IntToStr(FontPt(c)) + '))');
      L(s, 'except Exception:');
      L(s, '    pass');
    end;
    if PropSupported(M.Backend, c.Kind, 'TextAlign') and (c.TextAlign <> 0) then
    begin
      L(s, 'try:');
      if c.Kind in [ckEdit, ckNumeric] then
      begin
        if c.TextAlign = 1 then L(s, '    ' + c.Name + '.config(justify=''center'')')
        else L(s, '    ' + c.Name + '.config(justify=''right'')');
      end
      else if c.TextAlign = 1 then L(s, '    ' + c.Name + '.config(anchor=''center'')')
      else L(s, '    ' + c.Name + '.config(anchor=''e'')');
      L(s, 'except Exception:');
      L(s, '    pass');
    end;
    if c.ReadOnly and (c.Kind in [ckEdit, ckMemo, ckRichText, ckComboBox, ckNumeric]) then
    begin
      L(s, 'try:');
      if c.Kind in [ckMemo, ckRichText] then
        L(s, '    ' + c.Name + '.config(state=''disabled'')')
      else
        L(s, '    ' + c.Name + '.config(state=''readonly'')');
      L(s, 'except Exception:');
      L(s, '    pass');
    end;
    if (c.MaxLength > 0) and (c.Kind = ckEdit) then
      L(s, c.Name + '.config(validate=''key'', validatecommand=(root.register(lambda p: len(p) <= ' +
        IntToStr(c.MaxLength) + '), ''%P''))');
    if not c.TabStop then
    begin
      L(s, 'try:');
      L(s, '    ' + c.Name + '.config(takefocus=0)');
      L(s, 'except Exception:');
      L(s, '    pass');
    end;
    { 추가 이벤트 연결 (대표 이벤트는 위에서 이미 연결됨) }
    evs := EventsForKind(c.Kind);
    for j := 0 to High(evs) do
    begin
      hh := CompEventHandler(c, evs[j]);
      if (hh = '') or (evs[j] = KindPrimaryEvent(c.Kind)) then Continue;
      seq := '';
      if evs[j] = 'Click' then seq := '<Button-1>'
      else if evs[j] = 'DoubleClick' then seq := '<Double-Button-1>'
      else if evs[j] = 'TextChanged' then seq := '<KeyRelease>'
      else if evs[j] = 'KeyDown' then seq := '<KeyPress>'
      else if evs[j] = 'KeyPress' then seq := '<Key>'
      else if evs[j] = 'MouseEnter' then seq := '<Enter>'
      else if evs[j] = 'MouseLeave' then seq := '<Leave>'
      else if evs[j] = 'GotFocus' then seq := '<FocusIn>'
      else if evs[j] = 'LostFocus' then seq := '<FocusOut>'
      else if evs[j] = 'SelectedIndexChanged' then
      begin
        case c.Kind of
          ckListBox: seq := '<<ListboxSelect>>';
          ckComboBox: seq := '<<ComboboxSelected>>';
          ckTreeView, ckListView: seq := '<<TreeviewSelect>>';
          ckTabControl: seq := '<<NotebookTabChanged>>';
        end;
      end;
      if seq <> '' then
        L(s, c.Name + '.bind(' + PyStr(seq) + ', lambda e: ' + hh + '())')
      else if evs[j] = 'ValueChanged' then
        L(s, 'try:');
      if (seq = '') and (evs[j] = 'ValueChanged') then
      begin
        L(s, '    ' + c.Name + '.config(command=lambda: ' + hh + '())');
        L(s, 'except Exception:');
        L(s, '    pass');
      end;
    end;
    if not c.Enabled then
    begin
      L(s, 'try:');
      L(s, '    ' + c.Name + '.config(state=''disabled'')');
      L(s, 'except Exception:');
      L(s, '    pass');
    end;
    if not c.Visible then
      L(s, c.Name + '.place_forget()');
  end;
  if EventHandlerOf(M.FormEvents, 'Load') <> '' then
    L(s, 'root.after(0, lambda: ' + EventHandlerOf(M.FormEvents, 'Load') + '())');
  if EventHandlerOf(M.FormEvents, 'Closing') <> '' then
    L(s, 'root.protocol(''WM_DELETE_WINDOW'', lambda: (' + EventHandlerOf(M.FormEvents, 'Closing') +
      '(), root.destroy()))');
  L(s, '# ' + TOK_HE);
  Result := s;
end;

function PyStub(const Handler: UnicodeString): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, 'def ' + Handler + '():');
  L(s, '    pass');
  Result := s;
end;

function PyNew(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
  i: Integer;
begin
  s := '';
  L(s, '# -*- coding: utf-8 -*-');
  L(s, '# MIDE:GUI=1');
  L(s, 'import tkinter as tk');
  L(s, 'from tkinter import ttk');
  L(s);
  s := s + PyHead(M);
  L(s);
  L(s, '# ===== 이벤트 핸들러 / 사용자 코드 =====');
  L(s);
  for i := 0 to High(AllHandlers(M)) do
  begin
    s := s + PyStub(AllHandlers(M)[i]);
    L(s);
  end;
  L(s, '# ' + TOK_TB);
  L(s, 'root.mainloop()');
  L(s, '# MIDE:TAIL:END');
  Result := s;
end;

{ ---------------------------------------------------------------- 공통: 스타일 값 }

function StyleValue(const Name: UnicodeString): Cardinal;
begin
  if (Name <> '') and (Name[1] >= '0') and (Name[1] <= '9') then
    Result := Cardinal(StrToInt64Def(Name, 0))
  else if Name = 'WS_GROUP' then Result := $20000
  else if Name = 'BS_AUTORADIOBUTTON' then Result := 9
  else if Name = 'WS_CHILD' then Result := $40000000
  else if Name = 'WS_VISIBLE' then Result := $10000000
  else if Name = 'WS_TABSTOP' then Result := $10000
  else if Name = 'WS_VSCROLL' then Result := $200000
  else if Name = 'WS_CLIPSIBLINGS' then Result := $4000000
  else if Name = 'BS_GROUPBOX' then Result := 7
  else if Name = 'SS_ETCHEDFRAME' then Result := $12
  else if Name = 'BS_AUTOCHECKBOX' then Result := 3
  else if Name = 'SS_NOTIFY' then Result := $100
  else if Name = 'ES_AUTOHSCROLL' then Result := $80
  else if Name = 'ES_MULTILINE' then Result := 4
  else if Name = 'ES_AUTOVSCROLL' then Result := $40
  else if Name = 'ES_WANTRETURN' then Result := $1000
  else if Name = 'LBS_NOTIFY' then Result := 1
  else if Name = 'LBS_NOINTEGRALHEIGHT' then Result := $100
  else if Name = 'CBS_DROPDOWN' then Result := 2
  else if Name = 'CBS_AUTOHSCROLL' then Result := $40
  else Result := 0;                     { BS_PUSHBUTTON, SS_LEFT = 0 }
end;

function NumStyle(const C: TComp): Cardinal;
var
  s, tok: UnicodeString;
  p: Integer;
begin
  Result := 0;
  s := PasStyle(C) + ' or ';
  p := Pos(' or ', s);
  while p > 0 do
  begin
    tok := Copy(s, 1, p - 1);
    Result := Result or StyleValue(tok);
    Delete(s, 1, p + 3);
    p := Pos(' or ', s);
  end;
end;

function NumNotify(K: TCompKind): Integer;
begin
  case K of
    ckEdit, ckMemo, ckRichText: Result := 768;   { EN_CHANGE }
    ckListBox, ckComboBox: Result := 1;  { LBN_SELCHANGE / CBN_SELCHANGE }
    ckTrackBar: Result := 1000;          { WM_HSCROLL }
    ckTreeView: Result := -451;          { TVN_SELCHANGEDW }
    ckListView: Result := -101;          { LVN_ITEMCHANGED }
    ckTabControl: Result := -551;        { TCN_SELCHANGE }
    ckNumeric: Result := -722;           { UDN_DELTAPOS }
  else
    Result := 0;                         { BN_CLICKED / STN_CLICKED }
  end;
end;

function ExStyleName(K: TCompKind): UnicodeString;
begin
  if K in [ckEdit, ckMemo, ckListBox, ckTreeView, ckListView, ckRichText, ckNumeric] then Result := 'WS_EX_CLIENTEDGE' else Result := '0';
end;

function CtlHeight(const C: TComp): Integer;
begin
  Result := C.Height;
  if C.Kind = ckComboBox then Result := Result + 120;       { 드롭다운 목록 높이 포함 }
end;

{ ---------------------------------------------------------------- FreeBASIC (Win32 API) }

const
  Q1 = '''';

function FbHead(M: TFormModel): UnicodeString;
var
  s, hh: UnicodeString;
  i, k, j, mx, code: Integer;
  evs: TWideArray;
  c: TComp;
  libs, cols: TStrArr;
  im: TInitMsgs;
begin
  s := '';
  L(s, Q1 + ' ' + TOK_HB + ' - ' + AUTO_MSG);
  if NeedCC(M) then L(s, '#include once "win/commctrl.bi"');
  for i := 0 to M.Count - 1 do
    L(s, 'const ID_' + M.Comps[i].Name + ' = ' + IntToStr(101 + i));
  L(s, 'dim shared hForm as HWND');
  for i := 0 to M.Count - 1 do
  begin
    L(s, 'dim shared h' + M.Comps[i].Name + ' as HWND');
    if M.Comps[i].Kind = ckNumeric then
      L(s, 'dim shared h' + M.Comps[i].Name + 'UpDown as HWND');
  end;
  L(s, 'dim shared MIDE_ClassName as wstring * 64 = "' + M.Name + 'Class"');
  L(s);
  cols := AllHandlers(M);
  for i := 0 to High(cols) do
    L(s, 'declare sub ' + cols[i] + '(byval sender as HWND)');
  L(s);
  L(s, 'function GetCtlText(byval h as HWND) as string');
  L(s, '    dim buf as zstring * 4096');
  L(s, '    GetWindowTextA(h, @buf, 4096)');
  L(s, '    return buf');
  L(s, 'end function');
  L(s);
  L(s, 'sub SetCtlText(byval h as HWND, byval t as string)');
  L(s, '    SetWindowTextA(h, t)');
  L(s, 'end sub');
  L(s);
  L(s, 'type MIDE_NMHDR');
  L(s, '    hwndFrom as HWND');
  L(s, '    idFrom as UINT_PTR');
  L(s, '    code as UINT');
  L(s, 'end type');
  L(s);
  if NeedAtl(M) then
  begin
    L(s, 'sub MIDE_InitAtl()');
    L(s, '    dim hm as HMODULE = LoadLibraryW(wstr("atl.dll"))');
    L(s, '    if hm <> 0 then');
    L(s, '        dim p as function() as long = cast(function() as long, GetProcAddress(hm, "AtlAxWinInit"))');
    L(s, '        if p then p()');
    L(s, '    end if');
    L(s, 'end sub');
    L(s);
  end;
  if NeedListTab(M) then
  begin
    L(s, 'type MIDE_LVCOLUMN');   { LVCOLUMNW }
    L(s, '    mask as UINT');
    L(s, '    fmt as long');
    L(s, '    cx as long');
    L(s, '    pszText as wstring ptr');
    L(s, '    cchTextMax as long');
    L(s, '    iSubItem as long');
    L(s, '    iImage as long');
    L(s, '    iOrder as long');
    L(s, '    cxMin as long');
    L(s, '    cxDefault as long');
    L(s, '    cxIdeal as long');
    L(s, 'end type');
    L(s, 'type MIDE_TCITEM');     { TCITEMW }
    L(s, '    mask as UINT');
    L(s, '    dwState as UINT');
    L(s, '    dwStateMask as UINT');
    L(s, '    pszText as wstring ptr');
    L(s, '    cchTextMax as long');
    L(s, '    iImage as long');
    L(s, '    lParam as LPARAM');
    L(s, 'end type');
    L(s);
    L(s, 'sub MIDE_AddLvColumn(byval h as HWND, byval idx as long, byval txt as wstring ptr)');
    L(s, '    dim col as MIDE_LVCOLUMN');
    L(s, '    col.mask = 7');       { LVCF_FMT|LVCF_WIDTH|LVCF_TEXT }
    L(s, '    col.fmt = 0');        { LVCFMT_LEFT }
    L(s, '    col.cx = 100');
    L(s, '    col.pszText = txt');
    L(s, '    col.cchTextMax = 0');
    L(s, '    col.iSubItem = 0');
    L(s, '    col.iImage = 0');
    L(s, '    col.iOrder = 0');
    L(s, '    col.cxMin = 0');
    L(s, '    col.cxDefault = 0');
    L(s, '    col.cxIdeal = 0');
    L(s, '    SendMessageW(h, 4193, idx, cast(LPARAM, @col))');   { LVM_INSERTCOLUMNW }
    L(s, 'end sub');
    L(s);
    L(s, 'sub MIDE_AddTab(byval h as HWND, byval idx as long, byval txt as wstring ptr)');
    L(s, '    dim it as MIDE_TCITEM');
    L(s, '    it.mask = 1');        { TCIF_TEXT }
    L(s, '    it.dwState = 0');
    L(s, '    it.dwStateMask = 0');
    L(s, '    it.pszText = txt');
    L(s, '    it.cchTextMax = 0');
    L(s, '    it.iImage = 0');
    L(s, '    it.lParam = 0');
    L(s, '    SendMessageW(h, 4926, idx, cast(LPARAM, @it))');   { TCM_INSERTITEMW }
    L(s, 'end sub');
    L(s);
  end;
  if NeedFont(M) then
  begin
    L(s, 'function MIDE_MakeFont(byval pt as long, byval bold as long, byval face as wstring ptr) as HFONT');
    L(s, '    dim w as long = FW_NORMAL');
    L(s, '    if bold then w = FW_BOLD');
    L(s, '    return CreateFontW(-(pt * 96 \ 72), 0, 0, 0, w, 0, 0, 0, DEFAULT_CHARSET, _');
    L(s, '        OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, DEFAULT_PITCH or FF_DONTCARE, _');
    L(s, '        face)');
    L(s, 'end function');
    L(s);
  end;
  L(s, 'sub CreateControls(byval hParent as HWND)');
  L(s, '    dim fnt as HGDIOBJ = GetStockObject(DEFAULT_GUI_FONT)');
  libs := LibList(M);
  for i := 0 to High(libs) do
    L(s, '    LoadLibraryW(' + FbStr(libs[i]) + ')');
  if NeedRich(M) then L(s, '    LoadLibraryW(' + FbStr('riched20.dll') + ')');
  if NeedAtl(M) then L(s, '    MIDE_InitAtl()');
  for i := 0 to M.Count - 1 do
  begin
    c := M.Comps[i];
    if c.Kind = ckNumeric then
    begin
      mx := ClampMax(c, MaxInt);
      L(s, '    h' + c.Name + ' = CreateWindowExW(' + ExStyleOf(c) + ', ' + FbStr('EDIT') + ', ' +
        FbStr(Win32Caption(c)) + ', ' + BuddyStyleOf(M, i) + ', ' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
        IntToStr(c.Width) + ', ' + IntToStr(CtlHeight(c)) + ', hParent, cast(HMENU, 0)' +
        ', GetModuleHandle(NULL), NULL)');
      L(s, '    SendMessageW(h' + c.Name + ', WM_SETFONT, cast(WPARAM, fnt), 1)');
      L(s, '    h' + c.Name + 'UpDown = CreateWindowExW(0, ' + FbStr(ClassOf(c)) + ', ' + FbStr('') + ', ' +
        StyleOf(M, i) + ', ' + IntToStr(c.Left + c.Width - 16) + ', ' + IntToStr(c.Top) + ', 16, ' +
        IntToStr(CtlHeight(c)) + ', hParent, cast(HMENU, ID_' + c.Name +
        '), GetModuleHandle(NULL), NULL)');
      L(s, '    SendMessageW(h' + c.Name + 'UpDown, WM_SETFONT, cast(WPARAM, fnt), 1)');
      L(s, '    SendMessageW(h' + c.Name + 'UpDown, 1135, 0, ' + IntToStr(mx) + ')');   { UDM_SETRANGE32 }
      L(s, '    SendMessageW(h' + c.Name + 'UpDown, 1137, 0, ' + IntToStr(ClampVal(c, mx)) + ')');   { UDM_SETPOS32 }
    end
    else
    begin
      L(s, '    h' + c.Name + ' = CreateWindowExW(' + ExStyleOf(c) + ', ' + FbStr(ClassOf(c)) + ', ' +
        FbStr(Win32Caption(c)) + ', ' + StyleOf(M, i) + ', ' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
        IntToStr(c.Width) + ', ' + IntToStr(CtlHeight(c)) + ', hParent, cast(HMENU, ID_' + c.Name +
        '), GetModuleHandle(NULL), NULL)');
      L(s, '    SendMessageW(h' + c.Name + ', WM_SETFONT, cast(WPARAM, fnt), 1)');
      im := InitMsgs(c);
      for k := 0 to High(im) do
        L(s, '    SendMessageW(h' + c.Name + ', ' + IntToStr(im[k].Msg) + ', ' + IntToStr(im[k].W) + ', ' +
          IntToStr(im[k].L) + ')');
      if c.Kind in [ckListView, ckTabControl] then
      begin
        cols := SplitCommas(c.Caption);
        for j := 0 to High(cols) do
          if c.Kind = ckListView then
            L(s, '    MIDE_AddLvColumn(h' + c.Name + ', ' + IntToStr(j) + ', ' + FbStr(cols[j]) + ')')
          else
            L(s, '    MIDE_AddTab(h' + c.Name + ', ' + IntToStr(j) + ', ' + FbStr(cols[j]) + ')');
      end;
      if c.Kind in [ckListBox, ckComboBox] then
      begin
        cols := SplitItems(c.Items);
        for j := 0 to High(cols) do
          if c.Kind = ckListBox then
            L(s, '    SendMessageW(h' + c.Name + ', 384, 0, cast(LPARAM, ' + FbStr(cols[j]) + '))')
          else
            L(s, '    SendMessageW(h' + c.Name + ', 323, 0, cast(LPARAM, ' + FbStr(cols[j]) + '))');
      end;
    end;
    if HasFontProp(c) then
      L(s, '    SendMessageW(h' + c.Name + ', WM_SETFONT, cast(WPARAM, MIDE_MakeFont(' + IntToStr(FontPt(c)) +
        ', ' + IntToStr(Ord(c.FontBold)) + ', ' + FbStr(FontFace(c)) + ')), 1)');
    if not c.Enabled then
    begin
      L(s, '    EnableWindow(h' + c.Name + ', FALSE)');
      if c.Kind = ckNumeric then L(s, '    EnableWindow(h' + c.Name + 'UpDown, FALSE)');
    end;
    if not c.Visible then
    begin
      L(s, '    ShowWindow(h' + c.Name + ', SW_HIDE)');
      if c.Kind = ckNumeric then L(s, '    ShowWindow(h' + c.Name + 'UpDown, SW_HIDE)');
    end;
  end;
  L(s, 'end sub');
  L(s);
  L(s, 'sub DispatchCommand(byval id as integer, byval notify as integer)');
  L(s, '    select case id');
  for i := 0 to M.Count - 1 do
  begin
    evs := EventsForKind(M.Comps[i].Kind);
    hh := '';
    for j := 0 to High(evs) do
      if (CompEventHandler(M.Comps[i], evs[j]) <> '') and Win32Notify(M.Comps[i].Kind, evs[j], code) then
        hh := hh + '        if notify = ' + IntToStr(code) + ' then ' +
          CompEventHandler(M.Comps[i], evs[j]) + '(h' + M.Comps[i].Name + ')' + #10;
    if hh <> '' then
    begin
      L(s, '    case ID_' + M.Comps[i].Name);
      s := s + hh;
    end;
  end;
  L(s, '    case else');
  L(s, '    end select');
  L(s, 'end sub');
  L(s);
  L(s, 'function FormWndProc(byval hwnd as HWND, byval uMsg as UINT, byval wParam as WPARAM, byval lParam as LPARAM) as LRESULT');
  L(s, '    select case uMsg');
  L(s, '    case WM_CREATE');
  L(s, '        hForm = hwnd');
  L(s, '        CreateControls(hwnd)');
  if EventHandlerOf(M.FormEvents, 'Load') <> '' then
    L(s, '        ' + EventHandlerOf(M.FormEvents, 'Load') + '(hwnd)');
  L(s, '        return 0');
  L(s, '    case WM_COMMAND');
  L(s, '        DispatchCommand(loword(wParam), hiword(wParam))');
  L(s, '        return 0');
  L(s, '    case WM_NOTIFY');
  L(s, '        dim nm as MIDE_NMHDR ptr = cast(MIDE_NMHDR ptr, lParam)');
  L(s, '        DispatchCommand(cast(long, nm->idFrom), cast(long, nm->code))');
  L(s, '        return 0');
  L(s, '    case WM_HSCROLL');
  L(s, '        DispatchCommand(GetDlgCtrlID(cast(HWND, lParam)), 1000)');
  L(s, '        return 0');
  if EventHandlerOf(M.FormEvents, 'Closing') <> '' then
  begin
    L(s, '    case WM_CLOSE');
    L(s, '        ' + EventHandlerOf(M.FormEvents, 'Closing') + '(hwnd)');
  end;
  L(s, '    case WM_DESTROY');
  L(s, '        PostQuitMessage(0)');
  L(s, '        return 0');
  L(s, '    end select');
  L(s, '    return DefWindowProcW(hwnd, uMsg, wParam, lParam)');
  L(s, 'end function');
  L(s);
  L(s, 'sub RunForm()');
  L(s, '    dim wc as WNDCLASSW');
  L(s, '    dim m as MSG');
  L(s, '    dim r as RECT');
  if NeedCC(M) then L(s, '    InitCommonControls()');
  L(s, '    wc.lpfnWndProc = @FormWndProc');
  L(s, '    wc.hInstance = GetModuleHandle(NULL)');
  L(s, '    wc.hIcon = LoadIcon(GetModuleHandle(NULL), cast(LPCTSTR, 1))');
  L(s, '    wc.hCursor = LoadCursor(NULL, IDC_ARROW)');
  L(s, '    wc.hbrBackground = cast(HBRUSH, COLOR_BTNFACE + 1)');
  L(s, '    wc.lpszClassName = @MIDE_ClassName');
  L(s, '    RegisterClassW(@wc)');
  L(s, '    r.left = 0');
  L(s, '    r.top = 0');
  L(s, '    r.right = ' + IntToStr(M.Width));
  L(s, '    r.bottom = ' + IntToStr(M.Height));
  L(s, '    AdjustWindowRect(@r, WS_OVERLAPPEDWINDOW, FALSE)');
  L(s, '    hForm = CreateWindowExW(0, @MIDE_ClassName, ' + FbStr(M.Caption) + ', WS_OVERLAPPEDWINDOW, _');
  L(s, '        CW_USEDEFAULT, CW_USEDEFAULT, r.right - r.left, r.bottom - r.top, NULL, NULL, GetModuleHandle(NULL), NULL)');
  L(s, '    ShowWindow(hForm, SW_SHOWNORMAL)');
  L(s, '    UpdateWindow(hForm)');
  L(s, '    while GetMessageW(@m, NULL, 0, 0)');
  L(s, '        TranslateMessage(@m)');
  L(s, '        DispatchMessageW(@m)');
  L(s, '    wend');
  L(s, 'end sub');
  L(s, Q1 + ' ' + TOK_HE);
  Result := s;
end;

function FbStub(const Handler: UnicodeString): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, 'sub ' + Handler + '(byval sender as HWND)');
  L(s, '    ');
  L(s, 'end sub');
  Result := s;
end;

function FbSkeleton(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, Q1 + ' MIDE:FLAGS=-s gui');
  L(s, '#include "windows.bi"       ' + Q1 + ' 필요한 #include 를 여기에 추가하세요');
  L(s);
  s := s + FbHead(M);
  L(s);
  L(s, Q1 + ' ===== 이벤트 핸들러 / 사용자 코드 =====');
  L(s);
  L(s, Q1 + ' ' + TOK_TB);
  L(s, 'RunForm()');
  L(s, Q1 + ' ' + TOK_TE);
  Result := s;
end;

{ ---------------------------------------------------------------- C (BCC 5.5 / C89, Win32 API) }

function CHead(M: TFormModel): UnicodeString;
var
  s, hh: UnicodeString;
  i, k, j, mx, code: Integer;
  evs: TWideArray;
  c: TComp;
  libs, cols: TStrArr;
  im: TInitMsgs;
begin
  s := '';
  L(s, '/* ' + TOK_HB + ' - ' + AUTO_MSG + ' */');
  if NeedCC(M) then L(s, '#include <commctrl.h>');
  for i := 0 to M.Count - 1 do
    L(s, '#define ID_' + M.Comps[i].Name + ' ' + IntToStr(101 + i));
  L(s);
  L(s, 'static HWND hForm;');
  for i := 0 to M.Count - 1 do
  begin
    L(s, 'static HWND h' + M.Comps[i].Name + ';');
    if M.Comps[i].Kind = ckNumeric then
      L(s, 'static HWND h' + M.Comps[i].Name + 'UpDown;');
  end;
  L(s);
  cols := AllHandlers(M);
  for i := 0 to High(cols) do
    L(s, 'static void ' + cols[i] + '(HWND sender);');
  L(s);
  L(s, 'static void GetCtlText(HWND h, wchar_t *buf, int n)');
  L(s, '{');
  L(s, '    GetWindowTextW(h, buf, n);');
  L(s, '}');
  L(s);
  L(s, 'static void SetCtlText(HWND h, const wchar_t *t)');
  L(s, '{');
  L(s, '    SetWindowTextW(h, t);');
  L(s, '}');
  L(s);
  if NeedAtl(M) then
  begin
    L(s, 'typedef BOOL (WINAPI *MIDE_AtlInitFn)(void);');
    L(s);
    L(s, 'static void MIDE_InitAtl(void)');
    L(s, '{');
    L(s, '    HMODULE hm;');
    L(s, '    MIDE_AtlInitFn p;');
    L(s, '    hm = LoadLibraryW(L"atl.dll");');
    L(s, '    if (hm) {');
    L(s, '        p = (MIDE_AtlInitFn)GetProcAddress(hm, "AtlAxWinInit");');
    L(s, '        if (p) p();');
    L(s, '    }');
    L(s, '}');
    L(s);
  end;
  if NeedListTab(M) then
  begin
    L(s, 'typedef struct {');   { LVCOLUMNW }
    L(s, '    UINT mask;');
    L(s, '    int fmt;');
    L(s, '    int cx;');
    L(s, '    LPWSTR pszText;');
    L(s, '    int cchTextMax;');
    L(s, '    int iSubItem;');
    L(s, '    int iImage;');
    L(s, '    int iOrder;');
    L(s, '    int cxMin;');
    L(s, '    int cxDefault;');
    L(s, '    int cxIdeal;');
    L(s, '} MIDE_LVCOLUMNW;');
    L(s, 'typedef struct {');   { TCITEMW }
    L(s, '    UINT mask;');
    L(s, '    DWORD dwState;');
    L(s, '    DWORD dwStateMask;');
    L(s, '    LPWSTR pszText;');
    L(s, '    int cchTextMax;');
    L(s, '    int iImage;');
    L(s, '    LPARAM lParam;');
    L(s, '} MIDE_TCITEMW;');
    L(s);
    L(s, 'static void MIDE_AddLvColumn(HWND h, int idx, const wchar_t *txt)');
    L(s, '{');
    L(s, '    MIDE_LVCOLUMNW col;');
    L(s, '    ZeroMemory(&col, sizeof(col));');
    L(s, '    col.mask = 1 | 2 | 4;');   { LVCF_FMT|LVCF_WIDTH|LVCF_TEXT }
    L(s, '    col.fmt = 0;');            { LVCFMT_LEFT }
    L(s, '    col.cx = 100;');
    L(s, '    col.pszText = (LPWSTR)txt;');
    L(s, '    SendMessageW(h, 4193, idx, (LPARAM)&col);');   { LVM_INSERTCOLUMNW }
    L(s, '}');
    L(s);
    L(s, 'static void MIDE_AddTab(HWND h, int idx, const wchar_t *txt)');
    L(s, '{');
    L(s, '    MIDE_TCITEMW it;');
    L(s, '    ZeroMemory(&it, sizeof(it));');
    L(s, '    it.mask = 1;');            { TCIF_TEXT }
    L(s, '    it.pszText = (LPWSTR)txt;');
    L(s, '    SendMessageW(h, 4926, idx, (LPARAM)&it);');   { TCM_INSERTITEMW }
    L(s, '}');
    L(s);
  end;
  if NeedFont(M) then
  begin
    L(s, 'static HFONT MIDE_MakeFont(int pt, int bold, const wchar_t *face)');
    L(s, '{');
    L(s, '    return CreateFontW(-MulDiv(pt, 96, 72), 0, 0, 0, bold ? FW_BOLD : FW_NORMAL, 0, 0, 0,');
    L(s, '        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY,');
    L(s, '        DEFAULT_PITCH | FF_DONTCARE, face);');
    L(s, '}');
    L(s);
  end;
  L(s, 'static void CreateControls(HWND hParent)');
  L(s, '{');
  L(s, '    HGDIOBJ fnt;');
  L(s, '    HINSTANCE hi;');
  L(s, '    fnt = GetStockObject(DEFAULT_GUI_FONT);');
  L(s, '    hi = GetModuleHandle(NULL);');
  libs := LibList(M);
  for i := 0 to High(libs) do
    L(s, '    LoadLibraryW(' + CWide(libs[i]) + ');');
  if NeedRich(M) then L(s, '    LoadLibraryW(' + CWide('riched20.dll') + ');');
  if NeedAtl(M) then L(s, '    MIDE_InitAtl();');
  for i := 0 to M.Count - 1 do
  begin
    c := M.Comps[i];
    if c.Kind = ckNumeric then
    begin
      mx := ClampMax(c, MaxInt);
      L(s, '    h' + c.Name + ' = CreateWindowExW(' + ExStyleOf(c) + ', ' + CWide('EDIT') + ', ' +
        CWide(Win32Caption(c)) + ',');
      L(s, '        ' + StringReplace(BuddyStyleOf(M, i), ' or ', ' | ', [rfReplaceAll]) + ',');
      L(s, '        ' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' + IntToStr(c.Width) + ', ' +
        IntToStr(CtlHeight(c)) + ', hParent, (HMENU)0, hi, NULL);');
      L(s, '    SendMessageW(h' + c.Name + ', WM_SETFONT, (WPARAM)fnt, 1);');
      L(s, '    h' + c.Name + 'UpDown = CreateWindowExW(0, ' + CWide(ClassOf(c)) + ', ' + CWide('') + ',');
      L(s, '        ' + StringReplace(StyleOf(M, i), ' or ', ' | ', [rfReplaceAll]) + ',');
      L(s, '        ' + IntToStr(c.Left + c.Width - 16) + ', ' + IntToStr(c.Top) + ', 16, ' +
        IntToStr(CtlHeight(c)) + ', hParent, (HMENU)ID_' + c.Name + ', hi, NULL);');
      L(s, '    SendMessageW(h' + c.Name + 'UpDown, WM_SETFONT, (WPARAM)fnt, 1);');
      L(s, '    SendMessageW(h' + c.Name + 'UpDown, 1135, 0, ' + IntToStr(mx) + ');');   { UDM_SETRANGE32 }
      L(s, '    SendMessageW(h' + c.Name + 'UpDown, 1137, 0, ' + IntToStr(ClampVal(c, mx)) + ');');   { UDM_SETPOS32 }
    end
    else
    begin
      L(s, '    h' + c.Name + ' = CreateWindowExW(' + ExStyleOf(c) + ', ' + CWide(ClassOf(c)) + ', ' +
        CWide(Win32Caption(c)) + ',');
      L(s, '        ' + StringReplace(StyleOf(M, i), ' or ', ' | ', [rfReplaceAll]) + ',');
      L(s, '        ' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' + IntToStr(c.Width) + ', ' +
        IntToStr(CtlHeight(c)) + ', hParent, (HMENU)ID_' + c.Name + ', hi, NULL);');
      L(s, '    SendMessageW(h' + c.Name + ', WM_SETFONT, (WPARAM)fnt, 1);');
      im := InitMsgs(c);
      for k := 0 to High(im) do
        L(s, '    SendMessageW(h' + c.Name + ', ' + IntToStr(im[k].Msg) + ', ' + IntToStr(im[k].W) + ', ' +
          IntToStr(im[k].L) + ');');
      if c.Kind in [ckListView, ckTabControl] then
      begin
        cols := SplitCommas(c.Caption);
        for j := 0 to High(cols) do
          if c.Kind = ckListView then
            L(s, '    MIDE_AddLvColumn(h' + c.Name + ', ' + IntToStr(j) + ', ' + CWide(cols[j]) + ');')
          else
            L(s, '    MIDE_AddTab(h' + c.Name + ', ' + IntToStr(j) + ', ' + CWide(cols[j]) + ');');
      end;
      if c.Kind in [ckListBox, ckComboBox] then
      begin
        cols := SplitItems(c.Items);
        for j := 0 to High(cols) do
          if c.Kind = ckListBox then
            L(s, '    SendMessageW(h' + c.Name + ', 384, 0, (LPARAM)' + CWide(cols[j]) + ');')
          else
            L(s, '    SendMessageW(h' + c.Name + ', 323, 0, (LPARAM)' + CWide(cols[j]) + ');');
      end;
    end;
    if HasFontProp(c) then
      L(s, '    SendMessageW(h' + c.Name + ', WM_SETFONT, (WPARAM)MIDE_MakeFont(' + IntToStr(FontPt(c)) +
        ', ' + IntToStr(Ord(c.FontBold)) + ', ' + CWide(FontFace(c)) + '), 1);');
    if not c.Enabled then
    begin
      L(s, '    EnableWindow(h' + c.Name + ', FALSE);');
      if c.Kind = ckNumeric then L(s, '    EnableWindow(h' + c.Name + 'UpDown, FALSE);');
    end;
    if not c.Visible then
    begin
      L(s, '    ShowWindow(h' + c.Name + ', SW_HIDE);');
      if c.Kind = ckNumeric then L(s, '    ShowWindow(h' + c.Name + 'UpDown, SW_HIDE);');
    end;
  end;
  L(s, '}');
  L(s);
  L(s, 'static void DispatchCommand(int id, int notify)');
  L(s, '{');
  L(s, '    switch (id) {');
  for i := 0 to M.Count - 1 do
  begin
    evs := EventsForKind(M.Comps[i].Kind);
    hh := '';
    for j := 0 to High(evs) do
      if (CompEventHandler(M.Comps[i], evs[j]) <> '') and Win32Notify(M.Comps[i].Kind, evs[j], code) then
        hh := hh + '        if (notify == ' + IntToStr(code) + ') ' +
          CompEventHandler(M.Comps[i], evs[j]) + '(h' + M.Comps[i].Name + ');' + #10;
    if hh <> '' then
    begin
      L(s, '    case ID_' + M.Comps[i].Name + ':');
      s := s + hh;
      L(s, '        break;');
    end;
  end;
  L(s, '    default:');
  L(s, '        break;');
  L(s, '    }');
  L(s, '}');
  L(s);
  L(s, 'static LRESULT CALLBACK FormWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp)');
  L(s, '{');
  L(s, '    switch (msg) {');
  L(s, '    case WM_CREATE:');
  L(s, '        hForm = hwnd;');
  L(s, '        CreateControls(hwnd);');
  if EventHandlerOf(M.FormEvents, 'Load') <> '' then
    L(s, '        ' + EventHandlerOf(M.FormEvents, 'Load') + '(hwnd);');
  L(s, '        return 0;');
  L(s, '    case WM_COMMAND:');
  L(s, '        DispatchCommand(LOWORD(wp), HIWORD(wp));');
  L(s, '        return 0;');
  L(s, '    case WM_NOTIFY:');
  L(s, '        DispatchCommand((int)((NMHDR *)lp)->idFrom, (int)((NMHDR *)lp)->code);');
  L(s, '        return 0;');
  L(s, '    case WM_HSCROLL:');
  L(s, '        DispatchCommand(GetDlgCtrlID((HWND)lp), 1000);');
  L(s, '        return 0;');
  if EventHandlerOf(M.FormEvents, 'Closing') <> '' then
  begin
    L(s, '    case WM_CLOSE:');
    L(s, '        ' + EventHandlerOf(M.FormEvents, 'Closing') + '(hwnd);');
    L(s, '        break;');
  end;
  L(s, '    case WM_DESTROY:');
  L(s, '        PostQuitMessage(0);');
  L(s, '        return 0;');
  L(s, '    }');
  L(s, '    return DefWindowProcW(hwnd, msg, wp, lp);');
  L(s, '}');
  L(s);
  L(s, 'static void RunForm(HINSTANCE hInst)');
  L(s, '{');
  L(s, '    WNDCLASSW wc;');
  L(s, '    MSG m;');
  L(s, '    RECT r;');
  if NeedCC(M) then L(s, '    InitCommonControls();');
  L(s, '    ZeroMemory(&wc, sizeof(wc));');
  L(s, '    wc.lpfnWndProc = FormWndProc;');
  L(s, '    wc.hInstance = hInst;');
  L(s, '    wc.hIcon = LoadIcon(hInst, MAKEINTRESOURCE(1));');
  L(s, '    wc.hCursor = LoadCursor(NULL, IDC_ARROW);');
  L(s, '    wc.hbrBackground = (HBRUSH)(COLOR_BTNFACE + 1);');
  L(s, '    wc.lpszClassName = L"' + M.Name + 'Class";');
  L(s, '    RegisterClassW(&wc);');
  L(s, '    r.left = 0;');
  L(s, '    r.top = 0;');
  L(s, '    r.right = ' + IntToStr(M.Width) + ';');
  L(s, '    r.bottom = ' + IntToStr(M.Height) + ';');
  L(s, '    AdjustWindowRect(&r, WS_OVERLAPPEDWINDOW, FALSE);');
  L(s, '    hForm = CreateWindowExW(0, L"' + M.Name + 'Class", ' + CWide(M.Caption) + ', WS_OVERLAPPEDWINDOW,');
  L(s, '        CW_USEDEFAULT, CW_USEDEFAULT, r.right - r.left, r.bottom - r.top, NULL, NULL, hInst, NULL);');
  L(s, '    ShowWindow(hForm, SW_SHOWNORMAL);');
  L(s, '    UpdateWindow(hForm);');
  L(s, '    while (GetMessageW(&m, NULL, 0, 0) > 0) {');
  L(s, '        TranslateMessage(&m);');
  L(s, '        DispatchMessageW(&m);');
  L(s, '    }');
  L(s, '}');
  L(s, '/* ' + TOK_HE + ' */');
  Result := s;
end;

function CStub(const Handler: UnicodeString): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, 'static void ' + Handler + '(HWND sender)');
  L(s, '{');
  L(s, '    ');
  L(s, '}');
  Result := s;
end;

function CSkeleton(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, '/* MIDE:FLAGS=-tW */');
  L(s, '#include <windows.h>');
  L(s, '/* 필요한 #include 를 여기에 추가하세요 */');
  L(s);
  s := s + CHead(M);
  L(s);
  L(s, '/* ===== 이벤트 핸들러 / 사용자 코드 ===== */');
  L(s);
  L(s, '/* ' + TOK_TB + ' */');
  L(s, 'int WINAPI WinMain(HINSTANCE hInst, HINSTANCE hPrev, LPSTR cmd, int nShow)');
  L(s, '{');
  L(s, '    RunForm(hInst);');
  L(s, '    return 0;');
  L(s, '}');
  L(s, '/* ' + TOK_TE + ' */');
  Result := s;
end;

{ ---------------------------------------------------------------- Fortran (gfortran, Win32 API via ISO_C_BINDING) }

function NumStyleM(M: TFormModel; I: Integer): Cardinal;
var
  s, tok: UnicodeString;
  p: Integer;
begin
  Result := 0;
  s := StyleOf(M, I) + ' or ';
  p := Pos(' or ', s);
  while p > 0 do
  begin
    tok := Copy(s, 1, p - 1);
    Result := Result or StyleValue(tok);
    Delete(s, 1, p + 3);
    p := Pos(' or ', s);
  end;
end;

function F90Int(V: Cardinal): UnicodeString;
begin
  if V < 2147483648 then Result := IntToStr(V) + '_c_int'
  else Result := IntToStr(Int64(V) - 4294967296) + '_c_int';
end;

function ClsIndex(const List: TStrArr; const Name: UnicodeString): Integer;
var
  i: Integer;
begin
  for i := 0 to High(List) do
    if LowerCase(List[i]) = LowerCase(Name) then Exit(i);
  Result := -1;
end;

function F90Head(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
  i: Integer;
begin
  s := '';
  L(s, '! ' + TOK_HB + ' - ' + AUTO_MSG);
  if NeedCC(M) then L(s, '! MIDE:AUTOFLAGS=-lcomctl32');
  L(s, 'module mide_win32');
  L(s, '  use, intrinsic :: iso_c_binding');
  L(s, '  implicit none');
  L(s, '  integer(c_int), parameter :: CW_USEDEFAULT = -2147483647_c_int - 1_c_int');
  L(s, '  integer(c_int), parameter :: WM_CREATE = 1, WM_DESTROY = 2, WM_SETFONT = 48');
  L(s, '  integer(c_int), parameter :: WM_NOTIFY = 78, WM_HSCROLL = 276');
  L(s, '  integer(c_int), parameter :: WM_COMMAND = 273, BM_SETCHECK = 241, BST_CHECKED = 1');
  L(s, '  integer(c_int), parameter :: BN_CLICKED = 0, STN_CLICKED = 0, EN_CHANGE = 768');
  L(s, '  integer(c_int), parameter :: LBN_SELCHANGE = 1, CBN_SELCHANGE = 1');
  L(s, '  integer(c_int), parameter :: WS_OVERLAPPEDWINDOW = int(Z''00CF0000'', c_int)');
  L(s, '  integer(c_int), parameter :: WS_EX_CLIENTEDGE = 512');
  L(s, '  integer(c_int), parameter :: SW_SHOWNORMAL = 1, COLOR_BTNFACE = 15');
  L(s, '  integer(c_int), parameter :: DEFAULT_GUI_FONT = 17, IDC_ARROW = 32512');
  L(s);
  L(s, '  type, bind(C) :: WNDCLASSW');
  L(s, '    integer(c_int) :: style');
  L(s, '    type(c_funptr) :: lpfnWndProc');
  L(s, '    integer(c_int) :: cbClsExtra, cbWndExtra');
  L(s, '    type(c_ptr) :: hInstance, hIcon, hCursor, hbrBackground, lpszMenuName, lpszClassName');
  L(s, '  end type WNDCLASSW');
  L(s, '  type, bind(C) :: MSGT');
  L(s, '    type(c_ptr) :: hwnd');
  L(s, '    integer(c_int) :: message');
  L(s, '    integer(c_intptr_t) :: wParam, lParam');
  L(s, '    integer(c_int32_t) :: time, ptx, pty');
  L(s, '  end type MSGT');
  L(s, '  type, bind(C) :: RECT');
  L(s, '    integer(c_int) :: left, top, right, bottom');
  L(s, '  end type RECT');
  L(s, '  type, bind(C) :: NMHDR_T');
  L(s, '    type(c_ptr) :: hwndFrom');
  L(s, '    integer(c_intptr_t) :: idFrom');
  L(s, '    integer(c_int) :: code');
  L(s, '  end type NMHDR_T');
  if NeedListTab(M) then
  begin
    L(s, '  type, bind(C) :: MIDE_LVCOLUMN');   { LVCOLUMNW }
    L(s, '    integer(c_int) :: mask, fmt, cx');
    L(s, '    type(c_ptr) :: pszText');
    L(s, '    integer(c_int) :: cchTextMax, iSubItem, iImage, iOrder, cxMin, cxDefault, cxIdeal');
    L(s, '  end type MIDE_LVCOLUMN');
    L(s, '  type, bind(C) :: MIDE_TCITEM');     { TCITEMW }
    L(s, '    integer(c_int) :: mask, dwState, dwStateMask');
    L(s, '    type(c_ptr) :: pszText');
    L(s, '    integer(c_int) :: cchTextMax, iImage');
    L(s, '    integer(c_intptr_t) :: lParam');
    L(s, '  end type MIDE_TCITEM');
  end;
  L(s);
  L(s, '  interface');
  L(s, '    function GetModuleHandleW(name) bind(C, name=''GetModuleHandleW'')');
  L(s, '      import :: c_ptr');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: GetModuleHandleW');
  L(s, '      type(c_ptr), value :: name');
  L(s, '      type(c_ptr) :: GetModuleHandleW');
  L(s, '    end function GetModuleHandleW');
  L(s, '    function RegisterClassW(wc) bind(C, name=''RegisterClassW'')');
  L(s, '      import :: WNDCLASSW, c_int16_t');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: RegisterClassW');
  L(s, '      type(WNDCLASSW), intent(in) :: wc');
  L(s, '      integer(c_int16_t) :: RegisterClassW');
  L(s, '    end function RegisterClassW');
  L(s, '    function CreateWindowExW(ex, cls, txt, style, x, y, w, h, parent, menu, inst, param) &');
  L(s, '        bind(C, name=''CreateWindowExW'')');
  L(s, '      import :: c_ptr, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: CreateWindowExW');
  L(s, '      integer(c_int), value :: ex, style, x, y, w, h');
  L(s, '      type(c_ptr), value :: cls, txt, parent, menu, inst, param');
  L(s, '      type(c_ptr) :: CreateWindowExW');
  L(s, '    end function CreateWindowExW');
  L(s, '    function DefWindowProcW(hwnd, msg, wp, lp) bind(C, name=''DefWindowProcW'')');
  L(s, '      import :: c_ptr, c_int, c_intptr_t');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: DefWindowProcW');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      integer(c_int), value :: msg');
  L(s, '      integer(c_intptr_t), value :: wp, lp');
  L(s, '      integer(c_intptr_t) :: DefWindowProcW');
  L(s, '    end function DefWindowProcW');
  L(s, '    function GetMessageW(m, hwnd, fmin, fmax) bind(C, name=''GetMessageW'')');
  L(s, '      import :: MSGT, c_ptr, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: GetMessageW');
  L(s, '      type(MSGT), intent(inout) :: m');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      integer(c_int), value :: fmin, fmax');
  L(s, '      integer(c_int) :: GetMessageW');
  L(s, '    end function GetMessageW');
  L(s, '    function TranslateMessage(m) bind(C, name=''TranslateMessage'')');
  L(s, '      import :: MSGT, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: TranslateMessage');
  L(s, '      type(MSGT), intent(in) :: m');
  L(s, '      integer(c_int) :: TranslateMessage');
  L(s, '    end function TranslateMessage');
  L(s, '    function DispatchMessageW(m) bind(C, name=''DispatchMessageW'')');
  L(s, '      import :: MSGT, c_intptr_t');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: DispatchMessageW');
  L(s, '      type(MSGT), intent(in) :: m');
  L(s, '      integer(c_intptr_t) :: DispatchMessageW');
  L(s, '    end function DispatchMessageW');
  L(s, '    subroutine PostQuitMessage(code) bind(C, name=''PostQuitMessage'')');
  L(s, '      import :: c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: PostQuitMessage');
  L(s, '      integer(c_int), value :: code');
  L(s, '    end subroutine PostQuitMessage');
  L(s, '    function ShowWindow(hwnd, cmd) bind(C, name=''ShowWindow'')');
  L(s, '      import :: c_ptr, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: ShowWindow');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      integer(c_int), value :: cmd');
  L(s, '      integer(c_int) :: ShowWindow');
  L(s, '    end function ShowWindow');
  L(s, '    function UpdateWindow(hwnd) bind(C, name=''UpdateWindow'')');
  L(s, '      import :: c_ptr, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: UpdateWindow');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      integer(c_int) :: UpdateWindow');
  L(s, '    end function UpdateWindow');
  L(s, '    function LoadIconW(inst, name) bind(C, name=''LoadIconW'')');
  L(s, '      import :: c_ptr');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: LoadIconW');
  L(s, '      type(c_ptr), value :: inst, name');
  L(s, '      type(c_ptr) :: LoadIconW');
  L(s, '    end function LoadIconW');
  L(s, '    function LoadCursorW(inst, name) bind(C, name=''LoadCursorW'')');
  L(s, '      import :: c_ptr');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: LoadCursorW');
  L(s, '      type(c_ptr), value :: inst, name');
  L(s, '      type(c_ptr) :: LoadCursorW');
  L(s, '    end function LoadCursorW');
  L(s, '    function SendMessageW(hwnd, msg, wp, lp) bind(C, name=''SendMessageW'')');
  L(s, '      import :: c_ptr, c_int, c_intptr_t');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: SendMessageW');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      integer(c_int), value :: msg');
  L(s, '      integer(c_intptr_t), value :: wp, lp');
  L(s, '      integer(c_intptr_t) :: SendMessageW');
  L(s, '    end function SendMessageW');
  L(s, '    function GetStockObject(i) bind(C, name=''GetStockObject'')');
  L(s, '      import :: c_ptr, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: GetStockObject');
  L(s, '      integer(c_int), value :: i');
  L(s, '      type(c_ptr) :: GetStockObject');
  L(s, '    end function GetStockObject');
  L(s, '    function AdjustWindowRect(r, style, menu) bind(C, name=''AdjustWindowRect'')');
  L(s, '      import :: RECT, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: AdjustWindowRect');
  L(s, '      type(RECT), intent(inout) :: r');
  L(s, '      integer(c_int), value :: style, menu');
  L(s, '      integer(c_int) :: AdjustWindowRect');
  L(s, '    end function AdjustWindowRect');
  L(s, '    function GetWindowTextA(hwnd, buf, n) bind(C, name=''GetWindowTextA'')');
  L(s, '      import :: c_ptr, c_int, c_char');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: GetWindowTextA');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      character(kind=c_char) :: buf(*)');
  L(s, '      integer(c_int), value :: n');
  L(s, '      integer(c_int) :: GetWindowTextA');
  L(s, '    end function GetWindowTextA');
  L(s, '    function SetWindowTextA(hwnd, txt) bind(C, name=''SetWindowTextA'')');
  L(s, '      import :: c_ptr, c_int, c_char');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: SetWindowTextA');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      character(kind=c_char) :: txt(*)');
  L(s, '      integer(c_int) :: SetWindowTextA');
  L(s, '    end function SetWindowTextA');
  L(s, '    function MessageBoxA(hwnd, txt, cap, kind) bind(C, name=''MessageBoxA'')');
  L(s, '      import :: c_ptr, c_int, c_char');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: MessageBoxA');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      character(kind=c_char) :: txt(*), cap(*)');
  L(s, '      integer(c_int), value :: kind');
  L(s, '      integer(c_int) :: MessageBoxA');
  L(s, '    end function MessageBoxA');
  L(s, '    function LoadLibraryW(name) bind(C, name=''LoadLibraryW'')');
  L(s, '      import :: c_ptr');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: LoadLibraryW');
  L(s, '      type(c_ptr), value :: name');
  L(s, '      type(c_ptr) :: LoadLibraryW');
  L(s, '    end function LoadLibraryW');
  L(s, '    function GetDlgCtrlID(hwnd) bind(C, name=''GetDlgCtrlID'')');
  L(s, '      import :: c_ptr, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: GetDlgCtrlID');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      integer(c_int) :: GetDlgCtrlID');
  L(s, '    end function GetDlgCtrlID');
  L(s, '    function EnableWindow(hwnd, enable) bind(C, name=''EnableWindow'')');
  L(s, '      import :: c_ptr, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: EnableWindow');
  L(s, '      type(c_ptr), value :: hwnd');
  L(s, '      integer(c_int), value :: enable');
  L(s, '      integer(c_int) :: EnableWindow');
  L(s, '    end function EnableWindow');
  L(s, '    function CreateFontA(h, w, esc, ori, weight, italic, underline, strikeout, &');
  L(s, '        charset, outprec, clipprec, quality, pitch, face) bind(C, name=''CreateFontA'')');
  L(s, '      import :: c_ptr, c_int');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: CreateFontA');
  L(s, '      integer(c_int), value :: h, w, esc, ori, weight, italic, underline, strikeout');
  L(s, '      integer(c_int), value :: charset, outprec, clipprec, quality, pitch');
  L(s, '      type(c_ptr), value :: face');
  L(s, '      type(c_ptr) :: CreateFontA');
  L(s, '    end function CreateFontA');
  L(s, '    subroutine InitCommonControls() bind(C, name=''InitCommonControls'')');
  L(s, '      !GCC$ ATTRIBUTES STDCALL :: InitCommonControls');
  L(s, '    end subroutine InitCommonControls');
  L(s, '  end interface');
  L(s);
  L(s, 'contains');
  L(s);
  L(s, '  function GetCtlText(h) result(s)');
  L(s, '    type(c_ptr), intent(in) :: h');
  L(s, '    character(len=:), allocatable :: s');
  L(s, '    character(kind=c_char) :: buf(4096)');
  L(s, '    integer(c_int) :: n, i');
  L(s, '    n = GetWindowTextA(h, buf, 4096_c_int)');
  L(s, '    allocate(character(len=n) :: s)');
  L(s, '    do i = 1, n');
  L(s, '      s(i:i) = buf(i)');
  L(s, '    end do');
  L(s, '  end function GetCtlText');
  L(s);
  L(s, '  subroutine SetCtlText(h, t)');
  L(s, '    type(c_ptr), intent(in) :: h');
  L(s, '    character(len=*), intent(in) :: t');
  L(s, '    integer(c_int) :: r');
  L(s, '    r = SetWindowTextA(h, trim(t) // c_null_char)');
  L(s, '  end subroutine SetCtlText');
  L(s);
  L(s, '  subroutine MsgBox(text, caption)');
  L(s, '    character(len=*), intent(in) :: text, caption');
  L(s, '    integer(c_int) :: r');
  L(s, '    r = MessageBoxA(c_null_ptr, trim(text) // c_null_char, trim(caption) // c_null_char, 0_c_int)');
  L(s, '  end subroutine MsgBox');
  if NeedListTab(M) then
  begin
    L(s);
    L(s, '  subroutine MIDE_AddLvColumn(h, idx, txt)');
    L(s, '    type(c_ptr), intent(in) :: h, txt');
    L(s, '    integer(c_int), intent(in) :: idx');
    L(s, '    type(MIDE_LVCOLUMN), target :: col');
    L(s, '    integer(c_intptr_t) :: r');
    L(s, '    col%mask = 7_c_int');       { LVCF_FMT|LVCF_WIDTH|LVCF_TEXT }
    L(s, '    col%fmt = 0_c_int');        { LVCFMT_LEFT }
    L(s, '    col%cx = 100_c_int');
    L(s, '    col%pszText = txt');
    L(s, '    col%cchTextMax = 0_c_int');
    L(s, '    col%iSubItem = 0_c_int');
    L(s, '    col%iImage = 0_c_int');
    L(s, '    col%iOrder = 0_c_int');
    L(s, '    col%cxMin = 0_c_int');
    L(s, '    col%cxDefault = 0_c_int');
    L(s, '    col%cxIdeal = 0_c_int');
    L(s, '    r = SendMessageW(h, 4193_c_int, int(idx, c_intptr_t), transfer(c_loc(col), 0_c_intptr_t))');   { LVM_INSERTCOLUMNW }
    L(s, '  end subroutine MIDE_AddLvColumn');
    L(s);
    L(s, '  subroutine MIDE_AddTab(h, idx, txt)');
    L(s, '    type(c_ptr), intent(in) :: h, txt');
    L(s, '    integer(c_int), intent(in) :: idx');
    L(s, '    type(MIDE_TCITEM), target :: it');
    L(s, '    integer(c_intptr_t) :: r');
    L(s, '    it%mask = 1_c_int');        { TCIF_TEXT }
    L(s, '    it%dwState = 0_c_int');
    L(s, '    it%dwStateMask = 0_c_int');
    L(s, '    it%pszText = txt');
    L(s, '    it%cchTextMax = 0_c_int');
    L(s, '    it%iImage = 0_c_int');
    L(s, '    it%lParam = 0_c_intptr_t');
    L(s, '    r = SendMessageW(h, 4926_c_int, int(idx, c_intptr_t), transfer(c_loc(it), 0_c_intptr_t))');   { TCM_INSERTITEMW }
    L(s, '  end subroutine MIDE_AddTab');
  end;
  L(s, 'end module mide_win32');
  L(s);
  L(s, 'module mide_form_state');
  L(s, '  use, intrinsic :: iso_c_binding');
  L(s, '  implicit none');
  if M.Count = 0 then L(s, '  integer(c_int), parameter :: ID_NONE = 0');
  for i := 0 to M.Count - 1 do
    L(s, '  integer(c_int), parameter :: ID_' + M.Comps[i].Name + ' = ' + IntToStr(101 + i));
  L(s, '  type(c_ptr), save :: hForm = c_null_ptr');
  for i := 0 to M.Count - 1 do
  begin
    L(s, '  type(c_ptr), save :: h' + M.Comps[i].Name + ' = c_null_ptr');
    if M.Comps[i].Kind = ckNumeric then
      L(s, '  type(c_ptr), save :: h' + M.Comps[i].Name + 'UpDown = c_null_ptr');
  end;
  L(s, 'end module mide_form_state');
  L(s, '! ' + TOK_HE);
  Result := s;
end;

function F90Tail(M: TFormModel): UnicodeString;
var
  s, exs, sty, hh: UnicodeString;
  i, k, j, ci, ei, mx, code, wt: Integer;
  evs: TWideArray;
  c: TComp;
  clsList, libs, cols: TStrArr;
  im: TInitMsgs;
begin
  s := '';
  L(s, '! ' + TOK_TB + ' - ' + AUTO_MSG);
  L(s, 'module mide_runtime');
  L(s, '  use, intrinsic :: iso_c_binding');
  L(s, '  use mide_win32');
  L(s, '  use mide_form_state');
  L(s, '  use mide_handlers');
  L(s, '  implicit none');
  { 사용되는 윈도우 클래스 (중복 제거) }
  SetLength(clsList, 0);
  for i := 0 to M.Count - 1 do
    if ClsIndex(clsList, ClassOf(M.Comps[i])) < 0 then
    begin
      SetLength(clsList, Length(clsList) + 1);
      clsList[High(clsList)] := ClassOf(M.Comps[i]);
    end;
  if HasKind(M, ckNumeric) and (ClsIndex(clsList, 'EDIT') < 0) then
  begin
    SetLength(clsList, Length(clsList) + 1);
    clsList[High(clsList)] := 'EDIT';   { NumericUpDown 버디 }
  end;
  for k := 0 to High(clsList) do
    s := s + F90Arr('cls_' + IntToStr(k), clsList[k]);
  libs := LibList(M);
  for k := 0 to High(libs) do
    s := s + F90Arr('lib_' + IntToStr(k), libs[k]);
  if NeedRich(M) then s := s + F90Arr('lib_RICHEDIT', 'riched20.dll');
  for i := 0 to M.Count - 1 do
    if HasFontProp(M.Comps[i]) then
      s := s + F90Arr('font_' + M.Comps[i].Name, FontFace(M.Comps[i]));
  s := s + F90Arr('cls_FORM', M.Name + 'Class');
  s := s + F90Arr('cap_FORM', M.Caption);
  for i := 0 to M.Count - 1 do
  begin
    s := s + F90Arr('cap_' + M.Comps[i].Name, Win32Caption(M.Comps[i]));
    if M.Comps[i].Kind in [ckListView, ckTabControl] then
    begin
      cols := SplitCommas(M.Comps[i].Caption);
      for j := 0 to High(cols) do
        if M.Comps[i].Kind = ckListView then
          s := s + F90Arr('col_' + M.Comps[i].Name + '_' + IntToStr(j + 1), cols[j])
        else
          s := s + F90Arr('tab_' + M.Comps[i].Name + '_' + IntToStr(j + 1), cols[j]);
    end;
    if M.Comps[i].Kind in [ckListBox, ckComboBox] then
    begin
      cols := SplitItems(M.Comps[i].Items);
      for j := 0 to High(cols) do
        s := s + F90Arr('item_' + M.Comps[i].Name + '_' + IntToStr(j + 1), cols[j]);
    end;
  end;
  L(s);
  L(s, 'contains');
  L(s);
  L(s, '  subroutine CreateControls(hParent)');
  L(s, '    type(c_ptr), intent(in) :: hParent');
  L(s, '    type(c_ptr) :: fnt, hi, hl');
  L(s, '    integer(c_intptr_t) :: r');
  L(s, '    fnt = GetStockObject(DEFAULT_GUI_FONT)');
  L(s, '    hi = GetModuleHandleW(c_null_ptr)');
  L(s, '    hl = c_null_ptr');
  for k := 0 to High(libs) do
    L(s, '    hl = LoadLibraryW(c_loc(lib_' + IntToStr(k) + '))');
  if NeedRich(M) then L(s, '    hl = LoadLibraryW(c_loc(lib_RICHEDIT))');
  for i := 0 to M.Count - 1 do
  begin
    c := M.Comps[i];
    ci := ClsIndex(clsList, ClassOf(c));
    if ExStyleOf(c) = '0' then exs := '0' else exs := '512';
    if c.Kind = ckNumeric then
    begin
      mx := ClampMax(c, MaxInt);
      ei := ClsIndex(clsList, 'EDIT');
      if GroupFlag(M, i) then sty := F90Int($50032080) else sty := F90Int($50012080);
      { 버디 Edit: WS_CHILD|WS_VISIBLE|WS_TABSTOP|ES_AUTOHSCROLL|ES_NUMBER (+WS_GROUP) }
      L(s, '    h' + c.Name + ' = CreateWindowExW(512_c_int, c_loc(cls_' + IntToStr(ei) + '), c_loc(cap_' +
        c.Name + '), &');
      L(s, '      ' + sty + ', ' + IntToStr(c.Left) + '_c_int, ' + IntToStr(c.Top) +
        '_c_int, ' + IntToStr(c.Width) + '_c_int, ' + IntToStr(CtlHeight(c)) + '_c_int, &');
      L(s, '      hParent, c_null_ptr, hi, c_null_ptr)');
      L(s, '    r = SendMessageW(h' + c.Name + ', WM_SETFONT, transfer(fnt, 0_c_intptr_t), 1_c_intptr_t)');
      L(s, '    h' + c.Name + 'UpDown = CreateWindowExW(0_c_int, c_loc(cls_' + IntToStr(ci) + '), c_loc(cap_' +
        c.Name + '), &');
      L(s, '      ' + F90Int(NumStyleM(M, i)) + ', ' + IntToStr(c.Left + c.Width - 16) + '_c_int, ' + IntToStr(c.Top) +
        '_c_int, 16_c_int, ' + IntToStr(CtlHeight(c)) + '_c_int, &');
      L(s, '      hParent, transfer(int(ID_' + c.Name + ', c_intptr_t), c_null_ptr), hi, c_null_ptr)');
      L(s, '    r = SendMessageW(h' + c.Name + 'UpDown, WM_SETFONT, transfer(fnt, 0_c_intptr_t), 1_c_intptr_t)');
      L(s, '    r = SendMessageW(h' + c.Name + 'UpDown, 1135_c_int, 0_c_intptr_t, ' + IntToStr(mx) + '_c_intptr_t)');   { UDM_SETRANGE32 }
      L(s, '    r = SendMessageW(h' + c.Name + 'UpDown, 1137_c_int, 0_c_intptr_t, ' +
        IntToStr(ClampVal(c, mx)) + '_c_intptr_t)');   { UDM_SETPOS32 }
    end
    else
    begin
      L(s, '    h' + c.Name + ' = CreateWindowExW(' + exs + '_c_int, c_loc(cls_' + IntToStr(ci) + '), c_loc(cap_' +
        c.Name + '), &');
      L(s, '      ' + F90Int(NumStyleM(M, i)) + ', ' + IntToStr(c.Left) + '_c_int, ' + IntToStr(c.Top) +
        '_c_int, ' + IntToStr(c.Width) + '_c_int, ' + IntToStr(CtlHeight(c)) + '_c_int, &');
      L(s, '      hParent, transfer(int(ID_' + c.Name + ', c_intptr_t), c_null_ptr), hi, c_null_ptr)');
      L(s, '    r = SendMessageW(h' + c.Name + ', WM_SETFONT, transfer(fnt, 0_c_intptr_t), 1_c_intptr_t)');
      im := InitMsgs(c);
      for k := 0 to High(im) do
        L(s, '    r = SendMessageW(h' + c.Name + ', ' + IntToStr(im[k].Msg) + '_c_int, ' + IntToStr(im[k].W) +
          '_c_intptr_t, ' + IntToStr(im[k].L) + '_c_intptr_t)');
      if c.Kind in [ckListView, ckTabControl] then
      begin
        cols := SplitCommas(c.Caption);
        for j := 0 to High(cols) do
          if c.Kind = ckListView then
            L(s, '    call MIDE_AddLvColumn(h' + c.Name + ', ' + IntToStr(j) + '_c_int, c_loc(col_' +
              c.Name + '_' + IntToStr(j + 1) + '))')
          else
            L(s, '    call MIDE_AddTab(h' + c.Name + ', ' + IntToStr(j) + '_c_int, c_loc(tab_' +
              c.Name + '_' + IntToStr(j + 1) + '))');
      end;
      if c.Kind in [ckListBox, ckComboBox] then
      begin
        cols := SplitItems(c.Items);
        for j := 0 to High(cols) do
          if c.Kind = ckListBox then
            L(s, '    r = SendMessageW(h' + c.Name + ', 384_c_int, 0_c_intptr_t, transfer(c_loc(item_' +
              c.Name + '_' + IntToStr(j + 1) + '), 0_c_intptr_t))')
          else
            L(s, '    r = SendMessageW(h' + c.Name + ', 323_c_int, 0_c_intptr_t, transfer(c_loc(item_' +
              c.Name + '_' + IntToStr(j + 1) + '), 0_c_intptr_t))');
      end;
    end;
    if HasFontProp(c) then
    begin
      if c.FontBold then wt := 700 else wt := 400;
      L(s, '    r = SendMessageW(h' + c.Name + ', WM_SETFONT, transfer(CreateFontA(' +
        IntToStr(-(FontPt(c) * 96 div 72)) + '_c_int, 0_c_int, 0_c_int, 0_c_int, ' + IntToStr(wt) +
        '_c_int, 0_c_int, 0_c_int, &');
      L(s, '      0_c_int, 1_c_int, 0_c_int, 0_c_int, 0_c_int, 0_c_int, c_loc(font_' + c.Name +
        ')), 0_c_intptr_t), 1_c_intptr_t)');
    end;
    if not c.Enabled then
    begin
      L(s, '    r = EnableWindow(h' + c.Name + ', 0_c_int)');
      if c.Kind = ckNumeric then L(s, '    r = EnableWindow(h' + c.Name + 'UpDown, 0_c_int)');
    end;
    if not c.Visible then
    begin
      L(s, '    r = ShowWindow(h' + c.Name + ', 0_c_int)');
      if c.Kind = ckNumeric then L(s, '    r = ShowWindow(h' + c.Name + 'UpDown, 0_c_int)');
    end;
  end;
  L(s, '  end subroutine CreateControls');
  L(s);
  L(s, '  subroutine DispatchCommand(id, nt)');
  L(s, '    integer(c_int), intent(in) :: id, nt');
  L(s, '    select case (id)');
  for i := 0 to M.Count - 1 do
  begin
    evs := EventsForKind(M.Comps[i].Kind);
    hh := '';
    for j := 0 to High(evs) do
      if (CompEventHandler(M.Comps[i], evs[j]) <> '') and Win32Notify(M.Comps[i].Kind, evs[j], code) then
        hh := hh + '      if (nt == ' + IntToStr(code) + ') call ' +
          CompEventHandler(M.Comps[i], evs[j]) + '()' + #10;
    if hh <> '' then
    begin
      L(s, '    case (ID_' + M.Comps[i].Name + ')');
      s := s + hh;
    end;
  end;
  L(s, '    case default');
  L(s, '      continue');
  L(s, '    end select');
  L(s, '  end subroutine DispatchCommand');
  L(s);
  L(s, '  function FormWndProc(hwnd, msg, wp, lp) bind(C, name=''MIDE_FormWndProc'') result(res)');
  L(s, '    !GCC$ ATTRIBUTES STDCALL :: FormWndProc');
  L(s, '    type(c_ptr), value :: hwnd');
  L(s, '    integer(c_int), value :: msg');
  L(s, '    integer(c_intptr_t), value :: wp, lp');
  L(s, '    integer(c_intptr_t) :: res');
  L(s, '    integer(c_int) :: id, nt');
  L(s, '    type(NMHDR_T), pointer :: nmh');
  L(s, '    res = 0');
  L(s, '    select case (msg)');
  L(s, '    case (WM_CREATE)');
  L(s, '      hForm = hwnd');
  L(s, '      call CreateControls(hwnd)');
  if EventHandlerOf(M.FormEvents, 'Load') <> '' then
    L(s, '      call ' + EventHandlerOf(M.FormEvents, 'Load') + '()');
  L(s, '      return');
  L(s, '    case (WM_COMMAND)');
  L(s, '      id = int(iand(wp, 65535_c_intptr_t), c_int)');
  L(s, '      nt = int(iand(ishft(wp, -16), 65535_c_intptr_t), c_int)');
  L(s, '      call DispatchCommand(id, nt)');
  L(s, '      return');
  L(s, '    case (WM_NOTIFY)');
  L(s, '      call c_f_pointer(transfer(lp, c_null_ptr), nmh)');
  L(s, '      call DispatchCommand(int(nmh%idFrom, c_int), nmh%code)');
  L(s, '      return');
  L(s, '    case (WM_HSCROLL)');
  L(s, '      call DispatchCommand(GetDlgCtrlID(transfer(lp, c_null_ptr)), 1000_c_int)');
  L(s, '      return');
  if EventHandlerOf(M.FormEvents, 'Closing') <> '' then
  begin
    L(s, '    case (16)');   { WM_CLOSE }
    L(s, '      call ' + EventHandlerOf(M.FormEvents, 'Closing') + '()');
  end;
  L(s, '    case (WM_DESTROY)');
  L(s, '      call PostQuitMessage(0_c_int)');
  L(s, '      return');
  L(s, '    end select');
  L(s, '    res = DefWindowProcW(hwnd, msg, wp, lp)');
  L(s, '  end function FormWndProc');
  L(s);
  L(s, '  subroutine RunForm()');
  L(s, '    type(WNDCLASSW) :: wc');
  L(s, '    type(MSGT) :: m');
  L(s, '    type(RECT) :: rc');
  L(s, '    type(c_ptr) :: hi');
  L(s, '    integer(c_int16_t) :: atom');
  L(s, '    integer(c_int) :: ok');
  L(s, '    integer(c_intptr_t) :: dr');
  L(s, '    hi = GetModuleHandleW(c_null_ptr)');
  if NeedCC(M) then L(s, '    call InitCommonControls()');
  L(s, '    wc%style = 0');
  L(s, '    wc%lpfnWndProc = c_funloc(FormWndProc)');
  L(s, '    wc%cbClsExtra = 0');
  L(s, '    wc%cbWndExtra = 0');
  L(s, '    wc%hInstance = hi');
  L(s, '    wc%hIcon = LoadIconW(hi, transfer(int(1, c_intptr_t), c_null_ptr))');
  L(s, '    wc%hCursor = LoadCursorW(c_null_ptr, transfer(int(IDC_ARROW, c_intptr_t), c_null_ptr))');
  L(s, '    wc%hbrBackground = transfer(int(COLOR_BTNFACE + 1, c_intptr_t), c_null_ptr)');
  L(s, '    wc%lpszMenuName = c_null_ptr');
  L(s, '    wc%lpszClassName = c_loc(cls_FORM)');
  L(s, '    atom = RegisterClassW(wc)');
  L(s, '    rc%left = 0');
  L(s, '    rc%top = 0');
  L(s, '    rc%right = ' + IntToStr(M.Width));
  L(s, '    rc%bottom = ' + IntToStr(M.Height));
  L(s, '    ok = AdjustWindowRect(rc, WS_OVERLAPPEDWINDOW, 0_c_int)');
  L(s, '    hForm = CreateWindowExW(0_c_int, c_loc(cls_FORM), c_loc(cap_FORM), WS_OVERLAPPEDWINDOW, &');
  L(s, '      CW_USEDEFAULT, CW_USEDEFAULT, rc%right - rc%left, rc%bottom - rc%top, &');
  L(s, '      c_null_ptr, c_null_ptr, hi, c_null_ptr)');
  L(s, '    ok = ShowWindow(hForm, SW_SHOWNORMAL)');
  L(s, '    ok = UpdateWindow(hForm)');
  L(s, '    do while (GetMessageW(m, c_null_ptr, 0_c_int, 0_c_int) > 0)');
  L(s, '      ok = TranslateMessage(m)');
  L(s, '      dr = DispatchMessageW(m)');
  L(s, '    end do');
  L(s, '  end subroutine RunForm');
  L(s, 'end module mide_runtime');
  L(s);
  L(s, 'program ' + M.Name);
  L(s, '  use mide_runtime');
  L(s, '  implicit none');
  L(s, '  call RunForm()');
  L(s, 'end program ' + M.Name);
  L(s, '! ' + TOK_TE);
  Result := s;
end;

function F90Stub(const Handler: UnicodeString): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, '  subroutine ' + Handler + '()');
  L(s, '    ');
  L(s, '  end subroutine ' + Handler);
  Result := s;
end;

function F90Skeleton(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, '! MIDE:FLAGS=-mwindows');
  L(s, '! 자유 형식(free-form) Fortran 입니다. 확장자는 .f90 이어야 합니다.');
  L(s);
  s := s + F90Head(M);
  L(s);
  L(s, '! ===== 이벤트 핸들러 / 사용자 코드 =====');
  L(s, 'module mide_handlers');
  L(s, '  use, intrinsic :: iso_c_binding');
  L(s, '  use mide_win32');
  L(s, '  use mide_form_state');
  L(s, '  implicit none');
  L(s, 'contains');
  L(s);
  L(s, '  ! ' + TOK_ST + ' - 새 이벤트 핸들러는 이 줄 위에 자동으로 추가됩니다.');
  L(s, 'end module mide_handlers');
  L(s);
  s := s + F90Tail(M);
  Result := s;
end;

{ ---------------------------------------------------------------- Java (Swing) }

function JavaHead(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
  i, j, mx, r, g, b: Integer;
  c: TComp;
  n, h, ln, hh: UnicodeString;
  evs: TWideArray;
  cols: TStrArr;
  adds: array of UnicodeString;
  procedure PushAdd(const E: UnicodeString);
  begin
    SetLength(adds, Length(adds) + 1);
    adds[High(adds)] := E;
  end;
  function Act(const Handler: UnicodeString): UnicodeString;
  begin
    Result := 'new ActionListener() { public void actionPerformed(ActionEvent e) { ' + Handler + '(); } }';
  end;
  function Run(const Handler: UnicodeString): UnicodeString;
  begin
    Result := 'new Runnable() { public void run() { ' + Handler + '(); } }';
  end;
begin
  s := '';
  L(s, '// ' + TOK_HB + ' - ' + AUTO_MSG);
  L(s, 'public class ' + M.Name + ' extends JFrame {');
  for i := 0 to M.Count - 1 do
  begin
    c := M.Comps[i];
    case c.Kind of
      ckButton: L(s, '    JButton ' + c.Name + ';');
      ckLabel: L(s, '    JLabel ' + c.Name + ';');
      ckEdit: L(s, '    JTextField ' + c.Name + ';');
      ckMemo:
        begin
          L(s, '    JTextArea ' + c.Name + ';');
          L(s, '    JScrollPane ' + c.Name + '_sp;');
        end;
      ckCheckBox: L(s, '    JCheckBox ' + c.Name + ';');
      ckListBox:
        begin
          L(s, '    JList<String> ' + c.Name + ';');
          L(s, '    JScrollPane ' + c.Name + '_sp;');
        end;
      ckComboBox: L(s, '    JComboBox<String> ' + c.Name + ';');
      ckGroupBox, ckPanel: L(s, '    JPanel ' + c.Name + ';');
      ckRadioButton:
        begin
          if GroupFlag(M, i) then
            L(s, '    ButtonGroup bg' + IntToStr(RadioGroupNo(M, i)) + ' = new ButtonGroup();');
          L(s, '    JRadioButton ' + c.Name + ';');
        end;
      ckProgressBar: L(s, '    JProgressBar ' + c.Name + ';');
      ckTrackBar: L(s, '    JSlider ' + c.Name + ';');
      ckTreeView:
        begin
          L(s, '    JTree ' + c.Name + ';');
          L(s, '    JScrollPane ' + c.Name + '_sp;');
        end;
      ckListView:
        begin
          L(s, '    JTable ' + c.Name + ';');
          L(s, '    JScrollPane ' + c.Name + '_sp;');
        end;
      ckTabControl:
        begin
          L(s, '    JTabbedPane ' + c.Name + ';');
          cols := SplitCommas(c.Caption);
          for j := 0 to High(cols) do
            L(s, '    JPanel ' + c.Name + '_tab' + IntToStr(j + 1) + ';');
        end;
      ckDateTime, ckNumeric: L(s, '    JSpinner ' + c.Name + ';');
      ckRichText:
        begin
          L(s, '    JTextPane ' + c.Name + ';');
          L(s, '    JScrollPane ' + c.Name + '_sp;');
        end;
      ckDataGridView, ckPictureBox, ckMaskedTextBox, ckCheckedListBox, ckLinkLabel, ckMonthCalendar:
        L(s, '    JPanel ' + c.Name + ';');   { .NET 전용: KindSupported 에서 차단됨 }
      ckCustom:
        if c.WinClass <> '' then L(s, '    ' + c.WinClass + ' ' + c.Name + ';')
        else L(s, '    JPanel ' + c.Name + ';');
    end;
  end;
  L(s);
  L(s, '    private static DocumentListener changeListener(final Runnable r) {');
  L(s, '        return new DocumentListener() {');
  L(s, '            public void insertUpdate(DocumentEvent e) { r.run(); }');
  L(s, '            public void removeUpdate(DocumentEvent e) { r.run(); }');
  L(s, '            public void changedUpdate(DocumentEvent e) { r.run(); }');
  L(s, '        };');
  L(s, '    }');
  L(s);
  L(s, '    private static void mideLimit(javax.swing.text.JTextComponent tc, final int max) {');
  L(s, '        ((javax.swing.text.AbstractDocument) tc.getDocument()).setDocumentFilter(');
  L(s, '            new javax.swing.text.DocumentFilter() {');
  L(s, '                public void insertString(FilterBypass fb, int off, String str,');
  L(s, '                        javax.swing.text.AttributeSet a)');
  L(s, '                        throws javax.swing.text.BadLocationException {');
  L(s, '                    if (str == null || fb.getDocument().getLength() + str.length() <= max)');
  L(s, '                        super.insertString(fb, off, str, a);');
  L(s, '                }');
  L(s, '                public void replace(FilterBypass fb, int off, int len, String str,');
  L(s, '                        javax.swing.text.AttributeSet a)');
  L(s, '                        throws javax.swing.text.BadLocationException {');
  L(s, '                    if (str == null || fb.getDocument().getLength() - len + str.length() <= max)');
  L(s, '                        super.replace(fb, off, len, str, a);');
  L(s, '                }');
  L(s, '            });');
  L(s, '    }');
  L(s);
  L(s, '    public ' + M.Name + '() {');
  L(s, '        super(' + JStr(M.Caption) + ');');
  L(s, '        setDefaultCloseOperation(JFrame.EXIT_ON_CLOSE);');
  L(s, '        try {');
  L(s, '            java.net.URL iconUrl = getClass().getResource("/app.png");');
  L(s, '            ImageIcon appIcon = (iconUrl != null) ? new ImageIcon(iconUrl) : new ImageIcon("app.png");');
  L(s, '            if (appIcon.getIconWidth() > 0) setIconImage(appIcon.getImage());');
  L(s, '        } catch (Exception ex) { }');
  L(s, '        setLayout(null);');
  L(s, '        getContentPane().setPreferredSize(new Dimension(' + IntToStr(M.Width) + ', ' + IntToStr(M.Height) + '));');
  for i := 0 to M.Count - 1 do
  begin
    c := M.Comps[i];
    n := c.Name;
    h := c.Handler;
    L(s);
    case c.Kind of
      ckButton:
        begin
          L(s, '        ' + n + ' = new JButton(' + JStr(c.Caption) + ');');
          if h <> '' then L(s, '        ' + n + '.addActionListener(' + Act(h) + ');');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckLabel:
        begin
          L(s, '        ' + n + ' = new JLabel(' + JStr(c.Caption) + ');');
          if h <> '' then
            L(s, '        ' + n + '.addMouseListener(new MouseAdapter() { public void mouseClicked(MouseEvent e) { ' + h + '(); } });');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckEdit:
        begin
          L(s, '        ' + n + ' = new JTextField(' + JStr(c.Caption) + ');');
          if h <> '' then L(s, '        ' + n + '.getDocument().addDocumentListener(changeListener(' + Run(h) + '));');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckMemo:
        begin
          L(s, '        ' + n + ' = new JTextArea(' + JStr(c.Caption) + ');');
          if h <> '' then L(s, '        ' + n + '.getDocument().addDocumentListener(changeListener(' + Run(h) + '));');
          L(s, '        ' + n + '_sp = new JScrollPane(' + n + ');');
          L(s, '        ' + n + '_sp.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n + '_sp');
        end;
      ckCheckBox:
        begin
          if c.Checked then
            L(s, '        ' + n + ' = new JCheckBox(' + JStr(c.Caption) + ', true);')
          else
            L(s, '        ' + n + ' = new JCheckBox(' + JStr(c.Caption) + ', false);');
          { CheckedChanged: 클릭이 아니라 상태 변경(ItemListener)이라 setSelected 로 바꿔도 불린다 }
          if h <> '' then
            L(s, '        ' + n + '.addItemListener(new ItemListener() { public void itemStateChanged(ItemEvent e) { ' + h + '(); } });');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckListBox:
        begin
          L(s, '        ' + n + ' = new JList<String>(new DefaultListModel<String>());');
          if h <> '' then
            L(s, '        ' + n + '.addListSelectionListener(new ListSelectionListener() { public void valueChanged(ListSelectionEvent e) { if (!e.getValueIsAdjusting()) ' + h + '(); } });');
          L(s, '        ' + n + '_sp = new JScrollPane(' + n + ');');
          L(s, '        ' + n + '_sp.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n + '_sp');
        end;
      ckComboBox:
        begin
          L(s, '        ' + n + ' = new JComboBox<String>();');
          L(s, '        ' + n + '.setEditable(true);');
          L(s, '        ' + n + '.setSelectedItem(' + JStr(c.Caption) + ');');
          if h <> '' then L(s, '        ' + n + '.addActionListener(' + Act(h) + ');');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckRadioButton:
        begin
          if c.Checked then L(s, '        ' + n + ' = new JRadioButton(' + JStr(c.Caption) + ', true);')
          else L(s, '        ' + n + ' = new JRadioButton(' + JStr(c.Caption) + ', false);');
          L(s, '        bg' + IntToStr(RadioGroupNo(M, i)) + '.add(' + n + ');');
          if h <> '' then
            L(s, '        ' + n + '.addItemListener(new ItemListener() { public void itemStateChanged(ItemEvent e) { ' + h + '(); } });');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckProgressBar:
        begin
          mx := ClampMax(c, MaxInt);
          L(s, '        ' + n + ' = new JProgressBar(0, ' + IntToStr(mx) + ');');
          L(s, '        ' + n + '.setValue(' + IntToStr(ClampVal(c, mx)) + ');');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckTrackBar:
        begin
          mx := ClampMax(c, MaxInt);
          L(s, '        ' + n + ' = new JSlider(0, ' + IntToStr(mx) + ', ' + IntToStr(ClampVal(c, mx)) + ');');
          if h <> '' then
            L(s, '        ' + n + '.addChangeListener(new ChangeListener() { public void stateChanged(ChangeEvent e) { ' + h + '(); } });');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckTreeView:
        begin
          L(s, '        ' + n + ' = new JTree(new javax.swing.tree.DefaultMutableTreeNode("root"));');
          if h <> '' then
            L(s, '        ' + n + '.addTreeSelectionListener(new TreeSelectionListener() { public void valueChanged(TreeSelectionEvent e) { ' + h + '(); } });');
          L(s, '        ' + n + '_sp = new JScrollPane(' + n + ');');
          L(s, '        ' + n + '_sp.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n + '_sp');
        end;
      ckListView:
        begin
          cols := SplitCommas(c.Caption);
          ln := '';
          for j := 0 to High(cols) do
          begin
            if j > 0 then ln := ln + ', ';
            ln := ln + JStr(cols[j]);
          end;
          L(s, '        ' + n + ' = new JTable(new javax.swing.table.DefaultTableModel(new Object[] { ' + ln + ' }, 0));');
          if h <> '' then
            L(s, '        ' + n + '.getSelectionModel().addListSelectionListener(new ListSelectionListener() { public void valueChanged(ListSelectionEvent e) { if (!e.getValueIsAdjusting()) ' + h + '(); } });');
          L(s, '        ' + n + '_sp = new JScrollPane(' + n + ');');
          L(s, '        ' + n + '_sp.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n + '_sp');
        end;
      ckTabControl:
        begin
          cols := SplitCommas(c.Caption);
          L(s, '        ' + n + ' = new JTabbedPane();');
          for j := 0 to High(cols) do
          begin
            L(s, '        ' + n + '_tab' + IntToStr(j + 1) + ' = new JPanel(null);');
            L(s, '        ' + n + '.addTab(' + JStr(cols[j]) + ', ' + n + '_tab' + IntToStr(j + 1) + ');');
          end;
          if h <> '' then
            L(s, '        ' + n + '.addChangeListener(new ChangeListener() { public void stateChanged(ChangeEvent e) { ' + h + '(); } });');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckDateTime:
        begin
          L(s, '        ' + n + ' = new JSpinner(new SpinnerDateModel());');
          L(s, '        ' + n + '.setEditor(new JSpinner.DateEditor(' + n + ', "yyyy-MM-dd"));');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckNumeric:
        begin
          mx := ClampMax(c, MaxInt);
          L(s, '        ' + n + ' = new JSpinner(new SpinnerNumberModel(' + IntToStr(ClampVal(c, mx)) + ', 0, ' +
            IntToStr(mx) + ', 1));');
          if h <> '' then
            L(s, '        ' + n + '.addChangeListener(new ChangeListener() { public void stateChanged(ChangeEvent e) { ' + h + '(); } });');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckRichText:
        begin
          L(s, '        ' + n + ' = new JTextPane();');
          L(s, '        ' + n + '.setText(' + JStr(c.Caption) + ');');
          if h <> '' then L(s, '        ' + n + '.getDocument().addDocumentListener(changeListener(' + Run(h) + '));');
          L(s, '        ' + n + '_sp = new JScrollPane(' + n + ');');
          L(s, '        ' + n + '_sp.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n + '_sp');
        end;
      ckCustom:
        begin
          if c.WinClass <> '' then L(s, '        ' + n + ' = new ' + c.WinClass + '();')
          else L(s, '        ' + n + ' = new JPanel();');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckDataGridView, ckPictureBox, ckMaskedTextBox, ckCheckedListBox, ckLinkLabel, ckMonthCalendar:
        begin
          L(s, '        ' + n + ' = new JPanel(null);');   { .NET 전용: KindSupported 에서 차단됨 }
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
      ckGroupBox, ckPanel:
        begin
          L(s, '        ' + n + ' = new JPanel(null);');
          if c.Kind = ckGroupBox then
            L(s, '        ' + n + '.setBorder(BorderFactory.createTitledBorder(' + JStr(c.Caption) + '));')
          else
            L(s, '        ' + n + '.setBorder(BorderFactory.createEtchedBorder());');
          L(s, '        ' + n + '.setBounds(' + IntToStr(c.Left) + ', ' + IntToStr(c.Top) + ', ' +
            IntToStr(c.Width) + ', ' + IntToStr(c.Height) + ');');
          PushAdd(n);
        end;
    end;
    if c.Kind in [ckListBox, ckComboBox] then
    begin
      cols := SplitItems(c.Items);
      for j := 0 to High(cols) do
        if c.Kind = ckListBox then
          L(s, '        ((DefaultListModel<String>) ' + n + '.getModel()).addElement(' + JStr(cols[j]) + ');')
        else
          L(s, '        ' + n + '.addItem(' + JStr(cols[j]) + ');');
      if (c.Kind = ckComboBox) and (c.Caption <> '') then
        L(s, '        ' + n + '.setSelectedItem(' + JStr(c.Caption) + ');');
    end;
    if ColorRGB(c.ForeColor, r, g, b) then
      L(s, '        ' + n + '.setForeground(new Color(' + IntToStr(r) + ', ' + IntToStr(g) + ', ' + IntToStr(b) + '));');
    if ColorRGB(c.BackColor, r, g, b) then
    begin
      L(s, '        ' + n + '.setBackground(new Color(' + IntToStr(r) + ', ' + IntToStr(g) + ', ' + IntToStr(b) + '));');
      if c.Kind = ckLabel then L(s, '        ' + n + '.setOpaque(true);');
    end;
    if HasFontProp(c) then
    begin
      if c.FontBold then hh := 'Font.BOLD' else hh := 'Font.PLAIN';
      L(s, '        try { ' + n + '.setFont(new Font(' + JStr(FontFace(c)) + ', ' + hh + ', ' +
        IntToStr(FontPt(c)) + ')); } catch (Exception ex) { }');
    end;
    if PropSupported(M.Backend, c.Kind, 'TextAlign') and (c.TextAlign <> 0) and
      (c.Kind in [ckButton, ckLabel, ckEdit, ckCheckBox, ckRadioButton]) then
    begin
      if c.TextAlign = 1 then hh := 'SwingConstants.CENTER' else hh := 'SwingConstants.RIGHT';
      L(s, '        ' + n + '.setHorizontalAlignment(' + hh + ');');
    end;
    if c.ReadOnly and (c.Kind in [ckEdit, ckMemo, ckRichText, ckComboBox]) then
      L(s, '        ' + n + '.setEditable(false);');
    if (c.MaxLength > 0) and (c.Kind in [ckEdit, ckMemo, ckRichText]) then
      L(s, '        mideLimit(' + n + ', ' + IntToStr(c.MaxLength) + ');');
    if not c.TabStop then
      L(s, '        ' + n + '.setFocusable(false);');
    { 추가 이벤트 연결 }
    evs := EventsForKind(c.Kind);
    for j := 0 to High(evs) do
    begin
      hh := CompEventHandler(c, evs[j]);
      if (hh = '') or (evs[j] = KindPrimaryEvent(c.Kind)) then Continue;
      if evs[j] = 'Click' then
        L(s, '        ' + n + '.addMouseListener(new MouseAdapter() { public void mouseClicked(MouseEvent e) { if (e.getClickCount() == 1) ' + hh + '(); } });')
      else if evs[j] = 'DoubleClick' then
        L(s, '        ' + n + '.addMouseListener(new MouseAdapter() { public void mouseClicked(MouseEvent e) { if (e.getClickCount() == 2) ' + hh + '(); } });')
      else if evs[j] = 'MouseEnter' then
        L(s, '        ' + n + '.addMouseListener(new MouseAdapter() { public void mouseEntered(MouseEvent e) { ' + hh + '(); } });')
      else if evs[j] = 'MouseLeave' then
        L(s, '        ' + n + '.addMouseListener(new MouseAdapter() { public void mouseExited(MouseEvent e) { ' + hh + '(); } });')
      else if evs[j] = 'KeyDown' then
        L(s, '        ' + n + '.addKeyListener(new KeyAdapter() { public void keyPressed(KeyEvent e) { ' + hh + '(); } });')
      else if evs[j] = 'KeyPress' then
        L(s, '        ' + n + '.addKeyListener(new KeyAdapter() { public void keyTyped(KeyEvent e) { ' + hh + '(); } });')
      else if evs[j] = 'GotFocus' then
        L(s, '        ' + n + '.addFocusListener(new FocusAdapter() { public void focusGained(FocusEvent e) { ' + hh + '(); } });')
      else if evs[j] = 'LostFocus' then
        L(s, '        ' + n + '.addFocusListener(new FocusAdapter() { public void focusLost(FocusEvent e) { ' + hh + '(); } });')
      else if evs[j] = 'TextChanged' then
      begin
        if c.Kind in [ckEdit, ckMemo, ckRichText] then
          L(s, '        ' + n + '.getDocument().addDocumentListener(changeListener(' + Run(hh) + '));')
        else if c.Kind = ckComboBox then
          L(s, '        ' + n + '.addActionListener(' + Act(hh) + ');');
      end
      else if evs[j] = 'SelectedIndexChanged' then
      begin
        case c.Kind of
          ckListBox:
            L(s, '        ' + n + '.addListSelectionListener(new ListSelectionListener() { public void valueChanged(ListSelectionEvent e) { if (!e.getValueIsAdjusting()) ' + hh + '(); } });');
          ckListView:
            L(s, '        ' + n + '.getSelectionModel().addListSelectionListener(new ListSelectionListener() { public void valueChanged(ListSelectionEvent e) { if (!e.getValueIsAdjusting()) ' + hh + '(); } });');
          ckComboBox:
            L(s, '        ' + n + '.addActionListener(' + Act(hh) + ');');
          ckTreeView:
            L(s, '        ' + n + '.addTreeSelectionListener(new TreeSelectionListener() { public void valueChanged(TreeSelectionEvent e) { ' + hh + '(); } });');
          ckTabControl:
            L(s, '        ' + n + '.addChangeListener(new ChangeListener() { public void stateChanged(ChangeEvent e) { ' + hh + '(); } });');
        end;
      end
      else if evs[j] = 'ValueChanged' then
        L(s, '        ' + n + '.addChangeListener(new ChangeListener() { public void stateChanged(ChangeEvent e) { ' + hh + '(); } });')
      else if evs[j] = 'CheckedChanged' then
        L(s, '        ' + n + '.addItemListener(new ItemListener() { public void itemStateChanged(ItemEvent e) { ' + hh + '(); } });');
    end;
    if not c.Enabled then
    begin
      L(s, '        ' + n + '.setEnabled(false);');
      if c.Kind in [ckMemo, ckListBox, ckTreeView, ckListView, ckRichText] then
        L(s, '        ' + n + '_sp.setEnabled(false);');
    end;
    if not c.Visible then
    begin
      if c.Kind in [ckMemo, ckListBox, ckTreeView, ckListView, ckRichText] then
        L(s, '        ' + n + '_sp.setVisible(false);')
      else
        L(s, '        ' + n + '.setVisible(false);');
    end;
  end;
  L(s);
  { Swing 은 먼저 add 한 것이 위에 그려지므로, 모델의 뒤(위) 항목부터 거꾸로 add 한다 }
  for i := High(adds) downto 0 do
    L(s, '        add(' + adds[i] + ');');
  L(s);
  if (EventHandlerOf(M.FormEvents, 'Load') <> '') or (EventHandlerOf(M.FormEvents, 'Closing') <> '') then
  begin
    L(s, '        addWindowListener(new WindowAdapter() {');
    if EventHandlerOf(M.FormEvents, 'Load') <> '' then
      L(s, '            public void windowOpened(WindowEvent e) { ' + EventHandlerOf(M.FormEvents, 'Load') + '(); }');
    if EventHandlerOf(M.FormEvents, 'Closing') <> '' then
      L(s, '            public void windowClosing(WindowEvent e) { ' + EventHandlerOf(M.FormEvents, 'Closing') + '(); }');
    L(s, '        });');
  end;
  L(s, '        pack();');
  L(s, '        setLocationRelativeTo(null);');
  L(s, '    }');
  L(s, '// ' + TOK_HE);
  Result := s;
end;

function JavaStub(const Handler: UnicodeString): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, '    void ' + Handler + '() {');
  L(s, '        ');
  L(s, '    }');
  Result := s;
end;

function JavaSkeleton(M: TFormModel): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  L(s, '// MIDE:GUI=1');
  L(s, 'import javax.swing.*;');
  L(s, 'import javax.swing.event.*;');
  L(s, 'import java.awt.*;');
  L(s, 'import java.awt.event.*;');
  L(s);
  s := s + JavaHead(M);
  L(s);
  L(s, '    // ===== 이벤트 핸들러 / 사용자 코드 =====');
  L(s);
  L(s, '// ' + TOK_TB);
  L(s, '    public static void main(String[] args) {');
  L(s, '        SwingUtilities.invokeLater(new Runnable() { public void run() { new ' + M.Name + '().setVisible(true); } });');
  L(s, '    }');
  L(s, '}');
  L(s, '// ' + TOK_TE);
  Result := s;
end;

{ ---------------------------------------------------------------- .NET WinForms (C# / VB.NET) }

function NetType(const C: TComp): UnicodeString;
begin
  case C.Kind of
    ckButton: Result := 'Button';
    ckLabel: Result := 'Label';
    ckEdit, ckMemo: Result := 'TextBox';
    ckCheckBox: Result := 'CheckBox';
    ckListBox: Result := 'ListBox';
    ckComboBox: Result := 'ComboBox';
    ckGroupBox: Result := 'GroupBox';
    ckPanel: Result := 'Panel';
    ckRadioButton: Result := 'RadioButton';
    ckProgressBar: Result := 'ProgressBar';
    ckTrackBar: Result := 'TrackBar';
    ckTreeView: Result := 'TreeView';
    ckListView: Result := 'ListView';
    ckTabControl: Result := 'TabControl';
    ckDateTime: Result := 'DateTimePicker';
    ckNumeric: Result := 'NumericUpDown';
    ckRichText: Result := 'RichTextBox';
    ckDataGridView: Result := 'DataGridView';
    ckPictureBox: Result := 'PictureBox';
    ckMaskedTextBox: Result := 'MaskedTextBox';
    ckCheckedListBox: Result := 'CheckedListBox';
    ckLinkLabel: Result := 'LinkLabel';
    ckMonthCalendar: Result := 'MonthCalendar';
    ckCustom:
      if C.WinClass <> '' then Result := C.WinClass else Result := 'Panel';
  else
    Result := 'Control';
  end;
end;

function NetEvent(K: TCompKind): UnicodeString;
begin
  case K of
    ckEdit, ckMemo, ckRichText: Result := 'TextChanged';
    ckListBox, ckComboBox, ckListView, ckTabControl, ckCheckedListBox:
      Result := 'SelectedIndexChanged';
    ckTrackBar, ckNumeric: Result := 'ValueChanged';
    ckCheckBox, ckRadioButton: Result := 'CheckedChanged';
    ckTreeView: Result := 'AfterSelect';
    ckDataGridView: Result := 'SelectionChanged';
    ckMaskedTextBox: Result := 'TextChanged';
    ckLinkLabel: Result := 'LinkClicked';
    ckMonthCalendar: Result := 'DateChanged';
    ckPictureBox: Result := 'Click';
  else
    Result := 'Click';
  end;
end;

{ 표준 이벤트 이름 -> WinForms 이벤트 이름 }
function NetEventName(K: TCompKind; const Ev: UnicodeString): UnicodeString;
begin
  if Ev = KindPrimaryEvent(K) then Exit(NetEvent(K));
  if Ev = 'GotFocus' then Result := 'Enter'
  else if Ev = 'LostFocus' then Result := 'Leave'
  else if (Ev = 'SelectedIndexChanged') and (K = ckDataGridView) then Result := 'SelectionChanged'
  else Result := Ev;   { ItemCheck 등 표준 이름이 곧 WinForms 이벤트 이름 }
end;

{ 틀(GroupBox/Panel) 안에 완전히 들어오는 컴포넌트는 그 틀의 자식으로 만든다 (가장 작은 틀 우선) }
function NetParent(M: TFormModel; I: Integer): Integer;
var
  j, best: Integer;
  a, bestA: Int64;
  c, f: TComp;
begin
  Result := -1;
  c := M.Comps[I];
  best := -1;
  bestA := 0;
  for j := 0 to I - 1 do
  begin
    f := M.Comps[j];
    if not KindIsFrame(f.Kind) then Continue;
    if (c.Left >= f.Left) and (c.Top >= f.Top) and (c.Left + c.Width <= f.Left + f.Width) and
      (c.Top + c.Height <= f.Top + f.Height) then
    begin
      a := Int64(f.Width) * f.Height;
      if (best < 0) or (a < bestA) then
      begin
        best := j;
        bestA := a;
      end;
    end;
  end;
  Result := best;
end;

function NetStr(const S: UnicodeString; VB: Boolean): UnicodeString;
var
  t, lit, r: UnicodeString;
  i, c: Integer;
  procedure Flush;
  begin
    if lit <> '' then
    begin
      if r <> '' then r := r + ' & ';
      r := r + '"' + lit + '"';
      lit := '';
    end;
  end;
begin
  t := OneLine(S);
  if not VB then
  begin
    r := '';
    for i := 1 to Length(t) do
    begin
      c := Ord(t[i]);
      if (c >= 32) and (c < 127) then
      begin
        if c = 34 then r := r + '\"'
        else if c = 92 then r := r + '\\'
        else r := r + t[i];
      end
      else
        r := r + '\u' + IntToHex(c, 4);
    end;
    Exit('"' + r + '"');
  end;
  lit := '';
  r := '';
  for i := 1 to Length(t) do
  begin
    c := Ord(t[i]);
    if (c >= 32) and (c < 127) then
    begin
      if c = 34 then lit := lit + '""' else lit := lit + t[i];
    end
    else
    begin
      Flush;
      if r <> '' then r := r + ' & ';
      r := r + 'ChrW(&H' + IntToHex(c, 4) + ')';
    end;
  end;
  Flush;
  if r = '' then r := '""';
  Result := r;
end;

function NetRefs(M: TFormModel): UnicodeString;
var
  libs: TStrArr;
  i: Integer;
begin
  Result := '';
  libs := LibList(M);
  for i := 0 to High(libs) do
  begin
    if Result <> '' then Result := Result + ' ';
    Result := Result + '/r:"' + libs[i] + '"';
  end;
end;

function NetHead(M: TFormModel; VB: Boolean): UnicodeString;
var
  s, n, par, bs, rf, hh: UnicodeString;
  i, j, p, ox, oy, r, g, b: Integer;
  evs: TWideArray;
  c: TComp;
  cols: TStrArr;
  cmt: UnicodeString;
  parents: array of Integer;

  procedure St(const T: UnicodeString);
  begin
    if VB then L(s, '        ' + T) else L(s, '        ' + T + ';');
  end;
  function BoolS(B: Boolean): UnicodeString;
  begin
    if B then
    begin
      if VB then Result := 'True' else Result := 'true';
    end
    else
    begin
      if VB then Result := 'False' else Result := 'false';
    end;
  end;
begin
  s := '';
  if VB then cmt := '''' else cmt := '//';
  SetLength(parents, M.Count);
  for i := 0 to M.Count - 1 do
    parents[i] := NetParent(M, i);
  L(s, cmt + ' ' + TOK_HB + ' - ' + AUTO_MSG);
  rf := NetRefs(M);
  if rf <> '' then L(s, cmt + ' MIDE:AUTOFLAGS=' + rf);
  if VB then
  begin
    L(s, 'Public Class ' + M.Name);
    L(s, '    Inherits Form');
    L(s);
    for i := 0 to M.Count - 1 do
      L(s, '    Friend ' + M.Comps[i].Name + ' As ' + NetType(M.Comps[i]));
    for i := 0 to M.Count - 1 do
      if M.Comps[i].Kind = ckTabControl then
      begin
        cols := SplitCommas(M.Comps[i].Caption);
        for j := 0 to High(cols) do
          L(s, '    Friend ' + M.Comps[i].Name + '_tab' + IntToStr(j + 1) + ' As TabPage');
      end;
    L(s);
    L(s, '    Public Sub New()');
    St('Me.Text = ' + NetStr(M.Caption, True));
    St('Me.ClientSize = New Size(' + IntToStr(M.Width) + ', ' + IntToStr(M.Height) + ')');
    St('Me.StartPosition = FormStartPosition.CenterScreen');
    L(s, '        Try');
    L(s, '            Me.Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath)');
    L(s, '        Catch');
    L(s, '        End Try');
  end
  else
  begin
    L(s, 'public class ' + M.Name + ' : Form');
    L(s, '{');
    for i := 0 to M.Count - 1 do
      L(s, '    ' + NetType(M.Comps[i]) + ' ' + M.Comps[i].Name + ';');
    for i := 0 to M.Count - 1 do
      if M.Comps[i].Kind = ckTabControl then
      begin
        cols := SplitCommas(M.Comps[i].Caption);
        for j := 0 to High(cols) do
          L(s, '    TabPage ' + M.Comps[i].Name + '_tab' + IntToStr(j + 1) + ';');
      end;
    L(s);
    L(s, '    public ' + M.Name + '()');
    L(s, '    {');
    St('Text = ' + NetStr(M.Caption, False));
    St('ClientSize = new Size(' + IntToStr(M.Width) + ', ' + IntToStr(M.Height) + ')');
    St('StartPosition = FormStartPosition.CenterScreen');
    L(s, '        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }');
  end;
  for i := 0 to M.Count - 1 do
  begin
    c := M.Comps[i];
    n := c.Name;
    L(s);
    if VB then St(n + ' = New ' + NetType(c) + '()') else St(n + ' = new ' + NetType(c) + '()');
    if VB then St(n + '.Name = ' + NetStr(n, True)) else St(n + '.Name = ' + NetStr(n, False));
    p := parents[i];
    ox := 0;
    oy := 0;
    if p >= 0 then
    begin
      ox := M.Comps[p].Left;
      oy := M.Comps[p].Top;
      if M.Comps[p].Kind = ckPanel then
      begin
        Inc(ox, 2);
        Inc(oy, 2);
      end;
    end;
    St(n + '.SetBounds(' + IntToStr(c.Left - ox) + ', ' + IntToStr(c.Top - oy) + ', ' + IntToStr(c.Width) + ', ' +
      IntToStr(c.Height) + ')');
    St(n + '.TabIndex = ' + IntToStr(i));
    if KindHasCaption(c.Kind) and not (c.Kind in [ckListView, ckTabControl, ckDataGridView, ckMaskedTextBox]) then
      St(n + '.Text = ' + NetStr(c.Caption, VB));
    case c.Kind of
      ckLabel, ckLinkLabel: St(n + '.AutoSize = ' + BoolS(False));
      ckMemo:
        begin
          St(n + '.Multiline = ' + BoolS(True));
          St(n + '.ScrollBars = ScrollBars.Vertical');
          St(n + '.AcceptsReturn = ' + BoolS(True));
        end;
      ckComboBox: St(n + '.DropDownStyle = ComboBoxStyle.DropDown');
      ckPanel: St(n + '.BorderStyle = BorderStyle.Fixed3D');
      ckCheckBox, ckRadioButton: St(n + '.Checked = ' + BoolS(c.Checked));
      ckProgressBar:
        begin
          St(n + '.Maximum = ' + IntToStr(ClampMax(c, MaxInt)));
          St(n + '.Value = ' + IntToStr(ClampVal(c, ClampMax(c, MaxInt))));
        end;
      ckTrackBar:
        begin
          St(n + '.Maximum = ' + IntToStr(ClampMax(c, MaxInt)));
          St(n + '.Value = ' + IntToStr(ClampVal(c, ClampMax(c, MaxInt))));
        end;
      ckNumeric:
        begin
          St(n + '.Maximum = ' + IntToStr(ClampMax(c, MaxInt)));
          St(n + '.Value = ' + IntToStr(ClampVal(c, ClampMax(c, MaxInt))));
        end;
      ckListView:
        begin
          St(n + '.View = View.Details');
          St(n + '.FullRowSelect = ' + BoolS(True));
          cols := SplitCommas(c.Caption);
          for j := 0 to High(cols) do
            St(n + '.Columns.Add(' + NetStr(cols[j], VB) + ', 100)');
        end;
      ckTabControl:
        begin
          cols := SplitCommas(c.Caption);
          for j := 0 to High(cols) do
          begin
            if VB then St(n + '_tab' + IntToStr(j + 1) + ' = New TabPage(' + NetStr(cols[j], True) + ')')
            else St(n + '_tab' + IntToStr(j + 1) + ' = new TabPage(' + NetStr(cols[j], False) + ')');
            St(n + '.TabPages.Add(' + n + '_tab' + IntToStr(j + 1) + ')');
          end;
        end;
      ckDataGridView:
        begin
          cols := SplitCommas(c.Caption);
          for j := 0 to High(cols) do
            St(n + '.Columns.Add(' + NetStr('Column' + IntToStr(j + 1), VB) + ', ' + NetStr(cols[j], VB) + ')');
          for j := 0 to High(cols) do
            if VB then St(n + '.Columns(' + IntToStr(j) + ').Width = 100')
            else St(n + '.Columns[' + IntToStr(j) + '].Width = 100');
        end;
      ckPictureBox:
        St(n + '.BorderStyle = BorderStyle.FixedSingle');
      ckMaskedTextBox:
        St(n + '.Mask = ' + NetStr(c.Caption, VB));
      ckCheckedListBox:
        St(n + '.CheckOnClick = ' + BoolS(True));
      ckMonthCalendar:
        St(n + '.MaxSelectionCount = 1');
    end;
    if c.Kind in [ckListBox, ckComboBox, ckCheckedListBox] then
    begin
      cols := SplitItems(c.Items);
      for j := 0 to High(cols) do
        St(n + '.Items.Add(' + NetStr(cols[j], VB) + ')');
    end;
    if ColorRGB(c.ForeColor, r, g, b) then
      St(n + '.ForeColor = Color.FromArgb(' + IntToStr(r) + ', ' + IntToStr(g) + ', ' + IntToStr(b) + ')');
    if ColorRGB(c.BackColor, r, g, b) then
      St(n + '.BackColor = Color.FromArgb(' + IntToStr(r) + ', ' + IntToStr(g) + ', ' + IntToStr(b) + ')');
    if HasFontProp(c) then
    begin
      if c.FontBold then hh := 'FontStyle.Bold' else hh := 'FontStyle.Regular';
      if VB then St(n + '.Font = New Font(' + NetStr(FontFace(c), True) + ', ' + IntToStr(FontPt(c)) + '.0F, ' + hh + ')')
      else St(n + '.Font = new Font(' + NetStr(FontFace(c), False) + ', ' + IntToStr(FontPt(c)) + '.0F, ' + hh + ')');
    end;
    if PropSupported(M.Backend, c.Kind, 'TextAlign') and (c.TextAlign <> 0) then
    begin
      if c.Kind in [ckEdit, ckMemo, ckRichText] then
      begin
        if c.TextAlign = 1 then hh := 'HorizontalAlignment.Center' else hh := 'HorizontalAlignment.Right';
        St(n + '.TextAlign = ' + hh);
      end
      else
      begin
        if c.TextAlign = 1 then hh := 'ContentAlignment.MiddleCenter' else hh := 'ContentAlignment.MiddleRight';
        St(n + '.TextAlign = ' + hh);
      end;
    end;
    if c.ReadOnly then
    begin
      if c.Kind in [ckEdit, ckMemo, ckRichText, ckMaskedTextBox] then
        St(n + '.ReadOnly = ' + BoolS(True))
      else if c.Kind = ckComboBox then
        St(n + '.DropDownStyle = ComboBoxStyle.DropDownList');
    end;
    if (c.MaxLength > 0) and (c.Kind in [ckEdit, ckMemo, ckRichText, ckMaskedTextBox]) then
      St(n + '.MaxLength = ' + IntToStr(c.MaxLength));
    if not c.TabStop then St(n + '.TabStop = ' + BoolS(False));
    if not c.Enabled then St(n + '.Enabled = ' + BoolS(False));
    if not c.Visible then St(n + '.Visible = ' + BoolS(False));
    evs := EventsForKind(c.Kind);
    for j := 0 to High(evs) do
    begin
      hh := CompEventHandler(c, evs[j]);
      if hh = '' then Continue;
      if VB then St('AddHandler ' + n + '.' + NetEventName(c.Kind, evs[j]) + ', AddressOf ' + hh)
      else St(n + '.' + NetEventName(c.Kind, evs[j]) + ' += delegate { ' + hh + '(); }');
    end;
  end;
  L(s);
  L(s, '        ' + cmt + ' 먼저 Add 한 컨트롤이 위에 그려지므로, 폼의 앞/뒤 순서에 맞게 거꾸로 추가합니다.');
  for i := M.Count - 1 downto 0 do
  begin
    p := parents[i];
    if p >= 0 then par := M.Comps[p].Name + '.Controls.Add(' else par := 'Controls.Add(';
    if VB then St(par + M.Comps[i].Name + ')') else St(par + M.Comps[i].Name + ')');
  end;
  if EventHandlerOf(M.FormEvents, 'Load') <> '' then
  begin
    if VB then St('AddHandler Me.Load, AddressOf ' + EventHandlerOf(M.FormEvents, 'Load'))
    else St('Load += delegate { ' + EventHandlerOf(M.FormEvents, 'Load') + '(); }');
  end;
  if EventHandlerOf(M.FormEvents, 'Closing') <> '' then
  begin
    if VB then St('AddHandler Me.FormClosing, AddressOf ' + EventHandlerOf(M.FormEvents, 'Closing'))
    else St('FormClosing += delegate { ' + EventHandlerOf(M.FormEvents, 'Closing') + '(); }');
  end;
  if VB then L(s, '    End Sub') else L(s, '    }');
  L(s, cmt + ' ' + TOK_HE);
  bs := '';
  Result := s;
end;

function NetStub(const Handler: UnicodeString; VB: Boolean): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  if VB then
  begin
    L(s, '    Sub ' + Handler + '()');
    L(s, '        ');
    L(s, '    End Sub');
  end
  else
  begin
    L(s, '    void ' + Handler + '()');
    L(s, '    {');
    L(s, '        ');
    L(s, '    }');
  end;
  Result := s;
end;

function NetSkeleton(M: TFormModel; VB: Boolean): UnicodeString;
var
  s: UnicodeString;
begin
  s := '';
  if VB then
  begin
    L(s, '''' + ' MIDE:FLAGS=/target:winexe /r:System.Windows.Forms.dll /r:System.Drawing.dll');
    L(s, 'Imports System');
    L(s, 'Imports System.Drawing');
    L(s, 'Imports System.Windows.Forms');
    L(s);
    s := s + NetHead(M, True);
    L(s);
    L(s, '    ''' + ' ===== 이벤트 핸들러 / 사용자 코드 =====');
    L(s);
    L(s, '''' + ' ' + TOK_TB);
    L(s, '    <STAThread()> _');
    L(s, '    Public Shared Sub Main()');
    L(s, '        Application.EnableVisualStyles()');
    L(s, '        Application.Run(New ' + M.Name + '())');
    L(s, '    End Sub');
    L(s, 'End Class');
    L(s, '''' + ' ' + TOK_TE);
  end
  else
  begin
    L(s, '// MIDE:FLAGS=/target:winexe /r:System.Windows.Forms.dll /r:System.Drawing.dll');
    L(s, 'using System;');
    L(s, 'using System.Drawing;');
    L(s, 'using System.Windows.Forms;');
    L(s);
    s := s + NetHead(M, False);
    L(s);
    L(s, '    // ===== 이벤트 핸들러 / 사용자 코드 =====');
    L(s);
    L(s, '// ' + TOK_TB);
    L(s, '    [STAThread]');
    L(s, '    static void Main()');
    L(s, '    {');
    L(s, '        Application.EnableVisualStyles();');
    L(s, '        Application.Run(new ' + M.Name + '());');
    L(s, '    }');
    L(s, '}');
    L(s, '// ' + TOK_TE);
  end;
  Result := s;
end;

{ ---------------------------------------------------------------- 공통 }

function HeadFor(B: TBk; M: TFormModel): UnicodeString;
begin
  case B of
    bkPy: Result := PyHead(M);
    bkFb: Result := FbHead(M);
    bkC: Result := CHead(M);
    bkF90: Result := F90Head(M);
    bkJava: Result := JavaHead(M);
    bkCs: Result := NetHead(M, False);
    bkVb: Result := NetHead(M, True);
  else
    Result := PasHead(M);
  end;
end;

function StubFor(B: TBk; const H: UnicodeString): UnicodeString;
begin
  case B of
    bkPy: Result := PyStub(H);
    bkFb: Result := FbStub(H);
    bkC: Result := CStub(H);
    bkF90: Result := F90Stub(H);
    bkJava: Result := JavaStub(H);
    bkCs: Result := NetStub(H, False);
    bkVb: Result := NetStub(H, True);
  else
    Result := PasStub(H);
  end;
end;

function HandlerDefKey(const Backend, Handler: UnicodeString): UnicodeString;
begin
  case BkOf(Backend) of
    bkPy: Result := 'def ' + Handler;
    bkFb, bkVb: Result := 'sub ' + Handler;
    bkC, bkJava, bkCs: Result := 'void ' + Handler;
    bkF90: Result := 'subroutine ' + Handler;
  else
    Result := 'procedure ' + Handler;
  end;
end;

function HandlerBodyOffset(const Backend: UnicodeString): Integer;
begin
  case BkOf(Backend) of
    bkFpc, bkC, bkCs: Result := 2;
  else
    Result := 1;
  end;
end;

function IsIdentChar(C: WideChar): Boolean;
begin
  Result := ((C >= 'A') and (C <= 'Z')) or ((C >= 'a') and (C <= 'z')) or
    ((C >= '0') and (C <= '9')) or (C = '_');
end;

{ 사용자 영역 안에 핸들러 정의가 이미 있는지 (대소문자 무시, 단어 경계 확인) }
function HasDef(const User, Backend, Handler: UnicodeString): Boolean;
var
  u, key: UnicodeString;
  p, e: Integer;
begin
  Result := False;
  u := LowerCase(User);
  key := LowerCase(HandlerDefKey(Backend, Handler));
  p := Pos(key, u);
  while p > 0 do
  begin
    e := p + Length(key);
    if (e > Length(u)) or not IsIdentChar(u[e]) then Exit(True);
    p := Pos(key, u, p + 1);
  end;
end;

function LineStartOf(const S: UnicodeString; P: Integer): Integer;
begin
  Result := P;
  while (Result > 1) and (S[Result - 1] <> #10) do
    Dec(Result);
end;

function LineEndOf(const S: UnicodeString; P: Integer): Integer;     // 줄 끝 문자 바로 앞 + 1
begin
  Result := P;
  while (Result <= Length(S)) and (S[Result] <> #13) and (S[Result] <> #10) do
    Inc(Result);
end;

function ToEol(const S, Eol: UnicodeString): UnicodeString;
begin
  Result := S;
  if Eol <> #10 then Result := StringReplace(Result, #10, Eol, [rfReplaceAll]);
end;

function ChopEol(const S, Eol: UnicodeString): UnicodeString;
begin
  Result := S;
  if (Length(Result) >= Length(Eol)) and (Copy(Result, Length(Result) - Length(Eol) + 1, Length(Eol)) = Eol) then
    SetLength(Result, Length(Result) - Length(Eol));
end;

function ReplaceRegion(var S: UnicodeString; const TokB, TokE, NewText: UnicodeString): Boolean;
var
  pb, pe, a, b: Integer;
begin
  Result := False;
  pb := Pos(TokB, S);
  if pb = 0 then Exit;
  pe := Pos(TokE, S, pb);
  if pe = 0 then Exit;
  a := LineStartOf(S, pb);
  b := LineEndOf(S, pe);
  S := Copy(S, 1, a - 1) + NewText + Copy(S, b, MaxInt);
  Result := True;
end;

function MergeSource(const Old: UnicodeString; M: TFormModel;
  out NewText, Err: UnicodeString): Boolean;
var
  s, eol, userArea, stubs, one: UnicodeString;
  bk: TBk;
  ue, tb, sp, ins, i: Integer;
begin
  Result := False;
  NewText := Old;
  Err := '';
  bk := BkOf(M.Backend);
  for i := 0 to M.Count - 1 do
    if not KindSupported(M.Backend, M.Comps[i].Kind) then
    begin
      Err := '이 컴파일러에서는 ' + KindName[M.Comps[i].Kind] + ' 컴포넌트(' + M.Comps[i].Name + ')를 지원하지 않습니다.';
      Exit;
    end;
  if Pos(#13#10, Old) > 0 then eol := #13#10 else eol := #10;
  s := Old;
  if not ReplaceRegion(s, TOK_HB, TOK_HE, ChopEol(ToEol(HeadFor(bk, M), eol), eol)) then
  begin
    Err := '소스 파일에서 자동 생성 영역 표식(' + TOK_HB + ' / ' + TOK_HE + ')을 찾지 못했습니다.';
    Exit;
  end;
  if bk = bkF90 then
    if not ReplaceRegion(s, TOK_TB, TOK_TE, ChopEol(ToEol(F90Tail(M), eol), eol)) then
    begin
      Err := '소스 파일에서 자동 생성 영역 표식(' + TOK_TB + ' / ' + TOK_TE + ')을 찾지 못했습니다.';
      Exit;
    end;

  { 사용자 영역: HEAD:END 줄 끝 ~ TAIL:BEGIN 줄 시작 }
  ue := LineEndOf(s, Pos(TOK_HE, s));
  tb := Pos(TOK_TB, s, ue);
  if tb > 0 then tb := LineStartOf(s, tb) else tb := Length(s) + 1;
  userArea := Copy(s, ue, tb - ue);

  stubs := '';
  for i := 0 to High(AllHandlers(M)) do
    if not HasDef(userArea, M.Backend, AllHandlers(M)[i]) then
    begin
      one := StubFor(bk, AllHandlers(M)[i]);
      stubs := stubs + ToEol(one + #10, eol);
    end;
  if stubs <> '' then
  begin
    ins := tb;
    sp := Pos(TOK_ST, s, ue);                      { 있으면 MIDE:STUBS 줄 앞에 삽입 }
    if (sp > 0) and (sp < tb) then ins := LineStartOf(s, sp);
    s := Copy(s, 1, ins - 1) + stubs + Copy(s, ins, MaxInt);
  end;
  NewText := s;
  Result := True;
end;

function NewSourceText(M: TFormModel): UnicodeString;
var
  skel, nt, err: UnicodeString;
begin
  case BkOf(M.Backend) of
    bkPy: Exit(PyNew(M));
    bkFb: skel := FbSkeleton(M);
    bkC: skel := CSkeleton(M);
    bkF90: skel := F90Skeleton(M);
    bkJava: skel := JavaSkeleton(M);
    bkCs: skel := NetSkeleton(M, False);
    bkVb: skel := NetSkeleton(M, True);
  else
    Exit(PasNew(M));
  end;
  if MergeSource(skel, M, nt, err) then Result := nt else Result := skel;
end;


initialization
  KindFilter := @KindSupported;

end.
