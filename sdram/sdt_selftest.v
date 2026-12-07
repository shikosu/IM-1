// =============================================================================
//  sdt_selftest.v : auto-test de la SDRAM sur la carte (phase M3, rapport 08 §6)
// =============================================================================
//  Branché sur im1r_sdram à la place du CPU. Il fait, en boucle :
//    0. attente de l'initialisation, puis CALIBRATION de la lecture (rd_extra = 0, 1, 2, 3 :
//       lesquels relisent correctement 8 mots connus ?) et choix du réglage du milieu ;
//    1. F1 : écrit tout l'espace avec un motif A (LFSR 16 bits mélangé à l'adresse), V1 : relit et compare ;
//    2. F2 : écrit le motif inverse ~A par-dessus, V2 : relit (chaque cellule a tenu un 0 et un 1) ;
//    3. F3 : écrit un motif B (autre graine, change à chaque passage), ATTEND RET_CYC cycles sans aucun accès
//       (le rafraîchissement seul garde les données : 60 s par défaut), V3 : relit.
//  Après CHAQUE balayage, une ligne de 67 caractères sort sur l'UART (115 200 bauds, 8N1) :
//
//      SDRAM V1 P=0001 E=0000 A=000000 X=0000 G=0000 R=07-09 W=06-08 D=0
//             |    |       |       |       |       |       |       |       +- rd_extra choisi
//             |    |       |       |       |       |       +- latence écriture min-max (cycles, hexa)
//             |    |       |       |       |       +- latence lecture min-max (cycles, hexa)
//             |    |       |       |       +- valeur lue à la 1re erreur ; X = valeur attendue
//             |    |       |       +- adresse (mot de 16 bits) de la 1re erreur
//             |    |       +- nombre d'erreurs depuis le début (saturé à FFFF)
//             |    +- passages terminés sans interruption
//             +- F1 V1 F2 V2 F3 V3 = balayage ; CA = calibration (P = masque des rd_extra qui marchent, D = choix)
//
//  LEDs (allumées = 1 ici ; le sommet les inverse) :
//      [0] init_done   [1] bat à chaque fin de balayage   [2] une erreur a été vue (reste allumée)
//      [3] attente de rétention en cours   [4] au moins un passage complet sans erreur   [5] calibration réussie
//
//  Latence : nombre de cycles entre l'impulsion `req` (comprise) et busy = 0 (c'est le temps pendant lequel
//  un CPU aurait à attendre). Aucune primitive Gowin ici : ce module se simule avec Icarus.
// =============================================================================
module sdt_selftest #(
    parameter integer ADDR_BITS = 22,                    // 22 = les 8 Mo en entier ; moins = test rapide (simulation)
    parameter integer RET_CYC   = 1_512_000_000,         // attente de rétention : 60 s à 25,2 MHz
    parameter integer UART_CPB  = 219,                   // 25,2 MHz / 115 200 bauds
    parameter integer CAL_WORDS = 8
) (
    input  wire        clk,
    input  wire        rst_n,
    // ---- vers im1r_sdram ----
    output reg         req,
    output reg         req_we,
    output reg  [21:0] req_addr,
    output reg  [15:0] req_wdata,
    input  wire        busy,
    input  wire [15:0] rdata,
    input  wire        init_done,
    output reg  [1:0]  rd_extra,
    // ---- vers la carte ----
    output reg  [5:0]  leds,
    output wire        uart_tx
);
    localparam [21:0] LAST = (22'd1 << ADDR_BITS) - 22'd1;

    // ---------------- Émetteur UART ----------------
    reg  [7:0] u_data;
    reg        u_start;
    wire       u_ready;
    sdt_uart_tx #(.CLKS_PER_BIT(UART_CPB)) u_tx (.clk(clk), .rst_n(rst_n), .data(u_data), .start(u_start),
                                                 .ready(u_ready), .tx(uart_tx));

    // ---------------- Port mémoire : une requête, attendre la fin, mesurer la latence ----------------
    reg         m_go, m_we;
    reg  [21:0] m_addr;
    reg  [15:0] m_wdata;
    reg         m_done;
    reg  [15:0] m_rd;
    reg  [7:0]  m_lat;
    reg  [1:0]  m_st;
    reg  [7:0]  m_cnt;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            req <= 1'b0; req_we <= 1'b0; req_addr <= 22'd0; req_wdata <= 16'd0;
            m_done <= 1'b0; m_rd <= 16'd0; m_lat <= 8'd0; m_st <= 2'd0; m_cnt <= 8'd0;
        end else begin
            req <= 1'b0; m_done <= 1'b0;
            case (m_st)
                2'd0: if (m_go) begin
                          req <= 1'b1; req_we <= m_we; req_addr <= m_addr; req_wdata <= m_wdata;
                          m_cnt <= 8'd1; m_st <= 2'd1;
                      end
                2'd1: begin m_cnt <= m_cnt + 8'd1; m_st <= 2'd2; end          // cycle où req = 1 : le contrôleur le mémorise
                2'd2: begin
                          if (m_cnt != 8'hFF) m_cnt <= m_cnt + 8'd1;
                          if (!busy) begin m_done <= 1'b1; m_rd <= rdata; m_lat <= m_cnt; m_st <= 2'd0; end
                      end
                default: m_st <= 2'd0;
            endcase
        end
    end

    // ---------------- Motif ----------------
    reg  [15:0] lfsr;
    reg  [21:0] addr;
    reg         inv;
    wire [15:0] pat_base = lfsr ^ addr[15:0] ^ {10'b0, addr[21:16]};
    wire [15:0] pat      = inv ? ~pat_base : pat_base;
    wire        lfsr_fb  = lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10];

    function [15:0] cal_pat; input [3:0] i; begin cal_pat = 16'hC35A ^ {4'h0, i, 4'hF, ~i}; end endfunction

    // ---------------- Statistiques ----------------
    reg  [15:0] passes, err_cnt, err_exp, err_got;
    reg  [21:0] err_addr;
    reg  [7:0]  rmin, rmax, wmin, wmax;
    reg  [2:0]  sweep;                    // 0 F1, 1 V1, 2 F2, 3 V2, 4 F3, 5 V3
    reg  [3:0]  ok_mask;
    reg         cal_ok, any_err;
    reg  [1:0]  cal_e;
    reg  [3:0]  cal_i;
    reg         wait_done;
    reg  [31:0] ret_cnt;
    reg  [15:0] seedB;
    reg  [6:0]  p_idx;
    reg  [3:0]  ret_st;
    reg         p_cal;                    // la ligne imprimée est celle de la calibration
    reg         pass_err;                 // une erreur a eu lieu pendant le passage en cours
    reg         adv;                      // 1 : le balayage décrit par la ligne imprimée est terminé, passer au suivant

    // ---------------- États ----------------
    localparam [3:0] ST_BOOT = 4'd0, ST_CAL_FILL = 4'd1, ST_CAL_RD = 4'd2, ST_CAL_END = 4'd3,
                     ST_SW_START = 4'd4, ST_SW_RUN = 4'd5, ST_SW_END = 4'd6, ST_RET = 4'd7, ST_PRINT = 4'd8;
    reg [3:0] st;

    // ---------------- Ligne imprimée ----------------
    function [7:0] hexc; input [3:0] n; begin hexc = (n < 4'd10) ? (8'h30 + {4'd0, n}) : (8'h41 + {4'd0, n} - 8'd10); end endfunction

    wire [15:0] f_pass = p_cal ? {12'd0, ok_mask} : passes;
    wire [15:0] f_err  = p_cal ? 16'd0 : err_cnt;
    wire [21:0] f_addr = p_cal ? 22'd0 : err_addr;
    wire [15:0] f_exp  = p_cal ? 16'd0 : err_exp;
    wire [15:0] f_got  = p_cal ? 16'd0 : err_got;
    wire [7:0]  lab0   = p_cal ? "C" : ((sweep[0]) ? "V" : "F");
    wire [7:0]  lab1   = p_cal ? "A" : (8'h31 + {6'd0, sweep[2:1]});          // 1, 2, 3

    reg [7:0] pch;
    always @* begin
        case (p_idx)
            7'd0: pch = "S";  7'd1: pch = "D";  7'd2: pch = "R";  7'd3: pch = "A";  7'd4: pch = "M";  7'd5: pch = " ";
            7'd6: pch = lab0; 7'd7: pch = lab1; 7'd8: pch = " ";
            7'd9: pch = "P";  7'd10: pch = "=";
            7'd11: pch = hexc(f_pass[15:12]); 7'd12: pch = hexc(f_pass[11:8]); 7'd13: pch = hexc(f_pass[7:4]); 7'd14: pch = hexc(f_pass[3:0]);
            7'd15: pch = " "; 7'd16: pch = "E"; 7'd17: pch = "=";
            7'd18: pch = hexc(f_err[15:12]); 7'd19: pch = hexc(f_err[11:8]); 7'd20: pch = hexc(f_err[7:4]); 7'd21: pch = hexc(f_err[3:0]);
            7'd22: pch = " "; 7'd23: pch = "A"; 7'd24: pch = "=";
            7'd25: pch = hexc({2'b00, f_addr[21:20]}); 7'd26: pch = hexc(f_addr[19:16]); 7'd27: pch = hexc(f_addr[15:12]);
            7'd28: pch = hexc(f_addr[11:8]); 7'd29: pch = hexc(f_addr[7:4]); 7'd30: pch = hexc(f_addr[3:0]);
            7'd31: pch = " "; 7'd32: pch = "X"; 7'd33: pch = "=";
            7'd34: pch = hexc(f_exp[15:12]); 7'd35: pch = hexc(f_exp[11:8]); 7'd36: pch = hexc(f_exp[7:4]); 7'd37: pch = hexc(f_exp[3:0]);
            7'd38: pch = " "; 7'd39: pch = "G"; 7'd40: pch = "=";
            7'd41: pch = hexc(f_got[15:12]); 7'd42: pch = hexc(f_got[11:8]); 7'd43: pch = hexc(f_got[7:4]); 7'd44: pch = hexc(f_got[3:0]);
            7'd45: pch = " "; 7'd46: pch = "R"; 7'd47: pch = "=";
            7'd48: pch = hexc(rmin[7:4]); 7'd49: pch = hexc(rmin[3:0]); 7'd50: pch = "-"; 7'd51: pch = hexc(rmax[7:4]); 7'd52: pch = hexc(rmax[3:0]);
            7'd53: pch = " "; 7'd54: pch = "W"; 7'd55: pch = "=";
            7'd56: pch = hexc(wmin[7:4]); 7'd57: pch = hexc(wmin[3:0]); 7'd58: pch = "-"; 7'd59: pch = hexc(wmax[7:4]); 7'd60: pch = hexc(wmax[3:0]);
            7'd61: pch = " "; 7'd62: pch = "D"; 7'd63: pch = "="; 7'd64: pch = hexc({2'b00, rd_extra});
            7'd65: pch = 8'h0D; 7'd66: pch = 8'h0A;
            default: pch = " ";
        endcase
    end
    localparam [6:0] LINE_LEN = 7'd67;

    // Réglage de lecture au milieu de la plage qui marche (ok_mask : bit e = rd_extra e relit juste)
    function [1:0] pick; input [3:0] m;
        begin
            case (m)
                4'b0000: pick = 2'd0;  4'b0001: pick = 2'd0;  4'b0010: pick = 2'd1;  4'b0011: pick = 2'd0;
                4'b0100: pick = 2'd2;  4'b0101: pick = 2'd0;  4'b0110: pick = 2'd1;  4'b0111: pick = 2'd1;
                4'b1000: pick = 2'd3;  4'b1001: pick = 2'd0;  4'b1010: pick = 2'd1;  4'b1011: pick = 2'd1;
                4'b1100: pick = 2'd2;  4'b1101: pick = 2'd1;  4'b1110: pick = 2'd2;  default: pick = 2'd1;
            endcase
        end
    endfunction

    // ---------------- Machine d'états ----------------
    wire verify = sweep[0];               // 1 = balayage de vérification
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= ST_BOOT; rd_extra <= 2'd0; leds <= 6'd0; m_go <= 1'b0; m_we <= 1'b0; m_addr <= 22'd0; m_wdata <= 16'd0;
            lfsr <= 16'hACE1; addr <= 22'd0; inv <= 1'b0; passes <= 16'd0; err_cnt <= 16'd0; err_exp <= 16'd0; err_got <= 16'd0;
            err_addr <= 22'd0; rmin <= 8'hFF; rmax <= 8'd0; wmin <= 8'hFF; wmax <= 8'd0; sweep <= 3'd0; ok_mask <= 4'd0;
            cal_ok <= 1'b0; any_err <= 1'b0; cal_e <= 2'd0; cal_i <= 4'd0; wait_done <= 1'b0; ret_cnt <= 32'd0;
            seedB <= 16'h1D87; p_idx <= 7'd0; ret_st <= ST_BOOT; p_cal <= 1'b0; pass_err <= 1'b0; adv <= 1'b0;
            u_data <= 8'd0; u_start <= 1'b0;
        end else begin
            m_go <= 1'b0; u_start <= 1'b0;
            leds[0] <= init_done;
            leds[2] <= any_err;
            leds[3] <= (st == ST_RET);
            leds[4] <= (passes != 16'd0) && !any_err;
            leds[5] <= cal_ok;

            case (st)
                // ------------------------------------------------------------ attente de l'initialisation
                ST_BOOT: if (init_done) begin cal_i <= 4'd0; wait_done <= 1'b0; st <= ST_CAL_FILL; end

                // ------------------------------------------------------------ calibration : écrire 8 mots
                ST_CAL_FILL: begin
                    if (!wait_done) begin
                        m_go <= 1'b1; m_we <= 1'b1; m_addr <= {18'd0, cal_i}; m_wdata <= cal_pat(cal_i); wait_done <= 1'b1;
                    end else if (m_done) begin
                        wait_done <= 1'b0;
                        if (cal_i == CAL_WORDS - 1) begin cal_i <= 4'd0; cal_e <= 2'd0; rd_extra <= 2'd0; ok_mask <= 4'b1111; st <= ST_CAL_RD; end
                        else cal_i <= cal_i + 4'd1;
                    end
                end
                // ------------------------------------------------------------ calibration : relire avec chaque rd_extra
                ST_CAL_RD: begin
                    if (!wait_done) begin
                        m_go <= 1'b1; m_we <= 1'b0; m_addr <= {18'd0, cal_i}; wait_done <= 1'b1;
                    end else if (m_done) begin
                        wait_done <= 1'b0;
                        if (m_rd == cal_pat(cal_i)) ;              // else : différent, ou X en simulation
                        else ok_mask[cal_e] <= 1'b0;
                        if (cal_i == CAL_WORDS - 1) begin
                            cal_i <= 4'd0;
                            if (cal_e == 2'd3) st <= ST_CAL_END;
                            else begin cal_e <= cal_e + 2'd1; rd_extra <= cal_e + 2'd1; end
                        end else cal_i <= cal_i + 4'd1;
                    end
                end
                ST_CAL_END: begin
                    rd_extra <= pick(ok_mask);
                    cal_ok   <= (ok_mask != 4'd0);
                    p_cal    <= 1'b1; p_idx <= 7'd0; ret_st <= ST_SW_START; st <= ST_PRINT;
                    sweep    <= 3'd0;
                end

                // ------------------------------------------------------------ balayages
                ST_SW_START: begin
                    p_cal <= 1'b0;
                    addr  <= 22'd0;
                    inv   <= (sweep == 3'd2) || (sweep == 3'd3);
                    lfsr  <= (sweep >= 3'd4) ? seedB : 16'hACE1;
                    if (sweep == 3'd0) pass_err <= 1'b0;
                    wait_done <= 1'b0;
                    st <= ST_SW_RUN;
                end
                ST_SW_RUN: begin
                    if (!wait_done) begin
                        m_go <= 1'b1; m_we <= !verify; m_addr <= addr; m_wdata <= pat; wait_done <= 1'b1;
                    end else if (m_done) begin
                        wait_done <= 1'b0;
                        // statistiques de latence
                        if (verify) begin if (m_lat < rmin) rmin <= m_lat; if (m_lat > rmax) rmax <= m_lat; end
                        else        begin if (m_lat < wmin) wmin <= m_lat; if (m_lat > wmax) wmax <= m_lat; end
                        // comparaison
                        if (verify) begin
                            if (m_rd == pat) ;                                   // correct
                            else begin                                           // différent, ou X en simulation
                                any_err <= 1'b1; pass_err <= 1'b1;
                                if (err_cnt != 16'hFFFF) err_cnt <= err_cnt + 16'd1;
                                if (err_cnt == 16'd0) begin err_addr <= addr; err_exp <= pat; err_got <= m_rd; end
                            end
                        end
                        lfsr <= {lfsr[14:0], lfsr_fb};
                        addr <= addr + 22'd1;
                        if (addr == LAST) st <= ST_SW_END;
                    end
                end
                ST_SW_END: begin
                    leds[1] <= ~leds[1];
                    p_idx <= 7'd0;
                    adv   <= 1'b1;                                   // le numéro de balayage avance APRÈS l'impression
                    st <= ST_PRINT;
                    if (sweep == 3'd4) begin ret_cnt <= 32'd0; ret_st <= ST_RET; end                  // après F3 : attendre
                    else begin
                        ret_st <= ST_SW_START;
                        if (sweep == 3'd5) begin                                                       // fin d'un passage
                            if (!pass_err && passes != 16'hFFFF) passes <= passes + 16'd1;
                            seedB <= {seedB[14:0], seedB[15] ^ seedB[13] ^ seedB[12] ^ seedB[10]} ^ 16'h0001;   // autre graine au passage suivant
                        end
                    end
                end
                // ------------------------------------------------------------ attente de rétention : aucun accès
                ST_RET: begin
                    if (ret_cnt >= RET_CYC) begin sweep <= 3'd5; st <= ST_SW_START; end
                    else ret_cnt <= ret_cnt + 32'd1;
                end

                // ------------------------------------------------------------ envoi d'une ligne sur l'UART
                ST_PRINT: begin
                    if (u_ready && !u_start) begin
                        u_data <= pch; u_start <= 1'b1;
                        if (p_idx == LINE_LEN - 7'd1) begin
                            st <= ret_st;
                            if (adv) begin
                                adv <= 1'b0;
                                if (sweep == 3'd5) sweep <= 3'd0;
                                else if (sweep != 3'd4) sweep <= sweep + 3'd1;          // 4 : reste, ST_RET passera à 5
                            end
                        end else p_idx <= p_idx + 7'd1;
                    end
                end
                default: st <= ST_BOOT;
            endcase
        end
    end
endmodule


// =============================================================================
//  Émetteur UART 8N1 minimal (pas de réception : le test n'a pas besoin de commandes)
// =============================================================================
module sdt_uart_tx #(
    parameter integer CLKS_PER_BIT = 219
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] data,
    input  wire       start,        // impulsion : envoyer `data` (ignorée si occupé)
    output wire       ready,        // 1 = libre
    output reg        tx
);
    reg [9:0]  sh;                  // {stop, données[7:0], start}
    reg [3:0]  bits;
    reg [15:0] cnt;
    assign ready = (bits == 4'd0);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin tx <= 1'b1; sh <= 10'h3FF; bits <= 4'd0; cnt <= 16'd0; end
        else if (bits == 4'd0) begin
            tx <= 1'b1;
            if (start) begin sh <= {1'b1, data, 1'b0}; bits <= 4'd10; cnt <= 16'd0; end
        end else begin
            tx <= sh[0];
            if (cnt == CLKS_PER_BIT - 1) begin cnt <= 16'd0; sh <= {1'b1, sh[9:1]}; bits <= bits - 4'd1; end
            else cnt <= cnt + 16'd1;
        end
    end
endmodule
