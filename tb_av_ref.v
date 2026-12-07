// =============================================================================
//  tb_av_ref.v : bancs de test du mode graphique et du son (rapport 09)
// =============================================================================
//    tb_gfx_ref    im1r_video en mode graphique 256 × 192 : image entière décodée pixel par
//                  pixel (bordure, doublement 2 × 2, couleurs), compteur VID_FRAME
//    tb_gfx_attr_ref  idem avec la couleur par case de 8 × 8 pixels (mémoire d'attributs, rapport 11)
//    tb_gfx_fb4_ref   idem avec l'image 4 bits par pixel 256 × 144 lue en SDRAM (récupérateur de lignes + contrôleur factice, rapport 12) ;
//                     le banc du système complet (CPU + vraie SDRAM) est tb_fb4_sys.v
//    tb_core_attr_ref  im1r_core complet : le CPU écrit les attributs de couleur (0x8C00) et le banc vérifie l'écran (rapport 11)
//    tb_audio_ref  im1r_audio seul : trame I2S décodée bit par bit (format, fs = 15 750 Hz,
//                  ordre des octets, volume, FIFO, sous-débit, débordement, vidage, PA_EN)
//    tb_core_av_ref  im1r_core complet : un petit programme IM-1 (build/av_prog.hex, fabriqué
//                  par outils/test_av_prog.py) passe en mode graphique, dessine, joue des
//                  échantillons, relit les registres ; le banc vérifie l'écran, l'I2S et la RAM
//
//  Lancement : ./run_tests.sh, ou par exemple
//    iverilog -g2005 -DIM1_SIM -s tb_audio_ref -o build/tb_audio_ref tb_av_ref.v im1_ref.v && vvp build/tb_audio_ref
// =============================================================================
`timescale 1ns/1ps


// =============================================================================
//  tb_gfx_ref
// =============================================================================
module tb_gfx_ref;
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;
    wire [11:0] va; reg [15:0] vq;
    reg  [15:0] vram [0:4095];
    always @(posedge clk) vq <= vram[va];
    wire [9:0]  qr, qg, qb;
    wire [15:0] vframe;
    reg  [7:0]  colors = 8'h1E;                 // fond bleu (1), encre jaune (E)
    im1r_video #(.FONT_HEX("font_ref.hex")) dut (.pal_en(1'b0), .pal_we(1'b0), .pal_wa(4'd0), .pal_wd(12'd0), .pal_rq(), .clk(clk), .rst_n(rst_n), .vram_addr(va), .vram_q(vq),
        .cursor_pos(12'd0), .cursor_ctrl(2'b01),            // curseur « visible » : doit rester masqué
        .gfx_mode(1'b1), .gfx_colors(colors), .gfx_attr(1'b0), .gfx_fb4(1'b0), .ext_addr(), .ext_q(16'h0000), .attr_addr(), .attr_q(16'h0000), .vframe(vframe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb));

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
    function is_ctrl;
        input [9:0] s;
        is_ctrl = (s == 10'b1101010100) || (s == 10'b0010101011) ||
                  (s == 10'b0101010100) || (s == 10'b1010101011);
    endfunction

    reg [9:0] x1, y1, x2, y2, x3, y3;
    always @(posedge clk) begin
        x1 <= dut.x; y1 <= dut.y; x2 <= x1; y2 <= y1; x3 <= x2; y3 <= y2;
    end

    integer k, err = 0, npix = 0, nin = 0, non = 0, cyc, bx, by, frames_seen = 0;
    reg [23:0] exp_rgb; reg on; reg [19:0] prev_pos = 20'hFFFFF; reg done = 0;
    reg [15:0] vf_before;
    reg [31:0] rnd = 32'h1234_5678;
    initial begin
        // image : bords marqués, diagonale, damier, et du pseudo-aléatoire au milieu
        for (k = 0; k < 4096; k = k + 1) begin
            rnd = rnd * 32'd1103515245 + 32'd12345;
            vram[k] = rnd[31:16];
        end
        for (k = 0; k < 16; k = k + 1) begin vram[k] = 16'hFFFF; vram[191*16 + k] = 16'hFFFF; end   // 1re et dernière ligne
        for (k = 0; k < 192; k = k + 1) begin vram[k*16] = vram[k*16] | 16'h8000; vram[k*16 + 15] = vram[k*16 + 15] | 16'h0001; end
        for (k = 3072; k < 4096; k = k + 1) vram[k] = 16'hFFFF;   // hors image : ne doit jamais apparaître
        #50 rst_n = 1;
        for (cyc = 0; !done; cyc = cyc + 1) begin
            @(posedge clk); #1;
            if (^{x3, y3} === 1'bx || {x3, y3} == prev_pos) ;
            else if (prev_pos == {10'd799, 10'd524}) done = 1;
            else if (x3 < 640 && y3 < 480) begin
                npix = npix + 1;
                if (x3 >= 64 && x3 < 576 && y3 >= 48 && y3 < 432) begin
                    nin = nin + 1;
                    bx = (x3 - 64) / 2; by = (y3 - 48) / 2;
                    on = vram[by*16 + bx/16][15 - (bx % 16)];
                    if (on) non = non + 1;
                end else on = 0;                                   // bordure = couleur de fond
                exp_rgb = pal(on ? colors[3:0] : colors[7:4]);
                if (is_ctrl(qb) || {dec(qr), dec(qg), dec(qb)} !== exp_rgb) begin
                    if (err < 8) $display("ECHEC pixel (%0d,%0d) : %h au lieu de %h", x3, y3,
                                          {dec(qr), dec(qg), dec(qb)}, exp_rgb);
                    err = err + 1;
                end
            end else if (!is_ctrl(qb) || !is_ctrl(qr) || !is_ctrl(qg)) begin
                if (err < 8) $display("ECHEC (%0d,%0d) devrait etre une zone de controle", x3, y3);
                err = err + 1;
            end
            if (^{x3, y3} !== 1'bx) prev_pos = {x3, y3};
        end
        if (npix != 640*480) begin $display("ECHEC : %0d pixels visibles", npix); err = err + 1; end
        if (nin != 512*384) begin $display("ECHEC : %0d pixels dans l'image au lieu de %0d", nin, 512*384); err = err + 1; end
        // VID_FRAME : une image complète vient de passer → exactement +1, et le changement a lieu
        // quand le balayage quitte la ligne 479
        if (vframe != 16'd1) begin $display("ECHEC : VID_FRAME = %0d apres une image (attendu 1)", vframe); err = err + 1; end
        wait (dut.y == 10'd479 && dut.x == 10'd799);
        vf_before = vframe;
        @(posedge clk); #1;
        if (vframe != vf_before + 16'd1 || dut.y != 10'd480) begin
            $display("ECHEC : VID_FRAME change mal (%0d -> %0d, y=%0d)", vf_before, vframe, dut.y); err = err + 1;
        end
        if (err == 0) $display("OK   tb_gfx_ref : image 256x192 doublee (512x384 + bordure) decodee, %0d pixels justes dont %0d allumes, VID_FRAME au debut du blanking", npix, non/4);
        else          $display("ECHEC tb_gfx_ref : %0d erreur(s)", err);
        $finish;
    end
endmodule


module tb_gfx_attr_ref;
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;
    wire [11:0] va; reg [15:0] vq;
    reg  [15:0] vram [0:4095];
    always @(posedge clk) vq <= vram[va];
    wire [9:0]  qr, qg, qb;
    wire [15:0] vframe;
    reg  [7:0]  colors = 8'h1E;                 // fond bleu (1), encre jaune (E) : ici seulement la bordure
    wire [8:0]  aa; reg [15:0] aq; reg [15:0] amem [0:511];     // mémoire d'attributs (rapport 11)
    always @(posedge clk) aq <= amem[aa];
    im1r_video #(.FONT_HEX("font_ref.hex")) dut (.pal_en(1'b0), .pal_we(1'b0), .pal_wa(4'd0), .pal_wd(12'd0), .pal_rq(), .clk(clk), .rst_n(rst_n), .vram_addr(va), .vram_q(vq),
        .cursor_pos(12'd0), .cursor_ctrl(2'b01),            // curseur « visible » : doit rester masqué
        .gfx_mode(1'b1), .gfx_colors(colors), .gfx_attr(1'b1), .gfx_fb4(1'b0), .ext_addr(), .ext_q(16'h0000), .attr_addr(aa), .attr_q(aq), .vframe(vframe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb));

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
    function is_ctrl;
        input [9:0] s;
        is_ctrl = (s == 10'b1101010100) || (s == 10'b0010101011) ||
                  (s == 10'b0101010100) || (s == 10'b1010101011);
    endfunction

    reg [9:0] x1, y1, x2, y2, x3, y3;
    always @(posedge clk) begin
        x1 <= dut.x; y1 <= dut.y; x2 <= x1; y2 <= y1; x3 <= x2; y3 <= y2;
    end

    integer k, err = 0, npix = 0, nin = 0, non = 0, cyc, bx, by, frames_seen = 0;
    reg [23:0] exp_rgb; reg on; reg [19:0] prev_pos = 20'hFFFFF; reg done = 0;
    reg [15:0] vf_before; reg [7:0] cel; integer cidx;
    reg [31:0] rnd = 32'h1234_5678;
    initial begin
        // image : bords marqués, diagonale, damier, et du pseudo-aléatoire au milieu
        for (k = 0; k < 4096; k = k + 1) begin
            rnd = rnd * 32'd1103515245 + 32'd12345;
            vram[k] = rnd[31:16];
        end
        for (k = 0; k < 16; k = k + 1) begin vram[k] = 16'hFFFF; vram[191*16 + k] = 16'hFFFF; end   // 1re et dernière ligne
        for (k = 0; k < 192; k = k + 1) begin vram[k*16] = vram[k*16] | 16'h8000; vram[k*16 + 15] = vram[k*16 + 15] | 16'h0001; end
        for (k = 3072; k < 4096; k = k + 1) vram[k] = 16'hFFFF;   // hors image : ne doit jamais apparaître
        for (k = 0; k < 512; k = k + 1) begin rnd = rnd * 32'd1103515245 + 32'd12345; amem[k] = rnd[31:16]; end
        for (k = 384; k < 512; k = k + 1) amem[k] = 16'hFFFF;   // hors image : ne doit jamais apparaître
        #50 rst_n = 1;
        for (cyc = 0; !done; cyc = cyc + 1) begin
            @(posedge clk); #1;
            if (^{x3, y3} === 1'bx || {x3, y3} == prev_pos) ;
            else if (prev_pos == {10'd799, 10'd524}) done = 1;
            else if (x3 < 640 && y3 < 480) begin
                npix = npix + 1;
                if (x3 >= 64 && x3 < 576 && y3 >= 48 && y3 < 432) begin
                    nin = nin + 1;
                    bx = (x3 - 64) / 2; by = (y3 - 48) / 2;
                    on = vram[by*16 + bx/16][15 - (bx % 16)];
                    if (on) non = non + 1;
                    cidx = (by/8)*32 + bx/8;                              // case de 8x8 : (ligne de cases)*32 + colonne de cases
                    cel = (cidx % 2 == 0) ? amem[cidx/2][15:8] : amem[cidx/2][7:0];   // octet haut = case de gauche
                    exp_rgb = pal(on ? cel[3:0] : cel[7:4]);
                end else begin on = 0; exp_rgb = pal(colors[7:4]); end    // bordure = fond de VID_COLORS
                if (is_ctrl(qb) || {dec(qr), dec(qg), dec(qb)} !== exp_rgb) begin
                    if (err < 8) $display("ECHEC pixel (%0d,%0d) : %h au lieu de %h", x3, y3,
                                          {dec(qr), dec(qg), dec(qb)}, exp_rgb);
                    err = err + 1;
                end
            end else if (!is_ctrl(qb) || !is_ctrl(qr) || !is_ctrl(qg)) begin
                if (err < 8) $display("ECHEC (%0d,%0d) devrait etre une zone de controle", x3, y3);
                err = err + 1;
            end
            if (^{x3, y3} !== 1'bx) prev_pos = {x3, y3};
        end
        if (npix != 640*480) begin $display("ECHEC : %0d pixels visibles", npix); err = err + 1; end
        if (nin != 512*384) begin $display("ECHEC : %0d pixels dans l'image au lieu de %0d", nin, 512*384); err = err + 1; end
        // VID_FRAME : une image complète vient de passer → exactement +1, et le changement a lieu
        // quand le balayage quitte la ligne 479
        if (vframe != 16'd1) begin $display("ECHEC : VID_FRAME = %0d apres une image (attendu 1)", vframe); err = err + 1; end
        wait (dut.y == 10'd479 && dut.x == 10'd799);
        vf_before = vframe;
        @(posedge clk); #1;
        if (vframe != vf_before + 16'd1 || dut.y != 10'd480) begin
            $display("ECHEC : VID_FRAME change mal (%0d -> %0d, y=%0d)", vf_before, vframe, dut.y); err = err + 1;
        end
        if (err == 0) $display("OK   tb_gfx_attr_ref : image 256x192 couleur par case 8x8 (768 cases, 2 par mot) decodee, %0d pixels justes dont %0d allumes", npix, non/4);
        else          $display("ECHEC tb_gfx_attr_ref : %0d erreur(s)", err);
        $finish;
    end
endmodule




module tb_gfx_fb4_ref;
    // Vidéo + récupérateur de lignes (im1r_vfetch) + contrôleur SDRAM FACTICE (9 cycles par lecture) : trois images
    // d'écran de suite ; FB_SHOW passe à 1 au milieu de la 2e : l'image 1 n'apparaît qu'à la 3e (pas de déchirure).
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;
    wire [11:0] va; reg [15:0] vq;
    reg  [15:0] vram [0:4095];
    always @(posedge clk) vq <= vram[va];
    wire [9:0]  qr, qg, qb;
    wire [15:0] vframe;
    reg         pal_en = 0, pal_we = 0; reg [3:0] pal_wa = 0; reg [11:0] pal_wd = 0; wire [11:0] pal_rq;
    reg  [23:0] ptab [0:15];                    // palette attendue (24 bits)
    reg  [7:0]  colors = 8'h1E;                 // fond bleu (1), encre jaune (E) : ici seulement la bordure
    wire [6:0]  ea; wire [15:0] eq;
    wire        vf_go; wire [7:0] vf_line;
    im1r_video #(.FONT_HEX("font_ref.hex")) dut (.pal_en(pal_en), .pal_we(pal_we), .pal_wa(pal_wa), .pal_wd(pal_wd), .pal_rq(pal_rq), .clk(clk), .rst_n(rst_n), .vram_addr(va), .vram_q(vq),
        .cursor_pos(12'd0), .cursor_ctrl(2'b01),            // curseur « visible » : doit rester masqué
        .gfx_mode(1'b1), .gfx_colors(colors), .gfx_attr(1'b0), .gfx_fb4(1'b1), .ext_addr(ea), .ext_q(eq),
        .vf_go(vf_go), .vf_line(vf_line), .attr_addr(), .attr_q(16'h0000), .vframe(vframe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb));

    // ---- SDRAM factice : images 0 et 1 aux banques 504 et 506 (mot = {banque, 13 bits}) ----
    reg  [15:0] smem [0:32767];                 // banques 504 … 507
    reg         fb_show = 0;
    wire        show_l, v_req, ok_to_issue;
    wire [21:0] v_addr;
    reg         busy = 0; reg [15:0] rdata = 16'h0000; integer cnt = 0; reg [21:0] la;
    reg  [7:0]  lfsr = 8'hA7;
    reg         other_busy = 0;                      // le « CPU » occupe le contrôleur par moments
    wire        grant_ok = ~busy & ~other_busy;
    integer     nreq = 0, bad_addr = 0;
    im1r_vfetch #(.FB_BANK0(9'd504)) vf (.clk(clk), .rst_n(rst_n), .go(vf_go), .line(vf_line), .fb_show(fb_show),
        .show_l(show_l), .grant_ok(grant_ok), .v_req(v_req), .v_addr(v_addr), .busy(busy), .rdata(rdata),
        .rd_addr(ea), .rd_q(eq));
    always @(posedge clk) begin
        lfsr <= {lfsr[6:0], lfsr[7] ^ lfsr[5] ^ lfsr[4] ^ lfsr[3]};
        other_busy <= lfsr[2] & lfsr[5];                       // environ 25 % des cycles : accès du CPU
        if (v_req) begin
            nreq <= nreq + 1; busy <= 1'b1; cnt <= 8; la <= v_addr;
            if (v_addr < 22'd504 * 8192 || v_addr >= 22'd508 * 8192) bad_addr <= bad_addr + 1;
        end else if (busy) begin
            if (cnt == 0) begin busy <= 1'b0; rdata <= smem[la - 22'd504 * 8192]; end
            else cnt <= cnt - 1;
        end
    end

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
        if (pal_en) pal = ptab[c]; else
        case (c)
            0: pal = 24'h000000; 1: pal = 24'h0000AA; 2: pal = 24'h00AA00; 3: pal = 24'h00AAAA;
            4: pal = 24'hAA0000; 5: pal = 24'hAA00AA; 6: pal = 24'hAA5500; 7: pal = 24'hAAAAAA;
            8: pal = 24'h555555; 9: pal = 24'h5555FF; 10: pal = 24'h55FF55; 11: pal = 24'h55FFFF;
            12: pal = 24'hFF5555; 13: pal = 24'hFF55FF; 14: pal = 24'hFFFF55; default: pal = 24'hFFFFFF;
        endcase
    endfunction
    function is_ctrl;
        input [9:0] s;
        is_ctrl = (s == 10'b1101010100) || (s == 10'b0010101011) ||
                  (s == 10'b0101010100) || (s == 10'b1010101011);
    endfunction

    reg [9:0] x1, y1, x2, y2, x3, y3;
    always @(posedge clk) begin
        x1 <= dut.x; y1 <= dut.y; x2 <= x1; y2 <= y1; x3 <= x2; y3 <= y2;
    end

    integer k, f, err = 0, npix = 0, nin = 0, non = 0, cyc, bx, by, cidx, img;
    reg [23:0] exp_rgb; reg [19:0] prev_pos = 20'hFFFFF; reg done;
    reg [15:0] vf_before; reg [15:0] w4; reg [3:0] nb;
    reg [31:0] rnd = 32'h1234_5678;
    initial begin
        for (k = 0; k < 4096; k = k + 1) vram[k] = 16'hFFFF;                  // la VRAM ne doit jamais apparaître
        for (k = 0; k < 32768; k = k + 1) begin rnd = rnd * 32'd1103515245 + 32'd12345; smem[k] = rnd[31:16]; end
        for (k = 9216; k < 16384; k = k + 1) smem[k] = 16'hFFFF;              // hors image 0 : ne doit jamais apparaître
        for (k = 16384 + 9216; k < 32768; k = k + 1) smem[k] = 16'hFFFF;      // hors image 1
        for (k = 0; k < 64; k = k + 1) begin smem[k] = 16'hFFFF; smem[16384 + 143*64 + k] = 16'hFFFF; end   // bords marqués
        #50 rst_n = 1;
        for (f = 0; f < 3; f = f + 1) begin
            done = 0; npix = 0; nin = 0;
            img = (f == 2) ? 1 : 0;                                            // FB_SHOW passe à 1 pendant l'image 1 : visible à l'image 2
            for (cyc = 0; !done; cyc = cyc + 1) begin
                @(posedge clk); #1;
                if (f == 1 && dut.y == 10'd200 && dut.x == 10'd100) fb_show = 1'b1;
                if (^{x3, y3} === 1'bx || {x3, y3} == prev_pos) ;
                else if (prev_pos == {10'd799, 10'd524}) done = 1;
                else if (x3 < 640 && y3 < 480) begin
                    npix = npix + 1;
                    if (x3 >= 64 && x3 < 576 && y3 >= 96 && y3 < 384) begin
                        nin = nin + 1;
                        bx = (x3 - 64) / 2; by = (y3 - 96) / 2;
                        cidx = by * 64 + bx / 4;                                // mot de l'image
                        w4 = smem[img * 16384 + cidx];
                        nb = w4 >> (12 - 4 * (bx % 4));
                        if (nb != 0) non = non + 1;
                        exp_rgb = pal(nb);
                    end else exp_rgb = pal(colors[7:4]);                        // bordure = fond de VID_COLORS
                    if (is_ctrl(qb) || {dec(qr), dec(qg), dec(qb)} !== exp_rgb) begin
                        if (err < 8) $display("ECHEC image %0d pixel (%0d,%0d) : %h au lieu de %h", f, x3, y3,
                                              {dec(qr), dec(qg), dec(qb)}, exp_rgb);
                        err = err + 1;
                    end
                end else if (!is_ctrl(qb) || !is_ctrl(qr) || !is_ctrl(qg)) begin
                    if (err < 8) $display("ECHEC (%0d,%0d) devrait etre une zone de controle", x3, y3);
                    err = err + 1;
                end
                if (^{x3, y3} !== 1'bx) prev_pos = {x3, y3};
            end
            // (le pixel (0,0) des images 1 et 2 sert a detecter la fin de la precedente : c'est de la bordure)
            if (npix != 640*480 - (f > 0 ? 1 : 0)) begin $display("ECHEC image %0d : %0d pixels visibles", f, npix); err = err + 1; end
            if (nin != 512*288) begin $display("ECHEC image %0d : %0d pixels dans l'image", f, nin); err = err + 1; end
        end
        if (nreq != 3 * 144 * 64) begin $display("ECHEC : %0d lectures SDRAM au lieu de %0d", nreq, 3 * 144 * 64); err = err + 1; end
        if (bad_addr != 0) begin $display("ECHEC : %0d lectures hors des banques 504-507", bad_addr); err = err + 1; end
        if (show_l !== 1'b1) begin $display("ECHEC : show_l = %b a la fin (attendu 1)", show_l); err = err + 1; end
        // VID_FRAME : trois images complètes viennent de passer
        if (vframe != 16'd3) begin $display("ECHEC : VID_FRAME = %0d apres 3 images (attendu 3)", vframe); err = err + 1; end
        wait (dut.y == 10'd479 && dut.x == 10'd799);
        vf_before = vframe;
        @(posedge clk); #1;
        if (vframe != vf_before + 16'd1 || dut.y != 10'd480) begin
            $display("ECHEC : VID_FRAME change mal (%0d -> %0d, y=%0d)", vf_before, vframe, dut.y); err = err + 1;
        end
        if (err == 0) $display("OK   tb_gfx_fb4_ref : image 256x144 en 4 bits lue en SDRAM (tampon de ligne, contrôleur occupe 25 %% du temps), 3 images d'ecran justes, bascule FB_SHOW sans dechirure, palette programmable (2 images), %0d lectures", nreq);
        else          $display("ECHEC tb_gfx_fb4_ref : %0d erreur(s)", err);
        $finish;
    end
    // palette programmable : 16 entrees ecrites pendant la 2e image d'ecran (a y = 10), activee en fin de ligne 20 (zone de
    // controle : aucun pixel visible n'est touche) ; la relecture doit rendre l'entree ecrite
    reg [31:0] prnd = 32'h0BADCAFE; integer pk;
    initial begin
        wait (f == 1 && dut.y == 10'd10);
        for (pk = 0; pk < 16; pk = pk + 1) begin
            prnd = prnd * 32'd1103515245 + 32'd12345;
            @(posedge clk); #1; pal_wa = pk[3:0]; pal_wd = prnd[27:16]; pal_we = 1'b1;
            @(posedge clk); #1; pal_we = 1'b0;
            ptab[pk] = {pal_wd[11:8], pal_wd[11:8], pal_wd[7:4], pal_wd[7:4], pal_wd[3:0], pal_wd[3:0]};
        end
        pal_wa = 4'd7; #1;
        if (pal_rq !== {ptab[7][23:20], ptab[7][15:12], ptab[7][7:4]}) begin $display("ECHEC : relecture palette %h", pal_rq); err = err + 1; end
        wait (dut.y == 10'd20 && dut.x == 10'd700);
        pal_en = 1'b1;
    end
    initial begin #200_000_000; $display("ECHEC tb_gfx_fb4_ref : delai depasse"); $finish; end
endmodule






// =============================================================================
//  Décodeur I2S indépendant (modèle de l'ampli) : lit DIN sur le front MONTANT de BCLK.
//  Quand WS change, le bit lu à ce front est le dernier (LSB) de la voie précédente.
// =============================================================================
module i2s_rx (input bclk, input ws, input din);
    reg  [31:0] sh = 0;
    reg         ws_prev = 0;
    integer     nbits = 0;
    reg  [15:0] left = 0, right = 0;
    integer     nframes = 0, bad_len = 0, mism = 0;
    reg  [15:0] smp [0:8191];           // échantillons reçus (voie gauche)
    time        t_frame [0:8191];
    always @(posedge bclk) begin
        sh = {sh[30:0], din};
        nbits = nbits + 1;
        if (ws !== ws_prev) begin
            if (nbits != 16 && nframes > 0) bad_len = bad_len + 1;
            if (ws_prev == 1'b0) left = sh[15:0];
            else begin
                right = sh[15:0];
                if (right !== left) mism = mism + 1;
                if (nframes < 8192) begin smp[nframes] = left; t_frame[nframes] = $time; end
                nframes = nframes + 1;
            end
            nbits = 0;
        end
        ws_prev = ws;
    end
endmodule


// =============================================================================
//  tb_audio_ref
// =============================================================================
module tb_audio_ref;
    reg clk = 0, rst_clk_n = 0, rst_n = 0;
    always #19.841 clk = ~clk;              // 25,2 MHz (période 39,683 ns)
    reg        ctrl_we = 0, data_we = 0, stat_re = 0;
    reg [7:0]  ctrl_wdata = 0;
    reg [15:0] data_wdata = 0;
    wire [7:0] ctrl_q;
    wire [15:0] stat_q;
    wire bclk, ws, din, pa_en;
    im1r_audio dut (.clk(clk), .rst_clk_n(rst_clk_n), .rst_n(rst_n),
        .ctrl_we(ctrl_we), .ctrl_wdata(ctrl_wdata), .data_we(data_we), .data_wdata(data_wdata),
        .stat_re(stat_re), .ctrl_q(ctrl_q), .stat_q(stat_q),
        .bclk(bclk), .ws(ws), .din(din), .pa_en(pa_en));
    i2s_rx rx (.bclk(bclk), .ws(ws), .din(din));

    integer err = 0, k, f0, n, nb, cyc_b = 0, last_rise = -1, per_b = 0;
    reg prev_b = 0;
    // période de BCLK mesurée en cycles d'horloge
    always @(posedge clk) begin
        cyc_b = cyc_b + 1;
        if (bclk && !prev_b) begin
            if (last_rise >= 0) begin
                if (cyc_b - last_rise != 50) begin
                    if (err < 8) $display("ECHEC periode BCLK %0d cycles", cyc_b - last_rise); err = err + 1;
                end
                per_b = per_b + 1;
            end
            last_rise = cyc_b;
        end
        prev_b = bclk;
    end

    task wr_ctrl(input [7:0] v);  begin @(negedge clk) begin ctrl_wdata = v; ctrl_we = 1; end @(negedge clk) ctrl_we = 0; end endtask
    task push(input [15:0] v);    begin @(negedge clk) begin data_wdata = v; data_we = 1; end @(negedge clk) data_we = 0; end endtask
    task rd_stat;                 begin @(negedge clk) stat_re = 1; @(negedge clk) stat_re = 0; end endtask
    function [15:0] expect;       // échantillon 8 bits non signé → signé 16 bits, atténué
        input [7:0] u; input [2:0] v;
        expect = $signed({~u[7], u[6:0], 8'h00}) >>> v;
    endfunction
    task wait_frames(input integer m); integer t; begin t = rx.nframes; wait (rx.nframes >= t + m); end endtask

    // retrouve dans le flux reçu la suite exp[0..cnt-1] (premier échantillon non silencieux)
    reg [15:0] exp [0:255];
    task check_seq(input integer from, input integer cnt, input [127:0] what);
        integer i, j, start;
        begin
            start = -1;
            for (i = from; i < rx.nframes && start < 0; i = i + 1) if (rx.smp[i] !== 16'h0000) start = i;
            if (start < 0) begin $display("ECHEC %0s : aucun echantillon recu", what); err = err + 1; end
            else for (j = 0; j < cnt; j = j + 1)
                if (rx.smp[start + j] !== exp[j]) begin
                    if (err < 12) $display("ECHEC %0s : echantillon %0d = %h au lieu de %h", what, j, rx.smp[start + j], exp[j]);
                    err = err + 1;
                end
        end
    endtask

    initial begin
        #100 rst_clk_n = 1; #100 rst_n = 1;
        if (pa_en !== 1'b0) begin $display("ECHEC : PA_EN doit valoir 0 au reset"); err = err + 1; end
        // 1) l'horloge I2S tourne même sans PLAY ; la sortie est le silence (0)
        wait_frames(3);
        for (k = 0; k < rx.nframes; k = k + 1) if (rx.smp[k] !== 16'h0000) begin
            if (err < 8) $display("ECHEC : silence attendu, trame %0d = %h", k, rx.smp[k]); err = err + 1;
        end
        // fs : 2 trames consécutives séparées de 1 600 cycles = 63,49 µs
        if (rx.t_frame[2] - rx.t_frame[1] < 63400 || rx.t_frame[2] - rx.t_frame[1] > 63600) begin
            $display("ECHEC : periode de trame %0t ps (attendu 63 492)", rx.t_frame[2] - rx.t_frame[1]); err = err + 1;
        end
        // 2) remplissage SANS PLAY : la FIFO garde tout
        for (k = 0; k < 40; k = k + 1) push({k[7:0] * 8'd5 + 8'd3, 8'hFF - k[7:0]});
        if (stat_q[10:0] != 11'd40) begin $display("ECHEC : niveau %0d au lieu de 40", stat_q[10:0]); err = err + 1; end
        wait_frames(4);
        if (stat_q[10:0] != 11'd40 || stat_q[15]) begin $display("ECHEC : sans PLAY la FIFO ne doit pas bouger (%h)", stat_q); err = err + 1; end
        // 3) PLAY + AMP, volume plein : 80 échantillons dans l'ordre octet haut puis octet bas
        for (k = 0; k < 40; k = k + 1) begin
            exp[2*k]   = expect(k[7:0] * 8'd5 + 8'd3, 3'd0);
            exp[2*k+1] = expect(8'hFF - k[7:0], 3'd0);
        end
        f0 = rx.nframes;
        wr_ctrl(8'h03);
        if (ctrl_q != 8'h03 || pa_en !== 1'b1) begin $display("ECHEC : AUD_CTRL relu %h, PA_EN %b", ctrl_q, pa_en); err = err + 1; end
        wait (stat_q[10:0] == 0);
        wait_frames(6);
        check_seq(f0, 80, "lecture");
        if (exp[0] == 16'h0000) begin $display("ECHEC test mal construit"); err = err + 1; end
        // 4) FIFO vide avec PLAY : sous-débit signalé, silence en sortie, effacé à la lecture
        if (!stat_q[15]) begin $display("ECHEC : sous-debit non signale"); err = err + 1; end
        rd_stat;
        if (stat_q[15]) begin $display("ECHEC : sous-debit non efface par la lecture"); err = err + 1; end
        // 5) volume : décalage de 2 (÷4)
        wr_ctrl(8'h23);
        for (k = 0; k < 8; k = k + 1) begin push({8'hF0 - k[7:0], 8'h10 + k[7:0]}); exp[2*k] = expect(8'hF0 - k[7:0], 3'd2); exp[2*k+1] = expect(8'h10 + k[7:0], 3'd2); end
        f0 = rx.nframes;
        wait (stat_q[10:0] == 0); wait_frames(6);
        check_seq(f0, 16, "volume");
        // 6) débordement : 1 025 mots sans PLAY
        wr_ctrl(8'h02); rd_stat;
        for (k = 0; k < 1025; k = k + 1) push(16'h8181);
        if (stat_q[10:0] != 11'd1024 || !stat_q[14]) begin $display("ECHEC : debordement (%h)", stat_q); err = err + 1; end
        // 7) vidage
        wr_ctrl(8'h82);
        if (stat_q[10:0] != 11'd0) begin $display("ECHEC : vidage (%h)", stat_q); err = err + 1; end
        if (ctrl_q != 8'h02) begin $display("ECHEC : le bit 7 ne doit pas rester (%h)", ctrl_q); err = err + 1; end
        rd_stat;
        // 8) écriture et lecture en même temps : un flux continu de 200 mots poussés à la cadence de lecture
        wr_ctrl(8'h03);
        for (k = 0; k < 100; k = k + 1) begin
            push({k[7:0], 8'hA5});
            exp[2*k] = expect(k[7:0], 3'd0); exp[2*k+1] = expect(8'hA5, 3'd0);
        end
        f0 = rx.nframes;
        wait (stat_q[10:0] == 0); wait_frames(4);
        // le 1er échantillon vaut 0x00 → -32768 : non nul, check_seq le retrouve
        check_seq(f0 - 2, 200, "flux");
        if (rx.bad_len) begin $display("ECHEC : %0d mots I2S de longueur differente de 16", rx.bad_len); err = err + 1; end
        if (rx.mism)    begin $display("ECHEC : %0d trames avec gauche != droite", rx.mism); err = err + 1; end
        if (err == 0) $display("OK   tb_audio_ref : I2S 16 bits, BCLK 504 kHz, fs 15 750 Hz, %0d trames, octet haut d'abord, volume, FIFO (niveau, sous-debit, debordement, vidage), PA_EN", rx.nframes);
        else          $display("ECHEC tb_audio_ref : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_core_av_ref : im1r_core + programme de test (build/av_prog.hex)
// =============================================================================
module tb_core_av_ref;
    reg clk = 0, rst = 0;
    always #19.841 clk = ~clk;
    reg clk_usb = 0;
    always #41.667 clk_usb = ~clk_usb;
    wire [9:0] qr, qg, qb;
    wire bclk, ws, din, pa_en, halted;
    wire [5:0] leds;
    im1r_core #(.MONITOR_HEX("build/av_prog.hex"), .FONT_HEX("font_ref.hex")) dut (
        .clk_pix(clk), .rst_pix_n(rst), .rst_vid_n(rst), .clk_usb(clk_usb), .rst_usb_n(rst),
        .btn_s2(1'b0), .leds(leds), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .i2s_bclk(bclk), .i2s_ws(ws), .i2s_din(din), .pa_en(pa_en), .halted(halted));
    i2s_rx rx (.bclk(bclk), .ws(ws), .din(din));

    function [7:0] dec;
        input [9:0] s;
        reg [7:0] t; integer j;
        begin
            t = s[9] ? ~s[7:0] : s[7:0];
            dec[0] = t[0];
            for (j = 1; j < 8; j = j + 1) dec[j] = s[8] ? (t[j] ^ t[j-1]) : ~(t[j] ^ t[j-1]);
        end
    endfunction
    function [15:0] smp_exp;            // 8 bits non signé → signé 16 bits (volume plein)
        input [7:0] u;
        smp_exp = {~u[7], u[6:0], 8'h00};
    endfunction
    reg [9:0] x1, y1, x2, y2, x3, y3;
    always @(posedge clk) begin
        x1 <= dut.u_video.x; y1 <= dut.u_video.y; x2 <= x1; y2 <= y1; x3 <= x2; y3 <= y2;
    end

    integer err = 0, k, j, start, nchk = 0;
    reg [23:0] rgb, exp_rgb; reg on;
    initial begin
        #200 rst = 1;
        wait (halted === 1'b1);
        // RAM : ce que le programme a relu (voir outils/test_av_prog.py)
        //   0x0F80 VID_MODE, 0x0F81 VID_COLORS, 0x0F82 AUD_CTRL, 0x0F83 AUD_STAT (après remplissage),
        //   0x0F84 VID_FRAME avant attente, 0x0F85 après attente de 2 changements
        if (dut.u_ram.mem[16'h0F80] != 16'h0001) begin $display("ECHEC VID_MODE relu %h", dut.u_ram.mem[16'h0F80]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F81] != 16'h000F) begin $display("ECHEC VID_COLORS relu %h", dut.u_ram.mem[16'h0F81]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F82] != 16'h0003) begin $display("ECHEC AUD_CTRL relu %h", dut.u_ram.mem[16'h0F82]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F83] != 16'h0010) begin $display("ECHEC AUD_STAT relu %h (attendu 16 mots)", dut.u_ram.mem[16'h0F83]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F85] != dut.u_ram.mem[16'h0F84] + 16'd2) begin
            $display("ECHEC VID_FRAME %h -> %h", dut.u_ram.mem[16'h0F84], dut.u_ram.mem[16'h0F85]); err = err + 1;
        end
        if (pa_en !== 1'b1) begin $display("ECHEC PA_EN"); err = err + 1; end
        // écran : une image entière, motif écrit par le CPU = mot (ligne*16+col) XOR 0x5A5A
        wait (dut.u_video.x == 0 && dut.u_video.y == 0);
        repeat (4) @(posedge clk);
        while (!(x3 == 799 && y3 == 524)) begin
            @(posedge clk); #1;
            if (x3 >= 64 && x3 < 576 && y3 >= 48 && y3 < 432) begin
                k = ((y3 - 48) / 2) * 16 + ((x3 - 64) / 2) / 16;
                on = ((k ^ 16'h5A5A) >> (15 - ((x3 - 64) / 2) % 16)) & 1;
                exp_rgb = on ? 24'hFFFFFF : 24'h000000;
                rgb = {dec(qr), dec(qg), dec(qb)};
                nchk = nchk + 1;
                if (rgb !== exp_rgb) begin
                    if (err < 8) $display("ECHEC pixel (%0d,%0d) %h au lieu de %h", x3, y3, rgb, exp_rgb); err = err + 1;
                end
            end
        end
        // son : les 32 échantillons 0x10, 0x11 … 0x2F (octet haut puis bas), sans trou
        start = -1;
        for (k = 0; k < rx.nframes && start < 0; k = k + 1) if (rx.smp[k] !== 16'h0000) start = k;
        if (start < 0) begin $display("ECHEC : aucun son"); err = err + 1; end
        else for (j = 0; j < 32; j = j + 1)
            if (rx.smp[start + j] !== smp_exp(8'h10 + j[7:0])) begin
                if (err < 12) $display("ECHEC son %0d : %h", j, rx.smp[start + j]); err = err + 1;
            end
        if (err == 0) $display("OK   tb_core_av_ref : le CPU passe en mode graphique (%0d pixels verifies), relit VID_*, AUD_*, attend 2 images avec VID_FRAME, joue 32 echantillons par l'I2S", nchk);
        else          $display("ECHEC tb_core_av_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_core_av_ref : delai depasse"); $finish; end
endmodule


// =============================================================================
//  Esclave SPI de test (mode 0) : envoie la suite d'octets (n*37+11) mod 256, bit de poids fort
//  d'abord, change MISO sur le front DESCENDANT de SCK. Compte les octets envoyés.
// =============================================================================
module spi_stream_slave (input sck, input cs_n, output reg miso);
    integer n = 0, bitn = 7;
    function [7:0] b; input integer k; b = (k * 37 + 11) & 8'hFF; endfunction
    initial miso = 1'b1;
    always @(negedge cs_n) begin bitn = 7; miso = b(n) >> 7; end
    always @(negedge sck) if (!cs_n) begin
        if (bitn == 0) begin n = n + 1; bitn = 7; end
        else bitn = bitn - 1;
        miso = (b(n) >> bitn) & 1;
    end
endmodule


// =============================================================================
//  tb_sdword_ref : lecture de la carte par mots (SD_WORD / SD_WLAST), programme build/sdw_prog.hex
// =============================================================================
module tb_sdword_ref;
    reg clk = 0, rst = 0;
    always #19.841 clk = ~clk;
    reg clk_usb = 0;
    always #41.667 clk_usb = ~clk_usb;
    wire sck, mosi, cs, miso, halted;
    im1r_core #(.MONITOR_HEX("build/sdw_prog.hex"), .FONT_HEX("font_ref.hex")) dut (
        .clk_pix(clk), .rst_pix_n(rst), .rst_vid_n(rst), .clk_usb(clk_usb), .rst_usb_n(rst),
        .btn_s2(1'b0), .leds(), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(sck), .sd_mosi(mosi), .sd_cs(cs), .sd_miso(miso),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(), .tmds_g(), .tmds_b(),
        .i2s_bclk(), .i2s_ws(), .i2s_din(), .pa_en(), .halted(halted));
    spi_stream_slave card (.sck(sck), .cs_n(~cs), .miso(miso));
    function [7:0] b; input integer k; b = (k * 37 + 11) & 8'hFF; endfunction

    integer err = 0, i, cyc = 0, c_first = -1, c_last = 0, nrd = 0, len = 0, max_len = 0;
    always @(posedge clk) cyc = cyc + 1;
    // durée d'un échange de 16 bits : du lancement (sw_st 0 → 1) à la fin (2 → 0)
    reg [1:0] st_prev = 0; integer c_start = 0;
    always @(posedge clk) begin
        if (st_prev == 0 && dut.sw_st == 1) c_start = cyc;
        if (st_prev == 2 && dut.sw_st == 0) begin len = cyc - c_start; if (len > max_len) max_len = len; end
        st_prev = dut.sw_st;
    end
    // rythme des lectures de SD_WORD par le programme
    always @(posedge clk) if (dut.io_re && dut.d_addr[7:0] == 8'h53) begin
        if (c_first < 0) c_first = cyc;
        c_last = cyc; nrd = nrd + 1;
    end
    initial begin
        #200 rst = 1;
        wait (halted === 1'b1);
        for (i = 0; i < 3; i = i + 1)
            if (dut.u_ram.mem[16'h0F80 + i] !== {8'h00, b(i)}) begin
                $display("ECHEC octet %0d : %h", i, dut.u_ram.mem[16'h0F80 + i]); err = err + 1;
            end
        for (i = 0; i < 41; i = i + 1)
            if (dut.u_ram.mem[16'h0F90 + i] !== {b(3 + 2*i), b(4 + 2*i)}) begin
                if (err < 8) $display("ECHEC mot %0d : %h au lieu de %h", i, dut.u_ram.mem[16'h0F90 + i], {b(3 + 2*i), b(4 + 2*i)});
                err = err + 1;
            end
        if (dut.u_ram.mem[16'h0F90 + 41] !== 16'h0000) begin $display("ECHEC SD_STATUS apres SD_WLAST"); err = err + 1; end
        if (dut.u_ram.mem[16'h0F90 + 42] !== {8'h00, b(85)}) begin $display("ECHEC octet apres les mots : %h", dut.u_ram.mem[16'h0F90 + 42]); err = err + 1; end
        if (card.n != 86) begin $display("ECHEC : %0d octets envoyes par la carte au lieu de 86", card.n); err = err + 1; end
        if (err == 0) $display("OK   tb_sdword_ref : SD_DATA, 40 x SD_WORD puis SD_WLAST justes ; echange de 16 bits = %0d cycles, une lecture tous les %0d cycles en moyenne",
                               max_len, (c_last - c_first) / (nrd - 1));
        else          $display("ECHEC tb_sdword_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #20_000_000; $display("ECHEC tb_sdword_ref : delai depasse"); $finish; end
endmodule

// =============================================================================
//  tb_core_attr_ref : le vrai CPU écrit la mémoire d'attributs (0x8C00–0x8D7F), passe en VID_MODE = 3,
//  relit ses écritures ; le banc vérifie l'écran pixel par pixel (build/attr_prog.hex, outils/test_av_prog.py)
// =============================================================================
module tb_core_attr_ref;
    reg clk = 0, rst = 0;
    always #19.841 clk = ~clk;
    reg clk_usb = 0;
    always #41.667 clk_usb = ~clk_usb;
    wire [9:0] qr, qg, qb;
    wire halted;
    im1r_core #(.MONITOR_HEX("build/attr_prog.hex"), .FONT_HEX("font_ref.hex")) dut (
        .clk_pix(clk), .rst_pix_n(rst), .rst_vid_n(rst), .clk_usb(clk_usb), .rst_usb_n(rst),
        .btn_s2(1'b0), .leds(), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .i2s_bclk(), .i2s_ws(), .i2s_din(), .pa_en(), .halted(halted));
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
    integer err = 0, k, nchk = 0, bx, by, cidx, ncol = 0;
    reg [15:0] aw, vw; reg [7:0] cel; reg on; reg [23:0] exp_rgb, rgb, last_rgb = 24'h000000;
    initial begin
        #200 rst = 1;
        wait (halted === 1'b1);
        if (dut.u_ram.mem[16'h0F80] != 16'h0003) begin $display("ECHEC VID_MODE relu %h (attendu 3)", dut.u_ram.mem[16'h0F80]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F81] != 16'h1234 + 16'd5 * 16'h0307) begin $display("ECHEC attribut 5 relu %h", dut.u_ram.mem[16'h0F81]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F82] != 16'h1234 + 16'd383 * 16'h0307) begin $display("ECHEC attribut 383 relu %h", dut.u_ram.mem[16'h0F82]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F83] != 16'h5A5A) begin $display("ECHEC VRAM ecrasee par les attributs : %h", dut.u_ram.mem[16'h0F83]); err = err + 1; end
        wait (dut.u_video.x == 0 && dut.u_video.y == 0);
        repeat (4) @(posedge clk);
        while (!(x3 == 799 && y3 == 524)) begin
            @(posedge clk); #1;
            if (x3 >= 64 && x3 < 576 && y3 >= 48 && y3 < 432) begin
                bx = (x3 - 64) / 2; by = (y3 - 48) / 2;
                vw = (by * 16 + bx / 16) ^ 16'h5A5A;
                on = (vw >> (15 - bx % 16)) & 1;
                cidx = (by / 8) * 32 + bx / 8;
                aw = 16'h1234 + (cidx / 2) * 16'h0307;
                cel = (cidx % 2 == 0) ? aw[15:8] : aw[7:0];
                exp_rgb = pal(on ? cel[3:0] : cel[7:4]);
                rgb = {dec(qr), dec(qg), dec(qb)};
                nchk = nchk + 1;
                if (rgb !== exp_rgb) begin
                    if (err < 8) $display("ECHEC pixel (%0d,%0d) %h au lieu de %h", x3, y3, rgb, exp_rgb); err = err + 1;
                end
                if (rgb !== last_rgb) ncol = ncol + 1;
                last_rgb = rgb;
            end
        end
        if (ncol < 2000) begin $display("ECHEC : l'image est trop uniforme (%0d changements de couleur)", ncol); err = err + 1; end
        if (err == 0) $display("OK   tb_core_attr_ref : le CPU ecrit 384 attributs en 0x8C00, passe en VID_MODE=3 et relit ; %0d pixels verifies (%0d changements de couleur)", nchk, ncol);
        else          $display("ECHEC tb_core_attr_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_core_attr_ref : delai depasse"); $finish; end
endmodule

module tb_core_pal_ref;
    reg clk = 0, rst = 0;
    always #19.841 clk = ~clk;
    reg clk_usb = 0;
    always #41.667 clk_usb = ~clk_usb;
    wire [9:0] qr, qg, qb;
    wire halted;
    im1r_core #(.MONITOR_HEX("build/pal_prog.hex"), .FONT_HEX("font_ref.hex")) dut (
        .clk_pix(clk), .rst_pix_n(rst), .rst_vid_n(rst), .clk_usb(clk_usb), .rst_usb_n(rst),
        .btn_s2(1'b0), .leds(), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .i2s_bclk(), .i2s_ws(), .i2s_din(), .pa_en(), .halted(halted));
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
    integer err = 0, k, nchk = 0, bx, by, ncol = 0;
    reg [15:0] vw; reg on; reg [23:0] exp_rgb, rgb, last_rgb = 24'h000000;
    initial begin
        #200 rst = 1;
        wait (halted === 1'b1);
        if (dut.u_ram.mem[16'h0F80] != 16'h0006) begin $display("ECHEC PAL_ADDR relu %h (attendu 6)", dut.u_ram.mem[16'h0F80]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F81] != 16'h0123) begin $display("ECHEC entree 3 relue %h", dut.u_ram.mem[16'h0F81]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F82] != 16'h0003) begin $display("ECHEC la relecture a fait avancer PAL_ADDR : %h", dut.u_ram.mem[16'h0F82]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F83] != 16'h0FED) begin $display("ECHEC entree 4 relue %h", dut.u_ram.mem[16'h0F83]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F84] != 16'h0000) begin $display("ECHEC PAL_ADDR apres 15 : %h (attendu 0)", dut.u_ram.mem[16'h0F84]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F85] != 16'h0123) begin $display("ECHEC entree 0 relue %h (12 bits)", dut.u_ram.mem[16'h0F85]); err = err + 1; end
        if (dut.u_ram.mem[16'h0F86] != 16'h0009) begin $display("ECHEC VID_MODE relu %h (attendu 9)", dut.u_ram.mem[16'h0F86]); err = err + 1; end
        wait (dut.u_video.x == 0 && dut.u_video.y == 0);
        repeat (4) @(posedge clk);
        while (!(x3 == 799 && y3 == 524)) begin
            @(posedge clk); #1;
            if (x3 >= 64 && x3 < 576 && y3 >= 48 && y3 < 432) begin
                bx = (x3 - 64) / 2; by = (y3 - 48) / 2;
                vw = (by * 16 + bx / 16) ^ 16'h5A5A;
                on = (vw >> (15 - bx % 16)) & 1;
                exp_rgb = on ? 24'h00AA55 : 24'h112233;          // entree 5 = 0x0A5 (encre), entree 3 = 0x123 (fond)
                rgb = {dec(qr), dec(qg), dec(qb)};
                nchk = nchk + 1;
                if (rgb !== exp_rgb) begin
                    if (err < 8) $display("ECHEC pixel (%0d,%0d) %h au lieu de %h", x3, y3, rgb, exp_rgb); err = err + 1;
                end
                if (rgb !== last_rgb) ncol = ncol + 1;
                last_rgb = rgb;
            end
        end
        if (ncol < 2000) begin $display("ECHEC : l'image est trop uniforme (%0d changements de couleur)", ncol); err = err + 1; end
        if (err == 0) $display("OK   tb_core_pal_ref : le CPU programme la palette (PAL_ADDR/PAL_DATA, relecture, repli a 0), passe en VID_MODE=9 ; %0d pixels verifies (%0d changements de couleur)", nchk, ncol);
        else          $display("ECHEC tb_core_pal_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_core_pal_ref : delai depasse"); $finish; end
endmodule

