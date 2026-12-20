// =============================================================================
//  IM-1 — CARTE GRAPHIQUE : VIDÉO (rapport 16 §8), étape 2
// =============================================================================
//  Contenu :
//    1. im1gfx_vram   VRAM miroir 3 072 × 16 (BSRAM) : écrite côté cœur (clk_core), lue côté pixel (clk_pix)
//    2. im1gfx_video  balayage 720p / 480p, mire, texte 80 × 30, encodeurs TMDS (tout en clk_pix)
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
//    - du NOIR sinon : image F16 (GFX_DISP = 1, étape 4), modes graphiques hérités (VID_MODE[0] = 1, étape 8),
//      GFX_DISP = 3 (valeur non définie par le rapport).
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
//  Disposition de cp_data (CP_W = 222 bits, même ordre que dans im1gfx_core) :
//    [221:218] GFX_DISP[3:0]   [217:206] CURSOR_POS   [205:204] CURSOR_CTRL   [203:200] VID_MODE[3:0]
//    [199:192] VID_COLORS      [191:0]   palette : entrée i (12 bits {R, V, B}) en [12i+11 : 12i]
//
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
    input  wire [221:0] cp_data,          // photo des registres, stable quand cp_tgl change
    input  wire         cp_tgl,           // change à chaque photo prête
    output reg          vb_tgl,           // change au début de chaque blanking vertical
    output reg          vblank,           // 1 = balayage dans le blanking vertical (GFX_STAT[6])
    // ---- VRAM miroir (port de lecture) ----
    output wire [11:0]  vram_addr,
    input  wire [15:0]  vram_q,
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
    reg  [2:0]   cp_s;                    // cp_tgl recopié (2 bascules) + valeur précédente
    always @(posedge clk or negedge rst_bus_n) begin
        if (!rst_bus_n) begin
            vb_tgl <= 1'b0; vblank <= 1'b0; cp_s <= 3'b000;
            p_disp <= 4'd0; p_cpos <= 12'd0; p_cctl <= 2'd0; p_mode <= 4'd0; p_colors <= 8'h0F; p_pal <= PAL_CGA;
        end else begin
            if (fin_ligne && y == V_ACT - 1) vb_tgl <= ~vb_tgl;     // début du blanking vertical
            vblank <= (y >= V_ACT);
            cp_s <= {cp_s[1:0], cp_tgl};
            if (cp_s[2] != cp_s[1])                                 // la photo du cœur est prête (et stable)
                {p_disp, p_cpos, p_cctl, p_mode, p_colors, p_pal} <= cp_data;
        end
    end

    // =========================================================================
    // Étage t : adresse de la case, curseur, mire
    // =========================================================================
    wire [6:0]  col   = V720 ? x[10:4] : x[9:3];
    wire [5:0]  row   = V720 ? {1'b0, trow} : y[9:4];
    // index = rangée × 80 + colonne = (rangée << 6) + (rangée << 4) + colonne (pas de multiplieur)
    wire [11:0] index = {row, 6'b0} + {2'b0, row, 4'b0} + {5'b0, col};
    assign vram_addr  = index;
    wire [3:0]  la0   = V720 ? {tj, tp == 2'd2} : y[3:0];          // ligne de la police lue par le port A
    wire [3:0]  lb0   = V720 ? {tj, tp != 2'd0} : y[3:0];          // ligne lue par le port B (720p seulement)
    wire        lcur0 = V720 ? (tj == 3'd7) : (y[3:0] >= 4'd14);   // lignes du soulignement
    wire [2:0]  px0   = V720 ? x[3:1] : x[2:0];                    // pixel dans le caractère (doublé en 720p)
    wire        blink_on = ~p_cctl[1] | frame[5];                  // bit 5 : ≈ 0,53 s
    wire        cur0  = (index == p_cpos) && lcur0 && p_cctl[0] && blink_on;
    wire        bord0 = (x == 11'd0) || (x == H_ACT - 1) || (y == 10'd0) || (y == V_ACT - 1);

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

    // t+1 : ligne de la police à lire (720p : 2 lignes, une par cycle)
    wire [3:0] lf1 = (V720 && odd1) ? lb1 : la1;

    // t+3 : 8 bits du pixel. 720p : pixel pair 2m → OU de sa ligne (fq3) et de celle du pixel 2m+1 (fq2, au même
    // cycle à l'étage t+2) ; pixel impair 2m+1 → le même OU, gardé d'un cycle (pb_r). 480p : la ligne lue (fq3).
    wire [7:0] pb_now = fq3 | fq2;
    wire [7:0] bits3  = !V720 ? fq3 : odd3 ? pb_r : pb_now;
    wire       pix_on = bits3[3'd7 - px3] | cur3;
    wire [3:0] color3 = pix_on ? attr3[3:0] : attr3[7:4];
    //      choix de la couche (registres d'affichage : ne changent qu'au blanking)
    wire       mire3  = mire_force | (p_disp[1:0] == 2'd2);
    wire       txt3   = (p_disp[1:0] == 2'd0) & ~p_mode[0];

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
    wire [23:0] rgb4 = !de4 ? 24'h000000 : mire4 ? rgb_mire : txt4 ? rgb_txt : 24'h000000;

    always @(posedge clk) begin
        // t+1
        de1 <= de0; hs1 <= hs0; vs1 <= vs0; cur1 <= cur0; bord1 <= bord0; odd1 <= x[0];
        la1 <= la0; lb1 <= lb0; px1 <= px0; bar1 <= bar;
        // t+2 : la VRAM a rendu vram_q ; lecture de la police (un seul port)
        fq2 <= font[{vram_q[7:0], lf1}];
        attr2 <= vram_q[15:8];
        de2 <= de1; hs2 <= hs1; vs2 <= vs1; cur2 <= cur1; bord2 <= bord1; px2 <= px1; bar2 <= bar1; odd2 <= odd1;
        // t+3
        fq3 <= fq2; attr3 <= attr2; odd3 <= odd2;
        de3 <= de2; hs3 <= hs2; vs3 <= vs2; cur3 <= cur2; bord3 <= bord2; px3 <= px2; bar3 <= bar2;
        pb_r <= pb_now;
        // t+4
        col4 <= color3; mire4 <= mire3; txt4 <= txt3;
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
