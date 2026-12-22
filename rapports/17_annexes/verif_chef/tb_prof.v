`timescale 1ns/1ps
module tb;
 reg clk=0; always #6.734 clk=~clk; reg rst_n=0;
 reg tw_we=0; reg [4:0] tw_i=0; reg [15:0] tw_d=0; reg go=0,tx=0; reg [5:0] st=0;
 wire busy,rej; wire [1:0] pa; wire req,we; wire [20:0] addr; wire [8:0] len; wire [31:0] wd; wire [1:0] wm;
 wire [3:0] ack,wrq,rv; wire [31:0] rd; wire idn; wire [31:0] dqo; wire oe;
 im1gfx_tri #(.BURST_MAX(64)) ut(.clk(clk),.rst_n(rst_n),.tw_we(tw_we),.tw_i(tw_i),.tw_d(tw_d),.tx(tx),.go(go),.busy(busy),.st(st),
  .tb(22'd0),.zb(22'h100000),.tW(16'd640),.tH(16'd360),.tx_wl(2'd3),.tx_hl(2'd3),.lt_start(1'b0),.lt_pd(1'b0),.lt_v(1'b0),
  .rej(rej),.pix_add(pa),.req(req),.we(we),.addr(addr),.len(len),.ack(ack[2]),.wreq_in(wrq[2]),.wdata(wd),.wmask(wm),.rvalid_in(rv[2]),.rdata(rd));
 im1gfx_sdram us(.clk(clk),.rst_n(rst_n),.cal(3'b100),.init_done(idn),.c_req({1'b0,req,2'b0}),.c_we({1'b0,we,2'b0}),
  .c_addr({21'd0,addr,42'd0}),.c_len({9'd1,len,18'd0}),.c_ack(ack),.c_wreq(wrq),.c_wdata({32'd0,wd,64'd0}),.c_wmask({2'd0,wm,4'd0}),
  .c_rvalid(rv),.c_rdata(rd),.sd_dq_i(32'd0),.sd_dq_o(dqo),.sd_dq_oe(oe));
 integer c[0:15]; integer i,n,px,vg,vd,mots,npx;
 always @(posedge clk) if (busy) begin n=n+1; c[ut.m]=c[ut.m]+1; px=px+pa[0]+2*pa[1];
   if(ut.m==9 && !ut.inside) begin if (ut.seen) vd=vd+1; else vg=vg+1; end
   if(ut.m==10 && (rv[2]|wrq[2])) mots=mots+1; end
 task wt; input integer k; input integer d; begin @(negedge clk); tw_we=1; tw_i=k; tw_d=d; end
 endtask
 task dess; input integer L; input integer sv; input integer dr;
  begin
   for(i=0;i<16;i=i+1) c[i]=0;
   n=0;px=0;vg=0;vd=0;mots=0; st=sv;
   wt(0,1600);wt(1,1600);wt(2,1000);wt(3,16'hF800); wt(4,1600+L);wt(5,1600);wt(6,3000);wt(7,16'h07E0);
   wt(8,dr?1600+L:1600);wt(9,1600+L);wt(10,5000);wt(11,16'h001F);
   @(negedge clk); tw_we=0; go=1; @(negedge clk); go=0;
   while (busy) @(negedge clk);
   repeat(20) @(negedge clk);
   npx = (sv&2) ? px/2 : px;
   $display("L16=%0d st=%0d droite=%0d total %0d px %0d | setup %0d | R0+RE %0d | WALK %0d (vides gauche %0d droite %0d) | rafales %0d dont mots utiles %0d",
    L,sv,dr,n,npx,c[1]+c[2]+c[3]+c[4]+c[5]+c[6]+c[7],c[8]+c[11],c[9],vg,vd,c[10],mots);
  end
 endtask
 initial begin repeat(5) @(negedge clk); rst_n=1; while(!idn) @(negedge clk); repeat(20) @(negedge clk);
  dess(72,0,0);dess(72,3,0);dess(72,3,1);dess(224,0,0);dess(224,3,0);dess(224,3,1);dess(720,0,0);dess(720,3,0);dess(720,3,1);dess(720,7,0);dess(3200,3,0);dess(3200,3,1); $finish; end
endmodule
