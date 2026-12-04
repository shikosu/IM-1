#!/usr/bin/env python3
"""im1emu.py : émulateur de l'IM-1 (ISA v1.0) pour mettre au point le code assembleur SANS la simulation Verilog.

Pourquoi : la simulation Verilog complète avance à environ 30 000 cycles par seconde ; lire un secteur de la
carte microSD y prend plusieurs secondes. Ici, la même lecture prend quelques millisecondes.
Ce n'est PAS la référence : le matériel (im1_ref.v) et ses bancs de test restent juges. L'émulateur sert à
écrire vite ; les derniers essais se font toujours en simulation Verilog.

Contenu :
  IM1       le processeur (7 registres, drapeaux Z N C V, mémoire de 32 K mots, VRAM, entrées-sorties)
  SDCard    une carte microSD SDHC en mode SPI (CMD0, 8, 55, ACMD41, 58, 17, 24) sur des secteurs « épars »
  Session   pilote le moniteur comme un terminal : taper une ligne, attendre l'invite « > »
"""
import re
import sys
import os

MASK = 0xFFFF


# ----------------------------------------------------------------------------------------------
#  La carte microSD
# ----------------------------------------------------------------------------------------------
class SDCard:
    """Carte SDHC en mode SPI. `sectors` : dict {numéro de secteur (32 bits) : bytes(512)} ; absent = zéros."""

    def __init__(self, sectors=None, ready_after=3):
        self.sectors = dict(sectors or {})
        self.ready_after = ready_after
        self.cs = False
        self.spi = False
        self.idle = True
        self.app = False
        self.acmd = 0
        self.cmdbuf = []
        self.out = []              # octets prêts à partir
        self.wmode = 0             # 0 rien, 1 attend le jeton FE, 2 reçoit 512 octets, 3 reçoit 2 CRC
        self.wbuf = bytearray()
        self.waddr = 0
        self.log = []              # (type, secteur) des lectures / écritures
        self.n_cmd = 0

    def sector(self, lba):
        return self.sectors.get(lba & 0xFFFFFFFF, bytes(512))

    def select(self, on):
        if self.cs != on:
            self.cmdbuf = []
        self.cs = on

    def exchange(self, b):
        if not self.cs:
            return 0xFF
        r = self.out.pop(0) if self.out else 0xFF
        # réception selon l'état
        if self.wmode == 1:
            if b == 0xFE:
                self.wmode = 2
                self.wbuf = bytearray()
        elif self.wmode == 2:
            self.wbuf.append(b)
            if len(self.wbuf) == 512:
                self.wmode = 3
                self.crc = 0
        elif self.wmode == 3:
            self.crc += 1
            if self.crc == 2:
                self.wmode = 0
                self.sectors[self.waddr] = bytes(self.wbuf)
                self.log.append(('w', self.waddr))
                self.out = [0x05] + [0x00] * 40       # « données acceptées », puis occupée un moment
        else:
            if not self.cmdbuf and (b & 0xC0) != 0x40:
                return r                               # octets de remplissage 0xFF
            self.cmdbuf.append(b)
            if len(self.cmdbuf) == 6:
                self.execute(self.cmdbuf)
                self.cmdbuf = []
        return r

    def execute(self, c):
        cmd = c[0] & 0x3F
        arg = (c[1] << 24) | (c[2] << 16) | (c[3] << 8) | c[4]
        self.n_cmd += 1
        if not self.spi and cmd != 0:
            return
        o = [0xFF]                                     # NCR : un octet de délai avant la réponse
        if cmd == 0:
            self.spi = True
            self.idle = True
            o += [0x01]
        elif cmd == 8:
            o += [0x01, 0x00, 0x00, 0x01, 0xAA]
        elif cmd == 55:
            o += [0x01 if self.idle else 0x00]
        elif cmd == 41:
            if self.app:
                self.acmd += 1
                if self.acmd >= self.ready_after:
                    self.idle = False
                    o += [0x00]
                else:
                    o += [0x01]
            else:
                o += [0x05]
        elif cmd == 58:
            o += [0x00, 0xC0, 0xFF, 0x80, 0x00]
        elif cmd == 17:
            o += [0x00, 0xFF, 0xFF, 0xFE] + list(self.sector(arg)) + [0x00, 0x00]
            self.log.append(('r', arg))
        elif cmd == 24:
            o += [0x00]
            self.wmode = 1
            self.waddr = arg
        else:
            o += [0x04]
        self.app = (cmd == 55)
        self.out = o


# ----------------------------------------------------------------------------------------------
#  Le processeur
# ----------------------------------------------------------------------------------------------
class Halt(Exception):
    pass


class IM1:
    def __init__(self, card=None, clk_hz=25200000):
        self.mem = [0] * 0x8000
        self.vram = [0] * 0x0C00
        self.r = [0] * 8
        self.pc = 0
        self.Z = self.N = self.C = self.V = 0
        self.cycles = 0
        self.instr = 0
        self.halted = False
        self.clk_hz = clk_hz
        self.uart_rx = []
        self.kbd = []              # événements du clavier USB (valeurs 16 bits) en attente
        self.uart_tx = bytearray()
        self.uart_byte_cycles = 0   # > 0 : l'émetteur est occupé ce nombre de cycles après chaque octet (115 200 bauds : 2190)
        self.uart_busy_until = 0
        self.cursor = 0
        self.cursor_ctrl = 0
        self.leds = 0
        self.sd_cs = 0
        self.sd_fast = 0
        self.sd_rx = 0xFF
        self.card = card
        self.history = []
        self.watch = {}            # adresse -> fonction(valeur) appelée à chaque écriture (mise au point)

    # ---- chargement ----
    def load_hex(self, path):
        a = 0
        for line in open(path, encoding='utf-8', errors='replace'):
            line = line.split('//', 1)[0].strip()
            if not line:
                continue
            for tok in line.split():
                if tok.startswith('@'):
                    a = int(tok[1:], 16)
                else:
                    self.mem[a] = int(tok, 16) & MASK
                    a += 1

    def load_words(self, addr, words):
        for i, w in enumerate(words):
            self.mem[addr + i] = w & MASK

    # ---- bus de données ----
    def read(self, a):
        a &= MASK
        if a < 0x8000:
            return self.mem[a]
        if 0x8000 <= a < 0x9000:
            return self.vram[a - 0x8000] if a - 0x8000 < 0x0C00 else 0
        if (a >> 8) == 0xF0:
            return self.io_read(a & 0xFF)
        return 0

    def write(self, a, v):
        a &= MASK
        v &= MASK
        if a < 0x8000:
            if a >= 0x0F00:
                self.mem[a] = v
        elif 0x8000 <= a < 0x9000:
            if a - 0x8000 < 0x0C00:
                self.vram[a - 0x8000] = v
        elif (a >> 8) == 0xF0:
            self.io_write(a & 0xFF, v)
        if a in self.watch:
            self.watch[a](v)

    def io_read(self, r):
        if r == 0x00:
            return 1 if self.kbd else 0       # clavier USB : file d'événements {modificateurs, code HID}
        if r == 0x01:
            return self.kbd.pop(0) if self.kbd else 0
        if r == 0x10:
            return self.cursor
        if r == 0x11:
            return self.cursor_ctrl
        if r == 0x20:
            return (self.cycles * 1000 // self.clk_hz) & MASK
        if r == 0x30:
            return self.leds
        if r == 0x40:
            ready = 2 if self.cycles >= self.uart_busy_until else 0
            return ready | (1 if self.uart_rx else 0)
        if r == 0x41:
            return self.uart_rx.pop(0) if self.uart_rx else 0
        if r == 0x50:
            return self.sd_cs | (self.sd_fast << 1)
        if r == 0x51:
            return self.sd_rx
        if r == 0x52:
            return 0
        return 0

    def io_write(self, r, v):
        if r == 0x10:
            self.cursor = v & 0xFFF
        elif r == 0x11:
            self.cursor_ctrl = v & 3
        elif r == 0x30:
            self.leds = v & 0x3F
        elif r == 0x41:
            self.uart_tx.append(v & 0xFF)
            self.uart_busy_until = self.cycles + self.uart_byte_cycles
        elif r == 0x50:
            self.sd_cs = v & 1
            self.sd_fast = (v >> 1) & 1
            if self.card:
                self.card.select(bool(self.sd_cs))
        elif r == 0x51:
            self.sd_rx = self.card.exchange(v & 0xFF) if self.card else 0xFF

    # ---- exécution ----
    def step(self):
        if self.halted:
            raise Halt(f'HALT à {self.pc:04X}')
        pc = self.pc
        ir = self.mem[pc & 0x7FFF]
        self.history.append(pc)
        if len(self.history) > 64:
            self.history.pop(0)
        npc = (pc + 1) & MASK
        op = ir >> 12
        rd = (ir >> 9) & 7
        rs1 = (ir >> 6) & 7
        rs2 = (ir >> 3) & 7
        fn = ir & 7
        r = self.r
        self.instr += 1
        self.cycles += 3
        if op <= 1:
            a = r[rs1]
            if op == 0:
                b = r[rs2]
                f = fn
            else:
                b = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
                f = 0
            c = v = 0
            if f == 0:
                s = a + b
                y = s & MASK
                c = s >> 16
                v = int((a >> 15) == (b >> 15) and (y >> 15) != (a >> 15))
            elif f == 1:
                d = a - b
                y = d & MASK
                c = 1 if d < 0 else 0
                v = int((a >> 15) != (b >> 15) and (y >> 15) != (a >> 15))
            elif f == 2:
                y = a & b
            elif f == 3:
                y = a | b
            elif f == 4:
                y = a ^ b
            elif f == 5:
                y = (a << (b & 15)) & MASK
            elif f == 6:
                y = a >> (b & 15)
            else:
                sa = a - 0x10000 if a & 0x8000 else a
                y = (sa >> (b & 15)) & MASK
            if rd:
                r[rd] = y
            self.Z = int(y == 0)
            self.N = y >> 15
            self.C = c
            self.V = v
            self.pc = npc
        elif op == 2:                                             # LW
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            ad = (r[rs1] + off) & MASK
            val = self.read(ad)
            if rd:
                r[rd] = val
            self.cycles += 2
            self.pc = npc
        elif op == 3:                                             # SW (la valeur est dans le champ rd)
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            self.write((r[rs1] + off) & MASK, r[rd])
            self.pc = npc
        elif op == 4:                                             # LLI
            if rd:
                r[rd] = ir & 0xFF
            self.pc = npc
        elif op == 5:                                             # LUI
            if rd:
                r[rd] = ((ir & 0xFF) << 8) | (r[rd] & 0xFF)
            self.pc = npc
        elif op == 6:                                             # Bcc
            if rd == 0:
                take = True
            elif rd == 1:
                take = self.Z
            elif rd == 2:
                take = not self.Z
            elif rd == 3:
                take = self.N ^ self.V
            elif rd == 4:
                take = not (self.N ^ self.V)
            elif rd == 5:
                take = self.C
            elif rd == 6:
                take = not self.C
            else:
                take = (not self.Z) and not (self.N ^ self.V)
            off = ir & 0x1FF
            if off & 0x100:
                off |= 0xFE00
            self.pc = (npc + off) & MASK if take else npc
        elif op == 7:                                             # JAL
            off = ir & 0xFFF
            if off & 0x800:
                off |= 0xF000
            r[7] = npc
            self.pc = (npc + off) & MASK
        elif op == 8:                                             # JALR
            off = (ir & 0x3F) | (0xFFC0 if ir & 0x20 else 0)
            tgt = (r[rs1] + off) & MASK
            if rd:
                r[rd] = npc
            self.pc = tgt
        else:
            self.halted = True
            raise Halt(f'HALT/instruction réservée {ir:04X} à {pc:04X}')

    # ---- aides ----
    def tx_text(self):
        return self.uart_tx.decode('utf-8', errors='replace')

    def dump_state(self):
        return (f'PC={self.pc:04X} R=' + ' '.join(f'{x:04X}' for x in self.r[1:]) +
                f' Z{self.Z}N{self.N}C{self.C}V{self.V}  derniers PC : ' +
                ' '.join(f'{p:04X}' for p in self.history[-12:]))


# ----------------------------------------------------------------------------------------------
#  Une session : le Mac qui parle au moniteur par l'UART
# ----------------------------------------------------------------------------------------------
class Session:
    def __init__(self, hexpath, card=None, symbols=None):
        self.cpu = IM1(card)
        self.card = card
        self.cpu.load_hex(hexpath)
        self.symbols = symbols or {}
        self.wait_prompt()

    def run(self, cond, max_instr=20_000_000):
        cpu = self.cpu
        n = 0
        while not cond():
            cpu.step()
            n += 1
            if n > max_instr:
                raise TimeoutError('trop long : ' + cpu.dump_state() + '\n' + self.where())
        return n

    def where(self):
        if not self.symbols:
            return ''
        pcs = self.cpu.history[-6:]
        out = []
        for p in pcs:
            best = max((a for a in self.symbols.values() if a <= p), default=None)
            name = next((k for k, v in self.symbols.items() if v == best), '?')
            out.append(f'{p:04X}={name}+{p - best if best is not None else 0}')
        return 'près de : ' + ' '.join(out)

    def at_prompt(self):
        return bytes(self.cpu.uart_tx).endswith(b'> ') and not self.cpu.uart_rx

    def wait_prompt(self, max_instr=20_000_000):
        self.run(self.at_prompt, max_instr)

    def line(self, text, max_instr=60_000_000):
        """Tape une ligne (CR final ajouté) et renvoie ce que le moniteur a affiché jusqu'à la prochaine invite."""
        cpu = self.cpu
        start = len(cpu.uart_tx)
        cpu.uart_rx.extend(text.encode('latin-1') + b'\r')
        # on laisse d'abord le moniteur consommer la ligne, puis on attend l'invite
        self.run(lambda: not cpu.uart_rx, max_instr)
        self.run(self.at_prompt, max_instr)
        out = bytes(cpu.uart_tx[start:]).decode('utf-8', errors='replace')
        return out.replace('\r\n', '\n')

    def keys(self, data, max_instr=60_000_000):
        """Envoie des octets bruts, sans CR, et laisse le programme les consommer."""
        cpu = self.cpu
        cpu.uart_rx.extend(data)
        self.run(lambda: not cpu.uart_rx, max_instr)

    def vram_text(self, rows=30, cols=80):
        out = []
        for y in range(rows):
            out.append(''.join(chr(self.cpu.vram[y * 80 + x] & 0xFF) if (self.cpu.vram[y * 80 + x] & 0xFF) >= 32 else ' '
                               for x in range(cols)).rstrip())
        return out


def load_symbols(lst_path):
    """Lit un listage « adresse mot  source » pour avoir les étiquettes (facultatif)."""
    sym = {}
    for line in open(lst_path, encoding='utf-8', errors='replace'):
        m = re.match(r'^([0-9A-F]{4}) ([A-Za-z_]\w*)\s*$', line.strip())
        if m:
            sym[m.group(2)] = int(m.group(1), 16)
    return sym


if __name__ == '__main__':
    hexp = sys.argv[1] if len(sys.argv) > 1 else 'monitor_uart.hex'
    s = Session(hexp)
    print(s.cpu.tx_text(), end='')
    for ln in sys.argv[2:]:
        print(s.line(ln), end='')
