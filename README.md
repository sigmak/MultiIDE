# MultiIDE

[English](README.md) | [한국어](README.ko.md)

> **Status: development resumed — stage 16, version 0.16.1**
> This project was paused at stage 5 and is now being developed again. It is not a finished product.
> Please check the known limitations in [11. Current limitations](#11-current-limitations-next-steps) first.

A Delphi-style, **Windows-only** lightweight IDE. With a single editor and form designer
you can build console/GUI programs in several languages and build and run them
with each language's real compiler.

- **Editor**: Scintilla-based, tabs, syntax highlighting, autocomplete, parameter hints, find/replace, bookmarks, automatic UTF-8/ANSI detection
- **Build/run**: compiler profiles (`profiles/*.ini`), double-click an error line or press F8 to jump to it
- **Form designer**: toolbox + design surface + property inspector, multi-selection, copy/paste, undo
- **Code generation**: generates per-language source from a form model (`.mfm`) without touching user code
- **Distributable exe**: packaging for Python (PyInstaller) and Java (jpackage)
- **Debugger**: gdb integration (FPC/gfortran/FreeBASIC), pdb integration (Python), jdb integration (Java), breakpoints, stepping, variables/call stack display
- **Supported compilers**: FPC, FreeBASIC, Borland C/C++ 5.5, g95, gfortran,
  OpenCOBOL/GnuCOBOL, Java (JDK), Python 3, C#/.NET Framework, VB.NET/.NET Framework

Written in pure Win32 API (Free Pascal, no LCL), with Scintilla as
the editor. A new-project wizard creates a project folder with a
`.mproj` project file and `src`/`obj`/`bin` subfolders; single
files can still be opened and compiled on their own.

## Quick start

1. Install [Free Pascal](https://www.freepascal.org/) 3.2.x for Windows.
2. Run `build.bat` in this folder to build `MultiIDE.exe`.
3. Put `Scintilla.dll` (and `Lexilla.dll` if needed) with the **same bitness (32/64)**
   as the exe next to the exe. The DLLs are not included in this repository.
4. Run `MultiIDE.exe` and open a `.mfm` file from `samples/` to see the form designer.

See the documentation below for detailed build and usage instructions.

## 1. Building

FPC 3.2.x (Windows) must be installed.

```
build.bat          (release, small exe)
build.bat debug    (debug)
```

Building with 32-bit FPC produces a 32-bit exe; building with 64-bit FPC (`ppcx64`) produces a 64-bit exe.

## 2. Preparing the Scintilla DLLs (required)

Put them in the **same folder** as `MultiIDE.exe`. **The exe and the DLLs must have the same bitness (32/64).**

- `Scintilla.dll` — https://www.scintilla.org/ (the `bin` folder of the Scintilla 5.x distribution zip)
- `Lexilla.dll` — https://www.scintilla.org/Lexilla.html (lexers for syntax highlighting; without it, the editor works without highlighting)
- The older `SciLexer.dll` with built-in lexers is also used as a fallback when `Scintilla.dll` is missing.

## 3. Usage

| Key | Action |
|---|---|
| Ctrl+N / O / S / W | New file / open / save / close tab |
| F7 | Build |
| F9 | Build and run |
| Ctrl+F9 | Run only |
| **Ctrl+F7** | **Build distributable exe** (Python, Java — see section 7) |
| Ctrl+F2 | Stop build |
| F8 | Jump to next error/warning |
| **F5** | **Start/continue debugging** (see section 8) |
| F10 / F11 / Shift+F11 | Step over / step into / step out |
| Shift+F5 | Stop debugging |
| Ctrl+B | Toggle breakpoint (clicking the margin next to the line numbers also works) |
| **Ctrl+Space** | **Show autocomplete** (see section 9) |
| **Ctrl+F / Ctrl+H** | **Find / replace** (see section 10) |
| F3 / Shift+F3 | Find next / previous |
| Ctrl+G | Go to line |
| Alt+F2 / F2 / Shift+F2 | Toggle bookmark / next / previous bookmark |

- Choosing a compiler in the combo box at the top switches the current file's syntax highlighting and build/run commands to that profile. Opening a file selects it automatically by extension.
- Compilers are found automatically via `Candidates` in `profiles\*.ini` (wildcards supported) and PATH. If one is not found, the IDE asks for the exe location on first build, and you can change it via `Tools > Specify compiler path`. Paths are saved in `ide.ini`.
- **Double-clicking** an error line in the output window jumps to that file/line. Errors are shown in red and warnings in orange.
- You can also drag and drop files onto the window to open them. Encoding is auto-detected as ANSI (system code page) if not UTF-8, and the original encoding is preserved on save.
- The UI does not freeze while a compiler runs (separate thread).

## 4. Profiles (`profiles\*.ini`)

To add a compiler, just copy one INI file and edit it. Use the `Tools > Reload profiles` menu to apply changes without restarting.

| Key | Description |
|---|---|
| `Name`, `Exts` | Display name, extensions (`;`-separated) |
| `Exe`, `Candidates` | Compiler file name, candidate paths (`;`-separated, `*` and `%environment variables%` allowed) |
| `Build`, `Run` | Command templates (`{flags}` = the source's `MIDE:FLAGS=` value, or the profile `Flags` if absent) |
| `CodeGen`, `CodeExt` | Form code generator id, generated source extension (defaults to the first `Exts` entry) |
| `RunGui` | Run command used when the source has `MIDE:GUI=1` (javaw/pythonw, etc.) |
| `Pause` | `auto` (wait after running if it is a console exe), `1`, `0` |
| `ErrRe`, `ErrFile`, `ErrLine`, `ErrCol` | Error-line regex and file/line/column group numbers |
| `Lexer`, `Keywords0..3`, `Style.*` | Syntax highlighting (Lexilla lexer name, keywords, style numbers) |
| `Debugger`, `DebugBuild` | Debugger kind (`gdb`/`pdb`/`jdb`), build command with debug info (see section 8) |
| `DebugExe`, `DebugCandidates` | Debugger executable name and candidate paths (`{exedir}`/`{exeroot}` substitution allowed) |

Placeholders available in command templates: `{exe}` `{exedir}` `{exeroot}` `{appdir}` (= the MultiIDE.exe folder) `{file}` `{dir}` `{name}` `{out}` (= `name.exe` in the same folder as the source).

Bundled profiles: FPC, FreeBASIC, Borland C/C++ 5.5, g95, gfortran, **OpenCOBOL/GnuCOBOL**, Java (JDK), Python 3, **C# (.NET Framework), VB.NET (.NET Framework)**.
- g95 is discontinued, so gfortran is included alongside it.
- BCC 5.5 specifies `-I`/`-L` directly in `Build`, so no `bcc32.cfg` setup is needed.
- Python's "build" is a syntax check (`py_compile`).
- **OpenCOBOL/GnuCOBOL** (`cobc`): for console programs; forms are not supported. The default is fixed format (`-x`); for free-format sources, put `*> MIDE:FLAGS=-x -free` on the first line. Errors are recognized in `file:line: error:` form and can be jumped to by double-click/F8.


## 5. Form designer

Choose a form-capable compiler (FPC, FreeBASIC, BCC 5.5, gfortran, Java, Python, C#, VB.NET) in the compiler combo box and press `File > New Form` (Ctrl+Shift+N). (Compilers whose profile has no `CodeGen=` entry (g95, OpenCOBOL) do not support forms.)

The layout is the **toolbox** on the left, the **design surface** in the middle, and the **property inspector** on the right.

| Action | How |
|---|---|
| Add component | Select a kind in the toolbox → click on the form |
| Move / resize | Drag / drag the 8 handles (snaps to an 8px grid). Resize the form by selecting empty form area and dragging the right/bottom handles |
| Edit property | Click an item in the right-hand list → type → Enter (apply) / Esc (cancel). Boolean properties use a True/False dropdown (double-click toggles) |
| Nudge | Arrow keys (1px), Shift+arrow keys (8px) |
| **Multi-select** | Shift/Ctrl+click to add/remove, **drag on empty area to rubber-band select**, Ctrl+A to select all. Selected components move/delete/nudge together |
| **Copy / cut / paste / duplicate** | Ctrl+C / X / V / D (pasting into another form works too; pasted components get fresh names automatically and their event wiring is cleared) |
| **Z-order** | PageUp / PageDown (with Ctrl: bring to front / send to back). **Order = stacking order = tab order** |
| Delete | Delete |
| Undo / redo | Ctrl+Z / Ctrl+Y |
| **Create event handler** | **Double-click** a component → a handler skeleton is added to the source and the editor jumps to it |
| Form ↔ source | **F12** |

### Property inspector and Events tab

Properties are grouped under category headers (**Design / Layout / Appearance / Behavior / Data**, plus **Custom** for Custom components). Selecting a row shows its description in the area below the list. Read-only information rows show the component **Type**, **Tab order** (z-order index) and **Parent** frame; selecting the form shows the component and handler counts and the backend. Numeric properties validate their range (for example FontSize is 0 = default, or 6–72).

New properties, saved in the `.mfm` only when they differ from the default (so existing files stay compatible):

| Property | Default | Applied in generated code |
|---|---|---|
| `Enabled` | True | Win32 `EnableWindow`, Python `config(state='disabled')`, Java `setEnabled(false)`, .NET `Enabled = false` |
| `Visible` | True | Win32 `ShowWindow(SW_HIDE)`, Python `place_forget()`, Java `setVisible(false)`, .NET `Visible = false`. Shown dotted with a "숨김" (hidden) mark on the design surface |
| `FontSize` | 0 (default) | Point size: Win32 `CreateFont` + `WM_SETFONT`, Python `config(font=...)`, Java `Font`, .NET `Font` |
| `ForeColor` / `BackColor` | (default) | `#RRGGBB` or a color name (`red`, `navy`, ...). Double-click the row for the ChooseColor dialog. .NET `ForeColor`/`BackColor`, Java `setForeground`/`setBackground`, Python `config(fg=/bg=)`. **Not applied in the Win32 family** (rows are hidden there) |
| `FontName` / `FontBold` | (default) / False | Combined with FontSize in all backends |
| `TextAlign` | Left | Left/Center/Right dropdown. Button/Label/Edit/Memo/CheckBox/RadioButton/RichText/LinkLabel (Memo/RichText excluded in Python/Java) |
| `Items` | (empty) | ListBox/ComboBox/CheckedListBox items separated by `\|`, e.g. `Apple\|Banana`. Win32 `LB_ADDSTRING`/`CB_ADDSTRING`, Python `insert`/`values`, Java list model/`addItem`, .NET `Items.Add` |
| `ReadOnly` | False | Edit/Memo/RichText/MaskedTextBox/ComboBox. ComboBox becomes drop-down-list only |
| `MaxLength` | 0 (no limit) | Edit/Memo/RichText/MaskedTextBox (Python: Edit only, via `validatecommand`; Java: `DocumentFilter`; Win32: `EM_LIMITTEXT`) |
| `TabStop` | True | Win32 removes `WS_TABSTOP`, Python `takefocus=0`, Java `setFocusable(false)`, .NET `TabStop = false` |

Only properties the current backend can apply are shown in the inspector. Limitations: in Python, widgets without a `state`/`font`/`fg`/`bg` option (frames, some ttk widgets) silently ignore those properties, and ReadOnly Memo/RichText becomes `state='disabled'`. In Java, the font does not change a GroupBox titled border's font. NumericUpDown in the Win32 family applies Enabled/Visible to both the buddy Edit and the up-down; Java scroll-pane controls apply Visible/Enabled to the scroll pane as well.

The **Events** tab lists every event the current backend can wire, one row per event with its handler name (editable; connected rows are marked 연결됨). Double-clicking an event row creates that handler (default name `Component_Event`, the primary event keeps the old `ComponentClick`/`ComponentChange` name) or jumps to it in the source. Clearing a handler name disconnects the event. Selecting the form shows the form events **Load** and **Closing**. Existing `.mfm` files keep working: the old single `Handler=` is the primary event, additional events are stored as `Events=DoubleClick=Name;KeyDown=Name`, and form events as `Events=` in the `[Form]` section.

| Event | .NET (C#/VB.NET) | Java | Python | Win32 family |
|---|---|---|---|---|
| Primary (Click/TextChanged/SelectedIndexChanged/ValueChanged/CheckedChanged/Change) | ● | ● | ● | ● |
| Click, DoubleClick | ● | ● (MouseListener) | ● (`<Button-1>`, `<Double-Button-1>`) | ◐ notification codes only (Button/CheckBox/Radio/Label/ListBox/ComboBox/TreeView/ListView) |
| TextChanged, SelectedIndexChanged, ValueChanged, CheckedChanged | ● | ● | ● | ◐ ComboBox `CBN_EDITCHANGE`, TreeView/ListView/TabControl selection, CheckBox/RadioButton `BN_CLICKED` (programmatic check changes do not fire) |
| ItemCheck (CheckedListBox only) | ● (`ItemCheck`; selection is the separate `SelectedIndexChanged`) | – | – | – |
| KeyDown, KeyPress | ● | ● (KeyListener) | ● (`<KeyPress>`, `<Key>`) | – (would need subclassing) |
| MouseEnter, MouseLeave | ● | ● | ● (`<Enter>`, `<Leave>`) | – |
| GotFocus, LostFocus | ● (`Enter`/`Leave`) | ● (FocusListener) | ● (`<FocusIn>`, `<FocusOut>`) | ◐ Edit/Memo/RichText/ListBox/ComboBox focus notifications |
| Form Load, Closing | ● (`Load`/`FormClosing`) | ● (`windowOpened`/`windowClosing`) | ● (`after(0)`, `WM_DELETE_WINDOW`) | ● (`WM_CREATE`/`WM_CLOSE`) |

GroupBox, Panel, ProgressBar, DateTimePicker, and Custom have no component events. Handler skeletons are added only when no definition exists in the user area, so existing handler bodies are never touched.

**GroupBox / Panel are "frames".** They are not parents that contain other components but graphic elements laid behind them (always added at the very back), so moving a frame does not move the components inside it (.NET backends are the exception: controls inside a frame become real children and move with it at runtime). To move a frame and its contents together, select them all with **rubber-band selection**. (Rubber-band selection only selects a frame when the frame lies completely inside the band.)

### File structure
- `Form1.mfm` — language-neutral form model (INI format). The designer reads and writes it.
- `Form1.pas`, `.py`, `.bas`, `.c`, `.f90`, `.java`, `.cs`, `.vb` — generated source. Refreshed on every save (Ctrl+S).

Only the `MIDE:HEAD:BEGIN` ~ `MIDE:HEAD:END` region of the source is regenerated by the designer. **Everything outside it (handler bodies, uses clauses, etc.) is left untouched.** Deleting these markers stops automatic refresh and shows a warning. Event handlers are added only when no definition exists in the source, and handler code remains even if the component is deleted.

### Components and per-language support

The toolbox shows **only the components the current form's compiler supports**.

| Component | Event | FPC / FreeBASIC / BCC(C) / gfortran | Python | Java | C# / VB.NET |
|---|---|:-:|:-:|:-:|:-:|
| Button, Label, Edit, Memo, CheckBox, ListBox, ComboBox | Click / Change | ● | ● | ● | ● |
| GroupBox, Panel (frame) | none | ● | ● | ● | ● (real container) |
| RadioButton | Click | ● | ● | ● | ● |
| ProgressBar | none | ● | ● | ● | ● |
| TrackBar | Change | ● | ● | ● | ● |
| TreeView | Change | ● | ● | ● | ● |
| DateTimePicker | none | ● | – | ● | ● |
| ListView (column names comma-separated) | Change | ● | ● | ● (JTable) | ● |
| TabControl (tab names comma-separated) | Change | ● | ● | ● | ● |
| NumericUpDown | Change | ● | ● | ● | ● |
| RichText | Change | ● | ● | ● | ● |
| DataGridView (column names comma-separated, .NET only) | Change | – | – | – | ● |
| PictureBox (.NET only) | Click | – | – | – | ● |
| MaskedTextBox (`Mask` property, .NET only) | Change | – | – | – | ● |
| CheckedListBox (.NET only) | Change | – | – | – | ● |
| LinkLabel (.NET only) | Click | – | – | – | ● |
| MonthCalendar (.NET only) | Change | – | – | – | ● |
| **Custom** (DLL/OCX/external control) | none | ● | ● | ● | ● |

- ProgressBar/TrackBar/NumericUpDown set `Value` and `Max` in the property inspector.
- Consecutively placed RadioButtons form one group (order = PageUp/PageDown order). In .NET, radios in the same container (form or frame) form one group.
- The Win32 family (FPC/FreeBASIC/C/gfortran) automatically calls `InitCommonControls` for the common controls used by ProgressBar, TrackBar, TreeView, ListView, TabControl, DateTimePicker, and NumericUpDown. gfortran needs `-lcomctl32`, added automatically via the `MIDE:AUTOFLAGS` directive.
- In the Win32 family, ListView columns and TabControl tabs are created at runtime from the comma list in `Caption`. NumericUpDown uses a buddy Edit, so `h<Name>` is the Edit handle (usable with `GetCtlText`/`SetCtlText`) and `h<Name>UpDown` is the up-down handle; events arrive via the up-down's `UDN_DELTAPOS`. If RichText (`RichEdit20W`) is present, the generated code loads `riched20.dll` automatically.
- The six .NET-only controls (DataGridView, PictureBox, MaskedTextBox, CheckedListBox, LinkLabel, MonthCalendar) appear only in the toolbox of C#/VB.NET forms. DataGridView's `Caption` is the column names (comma-separated) and MaskedTextBox's `Caption` is the `Mask` string (e.g. `0000-00-00`). See the samples `samples/NetControls_cs.mfm` and, for the four Win32 kinds, `samples/Win32Controls_fpc.mfm`.

### .NET (C# / VB.NET) backend

- **Uses the `csc.exe` / `vbc.exe` (.NET Framework 4) included with Windows as-is.** No separate installation is needed (`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\`).
- Generates WinForms code. **Controls lying completely inside a GroupBox/Panel become real child controls** (positions are converted to relative coordinates automatically), so they move with the frame.
- Event handlers are `void Button1Click()` (C#) / `Sub Button1Click()` (VB).
- Primary events of the .NET-only controls are wired to DataGridView=`SelectionChanged`, MaskedTextBox=`TextChanged`, CheckedListBox=`SelectedIndexChanged` (item checking is the separate `ItemCheck` event row), LinkLabel=`LinkClicked`, MonthCalendar=`DateChanged`, PictureBox=`Click`. CheckBox/RadioButton's primary event is the real `CheckedChanged` (not `Click`), and TreeView's is `SelectedIndexChanged` wired to `AfterSelect` (single row, no duplicate). In Java, CheckedChanged uses `ItemListener` and in Python a variable `trace_add`, so programmatic changes fire it too; the Win32 family only sees `BN_CLICKED`.
- `MIDE:FLAGS=/target:winexe ...` at the top of the source is the GUI program option. Change it to `/target:exe` for a console program.

### Custom component: adding DLL / OCX / external controls

Place a **Custom** component from the toolbox and fill in the following in the property inspector.

| Property | Win32 family (FPC/FreeBASIC/C/gfortran) | .NET | Java | Python |
|---|---|---|---|---|
| `Class` | Window class name | Full name of the control type | Class name | `module.Class` |
| `Library` | DLL to `LoadLibrary` before creation | Assembly path to reference (added as `/r:` automatically) | – | – |
| `Style` | Hexadecimal style (`WS_CHILD|WS_VISIBLE` included automatically) | – | – | – |
| `Text / ProgID` | Window text | `Text` | – | – |

- **Plain DLL control (window class)**: e.g. `Class=RichEdit20W`, `Library=riched20.dll`, `Style=50A10004`. See the sample `Controls_fpc.mfm`. When distributing, put the DLL next to the exe and write only the file name in `Library`.
- **ActiveX (OCX)**: `Class=AtlAxWin`, with a **CLSID or ProgID** in `Text` (e.g. `{8856F961-340A-11D0-A96B-00C04FD705A2}`). The generated code calls `AtlAxWinInit` from `atl.dll` to host the control (FPC/FreeBASIC/C). The OCX must be registered beforehand. **Method/property calls (IDispatch) are not generated**, so use COM directly in code if needed. OCX on the .NET side (AxHost wrapper) and AtlAxWin in gfortran are not supported.
- **.NET external control**: `Class=Namespace.MyControl`, `Library=C:\path\MyControls.dll`.
- On the design surface it is shown as a dotted box with the class name.

Helper features in the `Tools` menu (using PowerShell):

| Menu | Action |
|---|---|
| Register OCX/DLL (regsvr32) | Requests administrator rights and registers with `regsvr32` |
| Inspect OCX/DLL control info | Finds CLSID / ProgID / path in the registry and shows them in the output window |
| Find controls in .NET assembly | Shows the names of `Control`-derived types in the assembly in the output window → paste into `Class` |

### Code generation per language

| Compiler | Generation approach | Reading/writing control text (inside handlers) |
|---|---|---|
| FPC | Direct Win32 API calls (no LCL). `hEdit1` = HWND, handler `procedure Button1Click(Sender: HWND);` | `GetCtlText(hEdit1)` / `SetCtlText(hEdit1, '...')` |
| FreeBASIC | Direct Win32 API calls. Handler `sub Button1Click(byval sender as HWND)` | `GetCtlText(hEdit1)` / `SetCtlText(hEdit1, "...")` (ANSI strings) |
| BCC 5.5 (C) | C89 + Win32 API. Handler `static void Button1Click(HWND sender)` | `GetCtlText(hEdit1, buf, 256)` / `SetCtlText(hEdit1, L"...")` (wide characters) |
| gfortran | ISO_C_BINDING + Win32 API. Handler `subroutine Button1Click()` (inside module `mide_handlers`) | `GetCtlText(hEdit1)` / `SetCtlText(hEdit1, '...')` / `MsgBox('text', 'title')` |
| Java | Swing (absolute layout with `setBounds`). Handler `void Button1Click()` (inside the class) | `Edit1.getText()` / `Edit1.setText("...")` |
| C# / VB.NET | WinForms (`csc`/`vbc`). Handler `void Button1Click()` / `Sub Button1Click()` | `Edit1.Text` / `Edit1.Text = "..."` |
| Python | tkinter (`place` layout). Handler `def Button1Click():` | `Edit1.get()` / `Edit1.insert(0, "...")` |

All generated code emits non-ASCII characters such as Korean as `\uXXXX`/UTF-16 code units (except Python), so it is unaffected by source file encoding or the compiler's charset settings.

**Rules and caveats**
- `MIDE:FLAGS=...` at the top of the source is the build options (the profile's `{flags}` slot), and `MIDE:GUI=1` marks "this is a GUI program, do not wait after running". You may delete or change them (e.g. remove `-s gui` to turn a FreeBASIC program into a console program).
- **Java**: the public class name is the form name and must match the file name. The form name is set from the file name on first save, so do not rename the form in the property inspector afterwards.
- **gfortran**: source is generated as free-format `.f90`. Unlike other backends, the bottom of the source (`MIDE:TAIL:BEGIN~END`) is also regenerated by the designer. Handlers are added above the `! MIDE:STUBS` line inside the `mide_handlers` module. **g95 does not support forms** (it lacks the required Fortran 2003 features).
- **BCC 5.5**: there is no visual-styles manifest, so controls look classic. It was verified not with BCC 5.5 itself but with gcc in strict C89 mode.
- For FPC, `appstyles.res` (visual styles) is copied automatically from the `templates` folder to the source folder.

### Application icon

Each of the 10 bundled compilers has its own icon (`templates/icons/*.ico`, 16–256px multi-size, the recognised logo of each language/compiler). A GUI program made with forms shows that compiler's icon as both the window icon and the exe file icon; console programs from g95 and OpenCOBOL/GnuCOBOL also get their compiler icon on the exe.

| Compiler | Exe icon | Window icon |
|---|---|---|
| FPC | Icon + manifest in `appstyles.res`, `{$R appstyles.res}` | `LoadIcon(HInstance, MAKEINTRESOURCE(1))` |
| FreeBASIC | `app.rc` added to the build command (fbc compiles the resource) | `LoadIcon(..., 1)` |
| BCC 5.5 (C) | `app.res` added to the build command | `LoadIcon(hInst, MAKEINTRESOURCE(1))` |
| gfortran | `app.res` added to the build command (MinGW ld links it) | `LoadIconW(..., 1)` |
| g95 | `templates/icons/g95.res` added to the build command (MinGW linker) | n/a (console only) |
| C# / VB.NET | `/win32icon:"{icon}"` — `csharp.ico` / `vbnet.ico` from the profile `Icon=` key (also attached to console builds) | Reads the icon embedded in the exe with `Icon.ExtractAssociatedIcon` and sets it on the form |
| Java | Distributable exe (jpackage) `--icon java.ico` | Sets `app.png` (copied from `icons/java.png`) via `setIconImage` (also included in the jar when packaging) |
| Python | Distributable exe (PyInstaller) `--icon python.ico` | Sets `app.ico` next to the source via `iconbitmap` (`python.ico` included with `--add-data` when packaging) |
| OpenCOBOL / GnuCOBOL | `templates/icons/cobol.res` passed to the link phase with cobc `-Q` | n/a (console only) |

- Icon sources live in `templates/icons/` (`fpc.ico`, `freebasic.ico`, `bcc.ico`, `g95.ico`, `gfortran.ico`, `java.ico`+`java.png`, `python.ico`, `cobol.ico`, `csharp.ico`, `vbnet.ico`), selected per profile by the `Icon=` key (`{icon}` placeholder). To change one, replace that file and rebuild the matching resource in the same folder: `windres -O res -i fpc-appstyles.rc -o fpc-appstyles.res`, `windres -O res -i bcc.rc -o bcc.res`, `windres -O res -i gfortran.rc -o gfortran.res`, `windres -O res -i g95.rc -o g95.res`, `windres -O res -i cobol.rc -o cobol.res` (MinGW windres or llvm-windres).
- When form source is synchronized, the needed per-compiler files (copied as `appstyles.res`/`app.rc`+`app.ico`/`app.res`/`app.png`/`app.ico`) are copied to the source folder automatically. If an icon file is missing, the icon arguments are removed from the build command automatically, so the build does not break.
- Icon artwork: C#, VB.NET, Java, Python, C++ (BCC), Fortran and COBOL logos are from [devicon](https://github.com/devicons/devicon) (MIT, © 2015 konpa), with the COBOL wordmark placed in white on a navy tile for small-size legibility; g95 has no widely used logo of its own, so its icon adapts the Fortran “F” tile (fortran-lang logo, MIT) in burnt orange with a “95” badge to distinguish it from gfortran; the FPC cheetah-paw mark is from [Simple Icons](https://github.com/simple-icons/simple-icons) (CC0 1.0 file); the FreeBASIC horse is adapted from [Fblogo.gif](https://commons.wikimedia.org/wiki/File:Fblogo.gif) by Andre Victor (CC BY-SA 3.0). All logos are trademarks of their respective owners and are used only to identify each compiler; no endorsement is implied.
- Because of the Explorer icon cache, an existing exe may not show the new icon immediately. Renaming the file or restarting Explorer applies it.

## 6. Splash screen and About window

On startup, the IDE shows a logo with **progress** (loading the editor, reading profiles, finding compilers). `Help > About` shows the version, build date, the compiler it was built with, the Scintilla/Lexilla locations, and the **detection result per compiler** (● found / ○ not found).

## 7. Building a distributable exe (Python / Java)

For FPC, FreeBASIC, C, and gfortran, the build (F7) result is already an exe. For Python and Java, build an exe with `Ctrl+F7` (`Build > Build distributable exe`). An explanatory dialog appears the first time, and the result location and size are shown in the output window.

| | Tool | Result | Size |
|---|---|---|---|
| Python | PyInstaller (if missing, `pip install pyinstaller` runs automatically; internet required) | A **single file** `name.exe` in the source folder | About 10–15MB (including tkinter) |
| Java | `jpackage` (JDK 16 or later) | `dist\name\name.exe` + runtime **folder** (distribute the whole folder) | About 50MB (`java.desktop` only) |

- If `MIDE:GUI=1` is at the top of the source, the exe is built without a console window; otherwise it is a console exe.
- Intermediate files are created in the `build` folder in the source folder and can be deleted.
- If you use other modules such as `java.sql` in Java, edit `--add-modules java.desktop` in the `Pack` line of `profiles\50-java.ini` to e.g. `--add-modules java.desktop,java.sql`. The command can be changed freely in the profile.
- This feature is defined by the profile entries `Pack`, `PackOut`, `PackGui`, `PackConsole`, `PackNote`, and `PackDone`, so it can be added to other compilers too.

## 8. Debugger (gdb / pdb / jdb)

The FPC, gfortran, and FreeBASIC profiles debug with **gdb**, the Python profile
with **pdb**, and the Java profile with **jdb**.
The debugger executable is searched in the compiler installation folder, the profile's `DebugCandidates` paths, then PATH, in that order.
If it is not found, an explanatory dialog appears; candidate paths can be changed in `profiles\*.ini`.

| Key | Action |
|---|---|
| Ctrl+B or margin click | Toggle breakpoint (shown as a red dot) |
| **F5** | Debug build, then start debugging / continue when stopped |
| F10 / F11 / Shift+F11 | Step over / step into / step out |
| Shift+F5 | Stop debugging |

- Pressing F5 runs: save → debug build (the profile's `DebugBuild`: FPC `-g -O-`, gfortran `-g -O0`,
  FreeBASIC `-g`, Java `javac -g`) → launch debugger → insert breakpoints → run the target.
- When it stops at a breakpoint, the editor jumps to that file/line and marks the current execution line with a yellow arrow.
  The output window shows **[Call stack]** and **[Variables]**; double-clicking a call-stack line jumps to that location.
- The target program's console output is shown in the output window too. Sending keyboard
  input to the target program is not supported yet, however.
- Breakpoints set while running take effect from the next stop.
- Python runs `python -X utf8 -u -m pdb` directly with F5, without a debug build.
  After receiving pdb's first prompt, breakpoint/continue/step/collection commands are
  sent one at a time at prompt boundaries, and if the debugger does not respond for
  over 10 seconds, a notice appears in the output window.
  On stopping, local variables (excluding dunder names, values up to 200 characters) and the call stack are shown in the output window.
  If it stops on an exception, pressing F5 (continue) restarts the program (pdb behavior).
- Java runs the JDK's `jdb` after a `javac -g` debug build (searched first in the
  same folder as javac). After receiving jdb's first prompt, breakpoint/run/step/collection
  commands are sent one at a time at prompt boundaries, and on stopping, `where` and `locals`
  show the call stack and local variables. The output encoding of jdb and the target program is
  aligned to UTF-8.
  - jdb breakpoints are by **class name**, not file path. The class name is derived from
    the file name (without extension) and the package declaration, so breakpoints inside
    a non-public class whose name differs from the file name will not be hit. With a package,
    the breakpoint is set as `package.Class`, and the class file is created in the package folder
    under the source folder.
  - Stepping into JDK-internal classes etc. cannot find the source file, so location
    display is skipped and only the call stack/variables are shown.
  - If it stops on an exception, pressing F5 (continue) terminates the program.
- Test samples: `samples/DebugTest_fpc.pas`, `samples/DebugTest_py.py`,
  `samples/DebugTest_java.java` (set a breakpoint inside a loop/function).
- C#/VB.NET, BCC 5.5, g95, and OpenCOBOL/GnuCOBOL do not support the debugger
  (a notice is shown when starting debugging).
- See the design review document `docs/debugger-review.md`.

## 9. Autocomplete and parameter hints

Typing a word of 2 or more characters automatically shows a candidate popup. You can
also invoke it anytime with **Ctrl+Space** (even without a prefix).

- Candidates are gathered from the current profile's keywords (`Keywords0`–`Keywords3` in `profiles/*.ini`),
  identifiers appearing in the current document, and, if the corresponding form document is open,
  form/component/event-handler names (including `h<Name>` handle variables for Win32 backends).
- Matching is case-insensitive prefix matching; candidates are sorted and shown up to 200.
  The word being typed is excluded from the candidates.
- Choose with ↑/↓ and confirm with Enter/Tab to replace only the current word.
  Esc cancels, and typing a space or punctuation closes the popup.
- The popup does not appear inside strings and comments.
- The automatic popup can be toggled with `Tools > Show autocomplete automatically` (on by default),
  and the setting is saved as `[Editor] AutoComplete` in `ide.ini`.
  Manual invocation with Ctrl+Space works even when it is off.
- Candidates are cached so large files are not rescanned on every keystroke
  (refreshed on document/profile/form changes, or at 1-second intervals). Documents larger than 2MB
  skip the identifier scan and use only keywords and form names as candidates.
- This is word collection, not a language server, so member/type information and
  symbols from other files do not appear. Identifiers are ASCII-based
  (in COBOL, hyphenated words like `end-if` are treated as one word).

Typing `(` after a function name shows a **parameter hint** (call tip) with the signature,
and the current parameter is highlighted each time you type a comma.
It also appears when you type `(` after confirming a function name with autocomplete.

- Signatures are looked up first from functions/methods defined in the current document
  (Pascal `procedure`/`function`, Python `def`, Java/C#/C-style method declarations,
  VB/FreeBASIC `Sub`/`Function`, Fortran `subroutine`/`function`), and otherwise in a built-in table.
  The built-in table includes frequently used functions from the FPC RTL (`WriteLn`, `Format`, etc.),
  Python builtins (`print`, `len`, `range`, `open`, etc.), C#/VB.NET (`Console.WriteLine`, `MessageBox.Show`, etc.),
  Java (`System.out.println`, etc.), and C (`printf`, etc.).
- In nested calls, the innermost call's hint is shown, and typing `)` returns to the outer
  call. Parentheses and commas inside strings/comments are not counted.
- It closes when you press Esc or move the cursor out of the call. When the autocomplete popup
  appears, the hint closes, and it reappears when you type a comma or parenthesis.
- It can be toggled with `Tools > Show parameter hints` (on by default), and the setting is
  saved as `[Editor] ParamHint` in `ide.ini`.
- With multiple overloads, the signature that can accept the current argument position is preferred.
  Functions defined in other files are not found.

## 10. Find/replace, go to line, bookmarks

**Ctrl+F** (find) or **Ctrl+H** (replace) opens a modeless dialog.
You can keep finding repeatedly while editing with the dialog open, and closing it
with Esc or the close button returns focus to the editor. Selected text becomes
the initial find text.

- Move with the **Find next / Find previous** buttons and **F3 / Shift+F3**.
  Reaching the end of the document wraps to the beginning (previous wraps to the end),
  and a wrap notice is shown in the status bar and the dialog. Even after closing the dialog,
  F3 keeps finding the last searched string.
- Options are **Match case**, **Whole word**, and **Regular expression**. The regex is
  Scintilla's POSIX style, so `( )` is a capture group and can be referenced in the
  replacement as `\1`.
- **Replace** replaces only when the current selection matches the find text and then finds the next,
  otherwise it just finds the next location. **Replace all** shows how many were replaced,
  and the whole operation can be undone with a single undo.
- The most recent find/replace strings (up to 10 each) remain in the dialog combos and
  are saved in `[Find]` in `ide.ini`.
- If the regex is invalid or nothing is found, that fact is shown. Regex character
  classes etc. are byte-based, so be careful with Korean patterns.

**Ctrl+G** lets you enter a line number to jump to. A number larger than the total
line count jumps to the last line.

**Bookmarks** are shown as blue bookmark markers in the margin next to the line numbers
(breakpoints are red dots, and margin clicks toggle breakpoints).

- **Alt+F2** toggle, **F2** next bookmark, **Shift+F2** previous bookmark
  (wraps at the ends), and they can all be cleared from the Edit menu.
- Bookmarks are kept separately per document (tab), and switching tabs restores
  that document's bookmarks. They follow marker positions when editing shifts lines.

## 11. Current limitations (next steps)

- Builds compile the project's main file (or the current single
  file); bundling many source files into one multi-file build is
  still limited.
- Frames (GroupBox/Panel) do not contain inner components as parents. There are no align (snap)/make-same-size commands yet.
- **The VB.NET generator was written in an environment without a compiler (`vbc`) and has not been compile-verified.** Please report any errors. (C# was verified up to compilation and execution with Mono's `mcs`.)
- BCC 5.5 was verified with mingw gcc (C89), and code using common controls (`commctrl.h`) assumes an environment where BCC 5.5's `import32.lib` includes `comctl32`.
- This stage's PowerShell tools (OCX info lookup, .NET control finder) and the splash/About windows could not be run in this environment.
- Autocomplete is word collection, not a language server (section 9 above). The debugger supports gdb (FPC/gfortran/FreeBASIC), pdb (Python), and jdb (Java); sending input to the target program and watch expressions are not supported yet.
- The Win32 ListView/TabControl/NumericUpDown/RichText generated code and the six .NET-only controls added in stage 6 have not yet been sufficiently verified in a real Windows environment.

## 12. Repository structure

| Path | Contents |
|---|---|
| `MultiIDE.pas` | Program entry point |
| `uMain.pas` | Main window, editor, menus, build/run wiring |
| `uDesigner.pas` | Form designer (toolbox, design surface, property inspector) |
| `uCodeGen.pas` | Form model → per-language source code generator |
| `uFormModel.pas` | Language-neutral form model (`.mfm`) |
| `uProfile.pas` | Compiler profile loading and command substitution |
| `uBuild.pas` | Runs compilers on a separate thread |
| `uDebug.pas` | Debugger (gdb MI / pdb / jdb) bidirectional channel and response parsers |
| `uComplete.pas` | Autocomplete candidate collection/matching, parameter-hint signature parsing (pure functions) |
| `uFind.pas` | Find/replace range planning, history, bookmark list computation (pure functions) |
| `uSci.pas` | Scintilla message/constant definitions |
| `uSplash.pas` | Splash screen, About window, app icon (drawn directly with GDI) |
| `uIni.pas`, `uUtil.pas` | INI parser, file/encoding/path utilities |
| `profiles/` | Compiler profiles (INI). Adding one file adds a compiler |
| `samples/` | Per-language form samples (`.mfm`), COBOL console sample, debugger test samples |
| `docs/` | Design review documents |
| `README.md`, `README.ko.md` | English (default) / Korean README |
| `templates/` | Per-compiler app icons (`icons/*.ico`, `icons/java.png`) and resources for generated programs (`icons/*.rc`/`icons/*.res`, `appstyles.manifest`) |
| `app.rc`, `app.manifest`, `app.res` | MultiIDE's own manifest resource |

`app.res` and `templates/appstyles.res` are precompiled resources built from the
`.rc`/`.manifest` files next to them. They are kept in the repository so the project
can be built with `build.bat` alone, without a resource compiler. The `ide.ini` created
at runtime (personal settings such as compiler paths), build outputs (`obj/`, `*.exe`,
`*.ppu`, etc.), and the Scintilla DLLs are excluded via `.gitignore`.

## 13. Third-party

- [Scintilla](https://www.scintilla.org/) / [Lexilla](https://www.scintilla.org/Lexilla.html)
  — editor component. The DLLs are not included in the repository; download them from
  each site and put them next to the exe.
- The compilers (FPC, JDK, Python, etc.) are also not included and must be installed separately.

## 14. License

Distributed under the [MIT License](LICENSE). You may freely use, modify, and
redistribute it as long as the copyright and permission notices are kept.
