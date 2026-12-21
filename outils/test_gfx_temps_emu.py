#!/usr/bin/env python3
"""Les démos graphiques lancées l'une après l'autre sans reset de la carte, et quand TIMER_MS et GFX_VFRAME passent 0x8000 (panne vue sur les vraies cartes, rapport 16 §28.6).

Chaque démo compare « heure - échéance » à 0. BLT / BGE regardent N ^ V : si l'échéance est après 0x8000 et l'heure avant,
la soustraction déborde (V = 1) et le délai paraissait dépassé tout de suite. Un TST après la soustraction remet V à 0.
Ici TIMER_MS (0xF020) et GFX_VFRAME (0xF0A4) sont décalés pour que les attentes tombent sur ce passage, et sur 0xFFFF -> 0.
Contre-épreuve : gfx_2d sans ses TST doit échouer.
Enchaînement : mêmes démos, même carte, sans reset : GFX_PIX garde son reste d'une démo à l'autre (2e panne de gfx_2d du §28.6).
Lancer : python3 outils/test_gfx_temps_emu.py      (dernière ligne : « ECHECS : 0 »)"""
import os, re, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import asmpp
import mkimx
from im1asm import Asm, expand_includes
from im1emu import Session
from gfx_card import GfxCard

os.makedirs(os.path.join(ROOT, 'build'), exist_ok=True)
DEMOS = {
    'gfx_2d':    dict(NFR=8, TSHOW=3),
    'gfx_cube':  dict(NFR=8, TSHOW=3, NBA=6, NBB=6, NBC=10),
    'gfx_tex':   dict(NFR=8, TSHOW=3),
    'gfx_img':   dict(TSTAT=3, TALT=6, TTXT=3),
    'gfx_sdram': dict(NBK=1),
}


def prepare(nom, sans_tst=False):
    text = open(os.path.join(ROOT, 'exemples', nom + '.asm'), encoding='utf-8').read()
    for k, v in DEMOS[nom].items():
        text, n = re.subn(r'^\.equ %s,\s+\d+' % k, '.equ %s, %d' % (k, v), text, flags=re.M)
        assert n == 1, (nom, k)
    if sans_tst:
        text, n = re.subn(r'^\s+TST\s+R\d\s+; V = 0 :.*\n', '', text, flags=re.M)
        assert n >= 1, nom
    p = os.path.join(ROOT, 'build', nom + ('_temps0.asm' if sans_tst else '_temps.asm'))
    open(p, 'w', encoding='utf-8').write(text)
    data, org, _ = mkimx.build(p)
    a = Asm(asmpp.expand(expand_includes(text, os.path.dirname(p))))
    a.assemble()
    skip = {a.labels[x] for x in ('wb1', 'nd_lp', 'wv_lp', 'wi_lp') if x in a.labels}
    return [int.from_bytes(data[i:i + 2], 'big') for i in range(2, len(data), 2)], org, skip, a.labels.get('x_bench')


class Carte(GfxCard):
    dv = 0

    def reg_read(self, r):
        v = super().reg_read(r)
        return (v + self.dv) & 0xFFFF if r == 4 else v


class Banc:
    """Le moniteur et une carte ; on y lance autant de programmes qu'on veut, sans reset."""
    def __init__(self, ms=0, vf=0):
        self.g = Carte(etape=9); self.g.dv = vf
        self.s = Session(os.path.join(ROOT, 'monitor_uart.hex'), None, gfx=self.g)
        io0 = self.s.cpu.io_read
        self.s.cpu.io_read = lambda r: (io0(r) + ms) & 0xFFFF if r == 0x20 else io0(r)

    def lance(self, prog):
        words, org, skip, bench = prog
        g, cpu = self.g, self.s.cpu
        for i, w in enumerate(words):
            cpu.mem[org + i] = w
        cpu.uart_rx.extend(b'g %04X\r' % org)
        start = len(cpu.uart_tx)
        st = dict(last=start, bench=False, touche=False)

        def hook():
            pc = cpu.pc
            if pc == bench:
                st['bench'] = True
            if pc in skip and not st['bench']:                   # sauter l'attente jusqu'au blanking suivant (comme test_gfx_2d_emu)
                nv = g.next_vblank(cpu.cycles)
                if nv - cpu.cycles > 800:
                    cpu.cycles = nv - 400
            if len(cpu.uart_tx) != st['last']:
                st['last'] = len(cpu.uart_tx)
                fin = bytes(cpu.uart_tx[max(start, len(cpu.uart_tx) - 12):])
                if not st['touche'] and b'moniteur' in fin:      # « une touche : retour au moniteur »
                    st['touche'] = True
                    cpu.uart_rx.append(ord('x'))
                return st['touche'] and fin.endswith(b'> ')
            return False
        try:
            self.s.run(hook, 600_000_000)
        except TimeoutError:
            return 'TROP LONG ' + bytes(cpu.uart_tx[start:]).decode('latin-1')
        return bytes(cpu.uart_tx[start:]).decode('latin-1')


def lance(prog, ms, vf):
    return Banc(ms, vf).lance(prog)


fails = 0
def check(nom, ok, info=''):
    global fails
    fails += not ok
    print(('OK    ' if ok else 'ECHEC ') + nom + ('' if ok else '\n' + info[-900:]), flush=True)


#  décalages : (TIMER_MS, GFX_VFRAME) au départ ; 0x7800 = l'échéance de 3 s de la scène tombe après 0x8000
PROGS = {nom: prepare(nom) for nom in DEMOS}
for nom, prog in PROGS.items():
    for ms, vf in ((0, 0), (0x7800, 0x7FF8), (0x7FC0, 0x7FFE), (0xFFC0, 0xFFFE)):
        out = lance(prog, ms, vf)
        check(f'{nom} : TIMER_MS part de {ms:04X}, GFX_VFRAME de {vf:04X}', 'RESULTAT : OK' in out, out)
out = lance(prepare('gfx_2d', sans_tst=True), 0x7800, 0)
check("contre-épreuve : gfx_2d sans les TST redonne la panne vue sur les cartes (« le moteur ne finit pas », pixels tous justes)",
      'le moteur ne finit pas' in out and 'RESULTAT : ECHEC' in out and 'pixels faux : 0' in out, out)
#  enchaînement sans reset : chaque démo deux fois de suite, puis après les autres
banc = Banc()
for i, nom in enumerate(('gfx_sdram', 'gfx_img', 'gfx_2d', 'gfx_2d', 'gfx_cube', 'gfx_cube', 'gfx_tex', 'gfx_tex', 'gfx_2d', 'gfx_cube', 'gfx_img', 'gfx_sdram')):
    out = banc.lance(PROGS[nom])
    check(f'enchaînement sans reset, n° {i + 1} : {nom}', 'RESULTAT : OK' in out, out)
print('ECHECS :', fails)
sys.exit(1 if fails else 0)
