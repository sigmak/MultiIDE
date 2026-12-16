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
  WM_DS_ENDEDIT = WM_APP + 20;     // 속성 편집 상자에서 Enter(wParam=1)/Esc(0)

type
  TNotifyProc = procedure;
  TCompProc = procedure(Idx: Integer);

var
  OnDesignChanged: TNotifyProc = nil;       // 모델이 바뀜 (수정 표시용)
  OnDesignDblClick: TCompProc = nil;        // 컴포넌트 더블클릭 (핸들러 생성/이동)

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
  SysUtils, uCodeGen;

type
  TDragMode = (dmNone, dmMove, dmResize, dmFormResize, dmBand);

  TPropRow = record
    Key, Lbl, Value: UnicodeString;
  end;

const
  CLS_SURFACE = 'MIDEDesignSurface';
  GRID = 8;

var
  Model: TFormModel = nil;
  Dpi: Integer = 96;
  hParentWnd, hTool, hSurface, hProps, hPEdit: HWND;
  DesignFont: HFONT = 0;
  FUIFont: HFONT = 0;
  ToolKinds: array of TCompKind;
  ToolBackend: UnicodeString = '#';
  ToolSel: Integer = 0;                     { 0 = 포인터, 1.. = 컴포넌트 종류+1 }
  Rows: array of TPropRow;
  EditRow: Integer = -1;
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

{ ---------------------------------------------------------------- 좌표 }

function TitleH: Integer;
begin
  Result := S(26);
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

procedure AddRow(const K, Lb, V: UnicodeString);
begin
  SetLength(Rows, Length(Rows) + 1);
  Rows[High(Rows)].Key := K;
  Rows[High(Rows)].Lbl := Lb;
  Rows[High(Rows)].Value := V;
end;

function BoolStr(B: Boolean): UnicodeString;
begin
  if B then Result := 'True' else Result := 'False';
end;

procedure RebuildProps;
var
  i: Integer;
  c: TComp;
begin
  SetLength(Rows, 0);
  if Model <> nil then
  begin
    if (Model.Sel < 0) or (Model.Sel > Model.Count - 1) then
    begin
      Model.Sel := -1;
      AddRow('Name', 'Name (Form)', Model.Name);
      AddRow('Caption', 'Caption', Model.Caption);
      AddRow('Width', 'Width', IntToStr(Model.Width));
      AddRow('Height', 'Height', IntToStr(Model.Height));
    end
    else
    begin
      c := Model.Comps[Model.Sel];
      AddRow('Name', 'Name', c.Name);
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
      AddRow('Left', 'Left', IntToStr(c.Left));
      AddRow('Top', 'Top', IntToStr(c.Top));
      AddRow('Width', 'Width', IntToStr(c.Width));
      AddRow('Height', 'Height', IntToStr(c.Height));
      if c.Kind in [ckCheckBox, ckRadioButton] then AddRow('Checked', 'Checked', BoolStr(c.Checked));
      if KindHasValue(c.Kind) then
      begin
        AddRow('Value', 'Value', IntToStr(c.Value));
        AddRow('Max', 'Max', IntToStr(c.MaxV));
      end;
      if c.Kind = ckCustom then
      begin
        AddRow('WinClass', 'Class (.NET/Java: 형식 이름)', c.WinClass);
        AddRow('LibPath', 'Library (DLL / 어셈블리)', c.LibPath);
        AddRow('StyleHex', 'Style (16진수)', c.StyleHex);
      end;
      if KindHasEvent(c.Kind) then AddRow('Handler', KindEventLabel(c.Kind), c.Handler);
    end;
  end;
  SendMessageW(hProps, LB_RESETCONTENT, 0, 0);
  for i := 0 to High(Rows) do
    SendMessageW(hProps, LB_ADDSTRING, 0, LPARAM(i));
end;

procedure Changed;
begin
  if Assigned(OnDesignChanged) then OnDesignChanged();
end;

function ApplyProp(RowIdx: Integer; const T: UnicodeString): Boolean;
var
  k, oldName, sfx: UnicodeString;
  v, idx: Integer;
  c: ^TComp;
  tt: UnicodeString;
begin
  Result := False;
  if (Model = nil) or (RowIdx < 0) or (RowIdx > High(Rows)) then Exit;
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
    else if k = 'Handler' then
    begin
      if (tt <> '') and not IsValidIdent(tt) then Exit;
      c^.Handler := tt;
    end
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
  n := GetWindowTextLengthW(hPEdit);
  SetLength(buf, n);
  if n > 0 then GetWindowTextW(hPEdit, PWideChar(buf), n + 1);
  ShowWindow(hPEdit, SW_HIDE);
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
  SendMessageW(hProps, LB_GETITEMRECT, RowIdx, LPARAM(@r));
  colX := (r.Right - r.Left) * 42 div 100;
  pt.X := r.Left + colX;
  pt.Y := r.Top;
  MapWindowPoints(hProps, hParentWnd, pt, 1);
  EditRow := RowIdx;
  SetWindowTextW(hPEdit, PWideChar(Rows[RowIdx].Value));
  MoveWindow(hPEdit, pt.X, pt.Y, r.Right - r.Left - colX, r.Bottom - r.Top, True);
  ShowWindow(hPEdit, SW_SHOW);
  SetFocus(hPEdit);
  SendMessageW(hPEdit, EM_SETSEL, 0, -1);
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
  if dis^.itemID = UINT(-1) then Exit;
  idx := Integer(dis^.itemData);
  if (idx < 0) or (idx > High(Rows)) then Exit;
  sel := (dis^.itemState and ODS_SELECTED) <> 0;
  rc := dis^.rcItem;
  if sel then br := CreateSolidBrush(RGB(220, 232, 250)) else br := CreateSolidBrush(RGB(255, 255, 255));
  FillRect(dis^.hDC, rc, br);
  DeleteObject(br);
  colX := (rc.Right - rc.Left) * 42 div 100;
  SetBkMode(dis^.hDC, TRANSPARENT);
  old := SelectObject(dis^.hDC, FUIFont);
  rl := rc;
  rl.Left := rl.Left + S(6);
  rl.Right := rc.Left + colX - S(4);
  SetTextColor(dis^.hDC, RGB(90, 90, 90));
  DrawTextW(dis^.hDC, PWideChar(Rows[idx].Lbl), Length(Rows[idx].Lbl), rl,
    DT_SINGLELINE or DT_NOPREFIX or DT_VCENTER or DT_END_ELLIPSIS);
  rv := rc;
  rv.Left := rc.Left + colX + S(4);
  SetTextColor(dis^.hDC, RGB(0, 0, 0));
  DrawTextW(dis^.hDC, PWideChar(Rows[idx].Value), Length(Rows[idx].Value), rv,
    DT_SINGLELINE or DT_NOPREFIX or DT_VCENTER or DT_END_ELLIPSIS);
  pen := CreatePen(PS_SOLID, 1, RGB(225, 225, 225));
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
  br: HBRUSH;
  pen, oldPen: HGDIOBJ;
  k2: Integer;
  bs: Integer;
  st: UINT;
  t: UnicodeString;
begin
  rr := R;
  t := C.Caption;
  SetTextColor(dc, GetSysColor(COLOR_BTNTEXT));
  SetBkMode(dc, TRANSPARENT);
  case C.Kind of
    ckButton:
      begin
        DrawFrameControl(dc, rr, DFC_BUTTON, DFCS_BUTTONPUSH);
        DrawTextW(dc, PWideChar(t), Length(t), rr, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
      end;
    ckLabel:
      DrawTextW(dc, PWideChar(t), Length(t), rr, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX);
    ckRadioButton:
      begin
        bs := S(13);
        rt.Left := rr.Left;
        rt.Top := rr.Top + ((rr.Bottom - rr.Top) - bs) div 2;
        rt.Right := rt.Left + bs;
        rt.Bottom := rt.Top + bs;
        st := DFCS_BUTTONRADIO;
        if C.Checked then st := st or DFCS_CHECKED;
        DrawFrameControl(dc, rt, DFC_BUTTON, st);
        rt := rr;
        rt.Left := rt.Left + bs + S(5);
        DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
      end;
    ckProgressBar:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(2), -S(2));
        if C.MaxV > 0 then
        begin
          k2 := C.Value;
          if k2 < 0 then k2 := 0;
          if k2 > C.MaxV then k2 := C.MaxV;
          rt.Right := rt.Left + MulDiv(rt.Right - rt.Left, k2, C.MaxV);
        end;
        br := CreateSolidBrush(RGB(6, 176, 37));
        FillRect(dc, rt, br);
        DeleteObject(br);
      end;
    ckTrackBar:
      begin
        rt := rr;
        rt.Top := (rr.Top + rr.Bottom) div 2 - S(2);
        rt.Bottom := rt.Top + S(4);
        InflateRect(rt, -S(6), 0);
        DrawEdge(dc, rt, EDGE_SUNKEN, BF_RECT);
        k2 := C.Value;
        if k2 < 0 then k2 := 0;
        if (C.MaxV > 0) and (k2 > C.MaxV) then k2 := C.MaxV;
        if C.MaxV > 0 then k2 := rt.Left + MulDiv(rt.Right - rt.Left, k2, C.MaxV) else k2 := rt.Left;
        rc2.Left := k2 - S(4);
        rc2.Right := k2 + S(4);
        rc2.Top := rr.Top + S(3);
        rc2.Bottom := rr.Bottom - S(3);
        br := CreateSolidBrush(GetSysColor(COLOR_BTNFACE));
        FillRect(dc, rc2, br);
        DeleteObject(br);
        DrawEdge(dc, rc2, EDGE_RAISED, BF_RECT);
      end;
    ckTreeView:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(4), -S(3));
        for k2 := 0 to 4 do
        begin
          rc2 := rt;
          rc2.Top := rt.Top + k2 * S(16);
          rc2.Bottom := rc2.Top + S(16);
          if rc2.Bottom > rt.Bottom then Break;
          case k2 of
            0: t := '[-] Node1';
            1: t := '      Child1';
            2: t := '      Child2';
            3: t := '[+] Node2';
          else
            t := '[+] Node3';
          end;
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
        end;
      end;
    ckListView:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(2), -S(2));
        for k2 := 0 to PartCount(C.Caption) - 1 do
        begin
          rc2 := rt;
          rc2.Left := rt.Left + k2 * S(100);
          rc2.Right := rc2.Left + S(100);
          rc2.Bottom := rt.Top + S(20);
          if rc2.Left >= rt.Right then Break;
          if rc2.Right > rt.Right then rc2.Right := rt.Right;
          DrawEdge(dc, rc2, EDGE_RAISED, BF_RECT);
          t := NthPart(C.Caption, k2);
          InflateRect(rc2, -S(4), 0);
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
        end;
      end;
    ckTabControl:
      begin
        rt := rr;
        rt.Top := rr.Top + S(22);
        DrawEdge(dc, rt, EDGE_RAISED, BF_RECT);
        for k2 := 0 to PartCount(C.Caption) - 1 do
        begin
          rc2 := rr;
          rc2.Left := rr.Left + k2 * S(72);
          rc2.Right := rc2.Left + S(72);
          rc2.Bottom := rr.Top + S(24);
          if rc2.Left >= rr.Right then Break;
          if rc2.Right > rr.Right then rc2.Right := rr.Right;
          if k2 > 0 then rc2.Top := rc2.Top + S(2);
          DrawEdge(dc, rc2, EDGE_RAISED, BF_TOP or BF_LEFT or BF_RIGHT);
          t := NthPart(C.Caption, k2);
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
        end;
      end;
    ckDateTime:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(3), -S(2));
        rt.Right := rt.Right - S(16);
        t := '2026-01-01';
        DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
        rt := rr;
        InflateRect(rt, -S(2), -S(2));
        rt.Left := rt.Right - S(16);
        DrawFrameControl(dc, rt, DFC_SCROLL, DFCS_SCROLLDOWN);
      end;
    ckNumeric:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(3), -S(2));
        rt.Right := rt.Right - S(16);
        t := IntToStr(C.Value);
        DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
        rt := rr;
        InflateRect(rt, -S(2), -S(2));
        rt.Left := rt.Right - S(16);
        rc2 := rt;
        rc2.Bottom := (rt.Top + rt.Bottom) div 2;
        DrawFrameControl(dc, rc2, DFC_SCROLL, DFCS_SCROLLUP);
        rc2 := rt;
        rc2.Top := (rt.Top + rt.Bottom) div 2;
        DrawFrameControl(dc, rc2, DFC_SCROLL, DFCS_SCROLLDOWN);
      end;
    ckDataGridView:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(2), -S(2));
        for k2 := 0 to PartCount(C.Caption) - 1 do
        begin
          rc2 := rt;
          rc2.Left := rt.Left + k2 * S(100);
          rc2.Right := rc2.Left + S(100);
          rc2.Bottom := rt.Top + S(20);
          if rc2.Left >= rt.Right then Break;
          if rc2.Right > rt.Right then rc2.Right := rt.Right;
          DrawEdge(dc, rc2, EDGE_RAISED, BF_RECT);
          t := NthPart(C.Caption, k2);
          InflateRect(rc2, -S(4), 0);
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
        end;
        pen := CreatePen(PS_SOLID, 1, RGB(210, 210, 210));
        oldPen := SelectObject(dc, pen);
        for k2 := 1 to 6 do
        begin
          bs := rt.Top + S(20) + k2 * S(18);
          if bs >= rt.Bottom then Break;
          MoveToEx(dc, rt.Left, bs, nil);
          LineTo(dc, rt.Right, bs);
        end;
        for k2 := 1 to PartCount(C.Caption) - 1 do
        begin
          bs := rt.Left + k2 * S(100);
          if bs >= rt.Right then Break;
          MoveToEx(dc, bs, rt.Top + S(20), nil);
          LineTo(dc, bs, rt.Bottom);
        end;
        SelectObject(dc, oldPen);
        DeleteObject(pen);
      end;
    ckPictureBox:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        pen := CreatePen(PS_SOLID, 1, RGB(160, 160, 160));
        oldPen := SelectObject(dc, pen);
        SelectObject(dc, GetStockObject(NULL_BRUSH));
        MoveToEx(dc, rr.Left + S(4), rr.Bottom - S(4), nil);
        LineTo(dc, rr.Left + (rr.Right - rr.Left) div 3, rr.Top + (rr.Bottom - rr.Top) div 2);
        LineTo(dc, rr.Left + (rr.Right - rr.Left) div 2, rr.Bottom - S(4));
        LineTo(dc, rr.Left + (rr.Right - rr.Left) * 2 div 3, rr.Top + (rr.Bottom - rr.Top) * 2 div 5);
        LineTo(dc, rr.Right - S(4), rr.Bottom - S(4));
        Ellipse(dc, rr.Left + S(10), rr.Top + S(8), rr.Left + S(28), rr.Top + S(26));
        SelectObject(dc, oldPen);
        DeleteObject(pen);
      end;
    ckCheckedListBox:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(4), -S(3));
        for k2 := 0 to 4 do
        begin
          rc2 := rt;
          rc2.Top := rt.Top + k2 * S(18);
          rc2.Bottom := rc2.Top + S(18);
          if rc2.Bottom > rt.Bottom then Break;
          bs := S(13);
          rc2.Right := rc2.Left + bs;
          rc2.Top := rc2.Top + (S(18) - bs) div 2;
          rc2.Bottom := rc2.Top + bs;
          st := DFCS_BUTTONCHECK;
          if k2 = 0 then st := st or DFCS_CHECKED;
          DrawFrameControl(dc, rc2, DFC_BUTTON, st);
          rc2 := rt;
          rc2.Top := rt.Top + k2 * S(18);
          rc2.Bottom := rc2.Top + S(18);
          rc2.Left := rc2.Left + bs + S(5);
          t := 'Item' + IntToStr(k2 + 1);
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
        end;
      end;
    ckLinkLabel:
      begin
        SetTextColor(dc, RGB(0, 0, 200));
        DrawTextW(dc, PWideChar(t), Length(t), rr, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX);
        SetTextColor(dc, GetSysColor(COLOR_BTNTEXT));
      end;
    ckMonthCalendar:
      begin
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(2), -S(2));
        rc2 := rt;
        rc2.Bottom := rt.Top + S(20);
        br := CreateSolidBrush(RGB(220, 232, 250));
        FillRect(dc, rc2, br);
        DeleteObject(br);
        t := '2026-01';
        DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
        pen := CreatePen(PS_SOLID, 1, RGB(220, 220, 220));
        oldPen := SelectObject(dc, pen);
        for k2 := 1 to 6 do
        begin
          bs := rt.Left + MulDiv(rt.Right - rt.Left, k2, 7);
          MoveToEx(dc, bs, rt.Top + S(20), nil);
          LineTo(dc, bs, rt.Bottom);
        end;
        for k2 := 1 to 5 do
        begin
          bs := rt.Top + S(20) + MulDiv(rt.Bottom - rt.Top - S(20), k2, 6);
          if bs >= rt.Bottom then Break;
          MoveToEx(dc, rt.Left, bs, nil);
          LineTo(dc, rt.Right, bs);
        end;
        SelectObject(dc, oldPen);
        DeleteObject(pen);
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
        br := CreateSolidBrush(RGB(255, 255, 255));
        FillRect(dc, rr, br);
        DeleteObject(br);
        DrawEdge(dc, rr, EDGE_SUNKEN, BF_RECT);
        rt := rr;
        InflateRect(rt, -S(3), -S(2));
        if C.Kind = ckComboBox then
        begin
          rt.Right := rt.Right - S(16);
          DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
          rt := rr;
          InflateRect(rt, -S(2), -S(2));
          rt.Left := rt.Right - S(16);
          DrawFrameControl(dc, rt, DFC_SCROLL, DFCS_SCROLLDOWN);
        end
        else if (C.Kind = ckEdit) or (C.Kind = ckMaskedTextBox) then
          DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX)
        else if (C.Kind = ckMemo) or (C.Kind = ckRichText) then
          DrawTextW(dc, PWideChar(t), Length(t), rt, DT_LEFT or DT_TOP or DT_WORDBREAK or DT_NOPREFIX);
      end;
    ckCheckBox:
      begin
        bs := S(13);
        rt.Left := rr.Left;
        rt.Top := rr.Top + ((rr.Bottom - rr.Top) - bs) div 2;
        rt.Right := rt.Left + bs;
        rt.Bottom := rt.Top + bs;
        st := DFCS_BUTTONCHECK;
        if C.Checked then st := st or DFCS_CHECKED;
        DrawFrameControl(dc, rt, DFC_BUTTON, st);
        rt := rr;
        rt.Left := rt.Left + bs + S(5);
        DrawTextW(dc, PWideChar(t), Length(t), rt, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX);
      end;
    ckGroupBox:
      begin
        rt := rr;
        rt.Top := rr.Top + S(7);
        DrawEdge(dc, rt, EDGE_ETCHED, BF_RECT);
        rc2 := rr;
        rc2.Left := rr.Left + S(9);
        rc2.Right := rr.Right - S(9);
        rc2.Bottom := rr.Top + S(16);
        DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX or DT_CALCRECT);
        if rc2.Right > rc2.Left then
        begin
          rt := rc2;
          InflateRect(rt, S(3), 0);
          FillRect(dc, rt, GetSysColorBrush(COLOR_BTNFACE));
          DrawTextW(dc, PWideChar(t), Length(t), rc2, DT_SINGLELINE or DT_LEFT or DT_TOP or DT_NOPREFIX);
        end;
      end;
    ckPanel:
      DrawEdge(dc, rr, EDGE_ETCHED, BF_RECT);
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
  i, gx, gy, nm: Integer;
  oldF: HGDIOBJ;
  t: UnicodeString;
begin
  br := CreateSolidBrush(RGB(171, 178, 191));
  FillRect(dc, Client, br);
  DeleteObject(br);
  if Model = nil then Exit;
  oldF := SelectObject(dc, DesignFont);
  fr := FormRectPx;
  { 제목 줄 }
  tb := fr;
  tb.Bottom := fr.Top;
  tb.Top := fr.Top - TitleH;
  InflateRect(tb, 1, 0);
  br := CreateSolidBrush(GetSysColor(COLOR_ACTIVECAPTION));
  FillRect(dc, tb, br);
  DeleteObject(br);
  SetBkMode(dc, TRANSPARENT);
  SetTextColor(dc, RGB(255, 255, 255));
  r := tb;
  r.Left := r.Left + S(8);
  t := Model.Caption;
  DrawTextW(dc, PWideChar(t), Length(t), r, DT_SINGLELINE or DT_LEFT or DT_VCENTER or DT_NOPREFIX or DT_END_ELLIPSIS);
  { 클라이언트 영역 + 격자 }
  br := CreateSolidBrush(GetSysColor(COLOR_BTNFACE));
  FillRect(dc, fr, br);
  DeleteObject(br);
  gy := 0;
  while gy < Model.Height do
  begin
    gx := 0;
    while gx < Model.Width do
    begin
      SetPixel(dc, OrgX + S(gx), OrgY + S(gy), RGB(150, 150, 150));
      Inc(gx, GRID);
    end;
    Inc(gy, GRID);
  end;
  { 컴포넌트 (앞쪽 = 뒤에 그려짐) }
  for i := 0 to Model.Count - 1 do
  begin
    r := CompRectPx(Model.Comps[i]);
    DrawComp(dc, Model.Comps[i], r);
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
      DrawHandle(dc, HandleRect(i, r), RGB(255, 255, 255));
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
begin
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
procedure RebuildToolbox(const Backend: UnicodeString);
var
  k: TCompKind;
  nm: UnicodeString;
begin
  if Backend = ToolBackend then Exit;
  ToolBackend := Backend;
  SendMessageW(hTool, LB_RESETCONTENT, 0, 0);
  SetLength(ToolKinds, 0);
  SendMessageW(hTool, LB_ADDSTRING, 0, LPARAM(PWideChar('선택 (포인터)')));
  for k := Low(TCompKind) to High(TCompKind) do
  begin
    if (Backend <> '') and not KindSupported(Backend, k) then Continue;
    nm := KindName[k];
    SendMessageW(hTool, LB_ADDSTRING, 0, LPARAM(PWideChar(nm)));
    SetLength(ToolKinds, Length(ToolKinds) + 1);
    ToolKinds[High(ToolKinds)] := k;
  end;
  SendMessageW(hTool, LB_SETCURSEL, 0, 0);
  ToolSel := 0;
end;

procedure CreateDesigner(Parent: HWND; Inst: HINST; ADpi: Integer; UIFont: HFONT);
var
  wc: WNDCLASSW;
  lf: TLogFont;
  k: TCompKind;
  nm: UnicodeString;
begin
  hParentWnd := Parent;
  Dpi := ADpi;
  FUIFont := UIFont;
  { 디자인용 글꼴: 실행되는 프로그램과 같은 DEFAULT_GUI_FONT 를 DPI 비율로 확대 }
  FillChar(lf, SizeOf(lf), 0);
  GetObject(GetStockObject(DEFAULT_GUI_FONT), SizeOf(lf), @lf);
  lf.lfHeight := MulDiv(lf.lfHeight, Dpi, 96);
  DesignFont := CreateFontIndirect(lf);

  FillChar(wc, SizeOf(wc), 0);
  wc.style := CS_DBLCLKS;
  wc.lpfnWndProc := @SurfaceProc;
  wc.hInstance := Inst;
  wc.hCursor := LoadCursor(0, IDC_ARROW);
  wc.lpszClassName := CLS_SURFACE;
  RegisterClassW(wc);

  hTool := CreateWindowExW(WS_EX_CLIENTEDGE, 'LISTBOX', '', WS_CHILD or LBS_NOTIFY or WS_VSCROLL or
    LBS_NOINTEGRALHEIGHT, 0, 0, 10, 10, Parent, HMENU(PtrUInt(ID_DS_TOOL)), Inst, nil);
  SendMessageW(hTool, WM_SETFONT, WPARAM(UIFont), 1);
  RebuildToolbox('');

  hSurface := CreateWindowExW(0, CLS_SURFACE, '', WS_CHILD or WS_CLIPSIBLINGS or WS_TABSTOP,
    0, 0, 10, 10, Parent, HMENU(PtrUInt(ID_DS_SURFACE)), Inst, nil);

  hProps := CreateWindowExW(WS_EX_CLIENTEDGE, 'LISTBOX', '', WS_CHILD or LBS_OWNERDRAWFIXED or
    LBS_NOTIFY or LBS_NOINTEGRALHEIGHT or WS_VSCROLL, 0, 0, 10, 10, Parent,
    HMENU(PtrUInt(ID_DS_PROPS)), Inst, nil);
  SendMessageW(hProps, LB_SETITEMHEIGHT, 0, S(22));

  hPEdit := CreateWindowExW(0, 'EDIT', '', WS_CHILD or WS_BORDER or ES_AUTOHSCROLL, 0, 0, 10, 10,
    Parent, HMENU(PtrUInt(ID_DS_PEDIT)), Inst, nil);
  SendMessageW(hPEdit, WM_SETFONT, WPARAM(UIFont), 1);
{$IFDEF CPU64}
  OldEditProc := Pointer(SetWindowLongPtrW(hPEdit, GWL_WNDPROC, LONG_PTR(@PEditProc)));
{$ELSE}
  OldEditProc := Pointer(SetWindowLongW(hPEdit, GWL_WNDPROC, LongInt(@PEditProc)));
{$ENDIF}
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
  ShowWindow(hProps, f);
end;

procedure LayoutDesigner(X, Y, W, H: Integer);
var
  tw, pw: Integer;
begin
  tw := S(120);
  pw := S(270);
  MoveWindow(hTool, X, Y, tw, H, True);
  MoveWindow(hSurface, X + tw, Y, W - tw - pw, H, True);
  MoveWindow(hProps, X + W - pw, Y, pw, H, True);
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
    ID_DS_PROPS:
      if Notify = LBN_SELCHANGE then
        BeginEdit(Integer(SendMessageW(hProps, LB_GETCURSEL, 0, 0)));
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
