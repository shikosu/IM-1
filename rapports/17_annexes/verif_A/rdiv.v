// Prototype (NON integre a la carte) : diviseur partage q = floor(N*2^20/den) mod 2^37, exact.
// 1/den (table 1024x17 + 1 Newton-Raphson), puis 4 chiffres de 13 bits, 1 correction au plus, 4 contextes entrelaces.
// Interface : den_start/den ; puis (quand ready) in_valid/in_ready, mag = N<0 ? ~N : N, neg ; out_valid/q dans l'ordre d'entree.
`timescale 1ns/1ps
module im1gfx_rdiv (
    input  wire        clk, rst_n,
    input  wire        den_start,          // seulement quand aucune division n'est en cours
    input  wire [31:0] den,                // 1 <= den <= 2^32-1
    output reg         ready,              // reciproque prete
    input  wire        in_valid,
    output wire        in_ready,
    input  wire [31:0] mag,
    input  wire        neg,
    output reg         out_valid,
    output reg  [36:0] q
);
    // ---- preparation : 1 cycle par etape (chaine a un seul 1) ----
    reg  [6:0]  pp;                        // etapes apres den_start
    reg  [31:0] dreg, Dn;
    reg  [4:0]  s;
    reg  [51:0] mask;                      // (2^20-1) << s
    reg  [16:0] R0;
    reg  [17:0] R;
    // ---- lzc(den) ----
    function [4:0] lzc; input [31:0] x; integer k; begin
        lzc = 5'd31; for (k = 0; k < 32; k = k + 1) if (x[k]) lzc = 31 - k; end
    endfunction
    // ---- decaleur 32 -> 63 bits : 2 MULT18X18 (x * 2^s[3:0]) puis multiplexeur s[4] ----
    reg  [15:0] pw;                        // one-hot 2^s[3:0]
    wire [31:0] sh_in = pp[0] ? dreg : pp[2] ? 32'h000FFFFF : mag;
    reg  [31:0] ml, mh;                    // produits (registre de sortie du DSP)
    always @(posedge clk) begin ml <= sh_in[15:0] * pw; mh <= sh_in[31:16] * pw; end
    wire [47:0] p48 = {16'd0, ml} | {mh, 16'd0};        // bits disjoints : OU
    wire [62:0] sh_out = s[4] ? {p48[46:0], 16'd0} : {15'd0, p48};
    // ---- table : 1/x, 1024 x 17 (BSRAM) ----
    reg  [16:0] rom [0:1023];
    integer i; initial for (i = 0; i < 1024; i = i + 1) rom[i] = (1 << 27) / (1025 + i);
    always @(posedge clk) R0 <= rom[Dn[30:21]];
    // ---- multiplieur A (18 x 18 non signe) : Newton-Raphson puis estimation du chiffre ----
    wire [17:0] dh = {1'b0, Dn[31:15]} + 18'd1;
    reg  [35:0] ma;                        // produit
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
        if (pp[1]) Dn <= sh_out[31:0];                                   // pp[0] : produits de den
        if (pp[3]) mask <= sh_out[51:0];                                 // pp[2] : produits de 0xFFFFF
        if (pp[6]) R <= {1'b0, R0} + {10'd0, ma[34:27]};
    end
    // ---- anneau de 4 contextes : 4 etages, 1 chiffre par tour, 4 tours ----
    reg         v0, v1, v2, v3, n0, n1, n2, n3;
    reg  [1:0]  c0, c1, c2, c3;
    reg  [31:0] r0, r1, r2;
    reg  [51:0] y0, y1, y2, y3;            // chiffres restants (poids forts) puis quotient (poids faibles)
    reg  [12:0] q2, q3;
    reg  [33:0] d3;
    wire [12:0] qh = ma[32:20];
    reg  [28:0] plo, phi;                  // qh * Dn en 2 MULT18X18
    always @(posedge clk) begin plo <= qh * Dn[15:0]; phi <= qh * Dn[31:16]; end
    wire [33:0] prod = {5'd0, plo} + {phi[17:0], 16'd0};
    wire [34:0] dm   = {1'b0, d3} - {3'd0, Dn};
    wire        c    = ~dm[34];
    wire [31:0] rn   = c ? dm[31:0] : d3[31:0];
    wire [12:0] dig  = q3 + {12'd0, c};
    wire [51:0] yn   = {y3[38:0], dig};
    wire        fin  = v3 & (c3 == 2'd3);
    // chargement : 1 cycle de produits, puis entree dans l'anneau
    reg         lv, ln;
    wire        slot_libre_apres = ~v2 | (c2 == 2'd3);      // ce contexte sera en S3 au cycle suivant
    assign in_ready = ready & slot_libre_apres;
    wire        acc = in_valid & in_ready;
    wire        keep = v3 & ~fin;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin v0 <= 0; v1 <= 0; v2 <= 0; v3 <= 0; lv <= 0; out_valid <= 0; end
        else begin
            lv <= acc;
            v0 <= keep | lv; v1 <= v0; v2 <= v1; v3 <= v2;
            out_valid <= fin;
        end
    always @(posedge clk) begin
        if (acc) ln <= neg;
        // entree / recirculation
        r0 <= lv ? {1'b0, sh_out[62:32]} : rn;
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
