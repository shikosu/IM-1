#!/usr/bin/env python3
"""Assembleur minimal IM-1 (ISA v1.1) — outil interne pour générer monitor_ref.hex.

Syntaxe :
  label:                    étiquette
  .org  0x0100              adresse courante
  .word 0x1234, label       mots bruts
  .string "texte\r"         1 caractère (Latin-1) par mot + 0 final
  .include "fichier.asm"   insère le fichier à cet endroit (chemin relatif au fichier qui l'inclut ; 8 niveaux au plus)
  ; commentaire
Instructions : ADD SUB AND OR XOR SLL SRL SRA, ADDI, LW, SW, LLI, LUI,
  B BEQ BNE BLT BGE BLTU BGEU BGT, JAL, JALR, HALT,
  MUL MULHU MULH DIVU REMU DIV REM (ISA v1.1, opcode 0xA, format R : OP rd, rs1, rs2)
  LWX SWX (ISA v1.2, opcode 0xD, format R : LWX rd, rs1, rs2 = rd <- mem[rs1+rs2] ; SWX rd, rs1, rs2 = mem[rs1+rs2] <- rd)
  SLLI SRLI SRAI (ISA v1.2, opcode 0xE : OP rd, rs1, n avec n de 0 à 15) — nouveau cœur seulement
Pseudo : NOP MOV CMP TST NEG INC DEC LI(2 mots) J(=B) CALL(=JAL) RET JR PUSH(2) POP(2)
"""
import os, re, sys, unicodedata
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

ALU = {'ADD': 0, 'SUB': 1, 'AND': 2, 'OR': 3, 'XOR': 4, 'SLL': 5, 'SRL': 6, 'SRA': 7}
MULDIV = {'MUL': 0, 'MULHU': 1, 'MULH': 2, 'DIVU': 4, 'REMU': 5, 'DIV': 6, 'REM': 7}   # ISA v1.1 : opcode 0xA, fn
SHIFTI = {'SLLI': 0, 'SRLI': 1, 'SRAI': 2}                                          # ISA v1.2 : opcode 0xE, [5:4]
COND = {'B': 0, 'BEQ': 1, 'BNE': 2, 'BLT': 3, 'BGE': 4, 'BLTU': 5, 'BGEU': 6, 'BGT': 7}
SIZE2 = {'LI', 'PUSH', 'POP'}


class AsmError(Exception):
    pass


INCLUDE_RE = re.compile(r'^\s*\.include\s+"([^"]+)"\s*(;.*)?$', re.IGNORECASE)
MAX_INCLUDE_DEPTH = 8


def expand_includes(text, base_dir=None, _stack=()):
    """Remplace chaque ligne `.include "fichier"` par le contenu du fichier (récursivement).
    Le chemin est relatif au fichier qui contient l'include (au dossier courant pour le texte de départ).
    À appeler AVANT asmpp.expand si le fichier inclus contient des macros."""
    if '.include' not in text.lower():
        return text
    base_dir = base_dir or os.getcwd()
    out = []
    for n, line in enumerate(text.splitlines(), 1):
        m = INCLUDE_RE.match(line)
        if not m:
            out.append(line)
            continue
        path = os.path.normpath(os.path.join(base_dir, m.group(1)))
        if path in _stack:
            raise AsmError(f'.include circulaire : {" -> ".join(_stack + (path,))}')
        if len(_stack) >= MAX_INCLUDE_DEPTH:
            raise AsmError(f'.include imbriqués sur plus de {MAX_INCLUDE_DEPTH} niveaux : {path}')
        try:
            sub = open(path, encoding='utf-8').read()
        except OSError as e:
            raise AsmError(f'.include "{m.group(1)}" : {e.strerror or e}')
        out.append(f'; ---- debut de {os.path.basename(path)} (.include) ----')
        out.append(expand_includes(sub, os.path.dirname(path), _stack + (path,)))
        out.append(f'; ---- fin de {os.path.basename(path)} ----')
    return '\n'.join(out)


def reg(t):
    m = re.fullmatch(r'R([0-7])', t.strip().upper())
    if not m:
        raise AsmError(f'registre invalide : {t}')
    return int(m.group(1))


def split_ops(s):
    return [x.strip() for x in s.split(',')] if s.strip() else []


def parse_string(s):
    s = s.strip()
    assert s[0] == '"' and s[-1] == '"', s
    body = s[1:-1]
    out, i = [], 0
    while i < len(body):
        c = body[i]
        if c == '\\':
            n = body[i + 1]
            out.append({'r': 13, 'n': 13, '0': 0, '\\': 92, '"': 34, 'e': 27}[n])
            i += 2
        else:
            out.append(ord(c))
            i += 1
    for v in out:
        if v > 255:
            raise AsmError(f'caractère hors Latin-1 : {v}')
    return out


class Asm:
    def __init__(self, text, base_dir=None):
        self.lines = expand_includes(text, base_dir).splitlines()
        self.labels = {}

    def value(self, t, pc=None):
        t = t.strip()
        if t in self.labels:
            return self.labels[t]
        if re.fullmatch(r"'.'", t):
            return ord(t[1])
        # expressions simples : label+n, label-n, nombres
        m = re.fullmatch(r'([A-Za-z_]\w*)\s*([+-])\s*(\w+)', t)
        if m:
            base = self.value(m.group(1))
            off = self.value(m.group(3))
            return base + off if m.group(2) == '+' else base - off
        try:
            return int(t, 0)
        except ValueError:
            raise AsmError(f'valeur inconnue : {t}')

    def size(self, mn, ops):
        if mn == '.word':
            return len(split_ops(ops))
        if mn == '.string':
            return len(parse_string(ops)) + 1
        return 2 if mn in SIZE2 else 1

    def pass1(self):
        pc = 0
        self.items = []
        for ln, raw in enumerate(self.lines, 1):
            line = raw.split(';', 1)[0] if '"' not in raw else self._strip_comment(raw)
            line = line.strip()
            if not line:
                continue
            while True:
                m = re.match(r'([A-Za-z_]\w*):\s*(.*)', line)
                if not m:
                    break
                if m.group(1) in self.labels:
                    raise AsmError(f'ligne {ln}: étiquette en double {m.group(1)}')
                self.labels[m.group(1)] = pc
                line = m.group(2).strip()
            if not line:
                continue
            parts = line.split(None, 1)
            mn = parts[0].upper() if not parts[0].startswith('.') else parts[0].lower()
            ops = parts[1] if len(parts) > 1 else ''
            if mn == '.org':
                pc = int(ops, 0)
                continue
            if mn == '.equ':
                name, val = [x.strip() for x in ops.split(',', 1)]
                self.labels[name] = self.value(val)
                continue
            self.items.append((ln, pc, mn, ops, raw.strip()))
            pc += self.size(mn, ops)

    @staticmethod
    def _strip_comment(raw):
        out, inq = [], False
        for c in raw:
            if c == '"':
                inq = not inq
            if c == ';' and not inq:
                break
            out.append(c)
        return ''.join(out)

    def enc(self, pc, mn, ops):
        o = split_ops(ops)
        def imm(v, bits, signed=True):
            lo, hi = (-(1 << (bits - 1)), (1 << (bits - 1)) - 1) if signed else (0, (1 << bits) - 1)
            if not lo <= v <= hi:
                raise AsmError(f'immédiat {v} hors limites [{lo},{hi}] sur {bits} bits')
            return v & ((1 << bits) - 1)
        def mem(t):
            m = re.fullmatch(r'(.*)\((R[0-7])\)', t.strip().upper().replace(' ', ''))
            if not m:
                raise AsmError(f'adressage invalide : {t}')
            off = self.value(m.group(1) or '0')
            return off, reg(m.group(2))
        def br(cond, target):
            off = self.value(target) - (pc + 1)
            return 0x6000 | cond << 9 | imm(off, 9)
        if mn in ALU:
            return [ALU[mn] | reg(o[0]) << 9 | reg(o[1]) << 6 | reg(o[2]) << 3]
        if mn in MULDIV:
            return [0xA000 | reg(o[0]) << 9 | reg(o[1]) << 6 | reg(o[2]) << 3 | MULDIV[mn]]
        if mn in ('LWX', 'SWX'):
            return [0xD000 | reg(o[0]) << 9 | reg(o[1]) << 6 | reg(o[2]) << 3 | (mn == 'SWX')]
        if mn in SHIFTI:
            return [0xE000 | reg(o[0]) << 9 | reg(o[1]) << 6 | SHIFTI[mn] << 4 | imm(self.value(o[2]), 4, False)]
        if mn == 'ADDI':
            return [0x1000 | reg(o[0]) << 9 | reg(o[1]) << 6 | imm(self.value(o[2]), 6)]
        if mn in ('LW', 'SW'):
            off, rb = mem(o[1])
            return [(0x2000 if mn == 'LW' else 0x3000) | reg(o[0]) << 9 | rb << 6 | imm(off, 6)]
        if mn in ('LLI', 'LUI'):
            return [(0x4000 if mn == 'LLI' else 0x5000) | reg(o[0]) << 9 | imm(self.value(o[1]), 8, False)]
        if mn in COND:
            return [br(COND[mn], o[0])]
        if mn == 'J':
            return [br(0, o[0])]
        if mn in ('JAL', 'CALL'):
            off = self.value(o[0]) - (pc + 1)
            return [0x7000 | imm(off, 12)]
        if mn == 'JALR':
            return [0x8000 | reg(o[0]) << 9 | reg(o[1]) << 6 | imm(self.value(o[2]), 6)]
        if mn == 'HALT':
            return [0x9000]
        if mn == 'NOP':
            return [0x0000]
        if mn == 'MOV':
            return [0 | reg(o[0]) << 9 | reg(o[1]) << 6]
        if mn == 'CMP':
            return [1 | reg(o[0]) << 6 | reg(o[1]) << 3]
        if mn == 'TST':
            return [3 | reg(o[0]) << 6]
        if mn == 'NEG':
            return [1 | reg(o[0]) << 9 | reg(o[1]) << 3]
        if mn == 'INC':
            return [0x1000 | reg(o[0]) << 9 | reg(o[0]) << 6 | 1]
        if mn == 'DEC':
            return [0x1000 | reg(o[0]) << 9 | reg(o[0]) << 6 | 0x3F]
        if mn == 'RET':
            return [0x81C0]
        if mn == 'JR':
            return [0x8000 | reg(o[0]) << 6]
        if mn == 'LI':
            v = self.value(o[1]) & 0xFFFF
            r = reg(o[0])
            return [0x4000 | r << 9 | (v & 0xFF), 0x5000 | r << 9 | (v >> 8)]
        if mn == 'PUSH':
            r = reg(o[0])
            return [0x1000 | 6 << 9 | 6 << 6 | 0x3F, 0x3000 | r << 9 | 6 << 6]
        if mn == 'POP':
            r = reg(o[0])
            return [0x2000 | r << 9 | 6 << 6, 0x1000 | 6 << 9 | 6 << 6 | 1]
        if mn == '.word':
            return [self.value(x) & 0xFFFF for x in o]
        if mn == '.string':
            return parse_string(ops) + [0]
        raise AsmError(f'mnémonique inconnu : {mn}')

    def assemble(self):
        self.pass1()
        self.mem = {}
        self.listing = []
        for ln, pc, mn, ops, raw in self.items:
            try:
                words = self.enc(pc, mn, ops)
            except AsmError as e:
                raise AsmError(f'ligne {ln} ({raw}) : {e}')
            for i, w in enumerate(words):
                a = pc + i
                if a in self.mem:
                    raise AsmError(f'ligne {ln}: chevauchement en 0x{a:04X}')
                self.mem[a] = w
            self.listing.append((pc, words, raw))
        return self.mem

    def hexfile(self, title):
        title = unicodedata.normalize('NFKD', title).encode('ascii', 'ignore').decode()
        out = [f'// {title}', '// Genere par outils/im1asm.py (format $readmemh). Fichier 100 % ASCII.',
               '// Chaque ligne : mot hexa // adresse : source assembleur (accents retires)', '']
        last = None
        for pc, words, raw in sorted(self.listing, key=lambda x: x[0]):
            if last is None or pc != last:
                out.append(f'@{pc:04X}')
            src = unicodedata.normalize('NFKD', raw.replace('\t', ' ')).encode('ascii', 'ignore').decode()
            for i, w in enumerate(words):
                if i == 0:
                    out.append(f'{w:04X}    // {pc + i:04X} : {src}')
                else:
                    out.append(f'{w:04X}    // {pc + i:04X} :   (suite)')
            last = pc + len(words)
        return '\n'.join(out) + '\n'


if __name__ == '__main__':
    src, dst = sys.argv[1], sys.argv[2]
    _base = os.path.dirname(os.path.abspath(src))
    _text = open(src, encoding='utf-8').read()
    if re.search(r'^\s*([A-Za-z0-9_]+:\s*)?(LDV|STV|CP32|ADD32|SUB32|CMP32|ADDK|SUBK|SHL32|SHR32|CLR32|BEQI|BNEI|BLTUI|BGEUI)\s', _text, re.M):
        import asmpp                      # le programme utilise les macros d'asmpp.py (LDV, STV, CP32...)
        _text = asmpp.expand(expand_includes(_text, _base))
    a = Asm(_text, _base)
    a.assemble()
    open(dst, 'w', encoding='utf-8').write(a.hexfile(sys.argv[3] if len(sys.argv) > 3 else src))
    for name in sorted(a.labels, key=lambda k: a.labels[k]):
        print(f'{a.labels[name]:04X} {name}')
