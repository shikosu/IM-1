// =============================================================================
//  IM-1 — CARTE GRAPHIQUE : les triangles (TRI_2D, TRI_TEX), VERSION 2 du moteur (rapport 18 ; première version : rapport 16 §10.3, §11, §15)
// =============================================================================
//  Trois modules :
//    im1gfx_rdiv     un seul diviseur exact pour tous les gradients (il remplace les 12 diviseurs série de la version 1)
//    im1gfx_tri      rejets, setup, parcours en serpentin, couleur du pixel (texture, perspective), sortie vers la SDRAM
//    im1gfx_texmem   mémoire de texture, 8 192 texels RGB565 (8 BSRAM)
//
//  Référence bit à bit : outils/gfx_model.py, Moteur(v2 = True). Avec les bits 6 à 12 de SET_STATE à 0, l'image est celle de la version 1.
//
//  1. LE TRAJET D'UN TRIANGLE
//     L'interpréteur (moteur_gfx.v) écrit les sommets (tw_we, tw_i, tw_d) puis donne go. rdy = 1 : il peut préparer le triangle suivant, même
//     si le précédent est encore en train d'être dessiné. Trois étapes travaillent en même temps, chacune sur son triangle ou sa travée :
//        sommets du triangle n + 1 → [setup] → [parcours + pixels] du triangle n → [sortie] des travées déjà finies
//     busy = 0 seulement quand tout est écrit : l'interpréteur attend busy = 0 avant toute commande qui n'est pas un triangle.
//
//  2. SETUP (états F_*, H_*) avec 2 multiplieurs 18 × 18 partagés, 4 étages :
//        D = (x1-x0)(y2-y0) - (x2-x0)(y1-y0) ; D = 0 ou face arrière éliminée : rejet ; D < 0 : sommets 1 et 2 échangés, D := -D ;
//        boîte découpée à la cible (vide : fin sans rejet) ; pendant ce temps im1gfx_rdiv calcule 1/D ;
//        [perspective : u_i := (u_i · z_i) >> 16, idem v_i] ; E_i à l'origine ; adresse de la 1re ligne ;
//        numérateurs Nx_u = (u1-u0)·A1 + (u2-u0)·A2, Ny_u idem avec B → file → diviseur → gx_u, gy_u = floor(N · 2^20 / D) ;
//        origines o_u = u0 · 65 536 + ((gx_u · ox + gy_u · oy) >> 4), en produits partiels de 16 bits.
//     LARGEURS : D < 2^32 ; E_i sur 33 bits signés ; z, u, v sur 33 bits et R8, V8, B8 sur 25 bits, additions modulo 2^33 et 2^25 : un pixel DEDANS a
//     une valeur entre celles des sommets, à 8 193 / 65 536 près ; le bit de tête ne vaut 1 que pour une valeur négative (le pixel vaut alors 0).
//
//  3. PARCOURS : une ligne vers la droite, la suivante vers la gauche. À la fin d'une ligne on descend sur place, on recule jusqu'à être devant
//     le segment de la nouvelle ligne, puis on avance. On ne traverse donc plus la boîte entière : un triangle fin et oblique coûte 5 fois moins.
//     Chaque E_i contient déjà le biais de la règle haut-gauche : « dedans » = les 3 bits de signe à 0.
//
//  4. PIXEL : 10 étages (K1 à K10), un pixel par cycle, sans arrêt possible.
//     Perspective (st[6]) : u = U / Z par une table de 1 024 inverses : Z est décalé pour que son bit 31 vaille 1, m = les 10 bits suivants,
//     u = ((U décalé) >> 15) · floor(2^28 / (2 049 + 2m)) >> 17 ; erreur mesurée : moins de 0,15 texel. Le décalage est une multiplication par 2^s.
//     Filtrage (st[9]) : le point lu est décalé de -96, -32, +32 ou +96 (1/256 de texel) selon (px, py) modulo 2 : le bord entre deux texels est tramé.
//     Puis texel, modulation (T8 · (C8 + 1)) >> 8, tramage de Bayer (st[4]), RGB565. Étiquette (st[10]) : Z écrit et comparé = {st[12:11], z[15:2]}.
//
//  5. SORTIE : deux tampons de travée (moitiés de ME et MO) : le parcours remplit l'un pendant que l'autre part en SDRAM. Pour une travée :
//     Z lu (st[0]), couleur lue (st[5]), couleur écrite, Z écrit (st[1]) ; chaque rafale est demandée dès que la précédente est acceptée, sauf la
//     1re écriture, qui attend les mots lus. Le test z > Z (strict) et le mélange sont faits pendant l'écriture ; un pixel refusé est masqué.
//     Mélange (st[5]) : st[8:7] = 0 : 50 % ; 1 : 25 % de la source ; 2 : 75 % ; 3 : additif saturé.
//
//  6. COÛT MESURÉ (cycles de clk_core par triangle, du 1er mot au suivant ; version 1 → version 2) :
//        10 pixels, Z + Gouraud     360 →    207        1 000 pixels, Z + texture                4 250 →  2 464
//        100 pixels, Z + Gouraud    874 →    490        1 000 pixels, Z + texture + mélange      5 380 →  3 230
//        1 000 pixels, Z + Gouraud  4 219 →  2 454      30 000 pixels, Z + Gouraud              86 494 → 52 189
//        1 000 pixels sans Z        2 243 →  1 330      triangle fin oblique de 200 pixels      15 669 →  2 708
//
//  7. SYNTHÈSE Gowin de la carte entière (22/12/2026, rapport 18 §8) : 12 732 cases (720p) / 12 661 (480p) sur 20 736, 32 BSRAM, 10 DSP ;
//     clk_core 78,2 / 86,6 MHz, marge +0,68 / +1,92 ns. Chemin le plus long : busy (états fs) → sélection du client n°2 → tampon du BLIT.
//     Les additions des 6 attributs sont faites en logique (Gowin ne suit pas syn_dspstyle ici, il n'y a pas d'ALU54D dans le rapport).
//     BSRAM : ME, MO, ZOLD, COLD, table des inverses, table du diviseur, 8 de texture. RAM distribuée : file des numérateurs, gradients.
//     Tables et mémoires sont remplies par des blocs initial (Gowin les lit aussi).
// =============================================================================
`timescale 1ns/1ps

// -----------------------------------------------------------------------------
//  im1gfx_rdiv : UN diviseur exact pour tous les gradients d'un triangle (rapport 17, A-2) : q = floor(N · 2^20 / D) modulo 2^37.
//  Tous les gradients ont le même diviseur D : 1/D est calculé une fois (table 1 024 × 17 + une itération de Newton-Raphson), puis chaque
//  quotient sort en 4 CHIFFRES de 13 bits : chiffre estimé q^ = ((r >> 15) · R) >> 20, reste exact r · 2^13 + b - q^ · Dn, une seule
//  correction possible (+1), parce que l'erreur d'un chiffre est < 0,319 (démontré : rapports/17_annexes/verif_A/rdiv_model.py).
//  4 divisions avancent en même temps (anneau de 4 étages) : 16 cycles par quotient, 4 quotients par tour.
//  Interface : den_start + den (D, 1 à 2^32 - 1, seulement quand aucune division n'est en cours) ; ready ~ 8 cycles après ; puis un numérateur
//  par cycle où in_valid = in_ready = 1 (mag = N < 0 ? ~N : N, neg = N < 0) ; les quotients sortent dans le même ordre (out_valid).
// -----------------------------------------------------------------------------
module im1gfx_rdiv (
    input  wire        clk, rst_n,
    input  wire        den_start,
    input  wire [31:0] den,
    output reg         ready,
    input  wire        in_valid,
    output wire        in_ready,
    input  wire [31:0] mag,
    input  wire        neg,
    output reg         out_valid,
    output reg  [36:0] q
);
    // ---- préparation : 1 cycle par étape (un seul 1 se déplace dans pp) ----
    reg  [6:0]  pp;
    reg  [31:0] dreg, Dn;                  // D ; D normalisé (bit 31 = 1)
    reg  [4:0]  s;                         // zéros en tête de D
    reg  [51:0] mask;                      // (2^20 - 1) << s : les 20 uns ajoutés à un numérateur négatif
    reg  [16:0] R0;
    reg  [17:0] R;                         // ~ 2^48 / Dn, par défaut
    function [4:0] lzc;
        input [31:0] x;
        integer k;
        begin
            lzc = 5'd31;
            for (k = 0; k < 32; k = k + 1) if (x[k]) lzc = 31 - k;
        end
    endfunction
    // ---- décaleur 32 → 63 bits : 2 multiplications par 2^s[3:0], puis un choix sur s[4] ----
    reg  [15:0] pw;
    wire [31:0] sh_in = pp[0] ? dreg : pp[2] ? 32'h000FFFFF : mag;
    reg  [31:0] ml, mh;
    always @(posedge clk) begin ml <= sh_in[15:0] * pw; mh <= sh_in[31:16] * pw; end
    wire [47:0] p48 = {16'd0, ml} | {mh, 16'd0};             // bits disjoints : OU
    wire [62:0] sh_out = s[4] ? {p48[46:0], 16'd0} : {15'd0, p48};
    // ---- table 2^27 / (1 025 + i), 1 BSRAM ----
    reg  [16:0] rom [0:1023];
    integer i;
    initial for (i = 0; i < 1024; i = i + 1) rom[i] = (1 << 27) / (1025 + i);
    always @(posedge clk) R0 <= rom[Dn[30:21]];
    // ---- multiplieur commun : Newton-Raphson, puis estimation des chiffres ----
    reg  [31:0] r0;
    wire [17:0] dh = {1'b0, Dn[31:15]} + 18'd1;
    reg  [35:0] ma;
    wire [33:0] E  = 34'h200000000 - ma[33:0];
    wire [17:0] a0 = pp[4] ? dh : pp[5] ? {1'b0, R0} : {1'b0, r0[31:15]};
    wire [17:0] b0 = pp[4] ? {1'b0, R0} : pp[5] ? E[23:6] : R;
    always @(posedge clk) ma <= a0 * b0;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin pp <= 7'd0; ready <= 1'b0; end
        else begin
            pp <= {pp[5:0], den_start};
            if (den_start) ready <= 1'b0; else if (pp[6]) ready <= 1'b1;
        end
    always @(posedge clk) begin
        if (den_start) begin dreg <= den; s <= lzc(den); pw <= 16'd1 << (lzc(den) & 5'd15); end
        if (pp[1]) Dn <= sh_out[31:0];
        if (pp[3]) mask <= sh_out[51:0];
        if (pp[6]) R <= {1'b0, R0} + {10'd0, ma[34:27]};
    end
    // ---- anneau : 4 étages, 1 chiffre par tour, 4 tours ----
    reg         v0, v1, v2, v3, n0, n1, n2, n3;
    reg  [1:0]  c0, c1, c2, c3;
    reg  [31:0] r1, r2;
    reg  [51:0] y0, y1, y2, y3;            // chiffres restants (poids forts), puis quotient (poids faibles)
    reg  [12:0] q2, q3;
    reg  [33:0] d3;
    wire [12:0] qh = ma[32:20];
    reg  [28:0] plo, phi;                  // q^ × Dn en 2 multiplications
    always @(posedge clk) begin plo <= qh * Dn[15:0]; phi <= qh * Dn[31:16]; end
    wire [33:0] prod = {5'd0, plo} + {phi[17:0], 16'd0};
    wire [34:0] dm   = {1'b0, d3} - {3'd0, Dn};
    wire        c    = ~dm[34];            // correction
    wire [31:0] rn   = c ? dm[31:0] : d3[31:0];
    wire [12:0] dig  = q3 + {12'd0, c};
    wire [51:0] yn   = {y3[38:0], dig};
    wire        fin  = v3 & (c3 == 2'd3);
    reg         lv, ln;                    // numérateur accepté au cycle précédent (produits du décaleur)
    wire        libre = ~v2 | (c2 == 2'd3);
    assign in_ready = ready & libre;
    wire        acc  = in_valid & in_ready;
    wire        keep = v3 & ~fin;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin v0 <= 1'b0; v1 <= 1'b0; v2 <= 1'b0; v3 <= 1'b0; lv <= 1'b0; out_valid <= 1'b0; end
        else begin
            lv <= acc;
            v0 <= keep | lv; v1 <= v0; v2 <= v1; v3 <= v2;
            out_valid <= fin;
        end
    always @(posedge clk) begin
        if (acc) ln <= neg;
        r0 <= lv ? {1'b0, sh_out[62:32]} : rn;                               // entrée d'une division, ou tour suivant
        y0 <= lv ? ({sh_out[31:0], 20'd0} | (ln ? mask : 52'd0)) : yn;
        n0 <= lv ? ln : n3;
        c0 <= lv ? 2'd0 : c3 + 2'd1;
        r1 <= r0; y1 <= y0; n1 <= n0; c1 <= c0;
        r2 <= r1; y2 <= y1; n2 <= n1; c2 <= c1; q2 <= qh;
        y3 <= y2; n3 <= n2; c3 <= c2; q3 <= q2;
        d3 <= {r2[20:0], y2[51:39]} - prod;
        if (fin) q <= yn[36:0] ^ {37{n3}};
    end
endmodule


// -----------------------------------------------------------------------------
//  TRI_2D, TRI_TEX
// -----------------------------------------------------------------------------
module im1gfx_tri #(
    parameter integer BURST_MAX = 64         // mots de 32 bits au plus par rafale (comme le moteur 2D)
) (
    input  wire         clk,                 // clk_core
    input  wire         rst_n,               // reset du BUS
    // ---- les mots de la commande (x0 y0 z0 c0 x1 y1 z1 c1 x2 y2 z2 c2, puis u0 v0 u1 v1 u2 v2), venant de l'interpréteur ----
    input  wire         tw_we,
    input  wire [4:0]   tw_i,
    input  wire [15:0]  tw_d,
    input  wire         tx,                  // avec go : TRI_TEX ; 0 : TRI_2D
    input  wire         go,                  // impulsion : dessiner (seulement si rdy = 1)
    output wire         rdy,                 // 1 : les sommets peuvent être écrits et go donné (même pendant le dessin du triangle précédent)
    output wire         busy,                // 1 de go + 1 cycle jusqu'à la fin de toutes les rafales
    // ---- contexte du moteur : stable tant que busy = 1 (l'interpréteur attend la fin avant de le changer) ----
    input  wire [15:0]  st,                  // SET_STATE (rapport 18) : [0] test Z, [1] écriture Z, [2] Gouraud, [3] faces arrière, [4] tramage, [5] mélange,
                                             //   [6] perspective, [8:7] mode de mélange, [9] filtrage par tramage, [10] étiquette de Z, [12:11] sa valeur
    input  wire [21:0]  tb,                  // base de la cible couleur (A16, paire)
    input  wire [21:0]  zb,                  // base du plan Z (paire)
    input  wire [15:0]  tW,                  // largeur et hauteur de la cible couleur
    input  wire [15:0]  tH,
    // ---- texture : taille de la texture chargée, et écriture de la mémoire par LOAD_TEX ----
    input  wire [1:0]   tx_wl,               // W = 8 << tx_wl
    input  wire [1:0]   tx_hl,               // H = 8 << tx_hl
    input  wire [3:0]   tx_sl,               // 1er texel = 512 × tx_sl (SET_TEX)
    input  wire         lt_start,
    input  wire         lt_pd,
    input  wire         lt_v,
    input  wire         lt_l,                // avec lt_v : dernier mot du LOAD_TEX
    // ---- compteurs ----
    output reg          rej,                 // impulsion : triangle rejeté (GFX_REJ + 1)
    output reg  [1:0]   pix_add,             // mots de 16 bits écrits (GFX_PIX), 2 cycles après la demande du mot
    // ---- client de la SDRAM (interface : en-tête de sdram_gfx.v) ----
    output reg          req,
    output reg          we,
    output reg  [20:0]  addr,
    output reg  [8:0]   len,
    input  wire         ack,
    input  wire         wreq_in,             // impulsions du client n°2 : ignorées hors dessin
    output reg  [31:0]  wdata,
    output reg  [1:0]   wmask,
    input  wire         rvalid_in,
    input  wire [31:0]  rdata
);
    // mot d'état
    wire        ztest = st[0], zwr = st[1], gour = st[2], cull = st[3], dith = st[4], tr = st[5], persp = st[6], fbil = st[9], ztag = st[10];
    wire [1:0]  bl = st[8:7], tagv = st[12:11];

    // =========================================================================
    // 1. Sommets
    // =========================================================================
    reg  [15:0] vx0, vy0, vz0, vc0, vx1, vy1, vz1, vc1, vx2, vy2, vz2, vc2;
    reg  [15:0] vu0, vv0, vu1, vv1, vu2, vv2;      // coordonnées de texture (1/256 de texel) ; en perspective, remplacées par u·z et v·z
    localparam [2:0] TK_D = 3'd1, TK_E = 3'd2, TK_ROW = 3'd3, TK_N = 3'd4, TK_O = 3'd5, TK_P = 3'd6;
    reg  signed [35:0] pa, pb;                     // produits des 2 multiplieurs (section 2)
    reg  [7:0]  tgx, tg0, tg1, tg2;                // étiquette de l'opération, étage par étage : {genre[2:0], champ[4:0]}
    wire        wp  = (tg1[7:5] == TK_P);          // pa = u·z, pb = v·z du sommet tg1[1:0]
    wire [15:0] uin = wp ? pa[31:16] : tw_d;
    wire [15:0] vin = wp ? pb[31:16] : tw_d;
    wire        swap_v;                            // échanger les sommets 1 et 2 (D < 0, faces arrière gardées)
    always @(posedge clk) begin
        if (tw_we) case (tw_i)
            5'd0:  vx0 <= tw_d;  5'd1:  vy0 <= tw_d;  5'd2:  vz0 <= tw_d;  5'd3:  vc0 <= tw_d;
            5'd4:  vx1 <= tw_d;  5'd5:  vy1 <= tw_d;  5'd6:  vz1 <= tw_d;  5'd7:  vc1 <= tw_d;
            5'd8:  vx2 <= tw_d;  5'd9:  vy2 <= tw_d;  5'd10: vz2 <= tw_d;  5'd11: vc2 <= tw_d;
            default: ;
        endcase
        else if (swap_v) begin
            vx1 <= vx2; vy1 <= vy2; vz1 <= vz2; vc1 <= vc2;
            vx2 <= vx1; vy2 <= vy1; vz2 <= vz1; vc2 <= vc1;
        end
        if ((tw_we && tw_i == 5'd12) || (wp && tg1[1:0] == 2'd0)) vu0 <= uin;
        if ((tw_we && tw_i == 5'd13) || (wp && tg1[1:0] == 2'd0)) vv0 <= vin;
        if (swap_v) begin vu1 <= vu2; vv1 <= vv2; vu2 <= vu1; vv2 <= vv1; end
        else begin
            if ((tw_we && tw_i == 5'd14) || (wp && tg1[1:0] == 2'd1)) vu1 <= uin;
            if ((tw_we && tw_i == 5'd15) || (wp && tg1[1:0] == 2'd1)) vv1 <= vin;
            if ((tw_we && tw_i == 5'd16) || (wp && tg1[1:0] == 2'd2)) vu2 <= uin;
            if ((tw_we && tw_i == 5'd17) || (wp && tg1[1:0] == 2'd2)) vv2 <= vin;
        end
    end
    wire signed [17:0] x0s = {{2{vx0[15]}}, vx0}, y0s = {{2{vy0[15]}}, vy0};
    wire signed [17:0] x1s = {{2{vx1[15]}}, vx1}, y1s = {{2{vy1[15]}}, vy1};
    wire signed [17:0] x2s = {{2{vx2[15]}}, vx2}, y2s = {{2{vy2[15]}}, vy2};
    // composante u (1 = R8, 2 = V8, 3 = B8) d'une couleur RGB565, sur 8 bits (recopie des bits de poids fort, §7.2)
    function [7:0] c8;
        input [15:0] c;
        input [1:0]  u;
        case (u)
            2'd1:    c8 = {c[15:11], c[15:13]};
            2'd2:    c8 = {c[10:5],  c[10:9]};
            default: c8 = {c[4:0],   c[4:2]};
        endcase
    endfunction
    // attribut u (0 = z, 1-3 = R8 V8 B8, 4 = u, 5 = v) du sommet k, sur 18 bits (positif)
    function signed [17:0] comp;
        input [2:0]  u;
        input [15:0] z, c, tu, tv;
        comp = (u == 3'd0) ? {2'b00, z} : (u == 3'd4) ? {2'b00, tu} : (u == 3'd5) ? {2'b00, tv} : {10'd0, c8(c, u[1:0])};
    endfunction

    // =========================================================================
    // 2. Deux multiplieurs 18 × 18, puis somme ou différence : 4 étages
    //    issue → (xa, xc, xs, mbx, mdx) → (ma = xa − xs, mc = xc − xs) → (pa, pb) → ps ; l'étiquette suit : tgx, tg0, tg1, tg2
    // =========================================================================
    reg  signed [17:0] xa, xc, xs, xb, xd;
    reg  signed [17:0] ma, mb, mc, md;
    reg  signed [36:0] ps;
    reg         sbx, sb0, sb1;                     // 1 : différence des deux produits
    always @(posedge clk) begin
        ma <= xa - xs; mb <= xb; mc <= xc - xs; md <= xd;
        pa <= ma * mb; pb <= mc * md;
        ps <= sb1 ? ({pa[35], pa} - {pb[35], pb}) : ({pa[35], pa} + {pb[35], pb});
    end

    // =========================================================================
    // 3. SETUP
    // =========================================================================
    localparam [3:0]
        F_IDLE = 4'd0,  F_AB  = 4'd1,  F_D    = 4'd2,  F_DW  = 4'd3,  F_REJ = 4'd4,  F_BOX = 4'd5,  F_BOX2 = 4'd6,
        F_SET  = 4'd7,  F_WALK = 4'd8;
    reg  [3:0]  fs;
    reg         gp, txp;                      // triangle en attente (go reçu), son genre
    reg         s_tex, sw2;                   // triangle en cours de setup : texturé ; sommets déjà échangés
    assign rdy = ~gp & ((fs == F_IDLE) | (fs == F_WALK));
    reg  signed [35:0] Dreg;
    reg         dz, dn;
    assign swap_v = (fs == F_REJ) & ~dz & dn & ~cull;
    reg  signed [17:0] Ar0, Br0, Ar1, Br1, Ar2, Br2;
    reg  signed [15:0] bxmin, bxmax, bymin, bymax;
    reg  [11:0] pxmin, pxmax, pymin, pymax;
    reg         bvx, bvy;                     // boîte vide (calculé avec la boîte)
    reg  signed [17:0] ox, oy;                // centre du pixel (px_min, py_min) − sommet 0
    reg  [2:0]  ph;
    reg  [1:0]  sp;
    reg  [2:0]  nu, ou, qu;                   // attribut : des numérateurs, des origines, des quotients reçus
    reg         nax, qax;                     // axe (0 = x, 1 = y)
    reg  [1:0]  ok;
    reg  [37:0] acc;
    reg         fin_v;
    reg  [2:0]  fin_u;
    // attribut suivant (z ; R8 V8 B8 si Gouraud ; u v si texture) ; 6 = fini
    function [2:0] suiv;
        input [2:0] u;
        input       g, t;
        case (u)
            3'd0:    suiv = g ? 3'd1 : t ? 3'd4 : 3'd6;
            3'd1:    suiv = 3'd2;
            3'd2:    suiv = 3'd3;
            3'd3:    suiv = t ? 3'd4 : 3'd6;
            3'd4:    suiv = 3'd5;
            default: suiv = 3'd6;
        endcase
    endfunction
    // ---- numérateurs : file de 16 (RAM distribuée), vidée par le diviseur ----
    reg  [32:0] nf [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [3:0]  nfw, nfr;
    reg         nfe;                          // un numérateur à ranger
    reg  [32:0] nfd;
    always @(posedge clk) if (nfe) nf[nfw] <= nfd;
    wire [32:0] nfq = nf[nfr];
    wire        dv_in = (nfw != nfr);
    wire        dv_rdy, dv_out;
    wire [36:0] dv_q;
    im1gfx_rdiv u_div (
        .clk(clk), .rst_n(rst_n), .den_start(fs == F_BOX), .den(Dreg[31:0]), .ready(),
        .in_valid(dv_in), .in_ready(dv_rdy), .mag(nfq[31:0]), .neg(nfq[32]), .out_valid(dv_out), .q(dv_q));
    // ---- gradients : registres (parcours) et RAM distribuée relue pour les origines ----
    reg  [32:0] gx0, gy0, gx4, gy4, gx5, gy5;
    reg  [24:0] gx1, gy1, gx2, gy2, gx3, gy3;
    reg  [36:0] gxm [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [36:0] gym [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    always @(posedge clk) begin
        if (dv_out & ~qax) gxm[{1'b0, qu}] <= dv_q;
        if (dv_out &  qax) gym[{1'b0, qu}] <= dv_q;
        if (dv_out) case ({qu, qax})
            4'd0:  gx0 <= dv_q[32:0];   4'd1:  gy0 <= dv_q[32:0];
            4'd2:  gx1 <= dv_q[24:0];   4'd3:  gy1 <= dv_q[24:0];
            4'd4:  gx2 <= dv_q[24:0];   4'd5:  gy2 <= dv_q[24:0];
            4'd6:  gx3 <= dv_q[24:0];   4'd7:  gy3 <= dv_q[24:0];
            4'd8:  gx4 <= dv_q[32:0];   4'd9:  gy4 <= dv_q[32:0];
            4'd10: gx5 <= dv_q[32:0];   4'd11: gy5 <= dv_q[32:0];
            default: ;
        endcase
    end
    reg  [36:0] sgx, sgy;                                   // gradients de l'attribut ou, un cycle après ou (registre : chemin court)
    always @(posedge clk) begin sgx <= gxm[{1'b0, ou}]; sgy <= gym[{1'b0, ou}]; end
    wire        coul = (ou >= 3'd1) & (ou <= 3'd3);         // une couleur : 25 bits, donc 2 produits partiels suffisent
    function signed [17:0] tranche;                         // tranche k de 16 bits d'un gradient modulo 2^37
        input [36:0] g;
        input [1:0]  k;
        case (k)
            2'd0:    tranche = {2'b00, g[15:0]};
            2'd1:    tranche = {2'b00, g[31:16]};
            default: tranche = {13'd0, g[36:32]};
        endcase
    endfunction
    reg         og_ok;                                      // les 2 gradients de l'attribut ou sont arrivés, et sgx, sgy sont les siens
    // ---- opérandes de l'opération choisie ce cycle ----
    wire signed [17:0] cu0 = comp(nu, vz0, vc0, vu0, vv0), cu1 = comp(nu, vz1, vc1, vu1, vv1), cu2 = comp(nu, vz2, vc2, vu2, vv2);
    wire [15:0] pz = (sp == 2'd0) ? vz0 : (sp == 2'd1) ? vz1 : vz2;
    localparam [2:0] H_P = 3'd0, H_E = 3'd1, H_N = 3'd2, H_O = 3'd3, H_F = 3'd4;
    always @(posedge clk) begin
        xs <= 18'sd0;
        if (fs == F_D) begin xa <= Br2; xb <= Ar1; xc <= Br1; xd <= Ar2; end                    // D = B2·A1 − B1·A2
        else case (ph)
            H_P: begin                                                                         // u_i·z_i et v_i·z_i (perspective)
                xa <= {2'b00, (sp == 2'd0) ? vu0 : (sp == 2'd1) ? vu1 : vu2}; xb <= {2'b00, pz};
                xc <= {2'b00, (sp == 2'd0) ? vv0 : (sp == 2'd1) ? vv1 : vv2}; xd <= {2'b00, pz};
            end
            H_E: case (sp)                                                                     // E_i de l'origine de la boîte, puis py_min × W
                2'd0:    begin xa <= Ar0; xb <= ox; xc <= Br0; xd <= oy; end
                2'd1:    begin xa <= Ar1; xb <= ox; xc <= Br1; xd <= oy; end
                2'd2:    begin xa <= Ar2; xb <= ox; xc <= Br2; xd <= oy; end
                default: begin xa <= {6'd0, pymin}; xb <= {2'b00, tW}; xc <= 18'sd0; xd <= 18'sd0; end
            endcase
            H_N: begin xa <= cu1; xc <= cu2; xs <= cu0; xb <= nax ? Br1 : Ar1; xd <= nax ? Br2 : Ar2; end
            default: begin xa <= tranche(sgx, ok); xb <= ox; xc <= tranche(sgy, ok); xd <= oy; end
        endcase
    end
    // haut-gauche : E_i > 0, ou E_i = 0 et haut-gauche_i ⇔ E_i − (haut-gauche_i ? 0 : 1) ≥ 0 : le biais est mis dans E_i au départ,
    // « dedans » est alors le bit de signe (aucun comparateur à zéro dans le parcours)
    reg         tl0, tl1, tl2;
    always @(posedge clk) begin
        tl0 <= ~Ar0[17] & ((|Ar0) | (~Br0[17] & (|Br0)));
        tl1 <= ~Ar1[17] & ((|Ar1) | (~Br1[17] & (|Br1)));
        tl2 <= ~Ar2[17] & ((|Ar2) | (~Br2[17] & (|Br2)));
    end
    // −D (sommets échangés) ou D − 1 (biais de E_0, qui contient D) avec un seul additionneur
    wire        dneg = (fs == F_REJ);
    wire [36:0] dadd = {dneg ? ~Dreg : Dreg, 1'b1} + {{36{~dneg}}, dneg};
    // ---- boîte ----
    wire signed [17:0] bxn = {{2{bxmin[15]}}, bxmin}, bxx = {{2{bxmax[15]}}, bxmax};
    wire signed [17:0] byn = {{2{bymin[15]}}, bymin}, byx = {{2{bymax[15]}}, bymax};
    wire signed [17:0] t_pxmin = (bxn + 18'sd7) >>> 4;
    wire signed [17:0] t_pxmax = (bxx - 18'sd8) >>> 4;
    wire signed [17:0] t_pymin = (byn + 18'sd7) >>> 4;
    wire signed [17:0] t_pymax = (byx - 18'sd8) >>> 4;
    reg  signed [17:0] wm1, hm1;              // W − 1 et H − 1 (tW et tH ne changent pas pendant un triangle)
    always @(posedge clk) begin wm1 <= {2'b00, tW} - 18'sd1; hm1 <= {2'b00, tH} - 18'sd1; end
    wire xl01 = $signed(vx0) < $signed(vx1), xl02 = $signed(vx0) < $signed(vx2), xl12 = $signed(vx1) < $signed(vx2);
    wire yl01 = $signed(vy0) < $signed(vy1), yl02 = $signed(vy0) < $signed(vy2), yl12 = $signed(vy1) < $signed(vy2);
    wire [15:0] xmin_n = xl01 ? (xl02 ? vx0 : vx2) : (xl12 ? vx1 : vx2);
    wire [15:0] xmax_n = ~xl01 ? (~xl02 ? vx0 : vx2) : (~xl12 ? vx1 : vx2);
    wire [15:0] ymin_n = yl01 ? (yl02 ? vy0 : vy2) : (yl12 ? vy1 : vy2);
    wire [15:0] ymax_n = ~yl01 ? (~yl02 ? vy0 : vy2) : (~yl12 ? vy1 : vy2);
    // ---- origine : acc = u0·2^20 + somme des produits partiels ; valeur = acc >> 4 ----
    reg  [15:0] u0sel;
    always @(posedge clk) case (tg1[4:2])
        3'd0:    u0sel <= vz0;
        3'd1:    u0sel <= {8'd0, c8(vc0, 2'd1)};
        3'd2:    u0sel <= {8'd0, c8(vc0, 2'd2)};
        3'd3:    u0sel <= {8'd0, c8(vc0, 2'd3)};
        3'd4:    u0sel <= vu0;
        default: u0sel <= vv0;
    endcase
    wire [37:0] ops   = {ps[36], ps};
    wire [37:0] oterm = (tg2[1:0] == 2'd0) ? ops : (tg2[1:0] == 2'd1) ? (ops << 16) : (ops << 32);
    wire [37:0] obase = (tg2[1:0] == 2'd0) ? {2'b00, u0sel, 20'd0} : acc;
    wire [32:0] fsum  = acc[36:4];

    // =========================================================================
    // 4. PARCOURS en serpentin (rapport 17, V-1) : une ligne vers la droite, la suivante vers la gauche, sans revenir au bord de la boîte
    // =========================================================================
    //  À chaque cycle, UN des trois pas : avancer (dans le sens dir), reculer (début de ligne : jusqu'à être « derrière » le segment), ou passer
    //  à la ligne suivante (sur place). e_i = E_i biaisé ; hors_i = bit de signe. Une arête est « derrière » (bm) si l'on y entre en avançant,
    //  « devant » (fm) si l'on en sort ; une arête plate (A_i = 0) est dans les deux : quand elle est dehors, toute la ligne est dehors.
    reg  signed [32:0] ec0, ec1, ec2;
    reg  [11:0] px, py;
    reg         dir, bk;                      // sens (1 = vers la gauche) ; phase de recul
    reg  [2:0]  bm, fm;
    reg         at_b, at_f, last_row;         // px est au bord de départ, au bord d'arrivée (selon dir) ; py = py_max
    wire [1:0]  n_att_n;                      // travées en attente au cycle suivant (section 6)
    reg         w_en;                         // le parcours avance ce cycle : fs = F_WALK et un tampon de travée est libre
    reg  [21:0] rowoff;                       // py × W
    wire [2:0]  hors = {ec2[32], ec1[32], ec0[32]};
    wire        derr = |(hors & bm);
    wire        dev  = |(hors & fm);
    wire        avance = ~bk | derr | at_b;
    wire        fin_l  = avance & (dev | at_f);             // dernier pixel de la ligne
    wire        emit   = w_en & avance & (hors == 3'b000);
    wire        s_neg  = ~fin_l & (avance ? dir : ~dir);    // pas vers la gauche
    wire signed [32:0] sa0 = {{11{Ar0[17]}}, Ar0, 4'b0000}, sa1 = {{11{Ar1[17]}}, Ar1, 4'b0000}, sa2 = {{11{Ar2[17]}}, Ar2, 4'b0000};
    wire signed [32:0] eb0 = {{11{Br0[17]}}, Br0, 4'b0000}, eb1  = {{11{Br1[17]}}, Br1, 4'b0000}, eb2 = {{11{Br2[17]}}, Br2, 4'b0000};
    // registre ± opérande avec UN additionneur : {r, 1} + {opérande ou son complément, neg}
    wire [33:0] ea0 = {ec0, 1'b1} + {(fin_l ? eb0 : sa0) ^ {33{s_neg}}, s_neg};
    wire [33:0] ea1 = {ec1, 1'b1} + {(fin_l ? eb1 : sa1) ^ {33{s_neg}}, s_neg};
    wire [33:0] ea2 = {ec2, 1'b1} + {(fin_l ? eb2 : sa2) ^ {33{s_neg}}, s_neg};
    // ---- travée ----
    reg  [7:0]  cn;                           // pixels déjà écrits de la travée
    reg         cs;                           // cn ≠ 0
    reg  [11:0] xf, xl;                       // premier et dernier pixel écrits
    reg         wb;                           // tampon en cours d'écriture
    wire        coupe = emit & (cn == 8'd253);               // 254 pixels : la travée est coupée (elle tient dans 128 mots quelle que soit la parité)
    wire        remise = w_en & (coupe | (fin_l & (cs | emit)));     // la travée est finie : elle passe à la section 6

    // ---- attributs : un cycle de RETARD sur les arêtes (les ordres du parcours sont mis dans des registres) ----
    reg         a_en, a_row, a_neg;
    reg  [32:0] ucur0 /* synthesis syn_dspstyle = "dsp" */;
    reg  [32:0] ucur4 /* synthesis syn_dspstyle = "dsp" */;
    reg  [32:0] ucur5 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] ucur1 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] ucur2 /* synthesis syn_dspstyle = "dsp" */;
    reg  [24:0] ucur3 /* synthesis syn_dspstyle = "dsp" */;
    wire [33:0] ua0 = {ucur0, 1'b1} + {(a_row ? gy0 : gx0) ^ {33{a_neg}}, a_neg};
    wire [33:0] ua4 = {ucur4, 1'b1} + {(a_row ? gy4 : gx4) ^ {33{a_neg}}, a_neg};
    wire [33:0] ua5 = {ucur5, 1'b1} + {(a_row ? gy5 : gx5) ^ {33{a_neg}}, a_neg};
    wire [25:0] ua1 = {ucur1, 1'b1} + {(a_row ? gy1 : gx1) ^ {25{a_neg}}, a_neg};
    wire [25:0] ua2 = {ucur2, 1'b1} + {(a_row ? gy2 : gx2) ^ {25{a_neg}}, a_neg};
    wire [25:0] ua3 = {ucur3, 1'b1} + {(a_row ? gy3 : gx3) ^ {25{a_neg}}, a_neg};
    always @(posedge clk) begin
        a_en <= w_en; a_row <= fin_l; a_neg <= s_neg;
        if (fin_v & (fin_u == 3'd0)) ucur0 <= fsum;       else if (a_en) ucur0 <= ua0[33:1];
        if (fin_v & (fin_u == 3'd1)) ucur1 <= fsum[24:0]; else if (a_en) ucur1 <= ua1[25:1];
        if (fin_v & (fin_u == 3'd2)) ucur2 <= fsum[24:0]; else if (a_en) ucur2 <= ua2[25:1];
        if (fin_v & (fin_u == 3'd3)) ucur3 <= fsum[24:0]; else if (a_en) ucur3 <= ua3[25:1];
        if (fin_v & (fin_u == 3'd4)) ucur4 <= fsum;       else if (a_en) ucur4 <= ua4[33:1];
        if (fin_v & (fin_u == 3'd5)) ucur5 <= fsum;       else if (a_en) ucur5 <= ua5[33:1];
    end

    // =========================================================================
    // Machine du setup et du parcours
    // =========================================================================
    task issue;
        input        s;
        input [7:0]  t;
        begin sbx <= s; tgx <= t; end
    endtask
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fs <= F_IDLE; gp <= 1'b0; txp <= 1'b0; s_tex <= 1'b0; sw2 <= 1'b0; Dreg <= 36'sd0; dz <= 1'b0; dn <= 1'b0;
            ph <= H_P; sp <= 2'd0; nu <= 3'd0; ou <= 3'd0; qu <= 3'd0; nax <= 1'b0; qax <= 1'b0; ok <= 2'd0; acc <= 38'd0; fin_v <= 1'b0; fin_u <= 3'd0;
            nfw <= 4'd0; nfr <= 4'd0; nfe <= 1'b0; nfd <= 33'd0; og_ok <= 1'b0; tgx <= 8'd0; tg0 <= 8'd0; tg1 <= 8'd0; tg2 <= 8'd0; sbx <= 1'b0; sb0 <= 1'b0; sb1 <= 1'b0;
            rej <= 1'b0; ec0 <= 33'sd0; ec1 <= 33'sd0; ec2 <= 33'sd0; px <= 12'd0; py <= 12'd0; dir <= 1'b0; bk <= 1'b0; at_b <= 1'b0; at_f <= 1'b0; w_en <= 1'b0;
            last_row <= 1'b0; rowoff <= 22'd0; cn <= 8'd0; cs <= 1'b0; wb <= 1'b0; bm <= 3'd0; fm <= 3'd0;
        end else begin
            tgx <= 8'd0; tg0 <= tgx; tg1 <= tg0; tg2 <= tg1; sbx <= 1'b0; sb0 <= sbx; sb1 <= sb0;
            rej <= 1'b0; fin_v <= 1'b0; nfe <= 1'b0;
            w_en <= (fs == F_WALK) & ~(w_en & fin_l & last_row) & (n_att_n != 2'd2);
            if (go) begin gp <= 1'b1; txp <= tx; end
            og_ok <= (ou != qu);
            // ---- numérateurs → diviseur → gradients ----
            if (nfe) nfw <= nfw + 4'd1;
            if (dv_in & dv_rdy) nfr <= nfr + 4'd1;
            if (dv_out) begin qax <= ~qax; if (qax) qu <= suiv(qu, gour, s_tex); end
            // ---- sortie des multiplieurs ----
            case (tg2[7:5])
                TK_D:   begin Dreg <= ps[35:0]; dz <= (ps == 37'sd0); dn <= ps[36]; end
                TK_E:   case (tg2[1:0])
                            2'd0:    ec0 <= ps[32:0] + Dreg[32:0];                       // Dreg contient déjà le biais de E_0
                            2'd1:    ec1 <= ps[32:0] + {33{~tl1}};
                            default: ec2 <= ps[32:0] + {33{~tl2}};
                        endcase
                TK_ROW: rowoff <= ps[21:0];
                TK_N:   begin nfe <= 1'b1; nfd <= {ps[36], ps[36] ? ~ps[31:0] : ps[31:0]}; end
                TK_O:   begin
                            acc <= obase + oterm;
                            if (tg2[1:0] == ((tg2[4:2] >= 3'd1 && tg2[4:2] <= 3'd3) ? 2'd1 : 2'd2)) begin fin_v <= 1'b1; fin_u <= tg2[4:2]; end
                        end
                default: ;
            endcase

            case (fs)
                F_IDLE: if (gp) begin gp <= go; s_tex <= txp; sw2 <= 1'b0; fs <= F_AB; end
                F_AB: begin
                    Ar0 <= y1s - y2s; Br0 <= x2s - x1s;
                    Ar1 <= y2s - y0s; Br1 <= x0s - x2s;
                    Ar2 <= y0s - y1s; Br2 <= x1s - x0s;
                    bxmin <= xmin_n; bxmax <= xmax_n; bymin <= ymin_n; bymax <= ymax_n;
                    fs <= sw2 ? F_BOX : F_D;
                end
                F_D:  begin issue(1'b1, {TK_D, 5'd0}); fs <= F_DW; end
                F_DW: if (tg2[7:5] == TK_D) fs <= F_REJ;
                F_REJ: begin
                    if (dz | (dn & cull)) begin rej <= 1'b1; fs <= F_IDLE; end
                    else if (dn) begin Dreg <= dadd[36:1]; sw2 <= 1'b1; fs <= F_AB; end        // sommets 1 et 2 échangés dans ce cycle (swap_v)
                    else fs <= F_BOX;
                end
                F_BOX: begin                                                                  // le diviseur prend D (den_start) ; boîte découpée
                    pxmin <= t_pxmin[17] ? 12'd0 : t_pxmin[11:0];
                    pymin <= t_pymin[17] ? 12'd0 : t_pymin[11:0];
                    pxmax <= (t_pxmax > wm1) ? wm1[11:0] : t_pxmax[11:0];
                    pymax <= (t_pymax > hm1) ? hm1[11:0] : t_pymax[11:0];
                    bvx <= t_pxmax[17] | wm1[17]; bvy <= t_pymax[17] | hm1[17];                // bord droit ou bas négatif : vide
                    fs <= F_BOX2;
                end
                F_BOX2: begin
                    ox <= {2'b00, pxmin, 4'b1000} - x0s;
                    oy <= {2'b00, pymin, 4'b1000} - y0s;
                    if (~tl0) Dreg <= dadd[36:1];                                             // biais de E_0
                    sp <= 2'd0; nu <= 3'd0; nax <= 1'b0; ou <= 3'd0; ok <= 2'd0; qu <= 3'd0; qax <= 1'b0;
                    ph <= (persp & s_tex) ? H_P : H_E;
                    fs <= (bvx | bvy | (pxmin > pxmax) | (pymin > pymax)) ? F_IDLE : F_SET;    // boîte vide : pas un rejet (R12)
                end
                F_SET: case (ph)
                    H_P: begin issue(1'b0, {TK_P, 3'd0, sp}); sp <= (sp == 2'd2) ? 2'd0 : sp + 2'd1; if (sp == 2'd2) ph <= H_E; end
                    H_E: begin
                        issue(1'b0, (sp == 2'd3) ? {TK_ROW, 5'd0} : {TK_E, 3'd0, sp});
                        sp <= sp + 2'd1; if (sp == 2'd3) ph <= H_N;
                    end
                    H_N: begin
                        issue(1'b0, {TK_N, 5'd0});
                        nax <= ~nax;
                        if (nax) begin nu <= suiv(nu, gour, s_tex); if (suiv(nu, gour, s_tex) == 3'd6) ph <= H_O; end
                    end
                    H_O: if (og_ok) begin
                        if (ok == (coul ? 2'd1 : 2'd2)) og_ok <= 1'b0;
                        issue(1'b0, {TK_O, ou, ok});
                        if (ok == (coul ? 2'd1 : 2'd2)) begin
                            ok <= 2'd0; ou <= suiv(ou, gour, s_tex); if (suiv(ou, gour, s_tex) == 3'd6) ph <= H_F;
                        end else ok <= ok + 2'd1;
                    end
                    default: if (tgx == 8'd0 && tg0 == 8'd0 && tg1 == 8'd0 && tg2 == 8'd0) begin          // le dernier attribut est rangé à ce front
                        fs <= F_WALK;
                        px <= pxmin; py <= pymin; dir <= 1'b0; bk <= 1'b0; cn <= 8'd0; cs <= 1'b0;
                        at_b <= 1'b1; at_f <= (pxmin == pxmax); w_en <= (n_att_n != 2'd2); last_row <= (pymin == pymax);
                        bm <= {~Ar2[17], ~Ar1[17], ~Ar0[17]};                                              // A > 0 : on y entre en allant à droite (ou A = 0)
                        fm <= {Ar2[17] | ~(|Ar2), Ar1[17] | ~(|Ar1), Ar0[17] | ~(|Ar0)};                    // A < 0 (ou A = 0)
                    end
                endcase
                default: if (w_en) begin                                                      // F_WALK
                    if (~(fin_l & last_row)) begin ec0 <= ea0[33:1]; ec1 <= ea1[33:1]; ec2 <= ea2[33:1]; end
                    if (fin_l) begin
                        if (last_row) fs <= F_IDLE;
                        py <= py + 12'd1; last_row <= (py + 12'd1 == pymax); rowoff <= rowoff + {6'd0, tW};
                        dir <= ~dir; bk <= 1'b1; bm <= fm; fm <= bm; at_b <= at_f; at_f <= at_b;
                    end else begin
                        if (avance) bk <= 1'b0;
                        px <= s_neg ? px - 12'd1 : px + 12'd1;
                        at_b <= avance ? 1'b0 : (px == (dir ? pxmax - 12'd1 : pxmin + 12'd1));          // on recule vers le bord de départ
                        at_f <= avance & (px == (dir ? pxmin + 12'd1 : pxmax - 12'd1));                  // on avance vers le bord d'arrivée
                    end
                    // travée
                    if (emit) begin xl <= px; if (~cs) xf <= px; end
                    if (remise) begin cn <= 8'd0; cs <= 1'b0; wb <= ~wb; end
                    else if (emit) begin cn <= cn + 8'd1; cs <= 1'b1; end
                end
            endcase
        end
    end

    // =========================================================================
    // 5. PIXEL : 10 étages, un pixel par cycle (sans frein : les tampons de travée sont réservés d'avance)
    // =========================================================================
    //  K1 : les attributs du pixel sont dans ucur (ils ont un cycle de retard) → bornés à 0 si négatifs
    //  K2 : décalage qui amène le premier 1 de Z au bit 31 (perspective ; sinon 0)
    //  K3 : Z, U, V décalés (6 multiplications par 2^s) ; K4 : assemblage ; K5 : table T[m] = 2^28 / (2 049 + 2m)
    //  K6 : u = (Au · T) >> 17, idem v (sans perspective T = 65 536 et s = 0 : u = U >> 16, exact) ; K7 : filtrage par tramage, indice du texel
    //  K8 : lecture du texel ; K9 : T8 × (C8 + 1) ; K10 : tramage, RGB565, écriture dans le tampon de travée
    reg         w_tex;                        // triangle du parcours : texturé (le setup du suivant peut avoir commencé)
    reg  [15:0] fc;                           // couleur plate (sommet 0) du triangle du parcours
    always @(posedge clk) if (fs == F_SET) begin w_tex <= s_tex; fc <= vc0; end
    wire        usec = gour | w_tex;          // la couleur passe par R8, V8, B8
    localparam integer NK = 10;
    reg  [NK:1] kv, kt;                       // pixel valide ; dernier cycle d'une travée (le jeton arrive à la section 6 après son dernier pixel)
    reg  [NK:1] kb;                           // tampon
    reg  [7:0]  ks [1:NK];                    // case (adresse A16 modulo 256)
    reg  [3:0]  kd [1:NK];                    // tramage : {py[1:0], px[1:0]}
    reg  [15:0] kz [2:NK];                    // Z
    reg  [23:0] kc [2:8];                     // R8 V8 B8
    integer ki;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin kv <= {NK{1'b0}}; kt <= {NK{1'b0}}; end
        else begin kv <= {kv[NK-1:1], emit}; kt <= {kt[NK-1:1], remise}; end
    wire [15:0] z16 = ucur0[32] ? 16'd0 : ucur0[31:16];
    always @(posedge clk) begin
        kb <= {kb[NK-1:1], wb};
        ks[1] <= rowoff[7:0] + px[7:0]; kd[1] <= {py[1:0], px[1:0]};
        for (ki = 2; ki <= NK; ki = ki + 1) begin ks[ki] <= ks[ki-1]; kd[ki] <= kd[ki-1]; end
        kz[2] <= ztag ? {tagv, z16[15:2]} : z16;
        for (ki = 3; ki <= NK; ki = ki + 1) kz[ki] <= kz[ki-1];
        kc[2] <= gour ? {ucur1[24] ? 8'd0 : ucur1[23:16], ucur2[24] ? 8'd0 : ucur2[23:16], ucur3[24] ? 8'd0 : ucur3[23:16]}
                      : {c8(fc, 2'd1), c8(fc, 2'd2), c8(fc, 2'd3)};
        for (ki = 3; ki <= 8; ki = ki + 1) kc[ki] <= kc[ki-1];
    end
    // ---- K1 → K2 ----
    reg  [31:0] za2, ua2k, va2k;
    always @(posedge clk) begin
        za2  <= (z16 == 16'd0) ? 32'h0001_0000 : ucur0[31:0];
        ua2k <= ucur4[32] ? 32'd0 : ucur4[31:0];
        va2k <= ucur5[32] ? 32'd0 : ucur5[31:0];
    end
    // ---- K2 → K3 : 2^s, s = nombre de zéros en tête de Z[31:16] (0 à 15) ----
    //  écrit par groupes de 4 bits (3 niveaux de LUT) : r[k] = 1 si le bit 15 - k est le premier 1 en partant du haut
    function [15:0] un_tete;
        input [15:0] x;
        reg [3:0] a, b, c, d;
        reg       na, nb, nc;
        begin
            a = {x[15], ~x[15] & x[14], ~x[15] & ~x[14] & x[13], ~x[15] & ~x[14] & ~x[13] & x[12]};
            b = {x[11], ~x[11] & x[10], ~x[11] & ~x[10] & x[9],  ~x[11] & ~x[10] & ~x[9]  & x[8]};
            c = {x[7],  ~x[7]  & x[6],  ~x[7]  & ~x[6]  & x[5],  ~x[7]  & ~x[6]  & ~x[5]  & x[4]};
            d = {x[3],  ~x[3]  & x[2],  ~x[3]  & ~x[2]  & x[1],  ~x[3]  & ~x[2]  & ~x[1]};
            na = ~(|x[15:12]); nb = ~(|x[11:8]); nc = ~(|x[7:4]);
            un_tete = {d[0], d[1], d[2], d[3], 12'd0} & {16{na & nb & nc}} | {4'd0, c[0], c[1], c[2], c[3], 8'd0} & {16{na & nb}}
                    | {8'd0, b[0], b[1], b[2], b[3], 4'd0} & {16{na}} | {12'd0, a[0], a[1], a[2], a[3]};
        end
    endfunction
    reg         pers;                          // perspective pour ce triangle (registre : stable pendant tout le parcours)
    always @(posedge clk) pers <= persp & w_tex;
    reg  [15:0] sh3;
    reg  [31:0] za3, ua3k, va3k;
    always @(posedge clk) begin
        sh3 <= un_tete(za2[31:16]) & {{15{pers}}, 1'b1} | {15'd0, ~pers};
        za3 <= za2; ua3k <= ua2k; va3k <= va2k;
    end
    // ---- K3 → K4 : produits par 2^s ----
    reg  [31:0] mzh, mzl, muh, mul, mvh, mvl;
    always @(posedge clk) begin
        mzh <= za3[31:16]  * sh3; mzl <= za3[15:0]  * sh3;
        muh <= ua3k[31:16] * sh3; mul <= ua3k[15:0] * sh3;
        mvh <= va3k[31:16] * sh3; mvl <= va3k[15:0] * sh3;
    end
    // ---- K4 → K5 : bits [30:21] de Z décalé, bits [31:15] de U et V décalés (saturés si un bit sort par le haut) ----
    reg  [9:0]  mz5;
    reg  [16:0] au5, av5;
    always @(posedge clk) begin
        mz5 <= mzh[14:5] | mzl[30:21];
        au5 <= {17{|muh[31:16]}} | {muh[15:0], 1'b0} | mul[31:15];
        av5 <= {17{|mvh[31:16]}} | {mvh[15:0], 1'b0} | mvl[31:15];
    end
    // ---- K5 → K6 : table ; T[16] = 1 toujours ----
    reg  [15:0] pt [0:1023];
    integer pti;
    initial for (pti = 0; pti < 1024; pti = pti + 1) pt[pti] = (1 << 28) / (2049 + 2 * pti) - 65536;
    reg  [15:0] pt6;
    reg  [16:0] au6, av6;
    always @(posedge clk) begin pt6 <= pt[mz5]; au6 <= au5; av6 <= av5; end
    wire [16:0] tt6 = {1'b1, pt6 & {16{pers}}};
    // ---- K6 → K7 ----
    reg  [33:0] pu7, pv7;
    always @(posedge clk) begin pu7 <= au6 * tt6; pv7 <= av6 * tt6; end
    // ---- K7 → K8 : décalage de −96, −32, +32 ou +96 (1/256 de texel) selon le pixel (filtrage), puis indice du texel ----
    wire [1:0]  ru = {kd[7][0] ^ kd[7][2], kd[7][2]}, rv = {kd[7][1] ^ kd[7][3], kd[7][3]};      // kd = {y1, y0, x1, x0}
    wire [13:0] uf = pu7[30:17] + (fbil ? {5'b11111, 9'd416} + {6'd0, ru, 6'd0} : 14'd0);        // 16 384 − 96 + 64·ru
    wire [13:0] vf = pv7[30:17] + (fbil ? {5'b11111, 9'd416} + {6'd0, rv, 6'd0} : 14'd0);
    reg  [5:0]  tumask, tvmask;
    always @(*) begin
        case (tx_wl) 2'd0: tumask = 6'b000111; 2'd1: tumask = 6'b001111; 2'd2: tumask = 6'b011111; default: tumask = 6'b111111; endcase
        case (tx_hl) 2'd0: tvmask = 6'b000111; 2'd1: tvmask = 6'b001111; 2'd2: tvmask = 6'b011111; default: tvmask = 6'b111111; endcase
    end
    wire [5:0]  tuu = uf[13:8] & tumask, tvv = vf[13:8] & tvmask;
    reg  [12:0] ti8;                           // OU, pas addition : tx_sl doit être un multiple de la taille de la texture
    always @(posedge clk) begin case (tx_wl)
        2'd0:    ti8 <= {tx_sl, 9'd0} | {4'd0, tvv, 3'd0} | {7'd0, tuu};
        2'd1:    ti8 <= {tx_sl, 9'd0} | {3'd0, tvv, 4'd0} | {7'd0, tuu};
        2'd2:    ti8 <= {tx_sl, 9'd0} | {2'd0, tvv, 5'd0} | {7'd0, tuu};
        default: ti8 <= {tx_sl, 9'd0} | {1'd0, tvv, 6'd0} | {7'd0, tuu};
    endcase end
    // ---- K8 → K9 : texel ----
    wire [15:0] tq_e, tq_o;
    im1gfx_texmem u_tex (
        .clk(clk), .lt_start(lt_start), .lt_pd(lt_pd), .lt_v(lt_v), .lt_l(lt_l), .lt_d(rdata), .sl(tx_sl),
        .ra(ti8[12:1]), .qe(tq_e), .qo(tq_o)
    );
    reg         tp9;
    reg  [8:0]  cr9, cg9, cb9;                 // C8 + 1
    always @(posedge clk) begin
        tp9 <= ti8[0];
        cr9 <= {1'b0, kc[8][23:16]} + 9'd1; cg9 <= {1'b0, kc[8][15:8]} + 9'd1; cb9 <= {1'b0, kc[8][7:0]} + 9'd1;
    end
    // ---- K9 → K10 : modulation ----
    wire [15:0] tq  = tp9 ? tq_o : tq_e;
    wire [7:0]  t8r = w_tex ? {tq[15:11], tq[15:13]} : 8'd255;
    wire [7:0]  t8g = w_tex ? {tq[10:5],  tq[10:9]}  : 8'd255;
    wire [7:0]  t8b = w_tex ? {tq[4:0],   tq[4:2]}   : 8'd255;
    reg  [16:0] mr10, mg10, mb10;
    always @(posedge clk) begin mr10 <= t8r * cr9; mg10 <= t8g * cg9; mb10 <= t8b * cb9; end
    // ---- K10 : tramage de Bayer 4 × 4, RGB565 ----
    function [3:0] bayer;
        input [3:0] yx;
        case (yx)
            4'h0: bayer = 4'd0;   4'h1: bayer = 4'd8;   4'h2: bayer = 4'd2;   4'h3: bayer = 4'd10;
            4'h4: bayer = 4'd12;  4'h5: bayer = 4'd4;   4'h6: bayer = 4'd14;  4'h7: bayer = 4'd6;
            4'h8: bayer = 4'd3;   4'h9: bayer = 4'd11;  4'hA: bayer = 4'd1;   4'hB: bayer = 4'd9;
            4'hC: bayer = 4'd15;  4'hD: bayer = 4'd7;   4'hE: bayer = 4'd13;  default: bayer = 4'd5;
        endcase
    endfunction
    wire [3:0]  dv  = dith ? bayer(kd[NK]) : 4'd0;
    wire [8:0]  rd9 = {1'b0, mr10[15:8]} + {6'd0, dv[3:1]};
    wire [8:0]  gd9 = {1'b0, mg10[15:8]} + {7'd0, dv[3:2]};
    wire [8:0]  bd9 = {1'b0, mb10[15:8]} + {6'd0, dv[3:1]};
    wire [4:0]  r5  = rd9[8] ? 5'd31 : rd9[7:3];
    wire [5:0]  v6  = gd9[8] ? 6'd63 : gd9[7:2];
    wire [4:0]  b5  = bd9[8] ? 5'd31 : bd9[7:3];
    wire [15:0] cpix = usec ? {r5, v6, b5} : fc;

    // =========================================================================
    // 6. SORTIE : les travées finies vont en SDRAM pendant que le parcours remplit l'autre tampon (rapport 17, V-3 et M-1)
    // =========================================================================
    //  Un pixel est rangé à la case (adresse A16 modulo 256) du tampon kb : ME (adresses paires), MO (impaires). Le sens du parcours ne compte pas.
    reg  [31:0] ME [0:255];
    reg  [31:0] MO [0:255];
    reg  [31:0] ZOLD [0:127];                 // Z déjà présents (mot n° i de la travée)
    reg  [31:0] COLD [0:127];                 // couleurs déjà présentes (mélange)
`ifdef IM1_SIM
    integer ii;
    initial for (ii = 0; ii < 256; ii = ii + 1) begin ME[ii] = 32'd0; MO[ii] = 32'd0; end
    initial for (ii = 0; ii < 128; ii = ii + 1) begin ZOLD[ii] = 32'd0; COLD[ii] = 32'd0; end
`endif
    // ---- description des travées finies, une par tampon ----
    reg         h1, h2, hb1, hb2;
    reg  [11:0] h_x;
    reg  [21:0] h_ro, h_rx;
    reg  [7:0]  h_n, h_n2;
    reg  [21:0] ds_rx [0:1];                  // adresse relative du 1er pixel
    reg  [7:0]  ds_n  [0:1];                  // pixels (1 à 254)
    always @(posedge clk) begin
        hb1 <= wb; h_ro <= rowoff; h_n <= cn + {7'd0, emit};
        h_x <= dir ? (emit ? px : xl) : (cs ? xf : px);                  // pixel le plus à gauche
        hb2 <= hb1; h_rx <= h_ro + {10'd0, h_x}; h_n2 <= h_n;
        if (h2) begin ds_rx[hb2] <= h_rx; ds_n[hb2] <= h_n2; end
    end
    always @(posedge clk or negedge rst_n) if (!rst_n) begin h1 <= 1'b0; h2 <= 1'b0; end else begin h1 <= remise; h2 <= h1; end
    // ---- compteurs de travées : remises (pas encore finies) et prêtes (tous leurs pixels sont dans le tampon) ----
    reg  [1:0]  n_att, n_pre;
    reg         rb;                           // tampon lu
    wire        b_fin;                        // la travée en cours est finie
    assign n_att_n = n_att + {1'b0, remise} - {1'b0, b_fin};
    reg         b_act;                        // une travée est en cours
    wire        b_prend;                      // la travée suivante est prise
    // ---- travée en cours ----
    reg  [21:0] b_rx;
    reg  [6:0]  b_nm;                         // mots − 1 (0 à 127)
    reg         b_pp, b_eo;                   // la 1re moitié du 1er mot, la 2e moitié du dernier mot ne sont pas des pixels
    // ---- demandes : Z lu, couleur lue (mélange), couleur écrite, Z écrit ; la suivante est posée dès que la précédente est acceptée ----
    localparam [1:0] Q_ZR = 2'd0, Q_CR = 2'd1, Q_CW = 2'd2, Q_ZW = 2'd3;
    reg  [2:0]  rs;                           // 0 : repos ; 1 : adresse ; 2 : longueur ; 3 : demande ; 4 : attente de ack
    reg  [1:0]  rq;
    reg  [20:0] ra_w;
    reg  [7:0]  r_left;                       // mots encore à demander dans cette phase
    wire [8:0]  room = 9'd256 - {1'b0, ra_w[7:0]};
    wire [8:0]  lcap = (room < BURST_MAX) ? room : BURST_MAX;
    wire [8:0]  lnew = ({1'b0, r_left} < lcap) ? {1'b0, r_left} : lcap;
    reg  [8:0]  r_len;
    // ---- mots reçus ----
    wire        wreq   = wreq_in   & b_act;
    wire        rvalid = rvalid_in & b_act;
    reg         rc_c;                         // 1 : les mots reçus sont des couleurs
    reg  [6:0]  rc_i;
    reg  [8:0]  rc_left;                      // mots de lecture encore attendus
    reg         rc_l3;                        // la dernière rafale de lecture a au moins 3 mots (ses mots arrivent sans trou)
    // ---- mots envoyés ----
    reg  [6:0]  wi, mi;                       // mot n° wi de la travée ; case de ME / MO
    reg         wz, wf, wl, w_fini;           // plan Z ; premier mot ; dernier mot ; tout est envoyé
    wire [6:0]  wi_n = wl ? 7'd0 : wi + 7'd1;
    wire [6:0]  mi_n = wl ? b_rx[7:1] : mi + 7'd1;
    reg         wrd;
    reg  [1:0]  fin_d;                        // la dernière donnée reste 1 cycle après son impulsion (interface de sdram_gfx.v)
    assign b_fin   = fin_d[0];
    assign b_prend = ~b_act & (n_pre != 2'd0);
    reg  [31:0] qE, qO, qZ, qC;
    always @(posedge clk) begin
        if (kv[NK] & ~ks[NK][0]) ME[{kb[NK], ks[NK][7:1]}] <= {kz[NK], cpix};
        if (kv[NK] &  ks[NK][0]) MO[{kb[NK], ks[NK][7:1]}] <= {kz[NK], cpix};
        if (rvalid & ~rc_c) ZOLD[rc_i] <= rdata;
        if (rvalid &  rc_c) COLD[rc_i] <= rdata;
        qE <= ME[{rb, wreq ? mi_n : mi}];
        qO <= MO[{rb, wreq ? mi_n : mi}];
        qZ <= ZOLD[wreq ? wi_n : wi];
        qC <= COLD[wreq ? wi_n : wi];
    end
    wire        inE = ~(wf & b_pp), inO = ~(wl & b_eo);
    wire        wE  = inE & (~ztest | (qE[31:16] > qZ[15:0]));
    wire        wO  = inO & (~ztest | (qO[31:16] > qZ[31:16]));
    // mélange : moy(a, b) = ((a & 0xF7DE) >> 1) + ((b & 0xF7DE) >> 1) ; bl = 0 : moy(s, d) ; 1 : moy(moy(s, d), d) ; 2 : moy(moy(s, d), s) ; 3 : s + d saturé
    function [15:0] moy;
        input [15:0] a;
        input [15:0] b;
        moy = {1'b0, a[15:1] & 15'h7BEF} + {1'b0, b[15:1] & 15'h7BEF};
    endfunction
    function [15:0] ajout;
        input [15:0] a;
        input [15:0] b;
        reg [5:0] r, l;
        reg [6:0] g;
        begin
            r = {1'b0, a[15:11]} + {1'b0, b[15:11]};
            g = {1'b0, a[10:5]}  + {1'b0, b[10:5]};
            l = {1'b0, a[4:0]}   + {1'b0, b[4:0]};
            ajout = {r[4:0] | {5{r[5]}}, g[5:0] | {6{g[6]}}, l[4:0] | {5{l[5]}}};
        end
    endfunction
    function [15:0] melange;
        input [15:0] s;
        input [15:0] d;
        input [1:0]  m;
        reg [15:0] e;
        begin
            e = moy(s, d);
            melange = (m == 2'd0) ? e : (m == 2'd3) ? ajout(s, d) : moy(e, m[0] ? d : s);
        end
    endfunction
    wire [31:0] mel = {melange(qO[15:0], qC[31:16], bl), melange(qE[15:0], qC[15:0], bl)};
    assign busy = gp | (fs != F_IDLE) | (n_att != 2'd0) | h1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            n_att <= 2'd0; n_pre <= 2'd0; rb <= 1'b0; b_act <= 1'b0; b_rx <= 22'd0; b_nm <= 7'd0; b_pp <= 1'b0; b_eo <= 1'b0;
            rs <= 3'd0; rq <= Q_ZR; ra_w <= 21'd0; r_left <= 8'd0; r_len <= 9'd1; rc_c <= 1'b0; rc_i <= 7'd0; rc_left <= 9'd0; rc_l3 <= 1'b0;
            wi <= 7'd0; mi <= 7'd0; wz <= 1'b0; wf <= 1'b1; wl <= 1'b0; w_fini <= 1'b0; fin_d <= 2'd0;
            req <= 1'b0; we <= 1'b0; addr <= 21'd0; len <= 9'd1; wdata <= 32'd0; wmask <= 2'b11; pix_add <= 2'd0; wrd <= 1'b0;
        end else begin
            wrd <= wreq;
            pix_add <= wrd ? {~wmask[1] & ~wmask[0], wmask[1] ^ wmask[0]} : 2'd0;       // d'après le masque déjà dans son registre
            n_att <= n_att_n;
            n_pre <= n_pre + {1'b0, kt[NK]} - {1'b0, b_prend};
            fin_d <= {1'b0, fin_d[1]};
            // ---- prendre la travée suivante ----
            if (b_prend) begin
                b_act <= 1'b1; b_rx <= ds_rx[rb];
                b_pp <= ds_rx[rb][0]; b_eo <= ds_rx[rb][0] ^ ds_n[rb][0];
                b_nm <= ({1'b0, ds_n[rb]} + {8'd0, ds_rx[rb][0]} - 9'd1) >> 1;
                rs <= 3'd1; rq <= ztest ? Q_ZR : tr ? Q_CR : Q_CW;
                rc_c <= ~ztest; rc_i <= 7'd0;
                wi <= 7'd0; mi <= ds_rx[rb][7:1]; wz <= 1'b0; wf <= 1'b1;
                wl <= (ds_rx[rb][0] ? ds_n[rb] == 8'd1 : ds_n[rb] <= 8'd2);
            end
            if (b_fin) begin b_act <= 1'b0; rb <= ~rb; end
            // ---- demandes ----
            case (rs)
                3'd1: begin                                                      // début d'une phase
                    ra_w   <= ((rq[1] ^ rq[0]) ? tb[21:1] : zb[21:1]) + {b_rx[21:1]};
                    r_left <= {1'b0, b_nm} + 8'd1;
                    if (rq == Q_ZR || (rq == Q_CR && ~ztest)) rc_left <= ({2'b00, b_nm} + 9'd1) << (ztest & tr);
                    rs <= 3'd2;
                end
                3'd2: begin r_len <= lnew; rs <= 3'd3; end
                3'd3: if (~(rq == Q_CW) | ~(ztest | tr) | (rc_left == 9'd0) | (rvalid & rc_l3 & (rc_left <= 9'd3))) begin
                    req <= 1'b1; we <= rq[1]; addr <= ra_w; len <= r_len; rs <= 3'd4;
                end
                3'd4: if (ack) begin
                    if (~we) rc_l3 <= (r_len >= 9'd3);
                    req <= 1'b0; ra_w <= ra_w + {12'd0, r_len}; r_left <= r_left - r_len[7:0];
                    if ({1'b0, r_left} != r_len) rs <= 3'd2;                      // la phase continue (page ou longueur maximale)
                    else begin
                        rs <= ((rq == Q_ZW) | ((rq == Q_CW) & ~zwr)) ? 3'd0 : 3'd1;
                        rq <= (rq == Q_ZR) ? (tr ? Q_CR : Q_CW) : (rq == Q_CR) ? Q_CW : Q_ZW;
                    end
                end
                default: ;
            endcase
            // ---- réception ----
            if (rvalid) begin
                rc_left <= rc_left - 9'd1;
                if (rc_i == b_nm) begin rc_i <= 7'd0; rc_c <= 1'b1; end else rc_i <= rc_i + 7'd1;
            end
            // ---- envoi : le mot demandé est présenté au cycle suivant ----
            if (wreq) begin
                wdata <= wz ? {qO[31:16], qE[31:16]} : tr ? mel : {qO[15:0], qE[15:0]};
                wmask <= {~wO, ~wE};
                wi <= wi_n; mi <= mi_n; wf <= wl; wl <= wl ? (b_nm == 7'd0) : (wi_n == b_nm);
                if (wl) begin wz <= 1'b1; if (wz | ~zwr) fin_d[1] <= 1'b1; end
            end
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
    input  wire         lt_l,                 // dernier mot : si pd = 1, sa 2e moitié est après la fin de la texture
    input  wire [31:0]  lt_d,
    input  wire [3:0]   sl,                   // 1er texel = 512 × sl
    input  wire [11:0]  ra,
    output reg  [15:0]  qe,
    output reg  [15:0]  qo
);
    reg  [15:0] TE [0:4095];
    reg  [15:0] TO [0:4095];
`ifdef IM1_SIM
    integer ti;
    initial for (ti = 0; ti < 4096; ti = ti + 1) begin TE[ti] = 16'd0; TO[ti] = 16'd0; end
`endif
    reg  [11:0] j;                            // n° du mot reçu
    reg         pd;
    always @(posedge clk) begin
        if (lt_start) begin j <= 12'd0; pd <= lt_pd; end
        else if (lt_v) j <= j + 12'd1;
    end
    wire [11:0] base = {sl, 8'd0};
    wire [10:0] jo   = pd ? (j[10:0] - 11'd1) : j[10:0];
    wire [11:0] wa_e = base | {1'b0, j[10:0]};
    wire [11:0] wa_o = base | {1'b0, jo};
    wire        we_e = lt_v & ~(pd & lt_l);
    wire        we_o = lt_v & ~(pd & (j == 12'd0));
    always @(posedge clk) begin
        if (we_e) TE[wa_e] <= pd ? lt_d[31:16] : lt_d[15:0];
        if (we_o) TO[wa_o] <= pd ? lt_d[15:0]  : lt_d[31:16];
        qe <= TE[ra];
        qo <= TO[ra];
    end
endmodule
