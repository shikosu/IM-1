// =============================================================================
//  sdram_model.v : modèle de simulation de la SDRAM EtronTech EM638325 (2M x 32, 4 banques)
// =============================================================================
//  NE SE SYNTHÉTISE PAS (banc d'essai uniquement). Écrit d'après la fiche EM638325 Rev 1.4 (octobre 2005) :
//  organisation 4 banques x 2048 lignes x 256 colonnes x 32 bits, commandes, séquence de mise en route,
//  registre de mode, délais du grade -7.
//
//  Ce que le modèle VÉRIFIE (chaque faute = un message « MODELE ERR » et errors++) :
//    - séquence d'initialisation : >= 200 us, PRECHARGE ALL avant tout, >= 2 rafraîchissements, MODE REGISTER SET,
//      et aucun ACTIVE/READ/WRITE avant la fin ;
//    - délais en nanosecondes : tRC, tRAS, tRCD, tRP, tRRD, tWR (cycles), tMRD (cycles) ;
//    - banque inactive avant ACTIVE, banque active avant READ/WRITE, ligne correcte, rafraîchissement
//      seulement quand toutes les banques sont fermées ;
//    - période d'horloge >= tCK min (10 ns à CL = 2, 6 ns à CL = 3) ;
//    - établissement / maintien des commandes autour du front d'horloge (tIS = 1,75 ns, tIH = 1 ns) ;
//    - RAFRAÎCHISSEMENT : dans toute fenêtre de 64 ms il faut au moins 4096 AUTO REFRESH ; sinon les données
//      sont déclarées perdues (toutes les lectures suivantes rendent X) ;
//    - octets d'écriture non masqués : jamais X ou Z.
//  Côté lecture, la donnée sort tAC (6 ns) après le front, reste jusqu'à tOH (2 ns) après le suivant, et est
//  X entre les deux : un contrôleur qui échantillonne au mauvais moment lit du X.
//  CORRIGÉ le 22/12/2026 (Irchystem, code en SDRAM faux sur la carte) : avec FICHE = 1 (défaut), la donnée d'un READ
//  pris au front 0 sort tAC après le front CL - 1 et reste jusqu'à tOH après le front CL, comme sur la fiche (c'est la
//  donnée « du front CL », que le contrôleur prend À ce front). FICHE = 0 : l'ancien modèle, un cycle plus tard (donnée
//  sortie tAC après le front CL), qui cachait la faute de la lecture de ligne de im1r_sdram.
//  TENUE = 1 (défaut) : le bus GARDE sa dernière valeur pilotée quand plus personne ne le pilote (capacité des fils,
//  comme sur la carte : les lectures simples de im1r_sdram, prises après la fenêtre, comptent dessus) ; pilote faible,
//  que la puce et le contrôleur écrasent. TENUE = 0 : bus en l'air (z).
//  Le contenu de départ est un motif quelconque (une vraie puce contient n'importe quoi à la mise sous tension).
// =============================================================================
`timescale 1ns/1ps
module em638325_model #(
    parameter real    TRC_NS   = 70.0,
    parameter real    TRAS_NS  = 49.0,
    parameter real    TRCD_NS  = 21.0,
    parameter real    TRP_NS   = 21.0,
    parameter real    TRRD_NS  = 14.0,
    parameter integer TWR_CLK  = 2,
    parameter integer TMRD_CLK = 2,
    parameter real    TAC_NS   = 6.0,
    parameter real    TOH_NS   = 2.0,
    parameter real    TLZ_NS   = 1.0,
    parameter real    TIS_NS   = 1.75,
    parameter real    TIH_NS   = 1.0,
    parameter real    INIT_NS  = 200_000.0,          // 200 us
    parameter real    REF_WINDOW_NS = 64_000_000.0,  // 64 ms
    parameter integer REF_COUNT = 4096,
    parameter integer FICHE    = 1,                  // 1 : donnée au front CL - 1 + tAC (fiche) ; 0 : un cycle plus tard (avant le 22/12/2026)
    parameter integer TENUE    = 1,                  // 1 : le bus garde sa dernière valeur (pilote faible)
    // injection de faute (tests) : à cette adresse (index 21 bits banque/ligne/colonne) les lectures
    // rendent la valeur XOR FAULT_MASK
    parameter integer FAULT_EN   = 0,
    parameter integer FAULT_IDX  = 0,
    parameter [31:0]  FAULT_MASK = 32'h0000_0001
) (
    input  wire        clk,
    input  wire        cke,
    input  wire        cs_n, ras_n, cas_n, we_n,
    input  wire [3:0]  dqm,
    input  wire [1:0]  ba,
    input  wire [10:0] a,
    inout  wire [31:0] dq
);
    // ---------------- Mémoire ----------------
    reg [31:0] mem [0:2097151];                       // index = {banque, ligne, colonne} = 2 + 11 + 8 bits
    integer k;
    initial for (k = 0; k < 2097152; k = k + 1) mem[k] = (k * 32'h9E3779B1) ^ 32'hA5C31F27;

    // ---------------- Compteurs lus par le banc ----------------
    integer errors, n_act, n_read, n_write, n_ref, n_pre;
    reg     decayed;                                  // 1 = faute de rafraîchissement : données perdues
    reg [10:0] mode_reg;
    initial begin errors = 0; n_act = 0; n_read = 0; n_write = 0; n_ref = 0; n_pre = 0; decayed = 0; mode_reg = 11'h7FF; end

    task fail;
        input [8*80-1:0] msg;
        begin
            errors = errors + 1;
            $display("MODELE ERR t=%0t ns : %0s", $time, msg);
        end
    endtask

    // ---------------- Sortie des données (bus partagé avec le contrôleur) ----------------
    reg [31:0] oe, val, kval;
    initial begin oe = 32'd0; val = 32'd0; kval = 32'hFFFF_FFFF; end
    genvar gi;
    generate for (gi = 0; gi < 32; gi = gi + 1) begin : g_dq
        assign dq[gi] = oe[gi] ? val[gi] : 1'bz;
        assign (weak0, weak1) dq[gi] = (TENUE != 0) ? kval[gi] : 1'bz;   // tenue du bus
    end endgenerate
    always @(dq) if (^dq !== 1'bx) kval = dq;     // dernière valeur pilotée sans X ni Z

    // ---------------- État des banques ----------------
    reg        b_open [0:3];
    reg [10:0] b_row  [0:3];
    real       b_tact [0:3];      // instant de l'ACTIVE
    real       b_ready[0:3];      // instant à partir duquel la banque peut recevoir un ACTIVE (fin de précharge)
    reg        b_ap   [0:3];      // auto-précharge programmée
    real       b_tpre [0:3];      // instant où l'auto-précharge démarre
    real       last_act_any;
    real       t_cmd_ok;          // pas de commande avant cet instant (tMRD)
    real       t_last_ref;
    integer    ii;
    initial begin
        for (ii = 0; ii < 4; ii = ii + 1) begin
            b_open[ii] = 0; b_row[ii] = 0; b_tact[ii] = -1.0e9; b_ready[ii] = 0.0; b_ap[ii] = 0; b_tpre[ii] = 0.0;
        end
        last_act_any = -1.0e9; t_cmd_ok = 0.0; t_last_ref = -1.0e9;
    end

    // banque encore ouverte à l'instant courant ? (une auto-précharge programmée la ferme à b_tpre)
    function is_open;
        input integer bk;
        input real    tnow;
        begin
            is_open = b_open[bk] && !(b_ap[bk] && tnow >= b_tpre[bk] - 0.0005);
        end
    endfunction

    // ---------------- Initialisation de la puce ----------------
    real    t_first;              // premier front d'horloge avec CKE = 1
    reg     pall_done, mrs_done;
    integer refs_after_pall;
    reg     init_ok;
    initial begin t_first = -1.0; pall_done = 0; mrs_done = 0; refs_after_pall = 0; init_ok = 0; end

    // ---------------- Fenêtre de rafraîchissement ----------------
    real    ref_ts [0:4095];
    integer ref_idx, nref_total;
    initial begin ref_idx = 0; nref_total = 0; end

    // ---------------- Pipeline de lecture et masques ----------------
    reg        rd_v [0:3];
    reg [31:0] rd_d [0:3];
    reg [3:0]  dqm_h0, dqm_h1, dqm_h2;
    initial begin for (ii = 0; ii < 4; ii = ii + 1) begin rd_v[ii] = 0; rd_d[ii] = 0; end
                  dqm_h0 = 4'hF; dqm_h1 = 4'hF; dqm_h2 = 4'hF; end

    // ---------------- Établissement / maintien ----------------
    real t_chg, t_edge;
    reg  have_edge;
    initial begin t_chg = -1.0e9; t_edge = -1.0e9; have_edge = 0; end
    always @(cs_n or ras_n or cas_n or we_n or a or ba or dqm or cke) begin
        t_chg = $realtime;
        if (have_edge && ($realtime - t_edge) < TIH_NS - 0.0005 && ($realtime - t_edge) > 0.0)
            fail("maintien (tIH) des commandes non respecte");
    end

    // ---------------- Cœur : une fois par front d'horloge de la puce ----------------
    real    tnow, tck, last_edge;
    integer cl, idx, bk, jj, bb;
    reg [2:0]  cmd;
    reg [31:0] dat, wmask;
    reg        out_now;
    reg [31:0] out_mask;
    initial begin last_edge = 0.0; end

    always @(posedge clk) begin : core
        tnow = $realtime;
        tck  = have_edge ? (tnow - last_edge) : 1000.0;
        cl   = (mode_reg[6:4] == 3'b011) ? 3 : 2;
        if (have_edge && ($realtime - t_chg) < TIS_NS - 0.0005 && ($realtime - t_chg) >= 0.0 && t_chg > 0.0)
            fail("etablissement (tIS) des commandes non respecte");
        have_edge = 1; last_edge = tnow; t_edge = tnow;
        if (t_first < 0.0 && cke === 1'b1) t_first = tnow;

        // périodes d'horloge (seulement quand le mode est programmé)
        if (mrs_done && tck < ((cl == 3) ? 6.0 : 10.0) - 0.01) fail("periode d'horloge < tCK min");

        // historique de DQM, vieillissement du pipeline de lecture
        dqm_h2 = dqm_h1; dqm_h1 = dqm_h0; dqm_h0 = dqm;
        for (jj = 3; jj > 0; jj = jj - 1) begin rd_v[jj] = rd_v[jj-1]; rd_d[jj] = rd_d[jj-1]; end
        rd_v[0] = 0;

        // fenêtre de 64 ms : au moins 4096 rafraîchissements
        if (nref_total > 0 && !decayed && (tnow - ref_ts[ref_idx]) > REF_WINDOW_NS) begin
            fail("RAFRAICHISSEMENT : moins de 4096 en 64 ms, donnees perdues");
            decayed = 1;
        end

        // décodage de la commande
        cmd = {ras_n, cas_n, we_n};
        if (cke === 1'b1 && cs_n === 1'b0 && cmd !== 3'b111) begin
            if (tnow < t_cmd_ok - 0.0005) fail("commande avant la fin de tMRD");
            if (t_first >= 0.0 && cmd != 3'b010 && cmd != 3'b001 && cmd != 3'b000 && !init_ok)
                if (!(pall_done && refs_after_pall >= 2 && mrs_done)) fail("ACTIVE/READ/WRITE avant la fin de l'initialisation");
            case (cmd)
                // ------------------------------------------------------------ ACTIVE
                3'b011: begin
                    n_act = n_act + 1; bk = ba;
                    if (is_open(bk, tnow)) fail("ACTIVE sur une banque deja active");
                    if (tnow < b_ready[bk] - 0.0005) fail("ACTIVE avant la fin de (auto-)precharge ou de refresh (tRP / tRC)");
                    if (tnow - b_tact[bk] < TRC_NS - 0.0005) fail("ACTIVE -> ACTIVE (meme banque) < tRC");
                    if (tnow - last_act_any < TRRD_NS - 0.0005) fail("ACTIVE -> ACTIVE (banques differentes) < tRRD");
                    b_open[bk] = 1; b_row[bk] = a; b_tact[bk] = tnow; b_ap[bk] = 0; last_act_any = tnow;
                end
                // ------------------------------------------------------------ READ / WRITE
                3'b101, 3'b100: begin
                    bk = ba;
                    if (!is_open(bk, tnow)) fail("READ/WRITE sur une banque inactive");
                    else if (b_ap[bk]) fail("READ/WRITE sur une banque en auto-precharge");
                    if (tnow - b_tact[bk] < TRCD_NS - 0.0005) fail("ACTIVE -> READ/WRITE < tRCD");
                    idx = {bk[1:0], b_row[bk], a[7:0]};
                    if (cmd == 3'b101) begin
                        // ---- READ ----
                        n_read = n_read + 1;
                        dat = mem[idx];
                        if (FAULT_EN != 0 && idx == FAULT_IDX) dat = dat ^ FAULT_MASK;
                        if (decayed) dat = 32'hxxxxxxxx;
                        rd_v[0] = 1; rd_d[0] = dat;
                        if (a[10]) begin b_ap[bk] = 1; b_tpre[bk] = (b_tact[bk] + TRAS_NS > tnow + tck) ? b_tact[bk] + TRAS_NS : tnow + tck;
                                         b_ready[bk] = b_tpre[bk] + TRP_NS; end
                    end else begin
                        // ---- WRITE ----
                        n_write = n_write + 1;
                        wmask = {{8{~dqm[3]}}, {8{~dqm[2]}}, {8{~dqm[1]}}, {8{~dqm[0]}}};   // 1 = octet écrit
                        if (((dq ^ dq) & wmask) !== 32'd0) fail("donnee d'ecriture X ou Z sur un octet non masque");
                        if (oe != 32'd0) fail("la puce pilote le bus pendant un WRITE (conflit)");
                        if (!decayed) mem[idx] = (mem[idx] & ~wmask) | (dq & wmask);
                        if (a[10]) begin b_ap[bk] = 1;
                                         b_tpre[bk] = (b_tact[bk] + TRAS_NS > tnow + TWR_CLK * tck) ? b_tact[bk] + TRAS_NS : tnow + TWR_CLK * tck;
                                         b_ready[bk] = b_tpre[bk] + TRP_NS; end
                    end
                end
                // ------------------------------------------------------------ PRECHARGE
                3'b010: begin
                    n_pre = n_pre + 1;
                    for (bb = 0; bb < 4; bb = bb + 1)
                        if (a[10] || bb == ba) begin
                            if (is_open(bb, tnow) && tnow - b_tact[bb] < TRAS_NS - 0.0005) fail("ACTIVE -> PRECHARGE < tRAS");
                            b_open[bb] = 0; b_ap[bb] = 0; b_ready[bb] = tnow + TRP_NS;
                        end
                    if (a[10]) pall_done = 1;
                    if (a[10]) refs_after_pall = 0;
                end
                // ------------------------------------------------------------ AUTO REFRESH
                3'b001: begin
                    n_ref = n_ref + 1;
                    if (!pall_done) fail("AUTO REFRESH avant PRECHARGE ALL");
                    for (bb = 0; bb < 4; bb = bb + 1) begin
                        if (is_open(bb, tnow)) fail("AUTO REFRESH avec une banque active");
                        if (tnow < b_ready[bb] - 0.0005) fail("AUTO REFRESH avant la fin de precharge (tRP)");
                    end
                    if (tnow - t_last_ref < TRC_NS - 0.0005) fail("AUTO REFRESH -> AUTO REFRESH < tRC");
                    t_last_ref = tnow;
                    for (bb = 0; bb < 4; bb = bb + 1) b_ready[bb] = tnow + TRC_NS;
                    refs_after_pall = refs_after_pall + 1;
                    // fenêtre glissante : au premier rafraîchissement, tout l'anneau reçoit cet instant
                    if (nref_total == 0) for (jj = 0; jj < REF_COUNT; jj = jj + 1) ref_ts[jj] = tnow;
                    ref_ts[ref_idx] = tnow;
                    ref_idx = (ref_idx + 1) % REF_COUNT;
                    nref_total = nref_total + 1;
                end
                // ------------------------------------------------------------ MODE REGISTER SET
                3'b000: begin
                    for (bb = 0; bb < 4; bb = bb + 1)
                        if (is_open(bb, tnow)) fail("MODE REGISTER SET avec une banque active");
                    if (!pall_done) fail("MODE REGISTER SET avant PRECHARGE ALL");
                    mode_reg = a;
                    mrs_done = 1;
                    t_cmd_ok = tnow + TMRD_CLK * tck;
                    if (a[2:0] != 3'b000) fail("registre de mode : BL != 1 (le controleur n'utilise pas les rafales)");
                    if (a[6:4] != 3'b010 && a[6:4] != 3'b011) fail("registre de mode : CL ni 2 ni 3");
                end
                default: ;
            endcase
            // la première commande réelle ne doit pas précéder 200 us de mise en route
            if (!init_ok && t_first >= 0.0 && (tnow - t_first) < INIT_NS) fail("commande avant 200 us de mise en route");
            if (pall_done && refs_after_pall >= 2 && mrs_done) init_ok = 1;
        end

        // ---------------- Sortie de la donnée lue : CL fronts après la commande ----------------
        //  FICHE = 1 : la donnée « du front CL » commence à sortir au front CL - 1 (+ tAC) ; DQM (latence 2) est celui du
        //  front CL - 2, vu ici au front CL - 1 : dqm_h1 (l'ancien modèle, au front CL : dqm_h2).
        out_now = (FICHE != 0) ? rd_v[cl - 1] : rd_v[cl];
        if (out_now) begin
            if (FICHE != 0)
                out_mask = {{8{~dqm_h1[3]}}, {8{~dqm_h1[2]}}, {8{~dqm_h1[1]}}, {8{~dqm_h1[0]}}};
            else
                out_mask = {{8{~dqm_h2[3]}}, {8{~dqm_h2[2]}}, {8{~dqm_h2[1]}}, {8{~dqm_h2[0]}}};   // DQM : latence 2
            #(TLZ_NS) begin oe = out_mask; val = 32'hxxxxxxxx; end
            #(TAC_NS - TLZ_NS) val = (FICHE != 0) ? rd_d[cl - 1] : rd_d[cl];
        end else if (oe != 32'd0) begin
            #(TOH_NS) val = 32'hxxxxxxxx;
            #(TAC_NS - TOH_NS) oe = 32'd0;
        end
    end
endmodule
