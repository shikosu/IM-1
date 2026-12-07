#!/usr/bin/env python3
"""Programme de test du mode graphique et du son (rapport 09), exécuté par l'émulateur ET par le Verilog.

Le programme (placé en 0x0000, à la place du moniteur) :
  1. passe en mode graphique (VID_MODE = 1) et remplit la VRAM : mot k = k XOR 0x5A5A ;
  2. relit VID_MODE et VID_COLORS (0x0F80, 0x0F81) ;
  3. met 16 mots dans la FIFO du son (échantillons 0x10, 0x11 … 0x2F), relit AUD_STAT (0x0F83),
     lance PLAY + AMP et relit AUD_CTRL (0x0F82) ;
  4. relit VID_FRAME (0x0F84), attend qu'il ait augmenté de 2, le relit (0x0F85) ;
  5. attend que la FIFO soit vide, puis HALT.
Ce script :
  - vérifie tout cela dans l'émulateur (registres relus, VRAM, échantillons joués SANS trou, à 15 750 Hz) ;
  - écrit build/av_prog.hex, que le banc Verilog tb_core_av_ref (tb_av_ref.v) fait exécuter par le vrai CPU.
Il prépare aussi build/sdw_prog.hex : lecture de la carte par MOTS (SD_WORD, SD_WLAST), exécuté par l'émulateur
(contre une carte qui envoie une suite d'octets connue) et par le banc Verilog tb_sdword_ref.
Lancer : python3 outils/test_av_prog.py   (dernière ligne : « ECHECS : 0 »)
"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from im1asm import Asm
from im1emu import IM1, Halt, AUD_PERIOD

SRC = r'''
.org 0x0000
        LI   R5, 0xF000          ; base des E/S
        LI   R4, 0xF070          ; base du son
        ADDI R1, R0, 1
        SW   R1, 0x12(R5)        ; VID_MODE = 1 : graphique
        LI   R2, 0x8000          ; pointeur VRAM
        MOV  R3, R0              ; k
        LI   R6, 3072
        LI   R7, 0x5A5A
fill:   XOR  R1, R3, R7
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        CMP  R3, R6
        BNE  fill
        LI   R2, 0x0F80
        LW   R1, 0x12(R5)
        SW   R1, 0(R2)           ; 0x0F80 : VID_MODE
        LW   R1, 0x13(R5)
        SW   R1, 1(R2)           ; 0x0F81 : VID_COLORS
        LI   R1, 0x1011          ; 16 mots : 0x1011, 0x1213 … 0x2E2F
        LI   R7, 0x0202
        ADDI R3, R0, 16
push:   SW   R1, 1(R4)           ; AUD_DATA
        ADD  R1, R1, R7
        ADDI R3, R3, -1
        BNE  push
        LW   R1, 2(R4)
        SW   R1, 3(R2)           ; 0x0F83 : AUD_STAT (16 mots, aucun drapeau)
        ADDI R1, R0, 3
        SW   R1, 0(R4)           ; AUD_CTRL = PLAY + AMP
        LW   R1, 0(R4)
        SW   R1, 2(R2)           ; 0x0F82 : AUD_CTRL relu
        LW   R3, 0x14(R5)
        SW   R3, 4(R2)           ; 0x0F84 : VID_FRAME
        ADDI R3, R3, 2
wfr:    LW   R1, 0x14(R5)
        CMP  R1, R3
        BNE  wfr
        SW   R1, 5(R2)           ; 0x0F85
        LI   R7, 0x07FF
wemp:   LW   R1, 2(R4)
        AND  R1, R1, R7          ; niveau
        BNE  wemp
        HALT
'''

fails = 0


def check(cond, msg):
    global fails
    if not cond:
        fails += 1
        print('ECHEC', msg)


asm = Asm(SRC)
mem = asm.assemble()
os.makedirs('build', exist_ok=True)
with open('build/av_prog.hex', 'w') as f:
    f.write(asm.hexfile('test_av_prog.py : programme de test graphique + son'))

cpu = IM1()
for a, w in mem.items():
    cpu.mem[a] = w
try:
    while True:
        cpu.step()
        if cpu.cycles > 50_000_000:
            check(False, 'le programme ne s\'arrête pas')
            break
except Halt:
    pass
cpu.audio_update()
m = cpu.mem
check(m[0x0F80] == 1, f'VID_MODE relu {m[0x0F80]:04X}')
check(m[0x0F81] == 0x0F, f'VID_COLORS relu {m[0x0F81]:04X}')
check(m[0x0F82] == 3, f'AUD_CTRL relu {m[0x0F82]:04X}')
check(m[0x0F83] == 16, f'AUD_STAT relu {m[0x0F83]:04X}')
check(m[0x0F85] == (m[0x0F84] + 2) & 0xFFFF, f'VID_FRAME {m[0x0F84]} -> {m[0x0F85]}')
check(all(cpu.vram[k] == k ^ 0x5A5A for k in range(3072)), 'contenu de la VRAM')
check(cpu.gfx_mode == 1, 'mode graphique')
played = [(t, s) for t, s in cpu.audio_out if s is not None]
check([s for _, s in played] == list(range(0x10, 0x30)), f'échantillons joués : {[s for _, s in played][:8]}…')
check(all(b[0] - a[0] == AUD_PERIOD for a, b in zip(played, played[1:])), 'échantillons non régulièrement espacés')
bm = cpu.screen_bitmap()
check(bm[0][:16] == [(0x5A5A >> (15 - i)) & 1 for i in range(16)], 'screen_bitmap')
print(f'{len(mem)} mots, {cpu.instr} instructions, {cpu.cycles} cycles ; build/av_prog.hex écrit')

# ---------------------------------------------------------------- lecture par mots (SD_WORD)
SDW = r'''
.org 0x0000
        LI   R5, 0xF050
        ADDI R1, R0, 3
        SW   R1, 0(R5)           ; CS + vitesse rapide
        LI   R3, 0x0F80
        ADDI R7, R0, 3           ; 3 octets par SD_DATA
by:     LLI  R1, 0xFF
        SW   R1, 1(R5)
byw:    LW   R2, 2(R5)
        TST  R2
        BNE  byw
        LW   R1, 1(R5)
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        ADDI R7, R7, -1
        BNE  by
        SW   R0, 3(R5)           ; SD_WORD : 1er échange de 16 bits
        LI   R3, 0x0F90
        LLI  R7, 40
wd:     LW   R2, 2(R5)
        TST  R2
        BNE  wd
        LW   R1, 3(R5)           ; le mot, et le suivant part
        SW   R1, 0(R3)
        ADDI R3, R3, 1
        ADDI R7, R7, -1
        BNE  wd
wl:     LW   R2, 2(R5)
        TST  R2
        BNE  wl
        LW   R1, 5(R5)           ; SD_WLAST : le dernier mot, rien ne repart
        SW   R1, 0(R3)
        LW   R1, 2(R5)
        SW   R1, 1(R3)           ; SD_STATUS juste après : 0
        LLI  R1, 0xFF            ; un octet par SD_DATA : la suite continue sans trou
        SW   R1, 1(R5)
bl:     LW   R2, 2(R5)
        TST  R2
        BNE  bl
        LW   R1, 1(R5)
        SW   R1, 2(R3)
        HALT
'''


def stream_byte(n):
    return (n * 37 + 11) & 0xFF                  # même suite que spi_stream_slave dans tb_av_ref.v


class StreamCard:
    def __init__(self):
        self.n = 0

    def select(self, on):
        pass

    def exchange(self, b):
        v = stream_byte(self.n)
        self.n += 1
        return v


asm2 = Asm(SDW)
mem2 = asm2.assemble()
with open('build/sdw_prog.hex', 'w') as f:
    f.write(asm2.hexfile('test_av_prog.py : lecture de la carte par mots (SD_WORD)'))
cpu = IM1(card=StreamCard(), sd_timing=True)
for a, w in mem2.items():
    cpu.mem[a] = w
try:
    while cpu.cycles < 5_000_000:
        cpu.step()
except Halt:
    pass
m = cpu.mem
check([m[0x0F80 + i] for i in range(3)] == [stream_byte(i) for i in range(3)], 'SD_DATA : 3 octets')
want = [stream_byte(3 + 2 * i) << 8 | stream_byte(4 + 2 * i) for i in range(41)]
check([m[0x0F90 + i] for i in range(41)] == want, 'SD_WORD : 40 mots + SD_WLAST')
check(m[0x0F90 + 41] == 0, 'SD_STATUS après SD_WLAST')
check(m[0x0F90 + 42] == stream_byte(85), 'SD_DATA après les mots : octet 85')
print(f'lecture par mots : {cpu.cycles} cycles ; build/sdw_prog.hex écrit')

# ---------------------------------------------------------------- couleur par case de 8 × 8 (rapport 11)
ATT = r"""
.org 0x0000
        LI   R5, 0xF000
        LLI  R1, 3
        SW   R1, 0x12(R5)        ; VID_MODE = 3 : graphique + couleur par case
        LI   R2, 0x8000
        MOV  R3, R0
        LI   R6, 3072
        LI   R7, 0x5A5A
fill:   XOR  R1, R3, R7
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        CMP  R3, R6
        BNE  fill
        LI   R2, 0x8C00          ; attributs : mot k = 0x1234 + k * 0x0307
        MOV  R3, R0
        LI   R6, 384
        LI   R1, 0x1234
        LI   R7, 0x0307
fa:     SW   R1, 0(R2)
        ADD  R1, R1, R7
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        CMP  R3, R6
        BNE  fa
        LI   R2, 0x0F80
        LW   R1, 0x12(R5)
        SW   R1, 0(R2)           ; 0x0F80 : VID_MODE relu
        LI   R1, 0x8C05
        LW   R1, 0(R1)
        SW   R1, 1(R2)           ; 0x0F81 : attribut 5 relu
        LI   R1, 0x8D7F
        LW   R1, 0(R1)
        SW   R1, 2(R2)           ; 0x0F82 : attribut 383 relu (dernier)
        LI   R1, 0x8000
        LW   R1, 0(R1)
        SW   R1, 3(R2)           ; 0x0F83 : la VRAM n'a pas été écrasée par les attributs
        HALT
"""
asm3 = Asm(ATT)
mem3 = asm3.assemble()
with open('build/attr_prog.hex', 'w') as f:
    f.write(asm3.hexfile('test_av_prog.py : couleur par case 8 x 8'))
cpu = IM1()
for a, w in mem3.items():
    cpu.mem[a] = w
try:
    while cpu.cycles < 5_000_000:
        cpu.step()
except Halt:
    pass
m = cpu.mem
want_at = [(0x1234 + k * 0x0307) & 0xFFFF for k in range(384)]
check(m[0x0F80] == 3, f'VID_MODE relu {m[0x0F80]:04X} (attendu 3)')
check(m[0x0F81] == want_at[5] and m[0x0F82] == want_at[383], 'attributs relus')
check(m[0x0F83] == 0x5A5A, 'VRAM intacte')
check(cpu.attr == want_at and cpu.gfx_attr == 1, 'mémoire d\'attributs de l\'émulateur')
cc = cpu.screen_colors()
c0 = want_at[0] >> 8
check(cc[0][0] == ((c0 & 15) if (0x5A5A >> 15) & 1 else (c0 >> 4)), 'screen_colors, 1er pixel')
print(f'couleur par case : {cpu.cycles} cycles ; build/attr_prog.hex écrit')

# ---------------------------------------------------------------- image 4 bits par pixel 256 x 144, en SDRAM (rapport 12)
# Le CPU écrit DEUX images de 9 216 mots dans la SDRAM par la fenêtre 1 (0xC000) : image 0 = banques 504-505 (mot w = w XOR 0x5A5A),
# image 1 = banques 506-507 (w XOR 0x1357) ; il passe en VID_MODE = 5 ; il martèle la SDRAM (fenêtre 0, banque 100 : écriture puis
# relecture, 3 images d'écran de suite : le contrôleur est partagé avec la vidéo) ; il demande l'image 1 (FB_SHOW = 1) et attend que
# FB_SHOW indique « affichée » (bit 1) ; il martèle encore 2 images ; HALT.
def fb4_prog():
    def wrimg(n, bank, key):
        return f"""
        LI   R1, {bank}
        SW   R1, 1(R4)           ; BANK1 = {bank}
        LI   R2, 0xC000
        MOV  R3, R0
        LI   R6, 8192
        LI   R7, {key}
w{n}a:  XOR  R1, R3, R7
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        CMP  R3, R6
        BNE  w{n}a
        LI   R1, {bank + 1}
        SW   R1, 1(R4)           ; BANK1 = {bank + 1} : les 1 024 derniers mots
        LI   R2, 0xC000
        LI   R6, 9216
w{n}b:  XOR  R1, R3, R7
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        CMP  R3, R6
        BNE  w{n}b
"""
    def ham(n, nfr):
        return f"""
        LI   R4, 0xF060
        LLI  R1, 100
        SW   R1, 0(R4)           ; BANK0 = 100
        LW   R1, 0x14(R5)        ; VID_FRAME
        ADDI R1, R1, {nfr}
        LI   R2, 0x0F87
        SW   R1, 0(R2)           ; objectif : {nfr} images d'ecran plus tard
        MOV  R3, R0
        MOV  R7, R0
h{n}:   LI   R2, 0xA000
        ADD  R2, R2, R3
        XOR  R1, R3, R7
        SW   R1, 0(R2)           ; ecriture (la valeur change a chaque tour : une ecriture perdue se verrait)
        LW   R4, 0(R2)           ; relecture
        CMP  R4, R1
        BEQ  h{n}k
        ADDI R6, R6, 1           ; erreur
h{n}k:  ADDI R3, R3, 1
        LI   R1, 256
        CMP  R3, R1
        BNE  h{n}c
        MOV  R3, R0
        LI   R1, 0xFFFF
        XOR  R7, R7, R1
h{n}c:  LW   R1, 0x14(R5)
        LI   R2, 0x0F87
        LW   R2, 0(R2)
        CMP  R1, R2
        BNE  h{n}
"""
    return ".org 0x0000\n        LI   R5, 0xF000\n        LI   R4, 0xF060\n        MOV  R6, R0\n" + wrimg(0, 504, '0x5A5A') + wrimg(1, 506, '0x1357') + r"""
        LLI  R1, 5
        SW   R1, 0x12(R5)        ; VID_MODE = 5 : graphique + 4 bits par pixel
        SW   R0, 0x15(R5)        ; FB_SHOW = 0
        MOV  R6, R0              ; compteur d'erreurs du martelage
        LI   R4, 0xF060
        LI   R1, 505
        SW   R1, 1(R4)
        LI   R1, 0xC005
        LW   R1, 0(R1)           ; image 0, mot 8197
        LI   R2, 0x0F81
        SW   R1, 0(R2)
        LI   R1, 507
        SW   R1, 1(R4)
        LI   R1, 0xC3FF
        LW   R1, 0(R1)           ; image 1, mot 9215
        LI   R2, 0x0F82
        SW   R1, 0(R2)
        LW   R1, 0x12(R5)
        LI   R2, 0x0F80
        SW   R1, 0(R2)           ; 0x0F80 : VID_MODE relu
""" + ham(0, 3) + r"""
        LW   R1, 0x15(R5)
        LI   R2, 0x0F83
        SW   R1, 0(R2)           ; 0x0F83 : FB_SHOW avant la bascule
        LLI  R1, 1
        SW   R1, 0x15(R5)        ; FB_SHOW = 1
flp:    LW   R1, 0x15(R5)
        LLI  R2, 3
        CMP  R1, R2
        BNE  flp                 ; attend « demandee ET affichee »
        LI   R2, 0x0F84
        SW   R1, 0(R2)           ; 0x0F84 : 3
""" + ham(1, 2) + r"""
        LI   R2, 0x0F85
        SW   R6, 0(R2)           ; 0x0F85 : erreurs du martelage
        HALT
"""
asm4 = Asm(fb4_prog())
mem4 = asm4.assemble()
with open('build/fb4_prog.hex', 'w') as f:
    f.write(asm4.hexfile('test_av_prog.py : image 4 bits par pixel en SDRAM'))
cpu = IM1()
for a, w in mem4.items():
    cpu.mem[a] = w
try:
    while cpu.cycles < 8_000_000:
        cpu.step()
except Halt:
    pass
m = cpu.mem
check(m[0x0F80] == 5, f'VID_MODE relu {m[0x0F80]:04X}')
check(m[0x0F81] == 8197 ^ 0x5A5A and m[0x0F82] == 9215 ^ 0x1357, 'relecture des 2 images par la fenetre 1')
check(m[0x0F83] == 0 and m[0x0F84] == 3, f'FB_SHOW : avant {m[0x0F83]}, apres la bascule {m[0x0F84]}')
check(m[0x0F85] == 0, f'martelage de la SDRAM : {m[0x0F85]} erreur(s)')
check(all(cpu.fb4_word(w, 0) == (w ^ 0x5A5A) for w in range(9216)), 'image 0 en SDRAM')
check(all(cpu.fb4_word(w, 1) == (w ^ 0x1357) for w in range(9216)), 'image 1 en SDRAM')
check(cpu.fb_shown() == 1, 'image affichee a la fin = 1')
c4 = cpu.screen_colors4(0)
check(c4[0][:4] == [(0x5A5A >> 12) & 15, (0x5A5A >> 8) & 15, (0x5A5A >> 4) & 15, 0x5A5A & 15], 'screen_colors4, 1er mot de l\'image 0')
print(f'image 4 bits en SDRAM : {cpu.cycles} cycles ; build/fb4_prog.hex écrit')

# ---------------------------------------------------------------- palette programmable (rapport 12, v3)
PAL = r"""
.org 0x0000
        LI   R5, 0xF000          ; base des E/S
        LLI  R1, 0x35
        SW   R1, 0x13(R5)        ; VID_COLORS : fond = couleur 3, encre = couleur 5
        LLI  R1, 3
        SW   R1, 0x16(R5)        ; PAL_ADDR = 3
        LI   R1, 0x0123
        SW   R1, 0x17(R5)        ; entree 3 = 0x123, PAL_ADDR passe a 4
        LI   R1, 0x0FED
        SW   R1, 0x17(R5)        ; entree 4 = 0xFED
        LI   R1, 0x00A5
        SW   R1, 0x17(R5)        ; entree 5 = 0x0A5, PAL_ADDR = 6
        LI   R2, 0x0F80
        LW   R1, 0x16(R5)
        SW   R1, 0(R2)           ; 0x0F80 : PAL_ADDR = 6
        LLI  R1, 3
        SW   R1, 0x16(R5)
        LW   R1, 0x17(R5)
        SW   R1, 1(R2)           ; 0x0F81 : entree 3 = 0x123 (la relecture n'avance pas)
        LW   R1, 0x16(R5)
        SW   R1, 2(R2)           ; 0x0F82 : PAL_ADDR toujours 3
        LLI  R1, 4
        SW   R1, 0x16(R5)
        LW   R1, 0x17(R5)
        SW   R1, 3(R2)           ; 0x0F83 : entree 4 = 0xFED
        LLI  R1, 15
        SW   R1, 0x16(R5)
        LI   R1, 0x0777
        SW   R1, 0x17(R5)        ; entree 15 = 0x777, PAL_ADDR repasse a 0
        LW   R1, 0x16(R5)
        SW   R1, 4(R2)           ; 0x0F84 : PAL_ADDR = 0
        LI   R1, 0xF123          ; bits hauts ignores : l'entree ne garde que 12 bits
        SW   R1, 0x17(R5)        ; entree 0 = 0x123
        SW   R0, 0x16(R5)
        LW   R1, 0x17(R5)
        SW   R1, 5(R2)           ; 0x0F85 : entree 0 = 0x123
        LLI  R1, 9
        SW   R1, 0x12(R5)        ; VID_MODE = graphique + palette programmable
        LW   R1, 0x12(R5)
        SW   R1, 6(R2)           ; 0x0F86 : 9
        LI   R2, 0x8000          ; VRAM : mot k = k XOR 0x5A5A
        MOV  R3, R0
        LI   R6, 3072
        LI   R7, 0x5A5A
fill:   XOR  R1, R3, R7
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        CMP  R3, R6
        BNE  fill
        HALT
"""
asmp = Asm(PAL)
memp = asmp.assemble()
with open('build/pal_prog.hex', 'w') as f:
    f.write(asmp.hexfile('test_av_prog.py : palette programmable'))
cpu = IM1()
for a, w in memp.items():
    cpu.mem[a] = w
try:
    while cpu.cycles < 8_000_000:
        cpu.step()
except Halt:
    pass
m = cpu.mem
check([m[0x0F80 + i] for i in range(7)] == [6, 0x123, 3, 0xFED, 0, 0x123, 9],
      f'palette relue : {[hex(m[0x0F80 + i]) for i in range(7)]}')
check(cpu.pal[3] == 0x123 and cpu.pal[4] == 0xFED and cpu.pal[5] == 0x0A5 and cpu.pal[15] == 0x777, 'entrees de la palette')
check(cpu.palette_rgb()[5] == (0x00, 0xAA, 0x55) and cpu.palette_rgb()[3] == (0x11, 0x22, 0x33), 'palette_rgb')
check(IM1().palette_rgb()[6] == (0xAA, 0x55, 0x00), 'palette CGA par defaut')
print(f'palette programmable : {cpu.cycles} cycles ; build/pal_prog.hex écrit')
print(f'ECHECS : {fails}')
