// =============================================================================
//  IM-1 — bancs de test du CLAVIER sur la carte E/S (rapport 15, étape 3 : REMOTE_MASK = 0219, REMOTE_SAFE = 0011)
// =============================================================================
//    tb_kbd_sys         exemples/kbd_sim.asm directement sur le CPU, faux clavier USB branché sur la carte E/S :
//                       énumération, 3 touches retirées une par une, FIFO de 16 + débordement (bit 2 de KBD_STATUS remis
//                       à 0 par sa lecture), FIFO vide = 0, KBD_LEDS ; la LED 4 de la carte E/S s'allume (clavier énuméré)
//    tb_kbd_sys_led3    idem avec LED_MODE = 3 sur la carte E/S (diagnostic de l'énumération du clavier : 011111 à la fin)
//    tb_kbd_sys_absent  idem SANS carte E/S : tout se lit 0x0000 (aucune touche), jamais 0xFFFF
//    tb_kbd_sys_nosafe  CONTROLE NEGATIF : sans carte E/S et sans le bit clavier de REMOTE_SAFE, les lectures rendent 0xFFFF
//                       (le banc doit le voir : c'est ce qui prouve que tb_kbd_sys_absent détecte bien le défaut)
//    tb_kbd_mon         le MONITOR (monitor_uart.hex), clavier sur la carte E/S : « e 2000 », 2 mots tapés au clavier,
//                       RAM relue, écho vérifié sur l'UART de la carte E/S
//  Le faux clavier (fake_keyboard) vient de tb_system_ref.v : compiler les deux fichiers ensemble. Le banc des autres
//  moniteurs « sans carte E/S » avec REMOTE_MASK = 0219 est dans tb_link.v (tb_uart_mon_absent3 / tb_uart_mon_novalue3).
//    iverilog -g2005 -DIM1_SIM -s tb_kbd_sys -o build/tb_kbd_sys tb_kbd.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v
// =============================================================================
`timescale 1ns/1ps

module kbd_wires #(
    parameter ES_PRESENT = 1,
    parameter ROM = "build/kbd_prog.hex",
    parameter [15:0] MASK = 16'h0219,
    parameter [15:0] SAFE = 16'h0011,
    parameter LEDM = 0
) (
    input  wire clk, input wire rst_n, input wire clk_usb, input wire clk27,
    input  wire es_uart_rx, output wire es_uart_tx,
    output wire halted, output wire [5:0] es_led_n
);
    localparam real D = 6.0;
    wire       req, we, ad_oe, ack_cpu, rdy_n_cpu;
    wire [7:0] ad_o;
    tri1 [7:0] bus_cpu;
    wire [5:0] leds;
    wire       cpu_uart_tx;
    im1r_core #(.MONITOR_HEX(ROM), .FONT_HEX("font_ref.hex"), .LED_MODE(4),
                .CLK_HZ(25200000), .UART_CPB(219), .USB_MS_TICKS(300), .USB_POLL_MS(2),
                .REMOTE_MASK(MASK), .REMOTE_SAFE(SAFE)) dut (
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(cpu_uart_tx), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(), .tmds_g(), .tmds_b(),
        .bus_req_es(req), .bus_we(we), .bus_ad_o(ad_o), .bus_ad_oe(ad_oe), .bus_ad_i(bus_cpu),
        .bus_ack_es(ack_cpu), .bus_rdy_n_es(rdy_n_cpu), .halted(halted)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;
    // le faux clavier est TOUJOURS là (branché sur les broches USB de la carte E/S, qu'elle existe ou non)
    wire usb_dp, usb_dm;
    fake_keyboard kb (.dp(usb_dp), .dm(usb_dm));
    generate if (ES_PRESENT) begin : g_es
        wire es_clk, es_rst_n, es_req, es_we, es_ack, es_rdy_n;
        wire [7:0] cpu_drv_at_es, es_drv_at_cpu;
        assign #(D) es_clk = ~clk;
        assign #(D) es_rst_n = rst_n;
        assign #(D) es_req = req;
        assign #(D) es_we = we;
        assign #(D) cpu_drv_at_es = cpu_drv;
        tri1 [7:0] bus_es;
        assign bus_es = cpu_drv_at_es;
        im1es_top #(.LED_MODE(LEDM), .USB_MS_TICKS(300), .USB_POLL_MS(2)) es (
            .clk27(clk27), .s1(1'b0), .s2(1'b0), .led_n(es_led_n), .ws2812(),
            .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
            .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
            .uart_tx(es_uart_tx), .uart_rx(es_uart_rx), .usb_dp(usb_dp), .usb_dm(usb_dm)
        );
        wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
        assign #(D) es_drv_at_cpu = es_drv;
        assign bus_cpu = es_drv_at_cpu;
        assign #(D) ack_cpu = es_ack;
        assign #(D) rdy_n_cpu = es_rdy_n;
    end else begin : g_none
        assign ack_cpu = 1'b0;
        assign rdy_n_cpu = 1'b1;
        assign es_uart_tx = 1'b1;
        assign es_led_n = 6'h3F;
    end endgenerate
endmodule


// ---- programme exemples/kbd_sim.asm sur le CPU, faux clavier sur la carte E/S ----
module kbd_sys #(parameter ES_PRESENT = 1, parameter CTRL = 0, parameter LEDM = 0) ();
    reg clk = 0, clk_usb = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #41.6667 clk_usb = ~clk_usb;
    always #18.5185 clk27 = ~clk27;
    wire es_tx, halted;
    wire [5:0] es_led_n;
    kbd_wires #(.ES_PRESENT(ES_PRESENT), .ROM("build/kbd_prog.hex"), .SAFE(CTRL ? 16'h0010 : 16'h0011), .LEDM(LEDM)) w (
        .clk(clk), .rst_n(rst_n), .clk_usb(clk_usb), .clk27(clk27),
        .es_uart_rx(1'b1), .es_uart_tx(es_tx), .halted(halted), .es_led_n(es_led_n));
    function [15:0] ram; input [15:0] a; ram = w.dut.u_ram.mem[a]; endfunction
    integer err = 0, k, j;
    reg [15:0] expv;
    task chk(input [15:0] a, input [15:0] exp, input [8*44-1:0] what);
        if (ram(a) !== exp) begin err = err + 1; $display("  ERREUR %0s (0x%h) : %h, attendu %h", what, a, ram(a), exp); end
        else $display("  %0s = %h", what, ram(a));
    endtask
    task wait_flag(input [15:0] a);
        begin k = 0; while (ram(a) !== 16'h0001 && k < 300000) begin #1000; k = k + 1; end
              if (ram(a) !== 16'h0001) begin err = err + 1; $display("  ERREUR : le programme n'a pas leve le drapeau 0x%h", a); end end
    endtask
    task settle;     // toutes les touches ont ete lues par l'hote USB, puis le temps de traverser les domaines
        begin k = 0; while (w.kb.rq_head != w.kb.rq_tail && k < 100000) begin #1000; k = k + 1; end
              #500_000; end
    endtask
    initial begin
        #300 rst_n = 1;
        wait_flag(16'h0F90);                                  // le programme a vu le clavier (ou renonce, carte absente)
        if (ES_PRESENT) begin
            w.kb.tap(8'h00, 8'h04);                           // 0004
            w.kb.tap(8'h02, 8'h1D);                           // Maj + 0x1D : 021D
            w.kb.tap(8'h00, 8'h28);                           // 0028
            settle;
        end
        ram_set(16'h0F91);
        wait_flag(16'h0F92);
        if (ES_PRESENT) begin
            for (j = 0; j < 20; j = j + 1) w.kb.tap(8'h00, 8'h10 + j);    // 20 touches : 0010 .. 0023
            settle;
        end
        ram_set(16'h0F93);
    end
    task ram_set(input [15:0] a); begin w.dut.u_ram.mem[a] = 16'h0001; end endtask
    initial begin
        wait (halted);
        #20_000;
        $display("tb_kbd_sys%0s : HALT au bout de %0d us", ES_PRESENT ? "" : "_absent", $time / 1000);
        if (CTRL) begin
            // CONTROLE NEGATIF : carte absente et REMOTE_SAFE sans le bit du clavier : la lecture ratee rend FFFF
            chk(16'h0F81, 16'hFFFF, "KBD_STATUS sans REMOTE_SAFE = FFFF");
            chk(16'h0F8B, 16'hFFFF, "KBD_LEDS sans REMOTE_SAFE = FFFF");
            if (err == 0) $display("OK tb_kbd_sys_nosafe : controle negatif, sans le bit clavier de REMOTE_SAFE les lectures rendent bien FFFF (touches fantomes)");
            else          $display("ECHEC tb_kbd_sys_nosafe : %0d erreur(s)", err);
            $finish;
        end
        if (ES_PRESENT) begin
            chk(16'h0F80, 16'h0001, "LINK_STAT (prete)");
            chk(16'h0F81, 16'h0002, "KBD_STATUS, enumere et vide");
            chk(16'h0F82, 16'h0003, "KBD_STATUS, 3 touches en FIFO");
            chk(16'h0F83, 16'h0004, "1re touche = 0004");
            chk(16'h0F84, 16'h021D, "2e touche = 021D (Maj)");
            chk(16'h0F85, 16'h0028, "3e touche = 0028");
            chk(16'h0F86, 16'h0002, "KBD_STATUS, FIFO vide");
            chk(16'h0F87, 16'h0007, "KBD_STATUS, FIFO pleine + touche perdue");
            chk(16'h0F88, 16'h0003, "KBD_STATUS relu : bit 2 remis a 0");
            for (j = 0; j < 16; j = j + 1) begin
                expv = 16'h0010 + j;
                if (ram(16'h0FA0 + j) !== expv) begin err = err + 1; $display("  ERREUR touche %0d de la salve : %h, attendu %h", j, ram(16'h0FA0 + j), expv); end
            end
            $display("  16 touches de la salve lues dans l'ordre : 0010 .. 001F");
            chk(16'h0F89, 16'h0000, "17e lecture = 0 (FIFO vide)");
            chk(16'h0F8A, 16'h0002, "KBD_STATUS a la fin");
            chk(16'h0F8B, 16'h1234, "KBD_LEDS relu");
            // LEDs de santé de la carte E/S : [0],[1] clignotent, [2] reset relâché, [3] prête, [4] clavier énuméré, [5] pas d'erreur
            if (LEDM == 3) begin
                // diagnostic du clavier : [5] pas de parasite, [4] enumere, [3] reset du bus fait, [2] connecte, [1] J vu, [0] hote USB hors reset
                if (~es_led_n !== 6'b011111) begin err = err + 1; $display("  ERREUR LEDs de la carte E/S (LED_MODE 3) = %b, attendu 011111", ~es_led_n); end
                else $display("  LEDs de la carte E/S (LED_MODE 3) = 011111 : hote USB hors reset, J vu, connecte, reset du bus fait, enumere");
            end else
            if (~es_led_n[5:2] !== 4'b0111) begin err = err + 1; $display("  ERREUR LEDs de la carte E/S [5:2] = %b, attendu 0111 (clavier enumere, prete, pas d'erreur)", ~es_led_n[5:2]); end
            else $display("  LEDs de la carte E/S [5:2] = 0111 (LED 4 = clavier enumere)");
        end else begin
            chk(16'h0F80, 16'h0000, "LINK_STAT (absente)");
            chk(16'h0F81, 16'h0000, "KBD_STATUS (absente) = 0, pas FFFF");
            chk(16'h0F82, 16'h0000, "KBD_STATUS (absente) = 0");
            chk(16'h0F83, 16'h0000, "KBD_DATA (absente) = 0");
            chk(16'h0F84, 16'h0000, "KBD_DATA (absente) = 0");
            chk(16'h0F85, 16'h0000, "KBD_DATA (absente) = 0");
            chk(16'h0F86, 16'h0000, "KBD_STATUS (absente) = 0");
            chk(16'h0F87, 16'h0000, "KBD_STATUS (absente) = 0");
            chk(16'h0F88, 16'h0000, "KBD_STATUS (absente) = 0");
            chk(16'h0F89, 16'h0000, "KBD_DATA (absente) = 0");
            chk(16'h0F8A, 16'h0000, "KBD_STATUS (absente) = 0");
            chk(16'h0F8B, 16'h0000, "KBD_LEDS (absente) = 0, pas FFFF");
        end
        chk(16'h0F8C, 16'hD0E5, "fin du programme");
        if (err == 0) $display("OK tb_kbd_sys%0s", ES_PRESENT ? (LEDM == 3 ? "_led3" : "") : "_absent");
        else          $display("ECHEC tb_kbd_sys%0s : %0d erreur(s)", ES_PRESENT ? "" : "_absent", err);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_kbd_sys%0s : pas de HALT", ES_PRESENT ? "" : "_absent"); $finish; end
endmodule
module tb_kbd_sys;        kbd_sys #(1) s (); endmodule
module tb_kbd_sys_absent; kbd_sys #(0) s (); endmodule
module tb_kbd_sys_nosafe; kbd_sys #(0, 1) s (); endmodule
module tb_kbd_sys_led3;   kbd_sys #(1, 0, 3) s (); endmodule


// ---- le moniteur, tapé AU CLAVIER (branché sur la carte E/S), écho lu sur l'UART de la carte E/S ----
module kbd_mon ();
    reg clk = 0, clk_usb = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #41.6667 clk_usb = ~clk_usb;
    always #18.5185 clk27 = ~clk27;
    localparam real BIT = 219 * 39.6826;
    wire es_tx, halted;
    wire [5:0] es_led_n;
    kbd_wires #(.ES_PRESENT(1), .ROM("monitor_uart.hex")) w (
        .clk(clk), .rst_n(rst_n), .clk_usb(clk_usb), .clk27(clk27),
        .es_uart_rx(1'b1), .es_uart_tx(es_tx), .halted(halted), .es_led_n(es_led_n));

    reg [7:0] txlog [0:4095];
    integer n = 0, b, err = 0, i, k, t, n0, pos;
    reg [7:0] cur;
    always begin
        wait (es_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = es_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end
    function integer prompts; input integer from;     // nombre de « : » suivis d'une espace depuis l'octet « from »
        integer q, cnt;
        begin
            cnt = 0;
            for (q = from; q + 1 < n; q = q + 1) if (txlog[q] == 8'h3A && txlog[q+1] == 8'h20) cnt = cnt + 1;
            prompts = cnt;
        end
    endfunction
    task wait_prompt; input integer from;              // l'invite « > » du moniteur
        begin
            t = 0;
            while (!(n >= from + 2 && txlog[n-2] == 8'h3E && txlog[n-1] == 8'h20) && t < 60000) begin #(BIT); t = t + 1; end
            if (t >= 60000) begin $display("ECHEC : pas d'invite > apres l'octet %0d", from); err = err + 1; end
        end
    endtask
    task wait_lines; input integer from; input integer cnt;     // « cnt » lignes « aaaa: » commencées
        begin
            t = 0;
            while (prompts(from) < cnt && t < 60000) begin #(BIT); t = t + 1; end
            if (t >= 60000) begin $display("ECHEC : %0d lignes aaaa: attendues, %0d vues", cnt, prompts(from)); err = err + 1; end
        end
    endtask
    // touches (clavier AZERTY, comme tb_system_ref.v)
    function [15:0] azerty; input [7:0] ch; reg [7:0] l;
        begin
            if (ch >= "A" && ch <= "Z") begin l = ch + 8'd32; azerty[15:8] = 8'h02; end
            else begin l = ch; azerty[15:8] = 8'h00; end
            if (l >= "a" && l <= "z") begin
                case (l)
                    "a": azerty[7:0] = 8'h14; "q": azerty[7:0] = 8'h04; "z": azerty[7:0] = 8'h1A;
                    "w": azerty[7:0] = 8'h1D; "m": azerty[7:0] = 8'h33;
                    default: azerty[7:0] = 8'h04 + (l - "a");
                endcase
            end else if (ch >= "1" && ch <= "9") azerty = {8'h02, 8'h1E + (ch - "1")};
            else if (ch == "0")  azerty = 16'h0227;
            else if (ch == " ")  azerty = 16'h002C;
            else if (ch == 8'h0D) azerty = 16'h0028;
            else azerty = 16'h0000;
        end
    endfunction
    task type_str; input [8*16-1:0] s; integer p, len; reg [15:0] mk;
        begin
            len = 0;
            for (p = 0; p < 16; p = p + 1) if (s[8*p +: 8] != 0) len = p + 1;
            for (p = len - 1; p >= 0; p = p - 1) begin mk = azerty(s[8*p +: 8]); w.kb.tap(mk[15:8], mk[7:0]); end
        end
    endtask
    task line; input [8*16-1:0] s;                     // tape une ligne + Entrée, attend que l'hôte USB ait tout lu
        begin
            type_str(s); w.kb.tap(8'h00, 8'h28);
            k = 0; while (w.kb.rq_head != w.kb.rq_tail && k < 100000) begin #1000; k = k + 1; end
        end
    endtask
    function [7:0] hexc; input [3:0] d; hexc = (d < 10) ? 8'h30 + d : 8'h37 + d; endfunction
    task expect_str; input [8*16-1:0] s; integer p, len;      // les octets de l'écho, à partir de « pos »
        begin
            len = 0;
            for (p = 0; p < 16; p = p + 1) if (s[8*p +: 8] != 0) len = p + 1;
            for (p = len - 1; p >= 0; p = p - 1) begin
                if (txlog[pos] !== s[8*p +: 8]) begin
                    if (err < 6) $display("  ECHEC echo : octet %0d = %h attendu %h", pos, txlog[pos], s[8*p +: 8]);
                    err = err + 1;
                end
                pos = pos + 1;
            end
        end
    endtask
    initial begin
        #500 rst_n = 1;
        // le clavier est branché sur la carte E/S : on attend qu'elle l'ait énuméré, et l'invite du moniteur
        t = 0; while (!w.g_es.es.u_core.enum_s[1] && t < 60000) begin #1000; t = t + 1; end
        if (!w.g_es.es.u_core.enum_s[1]) begin err = err + 1; $display("ECHEC : clavier non enumere par la carte E/S"); end
        wait_prompt(0);
        $display("invite recue par l'UART de la carte E/S apres %0d octets (clavier enumere a %0d us)", n, $time / 1000);
        n0 = n;
        line("e 2000");                                          // le moniteur affiche « 2000: » et attend un mot
        wait_lines(n0, 1);
        line("1234");  wait_lines(n0, 2);
        line("ABCD");  wait_lines(n0, 3);
        w.kb.tap(8'h00, 8'h28);                                  // ligne vide : fin de la saisie
        wait_prompt(n0);
        // écho exact : « e 2000\r\n 2000: 1234\r\n 2001: ABCD\r\n 2002: \r\n > »
        pos = n0;
        expect_str("e 2000"); expect_str("\015\012");
        expect_str("2000: 1234"); expect_str("\015\012");
        expect_str("2001: ABCD"); expect_str("\015\012");
        expect_str("2002: ");     expect_str("\015\012");
        expect_str("> ");
        if (pos != n) begin err = err + 1; $display("  ECHEC : %0d octets recus, %0d attendus", n - n0, pos - n0); end
        if (w.dut.u_ram.mem[16'h2000] !== 16'h1234 || w.dut.u_ram.mem[16'h2001] !== 16'hABCD) begin
            err = err + 1; $display("  ECHEC RAM[2000] = %h (attendu 1234), RAM[2001] = %h (attendu ABCD)", w.dut.u_ram.mem[16'h2000], w.dut.u_ram.mem[16'h2001]);
        end else $display("  RAM[2000] = 1234, RAM[2001] = ABCD : les mots tapes au clavier de la carte E/S sont arrives");
        if (halted) begin err = err + 1; $display("ECHEC : CPU en HALT"); end
        if (err == 0) $display("OK   tb_kbd_mon : moniteur tape au clavier USB de la carte E/S (e 2000, 2 mots), echo et RAM exacts");
        else          $display("ECHEC tb_kbd_mon : %0d erreur(s)", err);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_kbd_mon : delai depasse (%0d octets recus)", n); $finish; end
endmodule
module tb_kbd_mon; kbd_mon t (); endmodule
