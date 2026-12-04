`timescale 1ns/1ps
// Banc : arcenciel.asm (delai raccourci a 2 ms) envoye par l'UART puis execute sur le vrai moniteur simule
module tb_rainbow_ref;
    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;
    always #41.6667 clk_usb = ~clk_usb;
    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;

    localparam CPB = 219;
    localparam real BIT = CPB * 39.6826;
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;
    wire [9:0] qr, qg, qb;
    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb), .halted(halted));

    reg [7:0] txlog [0:8191];
    integer n = 0, b, err = 0;
    reg [7:0] cur;
    always begin
        wait (uart_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = uart_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end

    task send_byte; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*80-1:0] s; integer i, len;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
            for (i = len - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
        end
    endtask
    task send_hex4; input [15:0] v; integer i; reg [3:0] d;      // « 4 chiffres hexa en majuscules » + CR
        begin
            for (i = 3; i >= 0; i = i - 1) begin
                d = v[4*i +: 4];
                send_byte(d < 10 ? 8'h30 + d : 8'h37 + d);
            end
            send_byte(8'h0D);
        end
    endtask

    // nombre de « : » (deux-points + espace) reçus depuis l'octet « from »
    integer cc, ci;
    task count_colons; input integer from;
        begin
            cc = 0;
            for (ci = from; ci + 1 < n; ci = ci + 1)
                if (txlog[ci] == 8'h3A && txlog[ci+1] == 8'h20) cc = cc + 1;
        end
    endtask
    task wait_colons; input integer from, target; integer t;
        begin
            t = 0; count_colons(from);
            while (cc < target && t < 20000) begin #(BIT); t = t + 1; count_colons(from); end
            if (cc < target) begin $display("ECHEC : attente de %0d invites, recu %0d", target, cc); err = err + 1; end
        end
    endtask
    task wait_prompt; input integer from; integer t;               // attend « > » en fin de journal
        begin
            t = 0;
            while (!(n >= from + 2 && txlog[n-2] == 8'h3E && txlog[n-1] == 8'h20) && t < 20000) begin #(BIT); t = t + 1; end
            if (t >= 20000) begin $display("ECHEC : pas d'invite > apres l'octet %0d", from); err = err + 1; end
            #(BIT*40);
        end
    endtask

    integer mark = 0;
    task expect_s; input [8*80-1:0] pat; integer i, j, len; reg ok, found;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (pat[8*i +: 8] != 0) len = i + 1;
            found = 0;
            for (i = mark; i + len <= n && !found; i = i + 1) begin
                ok = 1;
                for (j = 0; j < len; j = j + 1) if (txlog[i+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                if (ok) begin found = 1; mark = i + len; end
            end
            if (!found) begin
                $display("ECHEC : %0s absent apres l'octet %0d (recu %0d octets)", pat, mark, n);
                err = err + 1;
            end
        end
    endtask

    function [7:0] hexch; input [3:0] d; hexch = (d < 10) ? 8'h30 + d : 8'h37 + d; endfunction
    function [31:0] hex4; input [15:0] v;                     // 4 chiffres hexa en majuscules (ASCII)
        hex4 = {hexch(v[15:12]), hexch(v[11:8]), hexch(v[7:4]), hexch(v[3:0])};
    endfunction
    reg [15:0] w [0:1023];
    reg [8*80-1:0] line;
    reg [15:0] ad;
    integer nw, i, base, sent, n0;

    // Envoie le programme déjà lu dans w[] (nw mots) à l'adresse 1100 : mêmes règles que im1send.py
    task upload;
        begin
            n0 = n; base = n;
            send_str("e 1100\015");
            wait_colons(base, 1);
            sent = 0;
            for (i = 0; i < nw; i = i + 1) begin
                count_colons(base);
                while (sent - (cc - 1) >= 2) begin #(BIT); count_colons(base); end   // fenêtre de 2 lignes
                send_hex4(w[i]);
                sent = sent + 1;
            end
            wait_colons(base, nw + 1);
            send_byte(8'h0D);                                          // ligne vide : fin de saisie
            wait_prompt(base);
            // l'écho doit être exact : « e 1100 », puis pour chaque mot « aaaa: wwww »
            mark = n0;
            expect_s("e 1100\015\012");
            for (i = 0; i < nw; i = i + 1) begin
                ad = 16'h1100 + i;
                line = {hex4(ad), ": ", hex4(w[i]), 8'h0D, 8'h0A};
                expect_s(line);
            end
            ad = 16'h1100 + nw;
            line = {hex4(ad), ": ", 8'h0D, 8'h0A, "> "};
            expect_s(line);
        end
    endtask

    reg [3:0] tab [0:6];
    reg [8*13-1:0] txt;
    integer phase_found, snap, p, k, okp, nphases, seen_mask;
    reg [15:0] vcell;
    task find_phase;                       // lit la VRAM : quelle phase de l'arc-en-ciel est affichée ? (-1 = incohérent)
        begin
            phase_found = -1;
            for (p = 0; p < 7; p = p + 1) begin
                okp = 1;
                for (k = 0; k < 13; k = k + 1) begin
                    vcell = dut.u_vram.mem[12'h481 + k];
                    if (vcell[7:0] !== txt[8*(12-k) +: 8]) okp = 0;                // la bonne lettre
                    if (vcell[15:12] !== 4'h0) okp = 0;                           // fond noir
                    if (vcell[11:8] !== tab[(k + p) % 7]) okp = 0;                // la bonne couleur
                end
                if (okp) phase_found = p;
            end
        end
    endtask

    initial begin
        #500 rst_n = 1;
        #(BIT*600);
        wait_prompt(0);
        tab[0] = 4'hC; tab[1] = 4'h6; tab[2] = 4'hE; tab[3] = 4'hA; tab[4] = 4'hB; tab[5] = 4'h9; tab[6] = 4'hD;
        txt = "Hello, World!";

        for (i = 0; i < 1024; i = i + 1) w[i] = 16'hxxxx;
        $readmemh("build/rainbow_words.hex", w);
        nw = 0; while (w[nw] !== 16'hxxxx && nw < 1024) nw = nw + 1;
        $display("arcenciel : %0d mots", nw);
        upload;

        n0 = n; send_str("g 1100\015");
        #(BIT*40);
        seen_mask = 0; nphases = 0;
        for (snap = 0; snap < 14; snap = snap + 1) begin
            #3_300_000;                                                  // 3,3 ms de simulation (une image dure ~2 ms)
            find_phase;
            if (phase_found >= 0 && !(seen_mask & (1 << phase_found))) begin
                seen_mask = seen_mask | (1 << phase_found); nphases = nphases + 1;
            end
        end
        $display("phases vues : %0d (masque %b)", nphases, seen_mask[6:0]);
        if (nphases < 4) begin $display("ECHEC : l'arc-en-ciel ne defile pas (%0d phases seulement)", nphases); err = err + 1; end

        // une touche tapée dans le terminal arrête le programme : retour au moniteur (« > »)
        send_byte("x");
        wait_prompt(n0);
        mark = n0; expect_s("g 1100\015\012> ");
        if (halted) begin $display("ECHEC : CPU en HALT"); err = err + 1; end
        if (err != 0) begin
            $write("JOURNAL UART (%0d octets) :", n);
            for (b = 0; b < n && b < 700; b = b + 1) $write(" %02h", txlog[b]);
            $write("\n");
        end
        if (err == 0) $display("OK   tb_rainbow_ref : arcenciel.asm envoye par UART, couleurs defilantes dans la VRAM, une touche rend la main");
        else          $display("ECHEC tb_rainbow_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_rainbow_ref : delai depasse (%0d octets recus)", n); $finish; end
endmodule
