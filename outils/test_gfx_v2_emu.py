#!/usr/bin/env python3
"""Rapport 18 : la VERSION 2 du moteur dans l'émulateur (GfxCard(etape=12), gfx_model.Moteur(v2=True)) et la démo exemples/gfx_v2.asm.

    python3 outils/test_gfx_v2_emu.py             # dernière ligne : « ECHECS : 0 » si tout passe
    python3 outils/test_gfx_v2_emu.py --complet   # la démo avec ses 360 images (sinon 7)

(a) GFX_CAPS ; (b) commandes par la FIFO : CALL (listes, SWAP dans une liste, liste coupée, CALL dans une liste), texte, SET_TEX ; reset ;
(c) l'ancienne carte (étape 9) ignore les nouveautés ; (d) voie lente = voie rapide du modèle, SET_STATE sur 16 bits ; (e) la démo : RESULTAT : OK,
mots envoyés, SDRAM = modèle, 60 images par seconde, ancienne carte et carte absente : message.
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import numpy as np
import gfx_model as gm
import mk_gfx_v2 as D
import mkimx
from gfx_card import GfxCard, R_CAPS, R_CERR, R_FREE, R_LOST, R_PIX, R_REJ, R_STAT
from im1emu import Session

COMPLET = '--complet' in sys.argv
echecs = 0


def check(nom, ok, detail=''):
    global echecs
    print(('ok     ' if ok else 'ECHEC  ') + nom + ('' if ok else '  ' + str(detail)[:300]))
    echecs += not ok


def pousse(g, mots, t0=0):
    """écrit des mots dans GFX_CMD, un par microseconde environ, à partir du cycle t0 (sans dépasser la FIFO)"""
    for k, w in enumerate(mots):
        g.now = g.arrive = t0 + 30 * k
        g.cmd_push(w)
    return t0 + 30 * len(mots)


def rect(x, y, w, h, c):
    return [0x0300, x, y, w, h, c]


# ---- (a) ----
g = GfxCard(etape=12)
check('(a) GFX_CAPS (0xF0B4) = 2 à l\'étape 12, 0 à l\'étape 9', g.reg_read(R_CAPS) == 2 and GfxCard(etape=9).reg_read(R_CAPS) == 0)
check('(a) le moteur de la carte est en version 2', g.model.v2 and not GfxCard(etape=9).model.v2)

# ---- (b) CALL ----
LI = 0x020000
liste = rect(0, 0, 2, 1, 7) + [0x0700, 0, 0x4000] + rect(2, 0, 2, 1, 8) + [0x1700, 2, 0, 500] + rect(4, 0, 2, 1, 9) + [0x5500]
for k, w in enumerate(liste):
    g.sdram_set(LI + k, w) if hasattr(g, 'sdram_set') else None
mem_ok = all(g.sdram_get(LI + k) == w for k, w in enumerate(liste))
fin = pousse(g, [0x0100, 0, 0, 16, 4] + gm.call_mots(LI, len(liste)) + rect(6, 0, 2, 1, 10))
check('(b) la liste est bien en SDRAM', mem_ok)
check('(b) pendant la liste : GFX_STAT[1] = 1 (occupé) ou déjà fini', g.busy() or g.eng_t <= g.now)
g.settle()
check('(b) CALL : les commandes de la liste puis la suite de la FIFO, dans l\'ordre ; le CALL de la liste est ignoré',
      [g.sdram_get(k) for k in range(8)] == [7, 7, 8, 8, 9, 9, 10, 10], [g.sdram_get(k) for k in range(8)])
check('(b) le SWAP d\'une liste écrit DISP_BASE ; GFX_CERR = 1 (0x55), GFX_LOST = 0', g.base_l == 0x4000 and g.reg_read(R_CERR) == 1 and g.reg_read(R_LOST) == 0)
g.now = g.arrive = int(g.eng_t) + 10
check('(b) au repos : GFX_STAT[2:1] = 10, GFX_FREE = 1 024', g.reg_read(R_STAT) & 6 == 4 and g.reg_read(R_FREE) == 1024)
# liste coupée : ses derniers mots viennent de la FIFO
pousse(g, gm.call_mots(LI, 3) + [1, 1, 0x1234] + rect(1, 1, 1, 1, 5), g.now)
g.settle()
check('(b) liste coupée au milieu d\'une commande : la suite vient de la FIFO', [g.sdram_get(k) for k in (0, 17)] == [0x1234, 5])
g.now = g.arrive = int(g.eng_t) + 10
# WAIT_VBL dans une liste : le moteur attend
g.sdram_set(LI, 0x0800)
t = g.now
pousse(g, gm.call_mots(LI, 1) + rect(0, 0, 1, 1, 0x4321), t)
g.settle()
check('(b) WAIT_VBL dans une liste : la suite attend le blanking vertical', g.eng_t >= g.next_vblank(t + 120) and g.sdram_get(0) == 0x4321)
g.reset()
check('(b) reset du bus : liste vidée, texte et bloc de texture à leurs valeurs de départ, mémoire de texture gardée',
      not g.liste and g.model.texte == [0, 0, 0xFFFF, 0, 0] and g.model.tex_bloc == 0 and len(g.model.tex_mem) == 8192)
# texte
pousse(g, [0x0100, 0, 0, 24, 16] + gm.texte_mots(8, 0, 'A', 0xFFFF, 0x0001))
g.settle()
pol = gm.load_font()
check('(b) GLYPH : le A de la police 8 × 16', all(g.sdram_get(24 * j + 8 + i) == (0xFFFF if pol[0x41 * 16 + j] >> (7 - i) & 1 else 1) for j in range(16) for i in range(8)))

# ---- (c) l'ancienne carte ----
g9 = GfxCard(etape=9)
pousse(g9, [0x0100, 0, 0, 16, 4] + [0x0B41, 0x0F00] + rect(0, 0, 2, 1, 7))
g9.settle()
check('(c) étape 9 : GLYPH et 0x0F sont inconnus (GFX_CERR = 2), la suite s\'exécute', g9.reg_read(R_CERR) == 2 and g9.sdram_get(0) == 7)

# ---- (d) voie lente = voie rapide ----
nb = 0
for graine in range(12):
    r = random.Random(graine)
    a = np.random.RandomState(graine).randint(0, 65536, 1 << 22).astype(np.uint16)
    b = a.copy()
    W, H_ = r.randrange(1, 60), r.randrange(1, 50)
    mots = [0x0100, 0, 0, W, H_, 0x0101, 0x10, 0, 0, 0]
    for _ in range(40):
        mots += [0x0900, r.randrange(65536), 0x1C00 | r.randrange(16), r.randrange(16)]
        if r.random() < .3:
            mots += [0x1500 | r.randrange(16), 0x20, r.randrange(65536)]
        P = [(r.randrange(-200, 16 * W + 200), r.randrange(-200, 16 * H_ + 200), r.choice((0, 65535, r.randrange(65536))), r.randrange(65536), r.randrange(65536), r.randrange(65536)) for _ in range(3)]
        mots += gm.tri_tex_mots(*P)
    ma, mb = (gm.Moteur(m, tri_2d=True, geo=True, tex=True, transp=True, v2=True) for m in (a, b))
    mb.rapide = False
    ma.execute(mots)
    mb.execute(mots)
    nb += np.array_equal(a, b) and ma.compteurs == mb.compteurs and ma.acces == mb.acces
check('(d) 12 listes aléatoires (SET_STATE sur 16 bits) : voie lente = voie rapide', nb == 12, nb)

# ---- (e) la démo ----
NFR = D.NFR if COMPLET else 7
SRC = os.path.join(ROOT, 'build', 'gfx_v2_court.asm')
os.makedirs(os.path.dirname(SRC), exist_ok=True)
open(SRC, 'w', encoding='utf-8').write(D.source(NFR))
check('(e) exemples/gfx_v2.asm est à jour (mk_gfx_v2.py --check)', open(D.CIBLE, encoding='utf-8').read() == D.source())
imx, ORG, _ = mkimx.build(SRC)
MOTS = [int.from_bytes(imx[i:i + 2], 'big') for i in range(2, len(imx), 2)]
check(f'(e) assemblé : {len(MOTS)} mots à partir de 0x{ORG:04X}, sous les variables (0x6000)', ORG == 0x1100 and ORG + len(MOTS) < 0x6000)


class FilUart(bytearray):
    """l'émetteur réel (es_ref.v, im1es_uart) : un octet écrit pendant qu'il est occupé est PERDU"""
    def __init__(self, debut, cpu):
        super().__init__(debut)
        self.cpu, self.fin, self.perdus = cpu, 0, 0

    def append(self, v):
        if self.cpu.cycles < self.fin:
            self.perdus += 1
            return
        self.fin = self.cpu.cycles + self.cpu.uart_byte_cycles
        super().append(v)


def lancer(gfx, max_instr=200_000_000):
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'), None, gfx=gfx)
    cpu = s.cpu
    cpu.uart_byte_cycles = 2190                   # 115 200 bauds, comme sur la carte
    cpu.uart_tx = FilUart(cpu.uart_tx, cpu)
    for i, w in enumerate(MOTS):
        cpu.mem[ORG + i] = w
    cpu.uart_rx.extend(b'g 1100\r')
    d = len(cpu.uart_tx)
    st = dict(touche=False, n=d, ecran=None)

    def hook():
        if len(cpu.uart_tx) != st['n']:
            st['n'] = len(cpu.uart_tx)
            if not st['touche'] and b'une touche pour finir' in cpu.uart_tx[d:]:
                st['touche'] = True
                st['ecran'] = gfx.screen(cpu.cycles)
                cpu.uart_rx.append(ord('x'))
            return bytes(cpu.uart_tx[-2:]) == b'> '
        return False
    try:
        s.run(hook, max_instr)
    except TimeoutError as e:
        print('TROP LONG', str(e)[:200])
    if gfx is not None:
        gfx.settle()
    return bytes(cpu.uart_tx[d:]).decode('latin-1').replace('\r\n', '\n'), cpu, st


for p720 in (True, False):
    nom = '720p' if p720 else '480p'
    g = GfxCard(etape=12, p720=p720)
    out, cpu, st = lancer(g)
    print('\n'.join('       | ' + l for l in out.split('\n') if l.strip()))
    check(f'(e) {nom} : RESULTAT : OK', 'RESULTAT : OK' in out)
    check(f'(e) {nom} : UART à 115 200 bauds : aucun caractère perdu', cpu.uart_tx.perdus == 0, cpu.uart_tx.perdus)
    attendu = list(D.INIT)
    for i in range(NFR):
        attendu += D.image(i, D.BUF[(i + 1) & 1])
    check(f'(e) {nom} : le CPU envoie exactement les {len(attendu)} mots prévus ({D.NMOTS} par image)', g.cmd_log == attendu, (len(g.cmd_log), len(attendu)))
    mem, m = D.calcul(NFR)
    ok = all(all(g.sdram_get(b + k) == int(mem[b + k]) for k in range(0, D.W * D.Hh, 7)) for b in D.BUF)
    check(f'(e) {nom} : les deux images en SDRAM = le modèle', ok)
    n = int(out.split('images de la carte pendant la demo : ')[1].split()[0]) if 'pendant la demo : ' in out else 999
    check(f'(e) {nom} : au plus {NFR + 3} images de la carte pour {NFR} images dessinées (60 images par seconde)', n <= NFR + 3, n)
    check(f'(e) {nom} : à la fin GFX_DISP = 0, aucun mot perdu ni inconnu', g.disp == 0 and g.lost == 0 and g.cerr == 0)
out, _, _ = lancer(GfxCard(etape=9))
check('(e) ancienne carte (étape 9) : le programme le dit et rend la main', 'ancienne version' in out and 'RESULTAT' not in out)
out, _, _ = lancer(None)
check('(e) sans carte graphique : message, retour au moniteur', 'absente' in out)
print(f'ECHECS : {echecs}')
sys.exit(1 if echecs else 0)
