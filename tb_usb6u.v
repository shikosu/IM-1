// =============================================================================
//  IM-1 — bancs de test de la couche « clé USB » (rapport 15, étape 6), au niveau de l'hôte USB seul
// =============================================================================
//  Un hôte im1es_uhost (le même que dans la carte E/S) est relié à une clé simulée (fake_keyboard KIND 1 : BOT + SCSI,
//  tb_system_ref.v). Le banc commande lui-même les lectures (cmd_go / cmd_lba) et contrôle le contenu du tampon de secteur.
//    SCEN 0  clé normale, paquets bulk de 64 : initialisation, capacité, lectures des secteurs 0, 7, 999
//    SCEN 1  paquets bulk de 8 octets (le CBW part en 4 morceaux, les données en 64 paquets)
//    SCEN 2  paquets bulk de 16 octets, 3 NAK avant chaque phase, 2 TEST UNIT READY « pas prête »
//    SCEN 3  ACK perdu sur les données (doublon) et NAK sur un OUT
//    SCEN 4  READ(10) qui finit en CSW d'état 1 (après les données) : code 5 + sense key 3, la clé reste prête
//    SCEN 5  STALL sur les données : erreur grave, la clé est ré-énumérée puis relue
//    SCEN 6  CSW avec une mauvaise signature : erreur grave (code 4), ré-énumération
//    SCEN 7  blocs de 2048 octets : refusée (la clé n'est jamais « prête »)
//    SCEN 8  clé débranchée en pleine lecture : plus prête, rebranchée : relue
//  Compiler : iverilog -g2005 -DIM1_SIM -s tb_usb6u_sN -o build/tb_usb6u_sN tb_usb6u.v tb_system_ref.v im1_ref.v es/usb_host_es.v
// =============================================================================
`timescale 1ns/1ps
module tb_usb6u #(parameter SCEN = 0, parameter BM = 64, parameter NSEC = 1000) ();
    reg clk = 0; always #10.41667 clk = ~clk;
    reg rst_n = 0;
    wire dp, dm, dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;
    assign (weak0, highz1) dp = 1'b0;
    assign (weak0, highz1) dm = 1'b0;
    fake_keyboard #(.BIT(83.3333), .FS(1), .KIND(1), .MPS(64), .BMPS(BM), .NSEC(NSEC)) dev (.dp(dp), .dm(dm));
    wire w_k, w_d, o_k, o_d, b_k, b_d;
    im1es_uarb u_arb_k (.clk(clk), .rst_n(rst_n), .want1(w_k), .want2(1'b0), .own1(o_k), .own2(), .busy1(b_k), .busy2());
    im1es_uarb u_arb_d (.clk(clk), .rst_n(rst_n), .want1(w_d), .want2(1'b0), .own1(o_d), .own2(), .busy1(b_d), .busy2());
    reg cmd_go = 0; reg [31:0] cmd_lba = 0;
    wire present, ready, busy, done; wire [7:0] code, sense; wire [31:0] size;
    wire bwe; wire [7:0] bwi; wire [15:0] bwd; wire [15:0] dbg;
    wire [3:0] step; wire [1:0] dtype;
    im1es_uhost #(.MS_TICKS(1200), .POLL_MS(2), .BOT_TO_MS(400), .BOT_RETRY_MS(5)) h (
        .clk(clk), .rst_n(rst_n), .dp_i(dp), .dm_i(dm), .dp_o(dp_o), .dm_o(dm_o), .oe(oe),
        .want_kbd(w_k), .want_dsk(w_d), .own_kbd(o_k), .own_dsk(o_d), .busy_kbd(b_k), .busy_dsk(b_d),
        .ev_data(), .ev_tgl(), .ev_ack_tgl(1'b0), .step(step), .dtype(dtype), .fs(), .enumerated(), .connected(), .err_seen(), .line_idle(),
        .cmd_go(cmd_go & o_d), .cmd_lba(cmd_lba), .cmd_wr(1'b0), .txr_idx(), .txr_q(16'd0),
        .dsk_present(present), .dsk_ready(ready), .dsk_busy(busy), .dsk_done(done), .dsk_code(code), .dsk_sense(sense), .dsk_size(size),
        .bw_we(bwe), .bw_idx(bwi), .bw_data(bwd), .dsk_dbg(dbg));
    reg [15:0] sb [0:255];
    always @(posedge clk) if (bwe) sb[bwi] <= bwd;
    integer err = 0, i, t;
    reg got_done;
    task chkn(input integer got, input integer exp, input [8*50-1:0] what);
        if (got !== exp) begin err = err + 1; $display("  ERREUR %0s : %0d, attendu %0d", what, got, exp); end
        else $display("  %0s = %0d", what, got);
    endtask
    // attendre « prête » (au plus tmax tranches de 100 µs)
    task wait_ready(input integer tmax);
        begin t = 0; while (!ready && t < tmax) begin #100_000; t = t + 1; end
              if (!ready) begin err = err + 1; $display("  ERREUR : la cle n'est pas prete au bout de %0d us", tmax*100); end end
    endtask
    // lancer une lecture ; attend « done » (impulsion) ou la perte de « prête » ; renvoie dans got_done
    task rd(input [31:0] L);
        begin
            @(posedge clk); cmd_lba = L; cmd_go = 1; @(posedge clk); cmd_go = 0;
            t = 0; got_done = 0;
            while (!got_done && ready && t < 30_000_000) begin @(posedge clk); t = t + 1; if (done) got_done = 1; end
            $display("  [%0t] lecture du secteur %0d : done=%b prete=%b code=%h sense=%h", $time, L, got_done, ready, code, sense);
        end
    endtask
    task chk_sec(input [31:0] L);
        integer ok; reg [7:0] hi, lo;
        begin
            ok = 1;
            for (i = 0; i < 256; i = i + 1) begin
                hi = dev.secbyte(L, 2*i); lo = dev.secbyte(L, 2*i+1);
                if (sb[i] !== {hi, lo}) begin if (ok) $display("  ERREUR mot %0d : %h attendu %h", i, sb[i], {hi,lo}); ok = 0; end
            end
            if (!ok) err = err + 1; else $display("  secteur %0d : contenu exact", L);
        end
    endtask
    task clr; begin for (i = 0; i < 256; i = i + 1) sb[i] = 16'hDEAD; end endtask
    task rd_ok(input [31:0] L);
        begin clr; rd(L); chkn(got_done, 1, "fin de commande"); chkn(code, 0, "code d'erreur"); chk_sec(L); end
    endtask
    initial begin
        #200 rst_n = 1;
        case (SCEN)
        0, 1: begin
            wait_ready(4000);
            chkn(size, NSEC, "taille (secteurs)");
            chkn(dev.n_tur, 1, "TEST UNIT READY envoyes");
            rd_ok(0); rd_ok(7); rd_ok(NSEC-1);
            rd_ok(0);
            chkn(dev.n_read, 4, "READ(10) recus");
            chkn(dev.n_bad_cbw, 0, "CBW invalides");
            chkn(dev.n_out_dup, 0, "doublons OUT");
        end
        2: begin
            dev.nrdy_left = 2; dev.nak_per_cmd = 3;
            wait_ready(8000);
            chkn(size, NSEC, "taille (secteurs)");
            chkn(dev.n_tur, 3, "TEST UNIT READY (2 pas prete + 1)");
            chkn(dev.n_sense, 2, "REQUEST SENSE");
            rd_ok(3); rd_ok(500);
        end
        3: begin
            wait_ready(4000);
            dev.inj_lose_ack_bulk = 1; rd_ok(11);
            chkn(dev.n_lost_ack, 1, "ACK perdus (doublon recu)");
            dev.inj_nak_out_once = 1; rd_ok(12);
        end
        4: begin
            wait_ready(4000);
            dev.inj_csw_fail = 1; clr; rd(5);
            chkn(got_done, 1, "fin de commande");
            chkn(code, 5, "code : commande SCSI echouee");
            chkn(sense, 3, "sense key (erreur de support)");
            chkn(ready, 1, "toujours prete");
            rd_ok(6);
        end
        5: begin
            wait_ready(4000);
            dev.stall_lba = 9; clr; rd(9);
            chkn(got_done, 0, "pas de fin normale");
            chkn(ready, 0, "plus prete (re-enumeration)");
            chkn(code, 3, "code : STALL");
            #1_000;
            wait_ready(20000);
            chkn(size, NSEC, "taille apres re-enumeration");
            rd_ok(9);
        end
        6: begin
            wait_ready(4000);
            dev.inj_bad_csw = 1; clr; rd(2);
            chkn(got_done, 0, "pas de fin normale");
            chkn(ready, 0, "plus prete");
            chkn(code, 4, "code : CSW invalide");
            #1_000;
            wait_ready(20000);
            rd_ok(2);
        end
        7: begin
            dev.bad_blk = 2048;
            #20_000_000;
            chkn(ready, 0, "jamais prete (blocs de 2048 octets)");
            chkn(present, 1, "presente");
            chkn(code, 7, "code : taille de bloc");
        end
        8: begin
            wait_ready(4000);
            clr; @(posedge clk); cmd_lba = 1; cmd_go = 1; @(posedge clk); cmd_go = 0;
            #150_000;
            dev.connected = 0;
            t = 0; while (ready && t < 400) begin #100_000; t = t + 1; end
            chkn(ready, 0, "plus prete (cle debranchee)");
            #1_000_000;
            dev.connected = 1;
            wait_ready(20000);
            rd_ok(1);
        end
        endcase
        if (err == 0) $display("OK tb_usb6u (scenario %0d)", SCEN); else $display("ECHEC tb_usb6u (scenario %0d) : %0d erreur(s)", SCEN, err);
        $finish;
    end
    initial begin #800_000_000; $display("ECHEC tb_usb6u (scenario %0d) : delai depasse", SCEN); $finish; end
endmodule
