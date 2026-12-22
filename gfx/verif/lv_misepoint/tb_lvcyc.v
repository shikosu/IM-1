// =============================================================================
//  Banc de MISE AU POINT (pas un banc officiel) de LINE_V (0x1F ; Irchystem, rapport 04) : coût en cycles de clk_core, et image.
// =============================================================================
//  Interpréteur (im1gfx_moteur, qui contient la géométrie im1gfx_geo) + triangle (im1gfx_tri) + contrôleur SDRAM (im1gfx_sdram) + modèle de
//  puce à rafales, branchés comme dans gfx/gfx_ref.v (client n°2 partagé par tri_busy). Les mots sont poussés DIRECTEMENT dans la FIFO
//  (1 mot par cycle tant qu'il reste de la place) : la FIFO est toujours en avance sur l'interpréteur, donc les cycles mesurés sont ceux
//  du MOTEUR seul (pas de la liaison du CPU).
//  +dir=<dossier> : cmds.hex, init.hex, exp.hex, meta.hex (n_cmd, n_zone, -, pix256, rej, base de la zone, cerr) écrits par lvcyc.py.
//  Sortie : <dossier>/pops.txt : une ligne par en-tête de commande pris dans la FIFO (« cycle en-tête »), puis « fin cycle » quand le moteur
//  est au repos ; à la fin : zone de SDRAM = attendu (gfx_model.Moteur(ligne_v=True)), GFX_PIX, rejets (tri_rej + geo_rej), cerr.
//  Compilation et lancement : lvcyc.py.
// =============================================================================
`timescale 1ns/1ps
`ifndef LV_TCORE
`define LV_TCORE 13.4680135
`endif
`ifndef LV_CORE_HZ
`define LV_CORE_HZ 74_250_000
`endif
module tb_lvcyc;
    reg clk = 0, rst_n = 0, rst_loc_n = 0;
    initial begin #0.37; forever #(`LV_TCORE / 2.0) clk = ~clk; end
    reg cmd_we = 0; reg [15:0] cmd_d = 0; reg rd_pix = 0;
    wire cmd_lost, cmd_unknown, busy, empty; wire [10:0] free; wire [15:0] pix_cnt;
    wire [15:0] st_state, st_key;
    wire [21:0] o_tb, o_zb; wire [15:0] o_tw, o_th;
    wire geo_rej, tw_we, tri_go, tri_busy, tri_tx; wire [4:0] tw_i; wire [15:0] tw_d; wire [1:0] tri_pix;
    wire [1:0] tx_wl, tx_hl; wire lt_start, lt_pd, lt_v;
    wire swap_wr; wire [5:0] swap_h; wire [15:0] swap_l;
    wire m_req, m_we; wire [20:0] m_addr; wire [8:0] m_len; wire [31:0] m_wdata; wire [1:0] m_wmask;
    wire t_req, t_we; wire [20:0] t_addr; wire [8:0] t_len; wire [31:0] t_wdata; wire [1:0] t_wmask; wire t_rej;
    wire [3:0] sd_ack, sd_wreq, sd_rv; wire [31:0] sd_rdata;
    wire sd_init;
    im1gfx_moteur #(.BURST_MAX(64)) u_moteur (
        .clk(clk), .rst_n(rst_n), .cmd_we(cmd_we), .cmd_d(cmd_d), .cmd_lost(cmd_lost), .cmd_unknown(cmd_unknown),
        .free(free), .busy(busy), .empty(empty), .rd_pix(rd_pix), .pix_cnt(pix_cnt),
        .st_state(st_state), .st_key(st_key), .o_tb(o_tb), .o_zb(o_zb), .o_tw(o_tw), .o_th(o_th),
        .tw_we(tw_we), .tw_i(tw_i), .tw_d(tw_d), .tri_tx(tri_tx), .tri_go(tri_go), .tri_busy(tri_busy), .geo_rej(geo_rej), .pix_add(tri_pix),
        .tx_wl(tx_wl), .tx_hl(tx_hl), .lt_start(lt_start), .lt_pd(lt_pd), .lt_v(lt_v),
        .swap_wr(swap_wr), .swap_h(swap_h), .swap_l(swap_l), .swap_pend(1'b0), .vb_new(1'b0),
        .req(m_req), .we(m_we), .addr(m_addr), .len(m_len), .ack(sd_ack[2] & ~tri_busy), .wreq(sd_wreq[2] & ~tri_busy),
        .wdata(m_wdata), .wmask(m_wmask), .rvalid(sd_rv[2] & ~tri_busy), .rdata(sd_rdata));
    im1gfx_tri #(.BURST_MAX(64)) u_tri (
        .clk(clk), .rst_n(rst_n), .tw_we(tw_we), .tw_i(tw_i), .tw_d(tw_d), .tx(tri_tx), .go(tri_go), .busy(tri_busy),
        .st(st_state[5:0]), .tb(o_tb), .zb(o_zb), .tW(o_tw), .tH(o_th),
        .tx_wl(tx_wl), .tx_hl(tx_hl), .lt_start(lt_start), .lt_pd(lt_pd), .lt_v(lt_v),
        .rej(t_rej), .pix_add(tri_pix),
        .req(t_req), .we(t_we), .addr(t_addr), .len(t_len), .ack(sd_ack[2]), .wreq_in(sd_wreq[2]),
        .wdata(t_wdata), .wmask(t_wmask), .rvalid_in(sd_rv[2]), .rdata(sd_rdata));
    wire sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_dq_oe;
    wire [10:0] sd_addr; wire [1:0] sd_ba; wire [3:0] sd_dqm; wire [31:0] sd_dq_o;
    reg [31:0] sd_dq_i = 32'hz;
    im1gfx_sdram #(.CLK_HZ(`LV_CORE_HZ)) u_sdram (
        .clk(clk), .rst_n(rst_loc_n), .cal(3'b100), .init_done(sd_init),
        .c_req({1'b0, tri_busy ? t_req : m_req, 1'b0, 1'b0}), .c_we({1'b0, tri_busy ? t_we : m_we, 1'b0, 1'b0}),
        .c_addr({21'd0, tri_busy ? t_addr : m_addr, 21'd0, 21'd0}), .c_len({9'd1, tri_busy ? t_len : m_len, 9'd1, 9'd1}),
        .c_ack(sd_ack), .c_wreq(sd_wreq), .c_wdata({32'd0, tri_busy ? t_wdata : m_wdata, 32'd0, 32'd0}),
        .c_wmask({2'b00, tri_busy ? t_wmask : m_wmask, 2'b00, 2'b00}), .c_rvalid(sd_rv), .c_rdata(sd_rdata),
        .sd_cke(sd_cke), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n),
        .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dqm(sd_dqm), .sd_dq_i(sd_dq_i), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe));
    wire chip_clk; assign #(1.0) chip_clk = ~clk;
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
    function [15:0] peek16(input [21:0] a);
        reg [31:0] w;
        begin w = m.mem[{a[10:9], a[21:11], a[8:1]}]; peek16 = a[0] ? w[31:16] : w[15:0]; end
    endfunction
    task chip_put(input [21:0] a, input [15:0] v);
        reg [20:0] ix; reg [31:0] w;
        begin ix = {a[10:9], a[21:11], a[8:1]}; w = m.mem[ix]; if (a[0]) w[31:16] = v; else w[15:0] = v; m.mem[ix] = w; end
    endtask
    reg [15:0] cmds [0:262143];
    reg [15:0] ini  [0:262143];
    reg [15:0] exp  [0:262143];
    reg [31:0] meta [0:7];
    integer ncmd, nzone, i, nbad, errs = 0, nrej = 0, ncerr = 0, cyc = 0, fpop;
    reg [1023:0] dir; reg [2047:0] fn;
    reg [15:0] pixv;
    always @(posedge clk) begin
        cyc = cyc + 1;
        if (t_rej || geo_rej) nrej = nrej + t_rej + geo_rej;
        if (cmd_unknown) ncerr = ncerr + 1;
        if (u_moteur.sh[2] && u_moteur.ishdr) $fdisplay(fpop, "%0d %h", cyc, u_moteur.fq);       // S_FG = 2 : en-tête pris dans la FIFO
        if (u_moteur.geo_busy && !busy) begin errs = errs + 1; $display("  ERREUR busy = 0 alors que la geometrie travaille"); end
        if (cmd_lost) begin errs = errs + 1; $display("  ERREUR mot perdu"); end
    end
    initial begin
        if (!$value$plusargs("dir=%s", dir)) begin $display("ECHEC : +dir manquant"); $finish; end
        $sformat(fn, "%0s/cmds.hex", dir); $readmemh(fn, cmds);
        $sformat(fn, "%0s/init.hex", dir); $readmemh(fn, ini);
        $sformat(fn, "%0s/exp.hex", dir); $readmemh(fn, exp);
        $sformat(fn, "%0s/meta.hex", dir); $readmemh(fn, meta);
        $sformat(fn, "%0s/pops.txt", dir); fpop = $fopen(fn, "w");
        ncmd = meta[0]; nzone = meta[1];
        #(300) rst_loc_n = 1; rst_n = 1;
        i = 0; while (!sd_init && i < 100000) begin @(posedge clk); i = i + 1; end
        if (!sd_init) begin $display("ECHEC : SDRAM jamais prete"); $finish; end
        repeat (300) @(posedge clk);                  // la géométrie a fini son balayage du cache (256 cycles)
        for (i = 0; i < nzone; i = i + 1) chip_put(i + meta[5][21:0], ini[i]);
        i = 0;
        while (i < ncmd) begin
            @(negedge clk);
            if (free > 2) begin cmd_we = 1; cmd_d = cmds[i]; i = i + 1; end
            else cmd_we = 0;
        end
        @(negedge clk); cmd_we = 0;
        i = 0; repeat (5) @(posedge clk);
        while ((busy || !empty) && i < 50_000_000) begin @(posedge clk); i = i + 1; end
        $fdisplay(fpop, "fin %0d", cyc);
        $fclose(fpop);
        if (busy || !empty) begin errs = errs + 1; $display("  moteur jamais au repos sh=%h", u_moteur.sh); end
        nbad = 0;
        for (i = 0; i < nzone; i = i + 1)
            if (peek16(i + meta[5][21:0]) !== exp[i]) begin
                nbad = nbad + 1;
                if (nbad <= 10) $display("  mem[%0d] (A16 %h) = %h, attendu %h", i, i + meta[5][21:0], peek16(i + meta[5][21:0]), exp[i]);
            end
        if (nbad) begin errs = errs + 1; $display("  %0d mots faux", nbad); end
        repeat (5) @(negedge clk); pixv = pix_cnt; rd_pix = 1; @(negedge clk); rd_pix = 0;
        if (pixv !== meta[3][15:0]) begin errs = errs + 1; $display("  PIX = %0d, attendu %0d", pixv, meta[3][15:0]); end
        if (nrej !== meta[4]) begin errs = errs + 1; $display("  REJ = %0d, attendu %0d", nrej, meta[4]); end
        if (ncerr !== meta[6]) begin errs = errs + 1; $display("  CERR = %0d, attendu %0d", ncerr, meta[6]); end
        if (errs == 0) $display("OK lvcyc : %0d mots, zone de %0d mots = modele, PIX %0d, REJ %0d, CERR %0d", ncmd, nzone, pixv, nrej, ncerr);
        else $display("ECHEC lvcyc : %0d erreurs", errs);
        $finish;
    end
endmodule
