# MultiIDE pdb 디버거 테스트 샘플
# 반복문 안쪽 줄이나 add 함수 안에 중단점(Ctrl+B)을 걸고 F5를 눌러 보세요.


def add(a, b):
    s = a + b
    return s


def main():
    total = 0
    names = []
    for i in range(5):
        total = add(total, i)
        names.append(f"step{i}")
        print("step", i, "total", total)
    print("done", total, names)


if __name__ == "__main__":
    main()
