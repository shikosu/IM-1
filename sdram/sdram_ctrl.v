// =============================================================================
//  sdram_ctrl.v : contrôleur de la SDRAM intégrée de la Tang Nano 20K (phase M3, rapport 08)
// =============================================================================
//  Puce : EtronTech EM638325, 64 Mbit = 2M mots de 32 bits = 4 banques x 2048 lignes x 256 colonnes.
//  Ce contrôleur est écrit « from scratch » d'après la fiche de la puce (rapport 08 §3.1, §3.3).
//
//  Choix (rapport 08, décisions du 05/12/2026) :
//    - une seule requête à la fois, un mot de 16 bits par requête, pas de rafale (BL = 1) ;
//    - horloge SDRAM = horloge du CPU (25,2 MHz), l'horloge envoyée à la puce est l'INVERSE de clk
//      (c'est le sommet qui l'inverse : voir sdt_top.v) ;
//    - accès avec auto-précharge : la ligne se referme toute seule après chaque accès.
//
//  Adresse (mot de 16 bits, 22 bits) :
//      bit :  21 ........... 11 | 10  9 | 8 ......... 1 | 0
//             ligne (11 bits)    | banque | colonne (8)   | moitié (0 = bits [15:0], 1 = bits [31:16])
//
//  Protocole côté CPU (qui sera branché à d_ready en phase M5) :
//    - `req` = IMPULSION d'un cycle, accompagnée de req_we, req_addr, req_wdata (valables ce cycle-là) ;
//    - `busy` monte au front qui suit l'impulsion et retombe quand l'accès est fini ;
//    - une lecture rend sa donnée dans `rdata`, valide dès que `busy` est retombé et stable jusqu'à la
//      lecture suivante ;
//    - une requête envoyée avant la fin de l'initialisation (ou pendant un rafraîchissement) est
//      MÉMORISÉE et servie dès que possible : le CPU n'a qu'à attendre `busy`.
//    - on n'envoie PAS de `req` tant que busy = 1 (la requête serait ignorée).
//
//  Réglage de la lecture : `rd_extra` ajoute 0 à 3 cycles à l'instant où la donnée est échantillonnée.
//  C'est le réglage de phase du rapport 08 §10 : en sommet de test, le banc d'essai le balaie tout seul.
//
//  Aucune primitive Gowin ici : ce module se simule directement avec Icarus.
// =============================================================================
module im1r_sdram #(
    parameter integer CLK_HZ       = 25_200_000,
    parameter integer CAS_LAT      = 2,          // 2 ou 3 (tCK minimal de la puce : 10 ns à CL = 2)
    parameter integer SDCLK_INV    = 1,          // 1 : la puce reçoit ~clk ; 0 : la puce reçoit clk
    // Délais de la puce, grade -7 de la fiche EM638325 Rev 1.4 (en picosecondes). Le -6 est plus rapide :
    // prendre le -7 est donc sûr pour les deux.
    parameter integer TRC_PS       = 70_000,     // ACTIVE -> ACTIVE (même banque) et REFRESH -> commande
    parameter integer TRAS_PS      = 49_000,     // ACTIVE -> PRECHARGE
    parameter integer TRCD_PS      = 21_000,     // ACTIVE -> READ/WRITE
    parameter integer TRP_PS       = 21_000,     // PRECHARGE -> commande
    parameter integer TWR_CLK      = 2,          // dernière donnée écrite -> PRECHARGE (en cycles)
    parameter integer TMRD_CLK     = 2,          // MODE REGISTER SET -> commande (en cycles)
    parameter integer TAC_PS       = 6_000,      // front d'horloge de la puce -> donnée valide (CL = 2)
    parameter integer RD_MARGIN_PS = 3_000,      // marge de lecture : établissement des bascules d'entrée + plots
    parameter integer INIT_US      = 250,        // attente de mise en route (la fiche demande >= 200 us)
    parameter integer REF_PS       = 14_000_000, // période de rafraîchissement : 64 ms / 4096 = 15,625 us, moins 10 %
    parameter integer INIT_REFS    = 8           // nombre de rafraîchissements de l'initialisation (la fiche : >= 2)
) (
    input  wire        clk,
    input  wire        rst_n,
    // ---------------- côté CPU ----------------
    input  wire        req,
    input  wire        req_we,
    input  wire [21:0] req_addr,
    input  wire [15:0] req_wdata,
    output reg         busy,
    output reg  [15:0] rdata,
    output reg         init_done,
    input  wire [1:0]  rd_extra,
    // ---------------- côté puce ----------------
    output wire        sd_cke,
    output reg         sd_cs_n,
    output reg         sd_ras_n,
    output reg         sd_cas_n,
    output reg         sd_we_n,
    output reg  [10:0] sd_addr,
    output reg  [1:0]  sd_ba,
    output reg  [3:0]  sd_dqm,
    input  wire [31:0] sd_dq_i,
    output reg  [31:0] sd_dq_o,
    output reg         sd_dq_oe
);
    // ---------------- Délais convertis en cycles (arrondis vers le haut) ----------------
    localparam integer PERIOD_PS = 1_000_000_000 / (CLK_HZ / 1000);          // 25,2 MHz -> 39 682 ps
    localparam integer T_RC   = (TRC_PS  + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer T_RAS  = (TRAS_PS + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer T_RCD0 = (TRCD_PS + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer T_RCD  = (T_RCD0 < 1) ? 1 : T_RCD0;                  // au moins 1 cycle entre ACTIVE et READ
    localparam integer T_RP   = (TRP_PS  + PERIOD_PS - 1) / PERIOD_PS;
    localparam integer INIT_CYC = (INIT_US * 1_000_000) / PERIOD_PS + 1;
    localparam integer REF_CYC  = REF_PS / PERIOD_PS;                       // arrondi vers le BAS : on rafraîchit plus tôt
    // Cycle d'échantillonnage de la lecture, compté depuis le cycle de la commande READ.
    //   La commande part d'un front de clk (+ retard de sortie). La puce la prend :
    //     - horloge INVERSÉE : au front montant de la puce = milieu du cycle, soit T/2 plus tard ;
    //     - horloge non inversée : le front de la puce tombe avant que la commande soit stable, elle est prise
    //       au front suivant, soit T plus tard.
    //   La donnée sort CL x T + tAC après ce front de la puce, et on l'échantillonne sur un front de clk,
    //   avec une marge RD_MARGIN_PS. Valable tant que la fenêtre de donnée valide (T + tOH - tAC) contient
    //   un front de clk : vrai jusqu'à environ 50 MHz avec l'horloge inversée. Au-delà, il faut décaler la
    //   phase de l'horloge de la puce avec une PLL (rapport 08 §10).
    localparam integer PHASE_PS = (SDCLK_INV != 0) ? (PERIOD_PS / 2) : PERIOD_PS;
    localparam integer RD_S     = CAS_LAT + (PHASE_PS + TAC_PS + RD_MARGIN_PS + PERIOD_PS - 1) / PERIOD_PS;
    // Registre de mode : A2-A0 = 000 (BL = 1), A3 = 0 (séquentiel), A6-A4 = CL, A9 = 0, reste 0.
    localparam [10:0] MODE_REG = (CAS_LAT == 3) ? 11'h030 : 11'h020;

    // Une commande = {RAS#, CAS#, WE#} avec CS# = 0 (fiche, table des commandes).
    localparam [2:0] CMD_NOP = 3'b111, CMD_ACT = 3'b011, CMD_READ = 3'b101, CMD_WRITE = 3'b100,
                     CMD_PRE = 3'b010, CMD_REF = 3'b001, CMD_MRS = 3'b000;

    // ---------------- États ----------------
    localparam [3:0] S_INIT = 4'd0,   // attente de mise en route
                     S_PALL = 4'd1,   // PRECHARGE ALL
                     S_IREF = 4'd2,   // rafraîchissements d'initialisation
                     S_MRS  = 4'd3,   // MODE REGISTER SET
                     S_IDLE = 4'd4,
                     S_ACC  = 4'd5,   // accès en cours (compteur t)
                     S_WAIT = 4'd6;   // attente de wcnt cycles puis état wnext

    reg [3:0]  st, wnext;
    reg [15:0] cnt;                   // attente d'initialisation ; compteur t d'un accès
    reg [15:0] wcnt;
    reg [3:0]  irefs;
    reg [15:0] ref_acc;               // cycles écoulés depuis le dernier rafraîchissement dû
    reg        pending, p_we;
    reg [21:0] p_addr;
    reg [15:0] p_wdata;

    assign sd_cke = 1'b1;

    wire ref_due = init_done && (ref_acc >= REF_CYC);

    // Durées des accès (compteur t, voir le calcul détaillé dans le rapport) : le prochain ACTIVE part
    // au plus tôt un cycle après la fin de l'état S_ACC.
    //   écriture : ACTIVE -> ACTIVE >= max(tRC, tRAS + tRP, (tRCD + tWR + tRP))
    //   lecture  : idem avec (tRCD + 1 + tRP), mais jamais avant l'échantillonnage de la donnée
    localparam integer MAXA  = (T_RC > T_RAS + T_RP) ? T_RC : (T_RAS + T_RP);
    localparam integer ENDW0 = T_RCD + TWR_CLK + T_RP;
    localparam integer ENDR0 = T_RCD + 1 + T_RP;
    localparam integer ENDW1 = (MAXA > ENDW0) ? MAXA : ENDW0;
    localparam integer ENDR1 = (MAXA > ENDR0) ? MAXA : ENDR0;
    localparam integer T_END_W = ENDW1 - 1;
    localparam integer T_END_R = ENDR1 - 1;

    // Attente générique après une commande émise à ce front : la commande suivante part N fronts plus tard.
    //   N <= 1 : tout de suite (état suivant) ; N >= 2 : S_WAIT pendant N - 2 fronts.
    task go_after;
        input [3:0]  next;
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

    wire [1:0] bank = p_addr[10:9];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_INIT; wnext <= S_IDLE; cnt <= 16'd0; wcnt <= 16'd0; irefs <= 4'd0;
            ref_acc <= 16'd0; pending <= 1'b0; p_we <= 1'b0; p_addr <= 22'd0; p_wdata <= 16'd0;
            busy <= 1'b0; rdata <= 16'd0; init_done <= 1'b0;
            sd_cs_n <= 1'b0; sd_ras_n <= 1'b1; sd_cas_n <= 1'b1; sd_we_n <= 1'b1;
            sd_addr <= 11'd0; sd_ba <= 2'd0; sd_dqm <= 4'hF; sd_dq_o <= 32'd0; sd_dq_oe <= 1'b0;
        end else begin
            // ---- valeurs par défaut de chaque cycle : NOP, bus de données relâché ----
            put_cmd(CMD_NOP);
            sd_dq_oe <= 1'b0;
            if (init_done) sd_dqm <= 4'h0;

            // ---- mémorisation d'une requête (valable à tout moment, même pendant l'initialisation) ----
            if (req && !busy) begin
                pending <= 1'b1; busy <= 1'b1;
                p_we <= req_we; p_addr <= req_addr; p_wdata <= req_wdata;
            end

            // ---- compteur de rafraîchissement : ne tourne qu'après l'initialisation ----
            //  (un rafraîchissement émis en S_IDLE le diminue de REF_CYC : voir plus bas)
            if (init_done && ref_acc != 16'hFFFF) ref_acc <= ref_acc + 16'd1;

            case (st)
                // ============ Initialisation ============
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
                    init_done <= 1'b1;                           // vrai dès le front qui émet MRS ; les commandes
                end                                              // suivantes attendent tMRD (go_after)

                // ============ Repos ============
                S_IDLE: begin
                    if (ref_due) begin
                        put_cmd(CMD_REF);
                        ref_acc <= ref_acc - REF_CYC + 16'd1;    // +1 : ce front compte aussi
                        go_after(S_IDLE, T_RC);
                    end else if (pending) begin
                        put_cmd(CMD_ACT); sd_addr <= p_addr[21:11]; sd_ba <= bank;
                        cnt <= 16'd1; st <= S_ACC;
                    end
                end

                // ============ Accès : cnt = nombre de fronts écoulés depuis l'ACTIVE ============
                S_ACC: begin
                    cnt <= cnt + 16'd1;
                    // commande READ ou WRITE avec auto-précharge (A10 = 1), colonne = p_addr[8:1]
                    if (cnt == T_RCD) begin
                        sd_addr <= {3'b100, p_addr[8:1]}; sd_ba <= bank;
                        if (p_we) begin
                            put_cmd(CMD_WRITE);
                            sd_dq_o  <= {p_wdata, p_wdata};
                            sd_dq_oe <= 1'b1;
                            sd_dqm   <= p_addr[0] ? 4'b0011 : 4'b1100;   // 1 = octet masqué
                        end else begin
                            put_cmd(CMD_READ);
                            sd_dqm <= 4'h0;
                        end
                    end
                    // échantillonnage de la donnée lue
                    if (!p_we && cnt == T_RCD + RD_S + rd_extra)
                        rdata <= p_addr[0] ? sd_dq_i[31:16] : sd_dq_i[15:0];
                    // fin de l'accès
                    if (p_we ? (cnt >= T_END_W) : (cnt >= T_END_R && cnt >= T_RCD + RD_S + rd_extra)) begin
                        busy <= 1'b0; pending <= 1'b0; st <= S_IDLE;
                    end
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
endmodule
