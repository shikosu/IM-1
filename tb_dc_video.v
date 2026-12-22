// =============================================================================
//  tb_dc_video / tb_dc_video_x : nouveau cœur (CPU_RAPIDE = 1) + cache de données, vidéo 4 bits par pixel en service
//  (CPU_VIDEO = 1, VID_MODE = 5) : des écritures en SDRAM attendent dans la file de l'arbitre (cp_pend) pendant que la vidéo
//  lit ses lignes. Rapport 03 d'Irchystem : ce cas n'arrive pas avec CPU_VIDEO = 0, et les bancs tb_cpu_rapide_dcache_*
//  ne le couvrent pas.
//  Programme : exemples/dcache_sim.asm (build/dcache_prog.hex), à la place du moniteur.
//  Le banc vérifie : le programme finit (HALT, 0x0F8F = D0E5) sans erreur (0x0F80 = 0) ; les 3 × 1024 mots écrits sont
//  justes dans la puce SDRAM simulée (relus ici, sans passer par le CPU) ; aucun autre mot des banques 2 et 3 n'a bougé ;
//  et le cas visé arrive assez souvent (écritures mises en file, 2e écriture tenue derrière la 1re, lecture manquée
//  pendant qu'une écriture attend).
//  _x : réglage de lecture de la carte (SDRAM_RD_EXTRA = 1, le bus garde sa dernière valeur comme la vraie puce).
// =============================================================================
`timescale 1ns/1ps
module tb_dc_video_gen #(parameter integer EXTRA = 0, parameter [8*16-1:0] NOM = "tb_dc_video") ();
    reg clk = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n;
    wire [10:0] s_addr; wire [1:0] s_ba; wire [3:0] s_dqm;
    wire [31:0] dq, dq_o; wire dq_oe; assign dq = dq_oe ? dq_o : 32'bz;
    reg  [31:0] tenu = 0; always @(dq) if ((^dq) !== 1'bx) tenu = dq;
    wire [31:0] dq_i = (EXTRA == 0) ? dq : tenu;
    em638325_model chip (.clk(~clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n),
        .dqm(s_dqm), .ba(s_ba), .a(s_addr), .dq(dq));
    wire halted;
    im1r_core #(.MONITOR_HEX("build/dcache_prog.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2), .SDRAM_RD_EXTRA(EXTRA),
                .CPU_VIDEO(1), .CPU_RAPIDE(1), .CACHE_DONNEES(1)) dut (
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(1'b0), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(), .uart_tx(), .uart_rx(1'b1), .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(), .tmds_r(), .tmds_g(), .tmds_b(),
        .i2s_bclk(), .i2s_ws(), .i2s_din(), .pa_en(),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm), .sd_dq_i(dq_i), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe),
        .bus_req_es(), .bus_we(), .bus_ad_o(), .bus_ad_oe(), .bus_ad_i(8'hFF), .bus_ack_es(1'b0), .bus_rdy_n_es(1'b1),
        .bus_req_gfx(), .bus_ack_gfx(1'b0), .bus_rdy_n_gfx(1'b1), .halted(halted));

    // mot de 16 bits à l'adresse réelle a (22 bits : banque de 8 K mots, décalage) dans la puce simulée
    function [15:0] sdr; input [21:0] a; reg [31:0] w;
        begin w = chip.mem[{a[10:9], a[21:11], a[8:1]}]; sdr = a[0] ? w[31:16] : w[15:0]; end
    endfunction
    // le cas visé : écritures mises en file, 2e écriture tenue derrière une écriture en file, remplissage pendant une écriture en file
    integer c_file = 0, c_derriere = 0, c_lect = 0, c_lw = 0, cyc = 0; reg p_pend = 0;
    always @(posedge clk) if (rst_n) begin
        cyc = cyc + 1;
        if (dut.g_arb.cp_pend && !p_pend) c_file = c_file + 1;
        if (dut.d_we && dut.sel_sdr && dut.g_arb.cp_pend) c_derriere = c_derriere + 1;
        if (dut.dc_req && dut.g_arb.cp_pend) c_lect = c_lect + 1;
        if (dut.d_re && dut.sel_sdr) c_lw = c_lw + 1;
        p_pend <= dut.g_arb.cp_pend;
    end

    // [0:8191] banque 2 (fenêtre 0, BANK0 = 2), [8192:16383] banque 3 (fenêtre 1) : adresse réelle = 16384 + indice
    reg [15:0] att [0:16383];         // valeurs attendues
    reg        ecr [0:16383];
    reg [15:0] avant [0:16383];       // contenu de départ de la puce (ce qui n'est pas écrit ne doit pas bouger)
    integer err = 0, k, nerr = 0; reg [15:0] v, lu;
    initial begin
        // contenu attendu : 2e passe de dcache_sim.asm (v = V0 + 29 × (3 × 1024 + 1) …)
        for (k = 0; k < 16384; k = k + 1) ecr[k] = 0;
        v = 16'h1357 + 16'd29 * 16'd3072;
        for (k = 0; k < 1024; k = k + 1) begin
            v = v + 16'd29; att[8*k] = v;          ecr[8*k] = 1;
            v = v + 16'd29; att[8*k + 5] = v;      ecr[8*k + 5] = 1;
            v = v + 16'd29; att[8192 + 8*k + 2] = v; ecr[8192 + 8*k + 2] = 1;
        end
        #1;
        for (k = 0; k < 16384; k = k + 1) avant[k] = sdr(22'd16384 + k);
        repeat (3) @(negedge clk); rst_n = 1;
        repeat (2) @(negedge clk);
        force dut.u_video.y = 10'd100; repeat (2) @(negedge clk); release dut.u_video.y;   // tout de suite dans l'image
        while (!halted && cyc < 3_000_000) @(posedge clk);
        repeat (50) @(posedge clk);                 // la dernière écriture finit
        if (!halted) begin $display("ECHEC %0s : pas de HALT apres %0d cycles", NOM, cyc); err = err + 1; end
        if (dut.u_ram.mem[16'h0F8F] !== 16'hD0E5) begin $display("ECHEC %0s : le programme n'est pas alle au bout (0F8F = %h)", NOM, dut.u_ram.mem[16'h0F8F]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F80] !== 16'd0) begin
            $display("ECHEC %0s : le programme voit %0d erreur(s), la 1re en %h : lu %h, attendu %h", NOM, dut.u_ram.mem[16'h0F80],
                     dut.u_ram.mem[16'h0F81], dut.u_ram.mem[16'h0F82], dut.u_ram.mem[16'h0F83]);
            err = err + 1;
        end
        for (k = 0; k < 16384; k = k + 1) begin
            lu = sdr(22'd16384 + k);
            if (ecr[k] ? (lu !== att[k]) : (lu !== avant[k])) begin
                nerr = nerr + 1;
                if (nerr <= 5) $display("  puce : banque %0d mot %h = %h (attendu %h)", k < 8192 ? 2 : 3, k % 8192, lu, ecr[k] ? att[k] : avant[k]);
            end
        end
        if (nerr != 0) begin $display("ECHEC %0s : %0d mot(s) faux dans la SDRAM", NOM, nerr); err = err + 1; end
        $display("  %0s : %0d cycles, %0d LW en SDRAM, %0d ecritures mises en file, %0d ecritures derriere une ecriture en file, %0d cycles de remplissage demande pendant une ecriture en file",
                 NOM, cyc, c_lw, c_file, c_derriere, c_lect);
        if (c_file < 100 || c_derriere < 20 || c_lect < 20) begin
            $display("ECHEC %0s : le cas vise n'arrive pas assez (il faut au moins 100 / 20 / 20)", NOM); err = err + 1;
        end
        if (err == 0) $display("OK   %0s : ecritures en SDRAM mises en file pendant la video 4 bits (cache de donnees), relues justes", NOM);
        else          $display("ECHEC %0s : %0d erreur(s)", NOM, err);
        $finish;
    end
endmodule

module tb_dc_video;   tb_dc_video_gen #(.EXTRA(0), .NOM("tb_dc_video"))   t (); endmodule
module tb_dc_video_x; tb_dc_video_gen #(.EXTRA(1), .NOM("tb_dc_video_x")) t (); endmodule
