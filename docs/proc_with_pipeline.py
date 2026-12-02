from dataclasses import dataclass
from queue import LifoQueue

# Набор команд согласно таблице
COPS = {
    "NOPE", "LTR", "LTM", "JMPL", "SUB", "INCR", "JMP",
    "MTR", "SUM", "RTM", "PUSH", "POP", "JMPC"
}


@dataclass(frozen=True)
class Mem:
    addr: int


@dataclass(frozen=True)
class Stack:
    pass


@dataclass(frozen=True)
class Reg:
    n: int


@dataclass
class Command:
    cop: str
    r1: Reg = Reg(0)  # регистр 1
    r2: Reg = Reg(0)  # регистр 2
    r3: Reg = Reg(0)  # регистр 3
    lit: int = 0  # литерал
    addr_to_jmp: int = 0  # адрес перехода
    m1: Mem = Mem(0)  # адрес в памяти

    def __post_init__(self):
        if self.cop not in COPS:
            raise ValueError(f"Unknown command {self.cop!r}")


class Emulator:
    def __init__(self, program):
        # Память команд
        self.PROG = program

        # Счётчик команд и регистр команд
        self.PC = 0
        self.reg_A = 0
        self.reg_B = 0
        self.RF = [0] * 16
        self.MEM = [0] * 10
        self.stack = []
        self.RG_COM_decode = Command("NOPE")
        self.RG_COM_execute = Command("NOPE")

    def translate(self):
        res = []
        for cmd in self.PROG:
            if cmd.cop == "NOPE":
                res.append(f"{'0' * 30}")
            elif cmd.cop == "LTR":
                res.append(f"0000_{cmd.r1:0{4}b}000000{cmd.lit:0{16}b}")
            elif cmd.cop == "LTM":
                res.append(f"0001_{cmd.m1:0{10}b}{cmd.lit:0{16}b}")
            elif cmd.cop == "JMPL":
                res.append(f"0010_{cmd.r1:0{4}b}{cmd.r2:0{4}b}00000000{cmd.addr_to_jmp:0{10}b}")
            elif cmd.cop == "SUB":
                res.append(f"0011_{cmd.r1:0{4}b}{cmd.r2:0{4}b}{cmd.r3:0{4}b}{'0' * (30 - 16)}")
            elif cmd.cop == "INCR":
                res.append(f"0100_{cmd.r1:0{4}b}{'0' * (30 - 8)}")
            elif cmd.cop == "JMP":
                res.append(f"0101_{'0' * (30 - 14)}{cmd.addr_to_jmp:0{10}b}")
            elif cmd.cop == "MTR":
                res.append(f"0110_{cmd.r1:0{4}b}{cmd.r2:0{4}b}{'0' * (30 - 12)}")
            elif cmd.cop == "SUM":
                res.append(f"0111_{cmd.r1:0{4}b}{cmd.r2:0{4}b}{cmd.r3:0{4}b}{'0' * (30 - 16)}")
            elif cmd.cop == "RTM":
                res.append(f"1000_{cmd.r1:0{4}b}{cmd.r2:0{4}b}{'0' * (30 - 12)}")
            elif cmd.cop == "PUSH":
                res.append(f"1001_{cmd.r1:0{4}b}{'0' * (30 - 8)}")
            elif cmd.cop == "POP":
                res.append(f"1010_{cmd.r1:0{4}b}{'0' * (30 - 8)}")
            elif cmd.cop == "JMPC":
                res.append(f"1011_{cmd.r1:0{4}b}{'0' * (30 - 8)}")
        for i in range(len(res)):
            print(f"    uut.PROG[{i}] = 30'b{res[i]}; //{self.PROG[i]}")

    def fetch(self):
        '''
            Подготовка значений для регистра команд стадии decode
        '''
        return self.PROG[self.PC]

    def decode(self, alu_res, dest):
        '''
            Подготовка значений для регистров АЛУ
        '''
        cmd = self.RG_COM_decode
        new_reg_A = 0
        new_reg_B = 0

        if cmd.cop == "LTR":
            new_reg_A = cmd.lit
            new_reg_B = cmd.r1.n
        elif cmd.cop == "LTM":
            new_reg_A = cmd.lit
            new_reg_B = cmd.m1.addr
        elif cmd.cop == "INCR":
            if (dest == cmd.r1):
                new_reg_A = alu_res
            else:
                new_reg_A = self.RF[cmd.r1.n]
            new_reg_B = 1
        elif cmd.cop == "MTR":
            new_reg_A = cmd.r2.n
            if dest == cmd.r1:
                new_reg_B = self.MEM[alu_res]
            elif dest == Mem(self.RF[cmd.r1.n]):
                new_reg_B = alu_res
            else:
                new_reg_B = self.MEM[self.RF[cmd.r1.n]]
        elif cmd.cop == "RTM":
            if dest == cmd.r2:
                new_reg_A = alu_res
            else:
                new_reg_A = self.RF[cmd.r2.n]
            if dest == cmd.r1:
                new_reg_B = alu_res
            else:
                new_reg_B = self.RF[cmd.r1.n]
        elif cmd.cop in ("SUB", "SUM", "JMPL"):
            if dest == cmd.r2:
                new_reg_B = alu_res
            else:
                new_reg_B = self.RF[cmd.r2.n]
            if dest == cmd.r1:
                new_reg_A = alu_res
            else:
                new_reg_A = self.RF[cmd.r1.n]
        elif cmd.cop == "PUSH":
            if dest == cmd.r1:
                new_reg_A = alu_res
            else:
                new_reg_A = self.RF[cmd.r1.n]
        elif cmd.cop == "POP":
            new_reg_A = cmd.r1.n
        elif cmd.cop == "JMPC":
            if dest == cmd.r1:
                new_reg_A = alu_res
            else:
                new_reg_A = self.RF[cmd.r1.n]
        return (new_reg_A, new_reg_B)
        # print(f"Стадия decode  self.reg_A = {self.reg_A}   self.reg_B = {self.reg_B}")

    def execute(self):
        alu_res = 0
        new_pc = None
        dest = None
        cmd = self.RG_COM_execute
        # print(f"Стадия execute {cmd=} {self.reg_A=} {self.reg_B=}")
        if cmd.cop == "LTR":
            alu_res = self.reg_A
            dest = Reg(self.reg_B)
        elif cmd.cop == "LTM":
            alu_res = self.reg_A
            dest = Mem(self.reg_B)
        elif cmd.cop == "SUM":
            alu_res = self.reg_A + self.reg_B
            dest = Reg(cmd.r3.n)
        elif cmd.cop == "SUB":
            alu_res = self.reg_A - self.reg_B
            dest = Reg(cmd.r3.n)
        elif cmd.cop == "JMPL":
            if self.reg_A < self.reg_B:
                new_pc = cmd.addr_to_jmp
            else:
                pass
        elif cmd.cop == "INCR":
            alu_res = self.reg_A + self.reg_B
            dest = Reg(cmd.r1.n)
        elif cmd.cop == "JMP":
            new_pc = cmd.addr_to_jmp
        elif cmd.cop == "MTR":
            dest = Reg(self.reg_A)
            alu_res = self.reg_B
        elif cmd.cop == "RTM":
            alu_res = self.reg_A
            dest = Mem(self.reg_B)
        elif cmd.cop == "PUSH":
            alu_res = self.reg_A
            dest = Stack()
        elif cmd.cop == "POP":
            alu_res = self.stack.pop()
            dest = Reg(self.reg_A)
        elif cmd.cop == "JMPC":
            new_pc = self.reg_A
        else:
            pass
        return (alu_res, dest, new_pc)

    def log(self):
        print("-----------------")
        print(f"{self.PC=}")
        print(f"{self.reg_A=}")
        print(f"{self.reg_B=}")
        print(f"{self.RG_COM_decode=}")
        print(f"{self.RG_COM_execute=}")
        print(f"{self.RF=}")
        print(f"{self.MEM=}")
        print(f"{self.stack=}")

    def write(self, alu_res, dest):
        match dest:
            case Reg(n):
                self.RF[n] = alu_res
            case Mem(addr):
                self.MEM[addr] = alu_res
            case Stack():
                self.stack.append(alu_res)
            case _:
                pass

    def pc_write(self, new_pc):
        if new_pc:
            self.PC = new_pc
        else:
            self.PC += 1


def step(cpu: Emulator, cnt=0):
    if cnt == 0:
        new_RG_COM_decode = cpu.fetch()
        if new_RG_COM_decode.cop in ("JMP", "JMPC", "JMPL"):
            cnt = 2
    else:
        new_RG_COM_decode = Command("NOPE")
        cnt = cnt - 1
    alu_res, dest, new_pc = cpu.execute()
    new_reg_A, new_reg_B = cpu.decode(alu_res, dest)

    new_RG_COM_execute = cpu.RG_COM_decode
    cpu.write(alu_res, dest)
    if cnt == 0:
        cpu.pc_write(new_pc)

    cpu.RG_COM_decode = new_RG_COM_decode
    cpu.RG_COM_execute = new_RG_COM_execute
    cpu.reg_A = new_reg_A
    cpu.reg_B = new_reg_B

    return (cpu, cnt)
    # print(f"{new_RG_COM_decode=}, {new_reg_A=}, {new_reg_B=}, {alu_res=}, {dest=}, {new_pc=}")


def main():
    program = [
        Command("LTR", r1=Reg(0), lit=5),
        Command("LTM", m1=Mem(0), lit=5),
        Command("LTM", m1=Mem(1), lit=2),
        Command("LTM", m1=Mem(2), lit=4),
        Command("LTM", m1=Mem(3), lit=3),
        Command("LTM", m1=Mem(4), lit=1),
        Command("LTR", r1=Reg(1), lit=0),
        Command("LTR", r1=Reg(2), lit=1),
        Command("SUB", r1=Reg(0), r2=Reg(2), r3=Reg(3)),
        Command("JMPL", r1=Reg(1), r2=Reg(3), addr_to_jmp=11),
        Command("JMP", addr_to_jmp=10),
        Command("LTR", lit=0, r1=Reg(4)),
        Command("SUB", r1=Reg(3), r2=Reg(1), r3=Reg(5)),
        Command("JMPL", r1=Reg(4), r2=Reg(5), addr_to_jmp=16),
        Command("INCR", r1=Reg(1)),
        Command("JMP", addr_to_jmp=9),
        Command("MTR", r1=Reg(4), r2=Reg(6)),
        Command("SUM", r1=Reg(4), r2=Reg(2), r3=Reg(7)),
        Command("MTR", r1=Reg(7), r2=Reg(8)),
        Command("JMPL", r1=Reg(8), r2=Reg(6), addr_to_jmp=22),
        Command("INCR", r1=Reg(4)),
        Command("JMP", addr_to_jmp=13),
        Command("PUSH", r1=Reg(0)),
        Command("PUSH", r1=Reg(1)),
        Command("PUSH", r1=Reg(2)),
        Command("PUSH", r1=Reg(3)),
        Command("PUSH", r1=Reg(4)),
        Command("PUSH", r1=Reg(7)),
        Command("PUSH", r1=Reg(4)),
        Command("PUSH", r1=Reg(6)),
        Command("PUSH", r1=Reg(8)),
        Command("LTR", lit=34, r1=Reg(15)),
        Command("PUSH", r1=Reg(15)),
        Command("JMP", addr_to_jmp=40),
        Command("POP", r1=Reg(4)),
        Command("POP", r1=Reg(3)),
        Command("POP", r1=Reg(2)),
        Command("POP", r1=Reg(1)),
        Command("POP", r1=Reg(0)),
        Command("JMP", addr_to_jmp=20),
        Command("POP", r1=Reg(0)),
        Command("POP", r1=Reg(1)),
        Command("POP", r1=Reg(2)),
        Command("POP", r1=Reg(3)),
        Command("POP", r1=Reg(4)),
        Command("RTM", r1=Reg(4), r2=Reg(2)),
        Command("RTM", r1=Reg(3), r2=Reg(1)),
        Command("JMPC", addr_to_jmp=0)
    ]
    '''program = [
            #Command("LTR", r1=Reg(0), lit=5),
            #Command("LTR", r1=Reg(0), lit=2),
            #Command("LTR", r1=Reg(1), lit=1),
            #Command("SUB", r1=Reg(0), r2=Reg(1), r3=Reg(5)),
            #Command("LTM", m1=Mem(2), lit=3),
            #Command("INCR", r1=Reg(0)),
            #Command("MTR", r1=Reg(0), r2=Reg(1)),
            #Command("LTR", r1=Reg(4), lit=27),
            #Command("RTM", r1=Reg(1), r2=Reg(0)),
            Command("JMP", addr_to_jmp=4),
            Command("NOPE"),
            Command("NOPE"),
            Command("LTR", r1=Reg(4), lit=27),
            Command("PUSH", r1=Reg(4)),
            Command("POP", r1=Reg(0)),
            Command("NOPE"),
            Command("NOPE"),
            Command("NOPE"),
            Command("NOPE"),
            Command("NOPE"),
            Command("NOPE"),
            Command("NOPE"),
            Command("NOPE"),
            Command("NOPE"),
            Command("NOPE"),
    ]'''
    cpu = Emulator(program)
    # for i in range(9):
    cnt = 0
    counter = 0
    while cpu.RG_COM_execute != Command("JMP", addr_to_jmp=10):
        cpu, cnt = step(cpu, cnt)
        cpu.log()
        counter += 1
        # input()
    print(counter)


if __name__ == '__main__':
    main()
