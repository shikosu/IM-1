// =============================================================================
//  IM-1 — CARTE GRAPHIQUE : TRI_2D, triangle en coordonnées d'écran (rapport 16 §10.3, §11 ; étape 6)
// =============================================================================
//  Deux modules :
//    im1gfx_div   diviseur séquentiel exact (1 bit par cycle) pour les gradients du §11.3
//    im1gfx_tri   tout TRI_2D et TRI_TEX : rejets (§11.2), setup (§11.3), parcours de la boîte, test Z (§11.4), écriture par travées
//    im1gfx_texmem   mémoire de texture 4 096 × 16 (étape 9b, 4 BSRAM), instanciée dans im1gfx_tri
//
//  Le moteur de commandes (moteur_gfx.v) lit les 12 mots de la commande (18 pour TRI_TEX) dans la FIFO et les passe à ce module (tw_we /
//  tw_i / tw_d), puis lance (go) et attend la fin (busy = 0). Pendant le dessin l'interpréteur ne fait rien : ce module
//  est le client n°2 de l'arbitre SDRAM à sa place (la sélection est faite dans gfx_ref.v, signal busy).
//
//  Référence bit à bit : outils/gfx_model.py, Moteur(tri_2d = True) (règles R11-R20 de sa docstring).
//
//  1. DÉROULEMENT
//     D = (x1-x0)(y2-y0) - (x2-x0)(y1-y0)         2 multiplications 18×18 signées (primitives MULT18X18 déduites par la synthèse)
//     D = 0, ou D < 0 avec élimination des faces arrière (SET_STATE[3]) : rejet (impulsion rej : GFX_REJ + 1) ; sinon, D < 0 :
//     échange des sommets 1 et 2 (x, y, z ET couleur) et D := -D.
//     Boîte englobante découpée à la cible ; vide (px_min > px_max ou py_min > py_max, cible vide) : fin SANS rejet.
//     Setup, par paires de multiplications (2 multiplieurs, un résultat tous les cycles, aucune multiplication par pixel) :
//        E_i(origine de la boîte) (3 arêtes), py_min × W (adresse de la 1re ligne),
//        numérateurs Nx_u = (u1-u0)·A1 + (u2-u0)·A2 et Ny_u = (u1-u0)·B1 + (u2-u0)·B2 (u = z, et R8 V8 B8 si Gouraud),
//        gradients gx_u = floor(Nx_u · 2^20 / D), gy_u idem avec Ny_u, ramenés à 48 bits (wrap48) : 8 diviseurs EN PARALLÈLE
//        (un par gradient, 53 cycles pour z, 45 pour une couleur), puis les origines
//        o_u = u0·65 536 + ((gx_u·(16·px_min+8-x0) + gy_u·(16·py_min+8-y0)) >> 4) modulo 2^48 (3 × 2 produits partiels 18×18).
//     Parcours, ligne par ligne, de px_min vers la droite : les 3 fonctions d'arête E_i et les 4 attributs sont tenus à jour par
//     additions (16·A_i par pixel, 16·B_i par ligne, gx_u, gy_u) ; l'intérieur d'une ligne est un seul segment (triangle convexe) :
//     le parcours s'arrête au premier pixel dehors qui suit. Les pixels du segment (couleur et Z) sont mis dans 2 tampons
//     (« pairs » et « impairs » : parité de l'adresse A16 du pixel), par travées de 254 pixels au plus.
//     Une travée est ensuite : lue en Z (si test Z), lue en couleur (si transparence, 9e), écrite en couleur, écrite en Z (si écriture Z), en rafales de ≤ BURST_MAX
//     mots de 32 bits dans une page. Le test z_pixel > Z_tampon (strict) est fait pendant l'écriture : un pixel qui ne passe pas
//     est masqué (DQM), donc ni écrit ni compté dans GFX_PIX.
//
//  2. LARGEURS (R18 du modèle, vérifiées au banc)
//     D : |D| < 2^33 (34 bits signés) ; E_i : < 2^34 en valeur absolue dans la boîte (38 bits retenus) ; numérateur |N| < 2^33
//     pour z (17 bits × 17 bits × 2), < 2^25 pour une couleur ; × 2^20 : 53 et 45 bits ; reste du diviseur < D : 33 bits ;
//     gradients 48 bits ; attributs 48 bits (wrap48 naturel de l'addition) ; valeur du pixel = u >> 16 saturée à [0, 65 535] ou [0, 255].
//
//  3. MÉMOIRES : tampons ME, MO (128 mots × 32 : {Z du pixel, couleur}, pixels d'adresse paire / impaire), ZOLD (128 × 32 :
//     le mot de SDRAM lu au plan Z) et COLD (idem pour la couleur de la cible, transparence 9e), 4 blocs BSRAM. Travée : pixel k → case p + k (p = parité de l'adresse du 1er pixel) ; mot m = cases 2m, 2m+1,
//     comme les mots de 32 bits de la SDRAM (bits 15-0 = adresse A16 paire).
//
//  4. COÛT (mesuré au banc, cycles de clk_core, triangle rectangle de jambe L pixels ; boîte ≈ 2 × pixels) :
//     setup (de l'en-tête au 1er pixel) : 79 cycles en ombrage plat, 88 en Gouraud (quelques cycles de plus si D < 0 : sommets échangés) ;
//     puis par ligne de la boîte 2 cycles + 1 par pixel parcouru, et par travée 3 rafales (Z lu, couleur, Z écrit) d'environ
//     10 cycles de gestion chacune en plus des mots.
//        10 pixels  : 144 cycles sans Z, 240 avec Z, 249 avec Z + Gouraud      (74,25 MHz : 5,3 / 3,2 / 3,1 Mpixels/s)
//        98 pixels  : 392 / 777 / 786                                          (18,7 / 9,4 / 9,3 Mpixels/s)
//        1018 pixels: 2 149 / 4 138 / 4 148                                    (35,2 / 18,3 / 18,2 Mpixels/s)
//     (Mpixels/s = pixels dessinés du triangle ; avec Z chaque pixel écrit 2 mots). Pas d'écart avec le modèle de coût
//     (COST_TRI_PIXEL = 2,2 cycles par pixel de la boîte) ; setup 79 à 88 cycles (COST_TRI_SETUP = 88 dans outils/gfx_card.py).
//  5. Fréquence : 88 MHz sur clk_core (720p) / 85 MHz (480p), marge de +2 ns à 74,25 MHz ; logique 51 %, 2 MULT18X18 + 8 ALU54D.
//
//  6. ÉTAPE 9 (rapport 16 §15, références : outils/gfx_model.py Moteur(tex = True), règles R32-R42)
//     9a TRAMAGE (SET_STATE[4], latché au départ dans dith) : d = BAYER[py & 3][px & 3] ajouté avant la troncature en RGB565 des pixels
//        dont la couleur passe par R8, V8, B8 (Gouraud ou texture : usec) ; un triangle plat non texturé garde c0 ; bit 4 = 0 : inchangé.
//     9b TEXTURES : TRI_TEX (0x16, 18 mots, tx = 1 avec go) = TRI_2D avec 2 attributs de plus, u et v (6 attributs, 12 diviseurs en
//        parallèle ; mêmes largeurs que z), échange des sommets 1-2 avec u et v. Le pixel passe par un pipeline de 4 étages (voir
//        « couleur du pixel ») : adresse du texel (u >> 8 et v >> 8 masqués par W - 1 et H - 1), lecture de im1gfx_texmem, modulation
//        (T8 × (C8 + 1)) >> 8 par 3 multiplications 8 × 9, tramage, RGB565. Sans texture T8 = 255 : le produit rend C8 (identité), donc le
//        Gouraud et le tramage passent par le même chemin. LOAD_TEX (0x15) est exécuté par le moteur de commandes (moteur_gfx.v) qui
//        range les mots lus dans la mémoire de texture (lt_start / lt_pd / lt_v) ; W = 8 << tx_wl, H = 8 << tx_hl.
//        Le setup coûte 92 cycles (plat) ou 96 (Gouraud) au lieu de 81 / 90 : 4 numérateurs et 4 origines de plus, 4 diviseurs de plus
//        qui tournent en parallèle ; le parcours coûte le même nombre de cycles par pixel qu'un TRI_2D.
//
//     9e TRANSPARENCE 50 % (SET_STATE[5], latché au départ dans tr ; rapport 16 §15.3) : moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1).
//        Pour chaque pixel qui passe le test Z, la couleur écrite est moy(couleur calculée, couleur présente dans la cible). Le matériel lit donc
//        toute la travée de la cible (phase fph = 3, une rafale de plus par travée, dans COLD) avant l'écriture de la couleur ; la moyenne est faite
//        au moment de la sortie du mot (wdata, phase 1) : {moy(qO, qC haut), moy(qE, qC bas)} ; le masque (test Z, bords de la travée) ne change pas : un
//        pixel qui échoue au test Z n'est pas écrit (la lecture, elle, porte sur toute la travée : un mot de SDRAM = 2 pixels). Ordre des phases : 0 lecture Z, 3 lecture couleur,
//        1 écriture couleur, 2 écriture Z. Bit 5 à 0 : tr = 0, les phases et les mots sont ceux de 9b. Coût : une rafale de plus par travée (voir §15.3 du rapport).
// =============================================================================
`timescale 1ns/1ps

// -----------------------------------------------------------------------------
//  Diviseur séquentiel : q = floor( N · 2^20 / den ) modulo 2^48, N signé (35 bits au plus) donné par sa valeur absolue ou son
//  complément à 1, den sur 33 bits (> 0, tenu par l'appelant pendant toute la division). NM + 20 cycles après start ;
//  quand done = 1, q (= le registre num) est le gradient, 48 bits signés.
//  Division restaurante, 1 bit par cycle, le quotient entre par le bas du registre du numérateur (aucun registre en plus).
//  N < 0 : floor(N·2^20/d) = -ceil(x/d) avec x = -N·2^20, = ~floor((x-1)/d) ; x - 1 = {~N, 20 uns} : on divise ce nombre et les
//  bits du quotient entrent COMPLÉMENTÉS (neg = 1, mag = ~N) : pas de négation à la fin.
// -----------------------------------------------------------------------------
module im1gfx_div #(
    parameter integer NM = 33
) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         clr,
    input  wire         start,
    input  wire [32:0]  den,
    input  wire [32:0]  mag,
    input  wire         neg,
    output reg          done,
    output wire [47:0]  q
);
    localparam integer NB = NM + 20;
    localparam integer NW = (NB < 48) ? 48 : NB;
    reg  [NW-1:0] num;                         // numérateur (poids fort en tête), puis quotient (= résultat)
    reg  [32:0]   rem;
    reg           ng, busy;
    reg  [6:0]    cnt;
    wire [33:0]   t   = {rem, num[NB-1]};
    wire [34:0]   df  = {1'b0, t} - {2'b00, den};
    wire          ge  = ~df[34];               // t >= den
    assign q = num[47:0];
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            num <= {NW{1'b0}}; rem <= 33'd0; ng <= 1'b0; busy <= 1'b0; cnt <= 7'd0; done <= 1'b0;
        end else begin
            if (clr) done <= 1'b0;
            if (start) begin
                num <= {{(NW-NB){1'b0}}, mag[NM-1:0], {20{neg}}}; rem <= 33'd0; ng <= neg; cnt <= NB; busy <= 1'b1; done <= 1'b0;
            end else if (busy) begin
                if (ge) rem <= df[32:0]; else rem <= t[32:0];
                num <= {num[NW-2:0], ge ^ ng};
                cnt <= cnt - 7'd1;
                if (cnt == 7'd1) begin busy <= 1'b0; done <= 1'b1; end
            end
        end
endmodule


// -----------------------------------------------------------------------------
//  TRI_2D
// -----------------------------------------------------------------------------
module im1gfx_tri #(
    parameter integer BURST_MAX = 64         // mots de 32 bits au plus par rafale (comme le moteur 2D)
) (
    input  wire         clk,                 // clk_core
    input  wire         rst_n,               // reset du BUS
    // ---- les 12 mots de la commande (x0 y0 z0 c0 x1 y1 z1 c1 x2 y2 z2 c2), venant de l'interpréteur ----
    input  wire         tw_we,
    input  wire [4:0]   tw_i,                // indice du mot : 0-11 = x y z c de chaque sommet, 12-17 = u0 v0 u1 v1 u2 v2 (TRI_TEX)
    input  wire [15:0]  tw_d,
    input  wire         tx,                  // avec go : TRI_TEX (étape 9b) ; 0 : TRI_2D
    input  wire         go,                  // impulsion : dessiner
    output wire         busy,                // 1 de go + 1 cycle jusqu'à la fin de toutes les rafales
    // ---- contexte du moteur ----
    input  wire [5:0]   st,                  // SET_STATE : [0] test Z, [1] écriture Z, [2] Gouraud, [3] faces arrière, [4] tramage (§15.1), [5] transparence 50 % (§15.3)
    input  wire [21:0]  tb,                  // base de la cible couleur (A16)
    input  wire [21:0]  zb,                  // base du plan Z
    input  wire [15:0]  tW,                  // largeur et hauteur de la cible couleur
    input  wire [15:0]  tH,
    // ---- texture (étape 9b) : taille de la texture chargée, et écriture de la mémoire par LOAD_TEX (mots lus dans rdata) ----
    input  wire [1:0]   tx_wl,               // W = 8 << tx_wl
    input  wire [1:0]   tx_hl,               // H = 8 << tx_hl
    input  wire         lt_start,            // impulsion : début d'un LOAD_TEX
    input  wire         lt_pd,               // l'adresse A16 du texel (0, 0) est impaire
    input  wire         lt_v,                // un mot de 32 bits de la texture est dans rdata
    // ---- compteurs ----
    output reg          rej,                 // impulsion : triangle rejeté (GFX_REJ + 1)
    output reg  [1:0]   pix_add,             // mots de 16 bits écrits (GFX_PIX), 1 cycle après le mot
    // ---- client de la SDRAM (interface : en-tête de sdram_gfx.v) ----
    output reg          req,
    output reg          we,
    output reg  [20:0]  addr,
    output reg  [8:0]   len,
    input  wire         ack,
    input  wire         wreq_in,             // impulsions du client n°2 : ignorées hors dessin (elles sont celles de l'interpréteur)
    output reg  [31:0]  wdata,
    output reg  [1:0]   wmask,
    input  wire         rvalid_in,
    input  wire [31:0]  rdata
);
    reg         act;                          // dessin en cours (= busy) : un seul bascule, pour la sélection du client de l'arbitre
    assign busy = act;
    wire wreq   = wreq_in   & act;
    wire rvalid = rvalid_in & act;

    // =========================================================================
    // Sommets
    // =========================================================================
    reg  [15:0] vx0, vy0, vz0, vc0, vx1, vy1, vz1, vc1, vx2, vy2, vz2, vc2;
    reg  [15:0] vu0, vv0, vu1, vv1, vu2, vv2;      // coordonnées de texture (TRI_TEX, 1/256 de texel)
    wire        swap_v;                       // échanger les sommets 1 et 2 (D < 0, faces arrière gardées) : dans le cycle M_REJ
    always @(posedge clk) begin
        if (tw_we) begin
            case (tw_i)
                5'd0:  vx0 <= tw_d;  5'd1:  vy0 <= tw_d;  5'd2:  vz0 <= tw_d;  5'd3:  vc0 <= tw_d;
                5'd4:  vx1 <= tw_d;  5'd5:  vy1 <= tw_d;  5'd6:  vz1 <= tw_d;  5'd7:  vc1 <= tw_d;
                5'd8:  vx2 <= tw_d;  5'd9:  vy2 <= tw_d;  5'd10: vz2 <= tw_d;  5'd11: vc2 <= tw_d;
                5'd12: vu0 <= tw_d;  5'd13: vv0 <= tw_d;  5'd14: vu1 <= tw_d;  5'd15: vv1 <= tw_d;
                5'd16: vu2 <= tw_d;  5'd17: vv2 <= tw_d;
                default: ;
            endcase
        end else if (swap_v) begin
            vx1 <= vx2; vy1 <= vy2; vz1 <= vz2; vc1 <= vc2;
            vx2 <= vx1; vy2 <= vy1; vz2 <= vz1; vc2 <= vc1;
            vu1 <= vu2; vv1 <= vv2; vu2 <= vu1; vv2 <= vv1;
        end
    end
    wire signed [17:0] x0s = {{2{vx0[15]}}, vx0}, y0s = {{2{vy0[15]}}, vy0};
    wire signed [17:0] x1s = {{2{vx1[15]}}, vx1}, y1s = {{2{vy1[15]}}, vy1};
    wire signed [17:0] x2s = {{2{vx2[15]}}, vx2}, y2s = {{2{vy2[15]}}, vy2};

    // composante u (0 = z, 1 = R8, 2 = V8, 3 = B8, 4 = u de texture, 5 = v de texture) du sommet k, sur 18 bits (positive)
    function [7:0] c8;
        input [15:0] c;
        input [1:0]  u;
        case (u)
            2'd1:    c8 = {c[15:11], c[15:13]};      // R8 = {R5, R5[4:2]}
            2'd2:    c8 = {c[10:5],  c[10:9]};       // V8 = {V6, V6[5:4]}
            default: c8 = {c[4:0],   c[4:2]};        // B8 = {B5, B5[4:2]}
        endcase
    endfunction
    function signed [17:0] comp;
        input [2:0] u;
        input [1:0] k;
        reg [15:0] z, c, tu, tv;
        begin
            z  = (k == 2'd0) ? vz0 : (k == 2'd1) ? vz1 : vz2;
            c  = (k == 2'd0) ? vc0 : (k == 2'd1) ? vc1 : vc2;
            tu = (k == 2'd0) ? vu0 : (k == 2'd1) ? vu1 : vu2;
            tv = (k == 2'd0) ? vv0 : (k == 2'd1) ? vv1 : vv2;
            comp = (u == 3'd0) ? {2'b00, z} : (u == 3'd4) ? {2'b00, tu} : (u == 3'd5) ? {2'b00, tv} : {10'd0, c8(c, u[1:0])};
        end
    endfunction
    function signed [17:0] chunk;             // tranche k de 16 bits d'un gradient (poids fort : signée)
        input [47:0] g;
        input [1:0]  k;
        case (k)
            2'd0:    chunk = {2'b00, g[15:0]};
            2'd1:    chunk = {2'b00, g[31:16]};
            default: chunk = {{2{g[47]}}, g[47:32]};
        endcase
    endfunction
    function [15:0] clz;
        input [47:0] u;
        clz = u[32] ? 16'd0 : u[31:16];
    endfunction
    function [7:0] clc;
        input [47:0] u;
        clc = u[24] ? 8'd0 : u[23:16];
    endfunction
    // =========================================================================
    // Multiplieurs : 2 × (18×18 signé) puis somme ou différence, 3 étages (opérandes, produits, somme)
    // =========================================================================
    reg signed [17:0] ma, mb, mc, md;
    reg signed [35:0] pa, pb;
    reg signed [36:0] ps;
    reg  [7:0]  tg0, tg1, tg2;                // étiquette de l'opération qui voyage avec les étages ({genre[2:0], f[4:0]})
    reg         sb0, sb1;                     // 1 : différence
    always @(posedge clk) begin
        pa <= ma * mb;
        pb <= mc * md;
        ps <= sb1 ? ({pa[35], pa} - {pb[35], pb}) : ({pa[35], pa} + {pb[35], pb});
    end
    localparam [2:0] TK_D = 3'd1, TK_E = 3'd2, TK_ROW = 3'd3, TK_N = 3'd4, TK_O = 3'd5;

    // =========================================================================
    // État principal
    // =========================================================================
    localparam [3:0]
        M_IDLE = 4'd0,  M_AB  = 4'd1,  M_D    = 4'd2,  M_DW  = 4'd3,  M_REJ = 4'd4,  M_BOX = 4'd5,  M_BOX2 = 4'd6,
        M_SET  = 4'd7,  M_R0  = 4'd8,  M_WALK = 4'd9,  M_FL  = 4'd10, M_RE  = 4'd11, M_FIN = 4'd12;
    reg  [3:0]  m;
    reg         gour, cull, ztest, zwr, sw2, dith, tex, usec, tr;      // usec : la couleur passe par R8, V8, B8 (Gouraud ou texture)
    reg  [1:0]  wc;
    reg  signed [35:0] Dreg;
    reg         dz, dn;
    assign swap_v = (m == M_REJ) & ~dz & dn & ~cull;
    reg  signed [17:0] Ar0, Br0, Ar1, Br1, Ar2, Br2;
    reg  signed [15:0] bxmin, bxmax, bymin, bymax;
    reg  signed [12:0] pxmin, pxmax, pymin, pymax;
    reg  [3:0]  ph;
    reg  [3:0]  sp;
    reg  [2:0]  ou;
    reg  [1:0]  ok;
    reg  [37:0] acc;                          // somme des produits partiels de l'origine (modulo 2^52)
    reg         fin_v;
    reg  [2:0]  fin_u;
    reg  [32:0] urow0 /* synthesis syn_dspstyle = "dsp" */;
    reg  [32:0] urow4 /* synthesis syn_dspstyle = "dsp" */;
    reg  [32:0] urow5 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] urow1 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] urow2 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] urow3 /* synthesis syn_dspstyle = "dsp" */;
   // attributs au début de la ligne (z, R8, V8, B8, u, v)
    reg  [32:0] ucur0 /* synthesis syn_dspstyle = "dsp" */;
    reg  [32:0] ucur4 /* synthesis syn_dspstyle = "dsp" */;
    reg  [32:0] ucur5 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] ucur1 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] ucur2 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] ucur3 /* synthesis syn_dspstyle = "dsp" */;
   // attributs au pixel courant
    reg  signed [32:0] er0, er1, er2;         // E_i au début de la ligne
    reg  signed [32:0] ec0, ec1, ec2;         // E_i au pixel courant
    reg  [21:0] rowoff, rx;                   // adresses A16 du pixel 0 de la ligne courante (couleur, Z)
    reg  signed [12:0] py, px;
    reg         seen, cstart, more;
    reg  [8:0]  cn;                           // pixels de la travée en cours
    reg  [7:0]  slot;                         // prochaine case
    reg  [11:0] xs;                           // px du 1er pixel de la travée
    reg         pp;                           // parité de l'adresse du 1er pixel
    // diviseurs
    reg  [11:0] dstart;
    reg  [32:0] dnum;
    reg         dneg;
    wire [11:0] ddone;
    wire [575:0] gq;                          // gq[96u +: 48] = gx_u ; gq[96u + 48 +: 48] = gy_u (u = z, R8, V8, B8, u, v)
    wire [47:0] gx0 = gq[47:0],    gy0 = gq[95:48],   gx1 = gq[143:96],  gy1 = gq[191:144];
    wire [47:0] gx2 = gq[239:192], gy2 = gq[287:240], gx3 = gq[335:288], gy3 = gq[383:336];
    wire [47:0] gx4 = gq[431:384], gy4 = gq[479:432], gx5 = gq[527:480], gy5 = gq[575:528];
    genvar gi;
    generate for (gi = 0; gi < 12; gi = gi + 1) begin: dv
        im1gfx_div #(.NM((gi < 2 || gi >= 8) ? 33 : 25)) d (
            .clk(clk), .rst_n(rst_n), .clr(go), .start(dstart[gi]), .den(Dreg[32:0]), .mag(dnum), .neg(dneg),
            .done(ddone[gi]), .q(gq[48*gi +: 48])
        );
    end endgenerate

    // ---- arithmétique de la boîte et des origines ----
    wire signed [17:0] sx0 = $signed({pxmin[12], pxmin, 4'b0000}) + 18'sd8;     // 16 × px_min + 8
    wire signed [17:0] sy0 = $signed({pymin[12], pymin, 4'b0000}) + 18'sd8;
    wire signed [17:0] ox  = sx0 - x0s;
    wire signed [17:0] oy  = sy0 - y0s;
    wire signed [17:0] bxn = {{2{bxmin[15]}}, bxmin}, bxx = {{2{bxmax[15]}}, bxmax};
    wire signed [17:0] byn = {{2{bymin[15]}}, bymin}, byx = {{2{bymax[15]}}, bymax};
    wire signed [17:0] t_pxmin = (bxn + 18'sd7) >>> 4;
    wire signed [17:0] t_pxmax = (bxx - 18'sd8) >>> 4;
    wire signed [17:0] t_pymin = (byn + 18'sd7) >>> 4;
    wire signed [17:0] t_pymax = (byx - 18'sd8) >>> 4;
    // W-1 et H-1 : registres remis à jour à chaque cycle (tW et tH ne changent qu'avec SET_TARGET, bien avant le départ d'un
    // triangle : 12 mots de FIFO à 2 cycles chacun) ; sort le chemin tW -> comparaison -> pxmax du chemin critique
    reg signed [17:0] wm1, hm1;
    always @(posedge clk) begin wm1 <= {2'b00, tW} - 18'sd1; hm1 <= {2'b00, tH} - 18'sd1; end
    // min et max de 3 valeurs avec les 3 mêmes comparaisons
    wire xl01 = $signed(vx0) < $signed(vx1), xl02 = $signed(vx0) < $signed(vx2), xl12 = $signed(vx1) < $signed(vx2);
    wire yl01 = $signed(vy0) < $signed(vy1), yl02 = $signed(vy0) < $signed(vy2), yl12 = $signed(vy1) < $signed(vy2);
    wire [15:0] xmin_n = xl01 ? (xl02 ? vx0 : vx2) : (xl12 ? vx1 : vx2);
    wire [15:0] xmax_n = ~xl01 ? (~xl02 ? vx0 : vx2) : (~xl12 ? vx1 : vx2);
    wire [15:0] ymin_n = yl01 ? (yl02 ? vy0 : vy2) : (yl12 ? vy1 : vy2);
    wire [15:0] ymax_n = ~yl01 ? (~yl02 ? vy0 : vy2) : (~yl12 ? vy1 : vy2);

    // ---- parcours ----
    wire signed [21:0] sa0 = Ar0 <<< 4, sa1 = Ar1 <<< 4, sa2 = Ar2 <<< 4;      // 16 A_i : pas par pixel
    wire signed [21:0] sb_0 = Br0 <<< 4, sb_1 = Br1 <<< 4, sb_2 = Br2 <<< 4;   // 16 B_i : pas par ligne
    wire tl0 = (Ar0 > 18'sd0) | ((Ar0 == 18'sd0) & (Br0 > 18'sd0));
    wire tl1 = (Ar1 > 18'sd0) | ((Ar1 == 18'sd0) & (Br1 > 18'sd0));
    wire tl2 = (Ar2 > 18'sd0) | ((Ar2 == 18'sd0) & (Br2 > 18'sd0));
    wire in0 = (ec0 > 33'sd0) | ((ec0 == 33'sd0) & tl0);
    wire in1 = (ec1 > 33'sd0) | ((ec1 == 33'sd0) & tl1);
    wire in2 = (ec2 > 33'sd0) | ((ec2 == 33'sd0) & tl2);
    wire inside = in0 & in1 & in2;
    reg  pxo;                                 // = (px > pxmax), calculé un cycle plus tôt (sort le comparateur du chemin critique px -> ucur)
    wire pxover = pxo;
    wire        par   = tb[0] ^ rowoff[0] ^ px[0];
    wire [7:0]  wslot = cstart ? slot : {7'd0, par};
    // ---- couleur du pixel : pipeline de 4 étages (un pixel par cycle) ----
    //  P0 (cycle du parcours, valeurs de ucur du pixel px, py)  : z, couleur 8 bits C8, indice du tramage, indice du texel
    //  P1                                                       : adresse du texel dans la mémoire de texture (11 bits)
    //  P2 (texel lu)                                            : T8 × (C8 + 1), 3 multiplications 8 × 9 (sans texture : T8 = 255, le produit rend C8)
    //  P3                                                       : produit >> 8, tramage (§15.1), RGB565, écriture dans ME / MO
    //  Un pixel est donc écrit 3 cycles après le parcours ; la 1re lecture des tampons a lieu au moins 6 cycles après le dernier pixel.
    wire [15:0] zpix  = clz(ucur0);
    wire [7:0]  r8 = clc(ucur1), g8 = clc(ucur2), b8 = clc(ucur3);
    wire [7:0]  cr0 = gour ? r8 : c8(vc0, 2'd1), cg0 = gour ? g8 : c8(vc0, 2'd2), cb0 = gour ? b8 : c8(vc0, 2'd3);
    // tramage de Bayer 4×4 (rapport 16 §15.1, SET_STATE[4]) : d = BAYER[py & 3][px & 3] ; px, py = le pixel dont on écrit la valeur
    // dans les tampons (le pixel courant du parcours : ucur est la valeur de CE pixel), R5 = min(31, (R8 + (d >> 1)) >> 3),
    // V6 = min(63, (V8 + (d >> 2)) >> 2), B5 = min(31, (B8 + (d >> 1)) >> 3) ; sans le bit 4 : R8 >> 3, V8 >> 2, B8 >> 3 (inchangé)
    function [3:0] bayer;
        input [1:0] y;
        input [1:0] x;
        case ({y, x})
            4'h0: bayer = 4'd0;   4'h1: bayer = 4'd8;   4'h2: bayer = 4'd2;   4'h3: bayer = 4'd10;
            4'h4: bayer = 4'd12;  4'h5: bayer = 4'd4;   4'h6: bayer = 4'd14;  4'h7: bayer = 4'd6;
            4'h8: bayer = 4'd3;   4'h9: bayer = 4'd11;  4'hA: bayer = 4'd1;   4'hB: bayer = 4'd9;
            4'hC: bayer = 4'd15;  4'hD: bayer = 4'd7;   4'hE: bayer = 4'd13;  default: bayer = 4'd5;
        endcase
    endfunction
    // indice du texel (9b, §15.2) : tu = (u >> 8) & (W - 1), tv = (v >> 8) & (H - 1), texel = tv · W + tu (W = 8 << tx_wl)
    wire [15:0] upix  = clz(ucur4), vpix = clz(ucur5);
    reg  [5:0]  tumask, tvmask;
    always @(*) begin
        case (tx_wl)
            2'd0:    tumask = 6'b000111;
            2'd1:    tumask = 6'b001111;
            2'd2:    tumask = 6'b011111;
            default: tumask = 6'b111111;
        endcase
        case (tx_hl)
            2'd0:    tvmask = 6'b000111;
            2'd1:    tvmask = 6'b001111;
            2'd2:    tvmask = 6'b011111;
            default: tvmask = 6'b111111;
        endcase
    end
    wire [5:0]  tuu   = upix[13:8] & tumask;
    wire [5:0]  tvv   = vpix[13:8] & tvmask;
    reg  [11:0] tidx;
    always @(*) begin
        case (tx_wl)
            2'd0:    tidx = {3'd0, tvv, 3'd0} | {6'd0, tuu};
            2'd1:    tidx = {2'd0, tvv, 4'd0} | {6'd0, tuu};
            2'd2:    tidx = {1'd0, tvv, 5'd0} | {6'd0, tuu};
            default: tidx = {tvv, 6'd0} | {6'd0, tuu};
        endcase
    end
    // P1
    reg         p1_we, p1_tx;
    reg  [7:0]  p1_slot, p1_cr, p1_cg, p1_cb;
    reg  [15:0] p1_z;
    reg  [3:0]  p1_d;
    reg  [11:0] p1_ti;
    // P2
    reg         p2_we, p2_tx, p2_par;
    reg  [7:0]  p2_slot;
    reg  [8:0]  p2_cr, p2_cg, p2_cb;                    // C8 + 1
    reg  [15:0] p2_z;
    reg  [3:0]  p2_d;
    wire [15:0] tq_e, tq_o;                             // texels lus (mémoire de texture, pair / impair), valables en P2
    wire [15:0] tq    = p2_par ? tq_o : tq_e;
    wire [7:0]  t8r   = p2_tx ? {tq[15:11], tq[15:13]} : 8'd255;       // T8 (recopie des bits de poids fort, §7.2) ; 255 : le produit rend C8
    wire [7:0]  t8g   = p2_tx ? {tq[10:5],  tq[10:9]}  : 8'd255;
    wire [7:0]  t8b   = p2_tx ? {tq[4:0],   tq[4:2]}   : 8'd255;
    // P3
    reg         p3_we;
    reg  [7:0]  p3_slot;
    reg  [15:0] p3_z;
    reg  [3:0]  p3_d;
    reg  [16:0] p3_mr, p3_mg, p3_mb;                    // T8 × (C8 + 1) : (produit >> 8) = (T8 × (C8 + 1)) >> 8 du §15.2
    wire [8:0]  rd9   = {1'b0, p3_mr[15:8]} + {6'd0, p3_d[3:1]};      // + (d >> 1)
    wire [8:0]  gd9   = {1'b0, p3_mg[15:8]} + {7'd0, p3_d[3:2]};      // + (d >> 2)
    wire [8:0]  bd9   = {1'b0, p3_mb[15:8]} + {6'd0, p3_d[3:1]};
    wire [4:0]  r5    = rd9[8] ? 5'd31 : rd9[7:3];
    wire [5:0]  v6    = gd9[8] ? 6'd63 : gd9[7:2];
    wire [4:0]  b5    = bd9[8] ? 5'd31 : bd9[7:3];
    wire [15:0] cpix  = usec ? {r5, v6, b5} : vc0;
    wire        walk_on = (m == M_WALK) & ~pxover;
    wire        wk_we   = walk_on & inside;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin p1_we <= 1'b0; p2_we <= 1'b0; p3_we <= 1'b0; end
        else begin p1_we <= wk_we; p2_we <= p1_we; p3_we <= p2_we; end
    always @(posedge clk) begin
        p1_tx <= tex; p1_slot <= wslot; p1_z <= zpix; p1_cr <= cr0; p1_cg <= cg0; p1_cb <= cb0;
        p1_d <= dith ? bayer(py[1:0], px[1:0]) : 4'd0; p1_ti <= tidx;
        p2_tx <= p1_tx; p2_slot <= p1_slot; p2_z <= p1_z; p2_d <= p1_d; p2_par <= p1_ti[0];
        p2_cr <= {1'b0, p1_cr} + 9'd1; p2_cg <= {1'b0, p1_cg} + 9'd1; p2_cb <= {1'b0, p1_cb} + 9'd1;
        p3_slot <= p2_slot; p3_z <= p2_z; p3_d <= p2_d;
        p3_mr <= t8r * p2_cr; p3_mg <= t8g * p2_cg; p3_mb <= t8b * p2_cb;
    end
    // mémoire de texture : adresse lue = indice du texel de P1 (11 bits : pair / impair choisis en P2)
    im1gfx_texmem u_tex (
        .clk(clk), .lt_start(lt_start), .lt_pd(lt_pd), .lt_v(lt_v), .lt_d(rdata),
        .ra(p1_ti[11:1]), .qe(tq_e), .qo(tq_o)
    );

    // =========================================================================
    // Tampons de travée
    // =========================================================================
    reg  [1:0]  fph;                          // 0 : lecture Z, 3 : lecture de la couleur de la cible (transparence), 1 : écriture couleur, 2 : écriture Z
    reg  [31:0] ME [0:127];
    reg  [31:0] MO [0:127];
    reg  [31:0] ZOLD [0:127];
    reg  [31:0] COLD [0:127];               // couleurs présentes dans la cible (transparence, §15.3) : mot de SDRAM lu
`ifdef IM1_SIM
    integer ii;
    initial for (ii = 0; ii < 128; ii = ii + 1) begin ME[ii] = 32'd0; MO[ii] = 32'd0; ZOLD[ii] = 32'd0; COLD[ii] = 32'd0; end
`endif
    reg  [7:0]  ridx, wptr;
    reg  [31:0] qE, qO, qZ, qC;
    wire [7:0]  ra = wreq ? (wptr + 8'd1) : wptr;
    always @(posedge clk) begin
        if (p3_we & ~p3_slot[0]) ME[p3_slot[7:1]] <= {p3_z, cpix};
        if (p3_we &  p3_slot[0]) MO[p3_slot[7:1]] <= {p3_z, cpix};
        if (rvalid & ~fph[1]) ZOLD[ridx[6:0]] <= rdata;       // phase 0 (lecture Z)
        if (rvalid &  fph[1]) COLD[ridx[6:0]] <= rdata;       // phase 3 (lecture de la couleur de la cible) : aucune lecture en phase 2
        qE <= ME[ra[6:0]];
        qO <= MO[ra[6:0]];
        qZ <= ZOLD[ra[6:0]];
        qC <= COLD[ra[6:0]];
    end

    // =========================================================================
    // Écriture d'une travée : masque, donnée, GFX_PIX (un mot par impulsion wreq)
    // =========================================================================
    reg  [8:0]  nw;                           // mots de 32 bits de la travée (jusqu'à 128 : 9 bits, car pp + cn + 1 vaut 256 pour cn = 254, pp = 1)
    reg         eo;                           // la dernière case du dernier mot n'est pas un pixel
    wire        inE = ~((wptr == 8'd0) & pp);
    wire        inO = ~(({1'b0, wptr} == nw - 9'd1) & eo);
    wire        pE  = ~ztest | (qE[31:16] > qZ[15:0]);
    wire        pO  = ~ztest | (qO[31:16] > qZ[31:16]);
    // transparence 50 % (§15.3) : moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1), chaque composante RGB565 sans retenue vers sa voisine
    function [15:0] moy;
        input [15:0] a;
        input [15:0] b;
        moy = {1'b0, a[15:1] & 15'h7BEF} + {1'b0, b[15:1] & 15'h7BEF};
    endfunction
    wire        wE  = inE & pE;
    wire        wO  = inO & pO;

    // ---- sorties des rafales ----
    reg  [3:0]  fs;
    reg         wsz, wsb;                     // phase d'écriture du Z / de la couleur transparente : décodés d'avance (fph change bien avant le 1er wreq)
    always @(posedge clk) begin wsz <= (fph == 2'd2); wsb <= (fph == 2'd1) & tr; end
    reg  [20:0] waddr;
    reg  [8:0]  rem, lreg, xc;
    wire [8:0]  room = 9'd256 - {1'b0, waddr[7:0]};
    wire [8:0]  lcap = (room < BURST_MAX) ? room : BURST_MAX;
    wire [8:0]  lenr = (rem < lcap) ? rem : lcap;
    wire [21:0] fa   = (fph[0] ? tb : zb) + rx;            // adresse A16 du 1er pixel de la travée
    localparam [3:0] F_ADDR = 4'd0, F_INIT = 4'd1, F_PRE = 4'd2, F_REQ = 4'd3, F_ACK = 4'd4, F_XF = 4'd5, F_NEXT = 4'd6, F_END = 4'd7;

    // ---- opérandes des multiplieurs : chargés à CHAQUE cycle (aucune condition) d'après l'étape du setup ----
    //  os : 0 = E_i et py_min × W ; 1 = numérateurs ; 2 = origines ; 3 = D
    wire [1:0]  os  = (m == M_D) ? 2'd3 : ph[1:0];
    wire [2:0]  nu  = sp[3:1];                // attribut des numérateurs
    wire        nax = sp[0];                  // axe des numérateurs
    reg  signed [17:0] na, nb, nc, nd;
    wire signed [17:0] cu1 = comp(nu, 2'd1), cu2 = comp(nu, 2'd2), cu0 = comp(nu, 2'd0);
    reg  [47:0] sgx, sgy;                     // gradients de l'attribut ou
    always @(*) begin
        case (ou[2:0])
            3'd0: begin sgx = gx0; sgy = gy0; end
            3'd1: begin sgx = gx1; sgy = gy1; end
            3'd2: begin sgx = gx2; sgy = gy2; end
            3'd3: begin sgx = gx3; sgy = gy3; end
            3'd4: begin sgx = gx4; sgy = gy4; end
            default: begin sgx = gx5; sgy = gy5; end
        endcase
        case (os)
            2'd0: case (sp[1:0])
                      2'd0:    begin na = Ar0; nb = ox; nc = Br0; nd = oy; end
                      2'd1:    begin na = Ar1; nb = ox; nc = Br1; nd = oy; end
                      2'd2:    begin na = Ar2; nb = ox; nc = Br2; nd = oy; end
                      default: begin na = {5'd0, pymin}; nb = {2'b00, tW}; nc = 18'sd0; nd = 18'sd0; end
                  endcase
            2'd1: begin na = cu1 - cu0; nb = nax ? Br1 : Ar1; nc = cu2 - cu0; nd = nax ? Br2 : Ar2; end
            2'd2: begin na = chunk(sgx, ok); nb = ox; nc = chunk(sgy, ok); nd = oy; end
            default: begin na = Br2; nb = Ar1; nc = Br1; nd = Ar2; end        // D = B2·A1 - B1·A2
        endcase
    end
    always @(posedge clk) begin ma <= na; mb <= nb; mc <= nc; md <= nd; end

    // tâche : étiquette de l'opération
    task issue;
        input        s;
        input [7:0]  t;
        begin sb0 <= s; tg0 <= t; end
    endtask

    // origine finale : u0 · 65 536 + acc >> 4 (un seul additionneur pour les 4 attributs)
    // u0sel : valeur de départ de l'attribut, choisie pendant le cycle du 3e produit partiel (tg2) et rangée dans un registre : elle
    // est donc prête au cycle de la finalisation (fin_v), sans multiplexeur devant l'additionneur de 48 bits
    reg  [15:0] u0sel;
    always @(posedge clk) begin
        case (tg1[4:2])
            3'd0:    u0sel <= vz0;
            3'd1:    u0sel <= {8'd0, c8(vc0, 2'd1)};
            3'd2:    u0sel <= {8'd0, c8(vc0, 2'd2)};
            3'd3:    u0sel <= {8'd0, c8(vc0, 2'd3)};
            3'd4:    u0sel <= vu0;
            default: u0sel <= vv0;
        endcase
    end
    wire [37:0] ops   = {ps[36], ps};
    wire [37:0] oterm = (tg2[1:0] == 2'd0) ? ops : (tg2[1:0] == 2'd1) ? (ops << 16) : (ops << 32);
    wire [37:0] obase = (tg2[1:0] == 2'd0) ? {2'b00, u0sel, 20'd0} : acc;
    wire [32:0] fsum  = acc[36:4];
    // attribut suivant à traiter après ou (z ; R8 V8 B8 si Gouraud ; u v si TRI_TEX) ; 6 = fini
    reg  [2:0]  ou_nx;
    always @(*) begin
        case (ou)
            3'd0:    ou_nx = gour ? 3'd1 : tex ? 3'd4 : 3'd6;
            3'd1:    ou_nx = 3'd2;
            3'd2:    ou_nx = 3'd3;
            3'd3:    ou_nx = tex ? 3'd4 : 3'd6;
            3'd4:    ou_nx = 3'd5;
            default: ou_nx = 3'd6;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            act <= 1'b0; m <= M_IDLE; gour <= 1'b0; cull <= 1'b0; dith <= 1'b0; tr <= 1'b0; tex <= 1'b0; usec <= 1'b0; ztest <= 1'b0; zwr <= 1'b0; sw2 <= 1'b0; wc <= 2'd0;
            Dreg <= 36'sd0; dz <= 1'b0; dn <= 1'b0;
            Ar0 <= 18'sd0; Br0 <= 18'sd0; Ar1 <= 18'sd0; Br1 <= 18'sd0; Ar2 <= 18'sd0; Br2 <= 18'sd0;
            bxmin <= 16'sd0; bxmax <= 16'sd0; bymin <= 16'sd0; bymax <= 16'sd0;
            pxmin <= 13'sd0; pxmax <= 13'sd0; pymin <= 13'sd0; pymax <= 13'sd0;
            ph <= 4'd0; sp <= 4'd0; ou <= 3'd0; ok <= 2'd0; acc <= 52'd0;
            fin_v <= 1'b0; fin_u <= 3'd0;
            urow0 <= 48'd0; urow1 <= 48'd0; urow2 <= 48'd0; urow3 <= 48'd0; urow4 <= 48'd0; urow5 <= 48'd0;
            ucur0 <= 48'd0; ucur1 <= 48'd0; ucur2 <= 48'd0; ucur3 <= 48'd0; ucur4 <= 48'd0; ucur5 <= 48'd0;
            er0 <= 33'sd0; er1 <= 33'sd0; er2 <= 33'sd0; ec0 <= 33'sd0; ec1 <= 33'sd0; ec2 <= 33'sd0;
            rowoff <= 22'd0; rx <= 22'd0; py <= 13'sd0; px <= 13'sd0; pxo <= 1'b0; seen <= 1'b0; cstart <= 1'b0; more <= 1'b0;
            cn <= 9'd0; slot <= 8'd0; xs <= 12'd0; pp <= 1'b0; dstart <= 12'd0; dnum <= 33'd0; dneg <= 1'b0;
            tg0 <= 8'd0; tg1 <= 8'd0; tg2 <= 8'd0; sb0 <= 1'b0; sb1 <= 1'b0; rej <= 1'b0; pix_add <= 2'd0;
            nw <= 8'd0; eo <= 1'b0; fph <= 2'd0; fs <= F_ADDR; waddr <= 21'd0; rem <= 9'd0; lreg <= 9'd0; xc <= 9'd0;
            ridx <= 8'd0; wptr <= 8'd0;
            req <= 1'b0; we <= 1'b0; addr <= 21'd0; len <= 9'd1; wdata <= 32'd0; wmask <= 2'b11;
        end else begin
            // ---- valeurs par défaut des impulsions ----
            tg0 <= 8'd0; tg1 <= tg0; tg2 <= tg1; sb0 <= 1'b0; sb1 <= sb0;
            rej <= 1'b0; dstart <= 12'd0; pix_add <= 2'd0; fin_v <= 1'b0;

            // ---- sortie des multiplieurs (ps valable avec tg2) ----
            case (tg2[7:5])
                TK_D: begin Dreg <= ps[35:0]; dz <= (ps == 37'sd0); dn <= ps[36]; end
                TK_E: case (tg2[3:2])                         // E_i de l'origine de la boîte : E_0 = D + A0·ox + B0·oy, E_1 = A1·ox + B1·oy, E_2 = A2·ox + B2·oy
                          2'd0: er0 <= {ps[36], ps} + {{2{Dreg[35]}}, Dreg};
                          2'd1: er1 <= {ps[36], ps};
                          default: er2 <= {ps[36], ps};
                      endcase
                TK_ROW: rowoff <= ps[21:0];
                TK_N: begin                                   // numérateur : valeur absolue + signe → diviseur {u, axe}
                    dnum <= ps[36] ? ~ps[32:0] : ps[32:0];                  // N < 0 : complément à 1 (voir im1gfx_div)
                    dneg <= ps[36];
                    dstart[{tg2[3:1], tg2[0]}] <= 1'b1;
                end
                TK_O: begin
                    acc <= obase + oterm;
                    if (tg2[1:0] == 2'd2) begin fin_v <= 1'b1; fin_u <= tg2[4:2]; end
                end
                default: ;
            endcase
            if (fin_v) begin                                  // finalisation de l'origine (1 cycle après le 3e produit partiel)
                case (fin_u)
                    3'd0: urow0 <= fsum;
                    3'd1: urow1 <= fsum;
                    3'd2: urow2 <= fsum;
                    3'd3: urow3 <= fsum;
                    3'd4: urow4 <= fsum;
                    default: urow5 <= fsum;
                endcase
            end

            // ---- sortie de rafale : une impulsion wreq = un mot présenté au cycle suivant ----
            if (wreq) begin
                wdata <= wsz ? {qO[31:16], qE[31:16]} : wsb ? {moy(qO[15:0], qC[31:16]), moy(qE[15:0], qC[15:0])} : {qO[15:0], qE[15:0]};
                wmask <= {~wO, ~wE};
                pix_add <= {wE & wO, wE ^ wO};
                wptr <= wptr + 8'd1;
                xc <= xc - 9'd1;
            end
            if (rvalid) begin ridx <= ridx + 8'd1; xc <= xc - 9'd1; end

            case (m)
                M_IDLE: if (go) begin
                    gour <= st[2]; cull <= st[3]; dith <= st[4]; tr <= st[5]; tex <= tx; usec <= st[2] | tx; ztest <= st[0]; zwr <= st[1]; sw2 <= 1'b0; act <= 1'b1; m <= M_AB;
                end
                // ---- A_i, B_i, boîte (min et max des sommets) ----
                M_AB: begin
                    Ar0 <= y1s - y2s; Br0 <= x2s - x1s;
                    Ar1 <= y2s - y0s; Br1 <= x0s - x2s;
                    Ar2 <= y0s - y1s; Br2 <= x1s - x0s;
                    bxmin <= xmin_n; bxmax <= xmax_n; bymin <= ymin_n; bymax <= ymax_n;
                    m <= sw2 ? M_BOX : M_D;
                end
                // ---- D = B2·A1 - B1·A2 (= (x1-x0)(y2-y0) - (x2-x0)(y1-y0)) ----
                M_D: begin
                    issue(1'b1, {TK_D, 5'd0});
                    wc <= 2'd0; m <= M_DW;
                end
                M_DW: begin wc <= wc + 2'd1; if (wc == 2'd2) m <= M_REJ; end
                M_REJ: begin
                    if (dz) begin rej <= 1'b1; m <= M_FIN; end
                    else if (dn) begin
                        if (cull) begin rej <= 1'b1; m <= M_FIN; end
                        else begin Dreg <= -Dreg; sw2 <= 1'b1; m <= M_AB; end        // échange fait dans ce cycle (swap_v) : A_i, B_i refaits
                    end else m <= M_BOX;
                end
                M_BOX: begin
                    pxmin <= t_pxmin[17] ? 13'sd0 : t_pxmin[12:0];
                    pymin <= t_pymin[17] ? 13'sd0 : t_pymin[12:0];
                    pxmax <= (t_pxmax > wm1) ? wm1[12:0] : t_pxmax[12:0];
                    pymax <= (t_pymax > hm1) ? hm1[12:0] : t_pymax[12:0];
                    m <= M_BOX2;
                end
                M_BOX2: begin
                    py <= pymin;
                    if (pxmin > pxmax || pymin > pymax) m <= M_FIN;       // boîte vide : pas un rejet (R12)
                    else begin ph <= 4'd0; sp <= 4'd0; m <= M_SET; end
                end
                // ---- setup (les opérandes sont choisis par os/sp/ou/ok, voir plus haut) ----
                M_SET: case (ph)
                    4'd0: begin                                           // E_0, E_1, E_2, py_min × W
                        sp <= sp + 4'd1;
                        if (sp[1:0] == 2'd3) begin issue(1'b0, {TK_ROW, 5'd0}); ph <= 4'd1; sp <= 4'd0; end
                        else issue(1'b0, {TK_E, 1'b0, sp[1:0], 2'd0});
                    end
                    4'd1: begin                                           // numérateurs : sp = {u, axe}
                        sp <= sp + 4'd1;
                        if (nu == 3'd0 || (nu <= 3'd3 && gour) || (nu >= 3'd4 && tex)) issue(1'b0, {TK_N, 1'b0, nu, nax});
                        if (sp == (tex ? 4'd11 : 4'd7)) begin ph <= 4'd2; sp <= 4'd0; ou <= 3'd0; ok <= 2'd0; end
                    end
                    4'd2: begin                                           // origines : 3 produits partiels par attribut utile
                        if (ou == 3'd6) ph <= 4'd3;
                        else if (ok == 2'd0 && !(ddone[{ou, 1'b0}] & ddone[{ou, 1'b1}])) ;       // attend les 2 gradients
                        else begin
                            issue(1'b0, {TK_O, ou, ok});
                            if (ok == 2'd2) begin ok <= 2'd0; ou <= ou_nx; end else ok <= ok + 2'd1;
                        end
                    end
                    default: begin                                        // attend la fin du pipeline
                        if (tg0 == 8'd0 && tg1 == 8'd0 && tg2 == 8'd0 && !fin_v) m <= M_R0;
                    end
                endcase
                // ---- début d'une ligne ----
                M_R0: begin
                    ec0 <= er0; ec1 <= er1; ec2 <= er2;
                    ucur0 <= urow0; ucur1 <= urow1; ucur2 <= urow2; ucur3 <= urow3; ucur4 <= urow4; ucur5 <= urow5;
                    px <= pxmin; pxo <= (pxmin > pxmax); seen <= 1'b0; cstart <= 1'b0; cn <= 9'd0; more <= 1'b0; m <= M_WALK;
                end
                // ---- une ligne : parcours de la boîte jusqu'à la fin du segment ----
                M_WALK: begin
                    if (pxover) begin
                        fs <= F_ADDR; more <= 1'b0;
                        m <= (cn != 9'd0) ? M_FL : M_RE;
                    end else begin
                        ec0 <= ec0 + sa0; ec1 <= ec1 + sa1; ec2 <= ec2 + sa2;
                        ucur0 <= ucur0 + gx0; ucur1 <= ucur1 + gx1; ucur2 <= ucur2 + gx2; ucur3 <= ucur3 + gx3;
                        ucur4 <= ucur4 + gx4; ucur5 <= ucur5 + gx5;
                        px <= px + 13'sd1; pxo <= (px >= pxmax);
                        if (inside) begin
                            seen <= 1'b1; cn <= cn + 9'd1; slot <= wslot + 8'd1;
                            if (!cstart) begin cstart <= 1'b1; xs <= px[11:0]; pp <= par; end
                            if (cn == 9'd253) begin fs <= F_ADDR; more <= 1'b1; m <= M_FL; end
                        end else if (seen) begin
                            fs <= F_ADDR; more <= 1'b0;
                            m <= (cn != 9'd0) ? M_FL : M_RE;
                        end
                    end
                end
                // ---- une travée : lecture Z, écriture couleur, écriture Z ----
                M_FL: case (fs)
                    F_ADDR: begin
                        rx <= rowoff + {10'd0, xs};
                        nw <= ({8'd0, pp} + cn + 9'd1) >> 1;    // somme sur 9 bits (défaut trouvé par le vérificateur : sur 8 bits, 256 → 0, moteur bloqué)
                        eo <= pp ^ cn[0];
                        fph <= ztest ? 2'd0 : tr ? 2'd3 : 2'd1;
                        fs <= F_INIT;
                    end
                    F_INIT: begin
                        rem <= nw; waddr <= fa[21:1];
                        wptr <= 8'd0; ridx <= 8'd0; fs <= F_PRE;
                    end
                    F_PRE: fs <= F_REQ;
                    F_REQ: begin
                        req <= 1'b1; we <= (fph == 2'd1) | (fph == 2'd2); addr <= waddr; len <= lenr; lreg <= lenr; xc <= lenr; fs <= F_ACK;
                    end
                    F_ACK: if (ack) begin req <= 1'b0; fs <= F_XF; end
                    F_XF: if (xc == 9'd0) fs <= F_NEXT;
                    F_NEXT: begin
                        waddr <= waddr + {12'd0, lreg}; rem <= rem - lreg;
                        fs <= (rem == lreg) ? F_END : F_REQ;
                    end
                    default: begin                                        // F_END : phase finie
                        if (fph == 2'd0) begin fph <= tr ? 2'd3 : 2'd1; fs <= F_INIT; end
                        else if (fph == 2'd3) begin fph <= 2'd1; fs <= F_INIT; end
                        else if (fph == 2'd1 && zwr) begin fph <= 2'd2; fs <= F_INIT; end
                        else begin
                            cn <= 9'd0; cstart <= 1'b0; fs <= F_ADDR;
                            m <= more ? M_WALK : M_RE;
                        end
                    end
                endcase
                // ---- ligne suivante ----
                M_RE: begin
                    if (py == pymax) m <= M_FIN;
                    else begin
                        py <= py + 13'sd1;
                        er0 <= er0 + sb_0; er1 <= er1 + sb_1; er2 <= er2 + sb_2;
                        urow0 <= urow0 + gy0; urow1 <= urow1 + gy1; urow2 <= urow2 + gy2; urow3 <= urow3 + gy3;
                        urow4 <= urow4 + gy4; urow5 <= urow5 + gy5;
                        rowoff <= rowoff + {6'd0, tW};
                        m <= M_R0;
                    end
                end
                default: begin act <= 1'b0; m <= M_IDLE; end              // M_FIN
            endcase
        end
    end
endmodule


// -----------------------------------------------------------------------------
//  Mémoire de texture (rapport 16 §15.2) : 4 096 texels RGB565 = 2 mémoires de 2 048 × 16 (texels d'indice pair / impair), 4 BSRAM.
//  Écriture par LOAD_TEX : le moteur lit en rafales les mots de 32 bits de la SDRAM (texel d'adresse A16 a = moitié basse du mot
//  a/2 si a est pair, moitié haute si a est impair) et signale chaque mot par lt_v ; le mot n° j porte les texels d'indice 2j - pd
//  (moitié basse) et 2j - pd + 1 (haute), pd = parité de l'adresse A16 du texel (0, 0) (lt_pd, latchée par lt_start). Les écritures
//  qui tombent au-delà de l'indice 4 095 (mot n° 2048 quand pd = 1) sont perdues, celles au-delà de W × H sont inoffensives (jamais lues).
//  Lecture : l'adresse ra (indice du texel >> 1) donne les 2 texels voisins 1 cycle plus tard ; l'appelant choisit selon le bit 0.
//  Au reset rien n'est effacé (la mémoire n'a pas de reset) : le contenu avant le 1er LOAD_TEX est indéfini (0 en simulation).
// -----------------------------------------------------------------------------
module im1gfx_texmem (
    input  wire         clk,
    input  wire         lt_start,
    input  wire         lt_pd,
    input  wire         lt_v,
    input  wire [31:0]  lt_d,
    input  wire [10:0]  ra,
    output reg  [15:0]  qe,
    output reg  [15:0]  qo
);
    reg  [15:0] TE [0:2047];
    reg  [15:0] TO [0:2047];
`ifdef IM1_SIM
    integer ti;
    initial for (ti = 0; ti < 2048; ti = ti + 1) begin TE[ti] = 16'd0; TO[ti] = 16'd0; end
`endif
    reg  [11:0] j;                            // n° du mot reçu
    reg         pd;
    always @(posedge clk) begin
        if (lt_start) begin j <= 12'd0; pd <= lt_pd; end
        else if (lt_v) j <= j + 12'd1;
    end
    wire [10:0] wa_e = j[10:0];
    wire [10:0] wa_o = pd ? (j[10:0] - 11'd1) : j[10:0];
    wire        we_e = lt_v & ~j[11];
    wire        we_o = lt_v & (pd ? (j != 12'd0) : ~j[11]);
    always @(posedge clk) begin
        if (we_e) TE[wa_e] <= pd ? lt_d[31:16] : lt_d[15:0];
        if (we_o) TO[wa_o] <= pd ? lt_d[15:0]  : lt_d[31:16];
        qe <= TE[ra];
        qo <= TO[ra];
    end
endmodule
