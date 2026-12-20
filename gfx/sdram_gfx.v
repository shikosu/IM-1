// =============================================================================
//  IM-1 — CARTE GRAPHIQUE : contrôleur SDRAM en rafales, arbitre à 4 clients, auto-test (rapport 16 §9, étape 3)
// =============================================================================
//  La SDRAM intégrée au GW2AR-18 : 2 M mots de 32 bits = 4 banques × 2 048 lignes × 256 colonnes (fiche EM638325).
//  Tout tourne sur clk_core (74,25 MHz, repli 54 MHz) ; la puce reçoit ~clk_core (fait dans le sommet, décision D7
//  du rapport 08) : elle prend nos commandes au MILIEU de nos cycles.
//
//  Adresse d'un client = numéro de MOT DE 32 BITS sur 21 bits (= A16 >> 1, rapport 16 §7.1) :
//    colonne = addr[7:0], banque = addr[9:8], ligne = addr[20:10]  (même découpage que im1r_sdram)
//  Une ligne de la puce (« page ») = 256 mots de 32 bits ; les pages successives tournent sur les 4 banques.
//
//  CHOIX : mode « page entière » + BURST TERMINATE (registre de mode A2-A0 = 111), plutôt que des BL = 8 enchaînées.
//    - une rafale de n mots (1 à 256) = UNE commande READ ou WRITE, puis BURST TERMINATE n cycles plus tard, quels que
//      soient n et la colonne de départ ;
//    - en BL = 8, une rafale qui ne part pas d'une colonne multiple de 8 « tourne » dans son bloc de 8 : il faudrait
//      relancer un READ/WRITE à chaque frontière de bloc et masquer la fin de la dernière rafale d'écriture (DQM) ;
//    - le débit est le même (1 mot par cycle pendant la rafale) : le mode page est donc le plus simple.
//    Fiche EM638325 : longueurs 1, 2, 4, 8 et page entière, BURST STOP [À VÉRIFIER : fiche pas sur le disque].
//
//  Déroulement d'une rafale (cycles comptés depuis l'ACTIVE ; n = nombre de mots ; valeurs à 74,25 MHz) :
//    0              ACTIVE (banque, ligne)
//    T_RCD (2)      READ ou WRITE (colonne, A10 = 0 : pas d'auto-précharge) ; mot k au cycle T_RCD + k
//    T_RCD + n      BURST TERMINATE (lecture : le dernier mot sort quand même, latence CL − 1 ; écriture : la donnée
//                   de ce front est ignorée)
//    b_pre          PRECHARGE de la banque = max(T_RCD + n + 1, T_RAS) : tWR = 2 cycles après le dernier mot écrit
//    b_fin + 1      ACTIVE suivant au plus tôt = max(b_pre + T_RP, T_RC, tRRD) (rapport 16 §9)
//  Une seule banque est ouverte à la fois (chaque rafale referme sa ligne) : simple, et le coût (≈ 6 cycles par
//  rafale) est petit devant une rafale de 256 mots.
//  Le RAFRAÎCHISSEMENT (AUTO REFRESH) passe entre deux rafales, dès qu'il est dû (toutes les 14 µs en moyenne :
//  compteur « en retard » comme im1r_sdram ; retard maximal = une rafale de 256 mots ≈ 3,5 µs).
//  Initialisation de la puce comme im1r_sdram : 250 µs, PRECHARGE ALL, 8 × AUTO REFRESH, MODE REGISTER SET (CL = 2).
//
//  Capture des lectures (GFX_SDCAL, rapport 16 §9) : cal[2] = front de clk_core (0 montant, 1 descendant),
//  cal[1:0] = rd_extra. Le mot k d'un READ émis au front montant P0 est échantillonné :
//    front montant    : à P0 + (2 + rd_extra + k)·T
//    front descendant : à P0 + (2,5 + rd_extra + k)·T
//  La puce (horloge ~clk) prend le READ T/2 après P0 ; avec CL = 2 le mot k est valable de tAC (6 ns) après le front
//  suivant la commande jusqu'à tOH (2 ns) après le front d'après, soit de P0 + 1,5·T + tAC à P0 + 2,5·T + tOH (+ retards des
//  fils) : à 74,25 MHz de 26,2 à 35,7 ns, à 54 MHz de 33,8 à 48,3 ns (fiche EM638325, figure 2 p.21 : READ en T4, donnée
//  prise en T6). « Descendant, +0 » (P0 + 2,5·T : 33,7 et 46,3 ns) tombe dedans aux deux fréquences : c'est la valeur de départ
//  SDCAL_INIT (rapport 16 §9) ; « montant, +0 » (26,9 ns) est trop juste à 74,25 MHz. [À VÉRIFIER] sur la carte : les retards de
//  la commande et de la donnée décalent la fenêtre, l'auto-test dit quels réglages passent.
//  ATTENTION : sdram/sdram_model.v fait sortir la donnée UN cycle plus tard (E0 + CL au lieu de E0 + CL − 1) ; avec lui seuls
//  « montant, +1 » et « descendant, +1 » passent. Le modèle à rafales de gfx/verif/ suit la fiche.
//  Les deux échantillons sont recopiés sur le front montant pour arriver au même cycle ; une « étiquette » par mot lu
//  {client, réglage} avance dans un registre à décalage et sort au bon cran. Le réglage est pris au début de
//  chaque rafale : le changer pendant une lecture ne perd ni ne double aucun mot.
//
//  ---------------------------------------------------------------------------------------------------------------
//  INTERFACE DES CLIENTS (4 clients ; n°0 = le plus prioritaire ; tout en clk_core)
//    c_req[i]    niveau : demande en attente ; tenue (avec c_we, c_addr, c_len) jusqu'à c_ack[i]
//    c_we[i]     1 = écriture, 0 = lecture
//    c_addr[i]   21 bits : premier mot de 32 bits
//    c_len[i]    9 bits : nombre de mots, 1 à 256, DANS la page (colonne + n ≤ 256 ; sinon la rafale reprend à la
//                colonne 0 de la même page, comme la puce) ; 0 est interdit
//    c_ack[i]    impulsion d'un cycle : demande prise. Au front où le client voit c_ack = 1, il baisse c_req ou
//                présente sa demande suivante (elle attend la fin de la rafale en cours)
//    Écriture : c_wreq[i] = impulsion par mot (n impulsions, une par cycle) ; le client présente ce mot sur
//               c_wdata[i] / c_wmask[i] au cycle SUIVANT l'impulsion (exactement 1 cycle après : lecture d'une BSRAM).
//               c_wmask = masque par moitié de 32 bits, 1 = moitié NON écrite : [0] bits 15-0, [1] bits 31-16
//               (DQM = {m1, m1, m0, m0}). La première impulsion vient au plus tôt au cycle de c_ack.
//    Lecture  : c_rvalid[i] = impulsion par mot, c_rdata valable pendant ce cycle (n impulsions consécutives, dans
//               l'ordre des adresses). Le client doit les prendre au vol (pas de frein).
//  Arbitre, au repos du contrôleur : rafraîchissement dû > client 0 (balayage) > 1 (fenêtre du CPU) > 2 (moteur)
//  > 3 (auto-test). Exception (ÉCART au §9, pour borner la latence de la fenêtre) : si la fenêtre attendait déjà quand
//  une rafale du balayage a été accordée, elle passe AVANT la rafale suivante du balayage (une seule fois) ; le
//  balayage perd au plus un accès d'un mot (≈ 6 cycles) par rafale.
//  Durée d'une rafale de n mots, de l'ACTIVE au prochain ACTIVE possible : n + 5 cycles (74,25 et 54 MHz).
//  Rafraîchissement : T_RC cycles (6 ; 4).
//  Latence de la fenêtre (client 1), mesurée en simulation (cycles de clk_core, de la prise de l'accès par le cœur à sa
//  fin) : accès isolé 2 (écriture) à 9 (lecture) ; pendant l'auto-test (rafales de 256 mots) jusqu'à 268 ;
//  borne théorique avec le balayage et le moteur actifs : 2 rafales de 256 mots + un rafraîchissement + l'accès ≈ 550.
//  ÉTAPE 4, balayage actif (client 0 = lecteur de lignes de l'image, 720p ×1 plein écran = le pire cas, 3 à 4 rafales de
//  ≤ 256 mots par ligne de 1 650 cycles) et un CPU qui martèle la fenêtre (rafales de 1 à 28 écritures, puis une lecture) :
//  un accès de la fenêtre dure au plus 535 cycles de clk_core (mesuré, bornes ci-dessus : 2 rafales du balayage + l'accès) ;
//  la lecture finale, derrière jusqu'à 16 écritures en attente dans la FIFO asynchrone, répond au plus 326 cycles de bus
//  après la chute de REQ à 74,25 MHz et 573 à 54 MHz (délai de l'esclave : 768). Borne théorique de la lecture derrière
//  16 écritures : 4 rafales du balayage (261 cycles chacune) + 17 accès de 9 cycles ≈ 1 200 cycles de clk_core, soit 410
//  cycles de bus à 74,25 MHz et 565 à 54 MHz ; plus une rafale d'un autre client en cours.
//  ÉTAPE 5 : le moteur 2D (moteur_gfx.v) découpe ses accès en rafales d'au plus MOT_BURST = 64 mots (69 cycles de clk_core,
//  et non 261), exprès pour ne pas allonger cette borne : ≈ 565 + 69 / 2,14 ≈ 600 cycles de bus à 54 MHz (650 visés, 768 de
//  délai de l'esclave). Mesuré avec le moteur qui charge la SDRAM (CLEAR, BLIT, LINE en boucle), le balayage 720p ×1 et le
//  CPU qui martèle la fenêtre : 137 cycles de bus au pire à 74,25 MHz, 145 à 54 MHz (177 avec des rafales de 128 mots).
//  Avant la fin de l'initialisation (≈ 250 µs après le reset local) la fenêtre attend : le CPU doit lire GFX_STAT[4] ou
//  [8] avant d'y toucher (sinon la liaison dépasse son délai : GFX_ERR, lecture 0x0000).
//  L'auto-test écrit dans les mots 0 … WORDS − 1 : une écriture de la fenêtre dans cette zone pendant la passe fausse le
//  résultat (fausse erreur) ; attendre GFX_STAT[8].
//  ---------------------------------------------------------------------------------------------------------------
//
//  Contenu :
//    im1gfx_sdram   contrôleur + arbitre
//    im1gfx_sdtest  auto-test (client n°3)
// =============================================================================
`timescale 1ns/1ps

module im1gfx_sdram #(
    parameter integer CLK_HZ    = 74_250_000, // fréquence de clk
    // Délais de la puce, grade -7 de la fiche EM638325 (picosecondes), comme im1r_sdram
    parameter integer TRC_PS    = 70_000,     // ACTIVE → ACTIVE (même banque) ; AUTO REFRESH → commande
    parameter integer TRAS_PS   = 49_000,     // ACTIVE → PRECHARGE
    parameter integer TRCD_PS   = 21_000,     // ACTIVE → READ/WRITE
    parameter integer TRP_PS    = 21_000,     // PRECHARGE → commande
    parameter integer TWR_CLK   = 2,          // dernier mot écrit → PRECHARGE (cycles)
    parameter integer TRRD_PS   = 14_000,     // ACTIVE → ACTIVE (banques différentes) : 14 ns, valeur de sdram/sdram_model.v
    parameter integer TMRD_CLK  = 2,          // MODE REGISTER SET → commande (cycles)
    parameter integer INIT_US   = 250,        // attente de mise en route (la fiche demande ≥ 200 µs)
    parameter integer REF_PS    = 14_000_000, // période de rafraîchissement : 64 ms / 4 096 = 15,6 µs, moins 10 %
    parameter integer INIT_REFS = 8           // rafraîchissements de l'initialisation (la fiche : ≥ 2)
) (
    input  wire         clk,
    input  wire         rst_n,                // reset LOCAL (la SDRAM survit au reset du système)
    input  wire [2:0]   cal,                  // GFX_SDCAL[2:0] : [2] front de capture (1 = descendant), [1:0] rd_extra
    output reg          init_done,            // 1 = puce initialisée (les clients sont servis)
    // ---- clients (voir l'en-tête) : client i = bits [i] / [21i+20:21i] / [9i+8:9i] / [32i+31:32i] / [2i+1:2i] ----
    input  wire [3:0]   c_req,
    input  wire [3:0]   c_we,
    input  wire [83:0]  c_addr,
    input  wire [35:0]  c_len,
    output reg  [3:0]   c_ack,
    output reg  [3:0]   c_wreq,
    input  wire [127:0] c_wdata,
    input  wire [7:0]   c_wmask,
    output reg  [3:0]   c_rvalid,
    output reg  [31:0]  c_rdata,
    // ---- puce ----
    output wire         sd_cke,
    output reg          sd_cs_n,
    output reg          sd_ras_n,
    output reg          sd_cas_n,
    output reg          sd_we_n,
    output reg  [10:0]  sd_addr,
    output reg  [1:0]   sd_ba,
    output reg  [3:0]   sd_dqm,
    input  wire [31:0]  sd_dq_i,
    output reg  [31:0]  sd_dq_o,
    output reg          sd_dq_oe
);
    // ---------------- Délais en cycles : n = ⌈t / T⌉ ----------------
    localparam integer PERIOD_PS = 1_000_000_000 / (CLK_HZ / 1000);   // 74,25 MHz → 13 468 ps ; 54 MHz → 18 518 ps
    localparam integer T_RC   = (TRC_PS  + PERIOD_PS - 1) / PERIOD_PS; // 6 ; 4
    localparam integer T_RAS  = (TRAS_PS + PERIOD_PS - 1) / PERIOD_PS; // 4 ; 3
    localparam integer T_RCD0 = (TRCD_PS + PERIOD_PS - 1) / PERIOD_PS; // 2 ; 2
    localparam integer T_RCD  = (T_RCD0 < 2) ? 2 : T_RCD0;            // ≥ 2 : la 1re demande de mot part avec l'ACTIVE
    localparam integer T_RP0  = (TRP_PS  + PERIOD_PS - 1) / PERIOD_PS; // 2 ; 2
    localparam integer T_RP   = (T_RP0 < 1) ? 1 : T_RP0;
    localparam integer T_RRD0 = (TRRD_PS + PERIOD_PS - 1) / PERIOD_PS; // 2 ; 1
    localparam integer T_RRD  = (T_RRD0 < 1) ? 1 : T_RRD0;
    localparam integer G_ACT  = (T_RC > T_RRD) ? T_RC : T_RRD;         // écart minimal entre deux ACTIVE (6 ; 4)
    localparam integer PRE_OFF = (TWR_CLK > 2) ? TWR_CLK - 1 : 1;      // PRECHARGE ≥ BURST TERMINATE + PRE_OFF
    localparam integer INIT_CYC = (INIT_US * 1_000_000) / PERIOD_PS + 1;
    localparam integer REF_CYC  = REF_PS / PERIOD_PS;                  // arrondi vers le BAS : 1 039 ; 756
    // mêmes valeurs à la largeur des registres qui les comparent (évite les troncatures implicites)
    localparam [15:0] REF_C16  = REF_CYC;
    localparam [9:0]  RAS10    = T_RAS,  RP10 = T_RP,  GACT10 = G_ACT,  PRE_OFF10 = PRE_OFF,  RCD10 = T_RCD;
    // Registre de mode : A2-A0 = 111 (page entière), A3 = 0 (séquentiel), A6-A4 = 010 (CL = 2), A9 = 0 (écritures
    // en rafale aussi)
    localparam [10:0] MODE_REG = 11'h027;

    // Commande = {RAS#, CAS#, WE#} avec CS# = 0
    localparam [2:0] CMD_NOP = 3'b111, CMD_ACT = 3'b011, CMD_READ = 3'b101, CMD_WRITE = 3'b100,
                     CMD_BST = 3'b110, CMD_PRE = 3'b010, CMD_REF = 3'b001, CMD_MRS = 3'b000;

    localparam [2:0] S_INIT = 3'd0,   // attente de mise en route
                     S_PALL = 3'd1,   // PRECHARGE ALL
                     S_IREF = 3'd2,   // rafraîchissements d'initialisation
                     S_MRS  = 3'd3,   // MODE REGISTER SET
                     S_IDLE = 3'd4,   // repos : rafraîchissement ou nouvelle rafale
                     S_ACC  = 3'd5,   // rafale en cours (cnt = cycles depuis l'ACTIVE)
                     S_WAIT = 3'd6;   // attente de wcnt cycles puis état wnext

    reg  [2:0]  st, wnext;
    reg  [15:0] cnt, wcnt;
    reg  [3:0]  irefs;
    reg  [15:0] ref_acc;              // cycles écoulés depuis le dernier rafraîchissement dû
    reg         win_first;            // la fenêtre a attendu pendant une rafale du balayage : elle passe la prochaine

    // ---- rafale en cours ----
    reg  [1:0]  b_port;
    reg         b_we;
    reg  [20:0] b_addr;
    reg  [2:0]  b_cal;
    reg  [9:0]  b_end;                // cycle du BURST TERMINATE = T_RCD + n
    reg  [9:0]  b_pre;                // cycle du PRECHARGE
    reg  [9:0]  b_fin;                // dernier cycle de la rafale (l'ACTIVE suivant peut partir au cycle d'après)

    assign sd_cke = 1'b1;

    function [3:0] un;                // numéro de client → bit
        input [1:0] p;
        un = 4'b0001 << p;
    endfunction

    // ---- choix du client (au repos) ----
    wire [1:0]  g_sel  = (c_req[1] & win_first) ? 2'd1 :
                         c_req[0] ? 2'd0 : c_req[1] ? 2'd1 : c_req[2] ? 2'd2 : 2'd3;
    wire [20:0] g_addr = c_addr[g_sel*21 +: 21];
    wire [8:0]  g_len  = c_len[g_sel*9 +: 9];
    wire        g_we   = c_we[g_sel];
    wire        ref_due = init_done && (ref_acc >= REF_C16);

    // ---- données du client servi ----
    wire [31:0] w_sel = c_wdata[b_port*32 +: 32];
    wire [1:0]  m_sel = c_wmask[b_port*2 +: 2];
    wire        in_data = (st == S_ACC) && (cnt >= T_RCD) && (cnt < b_end);   // cycle d'un mot de la rafale
    // fin de rafale (calculée au cycle 1, après b_end) : PRECHARGE ≥ BURST TERMINATE + 1 (tWR) et ≥ T_RAS ;
    // ACTIVE suivant ≥ PRECHARGE + T_RP et ≥ ACTIVE + G_ACT
    wire [9:0]  pre_c = (b_end + PRE_OFF10 > RAS10) ? b_end + PRE_OFF10 : RAS10;
    wire [9:0]  fin_c = (pre_c + RP10 > GACT10) ? pre_c + RP10 - 10'd1 : GACT10 - 10'd1;

    // ---- étiquettes des mots lus : 7 crans ; cran j vu au front P0 + k + 1 + j ----
    reg  [6:0]  tg_v;                 // un mot lu
    reg  [13:0] tg_p;                 // son client
    reg  [20:0] tg_c;                 // son réglage de capture {front, rd_extra}

    task go_after;                    // commande suivante n fronts plus tard
        input [2:0]  next;
        input [15:0] n;
        begin
            if (n <= 1) st <= next;
            else begin st <= S_WAIT; wnext <= next; wcnt <= n - 16'd2; end
        end
    endtask

    task put_cmd;
        input [2:0] c;
        begin sd_cs_n <= 1'b0; sd_ras_n <= c[2]; sd_cas_n <= c[1]; sd_we_n <= c[0]; end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_INIT; wnext <= S_IDLE; cnt <= 16'd0; wcnt <= 16'd0; irefs <= 4'd0; ref_acc <= 16'd0;
            win_first <= 1'b0; init_done <= 1'b0;
            b_port <= 2'd0; b_we <= 1'b0; b_addr <= 21'd0; b_cal <= 3'd0;
            b_end <= 10'd0; b_pre <= 10'd0; b_fin <= 10'd0;
            c_ack <= 4'd0; c_wreq <= 4'd0;
            tg_v <= 7'd0; tg_p <= 14'd0; tg_c <= 21'd0;
            sd_cs_n <= 1'b0; sd_ras_n <= 1'b1; sd_cas_n <= 1'b1; sd_we_n <= 1'b1;
            sd_addr <= 11'd0; sd_ba <= 2'd0; sd_dqm <= 4'hF; sd_dq_o <= 32'd0; sd_dq_oe <= 1'b0;
        end else begin
            // ---- valeurs par défaut de chaque cycle : NOP, bus de données relâché ----
            put_cmd(CMD_NOP);
            sd_dq_oe <= 1'b0;
            if (init_done) sd_dqm <= 4'h0;
            c_ack  <= 4'd0;
            c_wreq <= 4'd0;

            // ---- étiquettes : un mot lu entre à chaque cycle de données d'une lecture ----
            tg_v <= {tg_v[5:0], in_data & ~b_we};
            tg_p <= {tg_p[11:0], b_port};
            tg_c <= {tg_c[17:0], b_cal};

            if (init_done && ref_acc != 16'hFFFF) ref_acc <= ref_acc + 16'd1;

            case (st)
                // ============ Initialisation (comme im1r_sdram) ============
                S_INIT: begin
                    sd_dqm <= 4'hF;
                    if (cnt >= INIT_CYC) begin cnt <= 16'd0; st <= S_PALL; end
                    else cnt <= cnt + 16'd1;
                end
                S_PALL: begin                                    // PRECHARGE ALL : A10 = 1
                    put_cmd(CMD_PRE); sd_addr <= 11'h400; sd_dqm <= 4'hF;
                    irefs <= 4'd0;
                    go_after(S_IREF, T_RP);
                end
                S_IREF: begin
                    sd_dqm <= 4'hF;
                    put_cmd(CMD_REF);
                    irefs <= irefs + 4'd1;
                    go_after((irefs + 4'd1 >= INIT_REFS) ? S_MRS : S_IREF, T_RC);
                end
                S_MRS: begin
                    put_cmd(CMD_MRS); sd_addr <= MODE_REG; sd_ba <= 2'b00; sd_dqm <= 4'hF;
                    go_after(S_IDLE, TMRD_CLK);
                    init_done <= 1'b1;
                end

                // ============ Repos ============
                S_IDLE: begin
                    if (ref_due) begin
                        put_cmd(CMD_REF);
                        ref_acc <= ref_acc - REF_C16 + 16'd1;    // +1 : ce front compte aussi
                        go_after(S_IDLE, T_RC);
                    end else if (c_req != 4'd0) begin
                        put_cmd(CMD_ACT); sd_addr <= g_addr[20:10]; sd_ba <= g_addr[9:8];
                        b_port <= g_sel; b_we <= g_we; b_addr <= g_addr; b_cal <= cal;
                        b_end  <= RCD10 + {1'b0, g_len};
                        c_ack  <= un(g_sel);
                        // demande du mot 0 d'une écriture : 2 cycles avant le WRITE (ici si T_RCD = 2)
                        if (g_we && T_RCD == 2) c_wreq <= un(g_sel);
                        if (g_sel == 2'd0) win_first <= c_req[1];
                        else if (g_sel == 2'd1) win_first <= 1'b0;
                        cnt <= 16'd1; st <= S_ACC;
                    end
                end

                // ============ Rafale : cnt = fronts écoulés depuis l'ACTIVE ============
                S_ACC: begin
                    cnt <= cnt + 16'd1;
                    if (cnt == 16'd1) begin b_pre <= pre_c; b_fin <= fin_c; end
                    // READ / WRITE à la colonne de départ (A10 = 0 : pas d'auto-précharge)
                    if (cnt == T_RCD) begin
                        put_cmd(b_we ? CMD_WRITE : CMD_READ);
                        sd_addr <= {3'b000, b_addr[7:0]}; sd_ba <= b_addr[9:8];
                    end
                    // mots écrits : donnée + masque à chaque cycle de la rafale
                    if (in_data && b_we) begin
                        sd_dq_o  <= w_sel;
                        sd_dqm   <= {m_sel[1], m_sel[1], m_sel[0], m_sel[0]};
                        sd_dq_oe <= 1'b1;
                    end
                    // demande du mot k = cnt + 2 − T_RCD (le client le présente au cycle suivant)
                    if (b_we && (cnt + 16'd2 >= T_RCD) && (cnt + 16'd2 < b_end)) c_wreq <= un(b_port);
                    if (cnt == b_end) put_cmd(CMD_BST);
                    if (cnt == b_pre) begin put_cmd(CMD_PRE); sd_addr <= 11'd0; sd_ba <= b_addr[9:8]; end
                    if (cnt == b_fin) st <= S_IDLE;
                end

                // ============ Attente ============
                S_WAIT: begin
                    if (wcnt == 16'd0) st <= wnext;
                    else wcnt <= wcnt - 16'd1;
                end
                default: st <= S_IDLE;
            endcase
        end
    end

    // ---------------- Capture des lectures ----------------
    //  dq_n : échantillon du front descendant, recopié dans dq_nr au front montant suivant (chemin d'une
    //  demi-période) ; dq_p, dq_p2 : échantillon du front montant, retardé d'un cycle pour arriver au même front.
    reg [31:0] dq_n, dq_nr, dq_p, dq_p2;
    always @(negedge clk) dq_n <= sd_dq_i;
    always @(posedge clk) begin dq_nr <= dq_n; dq_p <= sd_dq_i; dq_p2 <= dq_p; end

    //  Le mot k (READ au front P0) est pris au front P0 + 4 + rd_extra + k : son étiquette est alors au cran
    //  3 + rd_extra. Deux rafales sont séparées d'au moins 5 crans : jamais deux mots au même cycle.
    wire h3 = tg_v[3] & (tg_c[ 9 +: 2] == 2'd0);
    wire h4 = tg_v[4] & (tg_c[12 +: 2] == 2'd1);
    wire h5 = tg_v[5] & (tg_c[15 +: 2] == 2'd2);
    wire h6 = tg_v[6] & (tg_c[18 +: 2] == 2'd3);
    wire       h_any  = h3 | h4 | h5 | h6;
    wire       h_edge = (h3 & tg_c[11]) | (h4 & tg_c[14]) | (h5 & tg_c[17]) | (h6 & tg_c[20]);
    wire [1:0] h_port = ({2{h3}} & tg_p[7:6]) | ({2{h4}} & tg_p[9:8]) | ({2{h5}} & tg_p[11:10]) | ({2{h6}} & tg_p[13:12]);

    always @(posedge clk or negedge rst_n)
        if (!rst_n) c_rvalid <= 4'd0;
        else        c_rvalid <= h_any ? un(h_port) : 4'd0;
    always @(posedge clk)
        c_rdata <= h_edge ? dq_nr : dq_p2;
endmodule


// =============================================================================
// Auto-test de la SDRAM (client n°3 ; rapport 16 §9, GFX_STAT[4,8,9], LED 3)
// =============================================================================
//  Au reset LOCAL (dès que la puce est initialisée) et à chaque impulsion « go » (écriture de GFX_SDCAL avec
//  [15] = 1) : écrit un motif qui dépend de l'adresse dans les mots 0 … WORDS − 1 (rafales de 256 mots, une page à la
//  fois), puis les relit et compare. Le motif est inversé à chaque passe : une passe ne peut pas réussir grâce aux
//  données laissées par la précédente.
//    motif(a) = {a[20:5] ^ 0x5A3C, a[15:0] ^ 0xC3A5}, inversé une passe sur deux
//  (les 21 bits d'adresse y sont : deux mots ne peuvent pas se confondre ; deux mots voisins diffèrent : un décalage
//  de la capture d'un cran se voit).
//  Une seule rafale à la fois (la suivante est demandée quand tous les mots de la précédente sont passés) : un « go »
//  pendant la passe la relance proprement, entre deux rafales.
//  fini = 1 et erreur = 0 : SDRAM prête (GFX_STAT[4]) ; fini (GFX_STAT[8]) ; erreur (GFX_STAT[9], collant jusqu'à la
//  passe suivante). Durée sur la carte (WORDS = 2 097 152) : ≈ 4,3 M cycles ≈ 58 ms à 74,25 MHz.
module im1gfx_sdtest #(
    parameter integer WORDS = 2_097_152   // mots de 32 bits testés (1 à 2 097 152)
) (
    input  wire        clk,
    input  wire        rst_n,             // reset LOCAL
    input  wire        sd_pret,           // init_done du contrôleur
    input  wire        go,                // impulsion : relancer
    // ---- client du contrôleur ----
    output reg         req,
    output reg         we,
    output reg  [20:0] addr,
    output reg  [8:0]  len,
    input  wire        ack,
    input  wire        wreq,
    output reg  [31:0] wdata,
    input  wire        rvalid,
    input  wire [31:0] rdata,
    // ---- résultat ----
    output reg         fini,
    output reg         erreur
);
    localparam [21:0] NW = WORDS;
    localparam [1:0]  T_ATT = 2'd0, T_ECR = 2'd1, T_LEC = 2'd2, T_FIN = 2'd3;

    reg  [1:0]  st;
    reg  [21:0] a_req;                    // prochain mot à demander
    reg  [21:0] wa, ra;                   // prochain mot écrit / relu
    reg  [8:0]  reste;                    // mots de la rafale en cours pas encore passés
    reg         inv, relance;
    reg         cmp_v;
    reg  [31:0] cmp_d, cmp_e;

    function [31:0] motif;
        input [20:0] a;
        input        i;
        motif = {a[20:5] ^ 16'h5A3C, a[15:0] ^ 16'hC3A5} ^ {32{i}};
    endfunction

    wire [21:0] r_tot   = NW - a_req;
    wire [8:0]  n_raf   = (r_tot >= 22'd256) ? 9'd256 : r_tot[8:0];
    wire        libre   = ~req & (reste == 9'd0) & ~cmp_v;   // aucune rafale en cours, dernière comparaison faite

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= T_ATT; req <= 1'b0; we <= 1'b0; addr <= 21'd0; len <= 9'd1; wdata <= 32'd0;
            fini <= 1'b0; erreur <= 1'b0; a_req <= 22'd0; wa <= 22'd0; ra <= 22'd0; reste <= 9'd0;
            inv <= 1'b0; relance <= 1'b0; cmp_v <= 1'b0; cmp_d <= 32'd0; cmp_e <= 32'd0;
        end else begin
            if (go) relance <= 1'b1;
            if (ack) req <= 1'b0;
            // écriture : le mot demandé est présenté au cycle suivant
            if (wreq) begin wdata <= motif(wa[20:0], inv); wa <= wa + 22'd1; reste <= reste - 9'd1; end
            // lecture : comparaison au cycle suivant
            cmp_v <= rvalid;
            if (rvalid) begin cmp_d <= rdata; cmp_e <= motif(ra[20:0], inv); ra <= ra + 22'd1; reste <= reste - 9'd1; end
            // écrit « si égal : rien, sinon : erreur » : en simulation, un mot inconnu (X, capture hors de la fenêtre
            // de la puce) tombe dans le « sinon » et compte comme une erreur (même logique une fois synthétisé)
            if (cmp_v) begin
                if (cmp_d == cmp_e) ;
                else erreur <= 1'b1;
            end

            if (libre && (relance || (st == T_ATT && sd_pret))) begin
                if (sd_pret) begin                                  // (re)départ
                    st <= T_ECR; a_req <= 22'd0; wa <= 22'd0; ra <= 22'd0;
                    fini <= 1'b0; erreur <= 1'b0; relance <= 1'b0;
                    if (st != T_ATT) inv <= ~inv;
                end
            end else if (libre) begin
                case (st)
                    T_ECR, T_LEC:
                        if (a_req != NW) begin
                            req <= 1'b1; we <= (st == T_ECR); addr <= a_req[20:0]; len <= n_raf;
                            reste <= n_raf; a_req <= a_req + {13'd0, n_raf};
                        end else if (st == T_ECR) begin
                            st <= T_LEC; a_req <= 22'd0;
                        end else begin
                            st <= T_FIN; fini <= 1'b1;
                        end
                    default: ;
                endcase
            end
        end
    end
endmodule
