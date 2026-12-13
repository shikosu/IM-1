// =============================================================================
//  IM-1 — bancs de test des DEUX PORTS USB de la carte E/S (rapport 15, étape 5 : REMOTE_MASK = 0399, REMOTE_SAFE = 0191)
// =============================================================================
//  Le CPU exécute exemples/usb_sim.asm (il recopie en RAM USB_PORTS 0xF080, KBD_STATUS et les événements clavier) ;
//  la carte E/S est vraie (im1es_top) ; les appareils branchés sur ses deux ports sont des modèles de simulation
//  (fake_keyboard, tb_system_ref.v) écrits avec des délais, indépendants de l'hôte : low-speed ou full-speed, clavier, clé USB
//  (classe 8 / 6 / 0x50) ou appareil inconnu (imprimante).
//
//    tb_usb5_mix      port 1 clavier low-speed, port 2 clé full-speed (EP0 de 64 octets) : USB_PORTS = 1B15
//    tb_usb5_fskbd    port 1 vide, port 2 clavier full-speed : USB_PORTS = 1700, les touches arrivent par les registres du clavier
//    tb_usb5_2kbd     deux claviers (low-speed + full-speed) : UN SEUL est géré, l'autre est « non géré » ; seul le bon écrit
//    tb_usb5_cle8     port 1 clé full-speed avec EP0 de 8 octets (descripteur en 3 paquets), port 2 imprimante low-speed : 0D1B
//    tb_usb5_2cle     deux clés : une seule gérée
//    tb_usb5_plug     comme mix, puis la clé est débranchée (USB_PORTS = 0015), rebranchée (1B15), le clavier aussi
//    tb_usb5_skewp    clavier full-speed et clavier low-speed dont l'horloge est 0,25 % trop LENTE (limite de la norme)
//    tb_usb5_skewm    idem, 0,25 % trop RAPIDE
//    tb_usb5_none     aucun appareil : USB_PORTS = 0000, rien ne bouge (et jamais d'événement)
//  Compiler : iverilog -g2005 -DIM1_SIM -s tb_usb5_mix -o build/tb_usb5_mix tb_usb5.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v
// =============================================================================
`timescale 1ns/1ps

module usb5_wires #(
    parameter ROM = "build/usb_prog.hex",
    parameter [15:0] MASK = 16'h0399,
    parameter [15:0] SAFE = 16'h0191
) (
    input  wire clk, input wire rst_n, input wire clk27,
    output wire halted, output wire [5:0] es_led_n
);
    localparam real D = 6.0;
    wire       req, we, ad_oe, ack_cpu, rdy_n_cpu;
    wire [7:0] ad_o;
    tri1 [7:0] bus_cpu;
    wire [5:0] leds;
    im1r_core #(.MONITOR_HEX(ROM), .FONT_HEX("font_ref.hex"), .LED_MODE(4),
                .CLK_HZ(25200000), .UART_CPB(219), .USB_MS_TICKS(300), .USB_POLL_MS(2),
                .REMOTE_MASK(MASK), .REMOTE_SAFE(SAFE)) dut (
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(1'b0), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(), .tmds_g(), .tmds_b(),
        .bus_req_es(req), .bus_we(we), .bus_ad_o(ad_o), .bus_ad_oe(ad_oe), .bus_ad_i(bus_cpu),
        .bus_ack_es(ack_cpu), .bus_rdy_n_es(rdy_n_cpu), .halted(halted)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;
    // les deux ports USB de la carte E/S : les appareils sont branchés par le banc (module usb5_sys)
    wire usb_dp, usb_dm, usb2_dp, usb2_dm;
    wire es_clk, es_rst_n, es_req, es_we, es_ack, es_rdy_n;
    wire [7:0] cpu_drv_at_es, es_drv_at_cpu;
    assign #(D) es_clk = ~clk;
    assign #(D) es_rst_n = rst_n;
    assign #(D) es_req = req;
    assign #(D) es_we = we;
    assign #(D) cpu_drv_at_es = cpu_drv;
    tri1 [7:0] bus_es;
    assign bus_es = cpu_drv_at_es;
    im1es_top #(.USB_MS_TICKS(1200), .USB_POLL_MS(2)) es (
        .clk27(clk27), .s1(1'b0), .s2(1'b0), .led_n(es_led_n), .ws2812(),
        .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
        .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
        .uart_tx(), .uart_rx(1'b1), .usb_dp(usb_dp), .usb_dm(usb_dm), .usb2_dp(usb2_dp), .usb2_dm(usb2_dm)
    );
    wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
    assign #(D) es_drv_at_cpu = es_drv;
    assign bus_cpu = es_drv_at_cpu;
    assign #(D) ack_cpu = es_ack;
    assign #(D) rdy_n_cpu = es_rdy_n;
endmodule


// ---- un banc : scénario SCEN, appareils décrits par les paramètres ----
//  Un appareil = (FS, KIND, MPS) ; PRES = 0 : rien de branché. SKEW : rapport de l'horloge de l'appareil à la nominale.
module usb5_sys #(
    parameter SCEN = 0,
    parameter P1 = 1, parameter P1FS = 0, parameter P1KIND = 0, parameter P1MPS = 8,
    parameter P2 = 1, parameter P2FS = 1, parameter P2KIND = 1, parameter P2MPS = 64,
    parameter real SKEW = 1.0,
    parameter [15:0] EXP = 16'h1B15,           // USB_PORTS attendu (scénarios à résultat unique)
    parameter [15:0] ALT = 16'h1B15            // 2e résultat acceptable
) ();
    reg clk = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #18.5185 clk27 = ~clk27;
    wire halted;
    wire [5:0] es_led_n;
    usb5_wires w (.clk(clk), .rst_n(rst_n), .clk27(clk27), .halted(halted), .es_led_n(es_led_n));

    localparam real B1 = (P1FS ? 83.3333 : 666.667) * SKEW;
    localparam real B2 = (P2FS ? 83.3333 : 666.667) * SKEW;
    fake_keyboard #(.BIT(B1), .FS(P1FS), .KIND(P1KIND), .MPS(P1MPS)) d1 (.dp(w.usb_dp),  .dm(w.usb_dm));
    fake_keyboard #(.BIT(B2), .FS(P2FS), .KIND(P2KIND), .MPS(P2MPS)) d2 (.dp(w.usb2_dp), .dm(w.usb2_dm));
    initial begin
        #1;
        if (!P1) d1.connected = 1'b0;
        if (!P2) d2.connected = 1'b0;
    end

    function [15:0] ram; input [15:0] a; ram = w.dut.u_ram.mem[a]; endfunction
    integer err = 0, k, n_ev;
    task chk(input [15:0] got, input [15:0] exp, input [8*60-1:0] what);
        if (got !== exp) begin err = err + 1; $display("  ERREUR %0s : %h, attendu %h", what, got, exp); end
        else $display("  %0s = %h", what, got);
    endtask
    task chkn(input integer got, input integer exp, input [8*60-1:0] what);
        if (got !== exp) begin err = err + 1; $display("  ERREUR %0s : %0d, attendu %0d", what, got, exp); end
        else $display("  %0s = %0d", what, got);
    endtask
    // attendre (au plus tmax µs) que USB_PORTS (RAM 0x0F80) vaille a ou b
    task wait_ports(input [15:0] a, input [15:0] b, input integer tmax_us);
        begin
            k = 0;
            while (ram(16'h0F80) !== a && ram(16'h0F80) !== b && k < tmax_us) begin #1000; k = k + 1; end
            if (ram(16'h0F80) !== a && ram(16'h0F80) !== b) begin
                err = err + 1; $display("  ERREUR : USB_PORTS = %h au bout de %0d us, attendu %h (ou %h)", ram(16'h0F80), tmax_us, a, b);
            end
            #200_000;                                           // laisser les paquets en cours finir
        end
    endtask
    task settle; begin #1_500_000; end endtask
    function integer nev; input dummy; nev = ram(16'h0F82) - 16'h0FA0; endfunction
    // contrôles communs sur un appareil : aucun paquet mal formé reçu de l'hôte ; en full-speed des SOF justes et consécutifs
    task chk_dev1; begin
        chkn(d1.n_bad, 0, "port 1 : paquets mal formes recus de l'hote");
        if (P1 && P1FS) begin
            if (d1.n_sof < 5) begin err = err + 1; $display("  ERREUR port 1 : seulement %0d SOF recus", d1.n_sof); end
            else $display("  port 1 : %0d SOF recus", d1.n_sof);
            chkn(d1.n_sof_bad, 0, "port 1 : SOF au CRC5 faux");
            chkn(d1.n_frame_jump, 0, "port 1 : sauts dans les numeros de trame");
        end
        if (P1 && !P1FS) begin
            if (d1.n_keep < 5) begin err = err + 1; $display("  ERREUR port 1 : seulement %0d keep-alive recus", d1.n_keep); end
            else $display("  port 1 : %0d keep-alive recus (low-speed : pas de SOF)", d1.n_keep);
        end
    end endtask
    task chk_dev2; begin
        chkn(d2.n_bad, 0, "port 2 : paquets mal formes recus de l'hote");
        if (P2 && P2FS) begin
            if (d2.n_sof < 5) begin err = err + 1; $display("  ERREUR port 2 : seulement %0d SOF recus", d2.n_sof); end
            else $display("  port 2 : %0d SOF recus", d2.n_sof);
            chkn(d2.n_sof_bad, 0, "port 2 : SOF au CRC5 faux");
            chkn(d2.n_frame_jump, 0, "port 2 : sauts dans les numeros de trame");
        end
        if (P2 && !P2FS) begin
            if (d2.n_keep < 5) begin err = err + 1; $display("  ERREUR port 2 : seulement %0d keep-alive recus", d2.n_keep); end
            else $display("  port 2 : %0d keep-alive recus (low-speed : pas de SOF)", d2.n_keep);
        end
    end endtask

    initial begin
        #300 rst_n = 1;
        case (SCEN)
        // ---------------------------------------------------------------- 0 : clavier LS + clé FS
        0: begin
            wait_ports(EXP, EXP, 60000);
            chk(ram(16'h0F80), EXP, "USB_PORTS (port 1 clavier LS, port 2 cle FS)");
            chkn(d1.n_setup, 6, "port 1 (clavier) : requetes SETUP (dev, adr, cfg, SET_CFG, protocole, idle)");
            chkn(d2.n_setup, 5, "port 2 (cle) : requetes SETUP (dev, adr, cfg, cfg complet [etape 6], SET_CFG)");
            chkn(d1.configured, 1, "port 1 : configure");
            chkn(d2.configured, 1, "port 2 : configure (SET_CONFIGURATION recu)");
            chkn(d1.addr, 1, "port 1 : adresse");
            chkn(d2.addr, 1, "port 2 : adresse");
            chk(d1.protocol, 8'h00, "port 1 : protocole boot");
            settle;
            chk_dev1; chk_dev2;
            d1.tap(8'h00, 8'h04); d1.tap(8'h02, 8'h1D);
            settle;
            chkn(nev(0), 2, "evenements clavier recus");
            chk(ram(16'h0FA0), 16'h0004, "evenement 1");
            chk(ram(16'h0FA1), 16'h021D, "evenement 2 (Maj)");
        end
        // ---------------------------------------------------------------- 1 : clavier FS seul sur le port 2
        1: begin
            wait_ports(EXP, EXP, 60000);
            chk(ram(16'h0F80), EXP, "USB_PORTS (port 1 vide, port 2 clavier FS)");
            chkn(d2.n_setup, 6, "port 2 (clavier FS) : requetes SETUP");
            chkn(d2.configured, 1, "port 2 : configure");
            settle;
            chk_dev2;
            chkn(d1.n_setup + d1.n_keep + d1.n_sof, 0, "port 1 vide : rien recu");
            d2.tap(8'h00, 8'h04); d2.tap(8'h01, 8'h28);
            settle;
            chkn(nev(0), 2, "evenements clavier recus (clavier full-speed)");
            chk(ram(16'h0FA0), 16'h0004, "evenement 1");
            chk(ram(16'h0FA1), 16'h0128, "evenement 2 (Ctrl)");
            chk(ram(16'h0F81) & 16'h0002, 16'h0002, "KBD_STATUS : clavier enumere");
        end
        // ---------------------------------------------------------------- 2 : deux claviers (un seul géré)
        2: begin
            wait_ports(EXP, ALT, 60000);
            $display("  USB_PORTS = %h (clavier gere : %0s)", ram(16'h0F80), (ram(16'h0F80) == 16'h170D) ? "port 2" : "port 1");
            if (ram(16'h0F80) !== EXP && ram(16'h0F80) !== ALT) begin err = err + 1; $display("  ERREUR : un seul des deux claviers doit etre gere"); end
            settle;
            chk_dev1; chk_dev2;
            // le clavier du port 1 ET celui du port 2 tapent ; seul le clavier géré compte
            d1.tap(8'h00, 8'h05); d2.tap(8'h00, 8'h06);
            settle;
            chkn(nev(0), 1, "evenements : un seul clavier ecrit");
            if (ram(16'h0F80) == 16'h170D) chk(ram(16'h0FA0), 16'h0006, "touche du clavier gere (port 2)");
            else                           chk(ram(16'h0FA0), 16'h0005, "touche du clavier gere (port 1)");
            // l'autre clavier n'a jamais été configuré
            if (ram(16'h0F80) == 16'h170D) chkn(d1.configured, 0, "clavier ignore (port 1) : jamais configure");
            else                           chkn(d2.configured, 0, "clavier ignore (port 2) : jamais configure");
        end
        // ---------------------------------------------------------------- 3 : clé FS (EP0 de 8) + imprimante LS
        3: begin
            wait_ports(EXP, EXP, 60000);
            chk(ram(16'h0F80), EXP, "USB_PORTS (port 1 cle FS EP0=8, port 2 imprimante LS)");
            chkn(d1.n_setup, 5, "port 1 (cle) : requetes SETUP (dev, adr, cfg, cfg complet [etape 6], SET_CFG)");
            chkn(d1.configured, 1, "port 1 : configure");
            chkn(d2.n_setup, 4 - 1, "port 2 (imprimante) : dev, adr, cfg, et rien d'autre");
            chkn(d2.configured, 0, "port 2 : jamais configure (appareil non gere)");
            settle;
            chk_dev1; chk_dev2;
        end
        // ---------------------------------------------------------------- 4 : deux clés (une seule gérée)
        4: begin
            wait_ports(EXP, ALT, 60000);
            $display("  USB_PORTS = %h", ram(16'h0F80));
            if (ram(16'h0F80) !== EXP && ram(16'h0F80) !== ALT) begin err = err + 1; $display("  ERREUR : une seule des deux cles doit etre geree"); end
            settle;
            chk_dev1; chk_dev2;
            chkn(d1.configured + d2.configured, 1, "une seule cle configuree");
        end
        // ---------------------------------------------------------------- 5 : débranchements / rebranchements
        5: begin
            wait_ports(16'h1B15, 16'h1B15, 60000);
            chk(ram(16'h0F80), 16'h1B15, "USB_PORTS au depart");
            d2.connected = 1'b0;                                  // on débranche la clé
            wait_ports(16'h0015, 16'h0015, 20000);
            chk(ram(16'h0F80), 16'h0015, "USB_PORTS cle debranchee");
            d1.connected = 1'b0;                                  // et le clavier
            wait_ports(16'h0000, 16'h0000, 20000);
            chk(ram(16'h0F80), 16'h0000, "USB_PORTS tout debranche");
            d2.connected = 1'b1;                                  // la clé revient
            wait_ports(16'h1B00, 16'h1B00, 60000);
            chk(ram(16'h0F80), 16'h1B00, "USB_PORTS cle rebranchee");
            d1.connected = 1'b1;
            wait_ports(16'h1B15, 16'h1B15, 60000);
            chk(ram(16'h0F80), 16'h1B15, "USB_PORTS clavier rebranche");
            chkn(d2.configured, 1, "cle reconfiguree apres rebranchement");
            d1.tap(8'h00, 8'h0A);
            settle;
            chkn(nev(0), 1, "touche apres rebranchement");
            chk(ram(16'h0FA0), 16'h000A, "evenement");
        end
        // ---------------------------------------------------------------- 6 : rien de branché
        6: begin
            #8_000_000;
            chk(ram(16'h0F80), 16'h0000, "USB_PORTS, rien de branche");
            chk(ram(16'h0F81), 16'h0000, "KBD_STATUS");
            chkn(nev(0), 0, "evenements");
            chkn(d1.n_setup + d1.n_keep + d1.n_sof + d2.n_setup + d2.n_keep + d2.n_sof, 0, "aucun paquet sur les bus");
        end
        // ---------------------------------------------------------------- 7 : horloges d'appareils à la limite (±0,25 %)
        7: begin
            wait_ports(EXP, EXP, 80000);
            chk(ram(16'h0F80), EXP, "USB_PORTS avec horloges decalees");
            settle;
            chk_dev1; chk_dev2;
            chkn(d2.n_setup, 6, "port 2 (clavier FS, gere) : SETUP, sans reessai");
            chkn(d1.n_setup, 3, "port 1 (clavier LS, ignore) : dev, adr, cfg seulement");
            d1.tap(8'h00, 8'h04); d2.tap(8'h00, 8'h05);
            settle;
            chkn(nev(0), 1, "un seul clavier gere");
        end
        default: #100_000_000;                                   // scénario de mise au point : on attend
        endcase
        $display("%0s", err == 0 ? "OK" : "ECHEC");
        if (err == 0) $display("OK tb_usb5 (scenario %0d)", SCEN);
        else          $display("ECHEC tb_usb5 (scenario %0d) : %0d erreur(s)", SCEN, err);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_usb5 (scenario %0d) : delai depasse", SCEN); $finish; end
endmodule

// 0 = 1B15 : clavier LS (port 1) + cle FS (port 2)
module tb_usb5_mix;    usb5_sys #(.SCEN(0), .EXP(16'h1B15)) s (); endmodule
// 1 : clavier FS seul sur le port 2 : 1700
module tb_usb5_fskbd;  usb5_sys #(.SCEN(1), .P1(0), .P2KIND(0), .P2MPS(8), .EXP(16'h1700)) s (); endmodule
// 2 : clavier LS (port 1) + clavier FS (port 2) : 170D (port 2 gere, port 1 non gere) ou 0F15 (l'inverse)
module tb_usb5_2kbd;   usb5_sys #(.SCEN(2), .P2KIND(0), .P2MPS(8), .EXP(16'h170D), .ALT(16'h0F15)) s (); endmodule
// 3 : clé FS EP0 = 8 (port 1) + imprimante LS (port 2) : 0D1B
module tb_usb5_cle8;   usb5_sys #(.SCEN(3), .P1FS(1), .P1KIND(1), .P1MPS(8), .P2FS(0), .P2KIND(2), .P2MPS(8), .EXP(16'h0D1B)) s (); endmodule
// 4 : deux clés FS (EP0 de 32 et de 16) : 0F1B (port 1 gere) ou 1B0F (port 2 gere)
module tb_usb5_2cle;   usb5_sys #(.SCEN(4), .P1FS(1), .P1KIND(1), .P1MPS(32), .P2FS(1), .P2KIND(1), .P2MPS(16), .EXP(16'h0F1B), .ALT(16'h1B0F)) s (); endmodule
// 5 : branchements / débranchements
module tb_usb5_plug;   usb5_sys #(.SCEN(5)) s (); endmodule
// 6 : rien
module tb_usb5_none;   usb5_sys #(.SCEN(6), .P1(0), .P2(0)) s (); endmodule
// 7 : horloges à ±0,25 % : clavier LS (port 1) + clavier FS (port 2) ; le clavier FS est géré (il est énuméré le premier) : 170D
module tb_usb5_skewp;  usb5_sys #(.SCEN(7), .P2KIND(0), .P2MPS(8), .SKEW(1.0025), .EXP(16'h170D)) s (); endmodule
module tb_usb5_skewm;  usb5_sys #(.SCEN(7), .P2KIND(0), .P2MPS(8), .SKEW(0.9975), .EXP(16'h170D)) s (); endmodule
