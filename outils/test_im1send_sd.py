#!/usr/bin/env python3
"""Test de « im1send.py --sd » dans l'émulateur : l'utilitaire envoyé par im1send écrit le programme sur la carte FAT32 ;
le fichier doit être identique à celui de mkimx.py, la carte propre pour fsck.fat, et « run nom.imx » doit lancer le programme."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import *
import im1send, mkimx

FAIL = 0
def check(name, cond, info=''):
    global FAIL
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond: FAIL += 1

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.makedirs('build', exist_ok=True)

def send_sd(sess, prog, name):
    addr, words = im1send.load_program(prog)
    haddr, hwords = im1send.sd_helper(addr, words, name)
    for a, w in enumerate(words): sess.cpu.mem[addr + a] = w
    for a, w in enumerate(hwords): sess.cpu.mem[haddr + a] = w
    return sess.line('g %04X' % haddr)

for prog, name, expect in (('exemples/hello.asm', 'hello.imx', 'Hello, World!'), ('exemples/cube.asm', 'cube.imx', None)):
    print('==', prog)
    img = 'build/sd_send.img'
    make_image(img, size_mb=40, spc=1, files={'DEJA.TXT': b'x\n'})
    sess, card = new_session(load_card(img))
    out = send_sd(sess, os.path.join(ROOT, prog), name)
    check('message de l\'utilitaire', 'SD : ' + name.upper() + ' ecrit' in out, out)
    after = 'build/sd_send_after.img'
    dump_card(card, after, 0, 40 * 2048)
    rc, data = mcat(after, name.upper())
    want, _, _ = mkimx.build(os.path.join(ROOT, prog))
    check('fichier = celui de mkimx.py', rc == 0 and data == want, f'{len(data)} / {len(want)} octets')
    check('fsck.fat', fsck(after)[0] == 0, fsck(after)[1])
    check('ls', name.upper() in sess.line('ls'))
    if expect:
        out = sess.line('run ' + name)
        check('run depuis la carte', expect in out, out)

print('== erreurs')
make_image('build/sd_send.img', size_mb=40, spc=1, files={})
sess, card = new_session(None)                       # pas de carte du tout
out = send_sd(sess, os.path.join(ROOT, 'exemples/hello.asm'), 'hello.imx')
check('sans carte : « SD ERREUR »', 'SD ERREUR' in out, out)
for bad in ('trop_long_nom.imx', 'a b.imx', 'x'):
    try:
        im1send.sd_helper(0x1100, [1, 2], bad); check('nom refusé : ' + bad, False)
    except SystemExit:
        check('nom refusé : ' + bad, True)
print('ECHECS :', FAIL)
sys.exit(1 if FAIL else 0)
