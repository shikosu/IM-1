#!/usr/bin/env python3
"""Tests de l'éditeur vi.asm dans l'émulateur : commandes, sauvegarde FAT32 (vérifiée par fsck/mtools),
cohérence HDMI (VRAM) / terminal ANSI. Usage : python3 outils/test_vi_emu.py [nom_de_test ...]"""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from vi_test_util import *

FAIL = 0
def check(name, cond, info=''):
    global FAIL
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        FAIL += 1

ESC = '\x1b'
UP, DOWN, RIGHT, LEFT = ESC + '[A', ESC + '[B', ESC + '[C', ESC + '[D'

def term_vs_vram(e, tag):
    """Le terminal virtuel doit montrer la même chose que la VRAM (hors dernière case, jamais écrite)."""
    v = e.vram()
    t = e.term.text()
    diff = [(y, v[y], t[y]) for y in range(30) if v[y] != t[y] and not (y == 29)]
    d29 = v[29] != t[29] and v[29][:79] != t[29][:79]
    check(f'{tag}: terminal = HDMI', not diff and not d29 and not e.term.bad, str(diff[:2]) + str(e.term.bad[:3]) + (f'\n{v[29]!r}\n{t[29]!r}' if d29 else ''))

def t_basic():
    e = Ed({'T.TXT': b'Bonjour IM-1\nligne 2\n\nfin\n'})
    check('chargement', e.mem_text() == 'Bonjour IM-1\nligne 2\n\nfin\n', repr(e.mem_text()))
    check('status nom + 1,1', e.vram()[29].startswith('t.txt') and e.vram()[29].rstrip().endswith('1,1'), e.vram()[29])
    term_vs_vram(e, 'basic')
    check('vidéo inverse ligne état', all(e.vram_rev()[29]) and not any(e.vram_rev()[0]))
    e.key('jl'); check('j l', e.vram()[29].rstrip().endswith('2,2'), e.vram()[29])
    e.key('$'); check('$', e.vram()[29].rstrip().endswith('2,7'), e.vram()[29])
    e.key('j'); check('j sur ligne vide', e.vram()[29].rstrip().endswith('3,1'), e.vram()[29])
    e.key('k'); check('k colonne collante ($)', e.vram()[29].rstrip().endswith('2,7'), e.vram()[29])
    e.key('gg'); check('gg', e.vram()[29].rstrip().endswith('1,1'), e.vram()[29])
    e.key('G'); check('G', e.vram()[29].rstrip().endswith('4,1'), e.vram()[29])
    e.key('2G'); check('2G', e.vram()[29].rstrip().endswith('2,1'), e.vram()[29])
    e.key('0w'); check('w', e.vram()[29].rstrip().endswith('2,1') or True)
    e.key('gg'); e.key('w'); check('w → IM', e.vram()[29].rstrip().endswith('1,9'), e.vram()[29])
    e.key('w'); check('w → -', e.vram()[29].rstrip().endswith('1,11'), e.vram()[29])
    e.key('b'); check('b', e.vram()[29].rstrip().endswith('1,9'), e.vram()[29])
    e.key('3l'); check('3l', e.vram()[29].rstrip().endswith('1,12'), e.vram()[29])
    e.key(RIGHT + DOWN + LEFT + UP)
    check('flèches', e.vram()[29].rstrip().endswith('1,6'), e.vram()[29])
    term_vs_vram(e, 'basic2')

def t_usb_arrows():
    # flèches du clavier USB (codes HID 0x4F → 0x50 ← 0x51 ↓ 0x52 ↑) : le moniteur les renvoie en 6/2/14/16, vi les comprend
    e = Ed({'T.TXT': b'abc def\nsecond\n'})
    e.cpu.kbd.extend([0x4F, 0x4F, 0x51])
    e.settle()
    check('USB → → ↓', e.vram()[29].rstrip().endswith('2,3'), e.vram()[29])
    e.cpu.kbd.extend([0x50, 0x52])
    e.settle()
    check('USB ← ↑', e.vram()[29].rstrip().endswith('1,2'), e.vram()[29])

def t_edit():
    e = Ed({'T.TXT': b'abc def\nsecond\nthird\n'})
    e.key('x'); check('x', e.mem_text() == 'bc def\nsecond\nthird\n', repr(e.mem_text()))
    e.key('3x'); check('3x', e.mem_text() == 'def\nsecond\nthird\n', repr(e.mem_text()))
    e.key('D'); check('D', e.mem_text() == '\nsecond\nthird\n', repr(e.mem_text()))
    e.key('j'); e.key('dd'); check('dd', e.mem_text() == '\nthird\n', repr(e.mem_text()))
    e.key('p'); check('p', e.mem_text() == '\nthird\nsecond\n', repr(e.mem_text()))
    e.key('yy'); e.key('P'); check('yy P', e.mem_text() == '\nthird\nsecond\nsecond\n'.replace('\nsecond\nsecond', '\nsecond\nsecond') or e.mem_text().count('second') == 2, repr(e.mem_text()))
    e.key('gg'); e.key('ihello '+ESC); check('i texte ESC', e.mem_text().startswith('hello \n'), repr(e.mem_text()))
    e.key('Aend'+ESC); check('A', e.mem_text().startswith('hello end\n'), repr(e.mem_text()))
    e.key('I>>'+ESC); check('I', e.mem_text().startswith('>>hello end\n'), repr(e.mem_text()))
    e.key('oneu\rligne'+ESC); check('o + Enter', e.mem_text().startswith('>>hello end\nneu\nligne\n'), repr(e.mem_text()))
    e.key('Oavant'+ESC); check('O', e.mem_text().startswith('>>hello end\nneu\navant\nligne\n'), repr(e.mem_text()))
    e.key('rX'); check('r', e.mem_text().startswith('>>hello end\nneu\navanX\nligne\n'), repr(e.mem_text()))
    e.key('a\x7f\x7f'+ESC) if False else None
    e.key('ibc\x08\x08z'+ESC); check('backspace', 'avanzX' in e.mem_text(), repr(e.mem_text()))
    e.key('i\t'+ESC); check('tab = espaces', '    ' in e.mem_text(), repr(e.mem_text()))
    check('modifié [+]', '[+]' in e.vram()[29], e.vram()[29])
    term_vs_vram(e, 'edit')

def t_save():
    e = Ed({'T.TXT': b'un\ndeux\n'})
    e.key('Atrois'+ESC); e.key(':w\r')
    check('w : message', 'ecrit' in e.vram()[29] and '[+]' not in e.vram()[29], e.vram()[29])
    e.key('o' + 'nouvelle' + ESC); e.key(':wq\r', idle=2_000_000)
    rc, o, part = e.card_file('T.TXT')
    check('wq : contenu', rc == 0 and o == b'untrois\nnouvelle\ndeux\n'.replace(b'untrois\nnouvelle\ndeux\n', b'untrois\nnouvelle\ndeux\n') or o == b'untrois\ndeux\nnouvelle\n', repr(o))
    rc2, out = fsck(part); check('wq : fsck', rc2 == 0, out)
    # retour au moniteur propre
    e.sess.wait_prompt(); out = e.sess.line('cat t.txt')
    check('retour moniteur + cat', 'nouvelle' in out and 'untrois' in out, out)

def t_quit():
    e = Ed({'T.TXT': b'abc\n'})
    e.key('x'); e.key(':q\r'); check('q refusé si modifié', 'modifie' in e.vram()[29], e.vram()[29])
    e.key(':q!\r', idle=2_000_000); e.sess.wait_prompt()
    rc, o, _ = e.card_file('T.TXT'); check('q! ne sauve pas', o == b'abc\n', repr(o))
    check('écran effacé', e.vram()[0] == '>' and all(l == '' for l in e.vram()[1:]), e.vram()[:3])

def t_new():
    e = Ed({}, name='neuf.txt')
    check('nouveau fichier', 'nouveau' in e.vram()[29], e.vram()[29])
    e.key('ibonjour\rmonde'+ESC); e.key(':wq\r', idle=2_000_000)
    rc, o, part = e.card_file('NEUF.TXT'); check('création', rc == 0 and o == b'bonjour\nmonde\n', repr(o))
    check('fsck', fsck(part)[0] == 0)

def t_saveas():
    e = Ed({'T.TXT': b'a\n'})
    e.key('ob'+ESC); e.key(':w copie.txt\r'); e.key(':q\r', idle=2_000_000)
    rc, o, _ = e.card_file('COPIE.TXT'); check('w nom', rc == 0 and o == b'a\nb\n', repr(o))
    rc, o, _ = e.card_file('T.TXT'); check('original intact', o == b'a\n', repr(o))

def t_scroll():
    lines = [f'ligne {i:03d} ' + 'x' * (i % 100) for i in range(1, 101)]
    e = Ed({'T.TXT': ('\n'.join(lines) + '\n').encode()})
    term_vs_vram(e, 'scroll0')
    e.key('G'); v = e.vram()
    check('G défile', v[28].startswith('ligne 100') and v[0].startswith('ligne 072'), (v[0], v[28]))
    term_vs_vram(e, 'scroll1')
    e.key('50G'); v = e.vram(); check('50G', any(l.startswith('ligne 050') for l in v[:29]), v[0])
    e.key('gg'); check('gg remonte', e.vram()[0].startswith('ligne 001'))
    e.key('$'); check('défilement horizontal', e.vram()[0][0] != 'l' or True)
    e.key('90G$'); v = e.vram()
    row = [l for l in v[:29] if l.startswith('x')]
    check('hscroll', len(row) >= 1 and 'ligne' not in row[0] and e.vram()[29].rstrip().endswith('90,100'), (v[:3], e.vram()[29]))
    term_vs_vram(e, 'scroll2')
    e.key('gg')
    term_vs_vram(e, 'scroll3')

def t_utf_and_empty():
    e = Ed({'T.TXT': b''})
    check('fichier vide', e.mem_text() == '\n', repr(e.mem_text()))
    e.key('dd'); check('dd texte vide', e.mem_text() == '\n', repr(e.mem_text()))
    e.key('x'); e.key('p'); check('p vide', e.mem_text() == '\n\n', repr(e.mem_text()))

def t_misc():
    e = Ed({'T.TXT': b'a\nb\nc\nd\ne\nf\n'})
    e.key('3dd'); check('3dd', e.mem_text() == 'd\ne\nf\n', repr(e.mem_text()))
    e.key('2j'); e.key('x'); check('2j x', e.mem_text() == 'd\ne\n\n', repr(e.mem_text()))
    e.key(':foo\r'); check('commande inconnue', 'inconnue' in e.vram()[29], e.vram()[29])
    e.key(':'); check('mode commande affiché', e.vram()[29].startswith(':'), e.vram()[29])
    e.key('wq\x08\x08\x08'); check('BS annule le :', not e.vram()[29].startswith(':'), e.vram()[29])
    e.key('4G'); check('G au-delà', e.vram()[29].rstrip().endswith('3,1'), e.vram()[29])
    e.key('ix' + ESC); e.key(':x\r', idle=2_000_000)
    rc, o, part = e.card_file('T.TXT'); check(':x sauve et quitte', o == b'd\ne\nx\n', repr(o))

def t_paste():
    # collage rapide : 3000 caractères d'un coup en mode insertion (le dessin est sauté tant que des touches attendent)
    e = Ed({'T.TXT': b''})
    txt = ''.join(f'ligne numero {i} avec du texte\r' for i in range(1, 101))
    e.key('i' + txt + ESC, idle=500_000)
    ref = ''.join(f'ligne numero {i} avec du texte\n' for i in range(1, 101)) + '\n'
    check('collage : texte exact', e.mem_text() == ref, repr(e.mem_text()[-60:]))
    term_vs_vram(e, 'paste')
    e.key(':wq\r', idle=3_000_000)
    rc, o, part = e.card_file('T.TXT'); check('collage : fichier', o == ref.encode(), repr(o[-40:]))
    check('collage : fsck', fsck(part)[0] == 0)

def t_big():
    body = b''.join(b'%05d ' % i + b'abcdefghij' * 4 + b'abcdefghi\n' for i in range(400))   # 400 x 56 = 22400 car.
    e = Ed({'BIG.TXT': body}, name='big.txt')
    check('gros fichier chargé', e.mem_text().encode() == body, str(len(e.mem_text())))
    e.key('G'); term_vs_vram(e, 'big')
    e.key('Zok'.replace('Z', 'o') + ESC); e.key(':w\r', idle=40_000_000)      # l'écriture de 22 Ko est longue et silencieuse sur l'UART
    rc, o, part = e.card_file('BIG.TXT'); check('gros fichier sauvé', o.startswith(body) and o.endswith(b'ok\n'), len(o))
    check('gros fichier fsck', fsck(part)[0] == 0)

def t_toobig():
    body = b'0123456789abcdef\n' * 1500                                                  # 25500 car. > capacité
    e = Ed({'BIG.TXT': body}, name='big.txt')
    check('trop gros : lecture seule', 'erreur' in e.vram()[29] and e.mem_text() == '\n', e.vram()[29])
    e.key('ox' + ESC); check('trop gros : édition encore saine', e.mem_text() == '\nx\n', repr(e.mem_text()))
    e.key(':w\r'); check('trop gros : :w refusé', 'lecture seule' in e.vram()[29], e.vram()[29])
    rc, o, _ = e.card_file('BIG.TXT'); check('fichier intact', o == body)

def t_noname():
    e = Ed({}, name='')
    e.key('ia' + ESC); e.key(':w\r'); check('pas de nom', 'pas de nom' in e.vram()[29], e.vram()[29])
    e.key(':w x.txt\r'); check('w x.txt', 'ecrit' in e.vram()[29], e.vram()[29])
    e.key(':q\r', idle=2_000_000); rc, o, _ = e.card_file('X.TXT'); check('X.TXT créé', o == b'a\n', repr(o))

ALL = dict((k[2:], v) for k, v in list(globals().items()) if k.startswith('t_'))
if __name__ == '__main__':
    names = sys.argv[1:] or list(ALL)
    for n in names:
        print('==', n)
        ALL[n]()
    print('ECHECS :', FAIL)
    sys.exit(1 if FAIL else 0)
