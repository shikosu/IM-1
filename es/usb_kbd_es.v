// =============================================================================
//  usb_kbd_es.v : hôte USB low-speed pour la CARTE E/S (rapport 15, étape 3)
// =============================================================================
//  FICHIER GÉNÉRÉ par outils/mk_es_usb.py à partir de im1_ref.v (sections 8, 9 et 10) : NE PAS L'ÉDITER ICI.
//  Seuls les noms changent (im1r_usb_* -> im1es_usb_*) ; le code est celui qui marche sur la carte CPU depuis le
//  03/12/2026. Corriger im1_ref.v, puis relancer : python3 outils/mk_es_usb.py
// =============================================================================
`timescale 1ns/1ps

// =============================================================================
// 8. USB low-speed, couche 1 : PHY (rapport 05 §5)
// =============================================================================
//  Horloge 12 MHz → 8 cycles par bit (1,5 Mbit/s).
//  États de ligne en low-speed : J = (D+ 0, D- 1), K = (D+ 1, D- 0), SE0 = (0, 0).
//
//  Émission : SYNC (0x80, LSB en premier) + octets de tx_byte, NRZI + bit
//  stuffing, puis EOP (2 bits SE0 + 1 bit J) et relâchement de la ligne.
//  Keep-alive : EOP seul. Reset bus : SE0 tant que bus_reset = 1.
//
//  Réception : synchro 2 bascules, « PLL numérique » (phase remise à 0 à chaque
//  transition J↔K, échantillon au milieu du bit), décodage NRZI, retrait des
//  bits de stuffing, vérification du SYNC, fin sur SE0. Les octets (PID compris,
//  SYNC exclu) sont écrits un par un via rx_we / rx_widx / rx_wbyte.
module im1es_usb_phy (
    input  wire       clk,              // 12 MHz
    input  wire       rst_n,
    // broches (le 3-états est fait dans le sommet)
    input  wire       dp_i, dm_i,
    output reg        dp_o, dm_o,
    output reg        oe,
    // émission
    input  wire       tx_go,            // impulsion : envoyer tx_len octets
    input  wire [3:0] tx_len,
    output wire [3:0] tx_idx,           // index de l'octet demandé
    input  wire [7:0] tx_byte,          // = tampon[tx_idx]
    input  wire       eop_go,           // impulsion : keep-alive (EOP seul)
    input  wire       bus_reset,        // niveau : SE0 forcé
    output wire       tx_busy,
    // réception
    output wire       rx_active,
    output reg        rx_we,
    output reg  [3:0] rx_widx,
    output reg  [7:0] rx_wbyte,
    output reg        rx_done,          // impulsion : paquet terminé
    output reg  [3:0] rx_len,           // nombre d'octets reçus (PID compris)
    output reg        rx_err,           // erreur de stuffing / SYNC / longueur
    // état de la ligne (synchronisé), pour la détection de connexion
    output wire       line_j,
    output wire       line_se0
);
    // ---------------- Synchronisation des entrées ----------------
    reg [1:0] dp_s, dm_s;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin dp_s <= 2'b00; dm_s <= 2'b00; end
        else begin dp_s <= {dp_s[0], dp_i}; dm_s <= {dm_s[0], dm_i}; end
    end
    wire is_j   = ~dp_s[1] &  dm_s[1];
    wire is_k   =  dp_s[1] & ~dm_s[1];
    wire is_se0 = ~dp_s[1] & ~dm_s[1];
    assign line_j   = is_j;
    assign line_se0 = is_se0;

    // ================= ÉMISSION =================
    localparam [1:0] T_IDLE = 2'd0, T_DATA = 2'd1, T_EOP = 2'd2;
    reg [1:0] tst;
    reg [2:0] tph;              // phase dans le bit (0..7)
    reg       lvl_j;            // niveau NRZI courant : 1 = J, 0 = K
    reg [7:0] tsh;              // octet en cours d'émission
    reg [2:0] tbit;             // bit suivant de tsh
    reg [3:0] tbyte;            // index du prochain octet à charger
    reg [3:0] tlen;
    reg       have_bits;        // il reste des bits de données
    reg [2:0] ones;             // nombre de 1 consécutifs (stuffing)
    reg [1:0] eop_slot;         // 0, 1 : SE0 ; 2 : J
    assign tx_busy = (tst != T_IDLE) | bus_reset;
    assign tx_idx  = tbyte;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tst <= T_IDLE; tph <= 3'd0; lvl_j <= 1'b1; tsh <= 8'd0; tbit <= 3'd0;
            tbyte <= 4'd0; tlen <= 4'd0; have_bits <= 1'b0; ones <= 3'd0; eop_slot <= 2'd0;
            dp_o <= 1'b0; dm_o <= 1'b1; oe <= 1'b0;
        end else if (bus_reset) begin
            tst <= T_IDLE; oe <= 1'b1; dp_o <= 1'b0; dm_o <= 1'b0;      // SE0 continu
        end else begin
            case (tst)
            T_IDLE: begin
                oe <= 1'b0; dp_o <= 1'b0; dm_o <= 1'b1;
                if (tx_go) begin
                    tst <= T_DATA; tph <= 3'd0; lvl_j <= 1'b1;   // la ligne part de J
                    tsh <= 8'h80; tbit <= 3'd0;                  // SYNC = 00000001 (LSB en 1er)
                    tbyte <= 4'd0; tlen <= tx_len; have_bits <= 1'b1; ones <= 3'd0;
                end else if (eop_go) begin
                    tst <= T_EOP; tph <= 3'd0; eop_slot <= 2'd0;
                end
            end
            T_DATA: begin
                if (tph == 3'd0) begin
                    // Début d'un créneau de bit : on choisit le niveau de la ligne
                    if (ones == 3'd6) begin                    // bit de stuffing (un 0)
                        oe <= 1'b1; dp_o <= lvl_j; dm_o <= ~lvl_j;   // J→K ou K→J
                        lvl_j <= ~lvl_j; ones <= 3'd0;
                    end else if (have_bits) begin
                        if (tsh[tbit] == 1'b0) begin           // 0 : la ligne change
                            oe <= 1'b1; dp_o <= lvl_j; dm_o <= ~lvl_j;
                            lvl_j <= ~lvl_j; ones <= 3'd0;
                        end else begin                         // 1 : la ligne reste
                            oe <= 1'b1; dp_o <= ~lvl_j; dm_o <= lvl_j;
                            ones <= ones + 3'd1;
                        end
                        if (tbit == 3'd7) begin                // octet suivant
                            tbit <= 3'd0;
                            if (tbyte < tlen) begin tsh <= tx_byte; tbyte <= tbyte + 4'd1; end
                            else have_bits <= 1'b0;
                        end else tbit <= tbit + 3'd1;
                    end else begin                             // plus de bits : EOP
                        tst <= T_EOP; eop_slot <= 2'd0;
                        oe <= 1'b1; dp_o <= 1'b0; dm_o <= 1'b0;
                    end
                end
                tph <= tph + 3'd1;
            end
            default: begin                                     // T_EOP : SE0, SE0, J
                oe <= 1'b1;
                if (eop_slot == 2'd2) begin dp_o <= 1'b0; dm_o <= 1'b1; end
                else                  begin dp_o <= 1'b0; dm_o <= 1'b0; end
                if (tph == 3'd7) begin
                    if (eop_slot == 2'd2) tst <= T_IDLE;       // ligne relâchée ensuite
                    eop_slot <= eop_slot + 2'd1;
                end
                tph <= tph + 3'd1;
            end
            endcase
        end
    end

    // ================= RÉCEPTION =================
    localparam [1:0] R_IDLE = 2'd0, R_ACT = 2'd1, R_WAITJ = 2'd2;
    reg [1:0] rst_r;
    reg [2:0] rph;
    reg       last_j;           // dernier état J/K vu (pour détecter les transitions)
    reg       prev_j;           // niveau au bit précédent (décodage NRZI)
    reg [2:0] rones;
    reg [7:0] rsh;
    reg [2:0] rnb;              // bits dans rsh
    reg       got_sync;
    reg [3:0] rcnt;
    reg       rerr;
    assign rx_active = (rst_r != R_IDLE);

    wire       rbit  = (is_j == prev_j);            // NRZI : pas de changement = 1
    wire [7:0] rbyte = {rbit, rsh[7:1]};            // octet complété (LSB en premier)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rst_r <= R_IDLE; rph <= 3'd0; last_j <= 1'b1; prev_j <= 1'b1; rones <= 3'd0;
            rsh <= 8'd0; rnb <= 3'd0; got_sync <= 1'b0; rcnt <= 4'd0; rerr <= 1'b0;
            rx_we <= 1'b0; rx_widx <= 4'd0; rx_wbyte <= 8'd0; rx_done <= 1'b0;
            rx_len <= 4'd0; rx_err <= 1'b0;
        end else begin
            rx_we <= 1'b0; rx_done <= 1'b0;
            case (rst_r)
            R_IDLE:
                if (!oe && !bus_reset && is_k) begin       // premier K = début du SYNC
                    rst_r <= R_ACT; rph <= 3'd0; last_j <= 1'b0; prev_j <= 1'b1;
                    rones <= 3'd0; rnb <= 3'd0; got_sync <= 1'b0; rcnt <= 4'd0; rerr <= 1'b0;
                end
            R_ACT: begin
                // PLL numérique : chaque transition J↔K recale la phase
                if ((is_j || is_k) && (is_j != last_j)) rph <= 3'd0;
                else rph <= rph + 3'd1;
                if (is_j || is_k) last_j <= is_j;

                if (rph == 3'd4) begin                     // milieu du bit
                    if (is_se0) begin                      // EOP : fin du paquet
                        rst_r   <= R_WAITJ;
                        rx_done <= 1'b1;
                        rx_len  <= rcnt;
                        rx_err  <= rerr | ~got_sync | (rcnt == 4'd0);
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
                                end else if (rcnt == 4'd11) begin
                                    rerr <= 1'b1;          // paquet trop long
                                end else begin
                                    rx_we <= 1'b1; rx_widx <= rcnt; rx_wbyte <= rbyte;
                                    rcnt  <= rcnt + 4'd1;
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
// 9. USB couches 2 et 3 : paquets et transactions (rapport 05 §6-7)
// =============================================================================
//  Commandes (x_cmd) :
//    0 SETUP : jeton SETUP + DATA0 (8 octets x_setup) → attend ACK
//    1 IN    : jeton IN → reçoit DATA0/DATA1 (CRC vérifié) puis envoie ACK, ou NAK/STALL
//    2 OUT0  : jeton OUT + DATA1 vide (étape de statut) → attend ACK
//    3 KEEP  : keep-alive (EOP seul)
//  Résultats (x_res) : 0 ACK, 1 NAK, 2 STALL, 3 DATA0, 4 DATA1, 5 ERREUR
module im1es_usb_xact (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        x_go,
    input  wire [1:0]  x_cmd,
    input  wire [6:0]  x_addr,
    input  wire [3:0]  x_ep,
    input  wire [63:0] x_setup,        // octet 0 dans [7:0]
    output reg         x_done,
    output reg  [2:0]  x_res,
    output reg  [3:0]  x_rlen,         // longueur des données reçues (0..8)
    input  wire [2:0]  x_rd_idx,
    output wire [7:0]  x_rd_byte,      // donnée reçue n° x_rd_idx
    output wire        x_busy,
    // vers le PHY
    output reg         tx_go,
    output reg  [3:0]  tx_len,
    input  wire [3:0]  tx_idx,
    output wire [7:0]  tx_byte,
    output reg         eop_go,
    input  wire        tx_busy,
    input  wire        rx_active,
    input  wire        rx_we,
    input  wire [3:0]  rx_widx,
    input  wire [7:0]  rx_wbyte,
    input  wire        rx_done,
    input  wire [3:0]  rx_len,
    input  wire        rx_err
);
    localparam [7:0] PID_OUT = 8'hE1, PID_IN = 8'h69, PID_SETUP = 8'h2D,
                     PID_DATA0 = 8'hC3, PID_DATA1 = 8'h4B,
                     PID_ACK = 8'hD2, PID_NAK = 8'h5A, PID_STALL = 8'h1E;
    localparam [2:0] RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2,
                     RES_DATA0 = 3'd3, RES_DATA1 = 3'd4, RES_ERR = 3'd5;

    // ---- CRC5 sur 11 bits (adresse + endpoint), envoyés LSB en premier ----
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
    reg [7:0] tbuf [0:10];             // paquet à émettre (sans SYNC)
    reg [7:0] rbuf [0:10];             // paquet reçu (PID compris)
    assign tx_byte   = tbuf[tx_idx];
    assign x_rd_byte = rbuf[{1'b0, x_rd_idx} + 4'd1];

    always @(posedge clk) if (rx_we) rbuf[rx_widx] <= rx_wbyte;

    // ---- Machine d'états ----
    localparam [3:0] X_IDLE = 4'd0, X_TOK = 4'd1, X_TOK_W = 4'd2, X_GAP = 4'd3,
                     X_DAT_W = 4'd5, X_RESP = 4'd6, X_CRC = 4'd7,
                     X_ACKGAP = 4'd8, X_ACK_W = 4'd9, X_KEEP_W = 4'd10, X_END = 4'd11,
                     X_POST = 4'd12;
    reg [3:0]  xs;
    reg [1:0]  cmd;
    reg [10:0] tmr;
    reg [15:0] rcrc;
    reg [3:0]  ci;
    reg [3:0]  rl;
    reg        sent;                   // tx_go déjà donné, on attend la fin
    reg [3:0]  post_next;              // état après le délai inter-paquets
    integer    j;
    assign x_busy = (xs != X_IDLE);

    wire [10:0] tok_bits = {x_ep, x_addr};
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
            xs <= X_IDLE; cmd <= 2'd0; tmr <= 11'd0; post_next <= X_END; rcrc <= 16'hFFFF; ci <= 4'd0; rl <= 4'd0;
            sent <= 1'b0; x_done <= 1'b0; x_res <= RES_ERR; x_rlen <= 4'd0;
            tx_go <= 1'b0; tx_len <= 4'd0; eop_go <= 1'b0;
            for (j = 0; j < 11; j = j + 1) tbuf[j] <= 8'h00;
        end else begin
            x_done <= 1'b0; tx_go <= 1'b0; eop_go <= 1'b0;
            case (xs)
            X_IDLE: if (x_go) begin
                cmd <= x_cmd;
                if (x_cmd == 2'd3) begin
                    eop_go <= 1'b1; sent <= 1'b1; xs <= X_KEEP_W;
                end else begin
                    // Jeton : PID, {ep[0], addr}, {~CRC5 MSB en 1er, ep[3:1]}
                    tbuf[0] <= (x_cmd == 2'd0) ? PID_SETUP : (x_cmd == 2'd1) ? PID_IN : PID_OUT;
                    tbuf[1] <= {x_ep[0], x_addr};
                    tbuf[2] <= {~c5[0], ~c5[1], ~c5[2], ~c5[3], ~c5[4], x_ep[3:1]};
                    tx_len <= 4'd3; tx_go <= 1'b1; sent <= 1'b1; xs <= X_TOK_W;
                end
            end
            X_TOK_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) begin
                    tmr <= 11'd0;
                    xs  <= (cmd == 2'd1) ? X_RESP : X_GAP;
                end
            end
            X_GAP: begin                        // intervalle entre paquets (4 bits)
                tmr <= tmr + 11'd1;
                if (tmr == 11'd31) begin
                    if (cmd == 2'd0) begin      // DATA0 + 8 octets + CRC16
                        tbuf[0] <= PID_DATA0;
                        for (j = 0; j < 8; j = j + 1) tbuf[1+j] <= x_setup[8*j +: 8];
                        tbuf[9]  <= rev8(~scrc[15:8]);   // ~CRC, bit de poids fort en premier
                        tbuf[10] <= rev8(~scrc[7:0]);
                        tx_len <= 4'd11; tx_go <= 1'b1; sent <= 1'b1; xs <= X_DAT_W;
                    end else begin              // OUT0 : DATA1 vide, CRC16(∅) → 00 00
                        tbuf[0] <= PID_DATA1; tbuf[1] <= 8'h00; tbuf[2] <= 8'h00;
                        tx_len <= 4'd3; tx_go <= 1'b1; sent <= 1'b1; xs <= X_DAT_W;
                    end
                end
            end
            X_DAT_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) begin tmr <= 11'd0; xs <= X_RESP; end
            end
            X_RESP: begin                       // attente de la réponse de l'appareil
                if (rx_done) begin
                    rl <= rx_len; tmr <= 11'd0; xs <= X_POST; post_next <= X_END;
                    if (rx_err || (rbuf[0][3:0] != ~rbuf[0][7:4])) x_res <= RES_ERR;
                    else if (rbuf[0] == PID_NAK)   x_res <= RES_NAK;
                    else if (rbuf[0] == PID_STALL) x_res <= RES_STALL;
                    else if (cmd != 2'd1)          x_res <= (rbuf[0] == PID_ACK) ? RES_ACK : RES_ERR;
                    else if ((rbuf[0] == PID_DATA0 || rbuf[0] == PID_DATA1) && rx_len >= 4'd3) begin
                        rcrc <= 16'hFFFF; ci <= 4'd1; post_next <= X_CRC;
                    end else x_res <= RES_ERR;
                end else begin
                    tmr <= tmr + 11'd1;
                    // pas de début de réponse en 24 bits, ou paquet interminable
                    if ((!rx_active && tmr >= 11'd192) || tmr == 11'd2047) begin
                        x_res <= RES_ERR; xs <= X_END;
                    end
                end
            end
            X_POST: begin                       // délai inter-paquets : ligne au repos + 3 bits
                if (rx_active) tmr <= 11'd0;
                else begin
                    tmr <= tmr + 11'd1;
                    if (tmr == 11'd23) xs <= post_next;
                end
            end
            X_CRC: begin                        // CRC16 sur données + CRC reçus : résidu 0x800D
                if (ci < rl) begin
                    rcrc <= crc16_byte(rcrc, rbuf[ci]);
                    ci   <= ci + 4'd1;
                end else if (rcrc == 16'h800D) begin
                    x_rlen <= rl - 4'd3;
                    x_res  <= (rbuf[0] == PID_DATA0) ? RES_DATA0 : RES_DATA1;
                    tmr <= 11'd0; xs <= X_ACKGAP;
                end else begin
                    x_res <= RES_ERR; xs <= X_END;   // pas d'ACK : l'appareil renverra
                end
            end
            X_ACKGAP: begin                     // le délai inter-paquets est déjà fait (X_POST)
                tmr <= tmr + 11'd1;
                if (tmr == 11'd3) begin
                    tbuf[0] <= PID_ACK; tx_len <= 4'd1; tx_go <= 1'b1; sent <= 1'b1;
                    xs <= X_ACK_W;
                end
            end
            X_ACK_W, X_KEEP_W: begin
                sent <= 1'b0;
                if (!sent && !tx_busy) xs <= X_END;
            end
            default: begin                      // X_END
                x_done <= 1'b1; xs <= X_IDLE;
            end
            endcase
        end
    end
endmodule


// =============================================================================
// 10. USB couche 4 : énumération et scrutation du clavier (rapport 05 §7-8)
// =============================================================================
//  Séquenceur matériel (option A du rapport 05). Étapes (sortie « step ») :
//    0 attente connexion (J stable CONNECT_MS)   5 SET_CONFIGURATION(1)
//    1 reset bus (SE0 RESET_MS, puis attente)    6 SET_PROTOCOL(boot)
//    2 GET_DESCRIPTOR(device, 8)                 7 SET_IDLE(0) (STALL toléré)
//    3 SET_ADDRESS(1) + 2 ms                     8 scrutation IN adresse 1 / EP1
//    4 GET_DESCRIPTOR(configuration, 9)
//  Hypothèse v1 du rapport : interface 0, endpoint 1.
//  Keep-alive (EOP) envoyé à chaque milliseconde où le bus est libre.
//  3 erreurs de suite sur une transaction → retour à l'étape 1 (reset bus).
//
//  Rapport boot (8 octets) : octet 0 = modificateurs, octets 2..7 = touches.
//  Chaque touche PRÉSENTE maintenant et ABSENTE du rapport précédent produit un
//  événement {modificateurs, code} envoyé au domaine CPU par poignée de main
//  « toggle » (rapport 03 §5). Un rapport contenant 0x01 (trop de touches) est ignoré.
module im1es_usb_kbd #(
    parameter MS_TICKS      = 12000,   // cycles de 12 MHz par milliseconde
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
    input  wire [3:0]  x_rlen,
    output reg  [2:0]  x_rd_idx,
    input  wire [7:0]  x_rd_byte,       // = donnée n° x_rd_idx (lecture combinatoire)
    output reg         bus_reset,
    input  wire        line_j,
    input  wire        line_se0,
    // événements vers le domaine CPU (poignée de main toggle)
    output reg  [15:0] ev_data,
    output reg         ev_tgl,
    input  wire        ev_ack_tgl,       // venu du domaine CPU (non synchronisé)
    // état
    output reg  [3:0]  step,
    output wire        enumerated,
    output reg         err_seen          // au moins une erreur depuis le dernier reset bus
);
    localparam [2:0] RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2,
                     RES_DATA0 = 3'd3, RES_DATA1 = 3'd4, RES_ERR = 3'd5;
    localparam [1:0] C_SETUP = 2'd0, C_IN = 2'd1, C_OUT0 = 2'd2, C_KEEP = 2'd3;

    assign enumerated = (step == 4'd8);

    // ---- Tick d'une milliseconde ----
    reg [15:0] mscnt;
    reg        tick;
    // Filtre anti-parasites sur la ligne J : compteur 0..15 qui monte quand la ligne est à J et descend sinon ;
    // jf = 1 quand il atteint 8 (ignore les impulsions de moins de 8 cycles de 12 MHz, soit 0,67 us)
    reg [3:0]  jc;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) jc <= 4'd0;
        else if (line_j) begin if (jc != 4'd15) jc <= jc + 4'd1; end
        else begin if (jc != 4'd0) jc <= jc - 4'd1; end
    wire       jf = (jc >= 4'd8);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin mscnt <= 16'd0; tick <= 1'b0; end
        else if (mscnt == MS_TICKS - 1) begin mscnt <= 16'd0; tick <= 1'b1; end
        else begin mscnt <= mscnt + 16'd1; tick <= 1'b0; end
    end

    // ---- Synchronisation de l'acquittement venu du domaine CPU ----
    reg [1:0] ack_s;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) ack_s <= 2'b00; else ack_s <= {ack_s[0], ev_ack_tgl};
    wire ev_busy = (ev_tgl != ack_s[1]);

    // ---- Requêtes de contrôle (8 octets, octet 0 dans [7:0]) ----
    function [63:0] setup_of;
        input [3:0] s;
        case (s)
            4'd2:    setup_of = 64'h0008_0000_0100_0680;   // 80 06 00 01 00 00 08 00
            4'd3:    setup_of = 64'h0000_0000_0001_0500;   // 00 05 01 00 00 00 00 00
            4'd4:    setup_of = 64'h0009_0000_0200_0680;   // 80 06 00 02 00 00 09 00
            4'd5:    setup_of = 64'h0000_0000_0001_0900;   // 00 09 01 00 00 00 00 00
            4'd6:    setup_of = 64'h0000_0000_0000_0B21;   // 21 0B 00 00 00 00 00 00
            default: setup_of = 64'h0000_0000_0000_0A21;   // 21 0A 00 00 00 00 00 00
        endcase
    endfunction
    function [3:0] wlen_of;                                // longueur de l'étape données
        input [3:0] s;
        wlen_of = (s == 4'd2) ? 4'd8 : (s == 4'd4) ? 4'd9 : 4'd0;
    endfunction

    // ---- États ----
    localparam [4:0] M_CONN = 5'd0,  M_RST = 5'd1,  M_RSTW = 5'd2,  M_WAIT = 5'd3,
                     M_XWAIT = 5'd4, M_SETUP = 5'd5, M_ISS_DIN = 5'd6, M_ISS_SOUT = 5'd7,
                     M_ISS_SIN = 5'd8, M_CHECK = 5'd9, M_COPY = 5'd10, M_NEXT = 5'd11,
                     M_DONE = 5'd12, M_POLLW = 5'd13, M_POLL = 5'd14, M_PCOPY = 5'd15,
                     M_EVT = 5'd16;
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
    reg [3:0]  got;            // octets de descripteur reçus
    reg [7:0]  desc0, desc1;   // 2 premiers octets du descripteur (vérification)
    reg [7:0]  rep  [0:7];     // rapport reçu
    reg [7:0]  prev [0:5];     // touches du rapport précédent
    reg        ptog;           // DATA0/DATA1 attendu sur EP1
    reg [2:0]  ei;             // index de touche (génération des événements)
    reg [1:0]  disc;           // millisecondes de SE0 vues (déconnexion)
    integer    j;

    wire [6:0] dev_addr = (step <= 4'd3) ? 7'd0 : 7'd1;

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
    // Attendre n millisecondes (avec keep-alive), puis aller en « st »
    task wait_then;
        input [7:0] n; input [4:0] st;
        begin
            wait_ms <= n; cnt <= 8'd0; after <= st; ms <= M_WAIT;
        end
    endtask
    // Reset du bus (étape 1)
    task go_reset;
        begin
            step <= 4'd1; cnt <= 8'd0; errc <= 2'd0; nakc <= 8'd0; ms <= M_RST;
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
            wait_ms <= 8'd1; errc <= 2'd0; nakc <= 8'd0; tog <= 1'b0; got <= 4'd0;
            desc0 <= 8'd0; desc1 <= 8'd0; ptog <= 1'b0; ei <= 3'd0; disc <= 2'd0;
            x_go <= 1'b0; x_cmd <= C_KEEP; x_addr <= 7'd0; x_ep <= 4'd0; x_setup <= 64'd0;
            x_rd_idx <= 3'd0; bus_reset <= 1'b0; ev_data <= 16'd0; ev_tgl <= 1'b0;
            step <= 4'd0; err_seen <= 1'b0;
            for (j = 0; j < 8; j = j + 1) rep[j]  <= 8'd0;
            for (j = 0; j < 6; j = j + 1) prev[j] <= 8'd0;
        end else begin
            x_go <= 1'b0;
            case (ms)
            // ---------- Étape 0 : attendre un J stable (D- tiré à 3,3 V par le clavier) ----------
            M_CONN: begin
                step <= 4'd0; bus_reset <= 1'b0;
                // J filtré (jf) : une milliseconde « J » compte +1, une non-J retire 4 (tolère jusqu'à 20 % de parasites)
                if (tick) begin
                    if (!jf) cnt <= (cnt > 8'd3) ? cnt - 8'd4 : 8'd0;
                    else if (cnt == CONNECT_MS - 1) go_reset;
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
            // ---------- Attente de wait_ms millisecondes, keep-alive à chaque ms ----------
            M_WAIT: if (tick) begin
                if (cnt == wait_ms - 1) issue(C_KEEP, 7'd0, 4'd0, after);
                else begin cnt <= cnt + 8'd1; issue(C_KEEP, 7'd0, 4'd0, M_WAIT); end
            end
            // ---------- Transaction en cours ----------
            M_XWAIT: if (x_done) ms <= nxt;
            // ---------- Transfert de contrôle ----------
            M_SETUP: begin
                x_setup <= setup_of(step); got <= 4'd0; tog <= 1'b1; phase <= P_SETUP;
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
                        ms <= (wlen_of(step) != 4'd0) ? M_ISS_DIN : M_ISS_SIN;
                    end else fail;
                P_DIN:
                    if ((x_res == RES_DATA0 && !tog) || (x_res == RES_DATA1 && tog)) begin
                        errc <= 2'd0; nakc <= 8'd0; x_rd_idx <= 3'd0; ms <= M_COPY;
                    end else if (x_res == RES_DATA0 || x_res == RES_DATA1) ms <= M_ISS_DIN;  // doublon
                    else if (x_res == RES_NAK) nak_retry(M_ISS_DIN);
                    else fail;
                P_SOUT:
                    if (x_res == RES_ACK) begin errc <= 2'd0; nakc <= 8'd0; ms <= M_DONE; end
                    else if (x_res == RES_NAK) nak_retry(M_ISS_SOUT);
                    else fail;
                default: // P_SIN : statut = paquet DATA1 vide
                    if (x_res == RES_DATA1 && x_rlen == 4'd0) begin errc <= 2'd0; nakc <= 8'd0; ms <= M_DONE; end
                    else if (x_res == RES_STALL && step == 4'd7) ms <= M_DONE;   // SET_IDLE refusé : toléré
                    else if (x_res == RES_NAK) nak_retry(M_ISS_SIN);
                    else fail;
                endcase
            end
            // Copie des 2 premiers octets du descripteur (1er paquet seulement)
            M_COPY: begin
                if (got == 4'd0 && x_rd_idx == 3'd0) begin
                    desc0 <= x_rd_byte; x_rd_idx <= 3'd1;
                end else begin
                    if (got == 4'd0) desc1 <= x_rd_byte;
                    got <= got + x_rlen; tog <= ~tog; ms <= M_NEXT;
                end
            end
            // Paquet court ou longueur atteinte → étape de statut, sinon IN suivant
            M_NEXT: ms <= (x_rlen < 4'd8 || got >= wlen_of(step)) ? M_ISS_SOUT : M_ISS_DIN;
            // Transfert réussi : vérifications et étape suivante
            M_DONE: begin
                if ((step == 4'd2 && !(desc0 == 8'h12 && desc1 == 8'h01)) ||
                    (step == 4'd4 && !(desc0 == 8'h09 && desc1 == 8'h02)))
                    fail;                                       // descripteur incohérent
                else if (step == 4'd3) begin
                    step <= 4'd4; wait_then(ADDR_WAIT_MS, M_SETUP);   // l'adresse prend effet
                end else if (step == 4'd7) begin
                    step <= 4'd8; ptog <= 1'b0; disc <= 2'd0; cnt <= 8'd0; errc <= 2'd0;
                    for (j = 0; j < 6; j = j + 1) prev[j] <= 8'd0;
                    ms <= M_POLLW;
                end else begin
                    step <= step + 4'd1; ms <= M_SETUP;
                end
            end
            // ---------- Étape 8 : scrutation toutes les POLL_MS ----------
            M_POLLW: if (tick) begin
                if (line_se0) begin                             // D+ et D- à 0 : débranché ?
                    if (disc == 2'd2) begin step <= 4'd0; cnt <= 8'd0; ms <= M_CONN; end
                    else disc <= disc + 2'd1;
                end else begin
                    disc <= 2'd0;
                    if (cnt >= POLL_MS - 1) begin
                        cnt <= 8'd0; issue(C_IN, 7'd1, 4'd1, M_POLL);
                    end else begin
                        cnt <= cnt + 8'd1; issue(C_KEEP, 7'd0, 4'd0, M_POLLW);
                    end
                end
            end
            M_POLL: begin
                if (x_res == RES_DATA0 || x_res == RES_DATA1) begin
                    errc <= 2'd0;
                    if ((x_res == RES_DATA1) == ptog) begin      // bon toggle : nouveau rapport
                        ptog <= ~ptog; x_rd_idx <= 3'd0; ms <= M_PCOPY;
                    end else ms <= M_POLLW;                      // doublon ignoré
                end else if (x_res == RES_ERR) begin
                    err_seen <= 1'b1;
                    if (errc == 2'd2) go_reset;
                    else begin errc <= errc + 2'd1; ms <= M_POLLW; end
                end else ms <= M_POLLW;                          // NAK (rien de neuf) ou STALL
            end
            // Copie du rapport : 8 octets, ceux qui manquent valent 0
            M_PCOPY: begin
                rep[x_rd_idx] <= ({1'b0, x_rd_idx} < x_rlen) ? x_rd_byte : 8'h00;
                x_rd_idx <= x_rd_idx + 3'd1;
                if (x_rd_idx == 3'd7) begin ei <= 3'd0; ms <= M_EVT; end
            end
            // Un événement par touche nouvelle, puis mémorisation du rapport
            M_EVT: begin
                if (rollover) ms <= M_POLLW;                     // « trop de touches » : ignoré
                else if (cur_code >= 8'h04 && !in_prev && ev_busy) begin
                    // on attend que le domaine CPU ait acquitté l'événement précédent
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
