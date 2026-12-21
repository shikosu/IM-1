// =============================================================================
//  IM-1 — bancs de test de l'ÉCRITURE sur la clé (rapport 15, étape 8), au niveau de l'hôte USB seul
// =============================================================================
//  Comme tb_usb6u : un hôte im1es_uhost (celui de la carte E/S) face à une clé simulée (fake_keyboard KIND 1, tb_system_ref.v) dont les
//  secteurs sont dans une IMAGE (build/usb8u.img, fabriquée par outils/mk_usb8u.py : motif connu, ouverte en lecture/écriture).
//  Le banc joue le rôle du cœur de la carte E/S : il tient le tampon d'émission (256 mots, lecture synchrone comme sur la carte),
//  commande les écritures (cmd_wr = 1) et contrôle (a) ce que la clé a écrit dans l'image (b) que les secteurs voisins n'ont pas bougé
//  en relisant par READ(10).
//    SCEN 0  paquets bulk de 64 : écrit les secteurs 5, 0 et 999 ; relecture
//    SCEN 1  paquets bulk de 8 octets (64 paquets de données par secteur)
//    SCEN 2  paquets bulk de 16, 3 NAK avant chaque phase IN, 2 TEST UNIT READY « pas prête »
//    SCEN 3  NAK sur 3 paquets de données OUT, puis ACK perdu (doublon côté clé)
//    SCEN 4  clé protégée en écriture (CSW d'état 1, sense key 7) : code 5, rien d'écrit, la clé reste prête, l'écriture suivante marche
//    SCEN 5  STALL sur un paquet de données : erreur grave (code 3), ré-énumération, écriture ensuite
//    SCEN 6  erreur de support sur un secteur (sense key 3) : code 5, l'écriture suivante marche
//    SCEN 7  clé débranchée en pleine écriture : plus prête, rebranchée : le secteur peut être réécrit
//    SCEN 8  ACK perdu sur le dernier paquet de données puis sur le 3e (lancé avec des paquets de 32 octets) : un seul WRITE, aucune donnée perdue
//    SCEN 9  clé débranchée en pleine écriture puis rebranchée : aucune écriture n'est rejouée toute seule
//    SCEN 10 NAK sans fin sur les données : délai de commande dépassé (code 9), ré-énumération, écriture ensuite
//  Compiler : iverilog -g2005 -DIM1_SIM -s tb_usb8u -Ptb_usb8u.SCEN=N -Ptb_usb8u.BM=64 -o build/tb_usb8u_sN tb_usb8u.v tb_system_ref.v im1_ref.v es/usb_host_es.v
// =============================================================================
`timescale 1ns/1ps
module tb_usb8u #(parameter SCEN = 0, parameter BM = 64, parameter NSEC = 1000) ();
    reg clk = 0; always #10.41667 clk = ~clk;
    reg rst_n = 0;
    wire dp, dm, dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;
    assign (weak0, highz1) dp = 1'b0;
    assign (weak0, highz1) dm = 1'b0;
    fake_keyboard #(.BIT(83.3333), .FS(1), .KIND(1), .MPS(64), .BMPS(BM), .NSEC(NSEC), .IMG("build/usb8u.img")) dev (.dp(dp), .dm(dm));
    wire w_k, w_d, o_k, o_d, b_k, b_d;
    im1es_uarb u_arb_k (.clk(clk), .rst_n(rst_n), .want1(w_k), .want2(1'b0), .own1(o_k), .own2(), .busy1(b_k), .busy2());
    im1es_uarb u_arb_d (.clk(clk), .rst_n(rst_n), .want1(w_d), .want2(1'b0), .own1(o_d), .own2(), .busy1(b_d), .busy2());
    reg cmd_go = 0, cmd_wr = 0; reg [31:0] cmd_lba = 0;
    wire present, ready, busy, done; wire [7:0] code, sense; wire [31:0] size;
    wire bwe; wire [7:0] bwi; wire [15:0] bwd; wire [15:0] dbg;
    wire [3:0] step; wire [1:0] dtype;
    wire [7:0] txi; reg [15:0] txq; reg [15:0] txb [0:255];
    always @(posedge clk) txq <= txb[txi];          // même latence que le tampon du cœur
    im1es_uhost #(.MS_TICKS(1200), .POLL_MS(2), .BOT_TO_MS(400), .BOT_RETRY_MS(5)) h (
        .clk(clk), .rst_n(rst_n), .dp_i(dp), .dm_i(dm), .dp_o(dp_o), .dm_o(dm_o), .oe(oe),
        .want_kbd(w_k), .want_dsk(w_d), .own_kbd(o_k), .own_dsk(o_d), .busy_kbd(b_k), .busy_dsk(b_d),
        .ev_data(), .ev_tgl(), .ev_ack_tgl(1'b0), .step(step), .dtype(dtype), .fs(), .enumerated(), .connected(), .err_seen(), .line_idle(),
        .cmd_go(cmd_go & o_d), .cmd_lba(cmd_lba), .cmd_wr(cmd_wr), .txr_idx(txi), .txr_q(txq),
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
    task wait_ready(input integer tmax);
        begin t = 0; while (!ready && t < tmax) begin #100_000; t = t + 1; end
              if (!ready) begin err = err + 1; $display("  ERREUR : la cle n'est pas prete au bout de %0d us", tmax*100); end end
    endtask
    // motif de l'écriture n° P : mot k du secteur = f(P, k) (aucun mot ne ressemble à l'image de départ)
    function [15:0] pat; input integer P; input integer k; pat = (k * 2503 + P * 7919 + 16'h1234) ^ (k << 9); endfunction
    function [15:0] orig; input [31:0] L; input integer k; orig = {dev.secbyte(L, 2*k), dev.secbyte(L, 2*k+1)}; endfunction
    task fill(input integer P); begin for (i = 0; i < 256; i = i + 1) txb[i] = pat(P, i); end endtask
    task cmd(input wr, input [31:0] L);
        begin
            @(posedge clk); cmd_wr = wr; cmd_lba = L; cmd_go = 1; @(posedge clk); cmd_go = 0;
            t = 0; got_done = 0;
            while (!got_done && ready && t < 40_000_000) begin @(posedge clk); t = t + 1; if (done) got_done = 1; end
            $display("  [%0t] %0s du secteur %0d : done=%b prete=%b code=%h sense=%h", $time, wr ? "ecriture" : "lecture", L, got_done, ready, code, sense);
        end
    endtask
    // lecture de contrôle : le secteur L doit valoir le motif P (P < 0 : le motif d'origine)
    task rd_chk(input [31:0] L, input integer P);
        integer ok;
        begin
            for (i = 0; i < 256; i = i + 1) sb[i] = 16'hDEAD;
            cmd(0, L);
            ok = got_done && (code == 0);
            for (i = 0; i < 256; i = i + 1) if (sb[i] !== ((P < 0) ? orig(L, i) : pat(P, i))) begin
                if (ok) $display("  ERREUR secteur %0d, mot %0d : %h attendu %h", L, i, sb[i], (P < 0) ? orig(L, i) : pat(P, i));
                ok = 0;
            end
            if (!ok) err = err + 1; else $display("  secteur %0d relu : contenu %0s", L, (P < 0) ? "d'origine" : "ecrit");
        end
    endtask
    task wr_ok(input [31:0] L, input integer P);
        begin fill(P); cmd(1, L); chkn(got_done, 1, "fin de commande"); chkn(code, 0, "code d'erreur"); rd_chk(L, P); end
    endtask
    initial begin
        #200 rst_n = 1;
        wait_ready(8000);
        chkn(size, NSEC, "taille (secteurs)");
        case (SCEN)
        0, 1: begin
            wr_ok(5, 1);
            chkn(dev.n_write, 1, "WRITE(10) recus");
            rd_chk(4, -1); rd_chk(6, -1);                   // les voisins n'ont pas bougé
            wr_ok(0, 2); wr_ok(NSEC-1, 3);
            rd_chk(5, 1);                                   // et le premier est toujours là
            wr_ok(5, 4);                                    // réécriture du même secteur
            chkn(dev.n_write, 4, "WRITE(10) recus (total)");
            chkn(dev.n_bad_cbw, 0, "CBW invalides");
            chkn(dev.n_out_dup, 0, "doublons OUT (CBW)");
            chkn(dev.n_wdup, 0, "doublons OUT (donnees)");
        end
        2: begin
            wr_ok(3, 5); wr_ok(500, 6);
            chkn(dev.n_write, 2, "WRITE(10) recus");
        end
        3: begin
            dev.nak_wr_left = 3; wr_ok(11, 7);
            dev.inj_drop_ack_wr = 1; wr_ok(12, 8);
            chkn(dev.n_wdup, 1, "doublon de donnees (ACK perdu)");
            chkn(dev.n_write, 2, "WRITE(10) recus (un seul par secteur)");
        end
        4: begin
            dev.inj_wp = 1; fill(9); cmd(1, 20);
            chkn(got_done, 1, "fin de commande");
            chkn(code, 5, "code : commande SCSI echouee");
            chkn(sense, 7, "sense key (protegee en ecriture)");
            chkn(ready, 1, "toujours prete");
            rd_chk(20, -1);                                 // rien n'a été écrit
            wr_ok(20, 10);
        end
        5: begin
            dev.inj_stall_wr = 1; fill(11); cmd(1, 30);
            chkn(got_done, 0, "pas de fin normale");
            chkn(ready, 0, "plus prete (re-enumeration)");
            chkn(code, 3, "code : STALL");
            #1_000;
            wait_ready(20000);
            wr_ok(30, 12);
        end
        6: begin
            dev.wfail_lba = 40; fill(13); cmd(1, 40);
            chkn(got_done, 1, "fin de commande");
            chkn(code, 5, "code : commande SCSI echouee");
            chkn(sense, 3, "sense key (erreur de support)");
            chkn(ready, 1, "toujours prete");
            wr_ok(40, 14);
        end
        7: begin
            fill(15); @(posedge clk); cmd_wr = 1; cmd_lba = 50; cmd_go = 1; @(posedge clk); cmd_go = 0;
            #150_000;
            dev.connected = 0;
            t = 0; while (ready && t < 400) begin #100_000; t = t + 1; end
            chkn(ready, 0, "plus prete (cle debranchee)");
            #1_000_000;
            dev.connected = 1;
            wait_ready(20000);
            wr_ok(50, 16);
        end
        8: begin  // ACK perdu sur le DERNIER paquet, puis sur le 3e : un seul WRITE, doublon acquitte
            dev.drop_off = 512 - BM; wr_ok(60, 20);
            chkn(dev.n_out_dup, 1, "doublon (dernier paquet)"); chkn(dev.n_write, 1, "WRITE recus");
            dev.drop_off = 2*BM; wr_ok(61, 21);
            chkn(dev.n_wdup, 1, "doublon (3e paquet)"); chkn(dev.n_write, 2, "WRITE recus");
            rd_chk(60, 20);
        end
        9: begin  // cle debranchee en pleine ecriture puis rebranchee : aucune ecriture n'est rejouee toute seule
            fill(15); @(posedge clk); cmd_wr = 1; cmd_lba = 50; cmd_go = 1; @(posedge clk); cmd_go = 0;
            #150_000 dev.connected = 0;
            t = 0; while (ready && t < 400) begin #100_000; t = t + 1; end
            #1_000_000; dev.connected = 1; wait_ready(20000);
            #20_000_000; chkn(dev.n_write, 0, "WRITE rejoues apres le rebranchement");
            rd_chk(50, -1);
            wr_ok(51, 16); chkn(dev.n_write, 1, "WRITE total");
        end
        10: begin // NAK sans fin sur les donnees : delai de commande (code 9), reprise, secteur intact
            dev.nak_wr_left = 100000000; fill(30); cmd(1, 80);
            chkn(got_done, 0, "pas de fin normale"); chkn(ready, 0, "plus prete"); chkn(code, 9, "code delai");
            dev.nak_wr_left = 0; wait_ready(20000); wr_ok(81, 31); rd_chk(80, -1);
        end
        endcase
        if (err == 0) $display("OK tb_usb8u (scenario %0d)", SCEN); else $display("ECHEC tb_usb8u (scenario %0d) : %0d erreur(s)", SCEN, err);
        $finish;
    end
    initial begin #1_500_000_000; $display("ECHEC tb_usb8u (scenario %0d) : delai depasse", SCEN); $finish; end
endmodule
