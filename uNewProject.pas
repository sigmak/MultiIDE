unit uNewProject;
{ 새 프로젝트 마법사: 컴파일러 선택(설치 여부 표시) + 콘솔/GUI 선택 }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

uses
  Windows;

{ 확인하면 True. ProfIdx = 선택한 컴파일러, Gui = 폼 프로젝트 여부 }
function ShowNewProject(Owner: HWND; Font: HFONT; var ProfIdx: Integer; out Gui: Boolean;
  var ProjName, ProjRoot: UnicodeString): Boolean;
function ConsoleTemplate(const ExeName: UnicodeString): RawByteString;

implementation

uses
  Messages, SysUtils, ShellAPI, CommCtrl, ActiveX, ShlObj, uProfile, uCodeGen;

const
  CLS = 'MultiIDENewProject';
  ID_LIST = 10; ID_CONSOLE = 11; ID_GUI = 12; ID_WEB = 13; ID_BROWSE = 14;

var
  hDlg, hList, hInfo, hCon, hGui, hWeb, hOk, hName, hRoot: HWND;
  NameText, RootText: UnicodeString;
  Done, Accepted, IsGui: Boolean;
  Sel: Integer;

function InstallUrl(const Exe: UnicodeString): UnicodeString;
var
  e: UnicodeString;
begin
  e := LowerCase(Exe);
  if e = 'fpc.exe' then Result := 'https://www.freepascal.org/download.html'
  else if e = 'fbc.exe' then Result := 'https://freebasic.net/'
  else if e = 'bcc32.exe' then Result := 'https://www.embarcadero.com/free-tools'
  else if e = 'g95.exe' then Result := 'https://www.g95.org/'
  else if e = 'gfortran.exe' then Result := 'https://www.msys2.org/'
  else if e = 'javac.exe' then Result := 'https://adoptium.net/'
  else if e = 'python.exe' then Result := 'https://www.python.org/downloads/windows/'
  else if e = 'cobc.exe' then Result := 'https://gnucobol.sourceforge.io/'
  else if (e = 'csc.exe') or (e = 'vbc.exe') then
    Result := 'https://dotnet.microsoft.com/download/dotnet-framework'
  else Result := '';
end;

function ConsoleTemplate(const ExeName: UnicodeString): RawByteString;
const
  N = #13#10;
var
  e: UnicodeString;
begin
  e := LowerCase(ExeName);
  if e = 'fpc.exe' then
    Result := 'program Project1;' + N + 'begin' + N + '  WriteLn(''Hello'');' + N + 'end.' + N
  else if e = 'fbc.exe' then
    Result := 'Print "Hello"' + N
  else if e = 'bcc32.exe' then
    Result := '#include <stdio.h>' + N + N + 'int main(void)' + N + '{' + N +
      '    printf("Hello\n");' + N + '    return 0;' + N + '}' + N
  else if (e = 'g95.exe') or (e = 'gfortran.exe') then
    Result := 'program project1' + N + '  print *, "Hello"' + N + 'end program' + N
  else if e = 'javac.exe' then
    Result := '// Save as Main.java' + N + 'class Main {' + N +
      '    public static void main(String[] args) {' + N +
      '        System.out.println("Hello");' + N + '    }' + N + '}' + N
  else if e = 'python.exe' then
    Result := 'print("Hello")' + N
  else if e = 'cobc.exe' then
    Result := '       IDENTIFICATION DIVISION.' + N + '       PROGRAM-ID. PROJECT1.' + N +
      '       PROCEDURE DIVISION.' + N + '           DISPLAY "Hello".' + N +
      '           STOP RUN.' + N
  else if e = 'csc.exe' then
    Result := 'using System;' + N + N + 'class Program' + N + '{' + N +
      '    static void Main()' + N + '    {' + N + '        Console.WriteLine("Hello");' + N +
      '    }' + N + '}' + N
  else if e = 'vbc.exe' then
    Result := 'Module Program' + N + '    Sub Main()' + N +
      '        System.Console.WriteLine("Hello")' + N + '    End Sub' + N + 'End Module' + N
  else
    Result := '';
end;

procedure UpdateSelection;
var
  s, url: UnicodeString;
  inst, canGui: Boolean;
begin
  Sel := SendMessageW(hList, LVM_GETNEXTITEM, WPARAM(-1), LVNI_SELECTED);
  if (Sel < 0) or (Sel > High(Profiles)) then
  begin
    SetWindowTextW(hInfo, '');
    EnableWindow(hWeb, False);
    EnableWindow(hOk, False);
    Exit;
  end;
  inst := Profiles[Sel].ExePath <> '';
  url := InstallUrl(Profiles[Sel].ExeName);
  canGui := CodeGenKnown(Profiles[Sel].CodeGen);
  if inst then
    s := '설치 경로:' + #13#10 + Profiles[Sel].ExePath
  else
    s := '설치 안 됨 (' + Profiles[Sel].ExeName + ')' + #13#10 + '다운로드: ' + url;
  SetWindowTextW(hInfo, PWideChar(s));
  EnableWindow(hWeb, (not inst) and (url <> ''));
  EnableWindow(hOk, inst);
  EnableWindow(hGui, canGui);
  if not canGui then
  begin
    SendMessageW(hGui, BM_SETCHECK, BST_UNCHECKED, 0);
    SendMessageW(hCon, BM_SETCHECK, BST_CHECKED, 0);
  end;
end;

function EditText(Wnd: HWND): UnicodeString;
var
  buf: array[0..519] of WideChar;
begin
  GetWindowTextW(Wnd, @buf[0], Length(buf));
  Result := Trim(UnicodeString(PWideChar(@buf[0])));
end;

function ValidName(const S: UnicodeString): Boolean;
var
  i: Integer;
begin
  Result := (S <> '') and CharInSet(S[1], ['A'..'Z', 'a'..'z']);
  for i := 2 to Length(S) do
    Result := Result and CharInSet(S[i], ['A'..'Z', 'a'..'z', '0'..'9', '_']);
end;

procedure BrowseRoot(Wnd: HWND);
var
  bi: TBrowseInfoW;
  pidl: PItemIDList;
  buf: array[0..MAX_PATH] of WideChar;
begin
  FillChar(bi, SizeOf(bi), 0);
  bi.hwndOwner := Wnd;
  bi.lpszTitle := '프로젝트를 만들 위치';
  bi.ulFlags := BIF_RETURNONLYFSDIRS;
  pidl := SHBrowseForFolderW(@bi);
  if pidl = nil then Exit;
  if SHGetPathFromIDListW(pidl, @buf[0]) then SetWindowTextW(hRoot, @buf[0]);
  CoTaskMemFree(pidl);
end;

function DlgProc(Wnd: HWND; Msg: UINT; wp: WPARAM; lp: LPARAM): LRESULT; stdcall;
begin
  Result := 0;
  case Msg of
    WM_COMMAND:
      case LOWORD(wp) of
        ID_WEB:
          ShellExecuteW(Wnd, 'open',
            PWideChar(InstallUrl(Profiles[Sel].ExeName)), nil, nil, SW_SHOWNORMAL);
        ID_BROWSE:
          BrowseRoot(Wnd);
        IDOK:
          if IsWindowEnabled(hOk) then
          begin
            NameText := EditText(hName);
            RootText := EditText(hRoot);
            if (not ValidName(NameText)) or (RootText = '') then
            begin
              MessageBoxW(Wnd, '이름은 영문자로 시작하고 영문/숫자/_ 만 쓸 수 있습니다. 위치도 입력하세요.',
                '새 프로젝트', MB_OK or MB_ICONWARNING);
              Exit;
            end;
            IsGui := SendMessageW(hGui, BM_GETCHECK, 0, 0) = BST_CHECKED;
            Accepted := True;
            Done := True;
          end;
        IDCANCEL:
          Done := True;
      end;
    WM_NOTIFY:
      if (PNMHdr(lp)^.idFrom = ID_LIST) and
         (LongInt(PNMHdr(lp)^.code) = LongInt(LVN_ITEMCHANGED)) then
        UpdateSelection;
    WM_CLOSE:
      Done := True;
  else
    Result := DefWindowProcW(Wnd, Msg, wp, lp);
  end;
end;

function ShowNewProject(Owner: HWND; Font: HFONT; var ProfIdx: Integer; out Gui: Boolean;
  var ProjName, ProjRoot: UnicodeString): Boolean;
var
  wc: WNDCLASSW;
  m: TMsg;
  r: TRect;
  i, dpi: Integer;
  dc: HDC;
  mark: UnicodeString;
  item: TLVItemW;

  function S_(v: Integer): Integer;
  begin
    Result := MulDiv(v, dpi, 96);
  end;

  function Child(const AClass, Text: UnicodeString; Style: DWORD;
    x, y, w, h, Id: Integer): HWND;
  begin
    Result := CreateWindowExW(0, PWideChar(AClass), PWideChar(Text),
      WS_CHILD or WS_VISIBLE or Style, S_(x), S_(y), S_(w), S_(h),
      hDlg, HMENU(PtrInt(Id)), HInstance, nil);
    SendMessageW(Result, WM_SETFONT, WPARAM(Font), 1);
  end;

  procedure AddColumn(Index: Integer; const Title: UnicodeString; Width, Fmt: Integer);
  var
    col: TLVColumnW;
  begin
    FillChar(col, SizeOf(col), 0);
    col.mask := LVCF_TEXT or LVCF_WIDTH or LVCF_FMT;
    col.fmt := Fmt;
    col.cx := S_(Width);
    col.pszText := PWideChar(Title);
    SendMessageW(hList, LVM_INSERTCOLUMNW, Index, LPARAM(@col));
  end;

begin
  dc := GetDC(0);
  dpi := GetDeviceCaps(dc, LOGPIXELSY);
  ReleaseDC(0, dc);

  FillChar(wc, SizeOf(wc), 0);
  wc.lpfnWndProc := @DlgProc;
  wc.hInstance := HInstance;
  wc.hCursor := LoadCursor(0, IDC_ARROW);
  wc.hbrBackground := HBRUSH(COLOR_BTNFACE + 1);
  wc.lpszClassName := CLS;
  RegisterClassW(wc);   { 두 번째 호출부터는 실패해도 무방 }

  r.Left := 0; r.Top := 0; r.Right := S_(560); r.Bottom := S_(470);
  AdjustWindowRect(r, WS_CAPTION or WS_SYSMENU, False);
  hDlg := CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_CONTROLPARENT, CLS, '새 프로젝트',
    WS_POPUP or WS_CAPTION or WS_SYSMENU, 200, 150,
    r.Right - r.Left, r.Bottom - r.Top, Owner, 0, HInstance, nil);

  Child('STATIC', '컴파일러', 0, 12, 8, 536, 18, 0);
  InitCommonControls;
  hList := Child('SysListView32', '', WS_BORDER or WS_TABSTOP or LVS_REPORT or
    LVS_SINGLESEL or LVS_SHOWSELALWAYS or LVS_NOSORTHEADER, 12, 28, 536, 200, ID_LIST);
  SendMessageW(hList, LVM_SETEXTENDEDLISTVIEWSTYLE, 0,
    LVS_EX_FULLROWSELECT or LVS_EX_GRIDLINES);
  AddColumn(0, '컴파일러명', 420, LVCFMT_LEFT);
  AddColumn(1, '설치', 90, LVCFMT_CENTER);
  hInfo := Child('EDIT', '', ES_MULTILINE or ES_READONLY, 12, 236, 536, 58, 0);
  hCon := Child('BUTTON', '콘솔 (도스창)', BS_AUTORADIOBUTTON or WS_GROUP or WS_TABSTOP,
    12, 300, 160, 22, ID_CONSOLE);
  hGui := Child('BUTTON', 'GUI (폼 디자이너)', BS_AUTORADIOBUTTON, 190, 300, 180, 22, ID_GUI);
  Child('STATIC', '이름', 0, 12, 340, 50, 20, 0);
  hName := Child('EDIT', ProjName, WS_BORDER or WS_TABSTOP or WS_GROUP or ES_AUTOHSCROLL,
    70, 336, 478, 24, 0);
  Child('STATIC', '위치', 0, 12, 374, 50, 20, 0);
  hRoot := Child('EDIT', ProjRoot, WS_BORDER or WS_TABSTOP or ES_AUTOHSCROLL, 70, 370, 390, 24, 0);
  Child('BUTTON', '찾아보기', WS_TABSTOP, 468, 368, 80, 28, ID_BROWSE);
  hWeb := Child('BUTTON', '다운로드 페이지', WS_GROUP or WS_TABSTOP, 12, 424, 140, 30, ID_WEB);
  hOk := Child('BUTTON', '만들기', BS_DEFPUSHBUTTON or WS_TABSTOP, 352, 424, 94, 30, IDOK);
  Child('BUTTON', '취소', WS_TABSTOP, 454, 424, 94, 30, IDCANCEL);
  SendMessageW(hCon, BM_SETCHECK, BST_CHECKED, 0);

  for i := 0 to High(Profiles) do
  begin
    FillChar(item, SizeOf(item), 0);
    item.mask := LVIF_TEXT;
    item.iItem := i;
    item.pszText := PWideChar(Profiles[i].Name);
    SendMessageW(hList, LVM_INSERTITEMW, 0, LPARAM(@item));
    if Profiles[i].ExePath <> '' then mark := 'O' else mark := 'X';
    item.iSubItem := 1;
    item.pszText := PWideChar(mark);
    SendMessageW(hList, LVM_SETITEMTEXTW, i, LPARAM(@item));
  end;
  FillChar(item, SizeOf(item), 0);
  item.stateMask := LVIS_SELECTED or LVIS_FOCUSED;
  item.state := item.stateMask;
  SendMessageW(hList, LVM_SETITEMSTATE, ProfIdx, LPARAM(@item));
  SendMessageW(hList, LVM_ENSUREVISIBLE, ProfIdx, 0);
  UpdateSelection;

  Done := False;
  Accepted := False;
  EnableWindow(Owner, False);
  ShowWindow(hDlg, SW_SHOW);
  SetFocus(hList);
  while not Done and (Longint(GetMessageW(@m, 0, 0, 0)) > 0) do
    if not IsDialogMessageW(hDlg, @m) then
    begin
      TranslateMessage(m);
      DispatchMessageW(@m);
    end;
  EnableWindow(Owner, True);
  DestroyWindow(hDlg);
  SetActiveWindow(Owner);

  Result := Accepted;
  Gui := IsGui;
  if Accepted then
  begin
    ProfIdx := Sel;
    ProjName := NameText;
    ProjRoot := RootText;
  end;
end;

end.
