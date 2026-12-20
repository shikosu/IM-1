// =============================================================================
//  sdram_rafale_model.v : modèle de simulation de la SDRAM EtronTech EM638325 (2M x 32, 4 banques) AVEC RAFALES
// =============================================================================
//  NE SE SYNTHÉTISE PAS (banc d'essai uniquement). Écrit par le vérificateur de l'étape 3 de la carte graphique
//  (rapport 16 §9). Point de départ : sdram/sdram_model.v (module em638325_model, mots simples), copié sous un
//  autre nom puis complété. Fiche : EtronTech EM638325, « Preliminary Rev 1.4 October/2005 » (le PDF n'est pas dans le
//  dépôt : copie trouvée sur mikrocontroller.net/attachment/520611/EM638325_SDRAM.pdf). Les pages citées plus bas sont
//  celles de cette révision.
//
//  AJOUTS par rapport à em638325_model
//    - registre de mode complet (p.12-14) : A2-A0 longueur de rafale 1/2/4/8/page entière (111), A3 type séquentiel
//      (0) ou entrelacé (1), A6-A4 CL = 2 ou 3, A8-A7 = 00 (mode normal), A9 = 0 écritures en rafale / 1 écriture simple ;
//    - rafales de lecture et d'écriture : un mot de 32 bits par cycle ; en page entière la colonne revient à 0 après
//      255 sur la MÊME page (p.6 et p.9 : « at the end of the page it will wrap to column 0 and continue ») ;
//    - BURST STOP (p.14 : RAS# = H, CAS# = H, WE# = L) :
//        lecture : les mots déjà demandés sortent encore (« the burst ends after a delay equal to the CAS# latency »),
//                  donc un READ au front E0 et un BURST STOP au front E0 + n donnent n mots ;
//        écriture : la donnée présente au front du BURST STOP n'est pas écrite (« Data is ignored », p.14 et p.61) ;
//    - un READ ou un WRITE interrompt la rafale en cours, sur la même banque ou une autre (p.7, p.9) ;
//    - PRECHARGE de la banque (ou ALL) pendant ou après une rafale : elle termine la rafale ; pour une écriture il faut
//      m = tWR / tCK cycles (arrondi vers le haut ; tWR = 2 CLK, p.18) entre le front de la dernière donnée écrite (non
//      masquée : le DQM doit masquer les fronts suivants, p.10) et le front du PRECHARGE (p.10) ;
//    - DQM par octet : écriture, DQM = 1 = octet non écrit (latence 0) ; lecture, DQM = 1 = sortie en Z, avec une
//      latence de 2 cycles : le DQM pris au front n masque la donnée que le contrôleur échantillonne au front n + 2
//      (p.7, « DQM latency is two clocks for output buffers ») ;
//    - lecture : pour CL = 2, un READ pris au front E0 fait sortir le mot 0 au front E0 + 1 (la donnée est valable
//      tAC après CE front et jusqu'à tOH après le suivant : elle est échantillonnée par le contrôleur à E0 + CL).
//      Figure 2 de la fiche, p.21 : READ en T4, tAC2 mesuré à partir de T5, donnée prise en T6.
//      (sdram/sdram_model.v fait sortir la donnée un cycle plus tard, à E0 + CL : voir le compte rendu.)
//      Entre le maintien (tOH après le front) et l'établissement (tAC après le front) la sortie vaut X ;
//    - tRAS maximal 100 µs (p.18) ;
//    - fenêtre de rafraîchissement réglable (REF_WINDOW_NS, REF_COUNT) : 4096 par 64 ms (p.15 et p.2), ou une version
//      ramenée à la durée simulée (ex. 256 par 4 ms) ;
//    - compteurs lisibles par le banc : errors, n_act, n_read, n_write (commandes), n_rdw, n_wrw (mots lus / écrits),
//      n_bst, n_pre, n_ref, n_wrap (retours à la colonne 0 en page entière) ;
//    - le DQ est contrôlé aussi pour l'établissement et le maintien (tIS, tIH) ; la détection de X sur les commandes.
//
//  Ce que le modèle VÉRIFIE (chaque faute = un message « MODELE ERR » et errors++) :
//    - initialisation : >= 200 µs, PRECHARGE ALL avant tout, >= 2 rafraîchissements, MODE REGISTER SET (p.19 note 11 :
//      l'ordre PRECHARGE / MODE REGISTER SET / 2 rafraîchissements de la fiche n'est pas imposé ici, seul l'ensemble l'est) ;
//    - délais en ns : tRC, tRAS (min et max), tRCD, tRP, tRRD, tCK min ; en cycles : tWR, tMRD (tMRS = 2 CLK, p.18) ;
//    - état des banques, ligne, rafraîchissement seulement toutes banques fermées ;
//    - tIS / tIH des commandes, adresses, DQM et données ;
//    - octets d'écriture non masqués jamais X ni Z ; pas d'écriture pendant que la puce pilote DQ ;
//    - rafraîchissement ; registre de mode (valeurs réservées).
//
//  Valeurs (grade -7, 4e colonne du tableau p.18 : -5/-5.5/-6/-7/-8/-10) :
//    tRC 70, tRRD 14, tRCD 21, tRP 21, tRAS 49 (max 100 000), tCK2 >= 10, tAC2 = 6, tOH = 2,5 (p.18, grade -7 ;
//    2 pour -5/-5.5/-6) -> ICI 2,0 par défaut : valeur plus sévère (fenêtre de donnée plus étroite) ;
//    tLZ = 1, tHZ2 = 6, tIS = 1,75, tIH = 1, tWR = 2 CLK, tMRS = 2 CLK.
//    Le grade réel de la SDRAM du GW2AR-18 n'est pas connu [À VÉRIFIER].
//  Le contenu de départ est un motif quelconque (une vraie puce contient n'importe quoi à la mise sous tension).
// =============================================================================
`timescale 1ns/1ps
module em638325_rafale #(
    parameter real    TRC_NS   = 70.0,                // p.18
    parameter real    TRAS_NS  = 49.0,                // p.18
    parameter real    TRAS_MAX_NS = 100_000.0,        // p.18 (100 000 ns)
    parameter real    TRCD_NS  = 21.0,                // p.18
    parameter real    TRP_NS   = 21.0,                // p.18
    parameter real    TRRD_NS  = 14.0,                // p.18, grade -7 (activation de deux banques différentes)
    parameter integer TWR_CLK  = 2,                   // p.18
    parameter integer TMRD_CLK = 2,                   // p.18 (tMRS)
    parameter real    TAC_NS   = 6.0,                 // p.18 (tAC2, grade -7)
    parameter real    TOH_NS   = 2.0,                 // p.18 : 2,5 en -7 ; 2 en -6 : valeur la plus sévère
    parameter real    TLZ_NS   = 1.0,                 // p.18
    parameter real    THZ_NS   = 6.0,                 // p.18 (tHZ2, grade -7)
    parameter real    TIS_NS   = 1.75,                // p.18 (grade -7)
    parameter real    TIH_NS   = 1.0,                 // p.18
    parameter real    INIT_NS  = 200_000.0,           // 200 us, p.19 note 11
    parameter real    REF_WINDOW_NS = 64_000_000.0,   // 64 ms, p.15
    parameter integer REF_COUNT = 4096,               // 4096 rafraîchissements par REF_WINDOW_NS (au plus 4096)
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
    integer errors, n_act, n_read, n_write, n_ref, n_pre, n_bst, n_rdw, n_wrw, n_wrap;
    reg     decayed;                                  // 1 = faute de rafraîchissement : données perdues
    // faute d'un seul mot, réglable par le banc pendant la simulation (m.flt_on = 1 ; m.flt_idx ; m.flt_mask) : les lectures de
    // ce mot rendent la valeur XOR flt_mask (une cellule défectueuse) ; les paramètres FAULT_* donnent la valeur de départ
    reg        flt_on;
    integer    flt_idx;
    reg [31:0] flt_mask;
    initial begin flt_on = (FAULT_EN != 0); flt_idx = FAULT_IDX; flt_mask = FAULT_MASK; end
    reg [10:0] mode_reg;
    initial begin errors = 0; n_act = 0; n_read = 0; n_write = 0; n_ref = 0; n_pre = 0; n_bst = 0; n_rdw = 0; n_wrw = 0;
                  n_wrap = 0; decayed = 0; mode_reg = 11'h7FF; end

    task fail;
        input [8*80-1:0] msg;
        begin
            errors = errors + 1;
            if (errors <= 20) $display("MODELE ERR t=%0t ns : %0s", $time, msg);
        end
    endtask

    // ---------------- Sortie des données (bus partagé avec le contrôleur) ----------------
    reg [31:0] oe, val;
    initial begin oe = 32'd0; val = 32'd0; end
    genvar gi;
    generate for (gi = 0; gi < 32; gi = gi + 1) begin : g_dq
        assign dq[gi] = oe[gi] ? val[gi] : 1'bz;
    end endgenerate

    // ---------------- État des banques ----------------
    reg        b_open [0:3];
    reg [10:0] b_row  [0:3];
    real       b_tact [0:3];      // instant de l'ACTIVE
    real       b_ready[0:3];      // instant à partir duquel la banque peut recevoir un ACTIVE (fin de précharge)
    reg        b_ap   [0:3];      // auto-précharge programmée
    real       b_tpre [0:3];      // instant où l'auto-précharge démarre
    real       b_lastw[0:3];      // instant du front de la dernière donnée d'écriture (tWR)
    reg        b_chk  [0:3];      // 1 = tRAS max déjà signalé pour cette activation
    real       last_act_any;
    real       t_cmd_ok;          // pas de commande avant cet instant (tMRD)
    real       t_last_ref;
    integer    ii;
    initial begin
        for (ii = 0; ii < 4; ii = ii + 1) begin
            b_open[ii] = 0; b_row[ii] = 0; b_tact[ii] = -1.0e9; b_ready[ii] = 0.0; b_ap[ii] = 0; b_tpre[ii] = 0.0;
            b_lastw[ii] = -1.0e9; b_chk[ii] = 0;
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
    reg [3:0]  dqm_h0, dqm_h1;
    initial begin for (ii = 0; ii < 4; ii = ii + 1) begin rd_v[ii] = 0; rd_d[ii] = 0; end
                  dqm_h0 = 4'hF; dqm_h1 = 4'hF; end

    // ---------------- Rafale en cours (une seule à la fois sur le bus de données) ----------------
    reg        s_act, s_wr, s_fp, s_il;     // active, écriture, page entière, entrelacé
    reg [1:0]  s_bank;
    reg [10:0] s_row;
    reg [7:0]  s_c0;                        // colonne de départ
    integer    s_len, s_n;                  // longueur (1, 2, 4, 8) et nombre de mots déjà faits
    initial begin s_act = 0; s_wr = 0; s_fp = 0; s_il = 0; s_bank = 0; s_row = 0; s_c0 = 0; s_len = 1; s_n = 0; end

    // ---------------- Établissement / maintien ----------------
    //  Commande (cke, cs#, ras#, cas#, we#) : contrôlée à chaque front. Adresse, banque, DQM, DQ : seulement aux fronts où
    //  la puce s'en sert (commande autre que NOP, ou rafale en cours) : une adresse qui bouge pendant un NOP (reset du
    //  contrôleur, par exemple) n'a aucun effet sur une vraie puce.
    real t_chg_c, t_chg_o, t_edge;
    reg  have_edge, edge_o;
    initial begin t_chg_c = -1.0e9; t_chg_o = -1.0e9; t_edge = -1.0e9; have_edge = 0; edge_o = 0; end
    always @(cs_n or ras_n or cas_n or we_n or cke) begin
        t_chg_c = $realtime;
        if (have_edge && ($realtime - t_edge) < TIH_NS - 0.0005 && ($realtime - t_edge) > 0.0)
            fail("maintien (tIH) des commandes non respecte");
    end
    always @(a or ba or dqm) begin
        t_chg_o = $realtime;
        if (have_edge && edge_o && ($realtime - t_edge) < TIH_NS - 0.0005 && ($realtime - t_edge) > 0.0)
            fail("maintien (tIH) de l'adresse ou du DQM non respecte");
    end
    always @(dq) if (oe == 32'd0) begin                // données pilotées par le contrôleur (pas par la puce)
        t_chg_o = $realtime;
        if (have_edge && edge_o && ($realtime - t_edge) < TIH_NS - 0.0005 && ($realtime - t_edge) > 0.0)
            fail("maintien (tIH) des donnees non respecte");
    end

    // ---------------- Cœur : une fois par front d'horloge de la puce ----------------
    real    tnow, tck, last_edge;
    integer cl, idx, bk, jj, bb, bl, cm, sh;
    reg [2:0]  cmd;
    reg [31:0] dat, wmask;
    reg        out_now;
    reg [31:0] out_mask;
    reg [7:0]  ccol;
    initial begin last_edge = 0.0; end

    always @(posedge clk) begin : core
        tnow = $realtime;
        tck  = have_edge ? (tnow - last_edge) : 1000.0;
        cl   = (mode_reg[6:4] == 3'b011) ? 3 : 2;
        if (have_edge && (tnow - t_chg_c) < TIS_NS - 0.0005 && (tnow - t_chg_c) >= 0.0 && t_chg_c > 0.0)
            fail("etablissement (tIS) des commandes non respecte");
        edge_o = (cke === 1'b1 && cs_n === 1'b0 && {ras_n, cas_n, we_n} !== 3'b111) || s_act;
        if (have_edge && edge_o && (tnow - t_chg_o) < TIS_NS - 0.0005 && (tnow - t_chg_o) >= 0.0 && t_chg_o > 0.0)
            fail("etablissement (tIS) de l'adresse, du DQM ou des donnees non respecte");
        have_edge = 1; last_edge = tnow; t_edge = tnow;
        if (t_first < 0.0 && cke === 1'b1) t_first = tnow;

        // périodes d'horloge (seulement quand le mode est programmé)
        if (mrs_done && tck < ((cl == 3) ? 6.0 : 10.0) - 0.01) fail("periode d'horloge < tCK min");

        // historique de DQM, vieillissement du pipeline de lecture
        dqm_h1 = dqm_h0; dqm_h0 = dqm;
        for (jj = 3; jj > 0; jj = jj - 1) begin rd_v[jj] = rd_v[jj-1]; rd_d[jj] = rd_d[jj-1]; end
        rd_v[0] = 0;

        // fenêtre de rafraîchissement : au moins REF_COUNT dans toute fenêtre de REF_WINDOW_NS
        if (nref_total > 0 && !decayed && (tnow - ref_ts[ref_idx]) > REF_WINDOW_NS) begin
            fail("RAFRAICHISSEMENT : trop peu dans la fenetre, donnees perdues");
            decayed = 1;
        end
        // tRAS maximal (p.18 : 100 000 ns)
        for (bb = 0; bb < 4; bb = bb + 1)
            if (b_open[bb] && !b_chk[bb] && (tnow - b_tact[bb]) > TRAS_MAX_NS) begin
                b_chk[bb] = 1; fail("banque active depuis plus de tRAS max (100 us)");
            end

        // décodage de la commande
        cmd = {ras_n, cas_n, we_n};
        if (t_first >= 0.0 && (^{cs_n, ras_n, cas_n, we_n}) === 1'bx && init_ok) fail("commande X");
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
                    b_open[bk] = 1; b_row[bk] = a; b_tact[bk] = tnow; b_ap[bk] = 0; b_chk[bk] = 0; last_act_any = tnow;
                end
                // ------------------------------------------------------------ READ / WRITE : (re)lance une rafale
                3'b101, 3'b100: begin
                    bk = ba; s_act = 0;                         // une nouvelle commande interrompt la rafale en cours
                    if (!is_open(bk, tnow)) fail("READ/WRITE sur une banque inactive");
                    else if (b_ap[bk]) fail("READ/WRITE sur une banque en auto-precharge");
                    else begin
                        if (tnow - b_tact[bk] < TRCD_NS - 0.0005) fail("ACTIVE -> READ/WRITE < tRCD");
                        s_act = 1; s_wr = (cmd == 3'b100); s_bank = bk[1:0]; s_row = b_row[bk];
                        s_c0 = a[7:0]; s_n = 0;
                        bl = mode_reg[2:0];
                        s_fp = (bl == 3'b111);
                        s_il = mode_reg[3];
                        s_len = (bl == 3'b000) ? 1 : (bl == 3'b001) ? 2 : (bl == 3'b010) ? 4 : (bl == 3'b011) ? 8 : 256;
                        if (s_wr && mode_reg[9]) begin s_len = 1; s_fp = 0; end        // A9 = 1 : écriture simple
                        if (cmd == 3'b101) n_read = n_read + 1; else n_write = n_write + 1;
                        if (a[10] && !s_fp) begin                                       // auto-précharge (rafale de longueur fixe)
                            b_ap[bk] = 1;
                            if (cmd == 3'b101) b_tpre[bk] = (b_tact[bk] + TRAS_NS > tnow + s_len * tck) ? b_tact[bk] + TRAS_NS : tnow + s_len * tck;
                            else               b_tpre[bk] = (b_tact[bk] + TRAS_NS > tnow + (s_len - 1 + TWR_CLK) * tck) ? b_tact[bk] + TRAS_NS : tnow + (s_len - 1 + TWR_CLK) * tck;
                            b_ready[bk] = b_tpre[bk] + TRP_NS;
                        end
                    end
                end
                // ------------------------------------------------------------ BURST STOP
                3'b110: begin
                    n_bst = n_bst + 1;
                    s_act = 0;                                  // ni lecture ni écriture à ce front
                end
                // ------------------------------------------------------------ PRECHARGE
                3'b010: begin
                    n_pre = n_pre + 1;
                    for (bb = 0; bb < 4; bb = bb + 1)
                        if (a[10] || bb == ba) begin
                            if (is_open(bb, tnow) && tnow - b_tact[bb] < TRAS_NS - 0.0005) fail("ACTIVE -> PRECHARGE < tRAS");
                            if (tnow - b_lastw[bb] < TWR_CLK * tck - 0.0005) fail("derniere donnee ecrite -> PRECHARGE < tWR");
                            b_open[bb] = 0; b_ap[bb] = 0; b_ready[bb] = tnow + TRP_NS;
                            if (s_act && s_bank == bb) s_act = 0;   // la rafale de cette banque s'arrête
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
                    if (a[2:0] == 3'b100 || a[2:0] == 3'b101 || a[2:0] == 3'b110) fail("registre de mode : longueur de rafale reservee");
                    if (a[6:4] != 3'b010 && a[6:4] != 3'b011) fail("registre de mode : CL ni 2 ni 3");
                    if (a[8:7] != 2'b00) fail("registre de mode : A8-A7 != 00 (mode test)");
                end
                default: ;
            endcase
            // la première commande réelle ne doit pas précéder 200 us de mise en route
            if (!init_ok && t_first >= 0.0 && (tnow - t_first) < INIT_NS) fail("commande avant 200 us de mise en route");
            if (pall_done && refs_after_pall >= 2 && mrs_done) init_ok = 1;
        end

        // ---------------- Un mot de la rafale par front (sauf BURST STOP / PRECHARGE de sa banque) ----------------
        if (s_act) begin
            bl = s_len;
            if (s_fp)      ccol = s_c0 + s_n;                                   // retour à 0 après 255 (8 bits)
            else if (s_il) ccol = s_c0 ^ s_n;
            else           ccol = (s_c0 & ~(bl - 1)) | ((s_c0 + s_n) & (bl - 1));
            if (s_fp && s_n != 0 && ccol == 8'd0) n_wrap = n_wrap + 1;
            idx = {s_bank, s_row, ccol};
            if (s_wr) begin
                wmask = {{8{~dqm[3]}}, {8{~dqm[2]}}, {8{~dqm[1]}}, {8{~dqm[0]}}};   // 1 = octet écrit
                if (((dq ^ dq) & wmask) !== 32'd0) fail("donnee d'ecriture X ou Z sur un octet non masque");
                if (oe != 32'd0) fail("la puce pilote le bus pendant une ecriture (conflit)");
                if (!decayed) mem[idx] = (mem[idx] & ~wmask) | (dq & wmask);
                if (wmask != 32'd0) b_lastw[s_bank] = tnow;                // tWR : depuis la derniere donnee NON masquee
                n_wrw = n_wrw + 1;
            end else begin
                dat = mem[idx];
                if (flt_on && idx == flt_idx) dat = dat ^ flt_mask;
                if (decayed) dat = 32'hxxxxxxxx;
                rd_v[0] = 1; rd_d[0] = dat;
                n_rdw = n_rdw + 1;
            end
            s_n = s_n + 1;
            if (!s_fp && s_n >= s_len) s_act = 0;                               // rafale de longueur fixe finie
        end

        // ---------------- Sortie de la donnée lue : CL - 1 fronts après le READ (fiche p.21, figure 2) ----------------
        //  donnée valable de tAC après ce front jusqu'à tOH après le suivant ; DQM pris au front précédent (latence 2)
        out_now = rd_v[cl-1];
        if (out_now) begin
            out_mask = {{8{~dqm_h1[3]}}, {8{~dqm_h1[2]}}, {8{~dqm_h1[1]}}, {8{~dqm_h1[0]}}};   // 1 = octet qui sort
            if (oe == 32'd0) begin
                #(TLZ_NS) begin oe = out_mask; val = 32'hxxxxxxxx; end
                #(TAC_NS - TLZ_NS) val = rd_d[cl-1];
            end else begin
                #(TOH_NS) begin oe = out_mask; val = 32'hxxxxxxxx; end
                #(TAC_NS - TOH_NS) val = rd_d[cl-1];
            end
        end else if (oe != 32'd0) begin
            #(TOH_NS) val = 32'hxxxxxxxx;
            #(THZ_NS - TOH_NS) oe = 32'd0;
        end
    end
endmodule
