`timescale 1ns/1ps
module tb;
 reg clk=0; always #5 clk=~clk; reg rst_n=0;
 reg tw_we=0; reg [4:0] tw_i=0; reg [15:0] tw_d=0; reg go=0,tx=0; reg [5:0] st=0; reg [21:0] tb=0,zb=0; reg [15:0] tW=640,tH=360;
 reg [1:0] wl=3,hl=3; reg lts=0,ltv=0; reg [31:0] ltd=0;
 wire b1,b2,r1,r2,q1,q2,w1,w2; wire [1:0] pa1,pa2,m1,m2; wire [20:0] a1,a2; wire [8:0] l1,l2; wire [31:0] d1,d2;
 wire [3:0] ack,wrq,rv; wire idn; reg [31:0] rnd=1; always @(posedge clk) rnd <= {rnd[30:0], rnd[31]^rnd[21]^rnd[1]^rnd[0]};
 wire [31:0] rd = ltv ? ltd : {1'b0,rnd[30:0]};
 im1gfx_tri a(.clk(clk),.rst_n(rst_n),.tw_we(tw_we),.tw_i(tw_i),.tw_d(tw_d),.tx(tx),.go(go),.busy(b1),.st(st),.tb(tb),.zb(zb),.tW(tW),.tH(tH),
  .tx_wl(wl),.tx_hl(hl),.lt_start(lts),.lt_pd(1'b0),.lt_v(ltv),.rej(r1),.pix_add(pa1),.req(q1),.we(w1),.addr(a1),.len(l1),.ack(ack[2]),.wreq_in(wrq[2]),.wdata(d1),.wmask(m1),.rvalid_in(rv[2]),.rdata(rd));
 dut b(.clk(clk),.rst_n(rst_n),.tw_we(tw_we),.tw_i(tw_i),.tw_d(tw_d),.tx(tx),.go(go),.busy(b2),.st(st),.tb(tb),.zb(zb),.tW(tW),.tH(tH),
  .tx_wl(wl),.tx_hl(hl),.lt_start(lts),.lt_pd(1'b0),.lt_v(ltv),.rej(r2),.pix_add(pa2),.req(q2),.we(w2),.addr(a2),.len(l2),.ack(ack[2]),.wreq_in(wrq[2]),.wdata(d2),.wmask(m2),.rvalid_in(rv[2]),.rdata(rd));
 im1gfx_sdram us(.clk(clk),.rst_n(rst_n),.cal(3'b100),.init_done(idn),.c_req({1'b0,q1,2'b0}),.c_we({1'b0,w1,2'b0}),.c_addr({21'd0,a1,42'd0}),.c_len({9'd1,l1,18'd0}),
  .c_ack(ack),.c_wreq(wrq),.c_wdata({32'd0,d1,64'd0}),.c_wmask({2'd0,m1,4'd0}),.c_rvalid(rv),.sd_dq_i(32'd0));
 integer err=0,mots=0,rejs=0,t,k,NT,mode; reg wd=0; always @(posedge clk) wd<=wrq[2];
 always @(negedge clk) if (rst_n) begin
  if ({b1,r1,q1,pa1}!=={b2,r2,q2,pa2}) err=err+1;
  if (q1 && {w1,a1,l1}!=={w2,a2,l2}) err=err+1;
  if (wd) begin mots=mots+1; if (m1!==m2 || (~m1[0]&&d1[15:0]!==d2[15:0]) || (~m1[1]&&d1[31:16]!==d2[31:16])) err=err+1; end
  if (r1) rejs=rejs+1; end
 function [15:0] c; input integer e; input integer mx; begin case(e)
   0: c=$urandom_range(16*mx); 1: c=$urandom; 2: c=($urandom&1)?16'h7fff:16'h8000; default: c=16*$urandom_range(mx)+8; endcase end endfunction
 reg [15:0] cx,cy;
 initial begin if(!$value$plusargs("NT=%d",NT)) NT=300; repeat(5) @(negedge clk); rst_n=1; while(!idn) @(negedge clk);
  lts=1; @(negedge clk); lts=0; for(k=0;k<2048;k=k+1) begin ltv=1; ltd=$urandom; @(negedge clk); end ltv=0;
  for(t=0;t<NT;t=t+1) begin
   st=$urandom; tx=$urandom; wl=$urandom; hl=$urandom; tb={$urandom}&22'h3ffffe; zb={$urandom}&22'h3ffffe; tW=($urandom&1)?640:($urandom_range(300)+1); tH=($urandom&1)?360:($urandom_range(200)+1);
   mode=$urandom_range(9); cx=$urandom_range(10000); cy=$urandom_range(5600);
   for(k=0;k<18;k=k+1) begin @(negedge clk); tw_we=1; tw_i=k;
     if(k<12 && k%4==0) tw_d = mode<5 ? cx+$urandom_range(700) : mode<7 ? c(0,640) : c($urandom_range(3),640);
     else if(k<12 && k%4==1) tw_d = mode<5 ? cy+$urandom_range(700) : mode<7 ? c(0,360) : c($urandom_range(3),360);
     else tw_d = ($urandom&3)==0 ? (($urandom&1)?16'hffff:0) : $urandom; end
   @(negedge clk); tw_we=0; go=1; @(negedge clk); go=0; while(b1|b2) @(negedge clk); @(negedge clk); end
  $display("triangles %0d rejets %0d mots ecrits %0d ECARTS %0d",NT,rejs,mots,err); $finish; end
endmodule
