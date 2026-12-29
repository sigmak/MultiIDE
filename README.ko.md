# MultiIDE

[English](README.md) | [한국어](README.ko.md)

> **상태: 개발 재개 — 16단계, 버전 0.16.1**
> 5단계까지 중단됐던 프로젝트를 다시 이어서 개발 중입니다. 완성된 제품은 아닙니다.
> 알려진 한계는 [11. 현재 한계](#11-현재-한계-다음-단계)를 먼저 확인하세요.

Delphi 스타일의 **Windows 전용** 경량 IDE입니다. 하나의 에디터와 폼 디자이너로
여러 언어의 콘솔/GUI 프로그램을 만들고, 각 언어의 실제 컴파일러로 빌드·실행합니다.

- **에디터**: Scintilla 기반, 탭, 구문 강조, 자동완성, 파라미터 힌트, 찾기/바꾸기, 북마크, UTF-8/ANSI 자동 판별
- **빌드/실행**: 컴파일러 프로필(`profiles/*.ini`) 기반, 오류 줄 더블클릭·F8로 위치 점프
- **폼 디자이너**: 툴박스 + 디자인 화면 + 속성 검사기, 다중 선택, 복사/붙여넣기, 실행 취소
- **코드 생성**: 폼 모델(`.mfm`)에서 언어별 소스 생성, 사용자 코드는 건드리지 않음
- **배포 exe**: Python(PyInstaller), Java(jpackage)용 배포 파일 만들기
- **디버거**: gdb 연동(FPC/gfortran/FreeBASIC), pdb 연동(Python), jdb 연동(Java), 중단점·스텝 실행·변수/호출 스택 표시
- **지원 컴파일러**: FPC, FreeBASIC, Borland C/C++ 5.5, g95, gfortran,
  OpenCOBOL/GnuCOBOL, Java(JDK), Python 3, C#/.NET Framework, VB.NET/.NET Framework

순수 Win32 API(Free Pascal, LCL 없음)로 작성했고 에디터는
Scintilla입니다. 새 프로젝트 마법사로 `.mproj` 프로젝트 파일과
src/obj/bin 하위 폴더를 갖춘 프로젝트 폴더를 만들 수 있고,
파일 하나만 열어 컴파일하는 방식도 그대로 쓸 수 있습니다.

## 빠른 시작

1. Windows용 [Free Pascal](https://www.freepascal.org/) 3.2.x를 설치합니다.
2. 이 폴더에서 `build.bat`을 실행해 `MultiIDE.exe`를 만듭니다.
3. exe와 **같은 비트수(32/64)**의 `Scintilla.dll`(필요하면 `Lexilla.dll`)을
   exe 옆에 둡니다. DLL은 이 저장소에 포함되어 있지 않습니다.
4. `MultiIDE.exe`를 실행하고, `samples/`의 `.mfm` 파일을 열어 폼 디자이너를 확인합니다.

자세한 빌드·사용법은 아래 문서를 참고하세요.

## 1. 빌드

FPC 3.2.x(Windows)가 설치되어 있어야 합니다.

```
build.bat          (릴리스, 작은 exe)
build.bat debug    (디버그)
```

32비트 FPC로 빌드하면 32비트 exe, 64비트 FPC(`ppcx64`)로 빌드하면 64비트 exe가 만들어집니다.

## 2. Scintilla DLL 준비 (필수)

`MultiIDE.exe`와 **같은 폴더**에 넣습니다. **exe와 DLL의 비트수(32/64)가 같아야 합니다.**

- `Scintilla.dll` — https://www.scintilla.org/ (Scintilla 5.x 배포 zip의 `bin` 폴더)
- `Lexilla.dll` — https://www.scintilla.org/Lexilla.html (구문 강조용 렉서. 없으면 강조 없이 동작)
- 렉서가 내장된 구버전 `SciLexer.dll`도 `Scintilla.dll`이 없을 때 대신 사용합니다.

## 3. 사용법

| 키 | 동작 |
|---|---|
| Ctrl+N / O / S / W | 새 파일 / 열기 / 저장 / 탭 닫기 |
| F7 | 빌드 |
| F9 | 빌드 후 실행 |
| Ctrl+F9 | 실행만 |
| **Ctrl+F7** | **배포용 exe 만들기** (Python, Java — 아래 7장) |
| Ctrl+F2 | 빌드 중지 |
| F8 | 다음 오류/경고 위치로 이동 |
| **F5** | **디버그 시작/계속** (아래 8장) |
| F10 / F11 / Shift+F11 | 스텝 오버 / 스텝 인 / 스텝 아웃 |
| Shift+F5 | 디버깅 중지 |
| Ctrl+B | 중단점 설정/해제 (줄 번호 옆 여백 클릭도 가능) |
| **Ctrl+Space** | **자동완성 표시** (아래 9장) |
| **Ctrl+F / Ctrl+H** | **찾기 / 바꾸기** (아래 10장) |
| F3 / Shift+F3 | 다음 / 이전 찾기 |
| Ctrl+G | 줄 이동 |
| Alt+F2 / F2 / Shift+F2 | 북마크 설정·해제 / 다음 / 이전 북마크 |

- 상단 콤보박스에서 컴파일러를 고르면 현재 파일의 구문 강조와 빌드/실행 명령이 그 프로필로 바뀝니다. 파일을 열면 확장자로 자동 선택됩니다.
- 컴파일러는 `profiles\*.ini`의 `Candidates`(와일드카드 지원)와 PATH에서 자동으로 찾습니다. 못 찾으면 처음 빌드할 때 exe 위치를 물어보고, `도구 > 컴파일러 경로 지정`으로 바꿀 수 있습니다. 경로는 `ide.ini`에 저장됩니다.
- 출력창의 오류 줄을 **더블클릭**하면 해당 파일/줄로 이동합니다. 오류는 빨강, 경고는 주황으로 표시됩니다.
- 파일을 창에 끌어다 놓아도 열립니다. 인코딩은 UTF-8이 아니면 ANSI(시스템 코드페이지)로 자동 판별하고, 저장 시 원래 인코딩을 유지합니다.
- 컴파일러 실행 중에도 화면은 멈추지 않습니다(별도 스레드).

## 4. 프로필 (`profiles\*.ini`)

컴파일러를 추가하려면 INI 파일 하나만 복사해서 고치면 됩니다. 메뉴 `도구 > 프로필 다시 읽기`로 재시작 없이 반영됩니다.

| 키 | 설명 |
|---|---|
| `Name`, `Exts` | 표시 이름, 확장자(`;` 구분) |
| `Exe`, `Candidates` | 컴파일러 파일명, 후보 경로(`;` 구분, `*`와 `%환경변수%` 사용 가능) |
| `Build`, `Run` | 명령 템플릿 (`{flags}` = 소스의 `MIDE:FLAGS=` 값, 없으면 프로필 `Flags`) |
| `CodeGen`, `CodeExt` | 폼 코드 생성기 id, 생성 소스 확장자(없으면 `Exts`의 첫 항목) |
| `RunGui` | 소스에 `MIDE:GUI=1`이 있을 때 쓰는 실행 명령 (javaw/pythonw 등) |
| `Pause` | `auto`(콘솔 exe면 실행 후 대기), `1`, `0` |
| `ErrRe`, `ErrFile`, `ErrLine`, `ErrCol` | 오류 줄 정규식과 파일/줄/열 그룹 번호 |
| `Lexer`, `Keywords0..3`, `Style.*` | 구문 강조(Lexilla 렉서 이름, 키워드, 스타일 번호) |
| `Debugger`, `DebugBuild` | 디버거 종류(`gdb`/`pdb`/`jdb`), 디버그 정보 포함 빌드 명령 (아래 8장) |
| `DebugExe`, `DebugCandidates` | 디버거 실행 파일명과 후보 경로(`{exedir}`/`{exeroot}` 치환 가능) |

명령 템플릿에서 쓸 수 있는 자리표시자: `{exe}` `{exedir}` `{exeroot}` `{appdir}`(= MultiIDE.exe 폴더) `{file}` `{dir}` `{name}` `{out}`(= 소스와 같은 폴더의 `이름.exe`).

기본 제공 프로필: FPC, FreeBASIC, Borland C/C++ 5.5, g95, gfortran, **OpenCOBOL/GnuCOBOL**, Java(JDK), Python 3, **C#(.NET Framework), VB.NET(.NET Framework)**.
- g95는 개발이 중단되어 gfortran을 함께 넣었습니다.
- BCC 5.5는 `Build`에서 `-I`/`-L`을 직접 지정하므로 `bcc32.cfg` 설정이 필요 없습니다.
- Python의 "빌드"는 문법 검사(`py_compile`)입니다.
- **OpenCOBOL/GnuCOBOL**(`cobc`): 콘솔 프로그램용이며 폼은 지원하지 않습니다. 기본은 고정 형식(`-x`)이고, 자유 형식 소스는 첫 줄에 `*> MIDE:FLAGS=-x -free`를 넣으세요. 오류는 `파일:줄: error:` 형식으로 인식되어 더블클릭/F8로 이동합니다.


## 5. 폼 디자이너

컴파일러 콤보박스에서 폼 지원 컴파일러(FPC, FreeBASIC, BCC 5.5, gfortran, Java, Python, C#, VB.NET)를 고르고 `파일 > 새 폼`(Ctrl+Shift+N)을 누릅니다. (프로필에 `CodeGen=` 항목이 없는 컴파일러(g95, OpenCOBOL)는 폼을 지원하지 않습니다.)

화면 구성은 왼쪽 **툴박스**, 가운데 **디자인 화면**, 오른쪽 **속성 검사기**입니다.

| 동작 | 방법 |
|---|---|
| 컴포넌트 추가 | 툴박스에서 종류 선택 → 폼 위를 클릭 |
| 이동 / 크기 조절 | 드래그 / 8개 핸들 드래그 (8px 격자에 맞춤). 폼 크기는 폼 빈 곳을 선택한 뒤 오른쪽/아래 핸들 |
| 속성 편집 | 오른쪽 목록에서 항목 클릭 → 입력 → Enter(적용) / Esc(취소). Boolean 속성은 True/False 드롭다운(더블클릭하면 토글) |
| 미세 이동 | 방향키(1px), Shift+방향키(8px) |
| **다중 선택** | Shift/Ctrl+클릭으로 추가·해제, 빈 곳에서 **드래그해 영역 선택**, Ctrl+A 모두 선택. 선택한 것들은 함께 이동/삭제/방향키 이동 |
| **복사 / 잘라내기 / 붙여넣기 / 복제** | Ctrl+C / X / V / D (다른 폼으로도 붙여넣기 가능. 붙여넣기 때 이름은 자동으로 새로 정해지고 이벤트 연결은 비워짐) |
| **앞/뒤 순서** | PageUp / PageDown (Ctrl을 같이 누르면 맨 앞 / 맨 뒤). **순서 = 겹침 순서 = 탭 순서** |
| 삭제 | Delete |
| 실행 취소 / 다시 실행 | Ctrl+Z / Ctrl+Y |
| **이벤트 핸들러 만들기** | 컴포넌트를 **더블클릭** → 핸들러 골격을 소스에 추가하고 그 위치로 이동 |
| 폼 ↔ 소스 전환 | **F12** |

### 속성 검사기와 이벤트 탭

속성은 카테고리 헤더(**Design / Layout / Appearance / Behavior / Data**, Custom 컴포넌트는 **Custom** 추가)로 묶여 표시됩니다. 행을 선택하면 목록 아래 설명 영역에 그 속성의 설명이 나옵니다. 읽기 전용 정보 행으로 컴포넌트 **Type**, **Tab order**(겹침 순서 인덱스), **Parent**(소속 틀)를 보여주고, 폼을 선택하면 컴포넌트 수·핸들러 수·백엔드를 보여줍니다. 숫자 속성은 범위를 검증합니다(예: FontSize는 0 = 기본, 그 외 6–72).

새 속성은 기본값과 다를 때만 `.mfm`에 저장되므로 기존 파일과 호환됩니다.

| 속성 | 기본값 | 생성 코드 적용 |
|---|---|---|
| `Enabled` | True | Win32 `EnableWindow`, Python `config(state='disabled')`, Java `setEnabled(false)`, .NET `Enabled = false` |
| `Visible` | True | Win32 `ShowWindow(SW_HIDE)`, Python `place_forget()`, Java `setVisible(false)`, .NET `Visible = false`. 디자인 화면에서는 점선과 "숨김" 표시로 보입니다 |
| `FontSize` | 0 (기본) | pt 크기: Win32 `CreateFont` + `WM_SETFONT`, Python `config(font=...)`, Java `Font`, .NET `Font` |
| `ForeColor` / `BackColor` | (기본) | `#RRGGBB` 또는 색상 이름(`red`, `navy` 등). 행을 더블클릭하면 색상 선택 대화상자가 열립니다. .NET `ForeColor`/`BackColor`, Java `setForeground`/`setBackground`, Python `config(fg=/bg=)`. **Win32 계열은 미적용**(해당 백엔드에서는 행이 숨겨집니다) |
| `FontName` / `FontBold` | (기본) / False | FontSize와 함께 전 백엔드에 적용 |
| `TextAlign` | Left | Left/Center/Right 드롭다운. Button/Label/Edit/Memo/CheckBox/RadioButton/RichText/LinkLabel (Python/Java는 Memo/RichText 제외) |
| `Items` | (없음) | ListBox/ComboBox/CheckedListBox 항목을 `\|`로 구분. 예: `Apple\|Banana`. Win32 `LB_ADDSTRING`/`CB_ADDSTRING`, Python `insert`/`values`, Java 리스트 모델/`addItem`, .NET `Items.Add` |
| `ReadOnly` | False | Edit/Memo/RichText/MaskedTextBox/ComboBox. ComboBox는 드롭다운 목록 전용이 됩니다 |
| `MaxLength` | 0 (제한 없음) | Edit/Memo/RichText/MaskedTextBox (Python은 Edit만 `validatecommand`, Java는 `DocumentFilter`, Win32는 `EM_LIMITTEXT`) |
| `TabStop` | True | Win32는 `WS_TABSTOP` 제거, Python `takefocus=0`, Java `setFocusable(false)`, .NET `TabStop = false` |

속성창에는 현재 백엔드가 적용할 수 있는 속성만 표시됩니다. 한계: Python에서는 `state`/`font`/`fg`/`bg` 옵션이 없는 위젯(틀, 일부 ttk 위젯)은 해당 속성을 조용히 무시하고, ReadOnly인 Memo/RichText는 `state='disabled'`가 됩니다. Java에서는 글꼴이 GroupBox 제목 테두리의 글꼴까지는 바꾸지 못합니다. Win32 계열 NumericUpDown은 버디 Edit와 업다운 양쪽에 Enabled/Visible을 적용하고, Java 스크롤페인 컨트롤은 스크롤페인에도 적용합니다.

**이벤트** 탭은 현재 백엔드가 연결할 수 있는 이벤트를 행 목록으로 보여줍니다(핸들러 이름 편집 가능, 연결된 행은 연결됨 표시). 이벤트 행을 더블클릭하면 그 핸들러를 만들거나(기본 이름 `컴포넌트_이벤트`, 대표 이벤트는 기존 `컴포넌트Click`/`컴포넌트Change` 유지) 소스로 이동합니다. 핸들러 이름을 비우면 연결이 해제됩니다. 폼을 선택하면 폼 이벤트 **Load**와 **Closing**이 나옵니다. 기존 `.mfm` 파일은 그대로 동작합니다: 기존 단일 `Handler=`가 대표 이벤트이고, 추가 이벤트는 `Events=DoubleClick=이름;KeyDown=이름`, 폼 이벤트는 `[Form]` 절의 `Events=`로 저장됩니다.

| 이벤트 | .NET (C#/VB.NET) | Java | Python | Win32 계열 |
|---|---|---|---|---|
| 대표 이벤트 (Click/TextChanged/SelectedIndexChanged/ValueChanged/CheckedChanged/Change) | ● | ● | ● | ● |
| Click, DoubleClick | ● | ● (MouseListener) | ● (`<Button-1>`, `<Double-Button-1>`) | ◐ 알림 코드가 있는 종류만 (Button/CheckBox/Radio/Label/ListBox/ComboBox/TreeView/ListView) |
| TextChanged, SelectedIndexChanged, ValueChanged, CheckedChanged | ● | ● | ● | ◐ ComboBox `CBN_EDITCHANGE`, TreeView/ListView/TabControl 선택, CheckBox/RadioButton `BN_CLICKED` (코드로 체크를 바꿔도 불리지 않음) |
| ItemCheck (CheckedListBox 전용) | ● (`ItemCheck`, 선택 변경은 별도 `SelectedIndexChanged`) | – | – | – |
| KeyDown, KeyPress | ● | ● (KeyListener) | ● (`<KeyPress>`, `<Key>`) | – (서브클래싱 필요) |
| MouseEnter, MouseLeave | ● | ● | ● (`<Enter>`, `<Leave>`) | – |
| GotFocus, LostFocus | ● (`Enter`/`Leave`) | ● (FocusListener) | ● (`<FocusIn>`, `<FocusOut>`) | ◐ Edit/Memo/RichText/ListBox/ComboBox 포커스 알림 |
| 폼 Load, Closing | ● (`Load`/`FormClosing`) | ● (`windowOpened`/`windowClosing`) | ● (`after(0)`, `WM_DELETE_WINDOW`) | ● (`WM_CREATE`/`WM_CLOSE`) |

GroupBox, Panel, ProgressBar, DateTimePicker, Custom은 컴포넌트 이벤트가 없습니다. 핸들러 골격은 사용자 영역에 정의가 없을 때만 추가되므로 기존 핸들러 본문은 건드리지 않습니다.

**GroupBox / Panel은 "틀"입니다.** 다른 컴포넌트를 담는 부모가 아니라 뒤쪽에 깔리는 그림 요소라서(항상 맨 뒤에 추가됩니다), 틀을 옮길 때 안쪽 컴포넌트는 따라 움직이지 않습니다(.NET 백엔드는 예외: 틀 안의 컨트롤이 실제 자식이 되어 실행 시에는 함께 움직입니다). 틀과 안쪽 컴포넌트를 함께 옮기려면 **영역 선택**으로 한꺼번에 선택하세요. (영역 선택은 틀이 영역 안에 완전히 들어올 때만 틀을 선택합니다.)

### 파일 구조
- `Form1.mfm` — 언어 중립 폼 모델(INI 형식). 디자이너가 읽고 씁니다.
- `Form1.pas`, `.py`, `.bas`, `.c`, `.f90`, `.java`, `.cs`, `.vb` — 생성되는 소스. 저장(Ctrl+S)할 때마다 갱신됩니다.

소스 안의 `MIDE:HEAD:BEGIN` ~ `MIDE:HEAD:END` 구간만 디자이너가 다시 만듭니다. **그 바깥(핸들러 본문, uses 절 등)은 건드리지 않습니다.** 이 표식을 지우면 자동 갱신이 중단되고 경고가 뜹니다. 이벤트 핸들러는 소스에 정의가 없을 때만 추가되며, 컴포넌트를 지워도 핸들러 코드는 남습니다.

### 컴포넌트와 언어별 지원 범위

툴박스에는 **현재 폼의 컴파일러가 지원하는 컴포넌트만** 표시됩니다.

| 컴포넌트 | 이벤트 | FPC / FreeBASIC / BCC(C) / gfortran | Python | Java | C# / VB.NET |
|---|---|:-:|:-:|:-:|:-:|
| Button, Label, Edit, Memo, CheckBox, ListBox, ComboBox | Click / Change | ● | ● | ● | ● |
| GroupBox, Panel (틀) | 없음 | ● | ● | ● | ●(실제 컨테이너) |
| RadioButton | Click | ● | ● | ● | ● |
| ProgressBar | 없음 | ● | ● | ● | ● |
| TrackBar | Change | ● | ● | ● | ● |
| TreeView | Change | ● | ● | ● | ● |
| DateTimePicker | 없음 | ● | – | ● | ● |
| ListView (열 이름은 쉼표로 구분) | Change | ● | ● | ● (JTable) | ● |
| TabControl (탭 이름은 쉼표로 구분) | Change | ● | ● | ● | ● |
| NumericUpDown | Change | ● | ● | ● | ● |
| RichText | Change | ● | ● | ● | ● |
| DataGridView (열 이름은 쉼표로 구분, .NET 전용) | Change | – | – | – | ● |
| PictureBox (.NET 전용) | Click | – | – | – | ● |
| MaskedTextBox (`Mask` 속성, .NET 전용) | Change | – | – | – | ● |
| CheckedListBox (.NET 전용) | Change | – | – | – | ● |
| LinkLabel (.NET 전용) | Click | – | – | – | ● |
| MonthCalendar (.NET 전용) | Change | – | – | – | ● |
| **Custom** (DLL/OCX/외부 컨트롤) | 없음 | ● | ● | ● | ● |

- ProgressBar/TrackBar/NumericUpDown은 속성 검사기에서 `Value`와 `Max`를 정합니다.
- 연속으로 놓은 RadioButton은 한 그룹입니다(순서 = PageUp/PageDown 순서). .NET에서는 같은 컨테이너(폼 또는 틀) 안의 라디오가 한 그룹입니다.
- Win32 계열(FPC/FreeBASIC/C/gfortran)은 ProgressBar, TrackBar, TreeView, ListView, TabControl, DateTimePicker, NumericUpDown이 쓰는 공용 컨트롤을 위해 `InitCommonControls`를 자동으로 호출합니다. gfortran은 `-lcomctl32`가 필요하며 `MIDE:AUTOFLAGS` 지시문으로 자동 추가됩니다.
- Win32 계열의 ListView 열과 TabControl 탭은 `Caption`의 쉼표 목록으로 실행 시 생성됩니다. NumericUpDown은 버디 Edit 방식이라 `h<이름>`이 Edit 핸들(`GetCtlText`/`SetCtlText` 사용 가능), `h<이름>UpDown`이 업다운 핸들이며, 이벤트는 업다운의 `UDN_DELTAPOS`로 옵니다. RichText(`RichEdit20W`)가 있으면 생성 코드가 `riched20.dll`을 자동으로 로드합니다.
- .NET 전용 컨트롤 6종(DataGridView, PictureBox, MaskedTextBox, CheckedListBox, LinkLabel, MonthCalendar)은 C#/VB.NET 폼의 툴박스에만 표시됩니다. DataGridView의 `Caption`은 열 이름(쉼표 구분), MaskedTextBox의 `Caption`은 `Mask` 문자열(예: `0000-00-00`)입니다. 샘플은 `samples/NetControls_cs.mfm`, Win32 4종 샘플은 `samples/Win32Controls_fpc.mfm`을 참고하세요.

### .NET (C# / VB.NET) 백엔드

- **Windows에 기본 포함된 `csc.exe` / `vbc.exe`(.NET Framework 4)를 그대로 씁니다.** 별도 설치가 필요 없습니다(`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\`).
- WinForms 코드를 생성합니다. **GroupBox/Panel 안에 완전히 들어오는 컨트롤은 실제 자식 컨트롤**이 되어(위치는 자동으로 상대 좌표로 변환) 틀을 옮기면 같이 움직입니다.
- 이벤트 핸들러는 `void Button1Click()` (C#) / `Sub Button1Click()` (VB) 형식입니다.
- .NET 전용 컨트롤의 대표 이벤트는 DataGridView=`SelectionChanged`, MaskedTextBox=`TextChanged`, CheckedListBox=`SelectedIndexChanged`(항목 체크는 별도 `ItemCheck` 이벤트 행), LinkLabel=`LinkClicked`, MonthCalendar=`DateChanged`, PictureBox=`Click`에 연결됩니다. CheckBox/RadioButton의 대표 이벤트는 `Click`이 아닌 실제 `CheckedChanged`이고, TreeView의 대표 이벤트는 `AfterSelect`에 연결되는 `SelectedIndexChanged` 하나뿐입니다(중복 행 없음). Java는 `ItemListener`, Python은 변수 `trace_add`를 써서 코드로 체크를 바꿔도 불리고, Win32 계열은 `BN_CLICKED`만 봅니다.
- 소스 맨 위 `MIDE:FLAGS=/target:winexe ...`가 GUI 프로그램 옵션입니다. 콘솔 프로그램으로 바꾸려면 `/target:exe`로 고치세요.

### Custom 컴포넌트: DLL / OCX / 외부 컨트롤 추가

툴박스에서 **Custom**을 놓고 속성 검사기에서 다음을 채웁니다.

| 속성 | Win32 계열 (FPC/FreeBASIC/C/gfortran) | .NET | Java | Python |
|---|---|---|---|---|
| `Class` | 윈도우 클래스 이름 | 컨트롤 형식의 전체 이름 | 클래스 이름 | `모듈.클래스` |
| `Library` | 만들기 전에 `LoadLibrary` 할 DLL | 참조할 어셈블리 경로(`/r:`로 자동 추가) | – | – |
| `Style` | 16진수 스타일(`WS_CHILD|WS_VISIBLE`은 자동 포함) | – | – | – |
| `Text / ProgID` | 윈도우 텍스트 | `Text` | – | – |

- **일반 DLL 컨트롤(윈도우 클래스)**: 예) `Class=RichEdit20W`, `Library=riched20.dll`, `Style=50A10004`. 샘플 `Controls_fpc.mfm` 참고. 배포할 때는 DLL을 exe 옆에 두고 `Library`에는 파일 이름만 적으세요.
- **ActiveX(OCX)**: `Class=AtlAxWin`, `Text`에 **CLSID 또는 ProgID**(예: `{8856F961-340A-11D0-A96B-00C04FD705A2}`)를 적습니다. 생성 코드가 `atl.dll`의 `AtlAxWinInit`를 호출해 컨트롤을 올려 줍니다(FPC/FreeBASIC/C). OCX는 먼저 등록되어 있어야 합니다. **메서드/속성 호출(IDispatch)은 생성하지 않으므로** 필요하면 코드로 직접 COM을 사용해야 합니다. .NET 쪽 OCX(AxHost 래퍼)와 gfortran의 AtlAxWin은 지원하지 않습니다.
- **.NET 외부 컨트롤**: `Class=Namespace.MyControl`, `Library=C:\경로\MyControls.dll`.
- 디자인 화면에서는 점선 상자와 클래스 이름으로 표시됩니다.

`도구` 메뉴의 보조 기능 (PowerShell 사용):

| 메뉴 | 동작 |
|---|---|
| OCX/DLL 등록 (regsvr32) | 관리자 권한을 요청해 `regsvr32`로 등록 |
| OCX/DLL 컨트롤 정보 조회 | 레지스트리에서 CLSID / ProgID / 경로를 찾아 출력창에 표시 |
| .NET 어셈블리에서 컨트롤 찾기 | 어셈블리 안의 `Control` 파생 형식 이름을 출력창에 표시 → `Class`에 붙여넣기 |

### 언어별 생성 방식

| 컴파일러 | 생성 방식 | 컨트롤 텍스트 읽기/쓰기 (핸들러 안에서) |
|---|---|---|
| FPC | Win32 API 직접 호출 (LCL 없음). `hEdit1` = HWND, 핸들러 `procedure Button1Click(Sender: HWND);` | `GetCtlText(hEdit1)` / `SetCtlText(hEdit1, '...')` |
| FreeBASIC | Win32 API 직접 호출. 핸들러 `sub Button1Click(byval sender as HWND)` | `GetCtlText(hEdit1)` / `SetCtlText(hEdit1, "...")` (ANSI 문자열) |
| BCC 5.5 (C) | C89 + Win32 API. 핸들러 `static void Button1Click(HWND sender)` | `GetCtlText(hEdit1, buf, 256)` / `SetCtlText(hEdit1, L"...")` (와이드 문자) |
| gfortran | ISO_C_BINDING + Win32 API. 핸들러 `subroutine Button1Click()` (모듈 `mide_handlers` 안) | `GetCtlText(hEdit1)` / `SetCtlText(hEdit1, '...')` / `MsgBox('내용', '제목')` |
| Java | Swing (`setBounds` 절대 배치). 핸들러 `void Button1Click()` (클래스 안) | `Edit1.getText()` / `Edit1.setText("...")` |
| C# / VB.NET | WinForms (`csc`/`vbc`). 핸들러 `void Button1Click()` / `Sub Button1Click()` | `Edit1.Text` / `Edit1.Text = "..."` |
| Python | tkinter (`place` 배치). 핸들러 `def Button1Click():` | `Edit1.get()` / `Edit1.insert(0, "...")` |

모든 생성 코드는 한글 등 비ASCII 문자를 `\uXXXX`/UTF-16 코드 단위로 내보내는 방식(Python 제외)이라 소스 파일 인코딩과 컴파일러의 문자셋 설정에 영향을 받지 않습니다.

**규칙과 주의점**
- 소스 맨 위의 `MIDE:FLAGS=...`는 빌드 옵션(프로필의 `{flags}` 자리), `MIDE:GUI=1`은 "GUI 프로그램이니 실행 후 대기하지 말 것"이라는 표시입니다. 지우거나 바꿔도 됩니다(예: FreeBASIC 콘솔 프로그램으로 바꾸려면 `-s gui` 제거).
- **Java**: 공개 클래스 이름은 폼 이름이고, 파일 이름과 같아야 합니다. 처음 저장할 때 파일 이름으로 폼 이름이 정해지므로, 그 뒤에 속성 검사기에서 폼 이름을 바꾸지 마세요.
- **gfortran**: 소스는 자유 형식 `.f90`으로 생성됩니다. 다른 백엔드와 달리 소스 아래쪽(`MIDE:TAIL:BEGIN~END`)도 디자이너가 다시 만듭니다. 핸들러는 `mide_handlers` 모듈 안의 `! MIDE:STUBS` 줄 위에 추가됩니다. **g95는 폼을 지원하지 않습니다**(필요한 Fortran 2003 기능이 없음).
- **BCC 5.5**: 비주얼 스타일 매니페스트가 없어 컨트롤이 클래식 모양으로 보입니다. BCC 5.5 자체가 아니라 C89 엄격 모드의 gcc로 검증했습니다.
- FPC는 `appstyles.res`(비주얼 스타일)를 `templates` 폴더에서 소스 폴더로 자동 복사합니다.

### 앱 아이콘

기본 제공 컴파일러 10개 모두 고유 아이콘(`templates/icons/*.ico`, 16~256px 멀티사이즈, 각 언어/컴파일러의 공식 로고 형태)이 있습니다. 폼으로 만든 GUI 프로그램은 그 컴파일러의 아이콘이 창 아이콘과 exe 파일 아이콘 양쪽에 표시되고, g95와 OpenCOBOL/GnuCOBOL 콘솔 프로그램도 exe에 컴파일러 아이콘이 붙습니다.

| 컴파일러 | exe 아이콘 | 창 아이콘 |
|---|---|---|
| FPC | `appstyles.res`에 아이콘+매니페스트 포함, `{$R appstyles.res}` | `LoadIcon(HInstance, MAKEINTRESOURCE(1))` |
| FreeBASIC | 빌드 명령에 `app.rc` 추가(fbc가 리소스 컴파일) | `LoadIcon(..., 1)` |
| BCC 5.5 (C) | 빌드 명령에 `app.res` 추가 | `LoadIcon(hInst, MAKEINTRESOURCE(1))` |
| gfortran | 빌드 명령에 `app.res` 추가(MinGW ld가 링크) | `LoadIconW(..., 1)` |
| g95 | 빌드 명령에 `templates/icons/g95.res` 추가(MinGW 링커) | 해당 없음(콘솔 전용) |
| C# / VB.NET | `/win32icon:"{icon}"` — 프로필 `Icon=` 키의 `csharp.ico`/`vbnet.ico` (콘솔 빌드에도 붙음) | exe에 박힌 아이콘을 `Icon.ExtractAssociatedIcon`으로 읽어 폼에 설정 |
| Java | 배포용 exe(jpackage) `--icon java.ico` | `app.png`(`icons/java.png` 복사본)를 `setIconImage`로 설정 (배포 시 jar에도 포함) |
| Python | 배포용 exe(PyInstaller) `--icon python.ico` | 소스 옆 `app.ico`를 `iconbitmap`으로 설정 (배포 시 `python.ico`를 `--add-data`로 포함) |
| OpenCOBOL / GnuCOBOL | cobc `-Q`로 링크 단계에 `templates/icons/cobol.res` 전달 | 해당 없음(콘솔 전용) |

- 아이콘 원본은 `templates/icons/`에 컴파일러별로 있습니다(`fpc.ico`, `freebasic.ico`, `bcc.ico`, `g95.ico`, `gfortran.ico`, `java.ico`+`java.png`, `python.ico`, `cobol.ico`, `csharp.ico`, `vbnet.ico`). 프로필 `Icon=` 키(`{icon}` 자리표시자)로 선택됩니다. 바꾸려면 해당 파일을 교체하고 같은 폴더에서 리소스를 다시 만드세요: `windres -O res -i fpc-appstyles.rc -o fpc-appstyles.res`, `windres -O res -i bcc.rc -o bcc.res`, `windres -O res -i gfortran.rc -o gfortran.res`, `windres -O res -i g95.rc -o g95.res`, `windres -O res -i cobol.rc -o cobol.res` (MinGW windres 또는 llvm-windres).
- 폼 소스를 동기화할 때 컴파일러별 파일(`appstyles.res`/`app.rc`+`app.ico`/`app.res`/`app.png`/`app.ico` 이름으로 복사)이 소스 폴더로 자동 복사됩니다. 아이콘 파일이 없으면 빌드 명령에서 아이콘 인자를 자동으로 빼므로 빌드는 깨지지 않습니다.
- 아이콘 출처: C#, VB.NET, Java, Python, C++(BCC), Fortran, COBOL 로고는 [devicon](https://github.com/devicons/devicon)(MIT, © 2015 konpa)이며, COBOL 워드마크는 작은 크기에서도 보이도록 남색 타일에 흰색으로 배치했습니다. g95는 통용되는 자체 로고가 없어 Fortran “F” 타일(fortran-lang 로고, MIT)을 황갈색으로 바꾸고 “95” 배지를 붙여 gfortran과 구분했습니다. FPC 치타 발바닥 마크는 [Simple Icons](https://github.com/simple-icons/simple-icons)(CC0 1.0 파일), FreeBASIC 말 로고는 Andre Victor의 [Fblogo.gif](https://commons.wikimedia.org/wiki/File:Fblogo.gif)(CC BY-SA 3.0)를 가공했습니다. 모든 로고는 각 소유자의 상표이며, 컴파일러 식별 용도로만 사용합니다. 보증을 의미하지 않습니다.
- 탐색기 아이콘 캐시 때문에 이미 있던 exe는 아이콘이 바로 안 바뀔 수 있습니다. 파일 이름을 바꾸거나 탐색기를 다시 시작하면 반영됩니다.

## 6. 시작 화면과 정보 창

IDE를 시작하면 로고와 함께 **진행 상황**(에디터 로드, 프로필 읽기, 컴파일러 찾기)이 표시됩니다. `도움말 > 정보`에서 버전, 빌드 날짜, 빌드한 컴파일러, Scintilla/Lexilla 위치, **컴파일러별 감지 결과**(● 찾음 / ○ 찾지 못함)를 볼 수 있습니다.

## 7. 배포용 exe 만들기 (Python / Java)

FPC, FreeBASIC, C, gfortran은 빌드(F7) 결과가 이미 exe입니다. Python과 Java는 `Ctrl+F7`(`빌드 > 배포용 exe 만들기`)로 exe를 만듭니다. 처음 한 번 안내 창이 뜨고, 결과 위치와 크기가 출력창에 표시됩니다.

| | 도구 | 결과 | 크기 |
|---|---|---|---|
| Python | PyInstaller (없으면 `pip install pyinstaller` 자동 실행, 인터넷 필요) | 소스 폴더의 `이름.exe` **단일 파일** | 약 10~15MB (tkinter 포함) |
| Java | `jpackage` (JDK 16 이상) | `dist\이름\이름.exe` + 런타임 **폴더** (폴더 전체를 배포) | 약 50MB (`java.desktop`만 포함) |

- 소스 맨 위에 `MIDE:GUI=1`이 있으면 콘솔 창이 없는 exe로, 없으면 콘솔 exe로 만듭니다.
- 중간 파일은 소스 폴더의 `build` 폴더에 생기며 지워도 됩니다.
- Java에서 `java.sql` 같은 다른 모듈을 쓰면 `profiles\50-java.ini`의 `Pack` 줄에서 `--add-modules java.desktop`을 `--add-modules java.desktop,java.sql`처럼 고치세요. 명령은 프로필에서 마음대로 바꿀 수 있습니다.
- 이 기능은 프로필의 `Pack`, `PackOut`, `PackGui`, `PackConsole`, `PackNote`, `PackDone` 항목으로 정의되어 있어 다른 컴파일러에도 추가할 수 있습니다.

## 8. 디버거 (gdb / pdb / jdb)

FPC, gfortran, FreeBASIC 프로필은 **gdb**로, Python 프로필은 **pdb**로,
Java 프로필은 **jdb**로 디버깅할 수 있습니다.
디버거 실행 파일은 컴파일러 설치 폴더, 프로필의 `DebugCandidates` 후보 경로, PATH 순으로 찾습니다.
찾지 못하면 안내 창이 뜨며, 후보 경로는 `profiles\*.ini`에서 바꿀 수 있습니다.

| 키 | 동작 |
|---|---|
| Ctrl+B 또는 여백 클릭 | 중단점 설정/해제 (빨간 점 표시) |
| **F5** | 디버그 빌드 후 디버깅 시작 / 중단 상태에서는 계속 |
| F10 / F11 / Shift+F11 | 스텝 오버 / 스텝 인 / 스텝 아웃 |
| Shift+F5 | 디버깅 중지 |

- F5를 누르면 저장 → 디버그 빌드(프로필의 `DebugBuild`: FPC `-g -O-`, gfortran `-g -O0`,
  FreeBASIC `-g`, Java `javac -g`) → 디버거 실행 → 중단점 삽입 → 대상 실행 순서로 진행됩니다.
- 중단점에서 멈추면 해당 파일/줄로 이동하고 노란 화살표로 현재 실행 줄을 표시합니다.
  출력창에 **[호출 스택]**과 **[변수]**가 표시되며, 호출 스택 줄을 더블클릭하면 그 위치로 이동합니다.
- 대상 프로그램의 콘솔 출력은 출력창에 함께 표시됩니다. 단, 대상 프로그램에
  키보드 입력을 보내는 기능은 아직 없습니다.
- 실행 중에 새로 건 중단점은 다음 중단 시점부터 적용됩니다.
- Python은 디버그 빌드 없이 F5로 바로 `python -X utf8 -u -m pdb`를 실행합니다.
  pdb 첫 프롬프트를 받은 뒤 중단점/계속/스텝/수집 명령을 프롬프트 경계마다
  하나씩 보내며, 디버거 응답이 10초 이상 없으면 출력창에 안내가 표시됩니다.
  중단 시 지역 변수(dunder 이름 제외, 값은 200자까지)와 호출 스택이 출력창에 표시됩니다.
  예외로 중단되면 F5(계속)를 눌렀을 때 프로그램이 재시작됩니다(pdb 동작).
- Java는 `javac -g` 디버그 빌드 후 JDK의 `jdb`를 실행합니다(javac와 같은
  폴더에서 먼저 찾습니다). jdb 첫 프롬프트를 받은 뒤 중단점/실행/스텝/수집
  명령을 프롬프트 경계마다 하나씩 보내며, 중단 시 `where`와 `locals`로
  호출 스택과 지역 변수를 표시합니다. jdb와 대상 프로그램의 출력 인코딩은
  UTF-8로 맞춥니다.
  - jdb 중단점은 파일 경로가 아니라 **클래스명 기준**입니다. 클래스명은
    파일명(확장자 제외)과 패키지 선언으로 유도하므로, 파일명과 다른 이름의
    비공개 클래스 안 중단점은 걸리지 않습니다. 패키지가 있으면
    `패키지.클래스`로 걸고, 클래스 파일은 소스 폴더 아래 패키지 폴더에
    생깁니다.
  - JDK 내부 클래스 등으로 스텝 인하면 소스 파일을 찾을 수 없어 위치
    표시를 생략하고 호출 스택/변수만 표시합니다.
  - 예외로 중단되면 F5(계속)를 눌렀을 때 프로그램이 종료됩니다.
- 테스트용 샘플: `samples/DebugTest_fpc.pas`, `samples/DebugTest_py.py`,
  `samples/DebugTest_java.java` (반복문/함수 안에 중단점을 걸어 보세요).
- C#/VB.NET, BCC 5.5, g95, OpenCOBOL/GnuCOBOL은 디버거를 지원하지
  않습니다(디버그 시작 시 안내).
- 설계 검토 문서는 `docs/debugger-review.md` 참고.

## 9. 자동완성과 파라미터 힌트

단어를 2자 이상 입력하면 후보 팝업이 자동으로 뜹니다. **Ctrl+Space**로
언제든 직접 부를 수도 있습니다(접두사가 없어도 됩니다).

- 후보는 현재 프로필의 키워드(`profiles/*.ini`의 `Keywords0`~`Keywords3`),
  현재 문서에 등장하는 식별자, 그리고 대응하는 폼 문서가 열려 있으면
  폼/컴포넌트/이벤트 핸들러 이름(Win32 백엔드는 `h<이름>` 핸들 변수 포함)에서
  모읍니다.
- 대소문자를 구분하지 않는 접두사 매칭이며, 후보는 정렬되어 최대 200개까지
  표시됩니다. 입력 중인 단어 자체는 후보에서 제외됩니다.
- ↑/↓로 고르고 Enter/Tab으로 확정하면 현재 단어만 교체됩니다.
  Esc로 취소하고, 공백이나 구두점을 입력하면 팝업이 닫힙니다.
- 문자열과 주석 안에서는 팝업이 뜨지 않습니다.
- 자동 팝업은 `도구 > 자동완성 자동 표시`로 켜고 끌 수 있으며(기본 켜짐),
  설정은 `ide.ini`의 `[Editor] AutoComplete`에 저장됩니다.
  꺼도 Ctrl+Space 수동 호출은 동작합니다.
- 큰 파일에서 매 입력마다 전체를 스캔하지 않도록 후보를 캐시합니다
  (문서/프로필/폼 변경 시, 또는 1초 간격으로 갱신). 2MB보다 큰 문서는
  식별자 스캔을 생략하고 키워드와 폼 이름만 후보로 씁니다.
- 언어 서버 기반이 아니라 단어 수집 방식이라, 멤버/타입 정보나
  다른 파일의 심볼은 나오지 않습니다. 식별자는 ASCII 기준입니다
  (COBOL은 `end-if`처럼 하이픈이 든 단어도 하나로 취급합니다).

함수 이름 뒤에 `(`를 입력하면 **파라미터 힌트**(콜팁)가 떠서 시그니처를
보여 주고, 쉼표를 입력할 때마다 현재 파라미터가 강조됩니다.
자동완성으로 함수 이름을 확정한 뒤 `(`를 입력해도 이어서 뜹니다.

- 시그니처는 현재 문서에 정의된 함수/메서드(Pascal `procedure`/`function`,
  Python `def`, Java/C#/C 계열 메서드 선언, VB/FreeBASIC `Sub`/`Function`,
  Fortran `subroutine`/`function`)에서 먼저 찾고, 없으면 내장 표를 봅니다.
  내장 표에는 FPC RTL(`WriteLn`, `Format` 등), Python 내장(`print`, `len`,
  `range`, `open` 등), C#/VB.NET(`Console.WriteLine`, `MessageBox.Show` 등),
  Java(`System.out.println` 등), C(`printf` 등) 자주 쓰는 함수가 들어 있습니다.
- 중첩 호출에서는 가장 안쪽 호출의 힌트가 뜨고, `)`를 입력하면 바깥
  호출로 돌아갑니다. 문자열/주석 안의 괄호와 쉼표는 세지 않습니다.
- Esc를 누르거나 커서가 호출 밖으로 나가면 닫힙니다. 자동완성 팝업이
  뜨면 힌트는 닫히고, 쉼표나 괄호를 입력하면 다시 나타납니다.
- `도구 > 파라미터 힌트 표시`로 켜고 끌 수 있으며(기본 켜짐), 설정은
  `ide.ini`의 `[Editor] ParamHint`에 저장됩니다.
- 오버로드가 여럿이면 현재 인자 위치를 받을 수 있는 시그니처를 우선합니다.
  다른 파일에 정의된 함수는 찾지 못합니다.

## 10. 찾기/바꾸기, 줄 이동, 북마크

**Ctrl+F**(찾기) 또는 **Ctrl+H**(바꾸기)로 모덜리스 대화상자가 열립니다.
편집하면서 대화상자를 열어 둔 채로 반복해 찾을 수 있고, Esc나 닫기 버튼으로
닫으면 편집기로 포커스가 돌아갑니다. 선택한 텍스트가 있으면 찾을 내용의
초기값이 됩니다.

- **다음 찾기 / 이전 찾기** 버튼과 **F3 / Shift+F3**으로 이동합니다.
  문서 끝에 닿으면 처음으로(이전 찾기는 끝으로) 순환하며, 순환했다는
  안내가 상태줄과 대화상자에 표시됩니다. 대화상자를 닫아도 F3으로
  마지막 찾은 문자열을 계속 찾을 수 있습니다.
- 옵션은 **대소문자 구분**, **단어 단위**, **정규식**입니다. 정규식은
  Scintilla의 POSIX 방식이라 `( )`가 캡처 그룹이고, 바꿀 내용에서
  `\1`처럼 참조할 수 있습니다.
- **바꾸기**는 현재 선택이 찾을 내용과 일치할 때만 교체하고 다음을 찾으며,
  일치하지 않으면 다음 위치만 찾습니다. **모두 바꾸기**는 교체한 개수를
  표시하고, 전체가 실행 취소 한 번으로 되돌아갑니다.
- 최근 찾은/바꾼 문자열은 각 10개까지 대화상자 콤보에 남고
  `ide.ini`의 `[Find]`에 저장됩니다.
- 정규식이 잘못됐거나 찾을 수 없으면 그 사실을 표시합니다. 정규식의
  문자 클래스 등은 바이트 단위라 한글 패턴에서는 주의가 필요합니다.

**Ctrl+G**로 줄 번호를 입력해 이동합니다. 전체 줄 수보다 큰 번호는
마지막 줄로 이동합니다.

**북마크**는 줄 번호 옆 여백에 파란 책갈피로 표시됩니다(중단점은 빨간 원,
여백 클릭은 중단점 설정/해제입니다).

- **Alt+F2** 설정/해제, **F2** 다음 북마크, **Shift+F2** 이전 북마크
  (끝에 닿으면 순환), 편집 메뉴에서 모두 해제할 수 있습니다.
- 북마크는 문서(탭)별로 따로 유지되고, 탭을 전환하면 그 문서의
  북마크가 복원됩니다. 편집으로 줄이 밀리면 마커 위치를 따라갑니다.

## 11. 현재 한계 (다음 단계)

- 빌드는 프로젝트의 메인 파일(또는 현재 파일 하나)을 컴파일합니다.
  여러 소스 파일을 한 번에 묶는 다중 파일 빌드는 아직 제한적입니다.
- 틀(GroupBox/Panel)은 안쪽 컴포넌트를 부모로 담지 않습니다. 정렬(맞춤)/같은 크기 맞추기 명령은 아직 없습니다.
- **VB.NET 생성기는 컴파일러(`vbc`)가 없는 환경에서 작성되어 컴파일 검증을 하지 못했습니다.** 오류가 나면 알려 주세요. (C#은 Mono의 `mcs`로 컴파일·실행까지 확인했습니다.)
- BCC 5.5는 mingw gcc(C89)로 검증했고, 공용 컨트롤(`commctrl.h`)을 쓰는 코드는 BCC 5.5의 `import32.lib`에 `comctl32`가 포함된 환경을 가정합니다.
- 이번 단계의 PowerShell 도구(OCX 정보 조회, .NET 컨트롤 찾기)와 시작 화면/정보 창은 이 환경에서 실행해 보지 못했습니다.
- 자동완성은 언어 서버가 아닌 단어 수집 방식입니다(위 9장). 디버거는 gdb(FPC/gfortran/FreeBASIC), pdb(Python), jdb(Java)를 지원하며, 대상 프로그램 입력 전송과 조사식은 아직 없습니다.
- 6단계에서 추가한 Win32 ListView/TabControl/NumericUpDown/RichText 생성 코드와 .NET 전용 컨트롤 6종은 아직 실제 Windows 환경에서 충분히 검증되지 않았습니다.

## 12. 저장소 구조

| 경로 | 내용 |
|---|---|
| `MultiIDE.pas` | 프로그램 진입점 |
| `uMain.pas` | 메인 창, 에디터, 메뉴, 빌드/실행 연결 |
| `uDesigner.pas` | 폼 디자이너(툴박스, 디자인 화면, 속성 검사기) |
| `uCodeGen.pas` | 폼 모델 → 언어별 소스 코드 생성기 |
| `uFormModel.pas` | 언어 중립 폼 모델(`.mfm`) |
| `uProfile.pas` | 컴파일러 프로필 로드와 명령어 치환 |
| `uBuild.pas` | 컴파일러를 별도 스레드에서 실행 |
| `uDebug.pas` | 디버거(gdb MI / pdb / jdb) 양방향 채널과 응답 파서 |
| `uComplete.pas` | 자동완성 후보 수집/매칭, 파라미터 힌트 시그니처 파싱 (순수 함수) |
| `uFind.pas` | 찾기/바꾸기 범위 계획, 기록, 북마크 목록 계산 (순수 함수) |
| `uSci.pas` | Scintilla 메시지/상수 정의 |
| `uSplash.pas` | 시작 화면, 정보 창, 앱 아이콘(GDI 직접 그리기) |
| `uIni.pas`, `uUtil.pas` | INI 파서, 파일/인코딩/경로 유틸 |
| `profiles/` | 컴파일러 프로필(INI). 파일 하나를 추가하면 컴파일러를 늘릴 수 있습니다 |
| `samples/` | 언어별 폼 샘플(`.mfm`), COBOL 콘솔 샘플, 디버거 테스트 샘플 |
| `docs/` | 설계 검토 문서 |
| `README.md`, `README.ko.md` | 영어(기본)/한국어 README |
| `templates/` | 컴파일러별 앱 아이콘(`icons/*.ico`, `icons/java.png`)과 생성 프로그램용 리소스(`icons/*.rc`/`icons/*.res`, `appstyles.manifest`) |
| `app.rc`, `app.manifest`, `app.res` | MultiIDE 자체의 매니페스트 리소스 |

`app.res`와 `templates/appstyles.res`는 각각 옆의 `.rc`/`.manifest`에서 만든
미리 컴파일된 리소스입니다. 리소스 컴파일러 없이 `build.bat`만으로 빌드할 수
있도록 저장소에 함께 둡니다. 실행 중 생기는 `ide.ini`(컴파일러 경로 등 개인 설정),
빌드 산출물(`obj/`, `*.exe`, `*.ppu` 등)과 Scintilla DLL은 `.gitignore`로 제외합니다.

## 13. 서드파티

- [Scintilla](https://www.scintilla.org/) / [Lexilla](https://www.scintilla.org/Lexilla.html)
  — 에디터 컴포넌트. DLL은 저장소에 포함하지 않으며, 각 사이트에서 받아
  exe 옆에 두어야 합니다.
- 각 컴파일러(FPC, JDK, Python 등)도 포함되어 있지 않으며 별도 설치가 필요합니다.

## 14. 라이선스

[MIT License](LICENSE)로 배포합니다. 저작권·허가 문구를 유지하면
자유롭게 사용·수정·재배포할 수 있습니다.
