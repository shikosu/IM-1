// =============================================================================
//  IM-1 / Irchystem — bancs de test de la SOURIS USB et de l'état des touches de la carte E/S
//  (rapport 01 d'Irchystem, §1 et §2 : registres SOU_ETAT 0xF003, SOU_X 0xF004, SOU_Y 0xF005, SOU_Z 0xF006, SOU_RAP 0xF007, TOUCHES 0xF008..0xF00F, bit [5] de USB_PORTS)
// =============================================================================
//  Écrits d'après le CONTRAT seulement (rapports/01_souris_et_touches.md) : leur auteur n'a pas lu es_ref.v ni usb_host_es.v.
//
//  Le CPU exécute exemples/souris_sim.asm : il recopie les registres de la carte E/S en RAM (USB_PORTS, KBD_STATUS, SOU_X, SOU_Y,
//  SOU_Z, SOU_RAP, TOUCHES, événements clavier, journal des valeurs de USB_PORTS) ; SOU_ETAT, dont la lecture est destructive, n'est lu
//  que SUR DEMANDE du banc (deux lectures de suite). La carte E/S est la vraie (im1es_top), à deux ports USB. Les appareils sont
//  des modèles de simulation écrits avec des délais, indépendants de l'hôte :
//     souris_dev    ma souris (ce fichier) : descripteurs réalistes (configuration de 34 octets 9+9+9+7, ou de 59 octets avec 2 interfaces),
//                   numéro d'endpoint, vitesse, taille de rapport (3 à 8 octets), STALL à SET_PROTOCOL / SET_IDLE, NAK sans mouvement,
//                   ACK perdu (même rapport, même bascule renvoyé), rapports courts ;
//     fake_keyboard le faux clavier de tb_system_ref.v (rapports de 8 octets).
//
//  Un banc = un module tb_souris_*, qui affiche « OK tb_souris_xxx » ou « ECHEC tb_souris_xxx : ... » en dernière ligne.
//  Si le matériel n'est pas prêt (ou si un registre est faux) un banc échoue PROPREMENT : messages « ERREUR ... », délai maximal
//  borné à chaque attente, pas de blocage ; une attente indispensable qui échoue arrête le banc tout de suite.
//
//    ---- une souris seule (USB_PORTS exact, énumération, KBD_STATUS sans « clavier prêt », valeurs de départ, quelques déplacements)
//    tb_souris_ls1     low-speed, port 1, endpoint 1, rapports de 3 octets                           USB_PORTS = 003D
//    tb_souris_fs1     full-speed, port 1, endpoint 2, rapports de 4 octets                          USB_PORTS = 003F
//    tb_souris_ls2     low-speed, port 2, endpoint 2, rapports de 5 octets                           USB_PORTS = 3D00
//    tb_souris_fs2     full-speed, port 2, endpoint 1, rapports de 3 octets                          USB_PORTS = 3F00
//    tb_souris_cfg2    configuration à 2 interfaces (59 octets), full-speed, port 2, endpoint 3      USB_PORTS = 3F00
//    tb_souris_cfg2ls  idem en low-speed, port 1, endpoint 2, rapports de 5 octets                   USB_PORTS = 003D
//    tb_souris_stall   STALL à SET_PROTOCOL et à SET_IDLE (toléré) : low-speed port 1
//    tb_souris_stall2  STALL à SET_IDLE seul : full-speed port 2, rapports de 4 octets
//    tb_souris_hid0    appareils HID qui ne sont PAS une souris (protocole 0 ; sous-classe 0) : non gérés, 0F0D, jamais configurés
//    ---- déplacements
//    tb_souris_depl    valeurs signées −128 −1 0 127, débordement modulo 65 536 (X vers le haut, Y vers le bas), somme exacte après ~650 rapports, full-speed
//    tb_souris_depl_ls idem en low-speed (moins de rapports, pas de débordement)
//    ---- boutons
//    tb_souris_bout    état actuel, appuis [6:4] (bouton tenu = un seul appui, effacés par la lecture), clic court, SOU_X/SOU_Y ne changent rien,
//                      rafale de lectures de SOU_ETAT : aucun appui perdu ni compté deux fois
//    ---- doublons, rapports courts
//    tb_souris_dup     ACK perdu (le même rapport revient avec la même bascule) compté une fois ; NAK ; rapport de moins de 3 octets ignoré (low-speed)
//    tb_souris_dup_fs  idem full-speed, rapports de 5 octets (l'octet 3 s'ajoute à SOU_Z, les suivants sont ignorés)
//    ---- molette (contrat v1.2). Tous les bancs comparent SOU_Z et SOU_RAP en même temps que SOU_X et SOU_Y (chk_xy)
//    tb_souris_mol     full-speed, port 2, rapports de 4 octets : dz +1 −1 −128 127, débordement, rapports de 2 à 20 octets mélangés, ACK perdus,
//                      SOU_RAP (longueur, octet 3), débranchement et rebranchement
//    tb_souris_mol_ls  idem en low-speed, port 1, rapports de 5 octets (moins de rapports, pas de débordement par le haut)
//    ---- plusieurs appareils
//    tb_souris_mixa    clavier LS port 1 + souris FS port 2, souris branchée en premier                USB_PORTS = 3F15
//    tb_souris_mixb    souris LS port 1 + clavier FS port 2, clavier branché en premier                USB_PORTS = 173D
//    tb_souris_mixc    clavier FS port 1 + souris LS port 2, branchés ensemble                         USB_PORTS = 3D17
//    tb_souris_mixd    souris FS port 1 + clavier LS port 2, clavier branché en premier               USB_PORTS = 153F
//    tb_souris_2sou    deux souris : une seule gérée (0F3D ou 3F0D), l'autre jamais configurée, [5] = 0 du début à la fin
//    tb_souris_plug    souris LS + clavier FS : débranchement / rebranchement de la souris, puis du clavier (valeurs exigées par le contrat)
//    ---- touches
//    tb_souris_touches    clavier LS seul : TOUCHES (plusieurs touches, relâchement, modificateurs, codes 0 à 3 et >= 0x70, « trop de touches »), événements KBD_DATA
//    tb_souris_touches_fs idem, clavier full-speed sur le port 2
//    ---- reset et carte absente
//    tb_souris_reset   reset du bus : tout à 0, puis tout recommence
//    tb_souris_absent  SANS carte E/S : tous les registres (0xF003 .. 0xF00F compris) lisent 0 (REMOTE_SAFE), le programme va au bout
//    ---- validation du modèle de souris
//    tb_souris_modele  l'hôte minimal souris_hote_min énumère 6 variantes de souris et lit des rapports (aucune carte, aucun CPU)
//    tb_souris_modele_kbd  mon modèle de souris, configuré en CLAVIER boot, est énuméré par la VRAIE carte E/S (touches, ACK perdu) : prouve que
//                      les paquets du modèle (SYNC, NRZI, bourrage, CRC, bascules, délais) sont ceux que l'hôte attend
//
//  Compiler : python3 outils/im1asm.py exemples/souris_sim.asm build/souris_prog.hex
//             iverilog -g2005 -DIM1_SIM -s tb_souris_ls1 -o build/tb_souris_ls1 tb_souris.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v
//  (tb_souris_modele : seul tb_souris.v suffit.)  -DSOURIS_DBG : affiche les paquets reçus par la souris (mise au point).
//  Durée de simulation : de 1 ms (absent) à 45 ms (depl) ; environ 2 s de calcul par ms simulée.
//  Un banc s'arrête après 12 erreurs ; un registre qui n'a pas la valeur attendue se voit au bout d'un délai borné (1,5 à 3 ms simulées).  Le programme se cherche en build/souris_prog.hex ; autre chemin : -DSOURIS_HEX='"chemin"'.
// =============================================================================
`timescale 1ns/1ps
`ifndef SOURIS_HEX
`define SOURIS_HEX "build/souris_prog.hex"
`endif


// =============================================================================
//  Ma souris USB (modèle de simulation, indépendant de l'hôte)
// =============================================================================
//  Écrite avec des délais (#). Ligne : tirage sur D- (low-speed) ou D+ (full-speed) quand elle est branchée ; elle ne fait rien
//  quand elle est débranchée. Elle garde un journal de ce que l'hôte lui fait faire (compteurs n_*, journal des requêtes SETUP).
module souris_dev (inout wire dp, inout wire dm);
    parameter real BIT   = 666.667;            // ns par bit (full-speed : 83.333)
    parameter      FS    = 0;                  // 1 = full-speed
    parameter      EPN   = 1;                  // numéro de l'endpoint interrupt IN de l'interface 0 (1 à 15)
    parameter      RLEN  = 3;                  // taille des rapports normaux : 3, 4, 5 ... 8 octets
    parameter      TWOIF = 0;                  // 1 : configuration de 59 octets à 2 interfaces (interface 1 = autre HID, autre endpoint)
    parameter      MPS0  = 8;                  // paquets de l'endpoint 0 (8 en low-speed ; 8, 16, 32 ou 64 en full-speed)
    parameter      PROTO = 2;                  // protocole de l'interface 0 : 2 souris boot, 1 clavier boot, 0 aucun
    parameter      SUB   = 1;                  // sous-classe de l'interface 0 : 1 boot
    parameter      STP   = 0;                  // 1 : STALL à SET_PROTOCOL
    parameter      STI   = 0;                  // 1 : STALL à SET_IDLE
    parameter [15:0] VID = 16'h046D;
    parameter [15:0] PID = 16'hC077;
    localparam [7:0] EPA   = 8'h80 | EPN;                              // adresse de l'endpoint (IN)
    localparam [7:0] EPB   = 8'h80 | ((EPN == 15) ? 1 : EPN + 1);      // endpoint de l'interface 1
    localparam [7:0] PRB   = PROTO;
    localparam [7:0] SUBB  = SUB;
    localparam [7:0] MPSB  = MPS0;
    localparam [7:0] RLB   = RLEN;
    localparam integer EP2N = (EPN == 15) ? 1 : EPN + 1;
    localparam integer CFGLEN = TWOIF ? 59 : 34;
    localparam [1:0] JV = FS ? 2'b10 : 2'b01;                          // {D+, D-} à l'état J
    localparam [1:0] KV = FS ? 2'b01 : 2'b10;                          //             à l'état K
    wire is_J   = FS ? (dp === 1'b1 && dm === 1'b0) : (dp === 1'b0 && dm === 1'b1);
    wire is_K   = FS ? (dp === 1'b0 && dm === 1'b1) : (dp === 1'b1 && dm === 1'b0);
    wire is_SE0 = (dp === 1'b0 && dm === 1'b0);

    // ---- électrique ----
    reg connected = 1'b1;
    assign (pull1, highz0) dm = (FS == 0) ? connected : 1'b0;
    assign (pull1, highz0) dp = (FS != 0) ? connected : 1'b0;
    reg oe = 1'b0;
    reg [1:0] drv = 2'b00;
    assign dp = oe ? drv[1] : 1'bz;
    assign dm = oe ? drv[0] : 1'bz;

    localparam [7:0] P_OUT = 8'hE1, P_IN = 8'h69, P_SETUP = 8'h2D, P_SOF = 8'hA5, P_D0 = 8'hC3, P_D1 = 8'h4B,
                     P_ACK = 8'hD2, P_NAK = 8'h5A, P_STALL = 8'h1E;

    // ---- descripteurs ----
    reg [8*18-1:0] DEVD;
    reg [8*34-1:0] CFG1;
    reg [8*59-1:0] CFG2;
    reg [8*50-1:0] RPTD;
    reg [7:0] dev [0:17];
    reg [7:0] cfg [0:63];
    reg [7:0] rpt [0:49];
    integer ii;
    initial begin
        DEVD = {8'h12, 8'h01, 8'h10, 8'h01, 8'h00, 8'h00, 8'h00, MPSB, VID[7:0], VID[15:8], PID[7:0], PID[15:8],
                8'h00, 8'h01, 8'h01, 8'h02, 8'h00, 8'h01};
        // configuration : 9 (config) + 9 (interface 0) + 9 (HID) + 7 (endpoint) = 34 octets
        CFG1 = {8'h09, 8'h02, 8'h22, 8'h00, 8'h01, 8'h01, 8'h00, 8'hA0, 8'h32,
                8'h09, 8'h04, 8'h00, 8'h00, 8'h01, 8'h03, SUBB, PRB, 8'h00,
                8'h09, 8'h21, 8'h11, 8'h01, 8'h00, 8'h01, 8'h22, 8'h32, 8'h00,
                8'h07, 8'h05, EPA, 8'h03, 8'h08, 8'h00, 8'h0A};
        // variante : 2 interfaces = 9 + (9 + 9 + 7) + (9 + 9 + 7) = 59 octets ; l'interface 1 (HID sans protocole boot) a son propre endpoint
        CFG2 = {8'h09, 8'h02, 8'h3B, 8'h00, 8'h02, 8'h01, 8'h00, 8'hA0, 8'h32,
                8'h09, 8'h04, 8'h00, 8'h00, 8'h01, 8'h03, SUBB, PRB, 8'h00,
                8'h09, 8'h21, 8'h11, 8'h01, 8'h00, 8'h01, 8'h22, 8'h32, 8'h00,
                8'h07, 8'h05, EPA, 8'h03, 8'h08, 8'h00, 8'h0A,
                8'h09, 8'h04, 8'h01, 8'h00, 8'h01, 8'h03, 8'h00, 8'h00, 8'h00,
                8'h09, 8'h21, 8'h11, 8'h01, 8'h00, 8'h01, 8'h22, 8'h32, 8'h00,
                8'h07, 8'h05, EPB, 8'h03, 8'h04, 8'h00, 8'h0A};
        // descripteur de rapport d'une souris boot (50 octets)
        RPTD = {8'h05, 8'h01, 8'h09, 8'h02, 8'hA1, 8'h01, 8'h09, 8'h01, 8'hA1, 8'h00, 8'h05, 8'h09, 8'h19, 8'h01, 8'h29, 8'h03,
                8'h15, 8'h00, 8'h25, 8'h01, 8'h95, 8'h03, 8'h75, 8'h01, 8'h81, 8'h02, 8'h95, 8'h01, 8'h75, 8'h05, 8'h81, 8'h01,
                8'h05, 8'h01, 8'h09, 8'h30, 8'h09, 8'h31, 8'h15, 8'h81, 8'h25, 8'h7F, 8'h75, 8'h08, 8'h95, 8'h02, 8'h81, 8'h06,
                8'hC0, 8'hC0};
        for (ii = 0; ii < 18; ii = ii + 1) dev[ii] = DEVD[8*(17-ii) +: 8];
        for (ii = 0; ii < 50; ii = ii + 1) rpt[ii] = RPTD[8*(49-ii) +: 8];
        for (ii = 0; ii < 64; ii = ii + 1) cfg[ii] = 8'h00;
        if (TWOIF) for (ii = 0; ii < 59; ii = ii + 1) cfg[ii] = CFG2[8*(58-ii) +: 8];
        else       for (ii = 0; ii < 34; ii = ii + 1) cfg[ii] = CFG1[8*(33-ii) +: 8];
    end

    // ---- état ----
    reg  [6:0] addr = 7'd0, pend_addr = 7'd0;
    reg        addr_pend = 1'b0, configured = 1'b0, tog = 1'b0, ctog = 1'b0;
    integer    stage = 0;                       // 0 rien, 1 données IN, 2 statut IN (sans données), 3 statut OUT, 4 STALL, 5 paquet vide à envoyer
    reg  [7:0] cin [0:63];
    integer    cin_len = 0, cin_off = 0, cin_req = 0;
    reg  [7:0] st [0:7];
    reg  [7:0] protocol = 8'hFF;                // dernier SET_PROTOCOL reçu (wValue)
    reg [15:0] idle_w = 16'hFFFF;               // dernier SET_IDLE reçu (wValue)
    reg  [7:0] cfgval = 8'hFF;                  // dernier SET_CONFIGURATION reçu (wValue)
    reg [15:0] proto_idx = 16'hFFFF, idle_idx = 16'hFFFF;

    // ---- journal ----
    integer n_setup = 0, n_reset = 0, n_keep = 0, n_bad = 0, n_tok_bad = 0, n_sof = 0, n_sof_bad = 0, n_frame_jump = 0, last_frame = -1;
    integer n_setcfg = 0, n_setproto = 0, n_setidle = 0, seq_cfg = -1, seq_proto = -1, seq_idle = -1;
    integer n_in = 0, n_nak = 0, n_in_ep2 = 0, n_in_wrong = 0, n_acked = 0, n_lost = 0, n_resend = 0, n_cfg_get = 0;
    integer n_hid_get = 0, max_cfg_wlen = 0;
    reg [7:0]  s_req [0:63];                    // requêtes SETUP reçues, dans l'ordre : bmRequestType, bRequest
    reg [7:0]  s_typ [0:63];
    reg [15:0] s_val [0:63];

    // ---- file de rapports (jusqu'à 2 048 rapports de 8 octets au plus) ----
    reg  [7:0] qb [0:16383];
    integer    ql [0:2047];
    integer    qh = 0, qt = 0;
    reg  [7:0] w3 = 8'h00, w4 = 8'h00, w5 = 8'h00, w6 = 8'h00, w7 = 8'h00;   // octets de rang 3 à 7 des rapports normaux (molette ...)
    integer    lose_n = 0;                      // les n prochains ACK de l'hôte sur l'endpoint 1 sont « perdus » : le même rapport sera renvoyé
    reg        sent_flag = 1'b0;                // le rapport en tête de file a déjà été envoyé une fois
    function integer qn; input dummy; qn = (qt - qh + 2048) % 2048; endfunction

    task q_raw;                                 // un rapport de len octets (0 à 64 ; au-delà de 8 : octets 5A)
        input integer len; input [7:0] b0, b1, b2, b3, b4, b5, b6, b7;
        begin
            qb[qt*8+0] = b0; qb[qt*8+1] = b1; qb[qt*8+2] = b2; qb[qt*8+3] = b3;
            qb[qt*8+4] = b4; qb[qt*8+5] = b5; qb[qt*8+6] = b6; qb[qt*8+7] = b7;
            ql[qt] = len;
            qt = (qt + 1) % 2048;
        end
    endtask
    task move;                                  // rapport normal : boutons, dx, dy (signés), puis w3 ... (RLEN octets)
        input integer b, dx, dy;
        begin q_raw(RLEN, b & 8'hFF, dx & 8'hFF, dy & 8'hFF, w3, w4, w5, w6, w7); end
    endtask

    // ---- CRC (calcul indépendant de l'hôte) ----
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
    function [15:0] crc16b;                     // un octet de plus dans le CRC16
        input [15:0] c0; input [7:0] d;
        integer j; reg [15:0] c;
        begin
            c = c0;
            for (j = 0; j < 8; j = j + 1)
                c = (d[j] ^ c[15]) ? ({c[14:0], 1'b0} ^ 16'h8005) : {c[14:0], 1'b0};
            crc16b = c;
        end
    endfunction

    // ---- réception d'un paquet : pk[0..plen-1] (sans SYNC), pk_ok ----
    reg  [7:0] pk [0:79];
    integer    plen = 0;
    reg        pk_ok = 1'b0;
    reg        have_pending = 1'b0;
    reg  [7:0] tp [0:79];
    task bus_reset;
        begin
            n_reset = n_reset + 1;
            addr = 0; addr_pend = 0; configured = 0; stage = 0; tog = 0; ctog = 1; sent_flag = 0;
            qh = qt;                            // un appareil qui revient d'un reset n'a plus ses rapports en attente
        end
    endtask
    task rx;
        integer ones, nb, fin, e;
        reg prev, cur, b;
        reg [7:0] sh;
        real t0;
        begin
            fin = 0; pk_ok = 1'b0; plen = 0;
            while (!fin) begin
                wait (!connected || !is_J);                         // la ligne quitte J (au repos, aucun événement : le banc reste rapide)
                if (!connected) fin = 1;
                else if (is_SE0) begin                              // SE0 : keep-alive (low-speed) ou reset du bus (> 2,5 µs)
                    t0 = $realtime;
                    wait (!is_SE0 || !connected);
                    if ($realtime - t0 > 2500.0) bus_reset; else n_keep = n_keep + 1;
                end else if (is_K) begin                            // K : début de SYNC
                    #(BIT/2);
                    prev = 1'b1; ones = 0; nb = 0; sh = 8'h00; plen = -1; e = 0;
                    while (!is_SE0 && connected) begin
                        cur = is_J;
                        b = (cur == prev); prev = cur;
                        if (ones == 6) begin if (b) e = 1; ones = 0; end   // bit de bourrage
                        else begin
                            ones = b ? ones + 1 : 0;
                            sh = {b, sh[7:1]}; nb = nb + 1;
                            if (nb == 8) begin
                                nb = 0;
                                if (plen < 0) begin if (sh != 8'h80) e = 1; plen = 0; end
                                else if (plen < 80) begin pk[plen] = sh; plen = plen + 1; end
                                else e = 1;
                            end
                        end
                        #(BIT);
                    end
                    if (nb != 0) e = 1;
                    wait (is_J || !connected);                      // fin de l'EOP
                    pk_ok = (e == 0) && (plen > 0) && (pk[0][3:0] == ~pk[0][7:4]);
                    if (!pk_ok) n_bad = n_bad + 1;
                    fin = 1;
                end else #(BIT/8);
            end
        end
    endtask

    // ---- émission d'un paquet tp[0..n-1] ----
    task tx_pkt;
        input integer n;
        integer a, j, ones;
        reg lvl; reg [7:0] by;
        begin
            #(2*BIT);                                               // délai de réponse
            oe = 1'b1; lvl = 1'b1; drv = JV; ones = 0;
            for (a = -1; a < n; a = a + 1) begin
                by = (a < 0) ? 8'h80 : tp[a];
                for (j = 0; j < 8; j = j + 1) begin
                    if (by[j] == 1'b0) begin lvl = ~lvl; ones = 0; end
                    else ones = ones + 1;
                    drv = lvl ? JV : KV;
                    #(BIT);
                    if (ones == 6) begin lvl = ~lvl; ones = 0; drv = lvl ? JV : KV; #(BIT); end
                end
            end
            drv = 2'b00; #(2*BIT);                                  // EOP
            drv = JV; #(BIT);
            oe = 1'b0;
        end
    endtask
    task tx_hs; input [7:0] pid; begin tp[0] = pid; tx_pkt(1); end endtask
    task tx_data;                               // tp[1..n] déjà remplis
        input [7:0] pid; input integer n;
        reg [15:0] c; integer a;
        begin
            tp[0] = pid;
            c = 16'hFFFF;
            for (a = 1; a <= n; a = a + 1) c = crc16b(c, tp[a]);
            c = ~c;
            tp[n+1] = {c[8], c[9], c[10], c[11], c[12], c[13], c[14], c[15]};
            tp[n+2] = {c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7]};
            tx_pkt(n + 3);
        end
    endtask
    function data_ok; input dummy;              // le paquet reçu est un DATA0/DATA1 au CRC juste
        integer a; reg [15:0] c;
        begin
            c = 16'hFFFF;
            for (a = 1; a < plen; a = a + 1) c = crc16b(c, pk[a]);
            data_ok = pk_ok && plen >= 3 && (pk[0] == P_D0 || pk[0] == P_D1) && (c == 16'h800D);
        end
    endfunction

    // ---- une requête SETUP ----
    task handle_setup;
        integer wlen, k, tl;
        reg [15:0] wv, wi;
        begin
            wlen = {st[7], st[6]}; wv = {st[3], st[2]}; wi = {st[5], st[4]};
            if (st[0] == 8'h80 && st[1] == 8'h06 && st[3] == 8'h01) begin              // GET_DESCRIPTOR(device)
                for (k = 0; k < 18; k = k + 1) cin[k] = dev[k];
                cin_len = (wlen < 18) ? wlen : 18; cin_off = 0; cin_req = wlen; ctog = 1; stage = 1;
            end else if (st[0] == 8'h80 && st[1] == 8'h06 && st[3] == 8'h02) begin     // GET_DESCRIPTOR(configuration)
                n_cfg_get = n_cfg_get + 1;
                if (wlen > max_cfg_wlen) max_cfg_wlen = wlen;
                for (k = 0; k < 59; k = k + 1) cin[k] = cfg[k];
                cin_len = (wlen < CFGLEN) ? wlen : CFGLEN; cin_off = 0; cin_req = wlen; ctog = 1; stage = 1;
            end else if (st[0] == 8'h81 && st[1] == 8'h06 && st[3] == 8'h22) begin     // GET_DESCRIPTOR(report) de l'interface
                n_hid_get = n_hid_get + 1;
                for (k = 0; k < 50; k = k + 1) cin[k] = rpt[k];
                cin_len = (wlen < 50) ? wlen : 50; cin_off = 0; cin_req = wlen; ctog = 1; stage = 1;
            end else if (st[0] == 8'h00 && st[1] == 8'h05) begin                       // SET_ADDRESS
                pend_addr = st[2][6:0]; addr_pend = 1; stage = 2;
            end else if (st[0] == 8'h00 && st[1] == 8'h09) begin                       // SET_CONFIGURATION
                configured = 1; tog = 0; sent_flag = 0; stage = 2; cfgval = st[2];
                n_setcfg = n_setcfg + 1; seq_cfg = n_setup;
            end else if (st[0] == 8'h21 && st[1] == 8'h0B) begin                       // SET_PROTOCOL
                protocol = st[2]; proto_idx = wi; n_setproto = n_setproto + 1; seq_proto = n_setup;
                stage = STP ? 4 : 2;
            end else if (st[0] == 8'h21 && st[1] == 8'h0A) begin                       // SET_IDLE
                idle_w = wv; idle_idx = wi; n_setidle = n_setidle + 1; seq_idle = n_setup;
                stage = STI ? 4 : 2;
            end else stage = 4;
        end
    endtask

    // ---- IN sur l'endpoint 0 ----
    task ctrl_in;
        integer n, k;
        begin
            if (stage == 1 || stage == 5) begin
                n = (stage == 5) ? 0 : cin_len - cin_off;
                if (n > MPS0) n = MPS0;
                for (k = 0; k < n; k = k + 1) tp[1+k] = cin[cin_off + k];
                tx_data(ctog ? P_D1 : P_D0, n);
                rx;
                if (pk_ok && plen == 1 && pk[0] == P_ACK) begin
                    cin_off = cin_off + n; ctog = ~ctog;
                    if (n < MPS0) stage = 3;                                           // paquet court : fin
                    else if (cin_off >= cin_len) stage = (cin_len < cin_req) ? 5 : 3;  // multiple exact : paquet vide si l'hôte en voulait plus
                    if (stage == 5 && n == 0) stage = 3;
                end else have_pending = 1'b1;
            end else if (stage == 2) begin
                tx_data(P_D1, 0);                                                      // statut : paquet vide
                rx;
                if (pk_ok && plen == 1 && pk[0] == P_ACK) begin
                    if (addr_pend) begin addr = pend_addr; addr_pend = 0; end
                    stage = 0;
                end else have_pending = 1'b1;
            end else tx_hs(P_STALL);
        end
    endtask

    // ---- IN sur l'endpoint de la souris ----
    task ep_in;
        integer k, len;
        begin
            n_in = n_in + 1;
            if (!configured) tx_hs(P_STALL);
            else if (qh == qt) begin n_nak = n_nak + 1; tx_hs(P_NAK); end              // rien ne bouge : NAK
            else begin
                len = ql[qh];
                for (k = 0; k < len; k = k + 1) tp[1+k] = (k < 8) ? qb[qh*8 + k] : 8'h5A;   // rapports de plus de 8 octets : la suite vaut 5A
                if (sent_flag) n_resend = n_resend + 1;
                sent_flag = 1'b1;
                tx_data(tog ? P_D1 : P_D0, len);
                rx;
                if (pk_ok && plen == 1 && pk[0] == P_ACK) begin
                    if (lose_n > 0) begin lose_n = lose_n - 1; n_lost = n_lost + 1; end    // ACK « perdu » : on renverra le même, même bascule
                    else begin tog = ~tog; qh = (qh + 1) % 2048; sent_flag = 1'b0; n_acked = n_acked + 1; end
                end else have_pending = 1'b1;
            end
        end
    endtask

    // ---- boucle principale ----
    integer tok_addr, tok_ep;
    initial begin
        forever begin
            if (!connected) begin
                bus_reset; n_reset = n_reset - 1;       // débranché : l'appareil perd tout
                wait (connected);
            end
            if (have_pending) have_pending = 1'b0; else rx;
`ifdef SOURIS_DBG
            $display("%0t dev rx ok=%0d plen=%0d pk0=%h pk1=%h pk2=%h", $time, pk_ok, plen, pk[0], pk[1], pk[2]);
`endif
            if (connected && pk_ok && plen == 3 && (pk[0] == P_SETUP || pk[0] == P_IN || pk[0] == P_OUT || pk[0] == P_SOF)) begin
                if (crc5f({pk[2][2:0], pk[1]}) != ~{pk[2][3], pk[2][4], pk[2][5], pk[2][6], pk[2][7]}) n_tok_bad = n_tok_bad + 1;
                else if (pk[0] == P_SOF) begin
                    n_sof = n_sof + 1;
                    if (last_frame >= 0 && {pk[2][2:0], pk[1]} != ((last_frame + 1) % 2048)) n_frame_jump = n_frame_jump + 1;
                    last_frame = {pk[2][2:0], pk[1]};
                end else begin
                    tok_addr = pk[1][6:0];
                    tok_ep   = {pk[2][2:0], pk[1][7]};
                    if (tok_addr == addr) begin
                        if (pk[0] == P_SETUP && tok_ep == 0) begin
                            rx;
`ifdef SOURIS_DBG
                            $display("%0t dev setup data ok=%0d plen=%0d pk0=%h pk1=%h dataok=%0d", $time, pk_ok, plen, pk[0], pk[1], data_ok(0));
`endif
                            if (data_ok(0) && pk[0] == P_D0 && plen == 11) begin
                                for (ii = 0; ii < 8; ii = ii + 1) st[ii] = pk[1+ii];
                                if (n_setup < 64) begin s_typ[n_setup] = st[0]; s_req[n_setup] = st[1]; s_val[n_setup] = {st[3], st[2]}; end
                                n_setup = n_setup + 1;
                                tx_hs(P_ACK);
                                handle_setup;
                            end else if (pk_ok) have_pending = 1'b1;
                        end else if (pk[0] == P_IN && tok_ep == 0) ctrl_in;
                        else if (pk[0] == P_OUT && tok_ep == 0) begin
                            rx;
                            if (data_ok(0)) begin
                                tx_hs(P_ACK);
                                if (stage == 3 || stage == 1 || stage == 5) stage = 0;
                            end else if (pk_ok) have_pending = 1'b1;
                        end
                        else if (pk[0] == P_IN && tok_ep == EPN) ep_in;
                        else if (pk[0] == P_IN && TWOIF && tok_ep == EP2N) begin
                            n_in_ep2 = n_in_ep2 + 1;
                            if (configured) tx_hs(P_NAK); else tx_hs(P_STALL);
                        end
                        else if (pk[0] == P_IN) begin n_in_wrong = n_in_wrong + 1; tx_hs(P_STALL); end
                    end
                end
            end
        end
    end
endmodule


// =============================================================================
//  Câblage : carte CPU (im1r_core, programme souris_sim.asm) + carte E/S (im1es_top, deux ports USB), comme tb_usb5.v
// =============================================================================
module souris_wires #(
    parameter ROM = `SOURIS_HEX,
    parameter ES_PRESENT = 1,
    parameter POLLMS = 2,
    parameter [15:0] MASK = 16'h0399,
    parameter [15:0] SAFE = 16'h0191
) (
    input  wire clk, input wire rst_n, input wire clk27,
    output wire halted, output wire [5:0] es_led_n
);
    localparam real D = 6.0;
    wire       req, we, ad_oe, ack_cpu, rdy_n_cpu;
    wire [7:0] ad_o;
    tri1 [7:0] bus_cpu;
    wire [5:0] leds;
    im1r_core #(.MONITOR_HEX(ROM), .FONT_HEX("font_ref.hex"), .LED_MODE(4),
                .CLK_HZ(25200000), .UART_CPB(219), .USB_MS_TICKS(300), .USB_POLL_MS(POLLMS),
                .REMOTE_MASK(MASK), .REMOTE_SAFE(SAFE)) dut (
        .clk_pix(clk), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(1'b0), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(), .uart_rx(1'b1),
        .sd_sck(), .sd_mosi(), .sd_cs(), .sd_miso(1'b1),
        .usb_dp_i(1'b0), .usb_dm_i(1'b0), .usb_dp_o(), .usb_dm_o(), .usb_oe(),
        .tmds_r(), .tmds_g(), .tmds_b(),
        .bus_req_es(req), .bus_we(we), .bus_ad_o(ad_o), .bus_ad_oe(ad_oe), .bus_ad_i(bus_cpu),
        .bus_ack_es(ack_cpu), .bus_rdy_n_es(rdy_n_cpu), .halted(halted)
    );
    wire [7:0] cpu_drv = ad_oe ? ad_o : 8'hzz;
    assign bus_cpu = cpu_drv;
    // les deux ports USB de la carte E/S : les appareils sont branchés par le banc (module souris_sys)
    wire usb_dp, usb_dm, usb2_dp, usb2_dm;
    generate if (ES_PRESENT) begin : g_es
        wire es_clk, es_rst_n, es_req, es_we, es_ack, es_rdy_n;
        wire [7:0] cpu_drv_at_es, es_drv_at_cpu;
        assign #(D) es_clk = ~clk;
        assign #(D) es_rst_n = rst_n;
        assign #(D) es_req = req;
        assign #(D) es_we = we;
        assign #(D) cpu_drv_at_es = cpu_drv;
        tri1 [7:0] bus_es;
        assign bus_es = cpu_drv_at_es;
        im1es_top #(.USB_MS_TICKS(1200), .USB_POLL_MS(POLLMS)) es (
            .clk27(clk27), .s1(1'b0), .s2(1'b0), .led_n(es_led_n), .ws2812(),
            .bus_clk(es_clk), .bus_rst_n(es_rst_n), .bus_we(es_we), .bus_ad(bus_es),
            .bus_req(es_req), .bus_ack(es_ack), .bus_rdy_n(es_rdy_n),
            .uart_tx(), .uart_rx(1'b1), .usb_dp(usb_dp), .usb_dm(usb_dm), .usb2_dp(usb2_dp), .usb2_dm(usb2_dm)
        );
        wire [7:0] es_drv = es.u_core.ad_oe ? es.u_core.ad_o : 8'hzz;
        assign #(D) es_drv_at_cpu = es_drv;
        assign bus_cpu = es_drv_at_cpu;
        assign #(D) ack_cpu = es_ack;
        assign #(D) rdy_n_cpu = es_rdy_n;
    end else begin : g_none
        assign ack_cpu = 1'b0;                       // pas de carte E/S : personne ne répond, REMOTE_SAFE fournit les lectures
        assign rdy_n_cpu = 1'b1;
        assign es_led_n = 6'h3F;
    end endgenerate
endmodule


// =============================================================================
//  Un banc : scénario SCEN, appareils décrits par les paramètres
// =============================================================================
//  Port 1 / port 2 : PxK = 0 rien, 1 souris (souris_dev), 2 clavier (fake_keyboard) ; PxFS : full-speed ; PxEP : endpoint de la souris ;
//  PxRL : taille des rapports ; PxIF : configuration à 2 interfaces ; PxSTP / PxSTI : STALL à SET_PROTOCOL / SET_IDLE ;
//  PxON = 0 : l'appareil n'est pas branché au départ (le banc le branche) ; PxPR / PxSUB : protocole / sous-classe de l'interface 0 ;
//  PxMPS : paquets de l'endpoint 0.
module souris_sys #(
    parameter [8*28-1:0] NAME = "tb_souris",
    parameter SCEN = 0,
    parameter ES_PRESENT = 1,
    parameter POLLMS = 2,
    parameter P1K = 1, parameter P1FS = 0, parameter P1EP = 1, parameter P1RL = 3, parameter P1IF = 0, parameter P1STP = 0, parameter P1STI = 0,
    parameter P1ON = 1, parameter P1PR = 2, parameter P1SUB = 1, parameter P1MPS = 8,
    parameter P2K = 0, parameter P2FS = 0, parameter P2EP = 1, parameter P2RL = 3, parameter P2IF = 0, parameter P2STP = 0, parameter P2STI = 0,
    parameter P2ON = 1, parameter P2PR = 2, parameter P2SUB = 1, parameter P2MPS = 8,
    parameter [15:0] EXP  = 16'h003D,           // USB_PORTS attendu une fois tout branché
    parameter [15:0] ALT  = 16'h003D,           // 2e résultat acceptable (deux souris : laquelle est gérée ?)
    parameter [15:0] EXPA = 16'h003D,           // USB_PORTS attendu quand seul le 1er appareil branché est prêt (scénarios à branchement différé)
    parameter integer NBULK = 540,              // nombre de rapports (127, -128) du gros test de débordement
    parameter integer WRAPREQ = 1,              // 1 : le gros test doit déborder les deux compteurs
    parameter integer NCLIC = 60,               // nombre de clics de la rafale
    parameter integer TCONF_US = 20000,         // délai maximal avant que USB_PORTS prenne sa valeur finale (µs de simulation)
    parameter integer TLIM_MS = 400             // délai maximal du banc entier (ms de simulation)
) ();
    reg clk = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #18.5185 clk27 = ~clk27;
    wire halted;
    wire [5:0] es_led_n;
    souris_wires #(.ES_PRESENT(ES_PRESENT), .POLLMS(POLLMS)) w (.clk(clk), .rst_n(rst_n), .clk27(clk27), .halted(halted), .es_led_n(es_led_n));

    localparam real B1  = P1FS ? 83.3333 : 666.667;
    localparam real B2  = P2FS ? 83.3333 : 666.667;
    localparam real BK1 = (P1K == 2) ? B1 : 1.0e6;                 // faux clavier inutile : horloge lente pour ne pas ralentir la simulation
    localparam real BK2 = (P2K == 2) ? B2 : 1.0e6;
    souris_dev #(.BIT(B1), .FS(P1FS), .EPN(P1EP), .RLEN(P1RL), .TWOIF(P1IF), .MPS0(P1MPS), .PROTO(P1PR), .SUB(P1SUB), .STP(P1STP), .STI(P1STI))
        m1 (.dp(w.usb_dp), .dm(w.usb_dm));
    souris_dev #(.BIT(B2), .FS(P2FS), .EPN(P2EP), .RLEN(P2RL), .TWOIF(P2IF), .MPS0(P2MPS), .PROTO(P2PR), .SUB(P2SUB), .STP(P2STP), .STI(P2STI))
        m2 (.dp(w.usb2_dp), .dm(w.usb2_dm));
    fake_keyboard #(.BIT(BK1), .FS(P1FS), .KIND(0), .MPS(8)) k1 (.dp(w.usb_dp),  .dm(w.usb_dm));
    fake_keyboard #(.BIT(BK2), .FS(P2FS), .KIND(0), .MPS(8)) k2 (.dp(w.usb2_dp), .dm(w.usb2_dm));
    initial begin
        #1;
        m1.connected = (P1K == 1) && P1ON;  k1.connected = (P1K == 2) && P1ON;
        m2.connected = (P2K == 1) && P2ON;  k2.connected = (P2K == 2) && P2ON;
    end
    initial begin #300 rst_n = 1; end

    // ---- adresses de la RAM (voir souris_sim.asm) ----
    localparam [15:0] A_PORTS = 16'h0F80, A_KST = 16'h0F81, A_EVP = 16'h0F82, A_X = 16'h0F84, A_Y = 16'h0F85,
                      A_R6 = 16'h0F86, A_R7 = 16'h0F87, A_T0 = 16'h0F88, A_REQ = 16'h0F90, A_ACK = 16'h0F91, A_S1 = 16'h0F92,
                      A_S2 = 16'h0F93, A_MODE = 16'h0F94, A_LGP = 16'h0F97, A_C0 = 16'h0F98, A_EV = 16'h0FA0, A_LOG = 16'h0F00;
    function [15:0] ram; input [15:0] a; ram = w.dut.u_ram.mem[a]; endfunction
    function integer nev; input dummy; nev = ram(A_EVP) - A_EV; endfunction

    integer err = 0;
    integer snap_tmo_us = 3000;
    task ebump;                                 // une erreur de plus ; au-dela de 12 le banc s'arrete (inutile d'attendre les autres delais)
        begin
            err = err + 1;
            if (err >= 12) die("trop d'erreurs, arret du banc");
        end
    endtask
    task die;                                   // une attente indispensable a échoué : on arrête tout de suite
        input [8*110-1:0] msg;
        begin
            $display("  ERREUR : %0s", msg);
            $display("ECHEC %0s : %0s (a %0d us)", NAME, msg, $time / 1000);
            $finish;
        end
    endtask
    task chk(input [15:0] got, input [15:0] exp, input [8*110-1:0] what);
        if (got !== exp) begin ebump; $display("  ERREUR %0s : %h, attendu %h", what, got, exp); end
        else $display("  %0s = %h", what, got);
    endtask
    task chkn(input integer got, input integer exp, input [8*110-1:0] what);
        if (got !== exp) begin ebump; $display("  ERREUR %0s : %0d, attendu %0d", what, got, exp); end
        else $display("  %0s = %0d", what, got);
    endtask
    task chkt(input cond, input [8*110-1:0] what);   // condition vraie
        if (!cond) begin ebump; $display("  ERREUR %0s", what); end
        else $display("  %0s : ok", what);
    endtask
    task us(input integer n); begin #(n * 1000); end endtask

    // ---- attendre que USB_PORTS (RAM 0x0F80) vaille a ou b : sinon le banc s'arrête (matériel pas prêt) ----
    task need_ports(input [15:0] a, input [15:0] b, input integer tmax_us);
        integer t;
        begin
            t = 0;
            while (ram(A_PORTS) !== a && ram(A_PORTS) !== b && t < tmax_us) begin #1000; t = t + 1; end
            if (ram(A_PORTS) !== a && ram(A_PORTS) !== b) begin
                $display("  ERREUR : USB_PORTS = %h au bout de %0d us, attendu %h (ou %h)", ram(A_PORTS), tmax_us, a, b);
                die("USB_PORTS n'atteint pas la valeur attendue (materiel pas pret ?)");
            end
            $display("  USB_PORTS = %h apres %0d us", ram(A_PORTS), t);
            #200_000;                                           // laisser les paquets en cours finir
        end
    endtask
    // attendre que RAM[a] vaille v (erreur sans arrêt si ce n'est pas le cas)
    task wait_ram(input [15:0] a, input [15:0] v, input integer tmax_us, input [8*110-1:0] what);
        integer t;
        begin
            t = 0;
            while (ram(a) !== v && t < tmax_us) begin #1000; t = t + 1; end
            if (ram(a) !== v) begin ebump; $display("  ERREUR %0s : %h au bout de %0d us, attendu %h", what, ram(a), tmax_us, v); end
        end
    endtask

    // ---- lecture de SOU_ETAT à la demande du banc : s1 = 1re lecture, s2 = 2e lecture juste après ----
    integer reqn = 0;
    reg [15:0] s1, s2;
    task snap;
        integer t;
        begin
            reqn = reqn + 1;
            w.dut.u_ram.mem[A_REQ] = reqn;
            t = 0;
            while (ram(A_ACK) !== reqn[15:0] && t < snap_tmo_us) begin #1000; t = t + 1; end
            if (ram(A_ACK) !== reqn[15:0]) die("le programme du CPU ne repond plus (lecture de SOU_ETAT)");
            s1 = ram(A_S1); s2 = ram(A_S2);
        end
    endtask
    task snapchk(input [15:0] e1, input [15:0] e2, input [8*110-1:0] what);
        begin
            snap;
            if (s1 !== e1 || s2 !== e2) begin ebump; $display("  ERREUR %0s : SOU_ETAT = %h puis %h, attendu %h puis %h", what, s1, s2, e1, e2); end
            else $display("  %0s : SOU_ETAT = %h puis %h", what, s1, s2);
        end
    endtask

    // ---- pilotage des appareils (p = 1 ou 2) ----
    reg [15:0] ex_x = 16'h0000, ex_y = 16'h0000;     // compteurs attendus
    reg [15:0] ex_z = 16'h0000, ex_rap = 16'h0000;   // SOU_Z et SOU_RAP attendus
    integer    sum_z = 0;
    integer    sum_x = 0, sum_y = 0;                 // sommes sans modulo (pour vérifier que le banc déborde bien)
    task mv;                                         // un rapport normal de la souris : boutons, dx, dy
        input integer p, b, dx, dy;
        begin
            if (p == 1) m1.move(b, dx, dy); else m2.move(b, dx, dy);
            ex_x = ex_x + dx; ex_y = ex_y + dy; sum_x = sum_x + dx; sum_y = sum_y + dy;
            if (p == 1) ex_mol(P1RL, m1.w3); else ex_mol(P2RL, m2.w3);
        end
    endtask
    task ex_mol;                                     // molette attendue après un rapport accepté de len octets dont l'octet 3 vaut b3
        input integer len; input signed [7:0] b3;
        begin
            if (len >= 4) begin ex_z = ex_z + {{8{b3[7]}}, b3}; sum_z = sum_z + b3; end
            ex_rap = {(len >= 4) ? b3 : 8'h00, 4'h0, (len > 15) ? 4'd15 : len[3:0]};
        end
    endtask
    task mz;                                         // un rapport normal sans bouton : dx, dy et dz (octet 3)
        input integer p, dx, dy, dz;
        begin if (p == 1) m1.w3 = dz; else m2.w3 = dz; mv(p, 0, dx, dy); end
    endtask
    task mraw;                                       // un rapport de len octets, IGNORÉ (ne change pas les compteurs attendus)
        input integer p, len; input [7:0] b0, b1, b2, b3, b4, b5, b6, b7;
        begin if (p == 1) m1.q_raw(len, b0, b1, b2, b3, b4, b5, b6, b7); else m2.q_raw(len, b0, b1, b2, b3, b4, b5, b6, b7); end
    endtask
    task lose; input integer p, n; begin if (p == 1) m1.lose_n = n; else m2.lose_n = n; end endtask
    task junk; input integer p; begin
        if (p == 1) begin m1.w3 = 8'h7F; m1.w4 = 8'h81; m1.w5 = 8'hFF; m1.w6 = 8'h55; m1.w7 = 8'hAA; end
        else        begin m2.w3 = 8'h7F; m2.w4 = 8'h81; m2.w5 = 8'hFF; m2.w6 = 8'h55; m2.w7 = 8'hAA; end
    end endtask
    function integer qnp; input integer p; qnp = (p == 1) ? m1.qn(0) : m2.qn(0); endfunction
    task drain;                                      // attendre que la souris p ait livré tous ses rapports (ACKés)
        input integer p, tmax_us;
        integer t;
        begin
            t = 0;
            while (qnp(p) != 0 && t < tmax_us) begin #1000; t = t + 1; end
            if (qnp(p) != 0) begin ebump; $display("  ERREUR : %0d rapport(s) de la souris du port %0d non livres au bout de %0d us", qnp(p), p, tmax_us); end
            #150_000;                                // le temps que le registre soit recopié en RAM
        end
    endtask
    task wait_xy;
        input integer tmax_us;
        integer t;
        begin
            t = 0;
            while ((ram(A_X) !== ex_x || ram(A_Y) !== ex_y || ram(A_R6) !== ex_z || ram(A_R7) !== ex_rap) && t < tmax_us) begin #1000; t = t + 1; end
        end
    endtask
    task chk_xy; input [8*110-1:0] what;
        begin
            wait_xy(3000);
            #400_000;                                // et aucun rapport en trop ne doit arriver ensuite (doublon)
            if (ram(A_X) !== ex_x || ram(A_Y) !== ex_y) begin
                ebump; $display("  ERREUR %0s : SOU_X = %h, SOU_Y = %h, attendu %h, %h", what, ram(A_X), ram(A_Y), ex_x, ex_y);
            end else $display("  %0s : SOU_X = %h, SOU_Y = %h", what, ram(A_X), ram(A_Y));
            chk_zr;
        end
    endtask
    task kq;                                         // un rapport de clavier (8 octets : modificateurs, 0, 6 codes)
        input integer p; input [7:0] m, c0, c1, c2, c3, c4, c5;
        begin if (p == 1) k1.queue_report(m, c0, c1, c2, c3, c4, c5); else k2.queue_report(m, c0, c1, c2, c3, c4, c5); end
    endtask
    task kdrain;
        input integer p;
        integer t;
        begin
            t = 0;
            while (((p == 1) ? (k1.rq_head != k1.rq_tail) : (k2.rq_head != k2.rq_tail)) && t < 20000) begin #1000; t = t + 1; end
            if ((p == 1) ? (k1.rq_head != k1.rq_tail) : (k2.rq_head != k2.rq_tail)) begin ebump; $display("  ERREUR : rapports du clavier du port %0d non livres", p); end
            #300_000;
        end
    endtask
    task plug;                                       // brancher (1) / débrancher (0) l'appareil de type kind (1 souris, 2 clavier) du port p
        input integer p, kind, on;
        begin
            if (kind == 1) ex_rap = 16'h0000;        // contrat : SOU_RAP = 0 sans souris, puis « aucun rapport »
            if (p == 1) begin if (kind == 1) m1.connected = on; else k1.connected = on; end
            else        begin if (kind == 1) m2.connected = on; else k2.connected = on; end
        end
    endtask

    // ---- contrôles sur l'appareil p : ce que l'hôte a fait (énumération du contrat §2) ----
    integer dv_conf, dv_setcfg, dv_setproto, dv_setidle, dv_seqc, dv_seqp, dv_seqi, dv_bad, dv_tokbad, dv_sof, dv_jump, dv_keep, dv_in, dv_nak,
            dv_wrong, dv_lost, dv_resend, dv_acked, dv_setup;
    reg [7:0] dv_cfgval, dv_proto; reg [15:0] dv_idle, dv_pidx, dv_iidx;
    task grab; input integer p;
        begin
            if (p == 1) begin
                dv_conf = m1.configured; dv_setcfg = m1.n_setcfg; dv_setproto = m1.n_setproto; dv_setidle = m1.n_setidle;
                dv_seqc = m1.seq_cfg; dv_seqp = m1.seq_proto; dv_seqi = m1.seq_idle; dv_bad = m1.n_bad; dv_tokbad = m1.n_tok_bad;
                dv_sof = m1.n_sof; dv_jump = m1.n_frame_jump; dv_keep = m1.n_keep; dv_in = m1.n_in; dv_nak = m1.n_nak; dv_wrong = m1.n_in_wrong;
                dv_lost = m1.n_lost; dv_resend = m1.n_resend; dv_acked = m1.n_acked; dv_setup = m1.n_setup;
                dv_cfgval = m1.cfgval; dv_proto = m1.protocol; dv_idle = m1.idle_w; dv_pidx = m1.proto_idx; dv_iidx = m1.idle_idx;
            end else begin
                dv_conf = m2.configured; dv_setcfg = m2.n_setcfg; dv_setproto = m2.n_setproto; dv_setidle = m2.n_setidle;
                dv_seqc = m2.seq_cfg; dv_seqp = m2.seq_proto; dv_seqi = m2.seq_idle; dv_bad = m2.n_bad; dv_tokbad = m2.n_tok_bad;
                dv_sof = m2.n_sof; dv_jump = m2.n_frame_jump; dv_keep = m2.n_keep; dv_in = m2.n_in; dv_nak = m2.n_nak; dv_wrong = m2.n_in_wrong;
                dv_lost = m2.n_lost; dv_resend = m2.n_resend; dv_acked = m2.n_acked; dv_setup = m2.n_setup;
                dv_cfgval = m2.cfgval; dv_proto = m2.protocol; dv_idle = m2.idle_w; dv_pidx = m2.proto_idx; dv_iidx = m2.idle_idx;
            end
        end
    endtask
    task chk_enum;                                   // énumération d'une souris gérée : fs = 1 si full-speed ; stp = 1 si STALL à SET_PROTOCOL
        input integer p, fs, stp;
        begin
            grab(p);
            $display("  -- hote vu par la souris du port %0d --", p);
            chkn(dv_conf, 1, "souris configuree (SET_CONFIGURATION recu)");
            chkn(dv_setcfg, 1, "SET_CONFIGURATION : une seule fois");
            chk({8'h00, dv_cfgval}, 16'h0001, "SET_CONFIGURATION(1)");
            chkt(dv_setproto >= 1, "SET_PROTOCOL recu");
            chk({8'h00, dv_proto}, 16'h0000, "SET_PROTOCOL(boot) : wValue = 0");
            chk(dv_pidx, 16'h0000, "SET_PROTOCOL : interface 0");
            if (!stp) chkt(dv_setidle >= 1, "SET_IDLE recu");
            if (dv_setidle >= 1) begin
                chk(dv_idle, 16'h0000, "SET_IDLE(0) : wValue = 0");
                chk(dv_iidx, 16'h0000, "SET_IDLE : interface 0");
            end
            chkt(dv_seqc >= 0 && dv_seqp > dv_seqc, "ordre : SET_CONFIGURATION avant SET_PROTOCOL");
            if (dv_setidle >= 1) chkt(dv_seqi > dv_seqp, "ordre : SET_PROTOCOL avant SET_IDLE");
            chkn(dv_wrong, 0, "jetons IN sur un autre endpoint que celui du descripteur");
            chkn(dv_bad, 0, "paquets mal formes recus de l'hote");
            chkn(dv_tokbad, 0, "jetons au CRC5 faux recus de l'hote");
            chkt(dv_in >= 5, "la souris est scrutee (jetons IN)");
            if (fs) begin
                chkt(dv_sof >= 5, "full-speed : SOF recus");
                chkn(dv_jump, 0, "full-speed : sauts dans les numeros de trame");
            end else chkt(dv_keep >= 5, "low-speed : keep-alive recus");
        end
    endtask

    // ---- journal des valeurs de USB_PORTS (RAM 0x0F00 ...) : octet de port p ----
    function [7:0] lgb; input integer i, p; reg [15:0] v; begin v = ram(A_LOG + i); lgb = (p == 1) ? v[7:0] : v[15:8]; end endfunction
    function integer lgn; input dummy; lgn = (ram(A_LGP) - A_LOG) & 16'h3F; endfunction
    task show_log; input integer p;
        integer i; 
        begin
            $write("  journal du port %0d (%0d valeurs) :", p, lgn(0));
            for (i = 0; i < lgn(0); i = i + 1) $write(" %h", lgb(i, p));
            $write("\n");
        end
    endtask
    // port p, souris GÉRÉE (fs : vitesse) : transitoire 0x2D/0x2F puis 0x3D/0x3F ; strict = 1 : jamais de retour en arrière (pas de débranchement)
    task chk_log_mouse;
        input integer p, fs, strict;
        integer i, saw_cfg, ready, bad; reg [7:0] b, cfgv, rdyv;
        begin
            cfgv = fs ? 8'h2F : 8'h2D; rdyv = fs ? 8'h3F : 8'h3D;
            show_log(p);
            saw_cfg = 0; ready = 0; bad = 0;
            for (i = 0; i < lgn(0); i = i + 1) begin
                b = lgb(i, p);
                if (b[5] && b !== cfgv && b !== rdyv) begin bad = bad + 1; $display("  ERREUR : octet de port %h : bit [5] sans etre %h (configuration) ni %h (prete)", b, cfgv, rdyv); end
                if (b === cfgv) begin saw_cfg = saw_cfg + 1; if (ready) begin bad = bad + 1; $display("  ERREUR : retour en configuration (%h) apres %h", b, rdyv); end end
                if (b === rdyv) ready = 1;
                if (!b[5]) begin if (ready && strict) begin bad = bad + 1; $display("  ERREUR : la souris prete (%h) disparait (%h) sans debranchement", rdyv, b); end ready = 0; end
            end
            if (bad != 0) ebump;
            chkt(saw_cfg >= 1, "USB_PORTS a montre l'etat de configuration de la souris (0x2D / 0x2F)");
            chkt(lgb(lgn(0) - 1, p) === rdyv || !strict, "derniere valeur du journal = souris prete");
        end
    endtask
    // port p, appareil NON géré (2e souris, HID qui n'est pas une souris) : [5] = 0 et [4] = 0 du début à la fin
    task chk_log_none;
        input integer p;
        integer i, bad; reg [7:0] b;
        begin
            show_log(p);
            bad = 0;
            for (i = 0; i < lgn(0); i = i + 1) begin
                b = lgb(i, p);
                if (b[5] || b[4]) begin bad = bad + 1; $display("  ERREUR : octet de port %h : [5] ou [4] a 1 pour un appareil non gere", b); end
            end
            if (bad != 0) ebump;
            chkt(bad == 0, "appareil non gere : [5] = 0 et [4] = 0 du debut a la fin");
        end
    endtask

    // ---- molette : SOU_Z et SOU_RAP valent ce que les rapports livrés demandent (0 au départ) ----
    task chk_zr;
        begin
            chk(ram(A_R6), ex_z, "SOU_Z (0xF006)");
            chk(ram(A_R7), ex_rap, "SOU_RAP (0xF007)");
        end
    endtask

    // ---- carte des touches attendue ----
    reg [15:0] et [0:7];
    task et_clear; integer i; begin for (i = 0; i < 8; i = i + 1) et[i] = 16'h0000; end endtask
    task et_key; input [7:0] c; reg [15:0] t;
        begin
            if (c >= 8'h04 && c < 8'h70) begin t = et[c[6:4]]; t[c[3:0]] = 1'b1; et[c[6:4]] = t; end    // codes 0 à 3 et >= 0x70 : jamais
        end
    endtask
    task et_set; input [7:0] m, c0, c1, c2, c3, c4, c5;
        begin
            et_clear; et[7] = {8'h00, m};
            et_key(c0); et_key(c1); et_key(c2); et_key(c3); et_key(c4); et_key(c5);
        end
    endtask
    task chk_touches; input [8*100-1:0] what;
        integer t, i, ok;
        begin
            t = 0; ok = 0;
            while (!ok && t < 1500) begin
                ok = 1;
                for (i = 0; i < 8; i = i + 1) if (ram(A_T0 + i) !== et[i]) ok = 0;
                if (!ok) begin #1000; t = t + 1; end
            end
            if (!ok) begin
                ebump;
                $display("  ERREUR TOUCHES (%0s) : lu %h %h %h %h %h %h %h %h", what, ram(A_T0), ram(A_T0+1), ram(A_T0+2), ram(A_T0+3), ram(A_T0+4), ram(A_T0+5), ram(A_T0+6), ram(A_T0+7));
                $display("                              attendu %h %h %h %h %h %h %h %h", et[0], et[1], et[2], et[3], et[4], et[5], et[6], et[7]);
            end else $display("  TOUCHES (%0s) : %h %h %h %h %h %h %h %h", what, et[0], et[1], et[2], et[3], et[4], et[5], et[6], et[7]);
        end
    endtask
    // événements clavier : ev_pos = rang du prochain à vérifier
    integer ev_pos = 0;
    task exp_ev; input [15:0] v; input [8*100-1:0] what;
        integer t;
        begin
            t = 0;
            while (nev(0) <= ev_pos && t < 3000) begin #1000; t = t + 1; end
            if (nev(0) <= ev_pos) begin ebump; $display("  ERREUR evenement %0s : aucun evenement (attendu %h)", what, v); end
            else chk(ram(A_EV + ev_pos), v, what);
            ev_pos = ev_pos + 1;
        end
    endtask
    task ev_none; input [8*100-1:0] what;               // aucun événement de plus
        begin #500_000; chkn(nev(0), ev_pos, what); end
    endtask
    task ev_skip; begin #500_000; ev_pos = nev(0); end endtask

    // ---- fin du banc ----
    task fin;
        begin
            $display("  duree simulee : %0d us", $time / 1000);
            if (err == 0) $display("OK %0s", NAME);
            else          $display("ECHEC %0s : %0d erreur(s)", NAME, err);
            $finish;
        end
    endtask
    initial begin #(TLIM_MS * 1000000.0); $display("ECHEC %0s : delai depasse (%0d ms simules)", NAME, TLIM_MS); $finish; end

    // ---- variables des scénarios ----
    localparam MP = (P1K == 1) ? 1 : 2;              // port de la souris (scénarios à une souris)
    localparam MFS = (MP == 1) ? P1FS : P2FS;
    localparam MSTP = (MP == 1) ? P1STP : P2STP;
    localparam [15:0] RLM = (MP == 1) ? P1RL : P2RL; // taille de ses rapports normaux
    localparam KP = (P1K == 2) ? 1 : 2;              // port du clavier
    integer i, j, base_ev, nak0, c_l, c_r, c_m, rnd;
    reg [31:0] lfsr;
    reg [15:0] r16;

    initial begin : scenario
        wait (rst_n);
        case (SCEN)
        // ---------------------------------------------------------------- 0 : une souris seule
        0: begin
            need_ports(EXP, EXP, TCONF_US);
            chk_log_mouse(MP, MFS, 1);
            chk(ram(A_KST), 16'h0000, "KBD_STATUS (une souris seule ne dit pas clavier pret)");
            chkn(nev(0), 0, "evenements clavier");
            chk(ram(A_X), 16'h0000, "SOU_X au depart");
            chk(ram(A_Y), 16'h0000, "SOU_Y au depart");
            chk_zr;
            for (i = 0; i < 8; i = i + 1) chk(ram(A_T0 + i), 16'h0000, "TOUCHES (sans clavier)");
            snapchk(16'h0100, 16'h0100, "souris prete, rien d'enfonce");
            us(1500);
            chk_enum(MP, MFS, MSTP);
            junk(MP);
            mv(MP, 0, 5, -3);            drain(MP, 20000); chk_xy("deplacement (+5, -3)");
            mv(MP, 0, -128, 127);        drain(MP, 20000); chk_xy("deplacement (-128, +127)");
            mv(MP, 0, 0, 0);             drain(MP, 20000); chk_xy("deplacement (0, 0)");
            mv(MP, 0, 127, -128);        drain(MP, 20000); chk_xy("deplacement (+127, -128)");
            mv(MP, 0, -1, -1);           drain(MP, 20000); chk_xy("deplacement (-1, -1)");
            chk(ram(A_X), 16'h0000 + (5 - 128 + 127 - 1), "SOU_X = somme des dx");
            chk(ram(A_Y), 16'h0000 + (-3 + 127 - 128 - 1), "SOU_Y = somme des dy");
            snapchk(16'h0100, 16'h0100, "apres les deplacements (aucun bouton)");
            chk(ram(A_KST), 16'h0000, "KBD_STATUS apres les mouvements");
            chkn(nev(0), 0, "evenements clavier apres les mouvements");
            chk_zr;
            chk_enum(MP, MFS, MSTP);
            fin;
        end
        // ---------------------------------------------------------------- 1 : déplacements
        1: begin
            need_ports(EXP, EXP, TCONF_US);
            junk(MP);
            // valeurs signées une par une
            mv(MP, 0, -128, 127);  drain(MP, 20000); chk_xy("(-128, +127)");
            mv(MP, 0, -1, -1);     drain(MP, 20000); chk_xy("(-1, -1)");
            mv(MP, 0, 0, 0);       drain(MP, 20000); chk_xy("(0, 0)");
            mv(MP, 0, 127, -128);  drain(MP, 20000); chk_xy("(+127, -128)");
            mv(MP, 0, 1, 0);       drain(MP, 20000); chk_xy("(+1, 0)");
            mv(MP, 0, 0, 1);       drain(MP, 20000); chk_xy("(0, +1)");
            mv(MP, 0, -128, -128); drain(MP, 20000); chk_xy("(-128, -128)");
            mv(MP, 0, 127, 127);   drain(MP, 20000); chk_xy("(+127, +127)");
            // gros test : le CPU ne lit PLUS X ni Y pendant ce temps (mode rafale : il ne lit que SOU_ETAT), puis lit une seule fois
            w.dut.u_ram.mem[A_MODE] = 1;
            us(200);
            for (i = 0; i < NBULK; i = i + 1) mz(MP, 127, -128, -128);
            lfsr = 32'hACE1_2468;
            for (i = 0; i < 110; i = i + 1) begin
                lfsr = {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
                mz(MP, lfsr[7:0] - ((lfsr[7:0] > 127) ? 256 : 0), lfsr[15:8] - ((lfsr[15:8] > 127) ? 256 : 0), lfsr[23:16]);
            end
            drain(MP, 400000);
            w.dut.u_ram.mem[A_MODE] = 0;                   // retour au mode normal : une seule lecture de SOU_X / SOU_Y
            $display("  sommes sans modulo apres %0d rapports : X = %0d, Y = %0d", NBULK + 118, sum_x, sum_y);
            if (WRAPREQ) begin
                chkt(sum_x > 65535, "le banc fait deborder SOU_X vers le haut (somme > 65535)");
                chkt(sum_y < -65536, "le banc fait deborder SOU_Y vers le bas (somme < -65536)");
                chkt(sum_z < -65536, "le banc fait deborder SOU_Z vers le bas (somme < -65536)");
            end
            chk_xy("somme exacte modulo 65536 apres tous les rapports");
            chkn(ram(A_C0) + ram(A_C0 + 1) + ram(A_C0 + 2), 0, "appuis vus pendant le gros test (aucun bouton)");
            snapchk(16'h0100, 16'h0100, "SOU_ETAT apres le gros test");
            chk(ram(A_KST), 16'h0000, "KBD_STATUS");
            chkn(nev(0), 0, "evenements clavier");
            fin;
        end
        // ---------------------------------------------------------------- 2 : boutons
        2: begin
            need_ports(EXP, EXP, TCONF_US);
            snapchk(16'h0100, 16'h0100, "depart");
            // bouton gauche enfoncé et TENU : un seul appui
            mv(MP, 1, 0, 0);  drain(MP, 20000);
            snapchk(16'h0111, 16'h0101, "gauche enfonce : appui puis plus rien (0x0111 puis 0x0101)");
            mv(MP, 1, 3, 4);  mv(MP, 1, -2, 1);  mv(MP, 1, 1, 1);  drain(MP, 20000);
            snapchk(16'h0101, 16'h0101, "gauche tenu, la souris bouge : aucun nouvel appui");
            chk_xy("deplacements bouton tenu");
            mv(MP, 0, 0, 0);  drain(MP, 20000);
            snapchk(16'h0100, 16'h0100, "gauche relache : plus rien (le relachement n'est pas un appui)");
            // clic court entre deux lectures : appui puis relâchement sans lecture entre les deux
            mv(MP, 4, 0, 0);  mv(MP, 0, 0, 0);  drain(MP, 20000);
            us(3000);                                       // le CPU lit SOU_X et SOU_Y des milliers de fois : cela ne doit RIEN changer
            snapchk(16'h0140, 16'h0100, "clic court du milieu entre deux lectures : appui conserve (0x0140)");
            // droit puis gauche, relâchés : OU des appuis
            mv(MP, 2, 0, 0);  mv(MP, 0, 0, 0);  mv(MP, 1, 0, 0);  mv(MP, 0, 0, 0);  drain(MP, 20000);
            snapchk(16'h0130, 16'h0100, "clics droit puis gauche : appuis 0x0130");
            // deux boutons dans le même rapport, puis on en relâche un, puis on le renfonce
            mv(MP, 3, 0, 0);  drain(MP, 20000);
            snapchk(16'h0133, 16'h0103, "gauche + droit ensemble : 0x0133 puis 0x0103");
            mv(MP, 2, 0, 0);  drain(MP, 20000);
            snapchk(16'h0102, 16'h0102, "gauche relache, droit tenu : aucun appui");
            mv(MP, 3, 0, 0);  drain(MP, 20000);
            snapchk(16'h0113, 16'h0103, "gauche renfonce, droit tenu : appui gauche seul (0x0113 puis 0x0103)");
            mv(MP, 7, 0, 0);  drain(MP, 20000);
            snapchk(16'h0147, 16'h0107, "milieu s'ajoute : appui milieu seul, trois boutons enfonces (0x0147)");
            mv(MP, 0, 0, 0);  drain(MP, 20000);
            snapchk(16'h0100, 16'h0100, "tout relache");
            // octet de boutons avec des bits au-dela de [2:0] : ignores ; les autres bits de SOU_ETAT restent a 0
            mv(MP, 8'hF8, 0, 0);  drain(MP, 20000);
            snapchk(16'h0100, 16'h0100, "bits 3 a 7 du rapport seuls : ignores");
            mv(MP, 8'hFD, 0, 0);  drain(MP, 20000);
            snapchk(16'h0155, 16'h0105, "octet 0xFD : seuls les bits [2:0] comptent (gauche + milieu)");
            mv(MP, 0, 0, 0);  drain(MP, 20000);
            snapchk(16'h0100, 16'h0100, "relache");
            chk_xy("SOU_X / SOU_Y apres toutes ces lectures de SOU_ETAT");
            chk_zr;
            // rafale : le CPU lit SOU_ETAT en boucle serree, chaque appui doit etre vu UNE fois, ni perdu ni double
            w.dut.u_ram.mem[A_C0] = 0; w.dut.u_ram.mem[A_C0 + 1] = 0; w.dut.u_ram.mem[A_C0 + 2] = 0;
            w.dut.u_ram.mem[A_MODE] = 1;
            us(100);
            c_l = 0; c_r = 0; c_m = 0;
            for (i = 0; i < NCLIC; i = i + 1) begin
                j = i % 3;
                mv(MP, 1 << j, 0, 0);  drain(MP, 20000);
                #((i * 173) % 1000);                         // phase variable par rapport aux lectures du CPU
                us(5 + (i * 37) % 60);
                mv(MP, 0, 0, 0);  drain(MP, 20000);
                us(3 + (i * 53) % 40);
                if (j == 0) c_l = c_l + 1; else if (j == 1) c_r = c_r + 1; else c_m = c_m + 1;
            end
            // un bouton tenu pendant que la souris bouge : un seul appui de plus
            mv(MP, 1, 0, 0);  for (i = 0; i < 20; i = i + 1) mv(MP, 1, 1, -1);  drain(MP, 20000);
            us(200);
            mv(MP, 0, 0, 0);  drain(MP, 20000);
            c_l = c_l + 1;
            us(300);
            w.dut.u_ram.mem[A_MODE] = 0;
            us(200);
            chkn(ram(A_C0),     c_l, "rafale : appuis du bouton gauche vus par le CPU");
            chkn(ram(A_C0 + 1), c_r, "rafale : appuis du bouton droit vus par le CPU");
            chkn(ram(A_C0 + 2), c_m, "rafale : appuis du bouton milieu vus par le CPU");
            chk_xy("SOU_X / SOU_Y apres la rafale");
            snapchk(16'h0100, 16'h0100, "apres la rafale");
            chk(ram(A_KST), 16'h0000, "KBD_STATUS");
            chkn(nev(0), 0, "evenements clavier");
            fin;
        end
        // ---------------------------------------------------------------- 3 : doublons, NAK, rapports courts
        3: begin
            need_ports(EXP, EXP, TCONF_US);
            junk(MP);
            // un ACK perdu : le même rapport (même bascule) revient, il ne compte qu'une fois
            lose(MP, 1);  mv(MP, 0, 10, 20);  drain(MP, 20000);
            grab(MP);
            chkn(dv_lost, 1, "ACK perdus par la souris");
            chkt(dv_resend >= 1, "le meme rapport a ete renvoye (doublon vu par l'hote)");
            chk_xy("doublon apres ACK perdu : compte une seule fois (+10, +20)");
            // plusieurs ACK perdus de suite sur le même rapport
            lose(MP, 3);  mv(MP, 0, 1, 1);  drain(MP, 20000);
            chk_xy("3 ACK perdus de suite : compte une seule fois (+1, +1)");
            // rapports suivis, avec 0, 1 ou 2 ACK perdus chacun
            for (i = 0; i < 24; i = i + 1) begin
                lose(MP, i % 3);
                mv(MP, 0, 3 * i - 30, 40 - 5 * i);
                drain(MP, 20000);
            end
            chk_xy("24 rapports avec des ACK perdus : somme exacte");
            grab(MP);
            chkt(dv_lost >= 24, "au moins 24 ACK perdus en tout");
            // un bouton avec ACK perdu : un seul appui
            lose(MP, 2);  mv(MP, 1, 0, 0);  drain(MP, 20000);
            snapchk(16'h0111, 16'h0101, "appui avec 2 ACK perdus : un seul appui");
            mv(MP, 0, 0, 0);  drain(MP, 20000);
            snapchk(16'h0100, 16'h0100, "relache");
            // NAK : rien ne bouge, longtemps
            grab(MP); nak0 = dv_nak;
            us(2000);
            grab(MP);
            chkt(dv_nak > nak0 + 5, "la souris a repondu NAK pendant 2 ms (rien ne bouge)");
            chk_xy("SOU_X / SOU_Y inchanges apres les NAK");
            snapchk(16'h0100, 16'h0100, "SOU_ETAT apres les NAK");
            // rapports de moins de 3 octets : ignorés (y compris leurs boutons)
            mraw(MP, 2, 8'h07, 8'h37, 0, 0, 0, 0, 0, 0);       // boutons 7, dx = 55 : 2 octets
            mraw(MP, 1, 8'h07, 0, 0, 0, 0, 0, 0, 0);           // 1 octet
            mraw(MP, 0, 0, 0, 0, 0, 0, 0, 0, 0);               // paquet vide
            mraw(MP, 2, 8'h01, 8'hF0, 0, 0, 0, 0, 0, 0);
            mv(MP, 0, 1, 2);                                   // et un vrai rapport derriere : les bascules sont restees justes
            drain(MP, 20000);
            chk_xy("rapports de 2, 1 et 0 octet ignores ; le suivant compte (+1, +2)");
            snapchk(16'h0100, 16'h0100, "boutons des rapports courts ignores");
            // rapport plus long que le rapport normal : octets de rang >= 4 ignorés, l'octet 3 (FF) compte -1 sur la molette
            mraw(MP, 8, 8'h00, 8'h02, 8'h03, 8'hFF, 8'h80, 8'h7F, 8'h01, 8'hAA);
            ex_x = ex_x + 2; ex_y = ex_y + 3; ex_mol(8, 8'hFF);
            drain(MP, 20000);
            chk_xy("rapport de 8 octets : seuls les 4 premiers comptent (+2, +3, molette -1)");
            snapchk(16'h0100, 16'h0100, "boutons apres le rapport de 8 octets");
            chk(ram(A_KST), 16'h0000, "KBD_STATUS");
            chkn(nev(0), 0, "evenements clavier");
            chk_zr;
            chk_enum(MP, MFS, MSTP);
            fin;
        end
        // ---------------------------------------------------------------- 4 : souris + clavier ensemble (ordre de branchement, ports)
        4: begin
            // les deux branches : soit les deux appareils sont branchés au départ, soit le 2e est branché une fois le 1er prêt
            if (P1ON && P2ON) begin
                need_ports(EXP, EXP, TCONF_US);
            end else begin
                need_ports(EXPA, EXPA, TCONF_US);
                if ((P1K == 1 && P1ON) || (P2K == 1 && P2ON)) begin                 // la souris est seule d'abord
                    chk(ram(A_KST), 16'h0000, "KBD_STATUS : souris seule, pas de clavier");
                    chk_log_mouse(MP, MFS, 1);
                    junk(MP);
                    mv(MP, 1, 4, 5);  drain(MP, 20000);
                    chk_xy("souris seule : (+4, +5)");
                    snapchk(16'h0111, 16'h0101, "souris seule : appui gauche");
                    mv(MP, 0, 0, 0);  drain(MP, 20000);
                    plug(KP, 2, 1);                                                    // on branche le clavier
                end else begin                                                         // le clavier est seul d'abord
                    chkn(ram(A_KST) & 2, 2, "KBD_STATUS[1] : clavier pret");
                    kq(KP, 8'h00, 8'h1E, 0, 0, 0, 0, 0);  kdrain(KP);
                    exp_ev(16'h001E, "evenement de la touche 1 (clavier seul)");
                    kq(KP, 8'h00, 0, 0, 0, 0, 0, 0);  kdrain(KP);
                    plug(MP, 1, 1);                                                    // on branche la souris
                end
                need_ports(EXP, EXP, TCONF_US);
            end
            chk_log_mouse(MP, MFS, 1);
            chk(ram(A_KST) & 16'h0007, 16'h0002, "KBD_STATUS : clavier pret, rien en attente");
            junk(MP);
            snapchk(16'h0100, 16'h0100, "souris prete, aucun bouton");
            chk_xy("compteurs de la souris intacts apres le 2e branchement");
            // en même temps : touche enfoncée, souris qui bouge, bouton, 2e touche avec Maj
            et_clear;
            kq(KP, 8'h00, 8'h04, 0, 0, 0, 0, 0);
            mv(MP, 0, 10, -10);  mv(MP, 1, -3, 7);
            kdrain(KP);  drain(MP, 20000);
            et_set(8'h00, 8'h04, 0, 0, 0, 0, 0);  chk_touches("touche a + souris qui bouge");
            exp_ev(16'h0004, "evenement de la touche a");
            chk_xy("souris pendant la frappe");
            snapchk(16'h0111, 16'h0101, "bouton gauche pendant la frappe");
            kq(KP, 8'h02, 8'h04, 8'h05, 0, 0, 0, 0);
            mv(MP, 0, 100, 100);  mv(MP, 0, -50, 0);
            kdrain(KP);  drain(MP, 20000);
            et_set(8'h02, 8'h04, 8'h05, 0, 0, 0, 0);  chk_touches("a + b avec Maj, souris relachee");
            exp_ev(16'h0205, "evenement de la touche b avec Maj");
            chk_xy("souris apres la 2e touche");
            snapchk(16'h0100, 16'h0100, "bouton relache");
            kq(KP, 8'h00, 0, 0, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'h00, 0, 0, 0, 0, 0, 0);  chk_touches("touches relachees");
            ev_none("aucun autre evenement clavier (la souris n'en fait pas)");
            chk(ram(A_KST) & 16'h0007, 16'h0002, "KBD_STATUS a la fin");
            chk_zr;
            chk_enum(MP, MFS, MSTP);
            fin;
        end
        // ---------------------------------------------------------------- 5 : débranchement / rebranchement
        5: begin
            need_ports(EXP, EXP, TCONF_US);                              // souris LS port 1 + clavier FS port 2 : 173D
            chk_log_mouse(1, P1FS, 1);
            junk(1);
            mv(1, 1, 7, 9);  drain(1, 20000);
            kq(2, 8'h02, 8'h04, 0, 0, 0, 0, 0);  kdrain(2);
            et_set(8'h02, 8'h04, 0, 0, 0, 0, 0);  chk_touches("touche a + Maj tenues");
            chk_xy("(+7, +9) avec le bouton gauche enfonce");
            // une touche et un appui non lus, puis débranchement de la souris
            mv(1, 0, 0, 0);  mv(1, 2, 0, 0);  drain(1, 20000);           // appui droit, tenu, jamais lu
            plug(1, 1, 0);
            need_ports(16'h1700, 16'h1700, TCONF_US);                    // port 1 vide (00), clavier du port 2 pret (17)
            snapchk(16'h0000, 16'h0000, "souris debranchee : SOU_ETAT = 0 (boutons et appuis effaces)");
            chk_xy("souris debranchee : SOU_X et SOU_Y gardent leur valeur");
            chk_touches("le clavier n'est pas touche par le debranchement de la souris");
            chk(ram(A_KST) & 2, 16'h0002, "KBD_STATUS[1] : le clavier est toujours pret");
            // rebranchement : rien ne revient (ni bouton, ni vieil appui)
            plug(1, 1, 1);
            need_ports(EXP, EXP, TCONF_US);
            snapchk(16'h0100, 16'h0100, "souris rebranchee : prete, aucun vieil appui ne revient");
            chk_xy("souris rebranchee : SOU_X et SOU_Y poursuivent (aucun reset)");
            mv(1, 0, 1, 1);  drain(1, 20000);
            chk_xy("souris rebranchee : (+1, +1) s'ajoute");
            mv(1, 1, 0, 0);  drain(1, 20000);
            snapchk(16'h0111, 16'h0101, "souris rebranchee : appui gauche vu");
            // débranchement du clavier : TOUCHES = 0, KBD_STATUS[1] = 0, la souris continue
            plug(2, 2, 0);
            need_ports(16'h003D, 16'h003D, TCONF_US);
            et_clear;  chk_touches("clavier debranche : TOUCHES = 0 (modificateurs compris)");
            chk(ram(A_KST) & 16'h0002, 16'h0000, "KBD_STATUS[1] : plus de clavier");
            mv(1, 0, 2, 2);  drain(1, 20000);
            chk_xy("la souris continue sans clavier");
            plug(2, 2, 1);
            need_ports(EXP, EXP, TCONF_US);
            et_clear;  chk_touches("clavier rebranche : toujours rien d'enfonce");
            chk(ram(A_KST) & 2, 16'h0002, "KBD_STATUS[1] : clavier de nouveau pret");
            base_ev = nev(0);
            kq(2, 8'h01, 8'h07, 0, 0, 0, 0, 0);  kdrain(2);
            et_set(8'h01, 8'h07, 0, 0, 0, 0, 0);  chk_touches("touche d apres le rebranchement");
            ev_skip;
            chkn(nev(0), base_ev + 1, "un seul evenement pour la touche d");
            chk(ram(A_EV + base_ev), 16'h0107, "evenement de la touche d (Ctrl)");
            chk_log_mouse(1, P1FS, 0);
            chk_zr;
            fin;
        end
        // ---------------------------------------------------------------- 6 : TOUCHES (clavier seul)
        6: begin
            need_ports(EXP, EXP, TCONF_US);
            chkn(ram(A_KST) & 2, 2, "KBD_STATUS[1] : clavier pret");
            et_clear;  chk_touches("clavier pret, rien d'enfonce");
            chk_zr;
            snapchk(16'h0000, 16'h0000, "sans souris : SOU_ETAT = 0");
            chk(ram(A_X), 16'h0000, "SOU_X sans souris");
            chk(ram(A_Y), 16'h0000, "SOU_Y sans souris");
            // une touche, puis deux de plus : un événement par nouvelle touche
            kq(KP, 8'h00, 8'h04, 0, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'h00, 8'h04, 0, 0, 0, 0, 0);  chk_touches("a");
            exp_ev(16'h0004, "evenement a");
            kq(KP, 8'h00, 8'h04, 8'h1D, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'h00, 8'h04, 8'h1D, 0, 0, 0, 0);  chk_touches("a + z (bit 13 du mot 0xF009)");
            exp_ev(16'h001D, "evenement z");
            kq(KP, 8'h00, 8'h04, 8'h1D, 8'h2C, 0, 0, 0);  kdrain(KP);
            et_set(8'h00, 8'h04, 8'h1D, 8'h2C, 0, 0, 0);  chk_touches("a + z + espace (0xF00A bit 12)");
            exp_ev(16'h002C, "evenement espace");
            chk(ram(A_T0), 16'h0010, "0xF008 = 0x0010");
            chk(ram(A_T0 + 1), 16'h2000, "0xF009 = 0x2000");
            chk(ram(A_T0 + 2), 16'h1000, "0xF00A = 0x1000");
            // relâchement d'une touche : le bit tombe, pas d'événement
            kq(KP, 8'h00, 8'h1D, 8'h2C, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'h00, 8'h1D, 8'h2C, 0, 0, 0, 0);  chk_touches("a relachee");
            ev_none("relachement : aucun evenement");
            kq(KP, 8'h00, 0, 0, 0, 0, 0, 0);  kdrain(KP);
            et_clear;  chk_touches("tout relache");
            ev_none("tout relache : aucun evenement");
            // les 6 touches du rapport, aux quatre coins de la carte
            kq(KP, 8'h00, 8'h04, 8'h0F, 8'h10, 8'h4F, 8'h6F, 8'h6E);  kdrain(KP);
            et_set(8'h00, 8'h04, 8'h0F, 8'h10, 8'h4F, 8'h6F, 8'h6E);  chk_touches("6 touches : 04 0F 10 4F 6F 6E");
            ev_skip;
            kq(KP, 8'h00, 0, 0, 0, 0, 0, 0);  kdrain(KP);
            // modificateurs seuls, puis avec une touche
            kq(KP, 8'h05, 0, 0, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'h05, 0, 0, 0, 0, 0, 0);  chk_touches("modificateurs 0x05 seuls : 0xF00F = 0x0005");
            kq(KP, 8'hFF, 8'h04, 0, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'hFF, 8'h04, 0, 0, 0, 0, 0);  chk_touches("les 8 modificateurs + a : 0xF00F = 0x00FF, bits [15:8] a 0");
            chk(ram(A_T0 + 7), 16'h00FF, "0xF00F");
            ev_skip;
            // codes >= 0x70 : ignorés (ils ne touchent ni 0xF00F ni les autres mots)
            kq(KP, 8'h21, 8'h70, 8'h71, 8'h7E, 8'h7F, 8'h72, 0);  kdrain(KP);
            et_set(8'h21, 8'h70, 8'h71, 8'h7E, 8'h7F, 8'h72, 0);  chk_touches("codes 0x70 a 0x7F ignores : seul 0xF00F = modificateurs");
            chk(ram(A_T0 + 7), 16'h0021, "0xF00F = modificateurs seuls");
            ev_skip;
            // codes 0 à 3 : jamais de bit à 1
            kq(KP, 8'h00, 8'h02, 8'h03, 8'h00, 8'h00, 8'h00, 8'h00);  kdrain(KP);
            et_clear;  chk_touches("codes 2 et 3 : aucun bit a 1");
            ev_skip;
            kq(KP, 8'h00, 8'h03, 8'h02, 8'h2C, 8'h00, 8'h70, 8'h00);  kdrain(KP);
            et_set(8'h00, 8'h2C, 0, 0, 0, 0, 0);  chk_touches("codes 3 2 espace 0 0x70 : seul l'espace");
            ev_skip;
            // trop de touches (code 1 partout) : AUCUN des huit mots ne change, modificateurs compris
            kq(KP, 8'h11, 8'h04, 8'h05, 8'h1D, 8'h2C, 8'h4F, 8'h6F);  kdrain(KP);
            et_set(8'h11, 8'h04, 8'h05, 8'h1D, 8'h2C, 8'h4F, 8'h6F);  chk_touches("avant le rapport trop de touches");
            ev_skip;
            kq(KP, 8'h22, 8'h01, 8'h01, 8'h01, 8'h01, 8'h01, 8'h01);  kdrain(KP);
            chk_touches("apres trop de touches (modificateurs 0x22 du rapport) : les huit mots inchanges, 0xF00F compris");
            kq(KP, 8'h11, 8'h01, 8'h01, 8'h01, 8'h01, 8'h01, 8'h01);  kdrain(KP);
            chk_touches("apres un 2e trop de touches (memes modificateurs)");
            // et ça repart normalement derrière
            kq(KP, 8'h00, 8'h06, 0, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'h00, 8'h06, 0, 0, 0, 0, 0);  chk_touches("rapport normal apres trop de touches");
            ev_skip;
            // un rapport normal qui suit : l'événement d'une nouvelle touche est inchangé
            kq(KP, 8'h02, 8'h06, 8'h28, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'h02, 8'h06, 8'h28, 0, 0, 0, 0);  chk_touches("06 + entree avec Maj");
            exp_ev(16'h0228, "evenement entree avec Maj");
            // débranchement : tout à 0, rebranchement : toujours 0 jusqu'à un rapport
            plug(KP, 2, 0);
            need_ports(16'h0000, 16'h0000, TCONF_US);
            et_clear;  chk_touches("clavier debranche : TOUCHES = 0");
            chk(ram(A_KST) & 2, 16'h0000, "KBD_STATUS[1] = 0");
            plug(KP, 2, 1);
            need_ports(EXP, EXP, TCONF_US);
            et_clear;  chk_touches("clavier rebranche : TOUCHES = 0 tant qu'aucun rapport n'est arrive");
            kq(KP, 8'h01, 8'h07, 0, 0, 0, 0, 0);  kdrain(KP);
            et_set(8'h01, 8'h07, 0, 0, 0, 0, 0);  chk_touches("touche d + Ctrl apres le rebranchement");
            chk_zr;
            fin;
        end
        // ---------------------------------------------------------------- 7 : reset du bus
        7: begin
            need_ports(EXP, EXP, TCONF_US);                              // souris LS port 1 + clavier FS port 2
            junk(1);
            mv(1, 1, 7, 9);  drain(1, 20000);
            kq(2, 8'h02, 8'h04, 8'h1D, 0, 0, 0, 0);  kdrain(2);
            et_set(8'h02, 8'h04, 8'h1D, 0, 0, 0, 0);  chk_touches("avant le reset : touches enfoncees");
            chk_xy("avant le reset : SOU_X, SOU_Y non nuls");
            chkt(ram(A_X) !== 16'h0000 && ram(A_T0) !== 16'h0000, "l'etat de depart est bien non nul");
            // reset de tout le système (carte CPU et carte E/S)
            chkt(ram(A_R6) !== 16'h0000 && ram(A_R7) !== 16'h0000, "molette : SOU_Z et SOU_RAP non nuls avant le reset");
            ex_z = 16'h0000; ex_rap = 16'h0000;
            for (i = 0; i < 16; i = i + 1) w.dut.u_ram.mem[A_PORTS + i] = 16'hDEAD;
            w.dut.u_ram.mem[A_REQ] = 0;  w.dut.u_ram.mem[A_ACK] = 0;
            rst_n = 0;  #5000;  rst_n = 1;
            reqn = 0;
            wait_ram(A_T0 + 7, 16'h0000, 3000, "le programme du CPU recopie TOUCHES apres le reset");
            wait_ram(A_X, 16'h0000, 100, "SOU_X apres le reset");
            chk(ram(A_X), 16'h0000, "apres le reset : SOU_X = 0");
            chk(ram(A_Y), 16'h0000, "apres le reset : SOU_Y = 0");
            for (i = 0; i < 8; i = i + 1) chk(ram(A_T0 + i), 16'h0000, "apres le reset : TOUCHES = 0");
            chk_zr;
            snap;
            chkt((s1 & 16'hFEFF) === 16'h0000 && (s2 & 16'hFEFF) === 16'h0000, "apres le reset : SOU_ETAT sans bouton ni appui");
            ex_x = 16'h0000; ex_y = 16'h0000;
            // tout recommence : énumération, puis les compteurs repartent de 0
            need_ports(EXP, EXP, TCONF_US);
            chk_log_mouse(1, P1FS, 1);
            chk_xy("souris re-enumeree : compteurs a 0");
            snapchk(16'h0100, 16'h0100, "souris re-enumeree : prete, aucun bouton");
            et_clear;  chk_touches("clavier re-enumere : rien d'enfonce");
            mv(1, 0, 3, 4);  drain(1, 20000);
            chk_xy("apres le reset : (+3, +4) ajoute a 0");
            kq(2, 8'h00, 8'h05, 0, 0, 0, 0, 0);  kdrain(2);
            et_set(8'h00, 8'h05, 0, 0, 0, 0, 0);  chk_touches("apres le reset : seule la touche b");
            fin;
        end
        // ---------------------------------------------------------------- 8 : sans carte E/S
        8: begin
            #1_000_000;
            snap_tmo_us = 30000;
            wait_ram(A_T0 + 7, 16'h0000, 30000, "le programme va au bout d'un tour sans carte E/S");
            snap;
            chk(s1, 16'h0000, "SOU_ETAT sans carte E/S (1re lecture)");
            chk(s2, 16'h0000, "SOU_ETAT sans carte E/S (2e lecture)");
            chk(ram(A_PORTS), 16'h0000, "USB_PORTS sans carte E/S");
            chk(ram(A_KST), 16'h0000, "KBD_STATUS sans carte E/S");
            chk(ram(A_X), 16'h0000, "SOU_X sans carte E/S");
            chk(ram(A_Y), 16'h0000, "SOU_Y sans carte E/S");
            chk_zr;
            for (i = 0; i < 8; i = i + 1) chk(ram(A_T0 + i), 16'h0000, "TOUCHES sans carte E/S");
            chkn(nev(0), 0, "evenements clavier sans carte E/S");
            fin;
        end
        // ---------------------------------------------------------------- 9 : deux souris, une seule gérée
        9: begin
            need_ports(EXP, ALT, TCONF_US);
            $display("  souris geree : port %0d", (ram(A_PORTS) === EXP) ? 1 : 2);
            if (ram(A_PORTS) === EXP) begin
                chk_log_mouse(1, P1FS, 1);  chk_log_none(2);
                grab(2);  chkn(dv_conf, 0, "2e souris (port 2) : jamais configuree");  chkn(dv_acked, 0, "2e souris : aucun rapport lu");
                junk(1);  mv(1, 1, 10, 20);  drain(1, 20000);
                m2.move(0, 100, 100);
            end else begin
                chk_log_mouse(2, P2FS, 1);  chk_log_none(1);
                grab(1);  chkn(dv_conf, 0, "2e souris (port 1) : jamais configuree");  chkn(dv_acked, 0, "2e souris : aucun rapport lu");
                junk(2);  mv(2, 1, 10, 20);  drain(2, 20000);
                m1.move(0, 100, 100);
            end
            us(3000);
            chk_xy("seule la souris geree compte : (+10, +20)");
            snapchk(16'h0111, 16'h0101, "bouton de la souris geree");
            grab(1);  if (ram(A_PORTS) !== EXP) chkn(dv_acked, 0, "2e souris (port 1) : toujours aucun rapport lu");
            grab(2);  if (ram(A_PORTS) === EXP) chkn(dv_acked, 0, "2e souris (port 2) : toujours aucun rapport lu");
            chk(ram(A_KST), 16'h0000, "KBD_STATUS");
            chkn(nev(0), 0, "evenements clavier");
            fin;
        end
        // ---------------------------------------------------------------- 10 : HID qui ne sont pas des souris
        10: begin
            need_ports(EXP, EXP, TCONF_US);
            us(5000);
            chk_log_none(1);  chk_log_none(2);
            grab(1);  chkn(dv_conf, 0, "HID protocole 0 (port 1) : jamais configure");
            grab(2);  chkn(dv_conf, 0, "HID sous-classe 0 (port 2) : jamais configure");
            snapchk(16'h0000, 16'h0000, "aucune souris : SOU_ETAT = 0");
            chk(ram(A_X), 16'h0000, "SOU_X");
            chk(ram(A_KST), 16'h0000, "KBD_STATUS");
            chk(ram(A_PORTS), EXP, "USB_PORTS inchange");
            fin;
        end
        // ---------------------------------------------------------------- 11 : mon modèle de souris, configuré en CLAVIER, face à la vraie carte E/S
        11: begin
            need_ports(EXP, EXP, TCONF_US);
            chkn(ram(A_KST) & 2, 2, "KBD_STATUS[1] : le clavier simule est pret");
            us(1500);
            chk_enum(MP, MFS, 1);
            mraw(MP, 8, 8'h00, 8'h00, 8'h04, 0, 0, 0, 0, 0);  mraw(MP, 8, 0, 0, 0, 0, 0, 0, 0, 0);
            drain(MP, 20000);
            lose(MP, 1);  mraw(MP, 8, 8'h02, 8'h00, 8'h1D, 0, 0, 0, 0, 0);  mraw(MP, 8, 0, 0, 0, 0, 0, 0, 0, 0);
            drain(MP, 20000);
            mraw(MP, 8, 8'h01, 8'h00, 8'h28, 0, 0, 0, 0, 0);
            drain(MP, 20000);
            exp_ev(16'h0004, "evenement 1 (a)");
            exp_ev(16'h021D, "evenement 2 (z avec Maj, ACK perdu : une seule fois)");
            exp_ev(16'h0128, "evenement 3 (entree avec Ctrl)");
            ev_none("pas d'autre evenement");
            grab(MP);  chkn(dv_lost, 1, "ACK perdu");  chkt(dv_resend >= 1, "rapport renvoye");
            fin;
        end
        // ---------------------------------------------------------------- 12 : molette (SOU_Z, SOU_RAP)
        12: begin
            need_ports(EXP, EXP, TCONF_US);
            chk(ram(A_R6), 16'h0000, "SOU_Z au depart");
            chk(ram(A_R7), 16'h0000, "SOU_RAP au depart : aucun rapport");
            junk(MP);                                      // octets 4 et suivants non nuls : ils ne doivent rien changer
            mz(MP, 0, 0, 1);      drain(MP, 20000); chk_xy("molette +1");
            chk(ram(A_R6), 16'h0001, "SOU_Z = 1");
            chk(ram(A_R7), 16'h0100 | RLM, "SOU_RAP : octet 3 = 01 et la longueur");
            mz(MP, 0, 0, -1);     drain(MP, 20000); chk_xy("molette -1");
            chk(ram(A_R6), 16'h0000, "SOU_Z revient a 0");
            chk(ram(A_R7), 16'hFF00 | RLM, "SOU_RAP : octet 3 = FF");
            mz(MP, 0, 0, -128);   drain(MP, 20000); chk_xy("molette -128 (deborde sous 0)");
            chk(ram(A_R6), 16'hFF80, "SOU_Z = FF80");
            mz(MP, 0, 0, 127);    drain(MP, 20000); chk_xy("molette +127");
            chk(ram(A_R6), 16'hFFFF, "SOU_Z = FFFF");
            chk(ram(A_R7), 16'h7F00 | RLM, "SOU_RAP : octet 3 = 7F");
            mz(MP, 0, 0, 1);      drain(MP, 20000); chk_xy("molette +1 (deborde de FFFF a 0000)");
            chk(ram(A_R6), 16'h0000, "SOU_Z = 0000");
            mz(MP, 5, -6, 0);     drain(MP, 20000); chk_xy("deplacement sans molette");
            mz(MP, -7, 8, 2);     drain(MP, 20000); chk_xy("deplacement et molette dans le meme rapport");
            // longueurs melangees. 3 octets : la molette ne bouge pas, meme juste apres un rapport qui en avait une
            mraw(MP, 3, 8'h00, 8'h01, 8'h02, 8'h33, 8'h44, 0, 0, 0);   ex_x = ex_x + 1; ex_y = ex_y + 2; ex_mol(3, 8'h33);
            drain(MP, 20000); chk_xy("3 octets : pas de molette");
            chk(ram(A_R7), 16'h0003, "SOU_RAP = 0003");
            mraw(MP, 4, 8'h00, 8'h01, 8'h02, 8'h05, 8'h44, 0, 0, 0);   ex_x = ex_x + 1; ex_y = ex_y + 2; ex_mol(4, 8'h05);
            drain(MP, 20000); chk_xy("4 octets : +5");
            chk(ram(A_R7), 16'h0504, "SOU_RAP = 0504");
            mraw(MP, 5, 8'h00, 8'h00, 8'h00, 8'hFD, 8'h44, 0, 0, 0);   ex_mol(5, 8'hFD);
            drain(MP, 20000); chk_xy("5 octets : -3, l'octet 4 est ignore");
            chk(ram(A_R7), 16'hFD05, "SOU_RAP = FD05");
            mraw(MP, 8, 8'h00, 8'h00, 8'h00, 8'h02, 8'h44, 8'h55, 8'h66, 8'h77);   ex_mol(8, 8'h02);
            drain(MP, 20000); chk_xy("8 octets : +2");
            chk(ram(A_R7), 16'h0208, "SOU_RAP = 0208");
            mraw(MP, 2, 8'h07, 8'h37, 8'h11, 8'h22, 0, 0, 0, 0);       // 2 octets : ignore, SOU_RAP garde le dernier rapport accepte
            drain(MP, 20000); chk_xy("2 octets : ignore");
            chk(ram(A_R7), 16'h0208, "SOU_RAP inchange apres un rapport trop court");
            if (MFS) begin                                             // plus de 8 octets : full-speed seulement
                mraw(MP, 15, 8'h00, 8'h00, 8'h00, 8'h03, 0, 0, 0, 0);  ex_mol(15, 8'h03);
                drain(MP, 20000); chk_xy("15 octets : +3");
                chk(ram(A_R7), 16'h030F, "SOU_RAP = 030F");
                mraw(MP, 16, 8'h00, 8'h00, 8'h00, 8'h04, 0, 0, 0, 0);  ex_mol(16, 8'h04);
                drain(MP, 20000); chk_xy("16 octets : +4");
                chk(ram(A_R7), 16'h040F, "SOU_RAP = 040F (la longueur s'arrete a 15)");
                mraw(MP, 20, 8'h00, 8'h01, 8'h00, 8'hFC, 0, 0, 0, 0);  ex_x = ex_x + 1; ex_mol(20, 8'hFC);
                drain(MP, 20000); chk_xy("20 octets : -4");
                chk(ram(A_R7), 16'hFC0F, "SOU_RAP = FC0F");
            end
            // doublons : le meme rapport renvoye ne compte qu'une fois
            grab(MP); nak0 = dv_resend;
            lose(MP, 1);  mz(MP, 0, 0, 1);  drain(MP, 20000); chk_xy("ACK perdu : +1 une seule fois");
            lose(MP, 3);  mz(MP, 0, 0, -2); drain(MP, 20000); chk_xy("3 ACK perdus : -2 une seule fois");
            grab(MP); chkt(dv_resend >= nak0 + 4, "les rapports ont bien ete renvoyes");
            // rafale : le CPU ne lit que SOU_ETAT pendant ce temps, puis lit SOU_Z une fois
            w.dut.u_ram.mem[A_MODE] = 1;  us(200);
            sum_z = 0;
            for (i = 0; i < NBULK; i = i + 1) mz(MP, 1, -1, 127);
            for (i = 0; i < 60; i = i + 1) mz(MP, 0, 0, (i * 37) % 256);
            drain(MP, 400000);
            w.dut.u_ram.mem[A_MODE] = 0;
            $display("  somme des dz sans modulo de la rafale : %0d", sum_z);
            if (WRAPREQ) chkt(sum_z > 65535, "le banc fait deborder SOU_Z vers le haut (somme > 65535)");
            chk_xy("rafale : somme exacte modulo 65536");
            // debranchement : SOU_Z garde sa valeur, SOU_RAP = 0 ; rebranchement : aucun rapport tant que rien ne bouge
            mz(MP, 0, 0, 9);  drain(MP, 20000);  chk_xy("avant le debranchement");
            chkt(ram(A_R6) !== 16'h0000 && ram(A_R7) !== 16'h0000, "SOU_Z et SOU_RAP non nuls avant le debranchement");
            r16 = ram(A_R6);
            plug(MP, 1, 0);
            need_ports(16'h0000, 16'h0000, TCONF_US);
            chk_xy("souris debranchee");
            chk(ram(A_R6), r16, "debranchee : SOU_Z garde sa valeur");
            chk(ram(A_R7), 16'h0000, "debranchee : SOU_RAP = 0");
            plug(MP, 1, 1);
            need_ports(EXP, EXP, TCONF_US);
            us(1000);
            chk_xy("souris rebranchee");
            chk(ram(A_R7), 16'h0000, "rebranchee : SOU_RAP = 0, aucun rapport");
            mz(MP, 0, 0, -1);  drain(MP, 20000);  chk_xy("rebranchee : -1 s'ajoute");
            chk(ram(A_R6), r16 - 16'h0001, "SOU_Z poursuit apres le rebranchement");
            snapchk(16'h0100, 16'h0100, "aucun bouton pendant tout le banc");
            fin;
        end
        default: begin #1_000_000; fin; end
        endcase
    end
endmodule


// =============================================================================
//  Validation de MON modèle de souris : un hôte minimal, écrit pour l'occasion, énumère la souris et lit des rapports
// =============================================================================
//  L'hôte ne sait de la souris que ce que le bus lui apprend. Il vérifie : descripteur d'appareil, adresse, configuration (longueur
//  totale 34 ou 59 octets, interface 0 = classe 3 / sous-classe 1 / protocole 2, endpoint interrupt IN au bon numéro), descripteur
//  de rapport, SET_CONFIGURATION / SET_PROTOCOL(0) / SET_IDLE(0) (STALL ou non selon les paramètres), puis NAK sans mouvement,
//  rapports, bascules DATA0/DATA1, ACK perdu (le même rapport revient avec la même bascule), rapports courts.
module souris_essai #(
    parameter real BIT = 666.667, parameter FS = 0, parameter EPN = 1, parameter RLEN = 3, parameter TWOIF = 0, parameter MPS0 = 8,
    parameter STP = 0, parameter STI = 0, parameter [8*40-1:0] TAG = "essai"
) (output reg done, output reg [31:0] nerr);
    wire dp, dm;
    souris_dev #(.BIT(BIT), .FS(FS), .EPN(EPN), .RLEN(RLEN), .TWOIF(TWOIF), .MPS0(MPS0), .STP(STP), .STI(STI)) d (.dp(dp), .dm(dm));
    localparam [1:0] JV = FS ? 2'b10 : 2'b01;
    localparam [1:0] KV = FS ? 2'b01 : 2'b10;
    localparam [7:0] P_OUT = 8'hE1, P_IN = 8'h69, P_SETUP = 8'h2D, P_D0 = 8'hC3, P_D1 = 8'h4B, P_ACK = 8'hD2, P_NAK = 8'h5A, P_STALL = 8'h1E;
    // l'hôte : tirages faibles vers 0 (la ligne au repos est J grâce au tirage de l'appareil), pilote la ligne quand hoe = 1
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    reg hoe = 1'b0; reg [1:0] hdrv = 2'b00;
    assign dp = hoe ? hdrv[1] : 1'bz;
    assign dm = hoe ? hdrv[0] : 1'bz;
    wire h_J = FS ? (dp === 1'b1 && dm === 1'b0) : (dp === 1'b0 && dm === 1'b1);
    wire h_K = FS ? (dp === 1'b0 && dm === 1'b1) : (dp === 1'b1 && dm === 1'b0);
    wire h_SE0 = (dp === 1'b0 && dm === 1'b0);

    task herr; input [8*80-1:0] m; begin nerr = nerr + 1; $display("  ERREUR [%0s] %0s", TAG, m); end endtask
    task hchk; input cond; input [8*80-1:0] m; begin if (!cond) herr(m); end endtask

    function [4:0] c5; input [10:0] x; integer j; reg [4:0] c;
        begin c = 5'h1F; for (j = 0; j < 11; j = j + 1) c = (x[j] ^ c[4]) ? ({c[3:0], 1'b0} ^ 5'b00101) : {c[3:0], 1'b0}; c5 = c; end
    endfunction
    function [15:0] c16; input [15:0] c0; input [7:0] x; integer j; reg [15:0] c;
        begin c = c0; for (j = 0; j < 8; j = j + 1) c = (x[j] ^ c[15]) ? ({c[14:0], 1'b0} ^ 16'h8005) : {c[14:0], 1'b0}; c16 = c; end
    endfunction

    reg [7:0] tp [0:79];
    task htx; input integer n;
        integer a, j, ones; reg lvl; reg [7:0] by;
        begin
            #(2*BIT);                                              // intervalle entre paquets
            hoe = 1'b1; lvl = 1'b1; hdrv = JV; ones = 0;
            for (a = -1; a < n; a = a + 1) begin
                by = (a < 0) ? 8'h80 : tp[a];
                for (j = 0; j < 8; j = j + 1) begin
                    if (by[j] == 1'b0) begin lvl = ~lvl; ones = 0; end else ones = ones + 1;
                    hdrv = lvl ? JV : KV;  #(BIT);
                    if (ones == 6) begin lvl = ~lvl; ones = 0; hdrv = lvl ? JV : KV; #(BIT); end
                end
            end
            hdrv = 2'b00; #(2*BIT); hdrv = JV; #(BIT); hoe = 1'b0;
        end
    endtask
    task h_token; input [7:0] pid; input [6:0] a; input [3:0] ep;
        reg [4:0] c;
        begin
            c = c5({ep, a});
            tp[0] = pid; tp[1] = {ep[0], a}; tp[2] = {~c[0], ~c[1], ~c[2], ~c[3], ~c[4], ep[3:1]};
            htx(3);
        end
    endtask
    task h_data; input [7:0] pid; input integer n;                 // tp[1..n] déjà remplis
        reg [15:0] c; integer a;
        begin
            tp[0] = pid; c = 16'hFFFF;
            for (a = 1; a <= n; a = a + 1) c = c16(c, tp[a]);
            c = ~c;
            tp[n+1] = {c[8], c[9], c[10], c[11], c[12], c[13], c[14], c[15]};
            tp[n+2] = {c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7]};
            htx(n + 3);
        end
    endtask
    // réception d'un paquet de l'appareil : hb[0..hn-1], hr_ok (CRC compris pour les paquets de données)
    reg [7:0] hb [0:79];
    integer hn = 0; reg hr_ok = 1'b0, hr_data = 1'b0;
    task hrx;
        integer t, ones, nb, e; reg prev, cur, b; reg [7:0] sh; reg [15:0] c; integer a;
        begin
            hr_ok = 1'b0; hr_data = 1'b0; hn = 0; t = 0;
            while (h_J && t < 640) begin #(BIT/16); t = t + 1; end      // 40 durées de bit au plus : sinon « pas de réponse »
            if (h_K) begin
                #(BIT/2);
                prev = 1'b1; ones = 0; nb = 0; sh = 8'h00; hn = -1; e = 0;
                while (!h_SE0) begin
                    cur = h_J; b = (cur == prev); prev = cur;
                    if (ones == 6) begin if (b) e = 1; ones = 0; end
                    else begin
                        ones = b ? ones + 1 : 0; sh = {b, sh[7:1]}; nb = nb + 1;
                        if (nb == 8) begin
                            nb = 0;
                            if (hn < 0) begin if (sh != 8'h80) e = 1; hn = 0; end
                            else if (hn < 80) begin hb[hn] = sh; hn = hn + 1; end else e = 1;
                        end
                    end
                    #(BIT);
                end
                if (nb != 0) e = 1;
                wait (h_J);
                #(BIT);
                hr_ok = (e == 0) && (hn > 0) && (hb[0][3:0] == ~hb[0][7:4]);
                if (hr_ok && hn >= 3 && (hb[0] == P_D0 || hb[0] == P_D1)) begin
                    c = 16'hFFFF;
                    for (a = 1; a < hn; a = a + 1) c = c16(c, hb[a]);
                    hr_data = (c == 16'h800D);
                    if (!hr_data) hr_ok = 1'b0;
                end
            end
        end
    endtask
    task h_ack; begin tp[0] = P_ACK; htx(1); end endtask

    reg [7:0] rb [0:127];  integer rbn = 0;                          // octets reçus d'un transfert de commande
    reg h_stalled = 1'b0;
    task h_setup; input [6:0] a; input [7:0] bm, br; input [15:0] wv, wi, wl;
        begin
            h_token(P_SETUP, a, 4'd0);
            tp[1] = bm; tp[2] = br; tp[3] = wv[7:0]; tp[4] = wv[15:8]; tp[5] = wi[7:0]; tp[6] = wi[15:8]; tp[7] = wl[7:0]; tp[8] = wl[15:8];
            h_data(P_D0, 8);
            hrx;
            hchk(hr_ok && hn == 1 && hb[0] == P_ACK, "SETUP non acquitte");
        end
    endtask
    task h_ctrl_in; input [6:0] a; input integer wl; input integer mps;        // données IN, puis statut OUT
        integer fin, k, n; reg tg;
        begin
            rbn = 0; tg = 1'b1; fin = 0;                                 // l'etape de donnees commence par DATA1
            while (!fin) begin
                h_token(P_IN, a, 4'd0); hrx;
                if (!hr_ok || !hr_data) begin herr("transfert de commande : pas de paquet de donnees"); fin = 1; end
                else begin
                    hchk(hb[0] == (tg ? P_D1 : P_D0), "bascule DATA0/DATA1 fausse sur l'endpoint 0");
                    n = hn - 3;
                    for (k = 0; k < n; k = k + 1) rb[rbn + k] = hb[1 + k];
                    rbn = rbn + n; tg = ~tg;
                    h_ack;
                    if (n < mps || rbn >= wl) fin = 1;
                end
            end
            h_token(P_OUT, a, 4'd0); h_data(P_D1, 0); hrx;
            hchk(hr_ok && hn == 1 && hb[0] == P_ACK, "statut OUT non acquitte");
        end
    endtask
    task h_nodata; input [6:0] a;                                    // requête sans données : statut IN (paquet vide DATA1) ou STALL
        begin
            h_stalled = 1'b0;
            h_token(P_IN, a, 4'd0); hrx;
            if (hr_ok && hn == 1 && hb[0] == P_STALL) h_stalled = 1'b1;
            else if (hr_ok && hr_data && hn == 3 && hb[0] == P_D1) h_ack;
            else herr("statut IN : ni paquet vide ni STALL");
        end
    endtask

    // ---- scrutation de l'endpoint de la souris ----
    reg etog = 1'b0;
    integer n_nak = 0, n_dup = 0, n_got = 0, n_short = 0;
    reg [7:0] gb [0:511];  integer gl [0:63];                         // rapports acceptés
    task h_poll; input [6:0] a; input [3:0] ep;
        integer k;
        begin
            h_token(P_IN, a, ep); hrx;
            if (!hr_ok) herr("scrutation : pas de reponse");
            else if (hn == 1 && hb[0] == P_NAK) n_nak = n_nak + 1;
            else if (hn == 1 && hb[0] == P_STALL) herr("scrutation : STALL");
            else if (hr_data) begin
                if (hb[0] == (etog ? P_D1 : P_D0)) begin
                    if (n_got < 64) begin gl[n_got] = hn - 3; for (k = 0; k < hn - 3; k = k + 1) gb[n_got*8 + k] = hb[1+k]; end
                    n_got = n_got + 1; etog = ~etog;
                end else n_dup = n_dup + 1;                       // même bascule que le dernier rapport accepté : doublon, on acquitte sans le prendre
                h_ack;
            end else herr("scrutation : paquet inattendu");
        end
    endtask

    integer tot, ep_found, ifc_ok, i, k, off, hm;
    reg [7:0] ty;
    initial begin
        done = 1'b0; nerr = 0;
        #50_000;
        hoe = 1'b1; hdrv = 2'b00; #(10_000); hoe = 1'b0;               // reset du bus : SE0 pendant 10 µs
        #(30_000);
        // appareil : 8 premiers octets à l'adresse 0, puis adresse 5
        h_setup(7'd0, 8'h80, 8'h06, 16'h0100, 16'h0000, 16'd8);  h_ctrl_in(7'd0, 8, 8);
        hchk(rbn == 8, "descripteur d'appareil : 8 octets");
        hchk(rb[0] == 8'h12 && rb[1] == 8'h01, "descripteur d'appareil : longueur 18, type 1");
        hchk(rb[7] == MPS0, "bMaxPacketSize0");
        hm = rb[7];
        h_setup(7'd0, 8'h00, 8'h05, 16'd5, 16'h0000, 16'd0);  h_nodata(7'd0);
        hchk(!h_stalled, "SET_ADDRESS accepte");
        #(100_000);
        h_setup(7'd5, 8'h80, 8'h06, 16'h0100, 16'h0000, 16'd18);  h_ctrl_in(7'd5, 18, hm);
        hchk(rbn == 18 && rb[8] == 8'h6D && rb[9] == 8'h04 && rb[17] == 8'h01, "descripteur d'appareil complet (VID 046D, 1 configuration)");
        // configuration : 9 octets d'abord, puis tout
        h_setup(7'd5, 8'h80, 8'h06, 16'h0200, 16'h0000, 16'd9);  h_ctrl_in(7'd5, 9, hm);
        tot = {rb[3], rb[2]};
        hchk(rbn == 9 && rb[0] == 8'h09 && rb[1] == 8'h02, "en-tete de configuration");
        hchk(tot == (TWOIF ? 59 : 34), "wTotalLength = 34 (ou 59 avec 2 interfaces)");
        hchk(rb[4] == (TWOIF ? 2 : 1), "bNumInterfaces");
        h_setup(7'd5, 8'h80, 8'h06, 16'h0200, 16'h0000, tot);  h_ctrl_in(7'd5, tot, hm);
        hchk(rbn == tot, "configuration complete lue");
        // parcours des descripteurs : interface 0 = HID boot souris, premier endpoint interrupt IN
        off = 0; ep_found = -1; ifc_ok = 0;
        while (off + 1 < rbn && rb[off] != 0) begin
            ty = rb[off + 1];
            if (ty == 8'h04 && rb[off + 2] == 8'h00) ifc_ok = (rb[off+5] == 8'h03 && rb[off+6] == 8'h01 && rb[off+7] == 8'h02);
            if (ty == 8'h05 && ep_found < 0 && rb[off+2][7] && rb[off+3][1:0] == 2'b11) ep_found = rb[off+2][3:0];
            off = off + rb[off];
        end
        hchk(off == rbn, "les longueurs des descripteurs tombent pile sur wTotalLength");
        hchk(ifc_ok, "interface 0 : classe 3, sous-classe 1, protocole 2");
        hchk(ep_found == EPN, "premier endpoint interrupt IN = numero demande");
        hchk(rb[9] == 8'h09 && rb[10] == 8'h04 && rb[18] == 8'h09 && rb[19] == 8'h21 && rb[27] == 8'h07 && rb[28] == 8'h05, "ordre 9 + 9 + 9 + 7 (interface, HID, endpoint)");
        // descripteur de rapport
        h_setup(7'd5, 8'h81, 8'h06, 16'h2200, 16'h0000, 16'd64);  h_ctrl_in(7'd5, 64, hm);
        hchk(rbn == 50 && rb[0] == 8'h05 && rb[1] == 8'h01 && rb[3] == 8'h02, "descripteur de rapport de souris (50 octets)");
        // SET_CONFIGURATION, SET_PROTOCOL, SET_IDLE
        h_setup(7'd5, 8'h00, 8'h09, 16'd1, 16'h0000, 16'd0);  h_nodata(7'd5);
        hchk(!h_stalled, "SET_CONFIGURATION accepte");
        h_setup(7'd5, 8'h21, 8'h0B, 16'd0, 16'h0000, 16'd0);  h_nodata(7'd5);
        hchk(h_stalled == STP, "SET_PROTOCOL : STALL si et seulement si demande");
        h_setup(7'd5, 8'h21, 8'h0A, 16'd0, 16'h0000, 16'd0);  h_nodata(7'd5);
        hchk(h_stalled == STI, "SET_IDLE : STALL si et seulement si demande");
        hchk(d.configured && d.protocol == 8'h00 && d.idle_w == 16'h0000 && d.n_setcfg == 1, "la souris a bien enregistre configuration, protocole boot, idle 0");
        // rien ne bouge : NAK
        for (i = 0; i < 4; i = i + 1) begin h_poll(7'd5, EPN); #(20_000); end
        hchk(n_nak == 4 && n_got == 0, "NAK quand rien ne bouge");
        if (TWOIF) begin                                                // l'endpoint de l'interface 1 existe aussi, il répond NAK
            h_token(P_IN, 7'd5, (EPN == 15) ? 4'd1 : EPN + 4'd1); hrx;
            hchk(hr_ok && hn == 1 && hb[0] == P_NAK, "endpoint de l'interface 1 : NAK");
        end
        // des rapports ; le 2e avec 2 ACK perdus ; la molette (octets de rang >= 3) vaut des valeurs non nulles
        d.w3 = 8'h11; d.w4 = 8'h22; d.w5 = 8'h33; d.w6 = 8'h44; d.w7 = 8'h55;
        d.move(1, 5, -3);  d.lose_n = 0;
        d.move(7, -128, 127);
        d.move(0, 0, 0);
        d.q_raw(2, 8'h07, 8'h09, 0, 0, 0, 0, 0, 0);                    // rapport court : l'hôte du banc le reçoit tel quel
        d.move(2, -1, 1);
        d.lose_n = 2;                                                   // les 2 prochains ACK sont perdus : le rapport en cours est renvoyé 2 fois
        for (i = 0; i < 80 && d.qn(0) != 0; i = i + 1) begin
            h_poll(7'd5, EPN); #(10_000);
        end
        hchk(d.qn(0) == 0, "tous les rapports ont ete livres");
        hchk(n_got == 5, "5 rapports acceptes par l'hote");
        hchk(n_dup == 2, "2 doublons (ACK perdus) vus et ignores par l'hote");
        hchk(d.n_lost == 2 && d.n_resend == 2, "la souris a perdu 2 ACK et renvoye 2 fois");
        hchk(gl[0] == RLEN && gl[1] == RLEN && gl[2] == RLEN && gl[4] == RLEN, "taille des rapports normaux = RLEN");
        hchk(gl[3] == 2, "rapport court de 2 octets");
        hchk(gb[0] == 8'h01 && gb[1] == 8'h05 && gb[2] == 8'hFD, "rapport 1 : boutons 1, dx = +5, dy = -3");
        hchk(gb[8] == 8'h07 && gb[9] == 8'h80 && gb[10] == 8'h7F, "rapport 2 : boutons 7, dx = -128, dy = +127");
        hchk(gb[16] == 8'h00 && gb[17] == 8'h00 && gb[18] == 8'h00, "rapport 3 : immobile");
        hchk(gb[24] == 8'h07 && gb[25] == 8'h09, "rapport 4 (court) : octets recus");
        hchk(gb[32] == 8'h02 && gb[33] == 8'hFF && gb[34] == 8'h01, "rapport 5 : boutons 2, dx = -1, dy = +1");
        if (RLEN >= 4) hchk(gb[3] == 8'h11, "octet de rang 3 du rapport");
        if (RLEN >= 5) hchk(gb[4] == 8'h22, "octet de rang 4 du rapport");
        // l'hôte NE fait rien de plus : NAK de nouveau
        h_poll(7'd5, EPN);
        hchk(n_nak == 5, "NAK de nouveau quand la file est vide");
        // des jetons IN sur un autre endpoint sont refusés (STALL), la souris n'y répond pas par des rapports
        done = 1'b1;
    end
endmodule

// 6 variantes de souris, chacune face à son hôte minimal, en parallèle ; aucune carte, aucun CPU
module tb_souris_modele;
    wire [5:0] dn; wire [31:0] e0, e1, e2, e3, e4, e5;
    souris_essai #(.BIT(666.667), .FS(0), .EPN(1),  .RLEN(3), .TWOIF(0), .MPS0(8),  .STP(0), .STI(0), .TAG("LS ep1 3 octets"))             s0 (dn[0], e0);
    souris_essai #(.BIT(83.3333), .FS(1), .EPN(2),  .RLEN(4), .TWOIF(1), .MPS0(64), .STP(0), .STI(0), .TAG("FS ep2 4 octets 2 interf."))   s1 (dn[1], e1);
    souris_essai #(.BIT(666.667), .FS(0), .EPN(3),  .RLEN(5), .TWOIF(1), .MPS0(8),  .STP(1), .STI(1), .TAG("LS ep3 5 octets STALL"))       s2 (dn[2], e2);
    souris_essai #(.BIT(83.3333), .FS(1), .EPN(15), .RLEN(3), .TWOIF(0), .MPS0(16), .STP(0), .STI(0), .TAG("FS ep15 3 octets"))             s3 (dn[3], e3);
    souris_essai #(.BIT(83.3333), .FS(1), .EPN(1),  .RLEN(8), .TWOIF(0), .MPS0(32), .STP(0), .STI(1), .TAG("FS ep1 8 octets STALL idle")) s4 (dn[4], e4);
    souris_essai #(.BIT(666.667), .FS(0), .EPN(2),  .RLEN(4), .TWOIF(0), .MPS0(8),  .STP(1), .STI(0), .TAG("LS ep2 4 octets STALL prot")) s5 (dn[5], e5);
    integer t;
    initial begin
        t = 0;
        while (dn !== 6'h3F && t < 20000) begin #10_000; t = t + 1; end
        $display("  duree simulee : %0d us", $time / 1000);
        if (dn !== 6'h3F) $display("ECHEC tb_souris_modele : delai depasse (termines : %b)", dn);
        else if (e0 + e1 + e2 + e3 + e4 + e5 != 0) $display("ECHEC tb_souris_modele : %0d erreur(s)", e0 + e1 + e2 + e3 + e4 + e5);
        else $display("OK tb_souris_modele : 6 variantes enumerees et scrutees par l'hote minimal");
        $finish;
    end
endmodule


// =============================================================================
//  Les bancs (un module chacun) : « tb_souris_xxx » = souris_sys avec ses paramètres
// =============================================================================
// ---- une souris seule : (vitesse, port, endpoint, taille de rapport) ----
module tb_souris_ls1;    souris_sys #(.NAME("tb_souris_ls1"), .SCEN(0), .P1K(1), .P1FS(0), .P1EP(1), .P1RL(3), .EXP(16'h003D)) s (); endmodule
module tb_souris_fs1;    souris_sys #(.NAME("tb_souris_fs1"), .SCEN(0), .P1K(1), .P1FS(1), .P1EP(2), .P1RL(4), .P1MPS(64), .EXP(16'h003F)) s (); endmodule
module tb_souris_ls2;    souris_sys #(.NAME("tb_souris_ls2"), .SCEN(0), .P1K(0), .P2K(1), .P2FS(0), .P2EP(2), .P2RL(5), .EXP(16'h3D00)) s (); endmodule
module tb_souris_fs2;    souris_sys #(.NAME("tb_souris_fs2"), .SCEN(0), .P1K(0), .P2K(1), .P2FS(1), .P2EP(1), .P2RL(3), .P2MPS(16), .EXP(16'h3F00)) s (); endmodule
module tb_souris_cfg2;   souris_sys #(.NAME("tb_souris_cfg2"), .SCEN(0), .P1K(0), .P2K(1), .P2FS(1), .P2EP(3), .P2RL(4), .P2IF(1), .P2MPS(8), .EXP(16'h3F00)) s (); endmodule
module tb_souris_cfg2ls; souris_sys #(.NAME("tb_souris_cfg2ls"), .SCEN(0), .P1K(1), .P1FS(0), .P1EP(2), .P1RL(5), .P1IF(1), .EXP(16'h003D)) s (); endmodule
// STALL à SET_PROTOCOL et à SET_IDLE (LS, port 1), puis STALL à SET_IDLE seul (FS, port 2)
module tb_souris_stall;  souris_sys #(.NAME("tb_souris_stall"), .SCEN(0), .P1K(1), .P1FS(0), .P1EP(1), .P1RL(3), .P1STP(1), .P1STI(1), .EXP(16'h003D)) s (); endmodule
module tb_souris_stall2; souris_sys #(.NAME("tb_souris_stall2"), .SCEN(0), .P1K(0), .P2K(1), .P2FS(1), .P2EP(1), .P2RL(4), .P2STI(1), .EXP(16'h3F00)) s (); endmodule
// HID qui ne sont pas des souris : protocole 0 (LS, port 1) et sous-classe 0 (FS, port 2)
module tb_souris_hid0;   souris_sys #(.NAME("tb_souris_hid0"), .SCEN(10), .P1K(1), .P1FS(0), .P1PR(0), .P2K(1), .P2FS(1), .P2SUB(0), .EXP(16'h0F0D)) s (); endmodule
// ---- déplacements ----
module tb_souris_depl;    souris_sys #(.NAME("tb_souris_depl"), .SCEN(1), .P1K(0), .P2K(1), .P2FS(1), .P2EP(1), .P2RL(4), .EXP(16'h3F00), .NBULK(540), .WRAPREQ(1), .TLIM_MS(900)) s (); endmodule
module tb_souris_depl_ls; souris_sys #(.NAME("tb_souris_depl_ls"), .SCEN(1), .P1K(1), .P1FS(0), .P1EP(2), .P1RL(5), .EXP(16'h003D), .NBULK(150), .WRAPREQ(0), .TLIM_MS(900)) s (); endmodule
// ---- boutons ----
module tb_souris_bout;    souris_sys #(.NAME("tb_souris_bout"), .SCEN(2), .P1K(0), .P2K(1), .P2FS(1), .P2EP(1), .P2RL(3), .EXP(16'h3F00), .NCLIC(60), .TLIM_MS(600)) s (); endmodule
// ---- doublons, NAK, rapports courts ----
module tb_souris_dup;     souris_sys #(.NAME("tb_souris_dup"), .SCEN(3), .P1K(1), .P1FS(0), .P1EP(2), .P1RL(4), .EXP(16'h003D)) s (); endmodule
module tb_souris_dup_fs;  souris_sys #(.NAME("tb_souris_dup_fs"), .SCEN(3), .P1K(0), .P2K(1), .P2FS(1), .P2EP(1), .P2RL(5), .EXP(16'h3F00)) s (); endmodule
// ---- molette ----
module tb_souris_mol;     souris_sys #(.NAME("tb_souris_mol"), .SCEN(12), .P1K(0), .P2K(1), .P2FS(1), .P2EP(1), .P2RL(4), .EXP(16'h3F00), .NBULK(540), .WRAPREQ(1), .TLIM_MS(900)) s (); endmodule
module tb_souris_mol_ls;  souris_sys #(.NAME("tb_souris_mol_ls"), .SCEN(12), .P1K(1), .P1FS(0), .P1EP(2), .P1RL(5), .EXP(16'h003D), .NBULK(60), .WRAPREQ(0), .TLIM_MS(900)) s (); endmodule
// ---- souris + clavier : (ordre de branchement, ports) ----
module tb_souris_mixa;    // clavier LS port 1 + souris FS port 2, souris branchée en premier
    souris_sys #(.NAME("tb_souris_mixa"), .SCEN(4), .P1K(2), .P1FS(0), .P1ON(0), .P2K(1), .P2FS(1), .P2EP(2), .P2RL(4), .EXPA(16'h3F00), .EXP(16'h3F15)) s (); endmodule
module tb_souris_mixb;    // souris LS port 1 + clavier FS port 2, clavier branché en premier
    souris_sys #(.NAME("tb_souris_mixb"), .SCEN(4), .P1K(1), .P1FS(0), .P1EP(1), .P1RL(3), .P1ON(0), .P2K(2), .P2FS(1), .EXPA(16'h1700), .EXP(16'h173D)) s (); endmodule
module tb_souris_mixc;    // clavier FS port 1 + souris LS port 2, branchés ensemble
    souris_sys #(.NAME("tb_souris_mixc"), .SCEN(4), .P1K(2), .P1FS(1), .P2K(1), .P2FS(0), .P2EP(1), .P2RL(3), .EXP(16'h3D17)) s (); endmodule
module tb_souris_mixd;    // souris FS port 1 + clavier LS port 2, clavier branché en premier
    souris_sys #(.NAME("tb_souris_mixd"), .SCEN(4), .P1K(1), .P1FS(1), .P1EP(2), .P1RL(5), .P1ON(0), .P1MPS(32), .P2K(2), .P2FS(0), .EXPA(16'h1500), .EXP(16'h153F)) s (); endmodule
module tb_souris_2sou;    // deux souris : LS port 1 et FS port 2
    souris_sys #(.NAME("tb_souris_2sou"), .SCEN(9), .P1K(1), .P1FS(0), .P1EP(1), .P1RL(3), .P2K(1), .P2FS(1), .P2EP(2), .P2RL(4), .EXP(16'h0F3D), .ALT(16'h3F0D)) s (); endmodule
module tb_souris_plug;    // souris LS port 1 + clavier FS port 2
    souris_sys #(.NAME("tb_souris_plug"), .SCEN(5), .P1K(1), .P1FS(0), .P1EP(1), .P1RL(3), .P2K(2), .P2FS(1), .EXP(16'h173D)) s (); endmodule
// ---- touches ----
module tb_souris_touches;    souris_sys #(.NAME("tb_souris_touches"), .SCEN(6), .P1K(2), .P1FS(0), .P2K(0), .EXP(16'h0015)) s (); endmodule
module tb_souris_touches_fs; souris_sys #(.NAME("tb_souris_touches_fs"), .SCEN(6), .P1K(0), .P2K(2), .P2FS(1), .EXP(16'h1700)) s (); endmodule
// ---- reset, carte absente ----
module tb_souris_reset;   souris_sys #(.NAME("tb_souris_reset"), .SCEN(7), .P1K(1), .P1FS(0), .P1EP(1), .P1RL(4), .P2K(2), .P2FS(1), .EXP(16'h173D)) s (); endmodule
module tb_souris_absent;  souris_sys #(.NAME("tb_souris_absent"), .SCEN(8), .ES_PRESENT(0), .P1K(0), .P2K(0)) s (); endmodule
// ---- mon modèle de souris en clavier, face à la vraie carte E/S ----
module tb_souris_modele_kbd;   souris_sys #(.NAME("tb_souris_modele_kbd"), .SCEN(11), .P1K(1), .P1FS(0), .P1EP(1), .P1RL(8), .P1PR(1), .EXP(16'h0015)) s (); endmodule
module tb_souris_modele_kbdfs; souris_sys #(.NAME("tb_souris_modele_kbdfs"), .SCEN(11), .P1K(0), .P2K(1), .P2FS(1), .P2EP(1), .P2RL(8), .P2PR(1), .P2MPS(16), .EXP(16'h1700)) s (); endmodule
