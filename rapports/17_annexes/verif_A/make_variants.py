#!/usr/bin/env python3
"""Fabrique, a partir de tri_gfx.v (non modifie), les copies d'essai : tri_etroit.v (largeurs) et tri_partage.v (largeurs + partages)."""
import re
src = open('/home/claude/corpus/im1gfx/gfx/tri_gfx.v').read()
def rep(s, a, b, n=1):
    assert s.count(a) == n, (a, s.count(a)); return s.replace(a, b)
e = src
a = e.index("    function [15:0] clz;"); b = e.index("    // =========================================================================\n    // Multiplieurs")
e = e[:a] + """    function [15:0] clz;
        input [47:0] u;
        clz = u[32] ? 16'd0 : u[31:16];
    endfunction
    function [7:0] clc;
        input [47:0] u;
        clc = u[24] ? 8'd0 : u[23:16];
    endfunction
""" + e[b:]
e = rep(e, "reg  [47:0] urow0, urow1, urow2, urow3, urow4, urow5;", "reg  [32:0] urow0, urow4, urow5; reg [24:0] urow1, urow2, urow3;")
e = rep(e, "reg  [47:0] ucur0, ucur1, ucur2, ucur3, ucur4, ucur5;", "reg  [32:0] ucur0, ucur4, ucur5; reg [24:0] ucur1, ucur2, ucur3;")
e = rep(e, "reg  signed [37:0] er0, er1, er2;", "reg  signed [32:0] er0, er1, er2;")
e = rep(e, "reg  signed [37:0] ec0, ec1, ec2;", "reg  signed [32:0] ec0, ec1, ec2;")
e = e.replace("38'sd0", "33'sd0")
e = rep(e, "reg  [51:0] acc;", "reg  [37:0] acc;")
e = rep(e, "wire [47:0] fsum = {16'd0, u0sel, 16'd0} + acc[51:4];", "wire [32:0] fsum = {1'b0, u0sel, 16'd0} + acc[36:4];")
open('tri_etroit.v', 'w').write(e)

p = e
p = rep(p, "reg  [21:0] crow, zrow;", "reg  [21:0] rowoff, rx;")
p = rep(p, "TK_ROW: begin crow <= tb + ps[21:0]; zrow <= zb + ps[21:0]; end", "TK_ROW: rowoff <= ps[21:0];")
p = rep(p, "wire        par   = crow[0] ^ px[0];", "wire        par   = tb[0] ^ rowoff[0] ^ px[0];")
p = rep(p, "crow <= crow + {6'd0, tW}; zrow <= zrow + {6'd0, tW};", "rowoff <= rowoff + {6'd0, tW};")
p = rep(p, "wire [21:0] fa   = (fph[0] ? crow : zrow) + {10'd0, xs};", "wire [21:0] fa   = (fph[0] ? tb : zb) + rx;")
p = rep(p, "                    F_ADDR: begin\n", "                    F_ADDR: begin\n                        rx <= rowoff + {10'd0, xs};\n")
p = p.replace("crow <= 22'd0; zrow <= 22'd0;", "rowoff <= 22'd0; rx <= 22'd0;")
# origine : u0 entre dans l'accumulateur avec le 1er produit partiel (plus d'additionneur fsum)
p = rep(p, "case (tg2[4:2])\n            3'd0:    u0sel", "case (tg1[4:2])\n            3'd0:    u0sel")
a = p.index("                TK_O: begin"); b = p.index("                    if (tg2[1:0] == 2'd2) begin fin_v", a)
p = p[:a] + """                TK_O: begin
                    acc <= obase + oterm;
""" + p[b:]
p = rep(p, "wire [32:0] fsum = {1'b0, u0sel, 16'd0} + acc[36:4];", """wire [37:0] ops   = {ps[36], ps};
    wire [37:0] oterm = (tg2[1:0] == 2'd0) ? ops : (tg2[1:0] == 2'd1) ? (ops << 16) : (ops << 32);
    wire [37:0] obase = (tg2[1:0] == 2'd0) ? {2'b00, u0sel, 20'd0} : acc;
    wire [32:0] fsum  = acc[36:4];""")
open('tri_partage.v', 'w').write(p)
