// =============================================================================
//  tb_cpu_rapide_gen.vh : modèle du jeu d'instructions (ISS), émetteurs d'instructions et générateur de programmes aléatoires,
//  partagés par les bancs de tb_cpu_rapide.v (cœur seul : cpu_env ; système complet : cpu_sys).
//  Inclus DANS un module qui déclare avant : mem[0:65535] et sm[0:65535] (16 bits), C_ALU, C_BR, C_SW, C_LW, C_DIV, C_DV0.
// =============================================================================
    reg [31:0] rs, ws;
    function [31:0] xs; input [31:0] s; reg [31:0] x; begin x = s; x = x ^ (x << 13); x = x ^ (x >> 17); x = x ^ (x << 5); xs = x; end endfunction
    function integer rn; input integer m; begin rs = xs(rs); rn = (rs >> 5) % m; end endfunction
    function integer wn; input integer m; begin ws = xs(ws); wn = (ws >> 5) % m; end endfunction

    // =========================================================================
    //  Le modèle du jeu d'instructions (ISS) : exécute le programme de sm[], produit la suite attendue des accès et les durées
    // =========================================================================
    integer     iss_pc0 = 0, iss_keep = 0;           // adresse de départ ; 1 = garder les registres
    reg  [15:0] sr [0:7];                            // registres (sr[0] n'est jamais écrit)
    reg         fz, fn_, fc, fv;
    integer     spc, xk_n, xc_sum, xn_tk, xn_halt;
    reg         xk_k [0:4095];
    reg  [15:0] xk_a [0:4095];
    reg  [15:0] xk_d [0:4095];
    integer     xn_ins;

    function [15:0] rg; input [2:0] i; begin rg = (i == 3'd0) ? 16'h0000 : sr[i]; end endfunction
    task salu; input [15:0] a, b; input [2:0] f; output [15:0] y; output c, v;
        reg [16:0] t;
        begin
            c = 1'b0; v = 1'b0; y = 16'h0000;
            case (f)
            3'd0: begin t = {1'b0, a} + {1'b0, b}; y = t[15:0]; c = t[16]; v = (~(a[15] ^ b[15])) & (a[15] ^ y[15]); end
            3'd1: begin t = {1'b0, a} - {1'b0, b}; y = t[15:0]; c = t[16]; v = (a[15] ^ b[15]) & (a[15] ^ y[15]); end
            3'd2: y = a & b;
            3'd3: y = a | b;
            3'd4: y = a ^ b;
            3'd5: y = a << b[3:0];
            3'd6: y = a >> b[3:0];
            default: y = $signed(a) >>> b[3:0];
            endcase
        end
    endtask
    reg [15:0] y_, a_, b_, bb_, tv_;
    reg c_, v_, tk_;
    reg [31:0] pu_;
    reg signed [31:0] ps_;
    integer sa_, sb_, ua_, ub_, q_, r_, adr_;
    reg [15:0] ir_;
    task iss_run;
        integer guard, k;
        reg stop;
        reg [3:0] op; reg [2:0] rd, rs1, rs2, fnn;
        reg [15:0] i6, i9, i12;
        begin
            if (!iss_keep) begin for (k = 0; k < 8; k = k + 1) sr[k] = 16'h0000; fz = 1'b0; fn_ = 1'b0; fc = 1'b0; fv = 1'b0; end
            spc = iss_pc0; xk_n = 0; xc_sum = 0; xn_tk = 0; xn_ins = 0; stop = 1'b0; guard = 0;
            while (!stop && guard < 2000000) begin
                guard = guard + 1;
                ir_ = sm[spc]; spc = spc + 1; xn_ins = xn_ins + 1;
                op = ir_[15:12]; rd = ir_[11:9]; rs1 = ir_[8:6]; rs2 = ir_[5:3]; fnn = ir_[2:0];
                i6 = {{10{ir_[5]}}, ir_[5:0]}; i9 = {{7{ir_[8]}}, ir_[8:0]}; i12 = {{4{ir_[11]}}, ir_[11:0]};
                a_ = rg(rs1);
                b_ = (op == 4'h3 || op == 4'h5) ? rg(rd) : rg(rs2);
                case (op)
                4'h0, 4'h1: begin
                    bb_ = (op == 4'h0) ? b_ : i6;
                    salu(a_, bb_, (op == 4'h0) ? fnn : 3'd0, y_, c_, v_);
                    if (rd != 0) sr[rd] = y_;
                    fz = (y_ == 16'h0000); fn_ = y_[15]; fc = c_; fv = v_;
                    xc_sum = xc_sum + C_ALU;
                end
                4'h2: begin
                    adr_ = (a_ + i6) & 16'hFFFF;
                    if (xk_n < 4096) begin xk_k[xk_n] = 1'b0; xk_a[xk_n] = adr_; xk_d[xk_n] = 16'h0000; end
                    xk_n = xk_n + 1;
                    if (rd != 0) sr[rd] = sm[adr_];
                    xc_sum = xc_sum + C_LW;
                end
                4'h3: begin
                    adr_ = (a_ + i6) & 16'hFFFF;
                    if (xk_n < 4096) begin xk_k[xk_n] = 1'b1; xk_a[xk_n] = adr_; xk_d[xk_n] = b_; end
                    xk_n = xk_n + 1;
                    sm[adr_] = b_;
                    xc_sum = xc_sum + C_SW;
                end
                4'h4: begin if (rd != 0) sr[rd] = {8'h00, ir_[7:0]}; xc_sum = xc_sum + C_ALU; end
                4'h5: begin if (rd != 0) sr[rd] = {ir_[7:0], b_[7:0]}; xc_sum = xc_sum + C_ALU; end
                4'h6: begin
                    case (rd)
                    3'd0: tk_ = 1'b1;
                    3'd1: tk_ = fz;
                    3'd2: tk_ = ~fz;
                    3'd3: tk_ = fn_ ^ fv;
                    3'd4: tk_ = ~(fn_ ^ fv);
                    3'd5: tk_ = fc;
                    3'd6: tk_ = ~fc;
                    default: tk_ = ~fz & ~(fn_ ^ fv);
                    endcase
                    if (tk_) begin spc = (spc + i9) & 16'hFFFF; xn_tk = xn_tk + 1; end
                    xc_sum = xc_sum + C_BR;
                end
                4'h7: begin sr[7] = spc; spc = (spc + i12) & 16'hFFFF; xn_tk = xn_tk + 1; xc_sum = xc_sum + C_BR; end
                4'h8: begin
                    tv_ = (a_ + i6);                              // la cible se calcule avec l'ANCIENNE valeur de rs1
                    if (rd != 0) sr[rd] = spc;
                    spc = tv_; xn_tk = xn_tk + 1; xc_sum = xc_sum + C_BR;
                end
                4'hA: begin
                    if (!fnn[2]) begin
                        if (fnn == 3'd3) stop = 1'b1;                // réservé : arrêt
                        else begin
                            pu_ = a_ * b_;
                            ps_ = $signed(a_) * $signed(b_);
                            if (rd != 0) sr[rd] = (fnn == 3'd0) ? pu_[15:0] : (fnn == 3'd1) ? pu_[31:16] : ps_[31:16];
                            xc_sum = xc_sum + C_ALU;
                        end
                    end else begin
                        ua_ = a_; ub_ = b_;
                        sa_ = a_[15] ? ua_ - 65536 : ua_; sb_ = b_[15] ? ub_ - 65536 : ub_;
                        if (b_ == 16'h0000) begin q_ = 65535; r_ = ua_; xc_sum = xc_sum + C_DV0; end
                        else begin
                            if (fnn[1]) begin q_ = sa_ / sb_; r_ = sa_ % sb_; end
                            else        begin q_ = ua_ / ub_; r_ = ua_ % ub_; end
                            xc_sum = xc_sum + C_DIV;
                        end
                        if (rd != 0) sr[rd] = fnn[0] ? r_[15:0] : q_[15:0];
                    end
                end
                4'hD: begin                                                           // LWX / SWX (ISA v1.2) ; réservés : HALT
                    if (!V12 || fnn[2:1] != 2'b00) stop = 1'b1;
                    else begin
                        adr_ = (a_ + rg(rs2)) & 16'hFFFF;
                        if (!fnn[0]) begin
                            if (xk_n < 4096) begin xk_k[xk_n] = 1'b0; xk_a[xk_n] = adr_; xk_d[xk_n] = 16'h0000; end
                            xk_n = xk_n + 1;
                            if (rd != 0) sr[rd] = sm[adr_];
                            xc_sum = xc_sum + C_LW;
                        end else begin
                            tv_ = rg(rd);
                            if (xk_n < 4096) begin xk_k[xk_n] = 1'b1; xk_a[xk_n] = adr_; xk_d[xk_n] = tv_; end
                            xk_n = xk_n + 1;
                            sm[adr_] = tv_;
                            xc_sum = xc_sum + C_SW;
                        end
                    end
                end
                4'hE: begin                                                           // SLLI / SRLI / SRAI (ISA v1.2) ; [5:4] = 11 : HALT
                    if (!V12 || ir_[5:4] == 2'b11) stop = 1'b1;
                    else begin
                        case (ir_[5:4])
                        2'd0: y_ = a_ << ir_[3:0];
                        2'd1: y_ = a_ >> ir_[3:0];
                        default: y_ = $signed(a_) >>> ir_[3:0];
                        endcase
                        if (rd != 0) sr[rd] = y_;
                        fz = (y_ == 16'h0000); fn_ = y_[15]; fc = 1'b0; fv = 1'b0;
                        xc_sum = xc_sum + C_ALU;
                    end
                end
                default: stop = 1'b1;                                 // HALT (0x9000), SYS réservés, opcodes 0xB à 0xF
                endcase
            end
            if (!stop) $display("  ERREUR du banc : l'ISS ne s'arrete pas");
        end
    endtask


    // =========================================================================
    //  Fabrication des programmes
    // =========================================================================
    localparam [15:0] DB = 16'h2000;                   // base de la fenêtre de données (R6 = DB dans les programmes aléatoires)
    integer pp;                                        // position d'écriture
    task em; input [15:0] w; begin mem[pp] = w; sm[pp] = w; pp = pp + 1; end endtask
    function [15:0] e_r; input [3:0] op; input [2:0] rd, rs1, rs2, f; e_r = {op, rd, rs1, rs2, f}; endfunction
    function [15:0] e_i; input [3:0] op; input [2:0] rd, rs1; input [5:0] im; e_i = {op, rd, rs1, im}; endfunction
    function [15:0] e_l; input [3:0] op; input [2:0] rd; input [8:0] im; e_l = {op, rd, im}; endfunction      // LLI / LUI (bit 8 libre) / Bcc
    function [15:0] e_b; input [2:0] cond; input [8:0] im; e_b = {4'h6, cond, im}; endfunction
    integer gbase = 0, gspan = 512, gloop = 0, gnloop = 3, gv12 = 0;   // gv12 = 1 : LWX, SWX, SLLI, SRLI, SRAI aussi
    //   // où le programme est placé ; sa taille ; boucle de gnloop passages (programmes en SDRAM)
    task prep_mem;                                       // zones utilisées : programme (gbase ...) et fenêtre de données
        integer j;
        begin
            for (j = gbase; j < gbase + gspan; j = j + 1) begin mem[j] = 16'h0000; sm[j] = 16'h0000; end
            for (j = -48; j < 48; j = j + 1) begin tv_ = wn(1); mem[DB + j] = rn(65536); sm[DB + j] = mem[DB + j]; end
        end
    endtask
    task poison;                                         // après le programme : des SW qui trahissent un cœur qui irait trop loin
        integer j;
        begin for (j = pp; j < pp + 16; j = j + 1) begin mem[j] = e_i(4'h3, 3'd1, 3'd6, 6'd31); sm[j] = mem[j]; end end
    endtask
    task em_li; input [2:0] rd; input [15:0] v;           // LLI + LUI : constante de 16 bits (2 mots)
        begin em(e_l(4'h4, rd, {1'b0, v[7:0]})); em(e_l(4'h5, rd, {1'b0, v[15:8]})); end
    endtask

    // ---- programme aléatoire ----
    //  Placé à partir de gbase. R6 = DB (jamais réécrit). Sauts en avant seulement ; gloop = 1 : le corps est répété gnloop fois (compteur
    //  en mémoire DB + 31), le retour passe par un relais situé 2 048 mots plus loin (même ligne du cache : conflit à chaque tour).
    integer gcls [0:1999], gp1 [0:1999], gp2 [0:1999], gpos [0:1999], gn;
    reg     jpos [0:4095];
    integer gbody = 0, gtramp = 0;
    task gen_random;
        input integer ninst;
        integer i, j, p, end_, cls, s, tgt, rdv, imm, rt, tp_, b0, tmpi;
        reg [2:0] ra3, rb3, rc3; reg [3:0] n4;
        begin
            prep_mem;
            for (j = 0; j < 4096; j = j + 1) jpos[j] = 1'b0;
            pp = gbase;
            em(e_l(4'h4, 3'd6, 9'h000));                              // LLI R6, 0x00
            em(e_l(4'h5, 3'd6, {1'b0, DB[15:8]}));                    // LUI R6, 0x20 : R6 = DB, jamais réécrit ensuite
            if (gloop) begin em(e_l(4'h4, 3'd1, gnloop)); em(e_i(4'h3, 3'd1, 3'd6, 6'd31)); end   // compteur de passages
            gbody = pp;
            // phase 1 : les classes et leurs positions
            gn = 0;
            for (i = 0; i < ninst; i = i + 1) begin
                cls = rn(100);
                if (gv12 != 0) begin if (rn(100) < 15) cls = 100 + rn(5); end        // 100 LWX, 101 SWX (3 mots), 102 SLLI, 103 SRLI, 104 SRAI
                gcls[gn] = cls; gp1[gn] = rn(1000000); gp2[gn] = rn(1000000); gpos[gn] = pp;
                if (cls >= 91 && cls <= 93) begin                     // gabarit JALR : LLI Rt, LUI Rt, JALR (3 mots)
                    jpos[pp + 1 - gbase] = 1'b1; jpos[pp + 2 - gbase] = 1'b1; pp = pp + 3;
                end else if (cls == 100 || cls == 101) begin          // gabarit LWX / SWX : constante dans Rt (2 mots), puis l'instruction
                    jpos[pp + 1 - gbase] = 1'b1; jpos[pp + 2 - gbase] = 1'b1; pp = pp + 3;
                end else pp = pp + 1;
                gn = gn + 1;
            end
            end_ = pp;                                                // début de la suite (fin de boucle ou épilogue)
            // phase 2 : codage (les sauts en avant sont limités à end_ et évitent le milieu d'un gabarit JALR)
            for (i = 0; i < gn; i = i + 1) begin
                pp = gpos[i]; cls = gcls[i];
                rdv = 1 + (gp1[i] % 7); if (rdv == 6) rdv = 7;        // rd jamais R6 (sauf rd = 0 plus bas)
                if (gp1[i] % 9 == 0) rdv = 0;                         // rd = R0 : résultat jeté, drapeaux écrits
                if (cls >= 100) begin
                    if (cls <= 101) begin
                        rt = 1 + (gp1[i] / 4) % 5;                                               // Rt = R1..R5 : décalage de -16 à 15
                        em_li(rt, (gp2[i] % 32) - 16);
                        tmpi = (cls == 100) ? rdv : (gp2[i] / 32) % 8; ra3 = tmpi;               // LWX : rd ; SWX : registre source
                        rb3 = 6; rc3 = rt;
                        if ((gp1[i] / 32) % 2 != 0) begin rb3 = rt; rc3 = 6; end
                        em({4'hD, ra3, rb3, rc3, 2'b00, (cls == 101) ? 1'b1 : 1'b0});
                    end else begin
                        ra3 = rdv; rb3 = gp2[i] % 8; n4 = (gp2[i] / 8) % 16;
                        em({4'hE, ra3, rb3, (cls == 102) ? 2'b00 : (cls == 103) ? 2'b01 : 2'b10, n4});
                    end
                end else if (cls < 25) em(e_r(4'h0, rdv, gp2[i] % 8, (gp2[i] / 8) % 8, (gp2[i] / 64) % 8));
                else if (cls < 35)  em(e_i(4'h1, rdv, gp2[i] % 8, gp2[i] / 8));
                else if (cls < 40)  em(e_l(4'h4, rdv, gp2[i] % 512));                     // bit 8 aléatoire : ignoré
                else if (cls < 45)  em(e_l(4'h5, rdv, gp2[i] % 512));
                else if (cls < 55)  em(e_i(4'h2, rdv, 3'd6, (gp2[i] % 32) + 48));         // LW rd, -16..15(R6)
                else if (cls < 65)  em(e_i(4'h3, gp2[i] % 8, 3'd6, (gp2[i] / 8 % 32) + 48));   // SW rs, -16..15(R6)
                else if (cls < 73)  em(e_r(4'hA, rdv, gp2[i] % 8, (gp2[i] / 8) % 8, (gp2[i] / 64) % 3));      // MUL / MULHU / MULH
                else if (cls < 78)  em(e_r(4'hA, rdv, gp2[i] % 8, (gp2[i] / 8) % 8, 4 + (gp2[i] / 64) % 4));  // DIV*
                else if (cls < 88) begin                                                // Bcc en avant
                    tgt = pp + 1 + (gp2[i] % 6); if (tgt > end_) tgt = end_;
                    while (jpos[tgt - gbase]) tgt = tgt - 1;
                    em(e_b(gp1[i] % 8, tgt - (pp + 1)));
                end else if (cls < 91) begin                                            // JAL en avant
                    tgt = pp + 1 + (gp2[i] % 5); if (tgt > end_) tgt = end_;
                    while (jpos[tgt - gbase]) tgt = tgt - 1;
                    em({4'h7, 12'h000} | (tgt - (pp + 1)));
                end else if (cls < 94) begin                                            // gabarit JALR
                    tgt = pp + 3 + (gp2[i] % 5); if (tgt > end_) tgt = end_;
                    while (jpos[tgt - gbase]) tgt = tgt - 1;
                    imm = (gp1[i] % 16) - 8;                                            // -8 .. 7
                    rt = 1 + (gp2[i] % 5); if (rt >= 6) rt = 7;                         // Rt jamais R6
                    rdv = (gp1[i] / 16) % 3 == 0 ? rt : rdv;                            // un tiers : rd = rs1
                    em_li(rt, tgt - imm);                                               // Rt = cible - imm
                    em(e_i(4'h8, rdv, rt, imm));                                        // JALR rd, Rt, imm
                end else if (cls < 96) em(16'h0000);                                    // NOP
                else if (cls < 98)  em(e_r(4'h0, rdv, gp2[i] % 8, 3'd0, 3'd0));         // ADD rd, rs1, R0 (MOV)
                else                em(e_i(4'h1, rdv, rdv, 6'd1));                      // INC rd
            end
            pp = end_;
            if (gloop) begin                                                            // fin de boucle : -1 sur le compteur, retour par le relais
                gtramp = ((end_ + 2048 + 7) / 8) * 8;                                   // même ligne de cache (écart de 2 048 mots), début de ligne
                em(e_i(4'h2, 3'd7, 3'd6, 6'd31)); em(e_i(4'h1, 3'd7, 3'd7, 6'h3F)); em(e_i(4'h3, 3'd7, 3'd6, 6'd31));
                em(e_b(3'd1, 9'd3));                                                    // BEQ : compteur à 0 -> épilogue
                em_li(3'd5, gtramp); em(e_i(4'h8, 3'd0, 3'd5, 6'd0));                   // vers le relais
                p = pp; pp = gtramp; em_li(3'd5, gbody); em(e_i(4'h8, 3'd0, 3'd5, 6'd0));   // relais : retour au début du corps
                pp = p;
            end
            // épilogue : R1..R5, R7 rangés dans la fenêtre, puis 7 conditions de branchement traduites en 0 / 1, puis HALT
            em(e_i(4'h3, 3'd1, 3'd6, 6'd32));  em(e_i(4'h3, 3'd2, 3'd6, 6'd33));  em(e_i(4'h3, 3'd3, 3'd6, 6'd34));
            em(e_i(4'h3, 3'd4, 3'd6, 6'd35));  em(e_i(4'h3, 3'd5, 3'd6, 6'd36));  em(e_i(4'h3, 3'd7, 3'd6, 6'd37));
            for (j = 1; j < 8; j = j + 1) begin
                em(e_l(4'h4, 3'd1, 9'd1));  em(e_b(j, 9'd1));  em(e_l(4'h4, 3'd1, 9'd0));  em(e_i(4'h3, 3'd1, 3'd6, 6'd37 + j));
            end
            em(16'h9000);
            poison;
        end
    endtask

