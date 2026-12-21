// gfx_ref.sdc : contraintes de timing de la carte graphique, sommet 720p im1gfx_top (rapport 16 §4.2)
// Horloges SANS rapport entre elles (deux quartz différents + deux PLL, traitées comme indépendantes) :
//  - clk27    : quartz de CETTE carte (entrée des PLL, WS2812) ;
//  - bus_clk  : horloge du bus venue de la carte CPU (25,2 MHz, son quartz à elle) : esclave, registres de test ;
//  - clk_core : sortie de la rPLL n°2 (74,25 MHz) : registres de la carte (puis moteur et SDRAM) ;
//  - clk_ser / clk_pix : rPLL n°1 (371,25 MHz) et son CLKDIV ÷5 (74,25 MHz) : balayage, TMDS, OSER10.
//    Ces deux-là sont liées (même PLL) : même groupe.
// Elles ne s'échangent des données que par la FIFO asynchrone (pointeurs en code de Gray), des BSRAM à deux horloges,
// des poignées de main à bascule (toggle) et des bascules de synchronisation : ces chemins ne sont pas analysés.
// Sommet 480p (im1gfx_top480) : voir gfx_ref480.sdc (mêmes horloges, noms préfixés par u_top/).
create_clock -name clk27    -period 37.037 [get_ports {clk27}]
create_clock -name bus_clk  -period 39.683 [get_ports {bus_clk}]
create_clock -name clk_core -period 13.468 [get_pins {pll_core/CLKOUT}]
create_clock -name clk_ser  -period 2.694  [get_pins {pll_vid/CLKOUT}]
create_clock -name clk_pix  -period 13.468 [get_pins {u_clkdiv/CLKOUT}]
// Horloge de la SDRAM = clk_core INVERSÉE (O_sdram_clk = ~clk_core, décision D7) : le même inverseur sert d'horloge aux
// bascules « front descendant » de la capture des lectures (dq_n dans im1gfx_sdram). Sans cette ligne, Gowin invente une
// horloge « O_sdram_clk_d_4 » de 100 MHz sur la sortie de l'inverseur et analyse dq_n → dq_nr avec 0,03 ns au lieu d'une
// demi-période (6,7 ns) : faux « Setup violated » (même piège et même correction que im1_ref.sdc). Si le nom de
// l'inverseur change (horloge « Base 10.000 100.000MHz » dans le Clock Summary), y relever le nouveau nom.
create_generated_clock -name clk_core_n -source [get_pins {pll_core/CLKOUT}] -master_clock clk_core -invert [get_pins {O_sdram_clk_d_s0/F}]
set_clock_groups -asynchronous -group [get_clocks {clk27}] -group [get_clocks {bus_clk}] -group [get_clocks {clk_core clk_core_n}] -group [get_clocks {clk_ser clk_pix}]
