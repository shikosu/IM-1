// =============================================================================
//  IM-1 — CARTE GRAPHIQUE (3e Tang Nano 20K), implémentation de référence
// =============================================================================
//  Rapport 16. Troisième Tang Nano 20K, reliée à la carte CPU par le bus partagé 8 bits du rapport 15 :
//    CLK (25,2 MHz inversé, venu de la carte CPU), RST_N, WE, AD[7:0]  + ses 3 fils à elle : REQ, ACK, RDY_N
//    (sur la carte CPU : REQ_GFX 72, ACK_GFX 71, RDY_N_GFX 41 ; sur cette carte : 80, 86, 48).
//
//  Étape 1 du plan (rapport 16 §14) : la LIAISON et le squelette. Étape 2 : la VIDÉO (voir plus bas et
//  gfx/video_gfx.v). Étape 3 : la SDRAM de la carte (gfx/sdram_gfx.v), son auto-test et la fenêtre 0xE000. Étape 4 :
//  les IMAGES F16 lues dans la SDRAM (lecteur de lignes im1gfx_fetch → tampon de ligne im1gfx_linebuf → balayage).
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
//        0xF0A1  GFX_STAT   L    [0] = 1 (carte prête), [3] échange de DISP_BASE en attente (écrit, pas encore pris : voir
//                                5.4), [4] SDRAM prête (auto-test réussi), [5] = 1 en 720p,
//                                [6] balayage dans le blanking vertical, [8] auto-test fini, [9] erreur d'auto-test,
//                                [10] mot de commande perdu (0 jusqu'à l'étape 5),
//                                [11] AJOUT (étape 4) : une ligne d'image est arrivée en retard (collant, remis à 0 par une
//                                écriture de GFX_DISP) ; les autres bits : étapes 5 à 8 (lus 0)
//        0xF0A4  GFX_VFRAME L    + 1 au début de chaque blanking vertical de la carte graphique
//        0xF0A8  GWIN_BANK  L/É  [9:0]
//        0xF0A9  GFX_DISP   L/É  [3:0] : [1:0] couche (0 hérité, 1 image F16, 2 mire), [2] ×2, [3] texte par-dessus
//        0xF0AA  DISP_BASE_H L/É [5:0]
//        0xF0AB  DISP_BASE_L L/É bit 0 forcé à 0
//        0xF0AC  DISP_W     L/É  640 au reset (le bit 0 est ignoré par l'affichage : largeur paire)
//        0xF0AD  DISP_H     L/É  360 (720p) ou 480 (480p) au reset
//                (GFX_DISP, DISP_BASE, DISP_W, DISP_H sont pris par le balayage au début du blanking vertical)
//        0xF0AE  GFX_SDCAL  L/É  [1:0] rd_extra, [2] front de capture (0 montant, 1 descendant) ; SDCAL_INIT au reset
//                                LOCAL ; écrire avec [15] = 1 relance l'auto-test (avec le nouveau réglage)
//        0xF0AF  GFX_LEDS   L/É  [6] = 1 : les LEDs montrent [5:0] ; 0 : LEDs d'état (§8.5)
//        0xF0B0  GFX_REJ    L    triangles TRI_2D rejetés (D = 0, ou D < 0 avec élimination des faces arrière) + triangles 3D rejetés par le cache (§11.2), remis à 0 à la lecture (étapes 6 et 7)
//        0xF0B2  GFX_CERR   L    commandes inconnues sautées, remis à 0 à la lecture (lu 0 jusqu'à l'étape 5)
//        0xF0B3  GFX_LOST   L    mots de commande perdus, remis à 0 à la lecture (lu 0 jusqu'à l'étape 5)
//        0xF0B4  GFX_CAPS   L    version du moteur : 2 (rapport 18) ; l'ancienne carte rend 0
//      0xF0A3 GFX_CMD : écriture acceptée et ignorée (étape 5). La carte ne retient JAMAIS l'ACK d'une écriture à
//      cause de la FIFO de commandes (§5.2, §10.1) ; si une réponse n'est pas prête 768 cycles de bus après la chute de
//      REQ, l'esclave abandonne et se tait (GFX_ERR + 1).
//    - MIROIR (étape 2, §5.4, §6.1) : VRAM 0x8000-0x8BFF (→ VRAM miroir de 3 072 mots) et registres vidéo
//      0xF010-0xF017 (CURSOR_POS, CURSOR_CTRL, VID_MODE, VID_COLORS, FB_SHOW, PAL_ADDR, PAL_DATA) : écrits seulement
//      (le CPU les lit chez lui), lecture 0x0000.
//    - FENÊTRE 0xE000-0xEFFF (étape 3, §5.3) sur la SDRAM de la carte : mot de 16 bits n° GWIN_BANK × 4 096 + (A − 0xE000)
//      (adresse A16 du §7.1). Une lecture attend la SDRAM (≤ ≈ 550 cycles de clk_core pour UN accès, balayage actif compris, voir 5.7) ; une écriture reçoit
//      son ACK dès qu'elle est dans la FIFO asynchrone et elle est faite ensuite, dans l'ordre.
//    - ÉTAPE 8 (modes graphiques hérités) : attributs de couleur par case 0x8C00-0x8D7F (→ im1gfx_attr, BSRAM), BANK0/BANK1
//      0xF060-0xF061 (registres miroir bank0 / bank1, reset 0 et 1 comme la carte CPU), fenêtres 0xA000-0xDFFF (écriture en
//      SDRAM à A16 = {banque, A[12:0]} SEULEMENT si la banque est FB_BANK0 … +3, par le client 1 comme la fenêtre 0xE000 ;
//      sinon ignorée), GFX_STAT[7] (image 4 bits affichée = demandée). Lectures de ces adresses : 0x0000, SAUF les attributs
//      (étape 11, CPU_VIDEO = 0 : la carte CPU n'a plus de mémoire d'attributs, son CPU les lit ici : le mot écrit, 1 cycle de plus).
//
//  Vidéo (étape 2, §8 ; gfx/video_gfx.v) : 1280×720 (VIDEO_720P = 1) ou 640×480 ; MIRE tant que le bus est en reset ou
//  que bus_clk ne bat plus, ou si GFX_DISP[1:0] = 2 ; TEXTE 80×30 de la carte CPU (GFX_DISP = 0, VID_MODE[0] = 0) ;
//  IMAGE F16 si GFX_DISP[1:0] = 1 (étape 4 : ×1 ou ×2, centrée, noir autour, texte par-dessus si GFX_DISP[3] = 1) ;
//  noir pour les modes des étapes suivantes. Les registres d'affichage sont recopiés vers le balayage au
//  début de chaque blanking vertical (une écriture n'apparaît qu'à l'image suivante).
//
//  LEDs d'état (§8.5, allumée = vrai), quand GFX_LEDS[6] = 0 :
//    [0] clignote à ≈ 1 Hz (compté sur clk_core : voir la remarque dans im1gfx_core)
//    [1] PLL vidéo verrouillée        [2] PLL du cœur verrouillée        [3] auto-test SDRAM réussi
//    [4] bus actif : bus_clk bat et RST_N = 1        [5] activité : un paquet reçu (allongée à ≈ 50 ms)
//
//  Deux resets (§4.3) :
//    - LOCAL  rst_loc_n : PLL non verrouillée ou bouton S1 de CETTE carte ;
//    - du BUS : RST_N = 0 (resynchronisé dans chaque domaine) OU reset local.
//  Chien de garde « bus_clk arrêtée » : plus aucun front de bus_clk depuis 2^12 cycles de clk_pix → bus_mort = 1
//  (mire, LED 4 éteinte).
//
//  Contenu :
//    1. im1gfx_rsync   reset : assertion asynchrone, relâchement synchrone (2 bascules)
//    2. im1gfx_link    esclave du bus (réception des paquets, ACK, réponse)
//    3. im1gfx_afifo   FIFO asynchrone (pointeurs en code de Gray) : passage bus → cœur
//    4. im1gfx_ws_off  maintient éteinte la LED RGB WS2812 (copie de im1es_ws_off)
//    5. im1gfx_core    tout sauf les primitives Gowin (simulable tel quel avec Icarus)
//    6. im1gfx_top     sommet pour la Tang Nano 20K (2 rPLL, CLKDIV, OSER10, TLVDS_OBUF ; brochage : gfx_ref.cst)
//  Autres fichiers : gfx/video_gfx.v (im1gfx_vram, im1gfx_video), gfx/tmds_gfx.v (im1gfx_tmds_encoder, copie
//  GÉNÉRÉE par outils/mk_gfx_copies.py), gfx/sdram_gfx.v (im1gfx_sdram, im1gfx_sdtest), gfx/gfx_top480.v (sommet
//  480p im1gfx_top480).
//
//  Langage : Verilog-2001/2005 écrit à la main. Simulation : iverilog -g2005 -DIM1_SIM gfx/gfx_ref.v gfx/video_gfx.v
//  gfx/tmds_gfx.v gfx/sdram_gfx.v (lancée depuis la racine du dépôt : la police est lue dans font_ref.hex).
//  Synthèse : gfx/build_gfx.tcl (720p) et gfx/build_gfx480.tcl (480p) (gw_sh en ligne de commande, rapport 16 §13.1).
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

// ---- filtre du reset du bus ----
//  Constaté sur les vraies cartes (rapport 16 §28.6) : quand la carte graphique répond xxFF, les fils AD montent presque
//  tous ensemble et le fil RST_N (73), voisin de AD[0] (75), prend un parasite très court. Comme le reset est asynchrone, ce
//  parasite suffisait à remettre la carte à zéro. Ici RST_N est échantillonné par l'horloge LOCALE clk_core (elle bat même
//  si bus_clk est arrêtée) : il doit rester à 0 pendant N cycles de suite pour compter ; un seul échantillon à 1 relâche.
//  Un vrai reset (bouton S1, PLL de la carte CPU) dure des millisecondes. N = 16 : 215 ns à 74,25 MHz, 296 ns à 54 MHz.
module im1gfx_rstfilt #(
    parameter N = 16                      // 2 à 32
) (
    input  wire clk,                      // horloge locale
    input  wire arst_n,                   // reset local (asynchrone)
    input  wire d_n,                      // RST_N du bus, à la broche
    output reg  q_n                       // RST_N filtré : sort d'une bascule, donc sans parasite
);
    reg [1:0] s;                          // 2 bascules de synchronisation
    reg [4:0] n;                          // échantillons à 0 déjà vus de suite
    always @(posedge clk or negedge arst_n)
        if (!arst_n) begin s <= 2'b00; n <= 5'd0; q_n <= 1'b0; end
        else begin
            s <= {s[0], d_n};
            if (s[1])            begin n <= 5'd0; q_n <= 1'b1; end
            else if (n == N - 1) q_n <= 1'b0;
            else                 n <= n + 5'd1;
        end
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
//    clk_core 74,25 MHz registres de la carte, SDRAM (puis : FIFO de commandes, moteur)
//    clk_pix  74,25 / 25,2 MHz  chien de garde du bus, balayage, mire, texte, TMDS (puis : couches)
//  Passages : bus → cœur par la FIFO asynchrone {lecture?, adresse, donnée} ; réponse d'une lecture cœur → bus par
//  un registre de 16 bits + poignée de main à bascule (toggle) ; bus → pixel : bit d'un compteur libre, 2 bascules ;
//  cœur → pixel : VRAM miroir (BSRAM à 2 horloges) et photo des registres d'affichage au début du blanking vertical
//  (poignée de main à bascule dans les deux sens) ; pixel → cœur : GFX_STAT[6] (2 bascules).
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
    parameter CORE_HZ        = 74_250_000,        // fréquence de clk_core (LED 0, LED 5, délais de la SDRAM)
    parameter FONT_HEX       = "font_ref.hex",    // police 8×16 (étape 2)
    parameter SDCAL_INIT     = 3'b100,            // GFX_SDCAL au reset local : [2] front de capture, [1:0] rd_extra
    parameter SELFTEST_WORDS = 2_097_152,         // mots de 32 bits de l'auto-test SDRAM (toute la puce)
    parameter MOT_BURST      = 64,                // moteur 2D : mots de 32 bits au plus par rafale SDRAM (étape 5, §23)
    parameter [8:0] FB_BANK0 = 9'd504             // image 4 bits héritée : banques FB_BANK0 … +3 (A16 0x3F0000-0x3F7FFF, §7.1)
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
    //  RST_N passe d'abord par un filtre (im1gfx_rstfilt) : un parasite de quelques ns ne remet plus la carte à zéro.
    wire bus_rst_f_n;                     // RST_N du bus filtré (0 aussi pendant le reset local)
    im1gfx_rstfilt u_rstf (.clk(clk_core), .arst_n(rst_loc_n), .d_n(bus_rst_n), .q_n(bus_rst_f_n));
    wire bus_ok = bus_rst_f_n & rst_loc_n;
    wire rst_b_n;                         // domaine du bus, reset du bus
    wire rst_c_n;                         // domaine du cœur, reset du bus (registres, FIFO, moteur)
    wire rst_cl_n;                        // domaine du cœur, reset LOCAL (contrôleur SDRAM et auto-test, palette)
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
    //  consommateur longtemps, pour que la FIFO asynchrone ne se remplisse pas et que l'ACK ne soit pas retenu.
    //  Étape 5 : un mot écrit dans GFX_CMD quand la FIFO de commandes est pleine est JETÉ (GFX_LOST + 1,
    //  GFX_STAT[10] = 1), pas retenu. Seule exception : un accès à la fenêtre 0xE000 (5.7), qui attend la SDRAM un
    //  temps borné (≤ ≈ 550 cycles de clk_core ≈ 190 cycles de bus, sous le délai de 768 cycles de bus de l'esclave) ;
    //  les entrées suivantes attendent dans la FIFO (16 places), dans l'ordre.
    wire        c_take;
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
    // Impulsions d'écriture
    wire w_vram = c_wr & z_vram;
    wire w_attr = c_wr & z_attr;
    //  Fenêtres SDRAM de l'image 4 bits (étape 8, §5.3, §5.4) : le CPU ne poste que les écritures dont la banque est une des 4 banques
    //  FB_BANK0 … +3 ; la carte refait le même test avec SES copies de BANK0 / BANK1 (0xA000-0xBFFF : fenêtre 0, 0xC000-0xDFFF :
    //  fenêtre 1) et écrit le mot en SDRAM à A16 = {banque, A[12:0]}, par le client 1 (comme la fenêtre 0xE000).
    reg  [8:0] bank0, bank1;             // 0xF060 BANK0 (0 au reset), 0xF061 BANK1 (1) : banques des fenêtres 0xA000 / 0xC000 (miroir)
    wire [8:0] fen_bank = c_a[14] ? bank1 : bank0;
    wire       fen_ok   = ((fen_bank - FB_BANK0) < 9'd4);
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
    reg         sdcal_go;                 // impulsion : relancer l'auto-test
    reg  [6:0]  leds_reg;                 // GFX_LEDS [6:0]
    reg  [15:0] cerr_cnt;                 // GFX_CERR : commandes inconnues sautées (étape 5), remis à 0 à la lecture
    reg  [15:0] rej_cnt;                  // GFX_REJ : triangles rejetés (étape 6), remis à 0 à la lecture
    reg  [15:0] lost_cnt;                 // GFX_LOST : mots de commande perdus, FIFO pleine (étape 5), remis à 0 à la lecture
    reg         lost_flag;                // GFX_STAT[10] : au moins un mot perdu (collant jusqu'à la lecture de GFX_LOST)
    wire        cmd_unknown;              // impulsion « commande inconnue sautée » (moteur, 5.7b)
    wire        cmd_lost;                 // impulsion « mot de GFX_CMD jeté, FIFO de commandes pleine » (moteur, 5.7b)
    wire        rd_rej  = c_re & z_reg & (c_a[4:0] == 5'h10);       // lecture de GFX_REJ (0xF0B0)
    wire        tri_rej;                  // impulsion « triangle rejeté » (TRI_2D, 5.7c)
    wire        geo_rej;                  // impulsion « triangle 3D rejeté par le cache de la géométrie » (étape 7, moteur)
    wire        rd_pix  = c_re & z_reg & (c_a[4:0] == 5'h11);       // lecture de GFX_PIX (0xF0B1)
    wire        rd_cerr = c_re & z_reg & (c_a[4:0] == 5'h12);       // lecture de GFX_CERR (0xF0B2)
    wire        rd_lost = c_re & z_reg & (c_a[4:0] == 5'h13);       // lecture de GFX_LOST (0xF0B3)

    // ---- registres vidéo hérités (miroir de 0xF010-0xF017, rapport 16 §6.1 ; mêmes bits que la carte CPU) ----
    //  Le CPU les lit chez lui (§5.4) : ici ils ne sont qu'écrits (lecture 0x0000). Valeurs au reset du bus = celles
    //  de la carte CPU (im1_ref.v:2531-2534). 0xF014 (VID_FRAME) est en lecture seule sur la carte CPU : ignoré.
    reg  [11:0] cursor_pos;               // 0xF010 CURSOR_POS
    reg  [1:0]  cursor_ctrl;              // 0xF011 CURSOR_CTRL : [0] visible, [1] clignotant
    reg  [3:0]  vid_mode;                 // 0xF012 VID_MODE : [0] graphique, [1] couleur par case, [2] image 4 bits, [3] palette
    reg  [7:0]  vid_colors;               // 0xF013 VID_COLORS {fond, encre} (modes graphiques : étape 8)
    reg         fb_show;                  // 0xF015 FB_SHOW [0] (étape 8)
    reg  [3:0]  pal_wa;                   // 0xF016 PAL_ADDR ; une écriture de PAL_DATA (0xF017) écrit l'entrée puis + 1
    reg  [191:0] pal;                     // palette programmable : entrée i = bits [12i+11 : 12i], {R, V, B}
    // Comme sur la carte CPU, la palette n'est PAS remise à zéro par le reset du système : elle vaut la palette CGA à
    // la mise sous tension (ici : au reset LOCAL) et garde ensuite ce que le programme y a écrit.
    localparam [191:0] PAL_CGA = {12'hFFF, 12'hFF5, 12'hF5F, 12'hF55, 12'h5FF, 12'h5F5, 12'h55F, 12'h555,
                                  12'hAAA, 12'hA50, 12'hA0A, 12'hA00, 12'h0AA, 12'h0A0, 12'h00A, 12'h000};
    wire        pal_we = w_vid & (c_a[2:0] == 3'd7);

    // ---- photo des registres d'affichage pour le balayage (§4.2) et compteur d'images ----
    //  Au début de chaque blanking vertical, le balayage change vb_tgl ; le cœur le voit (2 bascules), prend une photo
    //  de tous les registres d'affichage (cp_snap), compte l'image (GFX_VFRAME) puis change cp_tgl au cycle suivant :
    //  la photo est stable quand le balayage voit cp_tgl changer, et elle ne bouge plus avant le blanking suivant.
    //  Disposition (CP_W = 222 bits, même ordre que dans im1gfx_video) :
    //    {GFX_DISP[3:0], CURSOR_POS[11:0], CURSOR_CTRL[1:0], VID_MODE[3:0], VID_COLORS[7:0], palette[191:0]}
    wire         vb_tgl;                  // domaine pixel : change au début du blanking vertical
    wire         vblank_p;                // domaine pixel : 1 = blanking vertical
    reg  [2:0]   vb_s;                    // vb_tgl recopié (2 bascules) + valeur précédente
    reg  [1:0]   vbl_s;                   // vblank_p recopié (GFX_STAT[6])
    reg          cp_go, cp_tgl;
    reg  [221:0] cp_snap;                 // photo (pas de reset : elle n'est lue qu'après un changement de cp_tgl)
    wire [43:0]  scan_geo;                // géométrie de l'image (étape 4), calculée par le lecteur de lignes (5.6)
    wire         scan_ok;                 // impulsion : scan_geo est final (4 cycles après vb_new)
    wire         go_tgl_p, done_tgl_c, late_tgl_p;      // dialogue balayage ↔ lecteur de lignes (5.6)
    reg  [2:0]   late_s;                  // late_tgl_p recopié (2 bascules) + valeur précédente
    reg  [15:0]  vframe;                  // GFX_VFRAME : + 1 au début de chaque blanking vertical
    wire         vb_new = vb_s[2] ^ vb_s[1];

    // GFX_STAT : [0] carte prête, [3] échange de DISP_BASE en attente (étape 4), [4] SDRAM prête, [5] 720p, [6] blanking
    // vertical, [7] image 4 bits affichée = demandée (étape 8), [8] auto-test fini, [9] erreur d'auto-test, [10] mot de
    // commande perdu, [11] ligne d'image en retard (étape 4, AJOUT au rapport : voir 5.6)
    wire        st_fini, st_err;          // auto-test (5.7, reset LOCAL)
    wire        st_ok = st_fini & ~st_err;
    wire        swap_wr;                  // moteur : SWAP, écriture atomique de DISP_BASE_H/L
    wire [5:0]  swap_h;
    wire [15:0] swap_l;
    reg         swap_pend;                // DISP_BASE écrit, pas encore pris par le balayage (jusqu'au prochain blanking vertical)
    reg         late_flag;                // une ligne d'image est arrivée en retard (collant jusqu'à l'écriture de GFX_DISP)
    wire        mot_busy, mot_empty;      // moteur occupé (commande en cours ou FIFO non vide), FIFO de commandes vide
    wire [10:0] mot_free;                 // GFX_FREE
    wire [15:0] mot_pix;                  // GFX_PIX
    wire        fb_shown;                 // image 4 bits : image affichée (photo de FB_SHOW au dernier blanking, 5.6b)
    wire [15:0] gfx_stat = {4'd0, late_flag, lost_flag, st_err, st_fini, (fb_shown == fb_show), vbl_s[1], V720, st_ok, swap_pend, mot_empty, mot_busy, 1'b1};

    // ---- lecture (combinatoire, prise dans c_resp_data au front suivant) ----
    reg  [15:0] c_rdata;
    always @(*) begin
        c_rdata = 16'h0000;
        if (z_reg)
            case (c_a[4:0])
                5'h01: c_rdata = gfx_stat;                  // GFX_STAT
                5'h02: c_rdata = {5'd0, mot_free};          // GFX_FREE
                5'h04: c_rdata = vframe;                    // GFX_VFRAME
                5'h08: c_rdata = {6'd0, gwin_bank};         // GWIN_BANK
                5'h09: c_rdata = {12'd0, gfx_disp};         // GFX_DISP
                5'h0A: c_rdata = {10'd0, disp_base_h};      // DISP_BASE_H
                5'h0B: c_rdata = disp_base_l;               // DISP_BASE_L
                5'h0C: c_rdata = disp_w;                    // DISP_W
                5'h0D: c_rdata = disp_h;                    // DISP_H
                5'h0E: c_rdata = {13'd0, sdcal};            // GFX_SDCAL
                5'h0F: c_rdata = {9'd0, leds_reg};          // GFX_LEDS
                5'h10: c_rdata = rej_cnt;                   // GFX_REJ
                5'h11: c_rdata = mot_pix;                   // GFX_PIX
                5'h12: c_rdata = cerr_cnt;                  // GFX_CERR
                5'h13: c_rdata = lost_cnt;                  // GFX_LOST
                5'h14: c_rdata = 16'h0002;                  // GFX_CAPS : version du moteur (0 sur l'ancienne carte ; 2 : commandes du rapport 18)
                default: c_rdata = 16'h0000;                // réservés
            endcase
    end

    // ---- réponse d'une lecture : donnée d'abord, toggle au cycle suivant (la donnée est stable avant le toggle) ----
    //  Lecture de la fenêtre 0xE000 : la réponse part quand le mot arrive de la SDRAM (win_rv, 5.7).
    //  Lecture d'un attribut (0x8C00-0x8D7F, étape 11) : la BSRAM rend le mot 1 cycle après l'adresse (c_a, stable pendant c_re) ;
    //  la réponse part donc un cycle plus tard que celle d'un registre (attr_rv = 1 ce cycle-là, attr_rq = le mot).
    reg         attr_rv;
    wire [15:0] attr_rq;
    wire        win_rv;                   // mot lu par la fenêtre (impulsion)
    wire [15:0] win_q;                    // sa moitié de 16 bits
    reg  [15:0] resp_data_r;
    reg         resp_go, resp_tgl_r;
    assign c_resp_data = resp_data_r;
    assign c_resp_tgl  = resp_tgl_r;

    always @(posedge clk_core or negedge rst_c_n) begin
        if (!rst_c_n) begin
            c_v <= 1'b0; c_rd <= 1'b0; c_a <= 16'd0; c_d <= 16'd0; attr_rv <= 1'b0;
            resp_data_r <= 16'd0; resp_go <= 1'b0; resp_tgl_r <= 1'b0;
            gwin_bank <= 10'd0; gfx_disp <= 4'd0; disp_base_h <= 6'd0; disp_base_l <= 16'd0;
            disp_w <= 16'd640; disp_h <= DISP_H0; leds_reg <= 7'd0;
            cerr_cnt <= 16'd0; rej_cnt <= 16'd0; lost_cnt <= 16'd0; lost_flag <= 1'b0;
            cursor_pos <= 12'd0; cursor_ctrl <= 2'b00; vid_mode <= 4'd0; vid_colors <= 8'h0F; fb_show <= 1'b0;
            pal_wa <= 4'd0; bank0 <= 9'd0; bank1 <= 9'd1;
            vb_s <= 3'b000; vbl_s <= 2'b00; cp_go <= 1'b0; cp_tgl <= 1'b0; vframe <= 16'd0;
            swap_pend <= 1'b0; late_flag <= 1'b0; late_s <= 3'b000;
        end else begin
            // prise de l'entrée en tête de la FIFO
            c_v <= cf_pop;
            if (cf_pop) {c_rd, c_a, c_d} <= cf_q;
            // lecture : réponse (tout de suite, sauf la fenêtre : quand la SDRAM a répondu)
            resp_go <= (c_re & ~z_gwin & ~z_attr) | win_rv | attr_rv;
            if (c_re & ~z_gwin & ~z_attr) resp_data_r <= c_rdata;
            else if (win_rv)              resp_data_r <= win_q;
            else if (attr_rv)             resp_data_r <= attr_rq;
            attr_rv <= c_re & z_attr;
            if (resp_go) resp_tgl_r <= ~resp_tgl_r;
            // compteurs remis à 0 par leur lecture (la valeur d'AVANT est rendue : c_rdata est pris au même front)
            // GFX_REJ : rejets du triangle (tri_rej) + rejets du cache de la géométrie (geo_rej) ; les deux impulsions ne tombent
            // en principe jamais au même cycle, mais on les additionne pour ne perdre aucun compte
            if (rd_rej) rej_cnt <= {15'd0, tri_rej} + {15'd0, geo_rej};
            else rej_cnt <= rej_cnt + {15'd0, tri_rej} + {15'd0, geo_rej};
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
            // SWAP du moteur : DISP_BASE_H et DISP_BASE_L d'un seul coup (comme une écriture directe, mais atomique)
            if (swap_wr) begin disp_base_h <= swap_h; disp_base_l <= swap_l; end
            // BANK0 / BANK1 (miroir, étape 8) : mêmes valeurs au reset que la carte CPU ; les lectures restent locales à la carte CPU
            if (w_bank) begin
                if (c_a[0]) bank1 <= c_d[8:0]; else bank0 <= c_d[8:0];
            end
            // écriture des registres vidéo hérités (miroir)
            if (w_vid)
                case (c_a[2:0])
                    3'd0: cursor_pos  <= c_d[11:0];
                    3'd1: cursor_ctrl <= c_d[1:0];
                    3'd2: vid_mode    <= c_d[3:0];
                    3'd3: vid_colors  <= c_d[7:0];
                    3'd5: fb_show     <= c_d[0];
                    3'd6: pal_wa      <= c_d[3:0];
                    3'd7: pal_wa      <= pal_wa + 4'd1;     // l'entrée est écrite plus bas (pal_we)
                    default: ;                              // 0xF014 VID_FRAME : lecture seule sur la carte CPU
                endcase
            // blanking vertical : compteur d'images, puis signal « photo prête » au cycle suivant
            vb_s  <= {vb_s[1:0], vb_tgl};
            vbl_s <= {vbl_s[0], vblank_p};
            cp_go <= scan_ok;                                      // 4 cycles après vb_new : la géométrie de l'image est prête
            if (vb_new) vframe <= vframe + 16'd1;
            if (cp_go)  cp_tgl <= ~cp_tgl;
            // GFX_STAT[3] : une écriture de DISP_BASE_H/L attend le prochain blanking vertical (la photo prise à vb_new ne
            // contient pas encore une écriture faite à ce même front : l'écriture gagne)
            if ((c_wr && z_reg && (c_a[4:0] == 5'h0A || c_a[4:0] == 5'h0B)) || swap_wr) swap_pend <= 1'b1;
            else if (vb_new) swap_pend <= 1'b0;
            // GFX_STAT[11] : ligne d'image en retard (late_tgl du balayage, 2 bascules) ; remis à 0 par une écriture de GFX_DISP
            late_s <= {late_s[1:0], late_tgl_p};
            if (late_s[2] ^ late_s[1]) late_flag <= 1'b1;
            else if (c_wr && z_reg && c_a[4:0] == 5'h09) late_flag <= 1'b0;
        end
    end

    // ---- photo des registres d'affichage (pas de reset) ----
    always @(posedge clk_core)
        if (vb_new) cp_snap <= {gfx_disp, cursor_pos, cursor_ctrl, vid_mode, vid_colors, pal};

    // ---- palette : reset LOCAL (palette CGA), comme la palette de la carte CPU qui n'a pas de reset ----
    integer pi;
    always @(posedge clk_core or negedge rst_cl_n)
        if (!rst_cl_n) pal <= PAL_CGA;
        else
            for (pi = 0; pi < 16; pi = pi + 1)
                if (pal_we && pal_wa == pi) pal[pi*12 +: 12] <= c_d[11:0];

    // ---- GFX_SDCAL : reset LOCAL seulement (§6.2) ; écrire [15] = 1 relance l'auto-test (sdcal_go, 5.7) ----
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
    wire mire_on  = bus_mort | ~rst_p_n;  // la mire est affichée : bus en reset ou bus_clk arrêtée (§4.3, §8.3)

    // =========================================================================
    // 5.6 Vidéo (étape 2) : VRAM miroir + balayage (gfx/video_gfx.v)
    // =========================================================================
    //  VRAM miroir : écrite par le cœur (0x8000-0x8BFF → mots 0 … 3 071), lue par le balayage.
    wire [11:0] vid_vram_addr;
    wire [15:0] vid_vram_q;
    im1gfx_vram u_vram (
        .wclk(clk_core), .we(w_vram), .waddr(c_a[11:0]), .wdata(c_d),
        .rclk(clk_pix),  .raddr(vid_vram_addr), .q(vid_vram_q)
    );
    //  Image F16 (étape 4, §8.2) : lecteur de lignes (client 0 de la SDRAM, 5.7) → tampon de ligne (3 BSRAM, 2 horloges) →
    //  balayage. Le lecteur prend sa propre photo des registres au même instant que la photo des registres d'affichage
    //  (vb_new) et calcule la géométrie de l'image (centrage, ×1 / ×2, coupure) qu'il joint à la photo (cp_data[265:222]) ;
    //  la poignée de main de la photo (cp_go) attend que cette géométrie soit prête (scan_ok : 4 cycles après vb_new).
    //  Le balayage lui répond par go_tgl (« lis la ligne suivante ») et lui dit combien de lignes sont arrivées (done_tgl).
    //  Débit et latence : rapport 16 §23 (en-tête de im1gfx_fetch).
    localparam integer H_ACT_G = SIM_PETIT ? 160 : V720 ? 1280 : 640;     // mêmes valeurs que dans im1gfx_video
    localparam integer H_TOT_G = SIM_PETIT ? 200 : V720 ? 1650 : 800;
    localparam integer V_ACT_G = SIM_PETIT ? 90  : V720 ? 720  : 480;
    localparam integer V_TOT_G = SIM_PETIT ? 100 : V720 ? 750  : 525;
    wire        lb_wr_we, lb_wr_buf;
    wire [9:0]  lb_wr_idx;
    wire [31:0] lb_wr_data;
    wire        lb_rd_buf;
    wire [10:0] lb_rd_idx;
    wire [15:0] lb_rd_q;
    im1gfx_linebuf u_lbuf (
        .wclk(clk_core), .we(lb_wr_we), .wbuf(lb_wr_buf), .widx(lb_wr_idx), .wdata(lb_wr_data),
        .rclk(clk_pix),  .rbuf(lb_rd_buf), .ridx(lb_rd_idx), .q(lb_rd_q)
    );
    //  Modes graphiques hérités (étape 8, §8.2) : attributs de couleur par case miroir (0x8C00-0x8D7F, écrits par le cœur, lus par le
    //  balayage) et tampon de ligne de l'image 4 bits (rempli par im1gfx_fetch4, 5.7).
    wire [8:0]  vid_attr_addr;
    wire [15:0] vid_attr_q;
    im1gfx_attr u_attr (
        .wclk(clk_core), .we(w_attr), .waddr(c_a[8:0]), .wdata(c_d), .wq(attr_rq),
        .rclk(clk_pix),  .raddr(vid_attr_addr), .q(vid_attr_q)
    );
    wire        l4_we, l4_buf;
    wire [4:0]  l4_widx;
    wire [31:0] l4_wdata;
    wire [5:0]  vid_ext_addr;
    wire [31:0] vid_ext_q;
    im1gfx_lb4 u_lb4 (
        .wclk(clk_core), .we(l4_we), .wbuf(l4_buf), .widx(l4_widx), .wdata(l4_wdata),
        .rclk(clk_pix),  .raddr(vid_ext_addr), .q(vid_ext_q)
    );
    wire        go4_tgl_p, done4_tgl_c;
    //  Balayage, mire, texte, image, TMDS : reset LOCAL (rst_pl_n) ; registres d'affichage : reset du bus (rst_p_n).
    im1gfx_video #(.VIDEO_720P(VIDEO_720P), .SIM_PETIT(SIM_PETIT), .FONT_HEX(FONT_HEX)) u_video (
        .clk(clk_pix), .rst_n(rst_pl_n), .rst_bus_n(rst_p_n), .mire_force(mire_on),
        .cp_data({scan_geo, cp_snap}), .cp_tgl(cp_tgl), .vb_tgl(vb_tgl), .vblank(vblank_p),
        .vram_addr(vid_vram_addr), .vram_q(vid_vram_q),
        .attr_addr(vid_attr_addr), .attr_q(vid_attr_q), .ext_addr(vid_ext_addr), .ext_q(vid_ext_q),
        .go4_tgl(go4_tgl_p), .done4_tgl(done4_tgl_c),
        .lb_buf(lb_rd_buf), .lb_idx(lb_rd_idx), .lb_q(lb_rd_q),
        .go_tgl(go_tgl_p), .done_tgl(done_tgl_c), .late_tgl(late_tgl_p),
        .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b),
        .dbg_rgb(dbg_rgb), .dbg_de(dbg_de), .dbg_hs(dbg_hs), .dbg_vs(dbg_vs)
    );

    // =========================================================================
    // 5.7 SDRAM (étape 3, §9) : contrôleur en rafales, fenêtre 0xE000, auto-test (gfx/sdram_gfx.v)
    // =========================================================================
    //  Reset LOCAL (rst_cl_n) : un reset du système ne vide pas la SDRAM, le rafraîchissement continue, le résultat de
    //  l'auto-test et GFX_SDCAL restent. Clients, par priorité : 0 balayage (étape 4), 1 fenêtre du CPU, 2 moteur
    //  (étape 5), 3 auto-test. Interface des clients : en-tête de gfx/sdram_gfx.v.
    wire        sd_init;
    wire [3:0]  sd_ack, sd_wreq, sd_rv;
    wire [31:0] sd_rdata;

    // ---- client 0 : balayage (étape 4) : lecteur de lignes de l'image (im1gfx_fetch, reset du bus) ----
    //  Le plus prioritaire (§9). Une ligne de l'image est lue UNE fois, en rafales de ≤ 256 mots dans une page.
    //  ÉTAPE 8 : le même client 0 sert aussi l'image 4 bits héritée (im1gfx_fetch4) ; les deux couches ne sont jamais affichées
    //  ensemble, et un lecteur ne lance pas de ligne tant que l'autre en lit une (hold / bsy / tk) : jamais deux lignes en même
    //  temps, les mots reçus ne se mélangent pas.
    wire        f16_req, f4_req, f16_bsy, f4_bsy, f4_tk;
    wire [20:0] f16_addr, f4_addr;
    wire [8:0]  f16_len, f4_len;
    wire        bal_req  = f16_req | f4_req;
    wire [20:0] bal_addr = f4_bsy ? f4_addr : f16_addr;
    wire [8:0]  bal_len  = f4_bsy ? f4_len  : f16_len;
    im1gfx_fetch #(.H_ACT(H_ACT_G), .H_TOT(H_TOT_G), .V_ACT(V_ACT_G), .V_TOT(V_TOT_G)) u_fetch (
        .clk(clk_core), .rst_n(rst_c_n),
        .r_disp(gfx_disp), .r_base_h(disp_base_h), .r_base_l(disp_base_l), .r_w(disp_w), .r_h(disp_h),
        .snap(vb_new), .geo(scan_geo), .geo_ok(scan_ok),
        .go_tgl(go_tgl_p), .done_tgl(done_tgl_c), .hold(f4_bsy | f4_tk), .bsy(f16_bsy),
        .req(f16_req), .addr(f16_addr), .len(f16_len), .ack(sd_ack[0]), .rvalid(sd_rv[0]), .rdata(sd_rdata),
        .lb_we(lb_wr_we), .lb_buf(lb_wr_buf), .lb_idx(lb_wr_idx), .lb_data(lb_wr_data)
    );
    im1gfx_fetch4 #(.FB_BANK0(FB_BANK0)) u_fetch4 (
        .clk(clk_core), .rst_n(rst_c_n),
        .snap(vb_new), .r_act((gfx_disp[1:0] == 2'd0) & vid_mode[0] & vid_mode[2]), .r_show(fb_show), .show_l(fb_shown),
        .go_tgl(go4_tgl_p), .done_tgl(done4_tgl_c), .hold(f16_bsy), .bsy(f4_bsy), .tk(f4_tk),
        .req(f4_req), .addr(f4_addr), .len(f4_len), .ack(sd_ack[0]), .rvalid(sd_rv[0]), .rdata(sd_rdata),
        .lb_we(l4_we), .lb_buf(l4_buf), .lb_idx(l4_widx), .lb_data(l4_wdata)
    );
    // ---- client 2 : FIFO de commandes + moteur 2D (étape 5, gfx/moteur_gfx.v, reset du bus) ----
    //  GFX_CMD (0xF0A3) pousse un mot dans la FIFO de 1 024 mots ; le moteur est le client 2 de l'arbitre. Longueur d'une rafale
    //  du moteur : BURST_MAX mots de 32 bits (borne la latence de la fenêtre du CPU, rapport 16 §23).
    wire        mot_req, mot_we;
    wire [20:0] mot_addr;
    wire [8:0]  mot_len;
    wire [31:0] mot_wdata;
    wire [1:0]  mot_wmask;
    wire [15:0] mot_state, mot_key;       // mot d'état (SET_STATE) et KEY
    // ---- TRI_2D (étape 6, gfx/tri_gfx.v) : l'interpréteur lui passe les 12 mots, puis lui laisse le client n°2 de l'arbitre ----
    wire        tri_busy;                 // 1 pendant un TRI_2D : le triangle pilote le client n°2 (sélection par tri_busy)
    wire        tri_go, tw_we;
    wire        tri_rdy;                  // le triangle suivant peut être préparé (V-6)
    wire [4:0]  tw_i;
    wire        tri_tx, lt_start, lt_pd, lt_v, lt_l;      // TRI_TEX / LOAD_TEX (étape 9b)
    wire [1:0]  tx_wl, tx_hl;
    wire [3:0]  tx_sl;
    wire [15:0] tw_d;
    wire [21:0] o_tb, o_zb;
    wire [15:0] o_tw, o_th;
    wire [1:0]  tri_pix;
    wire        tri_req, tri_we;
    wire [20:0] tri_addr;
    wire [8:0]  tri_len;
    wire [31:0] tri_wdata;
    wire [1:0]  tri_wmask;
    im1gfx_moteur #(.BURST_MAX(MOT_BURST), .FONT_HEX(FONT_HEX)) u_moteur (
        .clk(clk_core), .rst_n(rst_c_n),
        .cmd_we(w_cmd), .cmd_d(c_d), .cmd_lost(cmd_lost), .cmd_unknown(cmd_unknown),
        .free(mot_free), .busy(mot_busy), .empty(mot_empty), .rd_pix(rd_pix), .pix_cnt(mot_pix),
        .st_state(mot_state), .st_key(mot_key),
        .o_tb(o_tb), .o_zb(o_zb), .o_tw(o_tw), .o_th(o_th),
        .tw_we(tw_we), .tw_i(tw_i), .tw_d(tw_d), .tri_tx(tri_tx), .tri_go(tri_go), .tri_busy(tri_busy), .tri_rdy(tri_rdy), .geo_rej(geo_rej), .pix_add(tri_pix),
        .tx_wl(tx_wl), .tx_hl(tx_hl), .tx_sl(tx_sl), .lt_start(lt_start), .lt_pd(lt_pd), .lt_v(lt_v), .lt_l(lt_l),
        .swap_wr(swap_wr), .swap_h(swap_h), .swap_l(swap_l), .swap_pend(swap_pend), .vb_new(vb_new),
        .req(mot_req), .we(mot_we), .addr(mot_addr), .len(mot_len), .ack(sd_ack[2] & ~tri_busy), .wreq(sd_wreq[2] & ~tri_busy),
        .wdata(mot_wdata), .wmask(mot_wmask), .rvalid(sd_rv[2] & ~tri_busy), .rdata(sd_rdata)
    );
    im1gfx_tri #(.BURST_MAX(MOT_BURST)) u_tri (
        .clk(clk_core), .rst_n(rst_c_n),
        .tw_we(tw_we), .tw_i(tw_i), .tw_d(tw_d), .tx(tri_tx), .go(tri_go), .rdy(tri_rdy), .busy(tri_busy),
        .st(mot_state), .tb(o_tb), .zb(o_zb), .tW(o_tw), .tH(o_th),
        .tx_wl(tx_wl), .tx_hl(tx_hl), .tx_sl(tx_sl), .lt_start(lt_start), .lt_pd(lt_pd), .lt_v(lt_v), .lt_l(lt_l),
        .rej(tri_rej), .pix_add(tri_pix),
        .req(tri_req), .we(tri_we), .addr(tri_addr), .len(tri_len), .ack(sd_ack[2]), .wreq_in(sd_wreq[2]),
        .wdata(tri_wdata), .wmask(tri_wmask), .rvalid_in(sd_rv[2]), .rdata(sd_rdata)
    );

    // ---- client 1 : fenêtre 0xE000-0xEFFF (reset du bus) ----
    //  Mot de 16 bits A16 = {GWIN_BANK, A[11:0]} → mot de 32 bits A16 >> 1 = {GWIN_BANK, A[11:1]}, moitié A[0]
    //  (0 = bits 15-0). Un accès à la fois : pendant qu'il attend la SDRAM, le cœur ne prend plus rien dans la FIFO
    //  asynchrone (c_take = 0), donc les accès restent dans l'ordre (une lecture voit les écritures d'avant).
    //  Écriture : la donnée est recopiée dans les deux moitiés, le masque garde l'autre moitié (DQM).
    reg         win_req, win_we, win_busy, win_h;
    wire        w_fen_c = c_v & ~c_rd & z_fen & fen_ok;       // écriture miroir d'une fenêtre de l'image 4 bits (étape 8)
    reg  [20:0] win_a;
    reg  [15:0] win_d;
    reg  [1:0]  win_m;                    // 1 = moitié NON écrite
    assign c_take = ~win_busy & ~(c_v & (z_gwin | w_fen_c));
    assign win_rv = win_busy & ~win_we & sd_rv[1];
    assign win_q  = win_h ? sd_rdata[31:16] : sd_rdata[15:0];
    always @(posedge clk_core or negedge rst_c_n)
        if (!rst_c_n) begin
            win_req <= 1'b0; win_we <= 1'b0; win_busy <= 1'b0; win_h <= 1'b0;
            win_a <= 21'd0; win_d <= 16'd0; win_m <= 2'b11;
        end else begin
            if (c_v && (z_gwin || w_fen_c)) begin
                win_req <= 1'b1; win_busy <= 1'b1; win_we <= ~c_rd;
                win_a <= z_gwin ? {gwin_bank, c_a[11:1]} : {fen_bank, c_a[12:1]}; win_h <= c_a[0];
                win_d <= c_d; win_m <= c_a[0] ? 2'b01 : 2'b10;
            end
            if (sd_ack[1]) win_req <= 1'b0;
            // fini : écriture → son mot est demandé (le contrôleur le prend au cycle suivant, win_d ne change pas
            // avant) ; lecture → le mot est arrivé (réponse partie par win_rv)
            if (win_busy && (win_we ? sd_wreq[1] : sd_rv[1])) win_busy <= 1'b0;
        end

    // ---- client 3 : auto-test (reset LOCAL ; relancé par GFX_SDCAL[15]) ----
    wire        st_req, st_we;
    wire [20:0] st_addr;
    wire [8:0]  st_len;
    wire [31:0] st_wdata;
    im1gfx_sdtest #(.WORDS(SELFTEST_WORDS)) u_sdtest (
        .clk(clk_core), .rst_n(rst_cl_n), .sd_pret(sd_init), .go(sdcal_go),
        .req(st_req), .we(st_we), .addr(st_addr), .len(st_len),
        .ack(sd_ack[3]), .wreq(sd_wreq[3]), .wdata(st_wdata), .rvalid(sd_rv[3]), .rdata(sd_rdata),
        .fini(st_fini), .erreur(st_err)
    );

    // ---- contrôleur ----
    im1gfx_sdram #(.CLK_HZ(CORE_HZ)) u_sdram (
        .clk(clk_core), .rst_n(rst_cl_n), .cal(sdcal), .init_done(sd_init),
        .c_req  ({st_req,   tri_busy ? tri_req   : mot_req,   win_req,         bal_req}),
        .c_we   ({st_we,    tri_busy ? tri_we    : mot_we,    win_we,          1'b0}),
        .c_addr ({st_addr,  tri_busy ? tri_addr  : mot_addr,  win_a,           bal_addr}),
        .c_len  ({st_len,   tri_busy ? tri_len   : mot_len,   9'd1,            bal_len}),
        .c_ack(sd_ack), .c_wreq(sd_wreq),
        .c_wdata({st_wdata, tri_busy ? tri_wdata : mot_wdata, {win_d, win_d},  32'd0}),
        .c_wmask({2'b00,    tri_busy ? tri_wmask : mot_wmask, win_m,           2'b00}),
        .c_rvalid(sd_rv), .c_rdata(sd_rdata),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm), .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe)
    );

    // =========================================================================
    // 5.8 LEDs (§8.5)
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
    wire bus_actif = ~bus_mort & bus_rst_f_n;
    wire [5:0] etat = {act_cnt != 24'd0, bus_actif, st_ok, pll_core_lock, pll_vid_lock, hb};   // LED 3 : auto-test réussi
    // GFX_LEDS[6] = 1 : prise de main par le programme
    assign leds = leds_reg[6] ? leds_reg[5:0] : etat;
endmodule


// =============================================================================
// 6. Sommet pour la Tang Nano 20K de la carte graphique (brochage : gfx_ref.cst)
// =============================================================================
//  Horloges (rapport 16 §4.2) ; f_out = 27 × (FBDIV_SEL+1) / (IDIV_SEL+1), VCO = f_out × ODIV_SEL :
//    27 MHz → rPLL n°1 → clk_ser : 720p 27 × 55 / 4 = 371,25 MHz (IDIV_SEL = 3, FBDIV_SEL = 54, ODIV_SEL = 2 :
//             PFD 6,75 MHz, VCO 742,5 MHz) ; 480p 27 × 14 / 3 = 126 MHz (IDIV_SEL = 2, FBDIV_SEL = 13, ODIV_SEL = 8 :
//             PFD 9 MHz, VCO 1 008 MHz) → CLKDIV ÷5 → clk_pix 74,25 / 25,2 MHz
//    27 MHz → rPLL n°2 → clk_core 74,25 MHz : 27 × 11 / 4 (IDIV_SEL = 3, FBDIV_SEL = 10, ODIV_SEL = 8 :
//             PFD 6,75 MHz, VCO 594 MHz) ; repli CORE_HZ = 54 000 000 : 27 × 2 (IDIV_SEL = 0, FBDIV_SEL = 1,
//             ODIV_SEL = 16 : PFD 27 MHz, VCO 864 MHz). Toute autre valeur de CORE_HZ est refusée (voir plus bas).
//  Sortie HDMI : 4 OSER10 (10 bits par cycle de clk_pix, sur les DEUX fronts de clk_ser) + 4 TLVDS_OBUF, comme la
//  carte CPU (im1_ref.v, im1r_top). Le canal d'horloge envoie 1111100000 à chaque pixel.
//  Reset local : PLL verrouillées ET S1 de CETTE carte relâché (S1 actif à l'état haut, broche 88).
//  S1 remet aussi les PLL à 0 (entrée RESET, §4.3) ; le verrouillage, lui, ne les remet pas à 0 (sinon elles ne
//  pourraient jamais se verrouiller).
//  La puce SDRAM reçoit ~clk_core (décision D7 du rapport 08) ; ses broches sont les noms RÉSERVÉS O_sdram_* /
//  IO_sdram_dq de Gowin (rapport 08 §3.1 : aucune ligne dans le .cst, mêmes noms que im1r_top).
//  Gowin ne sait pas changer un paramètre du sommet : le bitstream 480p utilise le sommet im1gfx_top480
//  (gfx/gfx_top480.v), qui contient ce module avec VIDEO_720P = 0.
module im1gfx_top #(
    parameter VIDEO_720P = 1,             // 1 : 1280×720 ; 0 : 640×480 (deux bitstreams)
    parameter CORE_HZ    = 74_250_000,    // clk_core : 74 250 000 ou 54 000 000 (repli, rapport 16 §4.2)
    parameter SELFTEST_WORDS = 2_097_152, // auto-test : toute la SDRAM (les bancs du sommet en mettent moins)
    // Réglage de capture des lectures au reset local (GFX_SDCAL) : front descendant, rd_extra = 0 (rapport 16 §9). À régler
    // sur la carte avec l'auto-test (GFX_SDCAL[15], exemples/gfx_sdram.asm) puis recopier ici [À VÉRIFIER].
    parameter SDCAL_INIT     = 3'b100,
    // Police 8×16. Gowin cherche le fichier d'un $readmemh à partir du DOSSIER DU SOURCE qui le contient
    // (gfx/video_gfx.v ; vérifié avec gw_sh 1.9.11.03), Icarus à partir du dossier où on le lance (racine du dépôt).
`ifdef IM1_SIM
    parameter FONT_HEX   = "font_ref.hex"
`else
    parameter FONT_HEX   = "../font_ref.hex"
`endif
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
    // ---- HDMI (broches 33-40 : 4 paires différentielles) ----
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
    // ---------------- rPLL n°2 : clk_core 74,25 MHz (repli 54 MHz) ----------------
    localparam integer PC_IDIV  = (CORE_HZ == 54_000_000) ? 0  : 3;
    localparam integer PC_FBDIV = (CORE_HZ == 54_000_000) ? 1  : 10;
    localparam integer PC_ODIV  = (CORE_HZ == 54_000_000) ? 16 : 8;
    // Une autre valeur de CORE_HZ garderait les réglages de 74,25 MHz : les délais SDRAM seraient faux.
`ifdef IM1_SIM
    initial if (CORE_HZ != 74_250_000 && CORE_HZ != 54_000_000)
        $display("ERREUR im1gfx_top : CORE_HZ = %0d n'est pas prévu (74 250 000 ou 54 000 000)", CORE_HZ);
`endif
    wire clk_core, lock_core;
    rPLL pll_core (
        .CLKOUT(clk_core), .LOCK(lock_core), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(s1), .RESET_P(1'b0), .CLKIN(clk27), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    defparam pll_core.FCLKIN = "27";
    defparam pll_core.DYN_IDIV_SEL = "false";
    defparam pll_core.IDIV_SEL = PC_IDIV;   // 74,25 : ÷4 → PFD 6,75 MHz ; 54 : ÷1 → PFD 27 MHz
    defparam pll_core.DYN_FBDIV_SEL = "false";
    defparam pll_core.FBDIV_SEL = PC_FBDIV; // 74,25 : ×11 ; 54 : ×2
    defparam pll_core.DYN_ODIV_SEL = "false";
    defparam pll_core.ODIV_SEL = PC_ODIV;   // VCO = 74,25 × 8 = 594 MHz ; 54 × 16 = 864 MHz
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

    // ---------------- rPLL n°1 : clk_ser (371,25 MHz en 720p, 126 MHz en 480p) ----------------
    localparam integer PV_IDIV  = (VIDEO_720P != 0) ? 3  : 2;
    localparam integer PV_FBDIV = (VIDEO_720P != 0) ? 54 : 13;
    localparam integer PV_ODIV  = (VIDEO_720P != 0) ? 2  : 8;
    wire clk_ser, lock_vid;
    rPLL pll_vid (
        .CLKOUT(clk_ser), .LOCK(lock_vid), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(s1), .RESET_P(1'b0), .CLKIN(clk27), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    defparam pll_vid.FCLKIN = "27";
    defparam pll_vid.DYN_IDIV_SEL = "false";
    defparam pll_vid.IDIV_SEL = PV_IDIV;
    defparam pll_vid.DYN_FBDIV_SEL = "false";
    defparam pll_vid.FBDIV_SEL = PV_FBDIV;
    defparam pll_vid.DYN_ODIV_SEL = "false";
    defparam pll_vid.ODIV_SEL = PV_ODIV;
    defparam pll_vid.PSDA_SEL = "0000";
    defparam pll_vid.DYN_DA_EN = "true";
    defparam pll_vid.DUTYDA_SEL = "1000";
    defparam pll_vid.CLKOUT_FT_DIR = 1'b1;
    defparam pll_vid.CLKOUTP_FT_DIR = 1'b1;
    defparam pll_vid.CLKOUT_DLY_STEP = 0;
    defparam pll_vid.CLKOUTP_DLY_STEP = 0;
    defparam pll_vid.CLKFB_SEL = "internal";
    defparam pll_vid.CLKOUT_BYPASS = "false";
    defparam pll_vid.CLKOUTP_BYPASS = "false";
    defparam pll_vid.CLKOUTD_BYPASS = "false";
    defparam pll_vid.DYN_SDIV_SEL = 2;
    defparam pll_vid.CLKOUTD_SRC = "CLKOUT";
    defparam pll_vid.CLKOUTD3_SRC = "CLKOUT";
    defparam pll_vid.DEVICE = "GW2AR-18C";

    // ---------------- clk_ser ÷ 5 = clk_pix (74,25 / 25,2 MHz) ----------------
    wire clk_pix;
    CLKDIV u_clkdiv (.RESETN(lock_vid), .HCLKIN(clk_ser), .CLKOUT(clk_pix), .CALIB(1'b1));
    defparam u_clkdiv.DIV_MODE = "5";
    defparam u_clkdiv.GSREN = "false";

    // ---------------- reset local ----------------
    wire rst_loc_n = lock_vid & lock_core & ~s1;

    // ---------------- cœur ----------------
    wire [5:0]  leds;
    wire [7:0]  ad_o;
    wire        ad_oe;
    wire [9:0]  q_r, q_g, q_b;
    wire [31:0] sdr_dq_i, sdr_dq_o;
    wire        sdr_dq_oe;
    im1gfx_core #(.VIDEO_720P(VIDEO_720P), .CORE_HZ(CORE_HZ), .FONT_HEX(FONT_HEX),
                  .SDCAL_INIT(SDCAL_INIT), .SELFTEST_WORDS(SELFTEST_WORDS)) u_core (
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

    // ---------------- sérialisation TMDS + sorties différentielles (comme im1r_top) ----------------
    // OSER10 envoie D0 en premier : le TMDS part bit de poids faible en tête. Reset : reset local, relâché sur clk_pix.
    wire rst_ser_n;
    im1gfx_rsync u_rs_ser (.clk(clk_pix), .arst_n(rst_loc_n), .rst_n(rst_ser_n));
    wire [39:0] syms = {10'b1111100000, q_r, q_g, q_b};   // [3] horloge, [2] rouge, [1] vert, [0] bleu
    wire [3:0]  ser;
    genvar gi;
    generate for (gi = 0; gi < 4; gi = gi + 1) begin : g_lane
        OSER10 #(.GSREN("false"), .LSREN("true")) u_ser (
            .Q(ser[gi]),
            .D0(syms[gi*10+0]), .D1(syms[gi*10+1]), .D2(syms[gi*10+2]), .D3(syms[gi*10+3]),
            .D4(syms[gi*10+4]), .D5(syms[gi*10+5]), .D6(syms[gi*10+6]), .D7(syms[gi*10+7]),
            .D8(syms[gi*10+8]), .D9(syms[gi*10+9]),
            .PCLK(clk_pix), .FCLK(clk_ser), .RESET(~rst_ser_n)
        );
    end endgenerate
    TLVDS_OBUF u_obuf_d0  (.I(ser[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    TLVDS_OBUF u_obuf_d1  (.I(ser[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    TLVDS_OBUF u_obuf_d2  (.I(ser[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
    TLVDS_OBUF u_obuf_clk (.I(ser[3]), .O(tmds_clk_p),  .OB(tmds_clk_n));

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
