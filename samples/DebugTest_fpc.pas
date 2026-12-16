program DebugTest;
{ 디버거 테스트용 샘플 (FPC)
  사용법: 이 파일을 열고 반복문 안이나 Add 함수 안에 중단점(Ctrl+B 또는 여백 클릭)을 건 뒤
  F5를 누르면 디버그 빌드 후 gdb가 그 위치에서 멈춘다.
  F10 스텝 오버 / F11 스텝 인 / Shift+F11 스텝 아웃 / F5 계속 / Shift+F5 중지 }
{$mode objfpc}{$H+}

function Add(A, B: Integer): Integer;
begin
  Result := A + B;          { 여기에 중단점을 걸어 보세요 }
end;

var
  i, total, step: Integer;
  msg: string;
begin
  total := 0;
  step := 10;
  for i := 1 to 5 do
  begin
    total := Add(total, step);   { F11로 Add 안으로 들어가 보세요 }
    WriteLn('i=', i, ' total=', total);
  end;
  msg := 'done';
  WriteLn(msg, ' total=', total);
end.
