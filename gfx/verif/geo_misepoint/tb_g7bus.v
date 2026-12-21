// Banc de MISE AU POINT (pas un banc officiel) de la géométrie 3D par le BUS, étape 7 : pont du CPU + carte graphique complète
// (im1gfx_core : registres, moteur + géométrie + triangle, SDRAM) + modèle de puce à rafales. Les mots de commande (SET_VIEW,
// SET_MATRIX, VERTEX, TRI, ...) sont écrits dans GFX_CMD (0xF0A3) avec contrôle de flux par GFX_FREE ; à la fin on compare la SDRAM
// au modèle gfx_model.Moteur(mem, tri_2d=True, geo=True) et on lit GFX_REJ (rejets du triangle + rejets du cache), GFX_PIX, GFX_CERR.
// Lit <G7DIR>/cmds.hex, init.hex, exp.hex, meta.hex (produits par gen_sys.py ; meta[5] = décalage de la zone en A16).
`timescale 1ns/1ps
`ifndef G7DIR
`define G7DIR "build/geo7/mix_1"
`endif
`ifndef G7_TCORE
`define G7_TCORE 13.4680135
`endif
`ifndef G7_CORE_HZ
`define G7_CORE_HZ 74_250_000
`endif
`ifndef G7_TMAX
`define G7_TMAX 400_000_000
`endif
`ifndef G7_SEG
`define G7_SEG 1020
`endif
`ifndef G7_BURST
`define G7_BURST 64
`endif
module tb_g7bus;
    localparam real TCORE = `G7_TCORE;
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
    im1gfx_core #(.VIDEO_720P(`G7_720), .SIM_PETIT(`G7_PETIT), .CORE_HZ(`G7_CORE_HZ), .FONT_HEX("font_ref.hex"),
                  .SDCAL_INIT(3'b100), .SELFTEST_WORDS(64), .MOT_BURST(`G7_BURST)) g (
        .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
        .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
        .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n), .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
        .tmds_r(), .tmds_g(), .tmds_b(), .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm), .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .leds());
    defparam g.u_moteur.SEG_MAX = `G7_SEG;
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
    reg [15:0] ini  [0:1048575];
    reg [15:0] exp  [0:1048575];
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
    initial begin
        $readmemh({`G7DIR, "/cmds.hex"}, cmds); $readmemh({`G7DIR, "/init.hex"}, ini);
        $readmemh({`G7DIR, "/exp.hex"}, exp); $readmemh({`G7DIR, "/meta.hex"}, meta);
        ncmd = meta[0]; nzone = meta[1];
        #(300) rst_loc_n = 1; bclk_en = 1; #(400) rst_n = 1;
        t0 = 0; while (!stat[0] && t0 < 20000) begin @(negedge clk); t0 = t0 + 1; end
        repeat (50) @(negedge clk);
        // attendre la fin de l'auto-test (init de la puce)
        s = 0; t0 = 0; while (!s[8] && t0 < 4000) begin acc(0, A_STAT, 0, s); t0 = t0 + 1; repeat (10) @(negedge clk); end
        if (!s[8]) fail("auto-test");
        acc(0, A_STAT, 0, s); if (s[1] || !s[2]) fail("STAT repos initial");
        acc(0, A_FREE, 0, s); if (s !== 16'd1024) begin errs = errs + 1; $display("  FREE initial = %0d", s); end
        $display("pret t=%0t", $time);
        for (i = 0; i < nzone; i = i + 1) chip_put(i + meta[5][21:0], ini[i]);
        avail = 0;
        for (i = 0; i < ncmd; i = i + 1) begin
            while (avail == 0 && !hung) begin acc(0, A_FREE, 0, rd); avail = rd; end
            wr(A_CMD, cmds[i]); avail = avail - 1;
        end
        $display("cmds envoyees t=%0t", $time);
        wait_idle;
        $display("idle t=%0t", $time);
        nbad = 0;
        for (i = 0; i < nzone; i = i + 1)
            if (peek16(i + meta[5][21:0]) !== exp[i]) begin
                nbad = nbad + 1;
                if (nbad <= 12) $display("  mem[%0d] (A16 %h) = %h, attendu %h", i, i + meta[5][21:0], peek16(i + meta[5][21:0]), exp[i]);
            end
        if (nbad) begin errs = errs + 1; $display("  %0d mots faux", nbad); end
        acc(0, A_CERR, 0, rd); if (rd !== meta[2][15:0]) begin errs = errs + 1; $display("  CERR = %0d, attendu %0d", rd, meta[2]); end
        acc(0, A_PIX, 0, rd);  if (rd !== meta[3][15:0]) begin errs = errs + 1; $display("  PIX = %0d, attendu %0d", rd, meta[3]); end
        acc(0, 16'hF0B0, 0, rd); if (rd !== meta[4][15:0]) begin errs = errs + 1; $display("  GFX_REJ = %0d, attendu %0d", rd, meta[4]); end
        acc(0, 16'hF0B0, 0, rd); if (rd !== 0) begin errs = errs + 1; $display("  GFX_REJ pas remis a 0 apres lecture : %0d", rd); end
        acc(0, A_PIX, 0, rd); if (rd !== 0) begin errs = errs + 1; $display("  PIX pas remis a 0 : %0d", rd); end
        acc(0, A_LOST, 0, rd); if (rd !== 0) begin errs = errs + 1; $display("  LOST = %0d", rd); end
        acc(0, A_STAT, 0, s);  if (s[10] || s[1] || !s[2]) begin errs = errs + 1; $display("  STAT final = %h", s); end
        $display("temps simule du dessin : cmds %0d mots", ncmd);
        if (errs == 0) $display("OK geo7 (bus)"); else $display("ECHEC geo7 (bus) : %0d erreurs", errs);
        $finish;
    end
    initial begin #`G7_TMAX; $display("ECHEC : temps maximal depasse (push=%0d lost=%0d ncmd=%0d sh=%h fcnt=%0d hdr=%h geo_busy=%b)", n_push, n_lost, ncmd, g.u_moteur.sh, g.u_moteur.fcnt, g.u_moteur.hdr, g.u_moteur.geo_busy); $finish; end
endmodule
