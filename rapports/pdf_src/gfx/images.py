#!/usr/bin/env python3
"""Fabrique les images du PDF de la carte graphique (dossier img/) avec le modèle de référence et l'émulateur du dépôt.
Aucune image n'est retouchée : chacune sort de outils/gfx_model.py ou d'un vrai programme lancé dans outils/im1emu.py.
Lancer depuis n'importe où (numpy et Pillow nécessaires) :  python3 rapports/pdf_src/gfx/images.py
"""
import os, sys
ICI = os.path.dirname(os.path.abspath(__file__))
RACINE = os.path.abspath(os.path.join(ICI, '..', '..', '..'))
sys.path.insert(0, os.path.join(RACINE, 'outils'))
os.chdir(RACINE)
import numpy as np
from PIL import Image
import asmpp, mkimx
import gfx_model as gm
from im1asm import Asm, expand_includes
from im1emu import Session
from gfx_card import GfxCard

IMG = os.path.join(ICI, 'img')
W, H = 640, 360
Z = 0x080200


def rgb(a):
    a = np.asarray(a, dtype=np.uint32)
    r, g, b = (a >> 11) & 31, (a >> 5) & 63, a & 31
    return np.dstack([(r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2)]).astype(np.uint8)


def ecran(rows):
    a = np.asarray(rows, dtype=np.uint32)
    return np.dstack([(a >> 16) & 255, (a >> 8) & 255, a & 255]).astype(np.uint8)


def sauve(nom, a, zoom=1):
    im = Image.fromarray(a)
    if zoom != 1:
        im = im.resize((im.width * zoom, im.height * zoom), Image.NEAREST)
    im.save(os.path.join(IMG, nom + '.png'), optimize=True)
    print(nom, im.size)


def moteur():
    return gm.Moteur(np.zeros(1 << 22, dtype=np.uint16), tri_2d=True, geo=True, tex=True, transp=True)


def cible(base=0, w=W, h=H):
    return [0x0100, base >> 16, base & 0xFFFF, w, h, 0x0101, Z >> 16, Z & 0xFFFF, 0, 0]


def vue(m, base=0, w=W, h=H):
    return m.mem[base:base + w * h].reshape(h, w)


def fini(m):
    assert m.compteurs['cerr'] == 0, m.compteurs


# ---------------------------------------------------------------- écrans calculés par le modèle
def mires():
    sauve('mire', ecran(gm.mire('720')))


def texte_zoom():
    """Les mêmes lettres en ×1,5 « au plus proche » et avec le OU de deux lignes (§8.2)."""
    font = gm.load_font()
    mot = 'EeSs8é'.encode('latin-1')
    for nom, regle in (('txt_proche', lambda k: ((2 * k) // 3,) * 2), ('txt_ou', gm.text_line_rows)):
        a = np.zeros((24, 16 * len(mot), 3), np.uint8)
        a[:] = (15, 23, 42)
        for i, c in enumerate(mot):
            for k in range(24):
                la, lb = regle(k)
                bits = font[c * 16 + la] | font[c * 16 + lb]
                for x in range(8):
                    if (bits >> (7 - x)) & 1:
                        a[k, 16 * i + 2 * x:16 * i + 2 * x + 2] = (255, 255, 255)
        sauve(nom, a, 6)


def ombrages():
    s = [(160, 40), (290, 320), (30, 320)]
    c = [0xF800, 0x07E0, 0x001F]
    m = moteur()
    w = cible() + [0x0201, 0x0000, 0]
    for k, etat in enumerate((0x0000, 0x0004)):
        w += [0x0900, etat] + gm.tri_2d_mots(*[((x + 320 * k) * 16, y * 16, 0, col) for (x, y), col in zip(s, c)])
    m.execute(w); fini(m)
    sauve('ombrage', rgb(vue(m)))


def tramage():
    """Dégradé très lent, sans puis avec tramage, agrandi."""
    out = []
    for etat in (0x0004, 0x0014):
        m = moteur()
        a, b = 0x18C7, 0x4A72
        v = [(0, 0, 0, a), (640 * 16, 0, 0, b), (640 * 16, 360 * 16, 0, b), (0, 360 * 16, 0, a)]
        m.execute(cible() + [0x0201, 0, 0, 0x0900, etat] + gm.tri_2d_mots(v[0], v[1], v[2]) + gm.tri_2d_mots(v[0], v[2], v[3]))
        fini(m)
        out.append(rgb(vue(m))[100:160, 200:360])
    lo, hi = out[0].reshape(-1, 3).min(0).astype(float), out[0].reshape(-1, 3).max(0).astype(float)
    for nom, a in zip(('tramage_sans', 'tramage_avec'), out):      # contraste renforcé (annoncé dans la légende)
        sauve(nom, (40 + 200 * np.clip((a - lo) / (hi - lo), 0, 1)).astype(np.uint8), 4)


def deux_cubes(etat):
    m = moteur()
    w = cible() + [0x0203, 0x0008, 0] + gm.vue_ecran() + [0x0900, etat]
    w += gm.cube(28, 150, centre=(-60, 0, 720), axes=(1.0, 1.4, 0.3))
    w += gm.cube(64, 120, centre=(110, 30, 690), axes=(0.6, 1.0, 0.2))
    m.execute(w); fini(m)
    return m


def profondeur():
    sauve('z_sans', rgb(vue(deux_cubes(0x000C))))
    m = deux_cubes(0x000F)
    sauve('z_avec', rgb(vue(m)))
    z = m.mem[Z:Z + W * H].reshape(H, W).astype(np.float64)
    lo = z[z > 0].min()
    g = np.where(z > 0, 60 + 195 * (z - lo) / (z.max() - lo), 0).astype(np.uint8)
    sauve('z_plan', np.dstack([g] * 3))


def textures():
    """Une texture 32 x 32 dessinée par FILL_RECT, puis un sol en deux triangles : la déformation affine est visible."""
    T = 0x0C0000
    m = moteur()
    w = cible(T, 32, 32) + [0x0201, 0xFFFF, 0]
    for j in range(8):
        for i in range(8):
            if (i + j) & 1:
                w += [0x0300, 4 * i, 4 * j, 4, 4, 0x2C5F]
    w += [0x0300, 0, 0, 8, 8, 0xF9A0]
    w += gm.load_tex_mots(32, 32, T) + cible() + [0x0203, 0x0008, 0, 0x0900, 0x0010]
    B = 0xFFFF
    q = [(180, 110, B, 0, 0), (460, 110, B, 32, 0), (600, 340, B, 32, 32), (40, 340, B, 0, 32)]
    v = [(x * 16, y * 16, 0, c, u * 256, t * 256) for x, y, c, u, t in q]
    w += gm.tri_tex_mots(v[0], v[1], v[2]) + gm.tri_tex_mots(v[0], v[2], v[3])
    m.execute(w); fini(m)
    sauve('tex_sol', rgb(vue(m)))
    sauve('tex_source', rgb(vue(m, T, 32, 32)), 8)


def arete():
    """Deux triangles qui partagent une arête, sur une toute petite cible : on compte qui écrit chaque pixel."""
    w, h = 24, 14
    v = [(2, 1), (22, 3), (20, 13), (4, 12)]
    n = np.zeros((h, w), int)
    qui = np.zeros((h, w), int)
    for k, t in enumerate(((0, 1, 2), (0, 2, 3))):
        m = moteur()
        m.execute(cible(0, w, h) + [0x0201, 0, 0, 0x0900, 0] + gm.tri_2d_mots(*[(v[i][0] * 16, v[i][1] * 16, 0, 0xFFFF) for i in t]))
        fini(m)
        a = vue(m, 0, w, h) > 0
        n += a
        qui[a] = k + 1
    assert n.max() == 1, 'un pixel écrit deux fois'
    c = np.array([[255, 255, 255], [147, 180, 246], [196, 167, 240]], np.uint8)
    a = np.kron(c[qui].transpose(2, 0, 1), np.ones((24, 24), np.uint8)).transpose(1, 2, 0).copy()
    a[::24, :] = 214; a[:, ::24] = 214
    Image.fromarray(a).save(os.path.join(IMG, 'arete.png'))
    print('arete : aucun pixel double ;', int(n.sum()), 'pixels ;', v)


# ---------------------------------------------------------------- vrais programmes dans l'émulateur
def programme(src, etiquette, nom, remplace=(), passages=1):
    txt = open(src, encoding='utf-8').read()
    for a, b in remplace:
        assert a in txt, a
        txt = txt.replace(a, b)
    os.makedirs('build', exist_ok=True)
    tmp = os.path.join('build', 'pdf_' + os.path.basename(src))
    open(tmp, 'w', encoding='utf-8').write(txt)
    data, org, _ = mkimx.build(tmp)
    mots = [int.from_bytes(data[i:i + 2], 'big') for i in range(2, len(data), 2)]
    asm = Asm(asmpp.expand(expand_includes(txt, os.path.dirname(tmp)))); asm.assemble()
    g = GfxCard(etape=9)
    s = Session('monitor_uart.hex', None, gfx=g)
    cpu = s.cpu
    for i, m in enumerate(mots):
        cpu.mem[org + i] = m
    cpu.uart_rx.extend(b'g 1100\r')
    but, reste = asm.labels[etiquette], [passages]

    def stop():
        if cpu.pc == but:
            reste[0] -= 1
            return reste[0] == 0
        return False
    s.run(stop, 400_000_000)
    return s, g, len(mots)


def capture(g, cpu, nom, trames=2):
    t = cpu.cycles
    for _ in range(trames):
        t = g.next_vblank(t) + 10
    sauve(nom, ecran(g.screen(t)))


def triangle():
    s, g, n = programme(os.path.join(ICI, 'triangle.asm'), 'fin', 'triangle')
    print('triangle.asm :', n, 'mots ; CERR', g.reg_read(18), 'LOST', g.reg_read(19), 'PIX', g.reg_read(17), '; pixel (320, 200) :', hex(int(g.sdram_get(200 * 640 + 320))))
    s.cpu.step()
    t = g.next_vblank(g.next_vblank(s.cpu.cycles) + 10) + 10
    a = ecran(g.screen(t))
    sauve('triangle', a[::2, ::2])


def animation():
    """animation.asm : aucun mot perdu, une image de la carte par image dessinée."""
    s, g, n = programme(os.path.join(ICI, 'animation.asm'), 'start', 'animation')
    t0 = g._vblanks(s.cpu.cycles); lab = s.cpu.pc
    fin = lab + n - 19                                   # adresse du RET (18 mots de données derrière lui)
    s.run(lambda: s.cpu.pc == fin, 400_000_000)
    t1 = s.cpu.cycles; av = g._vblanks(t1) - t0
    tot = g._vblanks(g.settle()) - t0                     # fin du dernier SWAP
    print('images de la carte quand le moteur a fini :', tot)
    print('animation.asm :', n, 'mots ; CERR', g.reg_read(18), 'LOST', g.reg_read(19), '; images de la carte quand le CPU a fini :', av, '; dernier x =', s.cpu.mem[fin + 1 + 9] - 4)


def moniteur():
    g = GfxCard(etape=9)
    s = Session('monitor_uart.hex', None, gfx=g)
    s.line('h')
    capture(g, s.cpu, 'moniteur')


def demos():
    for src, nom in (('exemples/gfx_2d.asm', 'demo_2d'), ('exemples/gfx_cube.asm', 'demo_cube'), ('exemples/gfx_tex.asm', 'demo_tex')):
        s, g, _ = programme(src, 'x_anim', nom)
        sauve(nom, ecran(g.screen(s.cpu.cycles)))


if __name__ == '__main__':
    os.makedirs(IMG, exist_ok=True)
    quoi = sys.argv[1:] or ['mires', 'texte_zoom', 'ombrages', 'tramage', 'profondeur', 'textures', 'arete', 'triangle', 'animation', 'moniteur', 'demos']
    for f in quoi:
        globals()[f]()
