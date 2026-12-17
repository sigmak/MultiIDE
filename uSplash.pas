unit uSplash;
{ 시작(로고) 화면, 정보(About) 창, 앱 아이콘 — 모두 GDI 로 직접 그린다 (리소스 파일 없음) }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  Windows;

const
  APP_NAME = 'MultiIDE';
  APP_VERSION = '0.13.0';

function BuildDateStr: UnicodeString;
function CompilerStr: UnicodeString;
procedure ShowSplash(ADpi: Integer);
procedure SplashStatus(const Msg: UnicodeString; Percent: Integer);
procedure CloseSplash(MinMs: DWORD);
function MakeAppIcon(Size: Integer): HICON;
procedure ShowAbout(Owner: HWND; ADpi: Integer; const Info: UnicodeString);

implementation

uses
  SysUtils;

const
  CLS_SPLASH = 'MIDESplash';
  CLS_ABOUT = 'MIDEAbout';
  ID_ABOUT_OK = 1;
  ID_ABOUT_EDIT = 2;
  CLEARTYPE_QUALITY = 5;

var
  Dpi: Integer = 96;
  hSplash: HWND = 0;
  SplashMsg: UnicodeString = '';
  SplashPct: Integer = 0;
  SplashStart: DWORD = 0;
  AboutInfo: UnicodeString;
  hAbout: HWND = 0;
  hAboutEdit: HWND = 0;
  AboutOwner: HWND = 0;
  ClassesDone: Boolean = False;

function S(X: Integer): Integer;
begin
  Result := MulDiv(X, Dpi, 96);
end;

function BuildDateStr: UnicodeString;
begin
  Result := {$I %DATE%};
end;

function CompilerStr: UnicodeString;
begin
  Result := 'Free Pascal ' + {$I %FPCVERSION%} + ' (' + {$I %FPCTARGET%} + ')';
end;

function MkFont(Height: Integer; Bold: Boolean; const Face: UnicodeString = 'Segoe UI'): HFONT;
var
  w: Integer;
begin
  if Bold then w := FW_BOLD else w := FW_NORMAL;
  Result := CreateFontW(-Height, 0, 0, 0, w, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
    CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_DONTCARE, PWideChar(Face));
end;

procedure TextOutR(dc: HDC; X, Y: Integer; const T: UnicodeString; Font: HFONT; Color: COLORREF);
var
  old: HGDIOBJ;
begin
  old := SelectObject(dc, Font);
  SetTextColor(dc, Color);
  SetBkMode(dc, TRANSPARENT);
  TextOutW(dc, X, Y, PWideChar(T), Length(T));
  SelectObject(dc, old);
end;

{ 로고: 둥근 사각형 + M + 세 개의 언어 점 }
procedure DrawLogo(dc: HDC; X, Y, Size: Integer);
var
  br: HBRUSH;
  oldB, oldP, pen, oldF: HGDIOBJ;
  f: HFONT;
  r: TRect;
  d, i, gap, x0: Integer;
  cols: array[0..2] of COLORREF;
begin
  br := CreateSolidBrush(RGB(255, 196, 45));
  pen := CreatePen(PS_SOLID, Size div 24 + 1, RGB(255, 255, 255));
  oldB := SelectObject(dc, br);
  oldP := SelectObject(dc, pen);
  RoundRect(dc, X, Y, X + Size, Y + Size, Size div 4, Size div 4);
  SelectObject(dc, oldP);
  SelectObject(dc, oldB);
  DeleteObject(pen);
  DeleteObject(br);
  f := MkFont(Size * 62 div 100, True, 'Georgia');
  oldF := SelectObject(dc, f);
  SetTextColor(dc, RGB(22, 32, 86));
  SetBkMode(dc, TRANSPARENT);
  r.Left := X;
  r.Top := Y - Size div 12;
  r.Right := X + Size;
  r.Bottom := Y + Size;
  DrawTextW(dc, 'M', 1, r, DT_SINGLELINE or DT_CENTER or DT_VCENTER or DT_NOPREFIX);
  SelectObject(dc, oldF);
  DeleteObject(f);
  cols[0] := RGB(220, 60, 60);
  cols[1] := RGB(40, 170, 80);
  cols[2] := RGB(40, 110, 220);
  d := Size div 9;
  gap := d div 2;
  x0 := X + (Size - (3 * d + 2 * gap)) div 2;
  for i := 0 to 2 do
  begin
    br := CreateSolidBrush(cols[i]);
    oldB := SelectObject(dc, br);
    Ellipse(dc, x0 + i * (d + gap), Y + Size - 2 * d, x0 + i * (d + gap) + d, Y + Size - d);
    SelectObject(dc, oldB);
    DeleteObject(br);
  end;
end;

procedure DrawBanner(dc: HDC; const RC: TRect; WithProgress: Boolean);
var
  y, w, h, r, g, b, bx0, bx1, by0, by1: Integer;
  br: HBRUSH;
  line: TRect;
  fT, fS, fN, fL: HFONT;
  t: UnicodeString;
begin
  w := RC.Right - RC.Left;
  h := RC.Bottom - RC.Top;
  for y := 0 to h - 1 do
  begin
    r := 18 + (y * 40) div h;
    g := 26 + (y * 18) div h;
    b := 70 + (y * 60) div h;
    br := CreateSolidBrush(RGB(r, g, b));
    line.Left := RC.Left;
    line.Right := RC.Right;
    line.Top := RC.Top + y;
    line.Bottom := line.Top + 1;
    FillRect(dc, line, br);
    DeleteObject(br);
  end;
  DrawLogo(dc, RC.Left + S(34), RC.Top + S(34), S(112));
  fT := MkFont(S(40), True);
  fS := MkFont(S(14), False);
  fN := MkFont(S(12), False);
  fL := MkFont(S(11), False);
  TextOutR(dc, RC.Left + S(172), RC.Top + S(26), APP_NAME, fT, RGB(255, 255, 255));
  TextOutR(dc, RC.Left + S(174), RC.Top + S(78), 'Multi-Compiler Visual Development Environment', fS, RGB(205, 215, 245));
  TextOutR(dc, RC.Left + S(174), RC.Top + S(106), 'Version ' + APP_VERSION + '   ·   ' + BuildDateStr, fN, RGB(255, 214, 120));
  TextOutR(dc, RC.Left + S(174), RC.Top + S(132), 'FPC · FreeBASIC · C(BCC) · gfortran · COBOL', fL, RGB(170, 185, 230));
  TextOutR(dc, RC.Left + S(174), RC.Top + S(150), 'Java · Python · C# · VB.NET   —   Form Designer', fL, RGB(170, 185, 230));
  if WithProgress then
  begin
    t := SplashMsg;
    TextOutR(dc, RC.Left + S(34), RC.Bottom - S(66), t, fL, RGB(220, 228, 250));
    bx0 := RC.Left + S(34);
    bx1 := RC.Right - S(34);
    by0 := RC.Bottom - S(36);
    by1 := by0 + S(8);
    br := CreateSolidBrush(RGB(10, 14, 40));
    line.Left := bx0;
    line.Top := by0;
    line.Right := bx1;
    line.Bottom := by1;
    FillRect(dc, line, br);
    DeleteObject(br);
    br := CreateSolidBrush(RGB(255, 196, 45));
    line.Right := bx0 + MulDiv(bx1 - bx0, SplashPct, 100);
    FillRect(dc, line, br);
    DeleteObject(br);
    TextOutR(dc, RC.Right - S(190), RC.Bottom - S(66), 'Pure Win32 · Scintilla', fL, RGB(140, 155, 210));
  end;
  DeleteObject(fT);
  DeleteObject(fS);
  DeleteObject(fN);
  DeleteObject(fL);
end;

{ ---------------------------------------------------------------- 시작 화면 }

procedure PaintBuffered(Wnd: HWND; WithProgress: Boolean);
var
  ps: TPaintStruct;
  dc, mdc: HDC;
  bmp, oldB: HBITMAP;
  rc: TRect;
begin
  dc := BeginPaint(Wnd, ps);
  GetClientRect(Wnd, rc);
  mdc := CreateCompatibleDC(dc);
  bmp := CreateCompatibleBitmap(dc, rc.Right, rc.Bottom);
  oldB := SelectObject(mdc, bmp);
  DrawBanner(mdc, rc, WithProgress);
  BitBlt(dc, 0, 0, rc.Right, rc.Bottom, mdc, 0, 0, SRCCOPY);
  SelectObject(mdc, oldB);
  DeleteObject(bmp);
  DeleteDC(mdc);
  EndPaint(Wnd, ps);
end;

function SplashProc(Wnd: HWND; AMsg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
begin
  case AMsg of
    WM_PAINT:
      begin
        PaintBuffered(Wnd, True);
        Result := 0;
        Exit;
      end;
    WM_ERASEBKGND:
      begin
        Result := 1;
        Exit;
      end;
  end;
  Result := DefWindowProcW(Wnd, AMsg, WP, LP);
end;

function AboutProc(Wnd: HWND; AMsg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
begin
  case AMsg of
    WM_PAINT:
      begin
        PaintBuffered(Wnd, False);
        Result := 0;
        Exit;
      end;
    WM_ERASEBKGND:
      begin
        Result := 1;
        Exit;
      end;
    WM_COMMAND:
      begin
        if LoWord(WP) = ID_ABOUT_OK then DestroyWindow(Wnd);
        Result := 0;
        Exit;
      end;
    WM_CLOSE:
      begin
        DestroyWindow(Wnd);
        Result := 0;
        Exit;
      end;
    WM_KEYDOWN:
      begin
        if WP = VK_ESCAPE then DestroyWindow(Wnd);
        Result := 0;
        Exit;
      end;
  end;
  Result := DefWindowProcW(Wnd, AMsg, WP, LP);
end;

procedure RegisterClasses;
var
  wc: WNDCLASSW;
begin
  if ClassesDone then Exit;
  ClassesDone := True;
  FillChar(wc, SizeOf(wc), 0);
  wc.lpfnWndProc := @SplashProc;
  wc.hInstance := HInstance;
  wc.hCursor := LoadCursor(0, IDC_ARROW);
  wc.lpszClassName := CLS_SPLASH;
  RegisterClassW(wc);
  FillChar(wc, SizeOf(wc), 0);
  wc.lpfnWndProc := @AboutProc;
  wc.hInstance := HInstance;
  wc.hCursor := LoadCursor(0, IDC_ARROW);
  wc.hbrBackground := HBRUSH(COLOR_BTNFACE + 1);
  wc.lpszClassName := CLS_ABOUT;
  RegisterClassW(wc);
end;

procedure Pump;
var
  m: TMsg;
begin
  while PeekMessageW(m, 0, 0, 0, PM_REMOVE) do
  begin
    TranslateMessage(m);
    DispatchMessageW(m);
  end;
end;

procedure ShowSplash(ADpi: Integer);
var
  w, h, x, y: Integer;
begin
  Dpi := ADpi;
  RegisterClasses;
  w := S(560);
  h := S(300);
  x := (GetSystemMetrics(SM_CXSCREEN) - w) div 2;
  y := (GetSystemMetrics(SM_CYSCREEN) - h) div 2;
  SplashStart := DWORD(GetTickCount64);
  hSplash := CreateWindowExW(WS_EX_TOPMOST or WS_EX_TOOLWINDOW, CLS_SPLASH, APP_NAME, WS_POPUP or WS_VISIBLE,
    x, y, w, h, 0, 0, HInstance, nil);
  ShowWindow(hSplash, SW_SHOWNOACTIVATE);
  UpdateWindow(hSplash);
  Pump;
end;

procedure SplashStatus(const Msg: UnicodeString; Percent: Integer);
begin
  SplashMsg := Msg;
  SplashPct := Percent;
  if hSplash <> 0 then
  begin
    InvalidateRect(hSplash, nil, False);
    UpdateWindow(hSplash);
    Pump;
  end;
end;

procedure CloseSplash(MinMs: DWORD);
begin
  if hSplash = 0 then Exit;
  SplashMsg := '준비 완료';
  SplashPct := 100;
  InvalidateRect(hSplash, nil, False);
  UpdateWindow(hSplash);
  while (DWORD(GetTickCount64) - SplashStart) < MinMs do
  begin
    Pump;
    Sleep(15);
  end;
  DestroyWindow(hSplash);
  hSplash := 0;
  Pump;
end;

{ 앱 아이콘: 로고를 비트맵에 그려 CreateIconIndirect 로 만든다 }
function MakeAppIcon(Size: Integer): HICON;
var
  sdc, cdc, mdc: HDC;
  cbmp, mbmp, oc, om: HBITMAP;
  ii: TIconInfo;
  rc: TRect;
  br: HBRUSH;
  oldB, oldP: HGDIOBJ;
  saveDpi: Integer;
begin
  sdc := GetDC(0);
  cdc := CreateCompatibleDC(sdc);
  mdc := CreateCompatibleDC(sdc);
  cbmp := CreateCompatibleBitmap(sdc, Size, Size);
  mbmp := CreateBitmap(Size, Size, 1, 1, nil);
  oc := SelectObject(cdc, cbmp);
  om := SelectObject(mdc, mbmp);
  rc.Left := 0;
  rc.Top := 0;
  rc.Right := Size;
  rc.Bottom := Size;
  br := CreateSolidBrush(RGB(22, 32, 86));
  FillRect(cdc, rc, br);
  DeleteObject(br);
  DrawLogo(cdc, 0, 0, Size);
  { 마스크: 흰색 = 투명, 둥근 사각형 안쪽은 검정 = 불투명 }
  FillRect(mdc, rc, GetStockObject(WHITE_BRUSH));
  oldB := SelectObject(mdc, GetStockObject(BLACK_BRUSH));
  oldP := SelectObject(mdc, GetStockObject(BLACK_PEN));
  RoundRect(mdc, 0, 0, Size, Size, Size div 4, Size div 4);
  SelectObject(mdc, oldB);
  SelectObject(mdc, oldP);
  SelectObject(cdc, oc);
  SelectObject(mdc, om);
  ii.fIcon := True;
  ii.xHotspot := 0;
  ii.yHotspot := 0;
  ii.hbmMask := mbmp;
  ii.hbmColor := cbmp;
  Result := CreateIconIndirect(ii);
  DeleteObject(cbmp);
  DeleteObject(mbmp);
  DeleteDC(cdc);
  DeleteDC(mdc);
  ReleaseDC(0, sdc);
  saveDpi := Dpi;
  Dpi := saveDpi;
end;

{ 정보 창 }
procedure ShowAbout(Owner: HWND; ADpi: Integer; const Info: UnicodeString);
var
  w, h, x, y, bh: Integer;
  hBtn: HWND;
  m: TMsg;
  f: HFONT;
  txt: UnicodeString;
begin
  Dpi := ADpi;
  RegisterClasses;
  AboutOwner := Owner;
  w := S(580);
  h := S(560);
  x := (GetSystemMetrics(SM_CXSCREEN) - w) div 2;
  y := (GetSystemMetrics(SM_CYSCREEN) - h) div 2;
  bh := S(200);
  hAbout := CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_TOPMOST, CLS_ABOUT, 'MultiIDE 정보',
    WS_POPUP or WS_CAPTION or WS_SYSMENU or WS_VISIBLE, x, y, w, h, Owner, 0, HInstance, nil);
  f := MkFont(S(12), False, 'Consolas');
  txt := StringReplace(Info, #10, #13#10, [rfReplaceAll]);
  hAboutEdit := CreateWindowExW(WS_EX_CLIENTEDGE, 'EDIT', PWideChar(txt),
    WS_CHILD or WS_VISIBLE or WS_VSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL,
    S(12), bh + S(8), w - S(12) * 2 - S(16), h - bh - S(100), hAbout, HMENU(PtrUInt(ID_ABOUT_EDIT)), HInstance, nil);
  SendMessageW(hAboutEdit, WM_SETFONT, WPARAM(f), 1);
  hBtn := CreateWindowExW(0, 'BUTTON', '확인', WS_CHILD or WS_VISIBLE or BS_DEFPUSHBUTTON or WS_TABSTOP,
    (w - S(16)) div 2 - S(45), h - S(90), S(90), S(28), hAbout, HMENU(PtrUInt(ID_ABOUT_OK)), HInstance, nil);
  SendMessageW(hBtn, WM_SETFONT, WPARAM(GetStockObject(DEFAULT_GUI_FONT)), 1);
  if Owner <> 0 then EnableWindow(Owner, False);
  SetFocus(hBtn);
  while IsWindow(hAbout) and GetMessageW(m, 0, 0, 0) do
  begin
    if not IsDialogMessageW(hAbout, m) then
    begin
      TranslateMessage(m);
      DispatchMessageW(m);
    end;
  end;
  if Owner <> 0 then
  begin
    EnableWindow(Owner, True);
    SetForegroundWindow(Owner);
  end;
  DeleteObject(f);
  hAbout := 0;
end;

end.
