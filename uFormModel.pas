unit uFormModel;
{ 언어 중립 폼 모델 (.mfm 파일 = INI 형식). 디자이너와 코드 생성기가 공유한다. }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  SysUtils, uIni;

type
  TCompKind = (ckButton, ckLabel, ckEdit, ckMemo, ckCheckBox, ckListBox, ckComboBox,
    ckGroupBox, ckPanel,
    ckRadioButton, ckProgressBar, ckTrackBar, ckTreeView, ckListView, ckTabControl,
    ckDateTime, ckNumeric, ckRichText,
    { .NET(WinForms) 전용 }
    ckDataGridView, ckPictureBox, ckMaskedTextBox, ckCheckedListBox, ckLinkLabel, ckMonthCalendar,
    ckCustom);

  TComp = record
    Kind: TCompKind;
    Name, Caption, Handler: UnicodeString;
    Left, Top, Width, Height: Integer;
    Checked: Boolean;
    Enabled, Visible: Boolean;            { 기본 True. False 일 때만 .mfm 에 저장 }
    FontSize: Integer;                    { 0 = 기본 글꼴, 그 외 pt 크기 }
    Value, MaxV: Integer;                 { ProgressBar / TrackBar / NumericUpDown }
    WinClass, LibPath, StyleHex: UnicodeString;   { Custom: 윈도우 클래스(.NET 은 형식 이름), DLL/어셈블리, 스타일(16진수) }
  end;

const
  KindName: array[TCompKind] of UnicodeString =
    ('Button', 'Label', 'Edit', 'Memo', 'CheckBox', 'ListBox', 'ComboBox', 'GroupBox', 'Panel',
     'RadioButton', 'ProgressBar', 'TrackBar', 'TreeView', 'ListView', 'TabControl',
     'DateTimePicker', 'NumericUpDown', 'RichText',
     'DataGridView', 'PictureBox', 'MaskedTextBox', 'CheckedListBox', 'LinkLabel', 'MonthCalendar',
     'Custom');
  KindDefW: array[TCompKind] of Integer =
    (88, 80, 120, 160, 110, 120, 120, 180, 180, 110, 160, 160, 160, 240, 240, 140, 80, 200,
     320, 120, 120, 140, 80, 220, 120);
  KindDefH: array[TCompKind] of Integer =
    (28, 20, 24, 80, 22, 80, 24, 110, 110, 22, 22, 34, 120, 120, 150, 24, 24, 100,
     160, 90, 24, 100, 20, 160, 60);

function KindHasCaption(K: TCompKind): Boolean;
function KindHasEvent(K: TCompKind): Boolean;
function KindHasValue(K: TCompKind): Boolean;      // Value / Max 속성이 있는 종류
function KindIsFrame(K: TCompKind): Boolean;       // GroupBox / Panel: 다른 컴포넌트를 담는 틀(배경)
function KindEventLabel(K: TCompKind): UnicodeString;     // OnClick / OnChange
function KindEventSuffix(K: TCompKind): UnicodeString;    // Click / Change
function IsValidIdent(const S: UnicodeString): Boolean;
function OneLine(const S: UnicodeString): UnicodeString;

type
  TKindFilter = function(const Backend: UnicodeString; K: TCompKind): Boolean;

var
  KindFilter: TKindFilter = nil;       // uCodeGen 이 설정: 백엔드가 지원하지 않는 종류는 붙여넣기에서 제외

type
  TFormModel = class
  private
    FUndo: array of RawByteString;
    FPos: Integer;
    procedure Parse(const B: RawByteString);
  public
    Name, Caption, Backend: UnicodeString;
    Width, Height: Integer;
    Comps: array of TComp;
    Sel: Integer;                 // -1 = 폼, 0.. = 주 선택 컴포넌트 (저장되지 않음)
    Marks: array of Boolean;      // 다중 선택 표시 (저장되지 않음)
    constructor Create;
    function Count: Integer;
    function IndexOfName(const N: UnicodeString): Integer;
    function UniqueName(Kind: TCompKind): UnicodeString;
    function AddComp(Kind: TCompKind; X, Y: Integer): Integer;
    procedure DeleteComp(Idx: Integer);
    { 다중 선택 }
    procedure SyncMarks;
    function IsMarked(I: Integer): Boolean;
    procedure ClearMarks;
    procedure MarkOnly(I: Integer);
    procedure ToggleMark(I: Integer);
    procedure MarkAll;
    function MarkedCount: Integer;
    procedure DeleteMarked;
    { 앞/뒤 순서 (= 탭 순서) }
    procedure MoveComp(Idx, NewIdx: Integer);
    { 복사/붙여넣기 (클립보드 텍스트) }
    function MarkedToBytes: RawByteString;
    function AppendFromBytes(const B: RawByteString; DX, DY: Integer): Integer;
    function SaveToBytes: RawByteString;
    procedure LoadFromBytes(const B: RawByteString);
    { 실행 취소: 변경을 적용한 뒤 Commit 을 부른다 }
    procedure ResetUndo;
    procedure Commit;
    function CanUndo: Boolean;
    function CanRedo: Boolean;
    procedure Undo;
    procedure Redo;
  end;

implementation

const
  { 여러 언어(Pascal, Python, C, Java, Fortran, FreeBASIC)의 예약어와 생성 코드에서 쓰는 이름 }
  ReservedCsv = ',form,root,tk,ttk,begin,end,program,unit,uses,var,const,type,procedure,function,class,' +
    'def,import,from,if,else,for,while,return,pass,in,is,not,and,or,nil,true,false,none,self,' +
    'int,char,long,short,float,double,void,static,public,private,protected,new,this,main,switch,case,' +
    'default,break,continue,do,sub,dim,as,module,subroutine,contains,implicit,use,call,select,integer,' +
    'real,logical,character,null,string,boolean,byte,package,interface,extends,implements,try,catch,' +
    'throw,final,abstract,enum,struct,union,typedef,extern,register,volatile,sizeof,goto,signed,' +
    'unsigned,super,with,lambda,global,wend,loop,then,next,exit,print,stop,mide,window,winmain,';

function KindHasCaption(K: TCompKind): Boolean;
begin
  Result := not (K in [ckListBox, ckPanel, ckProgressBar, ckTrackBar, ckTreeView, ckDateTime, ckNumeric,
    ckPictureBox, ckCheckedListBox, ckMonthCalendar]);
end;

function KindHasValue(K: TCompKind): Boolean;
begin
  Result := K in [ckProgressBar, ckTrackBar, ckNumeric];
end;

function KindHasEvent(K: TCompKind): Boolean;
begin
  Result := not (K in [ckGroupBox, ckPanel, ckProgressBar, ckDateTime, ckCustom]);
end;

function KindIsFrame(K: TCompKind): Boolean;
begin
  Result := K in [ckGroupBox, ckPanel];
end;

function KindEventLabel(K: TCompKind): UnicodeString;
begin
  if K in [ckEdit, ckMemo, ckComboBox, ckTrackBar, ckTreeView, ckListView, ckTabControl, ckNumeric, ckRichText,
    ckDataGridView, ckMaskedTextBox, ckCheckedListBox, ckMonthCalendar] then
    Result := 'OnChange'
  else
    Result := 'OnClick';
end;

function KindEventSuffix(K: TCompKind): UnicodeString;
begin
  if K in [ckEdit, ckMemo, ckComboBox, ckTrackBar, ckTreeView, ckListView, ckTabControl, ckNumeric, ckRichText,
    ckDataGridView, ckMaskedTextBox, ckCheckedListBox, ckMonthCalendar] then
    Result := 'Change'
  else
    Result := 'Click';
end;

function IsValidIdent(const S: UnicodeString): Boolean;
var
  i: Integer;
  c: WideChar;
begin
  Result := False;
  if (S = '') or (Length(S) > 40) then Exit;
  for i := 1 to Length(S) do
  begin
    c := S[i];
    if not (((c >= 'A') and (c <= 'Z')) or ((c >= 'a') and (c <= 'z')) or (c = '_') or
      ((i > 1) and (c >= '0') and (c <= '9'))) then Exit;
  end;
  if Pos(',' + LowerCase(S) + ',', ReservedCsv) > 0 then Exit;
  Result := True;
end;

function OneLine(const S: UnicodeString): UnicodeString;
var
  i: Integer;
begin
  Result := S;
  for i := 1 to Length(Result) do
    if (Result[i] = #13) or (Result[i] = #10) or (Result[i] = #9) then Result[i] := ' ';
end;

constructor TFormModel.Create;
begin
  inherited Create;
  Name := 'Form1';
  Caption := 'Form1';
  Backend := '';
  Width := 400;
  Height := 300;
  Sel := -1;
  SetLength(Comps, 0);
  ResetUndo;
end;

function TFormModel.Count: Integer;
begin
  Result := Length(Comps);
end;

function TFormModel.IndexOfName(const N: UnicodeString): Integer;
var
  i: Integer;
begin
  for i := 0 to High(Comps) do
    if LowerCase(Comps[i].Name) = LowerCase(N) then Exit(i);
  Result := -1;
end;

function TFormModel.UniqueName(Kind: TCompKind): UnicodeString;
var
  n: Integer;
begin
  n := 1;
  repeat
    Result := KindName[Kind] + IntToStr(n);
    Inc(n);
  until (IndexOfName(Result) < 0) and (LowerCase(Result) <> LowerCase(Name));
end;

function TFormModel.AddComp(Kind: TCompKind; X, Y: Integer): Integer;
var
  c: TComp;
  i: Integer;
begin
  FillChar(c, SizeOf(c), 0);
  c.Kind := Kind;
  c.Name := UniqueName(Kind);
  if KindHasCaption(Kind) and (Kind in [ckButton, ckLabel, ckCheckBox, ckGroupBox, ckRadioButton, ckLinkLabel, ckCustom]) then
    c.Caption := c.Name
  else if Kind in [ckEdit, ckComboBox] then c.Caption := c.Name
  else c.Caption := '';
  c.Handler := '';
  c.Left := X;
  c.Top := Y;
  c.Width := KindDefW[Kind];
  c.Height := KindDefH[Kind];
  c.Checked := False;
  c.Enabled := True;
  c.Visible := True;
  c.FontSize := 0;
  c.Value := 0;
  c.MaxV := 100;
  c.WinClass := '';
  c.LibPath := '';
  c.StyleHex := '';
  case Kind of
    ckProgressBar: c.Value := 30;
    ckListView, ckDataGridView: c.Caption := 'Column1,Column2';
    ckTabControl: c.Caption := 'Tab1,Tab2';
    ckMaskedTextBox: c.Caption := '0000-00-00';   { Caption = Mask }
    ckCustom:
      begin
        c.WinClass := 'STATIC';
        c.StyleHex := '50000000';
      end;
  end;
  SyncMarks;
  if KindIsFrame(Kind) then
  begin
    { 틀은 맨 뒤(0번)에 넣어 이미 있는 컴포넌트를 가리지 않게 한다 }
    SetLength(Comps, Length(Comps) + 1);
    SetLength(Marks, Length(Comps));
    for i := High(Comps) downto 1 do
    begin
      Comps[i] := Comps[i - 1];
      Marks[i] := Marks[i - 1];
    end;
    Comps[0] := c;
    Marks[0] := False;
    if Sel >= 0 then Inc(Sel);
    Result := 0;
  end
  else
  begin
    SetLength(Comps, Length(Comps) + 1);
    SetLength(Marks, Length(Comps));
    Comps[High(Comps)] := c;
    Marks[High(Comps)] := False;
    Result := High(Comps);
  end;
end;

procedure TFormModel.DeleteComp(Idx: Integer);
var
  i: Integer;
begin
  if (Idx < 0) or (Idx > High(Comps)) then Exit;
  SyncMarks;
  for i := Idx to High(Comps) - 1 do
  begin
    Comps[i] := Comps[i + 1];
    Marks[i] := Marks[i + 1];
  end;
  SetLength(Comps, Length(Comps) - 1);
  SetLength(Marks, Length(Comps));
  Sel := -1;
end;

procedure TFormModel.SyncMarks;
var
  i, old: Integer;
begin
  old := Length(Marks);
  if old <> Length(Comps) then
  begin
    SetLength(Marks, Length(Comps));
    for i := old to High(Marks) do
      Marks[i] := False;
  end;
end;

function TFormModel.IsMarked(I: Integer): Boolean;
begin
  SyncMarks;
  Result := (I >= 0) and (I <= High(Marks)) and Marks[I];
end;

procedure TFormModel.ClearMarks;
var
  i: Integer;
begin
  SyncMarks;
  for i := 0 to High(Marks) do
    Marks[i] := False;
end;

procedure TFormModel.MarkOnly(I: Integer);
begin
  ClearMarks;
  if (I >= 0) and (I <= High(Marks)) then
  begin
    Marks[I] := True;
    Sel := I;
  end
  else
    Sel := -1;
end;

procedure TFormModel.ToggleMark(I: Integer);
var
  k: Integer;
begin
  SyncMarks;
  if (I < 0) or (I > High(Marks)) then Exit;
  Marks[I] := not Marks[I];
  if Marks[I] then
    Sel := I
  else if Sel = I then
  begin
    Sel := -1;
    for k := High(Marks) downto 0 do
      if Marks[k] then
      begin
        Sel := k;
        Break;
      end;
  end;
end;

procedure TFormModel.MarkAll;
var
  i: Integer;
begin
  SyncMarks;
  for i := 0 to High(Marks) do
    Marks[i] := True;
  if Count > 0 then Sel := Count - 1 else Sel := -1;
end;

function TFormModel.MarkedCount: Integer;
var
  i: Integer;
begin
  SyncMarks;
  Result := 0;
  for i := 0 to High(Marks) do
    if Marks[i] then Inc(Result);
end;

procedure TFormModel.DeleteMarked;
var
  i: Integer;
begin
  SyncMarks;
  for i := High(Comps) downto 0 do
    if Marks[i] then DeleteComp(i);
  Sel := -1;
end;

procedure TFormModel.MoveComp(Idx, NewIdx: Integer);
var
  c: TComp;
  m: Boolean;
  i: Integer;
  selName: UnicodeString;
begin
  SyncMarks;
  if (Idx < 0) or (Idx > High(Comps)) then Exit;
  if NewIdx < 0 then NewIdx := 0;
  if NewIdx > High(Comps) then NewIdx := High(Comps);
  if NewIdx = Idx then Exit;
  if (Sel >= 0) and (Sel <= High(Comps)) then selName := Comps[Sel].Name else selName := '';
  c := Comps[Idx];
  m := Marks[Idx];
  if NewIdx > Idx then
    for i := Idx to NewIdx - 1 do
    begin
      Comps[i] := Comps[i + 1];
      Marks[i] := Marks[i + 1];
    end
  else
    for i := Idx downto NewIdx + 1 do
    begin
      Comps[i] := Comps[i - 1];
      Marks[i] := Marks[i - 1];
    end;
  Comps[NewIdx] := c;
  Marks[NewIdx] := m;
  if selName <> '' then Sel := IndexOfName(selName);
end;

function TFormModel.MarkedToBytes: RawByteString;
var
  ini: TIni;
  i: Integer;
  s: UnicodeString;
begin
  SyncMarks;
  ini := TIni.Create;
  try
    ini.SetValue('MIDE-Clip', 'Version', '1');
    for i := 0 to High(Comps) do
      if Marks[i] then
      begin
        s := Comps[i].Name;
        ini.SetValue(s, 'Kind', KindName[Comps[i].Kind]);
        ini.SetValue(s, 'Caption', OneLine(Comps[i].Caption));
        ini.SetInt(s, 'Left', Comps[i].Left);
        ini.SetInt(s, 'Top', Comps[i].Top);
        ini.SetInt(s, 'Width', Comps[i].Width);
        ini.SetInt(s, 'Height', Comps[i].Height);
        ini.SetInt(s, 'Checked', Ord(Comps[i].Checked));
        if not Comps[i].Enabled then ini.SetInt(s, 'Enabled', 0);
        if not Comps[i].Visible then ini.SetInt(s, 'Visible', 0);
        if Comps[i].FontSize > 0 then ini.SetInt(s, 'FontSize', Comps[i].FontSize);
        ini.SetInt(s, 'Value', Comps[i].Value);
        ini.SetInt(s, 'Max', Comps[i].MaxV);
        ini.SetValue(s, 'Class', Comps[i].WinClass);
        ini.SetValue(s, 'Library', Comps[i].LibPath);
        ini.SetValue(s, 'Style', Comps[i].StyleHex);
      end;
    Result := ini.SaveToBytes;
  finally
    ini.Free;
  end;
end;

function TFormModel.AppendFromBytes(const B: RawByteString; DX, DY: Integer): Integer;
var
  ini: TIni;
  secs: TWideArray;
  i, k, at, lead: Integer;
  kd: TCompKind;
  ks, nm: UnicodeString;
  c: TComp;
  found: Boolean;
begin
  Result := 0;
  ini := TIni.Create;
  try
    ini.LoadFromBytes(B);
    if ini.Get('MIDE-Clip', 'Version', '') = '' then Exit;
    ClearMarks;
    secs := ini.SectionList;
    for i := 0 to High(secs) do
    begin
      if (secs[i] = '') or (LowerCase(secs[i]) = 'mide-clip') then Continue;
      ks := ini.Get(secs[i], 'Kind', '');
      found := False;
      for kd := Low(TCompKind) to High(TCompKind) do
        if LowerCase(KindName[kd]) = LowerCase(ks) then
        begin
          c.Kind := kd;
          found := True;
        end;
      if not found then Continue;
      if Assigned(KindFilter) and not KindFilter(Backend, c.Kind) then Continue;
      nm := secs[i];
      if (not IsValidIdent(nm)) or (IndexOfName(nm) >= 0) or (LowerCase(nm) = LowerCase(Name)) then
        nm := UniqueName(c.Kind);
      c.Name := nm;
      c.Caption := ini.Get(secs[i], 'Caption', '');
      if (c.Caption = secs[i]) and (nm <> secs[i]) then c.Caption := nm;   { 기본 캡션은 새 이름으로 }
      c.Handler := '';
      c.Left := ini.GetInt(secs[i], 'Left', 0) + DX;
      c.Top := ini.GetInt(secs[i], 'Top', 0) + DY;
      c.Width := ini.GetInt(secs[i], 'Width', KindDefW[c.Kind]);
      c.Height := ini.GetInt(secs[i], 'Height', KindDefH[c.Kind]);
      c.Checked := ini.GetInt(secs[i], 'Checked', 0) <> 0;
      c.Enabled := ini.GetInt(secs[i], 'Enabled', 1) <> 0;
      c.Visible := ini.GetInt(secs[i], 'Visible', 1) <> 0;
      c.FontSize := ini.GetInt(secs[i], 'FontSize', 0);
      if (c.FontSize < 0) or (c.FontSize > 72) then c.FontSize := 0;
      c.Value := ini.GetInt(secs[i], 'Value', 0);
      c.MaxV := ini.GetInt(secs[i], 'Max', 100);
      c.WinClass := ini.Get(secs[i], 'Class', '');
      c.LibPath := ini.Get(secs[i], 'Library', '');
      c.StyleHex := ini.Get(secs[i], 'Style', '');
      if c.Left < 0 then c.Left := 0;
      if c.Top < 0 then c.Top := 0;
      SyncMarks;
      SetLength(Comps, Length(Comps) + 1);
      SetLength(Marks, Length(Comps));
      at := High(Comps);
      if KindIsFrame(c.Kind) then
      begin
        { 틀은 앞쪽의 틀들 바로 뒤에 넣는다 }
        lead := 0;
        while (lead < at) and KindIsFrame(Comps[lead].Kind) do
          Inc(lead);
        for k := at downto lead + 1 do
        begin
          Comps[k] := Comps[k - 1];
          Marks[k] := Marks[k - 1];
        end;
        at := lead;
      end;
      Comps[at] := c;
      Marks[at] := True;
      Sel := at;
      Inc(Result);
    end;
  finally
    ini.Free;
  end;
end;

function TFormModel.SaveToBytes: RawByteString;
var
  ini: TIni;
  i: Integer;
  s: UnicodeString;
begin
  ini := TIni.Create;
  try
    ini.SetValue('Form', 'Name', Name);
    ini.SetValue('Form', 'Caption', OneLine(Caption));
    ini.SetInt('Form', 'Width', Width);
    ini.SetInt('Form', 'Height', Height);
    ini.SetValue('Form', 'CodeGen', Backend);
    for i := 0 to High(Comps) do
    begin
      s := Comps[i].Name;
      ini.SetValue(s, 'Kind', KindName[Comps[i].Kind]);
      ini.SetValue(s, 'Caption', OneLine(Comps[i].Caption));
      ini.SetInt(s, 'Left', Comps[i].Left);
      ini.SetInt(s, 'Top', Comps[i].Top);
      ini.SetInt(s, 'Width', Comps[i].Width);
      ini.SetInt(s, 'Height', Comps[i].Height);
      ini.SetInt(s, 'Checked', Ord(Comps[i].Checked));
      if not Comps[i].Enabled then ini.SetInt(s, 'Enabled', 0);
      if not Comps[i].Visible then ini.SetInt(s, 'Visible', 0);
      if Comps[i].FontSize > 0 then ini.SetInt(s, 'FontSize', Comps[i].FontSize);
      ini.SetValue(s, 'Handler', Comps[i].Handler);
      if KindHasValue(Comps[i].Kind) then
      begin
        ini.SetInt(s, 'Value', Comps[i].Value);
        ini.SetInt(s, 'Max', Comps[i].MaxV);
      end;
      if Comps[i].Kind = ckCustom then
      begin
        ini.SetValue(s, 'Class', Comps[i].WinClass);
        ini.SetValue(s, 'Library', Comps[i].LibPath);
        ini.SetValue(s, 'Style', Comps[i].StyleHex);
      end;
    end;
    Result := ini.SaveToBytes;
  finally
    ini.Free;
  end;
end;

procedure TFormModel.Parse(const B: RawByteString);
var
  ini: TIni;
  secs: TWideArray;
  i: Integer;
  k: TCompKind;
  ks: UnicodeString;
  c: TComp;
  found: Boolean;
begin
  ini := TIni.Create;
  try
    ini.LoadFromBytes(B);
    Name := ini.Get('Form', 'Name', 'Form1');
    Caption := ini.Get('Form', 'Caption', Name);
    Width := ini.GetInt('Form', 'Width', 400);
    Height := ini.GetInt('Form', 'Height', 300);
    Backend := ini.Get('Form', 'CodeGen', '');
    if Width < 40 then Width := 40;
    if Height < 40 then Height := 40;
    SetLength(Comps, 0);
    secs := ini.SectionList;
    for i := 0 to High(secs) do
    begin
      if (secs[i] = '') or (LowerCase(secs[i]) = 'form') then Continue;
      ks := ini.Get(secs[i], 'Kind', '');
      found := False;
      for k := Low(TCompKind) to High(TCompKind) do
        if LowerCase(KindName[k]) = LowerCase(ks) then
        begin
          c.Kind := k;
          found := True;
        end;
      if not found then Continue;
      c.Name := secs[i];
      c.Caption := ini.Get(secs[i], 'Caption', '');
      c.Handler := ini.Get(secs[i], 'Handler', '');
      c.Left := ini.GetInt(secs[i], 'Left', 0);
      c.Top := ini.GetInt(secs[i], 'Top', 0);
      c.Width := ini.GetInt(secs[i], 'Width', KindDefW[c.Kind]);
      c.Height := ini.GetInt(secs[i], 'Height', KindDefH[c.Kind]);
      c.Checked := ini.GetInt(secs[i], 'Checked', 0) <> 0;
      c.Enabled := ini.GetInt(secs[i], 'Enabled', 1) <> 0;
      c.Visible := ini.GetInt(secs[i], 'Visible', 1) <> 0;
      c.FontSize := ini.GetInt(secs[i], 'FontSize', 0);
      if (c.FontSize < 0) or (c.FontSize > 72) then c.FontSize := 0;
      c.Value := ini.GetInt(secs[i], 'Value', 0);
      c.MaxV := ini.GetInt(secs[i], 'Max', 100);
      c.WinClass := ini.Get(secs[i], 'Class', '');
      c.LibPath := ini.Get(secs[i], 'Library', '');
      c.StyleHex := ini.Get(secs[i], 'Style', '');
      if c.Width < 4 then c.Width := 4;
      if c.Height < 4 then c.Height := 4;
      SetLength(Comps, Length(Comps) + 1);
      Comps[High(Comps)] := c;
    end;
  finally
    ini.Free;
  end;
end;

procedure TFormModel.LoadFromBytes(const B: RawByteString);
begin
  Parse(B);
  Sel := -1;
  SetLength(Marks, 0);
  ResetUndo;
end;

procedure TFormModel.ResetUndo;
begin
  SetLength(FUndo, 1);
  FUndo[0] := SaveToBytes;
  FPos := 0;
end;

procedure TFormModel.Commit;
var
  i: Integer;
begin
  SetLength(FUndo, FPos + 1);                 { redo 기록 버림 }
  SetLength(FUndo, FPos + 2);
  FUndo[FPos + 1] := SaveToBytes;
  Inc(FPos);
  if Length(FUndo) > 100 then
  begin
    for i := 0 to High(FUndo) - 1 do
      FUndo[i] := FUndo[i + 1];
    SetLength(FUndo, Length(FUndo) - 1);
    Dec(FPos);
  end;
end;

function TFormModel.CanUndo: Boolean;
begin
  Result := FPos > 0;
end;

function TFormModel.CanRedo: Boolean;
begin
  Result := FPos < High(FUndo);
end;

procedure TFormModel.Undo;
begin
  if not CanUndo then Exit;
  Dec(FPos);
  Parse(FUndo[FPos]);
  Sel := -1;
  SetLength(Marks, 0);
end;

procedure TFormModel.Redo;
begin
  if not CanRedo then Exit;
  Inc(FPos);
  Parse(FUndo[FPos]);
  Sel := -1;
  SetLength(Marks, 0);
end;

end.
