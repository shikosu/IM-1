// =============================================================================
//  IM-1 — bancs de test de la LIAISON carte CPU ↔ carte E/S (rapport 15, étape 1)
// =============================================================================
//    tb_link        pont (im1r_bridge) + carte E/S (im1es_top) reliés par un modèle de fils avec RETARDS :
//                   8 réglages de retards et des deux valeurs de BUS_RX_NEG en parallèle, ~300 transactions
//                   aléatoires chacun ; contrôle des collisions sur AD ; délai maximum ; carte pas prête.
//                   Un réglage est fait EXPRÈS pour échouer (RX_NEG = 0 avec des fils trop longs) :
//                   le banc vérifie qu'il échoue bien, ce qui prouve que les contrôles voient les erreurs.
//    tb_link_sys    im1r_core COMPLET (CPU) + carte E/S : le CPU exécute exemples/link_sim.asm
//                   (build/link_prog.hex) ; le banc relit les résultats dans la RAM.
//    tb_link_absent idem SANS carte E/S : les lectures distantes rendent 0xFFFF, rien ne bloque.
//    tb_link_prog   moniteur + link_test.asm (UART encore sur la carte CPU), tb_link_prog_fault : fil AD[3] coupé.
//  Étape 2 (rapport 15 §11 : l'UART passe sur la carte E/S ; REMOTE_MASK = 0218, REMOTE_SAFE = 0010) :
//    tb_uart_sys         exemples/uart_sim.asm directement sur le CPU : états de l'UART distante, retrait d'UN octet
//                        par lecture de 0xF041, émission de deux octets
//    tb_uart_sys_absent  idem sans carte E/S : UART_STATUS = 0x0002 (rien reçu, émetteur libre), UART_DATA = 0x0000 (pas
//                        0xFFFF), rien ne bloque
//    tb_uart_mon         le MONITEUR (monitor_uart.hex) piloté par l'UART de la carte E/S, comme im1send.py :
//                        « e » + 120 mots (écho vérifié octet par octet, RAM relue), puis « g » de hello.asm
//    tb_uart_mon_absent  moniteur sans carte E/S : il affiche sa bannière et son invite, puis le curseur reste immobile
//                        (ni blocage sur l'UART, ni octet fantôme lu)
//    tb_uart_mon_nozero  CONTRÔLE NÉGATIF : même banc avec REMOTE_SAFE = 0 : le moniteur lit des 0xFF sans fin
//                        (le banc doit le voir, ce qui prouve que tb_uart_mon_absent détecte bien le défaut)
//  Étape 3 (rapport 15 : le clavier USB passe sur la carte E/S ; REMOTE_MASK = 0219, REMOTE_SAFE = 0011) :
//    tb_uart_mon_absent3 moniteur SANS carte E/S avec REMOTE_MASK = 0219 : invite affichée, curseur immobile, aucune case 0xFF
//    (les bancs qui utilisent le clavier lui-même sont dans tb_kbd.v : tb_kbd_sys, tb_kbd_sys_absent, tb_kbd_sys_nosafe, tb_kbd_mon)
//
//  Lancement : ./run_tests.sh, ou par exemple
//    python3 outils/im1asm.py exemples/link_sim.asm build/link_prog.hex
//    iverilog -g2005 -DIM1_SIM -s tb_link -o build/tb_link tb_link.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v && vvp build/tb_link
// =============================================================================
`timescale 1ns/1ps


// =============================================================================
//  Fils entre les deux cartes : retards de propagation (modèle)
// =============================================================================
//  DCLK  : horloge du bus, de la sortie de la carte CPU au FPGA de la carte E/S
//  DFWD  : REQ, WE, AD conduits par la carte CPU → carte E/S
//  DBACK : ACK, RDY_N, AD conduits par la carte E/S → carte CPU
//  (En vrai, chaque retard = sortie du FPGA + fil + entrée du FPGA : quelques ns à une quinzaine de ns.)
module link_harness #(
    parameter        RXN = 1,
    parameter real   DCLK = 5.0,
    parameter real   DFWD = 5.0,
    parameter real   DBACK = 5.0,
    parameter        NTR = 300,
    parameter        SEED = 1,
    parameter        EXPECT_FAIL = 0,
    parameter        SPECIAL = 0,         // 1 : fait aussi les tests délai maximum / carte pas prête
    parameter real   TSU = 2.0,           // temps d'établissement demandé par une bascule d'entrée du FPGA (hypothèse)
    parameter real   TH  = 1.0            // temps de maintien (hypothèse)
) (
    input  wire clk,                      // clk_pix de la carte CPU
    input  wire clk27,
    input  wire rst_n,
    output reg  done,
    output reg  [31:0] errs,
    output reg  [31:0] ntrans
);
    // ---------------- carte CPU : le pont ----------------
    reg         start_rd = 0, start_wr = 0, stat_clr = 0;
    reg  [7:0]  addr = 0;
    reg  [15:0] wdata = 0;
    wire        stall;
    wire [15:0] rdata;
    wire [1:0]  stat;
    wire        req_o, we_o, ad_oe, ack_cpu, rdy_n_cpu;
    wire [7:0]  ad_o;
    tri1 [7:0]  bus_cpu;                  // le bus vu aux broches de la carte CPU (tirage vers le haut)
    im1r_bridge #(.RX_NEG(RXN)) br (
        .clk(clk), .rst_n(rst_n),
        .start_rd(start_rd), .start_wr(start_wr), .addr(addr), .wdata(wdata),
        .stall(stall), .rdata(rdata), .stat(stat), .stat_clr(stat_clr), .bus_free(1'b1),
        .req_o(req_o), .we_o(we_o), .ad_o(ad_o), .ad_oe(ad_oe),
        .ad_i(bus_cpu), .ack_i(ack_cpu), .rdy_n_i(rdy_n_cpu)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;

    // ---------------- les fils ----------------
    wire es_clk, es_rst_n, es_req, es_we;
    assign #(DCLK) es_clk   = ~clk;       // horloge envoyée INVERSÉE (im1r_top : bus_clk = ~clk_pix)
    assign #(DFWD) es_rst_n = rst_n;
    assign #(DFWD) es_req   = req_o;
    assign #(DFWD) es_we    = we_o;
    wire [7:0] cpu_drv_at_es;
    assign #(DFWD) cpu_drv_at_es = cpu_drv;
    tri1 [7:0] bus_es;                    // le bus vu aux broches de la carte E/S
    assign bus_es = cpu_drv_at_es;

    // ---------------- carte E/S ----------------
    reg  b1 = 0, b2 = 0;
    wire [5:0] led_n;
    wire es_ack, es_rdy_n;
    im1es_top es (
        .clk27(clk27), .s1(b1), .s2(b2), .led_n(led_n), .ws2812(),
        .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
        .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
        .uart_tx(), .uart_rx(1'b1)
    );
    wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
    wire [7:0] es_drv_at_cpu;
    assign #(DBACK) es_drv_at_cpu = es_drv;
    assign bus_cpu = es_drv_at_cpu;
    reg force_noack = 0, force_notready = 0;
    wire ack_back, rdy_back;
    assign #(DBACK) ack_back = es_ack;
    assign #(DBACK) rdy_back = es_rdy_n;
    assign ack_cpu   = force_noack    ? 1'b0 : ack_back;
    assign rdy_n_cpu = force_notready ? 1'b1 : rdy_back;

    // ---------------- contrôle des collisions sur AD (aux deux bouts des fils) ----------------
    wire coll_es  = (cpu_drv_at_es !== 8'hzz) && es.u_core.ad_oe;
    wire coll_cpu = ad_oe && (es_drv_at_cpu !== 8'hzz);
    integer ncoll = 0;
    always @(posedge coll_es or posedge coll_cpu) begin
        ncoll = ncoll + 1;
        if (ncoll <= 3 && !EXPECT_FAIL) $display("  [h%0d] COLLISION sur AD à %0t ns", SEED, $time);
    end

    // ---------------- contrôle des temps d'établissement / de maintien ----------------
    //  Le simulateur prend une donnée même si elle change 0,1 ns avant le front : il ne verrait pas un réglage
    //  « limite ». Ce contrôle compte les changements d'entrée trop près du front qui les échantillonne :
    //    carte CPU : ACK et AD (pendant l'attente de la réponse), sur le front descendant si RX_NEG = 1 ;
    //    carte E/S : REQ, WE, et AD quand REQ = 1, sur le front montant de son horloge.
    integer nviol = 0;
    wire    samp_cpu = RXN ? ~clk : clk;
    realtime t_in_cpu = -100.0, t_samp_cpu = -100.0, t_in_es = -100.0, t_samp_es = -100.0;
    wire    cpu_listen = (br.st == 3'd2) || (br.st == 3'd3);
    always @(ack_cpu) t_in_cpu = $realtime;
    always @(es_drv_at_cpu) if (cpu_listen) t_in_cpu = $realtime;          // seulement ce que conduit la carte E/S
    always @(ack_cpu or es_drv_at_cpu) if ((cpu_listen || ack_cpu) && $realtime - t_samp_cpu < TH && $realtime > 1000.0) nviol = nviol + 1;
    always @(posedge samp_cpu) begin
        if ($realtime - t_in_cpu < TSU) nviol = nviol + 1;
        t_samp_cpu = $realtime;
    end
    always @(es_req or es_we) t_in_es = $realtime;
    always @(cpu_drv_at_es) if (es_req) t_in_es = $realtime;               // seulement ce que conduit la carte CPU
    always @(es_req or es_we or cpu_drv_at_es) if ((es_req || es_we) && $realtime - t_samp_es < TH && $realtime > 1000.0) nviol = nviol + 1;
    always @(posedge es_clk) begin
        if ($realtime - t_in_es < TSU && $realtime > 1000.0) nviol = nviol + 1;
        t_samp_es = $realtime;
    end

    // ---------------- le « CPU » : respecte le contrat de d_ready (rapport 08 §3.2) ----------------
    integer stall_cycles;
    task access(input w, input [7:0] a, input [15:0] wd, output [15:0] rd);
        begin
            @(negedge clk);
            start_rd = !w; start_wr = w; addr = a; wdata = wd;
            @(negedge clk);
            start_rd = 0; start_wr = 0;
            #1;                           // laisse stall se mettre à jour (sinon on lirait l'ancienne valeur)
            stall_cycles = 1;
            while (stall) begin @(negedge clk); stall_cycles = stall_cycles + 1; end
            rd = rdata;                   // cycle qui suit le dernier cycle d'attente
            ntrans = ntrans + 1;
        end
    endtask
    task check(input [15:0] got, input [15:0] exp, input [8*24-1:0] what);
        if (got !== exp) begin
            errs = errs + 1;
            if (errs <= 5 && !EXPECT_FAIL) $display("  [h%0d] ERREUR %0s : lu %h, attendu %h (t = %0t ns)", SEED, what, got, exp, $time);
        end
    endtask

    reg [15:0] rd, v, leds_v, cnt_before;
    integer k, r, n_ok_cpu, seed, t0;
    initial begin
        done = 0; errs = 0; ntrans = 0; seed = SEED; n_ok_cpu = 0; leds_v = 0;
        @(posedge rst_n);
        // attendre « carte prête »
        t0 = 0;
        while (!stat[0] && t0 < 200) begin @(negedge clk); t0 = t0 + 1; end
        if (!stat[0]) begin errs = errs + 1; $display("  [h%0d] ERREUR : la carte E/S n'est jamais prête", SEED); end

        access(0, 8'h91, 0, rd); check(rd, 16'hE501, "LINK_ID"); n_ok_cpu = n_ok_cpu + 1;
        for (k = 0; k < NTR; k = k + 1) begin
            r = $random(seed) & 7;
            v = $random(seed);
            case (r)
                0, 1, 2: begin                                    // écriture + relecture du registre de test
                    access(1, 8'h90, v, rd);
                    access(0, 8'h90, 0, rd); check(rd, v, "LINK_TEST");
                    n_ok_cpu = n_ok_cpu + 2;
                end
                3: begin                                          // LEDs
                    access(1, 8'h30, v, rd); leds_v = {10'd0, v[5:0]};
                    access(0, 8'h30, 0, rd); check(rd, leds_v, "LEDS");
                    n_ok_cpu = n_ok_cpu + 2;
                end
                4: begin                                          // boutons (stables depuis longtemps)
                    {b2, b1} = v[1:0];
                    repeat (4) @(negedge clk);
                    access(0, 8'h31, 0, rd); check(rd, {14'd0, v[1:0]}, "BUTTONS");
                    n_ok_cpu = n_ok_cpu + 1;
                end
                5: begin access(0, 8'h91, 0, rd); check(rd, 16'hE501, "LINK_ID"); n_ok_cpu = n_ok_cpu + 1; end
                6: begin access(0, 8'h55, 0, rd); check(rd, 16'h0000, "adresse vide"); n_ok_cpu = n_ok_cpu + 1; end
                default: begin                                    // deux écritures de suite, puis relecture
                    access(1, 8'h90, v, rd); access(1, 8'h90, ~v, rd);
                    access(0, 8'h90, 0, rd); check(rd, ~v, "LINK_TEST x2");
                    n_ok_cpu = n_ok_cpu + 3;
                end
            endcase
        end
        access(0, 8'h92, 0, rd); n_ok_cpu = n_ok_cpu + 1; check(rd, n_ok_cpu[15:0], "LINK_CNT");
        access(0, 8'h93, 0, rd); check(rd, 16'h0000, "LINK_ERR");
        check({14'd0, stat}, 16'h0001, "LINK_STAT");
        check({10'd0, ~led_n}, leds_v, "LEDs (broches)");

        if (SPECIAL) begin
            // ---- délai maximum : la carte ne répond plus ----
            force_noack = 1;
            access(0, 8'h91, 0, rd); check(rd, 16'hFFFF, "delai max : valeur");
            if (stall_cycles < 1024 || stall_cycles > 1100) begin
                errs = errs + 1; $display("  [h%0d] ERREUR délai max : %0d cycles d'attente", SEED, stall_cycles);
            end
            check({14'd0, stat}, 16'h0003, "delai max : LINK_STAT");
            force_noack = 0;
            repeat (10) @(negedge clk);
            @(negedge clk) stat_clr = 1; @(negedge clk) stat_clr = 0;
            check({14'd0, stat}, 16'h0001, "LINK_STAT remis a 0");
            access(0, 8'h91, 0, rd); check(rd, 16'hE501, "reprise apres delai");
            // ---- carte pas prête : réponse immédiate, rien sur le bus ----
            force_notready = 1;
            repeat (4) @(negedge clk);
            check({14'd0, stat}, 16'h0000, "pas prete : LINK_STAT");
            cnt_before = es.u_core.n_ok;
            access(0, 8'h91, 0, rd); check(rd, 16'hFFFF, "pas prete : valeur");
            if (stall_cycles != 1) begin errs = errs + 1; $display("  [h%0d] ERREUR pas prête : %0d cycles", SEED, stall_cycles); end
            access(1, 8'h90, 16'h1111, rd);
            repeat (20) @(negedge clk);
            check(es.u_core.n_ok, cnt_before, "pas prete : rien envoye");
            force_notready = 0;
            repeat (4) @(negedge clk);
            access(0, 8'h91, 0, rd); check(rd, 16'hE501, "reprise apres pas prete");
        end
        if (ncoll != 0) errs = errs + ncoll;
        if (nviol != 0) begin
            if (!EXPECT_FAIL) $display("  [h%0d] ERREUR : %0d violation(s) d'établissement/maintien", SEED, nviol);
            errs = errs + nviol;
        end
        done = 1;
    end
endmodule


module tb_link;
    reg clk = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;          // 25,2 MHz
    always #18.5185 clk27 = ~clk27;      // 27 MHz (quartz de la carte E/S, sans rapport de phase)
    initial begin #200 rst_n = 1; end

    wire [8:0]  d;
    wire [31:0] e [0:8];
    wire [31:0] n [0:8];
    //               RXN  DCLK  DFWD  DBACK  NTR  SEED  FAIL  SPECIAL
    link_harness #(1,  2.0,  2.0,  2.0,  300,  1,   0,    1) h0 (clk, clk27, rst_n, d[0], e[0], n[0]);
    link_harness #(1,  5.0,  5.0,  5.0,  300,  2,   0,    0) h1 (clk, clk27, rst_n, d[1], e[1], n[1]);
    link_harness #(1, 10.0, 10.0, 10.0,  300,  3,   0,    1) h2 (clk, clk27, rst_n, d[2], e[2], n[2]);
    link_harness #(1, 15.0, 15.0, 15.0,  300,  4,   0,    0) h3 (clk, clk27, rst_n, d[3], e[3], n[3]);
    link_harness #(1,  3.0, 12.0,  8.0,  300,  5,   0,    0) h4 (clk, clk27, rst_n, d[4], e[4], n[4]);
    link_harness #(0,  2.0,  2.0,  2.0,  300,  6,   0,    0) h5 (clk, clk27, rst_n, d[5], e[5], n[5]);
    link_harness #(0,  5.0,  5.0,  5.0,  300,  7,   0,    1) h6 (clk, clk27, rst_n, d[6], e[6], n[6]);
    link_harness #(0, 10.0,  5.0,  9.0,  300,  8,   1,    0) h7 (clk, clk27, rst_n, d[7], e[7], n[7]);
    link_harness #(1, 10.0,  5.0,  9.0,  300,  9,   0,    0) h8 (clk, clk27, rst_n, d[8], e[8], n[8]);   // mêmes fils, RX_NEG = 1 : juste

    integer i, bad = 0, total = 0;
    initial begin
        $display("tb_link : 9 réglages de retards des fils");
        wait (&d);
        for (i = 0; i < 9; i = i + 1) begin
            total = total + n[i];
            if (i == 7) begin
                $display("  réglage %0d (RX_NEG=0, 10/5/9 ns : la réponse arrive 0,8 ns avant le front montant, DOIT échouer) : %0d erreur(s) sur %0d transactions %0s",
                         i, e[i], n[i], (e[i] != 0) ? "-> echoue bien" : "-> N'ECHOUE PAS (controles aveugles ?)");
                if (e[i] == 0) bad = bad + 1;
            end else begin
                $display("  réglage %0d : %0d erreur(s) sur %0d transactions", i, e[i], n[i]);
                if (e[i] != 0) bad = bad + 1;
            end
        end
        if (bad == 0) $display("OK tb_link : %0d transactions, 8 réglages justes, le réglage piégé est détecté", total);
        else          $display("ECHEC tb_link : %0d réglage(s) en défaut", bad);
        $finish;
    end
    initial begin #20_000_000; $display("ECHEC tb_link : délai de simulation dépassé"); $finish; end
endmodule


// =============================================================================
//  tb_link_sys / tb_link_absent : le vrai CPU (im1r_core) exécute exemples/link_sim.asm
// =============================================================================
module link_sys #(parameter ES_PRESENT = 1) ();
    reg clk = 0, clk_usb = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #41.6667 clk_usb = ~clk_usb;
    always #18.5185 clk27 = ~clk27;
    localparam real D = 5.0;

    wire       req, we, ad_oe, ack_cpu, rdy_n_cpu, halted;
    wire [7:0] ad_o;
    tri1 [7:0] bus_cpu;
    wire [5:0] leds;
    im1r_core #(.MONITOR_HEX("build/link_prog.hex"), .FONT_HEX("font_ref.hex"), .REMOTE_MASK(16'h0208)) dut (
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(), .tmds_g(), .tmds_b(),
        .bus_req_es(req), .bus_we(we), .bus_ad_o(ad_o), .bus_ad_oe(ad_oe), .bus_ad_i(bus_cpu),
        .bus_ack_es(ack_cpu), .bus_rdy_n_es(rdy_n_cpu), .halted(halted)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;

    wire [5:0] es_led_n;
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
        im1es_top es (
            .clk27(clk27), .s1(1'b0), .s2(1'b1), .led_n(es_led_n), .ws2812(),
            .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
            .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
            .uart_tx(), .uart_rx(1'b1)
        );
        wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
        assign #(D) es_drv_at_cpu = es_drv;
        assign bus_cpu = es_drv_at_cpu;
        assign #(D) ack_cpu = es_ack;
        assign #(D) rdy_n_cpu = es_rdy_n;
    end else begin : g_none
        // Carte absente : les tirages du .cst de la carte CPU (ACK vers le bas, RDY_N vers le haut, AD vers le haut)
        assign ack_cpu = 1'b0;
        assign rdy_n_cpu = 1'b1;
        assign es_led_n = 6'h3F;
    end endgenerate

    function [15:0] ram; input [15:0] a; ram = dut.u_ram.mem[a]; endfunction
    integer err = 0, t_end;
    task chk(input [15:0] a, input [15:0] exp, input [8*28-1:0] what);
        if (ram(a) !== exp) begin
            err = err + 1; $display("  ERREUR %0s (0x%h) : %h, attendu %h", what, a, ram(a), exp);
        end else $display("  %0s = %h", what, ram(a));
    endtask
    initial begin
        #300 rst_n = 1;
        wait (halted);
        t_end = $time;
        if (ES_PRESENT) $display("tb_link_sys : HALT au bout de %0d us", t_end / 1000);
        else            $display("tb_link_absent : HALT au bout de %0d us", t_end / 1000);
        if (ES_PRESENT) begin
            chk(16'h0F80, 16'h0001, "LINK_STAT (prete)");
            chk(16'h0F81, 16'hE501, "LINK_ID");
            chk(16'h0F82, 16'h0000, "erreurs de la boucle");
            chk(16'h0F83, 16'd405,  "LINK_CNT");
            chk(16'h0F84, 16'h0000, "LINK_ERR");
            chk(16'h0F85, 16'h0002, "BUTTONS (S2)");
            chk(16'h0F86, 16'h002A, "LEDS relu");
            if (es_led_n !== ~6'h2A) begin err = err + 1; $display("  ERREUR broches LEDs de la carte E/S : %b", ~es_led_n); end
        end else begin
            chk(16'h0F80, 16'h0000, "LINK_STAT (absente)");
            chk(16'h0F81, 16'hFFFF, "LINK_ID");
            chk(16'h0F82, 16'd200,  "erreurs de la boucle");
            chk(16'h0F83, 16'hFFFF, "LINK_CNT");
            chk(16'h0F85, 16'hFFFF, "BUTTONS");
            chk(16'h0F86, 16'hFFFF, "LEDS relu");
            // aucun délai maximum : 400 accès × 1 024 cycles feraient plus de 16 ms
            if (t_end > 4_000_000) begin err = err + 1; $display("  ERREUR : trop long, le pont a attendu la carte absente"); end
        end
        chk(16'h0F87, 16'h005A, "VID_COLORS (local)");
        chk(16'h0F88, ES_PRESENT ? 16'h0001 : 16'h0000, "LINK_STAT a la fin");
        chk(16'h0F89, 16'hD0E5, "fin du programme");
        if (err == 0) begin if (ES_PRESENT) $display("OK tb_link_sys"); else $display("OK tb_link_absent"); end
        else begin if (ES_PRESENT) $display("ECHEC tb_link_sys : %0d erreur(s)", err); else $display("ECHEC tb_link_absent : %0d erreur(s)", err); end
        $finish;
    end
    initial begin #50_000_000; $display("ECHEC : le programme n'a pas fini (pas de HALT)"); $finish; end
endmodule

module tb_link_sys;    link_sys #(1) s (); endmodule
module tb_link_absent; link_sys #(0) s (); endmodule


// =============================================================================
//  tb_link_prog / tb_link_prog_fault : le moniteur + exemples/link_test.asm (le programme de la carte, raccourci)
// =============================================================================
//  build/link_test_rtl_words.hex : link_test.asm avec NOUT = 2 et NIN = 200 (voir run_tests.sh).
//  FAULT = 1 : le fil AD[3] entre les cartes est COUPÉ (chaque carte lit 1 grâce à son tirage vers le haut) :
//  les ADRESSES sont abîmées aussi (0x91 → 0x99) ; le programme doit le voir (LINK_ID = 0808, erreurs de bits)
//  et finir par « RESULTAT : ECHEC ».
module link_prog #(parameter FAULT = 0) ();
    reg clk_pix = 0, clk_usb = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;
    always #41.6667 clk_usb = ~clk_usb;
    always #18.5185 clk27 = ~clk27;
    localparam CPB = 219;
    localparam real BIT = CPB * 39.6826;
    localparam real D = 6.0;
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;

    // ---- carte CPU ----
    wire       req, we, ad_oe, ack_cpu, rdy_n_cpu;
    wire [7:0] ad_o;
    tri1 [7:0] bus_cpu;
    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(4),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2),
                .REMOTE_MASK(16'h0208)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(), .tmds_g(), .tmds_b(),
        .bus_req_es(req), .bus_we(we), .bus_ad_o(ad_o), .bus_ad_oe(ad_oe), .bus_ad_i(bus_cpu),
        .bus_ack_es(ack_cpu), .bus_rdy_n_es(rdy_n_cpu), .halted(halted)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;

    // ---- les fils (AD[3] coupé si FAULT) ----
    wire es_clk, es_rst_n, es_req, es_we, es_ack, es_rdy_n;
    wire [7:0] cpu_drv_at_es, es_drv_at_cpu;
    assign #(D) es_clk = ~clk_pix;
    assign #(D) es_rst_n = rst_n;
    assign #(D) es_req = req;
    assign #(D) es_we = we;
    assign #(D) cpu_drv_at_es = cpu_drv;
    tri1 [7:0] bus_es;
    assign bus_es = cpu_drv_at_es;
    // ---- carte E/S ----
    reg s1 = 0, s2 = 0;
    wire [5:0] es_led_n;
    im1es_top es (
        .clk27(clk27), .s1(s1), .s2(s2), .led_n(es_led_n), .ws2812(),
        .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
        .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
        .uart_tx(), .uart_rx(1'b1)
    );
    wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
    assign #(D) es_drv_at_cpu = es_drv;
    assign bus_cpu = es_drv_at_cpu;
    assign #(D) ack_cpu = es_ack;
    assign #(D) rdy_n_cpu = es_rdy_n;
    // Fil coupé : on force les DEUX bouts de AD[3] à 1 (tirage vers le haut de chaque carte)
    initial if (FAULT) begin #1; force bus_es[3] = 1'b1; force bus_cpu[3] = 1'b1; end

    // ---- UART ----
    reg [7:0] txlog [0:8191];
    integer n = 0, b, err = 0, i, nw, n0, mark = 0;
    reg [7:0] cur;
    always begin
        wait (uart_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = uart_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end
    task send_byte; input [7:0] v; integer k;
        begin
            uart_rx = 0; #(BIT);
            for (k = 0; k < 8; k = k + 1) begin uart_rx = v[k]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*80-1:0] s; integer k, len;
        begin
            len = 0;
            for (k = 0; k < 80; k = k + 1) if (s[8*k +: 8] != 0) len = k + 1;
            for (k = len - 1; k >= 0; k = k - 1) send_byte(s[8*k +: 8]);
        end
    endtask
    task wait_prompt; input integer from; integer t;
        begin
            t = 0;
            while (!(n >= from + 2 && txlog[n-2] == 8'h3E && txlog[n-1] == 8'h20) && t < 40000) begin #(BIT); t = t + 1; end
            if (t >= 40000) begin $display("ECHEC : pas d'invite > apres l'octet %0d", from); err = err + 1; end
            #(BIT*40);
        end
    endtask
    // attend (au plus 40 000 bits) que le motif apparaisse après « mark »
    task wait_s; input [8*80-1:0] pat; integer k, j, len, t; reg ok, found;
        begin
            len = 0;
            for (k = 0; k < 80; k = k + 1) if (pat[8*k +: 8] != 0) len = k + 1;
            found = 0; t = 0;
            while (!found && t < 40000) begin
                for (k = mark; k + len <= n && !found; k = k + 1) begin
                    ok = 1;
                    for (j = 0; j < len; j = j + 1) if (txlog[k+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                    if (ok) begin found = 1; mark = k + len; end
                end
                if (!found) begin #(BIT*10); t = t + 10; end
            end
            if (!found) begin $display("ECHEC : %0s absent apres l'octet %0d (recu %0d octets)", pat, mark, n); err = err + 1; end
        end
    endtask
    task expect_not; input [8*40-1:0] pat; integer k, j, len; reg ok;
        begin
            len = 0;
            for (k = 0; k < 40; k = k + 1) if (pat[8*k +: 8] != 0) len = k + 1;
            for (k = 0; k + len <= n; k = k + 1) begin
                ok = 1;
                for (j = 0; j < len; j = j + 1) if (txlog[k+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                if (ok) begin $display("ECHEC : %0s ne devrait pas apparaitre (octet %0d)", pat, k); err = err + 1; end
            end
        end
    endtask

    reg [15:0] w [0:2047];
    initial begin
        #500 rst_n = 1;
        #(BIT*600);
        wait_prompt(0);
        for (i = 0; i < 2048; i = i + 1) w[i] = 16'hxxxx;
        $readmemh("build/link_test_rtl_words.hex", w);
        nw = 0; while (w[nw] !== 16'hxxxx && nw < 2048) nw = nw + 1;
        for (i = 0; i < nw; i = i + 1) dut.u_ram.mem[16'h1100 + i] = w[i];   // comme tb_sdram_sys : directement en RAM
        n0 = n; mark = n0; send_str("g 1100\015");
        wait_s("LINK_STAT = 0001");
        if (FAULT == 0) begin
            wait_s("LINK_ID   = E501 (carte E/S, liaison v1)");
            wait_s("bits un par un (32 valeurs) : OK");
            wait_s("erreurs : 0000");
            wait_s("LINK_ERR = 0000");
            wait_s("LINK_STAT = 0001");
            wait_s("RESULTAT : OK, la liaison est juste");
            expect_not("ERREUR");
        end else begin
            // AD[3] coupé abîme AUSSI l'adresse : 0x91 devient 0x99 (registre vide, lu 0x0000), puis la carte CPU
            // lit les bits 3 et 11 à 1 → 0x0808
            wait_s("LINK_ID   = 0808 : ATTENDU E501");
            wait_s("ERREUR bit : ecrit 0001 lu 0808");
            wait_s("bits un par un : ERREURS");
            wait_s("RESULTAT : ECHEC");
        end
        wait_s("Une touche pour finir.");
        if (FAULT) wait_s("BUTTONS = 0808");      // adresse 0x31 abîmée en 0x39 : toujours 0x0808
        else begin
            wait_s("BUTTONS = 0000");
            s1 = 1;                               // bouton S1 de la carte E/S
            wait_s("BUTTONS = 0001");
        end
        #(BIT*20);
        if (FAULT == 0 && es_led_n !== ~6'h07) begin $display("ECHEC : LEDs de la carte E/S = %b, attendu 000111", ~es_led_n); err = err + 1; end
        send_byte(8'h0D);                         // une touche par l'UART : fin du programme
        wait_s("fin du test");
        wait_prompt(n0);
        if (halted) begin $display("ECHEC : CPU en HALT"); err = err + 1; end
        if (err != 0 || FAULT) begin
            $write("UART (imprimable) :");
            for (b = n0; b < n && b < n0 + 1500; b = b + 1) $write("%s", (txlog[b] >= 32 && txlog[b] < 127) ? txlog[b] : (txlog[b] == 13 ? 8'h7C : 8'h2E));
            $write("\n");
        end
        if (err == 0 && !FAULT) $display("OK   tb_link_prog : link_test.asm sur le moniteur, carte E/S simulee : RESULTAT : OK, boutons -> LEDs");
        else if (err == 0)      $display("OK   tb_link_prog_fault : fil AD[3] coupe detecte (bits 3 et 11), RESULTAT : ECHEC");
        else                    $display("ECHEC link_prog : %0d erreur(s)", err);
        $finish;
    end
    initial begin
        #400_000_000;
        $display("ECHEC link_prog : delai depasse (%0d octets recus)", n);
        $finish;
    end
endmodule

module tb_link_prog;       link_prog #(0) t (); endmodule
module tb_link_prog_fault; link_prog #(1) t (); endmodule


// =============================================================================
//  ÉTAPE 2 : l'UART est sur la carte E/S
// =============================================================================
//  uart_sys   : CPU + carte E/S, le programme exemples/uart_sim.asm (build/uart_prog.hex) tient lieu de moniteur.
//               Le banc joue le Mac : il envoie « ABC » sur le fil RX de la carte E/S et relit ce qu'elle émet.
//  uart_mon   : le vrai moniteur ; le banc joue im1send.py.
//  Les deux utilisent le même câblage que link_sys (fils avec retards), le port UART de la carte CPU est inutilisé :
//  il doit rester au repos (1) pendant tout le banc.
module uart_wires #(
    parameter ES_PRESENT = 1,
    parameter ROM = "build/uart_prog.hex",
    parameter [15:0] ZERO = 16'h0010,
    parameter [15:0] MASK = 16'h0218     // étape 3 : 16'h0219 (le clavier aussi est sur la carte E/S)
) (
    input  wire clk, input wire rst_n, input wire clk_usb, input wire clk27,
    input  wire es_uart_rx, output wire es_uart_tx,
    output wire halted, output wire cpu_uart_tx
);
    localparam real D = 6.0;
    wire       req, we, ad_oe, ack_cpu, rdy_n_cpu;
    wire [7:0] ad_o;
    tri1 [7:0] bus_cpu;
    wire [5:0] leds;
    im1r_core #(.MONITOR_HEX(ROM), .FONT_HEX("font_ref.hex"), .LED_MODE(4),
                .CLK_HZ(25200000), .UART_CPB(219), .USB_MS_TICKS(300), .USB_POLL_MS(2),
                .REMOTE_MASK(MASK), .REMOTE_SAFE(ZERO)) dut (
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
        im1es_top es (
            .clk27(clk27), .s1(1'b0), .s2(1'b0), .led_n(), .ws2812(),
            .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
            .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
            .uart_tx(es_uart_tx), .uart_rx(es_uart_rx)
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
    end endgenerate
endmodule


module uart_sys #(parameter ES_PRESENT = 1) ();
    reg clk = 0, clk_usb = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #41.6667 clk_usb = ~clk_usb;
    always #18.5185 clk27 = ~clk27;
    localparam real BIT = 219 * 39.6826;
    reg es_rx = 1;
    wire es_tx, halted, cpu_tx;
    uart_wires #(.ES_PRESENT(ES_PRESENT), .ROM("build/uart_prog.hex")) w (
        .clk(clk), .rst_n(rst_n), .clk_usb(clk_usb), .clk27(clk27),
        .es_uart_rx(es_rx), .es_uart_tx(es_tx), .halted(halted), .cpu_uart_tx(cpu_tx));
    function [15:0] ram; input [15:0] a; ram = w.dut.u_ram.mem[a]; endfunction
    integer err = 0;
    task chk(input [15:0] a, input [15:0] exp, input [8*40-1:0] what);
        if (ram(a) !== exp) begin err = err + 1; $display("  ERREUR %0s (0x%h) : %h, attendu %h", what, a, ram(a), exp); end
        else $display("  %0s = %h", what, ram(a));
    endtask
    // le banc joue le Mac : trois octets envoyés à la file, 300 µs après le reset
    task send_byte; input [7:0] v; integer k;
        begin
            es_rx = 0; #(BIT);
            for (k = 0; k < 8; k = k + 1) begin es_rx = v[k]; #(BIT); end
            es_rx = 1; #(BIT);
        end
    endtask
    initial begin
        #300 rst_n = 1;
        if (ES_PRESENT) begin
            #300_000;
            send_byte(8'h41); send_byte(8'h42); send_byte(8'h43);
        end
    end
    // ce que la carte E/S émet
    reg [7:0] txlog [0:15];
    integer n = 0, b;
    reg [7:0] cur;
    always begin
        wait (es_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = es_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end
    // le port UART de la carte CPU ne doit jamais bouger (l'UART n'est plus là)
    integer cpu_tx_edges = 0;
    always @(negedge cpu_tx) cpu_tx_edges = cpu_tx_edges + 1;
    initial begin
        wait (halted);
        #(BIT*30);                                   // le temps d'émettre ce qui reste
        $display("tb_uart_sys%0s : HALT au bout de %0d us", ES_PRESENT ? "" : "_absent", $time / 1000);
        if (ES_PRESENT) begin
            chk(16'h0F80, 16'h0001, "LINK_STAT (prete)");
            chk(16'h0F81, 16'h0002, "UART_STATUS au repos");
            chk(16'h0F82, 16'h0003, "UART_STATUS, 3 octets en FIFO");
            chk(16'h0F83, 16'h0041, "1er octet lu = A");
            chk(16'h0F84, 16'h0042, "2e octet lu = B");
            chk(16'h0F85, 16'h0043, "3e octet lu = C");
            chk(16'h0F86, 16'h0002, "UART_STATUS, FIFO vide");
            chk(16'h0F87, 16'h0001, "LINK_STAT a la fin");
            if (n != 2 || txlog[0] !== 8'h55 || txlog[1] !== 8'hA7) begin
                err = err + 1; $display("  ERREUR emission : %0d octet(s), %h %h (attendu 2 : 55 A7)", n, txlog[0], txlog[1]);
            end else $display("  emission : 55 A7");
        end else begin
            chk(16'h0F80, 16'h0000, "LINK_STAT (absente)");
            chk(16'h0F81, 16'h0002, "UART_STATUS (absente) = 0002, pas FFFF");
            chk(16'h0F82, 16'h0002, "UART_STATUS (absente) = 0002");
            chk(16'h0F83, 16'h0000, "UART_DATA (absente) = 0");
            chk(16'h0F84, 16'h0000, "UART_DATA (absente) = 0");
            chk(16'h0F85, 16'h0000, "UART_DATA (absente) = 0");
            chk(16'h0F86, 16'h0002, "UART_STATUS (absente) = 0002");
            chk(16'h0F87, 16'h0000, "LINK_STAT a la fin");
            if (n != 0) begin err = err + 1; $display("  ERREUR : %0d octet(s) emis par une carte absente ?", n); end
        end
        chk(16'h0F88, 16'hD0E5, "fin du programme");
        if (cpu_tx_edges != 0) begin err = err + 1; $display("  ERREUR : le port UART de la carte CPU a bouge (%0d fronts)", cpu_tx_edges); end
        if (err == 0) $display("OK tb_uart_sys%0s", ES_PRESENT ? "" : "_absent");
        else $display("ECHEC tb_uart_sys%0s : %0d erreur(s)", ES_PRESENT ? "" : "_absent", err);
        $finish;
    end
    initial begin #80_000_000; $display("ECHEC tb_uart_sys : pas de HALT"); $finish; end
endmodule
module tb_uart_sys;        uart_sys #(1) s (); endmodule
module tb_uart_sys_absent; uart_sys #(0) s (); endmodule


// ---- le moniteur piloté par l'UART de la carte E/S ----
//  MODE 0 : carte présente, mots + g hello      MODE 1 : carte absente (le curseur reste immobile)
//  MODE 2 : carte absente et REMOTE_SAFE = 0 (contrôle négatif : le curseur DOIT bouger)
//  MODE 3 : comme 1 avec REMOTE_MASK = 0219 / REMOTE_SAFE = 0011 (étape 3 : le clavier aussi est sur la carte E/S)
module uart_mon #(parameter MODE = 0) ();
    reg clk = 0, clk_usb = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #41.6667 clk_usb = ~clk_usb;
    always #18.5185 clk27 = ~clk27;
    localparam real BIT = 219 * 39.6826;
    localparam NW = 120;
    reg es_rx = 1;
    wire es_tx, halted, cpu_tx;
    uart_wires #(.ES_PRESENT(MODE == 0), .ROM("monitor_uart.hex"),
                 .ZERO(MODE == 2 ? 16'h0000 : MODE == 3 ? 16'h0011 : 16'h0010),
                 .MASK(MODE == 3 ? 16'h0219 : 16'h0218)) w (
        .clk(clk), .rst_n(rst_n), .clk_usb(clk_usb), .clk27(clk27),
        .es_uart_rx(es_rx), .es_uart_tx(es_tx), .halted(halted), .cpu_uart_tx(cpu_tx));

    reg [7:0] txlog [0:16383];
    integer n = 0, b, err = 0, i, k, mark = 0, t;
    reg [7:0] cur;
    always begin
        wait (es_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = es_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end
    task send_byte; input [7:0] v; integer q;
        begin
            es_rx = 0; #(BIT);
            for (q = 0; q < 8; q = q + 1) begin es_rx = v[q]; #(BIT); end
            es_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*40-1:0] s; integer q, len;
        begin
            len = 0;
            for (q = 0; q < 40; q = q + 1) if (s[8*q +: 8] != 0) len = q + 1;
            for (q = len - 1; q >= 0; q = q - 1) send_byte(s[8*q +: 8]);
        end
    endtask
    task send_hex4; input [15:0] v;
        integer q; reg [3:0] d;
        begin
            for (q = 3; q >= 0; q = q - 1) begin
                d = v[4*q +: 4];
                send_byte(d < 10 ? 8'h30 + d : 8'h37 + d);
            end
        end
    endtask
    task wait_prompt; input integer from;
        begin
            t = 0;
            while (!(n >= from + 2 && txlog[n-2] == 8'h3E && txlog[n-1] == 8'h20) && t < 60000) begin #(BIT); t = t + 1; end
            if (t >= 60000) begin $display("ECHEC : pas d'invite > apres l'octet %0d", from); err = err + 1; end
        end
    endtask
    // nombre de « : » suivis d'une espace depuis l'octet « from » (= nombre de lignes « aaaa: » commencées par le moniteur)
    function integer prompts; input integer from;
        integer q, cnt;
        begin
            cnt = 0;
            for (q = from; q + 1 < n; q = q + 1) if (txlog[q] == 8'h3A && txlog[q+1] == 8'h20) cnt = cnt + 1;
            prompts = cnt;
        end
    endfunction
    task wait_s; input [8*40-1:0] pat;
        integer q, j, len, tt; reg ok, fnd;
        begin
            len = 0;
            for (q = 0; q < 40; q = q + 1) if (pat[8*q +: 8] != 0) len = q + 1;
            fnd = 0; tt = 0;
            while (!fnd && tt < 60000) begin
                for (q = mark; q + len <= n && !fnd; q = q + 1) begin
                    ok = 1;
                    for (j = 0; j < len; j = j + 1) if (txlog[q+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                    if (ok) begin fnd = 1; mark = q + len; end
                end
                if (!fnd) begin #(BIT*10); tt = tt + 10; end
            end
            if (!fnd) begin $display("ECHEC : %0s absent apres l'octet %0d (recu %0d octets)", pat, mark, n); err = err + 1; end
        end
    endtask
    function [7:0] hexc; input [3:0] d; hexc = (d < 10) ? 8'h30 + d : 8'h37 + d; endfunction

    reg [15:0] hello [0:63];
    reg [15:0] data  [0:NW-1];
    integer n0, nhello, sent, seed, pos, ff, gt, cc;
    reg [11:0] cp1, cp2;
    reg [15:0] ex;
    initial begin
        #500 rst_n = 1;
        if (MODE != 0) begin
            // ---- carte absente : on laisse tourner, on regarde le curseur de l'écran ----
            #3_000_000;  cp1 = w.dut.cursor_pos;
            #3_000_000;  cp2 = w.dut.cursor_pos;
            ff = 0; gt = 0;
            for (cc = 0; cc < 2400; cc = cc + 1) begin
                if (w.dut.u_vram.mem[cc][7:0] === 8'hFF) ff = ff + 1;
                if (w.dut.u_vram.mem[cc][7:0] === 8'h3E) gt = gt + 1;       // « > » de l'invite
            end
            $display("curseur a 3 ms : %0d, a 6 ms : %0d, cases 0xFF a l'ecran : %0d, invites > : %0d", cp1, cp2, ff, gt);
            if (MODE == 1 || MODE == 3) begin
                if (cp1 !== cp2 || ff != 0) begin err = err + 1; $display("ECHEC : le moniteur lit des octets fantomes sans carte E/S"); end
                if (cp1 == 0 || gt == 0) begin err = err + 1; $display("ECHEC : le moniteur n'a pas affiche son invite (bloque sur l'UART absente ?)"); end
                if (halted) begin err = err + 1; $display("ECHEC : CPU en HALT"); end
                if (err == 0) $display("OK   tb_uart_mon_absent%0s : sans carte E/S le moniteur affiche son invite (curseur %0d) puis reste tranquille", MODE == 3 ? "3" : "", cp1);
                else          $display("ECHEC tb_uart_mon_absent%0s", MODE == 3 ? "3" : "");
            end else begin
                if (cp1 === cp2 && ff == 0) begin err = err + 1; $display("ECHEC : sans REMOTE_SAFE le moniteur aurait du lire des 0xFF (le banc ne voit pas le defaut)"); end
                if (err == 0) $display("OK   tb_uart_mon_nozero : controle negatif, sans REMOTE_SAFE le moniteur lit bien des 0xFF (curseur %0d -> %0d)", cp1, cp2);
                else          $display("ECHEC tb_uart_mon_nozero");
            end
            $finish;
        end
        // ---- carte presente : im1send.py joue par le banc ----
        #(BIT*400);
        wait_prompt(0);
        $display("invite recue par l'UART de la carte E/S apres %0d octets", n);
        for (i = 0; i < 64; i = i + 1) hello[i] = 16'hxxxx;
        $readmemh("build/hello_words.hex", hello);
        nhello = 0; while (hello[nhello] !== 16'hxxxx && nhello < 64) nhello = nhello + 1;
        seed = 1;
        for (i = 0; i < NW; i = i + 1) begin seed = seed * 1103515245 + 12345; data[i] = seed[30:15]; end

        // 1. « e 2000 » + NW mots (2 lignes d'avance au plus, comme im1send --window 2)
        n0 = n; mark = n0;
        send_str("e 2000\015");
        t = 0; while (prompts(n0) < 1 && t < 60000) begin #(BIT); t = t + 1; end      // le moniteur affiche « 2000: »
        sent = 0;
        for (i = 0; i < NW; i = i + 1) begin
            t = 0;
            while (sent - (prompts(n0) - 1) >= 2 && t < 60000) begin #(BIT); t = t + 1; end
            send_hex4(data[i]); send_byte(8'h0D);
            sent = sent + 1;
        end
        t = 0; while (prompts(n0) < NW + 1 && t < 60000) begin #(BIT); t = t + 1; end
        send_byte(8'h0D);                               // ligne vide : fin de la saisie
        wait_prompt(n0);
        // l'écho doit être EXACTEMENT « e 2000\r\n », puis « aaaa: wwww\r\n » pour chaque mot, puis « aaaa: \r\n> »
        pos = n0 + 8;
        for (i = 0; i <= NW; i = i + 1) begin
            ex = 16'h2000 + i;
            for (k = 3; k >= 0; k = k - 1) begin
                if (txlog[pos] !== hexc(ex[4*k +: 4])) begin if (err < 5) $display("  ECHEC echo mot %0d : octet %0d = %h attendu %h", i, pos, txlog[pos], hexc(ex[4*k +: 4])); err = err + 1; end
                pos = pos + 1;
            end
            if (txlog[pos] !== 8'h3A || txlog[pos+1] !== 8'h20) begin if (err < 5) $display("  ECHEC echo mot %0d : pas de ': '", i); err = err + 1; end
            pos = pos + 2;
            if (i < NW) begin
                for (k = 3; k >= 0; k = k - 1) begin
                    if (txlog[pos] !== hexc(data[i][4*k +: 4])) begin if (err < 5) $display("  ECHEC echo mot %0d : valeur octet %0d = %h attendu %h", i, pos, txlog[pos], hexc(data[i][4*k +: 4])); err = err + 1; end
                    pos = pos + 1;
                end
            end
            if (txlog[pos] !== 8'h0D || txlog[pos+1] !== 8'h0A) begin if (err < 5) $display("  ECHEC echo mot %0d : pas de CR LF", i); err = err + 1; end
            pos = pos + 2;
        end
        if (txlog[pos] !== 8'h3E || txlog[pos+1] !== 8'h20 || pos + 2 != n) begin err = err + 1; $display("  ECHEC : fin de l'echo (pos %0d, %0d octets recus)", pos, n); end
        // le moniteur a bien rangé les mots en RAM
        for (i = 0; i < NW; i = i + 1)
            if (w.dut.u_ram.mem[16'h2000 + i] !== data[i]) begin
                if (err < 5) $display("  ECHEC RAM[%h] = %h attendu %h", 16'h2000 + i, w.dut.u_ram.mem[16'h2000 + i], data[i]);
                err = err + 1;
            end
        $display("%0d mots envoyes par l'UART de la carte E/S, echo et RAM verifies", NW);

        // 2. hello.asm (adresse 0x1100) : e 1100, les mots, g 1100
        n0 = n; mark = n0;
        send_str("e 1100\015");
        t = 0; while (prompts(n0) < 1 && t < 60000) begin #(BIT); t = t + 1; end
        sent = 0;
        for (i = 0; i < nhello; i = i + 1) begin
            t = 0;
            while (sent - (prompts(n0) - 1) >= 2 && t < 60000) begin #(BIT); t = t + 1; end
            send_hex4(hello[i]); send_byte(8'h0D);
            sent = sent + 1;
        end
        t = 0; while (prompts(n0) < nhello + 1 && t < 60000) begin #(BIT); t = t + 1; end
        send_byte(8'h0D);
        wait_prompt(n0);
        n0 = n; mark = n0;
        send_str("g 1100\015");
        wait_s("Hello, World!");
        wait_prompt(n0);
        if (halted) begin err = err + 1; $display("ECHEC : CPU en HALT"); end
        if (cpu_tx !== 1'b1) begin err = err + 1; $display("ECHEC : le port UART de la carte CPU n'est pas au repos"); end
        if (err == 0) $display("OK   tb_uart_mon : moniteur + e/g par l'UART de la carte E/S (%0d mots + hello.asm), echo et RAM exacts", NW);
        else          $display("ECHEC tb_uart_mon : %0d erreur(s)", err);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC uart_mon : delai depasse (%0d octets recus)", n); $finish; end
endmodule
module tb_uart_mon;        uart_mon #(0) t (); endmodule
module tb_uart_mon_absent; uart_mon #(1) t (); endmodule
module tb_uart_mon_absent3; uart_mon #(3) t (); endmodule
module tb_uart_mon_nozero; uart_mon #(2) t (); endmodule
