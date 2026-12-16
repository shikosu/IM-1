// =============================================================================
//  IM-1 — CARTE GRAPHIQUE (3e Tang Nano 20K), implémentation de référence
// =============================================================================
//  Rapport 16. Troisième Tang Nano 20K, reliée à la carte CPU par le bus partagé 8 bits du rapport 15 :
//    CLK (25,2 MHz inversé, venu de la carte CPU), RST_N, WE, AD[7:0]  + ses 3 fils à elle : REQ, ACK, RDY_N
//    (sur la carte CPU : REQ_GFX 72, ACK_GFX 71, RDY_N_GFX 41 ; sur cette carte : 80, 86, 48).
//
//  Étape 1 du plan (rapport 16 §14) : la LIAISON et le squelette.
//    - paquet à 2 octets d'adresse (§5.1) :
//        écriture : REQ = 1 pendant 4 cycles (A[15:8], A[7:0], D[15:8], D[7:0]) → ACK 2 cycles quand l'écriture
//                   est ACCEPTÉE (entrée dans la FIFO asynchrone, qui ne se remplit que si clk_core est arrêtée) ;
//        lecture  : REQ = 1 pendant 2 cycles (A[15:8], A[7:0]) → silence → AD = octet haut (2 cycles), octet bas
//                   (2 cycles), ACK = 1 pendant ces 4 cycles ;
//      un paquet d'une autre longueur est compté dans GFX_ERR, sans ACK.
//    - registres du DOMAINE DU BUS (réponse directe, sans passer par la FIFO) :
//        0xF0A0  GFX_ID     L    0x6F01 (« 6F » ≈ GF, version 01)
//        0xF0A5  GFX_TEST   L/É  registre de test 16 bits
//        0xF0A6  GFX_CNT    L    paquets corrects reçus (tourne en boucle) ; une lecture de GFX_CNT se compte elle-même
//        0xF0A7  GFX_ERR    L    paquets mal formés + transactions abandonnées (délai de la carte dépassé)
//    - registres du DOMAINE DU CŒUR (clk_core), atteints par la FIFO asynchrone (une lecture voit donc les écritures
//      envoyées avant elle) ; valeurs au reset du bus du §6.2 :
//        0xF0A1  GFX_STAT   L    [0] = 1 (carte prête), [5] = 1 en 720p, [10] mot de commande perdu (0 jusqu'à l'étape 5) ;
//                                les autres bits arrivent aux étapes 2 à 8 (lus 0)
//        0xF0A8  GWIN_BANK  L/É  [9:0]
//        0xF0A9  GFX_DISP   L/É  [3:0]
//        0xF0AA  DISP_BASE_H L/É [5:0]
//        0xF0AB  DISP_BASE_L L/É bit 0 forcé à 0
//        0xF0AC  DISP_W     L/É  640 au reset
//        0xF0AD  DISP_H     L/É  360 (720p) ou 480 (480p) au reset
//        0xF0AE  GFX_SDCAL  L/É  [2:0] (SDCAL_INIT au reset LOCAL) ; écrire [15] = 1 relancera l'auto-test (étape 3)
//        0xF0AF  GFX_LEDS   L/É  [6] = 1 : les LEDs montrent [5:0] ; 0 : LEDs d'état (§8.5)
//        0xF0B2  GFX_CERR   L    commandes inconnues sautées, remis à 0 à la lecture (lu 0 jusqu'à l'étape 5)
//        0xF0B3  GFX_LOST   L    mots de commande perdus, remis à 0 à la lecture (lu 0 jusqu'à l'étape 5)
//      0xF0A2 GFX_FREE, 0xF0A4 GFX_VFRAME, 0xF0B0-0xF0B1 (compteurs) : lus 0 tant que leur étape n'est pas faite ;
//      0xF0A3 GFX_CMD : écriture acceptée et ignorée (étape 5). La carte ne retient JAMAIS l'ACK d'une écriture à
//      cause de la FIFO de commandes (§5.2, §10.1) ; si une réponse n'est pas prête 768 cycles de bus après la chute de
//      REQ, l'esclave abandonne et se tait (GFX_ERR + 1).
//    - les autres adresses du §5.3 (VRAM miroir 0x8000-0x8BFF, attributs 0x8C00-0x8D7F, fenêtres 0xA000-0xDFFF,
//      fenêtre 0xE000-0xEFFF, registres vidéo 0xF010-0xF017, BANK0/1 0xF060-0xF061) sont DÉCODÉES et leurs écritures
//      acceptées (ACK) puis ignorées : elles seront traitées aux étapes 2, 3 et 8. Lecture : 0x0000.
//
//  LEDs d'état (§8.5, allumée = vrai), quand GFX_LEDS[6] = 0 :
//    [0] clignote à ≈ 1 Hz (compté sur clk_core : voir la remarque dans im1gfx_core)
//    [1] PLL vidéo verrouillée        [2] PLL du cœur verrouillée        [3] auto-test SDRAM réussi (étape 3 : éteinte)
//    [4] bus actif : bus_clk bat et RST_N = 1        [5] activité : un paquet reçu (allongée à ≈ 50 ms)
//
//  Deux resets (§4.3) :
//    - LOCAL  rst_loc_n : PLL non verrouillée ou bouton S1 de CETTE carte ;
//    - du BUS : RST_N = 0 (resynchronisé dans chaque domaine) OU reset local.
//  Chien de garde « bus_clk arrêtée » : plus aucun front de bus_clk depuis 2^12 cycles de clk_pix → bus_mort = 1
//  (servira à afficher la mire, étape 2 ; éteint la LED 4 dès maintenant).
//
//  Contenu :
//    1. im1gfx_rsync   reset : assertion asynchrone, relâchement synchrone (2 bascules)
//    2. im1gfx_link    esclave du bus (réception des paquets, ACK, réponse)
//    3. im1gfx_afifo   FIFO asynchrone (pointeurs en code de Gray) : passage bus → cœur
//    4. im1gfx_ws_off  maintient éteinte la LED RGB WS2812 (copie de im1es_ws_off)
//    5. im1gfx_core    tout sauf les primitives Gowin (simulable tel quel avec Icarus)
//    6. im1gfx_top     sommet pour la Tang Nano 20K (rPLL du cœur ; brochage : gfx_ref.cst)
//
//  Langage : Verilog-2001/2005 écrit à la main. Simulation : iverilog -g2005 -DIM1_SIM.
//  Synthèse : gfx/build_gfx.tcl (gw_sh en ligne de commande, rapport 16 §13.1).
// =============================================================================
`timescale 1ns/1ps


// =============================================================================
// 1. Synchroniseur de reset
// =============================================================================
//  Le reset arrive n'importe quand (bouton, PLL, autre carte) : on l'applique TOUT DE SUITE (entrée asynchrone des
//  bascules) mais on le relâche sur un front de l'horloge du domaine, après 2 bascules. Sinon, certaines bascules
//  pourraient sortir du reset un cycle avant les autres (relâchement trop près d'un front).
module im1gfx_rsync (
    input  wire clk,
    input  wire arst_n,                   // 0 = reset (asynchrone)
    output wire rst_n                     // reset du domaine de clk (relâché après 2 fronts)
);
    reg [1:0] r;
    always @(posedge clk or negedge arst_n)
        if (!arst_n) r <= 2'b00; else r <= {r[0], 1'b1};
    assign rst_n = r[1];
endmodule


// =============================================================================
// 2. Esclave du bus (rapport 16 §5.1 ; même principe que im1es_link, es/es_ref.v)
// =============================================================================
//  Tout est pris sur le front montant de clk = l'horloge du bus. La carte CPU envoie son horloge INVERSÉE : ce front
//  tombe au milieu de chaque octet qu'elle envoie.
//
//    écriture : REQ = 1 pendant 4 cycles (A[15:8], A[7:0], D[15:8], D[7:0]) → wr_valid = 1 jusqu'à ce que la carte
//               l'accepte (wr_ready = 1 au même front) → ACK 2 cycles
//    lecture  : REQ = 1 pendant 2 cycles (A[15:8], A[7:0]) → rd_valid = 1 jusqu'à rd_done → AD = octet haut
//               (2 cycles), octet bas (2 cycles), ACK = 1 pendant ces 4 cycles → relâche AD
//  Un paquet d'une autre longueur est compté dans n_err et ignoré (pas d'ACK).
//
//  Poignées de main avec la carte (domaine clk) :
//    - wr_valid (niveau) : une écriture attend ; elle est prise au front où wr_valid = 1 ET wr_ready = 1, et
//      wr_valid retombe juste après ;
//    - rd_valid (niveau) : une lecture attend sa réponse ; la carte répond par rd_done = 1 pendant UN cycle, avec
//      rd_data valable pendant ce cycle ; rd_valid retombe au front qui voit rd_done.
//  Délai maximum CÔTÉ CARTE (rapport 16 §5.2) : si la réponse (ACK d'une écriture, donnée d'une lecture) n'a pas
//  commencé WAIT_MAX = 768 cycles après la chute de REQ (vue aux broches), l'esclave abandonne la transaction et reste
//  MUET. Le pont du CPU abandonne, lui, au bout de 1 023 cycles : la carte ne conduit donc jamais AD ni ACK après que le
//  pont a abandonné (sinon elle pourrait parler pendant le paquet suivant, peut-être destiné à la carte E/S).
//  Même chose si le maître lance un nouveau paquet pendant l'attente (il a abandonné plus tôt que prévu).
//  Une transaction abandonnée compte dans n_err (GFX_ERR) ; elle avait déjà été comptée dans n_ok à la fin du paquet.
module im1gfx_link #(
    parameter WAIT_MAX = 768              // délai max entre la chute de REQ et le début de la réponse (cycles de clk)
) (
    input  wire        clk,
    input  wire        rst_n,
    // ---- broches du bus (après les tampons) ----
    input  wire        req_i,
    input  wire        we_i,
    input  wire [7:0]  ad_i,
    output reg  [7:0]  ad_o,
    output reg         ad_oe,
    output reg         ack_o,
    // ---- vers la carte ----
    output reg         wr_valid,          // une écriture attend d'être acceptée
    output wire [15:0] wr_addr,
    output wire [15:0] wr_data,
    input  wire        wr_ready,          // 1 = la carte prend l'écriture à ce front (sinon l'ACK attend)
    output reg         rd_valid,          // une lecture attend sa réponse
    output wire [15:0] rd_addr,
    input  wire        rd_done,           // impulsion d'un cycle : rd_data est la réponse
    input  wire [15:0] rd_data,
    output reg  [15:0] n_ok,              // paquets corrects
    output reg  [15:0] n_err,             // paquets mal formés + transactions abandonnées
    output reg         act                // impulsion à chaque paquet correct (LED d'activité)
);
    // Registres d'entrée : chaque broche est échantillonnée UNE fois, au plus près de la broche
    reg       req_r, we_r;
    reg [7:0] ad_r;
    always @(posedge clk) begin req_r <= req_i; we_r <= we_i; ad_r <= ad_i; end

    localparam [2:0] S_IDLE = 3'd0,       // attente d'un paquet
                     S_RCV  = 3'd1,       // réception des octets
                     S_WACC = 3'd2,       // écriture reçue : attente de wr_ready
                     S_ACKW = 3'd3,       // ACK d'une écriture (2 cycles)
                     S_RDW  = 3'd4,       // lecture reçue : attente de rd_done
                     S_TX   = 3'd5;       // envoi de la réponse d'une lecture
    reg [2:0]  st;
    reg        wr;                        // le paquet en cours est une écriture (WE du 1er octet)
    reg [2:0]  cnt;                       // octets reçus (1 à 4)
    reg        bad;                       // plus de 4 octets
    reg [1:0]  c;                         // compteur de cycles (ACK, envoi)
    reg [15:0] a_reg, d_reg;              // adresse et donnée reçues
    reg [9:0]  wt;                        // cycles d'attente de la réponse (S_WACC, S_RDW)
    // La fin du paquet est vue 1,5 cycle après la chute de REQ (registre d'entrée + état S_RCV) et la réponse part
    // juste après le front qui la décide : en abandonnant quand wt = WAIT_MAX - 3, la réponse la plus tardive commence
    // au plus WAIT_MAX - 0,5 cycle après la chute de REQ.
    wire       wt_fin = (wt == WAIT_MAX - 3);
    reg [7:0]  lo_buf;
    assign wr_addr = a_reg;
    assign rd_addr = a_reg;
    assign wr_data = d_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_IDLE; wr <= 1'b0; cnt <= 3'd0; bad <= 1'b0; c <= 2'd0; a_reg <= 16'd0; d_reg <= 16'd0; wt <= 10'd0;
            lo_buf <= 8'd0; ad_o <= 8'd0; ad_oe <= 1'b0; ack_o <= 1'b0;
            wr_valid <= 1'b0; rd_valid <= 1'b0; n_ok <= 16'd0; n_err <= 16'd0; act <= 1'b0;
        end else begin
            act <= 1'b0;
            case (st)
                S_IDLE: if (req_r) begin                          // 1er octet = A[15:8]
                    a_reg[15:8] <= ad_r; wr <= we_r; cnt <= 3'd1; bad <= 1'b0; st <= S_RCV;
                end
                S_RCV: begin
                    if (req_r) begin                              // octets suivants
                        case (cnt)
                            3'd1:    a_reg[7:0]  <= ad_r;
                            3'd2:    d_reg[15:8] <= ad_r;
                            3'd3:    d_reg[7:0]  <= ad_r;
                            default: ;
                        endcase
                        if (cnt == 3'd4) bad <= 1'b1; else cnt <= cnt + 3'd1;
                    end else begin                                // fin du paquet : on vérifie sa longueur
                        if (!bad && wr && cnt == 3'd4) begin
                            wr_valid <= 1'b1; n_ok <= n_ok + 16'd1; act <= 1'b1; wt <= 10'd0; st <= S_WACC;
                        end else if (!bad && !wr && cnt == 3'd2) begin
                            rd_valid <= 1'b1; n_ok <= n_ok + 16'd1; act <= 1'b1; wt <= 10'd0; st <= S_RDW;
                        end else begin
                            n_err <= n_err + 16'd1; st <= S_IDLE;
                        end
                    end
                end
                S_WACC: begin
                    if (wr_ready) begin                           // la carte prend l'écriture à ce front
                        wr_valid <= 1'b0; ack_o <= 1'b1; st <= S_ACKW;    // 1er cycle d'ACK
                    end else if (req_r) begin                     // le maître a abandonné : nouveau paquet
                        wr_valid <= 1'b0; n_err <= n_err + 16'd1;
                        a_reg[15:8] <= ad_r; wr <= we_r; cnt <= 3'd1; bad <= 1'b0; st <= S_RCV;
                    end else if (wt_fin) begin                    // délai de la carte dépassé : on se tait
                        wr_valid <= 1'b0; n_err <= n_err + 16'd1; st <= S_IDLE;
                    end else wt <= wt + 10'd1;
                end
                S_ACKW: begin                                     // 2e cycle d'ACK
                    ack_o <= 1'b1; st <= S_IDLE;
                end
                S_RDW: begin
                    if (rd_done) begin                            // octet haut, 2 cycles
                        rd_valid <= 1'b0;
                        ad_o <= rd_data[15:8]; lo_buf <= rd_data[7:0]; ad_oe <= 1'b1; ack_o <= 1'b1;
                        c <= 2'd0; st <= S_TX;
                    end else if (req_r) begin                     // le maître a abandonné : nouveau paquet
                        rd_valid <= 1'b0; n_err <= n_err + 16'd1;
                        a_reg[15:8] <= ad_r; wr <= we_r; cnt <= 3'd1; bad <= 1'b0; st <= S_RCV;
                    end else if (wt_fin) begin                    // délai de la carte dépassé : on se tait
                        rd_valid <= 1'b0; n_err <= n_err + 16'd1; st <= S_IDLE;
                    end else wt <= wt + 10'd1;
                end
                S_TX: begin
                    c <= c + 2'd1;
                    if (c == 2'd1) ad_o <= lo_buf;                // octet bas, 2 cycles
                    if (c == 2'd3) begin ad_oe <= 1'b0; ack_o <= 1'b0; ad_o <= 8'd0; st <= S_IDLE; end
                end
                default: st <= S_IDLE;
            endcase
            if (st == S_IDLE) ack_o <= 1'b0;                      // fin de l'ACK d'une écriture
        end
    end
endmodule


// =============================================================================
// 3. FIFO asynchrone (écriture sur wclk, lecture sur rclk)
// =============================================================================
//  2^AW cases de W bits. Méthode classique (C. Cummings, « Simulation and Synthesis Techniques for Asynchronous FIFO
//  Design », SNUG 2002) :
//    - chaque côté a un pointeur binaire de AW+1 bits (le bit de plus distingue « vide » de « pleine ») et sa copie en
//      CODE DE GRAY, enregistrée ;
//    - le pointeur de Gray passe dans l'autre domaine par 2 bascules. En code de Gray, un seul bit change à la fois :
//      si la bascule de synchro prend la valeur pendant qu'elle change, elle lit l'ancienne ou la nouvelle valeur,
//      jamais un mélange ;
//    - « vide » (côté lecture) et « pleine » (côté écriture) sont calculés avec la copie, un peu en retard : la FIFO
//      peut se croire pleine ou vide un peu trop longtemps, jamais l'inverse (pas de perte, pas de case lue deux fois).
//  La lecture est « en avance » (first-word fall-through) : rdata = la case en tête dès que empty = 0 ; rd_en la retire.
//  Les cases sont en LUT (SSRAM) : écrites sur wclk, lues sans horloge ; une case n'est lue qu'après que son pointeur
//  d'écriture a traversé les 2 bascules, donc bien après son écriture.
//  Les deux resets doivent être appliqués ENSEMBLE (même source) ; leur relâchement peut se faire à des instants différents.
module im1gfx_afifo #(
    parameter W  = 33,
    parameter AW = 4
) (
    // ---- côté écriture ----
    input  wire          wclk,
    input  wire          wrst_n,
    input  wire          wr_en,           // ignoré si full = 1
    input  wire [W-1:0]  wdata,
    output reg           full,
    // ---- côté lecture ----
    input  wire          rclk,
    input  wire          rrst_n,
    input  wire          rd_en,           // ignoré si empty = 1
    output wire [W-1:0]  rdata,
    output reg           empty
);
    reg [W-1:0] mem [0:(1<<AW)-1];
    reg  [AW:0] wbin, wgray;              // pointeur d'écriture (binaire, Gray) : domaine wclk
    reg  [AW:0] rbin, rgray;              // pointeur de lecture (binaire, Gray) : domaine rclk

    // ---- côté écriture ----
    reg  [AW:0] rg_w1, rg_w2;             // pointeur de lecture (Gray) recopié dans le domaine d'écriture
    wire [AW:0] wbin_n  = wbin + {{AW{1'b0}}, (wr_en & ~full)};
    wire [AW:0] wgray_n = (wbin_n >> 1) ^ wbin_n;
    always @(posedge wclk) if (wr_en && !full) mem[wbin[AW-1:0]] <= wdata;
    always @(posedge wclk or negedge wrst_n)
        if (!wrst_n) begin
            wbin <= {(AW+1){1'b0}}; wgray <= {(AW+1){1'b0}}; full <= 1'b0;
            rg_w1 <= {(AW+1){1'b0}}; rg_w2 <= {(AW+1){1'b0}};
        end else begin
            rg_w1 <= rgray; rg_w2 <= rg_w1;
            wbin  <= wbin_n; wgray <= wgray_n;
            // pleine : les deux pointeurs ont fait un tour d'écart (en Gray : les 2 bits de poids fort inversés)
            full  <= (wgray_n == {~rg_w2[AW:AW-1], rg_w2[AW-2:0]});
        end

    // ---- côté lecture ----
    reg  [AW:0] wg_r1, wg_r2;             // pointeur d'écriture (Gray) recopié dans le domaine de lecture
    wire [AW:0] rbin_n  = rbin + {{AW{1'b0}}, (rd_en & ~empty)};
    wire [AW:0] rgray_n = (rbin_n >> 1) ^ rbin_n;
    assign rdata = mem[rbin[AW-1:0]];
    always @(posedge rclk or negedge rrst_n)
        if (!rrst_n) begin
            rbin <= {(AW+1){1'b0}}; rgray <= {(AW+1){1'b0}}; empty <= 1'b1;
            wg_r1 <= {(AW+1){1'b0}}; wg_r2 <= {(AW+1){1'b0}};
        end else begin
            wg_r1 <= wgray; wg_r2 <= wg_r1;
            rbin  <= rbin_n; rgray <= rgray_n;
            empty <= (rgray_n == wg_r2);
        end
endmodule


// =============================================================================
// 4. LED RGB WS2812 de la carte (broche 79) maintenue éteinte
// =============================================================================
//  Copie de im1es_ws_off (es/es_ref.v), sur le quartz local 27 MHz : un bit dure 31 cycles = 1,15 µs,
//  un « 0 » = 10 cycles à 1 (0,37 µs) puis 21 à 0 (0,78 µs), dans le gabarit WS2812/WS2812B.
module im1gfx_ws_off (
    input  wire clk,
    output reg  dout
);
    reg [15:0] idle = 16'd0;
    reg        sending = 1'b0;
    reg [4:0]  sub = 5'd0;
    reg [4:0]  nb = 5'd0;
    initial dout = 1'b0;
    always @(posedge clk)
        if (!sending) begin
            dout <= 1'b0;
            idle <= idle + 16'd1;
            if (idle == 16'hFFFF) begin sending <= 1'b1; sub <= 5'd0; nb <= 5'd0; end
        end else begin
            dout <= (sub < 5'd10);
            if (sub == 5'd30) begin
                sub <= 5'd0;
                if (nb == 5'd23) sending <= 1'b0; else nb <= nb + 5'd1;
            end else sub <= sub + 5'd1;
        end
endmodule


// =============================================================================
// 5. Cœur de la carte graphique (aucune primitive Gowin)
// =============================================================================
//  Trois domaines d'horloge, traités comme ASYNCHRONES entre eux (gfx_ref.sdc) :
//    bus_clk  25,2 MHz  esclave du bus, registres GFX_ID/TEST/CNT/ERR, RDY_N
//    clk_core 74,25 MHz registres de la carte (puis : FIFO de commandes, moteur, SDRAM)
//    clk_pix  74,25 / 25,2 MHz  chien de garde du bus (puis : balayage, couches, TMDS)
//  Passages : bus → cœur par la FIFO asynchrone {lecture?, adresse, donnée} ; réponse d'une lecture cœur → bus par
//  un registre de 16 bits + poignée de main à bascule (toggle) ; bus → pixel : bit d'un compteur libre, 2 bascules.
//
//  Ports : exactement ceux du rapport 16 §12.2, PLUS pll_vid_lock et pll_core_lock (LEDs 1 et 2 du §8.5 : le cœur
//  ne peut pas deviner l'état des PLL, qui sont dans le sommet). Un banc qui ne les relie pas lit « x » sur ces 2 LEDs.
//
//  LED 0 (« quartz vivant ») est comptée sur clk_core (CORE_HZ / 2 cycles par demi-période = 1 Hz exactement) : le
//  cœur n'a pas d'entrée 27 MHz (§12.2), et clk_core vient du quartz par la PLL n°2, donc si la LED clignote, le
//  quartz ET la PLL du cœur tournent. Le compteur n'a pas de reset (valeur initiale) : il clignote même pendant les resets.
module im1gfx_core #(
    parameter VIDEO_720P     = 1,                 // 1 : 1280×720 ; 0 : 640×480 (GFX_STAT[5], DISP_H au reset)
    parameter SIM_PETIT      = 0,                 // bancs : balayage réduit (étape 2)
    parameter CORE_HZ        = 74_250_000,        // fréquence de clk_core (LED 0, LED 5 ; puis délais SDRAM)
    parameter FONT_HEX       = "font_ref.hex",    // police 8×16 (étape 2)
    parameter SDCAL_INIT     = 3'b100,            // GFX_SDCAL au reset : [2] front de capture, [1:0] rd_extra (étape 3)
    parameter SELFTEST_WORDS = 2_097_152          // mots de 32 bits de l'auto-test SDRAM (étape 3)
) (
    // ---- bus (broches, domaine bus_clk) ----
    input  wire        bus_clk,
    input  wire        bus_rst_n,
    input  wire        bus_req,
    input  wire        bus_we,
    input  wire [7:0]  bus_ad_i,
    output wire [7:0]  bus_ad_o,
    output wire        bus_ad_oe,
    output wire        bus_ack,
    output wire        bus_rdy_n,
    // ---- horloges et reset local ----
    input  wire        clk_core,
    input  wire        clk_pix,
    input  wire        rst_loc_n,
    // ---- vidéo (domaine clk_pix) : étape 2 ----
    output wire [9:0]  tmds_r,
    output wire [9:0]  tmds_g,
    output wire [9:0]  tmds_b,
    output wire [23:0] dbg_rgb,           // pixel avant encodage (pour les bancs)
    output wire        dbg_de,
    output wire        dbg_hs,
    output wire        dbg_vs,
    // ---- SDRAM (domaine clk_core ; la puce reçoit ~clk_core, fait par le sommet) : étape 3 ----
    output wire        sd_cke,
    output wire        sd_cs_n,
    output wire        sd_ras_n,
    output wire        sd_cas_n,
    output wire        sd_we_n,
    output wire [10:0] sd_addr,
    output wire [1:0]  sd_ba,
    output wire [3:0]  sd_dqm,
    input  wire [31:0] sd_dq_i,
    output wire [31:0] sd_dq_o,
    output wire        sd_dq_oe,
    // ---- état ----
    output wire [5:0]  leds,              // 1 = LED allumée (inversion dans le sommet)
    // ---- ajout au §12.2 : état des PLL (LEDs 1 et 2) ----
    input  wire        pll_vid_lock,
    input  wire        pll_core_lock
);
    localparam [0:0]  V720   = (VIDEO_720P != 0) ? 1'b1 : 1'b0;
    localparam [2:0]  SDCAL0 = SDCAL_INIT;
    localparam [15:0] DISP_H0 = V720 ? 16'd360 : 16'd480;

    // =========================================================================
    // 5.1 Resets (§4.3)
    // =========================================================================
    //  bus_ok = 0 : RST_N du bus à 0 OU reset local. Chaque domaine a sa copie, relâchée sur sa propre horloge.
    //  Sans carte CPU, RST_N est tiré vers le bas (gfx_ref.cst) : tout ce qui dépend du bus reste en reset.
    wire bus_ok = bus_rst_n & rst_loc_n;
    wire rst_b_n;                         // domaine du bus, reset du bus
    wire rst_c_n;                         // domaine du cœur, reset du bus (registres, FIFO, moteur)
    wire rst_cl_n;                        // domaine du cœur, reset LOCAL (contrôleur SDRAM et auto-test : étape 3)
    wire rst_p_n;                         // domaine pixel, reset du bus (registres d'affichage : étape 2)
    wire rst_pl_n;                        // domaine pixel, reset LOCAL (balayage, TMDS, mire, chien de garde)
    im1gfx_rsync u_rs_b  (.clk(bus_clk),  .arst_n(bus_ok),    .rst_n(rst_b_n));
    im1gfx_rsync u_rs_c  (.clk(clk_core), .arst_n(bus_ok),    .rst_n(rst_c_n));
    im1gfx_rsync u_rs_cl (.clk(clk_core), .arst_n(rst_loc_n), .rst_n(rst_cl_n));
    im1gfx_rsync u_rs_p  (.clk(clk_pix),  .arst_n(bus_ok),    .rst_n(rst_p_n));
    im1gfx_rsync u_rs_pl (.clk(clk_pix),  .arst_n(rst_loc_n), .rst_n(rst_pl_n));

    // =========================================================================
    // 5.2 Domaine du bus : esclave, registres locaux, aiguillage vers la FIFO
    // =========================================================================
    wire        l_wr_valid, l_rd_valid, l_act, l_wr_ready;
    wire [15:0] l_wr_addr, l_wr_data, l_rd_addr, n_ok, n_err;
    reg         l_rd_done;
    reg  [15:0] l_rd_data;
    im1gfx_link u_link (
        .clk(bus_clk), .rst_n(rst_b_n),
        .req_i(bus_req), .we_i(bus_we), .ad_i(bus_ad_i), .ad_o(bus_ad_o), .ad_oe(bus_ad_oe), .ack_o(bus_ack),
        .wr_valid(l_wr_valid), .wr_addr(l_wr_addr), .wr_data(l_wr_data), .wr_ready(l_wr_ready),
        .rd_valid(l_rd_valid), .rd_addr(l_rd_addr), .rd_done(l_rd_done), .rd_data(l_rd_data),
        .n_ok(n_ok), .n_err(n_err), .act(l_act)
    );

    // ---- prête : 16 cycles après la fin du reset (comme la carte E/S) ----
    reg [4:0] rdy_cnt;
    reg       rdy_n_r;
    always @(posedge bus_clk or negedge rst_b_n)
        if (!rst_b_n) begin rdy_cnt <= 5'd0; rdy_n_r <= 1'b1; end
        else if (!rdy_cnt[4]) rdy_cnt <= rdy_cnt + 5'd1;
        else rdy_n_r <= 1'b0;
    assign bus_rdy_n = rdy_n_r;

    // ---- registres du domaine du bus : GFX_ID 0xF0A0, GFX_TEST 0xF0A5, GFX_CNT 0xF0A6, GFX_ERR 0xF0A7 ----
    function is_loc;                      // 1 = registre du domaine du bus (réponse directe, pas de FIFO)
        input [15:0] a;
        is_loc = (a == 16'hF0A0) || (a == 16'hF0A5) || (a == 16'hF0A6) || (a == 16'hF0A7);
    endfunction
    wire w_loc = is_loc(l_wr_addr);
    wire r_loc = is_loc(l_rd_addr);
    reg  [15:0] test_reg;
    reg  [15:0] loc_val;
    always @(*)
        case (l_rd_addr)
            16'hF0A0: loc_val = 16'h6F01;     // GFX_ID
            16'hF0A5: loc_val = test_reg;     // GFX_TEST
            16'hF0A6: loc_val = n_ok;         // GFX_CNT
            16'hF0A7: loc_val = n_err;        // GFX_ERR
            default:  loc_val = 16'h0000;
        endcase

    // ---- aiguillage : une écriture locale est prise tout de suite ; les autres entrent dans la FIFO ----
    //  Une lecture « cœur » entre dans la FIFO DERRIÈRE les écritures déjà reçues : elle voit leurs effets.
    //  Une seule lecture « cœur » à la fois est en route (le maître attend sa réponse) ; r_st la suit :
    //    R_IDLE : rien en route ; R_WAIT : lecture dans la FIFO, on attend la réponse du cœur ;
    //    R_END  : rd_done vient d'être donné (1 cycle pour que l'esclave baisse rd_valid).
    //  r_drop = 1 : l'esclave a abandonné une lecture déjà poussée (le maître a dépassé son délai) ; sa réponse, quand
    //  elle arrive, est jetée, et aucune autre lecture « cœur » ne part avant (elle recevrait la mauvaise réponse).
    //  Les registres locaux restent lisibles pendant ce temps.
    localparam [1:0] R_IDLE = 2'd0, R_WAIT = 2'd1, R_END = 2'd2;
    reg  [1:0]  r_st;
    reg         r_drop;
    wire        bf_full;
    assign      l_wr_ready = w_loc | ~bf_full;
    wire        w_take  = l_wr_valid & l_wr_ready;                          // écriture prise à ce front
    wire        r_push  = (r_st == R_IDLE) & l_rd_valid & ~r_loc & ~bf_full & ~r_drop;  // lecture « cœur » poussée
    wire        bf_push = (w_take & ~w_loc) | r_push;
    wire [32:0] bf_d    = r_push ? {1'b1, l_rd_addr, 16'h0000} : {1'b0, l_wr_addr, l_wr_data};

    // ---- réponse du cœur (toggle) ----
    wire        c_resp_tgl;               // domaine du cœur
    wire [15:0] c_resp_data;              // domaine du cœur, stable tant que la lecture suivante n'est pas partie
    reg  [1:0]  resp_s;                   // 2 bascules de synchro
    reg         resp_seen;                // dernier toggle traité
    wire        resp_new = resp_s[1] ^ resp_seen;
    reg         act_tgl;                  // un paquet reçu (vers la LED 5, domaine du cœur)

    always @(posedge bus_clk or negedge rst_b_n) begin
        if (!rst_b_n) begin
            test_reg <= 16'd0; r_st <= R_IDLE; r_drop <= 1'b0; l_rd_done <= 1'b0; l_rd_data <= 16'd0;
            resp_s <= 2'b00; resp_seen <= 1'b0; act_tgl <= 1'b0;
        end else begin
            l_rd_done <= 1'b0;
            resp_s    <= {resp_s[0], c_resp_tgl};
            if (resp_new) resp_seen <= resp_s[1];                 // chaque réponse est consommée une fois
            if (resp_new && r_drop) r_drop <= 1'b0;               // réponse d'une lecture abandonnée : jetée
            if (l_act) act_tgl <= ~act_tgl;
            if (w_take && l_wr_addr == 16'hF0A5) test_reg <= l_wr_data;   // GFX_TEST (GFX_ID/CNT/ERR : ignorée)
            case (r_st)
                R_IDLE: if (l_rd_valid) begin
                    if (r_loc) begin l_rd_data <= loc_val; l_rd_done <= 1'b1; r_st <= R_END; end
                    else if (r_push) r_st <= R_WAIT;              // poussée dans la FIFO à ce front
                end
                R_WAIT: if (resp_new) begin
                    l_rd_data <= c_resp_data; l_rd_done <= 1'b1; r_st <= R_END;
                end else if (!l_rd_valid) begin                   // abandonnée par l'esclave
                    r_drop <= 1'b1; r_st <= R_IDLE;
                end
                default: r_st <= R_IDLE;                          // R_END
            endcase
        end
    end

    // ---- diviseur libre de bus_clk (chien de garde, domaine pixel) : jamais remis à 0 ----
    reg [2:0] bdiv = 3'd0;
    always @(posedge bus_clk) bdiv <= bdiv + 3'd1;

    // =========================================================================
    // 5.3 Passage bus → cœur : FIFO asynchrone de 16 entrées {lecture?, adresse 16, donnée 16}
    // =========================================================================
    wire        cf_empty;
    wire [32:0] cf_q;
    //  c_take = 1 : le cœur prend l'entrée en tête. Règle (rapport 16 §5.2, §10.1) : le cœur ne doit JAMAIS bloquer ce
    //  consommateur plus de quelques cycles, pour que la FIFO asynchrone ne se remplisse pas et que l'ACK ne soit pas
    //  retenu. Étape 5 : un mot écrit dans GFX_CMD quand la FIFO de commandes est pleine est JETÉ (GFX_LOST + 1,
    //  GFX_STAT[10] = 1), pas retenu. Seule exception prévue : une lecture de la fenêtre 0xE000 (étape 3), qui attend la
    //  SDRAM un temps borné (≈ 1 000 cycles de clk_core, sous le délai de 768 cycles de bus de l'esclave).
    wire        c_take = 1'b1;
    wire        cf_pop = ~cf_empty & c_take;
    im1gfx_afifo #(.W(33), .AW(4)) u_afifo (
        .wclk(bus_clk),  .wrst_n(rst_b_n), .wr_en(bf_push), .wdata(bf_d), .full(bf_full),
        .rclk(clk_core), .rrst_n(rst_c_n), .rd_en(cf_pop),  .rdata(cf_q), .empty(cf_empty)
    );

    // =========================================================================
    // 5.4 Domaine du cœur : décodage des adresses (§5.3) et registres (§6.2)
    // =========================================================================
    reg         c_v;                      // une entrée vient d'être prise (valable 1 cycle)
    reg         c_rd;                     // 1 = lecture
    reg  [15:0] c_a, c_d;
    wire        c_wr = c_v & ~c_rd;
    wire        c_re = c_v &  c_rd;

    // ---- zones d'adresses du §5.3 (les écritures des zones des étapes suivantes sont acceptées et ignorées) ----
    wire z_vram = (c_a[15:12] == 4'h8) & (c_a[11:10] != 2'b11);     // 0x8000-0x8BFF  VRAM miroir (étape 2)
    wire z_attr = (c_a >= 16'h8C00) & (c_a <= 16'h8D7F);            // 0x8C00-0x8D7F  attributs (étape 8)
    wire z_fen  = (c_a >= 16'hA000) & (c_a <= 16'hDFFF);            // 0xA000-0xDFFF  fenêtres SDRAM du CPU (étape 8)
    wire z_gwin = (c_a[15:12] == 4'hE);                             // 0xE000-0xEFFF  fenêtre sur la SDRAM (étape 3)
    wire z_vid  = (c_a[15:3] == 13'h1E02);                          // 0xF010-0xF017  registres vidéo (étape 2)
    wire z_bank = (c_a[15:1] == 15'h7830);                          // 0xF060-0xF061  BANK0, BANK1 (étape 8)
    wire z_reg  = (c_a[15:5] == 11'h785);                           // 0xF0A0-0xF0BF  registres de la carte
    // Impulsions d'écriture préparées pour les étapes suivantes (rien ne les utilise encore : la synthèse les retire)
    wire w_vram = c_wr & z_vram;
    wire w_attr = c_wr & z_attr;
    wire w_fen  = c_wr & z_fen;
    wire w_gwin = c_wr & z_gwin;
    wire w_vid  = c_wr & z_vid;
    wire w_bank = c_wr & z_bank;
    wire w_cmd  = c_wr & z_reg & (c_a[4:0] == 5'h03);               // GFX_CMD (étape 5)

    // ---- registres ----
    reg  [9:0]  gwin_bank;                // GWIN_BANK
    reg  [3:0]  gfx_disp;                 // GFX_DISP
    reg  [5:0]  disp_base_h;              // DISP_BASE_H
    reg  [15:0] disp_base_l;              // DISP_BASE_L (bit 0 toujours 0)
    reg  [15:0] disp_w;                   // DISP_W
    reg  [15:0] disp_h;                   // DISP_H
    reg  [2:0]  sdcal;                    // GFX_SDCAL [2:0] (reset LOCAL : un réglage trouvé survit au reset du système)
    reg         sdcal_go;                 // impulsion : relancer l'auto-test (étape 3)
    reg  [6:0]  leds_reg;                 // GFX_LEDS [6:0]
    reg  [15:0] cerr_cnt;                 // GFX_CERR : commandes inconnues sautées (étape 5), remis à 0 à la lecture
    reg  [15:0] lost_cnt;                 // GFX_LOST : mots de commande perdus, FIFO pleine (étape 5), remis à 0 à la lecture
    reg         lost_flag;                // GFX_STAT[10] : au moins un mot perdu (collant jusqu'à la lecture de GFX_LOST)
    wire        cmd_unknown = 1'b0;       // étape 5 : impulsion « commande inconnue sautée »
    wire        cmd_lost    = 1'b0;       // étape 5 : impulsion « mot de GFX_CMD jeté, FIFO de commandes pleine »
    wire        rd_cerr = c_re & z_reg & (c_a[4:0] == 5'h12);       // lecture de GFX_CERR (0xF0B2)
    wire        rd_lost = c_re & z_reg & (c_a[4:0] == 5'h13);       // lecture de GFX_LOST (0xF0B3)

    // GFX_STAT : [0] carte prête, [5] 720p, [10] mot de commande perdu ; [1]-[4], [6]-[9] : étapes 2 à 8
    wire [15:0] gfx_stat = {5'd0, lost_flag, 4'd0, V720, 4'd0, 1'b1};

    // ---- lecture (combinatoire, prise dans c_resp_data au front suivant) ----
    reg  [15:0] c_rdata;
    always @(*) begin
        c_rdata = 16'h0000;
        if (z_reg)
            case (c_a[4:0])
                5'h01: c_rdata = gfx_stat;                  // GFX_STAT
                5'h08: c_rdata = {6'd0, gwin_bank};         // GWIN_BANK
                5'h09: c_rdata = {12'd0, gfx_disp};         // GFX_DISP
                5'h0A: c_rdata = {10'd0, disp_base_h};      // DISP_BASE_H
                5'h0B: c_rdata = disp_base_l;               // DISP_BASE_L
                5'h0C: c_rdata = disp_w;                    // DISP_W
                5'h0D: c_rdata = disp_h;                    // DISP_H
                5'h0E: c_rdata = {13'd0, sdcal};            // GFX_SDCAL
                5'h0F: c_rdata = {9'd0, leds_reg};          // GFX_LEDS
                5'h12: c_rdata = cerr_cnt;                  // GFX_CERR
                5'h13: c_rdata = lost_cnt;                  // GFX_LOST
                default: c_rdata = 16'h0000;                // GFX_FREE, GFX_VFRAME, GFX_REJ, GFX_PIX, réservés : étapes suivantes
            endcase
    end

    // ---- réponse d'une lecture : donnée d'abord, toggle au cycle suivant (la donnée est stable avant le toggle) ----
    reg  [15:0] resp_data_r;
    reg         resp_go, resp_tgl_r;
    assign c_resp_data = resp_data_r;
    assign c_resp_tgl  = resp_tgl_r;

    always @(posedge clk_core or negedge rst_c_n) begin
        if (!rst_c_n) begin
            c_v <= 1'b0; c_rd <= 1'b0; c_a <= 16'd0; c_d <= 16'd0;
            resp_data_r <= 16'd0; resp_go <= 1'b0; resp_tgl_r <= 1'b0;
            gwin_bank <= 10'd0; gfx_disp <= 4'd0; disp_base_h <= 6'd0; disp_base_l <= 16'd0;
            disp_w <= 16'd640; disp_h <= DISP_H0; leds_reg <= 7'd0;
            cerr_cnt <= 16'd0; lost_cnt <= 16'd0; lost_flag <= 1'b0;
        end else begin
            // prise de l'entrée en tête de la FIFO
            c_v <= cf_pop;
            if (cf_pop) {c_rd, c_a, c_d} <= cf_q;
            // lecture : réponse
            resp_go <= c_re;
            if (c_re) resp_data_r <= c_rdata;
            if (resp_go) resp_tgl_r <= ~resp_tgl_r;
            // compteurs remis à 0 par leur lecture (la valeur d'AVANT est rendue : c_rdata est pris au même front)
            if (rd_cerr) cerr_cnt <= {15'd0, cmd_unknown};
            else if (cmd_unknown) cerr_cnt <= cerr_cnt + 16'd1;
            if (rd_lost) begin lost_cnt <= {15'd0, cmd_lost}; lost_flag <= cmd_lost; end
            else if (cmd_lost) begin lost_cnt <= lost_cnt + 16'd1; lost_flag <= 1'b1; end
            // écriture des registres de la carte
            if (c_wr && z_reg)
                case (c_a[4:0])
                    5'h08: gwin_bank   <= c_d[9:0];
                    5'h09: gfx_disp    <= c_d[3:0];
                    5'h0A: disp_base_h <= c_d[5:0];
                    5'h0B: disp_base_l <= {c_d[15:1], 1'b0};
                    5'h0C: disp_w      <= c_d;
                    5'h0D: disp_h      <= c_d;
                    5'h0F: leds_reg    <= c_d[6:0];
                    default: ;                              // GFX_CMD (étape 5), GFX_SDCAL (plus bas), lecture seule
                endcase
        end
    end

    // ---- GFX_SDCAL : reset LOCAL seulement (§6.2) ; écrire [15] = 1 relancera l'auto-test (étape 3) ----
    always @(posedge clk_core or negedge rst_cl_n)
        if (!rst_cl_n) begin sdcal <= SDCAL0; sdcal_go <= 1'b0; end
        else begin
            sdcal_go <= c_wr & z_reg & (c_a[4:0] == 5'h0E) & c_d[15];
            if (c_wr && z_reg && c_a[4:0] == 5'h0E) sdcal <= c_d[2:0];
        end

    // =========================================================================
    // 5.5 Domaine pixel : chien de garde « bus_clk arrêtée » (§4.3)
    // =========================================================================
    //  bdiv[2] change tous les 4 fronts de bus_clk (159 ns) ; on le recopie dans clk_pix (2 bascules) et on compte les
    //  cycles de clk_pix sans changement. 2^12 cycles sans front (55 µs à 74,25 MHz, 163 µs à 25,2 MHz) → bus_mort = 1.
    //  Au reset local, bus_mort = 1 (« mort tant qu'on ne l'a pas vu battre »).
    reg [2:0]  bw_s;
    reg [12:0] wd_cnt;
    always @(posedge clk_pix or negedge rst_pl_n)
        if (!rst_pl_n) begin bw_s <= 3'b000; wd_cnt <= 13'h1000; end
        else begin
            bw_s <= {bw_s[1:0], bdiv[2]};
            if (bw_s[2] != bw_s[1]) wd_cnt <= 13'd0;
            else if (!wd_cnt[12])   wd_cnt <= wd_cnt + 13'd1;
        end
    wire bus_mort = wd_cnt[12];           // domaine pixel : bus_clk ne bat plus
    wire mire_on  = bus_mort | ~rst_p_n;  // étape 2 : la mire est affichée (bus en reset ou bus_clk arrêtée, §8.3)

    // =========================================================================
    // 5.6 Vidéo (étape 2) et SDRAM (étape 3) : au repos
    // =========================================================================
    assign tmds_r  = 10'd0;
    assign tmds_g  = 10'd0;
    assign tmds_b  = 10'd0;
    assign dbg_rgb = 24'd0;
    assign dbg_de  = 1'b0;
    assign dbg_hs  = 1'b0;
    assign dbg_vs  = 1'b0;
    // SDRAM : commande « INHIBIT » (CS_N = 1), CKE = 1, DQM = 1111 (sorties de la puce coupées), DQ en entrée
    assign sd_cke   = 1'b1;
    assign sd_cs_n  = 1'b1;
    assign sd_ras_n = 1'b1;
    assign sd_cas_n = 1'b1;
    assign sd_we_n  = 1'b1;
    assign sd_addr  = 11'd0;
    assign sd_ba    = 2'd0;
    assign sd_dqm   = 4'hF;
    assign sd_dq_o  = 32'd0;
    assign sd_dq_oe = 1'b0;

    // =========================================================================
    // 5.7 LEDs (§8.5)
    // =========================================================================
    // LED 0 : ≈ 1 Hz sur clk_core (pas de reset : elle clignote même pendant un reset)
    localparam integer HB_DIV = CORE_HZ / 2;
    reg [27:0] hb_cnt = 28'd0;
    reg        hb = 1'b0;
    always @(posedge clk_core)
        if (hb_cnt >= HB_DIV - 1) begin hb_cnt <= 28'd0; hb <= ~hb; end
        else hb_cnt <= hb_cnt + 28'd1;
    // LED 5 : activité ; le toggle act_tgl (domaine du bus) est recopié sur clk_core et allonge l'impulsion à CORE_HZ/20
    // cycles (50 ms)
    localparam integer ACT_LEN = CORE_HZ / 20;
    reg [2:0]  act_s;
    reg [23:0] act_cnt;
    always @(posedge clk_core or negedge rst_c_n)
        if (!rst_c_n) begin act_s <= 3'b000; act_cnt <= 24'd0; end
        else begin
            act_s <= {act_s[1:0], act_tgl};
            if (act_s[2] != act_s[1]) act_cnt <= ACT_LEN;
            else if (act_cnt != 24'd0) act_cnt <= act_cnt - 24'd1;
        end
    // LED 4 : bus actif = bus_clk bat (chien de garde) ET RST_N = 1
    wire bus_actif = ~bus_mort & bus_rst_n;
    wire sd_ok     = 1'b0;                // LED 3 : auto-test SDRAM réussi (étape 3)
    wire [5:0] etat = {act_cnt != 24'd0, bus_actif, sd_ok, pll_core_lock, pll_vid_lock, hb};
    // GFX_LEDS[6] = 1 : prise de main par le programme
    assign leds = leds_reg[6] ? leds_reg[5:0] : etat;
endmodule


// =============================================================================
// 6. Sommet pour la Tang Nano 20K de la carte graphique (brochage : gfx_ref.cst)
// =============================================================================
//  Horloges (rapport 16 §4.2) :
//    27 MHz → rPLL n°2 → clk_core 74,25 MHz : 27 × 11 / 4 (IDIV_SEL = 3, FBDIV_SEL = 10, ODIV_SEL = 8 :
//             PFD 6,75 MHz, VCO 594 MHz) ; f_out = 27 × (FBDIV_SEL+1) / (IDIV_SEL+1) ; VCO = f_out × ODIV_SEL
//    ÉTAPE 1 : la rPLL vidéo (n°1) et le CLKDIV ne sont pas encore là : clk_pix = clk27 provisoirement, et les
//    sorties TMDS ne sont pas câblées (étape 2).
//  Reset local : PLL verrouillées ET S1 de CETTE carte relâché (S1 actif à l'état haut, broche 88).
//  S1 remet aussi la PLL à 0 (entrée RESET, §4.3) ; le verrouillage, lui, ne la remet pas à 0 (sinon elle ne
//  pourrait jamais se verrouiller).
//  La puce SDRAM reçoit ~clk_core (décision D7 du rapport 08).
module im1gfx_top #(
    parameter VIDEO_720P = 1              // 1 : 1280×720 ; 0 : 640×480 (deux bitstreams)
) (
    input  wire        clk27,             // quartz 27 MHz de CETTE carte (broche 4)
    input  wire        s1,                // bouton S1 = reset local (actif à l'état haut, broche 88)
    output wire [5:0]  led_n,             // LEDs actives à l'état bas (broches 15-20)
    output wire        ws2812,            // LED RGB : maintenue éteinte (broche 79)
    // ---- bus (rapport 15 §5.3 ; rapport 16 §5) ----
    input  wire        bus_clk,           // broche 77 (GCLKT_1) : horloge du bus
    input  wire        bus_rst_n,         // broche 73
    input  wire        bus_we,            // broche 74
    inout  wire [7:0]  bus_ad,            // broches 75, 27, 28, 25, 26, 29, 30, 31
    input  wire        bus_req,           // broche 80 (← REQ_GFX = 72 de la carte CPU)
    output wire        bus_ack,           // broche 86 (→ ACK_GFX = 71 de la carte CPU)
    output wire        bus_rdy_n,         // broche 48 (→ RDY_N_GFX = 41 de la carte CPU)
    // ---- HDMI (étape 2 : non câblées à l'étape 1) ----
    output wire        tmds_clk_p, tmds_clk_n,
    output wire [2:0]  tmds_d_p, tmds_d_n,
    // ---- SDRAM intégrée à la puce : noms RÉSERVÉS par Gowin (ni .cst ni renommage), rapport 08 §3.1 ----
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm,
    inout  wire [31:0] IO_sdram_dq
);
    // ---------------- rPLL n°2 : clk_core 74,25 MHz ----------------
    wire clk_core, lock_core;
    rPLL pll_core (
        .CLKOUT(clk_core), .LOCK(lock_core), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(s1), .RESET_P(1'b0), .CLKIN(clk27), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    defparam pll_core.FCLKIN = "27";
    defparam pll_core.DYN_IDIV_SEL = "false";
    defparam pll_core.IDIV_SEL = 3;       // ÷4 : 27/4 = 6,75 MHz (PFD)
    defparam pll_core.DYN_FBDIV_SEL = "false";
    defparam pll_core.FBDIV_SEL = 10;     // ×11 : 74,25 MHz en sortie
    defparam pll_core.DYN_ODIV_SEL = "false";
    defparam pll_core.ODIV_SEL = 8;       // VCO = 74,25 × 8 = 594 MHz
    defparam pll_core.PSDA_SEL = "0000";
    defparam pll_core.DYN_DA_EN = "true";
    defparam pll_core.DUTYDA_SEL = "1000";
    defparam pll_core.CLKOUT_FT_DIR = 1'b1;
    defparam pll_core.CLKOUTP_FT_DIR = 1'b1;
    defparam pll_core.CLKOUT_DLY_STEP = 0;
    defparam pll_core.CLKOUTP_DLY_STEP = 0;
    defparam pll_core.CLKFB_SEL = "internal";
    defparam pll_core.CLKOUT_BYPASS = "false";
    defparam pll_core.CLKOUTP_BYPASS = "false";
    defparam pll_core.CLKOUTD_BYPASS = "false";
    defparam pll_core.DYN_SDIV_SEL = 2;
    defparam pll_core.CLKOUTD_SRC = "CLKOUT";
    defparam pll_core.CLKOUTD3_SRC = "CLKOUT";
    defparam pll_core.DEVICE = "GW2AR-18C";

    // ---------------- vidéo : PROVISOIRE (étape 1) ----------------
    // Étape 2 : rPLL n°1 (371,25 / 126 MHz) + CLKDIV ÷5 → clk_pix ; lock_vid = son LOCK.
    wire clk_pix  = clk27;
    wire lock_vid = 1'b1;

    // ---------------- reset local ----------------
    wire rst_loc_n = lock_vid & lock_core & ~s1;

    // ---------------- cœur ----------------
    wire [5:0]  leds;
    wire [7:0]  ad_o;
    wire        ad_oe;
    wire [9:0]  q_r, q_g, q_b;
    wire [31:0] sdr_dq_i, sdr_dq_o;
    wire        sdr_dq_oe;
    im1gfx_core #(.VIDEO_720P(VIDEO_720P)) u_core (
        .bus_clk(bus_clk), .bus_rst_n(bus_rst_n), .bus_req(bus_req), .bus_we(bus_we),
        .bus_ad_i(bus_ad), .bus_ad_o(ad_o), .bus_ad_oe(ad_oe), .bus_ack(bus_ack), .bus_rdy_n(bus_rdy_n),
        .clk_core(clk_core), .clk_pix(clk_pix), .rst_loc_n(rst_loc_n),
        .tmds_r(q_r), .tmds_g(q_g), .tmds_b(q_b),
        .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
        .sd_cke(O_sdram_cke), .sd_cs_n(O_sdram_cs_n), .sd_ras_n(O_sdram_ras_n), .sd_cas_n(O_sdram_cas_n),
        .sd_we_n(O_sdram_wen_n), .sd_addr(O_sdram_addr), .sd_ba(O_sdram_ba), .sd_dqm(O_sdram_dqm),
        .sd_dq_i(sdr_dq_i), .sd_dq_o(sdr_dq_o), .sd_dq_oe(sdr_dq_oe),
        .leds(leds),
        .pll_vid_lock(lock_vid), .pll_core_lock(lock_core)
    );
    assign bus_ad = ad_oe ? ad_o : 8'bz;
    assign led_n  = ~leds;
    im1gfx_ws_off u_ws (.clk(clk27), .dout(ws2812));

    // ---------------- SDRAM : bus de données bidirectionnel et horloge de la puce (inversée, D7) ----------------
    assign IO_sdram_dq = sdr_dq_oe ? sdr_dq_o : 32'bz;
    assign sdr_dq_i    = IO_sdram_dq;
    assign O_sdram_clk = ~clk_core;

`ifdef IM1_SIM
    // Modèle des tirages internes de gfx_ref.cst : sans carte CPU, CLK, RST_N, WE et REQ lisent 0, AD lit 0xFF
    pulldown (bus_clk);
    pulldown (bus_rst_n);
    pulldown (bus_we);
    pulldown (bus_req);
    pullup   (bus_ad[0]); pullup (bus_ad[1]); pullup (bus_ad[2]); pullup (bus_ad[3]);
    pullup   (bus_ad[4]); pullup (bus_ad[5]); pullup (bus_ad[6]); pullup (bus_ad[7]);
`endif
endmodule
