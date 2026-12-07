// =============================================================================
//  sim_stubs.v : remplaçants SIMULATION des primitives Gowin (rPLL, CLKDIV) pour simuler sdt_top avec Icarus
// =============================================================================
//  NE PAS ajouter au projet Gowin (il a ses propres primitives). rPLL : 27 MHz -> 126 MHz après un temps de
//  verrouillage ; CLKDIV : division par 5 (le premier front de sortie n'est pas celui de la vraie puce, sans importance ici).
`timescale 1ns/1ps
module rPLL (
    output reg CLKOUT, output reg LOCK, output CLKOUTP, output CLKOUTD, output CLKOUTD3,
    input RESET, input RESET_P, input CLKIN, input CLKFB, input [5:0] FBDSEL, input [5:0] IDSEL,
    input [5:0] ODSEL, input [3:0] PSDA, input [3:0] DUTYDA, input [3:0] FDLY
);
    parameter FCLKIN = "27"; parameter DYN_IDIV_SEL = "false"; parameter IDIV_SEL = 0; parameter DYN_FBDIV_SEL = "false";
    parameter FBDIV_SEL = 0; parameter DYN_ODIV_SEL = "false"; parameter ODIV_SEL = 8; parameter PSDA_SEL = "0000";
    parameter DYN_DA_EN = "false"; parameter DUTYDA_SEL = "1000"; parameter CLKOUT_FT_DIR = 1'b1; parameter CLKOUTP_FT_DIR = 1'b1;
    parameter CLKOUT_DLY_STEP = 0; parameter CLKOUTP_DLY_STEP = 0; parameter CLKFB_SEL = "internal"; parameter CLKOUT_BYPASS = "false";
    parameter CLKOUTP_BYPASS = "false"; parameter CLKOUTD_BYPASS = "false"; parameter DYN_SDIV_SEL = 2; parameter CLKOUTD_SRC = "CLKOUT";
    parameter CLKOUTD3_SRC = "CLKOUT"; parameter DEVICE = "GW2AR-18C";
    assign CLKOUTP = 1'b0; assign CLKOUTD = 1'b0; assign CLKOUTD3 = 1'b0;
    // f = 27 x (FBDIV_SEL + 1) / (IDIV_SEL + 1)  =>  periode en ns
    real half;
    initial begin
        CLKOUT = 1'b0; LOCK = 1'b0;
        half = 1000.0 / (27.0 * (FBDIV_SEL + 1) / (IDIV_SEL + 1)) / 2.0;
        #5000 LOCK = 1'b1;
    end
    always #(half) if (LOCK) CLKOUT = ~CLKOUT;
endmodule

module CLKDIV (input RESETN, input HCLKIN, output reg CLKOUT, input CALIB);
    parameter DIV_MODE = "2"; parameter GSREN = "false";
    integer n;
    initial begin CLKOUT = 1'b0; n = 0; end
    always @(posedge HCLKIN or negedge RESETN)
        if (!RESETN) begin n <= 0; CLKOUT <= 1'b0; end
        else begin
            n <= (n == 4) ? 0 : n + 1;
            CLKOUT <= (n == 4 || n == 0 || n == 1) ? 1'b1 : 1'b0;      // 5 fronts de 126 MHz par période ; rapport cyclique ~3/5
        end
endmodule
