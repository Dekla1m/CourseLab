from dataclasses import dataclass


COPS = {
    "MOV", "LTM", "MTR", "RTM", "ADD", "SUB", "AND", "OR",
    "XOR", "SHL", "SHR", "JMP", "JMPC", "JMPL", "NOPE", "HOLD",
}

ALU_COPS = {"ADD", "SUB", "AND", "OR", "XOR"}
JUMP_COPS = {"JMP", "JMPC", "JMPL"}
WRITE_COPS = ALU_COPS | {"MOV", "LTM", "MTR", "SHL", "SHR"}
MASK = 0xFFFF


@dataclass(frozen=True)
class Reg:
    n: int

    def __post_init__(self):
        if type(self.n) is not int or not 0 <= self.n < 16:
            raise ValueError("Номер регистра должен быть от 0 до 15")


@dataclass(frozen=True)
class Mem:
    addr: int

    def __post_init__(self):
        if type(self.addr) is not int or not 0 <= self.addr <= MASK:
            raise ValueError("Адрес должен быть от 0 до 65535")


@dataclass(frozen=True)
class Command:
    cop: str
    r1: Reg = Reg(0)
    r2: Reg = Reg(0)
    r3: Reg = Reg(0)
    literal: int = 0
    m1: Mem | None = None

    def __post_init__(self):
        if self.cop not in COPS:
            raise ValueError(f"Неизвестная команда: {self.cop}")
        if not all(isinstance(r, Reg) for r in (self.r1, self.r2, self.r3)):
            raise TypeError("Аргументы r1, r2, r3 должны иметь тип Reg")
        if self.m1 is not None and not isinstance(self.m1, Mem):
            raise TypeError("Аргумент m1 должен иметь тип Mem")
        if type(self.literal) is not int or not -32768 <= self.literal <= MASK:
            raise ValueError("Литерал должен быть от -32768 до 65535")
        if self.cop in JUMP_COPS and self.m1 is None:
            raise ValueError("Для перехода необходим адрес m1")
        if self.cop in {"SHL", "SHR"} and not 0 <= self.literal < 16:
            raise ValueError("Величина сдвига должна быть от 0 до 15")

    def sources(self):
        # Учитываются только действительно читаемые регистры.
        if self.cop in ALU_COPS:
            return (self.r2.n, self.r3.n)
        if self.cop in {"MOV", "SHL", "SHR"}:
            return (self.r2.n,)
        if self.cop == "MTR":
            return () if self.m1 is not None else (self.r2.n,)
        if self.cop == "RTM":
            return (self.r1.n,) if self.m1 is not None else (self.r1.n, self.r2.n)
        if self.cop in {"JMPC", "JMPL"}:
            return (self.r1.n, self.r2.n)
        return ()

    def destination(self):
        return self.r1.n if self.cop in WRITE_COPS else None


@dataclass(frozen=True)
class Decoded:
    command: Command
    a: int
    b: int
    c: int


@dataclass(frozen=True)
class Result:
    register: int | None = None
    address: int | None = None
    value: int = 0
    hold: bool = False


class Emulator:
    """Функциональная модель IF / ID / EX / WB с остановками при RAW.

    Данные и адреса слов — 16 бит, регистров — 16; R0 обычный регистр.
    ALU: R1 = R2 op R3. MOV: R1 = R2. LTM: R1 = literal.
    MTR: R1 = MEM[M1] либо MEM[(R2 + literal) & 0xFFFF].
    RTM: MEM[M1] либо MEM[(R2 + literal) & 0xFFFF] = R1.
    SHL/SHR: R1 = R2 со сдвигом на literal.
    JMPC/JMPL сравнивают R1 и R2; M1 — индекс инструкции перехода.
    """

    def __init__(self, program=(), memory_size=256):
        self.PROG = list(program)
        if type(memory_size) is not int or not 1 <= memory_size <= 65536:
            raise ValueError("Объём памяти должен быть от 1 до 65536 слов")
        if len(self.PROG) > 65536:
            raise ValueError("Программа превышает 65536 инструкций")
        for cmd in self.PROG:
            if not isinstance(cmd, Command):
                raise TypeError("Программа должна состоять из Command")
            if cmd.cop in JUMP_COPS and cmd.m1.addr >= len(self.PROG):
                raise ValueError("Адрес перехода вне программы")

        self.PC = 0
        self.RF = [0] * 16
        self.MEM = [0] * memory_size
        self.cycles = 0
        self.stalls = 0
        self.halted = False
        self._fetch_stopped = False
        # None обозначает пустую стадию, а не исполняемую NOPE.
        self._id = None
        self._ex = None
        self._wb = None

    @property
    def finished(self):
        return self.halted or (
            self.PC == len(self.PROG)
            and self._id is None
            and self._ex is None
            and self._wb is None
        )

    def _address(self, decoded):
        cmd = decoded.command
        address = cmd.m1.addr if cmd.m1 is not None else (decoded.b + cmd.literal) & MASK
        if not 0 <= address < len(self.MEM):
            raise IndexError(f"Обращение за пределы памяти: {address}")
        return address

    def execute(self, decoded):
        cmd = decoded.command
        a, b, c = decoded.a, decoded.b, decoded.c
        value = None
        target = None
        result = Result()

        if cmd.cop == "LTM":
            value = cmd.literal
        elif cmd.cop == "MOV":
            value = b
        elif cmd.cop == "MTR":
            value = self.MEM[self._address(decoded)]
        elif cmd.cop == "RTM":
            result = Result(address=self._address(decoded), value=a)
        elif cmd.cop == "ADD":
            value = b + c
        elif cmd.cop == "SUB":
            value = b - c
        elif cmd.cop == "AND":
            value = b & c
        elif cmd.cop == "OR":
            value = b | c
        elif cmd.cop == "XOR":
            value = b ^ c
        elif cmd.cop == "SHL":
            value = b << cmd.literal
        elif cmd.cop == "SHR":
            value = b >> cmd.literal
        elif cmd.cop == "JMP":
            target = cmd.m1.addr
        elif cmd.cop == "JMPC" and a == b:
            target = cmd.m1.addr
        elif cmd.cop == "JMPL" and a < b:
            target = cmd.m1.addr
        elif cmd.cop == "HOLD":
            result = Result(hold=True)

        if value is not None:
            result = Result(register=cmd.r1.n, value=value & MASK)
        return result, target

    def step(self):
        if self.finished:
            return False
        self.cycles += 1

        # WB завершает старую команду до чтения регистров на ID.
        if self._wb is not None:
            result = self._wb
            if result.register is not None:
                self.RF[result.register] = result.value & MASK
            if result.address is not None:
                self.MEM[result.address] = result.value & MASK
            if result.hold:
                self.halted = True
                self._wb = None
                return True

        old_ex = self._ex
        self._wb = None
        self._ex = None
        if old_ex is not None:
            result, target = self.execute(old_ex)
            self._wb = result
            # Взятый переход и HOLD отменяют младшие команды.
            if target is not None or result.hold:
                self._id = None
                if target is not None:
                    self.PC = target
                self._fetch_stopped = result.hold
                return True

        if self._id is not None:
            destination = old_ex.command.destination() if old_ex else None
            if destination is not None and destination in self._id.sources():
                # Удерживаем ID и PC; в EX вставляется пустая стадия.
                self.stalls += 1
                return True
            cmd = self._id
            self._ex = Decoded(cmd, self.RF[cmd.r1.n], self.RF[cmd.r2.n], self.RF[cmd.r3.n])
            self._id = None

        if not self._fetch_stopped and self.PC < len(self.PROG):
            self._id = self.PROG[self.PC]
            self.PC += 1
        return True

    def run(self, max_cycles=10000):
        if type(max_cycles) is not int or max_cycles < 1:
            raise ValueError("Предел тактов должен быть положительным целым числом")
        for _ in range(max_cycles):
            if self.finished:
                return self
            self.step()
        if not self.finished:
            raise TimeoutError("Достигнут предел тактов выполнения")
        return self


if __name__ == "__main__":
    print("Библиотека эмулятора готова. Программа пока не задана.")
