#!/usr/bin/env python3
"""La fenêtre de l'émulateur (outils/im1fenetre.py, outils/fenetre/main.swift), SANS ouvrir de fenêtre.

  1. la table des touches du Mac (keyCode -> code HID) est comparée à celle des en-têtes du SDK de macOS (HIToolbox/Events.h, IOHIDUsageTables.h),
     par les NOMS des touches : une faute de recopie d'un nombre dans la table se verrait ;
  2. touches, souris relative (dx très grand = plusieurs rapports), chargement d'un .asm / .hex / .IMX, rythme du temps réel (horloge simulée) ;
  3. l'écran : le chemin rapide de l'image F16 1280 × 720 (avec et sans texte par-dessus, curseur, palette programmable) donne exactement l'image
     de gfx_model.py (gfx.screen) ; les autres modes passent par gfx.screen ;
  4. le convertisseur de la fenêtre (programme Swift lancé avec --sans-fenetre) : une image RGB565 et une image RVB 24 bits envoyées dans son tube
     ressortent en PNG égales à ce que calcule Python (autre code, autre langage : ils se contrôlent) ;
  5. bout en bout, sans fenêtre : exemples/souris.asm lancé par le moniteur, un script (mouvements, trait, clic droit, Échap) et --capture ; mêmes
     images à chaque lancement ; messages d'erreur.
Lancer : python3 outils/test_fenetre_emu.py      (dernière ligne : « ECHECS : 0 » ; ≈ 1 minute ; il faut swiftc pour la partie 4)
"""
import os, re, subprocess, sys
from array import array
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..'))
sys.path.insert(0, HERE)
import numpy as np
from PIL import Image as PILImage
import gfx_model as gm
import im1fenetre as F
import mkimx
from im1asm import Asm
from im1emu import IM1

os.chdir(ROOT)
OUT = os.path.join(ROOT, 'build', 'emu')
os.makedirs(OUT, exist_ok=True)
fails = 0


def check(nom, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), nom, '' if cond else info)
    fails += not cond


def png(chemin):
    return np.array(PILImage.open(chemin).convert('RGB'))


# ---- 1. la table des touches contre les en-têtes du SDK ----
PAIRES = [  # (nom kVK_ de HIToolbox/Events.h, nom kHIDUsage_ de IOHIDUsageTables.h)
    *[(f'ANSI_{c}', f'Keyboard{c}') for c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'],
    *[(f'ANSI_{c}', f'Keyboard{c}') for c in '1234567890'],
    ('Return', 'KeyboardReturnOrEnter'), ('Escape', 'KeyboardEscape'), ('Delete', 'KeyboardDeleteOrBackspace'), ('Tab', 'KeyboardTab'),
    ('Space', 'KeyboardSpacebar'), ('ANSI_Minus', 'KeyboardHyphen'), ('ANSI_Equal', 'KeyboardEqualSign'),
    ('ANSI_LeftBracket', 'KeyboardOpenBracket'), ('ANSI_RightBracket', 'KeyboardCloseBracket'), ('ANSI_Backslash', 'KeyboardBackslash'),
    ('ANSI_Semicolon', 'KeyboardSemicolon'), ('ANSI_Quote', 'KeyboardQuote'), ('ANSI_Grave', 'KeyboardGraveAccentAndTilde'),
    ('ANSI_Comma', 'KeyboardComma'), ('ANSI_Period', 'KeyboardPeriod'), ('ANSI_Slash', 'KeyboardSlash'), ('ISO_Section', 'KeyboardNonUSBackslash'),
    ('CapsLock', 'KeyboardCapsLock'),
    *[(f'F{i}', f'KeyboardF{i}') for i in range(1, 21)],
    ('Help', 'KeyboardInsert'), ('Home', 'KeyboardHome'), ('PageUp', 'KeyboardPageUp'), ('ForwardDelete', 'KeyboardDeleteForward'),
    ('End', 'KeyboardEnd'), ('PageDown', 'KeyboardPageDown'), ('RightArrow', 'KeyboardRightArrow'), ('LeftArrow', 'KeyboardLeftArrow'),
    ('DownArrow', 'KeyboardDownArrow'), ('UpArrow', 'KeyboardUpArrow'), ('ContextualMenu', 'KeyboardApplication'),
    ('ANSI_KeypadClear', 'KeypadNumLock'), ('ANSI_KeypadDivide', 'KeypadSlash'), ('ANSI_KeypadMultiply', 'KeypadAsterisk'),
    ('ANSI_KeypadMinus', 'KeypadHyphen'), ('ANSI_KeypadPlus', 'KeypadPlus'), ('ANSI_KeypadEnter', 'KeypadEnter'),
    *[(f'ANSI_Keypad{i}', f'Keypad{i}') for i in range(10)], ('ANSI_KeypadDecimal', 'KeypadPeriod'), ('ANSI_KeypadEquals', 'KeypadEqualSign'),
    ('Control', 'KeyboardLeftControl'), ('Shift', 'KeyboardLeftShift'), ('Option', 'KeyboardLeftAlt'), ('Command', 'KeyboardLeftGUI'),
    ('RightControl', 'KeyboardRightControl'), ('RightShift', 'KeyboardRightShift'), ('RightOption', 'KeyboardRightAlt'),
    ('RightCommand', 'KeyboardRightGUI'),
]
SDK = '/Library/Developer/CommandLineTools/SDKs'
if not os.path.isdir(SDK):
    SDK = '/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs'
evh = [os.path.join(d, f) for d, _, fs in os.walk(SDK) for f in fs if f == 'Events.h' and 'HIToolbox' in d] if os.path.isdir(SDK) else []
hid = [os.path.join(d, f) for d, _, fs in os.walk(SDK) for f in fs if f == 'IOHIDUsageTables.h' and 'IOKit.framework/Versions/A/Headers/hid' in d] if os.path.isdir(SDK) else []
if evh and hid:
    vk = dict(re.findall(r'kVK_(\w+)\s*=\s*(0x[0-9A-Fa-f]+)', open(evh[0], errors='replace').read()))
    us = dict(re.findall(r'kHIDUsage_(\w+)\s*=\s*(0x[0-9A-Fa-f]+)', open(hid[0], errors='replace').read()))
    mauvais = []
    for kvk, usage in PAIRES:
        if kvk not in vk or usage not in us:
            mauvais.append(f'{kvk}/{usage} : nom absent des en-têtes')
        elif F.MAC_VERS_HID.get(int(vk[kvk], 16)) != int(us[usage], 16):
            mauvais.append(f'{kvk} (0x{int(vk[kvk], 16):02X}) -> {F.MAC_VERS_HID.get(int(vk[kvk], 16))} au lieu de {us[usage]}')
    check(f'table des touches : {len(PAIRES)} touches comparées aux en-têtes du SDK ({os.path.basename(os.path.dirname(evh[0]).split("/Frameworks/")[0])})',
          not mauvais, mauvais)
    nommees = {int(vk[k], 16) for k, _ in PAIRES}
    check('la table n\'a pas d\'autre entrée que celles comparées', set(F.MAC_VERS_HID) == nommees, sorted(set(F.MAC_VERS_HID) ^ nommees))
else:
    check('en-têtes du SDK de macOS introuvables : table non comparée', False, SDK)
check('codes HID produits : 0x04-0x6F ou 0xE0-0xE7, une touche du Mac par code',
      all(0x04 <= h <= 0x6F or 0xE0 <= h <= 0xE7 for h in F.MAC_VERS_HID.values()) and len(set(F.MAC_VERS_HID.values())) == len(F.MAC_VERS_HID))

# ---- 2. touches, souris, chargement, rythme ----
c = IM1()
check('touche A (keyCode 0) -> HID 0x04 : TOUCHES et événement KBD_DATA', F.touche_mac(c, 0, 1) == 0x04 and c.io_read(8) == 0x0010 and c.kbd == [0x0004])
F.touche_mac(c, 0x38, 1)                              # Maj gauche
F.touche_mac(c, 0x2C, 1)                              # '/' : HID 0x38
check('Maj g. + touche 0x38 : événement 0x0238, mot 0xF00F = 0x0002', c.kbd[-1] == 0x0238 and c.io_read(0x0F) == 0x0002, (c.kbd, c.io_read(0x0F)))
F.touche_mac(c, 0x3E, 1)                              # Ctrl droit : bit 4
check('Ctrl droit : bit 4 de 0xF00F', c.io_read(0x0F) == 0x0012)
F.touche_mac(c, 0x38, 0)
F.touche_mac(c, 0x00, 0)
check('relâchées : bits effacés', c.io_read(8) == 0 and c.io_read(0x0F) == 0x0010)
n = len(c.kbd)
check('touche sans code HID (Fn, volume, touches japonaises) ignorée', F.touche_mac(c, 0x3F, 1) is None and F.touche_mac(c, 0x48, 1) is None
      and F.touche_mac(c, 0x66, 1) is None and len(c.kbd) == n)
c = IM1()
for _ in range(100):
    F.touche_mac(c, 0, 1)
    F.touche_mac(c, 0, 0)
check('personne ne lit KBD_DATA : la file reste bornée (64)', len(c.kbd) <= 64, len(c.kbd))

c = IM1()
F.souris_relative(c, 300, -300, 1)
check('dx = 300, dy = -300 : trois rapports, SOU_X = 300, SOU_Y = 0xFED4, bouton gauche', (c.io_read(4), c.io_read(5), c.io_read(3) & 0x1FF) == (300, 0xFED4, 0x111),
      (c.io_read(4), c.io_read(5)))
F.souris_relative(c, 0, 0, 0)
check('(0, 0, 0) : un rapport, boutons relâchés', c.io_read(3) == 0x100)
F.souris_relative(c, -127, 127, 0)
check('(-127, 127) : un seul rapport suffit', (c.io_read(4), c.io_read(5)) == (300 - 127, 0xFED4 + 127))

mem_asm = F.charger_programme(os.path.join('exemples', 'souris.asm'))
data, org, _ = mkimx.build(os.path.join('exemples', 'souris.asm'))
open(os.path.join(OUT, 'test_fenetre.imx'), 'wb').write(data)
check('.IMX : mêmes mots que le .asm', F.charger_programme(os.path.join(OUT, 'test_fenetre.imx')) == {a: w & 0xFFFF for a, w in mem_asm.items()})
asm = Asm(open(os.path.join('exemples', 'souris.asm'), encoding='utf-8').read())
check('.asm : démarre à 0x1100 (lancé par le moniteur)', min(mem_asm) == 0x1100 == org)
petit = '.org 0x0000\n        LI R1, 0x1234\n        ST: B ST\n'
open(os.path.join(OUT, 'test_fenetre.asm'), 'w').write(petit)
open(os.path.join(OUT, 'test_fenetre.hex'), 'w').write('@0000\n5xxx\n'.replace('5xxx', '4034') + '@0010 1234 abcd // commentaire\n')
h = F.charger_programme(os.path.join(OUT, 'test_fenetre.hex'))
check('.hex : @adresse, mots, commentaires', h == {0: 0x4034, 0x10: 0x1234, 0x11: 0xABCD}, h)
m = F.Machine(os.path.join(OUT, 'test_fenetre.asm'))
m.tranche(10)
check('programme en .org 0 : lancé seul au reset, sans moniteur', not m.avec_moniteur and m.cpu.r[1] == 0x1234 and m.cpu.io_read(3) == 0x100)
m = F.Machine(os.path.join(OUT, 'test_fenetre.asm'), souris_prete=False)
check('--sans-souris : SOU_ETAT = 0 jusqu\'au premier rapport', m.cpu.io_read(3) == 0)

r = F.Rythme(25_200_000, 1.0, 0, 100.0)
check('rythme : en avance de 10 ms on dort 10 ms', abs(r.regler(252_000 + 0, 100.0) - 0.010) < 1e-9)
check('rythme : en retard on ne dort pas', r.regler(1_000_000, 100.5) == 0.0)
r = F.Rythme(25_200_000, 1.0, 0, 100.0)
r.regler(25_200_00, 105.0)                            # 0,1 s émulée en 5 s : retard de 4,9 s
check('rythme : le retard est plafonné à 0,25 s (pas de course folle ensuite)', abs(r.regler(2_520_000, 105.0) - 0.0) < 1e-9
      and abs(r.regler(2_520_000 + 25_200_000 * 0.3, 105.0) - 0.05) < 1e-6, r.t0)
r = F.Rythme(25_200_000, 2.0, 0, 0.0)
check('rythme : vitesse 2 = deux fois plus vite (1 s émulée en 0,5 s)', abs(r.regler(25_200_000, 0.0) - 0.5) < 1e-9)
r = F.Rythme(25_200_000, 0, 0, 0.0)
check('rythme : vitesse 0 = jamais de pause', r.regler(10**9, 0.0) == 0.0)
r = F.Rythme(25_200_000, 1.0, 0, 0.0)
check('mesure : rien avant 1 s, puis le pourcentage', r.mesure(1000, 0.5) is None and abs(r.mesure(12_600_000, 1.0) - 50.0) < 1e-9)
r = F.Rythme(25_200_000, 0.5, 0, 0.0)
check('mesure : le pourcentage est celui de la vitesse demandée (1 s émulée = 0,5 s x 2)', abs(r.mesure(12_600_000, 1.0) - 100.0) < 1e-9)
check('titre : vitesse affichée seulement si trop lent, capture dite', 'clic' in F.titre_fenetre('a', False, None, False) and 'Ctrl + Alt' in F.titre_fenetre('a', True, 100, False)
      and '14 %' in F.titre_fenetre('a', False, 14.2, False) and ' %' not in F.titre_fenetre('a', False, 99, False))

# ---- 3. l'écran : chemin rapide = modèle ----
def carte_f16(texte, curseur=0, pal=False, seed=1):
    """Une carte graphique avec une image F16 1280 × 720 aléatoire (à une adresse non nulle) ; texte par-dessus (GFX_DISP[3]) si `texte`."""
    g = F.GfxCard(etape=9)
    rnd = np.random.default_rng(seed)
    base = 0x012345
    mots = rnd.integers(0, 65536, size=1280 * 720, dtype=np.uint32).astype(np.uint16)
    mots[:2000] = 0xFFFF
    a, i = base, 0
    while i < len(mots):
        k = min(len(mots) - i, 0x1000 - (a & 0xFFF))
        g._page(a >> 12)[a & 0xFFF:(a & 0xFFF) + k] = array('H', mots[i:i + k].tolist())
        i += k
        a += k
    g.disp = 1 | (8 if texte else 0)
    g.base_h, g.base_l, g.disp_w, g.disp_h = base >> 16, base & 0xFFFF, 1280, 720
    for j in range(2400):
        g.vram[j] = int(rnd.integers(0, 65536)) if texte else 0
    g.vreg[0], g.vreg[1] = curseur, 3 if curseur else 0
    g.vreg[2] = 8 if pal else 0
    if pal:
        g.pal = [int(x) for x in rnd.integers(0, 4096, size=16)]
        g._pal_t = tuple(g.pal)
    g._note_disp(0)
    return g


def meme_image(g, t, nom):
    img = F.image_ecran(g, t)
    modele = np.array(g.screen(t), dtype=np.uint32)
    ref = np.stack([(modele >> 16) & 255, (modele >> 8) & 255, modele & 255], axis=-1).astype(np.uint8)
    ok = np.array_equal(img.rvb(), ref)
    d = np.argwhere(np.any(img.rvb() != ref, axis=-1))
    check(nom + f' (format {img.fmt})', ok, f'{len(d)} pixels faux, premier (y, x) = {tuple(d[0]) if len(d) else None}')
    return img


T = 10 * 420_000 + 123
g = carte_f16(False)
img = meme_image(g, T, 'image F16 1280 × 720 seule : chemin rapide = gfx_model')
check('… sans texte l\'image reste en RGB565 (2 octets par pixel, converti par la fenêtre)', img.fmt == 'F' and img.octets().nbytes == 1280 * 720 * 2)
meme_image(carte_f16(True), T, 'avec texte par-dessus (GFX_DISP[3]) : chemin rapide = gfx_model')
meme_image(carte_f16(True, curseur=5 * 80 + 7), T, '… curseur clignotant allumé')
meme_image(carte_f16(True, curseur=5 * 80 + 7), T + 420_000 * 40, '… curseur clignotant : l\'autre demi-période')
meme_image(carte_f16(True, curseur=29 * 80 + 79, pal=True), T, '… dernière case de l\'écran, palette programmable')
# ce qui n'est pas « F16 1280 × 720 ×1 » passe par le modèle
g = carte_f16(False)
g.disp = 1 | 4
g._note_disp(0)
check('F16 ×2 : pas de chemin rapide', F.f16_plein_ecran(g, T) is None)
g = carte_f16(False)
g.disp_w = 1000
g._note_disp(0)
check('F16 de 1000 pixels de large : pas de chemin rapide', F.f16_plein_ecran(g, T) is None)
g = carte_f16(False)
g.disp = 0
g._note_disp(0)
check('mode texte : pas de chemin rapide', F.f16_plein_ecran(g, T) is None)
img = F.image_ecran(g, T)
modele = np.array(g.screen(T), dtype=np.uint32)
check('mode texte : l\'image vient de gfx_model.screen (format RVB 24 bits, 1280 × 720)', img.fmt == 'R' and img.a.shape == (720, 1280, 3)
      and np.array_equal(img.a[:, :, 0], (modele >> 16) & 255) and np.array_equal(img.a[:, :, 2], modele & 255))
g = F.GfxCard(etape=9, p720=False)
check('carte en 480p : image 640 × 480', F.image_ecran(g, T).a.shape == (480, 640, 3))
g = carte_f16(True)
a, b = F.image_ecran(g, T), F.image_ecran(g, T)
check('deux écrans identiques sont reconnus égaux (rien à envoyer), un pixel change et ça se voit', a.egale(b)
      and not a.egale(F.Image(b.fmt, np.where(np.arange(b.a.size).reshape(b.a.shape) == 5, b.a ^ 1, b.a))))

# ---- 4. le convertisseur Swift (sans fenêtre) ----
if subprocess.run(['which', 'swiftc'], capture_output=True).returncode == 0:
    w = F.Fenetre(sans_fenetre=True)
    rnd = np.random.default_rng(7)
    f565 = F.Image('F', rnd.integers(0, 65536, size=(720, 1280), dtype=np.uint32).astype(np.uint16))
    f565.a[0, :4] = [0x0000, 0xFFFF, 0xF800, 0x001F]
    w.image(f565)
    w.attendre('I ok')
    chemin = os.path.join(OUT, 'swift_565.png')
    check('Swift : réponse à la capture', w.capturer(chemin) == 'C ok')
    s = png(chemin)
    check('Swift : image RGB565 1280 × 720 convertie comme R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}', np.array_equal(s, f565.rvb()),
          f'{int(np.any(s != f565.rvb(), axis=-1).sum())} pixels différents')
    check('Swift : 0x0000 -> noir, 0xFFFF -> blanc, 0xF800 -> (255, 0, 0), 0x001F -> (0, 0, 255)',
          [tuple(s[0, i]) for i in range(4)] == [(0, 0, 0), (255, 255, 255), (255, 0, 0), (0, 0, 255)])
    rvb = F.Image('R', rnd.integers(0, 256, size=(300, 400, 3), dtype=np.uint8))
    w.image(rvb)
    w.attendre('I ok')
    w.capturer(os.path.join(OUT, 'swift_rvb.png'))
    check('Swift : image RVB 24 bits (400 × 300) sans perte', np.array_equal(png(os.path.join(OUT, 'swift_rvb.png')), rvb.a))
    for _ in range(5):                               # plusieurs images de suite, dont des lignes de commande entre deux
        w.titre('essai')
        w.image(f565)
    w.attendre('I ok')
    check('Swift : plusieurs images et titres de suite sans perdre le fil', w.capturer(chemin) == 'C ok' and np.array_equal(png(chemin), f565.rvb()))
    w.image(F.Image('R', np.zeros((2, 2, 3), np.uint8)))
    w._ecrire(b'C /nonexistent_dir/x.png\n')
    check('Swift : fichier de capture impossible -> erreur annoncée, pas de plantage', w.attendre('C', 5).startswith('C erreur'))
    w.fermer()
    check('Swift : se termine proprement sur Q', w.p.returncode == 0, w.p.returncode)
else:
    check('swiftc absent : convertisseur non essayé', False)

# ---- 5. bout en bout : exemples/souris.asm, script et capture ----
SCRIPT = os.path.join(OUT, 'test_fenetre_script.txt')
open(SCRIPT, 'w').write("""# pointeur au départ en (640, 360) ; hotspot = coin haut gauche
0.30 souris 100 50           # -> (740, 410)
0.40 souris 50 0 g           # trait vers la droite, bouton gauche tenu
0.50 souris 50 0 g
0.60 souris 0 0              # relâché : pointeur en (840, 410)
0.70 capture build/emu/test_fenetre_a.png
0.80 clic d                  # bouton droit : tout effacer
1.00 capture build/emu/test_fenetre_b.png
1.10 touche 0x04 1           # A enfoncée
1.30 capture build/emu/test_fenetre_c.png
1.35 touche 0x04 0
1.40 mac 53 1                # Échap (keyCode du Mac 53) : retour au moniteur
1.45 mac 53 0
1.90 fin
""")
cmd = [sys.executable, os.path.join(HERE, 'im1fenetre.py'), os.path.join('exemples', 'souris.asm'), '--script', SCRIPT,
       '--capture', os.path.join(OUT, 'test_fenetre_fin.png'), '--uart']
env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1')
r = subprocess.run(cmd, capture_output=True, text=True, env=env)
check('lancement sans fenêtre : code 0', r.returncode == 0, r.stdout[-300:] + r.stderr[-300:])
FOND = (0x42, 0xA2, 0xC6)                              # 0x4518 en RGB565 -> 8 bits
a, b, c3, fin = (png(os.path.join(OUT, f'test_fenetre_{k}.png')) for k in ('a', 'b', 'c', 'fin'))
check('écran 1280 × 720', a.shape == (720, 1280, 3))
check('fond bleu d\'Irchystem', tuple(a[300, 100]) == FOND and tuple(a[700, 1200]) == FOND, tuple(a[300, 100]))
check('trait blanc continu de (790, 410) (où le bouton s\'enfonce) à (840, 410), rien avant', all(tuple(a[410, x]) == (255, 255, 255) for x in range(790, 841))
      and all(tuple(a[410, x]) == FOND for x in range(745, 788)))
check('le pointeur est en (840, 410) : coin haut gauche blanc ; l\'ancienne place est rendue', tuple(a[410, 840]) == (255, 255, 255)
      and tuple(a[411, 840]) == (255, 255, 255) and tuple(a[360, 640]) == FOND)
check('bouton droit : tout est effacé (plus de trait), le pointeur reste', tuple(b[410, 790]) == FOND and tuple(b[410, 840]) == (255, 255, 255))
check('SOU_ETAT affiché : trace de la touche A dans TOUCHES (0010 en tête)', not np.array_equal(b[655:700, 150:800], c3[655:700, 150:800]))
sombre = int((fin.sum(axis=-1) == 0).sum())
check('Échap : retour au moniteur, la carte revient en mode texte (écran noir, plus de fond bleu)', sombre > 0.9 * 720 * 1280 and FOND not in {tuple(p) for p in fin[300, ::50]},
      sombre)
r2 = subprocess.run(cmd, capture_output=True, text=True, env=env)
check('mêmes images à chaque lancement (rien n\'est aléatoire)', all(np.array_equal(png(os.path.join(OUT, f'test_fenetre_{k}.png')), v)
                                                                     for k, v in (('a', a), ('b', b), ('c', c3), ('fin', fin))))
r = subprocess.run([sys.executable, os.path.join(HERE, 'im1fenetre.py'), 'nexistepas.asm'], capture_output=True, text=True, env=env)
check('programme introuvable : message et code ≠ 0', r.returncode != 0 and 'introuvable' in r.stderr, r.stderr[-200:])
open(os.path.join(OUT, 'test_fenetre_mauvais.txt'), 'w').write('0.1 souris 3\n')
r = subprocess.run(cmd[:3] + ['--script', os.path.join(OUT, 'test_fenetre_mauvais.txt')], capture_output=True, text=True, env=env)
check('script faux : message avec le numéro de ligne, code ≠ 0', r.returncode != 0 and 'ligne 1' in r.stderr, r.stderr[-200:])
open(os.path.join(OUT, 'test_fenetre_mauvais.txt'), 'w').write('0.1 danse\n')
r = subprocess.run(cmd[:3] + ['--script', os.path.join(OUT, 'test_fenetre_mauvais.txt')], capture_output=True, text=True, env=env)
check('action inconnue : message, code ≠ 0', r.returncode != 0 and 'danse' in r.stderr, r.stderr[-200:])
open(os.path.join(OUT, 'test_fenetre_mauvais.asm'), 'w').write('.org 0x1100\n  FOO R1\n')
r = subprocess.run([sys.executable, os.path.join(HERE, 'im1fenetre.py'), os.path.join(OUT, 'test_fenetre_mauvais.asm'), '--duree', '0.1'],
                   capture_output=True, text=True, env=env)
check('erreur d\'assemblage : message, code ≠ 0', r.returncode != 0 and 'assemblage' in r.stderr, r.stderr[-200:])

print('ECHECS :', fails)
sys.exit(1 if fails else 0)
