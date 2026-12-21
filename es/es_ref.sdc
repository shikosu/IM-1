// es_ref.sdc : contraintes de timing de la carte E/S (rapport 15)
// Trois horloges SANS rapport entre elles :
//  - le quartz local (clk27 : LED 0, WS2812, et entree de la PLL USB) ;
//  - l'horloge du bus venue de la carte CPU (25,2 MHz) : registres, UART, FIFO du clavier ;
//  - les 48 MHz de la PLL USB (sortie de pll_usb) : les deux hotes USB (12 MHz a l'etape 3, 48 MHz depuis l'etape 5).
// Le domaine USB et le domaine du bus ne s'echangent des donnees que par une poignee de main a bascule (toggle).
// Gowin deduit tout seul l'horloge 48 MHz de la PLL a partir de clk27, donc elle est deja dans le groupe de clk27 :
// on ne la nomme pas ici (le nom « pll_usb/CLKOUT.default_gen_clk » de la carte CPU n'existe pas sur cette carte :
// erreur TA2004 le 12/12/2026). Si le rapport de timing montre de faux « Setup violated » entre le bus et l'USB,
// relever le nom exact de l'horloge dans « Clock Summary » et l'ajouter comme 3e groupe (rapport 15, §12 point 12).
create_clock -name bus_clk -period 39.683 [get_ports {bus_clk}]
create_clock -name clk27   -period 37.037 [get_ports {clk27}]
set_clock_groups -asynchronous -group [get_clocks {bus_clk}] -group [get_clocks {clk27}]
