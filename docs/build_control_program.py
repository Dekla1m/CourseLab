"""Сборка управляющей программы CPU: prog.mem и UART-кадр prog.bin.

Скрипт нужен повторно при изменении сообщений и программы. CPU и его ISA не меняет.
Ключ/блок/результат MMIO передаются младшим словом вперёд. Строки: один ASCII-символ
в младшем байте слова RAM, ноль завершает строку. CALL/RET в программе не требуется:
небольшие циклы печати разворачиваются сборщиком в местах использования.
"""

from collections import defaultdict
from pathlib import Path
import struct


ROOT = Path(__file__).resolve().parents[1]
OP = dict(NOPE=0, MOV=1, LTM=2, MTR=3, MTRI=4, RTM=5, RTMI=6,
          ADD=7, SUB=8, AND=9, OR=10, XOR=11, SHL=12, SHR=13,
          JMP=14, JMPC=15, JMPL=16, HOLD=17)
CONTROL = 0x8000
STATUS = 0x8001
ERRORS = 0x8002
BUTTON = 0x8003
EVENTS = 0x8004
KEY_REQUEST = 0x8005
RX_ROUTE = 0x8010
TX_OWNER = 0x8011
TX_BYTE = 0x8020
RX_BYTE = 0x8030
COMMAND = 0x8040

KEY = int('8899aabbccddeeff0011223344556677fedcba98765432100123456789abcdef', 16)
PLAIN = int('1122334455667700ffeeddccbbaa9988', 16)
CIPHER = int('7f679d90bebc24305a468d42b9d4edcd', 16)

MESSAGES = {
    'cpu_work': 'CPU work\r\n',
    'tests_passed': 'tests passed\r\n',
    'mode_enc': 'mode ENC\r\n',
    'mode_dec': 'mode DEC\r\n',
    'input_key': 'input key\r\n',
    'key_loaded': 'key loaded\r\n',
    'input_data': 'input data\r\n',
    'protocol_error': '\r\nprotocol error; reset device\r\n',
    'selftest_failed': '\r\nselftest failed; reset device\r\n',
}


def encode(opcode, r1=0, r2=0, field=0):
    if not (0 <= opcode < 32 and 0 <= r1 < 32 and 0 <= r2 < 32 and 0 <= field <= 0xFFFF):
        raise ValueError('Instruction field is outside the CPU format')
    return (opcode << 27) | (r1 << 22) | (r2 << 17) | (field << 1)


class Assembler:
    def __init__(self):
        self.code = []
        self.labels = {}
        self.fixups = []
        self.serial = 0

    def unique(self, prefix):
        self.serial += 1
        return '{}_{}'.format(prefix, self.serial)

    def label(self, name):
        if name in self.labels:
            raise ValueError('Duplicate label: ' + name)
        self.labels[name] = len(self.code)

    def emit(self, name, r1=0, r2=0, field=0):
        if isinstance(field, str):
            self.fixups.append((len(self.code), field))
            field = 0
        self.code.append(encode(OP[name], r1, r2, field))

    def immediate_store(self, address, value):
        self.emit('LTM', 1, field=value)
        self.emit('RTM', 1, field=address)

    def error_check(self):
        good = self.unique('no_error')
        self.emit('MTR', 5, field=ERRORS)
        self.emit('JMPC', 5, 0, good)
        self.emit('JMP', field='protocol_error')
        self.label(good)

    def wait_mask(self, address, mask, expected, check_error=True):
        loop = self.unique('wait')
        done = self.unique('ready')
        self.emit('LTM', 3, field=mask)
        self.emit('LTM', 4, field=expected)
        self.label(loop)
        if check_error:
            self.error_check()
        self.emit('MTR', 2, field=address)
        self.emit('AND', 2, 2, 3)
        self.emit('JMPC', 2, 4, done)
        self.emit('JMP', field=loop)
        self.label(done)

    def print_message(self, address, check_error=True):
        self.immediate_store(TX_OWNER, 1)
        self.wait_mask(STATUS, 0x80, 0x80, check_error)
        self.emit('LTM', 10, field=address)
        self.emit('LTM', 11, field=1)
        loop = self.unique('print')
        done = self.unique('print_end')
        self.label(loop)
        self.emit('MTRI', 12, 10, 0)
        self.emit('JMPC', 12, 0, done)
        self.wait_mask(STATUS, 0x20, 0x20, check_error)
        self.emit('RTM', 12, field=TX_BYTE)
        self.emit('ADD', 10, 10, 11)
        self.emit('JMP', field=loop)
        self.label(done)
        self.immediate_store(TX_OWNER, 0)

    def vector(self, address, value, words):
        for index in range(words):
            self.immediate_store(address + index, (value >> (index * 16)) & 0xFFFF)

    def check_result(self, value):
        for index in range(8):
            good = self.unique('result_word')
            self.emit('MTR', 5, field=0x8120 + index)
            self.emit('LTM', 6, field=(value >> (index * 16)) & 0xFFFF)
            self.emit('JMPC', 5, 6, good)
            self.emit('JMP', field='selftest_failed')
            self.label(good)
        self.immediate_store(COMMAND, 4)

    def finish(self):
        for slot, label in self.fixups:
            target = self.labels[label]
            if target >= 1024:
                raise ValueError('Branch outside instruction memory: ' + label)
            self.code[slot] |= target << 1
        if len(self.code) > 1024:
            raise ValueError('Program requires {} instructions, limit is 1024'.format(len(self.code)))
        return self.code


def build(startup_message=None, nope_prefix=0):
    a = Assembler()
    for _ in range(nope_prefix):
        a.emit('NOPE')
    messages = dict(MESSAGES)
    if startup_message is not None:
        messages['startup'] = startup_message
    addresses = {}
    ram = {}
    cursor = 0x0200
    for name, message in messages.items():
        addresses[name] = cursor
        for byte in message.encode('ascii') + b'\0':
            ram[cursor] = byte
            cursor += 1
    if cursor > 0x0300:
        raise ValueError('Message area exceeds RAM[0200:02FF]')

    a.emit('LTM', 0, field=0)
    a.immediate_store(CONTROL, 0)
    a.immediate_store(RX_ROUTE, 0)
    a.immediate_store(TX_OWNER, 0)
    a.immediate_store(EVENTS, 7)

    # Одинаковые символы записываются одним загруженным литералом: меньше инструкций PROG.
    grouped = defaultdict(list)
    for address, byte in ram.items():
        grouped[byte].append(address)
    for byte, locations in sorted(grouped.items()):
        a.emit('LTM', 1, field=byte)
        for address in locations:
            a.emit('RTM', 1, field=address)

    if startup_message is not None:
        a.print_message(addresses['startup'])
    a.print_message(addresses['cpu_work'])
    a.immediate_store(CONTROL, 4)
    a.wait_mask(STATUS, 0x40, 0)
    a.vector(0x8100, KEY, 16)
    a.immediate_store(EVENTS, 1)
    a.wait_mask(STATUS, 4, 4)
    a.immediate_store(COMMAND, 1)
    a.wait_mask(EVENTS, 1, 1)
    a.immediate_store(EVENTS, 1)
    a.vector(0x8110, PLAIN, 8)
    a.wait_mask(STATUS, 8, 8)
    a.immediate_store(COMMAND, 2)
    a.wait_mask(STATUS, 0x10, 0x10)
    a.check_result(CIPHER)

    a.immediate_store(CONTROL, 6)
    a.wait_mask(STATUS, 0x40, 0x40)
    a.vector(0x8110, CIPHER, 8)
    a.wait_mask(STATUS, 8, 8)
    a.immediate_store(COMMAND, 2)
    a.wait_mask(STATUS, 0x10, 0x10)
    a.check_result(PLAIN)
    a.print_message(addresses['tests_passed'])

    # R6 - режим 0/2. R9: 2 - первый запрос ключа, 1 - ввод ключа, 0 - ключ применён.
    # Парсер использует R13...R19; служебная печать их не меняет.
    a.emit('LTM', 6, field=0xFFFF)
    a.emit('LTM', 9, field=2)
    a.label('work_cycle')
    a.immediate_store(RX_ROUTE, 0)
    a.immediate_store(EVENTS, 7)
    a.emit('MTR', 2, field=KEY_REQUEST)
    key_request_checked = a.unique('key_request_checked')
    a.emit('JMPC', 2, 0, key_request_checked)
    a.emit('LTM', 9, field=2)
    a.label(key_request_checked)
    a.emit('MTR', 5, field=BUTTON)
    a.emit('SHL', 5, 5)
    a.emit('JMPC', 5, 6, 'mode_ready')

    a.label('change_mode')
    a.emit('MOV', 6, 5)
    a.emit('RTM', 6, field=CONTROL)
    a.emit('MOV', 8, 6)
    for _ in range(5):
        a.emit('SHL', 8, 8)
    a.emit('MOV', 4, 8)
    a.emit('LTM', 3, field=0x40)
    mode_loop = a.unique('mode_wait')
    mode_done = a.unique('mode_done')
    a.label(mode_loop)
    a.error_check()
    a.emit('MTR', 2, field=STATUS)
    a.emit('AND', 2, 2, 3)
    a.emit('JMPC', 2, 4, mode_done)
    a.emit('JMP', field=mode_loop)
    a.label(mode_done)
    # До первого пользовательского ключа рабочие данные запрещены.
    a.emit('JMPC', 9, 0, 'mode_enable_work')
    a.emit('JMP', field='mode_announce')
    a.label('mode_enable_work')
    a.emit('LTM', 1, field=1)
    a.emit('OR', 7, 6, 1)
    a.emit('RTM', 7, field=CONTROL)
    a.label('mode_announce')
    mode_enc = a.unique('announce_enc')
    mode_announced = a.unique('mode_announced')
    a.emit('JMPC', 6, 0, mode_enc)
    a.print_message(addresses['mode_dec'])
    a.emit('JMP', field=mode_announced)
    a.label(mode_enc)
    a.print_message(addresses['mode_enc'])
    a.label(mode_announced)

    a.label('mode_ready')
    a.emit('LTM', 19, field=2)
    a.emit('JMPC', 9, 19, 'key_prompt')
    a.emit('JMPC', 9, 0, 'data_prompt')
    a.emit('JMP', field='key_wait')

    a.label('key_prompt')
    a.emit('RTM', 6, field=CONTROL)
    a.immediate_store(KEY_REQUEST, 1)
    a.emit('LTM', 9, field=1)
    a.print_message(addresses['input_key'])
    # Четыре HEX-символа образуют слово. Первое слово ключа - старшее.
    # RAM[0100:010F] сохраняет ключ младшим 16-битным словом вперёд.
    a.emit('LTM', 13, field=0x010F)
    a.emit('LTM', 14, field=0)
    a.emit('LTM', 15, field=0)
    a.emit('LTM', 16, field=64)
    a.emit('LTM', 17, field=0)
    a.immediate_store(RX_ROUTE, 1)

    a.label('key_wait')
    a.error_check()
    a.emit('MTR', 5, field=BUTTON)
    a.emit('SHL', 5, 5)
    a.emit('JMPC', 5, 6, 'key_byte')
    a.emit('JMP', field='change_mode')
    a.label('key_byte')
    # Одно чтение 8030 одновременно получает и забирает байт. Пустое чтение безопасно.
    a.emit('MTR', 18, field=RX_BYTE)
    a.emit('LTM', 19, field=0x8000)
    a.emit('AND', 2, 18, 19)
    a.emit('JMPC', 2, 0, 'key_wait')
    a.emit('LTM', 19, field=0x0300)
    a.emit('AND', 2, 18, 19)
    key_byte_good = a.unique('key_byte_good')
    a.emit('JMPC', 2, 0, key_byte_good)
    a.emit('JMP', field='protocol_error')
    a.label(key_byte_good)
    a.emit('LTM', 19, field=0x00FF)
    a.emit('AND', 18, 18, 19)
    a.emit('JMPC', 16, 0, 'key_terminator')

    # OR 20h приводит A...F к a...f; цифры при этом не меняются.
    a.emit('LTM', 19, field=0x20)
    a.emit('OR', 18, 18, 19)
    a.emit('LTM', 19, field=ord('0'))
    a.emit('JMPL', 18, 19, 'protocol_error')
    a.emit('LTM', 19, field=ord('9') + 1)
    a.emit('JMPL', 18, 19, 'key_digit')
    a.emit('LTM', 19, field=ord('a'))
    a.emit('JMPL', 18, 19, 'protocol_error')
    a.emit('LTM', 19, field=ord('f') + 1)
    a.emit('JMPL', 18, 19, 'key_letter')
    a.emit('JMP', field='protocol_error')
    a.label('key_digit')
    a.emit('LTM', 19, field=ord('0'))
    a.emit('SUB', 18, 18, 19)
    a.emit('JMP', field='key_nibble')
    a.label('key_letter')
    a.emit('LTM', 19, field=ord('a') - 10)
    a.emit('SUB', 18, 18, 19)
    a.label('key_nibble')
    for _ in range(4):
        a.emit('SHL', 14, 14)
    a.emit('OR', 14, 14, 18)
    a.emit('LTM', 19, field=1)
    a.emit('SUB', 16, 16, 19)
    a.emit('ADD', 15, 15, 19)
    a.emit('LTM', 19, field=4)
    a.emit('JMPC', 15, 19, 'key_word')
    a.emit('JMP', field='key_wait')
    a.label('key_word')
    a.emit('RTMI', 14, 13, 0)
    a.emit('LTM', 19, field=1)
    a.emit('SUB', 13, 13, 19)
    a.emit('LTM', 14, field=0)
    a.emit('LTM', 15, field=0)
    a.emit('JMP', field='key_wait')

    a.label('key_terminator')
    a.emit('JMPC', 17, 0, 'key_cr')
    a.emit('LTM', 19, field=10)
    a.emit('JMPC', 18, 19, 'key_received')
    a.emit('JMP', field='protocol_error')
    a.label('key_cr')
    a.emit('LTM', 19, field=13)
    key_cr_good = a.unique('key_cr_good')
    a.emit('JMPC', 18, 19, key_cr_good)
    a.emit('JMP', field='protocol_error')
    a.label(key_cr_good)
    a.emit('LTM', 17, field=1)
    a.emit('JMP', field='key_wait')

    a.label('key_received')
    a.immediate_store(RX_ROUTE, 0)
    # Только полностью проверенный ключ передаётся через существующее окно MMIO.
    # Источник CPU включается на время загрузки; данные остаются аппаратными.
    a.emit('LTM', 1, field=4)
    a.emit('OR', 1, 6, 1)
    a.emit('RTM', 1, field=CONTROL)
    a.emit('LTM', 13, field=0x0100)
    a.emit('LTM', 20, field=0x8100)
    a.emit('LTM', 21, field=16)
    a.emit('LTM', 22, field=1)
    a.label('key_copy')
    a.emit('MTRI', 14, 13, 0)
    a.emit('RTMI', 14, 20, 0)
    a.emit('ADD', 13, 13, 22)
    a.emit('ADD', 20, 20, 22)
    a.emit('SUB', 21, 21, 22)
    key_copied = a.unique('key_copied')
    a.emit('JMPC', 21, 0, key_copied)
    a.emit('JMP', field='key_copy')
    a.label(key_copied)
    a.immediate_store(EVENTS, 1)
    a.wait_mask(STATUS, 4, 4)
    a.immediate_store(COMMAND, 1)
    a.wait_mask(EVENTS, 1, 1)
    a.immediate_store(EVENTS, 1)
    a.print_message(addresses['key_loaded'])
    # Нажатия во время текущей загрузки не заказывают ещё один ввод ключа.
    a.immediate_store(KEY_REQUEST, 1)
    a.emit('LTM', 9, field=0)
    a.emit('LTM', 1, field=1)
    a.emit('OR', 7, 6, 1)
    a.emit('RTM', 7, field=CONTROL)
    a.emit('JMP', field='work_cycle')

    a.label('data_prompt')
    a.print_message(addresses['input_data'])
    a.immediate_store(RX_ROUTE, 2)
    a.label('data_wait')
    a.error_check()
    a.emit('MTR', 2, field=EVENTS)
    a.emit('LTM', 3, field=2)
    a.emit('AND', 2, 2, 3)
    a.emit('JMPC', 2, 3, 'data_received')
    a.emit('MTR', 2, field=KEY_REQUEST)
    a.emit('JMPC', 2, 0, 'data_check_mode')
    a.emit('JMP', field='pause_for_control')
    a.label('data_check_mode')
    a.emit('MTR', 5, field=BUTTON)
    a.emit('SHL', 5, 5)
    a.emit('JMPC', 5, 6, 'data_wait')
    a.label('pause_for_control')
    # PAUSE сначала закрывает новые сообщения. Начатый DATA роутер продолжает принимать.
    # Затем STATUS[8] отличает пустое ожидание от неполного пакета/незавершённого вывода.
    a.immediate_store(RX_ROUTE, 0)
    a.emit('MTR', 2, field=STATUS)
    a.emit('LTM', 3, field=0x0100)
    a.emit('AND', 2, 2, 3)
    # В пустом ожидании можно обслужить и кнопку ключа, и кнопку режима.
    a.emit('JMPC', 2, 0, 'work_cycle')
    a.wait_mask(EVENTS, 2, 2)
    a.label('data_received')
    a.immediate_store(EVENTS, 2)
    a.immediate_store(RX_ROUTE, 0)
    a.wait_mask(EVENTS, 4, 4)
    a.immediate_store(EVENTS, 4)
    a.emit('JMP', field='work_cycle')

    a.label('rekey')
    a.emit('LTM', 9, field=2)
    a.emit('JMP', field='work_cycle')

    for name in ('protocol_error', 'selftest_failed'):
        a.label(name)
        a.immediate_store(CONTROL, 0)
        a.immediate_store(RX_ROUTE, 0)
        a.print_message(addresses[name], check_error=False)
        stop = a.unique('stop')
        a.label(stop)
        a.emit('JMP', field=stop)

    code = a.finish()
    return code, addresses, cursor - 0x0200


def main():
    code, addresses, ram_words = build()
    programmer_code, _, _ = build(startup_message='CPU work 2\r\n')
    image = code + [0] * (1024 - len(code))
    (ROOT / 'prog.mem').write_text(''.join('{:08X}\n'.format(word) for word in image), encoding='ascii')
    reload_code, _, _ = build(nope_prefix=20)
    reload_image = reload_code + [0] * (1024 - len(reload_code))
    (ROOT / 'CourseLab.srcs' / 'sim_1' / 'prog_reload.mem').write_text(
        ''.join('{:08X}\n'.format(word) for word in reload_image), encoding='ascii')
    output = ROOT / 'outputs' / 'firmware'
    output.mkdir(parents=True, exist_ok=True)
    (output / 'prog.bin').write_bytes(struct.pack('>H', len(code)) + b''.join(struct.pack('>I', word) for word in code))
    # Та же программа для проверки перепрограммирования, с отличимой начальной строкой.
    (ROOT / 'docs' / 'PROGRAMMER_CONTROL_FIXED.bin').write_bytes(
        struct.pack('>H', len(programmer_code)) +
        b''.join(struct.pack('>I', word) for word in programmer_code))
    lines = ['instructions={}/1024'.format(len(code)), 'message_words={}/256'.format(ram_words)]
    lines += ['{}={:04X}'.format(name, address) for name, address in addresses.items()]
    (output / 'program_map.txt').write_text('\n'.join(lines) + '\n', encoding='ascii')
    print('\n'.join(lines))


if __name__ == '__main__':
    main()
