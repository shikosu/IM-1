// gfx_ref480.sdc : contraintes de timing de la carte graphique, sommet 480p im1gfx_top480 (rapport 16 §4.2)
// Mêmes horloges que gfx_ref.sdc (voir les explications là-bas), mais : im1gfx_top est l'instance u_top, et la
// rPLL n°1 donne 126 MHz (clk_pix = 25,2 MHz).
create_clock -name clk27    -period 37.037 [get_ports {clk27}]
create_clock -name bus_clk  -period 39.683 [get_ports {bus_clk}]
create_clock -name clk_core -period 13.468 [get_pins {u_top/pll_core/CLKOUT}]
create_clock -name clk_ser  -period 7.937  [get_pins {u_top/pll_vid/CLKOUT}]
create_clock -name clk_pix  -period 39.683 [get_pins {u_top/u_clkdiv/CLKOUT}]
// Horloge de la SDRAM = clk_core INVERSÉE (O_sdram_clk = ~clk_core, décision D7) : le même inverseur sert d'horloge aux
// bascules « front descendant » de la capture des lectures (dq_n dans im1gfx_sdram). Sans cette ligne, Gowin invente une
// horloge « O_sdram_clk_d_4 » de 100 MHz sur la sortie de l'inverseur et analyse dq_n → dq_nr avec 0,03 ns au lieu d'une
// demi-période (6,7 ns) : faux « Setup violated » (même piège et même correction que im1_ref.sdc). Si le nom de
// l'inverseur change (horloge « Base 10.000 100.000MHz » dans le Clock Summary), y relever le nouveau nom.
create_generated_clock -name clk_core_n -source [get_pins {u_top/pll_core/CLKOUT}] -master_clock clk_core -invert [get_pins {u_top/O_sdram_clk_d_s0/F}]
set_clock_groups -asynchronous -group [get_clocks {clk27}] -group [get_clocks {bus_clk}] -group [get_clocks {clk_core clk_core_n}] -group [get_clocks {clk_ser clk_pix}]
