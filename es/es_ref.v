// =============================================================================
//  IM-1 — CARTE D'ENTRÉES/SORTIES (« panel control »), implémentation de référence
// =============================================================================
//  Rapport 15. Deuxième Tang Nano 20K, reliée à la carte CPU par le bus partagé 8 bits :
//    CLK (25,2 MHz inversé, venu de la carte CPU), RST_N, WE, AD[7:0]  + ses 3 fils à elle : REQ, ACK, RDY_N.
//
//  Étape 1 du plan (rapport 15 §11) : la liaison seule, avec
//    0xF030  LEDS        L/É  [5:0] → les 6 LEDs de CETTE carte (1 = allumée)
//    0xF031  BUTTONS     L    [0] S1, [1] S2 de cette carte (1 = appuyé)
//    0xF090  LINK_TEST   L/É  registre de test 16 bits (link_test.asm écrit puis relit)
//    0xF091  LINK_ID     L    0xE501 : « E5 » = carte E/S, « 01 » = version de la liaison
//    0xF092  LINK_CNT    L    nombre de transactions reçues correctes (tourne en boucle)
//    0xF093  LINK_ERR    L    nombre de paquets mal formés (REQ de mauvaise longueur)
//  Étape 2 (rapport 15 §11) : l'UART du moniteur est ICI (câble USB-C de CETTE carte = port série du Mac) :
//    0xF040  UART_STATUS  L   [0] un octet est arrivé (FIFO de réception non vide), [1] l'émetteur est libre
//    0xF041  UART_DATA    L/É lecture : retire l'octet reçu en tête de FIFO (16 octets) ; écriture : envoie l'octet [7:0]
//  8N1, 115 200 bauds (CLKS_PER_BIT = 219 sur l'horloge du bus, 25,2 MHz : identique à la carte CPU d'avant).
//  Étape 3 (rapport 15 §11) : le CLAVIER USB est ICI (connecteur USB-A sur les broches 41 / 42 de CETTE carte) :
//    0xF000  KBD_STATUS   L   [0] une touche attend dans la FIFO, [1] clavier énuméré, [2] FIFO pleine, un événement perdu
//                             (le bit 2 est remis à 0 par la lecture de KBD_STATUS) : EXACTEMENT les bits d'avant
//    0xF001  KBD_DATA     L   lecture : retire un événement {modificateurs, code} (16 mots de FIFO) ; 0 si la FIFO est vide
//    0xF002  KBD_LEDS     L/É mémorisé seulement (SET_REPORT : plus tard), comme sur la carte CPU
//  SOURIS et ÉTAT DES TOUCHES (contrat : rapport 01 d'Irchystem ; lecture seule ; module im1es_entrees) :
//    0xF003  SOU_ETAT     L   [2:0] boutons enfoncés maintenant (gauche, droit, milieu), [6:4] appuis arrivés depuis la dernière
//                             lecture (même ordre, la lecture les remet à 0), [8] souris prête ; 0 sans souris
//    0xF004  SOU_X        L   somme de tous les déplacements, droite = +, modulo 65 536 (la lecture ne change rien)
//    0xF005  SOU_Y        L   pareil, bas = +
//    0xF006  SOU_Z        L   molette : somme des octets 3 (signés) des rapports, un cran vers l'avant = +1, modulo 65 536
//    0xF007  SOU_RAP      L   dernier rapport de la souris (diagnostic) : [3:0] longueur en octets (15 : 15 ou plus ; 0 : aucun rapport),
//                             [15:8] octet 3 tel quel (0 s'il manque) ; 0 sans souris
//    0xF008-0xF00F TOUCHES L  touche de code HID c (4 à 0x6F) enfoncée : bit c & 15 du mot 0xF008 + (c >> 4) ; 0xF00F [7:0] : octet
//                             des modificateurs ; tout à 0 sans clavier
//  Les hôtes USB (usb_host_es.v, écrit à la main depuis l'étape 5) tournent sur 48 MHz, produits par une PLL à partir du
//  quartz de CETTE carte ; les événements passent dans le domaine du bus par la même poignée de main « toggle » que sur la
//  carte CPU.
//  Étape 4 (rapport 15 §11) : le SON est ICI (FIFO, émetteur I2S et ampli MAX98357A de CETTE carte) :
//    0xF070  AUD_CTRL     L/É  [0] PLAY, [1] AMP (= PA_EN, allume l'ampli), [6:4] VOL, [7] en écriture : vider la FIFO
//    0xF071  AUD_DATA     É    ajoute un mot = 2 échantillons de 8 bits (ignoré, avec drapeau, si la FIFO de 1 024 mots est pleine)
//    0xF072  AUD_STAT     L    [10:0] mots dans la FIFO, [14] débordement, [15] sous-débit ([15:14] remis à 0 par la lecture)
//  EXACTEMENT les registres et les bits d'avant (rapport 09). Le module est celui de la carte CPU (audio_es.v, GÉNÉRÉ depuis
//  im1_ref.v) et il tourne sur l'horloge du BUS, qui est celle de la carte CPU (25,2 MHz) : le son reste verrouillé sur l'image
//  (15 750 Hz = 25,2 MHz / 1 600), Bad Apple ne peut pas se décaler. Broches : es_ref.cst (hp_bck, hp_ws, hp_din, pa_en).
//  Étape 5 (rapport 15 §11) : DEUX ports USB-A, low-speed ET full-speed, « n'importe quel appareil sur n'importe quel port » :
//    0xF080  USB_PORTS    L    octet bas = port 1 (broches 41/42), octet haut = port 2 (broches 72/71) ; dans chaque octet :
//                              [0] appareil connecté, [1] full-speed, [3:2] type (0 rien, 1 clavier, 2 clé, 3 non géré ou souris),
//                              [4] prêt (clavier ou souris en scrutation / clé configurée), [5] c'est la souris (avec le type 3)
//  Un seul clavier, une seule clé, une seule souris pour les deux ports : le 2e du même type est « non géré ». Le clavier marche sur les deux
//  ports (mêmes registres 0xF000-0xF002).
//  Étape 6 (rapport 15 §18) : LECTURE DE SECTEURS d'une clé USB (protocole BOT + commandes SCSI, moteur im1es_ubot de
//  usb_host_es.v) ; la clé se voit comme un disque de secteurs de 512 octets :
//    0xF081  DSK_STAT     L    [0] prête et libre, [1] occupé, [2] erreur (dernière commande), [3] clé présente
//    0xF082  DSK_CMD      É    1 = lire le secteur DSK_LBA dans le tampon ; 2 = ÉCRIRE le tampon d'émission dans le secteur DSK_LBA (étape 8)
//    0xF083  DSK_LBA_LO   L/É  numéro de secteur, poids faible
//    0xF084  DSK_LBA_HI   L/É  numéro de secteur, poids fort
//    0xF085  DSK_DATA     L/É  L : mot du tampon de LECTURE de 256 mots pointé par DSK_PTR ; chaque lecture avance le pointeur (mot k = {octet 2k, octet 2k+1})
//                              É : mot du tampon d'ÉMISSION (autre RAM) pointé par DSK_PTR ; chaque écriture avance le pointeur (étape 8)
//    0xF086  DSK_PTR      L/É  pointeur du tampon (8 bits)
//    0xF087  DSK_SIZE_LO  L    nombre de secteurs de la clé (dernier secteur + 1), poids faible
//    0xF088  DSK_SIZE_HI  L    idem, poids fort
//    0xF089  DSK_ERR      L    {sense key, code} de la dernière commande (00 bon, 01 pas prête, 02 clé perdue, 03 STALL, 04 CSW invalide,
//                              05 commande SCSI échouée, 06 erreur USB, 07 bloc ≠ 512, 08 pas prête, 09 délai, 20 écriture non gérée, 21 hors limites)
//    0xF08A  DSK_DBG      L    débogage : état du moteur BOT
//  Les autres adresses se relisent 0x0000.
//
//  LEDs tant qu'aucun programme n'a écrit LEDS depuis le reset (« état de santé », comme LED_MODE 4 de la carte CPU) :
//    [0] clignote : la carte est configurée (quartz 27 MHz LOCAL, marche même sans la carte CPU)
//    [1] clignote : l'horloge du bus arrive (CLK de la carte CPU)
//    [2] allumée  : la carte CPU a relâché le reset (RST_N = 1)
//    [3] allumée  : cette carte est prête (RDY_N = 0)
//    [4] allumée  : un clavier USB est branché et énuméré (étape 3). (Avant : « transaction reçue » ; depuis l'étape 2 le
//        moniteur interroge l'UART en continu et cette LED restait toujours allumée : elle ne disait plus rien.)
//    [5] allumée  : au moins un paquet mal formé reçu depuis le reset (LINK_ERR ≠ 0)
//  Paramètre LED_MODE = 3 (dans im1es_top) : les 6 LEDs montrent où en est l'énumération du clavier USB (voir « LED_MODE 3 »
//  plus bas) : pour chercher une panne de câblage du clavier.
//
//  Contenu :
//    1. im1es_link    esclave du bus (réception des paquets, réponse, ACK)
//    2. im1es_core    registres de la carte + LEDs ; sans primitive Gowin (simulable tel quel)
//    2b. im1es_entrees  souris et état des touches : rapports USB → SOU_ETAT, SOU_X, SOU_Y, SOU_Z, SOU_RAP, TOUCHES (horloge du bus)
//    3. im1es_ws_off  maintient éteinte la LED RGB WS2812 (copie de im1r_ws_off)
//    3b. im1es_uart   UART 8N1 avec FIFO de réception de 16 octets (copie de im1r_uart de la carte CPU)
//    4. im1es_top     sommet pour la Tang Nano 20K (brochage : es_ref.cst) ; la PLL 48 MHz est ici
//  + usb_host_es.v (fichier à part, à ajouter au projet Gowin : im1_es.gprj le contient) : les hôtes USB low/full-speed,
//    écrits à la main (étape 5). L'ancien usb_kbd_es.v (étape 3, généré par outils/mk_es_usb.py) n'est plus utilisé.
//  + audio_es.v (idem) : la FIFO du son et l'émetteur I2S, générés par outils/mk_es_audio.py à partir de im1_ref.v.
//
//  Langage : Verilog-2001. Bancs de test : tb_link.v à la racine du dépôt (./run_tests.sh).
// =============================================================================
`timescale 1ns/1ps


// =============================================================================
// 1. Esclave du bus (rapport 15 §6)
// =============================================================================
//  Tout est pris sur le front montant de clk = l'horloge du bus. Comme la carte CPU envoie son horloge
//  INVERSÉE, ce front tombe au milieu de chaque octet envoyé par la carte CPU.
//
//    écriture : REQ = 1 pendant 3 cycles (adresse, octet haut, octet bas) → écrit le registre → ACK 2 cycles
//    lecture  : REQ = 1 pendant 1 cycle (adresse) → lit le registre → AD = octet haut (2 cycles),
//               octet bas (2 cycles), ACK = 1 pendant ces 4 cycles → relâche AD
//  Un paquet d'une autre longueur est compté dans n_err et ignoré (pas d'ACK : la carte CPU
//  s'en apercevra par son délai maximum).
module im1es_link (
    input  wire        clk,
    input  wire        rst_n,
    // ---- broches du bus (après les tampons) ----
    input  wire        req_i,
    input  wire        we_i,
    input  wire [7:0]  ad_i,
    output reg  [7:0]  ad_o,
    output reg         ad_oe,
    output reg         ack_o,
    // ---- vers les registres de la carte ----
    output reg         reg_we,            // impulsion : écrire reg_wdata à reg_addr
    output reg         reg_re,            // impulsion : lire reg_addr (reg_rdata valide 1 cycle après)
    output reg  [7:0]  reg_addr,
    output reg  [15:0] reg_wdata,
    input  wire [15:0] reg_rdata,
    output reg  [15:0] n_ok,              // transactions correctes
    output reg  [15:0] n_err,             // paquets mal formés
    output reg         act                // impulsion à chaque transaction (LED d'activité)
);
    // Registres d'entrée : chaque broche est échantillonnée UNE fois, au plus près de la broche
    reg       req_r, we_r;
    reg [7:0] ad_r;
    always @(posedge clk) begin req_r <= req_i; we_r <= we_i; ad_r <= ad_i; end

    localparam [2:0] S_IDLE = 3'd0, S_RCV = 3'd1, S_ACKW = 3'd2, S_RD = 3'd3, S_RD2 = 3'd4, S_TX = 3'd5;
    reg [2:0] st;
    reg       wr;                         // le paquet en cours est une écriture
    reg [1:0] cnt;                        // octets reçus (saturé à 3)
    reg       bad;                        // plus de 3 octets
    reg [1:0] c;                          // compteur de cycles (ACK, envoi)
    reg [7:0] lo_buf;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_IDLE; wr <= 1'b0; cnt <= 2'd0; bad <= 1'b0; c <= 2'd0; lo_buf <= 8'd0;
            ad_o <= 8'd0; ad_oe <= 1'b0; ack_o <= 1'b0;
            reg_we <= 1'b0; reg_re <= 1'b0; reg_addr <= 8'd0; reg_wdata <= 16'd0;
            n_ok <= 16'd0; n_err <= 16'd0; act <= 1'b0;
        end else begin
            reg_we <= 1'b0; reg_re <= 1'b0; act <= 1'b0;
            case (st)
                S_IDLE: if (req_r) begin                          // 1er octet = adresse
                    reg_addr <= ad_r; wr <= we_r; cnt <= 2'd1; bad <= 1'b0; st <= S_RCV;
                end
                S_RCV: begin
                    if (req_r) begin                              // octets suivants
                        if (cnt == 2'd1)      reg_wdata[15:8] <= ad_r;
                        else if (cnt == 2'd2) reg_wdata[7:0]  <= ad_r;
                        if (cnt == 2'd3) bad <= 1'b1; else cnt <= cnt + 2'd1;
                    end else begin                                // fin du paquet : on vérifie sa longueur
                        if (!bad && wr && cnt == 2'd3) begin
                            reg_we <= 1'b1; n_ok <= n_ok + 16'd1; act <= 1'b1; c <= 2'd0; st <= S_ACKW;
                        end else if (!bad && !wr && cnt == 2'd1) begin
                            reg_re <= 1'b1; n_ok <= n_ok + 16'd1; act <= 1'b1; st <= S_RD;
                        end else begin
                            n_err <= n_err + 16'd1; st <= S_IDLE;
                        end
                    end
                end
                S_ACKW: begin                                     // le registre est écrit pendant ce cycle
                    ack_o <= 1'b1; c <= c + 2'd1;
                    if (c == 2'd1) st <= S_IDLE;                  // ACK tenu 2 cycles
                end
                S_RD:  st <= S_RD2;                               // les registres préparent reg_rdata
                S_RD2: begin                                      // octet haut, 2 cycles
                    ad_o <= reg_rdata[15:8]; lo_buf <= reg_rdata[7:0]; ad_oe <= 1'b1; ack_o <= 1'b1;
                    c <= 2'd0; st <= S_TX;
                end
                S_TX: begin
                    c <= c + 2'd1;
                    if (c == 2'd1) ad_o <= lo_buf;                // octet bas, 2 cycles
                    if (c == 2'd3) begin ad_oe <= 1'b0; ack_o <= 1'b0; ad_o <= 8'd0; st <= S_IDLE; end
                end
                default: st <= S_IDLE;
            endcase
            if (st == S_IDLE) ack_o <= 1'b0;                      // fin de l'ACK d'une écriture
        end
    end
endmodule


// =============================================================================
// 2. Cœur de la carte E/S : registres + LEDs (aucune primitive Gowin)
// =============================================================================
module im1es_core #(
    parameter [15:0] ID     = 16'hE501,
    parameter        HB_BIT = 23,         // bit du compteur qui fait clignoter les LEDs 0 et 1 (≈ 1,6 Hz à 27 MHz)
    parameter        UART_CPB = 219,      // cycles d'horloge du bus par bit UART (25,2 MHz / 115 200)
    parameter        LED_MODE = 0,        // 0 : état de santé (voir l'en-tête) ; 3 : diagnostic du clavier USB (comme LED_MODE 3 de la carte CPU)
    parameter        USB_MS_TICKS = 48000, // cycles 48 MHz par ms (réduit en simulation)
    parameter        USB_POLL_MS  = 10,    // période de scrutation du clavier
    parameter        USB_BOT_TO_MS    = 5000,  // délai maximal d'une commande de clé (ms)
    parameter        USB_BOT_RETRY_MS = 100    // entre deux TEST UNIT READY d'une clé pas prête (ms)
) (
    input  wire        clk,               // horloge du bus (venue de la carte CPU)
    input  wire        rst_n,             // reset du bus, synchronisé sur clk
    input  wire        clk27,             // quartz local (seulement pour la LED 0 et la WS2812)
    input  wire        btn_s1, btn_s2,    // 1 = appuyé
    output wire [5:0]  leds,              // 1 = LED allumée (inversion dans le sommet)
    // ---- bus ----
    input  wire        req_i,
    input  wire        we_i,
    input  wire [7:0]  ad_i,
    output wire [7:0]  ad_o,
    output wire        ad_oe,
    output wire        ack_o,
    output reg         rdy_n_o,
    // ---- UART (vers le BL616 de cette carte) ----
    output wire        uart_tx,
    input  wire        uart_rx,
    // ---- hôtes USB (étapes 3 à 5) : horloge 48 MHz de la PLL de cette carte ----
    input  wire        clk_usb,
    input  wire        rst_usb_n,         // reset synchronisé sur clk_usb
    input  wire        usb_dp_i, usb_dm_i,          // port 1
    output wire        usb_dp_o, usb_dm_o, usb_oe,
    input  wire        usb2_dp_i, usb2_dm_i,        // port 2
    output wire        usb2_dp_o, usb2_dm_o, usb2_oe,

    input  wire        rst_clk_n,         // reset des horloges I2S : mise sous tension seulement (BCLK et WS ne s'arrêtent pas sur S1)
    output wire        i2s_bclk, i2s_ws, i2s_din,   // vers le MAX98357A de CETTE carte
    output wire        pa_en              // 1 = ampli allumé (SD_MODE)
);
    wire        reg_we, reg_re, act;
    wire [7:0]  reg_addr;
    wire [15:0] reg_wdata, n_ok, n_err;
    reg  [15:0] reg_rdata;
    im1es_link u_link (
        .clk(clk), .rst_n(rst_n),
        .req_i(req_i), .we_i(we_i), .ad_i(ad_i), .ad_o(ad_o), .ad_oe(ad_oe), .ack_o(ack_o),
        .reg_we(reg_we), .reg_re(reg_re), .reg_addr(reg_addr), .reg_wdata(reg_wdata), .reg_rdata(reg_rdata),
        .n_ok(n_ok), .n_err(n_err), .act(act)
    );

    // ---- prête : 16 cycles après la fin du reset ----
    reg [4:0] rdy_cnt;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin rdy_cnt <= 5'd0; rdy_n_o <= 1'b1; end
        else if (!rdy_cnt[4]) rdy_cnt <= rdy_cnt + 5'd1;
        else rdy_n_o <= 1'b0;

    // ---- UART : écrire 0xF041 envoie un octet, LIRE 0xF041 retire l'octet de la FIFO de réception ----
    // reg_re dure 1 cycle ; reg_rdata prend la valeur d'AVANT le retrait (voir le commentaire « Lecture » plus bas).
    wire       uart_ready, uart_valid;
    wire [7:0] uart_rdata;
    im1es_uart #(.CLKS_PER_BIT(UART_CPB)) u_uart (
        .clk(clk), .rst_n(rst_n),
        .tx_data(reg_wdata[7:0]), .tx_start(reg_we & (reg_addr == 8'h41)), .tx_ready(uart_ready), .tx(uart_tx),
        .rx(uart_rx), .rx_data(uart_rdata), .rx_valid(uart_valid), .rx_clear(reg_re & (reg_addr == 8'h41))
    );

    // ---- Ports USB (étape 5) : 2 hôtes low-speed / full-speed sur clk_usb (48 MHz) ----
    // Chaque port détecte la vitesse de l'appareil, l'énumère et le classe (clavier, clé, souris, autre). Un seul clavier, une seule
    // clé et une seule souris pour les deux ports (arbitres) : le 2e du même type devient « non géré ». Les événements du clavier passent
    // au domaine du bus par une poignée de main « toggle » (comme avant), un canal par port, puis dans la même FIFO de 16 mots.
    // Un 2e canal par port, avec la même poignée de main, porte les rapports entiers du clavier et de la souris (im1es_entrees).
    wire        w_k1, w_k2, w_d1, w_d2, o_k1, o_k2, o_d1, o_d2, b_k1, b_k2, b_d1, b_d2;
    wire [15:0] ev_data1, ev_data2;
    wire        ev_tgl1, ev_tgl2;
    reg         ev_ack1, ev_ack2;
    wire [3:0]  usb_step, usb_step2;
    wire [1:0]  dtype1, dtype2;
    wire        w_s1, w_s2, o_s1, o_s2, b_s1, b_s2;       // arbitre de la souris
    wire        sou1, sou2;                               // ce port a la souris
    wire [63:0] rp_data1, rp_data2;                       // rapports entiers
    wire [3:0]  rp_len1, rp_len2;                         // leur longueur
    wire        rp_sou1, rp_sou2, rp_tgl1, rp_tgl2, rp_ack1, rp_ack2;
    wire        fs1, fs2, enum1, enum2, conn1, conn2, err1, err2, idle1, idle2;
    wire        line_j = idle1;                           // diagnostic LED_MODE 3 : la ligne du port 1 est à J ou K
    wire        usb_err = err1 | err2;
    // ---- Clé USB (étape 6) : signaux des deux hôtes (seul le port qui possède la clé sert) ----
    reg  [31:0] lba_cmd;                                  // secteur de la commande en cours (domaine du bus, fixe pendant la commande)
    wire        cg1, cg2;
    reg         wr_cmd;                                   // la commande en cours est une écriture (domaine du bus, fixe pendant la commande)
    reg  [15:0] txr_q;                                    // mot lu dans le tampon d'émission (domaine USB)
    wire [7:0]  txi1, txi2;                               // lecture du tampon d'émission par chaque hôte
    wire        dp1, dr1, db1, dd1, dp2, dr2, db2, dd2;
    wire [7:0]  dc1, ds1, dc2, ds2;
    wire [31:0] dz1, dz2;
    wire        bwe1, bwe2;
    wire [7:0]  bwi1, bwi2;
    wire [15:0] bwd1, bwd2, dg1, dg2;
    im1es_uarb u_arb_k (.clk(clk_usb), .rst_n(rst_usb_n), .want1(w_k1), .want2(w_k2), .own1(o_k1), .own2(o_k2), .busy1(b_k1), .busy2(b_k2));
    im1es_uarb u_arb_d (.clk(clk_usb), .rst_n(rst_usb_n), .want1(w_d1), .want2(w_d2), .own1(o_d1), .own2(o_d2), .busy1(b_d1), .busy2(b_d2));
    im1es_uarb u_arb_s (.clk(clk_usb), .rst_n(rst_usb_n), .want1(w_s1), .want2(w_s2), .own1(o_s1), .own2(o_s2), .busy1(b_s1), .busy2(b_s2));
    im1es_uhost #(.MS_TICKS(USB_MS_TICKS), .POLL_MS(USB_POLL_MS), .BOT_TO_MS(USB_BOT_TO_MS), .BOT_RETRY_MS(USB_BOT_RETRY_MS)) u_usb1 (
        .clk(clk_usb), .rst_n(rst_usb_n),
        .dp_i(usb_dp_i), .dm_i(usb_dm_i), .dp_o(usb_dp_o), .dm_o(usb_dm_o), .oe(usb_oe),
        .want_kbd(w_k1), .want_dsk(w_d1), .own_kbd(o_k1), .own_dsk(o_d1), .busy_kbd(b_k1), .busy_dsk(b_d1),
        .want_sou(w_s1), .own_sou(o_s1), .busy_sou(b_s1),
        .ev_data(ev_data1), .ev_tgl(ev_tgl1), .ev_ack_tgl(ev_ack1),
        .rp_data(rp_data1), .rp_len(rp_len1), .rp_sou(rp_sou1), .rp_tgl(rp_tgl1), .rp_ack_tgl(rp_ack1),
        .step(usb_step), .dtype(dtype1), .sou(sou1), .fs(fs1), .enumerated(enum1), .connected(conn1), .err_seen(err1), .line_idle(idle1),
        .cmd_go(cg1), .cmd_lba(lba_cmd), .cmd_wr(wr_cmd), .txr_idx(txi1), .txr_q(txr_q),
        .dsk_present(dp1), .dsk_ready(dr1), .dsk_busy(db1), .dsk_done(dd1), .dsk_code(dc1), .dsk_sense(ds1), .dsk_size(dz1),
        .bw_we(bwe1), .bw_idx(bwi1), .bw_data(bwd1), .dsk_dbg(dg1)
    );
    im1es_uhost #(.MS_TICKS(USB_MS_TICKS), .POLL_MS(USB_POLL_MS), .BOT_TO_MS(USB_BOT_TO_MS), .BOT_RETRY_MS(USB_BOT_RETRY_MS)) u_usb2 (
        .clk(clk_usb), .rst_n(rst_usb_n),
        .dp_i(usb2_dp_i), .dm_i(usb2_dm_i), .dp_o(usb2_dp_o), .dm_o(usb2_dm_o), .oe(usb2_oe),
        .want_kbd(w_k2), .want_dsk(w_d2), .own_kbd(o_k2), .own_dsk(o_d2), .busy_kbd(b_k2), .busy_dsk(b_d2),
        .want_sou(w_s2), .own_sou(o_s2), .busy_sou(b_s2),
        .ev_data(ev_data2), .ev_tgl(ev_tgl2), .ev_ack_tgl(ev_ack2),
        .rp_data(rp_data2), .rp_len(rp_len2), .rp_sou(rp_sou2), .rp_tgl(rp_tgl2), .rp_ack_tgl(rp_ack2),
        .step(usb_step2), .dtype(dtype2), .sou(sou2), .fs(fs2), .enumerated(enum2), .connected(conn2), .err_seen(err2), .line_idle(idle2),
        .cmd_go(cg2), .cmd_lba(lba_cmd), .cmd_wr(wr_cmd), .txr_idx(txi2), .txr_q(txr_q),
        .dsk_present(dp2), .dsk_ready(dr2), .dsk_busy(db2), .dsk_done(dd2), .dsk_code(dc2), .dsk_sense(ds2), .dsk_size(dz2),
        .bw_we(bwe2), .bw_idx(bwi2), .bw_data(bwd2), .dsk_dbg(dg2)
    );

    // USB_PORTS (0xF080) : état des deux ports, enregistré sur clk_usb puis passé dans le domaine du bus (2 bascules).
    //   octet bas = port 1, octet haut = port 2 ; dans chaque octet : [0] appareil connecté, [1] full-speed, [3:2] type
    //   (0 rien, 1 clavier, 2 clé, 3 non géré ou souris), [4] prêt (clavier ou souris en scrutation / clé configurée), [5] souris
    reg [15:0] ports_u;
    reg        kbr_u;                     // un clavier est en scrutation (étape 8 ; une souris y est aussi : on l'écarte)
    reg        sor_u;                     // la souris est en scrutation
    always @(posedge clk_usb) begin
        ports_u <= {2'b00, sou2, enum2, dtype2, fs2, conn2, 2'b00, sou1, enum1, dtype1, fs1, conn1};
        kbr_u   <= ((usb_step == 4'd8) & ~sou1) | ((usb_step2 == 4'd8) & ~sou2);
        sor_u   <= ((usb_step == 4'd8) &  sou1) | ((usb_step2 == 4'd8) &  sou2);
    end
    reg [15:0] ports_s1, ports_s2;
    reg [1:0]  enum_s;                    // un clavier est prêt (sur l'un ou l'autre port)
    reg [1:0]  ev_s1, ev_s2;              // synchro des toggles
    reg  [15:0] fifo [0:15];
    reg  [3:0]  f_wr, f_rd;
    reg  [4:0]  f_n;
    reg         f_ovf;
    reg  [15:0] kbd_leds;
    wire        f_empty  = (f_n == 5'd0);
    wire        kbd_pop  = reg_re & (reg_addr == 8'h01) & ~f_empty;     // lire KBD_DATA retire UN événement
    // un événement attend s'il y a eu un toggle que nous n'avons pas encore acquitté (niveau : aucun événement perdu)
    wire        ev_new1  = (ev_s1[1] != ev_ack1);
    wire        ev_new2  = (ev_s2[1] != ev_ack2);
    wire        ev_new   = ev_new1 | ev_new2;
    wire [15:0] ev_dat   = ev_new1 ? ev_data1 : ev_data2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ev_s1 <= 2'b00; ev_s2 <= 2'b00; ev_ack1 <= 1'b0; ev_ack2 <= 1'b0; enum_s <= 2'b00;
            f_wr <= 4'd0; f_rd <= 4'd0; f_n <= 5'd0; f_ovf <= 1'b0; kbd_leds <= 16'd0;
        end else begin
            ev_s1  <= {ev_s1[0], ev_tgl1};
            ev_s2  <= {ev_s2[0], ev_tgl2};
            enum_s <= {enum_s[0], kbr_u};
            if (ev_new) begin
                // ev_data a changé avant le toggle et ne rebouge pas tant que le port n'a pas vu l'acquittement : il est stable ici.
                if (ev_new1) ev_ack1 <= ev_s1[1]; else ev_ack2 <= ev_s2[1];     // acquitte ce toggle
                if (f_n == 5'd16) f_ovf <= 1'b1;
                else begin fifo[f_wr] <= ev_dat; f_wr <= f_wr + 4'd1; end
            end
            if (kbd_pop) f_rd <= f_rd + 4'd1;
            case ({ev_new && (f_n != 5'd16), kbd_pop})
                2'b10: f_n <= f_n + 5'd1;
                2'b01: f_n <= f_n - 5'd1;
                default: ;
            endcase
            if (reg_re && reg_addr == 8'h00) f_ovf <= 1'b0;      // remis à 0 à la lecture de KBD_STATUS
            if (reg_we && reg_addr == 8'h02) kbd_leds <= reg_wdata;
        end
    end
    always @(posedge clk) begin ports_s1 <= ports_u; ports_s2 <= ports_s1; end

    // ---- Souris et état des touches (0xF003 à 0xF00F) ----
    wire [15:0] sou_etat, sou_x, sou_y, sou_z, sou_rap, touches;
    im1es_entrees u_ent (
        .clk(clk), .rst_n(rst_n),
        .rp_data1(rp_data1), .rp_len1(rp_len1), .rp_sou1(rp_sou1), .rp_tgl1(rp_tgl1), .rp_ack1(rp_ack1),
        .rp_data2(rp_data2), .rp_len2(rp_len2), .rp_sou2(rp_sou2), .rp_tgl2(rp_tgl2), .rp_ack2(rp_ack2),
        .kbd_ok(enum_s[1]), .sou_ok_u(sor_u),
        .lu_etat(reg_re & (reg_addr == 8'h03)), .mot(reg_addr[2:0]),
        .sou_etat(sou_etat), .sou_x(sou_x), .sou_y(sou_y), .sou_z(sou_z), .sou_rap(sou_rap), .touches(touches)
    );

    // =========================================================================
    // Clé USB (étape 6) : registres 0xF081 à 0xF08A, tampon d'un secteur (256 mots), passages de domaine
    //   Domaine USB (clk_usb, 48 MHz) : la couche BOT lit le secteur et remplit le tampon.
    //   Domaine du bus (clk, 25,2 MHz) : le CPU commande et relit.
    //   - commande : bascule « toggle » bus → USB (2 bascules de synchro), le secteur lba_cmd reste fixe pendant la commande ;
    //   - fin : bascule « toggle » USB → bus ; le moteur attend 32 cycles après avoir fixé le code d'erreur et la clé de détresse ;
    //   - état (présente, prête, code, sense, taille) : échantillonné sur clk_usb, puis 3 bascules et on n'accepte que deux
    //     échantillons consécutifs égaux (un mot qui change en plein passage de domaine est refusé).
    // =========================================================================
    reg         cmd_tgl_b;                                // domaine du bus
    reg  [2:0]  cmd_s;
    reg         cmd_go_u;                                 // impulsion (domaine USB)
    reg         dtgl_u;                                   // toggle de fin (domaine USB)
    reg         d_pres_u, d_rdy_u;
    reg  [7:0]  d_code_u, d_sens_u;
    reg  [31:0] d_size_u;
    reg  [15:0] d_dbg_u;
    reg         bwr_we;
    reg  [7:0]  bwr_idx;
    reg  [15:0] bwr_dat;
    assign cg1 = cmd_go_u & o_d1;
    assign cg2 = cmd_go_u & o_d2;
    always @(posedge clk_usb or negedge rst_usb_n) begin
        if (!rst_usb_n) begin
            cmd_s <= 3'b000; cmd_go_u <= 1'b0; dtgl_u <= 1'b0; d_pres_u <= 1'b0; d_rdy_u <= 1'b0; d_code_u <= 8'd0;
            d_sens_u <= 8'd0; d_size_u <= 32'd0; d_dbg_u <= 16'd0; bwr_we <= 1'b0; bwr_idx <= 8'd0; bwr_dat <= 16'd0;
        end else begin
            cmd_s    <= {cmd_s[1:0], cmd_tgl_b};
            cmd_go_u <= (cmd_s[2] != cmd_s[1]);
            d_pres_u <= o_d1 ? dp1 : o_d2 ? dp2 : 1'b0;
            d_rdy_u  <= o_d1 ? dr1 : o_d2 ? dr2 : 1'b0;
            d_code_u <= o_d1 ? dc1 : o_d2 ? dc2 : 8'd0;
            d_sens_u <= o_d1 ? ds1 : o_d2 ? ds2 : 8'd0;
            d_size_u <= o_d1 ? dz1 : o_d2 ? dz2 : 32'd0;
            d_dbg_u  <= o_d1 ? dg1 : o_d2 ? dg2 : 16'd0;
            if (o_d1 ? dd1 : o_d2 ? dd2 : 1'b0) dtgl_u <= ~dtgl_u;
            bwr_we   <= o_d1 ? bwe1 : o_d2 ? bwe2 : 1'b0;
            bwr_idx  <= o_d1 ? bwi1 : bwi2;
            bwr_dat  <= o_d1 ? bwd1 : bwd2;
        end
    end
    // tampon de secteur : écriture sur clk_usb, lecture synchrone sur clk (RAM à deux horloges : BSRAM)
    reg [15:0] sbuf [0:255];
    always @(posedge clk_usb) if (bwr_we) sbuf[bwr_idx] <= bwr_dat;
    reg  [7:0]  dptr;                                     // pointeur de lecture (DSK_DATA / DSK_PTR)
    reg  [15:0] ram_q;
    always @(posedge clk) ram_q <= sbuf[dptr];
    // tampon d'émission (étape 8) : le CPU y écrit les 256 mots du secteur à écrire (DSK_DATA en écriture, pointeur DSK_PTR),
    // le moteur BOT du port qui possède la clé le lit sur clk_usb (RAM à deux horloges, lecture synchrone : BSRAM)
    reg [15:0] tbufw [0:255];
    wire       txw_we = reg_we && (reg_addr == 8'h85);
    always @(posedge clk) if (txw_we) tbufw[dptr] <= reg_wdata;
    always @(posedge clk_usb) txr_q <= tbufw[o_d1 ? txi1 : txi2];
    // état venu du domaine USB
    reg  [49:0] dk_s1, dk_s2, dk_s3, dk_q;
    reg  [2:0]  dtg_s;
    reg  [15:0] dbg_s1, dbg_s2;
    wire [49:0] dk_u = {d_pres_u, d_rdy_u, d_code_u, d_sens_u, d_size_u};
    wire        dk_pres  = dk_q[49];
    wire        dk_ready = dk_q[48];
    wire [7:0]  dk_code  = dk_q[47:40];
    wire [7:0]  dk_sens  = dk_q[39:32];
    wire [31:0] dk_size  = dk_q[31:0];
    reg         cmd_pend;                                 // une lecture est en cours
    reg  [31:0] dsk_lba;                                  // secteur demandé par le CPU
    reg  [15:0] dsk_err;                                  // {sense key, code} de la dernière commande
    reg  [7:0]  hold_code, hold_sens;                     // dernier code non nul vu pendant la commande (clé perdue en cours)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cmd_tgl_b <= 1'b0; lba_cmd <= 32'd0; dk_s1 <= 50'd0; dk_s2 <= 50'd0; dk_s3 <= 50'd0; dk_q <= 50'd0;
            dtg_s <= 3'b000; dbg_s1 <= 16'd0; dbg_s2 <= 16'd0; cmd_pend <= 1'b0; dsk_lba <= 32'd0; dsk_err <= 16'd0;
            hold_code <= 8'd0; hold_sens <= 8'd0; dptr <= 8'd0; wr_cmd <= 1'b0;
        end else begin
            dk_s1 <= dk_u; dk_s2 <= dk_s1; dk_s3 <= dk_s2;
            if (dk_s2 == dk_s3) dk_q <= dk_s3;
            dtg_s  <= {dtg_s[1:0], dtgl_u};
            dbg_s1 <= d_dbg_u; dbg_s2 <= dbg_s1;
            if (reg_we && reg_addr == 8'h83) dsk_lba[15:0]  <= reg_wdata;
            if (reg_we && reg_addr == 8'h84) dsk_lba[31:16] <= reg_wdata;
            if (reg_we && reg_addr == 8'h86) dptr <= reg_wdata[7:0];
            else if ((reg_re || reg_we) && reg_addr == 8'h85) dptr <= dptr + 8'd1;
            if (reg_we && reg_addr == 8'h82 && !cmd_pend) begin
                if (reg_wdata[7:0] == 8'd1 || reg_wdata[7:0] == 8'd2) begin   // 1 : lire le secteur dsk_lba ; 2 : écrire le tampon d'émission dedans
                    if (!dk_ready)                dsk_err <= 16'h0001;  // clé absente ou pas prête
                    else if (dsk_lba >= dk_size)  dsk_err <= 16'h0021;  // hors limites
                    else begin
                        lba_cmd <= dsk_lba; wr_cmd <= reg_wdata[1]; cmd_tgl_b <= ~cmd_tgl_b; cmd_pend <= 1'b1; dsk_err <= 16'h0000;
                        hold_code <= 8'd0; hold_sens <= 8'd0;
                    end
                end else dsk_err <= 16'h0020;                           // autres commandes : pas gérées
            end
            if (cmd_pend) begin
                if (dk_code != 8'd0) begin hold_code <= dk_code; hold_sens <= dk_sens; end
                if (dtg_s[2] != dtg_s[1]) begin                         // le moteur a fini
                    cmd_pend <= 1'b0; dsk_err <= {dk_sens, dk_code};
                end else if (!dk_ready) begin                           // clé perdue / erreur grave : on garde la cause si on l'a vue
                    cmd_pend <= 1'b0;
                    dsk_err <= {hold_sens, (dk_code != 8'd0) ? dk_code : (hold_code != 8'd0) ? hold_code : 8'h02};
                end
            end
        end
    end

    // ---- Son (étape 4) : le même module que la carte CPU, sur l'horloge du bus ----
    // AUD_CTRL (0xF070) / AUD_DATA (0xF071) : écritures ; AUD_STAT (0xF072) : sa lecture efface les drapeaux [15:14]
    // (reg_rdata prend la valeur d'AVANT l'effacement, comme pour le retrait d'un octet de l'UART).
    wire [7:0]  aud_ctrl_q;
    wire [15:0] aud_stat_q;
    im1es_audio u_audio (
        .clk(clk), .rst_clk_n(rst_clk_n), .rst_n(rst_n),
        .ctrl_we(reg_we & (reg_addr == 8'h70)), .ctrl_wdata(reg_wdata[7:0]),
        .data_we(reg_we & (reg_addr == 8'h71)), .data_wdata(reg_wdata),
        .stat_re(reg_re & (reg_addr == 8'h72)),
        .ctrl_q(aud_ctrl_q), .stat_q(aud_stat_q),
        .bclk(i2s_bclk), .ws(i2s_ws), .din(i2s_din), .pa_en(pa_en)
    );

    // ---- registres ----
    reg [5:0]  leds_reg;
    reg        leds_set;                  // un programme a écrit LEDS depuis le reset
    reg [15:0] test_reg;
    reg [1:0]  b1_s, b2_s;                // synchronisation des boutons
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            leds_reg <= 6'd0; leds_set <= 1'b0; test_reg <= 16'd0; b1_s <= 2'b00; b2_s <= 2'b00;
        end else begin
            b1_s <= {b1_s[0], btn_s1}; b2_s <= {b2_s[0], btn_s2};
            if (reg_we) case (reg_addr)
                8'h30: begin leds_reg <= reg_wdata[5:0]; leds_set <= 1'b1; end
                8'h90: test_reg <= reg_wdata;
                default: ;
            endcase
        end
    end
    // Lecture : reg_rdata est prêt le cycle qui suit l'impulsion reg_re (l'esclave l'attend).
    // Quand une lecture a un effet (UART_DATA 0xF041 retire l'octet de la FIFO, SOU_ETAT 0xF003 remet les appuis à 0…), reg_rdata est
    // pris sur le MÊME front que cet effet, donc il contient la valeur d'avant (et l'esclave le lit 1 cycle plus tard).
    always @(posedge clk) begin
        case (reg_addr)
            8'h00: reg_rdata <= {13'd0, f_ovf, enum_s[1], ~f_empty};   // KBD_STATUS
            8'h01: reg_rdata <= f_empty ? 16'h0000 : fifo[f_rd];       // KBD_DATA (valeur d'AVANT le retrait)
            8'h02: reg_rdata <= kbd_leds;
            8'h03: reg_rdata <= sou_etat;                               // SOU_ETAT (valeur d'AVANT la remise à 0 des appuis)
            8'h04: reg_rdata <= sou_x;
            8'h05: reg_rdata <= sou_y;
            8'h06: reg_rdata <= sou_z;
            8'h07: reg_rdata <= sou_rap;
            8'h08, 8'h09, 8'h0A, 8'h0B, 8'h0C, 8'h0D, 8'h0E, 8'h0F:
                   reg_rdata <= touches;                                // TOUCHES, mot reg_addr[2:0]
            8'h30: reg_rdata <= {10'd0, leds_reg};
            8'h31: reg_rdata <= {14'd0, b2_s[1], b1_s[1]};
            8'h40: reg_rdata <= {14'd0, uart_ready, uart_valid};
            8'h41: reg_rdata <= {8'd0, uart_rdata};
            8'h70: reg_rdata <= {8'd0, aud_ctrl_q};                     // AUD_CTRL
            8'h72: reg_rdata <= aud_stat_q;                             // AUD_STAT (valeur d'AVANT l'effacement des drapeaux)
            8'h80: reg_rdata <= ports_s2;                               // USB_PORTS (étape 5)
            8'h81: reg_rdata <= {12'd0, dk_pres, (dsk_err[7:0] != 8'd0), cmd_pend, dk_ready & ~cmd_pend};   // DSK_STAT
            8'h83: reg_rdata <= dsk_lba[15:0];
            8'h84: reg_rdata <= dsk_lba[31:16];
            8'h85: reg_rdata <= ram_q;                                  // DSK_DATA (valeur d'AVANT l'incrément du pointeur)
            8'h86: reg_rdata <= {8'd0, dptr};
            8'h87: reg_rdata <= dk_size[15:0];
            8'h88: reg_rdata <= dk_size[31:16];
            8'h89: reg_rdata <= dsk_err;
            8'h8A: reg_rdata <= dbg_s2;
            8'h90: reg_rdata <= test_reg;
            8'h91: reg_rdata <= ID;
            8'h92: reg_rdata <= n_ok;
            8'h93: reg_rdata <= n_err;
            default: reg_rdata <= 16'h0000;
        endcase
    end

    // ---- LEDs ----
    reg [HB_BIT:0] hb27 = 0;              // quartz local : jamais remis à 0
    always @(posedge clk27) hb27 <= hb27 + 1'b1;
    reg [HB_BIT:0] hbb = 0;               // horloge du bus : jamais remis à 0 (montre qu'elle arrive)
    always @(posedge clk) hbb <= hbb + 1'b1;
    wire [5:0] health = {n_err != 16'd0, enum_s[1], ~rdy_n_o, rst_n, hbb[HB_BIT], hb27[HB_BIT]};
    // LED_MODE 3 : où en est l'énumération du clavier ? Drapeaux « collants » (restent allumés une fois l'étape atteinte,
    // même brièvement), pris dans le domaine du bus à partir des signaux du domaine USB (via une double bascule) :
    //   [0] l'hôte USB est sorti du reset (PLL 48 MHz verrouillée et RST_N = 1)
    //   [1] la ligne a été vue à l'état J au moins une fois (un clavier low-speed est branché : D- tirée à 3,3 V)
    //   [2] J resté stable 100 ms : le reset du bus commence (étape 1)    [3] reset du bus terminé (étape 2)
    //   [4] clavier énuméré (étape 8)
    //   [5] la ligne a QUITTÉ l'état J pendant l'attente de connexion (parasites, mauvais contact)
    reg [1:0] lj_s, ru_s;
    reg [3:0] st_s1, st_s2;
    reg       j_seen, s_conn, s_rst, s_enum, j_glitch;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin
            lj_s <= 2'b00; ru_s <= 2'b00; st_s1 <= 4'd0; st_s2 <= 4'd0;
            j_seen <= 1'b0; s_conn <= 1'b0; s_rst <= 1'b0; s_enum <= 1'b0; j_glitch <= 1'b0;
        end else begin
            lj_s <= {lj_s[0], line_j}; ru_s <= {ru_s[0], rst_usb_n};
            st_s1 <= usb_step; st_s2 <= st_s1;
            if (lj_s[1]) j_seen <= 1'b1;
            if (st_s2 >= 4'd1) s_conn <= 1'b1;
            if (st_s2 >= 4'd2) s_rst  <= 1'b1;
            if (st_s2 >= 4'd8) s_enum <= 1'b1;
            if (j_seen && !s_conn && !lj_s[1]) j_glitch <= 1'b1;
        end
    wire [5:0] usb_diag = {j_glitch, s_enum, s_rst, s_conn, j_seen, ru_s[1]};
    assign leds = (LED_MODE == 3) ? usb_diag : (leds_set ? leds_reg : health);
endmodule


// =============================================================================
// 2b. Souris et état des touches (contrat : rapport 01 d'Irchystem)
// =============================================================================
//  Reçoit les rapports entiers du clavier et de la souris (8 octets, octet 0 dans [7:0]), un canal par port USB, par la même poignée de
//  main « toggle » que les événements du clavier : la bascule est synchronisée (2 bascules), et tant qu'elle diffère de l'acquittement il y
//  a un rapport à prendre. Le port ne touche pas à ses 8 octets avant l'acquittement : chaque rapport est pris une fois, et une seule.
//  Un rapport par cycle ; si les deux ports en ont un en même temps, le port 2 attend un cycle.
//
//  Souris : octet 0 = boutons, octets 1, 2 et 3 = dx, dy et molette, signés sur 8 bits, ajoutés à trois compteurs de 16 bits. Sans
//  octet 3 (rapport de 3 octets), le port met 0 à sa place : SOU_Z ne bouge pas. SOU_RAP garde la longueur et l'octet 3 du dernier rapport.
//  Clavier : on garde le rapport tel quel (modificateurs + 6 codes) et chaque mot de la carte de 128 bits est calculé à la lecture :
//  il faut 56 bascules au lieu de 128, et un rapport change toute la carte d'un seul coup.
module im1es_entrees (
    input  wire        clk,               // horloge du bus
    input  wire        rst_n,
    // ---- rapports des deux ports (domaine clk_usb) ----
    input  wire [63:0] rp_data1, rp_data2,
    input  wire [3:0]  rp_len1, rp_len2,  // longueur du rapport en octets
    input  wire        rp_sou1, rp_sou2,  // 1 : rapport de la souris, 0 : du clavier
    input  wire        rp_tgl1, rp_tgl2,
    output reg         rp_ack1, rp_ack2,
    // ---- état ----
    input  wire        kbd_ok,            // un clavier est prêt (déjà synchronisé)
    input  wire        sou_ok_u,          // la souris est prête (domaine clk_usb)
    // ---- registres ----
    input  wire        lu_etat,           // impulsion : le CPU lit SOU_ETAT
    input  wire [2:0]  mot,               // mot de TOUCHES demandé
    output wire [15:0] sou_etat,
    output reg  [15:0] sou_x, sou_y, sou_z,
    output wire [15:0] sou_rap,
    output wire [15:0] touches
);
    reg  [1:0]  s1, s2, ok_s;
    wire        nv1 = (s1[1] != rp_ack1);
    wire        nv2 = (s2[1] != rp_ack2) & ~nv1;
    wire [63:0] rp     = nv1 ? rp_data1 : rp_data2;
    wire        rp_sou = nv1 ? rp_sou1  : rp_sou2;
    wire        nv_sou = (nv1 | nv2) &  rp_sou;
    wire        nv_kbd = (nv1 | nv2) & ~rp_sou;

    reg         sou_ok;
    reg  [2:0]  btn, appui;               // boutons enfoncés ; appuis (0 → 1) depuis la dernière lecture
    reg  [3:0]  rap_n;                    // dernier rapport de la souris : longueur, octet 3
    reg  [7:0]  rap_z;
    reg  [7:0]  modif;                    // dernier rapport du clavier
    reg  [47:0] codes;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1 <= 2'b00; s2 <= 2'b00; ok_s <= 2'b00; rp_ack1 <= 1'b0; rp_ack2 <= 1'b0; sou_ok <= 1'b0;
            btn <= 3'd0; appui <= 3'd0; sou_x <= 16'd0; sou_y <= 16'd0; sou_z <= 16'd0; rap_n <= 4'd0; rap_z <= 8'd0; modif <= 8'd0; codes <= 48'd0;
        end else begin
            s1 <= {s1[0], rp_tgl1}; s2 <= {s2[0], rp_tgl2}; ok_s <= {ok_s[0], sou_ok_u};
            if (nv1) rp_ack1 <= s1[1];
            if (nv2) rp_ack2 <= s2[1];
            // souris
            sou_ok <= ok_s[1];
            if (nv_sou) begin
                sou_x <= sou_x + {{8{rp[15]}}, rp[15:8]};
                sou_y <= sou_y + {{8{rp[23]}}, rp[23:16]};
                sou_z <= sou_z + {{8{rp[31]}}, rp[31:24]};
            end
            // pas de souris : SOU_ETAT = SOU_RAP = 0, un vieil appui ne revient pas
            if (!ok_s[1]) begin btn <= 3'd0; appui <= 3'd0; rap_n <= 4'd0; rap_z <= 8'd0; end
            else begin
                if (nv_sou) begin btn <= rp[2:0]; rap_n <= nv1 ? rp_len1 : rp_len2; rap_z <= rp[31:24]; end
                // un appui qui arrive au cycle même de la lecture reste pour la lecture suivante
                appui <= (lu_etat ? 3'd0 : appui) | (nv_sou ? (rp[2:0] & ~btn) : 3'd0);
            end
            // clavier
            if (!kbd_ok)     begin modif <= 8'd0;    codes <= 48'd0;     end
            else if (nv_kbd) begin modif <= rp[7:0]; codes <= rp[63:16]; end
        end
    end
    assign sou_etat = {7'd0, sou_ok, 1'b0, appui, 1'b0, btn};
    assign sou_rap  = {rap_z, 4'd0, rap_n};

    // Bits du mot m allumés par le code c. Les codes 0 à 3 (pas de touche, erreurs) ne comptent pas ; 0x80 et plus ne sont dans aucun mot.
    function [15:0] bits_de;
        input [7:0] c;
        input [2:0] m;
        bits_de = (c[7:4] == {1'b0, m} && c[7:2] != 6'd0) ? (16'h0001 << c[3:0]) : 16'h0000;
    endfunction
    assign touches = (mot == 3'd7) ? {8'd0, modif}                      // 0x70 à 0x7F : ce sont les modificateurs qui y sont
                   : bits_de(codes[7:0],   mot) | bits_de(codes[15:8],  mot) | bits_de(codes[23:16], mot)
                   | bits_de(codes[31:24], mot) | bits_de(codes[39:32], mot) | bits_de(codes[47:40], mot);
endmodule


// =============================================================================
// 3. LED RGB WS2812 de la carte (broche 79) maintenue éteinte
// =============================================================================
//  Copie de im1r_ws_off (im1_ref.v), sur le quartz local 27 MHz : un bit dure 31 cycles = 1,15 µs,
//  un « 0 » = 10 cycles à 1 (0,37 µs) puis 21 à 0 (0,78 µs), dans le gabarit WS2812/WS2812B.
module im1es_ws_off (
    input  wire clk,
    output reg  dout
);
    reg [15:0] idle = 16'd0;
    reg        sending = 1'b0;
    reg [4:0]  sub = 5'd0;
    reg [4:0]  nb = 5'd0;
    initial dout = 1'b0;
    always @(posedge clk)
        if (!sending) begin
            dout <= 1'b0;
            idle <= idle + 16'd1;
            if (idle == 16'hFFFF) begin sending <= 1'b1; sub <= 5'd0; nb <= 5'd0; end
        end else begin
            dout <= (sub < 5'd10);
            if (sub == 5'd30) begin
                sub <= 5'd0;
                if (nb == 5'd23) sending <= 1'b0; else nb <= nb + 5'd1;
            end else sub <= sub + 5'd1;
        end
endmodule


// =============================================================================
// 3b. UART 8N1 + FIFO de réception de 16 octets (copie exacte de im1r_uart de im1_ref.v)
// =============================================================================
module im1es_uart #(
    parameter CLKS_PER_BIT = 219
) (
    input  wire       clk,
    input  wire       rst_n,
    // émission
    input  wire [7:0] tx_data,
    input  wire       tx_start,     // impulsion : envoyer tx_data (ignoré si occupé)
    output wire       tx_ready,     // 1 = émetteur libre
    output reg        tx,
    // réception
    input  wire       rx,
    output wire [7:0] rx_data,      // octet en tête de la FIFO de réception
    output wire       rx_valid,     // 1 = la FIFO contient au moins un octet
    input  wire       rx_clear      // impulsion : octet lu par le CPU (le retire de la FIFO)
);
    // ---------------- Émetteur ----------------
    reg [9:0]  tx_sh;                 // {stop, data[7:0], start}
    reg [3:0]  tx_bits;               // bits restant à envoyer
    reg [15:0] tx_cnt;
    assign tx_ready = (tx_bits == 4'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx <= 1'b1; tx_sh <= 10'h3FF; tx_bits <= 4'd0; tx_cnt <= 16'd0;
        end else if (tx_bits == 4'd0) begin
            tx <= 1'b1;
            if (tx_start) begin
                tx_sh   <= {1'b1, tx_data, 1'b0};
                tx_bits <= 4'd10;
                tx_cnt  <= 16'd0;
            end
        end else begin
            tx <= tx_sh[0];
            if (tx_cnt == CLKS_PER_BIT - 1) begin
                tx_cnt  <= 16'd0;
                tx_sh   <= {1'b1, tx_sh[9:1]};
                tx_bits <= tx_bits - 4'd1;
            end else
                tx_cnt <= tx_cnt + 16'd1;
        end
    end

    // ---------------- Récepteur ----------------
    reg [1:0]  rx_s;                  // synchroniseur 2 bascules (entrée externe)
    reg [1:0]  rx_st;                 // 0 attente, 1 bit de start, 2 données, 3 stop
    reg [15:0] rx_cnt;
    reg [2:0]  rx_bit;
    reg [7:0]  rx_sh;
    localparam R_IDLE = 2'd0, R_START = 2'd1, R_DATA = 2'd2, R_STOP = 2'd3;
    // FIFO de réception de 16 octets : un terminal qui COLLE du texte envoie les octets
    // à cadence maximale, plus vite que le moniteur ne les traite (écho écran + UART).
    reg [7:0]  rf [0:15];
    reg [3:0]  rf_wr, rf_rd;
    reg [4:0]  rf_n;
    assign rx_valid = (rf_n != 5'd0);
    assign rx_data  = rf[rf_rd];
    wire       rf_push = (rx_st == R_STOP) && (rx_cnt == CLKS_PER_BIT - 1) && rx_s[1] && (rf_n != 5'd16);
    wire       rf_pop  = rx_clear && (rf_n != 5'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_s <= 2'b11; rx_st <= R_IDLE; rx_cnt <= 16'd0; rx_bit <= 3'd0;
            rx_sh <= 8'd0; rf_wr <= 4'd0; rf_rd <= 4'd0; rf_n <= 5'd0;
        end else begin
            rx_s <= {rx_s[0], rx};
            if (rf_push) begin rf[rf_wr] <= rx_sh; rf_wr <= rf_wr + 4'd1; end
            if (rf_pop)  rf_rd <= rf_rd + 4'd1;
            case ({rf_push, rf_pop})
                2'b10:   rf_n <= rf_n + 5'd1;
                2'b01:   rf_n <= rf_n - 5'd1;
                default: ;
            endcase
            case (rx_st)
            R_IDLE: if (!rx_s[1]) begin rx_st <= R_START; rx_cnt <= 16'd0; end
            R_START:                          // vérifie le start au milieu du bit
                if (rx_cnt == (CLKS_PER_BIT/2) - 1) begin
                    rx_cnt <= 16'd0;
                    if (!rx_s[1]) begin rx_st <= R_DATA; rx_bit <= 3'd0; end
                    else rx_st <= R_IDLE;     // parasite
                end else rx_cnt <= rx_cnt + 16'd1;
            R_DATA:
                if (rx_cnt == CLKS_PER_BIT - 1) begin
                    rx_cnt <= 16'd0;
                    rx_sh  <= {rx_s[1], rx_sh[7:1]};     // LSB en premier
                    if (rx_bit == 3'd7) rx_st <= R_STOP;
                    rx_bit <= rx_bit + 3'd1;
                end else rx_cnt <= rx_cnt + 16'd1;
            default:                          // R_STOP
                if (rx_cnt == CLKS_PER_BIT - 1) begin
                    rx_st <= R_IDLE;
                end else rx_cnt <= rx_cnt + 16'd1;
            endcase
        end
    end
endmodule


// =============================================================================
// 4. Sommet pour la Tang Nano 20K de la carte E/S (brochage : es_ref.cst)
// =============================================================================
module im1es_top #(
    parameter LED_MODE     = 0,           // 0 : état de santé ; 3 : diagnostic du clavier USB (voir im1es_core)
    parameter USB_MS_TICKS = 48000,       // cycles 48 MHz par ms (réduit en simulation)
    parameter USB_POLL_MS  = 10,          // période de scrutation du clavier
    parameter USB_BOT_TO_MS    = 5000,    // délai maximal d'une commande de clé (ms)
    parameter USB_BOT_RETRY_MS = 100      // entre deux TEST UNIT READY d'une clé pas prête (ms)
) (
    input  wire       clk27,              // quartz 27 MHz de CETTE carte (broche 4)
    input  wire       s1,                 // boutons de cette carte (actifs à l'état haut) : lisibles en 0xF031
    input  wire       s2,
    output wire [5:0] led_n,              // LEDs actives à l'état bas
    output wire       ws2812,             // LED RGB : maintenue éteinte
    // ---- bus (rapport 15 §5.3) ----
    input  wire       bus_clk,            // broche 77 (GCLKT_1) : horloge du bus
    input  wire       bus_rst_n,          // broche 73
    input  wire       bus_we,             // broche 74
    inout  wire [7:0] bus_ad,             // broches 75, 27, 28, 25, 26, 29, 30, 31
    input  wire       bus_req,            // broche 80
    output wire       bus_ack,            // broche 86
    output wire       bus_rdy_n,          // broche 48
    // ---- UART via le BL616 de cette carte (câble USB-C = port série du Mac) ----
    output wire       uart_tx,            // broche 69
    input  wire       uart_rx,            // broche 70
    // ---- ports USB-A (étapes 3 à 5) : 2 × 15 kΩ vers GND sur chaque port ----
    inout  wire       usb_dp,             // port 1 : broche 41
    inout  wire       usb_dm,             // port 1 : broche 42
    inout  wire       usb2_dp,            // port 2 : broche 72
    inout  wire       usb2_dm,            // port 2 : broche 71
    // ---- son (étape 4) : l'ampli MAX98357A et le haut-parleur de CETTE carte ----
    output wire       hp_bck,             // broche 56
    output wire       hp_ws,              // broche 55
    output wire       hp_din,             // broche 54
    output wire       pa_en               // broche 51 : 1 = ampli allumé
);
    // Reset : assertion asynchrone (RST_N = 0), relâchement synchrone sur l'horloge du bus.
    // Sans carte CPU, RST_N est tiré vers le bas (es_ref.cst) : la carte reste en reset.
    reg [1:0] rs;
    always @(posedge bus_clk or negedge bus_rst_n)
        if (!bus_rst_n) rs <= 2'b00; else rs <= {rs[0], 1'b1};

    // ---------------- PLL : 48 MHz pour les hôtes USB (étape 5) ----------------
    // 27 MHz ÷ 9 = 3 MHz (PFD) × 16 = 48 MHz ; VCO = 48 × 16 = 768 MHz (le même VCO que la PLL 12 MHz de l'étape 3).
    // Full-speed = 4 cycles par bit, low-speed = 32. Le 48 MHz ne peut pas venir des 25,2 MHz du bus (PFD trop bas).
    wire clk_usb, lock2;
`ifdef IM1_SIM
    // Simulation : horloge 48 MHz libre, « verrouillée » au bout de 1 µs (pas de primitive Gowin dans les bancs)
    reg clk_usb_r = 1'b0, lock_r = 1'b0;
    always #10.41667 clk_usb_r = ~clk_usb_r;
    initial #1000 lock_r = 1'b1;
    assign clk_usb = clk_usb_r;
    assign lock2   = lock_r;
`else
    rPLL pll_usb (
        .CLKOUT(clk_usb), .LOCK(lock2), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clk27), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    defparam pll_usb.FCLKIN = "27";
    defparam pll_usb.DYN_IDIV_SEL = "false";
    defparam pll_usb.IDIV_SEL = 8;   // ÷9 : 27/9 = 3 MHz (PFD)
    defparam pll_usb.DYN_FBDIV_SEL = "false";
    defparam pll_usb.FBDIV_SEL = 15; // ×16 : 48 MHz en sortie
    defparam pll_usb.DYN_ODIV_SEL = "false";
    defparam pll_usb.ODIV_SEL = 16;  // VCO = 48 x 16 = 768 MHz
    defparam pll_usb.PSDA_SEL = "0000";
    defparam pll_usb.DYN_DA_EN = "true";
    defparam pll_usb.DUTYDA_SEL = "1000";
    defparam pll_usb.CLKOUT_FT_DIR = 1'b1;
    defparam pll_usb.CLKOUTP_FT_DIR = 1'b1;
    defparam pll_usb.CLKOUT_DLY_STEP = 0;
    defparam pll_usb.CLKOUTP_DLY_STEP = 0;
    defparam pll_usb.CLKFB_SEL = "internal";
    defparam pll_usb.CLKOUT_BYPASS = "false";
    defparam pll_usb.CLKOUTP_BYPASS = "false";
    defparam pll_usb.CLKOUTD_BYPASS = "false";
    defparam pll_usb.DYN_SDIV_SEL = 2;
    defparam pll_usb.CLKOUTD_SRC = "CLKOUT";
    defparam pll_usb.CLKOUTD3_SRC = "CLKOUT";
    defparam pll_usb.DEVICE = "GW2AR-18C";
`endif
    // Reset du domaine USB : PLL verrouillée ET carte CPU hors reset (RST_N = 1). Relâchement synchrone sur clk_usb.
    // Sans carte CPU, RST_N est tiré vers le bas : l'hôte USB reste en reset. Un reset de la carte CPU (S1) relance
    // aussi l'énumération du clavier, comme avant.
    wire usb_ok = lock2 & bus_rst_n;
    reg [1:0] ru;
    always @(posedge clk_usb or negedge usb_ok)
        if (!usb_ok) ru <= 2'b00; else ru <= {ru[0], 1'b1};

    // Horloges I2S : reset de mise sous tension seulement (comme la carte CPU, où seule la PLL les remet à 0) : BCLK et WS
    // tournent en permanence dès que l'horloge du bus arrive, même pendant un appui sur S1 de la carte CPU ; c'est PA_EN
    // (remis à 0 par le reset du bus) qui éteint l'ampli. La datasheet interdit d'arrêter BCLK tant que l'ampli est allumé.
    reg [3:0] por = 4'd0;
    always @(posedge bus_clk) if (!por[3]) por <= por + 4'd1;

    wire [5:0] leds;
    wire [7:0] ad_o;
    wire       ad_oe;
    wire       dp_o, dm_o, usb_oe;
    wire       dp2_o, dm2_o, usb2_oe;
    im1es_core #(.LED_MODE(LED_MODE), .USB_MS_TICKS(USB_MS_TICKS), .USB_POLL_MS(USB_POLL_MS), .USB_BOT_TO_MS(USB_BOT_TO_MS), .USB_BOT_RETRY_MS(USB_BOT_RETRY_MS)) u_core (
        .clk(bus_clk), .rst_n(rs[1]), .clk27(clk27), .btn_s1(s1), .btn_s2(s2), .leds(leds),
        .req_i(bus_req), .we_i(bus_we), .ad_i(bus_ad), .ad_o(ad_o), .ad_oe(ad_oe),
        .ack_o(bus_ack), .rdy_n_o(bus_rdy_n),
        .uart_tx(uart_tx), .uart_rx(uart_rx),
        .clk_usb(clk_usb), .rst_usb_n(ru[1]),
        .usb_dp_i(usb_dp), .usb_dm_i(usb_dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(usb_oe),
        .usb2_dp_i(usb2_dp), .usb2_dm_i(usb2_dm), .usb2_dp_o(dp2_o), .usb2_dm_o(dm2_o), .usb2_oe(usb2_oe),
        .rst_clk_n(por[3]), .i2s_bclk(hp_bck), .i2s_ws(hp_ws), .i2s_din(hp_din), .pa_en(pa_en)
    );
    assign bus_ad = ad_oe ? ad_o : 8'bz;
    assign usb_dp = usb_oe ? dp_o : 1'bz;    // l'hôte parle, ou relâche la ligne
    assign usb_dm = usb_oe ? dm_o : 1'bz;
    assign usb2_dp = usb2_oe ? dp2_o : 1'bz;
    assign usb2_dm = usb2_oe ? dm2_o : 1'bz;
    assign led_n  = ~leds;
    im1es_ws_off u_ws (.clk(clk27), .dout(ws2812));
`ifdef IM1_SIM
    // Modèle des tirages internes de es_ref.cst
    pulldown (bus_req);
    pulldown (bus_rst_n);
    // les 2 × 15 kΩ du connecteur USB-A vers la masse (faibles : un clavier branché les domine)
    assign (weak0, highz1) usb_dp = 1'b0;
    assign (weak0, highz1) usb_dm = 1'b0;
    assign (weak0, highz1) usb2_dp = 1'b0;
    assign (weak0, highz1) usb2_dm = 1'b0;
`endif
endmodule
