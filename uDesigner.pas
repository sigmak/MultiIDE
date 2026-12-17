unit uDesigner;
{ 폼 디자이너: 툴박스 + 디자인 화면(직접 그림) + 속성 검사기. 순수 Win32. }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  Windows, uFormModel;

const
  ID_DS_PROPS   = 206;
  ID_DS_TOOL    = 207;
  ID_DS_PEDIT   = 208;
  ID_DS_SURFACE = 209;
  ID_DS_OBJ     = 210;      // 속성 검사기 위쪽의 개체 선택 콤보
  ID_DS_TABS    = 220;      // 속성 / 이벤트 탭
  ID_DS_PBOOL   = 221;      // Boolean 속성 드롭다운
  ID_DS_DESC    = 222;      // 속성 설명 영역
  WM_DS_ENDEDIT = WM_APP + 20;     // 속성 편집 상자에서 Enter(wParam=1)/Esc(0)

type
  TNotifyProc = procedure;
  TCompProc = procedure(Idx: Integer);
  TEventProc = procedure(Idx: Integer; const Ev: UnicodeString);   // Idx=-1 이면 폼 이벤트

var
  OnDesignChanged: TNotifyProc = nil;       // 모델이 바뀜 (수정 표시용)
  OnDesignDblClick: TCompProc = nil;        // 컴포넌트 더블클릭 (대표 핸들러 생성/이동)
  OnDesignEventDblClick: TEventProc = nil;  // 이벤트 행 더블클릭 (해당 이벤트 핸들러 생성/이동)

procedure CreateDesigner(Parent: HWND; Inst: HINST; ADpi: Integer; UIFont: HFONT);
procedure SetDesignModel(M: TFormModel);
procedure ShowDesigner(Visible: Boolean);
procedure LayoutDesigner(X, Y, W, H: Integer);
function DesignerCommand(Id, Notify: Integer): Boolean;
procedure DesignerDrawItem(dis: PDrawItemStruct);
procedure DesignerUndo;
procedure DesignerRedo;
procedure DesignerDeleteSelected;
procedure DesignerCopy;
procedure DesignerCut;
procedure DesignerPaste;
procedure DesignerDuplicate;
procedure DesignerSelectAll;
procedure DesignerRefresh;
procedure DesignerFocus;
procedure DesignerEndEdit(Apply: Boolean);

implementation

uses
  SysUtils, uIni, uCodeGen;

type
  TDragMode = (dmNone, dmMove, dmResize, dmFormResize, dmBand);

  TRowKind = (rkNormal, rkHeader, rkReadOnly, rkBool, rkChoice);

  TPropRow = record
    Key, Lbl, Value, Desc: UnicodeString;
    Kind: TRowKind;
  end;

const
  CLS_SURFACE = 'MIDEDesignSurface';
  CLS_TABS = 'MIDEPropTabs';
  CLEARTYPE_Q = 5;
  GRID = 8;

var
  Model: TFormModel = nil;
  Dpi: Integer = 96;
  hParentWnd, hTool, hSurface, hProps, hPEdit, hPBool, hDesc, hObj, hTabs: HWND;
  PropTab: Integer = 0;                     { 0 = 속성, 1 = 이벤트 }
  ObjSig: UnicodeString = '';
  DesignFont: HFONT = 0;
  FUIFont: HFONT = 0;
  FUIFontBold: HFONT = 0;                   { 카테고리 헤더용 볼드 글꼴 }
  ToolKinds: array of TCompKind;
  ToolBackend: UnicodeString = '#';
  ToolSel: Integer = 0;                     { 0 = 포인터, 1.. = 컴포넌트 종류+1 }
  Rows: array of TPropRow;
  EditRow: Integer = -1;
  EditShownAt: DWORD = 0;        { 편집 상자가 뜬 시각 (값 영역 더블클릭 판정용) }
  EditClickAt: DWORD = 0;        { 편집 상자 안 마지막 클릭 시각 }
  EditClickRow: Integer = -1;
  CustColors: array[0..15] of DWORD = ($FFFFFF, $FFFFFF, $FFFFFF, $FFFFFF,
    $FFFFFF, $FFFFFF, $FFFFFF, $FFFFFF, $FFFFFF, $FFFFFF, $FFFFFF, $FFFFFF,
    $FFFFFF, $FFFFFF, $FFFFFF, $FFFFFF);

type
  TChooseColorW = record
    lStructSize: DWORD;
    hwndOwner: HWND;
    hInstance: HINST;
    rgbResult: DWORD;
    lpCustColors: Pointer;
    Flags: DWORD;
    lCustData: LPARAM;
    lpfnHook: Pointer;
    lpTemplateName: PWideChar;
  end;

function ChooseColorW(var CC: TChooseColorW): BOOL; stdcall;
  external 'comdlg32.dll' name 'ChooseColorW';

var
  OldEditProc: Pointer = nil;

  DragMode: TDragMode = dmNone;
  DragHandle: Integer = -1;
  DragIdx: Integer = -1;
  DragStartX, DragStartY: Integer;           { 단위(96dpi) 좌표 }
  DragL, DragT, DragW, DragH: Integer;
  DragMoved: Boolean = False;
  DragPos: array of TPoint;
  BandOn: Boolean = False;
  BandX0, BandY0, BandX1, BandY1: Integer;
  PasteN: Integer = 0;

function S(X: Integer): Integer;
begin
  Result := MulDiv(X, Dpi, 96);
end;

function Un(X: Integer): Integer;
begin
  Result := MulDiv(X, 96, Dpi);
end;

function SnapV(V: Integer): Integer;
begin
  if V < 0 then Exit(0);
  Result := ((V + GRID div 2) div GRID) * GRID;
end;


{ ---------------------------------------------------------------- 현대적 GDI 도우미 }

const
  C_NONE   = $FFFFFFFF;
  C_BLUE   = $00D77800;     { RGB(0,120,215) }
  C_DARK   = $00404040;
  C_GRAY   = $00808080;
  C_LGRAY  = $00E1E1E1;
  C_WHITE  = $00FFFFFF;
  C_GREEN  = $003E8910;
  C_ORANGE = $000075D6;

{ 사각형 / 둥근 사각형. Fill, Line 에 C_NONE 을 주면 채우기 / 테두리를 생략한다. }
procedure GBox(dc: HDC; L, T, R, B: Integer; Fill, Line: COLORREF; Rad: Integer);
var
  pen, br, op, ob: HGDIOBJ;
begin
  if Line = C_NONE then pen := CreatePen(PS_NULL, 0, 0)
  else pen := CreatePen(PS_SOLID, 1, Line);
  if Fill = C_NONE then br := GetStockObject(NULL_BRUSH)
  else br := CreateSolidBrush(Fill);
  op := SelectObject(dc, pen);
  ob := SelectObject(dc, br);
  if Rad > 0 then RoundRect(dc, L, T, R, B, Rad, Rad)
  else Rectangle(dc, L, T, R, B);
  SelectObject(dc, ob);
  SelectObject(dc, op);
  DeleteObject(pen);
  if Fill <> C_NONE then DeleteObject(br);
end;

procedure GEll(dc: HDC; L, T, R, B: Integer; Fill, Line: COLORREF);
var
  pen, br, op, ob: HGDIOBJ;
begin
  if Line = C_NONE then pen := CreatePen(PS_NULL, 0, 0)
  else pen := CreatePen(PS_SOLID, 1, Line);
  if Fill = C_NONE then br := GetStockObject(NULL_BRUSH)
  else br := CreateSolidBrush(Fill);
  op := SelectObject(dc, pen);
  ob := SelectObject(dc, br);
  Ellipse(dc, L, T, R, B);
  SelectObject(dc, ob);
  SelectObject(dc, op);
  DeleteObject(pen);
  if Fill <> C_NONE then DeleteObject(br);
end;

procedure GLine(dc: HDC; X1, Y1, X2, Y2: Integer; Col: COLORREF; W: Integer);
var
  pen, op: HGDIOBJ;
begin
  if W < 1 then W := 1;
  pen := CreatePen(PS_SOLID, W, Col);
  op := SelectObject(dc, pen);
  MoveToEx(dc, X1, Y1, nil);
  LineTo(dc, X2, Y2);
  SelectObject(dc, op);
  DeleteObject(pen);
end;

{ 작은 꺾쇠(쉐브론). Dir: 0 아래, 1 오른쪽, 2 위 }
procedure GChevron(dc: HDC; CX, CY, Sz, Dir: Integer; Col: COLORREF);
var
  w: Integer;
begin
  w := S(1);
  if w < 1 then w := 1;
  case Dir of
    0:
      begin
        GLine(dc, CX - Sz, CY - Sz div 2, CX, CY + Sz div 2 + 1, Col, w);
        GLine(dc, CX, CY + Sz div 2 + 1, CX + Sz + 1, CY - Sz div 2 - 1, Col, w);
      end;
    1:
      begin
        GLine(dc, CX - Sz div 2, CY - Sz, CX + Sz div 2 + 1, CY, Col, w);
        GLine(dc, CX + Sz div 2 + 1, CY, CX - Sz div 2 - 1, CY + Sz + 1, Col, w);
      end;
  else
    begin
      GLine(dc, CX - Sz, CY + Sz div 2, CX, CY - Sz div 2 - 1, Col, w);
      GLine(dc, CX, CY - Sz div 2 - 1, CX + Sz + 1, CY + Sz div 2 + 1, Col, w);
    end;
  end;
end;

{ 도구상자 아이콘 (GDI 로 직접 그림, 16x16 격자를 Sz 픽셀로 확대). Kind < 0 이면 포인터. }
procedure DrawKindIcon(dc: HDC; Kind, X, Y, Sz: Integer);
  function Q(V: Integer): Integer;
  begin
    Result := MulDiv(V, Sz, 16);
  end;
var
  w, k: Integer;
  rt: TRect;
  t: UnicodeString;
begin
  w := S(1);
  if w < 1 then w := 1;
  if Kind < 0 then
  begin
    GLine(dc, X + Q(4), Y + Q(2), X + Q(4), Y + Q(13), C_BLUE, w * 2);
    GLine(dc, X + Q(4), Y + Q(2), X + Q(12), Y + Q(10), C_BLUE, w * 2);
    GLine(dc, X + Q(4), Y + Q(13), X + Q(7), Y + Q(10), C_BLUE, w * 2);
    GLine(dc, X + Q(7), Y + Q(10), X + Q(12), Y + Q(10), C_BLUE, w * 2);
    GLine(dc, X + Q(8), Y + Q(11), X + Q(10), Y + Q(15), C_BLUE, w * 2);
    Exit;
  end;
  rt.Left := X;
  rt.Top := Y;
  rt.Right := X + Sz;
  rt.Bottom := Y + Sz;
  case TCompKind(Kind) of
    ckButton:
      begin
        GBox(dc, X + Q(1), Y + Q(4), X + Q(15), Y + Q(13), RGB(243, 243, 243), C_GRAY, Q(4));
        GLine(dc, X + Q(5), Y + Q(8), X + Q(11), Y + Q(8), C_GRAY, w);
      end;
    ckLabel:
      begin
        t := 'A';
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, C_DARK);
        DrawTextW(dc, PWideChar(t), 1, rt, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
      end;
    ckEdit:
      begin
        GBox(dc, X + Q(1), Y + Q(4), X + Q(15), Y + Q(13), C_WHITE, C_GRAY, 0);
        GLine(dc, X + Q(4), Y + Q(6), X + Q(4), Y + Q(11), C_BLUE, w);
        GLine(dc, X + Q(7), Y + Q(8), X + Q(12), Y + Q(8), C_GRAY, w);
      end;
    ckMemo:
      begin
        GBox(dc, X + Q(2), Y + Q(2), X + Q(14), Y + Q(14), C_WHITE, C_GRAY, 0);
        GLine(dc, X + Q(4), Y + Q(5), X + Q(12), Y + Q(5), C_GRAY, w);
        GLine(dc, X + Q(4), Y + Q(8), X + Q(12), Y + Q(8), C_GRAY, w);
        GLine(dc, X + Q(4), Y + Q(11), X + Q(9), Y + Q(11), C_GRAY, w);
      end;
    ckCheckBox:
      begin
        GBox(dc, X + Q(2), Y + Q(2), X + Q(14), Y + Q(14), C_WHITE, C_BLUE, Q(3));
        GLine(dc, X + Q(4), Y + Q(8), X + Q(7), Y + Q(11), C_BLUE, w * 2);
        GLine(dc, X + Q(7), Y + Q(11), X + Q(12), Y + Q(5), C_BLUE, w * 2);
      end;
    ckListBox:
      begin
        GBox(dc, X + Q(2), Y + Q(2), X + Q(14), Y + Q(14), C_WHITE, C_GRAY, 0);
        GBox(dc, X + Q(3), Y + Q(3), X + Q(13), Y + Q(6), C_BLUE, C_BLUE, 0);
        GLine(dc, X + Q(4), Y + Q(9), X + Q(12), Y + Q(9), C_GRAY, w);
        GLine(dc, X + Q(4), Y + Q(12), X + Q(12), Y + Q(12), C_GRAY, w);
      end;
    ckComboBox:
      begin
        GBox(dc, X + Q(1), Y + Q(4), X + Q(15), Y + Q(13), C_WHITE, C_GRAY, 0);
        GLine(dc, X + Q(3), Y + Q(8), X + Q(8), Y + Q(8), C_GRAY, w);
        GChevron(dc, X + Q(12), Y + Q(8), Q(2), 0, C_BLUE);
      end;
    ckGroupBox:
      begin
        GBox(dc, X + Q(2), Y + Q(4), X + Q(14), Y + Q(14), C_NONE, C_GRAY, Q(3));
        GLine(dc, X + Q(4), Y + Q(4), X + Q(8), Y + Q(4), C_BLUE, w * 2);
      end;
    ckPanel:
      GBox(dc, X + Q(2), Y + Q(3), X + Q(14), Y + Q(13), RGB(232, 240, 250), C_GRAY, 0);
    ckRadioButton:
      begin
        GEll(dc, X + Q(2), Y + Q(2), X + Q(14), Y + Q(14), C_WHITE, C_BLUE);
        GEll(dc, X + Q(5), Y + Q(5), X + Q(11), Y + Q(11), C_BLUE, C_BLUE);
      end;
    ckProgressBar:
      begin
        GBox(dc, X + Q(1), Y + Q(6), X + Q(15), Y + Q(11), C_WHITE, C_GRAY, Q(2));
        GBox(dc, X + Q(2), Y + Q(7), X + Q(9), Y + Q(10), C_GREEN, C_GREEN, 0);
      end;
    ckTrackBar:
      begin
        GLine(dc, X + Q(2), Y + Q(8), X + Q(14), Y + Q(8), C_GRAY, w * 2);
        GBox(dc, X + Q(6), Y + Q(4), X + Q(10), Y + Q(13), C_BLUE, C_BLUE, Q(2));
      end;
    ckTreeView:
      begin
        GLine(dc, X + Q(4), Y + Q(3), X + Q(4), Y + Q(13), C_GRAY, w);
        GLine(dc, X + Q(4), Y + Q(4), X + Q(8), Y + Q(4), C_GRAY, w);
        GLine(dc, X + Q(4), Y + Q(8), X + Q(8), Y + Q(8), C_GRAY, w);
        GLine(dc, X + Q(4), Y + Q(12), X + Q(8), Y + Q(12), C_GRAY, w);
        GBox(dc, X + Q(8), Y + Q(2), X + Q(14), Y + Q(6), C_BLUE, C_BLUE, 0);
        GLine(dc, X + Q(9), Y + Q(8), X + Q(14), Y + Q(8), C_GRAY, w);
        GLine(dc, X + Q(9), Y + Q(12), X + Q(14), Y + Q(12), C_GRAY, w);
      end;
    ckListView:
      begin
        GBox(dc, X + Q(1), Y + Q(3), X + Q(15), Y + Q(14), C_WHITE, C_GRAY, 0);
        GBox(dc, X + Q(1), Y + Q(3), X + Q(15), Y + Q(6), C_LGRAY, C_GRAY, 0);
        GLine(dc, X + Q(6), Y + Q(3), X + Q(6), Y + Q(14), C_GRAY, w);
        GLine(dc, X + Q(2), Y + Q(9), X + Q(14), Y + Q(9), C_LGRAY, w);
        GLine(dc, X + Q(2), Y + Q(12), X + Q(14), Y + Q(12), C_LGRAY, w);
      end;
    ckTabControl:
      begin
        GBox(dc, X + Q(1), Y + Q(6), X + Q(15), Y + Q(14), C_WHITE, C_GRAY, 0);
        GBox(dc, X + Q(2), Y + Q(3), X + Q(7), Y + Q(7), C_WHITE, C_GRAY, 0);
        GLine(dc, X + Q(3), Y + Q(6), X + Q(6), Y + Q(6), C_WHITE, w);
        GLine(dc, X + Q(8), Y + Q(5), X + Q(13), Y + Q(5), C_GRAY, w);
      end;
    ckDateTime, ckMonthCalendar:
      begin
        GBox(dc, X + Q(2), Y + Q(3), X + Q(14), Y + Q(14), C_WHITE, C_GRAY, Q(2));
        GBox(dc, X + Q(2), Y + Q(3), X + Q(14), Y + Q(6), C_BLUE, C_BLUE, 0);
        for k := 0 to 2 do
          GBox(dc, X + Q(4 + k * 3), Y + Q(8), X + Q(6 + k * 3), Y + Q(10), C_GRAY, C_GRAY, 0);
        for k := 0 to 2 do
          GBox(dc, X + Q(4 + k * 3), Y + Q(11), X + Q(6 + k * 3), Y + Q(13), C_LGRAY, C_LGRAY, 0);
      end;
    ckNumeric:
      begin
        GBox(dc, X + Q(1), Y + Q(4), X + Q(15), Y + Q(13), C_WHITE, C_GRAY, 0);
        GLine(dc, X + Q(10), Y + Q(5), X + Q(10), Y + Q(12), C_LGRAY, w);
        GChevron(dc, X + Q(12), Y + Q(7), Q(1), 2, C_BLUE);
        GChevron(dc, X + Q(12), Y + Q(10), Q(1), 0, C_BLUE);
        GLine(dc, X + Q(3), Y + Q(8), X + Q(8), Y + Q(8), C_GRAY, w);
      end;
    ckRichText:
      begin
        GBox(dc, X + Q(2), Y + Q(2), X + Q(14), Y + Q(14), C_WHITE, C_GRAY, 0);
        GLine(dc, X + Q(4), Y + Q(5), X + Q(10), Y + Q(5), C_BLUE, w * 2);
        GLine(dc, X + Q(4), Y + Q(8), X + Q(12), Y + Q(8), C_GRAY, w);
        GLine(dc, X + Q(4), Y + Q(11), X + Q(9), Y + Q(11), C_ORANGE, w * 2);
      end;
    ckDataGridView:
      begin
        GBox(dc, X + Q(1), Y + Q(2), X + Q(15), Y + Q(14), C_WHITE, C_GRAY, 0);
        GBox(dc, X + Q(1), Y + Q(2), X + Q(15), Y + Q(5), C_LGRAY, C_GRAY, 0);
        GLine(dc, X + Q(6), Y + Q(2), X + Q(6), Y + Q(14), C_GRAY, w);
        GLine(dc, X + Q(11), Y + Q(2), X + Q(11), Y + Q(14), C_GRAY, w);
        GLine(dc, X + Q(1), Y + Q(8), X + Q(15), Y + Q(8), C_GRAY, w);
        GLine(dc, X + Q(1), Y + Q(11), X + Q(15), Y + Q(11), C_GRAY, w);
      end;
    ckPictureBox:
      begin
        GBox(dc, X + Q(1), Y + Q(2), X + Q(15), Y + Q(14), C_WHITE, C_GRAY, 0);
        GEll(dc, X + Q(9), Y + Q(4), X + Q(13), Y + Q(8), C_ORANGE, C_ORANGE);
        GLine(dc, X + Q(2), Y + Q(13), X + Q(6), Y + Q(8), C_GREEN, w * 2);
        GLine(dc, X + Q(6), Y + Q(8), X + Q(9), Y + Q(12), C_GREEN, w * 2);
        GLine(dc, X + Q(9), Y + Q(12), X + Q(11), Y + Q(10), C_GREEN, w * 2);
        GLine(dc, X + Q(11), Y + Q(10), X + Q(14), Y + Q(13), C_GREEN, w * 2);
      end;
    ckMaskedTextBox:
      begin
        GBox(dc, X + Q(1), Y + Q(4), X + Q(15), Y + Q(13), C_WHITE, C_GRAY, 0);
        t := '#';
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, C_BLUE);
        DrawTextW(dc, PWideChar(t), 1, rt, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
      end;
    ckCheckedListBox:
      begin
        GBox(dc, X + Q(1), Y + Q(2), X + Q(15), Y + Q(14), C_WHITE, C_GRAY, 0);
        GBox(dc, X + Q(3), Y + Q(4), X + Q(7), Y + Q(8), C_BLUE, C_BLUE, 0);
        GBox(dc, X + Q(3), Y + Q(9), X + Q(7), Y + Q(13), C_WHITE, C_GRAY, 0);
        GLine(dc, X + Q(9), Y + Q(6), X + Q(13), Y + Q(6), C_GRAY, w);
        GLine(dc, X + Q(9), Y + Q(11), X + Q(13), Y + Q(11), C_GRAY, w);
      end;
    ckLinkLabel:
      begin
        t := 'A';
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, C_BLUE);
        DrawTextW(dc, PWideChar(t), 1, rt, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
        GLine(dc, X + Q(3), Y + Q(13), X + Q(13), Y + Q(13), C_BLUE, w);
      end;
  else
    begin
      GBox(dc, X + Q(2), Y + Q(2), X + Q(14), Y + Q(14), C_NONE, C_GRAY, Q(3));
      GLine(dc, X + Q(8), Y + Q(5), X + Q(8), Y + Q(11), C_GRAY, w);
      GLine(dc, X + Q(5), Y + Q(8), X + Q(11), Y + Q(8), C_GRAY, w);
    end;
  end;
end;

{ 도구상자 항목: 아이콘 + 이름 }
procedure DrawToolItem(dis: PDrawItemStruct);
var
  rc, rt: TRect;
  br: HBRUSH;
  sel: Boolean;
  k, ki: Integer;
  nm: UnicodeString;
  old: HGDIOBJ;
begin
  if dis^.itemID = UINT(-1) then Exit;
  rc := dis^.rcItem;
  sel := (dis^.itemState and ODS_SELECTED) <> 0;
  if sel then br := CreateSolidBrush(RGB(204, 228, 247))
  else br := CreateSolidBrush(RGB(255, 255, 255));
  FillRect(dis^.hDC, rc, br);
  DeleteObject(br);
  if sel then GBox(dis^.hDC, rc.Left, rc.Top, rc.Left + S(3), rc.Bottom, C_BLUE, C_BLUE, 0);
  k := -2;
  nm := '';
  ki := Integer(dis^.itemID);
  if ki = 0 then
  begin
    k := -1;
    nm := '선택 (포인터)';
  end
  else if (ki - 1 >= 0) and (ki - 1 <= High(ToolKinds)) then
  begin
    k := Ord(ToolKinds[ki - 1]);
    nm := KindName[ToolKinds[ki - 1]];
  end;
  old := SelectObject(dis^.hDC, FUIFont);
  if k <> -2 then
    DrawKindIcon(dis^.hDC, k, rc.Left + S(12), rc.Top + (rc.Bottom - rc.Top - S(16)) div 2, S(16));
  SetBkMode(dis^.hDC, TRANSPARENT);
  SetTextColor(dis^.hDC, RGB(32, 32, 32));
  rt := rc;
  rt.Left := rc.Left + S(40);
  DrawTextW(dis^.hDC, PWideChar(nm), Length(nm), rt,
    DT_SINGLELINE or DT_NOPREFIX or DT_VCENTER or DT_END_ELLIPSIS);
  SelectObject(dis^.hDC, old);
end;

{ ---------------------------------------------------------------- 좌표 }

function TitleH: Integer;
begin
  Result := S(32);
end;

function OrgX: Integer;
begin
  Result := S(24);
end;

function OrgY: Integer;
begin
  Result := S(24) + TitleH;
end;

function CompRectPx(const C: TComp): TRect;
begin
  Result.Left := OrgX + S(C.Left);
  Result.Top := OrgY + S(C.Top);
  Result.Right := Result.Left + S(C.Width);
  Result.Bottom := Result.Top + S(C.Height);
end;

function FormRectPx: TRect;
begin
  Result.Left := OrgX;
  Result.Top := OrgY;
  Result.Right := OrgX + S(Model.Width);
  Result.Bottom := OrgY + S(Model.Height);
end;

{ 핸들 번호: 0 좌상 1 상 2 우상 3 좌 4 우 5 좌하 6 하 7 우하 }
function HandleRect(I: Integer; const R: TRect): TRect;
var
  cx, cy, hs: Integer;
begin
  hs := S(3);
  cx := (R.Left + R.Right) div 2;
  cy := (R.Top + R.Bottom) div 2;
  case I of
    0: begin cx := R.Left; cy := R.Top; end;
    1: cy := R.Top;
    2: begin cx := R.Right; cy := R.Top; end;
    3: cx := R.Left;
    4: cx := R.Right;
    5: begin cx := R.Left; cy := R.Bottom; end;
    6: cy := R.Bottom;
    7: begin cx := R.Right; cy := R.Bottom; end;
  end;
  Result.Left := cx - hs;
  Result.Top := cy - hs;
  Result.Right := cx + hs + 1;
  Result.Bottom := cy + hs + 1;
end;

function HitHandle(const R: TRect; X, Y: Integer; FormOnly: Boolean): Integer;
var
  i: Integer;
  hr: TRect;
  pt: TPoint;
begin
  pt.X := X;
  pt.Y := Y;
  for i := 0 to 7 do
  begin
    if FormOnly and not (i in [4, 6, 7]) then Continue;
    hr := HandleRect(i, R);
    InflateRect(hr, S(2), S(2));
    if PtInRect(hr, pt) then Exit(i);
  end;
  Result := -1;
end;

function HitComp(X, Y: Integer): Integer;
var
  i: Integer;
  r: TRect;
  pt: TPoint;
begin
  pt.X := X;
  pt.Y := Y;
  for i := Model.Count - 1 downto 0 do
  begin
    r := CompRectPx(Model.Comps[i]);
    if PtInRect(r, pt) then Exit(i);
  end;
  Result := -1;
end;

{ ---------------------------------------------------------------- 속성 검사기 }

function BoolStr(B: Boolean): UnicodeString;
begin
  if B then Result := 'True' else Result := 'False';
end;

{ 속성 설명 (설명 영역에 표시). 숫자 범위는 여기에 안내한다. }
function PropDesc(const K: UnicodeString): UnicodeString;
begin
  if K = 'Name' then Result := '컴포넌트 이름. 코드에서 이 이름으로 참조합니다.'
  else if K = 'Caption' then Result := '표시 텍스트. 종류에 따라 열 이름/탭 이름/입력 마스크로 쓰입니다.'
  else if K = 'Left' then Result := '폼 왼쪽에서의 거리(px, 0 이상).'
  else if K = 'Top' then Result := '폼 위쪽에서의 거리(px, 0 이상).'
  else if K = 'Width' then Result := '너비(px). 컴포넌트는 4 이상, 폼은 40 이상.'
  else if K = 'Height' then Result := '높이(px). 컴포넌트는 4 이상, 폼은 40 이상.'
  else if K = 'Checked' then Result := '초기 체크 상태.'
  else if K = 'Enabled' then Result := 'False 이면 실행 시 비활성(회색) 상태로 시작합니다.'
  else if K = 'Visible' then Result := 'False 이면 실행 시 숨겨진 상태로 시작합니다.'
  else if K = 'FontSize' then Result := '글꼴 크기(pt). 0 이면 기본 글꼴, 그 외 6-72.'
  else if K = 'Value' then Result := '초기 값(0 이상).'
  else if K = 'Max' then Result := '최대 값(1 이상).'
  else if K = 'WinClass' then Result := '사용자 컨트롤의 윈도우 클래스 또는 형식 이름.'
  else if K = 'LibPath' then Result := '사용자 컨트롤이 들어 있는 DLL / 어셈블리 경로.'
  else if K = 'StyleHex' then Result := '윈도우 스타일(16진수). 비우면 기본값.'
  else if K = 'ForeColor' then Result := '글자 색상. #RRGGBB 또는 색상 이름(red 등), 비우면 기본. 더블클릭하면 색상 선택 대화상자가 열립니다.'
  else if K = 'BackColor' then Result := '배경 색상. #RRGGBB 또는 색상 이름, 비우면 기본. 더블클릭하면 색상 선택 대화상자가 열립니다.'
  else if K = 'FontName' then Result := '글꼴 이름. 비우면 기본 글꼴(Segoe UI).'
  else if K = 'FontBold' then Result := '굵은 글꼴 여부.'
  else if K = 'TextAlign' then Result := '텍스트 정렬(Left/Center/Right).'
  else if K = 'Items' then Result := '목록 항목. | 로 구분합니다. 예: Apple|Banana|Cherry'
  else if K = 'ReadOnly' then Result := '읽기 전용 여부. ComboBox 는 드롭다운 목록 전용이 됩니다.'
  else if K = 'MaxLength' then Result := '최대 입력 길이. 0 이면 제한 없음.'
  else if K = 'TabStop' then Result := 'Tab 키로 포커스를 받을지 여부.'
  else if Pos('Event:', K) = 1 then Result := Copy(K, 7, MaxInt) + ' 이벤트 핸들러 이름. 비우면 연결 해제. 더블클릭하면 핸들러를 만들거나 소스로 이동합니다.'
  else if Pos('FormEvent:', K) = 1 then Result := '폼 ' + Copy(K, 11, MaxInt) + ' 이벤트 핸들러 이름. 비우면 연결 해제. 더블클릭하면 핸들러를 만들거나 소스로 이동합니다.'
  else if K = 'Handler' then Result := '이벤트 핸들러 이름. 더블클릭하면 핸들러를 만들거나 소스로 이동합니다.'
  else if K = 'Type' then Result := '컴포넌트 종류(읽기 전용).'
  else if K = 'TabOrder' then Result := '탭 순서 = 겹침 순서(읽기 전용). PageUp/PageDown 으로 바꿉니다.'
  else if K = 'Parent' then Result := '소속 틀 또는 폼(읽기 전용). .NET 백엔드에서 실제 부모가 됩니다.'
  else Result := '';
end;

procedure AddRowK(const K, Lb, V: UnicodeString; RK: TRowKind);
begin
  SetLength(Rows, Length(Rows) + 1);
  Rows[High(Rows)].Key := K;
  Rows[High(Rows)].Lbl := Lb;
  Rows[High(Rows)].Value := V;
  Rows[High(Rows)].Desc := PropDesc(K);
  Rows[High(Rows)].Kind := RK;
end;

procedure AddRow(const K, Lb, V: UnicodeString);
begin
  AddRowK(K, Lb, V, rkNormal);
end;

procedure AddHeader(const Lb: UnicodeString);
begin
  AddRowK('', Lb, '', rkHeader);
end;

procedure AddReadOnly(const K, Lb, V: UnicodeString);
begin
  AddRowK(K, Lb, V, rkReadOnly);
end;

procedure AddBoolRow(const K, Lb: UnicodeString; B: Boolean);
begin
  AddRowK(K, Lb, BoolStr(B), rkBool);
end;

procedure AddChoiceRow(const K, Lb, V: UnicodeString);
begin
  AddRowK(K, Lb, V, rkChoice);
end;

function AlignStr(A: Integer): UnicodeString;
begin
  case A of
    1: Result := 'Center';
    2: Result := 'Right';
  else
    Result := 'Left';
  end;
end;

{ 설명 영역 갱신. RowIdx < 0 이면 기본 안내를 표시한다. }
procedure UpdateDesc(RowIdx: Integer);
var
  t: UnicodeString;
begin
  if hDesc = 0 then Exit;
  if (RowIdx >= 0) and (RowIdx <= High(Rows)) then
  begin
    t := Rows[RowIdx].Lbl;
    if Rows[RowIdx].Desc <> '' then t := t + #13#10 + Rows[RowIdx].Desc;
  end
  else if PropTab = 1 then
    t := '이벤트' + #13#10 + '핸들러 행을 더블클릭하면 핸들러를 만들거나 소스로 이동합니다.'
  else
    t := '속성' + #13#10 + '행을 선택하면 설명이 표시됩니다. Boolean 속성은 더블클릭으로 토글됩니다.';
  SetWindowTextW(hDesc, PWideChar(t));
end;

{ 컴포넌트를 완전히 감싸는 가장 작은 틀의 이름. 없으면 폼 이름. }
function ParentName(Idx: Integer): UnicodeString;
var
  j, best: Integer;
  a, bestA: Int64;
  c, f: TComp;
begin
  Result := Model.Name;
  c := Model.Comps[Idx];
  best := -1;
  bestA := 0;
  for j := 0 to Idx - 1 do
  begin
    f := Model.Comps[j];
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
  if best >= 0 then Result := Model.Comps[best].Name;
end;

procedure RefreshObjCombo;
var
  sig, nm: UnicodeString;
  i, want: Integer;
begin
  if hObj = 0 then Exit;
  sig := '';
  if Model <> nil then
  begin
    sig := Model.Name + ': Form';
    for i := 0 to Model.Count - 1 do
      sig := sig + #1 + Model.Comps[i].Name + ': ' + KindName[Model.Comps[i].Kind];
  end;
  if sig <> ObjSig then
  begin
    ObjSig := sig;
    SendMessageW(hObj, CB_RESETCONTENT, 0, 0);
    if Model <> nil then
    begin
      nm := Model.Name + ': Form';
      SendMessageW(hObj, CB_ADDSTRING, 0, LPARAM(PWideChar(nm)));
      for i := 0 to Model.Count - 1 do
      begin
        nm := Model.Comps[i].Name + ': ' + KindName[Model.Comps[i].Kind];
        SendMessageW(hObj, CB_ADDSTRING, 0, LPARAM(PWideChar(nm)));
      end;
    end;
  end;
  want := -1;
  if Model <> nil then want := Model.Sel + 1;
  SendMessageW(hObj, CB_SETCURSEL, WPARAM(want), 0);
end;

procedure RebuildProps;
var
  i, hc, j: Integer;
  c: TComp;
  evs: TWideArray;
  hh: UnicodeString;
begin
  SetLength(Rows, 0);
  if Model <> nil then
  begin
    if (Model.Sel < 0) or (Model.Sel > Model.Count - 1) then
    begin
      Model.Sel := -1;
      if PropTab = 1 then
      begin
        AddHeader('Events');
        evs := FormEventNames;
        for j := 0 to High(evs) do
        begin
          hh := EventHandlerOf(Model.FormEvents, evs[j]);
          if hh <> '' then
            AddRow('FormEvent:' + evs[j], evs[j] + ' (연결됨)', hh)
          else
            AddRow('FormEvent:' + evs[j], evs[j], hh);
        end;
        AddReadOnly('', 'Hint', '이벤트 행 더블클릭: 핸들러 생성/소스 이동');
      end
      else
      begin
        AddHeader('Design');
        AddRow('Name', 'Name (Form)', Model.Name);
        AddReadOnly('Type', 'Type', 'Form');
        AddHeader('Appearance');
        AddRow('Caption', 'Caption', Model.Caption);
        AddHeader('Layout');
        AddRow('Width', 'Width', IntToStr(Model.Width));
        AddRow('Height', 'Height', IntToStr(Model.Height));
        AddHeader('Info');
        hc := 0;
        evs := FormEventNames;
        for j := 0 to High(evs) do
          if EventHandlerOf(Model.FormEvents, evs[j]) <> '' then Inc(hc);
        for i := 0 to Model.Count - 1 do
        begin
          evs := EventsForKind(Model.Comps[i].Kind);
          for j := 0 to High(evs) do
            if CompEventHandler(Model.Comps[i], evs[j]) <> '' then Inc(hc);
        end;
        AddReadOnly('', 'Components', IntToStr(Model.Count));
        AddReadOnly('', 'Handlers', IntToStr(hc));
        AddReadOnly('', 'Backend', Model.Backend);
      end;
    end
    else
    begin
      c := Model.Comps[Model.Sel];
      if PropTab = 1 then
      begin
        { 이벤트 탭: 백엔드가 지원하는 이벤트 행 목록 }
        AddHeader('Events');
        if KindHasEvent(c.Kind) then
        begin
          evs := EventsForKind(c.Kind);
          for j := 0 to High(evs) do
          begin
            if not EventSupported(Model.Backend, c.Kind, evs[j]) then Continue;
            hh := CompEventHandler(c, evs[j]);
            if hh <> '' then
              AddRow('Event:' + evs[j], evs[j] + ' (연결됨)', hh)
            else
              AddRow('Event:' + evs[j], evs[j], hh);
          end;
          AddReadOnly('', 'Hint', '이벤트 행 더블클릭: 핸들러 생성/소스 이동');
        end
        else
          AddReadOnly('', 'Event', '이 컴포넌트에는 이벤트가 없습니다');
      end
      else
      begin
        AddHeader('Design');
        AddRow('Name', 'Name', c.Name);
        AddReadOnly('Type', 'Type', KindName[c.Kind]);
        AddReadOnly('TabOrder', 'Tab order', IntToStr(Model.Sel));
        AddReadOnly('Parent', 'Parent', ParentName(Model.Sel));
        AddHeader('Appearance');
        if KindHasCaption(c.Kind) then
        begin
          case c.Kind of
            ckEdit, ckMemo, ckComboBox, ckRichText, ckLinkLabel: AddRow('Caption', 'Text', c.Caption);
            ckListView, ckDataGridView: AddRow('Caption', 'Columns (a,b,c)', c.Caption);
            ckMaskedTextBox: AddRow('Caption', 'Mask', c.Caption);
            ckTabControl: AddRow('Caption', 'Tabs (a,b,c)', c.Caption);
            ckCustom: AddRow('Caption', 'Text / ProgID', c.Caption);
          else
            AddRow('Caption', 'Caption', c.Caption);
          end;
        end;
        if PropSupported(Model.Backend, c.Kind, 'ForeColor') then
          AddRow('ForeColor', 'ForeColor', c.ForeColor);
        if PropSupported(Model.Backend, c.Kind, 'BackColor') then
          AddRow('BackColor', 'BackColor', c.BackColor);
        if PropSupported(Model.Backend, c.Kind, 'FontName') then
          AddRow('FontName', 'Font name', c.FontName);
        AddRow('FontSize', 'Font size (pt)', IntToStr(c.FontSize));
        if PropSupported(Model.Backend, c.Kind, 'FontBold') then
          AddBoolRow('FontBold', 'Font bold', c.FontBold);
        if PropSupported(Model.Backend, c.Kind, 'TextAlign') then
          AddChoiceRow('TextAlign', 'TextAlign', AlignStr(c.TextAlign));
        AddHeader('Layout');
        AddRow('Left', 'Left', IntToStr(c.Left));
        AddRow('Top', 'Top', IntToStr(c.Top));
        AddRow('Width', 'Width', IntToStr(c.Width));
        AddRow('Height', 'Height', IntToStr(c.Height));
        AddHeader('Behavior');
        AddBoolRow('Enabled', 'Enabled', c.Enabled);
        AddBoolRow('Visible', 'Visible', c.Visible);
        if PropSupported(Model.Backend, c.Kind, 'TabStop') then
          AddBoolRow('TabStop', 'TabStop', c.TabStop);
        if PropSupported(Model.Backend, c.Kind, 'ReadOnly') then
          AddBoolRow('ReadOnly', 'ReadOnly', c.ReadOnly);
        if c.Kind in [ckCheckBox, ckRadioButton] then AddBoolRow('Checked', 'Checked', c.Checked);
        if KindHasValue(c.Kind) or PropSupported(Model.Backend, c.Kind, 'Items') or
          PropSupported(Model.Backend, c.Kind, 'MaxLength') then
        begin
          AddHeader('Data');
          if KindHasValue(c.Kind) then
          begin
            AddRow('Value', 'Value', IntToStr(c.Value));
            AddRow('Max', 'Max', IntToStr(c.MaxV));
          end;
          if PropSupported(Model.Backend, c.Kind, 'Items') then
            AddRow('Items', 'Items (a|b|c)', c.Items);
          if PropSupported(Model.Backend, c.Kind, 'MaxLength') then
            AddRow('MaxLength', 'MaxLength', IntToStr(c.MaxLength));
        end;
        if c.Kind = ckCustom then
        begin
          AddHeader('Custom');
          AddRow('WinClass', 'Class (.NET/Java: 형식 이름)', c.WinClass);
          AddRow('LibPath', 'Library (DLL / 어셈블리)', c.LibPath);
          AddRow('StyleHex', 'Style (16진수)', c.StyleHex);
        end;
      end;
    end;
  end;
  RefreshObjCombo;
  SendMessageW(hProps, LB_RESETCONTENT, 0, 0);
  for i := 0 to High(Rows) do
    SendMessageW(hProps, LB_ADDSTRING, 0, LPARAM(i));
  UpdateDesc(-1);
end;

procedure Changed;
begin
  if Assigned(OnDesignChanged) then OnDesignChanged();
end;

function ApplyProp(RowIdx: Integer; const T: UnicodeString): Boolean;
var
  k, oldName, sfx, ev: UnicodeString;
  v, idx, j: Integer;
  evs: TWideArray;
  c: ^TComp;
  tt: UnicodeString;
begin
  Result := False;
  if (Model = nil) or (RowIdx < 0) or (RowIdx > High(Rows)) then Exit;
  if Rows[RowIdx].Kind in [rkHeader, rkReadOnly] then Exit;
  k := Rows[RowIdx].Key;
  tt := Trim(OneLine(T));
  if Model.Sel < 0 then
  begin
    if k = 'Name' then
    begin
      if not IsValidIdent(tt) or (Model.IndexOfName(tt) >= 0) then Exit;
      Model.Name := tt;
    end
    else if k = 'Caption' then Model.Caption := tt
    else if Pos('FormEvent:', k) = 1 then
    begin
      if (tt <> '') and not IsValidIdent(tt) then Exit;
      SetEventHandler(Model.FormEvents, Copy(k, 11, MaxInt), tt);
    end
    else if k = 'Width' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 40 then Exit;
      Model.Width := v;
    end
    else if k = 'Height' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 40 then Exit;
      Model.Height := v;
    end
    else Exit;
  end
  else
  begin
    c := @Model.Comps[Model.Sel];
    if k = 'Name' then
    begin
      idx := Model.IndexOfName(tt);
      if not IsValidIdent(tt) then Exit;
      if (idx >= 0) and (idx <> Model.Sel) then Exit;
      if LowerCase(tt) = LowerCase(Model.Name) then Exit;
      oldName := c^.Name;
      sfx := KindEventSuffix(c^.Kind);
      if c^.Handler = oldName + sfx then c^.Handler := tt + sfx;   { 기본 이름 핸들러는 같이 변경 }
      evs := EventsForKind(c^.Kind);
      for j := 0 to High(evs) do
      begin
        ev := CompEventHandler(c^, evs[j]);
        if ev = oldName + '_' + evs[j] then
          SetCompEventHandler(c^, evs[j], tt + '_' + evs[j]);
      end;
      c^.Name := tt;
    end
    else if k = 'Caption' then c^.Caption := tt
    else if k = 'Left' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 0 then Exit;
      c^.Left := v;
    end
    else if k = 'Top' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 0 then Exit;
      c^.Top := v;
    end
    else if k = 'Width' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 4 then Exit;
      c^.Width := v;
    end
    else if k = 'Height' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 4 then Exit;
      c^.Height := v;
    end
    else if k = 'Value' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 0 then Exit;
      c^.Value := v;
    end
    else if k = 'Max' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 1 then Exit;
      c^.MaxV := v;
    end
    else if k = 'WinClass' then c^.WinClass := tt
    else if k = 'LibPath' then c^.LibPath := tt
    else if k = 'StyleHex' then
    begin
      if (tt <> '') and (StrToInt64Def('$' + tt, -1) < 0) then Exit;
      c^.StyleHex := tt;
    end
    else if k = 'Checked' then
      c^.Checked := (LowerCase(tt) = 'true') or (tt = '1') or (LowerCase(tt) = 'yes')
    else if k = 'Enabled' then
      c^.Enabled := (LowerCase(tt) = 'true') or (tt = '1') or (LowerCase(tt) = 'yes')
    else if k = 'Visible' then
      c^.Visible := (LowerCase(tt) = 'true') or (tt = '1') or (LowerCase(tt) = 'yes')
    else if k = 'FontSize' then
    begin
      v := StrToIntDef(tt, -1);
      if (v <> 0) and ((v < 6) or (v > 72)) then Exit;
      c^.FontSize := v;
    end
    else if k = 'Handler' then
    begin
      if (tt <> '') and not IsValidIdent(tt) then Exit;
      c^.Handler := tt;
    end
    else if Pos('Event:', k) = 1 then
    begin
      if (tt <> '') and not IsValidIdent(tt) then Exit;
      SetCompEventHandler(c^, Copy(k, 7, MaxInt), tt);
    end
    else if k = 'ForeColor' then
    begin
      if (tt <> '') and (NormalizeColor(tt) = '') then Exit;
      c^.ForeColor := NormalizeColor(tt);
    end
    else if k = 'BackColor' then
    begin
      if (tt <> '') and (NormalizeColor(tt) = '') then Exit;
      c^.BackColor := NormalizeColor(tt);
    end
    else if k = 'FontName' then c^.FontName := tt
    else if k = 'FontBold' then
      c^.FontBold := (LowerCase(tt) = 'true') or (tt = '1') or (LowerCase(tt) = 'yes')
    else if k = 'TextAlign' then
    begin
      if (LowerCase(tt) = 'left') or (tt = '0') then c^.TextAlign := 0
      else if (LowerCase(tt) = 'center') or (tt = '1') then c^.TextAlign := 1
      else if (LowerCase(tt) = 'right') or (tt = '2') then c^.TextAlign := 2
      else Exit;
    end
    else if k = 'Items' then c^.Items := tt
    else if k = 'ReadOnly' then
      c^.ReadOnly := (LowerCase(tt) = 'true') or (tt = '1') or (LowerCase(tt) = 'yes')
    else if k = 'MaxLength' then
    begin
      v := StrToIntDef(tt, -1);
      if v < 0 then Exit;
      c^.MaxLength := v;
    end
    else if k = 'TabStop' then
      c^.TabStop := (LowerCase(tt) = 'true') or (tt = '1') or (LowerCase(tt) = 'yes')
    else Exit;
  end;
  Model.Commit;
  Changed;
  RebuildProps;
  InvalidateRect(hSurface, nil, False);
  Result := True;
end;

procedure EndEdit(Apply: Boolean);
var
  row, n: Integer;
  buf: UnicodeString;
begin
  if EditRow < 0 then Exit;
  row := EditRow;
  EditRow := -1;
  if (row <= High(Rows)) and (Rows[row].Kind in [rkBool, rkChoice]) then
  begin
    n := GetWindowTextLengthW(hPBool);
    SetLength(buf, n);
    if n > 0 then GetWindowTextW(hPBool, PWideChar(buf), n + 1);
  end
  else
  begin
    n := GetWindowTextLengthW(hPEdit);
    SetLength(buf, n);
    if n > 0 then GetWindowTextW(hPEdit, PWideChar(buf), n + 1);
  end;
  ShowWindow(hPEdit, SW_HIDE);
  ShowWindow(hPBool, SW_HIDE);
  SendMessageW(hProps, LB_SETCURSEL, WPARAM(-1), 0);        { 같은 항목을 다시 눌러도 편집되도록 }
  if Apply then
  begin
    if not ApplyProp(row, buf) then MessageBeep(MB_ICONEXCLAMATION);
  end;
  SetFocus(hSurface);
end;

procedure BeginEdit(RowIdx: Integer);
var
  r: TRect;
  pt: TPoint;
  colX: Integer;
begin
  EndEdit(True);
  if (RowIdx < 0) or (RowIdx > High(Rows)) then Exit;
  UpdateDesc(RowIdx);
  if Rows[RowIdx].Kind in [rkHeader, rkReadOnly] then Exit;   { 선택/편집 불가, 설명만 표시 }
  SendMessageW(hProps, LB_GETITEMRECT, RowIdx, LPARAM(@r));
  colX := (r.Right - r.Left) * 42 div 100;
  pt.X := r.Left + colX;
  pt.Y := r.Top;
  MapWindowPoints(hProps, hParentWnd, pt, 1);
  EditRow := RowIdx;
  EditShownAt := GetTickCount;
  EditClickAt := 0;
  EditClickRow := -1;
  if Rows[RowIdx].Kind in [rkBool, rkChoice] then
  begin
    SendMessageW(hPBool, CB_RESETCONTENT, 0, 0);
    if Rows[RowIdx].Kind = rkChoice then
    begin
      SendMessageW(hPBool, CB_ADDSTRING, 0, LPARAM(PWideChar(UnicodeString('Left'))));
      SendMessageW(hPBool, CB_ADDSTRING, 0, LPARAM(PWideChar(UnicodeString('Center'))));
      SendMessageW(hPBool, CB_ADDSTRING, 0, LPARAM(PWideChar(UnicodeString('Right'))));
      if Rows[RowIdx].Value = 'Center' then SendMessageW(hPBool, CB_SETCURSEL, 1, 0)
      else if Rows[RowIdx].Value = 'Right' then SendMessageW(hPBool, CB_SETCURSEL, 2, 0)
      else SendMessageW(hPBool, CB_SETCURSEL, 0, 0);
    end
    else
    begin
      SendMessageW(hPBool, CB_ADDSTRING, 0, LPARAM(PWideChar(UnicodeString('True'))));
      SendMessageW(hPBool, CB_ADDSTRING, 0, LPARAM(PWideChar(UnicodeString('False'))));
      if Rows[RowIdx].Value = 'True' then SendMessageW(hPBool, CB_SETCURSEL, 0, 0)
      else SendMessageW(hPBool, CB_SETCURSEL, 1, 0);
    end;
    MoveWindow(hPBool, pt.X, pt.Y, r.Right - r.Left - colX, S(160), True);
    ShowWindow(hPBool, SW_SHOW);
    SetFocus(hPBool);
  end
  else
  begin
    SetWindowTextW(hPEdit, PWideChar(Rows[RowIdx].Value));
    MoveWindow(hPEdit, pt.X, pt.Y, r.Right - r.Left - colX, r.Bottom - r.Top, True);
    ShowWindow(hPEdit, SW_SHOW);
    SetFocus(hPEdit);
    SendMessageW(hPEdit, EM_SETSEL, 0, -1);
  end;
end;

{ 색상 행 더블클릭: ChooseColor 대화상자 }
procedure PickColor(RowIdx: Integer);
var
  cc: TChooseColorW;
  r, g, b: Integer;
  hex: UnicodeString;
begin
  if (RowIdx < 0) or (RowIdx > High(Rows)) then Exit;
  FillChar(cc, SizeOf(cc), 0);
  cc.lStructSize := SizeOf(cc);
  cc.hwndOwner := hParentWnd;
  if ColorRGB(Rows[RowIdx].Value, r, g, b) then
    cc.rgbResult := DWORD(r) or (DWORD(g) shl 8) or (DWORD(b) shl 16);
  cc.lpCustColors := @CustColors[0];
  cc.Flags := 1 or 2;   { CC_RGBINIT or CC_FULLOPEN }
  if ChooseColorW(cc) then
  begin
    r := cc.rgbResult and $FF;
    g := (cc.rgbResult shr 8) and $FF;
    b := (cc.rgbResult shr 16) and $FF;
    hex := '#' + IntToHex(r, 2) + IntToHex(g, 2) + IntToHex(b, 2);
    ApplyProp(RowIdx, hex);
  end;
end;

{ 행 더블클릭 동작: 이벤트 행은 핸들러 생성/이동, 색상 행은 색상 대화상자, Boolean 은 토글.
  라벨 영역(목록)과 값 영역(편집 상자) 어디서 더블클릭해도 같은 동작을 한다. }
procedure RowDblClick(Sel: Integer);
begin
  if (Sel < 0) or (Sel > High(Rows)) or (Model = nil) then Exit;
  if (Pos('Event:', Rows[Sel].Key) = 1) and (Model.Sel >= 0) and
    Assigned(OnDesignEventDblClick) then
  begin
    EndEdit(True);
    OnDesignEventDblClick(Model.Sel, Copy(Rows[Sel].Key, 7, MaxInt));
  end
  else if (Pos('FormEvent:', Rows[Sel].Key) = 1) and
    Assigned(OnDesignEventDblClick) then
  begin
    EndEdit(True);
    OnDesignEventDblClick(-1, Copy(Rows[Sel].Key, 11, MaxInt));
  end
  else if (Rows[Sel].Key = 'ForeColor') or (Rows[Sel].Key = 'BackColor') then
  begin
    EndEdit(False);
    PickColor(Sel);
  end
  else if (Rows[Sel].Key = 'Handler') and (Model.Sel >= 0) and
    KindHasEvent(Model.Comps[Model.Sel].Kind) and Assigned(OnDesignDblClick) then
  begin
    EndEdit(True);
    OnDesignDblClick(Model.Sel);
  end
  else if Rows[Sel].Kind = rkBool then
  begin
    EndEdit(False);
    if Rows[Sel].Value = 'True' then ApplyProp(Sel, 'False')
    else ApplyProp(Sel, 'True');
  end;
end;

{ 더블클릭 동작이 있는 행인지 (편집 상자 안 클릭 판정용) }
function RowHasDblClick(Sel: Integer): Boolean;
begin
  Result := (Sel >= 0) and (Sel <= High(Rows)) and
    ((Pos('Event:', Rows[Sel].Key) = 1) or (Pos('FormEvent:', Rows[Sel].Key) = 1) or
     (Rows[Sel].Key = 'ForeColor') or (Rows[Sel].Key = 'BackColor') or
     (Rows[Sel].Key = 'Handler'));
end;

procedure DesignerDrawItem(dis: PDrawItemStruct);
var
  idx, colX: Integer;
  br: HBRUSH;
  sel: Boolean;
  rc, rl, rv: TRect;
  old: HGDIOBJ;
  pen, oldPen: HGDIOBJ;
begin
  if dis^.CtlID = ID_DS_TOOL then
  begin
    DrawToolItem(dis);
    Exit;
  end;
  if dis^.itemID = UINT(-1) then Exit;
  idx := Integer(dis^.itemData);
  if (idx < 0) or (idx > High(Rows)) then Exit;
  sel := (dis^.itemState and ODS_SELECTED) <> 0;
  rc := dis^.rcItem;
  if Rows[idx].Kind = rkHeader then
  begin
    { 카테고리 헤더: 회색 배경 + 볼드, 선택/편집 불가 }
    br := CreateSolidBrush(RGB(238, 240, 244));
    FillRect(dis^.hDC, rc, br);
    DeleteObject(br);
    GBox(dis^.hDC, rc.Left, rc.Top, rc.Left + S(3), rc.Bottom, C_BLUE, C_BLUE, 0);
    SetBkMode(dis^.hDC, TRANSPARENT);
    if FUIFontBold <> 0 then old := SelectObject(dis^.hDC, FUIFontBold)
    else old := SelectObject(dis^.hDC, FUIFont);
    rl := rc;
    rl.Left := rl.Left + S(8);
    SetTextColor(dis^.hDC, RGB(40, 40, 40));
    DrawTextW(dis^.hDC, PWideChar(Rows[idx].Lbl), Length(Rows[idx].Lbl), rl,
      DT_SINGLELINE or DT_NOPREFIX or DT_VCENTER or DT_END_ELLIPSIS);
    SelectObject(dis^.hDC, old);
    Exit;
  end;
  if sel then br := CreateSolidBrush(RGB(220, 232, 250)) else br := CreateSolidBrush(RGB(255, 255, 255));
  FillRect(dis^.hDC, rc, br);
  DeleteObject(br);
  colX := (rc.Right - rc.Left) * 42 div 100;
  SetBkMode(dis^.hDC, TRANSPARENT);
  old := SelectObject(dis^.hDC, FUIFont);
  rl := rc;
  rl.Left := rl.Left + S(14);
  rl.Right := rc.Left + colX - S(4);
  SetTextColor(dis^.hDC, RGB(90, 90, 90));
  DrawTextW(dis^.hDC, PWideChar(Rows[idx].Lbl), Length(Rows[idx].Lbl), rl,
    DT_SINGLELINE or DT_NOPREFIX or DT_VCENTER or DT_END_ELLIPSIS);
  rv := rc;
  rv.Left := rc.Left + colX + S(4);
  if Rows[idx].Kind = rkReadOnly then
    SetTextColor(dis^.hDC, RGB(130, 130, 130))
  else
    SetTextColor(dis^.hDC, RGB(0, 0, 0));
  DrawTextW(dis^.hDC, PWideChar(Rows[idx].Value), Length(Rows[idx].Value), rv,
    DT_SINGLELINE or DT_NOPREFIX or DT_VCENTER or DT_END_ELLIPSIS);
  if Rows[idx].Kind = rkBool then
    GChevron(dis^.hDC, rc.Right - S(12), (rc.Top + rc.Bottom) div 2, S(3), 0, C_GRAY);
  pen := CreatePen(PS_SOLID, 1, RGB(236, 236, 236));
  oldPen := SelectObject(dis^.hDC, pen);
  MoveToEx(dis^.hDC, rc.Left + colX, rc.Top, nil);
  LineTo(dis^.hDC, rc.Left + colX, rc.Bottom);
  MoveToEx(dis^.hDC, rc.Left, rc.Bottom - 1, nil);
  LineTo(dis^.hDC, rc.Right, rc.Bottom - 1);
  SelectObject(dis^.hDC, oldPen);
  DeleteObject(pen);
  SelectObject(dis^.hDC, old);
end;

{ ---------------------------------------------------------------- 그리기 }

function PartCount(const S: UnicodeString): Integer;
var
  i: Integer;
begin
  if Trim(S) = '' then Exit(0);
  Result := 1;
  for i := 1 to Length(S) do
    if S[i] = ',' then Inc(Result);
end;

function NthPart(const S: UnicodeString; N: Integer): UnicodeString;
var
  i, st, k: Integer;
begin
  st := 1;
  k := 0;
  for i := 1 to Length(S) + 1 do
    if (i > Length(S)) or (S[i] = ',') then
    begin
      if k = N then Exit(Trim(Copy(S, st, i - st)));
      Inc(k);
      st := i + 1;
    end;
  Result := '';
end;

procedure DrawComp(dc: HDC; const C: TComp; const R: TRect);
var
  rr, rt, rc2: TRect;
  pen, oldPen: HGDIOBJ;
  k2, bs, cy, d, cw, rh, cr, cg, cb: Integer;
  t: UnicodeString;
  face: COLORREF;
begin
  rr := R;
  t := C.Caption;
  face := GetSysColor(COLOR_BTNFACE);
  if ColorRGB(C.BackColor, cr, cg, cb) then
    GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, RGB(cr, cg, cb), RGB(cr, cg, cb), 0);
  if ColorRGB(C.ForeColor, cr, cg, cb) then
    SetTextColor(dc, RGB(cr, cg, cb))
  else
    SetTextColor(dc, RGB(30, 30, 30));
  SetBkMode(dc, TRANSPARENT);
  case C.Kind of
    ckButton:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, RGB(253, 253, 253), RGB(190, 190, 190), S(6));
        DrawTextW(dc, PWideChar(t), Length(t), rr, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
      end;
    ckLabel:
      DrawTextW(dc, PWideChar(t), Length(t), rr, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX);
    ckRadioButton:
      begin
        bs := S(14);
        rt.Left := rr.Left;
        rt.Top := rr.Top + ((rr.Bottom - rr.Top) - bs) div 2;
        rt.Right := rt.Left + bs;
        rt.Bottom := rt.Top + bs;
        if C.Checked then
        begin
          GEll(dc, rt.Left, rt.Top, rt.Right, rt.Bottom, C_WHITE, C_BLUE);
          GEll(dc, rt.Left + S(4), rt.Top + S(4), rt.Right - S(4), rt.Bottom - S(4), C_BLUE, C_BLUE);
        end
        else
          GEll(dc, rt.Left, rt.Top, rt.Right, rt.Bottom, C_WHITE, RGB(120, 120, 120));
        rt := rr;
        rt.Left := rt.Left + bs + S(6);
        DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
      end;
    ckCheckBox:
      begin
        bs := S(14);
        rt.Left := rr.Left;
        rt.Top := rr.Top + ((rr.Bottom - rr.Top) - bs) div 2;
        rt.Right := rt.Left + bs;
        rt.Bottom := rt.Top + bs;
        if C.Checked then
        begin
          GBox(dc, rt.Left, rt.Top, rt.Right, rt.Bottom, C_BLUE, C_BLUE, S(4));
          GLine(dc, rt.Left + S(3), rt.Top + S(7), rt.Left + S(6), rt.Top + S(10), C_WHITE, S(2));
          GLine(dc, rt.Left + S(6), rt.Top + S(10), rt.Left + S(11), rt.Top + S(4), C_WHITE, S(2));
        end
        else
          GBox(dc, rt.Left, rt.Top, rt.Right, rt.Bottom, C_WHITE, RGB(120, 120, 120), S(4));
        rt := rr;
        rt.Left := rt.Left + bs + S(6);
        DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
      end;
    ckProgressBar:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, RGB(230, 230, 230), RGB(214, 214, 214), S(4));
        rt := rr;
        InflateRect(rt, -S(1), -S(1));
        if C.MaxV > 0 then
        begin
          k2 := C.Value;
          if k2 < 0 then k2 := 0;
          if k2 > C.MaxV then k2 := C.MaxV;
          rt.Right := rt.Left + MulDiv(rt.Right - rt.Left, k2, C.MaxV);
        end;
        if rt.Right > rt.Left + S(2) then
          GBox(dc, rt.Left, rt.Top, rt.Right, rt.Bottom, RGB(6, 176, 37), RGB(6, 176, 37), S(4));
      end;
    ckTrackBar:
      begin
        rt := rr;
        rt.Top := (rr.Top + rr.Bottom) div 2 - S(2);
        rt.Bottom := rt.Top + S(4);
        InflateRect(rt, -S(8), 0);
        GBox(dc, rt.Left, rt.Top, rt.Right, rt.Bottom, RGB(200, 200, 200), RGB(200, 200, 200), S(4));
        k2 := C.Value;
        if k2 < 0 then k2 := 0;
        if (C.MaxV > 0) and (k2 > C.MaxV) then k2 := C.MaxV;
        if C.MaxV > 0 then k2 := rt.Left + MulDiv(rt.Right - rt.Left, k2, C.MaxV) else k2 := rt.Left;
        if k2 > rt.Left + S(2) then
          GBox(dc, rt.Left, rt.Top, k2, rt.Bottom, C_BLUE, C_BLUE, S(4));
        cy := (rr.Top + rr.Bottom) div 2;
        GEll(dc, k2 - S(8), cy - S(8), k2 + S(8), cy + S(8), C_BLUE, C_BLUE);
        GEll(dc, k2 - S(3), cy - S(3), k2 + S(3), cy + S(3), C_WHITE, C_WHITE);
      end;
    ckTreeView:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, C_WHITE, RGB(150, 150, 150), 0);
        rt := rr;
        InflateRect(rt, -S(4), -S(3));
        for k2 := 0 to 4 do
        begin
          rc2 := rt;
          rc2.Top := rt.Top + k2 * S(20);
          rc2.Bottom := rc2.Top + S(20);
          if rc2.Bottom > rt.Bottom then Break;
          case k2 of
            0: t := 'Node1';
            1: t := 'Child1';
            2: t := 'Child2';
            3: t := 'Node2';
          else
            t := 'Node3';
          end;
          cy := (rc2.Top + rc2.Bottom) div 2;
          if (k2 = 1) or (k2 = 2) then
            rc2.Left := rc2.Left + S(32)
          else
          begin
            if k2 = 0 then d := 0 else d := 1;
            GChevron(dc, rc2.Left + S(8), cy, S(3), d, C_GRAY);
            rc2.Left := rc2.Left + S(20);
          end;
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
        end;
      end;
    ckListView, ckDataGridView:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, C_WHITE, RGB(150, 150, 150), 0);
        rt := rr;
        InflateRect(rt, -S(1), -S(1));
        GBox(dc, rt.Left, rt.Top, rt.Right, rt.Top + S(22), RGB(246, 246, 246), RGB(246, 246, 246), 0);
        GLine(dc, rt.Left, rt.Top + S(22), rt.Right, rt.Top + S(22), RGB(222, 222, 222), 1);
        for k2 := 0 to PartCount(C.Caption) - 1 do
        begin
          rc2 := rt;
          rc2.Left := rt.Left + k2 * S(100);
          rc2.Right := rc2.Left + S(100);
          rc2.Bottom := rt.Top + S(22);
          if rc2.Left >= rt.Right then Break;
          if rc2.Right > rt.Right then rc2.Right := rt.Right
          else GLine(dc, rc2.Right - 1, rt.Top + S(4), rc2.Right - 1, rt.Top + S(18), RGB(214, 214, 214), 1);
          t := NthPart(C.Caption, k2);
          rc2.Left := rc2.Left + S(8);
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
        end;
        if C.Kind = ckDataGridView then
        begin
          for k2 := 1 to 8 do
          begin
            bs := rt.Top + S(22) + k2 * S(22);
            if bs >= rt.Bottom then Break;
            GLine(dc, rt.Left, bs, rt.Right, bs, RGB(232, 232, 232), 1);
          end;
          for k2 := 1 to PartCount(C.Caption) - 1 do
          begin
            bs := rt.Left + k2 * S(100);
            if bs >= rt.Right then Break;
            GLine(dc, bs, rt.Top + S(22), bs, rt.Bottom, RGB(232, 232, 232), 1);
          end;
        end;
      end;
    ckTabControl:
      begin
        GBox(dc, rr.Left, rr.Top + S(26), rr.Right, rr.Bottom, C_WHITE, RGB(200, 200, 200), 0);
        for k2 := 0 to PartCount(C.Caption) - 1 do
        begin
          rc2 := rr;
          rc2.Left := rr.Left + k2 * S(84);
          rc2.Right := rc2.Left + S(84);
          rc2.Top := rr.Top;
          rc2.Bottom := rr.Top + S(27);
          if rc2.Left >= rr.Right then Break;
          if rc2.Right > rr.Right then rc2.Right := rr.Right;
          if k2 = 0 then
          begin
            GBox(dc, rc2.Left, rc2.Top, rc2.Right, rc2.Bottom, C_WHITE, RGB(200, 200, 200), 0);
            GBox(dc, rc2.Left + 1, rc2.Top + 1, rc2.Right - 1, rc2.Top + S(3), C_BLUE, C_BLUE, 0);
            GLine(dc, rc2.Left + 1, rc2.Bottom - 1, rc2.Right - 1, rc2.Bottom - 1, C_WHITE, 1);
          end
          else
            GBox(dc, rc2.Left, rc2.Top + S(3), rc2.Right, rc2.Bottom - 1, RGB(243, 243, 243), RGB(214, 214, 214), 0);
          t := NthPart(C.Caption, k2);
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
        end;
      end;
    ckDateTime:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, C_WHITE, RGB(140, 140, 140), 0);
        rt := rr;
        InflateRect(rt, -S(6), -S(2));
        rt.Right := rt.Right - S(22);
        t := '2026-01-01';
        DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
        GChevron(dc, rr.Right - S(13), (rr.Top + rr.Bottom) div 2, S(3), 0, C_GRAY);
      end;
    ckNumeric:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, C_WHITE, RGB(140, 140, 140), 0);
        rt := rr;
        InflateRect(rt, -S(6), -S(2));
        rt.Right := rt.Right - S(22);
        t := IntToStr(C.Value);
        DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
        cy := (rr.Top + rr.Bottom) div 2;
        GLine(dc, rr.Right - S(21), rr.Top + S(3), rr.Right - S(21), rr.Bottom - S(3), RGB(225, 225, 225), 1);
        GChevron(dc, rr.Right - S(11), cy - S(4), S(2), 2, C_GRAY);
        GChevron(dc, rr.Right - S(11), cy + S(4), S(2), 0, C_GRAY);
      end;
    ckPictureBox:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, C_WHITE, RGB(150, 150, 150), 0);
        GEll(dc, rr.Left + S(12), rr.Top + S(10), rr.Left + S(26), rr.Top + S(24), RGB(255, 200, 60), RGB(255, 200, 60));
        GLine(dc, rr.Left + S(4), rr.Bottom - S(4), rr.Left + (rr.Right - rr.Left) div 3, rr.Top + (rr.Bottom - rr.Top) div 2, RGB(120, 170, 130), S(2));
        GLine(dc, rr.Left + (rr.Right - rr.Left) div 3, rr.Top + (rr.Bottom - rr.Top) div 2, rr.Left + (rr.Right - rr.Left) div 2, rr.Bottom - S(4), RGB(120, 170, 130), S(2));
        GLine(dc, rr.Left + (rr.Right - rr.Left) div 2, rr.Bottom - S(4), rr.Left + (rr.Right - rr.Left) * 2 div 3, rr.Top + (rr.Bottom - rr.Top) * 2 div 5, RGB(120, 170, 130), S(2));
        GLine(dc, rr.Left + (rr.Right - rr.Left) * 2 div 3, rr.Top + (rr.Bottom - rr.Top) * 2 div 5, rr.Right - S(4), rr.Bottom - S(4), RGB(120, 170, 130), S(2));
      end;
    ckCheckedListBox:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, C_WHITE, RGB(150, 150, 150), 0);
        rt := rr;
        InflateRect(rt, -S(6), -S(3));
        bs := S(14);
        for k2 := 0 to 4 do
        begin
          rc2 := rt;
          rc2.Top := rt.Top + k2 * S(22);
          rc2.Bottom := rc2.Top + S(22);
          if rc2.Bottom > rt.Bottom then Break;
          cw := rc2.Left;
          rh := rc2.Top + (S(22) - bs) div 2;
          if k2 = 0 then
          begin
            GBox(dc, cw, rh, cw + bs, rh + bs, C_BLUE, C_BLUE, S(4));
            GLine(dc, cw + S(3), rh + S(7), cw + S(6), rh + S(10), C_WHITE, S(2));
            GLine(dc, cw + S(6), rh + S(10), cw + S(11), rh + S(4), C_WHITE, S(2));
          end
          else
            GBox(dc, cw, rh, cw + bs, rh + bs, C_WHITE, RGB(120, 120, 120), S(4));
          rc2.Left := rc2.Left + bs + S(6);
          t := 'Item' + IntToStr(k2 + 1);
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
        end;
      end;
    ckLinkLabel:
      begin
        SetTextColor(dc, RGB(0, 102, 204));
        rc2 := rr;
        DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX or DT_CALCRECT);
        DrawTextW(dc, PWideChar(t), Length(t), rr, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX);
        if rc2.Right > rc2.Left then
          GLine(dc, rr.Left, rr.Top + (rc2.Bottom - rc2.Top), rr.Left + (rc2.Right - rc2.Left), rr.Top + (rc2.Bottom - rc2.Top), RGB(0, 102, 204), 1);
        SetTextColor(dc, RGB(30, 30, 30));
      end;
    ckMonthCalendar:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, C_WHITE, RGB(150, 150, 150), 0);
        rt := rr;
        InflateRect(rt, -S(1), -S(1));
        rc2 := rt;
        rc2.Bottom := rt.Top + S(24);
        GBox(dc, rc2.Left, rc2.Top, rc2.Right, rc2.Bottom, C_BLUE, C_BLUE, 0);
        SetTextColor(dc, C_WHITE);
        t := '2026-01';
        DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
        SetTextColor(dc, RGB(30, 30, 30));
        cw := (rt.Right - rt.Left) div 7;
        rh := (rt.Bottom - rt.Top - S(24)) div 7;
        if (cw > S(8)) and (rh > S(8)) then
          for k2 := 0 to 41 do
          begin
            d := k2 - 3;           { 2026-01-01 은 목요일 }
            if (d < 1) or (d > 31) then Continue;
            rc2.Left := rt.Left + (k2 mod 7) * cw;
            rc2.Right := rc2.Left + cw;
            rc2.Top := rt.Top + S(24) + (k2 div 7 + 1) * rh;
            rc2.Bottom := rc2.Top + rh;
            if rc2.Bottom > rt.Bottom then Break;
            t := IntToStr(d);
            DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
          end;
      end;
    ckCustom:
      begin
        pen := CreatePen(PS_DASH, 1, RGB(90, 90, 90));
        oldPen := SelectObject(dc, pen);
        SelectObject(dc, GetStockObject(NULL_BRUSH));
        Rectangle(dc, rr.Left, rr.Top, rr.Right, rr.Bottom);
        SelectObject(dc, oldPen);
        DeleteObject(pen);
        t := C.WinClass;
        if t = '' then t := '(Class?)';
        t := 'Custom: ' + t;
        DrawTextW(dc, PWideChar(t), Length(t), rr, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
      end;
    ckEdit, ckMemo, ckListBox, ckComboBox, ckRichText, ckMaskedTextBox:
      begin
        GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, C_WHITE, RGB(140, 140, 140), 0);
        rt := rr;
        InflateRect(rt, -S(6), -S(3));
        if C.Kind = ckComboBox then
        begin
          rt.Right := rt.Right - S(18);
          DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
          GChevron(dc, rr.Right - S(13), (rr.Top + rr.Bottom) div 2, S(3), 0, C_GRAY);
        end
        else if (C.Kind = ckEdit) or (C.Kind = ckMaskedTextBox) then
          DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX)
        else if (C.Kind = ckMemo) or (C.Kind = ckRichText) then
          DrawTextW(dc, PWideChar(t), Length(t), rt, DT_LEFT or DT_TOP or DT_WORDBREAK or DT_NOPREFIX);
      end;
    ckGroupBox:
      begin
        rt := rr;
        rt.Top := rr.Top + S(8);
        GBox(dc, rt.Left, rt.Top, rt.Right, rt.Bottom, C_NONE, RGB(200, 200, 200), S(8));
        rc2 := rr;
        rc2.Left := rr.Left + S(10);
        rc2.Right := rr.Right - S(10);
        rc2.Bottom := rr.Top + S(18);
        DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX or DT_CALCRECT);
        if rc2.Right > rc2.Left then
        begin
          rt := rc2;
          InflateRect(rt, S(4), 0);
          FillRect(dc, rt, GetSysColorBrush(COLOR_BTNFACE));
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX);
        end;
      end;
    ckPanel:
      GBox(dc, rr.Left, rr.Top, rr.Right, rr.Bottom, face, RGB(168, 168, 168), 0);
  end;
end;

procedure DrawHandle(dc: HDC; const R: TRect; Fill: COLORREF);
var
  br: HBRUSH;
  rr: TRect;
begin
  br := CreateSolidBrush(Fill);
  rr := R;
  FillRect(dc, rr, br);
  DeleteObject(br);
  br := CreateSolidBrush(RGB(0, 0, 0));
  FrameRect(dc, rr, br);
  DeleteObject(br);
end;

procedure DrawDotted(dc: HDC; const R: TRect; Grow: Integer);
var
  pen, oldPen: HGDIOBJ;
begin
  pen := CreatePen(PS_DOT, 1, RGB(0, 0, 0));
  oldPen := SelectObject(dc, pen);
  SelectObject(dc, GetStockObject(NULL_BRUSH));
  Rectangle(dc, R.Left - Grow, R.Top - Grow, R.Right + Grow, R.Bottom + Grow);
  SelectObject(dc, oldPen);
  DeleteObject(pen);
end;

procedure DrawSurface(dc: HDC; const Client: TRect);
var
  br: HBRUSH;
  fr, tb, r: TRect;
  i, gx, gy, nm, cx, cy, sw: Integer;
  oldF: HGDIOBJ;
  t: UnicodeString;
begin
  br := CreateSolidBrush(RGB(248, 249, 251));
  FillRect(dc, Client, br);
  DeleteObject(br);
  if Model = nil then Exit;
  oldF := SelectObject(dc, DesignFont);
  fr := FormRectPx;
  tb := fr;
  tb.Bottom := fr.Top;
  tb.Top := fr.Top - TitleH;
  { 그림자 + 창 테두리 + 클라이언트 영역 }
  GBox(dc, fr.Left - 1 + S(4), tb.Top - 1 + S(4), fr.Right + 1 + S(4), fr.Bottom + 1 + S(4),
    RGB(229, 231, 235), RGB(229, 231, 235), 0);
  GBox(dc, fr.Left - 1, tb.Top - 1, fr.Right + 1, fr.Bottom + 1,
    GetSysColor(COLOR_BTNFACE), RGB(122, 122, 122), 0);
  { 제목 줄 }
  GBox(dc, fr.Left, tb.Top, fr.Right, fr.Top, RGB(255, 255, 255), RGB(255, 255, 255), 0);
  SetBkMode(dc, TRANSPARENT);
  SetTextColor(dc, RGB(20, 20, 20));
  r := tb;
  r.Left := r.Left + S(10);
  r.Right := r.Right - 3 * S(46);
  t := Model.Caption;
  if r.Right > r.Left then
    DrawTextW(dc, PWideChar(t), Length(t), r, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
  cy := (tb.Top + tb.Bottom) div 2;
  sw := S(46);
  cx := fr.Right - 3 * sw + sw div 2;
  GLine(dc, cx - S(5), cy, cx + S(6), cy, C_DARK, 1);                                   { 최소화 }
  cx := cx + sw;
  GBox(dc, cx - S(5), cy - S(5), cx + S(6), cy + S(6), C_NONE, C_DARK, 0);              { 최대화 }
  cx := cx + sw;
  GLine(dc, cx - S(5), cy - S(5), cx + S(6), cy + S(6), C_DARK, 1);                     { 닫기 }
  GLine(dc, cx - S(5), cy + S(5), cx + S(6), cy - S(6), C_DARK, 1);
  { 격자 }
  gy := 0;
  while gy < Model.Height do
  begin
    gx := 0;
    while gx < Model.Width do
    begin
      SetPixel(dc, OrgX + S(gx), OrgY + S(gy), RGB(168, 168, 168));
      Inc(gx, GRID);
    end;
    Inc(gy, GRID);
  end;
  { 컴포넌트 (앞쪽 = 뒤에 그려짐) }
  for i := 0 to Model.Count - 1 do
  begin
    r := CompRectPx(Model.Comps[i]);
    DrawComp(dc, Model.Comps[i], r);
    if not Model.Comps[i].Visible then
    begin
      DrawDotted(dc, r, S(2));
      t := '숨김';
      SetTextColor(dc, RGB(160, 160, 160));
      DrawTextW(dc, PWideChar(t), Length(t), r, DT_SINGLELINE or DT_RIGHT or DT_TOP or DT_NOPREFIX);
    end
    else if not Model.Comps[i].Enabled then
      GBox(dc, r.Left, r.Top, r.Right, r.Bottom, C_NONE, RGB(190, 190, 190), 0);
  end;
  { 선택 표시 }
  nm := Model.MarkedCount;
  for i := 0 to Model.Count - 1 do
    if Model.IsMarked(i) then
      DrawDotted(dc, CompRectPx(Model.Comps[i]), 1);
  if (nm = 1) and (Model.Sel >= 0) and (Model.Sel < Model.Count) then
  begin
    r := CompRectPx(Model.Comps[Model.Sel]);
    for i := 0 to 7 do
      DrawHandle(dc, HandleRect(i, r), RGB(0, 0, 0));
  end
  else if nm > 1 then
  begin
    for i := 0 to Model.Count - 1 do
      if Model.IsMarked(i) then
      begin
        r := CompRectPx(Model.Comps[i]);
        DrawHandle(dc, HandleRect(0, r), RGB(128, 128, 128));
        DrawHandle(dc, HandleRect(7, r), RGB(128, 128, 128));
      end;
  end
  else if nm = 0 then
  begin
    for i in [4, 6, 7] do
      DrawHandle(dc, HandleRect(i, fr), RGB(0, 0, 0));
  end;
  { 영역 선택 상자 }
  if BandOn then
  begin
    r.Left := BandX0;
    r.Top := BandY0;
    r.Right := BandX1;
    r.Bottom := BandY1;
    if r.Left > r.Right then begin gx := r.Left; r.Left := r.Right; r.Right := gx; end;
    if r.Top > r.Bottom then begin gy := r.Top; r.Top := r.Bottom; r.Bottom := gy; end;
    DrawDotted(dc, r, 0);
  end;
  SelectObject(dc, oldF);
end;

procedure PaintSurface(Wnd: HWND);
var
  ps: TPaintStruct;
  dc, mdc: HDC;
  bmp, oldB: HBITMAP;
  rc: TRect;
begin
  dc := BeginPaint(Wnd, ps);
  GetClientRect(Wnd, rc);
  if (rc.Right > 0) and (rc.Bottom > 0) then
  begin
    mdc := CreateCompatibleDC(dc);
    bmp := CreateCompatibleBitmap(dc, rc.Right, rc.Bottom);
    oldB := SelectObject(mdc, bmp);
    DrawSurface(mdc, rc);
    BitBlt(dc, 0, 0, rc.Right, rc.Bottom, mdc, 0, 0, SRCCOPY);
    SelectObject(mdc, oldB);
    DeleteObject(bmp);
    DeleteDC(mdc);
  end;
  EndPaint(Wnd, ps);
end;

procedure Redraw;
begin
  InvalidateRect(hSurface, nil, False);
end;

{ ---------------------------------------------------------------- 클립보드 }

procedure ClipSetText(const T: UnicodeString);
var
  h: HGLOBAL;
  p: Pointer;
  n: SizeInt;
begin
  if not OpenClipboard(hSurface) then Exit;
  EmptyClipboard;
  n := (Length(T) + 1) * SizeOf(WideChar);
  h := GlobalAlloc(GMEM_MOVEABLE, n);
  if h <> 0 then
  begin
    p := GlobalLock(h);
    if p <> nil then
    begin
      Move(PWideChar(T)^, p^, n);
      GlobalUnlock(h);
      SetClipboardData(CF_UNICODETEXT, h);
    end;
  end;
  CloseClipboard;
end;

function ClipGetText: UnicodeString;
var
  h: HANDLE;
  p: PWideChar;
begin
  Result := '';
  if not OpenClipboard(hSurface) then Exit;
  h := GetClipboardData(CF_UNICODETEXT);
  if h <> 0 then
  begin
    p := PWideChar(GlobalLock(h));
    if p <> nil then
    begin
      Result := UnicodeString(p);
      GlobalUnlock(h);
    end;
  end;
  CloseClipboard;
end;

{ ---------------------------------------------------------------- 마우스 / 키보드 }

procedure SetTool(I: Integer);
begin
  ToolSel := I;
  SendMessageW(hTool, LB_SETCURSEL, I, 0);
end;

procedure AfterEdit;
begin
  Model.Commit;
  Changed;
  RebuildProps;
  Redraw;
end;

procedure SurfMouseDown(X, Y: Integer; Extend: Boolean);
var
  fr, cr: TRect;
  pt: TPoint;
  h, hit, idx, i: Integer;
begin
  SetFocus(hSurface);
  if Model = nil then Exit;
  EndEdit(True);
  pt.X := X;
  pt.Y := Y;
  fr := FormRectPx;
  if ToolSel > 0 then
  begin
    if PtInRect(fr, pt) then
    begin
      if (ToolSel - 1 < 0) or (ToolSel - 1 > High(ToolKinds)) then
      begin
        SetTool(0);
        Exit;
      end;
      idx := Model.AddComp(ToolKinds[ToolSel - 1], SnapV(Un(X - OrgX)), SnapV(Un(Y - OrgY)));
      Model.MarkOnly(idx);
      SetTool(0);
      AfterEdit;
    end;
    Exit;
  end;
  DragMoved := False;
  if (Model.MarkedCount = 1) and (Model.Sel >= 0) then
  begin
    cr := CompRectPx(Model.Comps[Model.Sel]);
    h := HitHandle(cr, X, Y, False);
    if h >= 0 then
    begin
      DragMode := dmResize;
      DragHandle := h;
      DragIdx := Model.Sel;
      DragStartX := Un(X);
      DragStartY := Un(Y);
      DragL := Model.Comps[DragIdx].Left;
      DragT := Model.Comps[DragIdx].Top;
      DragW := Model.Comps[DragIdx].Width;
      DragH := Model.Comps[DragIdx].Height;
      SetCapture(hSurface);
      Exit;
    end;
  end
  else if Model.MarkedCount = 0 then
  begin
    h := HitHandle(fr, X, Y, True);
    if h >= 0 then
    begin
      DragMode := dmFormResize;
      DragHandle := h;
      DragStartX := Un(X);
      DragStartY := Un(Y);
      DragW := Model.Width;
      DragH := Model.Height;
      SetCapture(hSurface);
      Exit;
    end;
  end;
  hit := HitComp(X, Y);
  if hit >= 0 then
  begin
    if Extend then
    begin
      Model.ToggleMark(hit);
      RebuildProps;
      Redraw;
      Exit;
    end;
    if not Model.IsMarked(hit) then Model.MarkOnly(hit) else Model.Sel := hit;
    DragMode := dmMove;
    DragIdx := hit;
    DragStartX := Un(X);
    DragStartY := Un(Y);
    SetLength(DragPos, Model.Count);
    for i := 0 to Model.Count - 1 do
    begin
      DragPos[i].X := Model.Comps[i].Left;
      DragPos[i].Y := Model.Comps[i].Top;
    end;
    SetCapture(hSurface);
    RebuildProps;
  end
  else
  begin
    { 빈 곳: 폼 선택 + 영역 선택 시작 }
    if not Extend then
    begin
      Model.ClearMarks;
      Model.Sel := -1;
    end;
    DragMode := dmBand;
    BandOn := True;
    BandX0 := X;
    BandY0 := Y;
    BandX1 := X;
    BandY1 := Y;
    SetCapture(hSurface);
    RebuildProps;
  end;
  Redraw;
end;

procedure SurfMouseMove(X, Y: Integer);
var
  dx, dy, nl, nt, nw, nh, r_, b_, i, mdx, mdy, minL, minT: Integer;
  c: ^TComp;
begin
  if (Model = nil) or (DragMode = dmNone) then Exit;
  dx := Un(X) - DragStartX;
  dy := Un(Y) - DragStartY;
  case DragMode of
    dmBand:
      begin
        BandX1 := X;
        BandY1 := Y;
        Redraw;
        Exit;
      end;
    dmMove:
      begin
        { 주 컴포넌트 기준으로 격자에 맞춘 이동량을 모든 선택 항목에 적용 }
        mdx := SnapV(DragPos[DragIdx].X + dx) - DragPos[DragIdx].X;
        mdy := SnapV(DragPos[DragIdx].Y + dy) - DragPos[DragIdx].Y;
        minL := MaxInt;
        minT := MaxInt;
        for i := 0 to Model.Count - 1 do
          if Model.IsMarked(i) then
          begin
            if DragPos[i].X < minL then minL := DragPos[i].X;
            if DragPos[i].Y < minT then minT := DragPos[i].Y;
          end;
        if minL + mdx < 0 then mdx := -minL;
        if minT + mdy < 0 then mdy := -minT;
        for i := 0 to Model.Count - 1 do
          if Model.IsMarked(i) then
          begin
            c := @Model.Comps[i];
            if (c^.Left <> DragPos[i].X + mdx) or (c^.Top <> DragPos[i].Y + mdy) then
            begin
              c^.Left := DragPos[i].X + mdx;
              c^.Top := DragPos[i].Y + mdy;
              DragMoved := True;
            end;
          end;
      end;
    dmResize:
      begin
        c := @Model.Comps[DragIdx];
        nl := DragL;
        nt := DragT;
        r_ := DragL + DragW;
        b_ := DragT + DragH;
        if DragHandle in [0, 3, 5] then nl := SnapV(DragL + dx);
        if DragHandle in [2, 4, 7] then r_ := SnapV(r_ + dx);
        if DragHandle in [0, 1, 2] then nt := SnapV(DragT + dy);
        if DragHandle in [5, 6, 7] then b_ := SnapV(b_ + dy);
        nw := r_ - nl;
        nh := b_ - nt;
        if nw < GRID then begin nw := GRID; if DragHandle in [0, 3, 5] then nl := r_ - GRID; end;
        if nh < GRID then begin nh := GRID; if DragHandle in [0, 1, 2] then nt := b_ - GRID; end;
        if (nl <> c^.Left) or (nt <> c^.Top) or (nw <> c^.Width) or (nh <> c^.Height) then
        begin
          c^.Left := nl;
          c^.Top := nt;
          c^.Width := nw;
          c^.Height := nh;
          DragMoved := True;
        end;
      end;
    dmFormResize:
      begin
        nw := DragW;
        nh := DragH;
        if DragHandle in [4, 7] then nw := SnapV(DragW + dx);
        if DragHandle in [6, 7] then nh := SnapV(DragH + dy);
        if nw < 80 then nw := 80;
        if nh < 80 then nh := 80;
        if (nw <> Model.Width) or (nh <> Model.Height) then
        begin
          Model.Width := nw;
          Model.Height := nh;
          DragMoved := True;
        end;
      end;
  end;
  if DragMoved then
  begin
    RebuildProps;
    Redraw;
  end;
end;

procedure FinishBand;
var
  band, cr, tmp: TRect;
  i, last: Integer;
  inside: Boolean;
begin
  BandOn := False;
  band.Left := BandX0;
  band.Top := BandY0;
  band.Right := BandX1;
  band.Bottom := BandY1;
  if band.Left > band.Right then begin i := band.Left; band.Left := band.Right; band.Right := i; end;
  if band.Top > band.Bottom then begin i := band.Top; band.Top := band.Bottom; band.Bottom := i; end;
  if (band.Right - band.Left < 3) and (band.Bottom - band.Top < 3) then
  begin
    Redraw;
    Exit;
  end;
  last := -1;
  Model.SyncMarks;
  for i := 0 to Model.Count - 1 do
  begin
    cr := CompRectPx(Model.Comps[i]);
    if KindIsFrame(Model.Comps[i].Kind) then
      { 틀은 영역 안에 완전히 들어올 때만 선택 }
      inside := (cr.Left >= band.Left) and (cr.Right <= band.Right) and
        (cr.Top >= band.Top) and (cr.Bottom <= band.Bottom)
    else
      inside := IntersectRect(tmp, band, cr);
    if inside then
    begin
      Model.Marks[i] := True;
      last := i;
    end;
  end;
  if last >= 0 then Model.Sel := last;
  RebuildProps;
  Redraw;
end;

procedure SurfMouseUp;
var
  mode: TDragMode;
begin
  if DragMode = dmNone then Exit;
  mode := DragMode;
  DragMode := dmNone;
  ReleaseCapture;
  if mode = dmBand then
  begin
    if Model <> nil then FinishBand;
    Exit;
  end;
  if DragMoved and (Model <> nil) then
  begin
    Model.Commit;
    Changed;
  end;
  DragMoved := False;
end;

procedure Nudge(DX, DY: Integer);
var
  i, minL, minT: Integer;
begin
  if (Model = nil) or (Model.MarkedCount = 0) then Exit;
  minL := MaxInt;
  minT := MaxInt;
  for i := 0 to Model.Count - 1 do
    if Model.IsMarked(i) then
    begin
      if Model.Comps[i].Left < minL then minL := Model.Comps[i].Left;
      if Model.Comps[i].Top < minT then minT := Model.Comps[i].Top;
    end;
  if minL + DX < 0 then DX := -minL;
  if minT + DY < 0 then DY := -minT;
  if (DX = 0) and (DY = 0) then Exit;
  for i := 0 to Model.Count - 1 do
    if Model.IsMarked(i) then
    begin
      Model.Comps[i].Left := Model.Comps[i].Left + DX;
      Model.Comps[i].Top := Model.Comps[i].Top + DY;
    end;
  AfterEdit;
end;

procedure DesignerDeleteSelected;
begin
  if (Model = nil) or (Model.MarkedCount = 0) then Exit;
  Model.DeleteMarked;
  AfterEdit;
end;

procedure DesignerUndo;
begin
  if Model = nil then Exit;
  EndEdit(False);
  if Model.CanUndo then
  begin
    Model.Undo;
    Changed;
    RebuildProps;
    Redraw;
  end;
end;

procedure DesignerRedo;
begin
  if Model = nil then Exit;
  EndEdit(False);
  if Model.CanRedo then
  begin
    Model.Redo;
    Changed;
    RebuildProps;
    Redraw;
  end;
end;

procedure DesignerSelectAll;
begin
  if Model = nil then Exit;
  Model.MarkAll;
  RebuildProps;
  Redraw;
end;

procedure DesignerCopy;
begin
  if (Model = nil) or (Model.MarkedCount = 0) then Exit;
  ClipSetText(UTF8Decode(Model.MarkedToBytes));
  PasteN := 0;
end;

procedure DesignerCut;
begin
  if (Model = nil) or (Model.MarkedCount = 0) then Exit;
  DesignerCopy;
  DesignerDeleteSelected;
end;

procedure DesignerPaste;
var
  n: Integer;
begin
  if Model = nil then Exit;
  Inc(PasteN);
  n := Model.AppendFromBytes(UTF8Encode(ClipGetText), 16 * PasteN, 16 * PasteN);
  if n > 0 then AfterEdit else Dec(PasteN);
end;

procedure DesignerDuplicate;
begin
  if (Model = nil) or (Model.MarkedCount = 0) then Exit;
  if Model.AppendFromBytes(Model.MarkedToBytes, 16, 16) > 0 then AfterEdit;
end;

{ 앞/뒤로 보내기: 모델 순서 = 겹침 순서 = 탭 순서 }
procedure SendOrder(ToEnd, Extreme: Boolean);
var
  i, ni: Integer;
begin
  if (Model = nil) or (Model.Sel < 0) then Exit;
  i := Model.Sel;
  if Extreme then
  begin
    if ToEnd then ni := Model.Count - 1 else ni := 0;
  end
  else
  begin
    if ToEnd then ni := i + 1 else ni := i - 1;
  end;
  if (ni < 0) or (ni > Model.Count - 1) or (ni = i) then Exit;
  Model.MoveComp(i, ni);
  AfterEdit;
end;

function SurfaceProc(Wnd: HWND; AMsg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
var
  pt: TPoint;
  fr: TRect;
  h, hit: Integer;
  ctrl, shift: Boolean;
  step: Integer;
  cur: PAnsiChar;
begin
  Result := 0;
  case AMsg of
    WM_ERASEBKGND:
      begin
        Result := 1;
        Exit;
      end;
    WM_PAINT:
      begin
        PaintSurface(Wnd);
        Exit;
      end;
    WM_LBUTTONDOWN:
      begin
        SurfMouseDown(SmallInt(LoWord(LP)), SmallInt(HiWord(LP)),
          ((WP and MK_SHIFT) <> 0) or ((WP and MK_CONTROL) <> 0));
        Exit;
      end;
    WM_LBUTTONDBLCLK:
      begin
        if Model <> nil then
        begin
          hit := HitComp(SmallInt(LoWord(LP)), SmallInt(HiWord(LP)));
          if (hit >= 0) and KindHasEvent(Model.Comps[hit].Kind) and Assigned(OnDesignDblClick) then
          begin
            SurfMouseUp;
            Model.MarkOnly(hit);
            RebuildProps;
            Redraw;
            OnDesignDblClick(hit);
          end;
        end;
        Exit;
      end;
    WM_MOUSEMOVE:
      begin
        SurfMouseMove(SmallInt(LoWord(LP)), SmallInt(HiWord(LP)));
        Exit;
      end;
    WM_LBUTTONUP, WM_CAPTURECHANGED:
      begin
        SurfMouseUp;
        Exit;
      end;
    WM_SETCURSOR:
      begin
        if (Model <> nil) and (LoWord(LP) = HTCLIENT) and (DragMode = dmNone) then
        begin
          GetCursorPos(pt);
          ScreenToClient(Wnd, pt);
          h := -1;
          if (Model.MarkedCount = 1) and (Model.Sel >= 0) then
            h := HitHandle(CompRectPx(Model.Comps[Model.Sel]), pt.X, pt.Y, False)
          else if Model.MarkedCount = 0 then
          begin
            fr := FormRectPx;
            h := HitHandle(fr, pt.X, pt.Y, True);
          end;
          if h >= 0 then
          begin
            case h of
              0, 7: cur := IDC_SIZENWSE;
              2, 5: cur := IDC_SIZENESW;
              1, 6: cur := IDC_SIZENS;
            else
              cur := IDC_SIZEWE;
            end;
            SetCursor(LoadCursorA(0, cur));
            Result := 1;
            Exit;
          end
          else if ToolSel > 0 then
          begin
            SetCursor(LoadCursor(0, IDC_CROSS));
            Result := 1;
            Exit;
          end;
        end;
      end;
    WM_KEYDOWN:
      begin
        ctrl := (GetKeyState(VK_CONTROL) and $8000) <> 0;
        shift := (GetKeyState(VK_SHIFT) and $8000) <> 0;
        if shift then step := GRID else step := 1;
        if ctrl and (WP = Ord('Z')) then DesignerUndo
        else if ctrl and (WP = Ord('Y')) then DesignerRedo
        else if ctrl and (WP = Ord('A')) then DesignerSelectAll
        else if ctrl and (WP = Ord('C')) then DesignerCopy
        else if ctrl and (WP = Ord('X')) then DesignerCut
        else if ctrl and (WP = Ord('V')) then DesignerPaste
        else if ctrl and (WP = Ord('D')) then DesignerDuplicate
        else
          case WP of
            VK_DELETE: DesignerDeleteSelected;
            VK_LEFT: Nudge(-step, 0);
            VK_RIGHT: Nudge(step, 0);
            VK_UP: Nudge(0, -step);
            VK_DOWN: Nudge(0, step);
            VK_PRIOR: SendOrder(True, ctrl);       { PageUp: 앞으로 (Ctrl: 맨 앞) }
            VK_NEXT: SendOrder(False, ctrl);       { PageDown: 뒤로 (Ctrl: 맨 뒤) }
            VK_ESCAPE:
              begin
                SetTool(0);
                if Model <> nil then
                begin
                  Model.ClearMarks;
                  Model.Sel := -1;
                  RebuildProps;
                end;
                Redraw;
              end;
          end;
        Exit;
      end;
    WM_GETDLGCODE:
      begin
        Result := DLGC_WANTARROWS or DLGC_WANTALLKEYS;
        Exit;
      end;
  end;
  Result := DefWindowProcW(Wnd, AMsg, WP, LP);
end;

{ ---------------------------------------------------------------- 속성 편집 상자 서브클래스 }

function PEditProc(Wnd: HWND; AMsg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
var
  now: DWORD;
begin
  { 값 영역 더블클릭: 첫 클릭으로 뜬 편집 상자가 두 번째 클릭을 받아 목록에
    LBN_DBLCLK 가 오지 않으므로, 편집 상자 표시/클릭 직후의 빠른 클릭을
    더블클릭으로 판정해 행 동작(색상 대화상자/핸들러 이동)을 실행한다.
    단일 클릭 편집 흐름은 그대로다. }
  if (AMsg = WM_LBUTTONDBLCLK) and RowHasDblClick(EditRow) then
  begin
    RowDblClick(EditRow);
    Exit(0);
  end;
  if (AMsg = WM_LBUTTONDOWN) and RowHasDblClick(EditRow) then
  begin
    now := GetTickCount;
    if (now - EditShownAt <= GetDoubleClickTime) or
       ((EditClickRow = EditRow) and (now - EditClickAt <= GetDoubleClickTime)) then
    begin
      RowDblClick(EditRow);
      Exit(0);
    end;
    EditClickAt := now;
    EditClickRow := EditRow;
  end;
  if AMsg = WM_KEYDOWN then
  begin
    if WP = VK_RETURN then
    begin
      PostMessageW(hParentWnd, WM_DS_ENDEDIT, 1, 0);
      Exit(0);
    end
    else if WP = VK_ESCAPE then
    begin
      PostMessageW(hParentWnd, WM_DS_ENDEDIT, 0, 0);
      Exit(0);
    end;
  end;
  if (AMsg = WM_CHAR) and ((WP = VK_RETURN) or (WP = VK_ESCAPE)) then Exit(0);
  Result := CallWindowProcW(WNDPROC(OldEditProc), Wnd, AMsg, WP, LP);
end;

{ ---------------------------------------------------------------- 생성 / 배치 }

{ 백엔드가 지원하는 컴포넌트만 툴박스에 보인다 }
function TabsProc(Wnd: HWND; AMsg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
var
  ps: TPaintStruct;
  dc: HDC;
  rc, rt: TRect;
  i, w: Integer;
  old: HGDIOBJ;
  txt: UnicodeString;
begin
  Result := 0;
  case AMsg of
    WM_ERASEBKGND:
      begin
        Result := 1;
        Exit;
      end;
    WM_PAINT:
      begin
        dc := BeginPaint(Wnd, ps);
        GetClientRect(Wnd, rc);
        GBox(dc, rc.Left, rc.Top, rc.Right, rc.Bottom, C_WHITE, C_WHITE, 0);
        GLine(dc, rc.Left, rc.Bottom - 1, rc.Right, rc.Bottom - 1, C_LGRAY, 1);
        old := SelectObject(dc, FUIFont);
        SetBkMode(dc, TRANSPARENT);
        w := (rc.Right - rc.Left) div 2;
        for i := 0 to 1 do
        begin
          rt := rc;
          rt.Left := rc.Left + i * w;
          if i = 0 then rt.Right := rt.Left + w else rt.Right := rc.Right;
          if i = 0 then txt := '속성' else txt := '이벤트';
          if i = PropTab then SetTextColor(dc, C_BLUE) else SetTextColor(dc, C_GRAY);
          DrawTextW(dc, PWideChar(txt), Length(txt), rt, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
          if i = PropTab then
            GBox(dc, rt.Left + S(10), rc.Bottom - S(3), rt.Right - S(10), rc.Bottom, C_BLUE, C_BLUE, 0);
        end;
        SelectObject(dc, old);
        EndPaint(Wnd, ps);
        Exit;
      end;
    WM_LBUTTONDOWN:
      begin
        GetClientRect(Wnd, rc);
        if SmallInt(LoWord(LP)) < (rc.Right - rc.Left) div 2 then i := 0 else i := 1;
        if i <> PropTab then
        begin
          EndEdit(True);
          PropTab := i;
          RebuildProps;
          InvalidateRect(Wnd, nil, False);
        end;
        Exit;
      end;
  end;
  Result := DefWindowProcW(Wnd, AMsg, WP, LP);
end;

procedure RebuildToolbox(const Backend: UnicodeString);
var
  k: TCompKind;
begin
  if Backend = ToolBackend then Exit;
  ToolBackend := Backend;
  SendMessageW(hTool, LB_RESETCONTENT, 0, 0);
  SetLength(ToolKinds, 0);
  SendMessageW(hTool, LB_ADDSTRING, 0, LPARAM(0));          { 0 = 포인터. 그리기는 DrawToolItem 이 한다 }
  for k := Low(TCompKind) to High(TCompKind) do
  begin
    if (Backend <> '') and not KindSupported(Backend, k) then Continue;
    SetLength(ToolKinds, Length(ToolKinds) + 1);
    ToolKinds[High(ToolKinds)] := k;
    SendMessageW(hTool, LB_ADDSTRING, 0, LPARAM(Length(ToolKinds)));
  end;
  SendMessageW(hTool, LB_SETCURSEL, 0, 0);
  ToolSel := 0;
end;

procedure CreateDesigner(Parent: HWND; Inst: HINST; ADpi: Integer; UIFont: HFONT);
var
  wc: WNDCLASSW;
  lf: LOGFONTW;
begin
  hParentWnd := Parent;
  Dpi := ADpi;
  FUIFont := UIFont;
  { 디자인용 글꼴: Segoe UI 9pt }
  DesignFont := CreateFontW(-MulDiv(9, Dpi, 72), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
    OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_Q, DEFAULT_PITCH or FF_DONTCARE,
    'Segoe UI');
  { 속성 카테고리 헤더용 볼드 글꼴: UI 글꼴에서 굵기만 바꾼다 }
  FUIFontBold := 0;
  if UIFont <> 0 then
  begin
    if GetObject(UIFont, SizeOf(lf), @lf) <> 0 then
    begin
      lf.lfWeight := FW_BOLD;
      FUIFontBold := CreateFontIndirectW(lf);
    end;
  end;

  FillChar(wc, SizeOf(wc), 0);
  wc.style := CS_DBLCLKS;
  wc.lpfnWndProc := @SurfaceProc;
  wc.hInstance := Inst;
  wc.hCursor := LoadCursor(0, IDC_ARROW);
  wc.lpszClassName := CLS_SURFACE;
  RegisterClassW(wc);

  FillChar(wc, SizeOf(wc), 0);
  wc.lpfnWndProc := @TabsProc;
  wc.hInstance := Inst;
  wc.hCursor := LoadCursor(0, IDC_ARROW);
  wc.lpszClassName := CLS_TABS;
  RegisterClassW(wc);

  hTool := CreateWindowExW(0, 'LISTBOX', '', WS_CHILD or WS_BORDER or LBS_NOTIFY or LBS_OWNERDRAWFIXED or
    WS_VSCROLL or LBS_NOINTEGRALHEIGHT, 0, 0, 10, 10, Parent, HMENU(PtrUInt(ID_DS_TOOL)), Inst, nil);
  SendMessageW(hTool, WM_SETFONT, WPARAM(UIFont), 1);
  SendMessageW(hTool, LB_SETITEMHEIGHT, 0, S(28));
  RebuildToolbox('');

  hSurface := CreateWindowExW(0, CLS_SURFACE, '', WS_CHILD or WS_CLIPSIBLINGS or WS_TABSTOP,
    0, 0, 10, 10, Parent, HMENU(PtrUInt(ID_DS_SURFACE)), Inst, nil);

  hObj := CreateWindowExW(0, 'COMBOBOX', '', WS_CHILD or WS_VSCROLL or WS_TABSTOP or CBS_DROPDOWNLIST,
    0, 0, 10, 10, Parent, HMENU(PtrUInt(ID_DS_OBJ)), Inst, nil);
  SendMessageW(hObj, WM_SETFONT, WPARAM(UIFont), 1);
  SendMessageW(hObj, CB_SETITEMHEIGHT, WPARAM(-1), S(22));

  hTabs := CreateWindowExW(0, CLS_TABS, '', WS_CHILD, 0, 0, 10, 10, Parent,
    HMENU(PtrUInt(ID_DS_TABS)), Inst, nil);

  hProps := CreateWindowExW(0, 'LISTBOX', '', WS_CHILD or WS_BORDER or LBS_OWNERDRAWFIXED or
    LBS_NOTIFY or LBS_NOINTEGRALHEIGHT or WS_VSCROLL, 0, 0, 10, 10, Parent,
    HMENU(PtrUInt(ID_DS_PROPS)), Inst, nil);
  SendMessageW(hProps, LB_SETITEMHEIGHT, 0, S(24));

  hPEdit := CreateWindowExW(0, 'EDIT', '', WS_CHILD or WS_BORDER or ES_AUTOHSCROLL, 0, 0, 10, 10,
    Parent, HMENU(PtrUInt(ID_DS_PEDIT)), Inst, nil);
  SendMessageW(hPEdit, WM_SETFONT, WPARAM(UIFont), 1);
{$IFDEF CPU64}
  OldEditProc := Pointer(SetWindowLongPtrW(hPEdit, GWL_WNDPROC, LONG_PTR(@PEditProc)));
{$ELSE}
  OldEditProc := Pointer(SetWindowLongW(hPEdit, GWL_WNDPROC, LongInt(@PEditProc)));
{$ENDIF}

  hPBool := CreateWindowExW(0, 'COMBOBOX', '', WS_CHILD or WS_VSCROLL or CBS_DROPDOWNLIST,
    0, 0, 10, 10, Parent, HMENU(PtrUInt(ID_DS_PBOOL)), Inst, nil);
  SendMessageW(hPBool, WM_SETFONT, WPARAM(UIFont), 1);
  SendMessageW(hPBool, CB_ADDSTRING, 0, LPARAM(PWideChar(UnicodeString('True'))));
  SendMessageW(hPBool, CB_ADDSTRING, 0, LPARAM(PWideChar(UnicodeString('False'))));

  hDesc := CreateWindowExW(0, 'STATIC', '', WS_CHILD or WS_BORDER or SS_LEFT,
    0, 0, 10, 10, Parent, HMENU(PtrUInt(ID_DS_DESC)), Inst, nil);
  SendMessageW(hDesc, WM_SETFONT, WPARAM(UIFont), 1);
end;

procedure SetDesignModel(M: TFormModel);
begin
  EndEdit(False);
  Model := M;
  if M <> nil then RebuildToolbox(M.Backend);
  DragMode := dmNone;
  RebuildProps;
  Redraw;
end;

procedure ShowDesigner(Visible: Boolean);
var
  f: Integer;
begin
  if Visible then f := SW_SHOW else f := SW_HIDE;
  if not Visible then EndEdit(False);
  ShowWindow(hTool, f);
  ShowWindow(hSurface, f);
  ShowWindow(hObj, f);
  ShowWindow(hTabs, f);
  ShowWindow(hProps, f);
  ShowWindow(hDesc, f);
end;

procedure LayoutDesigner(X, Y, W, H: Integer);
var
  tw, pw, ch, th, dh: Integer;
begin
  tw := S(176);
  pw := S(300);
  ch := S(28);
  th := S(32);
  dh := S(64);
  if H - ch - th - dh < S(80) then dh := 0;
  MoveWindow(hTool, X, Y, tw, H, True);
  MoveWindow(hSurface, X + tw, Y, W - tw - pw, H, True);
  MoveWindow(hObj, X + W - pw, Y, pw, S(320), True);        { 높이는 펼쳤을 때의 목록 높이 }
  MoveWindow(hTabs, X + W - pw, Y + ch, pw, th, True);
  MoveWindow(hProps, X + W - pw, Y + ch + th, pw, H - ch - th - dh, True);
  MoveWindow(hDesc, X + W - pw, Y + H - dh, pw, dh, True);
end;

function DesignerCommand(Id, Notify: Integer): Boolean;
var
  sel: Integer;
begin
  Result := True;
  case Id of
    ID_DS_TOOL:
      if Notify = LBN_SELCHANGE then
      begin
        sel := Integer(SendMessageW(hTool, LB_GETCURSEL, 0, 0));
        if sel >= 0 then ToolSel := sel;
      end;
    ID_DS_OBJ:
      if Notify = CBN_SELCHANGE then
      begin
        sel := Integer(SendMessageW(hObj, CB_GETCURSEL, 0, 0));
        if (Model <> nil) and (sel >= 0) then
        begin
          EndEdit(True);
          if sel = 0 then
          begin
            Model.ClearMarks;
            Model.Sel := -1;
          end
          else if sel - 1 < Model.Count then
            Model.MarkOnly(sel - 1);
          RebuildProps;
          Redraw;
        end;
      end;
    ID_DS_PROPS:
      if Notify = LBN_SELCHANGE then
        BeginEdit(Integer(SendMessageW(hProps, LB_GETCURSEL, 0, 0)))
      else if Notify = LBN_DBLCLK then
        RowDblClick(Integer(SendMessageW(hProps, LB_GETCURSEL, 0, 0)));
    ID_DS_PBOOL:
      if Notify = CBN_SELCHANGE then EndEdit(True);
    ID_DS_PEDIT:
      if Notify = EN_KILLFOCUS then EndEdit(True);
  else
    Result := False;
  end;
end;

procedure DesignerRefresh;
begin
  RebuildProps;
  Redraw;
end;

procedure DesignerFocus;
begin
  SetFocus(hSurface);
end;

procedure DesignerEndEdit(Apply: Boolean);
begin
  EndEdit(Apply);
end;

end.
