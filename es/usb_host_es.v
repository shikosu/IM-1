// =============================================================================
//  usb_host_es.v : hôte USB low-speed ET full-speed, 2 ports, pour la CARTE E/S (rapport 15, étapes 5 et 6)
// =============================================================================
//  FICHIER ÉCRIT À LA MAIN (il remplace usb_kbd_es.v, qui était généré à partir de im1_ref.v : l'hôte de la carte CPU
//  reste low-speed à 12 MHz et n'est plus utilisé quand REMOTE_MASK[0] = 1).
//
//  Horloge : 48 MHz (rPLL de la carte E/S, 27 MHz × 16 / 9).
//      full-speed : 12 Mbit/s = 4 cycles par bit        low-speed : 1,5 Mbit/s = 32 cycles par bit
//
//  Modules :
//    im1es_uphy    couche 1 : PHY. Un seul module pour les deux vitesses (entrée « fs »).
//    im1es_uxact   couche 2-3 : jetons, paquets de données (CRC5, CRC16), handshakes ; SOF en full-speed ;
//                  étape 6 : OUT avec données (CRC16 calculé avant l'envoi)
//    im1es_uport   couche 4 : détection de la vitesse, reset du bus, énumération, classification, clavier ;
//                  étape 6 : lit la configuration en entier, trouve les endpoints bulk de la clé, la configure ;
//                  Irchystem : souris, et passage des rapports entiers (clavier et souris) au domaine du bus
//    im1es_ubot    étape 6 : clé configurée → protocole BOT (CBW / données / CSW) + commandes SCSI, lecture de secteurs
//    im1es_uhost   un port complet = PHY + transactions + contrôleur de port + moteur BOT (qui prend la main quand la clé est prête)
//    im1es_uarb    arbitre « un seul clavier / une seule clé / une seule souris pour les deux ports »
//
//  États de ligne :  low-speed  J = (D+ 0, D- 1)  K = (D+ 1, D- 0)
//                    full-speed J = (D+ 1, D- 0)  K = (D+ 0, D- 1)         SE0 = (0, 0) dans les deux cas
// =============================================================================
`timescale 1ns/1ps

// =============================================================================
// 1. PHY
// =============================================================================
//  Émission : SYNC (0x80, LSB en premier) + octets tx_byte (tx_len octets), NRZI + bit stuffing, puis EOP
//  (2 bits SE0 + 1 bit J) et relâchement de la ligne. Keep-alive (low-speed) : EOP seul. Reset du bus : SE0 tant que
//  bus_reset = 1.
//  Réception : synchro 2 bascules, « PLL numérique » (phase remise à 0 à chaque transition J↔K, échantillon au milieu
//  du bit), décodage NRZI, retrait des bits de stuffing, vérification du SYNC, fin sur SE0. Les octets (PID compris,
//  SYNC exclu) sont écrits un par un via rx_we / rx_widx / rx_wbyte ; au plus 67 octets (PID + 64 + CRC16).
module im1es_uphy (
    input  wire       clk,              // 48 MHz
    input  wire       rst_n,
    input  wire       fs,               // 1 = full-speed (4 cycles par bit), 0 = low-speed (32 cycles par bit)
    // broches (le 3-états est fait dans le sommet)
    input  wire       dp_i, dm_i,
    output reg        dp_o, dm_o,
    output reg        oe,
    // émission
    input  wire       tx_go,            // impulsion : envoyer tx_len octets
    input  wire [6:0] tx_len,
    output wire [6:0] tx_idx,           // index de l'octet demandé
    input  wire [7:0] tx_byte,          // = tampon[tx_idx]
    input  wire       eop_go,           // impulsion : keep-alive (EOP seul)
    input  wire       bus_reset,        // niveau : SE0 forcé
    output wire       tx_busy,
    // réception
    output wire       rx_active,
    output reg        rx_we,
    output reg  [6:0] rx_widx,
    output reg  [7:0] rx_wbyte,
    output reg        rx_done,          // impulsion : paquet terminé
    output reg  [6:0] rx_len,           // nombre d'octets reçus (PID compris)
    output reg        rx_err,           // erreur de stuffing / SYNC / longueur
    // état de la ligne (synchronisé)
    output wire       raw_dp, raw_dm,
    output wire       line_se0
);
    localparam [6:0] MAXRX = 7'd67;

    // ---------------- Synchronisation des entrées ----------------
    reg [1:0] dp_s, dm_s;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin dp_s <= 2'b00; dm_s <= 2'b00; end
        else begin dp_s <= {dp_s[0], dp_i}; dm_s <= {dm_s[0], dm_i}; end
    end
    assign raw_dp = dp_s[1];
    assign raw_dm = dm_s[1];
    wire is_j   = fs ? ( dp_s[1] & ~dm_s[1]) : (~dp_s[1] &  dm_s[1]);
    wire is_k   = fs ? (~dp_s[1] &  dm_s[1]) : ( dp_s[1] & ~dm_s[1]);
    wire is_se0 = ~dp_s[1] & ~dm_s[1];
    assign line_se0 = is_se0;
    wire [4:0] bpm1 = fs ? 5'd3 : 5'd31;           // longueur d'un bit, moins 1, en cycles

    // ================= ÉMISSION =================
    localparam [1:0] T_IDLE = 2'd0, T_DATA = 2'd1, T_EOP = 2'd2;
    reg [1:0] tst;
    reg [4:0] tph;              // phase dans le bit
    reg       lvl_j;            // niveau NRZI courant : 1 = J, 0 = K
    reg [7:0] tsh;              // octet en cours d'émission
    reg [2:0] tbit;             // bit suivant de tsh
    reg [6:0] tbyte;            // index du prochain octet à charger
    reg [6:0] tlen;
    reg       have_bits;        // il reste des bits de données
    reg [2:0] ones;             // nombre de 1 consécutifs (stuffing)
    reg [1:0] eop_slot;         // 0, 1 : SE0 ; 2 : J
    assign tx_busy = (tst != T_IDLE) | bus_reset;
    assign tx_idx  = tbyte;
    // niveau de D+ pour que la ligne CHANGE d'état (J↔K) / RESTE dans son état ; D- est toujours l'inverse
    wire dp_chg  = (~lvl_j) == fs;
    wire dp_stay = ( lvl_j) == fs;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tst <= T_IDLE; tph <= 5'd0; lvl_j <= 1'b1; tsh <= 8'd0; tbit <= 3'd0;
            tbyte <= 7'd0; tlen <= 7'd0; have_bits <= 1'b0; ones <= 3'd0; eop_slot <= 2'd0;
            dp_o <= 1'b0; dm_o <= 1'b1; oe <= 1'b0;
        end else if (bus_reset) begin
            tst <= T_IDLE; oe <= 1'b1; dp_o <= 1'b0; dm_o <= 1'b0;      // SE0 continu
        end else begin
            case (tst)
            T_IDLE: begin
                oe <= 1'b0; dp_o <= 1'b0; dm_o <= 1'b1;
                if (tx_go) begin
                    tst <= T_DATA; tph <= 5'd0; lvl_j <= 1'b1;   // la ligne part de J
                    tsh <= 8'h80; tbit <= 3'd0;                  // SYNC = 00000001 (LSB en 1er)
                    tbyte <= 7'd0; tlen <= tx_len; have_bits <= 1'b1; ones <= 3'd0;
                end else if (eop_go) begin
                    tst <= T_EOP; tph <= 5'd0; eop_slot <= 2'd0;
                end
            end
            T_DATA: begin
                tph <= (tph == bpm1) ? 5'd0 : tph + 5'd1;
                if (tph == 5'd0) begin
                    // Début d'un créneau de bit : on choisit le niveau de la ligne
                    if (ones == 3'd6) begin                    // bit de stuffing (un 0)
                        oe <= 1'b1; dp_o <= dp_chg; dm_o <= ~dp_chg;   // J→K ou K→J
                        lvl_j <= ~lvl_j; ones <= 3'd0;
                    end else if (have_bits) begin
                        if (tsh[tbit] == 1'b0) begin           // 0 : la ligne change
                            oe <= 1'b1; dp_o <= dp_chg; dm_o <= ~dp_chg;
                            lvl_j <= ~lvl_j; ones <= 3'd0;
                        end else begin                         // 1 : la ligne reste
                            oe <= 1'b1; dp_o <= dp_stay; dm_o <= ~dp_stay;
                            ones <= ones + 3'd1;
                        end
                        if (tbit == 3'd7) begin                // octet suivant
                            tbit <= 3'd0;
                            if (tbyte < tlen) begin tsh <= tx_byte; tbyte <= tbyte + 7'd1; end
                            else have_bits <= 1'b0;
                        end else tbit <= tbit + 3'd1;
                    end else begin                             // plus de bits : EOP
                        tst <= T_EOP; eop_slot <= 2'd0; tph <= 5'd0;
                        oe <= 1'b1; dp_o <= 1'b0; dm_o <= 1'b0;
                    end
                end
            end
            default: begin                                     // T_EOP : SE0, SE0, J
                oe <= 1'b1;
                if (eop_slot == 2'd2) begin dp_o <= fs; dm_o <= ~fs; end      // J
                else                  begin dp_o <= 1'b0; dm_o <= 1'b0; end   // SE0
                if (tph == bpm1) begin
                    if (eop_slot == 2'd2) tst <= T_IDLE;       // ligne relâchée ensuite
                    eop_slot <= eop_slot + 2'd1;
                end
                tph <= (tph == bpm1) ? 5'd0 : tph + 5'd1;
            end
            endcase
        end
    end

    // ================= RÉCEPTION =================
    localparam [1:0] R_IDLE = 2'd0, R_ACT = 2'd1, R_WAITJ = 2'd2;
    reg [1:0] rst_r;
    reg [4:0] rph;
    reg       last_j;           // dernier état J/K vu (pour détecter les transitions)
    reg       prev_j;           // niveau au bit précédent (décodage NRZI)
    reg [2:0] rones;
    reg [7:0] rsh;
    reg [2:0] rnb;              // bits dans rsh
    reg       got_sync;
    reg [6:0] rcnt;
    reg       rerr;
    assign rx_active = (rst_r != R_IDLE);
    wire [4:0] rmid = fs ? 5'd1 : 5'd16;            // échantillon au milieu du bit (la phase vaut 0 un cycle après la transition vue)

    wire       rbit  = (is_j == prev_j);            // NRZI : pas de changement = 1
    wire [7:0] rbyte = {rbit, rsh[7:1]};            // octet complété (LSB en premier)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rst_r <= R_IDLE; rph <= 5'd0; last_j <= 1'b1; prev_j <= 1'b1; rones <= 3'd0;
            rsh <= 8'd0; rnb <= 3'd0; got_sync <= 1'b0; rcnt <= 7'd0; rerr <= 1'b0;
            rx_we <= 1'b0; rx_widx <= 7'd0; rx_wbyte <= 8'd0; rx_done <= 1'b0;
            rx_len <= 7'd0; rx_err <= 1'b0;
        end else begin
            rx_we <= 1'b0; rx_done <= 1'b0;
            case (rst_r)
            R_IDLE:
                if (!oe && !bus_reset && is_k) begin       // premier K = début du SYNC
                    rst_r <= R_ACT; rph <= 5'd0; last_j <= 1'b0; prev_j <= 1'b1;
                    rones <= 3'd0; rnb <= 3'd0; got_sync <= 1'b0; rcnt <= 7'd0; rerr <= 1'b0;
                end
            R_ACT: begin
                // PLL numérique : chaque transition J↔K recale la phase
                if ((is_j || is_k) && (is_j != last_j)) rph <= 5'd0;
                else rph <= (rph == bpm1) ? 5'd0 : rph + 5'd1;
                if (is_j || is_k) last_j <= is_j;

                if (rph == rmid) begin                     // milieu du bit
                    if (is_se0) begin                      // EOP : fin du paquet
                        rst_r   <= R_WAITJ;
                        rx_done <= 1'b1;
                        rx_len  <= rcnt;
                        rx_err  <= rerr | ~got_sync | (rcnt == 7'd0);
                    end else begin
                        prev_j <= is_j;
                        if (rones == 3'd6) begin           // ce bit doit être un 0 de stuffing
                            if (rbit) rerr <= 1'b1;        // 7 « 1 » de suite : erreur
                            rones <= 3'd0;                 // on le jette
                        end else begin
                            rones <= rbit ? rones + 3'd1 : 3'd0;
                            rsh   <= rbyte;
                            rnb   <= rnb + 3'd1;
                            if (rnb == 3'd7) begin         // octet complet
                                if (!got_sync) begin
                                    if (rbyte == 8'h80) got_sync <= 1'b1;
                                    else rerr <= 1'b1;
                                end else if (rcnt == MAXRX) begin
                                    rerr <= 1'b1;          // paquet trop long
                                end else begin
                                    rx_we <= 1'b1; rx_widx <= rcnt; rx_wbyte <= rbyte;
                                    rcnt  <= rcnt + 7'd1;
                                end
                            end
                        end
                    end
                end
            end
            default:                                       // R_WAITJ : attendre le repos
                if (is_j || oe) rst_r <= R_IDLE;
            endcase
        end
    end
endmodule


// =============================================================================
// 2. Paquets et transactions
// =============================================================================
//  Commandes (x_cmd) :
//    0 SETUP : jeton SETUP + DATA0 (8 octets x_setup) → attend ACK
//    1 IN    : jeton IN → reçoit DATA0/DATA1 (CRC vérifié) puis envoie ACK, ou NAK/STALL
//    2 OUT0  : jeton OUT + DATA1 vide (étape de statut) → attend ACK
//    2 + x_out : jeton OUT + DATAx (x_dtog) de x_n octets (0..64, lus par x_ob_idx / x_ob_byte) + CRC16 → attend ACK, NAK ou STALL
//                (étape 6 : transferts BULK de la clé, le CBW de 31 octets)
//    3 MARK  : « repère de milliseconde » : low-speed = keep-alive (EOP seul) ; full-speed = paquet SOF (numéro de trame)
//  Résultats (x_res) : 0 ACK, 1 NAK, 2 STALL, 3 DATA0, 4 DATA1, 5 ERREUR
//  Les durées sont en BITS (donc ×4 en full-speed, ×32 en low-speed, comme le réclame la norme).
//  Le CRC16 d'un paquet reçu est calculé au fil de l'eau (un octet par rx_we) : résidu 0x800D attendu.
module im1es_uxact (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        fs,
    input  wire        x_go,
    input  wire [1:0]  x_cmd,
    input  wire [6:0]  x_addr,
    input  wire [3:0]  x_ep,
    input  wire [63:0] x_setup,        // octet 0 dans [7:0]
    input  wire        x_out,          // avec x_cmd = 2 : OUT avec données (au lieu de l'OUT vide du statut)
    input  wire [6:0]  x_n,            // nombre d'octets de données à envoyer
    input  wire        x_dtog,         // 0 : DATA0, 1 : DATA1
    output wire [6:0]  x_ob_idx,       // octet demandé (0 = premier octet de données)
    input  wire [7:0]  x_ob_byte,      // = octet n° x_ob_idx (lecture combinatoire)
    output reg         x_done,
    output reg  [2:0]  x_res,
    output reg  [6:0]  x_rlen,         // longueur des données reçues (0..64)
    input  wire [6:0]  x_rd_idx,
    output wire [7:0]  x_rd_byte,      // donnée reçue n° x_rd_idx
    output wire        x_busy,
    // vers le PHY
    output reg         tx_go,
    output reg  [6:0]  tx_len,
    input  wire [6:0]  tx_idx,
    output wire [7:0]  tx_byte,
    output reg         eop_go,
    input  wire        tx_busy,
    input  wire        rx_active,
    input  wire        rx_we,
    input  wire [6:0]  rx_widx,
    input  wire [7:0]  rx_wbyte,
    input  wire        rx_done,
    input  wire [6:0]  rx_len,
    input  wire        rx_err
);
    localparam [7:0] PID_OUT = 8'hE1, PID_IN = 8'h69, PID_SETUP = 8'h2D, PID_SOF = 8'hA5,
                     PID_DATA0 = 8'hC3, PID_DATA1 = 8'h4B,
                     PID_ACK = 8'hD2, PID_NAK = 8'h5A, PID_STALL = 8'h1E;
    localparam [2:0] RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2,
                     RES_DATA0 = 3'd3, RES_DATA1 = 3'd4, RES_ERR = 3'd5;

    // ---- CRC5 sur 11 bits (adresse + endpoint, ou numéro de trame), envoyés LSB en premier ----
    function [4:0] crc5_11;
        input [10:0] d;
        integer i; reg [4:0] c; reg fb;
        begin
            c = 5'h1F;
            for (i = 0; i < 11; i = i + 1) begin
                fb = d[i] ^ c[4];
                c  = {c[3:0], 1'b0} ^ (fb ? 5'h05 : 5'h00);
            end
            crc5_11 = c;
        end
    endfunction
    // ---- CRC16 : un octet de plus (LSB en premier) ----
    function [15:0] crc16_byte;
        input [15:0] c_in;
        input [7:0]  d;
        integer i; reg [15:0] c; reg fb;
        begin
            c = c_in;
            for (i = 0; i < 8; i = i + 1) begin
                fb = d[i] ^ c[15];
                c  = {c[14:0], 1'b0} ^ (fb ? 16'h8005 : 16'h0000);
            end
            crc16_byte = c;
        end
    endfunction
    function [7:0] rev8;
        input [7:0] b;
        rev8 = {b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]};
    endfunction

    // ---- Tampons ----
    reg [7:0] tbuf [0:11];             // jeton ou paquet SETUP à émettre (sans SYNC) : 11 octets au plus (DATA0 + 8 + CRC16)
    reg [7:0] rbuf [0:67];             // paquet reçu (PID compris) : 67 octets au plus
    reg        omode;                  // la transaction en cours est un OUT avec données (x_ob_byte)
    reg        odata;                  // ... et c'est le paquet de DONNÉES qui part (pas le jeton) : octets pris dans x_ob_byte
    reg  [6:0] on;                     // sa longueur
    reg [15:0] ocrc;                   // CRC16 de ces données
    reg  [6:0] ci;                     // index pendant le calcul du CRC
    reg        crc_run;
    // Octets du paquet : 0 = PID, 1..on = données, puis les 2 octets du CRC16 (complémenté, bit de poids fort en premier)
    wire [6:0] tx_i1 = tx_idx - 7'd1;
    assign x_ob_idx  = crc_run ? ci : tx_i1;
    assign tx_byte   = !odata        ? tbuf[tx_idx[3:0]] :
                       (tx_idx == 7'd0) ? tbuf[0] :
                       (tx_idx <= on)   ? x_ob_byte :
                       (tx_idx == on + 7'd1) ? rev8(~ocrc[15:8]) : rev8(~ocrc[7:0]);
    assign x_rd_byte = rbuf[x_rd_idx + 7'd1];
    reg [15:0] rcrc;                   // CRC16 courant du paquet reçu (sans le PID)

    always @(posedge clk) if (rx_we) rbuf[rx_widx] <= rx_wbyte;
    always @(posedge clk) if (rx_we) rcrc <= (rx_widx == 7'd0) ? 16'hFFFF : crc16_byte(rcrc, rx_wbyte);

    // ---- Durées en bits → en cycles (4 cycles par bit en full-speed, 32 en low-speed) ----
    wire [2:0]  sh     = fs ? 3'd2 : 3'd5;
    wire [12:0] t_gap  = (13'd4  << sh) - 13'd1;     // intervalle entre deux paquets de l'hôte : 4 bits
    wire [12:0] t_to   =  13'd24 << sh;              // pas de début de réponse en 24 bits : erreur
    wire [12:0] t_post = (13'd3  << sh) - 13'd1;     // délai inter-paquets après une réponse : ligne au repos + 3 bits

    // ---- Machine d'états ----
    localparam [3:0] X_IDLE = 4'd0, X_TOK = 4'd1, X_TOK_W = 4'd2, X_GAP = 4'd3,
                     X_DAT_W = 4'd5, X_RESP = 4'd6,
                     X_ACKGAP = 4'd8, X_ACK_W = 4'd9, X_KEEP_W = 4'd10, X_END = 4'd11,
                     X_POST = 4'd12, X_CRC = 4'd13;
    reg [3:0]  xs;
    reg [1:0]  cmd;
    reg [12:0] tmr;
    reg [6:0]  rl;
    reg        sent;                   // tx_go déjà donné, on attend la fin
    reg [3:0]  post_next;              // état après le délai inter-paquets
    reg [10:0] frame;                  // numéro de trame (SOF)
    integer    j;
    assign x_busy = (xs != X_IDLE);

    wire [10:0] tok_bits = (x_cmd == 2'd3) ? frame : {x_ep, x_addr};
    wire [4:0]  c5       = crc5_11(tok_bits);
    // CRC16 des 8 octets de la requête SETUP (calcul combinatoire)
    function [15:0] crc16_64;
        input [63:0] d;
        integer i; reg [15:0] c;
        begin
            c = 16'hFFFF;
            for (i = 0; i < 8; i = i + 1) c = crc16_byte(c, d[8*i +: 8]);
            crc16_64 = c;
        end
    endfunction
    wire [15:0] scrc = crc16_64(x_setup);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            xs <= X_IDLE; cmd <= 2'd0; tmr <= 13'd0; post_next <= X_END; rl <= 7'd0; frame <= 11'd0;
            sent <= 1'b0; x_done <= 1'b0; x_res <= RES_ERR; x_rlen <= 7'd0;
            tx_go <= 1'b0; tx_len <= 7'd0; eop_go <= 1'b0;
            omode <= 1'b0; odata <= 1'b0; on <= 7'd0; ocrc <= 16'hFFFF; ci <= 7'd0; crc_run <= 1'b0;
            for (j = 0; j < 12; j = j + 1) tbuf[j] <= 8'h00;
        end else begin
            x_done <= 1'b0; tx_go <= 1'b0; eop_go <= 1'b0;
            case (xs)
            X_IDLE: if (x_go) begin
                cmd <= x_cmd;
                omode <= 1'b0; odata <= 1'b0;
                if (x_cmd == 2'd2 && x_out) begin               // OUT avec données : on calcule d'abord le CRC16 (un octet par cycle)
                    omode <= 1'b1; on <= x_n; ocrc <= 16'hFFFF; ci <= 7'd0; crc_run <= 1'b1; xs <= X_CRC;
                end else
                if (x_cmd == 2'd3 && !fs) begin                 // low-speed : keep-alive
                    eop_go <= 1'b1; sent <= 1'b1; xs <= X_KEEP_W;
                end else begin
                    // Jeton : PID, {ep[0], addr}, {~CRC5 MSB en 1er, ep[3:1]}  (SOF : PID A5, numéro de trame sur 11 bits)
                    tbuf[0] <= (x_cmd == 2'd0) ? PID_SETUP : (x_cmd == 2'd1) ? PID_IN :
                               (x_cmd == 2'd3) ? PID_SOF : PID_OUT;
                    tbuf[1] <= tok_bits[7:0];
                    tbuf[2] <= {~c5[0], ~c5[1], ~c5[2], ~c5[3], ~c5[4], tok_bits[10:8]};
                    tx_len <= 7'd3; tx_go <= 1'b1; sent <= 1'b1;
                    if (x_cmd == 2'd3) begin frame <= frame + 11'd1; xs <= X_KEEP_W; end
                    else xs <= X_TOK_W;
                end
            end
            X_CRC: begin                                        // CRC16 des x_n octets de données, puis le jeton OUT
                if (ci == on) begin
                    crc_run <= 1'b0;
                    tbuf[0] <= PID_OUT; tbuf[1] <= tok_bits[7:0];
                    tbuf[2] <= {~c5[0], ~c5[1], ~c5[2], ~c5[3], ~c5[4], tok_bits[10:8]};
                    tx_len <= 7'd3; tx_go <= 1'b1; sent <= 1'b1; xs <= X_TOK_W;
                end else begin
                    ocrc <= crc16_byte(ocrc, x_ob_byte); ci <= ci + 7'd1;
                end
            end
            X_TOK_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) begin
                    tmr <= 13'd0;
                    xs  <= (cmd == 2'd1) ? X_RESP : X_GAP;
                end
            end
            X_GAP: begin                        // intervalle entre paquets
                tmr <= tmr + 13'd1;
                if (tmr == t_gap) begin
                    if (cmd == 2'd0) begin      // DATA0 + 8 octets + CRC16
                        tbuf[0] <= PID_DATA0;
                        for (j = 0; j < 8; j = j + 1) tbuf[1+j] <= x_setup[8*j +: 8];
                        tbuf[9]  <= rev8(~scrc[15:8]);   // ~CRC, bit de poids fort en premier
                        tbuf[10] <= rev8(~scrc[7:0]);
                        tx_len <= 7'd11; tx_go <= 1'b1; sent <= 1'b1; xs <= X_DAT_W;
                    end else if (omode) begin   // OUT avec données : PID, x_n octets de x_ob_byte, CRC16
                        tbuf[0] <= x_dtog ? PID_DATA1 : PID_DATA0; odata <= 1'b1;
                        tx_len <= on + 7'd3; tx_go <= 1'b1; sent <= 1'b1; xs <= X_DAT_W;
                    end else begin              // OUT0 : DATA1 vide, CRC16(∅) → 00 00
                        tbuf[0] <= PID_DATA1; tbuf[1] <= 8'h00; tbuf[2] <= 8'h00;
                        tx_len <= 7'd3; tx_go <= 1'b1; sent <= 1'b1; xs <= X_DAT_W;
                    end
                end
            end
            X_DAT_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) begin tmr <= 13'd0; xs <= X_RESP; end
            end
            X_RESP: begin                       // attente de la réponse de l'appareil
                if (rx_done) begin
                    rl <= rx_len; tmr <= 13'd0; xs <= X_POST; post_next <= X_END;
                    if (rx_err || (rbuf[0][3:0] != ~rbuf[0][7:4])) x_res <= RES_ERR;
                    else if (rbuf[0] == PID_NAK)   x_res <= RES_NAK;
                    else if (rbuf[0] == PID_STALL) x_res <= RES_STALL;
                    else if (cmd != 2'd1)          x_res <= (rbuf[0] == PID_ACK) ? RES_ACK : RES_ERR;
                    else if ((rbuf[0] == PID_DATA0 || rbuf[0] == PID_DATA1) && rx_len >= 7'd3) begin
                        if (rcrc == 16'h800D) begin     // CRC16 juste : on acquittera
                            x_rlen <= rx_len - 7'd3;
                            x_res  <= (rbuf[0] == PID_DATA0) ? RES_DATA0 : RES_DATA1;
                            post_next <= X_ACKGAP;
                        end else x_res <= RES_ERR;      // pas d'ACK : l'appareil renverra
                    end else x_res <= RES_ERR;
                end else begin
                    tmr <= tmr + 13'd1;
                    if ((!rx_active && tmr >= t_to) || tmr == 13'd8191) begin
                        x_res <= RES_ERR; xs <= X_END;
                    end
                end
            end
            X_POST: begin                       // délai inter-paquets : ligne au repos + 3 bits
                if (rx_active) tmr <= 13'd0;
                else begin
                    tmr <= tmr + 13'd1;
                    if (tmr == t_post) begin tmr <= 13'd0; xs <= post_next; end
                end
            end
            X_ACKGAP: begin                     // le délai inter-paquets est déjà fait (X_POST)
                tmr <= tmr + 13'd1;
                if (tmr == 13'd11) begin
                    tbuf[0] <= PID_ACK; tx_len <= 7'd1; tx_go <= 1'b1; sent <= 1'b1;
                    xs <= X_ACK_W;
                end
            end
            X_ACK_W, X_KEEP_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) xs <= X_END;
            end
            default: begin                      // X_END
                x_done <= 1'b1; omode <= 1'b0; odata <= 1'b0; xs <= X_IDLE;
            end
            endcase
        end
    end
endmodule


// =============================================================================
// 3. Contrôleur de port : vitesse, reset, énumération, classification, clavier, souris
// =============================================================================
//  Étapes (sortie « step ») :
//    0 attente connexion : J stable CONNECT_MS (low-speed : D- tirée à 3,3 V ; full-speed : D+ tirée à 3,3 V)
//      → la vitesse de l'appareil est celle de ce J
//    1 reset du bus (SE0 RESET_MS, puis RESET_WAIT_MS d'attente)
//    2 GET_DESCRIPTOR(device, 8)     → taille des paquets de l'endpoint 0 (full-speed : 8, 16, 32 ou 64)
//    3 SET_ADDRESS(1) + ADDR_WAIT_MS
//    4 GET_DESCRIPTOR(configuration, 18) : configuration + 1er descripteur d'interface → CLASSE de l'appareil
//        classe 3 / sous-classe 1 / protocole 1   → CLAVIER   (dtype 1)
//        classe 8 / sous-classe 6 / protocole 0x50 → CLÉ USB   (dtype 2, stockage SCSI en mode BOT)
//        classe 3 / sous-classe 1 / protocole 2   → SOURIS    (dtype 3, et sou = 1 dès que ce port a le droit)
//        autre chose                                → « non géré » (dtype 3, sou = 0) : le port reste calme, step 10
//      Un seul clavier, une seule clé et une seule souris pour les DEUX ports : le 2e du même type est « non géré » (arbitre).
//   11 (clé et souris) GET_DESCRIPTOR(configuration entière) → endpoints : voir M_EPS (clé) et « Souris : recherche » plus bas
//    5 SET_CONFIGURATION(valeur du descripteur)
//    6 SET_PROTOCOL(boot) (clavier ; souris, STALL toléré)       7 SET_IDLE(0) (clavier et souris, STALL toléré)
//    8 clavier : scrutation IN adresse 1 / EP1 → événements {modificateurs, code} ; souris : IN adresse 1 / endpoint du descripteur
//    9 clé : configurée, prête (le dialogue SCSI viendra à l'étape 6)
//   10 appareil non géré (calme)
//  Un repère par milliseconde (keep-alive en low-speed, SOF en full-speed) quand le bus est libre.
//  3 erreurs de suite sur une transaction → retour à l'étape 1 (reset bus).
//  Hypothèse v1 du clavier (comme avant) : interface 0, endpoint 1.
//
//  Rapport boot du clavier (8 octets) : octet 0 = modificateurs, octets 2..7 = touches. Chaque touche PRÉSENTE
//  maintenant et ABSENTE du rapport précédent produit un événement {modificateurs, code} envoyé au domaine du bus
//  par poignée de main « toggle ». Un rapport contenant 0x01 (trop de touches) est ignoré.
//
//  Rapports entiers (souris et état des touches, contrat : rapport 01 d'Irchystem) : chaque rapport accepté, clavier ou souris, part
//  aussi EN ENTIER vers le domaine du bus (rp_data = les 8 octets de rep, rp_len = sa longueur, rp_sou = « c'est la souris », bascule rp_tgl) ; les compteurs
//  de la souris et la carte des touches sont calculés là-bas (im1es_entrees, es_ref.v), pas ici : ce domaine n'a que 1 ns de marge.
//  Rapport de souris : octet 0 = boutons, octet 1 = dx, octet 2 = dy, octet 3 (s'il existe) = molette (signés) ; moins de 3 octets : ignoré.
//  On ne redemande un rapport que quand le bus a acquitté le précédent : rep ne bouge pas pendant le passage, rien n'est perdu.
module im1es_uport #(
    parameter MS_TICKS      = 48000,   // cycles de 48 MHz par milliseconde
    parameter CONNECT_MS    = 100,
    parameter RESET_MS      = 50,
    parameter RESET_WAIT_MS = 10,
    parameter ADDR_WAIT_MS  = 2,
    parameter POLL_MS       = 10
) (
    input  wire        clk,
    input  wire        rst_n,
    // vers la couche transactions
    output reg         x_go,
    output reg  [1:0]  x_cmd,
    output reg  [6:0]  x_addr,
    output reg  [3:0]  x_ep,
    output reg  [63:0] x_setup,
    input  wire        x_done,
    input  wire [2:0]  x_res,
    input  wire [6:0]  x_rlen,
    output reg  [6:0]  x_rd_idx,
    input  wire [7:0]  x_rd_byte,       // = donnée n° x_rd_idx (lecture combinatoire)
    // vers le PHY
    output reg         bus_reset,
    output reg         fs,
    input  wire        raw_dp, raw_dm,
    input  wire        line_se0,
    // arbitres (un seul clavier, une seule clé, une seule souris pour les deux ports)
    output reg         want_kbd, want_dsk, want_sou,
    input  wire        own_kbd, own_dsk, own_sou,      // ce port a obtenu le droit
    input  wire        busy_kbd, busy_dsk, busy_sou,   // l'autre port l'a déjà
    // événements vers le domaine du bus (poignée de main toggle)
    output reg  [15:0] ev_data,
    output reg         ev_tgl,
    input  wire        ev_ack_tgl,            // venu du domaine du bus (non synchronisé)
    // rapports entiers vers le domaine du bus (même poignée de main)
    output wire [63:0] rp_data,               // octet 0 dans [7:0] ; fixe tant que le bus n'a pas acquitté
    output reg  [3:0]  rp_len,                // longueur du rapport en octets (15 : 15 ou plus) ; fixe comme rp_data
    output reg         rp_sou,                // 1 : rapport de la souris, 0 : du clavier
    output reg         rp_tgl,
    input  wire        rp_ack_tgl,            // venu du domaine du bus (non synchronisé)
    // état
    output reg  [3:0]  step,
    output reg  [1:0]  dtype,                 // 0 rien, 1 clavier, 2 clé, 3 non géré ou souris
    output reg         sou,                   // 1 : l'appareil de ce port est LA souris (droit obtenu)
    output wire        enumerated,            // clavier ou souris en scrutation, ou clé configurée
    output wire        connected,
    output reg         err_seen,              // au moins une erreur depuis le dernier reset bus
    // clé USB (étape 6) : la couche BOT prend la main quand la clé est configurée
    output wire        tick_o,                // 1 ms
    output wire        msc_run,               // 1 : c'est la couche BOT qui pilote la couche transactions
    output reg  [3:0]  ep_in, ep_out,         // endpoints bulk de la clé (ep_in : aussi l'endpoint interrupt de la souris)
    output reg  [6:0]  mpi, mpo,              // tailles de leurs paquets
    input  wire        bot_fatal              // erreur grave de la couche BOT : tout recommencer
);
    localparam [2:0] RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2,
                     RES_DATA0 = 3'd3, RES_DATA1 = 3'd4, RES_ERR = 3'd5;
    localparam [1:0] C_SETUP = 2'd0, C_IN = 2'd1, C_OUT0 = 2'd2, C_MARK = 2'd3;

    assign enumerated = (step == 4'd8) | (step == 4'd9);
    assign connected  = (step != 4'd0);

    // ---- Tick d'une milliseconde ----
    reg [15:0] mscnt;
    reg        tick;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin mscnt <= 16'd0; tick <= 1'b0; end
        else if (mscnt == MS_TICKS - 1) begin mscnt <= 16'd0; tick <= 1'b1; end
        else begin mscnt <= mscnt + 16'd1; tick <= 1'b0; end
    end
    assign tick_o = tick;

    // ---- Détection d'appareil : J full-speed (D+ haut, D- bas) ou J low-speed (D+ bas, D- haut), filtré ----
    // Compteur 0..63 qui monte quand la ligne est à ce J et descend sinon ; « filtré » = 32 atteint
    // (ignore les impulsions de moins de 32 cycles de 48 MHz, soit 0,67 µs).
    wire idle_fs = raw_dp & ~raw_dm;
    wire idle_ls = ~raw_dp & raw_dm;
    reg [5:0] jcf, jcl;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin jcf <= 6'd0; jcl <= 6'd0; end
        else begin
            if (idle_fs) begin if (jcf != 6'd63) jcf <= jcf + 6'd1; end else if (jcf != 6'd0) jcf <= jcf - 6'd1;
            if (idle_ls) begin if (jcl != 6'd63) jcl <= jcl + 6'd1; end else if (jcl != 6'd0) jcl <= jcl - 6'd1;
        end
    wire jf_fs = (jcf >= 6'd32);
    wire jf_ls = (jcl >= 6'd32);

    // ---- Synchronisation de l'acquittement venu du domaine du bus ----
    reg [1:0] ack_s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) ack_s <= 2'b00; else ack_s <= {ack_s[0], ev_ack_tgl};
    wire ev_busy = (ev_tgl != ack_s[1]);
    reg [1:0] rpa_s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) rpa_s <= 2'b00; else rpa_s <= {rpa_s[0], rp_ack_tgl};
    wire rp_busy = (rp_tgl != rpa_s[1]);

    // ---- Requêtes de contrôle (8 octets, octet 0 dans [7:0]) ----
    function [63:0] setup_of;
        input [3:0] s;
        input [7:0] cv;                                       // bConfigurationValue
        case (s)
            4'd2:    setup_of = 64'h0008_0000_0100_0680;      // 80 06 00 01 00 00 08 00   GET_DESCRIPTOR(device, 8)
            4'd3:    setup_of = 64'h0000_0000_0001_0500;      // 00 05 01 00 00 00 00 00   SET_ADDRESS(1)
            4'd4:    setup_of = 64'h0012_0000_0200_0680;      // 80 06 00 02 00 00 12 00   GET_DESCRIPTOR(configuration, 18)
            4'd5:    setup_of = {32'h0000_0000, 8'h00, cv, 16'h0900};   // 00 09 cv 00 00 00 00 00   SET_CONFIGURATION
            4'd6:    setup_of = 64'h0000_0000_0000_0B21;      // 21 0B 00 00 00 00 00 00   SET_PROTOCOL(boot)
            default: setup_of = 64'h0000_0000_0000_0A21;      // 21 0A 00 00 00 00 00 00   SET_IDLE(0)
        endcase
    endfunction
    function [6:0] wlen_of;                                   // longueur de l'étape données
        input [3:0] s;
        wlen_of = (s == 4'd2) ? 7'd8 : (s == 4'd4) ? 7'd18 : 7'd0;
    endfunction

    // ---- États ----
    localparam [4:0] M_CONN = 5'd0,  M_RST = 5'd1,  M_RSTW = 5'd2,  M_WAIT = 5'd3,
                     M_XWAIT = 5'd4, M_SETUP = 5'd5, M_ISS_DIN = 5'd6, M_ISS_SOUT = 5'd7,
                     M_ISS_SIN = 5'd8, M_CHECK = 5'd9, M_COPY = 5'd10, M_NEXT = 5'd11,
                     M_DONE = 5'd12, M_POLLW = 5'd13, M_POLL = 5'd14, M_PCOPY = 5'd15,
                     M_EVT = 5'd16, M_CLAIM = 5'd17, M_READY = 5'd18, M_EPS = 5'd19, M_RAP = 5'd20;
    localparam [1:0] P_SETUP = 2'd0, P_DIN = 2'd1, P_SOUT = 2'd2, P_SIN = 2'd3;

    reg [4:0]  ms;             // état courant
    reg [4:0]  nxt;            // état à rejoindre quand la transaction est finie
    reg [4:0]  after;          // état à rejoindre après une attente
    reg [1:0]  phase;          // étape du transfert de contrôle en cours
    reg [7:0]  cnt;            // compteur de millisecondes
    reg [7:0]  wait_ms;
    reg [1:0]  errc;           // erreurs consécutives
    reg [7:0]  nakc;           // NAK consécutifs
    reg        tog;            // DATA0/DATA1 attendu dans l'étape données
    reg [6:0]  got;            // octets de descripteur reçus
    reg [6:0]  mps;            // taille des paquets de l'endpoint 0
    reg        fs_cand;        // vitesse vue pendant l'attente de connexion
    reg [7:0]  dbuf [0:31];    // début du descripteur reçu (device : 8 octets, configuration : 18 octets, puis étape 11 : jusqu'à 32)
    reg [6:0]  pp;             // position du descripteur d'endpoint examiné (étape 6)
    reg        epi_ok, epo_ok; // endpoints bulk trouvés
    reg [2:0]  ek;             // étape de la lecture d'un descripteur d'endpoint
    reg [7:0]  e_len, e_typ, e_adr, e_atr, e_lo;
    wire [6:0] rp = pp + {4'd0, ek};
    wire [7:0] rb = dbuf[rp[4:0]];                        // octet lu (un seul multiplexeur)
    wire [6:0] e_mps = (rb != 8'd0 || e_lo > 8'd64 || e_lo == 8'd0) ? 7'd64 : e_lo[6:0];   // wMaxPacketSize (8..64, sinon 64)
    reg [7:0]  rep  [0:7];     // rapport reçu
    reg [7:0]  prev [0:5];     // touches du rapport précédent
    reg        ptog;           // DATA0/DATA1 attendu sur EP1
    reg [2:0]  ei;             // index de touche (génération des événements)
    reg [1:0]  disc;           // millisecondes de SE0 vues (déconnexion)
    // Souris : recherche de l'endpoint au fil de la copie (étape 11), un octet par cycle. Rien n'est relu dans dbuf : la configuration
    // d'une souris (34 octets, plus si le descripteur HID est long) ne tient pas dans ses 32 octets.
    reg        an_v;           // an_b contient un octet de la configuration
    reg [7:0]  an_b;
    reg [2:0]  an_k;           // place de cet octet dans son descripteur : 0 longueur, 1 type, 2 adresse, 3 attributs, 4 la suite
    reg [7:0]  an_r;           // octets qui restent dans ce descripteur, celui-ci compris (à partir de la place 1)
    reg        an_ep;          // descripteur d'endpoint
    reg        an_in;          // ... d'entrée
    reg [3:0]  an_num;         // ... son numéro
    reg        an_if;          // on est dans l'interface 0
    reg        an_fin;         // fin de l'interface 0, ou longueur impossible : on n'écoute plus
    integer    j;
    // step = 9 suffit : l'étape 9 commence avec ms = M_READY et dtype = 2, et on n'en sort que par go_reset ou unplug, qui changent step.
    // (Ne pas remettre ms et dtype ici : msc_run commande x_rd_idx, début du plus long chemin à 48 MHz.)
    assign msc_run = (step == 4'd9);
    assign rp_data = {rep[7], rep[6], rep[5], rep[4], rep[3], rep[2], rep[1], rep[0]};

    wire [6:0] dev_addr = (step <= 4'd3) ? 7'd0 : 7'd1;
    // Étape 11 (clé) : le descripteur de configuration en entier (wTotalLength, 32 octets au plus) pour y trouver les endpoints bulk
    // Étape 11 (souris) : pareil, 64 octets au plus (la longueur maximale d'un paquet, et got tient sur 7 bits)
    wire [6:0] cfg_max  = sou ? 7'd64 : 7'd32;
    wire [6:0] cfg_wlen = (dbuf[3] != 8'd0 || dbuf[2] > {1'b0, cfg_max}) ? cfg_max : dbuf[2][6:0];
    wire [6:0] wlen     = (step == 4'd11) ? cfg_wlen : wlen_of(step);
    wire [7:0] cpos = {1'b0, got} + {1'b0, x_rd_idx};          // position de l'octet reçu dans dbuf

    // Classe de l'appareil (descripteur d'interface = octets 9..17 de la configuration)
    wire ifc_ok  = (got >= 7'd18) && dbuf[9] == 8'h09 && dbuf[10] == 8'h04;
    wire is_kbd  = ifc_ok && dbuf[14] == 8'h03 && dbuf[15] == 8'h01 && dbuf[16] == 8'h01;
    wire is_sou  = ifc_ok && dbuf[14] == 8'h03 && dbuf[15] == 8'h01 && dbuf[16] == 8'h02;
    wire is_msc  = ifc_ok && dbuf[14] == 8'h08 && dbuf[15] == 8'h06 && dbuf[16] == 8'h50;
    wire mps_ok  = fs && (dbuf[7] == 8'd8 || dbuf[7] == 8'd16 || dbuf[7] == 8'd32 || dbuf[7] == 8'd64);

    // Touche n° ei du rapport : est-elle nouvelle ?
    wire [7:0] cur_code = rep[{1'b0, ei} + 4'd2];
    wire in_prev  = (cur_code == prev[0]) | (cur_code == prev[1]) | (cur_code == prev[2]) |
                    (cur_code == prev[3]) | (cur_code == prev[4]) | (cur_code == prev[5]);
    wire rollover = (rep[2] == 8'h01) | (rep[3] == 8'h01) | (rep[4] == 8'h01) |
                    (rep[5] == 8'h01) | (rep[6] == 8'h01) | (rep[7] == 8'h01);

    // Lancer une transaction, puis aller en « ret » quand elle est finie
    task issue;
        input [1:0] c; input [6:0] a; input [3:0] e; input [4:0] ret;
        begin
            x_cmd <= c; x_addr <= a; x_ep <= e; x_go <= 1'b1; nxt <= ret; ms <= M_XWAIT;
        end
    endtask
    // Attendre n millisecondes (avec repère à chaque ms), puis aller en « st »
    task wait_then;
        input [7:0] n; input [4:0] st;
        begin
            wait_ms <= n; cnt <= 8'd0; after <= st; ms <= M_WAIT;
        end
    endtask
    // Reset du bus (étape 1) : on lâche aussi les droits sur le clavier / la clé / la souris
    task go_reset;
        begin
            step <= 4'd1; cnt <= 8'd0; errc <= 2'd0; nakc <= 8'd0; ms <= M_RST;
            want_kbd <= 1'b0; want_dsk <= 1'b0; want_sou <= 1'b0; sou <= 1'b0; dtype <= 2'd0; mps <= 7'd8;
        end
    endtask
    // Appareil parti : retour à l'attente de connexion
    task unplug;
        begin
            step <= 4'd0; cnt <= 8'd0; ms <= M_CONN; fs <= 1'b0;
            want_kbd <= 1'b0; want_dsk <= 1'b0; want_sou <= 1'b0; sou <= 1'b0; dtype <= 2'd0; mps <= 7'd8;
        end
    endtask
    // Erreur : on recommence le transfert ; 3 erreurs de suite → reset du bus
    task fail;
        begin
            err_seen <= 1'b1;
            if (errc == 2'd2) go_reset;
            else begin errc <= errc + 2'd1; wait_then(8'd1, M_SETUP); end
        end
    endtask
    // NAK : on réessaie à la milliseconde suivante ; 100 NAK → reset du bus
    task nak_retry;
        input [4:0] st;
        begin
            if (nakc == 8'd100) begin err_seen <= 1'b1; go_reset; end
            else begin nakc <= nakc + 8'd1; wait_then(8'd1, st); end
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ms <= M_CONN; nxt <= M_CONN; after <= M_CONN; phase <= P_SETUP; cnt <= 8'd0;
            wait_ms <= 8'd1; errc <= 2'd0; nakc <= 8'd0; tog <= 1'b0; got <= 7'd0; mps <= 7'd8;
            fs_cand <= 1'b0; ptog <= 1'b0; ei <= 3'd0; disc <= 2'd0;
            pp <= 7'd0; ek <= 3'd0; e_len <= 8'd0; e_typ <= 8'd0; e_adr <= 8'd0; e_atr <= 8'd0; e_lo <= 8'd0; epi_ok <= 1'b0; epo_ok <= 1'b0; ep_in <= 4'd1; ep_out <= 4'd2; mpi <= 7'd64; mpo <= 7'd64;
            x_go <= 1'b0; x_cmd <= C_MARK; x_addr <= 7'd0; x_ep <= 4'd0; x_setup <= 64'd0;
            x_rd_idx <= 7'd0; bus_reset <= 1'b0; fs <= 1'b0; ev_data <= 16'd0; ev_tgl <= 1'b0;
            step <= 4'd0; dtype <= 2'd0; err_seen <= 1'b0; want_kbd <= 1'b0; want_dsk <= 1'b0;
            want_sou <= 1'b0; sou <= 1'b0; rp_sou <= 1'b0; rp_len <= 4'd0; rp_tgl <= 1'b0;
            an_v <= 1'b0; an_b <= 8'd0; an_k <= 3'd0; an_r <= 8'd0; an_ep <= 1'b0; an_in <= 1'b0; an_num <= 4'd0; an_if <= 1'b0; an_fin <= 1'b0;
            for (j = 0; j < 8; j = j + 1) rep[j]  <= 8'd0;
            for (j = 0; j < 6; j = j + 1) prev[j] <= 8'd0;
        end else begin
            x_go <= 1'b0;
            // Souris : premier endpoint INTERRUPT d'ENTRÉE de l'interface 0 → ep_in, epi_ok. M_COPY range un octet dans an_b, on l'examine
            // ici au cycle suivant (le chemin qui amène x_rd_byte est le plus long du port : aucune logique derrière lui).
            an_v <= 1'b0;
            if (an_v && !an_fin) begin
                if (an_k == 3'd0) begin
                    an_r <= an_b - 8'd1; an_k <= 3'd1;
                    if (an_b < 8'd2) an_fin <= 1'b1;
                end else begin
                    an_r <= an_r - 8'd1;
                    an_k <= (an_r == 8'd1) ? 3'd0 : (an_k == 3'd4) ? 3'd4 : an_k + 3'd1;
                end
                if (an_k == 3'd1) begin
                    an_ep <= (an_b == 8'h05);
                    if (an_b == 8'h04) begin an_if <= 1'b1; an_fin <= an_if; end      // 2e interface : fin
                end
                if (an_k == 3'd2) begin an_in <= an_b[7]; an_num <= an_b[3:0]; end
                if (an_k == 3'd3 && an_ep && an_in && an_b[1:0] == 2'b11 && !epi_ok) begin epi_ok <= 1'b1; ep_in <= an_num; end
            end
            case (ms)
            // ---------- Étape 0 : attendre un J stable ; sa polarité donne la vitesse ----------
            M_CONN: begin
                step <= 4'd0; bus_reset <= 1'b0;
                // Une milliseconde « J » compte +1, une non-J retire 4 (tolère jusqu'à 20 % de parasites)
                if (tick) begin
                    if (!(jf_fs | jf_ls)) cnt <= (cnt > 8'd3) ? cnt - 8'd4 : 8'd0;
                    else if (cnt == 8'd0 || fs_cand != jf_fs) begin fs_cand <= jf_fs; cnt <= 8'd1; end
                    else if (cnt == CONNECT_MS - 1) begin fs <= fs_cand; go_reset; end
                    else cnt <= cnt + 8'd1;
                end
            end
            // ---------- Étape 1 : reset du bus (SE0) puis attente ----------
            M_RST: begin
                bus_reset <= 1'b1;
                if (tick) begin
                    if (cnt == RESET_MS - 1) begin bus_reset <= 1'b0; ms <= M_RSTW; end
                    else cnt <= cnt + 8'd1;
                end
            end
            M_RSTW: begin
                err_seen <= 1'b0; step <= 4'd2;
                wait_then(RESET_WAIT_MS, M_SETUP);
            end
            // ---------- Attente de wait_ms millisecondes, repère à chaque ms ----------
            M_WAIT: if (tick) begin
                if (cnt == wait_ms - 1) issue(C_MARK, 7'd0, 4'd0, after);
                else begin cnt <= cnt + 8'd1; issue(C_MARK, 7'd0, 4'd0, M_WAIT); end
            end
            // ---------- Transaction en cours ----------
            M_XWAIT: if (x_done) ms <= nxt;
            // ---------- Transfert de contrôle ----------
            M_SETUP: begin
                x_setup <= (step == 4'd11) ? {8'h00, 1'b0, cfg_wlen, 48'h0000_0200_0680} : setup_of(step, dbuf[5]); got <= 7'd0; tog <= 1'b1; phase <= P_SETUP;
                if (sou && step == 4'd11) begin epi_ok <= 1'b0; an_k <= 3'd0; an_if <= 1'b0; an_fin <= 1'b0; end      // (re)commence la recherche
                issue(C_SETUP, dev_addr, 4'd0, M_CHECK);
            end
            M_ISS_DIN:  begin phase <= P_DIN;  issue(C_IN,   dev_addr, 4'd0, M_CHECK); end
            M_ISS_SOUT: begin phase <= P_SOUT; issue(C_OUT0, dev_addr, 4'd0, M_CHECK); end
            M_ISS_SIN:  begin phase <= P_SIN;  issue(C_IN,   dev_addr, 4'd0, M_CHECK); end
            M_CHECK: begin
                case (phase)
                P_SETUP:
                    if (x_res == RES_ACK) begin
                        errc <= 2'd0; nakc <= 8'd0;
                        ms <= (wlen != 7'd0) ? M_ISS_DIN : M_ISS_SIN;
                    end else fail;
                P_DIN:
                    if ((x_res == RES_DATA0 && !tog) || (x_res == RES_DATA1 && tog)) begin
                        errc <= 2'd0; nakc <= 8'd0; x_rd_idx <= 7'd0; ms <= M_COPY;
                    end else if (x_res == RES_DATA0 || x_res == RES_DATA1) ms <= M_ISS_DIN;  // doublon
                    else if (x_res == RES_NAK) nak_retry(M_ISS_DIN);
                    else fail;
                P_SOUT:
                    if (x_res == RES_ACK) begin errc <= 2'd0; nakc <= 8'd0; ms <= M_DONE; end
                    else if (x_res == RES_NAK) nak_retry(M_ISS_SOUT);
                    else fail;
                default: // P_SIN : statut = paquet DATA1 vide
                    if (x_res == RES_DATA1 && x_rlen == 7'd0) begin errc <= 2'd0; nakc <= 8'd0; ms <= M_DONE; end
                    else if (x_res == RES_STALL && (step == 4'd7 || (step == 4'd6 && sou))) ms <= M_DONE;   // SET_IDLE refusé (et SET_PROTOCOL par une souris) : toléré
                    else if (x_res == RES_NAK) nak_retry(M_ISS_SIN);
                    else fail;
                endcase
            end
            // Copie des octets du paquet dans dbuf (les 18 premiers octets de la réponse seulement)
            M_COPY: begin
                if (x_rd_idx < x_rlen) begin
                    if (cpos < 8'd32) dbuf[cpos[4:0]] <= x_rd_byte;
                    an_b <= x_rd_byte; an_v <= sou && (step == 4'd11);
                    x_rd_idx <= x_rd_idx + 7'd1;
                end else begin
                    got <= got + x_rlen; tog <= ~tog; ms <= M_NEXT;
                end
            end
            // Paquet court ou longueur atteinte → étape de statut, sinon IN suivant
            M_NEXT: ms <= (x_rlen < mps || got >= wlen) ? M_ISS_SOUT : M_ISS_DIN;
            // Transfert réussi : vérifications et étape suivante
            M_DONE: begin
                if (step == 4'd2) begin
                    if (!(dbuf[0] == 8'h12 && dbuf[1] == 8'h01)) fail;          // descripteur incohérent
                    else begin
                        mps <= mps_ok ? dbuf[7][6:0] : 7'd8;                    // low-speed : toujours 8
                        step <= 4'd3; ms <= M_SETUP;
                    end
                end else if (step == 4'd3) begin
                    step <= 4'd4; wait_then(ADDR_WAIT_MS, M_SETUP);             // l'adresse prend effet
                end else if (step == 4'd4) begin
                    if (!(dbuf[0] == 8'h09 && dbuf[1] == 8'h02)) fail;
                    else if (is_kbd) begin dtype <= 2'd1; ms <= M_CLAIM; end
                    else if (is_msc) begin dtype <= 2'd2; ms <= M_CLAIM; end
                    else if (is_sou) begin dtype <= 2'd3; ms <= M_CLAIM; end
                    else begin dtype <= 2'd3; step <= 4'd10; disc <= 2'd0; ms <= M_READY; end
                end else if (step == 4'd11 && sou) begin
                    if (epi_ok) begin step <= 4'd5; ms <= M_SETUP; end
                    else begin want_sou <= 1'b0; sou <= 1'b0; step <= 4'd10; disc <= 2'd0; ms <= M_READY; end   // pas d'endpoint interrupt d'entrée
                end else if (step == 4'd11) begin
                    pp <= 7'd18; ek <= 3'd0; epi_ok <= 1'b0; epo_ok <= 1'b0; ms <= M_EPS;       // cherche les endpoints bulk
                end else if (step == 4'd5) begin
                    if (dtype == 2'd2) begin step <= 4'd9; disc <= 2'd0; ms <= M_READY; end   // clé configurée
                    else begin step <= 4'd6; ms <= M_SETUP; end
                end else if (step == 4'd7) begin
                    step <= 4'd8; ptog <= 1'b0; disc <= 2'd0; cnt <= 8'd0; errc <= 2'd0;
                    for (j = 0; j < 6; j = j + 1) prev[j] <= 8'd0;
                    ms <= M_POLLW;
                end else begin
                    step <= step + 4'd1; ms <= M_SETUP;                         // 6 → 7
                end
            end
            // ---------- Droit sur le clavier / la clé / la souris (un seul de chaque pour les 2 ports) ----------
            M_CLAIM: begin
                if (dtype == 2'd1) begin
                    want_kbd <= 1'b1;
                    if (own_kbd) begin step <= 4'd5; ms <= M_SETUP; end
                    else if (busy_kbd) begin want_kbd <= 1'b0; dtype <= 2'd3; step <= 4'd10; disc <= 2'd0; ms <= M_READY; end
                end else if (dtype == 2'd2) begin
                    want_dsk <= 1'b1;
                    if (own_dsk) begin step <= 4'd11; ms <= M_SETUP; end
                    else if (busy_dsk) begin want_dsk <= 1'b0; dtype <= 2'd3; step <= 4'd10; disc <= 2'd0; ms <= M_READY; end
                end else begin                                                  // souris : dtype vaut déjà 3, sou ne monte qu'avec le droit
                    want_sou <= 1'b1;
                    if (own_sou) begin sou <= 1'b1; step <= 4'd11; ms <= M_SETUP; end
                    else if (busy_sou) begin want_sou <= 1'b0; step <= 4'd10; disc <= 2'd0; ms <= M_READY; end
                end
            end
            // ---------- Étapes 9 et 10 : calme, un repère par ms, on surveille le débranchement ----------
            // Clé configurée (dtype 2) : la couche BOT envoie les repères et les commandes ; ici on ne surveille que le débranchement
            // et l'erreur grave de la couche BOT (→ reset du bus et nouvelle énumération).
            M_READY: begin
                if (dtype == 2'd2 && bot_fatal) begin err_seen <= 1'b1; go_reset; end
                else if (tick) begin
                    if (line_se0) begin
                        if (disc == 2'd2) unplug;
                        else disc <= disc + 2'd1;
                    end else begin
                        disc <= 2'd0;
                        if (dtype != 2'd2) issue(C_MARK, 7'd0, 4'd0, M_READY);
                    end
                end
            end
            // Descripteurs d'endpoint de la configuration (octets 18 et suivants) : premiers endpoints BULK entrée / sortie.
            // Un octet lu par cycle (un seul multiplexeur sur dbuf) : longueur, type, adresse, attributs, taille (2 octets).
            M_EPS: begin
                ek <= ek + 3'd1;
                case (ek)
                3'd0: if ((pp + 7'd7) > got) ek <= 3'd7;                 // plus de descripteur complet : fin
                      else e_len <= rb;
                3'd1: begin e_typ <= rb; if (e_len < 8'd2) ek <= 3'd7; end
                3'd2: begin e_adr <= rb; if (e_typ == 8'h04) ek <= 3'd7; end   // interface suivante : fin
                3'd3: e_atr <= rb;
                3'd4: e_lo  <= rb;
                3'd5: begin                                              // rb = octet haut de wMaxPacketSize
                    if (e_typ == 8'h05 && e_atr[1:0] == 2'b10) begin     // endpoint bulk
                        if (e_adr[7]) begin
                            if (!epi_ok) begin epi_ok <= 1'b1; ep_in <= e_adr[3:0]; mpi <= e_mps; end
                        end else if (!epo_ok) begin epo_ok <= 1'b1; ep_out <= e_adr[3:0]; mpo <= e_mps; end
                    end
                    pp <= pp + e_len[6:0]; ek <= 3'd0;
                end
                default: begin                                           // fin de l'analyse
                    ek <= 3'd0;
                    if (epi_ok && epo_ok) begin step <= 4'd5; ms <= M_SETUP; end
                    else begin want_dsk <= 1'b0; dtype <= 2'd3; step <= 4'd10; disc <= 2'd0; ms <= M_READY; end   // pas de quoi dialoguer
                end
                endcase
            end
            // ---------- Étape 8 : scrutation du clavier ou de la souris toutes les POLL_MS ----------
            M_POLLW: if (tick) begin
                if (line_se0) begin                             // D+ et D- à 0 : débranché ?
                    if (disc == 2'd2) unplug;
                    else disc <= disc + 2'd1;
                end else begin
                    disc <= 2'd0;
                    if (cnt >= POLL_MS - 1 && !rp_busy) begin   // rp_busy : le bus n'a pas encore pris le rapport d'avant (jamais vu : il lui faut 0,2 µs)
                        cnt <= 8'd0; issue(C_IN, 7'd1, sou ? ep_in : 4'd1, M_POLL);
                    end else begin
                        cnt <= cnt + 8'd1; issue(C_MARK, 7'd0, 4'd0, M_POLLW);
                    end
                end
            end
            M_POLL: begin
                if (x_res == RES_DATA0 || x_res == RES_DATA1) begin
                    errc <= 2'd0;
                    if ((x_res == RES_DATA1) == ptog) begin      // bon toggle : nouveau rapport
                        ptog <= ~ptog; x_rd_idx <= 7'd0; ms <= M_PCOPY;
                    end else ms <= M_POLLW;                      // doublon ignoré
                end else if (x_res == RES_ERR) begin
                    err_seen <= 1'b1;
                    if (errc == 2'd2) go_reset;
                    else begin errc <= errc + 2'd1; ms <= M_POLLW; end
                end else ms <= M_POLLW;                          // NAK (rien de neuf) ou STALL
            end
            // Copie du rapport : 8 octets, ceux qui manquent valent 0
            M_PCOPY: begin
                rep[x_rd_idx[2:0]] <= (x_rd_idx < x_rlen) ? x_rd_byte : 8'h00;
                x_rd_idx <= x_rd_idx + 7'd1;
                if (x_rd_idx[2:0] == 3'd7) begin ei <= 3'd0; ms <= M_RAP; end
            end
            // Rapport entier vers le domaine du bus : la carte des touches y est à jour AVANT que l'événement KBD_DATA soit visible
            M_RAP: begin
                if (sou ? (x_rlen >= 7'd3) : !rollover) begin
                    rp_sou <= sou; rp_len <= (|x_rlen[6:4]) ? 4'd15 : x_rlen[3:0]; rp_tgl <= ~rp_tgl;
                end
                ms <= sou ? M_POLLW : M_EVT;
            end
            // Un événement par touche nouvelle, puis mémorisation du rapport
            M_EVT: begin
                if (rollover) ms <= M_POLLW;                     // « trop de touches » : ignoré
                else if (cur_code >= 8'h04 && !in_prev && ev_busy) begin
                    // on attend que le domaine du bus ait acquitté l'événement précédent
                end else begin
                    if (cur_code >= 8'h04 && !in_prev) begin
                        ev_data <= {rep[0], cur_code}; ev_tgl <= ~ev_tgl;
                    end
                    if (ei == 3'd5) begin
                        for (j = 0; j < 6; j = j + 1) prev[j] <= rep[j+2];
                        ms <= M_POLLW;
                    end
                    ei <= ei + 3'd1;
                end
            end
            default: ms <= M_CONN;
            endcase
        end
    end
endmodule


// =============================================================================
// 3b. Stockage de masse : protocole BOT (« Bulk-Only Transport ») et commandes SCSI — étape 6
// =============================================================================
//  Tourne quand le contrôleur de port a fini d'énumérer et de configurer la clé (en = 1) ; il pilote alors la couche
//  transactions à la place du contrôleur (c'est lui qui envoie le repère de milliseconde : SOF).
//
//  Un échange BOT = 3 phases, sur deux endpoints BULK (ep_out pour envoyer, ep_in pour recevoir) :
//    CBW (hôte → clé, 31 octets) : « USBC », étiquette (tag), longueur des données, sens, LUN 0, longueur et octets de la commande SCSI
//    données (selon la commande, dans le sens indiqué par le CBW)
//    CSW (clé → hôte, 13 octets) : « USBS », la même étiquette, résidu, état (0 = réussi, 1 = échec, 2 = erreur de protocole)
//  Chaque paquet bulk est DATA0 / DATA1 en alternance (un bit de « toggle » par endpoint, remis à 0 par SET_CONFIGURATION).
//
//  Commandes SCSI utilisées : TEST UNIT READY (00), REQUEST SENSE (03, 18 octets), READ CAPACITY(10) (25, 8 octets),
//  READ(10) (28, 1 secteur de 512 octets) ; étape 8 : WRITE(10) (2A, 1 secteur de 512 octets, phase de données hôte → clé).
//    Au branchement : attente 20 ms, puis TEST UNIT READY en boucle (REQUEST SENSE après un échec, 100 ms entre deux essais)
//    jusqu'à « prête » (aucun délai maximal : un lecteur de cartes sans carte reste « présent, pas prêt »), puis READ CAPACITY.
//    Si la taille des blocs n'est pas 512 : erreur 7, on ne prête pas la clé. Prête → ready = 1.
//  Erreurs fatales (STALL, trois erreurs de transfert de suite, CSW faux, délai de 5 s dépassé) : impulsion fatal → le contrôleur de
//  port remet le bus à zéro et ré-énumère la clé (c'est la « récupération » la plus sûre : elle remet aussi l'appareil à zéro).
//  Une commande qui échoue sans erreur de protocole (CSW d'état 1) est suivie d'un REQUEST SENSE : code 5, clé de détresse dans sense.
//
//  Codes d'erreur (err_code) : 00 aucune, 02 clé perdue, 03 STALL, 04 CSW invalide / erreur de protocole,
//    05 commande SCSI échouée (sense = « sense key »), 06 erreur de transfert USB (3 essais), 07 blocs de ≠ 512 octets,
//    08 clé pas prête (REQUEST SENSE en cours), 09 délai dépassé.
//
//  Étape 8 : WRITE(10). Les 256 mots du secteur à écrire sont dans le tampon d'émission du cœur (écrit par le CPU, lu ici par
//  txr_idx / txr_q : RAM à deux horloges, lecture synchrone). Avant chaque paquet de données OUT (mpo octets : 8, 16, 32 ou 64), le
//  moteur recopie les mots du paquet dans « wbuf » (64 octets, lecture combinatoire comme tbuf / rbuf de la couche transactions) :
//  c'est x_ob_byte pendant la phase de données. CBW (flags 0x00, hôte → clé) → paquets OUT (toggle de l'endpoint de sortie, NAK : on
//  renvoie le même paquet) → CSW. Échec (CSW d'état 1) : REQUEST SENSE, code 05 + sense key (7 = clé protégée en écriture).
module im1es_ubot #(
    parameter TO_MS   = 5000,          // délai maximal d'une commande, en ms
    parameter INIT_MS = 20,            // attente après SET_CONFIGURATION
    parameter RETRY_MS = 100           // entre deux TEST UNIT READY
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        en,             // le port a configuré une clé : la couche BOT tourne
    input  wire        tick,           // 1 ms
    input  wire [3:0]  ep_in, ep_out,  // numéros des endpoints bulk
    input  wire [6:0]  mpi, mpo,       // tailles de paquet bulk (8, 16, 32 ou 64)
    // vers la couche transactions (l'adresse de l'appareil est 1)
    output reg         x_go,
    output reg  [1:0]  x_cmd,
    output reg         x_out,
    output reg  [3:0]  x_ep,
    output reg  [6:0]  x_n,
    output reg         x_dtog,
    input  wire        x_done,
    input  wire [2:0]  x_res,
    input  wire [6:0]  x_rlen,
    output reg  [6:0]  x_rd_idx,
    input  wire [7:0]  x_rd_byte,
    input  wire [6:0]  x_ob_idx,
    output wire [7:0]  x_ob_byte,
    // commande venue du CPU (domaine du bus, via la poignée de main du cœur)
    input  wire        cmd_go,         // impulsion : lire le secteur cmd_lba (pas de commande si pas prête)
    input  wire [31:0] cmd_lba,
    input  wire        cmd_wr,         // 1 : la commande est une ÉCRITURE (WRITE(10)) ; fixe pendant la commande, comme cmd_lba
    output reg  [7:0]  txr_idx,        // lecture du tampon d'émission du cœur (mot n° txr_idx) ; txr_q = ce mot, 2 cycles plus tard
    input  wire [15:0] txr_q,
    // état
    output reg         ready,          // clé prête (capacité connue)
    output reg         busy,           // une commande du CPU est en cours
    output reg         done,           // impulsion : commande du CPU finie (résultat dans err_code / sense)
    output reg  [7:0]  err_code,
    output reg  [7:0]  sense,
    output reg  [31:0] size,           // nombre de secteurs
    output reg         bw_we,          // écriture d'un mot dans le tampon de secteur
    output reg  [7:0]  bw_idx,
    output reg  [15:0] bw_data,
    output reg         fatal,          // impulsion : erreur grave, le port doit tout recommencer
    output wire [15:0] dbg
);
    localparam [2:0] RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2,
                     RES_DATA0 = 3'd3, RES_DATA1 = 3'd4, RES_ERR = 3'd5;
    localparam [1:0] C_IN = 2'd1, C_OUT = 2'd2, C_MARK = 2'd3;
    localparam [2:0] K_TUR = 3'd0, K_SENSE = 3'd1, K_CAP = 3'd2, K_READ = 3'd3, K_WRITE = 3'd4;
    localparam [2:0] Q_TUR = 3'd0, Q_SNS0 = 3'd1, Q_CAP = 3'd2, Q_RD = 3'd3, Q_SNS1 = 3'd4;

    localparam [4:0] S_OFF = 5'd0,  S_PRE = 5'd1,  S_MARKW = 5'd2, S_GAP = 5'd3,  S_ISS = 5'd4,  S_XW = 5'd5,
                     S_DLY = 5'd6,  S_START = 5'd7, S_CBW = 5'd8,  S_CBWR = 5'd9, S_DIN = 5'd10, S_DINR = 5'd11,
                     S_COPY = 5'd12, S_CSW = 5'd13, S_CSWR = 5'd14, S_CSWC = 5'd15, S_AFTER = 5'd16, S_IDLE = 5'd17,
                     S_FIN = 5'd18, S_FAT = 5'd19,
                     S_DOUT = 5'd20, S_WF0 = 5'd21, S_WF1 = 5'd22, S_WF2 = 5'd23, S_DOUTI = 5'd24, S_DOUTR = 5'd25;

    reg [4:0]  ms;
    reg [4:0]  ret;                    // état à rejoindre quand la transaction est finie
    reg [4:0]  dly_nx;                 // état à rejoindre quand l'attente est finie
    reg [2:0]  ck;                     // commande SCSI en cours
    reg [2:0]  seq;                    // où on en est dans la séquence d'initialisation / commande du CPU
    reg [31:0] tag;
    reg [5:0]  off;                    // octets du CBW déjà envoyés
    reg [6:0]  cn;                     // taille du morceau de CBW en cours d'envoi
    reg        otog, itog;
    reg [9:0]  wcnt;                   // octets de données reçus
    reg [1:0]  errc;
    reg [12:0] to_ms;
    reg [13:0] dly;
    reg [4:0]  gcnt;
    reg        mark_due, mark_only;
    reg [1:0]  t_cmd; reg t_out; reg [3:0] t_ep; reg [6:0] t_n; reg t_dtog;
    reg [31:0] capl;                   // dernier secteur (READ CAPACITY, octets 0 à 3, grand-boutiste)
    reg        blk_bad;                // taille de bloc (octets 4 à 7) différente de 512
    reg [7:0]  hold;
    reg [7:0]  csw_stat;
    reg        csw_ok;
    reg [2:0]  last_res;
    reg [4:0]  fcnt;
    reg        cmd_q;                  // une commande est arrivée (mémorisée jusqu'à ce que le moteur soit au repos)
    reg        dph;                    // phase de données OUT : x_ob_byte vient de wbuf (et non du CBW)
    reg [5:0]  fi;                     // mots déjà copiés dans wbuf pour le paquet en cours
    reg [6:0]  wchunk;                 // taille du paquet de données en cours
    reg [7:0]  wbuf [0:63];            // paquet de données à émettre (lecture combinatoire)
    wire [6:0] mpi_e = (mpi == 7'd0) ? 7'd64 : mpi;
    wire [6:0] mpo_e = (mpo == 7'd0) ? 7'd64 : mpo;
    assign dbg = {csw_stat[3:0], itog, otog, errc, last_res, ms};

    // ---- Longueur des données selon la commande ----
    wire [9:0] xl = (ck == K_SENSE) ? 10'd18 : (ck == K_CAP) ? 10'd8 : (ck == K_READ || ck == K_WRITE) ? 10'd512 : 10'd0;

    // ---- Octet n° i du CBW ----
    function [7:0] cbw_byte;
        input [4:0] i;
        input [2:0] k;
        input [31:0] tg;
        input [31:0] lb;
        begin
            case (i)
                5'd0:  cbw_byte = 8'h55;
                5'd1:  cbw_byte = 8'h53;
                5'd2:  cbw_byte = 8'h42;
                5'd3:  cbw_byte = 8'h43;
                5'd4:  cbw_byte = tg[7:0];
                5'd5:  cbw_byte = tg[15:8];
                5'd6:  cbw_byte = tg[23:16];
                5'd7:  cbw_byte = tg[31:24];
                5'd8:  cbw_byte = (k == K_SENSE) ? 8'd18 : (k == K_CAP) ? 8'd8 : 8'd0;      // dCBWDataTransferLength (LSB)
                5'd9:  cbw_byte = (k == K_READ || k == K_WRITE) ? 8'h02 : 8'h00;                             // 512 = 0x0200
                5'd10, 5'd11: cbw_byte = 8'h00;
                5'd12: cbw_byte = (k == K_TUR || k == K_WRITE) ? 8'h00 : 8'h80;              // bmCBWFlags : 0x80 = clé → hôte, 0x00 = hôte → clé
                5'd13: cbw_byte = 8'h00;                                                     // LUN 0
                5'd14: cbw_byte = (k == K_TUR || k == K_SENSE) ? 8'd6 : 8'd10;               // longueur de la commande SCSI
                5'd15: cbw_byte = (k == K_TUR) ? 8'h00 : (k == K_SENSE) ? 8'h03 : (k == K_CAP) ? 8'h25 : (k == K_WRITE) ? 8'h2A : 8'h28;
                5'd17: cbw_byte = (k == K_READ || k == K_WRITE) ? lb[31:24] : 8'h00;
                5'd18: cbw_byte = (k == K_READ || k == K_WRITE) ? lb[23:16] : 8'h00;
                5'd19: cbw_byte = (k == K_READ || k == K_WRITE) ? lb[15:8]  : (k == K_SENSE) ? 8'd18 : 8'h00;  // READ / WRITE : LBA ; REQUEST SENSE : longueur
                5'd20: cbw_byte = (k == K_READ || k == K_WRITE) ? lb[7:0]   : 8'h00;
                5'd23: cbw_byte = (k == K_READ || k == K_WRITE) ? 8'h01 : 8'h00;              // 1 secteur
                default: cbw_byte = 8'h00;
            endcase
        end
    endfunction
    wire [5:0] cb_i = x_ob_idx[5:0] + off;
    assign x_ob_byte = dph ? wbuf[x_ob_idx[5:0]] : cbw_byte(cb_i[4:0], ck, tag, cmd_lba);   // cmd_lba est figé par le cœur pendant toute la commande

    // ---- Octet attendu n° i du CSW (les octets 8 à 11, le résidu, sont ignorés) ----
    function [7:0] csw_exp;
        input [3:0] i;
        input [31:0] tg;
        begin
            case (i)
                4'd0: csw_exp = 8'h55; 4'd1: csw_exp = 8'h53; 4'd2: csw_exp = 8'h42; 4'd3: csw_exp = 8'h53;
                4'd4: csw_exp = tg[7:0]; 4'd5: csw_exp = tg[15:8]; 4'd6: csw_exp = tg[23:16]; 4'd7: csw_exp = tg[31:24];
                default: csw_exp = x_rd_byte;
            endcase
        end
    endfunction

    // Erreur grave : on le dit au port, qui remet le bus à zéro
    task die;
        input [7:0] c;
        begin err_code <= c; ready <= 1'b0; busy <= 1'b0; fatal <= 1'b1; ms <= S_FAT; end
    endtask
    // Attendre n ms (avec un SOF par ms), puis aller en s
    task wait_ms;
        input [13:0] n; input [4:0] s;
        begin dly <= n; dly_nx <= s; ms <= S_DLY; end
    endtask
    integer k;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ms <= S_OFF; ret <= S_OFF; dly_nx <= S_OFF; ck <= K_TUR; seq <= Q_TUR; tag <= 32'h0000_0100;
            off <= 6'd0; cn <= 7'd0; otog <= 1'b0; itog <= 1'b0; wcnt <= 10'd0; errc <= 2'd0; to_ms <= 13'd0;
            dly <= 14'd0; gcnt <= 5'd0; mark_due <= 1'b0; mark_only <= 1'b0;
            t_cmd <= C_MARK; t_out <= 1'b0; t_ep <= 4'd0; t_n <= 7'd0; t_dtog <= 1'b0;
            hold <= 8'd0; csw_stat <= 8'd0; csw_ok <= 1'b0; last_res <= 3'd0; fcnt <= 5'd0; cmd_q <= 1'b0;
            x_go <= 1'b0; x_cmd <= C_MARK; x_out <= 1'b0; x_ep <= 4'd0; x_n <= 7'd0; x_dtog <= 1'b0; x_rd_idx <= 7'd0;
            ready <= 1'b0; busy <= 1'b0; done <= 1'b0; err_code <= 8'd0; sense <= 8'd0; size <= 32'd0;
            bw_we <= 1'b0; bw_idx <= 8'd0; bw_data <= 16'd0; fatal <= 1'b0;
            capl <= 32'd0; blk_bad <= 1'b0; dph <= 1'b0; fi <= 6'd0; wchunk <= 7'd0; txr_idx <= 8'd0;
        end else begin
            x_go <= 1'b0; done <= 1'b0; bw_we <= 1'b0; fatal <= 1'b0;
            if (cmd_go) cmd_q <= 1'b1;
            if (tick && dly != 14'd0) dly <= dly - 14'd1;
            if (tick && to_ms != 13'h1FFF) to_ms <= to_ms + 13'd1;
            if (!en && ms != S_OFF) begin                       // le port a lâché la clé
                ms <= S_OFF; ready <= 1'b0; busy <= 1'b0; cmd_q <= 1'b0;
            end else
            case (ms)
            S_OFF: if (en) begin
                ready <= 1'b0; busy <= 1'b0; otog <= 1'b0; itog <= 1'b0; size <= 32'd0; sense <= 8'd0;
                ck <= K_TUR; seq <= Q_TUR; mark_due <= 1'b0; cmd_q <= 1'b0;
                wait_ms(INIT_MS, S_START);
            end
            // ---------- une transaction : [SOF] → écart → transaction ----------
            S_PRE: if (mark_due) begin
                mark_due <= 1'b0; mark_only <= 1'b0;
                x_cmd <= C_MARK; x_out <= 1'b0; x_go <= 1'b1; ms <= S_MARKW;
            end else ms <= S_ISS;
            S_MARKW: if (x_done) begin gcnt <= 5'd0; ms <= S_GAP; end
            S_GAP: begin                                        // 16 cycles (4 bits full-speed) de calme après le SOF
                gcnt <= gcnt + 5'd1;
                if (gcnt == 5'd15) ms <= mark_only ? ret : S_ISS;
            end
            S_ISS: begin
                x_cmd <= t_cmd; x_out <= t_out; x_ep <= t_ep; x_n <= t_n; x_dtog <= t_dtog; x_go <= 1'b1; ms <= S_XW;
            end
            S_XW: if (x_done) begin last_res <= x_res; ms <= ret; end
            // ---------- attente (SOF à chaque ms) ----------
            S_DLY: begin
                if (mark_due) begin
                    mark_due <= 1'b0; mark_only <= 1'b1; ret <= S_DLY;
                    x_cmd <= C_MARK; x_out <= 1'b0; x_go <= 1'b1; ms <= S_MARKW;
                end else if (dly == 14'd0) ms <= dly_nx;
            end
            // ---------- début d'une commande SCSI ----------
            S_START: begin
                tag <= tag + 32'd1; off <= 6'd0; wcnt <= 10'd0; errc <= 2'd0; to_ms <= 13'd0; blk_bad <= 1'b0; dph <= 1'b0; ms <= S_CBW;
            end
            // ---------- phase CBW : 31 octets en morceaux de taille mpo ----------
            S_CBW: begin
                if (to_ms >= TO_MS) die(8'h09);
                else begin
                    cn <= ((7'd31 - {1'b0, off}) < mpo_e) ? (7'd31 - {1'b0, off}) : mpo_e;
                    t_cmd <= C_OUT; t_out <= 1'b1; t_ep <= ep_out; t_dtog <= otog; ret <= S_CBWR;
                    t_n <= ((7'd31 - {1'b0, off}) < mpo_e) ? (7'd31 - {1'b0, off}) : mpo_e;
                    ms <= S_PRE;
                end
            end
            S_CBWR: begin
                if (x_res == RES_ACK) begin
                    errc <= 2'd0; otog <= ~otog; off <= off + cn[5:0];
                    if ({1'b0, off} + cn >= 7'd31) ms <= (ck == K_WRITE) ? S_DOUT : (xl != 10'd0) ? S_DIN : S_CSW;
                    else ms <= S_CBW;
                end else if (x_res == RES_NAK) ms <= S_CBW;          // la clé n'est pas prête : on recommence
                else if (x_res == RES_STALL) die(8'h03);
                else if (errc == 2'd2) die(8'h06);
                else begin errc <= errc + 2'd1; ms <= S_CBW; end
            end
            // ---------- phase données (clé → hôte) ----------
            S_DIN: begin
                if (to_ms >= TO_MS) die(8'h09);
                else begin t_cmd <= C_IN; t_out <= 1'b0; t_ep <= ep_in; t_n <= 7'd0; t_dtog <= 1'b0; ret <= S_DINR; ms <= S_PRE; end
            end
            S_DINR: begin
                if ((x_res == RES_DATA0 && !itog) || (x_res == RES_DATA1 && itog)) begin
                    errc <= 2'd0; itog <= ~itog; x_rd_idx <= 7'd0; ms <= S_COPY;
                end else if (x_res == RES_DATA0 || x_res == RES_DATA1) ms <= S_DIN;    // doublon (notre ACK s'est perdu) : on jette
                else if (x_res == RES_NAK) ms <= S_DIN;
                else if (x_res == RES_STALL) die(8'h03);
                else if (errc == 2'd2) die(8'h06);
                else begin errc <= errc + 2'd1; ms <= S_DIN; end
            end
            S_COPY: begin
                if (x_rd_idx < x_rlen) begin
                    case (ck)
                    K_READ: if (wcnt < 10'd512) begin
                        if (!wcnt[0]) hold <= x_rd_byte;
                        else begin bw_we <= 1'b1; bw_idx <= wcnt[8:1]; bw_data <= {hold, x_rd_byte}; end
                    end
                    K_CAP:  if (wcnt < 10'd4) capl <= {capl[23:0], x_rd_byte};
                            else if (wcnt < 10'd8 && x_rd_byte != ((wcnt == 10'd6) ? 8'h02 : 8'h00)) blk_bad <= 1'b1;
                    default: if (wcnt == 10'd2) sense <= {4'd0, x_rd_byte[3:0]};      // REQUEST SENSE : octet 2 = sense key
                    endcase
                    wcnt <= wcnt + 10'd1; x_rd_idx <= x_rd_idx + 7'd1;
                end else if (wcnt >= xl || x_rlen < mpi_e) ms <= S_CSW;      // toutes les données, ou paquet court
                else ms <= S_DIN;
            end
            // ---------- phase données (hôte → clé) : étape 8, WRITE(10) ----------
            S_DOUT: begin                                       // un paquet de plus : on le copie du tampon d'émission dans wbuf
                if (to_ms >= TO_MS) die(8'h09);
                else begin
                    dph <= 1'b1; fi <= 6'd0;
                    wchunk <= mpo_e;                                   // 8, 16, 32 ou 64 : divise 512, le dernier paquet est plein
                    ms <= S_WF0;
                end
            end
            S_WF0: begin
                if ({fi, 1'b0} >= {1'b0, wchunk}) ms <= S_DOUTI;
                else begin txr_idx <= wcnt[8:1] + {2'd0, fi}; ms <= S_WF1; end
            end
            S_WF1: ms <= S_WF2;                                 // le cœur lit sa RAM à ce front : txr_q est valide au suivant
            S_WF2: begin
                wbuf[{fi[4:0], 1'b0}] <= txr_q[15:8];
                wbuf[{fi[4:0], 1'b1}] <= txr_q[7:0];
                fi <= fi + 6'd1; ms <= S_WF0;
            end
            S_DOUTI: begin
                if (to_ms >= TO_MS) die(8'h09);
                else begin
                    t_cmd <= C_OUT; t_out <= 1'b1; t_ep <= ep_out; t_dtog <= otog; t_n <= wchunk; ret <= S_DOUTR; ms <= S_PRE;
                end
            end
            S_DOUTR: begin
                if (x_res == RES_ACK) begin
                    errc <= 2'd0; otog <= ~otog; wcnt <= wcnt + {3'd0, wchunk};
                    if (wcnt + {3'd0, wchunk} >= 10'd512) begin dph <= 1'b0; ms <= S_CSW; end
                    else ms <= S_DOUT;
                end else if (x_res == RES_NAK) ms <= S_DOUTI;       // la clé écrit encore : même paquet, même toggle
                else if (x_res == RES_STALL) die(8'h03);
                else if (errc == 2'd2) die(8'h06);
                else begin errc <= errc + 2'd1; ms <= S_DOUTI; end
            end
            // ---------- phase CSW ----------
            S_CSW: begin
                if (to_ms >= TO_MS) die(8'h09);
                else begin t_cmd <= C_IN; t_out <= 1'b0; t_ep <= ep_in; t_n <= 7'd0; t_dtog <= 1'b0; ret <= S_CSWR; ms <= S_PRE; end
            end
            S_CSWR: begin
                if ((x_res == RES_DATA0 && !itog) || (x_res == RES_DATA1 && itog)) begin
                    errc <= 2'd0; itog <= ~itog; x_rd_idx <= 7'd0; csw_ok <= (x_rlen == 7'd13); ms <= S_CSWC;
                end else if (x_res == RES_DATA0 || x_res == RES_DATA1) ms <= S_CSW;
                else if (x_res == RES_NAK) ms <= S_CSW;
                else if (x_res == RES_STALL) die(8'h03);
                else if (errc == 2'd2) die(8'h06);
                else begin errc <= errc + 2'd1; ms <= S_CSW; end
            end
            S_CSWC: begin                                       // vérifie signature et étiquette, relève l'état
                if (x_rd_idx < 7'd8) begin
                    if (x_rd_byte != csw_exp(x_rd_idx[3:0], tag)) csw_ok <= 1'b0;
                    x_rd_idx <= x_rd_idx + 7'd1;
                end else if (x_rd_idx == 7'd8) begin x_rd_idx <= 7'd12; end
                else begin
                    csw_stat <= x_rd_byte;
                    if (!csw_ok) die(8'h04);
                    else ms <= S_AFTER;
                end
            end
            // ---------- la commande est finie : suite de la séquence ----------
            S_AFTER: begin
                case (seq)
                Q_TUR:
                    if (csw_stat == 8'd0) begin ck <= K_CAP; seq <= Q_CAP; ms <= S_START; end
                    else if (csw_stat == 8'd1) begin ck <= K_SENSE; seq <= Q_SNS0; ms <= S_START; end
                    else die(8'h04);
                Q_SNS0: begin                                   // pas prête (carte absente, démarrage…) : on réessaie
                    err_code <= 8'h08; ck <= K_TUR; seq <= Q_TUR; wait_ms(RETRY_MS, S_START);
                end
                Q_CAP:
                    if (csw_stat != 8'd0) begin ck <= K_SENSE; seq <= Q_SNS0; ms <= S_START; end
                    else if (blk_bad) begin
                        err_code <= 8'h07; ck <= K_CAP; seq <= Q_CAP; wait_ms(14'd2000, S_START);   // blocs ≠ 512 octets : refusé
                    end else begin
                        size  <= (capl == 32'hFFFF_FFFF) ? 32'hFFFF_FFFF : capl + 32'd1;
                        err_code <= 8'd0; sense <= 8'd0; ready <= 1'b1; ms <= S_IDLE;
                    end
                Q_RD:
                    if (csw_stat == 8'd0) begin err_code <= 8'd0; sense <= 8'd0; fcnt <= 5'd0; ms <= S_FIN; end
                    else if (csw_stat == 8'd1) begin ck <= K_SENSE; seq <= Q_SNS1; ms <= S_START; end
                    else die(8'h04);
                default: begin                                  // Q_SNS1 : la lecture a échoué, on rend la « sense key »
                    err_code <= 8'h05; fcnt <= 5'd0; ms <= S_FIN;
                end
                endcase
            end
            // ---------- le CPU attend ----------
            S_IDLE: begin
                busy <= 1'b0;
                if (cmd_go || cmd_q) begin
                    cmd_q <= 1'b0; err_code <= 8'd0; sense <= 8'd0;
                    busy <= 1'b1; ck <= cmd_wr ? K_WRITE : K_READ; seq <= Q_RD; ms <= S_START;
                end else if (mark_due) begin
                    mark_due <= 1'b0; mark_only <= 1'b1; ret <= S_IDLE;
                    x_cmd <= C_MARK; x_out <= 1'b0; x_go <= 1'b1; ms <= S_MARKW;
                end
            end
            S_FIN: begin                                        // les valeurs se stabilisent avant l'impulsion « done »
                fcnt <= fcnt + 5'd1;
                if (fcnt == 5'd31) begin done <= 1'b1; busy <= 1'b0; ms <= S_IDLE; end
            end
            S_FAT: ;                                            // on attend que le port lâche la clé (en = 0)
            default: ms <= S_OFF;
            endcase
            if (tick) mark_due <= 1'b1;
        end
    end
endmodule


// =============================================================================
// 4. Un port complet : PHY + transactions + contrôleur
// =============================================================================
module im1es_uhost #(
    parameter MS_TICKS      = 48000,
    parameter POLL_MS       = 10,
    parameter BOT_TO_MS     = 5000,             // délai maximal d'une commande de clé (ms)
    parameter BOT_RETRY_MS  = 100               // entre deux TEST UNIT READY d'une clé pas prête (ms)
) (
    input  wire        clk,                // 48 MHz
    input  wire        rst_n,
    // broches
    input  wire        dp_i, dm_i,
    output wire        dp_o, dm_o, oe,
    // arbitres
    output wire        want_kbd, want_dsk, want_sou,
    input  wire        own_kbd, own_dsk, own_sou, busy_kbd, busy_dsk, busy_sou,
    // événements clavier vers le domaine du bus
    output wire [15:0] ev_data,
    output wire        ev_tgl,
    input  wire        ev_ack_tgl,
    // rapports entiers (clavier, souris) vers le domaine du bus
    output wire [63:0] rp_data,
    output wire [3:0]  rp_len,
    output wire        rp_sou, rp_tgl,
    input  wire        rp_ack_tgl,
    // état
    output wire [3:0]  step,
    output wire [1:0]  dtype,
    output wire        sou,                // ce port a LA souris
    output wire        fs,
    output wire        enumerated, connected, err_seen,
    output wire        line_idle,          // D+ ≠ D- : la ligne est à J ou K (diagnostic)
    // clé USB (étape 6) : commandes du CPU et état (domaine clk ; le cœur de la carte fait les passages de domaine)
    input  wire        cmd_go,
    input  wire [31:0] cmd_lba,
    input  wire        cmd_wr,
    output wire [7:0]  txr_idx,
    input  wire [15:0] txr_q,
    output wire        dsk_present, dsk_ready, dsk_busy, dsk_done,
    output wire [7:0]  dsk_code, dsk_sense,
    output wire [31:0] dsk_size,
    output wire        bw_we,
    output wire [7:0]  bw_idx,
    output wire [15:0] bw_data,
    output wire [15:0] dsk_dbg
);
    // Deux maîtres pour la couche transactions : le contrôleur de port (énumération, clavier, souris) et la couche BOT (clé configurée)
    wire        msc, tick;
    wire        p_go, b_go, b_out, b_dtog, x_out, x_dtog;
    wire [1:0]  p_cmd, b_cmd;
    wire [6:0]  p_addr, p_rd_idx, b_rd_idx, b_n, x_n, x_ob_idx;
    wire [3:0]  p_ep, b_ep, ep_in, ep_out;
    wire [6:0]  mpi, mpo;
    wire [7:0]  x_ob_byte;
    wire        bot_fatal;
    wire        x_go, x_done, x_busy;
    wire [1:0]  x_cmd;
    wire [6:0]  x_addr;
    wire [3:0]  x_ep;
    wire [63:0] x_setup;
    wire [2:0]  x_res;
    wire [6:0]  x_rd_idx, x_rlen;
    wire [7:0]  x_rd_byte;
    assign x_go     = msc ? b_go  : p_go;
    assign x_cmd    = msc ? b_cmd : p_cmd;
    assign x_addr   = msc ? 7'd1  : p_addr;
    assign x_ep     = msc ? b_ep  : p_ep;
    assign x_rd_idx = msc ? b_rd_idx : p_rd_idx;
    assign x_out    = msc & b_out;
    assign x_n      = b_n;
    assign x_dtog   = b_dtog;
    assign dsk_present = msc;
    wire        tx_go, eop_go, tx_busy, bus_reset;
    wire [6:0]  tx_len, tx_idx;
    wire [7:0]  tx_byte;
    wire        rx_active, rx_we, rx_done, rx_err;
    wire [6:0]  rx_widx, rx_len;
    wire [7:0]  rx_wbyte;
    wire        raw_dp, raw_dm, line_se0;

    assign line_idle = raw_dp ^ raw_dm;

    im1es_uphy u_phy (
        .clk(clk), .rst_n(rst_n), .fs(fs),
        .dp_i(dp_i), .dm_i(dm_i), .dp_o(dp_o), .dm_o(dm_o), .oe(oe),
        .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx), .tx_byte(tx_byte),
        .eop_go(eop_go), .bus_reset(bus_reset), .tx_busy(tx_busy),
        .rx_active(rx_active), .rx_we(rx_we), .rx_widx(rx_widx), .rx_wbyte(rx_wbyte),
        .rx_done(rx_done), .rx_len(rx_len), .rx_err(rx_err),
        .raw_dp(raw_dp), .raw_dm(raw_dm), .line_se0(line_se0)
    );
    im1es_uxact u_xact (
        .clk(clk), .rst_n(rst_n), .fs(fs),
        .x_go(x_go), .x_cmd(x_cmd), .x_addr(x_addr), .x_ep(x_ep), .x_setup(x_setup),
        .x_out(x_out), .x_n(x_n), .x_dtog(x_dtog), .x_ob_idx(x_ob_idx), .x_ob_byte(x_ob_byte),
        .x_done(x_done), .x_res(x_res), .x_rlen(x_rlen), .x_rd_idx(x_rd_idx), .x_rd_byte(x_rd_byte),
        .x_busy(x_busy),
        .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx), .tx_byte(tx_byte), .eop_go(eop_go),
        .tx_busy(tx_busy), .rx_active(rx_active), .rx_we(rx_we), .rx_widx(rx_widx),
        .rx_wbyte(rx_wbyte), .rx_done(rx_done), .rx_len(rx_len), .rx_err(rx_err)
    );
    im1es_uport #(.MS_TICKS(MS_TICKS), .POLL_MS(POLL_MS)) u_port (
        .clk(clk), .rst_n(rst_n),
        .x_go(p_go), .x_cmd(p_cmd), .x_addr(p_addr), .x_ep(p_ep), .x_setup(x_setup),
        .x_done(x_done), .x_res(x_res), .x_rlen(x_rlen), .x_rd_idx(p_rd_idx), .x_rd_byte(x_rd_byte),
        .bus_reset(bus_reset), .fs(fs), .raw_dp(raw_dp), .raw_dm(raw_dm), .line_se0(line_se0),
        .want_kbd(want_kbd), .want_dsk(want_dsk), .want_sou(want_sou),
        .own_kbd(own_kbd), .own_dsk(own_dsk), .own_sou(own_sou), .busy_kbd(busy_kbd), .busy_dsk(busy_dsk), .busy_sou(busy_sou),
        .ev_data(ev_data), .ev_tgl(ev_tgl), .ev_ack_tgl(ev_ack_tgl),
        .rp_data(rp_data), .rp_len(rp_len), .rp_sou(rp_sou), .rp_tgl(rp_tgl), .rp_ack_tgl(rp_ack_tgl),
        .step(step), .dtype(dtype), .sou(sou), .enumerated(enumerated), .connected(connected), .err_seen(err_seen),
        .tick_o(tick), .msc_run(msc), .ep_in(ep_in), .ep_out(ep_out), .mpi(mpi), .mpo(mpo), .bot_fatal(bot_fatal)
    );
    im1es_ubot #(.TO_MS(BOT_TO_MS), .RETRY_MS(BOT_RETRY_MS)) u_bot (
        .clk(clk), .rst_n(rst_n), .en(msc), .tick(tick),
        .ep_in(ep_in), .ep_out(ep_out), .mpi(mpi), .mpo(mpo),
        .x_go(b_go), .x_cmd(b_cmd), .x_out(b_out), .x_ep(b_ep), .x_n(b_n), .x_dtog(b_dtog),
        .x_done(x_done), .x_res(x_res), .x_rlen(x_rlen), .x_rd_idx(b_rd_idx), .x_rd_byte(x_rd_byte),
        .x_ob_idx(x_ob_idx), .x_ob_byte(x_ob_byte),
        .cmd_go(cmd_go), .cmd_lba(cmd_lba), .cmd_wr(cmd_wr), .txr_idx(txr_idx), .txr_q(txr_q),
        .ready(dsk_ready), .busy(dsk_busy), .done(dsk_done), .err_code(dsk_code), .sense(dsk_sense), .size(dsk_size),
        .bw_we(bw_we), .bw_idx(bw_idx), .bw_data(bw_data), .fatal(bot_fatal), .dbg(dsk_dbg)
    );
endmodule


// =============================================================================
// 5. Arbitre : « un seul clavier / une seule clé / une seule souris pour les deux ports » (une instance par sorte d'appareil)
// =============================================================================
//  want1 / want2 : le port veut le droit (levé pendant tout le temps où il garde l'appareil).
//  owner : 0 personne, 1 port 1, 2 port 2. À égalité (même cycle), le port 1 gagne.
//  own1/own2 : « tu l'as » ; busy1/busy2 : « l'autre l'a déjà ».
module im1es_uarb (
    input  wire clk,
    input  wire rst_n,
    input  wire want1, want2,
    output wire own1, own2, busy1, busy2
);
    reg [1:0] owner;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) owner <= 2'd0;
        else case (owner)
            2'd0:    if (want1) owner <= 2'd1; else if (want2) owner <= 2'd2;
            2'd1:    if (!want1) owner <= 2'd0;
            default: if (!want2) owner <= 2'd0;
        endcase
    assign own1  = (owner == 2'd1);
    assign own2  = (owner == 2'd2);
    assign busy1 = (owner == 2'd2);
    assign busy2 = (owner == 2'd1);
endmodule
