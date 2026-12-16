// MultiIDE jdb 디버거 테스트 샘플
// 반복문 안쪽 줄이나 add 메서드 안에 중단점(Ctrl+B)을 걸고 F5를 눌러 보세요.

import java.util.ArrayList;
import java.util.List;

public class DebugTest_java {
    static int add(int a, int b) {
        int s = a + b;
        return s;
    }

    public static void main(String[] args) {
        int total = 0;
        List<String> names = new ArrayList<>();
        for (int i = 0; i < 5; i++) {
            total = add(total, i);
            names.add("step" + i);
            System.out.println("step " + i + " total " + total);
        }
        System.out.println("done " + total + " " + names);
    }
}
