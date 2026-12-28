// =============================================================================
//  IM-1 — CARTE GRAPHIQUE : la GÉOMÉTRIE 3D (rapport 16 §10.3, §11.1, §11.2 ; étape 7)
// =============================================================================
//  Module im1gfx_geo (domaine clk_core, reset du BUS). Il exécute les quatre commandes 0x11-0x14 :
//     SET_MATRIX (0x11, 13 mots) : m00 m01 m02 m10 m11 m12 m20 m21 m22 (Q2.14 signés) puis tx ty tz (16 bits signés) ;
//     SET_VIEW   (0x12,  6 mots) : cx cy (S12.4) f (bits [9:0]) K (16 bits) NEAR (bits [14:0]) ;
//     VERTEX     (0x13,  5 mots) : p = n (0-255), x y z (16 bits signés), couleur RGB565 ;
//     TRI        (0x14,  2 mots) : p = i0, puis {i1[15:8], i2[7:0]}.
//  et rend, pour chaque TRI dont les 3 entrées du cache sont valides, devant le plan proche et dans le format S12.4, la
//  commande TRI_2D COMPLÈTE (13 mots : 0x1000, puis x0 y0 z0 c0, x1 y1 z1 c1, x2 y2 z2 c2 ; x, y = S12.4 sur 16 bits, z = 16 bits
//  non signé, c = RGB565), que le moteur exécute comme un TRI_2D ordinaire (il fait ensuite D = 0 et la face arrière, R26-R27).
//
//  INTERFACE (tout en clk_core ; poignée de main valid/ready : un mot est transféré au front où valid = 1 ET ready = 1) :
//     rst_n     reset du BUS (remet matrice, vue ; relance le balayage du cache, voir 3.)
//     in_valid, in_ready, in_data[15:0]
//               les mots des commandes 0x11-0x14, EN-TÊTE COMPRIS, un par un, dans l'ordre (le moteur lit sa FIFO et ne donne
//               ici que ces quatre codes ; un autre code est ignoré : l'en-tête seul est avalé). in_ready ne dépend que de
//               l'état interne (jamais de in_valid) : 0 pendant un calcul, pendant l'émission d'un TRI_2D et pendant le
//               balayage qui suit un reset.
//     out_valid, out_ready, out_data[15:0]
//               le flux TRI_2D : 13 mots d'affilée pour chaque TRI accepté (out_data tient tant que out_ready = 0).
//     rej_cache impulsion d'un cycle : un TRI vient d'être rejeté PAR LE CACHE (GFX_REJ + 1, R26). Aucun mot n'est émis.
//     busy      1 pendant qu'une commande est en cours dans le module (après son en-tête, jusqu'à son dernier mot émis).
//               N'inclut PAS le balayage d'après reset : une commande qui attend est dans la FIFO du moteur, qui est « non vide ».
//  Ce que le moteur doit faire pour le brancher : aiguiller les mots des codes 0x11-0x14 vers in_*, attendre in_ready pour
//  chaque mot ; recopier out_* comme s'il lisait un TRI_2D (0x10) dans sa FIFO : il exécute le triangle, PUIS seulement il
//  lit la commande suivante (le module n'accepte l'en-tête suivant qu'après le dernier mot émis) ; GFX_STAT[1] =
//  moteur occupé OU busy ; GFX_REJ += (rejets du moteur) + rej_cache ; reset du bus → rst_n.
//
//  1. LARGEURS. Matrice m·· 16 bits signés ; t·· 16 ; produit m·x 32 bits ; somme des trois produits + 8 192 sur 34 bits
//     signés (R24) ; xe, ye, ze 16 bits signés (sat16) ; xe·f 26 bits signés (|xe·f| < 2^25) ; numérateur de qx, qy
//     |xe·f|·16 + (ze >> 1) sur 29 bits (≤ 536 363 007 < 2^29) ; diviseur ze sur 15 bits (ze ≥ 1) ; reste 15 bits, 16 bits
//     pendant le pas ; quotient 29 bits ; xs = cx ± q sur 31 bits signés (exact), « hors format » = xs hors de 16 bits signés ;
//     zs 16 bits non signé.
//  2. CACHE : une mémoire de 1 024 mots de 18 bits (UN bloc BSRAM) = 256 entrées × 4 mots : mot 0 = xs, mot 1 = ys, mot 2 =
//     zs (16 bits), mot 3 = {drapeau[1:0], couleur} avec drapeau 00 = devant et dans le format, 01 = derrière (ze ≤ NEAR) ou
//     invalide (R22), 10 = hors format. Un VERTEX « derrière » n'écrit que le mot 3 (les autres ne servent jamais : le TRI qui
//     l'utilise est rejeté). Le TRI ne lit que le mot 3 des trois entrées pour décider, puis les 12 mots pour émettre.
//  3. RESET (R22) : le reset du bus remet matrice, translation, vue (cx = cy = 0, f = 256, K = 256, NEAR = 1, §6.2) et lance un
//     BALAYAGE de 256 cycles qui écrit « invalide » (drapeau 01) dans le mot 3 des 256 entrées ; in_ready reste à 0 pendant
//     ce balayage (3,4 µs à 74,25 MHz ; la commande qui arrive attend dans la FIFO du moteur). C'est équivalent à « 256
//     drapeaux valide remis à 0 » du modèle, mais coûte 0 bascule au lieu de ≈ 256 bascules + 256 décodeurs.
//  4. CALCUL d'un VERTEX (1 multiplieur 18 × 18 signé en pipeline + 1 diviseur séquentiel décalage-soustraction, 1 bit par cycle,
//     signe traité à l'extérieur : div_sequentielle du modèle) : 9 produits m·x (cc 0-8), 3 sommes arrondies et saturées,
//     test « derrière » (ze ≤ NEAR, comparaison signée), xe·f et ye·f, puis 29 pas (qx), 29 pas (qy), 16 pas (zs) ou zs = 65 535
//     sans division si K ≥ ze (R28), puis l'écriture du mot 3.
//  5. COÛT MESURÉ (cycles de clk_core, de l'en-tête accepté à l'en-tête suivant acceptable, sortie toujours prête) :
//     SET_MATRIX 13, SET_VIEW 6, VERTEX derrière le plan proche 19, VERTEX projeté 99 (83 si K ≥ ze : pas de division de zs),
//     TRI rejeté par le cache 6, TRI accepté 19 (dont les 13 mots de TRI_2D). Après un reset : 256 cycles de balayage.
//  6. Lecture du cache : elle tourne TOUJOURS (aucun « clock enable » sur le BSRAM) ; quand la sortie bloque, on relit la même
//     adresse (ra_q), donc rien ne dépend de la façon dont l'outil de synthèse réalise la lecture retenue.
//  Écarts au modèle (gfx_model.py) : aucun sur ce qui est visible (flux TRI_2D, rejets) ; seul le cache est plus étroit (xs, ys,
//  zs d'un sommet « hors format » ne sont pas gardés exacts : le modèle les garde mais le TRI qui les utilise est rejeté).
//
//  7. LINE_V (0x1F, 2 mots : {0x1F, i0} puis {i1, i2} ; Irchystem, rapport 04 §2 ; 0x1F et pas 0x17 : rapport 17 §5). Mêmes états que TRI (S_TRI1, S_CHK, S_EMIT), drapeau lv.
//     Une LIGNE = deux entrées du cache, A = ti0 puis B = ti1 : ligne 1 = (i0, i1), puis, si i2 ≠ i1 (numéros, lvp), ligne 2 = (i1, i2) : les
//     numéros sont DÉCALÉS (ti0 ← ti1, ti1 ← ti2) et la ligne 2 refait le même chemin (adresses du cache de TRI inchangées : aucune logique de
//     plus sur ce chemin). Pour chaque ligne : S_CHK lit le mot 3 de A et de B (3 cycles) ; un drapeau ≠ 00 (invalide, derrière,
//     hors format) → rej_cache (GFX_REJ + 1), rien n'est émis, on passe à la ligne 2 ou on finit ; sinon le flux de LIGNE est émis : 0x1000
//     (en-tête, rien à garder), puis xA >> 4, yA >> 4, cA, xB >> 4, yB >> 4 (décalage ARITHMÉTIQUE du S12.4 : le pixel qui contient le sommet ;
//     cA = couleur de A, mot 3 sans le drapeau ; le mot 2 (zs) n'est pas lu). Le moteur range ces 5 mots comme les paramètres d'un LINE
//     (x0 y0 x1 y1 couleur) et trace avec le traceur de LINE (aucun second traceur) ; il revient prendre la ligne 2 après le trait.
//     Pendant le trait de la ligne 1, le module vérifie déjà la ligne 2 et attend avec son en-tête (out_valid = 1, out_ready = 0).
//     TRI ne change pas (lv = 0 : mêmes adresses, mêmes cycles).
// =============================================================================
`timescale 1ns/1ps

module im1gfx_geo (
    input  wire        clk,            // clk_core
    input  wire        rst_n,          // reset du BUS
    input  wire        in_valid,
    output wire        in_ready,
    input  wire [15:0] in_data,
    output wire        out_valid,
    input  wire        out_ready,
    output wire [15:0] out_data,
    output wire        rej_cache,
    output wire        busy
);
    // ---- états ----
    localparam [3:0] S_SWEEP = 4'd0, S_IDLE = 4'd1, S_MAT = 4'd2, S_VIEW = 4'd3, S_VTX = 4'd4, S_TRI1 = 4'd5,
                     S_CALC = 4'd6, S_CHK = 4'd7, S_EMIT = 4'd8;
    // sous-phases du calcul d'un VERTEX
    localparam [2:0] P_MUL = 3'd0, P_DIV = 3'd1, P_FIN = 3'd2, P_WZ = 3'd3, P_WC = 3'd4;

    reg  [3:0]  st;
    reg  [2:0]  ph;
    reg  [4:0]  cc;                    // compteur du calcul (multiplications)
    reg  [3:0]  cnt;                   // mot en cours d'une commande
    reg  [7:0]  sw;                    // balayage du cache après reset

    // ---- état du moteur 3D : matrice, vue (chaînes à décalage : pas de décodeur d'écriture) ----
    reg  [143:0] mch;                  // m0 = mch[15:0] … m8 = mch[143:128]
    reg  [47:0]  tch;                  // t0 = tch[15:0], t1, t2
    reg  [79:0]  wch;                  // cx, cy, f, K, NEAR (16 bits chacun ; f = [9:0], NEAR = [14:0] utilisés)
    wire [15:0]  cx = wch[15:0];
    wire [15:0]  cy = wch[31:16];
    wire [9:0]   fo = wch[41:32];
    wire [15:0]  kk = wch[63:48];
    wire [14:0]  nr = wch[78:64];

    // ---- sommet en cours ----
    reg  [47:0]  vch;                  // x, y, z (v0 = x au départ ; la chaîne tourne pendant les 9 produits)
    reg  [15:0]  vc;                   // couleur
    reg  [7:0]   vn;                   // numéro dans le cache
    reg  [47:0]  ech;                  // xe, ye, ze (e0 = xe)
    reg          behind;               // ze ≤ NEAR
    reg          sx, sy;               // signes de xe·f, ye·f
    reg  [24:0]  ax, ay;               // |xe·f|, |ye·f|
    reg          hx, hy;               // xs, ys hors format
    reg  [1:0]   dw;                   // division en cours : 0 = qx, 1 = qy, 2 = zs

    // ---- multiplieur : 18 × 18 signé, entrées et sortie enregistrées (bloc MULT18X18) ----
    reg  signed [17:0] ma, mb;
    reg  signed [31:0] mp;             // produit : 16 × 16 bits signés tient sur 32 bits
    reg  signed [33:0] acc;            // somme de trois produits + 8 192 : 34 bits signés (R24)

    // ---- diviseur séquentiel ----
    reg  [14:0]  dr;                   // reste
    reg  [28:0]  nq;                   // numérateur qui sort par le haut, quotient qui entre par le bas
    reg  [4:0]   dcnt;

    // ---- TRI ----
    reg  [7:0]   ti0, ti1, ti2;
    reg  [1:0]   ck;
    reg          bad;
    reg          rej_q;
    reg          ov;                   // sortie TRI_2D
    reg  [15:0]  od;
    reg  [3:0]   ik;                   // numéro du mot du cache (0-11) à lire
    reg          s1v;                  // rdq contient un mot à sortir
    // ---- LINE_V (7.) ----
    localparam [7:0] C_LINE_V = 8'h1F;  // code de LINE_V (le même que dans moteur_gfx.v)
    reg          lv;                   // la commande en cours est LINE_V (0 : TRI)
    reg          lvp;                  // LINE_V : la ligne 2 (i1 → i2) reste à faire (i2 ≠ i1 ; toujours 0 pour TRI)
    wire         chk_fin = lv ? (ck == 2'd2) : (ck == 2'd3);            // S_CHK : dernier drapeau dans rdq (2 sommets ou 3)

    // ---- mémoire du cache : 1 024 × 18, une écriture, une lecture synchrone ----
    reg  [17:0]  cache [0:1023];
    reg  [17:0]  rdq;
    reg          wr_en;
    reg  [9:0]   wr_a;
    reg  [17:0]  wr_d;
    reg  [9:0]   ra_q;                 // adresse lue au cycle précédent
    reg  [9:0]   ra;

    wire in_acc  = in_valid & in_ready;
    assign in_ready = (st == S_IDLE) | (st == S_MAT) | (st == S_VIEW) | (st == S_VTX) | (st == S_TRI1);
    wire adv     = ~ov | out_ready;    // l'étage de sortie peut avancer (valable en S_EMIT)

    assign out_valid = ov;
    assign out_data  = od;
    assign rej_cache = rej_q;
    assign busy      = (st != S_IDLE) & (st != S_SWEEP);

    // ---- calculs combinatoires ----
    wire signed [15:0] ze = ech[47:32];
    wire signed [16:0] ze17   = {ze[15], ze};
    wire signed [16:0] near17 = {2'b00, nr};
    wire        ze_derriere = (ze17 <= near17);
    wire        k_ge_ze = ({1'b0, kk} >= {2'b00, ze[14:0]});

    // somme de la rangée terminée : sat16( (acc >> 14) + t0 )
    wire [19:0] sh   = acc[33:14];
    wire [20:0] rsum = {sh[19], sh} + {{5{tch[15]}}, tch[15:0]};
    wire        rovf = (rsum[20:15] != {6{rsum[15]}});                    // hors de 16 bits signés
    wire [15:0] rsat = rovf ? {rsum[20], {15{~rsum[20]}}} : rsum[15:0];  // sat16 : 0x7FFF ou 0x8000

    // valeur absolue du produit xe·f ou ye·f (26 bits signés)
    wire signed [25:0] pn = mp[25:0];
    wire [25:0] pabs = pn[25] ? -pn : pn;

    // quotient de la division finie → xs, ys (31 bits signés exacts)
    wire signed [30:0] cxe = {{15{cx[15]}}, cx};
    wire signed [30:0] cye = {{15{cy[15]}}, cy};
    wire signed [30:0] qq  = {2'b00, nq};
    // un seul additionneur pour xs = cx + qx (qx = ±q selon sx) et ys = cy − qy (qy = ±q selon sy)
    wire signed [30:0] xyb = (dw == 2'd0) ? cxe : cye;
    wire        xysub = (dw == 2'd0) ? sx : ~sy;
    wire signed [30:0] xyf = xysub ? (xyb - qq) : (xyb + qq);
    wire        xy_hors = (xyf[30:15] != {16{xyf[15]}});

    // pas du diviseur
    wire [15:0] rr   = {dr, nq[28]};
    wire [16:0] rrd  = {1'b0, rr} - {2'b00, ze[14:0]};           // un seul soustracteur : retenue = (rr < ze)
    wire        ge   = ~rrd[16];
    wire [15:0] rrs  = rrd[15:0];

    // numérateurs des divisions : |n|·16 + (ze >> 1)
    wire [28:0] num  = {(ph == P_FIN) ? ay : ax, 4'b0000} + {15'd0, ze[14:1]};     // qx au 1er chargement (cc = 15), qy ensuite (P_FIN)

    wire [1:0]  flag_w = behind ? 2'b01 : ((hx | hy) ? 2'b10 : 2'b00);

    // ---- accès au cache (combinatoire : adresses, écriture, lecture) ----
    reg [7:0] ti_ck, ti_ik;
    always @* begin
        ti_ck = (ck == 2'd0) ? ti0 : (ck == 2'd1) ? ti1 : ti2;
        ti_ik = (ik[3:2] == 2'd0) ? ti0 : (ik[3:2] == 2'd1) ? ti1 : ti2;
        wr_en = 1'b0; wr_a = 10'd0; wr_d = 18'd0;
        if (st == S_SWEEP) begin
            wr_en = 1'b1; wr_a = {sw, 2'b11}; wr_d = {2'b01, 16'h0000};
        end else if (st == S_CALC) begin
            case (ph)
                P_FIN: begin
                    wr_en = 1'b1;
                    wr_a  = {vn, dw};
                    wr_d  = (dw == 2'd0) ? {2'b00, xyf[15:0]} : (dw == 2'd1) ? {2'b00, xyf[15:0]} : {2'b00, nq[15:0]};
                end
                P_WZ:  begin wr_en = 1'b1; wr_a = {vn, 2'd2}; wr_d = 18'h0FFFF; end
                P_WC:  begin wr_en = 1'b1; wr_a = {vn, 2'd3}; wr_d = {flag_w, vc}; end
                default: ;
            endcase
        end
        // lecture
        // La lecture tourne TOUJOURS (pas de « clock enable » sur le BSRAM) ; pour retenir un mot quand la sortie bloque
        // (adv = 0), on relit la MÊME adresse que le cycle précédent (ra_q) : rdq ne change pas.
        ra = 10'd0;
        if (st == S_CHK)                                   // drapeaux (mot 3), puis 1er mot du 1er sommet (LINE_V : 2 sommets)
            ra = chk_fin ? {ti0, 2'd0} : {ti_ck, 2'd3};
        else if (st == S_EMIT)
            ra = adv ? {ti_ik, ik[1:0]} : ra_q;
    end

    always @(posedge clk) begin
        if (wr_en) cache[wr_a] <= wr_d;
        rdq  <= cache[ra];
        ra_q <= ra;
    end

    // ---- machine à états ----
    always @(posedge clk) begin
        rej_q <= 1'b0;
        // multiplieur : toujours en marche (3 étages : opérandes, produit, cumul)
        mp <= ma * mb;
        if (!rst_n) begin
            st   <= S_SWEEP;
            sw   <= 8'd0;
            ov   <= 1'b0;
            mch  <= {16'd16384, 16'd0, 16'd0, 16'd0, 16'd16384, 16'd0, 16'd0, 16'd0, 16'd16384};   // identité Q2.14
            tch  <= 48'd0;
            wch  <= {16'd1, 16'd256, 16'd256, 16'd0, 16'd0};                                         // NEAR 1, K 256, f 256, cy 0, cx 0
        end else begin
            case (st)
                S_SWEEP: begin
                    sw <= sw + 8'd1;
                    if (sw == 8'd255) st <= S_IDLE;
                end
                S_IDLE: if (in_acc) begin
                    cnt <= 4'd0;
                    case (in_data[15:8])
                        8'h11: st <= S_MAT;
                        8'h12: st <= S_VIEW;
                        8'h13: begin st <= S_VTX; vn <= in_data[7:0]; end
                        8'h14: begin st <= S_TRI1; ti0 <= in_data[7:0]; lv <= 1'b0; end
                        C_LINE_V: begin st <= S_TRI1; ti0 <= in_data[7:0]; lv <= 1'b1; end          // LINE_V (7.)
                        default: ;
                    endcase
                end
                S_MAT: if (in_acc) begin
                    tch <= {in_data, tch[47:16]};
                    mch <= {tch[15:0], mch[143:16]};
                    cnt <= cnt + 4'd1;
                    if (cnt == 4'd11) st <= S_IDLE;
                end
                S_VIEW: if (in_acc) begin
                    wch <= {in_data, wch[79:16]};
                    cnt <= cnt + 4'd1;
                    if (cnt == 4'd4) st <= S_IDLE;
                end
                S_VTX: if (in_acc) begin
                    cnt <= cnt + 4'd1;
                    if (cnt == 4'd3) begin
                        vc <= in_data;
                        st <= S_CALC; ph <= P_MUL; cc <= 5'd0; behind <= 1'b0; hx <= 1'b0; hy <= 1'b0;
                    end else
                        vch <= {in_data, vch[47:16]};
                end
                S_TRI1: if (in_acc) begin
                    ti1 <= in_data[15:8]; ti2 <= in_data[7:0];
                    ck <= 2'd0; bad <= 1'b0; lvp <= lv & (in_data[15:8] != in_data[7:0]); st <= S_CHK;
                end
                S_CALC: begin
                    case (ph)
                        P_MUL: begin
                            cc <= cc + 5'd1;
                            if (cc <= 5'd8) begin                     // 9 produits m·x : opérandes, les deux chaînes tournent
                                ma  <= {{2{mch[15]}}, mch[15:0]};
                                mb  <= {{2{vch[15]}}, vch[15:0]};
                                mch <= {mch[15:0], mch[143:16]};
                                vch <= {vch[15:0], vch[47:16]};
                            end
                            if (cc >= 5'd2 && cc <= 5'd10)           // cumul (+ 8 192 au 1er produit de chaque rangée)
                                acc <= ((cc == 5'd2 || cc == 5'd5 || cc == 5'd8) ? 34'sd8192 : acc) + mp;
                            if (cc == 5'd5 || cc == 5'd8 || cc == 5'd11) begin   // rangée terminée
                                ech <= {rsat, ech[47:16]};
                                tch <= {tch[15:0], tch[47:16]};
                            end
                            if (cc == 5'd12) begin
                                ma <= {{2{ech[15]}}, ech[15:0]};      // xe · f
                                mb <= {8'd0, fo};
                                if (ze_derriere) begin behind <= 1'b1; ph <= P_WC; end
                            end
                            if (cc == 5'd13) ma <= {{2{ech[31]}}, ech[31:16]};   // ye · f
                            if (cc == 5'd14) begin sx <= pn[25]; ax <= pabs[24:0]; end
                            if (cc == 5'd15) begin
                                sy <= pn[25]; ay <= pabs[24:0];
                                nq <= num; dr <= 15'd0; dcnt <= 5'd28; dw <= 2'd0; ph <= P_DIV;
                            end
                        end
                        P_DIV: begin                                  // un bit de quotient par cycle
                            dr  <= ge ? rrs[14:0] : rr[14:0];
                            nq  <= {nq[27:0], ge};
                            if (dcnt == 5'd0) ph <= P_FIN; else dcnt <= dcnt - 5'd1;
                        end
                        P_FIN: begin                                  // quotient prêt dans nq ; écriture du mot dw
                            case (dw)
                                2'd0: begin
                                    hx <= xy_hors;
                                    nq <= num; dr <= 15'd0; dcnt <= 5'd28; dw <= 2'd1; ph <= P_DIV;
                                end
                                2'd1: begin
                                    hy <= xy_hors;
                                    if (k_ge_ze) ph <= P_WZ;          // K ≥ ze : zs = 65 535 sans division (R28)
                                    else begin
                                        nq <= 29'd0; dr <= kk[14:0]; dcnt <= 5'd15; dw <= 2'd2; ph <= P_DIV;
                                    end
                                end
                                default: ph <= P_WC;
                            endcase
                        end
                        P_WZ: ph <= P_WC;
                        P_WC: st <= S_IDLE;
                        default: ph <= P_MUL;
                    endcase
                end
                S_CHK: begin                                          // drapeaux des 3 entrées (LINE_V : 2) (mot 3), puis rejet ou émission
                    ck <= ck + 2'd1;
                    if (ck == 2'd1)                          bad <= (rdq[17:16] != 2'b00);
                    else if (ck == 2'd2 && !lv)              bad <= bad | (rdq[17:16] != 2'b00);
                    if (chk_fin) begin
                        if (bad | (rdq[17:16] != 2'b00)) begin
                            rej_q <= 1'b1;
                            if (lvp) begin                                                  // LINE_V : ligne 1 rejetée, reste la ligne 2
                                ti0 <= ti1; ti1 <= ti2; lvp <= 1'b0; ck <= 2'd0;
                            end else st <= S_IDLE;
                        end else begin
                            ov <= 1'b1; od <= 16'h1000; ik <= 4'd1; s1v <= 1'b1; st <= S_EMIT;   // 1re lecture déjà lancée (ra = {ti0, 0})
                        end
                    end
                end
                S_EMIT: if (adv) begin
                    ov  <= s1v;
                    // LINE_V : mots 0 et 1 (xs, ys : ra_q[1] = 0) → pixel = décalage arithmétique de 4 ; mot 3 = couleur (sans drapeau)
                    od  <= (lv & ~ra_q[1]) ? {{4{rdq[15]}}, rdq[15:4]} : rdq[15:0];
                    if (ik != (lv ? 4'd6 : 4'd12)) begin                  // LINE_V : A0 A1 A3 B0 B1 (ik 0, 1, 3, 4, 5 : le mot 2 n'est pas lu)
                        ik  <= ik + ((lv && ik == 4'd1) ? 4'd2 : 4'd1);
                        s1v <= 1'b1;
                    end else begin
                        s1v <= 1'b0;
                        if (!s1v) begin
                            if (lvp) begin                                              // LINE_V : la ligne 2 (i1 → i2)
                                ti0 <= ti1; ti1 <= ti2; lvp <= 1'b0; ck <= 2'd0; st <= S_CHK;
                            end else st <= S_IDLE;
                        end
                    end
                end
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule
