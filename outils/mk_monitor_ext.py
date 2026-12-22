#!/usr/bin/env python3
"""Fabrique l'extension du moniteur (0x9000-0x9FFF, rapport 08 phase M6) : monitor_ext.hex.

À lancer APRÈS outils/mk_monitor_uart.py (il lit monitor_uart.asm pour connaître les adresses du moniteur).
  entrée : outils/monitor_ext.asm (le code de l'extension)
  sorties : monitor_ext_full.asm (le source complet, avec les .equ et les relais), monitor_ext.hex (4096 mots bruts,
            adresse 0 = 0x9000, pour $readmemh), monitor_ext.lst (hex annoté)
Usage : python3 outils/mk_monitor_ext.py   (depuis la racine du dépôt)
"""
import os, re, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__))))
import asmpp
from im1asm import Asm, AsmError

BASE, WORDS = 0x9000, 0x1000
# routines du moniteur appelées par « CALL nom » depuis l'extension : remplacées par un relais (le CALL ne porte que de ±2048 mots)
RELAYABLE = ['fs_ens', 'fs_pname', 'fsi_inv', 'fs_find', 'fs_slot', 'fat_get', 'fat_set', 'alloc_one', 'clu2lba', 'lba_rd', 'lba_wr',
             'nxt_end', 'm32cp', 'm32add', 'm32sub', 'm32addk', 'm32subk', 'm32cmp', 'm32shl', 'm32shr', 'parse_hex']

mon_src = open('monitor_uart.asm', encoding='utf-8').read()
mon = Asm(mon_src, os.getcwd())
mon.assemble()
code_labels = set(re.findall(r'^([A-Za-z_]\w*):', mon_src, flags=re.M))
equs, mlabels = {}, {}
for name, val in mon.labels.items():
    (mlabels if name in code_labels else equs)[name] = val

ext = open('outils/monitor_ext.asm', encoding='utf-8').read()
import gif_ext
if os.environ.get('IM1_GIF_ROM'):
    # lecteur de GIF DANS la ROM (2414 mots au total : dépasse 2048, la ROM passe de 4 à 8 BSRAM : NE TIENT PAS dans la carte, rapport 14 §5)
    gif = gif_ext.corps()
    gif_cmd = 'x_gif:  CALL GX_start\n        J    x_main\n'
else:
    # commande GIF = « run gif.imx » : R4 pointe sur le nom du programme, on saute dans cmd_run du moniteur
    gif = ''
    gif_cmd = ('x_gif:  LI   R4, x_gif_n\n        LI   R3, M_cmd_run\n        JALR R0, R3, 0\n'
               'x_gif_n: .string " gif.imx"\n')
ext += gif_cmd
_t = ext + gif
own = set(re.findall(r'^([A-Za-z_]\w*):', _t, flags=re.M)) | set(re.findall(r'^\.equ\s+(\w+)', _t, flags=re.M | re.I))
clash = sorted(n for n in own if n in equs or n in mlabels or ('M_' + n) in own)
clash = [n for n in clash if n in equs or n in mlabels]
if clash:
    sys.exit('noms de l\'extension déjà pris par le moniteur : ' + ', '.join(clash))

ext = asmpp.expand(ext)
used = []
def relay(m):
    used.append(m.group(2))
    return m.group(1) + 'rl_' + m.group(2)
ext = re.sub(r'^(\s*(?:[A-Za-z_]\w*:\s*)?CALL\s+)(' + '|'.join(RELAYABLE) + r')\b', relay, ext, flags=re.M)
used = sorted(set(used))
for n in used:
    if n not in mlabels:
        sys.exit(f'routine du moniteur introuvable : {n}')

head = ['; =============================================================================',
        '; FICHIER GÉNÉRÉ par outils/mk_monitor_ext.py : ne pas modifier à la main.',
        '; Partie 1 : constantes et adresses du moniteur (monitor_uart.asm)',
        '; =============================================================================']
for n, v in sorted(equs.items(), key=lambda kv: kv[0]):
    if n in ('EXT_API', 'EXT_BK', 'EXT_MT', 'EXT_GIF', 'EXT_PNUP', 'EXT_TAB'):
        continue
    head.append(f'.equ {n}, 0x{v:04X}')
for n, v in sorted(mlabels.items(), key=lambda kv: kv[1]):
    head.append(f'.equ M_{n}, 0x{v:04X}')
tail = ['', '; ---- relais vers le moniteur (R3 est libre : les routines appelées reçoivent leurs arguments dans R1, R2) ----']
for n in used:
    tail += [f'rl_{n}: LI   R3, M_{n}', '        JALR R0, R3, 0']
full = ('\n'.join(head) + '\n; Partie 2 : outils/monitor_ext.asm\n' + ext + '\n'.join(tail) + '\n'
        + asmpp.expand(gif))   # le lecteur de GIF après les relais (les CALL rl_… de l'extension doivent rester à ±2047 mots)
open('monitor_ext_full.asm', 'w', encoding='utf-8').write(full)

a = Asm(full, os.getcwd())
try:
    a.assemble()
except AsmError as e:
    sys.exit(f'ERREUR : {e}')
lo, hi = min(a.mem), max(a.mem)
if lo < BASE or hi >= BASE + WORDS:
    sys.exit(f'ERREUR : l\'extension sort de 0x{BASE:04X}-0x{BASE + WORDS - 1:04X} (0x{lo:04X}-0x{hi:04X})')
words = [0] * WORDS
for addr, w in a.mem.items():
    words[addr - BASE] = w
open('monitor_ext.hex', 'w').write('\n'.join(f'{w:04X}' for w in words) + '\n')
open('monitor_ext.lst', 'w', encoding='utf-8').write(a.hexfile('monitor_ext : extension du moniteur 0x9000'))
open('monitor_ext.sym', 'w', encoding='utf-8').write(
    '\n'.join(f'{v:04X} {k}' for k, v in sorted(a.labels.items(), key=lambda kv: kv[1]) if k in set(re.findall(r'^([A-Za-z_]\w*):', full, flags=re.M))) + '\n')
hi = max(x for x in a.mem if x < 0x97FD)          # 0x97FD-0x97FF : entrée EXT_BOOT (démarrage automatique), à part
assert max(a.mem) == 0x97FF and hi < 0x97FD, 'le code de l\'extension déborde sur EXT_BOOT (0x97FD) ou va au-delà'
print(f'monitor_ext.hex genere : {hi - BASE + 1} mots utilises sur {WORDS} (0x{BASE:04X}-0x{hi:04X}, + EXT_BOOT 0x97FD), {len(used)} relais')
