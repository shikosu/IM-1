#!/usr/bin/env python3
"""Test de exemples/tone.asm dans l'émulateur : le moniteur lance le programme, la sortie son doit être un sinus de
492 Hz sans AUCUN trou (aucun sous-débit), au bon volume ; une touche l'arrête et rend la main au moniteur."""
import os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mkimx
from im1emu import Session, AUD_PERIOD

fails = 0
def check(c, m):
    global fails
    if not c:
        fails += 1
        print('ECHEC', m)

data, org, n = mkimx.build('exemples/tone.asm')
words = [int.from_bytes(data[i:i + 2], 'big') for i in range(0, len(data), 2)][1:]
s = Session('monitor_uart.hex')
for i, w in enumerate(words):
    s.cpu.mem[org + i] = w
s.cpu.uart_rx.extend(b'g %04X\r' % org)
s.run(lambda: s.cpu.cycles > 12_000_000)           # 0,48 s de temps réel
cpu = s.cpu
cpu.audio_update()
check(b'Note pure' in bytes(cpu.uart_tx), 'message affiché')
played = [(t, v) for t, v in cpu.audio_out]
check(len(played) > 6000, f'{len(played)} échantillons joués')
check(all(v is not None for _, v in played), 'sous-débit (trou) pendant la note')
check(all(b[0] - a[0] == AUD_PERIOD for a, b in zip(played, played[1:])), 'échantillons irréguliers')
vals = [v for _, v in played]
ref = [128 + round(100 * math.sin(2 * math.pi * k / 32)) for k in range(32)]
# la table doit tourner sans glissement : période de 32 échantillons exacte
off = next((o for o in range(32) if vals[o:o + 32] == ref), None)
check(off is not None, 'une période complète du sinus est présente')
if off is not None:
    ok = all(vals[k] == ref[(k - off) % 32] for k in range(off, len(vals)))
    check(ok, 'le sinus est parfaitement périodique (pas de saut)')
print(f'{len(played)} échantillons, période repérée au rang {off}')
# une touche arrête le programme
cpu.kbd.append(0x0004)
s.run(s.at_prompt)
check(cpu.aud_play == 0 and cpu.aud_amp == 0, 'son éteint après la touche')
print('ECHECS :', fails)
sys.exit(1 if fails else 0)
