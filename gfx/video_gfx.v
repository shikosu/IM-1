// =============================================================================
//  IM-1 — CARTE GRAPHIQUE : VIDÉO (rapport 16 §8), étape 2
// =============================================================================
//  Contenu :
//    1. im1gfx_vram     VRAM miroir 3 072 × 16 (BSRAM) : écrite côté cœur (clk_core), lue côté pixel (clk_pix)
//    2. im1gfx_video    balayage 720p / 480p, mire, texte 80 × 30, IMAGE F16 (étape 4), modes graphiques hérités (étape 8),
//                       encodeurs TMDS (tout en clk_pix)
//    3. im1gfx_linebuf  tampon de ligne de l'image : 2 lignes, 3 blocs BSRAM, écrit en clk_core, lu en clk_pix (étape 4)
//    4. im1gfx_fetch    lecteur de lignes (client 0 de la SDRAM) + géométrie de l'image, tout en clk_core (étape 4)
//    5. im1gfx_attr     attributs de couleur par case miroir 384 × 16 (BSRAM), comme im1r_attr (étape 8)
//    6. im1gfx_lb4      tampon de ligne de l'image 4 bits : 2 × 32 mots de 32 bits (BSRAM) (étape 8)
//    7. im1gfx_fetch4   récupérateur de lignes de l'image 4 bits (client 0 de la SDRAM) + FB_SHOW (étape 8)
//  L'encodeur TMDS est dans gfx/tmds_gfx.v (copie générée de im1r_tmds_encoder : outils/mk_gfx_copies.py).
//  Langage : Verilog-2001/2005 écrit à la main, aucune primitive Gowin (simulable tel quel avec Icarus).
// =============================================================================
`timescale 1ns/1ps


// =============================================================================
// 1. VRAM miroir (rapport 16 §5.3, §7.4) : 3 072 mots de 16 bits = 3 blocs BSRAM
// =============================================================================
//  Le CPU écrit sa VRAM (0x8000-0x8BFF) en local ET envoie la même écriture à la carte graphique (§5.4) : cette
//  mémoire est donc une COPIE de la VRAM de la carte CPU. Deux ports à horloges différentes (UG285 §2.1) : écriture
//  par le cœur (clk_core), lecture par le balayage (clk_pix). C'est la BSRAM qui fait le passage d'horloge.
//  Pas de reset : comme la VRAM de la carte CPU, son contenu survit aux resets (0 à la mise sous tension).
//  Écrite comme 3 mémoires de 1 024 mots (bits 11-10 de l'adresse = numéro du bloc) : une seule mémoire de 3 072 mots
//  prend 4 blocs avec Gowin (arrondi à 4 096, essai gw_sh du 15/12/2026).
module im1gfx_vram (
    input  wire        wclk,              // clk_core
    input  wire        we,
    input  wire [11:0] waddr,             // 0 … 3 071 (le cœur ne décode que 0x8000-0x8BFF)
    input  wire [15:0] wdata,
    input  wire        rclk,              // clk_pix
    input  wire [11:0] raddr,             // 0 … 3 071 (le texte ne dépasse jamais 2 659)
    output wire [15:0] q                  // mot lu, 1 cycle après l'adresse
);
    reg [15:0] m0 [0:1023];               // mots 0 … 1 023
    reg [15:0] m1 [0:1023];               // mots 1 024 … 2 047
    reg [15:0] m2 [0:1023];               // mots 2 048 … 3 071
`ifdef IM1_SIM
    integer i;
    initial for (i = 0; i < 1024; i = i + 1) begin m0[i] = 16'h0000; m1[i] = 16'h0000; m2[i] = 16'h0000; end
`endif
    always @(posedge wclk) if (we && waddr[11:10] == 2'd0) m0[waddr[9:0]] <= wdata;
    always @(posedge wclk) if (we && waddr[11:10] == 2'd1) m1[waddr[9:0]] <= wdata;
    always @(posedge wclk) if (we && waddr[11:10] == 2'd2) m2[waddr[9:0]] <= wdata;
    reg [15:0] q0, q1, q2;
    reg [1:0]  rsel;                      // bloc lu (mémorisé avec l'adresse)
    always @(posedge rclk) begin
        q0 <= m0[raddr[9:0]]; q1 <= m1[raddr[9:0]]; q2 <= m2[raddr[9:0]]; rsel <= raddr[11:10];
    end
    assign q = (rsel == 2'd0) ? q0 : (rsel == 2'd1) ? q1 : q2;
endmodule


// =============================================================================
// 2. Vidéo : balayage, mire, texte 80 × 30, TMDS (domaine clk_pix)
// =============================================================================
//  Balayages (rapport 16 §8.1) :
//                    actif        total        synchro H              synchro V        polarité
//    720p (défaut)   1280 × 720   1650 × 750   pixels 1390-1429       lignes 725-729   positives
//    480p            640 × 480    800 × 525    pixels 656-751         lignes 490-491   négatives (= carte CPU)
//    SIM_PETIT = 1   160 × 90     200 × 100    pixels 170-179         lignes 93-94     positives (bancs seulement)
//
//  Ce qui est affiché (§8.2, §8.3) :
//    - la MIRE si mire_force = 1 (bus en reset ou bus_clk arrêtée : décidé par le cœur) ou si GFX_DISP[1:0] = 2 :
//      8 bandes verticales de largeur (largeur active) / 8 — blanc, jaune, cyan, vert, magenta, rouge, bleu, noir,
//      composantes 0x00 ou 0xFF — et un cadre blanc d'un pixel sur le bord de l'image active ;
//    - le TEXTE 80 × 30 si GFX_DISP[1:0] = 0 et VID_MODE[0] = 0 (mode texte de la carte CPU) ;
//    - l'IMAGE F16 si GFX_DISP[1:0] = 1 (étape 4, rapport 16 §8.2) : image ×1 ou ×2 (GFX_DISP[2]), centrée, noir autour,
//      lue dans le tampon de ligne (im1gfx_linebuf, rempli par im1gfx_fetch) ; si GFX_DISP[3] = 1 (et VID_MODE[0] = 0)
//      les pixels ALLUMÉS du texte (glyphe ou curseur) sont dessinés par-dessus dans leur couleur d'encre, le fond du
//      texte est transparent ;
//    - les MODES GRAPHIQUES HÉRITÉS si GFX_DISP[1:0] = 0 et VID_MODE[0] = 1 (étape 8, rapport 16 §8.2) : image 1 bit 256 × 192,
//      couleur par case (VID_MODE[1], attributs miroir de 8 × 8 pixels), image 4 bits 256 × 144 (VID_MODE[2], lue en SDRAM
//      par im1gfx_fetch4), palette CGA ou programmable (VID_MODE[3]). 480p : IDENTIQUE à la carte CPU pixel pour pixel
//      (im1r_video : image 1 bit et couleur par case ×2 sur 512 × 384 à (64, 48), image 4 bits ×2 sur 512 × 288 à (64, 96),
//      bordure = fond de VID_COLORS). 720p : image 1 bit et couleur par case ×3 sur 768 × 576 à (256, 72) ; image 4 bits ×5 sur
//      1 280 × 720 (plein écran). L'adresse de la VRAM est {ligne, colonne / 16} (et plus l'index de case du texte).
//    - du NOIR sinon : GFX_DISP = 3 (valeur non définie par le rapport).
//    Le texte par-dessus (GFX_DISP[3]) ne s'applique qu'à la couche image : avec la mire (GFX_DISP = 2 ou bus mort) la mire
//    reste la mire (§8.3 : elle ne dépend de rien) ; avec la couche 0 le texte est déjà là. [ÉCART : le rapport ne dit pas
//    ce que fait GFX_DISP[3] avec les couches 0, 2 et 3.]
//
//  Texte (comme im1r_video, im1_ref.v:754-932) : case = mot de VRAM {fond[15:12], encre[11:8], caractère[7:0]},
//  index = rangée × 80 + colonne ; police 8 × 16 (bit 7 = pixel de gauche) ; couleur = pixel allumé ? encre : fond ;
//  curseur = soulignement (lignes 14-15) de la case CURSOR_POS si CURSOR_CTRL[0] = 1, clignotant (bit 5 du compteur
//  d'images) si CURSOR_CTRL[1] = 1 ; palette CGA fixe, ou palette programmable si VID_MODE[3] = 1.
//    - 480p : cases de 8 × 16, IDENTIQUE à la carte CPU pixel pour pixel (même balayage, mêmes règles) ;
//    - 720p : cases de 16 × 24 (80 × 16 = 1 280, 30 × 24 = 720). En horizontal chaque pixel de la police est
//      doublé ; en vertical, la ligne k (0 … 23) de la case vaut police[⌊2k/3⌋] OU police[⌊(2k+1)/3⌋]. Comme un
//      pixel de la police dure 2 cycles, la police n'a besoin que d'UN port : au cycle pair (pixel 2m) on lit la
//      ligne ⌊2k/3⌋, au cycle impair (pixel 2m+1, même case) la ligne ⌊(2k+1)/3⌋, et le OU des deux sert aux
//      pixels 2m et 2m+1 (avec deux ports lus au même cycle, Gowin recopie la ROM : 4 blocs au lieu de 2, essai
//      gw_sh du 15/12/2026). Avec k = 3j + p (j = 0 … 7, p = 0 … 2) :
//          ⌊2k/3⌋ = 2j + (p = 2)        ⌊(2k+1)/3⌋ = 2j + (p ≠ 0)
//      (on compte donc j et p au lieu de diviser par 3). Curseur : lignes où ⌊(2k+1)/3⌋ ≥ 14, c'est-à-dire j = 7
//      (k = 21, 22, 23).
//
//  Registres d'affichage (GFX_DISP, CURSOR_POS, CURSOR_CTRL, VID_MODE, VID_COLORS, palette) : le cœur les garde
//  dans SON domaine ; au début de chaque blanking vertical, le balayage le prévient (vb_tgl change), le cœur en
//  prend une photo (cp_data) puis répond (cp_tgl change) ; à ce moment on recopie la photo ici. Une modification
//  n'apparaît donc qu'à l'image suivante, jamais au milieu d'une image (rapport 16 §4.2, « aucun mélange »).
//  Disposition de cp_data (CP_W = 266 bits, même ordre que dans im1gfx_core) :
//    [221:218] GFX_DISP[3:0]   [217:206] CURSOR_POS   [205:204] CURSOR_CTRL   [203:200] VID_MODE[3:0]
//    [199:192] VID_COLORS      [191:0]   palette : entrée i (12 bits {R, V, B}) en [12i+11 : 12i]
//    GÉOMÉTRIE DE L'IMAGE (étape 4, calculée par im1gfx_fetch à partir de GFX_DISP, DISP_W et DISP_H) :
//    [265]     image affichée (GFX_DISP[1:0] = 1, largeur et hauteur non nulles)     [264] ×2
//    [263:253] X0m  : valeur de x un pixel AVANT le premier pixel de l'image (X0 − 1 ; H_TOT − 1 si X0 = 0)
//    [252:242] X1m  : X1 − 1, X1 = premier pixel APRÈS l'image
//    [241:232] Y0m  : numéro de la ligne qui précède la première ligne de l'image (V_TOT − 1 si Y0 = 0)
//    [231:222] Y1m  : Y1 − 1, Y1 = première ligne APRÈS l'image
//
//  Modes graphiques hérités (étape 8) : mêmes principes que l'image F16 : des registres (lgx, lgy, lpx, lpy, phases) qui valent,
//  au cycle où x vaut la position du pixel, la valeur de CE pixel ; ils ne comparent x et y qu'à des constantes. lpx / lpy =
//  pixel (0 … 255, 0 … 191 ou 143) de l'image héritée ; la phase compte les 2, 3 ou 5 cycles (lignes) qui répètent un pixel.
//    t   : lpx, lpy → adresse de la VRAM {lpy, lpx / 16}, des attributs {lpy / 8, lpx / 16}, du tampon de l'image 4 bits
//          {parité de lpy, lpx / 8} (mot de 32 bits = 8 pixels)
//    t+1 : les trois mémoires rendent leur mot ; t+2 : mot de 16 bits choisi, bit / quartet / case choisis ; t+3 : numéro de
//          couleur (4 bits) → même palette que le texte (t+4)
//  Pipeline (t = cycle où x, y valent la position du pixel) :
//    t   : x, y → index de case → adresse de la VRAM ; curseur ; position dans la mire
//    t+1 : la VRAM rend {attributs, caractère} → adresse de la police = {caractère, ligne}
//          (720p : ligne ⌊2k/3⌋ si x est pair, ⌊(2k+1)/3⌋ si x est impair)
//    t+2 : la police rend 8 bits
//    t+3 : 8 bits du pixel (720p : OU des lignes des pixels 2m et 2m+1, qui sont à t+3 et t+2 au même cycle)
//          → pixel allumé → numéro de couleur (4 bits)
//    t+4 : palette (CGA ou programmable), mire, choix de la couche → RVB 24 bits
//    t+5 : dbg_rgb / dbg_de / dbg_hs / dbg_vs = entrées des encodeurs (« pixel avant encodage »)
//    t+6 : symboles TMDS (registre de l'encodeur)
//  Chemin de l'IMAGE (étape 4, dans la même fenêtre de 5 étages) :
//    t   : compteurs de l'image (inx, iny, ix, hph, bsel) → adresse du tampon de ligne {bsel, ix}
//    t+1 : le tampon rend le pixel RGB565 (lb_q)             t+2, t+3 : deux registres de retard (16 bits)
//    t+4 : le pixel est converti en 24 bits (R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}) et choisi
//          avec la mire et le texte (étage rgb4)
//  Les compteurs de l'image ne comparent x et y qu'à des valeurs CONSTANTES pendant l'image (X0m, X1m, Y0m, Y1m) :
//    - inx passe à 1 quand x = X0m (le pixel suivant est le premier de l'image) et à 0 quand x = X1m ;
//    - iny passe à 1 en fin de ligne y = Y0m et à 0 en fin de ligne y = Y1m ;
//    - ix = numéro du pixel dans la ligne de l'image (0 …) ; en ×2 il n'avance qu'un cycle sur deux (hph) ;
//    - bsel = tampon (0 = A, 1 = B) de la ligne source en cours = parité du numéro de ligne source sy ; en ×2 une ligne
//      source sert à 2 lignes de sortie (ph = 0 puis 1).
//  Dialogue avec le lecteur de lignes (im1gfx_fetch, domaine du cœur) :
//    - au début de la 1re ligne de sortie de chaque ligne source s ≥ 1 on bascule go_tgl : « le tampon de la ligne s − 1
//      est libre, lis la ligne s + 1 » (les lignes 0 et 1 sont lues par le cœur dès le début du blanking vertical) ;
//    - done_tgl (du cœur) change à chaque ligne source COMPLÈTE : dn les compte, remis à 0 au début du blanking vertical ;
//    - au 1er pixel de chaque ligne de sortie, si la ligne source sy n'est pas complète (dn ≤ sy) la ligne est EN RETARD :
//      late_tgl change (le cœur le met dans GFX_STAT[11]). dn est vu avec ≈ 4 cycles de retard : « en retard » veut dire
//      « finie moins de ≈ 4 cycles avant le premier pixel, ou pas finie ».
//  hsync, vsync et de suivent le même nombre d'étages : l'image est la même qu'avec 3 étages (carte CPU), décalée
//  de 3 pixels en tout dans le temps, sans effet sur l'écran.
module im1gfx_video #(
    parameter VIDEO_720P = 1,             // 1 : 1280×720 ; 0 : 640×480
    parameter SIM_PETIT  = 0,             // 1 : balayage réduit 160×90 (bancs de mécanique)
    parameter FONT_HEX   = "font_ref.hex" // police 8×16 (256 caractères × 16 lignes)
) (
    input  wire         clk,              // clk_pix (74,25 / 25,2 MHz)
    input  wire         rst_n,            // reset LOCAL (domaine pixel) : balayage, mire, TMDS
    input  wire         rst_bus_n,        // reset du BUS (domaine pixel) : registres d'affichage, poignée de main
    input  wire         mire_force,       // 1 = mire (bus en reset ou bus_clk arrêtée)
    // ---- copie des registres d'affichage (cœur → pixel) ----
    input  wire [265:0] cp_data,          // photo des registres + géométrie de l'image, stable quand cp_tgl change
    input  wire         cp_tgl,           // change à chaque photo prête
    output reg          vb_tgl,           // change au début de chaque blanking vertical
    output reg          vblank,           // 1 = balayage dans le blanking vertical (GFX_STAT[6])
    // ---- VRAM miroir (port de lecture) ----
    output wire [11:0]  vram_addr,
    input  wire [15:0]  vram_q,
    // ---- modes graphiques hérités (étape 8) : attributs miroir, tampon de ligne de l'image 4 bits ----
    output wire [8:0]   attr_addr,        // mémoire d'attributs : {ligne de cases (0 … 23), colonne de cases / 2 (0 … 15)}
    input  wire [15:0]  attr_q,           // 1 cycle après attr_addr
    output wire [5:0]   ext_addr,         // tampon de ligne de l'image 4 bits : {parité de la ligne, mot de 32 bits (0 … 31)}
    input  wire [31:0]  ext_q,            // 1 cycle après ext_addr
    output reg          go4_tgl,          // vers im1gfx_fetch4 : « lis la ligne suivante » (change à chaque demande)
    input  wire         done4_tgl,        // de im1gfx_fetch4 : change à chaque ligne complète
    // ---- tampon de ligne de l'image (étape 4) ----
    output wire         lb_buf,           // tampon lu (0 = A, 1 = B)
    output wire [10:0]  lb_idx,           // pixel lu dans la ligne (0 … 1 279)
    input  wire [15:0]  lb_q,             // pixel RGB565, 1 cycle après lb_buf / lb_idx
    output reg          go_tgl,           // vers le lecteur de lignes : « lis la ligne suivante » (change à chaque demande)
    input  wire         done_tgl,         // du lecteur : change à chaque ligne source complète
    output reg          late_tgl,         // change à chaque ligne en retard
    // ---- sorties ----
    output wire [9:0]   tmds_r,           // symboles TMDS (canal 2)
    output wire [9:0]   tmds_g,           // (canal 1)
    output wire [9:0]   tmds_b,           // (canal 0, porte hsync/vsync)
    output reg  [23:0]  dbg_rgb,          // pixel avant encodage (0 hors de l'image active)
    output reg          dbg_de,
    output reg          dbg_hs,
    output reg          dbg_vs
);
    localparam V720 = (VIDEO_720P != 0);
    localparam PET  = (SIM_PETIT != 0);
    // ---------------- géométrie du balayage ----------------
    localparam integer H_ACT  = PET ? 160 : V720 ? 1280 : 640;
    localparam integer H_TOT  = PET ? 200 : V720 ? 1650 : 800;
    localparam integer HS_DEB = PET ? 170 : V720 ? 1390 : 656;     // premier pixel de la synchro H
    localparam integer HS_FIN = PET ? 179 : V720 ? 1429 : 751;     // dernier pixel de la synchro H
    localparam integer V_ACT  = PET ? 90  : V720 ? 720  : 480;
    localparam integer V_TOT  = PET ? 100 : V720 ? 750  : 525;
    localparam integer VS_DEB = PET ? 93  : V720 ? 725  : 490;     // première ligne de la synchro V
    localparam integer VS_FIN = PET ? 94  : V720 ? 729  : 491;     // dernière ligne de la synchro V
    localparam         S_POS  = PET | V720;                        // 1 = synchros positives (actives à 1)
    localparam integer BAR_W  = H_ACT / 8;                         // largeur d'une bande de la mire
    // palette CGA (rapport 04 §5), entrée 15 en tête : valeur des registres de palette au reset
    localparam [191:0] PAL_CGA = {12'hFFF, 12'hFF5, 12'hF5F, 12'hF55, 12'h5FF, 12'h5F5, 12'h55F, 12'h555,
                                  12'hAAA, 12'hA50, 12'hA0A, 12'hA00, 12'h0AA, 12'h0A0, 12'h00A, 12'h000};

    // =========================================================================
    // Compteurs de balayage (reset LOCAL)
    // =========================================================================
    //  x, y : position ; bx, bar : bande de la mire (on compte au lieu de diviser par 160) ;
    //  720p : trow = rangée de texte, tj / tp = ligne k = 3 × tj + tp dans la case (on compte au lieu de diviser par 24).
    reg [10:0] x;
    reg [9:0]  y;
    reg [7:0]  bx;
    reg [2:0]  bar;
    reg [4:0]  trow;
    reg [2:0]  tj;
    reg [1:0]  tp;
    reg [5:0]  frame;                     // compteur d'images (clignotement du curseur)
    wire fin_ligne = (x == H_TOT - 1);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x <= 11'd0; y <= 10'd0; bx <= 8'd0; bar <= 3'd0; trow <= 5'd0; tj <= 3'd0; tp <= 2'd0; frame <= 6'd0;
        end else if (fin_ligne) begin
            x <= 11'd0; bx <= 8'd0; bar <= 3'd0;
            if (y == VS_DEB - 1) frame <= frame + 6'd1;              // la ligne suivante commence la synchro V
            if (y == V_TOT - 1) begin
                y <= 10'd0; trow <= 5'd0; tj <= 3'd0; tp <= 2'd0;
            end else begin
                y <= y + 10'd1;
                if (tp == 2'd2) begin
                    tp <= 2'd0;
                    if (tj == 3'd7) begin tj <= 3'd0; trow <= trow + 5'd1; end
                    else tj <= tj + 3'd1;
                end else tp <= tp + 2'd1;
            end
        end else begin
            x <= x + 11'd1;
            if (bx == BAR_W - 1) begin bx <= 8'd0; bar <= bar + 3'd1; end
            else bx <= bx + 8'd1;
        end
    end
    wire de0 = (x < H_ACT) && (y < V_ACT);
    wire in_hs = (x >= HS_DEB) && (x <= HS_FIN);
    wire in_vs = (y >= VS_DEB) && (y <= VS_FIN);
    wire hs0 = S_POS ? in_hs : ~in_hs;
    wire vs0 = S_POS ? in_vs : ~in_vs;

    // =========================================================================
    // Copie des registres d'affichage (reset du BUS) et annonce du blanking vertical
    // =========================================================================
    reg  [3:0]   p_disp;                  // GFX_DISP
    reg  [11:0]  p_cpos;                  // CURSOR_POS
    reg  [1:0]   p_cctl;                  // CURSOR_CTRL
    reg  [3:0]   p_mode;                  // VID_MODE
    reg  [7:0]   p_colors;                // VID_COLORS (modes graphiques : étape 8)
    reg  [191:0] p_pal;                   // palette programmable
    reg          gimg, gx2;               // géométrie de l'image (étape 4) : image affichée, ×2
    reg  [10:0]  gx0m, gx1m;
    reg  [9:0]   gy0m, gy1m;
    reg  [2:0]   cp_s;                    // cp_tgl recopié (2 bascules) + valeur précédente
    always @(posedge clk or negedge rst_bus_n) begin
        if (!rst_bus_n) begin
            vb_tgl <= 1'b0; vblank <= 1'b0; cp_s <= 3'b000;
            p_disp <= 4'd0; p_cpos <= 12'd0; p_cctl <= 2'd0; p_mode <= 4'd0; p_colors <= 8'h0F; p_pal <= PAL_CGA;
            gimg <= 1'b0; gx2 <= 1'b0; gx0m <= 11'd0; gx1m <= 11'd0; gy0m <= 10'd0; gy1m <= 10'd0;
        end else begin
            if (fin_ligne && y == V_ACT - 1) vb_tgl <= ~vb_tgl;     // début du blanking vertical
            vblank <= (y >= V_ACT);
            cp_s <= {cp_s[1:0], cp_tgl};
            if (cp_s[2] != cp_s[1])                                 // la photo du cœur est prête (et stable)
                {gimg, gx2, gx0m, gx1m, gy0m, gy1m, p_disp, p_cpos, p_cctl, p_mode, p_colors, p_pal} <= cp_data;
        end
    end

    // =========================================================================
    // Étage t : adresse de la case, curseur, mire
    // =========================================================================
    wire [6:0]  col   = V720 ? x[10:4] : x[9:3];
    wire [5:0]  row   = V720 ? {1'b0, trow} : y[9:4];
    // index = rangée × 80 + colonne = (rangée << 6) + (rangée << 4) + colonne (pas de multiplieur)
    wire [11:0] index = {row, 6'b0} + {2'b0, row, 4'b0} + {5'b0, col};
    wire [3:0]  la0   = V720 ? {tj, tp == 2'd2} : y[3:0];          // ligne de la police lue par le port A
    wire [3:0]  lb0   = V720 ? {tj, tp != 2'd0} : y[3:0];          // ligne lue par le port B (720p seulement)
    wire        lcur0 = V720 ? (tj == 3'd7) : (y[3:0] >= 4'd14);   // lignes du soulignement
    wire [2:0]  px0   = V720 ? x[3:1] : x[2:0];                    // pixel dans le caractère (doublé en 720p)
    wire        blink_on = ~p_cctl[1] | frame[5];                  // bit 5 : ≈ 0,53 s
    wire        cur0  = (index == p_cpos) && lcur0 && p_cctl[0] && blink_on;
    wire        bord0 = (x == 11'd0) || (x == H_ACT - 1) || (y == 10'd0) || (y == V_ACT - 1);

    // =========================================================================
    // Image F16 (étape 4), étage t : compteurs, adresse du tampon de ligne
    // =========================================================================
    //  Toutes les grandeurs sont des registres qui valent, au cycle où x vaut la position du pixel, la valeur de CE pixel.
    reg         inx, iny, hph, ph, bsel;
    reg  [10:0] ix;                       // pixel dans la ligne de l'image (0 … 1 279)
    reg  [9:0]  sy;                       // numéro de la ligne source en cours
    reg  [10:0] dn;                       // lignes sources complètes depuis le début du blanking vertical
    reg  [2:0]  dn_s;                     // done_tgl recopié (2 bascules) + valeur précédente
    reg         chk_p;                    // x = X0 (1 cycle après x = X0m)
    wire        dn_ev   = dn_s[2] ^ dn_s[1];
    wire        in_img0 = inx & iny & gimg;
    wire        chk     = chk_p & inx & iny & gimg;                 // premier pixel d'une ligne de sortie de l'image
    wire        nsl     = iny & (y != gy1m) & (~gx2 | ph);          // la ligne suivante commence une nouvelle ligne source
    assign lb_buf = bsel;
    assign lb_idx = ix;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            inx <= 1'b0; iny <= 1'b0; hph <= 1'b0; ph <= 1'b0; bsel <= 1'b0; ix <= 11'd0; sy <= 10'd0; chk_p <= 1'b0;
        end else begin
            // horizontal : inx = 1 pendant les pixels X0 … X1 − 1 ; ix avance d'un pixel de la ligne tous les cycles (×1)
            // ou un cycle sur deux (×2)
            chk_p <= (x == gx0m);
            if (gimg && x == gx0m) begin inx <= 1'b1; ix <= 11'd0; hph <= 1'b0; end
            else if (x == gx1m || fin_ligne) inx <= 1'b0;
            else if (inx) begin
                if (!gx2 || hph) ix <= ix + 11'd1;
                hph <= ~hph;
            end
            // vertical, au passage à la ligne suivante : iny, tampon (bsel), numéro de la ligne source (sy)
            if (fin_ligne) begin
                if (gimg && y == gy0m) begin iny <= 1'b1; bsel <= 1'b0; ph <= 1'b0; sy <= 10'd0; end
                else if (iny) begin
                    if (y == gy1m) iny <= 1'b0;
                    else if (gx2) begin
                        ph <= ~ph;
                        if (ph) begin bsel <= ~bsel; sy <= sy + 10'd1; end
                    end else begin bsel <= ~bsel; sy <= sy + 10'd1; end
                end
            end
        end
    end

    // =========================================================================
    // Modes graphiques hérités (étape 8), étage t : compteurs, adresses des mémoires
    // =========================================================================
    //  Géométrie (rapport 16 §8.2) : image 1 bit / couleur par case 256 × 192 à l'échelle LGS, image 4 bits 256 × 144 à
    //  l'échelle L4S. 480p = la carte CPU (im1r_video : ×2, coin (64, 48) et (64, 96)) ; 720p : ×3 centrée en (256, 72) et ×5
    //  plein écran. (Avec SIM_PETIT on garde les constantes 720p : l'image sort de l'écran réduit, les bancs n'y regardent pas.)
    localparam integer LGS  = V720 ? 3 : 2;
    localparam integer L4S  = V720 ? 5 : 2;
    localparam integer LGX0 = V720 ? 256 : 64;
    localparam integer LGY0 = V720 ? 72  : 48;
    localparam integer L4X0 = V720 ? 0   : 64;
    localparam integer L4Y0 = V720 ? 0   : 96;
    // x (ou y) = valeur un pixel AVANT le premier ; dernier pixel ; (même convention que X0m / X1m de l'image F16)
    localparam [10:0] LGX0M = LGX0 - 1,                      LGX1M = LGX0 + 256 * LGS - 1;
    localparam [10:0] L4X0M = (L4X0 == 0) ? H_TOT - 1 : L4X0 - 1,  L4X1M = L4X0 + 256 * L4S - 1;
    localparam [9:0]  LGY0M = LGY0 - 1,                      LGY1M = LGY0 + 192 * LGS - 1;
    localparam [9:0]  L4Y0M = (L4Y0 == 0) ? V_TOT - 1 : L4Y0 - 1,  L4Y1M = L4Y0 + 144 * L4S - 1;
    wire        lg_en = (p_disp[1:0] == 2'd0) & p_mode[0];       // couche héritée en mode graphique (VID_MODE[0])
    wire        lg_4  = p_mode[2];                               // image 4 bits (VID_MODE[2])
    wire [10:0] lx0m  = lg_4 ? L4X0M : LGX0M;
    wire [10:0] lx1m  = lg_4 ? L4X1M : LGX1M;
    wire [9:0]  ly0m  = lg_4 ? L4Y0M : LGY0M;
    wire [9:0]  ly1m  = lg_4 ? L4Y1M : LGY1M;
    wire [2:0]  lsm1  = lg_4 ? (L4S - 1) : (LGS - 1);            // dernière phase d'un pixel (échelle - 1)
    reg         lgx, lgy, lchk_p;                                // dans la zone horizontale / verticale ; x = X0
    reg  [7:0]  lpx, lpy;                                        // pixel de l'image héritée
    reg  [2:0]  lhph, lvph;                                      // phase horizontale / verticale (0 … échelle - 1)
    wire        lin0  = lgx & lgy & lg_en;                       // le pixel est dans l'image héritée
    wire        lchk  = lchk_p & lin0 & lg_4;                    // 1er pixel d'une ligne de sortie de l'image 4 bits
    wire        lnsl  = lgy & lg_en & lg_4 & (y != ly1m) & (lvph == lsm1);   // la ligne suivante commence une nouvelle ligne source
    assign vram_addr = p_mode[0] ? {lpy, lpx[7:4]} : index;      // image 1 bit : mot = ligne × 16 + colonne / 16 (3 072 mots)
    assign attr_addr = {lpy[7:3], lpx[7:4]};                     // case de 8 × 8 : 2 cases par mot, octet haut = case paire
    assign ext_addr  = {lpy[0], lpx[7:3]};                       // mot de 32 bits n° lpx / 8 de la ligne, demi-tampon = parité
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lgx <= 1'b0; lgy <= 1'b0; lchk_p <= 1'b0; lpx <= 8'd0; lpy <= 8'd0; lhph <= 3'd0; lvph <= 3'd0;
        end else begin
            lchk_p <= (x == lx0m);
            if (lg_en && x == lx0m) begin lgx <= 1'b1; lpx <= 8'd0; lhph <= 3'd0; end
            else if (x == lx1m || fin_ligne) lgx <= 1'b0;
            else if (lgx) begin
                if (lhph == lsm1) begin lhph <= 3'd0; lpx <= lpx + 8'd1; end
                else lhph <= lhph + 3'd1;
            end
            if (fin_ligne) begin
                if (lg_en && y == ly0m) begin lgy <= 1'b1; lpy <= 8'd0; lvph <= 3'd0; end
                else if (lgy) begin
                    if (y == ly1m) lgy <= 1'b0;
                    else if (lvph == lsm1) begin lvph <= 3'd0; lpy <= lpy + 8'd1; end
                    else lvph <= lvph + 3'd1;
                end
            end
        end
    end
    // dialogue avec le lecteur de lignes (reset du BUS : mêmes remises à 0 que le cœur)
    //  Image 4 bits (étape 8) : même dialogue avec im1gfx_fetch4 (go4_tgl / done4_tgl), même drapeau « en retard » (late_tgl :
    //  les deux couches ne sont jamais affichées ensemble).
    reg  [8:0]  dn4;                      // lignes de l'image 4 bits complètes depuis le début du blanking vertical
    reg  [2:0]  dn4_s;
    wire        dn4_ev = dn4_s[2] ^ dn4_s[1];
    always @(posedge clk or negedge rst_bus_n) begin
        if (!rst_bus_n) begin
            go_tgl <= 1'b0; late_tgl <= 1'b0; dn <= 11'd0; dn_s <= 3'b000;
            go4_tgl <= 1'b0; dn4 <= 9'd0; dn4_s <= 3'b000;
        end else begin
            dn_s <= {dn_s[1:0], done_tgl};
            if (fin_ligne && y == V_ACT - 1) dn <= 11'd0;          // début du blanking vertical : nouvelle image
            else if (dn_ev) dn <= dn + 11'd1;
            if (fin_ligne && nsl) go_tgl <= ~go_tgl;
            dn4_s <= {dn4_s[1:0], done4_tgl};
            if (fin_ligne && y == V_ACT - 1) dn4 <= 9'd0;
            else if (dn4_ev) dn4 <= dn4 + 9'd1;
            if (fin_ligne && lnsl) go4_tgl <= ~go4_tgl;
            if ((chk && dn <= {1'b0, sy}) || (lchk && dn4 <= {1'b0, lpy})) late_tgl <= ~late_tgl;
        end
    end

    // =========================================================================
    // Étages t+1 … t+5 (pas de reset : ils se remplissent en 5 cycles)
    // =========================================================================
    reg [7:0] font [0:4095];              // police : 256 caractères × 16 lignes, bit 7 = pixel de gauche
`ifdef IM1_SIM
    integer fi;
`endif
    initial begin
`ifdef IM1_SIM
        for (fi = 0; fi < 4096; fi = fi + 1) font[fi] = 8'h00;
`endif
        $readmemh(FONT_HEX, font);
    end

    reg        de1, hs1, vs1, cur1, bord1, odd1;
    reg [3:0]  la1, lb1;
    reg [2:0]  px1, bar1;
    reg        de2, hs2, vs2, cur2, bord2, odd2;
    reg [2:0]  px2, bar2;
    reg [7:0]  attr2;
    reg [7:0]  fq2;                       // ligne de la police lue pour le pixel de l'étage t+2
    reg        de3, hs3, vs3, cur3, bord3, odd3;
    reg [2:0]  px3, bar3;
    reg [7:0]  attr3, fq3, pb_r;
    reg        de4, hs4, vs4, bord4, mire4, txt4;
    reg [2:0]  bar4;
    reg [3:0]  col4;                      // numéro de couleur du texte (0-15)
    reg        ov4;                       // pixel de texte ALLUMÉ à dessiner par-dessus l'image (étape 4)
    reg        img1, img2, img3, img4;    // le pixel est dans le rectangle de l'image (étape 4)
    reg [15:0] ip2, ip3, ip4;             // pixel RGB565 de l'image (étape 4)
    reg        lin1, lin2;                // modes graphiques hérités (étape 8) : le pixel est dans l'image
    reg [3:0]  lpx1, lpx2;                // pixel de la ligne : bit / quartet / case
    reg [15:0] lw2, lc2;                  // mot de 16 bits (image 1 bit, ou 4 pixels de 4 bits) et 2 attributs de case
    reg [3:0]  gcol3;                     // numéro de couleur du pixel (t+3)

    // t+1 : ligne de la police à lire (720p : 2 lignes, une par cycle)
    wire [3:0] lf1 = (V720 && odd1) ? lb1 : la1;

    // t+3 : 8 bits du pixel. 720p : pixel pair 2m → OU de sa ligne (fq3) et de celle du pixel 2m+1 (fq2, au même
    // cycle à l'étage t+2) ; pixel impair 2m+1 → le même OU, gardé d'un cycle (pb_r). 480p : la ligne lue (fq3).
    wire [7:0] pb_now = fq3 | fq2;
    wire [7:0] bits3  = !V720 ? fq3 : odd3 ? pb_r : pb_now;
    wire       pix_on = bits3[3'd7 - px3] | cur3;
    //      modes graphiques hérités (comme im1r_video, im1_ref.v:896-905) : image 4 bits → le quartet du pixel ; couleur par
    //      case → encre / fond de la case ; sinon une paire pour tout l'écran ; hors de l'image : fond de VID_COLORS
    wire       gbit2  = lw2[4'd15 - lpx2];
    wire [3:0] gnib2  = (lpx2[1:0] == 2'd0) ? lw2[15:12] : (lpx2[1:0] == 2'd1) ? lw2[11:8] :
                        (lpx2[1:0] == 2'd2) ? lw2[7:4]   : lw2[3:0];
    wire [7:0] gcel2  = lpx2[3] ? lc2[7:0] : lc2[15:8];            // pixels 0-7 du mot : case de gauche (octet haut)
    wire [3:0] gcol2  = (lin2 & p_mode[2]) ? gnib2 :
                        (lin2 & p_mode[1]) ? (gbit2 ? gcel2[3:0] : gcel2[7:4]) :
                                             ((lin2 & gbit2) ? p_colors[3:0] : p_colors[7:4]);
    wire [3:0] color3 = p_mode[0] ? gcol3 : (pix_on ? attr3[3:0] : attr3[7:4]);
    //      choix de la couche (registres d'affichage : ne changent qu'au blanking)
    wire       mire3  = mire_force | (p_disp[1:0] == 2'd2);
    wire       txt3   = (p_disp[1:0] == 2'd0);                    // couche héritée : texte, ou graphique si VID_MODE[0] = 1
    //      texte par-dessus l'image : couche image, GFX_DISP[3] = 1, mode texte, pixel allumé (glyphe ou curseur)
    wire       ovl3   = (p_disp[1:0] == 2'd1) & p_disp[3] & ~p_mode[0] & pix_on;

    // t+4 : palette, mire
    reg [23:0] rgb_cga;
    always @(*) begin
        case (col4)
            4'h0: rgb_cga = 24'h000000;  4'h1: rgb_cga = 24'h0000AA;
            4'h2: rgb_cga = 24'h00AA00;  4'h3: rgb_cga = 24'h00AAAA;
            4'h4: rgb_cga = 24'hAA0000;  4'h5: rgb_cga = 24'hAA00AA;
            4'h6: rgb_cga = 24'hAA5500;  4'h7: rgb_cga = 24'hAAAAAA;
            4'h8: rgb_cga = 24'h555555;  4'h9: rgb_cga = 24'h5555FF;
            4'hA: rgb_cga = 24'h55FF55;  4'hB: rgb_cga = 24'h55FFFF;
            4'hC: rgb_cga = 24'hFF5555;  4'hD: rgb_cga = 24'hFF55FF;
            4'hE: rgb_cga = 24'hFFFF55;  default: rgb_cga = 24'hFFFFFF;
        endcase
    end
    // palette programmable : chaque quartet est doublé (0xA → 0xAA), comme sur la carte CPU
    reg  [11:0] pal_c;                    // entrée n° col4 de la palette (bits 12 × col4 + 11 … 12 × col4)
    integer pi;
    always @(*) begin
        pal_c = 12'h000;
        for (pi = 0; pi < 16; pi = pi + 1)
            if (col4 == pi) pal_c = p_pal[pi*12 +: 12];
    end
    wire [23:0] rgb_pal = {pal_c[11:8], pal_c[11:8], pal_c[7:4], pal_c[7:4], pal_c[3:0], pal_c[3:0]};
    wire [23:0] rgb_txt = p_mode[3] ? rgb_pal : rgb_cga;
    // mire : bande b → R = /b[1], V = /b[2], B = /b[0] (b = 0 blanc, 1 jaune, 2 cyan, 3 vert, 4 magenta, 5 rouge,
    // 6 bleu, 7 noir) ; cadre blanc
    wire [23:0] rgb_mire = bord4 ? 24'hFFFFFF : {{8{~bar4[1]}}, {8{~bar4[2]}}, {8{~bar4[0]}}};
    // image F16 : RGB565 → 8 bits par composante (rapport 16 §7.2) : R8 = {R5, R5[4:2]}, V8 = {V6, V6[5:4]}, B8 = {B5, B5[4:2]}
    wire [23:0] rgb_img = img4 ? {ip4[15:11], ip4[15:13], ip4[10:5], ip4[10:9], ip4[4:0], ip4[4:2]} : 24'h000000;
    wire [23:0] rgb4 = !de4 ? 24'h000000 : mire4 ? rgb_mire : txt4 ? rgb_txt : ov4 ? rgb_txt : rgb_img;

    always @(posedge clk) begin
        // t+1
        de1 <= de0; hs1 <= hs0; vs1 <= vs0; cur1 <= cur0; bord1 <= bord0; odd1 <= x[0];
        la1 <= la0; lb1 <= lb0; px1 <= px0; bar1 <= bar;
        img1 <= in_img0;
        lin1 <= lin0; lpx1 <= lpx[3:0];
        // t+2 : la VRAM a rendu vram_q ; lecture de la police (un seul port)
        fq2 <= font[{vram_q[7:0], lf1}];
        attr2 <= vram_q[15:8];
        de2 <= de1; hs2 <= hs1; vs2 <= vs1; cur2 <= cur1; bord2 <= bord1; px2 <= px1; bar2 <= bar1; odd2 <= odd1;
        img2 <= img1; ip2 <= lb_q;
        lin2 <= lin1; lpx2 <= lpx1;
        lw2  <= p_mode[2] ? (lpx1[2] ? ext_q[31:16] : ext_q[15:0]) : vram_q;   // mot de 32 bits = 2 mots de 16 : bits 15-0 d'abord
        lc2  <= attr_q;
        // t+3
        fq3 <= fq2; attr3 <= attr2; odd3 <= odd2;
        de3 <= de2; hs3 <= hs2; vs3 <= vs2; cur3 <= cur2; bord3 <= bord2; px3 <= px2; bar3 <= bar2;
        pb_r <= pb_now;
        img3 <= img2; ip3 <= ip2;
        gcol3 <= gcol2;
        // t+4
        col4 <= color3; mire4 <= mire3; txt4 <= txt3; ov4 <= ovl3;
        img4 <= img3; ip4 <= ip3;
        de4 <= de3; hs4 <= hs3; vs4 <= vs3; bord4 <= bord3; bar4 <= bar3;
        // t+5 : entrées des encodeurs
        dbg_rgb <= rgb4; dbg_de <= de4; dbg_hs <= hs4; dbg_vs <= vs4;
    end

    // =========================================================================
    // Encodeurs TMDS (reset LOCAL) : t+6
    // =========================================================================
    im1gfx_tmds_encoder u_enc_r (.clk(clk), .rst_n(rst_n), .d(dbg_rgb[23:16]), .c(2'b00),
                                 .de(dbg_de), .q(tmds_r));
    im1gfx_tmds_encoder u_enc_g (.clk(clk), .rst_n(rst_n), .d(dbg_rgb[15:8]),  .c(2'b00),
                                 .de(dbg_de), .q(tmds_g));
    im1gfx_tmds_encoder u_enc_b (.clk(clk), .rst_n(rst_n), .d(dbg_rgb[7:0]),   .c({dbg_vs, dbg_hs}),
                                 .de(dbg_de), .q(tmds_b));
endmodule


// =============================================================================
// 3. Tampon de ligne de l'image F16 (rapport 16 §4.2, §7.4, §8.2) : 2 lignes de 1 280 pixels dans 3 BSRAM
// =============================================================================
//  Écrit par le lecteur de lignes (clk_core) un MOT DE 32 BITS par cycle (= 2 pixels : bits 15-0 = pixel pair, bits 31-16 =
//  pixel impair), lu par le balayage (clk_pix) un PIXEL de 16 bits par cycle. Deux horloges : c'est la BSRAM qui fait le
//  passage d'horloge (UG285 §2.1), comme la VRAM miroir.
//  Comme il faut écrire DEUX demi-mots dans le même cycle, il faut deux mémoires différentes. Les deux lignes (A, B) de
//  640 mots tiennent dans 3 mémoires de 1 024 × 16 (3 blocs ; 2 mémoires « moitié basse / moitié haute » de 1 280 mots
//  en prendraient 4, le rapport en prévoyait 3) :
//        mot w de la ligne A :  moitié basse → X[w]                 moitié haute → Y[w]
//        mot w de la ligne B :  moitié basse → Z[w]                 moitié haute → X[640 + w]    si w < 384
//                                                                                 → Y[256 + w]    si w ≥ 384
//  (X : 640 mots de A puis 384 de B = 1 024 ; Y : 640 de A puis 256 de B ; Z : 640 de B.) À chaque cycle d'écriture les
//  deux moitiés vont donc dans deux mémoires différentes. Lecture du pixel p (mot w = p / 2, moitié h = p mod 2) :
//  ligne A : h = 0 → X[w], h = 1 → Y[w] ; ligne B : h = 0 → Z[w], h = 1 → X[640 + w] (w < 384) ou Y[256 + w].
//  Pas de reset (comme la VRAM) ; en 480p une ligne fait 320 mots au plus : mêmes formules.
module im1gfx_linebuf (
    input  wire        wclk,              // clk_core
    input  wire        we,
    input  wire        wbuf,              // ligne écrite : 0 = A, 1 = B
    input  wire [9:0]  widx,              // numéro du mot de 32 bits dans la ligne (0 … 639)
    input  wire [31:0] wdata,
    input  wire        rclk,              // clk_pix
    input  wire        rbuf,              // ligne lue
    input  wire [10:0] ridx,              // numéro du pixel (0 … 1 279)
    output wire [15:0] q                  // pixel, 1 cycle après rbuf / ridx
);
    reg [15:0] mx [0:1023];
    reg [15:0] my [0:1023];
    reg [15:0] mz [0:1023];
`ifdef IM1_SIM
    integer i;
    initial for (i = 0; i < 1024; i = i + 1) begin mx[i] = 16'h0000; my[i] = 16'h0000; mz[i] = 16'h0000; end
`endif
    // ---- écriture ----
    wire        w_bas = ~widx[9] & ~(widx[8] & widx[7]);      // widx < 384
    wire        wxe = we & (~wbuf |  w_bas);
    wire        wye = we & (~wbuf | ~w_bas);
    wire        wze = we &  wbuf;
    wire [9:0]  wxa = wbuf ? widx + 10'd640 : widx;
    wire [9:0]  wya = wbuf ? widx + 10'd256 : widx;
    wire [15:0] wxd = wbuf ? wdata[31:16] : wdata[15:0];
    wire [15:0] wyd = wdata[31:16];
    wire [15:0] wzd = wdata[15:0];
    always @(posedge wclk) if (wxe) mx[wxa] <= wxd;
    always @(posedge wclk) if (wye) my[wya] <= wyd;
    always @(posedge wclk) if (wze) mz[widx] <= wzd;
    // ---- lecture ----
    wire [9:0]  rw   = ridx[10:1];
    wire        rh   = ridx[0];
    wire        r_bas = ~rw[9] & ~(rw[8] & rw[7]);            // rw < 384
    wire [9:0]  rxa  = (rbuf & rh) ? rw + 10'd640 : rw;
    wire [9:0]  rya  = (rbuf & rh) ? rw + 10'd256 : rw;
    reg  [15:0] qx, qy, qz;
    reg  [1:0]  rsel;                     // mémoire lue : 0 = X, 1 = Y, 2 = Z (mémorisée avec l'adresse)
    always @(posedge rclk) begin
        qx <= mx[rxa]; qy <= my[rya]; qz <= mz[rw];
        rsel <= !rbuf ? (rh ? 2'd1 : 2'd0) : (!rh ? 2'd2 : (r_bas ? 2'd0 : 2'd1));
    end
    assign q = (rsel == 2'd0) ? qx : (rsel == 2'd1) ? qy : qz;
endmodule


// =============================================================================
// 4. Lecteur de lignes de l'image (client 0 de la SDRAM) et géométrie (rapport 16 §8.2, §8.4, §9) — domaine clk_core
// =============================================================================
//  GÉOMÉTRIE. À chaque blanking vertical (snap = 1) le lecteur prend une photo de GFX_DISP, DISP_BASE_H/L, DISP_W et
//  DISP_H (les mêmes valeurs que la photo des registres d'affichage, §4.2 : une modification n'apparaît qu'à l'image
//  suivante ; DISP_BASE écrit « prend effet au prochain blanking vertical », §8.4) puis calcule, en 3 cycles :
//      image affichée   img = (GFX_DISP[1:0] = 1) et DISP_W ≥ 2 et DISP_H ≥ 1
//      largeur          DISP_W est pris PAIR (bit 0 ignoré : « paire » dans le rapport) ; nw = DISP_W / 2 mots de 32 bits par
//                       ligne, limité à ce qui tient à l'écran : H_ACT / 2 mots en ×1, H_ACT / 4 en ×2
//      hauteur          nl = DISP_H lignes sources, limité à V_ACT (×1) ou V_ACT / 2 (×2)
//      taille affichée  dw = 2 nw (×1) ou 4 nw (×2) pixels, dh = nl (×1) ou 2 nl (×2) lignes
//      centrage         X0 = (H_ACT − dw) / 2, Y0 = (V_ACT − dh) / 2 (arrondi vers le bas) ; X1 = X0 + dw, Y1 = Y0 + dh
//  Le pas d'une ligne en mémoire reste DISP_W / 2 mots même si l'image est coupée.
//  [ÉCART : le rapport ne dit pas ce qui arrive quand l'image est plus grande que l'écran (ex. 1 280 × 720 en ×2).
//  Ici elle est COUPÉE à droite et en bas (le coin haut gauche de l'image est affiché plein écran, pas de centrage
//  négatif) : aucune lecture hors du tampon de ligne, aucune adresse en dehors de l'image.]
//  Valeurs rendues au balayage (geo) : voir la disposition de cp_data dans im1gfx_video ; elles sont stables à partir de
//  3 cycles après snap (impulsion geo_ok = 4e cycle) et jusqu'au snap suivant.
//
//  LECTURE. Chaque ligne source est lue UNE fois, en rafales dans une page de la puce (§8.2, §9) : de nw mots de 32 bits
//  à partir du mot DISP_BASE / 2 + s × DISP_W / 2 (adresse de mot de 32 bits sur 21 bits : A16 / 2), coupée aux frontières
//  de page (256 mots) : une ligne de 640 mots fait 3 rafales, ou 4 si elle ne commence pas en début de page. La demande
//  de la rafale suivante est présentée au front où l'ACK de la précédente est vu (elle attend la fin de la rafale en cours).
//  Les mots reçus (rvalid) sont écrits dans le tampon de ligne (A pour les lignes paires, B pour les impaires).
//  Une ligne de la mémoire est lue à partir de DISP_BASE sans retour : l'adresse boucle sur 21 bits si l'image dépasse la fin
//  de la SDRAM.
//
//  CADENCE. Au début de chaque image (4 cycles après snap) les lignes 0 et 1 sont lues tout de suite (2 « crédits » : les
//  deux tampons sont libres). Ensuite le balayage envoie une demande (go_tgl change) chaque fois qu'il COMMENCE à
//  afficher une ligne source s ≥ 1 : le tampon de la ligne s − 1 est alors libre, le lecteur y lit la ligne s + 1. Les
//  demandes sont comptées (pend), jamais perdues. Le lecteur ne lit jamais plus de nl lignes par image.
//  Fenêtre de temps d'une ligne : en ×1 une ligne de sortie, soit H_TOT cycles de clk_pix (1 650 en 720p) ; il faut
//  nw + 5 × (nombre de rafales) cycles de clk_core (≤ 660 en 720p ×1), plus l'attente d'une rafale d'un autre client
//  (≤ 261) et les accès de la fenêtre du CPU (≤ 9 cycles chacun, un par rafale) : voir le rapport, §23.
//  Si une ligne arrive trop tard le balayage le dit (late_tgl) ; rien d'autre n'est fait (l'image est fausse sur cette ligne).
//
//  Reset : celui du BUS (rst_c_n), comme les registres d'affichage. Le contrôleur SDRAM, lui, n'a qu'un reset local : un reset
//  du bus pendant une rafale laisse arriver des mots que personne n'attend (ignorés : busy = 0), et la reprise attend la fin
//  de la ligne commencée (start_pend) avant de repartir.
module im1gfx_fetch #(
    parameter integer H_ACT = 1280,
    parameter integer H_TOT = 1650,
    parameter integer V_ACT = 720,
    parameter integer V_TOT = 750
) (
    input  wire         clk,              // clk_core
    input  wire         rst_n,            // reset du bus, domaine du cœur
    // ---- valeurs vives des registres, photographiées quand snap = 1 ----
    input  wire [3:0]   r_disp,
    input  wire [5:0]   r_base_h,
    input  wire [15:0]  r_base_l,
    input  wire [15:0]  r_w,
    input  wire [15:0]  r_h,
    input  wire         snap,             // 1 cycle : début du blanking vertical
    output wire [43:0]  geo,              // géométrie pour le balayage (voir im1gfx_video)
    output reg          geo_ok,           // impulsion : geo est final
    // ---- dialogue avec le balayage (domaine pixel) ----
    input  wire         go_tgl,           // change : le balayage commence une ligne source, lire la suivante
    output reg          done_tgl,         // change : une ligne source complète est dans le tampon
    input  wire         hold,             // 1 = le lecteur de l'image 4 bits prend ou a pris le client 0 : ne pas lancer de ligne (étape 8)
    output wire         bsy,              // 1 = une ligne est en cours de lecture
    // ---- client 0 de la SDRAM ----
    output reg          req,
    output reg  [20:0]  addr,
    output reg  [8:0]   len,
    input  wire         ack,
    input  wire         rvalid,
    input  wire [31:0]  rdata,
    // ---- tampon de ligne (écriture) ----
    output wire         lb_we,
    output wire         lb_buf,
    output wire [9:0]   lb_idx,
    output wire [31:0]  lb_data
);
    localparam [14:0] MAXNW1 = H_ACT / 2;         // mots par ligne en ×1
    localparam [14:0] MAXNW2 = H_ACT / 4;         // en ×2
    localparam [15:0] MAXNL1 = V_ACT;             // lignes sources en ×1
    localparam [15:0] MAXNL2 = V_ACT / 2;         // en ×2
    localparam [10:0] HA = H_ACT, HT = H_TOT;     // mêmes valeurs à la largeur des registres
    localparam [9:0]  VA = V_ACT, VT = V_TOT;

    // =========================================================================
    // Géométrie : photo (cycle 1), nw / nl (2), dw / dh (3), X0m … Y1m (4)
    // =========================================================================
    reg  [3:0]  g_disp;
    reg  [20:0] g_base;                   // mot de 32 bits de la première ligne = A16 / 2
    reg  [14:0] g_w15;                    // DISP_W / 2 : pas d'une ligne en mots de 32 bits
    reg  [15:0] g_h;
    reg  [3:0]  sh;                       // snap retardé
    // étage 2
    reg         s_img, s_x2;
    reg  [9:0]  s_nw, s_nl;
    // étage 3
    reg         t_img, t_x2;
    reg  [10:0] t_dw;
    reg  [9:0]  t_dh;
    reg  [9:0]  t_nw, t_nl;
    // étage 4 (sorties)
    reg         o_img, o_x2;
    reg  [10:0] o_x0m, o_x1m;
    reg  [9:0]  o_y0m, o_y1m;
    reg  [9:0]  f_nw, f_nl;               // utilisés par le lecteur
    reg  [14:0] f_stride;
    reg  [20:0] f_base;
    assign geo = {o_img, o_x2, o_x0m, o_x1m, o_y0m, o_y1m};

    wire [14:0] mnw = g_disp[2] ? MAXNW2 : MAXNW1;
    wire [15:0] mnl = g_disp[2] ? MAXNL2 : MAXNL1;
    wire [10:0] x0  = (HA - t_dw) >> 1;                          // H_ACT − dw est pair
    wire [9:0]  y0  = (VA - t_dh) >> 1;
    wire [10:0] x1  = x0 + t_dw;
    wire [9:0]  y1  = y0 + t_dh;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sh <= 4'd0; geo_ok <= 1'b0;
            g_disp <= 4'd0; g_base <= 21'd0; g_w15 <= 15'd0; g_h <= 16'd0;
            s_img <= 1'b0; s_x2 <= 1'b0; s_nw <= 10'd0; s_nl <= 10'd0;
            t_img <= 1'b0; t_x2 <= 1'b0; t_dw <= 11'd0; t_dh <= 10'd0; t_nw <= 10'd0; t_nl <= 10'd0;
            o_img <= 1'b0; o_x2 <= 1'b0; o_x0m <= 11'd0; o_x1m <= 11'd0; o_y0m <= 10'd0; o_y1m <= 10'd0;
            f_nw <= 10'd0; f_nl <= 10'd0; f_stride <= 15'd0; f_base <= 21'd0;
        end else begin
            sh <= {sh[2:0], snap};
            geo_ok <= sh[2];
            // cycle 1 : photo
            if (snap) begin
                g_disp <= r_disp; g_base <= {r_base_h, r_base_l[15:1]}; g_w15 <= r_w[15:1]; g_h <= r_h;
            end
            // cycle 2 : image affichée ?, nw, nl
            if (sh[0]) begin
                s_img <= (g_disp[1:0] == 2'd1) && (g_w15 != 15'd0) && (g_h != 16'd0);
                s_x2  <= g_disp[2];
                s_nw  <= (g_w15 > mnw) ? mnw[9:0] : g_w15[9:0];
                s_nl  <= (g_h > mnl) ? mnl[9:0] : g_h[9:0];
            end
            // cycle 3 : taille affichée
            if (sh[1]) begin
                t_img <= s_img; t_x2 <= s_x2; t_nw <= s_nw; t_nl <= s_nl;
                t_dw  <= s_x2 ? {s_nw[8:0], 2'b00} : {s_nw, 1'b0};    // ×2 : nw ≤ 320 tient sur 9 bits
                t_dh  <= s_x2 ? {s_nl[8:0], 1'b0} : s_nl;
            end
            // cycle 4 : centrage, valeurs finales
            if (sh[2]) begin
                o_img <= t_img; o_x2 <= t_x2;
                o_x0m <= (x0 == 11'd0) ? HT - 11'd1 : x0 - 11'd1;
                o_x1m <= x1 - 11'd1;
                o_y0m <= (y0 == 10'd0) ? VT - 10'd1 : y0 - 10'd1;
                o_y1m <= y1 - 10'd1;
                f_nw <= t_nw; f_nl <= t_nl; f_stride <= g_w15; f_base <= g_base;
            end
        end
    end

    // =========================================================================
    // Lecteur de lignes
    // =========================================================================
    reg  [2:0]  go_s;                     // go_tgl recopié (2 bascules) + valeur précédente
    wire        go_ev = go_s[2] ^ go_s[1];
    reg         act;                      // une image est à lire dans cette image
    reg         start_pend;               // départ d'image demandé (attend la fin de la ligne en cours)
    reg         busy;                     // une ligne est en cours de lecture
    reg  [3:0]  pend;                     // lignes à lire (crédits), saturé à 15
    reg  [9:0]  nfet;                     // lignes déjà lancées
    reg  [20:0] lsa;                      // mot de 32 bits de la prochaine ligne à lire
    reg  [20:0] wa;                       // prochain mot de 32 bits à DEMANDER
    reg  [9:0]  rq_rem, gt_rem;           // mots restant à demander / à recevoir
    reg         wb;                       // tampon de la ligne en cours
    reg  [9:0]  wi;                       // prochain mot de la ligne à écrire dans le tampon
    wire [8:0]  room   = 9'd256 - {1'b0, wa[7:0]};              // mots restant dans la page
    wire [9:0]  rq_len = (rq_rem < {1'b0, room}) ? rq_rem : {1'b0, room};
    wire        take   = act & ~busy & ~start_pend & (pend != 4'd0) & (nfet != f_nl) & ~hold;
    assign bsy = busy;
    wire        last_w = busy & rvalid & (gt_rem == 10'd1);
    assign lb_we   = busy & rvalid;
    assign lb_buf  = wb;
    assign lb_idx  = wi;
    assign lb_data = rdata;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            go_s <= 3'b000; act <= 1'b0; start_pend <= 1'b0; busy <= 1'b0; pend <= 4'd0; nfet <= 10'd0;
            lsa <= 21'd0; wa <= 21'd0; rq_rem <= 10'd0; gt_rem <= 10'd0; wb <= 1'b0; wi <= 10'd0;
            req <= 1'b0; addr <= 21'd0; len <= 9'd1; done_tgl <= 1'b0;
        end else begin
            go_s <= {go_s[1:0], go_tgl};
            if (geo_ok) start_pend <= 1'b1;
            // crédits : + 1 par demande du balayage, − 1 par ligne lancée
            if (go_ev && !take && pend != 4'd15) pend <= pend + 4'd1;
            else if (!go_ev && take) pend <= pend - 4'd1;
            if (start_pend && !busy && !req && !geo_ok) begin    // départ d'image : 2 lignes tout de suite
                start_pend <= 1'b0; act <= o_img; lsa <= f_base; nfet <= 10'd0; pend <= 4'd2;
            end else if (take) begin                              // lance une ligne
                busy <= 1'b1; wb <= nfet[0]; wa <= lsa; lsa <= lsa + {6'd0, f_stride};
                rq_rem <= f_nw; gt_rem <= f_nw; wi <= 10'd0; nfet <= nfet + 10'd1;
            end
            if (busy) begin
                // demandes de rafales : la suivante est présentée au front où l'ACK de la précédente est vu
                if ((ack || !req) && rq_rem != 10'd0) begin
                    req <= 1'b1; addr <= wa; len <= rq_len[8:0];                          // 1 … 256
                    wa <= wa + {11'd0, rq_len}; rq_rem <= rq_rem - rq_len;
                end else if (ack) req <= 1'b0;
                // mots reçus
                if (rvalid) begin
                    wi <= wi + 10'd1; gt_rem <= gt_rem - 10'd1;
                    if (gt_rem == 10'd1) begin busy <= 1'b0; done_tgl <= ~done_tgl; end
                end
            end
        end
    end
endmodule


// =============================================================================
// 5. Attributs de couleur par case, miroir (rapport 16 §5.3, §7.4) : 384 mots de 16 bits = 1 bloc BSRAM
// =============================================================================
//  Copie de la mémoire d'attributs de la carte CPU (im1r_attr) : écrite par le cœur (clk_core) avec les écritures miroir
//  0x8C00-0x8D7F, lue par le balayage (clk_pix) ; deux ports à horloges différentes (UG285 §2.1). Étape 11 : le port du cœur
//  relit aussi (wq) : quand la carte CPU n'a plus de mémoire d'attributs (CPU_VIDEO = 0), le CPU lit ses attributs ICI. Mot = 2 cases de 8 × 8 pixels,
//  octet haut = case de gauche : {fond[7:4], encre[3:0]} chacun. Pas de reset (comme la carte CPU) ; 0 à la mise sous tension.
module im1gfx_attr (
    input  wire        wclk,              // clk_core
    input  wire        we,
    input  wire [8:0]  waddr,             // 0 … 383
    input  wire [15:0] wdata,
    output reg  [15:0] wq,                // étape 11 (CPU_VIDEO = 0, §16) : mot waddr relu dans le domaine wclk, 1 cycle après (sans écriture)
    input  wire        rclk,              // clk_pix
    input  wire [8:0]  raddr,             // 0 … 383 (au-delà : replié sur 0, comme la carte CPU)
    output reg  [15:0] q                  // mot lu, 1 cycle après l'adresse
);
    reg [15:0] mem [0:383];
`ifdef IM1_SIM
    integer i;
    initial for (i = 0; i < 384; i = i + 1) mem[i] = 16'h0000;
`endif
    wire [8:0] rix = (raddr < 9'd384) ? raddr : 9'd0;
    // port A (wclk) : écriture OU lecture à la même adresse, écrit exactement comme im1r_attr de la carte CPU (1 bloc BSRAM double
    // port). Le décodeur n'envoie ici que 0x8C00-0x8D7F (waddr 0 … 383) ; wq n'est prise en compte que pour une lecture d'attribut.
    always @(posedge wclk) begin
        if (we) mem[waddr] <= wdata;
        else    wq <= mem[waddr];
    end
    always @(posedge rclk) q <= mem[rix];
endmodule


// =============================================================================
// 6. Tampon de ligne de l'image 4 bits (rapport 16 §7.4) : 2 lignes de 32 mots de 32 bits = 1 bloc BSRAM
// =============================================================================
//  Une ligne de l'image 4 bits = 64 mots de 16 bits (4 pixels chacun) = 32 mots de 32 bits ; le mot de 16 bits pair (A16 pair)
//  est dans les bits 15-0. Écrit par im1gfx_fetch4 (clk_core) un mot de 32 bits par cycle, lu par le balayage (clk_pix) ; le
//  demi-tampon est la parité du numéro de ligne (comme le tampon de la carte CPU : {cur_line[0], idx}).
module im1gfx_lb4 (
    input  wire        wclk,              // clk_core
    input  wire        we,
    input  wire        wbuf,              // demi-tampon écrit (parité de la ligne)
    input  wire [4:0]  widx,              // mot de 32 bits dans la ligne (0 … 31)
    input  wire [31:0] wdata,
    input  wire        rclk,              // clk_pix
    input  wire [5:0]  raddr,             // {demi-tampon, mot de 32 bits}
    output reg  [31:0] q                  // mot lu, 1 cycle après l'adresse
);
    reg [31:0] mem [0:63];
`ifdef IM1_SIM
    integer i;
    initial for (i = 0; i < 64; i = i + 1) mem[i] = 32'd0;
`endif
    always @(posedge wclk) if (we) mem[{wbuf, widx}] <= wdata;
    always @(posedge rclk) q <= mem[raddr];
endmodule


// =============================================================================
// 7. Récupérateur de lignes de l'image 4 bits et FB_SHOW (rapport 12, rapport 16 §6.2, §7.2, §8.2) — domaine clk_core
// =============================================================================
//  Image 256 × 144, 4 bits par pixel (pixel de gauche = bits 15-12 d'un mot de 16 bits) = 64 mots de 16 bits par ligne, 9 216
//  mots, rangée dans les banques 504 … 507 de la SDRAM de la carte (A16 0x3F0000-0x3F7FFF) : image 0 à FB_BANK0 (A16 =
//  {504, 13'b0}), image 1 à FB_BANK0 + 2 ; ligne L à A16 = base + L × 64, soit le mot de 32 bits (A16 / 2) base32 + L × 32 :
//  UNE rafale de 32 mots de 32 bits par ligne (dans une page de la puce : 32 divise 256).
//  FB_SHOW (rapport 16 §6.2 : GFX_STAT[7] = image affichée = image demandée). À chaque début de blanking vertical (snap) on
//  prend en photo FB_SHOW (r_show) : c'est l'image de la trame qui commence (comme la carte CPU, où le choix est pris au début
//  de l'image 4 bits : une trame vient toujours d'UNE seule image). show_l = cette photo = « image affichée » ; la CPU écrit
//  FB_SHOW puis attend GFX_STAT[7] = 1 avant de réécrire l'ancienne image : l'ancienne image n'est plus lue. [ÉCART : le rapport
//  ne dit pas ce qu'est « affichée » quand l'image 4 bits n'est pas la couche montrée ; ici show_l est pris à CHAQUE
//  blanking, même hors mode image 4 bits : une attente de GFX_STAT[7] ne se bloque jamais, elle dure au plus une trame.]
//  Cadence comme im1gfx_fetch : au snap, les lignes 0 et 1 sont lues tout de suite (2 « crédits »), puis le balayage envoie une
//  demande (go_tgl) à chaque fois qu'il COMMENCE une ligne source s ≥ 1 ; la ligne s + 1 est lue dans le demi-tampon de la
//  ligne s − 1. Lecture seulement si r_act (photo de « couche héritée, VID_MODE[0] = 1 et [2] = 1 »). Le lecteur ne lit jamais
//  plus de 144 lignes par image. Partage du client 0 avec im1gfx_fetch : jamais deux lignes en même temps (hold / busy).
module im1gfx_fetch4 #(
    parameter [8:0] FB_BANK0 = 9'd504     // image 0 : banques FB_BANK0 et +1 ; image 1 : +2 et +3 (FB_BANK0 pair)
) (
    input  wire         clk,              // clk_core
    input  wire         rst_n,            // reset du bus, domaine du cœur
    input  wire         snap,             // 1 cycle : début du blanking vertical
    input  wire         r_act,            // (photographié à snap) l'image 4 bits est affichée dans cette trame
    input  wire         r_show,           // (photographié à snap) FB_SHOW : image demandée
    output reg          show_l,           // image « affichée » (photo de FB_SHOW au dernier blanking)
    input  wire         go_tgl,           // change : le balayage commence une ligne source, lire la suivante
    output reg          done_tgl,         // change : une ligne source complète est dans le tampon
    input  wire         hold,             // 1 = le lecteur de l'image F16 utilise le client 0 : ne pas lancer de ligne
    output wire         bsy,              // 1 = une ligne est en cours de lecture (client 0 pris)
    output wire         tk,               // 1 = une ligne est lancée à ce front (le lecteur de l'image F16 doit attendre)
    // ---- client 0 de la SDRAM ----
    output reg          req,
    output reg  [20:0]  addr,
    output wire [8:0]   len,
    input  wire         ack,
    input  wire         rvalid,
    input  wire [31:0]  rdata,
    // ---- tampon de ligne (écriture) ----
    output wire         lb_we,
    output wire         lb_buf,
    output wire [4:0]   lb_idx,
    output wire [31:0]  lb_data
);
    localparam [20:0] BASE32 = {FB_BANK0, 12'd0};            // mot de 32 bits de l'image 0 = A16 / 2 = {banque, 12'b0}
    localparam [20:0] IMG1   = 21'd8192;                     // image 1 = + 2 banques de 8 192 mots de 16 bits = 8 192 mots de 32
    reg  [2:0]  go_s;                     // go_tgl recopié (2 bascules) + valeur précédente
    wire        go_ev = go_s[2] ^ go_s[1];
    reg         act_n, show_n;            // photos
    reg         act;                      // une image est à lire dans cette trame
    reg         start_pend;               // départ de trame demandé (attend la fin de la ligne en cours)
    reg         busy;
    reg  [3:0]  pend;                     // lignes à lire (crédits), saturé à 15
    reg  [7:0]  nfet;                     // lignes déjà lancées (0 … 144)
    reg  [20:0] lsa;                      // mot de 32 bits de la prochaine ligne à lire
    reg         wb;                       // demi-tampon de la ligne en cours
    reg  [4:0]  wi;                       // prochain mot de la ligne à écrire
    wire        take   = act & ~busy & ~start_pend & (pend != 4'd0) & (nfet != 8'd144) & ~hold & ~req;
    assign bsy     = busy;
    assign tk      = take;
    assign len     = 9'd32;
    assign lb_we   = busy & rvalid;
    assign lb_buf  = wb;
    assign lb_idx  = wi;
    assign lb_data = rdata;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            go_s <= 3'b000; act_n <= 1'b0; show_n <= 1'b0; act <= 1'b0; start_pend <= 1'b0; busy <= 1'b0; pend <= 4'd0;
            nfet <= 8'd0; lsa <= 21'd0; wb <= 1'b0; wi <= 5'd0; req <= 1'b0; addr <= 21'd0; done_tgl <= 1'b0; show_l <= 1'b0;
        end else begin
            go_s <= {go_s[1:0], go_tgl};
            if (snap) begin
                act_n <= r_act; show_n <= r_show; show_l <= r_show; start_pend <= 1'b1;
            end
            // crédits : + 1 par demande du balayage, − 1 par ligne lancée
            if (go_ev && !take && pend != 4'd15) pend <= pend + 4'd1;
            else if (!go_ev && take) pend <= pend - 4'd1;
            if (start_pend && !snap && !busy && !req) begin      // départ de trame : 2 lignes tout de suite
                start_pend <= 1'b0; act <= act_n; lsa <= BASE32 + (show_n ? IMG1 : 21'd0); nfet <= 8'd0; pend <= 4'd2;
            end else if (take) begin                              // lance une ligne : une seule rafale de 32 mots
                busy <= 1'b1; wb <= nfet[0]; req <= 1'b1; addr <= lsa; lsa <= lsa + 21'd32;
                wi <= 5'd0; nfet <= nfet + 8'd1;
            end
            if (ack) req <= 1'b0;
            if (busy && rvalid) begin
                wi <= wi + 5'd1;
                if (wi == 5'd31) begin busy <= 1'b0; done_tgl <= ~done_tgl; end
            end
        end
    end
endmodule
