#!/usr/bin/env python3
"""Test de la SDRAM dans l'émulateur (phase M4, rapport 08 §3.4 et §4.1).

Ce qui est vérifié :
  1. les registres : BANK0 = 0 et BANK1 = 1 au reset, 9 bits seulement, SDRAM_STAT = 1 ;
  2. les 2 fenêtres : 0xA000-0xBFFF et 0xC000-0xDFFF, limites exactes, 512 banques indépendantes, mêmes données
     vues par les deux fenêtres quand BANK0 = BANK1 ;
  3. des programmes IM-1 (assemblés) qui lisent et écrivent dans les fenêtres, y compris en changeant de banque ;
  4. les durées : LW = 5 + attente, SW = 3 + attente, et la BSRAM/VRAM/E/S n'ont AUCUNE attente de plus ;
  5. l'extension du moniteur 0x9000-0x9FFF : on y exécute du code, mais on ne peut pas y écrire ;
  6. la copie de 1 Mo (64 banques) d'une zone de la SDRAM vers une autre, par un programme en assembleur.
Lancer : python3 outils/test_sdram_emu.py   (dernière ligne : « ECHECS : 0 »)
"""
import os, random, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from im1asm import Asm
from im1emu import IM1, Halt, SDRAM_WORDS

fails = 0
def bad(msg):
    global fails
    fails += 1
    if fails <= 12:
        print('ECHEC', msg)

def check(what, got, want):
    if got != want:
        bad(f'{what} : {got:#x} au lieu de {want:#x}' if isinstance(got, int) and isinstance(want, int) else f'{what} : {got!r} au lieu de {want!r}')

def run_until_halt(m, max_instr=5_000_000):
    """Fait tourner la machine jusqu'au HALT ; une limite de pas évite qu'un défaut ne bloque le test."""
    try:
        for _ in range(max_instr):
            m.step()
        bad(f'pas de HALT apres {max_instr} instructions : {m.dump_state()}')
    except Halt:
        pass


def run(asm_text, setup=None, **kw):
    """Assemble, charge à 0x0000, exécute jusqu'au HALT. Renvoie (machine, nombre de cycles)."""
    mem = Asm(asm_text).assemble()
    m = IM1(**kw)
    for a, w in mem.items():
        m.mem[a] = w
    if setup:
        setup(m)
    run_until_halt(m)
    return m, m.cycles

# ---------------------------------------------------------------------------------------------- 1. registres
m = IM1()
check('BANK0 au reset', m.io_read(0x60), 0)
check('BANK1 au reset', m.io_read(0x61), 1)
check('SDRAM_STAT', m.io_read(0x62), 1)
m.write(0xF060, 0x3FF); m.write(0xF061, 0x200)
check('BANK0 sur 9 bits', m.read(0xF060), 0x1FF)
check('BANK1 : 0x200 -> 0', m.read(0xF061), 0)
m.write(0xF062, 0)
check('SDRAM_STAT en lecture seule', m.read(0xF062), 1)
check('aucune SDRAM allouee tant qu\'on n\'ecrit pas', m.sdram is None, True)
check('lecture d\'une SDRAM vierge', m.read(0xA000), 0)
check('SDRAM toujours pas allouee apres une lecture', m.sdram is None, True)

# ---------------------------------------------------------------------------------------------- 2. fenêtres
m = IM1(sdram_wait=0)
m.write(0xA000, 0x1111); m.write(0xBFFF, 0x2222); m.write(0xC000, 0x3333); m.write(0xDFFF, 0x4444)
check('banque 0, mot 0', m.sdram_get(0 * 0x2000 + 0x0000), 0x1111)
check('banque 0, dernier mot', m.sdram_get(0 * 0x2000 + 0x1FFF), 0x2222)
check('banque 1 (BANK1 = 1), mot 0', m.sdram_get(1 * 0x2000 + 0x0000), 0x3333)
check('banque 1, dernier mot', m.sdram_get(1 * 0x2000 + 0x1FFF), 0x4444)
check('limite basse : 0x9FFF n\'est pas la SDRAM', m.sdram_get(0x1FFF), 0x2222)   # inchangé par une écriture en 0x9FFF
m.write(0x9FFF, 0xDEAD); m.write(0xE000, 0xBEEF); m.write(0xEFFF, 0xBEEF)
check('0x9FFF ne touche pas la SDRAM', m.sdram_get(0x1FFF), 0x2222)
check('0xE000 et 0xEFFF : rien (zone libre : l\'image 4 bits est en SDRAM depuis l\'option C, rapport 12)', (m.read(0xE000), m.read(0xEFFF)), (0, 0))
check('0xE000 : la SDRAM n\'a pas bouge', [m.sdram_get(i) for i in (0, 0x1FFF, 0x2000, 0x3FFF)], [0x1111, 0x2222, 0x3333, 0x4444])
m.write(0xF061, 0); m.write(0xF060, 0)
check('BANK0 = BANK1 : meme donnee dans les 2 fenetres', (m.read(0xA000), m.read(0xC000)), (0x1111, 0x1111))
m.write(0xC123, 0x7777)
check('ecriture par la fenetre 1 visible par la fenetre 0', m.read(0xA123), 0x7777)

# 512 banques indépendantes : chaque banque reçoit un motif qui dépend du numéro de banque et de l'offset
rnd = random.Random(7)
m = IM1(sdram_wait=0)
offs = [0, 1, 0x0FFF, 0x1000, 0x1FFE, 0x1FFF]
for b in range(512):
    m.write(0xF060, b)
    for o in offs:
        m.write(0xA000 + o, (b * 131 + o * 7 + 1) & 0xFFFF)
bad_n = 0
for b in range(512):
    m.write(0xF061, b)                       # on relit par l'AUTRE fenêtre
    for o in offs:
        if m.read(0xC000 + o) != (b * 131 + o * 7 + 1) & 0xFFFF:
            bad_n += 1
check('512 banques x 6 offsets : relectures fausses', bad_n, 0)
check('taille de la SDRAM', len(m.sdram), SDRAM_WORDS)
check('8 Mo', len(m.sdram) * 2, 8 * 1024 * 1024)
m2 = IM1(sdram_fill=0xA5A5)
check('sdram_fill', m2.read(0xA000), 0xA5A5)
m2.write(0xA001, 1)
check('sdram_fill apres une ecriture', (m2.read(0xA000), m2.read(0xA002), m2.read(0xDFFF)), (0xA5A5, 0xA5A5, 0xA5A5))

# ---------------------------------------------------------------------------------------------- 3. programme IM-1
prog = """
        LI   R6, 0xF060         ; registres de banque
        LI   R1, 0xA000         ; fenetre 0
        LI   R2, 0xC000         ; fenetre 1
        LI   R3, 0x1234
        SW   R3, 0(R1)          ; banque 0, mot 0
        LI   R4, 300
        SW   R4, 0(R6)          ; BANK0 = 300
        LI   R3, 0x5678
        SW   R3, 0(R1)          ; banque 300, mot 0
        SW   R3, 31(R1)         ; banque 300, mot 31
        LW   R5, 0(R2)          ; fenetre 1 = banque 1 : vide
        SW   R0, 0(R6)          ; BANK0 = 0
        LW   R7, 0(R1)          ; relit 0x1234
        HALT
"""
m, cyc = run(prog)
check('programme : banque 0 intacte', m.sdram_get(0), 0x1234)
check('programme : banque 300, mot 0', m.sdram_get(300 * 0x2000), 0x5678)
check('programme : banque 300, mot 31', m.sdram_get(300 * 0x2000 + 31), 0x5678)
check('programme : fenetre 1 vide', m.r[5], 0)
check('programme : R7 relu', m.r[7], 0x1234)

# ---------------------------------------------------------------------------------------------- 4. durées
def cycles_of(body, **kw):
    _, c = run(body + "\n HALT\n", **kw)
    return c
setup = "LI R1, 0xA000\n LI R2, 0x0200\n LI R3, 0x8000\n LI R4, 0xF030\n"
base = cycles_of(setup)
for w in (0, 6, 9):
    check(f'LW dans une fenetre (attente {w})', cycles_of(setup + "LW R5, 0(R1)\n", sdram_wait=w) - base, 5 + w)
    check(f'SW dans une fenetre (attente {w})', cycles_of(setup + "SW R5, 0(R1)\n", sdram_wait=w) - base, 3 + w)
    check(f'LW en BSRAM (attente SDRAM {w})', cycles_of(setup + "LW R5, 0(R2)\n", sdram_wait=w) - base, 5)
    check(f'SW en BSRAM (attente SDRAM {w})', cycles_of(setup + "SW R5, 0(R2)\n", sdram_wait=w) - base, 3)
    check(f'SW en VRAM (attente SDRAM {w})', cycles_of(setup + "SW R5, 0(R3)\n", sdram_wait=w) - base, 3)
    check(f'LW registre d\'E/S (attente SDRAM {w})', cycles_of(setup + "LW R5, 0(R4)\n", sdram_wait=w) - base, 5)
check('attente par defaut : lecture', IM1().sdram_wait_r, 7)
check('attente par defaut : ecriture', IM1().sdram_wait_w, 5)
check('LW dans une fenetre par defaut = 12 cycles', cycles_of(setup + "LW R5, 0(R1)\n") - base, 5 + 7)
check('SW dans une fenetre par defaut = 8 cycles', cycles_of(setup + "SW R5, 0(R1)\n") - base, 3 + 5)

# ---------------------------------------------------------------------------------------------- 5. extension 0x9000
ext_prog = Asm("""
        .org 0x9000
ext:    LLI  R1, 42
        LI   R2, 0x9000
        SW   R1, 0(R2)          ; interdit : l'extension est protegee en ecriture
        LW   R3, 0(R2)          ; relit son propre premier mot (lisible)
        RET
""").assemble()
main = Asm("""
        LI   R5, 0x9000
        LI   R7, 0
        JALR R7, R5, 0          ; appel de l'extension
        HALT
""").assemble()
m = IM1(sdram_wait=0)
for a, w in main.items():
    m.mem[a] = w
m.load_ext([ext_prog[a] for a in sorted(ext_prog)])
first = ext_prog[0x9000]
run_until_halt(m, 1000)
check('extension : le code s\'execute', m.r[1], 42)
check('extension : protegee en ecriture', m.ext[0], first)
check('extension : lisible', m.r[3], first)
check('extension : retour au programme appelant', m.pc, 5)

# ---------------------------------------------------------------------------------------------- 6. copie de 1 Mo
# 1 Mo = 512 K mots = 64 banques de 8 K mots. Source : banques 0..63 ; destination : banques 64..127.
copy = """
        LI   R6, 0xF060          ; BANK0 en 0xF060, BANK1 en 0xF061
        LI   R7, 64              ; nombre de banques (et decalage de la destination)
        LI   R5, 0xC000          ; fin de la fenetre 0 (= debut de la fenetre 1)
        LI   R4, 0               ; numero de banque en cours
outer:  SW   R4, 0(R6)           ; BANK0 = source
        ADD  R3, R4, R7
        SW   R3, 1(R6)           ; BANK1 = destination
        LI   R1, 0xA000
        LI   R2, 0xC000
inner:  LW   R3, 0(R1)           ; 8 mots par tour de boucle
        SW   R3, 0(R2)
        LW   R3, 1(R1)
        SW   R3, 1(R2)
        LW   R3, 2(R1)
        SW   R3, 2(R2)
        LW   R3, 3(R1)
        SW   R3, 3(R2)
        LW   R3, 4(R1)
        SW   R3, 4(R2)
        LW   R3, 5(R1)
        SW   R3, 5(R2)
        LW   R3, 6(R1)
        SW   R3, 6(R2)
        LW   R3, 7(R1)
        SW   R3, 7(R2)
        ADDI R1, R1, 8
        ADDI R2, R2, 8
        CMP  R1, R5
        BNE  inner
        ADDI R4, R4, 1
        CMP  R4, R7
        BNE  outer
        HALT
"""
rnd = random.Random(20261205)
src = [rnd.getrandbits(16) for _ in range(64 * 0x2000)]
def prep(m):
    m.sdram_load(0, src)
t0 = time.time()
m, cyc = run(copy, setup=prep, sdram_wait=6)
dt = time.time() - t0
dst = m.sdram_dump(64 * 0x2000, 64 * 0x2000)
check('copie 1 Mo : mots faux dans la destination', sum(1 for a, b in zip(src, dst) if a != b), 0)
check('copie 1 Mo : la source est intacte', m.sdram_dump(0, 64 * 0x2000) == src, True)
check('copie 1 Mo : la banque 128 est restee vide', set(m.sdram_dump(128 * 0x2000, 0x2000)), {0})
check('copie 1 Mo : octets copies', 64 * 0x2000 * 2, 1024 * 1024)
words = 64 * 0x2000
# durée exacte, calculée à la main : un tour de la boucle interne = 8 LW (5 + 6 d'attente) + 8 SW (3 + 6)
# + ADDI, ADDI, CMP, BNE (3 cycles chacune) = 172 cycles, pour 8 mots ;
# un tour de la boucle externe = SW, ADD, SW, 2 LI (2 instr. chacun), ADDI, CMP, BNE = 30 cycles ;
# au début 4 LI (24 cycles), à la fin HALT (3 cycles).
expected = (words // 8) * (8 * (5 + 6) + 8 * (3 + 6) + 4 * 3) + 64 * 30 + 24 + 3
check('copie 1 Mo : nombre de cycles exact', cyc, expected)
mb_s = (words * 2) / (cyc / 25.2e6) / 1e6
print(f'1 Mo copie en {cyc} cycles ({cyc / 25.2e6 * 1000:.0f} ms a 25,2 MHz, soit {mb_s:.2f} Mo/s) ; emulateur : {dt:.1f} s')

# ---- 7. image 4 bits par pixel en SDRAM (rapport 12) : adresse des images, FB_SHOW pris en compte au debut de l'image suivante ----
from im1emu import FRAME_CYCLES, FB_LINE0
m = IM1()
m.write(0xF060, 504); m.write(0xF061, 505)
m.write(0xA000 + 5, 0x1234); m.write(0xA000 + 9215, 0x4321)
check('image 0 : mot 5 et mot 9215 (banques 504-505, vues lineaires de 0xA000 a 0xC3FF)', (m.fb4_word(5, 0), m.fb4_word(9215, 0)), (0x1234, 0x4321))
m.write(0xF060, 506); m.write(0xF061, 507); m.write(0xA000, 0x7777)
check('image 1 = banques 506-507', (m.fb4_word(0, 1), m.fb4_word(0, 0)), (0x7777, 0))
check('FB_SHOW au reset : demandee 0, affichee 0', m.read(0xF015), 0)
m.cycles = 5 * FRAME_CYCLES + FB_LINE0 + 10      # juste apres le debut de la recuperation de la ligne 0 de l'image courante
m.write(0xF015, 1)
check('FB_SHOW = 1 : demandee, mais pas encore affichee', m.read(0xF015), 1)
m.cycles = 6 * FRAME_CYCLES + FB_LINE0 - 1
check('juste avant la ligne 94 de l\'image suivante : toujours image 0 (FB_SHOW = 1 demande)', m.read(0xF015), 1)
m.cycles = 6 * FRAME_CYCLES + FB_LINE0 + 1
check('apres la ligne 94 de l\'image suivante : image 1 affichee (FB_SHOW = 3)', m.read(0xF015), 3)
check('screen_colors4() montre l\'image affichee (1)', m.screen_colors4()[0][:4], [7, 7, 7, 7])
m.write(0xF015, 0)
check('retour a l\'image 0 : pas avant le debut de l\'image suivante', m.read(0xF015), 2)

print(f'ECHECS : {fails}')
sys.exit(1 if fails else 0)
