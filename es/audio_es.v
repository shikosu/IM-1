// =============================================================================
//  audio_es.v : FIFO du son + émetteur I2S pour la CARTE E/S (rapport 15, étape 4)
// =============================================================================
//  FICHIER GÉNÉRÉ par outils/mk_es_audio.py à partir de im1_ref.v (section 7b) : NE PAS L'ÉDITER ICI.
//  Seul le nom change (im1r_audio -> im1es_audio) ; le code est celui qui marche sur la carte CPU. Corriger
//  im1_ref.v, puis relancer : python3 outils/mk_es_audio.py
// =============================================================================
`timescale 1ns/1ps

// =============================================================================
// 7b. Son : FIFO de 1 024 mots + émetteur I2S vers le MAX98357A (rapport 09)
// =============================================================================
//  Échantillons : 8 bits NON signés (0x80 = silence), 2 par mot, octet HAUT joué en premier.
//  Cadence : BCLK = 25,2 MHz / (2 × HALF) = 504 kHz ; 32 BCLK par trame (16 bits gauche +
//            16 bits droite) → LRCLK = fs = 15 750 Hz. Le MAX98357A accepte BCLK = 32 × fs et
//            la plage « 16 kHz » (15 750 Hz en est à −1,6 %). 15 750 / 30 = 525 échantillons
//            par image à 30 img/s, et 15 750 / 60 = 262,5 par balayage : son et image viennent du
//            même quartz, ils ne dérivent jamais l'un par rapport à l'autre.
//  Format I2S (Philips) : WS change 1 BCLK avant le bit de poids fort ; DIN change sur le front
//  descendant de BCLK, l'ampli le lit sur le front montant ; WS = 0 : voie gauche.
//  Le même échantillon part sur les deux voies (l'ampli joue G ou (G+D)/2 selon SD_MODE).
//
//  BCLK et WS tournent EN PERMANENCE dès que la PLL vidéo est verrouillée (rst_clk_n) : la
//  datasheet interdit de les arrêter tant que l'ampli est allumé. C'est PA_EN (relié à
//  SD_MODE de l'ampli) qui allume / éteint l'ampli ; il vaut 0 au reset.
//
//  Registres (vus par le CPU) :
//    AUD_CTRL  L/É : [0] PLAY (la FIFO se vide au rythme de fs), [1] AMP (= PA_EN),
//                    [6:4] VOL = atténuation en décalage (0 = plein volume, chaque pas = ÷2),
//                    [7] en écriture : 1 = VIDER la FIFO (pas mémorisé, se lit 0)
//    AUD_DATA  É   : ajoute un mot = 2 échantillons (ignoré si la FIFO est pleine → drapeau)
//    AUD_STAT  L   : [10:0] mots dans la FIFO (0 … 1024), [14] débordement, [15] sous-débit
//                    (PLAY = 1 et FIFO vide au moment de jouer) ; [15:14] remis à 0 à la lecture
module im1es_audio #(
    parameter HALF = 25                 // demi-période de BCLK en cycles (25,2 MHz / 50 = 504 kHz)
) (
    input  wire        clk,
    input  wire        rst_clk_n,       // horloges I2S : PLL seulement (ne s'arrêtent pas sur S1)
    input  wire        rst_n,           // FIFO et registres : reset du CPU
    input  wire        ctrl_we,
    input  wire [7:0]  ctrl_wdata,
    input  wire        data_we,
    input  wire [15:0] data_wdata,
    input  wire        stat_re,         // lecture de AUD_STAT : efface les drapeaux
    output wire [7:0]  ctrl_q,
    output wire [15:0] stat_q,
    output reg         bclk,
    output reg         ws,
    output reg         din,
    output wire        pa_en
);
    // ---------------- Registres de contrôle ----------------
    reg       play, amp;
    reg [2:0] vol;
    assign ctrl_q = {1'b0, vol, 2'b00, amp, play};
    assign pa_en  = amp;

    // ---------------- FIFO : 1 bloc BSRAM (1 024 × 16), écriture CPU / lecture I2S ----------------
    reg  [15:0] fmem [0:1023];
    reg  [9:0]  wr_ptr, rd_ptr;
    reg  [10:0] level;
    reg  [15:0] fq;
    always @(posedge clk) if (data_we && level != 11'd1024) fmem[wr_ptr] <= data_wdata;
    always @(posedge clk) fq <= fmem[rd_ptr];           // lecture synchrone : 1 cycle de retard

    reg         udf, ovf;
    assign stat_q = {udf, ovf, 3'b000, level};

    // ---------------- Générateur I2S (domaine rst_clk_n) ----------------
    reg  [5:0]  div;
    reg  [4:0]  slot;                   // période de BCLK en cours : 0-15 gauche, 16-31 droite
    reg  [15:0] cur;                    // échantillon signé en cours d'émission
    wire        tick = (div == HALF - 1);
    wire        fall = tick & bclk;     // BCLK va passer de 1 à 0 : nouvelle période
    wire [4:0]  s_nx = slot + 5'd1;
    // (déclarés ici, avant leur premier emploi : les iverilog récents refusent un fil utilisé avant sa déclaration)
    reg  [7:0]  nxt8;                   // prochain échantillon, 8 bits non signé
    wire [15:0] nxt_s = {~nxt8[7], nxt8[6:0], 8'h00};    // → signé 16 bits
    wire [15:0] nxt16 = $signed(nxt_s) >>> vol;
    always @(posedge clk or negedge rst_clk_n) begin
        if (!rst_clk_n) begin
            div <= 6'd0; bclk <= 1'b0; slot <= 5'd31; ws <= 1'b0; din <= 1'b0;
        end else begin
            div <= tick ? 6'd0 : div + 6'd1;
            if (tick) bclk <= ~bclk;
            if (fall) begin
                slot <= s_nx;
                ws   <= (s_nx >= 5'd15) && (s_nx <= 5'd30);
                din  <= (s_nx == 5'd0) ? nxt16[15] : cur[~s_nx[3:0]];   // bit 15 - (s mod 16)
            end
        end
    end
    // ev8 / ev16 : un cycle par trame, aux périodes 8 et 16 (bien avant le début de la trame suivante)
    wire ev8  = fall && (s_nx == 5'd8);
    wire ev16 = fall && (s_nx == 5'd16);

    // ---------------- Choix de l'échantillon suivant (domaine rst_n) ----------------
    reg  [15:0] word;                   // mot sorti de la FIFO
    reg         half;                   // 1 = l'octet bas de « word » reste à jouer
    reg         got;                    // 1 = « word » vient d'être sorti pour cette trame
    reg  [1:0]  pop_st;                 // 0 rien, 1-2 : lecture de la FIFO en cours
    wire        flush = ctrl_we & ctrl_wdata[7];
    wire        pop_now = (pop_st == 2'd2);
    wire        push = data_we && level != 11'd1024;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            play <= 1'b0; amp <= 1'b0; vol <= 3'd0;
            wr_ptr <= 10'd0; rd_ptr <= 10'd0; level <= 11'd0;
            udf <= 1'b0; ovf <= 1'b0;
            word <= 16'h8080; half <= 1'b0; got <= 1'b0; pop_st <= 2'd0; nxt8 <= 8'h80;
        end else begin
            if (ctrl_we) begin play <= ctrl_wdata[0]; amp <= ctrl_wdata[1]; vol <= ctrl_wdata[6:4]; end
            if (stat_re) begin udf <= 1'b0; ovf <= 1'b0; end
            if (data_we && level == 11'd1024) ovf <= 1'b1;
            if (flush) begin
                rd_ptr <= wr_ptr; level <= 11'd0; half <= 1'b0; got <= 1'b0; pop_st <= 2'd0;
            end else begin
                if (push) wr_ptr <= wr_ptr + 10'd1;
                // période 8 : faut-il un nouveau mot ?
                if (ev8) begin
                    got <= 1'b0;
                    if (!half && play && level != 11'd0) pop_st <= 2'd1;
                end else if (pop_st == 2'd1) pop_st <= 2'd2;   // fq est maintenant à jour
                else if (pop_now) begin
                    pop_st <= 2'd0; word <= fq; got <= 1'b1; rd_ptr <= rd_ptr + 10'd1;
                end
                case ({push, pop_now})
                    2'b10: level <= level + 11'd1;
                    2'b01: level <= level - 11'd1;
                    default: ;
                endcase
                // période 16 : on fixe l'échantillon de la trame suivante
                if (ev16) begin
                    if (half) begin nxt8 <= word[7:0]; half <= 1'b0; end
                    else if (got) begin nxt8 <= word[15:8]; half <= 1'b1; end
                    else begin nxt8 <= 8'h80; if (play) udf <= 1'b1; end
                end
            end
        end
    end

    // l'échantillon choisi devient « cur » au début de la trame (période 0)
    always @(posedge clk or negedge rst_clk_n)
        if (!rst_clk_n) cur <= 16'h0000;
        else if (fall && s_nx == 5'd0) cur <= nxt16;
endmodule
