
// -----------------------------------------------------------------------------
//  Diviseur séquentiel : g = floor( ±mag · 2^20 / den ) modulo 2^48, mag sur NM bits, den sur 33 bits (> 0, tenu par
//  l'appelant pendant toute la division). NM + 20 cycles après start ; quand done = 1, q (= num) est le gradient (48 bits, signé).
//  Division restaurante sur la valeur absolue ; pour un numérateur négatif, floor(-n/d) = -(q + (reste ≠ 0)) = ~q + (reste = 0).
//  Le quotient se range dans le registre du numérateur (décalage), le résultat remplace le quotient (aucun registre en plus).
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
    reg  [NW-1:0] num;                         // numérateur (poids fort en tête), puis quotient, puis résultat
    reg  [32:0]   rem;
    reg           ng, busy, fin;
    reg  [6:0]    cnt;
    wire [33:0]   t   = {rem, num[NB-1]};
    wire [34:0]   df  = {1'b0, t} - {2'b00, den};
    wire          ge  = ~df[34];               // t >= den
    wire [63:0]   n64 = {{(64-NB){1'b0}}, num[NB-1:0]};
    wire [47:0]   qq  = n64[47:0];
    assign q = num[47:0];
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            num <= {NW{1'b0}}; rem <= 33'd0; ng <= 1'b0; busy <= 1'b0; fin <= 1'b0; cnt <= 7'd0; done <= 1'b0;
        end else begin
            fin <= 1'b0;
            if (clr) done <= 1'b0;
            if (start) begin
                num <= {{(NW-NB){1'b0}}, mag[NM-1:0], 20'd0}; rem <= 33'd0; ng <= neg; cnt <= NB; busy <= 1'b1; done <= 1'b0;
            end else if (busy) begin
                if (ge) rem <= df[32:0]; else rem <= t[32:0];
                num <= {num[NW-2:0], ge};
                cnt <= cnt - 7'd1;
                if (cnt == 7'd1) begin busy <= 1'b0; fin <= 1'b1; end
            end
            if (fin) begin
                num  <= {{(NW-48){1'b0}}, ng ? (~qq + {47'd0, (rem == 33'd0)}) : qq};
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
    reg         act;                          // dessin en cours (= busy) : un seul bascule, pour la sélection du client de l'arbitre
    assign busy = act;
    wire wreq   = wreq_in   & act;
    wire rvalid = rvalid_in & act;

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

    // composante u (0 = z, 1 = R8, 2 = V8, 3 = B8) du sommet k, sur 18 bits (positive)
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
        M_IDLE = 4'd0,  M_AB  = 4'd1,  M_D    = 4'd2,  M_DW  = 4'd3,  M_REJ = 4'd4,  M_BOX = 4'd5,  M_BOX2 = 4'd6,
        M_SET  = 4'd7,  M_R0  = 4'd8,  M_WALK = 4'd9,  M_FL  = 4'd10, M_RE  = 4'd11, M_FIN = 4'd12;
    reg  [3:0]  m;
    reg         gour, cull, ztest, zwr, sw2;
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
    reg  [20:0] waddr;
    reg  [8:0]  rem, lreg, xc;
    wire [8:0]  room = 9'd256 - {1'b0, waddr[7:0]};
    wire [8:0]  lcap = (room < BURST_MAX) ? room : BURST_MAX;
    wire [8:0]  lenr = (rem < lcap) ? rem : lcap;
    wire [21:0] fa   = ((fph == 2'd1) ? crow : zrow) + {10'd0, xs};            // adresse A16 du 1er pixel de la travée
    localparam [3:0] F_ADDR = 4'd0, F_INIT = 4'd1, F_PRE = 4'd2, F_REQ = 4'd3, F_ACK = 4'd4, F_XF = 4'd5, F_NEXT = 4'd6, F_END = 4'd7;

    // ---- opérandes des multiplieurs : chargés à CHAQUE cycle (aucune condition) d'après l'étape du setup ----
    //  os : 0 = E_i et py_min × W ; 1 = numérateurs ; 2 = origines ; 3 = D
    wire [1:0]  os  = (m == M_D) ? 2'd3 : ph[1:0];
    wire [1:0]  nu  = sp[2:1];                // attribut des numérateurs
    wire        nax = sp[0];                  // axe des numérateurs
    reg  signed [17:0] na, nb, nc, nd;
    wire signed [17:0] cu1 = comp(nu, 2'd1), cu2 = comp(nu, 2'd2), cu0 = comp(nu, 2'd0);
    reg  [47:0] sgx, sgy;                     // gradients de l'attribut ou
    always @(*) begin
        case (ou[1:0])
            2'd0: begin sgx = gx0; sgy = gy0; end
            2'd1: begin sgx = gx1; sgy = gy1; end
            2'd2: begin sgx = gx2; sgy = gy2; end
            default: begin sgx = gx3; sgy = gy3; end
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
        input [6:0]  t;
        begin sb0 <= s; tg0 <= t; end
    endtask

    // origine finale : u0 · 65 536 + acc >> 4 (un seul additionneur pour les 4 attributs)
    reg  [15:0] u0sel;
    always @(*) begin
        case (fin_u)
            2'd0:    u0sel = vz0;
            2'd1:    u0sel = {8'd0, c8(vc0, 2'd1)};
            2'd2:    u0sel = {8'd0, c8(vc0, 2'd2)};
            default: u0sel = {8'd0, c8(vc0, 2'd3)};
        endcase
    end
    wire [47:0] fsum = {16'd0, u0sel, 16'd0} + acc[51:4];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            act <= 1'b0; m <= M_IDLE; gour <= 1'b0; cull <= 1'b0; ztest <= 1'b0; zwr <= 1'b0; sw2 <= 1'b0; wc <= 2'd0;
            Dreg <= 36'sd0; dz <= 1'b0; dn <= 1'b0;
            Ar0 <= 18'sd0; Br0 <= 18'sd0; Ar1 <= 18'sd0; Br1 <= 18'sd0; Ar2 <= 18'sd0; Br2 <= 18'sd0;
            bxmin <= 16'sd0; bxmax <= 16'sd0; bymin <= 16'sd0; bymax <= 16'sd0;
            pxmin <= 13'sd0; pxmax <= 13'sd0; pymin <= 13'sd0; pymax <= 13'sd0;
            ph <= 4'd0; sp <= 4'd0; ou <= 3'd0; ok <= 2'd0; acc <= 52'd0;
            fin_v <= 1'b0; fin_u <= 2'd0;
            urow0 <= 48'd0; urow1 <= 48'd0; urow2 <= 48'd0; urow3 <= 48'd0;
            ucur0 <= 48'd0; ucur1 <= 48'd0; ucur2 <= 48'd0; ucur3 <= 48'd0;
            er0 <= 38'sd0; er1 <= 38'sd0; er2 <= 38'sd0; ec0 <= 38'sd0; ec1 <= 38'sd0; ec2 <= 38'sd0;
            crow <= 22'd0; zrow <= 22'd0; py <= 13'sd0; px <= 13'sd0; seen <= 1'b0; cstart <= 1'b0; more <= 1'b0;
            cn <= 9'd0; slot <= 8'd0; xs <= 12'd0; pp <= 1'b0; dstart <= 8'd0; dnum <= 33'd0; dneg <= 1'b0;
            tg0 <= 7'd0; tg1 <= 7'd0; tg2 <= 7'd0; sb0 <= 1'b0; sb1 <= 1'b0; rej <= 1'b0; pix_add <= 2'd0;
            nw <= 8'd0; eo <= 1'b0; fph <= 2'd0; fs <= F_ADDR; waddr <= 21'd0; rem <= 9'd0; lreg <= 9'd0; xc <= 9'd0;
            ridx <= 8'd0; wptr <= 8'd0;
            req <= 1'b0; we <= 1'b0; addr <= 21'd0; len <= 9'd1; wdata <= 32'd0; wmask <= 2'b11;
        end else begin
            // ---- valeurs par défaut des impulsions ----
            tg0 <= 7'd0; tg1 <= tg0; tg2 <= tg1; sb0 <= 1'b0; sb1 <= sb0;
            rej <= 1'b0; dstart <= 8'd0; pix_add <= 2'd0; fin_v <= 1'b0;

            // ---- sortie des multiplieurs (ps valable avec tg2) ----
            case (tg2[6:4])
                TK_D: begin Dreg <= ps[35:0]; dz <= (ps == 37'sd0); dn <= ps[36]; end
                TK_E: case (tg2[3:2])                         // E_i de l'origine de la boîte : E_0 = D + A0·ox + B0·oy, E_1 = A1·ox + B1·oy, E_2 = A2·ox + B2·oy
                          2'd0: er0 <= {ps[36], ps} + {{2{Dreg[35]}}, Dreg};
                          2'd1: er1 <= {ps[36], ps};
                          default: er2 <= {ps[36], ps};
                      endcase
                TK_ROW: begin crow <= tb + ps[21:0]; zrow <= zb + ps[21:0]; end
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
                    2'd0: urow0 <= fsum;
                    2'd1: urow1 <= fsum;
                    2'd2: urow2 <= fsum;
                    default: urow3 <= fsum;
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
                    gour <= st[2]; cull <= st[3]; ztest <= st[0]; zwr <= st[1]; sw2 <= 1'b0; act <= 1'b1; m <= M_AB;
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
                    issue(1'b1, {TK_D, 4'd0});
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
                        if (sp[1:0] == 2'd3) begin issue(1'b0, {TK_ROW, 4'd0}); ph <= 4'd1; sp <= 4'd0; end
                        else issue(1'b0, {TK_E, sp[1:0], 2'd0});
                    end
                    4'd1: begin                                           // numérateurs : sp = {u, axe}
                        sp <= sp + 4'd1;
                        if (nu == 2'd0 || gour) issue(1'b0, {TK_N, nu, 1'b0, nax});
                        if (sp == 4'd7) begin ph <= 4'd2; sp <= 4'd0; ou <= 3'd0; ok <= 2'd0; end
                    end
                    4'd2: begin                                           // origines : 3 produits partiels par attribut
                        if (ou == 3'd4 || (!gour && ou == 3'd1)) ph <= 4'd3;
                        else if (ok == 2'd0 && !(ddone[{ou[1:0], 1'b0}] & ddone[{ou[1:0], 1'b1}])) ;       // attend les 2 gradients
                        else begin
                            issue(1'b0, {TK_O, ou[1:0], ok});
                            if (ok == 2'd2) begin ok <= 2'd0; ou <= ou + 3'd1; end else ok <= ok + 2'd1;
                        end
                    end
                    default: begin                                        // attend la fin du pipeline
                        if (tg0 == 7'd0 && tg1 == 7'd0 && tg2 == 7'd0 && !fin_v) m <= M_R0;
                    end
                endcase
                // ---- début d'une ligne ----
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
                        nw <= ({7'd0, pp} + cn[7:0] + 8'd1) >> 1;
                        eo <= pp ^ cn[0];
                        fph <= ztest ? 2'd0 : 2'd1;
                        fs <= F_INIT;
                    end
                    F_INIT: begin
                        rem <= {1'b0, nw}; waddr <= fa[21:1];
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
                default: begin act <= 1'b0; m <= M_IDLE; end              // M_FIN
            endcase
        end
    end
endmodule
