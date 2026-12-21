#!/usr/bin/env python3
"""exemples/gfx_diag.asm dans l'émulateur : sans panne, puis avec chacune des trois pannes qu'il doit reconnaître.
Lancer : python3 outils/test_gfx_diag_emu.py      (dernière ligne : « ECHECS : 0 »)"""
import os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import mkimx
from im1emu import Session
from gfx_card import GfxCard

os.makedirs(os.path.join(ROOT, 'build'), exist_ok=True)
text = open(os.path.join(ROOT, 'exemples', 'gfx_diag.asm'), encoding='utf-8').read()
for nom, val in (('NA', 2), ('NB', 2), ('NREP', 300)):                 # version courte
    text, n = re.subn(r'^\.equ %s, +\d+' % nom, '.equ %s, %d' % (nom, val), text, flags=re.M)
    assert n == 1, nom
COURT = os.path.join(ROOT, 'build', 'gfx_diag_court.asm')
open(COURT, 'w', encoding='utf-8').write(text)
data, ORG, _ = mkimx.build(COURT)
WORDS = [int.from_bytes(data[i:i + 2], 'big') for i in range(2, len(data), 2)]


class Panne(GfxCard):
    """Une panne à la lecture de GFX_CNT n° 200 (phase 1) et n° 900 (phase 2)."""
    def __init__(self, quoi):
        super().__init__()
        self.quoi, self.n = quoi, 0

    def reg_read(self, r):
        if r == 6:
            self.n += 1
            if self.n in (200, 900):
                if self.quoi == 'reset':
                    self.test = 0; self.cnt = 1; self.gwin_bank = 0
                elif self.quoi == 'compteur':
                    self.cnt = (self.cnt + 0x3A51) & 0xFFFF
                elif self.quoi == 'lecture':
                    return super().reg_read(r) ^ 0x0140
        return super().reg_read(r)


def essai(card):
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'))
    cpu = s.cpu
    for i, w in enumerate(WORDS):
        cpu.mem[ORG + i] = w
    cpu.gfx = card
    start = len(cpu.uart_tx)
    cpu.uart_rx.extend(b'g %04X\r' % ORG)
    s.run(lambda: not cpu.uart_rx, 1_000_000)
    n = 0
    while not s.at_prompt():
        cpu.step(); n += 1
        if n > 5_000_000:
            return 'TROP LONG'
    return bytes(cpu.uart_tx[start:]).decode('latin-1').replace('\r\n', '\n')


fails = 0
for quoi, attendu in (('aucune', (0, 0, 0)), ('reset', (1, 0, 0)), ('lecture', (0, 1, 0)), ('compteur', (0, 0, 1))):
    out = essai(GfxCard() if quoi == 'aucune' else Panne(quoi))
    vus = [tuple(int(x, 16) for x in m) for m in
           re.findall(r'REMISE A ZERO (\w{4})  LECTURE FAUSSE (\w{4})  COMPTEUR SAUTE (\w{4})', out)]
    ok = vus == [attendu, attendu] and ('RESULTAT : OK' in out) == (quoi == 'aucune')
    print('OK    ' if ok else 'ECHEC ', 'panne', quoi, vus)
    if not ok:
        fails += 1; print(out)
out = essai(GfxCard(present=False))
ok = 'ABSENTE' in out
print('OK    ' if ok else 'ECHEC ', 'carte absente'); fails += not ok
print('ECHECS :', fails)
