// =============================================================================
//  IM-1 — bancs de test du SON sur la carte E/S (rapport 15, étape 4 : REMOTE_MASK = 0299, REMOTE_SAFE = 0091)
// =============================================================================
//    tb_aud_sys         exemples/aud_sim.asm directement sur le CPU, FIFO / I2S / ampli sur la carte E/S :
//                       A. registres (AUD_CTRL relu, niveau, débordement, drapeaux effacés par la lecture, vider),
//                       B. 64 mots joués, C. flux continu de 1 400 mots comme play.asm (650 mots avant PLAY, puis 3 salves de 250 mots) ;
//                       un récepteur I2S INDÉPENDANT (modèle de l'ampli) relit la sortie de la carte E/S : chaque échantillon
//                       est le bon, de bout en bout, et les trames sont espacées de 1 600 cycles EXACTEMENT (15 750 Hz) : aucun trou,
//                       aucun échantillon perdu ni doublé, BCLK / WS jamais perturbés par le trafic du pont, pa_en juste ;
//                       les 4 broches du son de la CARTE CPU restent à 0 (plus de FIFO ni d'I2S là-bas)
//    tb_aud_sys_absent  idem SANS carte E/S : tout se lit 0x0000 (FIFO vide, aucun drapeau), le programme va au bout, jamais FFFF
//    tb_aud_sys_nosafe  CONTROLE NEGATIF : sans carte E/S et sans le bit du son de REMOTE_SAFE, les lectures rendent 0xFFFF
//                       (le programme attend alors une FIFO « vide » qui ne l'est jamais : le banc doit le voir)
//  Compiler : iverilog -g2005 -DIM1_SIM -s tb_aud_sys -o build/tb_aud_sys tb_aud.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v
// =============================================================================
`timescale 1ns/1ps

// ---- le modèle de l'ampli : lit DIN sur le front MONTANT de BCLK, une trame = 16 bits gauche + 16 bits droite ----
module es_i2s_rx (input bclk, input ws, input din, input pa_en);
    reg  [31:0] sh = 0;
    reg         ws_prev = 0;
    integer     nbits = 0;
    reg  [15:0] left = 0, right = 0;
    integer     nframes = 0, bad_len = 0, mism = 0;
    reg  [15:0] smp [0:16383];          // voie gauche de chaque trame
    time        t_fr [0:16383];
    reg         pa  [0:16383];          // pa_en au moment de la trame
    always @(posedge bclk) begin
        sh = {sh[30:0], din};
        nbits = nbits + 1;
        if (ws !== ws_prev) begin
            if (nbits != 16 && nframes > 0) bad_len = bad_len + 1;
            if (ws_prev == 1'b0) left = sh[15:0];
            else begin
                right = sh[15:0];
                if (right !== left) mism = mism + 1;
                if (nframes < 16384) begin smp[nframes] = left; t_fr[nframes] = $time; pa[nframes] = pa_en; end
                nframes = nframes + 1;
            end
            nbits = 0;
        end
        ws_prev = ws;
    end
endmodule


module aud_wires #(
    parameter ES_PRESENT = 1,
    parameter ROM = "build/aud_prog.hex",
    parameter [15:0] MASK = 16'h0299,
    parameter [15:0] SAFE = 16'h0091
) (
    input  wire clk, input wire rst_n, input wire clk27,
    output wire halted,
    output wire hp_bck, output wire hp_ws, output wire hp_din, output wire hp_pa,
    output wire cpu_i2s_bclk, output wire cpu_i2s_ws, output wire cpu_i2s_din, output wire cpu_pa_en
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
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(1'b0), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(cpu_uart_tx), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(), .tmds_g(), .tmds_b(),
        .i2s_bclk(cpu_i2s_bclk), .i2s_ws(cpu_i2s_ws), .i2s_din(cpu_i2s_din), .pa_en(cpu_pa_en),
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
        wire usb_dp, usb_dm;                       // pas de clavier dans ces bancs : lignes relâchées (tirées vers 0 par IM1_SIM)
        im1es_top #(.USB_MS_TICKS(300), .USB_POLL_MS(2)) es (
            .clk27(clk27), .s1(1'b0), .s2(1'b0), .led_n(), .ws2812(),
            .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
            .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
            .uart_tx(), .uart_rx(1'b1), .usb_dp(usb_dp), .usb_dm(usb_dm),
            .hp_bck(hp_bck), .hp_ws(hp_ws), .hp_din(hp_din), .pa_en(hp_pa)
        );
        wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
        assign #(D) es_drv_at_cpu = es_drv;
        assign bus_cpu = es_drv_at_cpu;
        assign #(D) ack_cpu = es_ack;
        assign #(D) rdy_n_cpu = es_rdy_n;
    end else begin : g_none
        assign ack_cpu = 1'b0;
        assign rdy_n_cpu = 1'b1;
        assign hp_bck = 1'b0; assign hp_ws = 1'b0; assign hp_din = 1'b0; assign hp_pa = 1'b0;
    end endgenerate
endmodule


module aud_sys #(parameter ES_PRESENT = 1, parameter CTRL = 0) ();
    localparam real PER = 39.6826;                    // période de l'horloge du bus : 25,2 MHz
    localparam NW = 1400;                             // mots du flux continu (section C)
    reg clk = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #18.5185 clk27 = ~clk27;
    wire halted, hp_bck, hp_ws, hp_din, hp_pa, c_bclk, c_ws, c_din, c_pa;
    aud_wires #(.ES_PRESENT(ES_PRESENT), .ROM("build/aud_prog.hex"), .SAFE(CTRL ? 16'h0011 : 16'h0091)) w (
        .clk(clk), .rst_n(rst_n), .clk27(clk27), .halted(halted),
        .hp_bck(hp_bck), .hp_ws(hp_ws), .hp_din(hp_din), .hp_pa(hp_pa),
        .cpu_i2s_bclk(c_bclk), .cpu_i2s_ws(c_ws), .cpu_i2s_din(c_din), .cpu_pa_en(c_pa));
    es_i2s_rx rx (.bclk(hp_bck), .ws(hp_ws), .din(hp_din), .pa_en(hp_pa));

    function [15:0] ram; input [15:0] a; ram = w.dut.u_ram.mem[a]; endfunction
    function [15:0] s16; input [7:0] u; s16 = {~u[7], u[6:0], 8'h00}; endfunction   // 8 bits non signé -> 16 bits signé (volume 0)
    integer err = 0, i, k, fB, fC, fE, bad_gap, nz;
    real dt;
    task chk(input [15:0] a, input [15:0] exp, input [8*44-1:0] what);
        if (ram(a) !== exp) begin err = err + 1; $display("  ERREUR %0s (0x%h) : %h, attendu %h", what, a, ram(a), exp); end
        else $display("  %0s = %h", what, ram(a));
    endtask

    // les 4 broches du son de la CARTE CPU ne bougent jamais (REMOTE_MASK[7] = 1 : plus de FIFO ni d'I2S là-bas)
    integer cpu_pin_moves = 0;
    always @(c_bclk or c_ws or c_din or c_pa) if ($time > 0) cpu_pin_moves = cpu_pin_moves + 1;

    // BCLK : 25 cycles haut, 25 bas, TOUJOURS (le trafic du pont ne doit jamais le perturber)
    integer cyc = 0, last_rise = -1, bclk_bad = 0, nrise = 0;
    reg prev_b = 0;
    always @(posedge clk) begin
        cyc = cyc + 1;
        if (hp_bck === 1'b1 && !prev_b) begin
            if (last_rise >= 0) begin nrise = nrise + 1; if (cyc - last_rise != 50) bclk_bad = bclk_bad + 1; end
            last_rise = cyc;
        end
        prev_b = (hp_bck === 1'b1);
    end

    initial begin
        #250;                                         // pendant le reset : l'ampli est eteint (PA_EN = 0), comme sur la carte CPU
        if (ES_PRESENT && hp_pa !== 1'b0) begin err = err + 1; $display("  ERREUR : pa_en n'est pas a 0 pendant le reset"); end
        #50 rst_n = 1;
    end
    initial begin
        wait (halted);
        #20_000;
        $display("tb_aud_sys%0s : HALT au bout de %0d us", ES_PRESENT ? "" : "_absent", $time / 1000);
        if (CTRL) begin
            chk(16'h0F81, 16'hFFFF, "AUD_CTRL sans REMOTE_SAFE = FFFF");
            chk(16'h0F83, 16'hFFFF, "AUD_STAT sans REMOTE_SAFE = FFFF");
            if (err == 0) $display("OK tb_aud_sys_nosafe : controle negatif, sans le bit du son de REMOTE_SAFE les lectures rendent bien FFFF");
            else          $display("ECHEC tb_aud_sys_nosafe : %0d erreur(s)", err);
            $finish;
        end
        chk(16'h0F80, ES_PRESENT ? 16'h0001 : 16'h0000, "LINK_STAT");
        chk(16'h0F81, 16'h0000, "AUD_CTRL apres vider");
        chk(16'h0F82, ES_PRESENT ? 16'h0012 : 16'h0000, "AUD_CTRL = 12 (AMP + volume 1)");
        chk(16'h0F83, ES_PRESENT ? 16'h0010 : 16'h0000, "AUD_STAT : 16 mots");
        chk(16'h0F84, ES_PRESENT ? 16'h4400 : 16'h0000, "AUD_STAT : pleine + debordement");
        chk(16'h0F85, ES_PRESENT ? 16'h0400 : 16'h0000, "AUD_STAT relu : drapeau efface");
        chk(16'h0F86, 16'h0000, "AUD_STAT apres vider");
        chk(16'h0F87, ES_PRESENT ? 16'h0012 : 16'h0000, "AUD_CTRL apres 0x92 : bit 7 non memorise");
        chk(16'h0F88, 16'h0000, "AUD_DATA se lit 0");
        chk(16'h0F89, ES_PRESENT ? 16'h8000 : 16'h0000, "sous-debit apres FIFO vide");
        chk(16'h0F8A, 16'h0000, "AUD_STAT apres vider");
        chk(16'h0F8D, 16'h0000, "flux continu : lectures avec sous-debit");
        chk(16'h0F8E, 16'h0000, "flux continu : lectures avec debordement");
        chk(16'h0F8C, 16'hD0E6, "fin du programme");
        if (cpu_pin_moves != 0) begin err = err + 1; $display("  ERREUR : les broches du son de la carte CPU ont bouge %0d fois (elles doivent rester a 0)", cpu_pin_moves); end
        else $display("  broches du son de la carte CPU : toujours a 0");
        if (ES_PRESENT) begin
            $display("  I2S de la carte E/S : %0d trames, %0d fronts BCLK, trames de longueur anormale : %0d, voie droite != gauche : %0d",
                     rx.nframes, nrise, rx.bad_len, rx.mism);
            if (rx.bad_len != 0 || rx.mism != 0) err = err + 1;
            if (bclk_bad != 0) begin err = err + 1; $display("  ERREUR : %0d periodes de BCLK != 50 cycles", bclk_bad); end
            else $display("  BCLK : periode de 50 cycles sur les %0d periodes, trafic du pont compris", nrise);
            // ---- B : 64 mots = echantillons 0x40 .. 0xBF ----
            fB = -1;
            for (i = 0; i < rx.nframes && fB < 0; i = i + 1) if (rx.smp[i] !== 16'h0000) fB = i;
            if (fB < 0) begin err = err + 1; $display("  ERREUR : aucun echantillon joue"); fB = 0; end
            nz = 0;
            for (i = 0; i < 128; i = i + 1) if (rx.smp[fB + i] !== s16(8'h40 + i)) begin
                nz = nz + 1; if (nz <= 5) $display("  ERREUR B : trame %0d = %h, attendu %h", i, rx.smp[fB + i], s16(8'h40 + i));
            end
            if (nz == 0) $display("  B : les 128 echantillons 0x40 .. 0xBF sont justes, de la trame %0d a %0d", fB, fB + 127);
            else err = err + 1;
            // ---- C : 1 400 mots = 2 800 echantillons : octet haut puis octet bas du compteur ----
            fC = -1;
            for (i = fB + 128; i < rx.nframes && fC < 0; i = i + 1) if (rx.smp[i] !== 16'h0000) fC = i;
            if (fC < 0) begin err = err + 1; $display("  ERREUR : le flux continu n'a rien joue"); fC = fB + 128; end
            nz = 0;
            for (i = 0; i < NW; i = i + 1) begin
                if (rx.smp[fC + 2*i]     !== s16(i >> 8))   begin nz = nz + 1; if (nz <= 5) $display("  ERREUR C : mot %0d, octet haut = %h, attendu %h", i, rx.smp[fC + 2*i], s16(i >> 8)); end
                if (rx.smp[fC + 2*i + 1] !== s16(i & 8'hFF)) begin nz = nz + 1; if (nz <= 5) $display("  ERREUR C : mot %0d, octet bas = %h, attendu %h", i, rx.smp[fC + 2*i + 1], s16(i & 8'hFF)); end
            end
            if (nz == 0) $display("  C : les %0d echantillons du flux continu sont justes et dans l'ordre (trames %0d a %0d)", 2*NW, fC, fC + 2*NW - 1);
            else err = err + 1;
            // silence apres la fin du flux
            fE = fC + 2*NW; nz = 0;
            for (i = fE + 2; i < rx.nframes; i = i + 1) if (rx.smp[i] !== 16'h0000) nz = nz + 1;
            if (nz != 0) begin err = err + 1; $display("  ERREUR : %0d echantillons non nuls apres la fin du flux", nz); end
            // ---- cadence : 1 600 cycles EXACTEMENT entre deux trames, sur TOUT l'enregistrement ----
            bad_gap = 0;
            for (i = 1; i < rx.nframes; i = i + 1) begin
                dt = rx.t_fr[i] - rx.t_fr[i-1];
                if (dt < 1600*PER - 5 || dt > 1600*PER + 5) begin bad_gap = bad_gap + 1; if (bad_gap <= 5) $display("  ERREUR : trame %0d espacee de %0.1f ns (attendu %0.1f)", i, dt, 1600*PER); end
            end
            if (bad_gap == 0) $display("  cadence : %0d trames espacees de 1 600 cycles exactement (15 750 Hz), aucun trou", rx.nframes - 1);
            else err = err + 1;
            // ---- pa_en : eteint pendant le reset, allume pendant B et C (le programme ecrit AMP des la partie A), eteint a la fin ----
            if (rx.pa[fB + 64] !== 1'b1)  begin err = err + 1; $display("  ERREUR : pa_en eteint pendant la lecture B"); end
            if (rx.pa[fC + NW] !== 1'b1)  begin err = err + 1; $display("  ERREUR : pa_en eteint pendant le flux continu"); end
            if (rx.pa[rx.nframes - 1] !== 1'b0) begin err = err + 1; $display("  ERREUR : pa_en encore allume a la fin"); end
            else $display("  pa_en : eteint pendant le reset, allume pendant la lecture et le flux, eteint a la fin");
        end else begin
            if (rx.nframes != 0) begin err = err + 1; $display("  ERREUR : trames I2S sans carte E/S"); end
        end
        if (err == 0) $display("OK tb_aud_sys%0s", ES_PRESENT ? "" : "_absent");
        else          $display("ECHEC tb_aud_sys%0s : %0d erreur(s)", ES_PRESENT ? "" : "_absent", err);
        $finish;
    end
    initial begin
        #(CTRL ? 60_000_000 : 900_000_000);
        if (CTRL) begin
            // le programme est bloque (une FIFO « vide » qui ne l'est jamais) : on lit les resultats deja ecrits
            $display("tb_aud_sys_nosafe : le programme est bloque (pas de HALT), comme prevu");
            if (halted) begin err = err + 1; $display("  ERREUR : le programme a fini alors que les lectures rendent FFFF"); end
            chk(16'h0F81, 16'hFFFF, "AUD_CTRL sans REMOTE_SAFE = FFFF");
            chk(16'h0F83, 16'hFFFF, "AUD_STAT sans REMOTE_SAFE = FFFF");
            if (err == 0) $display("OK tb_aud_sys_nosafe : controle negatif, sans le bit du son de REMOTE_SAFE les lectures rendent bien FFFF et le programme se bloque");
            else          $display("ECHEC tb_aud_sys_nosafe : %0d erreur(s)", err);
        end else $display("ECHEC tb_aud_sys%0s : pas de HALT", ES_PRESENT ? "" : "_absent");
        $finish;
    end
endmodule
module tb_aud_sys;        aud_sys #(1) s (); endmodule
module tb_aud_sys_absent; aud_sys #(0) s (); endmodule
module tb_aud_sys_nosafe; aud_sys #(0, 1) s (); endmodule
