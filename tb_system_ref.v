// =============================================================================
//  IM-1 — bancs de test SYSTÈME de la référence
// =============================================================================
//  Un fichier, plusieurs bancs (choisis avec -s) :
//    tb_tmds_ref    encodeur TMDS comparé à un modèle de la norme DVI + décodage
//    tb_video_ref   image complète décodée pixel par pixel (texte, couleurs, curseur, synchros)
//    tb_uart_ref    UART émission / réception
//    tb_usb_ref     hôte USB + faux clavier : énumération, CRC, erreurs injectées,
//                   toggles, événements touches, débranchement / rebranchement
//    tb_system_ref  im1r_core complet : le moniteur est piloté au clavier USB simulé
//    tb_top_ref     im1r_top avec des modèles simples des primitives Gowin
//
//  Lancement (depuis la racine du dépôt) : ./run_tests.sh   — ou à la main, par exemple :
//    iverilog -g2005 -DIM1_SIM -s tb_usb_ref -o tb_usb tb_system_ref.v im1_ref.v && vvp tb_usb
//
//  Les modules fake_keyboard et les modèles de primitives Gowin (rPLL, CLKDIV,
//  OSER10, TLVDS_OBUF) sont des modèles de SIMULATION seulement.
// =============================================================================
`timescale 1ns/1ps


// =============================================================================
//  Faux clavier USB low-speed (modèle comportemental, indépendant de l'hôte)
// =============================================================================
//  Écrit avec des délais (#) au lieu d'une horloge : c'est une implémentation
//  différente de celle de l'hôte, ce qui évite qu'une même erreur se retrouve
//  des deux côtés. Il répond aux requêtes standard, garde un journal de ce qu'il
//  reçoit, et peut injecter des fautes.
//  Étape 5 : le même modèle sait faire un appareil FULL-SPEED (FS = 1, BIT = 83.333 ns : tirage sur D+, J et K inversés)
//  et plusieurs sortes d'appareils (KIND) : 0 clavier HID boot, 1 clé USB (classe 8 / 6 / 0x50), 2 autre chose (imprimante,
//  classe 7). MPS = taille des paquets de l'endpoint 0 (8 en low-speed ; 8, 16, 32 ou 64 en full-speed).
module fake_keyboard (inout wire dp, inout wire dm);
    parameter real BIT = 666.667;              // ns par bit à 1,5 Mbit/s (full-speed : 83.333)
    parameter      FS   = 0;                   // 1 = full-speed
    parameter      KIND = 0;                   // 0 clavier, 1 clé USB, 2 autre
    parameter      MPS  = 8;                   // taille des paquets de l'EP0
    parameter      BMPS = 64;                  // KIND 1 : taille des paquets des endpoints bulk (8, 16, 32 ou 64)
    parameter      NSEC = 1000;                // KIND 1 : nombre de secteurs de 512 octets
    parameter      IMG  = "";                  // KIND 1 : si non vide, fichier image lu a la demande (secteur L = octets 512*L ...) au lieu du motif de secbyte ;
                                               //          ouvert en lecture/ecriture : WRITE(10) (etape 8) y ecrit les secteurs
    localparam [1:0] JV = FS ? 2'b10 : 2'b01;  // {D+, D-} à l'état J
    localparam [1:0] KV = FS ? 2'b01 : 2'b10;  //             à l'état K
    wire is_J = FS ? (dp === 1'b1 && dm === 1'b0) : (dp === 1'b0 && dm === 1'b1);
    wire is_K = FS ? (dp === 1'b0 && dm === 1'b1) : (dp === 1'b1 && dm === 1'b0);

    // ---- Électrique : tirage 1,5 kΩ sur D- (low-speed) ou sur D+ (full-speed) quand il est branché ----
    reg connected = 1'b1;
    assign (pull1, highz0) dm = (FS == 0) ? connected : 1'b0;
    assign (pull1, highz0) dp = (FS != 0) ? connected : 1'b0;
    reg oe = 1'b0, odp = 1'b0, odm = 1'b1;
    assign dp = oe ? odp : 1'bz;
    assign dm = oe ? odm : 1'bz;

    localparam [7:0] P_OUT = 8'hE1, P_IN = 8'h69, P_SETUP = 8'h2D, P_D0 = 8'hC3, P_D1 = 8'h4B,
                     P_ACK = 8'hD2, P_NAK = 8'h5A, P_STALL = 8'h1E;

    // ---- État de l'appareil ----
    reg  [6:0] addr = 7'd0, pend_addr = 7'd0;
    reg        addr_pend = 1'b0, configured = 1'b0, ep1_tog = 1'b0, cin_tog = 1'b0;
    reg  [7:0] protocol = 8'hFF;
    integer    ctrl_stage = 0;          // 0 rien, 1 données IN, 2 statut IN, 3 statut OUT, 4 STALL
    reg  [7:0] cin [0:63];
    integer    cin_len = 0, cin_off = 0;
    reg  [7:0] st [0:7];                // dernière requête SETUP

    // ---- Descripteurs (clavier HP fictif) ----
    reg  [7:0] dev_desc [0:17];
    reg  [7:0] cfg_desc [0:33];
    integer    cfg_len = 34;
    integer i;
    initial begin
        {dev_desc[0],dev_desc[1],dev_desc[2],dev_desc[3],dev_desc[4],dev_desc[5],dev_desc[6],dev_desc[7],
         dev_desc[8],dev_desc[9],dev_desc[10],dev_desc[11],dev_desc[12],dev_desc[13],dev_desc[14],
         dev_desc[15],dev_desc[16],dev_desc[17]} =
        {8'h12,8'h01,8'h10,8'h01,8'h00,8'h00,8'h00,8'h08,8'hF0,8'h03,8'h4A,8'h13,8'h00,8'h01,8'h01,8'h02,8'h00,8'h01};
        {cfg_desc[0],cfg_desc[1],cfg_desc[2],cfg_desc[3],cfg_desc[4],cfg_desc[5],cfg_desc[6],cfg_desc[7],cfg_desc[8]} =
        {8'h09,8'h02,8'h22,8'h00,8'h01,8'h01,8'h00,8'hA0,8'h32};                       // configuration
        {cfg_desc[9],cfg_desc[10],cfg_desc[11],cfg_desc[12],cfg_desc[13],cfg_desc[14],cfg_desc[15],cfg_desc[16],cfg_desc[17]} =
        {8'h09,8'h04,8'h00,8'h00,8'h01,8'h03,8'h01,8'h01,8'h00};                       // interface HID boot clavier
        {cfg_desc[18],cfg_desc[19],cfg_desc[20],cfg_desc[21],cfg_desc[22],cfg_desc[23],cfg_desc[24],cfg_desc[25],cfg_desc[26]} =
        {8'h09,8'h21,8'h11,8'h01,8'h00,8'h01,8'h22,8'h41,8'h00};                       // HID
        {cfg_desc[27],cfg_desc[28],cfg_desc[29],cfg_desc[30],cfg_desc[31],cfg_desc[32],cfg_desc[33]} =
        {8'h07,8'h05,8'h81,8'h03,8'h08,8'h00,8'h0A};                                    // endpoint 1 IN
        dev_desc[7] = MPS;
        if (KIND == 1) begin                                                            // clé USB : classe 8, sous-classe 6, protocole 0x50
            cfg_desc[2] = 8'h20; cfg_desc[3] = 8'h00;
            {cfg_desc[9],cfg_desc[10],cfg_desc[11],cfg_desc[12],cfg_desc[13],cfg_desc[14],cfg_desc[15],cfg_desc[16],cfg_desc[17]} =
            {8'h09,8'h04,8'h00,8'h00,8'h02,8'h08,8'h06,8'h50,8'h00};
            {cfg_desc[18],cfg_desc[19],cfg_desc[20],cfg_desc[21],cfg_desc[22],cfg_desc[23],cfg_desc[24]} =
            {8'h07,8'h05,8'h81,8'h02,8'h40,8'h00,8'h00};                                // bulk IN 1
            {cfg_desc[25],cfg_desc[26],cfg_desc[27],cfg_desc[28],cfg_desc[29],cfg_desc[30],cfg_desc[31]} =
            {8'h07,8'h05,8'h02,8'h02,8'h40,8'h00,8'h00};                                // bulk OUT 2
            cfg_desc[22] = BMPS; cfg_desc[29] = BMPS;
            cfg_len = 32;
        end else if (KIND == 2) begin                                                   // imprimante : classe 7, sous-classe 1, protocole 2
            cfg_desc[2] = 8'h12; cfg_desc[3] = 8'h00;
            {cfg_desc[9],cfg_desc[10],cfg_desc[11],cfg_desc[12],cfg_desc[13],cfg_desc[14],cfg_desc[15],cfg_desc[16],cfg_desc[17]} =
            {8'h09,8'h04,8'h00,8'h00,8'h00,8'h07,8'h01,8'h02,8'h00};
            cfg_len = 18;
        end
    end

    // ---- File de rapports clavier (8 octets chacun) ----
    reg  [7:0] rq [0:8191];
    integer    rq_head = 0, rq_tail = 0;
    task queue_report;
        input [7:0] m, k0, k1, k2, k3, k4, k5;
        begin
            rq[rq_tail*8+0] = m;  rq[rq_tail*8+1] = 8'h00;
            rq[rq_tail*8+2] = k0; rq[rq_tail*8+3] = k1; rq[rq_tail*8+4] = k2;
            rq[rq_tail*8+5] = k3; rq[rq_tail*8+6] = k4; rq[rq_tail*8+7] = k5;
            rq_tail = rq_tail + 1;
        end
    endtask
    // appui puis relâchement d'une touche
    task tap;
        input [7:0] m, k;
        begin
            queue_report(m, k, 0, 0, 0, 0, 0);
            queue_report(0, 0, 0, 0, 0, 0, 0);
        end
    endtask

    // ---- Journal ----
    reg  [7:0] slog [0:2047];           // requêtes SETUP reçues : 8 octets + 2 octets de CRC
    integer    n_setup = 0, n_reset = 0, n_keep = 0, n_bad = 0, n_ep1_data = 0;
    integer    n_sof = 0, n_sof_bad = 0, n_frame_jump = 0, last_frame = -1;    // paquets SOF reçus (full-speed) : CRC5 et numéros consécutifs
    reg        seen_tok_2d0010 = 0, seen_tok_2d01e8 = 0, seen_tok_6981 = 0;

    // ---- Injection de fautes (une seule fois chacune) ----
    reg inj_crc_once = 1'b0;            // 1er paquet de données de contrôle : CRC faux
    reg inj_nak_status_once = 1'b0;     // 1re étape de statut IN : NAK
    reg inj_lose_ack_once = 1'b0;       // 1er rapport EP1 : on fait comme si l'ACK était perdu
    reg stall_set_idle = 1'b0;          // SET_IDLE → STALL (certains claviers le font)

    // ---- CRC (calcul indépendant) ----
    function [4:0] crc5f;
        input [10:0] d;
        integer j; reg [4:0] c;
        begin
            c = 5'h1F;
            for (j = 0; j < 11; j = j + 1)
                c = (d[j] ^ c[4]) ? ({c[3:0], 1'b0} ^ 5'b00101) : {c[3:0], 1'b0};
            crc5f = c;
        end
    endfunction
    reg  [7:0] pk  [0:79];              // paquet reçu (sans SYNC)
    integer    plen;
    reg        pk_ok;
    reg  [7:0] tp  [0:79];              // paquet à émettre
    function [15:0] crc16_pk;           // sur pk[from .. to-1]
        input integer from, to;
        integer a, j; reg [15:0] c;
        begin
            c = 16'hFFFF;
            for (a = from; a < to; a = a + 1)
                for (j = 0; j < 8; j = j + 1)
                    c = (pk[a][j] ^ c[15]) ? ({c[14:0], 1'b0} ^ 16'h8005) : {c[14:0], 1'b0};
            crc16_pk = c;
        end
    endfunction
    function [15:0] crc16_tp;
        input integer from, to;
        integer a, j; reg [15:0] c;
        begin
            c = 16'hFFFF;
            for (a = from; a < to; a = a + 1)
                for (j = 0; j < 8; j = j + 1)
                    c = (tp[a][j] ^ c[15]) ? ({c[14:0], 1'b0} ^ 16'h8005) : {c[14:0], 1'b0};
            crc16_tp = c;
        end
    endfunction

    // ---- Réception d'un paquet (gère aussi reset bus et keep-alive) ----
    // (declarees ici, avant la tache rx_pkt qui les remet a 0 : Icarus 13 refuse une variable employee avant sa declaration)
    reg        ep2_tog = 1'b0;
    integer    bphase = 0, cbw_n = 0, b_dlen = 0, b_off = 0, nak_left = 0;
    reg have_pending = 1'b0;            // un paquet déjà reçu reste à traiter
    task rx_pkt;
        integer ones, nb, done, err;
        reg prev_j, lvl_j, b;
        reg [7:0] sh;
        real t0;
        begin
            done = 0;
            while (!done) begin
                wait (!is_J);                                       // la ligne quitte J
                if (dp === 1'b0 && dm === 1'b0) begin               // SE0
                    t0 = $realtime;
                    wait (!(dp === 1'b0 && dm === 1'b0));
                    if ($realtime - t0 > 2500.0) begin             // reset bus (> 2,5 µs)
                        n_reset = n_reset + 1; addr = 0; configured = 0; ctrl_stage = 0;
                        addr_pend = 0; ep1_tog = 0; ep2_tog = 0; bphase = 0; cbw_n = 0;
                    end else n_keep = n_keep + 1;
                end else if (is_K) begin                            // K : début de SYNC
                    #(BIT/2);
                    prev_j = 1'b1; ones = 0; nb = 0; sh = 8'h00; plen = -1; err = 0;
                    while (!(dp === 1'b0 && dm === 1'b0)) begin
                        lvl_j = is_J;
                        b = (lvl_j == prev_j); prev_j = lvl_j;
                        if (ones == 6) begin if (b) err = 1; ones = 0; end
                        else begin
                            ones = b ? ones + 1 : 0;
                            sh = {b, sh[7:1]}; nb = nb + 1;
                            if (nb == 8) begin
                                nb = 0;
                                if (plen < 0) begin if (sh != 8'h80) err = 1; plen = 0; end
                                else if (plen < 80) begin pk[plen] = sh; plen = plen + 1; end
                                else err = 1;
                            end
                        end
                        #(BIT);
                    end
                    wait (is_J);                                    // fin de l'EOP
                    pk_ok = (err == 0) && (plen > 0) && (pk[0][3:0] == ~pk[0][7:4]);
                    if (!pk_ok) n_bad = n_bad + 1;
                    else if (plen == 3 && pk[0] == 8'hA5) begin                 // SOF : CRC5 juste, numéro de trame +1
                        n_sof = n_sof + 1;
                        if (crc5f({pk[2][2:0], pk[1]}) != ~{pk[2][3], pk[2][4], pk[2][5], pk[2][6], pk[2][7]}) n_sof_bad = n_sof_bad + 1;
                        if (last_frame >= 0 && {pk[2][2:0], pk[1]} != ((last_frame + 1) % 2048)) n_frame_jump = n_frame_jump + 1;
                        last_frame = {pk[2][2:0], pk[1]};
                    end
                    done = 1;
                end else #(BIT/8);
            end
        end
    endtask

    // ---- Émission d'un paquet tp[0..n-1] ----
    task tx_pkt;
        input integer n;
        integer a, j, ones;
        reg lvl_j; reg [7:0] by;
        begin
            #(2*BIT);                                               // délai de réponse
            oe = 1'b1; lvl_j = 1'b1; {odp, odm} = JV; ones = 0;
            for (a = -1; a < n; a = a + 1) begin
                by = (a < 0) ? 8'h80 : tp[a];
                for (j = 0; j < 8; j = j + 1) begin
                    if (by[j] == 1'b0) begin lvl_j = ~lvl_j; ones = 0; end
                    else ones = ones + 1;
                    {odp, odm} = lvl_j ? JV : KV;
                    #(BIT);
                    if (ones == 6) begin                            // bit de stuffing
                        lvl_j = ~lvl_j; ones = 0;
                        {odp, odm} = lvl_j ? JV : KV;
                        #(BIT);
                    end
                end
            end
            {odp, odm} = 2'b00; #(2*BIT);                           // EOP
            {odp, odm} = JV; #(BIT);
            oe = 1'b0;
        end
    endtask
    task tx_hs;                                                     // poignée de main
        input [7:0] pid;
        begin tp[0] = pid; tx_pkt(1); end
    endtask
    task tx_data;                                                   // tp[1..n] déjà remplis
        input [7:0] pid; input integer n; input bad_crc;
        reg [15:0] c;
        begin
            tp[0] = pid;
            c = crc16_tp(1, n + 1);
            c = ~c;
            tp[n+1] = {c[8], c[9], c[10], c[11], c[12], c[13], c[14], c[15]};
            tp[n+2] = {c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7]};
            if (bad_crc) tp[n+2] = tp[n+2] ^ 8'h01;
            tx_pkt(n + 3);
        end
    endtask

    // =========================================================================
    //  Clé USB (KIND 1) : protocole BOT (« Bulk-Only Transport ») + commandes SCSI, comme un vrai lecteur
    //   EP1 IN (bulk), EP2 OUT (bulk). Phases : 0 repos, 1 données à envoyer, 2 CSW à envoyer, 3 STALL (erreur)
    // =========================================================================
    reg  [7:0] cbw  [0:30];
    reg  [7:0] bdat [0:511];
    reg [31:0] b_tag = 32'd0;
    integer    b_stat = 0;
    integer    sense_key = 0;
    // réglages d'un test
    integer    nrdy_left = 0;               // les n premiers TEST UNIT READY répondent « pas prête » (CSW d'état 1)
    integer    nak_per_cmd = 0;             // NAK avant les données et avant le CSW de chaque commande
    reg [31:0] stall_lba = 32'hFFFF_FFFF;   // lire ce secteur : STALL sur l'endpoint d'entrée (comme un vrai lecteur en erreur)
    reg        inj_csw_fail = 1'b0;         // le prochain READ(10) envoie ses données puis un CSW d'état 1 (sense key 3)
    reg        inj_lose_ack_bulk = 1'b0;    // le prochain ACK de l'hôte sur l'endpoint d'entrée est « perdu »
    reg        inj_nak_out_once = 1'b0;     // le prochain paquet OUT reçoit un NAK
    reg        inj_bad_csw = 1'b0;          // le prochain CSW porte une mauvaise signature
    reg [31:0] bad_blk = 32'd0;             // si non nul : taille de bloc annoncée par READ CAPACITY (au lieu de 512)
    // etape 8 : WRITE(10) (2A) : phase de donnees OUT (bphase 4) de 512 octets, ecrite dans l'image IMG ; sinon dans le journal wlog
    reg  [7:0] wdat [0:511];
    integer    w_off = 0, n_write = 0, n_wdup = 0;
    reg [31:0] w_lba = 32'd0, last_wlba = 32'hFFFF_FFFF;
    reg        inj_wp = 1'b0;               // le prochain WRITE(10) : donnees recues puis CSW d'etat 1, sense key 7 (cle protegee), RIEN n'est ecrit
    reg        inj_stall_wr = 1'b0;         // le prochain paquet de donnees OUT recoit un STALL (une seule fois)
    integer    nak_wr_left = 0;             // les n prochains paquets de donnees OUT recoivent un NAK
    reg        inj_drop_ack_wr = 1'b0;      // le prochain paquet de donnees OUT est pris mais SON ACK N'EST PAS ENVOYE (l'hote renverra le meme : doublon)
    integer    drop_off = -1;               // l'ACK du paquet de donnees OUT qui commence a cet octet du secteur n'est pas envoye (une seule fois)
    reg [31:0] wfail_lba = 32'hFFFF_FFFF;   // ecrire ce secteur : CSW d'etat 1, sense key 3 (erreur support), rien d'ecrit
    reg [7:0]  wlog [0:511];                // dernier secteur recu (sans IMG)
    // statistiques
    integer    n_cbw = 0, n_tur = 0, n_sense = 0, n_cap = 0, n_read = 0, n_csw = 0, n_bad_cbw = 0, n_out_dup = 0, n_stall_sent = 0, n_lost_ack = 0;
    reg [31:0] last_lba = 32'hFFFF_FFFF;
    function [7:0] secbyte;                 // octet j du secteur L : motif connu ; 55 AA aux octets 510 / 511 du secteur 0
        input [31:0] L; input integer j;
        begin
            if (L == 0 && j == 510) secbyte = 8'h55;
            else if (L == 0 && j == 511) secbyte = 8'hAA;
            else secbyte = (j*13 + L*101 + (j/256)*7) & 8'hFF;
        end
    endfunction
    integer img_fd = 0, img_r;
    initial if (IMG != "") img_fd = $fopen(IMG, "r+b");
    task process_cbw;
        integer k; reg [31:0] lb;
        begin
            n_cbw = n_cbw + 1;
            if (!(cbw[0] == 8'h55 && cbw[1] == 8'h53 && cbw[2] == 8'h42 && cbw[3] == 8'h43 && cbw[13] == 8'h00)) begin
                n_bad_cbw = n_bad_cbw + 1; bphase = 0;
            end else begin
                b_tag = {cbw[7], cbw[6], cbw[5], cbw[4]};
                b_stat = 0; b_dlen = 0; b_off = 0; bphase = 2; nak_left = nak_per_cmd;
                case (cbw[15])
                8'h00: begin
                    n_tur = n_tur + 1;
                    if (nrdy_left > 0) begin nrdy_left = nrdy_left - 1; b_stat = 1; sense_key = 2; end
                    else sense_key = 0;
                end
                8'h03: begin
                    n_sense = n_sense + 1;
                    for (k = 0; k < 18; k = k + 1) bdat[k] = 8'h00;
                    bdat[0] = 8'h70; bdat[2] = sense_key; bdat[7] = 8'd10; bdat[12] = 8'h3A;
                    b_dlen = 18; bphase = 1;
                end
                8'h25: begin
                    n_cap = n_cap + 1;
                    lb = NSEC - 1;
                    bdat[0] = lb[31:24]; bdat[1] = lb[23:16]; bdat[2] = lb[15:8]; bdat[3] = lb[7:0];
                    {bdat[4], bdat[5], bdat[6], bdat[7]} = (bad_blk != 0) ? bad_blk : 32'h0000_0200;
                    b_dlen = 8; bphase = 1;
                end
                8'h2A: begin
                    lb = {cbw[17], cbw[18], cbw[19], cbw[20]};
                    w_lba = lb; w_off = 0;
                    if (lb >= NSEC) begin b_stat = 1; sense_key = 5; end    // (l'hote ne devrait pas arriver la : il verifie la taille)
                    else bphase = 4;
                end
                8'h28: begin
                    lb = {cbw[17], cbw[18], cbw[19], cbw[20]};
                    last_lba = lb; n_read = n_read + 1;
                    if (lb >= NSEC) begin b_stat = 1; sense_key = 5; end
                    else if (lb == stall_lba) begin bphase = 3; stall_lba = 32'hFFFF_FFFF; end
                    else begin
                        if (IMG != "") begin
                            img_r = $fseek(img_fd, lb * 512, 0);
                            img_r = $fread(bdat, img_fd, 0, 512);
                        end else
                            for (k = 0; k < 512; k = k + 1) bdat[k] = secbyte(lb, k);
                        b_dlen = 512; bphase = 1;
                        if (inj_csw_fail) begin inj_csw_fail = 1'b0; b_stat = 1; sense_key = 3; end
                    end
                end
                default: begin b_stat = 1; sense_key = 5; end
                endcase
            end
        end
    endtask
    // un jeton IN sur l'endpoint 1 d'une clé
    task bot_in;
        integer k, nb;
        begin
            if (!configured) tx_hs(P_STALL);
            else if (bphase == 0) tx_hs(P_NAK);
            else if (bphase == 3) begin n_stall_sent = n_stall_sent + 1; tx_hs(P_STALL); end
            else if (nak_left > 0) begin nak_left = nak_left - 1; tx_hs(P_NAK); end
            else begin
                if (bphase == 1) begin
                    nb = b_dlen - b_off; if (nb > BMPS) nb = BMPS;
                    for (k = 0; k < nb; k = k + 1) tp[1+k] = bdat[b_off + k];
                end else begin                                          // CSW
                    nb = 13;
                    tp[1] = 8'h55; tp[2] = 8'h53; tp[3] = 8'h42; tp[4] = 8'h53;
                    if (inj_bad_csw) tp[1] = 8'h56;
                    tp[5] = b_tag[7:0]; tp[6] = b_tag[15:8]; tp[7] = b_tag[23:16]; tp[8] = b_tag[31:24];
                    tp[9] = 8'h00; tp[10] = 8'h00; tp[11] = 8'h00; tp[12] = 8'h00; tp[13] = b_stat;
                end
                tx_data(ep1_tog ? P_D1 : P_D0, nb, 1'b0);
                rx_pkt;
                if (pk_ok && plen == 1 && pk[0] == P_ACK) begin
                    if (inj_lose_ack_bulk) begin inj_lose_ack_bulk = 1'b0; n_lost_ack = n_lost_ack + 1; end
                    else begin
                        ep1_tog = ~ep1_tog;
                        if (bphase == 1) begin
                            b_off = b_off + nb;
                            if (b_off >= b_dlen) begin bphase = 2; nak_left = nak_per_cmd; end
                        end else begin bphase = 0; n_csw = n_csw + 1; inj_bad_csw = 1'b0; end
                    end
                end else have_pending = 1'b1;
            end
        end
    endtask
    // un jeton OUT sur l'endpoint 2 d'une clé : morceaux du CBW (31 octets)
    task bot_out;
        integer k, nb;
        begin
            rx_pkt;
            if (configured && pk_ok && (pk[0] == P_D0 || pk[0] == P_D1) && crc16_pk(1, plen) == 16'h800D) begin
                if (inj_nak_out_once) begin inj_nak_out_once = 1'b0; tx_hs(P_NAK); end
                else if (bphase == 4 && inj_stall_wr) begin inj_stall_wr = 1'b0; tx_hs(P_STALL); end
                else if (bphase == 4 && nak_wr_left > 0) begin nak_wr_left = nak_wr_left - 1; tx_hs(P_NAK); end
                else if (bphase == 4) begin                             // WRITE(10) : paquets de donnees
                    if ((pk[0] == P_D1) == ep2_tog) begin
                        nb = plen - 3;
                        for (k = 0; k < nb; k = k + 1) if (w_off + k < 512) wdat[w_off + k] = pk[1+k];
                        w_off = w_off + nb; ep2_tog = ~ep2_tog;
                        if (inj_drop_ack_wr) inj_drop_ack_wr = 1'b0; else if (drop_off == w_off - nb) drop_off = -1; else tx_hs(P_ACK);
                        if (w_off >= 512) begin
                            n_write = n_write + 1; last_wlba = w_lba;
                            if (inj_wp) begin inj_wp = 1'b0; b_stat = 1; sense_key = 7; end
                            else if (w_lba == wfail_lba) begin wfail_lba = 32'hFFFF_FFFF; b_stat = 1; sense_key = 3; end
                            else if (IMG != "") begin
                                img_r = $fseek(img_fd, w_lba * 512, 0);
                                for (k = 0; k < 512; k = k + 1) $fwrite(img_fd, "%c", wdat[k]);
                                $fflush(img_fd);
                            end else
                                for (k = 0; k < 512; k = k + 1) wlog[k] = wdat[k];
                            bphase = 2; nak_left = nak_per_cmd;
                        end
                    end else begin n_wdup = n_wdup + 1; tx_hs(P_ACK); end   // doublon : on acquitte sans le prendre
                end
                else if ((pk[0] == P_D1) == ep2_tog) begin
                    nb = plen - 3;
                    for (k = 0; k < nb; k = k + 1) if (cbw_n + k < 31) cbw[cbw_n + k] = pk[1+k];
                    cbw_n = cbw_n + nb; ep2_tog = ~ep2_tog;
                    tx_hs(P_ACK);
                    if (nb < BMPS || cbw_n >= 31) begin process_cbw; cbw_n = 0; end
                end else begin n_out_dup = n_out_dup + 1; tx_hs(P_ACK); end     // doublon : on acquitte sans le prendre
            end
        end
    endtask

    // ---- Traitement d'une requête SETUP ----
    task handle_setup;
        integer wlen;
        begin
            wlen = {st[7], st[6]};
            if (st[0] == 8'h80 && st[1] == 8'h06 && st[3] == 8'h01) begin
                for (i = 0; i < 18; i = i + 1) cin[i] = dev_desc[i];
                cin_len = (wlen < 18) ? wlen : 18; cin_off = 0; cin_tog = 1; ctrl_stage = 1;
            end else if (st[0] == 8'h80 && st[1] == 8'h06 && st[3] == 8'h02) begin
                for (i = 0; i < 34; i = i + 1) cin[i] = cfg_desc[i];
                cin_len = (wlen < cfg_len) ? wlen : cfg_len; cin_off = 0; cin_tog = 1; ctrl_stage = 1;
            end else if (st[0] == 8'h00 && st[1] == 8'h05) begin
                pend_addr = st[2][6:0]; addr_pend = 1; ctrl_stage = 2;
            end else if (st[0] == 8'h00 && st[1] == 8'h09) begin
                configured = 1; ep1_tog = 0; ep2_tog = 0; bphase = 0; cbw_n = 0; ctrl_stage = 2;
            end else if (st[0] == 8'h21 && st[1] == 8'h0B) begin
                protocol = st[2]; ctrl_stage = 2;
            end else if (st[0] == 8'h21 && st[1] == 8'h0A) begin
                ctrl_stage = stall_set_idle ? 4 : 2;
            end else ctrl_stage = 4;
        end
    endtask

    // ---- Boucle principale de l'appareil ----
    integer n, tok_addr, tok_ep;
    initial begin
        forever begin
            if (have_pending) have_pending = 1'b0; else rx_pkt;
            if (pk_ok && plen == 3 && (pk[0] == P_SETUP || pk[0] == P_IN || pk[0] == P_OUT) &&
                crc5f({pk[2][2:0], pk[1]}) == ~{pk[2][3], pk[2][4], pk[2][5], pk[2][6], pk[2][7]}) begin
                tok_addr = pk[1][6:0];
                tok_ep   = {pk[2][2:0], pk[1][7]};
                if ({pk[0], pk[1], pk[2]} == 24'h2D0010) seen_tok_2d0010 = 1;
                if ({pk[0], pk[1], pk[2]} == 24'h2D01E8) seen_tok_2d01e8 = 1;
                if ({pk[0], pk[1], pk[2]} == 24'h698158) seen_tok_6981 = 1;
                if (connected && tok_addr == addr) begin
                    // ======== SETUP ========
                    if (pk[0] == P_SETUP && tok_ep == 0) begin
                        rx_pkt;
                        if (pk_ok && pk[0] == P_D0 && plen == 11 && crc16_pk(1, 11) == 16'h800D) begin
                            for (i = 0; i < 8; i = i + 1) st[i] = pk[1+i];
                            for (i = 0; i < 10; i = i + 1) slog[n_setup*10 + i] = pk[1+i];
                            n_setup = n_setup + 1;
                            tx_hs(P_ACK);
                            handle_setup;
                        end
                    end
                    // ======== IN sur EP0 ========
                    else if (pk[0] == P_IN && tok_ep == 0) begin
                        if (ctrl_stage == 1) begin
                            n = cin_len - cin_off; if (n > MPS) n = MPS;
                            for (i = 0; i < n; i = i + 1) tp[1+i] = cin[cin_off + i];
                            tx_data(cin_tog ? P_D1 : P_D0, n, inj_crc_once);
                            inj_crc_once = 1'b0;
                            rx_pkt;
                            if (pk_ok && plen == 1 && pk[0] == P_ACK) begin
                                cin_off = cin_off + n; cin_tog = ~cin_tog;
                                if (n < MPS || cin_off >= cin_len) ctrl_stage = 3;
                            end else have_pending = 1'b1;
                        end else if (ctrl_stage == 2) begin
                            if (inj_nak_status_once) begin
                                inj_nak_status_once = 1'b0; tx_hs(P_NAK);
                            end else begin
                                tx_data(P_D1, 0, 1'b0);
                                rx_pkt;
                                if (pk_ok && plen == 1 && pk[0] == P_ACK) begin
                                    if (addr_pend) begin addr = pend_addr; addr_pend = 0; end
                                    ctrl_stage = 0;
                                end else have_pending = 1'b1;
                            end
                        end else tx_hs(P_STALL);
                    end
                    // ======== OUT sur EP0 (statut) ========
                    else if (pk[0] == P_OUT && tok_ep == 0) begin
                        rx_pkt;
                        if (pk_ok && (pk[0] == P_D1 || pk[0] == P_D0) && crc16_pk(1, plen) == 16'h800D) begin
                            tx_hs(P_ACK);
                            if (ctrl_stage == 3) ctrl_stage = 0;
                        end
                    end
                    // ======== IN sur EP1 (rapports clavier) ========
                    else if (pk[0] == P_IN && tok_ep == 1 && KIND == 1) bot_in;
                    else if (pk[0] == P_OUT && tok_ep == 2 && KIND == 1) bot_out;
                    else if (pk[0] == P_IN && tok_ep == 1) begin
                        if (!configured) tx_hs(P_STALL);
                        else if (rq_head == rq_tail) tx_hs(P_NAK);
                        else begin
                            for (i = 0; i < 8; i = i + 1) tp[1+i] = rq[rq_head*8 + i];
                            tx_data(ep1_tog ? P_D1 : P_D0, 8, 1'b0);
                            rx_pkt;
                            if (pk_ok && plen == 1 && pk[0] == P_ACK && !inj_lose_ack_once) begin
                                ep1_tog = ~ep1_tog; rq_head = rq_head + 1; n_ep1_data = n_ep1_data + 1;
                            end else if (pk_ok && plen == 1 && pk[0] == P_ACK) begin
                                inj_lose_ack_once = 1'b0;      // ACK « perdu » : on renverra le même
                            end else have_pending = 1'b1;
                        end
                    end
                end
            end
        end
    end
endmodule


// =============================================================================
//  Modèles de simulation des primitives Gowin (pour tb_top_ref uniquement)
// =============================================================================
module rPLL (CLKOUT, LOCK, CLKOUTP, CLKOUTD, CLKOUTD3, RESET, RESET_P, CLKIN, CLKFB,
             FBDSEL, IDSEL, ODSEL, PSDA, DUTYDA, FDLY);
    output reg CLKOUT = 1'b0; output reg LOCK = 1'b0;
    output CLKOUTP, CLKOUTD, CLKOUTD3;
    input RESET, RESET_P, CLKIN, CLKFB;
    input [5:0] FBDSEL, IDSEL, ODSEL; input [3:0] PSDA, DUTYDA, FDLY;
    parameter FCLKIN = "27"; parameter DYN_IDIV_SEL = "false"; parameter IDIV_SEL = 0;
    parameter DYN_FBDIV_SEL = "false"; parameter FBDIV_SEL = 0; parameter DYN_ODIV_SEL = "false";
    parameter ODIV_SEL = 8; parameter PSDA_SEL = "0000"; parameter DYN_DA_EN = "false";
    parameter DUTYDA_SEL = "1000"; parameter CLKOUT_FT_DIR = 1'b1; parameter CLKOUTP_FT_DIR = 1'b1;
    parameter CLKOUT_DLY_STEP = 0; parameter CLKOUTP_DLY_STEP = 0; parameter CLKFB_SEL = "internal";
    parameter CLKOUT_BYPASS = "false"; parameter CLKOUTP_BYPASS = "false"; parameter CLKOUTD_BYPASS = "false";
    parameter DYN_SDIV_SEL = 2; parameter CLKOUTD_SRC = "CLKOUT"; parameter CLKOUTD3_SRC = "CLKOUT";
    parameter DEVICE = "GW2AR-18C";
    // f_out = 27 MHz × (FBDIV_SEL+1) / (IDIV_SEL+1) (entrée supposée à 27 MHz)
    localparam real HALF_NS = 500.0 * (IDIV_SEL + 1) / (27.0 * (FBDIV_SEL + 1));
    initial #1000 LOCK = 1'b1;
    always #(HALF_NS) CLKOUT = ~CLKOUT;
    assign CLKOUTP = CLKOUT; assign CLKOUTD = 1'b0; assign CLKOUTD3 = 1'b0;
endmodule

module CLKDIV (CLKOUT, HCLKIN, RESETN, CALIB);
    output reg CLKOUT = 1'b0;
    input HCLKIN, RESETN, CALIB;
    parameter DIV_MODE = "5"; parameter GSREN = "false";
    integer c = 0;
    always @(posedge HCLKIN) begin          // ÷5 : 3 fronts haut, 2 bas
        c = (c == 4) ? 0 : c + 1;
        CLKOUT <= (c < 3);
    end
endmodule

module OSER10 (Q, D0, D1, D2, D3, D4, D5, D6, D7, D8, D9, PCLK, FCLK, RESET);
    output reg Q = 1'b0;
    input D0, D1, D2, D3, D4, D5, D6, D7, D8, D9, PCLK, FCLK, RESET;
    parameter GSREN = "false"; parameter LSREN = "true";
    reg [9:0] hold = 10'd0, sh = 10'd0;
    integer idx = 0;
    always @(posedge PCLK) hold <= {D9, D8, D7, D6, D5, D4, D3, D2, D1, D0};
    always @(FCLK) begin                    // DDR : un bit sur chaque front de FCLK
        if (idx == 0) sh = hold;
        Q <= sh[idx];
        idx = (idx == 9) ? 0 : idx + 1;
    end
endmodule

module TLVDS_OBUF (O, OB, I);
    output O, OB; input I;
    assign O = I; assign OB = ~I;
endmodule


// =============================================================================
//  tb_tmds_ref : encodeur TMDS
// =============================================================================
module tb_tmds_ref;
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;
    reg  [7:0] d = 0; reg [1:0] c = 0; reg de = 0;
    wire [9:0] q;
    im1r_tmds_encoder dut (.clk(clk), .rst_n(rst_n), .d(d), .c(c), .de(de), .q(q));

    // Modèle de la norme DVI 1.0 (figure 3-5), écrit avec des entiers
    integer cnt_ref = 0;
    function [9:0] dvi_ref;
        input [7:0] D; input [1:0] C; input DE;
        integer n1d, n1q, n0q, j;
        reg [8:0] qm; reg [9:0] o;
        begin
            if (!DE) begin
                cnt_ref = 0;
                case (C) 2'b00: o = 10'b1101010100; 2'b01: o = 10'b0010101011;
                         2'b10: o = 10'b0101010100; default: o = 10'b1010101011; endcase
            end else begin
                n1d = 0; for (j = 0; j < 8; j = j + 1) n1d = n1d + D[j];
                qm[0] = D[0];
                if (n1d > 4 || (n1d == 4 && D[0] == 0)) begin
                    for (j = 1; j < 8; j = j + 1) qm[j] = ~(qm[j-1] ^ D[j]); qm[8] = 0;
                end else begin
                    for (j = 1; j < 8; j = j + 1) qm[j] = qm[j-1] ^ D[j];   qm[8] = 1;
                end
                n1q = 0; for (j = 0; j < 8; j = j + 1) n1q = n1q + qm[j];
                n0q = 8 - n1q;
                if (cnt_ref == 0 || n1q == n0q) begin
                    o[9] = ~qm[8]; o[8] = qm[8]; o[7:0] = qm[8] ? qm[7:0] : ~qm[7:0];
                    if (qm[8] == 0) cnt_ref = cnt_ref + (n0q - n1q); else cnt_ref = cnt_ref + (n1q - n0q);
                end else if ((cnt_ref > 0 && n1q > n0q) || (cnt_ref < 0 && n0q > n1q)) begin
                    o[9] = 1; o[8] = qm[8]; o[7:0] = ~qm[7:0];
                    cnt_ref = cnt_ref + 2*qm[8] + (n0q - n1q);
                end else begin
                    o[9] = 0; o[8] = qm[8]; o[7:0] = qm[7:0];
                    cnt_ref = cnt_ref - 2*(~qm[8] & 1'b1) + (n1q - n0q);
                end
            end
            dvi_ref = o;
        end
    endfunction
    // Décodeur (côté écran)
    function [7:0] dec;
        input [9:0] s;
        reg [7:0] t; integer j;
        begin
            t = s[9] ? ~s[7:0] : s[7:0];
            dec[0] = t[0];
            for (j = 1; j < 8; j = j + 1) dec[j] = s[8] ? (t[j] ^ t[j-1]) : ~(t[j] ^ t[j-1]);
        end
    endfunction

    integer k, err = 0, disp, ones, run;
    reg [9:0] exp; reg [7:0] pd; reg pde; reg [1:0] pc;
    initial begin
        #50 rst_n = 1;
        disp = 0;
        for (k = 0; k < 20000; k = k + 1) begin
            @(negedge clk);
            d = $urandom; c = $urandom; de = (($urandom % 8) != 0);
            pd = d; pde = de; pc = c;
            @(posedge clk); #1;
            exp = dvi_ref(pd, pc, pde);
            if (q !== exp) begin
                if (err < 5) $display("ECHEC TMDS : d=%h de=%b c=%b -> %b au lieu de %b", pd, pde, pc, q, exp);
                err = err + 1;
            end
            if (pde && dec(q) !== pd) begin
                if (err < 5) $display("ECHEC decodage : %h -> %h", pd, dec(q));
                err = err + 1;
            end
            if (pde) begin                       // disparité courante
                ones = q[0]+q[1]+q[2]+q[3]+q[4]+q[5]+q[6]+q[7]+q[8]+q[9];
                disp = disp + 2*ones - 10;
                if (disp > 20 || disp < -20) begin
                    if (err < 5) $display("ECHEC disparite %0d", disp);
                    err = err + 1;
                end
            end else disp = 0;
        end
        if (err == 0) $display("OK   tb_tmds_ref : 20000 symboles conformes a la norme DVI, decodage correct");
        else          $display("ECHEC tb_tmds_ref : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_video_ref : une image entière décodée et comparée pixel par pixel
// =============================================================================
module tb_video_ref;
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;
    wire [11:0] va; reg [15:0] vq;
    reg  [15:0] vram [0:4095];
    always @(posedge clk) vq <= vram[va];                 // VRAM à lecture synchrone
    reg  [11:0] cpos = 12'd85;                            // ligne 1, colonne 5
    reg  [1:0]  cctl = 2'b01;                             // visible, sans clignotement
    wire [9:0]  qr, qg, qb;
    im1r_video #(.FONT_HEX("font_ref.hex")) dut (.pal_en(1'b0), .pal_we(1'b0), .pal_wa(4'd0), .pal_wd(12'd0), .pal_rq(), .clk(clk), .rst_n(rst_n), .vram_addr(va), .vram_q(vq),
        .cursor_pos(cpos), .cursor_ctrl(cctl), .gfx_mode(1'b0), .gfx_colors(8'h0F), .gfx_attr(1'b0), .gfx_fb4(1'b0), .ext_addr(), .ext_q(16'h0000), .attr_addr(), .attr_q(16'h0000), .vframe(),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb));

    reg [7:0] font [0:4095];
    initial $readmemh("font_ref.hex", font);

    function [7:0] dec;
        input [9:0] s;
        reg [7:0] t; integer j;
        begin
            t = s[9] ? ~s[7:0] : s[7:0];
            dec[0] = t[0];
            for (j = 1; j < 8; j = j + 1) dec[j] = s[8] ? (t[j] ^ t[j-1]) : ~(t[j] ^ t[j-1]);
        end
    endfunction
    function [23:0] pal;
        input [3:0] c;
        case (c)
            0: pal = 24'h000000; 1: pal = 24'h0000AA; 2: pal = 24'h00AA00; 3: pal = 24'h00AAAA;
            4: pal = 24'hAA0000; 5: pal = 24'hAA00AA; 6: pal = 24'hAA5500; 7: pal = 24'hAAAAAA;
            8: pal = 24'h555555; 9: pal = 24'h5555FF; 10: pal = 24'h55FF55; 11: pal = 24'h55FFFF;
            12: pal = 24'hFF5555; 13: pal = 24'hFF55FF; 14: pal = 24'hFFFF55; default: pal = 24'hFFFFFF;
        endcase
    endfunction
    function is_ctrl;
        input [9:0] s;
        is_ctrl = (s == 10'b1101010100) || (s == 10'b0010101011) ||
                  (s == 10'b0101010100) || (s == 10'b1010101011);
    endfunction
    function [1:0] ctrl_val;
        input [9:0] s;
        ctrl_val = (s == 10'b1101010100) ? 2'b00 : (s == 10'b0010101011) ? 2'b01 :
                   (s == 10'b0101010100) ? 2'b10 : 2'b11;
    endfunction

    // Position (x, y) retardée de 3 cycles = pixel présent sur les sorties TMDS
    reg [9:0] x1, y1, x2, y2, x3, y3;
    always @(posedge clk) begin
        x1 <= dut.x; y1 <= dut.y; x2 <= x1; y2 <= y1; x3 <= x2; y3 <= y2;
    end

    integer k, err = 0, npix = 0, nhs = 0, nvs_lines = 0, hs_len = 0;
    reg [23:0] exp_rgb; reg [15:0] cel; reg bit_on; integer col, row, ln, px; reg [1:0] cv; reg [19:0] prev_pos = 20'hFFFFF; reg done = 0;
    reg prev_hs = 1, prev_vs = 1; integer hs_period = 0, last_hs = 0, cyc = 0, vs_line0 = -1;
    initial begin
        // VRAM : texte en ligne 0, les 16 fonds en ligne 1, damier de caractères ailleurs
        for (k = 0; k < 4096; k = k + 1) vram[k] = {4'h1, 4'hE, k[7:0]};
        vram[0] = 16'h0F49; vram[1] = 16'h0F4D; vram[2] = 16'h0F2D; vram[3] = 16'h0F31;   // "IM-1"
        for (k = 0; k < 16; k = k + 1) vram[80 + k] = {k[3:0], ~k[3:0], 8'h41 + k[7:0]};
        #50 rst_n = 1;
        // exactement une image : on s'arrête quand y retombe à 0
        for (cyc = 0; !done; cyc = cyc + 1) begin
            @(posedge clk); #1;
            if (^{x3, y3} === 1'bx || {x3, y3} == prev_pos) ;         // pipeline pas rempli / reset
            else if (prev_pos == {10'd799, 10'd524}) done = 1;         // début de l'image suivante
            else if (x3 < 640 && y3 < 480) begin
                npix = npix + 1;
                col = x3 / 8; row = y3 / 16; ln = y3 % 16; px = x3 % 8;
                cel = vram[row*80 + col];
                bit_on = font[{cel[7:0], ln[3:0]}][7 - px];
                if (row*80 + col == cpos && ln >= 14) bit_on = 1;
                exp_rgb = pal(bit_on ? cel[11:8] : cel[15:12]);
                if (is_ctrl(qb) || {dec(qr), dec(qg), dec(qb)} !== exp_rgb) begin
                    if (err < 8) $display("ECHEC pixel (%0d,%0d) : %h au lieu de %h", x3, y3,
                                          {dec(qr), dec(qg), dec(qb)}, exp_rgb);
                    err = err + 1;
                end
            end else begin
                if (!is_ctrl(qb) || !is_ctrl(qr) || !is_ctrl(qg)) begin
                    if (err < 8) $display("ECHEC (%0d,%0d) devrait etre une zone de controle", x3, y3);
                    err = err + 1;
                end else begin
                    // canal bleu : c = {vsync, hsync}, synchros actives basses
                    cv = ctrl_val(qb);
                    if (prev_hs && !cv[0]) begin                     // front descendant de hsync
                        if (last_hs != 0 && cyc - last_hs != 800) begin
                            if (err < 8) $display("ECHEC periode hsync %0d", cyc - last_hs); err = err + 1;
                        end
                        last_hs = cyc; nhs = nhs + 1;
                        if (x3 != 656) begin if (err < 8) $display("ECHEC hsync en x=%0d", x3); err = err + 1; end
                    end
                    if (!cv[0]) hs_len = hs_len + 1;
                    prev_hs = cv[0];
                    if (prev_vs && !cv[1]) begin                     // front descendant de vsync
                        if (y3 != 490 || x3 != 0) begin
                            if (err < 8) $display("ECHEC vsync en (%0d,%0d)", x3, y3); err = err + 1;
                        end
                        vs_line0 = cyc;
                    end
                    prev_vs = cv[1];
                end
            end
            if (^{x3, y3} !== 1'bx) prev_pos = {x3, y3};
        end
        if (npix != 640*480) begin $display("ECHEC : %0d pixels visibles au lieu de %0d", npix, 640*480); err = err + 1; end
        if (hs_len != nhs * 96) begin $display("ECHEC largeur hsync %0d / %0d", hs_len, nhs); err = err + 1; end
        if (vs_line0 < 0) begin $display("ECHEC : pas de vsync vu"); err = err + 1; end
        if (err == 0) $display("OK   tb_video_ref : image 640x480 decodee, %0d pixels justes, %0d hsync, vsync en ligne 490", npix, nhs);
        else          $display("ECHEC tb_video_ref : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_uart_ref : émission et réception
// =============================================================================
module tb_uart_ref;
    reg clk = 0, rst_n = 0;
    always #20 clk = ~clk;
    localparam CPB = 16;
    reg  [7:0] txd = 0; reg txs = 0; wire txr, tx; reg rx = 1; wire [7:0] rxd; wire rxv; reg rxc = 0;
    im1r_uart #(.CLKS_PER_BIT(CPB)) dut (.clk(clk), .rst_n(rst_n), .tx_data(txd), .tx_start(txs),
        .tx_ready(txr), .tx(tx), .rx(rx), .rx_data(rxd), .rx_valid(rxv), .rx_clear(rxc));
    integer k, b, err = 0; reg [7:0] got; reg [7:0] v;
    initial begin
        #100 rst_n = 1;
        for (k = 0; k < 20; k = k + 1) begin
            v = $urandom;
            // émission
            @(negedge clk); txd = v; txs = 1; @(negedge clk); txs = 0;
            if (txr) begin $display("ECHEC : tx_ready devrait tomber"); err = err + 1; end
            wait (tx == 0);                                        // bit de start
            #(CPB*40/2);
            for (b = 0; b < 8; b = b + 1) begin #(CPB*40); got[b] = tx; end
            #(CPB*40);
            if (tx !== 1'b1) begin $display("ECHEC stop"); err = err + 1; end
            if (got !== v) begin $display("ECHEC tx : %h au lieu de %h", got, v); err = err + 1; end
            wait (txr);
            // réception
            rx = 0; #(CPB*40);
            for (b = 0; b < 8; b = b + 1) begin rx = v[b]; #(CPB*40); end
            rx = 1; #(CPB*40);
            #200;
            if (!rxv || rxd !== v) begin $display("ECHEC rx : %h (valid=%b) au lieu de %h", rxd, rxv, v); err = err + 1; end
            @(negedge clk); rxc = 1; @(negedge clk); rxc = 0;
            if (rxv) begin $display("ECHEC rx_clear"); err = err + 1; end
        end
        if (err == 0) $display("OK   tb_uart_ref : 20 octets emis et recus");
        else          $display("ECHEC tb_uart_ref : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_usb_ref : hôte USB (couches 1 à 4) contre le faux clavier
// =============================================================================
module tb_usb_ref;
    reg clk = 0, rst_n = 0;
    always #41.6667 clk = ~clk;                       // 12 MHz

    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;                 // 15 kΩ de l'hôte vers la masse
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;
    fake_keyboard kbd (.dp(dp), .dm(dm));

    wire        x_go, x_done, x_busy, tx_go, eop_go, tx_busy, bus_reset, rx_active, rx_we, rx_done, rx_err;
    wire        line_j, line_se0;
    wire [1:0]  x_cmd; wire [6:0] x_addr; wire [3:0] x_ep, x_rlen, tx_len, tx_idx, rx_widx, rx_len;
    wire [63:0] x_setup; wire [2:0] x_res, x_rd_idx; wire [7:0] x_rd_byte, tx_byte, rx_wbyte;
    wire [15:0] ev_data; wire ev_tgl; reg ev_ack = 0;
    wire [3:0]  step; wire enumerated, err_seen;

    im1r_usb_phy phy (.clk(clk), .rst_n(rst_n), .dp_i(dp), .dm_i(dm), .dp_o(dp_o), .dm_o(dm_o), .oe(oe),
        .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx), .tx_byte(tx_byte), .eop_go(eop_go),
        .bus_reset(bus_reset), .tx_busy(tx_busy), .rx_active(rx_active), .rx_we(rx_we), .rx_widx(rx_widx),
        .rx_wbyte(rx_wbyte), .rx_done(rx_done), .rx_len(rx_len), .rx_err(rx_err),
        .line_j(line_j), .line_se0(line_se0));
    im1r_usb_xact xact (.clk(clk), .rst_n(rst_n), .x_go(x_go), .x_cmd(x_cmd), .x_addr(x_addr), .x_ep(x_ep),
        .x_setup(x_setup), .x_done(x_done), .x_res(x_res), .x_rlen(x_rlen), .x_rd_idx(x_rd_idx),
        .x_rd_byte(x_rd_byte), .x_busy(x_busy), .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx),
        .tx_byte(tx_byte), .eop_go(eop_go), .tx_busy(tx_busy), .rx_active(rx_active), .rx_we(rx_we),
        .rx_widx(rx_widx), .rx_wbyte(rx_wbyte), .rx_done(rx_done), .rx_len(rx_len), .rx_err(rx_err));
    im1r_usb_kbd #(.MS_TICKS(240), .POLL_MS(2)) seq (.clk(clk), .rst_n(rst_n), .x_go(x_go), .x_cmd(x_cmd),
        .x_addr(x_addr), .x_ep(x_ep), .x_setup(x_setup), .x_done(x_done), .x_res(x_res), .x_rlen(x_rlen),
        .x_rd_idx(x_rd_idx), .x_rd_byte(x_rd_byte), .bus_reset(bus_reset), .line_j(line_j),
        .line_se0(line_se0), .ev_data(ev_data), .ev_tgl(ev_tgl), .ev_ack_tgl(ev_ack),
        .step(step), .enumerated(enumerated), .err_seen(err_seen));

    // « Domaine CPU » simulé : acquitte chaque événement et le mémorise
    reg [15:0] evs [0:255]; integer n_ev = 0; reg [2:0] es = 0;
    reg cpu_clk = 0; always #19.84 cpu_clk = ~cpu_clk;
    always @(posedge cpu_clk) begin
        es <= {es[1:0], ev_tgl};
        if (es[2] != es[1]) begin evs[n_ev] = ev_data; n_ev = n_ev + 1; ev_ack <= es[1]; end
    end

    integer err = 0, k, j, u, n_uniq;
    reg [79:0] exp_req [0:5];
    reg [79:0] req, last;
    task fail_msg; input [8*60-1:0] m; begin $display("ECHEC %0s", m); err = err + 1; end endtask
    task wait_enum; input integer max_us;
        integer t; begin t = 0; while (!enumerated && t < max_us) begin #1000; t = t + 1; end end endtask

    initial begin
        // Requêtes attendues : 8 octets + CRC16 (valeurs du rapport 05 §7, sauf la 3e)
        exp_req[0] = 80'h80_06_00_01_00_00_08_00_EB_94;
        exp_req[1] = 80'h00_05_01_00_00_00_00_00_EB_25;
        exp_req[2] = 80'h80_06_00_02_00_00_09_00_AE_04;
        exp_req[3] = 80'h00_09_01_00_00_00_00_00_27_25;
        exp_req[4] = 80'h21_0B_00_00_00_00_00_00_C6_E0;
        exp_req[5] = 80'h21_0A_00_00_00_00_00_00_D6_20;
        // Fautes injectées pendant la 1re énumération
        kbd.inj_crc_once = 1;            // descripteur reçu avec un CRC faux → l'hôte doit redemander
        kbd.inj_nak_status_once = 1;     // NAK sur le statut de SET_ADDRESS → l'hôte doit réessayer
        kbd.stall_set_idle = 1;          // SET_IDLE refusé → toléré
        #200 rst_n = 1;

        // ---------- 1. Énumération ----------
        wait_enum(60000);
        if (!enumerated) fail_msg("enumeration non terminee");
        if (kbd.addr != 1)     fail_msg("adresse du clavier differente de 1");
        if (!kbd.configured)   fail_msg("clavier non configure");
        if (kbd.protocol != 0) fail_msg("SET_PROTOCOL(boot) non recu");
        if (!err_seen)         fail_msg("le CRC faux injecte n'a pas ete detecte");
        if (kbd.n_reset < 1)   fail_msg("pas de reset bus");
        if (kbd.n_keep < 5)    fail_msg("pas de keep-alive");
        if (!kbd.seen_tok_2d0010 || !kbd.seen_tok_2d01e8)
            fail_msg("jetons SETUP differents du rapport 05 (2D 00 10 / 2D 01 E8)");
        // séquence des requêtes, doublons consécutifs (réessais) retirés
        n_uniq = 0; last = 80'd0;
        for (k = 0; k < kbd.n_setup; k = k + 1) begin
            for (j = 0; j < 10; j = j + 1) req[79 - 8*j -: 8] = kbd.slog[k*10 + j];
            if (req != last) begin
                if (n_uniq < 6 && req !== exp_req[n_uniq]) begin
                    $display("ECHEC requete %0d : %h au lieu de %h", n_uniq, req, exp_req[n_uniq]); err = err + 1;
                end
                n_uniq = n_uniq + 1; last = req;
            end
        end
        if (n_uniq != 6) begin $display("ECHEC : %0d requetes differentes au lieu de 6", n_uniq); err = err + 1; end
        $display("     enumeration OK : %0d requetes SETUP (dont reessais), %0d keep-alive, %0d paquets refuses",
                 kbd.n_setup, kbd.n_keep, kbd.n_bad);

        // ---------- 2. Événements clavier ----------
        kbd.inj_lose_ack_once = 1;                                    // le 1er rapport sera renvoyé
        kbd.queue_report(8'h00, 8'h04, 0, 0, 0, 0, 0);                // appui 0x04          → 0004
        kbd.queue_report(8'h00, 8'h04, 8'h05, 0, 0, 0, 0);            // + 0x05 (04 tenue)   → 0005
        kbd.queue_report(8'h02, 8'h05, 8'h04, 0, 0, 0, 0);            // Maj, mêmes touches  → rien
        kbd.queue_report(8'h00, 0, 0, 0, 0, 0, 0);                    // tout relâché        → rien
        kbd.queue_report(8'h00, 8'h01, 8'h01, 8'h01, 8'h01, 8'h01, 8'h01); // trop de touches → rien
        kbd.queue_report(8'h02, 8'h1D, 8'h14, 0, 0, 0, 0);            // 2 touches avec Maj  → 021D, 0214
        kbd.queue_report(8'h00, 0, 0, 0, 0, 0, 0);
        k = 0; while (kbd.rq_head != kbd.rq_tail && k < 20000) begin #1000; k = k + 1; end
        #50000;
        if (n_ev != 4) begin $display("ECHEC : %0d evenements au lieu de 4", n_ev); err = err + 1; end
        else if (evs[0] !== 16'h0004 || evs[1] !== 16'h0005 || evs[2] !== 16'h021D || evs[3] !== 16'h0214) begin
            $display("ECHEC evenements : %h %h %h %h", evs[0], evs[1], evs[2], evs[3]); err = err + 1;
        end
        if (!kbd.seen_tok_6981) fail_msg("jeton IN adresse 1 / EP1 different de 69 81 58");

        // ---------- 3. Débranchement puis rebranchement ----------
        kbd.connected = 0;
        k = 0; while (step != 0 && k < 20000) begin #1000; k = k + 1; end
        if (step != 0) fail_msg("debranchement non detecte");
        #200000;
        kbd.connected = 1;
        wait_enum(60000);
        if (!enumerated) fail_msg("pas de re-enumeration apres rebranchement");
        kbd.tap(8'h00, 8'h28);                                        // Entrée → 0028
        k = 0; while (kbd.rq_head != kbd.rq_tail && k < 20000) begin #1000; k = k + 1; end
        #50000;
        if (n_ev != 5 || evs[4] !== 16'h0028) fail_msg("evenement apres rebranchement");

        if (err == 0) $display("OK   tb_usb_ref : enumeration, CRC du rapport 05, reessais, toggles, evenements, rebranchement");
        else          $display("ECHEC tb_usb_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_usb_ref : delai depasse (step=%0d)", step); $finish; end
endmodule


// =============================================================================
//  tb_system_ref : im1r_core complet, moniteur piloté au clavier USB simulé
// =============================================================================
module tb_system_ref;
    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;               // 25,2 MHz
    always #41.6667 clk_usb = ~clk_usb;               // 12 MHz

    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;
    fake_keyboard kbd (.dp(dp), .dm(dm));

    localparam CPB = 16;                              // UART accélérée pour la simulation
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1; reg s2 = 0;
    wire [9:0] qr, qg, qb;
    im1r_core #(.MONITOR_HEX("monitor_ref.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(0),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(s2), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb), .halted(halted));

    // ---------------- Détection « le CPU attend une touche » ----------------
    integer polls = 0;
    always @(posedge clk_pix) begin
        if (dut.d_re && dut.d_addr == 16'hF000) polls = polls + 1;
        else if (dut.d_re || dut.d_we) polls = 0;
    end
    task wait_idle;
        begin
            wait (kbd.rq_head == kbd.rq_tail);
            polls = 0;
            wait (polls > 40);
        end
    endtask

    // ---------------- Clavier AZERTY : caractère → {modificateurs, code HID} ----------------
    function [15:0] azerty;
        input [7:0] ch;
        reg [7:0] l;
        begin
            if (ch >= "A" && ch <= "Z") begin l = ch + 8'd32; azerty[15:8] = 8'h02; end
            else begin l = ch; azerty[15:8] = 8'h00; end
            if (l >= "a" && l <= "z") begin
                case (l)
                    "a": azerty[7:0] = 8'h14; "q": azerty[7:0] = 8'h04; "z": azerty[7:0] = 8'h1A;
                    "w": azerty[7:0] = 8'h1D; "m": azerty[7:0] = 8'h33;
                    default: azerty[7:0] = 8'h04 + (l - "a");
                endcase
            end else if (ch >= "1" && ch <= "9") begin azerty = {8'h02, 8'h1E + (ch - "1")}; end   // Maj + rangée
            else if (ch == "0")  azerty = 16'h0227;
            else if (ch == " ")  azerty = 16'h002C;
            else if (ch == 8'h0D) azerty = 16'h0028;
            else azerty = 16'h0000;
        end
    endfunction
    task type_str;                                    // tape une chaîne (justifiée à droite)
        input [8*64-1:0] s;
        integer p; reg [7:0] c; reg [15:0] mk; reg started;
        begin
            started = 0;
            for (p = 63; p >= 0; p = p - 1) begin
                c = s[8*p +: 8];
                if (c != 0) started = 1;
                if (started) begin mk = azerty(c); kbd.tap(mk[15:8], mk[7:0]); end
            end
        end
    endtask
    task cmd;                                         // tape une ligne + Entrée et attend le prompt
        input [8*64-1:0] s;
        begin type_str(s); kbd.tap(8'h00, 8'h28); wait_idle; end
    endtask

    // ---------------- Lecture de l'écran ----------------
    integer err = 0;
    function integer cur_row; input dummy; cur_row = dut.u_ram.mem[16'h0F02]; endfunction
    task expect_line;                                 // la ligne (curseur + rel) commence par s
        input integer rel;
        input [8*64-1:0] s;
        integer p, row, col; reg [7:0] c; reg started, bad;
        reg [8*80-1:0] got;
        begin
            row = cur_row(0) + rel; started = 0; bad = 0; col = 0;
            for (p = 63; p >= 0; p = p - 1) begin
                c = s[8*p +: 8];
                if (c != 0) started = 1;
                if (started) begin
                    if (dut.u_vram.mem[row*80 + col][7:0] !== c) bad = 1;
                    col = col + 1;
                end
            end
            if (bad) begin
                for (p = 0; p < 80; p = p + 1) got[8*(79-p) +: 8] = dut.u_vram.mem[row*80 + p][7:0];
                $display("ECHEC ligne %0d : \"%0s\" attendu au debut de \"%0s\"", row, s, got);
                err = err + 1;
            end
        end
    endtask
    task show_screen;
        integer r, p; reg [8*80-1:0] l;
        begin
            for (r = 0; r < 30; r = r + 1) begin
                for (p = 0; p < 80; p = p + 1) l[8*(79-p) +: 8] = dut.u_vram.mem[r*80 + p][7:0];
                $display("  |%0s", l);
            end
        end
    endtask

    // ---------------- Récepteur UART du banc ----------------
    reg [7:0] uart_got = 0; integer uart_n = 0, b;
    always begin
        wait (uart_tx == 0);
        #(CPB*39.6826/2);
        for (b = 0; b < 8; b = b + 1) begin #(CPB*39.6826); uart_got[b] = uart_tx; end
        #(CPB*39.6826);
        uart_n = uart_n + 1;
    end
    task uart_send; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(CPB*39.6826);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(CPB*39.6826); end
            uart_rx = 1; #(CPB*39.6826);
        end
    endtask

    integer k;
    initial begin
        #500 rst_n = 1;
        // ---------- Démarrage : énumération USB + bannière ----------
        k = 0; while (!dut.usb_enum && k < 100000) begin #1000; k = k + 1; end
        if (!dut.usb_enum) begin $display("ECHEC : clavier non enumere"); err = err + 1; end
        wait_idle;
        if (cur_row(0) != 1) begin $display("ECHEC : curseur en ligne %0d apres la banniere", cur_row(0)); err = err + 1; end
        expect_line(-1, "IM-1 Moniteur v0.1 - r");
        expect_line(0, "> ");
        if (dut.cursor_ctrl !== 2'b11) begin $display("ECHEC : CURSOR_CTRL"); err = err + 1; end

        // ---------- W puis R (commande en minuscule) ----------
        cmd("W 1000 4248");
        expect_line(-1, "> W 1000 4248");
        cmd("r 1000");
        expect_line(-2, "> r 1000");
        expect_line(-1, "1000: 4248");

        // ---------- LEDs ----------
        cmd("W F030 002A");
        if (leds !== 6'h2A) begin $display("ECHEC LEDs : %b", leds); err = err + 1; end

        // ---------- UART : émission et réception ----------
        cmd("W F041 0041");
        #(CPB*40*12);
        if (uart_n != 1 || uart_got !== 8'h41) begin $display("ECHEC UART tx : %0d octet(s), %h", uart_n, uart_got); err = err + 1; end
        uart_send(8'h5A);
        cmd("R F040");
        expect_line(-1, "F040: 0003");
        cmd("R F041");
        expect_line(-1, "F041: 005A");
        cmd("R F040");
        expect_line(-1, "F040: 0002");

        // ---------- Protection de la zone moniteur ----------
        cmd("W 0020 1234");
        cmd("R 0020");
        expect_line(-1, "0020: 1DBF");

        // ---------- E puis G : programme qui affiche « OK » via la table de saut ----------
        cmd("E 1100");
        cmd("1DBF"); cmd("3F80"); cmd("424F"); cmd("4A10"); cmd("8F40");
        cmd("424B"); cmd("8F40"); cmd("2F80"); cmd("1D81"); cmd("81C0");
        expect_line(-1, "1109: 81C0");
        kbd.tap(8'h00, 8'h28); wait_idle;                        // ligne vide : fin de saisie
        cmd("G 1100");
        expect_line(0, "OK> ");
        if (halted) begin $display("ECHEC : CPU en HALT"); err = err + 1; end

        // ---------- D : 8 lignes de 8 mots ----------
        kbd.tap(8'h00, 8'h28); wait_idle;
        cmd("D 1100");
        expect_line(-8, "1100: 1DBF 3F80 424F 4A10 8F40 424B 8F40 2F80");
        expect_line(-7, "1108: 1D81 81C0 0000");

        // ---------- Erreurs et retour arrière ----------
        cmd("Z");
        expect_line(-1, "?");
        cmd("R XYZ");
        expect_line(-1, "?");
        kbd.tap(8'h02, 8'h04); kbd.tap(8'h00, 8'h2A);            // « Q » puis retour arrière
        cmd("H");
        expect_line(-9, "> H");
        expect_line(-8, "R aaaa       lire un mot");
        expect_line(-1, "H            aide");

        // ---------- Pavé numérique ----------
        type_str("W 1001 ");
        kbd.tap(0, 8'h59); kbd.tap(0, 8'h5A); kbd.tap(0, 8'h5B); kbd.tap(0, 8'h5C);   // 1 2 3 4
        kbd.tap(0, 8'h28); wait_idle;
        cmd("R 1001");
        expect_line(-1, "1001: 1234");

        // ---------- K : codes bruts, Échap pour sortir ----------
        cmd("K");
        kbd.tap(8'h00, 8'h04); kbd.tap(8'h00, 8'h29); wait_idle;
        expect_line(-1, "0004 0029 ");

        // ---------- Défilement : on est forcément en bas de l'écran ----------
        if (cur_row(0) != 29) begin $display("ECHEC : pas de defilement (ligne %0d)", cur_row(0)); err = err + 1; end
        expect_line(0, "> ");

        // ---------- S2 ----------
        s2 = 1; #200;
        cmd("R F031");
        expect_line(-1, "F031: 0002");
        s2 = 0;

        $display("Ecran avant la commande C :");
        show_screen;
        // ---------- C : efface l'écran ----------
        cmd("C");
        if (cur_row(0) != 0) begin $display("ECHEC : C n'a pas remis le curseur en haut"); err = err + 1; end
        expect_line(0, "> ");
        if (dut.cursor_pos !== 12'd2) begin $display("ECHEC : CURSOR_POS = %0d", dut.cursor_pos); err = err + 1; end

        if (err == 0) $display("OK   tb_system_ref : moniteur complet pilote au clavier USB (W R E G D H K C, UART, LEDs, S2, protection, defilement)");
        else          $display("ECHEC tb_system_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #2_000_000_000; $display("ECHEC tb_system_ref : delai depasse"); show_screen; $finish; end
endmodule


// =============================================================================
//  tb_top_ref : sommet Tang Nano 20K avec modèles des primitives Gowin
// =============================================================================
//  Vérifie le câblage du sommet : PLLs → resets, LEDs inversées, et que les
//  4 paires HDMI sortent bien, en série, les symboles produits par le cœur.
module tb_top_ref;
    reg clk27 = 0, s1 = 0, s2 = 0, urx = 1;
    always #18.5185 clk27 = ~clk27;
    wire [5:0] led_n; wire utx, cp, cn; wire [2:0] dpp, dnn; wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    im1r_top #(.MONITOR_HEX("monitor_ref.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(0)) dut (   // LED_MODE 0 : LEDs = registre (éteintes au repos)
        .clk27(clk27), .s1(s1), .s2(s2), .led_n(led_n), .uart_tx(utx), .uart_rx(urx),
        .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3(),
        .usb_dp(dp), .usb_dm(dm), .tmds_clk_p(cp), .tmds_clk_n(cn), .tmds_d_p(dpp), .tmds_d_n(dnn));

    // Désérialisation sur les deux fronts de l'horloge série
    reg [9:0] sh0 = 0, sh1 = 0, sh2 = 0, shc = 0;
    always @(dut.clk_ser) begin
        sh0 <= {dpp[0], sh0[9:1]}; sh1 <= {dpp[1], sh1[9:1]};
        sh2 <= {dpp[2], sh2[9:1]}; shc <= {cp, shc[9:1]};
    end
    // Historique des symboles du cœur
    reg [9:0] hb [0:7]; integer hi = 0;
    always @(posedge dut.clk_pix) begin hb[hi % 8] = dut.q_b; hi = hi + 1; end

    integer err = 0, k, aligned = 0, okc = 0, j, match;
    initial begin
        #20000;
        if (dut.rst_pix_n !== 1'b1 || dut.rst_usb_n !== 1'b1) begin $display("ECHEC : resets non relaches"); err = err + 1; end
        if (led_n !== 6'b111111) begin $display("ECHEC : LEDs allumees au repos (%b)", led_n); err = err + 1; end
        // PLL USB : 12 MHz (une demi-période de 41,67 ns) et PLL série : 126 MHz (3,968 ns)
        begin : frq
            realtime t0, t1;
            @(posedge dut.clk_usb); t0 = $realtime; @(posedge dut.clk_usb); t1 = $realtime;
            if (t1 - t0 < 83.0 || t1 - t0 > 83.7) begin $display("ECHEC : horloge USB a %0f ns de periode (attendu 83,33 = 12 MHz)", t1 - t0); err = err + 1; end
            @(posedge dut.clk_ser); t0 = $realtime; @(posedge dut.clk_ser); t1 = $realtime;
            if (t1 - t0 < 7.9 || t1 - t0 > 8.0) begin $display("ECHEC : horloge serie a %0f ns de periode (attendu 7,94 = 126 MHz)", t1 - t0); err = err + 1; end
        end
        // S1 = reset du CPU
        s1 = 1; #2000;
        if (dut.rst_pix_n !== 1'b0) begin $display("ECHEC : S1 ne remet pas le CPU a zero"); err = err + 1; end
        if (dut.rst_vid_n !== 1'b1) begin $display("ECHEC : S1 ne doit pas arreter la video"); err = err + 1; end
        s1 = 0; #2000;
        // Sur chaque front de l'horloge série, on cherche le motif de l'horloge (1111100000) ;
        // à cet instant les 3 paires de données portent un symbole complet.
        for (k = 0; k < 200000 && okc < 2000; k = k + 1) begin
            @(dut.clk_ser); #0.1;
            if (shc == 10'b1111100000) begin
                aligned = aligned + 1;
                match = 0;
                for (j = 0; j < 8; j = j + 1) if (hb[j] == sh0) match = 1;
                if (match) okc = okc + 1;
                else begin if (err < 5) $display("ECHEC symbole bleu %b absent de l'historique", sh0); err = err + 1; end
            end
        end
        if (okc < 2000) begin $display("ECHEC : %0d symboles verifies seulement", okc); err = err + 1; end
        if (err == 0) $display("OK   tb_top_ref : PLL/CLKDIV/resets, S1, LEDs, %0d symboles TMDS serialises retrouves", okc);
        else          $display("ECHEC tb_top_ref : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_monitor_uart_ref : le moniteur « console UART » piloté comme depuis un terminal du Mac
// =============================================================================
//  Aucun clavier USB, aucun écran regardé : on parle au moniteur par l'UART à la vraie vitesse
//  (115 200 bauds : 219 cycles par bit). On vérifie la bannière en UTF-8, l'écho, CR LF,
//  les commandes W / R / H, la touche d'effacement, le COLLER à cadence maximale (FIFO de
//  réception) et les LEDs de mise en route (LED_MODE 2).
module tb_monitor_uart_ref;
    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;               // 25,2 MHz
    always #41.6667 clk_usb = ~clk_usb;               // 12 MHz
    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;                 // aucun clavier branché
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;

    localparam CPB = 219;                             // vraie UART : 25,2 MHz / 115 200
    localparam real BIT = CPB * 39.6826;              // durée d'un bit en ns
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;
    wire [9:0] qr, qg, qb;
    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb), .halted(halted));

    // ---------------- Le « terminal » : réception de tout ce que le moniteur envoie ----------------
    reg [7:0] txlog [0:8191];
    integer n = 0, b, err = 0;
    reg [7:0] cur;
    always begin
        wait (uart_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = uart_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end

    // ---------------- Le « terminal » : émission d'un octet / d'un texte (cadence maximale) ----------------
    task send_byte; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*80-1:0] s; integer i, len;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
            for (i = len - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
        end
    endtask

    // Attend que le moniteur ait recommencé à parler (n > n0) puis se soit tu un moment
    task settle; input integer n0; integer last, same, t;
        begin
            t = 0; while (n <= n0 && t < 2000) begin #(BIT*2); t = t + 1; end
            last = -1; same = 0;
            while (same < 8) begin
                #(BIT*2);
                if (n == last) same = same + 1; else same = 0;
                last = n;
            end
        end
    endtask

    // Cherche la chaîne dans le journal, à partir de la position « mark » ; avance mark après elle
    integer mark = 0;
    task expect_s; input [8*80-1:0] pat; integer i, j, len; reg ok, found;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (pat[8*i +: 8] != 0) len = i + 1;
            found = 0;
            for (i = mark; i + len <= n && !found; i = i + 1) begin
                ok = 1;
                for (j = 0; j < len; j = j + 1) if (txlog[i+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                if (ok) begin found = 1; mark = i + len; end
            end
            if (!found) begin
                $display("ECHEC UART : %0s absent apres l'octet %0d (recu %0d octets)", pat, mark, n);
                err = err + 1;
            end
        end
    endtask

    integer n0;
    initial begin
        #500 rst_n = 1;
        // ---------- Bannière : Latin-1 envoyé en UTF-8 (é = C3 A9) ----------
        settle(0);
        expect_s("IM-1 Moniteur v0.2 FAT32\015\012> ");
        if ((leds & 6'b110111) !== 6'b100111) begin
            $display("ECHEC LEDs mise en route : %b (attendu 1x0111 hors clignotant)", leds); err = err + 1; end

        // ---------- W puis R, collés à cadence maximale ----------
        n0 = n; send_str("w 1000 4248\015"); settle(n0);
        expect_s("w 1000 4248\015\012> ");
        n0 = n; send_str("r 1000\015"); settle(n0);
        expect_s("r 1000\015\0121000: 4248\015\012> ");

        // ---------- Touche d'effacement du terminal (DEL = 127) ----------
        n0 = n; send_byte("x"); send_byte(8'd127); send_str("r 1000\015"); settle(n0);
        expect_s("x\010 \010r 1000\015\0121000: 4248\015\012> ");

        // ---------- LF ignoré (terminal qui envoie CR LF) ----------
        n0 = n; send_str("r 1000\015\012"); settle(n0);
        expect_s("r 1000\015\0121000: 4248\015\012> ");

        // ---------- Accents de l'aide : « écrire » en UTF-8 ----------
        n0 = n; send_str("h\015"); settle(n0);
        expect_s({"W a v      ", 8'hC3, 8'hA9, "crire un mot\015\012"});

        // ---------- Ligne longue collée (47 octets d'un coup) : la FIFO de réception les garde tous ----------
        n0 = n; send_str("r 1000                                       \015"); settle(n0);
        expect_s("1000: 4248\015\012> ");

        // ---------- LEDs : le moniteur reste maître du registre, mais LED_MODE 2 affiche le diagnostic ----------
        if (halted) begin $display("ECHEC : CPU en HALT"); err = err + 1; end

        if (err != 0) begin
            $write("JOURNAL UART (%0d octets) :", n);
            for (b = 0; b < n; b = b + 1) $write(" %02h", txlog[b]);
            $write("\n");
        end
        if (err == 0) $display("OK   tb_monitor_uart_ref : console UART (banniere UTF-8, W R H, effacement, LF, coller, LEDs de mise en route)");
        else          $display("ECHEC tb_monitor_uart_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #400_000_000; $display("ECHEC tb_monitor_uart_ref : delai depasse (%0d octets recus)", n); $finish; end
endmodule


// =============================================================================
//  sd_model_ref : fausse carte microSD SDHC en mode SPI (pour la simulation seulement)
// =============================================================================
//  Comprend CMD0, CMD8, CMD55, ACMD41 (« occupée » 2 fois puis prête), CMD58 (CCS = 1),
//  CMD17 (lecture d'un secteur), CMD24 (écriture d'un secteur). 16 secteurs de 512 octets.
//  « dead = 1 » : carte absente (MISO reste à 1). La réponse arrive 1 octet après la commande
//  (NCR = 1) pour vérifier que le moniteur sait attendre.
module sd_model_ref (input sck, input mosi, input cs_n, output miso);
    reg [7:0] mem [0:16*512-1];
    reg       dead = 0, spi_mode = 0, idle = 1, app = 0, miso_r = 1;
    integer   acmd_cnt = 0, n_cmd = 0, n_rd = 0, n_wr = 0;
    reg [7:0] insh = 0, ob = 8'hFF, cmd = 0;
    reg [31:0] arg = 0, waddr = 0;
    integer   bitn = 0, cpos = 0, wmode = 0, wcnt = 0, i, k;
    reg [7:0] q [0:1023];
    integer   qh = 0, qt = 0;
    assign miso = dead ? 1'b1 : miso_r;
    initial for (i = 0; i < 16*512; i = i + 1) mem[i] = 8'h00;

    // charge une image brute (octets du secteur 0 en avant) créée par outils/im1sd.py
    task load_img; input [8*64-1:0] name; integer fd, r;
        begin fd = $fopen(name, "rb"); r = $fread(mem, fd); $fclose(fd); end
    endtask
    task push; input [7:0] v; begin q[qt % 1024] = v; qt = qt + 1; end endtask

    task exec_cmd;
        begin
            n_cmd = n_cmd + 1;
            if (!spi_mode && cmd != 0) begin end                      // mode SD : ignore
            else begin
                push(8'hFF);                                          // NCR = 1 octet
                case (cmd)
                    0:  begin spi_mode = 1; idle = 1; push(8'h01); end
                    8:  begin push(8'h01); push(8'h00); push(8'h00); push(8'h01); push(8'hAA); end
                    55: begin push(idle ? 8'h01 : 8'h00); end
                    41: if (app) begin
                            acmd_cnt = acmd_cnt + 1;
                            if (acmd_cnt >= 3) begin idle = 0; push(8'h00); end else push(8'h01);
                        end else push(8'h05);
                    58: begin push(8'h00); push(8'hC0); push(8'hFF); push(8'h80); push(8'h00); end
                    17: begin
                            push(8'h00); push(8'hFF); push(8'hFF); push(8'hFE);
                            for (k = 0; k < 512; k = k + 1) push(mem[arg*512 + k]);
                            push(8'h00); push(8'h00);
                            n_rd = n_rd + 1;
                        end
                    24: begin push(8'h00); waddr = arg; wmode = 1; end
                    default: push(8'h04);
                endcase
                app = (cmd == 55);
            end
        end
    endtask

    task on_byte; input [7:0] b;
        begin
            if (wmode == 1) begin if (b == 8'hFE) begin wmode = 2; wcnt = 0; end end
            else if (wmode == 2) begin
                mem[waddr*512 + wcnt] = b; wcnt = wcnt + 1;
                if (wcnt == 512) begin wmode = 3; wcnt = 0; end
            end else if (wmode == 3) begin
                wcnt = wcnt + 1;
                if (wcnt == 2) begin
                    wmode = 0; push(8'h05); n_wr = n_wr + 1;
                    for (k = 0; k < 40; k = k + 1) push(8'h00);      // occupée pendant l'écriture
                end
            end else if (cpos == 0) begin
                if (b[7:6] == 2'b01) begin cmd = {2'b00, b[5:0]}; cpos = 1; end
            end else if (cpos <= 4) begin arg = {arg[23:0], b}; cpos = cpos + 1; end
            else begin cpos = 0; exec_cmd; end
        end
    endtask

    always @(posedge cs_n) begin                                      // carte désélectionnée
        bitn = 0; cpos = 0; qh = qt; ob = 8'hFF; miso_r = 1;
        if (wmode != 0) wmode = 0;
    end
    always @(posedge sck) if (!cs_n) begin
        insh = {insh[6:0], mosi}; bitn = bitn + 1;
        if (bitn == 8) begin
            bitn = 0;
            on_byte(insh);
            if (qh != qt) begin ob = q[qh % 1024]; qh = qh + 1; end else ob = 8'hFF;
        end
    end
    always @(negedge sck) if (!cs_n) begin
        miso_r <= ob[7]; ob <= {ob[6:0], 1'b1};
    end
endmodule


// =============================================================================
//  tb_sd_ref : commandes I, S, L du moniteur contre la fausse carte
// =============================================================================
//  On écrit des mots en RAM, on les SAUVE sur la carte (2 secteurs), on vérifie les octets
//  de la carte (octet haut d'abord), on efface la RAM, on les RECHARGE et on relit.
//  Puis une carte « absente » doit donner « SD erreur 0001 », et la carte revenue doit
//  se réinitialiser avec « I ».
module tb_sd_ref;
    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;
    always #41.6667 clk_usb = ~clk_usb;
    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;

    localparam CPB = 219;
    localparam real BIT = CPB * 39.6826;
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;
    wire [9:0] qr, qg, qb;
    wire sd_sck, sd_mosi, sd_cs, sd_miso;
    sd_model_ref sd (.sck(sd_sck), .mosi(sd_mosi), .cs_n(~sd_cs), .miso(sd_miso));
    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_cs(sd_cs), .sd_miso(sd_miso),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb), .halted(halted));

    reg [7:0] txlog [0:8191];
    integer n = 0, b, err = 0;
    reg [7:0] cur;
    always begin
        wait (uart_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = uart_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end
    task send_byte; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*80-1:0] s; integer i, len;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
            for (i = len - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
        end
    endtask
    // Attend le prochain « > » du moniteur (fin de commande), même si elle dure plusieurs ms
    task wait_prompt; input integer n0; integer t;
        begin
            t = 0;
            while (!(n > n0 + 2 && txlog[n-2] == ">" && txlog[n-1] == " ") && t < 200000) begin #(BIT*4); t = t + 1; end
        end
    endtask
    integer mark = 0;
    task expect_s; input [8*80-1:0] pat; integer i, j, len; reg ok, found;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (pat[8*i +: 8] != 0) len = i + 1;
            found = 0;
            for (i = mark; i + len <= n && !found; i = i + 1) begin
                ok = 1;
                for (j = 0; j < len; j = j + 1) if (txlog[i+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                if (ok) begin found = 1; mark = i + len; end
            end
            if (!found) begin
                $display("ECHEC SD : %0s absent apres l'octet %0d (recu %0d octets)", pat, mark, n);
                err = err + 1;
            end
        end
    endtask
    task cmd_ok; input [8*80-1:0] c; integer n0;
        begin n0 = n; send_str(c); wait_prompt(n0); end
    endtask
    task chk_byte; input integer addr; input [7:0] exp;
        begin
            if (sd.mem[addr] !== exp) begin
                $display("ECHEC carte : octet %0d = %02h (attendu %02h)", addr, sd.mem[addr], exp); err = err + 1;
            end
        end
    endtask

    initial begin
        #500 rst_n = 1;
        wait_prompt(0);
        expect_s("IM-1 Moniteur v0.2 FAT32\015\012> ");

        // ---------- des mots à sauver : 2 secteurs (0x1100-0x11FF et 0x1200-0x12FF) ----------
        cmd_ok("w 1100 4248\015");  cmd_ok("w 1101 ABCD\015");  cmd_ok("w 11FF BEEF\015");
        cmd_ok("w 1200 1234\015");  cmd_ok("w 12FF 5678\015");

        // ---------- I : initialisation ----------
        cmd_ok("i\015");
        expect_s("i\015\012OK\015\012> ");
        if (!sd.spi_mode || sd.idle || sd.acmd_cnt != 3) begin
            $display("ECHEC init : spi=%0d idle=%0d acmd=%0d", sd.spi_mode, sd.idle, sd.acmd_cnt); err = err + 1; end

        // ---------- S 5 1100 2 : sauve 2 secteurs à partir du secteur 5 ----------
        cmd_ok("s 5 1100 2\015");
        expect_s("s 5 1100 2\015\012OK\015\012> ");
        chk_byte(5*512+0, 8'h42);   chk_byte(5*512+1, 8'h48);       // 0x4248, octet haut d'abord
        chk_byte(5*512+2, 8'hAB);   chk_byte(5*512+3, 8'hCD);
        chk_byte(5*512+510, 8'hBE); chk_byte(5*512+511, 8'hEF);
        chk_byte(6*512+0, 8'h12);   chk_byte(6*512+1, 8'h34);
        chk_byte(6*512+510, 8'h56); chk_byte(6*512+511, 8'h78);
        chk_byte(4*512+0, 8'h00);   chk_byte(7*512+0, 8'h00);       // les voisins ne bougent pas
        if (sd.n_wr != 2) begin $display("ECHEC : %0d ecritures (attendu 2)", sd.n_wr); err = err + 1; end

        // ---------- on efface la RAM, puis L 5 2000 2 ----------
        cmd_ok("w 1100 0000\015");  cmd_ok("w 1101 0000\015");  cmd_ok("w 11FF 0000\015");
        cmd_ok("w 1200 0000\015");  cmd_ok("w 12FF 0000\015");
        cmd_ok("l 5 2000 2\015");
        expect_s("l 5 2000 2\015\012OK\015\012> ");
        cmd_ok("r 2000\015"); expect_s("2000: 4248\015\012> ");
        cmd_ok("r 2001\015"); expect_s("2001: ABCD\015\012> ");
        cmd_ok("r 20FF\015"); expect_s("20FF: BEEF\015\012> ");
        cmd_ok("r 2100\015"); expect_s("2100: 1234\015\012> ");
        cmd_ok("r 21FF\015"); expect_s("21FF: 5678\015\012> ");
        cmd_ok("r 2002\015"); expect_s("2002: 0000\015\012> ");      // le reste du secteur était à 0
        if (sd.n_rd != 2) begin $display("ECHEC : %0d lectures (attendu 2)", sd.n_rd); err = err + 1; end

        // ---------- syntaxe : 0 secteur, nombre manquant ----------
        cmd_ok("s 5 1100 0\015"); expect_s("?\015\012> ");
        cmd_ok("l 5\015");        expect_s("?\015\012> ");

        // ---------- carte absente : « SD erreur 0001 » ; puis carte revenue : I la réinitialise ----------
        sd.dead = 1;
        cmd_ok("i\015");
        expect_s("SD erreur 01FF\015\012> ");
        sd.dead = 0; sd.spi_mode = 0; sd.idle = 1; sd.acmd_cnt = 0;   // la carte « redémarre » (coupure puis rebranchement)
        cmd_ok("i\015");
        expect_s("OK\015\012> ");
        cmd_ok("l 6 3000\015");                                      // 1 seul secteur (nombre facultatif)
        expect_s("OK\015\012> ");
        cmd_ok("r 3000\015"); expect_s("3000: 1234\015\012> ");

        if (halted) begin $display("ECHEC : CPU en HALT"); err = err + 1; end
        if (err != 0) begin
            $write("JOURNAL UART (%0d octets) :", n);
            for (b = 0; b < n; b = b + 1) $write(" %02h", txlog[b]);
            $write("\n");
        end
        if (err == 0) $display("OK   tb_sd_ref : carte microSD (init SDHC, sauver 2 secteurs, octets sur la carte, recharger, erreurs, reinit)");
        else          $display("ECHEC tb_sd_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_sd_ref : delai depasse (%0d octets recus)", n); $finish; end
endmodule


// =============================================================================
//  tb_sd_img_ref : de bout en bout — le Mac écrit hello.asm sur la « carte », l'IM-1 le charge et l'exécute
// =============================================================================
module tb_sd_img_ref;
    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;
    always #41.6667 clk_usb = ~clk_usb;
    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;

    localparam CPB = 219;
    localparam real BIT = CPB * 39.6826;
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;
    wire [9:0] qr, qg, qb;
    wire sd_sck, sd_mosi, sd_cs, sd_miso;
    sd_model_ref sd (.sck(sd_sck), .mosi(sd_mosi), .cs_n(~sd_cs), .miso(sd_miso));
    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_cs(sd_cs), .sd_miso(sd_miso),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb), .halted(halted));

    reg [7:0] txlog [0:8191];
    integer n = 0, b, err = 0;
    reg [7:0] cur;
    always begin
        wait (uart_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = uart_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end
    task send_byte; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*80-1:0] s; integer i, len;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
            for (i = len - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
        end
    endtask
    // Attend le prochain « > » du moniteur (fin de commande), même si elle dure plusieurs ms
    task wait_prompt; input integer n0; integer t;
        begin
            t = 0;
            while (!(n > n0 + 2 && txlog[n-2] == ">" && txlog[n-1] == " ") && t < 200000) begin #(BIT*4); t = t + 1; end
        end
    endtask
    integer mark = 0;
    task expect_s; input [8*80-1:0] pat; integer i, j, len; reg ok, found;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (pat[8*i +: 8] != 0) len = i + 1;
            found = 0;
            for (i = mark; i + len <= n && !found; i = i + 1) begin
                ok = 1;
                for (j = 0; j < len; j = j + 1) if (txlog[i+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                if (ok) begin found = 1; mark = i + len; end
            end
            if (!found) begin
                $display("ECHEC SD : %0s absent apres l'octet %0d (recu %0d octets)", pat, mark, n);
                err = err + 1;
            end
        end
    endtask
    task cmd_ok; input [8*80-1:0] c; integer n0;
        begin n0 = n; send_str(c); wait_prompt(n0); end
    endtask
    task chk_byte; input integer addr; input [7:0] exp;
        begin
            if (sd.mem[addr] !== exp) begin
                $display("ECHEC carte : octet %0d = %02h (attendu %02h)", addr, sd.mem[addr], exp); err = err + 1;
            end
        end
    endtask

    initial begin
        #500 rst_n = 1;
        sd.load_img("build/sd.img");              // image fabriquée par : im1sd.py put build/sd.img 3 exemples/hello.asm
        wait_prompt(0);
        cmd_ok("l 3 1100\015");                   // le programme est dans le secteur 3 de la « carte »
        expect_s("l 3 1100\015\012OK\015\012> ");
        cmd_ok("r 1100\015"); expect_s("1100: 1DBF\015\012> ");   // 1er mot de hello.asm, octet haut d'abord
        cmd_ok("g 1100\015");                     // et on l'exécute !
        expect_s("g 1100\015\012Hello, World!\015\012> ");
        if (halted) begin $display("ECHEC : CPU en HALT"); err = err + 1; end
        if (err != 0) begin
            $write("JOURNAL UART (%0d octets) :", n);
            for (b = 0; b < n; b = b + 1) $write(" %02h", txlog[b]);
            $write("\n");
        end
        if (err == 0) $display("OK   tb_sd_img_ref : image fabriquee par im1sd.py (Mac) -> L -> G affiche Hello, World!");
        else          $display("ECHEC tb_sd_img_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_sd_img_ref : delai depasse (%0d octets recus)", n); $finish; end
endmodule


// =============================================================================
//  tb_send_ref : ce que fait outils/im1send.py, mais avec le VRAI moniteur simulé
// =============================================================================
//  Le « Mac » envoie « e 1100 », puis un mot par ligne en gardant au plus 2 lignes d'avance
//  (une ligne n'est envoyée que si le moniteur a déjà répondu « aaaa: » à celle d'avant-avant),
//  puis une ligne vide et « g 1100 ». Les mots viennent de outils/im1send.py --words-out.
//  Vérifie : (1) l'écho de chaque ligne est exact (aucun octet perdu dans la FIFO de 16),
//            (2) le programme envoyé s'exécute (hello → « Hello, World! », alpha → A..Z).
module tb_send_ref;
    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;
    always #41.6667 clk_usb = ~clk_usb;
    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;

    localparam CPB = 219;
    localparam real BIT = CPB * 39.6826;
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;
    wire [9:0] qr, qg, qb;
    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb), .halted(halted));

    reg [7:0] txlog [0:8191];
    integer n = 0, b, err = 0;
    reg [7:0] cur;
    always begin
        wait (uart_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = uart_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end

    task send_byte; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*80-1:0] s; integer i, len;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
            for (i = len - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
        end
    endtask
    task send_hex4; input [15:0] v; integer i; reg [3:0] d;      // « 4 chiffres hexa en majuscules » + CR
        begin
            for (i = 3; i >= 0; i = i - 1) begin
                d = v[4*i +: 4];
                send_byte(d < 10 ? 8'h30 + d : 8'h37 + d);
            end
            send_byte(8'h0D);
        end
    endtask

    // nombre de « : » (deux-points + espace) reçus depuis l'octet « from »
    integer cc, ci;
    task count_colons; input integer from;
        begin
            cc = 0;
            for (ci = from; ci + 1 < n; ci = ci + 1)
                if (txlog[ci] == 8'h3A && txlog[ci+1] == 8'h20) cc = cc + 1;
        end
    endtask
    task wait_colons; input integer from, target; integer t;
        begin
            t = 0; count_colons(from);
            while (cc < target && t < 20000) begin #(BIT); t = t + 1; count_colons(from); end
            if (cc < target) begin $display("ECHEC : attente de %0d invites, recu %0d", target, cc); err = err + 1; end
        end
    endtask
    task wait_prompt; input integer from; integer t;               // attend « > » en fin de journal
        begin
            t = 0;
            while (!(n >= from + 2 && txlog[n-2] == 8'h3E && txlog[n-1] == 8'h20) && t < 20000) begin #(BIT); t = t + 1; end
            if (t >= 20000) begin $display("ECHEC : pas d'invite > apres l'octet %0d", from); err = err + 1; end
            #(BIT*40);
        end
    endtask

    integer mark = 0;
    task expect_s; input [8*80-1:0] pat; integer i, j, len; reg ok, found;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (pat[8*i +: 8] != 0) len = i + 1;
            found = 0;
            for (i = mark; i + len <= n && !found; i = i + 1) begin
                ok = 1;
                for (j = 0; j < len; j = j + 1) if (txlog[i+j] !== pat[8*(len-1-j) +: 8]) ok = 0;
                if (ok) begin found = 1; mark = i + len; end
            end
            if (!found) begin
                $display("ECHEC : %0s absent apres l'octet %0d (recu %0d octets)", pat, mark, n);
                err = err + 1;
            end
        end
    endtask

    function [7:0] hexch; input [3:0] d; hexch = (d < 10) ? 8'h30 + d : 8'h37 + d; endfunction
    function [31:0] hex4; input [15:0] v;                     // 4 chiffres hexa en majuscules (ASCII)
        hex4 = {hexch(v[15:12]), hexch(v[11:8]), hexch(v[7:4]), hexch(v[3:0])};
    endfunction
    reg [15:0] w [0:1023];
    reg [8*80-1:0] line;
    reg [15:0] ad;
    integer nw, i, base, sent, n0;

    // Envoie le programme déjà lu dans w[] (nw mots) à l'adresse 1100 : mêmes règles que im1send.py
    task upload;
        begin
            n0 = n; base = n;
            send_str("e 1100\015");
            wait_colons(base, 1);
            sent = 0;
            for (i = 0; i < nw; i = i + 1) begin
                count_colons(base);
                while (sent - (cc - 1) >= 2) begin #(BIT); count_colons(base); end   // fenêtre de 2 lignes
                send_hex4(w[i]);
                sent = sent + 1;
            end
            wait_colons(base, nw + 1);
            send_byte(8'h0D);                                          // ligne vide : fin de saisie
            wait_prompt(base);
            // l'écho doit être exact : « e 1100 », puis pour chaque mot « aaaa: wwww »
            mark = n0;
            expect_s("e 1100\015\012");
            for (i = 0; i < nw; i = i + 1) begin
                ad = 16'h1100 + i;
                line = {hex4(ad), ": ", hex4(w[i]), 8'h0D, 8'h0A};
                expect_s(line);
            end
            ad = 16'h1100 + nw;
            line = {hex4(ad), ": ", 8'h0D, 8'h0A, "> "};
            expect_s(line);
        end
    endtask

    initial begin
        #500 rst_n = 1;
        #(BIT*600);                                                    // le moniteur démarre et affiche sa bannière
        wait_prompt(0);

        // ---- programme 1 : hello ----
        for (i = 0; i < 1024; i = i + 1) w[i] = 16'hxxxx;
        $readmemh("build/hello_words.hex", w);
        nw = 0; while (w[nw] !== 16'hxxxx && nw < 1024) nw = nw + 1;
        $display("hello : %0d mots", nw);
        upload;
        n0 = n; send_str("g 1100\015"); wait_prompt(n0);
        mark = n0; expect_s("Hello, World!\015\012> ");

        // ---- programme 2 : alpha (plus long, une boucle) ----
        for (i = 0; i < 1024; i = i + 1) w[i] = 16'hxxxx;
        $readmemh("build/alpha_words.hex", w);
        nw = 0; while (w[nw] !== 16'hxxxx && nw < 1024) nw = nw + 1;
        $display("alpha : %0d mots", nw);
        upload;
        n0 = n; send_str("g 1100\015"); wait_prompt(n0);
        mark = n0; expect_s("ABCDEFGHIJKLMNOPQRSTUVWXYZ\015\012> ");

        if (halted) begin $display("ECHEC : CPU en HALT"); err = err + 1; end
        if (err != 0) begin
            $write("JOURNAL UART (%0d octets) :", n);
            for (b = 0; b < n && b < 700; b = b + 1) $write(" %02h", txlog[b]);
            $write("\n");
        end
        if (err == 0) $display("OK   tb_send_ref : envoi UART (fenetre de 2 lignes, echo exact, hello et alpha executes)");
        else          $display("ECHEC tb_send_ref : %0d erreur(s)", err);
        $finish;
    end
    initial begin #900_000_000; $display("ECHEC tb_send_ref : delai depasse (%0d octets recus)", n); $finish; end
endmodule


// =============================================================================
//  tb_top_kbd : sommet complet (PLL 12 MHz modélisées, resets, E/S bidirectionnelles D+/D-)
//  avec un faux clavier low-speed branché comme sur la carte (2 x 15 kohm vers GND).
//  LED_MODE 3 : on doit voir, dans l'ordre, PLL USB, ligne J, connexion stable, reset du bus, clavier énuméré, sans parasite.
// =============================================================================
module tb_top_kbd;
    reg clk27 = 0, s1 = 0, s2 = 0, urx = 1;
    always #18.5185 clk27 = ~clk27;
    wire [5:0] led_n; wire utx, cp, cn; wire [2:0] dpp, dnn; wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    fake_keyboard kbd (.dp(dp), .dm(dm));
    im1r_top #(.MONITOR_HEX("monitor_ref.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(3), .REMOTE_MASK(16'h0000), .REMOTE_SAFE(16'h0000)) dut (   // tout LOCAL (IM-1 d'avant la carte E/S) : ces bancs testent l'hote USB de la carte CPU, que REMOTE_MASK[0] = 1 (etape 3 et 4) met en reset
        .clk27(clk27), .s1(s1), .s2(s2), .led_n(led_n), .uart_tx(utx), .uart_rx(urx),
        .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3(),
        .usb_dp(dp), .usb_dm(dm), .tmds_clk_p(cp), .tmds_clk_n(cn), .tmds_d_p(dpp), .tmds_d_n(dnn));
    defparam dut.u_core.USB_MS_TICKS = 300;
    defparam dut.u_core.USB_POLL_MS = 2;
    wire [5:0] l = ~led_n;
    integer err = 0, n;
    initial begin
        #30000;
        if (l[0] !== 1'b1) begin $display("ECHEC : LED0 (PLL USB) eteinte"); err = err + 1; end
        for (n = 0; n < 400 && l[4] !== 1'b1; n = n + 1) #50000;
        if (l[4] !== 1'b1) begin $display("ECHEC : clavier non enumere (LEDs = %b)", l); err = err + 1; end
        #200000;
        if (l !== 6'b011111) begin $display("ECHEC : LEDs = %b (attendu 011111 : PLL, J, connexion, reset bus, enumere, pas de parasite)", l); err = err + 1; end
        if (err == 0) $display("OK   tb_top_kbd : sommet complet + faux clavier : PLL USB, ligne J, reset bus, enumeration, aucune erreur");
        else          $display("ECHEC tb_top_kbd : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_top_noise : comme tb_top_kbd, mais des impulsions parasites (D+ monte pendant 80 ns toutes les 3,1 us,
//  comme une diaphonie venant des paires HDMI voisines) pendant l'attente de connexion.
//  Le filtre de la ligne J doit les ignorer : le clavier est énuméré et la LED « ligne quittée J » signale les parasites.
// =============================================================================
module tb_top_noise;
    reg clk27 = 0, s1 = 0, s2 = 0, urx = 1;
    always #18.5185 clk27 = ~clk27;
    wire [5:0] led_n; wire utx, cp, cn; wire [2:0] dpp, dnn; wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    reg noise = 1'b1, spike = 1'b0;
    assign dp = spike ? 1'b1 : 1'bz;
    always begin #3100; if (noise) begin spike = 1'b1; #80; spike = 1'b0; end end
    fake_keyboard kbd (.dp(dp), .dm(dm));
    im1r_top #(.MONITOR_HEX("monitor_ref.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(3), .REMOTE_MASK(16'h0000), .REMOTE_SAFE(16'h0000)) dut (   // tout LOCAL (IM-1 d'avant la carte E/S) : ces bancs testent l'hote USB de la carte CPU, que REMOTE_MASK[0] = 1 (etape 3 et 4) met en reset
        .clk27(clk27), .s1(s1), .s2(s2), .led_n(led_n), .uart_tx(utx), .uart_rx(urx),
        .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3(),
        .usb_dp(dp), .usb_dm(dm), .tmds_clk_p(cp), .tmds_clk_n(cn), .tmds_d_p(dpp), .tmds_d_n(dnn));
    defparam dut.u_core.USB_MS_TICKS = 300;
    defparam dut.u_core.USB_POLL_MS = 2;
    wire [5:0] l = ~led_n;
    integer err = 0, n;
    initial begin
        for (n = 0; n < 400 && l[2] !== 1'b1; n = n + 1) #50000;   // connexion malgré les parasites
        noise = 1'b0;                                             // on coupe le bruit avant la suite (échanges de paquets)
        if (l[2] !== 1'b1) begin $display("ECHEC : connexion jamais detectee avec parasites (LEDs = %b)", l); err = err + 1; end
        for (n = 0; n < 400 && l[4] !== 1'b1; n = n + 1) #50000;
        if (l[4] !== 1'b1) begin $display("ECHEC : clavier non enumere (LEDs = %b)", l); err = err + 1; end
        if (l[5] !== 1'b1) begin $display("ECHEC : la LED parasites aurait du s'allumer (LEDs = %b)", l); err = err + 1; end
        if (err == 0) $display("OK   tb_top_noise : parasites sur D+ pendant l'attente de connexion : filtrage, enumeration, LED parasites allumee");
        else          $display("ECHEC tb_top_noise : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_top_health : sommet complet avec les réglages PAR DÉFAUT (LED_MODE 4 : état de santé) + faux clavier.
//  - quand tout fonctionne, les 6 LEDs sont allumées (led_n = 000000) ;
//  - la LED RGB WS2812 (broche ws2812) reçoit en boucle UN pixel noir : 24 bits « 0 »
//    (haut 10 cycles de clk_pix = 0,40 us, période 31 cycles = 1,23 us), séparés par un repos de plus de 280 us.
// =============================================================================
module tb_top_health;
    reg clk27 = 0, s1 = 0, s2 = 0, urx = 1;
    always #18.5185 clk27 = ~clk27;
    wire [5:0] led_n; wire utx, cp, cn; wire [2:0] dpp, dnn; wire dp, dm; wire ws;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    fake_keyboard kbd (.dp(dp), .dm(dm));
    im1r_top #(.MONITOR_HEX("monitor_ref.hex"), .FONT_HEX("font_ref.hex"), .REMOTE_MASK(16'h0000), .REMOTE_SAFE(16'h0000)) dut (   // LED_MODE par défaut du sommet ; tout LOCAL : les 6 LEDs de la carte CPU seule (la LED 5 = clavier local enuméré ; avec REMOTE_MASK[0] = 1 elle reste éteinte, rapport 15 §12 point 13)
        .clk27(clk27), .s1(s1), .s2(s2), .led_n(led_n), .ws2812(ws), .uart_tx(utx), .uart_rx(urx),
        .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3(),
        .usb_dp(dp), .usb_dm(dm), .tmds_clk_p(cp), .tmds_clk_n(cn), .tmds_d_p(dpp), .tmds_d_n(dnn));
    defparam dut.u_core.USB_MS_TICKS = 300;
    defparam dut.u_core.USB_POLL_MS = 2;

    // ---------- Mesures sur la ligne WS2812 ----------
    integer nrise = 0, nfall = 0, nbad = 0, ngap = 0;
    realtime t_rise = 0, t_prev = 0, d_hi, d_per, hi_min = 1.0e9, hi_max = 0, per_min = 1.0e9, per_max = 0, gap_min = 1.0e9;
    always @(posedge ws) begin
        if (nrise > 0) begin
            d_per = $realtime - t_prev;
            if (d_per < 20000.0) begin                         // dans une trame : période d'un bit
                if (d_per < per_min) per_min = d_per;
                if (d_per > per_max) per_max = d_per;
            end else begin                                     // entre deux trames : repos
                ngap = ngap + 1;
                if (d_per < gap_min) gap_min = d_per;
            end
        end
        t_prev = $realtime; t_rise = $realtime; nrise = nrise + 1;
    end
    always @(negedge ws) if (nrise > nfall) begin       // ignore le passage X -> 0 du démarrage
        d_hi = $realtime - t_rise; nfall = nfall + 1;
        if (d_hi < hi_min) hi_min = d_hi;
        if (d_hi > hi_max) hi_max = d_hi;
    end

    integer err = 0, n;
    initial begin
        for (n = 0; n < 400 && led_n !== 6'b000000; n = n + 1) #50000;
        if (led_n !== 6'b000000) begin $display("ECHEC : les 6 LEDs ne sont pas toutes allumees (led_n = %b)", led_n); err = err + 1; end
        if (ws !== 1'b0) begin $display("ECHEC : ws2812 devrait etre bas au repos"); err = err + 1; end
        // on attend au moins deux trames complètes (une trame toutes les 2,6 ms)
        while ($realtime < 6800000.0) #50000;
        if (nrise !== 48 || nfall !== 48) begin $display("ECHEC : %0d fronts montants / %0d descendants (attendu 48 = 2 trames de 24 bits)", nrise, nfall); err = err + 1; end
        if (hi_min < 390.0 || hi_max > 405.0) begin $display("ECHEC : largeur du niveau haut %0f..%0f ns (attendu 397 ns = bit 0)", hi_min, hi_max); err = err + 1; end
        if (per_min < 1220.0 || per_max > 1240.0) begin $display("ECHEC : periode d'un bit %0f..%0f ns (attendu 1230 ns)", per_min, per_max); err = err + 1; end
        if (ngap !== 1 || gap_min < 280000.0) begin $display("ECHEC : repos entre trames : %0d repos, minimum %0f ns (attendu >= 280 us)", ngap, gap_min); err = err + 1; end
        if (err == 0) $display("OK   tb_top_health : 6 LEDs allumees (LED_MODE 4 par defaut) ; WS2812 : 2 trames de 24 bits a 0 (0,40 us / 1,23 us), repos %0f us", gap_min / 1000.0);
        else          $display("ECHEC tb_top_health : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_top_health_es : le sommet avec les réglages PAR DÉFAUT de la carte CPU livrée (étape 4 : REMOTE_MASK = 0299, REMOTE_SAFE = 0091),
//  sans carte E/S branchée. LED_MODE 4 : les LEDs 0 à 4 s'allument (PLL vidéo, PLL USB, CPU en marche, SDRAM, bannière écrite),
//  la LED 5 (clavier énuméré de la carte CPU) RESTE ÉTEINTE : le clavier est sur la carte E/S et l'hôte USB local est tenu en reset
//  (rapport 15 §12 point 13). Même chose que ce que montre la vraie carte CPU (LEDs 0-4 allumées, 5 éteinte).
// =============================================================================
module tb_top_health_es;
    reg clk27 = 0, s1 = 0, s2 = 0, urx = 1;
    always #18.5185 clk27 = ~clk27;
    wire [5:0] led_n; wire utx, cp, cn; wire [2:0] dpp, dnn; wire dp, dm; wire ws;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    fake_keyboard kbd (.dp(dp), .dm(dm));                 // un clavier est branché sur les broches USB de la carte CPU : il ne doit PAS être vu
    im1r_top #(.MONITOR_HEX("monitor_ref.hex"), .FONT_HEX("font_ref.hex")) dut (   // tous les réglages par défaut
        .clk27(clk27), .s1(s1), .s2(s2), .led_n(led_n), .ws2812(ws), .uart_tx(utx), .uart_rx(urx),
        .sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3(),
        .usb_dp(dp), .usb_dm(dm), .tmds_clk_p(cp), .tmds_clk_n(cn), .tmds_d_p(dpp), .tmds_d_n(dnn));
    defparam dut.u_core.USB_MS_TICKS = 300;
    defparam dut.u_core.USB_POLL_MS = 2;
    reg oe_seen = 1'b0;
    always @(dut.u_core.usb_oe) if (dut.u_core.usb_oe === 1'b1) oe_seen = 1'b1;
    integer err = 0, n;
    initial begin
        for (n = 0; n < 400 && led_n !== 6'b100000; n = n + 1) #50000;
        if (led_n !== 6'b100000) begin $display("ECHEC : LEDs 0 a 4 allumees et 5 eteinte attendues (led_n = 100000), led_n = %b", led_n); err = err + 1; end
        #8000000;                                          // 8 ms de plus : le clavier branche sur la carte CPU ne doit jamais etre enumere
        if (led_n !== 6'b100000) begin $display("ECHEC : led_n = %b apres 8 ms (le clavier local ne doit pas etre enumere)", led_n); err = err + 1; end
        if (oe_seen) begin $display("ECHEC : l'hote USB de la carte CPU a pilote D+ / D- : il doit rester en reset (broches relachees)"); err = err + 1; end
        if (err == 0) $display("OK   tb_top_health_es : reglages par defaut (etape 4), sans carte E/S : LEDs 0-4 allumees, LED 5 eteinte (clavier local jamais enumere, ligne USB relachee)");
        else          $display("ECHEC tb_top_health_es : %0d erreur(s)", err);
        $finish;
    end
endmodule


// =============================================================================
//  tb_leds_sante : LED_MODE 4 au niveau du cœur, avec le moniteur UART et un faux clavier.
//  1) quand tout fonctionne : leds = 111111 ; 2) « W F030 0015 » : les LEDs appartiennent au programme (010101) ;
//  3) « W F030 0000 » : toutes éteintes (le programme garde la main) ; 4) après un reset : l'état de santé revient.
// =============================================================================
module tb_leds_sante;
    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;               // 25,2 MHz
    always #41.6667 clk_usb = ~clk_usb;               // 12 MHz
    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;
    fake_keyboard kbd (.dp(dp), .dm(dm));

    localparam CPB = 219;
    localparam real BIT = CPB * 39.6826;
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;
    wire [9:0] qr, qg, qb;
    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(4),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb), .halted(halted));

    task send_byte; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*40-1:0] s; integer i, len;
        begin
            len = 0;
            for (i = 0; i < 40; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
            for (i = len - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
        end
    endtask

    integer err = 0, k;
    initial begin
        #500 rst_n = 1;
        for (k = 0; k < 600 && leds !== 6'b111111; k = k + 1) #50000;
        if (leds !== 6'b111111) begin $display("ECHEC : etat de sante = %b (attendu 111111)", leds); err = err + 1; end
        send_str("w f030 0015\015"); #(BIT*300);   // le moniteur répond (écho, exécution, invite) 
        if (leds !== 6'b010101) begin $display("ECHEC : apres W F030 0015, LEDs = %b (attendu 010101)", leds); err = err + 1; end
        send_str("w f030 0000\015"); #(BIT*300);   // le moniteur répond (écho, exécution, invite) 
        if (leds !== 6'b000000) begin $display("ECHEC : apres W F030 0000, LEDs = %b (attendu 000000)", leds); err = err + 1; end
        // reset : le programme perd la main, l'état de santé revient
        rst_n = 0; #500; rst_n = 1;
        for (k = 0; k < 600 && leds !== 6'b111111; k = k + 1) #50000;
        if (leds !== 6'b111111) begin $display("ECHEC : apres reset, LEDs = %b (attendu 111111)", leds); err = err + 1; end
        if (err == 0) $display("OK   tb_leds_sante : LED_MODE 4 : 111111 quand tout va bien, W F030 prend la main, le reset rend l'etat de sante");
        else          $display("ECHEC tb_leds_sante : %0d erreur(s)", err);
        $finish;
    end
    initial begin #600_000_000; $display("ECHEC tb_leds_sante : delai depasse (leds = %b)", leds); $finish; end
endmodule
