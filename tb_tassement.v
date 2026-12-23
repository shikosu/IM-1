// =============================================================================
//  tb_tassement / tb_tassement_v0 : nouveau cœur (CPU_RAPIDE = 1), écritures dans les BSRAM (Irchystem, correctif 3,
//  22/12/2026). Réglages des deux cartes CPU : tb_tassement = cpu_rapide_vid1 (CPU_VIDEO = 1, CACHE_DONNEES = 0),
//  tb_tassement_v0 = cpu_rapide_vid0 (CPU_VIDEO = 0, CACHE_DONNEES = 1) ; SDRAM_RD_EXTRA = 1 comme sur la carte.
//  Programme : exemples/tassement_sim.asm (build/tassement_prog.hex), à la place du moniteur : la boucle de tassement
//  de cherche() d'AS.IMX (« as suivre.s » : instruction inconnue sur la carte, SWX perdu) mot pour mot, pile en rangée
//  haute puis basse de la RAM, 6 noms × 16 cases de pile × 2 ; puis LW / LWX juste derrière SW / SWX (RAM, VRAM,
//  attributs avec CPU_VIDEO = 1) ; puis du code qui se modifie.
//  Le banc vérifie :
//    - le programme finit (HALT, 0x0F8F = D0E5), sans erreur vue par lui (0x0F80 = 0), 192 tassements (0x0F84 = 0xC0),
//      attributs essayés seulement avec CPU_VIDEO = 1 (0x0F88) ;
//    - correctif 3 : à chaque front où une BSRAM (RAM, VRAM, attributs) écrit, son adresse et sa donnée sont celles du
//      front d'avant (la BSRAM a lu un cycle entier à l'adresse de l'écriture) ; aucune exception ;
//    - correctif 2 : jamais deux écritures en BSRAM sur deux fronts de suite ;
//    - le cas visé arrive : SW en BSRAM suivi d'un LW / LWX (attente d'un cycle) au moins 500 fois ;
//    - code qui se modifie : la 4e et la 5e instruction après le SW qui les change s'exécutent dans leur nouvelle version
//      (contrat du correctif 3 : sûr à partir de la 4e) ; 1re à 3e : relevé seulement (la 3e est lue au front même de
//      l'écriture : indéfini sur la vraie BSRAM) ;
//    - halted ne monte qu'une fois faite l'écriture du SW qui précède le HALT (0x0F8F = D0E5 déjà là quand halted monte).
// =============================================================================
`timescale 1ns/1ps
module tb_tassement_gen #(parameter integer VID = 1, parameter [8*16-1:0] NOM = "tb_tassement") ();
    reg clk = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n;
    wire [10:0] s_addr; wire [1:0] s_ba; wire [3:0] s_dqm;
    wire [31:0] dq, dq_o; wire dq_oe; assign dq = dq_oe ? dq_o : 32'bz;
    em638325_model chip (.clk(~clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n),
        .dqm(s_dqm), .ba(s_ba), .a(s_addr), .dq(dq));
    wire halted;
    im1r_core #(.MONITOR_HEX("build/tassement_prog.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2), .SDRAM_RD_EXTRA(1),
                .CPU_VIDEO(VID), .CPU_RAPIDE(1), .CACHE_DONNEES(VID == 0)) dut (
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(1'b0), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(), .uart_tx(), .uart_rx(1'b1), .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(), .tmds_r(), .tmds_g(), .tmds_b(),
        .i2s_bclk(), .i2s_ws(), .i2s_din(), .pa_en(),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm), .sd_dq_i(dq), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe),
        .bus_req_es(), .bus_we(), .bus_ad_o(), .bus_ad_oe(), .bus_ad_i(8'hFF), .bus_ack_es(1'b0), .bus_rdy_n_es(1'b1),
        .bus_req_gfx(), .bus_ack_gfx(1'b0), .bus_rdy_n_gfx(1'b1), .halted(halted));

    // ---- écritures des BSRAM : adresse et donnée tenues depuis le front d'avant (correctif 3), jamais deux de suite (2) ----
    wire        wb = dut.ram_b_we | dut.vram_b_we | dut.attr_b_we;
    reg         pwb = 0;
    reg  [14:0] pma = 0;
    reg  [15:0] pmd = 0;
    integer cyc = 0, nwr = 0, nww = 0, nwa = 0, nwx = 0, nwd = 0, nlw = 0, nsw = 0, nvr = 0;
    always @(posedge clk) if (rst_n) begin
        cyc = cyc + 1;
        if (wb) nwr = nwr + 1;
        if (wb && pwb) nww = nww + 1;
        if (wb && dut.mem_addr != pma) nwa = nwa + 1;
        if (wb && dut.mem_addr[14] != pma[14]) nwx = nwx + 1;
        if (wb && dut.mem_wdata != pmd) nwd = nwd + 1;
        if (dut.vram_b_we | dut.attr_b_we) nvr = nvr + 1;
        if (dut.sw_sw && dut.i_lw) nlw = nlw + 1;          // SW en BSRAM puis LW / LWX : le CPU attend un cycle
        if (dut.sw_sw && dut.i_sw) nsw = nsw + 1;          // SW en BSRAM puis SW / SWX (correctif 2)
        pwb <= wb; pma <= dut.mem_addr; pmd <= dut.mem_wdata;
    end

    reg [15:0] fin_vu = 16'h0000;                  // 0x0F8F au moment où halted monte
    always @(posedge halted) fin_vu = dut.u_ram.mem[16'h0F8F];

    integer err = 0;
    initial begin
        #1;
        dut.u_ram.mem[16'h0FAF] = VID;              // entrée du programme : CPU_VIDEO
        repeat (3) @(negedge clk); rst_n = 1;
        while (!halted && cyc < 2_000_000) @(posedge clk);
        repeat (10) @(posedge clk);
        if (!halted) begin $display("ECHEC %0s : pas de HALT apres %0d cycles", NOM, cyc); err = err + 1; end
        if (dut.u_ram.mem[16'h0F8F] !== 16'hD0E5) begin
            $display("ECHEC %0s : le programme n'est pas alle au bout (0F8F = %h)", NOM, dut.u_ram.mem[16'h0F8F]); err = err + 1;
        end
        if (dut.u_ram.mem[16'h0F80] !== 16'd0) begin
            $display("ECHEC %0s : le programme voit %0d erreur(s), la 1re en %h : lu %h, attendu %h", NOM, dut.u_ram.mem[16'h0F80],
                     dut.u_ram.mem[16'h0F81], dut.u_ram.mem[16'h0F82], dut.u_ram.mem[16'h0F83]);
            err = err + 1;
        end
        if (dut.u_ram.mem[16'h0F84] !== 16'h00C0) begin
            $display("ECHEC %0s : %0d tassements au lieu de 192", NOM, dut.u_ram.mem[16'h0F84]); err = err + 1;
        end
        if (dut.u_ram.mem[16'h0F88] !== ((VID != 0) ? 16'd1 : 16'd0)) begin
            $display("ECHEC %0s : attributs essayes = %h (CPU_VIDEO = %0d)", NOM, dut.u_ram.mem[16'h0F88], VID); err = err + 1;
        end
        $display("  %0s : %0d cycles ; %0d ecritures en BSRAM (%0d en VRAM / attributs), %0d SW puis LW/LWX, %0d SW puis SW/SWX",
                 NOM, cyc, nwr, nvr, nlw, nsw);
        $display("  %0s : ecritures dont l'adresse venait de changer %0d (dont %0d de rangee), dont la donnee %0d ; deux de suite %0d",
                 NOM, nwa, nwx, nwd, nww);
        $display("  %0s : code qui se modifie, k-ieme instruction apres le SW (00AA ancienne, 0055 nouvelle) : %h %h %h %h %h", NOM,
                 dut.u_ram.mem[16'h0F90], dut.u_ram.mem[16'h0F91], dut.u_ram.mem[16'h0F92], dut.u_ram.mem[16'h0F93], dut.u_ram.mem[16'h0F94]);
        if (nwa != 0 || nwd != 0) begin
            $display("ECHEC %0s : %0d ecriture(s) en BSRAM au front ou l'adresse ou la donnee venait de changer", NOM, nwa + nwd); err = err + 1;
        end
        if (nww != 0) begin $display("ECHEC %0s : %0d ecriture(s) en BSRAM juste derriere une autre", NOM, nww); err = err + 1; end
        if (nlw < 500 || nvr < 6) begin
            $display("ECHEC %0s : le cas vise n'arrive pas assez (SW puis LW : %0d, il en faut 500 ; VRAM : %0d)", NOM, nlw, nvr); err = err + 1;
        end
        if (fin_vu !== 16'hD0E5) begin
            $display("ECHEC %0s : halted est monte avant la derniere ecriture (0F8F = %h a ce moment)", NOM, fin_vu); err = err + 1;
        end
        if (dut.u_ram.mem[16'h0F93] !== 16'h0055 || dut.u_ram.mem[16'h0F94] !== 16'h0055) begin
            $display("ECHEC %0s : code qui se modifie, la 4e ou la 5e instruction apres le SW est l'ancienne", NOM); err = err + 1;
        end
        if (err == 0) $display("OK   %0s : boucle de tassement d'AS (pile haute puis basse), LW derriere SW ; BSRAM ecrites a adresse tenue", NOM);
        else          $display("ECHEC %0s : %0d erreur(s)", NOM, err);
        $finish;
    end
endmodule

module tb_tassement;    tb_tassement_gen #(.VID(1), .NOM("tb_tassement"))    t (); endmodule
module tb_tassement_v0; tb_tassement_gen #(.VID(0), .NOM("tb_tassement_v0")) t (); endmodule
