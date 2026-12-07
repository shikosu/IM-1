#!/usr/bin/env python3
"""Copie im1_ref.v du dépôt dans le projet Gowin en gardant les 3 chemins ABSOLUS de im1r_top
(MONITOR_HEX, EXT_HEX, FONT_HEX) que le projet Gowin utilise (sans eux, la carte démarre avec le mauvais moniteur).
Usage : python3 outils/vers_gowin.py [dossier_src_gowin]      (défaut : ~/Documents/FPGA/im1/src)
L'ancien fichier du projet est sauvegardé UN DOSSIER AU-DESSUS de src/ (im1_ref_avant_copie.v)."""
import os, re, shutil, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
dst_dir = os.path.expanduser(sys.argv[1] if len(sys.argv) > 1 else '~/Documents/FPGA/im1/src')
src, dst = os.path.join(ROOT, 'im1_ref.v'), os.path.join(dst_dir, 'im1_ref.v')
new = open(src, encoding='utf-8').read()
old = open(dst, encoding='utf-8').read()
pat = {k: re.compile(r'^(\s*parameter %s\s*=\s*)"[^"]*"' % k, re.M) for k in ('MONITOR_HEX', 'EXT_HEX', 'FONT_HEX')}
for k, p in pat.items():
    top_old = old[old.index('module im1r_top'):]
    m = p.search(top_old)
    if not m or not m.group(0).split('"')[1].startswith('/'):
        raise SystemExit(f'{k} : pas de chemin absolu dans {dst} (rien copié)')
    path = m.group(0).split('"')[1]
    i = new.index('module im1r_top')
    head, tail = new[:i], new[i:]
    tail, n = p.subn(lambda mm, path=path: mm.group(1) + '"' + path + '"', tail, count=1)
    assert n == 1, k
    new = head + tail
shutil.copy(dst, os.path.join(os.path.dirname(dst_dir.rstrip('/')), 'im1_ref_avant_copie.v'))
open(dst, 'w', encoding='utf-8').write(new)
print('copié :', dst)
for k in pat:
    print('  ', re.search(r'parameter %s\s*=\s*"[^"]*"' % k, new[new.index('module im1r_top'):]).group(0))
