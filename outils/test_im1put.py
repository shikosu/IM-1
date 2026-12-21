#!/usr/bin/env python3
"""Test de im1put.py : le vrai récepteur tourne dans l'émulateur, avec un câble à 115 200 bauds et la FIFO de 16 octets de l'IM-1
(ce qui déborde est perdu, comme sur la carte). Dernière ligne : « ECHECS : 0 »."""
import os, sys, random, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from fs_test_util import *
import im1put, im1send
from im1send import LinkError

os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OCTET = 2190                                                      # cycles par octet à 115 200 bauds
FAIL = 0


def check(nom, cond, info=''):
    global FAIL
    print('ok   ' if cond else 'ECHEC', nom, '' if cond else info)
    FAIL += not cond


class Cable(im1send.Link):
    """Le Link de im1send.py, branché sur l'émulateur ; le temps est celui de l'IM-1."""
    def __init__(self, sess, abime=()):
        self.cpu, self.rx, self._pcount, self._pscan = sess.cpu, bytearray(), 0, 0
        self.file, self.vus, self.envoyes, self.abime, self.perdus, self.libre = [], len(self.cpu.uart_tx), None, dict(abime), 0, 0
        self.cpu.uart_byte_cycles = OCTET

    def reset(self):
        self.clear()

    def send(self, data):
        for b in data:
            self.libre = max(self.libre, self.cpu.cycles) + OCTET
            faute = self.abime.pop(self.envoyes, None)
            if self.envoyes is not None:                          # compté à partir du 1er bloc
                self.envoyes += 1
            if faute != 'perdu':
                self.file.append((self.libre, b ^ 0x10 if faute else b))

    def pump(self, timeout):
        cpu, fin = self.cpu, self.cpu.cycles + int(max(timeout, 0.0001) * 25.2e6)
        while cpu.cycles < fin and len(cpu.uart_tx) == self.vus:
            while self.file and self.file[0][0] <= cpu.cycles:
                b = self.file.pop(0)[1]
                if len(cpu.uart_rx) < 16:
                    cpu.uart_rx.append(b)
                else:
                    self.perdus += 1
            cpu.step()
        d = bytes(cpu.uart_tx[self.vus:])
        self.vus += len(d)
        self.rx += d
        return bool(d)

    def wait(self, cond, delai):                                  # comme Link.wait, avec l'horloge de l'IM-1
        fin = self.cpu.cycles + delai * 25.2e6
        while not cond():
            if self.cpu.cycles > fin:
                return False
            self.pump(0.01)
        return True


vrai_bloc = im1put.bloc


def essai(nom, donnees, abime=(), avant=None, spc=8):
    make_image('build/put.img', size_mb=40, spc=spc, files={'AUTRE.TXT': b'garde-moi\n', **({nom: avant} if avant else {})})
    sess, card = new_session(load_card('build/put.img'))
    c = Cable(sess, abime)
    c.cpu.sd_timing = True

    def bloc(d):
        c.envoyes = c.envoyes or 0
        return vrai_bloc(d)
    im1put.bloc = bloc
    with tempfile.TemporaryDirectory() as t:
        p = os.path.join(t, nom)
        open(p, 'wb').write(donnees)
        im1send.sync(c)
        debut = c.cpu.cycles
        try:
            r = im1put.envoyer(c, p, montrer=False)
        except LinkError as e:
            r = str(e)
    dump_card(card, 'build/put2.img', 0, 40 * 2048)
    return r, mcat('build/put2.img', nom), fsck('build/put2.img'), mcat('build/put2.img', 'AUTRE.TXT')[1], c, (c.cpu.cycles - debut) / 25.2e6


rng = random.Random(1)
film = rng.randbytes(60 * 1024 + 514)
r, (rc, d), f, autre, c, s = essai('TETO10.IMV', film)
check(f'60 Ko : fichier identique ({s:.1f} s sur l\'IM-1, soit {len(film) / s / 1000:.1f} Ko/s)', r == 0 and rc == 0 and d == film, r)
check('fsck.fat, autre fichier intact, aucun octet perdu', f[0] == 0 and autre == b'garde-moi\n' and c.perdus == 0, f[1])
r, (rc, d), f, *_ = essai('X.IMX', film[:3508], avant=b'ancien' * 3000, spc=1)
check('remplace un fichier plus long', r == 0 and d == film[:3508] and f[0] == 0, r)
r, (rc, d), f, *_ = essai('Y.IMV', film[:4096])
check('exactement un bloc', r == 0 and d == film[:4096] and f[0] == 0, r)
for quoi, mot in (('perdu', 'perdus'), ('faux', 'faussés')):
    r, (rc, d), f, *_ = essai('Z.IMV', film[:12000], abime={2000: quoi, 9000: quoi})
    check(f'octets {mot} en route : 2 blocs renvoyés, fichier juste', r == 2 and d == film[:12000] and f[0] == 0, r)
    for i in (0, 1, 2, 4097, 4098, 4101):                          # le nombre d'octets, le 1er et le dernier mot, les sommes
        r, (rc, d), f, *_ = essai('Z.IMV', film[:6000], abime={i: quoi})
        check(f'octet {i} {quoi} : renvoyé, fichier juste', r == 1 and d == film[:6000] and f[0] == 0, r)
r, (rc, d), *_ = essai('Z.IMV', film[:6000], abime={i: 'perdu' for i in range(6000, 90000, 1500)}, avant=b'ancien')
check('câble trop mauvais : erreur dite, ancien fichier gardé', isinstance(r, str) and d == b'ancien', (r, d[:20]))
print('ECHECS :', FAIL)
sys.exit(1 if FAIL else 0)
