`timescale 1ns/1ps
// =============================================================================
//  tb_fb4_sys.v : image 4 bits par pixel EN SDRAM, sur l'IM-1 COMPLET + modèle de la puce SDRAM (rapport 12, option C)
// =============================================================================
//  Le vrai CPU (programme build/fb4_prog.hex, fabriqué par outils/test_av_prog.py) :
//    1. écrit DEUX images de 9 216 mots dans la SDRAM par la fenêtre 0xC000 (banques 504-505 : mot w = w XOR 0x5A5A ;
//       banques 506-507 : w XOR 0x1357), les relit, passe en VID_MODE = 5 ;
//    2. martèle la SDRAM (fenêtre 0xA000, banque 100) pendant 3 images d'écran : le contrôleur est partagé avec la vidéo ;
//    3. demande l'image 1 (FB_SHOW = 1), attend que FB_SHOW indique « affichée », martèle encore 2 images, puis HALT.
//  Le banc regarde l'écran image par image (pixel par pixel) :
//    - chaque image d'écran doit être EXACTEMENT l'image 0 ou EXACTEMENT l'image 1 (une image mélangée = déchirure = ECHEC) ;
//    - au moins 2 images d'écran « image 0 » PUIS au moins 2 « image 1 », jamais l'inverse (mesure aussi l'attente du CPU) ;
//    - le modèle de la puce ne signale aucune violation de délai ; le martelage du CPU ne voit aucune erreur ;
//    - les accès vidéo ont bien eu lieu (nombre de lectures de la puce).
// =============================================================================
module tb_core_fb4_ref;
    reg clk = 0, rst = 0;
    always #19.8413 clk = ~clk;
    reg clk_usb = 0;
    always #41.6667 clk_usb = ~clk_usb;
    wire [9:0] qr, qg, qb;
    wire halted;
    // ---- SDRAM : la puce (modèle) ----
    wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n;
    wire [10:0] s_addr;
    wire [1:0]  s_ba;
    wire [3:0]  s_dqm;
    wire [31:0] dq, dq_o;
    wire        dq_oe;
    assign dq = dq_oe ? dq_o : 32'bz;
    wire        s_clk = ~clk;
    em638325_model #(.FAULT_EN(0), .FAULT_IDX(21'd0), .FAULT_MASK(32'd0)) chip (
        .clk(s_clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n),
        .dqm(s_dqm), .ba(s_ba), .a(s_addr), .dq(dq));
    im1r_core #(.MONITOR_HEX("build/fb4_prog.hex"), .FONT_HEX("font_ref.hex"), .SDRAM_RD_EXTRA(0)) dut (
        .clk_pix(clk), .rst_pix_n(rst), .rst_vid_n(rst), .clk_usb(clk_usb), .rst_usb_n(rst),
        .btn_s2(1'b0), .leds(), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .i2s_bclk(), .i2s_ws(), .i2s_din(), .pa_en(),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm), .sd_dq_i(dq), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe),
        .halted(halted));

    function [7:0] dec;
        input [9:0] s;
        reg [7:0] t; integer j;
        begin
            t = s[9] ? ~s[7:0] : s[7:0];
            dec[0] = t[0];
            for (j = 1; j < 8; j = j + 1) dec[j] = s[8] ? (t[j] ^ t[j-1]) : ~(t[j] ^ t[j-1]);
        end
    endfunction
    function [23:0] pal;
        input [3:0] c;
        case (c)
            0: pal = 24'h000000; 1: pal = 24'h0000AA; 2: pal = 24'h00AA00; 3: pal = 24'h00AAAA;
            4: pal = 24'hAA0000; 5: pal = 24'hAA00AA; 6: pal = 24'hAA5500; 7: pal = 24'hAAAAAA;
            8: pal = 24'h555555; 9: pal = 24'h5555FF; 10: pal = 24'h55FF55; 11: pal = 24'h55FFFF;
            12: pal = 24'hFF5555; 13: pal = 24'hFF55FF; 14: pal = 24'hFFFF55; default: pal = 24'hFFFFFF;
        endcase
    endfunction
    reg [9:0] x1, y1, x2, y2, x3, y3;
    always @(posedge clk) begin
        x1 <= dut.u_video.x; y1 <= dut.u_video.y; x2 <= x1; y2 <= y1; x3 <= x2; y3 <= y2;
    end

    // attente du CPU a chaque acces SDRAM (cycles entre la demande et le retour de d_ready), image 4 bits affichee
    integer rn = 0, rsum = 0, rmin = 999, rmax = 0, wn = 0, wsum = 0, wmin = 999, wmax = 0, wc = 0;
    reg wacc = 0, wisw = 0;
    always @(posedge clk) if (rst) begin
        if (dut.sdr_req === 1'b1) begin wacc <= 1; wc <= 1; wisw <= dut.d_we; end
        else if (wacc) begin
            if (dut.d_ready === 1'b0) wc <= wc + 1;
            else begin
                wacc <= 0;
                if (dut.gfx_fb4 === 1'b1) begin
                    if (wisw) begin wn = wn + 1; wsum = wsum + wc; if (wc < wmin) wmin = wc; if (wc > wmax) wmax = wc; end
                    else      begin rn = rn + 1; rsum = rsum + wc; if (wc < rmin) rmin = wc; if (wc > rmax) rmax = wc; end
                end
            end
        end
    end
    integer err = 0, nA = 0, nB = 0, nskip = 0, nfr = 0, bx, by, cidx, extra = 0, last = 0, ntorn = 0;
    integer mA = 0, mB = 0;
    reg whole = 1;
    reg [15:0] wa, wb; reg [3:0] na, nb_; reg [23:0] rgb;
    reg [9:0] px3 = 10'd0, py3 = 10'd0;
    initial begin
        #200 rst = 1;
        while (extra < 3) begin
            @(posedge clk); #1;
            // fin d'une image d'écran : (x3, y3) vient de repasser à (0, 0)
            if (x3 == 10'd0 && y3 == 10'd0 && px3 == 10'd799 && py3 == 10'd524) begin
                nfr = nfr + 1;
                if (!whole) nskip = nskip + 1;
                else if (mA == 0 && mB != 0) begin
                    nA = nA + 1;
                    if (last == 2) begin $display("ECHEC : image d'ecran 0 apres une image 1 (image %0d)", nfr); err = err + 1; end
                    last = 1;
                end else if (mB == 0 && mA != 0) begin nB = nB + 1; last = 2; end
                else begin
                    ntorn = ntorn + 1; err = err + 1;
                    $display("ECHEC : image d'ecran %0d ni 0 ni 1 (%0d pixels differents de l'image 0, %0d de l'image 1)", nfr, mA, mB);
                end
                mA = 0; mB = 0; whole = 1;
                if (halted === 1'b1) extra = extra + 1;
            end
            px3 = x3; py3 = y3;
            if (!(dut.gfx_mode && dut.gfx_fb4)) whole = 0;
            if (x3 >= 64 && x3 < 576 && y3 >= 96 && y3 < 384) begin
                bx = (x3 - 64) / 2; by = (y3 - 96) / 2;
                cidx = by * 64 + bx / 4;
                wa = cidx ^ 16'h5A5A; wb = cidx ^ 16'h1357;
                na = wa >> (12 - 4 * (bx % 4)); nb_ = wb >> (12 - 4 * (bx % 4));
                rgb = {dec(qr), dec(qg), dec(qb)};
                if (rgb !== pal(na))  mA = mA + 1;
                if (rgb !== pal(nb_)) mB = mB + 1;
            end
        end
        // registres relus par le programme
        if (dut.u_ram.mem[16'h0F80] != 16'h0005) begin $display("ECHEC VID_MODE relu %h (attendu 5)", dut.u_ram.mem[16'h0F80]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F81] != (16'd8197 ^ 16'h5A5A)) begin $display("ECHEC image 0 mot 8197 relu %h", dut.u_ram.mem[16'h0F81]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F82] != (16'd9215 ^ 16'h1357)) begin $display("ECHEC image 1 mot 9215 relu %h", dut.u_ram.mem[16'h0F82]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F83] != 16'h0000) begin $display("ECHEC FB_SHOW avant la bascule = %h", dut.u_ram.mem[16'h0F83]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F84] != 16'h0003) begin $display("ECHEC FB_SHOW apres la bascule = %h (attendu 3)", dut.u_ram.mem[16'h0F84]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F85] != 16'h0000) begin $display("ECHEC : martelage de la SDRAM, %0d erreur(s) vues par le CPU", dut.u_ram.mem[16'h0F85]); err = err + 1; end
        if (nA < 2 || nB < 2) begin $display("ECHEC : %0d image(s) d'ecran = image 0, %0d = image 1 (attendu au moins 2 de chaque)", nA, nB); err = err + 1; end
        if (chip.errors != 0) begin $display("ECHEC : le modele de la puce signale %0d violation(s)", chip.errors); err = err + 1; end
        $display("images d'ecran : %0d = image 0, %0d = image 1, %0d ignorees (ecriture / reglage), %0d melangees ; puce : %0d ACTIVE, %0d READ, %0d WRITE, %0d REFRESH",
                 nA, nB, nskip, ntorn, chip.n_act, chip.n_read, chip.n_write, chip.n_ref);
        if (rn != 0 && wn != 0)
            $display("attente du CPU pendant l'image 4 bits : %0d lectures %0d a %0d cycles (moyenne %0d.%02d), %0d ecritures %0d a %0d cycles (moyenne %0d.%02d)",
                     rn, rmin, rmax, rsum / rn, (rsum * 100 / rn) % 100, wn, wmin, wmax, wsum / wn, (wsum * 100 / wn) % 100);
        if (err == 0) $display("OK   tb_core_fb4_ref : le CPU ecrit 2 images dans la SDRAM, l'ecran les montre pixel par pixel, bascule FB_SHOW sans dechirure, CPU et video se partagent la puce sans erreur ni violation de delai");
        else          $display("ECHEC tb_core_fb4_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #260_000_000; $display("ECHEC tb_core_fb4_ref : delai depasse (halted = %b, images d'ecran %0d)", halted, nfr); $finish; end
endmodule
