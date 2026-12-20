// =============================================================================
//  gfx_top480.v : sommet 640×480 de la CARTE GRAPHIQUE (rapport 16 §8.1)
// =============================================================================
//  gw_sh ne sait pas changer un paramètre du module de tête : pour le bitstream 480p, ce sommet contient simplement
//  im1gfx_top avec VIDEO_720P = 0 (rPLL n°1 : 126 MHz, clk_pix 25,2 MHz ; balayage et synchros comme la carte CPU).
//  Mêmes ports, même brochage (gfx_ref.cst) ; timing : gfx_ref480.sdc ; synthèse : gfx/build_gfx480.tcl.
//  CORE_HZ et SELFTEST_WORDS sont passés tels quels (valeurs par défaut pour le bitstream ; les bancs les changent).
// =============================================================================
`timescale 1ns/1ps

module im1gfx_top480 #(
    parameter CORE_HZ        = 74_250_000,
    parameter SELFTEST_WORDS = 2_097_152,
    parameter SDCAL_INIT     = 3'b100         // réglage de capture des lectures au reset local (voir im1gfx_top)
) (
    input  wire        clk27,
    input  wire        s1,
    output wire [5:0]  led_n,
    output wire        ws2812,
    input  wire        bus_clk,
    input  wire        bus_rst_n,
    input  wire        bus_we,
    inout  wire [7:0]  bus_ad,
    input  wire        bus_req,
    output wire        bus_ack,
    output wire        bus_rdy_n,
    output wire        tmds_clk_p, tmds_clk_n,
    output wire [2:0]  tmds_d_p, tmds_d_n,
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm,
    inout  wire [31:0] IO_sdram_dq
);
    im1gfx_top #(.VIDEO_720P(0), .CORE_HZ(CORE_HZ), .SELFTEST_WORDS(SELFTEST_WORDS),
                    .SDCAL_INIT(SDCAL_INIT)) u_top (
        .clk27(clk27), .s1(s1), .led_n(led_n), .ws2812(ws2812),
        .bus_clk(bus_clk), .bus_rst_n(bus_rst_n), .bus_we(bus_we), .bus_ad(bus_ad),
        .bus_req(bus_req), .bus_ack(bus_ack), .bus_rdy_n(bus_rdy_n),
        .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n), .tmds_d_p(tmds_d_p), .tmds_d_n(tmds_d_n),
        .O_sdram_clk(O_sdram_clk), .O_sdram_cke(O_sdram_cke), .O_sdram_cs_n(O_sdram_cs_n),
        .O_sdram_cas_n(O_sdram_cas_n), .O_sdram_ras_n(O_sdram_ras_n), .O_sdram_wen_n(O_sdram_wen_n),
        .O_sdram_addr(O_sdram_addr), .O_sdram_ba(O_sdram_ba), .O_sdram_dqm(O_sdram_dqm), .IO_sdram_dq(IO_sdram_dq)
    );
endmodule
