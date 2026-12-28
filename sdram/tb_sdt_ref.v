// =============================================================================
//  tb_sdt_ref.v : banc de l'auto-test (sdt_selftest) branché sur le contrôleur et le modèle de la puce
// =============================================================================
//  Lit les lignes de 67 caractères que l'auto-test envoie sur l'UART, exactement comme un terminal sur le Mac,
//  et les compare à ce qu'on doit trouver.
//
//  Variantes (-D) :
//    (rien)     auto-test + contrôleur + modèle, 2 passages complets sur 1024 mots
//    TB_TOP     sommet sdt_top complet (PLL et CLKDIV remplacés par sim_stubs.v), 1 passage sur 256 mots
//    TB_FAULT   le modèle de la puce inverse des bits à une adresse : l'auto-test doit les trouver,
//               avec la bonne adresse, la bonne valeur attendue et la bonne valeur lue
//    TB_MODELE_ANCIEN   le modèle d'avant le 22/12/2026 (FICHE = 0, TENUE = 0 : donnée un cycle plus tard, bus en
//               l'air) ; la calibration y choisit rd_extra = 0. Avec le modèle corrigé (défaut), elle choisit 1,
//               comme la carte (README, « Résultats sur la carte » : masque 0007, choix 1).
// =============================================================================
`timescale 1ns/1ps
module tb_sdt_ref;
`ifdef TB_TOP
    localparam integer ADDR_BITS = 8;
    localparam integer N_PASS    = 1;
`else
    localparam integer ADDR_BITS = 10;
    localparam integer N_PASS    = 2;
`endif
    localparam integer RET_CYC = 25_200;           // 1 ms de « rétention » en simulation
    localparam real    BIT_NS  = 219 * (1.0e9 / 25_200_000);   // 219 cycles de 25,2 MHz par bit

    // ---------------- Modèle de la puce ----------------
    wire        s_clk, s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n;
    wire [10:0] s_addr;
    wire [1:0]  s_ba;
    wire [3:0]  s_dqm;
    wire [31:0] dq;
`ifdef TB_FAULT
    localparam integer F_EN = 1;
`else
    localparam integer F_EN = 0;
`endif
`ifdef TB_MODELE_ANCIEN
    localparam integer M_FICHE = 0, M_TENUE = 0;
`else
    localparam integer M_FICHE = 1, M_TENUE = 1;
`endif
    localparam integer D_ATTENDU = (M_FICHE != 0) ? 1 : 0;   // rd_extra que la calibration doit choisir
    em638325_model #(.FAULT_EN(F_EN), .FAULT_IDX(21'h080052), .FAULT_MASK(32'h0001_0001),
                     .FICHE(M_FICHE), .TENUE(M_TENUE)) model (
        .clk(s_clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n),
        .dqm(s_dqm), .ba(s_ba), .a(s_addr), .dq(dq)
    );

    wire        uart_tx;
    wire [5:0]  led_n;

`ifdef TB_TOP
    reg clk27 = 0, s1 = 1;
    always #(1000.0 / 27.0 / 2.0) clk27 = ~clk27;
    initial #200000 s1 = 0;                                    // S1 relâché après 200 us
    sdt_top #(.ADDR_BITS(ADDR_BITS), .RET_CYC(RET_CYC)) top (
        .clk27(clk27), .s1(s1), .led_n(led_n), .uart_tx(uart_tx),
        .O_sdram_clk(s_clk), .O_sdram_cke(s_cke), .O_sdram_cs_n(s_cs_n), .O_sdram_cas_n(s_cas_n),
        .O_sdram_ras_n(s_ras_n), .O_sdram_wen_n(s_we_n), .O_sdram_addr(s_addr), .O_sdram_ba(s_ba),
        .O_sdram_dqm(s_dqm), .IO_sdram_dq(dq)
    );
`else
    reg clk = 0, rst_n = 0;
    always #(1.0e9 / 25_200_000 / 2.0) clk = ~clk;
    initial begin #400 rst_n = 1; end

    wire        req, req_we, busy, init_done, sd_dq_oe;
    wire [21:0] req_addr;
    wire [15:0] req_wdata, rdata;
    wire [1:0]  rd_extra;
    wire [5:0]  leds;
    wire [31:0] sd_dq_o;
    im1r_sdram u_sdram (
        .clk(clk), .rst_n(rst_n),
        .req(req), .req_we(req_we), .req_addr(req_addr), .req_wdata(req_wdata),
        .busy(busy), .rdata(rdata), .init_done(init_done), .rd_extra(rd_extra),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm),
        .sd_dq_i(dq), .sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe)
    );
    assign dq    = sd_dq_oe ? sd_dq_o : 32'bz;
    assign s_clk = ~clk;
    sdt_selftest #(.ADDR_BITS(ADDR_BITS), .RET_CYC(RET_CYC)) test (
        .clk(clk), .rst_n(rst_n),
        .req(req), .req_we(req_we), .req_addr(req_addr), .req_wdata(req_wdata),
        .busy(busy), .rdata(rdata), .init_done(init_done), .rd_extra(rd_extra),
        .leds(leds), .uart_tx(uart_tx)
    );
    assign led_n = ~leds;
`endif

    // ---------------- Récepteur UART (8N1) ----------------
    reg [7:0] line [0:127];
    integer   ll;
    integer   nlines, errs;
    reg [7:0] b;
    integer   k;
    initial begin ll = 0; nlines = 0; errs = 0; end

    // valeur hexadécimale de n caractères à partir de la position p de la ligne en cours (copie `cur`)
    reg [7:0] cur [0:127];
    function [31:0] hexn; input integer p; input integer n;
        integer i; reg [7:0] c; reg [31:0] v;
        begin
            v = 0;
            for (i = 0; i < n; i = i + 1) begin
                c = cur[p + i];
                v = (v << 4) | ((c >= "A") ? (c - "A" + 10) : (c - "0"));
            end
            hexn = v;
        end
    endfunction

    task fail; input [8*70-1:0] msg; begin errs = errs + 1; $display("ECHEC ligne %0d : %0s", nlines, msg); end endtask

    // etat des attentes
    reg [7:0] lab0, lab1;
    integer exp_pass, exp_sweep, rmin, rmax, wmin, wmax, e_cnt, a_addr, x_val, g_val, dsel, p_val;
    reg       first_err_seen;
    integer   first_err_line;

    task check_line;
        integer i;
        begin
            for (i = 0; i < 67; i = i + 1) cur[i] = line[i];
            nlines = nlines + 1;
            $display("  %0s", {cur[0],cur[1],cur[2],cur[3],cur[4],cur[5],cur[6],cur[7],cur[8],cur[9],cur[10],cur[11],cur[12],cur[13],cur[14],cur[15],cur[16],cur[17],cur[18],cur[19],cur[20],cur[21],cur[22],cur[23],cur[24],cur[25],cur[26],cur[27],cur[28],cur[29],cur[30],cur[31],cur[32],cur[33],cur[34],cur[35],cur[36],cur[37],cur[38],cur[39],cur[40],cur[41],cur[42],cur[43],cur[44],cur[45],cur[46],cur[47],cur[48],cur[49],cur[50],cur[51],cur[52],cur[53],cur[54],cur[55],cur[56],cur[57],cur[58],cur[59],cur[60],cur[61],cur[62],cur[63],cur[64]});
            if (ll != 67)                      fail("longueur de ligne != 67");
            if ({cur[0],cur[1],cur[2],cur[3],cur[4],cur[5]} != "SDRAM ") fail("debut de ligne");
            if (cur[65] != 8'h0D || cur[66] != 8'h0A) fail("fin de ligne CR LF");
            lab0 = cur[6]; lab1 = cur[7];
            p_val = hexn(11, 4);  e_cnt = hexn(18, 4);  a_addr = hexn(25, 6);
            x_val = hexn(34, 4);  g_val = hexn(41, 4);
            rmin = hexn(48, 2); rmax = hexn(51, 2); wmin = hexn(56, 2); wmax = hexn(59, 2); dsel = hexn(64, 1);
            if (nlines == 1) begin
                // ---- ligne de calibration ----
                if (!(lab0 == "C" && lab1 == "A")) fail("la 1re ligne doit etre CA");
                $display("      calibration : masque %04h, rd_extra choisi %0d", p_val, dsel);
                if (p_val[0] !== 1'b1) fail("calibration : rd_extra = 0 devrait marcher dans le modele");
                if (dsel !== D_ATTENDU) begin
                    fail("calibration : rd_extra choisi inattendu dans le modele");
                    $display("      attendu %0d (FICHE = %0d)", D_ATTENDU, M_FICHE);
                end
            end else begin
                exp_sweep = (nlines - 2) % 6;
                case (exp_sweep)
                    0: begin if (!(lab0 == "F" && lab1 == "1")) fail("etiquette attendue F1"); end
                    1: begin if (!(lab0 == "V" && lab1 == "1")) fail("etiquette attendue V1"); end
                    2: begin if (!(lab0 == "F" && lab1 == "2")) fail("etiquette attendue F2"); end
                    3: begin if (!(lab0 == "V" && lab1 == "2")) fail("etiquette attendue V2"); end
                    4: begin if (!(lab0 == "F" && lab1 == "3")) fail("etiquette attendue F3"); end
                    5: begin if (!(lab0 == "V" && lab1 == "3")) fail("etiquette attendue V3"); end
                endcase
`ifdef TB_FAULT
                // la faute est visible à partir de V1 (balayage 1) : 2 erreurs par balayage de vérification ; la 1re est conservée
                if (nlines == 2) begin if (e_cnt != 0) fail("F1 : aucune erreur attendue avant la 1re relecture"); end
                else begin
                    if (e_cnt == 0) fail("la faute injectee n'a pas ete vue");
                    if (a_addr != 22'h0002A4) fail("adresse de la 1re erreur");
                    if (g_val != (x_val ^ 16'h0001)) fail("valeur lue != valeur attendue ^ 0001");
                    if (!first_err_seen) begin first_err_seen = 1; first_err_line = nlines; end
                end
`else
                if (e_cnt != 0) fail("erreur signalee alors qu'il n'y en a pas");
                if (p_val != (nlines - 2) / 6 + ((exp_sweep == 5) ? 1 : 0)) fail("compteur de passages P");
`endif
                if (exp_sweep == 1 || exp_sweep == 3 || exp_sweep == 5) begin
                    if (rmin < 5 || rmax > 24 || rmin > rmax) fail("latence de lecture R hors de 5..24");
                end
                if (exp_sweep >= 1) if (wmin < 4 || wmax > 24 || wmin > wmax) fail("latence d'ecriture W hors de 4..24");
                if (dsel !== D_ATTENDU) fail("D : rd_extra devrait rester celui de la calibration");
            end
        end
    endtask

    initial begin first_err_seen = 0; first_err_line = 0; end

    // détecte le bit de start puis lit 8 bits au milieu de chaque bit
    always @(negedge uart_tx) begin : rx
        #(BIT_NS * 1.5);
        for (k = 0; k < 8; k = k + 1) begin b[k] = uart_tx; if (k != 7) #(BIT_NS); end
        #(BIT_NS);                                         // fin du dernier bit de données : on est au milieu du bit de stop
        if (ll < 128) line[ll] = b;
        ll = ll + 1;
        if (b == 8'h0A) begin
            check_line;
            ll = 0;
            if (nlines == 1 + 6 * N_PASS) finish_test;
        end
    end

    task finish_test;
        begin
            $display("modele : %0d ACTIVE, %0d READ, %0d WRITE, %0d REFRESH, %0d faute(s)",
                     model.n_act, model.n_read, model.n_write, model.n_ref, model.errors);
            if (model.errors != 0) errs = errs + 1;
`ifdef TB_TOP
            // leds : [0] init_done, [4] passage complet sans erreur, [5] calibration ok  (led_n est inverse)
            if (led_n[0] !== 1'b0) fail("LED 0 (init_done) eteinte");
            if (led_n[5] !== 1'b0) fail("LED 5 (calibration) eteinte");
            if (led_n[2] !== 1'b1) fail("LED 2 (erreur) allumee");
            if (led_n[4] !== 1'b0) fail("LED 4 (passage sans erreur) eteinte");
`endif
`ifdef TB_FAULT
            if (!first_err_seen) fail("aucune erreur vue");
            if (errs == 0) $display("OK   tb_sdt_fault : la faute du modele (bit 0 et 16 du mot 0x2A4/0x2A5) est trouvee a l'adresse 0002A4, valeur attendue et lue correctes");
`else
  `ifdef TB_TOP
            if (errs == 0) $display("OK   tb_sdt_top : sommet sdt_top (PLL, reset, bus bidirectionnel, horloge inversee) : calibration, %0d passage(s) complet(s), UART et LEDs corrects", N_PASS);
  `else
            if (errs == 0) $display("OK   tb_sdt_ref : auto-test sur %0d mots : calibration, %0d passages (F1 V1 F2 V2 F3 V3, retention 1 ms), aucune erreur, lignes UART correctes", 1 << ADDR_BITS, N_PASS);
  `endif
`endif
            if (errs != 0) $display("ECHEC tb_sdt_ref : %0d erreur(s)", errs);
            $finish;
        end
    endtask

    initial begin
        #(2.0e9);
        $display("ECHEC tb_sdt_ref : temps maximal depasse (%0d lignes recues)", nlines);
        $finish;
    end
endmodule
