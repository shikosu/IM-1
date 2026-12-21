// =============================================================================
//  IM-1 — banc tb_top_sansusb : la VUE DE SYNTHÈSE de la carte CPU (rapport 16 §5.6)
// =============================================================================
//  À compiler AVEC -DIM1_NO_LOCAL_USB : im1r_top n'a alors ni ports usb_dp / usb_dm, ni PLL USB, ni horloge USB,
//  exactement comme en synthèse (les broches 41/42 sont passées aux fils de la carte graphique).
//    iverilog -g2005 -DIM1_SIM -DIM1_NO_LOCAL_USB -s tb_top_sansusb -o build/tb_top_sansusb tb_top_sansusb.v \
//             tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v
//  (tb_system_ref.v apporte le faux clavier USB et les modèles des primitives Gowin.)
//
//  Montage : im1r_top avec ses réglages PAR DÉFAUT (moniteur de la carte = monitor_uart.hex, REMOTE_MASK = 0399,
//  GFX_MASK = 0C00) + la carte E/S (im1es_top) reliée par des fils de 6 ns, un faux clavier USB sur son port 1.
//  La carte graphique est ABSENTE : bus_ack_gfx et bus_rdy_n_gfx ne sont pas câblés (tirages du .cst simulés dans
//  im1r_top : ACK = 0, RDY_N = 1).
//  Le banc vérifie :
//    1. l'invite « > » du moniteur arrive par l'UART de la carte E/S et s'affiche à l'écran (VRAM) ;
//    2. des commandes tapées au clavier de la carte E/S arrivent au moniteur :
//         « w 2000 1234 » puis « r 2000 » → « 2000: 1234 » (et RAM[2000] = 1234) ;
//    3. carte graphique absente, le CPU ne se fige pas :
//         « w f0a5 1234 » (GFX_TEST : écriture jetée sans attente), « r f0a0 » (GFX_ID) → « F0A0: 0000 »,
//         « r f0f0 » (LINK_STAT) → « F0F0: 0001 » (carte E/S prête, carte graphique pas prête, aucun délai dépassé) ;
//    4. REQ_GFX n'est jamais monté, aucune collision sur AD, CPU jamais en HALT ;
//    5. hôte USB local : clk_usb = 0, en reset, lignes jamais pilotées ; LEDs de santé = LEDs 0 à 4 allumées, 5 éteinte
//       (comme tb_top_health_es : la LED 1 reste allumée sans PLL USB).
//  Dernière ligne : « OK … » ou « ECHEC … ».
// =============================================================================
`timescale 1ns/1ps

module tb_top_sansusb;
`ifndef IM1_NO_LOCAL_USB
    initial begin $display("ECHEC tb_top_sansusb : compiler avec -DIM1_NO_LOCAL_USB (vue de synthese)"); $finish; end
`else
    localparam real D   = 6.0;                    // retard de chaque fil entre les deux cartes (ns)
    localparam real BIT = 219 * 39.6826;          // un bit UART (115 200 bauds, 219 cycles du bus)
    reg clk27 = 0, clk27_es = 0, s1 = 0;
    always #18.5185 clk27    = ~clk27;            // quartz de la carte CPU
    always #18.5200 clk27_es = ~clk27_es;         // quartz de la carte E/S (un peu différent : deux cartes)

    // ---------------- carte CPU : le sommet de synthèse ----------------
    wire [5:0] led_n;
    wire       cpu_tx;
    wire       bus_clk, bus_rst_n, bus_we, bus_req_es, bus_req_gfx;
    wire       ack_cpu, rdy_n_cpu;
    tri1 [7:0] ad_cpu;                            // AD vu aux broches de la carte CPU
    im1r_top #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex")) dut (   // tous les autres réglages par défaut
        .clk27(clk27), .s1(s1), .s2(1'b0), .led_n(led_n), .ws2812(), .uart_tx(cpu_tx), .uart_rx(1'b1),
        .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3(),
        .tmds_clk_p(), .tmds_clk_n(), .tmds_d_p(), .tmds_d_n(),
        .hp_bck(), .hp_ws(), .hp_din(), .pa_en(),
        .bus_clk(bus_clk), .bus_rst_n(bus_rst_n), .bus_we(bus_we), .bus_ad(ad_cpu),
        .bus_req_es(bus_req_es), .bus_ack_es(ack_cpu), .bus_rdy_n_es(rdy_n_cpu),
        .bus_req_gfx(bus_req_gfx)                 // carte graphique absente : ACK_GFX et RDY_N_GFX non câblés
    );

    // ---------------- les fils vers la carte E/S ----------------
    wire es_clk, es_rst_n, es_we, es_req, es_ack, es_rdy_n;
    assign #(D) es_clk   = bus_clk;               // déjà inversée par la carte CPU
    assign #(D) es_rst_n = bus_rst_n;
    assign #(D) es_we    = bus_we;
    assign #(D) es_req   = bus_req_es;
    wire [7:0] cpu_drv = dut.bus_ad_oe ? dut.bus_ad_o : 8'hzz;
    wire [7:0] cpu_drv_at_es;
    assign #(D) cpu_drv_at_es = cpu_drv;
    tri1 [7:0] ad_es;                             // AD vu aux broches de la carte E/S
    assign ad_es = cpu_drv_at_es;

    // ---------------- carte E/S + faux clavier sur son port 1 ----------------
    wire [5:0] es_led_n;
    wire       es_tx;
    wire usb_dp, usb_dm;
    fake_keyboard kb (.dp(usb_dp), .dm(usb_dm));
    im1es_top #(.USB_MS_TICKS(300), .USB_POLL_MS(2)) es (
        .clk27(clk27_es), .s1(1'b0), .s2(1'b0), .led_n(es_led_n), .ws2812(),
        .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(ad_es),
        .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
        .uart_tx(es_tx), .uart_rx(1'b1), .usb_dp(usb_dp), .usb_dm(usb_dm)
    );
    wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
    wire [7:0] es_drv_at_cpu;
    assign #(D) es_drv_at_cpu = es_drv;
    assign ad_cpu = es_drv_at_cpu;
    assign #(D) ack_cpu   = es_ack;
    assign #(D) rdy_n_cpu = es_rdy_n;

    // ---------------- surveillance : REQ_GFX, collisions sur AD, hôte USB local ----------------
    integer n_req_gfx = 0, ncoll = 0, n_usb_oe = 0;
    always @(posedge bus_req_gfx) n_req_gfx = n_req_gfx + 1;
    wire coll_cpu = dut.bus_ad_oe && (es_drv_at_cpu !== 8'hzz);       // aux broches de la carte CPU
    wire coll_es  = (cpu_drv_at_es !== 8'hzz) && es.u_core.ad_oe;     // aux broches de la carte E/S
    always @(posedge coll_cpu or posedge coll_es) begin
        ncoll = ncoll + 1;
        if (ncoll <= 3) $display("  COLLISION sur AD a %0t ns", $time);
    end
    always @(dut.u_core.usb_oe) if (dut.u_core.usb_oe === 1'b1) n_usb_oe = n_usb_oe + 1;

    // ---------------- réception de l'UART de la carte E/S (port série du Mac) ----------------
    reg [7:0] txlog [0:8191];
    integer n = 0, b;
    reg [7:0] cur;
    always begin
        wait (es_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = es_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end

    integer err = 0, t, k, n0;
    task wait_prompt; input integer from;              // l'invite « > » du moniteur
        begin
            t = 0;
            while (!(n >= from + 2 && txlog[n-2] == 8'h3E && txlog[n-1] == 8'h20) && t < 60000) begin #(BIT); t = t + 1; end
            if (t >= 60000) begin $display("ECHEC : pas d'invite > apres l'octet %0d", from); err = err + 1; end
        end
    endtask
    // « s » (au plus 16 caractères) se trouve-t-il dans ce qu'a envoyé le moniteur depuis l'octet « from » ?
    function found; input integer from; input [8*16-1:0] s;
        integer p, q, len, ok;
        begin
            len = 0;
            for (p = 0; p < 16; p = p + 1) if (s[8*p +: 8] != 0) len = p + 1;
            found = 1'b0;
            for (q = from; q + len <= n; q = q + 1) begin
                ok = 1;
                for (p = 0; p < len; p = p + 1) if (txlog[q + p] !== s[8*(len-1-p) +: 8]) ok = 0;
                if (ok) found = 1'b1;
            end
        end
    endfunction
    // touches (clavier AZERTY, comme tb_kbd.v et tb_system_ref.v)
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
            else azerty = 16'h0000;
        end
    endfunction
    // tape une ligne + Entrée au clavier de la carte E/S, attend que l'hôte USB ait tout lu, puis l'invite suivante
    task line; input [8*16-1:0] s; integer p, len; reg [15:0] mk;
        begin
            n0 = n;
            len = 0;
            for (p = 0; p < 16; p = p + 1) if (s[8*p +: 8] != 0) len = p + 1;
            for (p = len - 1; p >= 0; p = p - 1) begin mk = azerty(s[8*p +: 8]); kb.tap(mk[15:8], mk[7:0]); end
            kb.tap(8'h00, 8'h28);
            k = 0; while (kb.rq_head != kb.rq_tail && k < 100000) begin #1000; k = k + 1; end
            wait_prompt(n0);
        end
    endtask
    task expect; input [8*16-1:0] s; input [8*48-1:0] what;
        if (found(n0, s)) $display("  %0s : vu", what);
        else begin err = err + 1; $display("  ECHEC %0s : pas vu dans la reponse du moniteur", what); end
    endtask

    integer gt;
    reg [15:0] v1, v2;
    reg [11:0] cp;
    initial begin
        // 1. démarrage : la carte E/S énumère le clavier, le moniteur affiche son invite
        t = 0; while (!es.u_core.enum_s[1] && t < 60000) begin #1000; t = t + 1; end
        if (!es.u_core.enum_s[1]) begin err = err + 1; $display("ECHEC : clavier non enumere par la carte E/S"); end
        wait_prompt(0);
        $display("invite recue par l'UART de la carte E/S apres %0d octets (%0d us)", n, $time / 1000);
        cp = dut.u_core.cursor_pos;
        v1 = dut.u_core.u_vram.mem[cp - 12'd2];
        v2 = dut.u_core.u_vram.mem[cp - 12'd1];
        if (v1[7:0] !== 8'h3E || v2[7:0] !== 8'h20) begin
            err = err + 1; $display("  ECHEC : l'invite n'est pas a l'ecran (curseur %0d : %h %h)", cp, v1, v2);
        end else $display("  invite \"> \" a l'ecran (VRAM), curseur en %0d", cp);

        // 2. carte graphique absente : écriture jetée, lectures 0000, LINK_STAT
        line("w f0a5 1234");
        line("r f0a0");     expect("F0A0: 0000", "GFX_ID lu 0000 (carte graphique absente)");
        line("r f0f0");     expect("F0F0: 0001", "LINK_STAT = 0001 (E/S prete, graphique absente)");
        // 3. une écriture et une relecture en RAM, tapées au clavier de la carte E/S
        line("w 2000 1234");
        line("r 2000");     expect("2000: 1234", "RAM[2000] relue = 1234");
        if (dut.u_core.u_ram.mem[16'h2000] !== 16'h1234) begin
            err = err + 1; $display("  ECHEC RAM[2000] = %h, attendu 1234", dut.u_core.u_ram.mem[16'h2000]);
        end

        // 4. et 5. contrôles d'ensemble
        if (n_req_gfx != 0) begin err = err + 1; $display("  ECHEC : REQ_GFX est monte %0d fois (carte graphique absente)", n_req_gfx); end
        else $display("  REQ_GFX jamais monte (carte absente : rien sur le bus)");
        if (ncoll != 0) begin err = err + 1; $display("  ECHEC : %0d collision(s) sur AD", ncoll); end
        if (dut.u_core.halted) begin err = err + 1; $display("  ECHEC : CPU en HALT"); end
        if (dut.clk_usb !== 1'b0 || dut.u_core.rst_usb_loc_n !== 1'b0 || n_usb_oe != 0) begin
            err = err + 1; $display("  ECHEC hote USB local : clk_usb = %b, reset = %b, lignes pilotees %0d fois",
                                    dut.clk_usb, dut.u_core.rst_usb_loc_n, n_usb_oe);
        end else $display("  hote USB local : clk_usb = 0, tenu en reset, lignes jamais pilotees");
        if (led_n !== 6'b100000) begin err = err + 1; $display("  ECHEC LEDs de sante : led_n = %b, attendu 100000 (LEDs 0 a 4 allumees)", led_n); end
        else $display("  LEDs de sante : 0 a 4 allumees, 5 eteinte (pas de clavier local)");
        if (cpu_tx !== 1'b1) begin err = err + 1; $display("  ECHEC : l'UART de la carte CPU n'est pas au repos"); end

        if (err == 0) $display("OK   tb_top_sansusb : vue de synthese (sans USB local), moniteur + clavier de la carte E/S, carte graphique absente : invite, w/r, GFX_ID = 0000, LINK_STAT = 0001, rien de fige");
        else          $display("ECHEC tb_top_sansusb : %0d erreur(s)", err);
        $finish;
    end
    initial begin #600_000_000; $display("ECHEC tb_top_sansusb : delai depasse (%0d octets recus)", n); $finish; end
`endif
endmodule
