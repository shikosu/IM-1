# Répartition RÉELLE par module, synthèse Gowin de l'ÉTAPE 8 (build/syn8_720/.../gfx_720_syn_rsc.xml, 720p, total 11 611 cases)
(avant l'étape 9 : 8 diviseurs seulement, pas de texture. LUT / ALU / registres / autres, propres au module.)
u_core (registres, décodage)  545 / 46 / 832
u_video 552 / 100 / 547 + 3 encodeurs TMDS ≈ 80/13/15 chacun ; u_fetch 270/100/347 ; u_fetch4 68/0/51
u_moteur (sans geo) 1 856 / 1 107 / 1 656, 2 BSRAM   <- le plus gros bloc avec tri
u_geo 635 / 183 / 526, 4 SSRAM, 1 MULT18X18, 1 BSRAM  (≈ 840 cases)
u_tri (sans diviseurs) 2 404 / 872 / 1 429, 2 MULT18X18 + 8 ALU54D, 3 BSRAM
un diviseur 33 bits : 107 LUT + 34 ALU + 96 reg (141 cases) ; un diviseur 25 bits : 103 LUT + 34 ALU + 91 reg (137 cases)
  -> 8 diviseurs = 1 104 cases ; aujourd'hui 12 diviseurs (6 de 33 bits + 6 de 25 bits) = 6x141 + 6x137 = 1 668 cases [CALCUL], ≈ 1 122 registres
u_sdtest (auto-test) 220 / 53 / 192 ; u_sdram 517 / 9 / 307 ; u_link 82/30/115 ; u_afifo 26/4/40
Yosys 0.33 est installé ici (yosys, iverilog) mais surestime fortement (u_tri : ≈ 14 900 LUT1-4 contre ≈ 4 000 chez Gowin) :
n'utiliser Yosys que pour un RAPPORT avant/après du même module, jamais en absolu. Une seule synthèse à la fois (7 Go de RAM).
