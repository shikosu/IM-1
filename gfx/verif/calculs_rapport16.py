#!/usr/bin/env python3
# Revue du rapport 16 : on refait les calculs (sortie texte, aucune dépendance).
# Lancement : python3 gfx/verif/calculs_rapport16.py
from math import ceil, gcd
from fractions import Fraction as F

def pll(name, fin, idiv_sel, fbdiv_sel, odiv_sel):
    idiv, fbdiv = idiv_sel + 1, fbdiv_sel + 1
    fout = F(fin) * fbdiv / idiv
    pfd = F(fin) / idiv
    vco = fout * odiv_sel
    ok = (3 <= pfd <= 500) and (500 <= vco <= 1250) and (F(390625, 100000) <= fout <= 625) and odiv_sel in (2,4,8,16,32,48,64,80,96,112,128)
    print(f"  {name:34s} CLKOUT = {float(fout):9.4f} MHz  PFD = {float(pfd):7.4f}  VCO = {float(vco):8.2f}  {'dans les plages' if ok else 'HORS PLAGE'}")
    return fout

print("1. PLL (f = 27 x (FBDIV_SEL+1)/(IDIV_SEL+1), VCO = f x ODIV_SEL ; plages DS226 citées par le rapport : PFD 3-500, VCO 500-1250, CLKOUT 3,90625-625)")
pll("clk_core 720p (3, 10, 8)", 27, 3, 10, 8)
pll("clk_core repli 54 (0, 1, 16)", 27, 0, 1, 16)
pll("clk_core repli 54 avec ODIV 8 (?)", 27, 0, 1, 8)
pll("clk_ser 720p (3, 54, 2)", 27, 3, 54, 2)
pll("clk_ser 480p (2, 13, 8)", 27, 2, 13, 8)
pll("carte CPU pll_tmds (2, 13, 4)", 27, 2, 13, 4)
pll("carte CPU pll_usb (8, 3, 64)", 27, 8, 3, 64)
print("  720p : clk_pix = 371,25 / 5 =", 371.25 / 5, "MHz ; 1080p : 148,5 x 5 =", 148.5 * 5, "MHz (> 625) ; VCO mini = 2 x 742,5 =", 2 * 742.5)
r = F(252, 270)
print(f"  25,2 / 27 = {r} : IDIV multiple de {r.denominator} -> PFD <= 27/{r.denominator} = {27 / r.denominator:.2f} MHz < 3")
print("  Mais par CLKOUTD (SDIV pair 2-128) : CLKOUT 252 (IDIV_SEL 2, FBDIV_SEL 27), SDIV 10 -> 25,2 :", end=" ")
f = pll("252 MHz", 27, 2, 27, 4); print("   CLKOUTD = 252/10 =", float(f) / 10)
print("  ou par CLKOUTD3 : CLKOUT 75,6 (IDIV_SEL 4, FBDIV_SEL 13) / 3 :", end=" ")
f = pll("75,6 MHz", 27, 4, 13, 8); print("   CLKOUTD3 = 75,6/3 =", float(f) / 3)

print("\n2. Balayages")
for name, fp, ht, vt in (("720p", 74.25e6, 1650, 750), ("480p", 25.2e6, 800, 525)):
    print(f"  {name} : {fp/1e6} MHz / ({ht} x {vt}) = {fp / (ht * vt):.4f} images/s")
print("  720p : synchro H = 1280 + 110 = 1390 .. 1390 + 40 - 1 = 1429 ; palier arrière 1650 - 1430 =", 1650 - 1430)
print("  720p : synchro V = 720 + 5 = 725 .. 729 ; total 720 + 5 + 5 + 20 =", 720 + 5 + 5 + 20)

print("\n3. Délais SDRAM n = ceil(t/T)")
for fhz in (74.25e6, 54e6, 25.2e6):
    T = 1e9 / fhz
    n = {k: max(1, ceil(t / T - 1e-9)) for k, t in (("RCD", 21), ("RP", 21), ("RAS", 49), ("RC", 70), ("RRD", 14))}
    print(f"  {fhz/1e6:6.2f} MHz (T = {T:.3f} ns) : {n}  ; n_RAS + n_RP = {n['RAS'] + n['RP']} (vs n_RC = {n['RC']})")

print("\n4. Débits SDRAM à 74,25 MHz, CL2 : E = BL / max(n_RC, n_RCD + CL + BL + n_RP) x (1 - 0,6 %)")
nRC, nRCD, CL, nRP = 6, 2, 2, 2
for bl in (1, 4, 8, 256):
    e = bl / max(nRC, nRCD + CL + bl + nRP)
    print(f"  BL {bl:3d} : efficacité {e:.4f} -> {74.25 * 4 * e * 0.994:6.1f} Mo/s")
print("  crête 166 MHz x 4 o =", 166 * 4, "Mo/s ; 74,25 x 4 =", 74.25 * 4)
print("  rafraîchissement : 64 ms / 4096 =", 64e3 / 4096, "us ; -10 % =", 64e3 / 4096 * 0.9, "us ;", round(14e-6 * 74.25e6), "cycles entre deux, coût 6 cycles ->", round(6 / (14e-6 * 74.25e6) * 100, 2), "%")
T = 1e9 / 74.25e6
print(f"  capture : début {T/2 + T + 6:.1f} ns, fin {T/2 + 2*T + 2:.1f} ns ; front montant 2T = {2*T:.1f} ns, descendant 2,5T = {2.5*T:.1f} ns")

print("\n5. §7.3 (60 images/s, 640 x 360)")
px = 640 * 360 * 60
print(f"  pixels/s = {px/1e6:.3f} M ; F16 : {px/2/1e6:.3f} M mots32/s = {px/2/74.25e6*100:.2f} % ; F32Z : {px/74.25e6*100:.2f} % ; BL8 : {px/74.25e6*100*14/8:.1f} %")
# rafales page : base alignée sur 512 pixels, ligne de 640 px = 320 mots32
for name, words_per_line, ovh in (("F16 balayage", 320, 6), ("F32Z balayage", 640, 6)):
    tot = 0
    for y in range(360):
        start = (y * words_per_line) % 256
        nb = 1 + (start + words_per_line - 1) // 256
        tot += words_per_line + nb * ovh
    print(f"  {name} en rafales page (surcoût 6 cycles/rafale) : {tot * 60 / 74.25e6 * 100:.2f} %")
clr32 = 640 * 360
print(f"  effacement F32Z {clr32} mots -> {clr32*60/74.25e6*100:.2f} % (+ surcoût page {clr32*60*262/256/74.25e6*100:.2f} %) ; Z16 seul {clr32//2} mots -> {clr32/2*60/74.25e6*100:.2f} %")
print("  travée 30 px : F32Z 30 + 30 + 2x8 =", 30 + 30 + 16, "->", round(76 / 30, 2), "c/px ; Z séparé 15 + 15 + 15 + 3x7 =", 45 + 21, "->", round(66 / 30, 2), "c/px")
for reste, cpx in ((44.7e6, 76 / 30), (52e6, 2.2), (59e6, 2.2)):
    print(f"  {reste/1e6:.1f} M cycles / {cpx:.2f} = {reste/cpx/1e6:.1f} M px/s = {reste/cpx/(640*360*60):.2f} écrans")

print("\n6. §5.2 coût du bus")
print("  25,2 M / 12 =", 25.2 / 12, "M écritures/s ; image 4 bits 256x144/4 =", 256 * 144 // 4, "mots x 17 cycles =", round(9216 * 17 / 25.2e6 * 1e3, 3), "ms ; TRI_2D 13 x 12 cycles =", round(13 * 12 / 25.2, 2), "us")
print("  GTIMEOUT 65535 cycles =", round(65535 / 25.2e6 * 1e3, 3), "ms ; 9 x GTIMEOUT (lecture derrière 8 écritures, carte muette) =", round(9 * 65535 / 25.2e6 * 1e3, 1), "ms")
print("  SW distant de la carte E/S 13 cycles -> 25,2/13 =", round(25.2 / 13, 2), "M mots/s")

print("\n7. §13.2 budget")
lut = [(250,400),(300,550),(500,750),(400,700),(600,1000),(500,1000),(700,1300),(750,1350),(400,800),(100,200)]
ff  = [(250,350),(250,450),(300,450),(200,350),(400,650),(400,700),(500,900),(650,1100),(300,500),(100,200)]
bs  = [0,1,3,7,0,1,0,1,1,0]; mu = [0,0,0,0,0,0,4,0,3,0]
sl = (sum(a for a,b in lut), sum(b for a,b in lut)); sf = (sum(a for a,b in ff), sum(b for a,b in ff))
print(f"  LUT {sl} -> {sl[0]/20736*100:.1f}-{sl[1]/20736*100:.1f} % ; FF {sf} -> {sf[0]/15552*100:.1f}-{sf[1]/15552*100:.1f} % ; BSRAM {sum(bs)} -> {sum(bs)/46*100:.1f} % ; MULT {sum(mu)} -> {sum(mu)/48*100:.1f} %")
print("  65 % de 20 736 =", 0.65 * 20736)

print("\n8. §7.4 BSRAM (blocs de 16 Kbit en x16/x8)")
import math
for name, bits in (("VRAM 3072x16", 3072*16), ("attributs 384x16", 384*16), ("police 4096x8", 4096*8), ("tampons F16 2560x16", 2560*16),
                   ("tampon 4 bits 128x16", 128*16), ("FIFO 1024x16", 1024*16), ("travée 512x16", 512*16), ("cache sommets 1024x16", 1024*16),
                   ("cache sommets avec xs,ys,zs (256 x 7 mots)", 256*7*16)):
    print(f"  {name:45s} {math.ceil(bits/16384)} bloc(s)")
print("  Z16 320x240 =", 320*240*16/16384, "blocs ; 46 x 18 =", 46*18, "Kbit")

print("\n9. §16 / §7.1-7.2 adresses")
print("  banques 504-507 : A16 = 0x%06X .. 0x%06X (le rapport écrit 0x3F0000-0x3FFFFF = banques 504-511)" % (504 << 13, (508 << 13) - 1))
print("  640x360 = 0x%X mots ; Z 0x080200 .. 0x%06X" % (640*360, 0x080200 + 640*360 - 1))
bad = [a for a in range(0, 640*360) if ((a >> 9) & 3) == (((a + 0x080200) >> 9) & 3) or ((a + 0x040000) >> 9) & 3 == (((a + 0x080200) >> 9) & 3)]
print("  pixels dont couleur et Z sont dans la même banque :", len(bad))

print("\n10. §8.2 texte 720p : lignes de sortie couvertes par chaque ligne de police")
cov = {r: [k for k in range(24) if (2*k)//3 == r or (2*k+1)//3 == r] for r in range(16)}
print("  ", {r: v for r, v in cov.items()}, "; curseur k =", [k for k in range(24) if (2*k+1)//3 >= 14])
print("  1280 = 80 x 16 :", 80*16 == 1280, "; 720 = 30 x 24 :", 30*24 == 720, "; x3 : 768x576 en (", (1280-768)//2, ",", (720-576)//2, ") ; x5 :", 256*5, "x", 144*5)

print("\n11. Motif de gfx_link_sim.asm : 0x1234 + k x 0x9E37 jamais nul pour k < 200 :",
      all((0x1234 + k * 0x9E37) & 0xFFFF for k in range(200)))
