# количество опкодов, добавляемых вверх прототипа - рандомное количество [от, до]
# не указывайте максимальное значение выше 32767
# если нужно больше, то повышайте значение 'loops' для умножения опкодов на это число
random_top = [50, 100]

# количество опкодов, добавляемых вниз прототипа - рандомно[min, max]
# нет ограничений на количество
random_bottom = [50, 100]

# множитель опкодов (только int)
# или проще - количество повторов добавления опкодов (1 - без повторов)
loops = 10

# генерировать как существующие, так и несуществующие опкоды - True
# генерировать только существующие опкоды - False
unknowns = False



import os
import sys
import pathlib

from random import randint as rand
from optparse import OptionParser, OptionGroup

import locale
import ctypes

windll = ctypes.windll.kernel32
user_lang_code = windll.GetUserDefaultUILanguage()
user_lang = locale.windows_locale[user_lang_code]

langs = {
    "ru_RU": {
        "Press any key to exit.":               "Нажмите любую клавишу, чтобы выйти.",
        "ERROR: ":                              "Ошибка: ",
        "DONE: ":                               "Успешно - ",
        "PROCESSING: ":                         "Обрабатывается: ",
        " is not a LuaJIT-compiled script":     " - файл должен быть скомпилирован",
        "No file has been chosen":              "Не выбрано ни одного файла",
        "File cannot be found: ":               "Файл не найден: "
    },

    # Ukrainian translation by rutred
    "uk_UA": {
        "Press any key to exit.":               "Натисти будь-яку клавішу, щоб вийти.",
        "ERROR: ":                              "Помилка: ",
        "DONE: ":                               "Успішно - ",
        "PROCESSING: ":                         "Обробляється: ",
        " is not a LuaJIT-compiled script":     " - файл повинен бути скомпільованим",
        "No file has been chosen":              "Не вибрано жодного файлу",
        "File cannot be found: ":               "Файл не знайдено: "
    }
}

print_func = print

def print(text, *args):
    for _, lang_name in enumerate(langs):
        if lang_name != user_lang: continue
        for _, val in enumerate(langs[lang_name]):
            text = text.replace(val, langs[lang_name][val])
    return print_func(text, *args)

def main(argv = sys.argv):
    for filename in parse_files():
        script = LuaJIT(filename)
        basename = os.path.basename(filename)
        fn, ext = os.path.splitext(script.path)
        save_to = f"{fn}-prot{ext}"
        saved_as = os.path.basename(save_to)

        if not script.isCompiled():
            print(f"ERROR: {basename} is not a LuaJIT-compiled script")
        else:
            print(f"PROCESSING: {basename}")
            protos = script.get_protos()
            progress = 0

            for proto in reversed(protos):
                for _ in range(loops):
                    opcodes_top = rand(random_top[0], random_top[1])
                    opcodes_bottom = rand(random_bottom[0], random_bottom[1])
                    opcodes_number = opcodes_top + opcodes_bottom + 2
                    opcodes_size = opcodes_number * 4

                    pos = proto["numbc"] * 4 + proto["ins"]
                    script.data[pos : pos] = random_opcodes(opcodes_bottom, unknowns)

                    pos = proto["ins"]
                    opc = rand(0x00, 0x3f)
                    script.data[pos : pos] = b"\x12" + bytearray([opc, opc]) + b"\x00\x58" + os.urandom(1) + write_uint16(opcodes_top) + random_opcodes(opcodes_top, unknowns)

                    numbc_pos = proto["numbc_pos"]
                    length = proto["numbc_length"]
                    script.data[numbc_pos : numbc_pos + length], new_length = write_uleb128(proto["numbc"] + opcodes_number)

                    extra_length = 0
                    if new_length > length:
                        extra_length = new_length - length

                    proto_pos = proto["pos"]
                    proto_size, length = read_uleb128(script.data[proto_pos:])
                    script.data[proto_pos : proto_pos + length], _ = write_uleb128(proto_size + opcodes_size + extra_length)

                    proto, _ = script.pinfo(proto_pos)
                    progress += 1
                    printProgressBar(progress, len(protos) * loops, prefix = 'Progress:', suffix = 'Complete', length = 50)

            pathlib.Path(save_to).write_bytes(script.data)
            print(f"DONE: {saved_as}")

            if len(argv) > 2:
                print_func()

    return 0

class LuaJIT:
    def __init__(self, path):
        self.path = path
        self.data = bytearray(pathlib.Path(path).read_bytes()) if os.path.exists(path) else None
        self.ok = self.data != None and len(self.data) > 5 and self.data[:3] == b"\x1B\x4C\x4A"

    def exists(self):
        return os.path.exists(self.path)

    def isCompiled(self):
        return self.ok

    def version(self):
        if self.ok:
            return self.data[3]

    def get_proto(self, proto_id):
        return self.get_protos()[proto_id]

    def get_protos(self):
        if not self.ok: return
        protos = []
        i = 5
        while i < len(self.data):
            if self.data[i] == 0:
                break
            proto, ending = self.pinfo(i)
            protos.append(proto)
            i += ending
        return protos

    def pinfo(self, pos):
        if not self.ok: return None, 0
        size, length = read_uleb128(self.data[pos:])
        proto = {
            "pos": pos,
            "size": size,
            "size_length": length,
            "fullsize": size + length,
            "flags": self.data[pos + length],
            "params": self.data[pos + length + 1],
            "framesize": self.data[pos + length + 2],
            "numuv": self.data[pos + length + 3]
        }
        pos += length + 4
        proto["numkgc"], proto["numkgc_length"] = read_uleb128(self.data[pos:])
        pos += proto["numkgc_length"]
        proto["numkn"], proto["numkn_length"] = read_uleb128(self.data[pos:])
        pos += proto["numkn_length"]
        proto["numbc"], proto["numbc_length"] = read_uleb128(self.data[pos:])
        proto["numbc_pos"] = pos
        proto["ins"] = pos + proto["numbc_length"]
        return proto, proto["fullsize"]

def read_uleb128(data):
    value = 0
    for i in range(len(data)):
        tmp = data[i] & 0x7f
        value = tmp << (i * 7) | value
        if (data[i] & 0x80) != 0x80:
            break
    return value, i + 1

def write_uleb128(integer):
    result = bytearray(b'')
    while True:
        byte = integer & 0x7f
        integer >>= 7
        if integer != 0: byte |= 0x80
        result.append(byte)
        if integer == 0: break
    return result, len(result)

def read_sleb128(value):
    result = 0
    shift = 0
    while True:
        byte = value.shift()
        result |= (byte & 0x7f) << shift
        shift += 7
        if ((0x80 & byte) == 0):
            if shift < 32 and (byte & 0x40) != 0:
                return result | (~0 << shift)
            return result

def write_sleb128(integer):
    integer |= 0
    result = bytearray(b'')
    while True:
        byte = integer & 0x7f
        integer >>= 7
        if (integer != 0 and (byte & 0x40)) or (integer == -1 and (byte & 0x40) != 0):
            result.append(byte)
            return result, len(result)
        result.append(byte | 0x80)
    return result, len(result)

def write_uint16(integer):
    result = bytearray(b'\x00\x80')
    while True:
        byte = integer - 0x100
        if byte >= 0:
            result[1] += 1
            integer -= 0x100
        else:
            result[0] += integer
            break
    return result

def _random_opcodes(amount, unk = False):
    if unk:
        return os.urandom(amount * 4)
    buf = "".join(chr(rand(0x00, 0x60)) for _ in range(amount * 4))
    return bytearray(map(ord, buf))

def random_opcodes(amount, unk = False):
    if unk:
        return os.urandom(amount * 4)
    result = b""
    for _ in range(amount):
        result += bytearray([rand(0x00, 0x60)])
        result += os.urandom(3)
    return result

def file_read(filename):
    if os.path.exists(filename):
        return True, bytearray(pathlib.Path(filename).read_bytes())
    return False, None

def parse_files():
    files = []
    if len(sys.argv) > 1:
        for i in sys.argv[1:]:
            if os.path.isfile(i) and os.path.exists(i): files.append(i)
            else: print("ERROR: File cannot be found: " + i)
    if not len(files):
        print("ERROR: No file has been chosen")
    return files

def prompt(Text, Type = ""):
    if Type.lower() == "int" or Type.lower() == "integer":
        return int(input(Text))
    if Type.lower() == "path":
        return input(Text).replace("\"", "")
    return input(Text)

def printProgressBar (iteration, total, prefix = '', suffix = '', decimals = 1, length = 100, fill = '█', printEnd = "\r"):
    """
    Call in a loop to create terminal progress bar
    @params:
        iteration   - Required  : current iteration (Int)
        total       - Required  : total iterations (Int)
        prefix      - Optional  : prefix string (Str)
        suffix      - Optional  : suffix string (Str)
        decimals    - Optional  : positive number of decimals in percent complete (Int)
        length      - Optional  : character length of bar (Int)
        fill        - Optional  : bar fill character (Str)
        printEnd    - Optional  : end character (e.g. "\r", "\r\n") (Str)
    """
    percent = ("{0:." + str(decimals) + "f}").format(100 * (iteration / float(total)))
    filledLength = int(length * iteration // total)
    bar = fill * filledLength + '-' * (length - filledLength)
    print_func('\r%s |%s| %s%% %s' % (prefix, bar, percent, suffix), end = printEnd, flush = True)
    # Print New Line on Complete
    if iteration == total:
        print_func()

if __name__ == "__main__":
    retval = main()
    if isinstance(retval, str):
        print(retval)
    print("\nPress any key to exit.")
    os.system("pause >nul")