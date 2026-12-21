// =============================================================================
//  IM-1 — bancs de test SYSTÈME de la lecture de clé USB (rapport 15, étape 6 : REMOTE_MASK = 0399, REMOTE_SAFE = 0191)
// =============================================================================
//  Le CPU exécute exemples/usb_disk.asm : il attend que la clé soit « prête », lit la taille, puis lit des secteurs par les
//  registres DSK_* de la carte E/S (0xF081 à 0xF08A), recopie les mots en RAM et range ses relevés (voir l'en-tête du
//  programme). La carte E/S est vraie (im1es_top) ; la clé est un modèle de simulation (fake_keyboard KIND 1 : protocole BOT +
//  commandes SCSI, tb_system_ref.v), écrit avec des délais, indépendamment de l'hôte. Le banc relit la RAM du CPU.
//
//    tb_usb6_a    clé full-speed (EP0 de 64, bulk de 64) sur le port 1 : toutes les lectures, les erreurs 0x21 et 0x20
//    tb_usb6_b    clé sur le PORT 2 (EP0 de 8, bulk de 32, 2 NAK avant chaque phase, 2 « pas prête ») + clavier low-speed sur le port 1
//    tb_usb6_c    aucune clé : DSK_STAT = 0, la commande est refusée (erreur 1), le programme va au bout
//    tb_usb6_d    la clé est débranchée en pleine lecture : erreur 2 (clé perdue en cours), puis erreur 1 ; rien ne se bloque
//    tb_usb6_e    clé à paquets bulk de 8 octets (CBW en 4 morceaux) : mêmes résultats que a
//  Compiler : iverilog -g2005 -DIM1_SIM -s tb_usb6_a -o build/tb_usb6_a tb_usb6.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v
// =============================================================================
`timescale 1ns/1ps

module usb6_wires #(
    parameter ROM = "build/disk_prog.hex",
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
    im1es_top #(.USB_MS_TICKS(1200), .USB_POLL_MS(2), .USB_BOT_TO_MS(400), .USB_BOT_RETRY_MS(5)) es (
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

module usb6_sys #(
    parameter SCEN = 0,
    parameter P1 = 1, parameter P1FS = 1, parameter P1KIND = 1, parameter P1MPS = 64, parameter P1BMPS = 64,
    parameter P2 = 0, parameter P2FS = 1, parameter P2KIND = 1, parameter P2MPS = 64, parameter P2BMPS = 64,
    parameter [15:0] PORTS = 16'h001B          // USB_PORTS attendu
) ();
    reg clk = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #18.5185 clk27 = ~clk27;
    wire halted;
    wire [5:0] es_led_n;
    usb6_wires w (.clk(clk), .rst_n(rst_n), .clk27(clk27), .halted(halted), .es_led_n(es_led_n));
    fake_keyboard #(.BIT(P1FS ? 83.3333 : 666.667), .FS(P1FS), .KIND(P1KIND), .MPS(P1MPS), .BMPS(P1BMPS)) d1 (.dp(w.usb_dp),  .dm(w.usb_dm));
    fake_keyboard #(.BIT(P2FS ? 83.3333 : 666.667), .FS(P2FS), .KIND(P2KIND), .MPS(P2MPS), .BMPS(P2BMPS)) d2 (.dp(w.usb2_dp), .dm(w.usb2_dm));
    initial begin
        #1;
        if (!P1) d1.connected = 1'b0;
        if (!P2) d2.connected = 1'b0;
        if (SCEN == 1) begin d2.nrdy_left = 2; d2.nak_per_cmd = 2; end    // b : la clé met du temps à être prête et fait des NAK
    end
    function [15:0] ram; input [15:0] a; ram = w.dut.u_ram.mem[a]; endfunction
    integer err = 0, k, i;
    task chk(input [15:0] got, input [15:0] exp, input [8*60-1:0] what);
        if (got !== exp) begin err = err + 1; $display("  ERREUR %0s : %h, attendu %h", what, got, exp); end
        else $display("  %0s = %h", what, got);
    endtask
    task chkn(input integer got, input integer exp, input [8*60-1:0] what);
        if (got !== exp) begin err = err + 1; $display("  ERREUR %0s : %0d, attendu %0d", what, got, exp); end
        else $display("  %0s = %0d", what, got);
    endtask
    // attendre (au plus tmax ms) que le programme ait fini (0x0FA0 = D0E6)
    task wait_done(input integer tmax_ms);
        begin
            k = 0;
            while (ram(16'h0FA0) !== 16'hD0E6 && k < tmax_ms) begin #1_000_000; k = k + 1; end
            if (ram(16'h0FA0) !== 16'hD0E6) begin err = err + 1; $display("  ERREUR : le programme n'a pas fini au bout de %0d ms", tmax_ms); end
            else $display("  programme termine apres %0d ms", k);
        end
    endtask
    // le secteur L (clé numéro n : d1 ou d2) recopié en RAM à partir de a doit avoir le contenu attendu
    task chk_sec1(input [15:0] a, input [31:0] L);
        integer ok; reg [7:0] hi, lo;
        begin
            ok = 1;
            for (i = 0; i < 256; i = i + 1) begin
                hi = d1.secbyte(L, 2*i); lo = d1.secbyte(L, 2*i+1);
                if (ram(a + i) !== {hi, lo}) begin if (ok) $display("  ERREUR secteur %0d mot %0d : %h attendu %h", L, i, ram(a + i), {hi, lo}); ok = 0; end
            end
            if (!ok) err = err + 1; else $display("  secteur %0d recopie en RAM : contenu exact", L);
        end
    endtask
    task chk_sec2(input [15:0] a, input [31:0] L);
        integer ok; reg [7:0] hi, lo;
        begin
            ok = 1;
            for (i = 0; i < 256; i = i + 1) begin
                hi = d2.secbyte(L, 2*i); lo = d2.secbyte(L, 2*i+1);
                if (ram(a + i) !== {hi, lo}) begin if (ok) $display("  ERREUR secteur %0d mot %0d : %h attendu %h", L, i, ram(a + i), {hi, lo}); ok = 0; end
            end
            if (!ok) err = err + 1; else $display("  secteur %0d recopie en RAM : contenu exact", L);
        end
    endtask
    // résultats d'une commande n (0..5) : 4 mots à partir de 0x0F84 + 4n
    task res(input integer n, input [15:0] s0, input [15:0] s1, input [15:0] e, input [8*40-1:0] nm);
        begin
            chk(ram(16'h0F84 + 4*n), s0, {nm, " : STAT apres CMD"});
            chk(ram(16'h0F85 + 4*n), s1, {nm, " : STAT final"});
            chk(ram(16'h0F86 + 4*n), e,  {nm, " : DSK_ERR"});
            chk(ram(16'h0F87 + 4*n), 16'h0000, {nm, " : DSK_PTR apres 256"});
        end
    endtask

    initial begin
        #300 rst_n = 1;
        case (SCEN)
        // ---------------------------------------------------------------- a, b, e : clé normale (port 1 ou 2)
        0, 1, 4: begin
            wait_done(150);
            chk(ram(16'h0F80), PORTS, "USB_PORTS");
            chk(ram(16'h0F81), 16'h0009, "DSK_STAT au depart (presente + prete)");
            chk(ram(16'h0F82), 16'd1000, "DSK_SIZE_LO");
            chk(ram(16'h0F83), 16'd0,    "DSK_SIZE_HI");
            res(0, 16'h000A, 16'h0009, 16'h0000, "secteur 0");
            res(1, 16'h000A, 16'h0009, 16'h0000, "secteur 7");
            res(2, 16'h000A, 16'h0009, 16'h0000, "secteur 999");
            res(3, 16'h000D, 16'h000D, 16'h0021, "secteur 1000 (hors limites)");
            res(4, 16'h000D, 16'h000D, 16'h0020, "commande inconnue (3)");
            res(5, 16'h000A, 16'h0009, 16'h0000, "secteur 3 apres les erreurs");
            if (SCEN == 1) begin
                chk_sec2(16'h1000, 0); chk_sec2(16'h1100, 7); chk_sec2(16'h1200, 999); chk_sec2(16'h1500, 3);
                chkn(d2.n_read, 4, "READ(10) recus par la cle");
                chkn(d2.n_bad_cbw, 0, "CBW invalides");
                chkn(d2.n_tur, 3, "TEST UNIT READY (2 pas prete + 1)");
                chkn(d1.configured, 1, "clavier du port 1 configure");
            end else begin
                chk_sec1(16'h1000, 0); chk_sec1(16'h1100, 7); chk_sec1(16'h1200, 999); chk_sec1(16'h1500, 3);
                chkn(d1.n_read, 4, "READ(10) recus par la cle");
                chkn(d1.n_bad_cbw, 0, "CBW invalides");
            end
        end
        // ---------------------------------------------------------------- c : aucune clé
        2: begin
            wait_done(400);
            chk(ram(16'h0F80), 16'h0000, "USB_PORTS, rien de branche");
            chk(ram(16'h0F81), 16'h0000, "DSK_STAT = 0 (pas de cle)");
            chk(ram(16'h0F82), 16'h0000, "DSK_SIZE_LO");
            res(0, 16'h0004, 16'h0004, 16'h0001, "secteur 0 sans cle");
            res(4, 16'h0004, 16'h0004, 16'h0020, "commande inconnue sans cle");
        end
        // ---------------------------------------------------------------- d : clé débranchée en pleine lecture
        3: begin
            k = 0;
            while (w.es.u_core.cmd_pend !== 1'b1 && k < 200_000) begin #1_000; k = k + 1; end   // la première lecture est partie
            #150_000;
            d1.connected = 1'b0;
            wait_done(400);
            res(0, 16'h000A, 16'h0004, 16'h0002, "secteur 0 : cle perdue en cours");
            chk(ram(16'h0F88), 16'h0004, "commande suivante : STAT");
            chk(ram(16'h0F8A), 16'h0001, "commande suivante : erreur 1 (pas prete)");
        end
        endcase
        if (err == 0) $display("OK tb_usb6 (scenario %0d)", SCEN);
        else          $display("ECHEC tb_usb6 (scenario %0d) : %0d erreur(s)", SCEN, err);
        $finish;
    end
    initial begin #1_800_000_000; $display("ECHEC tb_usb6 (scenario %0d) : delai depasse", SCEN); $finish; end
endmodule

// a : clé FS sur le port 1 (USB_PORTS = 001B)
module tb_usb6_a;  usb6_sys #(.SCEN(0), .PORTS(16'h001B)) s (); endmodule
// b : clé FS sur le port 2 (EP0 de 8, bulk de 32), clavier LS sur le port 1 : 1B15
module tb_usb6_b;  usb6_sys #(.SCEN(1), .P1FS(0), .P1KIND(0), .P1MPS(8), .P2(1), .P2MPS(8), .P2BMPS(32), .PORTS(16'h1B15)) s (); endmodule
// c : rien
module tb_usb6_c;  usb6_sys #(.SCEN(2), .P1(0)) s (); endmodule
// d : débranchement en pleine lecture
module tb_usb6_d;  usb6_sys #(.SCEN(3)) s (); endmodule
// e : bulk de 8 octets
module tb_usb6_e;  usb6_sys #(.SCEN(4), .P1BMPS(8), .PORTS(16'h001B)) s (); endmodule
