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
`timescale 1ns/1ps
module tb_snip_ref;
    reg clk = 0, rst = 0;
    always #19.841 clk = ~clk;
    reg clk_usb = 0;
    always #41.667 clk_usb = ~clk_usb;
    wire [9:0] qr, qg, qb;
    wire bclk, ws, din, pa_en, halted;
    wire [5:0] leds;
    im1r_core #(.MONITOR_HEX("build/snip_prog.hex"), .FONT_HEX("font_ref.hex")) dut (
        .clk_pix(clk), .rst_pix_n(rst), .rst_vid_n(rst), .clk_usb(clk_usb), .rst_usb_n(rst),
        .btn_s2(1'b0), .leds(leds), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .i2s_bclk(bclk), .i2s_ws(ws), .i2s_din(din), .pa_en(pa_en), .halted(halted));
    i2s_rx rx (.bclk(bclk), .ws(ws), .din(din));
    reg [15:0] w [0:1999];
    integer k, i, start, err, nn, nmis;
    reg [15:0] e;
    function [15:0] conv; input [7:0] u; reg [15:0] s; begin s = {~u[7], u[6:0], 8'h00}; conv = {s[15], s[15:1]}; end endfunction
    initial begin
        $readmemh("build/snip_words.txt", w);
        #200 rst = 1;
        wait (halted === 1'b1);
        #4000000;
        // premiere trame non nulle
        start = -1;
        for (k = 0; k < rx.nframes && start < 0; k = k + 1) if (rx.smp[k] !== 16'h0000) start = k;
        $display("trames recues %0d, debut du son a la trame %0d", rx.nframes, start);
        err = 0; nmis = 0; nn = 0;
        for (k = start; k < rx.nframes && k < 8192; k = k + 1) begin
            i = k - start;
            e = (i % 2 == 0) ? conv(w[i/2][15:8]) : conv(w[i/2][7:0]);
            if (i/2 < 2000) begin
                nn = nn + 1;
                if (rx.smp[k] !== e) begin nmis = nmis + 1; if (nmis < 10) $display("ECART trame %0d (echantillon %0d) recu %h attendu %h", k, i, rx.smp[k], e); end
            end
        end
        $display("%0d echantillons compares, %0d ecarts", nn, nmis);
        $finish;
    end
endmodule
