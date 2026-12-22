// =============================================================================
//  IM-1 — CARTE GRAPHIQUE : FIFO de commandes + moteur 2D (rapport 16 §10, étape 5)
// =============================================================================
//  Module im1gfx_moteur (domaine clk_core, reset du BUS : il vide la FIFO et arrête le moteur ; le reset local, lui, ne
//  touche pas aux images, qui sont dans la SDRAM).
//
//  1. FIFO de commandes : 1 024 mots de 16 bits dans UN bloc BSRAM, alimentée par les écritures de GFX_CMD (0xF0A3).
//     Un mot écrit quand la FIFO est pleine est PERDU (cmd_lost, 1 impulsion) : le cœur compte GFX_LOST et lève
//     GFX_STAT[10]. free = places libres (GFX_FREE). busy = commande en cours OU FIFO non vide (GFX_STAT[1]),
//     empty = FIFO vide (GFX_STAT[2]).
//
//  2. Interpréteur : lit l'en-tête [15:8] code, [7:0] paramètre, puis les mots de la commande (longueur FIXE par code, §10.1).
//     Un mot de FIFO coûte 2 cycles (lecture BSRAM à 1 cycle de latence). Codes 0x00-0x09 : exécutés. Code 0x10 TRI_2D
//     (étape 6) : les 12 mots sont passés au module im1gfx_tri (tri_gfx.v), qui pilote ensuite l'arbitre SDRAM à la place de
//     l'interpréteur (états S_T0, S_T1). Codes 3D 0x11-0x14 (§10.3, étape 7) :
//     SET_MATRIX, SET_VIEW, VERTEX, TRI (13, 6, 5, 2 mots) sont envoyés, mot par mot, en-tête compris, au module de géométrie
//     im1gfx_geo (gfx/geo_gfx.v, instancié ICI) : état S_G1 = envoi d'un mot (attente de in_ready), S_G2 = attente de la fin de la
//     commande. Quand un TRI est accepté, la géométrie rend un TRI_2D COMPLET de 13 mots (0x1000, puis 12 mots) : le moteur les
//     lit en S_G2 (out_ready = 1), les passe à tri_gfx comme s'il lisait un 0x10 dans la FIFO (tw_we/tw_i/tw_d), puis lance le
//     triangle (états S_T1, S_T2) ; la commande suivante n'est lue qu'après la fin du triangle. Un TRI rejeté par le cache ne
//     produit aucun mot : impulsion geo_rej (GFX_REJ + 1). GFX_STAT[1] (busy) comprend le busy de la géométrie.
//     Étape 9b : LOAD_TEX (0x15, 2 mots de paramètres : S_LT0, S_LT1) lit (32 << (wl + hl)) + pd mots de 32 bits de la SDRAM par l'exécuteur de
//     rafales (comme la lecture d'un segment de BLIT, mais sans le tampon de BLIT) ; chaque mot lu est rangé par la mémoire de texture
//     (im1gfx_texmem, tri_gfx.v : lt_start, lt_pd, lt_v). TRI_TEX (0x16, 18 mots, x y z c u v par sommet) : les mots vont à tri_gfx
//     avec tri_tx = 1 (txmap : indice 0-11 = x y z c, 12-17 = u0 v0 u1 v1 u2 v2). tx_wl / tx_hl : taille de la texture (W = H = 8 au reset).
//     Étape 9e (rapport 16 §15.3) : BLIT p[1] = transparence 50 % : chaque segment de destination est lu aussi (état S_BS7, exécuteur de rafales
//     avec bx_dst = 1 : les mots lus vont dans dmem, 2e tampon de 512 mots = 1 BSRAM) AVANT l'écriture du segment, puis le mot écrit est
//     moy(source alignée, destination) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1) pour chaque moitié (bx_tr), le test de KEY étant fait sur la
//     SOURCE ; ordre des lignes et des segments inchangé (R7) : un pixel de destination n'est écrit que par son propre pixel, donc il est lu
//     avec sa valeur d'avant le BLIT. Le mot de destination j du tampon est lu en même temps que le mot j écrit (compteur dp). p[1] = 0 : inchangé.
//     VERSION 2 (rapport 18) :
//       0x0A SET_TEXT (x, y, couleur, fond ; p[0] : fond transparent), 0x0B GLYPH (p = caractère, un seul mot) : police 8 × 16 dans 2 BSRAM ; un
//         caractère suit le chemin de FILL_RECT (S_FR0 à S_FR6, mono = 1), une rafale par ligne ;
//       0x17 CALL (base_h, base_l, n) : les n mots de la liste en SDRAM remplacent ceux de la FIFO (lst = 1 ; fqm = mot suivant) ; ils sont lus par blocs
//         de 512 au plus dans lmem (1 BSRAM) par l'exécuteur de rafales (S_LF0, S_LF1) ; un CALL dans une liste est ignoré ;
//       0x18 VERTEX_TEX, 0x19 TRI3_TEX : comme VERTEX et TRI avec u, v (geo_gfx.v rend alors un TRI_TEX de 18 mots) ;
//       0x1C SET_TEX (p = bloc de 512 texels, taille) : choisit la texture ; LOAD_TEX charge au bloc choisi ;
//       LINE horizontale : exécutée comme un FILL_RECT de hauteur 1 (rafales), mêmes pixels ;
//       un triangle peut être préparé pendant que le précédent se dessine (tri_rdy) ; toute autre commande attend tri_busy = 0 (état S_T2, après
//       l'en-tête), parce que le triangle tient le client n°2 de la SDRAM et lit l'état du moteur en direct.
//     Tout autre code : en-tête seul sauté, cmd_unknown (GFX_CERR + 1).
//
//  3. RÈGLES CHOISIES (le rapport ne les écrit pas) :
//     R1  au reset les trois surfaces (cible, source) valent base 0, W = H = 0 (cible vide : rien ne se dessine avant le
//         premier SET_TARGET), le plan Z a la base 0 ; KEY = 0, état 0x0003 ;
//     R2  SET_TARGET : base = {base_h[5:0], base_l[15:1], 0} (bit 0 forcé à 0 : « les bases sont paires », comme DISP_BASE_L) ;
//         W et H = les mots tels quels, NON signés 0-65 535, sans forçage ; p[1:0] = 3 : les 4 mots sont lus, aucun effet ;
//         p[7:2] ignorés partout ;
//     R3  coordonnées 16 bits signées, calculs exacts sur 18 bits signés ; découpage à la cible 0 ≤ x < W, 0 ≤ y < H ;
//         w ≤ 0 ou h ≤ 0 : rien ; les adresses de pixel sont calculées modulo 2^22 (A16 sur 22 bits : une surface qui
//         dépasse la SDRAM revient à 0) ;
//     R4  les commandes 2D n'écrivent que la couleur (et le plan Z pour CLEAR p[1]) : elles ignorent SET_STATE ;
//     R5  CLEAR avec p[1:0] = 0 : rien ; cible vide (W × H = 0) : rien ; au plus 2^22 pixels par plan (la SDRAM entière) ;
//     R6  GFX_PIX compte chaque MOT de 16 bits écrit (couleur ET Z), ÷ 256, remis à 0 à la lecture (la fraction < 256 reste) ;
//         un pixel de BLIT transparent (= KEY) n'est pas écrit, donc pas compté ;
//     R7  BLIT : la source est lue une LIGNE (segment de ≤ SEG_MAX pixels) à la fois, puis écrite : avec la même surface en
//         source et en cible (même base) les lignes sont parcourues de bas en haut si dy > sy, et chaque ligne de droite à
//         gauche (par segments) si dx > sx : le résultat est celui de « toute la source lue avant d'écrire ». Deux surfaces
//         de bases différentes qui se recouvrent : non défini (comme le rapport) ;
//     R8  SWAP : écrit DISP_BASE_H/L d'un seul coup (les deux moitiés dans le même cycle : jamais une adresse à moitié
//         changée) ; GFX_STAT[3] = 1 jusqu'à la photo du blanking (cœur) ; avec p[0] = 1 le moteur attend la photo ;
//         WAIT_VBL : attend le prochain début de blanking vertical (impulsion vb_new du cœur) ;
//     R9  le reset du bus pendant un dessin : le masque d'écriture repasse à « rien n'est écrit » : le reste d'une rafale
//         en cours n'abîme pas l'image.
//
//  4. Accès SDRAM : client n°2 de l'arbitre (gfx/sdram_gfx.v), rafales de 1 à BURST_MAX mots de 32 bits dans une page de
//     256 mots (1 mot = 2 pixels). La longueur d'une rafale est bornée par BURST_MAX pour borner la latence d'une lecture
//     de la fenêtre 0xE000 par le CPU (rapport 16 §5.2 : < 768 cycles de bus). Écritures par rafales (CLEAR : tout le plan ;
//     FILL_RECT et BLIT : une travée par ligne) ; LINE : un pixel = une rafale d'un mot (masque par moitié).
//     BLIT : lecture d'un segment de ligne source dans un tampon (1 BSRAM 512 × 32), puis écriture en rafales ; si les
//     parités d'adresse de la source et de la destination diffèrent, le mot écrit est fabriqué avec deux mots voisins
//     du tampon (décalage d'un demi-mot).
//  Multiplications : une seule multiplication séquentielle de 16 cycles par ligne de départ (adresse y × W), jamais par pixel.
// =============================================================================
`timescale 1ns/1ps

module im1gfx_moteur #(
    parameter integer BURST_MAX = 64,        // mots de 32 bits au plus par rafale du moteur (1 à 256)
    parameter integer SEG_MAX   = 1020,      // pixels au plus par segment de ligne d'un BLIT (tampon de 512 mots)
    parameter FONT_HEX = "font_ref.hex"       // police 8 × 16 de GLYPH (la même que celle du mode texte)
) (
    input  wire         clk,                 // clk_core
    input  wire         rst_n,               // reset du BUS (rst_c_n)
    // ---- FIFO de commandes ----
    input  wire         cmd_we,              // écriture de GFX_CMD (impulsion d'un cycle)
    input  wire [15:0]  cmd_d,
    output wire         cmd_lost,            // impulsion : mot jeté (FIFO pleine)
    output wire         cmd_unknown,         // impulsion : commande inconnue sautée
    output wire [10:0]  free,                // GFX_FREE : places libres (0 à 1 024)
    output wire         busy,                // GFX_STAT[1] : moteur occupé, FIFO non vide ou géométrie occupée
    output wire         empty,               // GFX_STAT[2]
    input  wire         rd_pix,              // lecture de GFX_PIX (remise à 0)
    output wire [15:0]  pix_cnt,             // GFX_PIX
    // ---- état (pour la 3D, étape 6) ----
    output reg  [15:0]  st_state,            // mot d'état de SET_STATE (0x0003 au reset)
    output reg  [15:0]  st_key,              // KEY
    output wire [21:0]  o_tb,                // base de la cible couleur, du plan Z, largeur et hauteur de la cible (pour TRI_2D)
    output wire [21:0]  o_zb,
    output wire [15:0]  o_tw,
    output wire [15:0]  o_th,
    // ---- TRI_2D (étape 6, gfx/tri_gfx.v) : les 12 mots, le départ, la fin ; les mots écrits par le triangle (GFX_PIX) ----
    output reg          tw_we,               // impulsion : mot d'indice tw_i de la commande (0-11) = tw_d
    output reg  [4:0]   tw_i,                // 0-11 : x y z c de chaque sommet ; 12-17 : u0 v0 u1 v1 u2 v2 (TRI_TEX, étape 9b)
    output reg  [15:0]  tw_d,
    output reg          tri_tx,              // avec tri_go : TRI_TEX (0x16) ; 0 : TRI_2D (0x10 ou TRI)
    output reg          tri_go,              // impulsion : dessiner le triangle
    input  wire         tri_busy,            // 1 pendant le dessin
    input  wire         tri_rdy,             // les sommets du triangle suivant peuvent être écrits, et tri_go donné (V-6)
    output wire         geo_rej,             // impulsion : triangle 3D rejeté par le cache de la géométrie (GFX_REJ + 1, R26)
    input  wire [1:0]   pix_add,             // mots de 16 bits écrits par le triangle (1 cycle après)
    // ---- LOAD_TEX (étape 9b) : taille de la texture, et mots lus dans la SDRAM pour la mémoire de texture (tri_gfx.v, im1gfx_texmem) ----
    output reg  [1:0]   tx_wl,               // W = 8 << tx_wl (8 au reset)
    output reg  [1:0]   tx_hl,               // H = 8 << tx_hl
    output reg  [3:0]   tx_sl,               // début de la texture dans la mémoire de texture, en blocs de 512 texels (SET_TEX ; 0 au reset)
    output reg          lt_start,            // impulsion : début d'un LOAD_TEX
    output reg          lt_pd,               // l'adresse A16 du texel (0, 0) est impaire
    output wire         lt_v,                // un mot lu par LOAD_TEX est dans rdata (= rvalid pendant LOAD_TEX)
    output wire         lt_l,                // avec lt_v : c'est le dernier mot
    // ---- SWAP / WAIT_VBL (avec le cœur) ----
    output reg          swap_wr,             // impulsion : écrire DISP_BASE_H/L (comme une écriture directe)
    output reg  [5:0]   swap_h,
    output reg  [15:0]  swap_l,
    input  wire         swap_pend,           // GFX_STAT[3] : échange en attente
    input  wire         vb_new,              // impulsion : début du blanking vertical
    // ---- client n°2 de la SDRAM (interface : en-tête de sdram_gfx.v) ----
    output reg          req,
    output reg          we,
    output reg  [20:0]  addr,
    output reg  [8:0]   len,
    input  wire         ack,
    input  wire         wreq,
    output reg  [31:0]  wdata,
    output reg  [1:0]   wmask,
    input  wire         rvalid,
    input  wire [31:0]  rdata
);
    // =========================================================================
    // 1. FIFO de commandes : 1 024 × 16 (1 BSRAM)
    // =========================================================================
    reg [15:0] fmem [0:1023];
`ifdef IM1_SIM
    integer ii;
    initial for (ii = 0; ii < 1024; ii = ii + 1) fmem[ii] = 16'h0000;
`endif
    reg  [9:0]  fwa, fra;
    reg  [10:0] fcnt;
    reg  [15:0] fq;
    wire        f_full = fcnt[10];
    wire        f_push = cmd_we & ~f_full;
    wire        f_pop;                        // st == S_FG
    assign cmd_lost = cmd_we & f_full;
    assign free     = 11'd1024 - fcnt;
    assign empty    = (fcnt == 11'd0);
    always @(posedge clk) begin
        if (f_push) fmem[fwa] <= cmd_d;
        fq <= fmem[fra];                      // lecture à fra tous les cycles : fq valable 1 cycle après
    end
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin fwa <= 10'd0; fra <= 10'd0; fcnt <= 11'd0; end
        else begin
            if (f_push) fwa <= fwa + 10'd1;
            if (f_pop)  fra <= fra + 10'd1;
            case ({f_push, f_pop})
                2'b10:   fcnt <= fcnt + 11'd1;
                2'b01:   fcnt <= fcnt - 11'd1;
                default: ;
            endcase
        end

    // =========================================================================
    // 2. Interpréteur de commandes
    // =========================================================================
    localparam integer
        S_IDLE = 0,  S_FQ  = 1,  S_FG  = 2,  S_MW  = 3,  S_WD  = 4,
        S_TG   = 5,  S_KY   = 6,  S_ST  = 7,  S_VBL = 8,
        S_SW0  = 9,  S_SW1  = 10, S_SW2 = 11,
        S_CL0  = 12, S_CL1  = 13, S_CL2 = 14, S_CL3 = 15,
        S_FR0  = 16, S_FR1  = 17, S_FR2 = 18, S_FR3 = 19, S_FR4 = 20, S_FR5 = 21, S_FR6 = 22,
        S_LN0  = 23, S_LN1  = 24, S_LN2 = 25,
        S_LP0  = 26, S_LP1  = 27, S_LP2 = 28, S_LP3 = 29,
        S_BL0  = 30, S_BL1  = 31, S_BL2 = 32, S_BL3 = 33, S_BL4 = 34, S_BL5 = 35, S_BL6 = 36,
        S_BL7  = 37, S_BL8  = 38, S_BL9 = 39, S_BL10 = 40, S_BL11 = 41,
        S_BS0  = 42, S_BS1  = 43, S_BS2 = 44, S_BS3 = 45, S_BS4 = 46, S_BS5 = 47, S_BS6 = 48,
        S_T0   = 49, S_T1   = 50, S_T2  = 51,       // triangle : départ, attente de busy ; S_T2 : après l'en-tête, attente du triangle précédent
        S_G1   = 52, S_G2   = 53,                   // 3D (étape 7) : envoi d'un mot à la géométrie, attente de la fin de la commande
        S_LT0  = 54, S_LT1  = 55,                   // LOAD_TEX (étape 9b) : départ de la lecture, attente de la fin
        S_BS7  = 56,                                // BLIT transparent (étape 9e) : lecture du segment de destination
        S_CA   = 57, S_LF0  = 58, S_LF1 = 59,       // CALL (rapport 18) : début d'une liste ; lecture de la suite de la liste dans le tampon
        S_TX   = 60,                                // SET_TEX (rapport 18)
        S_XT   = 61, S_GL   = 62;                   // SET_TEXT, GLYPH (rapport 18)
    localparam NS = 63;


    reg  [NS-1:0] sh;                             // état : un bit par état (one-hot : décodage nul, timing)
    reg  [6:0]  mw_ret;                           // état de retour après une multiplication
    `define GO(a, b) begin sh[a] <= 1'b0; sh[b] <= 1'b1; end
    // ---- CALL : liste de commandes en SDRAM, lue par blocs de 512 mots au plus dans lmem (1 BSRAM) ; ses mots remplacent ceux de la FIFO ----
    reg         lst;                              // une liste est en cours : les mots viennent de lmem
    reg         lact;                             // lecture de lmem en cours
    reg  [21:0] la_l;                             // adresse A16 de la suite de la liste
    reg  [15:0] ll;                               // mots de la liste pas encore lus en SDRAM
    reg  [9:0]  lcnt;                             // mots disponibles dans lmem
    reg  [8:0]  lra;                              // prochain mot de 16 bits à lire dans lmem
    reg  [7:0]  lwa;                              // prochain mot de 32 bits à écrire
    reg         lb;
    reg  [31:0] lmem [0:255];
    reg  [31:0] lq;
`ifdef IM1_SIM
    integer li;
    initial for (li = 0; li < 256; li = li + 1) lmem[li] = 32'd0;
`endif
    always @(posedge clk) begin
        if (rvalid & lact) lmem[lwa] <= rdata;
        lq <= lmem[lra[8:1]]; lb <= lra[0];
    end
    wire [15:0] fqm = ~lst ? fq : lb ? lq[31:16] : lq[15:0];        // mot suivant (S_FG)
    wire [9:0]  l_max = 10'd512 - {9'd0, la_l[0]};
    wire [9:0]  l_n   = (ll < {6'd0, l_max}) ? ll[9:0] : l_max;     // mots de 16 bits du prochain bloc
    assign f_pop = sh[S_FG] & ~lst;
    reg         ishdr;
    reg  [15:0] hdr;
    reg  [4:0]  fidx, fnum;
    reg  [15:0] pr0, pr1, pr2, pr3, pr4, pr5;     // paramètres de la commande
    reg         unk_r;
    assign cmd_unknown = unk_r;
    reg         ldact;                            // LOAD_TEX en cours : les mots lus vont dans la mémoire de texture
    assign lt_v = rvalid & ldact;
    wire        geo_busy;
    assign busy = ~sh[S_IDLE] | (fcnt != 11'd0) | geo_busy | tri_busy | lst;

    // ---- géométrie 3D (étape 7) : entrée = les mots des commandes 0x11-0x14 ; sortie = le flux TRI_2D (13 mots) ----
    reg  [15:0] gd;                               // mot en cours d'envoi à la géométrie
    reg  [4:0]  oc;                               // mots du flux TRI_2D déjà lus (0 = l'en-tête 0x1000 est attendu)
    reg         g_tri;                            // le 12e mot du triangle vient d'être passé à tri_gfx : lancer le dessin
    wire        g_in_ready, g_out_valid;
    wire [15:0] g_out_data;
    // TRI_TEX : 18 mots (x y z c u v) × 3 sommets → indice de mot de im1gfx_tri (0-11 : x y z c ; 12-17 : u0 v0 u1 v1 u2 v2)
    function [4:0] txmap;
        input [4:0] w;
        case (w)
            5'd0:  txmap = 5'd0;   5'd1:  txmap = 5'd1;   5'd2:  txmap = 5'd2;   5'd3:  txmap = 5'd3;   5'd4:  txmap = 5'd12;  5'd5:  txmap = 5'd13;
            5'd6:  txmap = 5'd4;   5'd7:  txmap = 5'd5;   5'd8:  txmap = 5'd6;   5'd9:  txmap = 5'd7;   5'd10: txmap = 5'd14;  5'd11: txmap = 5'd15;
            5'd12: txmap = 5'd8;   5'd13: txmap = 5'd9;   5'd14: txmap = 5'd10;  5'd15: txmap = 5'd11;  5'd16: txmap = 5'd16;  default: txmap = 5'd17;
        endcase
    endfunction
    function is3d;
        input [7:0] c;
        is3d = (c >= 8'h11 && c <= 8'h14) || (c == 8'h18) || (c == 8'h19);
    endfunction
    im1gfx_geo u_geo (
        .clk(clk), .rst_n(rst_n),
        .in_valid(sh[S_G1]), .in_ready(g_in_ready), .in_data(gd),
        .out_valid(g_out_valid), .out_ready(sh[S_G2] & tri_rdy), .out_data(g_out_data),
        .rej_cache(geo_rej), .busy(geo_busy));

    // nombre de mots de paramètres (hors en-tête) de chaque code (§10.2, §10.3)
    function [4:0] plen;
        input [7:0] c;
        case (c)
            8'h00: plen = 5'd0;   8'h01: plen = 5'd4;   8'h02: plen = 5'd2;   8'h03: plen = 5'd5;
            8'h04: plen = 5'd5;   8'h05: plen = 5'd6;   8'h06: plen = 5'd1;   8'h07: plen = 5'd2;
            8'h08: plen = 5'd0;   8'h09: plen = 5'd1;
            8'h10: plen = 5'd12;  8'h11: plen = 5'd12;  8'h12: plen = 5'd5;   8'h13: plen = 5'd4;   8'h14: plen = 5'd1;
            8'h15: plen = 5'd2;   8'h16: plen = 5'd18;
            8'h17: plen = 5'd3;   8'h18: plen = 5'd6;   8'h19: plen = 5'd1;   8'h1C: plen = 5'd1;
            8'h0A: plen = 5'd4;   8'h0B: plen = 5'd0;
            default: plen = 5'd0;
        endcase
    endfunction
    function known;
        input [7:0] c;
        known = (c <= 8'h0B) || (c >= 8'h10 && c <= 8'h19) || (c == 8'h1C);
    endfunction
    function [6:0] dispatch;
        input [7:0] c;
        case (c)
            8'h01: dispatch = S_TG;   8'h02: dispatch = S_CL0;  8'h03: dispatch = S_FR0;  8'h04: dispatch = S_LN0;
            8'h05: dispatch = S_BL0;  8'h06: dispatch = S_KY;   8'h07: dispatch = S_SW0;  8'h08: dispatch = S_VBL;
            8'h09: dispatch = S_ST;   8'h10: dispatch = S_T0;
            8'h15: dispatch = S_LT0;  8'h16: dispatch = S_T0;   8'h17: dispatch = S_CA;   8'h1C: dispatch = S_TX;
            8'h0A: dispatch = S_XT;   8'h0B: dispatch = S_GL;
            default: dispatch = S_IDLE;                      // NOP (les codes 3D ne passent pas ici : états S_G1/S_G2)
        endcase
    endfunction

    wire        g_tx   = (hdr[15:8] == 8'h19);                     // TRI3_TEX : la géométrie rend un TRI_TEX (18 mots)
    wire        is_tri = (hdr[15:8] == 8'h10) | (hdr[15:8] == 8'h16);

    // ---- surfaces ----
    reg  [21:0] tb, zb, sb;                       // bases (A16) : cible couleur, plan Z, source
    reg  [15:0] tW, tH, sW, sH;
    assign o_tb = tb; assign o_zb = zb; assign o_tw = tW; assign o_th = tH;
    wire signed [17:0] tW18 = {2'b00, tW}, tH18 = {2'b00, tH}, sW18 = {2'b00, sW}, sH18 = {2'b00, sH};
    wire signed [17:0] s0 = {{2{pr0[15]}}, pr0}, s1 = {{2{pr1[15]}}, pr1}, s2 = {{2{pr2[15]}}, pr2},
                       s3 = {{2{pr3[15]}}, pr3}, s4 = {{2{pr4[15]}}, pr4}, s5 = {{2{pr5[15]}}, pr5};

    // ---- texte (SET_TEXT, GLYPH) : police dans 2 BSRAM, lue une ligne (8 pixels) à la fois ----
    reg  [15:0] gx, gy, gfg, gbg;                 // position du caractère suivant, couleurs
    reg         gtr;                              // fond transparent
    reg         mono;                             // le FILL_RECT en cours est un caractère
    reg  [3:0]  grow;                             // ligne du caractère
    reg  [7:0]  police [0:4095];                  // 256 caractères × 16 lignes, bit 7 = pixel de gauche
    reg  [7:0]  gq;
    initial $readmemh(FONT_HEX, police);
    always @(posedge clk) gq <= police[{hdr[7:0], grow}];

    // ---- multiplicateur séquentiel (16 cycles) : mu_p = mu_ai × mu_bi modulo 2^32 (mu_ai signé 32 bits, mu_bi non signé) ----
    reg  [31:0] mu_ai, mu_a, mu_p;
    reg  [15:0] mu_bi, mu_b;
    reg         mu_go, mu_busy;
    reg  [4:0]  mu_n;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin mu_a <= 32'd0; mu_b <= 16'd0; mu_p <= 32'd0; mu_busy <= 1'b0; mu_n <= 5'd0; end
        else if (mu_go) begin mu_a <= mu_ai; mu_b <= mu_bi; mu_p <= 32'd0; mu_n <= 5'd16; mu_busy <= 1'b1; end
        else if (mu_busy) begin
            if (mu_b[0]) mu_p <= mu_p + mu_a;
            mu_a <= {mu_a[30:0], 1'b0};
            mu_b <= {1'b0, mu_b[15:1]};
            mu_n <= mu_n - 5'd1;
            if (mu_n == 5'd1) mu_busy <= 1'b0;
        end

    // ---- exécuteur de rafales (section 3) : configuration et départ ----
    reg         bx_go;                            // impulsion : lancer un transfert
    reg         bx_we, bx_cm, bx_key, bx_sh, bx_pr, bx_pd, bx_eo, bx_tr, bx_dst;
    reg  [20:0] bx_wa;
    reg  [21:0] bx_nw;
    reg  [15:0] bx_c;
    wire        bx_busy;
    wire        bx_idle = ~bx_go & ~bx_busy;

    // ---- registres de travail ----
    reg         cl_z;                             // CLEAR : plan en cours (1 = Z)
    reg  [22:0] cl_n;
    reg signed [17:0] xs, ys, fx0, fx1, fy0, fy1, fn, frows, rl;
    reg  [21:0] row_a;
    reg signed [17:0] ex, ey;                     // LINE
    reg  signed [15:0] lx, ly;
    reg  signed [19:0] ldx, ldy, lerr;
    reg         sxp, syp, fxs, fys;
    reg  [21:0] la, lsx, lsy, dla;
    reg signed [17:0] a1, a2, a3, a4, m0, m1, i0, i1, nwv, j0, j1, nhv, sxs, dxs, rjs, rjd, rowsl, rem, off;
    reg         samesurf, rdown, rf, inr_r;
    reg  [21:0] srow, drow, sstep, dstep, sa, da;
    reg  [10:0] seglen;
    wire signed [17:0] lx18 = {{2{lx[15]}}, lx}, ly18 = {{2{ly[15]}}, ly};
    wire        inr = (lx18 >= 18'sd0) && (lx18 < tW18) && (ly18 >= 18'sd0) && (ly18 < tH18);
    wire signed [20:0] le2 = {lerr, 1'b0};
    wire signed [20:0] ldx21 = ldx, ldy21 = ldy;       // signés : comparaison avec e2
    wire signed [17:0] fsum_s = fn + 18'sd1;
    wire [17:0] bl_sum_r = {7'd0, sa[0]} + {7'd0, seglen} + 18'd1;       // mots de 32 bits lus
    wire [17:0] bl_sum_w = {7'd0, da[0]} + {7'd0, seglen} + 18'd1;       // mots de 32 bits écrits

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sh <= (63'd1 << S_IDLE); gd <= 16'd0; oc <= 5'd0; g_tri <= 1'b0; mono <= 1'b0; grow <= 4'd0; gx <= 16'd0; gy <= 16'd0; gfg <= 16'hFFFF; gbg <= 16'd0; gtr <= 1'b0; lst <= 1'b0; lact <= 1'b0; la_l <= 22'd0; ll <= 16'd0; lcnt <= 10'd0; lra <= 9'd0; lwa <= 8'd0; mw_ret <= S_IDLE; ishdr <= 1'b1; hdr <= 16'd0; fidx <= 4'd0; fnum <= 4'd0;
            pr0 <= 16'd0; pr1 <= 16'd0; pr2 <= 16'd0; pr3 <= 16'd0; pr4 <= 16'd0; pr5 <= 16'd0; unk_r <= 1'b0;
            tb <= 22'd0; zb <= 22'd0; sb <= 22'd0; tW <= 16'd0; tH <= 16'd0; sW <= 16'd0; sH <= 16'd0;
            st_state <= 16'h0003; st_key <= 16'd0;
            swap_wr <= 1'b0; swap_h <= 6'd0; swap_l <= 16'd0; tw_we <= 1'b0; tw_i <= 5'd0; tw_d <= 16'd0; tri_tx <= 1'b0; tri_go <= 1'b0;
            tx_wl <= 2'd0; tx_hl <= 2'd0; tx_sl <= 4'd0; lt_start <= 1'b0; lt_pd <= 1'b0; ldact <= 1'b0;
            mu_go <= 1'b0; mu_ai <= 32'd0; mu_bi <= 16'd0;
            bx_go <= 1'b0; bx_we <= 1'b0; bx_cm <= 1'b0; bx_key <= 1'b0; bx_sh <= 1'b0; bx_pr <= 1'b0; bx_pd <= 1'b0; bx_eo <= 1'b0; bx_tr <= 1'b0; bx_dst <= 1'b0;
            bx_wa <= 21'd0; bx_nw <= 22'd1; bx_c <= 16'd0;
            cl_z <= 1'b0; cl_n <= 23'd0;
            xs <= 18'sd0; ys <= 18'sd0; fx0 <= 18'sd0; fx1 <= 18'sd0; fy0 <= 18'sd0; fy1 <= 18'sd0; fn <= 18'sd0; frows <= 18'sd0; rl <= 18'sd0;
            row_a <= 22'd0; ex <= 18'sd0; ey <= 18'sd0; lx <= 16'sd0; ly <= 16'sd0; ldx <= 20'sd0; ldy <= 20'sd0; lerr <= 20'sd0;
            sxp <= 1'b0; syp <= 1'b0; fxs <= 1'b0; fys <= 1'b0; la <= 22'd0; lsx <= 22'd0; lsy <= 22'd0; dla <= 22'd0;
            a1 <= 18'sd0; a2 <= 18'sd0; a3 <= 18'sd0; a4 <= 18'sd0; m0 <= 18'sd0; m1 <= 18'sd0; i0 <= 18'sd0; i1 <= 18'sd0;
            nwv <= 18'sd0; j0 <= 18'sd0; j1 <= 18'sd0; nhv <= 18'sd0; sxs <= 18'sd0; dxs <= 18'sd0; rjs <= 18'sd0; rjd <= 18'sd0;
            rowsl <= 18'sd0; rem <= 18'sd0; off <= 18'sd0; samesurf <= 1'b0; rdown <= 1'b0; rf <= 1'b0; inr_r <= 1'b0;
            srow <= 22'd0; drow <= 22'd0; sstep <= 22'd0; dstep <= 22'd0; sa <= 22'd0; da <= 22'd0; seglen <= 11'd0;
        end else begin
            mu_go <= 1'b0; bx_go <= 1'b0; swap_wr <= 1'b0; unk_r <= 1'b0; tw_we <= 1'b0; tri_go <= 1'b0; lt_start <= 1'b0;
                // ---------------- lecture de la FIFO ----------------
                if (sh[S_IDLE]) begin
                    if (lst & (lcnt == 10'd0) & (ll == 16'd0)) lst <= 1'b0;                        // fin de la liste
                    else if (lst | (fcnt != 11'd0)) begin `GO(S_IDLE, S_FQ) ishdr <= 1'b1; end
                end
                if (sh[S_FQ]) begin
                    if (~lst) begin if (fcnt != 11'd0) `GO(S_FQ, S_FG) end
                    else if (lcnt != 10'd0) `GO(S_FQ, S_FG)
                    else if (ll != 16'd0) `GO(S_FQ, S_LF0)
                    else lst <= 1'b0;                                       // liste finie au milieu d'une commande : la suite vient de la FIFO
                end
                // suite de la liste : attend la fin du triangle (il tient le client n°2 de la SDRAM)
                if (sh[S_LF0]) if (bx_idle & ~tri_busy) begin
                    bx_we <= 1'b0; bx_cm <= 1'b0; bx_wa <= la_l[21:1]; bx_nw <= {12'd0, (l_n + {9'd0, la_l[0]} + 10'd1) >> 1};
                    lra <= {8'd0, la_l[0]}; lcnt <= l_n; la_l <= la_l + {12'd0, l_n}; ll <= ll - {6'd0, l_n}; lwa <= 8'd0;
                    lact <= 1'b1; bx_go <= 1'b1; `GO(S_LF0, S_LF1)
                end
                if (sh[S_LF1]) if (bx_idle) begin lact <= 1'b0; `GO(S_LF1, S_FQ) end
                if (rvalid & lact) lwa <= lwa + 8'd1;
                if (sh[S_FG] & lst) begin lra <= lra + 9'd1; lcnt <= lcnt - 10'd1; end
                if (sh[S_FG]) begin                                          // fqm = mot en tête, sorti de la FIFO ou de la liste à ce front
                    if (ishdr) begin
                        hdr <= fqm; fidx <= 5'd0; fnum <= plen(fqm[15:8]);
                        if (!known(fqm[15:8])) begin unk_r <= 1'b1; `GO(S_FG, S_IDLE) end
                        else if (is3d(fqm[15:8])) begin gd <= fqm; ishdr <= 1'b0; `GO(S_FG, S_G1) end        // 3D : en-tête → géométrie
                        else `GO(S_FG, S_T2)
                    end else begin
                        case (fidx)
                            5'd0: pr0 <= fqm;  5'd1: pr1 <= fqm;  5'd2: pr2 <= fqm;
                            5'd3: pr3 <= fqm;  5'd4: pr4 <= fqm;  5'd5: pr5 <= fqm;
                            default: ;
                        endcase
                        if (hdr[15:8] == 8'h10) begin tw_we <= 1'b1; tw_i <= fidx; tw_d <= fqm; end      // TRI_2D : mot → module triangle
                        if (hdr[15:8] == 8'h16) begin tw_we <= 1'b1; tw_i <= txmap(fidx); tw_d <= fqm; end   // TRI_TEX : idem, 6 mots par sommet
                        fidx <= fidx + 5'd1;
                        if (is3d(hdr[15:8])) begin gd <= fqm; `GO(S_FG, S_G1) end                        // 3D : mot → géométrie
                        else if (fidx + 5'd1 == fnum) `GO(S_FG, dispatch(hdr[15:8]))
                        else `GO(S_FG, S_FQ)
                    end
                end
                // ---------------- 3D (étape 7) : géométrie ----------------
                // S_G1 : le mot gd est présenté (in_valid = 1) jusqu'à ce que in_ready = 1 (transfert à ce front) ; fidx = nombre de
                // mots de paramètres déjà envoyés (0 pour l'en-tête) ; après le dernier mot : S_G2.
                if (sh[S_G1]) if (g_in_ready) begin
                    if (fidx == fnum) `GO(S_G1, S_G2) else `GO(S_G1, S_FQ)
                end
                // S_G2 : lecture du flux TRI_2D (s'il y en a un), départ du dessin, puis fin quand la géométrie n'est plus occupée
                if (sh[S_G2]) begin
                    if (g_out_valid & tri_rdy) begin                          // mot transféré à ce front (out_ready = 1)
                        if (oc == 5'd0) oc <= 5'd1;                           // en-tête 0x1000 : rien à garder
                        else begin
                            tw_we <= 1'b1; tw_i <= g_tx ? txmap(oc - 5'd1) : oc - 5'd1; tw_d <= g_out_data;    // mots 1 à 12 : comme un 0x10 lu dans la FIFO
                            if (oc == (g_tx ? 5'd18 : 5'd12)) begin oc <= 5'd0; g_tri <= 1'b1; end
                            else oc <= oc + 5'd1;
                        end
                    end
                    if (g_tri) begin g_tri <= 1'b0; tri_go <= 1'b1; tri_tx <= g_tx; `GO(S_G2, S_T1) end       // tw_we du dernier mot vu : départ
                    else if (!geo_busy && oc == 5'd0 && !g_out_valid) `GO(S_G2, S_IDLE)
                end
                if (sh[S_MW]) if (!mu_go && !mu_busy) `GO(S_MW, mw_ret)           // attente d'une multiplication
                if (sh[S_WD]) if (bx_idle) begin mono <= 1'b0; `GO(S_WD, S_IDLE) end                      // attente de la fin du dernier transfert

                // ---------------- commandes simples ----------------
                if (sh[S_TG]) begin                                           // SET_TARGET
                    case (hdr[1:0])
                        2'd0: begin tb <= {pr0[5:0], pr1[15:1], 1'b0}; tW <= pr2; tH <= pr3; end
                        2'd1: zb <= {pr0[5:0], pr1[15:1], 1'b0};
                        2'd2: begin sb <= {pr0[5:0], pr1[15:1], 1'b0}; sW <= pr2; sH <= pr3; end
                        default: ;
                    endcase
                    `GO(S_TG, S_IDLE)
                end
                if (sh[S_T0]) begin tri_go <= 1'b1; tri_tx <= (hdr[15:8] == 8'h16); `GO(S_T0, S_T1) end            // TRI_2D, TRI_TEX : départ
                if (sh[S_T1]) `GO(S_T1, S_IDLE)                                     // tri_busy = 1 au cycle suivant : l'interpréteur continue (V-6)
                // S_T2 : après l'en-tête. Un triangle peut être préparé pendant que le précédent se dessine ; toute autre commande attend la fin.
                if (sh[S_T2]) if (is_tri ? tri_rdy : ~tri_busy) begin
                    if (fnum == 5'd0) `GO(S_T2, dispatch(hdr[15:8]))
                    else begin ishdr <= 1'b0; `GO(S_T2, S_FQ) end
                end
                if (sh[S_KY]) begin st_key   <= pr0; `GO(S_KY, S_IDLE) end
                if (sh[S_ST]) begin st_state <= pr0; `GO(S_ST, S_IDLE) end
                if (sh[S_TX]) begin tx_sl <= hdr[3:0]; tx_wl <= pr0[1:0]; tx_hl <= pr0[3:2]; `GO(S_TX, S_IDLE) end
                // SET_TEXT : x, y (en haut à gauche du caractère suivant), couleur, couleur du fond ; p[0] = 1 : fond transparent
                if (sh[S_XT]) begin gx <= pr0; gy <= pr1; gfg <= pr2; gbg <= pr3; gtr <= hdr[0]; `GO(S_XT, S_IDLE) end
                // GLYPH : caractère p (8 × 16) par le chemin de FILL_RECT, puis x := x + 8 ; un caractère qui dépasse de la cible n'est pas dessiné
                if (sh[S_GL]) begin
                    pr0 <= gx; pr1 <= gy; pr2 <= 16'd8; pr3 <= 16'd16; pr4 <= gfg; mono <= 1'b1; grow <= 4'd0; gx <= gx + 16'd8;
                    `GO(S_GL, S_FR0)
                end
                // CALL : les ll mots à partir de l'adresse A16 {pr0[5:0], pr1} sont exécutés comme s'ils étaient dans la FIFO ; CALL dans une liste : ignoré
                if (sh[S_CA]) begin
                    if (~lst) begin lst <= 1'b1; la_l <= {pr0[5:0], pr1}; ll <= pr2; lcnt <= 10'd0; end
                    `GO(S_CA, S_IDLE)
                end
                if (sh[S_VBL]) if (vb_new) `GO(S_VBL, S_IDLE)
                if (sh[S_SW0]) begin                                          // SWAP : écriture atomique de DISP_BASE_H/L
                    swap_wr <= 1'b1; swap_h <= pr0[5:0]; swap_l <= {pr1[15:1], 1'b0};
                    `GO(S_SW0, hdr[0] ? S_SW1 : S_IDLE)
                end
                if (sh[S_SW1]) `GO(S_SW1, S_SW2)                                   // swap_wr est vu par le cœur : swap_pend monte au cycle suivant
                if (sh[S_SW2]) if (!swap_pend) `GO(S_SW2, S_IDLE)

                // ---------------- LOAD_TEX (étape 9b) : p[1:0] = wl, p[3:2] = hl ; base_h, base_l = adresse A16 du texel (0, 0) ----------------
                // Lecture de (64 << (wl + hl)) texels à partir de A16 = {base_h[5:0], base_l} (le bit 0 n'est PAS forcé à 0) : (32 << (wl + hl)) + pd mots
                // de 32 bits (pd = base_l[0]), en rafales (exécuteur de rafales) ; chaque mot lu est rangé par im1gfx_texmem (lt_v) ; rien n'est écrit en SDRAM.
                if (sh[S_LT0]) if (bx_idle) begin
                    tx_wl <= hdr[1:0]; tx_hl <= hdr[3:2]; lt_start <= 1'b1; lt_pd <= pr1[0]; ldact <= 1'b1;
                    bx_we <= 1'b0; bx_cm <= 1'b0; bx_wa <= {pr0[5:0], pr1[15:1]};
                    bx_nw <= (22'd32 << ({1'b0, hdr[1:0]} + {1'b0, hdr[3:2]})) + {21'd0, pr1[0]};
                    bx_go <= 1'b1; `GO(S_LT0, S_LT1)
                end
                if (sh[S_LT1]) if (bx_idle) begin ldact <= 1'b0; `GO(S_LT1, S_IDLE) end

                // ---------------- CLEAR ----------------
                if (sh[S_CL0]) begin
                    if (!(hdr[0] | hdr[1])) `GO(S_CL0, S_IDLE)
                    else begin mu_ai <= {16'd0, tH}; mu_bi <= tW; mu_go <= 1'b1; mw_ret <= S_CL1; `GO(S_CL0, S_MW) end
                end
                if (sh[S_CL1]) begin
                    if (mu_p == 32'd0) `GO(S_CL1, S_IDLE)
                    else begin
                        cl_n <= (mu_p > 32'h0040_0000) ? 23'h40_0000 : mu_p[22:0];
                        cl_z <= ~hdr[0];
                        `GO(S_CL1, S_CL2)
                    end
                end
                if (sh[S_CL2]) if (bx_idle) begin
                    bx_we <= 1'b1; bx_cm <= 1'b1; bx_key <= 1'b0; bx_sh <= 1'b0; bx_pr <= 1'b0; bx_pd <= 1'b0;
                    bx_eo <= cl_n[0]; bx_c <= cl_z ? pr1 : pr0;
                    bx_wa <= cl_z ? zb[21:1] : tb[21:1];
                    bx_nw <= (cl_n + 23'd1) >> 1;
                    bx_go <= 1'b1; `GO(S_CL2, S_CL3)
                end
                if (sh[S_CL3]) if (bx_idle) begin
                    if (!cl_z && hdr[1]) begin cl_z <= 1'b1; `GO(S_CL3, S_CL2) end
                    else `GO(S_CL3, S_IDLE)
                end

                // ---------------- FILL_RECT : x y w h couleur ----------------
                if (sh[S_FR0]) begin xs <= s0 + s2; ys <= s1 + s3; `GO(S_FR0, S_FR1) end
                if (sh[S_FR1]) begin
                    fx0 <= (s0 < 18'sd0) ? 18'sd0 : s0;   fx1 <= (xs < tW18) ? xs : tW18;
                    fy0 <= (s1 < 18'sd0) ? 18'sd0 : s1;   fy1 <= (ys < tH18) ? ys : tH18;
                    `GO(S_FR1, S_FR2)
                end
                if (sh[S_FR2]) begin fn <= fx1 - fx0; frows <= fy1 - fy0; `GO(S_FR2, S_FR3) end
                if (sh[S_FR3]) begin
                    if (fn <= 18'sd0 || frows <= 18'sd0 || (mono && (fn[3:0] != 4'd8 || ~frows[4]))) begin mono <= 1'b0; `GO(S_FR3, S_IDLE) end
                    else begin mu_ai <= {14'd0, fy0}; mu_bi <= tW; mu_go <= 1'b1; mw_ret <= S_FR4; `GO(S_FR3, S_MW) end
                end
                if (sh[S_FR4]) begin row_a <= tb + mu_p[21:0] + {4'd0, fx0}; rl <= frows; `GO(S_FR4, S_FR5) end
                if (sh[S_FR5]) if (bx_idle) begin
                    bx_we <= 1'b1; bx_cm <= 1'b1; bx_key <= 1'b0; bx_sh <= 1'b0; bx_pr <= 1'b0;
                    bx_pd <= row_a[0]; bx_eo <= row_a[0] ^ fn[0]; bx_c <= pr4;
                    bx_wa <= row_a[21:1];
                    bx_nw <= {5'd0, ({17'd0, row_a[0]} + fn[16:0] + 17'd1) >> 1};
                    bx_go <= 1'b1; grow <= grow + 4'd1;
                    row_a <= row_a + {6'd0, tW}; rl <= rl - 18'sd1;
                    `GO(S_FR5, S_FR6)
                end
                if (sh[S_FR6]) `GO(S_FR6, (rl == 18'sd0) ? S_WD : S_FR5)                 // la ligne suivante du caractère est lue dans la police pendant ce temps

                // ---------------- LINE : x0 y0 x1 y1 couleur (Bresenham de test_cube_emu_model.py:7-21) ----------------
                if (sh[S_LN0]) begin
                    ex <= s2 - s0; ey <= s3 - s1;
                    sxp <= (s0 < s2); syp <= (s1 < s3);
                    lx <= pr0; ly <= pr1;
                    `GO(S_LN0, S_LN1)
                end
                if (sh[S_LN1]) begin
                    ldx <= ex[17] ? -{{2{ex[17]}}, ex} : {{2{ex[17]}}, ex};         // |x1 − x0|
                    ldy <= ey[17] ? {{2{ey[17]}}, ey} : -{{2{ey[17]}}, ey};         // −|y1 − y0|
                    if (ey == 18'sd0 && ex[17:15] == {3{ex[14]}}) begin
                        // ligne horizontale : FILL_RECT de hauteur 1 (rafales, au lieu d'un accès par pixel ; mêmes pixels)
                        if (~sxp) pr0 <= pr2;
                        pr2 <= (ex[17] ? -ex[15:0] : ex[15:0]) + 16'd1; pr3 <= 16'd1; `GO(S_LN1, S_FR0)
                    end else begin mu_ai <= {{16{ly[15]}}, ly}; mu_bi <= tW; mu_go <= 1'b1; mw_ret <= S_LN2; `GO(S_LN1, S_MW) end
                end
                if (sh[S_LN2]) begin
                    lerr <= ldx + ldy;
                    la   <= tb + mu_p[21:0] + {{6{lx[15]}}, lx};
                    lsy  <= syp ? {6'd0, tW} : -{6'd0, tW};
                    lsx  <= sxp ? 22'd1 : 22'h3FFFFF;
                    inr_r <= inr;
                    `GO(S_LN2, S_LP0)
                end
                if (sh[S_LP0]) begin
                    if (!inr_r) `GO(S_LP0, S_LP1)
                    else if (bx_idle) begin
                        bx_we <= 1'b1; bx_cm <= 1'b1; bx_key <= 1'b0; bx_sh <= 1'b0; bx_pr <= 1'b0;
                        bx_pd <= la[0]; bx_eo <= ~la[0]; bx_c <= pr4; bx_wa <= la[21:1]; bx_nw <= 22'd1;
                        bx_go <= 1'b1; `GO(S_LP0, S_LP1)
                    end
                end
                if (sh[S_LP1]) begin
                    if (lx == pr2 && ly == pr3) `GO(S_LP1, S_WD)
                    else begin
                        fxs <= (le2 >= ldy21);               // e2 >= dy : err += dy ; x += sx
                        fys <= (le2 <= ldx21);               // e2 <= dx : err += dx ; y += sy
                        `GO(S_LP1, S_LP2)
                    end
                end
                if (sh[S_LP2]) begin
                    lerr <= lerr + (fxs ? ldy : 20'sd0) + (fys ? ldx : 20'sd0);
                    lx   <= lx + (fxs ? (sxp ? 16'sd1 : -16'sd1) : 16'sd0);
                    ly   <= ly + (fys ? (syp ? 16'sd1 : -16'sd1) : 16'sd0);
                    dla  <= (fxs ? lsx : 22'd0) + (fys ? lsy : 22'd0);
                    `GO(S_LP2, S_LP3)
                end
                if (sh[S_LP3]) begin la <= la + dla; inr_r <= inr; `GO(S_LP3, S_LP0) end

                // ---------------- BLIT : sx sy w h dx dy ----------------
                if (sh[S_BL0]) begin a1 <= -s0; a2 <= -s4; a3 <= sW18 - s0; a4 <= tW18 - s4; `GO(S_BL0, S_BL1) end
                if (sh[S_BL1]) begin m0 <= (a1 < 18'sd0) ? 18'sd0 : a1; m1 <= (s2 < a3) ? s2 : a3; `GO(S_BL1, S_BL2) end
                if (sh[S_BL2]) begin i0 <= (a2 > m0) ? a2 : m0; i1 <= (a4 < m1) ? a4 : m1; `GO(S_BL2, S_BL3) end
                if (sh[S_BL3]) begin
                    nwv <= i1 - i0;
                    a1 <= -s1; a2 <= -s5; a3 <= sH18 - s1; a4 <= tH18 - s5;
                    `GO(S_BL3, S_BL4)
                end
                if (sh[S_BL4]) begin m0 <= (a1 < 18'sd0) ? 18'sd0 : a1; m1 <= (s3 < a3) ? s3 : a3; `GO(S_BL4, S_BL5) end
                if (sh[S_BL5]) begin j0 <= (a2 > m0) ? a2 : m0; j1 <= (a4 < m1) ? a4 : m1; `GO(S_BL5, S_BL6) end
                if (sh[S_BL6]) begin
                    nhv <= j1 - j0; sxs <= s0 + i0; dxs <= s4 + i0; samesurf <= (sb == tb);
                    `GO(S_BL6, S_BL7)
                end
                if (sh[S_BL7]) begin
                    if (nwv <= 18'sd0 || nhv <= 18'sd0) `GO(S_BL7, S_IDLE)
                    else begin
                        rdown <= samesurf & (s5 > s1);               // même surface, vers le bas : lignes de bas en haut
                        rf    <= samesurf & (s4 > s0);               // même surface, vers la droite : segments de droite à gauche
                        `GO(S_BL7, S_BL8)
                    end
                end
                if (sh[S_BL8]) begin
                    rjs <= s1 + (rdown ? j1 - 18'sd1 : j0);
                    rjd <= s5 + (rdown ? j1 - 18'sd1 : j0);
                    sstep <= rdown ? -{6'd0, sW} : {6'd0, sW};
                    dstep <= rdown ? -{6'd0, tW} : {6'd0, tW};
                    rowsl <= nhv; rem <= nwv;
                    `GO(S_BL8, S_BL9)
                end
                if (sh[S_BL9]) begin mu_ai <= {{14{rjs[17]}}, rjs}; mu_bi <= sW; mu_go <= 1'b1; mw_ret <= S_BL10; `GO(S_BL9, S_MW) end
                if (sh[S_BL10]) begin
                    srow <= sb + mu_p[21:0];
                    mu_ai <= {{14{rjd[17]}}, rjd}; mu_bi <= tW; mu_go <= 1'b1; mw_ret <= S_BL11; `GO(S_BL10, S_MW)
                end
                if (sh[S_BL11]) begin drow <= tb + mu_p[21:0]; `GO(S_BL11, S_BS0) end
                // ---- un segment de ligne : lecture de la source dans le tampon, puis écriture ----
                if (sh[S_BS0]) begin seglen <= (rem > SEG_MAX) ? SEG_MAX : rem[10:0]; `GO(S_BS0, S_BS1) end
                if (sh[S_BS1]) begin off <= rf ? (rem - {7'd0, seglen}) : (nwv - rem); `GO(S_BS1, S_BS2) end
                if (sh[S_BS2]) begin sa <= srow + {4'd0, sxs}; da <= drow + {4'd0, dxs}; `GO(S_BS2, S_BS3) end
                if (sh[S_BS3]) begin sa <= sa + {4'd0, off}; da <= da + {4'd0, off}; `GO(S_BS3, S_BS4) end
                if (sh[S_BS4]) if (bx_idle) begin
                    bx_we <= 1'b0; bx_dst <= 1'b0; bx_wa <= sa[21:1]; bx_nw <= {4'd0, bl_sum_r[17:1]};
                    bx_go <= 1'b1; `GO(S_BS4, hdr[1] ? S_BS7 : S_BS5)
                end
                // BLIT transparent (p[1], rapport 16 §15.3) : le segment de DESTINATION est lu à son tour (tampon dmem), avant toute écriture du segment
                if (sh[S_BS7]) if (bx_idle) begin
                    bx_we <= 1'b0; bx_dst <= 1'b1; bx_wa <= da[21:1]; bx_nw <= {4'd0, bl_sum_w[17:1]};
                    bx_go <= 1'b1; `GO(S_BS7, S_BS5)
                end
                if (sh[S_BS5]) if (bx_idle) begin
                    bx_we <= 1'b1; bx_cm <= 1'b0; bx_key <= hdr[0]; bx_tr <= hdr[1];
                    bx_sh <= sa[0] ^ da[0]; bx_pr <= sa[0] & ~da[0];
                    bx_pd <= da[0]; bx_eo <= da[0] ^ seglen[0];
                    bx_wa <= da[21:1]; bx_nw <= {4'd0, bl_sum_w[17:1]};
                    bx_go <= 1'b1; `GO(S_BS5, S_BS6)
                end
                if (sh[S_BS6]) if (bx_idle) begin
                    rem <= rem - {7'd0, seglen};
                    if (rem == {7'd0, seglen}) begin                  // ligne finie
                        srow <= srow + sstep; drow <= drow + dstep; rowsl <= rowsl - 18'sd1; rem <= nwv;
                        `GO(S_BS6, (rowsl == 18'sd1) ? S_IDLE : S_BS0)
                    end else `GO(S_BS6, S_BS0)
                end
        end
    end

    // =========================================================================
    // 3. Exécuteur de rafales : un transfert de bx_nw mots de 32 bits à partir du mot bx_wa
    // =========================================================================
    //  bx_we = 1 : écriture ; la donnée vient soit de bx_c (bx_cm = 1 : couleur constante, 2 pixels par mot), soit du
    //    tampon (bx_cm = 0, BLIT). Masque par moitié : première moitié non écrite si bx_pd = 1 (le premier pixel est à
    //    une adresse A16 impaire), dernière moitié non écrite si bx_eo = 1, moitié = KEY si bx_key.
    //    bx_sh = 1 : les parités source et destination diffèrent : mot écrit = {bas du mot courant, haut du mot précédent} ;
    //    bx_pr = 1 : le décalage utilise le mot SUIVANT (source impaire, destination paire) : un mot est lu d'avance.
    //  bx_we = 0 : lecture dans le tampon (mots dans l'ordre à partir de l'indice 0).
    //  bx_busy = 1 de l'impulsion bx_go jusqu'à ce que TOUS les mots aient été échangés (wreq ou rvalid comptés).
    //  Les rafales : min(mots restants, BURST_MAX, mots restant dans la page de 256 mots). La demande suivante est posée
    //  dès que l'acquittement (ack) de la précédente est vu : le contrôleur n'attend pas.
    reg  [31:0] bmem [0:511];                      // tampon de BLIT : 512 mots de 32 bits (1 BSRAM)
`ifdef IM1_SIM
    integer jj;
    initial for (jj = 0; jj < 512; jj = jj + 1) bmem[jj] = 32'd0;
`endif
    reg         b_busy, b_run, b_we;
    reg  [20:0] bwa;
    reg  [21:0] bwl, bdl;
    reg         bfirst;
    reg  [8:0]  bp, bwp;
    reg  [1:0]  pw;
    reg  [31:0] prv, qb;
    reg  [7:0]  pix_lo;
    reg  [15:0] pix_hi;
    assign bx_busy = b_busy;
    assign pix_cnt = pix_hi;

    wire        adv_i = (pw == 2'd1) & bx_pr;      // avance interne de l'amorçage (lecture du 1er mot du tampon)
    wire        adv   = wreq | adv_i;
    wire [8:0]  bra   = adv ? bp + 9'd1 : bp;      // adresse de lecture du tampon : la tête avance quand un mot part
    // tampon de la destination d'un BLIT transparent (p[1]) : 512 × 32 (1 BSRAM), lu dans l'ordre des mots écrits (dp = mots déjà écrits)
    reg  [31:0] dmem [0:511];
`ifdef IM1_SIM
    integer kk;
    initial for (kk = 0; kk < 512; kk = kk + 1) dmem[kk] = 32'd0;
`endif
    reg  [8:0]  dp;
    reg  [31:0] qd;
    wire [8:0]  dra = wreq ? dp + 9'd1 : dp;
    always @(posedge clk) begin
        if (rvalid & ~bx_dst) bmem[bwp] <= rdata;
        if (rvalid &  bx_dst) dmem[bwp] <= rdata;
        qb <= bmem[bra];
        qd <= dmem[dra];
    end

    wire [8:0]  room = 9'd256 - {1'b0, bwa[7:0]};
    wire [8:0]  lcap = (room < BURST_MAX) ? room : BURST_MAX;
    wire [8:0]  lnew = (bwl < {13'd0, lcap}) ? bwl[8:0] : lcap;

    wire [31:0] o32   = bx_sh ? {qb[15:0], prv[31:16]} : qb;
    // transparence 50 % : moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1) (chaque composante RGB565 sans retenue vers sa voisine) ;
    // la source o32 (alignée sur les mots de destination, KEY testée sur elle) est moyennée avec le mot de destination déjà lu (qd)
    wire [31:0] t32   = {{1'b0, o32[31:17] & 15'h7BEF} + {1'b0, qd[31:17] & 15'h7BEF}, {1'b0, o32[15:1] & 15'h7BEF} + {1'b0, qd[15:1] & 15'h7BEF}};
    // caractère : gsh = les pixels qui restent, le premier au bit 9 (un bit de plus devant si l'adresse de départ est impaire)
    reg  [9:0]  gsh;
    wire [31:0] d32   = mono ? {gsh[8] ? gfg : gbg, gsh[9] ? gfg : gbg} : bx_cm ? {bx_c, bx_c} : bx_tr ? t32 : o32;
    wire        km0   = (bx_key & ~bx_cm & (o32[15:0]  == st_key)) | (mono & gtr & ~gsh[9]);
    wire        km1   = (bx_key & ~bx_cm & (o32[31:16] == st_key)) | (mono & gtr & ~gsh[8]);
    wire        lastw = (bdl == 22'd1);
    assign lt_l = lastw;
    wire        mk0   = (bfirst & bx_pd) | km0;
    wire        mk1   = (lastw & bx_eo) | km1;
    reg         wreq_d;                            // wreq d'il y a un cycle : wmask contient alors le masque de ce mot
    wire [1:0]  incr  = wreq_d ? ({1'b0, ~wmask[0]} + {1'b0, ~wmask[1]}) : 2'd0;     // mots de 16 bits écrits (GFX_PIX)
    wire [8:0]  lo_sum = {1'b0, pix_lo} + {7'd0, incr} + {7'd0, pix_add};     // pix_add : mots écrits par TRI_2D (jamais en même temps)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            b_busy <= 1'b0; b_run <= 1'b0; b_we <= 1'b0; req <= 1'b0; we <= 1'b0; addr <= 21'd0; len <= 9'd1;
            bwa <= 21'd0; bwl <= 22'd0; bdl <= 22'd0; bfirst <= 1'b0; bp <= 9'd0; bwp <= 9'd0; dp <= 9'd0; pw <= 2'd0; gsh <= 10'd0;
            prv <= 32'd0; wdata <= 32'd0; wmask <= 2'b11; wreq_d <= 1'b0; pix_lo <= 8'd0; pix_hi <= 16'd0;
        end else begin
            // ---- GFX_PIX ----
            wreq_d <= wreq;
            pix_lo <= lo_sum[7:0];
            if (rd_pix) pix_hi <= {15'd0, lo_sum[8]};
            else        pix_hi <= pix_hi + {15'd0, lo_sum[8]};
            // ---- demande en cours ----
            if (ack) req <= 1'b0;
            if (bx_go) gsh <= bx_pd ? {1'b0, gq, 1'b0} : {gq, 2'b00}; else if (wreq) gsh <= {gsh[7:0], 2'b00};
            if (bx_go) begin
                b_busy <= 1'b1; b_we <= bx_we; bwa <= bx_wa; bwl <= bx_nw; bdl <= bx_nw; bfirst <= 1'b1;
                bp <= 9'd0; bwp <= 9'd0; dp <= 9'd0;
                if (bx_we && !bx_cm) begin b_run <= 1'b0; pw <= 2'd2; end      // amorçage du tampon
                else b_run <= 1'b1;
            end else begin
                if (pw != 2'd0) begin
                    pw <= pw - 2'd1;
                    if (pw == 2'd1) b_run <= 1'b1;
                end
                // émission des rafales
                if (b_run && bwl != 22'd0 && !req) begin
                    req <= 1'b1; we <= b_we; addr <= bwa; len <= lnew;
                    bwa <= bwa + {12'd0, lnew}; bwl <= bwl - {13'd0, lnew};
                end
                // fin : plus rien à demander, plus rien à échanger
                if (b_busy && b_run && bwl == 22'd0 && !req && bdl == 22'd0) b_busy <= 1'b0;
            end
            // ---- tampon : la tête avance à chaque mot envoyé (et à l'amorçage) ----
            if (adv) begin bp <= bp + 9'd1; prv <= qb; end
            if (rvalid) begin bwp <= bwp + 9'd1; bdl <= bdl - 22'd1; end
            // ---- mot d'écriture demandé par le contrôleur : présenté au cycle suivant (rapport : en-tête de sdram_gfx.v) ----
            if (wreq) begin
                dp <= dp + 9'd1;
                wdata <= d32; wmask <= {mk1, mk0};
                bfirst <= 1'b0; bdl <= bdl - 22'd1;
            end
        end
    end
endmodule
