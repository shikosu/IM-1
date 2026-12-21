// =============================================================================
//  tmds_gfx.v : encodeur TMDS de la CARTE GRAPHIQUE (rapport 16, étape 2)
// =============================================================================
//  FICHIER GÉNÉRÉ par outils/mk_gfx_copies.py à partir de im1_ref.v (section 6) : NE PAS L'ÉDITER ICI.
//  Seul le nom change (im1r_tmds_encoder -> im1gfx_tmds_encoder) ; le code est celui qui marche sur la carte CPU.
//  Corriger im1_ref.v, puis relancer : python3 outils/mk_gfx_copies.py
// =============================================================================
`timescale 1ns/1ps

// =============================================================================
// 6. Encodeur TMDS — identique au rapport 04 §3 (vérifié contre la norme DVI)
// =============================================================================
module im1gfx_tmds_encoder (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] d,          // composante couleur
    input  wire [1:0] c,          // {C1, C0} : {vsync, hsync} sur le canal bleu
    input  wire       de,         // 1 = pixel visible
    output reg  [9:0] q           // symbole de 10 bits
);
    // Étape 1 : minimisation des transitions (8 → 9 bits)
    wire [3:0] n1_d = d[0]+d[1]+d[2]+d[3]+d[4]+d[5]+d[6]+d[7];
    wire use_xnor = (n1_d > 4'd4) || (n1_d == 4'd4 && d[0] == 1'b0);
    wire [8:0] qm;
    assign qm[0] = d[0];
    genvar i;
    generate for (i = 1; i < 8; i = i + 1) begin : g_qm
        assign qm[i] = use_xnor ? ~(qm[i-1] ^ d[i]) : (qm[i-1] ^ d[i]);
    end endgenerate
    assign qm[8] = ~use_xnor;

    // Étape 2 : équilibrage DC (9 → 10 bits)
    wire [3:0] n1_qm = qm[0]+qm[1]+qm[2]+qm[3]+qm[4]+qm[5]+qm[6]+qm[7];
    wire signed [4:0] n1s  = {1'b0, n1_qm};
    wire signed [4:0] diff = n1s + n1s - 5'sd8;      // N1 - N0
    reg  signed [4:0] cnt;                           // disparité accumulée

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= 5'sd0; q <= 10'd0;
        end else if (!de) begin
            cnt <= 5'sd0;
            case (c)
                2'b00:   q <= 10'b1101010100;
                2'b01:   q <= 10'b0010101011;
                2'b10:   q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end else if (cnt == 0 || diff == 0) begin
            q   <= {~qm[8], qm[8], qm[8] ? qm[7:0] : ~qm[7:0]};
            cnt <= qm[8] ? cnt + diff : cnt - diff;
        end else if ((cnt > 0 && diff > 0) || (cnt < 0 && diff < 0)) begin
            q   <= {1'b1, qm[8], ~qm[7:0]};
            cnt <= cnt + (qm[8] ? 5'sd2 : 5'sd0) - diff;
        end else begin
            q   <= {1'b0, qm[8], qm[7:0]};
            cnt <= cnt - (qm[8] ? 5'sd0 : 5'sd2) + diff;
        end
    end
endmodule
