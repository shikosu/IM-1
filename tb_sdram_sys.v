`timescale 1ns/1ps
// =============================================================================
//  tb_sdram_sys.v : l'IM-1 COMPLET (im1r_core) branché sur le modèle de la puce SDRAM (phase M5, rapport 08)
// =============================================================================
//  Le vrai moniteur reçoit par l'UART le programme exemples/sdram_test.asm (version courte : banques 509 à 511,
//  512 mots chacune) et l'exécute. Le programme passe par les fenêtres 0xA000 / 0xC000 et les registres BANK0 / BANK1.
//  Le modèle de la puce contrôle tous les délais : une seule violation = ECHEC.
//
//    tb_sdram_ok     SDRAM juste : le programme doit répondre « RESULTAT : OK », le modèle ne doit rien signaler,
//                    et on mesure l'attente du CPU (cycles) à chaque LW et SW dans une fenêtre
//    tb_sdram_fault  la puce inverse un bit à une adresse (banque 510, offset 0x123) : le programme doit répondre ECHEC
//                    en désignant exactement cette adresse
// =============================================================================
module tb_sdram_sys #(parameter FAULT = 0);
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

    // ---- SDRAM : la puce (modèle) ----
    wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n;
    wire [10:0] s_addr;
    wire [1:0]  s_ba;
    wire [3:0]  s_dqm;
    wire [31:0] dq, dq_o;
    wire        dq_oe;
    assign dq = dq_oe ? dq_o : 32'bz;
    wire        s_clk = ~clk_pix;                       // comme O_sdram_clk dans im1r_top (D7)
    // adresse fautive : banque 510, offset 0x123 -> adresse 16 bits, puis index {banque puce, ligne, colonne} du modèle
    localparam [21:0] FA   = (22'd510 << 13) | 22'h0123;
    localparam [20:0] FIDX = {FA[10:9], FA[21:11], FA[8:1]};
    localparam [31:0] FMSK = FA[0] ? 32'h0001_0000 : 32'h0000_0001;
    em638325_model #(.FAULT_EN(FAULT), .FAULT_IDX(FIDX), .FAULT_MASK(FMSK)) chip (
        .clk(s_clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n),
        .dqm(s_dqm), .ba(s_ba), .a(s_addr), .dq(dq));

    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2),
                // Le modele de la puce suit la fiche technique a la lettre : la donnee n'y est valide que pendant UN cycle
                // (l'auto-test sdt_test trouve donc seulement rd_extra = 0 en simulation). La vraie puce est plus tolerante :
                // sur la carte, 0, 1 et 2 marchent et le defaut du coeur est 1 (milieu). Ici on simule donc avec 0.
                .SDRAM_RD_EXTRA(0)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm), .sd_dq_i(dq), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe),
        .halted(halted));

    // ---- mesure de l'attente du CPU : cycles où d_ready = 0, par accès SDRAM ----
    integer stall, rmin = 1000, rmax = 0, wmin = 1000, wmax = 0, nr = 0, nw_ = 0, rsum = 0, wsum = 0;
    reg     cur_w;
    reg     counting = 0;
    always @(posedge clk_pix) begin
        if (dut.sdr_req) begin counting <= 1; stall <= 1; cur_w <= dut.d_we; end   // le cycle de la demande compte déjà 1
        else if (counting) begin
            if (dut.d_ready) begin
                counting <= 0;
                if (cur_w) begin nw_ = nw_ + 1; wsum = wsum + stall; if (stall < wmin) wmin = stall; if (stall > wmax) wmax = stall; end
                else       begin nr  = nr  + 1; rsum = rsum + stall; if (stall < rmin) rmin = stall; if (stall > rmax) rmax = stall; end
            end else stall <= stall + 1;
        end
    end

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


    task expect_not; input [8*40-1:0] pat; integer i, j, len; reg ok;      // le motif ne doit PAS être dans le journal
        begin
            len = 0;
            for (i = 0; i < 40; i = i + 1) if (pat[8*i +: 8] != 0) len = i + 1;
            for (i = 0; i + len <= n; i = i + 1) begin
                ok = 1;
                for (j = 0; j < len; j = j + 1) if (txlog[i+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                if (ok) begin $display("ECHEC : « %0s » ne devrait pas apparaitre (octet %0d)", pat, i); err = err + 1; end
            end
        end
    endtask

    initial begin
        #500 rst_n = 1;
        #(BIT*600);
        wait_prompt(0);
        for (i = 0; i < 1024; i = i + 1) w[i] = 16'hxxxx;
        $readmemh("build/sdram_test_rtl_words.hex", w);
        nw = 0; while (w[nw] !== 16'hxxxx && nw < 1024) nw = nw + 1;
        $display("sdram_test (banques 509 a 511, 512 mots) : %0d mots", nw);
        // le programme est mis directement dans la RAM (l'envoi par l'UART est verifie par tb_send_ref et tb_rainbow_ref :
        // ici il prendrait plus de 10 minutes de simulation)
        for (i = 0; i < nw; i = i + 1) dut.u_ram.mem[16'h1100 + i] = w[i];

        n0 = n; send_str("g 1100\015");
        wait_prompt(n0);                                   // le programme rend la main au moniteur
        mark = n0; expect_s("g 1100\015\012");
        expect_s("registres : fait");
        expect_s("bords des fenetres : fait");
        expect_s("passage 1");
        expect_s("passage 2");
        if (FAULT == 0) begin
            expect_s("RESULTAT : OK, la SDRAM est juste");
            expect_not("ERREUR");
            if (chip.errors != 0) begin $display("ECHEC : le modele de la puce signale %0d violation(s)", chip.errors); err = err + 1; end
            if (nr == 0 || nw_ == 0) begin $display("ECHEC : aucun acces SDRAM compte"); err = err + 1; end
            $display("acces SDRAM comptes : %0d lectures (attente du CPU %0d a %0d cycles), %0d ecritures (%0d a %0d cycles)", nr, rmin, rmax, nw_, wmin, wmax);
            $display("attente moyenne du CPU : %0d.%02d cycles par lecture, %0d.%02d par ecriture", rsum / nr, (rsum * 100 / nr) % 100, wsum / nw_, (wsum * 100 / nw_) % 100);
            $display("puce : %0d ACTIVE, %0d READ, %0d WRITE, %0d REFRESH", chip.n_act, chip.n_read, chip.n_write, chip.n_ref);
        end else begin
            expect_s("ERREUR banque=01FE offset=0123");
            expect_s("RESULTAT : ECHEC");
        end
        if (halted) begin $display("ECHEC : CPU en HALT"); err = err + 1; end
        if (err != 0) begin
            $write("JOURNAL UART (%0d octets) :", n);
            for (b = 0; b < n && b < 900; b = b + 1) $write(" %02h", txlog[b]);
            $write("\n");
        end
        if (err == 0 && FAULT == 0) $display("OK   tb_sdram_ok : l'IM-1 execute sdram_test.asm par les fenetres : SDRAM juste, aucune violation de delai de la puce");
        else if (err == 0)          $display("OK   tb_sdram_fault : la faute de la puce (banque 510, offset 0x123, bit 0 de la moitie haute) est trouvee a la bonne adresse");
        else                        $display("ECHEC tb_sdram_sys : %0d erreur(s)", err);
        $finish;
    end
    initial begin
        #200_000_000;
        $display("ECHEC tb_sdram_sys : delai depasse (%0d octets recus)", n);
        $write("JOURNAL UART :"); for (b = 0; b < n && b < 900; b = b + 1) $write(" %02h", txlog[b]); $write("\n");
        $finish;
    end
endmodule

module tb_sdram_ok;    tb_sdram_sys #(.FAULT(0)) t(); endmodule
module tb_sdram_fault; tb_sdram_sys #(.FAULT(1)) t(); endmodule
