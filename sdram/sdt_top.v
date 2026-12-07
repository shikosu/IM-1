// =============================================================================
//  sdt_top.v : sommet du bitstream de test SDRAM pour la Tang Nano 20K (phase M3, rapport 08)
// =============================================================================
//  Ce n'est PAS l'IM-1 : un projet à part, qui ne contient que l'auto-test (sdt_selftest) branché
//  sur le contrôleur (im1r_sdram). On l'envoie en SRAM (pas en flash) : l'IM-1 de la carte n'est donc pas
//  effacé, un redémarrage de la carte le remet.
//
//  Horloge : 27 MHz -> rPLL (126 MHz) -> CLKDIV /5 -> 25,2 MHz, exactement comme im1r_top (rapport 08, D7).
//  L'horloge de la puce SDRAM est l'inverse de 25,2 MHz (paramètre SDCLK_INV).
//
//  Ports SDRAM : noms RÉSERVÉS par Gowin (O_sdram_*, IO_sdram_dq). Le compilateur les relie tout seul à la
//  puce qui est dans le boîtier ; il ne faut ni les mettre dans le .cst, ni les renommer.
//
//  Résultats : 6 LEDs (voir sdt_selftest.v) et le câble USB-C (UART 115 200 bauds, 8N1), par exemple :
//      screen /dev/cu.usbmodemXXXX 115200       (Mac ; le BL616 expose 2 ports, essayer l'autre si rien ne sort)
//  S1 = reset du test.
// =============================================================================
module sdt_top #(
    parameter integer ADDR_BITS = 22,                 // 22 = 8 Mo en entier
    parameter integer RET_CYC   = 1_512_000_000,      // attente de rétention : 60 s à 25,2 MHz
    parameter integer SDCLK_INV = 1                   // 1 : la puce reçoit l'horloge inversée (D7) ; 0 : non inversée
) (
    input  wire        clk27,                         // quartz 27 MHz (broche 4)
    input  wire        s1,                            // bouton S1 = reset (actif haut)
    output wire [5:0]  led_n,                         // LEDs actives à l'état bas
    output wire        uart_tx,                       // vers le BL616 (USB-C de la carte)
    // ---- SDRAM intégrée (noms réservés Gowin) ----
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
    // ---------------- PLL : 27 MHz -> 126 MHz (mêmes paramètres que im1r_top) ----------------
    wire clk_ser, lock1;
    rPLL pll_main (
        .CLKOUT(clk_ser), .LOCK(lock1), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clk27), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    defparam pll_main.FCLKIN = "27";
    defparam pll_main.DYN_IDIV_SEL = "false";
    defparam pll_main.IDIV_SEL = 2;
    defparam pll_main.DYN_FBDIV_SEL = "false";
    defparam pll_main.FBDIV_SEL = 13;
    defparam pll_main.DYN_ODIV_SEL = "false";
    defparam pll_main.ODIV_SEL = 4;
    defparam pll_main.PSDA_SEL = "0000";
    defparam pll_main.DYN_DA_EN = "true";
    defparam pll_main.DUTYDA_SEL = "1000";
    defparam pll_main.CLKOUT_FT_DIR = 1'b1;
    defparam pll_main.CLKOUTP_FT_DIR = 1'b1;
    defparam pll_main.CLKOUT_DLY_STEP = 0;
    defparam pll_main.CLKOUTP_DLY_STEP = 0;
    defparam pll_main.CLKFB_SEL = "internal";
    defparam pll_main.CLKOUT_BYPASS = "false";
    defparam pll_main.CLKOUTP_BYPASS = "false";
    defparam pll_main.CLKOUTD_BYPASS = "false";
    defparam pll_main.DYN_SDIV_SEL = 2;
    defparam pll_main.CLKOUTD_SRC = "CLKOUT";
    defparam pll_main.CLKOUTD3_SRC = "CLKOUT";
    defparam pll_main.DEVICE = "GW2AR-18C";

    // ---------------- 126 MHz / 5 = 25,2 MHz ----------------
    wire clk_pix;
    CLKDIV u_clkdiv (.RESETN(lock1), .HCLKIN(clk_ser), .CLKOUT(clk_pix), .CALIB(1'b1));
    defparam u_clkdiv.DIV_MODE = "5";
    defparam u_clkdiv.GSREN = "false";

    // ---------------- Reset synchronisé : PLL verrouillée ET S1 relâché ----------------
    wire sys_ok = lock1 & ~s1;
    reg [1:0] rp;
    always @(posedge clk_pix or negedge sys_ok)
        if (!sys_ok) rp <= 2'b00; else rp <= {rp[0], 1'b1};
    wire rst_n = rp[1];

    // ---------------- Contrôleur + auto-test ----------------
    wire        req, req_we, busy, init_done;
    wire [21:0] req_addr;
    wire [15:0] req_wdata, rdata;
    wire [1:0]  rd_extra;
    wire [5:0]  leds;
    wire [31:0] dq_o, dq_i;
    wire        dq_oe;

    im1r_sdram #(.CLK_HZ(25_200_000), .SDCLK_INV(SDCLK_INV)) u_sdram (
        .clk(clk_pix), .rst_n(rst_n),
        .req(req), .req_we(req_we), .req_addr(req_addr), .req_wdata(req_wdata),
        .busy(busy), .rdata(rdata), .init_done(init_done), .rd_extra(rd_extra),
        .sd_cke(O_sdram_cke), .sd_cs_n(O_sdram_cs_n), .sd_ras_n(O_sdram_ras_n), .sd_cas_n(O_sdram_cas_n),
        .sd_we_n(O_sdram_wen_n), .sd_addr(O_sdram_addr), .sd_ba(O_sdram_ba), .sd_dqm(O_sdram_dqm),
        .sd_dq_i(dq_i), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe)
    );

    sdt_selftest #(.ADDR_BITS(ADDR_BITS), .RET_CYC(RET_CYC), .UART_CPB(219)) u_test (
        .clk(clk_pix), .rst_n(rst_n),
        .req(req), .req_we(req_we), .req_addr(req_addr), .req_wdata(req_wdata),
        .busy(busy), .rdata(rdata), .init_done(init_done), .rd_extra(rd_extra),
        .leds(leds), .uart_tx(uart_tx)
    );

    assign led_n = ~leds;

    // ---------------- Bus de données bidirectionnel + horloge de la puce ----------------
    assign IO_sdram_dq = dq_oe ? dq_o : 32'bz;
    assign dq_i        = IO_sdram_dq;
    assign O_sdram_clk = (SDCLK_INV != 0) ? ~clk_pix : clk_pix;
endmodule
