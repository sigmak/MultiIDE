unit uMain;
{ MultiIDE 메인 창: Scintilla 에디터 + 컴파일러 프로필 + 빌드/실행/오류 점프,
  폼 디자이너 연결 (순수 Win32, LCL 없음) }
{$mode objfpc}{$H+}{$modeswitch unicodestrings}{$codepage utf8}

interface

procedure RunIDE;

implementation

uses
  Windows, SysUtils, CommCtrl, CommDlg, ShellAPI, RegExpr,
  uSci, uUtil, uIni, uProfile, uBuild, uDebug, uComplete, uFind, uFormModel, uCodeGen, uDesigner, uSplash, uNewProject, uProject;

const
  CLS_MAIN = 'MultiIDEMainWnd';
  CLEARTYPE_QUALITY = 5;

  ID_COMBO = 201;  ID_TAB = 202;  ID_SCI = 203;  ID_OUT = 204;  ID_STATUS = 205;
  ID_BTN_BUILD = 211;  ID_BTN_RUN = 212;  ID_BTN_STOP = 213;

  IDM_NEW = 101;  IDM_OPEN = 102;  IDM_SAVE = 103;  IDM_SAVEAS = 104;
  IDM_CLOSE = 105;  IDM_EXIT = 106;
  IDM_UNDO = 121;  IDM_REDO = 122;  IDM_CUT = 123;  IDM_COPY = 124;
  IDM_PASTE = 125;  IDM_SELALL = 126;  IDM_AUTOC_SHOW = 127;
  IDM_BUILD = 141;  IDM_BUILDRUN = 142;  IDM_RUN = 143;  IDM_STOP = 144;
  IDM_NEXTERR = 145;
  IDM_SETEXE = 161;  IDM_RELOAD = 162;
  IDM_ABOUT = 181;
  IDM_NEWFORM = 107;  IDM_NEWPROJ = 199;  IDM_ADDFILE = 198;  IDM_OPENPROJ = 197;  IDM_TOGGLE = 163;  IDM_PACK = 146;
  IDM_REGSVR = 164;  IDM_OCXINFO = 165;  IDM_NETTYPES = 166;
  IDM_AUTOC_TOGGLE = 167;
  IDM_CALLTIP_TOGGLE = 168;
  IDM_FIND = 128;  IDM_REPLACE = 129;  IDM_FINDNEXT = 130;
  IDM_FINDPREV = 131;  IDM_GOTOLINE = 132;
  IDM_BM_TOGGLE = 133;  IDM_BM_NEXT = 134;  IDM_BM_PREV = 135;
  IDM_BM_CLEAR = 136;

  { 찾기/바꾸기·줄 이동 대화상자 컨트롤 }
  IDC_FIND_COMBO = 301;  IDC_REPL_COMBO = 302;
  IDC_FIND_NEXT = 303;  IDC_FIND_PREV = 304;
  IDC_REPLACE_ONE = 305;  IDC_REPLACE_ALL = 306;
  IDC_FIND_CASE = 307;  IDC_FIND_WORD = 308;  IDC_FIND_REGEX = 309;
  IDC_FIND_CLOSE = 310;  IDC_FIND_STATUS = 311;
  IDC_GOTO_EDIT = 321;  IDC_GOTO_OK = 322;  IDC_GOTO_CANCEL = 323;
  CLS_FIND = 'MIDFindDlg';
  CLS_GOTO = 'MIDGotoDlg';
  IDM_DBG_START = 151;  IDM_DBG_CONT = 152;  IDM_DBG_OVER = 153;
  IDM_DBG_IN = 154;  IDM_DBG_OUT = 155;  IDM_DBG_STOP = 156;
  IDM_DBG_BP = 157;  IDM_DBG_CLEARBP = 158;

  MARK_BP = 1;    { 중단점 마커 번호 }
  MARK_EXEC = 2;  { 현재 실행 줄 마커 번호 }
  MARK_BOOKMARK = 3;  { 북마크 마커 번호 }

  ID_TIMER_DBG = 9001;      { 디버거 응답 워치독 타이머 }
  DBG_DRAIN_MAX = 200;      { 한 번의 메시지에서 처리할 디버거 출력 줄 상한 }
  DBG_WATCH_MS = 10000;     { 이 시간 동안 응답이 없으면 출력창에 안내 }

  COMP_CACHE_MS = 1000;        { 자동완성 후보 캐시 갱신 간격 }
  COMP_MAX_CANDIDATES = 200;   { 팝업에 표시할 후보 상한 }
  COMP_MAX_SCAN_BYTES = 2000000; { 이보다 큰 문서는 식별자 스캔 생략 (키워드만) }

  SS_CENTERIMAGE_ = $200;

type
  TDoc = record
    Path: UnicodeString;       { 빈 문자열이면 제목 없음 }
    Title: UnicodeString;
    SciDoc: Pointer;
    Prof: Integer;
    CodePage: Integer;         { 65001 = UTF-8, 그 외 = ANSI }
    Bom: Boolean;
    Modified: Boolean;
    CaretPos, SelStartPos, SelEndPos, TopLine: Integer;
    Kind: Integer;             { 0 = 코드, 1 = 폼 디자이너(.mfm) }
    Form: TFormModel;
    CodePath: UnicodeString;   { 폼에 대응하는 소스 파일 }
    Bookmarks: TBookmarkLines; { 북마크 줄 번호 (문서별) }
  end;

  TBreakpoint = record
    Path: UnicodeString;
    Line: Integer;        { 1부터 }
    BpNo: Integer;       { 디버거 중단점 번호 (0 = 아직 삽입 안 됨, -1 = 응답 대기, -2 = 삽입 실패, jdb는 1 = 설정됨) }
    Spec: UnicodeString;  { jdb 중단점 지정 (클래스:줄, 응답 대조용) }
  end;

  TOutLine = record
    Text, Path: UnicodeString;
    Sev: Integer;              { 0 일반, 1 참고, 2 경고, 3 오류 }
    Line, Col: Integer;
  end;

  TDbgCmd = record
    Cmd: UnicodeString;
    Kind: Integer;             { 0 일반, 1 where 수집, 2 변수 수집 }
  end;

var
  hMain, hLabel, hCombo, hBtnBuild, hBtnRun, hBtnStop: HWND;
  hTab, hSci, hOut, hStatus: HWND;
  hSciDll, hLexDll: HMODULE;
  hAccel: Windows.HACCEL;
  UIFont, CodeFont: HFONT;
  hIconBig, hIconSm: HICON;
  Dpi: Integer = 96;
  AppDir, SettingsPath: UnicodeString;
  Settings: TIni;
  CreateLexerFn: function(Name: PAnsiChar): Pointer; stdcall;
  OrigPath: UnicodeString;

  Docs: array of TDoc;
  Cur: Integer = -1;
  UntitledNo: Integer = 0;
  Switching: Boolean = False;

  OutLines: array of TOutLine;
  OutH: Integer = 170;
  Dragging: Boolean = False;

  ReErr: TRegExpr;
  BuildProf: Integer = -1;
  UtilMode: Boolean = False;
  BuildTarget: UnicodeString;
  BuildDir: UnicodeString;
  BuildErrs, BuildWarns: Integer;
  PendingRun: Boolean = False;
  PackMode: Boolean = False;
  PendingDebug: Boolean = False;   { 디버그 빌드 성공 시 디버거 시작 }
  Breakpoints: array of TBreakpoint;
  DbgActive: Boolean = False;      { gdb 세션 진행 중 }
  DbgStopped: Boolean = False;     { 대상이 중단 상태 }
  DbgProf: Integer = -1;
  DbgTarget: UnicodeString;        { 디버깅 중인 소스 파일 }
  DbgDir: UnicodeString;
  DbgExecPath: UnicodeString;      { 현재 실행 줄 파일 (없으면 빈 문자열) }
  DbgExecLine: Integer = 0;
  DbgDriver: UnicodeString = '';   { 'gdb', 'pdb' 또는 'jdb' }
  PdbStarting: Boolean = False;    { pdb 초기 중단(첫 줄)을 무시하기 위한 표시 }
  PdbReady: Boolean = False;       { pdb 첫 프롬프트를 받았음 (그 전에는 명령 전송 금지) }
  PdbAwaitingPrompt: Boolean = False; { 명령을 보내고 프롬프트 경계를 기다리는 중 }
  PdbCollect: Integer = 0;         { pdb 응답 수집 상태: 0 없음, 1 where, 2 변수 }
  PdbVarsShown: Boolean = False;
  PdbFrameLevel: Integer = 0;
  PdbCmdQueue: array of TDbgCmd;
  JdbReady: Boolean = False;       { jdb 첫 프롬프트를 받았음 (그 전에는 명령 전송 금지) }
  JdbAwaitingPrompt: Boolean = False; { 명령을 보내고 프롬프트 경계를 기다리는 중 }
  JdbCollect: Integer = 0;         { jdb 응답 수집 상태: 0 없음, 1 where, 2 locals }
  JdbVarsShown: Boolean = False;
  JdbCmdQueue: array of TDbgCmd;
  JdbMainClass: UnicodeString;     { 실행 중인 메인 클래스 (패키지 포함) }
  JdbExpectSourceLine: Integer = 0; { 중단 직후 소스 표시 줄 번호 (숨김용, 0 = 없음) }
  DbgLastTick: QWord = 0;          { 마지막 디버거 출력/명령 시각 }
  DbgWatchWarned: Boolean = False;
  hMenuMain: HMENU = 0;
  PackOutPath: UnicodeString;
  BuildStartTick: QWord;
  AutoCompleteEnabled: Boolean = True;   { 입력 중 자동 팝업 (Ctrl+Space 수동 호출은 항상 가능) }
  CompCacheWords: TCompWords;            { 키워드 + 문서 식별자 + 폼 이름 후보 캐시 }
  CompCacheDoc: Pointer = nil;
  CompCachePath: UnicodeString;
  CompCacheProf: Integer = -1;
  CompCacheTick: QWord = 0;
  CompCacheDocLen: Integer = -1;
  CompCacheFormSig: UnicodeString;
  ParamHintEnabled: Boolean = True;     { 함수 파라미터 힌트(콜팁) 표시 }
  CallTipActive: Boolean = False;
  CallTipOpenPos: LRESULT = -1;         { 콜팁을 띄운 여는 괄호 위치 }
  CallTipText: UnicodeString;
  CallTipParam: Integer = -1;
  SigCache: TCompSignatures;            { 현재 문서 정의 시그니처 캐시 }
  SigCacheDoc: Pointer = nil;
  SigCachePath: UnicodeString;
  SigCacheProf: Integer = -1;
  SigCacheTick: QWord = 0;
  SigCacheDocLen: Integer = -1;
  SigForceTick: QWord = 0;              { 정의 강제 재파싱을 한 마지막 시각 }
  BuiltinSigCache: TCompSignatures;     { 내장 시그니처 표 캐시 }
  BuiltinSigLang: Integer = -1;
  { 찾기/바꾸기 대화상자 (모덜리스, 한 번 만들면 숨겼다 다시 쓴다) }
  hFindDlg: HWND = 0;
  hFindCombo, hReplCombo: HWND;
  hFindCase, hFindWord, hFindRegex, hFindStatus: HWND;
  hGotoDlg: HWND = 0;
  hGotoEdit, hGotoLabel: HWND;
  FindHistory: TFindHistory;            { 최근 찾은 문자열 (ide.ini 저장) }
  ReplaceHistory: TFindHistory;         { 최근 바꾼 문자열 }
  LastFindText: UnicodeString;          { 대화상자 없이 F3 로 찾을 때 사용 }
  LastReplaceText: UnicodeString;
  LastFindOpt: TFindOptions;
  { 빈 문자열과 일치하는 정규식(^, x* 등)을 찾은 위치. 다음 F3 에서
    같은 빈 일치를 다시 찾지 않고 한 문자 뒤부터 찾게 한다 }
  LastEmptyFindDoc: Pointer = nil;
  LastEmptyFindPos: LRESULT = -1;
  LastEmptyFindText: UnicodeString;
  LastEmptyFindOpt: TFindOptions;

function S(X: Integer): Integer;
begin
  Result := MulDiv(X, Dpi, 96);
end;

function RGBc(R, G, B: Byte): LongInt;
begin
  Result := R or (G shl 8) or (B shl 16);
end;

procedure Msg(const Text: UnicodeString; Flags: UINT = MB_OK or MB_ICONINFORMATION);
begin
  MessageBoxW(hMain, PWideChar(Text), 'MultiIDE', Flags);
end;

function SendStr(h: HWND; M: UINT; W: WPARAM; const A: AnsiString): LRESULT;
begin
  Result := SendMessageW(h, M, W, LPARAM(PAnsiChar(A)));
end;

{ ---------------------------------------------------------------- 설정 }

function IsForm(Idx: Integer): Boolean;
begin
  Result := (Idx >= 0) and (Idx <= High(Docs)) and (Docs[Idx].Kind = 1);
end;

procedure DoLayout; forward;
function OpenForm(const Path: UnicodeString): Integer; forward;
procedure RefreshDebugMarkers; forward;
procedure LaunchDebugger(const Path: UnicodeString; ProfIdx: Integer); forward;
procedure DebugStop; forward;
procedure InvalidateCompCache; forward;
procedure HideCallTip; forward;
procedure RefreshBookmarkMarkers; forward;
procedure SyncBookmarksFromEditor; forward;

procedure LoadSettings;
var
  raw: RawByteString;
begin
  Settings := TIni.Create;
  if ReadFileBytes(SettingsPath, raw) then
    Settings.LoadFromBytes(raw);
end;

procedure SaveSettings;
begin
  WriteFileBytes(SettingsPath, Settings.SaveToBytes);
end;

{ ---------------------------------------------------------------- 편집기 스타일 }

function KindColor(Kind: Integer): LongInt;
begin
  case Kind of
    KIND_COMMENT:  Result := RGBc(0, 128, 0);
    KIND_NUMBER:   Result := RGBc(200, 80, 0);
    KIND_KEYWORD:  Result := RGBc(0, 0, 200);
    KIND_KEYWORD2: Result := RGBc(128, 0, 160);
    KIND_STRING:   Result := RGBc(163, 21, 21);
    KIND_PREPROC:  Result := RGBc(0, 128, 128);
    KIND_OPERATOR: Result := RGBc(60, 60, 60);
  else
    Result := 0;
  end;
end;

procedure ApplyStyles(ProfIdx: Integer);
var
  i: Integer;
  w: LRESULT;
begin
  SendStr(hSci, SCI_STYLESETFONT, STYLE_DEFAULT, 'Consolas');
  Sci(hSci, SCI_STYLESETSIZE, STYLE_DEFAULT, 10);
  Sci(hSci, SCI_STYLESETFORE, STYLE_DEFAULT, RGBc(0, 0, 0));
  Sci(hSci, SCI_STYLESETBACK, STYLE_DEFAULT, RGBc(255, 255, 255));
  Sci(hSci, SCI_STYLECLEARALL);
  Sci(hSci, SCI_STYLESETFORE, STYLE_LINENUMBER, RGBc(120, 120, 120));
  Sci(hSci, SCI_STYLESETBACK, STYLE_LINENUMBER, RGBc(240, 240, 240));
  Sci(hSci, SCI_SETCARETLINEVISIBLE, 1);
  Sci(hSci, SCI_SETCARETLINEBACK, RGBc(255, 250, 225));
  if (ProfIdx >= 0) and (ProfIdx <= High(Profiles)) then
  begin
    for i := 0 to High(Profiles[ProfIdx].Styles) do
      with Profiles[ProfIdx].Styles[i] do
      begin
        Sci(hSci, SCI_STYLESETFORE, Style, KindColor(Kind));
        if Kind = KIND_COMMENT then Sci(hSci, SCI_STYLESETITALIC, Style, 1);
        if (Kind = KIND_KEYWORD) then Sci(hSci, SCI_STYLESETBOLD, Style, 1);
      end;
    Sci(hSci, SCI_SETTABWIDTH, Profiles[ProfIdx].TabWidth);
    Sci(hSci, SCI_SETINDENT, Profiles[ProfIdx].TabWidth);
    if Profiles[ProfIdx].UseTabs then Sci(hSci, SCI_SETUSETABS, 1)
    else Sci(hSci, SCI_SETUSETABS, 0);
  end;
  Sci(hSci, SCI_SETMARGINTYPEN, 0, SC_MARGIN_NUMBER);
  w := SendStr(hSci, SCI_TEXTWIDTH, STYLE_LINENUMBER, '_99999');
  Sci(hSci, SCI_SETMARGINWIDTHN, 0, w);
  { 중단점/실행 줄 마커 여백 (여백 1) }
  Sci(hSci, SCI_MARKERDEFINE, MARK_BP, SC_MARK_CIRCLE);
  Sci(hSci, SCI_MARKERSETFORE, MARK_BP, RGBc(255, 255, 255));
  Sci(hSci, SCI_MARKERSETBACK, MARK_BP, RGBc(220, 0, 0));
  Sci(hSci, SCI_MARKERDEFINE, MARK_EXEC, SC_MARK_ARROW);
  Sci(hSci, SCI_MARKERSETFORE, MARK_EXEC, RGBc(0, 0, 0));
  Sci(hSci, SCI_MARKERSETBACK, MARK_EXEC, RGBc(255, 210, 0));
  { 북마크는 파란 책갈피 모양으로 중단점(빨간 원)과 구분한다 }
  Sci(hSci, SCI_MARKERDEFINE, MARK_BOOKMARK, SC_MARK_BOOKMARK);
  Sci(hSci, SCI_MARKERSETFORE, MARK_BOOKMARK, RGBc(0, 80, 160));
  Sci(hSci, SCI_MARKERSETBACK, MARK_BOOKMARK, RGBc(80, 170, 255));
  Sci(hSci, SCI_SETMARGINTYPEN, 1, SC_MARGIN_SYMBOL);
  Sci(hSci, SCI_SETMARGINWIDTHN, 1, S(16));
  Sci(hSci, SCI_SETMARGINMASKN, 1,
    (1 shl MARK_BP) or (1 shl MARK_EXEC) or (1 shl MARK_BOOKMARK));
  Sci(hSci, SCI_SETMARGINSENSITIVEN, 1, 1);
end;

{ 현재 문서에 렉서와 키워드를 적용 (렉서는 문서 단위) }
procedure ApplyLexer(ProfIdx: Integer);
var
  lx: Pointer;
  i: Integer;
begin
  if (ProfIdx < 0) or (ProfIdx > High(Profiles)) then Exit;
  with Profiles[ProfIdx] do
  begin
    if Lexer = '' then
    begin
      Sci(hSci, SCI_SETILEXER, 0, 0);
      Exit;
    end;
    lx := nil;
    if Assigned(CreateLexerFn) then
      lx := CreateLexerFn(PAnsiChar(Lexer));
    if lx <> nil then
      Sci(hSci, SCI_SETILEXER, 0, LPARAM(lx))
    else
      SendStr(hSci, SCI_SETLEXERLANGUAGE, 0, Lexer);
    for i := 0 to 3 do
      if Keywords[i] <> '' then
        SendStr(hSci, SCI_SETKEYWORDS, i, Keywords[i]);
  end;
  Sci(hSci, SCI_COLOURISE, 0, -1);
end;

{ ---------------------------------------------------------------- 상태/제목 }

function TabCaption(Idx: Integer): UnicodeString;
begin
  Result := Docs[Idx].Title;
  if Docs[Idx].Modified then Result := Result + ' *';
end;

procedure UpdateTab(Idx: Integer);
var
  it: TTCITEMW;
  cap: UnicodeString;
begin
  cap := TabCaption(Idx);
  FillChar(it, SizeOf(it), 0);
  it.mask := TCIF_TEXT;
  it.pszText := PWideChar(cap);
  SendMessageW(hTab, TCM_SETITEMW, Idx, LPARAM(@it));
end;

procedure UpdateCaption;
var
  t: UnicodeString;
begin
  t := 'MultiIDE';
  if (Cur >= 0) and (Cur <= High(Docs)) then
  begin
    if Docs[Cur].Path <> '' then t := Docs[Cur].Path + ' - MultiIDE'
    else t := Docs[Cur].Title + ' - MultiIDE';
  end;
  SetWindowTextW(hMain, PWideChar(t));
end;

procedure SetStatus(Part: Integer; const T: UnicodeString);
begin
  SendMessageW(hStatus, SB_SETTEXTW, Part, LPARAM(PWideChar(T)));
end;

procedure UpdateStatus;
var
  pos, ln, col: LRESULT;
begin
  if Cur < 0 then Exit;
  if Docs[Cur].Kind = 1 then
  begin
    SetStatus(0, '  폼 디자이너 - 컴포넌트 ' + IntToStr(Docs[Cur].Form.Count) + '개');
    SetStatus(1, 'MFM');
    if (Docs[Cur].Prof >= 0) and (Docs[Cur].Prof <= High(Profiles)) then
      SetStatus(2, Profiles[Docs[Cur].Prof].Name)
    else
      SetStatus(2, '');
    Exit;
  end;
  pos := Sci(hSci, SCI_GETCURRENTPOS);
  ln := Sci(hSci, SCI_LINEFROMPOSITION, pos) + 1;
  col := Sci(hSci, SCI_GETCOLUMN, pos) + 1;
  if DbgActive and DbgStopped then
    SetStatus(0, '  디버거 중단됨 - 줄 ' + IntToStr(ln) + ', 열 ' + IntToStr(col))
  else if DbgActive then
    SetStatus(0, '  디버거 실행 중 - 줄 ' + IntToStr(ln) + ', 열 ' + IntToStr(col))
  else
    SetStatus(0, '  줄 ' + IntToStr(ln) + ', 열 ' + IntToStr(col));
  if Docs[Cur].CodePage = SC_CP_UTF8 then SetStatus(1, 'UTF-8')
  else SetStatus(1, 'ANSI (' + IntToStr(Docs[Cur].CodePage) + ')');
  if (Docs[Cur].Prof >= 0) and (Docs[Cur].Prof <= High(Profiles)) then
    SetStatus(2, Profiles[Docs[Cur].Prof].Name)
  else
    SetStatus(2, '');
end;

procedure SetModified(Idx: Integer; V: Boolean);
begin
  if (Idx < 0) or (Idx > High(Docs)) then Exit;
  if Docs[Idx].Modified = V then Exit;
  Docs[Idx].Modified := V;
  UpdateTab(Idx);
end;

{ ---------------------------------------------------------------- 문서 관리 }

function FindDoc(const Path: UnicodeString): Integer;
var
  i: Integer;
begin
  for i := 0 to High(Docs) do
    if (Docs[i].Path <> '') and (UnicodeCompareText(Docs[i].Path, Path) = 0) then
      Exit(i);
  Result := -1;
end;

function ComboProfile: Integer;
begin
  Result := Integer(SendMessageW(hCombo, CB_GETCURSEL, 0, 0));
  if Result < 0 then Result := 0;
end;

procedure SaveViewState;
begin
  if (Cur >= 0) and (Cur <= High(Docs)) and (Docs[Cur].Kind = 0) then
  begin
    Docs[Cur].CaretPos := Sci(hSci, SCI_GETCURRENTPOS);
    Docs[Cur].SelStartPos := Sci(hSci, SCI_GETSELECTIONSTART);
    Docs[Cur].SelEndPos := Sci(hSci, SCI_GETSELECTIONEND);
    Docs[Cur].TopLine := Sci(hSci, SCI_GETFIRSTVISIBLELINE);
    { 편집으로 줄이 밀렸을 수 있어 마커 위치를 문서 북마크에 되읽는다 }
    SyncBookmarksFromEditor;
  end;
end;

procedure ActivateDoc(Idx: Integer);
begin
  if (Idx < 0) or (Idx > High(Docs)) then Exit;
  if hSci <> 0 then Sci(hSci, SCI_AUTOCCANCEL);
  HideCallTip;
  Switching := True;
  try
    SaveViewState;
    Cur := Idx;
    if Docs[Idx].Kind = 1 then
    begin
      ShowWindow(hSci, SW_HIDE);
      SetDesignModel(Docs[Idx].Form);
      ShowDesigner(True);
    end
    else
    begin
      ShowDesigner(False);
      ShowWindow(hSci, SW_SHOW);
      Sci(hSci, SCI_SETDOCPOINTER, 0, LPARAM(Docs[Idx].SciDoc));
      Sci(hSci, SCI_SETCODEPAGE, Docs[Idx].CodePage);
      ApplyStyles(Docs[Idx].Prof);
      { 선택 영역과 캐럿 방향까지 복원한다 (탭 전환 후 바꾸기가
        선택 일치를 잃지 않게) }
      if Docs[Idx].CaretPos <= Docs[Idx].SelStartPos then
        Sci(hSci, SCI_SETSEL, Docs[Idx].SelEndPos, Docs[Idx].CaretPos)
      else
        Sci(hSci, SCI_SETSEL, Docs[Idx].SelStartPos, Docs[Idx].CaretPos);
      Sci(hSci, SCI_SETFIRSTVISIBLELINE, Docs[Idx].TopLine);
    end;
    SendMessageW(hTab, TCM_SETCURSEL, Idx, 0);
    if Docs[Idx].Prof >= 0 then
      SendMessageW(hCombo, CB_SETCURSEL, Docs[Idx].Prof, 0);
  finally
    Switching := False;
  end;
  DoLayout;
  UpdateCaption;
  UpdateStatus;
  if Docs[Idx].Kind = 0 then
  begin
    RefreshDebugMarkers;
    RefreshBookmarkMarkers;
  end;
  if Docs[Idx].Kind = 1 then DesignerFocus else SetFocus(hSci);
end;

function AddDoc(const Path: UnicodeString; ProfIdx: Integer; AKind: Integer = 0): Integer;
var
  it: TTCITEMW;
  cap: UnicodeString;
begin
  SetLength(Docs, Length(Docs) + 1);
  Result := High(Docs);
  FillChar(Docs[Result], SizeOf(TDoc), 0);
  Docs[Result].Path := Path;
  if Path <> '' then
    Docs[Result].Title := NameOf(Path)
  else
  begin
    Inc(UntitledNo);
    Docs[Result].Title := '제목없음' + IntToStr(UntitledNo);
  end;
  Docs[Result].Prof := ProfIdx;
  Docs[Result].CodePage := SC_CP_UTF8;
  Docs[Result].Kind := AKind;
  if AKind = 0 then
    Docs[Result].SciDoc := Pointer(Sci(hSci, SCI_CREATEDOCUMENT, 0, 0));
  cap := Docs[Result].Title;
  FillChar(it, SizeOf(it), 0);
  it.mask := TCIF_TEXT;
  it.pszText := PWideChar(cap);
  SendMessageW(hTab, TCM_INSERTITEMW, Result, LPARAM(@it));
end;

procedure NewFile;
var
  idx: Integer;
begin
  idx := AddDoc('', ComboProfile);
  ActivateDoc(idx);
  Sci(hSci, SCI_SETEOLMODE, SC_EOL_CRLF);
  ApplyLexer(Docs[idx].Prof);
  Sci(hSci, SCI_SETSAVEPOINT);
end;

procedure DetectEol(const Raw: RawByteString);
var
  p: Integer;
begin
  p := Pos(#10, Raw);
  if p > 1 then
  begin
    if Raw[p - 1] = #13 then Sci(hSci, SCI_SETEOLMODE, SC_EOL_CRLF)
    else Sci(hSci, SCI_SETEOLMODE, SC_EOL_LF);
  end
  else if p = 1 then
    Sci(hSci, SCI_SETEOLMODE, SC_EOL_LF)
  else if Pos(#13, Raw) > 0 then
    Sci(hSci, SCI_SETEOLMODE, SC_EOL_CR)
  else
    Sci(hSci, SCI_SETEOLMODE, SC_EOL_CRLF);
end;

function OpenFile(const APath: UnicodeString): Integer;
var
  path: UnicodeString;
  raw: RawByteString;
  prof, idx: Integer;
  bom: Boolean;
begin
  path := FullPath(APath);
  if LowerCase(ExtOf(path)) = 'mproj' then
  begin
    if (ProjectMain(path) = '') or (LowerCase(ExtOf(ProjectMain(path))) = 'mproj') then
    begin
      Msg('프로젝트 파일에 Main 항목이 없습니다:' + #13#10 + path, MB_OK or MB_ICONWARNING);
      Exit(-1);
    end;
    Exit(OpenFile(ProjectMain(path)));
  end;
  idx := FindDoc(path);
  if idx >= 0 then
  begin
    ActivateDoc(idx);
    Exit(idx);
  end;
  if ExtOf(path) = 'mfm' then Exit(OpenForm(path));
  if not ReadFileBytes(path, raw) then
  begin
    Msg('파일을 열 수 없습니다:' + #13#10 + path, MB_OK or MB_ICONWARNING);
    Exit(-1);
  end;
  bom := (Length(raw) >= 3) and (raw[1] = #$EF) and (raw[2] = #$BB) and (raw[3] = #$BF);
  if bom then Delete(raw, 1, 3);
  prof := ProjectProfile(path);
  if prof < 0 then prof := ProfileForExt(ExtOf(path));
  { 프로젝트 밖의 파일은 확장자로 결정 }
  if prof < 0 then prof := ComboProfile;
  { 빈 "제목없음" 문서 하나만 있으면 재사용하지 않고 그냥 추가 }
  idx := AddDoc(path, prof);
  Docs[idx].Bom := bom;
  if IsValidUtf8(raw) then Docs[idx].CodePage := SC_CP_UTF8
  else Docs[idx].CodePage := Integer(GetACP);
  ActivateDoc(idx);
  Switching := True;
  try
    SendStr(hSci, SCI_SETTEXT, 0, raw);
    DetectEol(raw);
    Sci(hSci, SCI_EMPTYUNDOBUFFER);
    Sci(hSci, SCI_SETSAVEPOINT);
    ApplyLexer(prof);
    Sci(hSci, SCI_GOTOPOS, 0);
  finally
    Switching := False;
  end;
  Docs[idx].Modified := False;
  UpdateTab(idx);
  UpdateStatus;
  Result := idx;
end;

function PickFile(Save: Boolean; const Filter, DefExt, InitName: UnicodeString;
  out Path: UnicodeString; const InitDir: UnicodeString = ''; const Title: UnicodeString = ''): Boolean;
var
  ofn: OPENFILENAMEW;
  buf: array[0..1023] of WideChar;
  i: Integer;
begin
  FillChar(buf, SizeOf(buf), 0);
  for i := 1 to Length(InitName) do
    if i < High(buf) then buf[i - 1] := InitName[i];
  FillChar(ofn, SizeOf(ofn), 0);
  ofn.lStructSize := SizeOf(ofn);
  ofn.hwndOwner := hMain;
  ofn.lpstrFilter := PWideChar(Filter);
  ofn.nFilterIndex := 1;
  ofn.lpstrFile := @buf[0];
  ofn.nMaxFile := Length(buf);
  ofn.lpstrDefExt := PWideChar(DefExt);
  if InitDir <> '' then ofn.lpstrInitialDir := PWideChar(InitDir);
  if Title <> '' then ofn.lpstrTitle := PWideChar(Title);
  if Save then
    ofn.Flags := OFN_OVERWRITEPROMPT or OFN_PATHMUSTEXIST or OFN_HIDEREADONLY
  else
    ofn.Flags := OFN_FILEMUSTEXIST or OFN_PATHMUSTEXIST or OFN_HIDEREADONLY;
  if Save then Result := GetSaveFileNameW(@ofn)
  else Result := GetOpenFileNameW(@ofn);
  if Result then Path := UnicodeString(PWideChar(@buf[0]));
end;

function OpenFilter: UnicodeString;
begin
  Result := '지원하는 소스 파일' + #0 + AllExtsFilter + ';*.mfm' + #0 + '모든 파일 (*.*)' + #0 + '*.*' + #0 + #0;
end;

function ProjectFilter: UnicodeString;
begin
  Result := 'MultiIDE 프로젝트 (*.mproj)' + #0 + '*.mproj' + #0 + '모든 파일 (*.*)' + #0 + '*.*' + #0 + #0;
end;

{ 파일 > 파일 열기: 프로젝트와 무관하게 소스 파일 하나를 탭으로 연다 }
procedure DoOpenDialog;
var
  p: UnicodeString;
begin
  if PickFile(False, OpenFilter, '', '', p, '', '파일 열기') then
    OpenFile(p);
end;

{ 파일 > 프로젝트 열기: .mproj 를 골라 프로젝트의 Main 파일을 연다 }
procedure DoOpenProject;
var
  p: UnicodeString;
begin
  if PickFile(False, ProjectFilter, 'mproj', '', p,
    Settings.Get('Project', 'Root', 'C:\MultiIDE_Projects'), '프로젝트 열기') then
  begin
    if LowerCase(ExtOf(p)) <> 'mproj' then
    begin
      Msg('프로젝트 파일(.mproj)을 선택하세요:' + #13#10 + p, MB_OK or MB_ICONINFORMATION);
      Exit;
    end;
    OpenFile(p);
  end;
end;

{ ---------------------------------------------------------------- 폼 디자이너 문서 }

function BytesToWideCP(const B: RawByteString; CP: Integer): UnicodeString;
var
  n: Integer;
begin
  Result := '';
  if Length(B) = 0 then Exit;
  if CP = SC_CP_UTF8 then Exit(UTF8Decode(B));
  n := MultiByteToWideChar(CP, 0, PAnsiChar(B), Length(B), nil, 0);
  if n <= 0 then Exit;
  SetLength(Result, n);
  MultiByteToWideChar(CP, 0, PAnsiChar(B), Length(B), PWideChar(Result), n);
end;

function WideToBytesCP(const W: UnicodeString; CP: Integer): RawByteString;
var
  n: Integer;
begin
  Result := '';
  if Length(W) = 0 then Exit;
  if CP = SC_CP_UTF8 then Exit(UTF8Encode(W));
  n := WideCharToMultiByte(CP, 0, PWideChar(W), Length(W), nil, 0, nil, nil);
  if n <= 0 then Exit;
  SetLength(Result, n);
  WideCharToMultiByte(CP, 0, PWideChar(W), Length(W), PAnsiChar(Result), n, nil, nil);
end;

function CodePathFor(Idx: Integer): UnicodeString;
var
  prof: Integer;
  ext: UnicodeString;
begin
  Result := '';
  if Docs[Idx].Path = '' then Exit;
  prof := Docs[Idx].Prof;
  ext := 'txt';
  if (prof >= 0) and (prof <= High(Profiles)) then
  begin
    ext := Copy(Profiles[prof].Exts, 2, MaxInt);
    if Pos(';', ext) > 0 then ext := Copy(ext, 1, Pos(';', ext) - 1);
    if Profiles[prof].CodeExt <> '' then ext := Profiles[prof].CodeExt;
  end;
  Result := DirOf(Docs[Idx].Path) + '\' + BaseOf(Docs[Idx].Path) + '.' + ext;
end;

{ 폼 모델 -> 소스 파일 동기화 (열려 있으면 편집기 내용을, 아니면 디스크 파일을 갱신) }
function SyncCode(Idx: Integer): Boolean;
var
  f: TFormModel;
  cp, text, nt, err: UnicodeString;
  ci, prev, top0, cpg: Integer;
  pos0, len, got: LRESULT;
  raw, buf: RawByteString;
  bom: Boolean;
begin
  Result := False;
  f := Docs[Idx].Form;
  cp := CodePathFor(Idx);
  if cp = '' then Exit;
  Docs[Idx].CodePath := cp;
  { 컴파일러별 아이콘/리소스 파일을 소스 옆으로 복사한다 (templates\icons 가 원본).
    리소스 파일(.res/.rc)은 옛 파일이 남아 아이콘이 안 들어가는 일을 막기 위해
    항상 덮어쓰고, 아이콘 원본(.ico/.png)은 프로젝트별 아이콘을 지킬 수 있게
    이미 있으면 그대로 둔다 }
  if f.Backend = GEN_FPC then
    CopyFileW(PWideChar(AppDir + 'templates\icons\fpc-appstyles.res'), PWideChar(DirOf(cp) + '\appstyles.res'), False)
  else if f.Backend = GEN_FB then
  begin
    CopyFileW(PWideChar(AppDir + 'templates\icons\freebasic.rc'), PWideChar(DirOf(cp) + '\app.rc'), False);
    CopyFileW(PWideChar(AppDir + 'templates\icons\freebasic.ico'), PWideChar(DirOf(cp) + '\app.ico'), True);
  end
  else if f.Backend = GEN_C then
    CopyFileW(PWideChar(AppDir + 'templates\icons\bcc.res'), PWideChar(DirOf(cp) + '\app.res'), False)
  else if f.Backend = GEN_F90 then
    CopyFileW(PWideChar(AppDir + 'templates\icons\gfortran.res'), PWideChar(DirOf(cp) + '\app.res'), False)
  else if f.Backend = GEN_JAVA then
    CopyFileW(PWideChar(AppDir + 'templates\icons\java.png'), PWideChar(DirOf(cp) + '\app.png'), True)
  else if f.Backend = GEN_PY then
    CopyFileW(PWideChar(AppDir + 'templates\icons\python.ico'), PWideChar(DirOf(cp) + '\app.ico'), True);
  prev := Cur;
  ci := FindDoc(cp);
  if ci >= 0 then
  begin
    ActivateDoc(ci);
    len := Sci(hSci, SCI_GETLENGTH);
    SetLength(buf, len + 1);
    got := Sci(hSci, SCI_GETTEXT, len + 1, LPARAM(PAnsiChar(buf)));
    SetLength(buf, got);
    text := BytesToWideCP(buf, Docs[ci].CodePage);
    if not MergeSource(text, f, nt, err) then
    begin
      Msg(err + #13#10 + cp, MB_OK or MB_ICONWARNING);
      ActivateDoc(prev);
      Exit;
    end;
    if nt <> text then
    begin
      pos0 := Sci(hSci, SCI_GETCURRENTPOS);
      top0 := Sci(hSci, SCI_GETFIRSTVISIBLELINE);
      SendStr(hSci, SCI_SETTEXT, 0, WideToBytesCP(nt, Docs[ci].CodePage));
      len := Sci(hSci, SCI_GETLENGTH);
      if pos0 > len then pos0 := len;
      Sci(hSci, SCI_GOTOPOS, pos0);
      Sci(hSci, SCI_SETFIRSTVISIBLELINE, top0);
      { 전체 텍스트 교체로 지워진 북마크 마커를 문서 목록에서 되살린다.
        안 그러면 탭을 떠날 때 빈 마커를 되읽어 북마크가 사라진다 }
      RefreshBookmarkMarkers;
    end;
    ActivateDoc(prev);
    Exit(True);
  end;
  if FileExists(cp) then
  begin
    if not ReadFileBytes(cp, raw) then
    begin
      Msg('소스 파일을 읽을 수 없습니다:' + #13#10 + cp, MB_OK or MB_ICONWARNING);
      Exit;
    end;
    bom := (Length(raw) >= 3) and (raw[1] = #$EF) and (raw[2] = #$BB) and (raw[3] = #$BF);
    if bom then Delete(raw, 1, 3);
    if IsValidUtf8(raw) then cpg := SC_CP_UTF8 else cpg := Integer(GetACP);
    text := BytesToWideCP(raw, cpg);
    if not MergeSource(text, f, nt, err) then
    begin
      Msg(err + #13#10 + cp, MB_OK or MB_ICONWARNING);
      Exit;
    end;
    if nt <> text then
    begin
      raw := WideToBytesCP(nt, cpg);
      if bom and (cpg = SC_CP_UTF8) then raw := #$EF#$BB#$BF + raw;
      if not WriteFileBytes(cp, raw) then
      begin
        Msg('소스 파일을 저장할 수 없습니다:' + #13#10 + cp, MB_OK or MB_ICONWARNING);
        Exit;
      end;
    end;
    Exit(True);
  end;
  { 새 소스 파일 생성 후 편집기 탭으로 열어 둔다 }
  if not WriteFileBytes(cp, UTF8Encode(NewSourceText(f))) then
  begin
    Msg('소스 파일을 만들 수 없습니다:' + #13#10 + cp, MB_OK or MB_ICONWARNING);
    Exit;
  end;
  OpenFile(cp);
  ActivateDoc(Idx);
  Result := True;
end;

function SaveFormDoc(Idx: Integer; AsNew: Boolean): Boolean;
var
  f: TFormModel;
  p, base: UnicodeString;
begin
  Result := False;
  f := Docs[Idx].Form;
  if (Docs[Idx].Prof >= 0) and (Docs[Idx].Prof <= High(Profiles)) then
    f.Backend := Profiles[Docs[Idx].Prof].CodeGen;
  if (Docs[Idx].Path = '') or AsNew then
  begin
    if not PickFile(True, 'MultiIDE 폼 (*.mfm)' + #0 + '*.mfm' + #0 + #0, 'mfm', f.Name + '.mfm', p) then Exit;
    base := BaseOf(p);
    if IsValidIdent(base) and (f.IndexOfName(base) < 0) then f.Name := base;
    Docs[Idx].Path := p;
    Docs[Idx].Title := NameOf(p);
  end;
  if not WriteFileBytes(Docs[Idx].Path, f.SaveToBytes) then
  begin
    Msg('저장할 수 없습니다:' + #13#10 + Docs[Idx].Path, MB_OK or MB_ICONWARNING);
    Exit;
  end;
  Docs[Idx].Modified := False;
  UpdateTab(Idx);
  UpdateCaption;
  Result := SyncCode(Idx);
end;

function OpenForm(const Path: UnicodeString): Integer;
var
  raw: RawByteString;
  f: TFormModel;
  i, prof, idx: Integer;
begin
  Result := -1;
  if not ReadFileBytes(Path, raw) then
  begin
    Msg('파일을 열 수 없습니다:' + #13#10 + Path, MB_OK or MB_ICONWARNING);
    Exit;
  end;
  f := TFormModel.Create;
  f.LoadFromBytes(raw);
  prof := -1;
  for i := 0 to High(Profiles) do
    if (Profiles[i].CodeGen <> '') and (Profiles[i].CodeGen = f.Backend) then
    begin
      prof := i;
      Break;
    end;
  if prof < 0 then
  begin
    Msg('이 폼의 코드 생성기(' + f.Backend + ')를 쓰는 컴파일러 프로필이 없습니다.', MB_OK or MB_ICONWARNING);
    f.Free;
    Exit;
  end;
  idx := AddDoc(Path, prof, 1);
  Docs[idx].Form := f;
  Docs[idx].CodePath := CodePathFor(idx);
  ActivateDoc(idx);
  Result := idx;
end;

function SaveDoc(Idx: Integer; AsNew: Boolean): Boolean;
var
  p, ext, flt: UnicodeString;
  n, got: LRESULT;
  buf: RawByteString;
  prof: Integer;
begin
  Result := False;
  if (Idx < 0) or (Idx > High(Docs)) then Exit;
  if Docs[Idx].Kind = 1 then Exit(SaveFormDoc(Idx, AsNew));
  if (Docs[Idx].Path = '') or AsNew then
  begin
    prof := Docs[Idx].Prof;
    ext := '';
    flt := '';
    if (prof >= 0) and (prof <= High(Profiles)) then
    begin
      ext := Copy(Profiles[prof].Exts, 2, MaxInt);
      if Pos(';', ext) > 0 then ext := Copy(ext, 1, Pos(';', ext) - 1);
      flt := Profiles[prof].Name + ' (*.' + ext + ')' + #0 + '*.' + ext + #0;
    end;
    flt := flt + '모든 파일 (*.*)' + #0 + '*.*' + #0 + #0;
    if not PickFile(True, flt, ext, Docs[Idx].Path, p) then Exit;
    if Idx <> Cur then ActivateDoc(Idx);
    Docs[Idx].Path := p;
    Docs[Idx].Title := NameOf(p);
  end;
  if Idx <> Cur then ActivateDoc(Idx);
  n := Sci(hSci, SCI_GETLENGTH);
  SetLength(buf, n + 1);
  got := Sci(hSci, SCI_GETTEXT, n + 1, LPARAM(PAnsiChar(buf)));
  SetLength(buf, got);
  if (Docs[Idx].CodePage = SC_CP_UTF8) and Docs[Idx].Bom then
    buf := #$EF#$BB#$BF + buf;
  if not WriteFileBytes(Docs[Idx].Path, buf) then
  begin
    Msg('저장할 수 없습니다:' + #13#10 + Docs[Idx].Path, MB_OK or MB_ICONWARNING);
    Exit;
  end;
  Sci(hSci, SCI_SETSAVEPOINT);
  Docs[Idx].Modified := False;
  UpdateTab(Idx);
  UpdateCaption;
  Result := True;
end;

function ConfirmClose(Idx: Integer): Boolean;
var
  r: Integer;
begin
  Result := True;
  if not Docs[Idx].Modified then Exit;
  ActivateDoc(Idx);
  r := MessageBoxW(hMain, PWideChar('"' + Docs[Idx].Title + '" 파일이 변경되었습니다. 저장할까요?'),
    'MultiIDE', MB_YESNOCANCEL or MB_ICONQUESTION);
  case r of
    IDYES: Result := SaveDoc(Idx, False);
    IDNO: Result := True;
  else
    Result := False;
  end;
end;

procedure CloseDoc(Idx: Integer);
var
  i, nxt: Integer;
  d: Pointer;
begin
  if (Idx < 0) or (Idx > High(Docs)) then Exit;
  if not ConfirmClose(Idx) then Exit;
  InvalidateCompCache;
  d := Docs[Idx].SciDoc;
  if Docs[Idx].Kind = 1 then
  begin
    SetDesignModel(nil);
    Docs[Idx].Form.Free;
    Docs[Idx].Form := nil;
  end;
  SendMessageW(hTab, TCM_DELETEITEM, Idx, 0);
  for i := Idx to High(Docs) - 1 do
    Docs[i] := Docs[i + 1];
  SetLength(Docs, Length(Docs) - 1);
  if Length(Docs) = 0 then
  begin
    Cur := -1;
    NewFile;
  end
  else
  begin
    nxt := Idx;
    if nxt > High(Docs) then nxt := High(Docs);
    Cur := -1;                         { 이전 문서 상태를 저장하지 않도록 }
    ActivateDoc(nxt);
  end;
  if d <> nil then Sci(hSci, SCI_RELEASEDOCUMENT, 0, LPARAM(d));
end;

function SaveAllModified: Boolean;
var
  i: Integer;
begin
  Result := True;
  for i := 0 to High(Docs) do
    if Docs[i].Modified then
      if not SaveDoc(i, False) then Exit(False);
end;


procedure NewForm;
var
  prof, idx: Integer;
  f: TFormModel;
begin
  prof := ComboProfile;
  if (prof < 0) or (prof > High(Profiles)) or not CodeGenKnown(Profiles[prof].CodeGen) then
  begin
    Msg('현재 선택한 컴파일러는 아직 폼 디자이너를 지원하지 않습니다.' + #13#10 +
      '폼 디자이너 지원: FPC, Python, FreeBASIC, BCC(C), gfortran, Java, C#, VB.NET  (프로필의 CodeGen 항목)', MB_OK or MB_ICONINFORMATION);
    Exit;
  end;
  idx := AddDoc('', prof, 1);
  f := TFormModel.Create;
  f.Backend := Profiles[prof].CodeGen;
  f.Name := 'Form' + IntToStr(UntitledNo);
  f.Caption := f.Name;
  f.ResetUndo;
  Docs[idx].Form := f;
  Docs[idx].Title := f.Name + '.mfm';
  UpdateTab(idx);
  ActivateDoc(idx);
end;

function SavedExe(const P: TProfile): UnicodeString; forward;

procedure DoAddFile;
var
  prof: Integer;
  dir, ext, flt, p: UnicodeString;
begin
  prof := -1;
  if (Cur >= 0) and (Docs[Cur].Path <> '') then prof := ProjectProfile(Docs[Cur].Path);
  if prof < 0 then
  begin
    Msg('먼저 프로젝트의 파일을 여세요.', MB_OK or MB_ICONINFORMATION);
    Exit;
  end;
  dir := ExtractFilePath(Docs[Cur].Path);
  flt := AddFileFilter(prof, ext);
  if not PickFile(True, flt, ext, dir + 'NewFile1.' + ext, p) then Exit;
  if not FileExists(p) then
    if not WriteFileBytes(p, NewFileText(p)) then
    begin
      Msg('파일을 만들 수 없습니다:' + #13#10 + p, MB_OK or MB_ICONWARNING);
      Exit;
    end;
  OpenFile(p);
end;

procedure DoNewProject;
var
  i, prof: Integer;
  gui: Boolean;
  name, root, main, err: UnicodeString;
begin
  if Length(Profiles) = 0 then Exit;
  for i := 0 to High(Profiles) do
    ResolveExe(Profiles[i], SavedExe(Profiles[i]));   { 방금 설치한 것도 반영 }
  prof := ComboProfile;
  name := 'Project1';
  root := Settings.Get('Project', 'Root', 'C:\MultiIDE_Projects');
  if not ShowNewProject(hMain, HFONT(SendMessageW(hCombo, WM_GETFONT, 0, 0)),
    prof, gui, name, root) then Exit;
  if not CreateProject(root, name, prof, gui, main, err) then
  begin
    Msg(err, MB_OK or MB_ICONWARNING);
    Exit;
  end;
  Settings.SetValue('Project', 'Root', root);
  SendMessageW(hCombo, CB_SETCURSEL, prof, 0);
  if gui then
  begin
    NewForm;
    Docs[Cur].Form.Name := name;
    Docs[Cur].Form.Caption := name;
    Docs[Cur].Form.ResetUndo;
    Docs[Cur].Path := main;
    Docs[Cur].Title := name + '.mfm';
    SaveDoc(Cur, False);   { .mfm 저장 + 소스 생성 }
  end
  else
    OpenFile(main);
end;

{ 현재 열린 소스에서 핸들러 정의를 찾아 본문으로 이동 }
procedure GotoHandler(const Backend, Handler: UnicodeString);
var
  tok, key: RawByteString;
  len, p, startPos, ln, lines: LRESULT;
begin
  len := Sci(hSci, SCI_GETLENGTH);
  startPos := 0;
  tok := 'MIDE:HEAD:END';
  Sci(hSci, SCI_SETSEARCHFLAGS, 0);
  Sci(hSci, SCI_SETTARGETSTART, 0);
  Sci(hSci, SCI_SETTARGETEND, len);
  p := SendStr(hSci, SCI_SEARCHINTARGET, Length(tok), tok);
  if p >= 0 then startPos := p;
  key := UTF8Encode(HandlerDefKey(Backend, Handler));
  Sci(hSci, SCI_SETTARGETSTART, startPos);
  Sci(hSci, SCI_SETTARGETEND, len);
  p := SendStr(hSci, SCI_SEARCHINTARGET, Length(key), key);
  if p < 0 then Exit;
  ln := Sci(hSci, SCI_LINEFROMPOSITION, p);
  lines := Sci(hSci, SCI_GETLINECOUNT);
  ln := ln + HandlerBodyOffset(Backend);
  if ln >= lines then ln := lines - 1;
  Sci(hSci, SCI_GOTOLINE, ln);
  if ln > 8 then Sci(hSci, SCI_SETFIRSTVISIBLELINE, ln - 8)
  else Sci(hSci, SCI_SETFIRSTVISIBLELINE, 0);
  SetFocus(hSci);
end;

procedure DesignChangedImpl;
begin
  if IsForm(Cur) then
  begin
    SetModified(Cur, True);
    UpdateStatus;
  end;
end;

procedure DesignDblClickImpl(Idx: Integer);
var
  f: TFormModel;
  h, be: UnicodeString;
  ci: Integer;
begin
  if not IsForm(Cur) then Exit;
  f := Docs[Cur].Form;
  if (Idx < 0) or (Idx > f.Count - 1) then Exit;
  if f.Comps[Idx].Handler = '' then
  begin
    f.Comps[Idx].Handler := f.Comps[Idx].Name + KindEventSuffix(f.Comps[Idx].Kind);
    f.Commit;
    SetModified(Cur, True);
    DesignerRefresh;
  end;
  h := f.Comps[Idx].Handler;
  be := f.Backend;
  if not SaveDoc(Cur, False) then Exit;
  ci := FindDoc(Docs[Cur].CodePath);
  if ci < 0 then ci := OpenFile(Docs[Cur].CodePath);
  if ci < 0 then Exit;
  ActivateDoc(ci);
  GotoHandler(be, h);
end;

{ 이벤트 행 더블클릭: 해당 이벤트 핸들러 생성/이동 (Idx=-1 이면 폼 이벤트) }
procedure DesignEventDblClickImpl(Idx: Integer; const Ev: UnicodeString);
var
  f: TFormModel;
  h, be: UnicodeString;
  ci: Integer;
begin
  if not IsForm(Cur) then Exit;
  f := Docs[Cur].Form;
  if Idx < 0 then
  begin
    h := EventHandlerOf(f.FormEvents, Ev);
    if h = '' then
    begin
      h := f.Name + '_' + Ev;
      SetEventHandler(f.FormEvents, Ev, h);
      f.Commit;
      SetModified(Cur, True);
      DesignerRefresh;
    end;
  end
  else
  begin
    if Idx > f.Count - 1 then Exit;
    h := CompEventHandler(f.Comps[Idx], Ev);
    if h = '' then
    begin
      if Ev = KindPrimaryEvent(f.Comps[Idx].Kind) then
        h := f.Comps[Idx].Name + KindEventSuffix(f.Comps[Idx].Kind)
      else
        h := f.Comps[Idx].Name + '_' + Ev;
      SetCompEventHandler(f.Comps[Idx], Ev, h);
      f.Commit;
      SetModified(Cur, True);
      DesignerRefresh;
    end;
  end;
  be := f.Backend;
  if not SaveDoc(Cur, False) then Exit;
  ci := FindDoc(Docs[Cur].CodePath);
  if ci < 0 then ci := OpenFile(Docs[Cur].CodePath);
  if ci < 0 then Exit;
  ActivateDoc(ci);
  GotoHandler(be, h);
end;

{ F12: 폼 <-> 소스 전환 }
procedure ToggleFormCode;
var
  i, ci: Integer;
  mfm: UnicodeString;
begin
  if Cur < 0 then Exit;
  if Docs[Cur].Kind = 1 then
  begin
    if (Docs[Cur].CodePath = '') or
      ((FindDoc(Docs[Cur].CodePath) < 0) and not FileExists(Docs[Cur].CodePath)) then
      if not SaveDoc(Cur, False) then Exit;          { 소스가 아직 없으면 저장하면서 생성 }
    ci := FindDoc(Docs[Cur].CodePath);
    if ci < 0 then ci := OpenFile(Docs[Cur].CodePath);
    if ci >= 0 then ActivateDoc(ci);
  end
  else
  begin
    for i := 0 to High(Docs) do
      if (Docs[i].Kind = 1) and (UnicodeCompareText(Docs[i].CodePath, Docs[Cur].Path) = 0) then
      begin
        ActivateDoc(i);
        Exit;
      end;
    mfm := DirOf(Docs[Cur].Path) + '\' + BaseOf(Docs[Cur].Path) + '.mfm';
    if (Docs[Cur].Path <> '') and FileExists(mfm) then OpenFile(mfm);
  end;
end;

{ ---------------------------------------------------------------- 출력창 }

function LineSeverity(const T: UnicodeString): Integer;
var
  l: UnicodeString;
begin
  Result := 0;
  if T = '' then Exit;
  if (T[1] >= '0') and (T[1] <= '9') then Exit;   { 요약 줄은 색 없이 }
  l := LowerCase(T);
  if (Pos('error', l) > 0) or (Pos('fatal', l) > 0) then Result := 3
  else if Pos('warning', l) > 0 then Result := 2
  else if (Pos('note', l) > 0) or (Pos('hint', l) > 0) then Result := 1;
end;

procedure ScrollOutToEnd;
var
  cnt, vis: Integer;
  rc: TRect;
begin
  cnt := Integer(SendMessageW(hOut, LB_GETCOUNT, 0, 0));
  GetClientRect(hOut, rc);
  vis := (rc.Bottom - rc.Top) div S(18);
  if cnt > vis then SendMessageW(hOut, LB_SETTOPINDEX, cnt - vis, 0);
end;

procedure AddOut(const T: UnicodeString; Sev: Integer; const Path: UnicodeString = '';
  Line: Integer = 0; Col: Integer = 0);
var
  n: Integer;
begin
  n := Length(OutLines);
  SetLength(OutLines, n + 1);
  OutLines[n].Text := T;
  OutLines[n].Sev := Sev;
  OutLines[n].Path := Path;
  OutLines[n].Line := Line;
  OutLines[n].Col := Col;
  SendMessageW(hOut, LB_ADDSTRING, 0, LPARAM(n));
end;

{ 출력창을 즉시 다시 그린다. 뒤이어 UI가 오래 걸리는 일을 해도
  방금 찍은 안내 줄이 화면에 보이게 하기 위함이다. }
procedure FlushOut;
begin
  ScrollOutToEnd;
  UpdateWindow(hOut);
end;

procedure ClearOut;
begin
  SetLength(OutLines, 0);
  SendMessageW(hOut, LB_RESETCONTENT, 0, 0);
end;

function ReMatch(Group: Integer): UnicodeString;
begin
  if Group <= 0 then Exit('');
  Result := UnicodeString(ReErr.Match[Group]);
end;

procedure AddBuildLine(const T: UnicodeString);
var
  sev, ln, col: Integer;
  f: UnicodeString;
begin
  sev := LineSeverity(T);
  f := '';
  ln := 0;
  col := 0;
  if (ReErr <> nil) and (BuildProf >= 0) then
  try
    if ReErr.Exec(RegExprString(T)) then
    begin
      f := ReMatch(Profiles[BuildProf].GFile);
      ln := StrToIntDef(ReMatch(Profiles[BuildProf].GLine), 0);
      col := StrToIntDef(ReMatch(Profiles[BuildProf].GCol), 0);
      if f <> '' then
      begin
        if not ((Length(f) > 1) and (f[2] = ':')) and not ((Length(f) > 1) and (f[1] = '\')) then
          f := BuildDir + '\' + f;
        f := FullPath(f);
      end;
      if sev = 0 then sev := 1;
    end;
  except
    ln := 0;
  end;
  if (ln > 0) then
  begin
    if sev = 3 then Inc(BuildErrs)
    else if sev = 2 then Inc(BuildWarns);
  end
  else if sev = 3 then
    Inc(BuildErrs)
  else if sev = 2 then
    Inc(BuildWarns);
  AddOut(T, sev, f, ln, col);
end;

procedure DrainBuildLines;
var
  t: UnicodeString;
begin
  while PopLine(t) do
    AddBuildLine(t);
  ScrollOutToEnd;
end;

procedure JumpTo(const O: TOutLine);
var
  idx, l0, ps, pe, vis: Integer;
begin
  if (O.Path = '') or (O.Line <= 0) then Exit;
  idx := FindDoc(O.Path);
  if idx < 0 then idx := OpenFile(O.Path);
  if idx < 0 then Exit;
  if idx <> Cur then ActivateDoc(idx);
  l0 := O.Line - 1;
  Sci(hSci, SCI_GOTOLINE, l0);
  ps := Sci(hSci, SCI_POSITIONFROMLINE, l0);
  pe := Sci(hSci, SCI_GETLINEENDPOSITION, l0);
  Sci(hSci, SCI_SETSEL, ps, pe);
  vis := 20;
  if l0 > vis div 2 then Sci(hSci, SCI_SETFIRSTVISIBLELINE, l0 - vis div 2)
  else Sci(hSci, SCI_SETFIRSTVISIBLELINE, 0);
  SetFocus(hSci);
end;

procedure NextError;
var
  cur_, i: Integer;
begin
  cur_ := Integer(SendMessageW(hOut, LB_GETCURSEL, 0, 0));
  for i := cur_ + 1 to High(OutLines) do
    if (OutLines[i].Line > 0) and (OutLines[i].Sev >= 2) then
    begin
      SendMessageW(hOut, LB_SETCURSEL, i, 0);
      JumpTo(OutLines[i]);
      Exit;
    end;
  Msg('더 이상 오류/경고 위치가 없습니다.');
end;

procedure DrawOutItem(dis: PDrawItemStruct);
var
  idx: Integer;
  br: HBRUSH;
  sel: Boolean;
  clr: COLORREF;
  rc: TRect;
  oldF: HGDIOBJ;
  t: UnicodeString;
begin
  if dis^.itemID = UINT(-1) then Exit;
  idx := Integer(dis^.itemData);
  if (idx < 0) or (idx > High(OutLines)) then Exit;
  sel := (dis^.itemState and ODS_SELECTED) <> 0;
  if sel then br := CreateSolidBrush(GetSysColor(COLOR_HIGHLIGHT))
  else br := CreateSolidBrush(RGBc(255, 255, 255));
  FillRect(dis^.hDC, dis^.rcItem, br);
  DeleteObject(br);
  if sel then clr := GetSysColor(COLOR_HIGHLIGHTTEXT)
  else
    case OutLines[idx].Sev of
      3: clr := RGBc(200, 0, 0);
      2: clr := RGBc(190, 110, 0);
      1: clr := RGBc(110, 110, 110);
    else
      clr := RGBc(0, 0, 0);
    end;
  SetTextColor(dis^.hDC, clr);
  SetBkMode(dis^.hDC, TRANSPARENT);
  oldF := SelectObject(dis^.hDC, CodeFont);
  rc := dis^.rcItem;
  rc.Left := rc.Left + S(4);
  t := OutLines[idx].Text;
  DrawTextW(dis^.hDC, PWideChar(t), Length(t), rc,
    DT_SINGLELINE or DT_NOPREFIX or DT_VCENTER or DT_EXPANDTABS or DT_NOCLIP);
  SelectObject(dis^.hDC, oldF);
end;

{ ---------------------------------------------------------------- 빌드 / 실행 }

function SavedExe(const P: TProfile): UnicodeString;
begin
  Result := Settings.Get('Paths', P.Id, '');
end;

procedure SetPathFor(const P: TProfile);
begin
  if P.ExePath <> '' then
    SetEnvironmentVariableW('PATH', PWideChar(DirOf(P.ExePath) + ';' + OrigPath));
end;

function BrowseExe(ProfIdx: Integer): Boolean;
var
  p: UnicodeString;
  flt: UnicodeString;
begin
  Result := False;
  flt := '실행 파일 (*.exe)' + #0 + '*.exe' + #0 + '모든 파일 (*.*)' + #0 + '*.*' + #0 + #0;
  if not PickFile(False, flt, 'exe', Profiles[ProfIdx].ExeName, p) then Exit;
  Settings.SetValue('Paths', Profiles[ProfIdx].Id, p);
  SaveSettings;
  Result := ResolveExe(Profiles[ProfIdx], p);
end;

function EnsureExe(ProfIdx: Integer): Boolean;
begin
  if ResolveExe(Profiles[ProfIdx], SavedExe(Profiles[ProfIdx])) then Exit(True);
  if MessageBoxW(hMain, PWideChar(Profiles[ProfIdx].Name + ' 컴파일러를 찾지 못했습니다.' + #13#10 +
    '실행 파일(' + Profiles[ProfIdx].ExeName + ') 위치를 지정할까요?'), 'MultiIDE',
    MB_YESNO or MB_ICONQUESTION) <> IDYES then Exit(False);
  Result := BrowseExe(ProfIdx);
end;

function ResolveTarget(out Path: UnicodeString; out Prof: Integer): Boolean;
var
  i: Integer;
  main: UnicodeString;
begin
  Result := False;
  Path := '';
  Prof := -1;
  if Cur < 0 then Exit;
  if Docs[Cur].Kind = 1 then
  begin
    if not SaveDoc(Cur, False) then Exit;
    Path := Docs[Cur].CodePath;
  end
  else
  begin
    if Docs[Cur].Path = '' then
      if not SaveDoc(Cur, False) then Exit;
    Path := Docs[Cur].Path;
  end;
  Prof := Docs[Cur].Prof;
  main := ProjectBuildFile(Path);
  if main <> '' then
  begin
    { 프로젝트: 수정한 파일을 모두 저장하고 메인 소스를 빌드 }
    for i := 0 to High(Docs) do
      if Docs[i].Modified then
        if not SaveDoc(i, False) then Exit;
    Prof := ProjectProfile(Path);
    Path := main;
  end;
  Result := Path <> '';
end;

procedure DoRun(const Path: UnicodeString; p: Integer);
var
  cmd, cl, outp, tpl, fl: UnicodeString;
  pause, hasFl, gui, guiRun: Boolean;
  autoFl: UnicodeString;
begin
  if (p < 0) or (p > High(Profiles)) or (Path = '') then Exit;
  ReadDirectives(Path, hasFl, fl, gui, autoFl);
  guiRun := gui and (Profiles[p].RunGui <> '');
  if guiRun then tpl := Profiles[p].RunGui else tpl := Profiles[p].RunCmd;
  if tpl = '' then
  begin
    Msg('이 프로필에는 실행 명령이 없습니다.');
    Exit;
  end;
  if Pos('{exe', LowerCase(tpl)) > 0 then
    if not EnsureExe(p) then Exit;                // 실행 명령이 컴파일러 경로를 쓰는 경우만
  SetPathFor(Profiles[p]);
  cmd := ExpandCmd(tpl, Profiles[p], Path);
  outp := OutExePath(Path);
  if (Pos('{out}', LowerCase(tpl)) > 0) and not FileExists(outp) then
  begin
    AddOut('실행 파일이 없습니다: ' + outp + '  (먼저 빌드하세요)', 3);
    Exit;
  end;
  if guiRun then
    pause := False
  else
    case Profiles[p].Pause of
      0: pause := False;
      1: pause := True;
    else
      pause := (Pos('{out}', LowerCase(tpl)) = 0) or IsConsoleExe(outp);
    end;
  if pause then cl := 'cmd.exe /c "' + cmd + ' & pause"'
  else cl := cmd;
  AddOut('> ' + cmd, 0);
  if not LaunchProgram(cl, DirOf(Path), True) then
    AddOut('실행하지 못했습니다 (오류 ' + IntToStr(GetLastError) + ')', 3);
end;

procedure RunCurrent;
var
  path: UnicodeString;
  p: Integer;
begin
  if ResolveTarget(path, p) then DoRun(path, p);
end;

procedure DoBuild(RunAfter: Boolean; DebugMode: Boolean = False);
var
  p: Integer;
  cmd, path, fl, autoFl, tpl: UnicodeString;
  hasFl, gui: Boolean;
begin
  if BuildBusy then
  begin
    Msg('이미 빌드가 진행 중입니다.');
    Exit;
  end;
  if not ResolveTarget(path, p) then Exit;
  if DebugMode then BuildConfig := 'Debug' else BuildConfig := 'Release';
  if (p < 0) or (p > High(Profiles)) then
  begin
    Msg('컴파일러 프로필이 없습니다. profiles 폴더를 확인하세요.');
    Exit;
  end;
  if not SaveAllModified then Exit;
  tpl := Profiles[p].BuildCmd;
  if DebugMode and (Profiles[p].DebugBuildCmd <> '') then
    tpl := Profiles[p].DebugBuildCmd;
  if tpl = '' then
  begin
    if RunAfter then DoRun(path, p);
    Exit;
  end;
  if not EnsureExe(p) then Exit;
  SetPathFor(Profiles[p]);
  BuildProf := p;
  BuildTarget := path;
  BuildDir := DirOf(path);
  BuildErrs := 0;
  BuildWarns := 0;
  PendingRun := RunAfter and not DebugMode;
  PendingDebug := DebugMode;
  ReadDirectives(path, hasFl, fl, gui, autoFl);
  if not hasFl then fl := Profiles[p].Flags;
  if autoFl <> '' then fl := Trim(fl + ' ' + autoFl);
  cmd := StripMissingIconArgs(AddSources(ExpandCmd(tpl, Profiles[p], path, fl), path, p));
  ClearOut;
  AddOut('> ' + cmd, 0);
  if ReErr = nil then ReErr := TRegExpr.Create;
  try
    ReErr.Expression := RegExprString(Profiles[p].ErrRe);
    if Profiles[p].ErrRe <> '' then ReErr.Compile;
  except
    AddOut('(오류 정규식이 잘못되었습니다: ' + Profiles[p].Id + '.ini)', 1);
    FreeAndNil(ReErr);
  end;
  if Profiles[p].ErrRe = '' then FreeAndNil(ReErr);
  BuildStartTick := GetTickCount64;
  StartCapture(hMain, cmd, BuildDir);
end;

procedure DoPack;
var
  p: Integer;
  path, cmd, tpl, fl, note, autoFl: UnicodeString;
  hasFl, gui: Boolean;
begin
  if BuildBusy then
  begin
    Msg('이미 빌드가 진행 중입니다.');
    Exit;
  end;
  if not ResolveTarget(path, p) then Exit;
  if (p < 0) or (p > High(Profiles)) then Exit;
  if Profiles[p].Pack = '' then
  begin
    Msg(Profiles[p].Name + ' 는(은) 빌드(F7) 결과가 이미 실행 파일(exe)이라 따로 만들 필요가 없습니다.');
    Exit;
  end;
  if not SaveAllModified then Exit;
  if (Profiles[p].PackNote <> '') and (Settings.Get('Pack', Profiles[p].Id, '') <> '1') then
  begin
    note := StringReplace(Profiles[p].PackNote, '\n', #13#10, [rfReplaceAll]);
    if MessageBoxW(hMain, PWideChar(note), 'MultiIDE', MB_OKCANCEL or MB_ICONINFORMATION) <> IDOK then Exit;
    Settings.SetValue('Pack', Profiles[p].Id, '1');
    SaveSettings;
  end;
  if not EnsureExe(p) then Exit;
  SetPathFor(Profiles[p]);
  ReadDirectives(path, hasFl, fl, gui, autoFl);
  tpl := Profiles[p].Pack;
  if gui then tpl := StringReplace(tpl, '{guiflag}', Profiles[p].PackGui, [rfReplaceAll, rfIgnoreCase])
  else tpl := StringReplace(tpl, '{guiflag}', Profiles[p].PackConsole, [rfReplaceAll, rfIgnoreCase]);
  BuildProf := p;
  BuildTarget := path;
  BuildDir := DirOf(path);
  BuildErrs := 0;
  BuildWarns := 0;
  PendingRun := False;
  PackMode := True;
  PackOutPath := ExpandCmd(Profiles[p].PackOut, Profiles[p], path);
  cmd := StripMissingIconArgs(ExpandCmd(tpl, Profiles[p], path, fl));
  ClearOut;
  AddOut('> ' + cmd, 0);
  if ReErr = nil then ReErr := TRegExpr.Create;
  try
    ReErr.Expression := RegExprString(Profiles[p].ErrRe);
    if Profiles[p].ErrRe <> '' then ReErr.Compile;
  except
    FreeAndNil(ReErr);
  end;
  if Profiles[p].ErrRe = '' then FreeAndNil(ReErr);
  BuildStartTick := GetTickCount64;
  StartCapture(hMain, cmd, BuildDir);
end;

procedure BuildDone(ExitCode: DWORD);
var
  secs: UnicodeString;
  sz: Int64;
  wasPack: Boolean;
begin
  DrainBuildLines;
  if UtilMode then
  begin
    UtilMode := False;
    ScrollOutToEnd;
    Exit;
  end;
  wasPack := PackMode;
  PackMode := False;
  secs := FormatFloat('0.0', (GetTickCount64 - BuildStartTick) / 1000);
  if (ExitCode = 0) and wasPack then
  begin
    sz := FileSizeOf(PackOutPath);
    if sz >= 0 then
    begin
      AddOut('exe 생성됨 (' + secs + '초): ' + PackOutPath + '  (' + FormatFloat('0.0', sz / 1048576) + ' MB)', 0);
      if (BuildProf >= 0) and (Profiles[BuildProf].PackDone <> '') then
        AddOut(StringReplace(Profiles[BuildProf].PackDone, '\n', ' ', [rfReplaceAll]), 1);
    end
    else
      AddOut('경고: 예상한 위치에 exe 가 없습니다: ' + PackOutPath, 2);
    ScrollOutToEnd;
  end
  else if ExitCode = 0 then
  begin
    AddOut('빌드 성공 (' + secs + '초, 경고 ' + IntToStr(BuildWarns) + ')', 0);
    ScrollOutToEnd;
    if PendingDebug then
    begin
      PendingDebug := False;
      LaunchDebugger(BuildTarget, BuildProf);
    end
    else if PendingRun then DoRun(BuildTarget, BuildProf);
  end
  else
  begin
    if wasPack then
      AddOut('exe 만들기 실패 (종료 코드 ' + IntToStr(Integer(ExitCode)) + ', ' + secs + '초)', 3)
    else
      AddOut('빌드 실패 (종료 코드 ' + IntToStr(Integer(ExitCode)) + ', 오류 ' + IntToStr(BuildErrs) +
        ', ' + secs + '초)', 3);
    ScrollOutToEnd;
  end;
  PendingRun := False;
  PendingDebug := False;
end;


{ ---------------------------------------------------------------- 디버거 (gdb MI / pdb / jdb) }

function NormPath(const Path: UnicodeString): UnicodeString;
begin
  Result := FullPath(StringReplace(Path, '/', '\', [rfReplaceAll]));
end;

function FindBreakpoint(const Path: UnicodeString; Line: Integer): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to High(Breakpoints) do
    if (Breakpoints[i].Line = Line) and
      (UnicodeCompareText(NormPath(Breakpoints[i].Path), NormPath(Path)) = 0) then
      Exit(i);
end;

{ 현재 문서의 중단점/실행 줄 마커를 다시 그린다 }
procedure RefreshDebugMarkers;
var
  i: Integer;
begin
  if (Cur < 0) or (Cur > High(Docs)) or (Docs[Cur].Kind <> 0) then Exit;
  Sci(hSci, SCI_MARKERDELETEALL, MARK_BP);
  Sci(hSci, SCI_MARKERDELETEALL, MARK_EXEC);
  if Docs[Cur].Path <> '' then
    for i := 0 to High(Breakpoints) do
      if UnicodeCompareText(NormPath(Breakpoints[i].Path), NormPath(Docs[Cur].Path)) = 0 then
        Sci(hSci, SCI_MARKERADD, Breakpoints[i].Line - 1, MARK_BP);
  if (DbgExecPath <> '') and (DbgExecLine > 0) and (Docs[Cur].Path <> '') and
    (UnicodeCompareText(NormPath(DbgExecPath), NormPath(Docs[Cur].Path)) = 0) then
    Sci(hSci, SCI_MARKERADD, DbgExecLine - 1, MARK_EXEC);
end;

procedure SendDbg(const Cmd: UnicodeString);
begin
  DbgLastTick := GetTickCount64;
  DbgWatchWarned := False;
  if not SendDebugLine(Cmd) then
    AddOut('디버거에 명령을 보낼 수 없습니다: ' + Cmd, 3);
end;

{ pdb 명령은 프롬프트 경계를 확인한 뒤 하나씩만 보낸다.
  첫 프롬프트 전에 break/continue 를 미리 밀어 넣거나, where/변수 수집
  명령을 한꺼번에 보내면 응답 경계가 섞여 상태 기계가 멈출 수 있다. }
procedure TrySendNextPdbCmd;
var
  i: Integer;
  item: TDbgCmd;
begin
  if (not DbgActive) or (DbgDriver <> 'pdb') or (not PdbReady) or
    PdbAwaitingPrompt or (Length(PdbCmdQueue) = 0) then
    Exit;
  item := PdbCmdQueue[0];
  for i := 0 to High(PdbCmdQueue) - 1 do
    PdbCmdQueue[i] := PdbCmdQueue[i + 1];
  SetLength(PdbCmdQueue, Length(PdbCmdQueue) - 1);
  if item.Kind = 1 then
    PdbCollect := 1
  else if item.Kind = 2 then
    PdbCollect := 2;
  PdbAwaitingPrompt := True;
  SendDbg(item.Cmd);
end;

procedure QueuePdbCmd(const Cmd: UnicodeString; Kind: Integer = 0);
begin
  SetLength(PdbCmdQueue, Length(PdbCmdQueue) + 1);
  PdbCmdQueue[High(PdbCmdQueue)].Cmd := Cmd;
  PdbCmdQueue[High(PdbCmdQueue)].Kind := Kind;
  TrySendNextPdbCmd;
end;

{ 아직 보내지 않은 큐 명령 중 접두사가 맞는 것을 제거한다
  (프롬프트 대기 중 중단점을 해제했을 때 뒤늦게 걸리지 않게) }
procedure RemoveQueuedPdbCmds(const Prefix: UnicodeString);
var
  i, j: Integer;
begin
  i := 0;
  while i <= High(PdbCmdQueue) do
    if Copy(PdbCmdQueue[i].Cmd, 1, Length(Prefix)) = Prefix then
    begin
      for j := i to High(PdbCmdQueue) - 1 do
        PdbCmdQueue[j] := PdbCmdQueue[j + 1];
      SetLength(PdbCmdQueue, Length(PdbCmdQueue) - 1);
    end
    else
      Inc(i);
end;

{ 중단점 경로는 가능하면 대상 폴더 기준 상대 경로로 보낸다.
  절대 경로의 공백/한글이 pdb break 명령 파싱과 인코딩에 끼는 일을 줄인다. }
function PdbBreakPath(const Path: UnicodeString): UnicodeString;
var
  prefix: UnicodeString;
begin
  Result := StringReplace(Path, '\', '/', [rfReplaceAll]);
  if DbgDir <> '' then
  begin
    prefix := StringReplace(DbgDir, '\', '/', [rfReplaceAll]) + '/';
    if UnicodeCompareText(Copy(Result, 1, Length(prefix)), prefix) = 0 then
      Result := Copy(Result, Length(prefix) + 1, MaxInt);
  end;
end;

{ jdb 명령도 pdb와 같은 이유로 프롬프트 경계마다 하나씩만 보낸다.
  jdb는 실행 중에도 '> ' 프롬프트를 먼저 찍고 중단 이벤트를 뒤에 보내므로,
  큐가 비어 있을 때 온 프롬프트는 경계로만 처리하고 넘어간다. }
procedure TrySendNextJdbCmd;
var
  i: Integer;
  item: TDbgCmd;
begin
  if (not DbgActive) or (DbgDriver <> 'jdb') or (not JdbReady) or
    JdbAwaitingPrompt or (Length(JdbCmdQueue) = 0) then
    Exit;
  item := JdbCmdQueue[0];
  for i := 0 to High(JdbCmdQueue) - 1 do
    JdbCmdQueue[i] := JdbCmdQueue[i + 1];
  SetLength(JdbCmdQueue, Length(JdbCmdQueue) - 1);
  if item.Kind = 1 then
    JdbCollect := 1
  else if item.Kind = 2 then
    JdbCollect := 2;
  JdbAwaitingPrompt := True;
  SendDbg(item.Cmd);
end;

procedure QueueJdbCmd(const Cmd: UnicodeString; Kind: Integer = 0);
begin
  SetLength(JdbCmdQueue, Length(JdbCmdQueue) + 1);
  JdbCmdQueue[High(JdbCmdQueue)].Cmd := Cmd;
  JdbCmdQueue[High(JdbCmdQueue)].Kind := Kind;
  TrySendNextJdbCmd;
end;

{ 아직 보내지 않은 jdb 큐 명령 중 접두사가 맞는 것을 제거한다 }
procedure RemoveQueuedJdbCmds(const Prefix: UnicodeString);
var
  i, j: Integer;
begin
  i := 0;
  while i <= High(JdbCmdQueue) do
    if Copy(JdbCmdQueue[i].Cmd, 1, Length(Prefix)) = Prefix then
    begin
      for j := i to High(JdbCmdQueue) - 1 do
        JdbCmdQueue[j] := JdbCmdQueue[j + 1];
      SetLength(JdbCmdQueue, Length(JdbCmdQueue) - 1);
    end
    else
      Inc(i);
end;

{ Java 소스의 패키지 선언을 읽는다 (없으면 빈 문자열).
  앞부분의 빈 줄/주석 줄은 건너뛰고 처음 만나는 코드 줄만 본다. }
function JavaPackageOf(const Path: UnicodeString): UnicodeString;
var
  raw: RawByteString;
  text, line: UnicodeString;
  i, st: Integer;
begin
  Result := '';
  if not ReadFileBytes(Path, raw, 8192) then Exit;
  text := BytesToWide(raw);
  if (text <> '') and (text[1] = #$FEFF) then
    Delete(text, 1, 1);                 { UTF-8 BOM }
  st := 1;
  for i := 1 to Length(text) + 1 do
    if (i > Length(text)) or (text[i] = #10) then
    begin
      line := Trim(Copy(text, st, i - st));
      st := i + 1;
      if (line = '') or (Copy(line, 1, 2) = '//') or
        (Copy(line, 1, 2) = '/*') or (Copy(line, 1, 1) = '*') then
        Continue;
      if (Copy(line, 1, 7) = 'package') and (Length(line) > 8) and
        ((line[8] = ' ') or (line[8] = #9)) then
      begin
        line := Trim(Copy(line, 9, MaxInt));
        { ';' 뒤에 주석이 붙어 있어도 패키지명만 뽑는다 }
        if Pos(';', line) > 0 then
          line := Trim(Copy(line, 1, Pos(';', line) - 1));
        { 패키지명으로 쓸 수 있는 문자만 있는지 확인 }
        for st := 1 to Length(line) do
          if not (((line[st] >= 'a') and (line[st] <= 'z')) or
            ((line[st] >= 'A') and (line[st] <= 'Z')) or
            ((line[st] >= '0') and (line[st] <= '9')) or
            (line[st] = '_') or (line[st] = '.') or (line[st] = '$')) then
            Exit('');
        Result := line;
      end;
      Exit;                             { 첫 코드 줄에서 판단 끝 }
    end;
end;

{ jdb는 파일 경로가 아니라 클래스명으로 중단점을 건다.
  클래스명은 파일명(확장자 제외) + 패키지 선언으로 유도한다.
  파일명과 다른 이름의 비공개 클래스 안 중단점은 걸리지 않는다. }
function JavaClassNameOf(const Path: UnicodeString): UnicodeString;
var
  pkg: UnicodeString;
begin
  Result := BaseOf(Path);
  pkg := JavaPackageOf(Path);
  if pkg <> '' then
    Result := pkg + '.' + Result;
end;

procedure StartDebugWatchdog;
begin
  DbgLastTick := GetTickCount64;
  DbgWatchWarned := False;
  SetTimer(hMain, ID_TIMER_DBG, 1000, nil);
end;

{ 아직 디버거에 삽입되지 않은 중단점을 모두 삽입한다 }
procedure SyncBreakpoints;
var
  i: Integer;
begin
  if not DbgActive then Exit;
  for i := 0 to High(Breakpoints) do
    if Breakpoints[i].BpNo = 0 then
    begin
      if DbgDriver = 'jdb' then
      begin
        if ExtOf(Breakpoints[i].Path) <> 'java' then
        begin
          Breakpoints[i].BpNo := -2;
          AddOut('jdb 중단점은 Java 파일에만 걸 수 있습니다: ' +
            NameOf(Breakpoints[i].Path) + ':' + IntToStr(Breakpoints[i].Line), 2);
          Continue;
        end;
        Breakpoints[i].BpNo := -1;     { 삽입 응답 대기 }
        Breakpoints[i].Spec := JavaClassNameOf(Breakpoints[i].Path) + ':' +
          IntToStr(Breakpoints[i].Line);
        QueueJdbCmd('stop at ' + Breakpoints[i].Spec);
      end
      else if DbgDriver = 'pdb' then
      begin
        Breakpoints[i].BpNo := -1;     { 삽입 응답 대기 }
        { 상대 경로 우선, 슬래시 구분자 (드라이브 콜론/공백/한글 영향 축소) }
        QueuePdbCmd('break ' + PdbBreakPath(Breakpoints[i].Path) + ':' +
          IntToStr(Breakpoints[i].Line));
      end
      else
      begin
        Breakpoints[i].BpNo := -1;     { 삽입 응답 대기 }
        SendDbg('-break-insert ' + MiQuote(Breakpoints[i].Path + ':' +
          IntToStr(Breakpoints[i].Line)));
      end;
    end;
end;

procedure ToggleBreakpoint(Line1: Integer);
var
  idx, i: Integer;
  path: UnicodeString;
begin
  if (Cur < 0) or (Cur > High(Docs)) then Exit;
  if Docs[Cur].Kind = 1 then
  begin
    Msg('폼 디자이너에서는 중단점을 걸 수 없습니다. F12로 소스 화면으로 전환하세요.');
    Exit;
  end;
  path := Docs[Cur].Path;
  if path = '' then
  begin
    Msg('먼저 파일을 저장한 뒤 중단점을 거세요.');
    Exit;
  end;
  if Line1 <= 0 then
    Line1 := Integer(Sci(hSci, SCI_LINEFROMPOSITION, Sci(hSci, SCI_GETCURRENTPOS))) + 1;
  idx := FindBreakpoint(path, Line1);
  if idx >= 0 then
  begin
    if DbgActive and (DbgDriver = 'pdb') then
      RemoveQueuedPdbCmds('break ' + PdbBreakPath(path) + ':' + IntToStr(Line1));
    if DbgActive and (DbgDriver = 'jdb') and (Breakpoints[idx].Spec <> '') then
      RemoveQueuedJdbCmds('stop at ' + Breakpoints[idx].Spec);
    if DbgActive and DbgStopped and (Breakpoints[idx].BpNo > 0) then
      if DbgDriver = 'pdb' then
        QueuePdbCmd('clear ' + IntToStr(Breakpoints[idx].BpNo))
      else if DbgDriver = 'jdb' then
        QueueJdbCmd('clear ' + Breakpoints[idx].Spec)
      else
        SendDbg('-break-delete ' + IntToStr(Breakpoints[idx].BpNo))
    else if DbgActive and DbgStopped and (DbgDriver = 'jdb') and
      (Breakpoints[idx].BpNo = -1) and (Breakpoints[idx].Spec <> '') then
      { 응답을 아직 못 받았어도 이미 보낸 중단점은 지워 둔다 }
      QueueJdbCmd('clear ' + Breakpoints[idx].Spec);
    for i := idx to High(Breakpoints) - 1 do
      Breakpoints[i] := Breakpoints[i + 1];
    SetLength(Breakpoints, Length(Breakpoints) - 1);
    AddOut('중단점 해제: ' + NameOf(path) + ':' + IntToStr(Line1), 1);
  end
  else
  begin
    SetLength(Breakpoints, Length(Breakpoints) + 1);
    Breakpoints[High(Breakpoints)].Path := path;
    Breakpoints[High(Breakpoints)].Line := Line1;
    Breakpoints[High(Breakpoints)].BpNo := 0;
    Breakpoints[High(Breakpoints)].Spec := '';
    AddOut('중단점 설정: ' + NameOf(path) + ':' + IntToStr(Line1), 1);
    if DbgActive and DbgStopped then
      SyncBreakpoints
    else if DbgActive then
      AddOut('실행 중이라 다음 중단 시점부터 적용됩니다.', 1);
  end;
  RefreshDebugMarkers;
  ScrollOutToEnd;
end;

procedure ClearAllBreakpoints;
var
  i: Integer;
begin
  if Length(Breakpoints) = 0 then Exit;
  if DbgActive and (DbgDriver = 'pdb') then
    RemoveQueuedPdbCmds('break ');
  if DbgActive and (DbgDriver = 'jdb') then
    RemoveQueuedJdbCmds('stop at ');
  if DbgActive and DbgStopped then
    if DbgDriver = 'pdb' then
    begin
      { pdb의 clear 단독 명령은 확인 질문을 하므로 번호별로 지운다 }
      for i := 0 to High(Breakpoints) do
        if Breakpoints[i].BpNo > 0 then
          QueuePdbCmd('clear ' + IntToStr(Breakpoints[i].BpNo));
    end
    else if DbgDriver = 'jdb' then
    begin
      { jdb의 clear 단독 명령은 목록 표시라 클래스:줄별로 지운다 }
      for i := 0 to High(Breakpoints) do
        if (Breakpoints[i].BpNo <> 0) and (Breakpoints[i].Spec <> '') then
          QueueJdbCmd('clear ' + Breakpoints[i].Spec);
    end
    else
      SendDbg('-break-delete');          { 번호 없이 부르면 전체 삭제 }
  SetLength(Breakpoints, 0);
  RefreshDebugMarkers;
  AddOut('모든 중단점을 해제했습니다.', 1);
  ScrollOutToEnd;
end;

procedure ResetBreakpointNumbers;
var
  i: Integer;
begin
  for i := 0 to High(Breakpoints) do
  begin
    Breakpoints[i].BpNo := 0;
    Breakpoints[i].Spec := '';
  end;
end;

procedure EndDebugSession(const Why: UnicodeString);
begin
  if Why <> '' then
    AddOut(Why, 0);
  DbgActive := False;
  DbgStopped := False;
  DbgExecPath := '';
  DbgExecLine := 0;
  PdbStarting := False;
  PdbReady := False;
  PdbAwaitingPrompt := False;
  PdbCollect := 0;
  SetLength(PdbCmdQueue, 0);
  JdbReady := False;
  JdbAwaitingPrompt := False;
  JdbCollect := 0;
  JdbVarsShown := False;
  SetLength(JdbCmdQueue, 0);
  JdbMainClass := '';
  JdbExpectSourceLine := 0;
  KillTimer(hMain, ID_TIMER_DBG);
  ResetBreakpointNumbers;
  RefreshDebugMarkers;
  UpdateStatus;
  ScrollOutToEnd;
end;

procedure DebugStop;
begin
  if not DbgActive then Exit;
  if DbgStopped then
    if DbgDriver = 'pdb' then
    begin
      SetLength(PdbCmdQueue, 0);       { 대기 중인 수집 명령은 버리고 바로 종료 }
      SendDbg('quit');
    end
    else if DbgDriver = 'jdb' then
    begin
      SetLength(JdbCmdQueue, 0);       { 대기 중인 수집 명령은 버리고 바로 종료 }
      SendDbg('quit');
    end
    else
      SendDbg('-gdb-exit')
  else
    KillDebugChannel;                   { 실행 중에는 강제 종료 (gdb는 대상이 남을 수 있음) }
  EndDebugSession('디버깅을 중지했습니다.');
end;

{ 디버그 빌드 성공 후 gdb 를 띄우고 대상을 실행한다 }
procedure LaunchGdb(const Path: UnicodeString; ProfIdx: Integer);
var
  exe, err: UnicodeString;
begin
  if (ProfIdx < 0) or (ProfIdx > High(Profiles)) then Exit;
  exe := OutExePath(Path);
  if not FileExists(exe) then
  begin
    AddOut('디버그 대상 실행 파일이 없습니다: ' + exe, 3);
    ScrollOutToEnd;
    Exit;
  end;
  if not ResolveDebugExe(Profiles[ProfIdx]) then
  begin
    Msg('gdb를 찾지 못했습니다.' + #13#10 +
      'FPC/FreeBASIC/gfortran 설치 폴더나 PATH에 gdb.exe가 있어야 합니다.' + #13#10 +
      '후보 경로는 profiles\' + Profiles[ProfIdx].Id + '.ini 의 DebugCandidates 에서 바꿀 수 있습니다.',
      MB_OK or MB_ICONWARNING);
    Exit;
  end;
  DbgProf := ProfIdx;
  DbgTarget := Path;
  DbgDir := DirOf(Path);
  AddOut('디버거 시작: ' + Profiles[ProfIdx].DebugExePath, 0);
  AddOut('대상: ' + exe, 0);
  FlushOut;
  if not StartDebugChannel(hMain,
    '"' + Profiles[ProfIdx].DebugExePath + '" --interpreter=mi2 --quiet', DbgDir, err,
    DBG_PROMPT_NONE) then
  begin
    Msg(err, MB_OK or MB_ICONWARNING);
    Exit;
  end;
  DbgDriver := 'gdb';
  DbgActive := True;
  DbgStopped := False;
  DbgExecPath := '';
  DbgExecLine := 0;
  ResetBreakpointNumbers;
  StartDebugWatchdog;
  if Length(Breakpoints) = 0 then
    AddOut('중단점이 없습니다. 여백 클릭 또는 Ctrl+B로 중단점을 걸면 그 위치에서 멈춥니다.', 2);
  SendDbg('-gdb-set confirm off');
  SendDbg('-environment-cd ' + MiQuote(DbgDir));
  SendDbg('-file-exec-and-symbols ' + MiQuote(exe));
  SyncBreakpoints;
  SendDbg('-exec-run');
  UpdateStatus;
  ScrollOutToEnd;
end;

{ Python pdb 를 띄우고 중단점을 건 뒤 실행한다 (디버그 빌드 불필요) }
procedure LaunchPdb(const Path: UnicodeString; ProfIdx: Integer);
var
  err: UnicodeString;
begin
  if (ProfIdx < 0) or (ProfIdx > High(Profiles)) then Exit;
  if Profiles[ProfIdx].ExePath = '' then
  begin
    Msg('Python 실행 파일을 찾지 못했습니다.', MB_OK or MB_ICONWARNING);
    Exit;
  end;
  DbgProf := ProfIdx;
  DbgTarget := Path;
  DbgDir := DirOf(Path);
  PdbStarting := True;                 { pdb가 첫 줄에서 멈추는 초기 중단은 무시 }
  PdbReady := False;                   { 첫 프롬프트 전에는 명령을 보내지 않는다 }
  PdbAwaitingPrompt := False;
  PdbCollect := 0;
  SetLength(PdbCmdQueue, 0);
  AddOut('디버거 시작: ' + Profiles[ProfIdx].ExePath + ' -X utf8 -u -m pdb', 0);
  AddOut('대상: ' + Path, 0);
  FlushOut;                            { 프로세스 생성 전에 화면에 먼저 보인다 }
  { -X utf8: 한국어 Windows의 cp949 기본 인코딩과 채널의 UTF-8 송수신을 맞춘다 }
  if not StartDebugChannel(hMain,
    '"' + Profiles[ProfIdx].ExePath + '" -X utf8 -u -m pdb "' + Path + '"',
    DbgDir, err, DBG_PROMPT_PDB) then
  begin
    Msg(err, MB_OK or MB_ICONWARNING);
    Exit;
  end;
  DbgDriver := 'pdb';
  DbgActive := True;
  DbgStopped := False;
  DbgExecPath := '';
  DbgExecLine := 0;
  ResetBreakpointNumbers;
  StartDebugWatchdog;
  AddOut('pdb 첫 프롬프트를 기다리는 중...', 1);
  FlushOut;
  if Length(Breakpoints) = 0 then
    AddOut('중단점이 없습니다. 여백 클릭 또는 Ctrl+B로 중단점을 걸면 그 위치에서 멈춥니다.', 2);
  SyncBreakpoints;                     { 큐에만 넣고 프롬프트 후 하나씩 전송 }
  QueuePdbCmd('continue');
  UpdateStatus;
  ScrollOutToEnd;
end;

{ 디버그 빌드(javac -g) 성공 후 jdb 를 띄우고 대상을 실행한다 }
procedure LaunchJdb(const Path: UnicodeString; ProfIdx: Integer);
var
  err, cls, classFile: UnicodeString;
begin
  if (ProfIdx < 0) or (ProfIdx > High(Profiles)) then Exit;
  if not ResolveDebugExe(Profiles[ProfIdx]) then
  begin
    Msg('jdb를 찾지 못했습니다.' + #13#10 +
      'JDK의 bin 폴더(javac와 같은 폴더)나 PATH에 jdb.exe가 있어야 합니다.' + #13#10 +
      '후보 경로는 profiles\' + Profiles[ProfIdx].Id + '.ini 의 DebugCandidates 에서 바꿀 수 있습니다.',
      MB_OK or MB_ICONWARNING);
    Exit;
  end;
  DbgProf := ProfIdx;
  DbgTarget := Path;
  DbgDir := DirOf(Path);
  cls := JavaClassNameOf(Path);
  JdbMainClass := cls;
  JdbReady := False;                    { 첫 프롬프트 전에는 명령을 보내지 않는다 }
  JdbAwaitingPrompt := False;
  JdbCollect := 0;
  JdbVarsShown := False;
  JdbExpectSourceLine := 0;
  SetLength(JdbCmdQueue, 0);
  AddOut('디버거 시작: ' + Profiles[ProfIdx].DebugExePath, 0);
  AddOut('대상: ' + cls + '  (' + Path + ')', 0);
  { 디버그 빌드 산출물 확인 (패키지가 있으면 하위 폴더에 생긴다) }
  classFile := DbgDir + '\' +
    StringReplace(cls, '.', '\', [rfReplaceAll]) + '.class';
  if not FileExists(classFile) then
    AddOut('경고: 클래스 파일이 없습니다: ' + classFile +
      '  (디버그 빌드가 성공했는지 확인하세요)', 2);
  FlushOut;                             { 프로세스 생성 전에 화면에 먼저 보인다 }
  { -J-Dfile.encoding: jdb 자체 출력, -Dfile.encoding: 대상 프로그램 출력.
    둘 다 UTF-8로 맞춰 채널의 UTF-8 송수신과 어긋나지 않게 한다. }
  if not StartDebugChannel(hMain,
    '"' + Profiles[ProfIdx].DebugExePath + '" -J-Dfile.encoding=UTF-8' +
    ' -Dfile.encoding=UTF-8 -classpath "' + DbgDir + '"' +
    ' -sourcepath "' + DbgDir + '" ' + cls,
    DbgDir, err, DBG_PROMPT_JDB) then
  begin
    Msg(err, MB_OK or MB_ICONWARNING);
    Exit;
  end;
  DbgDriver := 'jdb';
  DbgActive := True;
  DbgStopped := False;
  DbgExecPath := '';
  DbgExecLine := 0;
  ResetBreakpointNumbers;
  StartDebugWatchdog;
  AddOut('jdb 첫 프롬프트를 기다리는 중...', 1);
  FlushOut;
  if Length(Breakpoints) = 0 then
    AddOut('중단점이 없습니다. 여백 클릭 또는 Ctrl+B로 중단점을 걸면 그 위치에서 멈춥니다.', 2);
  SyncBreakpoints;                      { 큐에만 넣고 프롬프트 후 하나씩 전송 }
  QueueJdbCmd('run');
  UpdateStatus;
  ScrollOutToEnd;
end;

procedure LaunchDebugger(const Path: UnicodeString; ProfIdx: Integer);
begin
  if (ProfIdx < 0) or (ProfIdx > High(Profiles)) then Exit;
  if Profiles[ProfIdx].Debugger = 'pdb' then
    LaunchPdb(Path, ProfIdx)
  else if Profiles[ProfIdx].Debugger = 'jdb' then
    LaunchJdb(Path, ProfIdx)
  else
    LaunchGdb(Path, ProfIdx);
end;

procedure DebugStartOrContinue;
var
  path: UnicodeString;
  p: Integer;
begin
  if DbgActive then
  begin
    if DbgStopped then
    begin
      DbgStopped := False;
      DbgExecPath := '';
      DbgExecLine := 0;
      { 수집 상태는 프롬프트 경계에서 정리한다 (수집 명령이 큐 앞에 있을 수 있음) }
      RefreshDebugMarkers;
      if DbgDriver = 'pdb' then
        QueuePdbCmd('continue')
      else if DbgDriver = 'jdb' then
        QueueJdbCmd('cont')
      else
        SendDbg('-exec-continue');
      UpdateStatus;
    end
    else
      AddOut('대상이 실행 중입니다. 중단점에서 멈추거나 Shift+F5로 중지하세요.', 1);
    ScrollOutToEnd;
    Exit;
  end;
  if BuildBusy then
  begin
    Msg('이미 빌드가 진행 중입니다.');
    Exit;
  end;
  if not ResolveTarget(path, p) then Exit;
  if (p < 0) or (p > High(Profiles)) then Exit;
  if (Profiles[p].Debugger <> 'gdb') and (Profiles[p].Debugger <> 'pdb') and
    (Profiles[p].Debugger <> 'jdb') then
  begin
    Msg(Profiles[p].Name + ' 프로필은 아직 디버거를 지원하지 않습니다.' + #13#10 +
      '현재 디버깅 지원: FPC, gfortran, FreeBASIC (gdb), Python (pdb), Java (jdb)',
      MB_OK or MB_ICONINFORMATION);
    Exit;
  end;
  AddOut('디버그 시작 준비 중: ' + Profiles[p].Name + ' (' +
    Profiles[p].Debugger + ')', 1);
  FlushOut;
  if not EnsureExe(p) then Exit;
  if Profiles[p].Debugger = 'pdb' then
  begin
    { pdb는 디버그 빌드가 필요 없으므로 저장 후 바로 시작한다 }
    if not SaveAllModified then Exit;
    LaunchPdb(path, p);
    Exit;
  end;
  if not ResolveDebugExe(Profiles[p]) then
  begin
    if Profiles[p].Debugger = 'jdb' then
      Msg('jdb를 찾지 못했습니다.' + #13#10 +
        'JDK의 bin 폴더(javac와 같은 폴더)나 PATH에 jdb.exe가 있어야 합니다.' + #13#10 +
        '후보 경로는 profiles\' + Profiles[p].Id + '.ini 의 DebugCandidates 에서 바꿀 수 있습니다.',
        MB_OK or MB_ICONWARNING)
    else
      Msg('gdb를 찾지 못했습니다.' + #13#10 +
        'FPC/FreeBASIC/gfortran 설치 폴더나 PATH에 gdb.exe가 있어야 합니다.' + #13#10 +
        '후보 경로는 profiles\' + Profiles[p].Id + '.ini 의 DebugCandidates 에서 바꿀 수 있습니다.',
        MB_OK or MB_ICONWARNING);
    Exit;
  end;
  DoBuild(False, True);                 { 디버그 빌드 후 BuildDone 에서 LaunchDebugger }
end;

procedure DebugStep(Action: Integer);
const
  GdbCmds: array[0..2] of UnicodeString = ('-exec-next', '-exec-step', '-exec-finish');
  PdbCmds: array[0..2] of UnicodeString = ('next', 'step', 'return');
  JdbCmds: array[0..2] of UnicodeString = ('next', 'step', 'step up');
  Labels: array[0..2] of UnicodeString = ('스텝 오버', '스텝 인', '스텝 아웃');
begin
  if not DbgActive then
  begin
    Msg('디버깅 중이 아닙니다. F5로 디버깅을 시작하세요.');
    Exit;
  end;
  if not DbgStopped then
  begin
    AddOut('대상이 실행 중이라 스텝 실행을 할 수 없습니다.', 1);
    ScrollOutToEnd;
    Exit;
  end;
  DbgStopped := False;
  DbgExecPath := '';
  DbgExecLine := 0;
  RefreshDebugMarkers;
  AddOut(Labels[Action], 1);
  if DbgDriver = 'pdb' then
    QueuePdbCmd(PdbCmds[Action])
  else if DbgDriver = 'jdb' then
    QueueJdbCmd(JdbCmds[Action])
  else
    SendDbg(GdbCmds[Action]);
  UpdateStatus;
  ScrollOutToEnd;
end;

procedure ShowStoppedLocation(const St: TMiStopped);
var
  o: TOutLine;
  path: UnicodeString;
begin
  DbgExecPath := '';
  DbgExecLine := 0;
  if (St.FileName <> '') and (St.Line > 0) then
  begin
    path := St.FileName;
    if not ((Length(path) > 1) and (path[2] = ':')) then
      path := DbgDir + '\' + path;
    DbgExecPath := NormPath(path);
    DbgExecLine := St.Line;
    o.Text := '';
    o.Path := DbgExecPath;
    o.Sev := 0;
    o.Line := St.Line;
    o.Col := 0;
    JumpTo(o);
  end;
  RefreshDebugMarkers;
end;

procedure DrainGdbLines;
var
  line, txt, seg: UnicodeString;
  kind: WideChar;
  st: TMiStopped;
  vars: TMiVars;
  frames: TMiFrames;
  i, no, p, done: Integer;
begin
  done := 0;
  while (done < DBG_DRAIN_MAX) and PopDebugLine(line) do
  begin
    Inc(done);
    DbgLastTick := GetTickCount64;
    DbgWatchWarned := False;
    if (line = '') or (line = '(gdb)') then
      Continue;
    if MiParseStopped(line, st) then
    begin
      if (Pos('exited', st.Reason) = 1) then
      begin
        if st.ExitCode <> '' then
          AddOut('대상 종료 (종료 코드 ' + st.ExitCode + ')', 0)
        else
          AddOut('대상 종료 (' + st.Reason + ')', 0);
        SendDbg('-gdb-exit');
        EndDebugSession('');
      end
      else
      begin
        DbgStopped := True;
        AddOut('중단됨: ' + st.Reason + '  ' + st.Func + '  ' +
          NameOf(st.FileName) + ':' + IntToStr(st.Line), 0);
        ShowStoppedLocation(st);
        SyncBreakpoints;
        SendDbg('-stack-list-frames');
        SendDbg('-stack-list-variables --simple-values');
        UpdateStatus;
      end;
    end
    else if Pos('*running', line) = 1 then
    begin
      DbgStopped := False;
      UpdateStatus;
    end
    else if Pos('^done', line) = 1 then
    begin
      no := MiBreakpointNumber(line);
      if no > 0 then
      begin
        for i := 0 to High(Breakpoints) do
          if Breakpoints[i].BpNo = -1 then
          begin
            Breakpoints[i].BpNo := no;
            Break;
          end;
      end
      else if Pos('stack=[', line) > 0 then
      begin
        MiParseFrames(line, frames);
        AddOut('[호출 스택]', 0);
        for i := 0 to High(frames) do
          if frames[i].FileName <> '' then
            AddOut('  #' + IntToStr(frames[i].Level) + ' ' + frames[i].Func + '  (' +
              NameOf(frames[i].FileName) + ':' + IntToStr(frames[i].Line) + ')',
              0, NormPath(frames[i].FileName), frames[i].Line, 0)
          else
            AddOut('  #' + IntToStr(frames[i].Level) + ' ' + frames[i].Func, 0);
      end
      else if Pos('variables=[', line) > 0 then
      begin
        MiParseVariables(line, vars);
        AddOut('[변수]', 0);
        if Length(vars) = 0 then
          AddOut('  (표시할 변수가 없습니다)', 1);
        for i := 0 to High(vars) do
        begin
          txt := '  ' + vars[i].Name + ' = ' + vars[i].Value;
          if vars[i].TypeName <> '' then
            txt := txt + '  (' + vars[i].TypeName + ')';
          AddOut(txt, 0);
        end;
      end;
    end
    else if Pos('^error', line) = 1 then
    begin
      AddOut('gdb 오류: ' + MiField(line, 'msg'), 3);
      for i := 0 to High(Breakpoints) do
        if Breakpoints[i].BpNo = -1 then
        begin
          Breakpoints[i].BpNo := 0;    { 삽입 실패한 중단점은 다음 기회에 재시도 }
          Break;
        end;
    end
    else if MiStreamText(line, kind, txt) then
    begin
      { 대상 출력(@)과 gdb 콘솔 출력(~)을 줄 단위로 표시 }
      while txt <> '' do
      begin
        p := Pos(#10, txt);
        if p = 0 then
        begin
          seg := txt;
          txt := '';
        end
        else
        begin
          seg := Copy(txt, 1, p - 1);
          Delete(txt, 1, p);
        end;
        if (Length(seg) > 0) and (seg[Length(seg)] = #13) then
          SetLength(seg, Length(seg) - 1);
        if seg <> '' then
          if kind = '@' then AddOut(seg, 0) else AddOut(seg, 1);
      end;
    end;
    { 그 외 비동기 통지(=thread-group-added 등)는 무시 }
  end;
  ScrollOutToEnd;
  { 상한까지 처리했으면 UI에 숨을 돌리고 나머지는 다음 메시지에서 처리 }
  if DebugQueueCount > 0 then
    PostMessageW(hMain, WM_DEBUG_LINES, 0, 0);
end;

{ pdb 중단 시 지역 변수를 한 줄씩 찍게 하는 수집 명령.
  dunder 이름은 제외하고 값은 200자까지만 표시한다 }
const
  PDB_VARS_CMD =
    '[print(''MIDE_VAR\t'' + k + ''\t'' + type(v).__name__ + ''\t'' + ' +
    'repr(v)[:200].replace(chr(10), '' '')) ' +
    'for k, v in sorted(locals().items()) if not k.startswith(''__'')]';

{ pdb 프롬프트 경계: 수집 상태를 정리하고 큐의 다음 명령을 보낸다 }
procedure HandlePdbPrompt;
begin
  if not DbgActive then Exit;
  if not PdbReady then
  begin
    PdbReady := True;
    PdbStarting := False;              { 첫 줄 초기 중단 구간 종료 }
    AddOut('pdb 준비됨. 중단점을 걸고 실행합니다.', 1);
  end;
  PdbAwaitingPrompt := False;
  if PdbCollect = 2 then
  begin
    if not PdbVarsShown then
    begin
      AddOut('[변수]', 0);
      AddOut('  (표시할 변수가 없습니다)', 1);
    end;
    PdbCollect := 0;
  end
  else if PdbCollect = 1 then
    PdbCollect := 0;                   { 변수 명령 전송 시 2로 다시 설정됨 }
  TrySendNextPdbCmd;
end;

procedure DrainPdbLines;
var
  line, t: UnicodeString;
  st: TMiStopped;
  fr: TMiFrame;
  v: TMiVar;
  isCur: Boolean;
  i, no, done: Integer;
begin
  done := 0;
  while (done < DBG_DRAIN_MAX) and PopDebugLine(line) do
  begin
    Inc(done);
    DbgLastTick := GetTickCount64;
    DbgWatchWarned := False;
    { 프롬프트가 응답 줄 앞에 붙어 와도 경계로 처리한다 }
    if (Copy(line, 1, 6) = '(Pdb) ') or (line = '(Pdb)') then
      HandlePdbPrompt;
    t := PdbStripPrompt(line);
    if t = '' then
      Continue;
    { 중단점 설정/해제 응답 }
    no := PdbBreakpointNumber(t);
    if no > 0 then
    begin
      if Copy(t, 1, 11) = 'Breakpoint ' then
        for i := 0 to High(Breakpoints) do
          if Breakpoints[i].BpNo = -1 then
          begin
            Breakpoints[i].BpNo := no;
            Break;
          end;
      AddOut(t, 1);
      Continue;
    end;
    if Copy(t, 1, 4) = '*** ' then
    begin
      AddOut('pdb 오류: ' + Copy(t, 5, MaxInt), 3);
      for i := 0 to High(Breakpoints) do
        if Breakpoints[i].BpNo = -1 then
        begin
          Breakpoints[i].BpNo := -2;   { 삽입 실패한 중단점은 이번 세션에서 재시도 안 함 }
          Break;
        end;
      Continue;
    end;
    if t = 'The program finished and will be restarted' then
    begin
      AddOut('대상 종료', 0);
      SendDbg('quit');                 { pdb가 재시작하려 하므로 종료시킨다 }
      EndDebugSession('');
      Continue;
    end;
    if Pos('Post mortem debugger finished', t) = 1 then
    begin
      SendDbg('quit');
      EndDebugSession('대상 종료 (예외)');
      Continue;
    end;
    if Pos('Uncaught exception', t) = 1 then
    begin
      AddOut(t, 3);
      AddOut('예외로 중단됐습니다. F5(계속)를 누르면 프로그램이 재시작됩니다.', 2);
      Continue;
    end;
    { where 수집 중: 프레임 줄 파싱 (pdb 내부 프레임은 제외) }
    if PdbCollect = 1 then
    begin
      if PdbParseFrame(t, fr, isCur) then
      begin
        if (Pos('bdb.py', fr.FileName) = 0) and (Pos('pdb.py', fr.FileName) = 0) and
          (fr.FileName <> '<string>') then
        begin
          AddOut('  #' + IntToStr(PdbFrameLevel) + ' ' + fr.Func + '  (' +
            NameOf(fr.FileName) + ':' + IntToStr(fr.Line) + ')',
            0, NormPath(fr.FileName), fr.Line, 0);
          Inc(PdbFrameLevel);
        end;
        Continue;
      end;
      if Copy(t, 1, 3) = '-> ' then
        Continue;
    end;
    { 변수 수집 줄 }
    if PdbParseVar(t, v) then
    begin
      if PdbCollect <> 2 then
        PdbCollect := 2;
      if not PdbVarsShown then
      begin
        AddOut('[변수]', 0);
        PdbVarsShown := True;
      end;
      AddOut('  ' + v.Name + ' = ' + v.Value + '  (' + v.TypeName + ')', 0);
      Continue;
    end;
    { 변수 수집 명령(list comp)의 결과 줄 [None, ...] 은 숨긴다 }
    if (PdbCollect = 2) and ((t = '[]') or (Copy(t, 1, 6) = '[None')) then
      Continue;
    if t = '--Return--' then
      Continue;                        { 바로 뒤 중단 헤더에서 처리 }
    if PdbParseStop(t, st) then
    begin
      if PdbStarting then
        Continue;                      { 첫 줄 초기 중단은 무시 (프롬프트에서 시작) }
      DbgStopped := True;
      AddOut('중단됨: ' + st.Func + '  ' + NameOf(st.FileName) + ':' +
        IntToStr(st.Line), 0);
      ShowStoppedLocation(st);
      SyncBreakpoints;
      AddOut('[호출 스택]', 0);
      PdbFrameLevel := 0;
      PdbVarsShown := False;
      QueuePdbCmd('where', 1);         { 프롬프트 경계마다 하나씩 전송 }
      QueuePdbCmd(PDB_VARS_CMD, 2);
      UpdateStatus;
      Continue;
    end;
    if Copy(t, 1, 3) = '-> ' then
      Continue;                        { 중단 위치 소스 표시 줄 }
    { 그 외: 대상 프로그램 출력(수집 중이면 pdb 안내로 간주) }
    if PdbCollect <> 0 then
      AddOut(t, 1)
    else
      AddOut(t, 0);
  end;
  ScrollOutToEnd;
  if DebugQueueCount > 0 then
    PostMessageW(hMain, WM_DEBUG_LINES, 0, 0);
end;

{ jdb가 알려 주는 클래스/파일명으로 실제 소스 경로를 찾는다.
  못 찾으면 빈 문자열 (JDK 내부 클래스 등으로 점프하면 안 된다). }
function JdbResolveSource(const Func, FileName: UnicodeString): UnicodeString;
var
  cls, pkg, cand: UnicodeString;
  i: Integer;
begin
  Result := '';
  if FileName = '' then Exit;
  if UnicodeCompareText(FileName, NameOf(DbgTarget)) = 0 then
    Exit(DbgTarget);
  cand := DbgDir + '\' + FileName;
  if FileExists(cand) then Exit(cand);
  { 패키지 클래스면 패키지 폴더 아래에서 찾는다 }
  cls := Func;
  for i := Length(cls) downto 1 do
    if cls[i] = '.' then
    begin
      cls := Copy(cls, 1, i - 1);       { 메서드명 제거 }
      Break;
    end;
  pkg := '';
  for i := Length(cls) downto 1 do
    if cls[i] = '.' then
    begin
      pkg := Copy(cls, 1, i - 1);
      Break;
    end;
  if pkg <> '' then
  begin
    cand := DbgDir + '\' + StringReplace(pkg, '.', '\', [rfReplaceAll]) +
      '\' + FileName;
    if FileExists(cand) then Exit(cand);
  end;
end;

{ jdb 프롬프트 경계: 수집 상태를 정리하고 큐의 다음 명령을 보낸다 }
procedure HandleJdbPrompt;
begin
  if not DbgActive then Exit;
  if not JdbReady then
  begin
    JdbReady := True;
    AddOut('jdb 준비됨. 중단점을 걸고 실행합니다.', 1);
  end;
  JdbAwaitingPrompt := False;
  if JdbCollect = 2 then
  begin
    if not JdbVarsShown then
    begin
      AddOut('[변수]', 0);
      AddOut('  (표시할 변수가 없습니다)', 1);
    end;
    JdbCollect := 0;
  end
  else if JdbCollect = 1 then
    JdbCollect := 0;                    { locals 명령 전송 시 2로 다시 설정됨 }
  TrySendNextJdbCmd;
end;

procedure DrainJdbLines;
var
  line, t, target, srcPath: UnicodeString;
  st: TMiStopped;
  fr: TMiFrame;
  v: TMiVar;
  i, kind, done: Integer;
begin
  done := 0;
  while (done < DBG_DRAIN_MAX) and PopDebugLine(line) do
  begin
    Inc(done);
    DbgLastTick := GetTickCount64;
    DbgWatchWarned := False;
    { 프롬프트가 응답/대상 출력 앞에 붙어 와도 경계로 처리한다 }
    if JdbPromptLength(line) > 0 then
      HandleJdbPrompt;
    t := JdbStripPrompt(line);
    if Trim(t) = '' then
      Continue;
    { 중단 직후의 소스 표시 줄은 숨긴다 (에디터에 이미 표시됨) }
    if (JdbExpectSourceLine > 0) and (JdbSourceLineNo(t) = JdbExpectSourceLine) then
    begin
      JdbExpectSourceLine := 0;
      Continue;
    end;
    JdbExpectSourceLine := 0;
    { 중단점 설정/연기/해제/실패 응답 }
    if JdbBreakpointState(t, target, kind) then
    begin
      for i := 0 to High(Breakpoints) do
        if Breakpoints[i].Spec = target then
        begin
          if kind = 1 then
            Breakpoints[i].BpNo := 1
          else if kind = 3 then
            Breakpoints[i].BpNo := -2;  { 이번 세션에서 재시도 안 함 }
          Break;
        end;
      if kind = 3 then
        AddOut('jdb 오류: ' + t, 3)
      else
        AddOut(t, 1);
      Continue;
    end;
    if t = 'It will be set after the class is loaded.' then
    begin
      AddOut(t, 1);
      Continue;
    end;
    if Pos('Initializing jdb', t) = 1 then
    begin
      AddOut(t, 1);
      Continue;
    end;
    if (t = 'run ' + JdbMainClass) or
      (Pos('Set uncaught ', t) = 1) or (Pos('Set deferred uncaught ', t) = 1) then
      Continue;                         { 실행 시작 안내 잡음 }
    if Pos('VM Started', t) = 1 then
    begin
      AddOut(t, 1);
      Continue;
    end;
    if (t = 'The application exited') or
      (Pos('The application has been disconnected', t) = 1) then
    begin
      AddOut('대상 종료', 0);
      EndDebugSession('');              { jdb도 함께 종료된다 }
      Continue;
    end;
    if Pos('Exception occurred:', t) = 1 then
    begin
      AddOut(t, 3);
      AddOut('예외로 중단됐습니다. F5(계속)를 누르면 프로그램이 종료됩니다.', 2);
      Continue;                         { 바로 뒤 위치 줄에서 중단 처리 }
    end;
    { where 수집 중: 프레임 줄 파싱 }
    if JdbCollect = 1 then
    begin
      if JdbParseFrame(t, fr) then
      begin
        srcPath := JdbResolveSource(fr.Func, fr.FileName);
        if (srcPath <> '') and (fr.Line > 0) then
          AddOut('  #' + IntToStr(fr.Level) + ' ' + fr.Func + '  (' +
            fr.FileName + ':' + IntToStr(fr.Line) + ')',
            0, NormPath(srcPath), fr.Line, 0)
        else if fr.FileName <> '' then
          AddOut('  #' + IntToStr(fr.Level) + ' ' + fr.Func + '  (' +
            fr.FileName + ':' + IntToStr(fr.Line) + ')', 0)
        else
          AddOut('  #' + IntToStr(fr.Level) + ' ' + fr.Func, 0);
        Continue;
      end;
      if Pos('No frames', t) = 1 then
      begin
        AddOut('  (호출 스택이 없습니다)', 1);
        Continue;
      end;
    end;
    { locals 수집 중 }
    if JdbCollect = 2 then
    begin
      if t = 'Method arguments:' then
      begin
        if not JdbVarsShown then
        begin
          AddOut('[변수]', 0);
          JdbVarsShown := True;
        end;
        AddOut('  (메서드 인자)', 1);
        Continue;
      end;
      if t = 'Local variables:' then
        Continue;
      if Pos('Local variable information not available', t) = 1 then
      begin
        if not JdbVarsShown then
        begin
          AddOut('[변수]', 0);
          JdbVarsShown := True;
        end;
        AddOut('  지역 변수 정보가 없습니다. 디버그 빌드(javac -g)가 필요합니다.', 2);
        Continue;
      end;
      if JdbParseVar(t, v) then
      begin
        if not JdbVarsShown then
        begin
          AddOut('[변수]', 0);
          JdbVarsShown := True;
        end;
        if v.TypeName <> '' then
          AddOut('  ' + v.Name + ' = ' + v.Value + '  (' + v.TypeName + ')', 0)
        else
          AddOut('  ' + v.Name + ' = ' + v.Value, 0);
        Continue;
      end;
    end;
    { 중단 이벤트 }
    if JdbParseStop(t, st) then
    begin
      DbgStopped := True;
      srcPath := JdbResolveSource(st.Func, st.FileName);
      AddOut('중단됨: ' + st.Func + '  ' + st.FileName + ':' +
        IntToStr(st.Line), 0);
      if srcPath <> '' then
      begin
        st.FileName := srcPath;
        ShowStoppedLocation(st);
      end
      else
      begin
        DbgExecPath := '';
        DbgExecLine := 0;
        RefreshDebugMarkers;
        AddOut('(소스 파일을 찾을 수 없어 위치 표시는 생략합니다: ' +
          st.FileName + ')', 1);
      end;
      JdbExpectSourceLine := st.Line;
      SyncBreakpoints;
      AddOut('[호출 스택]', 0);
      JdbVarsShown := False;
      QueueJdbCmd('where', 1);          { 프롬프트 경계마다 하나씩 전송 }
      QueueJdbCmd('locals', 2);
      UpdateStatus;
      Continue;
    end;
    if (Pos('Unable to ', t) = 1) or (Pos('Error:', t) = 1) or
      (Pos('Unrecognized command', t) = 1) or
      (Pos('Exception in thread', t) = 1) then
    begin
      AddOut(t, 3);
      Continue;
    end;
    { 그 외: 대상 프로그램 출력(수집 중이면 jdb 안내로 간주) }
    if JdbCollect <> 0 then
      AddOut(t, 1)
    else
      AddOut(t, 0);
  end;
  ScrollOutToEnd;
  if DebugQueueCount > 0 then
    PostMessageW(hMain, WM_DEBUG_LINES, 0, 0);
end;

procedure DrainDebugLines;
begin
  if DbgDriver = 'pdb' then
    DrainPdbLines
  else if DbgDriver = 'jdb' then
    DrainJdbLines
  else
    DrainGdbLines;
end;

procedure DebugChannelDone(ExitCode: DWORD);
begin
  DrainDebugLines;
  if DbgActive then
  begin
    AddOut('디버거가 종료됐습니다 (종료 코드 ' + IntToStr(Integer(ExitCode)) + ').', 2);
    EndDebugSession('');
  end;
end;

{ 디버거 응답이 오래 없을 때 상황을 알린다. 중단 상태로 사용자 입력을
  기다리는 경우는 정상이므로 제외하고, 실행/수집/시작 대기와 구분한다. }
procedure DebugWatchdogTick;
begin
  if (not DbgActive) or DbgWatchWarned then Exit;
  if DbgStopped and (not PdbAwaitingPrompt) and (Length(PdbCmdQueue) = 0) and
    (not JdbAwaitingPrompt) and (Length(JdbCmdQueue) = 0) then
    Exit;                              { 중단점에서 사용자 조작 대기 중 }
  if GetTickCount64 - DbgLastTick < DBG_WATCH_MS then Exit;
  DbgWatchWarned := True;
  if (DbgDriver = 'pdb') and (not PdbReady) then
    AddOut('pdb 첫 프롬프트가 10초째 오지 않습니다. Python 실행 파일 경로와 ' +
      '대상 파일 경로를 확인하세요. Shift+F5로 중지할 수 있습니다.', 2)
  else if (DbgDriver = 'jdb') and (not JdbReady) then
    AddOut('jdb 첫 프롬프트가 10초째 오지 않습니다. JDK의 jdb.exe 경로와 ' +
      '메인 클래스명을 확인하세요. Shift+F5로 중지할 수 있습니다.', 2)
  else if (PdbCollect <> 0) or (JdbCollect <> 0) then
    AddOut('호출 스택/변수 수집 응답이 10초째 오지 않습니다. ' +
      'Shift+F5로 중지할 수 있습니다.', 2)
  else
    AddOut('디버거 응답이 10초째 없습니다. 대상이 오래 실행 중일 수도 있고, ' +
      '입력을 기다리고 있을 수도 있습니다. Shift+F5로 중지할 수 있습니다.', 2);
  ScrollOutToEnd;
end;

{ ---------------------------------------------------------------- 정보 창 / DLL·OCX 도구 }

function BuildInfoText: UnicodeString;
var
  i: Integer;
  t, line, buf2: UnicodeString;
  buf: array[0..1023] of WideChar;
begin
  t := APP_NAME + ' ' + APP_VERSION + '   (빌드 ' + BuildDateStr + ')' + #10;
  t := t + '개발 도구: ' + CompilerStr + #10 + #10;
  t := t + '[에디터]' + #10;
  if hSciDll <> 0 then
  begin
    GetModuleFileNameW(hSciDll, @buf[0], Length(buf));
    t := t + '  Scintilla: ' + UnicodeString(PWideChar(@buf[0])) + #10;
  end;
  if hLexDll <> 0 then
  begin
    GetModuleFileNameW(hLexDll, @buf[0], Length(buf));
    t := t + '  Lexilla  : ' + UnicodeString(PWideChar(@buf[0])) + #10;
  end
  else if Assigned(CreateLexerFn) then
    t := t + '  Lexilla  : (Scintilla DLL 에 내장)' + #10
  else
    t := t + '  Lexilla  : 없음 (구문 강조가 제한될 수 있습니다)' + #10;
  t := t + #10 + '[컴파일러 프로필]  ' + IntToStr(Length(Profiles)) + '개   (● 찾음  ○ 찾지 못함)' + #10;
  for i := 0 to High(Profiles) do
  begin
    if Profiles[i].ExePath <> '' then line := '  ● ' else line := '  ○ ';
    line := line + Profiles[i].Name;
    if Profiles[i].CodeGen <> '' then line := line + '   [폼]';
    t := t + line + #10;
    if Profiles[i].ExePath <> '' then
      t := t + '       ' + Profiles[i].ExePath + #10
    else
      t := t + '       (찾지 못함 - 도구 > 컴파일러 경로 지정)' + #10;
  end;
  t := t + #10 + '[폼 디자이너]' + #10 +
    '  컴포넌트 ' + IntToStr(Ord(High(TCompKind)) + 1) + '종 (언어별 지원 범위는 README 참고)' + #10 +
    '  DLL/OCX/.NET 컨트롤은 Custom 컴포넌트로 추가합니다.' + #10;
  t := t + #10 + '[설정 파일]' + #10 + '  ' + SettingsPath + #10;
  buf2 := AppDir + 'profiles';
  t := t + '  ' + buf2 + #10;
  Result := t;
end;

{ 출력창에 결과를 보여 주는 보조 프로그램 실행 (PowerShell 등) }
procedure RunUtility(const Title, CmdLine: UnicodeString);
begin
  if BuildBusy then
  begin
    Msg('이미 작업이 진행 중입니다.');
    Exit;
  end;
  BuildProf := -1;
  PendingRun := False;
  UtilMode := True;
  BuildErrs := 0;
  BuildWarns := 0;
  ClearOut;
  AddOut('> ' + Title, 0);
  BuildStartTick := GetTickCount64;
  StartCapture(hMain, CmdLine, AppDir);
end;

function PsQuote(const S: UnicodeString): UnicodeString;
begin
  Result := '''' + StringReplace(S, '''', '''''', [rfReplaceAll]) + '''';
end;

function PsCommand(const Script: UnicodeString): UnicodeString;
begin
  Result := 'powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "' + Script + '"';
end;

function PickBinary(const Title: UnicodeString; out P: UnicodeString): Boolean;
var
  flt: UnicodeString;
begin
  flt := Title + ' (*.dll;*.ocx;*.exe)' + #0 + '*.dll;*.ocx;*.exe' + #0 + '모든 파일 (*.*)' + #0 + '*.*' + #0 + #0;
  Result := PickFile(False, flt, '', '', P);
end;

{ OCX/DLL 등록 (regsvr32, 관리자 권한 요청) }
procedure DoRegsvr;
var
  p: UnicodeString;
begin
  if not PickBinary('등록할 OCX/DLL', p) then Exit;
  ShellExecuteW(hMain, 'runas', 'regsvr32.exe', PWideChar('"' + p + '"'), nil, SW_SHOWNORMAL);
  AddOut('regsvr32 실행: ' + p + '  (관리자 권한 확인 창에서 허용해야 등록됩니다)', 0);
  AddOut('등록 후 [도구 > OCX/DLL 컨트롤 정보 조회]로 CLSID/ProgID 를 확인하세요.', 1);
end;

{ 등록된 COM 컨트롤의 CLSID / ProgID 조회 }
procedure DoOcxInfo;
var
  p, script: UnicodeString;
begin
  if not PickBinary('조회할 OCX/DLL', p) then Exit;
  script := '$n=' + PsQuote(NameOf(p)) + '; foreach($root in ''HKLM:\SOFTWARE\Classes\CLSID'',''HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID'')' +
    '{ if(Test-Path $root){ Get-ChildItem $root | ForEach-Object { $k=$_; $q=$k.OpenSubKey(''InprocServer32''); ' +
    'if($q){ $v=[string]$q.GetValue(''''); if($v -like (''*''+$n)){ $prog=''''; $pk=$k.OpenSubKey(''ProgID''); ' +
    'if($pk){ $prog=[string]$pk.GetValue('''') }; (''{0}  ProgID={1}  Name={2}  Path={3}'' -f $k.PSChildName,$prog,[string]$k.GetValue(''''),$v) } } } } }; ' +
    '''(조회 끝: 결과가 없으면 아직 등록되지 않은 OCX 입니다)''';
  RunUtility('OCX/DLL 컨트롤 정보 조회: ' + p, PsCommand(script));
end;

{ .NET 어셈블리에서 System.Windows.Forms.Control 파생 형식 찾기 }
procedure DoNetTypes;
var
  p, script: UnicodeString;
begin
  if not PickBinary('.NET 어셈블리', p) then Exit;
  script := 'Add-Type -AssemblyName System.Windows.Forms; $a=[Reflection.Assembly]::LoadFrom(' + PsQuote(p) + '); ' +
    'try { $t=$a.GetTypes() } catch [Reflection.ReflectionTypeLoadException] { $t=$_.Exception.Types | Where-Object { $_ } }; ' +
    '$t | Where-Object { $_.IsPublic -and -not $_.IsAbstract -and $_.IsSubclassOf([System.Windows.Forms.Control]) } | ' +
    'ForEach-Object { $_.FullName }; ''(끝: 위 이름을 Custom 컴포넌트의 Class 에, 어셈블리 경로를 Library 에 입력하세요)''';
  RunUtility('.NET 컨트롤 형식 찾기: ' + p, PsCommand(script));
end;

{ ---------------------------------------------------------------- 레이아웃 }

procedure DoLayout;
var
  rc, sr: TRect;
  W, H, toolH, tabH, splitH, statH, avail, sciTop, sciH, outTop: Integer;
  parts: array[0..2] of Integer;
  x: Integer;
begin
  if hStatus = 0 then Exit;
  GetClientRect(hMain, rc);
  W := rc.Right;
  H := rc.Bottom;
  SendMessageW(hStatus, WM_SIZE, 0, 0);
  GetWindowRect(hStatus, sr);
  statH := sr.Bottom - sr.Top;
  parts[0] := W - S(330);
  if parts[0] < S(100) then parts[0] := S(100);
  parts[1] := W - S(200);
  if parts[1] < parts[0] + S(60) then parts[1] := parts[0] + S(60);
  parts[2] := -1;
  SendMessageW(hStatus, SB_SETPARTS, 3, LPARAM(@parts[0]));

  toolH := S(34);
  tabH := S(26);
  splitH := S(5);
  avail := H - toolH - tabH - statH;
  if OutH > avail - S(80) then OutH := avail - S(80);
  if OutH < S(40) then OutH := S(40);

  x := S(8);
  MoveWindow(hLabel, x, S(6), S(70), S(22), True);
  MoveWindow(hCombo, x + S(72), S(4), S(210), S(260), True);
  MoveWindow(hBtnBuild, x + S(296), S(4), S(96), S(26), True);
  MoveWindow(hBtnRun, x + S(398), S(4), S(110), S(26), True);
  MoveWindow(hBtnStop, x + S(514), S(4), S(60), S(26), True);

  MoveWindow(hTab, 0, toolH, W, tabH, True);
  sciTop := toolH + tabH;
  sciH := avail - OutH - splitH;
  if sciH < S(40) then sciH := S(40);
  MoveWindow(hSci, 0, sciTop, W, sciH, True);
  LayoutDesigner(0, sciTop, W, sciH);
  outTop := sciTop + sciH + splitH;
  MoveWindow(hOut, 0, outTop, W, OutH, True);
end;

function SplitterRect: TRect;
var
  rc, sr: TRect;
  statH: Integer;
begin
  GetClientRect(hMain, rc);
  GetWindowRect(hStatus, sr);
  statH := sr.Bottom - sr.Top;
  Result.Left := 0;
  Result.Right := rc.Right;
  Result.Bottom := rc.Bottom - statH - OutH;
  Result.Top := Result.Bottom - S(5);
end;

{ ---------------------------------------------------------------- 자동 들여쓰기 }

procedure AutoIndent(Ch: Integer);
var
  eol, ln, ind: LRESULT;
begin
  eol := Sci(hSci, SCI_GETEOLMODE);
  if not (((eol <> SC_EOL_CR) and (Ch = 10)) or ((eol = SC_EOL_CR) and (Ch = 13))) then Exit;
  ln := Sci(hSci, SCI_LINEFROMPOSITION, Sci(hSci, SCI_GETCURRENTPOS));
  if ln < 1 then Exit;
  ind := Sci(hSci, SCI_GETLINEINDENTATION, ln - 1);
  if ind > 0 then
  begin
    Sci(hSci, SCI_SETLINEINDENTATION, ln, ind);
    Sci(hSci, SCI_GOTOPOS, Sci(hSci, SCI_GETLINEINDENTPOSITION, ln));
  end;
end;

{ ---------------------------------------------------------------- 자동완성 }

procedure InvalidateCompCache;
begin
  CompCacheDoc := nil;
  CompCachePath := '';
  CompCacheProf := -1;
  CompCacheTick := 0;
  CompCacheDocLen := -1;
  CompCacheFormSig := '';
  SetLength(CompCacheWords, 0);
  SigCacheDoc := nil;
  SigCachePath := '';
  SigCacheProf := -1;
  SigCacheTick := 0;
  SigCacheDocLen := -1;
  SetLength(SigCache, 0);
  HideCallTip;
end;

function CompAllowHyphen(ProfIdx: Integer): Boolean;
begin
  Result := (ProfIdx >= 0) and (ProfIdx <= High(Profiles)) and
    (UnicodeCompareText(UnicodeString(Profiles[ProfIdx].Lexer), 'COBOL') = 0);
end;

{ 문자열/주석 안에서는 팝업을 띄우지 않는다 (프로필 Style 규칙으로 판정) }
function CompStyleSuppressed(ProfIdx: Integer; Pos: LRESULT): Boolean;
var
  st: LRESULT;
  i: Integer;
begin
  Result := False;
  if (Pos <= 0) or (ProfIdx < 0) or (ProfIdx > High(Profiles)) then Exit;
  st := Sci(hSci, SCI_GETSTYLEAT, Pos - 1);
  for i := 0 to High(Profiles[ProfIdx].Styles) do
    if (Profiles[ProfIdx].Styles[i].Style = st) and
      (Profiles[ProfIdx].Styles[i].Kind in [KIND_COMMENT, KIND_STRING]) then
      Exit(True);
end;

{ 캐럿 앞의 입력 중인 단어(접두사)와 단어 전체를 구한다 }
function CompCurrentWord(AllowHyphen: Boolean;
  out Prefix, FullWord: UnicodeString; out CaretPos: LRESULT): Boolean;
var
  st, en, i: LRESULT;
  c: WideChar;
begin
  Result := False;
  Prefix := '';
  FullWord := '';
  CaretPos := Sci(hSci, SCI_GETCURRENTPOS);
  if Sci(hSci, SCI_GETSELECTIONSTART) <> Sci(hSci, SCI_GETSELECTIONEND) then Exit;
  st := CaretPos;
  while (st > 0) and (CaretPos - st < 64) do
  begin
    c := WideChar(Sci(hSci, SCI_GETCHARAT, st - 1) and $FF);
    if not CompIsIdentPart(c, AllowHyphen) then Break;
    Dec(st);
  end;
  if st = CaretPos then
  begin
    { 접두사가 없어도 수동 호출(Ctrl+Space)은 가능하게 빈 접두사로 성공 처리 }
    Result := True;
    Exit;
  end;
  c := WideChar(Sci(hSci, SCI_GETCHARAT, st) and $FF);
  if not CompIsIdentStart(c) then Exit;
  if st > 0 then
  begin
    c := WideChar(Sci(hSci, SCI_GETCHARAT, st - 1) and $FF);
    if (c >= '0') and (c <= '9') then Exit;   { 숫자 뒤에 붙은 글자는 식별자가 아님 }
  end;
  for i := st to CaretPos - 1 do
    Prefix := Prefix + WideChar(Sci(hSci, SCI_GETCHARAT, i) and $FF);
  en := CaretPos;
  while en - st < 64 do
  begin
    c := WideChar(Sci(hSci, SCI_GETCHARAT, en) and $FF);
    if not CompIsIdentPart(c, AllowHyphen) then Break;
    Inc(en);
  end;
  FullWord := Prefix;
  for i := CaretPos to en - 1 do
    FullWord := FullWord + WideChar(Sci(hSci, SCI_GETCHARAT, i) and $FF);
  Result := True;
end;

{ 현재 소스에 대응하는 폼 문서가 열려 있으면 컴포넌트/핸들러 이름을 후보로 모은다 }
procedure CompFormWords(out Words: TCompWords; out Sig: UnicodeString);
var
  i, j, k, n: Integer;
  f: TFormModel;
  h: UnicodeString;
  evs: TWideArray;
  procedure AddW(const W: UnicodeString);
  begin
    if W = '' then Exit;
    if n >= Length(Words) then SetLength(Words, Length(Words) * 2 + 16);
    Words[n] := W;
    Inc(n);
    Sig := Sig + W + #1;
  end;
begin
  SetLength(Words, 0);
  Sig := '';
  n := 0;
  if (Cur < 0) or (Cur > High(Docs)) or (Docs[Cur].Path = '') then Exit;
  for i := 0 to High(Docs) do
    if (Docs[i].Kind = 1) and (Docs[i].Form <> nil) and
      (UnicodeCompareText(Docs[i].CodePath, Docs[Cur].Path) = 0) then
    begin
      f := Docs[i].Form;
      AddW(f.Name);
      evs := FormEventNames;
      for k := 0 to High(evs) do
        AddW(EventHandlerOf(f.FormEvents, evs[k]));
      for j := 0 to High(f.Comps) do
      begin
        AddW(f.Comps[j].Name);
        { Win32 백엔드 생성 코드는 핸들 변수 h<이름> 을 쓴다 }
        if (f.Backend = GEN_FPC) or (f.Backend = GEN_FB) or
          (f.Backend = GEN_C) or (f.Backend = GEN_F90) then
          AddW('h' + f.Comps[j].Name);
        h := f.Comps[j].Handler;
        if (h = '') and KindHasEvent(f.Comps[j].Kind) then
          h := f.Comps[j].Name + KindEventSuffix(f.Comps[j].Kind);
        AddW(h);
        evs := EventsForKind(f.Comps[j].Kind);
        for k := 0 to High(evs) do
          AddW(CompEventHandler(f.Comps[j], evs[k]));
      end;
      Break;
    end;
  SetLength(Words, n);
  CompSortUnique(Words);
end;

{ 후보 캐시 갱신: 문서/프로필/폼이 바뀌었거나 일정 시간이 지났거나
  문서 길이가 크게 바뀌었을 때만 다시 스캔한다 }
procedure EnsureCompCache(AllowHyphen: Boolean;
  const FormWords: TCompWords; const FormSig: UnicodeString);
var
  prof, i: Integer;
  docLen, got: LRESULT;
  buf: RawByteString;
  words: TCompWords;
begin
  prof := Docs[Cur].Prof;
  docLen := Sci(hSci, SCI_GETLENGTH);
  if (CompCacheDoc = Docs[Cur].SciDoc) and (CompCacheProf = prof) and
    (UnicodeCompareText(CompCachePath, Docs[Cur].Path) = 0) and
    (CompCacheFormSig = FormSig) and
    (Abs(docLen - CompCacheDocLen) <= 128) and
    (GetTickCount64 - CompCacheTick < COMP_CACHE_MS) then
    Exit;
  SetLength(words, 0);
  if (prof >= 0) and (prof <= High(Profiles)) then
    for i := 0 to 3 do
      if Profiles[prof].Keywords[i] <> '' then
        words := CompMergeUnique(words,
          CompSplitWords(UnicodeString(Profiles[prof].Keywords[i]), AllowHyphen));
  { 폼 이름 표기를 키워드보다 우선 }
  words := CompMergeUnique(FormWords, words);
  if docLen <= COMP_MAX_SCAN_BYTES then
  begin
    SetLength(buf, docLen + 1);
    got := Sci(hSci, SCI_GETTEXT, docLen + 1, LPARAM(PAnsiChar(buf)));
    SetLength(buf, got);
    words := CompMergeUnique(words, CompExtractIdentifiers(buf, AllowHyphen));
  end;
  CompCacheWords := words;
  CompCacheDoc := Docs[Cur].SciDoc;
  CompCachePath := Docs[Cur].Path;
  CompCacheProf := prof;
  CompCacheTick := GetTickCount64;
  CompCacheDocLen := Integer(docLen);
  CompCacheFormSig := FormSig;
end;

{ ---------------------------------------------------------------- 파라미터 힌트 }

{ 프로필 렉서/코드 생성기에서 시그니처 파싱용 언어를 유도한다 }
function CompLanguage(ProfIdx: Integer): Integer;
var
  lex, gen: UnicodeString;
begin
  Result := COMP_LANG_GENERIC;
  if (ProfIdx < 0) or (ProfIdx > High(Profiles)) then Exit;
  lex := UnicodeString(Profiles[ProfIdx].Lexer);
  gen := Profiles[ProfIdx].CodeGen;
  if UnicodeCompareText(lex, 'pascal') = 0 then
    Result := COMP_LANG_PASCAL
  else if UnicodeCompareText(lex, 'python') = 0 then
    Result := COMP_LANG_PYTHON
  else if UnicodeCompareText(lex, 'vb') = 0 then
    Result := COMP_LANG_VB
  else if UnicodeCompareText(lex, 'freebasic') = 0 then
    Result := COMP_LANG_BASIC
  else if UnicodeCompareText(lex, 'fortran') = 0 then
    Result := COMP_LANG_FORTRAN
  else if UnicodeCompareText(lex, 'COBOL') = 0 then
    Result := COMP_LANG_COBOL
  else if UnicodeCompareText(lex, 'cpp') = 0 then
  begin
    if UnicodeCompareText(gen, 'java-swing') = 0 then
      Result := COMP_LANG_JAVA
    else if UnicodeCompareText(gen, 'cs-winforms') = 0 then
      Result := COMP_LANG_CSHARP
    else
      Result := COMP_LANG_C;
  end;
end;

procedure HideCallTip;
begin
  if (hSci <> 0) and (Sci(hSci, SCI_CALLTIPACTIVE) <> 0) then
    Sci(hSci, SCI_CALLTIPCANCEL);
  CallTipActive := False;
  CallTipOpenPos := -1;
  CallTipText := '';
  CallTipParam := -1;
end;

{ 현재 문서 정의 시그니처 캐시 갱신 (자동완성 후보 캐시와 같은 기준) }
procedure EnsureSigCache(Force: Boolean);
var
  prof: Integer;
  docLen, got: LRESULT;
  buf: RawByteString;
begin
  prof := Docs[Cur].Prof;
  docLen := Sci(hSci, SCI_GETLENGTH);
  if (not Force) and (SigCacheDoc = Docs[Cur].SciDoc) and
    (SigCacheProf = prof) and
    (UnicodeCompareText(SigCachePath, Docs[Cur].Path) = 0) and
    (Abs(docLen - SigCacheDocLen) <= 128) and
    (GetTickCount64 - SigCacheTick < COMP_CACHE_MS) then
    Exit;
  SetLength(SigCache, 0);
  if docLen <= COMP_MAX_SCAN_BYTES then
  begin
    SetLength(buf, docLen + 1);
    got := Sci(hSci, SCI_GETTEXT, docLen + 1, LPARAM(PAnsiChar(buf)));
    SetLength(buf, got);
    SigCache := CompParseSignatures(buf, CompLanguage(prof));
  end;
  SigCacheDoc := Docs[Cur].SciDoc;
  SigCachePath := Docs[Cur].Path;
  SigCacheProf := prof;
  SigCacheTick := GetTickCount64;
  SigCacheDocLen := Integer(docLen);
end;

{ 에디터 텍스트 구간을 바이트 문자열로 읽는다 }
function EditorTextRange(StartPos, EndPos: LRESULT): RawByteString;
type
  TTextRangeFull = record
    CpMin, CpMax: PtrInt;
    Text: PAnsiChar;
  end;
var
  tr: TTextRangeFull;
  got: LRESULT;
begin
  Result := '';
  if EndPos <= StartPos then Exit;
  SetLength(Result, EndPos - StartPos + 1);
  tr.CpMin := StartPos;
  tr.CpMax := EndPos;
  tr.Text := PAnsiChar(Result);
  got := Sci(hSci, SCI_GETTEXTRANGEFULL, 0, LPARAM(@tr));
  if (got >= 0) and (got < EndPos - StartPos) then
    SetLength(Result, got)
  else
    SetLength(Result, EndPos - StartPos);
end;

{ 캐럿 위치의 함수 호출에 맞춰 콜팁을 띄우거나 현재 파라미터 강조를 옮긴다.
  문서 정의가 내장 표보다 우선한다 }
procedure UpdateCallTip;
const
  CALLTIP_SCAN_BYTES = 20000;   { 캐럿 앞에서 거슬러 볼 최대 바이트 }
var
  prof, lang, paramIndex, openOffset, hlStart, hlEnd: Integer;
  caretPos, startPos, openPos: LRESULT;
  snippet: RawByteString;
  funcName: UnicodeString;
  sig: TCompSignature;
  found: Boolean;
begin
  if Switching or (Cur < 0) or (Cur > High(Docs)) or (Docs[Cur].Kind <> 0) or
    not ParamHintEnabled or (GetFocus <> hSci) then
  begin
    HideCallTip;
    Exit;
  end;
  if Sci(hSci, SCI_GETSELECTIONSTART) <> Sci(hSci, SCI_GETSELECTIONEND) then
  begin
    HideCallTip;
    Exit;
  end;
  prof := Docs[Cur].Prof;
  lang := CompLanguage(prof);
  caretPos := Sci(hSci, SCI_GETCURRENTPOS);
  startPos := caretPos - CALLTIP_SCAN_BYTES;
  if startPos < 0 then startPos := 0;
  snippet := EditorTextRange(startPos, caretPos);
  if not CompCallContext(snippet, lang, funcName, paramIndex, openOffset) then
  begin
    HideCallTip;
    Exit;
  end;
  EnsureSigCache(False);
  found := CompFindSignature(SigCache, funcName, paramIndex, sig);
  if (not found) and (GetTickCount64 - SigForceTick >= COMP_CACHE_MS) then
  begin
    { 방금 정의를 입력했을 수 있으니 강제 갱신해 다시 찾는다 (1초에 한 번까지) }
    SigForceTick := GetTickCount64;
    EnsureSigCache(True);
    found := CompFindSignature(SigCache, funcName, paramIndex, sig);
  end;
  if not found then
  begin
    if BuiltinSigLang <> lang then
    begin
      BuiltinSigCache := CompBuiltinSignatures(lang);
      BuiltinSigLang := lang;
    end;
    found := CompFindSignature(BuiltinSigCache, funcName, paramIndex, sig);
  end;
  if not found then
  begin
    HideCallTip;
    Exit;
  end;
  openPos := startPos + openOffset;
  if not CompSignatureParamRange(sig, paramIndex, hlStart, hlEnd) then
  begin
    hlStart := 0;
    hlEnd := 0;
  end;
  if CallTipActive and (Sci(hSci, SCI_CALLTIPACTIVE) <> 0) and
    (CallTipOpenPos = openPos) and (CallTipText = sig.Text) then
  begin
    { 같은 호출이면 강조만 옮긴다 }
    if CallTipParam <> paramIndex then
      Sci(hSci, SCI_CALLTIPSETHLT, hlStart, hlEnd);
    CallTipParam := paramIndex;
    Exit;
  end;
  { 자동완성 팝업과 겹치지 않게 먼저 닫는다 }
  Sci(hSci, SCI_AUTOCCANCEL);
  Sci(hSci, SCI_CALLTIPSETBACK, RGBc(255, 255, 225));
  Sci(hSci, SCI_CALLTIPSETFORE, RGBc(0, 0, 0));
  Sci(hSci, SCI_CALLTIPSETFOREHLT, RGBc(0, 0, 200));
  SendStr(hSci, SCI_CALLTIPSHOW, openPos, UTF8Encode(sig.Text));
  Sci(hSci, SCI_CALLTIPSETHLT, hlStart, hlEnd);
  CallTipActive := True;
  CallTipOpenPos := openPos;
  CallTipText := sig.Text;
  CallTipParam := paramIndex;
end;

procedure ToggleParamHint;
begin
  ParamHintEnabled := not ParamHintEnabled;
  Settings.SetInt('Editor', 'ParamHint', Ord(ParamHintEnabled));
  SaveSettings;
  if not ParamHintEnabled then
    HideCallTip;
end;

procedure ShowAutoComplete(Manual: Boolean);
var
  prof: Integer;
  allowHyphen: Boolean;
  prefix, fullWord, formSig: UnicodeString;
  caretPos: LRESULT;
  formWords, cand: TCompWords;
  stops: AnsiString;
begin
  if Switching or (Cur < 0) or (Cur > High(Docs)) or (Docs[Cur].Kind <> 0) then Exit;
  if GetFocus <> hSci then
    if Manual then SetFocus(hSci) else Exit;
  if (not Manual) and (not AutoCompleteEnabled) then Exit;
  if (not Manual) and (Sci(hSci, SCI_AUTOCACTIVE) <> 0) then
    Exit;   { 팝업이 떠 있으면 Scintilla가 입력에 맞춰 선택을 좁힌다 }
  prof := Docs[Cur].Prof;
  allowHyphen := CompAllowHyphen(prof);
  if not CompCurrentWord(allowHyphen, prefix, fullWord, caretPos) then Exit;
  if (not Manual) and (Length(prefix) < 2) then Exit;
  if CompStyleSuppressed(prof, caretPos) then
  begin
    Sci(hSci, SCI_AUTOCCANCEL);
    Exit;
  end;
  CompFormWords(formWords, formSig);
  EnsureCompCache(allowHyphen, formWords, formSig);
  if fullWord = '' then fullWord := prefix;
  cand := CompFilter(CompCacheWords, prefix, fullWord, COMP_MAX_CANDIDATES);
  if Length(cand) = 0 then
  begin
    Sci(hSci, SCI_AUTOCCANCEL);
    Exit;
  end;
  Sci(hSci, SCI_AUTOCSETSEPARATOR, Ord(' '));
  Sci(hSci, SCI_AUTOCSETCANCELATSTART, 1);
  Sci(hSci, SCI_AUTOCSETCHOOSESINGLE, 0);
  Sci(hSci, SCI_AUTOCSETIGNORECASE, 1);
  Sci(hSci, SCI_AUTOCSETAUTOHIDE, 1);
  Sci(hSci, SCI_AUTOCSETMAXWIDTH, 40);
  Sci(hSci, SCI_AUTOCSETMAXHEIGHT, 12);
  Sci(hSci, SCI_AUTOCSETDROPRESTOFWORD, 1);
  SendStr(hSci, SCI_AUTOCSETFILLUPS, 0, '');
  stops := ' .,;:()[]{}<>+*/%=!&|^~?@#$"''`\';
  if not allowHyphen then stops := stops + '-';
  SendStr(hSci, SCI_AUTOCSTOPS, 0, stops);
  HideCallTip;   { 자동완성 팝업과 콜팁이 겹치지 않게 }
  SendStr(hSci, SCI_AUTOCSHOW, Length(prefix), CompJoin(cand));
end;

procedure ToggleAutoComplete;
begin
  AutoCompleteEnabled := not AutoCompleteEnabled;
  Settings.SetInt('Editor', 'AutoComplete', Ord(AutoCompleteEnabled));
  SaveSettings;
  if not AutoCompleteEnabled then
    Sci(hSci, SCI_AUTOCCANCEL);
end;

procedure EditorCharAdded(Ch: Integer);
begin
  AutoIndent(Ch);
  if Ch = Ord('(') then
  begin
    { 자동완성 확정 뒤 '('를 입력하면 파라미터 힌트가 이어서 뜬다 }
    Sci(hSci, SCI_AUTOCCANCEL);
    UpdateCallTip;
    Exit;
  end;
  if (Ch = Ord(',')) or (Ch = Ord(')')) then
  begin
    { 쉼표는 다음 파라미터 강조, 닫는 괄호는 바깥 호출로 복귀/종료 }
    UpdateCallTip;
    Exit;
  end;
  if ((Ch >= Ord('A')) and (Ch <= Ord('Z'))) or
    ((Ch >= Ord('a')) and (Ch <= Ord('z'))) or
    ((Ch >= Ord('0')) and (Ch <= Ord('9'))) or (Ch = Ord('_')) or
    ((Ch = Ord('-')) and (Cur >= 0) and (Cur <= High(Docs)) and
     CompAllowHyphen(Docs[Cur].Prof)) then
    ShowAutoComplete(False);
end;

{ ---------------------------------------------------------------- 찾기/바꾸기/북마크 }

function WindowTextOf(h: HWND): UnicodeString;
var
  n: Integer;
begin
  Result := '';
  if h = 0 then Exit;
  n := GetWindowTextLengthW(h);
  if n <= 0 then Exit;
  SetLength(Result, n);
  GetWindowTextW(h, PWideChar(Result), n + 1);
end;

function EditorReadyForFind(ShowMsg: Boolean): Boolean;
begin
  Result := False;
  if (Cur < 0) or (Cur > High(Docs)) or (hSci = 0) then Exit;
  if Docs[Cur].Kind = 1 then
  begin
    if ShowMsg then
      Msg('폼 디자이너에서는 찾을 수 없습니다. F12로 소스 화면으로 전환하세요.');
    Exit;
  end;
  Result := True;
end;

{ 찾기 결과 안내: 상태줄과 대화상자 상태 표시를 함께 갱신한다 }
procedure SetFindStatus(const T: UnicodeString);
begin
  SetStatus(0, '  ' + T);
  if hFindStatus <> 0 then
    SetWindowTextW(hFindStatus, PWideChar(T));
end;

procedure SaveFindHistory;
var
  i: Integer;
begin
  for i := 0 to FIND_HISTORY_MAX - 1 do
  begin
    if i <= High(FindHistory) then
      Settings.SetValue('Find', 'Find' + IntToStr(i), FindHistory[i])
    else
      Settings.SetValue('Find', 'Find' + IntToStr(i), '');
    if i <= High(ReplaceHistory) then
      Settings.SetValue('Find', 'Replace' + IntToStr(i), ReplaceHistory[i])
    else
      Settings.SetValue('Find', 'Replace' + IntToStr(i), '');
  end;
  SaveSettings;
end;

procedure LoadFindHistory;
var
  i: Integer;
  s: UnicodeString;
begin
  SetLength(FindHistory, 0);
  SetLength(ReplaceHistory, 0);
  { 저장된 순서(최근 것이 앞)를 유지하려고 뒤에서부터 넣는다 }
  for i := FIND_HISTORY_MAX - 1 downto 0 do
  begin
    s := Settings.Get('Find', 'Find' + IntToStr(i), '');
    if s <> '' then FindHistoryAdd(FindHistory, s);
    s := Settings.Get('Find', 'Replace' + IntToStr(i), '');
    if s <> '' then FindHistoryAdd(ReplaceHistory, s);
  end;
  if Length(FindHistory) > 0 then LastFindText := FindHistory[0];
  if Length(ReplaceHistory) > 0 then LastReplaceText := ReplaceHistory[0];
end;

procedure FillHistoryCombo(hCombo: HWND; const History: TFindHistory;
  const CurrentText: UnicodeString);
var
  i: Integer;
begin
  if hCombo = 0 then Exit;
  SendMessageW(hCombo, CB_RESETCONTENT, 0, 0);
  for i := 0 to High(History) do
    SendMessageW(hCombo, CB_ADDSTRING, 0, LPARAM(PWideChar(History[i])));
  SetWindowTextW(hCombo, PWideChar(CurrentText));
end;

{ 포커스가 창 자체나 그 자식(콤보박스의 편집 부분 등)에 있는지.
  콤보박스는 포커스가 편집 자식 창으로 가므로 GetFocus 와 콤보 핸들을
  직접 비교하면 입력 중인데도 포커스가 없는 것으로 판단한다 }
function FocusInWindow(h: HWND): Boolean;
var
  f: HWND;
begin
  Result := False;
  if h = 0 then Exit;
  f := GetFocus;
  Result := (f = h) or ((f <> 0) and Boolean(IsChild(h, f)));
end;

{ 마지막 찾기/바꾸기 문자열을 기록에 남기고 ide.ini 에 저장한다 }
procedure RecordFindTexts;
var
  changed: Boolean;
begin
  changed := False;
  if (LastFindText <> '') and
    ((Length(FindHistory) = 0) or (FindHistory[0] <> LastFindText)) then
  begin
    FindHistoryAdd(FindHistory, LastFindText);
    changed := True;
  end;
  if (LastReplaceText <> '') and
    ((Length(ReplaceHistory) = 0) or (ReplaceHistory[0] <> LastReplaceText)) then
  begin
    FindHistoryAdd(ReplaceHistory, LastReplaceText);
    changed := True;
  end;
  if not changed then Exit;
  SaveFindHistory;
  { 입력 중인 콤보를 다시 채우면 편집 위치가 튀므로, 포커스가 없을 때만 갱신 }
  if (hFindCombo <> 0) and not FocusInWindow(hFindCombo) then
    FillHistoryCombo(hFindCombo, FindHistory, LastFindText);
  if (hReplCombo <> 0) and not FocusInWindow(hReplCombo) then
    FillHistoryCombo(hReplCombo, ReplaceHistory, LastReplaceText);
end;

{ 대화상자가 열려 있으면 현재 입력/옵션을 마지막 상태로 읽어 온다 }
procedure ReadFindState;
begin
  if hFindDlg = 0 then Exit;
  LastFindText := WindowTextOf(hFindCombo);
  LastReplaceText := WindowTextOf(hReplCombo);
  LastFindOpt.MatchCase :=
    SendMessageW(hFindCase, BM_GETCHECK, 0, 0) = BST_CHECKED;
  LastFindOpt.WholeWord :=
    SendMessageW(hFindWord, BM_GETCHECK, 0, 0) = BST_CHECKED;
  LastFindOpt.Regex :=
    SendMessageW(hFindRegex, BM_GETCHECK, 0, 0) = BST_CHECKED;
end;

function SciFindInRange(const Needle: RawByteString; Flags: Integer;
  TargetStart, TargetEnd: LRESULT; out MatchStart, MatchEnd: LRESULT): Boolean;
begin
  Sci(hSci, SCI_SETSEARCHFLAGS, Flags);
  Sci(hSci, SCI_SETTARGETSTART, TargetStart);
  Sci(hSci, SCI_SETTARGETEND, TargetEnd);
  Result := SendStr(hSci, SCI_SEARCHINTARGET, Length(Needle), Needle) >= 0;
  if Result then
  begin
    MatchStart := Sci(hSci, SCI_GETTARGETSTART);
    MatchEnd := Sci(hSci, SCI_GETTARGETEND);
  end
  else
  begin
    MatchStart := -1;
    MatchEnd := -1;
  end;
end;

{ 정규식 이전 찾기. Scintilla 정규식 검색은 대상 범위를 거꾸로 줘도
  항상 정방향으로 찾아 범위 안 첫 일치를 돌려주므로, 처음부터
  LimitPos 앞까지 정방향으로 훑어 마지막 일치를 고른다.
  IncludeAtLimit 이면 LimitPos 에서의 빈 일치(문서 끝 순환용)도 포함한다 }
function SciFindRegexBackward(const Needle: RawByteString; Flags: Integer;
  LimitPos: LRESULT; IncludeAtLimit: Boolean;
  out MatchStart, MatchEnd: LRESULT): Boolean;
var
  pos, ms, me: LRESULT;
  guard: Integer;
begin
  Result := False;
  MatchStart := -1;
  MatchEnd := -1;
  pos := 0;
  guard := 0;
  while guard < 1000000 do
  begin
    Inc(guard);
    if pos > LimitPos then Break;
    if not SciFindInRange(Needle, Flags, pos, LimitPos, ms, me) then Break;
    if me > LimitPos then Break;
    if (ms < LimitPos) or IncludeAtLimit then
    begin
      MatchStart := ms;
      MatchEnd := me;
      Result := True;
    end;
    if me > ms then
      pos := me
    else
    begin
      { 빈 일치: 다음 문자 위치로 전진해 무한 반복을 막는다 }
      pos := Sci(hSci, SCI_POSITIONAFTER, me);
      if pos <= me then pos := me + 1;
    end;
  end;
end;

procedure SelectMatch(MatchStart, MatchEnd: LRESULT);
begin
  Sci(hSci, SCI_SETSEL, MatchStart, MatchEnd);
  Sci(hSci, SCI_SCROLLCARET);
end;

function DoFind(Forward: Boolean): Boolean;
var
  needle: RawByteString;
  flags, attempt, ts, te: Integer;
  docLen, selStart, selEnd, planStart, planEnd, ms, me: LRESULT;
  found, skipEmpty: Boolean;
begin
  Result := False;
  ReadFindState;
  if not EditorReadyForFind(False) then
  begin
    SetFindStatus('폼 디자이너에서는 찾을 수 없습니다. F12로 소스 화면으로 전환하세요.');
    Exit;
  end;
  if LastFindText = '' then
  begin
    SetFindStatus('찾을 문자열을 입력하세요.');
    Exit;
  end;
  RecordFindTexts;
  needle := WideToBytesCP(LastFindText, Docs[Cur].CodePage);
  if needle = '' then
  begin
    SetFindStatus('찾을 문자열을 현재 문서 인코딩으로 바꿀 수 없습니다.');
    Exit;
  end;
  flags := FindSearchFlags(LastFindOpt);
  docLen := Sci(hSci, SCI_GETLENGTH);
  selStart := Sci(hSci, SCI_GETSELECTIONSTART);
  selEnd := Sci(hSci, SCI_GETSELECTIONEND);
  planStart := selStart;
  planEnd := selEnd;
  { 직전에 찾은 빈 일치(^, x* 등) 위치에 그대로 있으면, 같은 위치를
    다시 찾지 않게 한 문자 뒤부터 찾는다 }
  skipEmpty := Forward and (selStart = selEnd) and
    (LastEmptyFindPos = selStart) and
    (LastEmptyFindDoc = Docs[Cur].SciDoc) and
    (LastEmptyFindText = LastFindText) and
    (LastEmptyFindOpt.MatchCase = LastFindOpt.MatchCase) and
    (LastEmptyFindOpt.WholeWord = LastFindOpt.WholeWord) and
    (LastEmptyFindOpt.Regex = LastFindOpt.Regex);
  if skipEmpty then
  begin
    planEnd := Sci(hSci, SCI_POSITIONAFTER, selEnd);
    if planEnd <= selEnd then planEnd := selEnd + 1;
    if planEnd > docLen then planEnd := docLen;
    planStart := planEnd;
  end;
  for attempt := 0 to 1 do
  begin
    { 문서 끝의 빈 일치를 건너뛸 때는 더 전진할 곳이 없어 바로 순환한다 }
    if (attempt = 0) and skipEmpty and (selEnd >= docLen) then
      Continue;
    if (not Forward) and LastFindOpt.Regex then
    begin
      { 정규식은 역방향 대상 범위가 동작하지 않아 따로 훑는다 }
      if attempt = 0 then
        found := SciFindRegexBackward(needle, flags, selStart, False, ms, me)
      else
        found := SciFindRegexBackward(needle, flags, docLen, True, ms, me);
    end
    else
    begin
      if not FindPlan(Integer(docLen), Integer(planStart), Integer(planEnd),
        Forward, attempt, ts, te) then
        Continue;
      found := SciFindInRange(needle, flags, ts, te, ms, me);
    end;
    if found then
    begin
      if ms = me then
      begin
        LastEmptyFindDoc := Docs[Cur].SciDoc;
        LastEmptyFindPos := ms;
        LastEmptyFindText := LastFindText;
        LastEmptyFindOpt := LastFindOpt;
      end
      else
        LastEmptyFindPos := -1;
      SelectMatch(ms, me);
      if attempt = 1 then
      begin
        if Forward then
          SetFindStatus('문서 처음으로 돌아가 찾음: 줄 ' +
            IntToStr(Sci(hSci, SCI_LINEFROMPOSITION, ms) + 1))
        else
          SetFindStatus('문서 끝으로 돌아가 찾음: 줄 ' +
            IntToStr(Sci(hSci, SCI_LINEFROMPOSITION, ms) + 1));
      end
      else
        SetFindStatus('찾음: 줄 ' +
          IntToStr(Sci(hSci, SCI_LINEFROMPOSITION, ms) + 1));
      Exit(True);
    end;
  end;
  LastEmptyFindPos := -1;
  if LastFindOpt.Regex then
    SetFindStatus('찾을 수 없습니다: ' + LastFindText +
      ' (정규식이 잘못됐을 수도 있습니다)')
  else
    SetFindStatus('찾을 수 없습니다: ' + LastFindText);
  MessageBeep(MB_ICONINFORMATION);
end;

{ 대상 구간을 바꿀 문자열로 교체하고 교체 후 끝 위치를 돌려준다.
  정규식이면 \1 같은 캡처 참조를 해석한다 }
function ReplaceTargetRange(MatchStart, MatchEnd: LRESULT;
  const Replacement: RawByteString; Regex: Boolean): LRESULT;
begin
  Sci(hSci, SCI_SETTARGETSTART, MatchStart);
  Sci(hSci, SCI_SETTARGETEND, MatchEnd);
  if Regex then
    SendStr(hSci, SCI_REPLACETARGETRE, Length(Replacement), Replacement)
  else
    SendStr(hSci, SCI_REPLACETARGET, Length(Replacement), Replacement);
  Result := Sci(hSci, SCI_GETTARGETEND);
end;

procedure ReplaceOne;
var
  needle, repl: RawByteString;
  flags: Integer;
  selStart, selEnd, ms, me, newEnd: LRESULT;
begin
  ReadFindState;
  if not EditorReadyForFind(False) then
  begin
    SetFindStatus('폼 디자이너에서는 바꿀 수 없습니다. F12로 소스 화면으로 전환하세요.');
    Exit;
  end;
  if LastFindText = '' then
  begin
    SetFindStatus('찾을 문자열을 입력하세요.');
    Exit;
  end;
  RecordFindTexts;
  needle := WideToBytesCP(LastFindText, Docs[Cur].CodePage);
  repl := WideToBytesCP(LastReplaceText, Docs[Cur].CodePage);
  flags := FindSearchFlags(LastFindOpt);
  selStart := Sci(hSci, SCI_GETSELECTIONSTART);
  selEnd := Sci(hSci, SCI_GETSELECTIONEND);
  { 현재 선택이 찾을 내용과 정확히 일치할 때만 교체하고, 아니면 다음을 찾는다 }
  if SciFindInRange(needle, flags, selStart, selEnd, ms, me) and
    (ms = selStart) and (me = selEnd) then
  begin
    newEnd := ReplaceTargetRange(ms, me, repl, LastFindOpt.Regex);
    InvalidateCompCache;
    Sci(hSci, SCI_SETSEL, newEnd, newEnd);
    if ms = me then
    begin
      { 빈 일치를 바꾼 직후에는 삽입 위치 바로 뒤의 빈 일치를
        다음 일치로 다시 찾지 않게 표시해 둔다 }
      LastEmptyFindDoc := Docs[Cur].SciDoc;
      LastEmptyFindPos := newEnd;
      LastEmptyFindText := LastFindText;
      LastEmptyFindOpt := LastFindOpt;
    end
    else
      LastEmptyFindPos := -1;
    if not DoFind(True) then
      SetFindStatus('바꿨습니다. 더 이상 찾을 수 없습니다: ' + LastFindText);
  end
  else
    DoFind(True);
end;

procedure ReplaceAll;
var
  needle, repl: RawByteString;
  flags, count: Integer;
  pos, docLen, ms, me, newEnd, lastEnd: LRESULT;
  started: Boolean;
begin
  ReadFindState;
  if not EditorReadyForFind(False) then
  begin
    SetFindStatus('폼 디자이너에서는 바꿀 수 없습니다. F12로 소스 화면으로 전환하세요.');
    Exit;
  end;
  if LastFindText = '' then
  begin
    SetFindStatus('찾을 문자열을 입력하세요.');
    Exit;
  end;
  RecordFindTexts;
  needle := WideToBytesCP(LastFindText, Docs[Cur].CodePage);
  repl := WideToBytesCP(LastReplaceText, Docs[Cur].CodePage);
  if needle = '' then
  begin
    SetFindStatus('찾을 문자열을 현재 문서 인코딩으로 바꿀 수 없습니다.');
    Exit;
  end;
  flags := FindSearchFlags(LastFindOpt);
  LastEmptyFindPos := -1;   { 문서가 바뀌므로 빈 일치 위치 표시는 버린다 }
  pos := 0;
  count := 0;
  lastEnd := -1;
  started := False;
  while count < 1000000 do
  begin
    docLen := Sci(hSci, SCI_GETLENGTH);
    if pos > docLen then Break;
    if not SciFindInRange(needle, flags, pos, docLen, ms, me) then Break;
    if not started then
    begin
      { 모두 바꾸기를 실행 취소 한 번으로 되돌릴 수 있게 묶는다 }
      Sci(hSci, SCI_BEGINUNDOACTION);
      started := True;
    end;
    newEnd := ReplaceTargetRange(ms, me, repl, LastFindOpt.Regex);
    Inc(count);
    lastEnd := newEnd;
    if me = ms then
    begin
      { 빈 일치: 다음 문자 위치로 전진해 무한 반복을 막는다 }
      pos := Sci(hSci, SCI_POSITIONAFTER, newEnd);
      if pos <= newEnd then pos := newEnd + 1;
    end
    else
      pos := FindAdvanceAfterReplace(Integer(ms), Integer(me - ms),
        Integer(newEnd - ms));
  end;
  if started then
  begin
    Sci(hSci, SCI_ENDUNDOACTION);
    InvalidateCompCache;
    if lastEnd >= 0 then SelectMatch(lastEnd, lastEnd);
  end;
  if count > 0 then
    SetFindStatus(IntToStr(count) + '개를 바꿨습니다.')
  else if LastFindOpt.Regex then
    SetFindStatus('바꿀 내용이 없습니다: ' + LastFindText +
      ' (정규식이 잘못됐을 수도 있습니다)')
  else
    SetFindStatus('바꿀 내용이 없습니다: ' + LastFindText);
end;

{ ---------------------------------------------------------------- 북마크 }

procedure RefreshBookmarkMarkers;
var
  i: Integer;
  lineCount: LRESULT;
begin
  if (Cur < 0) or (Cur > High(Docs)) or (Docs[Cur].Kind <> 0) or
    (hSci = 0) then Exit;
  Sci(hSci, SCI_MARKERDELETEALL, MARK_BOOKMARK);
  lineCount := Sci(hSci, SCI_GETLINECOUNT);
  for i := 0 to High(Docs[Cur].Bookmarks) do
    if (Docs[Cur].Bookmarks[i] >= 1) and
      (Docs[Cur].Bookmarks[i] <= lineCount) then
      Sci(hSci, SCI_MARKERADD, Docs[Cur].Bookmarks[i] - 1, MARK_BOOKMARK);
end;

{ 편집으로 밀린 마커 위치를 현재 문서의 북마크 목록에 되읽는다 }
procedure SyncBookmarksFromEditor;
var
  ln: LRESULT;
  lines: TBookmarkLines;
begin
  if (Cur < 0) or (Cur > High(Docs)) or (Docs[Cur].Kind <> 0) or
    (hSci = 0) then Exit;
  SetLength(lines, 0);
  ln := Sci(hSci, SCI_MARKERNEXT, 0, 1 shl MARK_BOOKMARK);
  while ln >= 0 do
  begin
    SetLength(lines, Length(lines) + 1);
    lines[High(lines)] := Integer(ln) + 1;
    ln := Sci(hSci, SCI_MARKERNEXT, ln + 1, 1 shl MARK_BOOKMARK);
  end;
  Docs[Cur].Bookmarks := lines;
end;

procedure GotoLineNo(LineNo: Integer);
begin
  Sci(hSci, SCI_GOTOLINE, LineNo - 1);
  Sci(hSci, SCI_SCROLLCARET);
  UpdateStatus;
end;

procedure ToggleBookmarkCmd;
var
  line: Integer;
begin
  if not EditorReadyForFind(True) then Exit;
  { 편집으로 밀린 마커 위치를 먼저 되읽어야 토글이 엉뚱한 줄을 건드리지 않는다 }
  SyncBookmarksFromEditor;
  line := Integer(Sci(hSci, SCI_LINEFROMPOSITION,
    Sci(hSci, SCI_GETCURRENTPOS))) + 1;
  if BookmarkToggle(Docs[Cur].Bookmarks, line) then
    SetStatus(0, '  북마크 설정: 줄 ' + IntToStr(line))
  else
    SetStatus(0, '  북마크 해제: 줄 ' + IntToStr(line));
  RefreshBookmarkMarkers;
end;

procedure NextBookmarkCmd(Forward: Boolean);
var
  curLine, line: Integer;
  wrapped: Boolean;
begin
  if not EditorReadyForFind(True) then Exit;
  SyncBookmarksFromEditor;
  curLine := Integer(Sci(hSci, SCI_LINEFROMPOSITION,
    Sci(hSci, SCI_GETCURRENTPOS))) + 1;
  if not BookmarkNext(Docs[Cur].Bookmarks, curLine, Forward, line, wrapped) then
  begin
    SetStatus(0, '  북마크가 없습니다. Alt+F2로 설정하세요.');
    MessageBeep(MB_ICONINFORMATION);
    Exit;
  end;
  GotoLineNo(line);
  if wrapped then
    if Forward then
      SetStatus(0, '  처음 북마크로 돌아감: 줄 ' + IntToStr(line))
    else
      SetStatus(0, '  마지막 북마크로 돌아감: 줄 ' + IntToStr(line))
  else if line = curLine then
    { 북마크가 현재 줄 하나뿐이면 이동이 없어 안내가 필요하다 }
    SetStatus(0, '  북마크가 이 줄 하나뿐입니다: 줄 ' + IntToStr(line));
end;

procedure ClearBookmarksCmd;
var
  n: Integer;
begin
  if not EditorReadyForFind(True) then Exit;
  { 편집으로 사라진 북마크까지 세지 않게 마커 위치를 먼저 되읽는다 }
  SyncBookmarksFromEditor;
  n := Length(Docs[Cur].Bookmarks);
  SetLength(Docs[Cur].Bookmarks, 0);
  RefreshBookmarkMarkers;
  SetStatus(0, '  북마크 ' + IntToStr(n) + '개를 모두 해제했습니다.');
end;

{ ---------------------------------------------------------------- 찾기/줄 이동 대화상자 }

function MkDlgChild(Parent: HWND; const Cls, Txt: UnicodeString;
  Style: DWORD; Id, X, Y, W, H: Integer; ExStyle: DWORD = 0): HWND;
begin
  Result := CreateWindowExW(ExStyle, PWideChar(Cls), PWideChar(Txt),
    WS_CHILD or WS_VISIBLE or Style, S(X), S(Y), S(W), S(H),
    Parent, HMENU(PtrUInt(Id)), HInstance, nil);
  if (Result <> 0) and (UIFont <> 0) then
    SendMessageW(Result, WM_SETFONT, WPARAM(UIFont), 1);
end;

function SelectedEditorText: UnicodeString;
var
  selStart, selEnd, got: LRESULT;
  buf: RawByteString;
begin
  Result := '';
  if not EditorReadyForFind(False) then Exit;
  selStart := Sci(hSci, SCI_GETSELECTIONSTART);
  selEnd := Sci(hSci, SCI_GETSELECTIONEND);
  if (selEnd <= selStart) or (selEnd - selStart > 1000) then Exit;
  SetLength(buf, selEnd - selStart + 1);
  got := Sci(hSci, SCI_GETSELTEXT, 0, LPARAM(PAnsiChar(buf)));
  if got <= 0 then Exit;
  SetLength(buf, got);
  Result := BytesToWideCP(buf, Docs[Cur].CodePage);
  { 여러 줄 선택은 찾을 문자열 초기값으로 쓰지 않는다 }
  if (Pos(#10, Result) > 0) or (Pos(#13, Result) > 0) then
    Result := '';
end;

procedure HideFindDialog;
begin
  if hFindDlg <> 0 then ShowWindow(hFindDlg, SW_HIDE);
  if EditorReadyForFind(False) then SetFocus(hSci);
end;

function FindDlgProc(Wnd: HWND; AMsg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
begin
  Result := 0;
  case AMsg of
    WM_COMMAND:
      begin
        case LoWord(WP) of
          IDC_FIND_NEXT, IDOK: DoFind(True);
          IDC_FIND_PREV: DoFind(False);
          IDC_REPLACE_ONE: ReplaceOne;
          IDC_REPLACE_ALL: ReplaceAll;
          IDC_FIND_CLOSE, IDCANCEL: HideFindDialog;
          IDC_FIND_CASE, IDC_FIND_WORD, IDC_FIND_REGEX: ReadFindState;
        end;
        Exit;
      end;
    WM_CLOSE:
      begin
        HideFindDialog;
        Exit;
      end;
    WM_DESTROY:
      begin
        hFindDlg := 0;
        hFindCombo := 0;
        hReplCombo := 0;
        hFindStatus := 0;
        Exit;
      end;
  end;
  Result := DefWindowProcW(Wnd, AMsg, WP, LP);
end;

procedure EnsureFindDialog;
var
  wc: WNDCLASSW;
  r: TRect;
  x, y, w, h: Integer;
begin
  if hFindDlg <> 0 then Exit;
  FillChar(wc, SizeOf(wc), 0);
  wc.style := CS_HREDRAW or CS_VREDRAW;
  wc.lpfnWndProc := @FindDlgProc;
  wc.hInstance := HInstance;
  wc.hCursor := LoadCursor(0, IDC_ARROW);
  wc.hbrBackground := HBRUSH(COLOR_BTNFACE + 1);
  wc.lpszClassName := CLS_FIND;
  RegisterClassW(wc);
  w := S(470);
  h := S(215);
  GetWindowRect(hMain, r);
  x := r.Right - w - S(24);
  if x < 0 then x := S(24);
  y := r.Top + S(60);
  hFindDlg := CreateWindowExW(WS_EX_TOOLWINDOW, CLS_FIND, '찾기/바꾸기',
    WS_POPUP or WS_CAPTION or WS_SYSMENU, x, y, w, h,
    hMain, 0, HInstance, nil);
  if hFindDlg = 0 then Exit;
  MkDlgChild(hFindDlg, 'STATIC', '찾을 내용:', SS_CENTERIMAGE_, 0,
    12, 12, 70, 24);
  hFindCombo := MkDlgChild(hFindDlg, 'COMBOBOX', '',
    CBS_DROPDOWN or WS_VSCROLL or WS_TABSTOP, IDC_FIND_COMBO,
    86, 10, 368, 200);
  MkDlgChild(hFindDlg, 'STATIC', '바꿀 내용:', SS_CENTERIMAGE_, 0,
    12, 44, 70, 24);
  hReplCombo := MkDlgChild(hFindDlg, 'COMBOBOX', '',
    CBS_DROPDOWN or WS_VSCROLL or WS_TABSTOP, IDC_REPL_COMBO,
    86, 42, 368, 200);
  hFindCase := MkDlgChild(hFindDlg, 'BUTTON', '대소문자 구분',
    BS_AUTOCHECKBOX or WS_TABSTOP, IDC_FIND_CASE, 86, 76, 110, 24);
  hFindWord := MkDlgChild(hFindDlg, 'BUTTON', '단어 단위',
    BS_AUTOCHECKBOX or WS_TABSTOP, IDC_FIND_WORD, 200, 76, 90, 24);
  hFindRegex := MkDlgChild(hFindDlg, 'BUTTON', '정규식',
    BS_AUTOCHECKBOX or WS_TABSTOP, IDC_FIND_REGEX, 294, 76, 90, 24);
  MkDlgChild(hFindDlg, 'BUTTON', '다음 찾기',
    BS_DEFPUSHBUTTON or WS_TABSTOP, IDC_FIND_NEXT, 12, 110, 84, 28);
  MkDlgChild(hFindDlg, 'BUTTON', '이전 찾기',
    BS_PUSHBUTTON or WS_TABSTOP, IDC_FIND_PREV, 102, 110, 84, 28);
  MkDlgChild(hFindDlg, 'BUTTON', '바꾸기',
    BS_PUSHBUTTON or WS_TABSTOP, IDC_REPLACE_ONE, 192, 110, 84, 28);
  MkDlgChild(hFindDlg, 'BUTTON', '모두 바꾸기',
    BS_PUSHBUTTON or WS_TABSTOP, IDC_REPLACE_ALL, 282, 110, 96, 28);
  MkDlgChild(hFindDlg, 'BUTTON', '닫기',
    BS_PUSHBUTTON or WS_TABSTOP, IDC_FIND_CLOSE, 384, 110, 70, 28);
  hFindStatus := MkDlgChild(hFindDlg, 'STATIC', '', SS_CENTERIMAGE_,
    IDC_FIND_STATUS, 12, 148, 442, 24);
end;

procedure ShowFindDialog(ReplaceFocus: Boolean);
var
  sel: UnicodeString;
  existed, focusInDlg: Boolean;
begin
  if not EditorReadyForFind(True) then Exit;
  existed := hFindDlg <> 0;
  focusInDlg := existed and FocusInWindow(hFindDlg);
  EnsureFindDialog;
  if hFindDlg = 0 then Exit;
  { 이미 만든 대화상자면 입력해 둔 내용/옵션을 먼저 읽어 유지한다.
    포커스가 편집기에 있을 때만 선택 텍스트를 찾을 내용으로 삼는다 }
  if existed then ReadFindState;
  if not focusInDlg then
  begin
    sel := SelectedEditorText;
    if sel <> '' then LastFindText := sel;
  end;
  FillHistoryCombo(hFindCombo, FindHistory, LastFindText);
  FillHistoryCombo(hReplCombo, ReplaceHistory, LastReplaceText);
  SendMessageW(hFindCase, BM_SETCHECK, Ord(LastFindOpt.MatchCase), 0);
  SendMessageW(hFindWord, BM_SETCHECK, Ord(LastFindOpt.WholeWord), 0);
  SendMessageW(hFindRegex, BM_SETCHECK, Ord(LastFindOpt.Regex), 0);
  SetWindowTextW(hFindStatus, '');
  ShowWindow(hFindDlg, SW_SHOW);
  SetForegroundWindow(hFindDlg);
  if ReplaceFocus then
  begin
    SetFocus(hReplCombo);
    SendMessageW(hReplCombo, CB_SETEDITSEL, 0, LPARAM(PtrInt($FFFF0000)));
  end
  else
  begin
    SetFocus(hFindCombo);
    SendMessageW(hFindCombo, CB_SETEDITSEL, 0, LPARAM(PtrInt($FFFF0000)));
  end;
end;

{ F3/Shift+F3: 대화상자가 없어도 마지막 찾기 문자열로 계속 찾는다 }
procedure FindNextCmd(Forward: Boolean);
begin
  ReadFindState;
  if LastFindText = '' then
    ShowFindDialog(False)
  else
    DoFind(Forward);
end;

procedure HideGotoDialog;
begin
  if hGotoDlg <> 0 then ShowWindow(hGotoDlg, SW_HIDE);
  if EditorReadyForFind(False) then SetFocus(hSci);
end;

procedure GotoDialogOk;
var
  lineNo, lineCount: Integer;
begin
  if not EditorReadyForFind(False) then
  begin
    HideGotoDialog;
    Exit;
  end;
  lineCount := Integer(Sci(hSci, SCI_GETLINECOUNT));
  if FindParseLineNo(WindowTextOf(hGotoEdit), lineCount, lineNo) then
  begin
    HideGotoDialog;
    GotoLineNo(lineNo);
  end
  else
  begin
    SetWindowTextW(hGotoLabel,
      PWideChar('줄 번호를 입력하세요 (1 - ' + IntToStr(lineCount) + '):'));
    MessageBeep(MB_ICONEXCLAMATION);
    SetFocus(hGotoEdit);
    SendMessageW(hGotoEdit, EM_SETSEL, 0, -1);
  end;
end;

function GotoDlgProc(Wnd: HWND; AMsg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
begin
  Result := 0;
  case AMsg of
    WM_COMMAND:
      begin
        case LoWord(WP) of
          IDC_GOTO_OK, IDOK: GotoDialogOk;
          IDC_GOTO_CANCEL, IDCANCEL: HideGotoDialog;
        end;
        Exit;
      end;
    WM_CLOSE:
      begin
        HideGotoDialog;
        Exit;
      end;
    WM_DESTROY:
      begin
        hGotoDlg := 0;
        hGotoEdit := 0;
        hGotoLabel := 0;
        Exit;
      end;
  end;
  Result := DefWindowProcW(Wnd, AMsg, WP, LP);
end;

procedure ShowGotoDialog;
var
  wc: WNDCLASSW;
  r: TRect;
  x, y, w, h, curLine, lineCount: Integer;
begin
  if not EditorReadyForFind(True) then Exit;
  if hGotoDlg = 0 then
  begin
    FillChar(wc, SizeOf(wc), 0);
    wc.style := CS_HREDRAW or CS_VREDRAW;
    wc.lpfnWndProc := @GotoDlgProc;
    wc.hInstance := HInstance;
    wc.hCursor := LoadCursor(0, IDC_ARROW);
    wc.hbrBackground := HBRUSH(COLOR_BTNFACE + 1);
    wc.lpszClassName := CLS_GOTO;
    RegisterClassW(wc);
    w := S(300);
    h := S(125);
    GetWindowRect(hMain, r);
    x := r.Left + (r.Right - r.Left - w) div 2;
    y := r.Top + S(90);
    hGotoDlg := CreateWindowExW(WS_EX_TOOLWINDOW, CLS_GOTO, '줄 이동',
      WS_POPUP or WS_CAPTION or WS_SYSMENU, x, y, w, h,
      hMain, 0, HInstance, nil);
    if hGotoDlg = 0 then Exit;
    hGotoLabel := MkDlgChild(hGotoDlg, 'STATIC', '줄 번호:',
      SS_CENTERIMAGE_, 0, 12, 10, 264, 24);
    hGotoEdit := MkDlgChild(hGotoDlg, 'EDIT', '',
      ES_AUTOHSCROLL or ES_NUMBER or WS_BORDER or WS_TABSTOP,
      IDC_GOTO_EDIT, 12, 40, 120, 26, WS_EX_CLIENTEDGE);
    MkDlgChild(hGotoDlg, 'BUTTON', '이동',
      BS_DEFPUSHBUTTON or WS_TABSTOP, IDC_GOTO_OK, 142, 40, 62, 26);
    MkDlgChild(hGotoDlg, 'BUTTON', '취소',
      BS_PUSHBUTTON or WS_TABSTOP, IDC_GOTO_CANCEL, 212, 40, 62, 26);
  end;
  { 대화상자에서 입력 중일 때 Ctrl+G 를 다시 누르면 입력값을 지우지 않는다 }
  if Boolean(IsWindowVisible(hGotoDlg)) and FocusInWindow(hGotoDlg) then
  begin
    SetForegroundWindow(hGotoDlg);
    SetFocus(hGotoEdit);
    SendMessageW(hGotoEdit, EM_SETSEL, 0, -1);
    Exit;
  end;
  curLine := Integer(Sci(hSci, SCI_LINEFROMPOSITION,
    Sci(hSci, SCI_GETCURRENTPOS))) + 1;
  lineCount := Integer(Sci(hSci, SCI_GETLINECOUNT));
  SetWindowTextW(hGotoLabel,
    PWideChar('줄 번호 (1 - ' + IntToStr(lineCount) + '):'));
  SetWindowTextW(hGotoEdit, PWideChar(IntToStr(curLine)));
  ShowWindow(hGotoDlg, SW_SHOW);
  SetForegroundWindow(hGotoDlg);
  SetFocus(hGotoEdit);
  SendMessageW(hGotoEdit, EM_SETSEL, 0, -1);
end;

{ ---------------------------------------------------------------- 메뉴 }

procedure AddItem(M: HMENU; Id: Integer; const T: UnicodeString);
begin
  AppendMenuW(M, MF_STRING, Id, PWideChar(T));
end;

function BuildMenu: HMENU;
var
  mb, m: HMENU;
begin
  mb := CreateMenu;
  m := CreatePopupMenu;
  AddItem(m, IDM_NEWPROJ, '새 프로젝트(&P)...');
  AddItem(m, IDM_ADDFILE, '프로젝트에 파일 추가(&I)...');
  AddItem(m, IDM_NEW, '새 파일(&N)' + #9 + 'Ctrl+N');
  AddItem(m, IDM_NEWFORM, '새 폼(&F)' + #9 + 'Ctrl+Shift+N');
  AddItem(m, IDM_TOGGLE, '폼/소스 전환(&D)' + #9 + 'F12');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_OPENPROJ, '프로젝트 열기(&J)...' + #9 + 'Ctrl+Shift+O');
  AddItem(m, IDM_OPEN, '파일 열기(&O)...' + #9 + 'Ctrl+O');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_SAVE, '저장(&S)' + #9 + 'Ctrl+S');
  AddItem(m, IDM_SAVEAS, '다른 이름으로 저장(&A)...');
  AddItem(m, IDM_CLOSE, '탭 닫기(&C)' + #9 + 'Ctrl+W');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_EXIT, '끝내기(&X)');
  AppendMenuW(mb, MF_POPUP, m, '파일(&F)');
  m := CreatePopupMenu;
  AddItem(m, IDM_UNDO, '실행 취소(&U)' + #9 + 'Ctrl+Z');
  AddItem(m, IDM_REDO, '다시 실행(&R)' + #9 + 'Ctrl+Y');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_CUT, '잘라내기(&T)' + #9 + 'Ctrl+X');
  AddItem(m, IDM_COPY, '복사(&C)' + #9 + 'Ctrl+C');
  AddItem(m, IDM_PASTE, '붙여넣기(&P)' + #9 + 'Ctrl+V');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_SELALL, '모두 선택(&A)' + #9 + 'Ctrl+A');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_FIND, '찾기(&F)...' + #9 + 'Ctrl+F');
  AddItem(m, IDM_REPLACE, '바꾸기(&H)...' + #9 + 'Ctrl+H');
  AddItem(m, IDM_FINDNEXT, '다음 찾기(&N)' + #9 + 'F3');
  AddItem(m, IDM_FINDPREV, '이전 찾기(&V)' + #9 + 'Shift+F3');
  AddItem(m, IDM_GOTOLINE, '줄 이동(&G)...' + #9 + 'Ctrl+G');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_BM_TOGGLE, '북마크 설정/해제(&M)' + #9 + 'Alt+F2');
  AddItem(m, IDM_BM_NEXT, '다음 북마크' + #9 + 'F2');
  AddItem(m, IDM_BM_PREV, '이전 북마크' + #9 + 'Shift+F2');
  AddItem(m, IDM_BM_CLEAR, '모든 북마크 해제');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_AUTOC_SHOW, '자동완성 표시(&O)' + #9 + 'Ctrl+Space');
  AppendMenuW(mb, MF_POPUP, m, '편집(&E)');
  m := CreatePopupMenu;
  AddItem(m, IDM_BUILD, '빌드(&B)' + #9 + 'F7');
  AddItem(m, IDM_BUILDRUN, '빌드 후 실행(&R)' + #9 + 'F9');
  AddItem(m, IDM_RUN, '실행만(&E)' + #9 + 'Ctrl+F9');
  AddItem(m, IDM_STOP, '중지(&S)' + #9 + 'Ctrl+F2');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_PACK, '배포용 exe 만들기(&P)' + #9 + 'Ctrl+F7');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_NEXTERR, '다음 오류/경고(&N)' + #9 + 'F8');
  AppendMenuW(mb, MF_POPUP, m, '빌드(&B)');
  m := CreatePopupMenu;
  AddItem(m, IDM_DBG_START, '디버그 시작/계속(&D)' + #9 + 'F5');
  AddItem(m, IDM_DBG_OVER, '스텝 오버(&O)' + #9 + 'F10');
  AddItem(m, IDM_DBG_IN, '스텝 인(&I)' + #9 + 'F11');
  AddItem(m, IDM_DBG_OUT, '스텝 아웃(&U)' + #9 + 'Shift+F11');
  AddItem(m, IDM_DBG_STOP, '디버깅 중지(&S)' + #9 + 'Shift+F5');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_DBG_BP, '중단점 설정/해제(&B)' + #9 + 'Ctrl+B');
  AddItem(m, IDM_DBG_CLEARBP, '모든 중단점 해제(&C)');
  AppendMenuW(mb, MF_POPUP, m, '디버그(&D)');
  m := CreatePopupMenu;
  AddItem(m, IDM_SETEXE, '컴파일러 경로 지정(&P)...');
  AddItem(m, IDM_RELOAD, '프로필 다시 읽기(&L)');
  AddItem(m, IDM_AUTOC_TOGGLE, '자동완성 자동 표시(&U)');
  AddItem(m, IDM_CALLTIP_TOGGLE, '파라미터 힌트 표시(&H)');
  AppendMenuW(m, MF_SEPARATOR, 0, nil);
  AddItem(m, IDM_REGSVR, 'OCX/DLL 등록 (regsvr32)...');
  AddItem(m, IDM_OCXINFO, 'OCX/DLL 컨트롤 정보 조회 (CLSID/ProgID)...');
  AddItem(m, IDM_NETTYPES, '.NET 어셈블리에서 컨트롤 찾기...');
  AppendMenuW(mb, MF_POPUP, m, '도구(&T)');
  m := CreatePopupMenu;
  AddItem(m, IDM_ABOUT, '정보(&A)...');
  AppendMenuW(mb, MF_POPUP, m, '도움말(&H)');
  Result := mb;
end;

procedure MakeAccel;
var
  a: array[0..27] of ACCEL;
  procedure A1(i: Integer; Virt: Byte; Key, Cmd: Word);
  begin
    a[i].fVirt := Virt or FVIRTKEY;
    a[i].key := Key;
    a[i].cmd := Cmd;
  end;
begin
  A1(0, FCONTROL, Ord('N'), IDM_NEW);
  A1(1, FCONTROL, Ord('O'), IDM_OPEN);
  A1(2, FCONTROL, Ord('S'), IDM_SAVE);
  A1(3, FCONTROL, Ord('W'), IDM_CLOSE);
  A1(4, 0, VK_F7, IDM_BUILD);
  A1(5, 0, VK_F9, IDM_BUILDRUN);
  A1(6, FCONTROL, VK_F9, IDM_RUN);
  A1(7, FCONTROL, VK_F2, IDM_STOP);
  A1(8, 0, VK_F8, IDM_NEXTERR);
  A1(9, FCONTROL or FSHIFT, Ord('N'), IDM_NEWFORM);
  A1(10, 0, VK_F12, IDM_TOGGLE);
  A1(11, FCONTROL, VK_F7, IDM_PACK);
  A1(12, 0, VK_F5, IDM_DBG_START);
  A1(13, FSHIFT, VK_F5, IDM_DBG_STOP);
  A1(14, 0, VK_F10, IDM_DBG_OVER);
  A1(15, 0, VK_F11, IDM_DBG_IN);
  A1(16, FSHIFT, VK_F11, IDM_DBG_OUT);
  A1(17, FCONTROL, Ord('B'), IDM_DBG_BP);
  A1(18, FCONTROL, VK_SPACE, IDM_AUTOC_SHOW);
  A1(19, FCONTROL, Ord('F'), IDM_FIND);
  A1(20, FCONTROL, Ord('H'), IDM_REPLACE);
  A1(21, 0, VK_F3, IDM_FINDNEXT);
  A1(22, FSHIFT, VK_F3, IDM_FINDPREV);
  A1(23, FCONTROL, Ord('G'), IDM_GOTOLINE);
  A1(24, FALT, VK_F2, IDM_BM_TOGGLE);
  A1(25, 0, VK_F2, IDM_BM_NEXT);
  A1(26, FSHIFT, VK_F2, IDM_BM_PREV);
  A1(27, FCONTROL or FSHIFT, Ord('O'), IDM_OPENPROJ);
  hAccel := CreateAcceleratorTable(a[0], Length(a));
end;

{ ---------------------------------------------------------------- 프로필 콤보 }

procedure FillCombo;
var
  i: Integer;
begin
  SendMessageW(hCombo, CB_RESETCONTENT, 0, 0);
  for i := 0 to High(Profiles) do
    SendMessageW(hCombo, CB_ADDSTRING, 0, LPARAM(PWideChar(Profiles[i].Name)));
  if Length(Profiles) > 0 then
    SendMessageW(hCombo, CB_SETCURSEL, 0, 0);
end;

procedure ComboChanged;
var
  p: Integer;
begin
  if Cur < 0 then Exit;
  if Docs[Cur].Kind = 1 then
  begin
    SendMessageW(hCombo, CB_SETCURSEL, Docs[Cur].Prof, 0);     { 폼의 컴파일러는 바꿀 수 없음 }
    Exit;
  end;
  p := ComboProfile;
  Docs[Cur].Prof := p;
  HideCallTip;
  ApplyStyles(p);
  ApplyLexer(p);
  UpdateStatus;
  SetFocus(hSci);
end;

procedure ReloadProfiles;
var
  i: Integer;
begin
  InvalidateCompCache;
  LoadProfiles(AppDir + 'profiles');
  FillCombo;
  for i := 0 to High(Docs) do
    if Docs[i].Prof > High(Profiles) then Docs[i].Prof := 0;
  if Cur >= 0 then
  begin
    SendMessageW(hCombo, CB_SETCURSEL, Docs[Cur].Prof, 0);
    ApplyStyles(Docs[Cur].Prof);
    ApplyLexer(Docs[Cur].Prof);
  end;
end;

{ ---------------------------------------------------------------- 창 프로시저 }

function MkChild(const Cls, Txt: UnicodeString; Style: DWORD; Id: Integer;
  ExStyle: DWORD = 0): HWND;
begin
  Result := CreateWindowExW(ExStyle, PWideChar(Cls), PWideChar(Txt), WS_CHILD or WS_VISIBLE or Style,
    0, 0, 10, 10, hMain, HMENU(PtrUInt(Id)), HInstance, nil);
  if (Result <> 0) and (UIFont <> 0) then
    SendMessageW(Result, WM_SETFONT, WPARAM(UIFont), 1);
end;

procedure CreateChildren;
begin
  hLabel := MkChild('STATIC', '컴파일러:', SS_CENTERIMAGE_, 0);
  hCombo := MkChild('COMBOBOX', '', CBS_DROPDOWNLIST or WS_VSCROLL or WS_TABSTOP, ID_COMBO);
  hBtnBuild := MkChild('BUTTON', '빌드 (F7)', BS_PUSHBUTTON or WS_TABSTOP, ID_BTN_BUILD);
  hBtnRun := MkChild('BUTTON', '실행 (F9)', BS_PUSHBUTTON or WS_TABSTOP, ID_BTN_RUN);
  hBtnStop := MkChild('BUTTON', '중지', BS_PUSHBUTTON or WS_TABSTOP, ID_BTN_STOP);
  hTab := MkChild('SysTabControl32', '', WS_CLIPSIBLINGS or TCS_FOCUSNEVER, ID_TAB);
  hSci := CreateWindowExW(0, 'Scintilla', '', WS_CHILD or WS_VISIBLE or WS_CLIPCHILDREN or WS_TABSTOP,
    0, 0, 10, 10, hMain, HMENU(PtrUInt(ID_SCI)), HInstance, nil);
  hOut := MkChild('LISTBOX', '', LBS_OWNERDRAWFIXED or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT or
    WS_VSCROLL or WS_HSCROLL or WS_BORDER, ID_OUT);
  SendMessageW(hOut, LB_SETHORIZONTALEXTENT, S(3000), 0);
  hStatus := CreateWindowExW(0, 'msctls_statusbar32', '', WS_CHILD or WS_VISIBLE, 0, 0, 0, 0,
    hMain, HMENU(PtrUInt(ID_STATUS)), HInstance, nil);
  if UIFont <> 0 then SendMessageW(hStatus, WM_SETFONT, WPARAM(UIFont), 1);
  CreateDesigner(hMain, HInstance, Dpi, UIFont);
  OnDesignChanged := @DesignChangedImpl;
  OnDesignDblClick := @DesignDblClickImpl;
  OnDesignEventDblClick := @DesignEventDblClickImpl;
end;

procedure DoCommand(Id: Integer; Notify: Integer);
begin
  case Id of
    IDM_NEWPROJ: DoNewProject;
    IDM_ADDFILE: DoAddFile;
    IDM_NEW: NewFile;
    IDM_OPEN: DoOpenDialog;
    IDM_OPENPROJ: DoOpenProject;
    IDM_SAVE: SaveDoc(Cur, False);
    IDM_SAVEAS: SaveDoc(Cur, True);
    IDM_CLOSE: CloseDoc(Cur);
    IDM_EXIT: SendMessageW(hMain, WM_CLOSE, 0, 0);
    IDM_NEWFORM: NewForm;
    IDM_TOGGLE: ToggleFormCode;
    IDM_UNDO: if IsForm(Cur) then DesignerUndo else Sci(hSci, SCI_UNDO);
    IDM_REDO: if IsForm(Cur) then DesignerRedo else Sci(hSci, SCI_REDO);
    IDM_CUT: if IsForm(Cur) then DesignerCut else Sci(hSci, SCI_CUT);
    IDM_COPY: if IsForm(Cur) then DesignerCopy else Sci(hSci, SCI_COPY);
    IDM_PASTE: if IsForm(Cur) then DesignerPaste else Sci(hSci, SCI_PASTE);
    IDM_SELALL: if IsForm(Cur) then DesignerSelectAll else Sci(hSci, SCI_SELECTALL);
    IDM_AUTOC_SHOW: ShowAutoComplete(True);
    IDM_FIND: ShowFindDialog(False);
    IDM_REPLACE: ShowFindDialog(True);
    IDM_FINDNEXT: FindNextCmd(True);
    IDM_FINDPREV: FindNextCmd(False);
    IDM_GOTOLINE: ShowGotoDialog;
    IDM_BM_TOGGLE: ToggleBookmarkCmd;
    IDM_BM_NEXT: NextBookmarkCmd(True);
    IDM_BM_PREV: NextBookmarkCmd(False);
    IDM_BM_CLEAR: ClearBookmarksCmd;
    IDM_AUTOC_TOGGLE: ToggleAutoComplete;
    IDM_CALLTIP_TOGGLE: ToggleParamHint;
    IDM_PACK: DoPack;
    IDM_BUILD, ID_BTN_BUILD: DoBuild(False);
    IDM_BUILDRUN, ID_BTN_RUN: DoBuild(True);
    IDM_RUN: RunCurrent;
    IDM_STOP, ID_BTN_STOP:
      if DbgActive then DebugStop else StopCapture;
    IDM_DBG_START: DebugStartOrContinue;
    IDM_DBG_OVER: DebugStep(0);
    IDM_DBG_IN: DebugStep(1);
    IDM_DBG_OUT: DebugStep(2);
    IDM_DBG_STOP: DebugStop;
    IDM_DBG_BP: ToggleBreakpoint(0);
    IDM_DBG_CLEARBP: ClearAllBreakpoints;
    IDM_NEXTERR: NextError;
    IDM_SETEXE:
      if (Cur >= 0) and (Docs[Cur].Prof >= 0) then
      begin
        if BrowseExe(Docs[Cur].Prof) then
          Msg('컴파일러 경로: ' + Profiles[Docs[Cur].Prof].ExePath);
      end;
    IDM_RELOAD: ReloadProfiles;
    IDM_ABOUT: ShowAbout(hMain, Dpi, BuildInfoText);
    IDM_REGSVR: DoRegsvr;
    IDM_OCXINFO: DoOcxInfo;
    IDM_NETTYPES: DoNetTypes;
    ID_COMBO:
      if Notify = CBN_SELCHANGE then ComboChanged;
    ID_OUT:
      if Notify = LBN_DBLCLK then
      begin
        Notify := Integer(SendMessageW(hOut, LB_GETCURSEL, 0, 0));
        if (Notify >= 0) and (Notify <= High(OutLines)) then JumpTo(OutLines[Notify]);
      end;
  end;
end;

function CloseAllOk: Boolean;
var
  i: Integer;
begin
  Result := True;
  for i := 0 to High(Docs) do
    if not ConfirmClose(i) then Exit(False);
end;

procedure SaveWindowState;
var
  wp: TWindowPlacement;
begin
  wp.length := SizeOf(wp);
  if GetWindowPlacement(hMain, @wp) then
  begin
    Settings.SetInt('Window', 'Left', wp.rcNormalPosition.Left);
    Settings.SetInt('Window', 'Top', wp.rcNormalPosition.Top);
    Settings.SetInt('Window', 'Width', wp.rcNormalPosition.Right - wp.rcNormalPosition.Left);
    Settings.SetInt('Window', 'Height', wp.rcNormalPosition.Bottom - wp.rcNormalPosition.Top);
    Settings.SetInt('Window', 'Maximized', Ord(wp.showCmd = SW_SHOWMAXIMIZED));
  end;
  Settings.SetInt('Window', 'OutH', MulDiv(OutH, 96, Dpi));
  SaveSettings;
end;

function WndProc(Wnd: HWND; AMsg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
var
  hdr: PSCNotification;
  nm: PNMHdr;
  pt: TPoint;
  r: TRect;
  mmi: PMinMaxInfo;
  hd: HDROP;
  i, n: Integer;
  buf: array[0..1023] of WideChar;
begin
  Result := 0;
  if AMsg = WM_DS_ENDEDIT then
  begin
    DesignerEndEdit(WP <> 0);
    Exit;
  end;
  case AMsg of
    WM_CREATE:
      begin
        hMain := Wnd;
        CreateChildren;
        hMenuMain := BuildMenu;
        SetMenu(Wnd, hMenuMain);
        DragAcceptFiles(Wnd, True);
        Exit;
      end;
    WM_SIZE:
      begin
        DoLayout;
        Exit;
      end;
    WM_GETMINMAXINFO:
      begin
        mmi := PMinMaxInfo(LP);
        mmi^.ptMinTrackSize.X := S(640);
        mmi^.ptMinTrackSize.Y := S(420);
        Exit;
      end;
    WM_SETFOCUS:
      begin
        if hSci <> 0 then SetFocus(hSci);
        Exit;
      end;
    WM_COMMAND:
      begin
        if not DesignerCommand(LoWord(WP), HiWord(WP)) then
          DoCommand(LoWord(WP), HiWord(WP));
        Exit;
      end;
    WM_MEASUREITEM:
      begin
        PMeasureItemStruct(LP)^.itemHeight := S(18);
        Result := 1;
        Exit;
      end;
    WM_DRAWITEM:
      begin
        if WP = ID_OUT then DrawOutItem(PDrawItemStruct(LP))
        else if (WP = ID_DS_PROPS) or (WP = ID_DS_TOOL) then DesignerDrawItem(PDrawItemStruct(LP));
        Result := 1;
        Exit;
      end;
    WM_NOTIFY:
      begin
        hdr := PSCNotification(LP);
        if hdr^.hwndFrom = hSci then
        begin
          case hdr^.code of
            SCN_UPDATEUI:
              begin
                UpdateStatus;
                if CallTipActive then
                  if Sci(hSci, SCI_CALLTIPACTIVE) = 0 then
                  begin
                    { Esc 등으로 Scintilla 쪽에서 닫혔으면 상태만 맞춘다 }
                    CallTipActive := False;
                    CallTipOpenPos := -1;
                    CallTipText := '';
                    CallTipParam := -1;
                  end
                  else
                    { 커서가 호출 밖으로 나가면 닫히고, 안에서 움직이면 강조가 따라간다 }
                    UpdateCallTip;
              end;
            SCN_SAVEPOINTLEFT: if (not Switching) and (not IsForm(Cur)) then SetModified(Cur, True);
            SCN_SAVEPOINTREACHED: if (not Switching) and (not IsForm(Cur)) then SetModified(Cur, False);
            SCN_CHARADDED: EditorCharAdded(hdr^.ch);
            SCN_MARGINCLICK:
              if hdr^.margin = 1 then
                ToggleBreakpoint(Integer(Sci(hSci, SCI_LINEFROMPOSITION, hdr^.position)) + 1);
          end;
        end
        else
        begin
          nm := PNMHdr(LP);
          if (nm^.hwndFrom = hTab) and (Integer(nm^.code) = TCN_SELCHANGE) then
            ActivateDoc(Integer(SendMessageW(hTab, TCM_GETCURSEL, 0, 0)));
        end;
        Exit;
      end;
    WM_BUILD_LINES:
      begin
        DrainBuildLines;
        Exit;
      end;
    WM_BUILD_DONE:
      begin
        BuildDone(DWORD(WP));
        Exit;
      end;
    WM_DEBUG_LINES:
      begin
        DrainDebugLines;
        Exit;
      end;
    WM_DEBUG_DONE:
      begin
        DebugChannelDone(DWORD(WP));
        Exit;
      end;
    WM_TIMER:
      begin
        if WP = ID_TIMER_DBG then
          DebugWatchdogTick;
        Exit;
      end;
    WM_INITMENUPOPUP:
      begin
        if hMenuMain <> 0 then
        begin
          EnableMenuItem(hMenuMain, IDM_DBG_OVER,
            MF_BYCOMMAND or (Ord(not (DbgActive and DbgStopped)) * MF_GRAYED));
          EnableMenuItem(hMenuMain, IDM_DBG_IN,
            MF_BYCOMMAND or (Ord(not (DbgActive and DbgStopped)) * MF_GRAYED));
          EnableMenuItem(hMenuMain, IDM_DBG_OUT,
            MF_BYCOMMAND or (Ord(not (DbgActive and DbgStopped)) * MF_GRAYED));
          EnableMenuItem(hMenuMain, IDM_DBG_STOP,
            MF_BYCOMMAND or (Ord(not DbgActive) * MF_GRAYED));
          EnableMenuItem(hMenuMain, IDM_DBG_CLEARBP,
            MF_BYCOMMAND or (Ord(Length(Breakpoints) = 0) * MF_GRAYED));
          if AutoCompleteEnabled then
            CheckMenuItem(hMenuMain, IDM_AUTOC_TOGGLE, MF_BYCOMMAND or MF_CHECKED)
          else
            CheckMenuItem(hMenuMain, IDM_AUTOC_TOGGLE, MF_BYCOMMAND or MF_UNCHECKED);
          if ParamHintEnabled then
            CheckMenuItem(hMenuMain, IDM_CALLTIP_TOGGLE, MF_BYCOMMAND or MF_CHECKED)
          else
            CheckMenuItem(hMenuMain, IDM_CALLTIP_TOGGLE, MF_BYCOMMAND or MF_UNCHECKED);
        end;
        Exit;
      end;
    WM_SETCURSOR:
      begin
        if LoWord(LP) = HTCLIENT then
        begin
          GetCursorPos(pt);
          ScreenToClient(Wnd, pt);
          r := SplitterRect;
          if PtInRect(r, pt) then
          begin
            SetCursor(LoadCursor(0, IDC_SIZENS));
            Result := 1;
            Exit;
          end;
        end;
      end;
    WM_LBUTTONDOWN:
      begin
        pt.X := SmallInt(LoWord(LP));
        pt.Y := SmallInt(HiWord(LP));
        r := SplitterRect;
        if PtInRect(r, pt) then
        begin
          Dragging := True;
          SetCapture(Wnd);
        end;
        Exit;
      end;
    WM_MOUSEMOVE:
      begin
        if Dragging then
        begin
          GetClientRect(Wnd, r);
          GetWindowRect(hStatus, r);
          n := r.Bottom - r.Top;                 { 상태줄 높이 }
          GetClientRect(Wnd, r);
          OutH := r.Bottom - n - SmallInt(HiWord(LP)) - S(2);
          DoLayout;
        end;
        Exit;
      end;
    WM_LBUTTONUP:
      begin
        if Dragging then
        begin
          Dragging := False;
          ReleaseCapture;
        end;
        Exit;
      end;
    WM_DROPFILES:
      begin
        hd := HDROP(WP);
        n := Integer(DragQueryFileW(hd, UINT(-1), nil, 0));
        for i := 0 to n - 1 do
        begin
          DragQueryFileW(hd, i, @buf[0], Length(buf));
          OpenFile(UnicodeString(PWideChar(@buf[0])));
        end;
        DragFinish(hd);
        Exit;
      end;
    WM_CLOSE:
      begin
        if DbgActive then DebugStop;
        if BuildBusy then StopCapture;
        if not CloseAllOk then Exit;
        SaveWindowState;
        DestroyWindow(Wnd);
        Exit;
      end;
    WM_DESTROY:
      begin
        PostQuitMessage(0);
        Exit;
      end;
  end;
  Result := DefWindowProcW(Wnd, AMsg, WP, LP);
end;

{ ---------------------------------------------------------------- 시작 }

function LoadSci: Boolean;
begin
  hSciDll := LoadLibraryW(PWideChar(AppDir + 'Scintilla.dll'));
  if hSciDll = 0 then hSciDll := LoadLibraryW(PWideChar(AppDir + 'SciLexer.dll'));
  Result := hSciDll <> 0;
  if not Result then Exit;
  hLexDll := LoadLibraryW(PWideChar(AppDir + 'Lexilla.dll'));
  CreateLexerFn := nil;
  if hLexDll <> 0 then
    Pointer(CreateLexerFn) := GetProcAddress(hLexDll, 'CreateLexer');
  if not Assigned(CreateLexerFn) then
    Pointer(CreateLexerFn) := GetProcAddress(hSciDll, 'CreateLexer');
end;

procedure MakeFonts;
begin
  UIFont := CreateFontW(-MulDiv(9, Dpi, 72), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
    OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_DONTCARE,
    'Segoe UI');
  CodeFont := CreateFontW(-MulDiv(9, Dpi, 72), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET,
    OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, FIXED_PITCH or FF_MODERN,
    'Consolas');
end;

procedure RunIDE;
var
  wc: WNDCLASSW;
  icc: TINITCOMMONCONTROLSEX;
  dc: HDC;
  m: TMsg;
  i, x, y, w, h: Integer;
  cmdShow: Integer;
  modBuf: array[0..1023] of WideChar;
  argv: PPWideChar;
  argc: LongInt;
begin
  GetModuleFileNameW(0, @modBuf[0], Length(modBuf));
  AppDir := DirOf(UnicodeString(PWideChar(@modBuf[0]))) + '\';
  ProfileAppDir := DirOf(AppDir);
  SettingsPath := AppDir + 'ide.ini';
  OrigPath := GetEnvW('PATH');
  dc := GetDC(0);
  Dpi := GetDeviceCaps(dc, LOGPIXELSX);
  ReleaseDC(0, dc);
  if Dpi < 96 then Dpi := 96;

  ShowSplash(Dpi);
  SplashStatus('Scintilla 에디터 로드 중...', 8);
  if not LoadSci then
  begin
    CloseSplash(0);
    MessageBoxW(0, 'Scintilla.dll 을(를) 찾을 수 없습니다.' + #13#10 +
      'MultiIDE.exe 와 같은 폴더에 Scintilla.dll(필요하면 Lexilla.dll 포함)을 넣어 주세요.' + #13#10 +
      '(exe 와 DLL 의 비트수(32/64)가 같아야 합니다. 자세한 내용은 README.md)',
      'MultiIDE', MB_OK or MB_ICONERROR);
    Exit;
  end;

  SplashStatus('설정과 프로필 읽는 중...', 22);
  LoadSettings;
  AutoCompleteEnabled := Settings.GetInt('Editor', 'AutoComplete', 1) <> 0;
  ParamHintEnabled := Settings.GetInt('Editor', 'ParamHint', 1) <> 0;
  LoadFindHistory;
  OutH := S(Settings.GetInt('Window', 'OutH', 170));
  LoadProfiles(AppDir + 'profiles');
  MakeFonts;
  for i := 0 to High(Profiles) do
  begin
    SplashStatus('컴파일러 찾는 중: ' + Profiles[i].Name, 30 + (i * 55) div Length(Profiles));
    ResolveExe(Profiles[i], SavedExe(Profiles[i]));
  end;
  SplashStatus('아이콘과 창 만드는 중...', 90);
  hIconBig := MakeAppIcon(32);
  hIconSm := MakeAppIcon(16);

  icc.dwSize := SizeOf(icc);
  icc.dwICC := ICC_TAB_CLASSES or ICC_BAR_CLASSES or ICC_STANDARD_CLASSES;
  InitCommonControlsEx(icc);

  FillChar(wc, SizeOf(wc), 0);
  wc.style := CS_HREDRAW or CS_VREDRAW;
  wc.lpfnWndProc := @WndProc;
  wc.hInstance := HInstance;
  wc.hCursor := LoadCursor(0, IDC_ARROW);
  wc.hIcon := hIconBig;
  wc.hbrBackground := HBRUSH(COLOR_BTNFACE + 1);
  wc.lpszClassName := CLS_MAIN;
  RegisterClassW(wc);

  x := Integer(CW_USEDEFAULT);
  y := Integer(CW_USEDEFAULT);
  w := S(1100);
  h := S(720);
  if Settings.GetInt('Window', 'Width', 0) > 200 then
  begin
    x := Settings.GetInt('Window', 'Left', x);
    y := Settings.GetInt('Window', 'Top', y);
    w := Settings.GetInt('Window', 'Width', w);
    h := Settings.GetInt('Window', 'Height', h);
    if (x < -2000) or (x > GetSystemMetrics(SM_CXSCREEN) - 100) then x := Integer(CW_USEDEFAULT);
    if (y < -2000) or (y > GetSystemMetrics(SM_CYSCREEN) - 100) then y := Integer(CW_USEDEFAULT);
  end;
  hMain := CreateWindowExW(0, CLS_MAIN, 'MultiIDE', WS_OVERLAPPEDWINDOW or WS_CLIPCHILDREN,
    x, y, w, h, 0, 0, HInstance, nil);
  if hMain = 0 then
  begin
    CloseSplash(0);
    Exit;
  end;
  SendMessageW(hMain, WM_SETICON, ICON_BIG, LPARAM(hIconBig));
  SendMessageW(hMain, WM_SETICON, ICON_SMALL, LPARAM(hIconSm));

  MakeAccel;
  FillCombo;
  DoLayout;
  if Settings.GetInt('Window', 'Maximized', 0) <> 0 then cmdShow := SW_SHOWMAXIMIZED
  else cmdShow := SW_SHOWNORMAL;
  CloseSplash(1500);
  ShowWindow(hMain, cmdShow);
  UpdateWindow(hMain);

  if Length(Profiles) = 0 then
    AddOut('profiles 폴더에서 프로필(.ini)을 찾지 못했습니다: ' + AppDir + 'profiles', 3);

  argc := 0;
  argv := CommandLineToArgvW(GetCommandLineW, @argc);
  if argv <> nil then
  begin
    for i := 1 to argc - 1 do
      OpenFile(UnicodeString(argv[i]));
    LocalFree(HLOCAL(argv));
  end;
  if Length(Docs) = 0 then NewFile;

  while GetMessageW(m, 0, 0, 0) do
  begin
    { 모덜리스 찾기/줄 이동 대화상자의 Tab/Enter/Esc 처리 }
    if ((hFindDlg <> 0) and IsDialogMessageW(hFindDlg, m)) or
      ((hGotoDlg <> 0) and IsDialogMessageW(hGotoDlg, m)) then
      Continue;
    if TranslateAcceleratorW(hMain, hAccel, m) = 0 then
    begin
      TranslateMessage(m);
      DispatchMessageW(m);
    end;
  end;
end;

end.
