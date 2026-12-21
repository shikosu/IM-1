// Banc de mise au point du moteur 2D (agent RTL, étape 5) : bus réel (pont du CPU) + im1gfx_core + modèle de puce à rafales.
// Lit  M5/cmds.hex (mots de commande), M5/init.hex (mémoire initiale), M5/exp.hex (attendu), M5/meta.hex (n_cmd, n_zone, cerr, pix256)
`timescale 1ns/1ps
`ifndef M5DIR
`define M5DIR "m"
`endif
`ifndef M5_TCORE
`define M5_TCORE 13.4680135
`endif
`ifndef M5_CORE_HZ
`define M5_CORE_HZ 74_250_000
`endif
`ifndef M5_TMAX
`define M5_TMAX 40_000_000
`endif
`ifndef M5_SEG
`define M5_SEG 1020
`endif
`ifndef M5_BURST
`define M5_BURST 64
`endif
module tb_m5rst;
    localparam real TCORE = `M5_TCORE;
    reg run = 1;
    reg clk = 0, clk_core = 0, clk_pg = 0;
    always #(39.6825397 / 2.0) if (run) clk = ~clk;
    initial begin #0.37; forever #(TCORE / 2.0) if (run) clk_core = ~clk_core; end
    initial begin #1.11; forever #(13.4761 / 2.0) if (run) clk_pg = ~clk_pg; end
    reg rst_n = 0, rst_loc_n = 0, bclk_en = 0;
    reg start_rd = 0, start_wr = 0;
    reg [15:0] addr = 0, wdata = 0;
    wire stall, rfail, on_bus; wire [15:0] rdata; wire [1:0] stat;
    wire req_o, we_o, ad_oe; wire [7:0] ad_o; wire ack_cpu, rdy_n_cpu;
    tri1 [7:0] bus_cpu;
    im1r_gbridge #(.RX_NEG(1), .GTIMEOUT(1023), .FIFO_D(8)) br (
        .clk(clk), .rst_n(rst_n), .start_rd(start_rd), .start_wr(start_wr), .addr(addr), .wdata(wdata),
        .stall(stall), .rdata(rdata), .rfail(rfail), .stat(stat), .stat_clr(1'b0), .bus_free(1'b1), .on_bus(on_bus),
        .req_o(req_o), .we_o(we_o), .ad_o(ad_o), .ad_oe(ad_oe), .ad_i(bus_cpu), .ack_i(ack_cpu), .rdy_n_i(rdy_n_cpu));
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;
    wire bclk_src = bclk_en & ~clk;
    wire g_clk, g_rst_n, g_req, g_we;
    assign #(3.0) g_clk = bclk_src; assign #(4.0) g_rst_n = rst_n; assign #(4.0) g_req = req_o; assign #(4.0) g_we = we_o;
    wire [7:0] cpu_drv_at_g; assign #(4.0) cpu_drv_at_g = cpu_drv;
    tri1 [7:0] bus_g; assign bus_g = cpu_drv_at_g;
    wire [7:0] g_ad_o; wire g_ad_oe, g_ack, g_rdy_n;
    wire [7:0] g_drv = g_ad_oe ? g_ad_o : 8'hzz;
    assign bus_g = g_drv;
    wire sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
    wire [10:0] sd_addr; wire [1:0] sd_ba; wire [3:0] sd_dqm; wire [31:0] sd_dq_o;
    reg [31:0] sd_dq_i = 32'hz;
    im1gfx_core #(.VIDEO_720P(`M5_720), .SIM_PETIT(`M5_PETIT), .CORE_HZ(`M5_CORE_HZ), .FONT_HEX("font_ref.hex"),
                  .SDCAL_INIT(3'b100), .SELFTEST_WORDS(64), .MOT_BURST(`M5_BURST)) g (
        .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
        .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
        .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n), .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
        .tmds_r(), .tmds_g(), .tmds_b(), .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm), .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .leds());
    defparam g.u_moteur.SEG_MAX = `M5_SEG;
    wire [7:0] g_drv_at_cpu; assign #(4.0) g_drv_at_cpu = g_drv;
    assign bus_cpu = g_drv_at_cpu;
    assign #(4.0) ack_cpu = g_ack; assign #(4.0) rdy_n_cpu = g_rdy_n;
    wire chip_clk; assign #(1.0) chip_clk = ~clk_core;
    reg c_cke = 1, c_cs_n = 1, c_ras_n = 1, c_cas_n = 1, c_we_n = 1;
    reg [10:0] c_addr = 0; reg [1:0] c_ba = 0; reg [3:0] c_dqm = 4'hF; reg [31:0] c_dq_t = 32'hz;
    always @(sd_cke) c_cke <= #1 sd_cke;
    always @(sd_cs_n) c_cs_n <= #1 sd_cs_n;
    always @(sd_ras_n) c_ras_n <= #1 sd_ras_n;
    always @(sd_cas_n) c_cas_n <= #1 sd_cas_n;
    always @(sd_we_n) c_we_n <= #1 sd_we_n;
    always @(sd_addr) c_addr <= #1 sd_addr;
    always @(sd_ba) c_ba <= #1 sd_ba;
    always @(sd_dqm) c_dqm <= #1 sd_dqm;
    always @(sd_dq_oe or sd_dq_o) c_dq_t <= #1 (sd_dq_oe ? sd_dq_o : 32'hz);
    tri [31:0] dq_chip; assign dq_chip = c_dq_t;
    always @(dq_chip) sd_dq_i <= #1 dq_chip;
    em638325_rafale m (.clk(chip_clk), .cke(c_cke), .cs_n(c_cs_n), .ras_n(c_ras_n), .cas_n(c_cas_n), .we_n(c_we_n),
                       .dqm(c_dqm), .ba(c_ba), .a(c_addr), .dq(dq_chip));

    integer errs = 0, cyc = 0, last_req = -10, stall_cycles;
    always @(negedge clk) cyc = cyc + 1;
    task fail(input [8*80-1:0] what); begin errs = errs + 1; if (errs < 30) $display("  ERREUR %0s (t=%0t)", what, $time); end endtask
    reg hung = 0;
    task acc(input w, input [15:0] a, input [15:0] wd, output [15:0] rdv);
        if (hung) rdv = 0;
        else begin
            @(negedge clk);
            while (cyc - last_req < 3) @(negedge clk);
            start_rd = !w; start_wr = w; addr = a; wdata = wd; last_req = cyc;
            @(negedge clk); start_rd = 0; start_wr = 0;
            #1 stall_cycles = 1;
            while (stall && stall_cycles < 100000) begin @(negedge clk); stall_cycles = stall_cycles + 1; end
            if (stall) begin fail("CPU bloque"); hung = 1; end
            rdv = rdata;
        end
    endtask
    reg [15:0] rd;
    task wr(input [15:0] a, input [15:0] v); acc(1, a, v, rd); endtask
    function [15:0] peek16(input [21:0] a);
        reg [31:0] w;
        begin w = m.mem[{a[10:9], a[21:11], a[8:1]}]; peek16 = a[0] ? w[31:16] : w[15:0]; end
    endfunction
    task chip_put(input [21:0] a, input [15:0] v);
        reg [20:0] ix; reg [31:0] w;
        begin ix = {a[10:9], a[21:11], a[8:1]}; w = m.mem[ix]; if (a[0]) w[31:16] = v; else w[15:0] = v; m.mem[ix] = w; end
    endtask
    localparam [15:0] A_STAT = 16'hF0A1, A_FREE = 16'hF0A2, A_CMD = 16'hF0A3, A_PIX = 16'hF0B1, A_CERR = 16'hF0B2, A_LOST = 16'hF0B3;
    reg [15:0] cmds [0:131071];
    reg [15:0] ini  [0:65535];
    reg [15:0] exp  [0:65535];
    reg [31:0] meta [0:7];
    integer n_push = 0, n_lost = 0, n_hdr = 0;
    always @(posedge clk_core) begin if (g.u_moteur.f_push) n_push = n_push + 1; if (g.u_moteur.cmd_lost) n_lost = n_lost + 1; if (g.u_moteur.sh[2] && g.u_moteur.ishdr) n_hdr = n_hdr + 1; end
    integer ncmd, nzone, i, nbad, avail, t0, tmax;
    reg [15:0] s;
    task wait_idle;
        integer t;
        begin
            t = 0; s = 16'h0002;
            repeat (30) @(negedge clk);
            while ((s[1] || !s[2]) && t < 3000000 && !hung) begin acc(0, A_STAT, 0, s); t = t + 1; repeat (4) @(negedge clk); end
            if (s[1] || !s[2]) fail("moteur jamais au repos");
        end
    endtask

    task cmd(input [15:0] w); begin wr(A_CMD, w); end endtask
    integer nw0, nw1;
    initial begin
        #(300) rst_loc_n = 1; bclk_en = 1; #(400) rst_n = 1;
        t0 = 0; while (!stat[0] && t0 < 20000) begin @(negedge clk); t0 = t0 + 1; end
        repeat (50) @(negedge clk);
        s = 0; t0 = 0; while (!s[8] && t0 < 4000) begin acc(0, A_STAT, 0, s); t0 = t0 + 1; repeat (10) @(negedge clk); end
        for (i = 0; i < 4096; i = i + 1) chip_put(i, 16'h1111);
        // gros dessin : cible 640x360 en 0, CLEAR 0xAAAA (1,6 ms)
        cmd(16'h0100); cmd(0); cmd(0); cmd(640); cmd(360);
        cmd(16'h0201); cmd(16'hAAAA); cmd(0);
        cmd(16'h0300); cmd(0); cmd(0); cmd(5); cmd(5); cmd(16'h5555);
        repeat (250) @(negedge clk);
        acc(0, A_STAT, 0, s); if (!s[1]) fail("le moteur devrait etre occupe");
        $display("avant le reset : STAT = %h", s);
        rst_n = 0; repeat (30) @(negedge clk); rst_n = 1;
        t0 = 0; while (!stat[0] && t0 < 20000) begin @(negedge clk); t0 = t0 + 1; end
        repeat (50) @(negedge clk);
        acc(0, A_STAT, 0, s); if (s[1] || !s[2] || s[10]) fail("apres le reset : moteur occupe ou FIFO non vide");
        acc(0, A_FREE, 0, rd); if (rd !== 16'd1024) fail("FREE != 1024 apres le reset");
        repeat (400) @(negedge clk);
        // la mémoire : les mots effacés avant le reset valent AAAA, les autres 1111 ; rien de plus ne change plus
        nw0 = 0; for (i = 0; i < 4096; i = i + 1) if (peek16(i) === 16'hAAAA) nw0 = nw0 + 1;
        repeat (2000) @(negedge clk);
        nw1 = 0; for (i = 0; i < 4096; i = i + 1) if (peek16(i) === 16'hAAAA) nw1 = nw1 + 1;
        $display("mots effaces : %0d puis %0d (doit etre egal : le moteur est arrete)", nw0, nw1);
        if (nw0 != nw1) fail("le moteur a continue apres le reset");
        if (nw0 == 0 || nw0 >= 4000) fail("le reset n'est pas tombe au milieu du CLEAR");
        // les valeurs de reset : cible vide -> CLEAR sans effet, puis un dessin normal
        cmd(16'h0201); cmd(16'h7777); cmd(0);
        cmd(16'h0100); cmd(0); cmd(16'h2000); cmd(8); cmd(4);
        cmd(16'h0300); cmd(1); cmd(1); cmd(6); cmd(2); cmd(16'h0F0F);
        t0 = 0; s = 16'h0002; while ((s[1] || !s[2]) && t0 < 2000) begin acc(0, A_STAT, 0, s); t0 = t0 + 1; repeat (5) @(negedge clk); end
        if (peek16(0) === 16'h7777 || peek16(5) === 16'h7777) fail("CLEAR sur cible vide a ecrit");
        if (peek16(16'h2000 + 9) !== 16'h0F0F || peek16(16'h2000 + 14) !== 16'h0F0F || 1'b0) fail("FILL_RECT apres reset");
        if (peek16(16'h2000) === 16'h0F0F) fail("FILL_RECT deborde (0,0)");
        acc(0, A_CERR, 0, rd); if (rd !== 0) fail("CERR != 0");
        if (errs == 0) $display("OK rst"); else $display("ECHEC rst : %0d", errs);
        $finish;
    end
    initial begin #`M5_TMAX; $display("ECHEC : temps maximal"); $finish; end
endmodule
