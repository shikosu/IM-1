// =============================================================================
//  IM-1 — CARTE GRAPHIQUE : TRI_2D, triangle en coordonnées d'écran (rapport 16 §10.3, §11 ; étape 6)
// =============================================================================
//  Deux modules :
//    im1gfx_div   diviseur séquentiel exact (1 bit par cycle) pour les gradients du §11.3
//    im1gfx_tri   tout TRI_2D : rejets (§11.2), setup (§11.3), parcours de la boîte, test Z (§11.4), écriture par travées
//
//  Le moteur de commandes (moteur_gfx.v) lit les 12 mots de la commande dans la FIFO et les passe à ce module (tw_we /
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
//     Une travée est ensuite : lue en Z (si test Z), écrite en couleur, écrite en Z (si écriture Z), en rafales de ≤ BURST_MAX
//     mots de 32 bits dans une page. Le test z_pixel > Z_tampon (strict) est fait pendant l'écriture : un pixel qui ne passe pas
//     est masqué (DQM), donc ni écrit ni compté dans GFX_PIX.
//
//  2. LARGEURS (R18 du modèle, vérifiées au banc)
//     D : |D| < 2^33 (34 bits signés) ; E_i : < 2^34 en valeur absolue dans la boîte (38 bits retenus) ; numérateur |N| < 2^33
//     pour z (17 bits × 17 bits × 2), < 2^25 pour une couleur ; × 2^20 : 53 et 45 bits ; reste du diviseur < D : 33 bits ;
//     gradients 48 bits ; attributs 48 bits (wrap48 naturel de l'addition) ; valeur du pixel = u >> 16 saturée à [0, 65 535] ou [0, 255].
//
//  3. MÉMOIRES : tampons ME, MO (128 mots × 32 : {Z du pixel, couleur}, pixels d'adresse paire / impaire) et ZOLD (128 × 32 :
//     le mot de SDRAM lu), 3 blocs BSRAM. Travée : pixel k → case p + k (p = parité de l'adresse du 1er pixel) ; mot m = cases 2m, 2m+1,
//     comme les mots de 32 bits de la SDRAM (bits 15-0 = adresse A16 paire).
//
//  4. COÛT (mesuré, voir le compte rendu) : setup ≈ 90 cycles en ombrage plat, ≈ 100 en Gouraud ; puis par ligne de la boîte :
//     2 cycles + 1 par pixel parcouru + (si un segment) 3 rafales.
// =============================================================================
`timescale 1ns/1ps

// -----------------------------------------------------------------------------
//  Diviseur séquentiel : q = floor( ±mag · 2^20 / den ) modulo 2^48, mag sur NM bits, den sur 33 bits (> 0).
//  NM + 20 cycles après start ; done = 1 quand q est valable (retombe à start ou clr).
//  Division restaurante sur la valeur absolue ; pour un numérateur négatif, floor(-n/d) = -(q + (reste ≠ 0)) = ~q + (reste = 0).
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
    output reg  [47:0]  q
);
    localparam integer NB = NM + 20;
    reg  [NB-1:0] num;                         // numérateur (poids fort en tête), puis quotient
    reg  [32:0]   rem, dd;
    reg           ng, busy, fin;
    reg  [6:0]    cnt;
    wire [33:0]   t   = {rem, num[NB-1]};
    wire [34:0]   df  = {1'b0, t} - {2'b00, dd};
    wire          ge  = ~df[34];               // t >= dd
    wire [63:0]   n64 = {{(64-NB){1'b0}}, num};
    wire [47:0]   qq  = n64[47:0];
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            num <= {NB{1'b0}}; rem <= 33'd0; dd <= 33'd0; ng <= 1'b0; busy <= 1'b0; fin <= 1'b0; cnt <= 7'd0; done <= 1'b0; q <= 48'd0;
        end else begin
            fin <= 1'b0;
            if (clr) done <= 1'b0;
            if (start) begin
                num <= {mag[NM-1:0], 20'd0}; rem <= 33'd0; dd <= den; ng <= neg; cnt <= NB; busy <= 1'b1; done <= 1'b0;
            end else if (busy) begin
                if (ge) begin rem <= df[32:0]; num <= {num[NB-2:0], 1'b1}; end
                else    begin rem <= t[32:0];  num <= {num[NB-2:0], 1'b0}; end
                cnt <= cnt - 7'd1;
                if (cnt == 7'd1) begin busy <= 1'b0; fin <= 1'b1; end
            end
            if (fin) begin
                q    <= ng ? (~qq + {47'd0, (rem == 33'd0)}) : qq;
                done <= 1'b1;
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
    input  wire [3:0]   tw_i,
    input  wire [15:0]  tw_d,
    input  wire         go,                  // impulsion : dessiner
    output wire         busy,                // 1 de go + 1 cycle jusqu'à la fin de toutes les rafales
    // ---- contexte du moteur ----
    input  wire [3:0]   st,                  // SET_STATE : [0] test Z, [1] écriture Z, [2] Gouraud, [3] faces arrière
    input  wire [21:0]  tb,                  // base de la cible couleur (A16)
    input  wire [21:0]  zb,                  // base du plan Z
    input  wire [15:0]  tW,                  // largeur et hauteur de la cible couleur
    input  wire [15:0]  tH,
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
    wire wreq   = wreq_in   & busy;
    wire rvalid = rvalid_in & busy;
    // =========================================================================
    // Sommets
    // =========================================================================
    reg  [15:0] vx0, vy0, vz0, vc0, vx1, vy1, vz1, vc1, vx2, vy2, vz2, vc2;
    wire        swap_v;                       // échanger les sommets 1 et 2 (D < 0, faces arrière gardées) : dans le cycle M_REJ
    always @(posedge clk) begin
        if (tw_we) begin
            case (tw_i)
                4'd0:  vx0 <= tw_d;  4'd1:  vy0 <= tw_d;  4'd2:  vz0 <= tw_d;  4'd3:  vc0 <= tw_d;
                4'd4:  vx1 <= tw_d;  4'd5:  vy1 <= tw_d;  4'd6:  vz1 <= tw_d;  4'd7:  vc1 <= tw_d;
                4'd8:  vx2 <= tw_d;  4'd9:  vy2 <= tw_d;  4'd10: vz2 <= tw_d;  4'd11: vc2 <= tw_d;
                default: ;
            endcase
        end else if (swap_v) begin
            vx1 <= vx2; vy1 <= vy2; vz1 <= vz2; vc1 <= vc2;
            vx2 <= vx1; vy2 <= vy1; vz2 <= vz1; vc2 <= vc1;
        end
    end
    wire signed [17:0] x0s = {{2{vx0[15]}}, vx0}, y0s = {{2{vy0[15]}}, vy0};
    wire signed [17:0] x1s = {{2{vx1[15]}}, vx1}, y1s = {{2{vy1[15]}}, vy1};
    wire signed [17:0] x2s = {{2{vx2[15]}}, vx2}, y2s = {{2{vy2[15]}}, vy2};

    // composante u (0 = z, 1 = R8, 2 = V8, 3 = B8) du sommet k, sur 18 bits signés (positive)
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
        input [1:0] u;
        input [1:0] k;
        reg [15:0] z, c;
        begin
            z = (k == 2'd0) ? vz0 : (k == 2'd1) ? vz1 : vz2;
            c = (k == 2'd0) ? vc0 : (k == 2'd1) ? vc1 : vc2;
            comp = (u == 2'd0) ? {2'b00, z} : {10'd0, c8(c, u)};
        end
    endfunction
    function signed [17:0] dcomp;             // u_k - u_0
        input [1:0] u;
        input [1:0] k;
        reg signed [17:0] a, b;
        begin a = comp(u, k); b = comp(u, 2'd0); dcomp = a - b; end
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
    function [15:0] clz;                      // z du pixel : u >> 16 saturé à [0, 65535]
        input [47:0] u;
        if (u[47]) clz = 16'd0; else if (|u[46:32]) clz = 16'hFFFF; else clz = u[31:16];
    endfunction
    function [7:0] clc;                       // composante du pixel : u >> 16 saturé à [0, 255]
        input [47:0] u;
        if (u[47]) clc = 8'd0; else if (|u[46:24]) clc = 8'hFF; else clc = u[23:16];
    endfunction

    // =========================================================================
    // Multiplieurs : 2 × (18×18 signé) puis somme ou différence, 3 étages (opérandes, produits, somme)
    // =========================================================================
    reg signed [17:0] ma, mb, mc, md;
    reg signed [35:0] pa, pb;
    reg signed [36:0] ps;
    reg  [6:0]  tg0, tg1, tg2;                // étiquette de l'opération qui voyage avec les étages ({genre[2:0], a[1:0], b[1:0]})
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
        M_IDLE = 4'd0,  M_D   = 4'd1,  M_DW  = 4'd2,  M_REJ = 4'd3,  M_AB  = 4'd4,  M_BOX = 4'd5,  M_BOX2 = 4'd6,
        M_SET  = 4'd7,  M_RI  = 4'd8,  M_R0   = 4'd9,  M_WALK = 4'd10, M_FL  = 4'd11, M_RE  = 4'd12, M_FIN = 4'd13;
    reg  [3:0]  m;
    assign busy = (m != M_IDLE);
    reg         gour, cull, ztest, zwr;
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
    reg  signed [37:0] ei0, ei1, ei2;         // E_i à l'origine de la boîte
    reg  [21:0] rowoff;                       // py_min × W
    reg  [51:0] acc;                          // somme des produits partiels de l'origine (modulo 2^52)
    reg         fin_v;
    reg  [1:0]  fin_u;
    reg  [47:0] urow0, urow1, urow2, urow3;   // attributs au début de la ligne (z, R8, V8, B8)
    reg  [47:0] ucur0, ucur1, ucur2, ucur3;   // attributs au pixel courant
    reg  signed [37:0] er0, er1, er2;         // E_i au début de la ligne
    reg  signed [37:0] ec0, ec1, ec2;         // E_i au pixel courant
    reg  [21:0] crow, zrow;                   // adresses A16 du pixel 0 de la ligne courante (couleur, Z)
    reg  signed [12:0] py, px;
    reg         seen, cstart, more;
    reg  [8:0]  cn;                           // pixels de la travée en cours
    reg  [7:0]  slot;                         // prochaine case
    reg  [11:0] xs;                           // px du 1er pixel de la travée
    reg         pp;                           // parité de l'adresse du 1er pixel
    // diviseurs
    reg  [7:0]  dstart;
    reg  [32:0] dnum;
    reg         dneg;
    wire [7:0]  ddone;
    wire [383:0] gq;                          // gq[96u +: 48] = gx_u ; gq[96u + 48 +: 48] = gy_u
    wire [47:0] gx0 = gq[47:0],    gy0 = gq[95:48],   gx1 = gq[143:96],  gy1 = gq[191:144];
    wire [47:0] gx2 = gq[239:192], gy2 = gq[287:240], gx3 = gq[335:288], gy3 = gq[383:336];
    genvar gi;
    generate for (gi = 0; gi < 8; gi = gi + 1) begin: dv
        im1gfx_div #(.NM((gi < 2) ? 33 : 25)) d (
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
    wire signed [17:0] wm1 = {2'b00, tW} - 18'sd1;
    wire signed [17:0] hm1 = {2'b00, tH} - 18'sd1;

    // ---- parcours ----
    wire signed [21:0] sa0 = Ar0 <<< 4, sa1 = Ar1 <<< 4, sa2 = Ar2 <<< 4;      // 16 A_i : pas par pixel
    wire signed [21:0] sb_0 = Br0 <<< 4, sb_1 = Br1 <<< 4, sb_2 = Br2 <<< 4;   // 16 B_i : pas par ligne
    wire tl0 = (Ar0 > 18'sd0) | ((Ar0 == 18'sd0) & (Br0 > 18'sd0));
    wire tl1 = (Ar1 > 18'sd0) | ((Ar1 == 18'sd0) & (Br1 > 18'sd0));
    wire tl2 = (Ar2 > 18'sd0) | ((Ar2 == 18'sd0) & (Br2 > 18'sd0));
    wire in0 = (ec0 > 38'sd0) | ((ec0 == 38'sd0) & tl0);
    wire in1 = (ec1 > 38'sd0) | ((ec1 == 38'sd0) & tl1);
    wire in2 = (ec2 > 38'sd0) | ((ec2 == 38'sd0) & tl2);
    wire inside = in0 & in1 & in2;
    wire pxover = (px > pxmax);
    wire        par   = crow[0] ^ px[0];
    wire [7:0]  wslot = cstart ? slot : {7'd0, par};
    wire [15:0] zpix  = clz(ucur0);
    wire [7:0]  r8 = clc(ucur1), g8 = clc(ucur2), b8 = clc(ucur3);
    wire [15:0] cpix  = gour ? {r8[7:3], g8[7:2], b8[7:3]} : vc0;
    wire        walk_on = (m == M_WALK) & ~pxover;
    wire        wk_we   = walk_on & inside;

    // =========================================================================
    // Tampons de travée
    // =========================================================================
    reg  [31:0] ME [0:127];
    reg  [31:0] MO [0:127];
    reg  [31:0] ZOLD [0:127];
`ifdef IM1_SIM
    integer ii;
    initial for (ii = 0; ii < 128; ii = ii + 1) begin ME[ii] = 32'd0; MO[ii] = 32'd0; ZOLD[ii] = 32'd0; end
`endif
    reg  [7:0]  ridx, wptr;
    reg  [31:0] qE, qO, qZ;
    wire [7:0]  ra = wreq ? (wptr + 8'd1) : wptr;
    always @(posedge clk) begin
        if (wk_we & ~wslot[0]) ME[wslot[7:1]] <= {zpix, cpix};
        if (wk_we &  wslot[0]) MO[wslot[7:1]] <= {zpix, cpix};
        if (rvalid) ZOLD[ridx[6:0]] <= rdata;
        qE <= ME[ra[6:0]];
        qO <= MO[ra[6:0]];
        qZ <= ZOLD[ra[6:0]];
    end

    // =========================================================================
    // Écriture d'une travée : masque, donnée, GFX_PIX (un mot par impulsion wreq)
    // =========================================================================
    reg  [7:0]  nw;                           // mots de 32 bits de la travée
    reg         eo;                           // la dernière case du dernier mot n'est pas un pixel
    reg  [1:0]  fph;                          // 0 : lecture Z, 1 : écriture couleur, 2 : écriture Z
    wire        inE = ~((wptr == 8'd0) & pp);
    wire        inO = ~((wptr == nw - 8'd1) & eo);
    wire        pE  = ~ztest | (qE[31:16] > qZ[15:0]);
    wire        pO  = ~ztest | (qO[31:16] > qZ[31:16]);
    wire        wE  = inE & pE;
    wire        wO  = inO & pO;

    // ---- sorties des rafales ----
    reg  [3:0]  fs;
    reg  [21:0] ca, za;
    reg  [20:0] waddr;
    reg  [8:0]  rem, lreg, xc;
    wire [8:0]  room = 9'd256 - {1'b0, waddr[7:0]};
    wire [8:0]  lcap = (room < BURST_MAX) ? room : BURST_MAX;
    wire [8:0]  lenr = (rem < lcap) ? rem : lcap;
    localparam [3:0] F_ADDR = 4'd0, F_INIT = 4'd1, F_PRE = 4'd2, F_REQ = 4'd3, F_ACK = 4'd4, F_XF = 4'd5, F_NEXT = 4'd6, F_END = 4'd7;

    // tâche : lance une paire de multiplications
    task issue;
        input signed [17:0] a;
        input signed [17:0] b;
        input signed [17:0] c;
        input signed [17:0] d;
        input               s;
        input [6:0]         t;
        begin ma <= a; mb <= b; mc <= c; md <= d; sb0 <= s; tg0 <= t; end
    endtask

    wire [1:0]  nu = ph == 4'd1 ? sp[2:1] : 2'd0;       // attribut des numérateurs
    wire        nax = sp[0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m <= M_IDLE; gour <= 1'b0; cull <= 1'b0; ztest <= 1'b0; zwr <= 1'b0; wc <= 2'd0; Dreg <= 36'sd0; dz <= 1'b0; dn <= 1'b0;
            Ar0 <= 18'sd0; Br0 <= 18'sd0; Ar1 <= 18'sd0; Br1 <= 18'sd0; Ar2 <= 18'sd0; Br2 <= 18'sd0;
            bxmin <= 16'sd0; bxmax <= 16'sd0; bymin <= 16'sd0; bymax <= 16'sd0;
            pxmin <= 13'sd0; pxmax <= 13'sd0; pymin <= 13'sd0; pymax <= 13'sd0;
            ph <= 4'd0; sp <= 4'd0; ou <= 3'd0; ok <= 2'd0; ei0 <= 38'sd0; ei1 <= 38'sd0; ei2 <= 38'sd0; rowoff <= 22'd0; acc <= 52'd0;
            fin_v <= 1'b0; fin_u <= 2'd0;
            urow0 <= 48'd0; urow1 <= 48'd0; urow2 <= 48'd0; urow3 <= 48'd0;
            ucur0 <= 48'd0; ucur1 <= 48'd0; ucur2 <= 48'd0; ucur3 <= 48'd0;
            er0 <= 38'sd0; er1 <= 38'sd0; er2 <= 38'sd0; ec0 <= 38'sd0; ec1 <= 38'sd0; ec2 <= 38'sd0;
            crow <= 22'd0; zrow <= 22'd0; py <= 13'sd0; px <= 13'sd0; seen <= 1'b0; cstart <= 1'b0; more <= 1'b0;
            cn <= 9'd0; slot <= 8'd0; xs <= 12'd0; pp <= 1'b0; dstart <= 8'd0; dnum <= 33'd0; dneg <= 1'b0;
            ma <= 18'sd0; mb <= 18'sd0; mc <= 18'sd0; md <= 18'sd0;
            tg0 <= 7'd0; tg1 <= 7'd0; tg2 <= 7'd0; sb0 <= 1'b0; sb1 <= 1'b0; rej <= 1'b0; pix_add <= 2'd0;
            nw <= 8'd0; eo <= 1'b0; fph <= 2'd0; fs <= F_ADDR; ca <= 22'd0; za <= 22'd0; waddr <= 21'd0; rem <= 9'd0; lreg <= 9'd0; xc <= 9'd0;
            ridx <= 8'd0; wptr <= 8'd0;
            req <= 1'b0; we <= 1'b0; addr <= 21'd0; len <= 9'd1; wdata <= 32'd0; wmask <= 2'b11;
        end else begin
            // ---- valeurs par défaut des impulsions ----
            tg0 <= 7'd0; tg1 <= tg0; tg2 <= tg1; sb0 <= 1'b0; sb1 <= sb0;
            rej <= 1'b0; dstart <= 8'd0; pix_add <= 2'd0; fin_v <= 1'b0;

            // ---- sortie des multiplieurs (ps valable avec tg2) ----
            case (tg2[6:4])
                TK_D: begin Dreg <= ps[35:0]; dz <= (ps == 37'sd0); dn <= ps[36]; end
                TK_E: case (tg2[3:2])
                          2'd0: ei0 <= {ps[36], ps};
                          2'd1: ei1 <= {ps[36], ps};
                          default: ei2 <= {ps[36], ps};
                      endcase
                TK_ROW: rowoff <= ps[21:0];
                TK_N: begin                                   // numérateur : valeur absolue + signe → diviseur {u, axe}
                    dnum <= ps[36] ? (~ps[32:0] + 33'd1) : ps[32:0];
                    dneg <= ps[36];
                    dstart[{tg2[3:2], tg2[0]}] <= 1'b1;
                end
                TK_O: begin
                    case (tg2[1:0])
                        2'd0: acc <= {{15{ps[36]}}, ps};
                        2'd1: acc <= acc + {{15{ps[36]}}, ps, 16'd0};
                        default: acc <= acc + {{15{ps[36]}}, ps, 32'd0};
                    endcase
                    if (tg2[1:0] == 2'd2) begin fin_v <= 1'b1; fin_u <= tg2[3:2]; end
                end
                default: ;
            endcase
            if (fin_v) begin                                  // finalisation de l'origine (1 cycle après le 3e produit partiel)
                case (fin_u)
                    2'd0: urow0 <= {16'd0, vz0, 16'd0} + acc[51:4];
                    2'd1: urow1 <= {24'd0, c8(vc0, 2'd1), 16'd0} + acc[51:4];
                    2'd2: urow2 <= {24'd0, c8(vc0, 2'd2), 16'd0} + acc[51:4];
                    default: urow3 <= {24'd0, c8(vc0, 2'd3), 16'd0} + acc[51:4];
                endcase
            end

            // ---- sortie de rafale : une impulsion wreq = un mot présenté au cycle suivant ----
            if (wreq) begin
                wdata <= (fph == 2'd2) ? {qO[31:16], qE[31:16]} : {qO[15:0], qE[15:0]};
                wmask <= {~wO, ~wE};
                pix_add <= {wE & wO, wE ^ wO};
                wptr <= wptr + 8'd1;
                xc <= xc - 9'd1;
            end
            if (rvalid) begin ridx <= ridx + 8'd1; xc <= xc - 9'd1; end

            case (m)
                M_IDLE: if (go) begin
                    gour <= st[2]; cull <= st[3]; ztest <= st[0]; zwr <= st[1]; m <= M_D;
                end
                // ---- D ----
                M_D: begin
                    issue(x1s - x0s, y2s - y0s, x2s - x0s, y1s - y0s, 1'b1, {TK_D, 4'd0});
                    wc <= 2'd0; m <= M_DW;
                end
                M_DW: begin wc <= wc + 2'd1; if (wc == 2'd2) m <= M_REJ; end
                M_REJ: begin
                    if (dz) begin rej <= 1'b1; m <= M_FIN; end
                    else if (dn) begin
                        if (cull) begin rej <= 1'b1; m <= M_FIN; end
                        else begin Dreg <= -Dreg; m <= M_AB; end
                    end else m <= M_AB;
                end
                // ---- A_i, B_i, boîte ----
                M_AB: begin
                    Ar0 <= y1s - y2s; Br0 <= x2s - x1s;
                    Ar1 <= y2s - y0s; Br1 <= x0s - x2s;
                    Ar2 <= y0s - y1s; Br2 <= x1s - x0s;
                    bxmin <= ($signed(vx0) < $signed(vx1)) ? (($signed(vx0) < $signed(vx2)) ? $signed(vx0) : $signed(vx2)) : (($signed(vx1) < $signed(vx2)) ? $signed(vx1) : $signed(vx2));
                    bxmax <= ($signed(vx0) > $signed(vx1)) ? (($signed(vx0) > $signed(vx2)) ? $signed(vx0) : $signed(vx2)) : (($signed(vx1) > $signed(vx2)) ? $signed(vx1) : $signed(vx2));
                    bymin <= ($signed(vy0) < $signed(vy1)) ? (($signed(vy0) < $signed(vy2)) ? $signed(vy0) : $signed(vy2)) : (($signed(vy1) < $signed(vy2)) ? $signed(vy1) : $signed(vy2));
                    bymax <= ($signed(vy0) > $signed(vy1)) ? (($signed(vy0) > $signed(vy2)) ? $signed(vy0) : $signed(vy2)) : (($signed(vy1) > $signed(vy2)) ? $signed(vy1) : $signed(vy2));
                    m <= M_BOX;
                end
                M_BOX: begin
                    pxmin <= t_pxmin[17] ? 13'sd0 : t_pxmin[12:0];
                    pymin <= t_pymin[17] ? 13'sd0 : t_pymin[12:0];
                    pxmax <= (t_pxmax > wm1) ? wm1[12:0] : t_pxmax[12:0];
                    pymax <= (t_pymax > hm1) ? hm1[12:0] : t_pymax[12:0];
                    m <= M_BOX2;
                end
                M_BOX2: begin
                    if (pxmin > pxmax || pymin > pymax) m <= M_FIN;       // boîte vide : pas un rejet (R12)
                    else begin ph <= 4'd0; sp <= 4'd0; m <= M_SET; end
                end
                // ---- setup ----
                M_SET: case (ph)
                    4'd0: begin                                           // E_i de l'origine de la boîte, py_min × W
                        sp <= sp + 4'd1;
                        case (sp[1:0])
                            2'd0: issue(Ar0, sx0 - x1s, Br0, sy0 - y1s, 1'b0, {TK_E, 2'd0, 2'd0});
                            2'd1: issue(Ar1, sx0 - x2s, Br1, sy0 - y2s, 1'b0, {TK_E, 2'd1, 2'd0});
                            2'd2: issue(Ar2, sx0 - x0s, Br2, sy0 - y0s, 1'b0, {TK_E, 2'd2, 2'd0});
                            default: begin
                                issue({{5{1'b0}}, pymin}, {2'b00, tW}, 18'sd0, 18'sd0, 1'b0, {TK_ROW, 4'd0});
                                ph <= 4'd1; sp <= 4'd0;
                            end
                        endcase
                    end
                    4'd1: begin                                           // numérateurs : sp = {u, axe}
                        sp <= sp + 4'd1;
                        if (nu == 2'd0 || gour)
                            issue(dcomp(nu, 2'd1), nax ? Br1 : Ar1, dcomp(nu, 2'd2), nax ? Br2 : Ar2, 1'b0, {TK_N, nu, 1'b0, nax});
                        if (sp == 4'd7) begin ph <= 4'd2; sp <= 4'd0; ou <= 3'd0; ok <= 2'd0; end
                    end
                    4'd2: begin                                           // origines : 3 produits partiels par attribut
                        if (ou == 3'd4 || (!gour && ou == 3'd1)) ph <= 4'd3;
                        else if (ok == 2'd0 && !(ddone[{ou[1:0], 1'b0}] & ddone[{ou[1:0], 1'b1}])) ;       // attend les 2 gradients
                        else begin
                            case (ou[1:0])
                                2'd0: issue(chunk(gx0, ok), ox, chunk(gy0, ok), oy, 1'b0, {TK_O, 2'd0, ok});
                                2'd1: issue(chunk(gx1, ok), ox, chunk(gy1, ok), oy, 1'b0, {TK_O, 2'd1, ok});
                                2'd2: issue(chunk(gx2, ok), ox, chunk(gy2, ok), oy, 1'b0, {TK_O, 2'd2, ok});
                                default: issue(chunk(gx3, ok), ox, chunk(gy3, ok), oy, 1'b0, {TK_O, 2'd3, ok});
                            endcase
                            if (ok == 2'd2) begin ok <= 2'd0; ou <= ou + 3'd1; end else ok <= ok + 2'd1;
                        end
                    end
                    default: begin                                        // attend la fin du pipeline
                        if (tg0 == 7'd0 && tg1 == 7'd0 && tg2 == 7'd0 && !fin_v) m <= M_RI;
                    end
                endcase
                // ---- début du dessin ----
                M_RI: begin
                    er0 <= ei0; er1 <= ei1; er2 <= ei2;
                    crow <= tb + rowoff; zrow <= zb + rowoff; py <= pymin; m <= M_R0;
                end
                M_R0: begin
                    ec0 <= er0; ec1 <= er1; ec2 <= er2;
                    ucur0 <= urow0; ucur1 <= urow1; ucur2 <= urow2; ucur3 <= urow3;
                    px <= pxmin; seen <= 1'b0; cstart <= 1'b0; cn <= 9'd0; more <= 1'b0; m <= M_WALK;
                end
                // ---- une ligne : parcours de la boîte jusqu'à la fin du segment ----
                M_WALK: begin
                    if (pxover) begin
                        fs <= F_ADDR; more <= 1'b0;
                        m <= (cn != 9'd0) ? M_FL : M_RE;
                    end else begin
                        ec0 <= ec0 + sa0; ec1 <= ec1 + sa1; ec2 <= ec2 + sa2;
                        ucur0 <= ucur0 + gx0; ucur1 <= ucur1 + gx1; ucur2 <= ucur2 + gx2; ucur3 <= ucur3 + gx3;
                        px <= px + 13'sd1;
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
                        ca <= crow + {10'd0, xs}; za <= zrow + {10'd0, xs};
                        nw <= ({7'd0, pp} + cn[7:0] + 8'd1) >> 1;
                        eo <= pp ^ cn[0];
                        fph <= ztest ? 2'd0 : 2'd1;
                        fs <= F_INIT;
                    end
                    F_INIT: begin
                        rem <= {1'b0, nw}; waddr <= (fph == 2'd1) ? ca[21:1] : za[21:1];
                        wptr <= 8'd0; ridx <= 8'd0; fs <= F_PRE;
                    end
                    F_PRE: fs <= F_REQ;
                    F_REQ: begin
                        req <= 1'b1; we <= (fph != 2'd0); addr <= waddr; len <= lenr; lreg <= lenr; xc <= lenr; fs <= F_ACK;
                    end
                    F_ACK: if (ack) begin req <= 1'b0; fs <= F_XF; end
                    F_XF: if (xc == 9'd0) fs <= F_NEXT;
                    F_NEXT: begin
                        waddr <= waddr + {12'd0, lreg}; rem <= rem - lreg;
                        fs <= (rem == lreg) ? F_END : F_REQ;
                    end
                    default: begin                                        // F_END : phase finie
                        if (fph == 2'd0) begin fph <= 2'd1; fs <= F_INIT; end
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
                        crow <= crow + {6'd0, tW}; zrow <= zrow + {6'd0, tW};
                        m <= M_R0;
                    end
                end
                default: m <= M_IDLE;                                     // M_FIN
            endcase
        end
    end
endmodule
