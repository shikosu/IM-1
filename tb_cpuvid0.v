// =============================================================================
//  IM-1 — bancs de l'ETAPE 11 : carte CPU allegee, CPU_VIDEO = 0 (rapport 16 §16)
// =============================================================================
//  Chaque banc met face a face, sur la meme horloge, le meme reset, la meme entree UART et le meme programme :
//    A = im1r_core CPU_VIDEO = 1 (la carte CPU d'avant : reference), carte graphique absente ;
//    B = im1r_core CPU_VIDEO = 0 (carte CPU allegee), carte graphique absente ou presente selon le banc.
//  Chacun a sa puce SDRAM (sdram/sdram_model.v). Le CPU de B n'a ni police, ni tampon de ligne, ni memoire d'attributs, ni TMDS.
//
//    tb_cpuvid0_prog  (carte absente)  programme gfx/verif/cv0_prog.asm, un « PLAY » en miniature : attend 5 changements de
//                     VID_FRAME (relevant TIMER_MS), passe en VID_MODE = 5, ecrit FB_SHOW = 1 et attend que FB_SHOW[1] le suive
//                     (comme play.asm), puis FB_SHOW = 0. Resultats en RAM : identiques chez A et chez B, le CPU arrive au HALT.
//    tb_cpuvid0_mon   (carte absente)  moniteur monitor_uart.hex par l'UART : demarre et repond ; VRAM, registres video,
//                     palette relus ; FB_SHOW ; lecture d'un attribut = 0000 chez B (la carte n'est pas la : pas de blocage),
//                     la valeur ecrite chez A (memoire locale).
//    tb_cpuvid0_card  (carte presente) idem, avec une vraie carte graphique (im1gfx_core, SIM_PETIT) sur le bus : la valeur ecrite
//                     dans un attribut est relue chez B PAR LA CARTE (memoire d'attributs de la carte) ; reponses de B = celles de A.
//  Verifications communes (a chaque cycle de clk_pix apres le reset) :
//    - VID_FRAME de B = VID_FRAME de A, et les compteurs de balayage x, y de B = ceux de A (memes instants, cycle pres) ;
//    - show_l (FB_SHOW[1]) change chez A et chez B au meme endroit du balayage : x = 1, ligne 94 (debut de l'image 4 bits) ;
//    - B n'envoie rien aux encodeurs TMDS (tmds_r/g/b = 0), A si (le banc voit la reference vivante) ;
//    - A (CPU_VIDEO = 1) ne demande jamais d'attente au pont graphique (aucune lecture envoyee a la carte pour un attribut).
//  Compiler :
//    python3 outils/im1asm.py gfx/verif/cv0_prog.asm build/cv0_prog.hex
//    iverilog -g2005 -DIM1_SIM -DCV0_PROG=\"build/cv0_prog.hex\" -s tb_cpuvid0_prog -o build/tb_cpuvid0_prog tb_cpuvid0.v im1_ref.v sdram/sdram_model.v
//    iverilog -g2005 -DIM1_SIM -s tb_cpuvid0_mon  -o build/tb_cpuvid0_mon  tb_cpuvid0.v im1_ref.v sdram/sdram_model.v
//    iverilog -g2005 -DIM1_SIM -s tb_cpuvid0_card -o build/tb_cpuvid0_card tb_cpuvid0.v im1_ref.v sdram/sdram_model.v \
//             gfx/gfx_ref.v gfx/video_gfx.v gfx/tmds_gfx.v gfx/sdram_gfx.v gfx/moteur_gfx.v gfx/tri_gfx.v gfx/geo_gfx.v gfx/verif/sdram_rafale_model.v
//  (le banc « card » seul a besoin des fichiers de la carte graphique ; les deux autres ne les compilent pas.)
// =============================================================================
`timescale 1ns/1ps

`ifndef CV0_PROG
 `define CV0_PROG "build/cv0_prog.hex"
`endif

// ----- une carte CPU (im1r_core) + sa puce SDRAM -----
module cv0_core #(
    parameter CPU_VIDEO  = 1,
    parameter [2:0] GMIR = 3'b111,
    parameter MON        = 1                  // 1 : moniteur (monitor_uart.hex) ; 0 : programme du banc (CV0_PROG)
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       uart_rx,
    output wire       uart_tx,
    output wire       halted,
    output wire       bus_req_gfx,
    output wire       bus_we,
    output wire [7:0] bus_ad_o,
    output wire       bus_ad_oe,
    input  wire [7:0] bus_ad_i,
    input  wire       bus_ack_gfx,
    input  wire       bus_rdy_n_gfx,
    output wire [9:0] tmds_r, tmds_g, tmds_b
);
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
    im1r_core #(.MONITOR_HEX(MON ? "monitor_uart.hex" : `CV0_PROG), .FONT_HEX("font_ref.hex"), .SDRAM_RD_EXTRA(0),
                .GFX_MASK(16'h0C00), .GFX_MIRROR(GMIR), .GFX_WIN(0), .CPU_VIDEO(CPU_VIDEO)) dut (
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(1'b0), .rst_usb_n(1'b0),
        .btn_s2(1'b0), .leds(), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(tmds_r), .tmds_g(tmds_g), .tmds_b(tmds_b),
        .i2s_bclk(), .i2s_ws(), .i2s_din(), .pa_en(),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm), .sd_dq_i(dq), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe),
        .bus_req_es(), .bus_we(bus_we), .bus_ad_o(bus_ad_o), .bus_ad_oe(bus_ad_oe), .bus_ad_i(bus_ad_i),
        .bus_ack_es(1'b0), .bus_rdy_n_es(1'b1),
        .bus_req_gfx(bus_req_gfx), .bus_ack_gfx(bus_ack_gfx), .bus_rdy_n_gfx(bus_rdy_n_gfx),
        .halted(halted));
endmodule

// ----- recepteur UART + recherche de texte (une instance par carte CPU) -----
module cv0_log (input wire tx);
    localparam real BIT = 219 * 39.6825397;
    reg [7:0] buf_ [0:8191];
    integer n = 0, b;
    reg [7:0] cur;
    always begin
        wait (tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = tx; end
        #(BIT);
        buf_[n] = cur; n = n + 1;
    end
    // « s » (au plus 16 caracteres) est-il dans ce qui est arrive depuis l'octet « from » ?
    function found; input integer from; input [8*16-1:0] s;
        integer p, q, len, ok;
        begin
            len = 0;
            for (p = 0; p < 16; p = p + 1) if (s[8*p +: 8] != 0) len = p + 1;
            found = 1'b0;
            for (q = from; q + len <= n; q = q + 1) begin
                ok = 1;
                for (p = 0; p < len; p = p + 1) if (buf_[q + p] !== s[8*(len-1-p) +: 8]) ok = 0;
                if (ok) found = 1'b1;
            end
        end
    endfunction
    // les 4 chiffres hexa qui suivent le premier « : » apres « from » (x si rien)
    function [15:0] hex_after; input integer from;
        integer q, k; reg [3:0] d; reg ok;
        begin
            hex_after = 16'hxxxx;
            ok = 0;
            for (q = from; q + 5 < n && !ok; q = q + 1)
                if (buf_[q] == 8'h3A && buf_[q+1] == 8'h20) begin
                    ok = 1;
                    for (k = 0; k < 4; k = k + 1) begin
                        d = (buf_[q+2+k] >= 8'h41) ? (buf_[q+2+k] - 8'h37) : (buf_[q+2+k] - 8'h30);
                        hex_after[15-4*k -: 4] = d;
                    end
                end
        end
    endfunction
    // l'invite « > » est la derniere chose recue (apres l'octet « from »)
    function prompt; input integer from;
        prompt = (n >= from + 2) && buf_[n-2] == 8'h3E && buf_[n-1] == 8'h20;
    endfunction
endmodule

module cv0_bench #(
    parameter MON  = 1,
    parameter CARD = 0,
    parameter [2:0] GMIR = 3'b111,
    parameter FBSEQ = 1,                        // 1 : la sequence FB_SHOW du moniteur (3 x 2 images d'attente, 100 ms simules) ; 0 : sans (banc « card », plus lent)
    parameter NOM  = "cpuvid0"
) ();
    localparam real TCLK = 39.6825397;
    localparam real BIT  = 219 * TCLK;
    localparam real D    = 4.0;                   // retard des fils du bus (ns)

    reg clk = 0, rst_n = 0, rst_loc_n = 0, run = 1;
    always #(TCLK / 2.0) if (run) clk = ~clk;
    reg uart_rx = 1;
    integer err = 0;

    // ---------------- les deux cartes CPU ----------------
    wire        a_tx, a_halt, a_req, a_we, a_oe, b_tx, b_halt, b_req, b_we, b_oe;
    wire [7:0]  a_ado, b_ado;
    wire [9:0]  a_tr, a_tg, a_tb, b_tr, b_tg, b_tb;
    wire        b_ack, b_rdy_n;
    tri1 [7:0]  a_bus, b_bus;                     // AD vu aux broches de chaque carte CPU
    assign a_bus = a_oe ? a_ado : 8'hzz;
    wire [7:0]  b_drv = b_oe ? b_ado : 8'hzz;
    assign b_bus = b_drv;
    cv0_core #(.CPU_VIDEO(1), .GMIR(GMIR), .MON(MON)) A (
        .clk(clk), .rst_n(rst_n), .uart_rx(uart_rx), .uart_tx(a_tx), .halted(a_halt),
        .bus_req_gfx(a_req), .bus_we(a_we), .bus_ad_o(a_ado), .bus_ad_oe(a_oe), .bus_ad_i(a_bus),
        .bus_ack_gfx(1'b0), .bus_rdy_n_gfx(1'b1), .tmds_r(a_tr), .tmds_g(a_tg), .tmds_b(a_tb));      // carte graphique absente (tirages du .cst)
    cv0_core #(.CPU_VIDEO(0), .GMIR(GMIR), .MON(MON)) B (
        .clk(clk), .rst_n(rst_n), .uart_rx(uart_rx), .uart_tx(b_tx), .halted(b_halt),
        .bus_req_gfx(b_req), .bus_we(b_we), .bus_ad_o(b_ado), .bus_ad_oe(b_oe), .bus_ad_i(b_bus),
        .bus_ack_gfx(b_ack), .bus_rdy_n_gfx(b_rdy_n), .tmds_r(b_tr), .tmds_g(b_tg), .tmds_b(b_tb));

    // ---------------- carte graphique (banc « card ») ou rien ----------------
    wire [47:0] card_attr;
    generate if (CARD) begin : g_card
        wire g_clk, g_rst_n, g_req, g_we;
        assign #(3.0) g_clk   = ~clk;             // bus_clk : clk_pix inversee, comme im1r_top
        assign #(D)   g_rst_n = rst_n;
        assign #(D)   g_req   = b_req;
        assign #(D)   g_we    = b_we;
        wire [7:0] drv_at_g;
        assign #(D) drv_at_g = b_drv;
        tri1 [7:0] bus_g;
        assign bus_g = drv_at_g;
        wire [7:0] g_ad_o; wire g_ad_oe, g_ack, g_rdy_n;
        wire [7:0] g_drv = g_ad_oe ? g_ad_o : 8'hzz;
        assign bus_g = g_drv;
        reg clk_core = 0, clk_pg = 0;
        initial begin #0.37; forever #(13.4680135 / 2.0) if (run) clk_core = ~clk_core; end
        initial begin #1.11; forever #(13.4761 / 2.0) if (run) clk_pg = ~clk_pg; end
        wire        sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
        wire [10:0] sd_addr;
        wire [1:0]  sd_ba;
        wire [3:0]  sd_dqm;
        wire [31:0] sd_dq_o;
        reg  [31:0] sd_dq_i = 32'hz;
        im1gfx_core #(.VIDEO_720P(1), .SIM_PETIT(1), .CORE_HZ(74_250_000), .FONT_HEX("font_ref.hex"),
                      .SDCAL_INIT(3'b100), .SELFTEST_WORDS(64)) g (
            .bus_clk(g_clk), .bus_rst_n(g_rst_n), .bus_req(g_req), .bus_we(g_we),
            .bus_ad_i(bus_g), .bus_ad_o(g_ad_o), .bus_ad_oe(g_ad_oe), .bus_ack(g_ack), .bus_rdy_n(g_rdy_n),
            .clk_core(clk_core), .clk_pix(clk_pg), .rst_loc_n(rst_loc_n),
            .pll_vid_lock(1'b1), .pll_core_lock(1'b1),
            .tmds_r(), .tmds_g(), .tmds_b(), .dbg_rgb(), .dbg_de(), .dbg_hs(), .dbg_vs(),
            .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
            .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm),
            .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .leds());
        wire [7:0] g_drv_at_cpu;
        assign #(D) g_drv_at_cpu = g_drv;
        assign b_bus = g_drv_at_cpu;
        assign #(D) b_ack   = g_ack;
        assign #(D) b_rdy_n = g_rdy_n;
        // la puce SDRAM de la carte graphique (fils « de carte » : 1 ns, comme tb_gher)
        wire chip_clk;
        assign #(1.0) chip_clk = ~clk_core;
        reg        c_cke = 1, c_cs_n = 1, c_ras_n = 1, c_cas_n = 1, c_we_n = 1;
        reg [10:0] c_addr = 0; reg [1:0] c_ba = 0; reg [3:0] c_dqm = 4'hF; reg [31:0] c_dq_t = 32'hz;
        always @(sd_cke)   c_cke   <= #(1.0) sd_cke;
        always @(sd_cs_n)  c_cs_n  <= #(1.0) sd_cs_n;
        always @(sd_ras_n) c_ras_n <= #(1.0) sd_ras_n;
        always @(sd_cas_n) c_cas_n <= #(1.0) sd_cas_n;
        always @(sd_we_n)  c_we_n  <= #(1.0) sd_we_n;
        always @(sd_addr)  c_addr  <= #(1.0) sd_addr;
        always @(sd_ba)    c_ba    <= #(1.0) sd_ba;
        always @(sd_dqm)   c_dqm   <= #(1.0) sd_dqm;
        always @(sd_dq_oe or sd_dq_o) c_dq_t <= #(1.0) (sd_dq_oe ? sd_dq_o : 32'hz);
        tri [31:0] dq_chip;
        assign dq_chip = c_dq_t;
        always @(dq_chip) sd_dq_i <= #(1.0) dq_chip;
        em638325_rafale m (
            .clk(chip_clk), .cke(c_cke), .cs_n(c_cs_n), .ras_n(c_ras_n), .cas_n(c_cas_n), .we_n(c_we_n),
            .dqm(c_dqm), .ba(c_ba), .a(c_addr), .dq(dq_chip));
        assign card_attr = {g.u_attr.mem[0], g.u_attr.mem[383], g.u_attr.mem[5]};      // memoire d'attributs de la carte
    end else begin : g_nocard
        assign card_attr = 48'd0;
        assign b_ack   = 1'b0;                    // tirages du .cst : ACK_GFX vers le bas, RDY_N_GFX vers le haut = carte absente
        assign b_rdy_n = 1'b1;
    end endgenerate

    // ---------------- surveillance a chaque cycle ----------------
    wire [15:0] a_vf = A.dut.vframe;
    wire [15:0] b_vf = B.dut.vframe;
    wire [9:0]  a_x  = A.dut.u_video.x,   a_y = A.dut.u_video.y;
    wire [9:0]  b_x  = B.dut.u_video.x, b_y = B.dut.u_video.y;
    reg  live = 0;                                 // surveillance armee (apres le reset)
    reg  a_sl = 0, b_sl = 0;
    integer n_vfdiff = 0, n_xydiff = 0, n_tmdsB = 0, n_tmdsA = 0, n_stallA = 0, n_slA = 0, n_slB = 0, n_slbad = 0, n_reqA = 0, n_vfmax = 0;
    always @(posedge clk) if (live) begin
        if (a_vf !== b_vf) begin n_vfdiff = n_vfdiff + 1; if (n_vfdiff <= 3) $display("  [%0s] ERREUR VID_FRAME : A = %0d, B = %0d (t = %0t)", NOM, a_vf, b_vf, $time); end
        if (a_x !== b_x || a_y !== b_y) begin n_xydiff = n_xydiff + 1; if (n_xydiff <= 3) $display("  [%0s] ERREUR balayage : A (%0d, %0d), B (%0d, %0d)", NOM, a_x, a_y, b_x, b_y); end
        if ((b_tr | b_tg | b_tb) !== 10'd0) n_tmdsB = n_tmdsB + 1;
        if ((a_tr | a_tg | a_tb) !== 10'd0) n_tmdsA = n_tmdsA + 1;
        if (A.dut.gb_stall !== 1'b0) n_stallA = n_stallA + 1;       // A : aucune attente du pont graphique (ni lecture envoyee, carte absente)
        if (a_vf > n_vfmax) n_vfmax = a_vf;
        a_sl <= A.dut.show_l; b_sl <= B.dut.show_l;
        if (A.dut.show_l !== a_sl) begin
            n_slA = n_slA + 1;
            if (a_x !== 10'd1 || a_y !== 10'd94) begin n_slbad = n_slbad + 1; $display("  [%0s] ERREUR show_l de A change en (%0d, %0d), attendu (1, 94)", NOM, a_x, a_y); end
        end
        if (B.dut.show_l !== b_sl) begin
            n_slB = n_slB + 1;
            if (b_x !== 10'd1 || b_y !== 10'd94) begin n_slbad = n_slbad + 1; $display("  [%0s] ERREUR show_l de B change en (%0d, %0d), attendu (1, 94)", NOM, b_x, b_y); end
        end
    end
    always @(posedge a_req) n_reqA = n_reqA + 1;

    // Reference INDEPENDANTE du RTL : apres n fronts d'horloge depuis la fin du reset, le balayage est a l'indice L = n mod 420000
    // (x = L mod 800, y = L / 800) et VID_FRAME vaut (n + 36000) / 420000 (+1 quand le balayage quitte (799, 479), c'est-a-dire
    // quand L passe de 383 999 a 384 000 ; 525 lignes de 800 cycles). Verifie chez A et chez B, au front descendant.
    integer nedge = 0, n_refdiff = 0;
    reg [31:0] ref_l;
    always @(posedge clk) if (rst_n) nedge <= nedge + 1;
    always @(negedge clk) if (live && nedge > 0) begin
        ref_l = nedge % 420000;
        if (a_x !== ref_l % 800 || a_y !== ref_l / 800 || b_x !== ref_l % 800 || b_y !== ref_l / 800 ||
            a_vf !== (nedge + 36000) / 420000 || b_vf !== (nedge + 36000) / 420000) begin
            n_refdiff = n_refdiff + 1;
            if (n_refdiff <= 3) $display("  [%0s] ERREUR balayage / VID_FRAME contre la reference (n = %0d) : A (%0d, %0d) vf %0d, B (%0d, %0d) vf %0d, attendu (%0d, %0d) vf %0d",
                                         NOM, nedge, a_x, a_y, a_vf, b_x, b_y, b_vf, ref_l % 800, ref_l / 800, (nedge + 36000) / 420000);
        end
    end

    task check_common;
        begin
            if (n_vfdiff)  begin err = err + 1; $display("  [%0s] ERREUR : VID_FRAME de B different de celui de A pendant %0d cycles", NOM, n_vfdiff); end
            if (n_xydiff)  begin err = err + 1; $display("  [%0s] ERREUR : compteurs de balayage differents pendant %0d cycles", NOM, n_xydiff); end
            if (n_refdiff) begin err = err + 1; $display("  [%0s] ERREUR : balayage ou VID_FRAME differents de la reference (800 x 525, +1 en (799, 479)) pendant %0d cycles", NOM, n_refdiff); end
            if (n_tmdsB)   begin err = err + 1; $display("  [%0s] ERREUR : B envoie du TMDS (%0d cycles non nuls)", NOM, n_tmdsB); end
            if (n_tmdsA == 0) begin err = err + 1; $display("  [%0s] ERREUR : la reference A n'a jamais produit de TMDS (banc aveugle)", NOM); end
            if (n_stallA)  begin err = err + 1; $display("  [%0s] ERREUR : A (CPU_VIDEO = 1) a attendu le pont graphique %0d cycles (lecture envoyee a la carte ?)", NOM, n_stallA); end
            if (n_reqA)    begin err = err + 1; $display("  [%0s] ERREUR : A a leve REQ_GFX %0d fois (carte absente)", NOM, n_reqA); end
            if (n_slbad)   begin err = err + 1; end
            else $display("  [%0s] show_l : %0d changements chez A, %0d chez B, tous en (x = 1, ligne 94)", NOM, n_slA, n_slB);
            if (n_slA != n_slB) begin err = err + 1; $display("  [%0s] ERREUR : show_l change %0d fois chez A et %0d fois chez B", NOM, n_slA, n_slB); end
            if (!n_vfdiff && !n_xydiff && !n_refdiff) $display("  [%0s] VID_FRAME et balayage de B = ceux de A = la reference 800 x 525, a chaque cycle (jusqu'a l'image %0d)", NOM, n_vfmax);
        end
    endtask

    // ---------------- banc « programme » ----------------
    integer t, k;
    reg [15:0] ra, rb;
    task wait_both_halt;
        begin
            t = 0;
            while (!(a_halt && b_halt) && t < 4_000_000) begin @(posedge clk); t = t + 1; end
            if (!a_halt || !b_halt) begin err = err + 1; $display("  [%0s] ERREUR : pas de HALT (A %b, B %b) : un programme qui attend VID_FRAME se fige", NOM, a_halt, b_halt); end
        end
    endtask
    task run_prog;
        reg [15:0] va, vb, ta, tb_;
        begin
            wait_both_halt;
            for (k = 0; k < 16; k = k + 1) begin
                ra = A.dut.u_ram.mem[16'h0F80 + k]; rb = B.dut.u_ram.mem[16'h0F80 + k];
                if (ra !== rb || ^ra === 1'bx) begin err = err + 1; $display("  [%0s] ERREUR RAM[0F%02h] : A = %h, B = %h", NOM, 8'h80 + k, ra, rb); end
            end
            // 5 changements de VID_FRAME : +1 chaque fois ; TIMER_MS : 16 ou 17 ms entre deux
            for (k = 1; k < 5; k = k + 1) begin
                va = B.dut.u_ram.mem[16'h0F80 + k] - B.dut.u_ram.mem[16'h0F80 + k - 1];
                if (va !== 16'd1) begin err = err + 1; $display("  [%0s] ERREUR VID_FRAME saute de %0d (image %0d)", NOM, va, k); end
                ta = B.dut.u_ram.mem[16'h0F88 + k] - B.dut.u_ram.mem[16'h0F88 + k - 1];
                if (ta < 16'd16 || ta > 16'd17) begin err = err + 1; $display("  [%0s] ERREUR TIMER_MS : %0d ms entre deux images (attendu 16 ou 17)", NOM, ta); end
            end
            // FB_SHOW : le programme attend FB_SHOW[1] apres chaque ecriture : 0 ou 1 image (le debut de l'image 4 bits est a la ligne 94)
            if (B.dut.u_ram.mem[16'h0F90] > 16'd1 || B.dut.u_ram.mem[16'h0F91] > 16'd1) begin
                err = err + 1; $display("  [%0s] ERREUR attente de FB_SHOW[1] : %0d et %0d images (attendu 0 ou 1)", NOM, B.dut.u_ram.mem[16'h0F90], B.dut.u_ram.mem[16'h0F91]);
            end else $display("  [%0s] attente de FB_SHOW[1] : %0d image(s) puis %0d image(s), comme A", NOM, B.dut.u_ram.mem[16'h0F90], B.dut.u_ram.mem[16'h0F91]);
            if (B.dut.u_ram.mem[16'h0F92] !== 16'hD0E5) begin err = err + 1; $display("  [%0s] ERREUR : le programme n'est pas alle au bout (0x0F92 = %h)", NOM, B.dut.u_ram.mem[16'h0F92]); end
            else $display("  [%0s] programme : 5 images vues, VID_FRAME +1 a chaque image, TIMER_MS %0d, %0d, %0d, %0d, %0d (16 ou 17 ms entre deux), resultats identiques chez A et B", NOM,
                          B.dut.u_ram.mem[16'h0F88], B.dut.u_ram.mem[16'h0F89], B.dut.u_ram.mem[16'h0F8A], B.dut.u_ram.mem[16'h0F8B], B.dut.u_ram.mem[16'h0F8C]);
        end
    endtask

    // ---------------- banc « moniteur » ----------------
    reg [8*16-1:0] sA, sB;
    integer nA0, nB0;
    task send_byte; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*16-1:0] s; integer i, len;
        begin
            len = 0;
            for (i = 0; i < 16; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
            for (i = len - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
            send_byte(8'h0D);
        end
    endtask
    task wait_prompts;
        begin
            t = 0;
            while (!(la.prompt(nA0) && lb.prompt(nB0)) && t < 3000) begin #(BIT); t = t + 1; end
            if (!la.prompt(nA0)) begin err = err + 1; $display("  [%0s] ERREUR : A ne repond plus (pas d'invite apres \"%0s\")", NOM, sA); end
            if (!lb.prompt(nB0)) begin err = err + 1; $display("  [%0s] ERREUR : B ne repond plus (pas d'invite apres \"%0s\")", NOM, sB); end
        end
    endtask
    task cmd; input [8*16-1:0] s;
        begin
            sA = s; sB = s;
            nA0 = la.n; nB0 = lb.n;
            send_str(s);
            wait_prompts;
        end
    endtask
    // la reponse de A contient ea, celle de B contient eb
    task expect2; input [8*16-1:0] ea; input [8*16-1:0] eb; input [8*40-1:0] what;
        begin
            if (!la.found(nA0, ea)) begin err = err + 1; $display("  [%0s] ERREUR %0s : A n'a pas repondu \"%0s\"", NOM, what, ea); end
            if (!lb.found(nB0, eb)) begin err = err + 1; $display("  [%0s] ERREUR %0s : B n'a pas repondu \"%0s\"", NOM, what, eb); end
            if (la.found(nA0, ea) && lb.found(nB0, eb)) $display("  [%0s] %0s : A \"%0s\", B \"%0s\"", NOM, what, ea, eb);
        end
    endtask
    task wait_frames; input integer nf; integer v0;
        begin
            v0 = b_vf;
            t = 0;
            while (b_vf < v0 + nf && t < 3_000_000) begin @(posedge clk); t = t + 1; end
        end
    endtask
    cv0_log la (.tx(a_tx));
    cv0_log lb (.tx(b_tx));
    reg [8*16-1:0] r_attr1, r_attr2, r_attr3;
    reg [15:0] va, vb;
    initial begin : mon
        if (MON) begin
            #200 rst_n = 1; rst_loc_n = 1; live = 1;
            if (CARD) begin
                t = 0; while (b_rdy_n !== 1'b0 && t < 3_000_000) begin @(posedge clk); t = t + 1; end
                if (b_rdy_n !== 1'b0) begin err = err + 1; $display("  [%0s] ERREUR : la carte graphique ne devient jamais prete", NOM); end
            end
            // 1. demarrage : le moniteur affiche son invite
            nA0 = 0; nB0 = 0; sA = "(demarrage)"; sB = "(demarrage)";
            wait_prompts;
            $display("  [%0s] invite recue : A apres %0d octets, B apres %0d octets", NOM, la.n, lb.n);
            // 2. attributs : ecrits (postes a la carte chez B), relus. Carte absente : B lit 0000 sans se bloquer ; carte presente : B relit par la carte
            r_attr1 = CARD ? "8C05: ABCD" : "8C05: 0000";
            r_attr2 = CARD ? "8D7F: 2222" : "8D7F: 0000";
            r_attr3 = CARD ? "8C00: 7777" : "8C00: 0000";
            cmd("w 8c05 abcd"); cmd("r 8c05"); expect2("8C05: ABCD", r_attr1, "attribut 0x8C05 relu");
            cmd("w 8d7f 2222"); cmd("r 8d7f"); expect2("8D7F: 2222", r_attr2, "attribut 0x8D7F (dernier) relu");
            cmd("w 8c00 7777"); cmd("r 8c00"); expect2("8C00: 7777", r_attr3, "attribut 0x8C00 (premier) relu");
            if (CARD) begin
                if (card_attr !== {16'h7777, 16'h2222, 16'hABCD}) begin
                    err = err + 1; $display("  [%0s] ERREUR : memoire d'attributs de la carte : [0] = %h, [383] = %h, [5] = %h", NOM, card_attr[47:32], card_attr[31:16], card_attr[15:0]);
                end else $display("  [%0s] la carte a bien recu les 3 attributs (mem[5], mem[383], mem[0])", NOM);
            end
            // 3. la VRAM (gardee) : dernier mot de la VRAM, hors des attributs
            cmd("w 8bff 0a5c"); cmd("r 8bff"); expect2("8BFF: 0A5C", "8BFF: 0A5C", "VRAM 0x8BFF relue");
            cmd("w 8010 0541"); cmd("r 8010"); expect2("8010: 0541", "8010: 0541", "VRAM 0x8010 relue");
            // 4. registres video locaux et palette (relus par le CPU)
            cmd("w f011 0003"); cmd("r f011"); expect2("F011: 0003", "F011: 0003", "CURSOR_CTRL relu");
            cmd("w f013 0034"); cmd("r f013"); expect2("F013: 0034", "F013: 0034", "VID_COLORS relu");
            cmd("w f016 0003"); cmd("w f017 0abc"); cmd("w f017 0def"); cmd("w f016 0003");
            cmd("r f017"); expect2("F017: 0ABC", "F017: 0ABC", "palette entree 3 relue");
            cmd("w f016 0004"); cmd("r f017"); expect2("F017: 0DEF", "F017: 0DEF", "palette entree 4 relue");
            cmd("r f016"); expect2("F016: 0004", "F016: 0004", "PAL_ADDR relu");
            // 5. VID_FRAME : lu par le moniteur = valeur courante (a 1 pres)
            cmd("r f014");
            va = la.hex_after(nA0); vb = lb.hex_after(nB0);
            if (va === 16'hxxxx || vb === 16'hxxxx || b_vf < vb || b_vf > vb + 1 || a_vf < va || a_vf > va + 1) begin
                err = err + 1; $display("  [%0s] ERREUR VID_FRAME lu : A %h (courant %0d), B %h (courant %0d)", NOM, va, a_vf, vb, b_vf);
            end else $display("  [%0s] VID_FRAME lu par le moniteur : A %0d, B %0d (courants %0d, %0d)", NOM, va, vb, a_vf, b_vf);
            // 6. FB_SHOW : « affichee » ne suit « demandee » qu'au debut d'une image 4 bits (mode graphique + image 4 bits)
            if (FBSEQ) begin
                cmd("w f015 0001"); wait_frames(2); cmd("r f015"); expect2("F015: 0001", "F015: 0001", "FB_SHOW = 1 en texte : pas affichee");
                cmd("w f012 0001"); wait_frames(2); cmd("r f015"); expect2("F015: 0001", "F015: 0001", "image 1 bit (sans 4 bits) : pas affichee");
                cmd("w f012 0005"); wait_frames(2); cmd("r f015"); expect2("F015: 0003", "F015: 0003", "image 4 bits : FB_SHOW[1] = 1");
                cmd("r f012"); expect2("F012: 0005", "F012: 0005", "VID_MODE relu");
                cmd("w f015 0000"); wait_frames(2); cmd("r f015"); expect2("F015: 0000", "F015: 0000", "FB_SHOW = 0 affichee");
            end
            // 7. fin : le moniteur repond toujours, les deux CPU en marche
            cmd("r 2000");
            // CURSOR_POS est ecrit par le moniteur lui-meme a chaque caractere (on ne peut donc pas le fixer a la main) : meme valeur chez A et chez B
            if (A.dut.cursor_pos !== B.dut.cursor_pos || A.dut.cursor_pos === 12'd0) begin err = err + 1; $display("  [%0s] ERREUR CURSOR_POS : A %0d, B %0d", NOM, A.dut.cursor_pos, B.dut.cursor_pos); end
            else $display("  [%0s] CURSOR_POS (ecrit par le moniteur) identique chez A et chez B : %0d", NOM, B.dut.cursor_pos);
            if (a_halt || b_halt) begin err = err + 1; $display("  [%0s] ERREUR : CPU en HALT (A %b, B %b)", NOM, a_halt, b_halt); end
            check_common;
        end else begin
            #200 rst_n = 1; rst_loc_n = 1; live = 1;
            run_prog;
            check_common;
        end
        if (err == 0) begin
            if (MON && CARD)  $display("OK   %0s : CPU_VIDEO = 0 + carte graphique : le moniteur repond, les attributs ecrits sont relus PAR LA CARTE, VRAM / registres / palette relus, VID_FRAME aux memes instants que CPU_VIDEO = 1", NOM);
            else if (MON)     $display("OK   %0s : CPU_VIDEO = 0, carte graphique absente : le moniteur repond, les attributs relus valent 0000 sans blocage, VRAM / registres / palette relus, VID_FRAME et FB_SHOW aux memes instants que CPU_VIDEO = 1", NOM);
            else              $display("OK   %0s : CPU_VIDEO = 0 : un programme qui attend VID_FRAME et FB_SHOW[1] va au bout, resultats identiques a CPU_VIDEO = 1, VID_FRAME et balayage identiques cycle pres", NOM);
        end else $display("ECHEC %0s : %0d erreur(s)", NOM, err);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC %0s : delai de simulation depasse (t = %0t)", NOM, $time); $finish; end
endmodule

module tb_cpuvid0_prog;
    cv0_bench #(.MON(0), .CARD(0), .NOM("tb_cpuvid0_prog")) b ();
endmodule
module tb_cpuvid0_mon;
    cv0_bench #(.MON(1), .CARD(0), .NOM("tb_cpuvid0_mon")) b ();
endmodule
module tb_cpuvid0_card;
    // GFX_MIRROR = 3'b101 (bit 1 a 0, hors du reglage de im1r_top qui vaut 3'b111) : les attributs ne partent a la carte que par CPU_VIDEO = 0
    cv0_bench #(.MON(1), .CARD(1), .GMIR(3'b101), .FBSEQ(0), .NOM("tb_cpuvid0_card")) b ();
endmodule
