#!/usr/bin/env python3
"""Rapport 16, étape 3 : la SDRAM de la carte graphique dans l'émulateur (outils/gfx_card.py, GfxCard(etape=3)).

  0. le modèle seul : motif de l'auto-test (recalculé ici d'après gfx/sdram_gfx.v, im1gfx_sdtest), GFX_STAT[4, 8, 9] au bon
     moment (≈ 58 ms), relance par GFX_SDCAL[15] (motif inversé), fenêtre 0xE000 (mot GWIN_BANK × 4 096 + A − 0xE000),
     coût d'une lecture de la fenêtre, LED 3, fil DQ collé, ligne d'adresse coupée, mauvais réglage de capture,
     reset local et reset du bus ;
  1. exemples/gfx_sdram.asm, lancé par « g 1100 » au moniteur, contre la carte émulée :
       - carte saine : RESULTAT : OK, un seul réglage de capture passe (le réglage de départ), vitesse plausible ;
       - mauvais réglage de départ : le programme trouve un bon réglage (le milieu de la plage qui passe : plages de 1, 2
         et 3 réglages) ; réglage de départ bon : gardé ;
       - fil DQ collé à 0 ou à 1 (mot pair, mot impair) : RESULTAT : ECHEC et le bon numéro de fil (et pas d'accusation
         de ligne d'adresse) ;
       - ligne d'adresse coupée (A16[0], [5], [13], [21]) : ECHEC et la bonne ligne, avec sa place dans la puce ;
       - carte absente (GfxCard(present=False) et pas de carte) : message « ABSENTE », fin propre ; carte muette ;
         auto-test qui ne finit pas : ECHEC, la fenêtre n'est pas essayée.
Lancer : python3 outils/test_gfx_sdram_emu.py      (dernière ligne : « ECHECS : 0 »)
"""
import os, re, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..')
sys.path.insert(0, HERE)
import asmpp
import mkimx
from im1asm import Asm
from im1emu import IM1, Session
from gfx_card import GfxCard, motif16, SELFTEST_MS

fails = 0
T0 = time.time()


def check(name, cond, info=''):
    global fails
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        fails += 1


if not hasattr(IM1(), 'gfx'):
    check('crochets de la carte graphique dans outils/im1emu.py (IM1.gfx)', False, 'absents : rien d\'autre à tester')
    print('ECHECS :', fails)
    sys.exit(1)

CPU_HZ = 25_200_000
ST = int(SELFTEST_MS * CPU_HZ / 1000)       # durée d'un auto-test en cycles du CPU


# ---------------------------------------------------------------------------------------------------------------
#  0. le modèle seul
# ---------------------------------------------------------------------------------------------------------------
def motif_rtl(a16, inv=0):
    """gfx/sdram_gfx.v, im1gfx_sdtest : motif(a) = {a[20:5] ^ 0x5A3C, a[15:0] ^ 0xC3A5} (a = mot de 32 bits = A16 >> 1), inversé
    une passe sur deux ; la moitié haute (bits 31-16) est le mot A16 impair. Écrit autrement que dans gfx_card.py."""
    a = a16 >> 1
    w = (((a >> 5) & 0xFFFF) ^ 0x5A3C) << 16 | ((a & 0xFFFF) ^ 0xC3A5)
    if inv:
        w ^= 0xFFFFFFFF
    return (w >> 16) & 0xFFFF if a16 & 1 else w & 0xFFFF


samples = [0, 1, 2, 3, 0x1234, 0x7FFF, 0x8000, 0x12345, 0xFFFFF, 0x2A5123, 0x3FFFFE, 0x3FFFFF, 0x155AAA]
check('motif de l\'auto-test (gfx/sdram_gfx.v) : mêmes valeurs, normal et inversé',
      all(motif16(a) == motif_rtl(a) and motif16(a, 1) == motif_rtl(a, 1) == motif16(a) ^ 0xFFFF for a in samples)
      and motif16(0) == 0xC3A5 and motif16(1) == 0x5A3C and motif16(2) == 0xC3A4 and motif16(65) == 0x5A3D, f'{motif16(0):04X} {motif16(1):04X} {motif16(2):04X} {motif16(65):04X}')

m = IM1()
g = GfxCard(etape=3)
m.gfx = g
check('GfxCard(etape=3) : fenêtre active (GFX_WIN = 1), SDCAL = 0b100 au départ (SDCAL_INIT, rapport 16 §9), auto-test fini après ≈ 58 ms',
      g.win and g.sdcal == 4 and 57 <= g.selftest_cycles * 1000 / CPU_HZ <= 59, str(g.selftest_cycles))
m.cycles = 1000
s0 = m.read(0xF0A1)
check('GFX_STAT au début de l\'auto-test : [8] = 0, [4] = 0, [9] = 0 (0021)', s0 == 0x0021, hex(s0))
m.cycles = ST - 200
s1 = m.read(0xF0A1)
m.cycles = ST + 1
s2 = m.read(0xF0A1)
check(f'GFX_STAT à {ST - 200} cycles : encore 0021 ; au-delà de {ST} : 0131 ([8] fini, [4] prête)', (s1, s2) == (0x21, 0x131), f'{s1:04X} {s2:04X}')
check('fenêtre : après l\'auto-test, mot A16 = GWIN_BANK × 4096 + A − 0xE000 = motif (banque 0 ; banque 0x2A5 ; dernier mot)',
      m.read(0xE000) == motif_rtl(0) and m.read(0xE001) == motif_rtl(1) and m.read(0xEFFF) == motif_rtl(0xFFF))
m.write(0xF0A8, 0x2A5)
m.write(0xF0A8, 0x2A5)
check('GWIN_BANK = 0x2A5 : mot 0x2A5123', m.read(0xE123) == motif_rtl(0x2A5123) and m.read(0xF0A8) == 0x2A5)
m.write(0xF0A8, 0x3FF)
check('GWIN_BANK = 0x3FF : dernier mot de la SDRAM (A16 = 0x3FFFFF)', m.read(0xEFFF) == motif_rtl(0x3FFFFF))
m.write(0xF0A8, 0x3FFF)
check('GWIN_BANK sur 10 bits seulement', m.read(0xF0A8) == 0x3FF)
cy = m.cycles
m.read(0xE010)
cy2 = m.cycles
m.read(0xF0A0)
check('une lecture de la fenêtre ajoute 12 + 7 cycles (pont + SDRAM) au LW du CPU (5), une lecture de registre 12',
      (cy2 - cy, m.cycles - cy2) == (12 + g.win_rd_wait, 12) and g.win_rd_wait == 7, f'{cy2 - cy} {m.cycles - cy2}')
m.write(0xF0A8, 7)
m.write(0xE0AB, 0x1234)
m.write(0xF0A8, 8)
m.write(0xE0AB, 0x4321)
m.write(0xF0A8, 7)
check('écrire puis relire : une banque ne touche pas les autres', m.read(0xE0AB) == 0x1234 and m.read(0xE0AA) == motif_rtl(7 * 4096 + 0xAA)
      and g.sdram_get(8 * 4096 + 0xAB) == 0x4321)
# relance par GFX_SDCAL[15] : [8] retombe, le motif est inversé, fini 58 ms plus tard ; GFX_SDCAL[2:0] écrit
m.cycles = 3 * ST
m.write(0xF0AE, 0x8004)
c0 = m.cycles
sa = m.read(0xF0A1)
m.cycles = c0 + ST - 100
sb = m.read(0xF0A1)
m.cycles = c0 + ST + 100
sc = m.read(0xF0A1)
check('GFX_SDCAL[15] = 1 : [8] retombe aussitôt, remonte 58 ms plus tard ; [4] avec', (sa, sb, sc) == (0x21, 0x21, 0x131), f'{sa:04X} {sb:04X} {sc:04X}')
m.write(0xF0A8, 0)
check('après la relance : motif INVERSÉ (la passe ne peut pas réussir grâce aux données de la précédente), SDCAL lu 4',
      m.read(0xE000) == motif_rtl(0, 1) and m.read(0xE5A5) == motif_rtl(0x5A5, 1) and m.read(0xF0AE) == 4
      and m.read(0xE0AB) == motif_rtl(0xAB, 1), f'{m.read(0xE000):04X}')
m.write(0xF0AE, 0x8004)
m.cycles += 2 * ST
m.write(0xF0A8, 0)
check('2e relance : le motif redevient le motif normal', m.read(0xE000) == motif_rtl(0) and g.selftests == 2)

# LEDs : LED 3 = auto-test réussi
gl = GfxCard(etape=3)
ml = IM1()
ml.gfx = gl
ml.cycles = 1000
ml.read(0xF0A1)
l0 = gl.leds(1000)
ml.cycles = ST + 5
ml.read(0xF0A1)
l1 = gl.leds(ST + 5)
check('LED 3 éteinte pendant l\'auto-test, allumée quand il a réussi', not (l0 >> 3) & 1 and (l1 >> 3) & 1, f'{l0:06b} {l1:06b}')

# défauts
gd = GfxCard(etape=3, sd_dq_stuck={21: 0, 3: 1})
md = IM1()
md.gfx = gd
md.cycles = 1000
md.read(0xF0A1)
t_mid = (ST * 3) // 4
md.cycles = t_mid
mid_stat = md.read(0xF0A1)
md.cycles = ST + 10
end_stat = md.read(0xF0A1)
check('fil DQ collé : GFX_STAT[9] collant vu dès la passe de relecture ([8] encore 0), à la fin 0321 ([4] = 0, [8] = 1)',
      mid_stat == 0x0221 and end_stat == 0x0321 and not (gd.leds(ST + 10) >> 3) & 1, f'{mid_stat:04X} {end_stat:04X}')
md.write(0xE000, 0xFFFF)
md.write(0xE001, 0xFFFF)
md.write(0xE002, 0)
check('fil DQ3 collé à 1 (mots pairs : bit 3), DQ21 collé à 0 (mots impairs : bit 5) : 0xFFFF → FFFF / FFDF, 0 → 0008',
      (md.read(0xE000), md.read(0xE001), md.read(0xE002)) == (0xFFFF, 0xFFDF, 0x0008),
      f'{md.read(0xE000):04X} {md.read(0xE001):04X} {md.read(0xE002):04X}')
ga = GfxCard(etape=3, sd_alias=1 << 13)
ma = IM1()
ma.gfx = ga
ma.cycles = ST + 10
ma.write(0xF0A8, 2)
ma.write(0xE005, 0xBEEF)
ma.write(0xF0A8, 0)
check('ligne d\'adresse A16[13] coupée : la banque 2 tombe sur la banque 0 (écriture vue en banque 0), auto-test en erreur',
      ma.read(0xE005) == 0xBEEF and (ma.read(0xF0A1) >> 9) & 1, hex(ma.read(0xE005)))
# réglage de capture : le bon réglage lit juste, un autre prend le mot voisin ; auto-test en erreur
gc = GfxCard(etape=3, sdcal_init=0b011)
mc = IM1()
mc.gfx = gc
mc.cycles = ST + 10
st_mauv = mc.read(0xF0A1)
w_mauv = [mc.read(0xE100 + k) for k in range(4)]
mc.write(0xF0AE, 0b100)
w_bon = [mc.read(0xE100 + k) for k in range(4)]
check('mauvais réglage de capture : lectures fausses (mot voisin) et GFX_STAT[9] = 1 ; avec le bon réglage lectures justes',
      st_mauv == 0x0321 and w_mauv != [motif_rtl(0x100 + k) for k in range(4)] and w_bon == [motif_rtl(0x100 + k) for k in range(4)],
      f'{st_mauv:04X} {w_mauv} {w_bon}')
mc.write(0xF0AE, 0x8004)                          # [15] = 1 avec le bon réglage : l'auto-test refait réussit
mc.cycles += ST + 10
check('relance avec le bon réglage : GFX_STAT = 0131 (+ [6] = blanking vertical)', mc.read(0xF0A1) & ~0x40 == 0x0131, hex(mc.read(0xF0A1)))
# ordre des instants de capture : montant/0, descendant/0, montant/1, ... ; plage de 2 réglages
gw = GfxCard(etape=3, sdcal_bon=0b100, sdcal_larg=2)
good = []
for v in range(8):
    gw.sdcal = v
    if gw._capture_shift() == 0:
        good.append(v)
check('plage de capture de 2 instants consécutifs à partir de 0b100 (descendant/0) : réglages 1 (montant/1) et 4', good == [1, 4], str(good))
gw = GfxCard(etape=3)
good = []
for v in range(8):
    gw.sdcal = v
    if gw._capture_shift() == 0:
        good.append(v)
check('réglages qui lisent juste par défaut : 0b000 (montant, rd_extra 0) et 0b100 (descendant, rd_extra 0), fiche EM638325 fig. 2 p.21',
      good == [0, 4], str(good))
gw.sdcal = 1
a = gw._capture_shift()
gw.sdcal = 2
b = gw._capture_shift()
check('capture trop tard = mot de 32 bits suivant (+1 par période de retard : réglage 1 = +1, réglage 2 = +2) ; trop tôt = précédent (avec bon = 4 : réglage 0 = −1)',
      (a, b) == (1, 2) and GfxCard(etape=3, sdcal_bon=4, sdcal_larg=1)._capture_shift() == 0 and (lambda c: (setattr(c, 'sdcal', 0), c._capture_shift())[1])(GfxCard(etape=3, sdcal_bon=4, sdcal_larg=1)) == -1, f'{a} {b}')
# reset local / reset du bus
g2 = GfxCard(etape=3, sdcal_init=0b101)
m2 = IM1()
m2.gfx = g2
m2.cycles = 3 * ST
m2.write(0xF0AE, 0x8002)
g2.reset(5 * ST)
check('reset du bus : GFX_SDCAL gardé, motif (inversé) gardé, auto-test non relancé', g2.sdcal == 2 and g2.st_inv == 1 and g2.selftests == 1)
g2.local_reset(9 * ST)
check('reset LOCAL : GFX_SDCAL = SDCAL_INIT, auto-test relancé (motif normal)', g2.sdcal == 5 and g2.st_inv == 0 and g2.st_end == 10 * ST)

# ---------------------------------------------------------------------------------------------------------------
#  1. le programme d'essai
# ---------------------------------------------------------------------------------------------------------------
SRC = os.path.join(ROOT, 'exemples', 'gfx_sdram.asm')
BUILD = os.path.join(ROOT, 'build')
os.makedirs(BUILD, exist_ok=True)
text = open(SRC, encoding='utf-8').read()
check('.equ NBK, NREPW, NREPR, TLIM en tête (pour raccourcir par sed) ; aucun « > » suivi d\'une espace dans les textes',
      all(re.search(rf'^\.equ {n},\s+{v} ', text, re.M) for n, v in (('NBK', 5), ('NREPW', 15), ('NREPR', 8), ('TLIM', 300)))
      and not any(re.search(r'\.string.*> ', l) for l in text.splitlines()))
progs = {}


def build(nbk):
    """Programme (avec NBK banques de la table « banks » au lieu de 5) -> (mots, adresse de chargement)."""
    if nbk not in progs:
        src = text if nbk == 5 else re.sub(r'^\.equ NBK,\s+5 ', f'.equ NBK,    {nbk} ', text, flags=re.M)
        path = os.path.join(BUILD, f'gfx_sdram_{nbk}.asm')
        open(path, 'w', encoding='utf-8').write(src)
        data, org, n = mkimx.build(path)
        progs[nbk] = ([int.from_bytes(data[i:i + 2], 'big') for i in range(2, len(data), 2)], org, n)
    return progs[nbk]


def run_prog(gfx, nbk=5, limit=60_000_000, key=True):
    """Moniteur + programme, carte branchée après le démarrage du moniteur, « g 1100 » ; s'arrête à « retour au moniteur »
    (ou « fin du test » si le programme rend la main sans attendre de touche) ; renvoie (texte affiché, session)."""
    words, org, _ = build(nbk)
    s = Session(os.path.join(ROOT, 'monitor_uart.hex'))
    cpu = s.cpu
    for i, w in enumerate(words):
        cpu.mem[org + i] = w
    cpu.gfx = gfx
    start = len(cpu.uart_tx)
    cpu.uart_rx.extend(b'g %04X\r' % org)
    s.run(lambda: not cpu.uart_rx, 1_000_000)
    n = 0
    while True:
        if key and b'retour au moniteur' in bytes(cpu.uart_tx[start:]):
            break
        if not key and s.at_prompt():
            break
        cpu.step()
        n += 1
        if n > limit:
            return 'TROP LONG : ' + cpu.dump_state(), s
    if key:
        cpu.uart_rx.extend(b' ')                    # une touche : retour au moniteur
        s.run(s.at_prompt, 3_000_000)
    return bytes(cpu.uart_tx[start:]).decode('latin-1').replace('\r\n', '\n'), s


def lines_with(out, word):
    return [l for l in out.splitlines() if word in l]


def scan_lines(out):
    """Les 8 lignes « k : front ..., rd_extra n : OK|ERREUR (xx ms) » de l'essai des réglages -> {k : (verdict, ms)}."""
    r = {}
    for k, ok, ms in re.findall(r'^  (\d) : front \w+, rd_extra \d : (OK|ERREUR) \((\d+) ms\)$', out, re.M):
        r[int(k)] = (ok, int(ms))
    return r


def passes(out):
    m = re.search(r'reglages qui passent : ([\d ]*|aucun)\n', out)
    return None if not m else ([] if m.group(1).strip() == 'aucun' else [int(x) for x in m.group(1).split()])


def result(out):
    r = [l for l in out.splitlines() if l.startswith('RESULTAT')]
    return r[-1] if r else ''


def final_ok(out, card, s):
    return 'RESULTAT : OK' in out and 'RESULTAT : ECHEC' not in out and s.at_prompt() and card.gwin_bank == 0 and card.err == 0


def screen_ok(card, s):
    return card.vram == s.cpu.vram


# ---- (a) carte saine ----
t = time.time()
card = GfxCard(etape=3)
out, s = run_prog(card)
print(out)
check('(a) carte saine : RESULTAT : OK, retour au moniteur après une touche, GWIN_BANK remis à 0, GFX_ERR = 0', final_ok(out, card, s), out[-400:])
sc = scan_lines(out)
check('(a) 8 réglages essayés, deux passent (0 et 4) dont le réglage de départ (4), durée de l\'auto-test ≈ 58 ms',
      len(sc) == 8 and [k for k in sc if sc[k][0] == 'OK'] == [0, 4] and passes(out) == [0, 4] and all(57 <= v[1] <= 62 for v in sc.values()), str(sc))
check('(a) départ : « GFX_SDCAL au depart : 4 : front descendant, rd_extra 0 », auto-test OK (GFX_STAT = 0131), réglage retenu 4 (gardé)',
      'au depart : 4 : front descendant, rd_extra 0' in out and re.search(r'auto-test fini : GFX_STAT = 0[01]31 : OK', out)
      and 'reglage retenu : 4 : front descendant' in out and 'GFX_STAT = 0131 : OK (' in out and 'garde ce reglage' not in out)
check('(a) 5 banques x 8 motifs OK, aucun fil DQ collé, aucune ligne d\'adresse suspecte',
      out.count(': OK\n') >= 8 and 'mots faux' not in out and 'aucun fil colle' in out and 'aucune suspecte' in out
      and sum(1 for l in out.splitlines() if l.startswith('  ') and l.rstrip().endswith(': OK')) == 8, out[-600:])
mw = re.search(r'ecriture : (\d+) mots en (\d+) ms = (\d+) k mots/s', out)
mr = re.search(r'lecture  : (\d+) mots en (\d+) ms = (\d+) k mots/s', out)
check('(a) vitesse : écriture ≈ 2 100 k mots/s (12 cycles de bus par mot), lecture ≈ 1 000 k mots/s (24 cycles)',
      mw and mr and 1900 <= int(mw.group(3)) <= 2250 and 900 <= int(mr.group(3)) <= 1100 and mw.group(1) == '61440' and mr.group(1) == '32768',
      f'{mw and mw.group(0)} {mr and mr.group(0)}')
check('(a) la carte a vu 9 relances de l\'auto-test (8 réglages + confirmation), GFX_SDCAL = 4, aucun paquet perdu (GFX_CNT = paquets)',
      card.selftests == 9 and card.sdcal == 4 and card.cnt == card.sent & 0xFFFF and not card.timeout and card.flushed == 0,
      f'{card.selftests} {card.sdcal} {card.cnt} {card.sent}')
check('(a) le texte est arrivé dans la VRAM miroir de la carte ; aucun « > » suivi d\'une espace avant le retour au moniteur',
      screen_ok(card, s) and '> ' not in out.split('retour au moniteur')[0], '')
check('(a) la fenêtre a bien servi (écritures et lectures des banques 0, 1, 0x155, 0x2AA, 0x3FF)',
      all(any(p == b for p in card.sd_pages) for b in (0, 1, 0x155, 0x2AA, 0x3FF)))
print(f'      ({time.time() - t:.0f} s)')

# ---- (b) mauvais réglage de départ ----
# (réglage de départ, 1er bon réglage, nombre de bons réglages consécutifs, réglages qui passent, réglage voulu)
for init, bon, larg, exp_good, want in ((3, 4, 1, [4], 4), (6, 4, 2, [1, 4], 4), (0, 4, 3, [1, 4, 5], 1), (1, 4, 2, [1, 4], 1),
                                        (3, 0, 2, [0, 4], 0), (1, 0, 2, [0, 4], 0), (4, 0, 2, [0, 4], 4)):
    # milieu de la plage, dans l'ordre des instants de capture (montant/0, descendant/0, montant/1, ... = réglages 0, 4, 1, 5, 2, 6, 3, 7) :
    # {4} -> 4 ; {1, 4} (instants 1, 2) -> 4 ; {1, 4, 5} (instants 1, 2, 3) -> 1 ; {0, 4} (instants 0, 1) -> 0 (défaut) ;
    # un réglage de départ qui passe est GARDÉ
    card = GfxCard(etape=3, sdcal_init=init, sdcal_bon=bon, sdcal_larg=larg, selftest_ms=10)
    out, s = run_prog(card, nbk=1)
    sc = scan_lines(out)
    good = sorted(k for k in sc if sc[k][0] == 'OK')
    first_ok = re.search(r'auto-test fini : GFX_STAT = 0[0-9A-F]{3} : (OK|ERREUR)', out)
    kept = init in exp_good
    check(f'(b) départ GFX_SDCAL = {init}, bons réglages {exp_good} : retenu {want}' + (' (gardé)' if kept else ' (milieu)') + ', RESULTAT : OK, carte à ' + str(want),
          final_ok(out, card, s) and good == exp_good and passes(out) == good and card.sdcal == (init if kept else want)
          and f'reglage retenu : {card.sdcal} :' in out and (first_ok and first_ok.group(1) == ('OK' if kept else 'ERREUR'))
          and (('garde ce reglage' in out) != kept) and (kept or card.sdcal == want), out[-900:])

# ---- (c) fil DQ collé ----
dq_cases = [({21: 0}, 5, 'DQ21 colle a 0', [21]), ({3: 1}, 1, 'DQ3 colle a 1', [3]), ({31: 1}, 1, 'DQ31 colle a 1', [31]),
            ({16: 1}, 1, 'DQ16 colle a 1', [16])]
for stuck, nbk, txt, nums in dq_cases:
    card = GfxCard(etape=3, sd_dq_stuck=stuck, selftest_ms=10)
    out, s = run_prog(card, nbk=nbk)
    dq = re.findall(r'^  fil DQ(\d+) colle a ([01])', out, re.M)
    check(f'(c) fil {txt} : RESULTAT : ECHEC, ce fil et lui seul, aucune ligne d\'adresse accusée, aucun réglage ne passe, réglage choisi par la fenêtre : 0',
          'RESULTAT : ECHEC' in out and 'RESULTAT : OK' not in out and [int(n) for n, _ in dq] == nums and f'fil {txt}' in out
          and 'fil DQ' in result(out) and 'aucune suspecte' in out and 'lignes d\'adresse' not in result(out) and passes(out) == []
          and 'AUCUN des 8 reglages' in out and 'choisi par la fenetre : 0 : front montant, rd_extra 0' in out and card.sdcal == 0 and s.at_prompt(), out[-900:])
    if nbk == 5:
        check('(c) les 8 motifs voient le fil (au moins 6 des 8 sont en ERREUR ; adresse et adresse inversée aussi)',
              out.count('mots faux)') >= 6 and re.search(r'adresse \(mot = rang XOR H\(banque\)\) +: ERREUR', out), out[-1200:])
        check('(c) les 3 premières erreurs sont données (banque, mot, attendu, lu) : le lu ne diffère que du bit 5',
              len(re.findall(r'  erreur : GWIN_BANK = [0-9A-F]{4}, mot [0-9A-F]{4} : attendu [0-9A-F]{4}, lu [0-9A-F]{4}', out)) == 3)
        for banque, mot, att, lu in re.findall(r'erreur : GWIN_BANK = ([0-9A-F]{4}), mot ([0-9A-F]{4}) : attendu ([0-9A-F]{4}), lu ([0-9A-F]{4})', out):
            check(f'(c)   erreur : banque {banque} mot {mot} attendu {att} lu {lu} : mot impair, bit 5 lu 0 au lieu de 1',
                  int(mot, 16) & 1 and int(att, 16) ^ int(lu, 16) == 0x20 and int(att, 16) & 0x20)
# deux fils : DQ5 à 1 (pair) et DQ28 à 0 (impair)
card = GfxCard(etape=3, sd_dq_stuck={5: 1, 28: 0}, selftest_ms=10)
out, s = run_prog(card, nbk=1)
dq = re.findall(r'^  fil DQ(\d+) colle a ([01])', out, re.M)
check('(c) deux fils (DQ5 collé à 1, DQ28 collé à 0) : les deux sont donnés', sorted(dq) == sorted([('5', '1'), ('28', '0')]) and 'RESULTAT : ECHEC' in out, str(dq))

# ---- (d) ligne d'adresse coupée ----
al_cases = [(0, 'A16[0]', 'adresse A[0] du CPU', 'choix de la moitie 16 bits'), (5, 'A16[5]', 'adresse A[5] du CPU', 'colonne, bit 4'),
            (13, 'A16[13]', 'GWIN_BANK bit 1', 'ligne, bit 2'), (21, 'A16[21]', 'GWIN_BANK bit 9', 'ligne, bit 10'),
            (9, 'A16[9]', 'adresse A[9] du CPU', 'banque, bit 0')]
for k, nom, cpu_txt, puce_txt in al_cases:
    nbk = 5 if k == 13 else 1
    card = GfxCard(etape=3, sd_alias=1 << k, selftest_ms=10)
    out, s = run_prog(card, nbk=nbk)
    lig = re.findall(r'^  ligne d\'adresse A16\[(\d+)\] suspecte', out, re.M)
    check(f'(d) ligne d\'adresse {nom} coupée : RESULTAT : ECHEC, cette ligne et elle seule, « {cpu_txt} », puce : {puce_txt}',
          'RESULTAT : ECHEC' in out and lig == [str(k)] and f'{cpu_txt} ; dans la puce : {puce_txt}' in out and 'lignes d\'adresse' in result(out)
          and passes(out) == [] and s.at_prompt(), out[-900:])
    if k == 13:
        check('(d) ligne A16[13] : aucun fil DQ accusé, le reste du test est fait (vitesse mesurée)',
              'aucun fil colle' in out and 'k mots/s' in out and 'fil DQ' not in result(out))
# deux lignes
card = GfxCard(etape=3, sd_alias=(1 << 3) | (1 << 16), selftest_ms=10)
out, s = run_prog(card, nbk=1)
lig = re.findall(r'^  ligne d\'adresse A16\[(\d+)\] suspecte', out, re.M)
check('(d) deux lignes coupées (A16[3] et A16[16]) : les deux sont données', lig == ['3', '16'] and 'RESULTAT : ECHEC' in out, str(lig))

# ---- (e) carte absente, muette, auto-test sans fin ----
for name, card in (('GfxCard(present=False)', GfxCard(present=False, etape=3)), ('pas de carte (gfx = None)', None)):
    out, s = run_prog(card, key=False)
    check(f'(e) {name} : « ABSENTE », pas de RESULTAT, retour au moniteur tout seul, aucun paquet envoyé',
          'Carte graphique ABSENTE' in out and 'RESULTAT' not in out and 'fin du test' in out and s.at_prompt()
          and (card is None or card.sent == 0), out[-300:])
card = GfxCard(etape=3, mute=True)
out, s = run_prog(card, key=False)
check('(e) carte muette (fil ACK coupé) : GFX_ID lu 0000, RESULTAT : ECHEC (liaison), retour au moniteur',
      'GFX_ID = 0000' in out and 'RESULTAT : ECHEC (liaison)' in out and s.at_prompt(), out[-300:])
card = GfxCard(etape=3, selftest_ms=5000)
out, s = run_prog(card, nbk=2)
check('(e) auto-test qui ne finit pas (5 s) : message après 300 ms, RESULTAT : ECHEC (auto-test sans fin), la fenêtre n\'est pas essayée',
      'ne finit pas' in out and 'RESULTAT : ECHEC' in out and 'auto-test sans fin' in out and 'fenetre 0xE000' not in out
      and 'k mots/s' not in out and s.at_prompt(), out[-500:])

print(f'({time.time() - T0:.0f} s)')
print('ECHECS :', fails)
sys.exit(1 if fails else 0)
