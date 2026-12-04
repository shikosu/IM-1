#!/usr/bin/env python3
"""Tests du système de fichiers FAT32 du moniteur (émulateur outils/im1emu.py) : lecture, écriture, suppression,
vérification par fsck.fat et mtools sur l'image modifiée."""
import os, sys, re, subprocess
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import *

FAIL = 0
def check(name, cond, info=''):
    global FAIL
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        FAIL += 1

def body(out):
    """sortie d'une commande sans l'écho de la ligne tapée ni l'invite"""
    lines = out.split('\n')
    return '\n'.join(lines[1:]).rsplit('> ', 1)[0]

def scenario(tag, spc, offset, mbr, size_mb=40):
    print('==', tag)
    img = f'build/fs_{tag}.img'
    files = {'HELLO.TXT': b'Bonjour IM-1\nligne 2\n', 'GROS.TXT': b'0123456789ABCDEF\n' * 300,
             'VIDE.TXT': b'', 'NOTES.MD': b'x'}
    make_image(img, size_mb=size_mb, spc=spc, files=files)
    total = size_mb * 2048
    sess, card = new_session(load_card(img, offset, mbr))
    out = sess.line('fs')
    check(f'{tag}: fs', body(out).strip() == 'OK', out)
    out = sess.line('ls')
    check(f'{tag}: ls', all(x in out for x in ('HELLO.TXT', 'GROS.TXT', '5100', 'VIDE.TXT', 'NOTES.MD')), out)
    out = body(sess.line('cat hello.txt'))
    check(f'{tag}: cat', out.strip() == 'Bonjour IM-1\nligne 2', repr(out))
    out = body(sess.line('cat gros.txt'))
    check(f'{tag}: cat gros', out.count('0123456789ABCDEF') == 300, str(out.count('0123456789ABCDEF')))
    check(f'{tag}: cat vide', body(sess.line('cat vide.txt')).strip() == '')
    check(f'{tag}: introuvable', 'introuvable' in sess.line('cat absent.txt'))
    check(f'{tag}: nom invalide', 'invalide' in sess.line('cat trop_long_nom.txt'))

    # ---- écriture via l'API ----
    big = bytes((i * 7 + 3) % 94 + 32 for i in range(1500)).replace(b'\n', b' ')   # 3 secteurs, pas de LF
    txt = b'ligne un\nligne deux\nfin\n'
    res, _ = run_api(sess, [
        (1, 'n1', 0, 0), (4, 'd1', 1, len(big)),          # NEW.TXT = big
        (1, 'n2', 0, 0), (4, 'd2', 1, len(txt)),          # HELLO.TXT remplacé (plus petit)
        (1, 'n3', 0, 0), (4, 'd3', 1, 5000),              # GROS.TXT remplacé (plus grand)
        (1, 'n4', 0, 0), (5, 0, 0, 0),                    # NOTES.MD supprimé
        (1, 'n5', 0, 0), (4, 'd2', 1, 0),                 # EMPTY.TXT = fichier vide
    ], data={'n1': cstr('new.txt'), 'n2': cstr('hello.txt'), 'n3': cstr('gros.txt'), 'n4': cstr('notes.md'), 'n5': cstr('empty.txt'),
             'd1': chars(big), 'd2': chars(txt), 'd3': chars((b'ABCDEFGHIJ' * 500))})
    print('  résultats API :', [f'{a:04X}' for a, b in res])
    check(f'{tag}: API ok', all(a == 0 for a, b in res[1::2]) and all(a == 0 for a, b in res[0::2]), str(res))

    # ---- vérification externe ----
    part = f'build/fs_{tag}_after.img'
    dump_card(card, part, offset, total)
    rc, o = fsck(part)
    check(f'{tag}: fsck.fat', rc == 0, o)
    names = [n.split('/')[-1] for n in mls(part)]
    check(f'{tag}: mdir', 'NEW.TXT' in names and 'EMPTY.TXT' in names and 'NOTES.MD' not in names, str(names))
    rc, d = mcat(part, 'NEW.TXT'); check(f'{tag}: NEW.TXT contenu', d == big, f'{len(d)} octets')
    rc, d = mcat(part, 'HELLO.TXT'); check(f'{tag}: HELLO.TXT remplacé', d == txt, repr(d[:40]))
    rc, d = mcat(part, 'GROS.TXT'); check(f'{tag}: GROS.TXT remplacé', d == b'ABCDEFGHIJ' * 500, f'{len(d)}')
    rc, d = mcat(part, 'EMPTY.TXT'); check(f'{tag}: EMPTY.TXT', d == b'', f'{len(d)}')
    # et le moniteur relit ce qu'il a écrit
    out = body(sess.line('cat hello.txt'))
    check(f'{tag}: relecture', out.strip() == 'ligne un\nligne deux\nfin', repr(out))
    out = sess.line('rm new.txt')
    check(f'{tag}: rm', body(out).strip() == 'OK', out)
    dump_card(card, part, offset, total)
    rc, o = fsck(part); check(f'{tag}: fsck après rm', rc == 0, o)
    check(f'{tag}: rm effectif', 'NEW.TXT' not in [n.split('/')[-1] for n in mls(part)])
    return sess, card


def scenario_frag():
    print('== frag (chaîne fragmentée sur plusieurs secteurs de FAT)')
    img = 'build/fs_frag.img'
    files = {f'F{i:03d}.DAT': bytes([65 + i % 26]) * 700 for i in range(150)}   # 2 clusters chacun (spc=1)
    make_image(img, size_mb=40, spc=1, files=files)
    for i in range(0, 150, 2):                                                    # trous un fichier sur deux
        subprocess.run(['mdel', '-i', img, f'::F{i:03d}.DAT'], check=True)
    total = 40 * 2048
    sess, card = new_session(load_card(img, 0, False))
    data = bytes((i * 31 + 7) % 90 + 33 for i in range(20000))
    res, _ = run_api(sess, [(1, 'n1', 0, 0), (4, 'd1', 1, len(data))], data={'n1': cstr('big.dat'), 'd1': chars(data)})
    check('frag: API', all(a == 0 for a, b in res), str(res))
    part = 'build/fs_frag_after.img'
    dump_card(card, part, 0, total)
    rc, o = fsck(part); check('frag: fsck', rc == 0, o)
    rc, d = mcat(part, 'BIG.DAT'); check('frag: contenu', d == data, f'{len(d)} octets')
    out = body(sess.line('cat f001.dat'))
    check('frag: lecture d\'un fichier voisin', out.strip() == 'B' * 700, out[:30])
    res, _ = run_api(sess, [(1, 'n1', 0, 0), (5, 0, 0, 0)], data={'n1': cstr('big.dat')})
    dump_card(card, part, 0, total)
    rc, o = fsck(part); check('frag: fsck après suppression', rc == 0, o)

def scenario_full():
    print('== full (carte pleine)')
    img = 'build/fs_full.img'
    size_mb = 4
    make_image(img, size_mb=size_mb, spc=1, files={'KEEP.TXT': b'garde-moi\n'})
    # remplit presque tout avec un gros fichier : on laisse 12 clusters libres
    r = subprocess.run(['mdir', '-i', img, '::'], capture_output=True, text=True)
    m = re.search(r'([\d ]+) bytes free', r.stdout)
    free = int(m.group(1).replace(' ', ''))
    fill = free - 12 * 512
    tmp = 'build/fill.bin'
    open(tmp, 'wb').write(b'z' * fill)
    subprocess.run(['mcopy', '-i', img, tmp, '::FILL.BIN'], check=True)
    total = size_mb * 2048
    sess, card = new_session(load_card(img, 0, False))
    data = b'Q' * 9000                                                             # 18 clusters : ne tient pas
    res, _ = run_api(sess, [(1, 'n1', 0, 0), (4, 'd1', 1, len(data))], data={'n1': cstr('new.txt'), 'd1': chars(data)})
    check('full: écriture refusée (carte pleine)', res[1][0] == 0x1005, str(res))
    part = 'build/fs_full_after.img'
    dump_card(card, part, 0, total)
    rc, o = fsck(part); check('full: fsck (aucune fuite de clusters)', rc == 0, o)
    check('full: pas de NEW.TXT', 'NEW.TXT' not in [n.split('/')[-1] for n in mls(part)])
    # remplacement impossible : l'ancien fichier reste intact
    res, _ = run_api(sess, [(1, 'n1', 0, 0), (4, 'd1', 1, len(data))], data={'n1': cstr('keep.txt'), 'd1': chars(data)})
    check('full: remplacement refusé', res[1][0] == 0x1005, str(res))
    rc, d = mcat(part, 'KEEP.TXT') if False else (0, b'')
    dump_card(card, part, 0, total)
    rc, d = mcat(part, 'KEEP.TXT'); check('full: ancien KEEP.TXT intact', d == b'garde-moi\n', repr(d))
    rc, o = fsck(part); check('full: fsck après échec de remplacement', rc == 0, o)
    small = b'ok ' * 1000                                                          # 3000 octets = 6 clusters : tient
    res, _ = run_api(sess, [(1, 'n1', 0, 0), (4, 'd1', 1, len(small))], data={'n1': cstr('small.txt'), 'd1': chars(small)})
    check('full: petite écriture acceptée', all(a == 0 for a, b in res), str(res))
    dump_card(card, part, 0, total)
    rc, d = mcat(part, 'SMALL.TXT'); check('full: SMALL.TXT contenu', d == small)
    rc, o = fsck(part); check('full: fsck final', rc == 0, o)

def scenario_run():
    print('== run / noms longs')
    img = 'build/fs_run.img'
    prog = Asm('.org 0x1100\nPUSH R7\nLLI R1, 0x58\nLLI R5, 0x10\nJALR R7, R5, 0\nPOP R7\nRET\n').assemble()
    words = [prog[a] for a in sorted(prog)]
    imx = b''.join(w.to_bytes(2, 'big') for w in [0x1100] + words)
    make_image(img, files={'TEST.IMX': imx, 'Un Nom Tres Long.txt': b'long\n', 'minus.txt': b'min\n'})
    sess, card = new_session(load_card(img, 0, False))
    out = sess.line('run test.imx')
    check('run: programme exécuté', body(out).strip() in ('X', 'X\nOK'), repr(out))
    out = sess.line('ls')
    check('run: ls avec nom long (alias 8.3)', '~' in out and 'MINUS.TXT' in out, out)
    alias = [l.split()[0] for l in out.split('\n') if '~' in l][0]
    check('run: cat par l\'alias 8.3', body(sess.line('cat ' + alias)).strip() == 'long', alias)
    check('run: cat minuscules', body(sess.line('CAT Minus.TXT')).strip() == 'min')
    out = sess.line('run minus.txt')
    check('run: fichier sans extension IMX refusé', body(out).strip() == '?', repr(out))

if __name__ == '__main__':
    which = sys.argv[1:] or ['flat1', 'mbr8']
    plans = {'flat1': ('flat1', 1, 0, False), 'mbr8': ('mbr8', 8, 2048, True), 'far': ('far', 4, 100000, True)}
    for w in which:
        if w == 'frag': scenario_frag()
        elif w == 'full': scenario_full()
        elif w == 'run': scenario_run()
        else: scenario(*plans[w])
    print('echecs :', FAIL)
    sys.exit(1 if FAIL else 0)
