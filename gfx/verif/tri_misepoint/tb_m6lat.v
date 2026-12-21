// Banc de mise au point du moteur 2D (agent RTL, étape 5) : bus réel (pont du CPU) + im1gfx_core + modèle de puce à rafales.
// Lit  M6/cmds.hex (mots de commande), M6/init.hex (mémoire initiale), M6/exp.hex (attendu), M6/meta.hex (n_cmd, n_zone, cerr, pix256)
`timescale 1ns/1ps
`ifndef M6DIR
`define M6DIR "m"
`endif
`ifndef M6_TCORE
`define M6_TCORE 13.4680135
`endif
`ifndef M6_CORE_HZ
`define M6_CORE_HZ 74_250_000
`endif
`ifndef M6_TMAX
`define M6_TMAX 40_000_000
`endif
`ifndef M6_SEG
`define M6_SEG 1020
`endif
`ifndef M6_BURST
`define M6_BURST 64
`endif
module tb_m6lat;
    localparam real TCORE = `M6_TCORE;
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
    im1gfx_core #(.VIDEO_720P(`M6_720), .SIM_PETIT(`M6_PETIT), .CORE_HZ(`M6_CORE_HZ), .FONT_HEX("font_ref.hex"),
                  .SDCAL_INIT(3'b100), .SELFTEST_WORDS(64), .MOT_BURST(`M6_BURST)) g (
        .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
        .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
        .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n), .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
        .tmds_r(), .tmds_g(), .tmds_b(), .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm), .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .leds());
    defparam g.u_moteur.SEG_MAX = `M6_SEG;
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
    reg [15:0] cmds [0:131071];
    integer ncmd = `M6_NC;

    localparam [15:0] A_STAT = 16'hF0A1, A_FREE = 16'hF0A2, A_CMD = 16'hF0A3, A_PIX = 16'hF0B1, A_CERR = 16'hF0B2, A_LOST = 16'hF0B3,
                      A_WIN = 16'hF0A8, A_DISP = 16'hF0A9, A_BH = 16'hF0AA, A_BL = 16'hF0AB, A_W = 16'hF0AC, A_H = 16'hF0AD;
    // ---- compteur du temps d'exécution du moteur (hors lecture de la FIFO) ----
    integer exec_cyc = 0, busy_cyc = 0, tot_cyc = 0, tri_cyc = 0;
    always @(posedge clk_core) begin
        if (!(g.u_moteur.sh[0] | g.u_moteur.sh[1] | g.u_moteur.sh[2])) exec_cyc = exec_cyc + 1;
        if (g.u_moteur.busy) busy_cyc = busy_cyc + 1;
        tot_cyc = tot_cyc + 1; if (g.tri_busy) tri_cyc = tri_cyc + 1;
    end
    integer avail = 0;
    task cmd(input [15:0] w); begin while (avail == 0 && !hung) begin acc(0, A_FREE, 0, rd); avail = rd; end wr(A_CMD, w); avail = avail - 1; end endtask
    reg [15:0] s;
    task wait_idle;
        integer t;
        begin
            t = 0; s = 16'h0002; repeat (30) @(negedge clk);
            while ((s[1] || !s[2]) && t < 3000000 && !hung) begin acc(0, A_STAT, 0, s); t = t + 1; repeat (4) @(negedge clk); end
            if (s[1] || !s[2]) fail("moteur jamais au repos");
        end
    endtask
    task settarget(input [1:0] p, input [21:0] b, input [15:0] w, input [15:0] h);
        begin cmd({8'h01, 6'd0, p}); cmd({10'd0, b[21:16]}); cmd(b[15:0]); cmd(w); cmd(h); end endtask
    task measure(input [8*20-1:0] nom, input integer pixels);
        integer e0;
        begin
            wait_idle; e0 = exec_cyc;
            case (nom)
                default: ;
            endcase
        end
    endtask
    integer e_start;
    task begin_m; begin wait_idle; e_start = exec_cyc; end endtask
    task end_m(input [8*24-1:0] nom, input integer pixels);
        integer e;
        begin
            wait_idle; e = exec_cyc - e_start;
            $display("  PERF %0s : %0d cycles pour %0d pixels = %0d.%02d cycles/pixel", nom, e, pixels, e / pixels, ((e * 100) / pixels) % 100);
        end
    endtask
    // ---- martelage de la fenêtre ----
    integer h_lat_max = 0, h_lat_n = 0, h_lat_sum = 0, h_nr = 0, h_bad = 0, h_iso_max = 0, h_iso_n = 0, l0_max = 0, h_w16max = 0, hp_cur = -1;
    integer seed = 12345;
    reg [15:0] hp_v [0:127]; reg [21:0] hp_a [0:127]; reg hp_k [0:127];
    reg [15:0] h_v;
    task hp_bank(input integer p);
        begin if (hp_cur != hp_a[p][21:12]) begin wr(A_WIN, {6'd0, hp_a[p][21:12]}); hp_cur = hp_a[p][21:12]; end end endtask
    task hp_w(input integer p, input [15:0] v);
        begin hp_bank(p); wr(16'hE000 + hp_a[p][11:0], v); hp_v[p] = v; hp_k[p] = 1; end endtask
    task hp_r(input integer p);
        reg [15:0] ex;
        begin
            hp_bank(p);
            acc(0, 16'hE000 + hp_a[p][11:0], 16'h0000, h_v);
            ex = hp_k[p] ? hp_v[p] : peek16(hp_a[p]);
            if (h_v !== ex) begin h_bad = h_bad + 1; if (h_bad <= 3) $display("    fenetre: A16 %h lu %h attendu %h", hp_a[p], h_v, ex); end
            h_nr = h_nr + 1; h_lat_sum = h_lat_sum + stall_cycles; h_lat_n = h_lat_n + 1;
            if (stall_cycles > h_lat_max) h_lat_max = stall_cycles;
        end
    endtask
    task hp_riso(input integer p);
        begin repeat (60 + ({$random(seed)} % 260)) @(negedge clk); hp_r(p); h_iso_n = h_iso_n + 1; if (stall_cycles > h_iso_max) h_iso_max = stall_cycles; end endtask
    task hp_op;
        integer q, i, j, k; reg [15:0] v;
        begin
            q = $random(seed) & 15; i = {$random(seed)} % 128; j = {$random(seed)} % 128; v = $random(seed);
            case (q)
                0, 1, 2, 3: begin hp_w(i, v); hp_r(i); end
                4, 5:       begin hp_riso(i); end
                6, 7:       begin hp_w(i, v); hp_w(j, ~v); hp_r(j); hp_r(i); end
                8, 9, 10:   begin for (k = 0; k < 24; k = k + 1) hp_w((i + k) % 128, v + k); hp_r((i + 23) % 128); end
                default:    begin hp_riso(i); hp_r(j); end
            endcase
        end
    endtask
    always @(posedge g.late_flag) $display("  LATE t=%0t tri_busy=%b tri.m=%0d py=%0d fph=%0d cyc=%0d", $time, g.tri_busy, g.u_tri.m, g.u_tri.py, g.u_tri.fph, cyc);
    integer ii;
    initial begin
        $readmemh({`M6DIR, "/cmds.hex"}, cmds);
        #(300) rst_loc_n = 1; bclk_en = 1; #(400) rst_n = 1;
        ii = 0; while (!stat[0] && ii < 20000) begin @(negedge clk); ii = ii + 1; end
        repeat (50) @(negedge clk);
        s = 0; ii = 0; while (!s[8] && ii < 4000) begin acc(0, A_STAT, 0, s); ii = ii + 1; repeat (10) @(negedge clk); end
        for (ii = 0; ii < 128; ii = ii + 1) begin
            hp_a[ii] = {2'b01, 4'd0, 4'd0 + ii[1:0], 12'd0} ^ ({$random(seed)} & 22'hFFF) ^ ((ii < 64) ? 22'h0 : {$random(seed)} & 22'hFF000);
            hp_a[ii][21:20] = 2'b01; hp_k[ii] = 0; hp_v[ii] = 0;
        end
        // ================= phase A : débit, affichage hérité (aucun accès SDRAM du balayage) =================
        // surfaces : cible 640x360 en 0x200000, source 640x360 en 0x280000
`ifndef M6_SKIPA
        settarget(0, 22'h200000, 640, 360); settarget(2, 22'h280000, 640, 360); settarget(1, 22'h300000, 0, 0);
        begin_m; cmd(16'h0201); cmd(16'h07E0); cmd(16'h0000);                      end_m("CLEAR 640x360 couleur", 230400);
        begin_m; cmd(16'h0203); cmd(16'h07E0); cmd(16'h1234);                      end_m("CLEAR couleur+Z", 460800);
        begin_m; cmd(16'h0300); cmd(0); cmd(0); cmd(640); cmd(360); cmd(16'hF800); end_m("FILL_RECT 640x360", 230400);
        begin_m; cmd(16'h0300); cmd(21); cmd(7); cmd(301); cmd(251); cmd(16'h001F); end_m("FILL_RECT 301x251 x impair", 301*251);
        begin_m; cmd(16'h0300); cmd(100); cmd(100); cmd(8); cmd(8); cmd(16'h001F); end_m("FILL_RECT 8x8", 64);
        begin_m; cmd(16'h0400); cmd(0); cmd(0); cmd(639); cmd(359); cmd(16'hFFFF); end_m("LINE diagonale", 640);
        begin_m; cmd(16'h0400); cmd(0); cmd(10); cmd(639); cmd(10); cmd(16'hFFFF); end_m("LINE horizontale", 640);
        begin_m; cmd(16'h0400); cmd(-100); cmd(-100); cmd(-50); cmd(-50); cmd(16'hFFFF); end_m("LINE hors cible", 51);
        begin_m; cmd(16'h0500); cmd(0); cmd(0); cmd(640); cmd(360); cmd(0); cmd(0);   end_m("BLIT 640x360 aligne", 230400);
        begin_m; cmd(16'h0500); cmd(1); cmd(0); cmd(639); cmd(360); cmd(0); cmd(0);   end_m("BLIT decale (src impair)", 639*360);
        begin_m; cmd(16'h0500); cmd(0); cmd(0); cmd(639); cmd(360); cmd(1); cmd(0);   end_m("BLIT decale (dst impair)", 639*360);
        begin_m; cmd(16'h0501); cmd(0); cmd(0); cmd(640); cmd(360); cmd(0); cmd(0);   end_m("BLIT transp. 640x360", 230400);
        settarget(2, 22'h200000, 640, 360);
        begin_m; cmd(16'h0500); cmd(0); cmd(0); cmd(640); cmd(300); cmd(0); cmd(60);  end_m("BLIT meme surf bas", 640*300);
        begin_m; cmd(16'h0500); cmd(0); cmd(60); cmd(640); cmd(300); cmd(0); cmd(0);   end_m("BLIT meme surf haut", 640*300);
        wait_idle;
        acc(0, A_PIX, 0, rd); $display("  GFX_PIX lu = %0d", rd);
`endif
        // ================= phase B : balayage 1280x720 x1 + moteur + fenêtre martelée =================
        wr(A_BH, 16'd0); wr(A_BL, 16'd0); wr(A_W, 16'd1280); wr(A_H, 16'd720); wr(A_DISP, 16'd1);
        repeat (2000) @(negedge clk);
        // charge continue du moteur : on recharge la FIFO (cmds.hex) tant que la fenêtre est martelée
        ii = 0;
        while (ii < `M6_NOPS && !hung) begin
            if (ii % 8 == 0) begin
                acc(0, A_FREE, 0, rd);
                if (rd > 400) begin : charge
                    integer q;
                    for (q = 0; q < ncmd; q = q + 1) begin wr(A_CMD, cmds[q]); end
                end
            end
            repeat ({$random(seed)} % 200) @(negedge clk);
            hp_op; ii = ii + 1;
        end
        $display("  FENETRE (moteur + balayage 720p x1) : %0d lectures, %0d fausses, latence max %0d cycles du bus (moyenne %0d), lectures isolees %0d au pire %0d",
                 h_nr, h_bad, h_lat_max, h_lat_n ? h_lat_sum / h_lat_n : 0, h_iso_n, h_iso_max);
        $display("  moteur 3D occupe %0d cycles sur %0d (%0d %%)", tri_cyc, tot_cyc, tri_cyc * 100 / tot_cyc);
        acc(0, A_STAT, 0, s); $display("  STAT = %h (bit 11 = ligne en retard)", s);
        acc(0, A_LOST, 0, rd); $display("  LOST = %0d", rd);
        if (h_bad) begin errs = errs + 1; $display("  ECHEC lectures fausses"); end
        if (h_lat_max >= 768) begin errs = errs + 1; $display("  ECHEC latence >= 768"); end
        if (s[11]) $display("  ATTENTION : ligne d'image en retard");
        $display("  modele de puce : %0d violations", m.errors);
        if (m.errors) errs = errs + 1;
        if (errs == 0) $display("OK lat"); else $display("ECHEC lat : %0d", errs);
        $finish;
    end
    initial begin #`M6_TMAX; $display("ECHEC : temps maximal"); $finish; end
endmodule
