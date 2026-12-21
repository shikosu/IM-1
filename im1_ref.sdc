// =============================================================================
//  im1_ref.sdc : contraintes de timing de la carte CPU (sommet im1r_top)
// =============================================================================
//  Tiré de l'ancien ~/Documents/FPGA/im1/src/im1_ref.sdc, SANS la PLL USB : pll_usb n'est plus dans le sommet
//  de synthèse (rapport 16 §5.6) ; la nommer ici donnerait l'erreur TA2004, comme sur la carte E/S.
//
//  Pourquoi ce fichier : l'ancien projet Gowin n'avait PAS de .sdc (rien dans im1.gprj, pas d'option -sdc dans
//  impl/pnr/cmd.do). Gowin devinait donc les horloges tout seul et il en INVENTAIT une : « O_sdram_clk_d_4 »,
//  100 MHz (période 10 ns, sa valeur par défaut), posée sur la sortie de l'inverseur O_sdram_clk_d_s0/F, c'est-à-dire
//  sur clk_pix inversée (horloge de la SDRAM, de bus_clk et des bascules « front descendant » g_neg du pont).
//  Avec cette fausse horloge, le chemin g_neg → ack_r/ad_r (front descendant puis front montant de clk_pix) était
//  analysé avec 0,16 ns au lieu d'une demi-période (19,8 ns) : faux « Setup violated » (pire −2,628 ns) dans u_bridge.
//  Ici on dit la vérité à Gowin : la sortie de l'inverseur est clk_pix inversée (-invert), même fréquence.
//
//  Chaîne d'horloges de im1r_top :
//    clk27 (quartz, broche 4) → pll_tmds (rPLL : 27 × 14 / 3 = 126 MHz, FCLK des OSER10)
//    → u_clkdiv (CLKDIV ÷ 5 : clk_pix = 25,2 MHz : CPU, vidéo, bus) → O_sdram_clk_d_s0 (inverseur : ~clk_pix)
//  On nomme les trois premières pour pouvoir donner une horloge « maître » à la quatrième : sans maître, Gowin répond
//  TA2004 « Cannot get clock with name '' » (les horloges qu'il déduit tout seul n'existent pas encore quand il lit
//  ce fichier ; essai du 15/12/2026).
//  Le nom O_sdram_clk_d_s0 est choisi par la synthèse : s'il change un jour (avertissement sur la dernière ligne et
//  une horloge « Base 10.000 100.000MHz » qui revient dans le « Clock Summary » du rapport de timing), y relever le
//  nouveau nom de l'inverseur et le mettre ici.
create_clock -name clk27 -period 37.037 [get_ports {clk27}]
create_generated_clock -name clk_ser -source [get_ports {clk27}] -master_clock clk27 -multiply_by 14 -divide_by 3 [get_pins {pll_tmds/CLKOUT}]
create_generated_clock -name clk_pix -source [get_pins {pll_tmds/CLKOUT}] -master_clock clk_ser -divide_by 5 [get_pins {u_clkdiv/CLKOUT}]
create_generated_clock -name clk_pix_n -source [get_pins {u_clkdiv/CLKOUT}] -master_clock clk_pix -invert [get_pins {O_sdram_clk_d_s0/F}]
