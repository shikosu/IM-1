// Comparaison cycle par cycle de im1gfx_tri (original) et d'une copie d'essai (`DUT), memes entrees.
`timescale 1ns/1ps
module tb;
    reg clk=0, rst_n=0; always #5 clk=~clk;
    reg tw_we=0; reg [4:0] tw_i=0; reg [15:0] tw_d=0; reg tx=0, go=0; reg [5:0] st=0; reg [21:0] tb_=0, zb=22'h80200; reg [15:0] tW=64, tH=64;
    reg lt_start=0, lt_pd=0, lt_v=0; reg ack=0, wreq=0, rvalid=0; reg [31:0] rdata=0;
    wire busy[0:1], rej[0:1], req[0:1], we[0:1]; wire [1:0] pix[0:1], wm[0:1]; wire [20:0] ad[0:1]; wire [8:0] ln[0:1]; wire [31:0] wd[0:1];
`define CONN(i) .clk(clk),.rst_n(rst_n),.tw_we(tw_we),.tw_i(tw_i),.tw_d(tw_d),.tx(tx),.go(go),.busy(busy[i]),.st(st),.tb(tb_),.zb(zb), \
    .tW(tW),.tH(tH),.tx_wl(2'd2),.tx_hl(2'd2),.lt_start(lt_start),.lt_pd(lt_pd),.lt_v(lt_v),.rej(rej[i]),.pix_add(pix[i]),.req(req[i]), \
    .we(we[i]),.addr(ad[i]),.len(ln[i]),.ack(ack),.wreq_in(wreq),.wdata(wd[i]),.wmask(wm[i]),.rvalid_in(rvalid),.rdata(rdata)
    im1gfx_tri u0(`CONN(0));
    dut u1(`CONN(1));
    integer n, k, cyc, err=0, words=0, pixels=0, rejs=0, seed=5, NT, cls, cx, cy, cnt, j;
    reg [15:0] v[0:17];
    // esclave SDRAM simple
    reg bz=0, bwe=0; integer left=0;
    always @(negedge clk) begin
        ack=0; wreq=0; rvalid=0;
        if (!bz && req[0]) begin ack=1; bz=1; bwe=we[0]; left=ln[0]; end
        else if (bz) begin
            if (left>0) begin if (bwe) wreq=1; else begin rvalid=1; rdata=$random(seed); rdata=rdata & 32'h3FFF3FFF; end left=left-1; end
            else bz=0;
        end
    end
    reg wq=0;
    always @(posedge clk) begin
        wq<=wreq;
        #1;
        if (rst_n) begin
            if ({busy[0],rej[0],req[0],pix[0]} !== {busy[1],rej[1],req[1],pix[1]} ||
                (req[0] && {we[0],ad[0],ln[0]} !== {we[1],ad[1],ln[1]}) || (wq && {wd[0],wm[0]} !== {wd[1],wm[1]})) begin
                err=err+1; if (err<6) $display("ECART triangle %0d t=%0t", n, $time);
            end
            pixels=pixels+pix[0]; rejs=rejs+rej[0]; if (wq) words=words+1;
        end
    end
    function [15:0] rnd16; input integer lo, hi; rnd16 = lo + ({$random(seed)} % (hi-lo+1)); endfunction
    initial begin
        if (!$value$plusargs("NT=%d", NT)) NT=3000;
        repeat(3) @(negedge clk); rst_n=1;
        @(negedge clk); lt_start=1; @(negedge clk); lt_start=0;          // texture aleatoire (sinon u, v ne se voient pas)
        for (k=0;k<2048;k=k+1) begin lt_v=1; rdata=$random(seed); @(negedge clk); end
        lt_v=0;
        for (n=0;n<NT;n=n+1) begin
            if (n%500==499) begin $display("  ... %0d triangles, ecarts=%0d", n+1, err); $fflush; end
            cls={$random(seed)}%8;
            for (k=0;k<3;k=k+1) begin
                if (cls<5) begin        // petit triangle
                    if (k==0) begin cx={$random(seed)}%(60*16); cy={$random(seed)}%(60*16); end
                    v[4*k]=cx+rnd16(-640,640); v[4*k+1]=cy+rnd16(-640,640);
                end else if (cls==5) begin  // tout le format S12.4
                    v[4*k]=$random(seed); v[4*k+1]=$random(seed);
                end else if (cls==6) begin  // coins extremes
                    v[4*k]=({$random(seed)}&1)?16'h7FFF:16'h8000; v[4*k+1]=({$random(seed)}&1)?16'h7FFF:16'h8000;
                    if ({$random(seed)}&1) v[4*k]=v[4*k]^rnd16(0,3000);
                end else begin          // aiguille : longue et tres fine
                    cx=rnd16(-20000,20000); cy=rnd16(0,5000); v[4*k]=cx*k-8000+rnd16(0,3); v[4*k+1]=(cx*k)/16+cy+rnd16(0,3);
                end
                v[4*k+2]=({$random(seed)}&1)?(({$random(seed)}&1)?16'hFFFF:16'h0000):$random(seed);
                v[4*k+3]=$random(seed);
                v[12+2*k]=({$random(seed)}&1)?16'hFFFF:$random(seed); v[13+2*k]=({$random(seed)}&1)?16'h0000:$random(seed);
            end
            if (({$random(seed)}&3)==0) for (k=0;k<3;k=k+1) begin     // sommets AU centre d'un pixel, z et u, v extremes
                v[4*k]=(v[4*k]&16'hFFF0)|16'd8; v[4*k+1]=(v[4*k+1]&16'hFFF0)|16'd8;
                v[4*k+2]=({$random(seed)}&1)?16'h0000:16'hFFFF;
            end
            st=$random(seed); tx=$random(seed); tb_=($random(seed)&22'h000001)|22'h0;
            for (k=0;k<18;k=k+1) begin @(negedge clk); tw_we=1; tw_i=k; tw_d=v[k]; end
            @(negedge clk); tw_we=0; go=1; @(negedge clk); go=0; cyc=0;
            while (busy[0] && cyc<600000) begin @(negedge clk); cyc=cyc+1; end
            if (cyc>=600000) begin $display("BLOQUE %0d", n); $finish; end
        end
        $display("triangles=%0d rejets=%0d mots_ecrits_en_rafale=%0d pixels/Z_ecrits=%0d ecarts=%0d", NT, rejs, words, pixels, err);
        $finish;
    end
endmodule
