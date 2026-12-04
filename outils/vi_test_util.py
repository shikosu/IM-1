"""Outils de test de l'éditeur vi.asm dans l'émulateur : lancement via « run vi.imx nom », frappes, terminal virtuel ANSI."""
import os, sys, re
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import *
import mkimx

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IDLE = 400_000          # instructions laissées à l'éditeur après la dernière frappe pour redessiner


class VTerm:
    """Terminal 80x30 minimal : texte, ESC[r;cH, ESC[0m/7m, ESC[2J, ESC[H. Mémorise vidéo inverse par case."""
    def __init__(self):
        self.cells = [[' '] * 80 for _ in range(30)]
        self.rev = [[False] * 80 for _ in range(30)]
        self.r = self.c = 0
        self.inv = False
        self.bad = []

    def feed(self, data):
        i = 0
        while i < len(data):
            b = data[i]
            if b == 0x1B:
                m = re.match(rb'\x1b\[([0-9;?]*)([A-Za-z])', bytes(data[i:i + 16]))
                if not m:
                    self.bad.append(('esc', bytes(data[i:i + 8])))
                    i += 1
                    continue
                par, cmd = m.group(1).decode(), m.group(2).decode()
                if cmd == 'H':
                    p = par.split(';') if par else []
                    self.r = int(p[0]) - 1 if p and p[0] else 0
                    self.c = int(p[1]) - 1 if len(p) > 1 and p[1] else 0
                elif cmd == 'C':
                    self.c += int(par or 1)
                elif cmd in 'lh' and par == '?25':
                    pass                      # curseur caché / visible
                elif cmd == 'm':
                    self.inv = par == '7'
                    if par not in ('0', '7', '', '40;92'):
                        self.bad.append(('sgr', par))
                elif cmd == 'J':
                    self.cells = [[' '] * 80 for _ in range(30)]
                    self.rev = [[False] * 80 for _ in range(30)]
                else:
                    self.bad.append(('cmd', cmd))
                i += m.end()
                continue
            if b in (13, 10):
                self.bad.append(('ctl', b))
            else:
                if self.r < 30 and self.c < 80:
                    self.cells[self.r][self.c] = chr(b)
                    self.rev[self.r][self.c] = self.inv
                self.c += 1
                if self.c >= 80:      # un vrai terminal reste en « attente de retour » : on le modélise par c=80
                    self.c = 80
            i += 1

    def text(self):
        return [''.join(r).rstrip() for r in self.cells]


class Ed:
    def __init__(self, files, name='t.txt', extra_args='', size_mb=40):
        data, _, _ = mkimx.build(os.path.join(ROOT, 'exemples', 'vi.asm'))
        f = dict(files)
        f['VI.IMX'] = data
        self.img = f'build/vi_{os.getpid()}.img'
        make_image(self.img, size_mb=size_mb, spc=1, files=f)
        self.sess, self.card = new_session(load_card(self.img))
        self.cpu = self.sess.cpu
        self.sess.line('fs')
        self.term = VTerm()
        self.started = False
        self.pos = len(self.cpu.uart_tx)
        self.cpu.uart_rx.extend(('run vi.imx ' + name + extra_args + '\r').encode())
        self.sess.run(lambda: not self.cpu.uart_rx, 60_000_000)
        self.settle(4_000_000)

    def settle(self, n=IDLE):
        for _ in range(n):
            self.cpu.step()
        calm = 0
        while calm < 2:                      # on continue tant que l'éditeur dessine encore (sortie UART qui progresse)
            before = len(self.cpu.uart_tx)
            for _ in range(150_000):
                self.cpu.step()
            calm = calm + 1 if len(self.cpu.uart_tx) == before else 0
        new = bytes(self.cpu.uart_tx[self.pos:])
        self.pos = len(self.cpu.uart_tx)
        if not self.started:
            k = new.find(b'\x1b[0m')          # tout ce qui précède vient du moniteur (écho de « run … »)
            if k < 0:
                return
            new = new[k:]
            self.started = True
        self.term.feed(new)

    def key(self, data, idle=IDLE):
        if isinstance(data, str):
            data = data.encode('latin-1')
        self.cpu.uart_rx.extend(data)
        self.sess.run(lambda: not self.cpu.uart_rx, 60_000_000)
        self.settle(idle)

    def vram(self):
        return self.sess.vram_text()

    def vram_rev(self):
        return [[(self.cpu.vram[y * 80 + x] >> 12) != 0 for x in range(80)] for y in range(30)]

    def mem_text(self):
        """Le texte en mémoire (TEXT = 0x2300, LEN en 0x2001)."""
        n = self.cpu.mem[0x2001]
        return ''.join(chr(self.cpu.mem[0x2300 + i] & 0xFF) for i in range(n))

    def card_file(self, name):
        part = self.img + '.after'
        dump_card(self.card, part, 0, 40 * 2048)
        rc, o = mcat(part, name)
        return rc, o, part
