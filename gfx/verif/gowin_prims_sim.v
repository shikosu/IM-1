// =============================================================================
//  Modèles de simulation des primitives Gowin utilisées par im1r_top (rPLL, CLKDIV, OSER10, TLVDS_OBUF)
//  pour les bancs tb_glink_sys / tb_glink_sys_absent (tb_glink.v).
//  Mêmes comportements que les modèles de tb_system_ref.v (lignes ~510-560), recopiés ici pour ne pas dépendre de ce
//  fichier (il ne compilait pas sous Icarus 13 au commit de départ : variables déclarées après usage).
//  NE PAS compiler avec tb_system_ref.v (modules en double).
// =============================================================================
`timescale 1ns/1ps

module rPLL (CLKOUT, LOCK, CLKOUTP, CLKOUTD, CLKOUTD3, RESET, RESET_P, CLKIN, CLKFB,
             FBDSEL, IDSEL, ODSEL, PSDA, DUTYDA, FDLY);
    output reg CLKOUT = 1'b0;
    output reg LOCK = 1'b0;
    output CLKOUTP, CLKOUTD, CLKOUTD3;
    input RESET, RESET_P, CLKIN, CLKFB;
    input [5:0] FBDSEL, IDSEL, ODSEL;
    input [3:0] PSDA, DUTYDA, FDLY;
    parameter FCLKIN = "27";
    parameter DYN_IDIV_SEL = "false";
    parameter IDIV_SEL = 0;
    parameter DYN_FBDIV_SEL = "false";
    parameter FBDIV_SEL = 0;
    parameter DYN_ODIV_SEL = "false";
    parameter ODIV_SEL = 8;
    parameter PSDA_SEL = "0000";
    parameter DYN_DA_EN = "false";
    parameter DUTYDA_SEL = "1000";
    parameter CLKOUT_FT_DIR = 1'b1;
    parameter CLKOUTP_FT_DIR = 1'b1;
    parameter CLKOUT_DLY_STEP = 0;
    parameter CLKOUTP_DLY_STEP = 0;
    parameter CLKFB_SEL = "internal";
    parameter CLKOUT_BYPASS = "false";
    parameter CLKOUTP_BYPASS = "false";
    parameter CLKOUTD_BYPASS = "false";
    parameter DYN_SDIV_SEL = 2;
    parameter CLKOUTD_SRC = "CLKOUT";
    parameter CLKOUTD3_SRC = "CLKOUT";
    parameter DEVICE = "GW2AR-18C";
    // f_CLKOUT = 27 MHz × (FBDIV_SEL + 1) / (IDIV_SEL + 1) (UG286 p.30 ; entrée supposée à 27 MHz)
    localparam real HALF_NS = 500.0 * (IDIV_SEL + 1) / (27.0 * (FBDIV_SEL + 1));
    initial #1000 LOCK = 1'b1;
    always #(HALF_NS) CLKOUT = ~CLKOUT;
    assign CLKOUTP = CLKOUT;
    assign CLKOUTD = 1'b0;
    assign CLKOUTD3 = 1'b0;
endmodule

module CLKDIV (CLKOUT, HCLKIN, RESETN, CALIB);
    output reg CLKOUT = 1'b0;
    input HCLKIN, RESETN, CALIB;
    parameter DIV_MODE = "5";
    parameter GSREN = "false";
    integer c = 0;
    always @(posedge HCLKIN) begin          // ÷5 : 3 fronts à 1, 2 à 0
        c = (c == 4) ? 0 : c + 1;
        CLKOUT <= (c < 3);
    end
endmodule

module OSER10 (Q, D0, D1, D2, D3, D4, D5, D6, D7, D8, D9, PCLK, FCLK, RESET);
    output reg Q = 1'b0;
    input D0, D1, D2, D3, D4, D5, D6, D7, D8, D9, PCLK, FCLK, RESET;
    parameter GSREN = "false";
    parameter LSREN = "true";
    reg [9:0] hold = 10'd0, sh = 10'd0;
    integer idx = 0;
    always @(posedge PCLK) hold <= {D9, D8, D7, D6, D5, D4, D3, D2, D1, D0};
    always @(FCLK) begin                    // DDR : un bit à chaque front de FCLK
        if (idx == 0) sh = hold;
        Q <= sh[idx];
        idx = (idx == 9) ? 0 : idx + 1;
    end
endmodule

module TLVDS_OBUF (O, OB, I);
    output O, OB;
    input I;
    assign O = I;
    assign OB = ~I;
endmodule
