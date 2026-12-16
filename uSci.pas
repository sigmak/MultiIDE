unit uSci;
{ Scintilla 메시지/상수 정의 (필요한 것만) }
{$mode objfpc}{$H+}
{$PACKRECORDS C}

interface

uses
  Windows;

const
  SCI_GETLENGTH          = 2006;
  SCI_GETCURRENTPOS      = 2008;
  SCI_REDO               = 2011;
  SCI_SELECTALL          = 2013;
  SCI_SETSAVEPOINT       = 2014;
  SCI_CANREDO            = 2016;
  SCI_GOTOLINE           = 2024;
  SCI_GOTOPOS            = 2025;
  SCI_GETEOLMODE         = 2030;
  SCI_SETEOLMODE         = 2031;
  SCI_SETTABWIDTH        = 2036;
  SCI_SETCODEPAGE        = 2037;
  SCI_STYLECLEARALL      = 2050;
  SCI_STYLESETFORE       = 2051;
  SCI_STYLESETBACK       = 2052;
  SCI_STYLESETBOLD       = 2053;
  SCI_STYLESETITALIC     = 2054;
  SCI_STYLESETSIZE       = 2055;
  SCI_STYLESETFONT       = 2056;
  SCI_SETCARETFORE       = 2069;
  SCI_SETCARETLINEVISIBLE = 2096;
  SCI_SETCARETLINEBACK   = 2098;
  SCI_SETINDENT          = 2122;
  SCI_SETUSETABS         = 2124;
  SCI_SETLINEINDENTATION = 2126;
  SCI_GETLINEINDENTATION = 2127;
  SCI_GETLINEINDENTPOSITION = 2128;
  SCI_GETCOLUMN          = 2129;
  SCI_GETLINEENDPOSITION = 2136;
  SCI_GETFIRSTVISIBLELINE = 2152;
  SCI_GETLINECOUNT       = 2154;
  SCI_GETMODIFY          = 2159;
  SCI_SETSEL             = 2160;
  SCI_LINEFROMPOSITION   = 2166;
  SCI_POSITIONFROMLINE   = 2167;
  SCI_SCROLLCARET        = 2169;
  SCI_CANUNDO            = 2174;
  SCI_EMPTYUNDOBUFFER    = 2175;
  SCI_UNDO               = 2176;
  SCI_CUT                = 2177;
  SCI_COPY               = 2178;
  SCI_PASTE              = 2179;
  SCI_SETTEXT            = 2181;
  SCI_GETTEXT            = 2182;
  SCI_GETTEXTLENGTH      = 2183;
  SCI_SETTARGETSTART     = 2190;
  SCI_SETTARGETEND       = 2192;
  SCI_SEARCHINTARGET     = 2197;
  SCI_SETSEARCHFLAGS     = 2198;
  SCI_MARKERDEFINE       = 2040;
  SCI_MARKERSETFORE      = 2041;
  SCI_MARKERSETBACK      = 2042;
  SCI_MARKERADD          = 2043;
  SCI_MARKERDELETE       = 2044;
  SCI_MARKERDELETEALL    = 2045;
  SCI_MARKERGET          = 2046;
  SCI_SETMARGINTYPEN     = 2240;
  SCI_SETMARGINWIDTHN    = 2242;
  SCI_SETMARGINMASKN     = 2244;
  SCI_SETMARGINSENSITIVEN = 2246;
  SCI_TEXTWIDTH          = 2276;
  SCI_GETDOCPOINTER      = 2357;
  SCI_SETDOCPOINTER      = 2358;
  SCI_CREATEDOCUMENT     = 2375;
  SCI_ADDREFDOCUMENT     = 2376;
  SCI_RELEASEDOCUMENT    = 2377;
  SCI_SETFIRSTVISIBLELINE = 2613;
  SCI_COLOURISE          = 4003;
  SCI_SETKEYWORDS        = 4005;
  SCI_SETLEXERLANGUAGE   = 4006;
  SCI_SETILEXER          = 4033;

  STYLE_DEFAULT    = 32;
  STYLE_LINENUMBER = 33;
  SC_MARGIN_SYMBOL = 0;
  SC_MARGIN_NUMBER = 1;
  SC_MARK_CIRCLE   = 0;
  SC_MARK_ARROW    = 2;
  SC_MARK_BACKGROUND = 22;
  SC_EOL_CRLF = 0;
  SC_EOL_CR   = 1;
  SC_EOL_LF   = 2;
  SC_CP_UTF8  = 65001;

  SCN_CHARADDED        = 2001;
  SCN_SAVEPOINTREACHED = 2002;
  SCN_SAVEPOINTLEFT    = 2003;
  SCN_UPDATEUI         = 2007;
  SCN_MARGINCLICK      = 2010;

type
  { SCNotification 앞부분만 사용 (NMHDR 포함, C 레이아웃) }
  PSCNotification = ^TSCNotification;
  TSCNotification = record
    hwndFrom: HWND;
    idFrom: PtrUInt;
    code: LongWord;
    position: PtrInt;
    ch: LongInt;
    modifiers: LongInt;
    modificationType: LongInt;
    text: PAnsiChar;
    len: PtrInt;
    linesAdded: PtrInt;
    msg: LongInt;
    wParam: PtrUInt;
    lParam: PtrInt;
    line: PtrInt;
    foldLevelNow: LongInt;
    foldLevelPrev: LongInt;
    margin: LongInt;
  end;

function Sci(h: HWND; Msg: UINT; W: WPARAM = 0; L: LPARAM = 0): LRESULT;

implementation

function Sci(h: HWND; Msg: UINT; W: WPARAM; L: LPARAM): LRESULT;
begin
  Result := SendMessageW(h, Msg, W, L);
end;

end.
