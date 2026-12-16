// gfx_ref.sdc : contraintes de timing de la carte graphique (rapport 16 §4.2)
// Trois horloges SANS rapport entre elles (deux quartz différents + une PLL) :
//  - clk27    : quartz de CETTE carte (entrée des PLL, WS2812 ; à l'étape 1 c'est aussi clk_pix, provisoirement) ;
//  - bus_clk  : horloge du bus venue de la carte CPU (25,2 MHz, son quartz à elle) : esclave, registres de test ;
//  - clk_core : sortie de la rPLL n°2 (74,25 MHz) : registres de la carte (puis moteur et SDRAM).
// Elles ne s'échangent des données que par la FIFO asynchrone (pointeurs en code de Gray), des poignées de main à
// bascule (toggle) et des bascules de synchronisation : ces chemins ne doivent pas être analysés en timing.
// Étape 2 : ajouter clk_pix (sortie du CLKDIV de la rPLL n°1) comme 4e groupe.
create_clock -name clk27    -period 37.037 [get_ports {clk27}]
create_clock -name bus_clk  -period 39.683 [get_ports {bus_clk}]
create_clock -name clk_core -period 13.468 [get_pins {pll_core/CLKOUT}]
set_clock_groups -asynchronous -group [get_clocks {clk27}] -group [get_clocks {bus_clk}] -group [get_clocks {clk_core}]
