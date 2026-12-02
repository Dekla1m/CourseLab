# Байты для замены, функция S
PI = bytes.fromhex("""
    FC EE DD 11 CF 6E 31 16 FB C4 FA DA 23 C5 04 4D
    E9 77 F0 DB 93 2E 99 BA 17 36 F1 BB 14 CD 5F C1
    F9 18 65 5A E2 5C EF 21 81 1C 3C 42 8B 01 8E 4F
    05 84 02 AE E3 6A 8F A0 06 0B ED 98 7F D4 D3 1F
    EB 34 2C 51 EA C8 48 AB F2 2A 68 A2 FD 3A CE CC
    B5 70 0E 56 08 0C 76 12 BF 72 13 47 9C B7 5D 87
    15 A1 96 29 10 7B 9A C7 F3 91 78 6F 9D 9E B2 B1
    32 75 19 3D FF 35 8A 7E 6D 54 C6 80 C3 BD 0D 57
    DF F5 24 A9 3E A8 43 C9 D7 79 D6 F6 7C 22 B9 03
    E0 0F EC DE 7A 94 B0 BC DC E8 28 50 4E 33 0A 4A
    A7 97 60 73 1E 00 62 44 1A B8 38 82 64 9F 26 41
    AD 45 46 92 27 5E 55 2F 8C A3 A5 7D 69 D5 95 3B
    07 58 B3 40 86 AC 1D F7 30 37 6B E4 88 D9 E7 89
    E1 1B 83 49 4C 3F F8 FE 8D 53 AA 90 CA D8 85 61
    20 71 67 A4 2D 2B 09 5B CB 9B 25 D0 BE E5 6C 52
    59 A6 74 D2 E6 F4 B4 C0 D1 66 AF C2 39 4B 63 B6
""")


# Разложение перемножения и XOR Для функции L
BIT_PRODUCTS = {
    1:   (0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80),
    16:  (0x10, 0x20, 0x40, 0x80, 0xC3, 0x45, 0x8A, 0xD7),
    32:  (0x20, 0x40, 0x80, 0xC3, 0x45, 0x8A, 0xD7, 0x6D),
    133: (0x85, 0xC9, 0x51, 0xA2, 0x87, 0xCD, 0x59, 0xB2),
    148: (0x94, 0xEB, 0x15, 0x2A, 0x54, 0xA8, 0x93, 0xE5),
    192: (0xC0, 0x43, 0x86, 0xCF, 0x5D, 0xBA, 0xB7, 0xAD),
    194: (0xC2, 0x47, 0x8E, 0xDF, 0x7D, 0xFA, 0x37, 0x6E),
    251: (0xFB, 0x35, 0x6A, 0xD4, 0x6B, 0xD6, 0x6F, 0xDE),
}


C_for_K = {}


# Инциализация стартовых сырых Ci
def initStartC(C: dict):
    for i in range(1, 33):
        C_for_K[i] = bytes([0] * 15 + [i])


# Константы для умножений внутри функции L
L_COEFFICIENTS = (
    148, 32, 133, 16, 194, 192, 1, 251,
    1, 192, 194, 16, 133, 32, 148, 1,
)


# Перемножение одного члена и константы в рамках полиномиальной логики
def mult_Polinom(a: int, b:int) -> int:
    contributions = BIT_PRODUCTS[b]

    masks = (
        0b00000001,
        0b00000010,
        0b00000100,
        0b00001000,
        0b00010000,
        0b00100000,
        0b01000000,
        0b10000000,
    )

    result = 0
    for i in range(8):
        if (a & masks[i]) != 0:
            result = result ^ contributions[i]

    return result


# Один шаг функции L (расчёт R и сдвиг вправо)
def R(T: list) -> list:
    r = 0

    for a, coefficient in zip(T, L_COEFFICIENTS):
        r ^= mult_Polinom(a, coefficient)

    return [r, *T[:15]]


# Все 16 итераций R для расчёта функции L
def L(T: list) -> list:
    for i in range(16):
        T = R(T)
    return T


# Функция S, замена по адресу для каждого байта
def S(T: list) -> list:
    return [PI[byte] for byte in T]


# Побитовый XOR между двумя элементами
def X(T: list, K: list) -> list:
    return [a ^ b for a, b in zip(T, K)]


# 16 раундов r для каждого Сi
def createReadyListC(C: dict):
    for i in range(1, 33):
        C_for_K[i] = L(C_for_K[i])


# Полный раунд шифрования
def mainStep(T: list, K: list) -> list:
    return L(S(X(T, K)))


# 1 раунд сети Фейстеля
def KeyStepCalculate(K1: list, K2: list, i: int) -> list:
    x = X(K1, C_for_K[i])
    x = S(x)
    x = L(x)
    B = X(x, K2)
    return B + K1

# Функция по расчёту полного списка ключей
def KeyAllCalculate(K: list) -> list:
    K1, K2 = K[:16], K[16:]
    AllKeys = [K1, K2]
    for i in range(1, 33):
        K = KeyStepCalculate(K1, K2, i)
        K1, K2 = K[:16], K[16:]
        if i % 8 == 0:
            AllKeys = AllKeys + [K1, K2]
    return AllKeys

#
def encryptFull(T: list, Klist: list) -> list:
    for i in range(9):
        T = mainStep(T, Klist[i])
    T = X(T, Klist[9])
    return T


def emulation():
    # Иницализация значений C1...C32 для расчёта раундовых ключей
    initStartC(C_for_K)
    createReadyListC(C_for_K)

    # Проверка всех C
    for k, v in C_for_K.items():
        print(f"{k}:", end=" ")
        for j in v:
            print(f"{j:02x}", end="")
        print("")

    # Инициализация стартовых ключей
    K = input("Введите ключ ")
    Klist = []
    for i in range(0, 64, 2):
        Klist.append(int(K[i] + K[i + 1], 16))
    Allkeys = KeyAllCalculate(Klist) # Расчёт производных ключей

    # Проверка всех ключей
    for i in range(0, 10):
        print(f"K{i+1}:", end=" ")
        for j in Allkeys[i]:
            print(f"{j:02x}", end="")
        print("")

    # Тестирование конкретного блока шифровки
    T = input("Введите блок для шифровки ")
    Tlist = []
    for i in range(0, 32, 2):
        Tlist.append(int(T[i] + T[i + 1], 16))
    Tencrypt = encryptFull(Tlist, Allkeys)
    print("Зашифрованный блок:", bytes(Tencrypt).hex())

emulation()