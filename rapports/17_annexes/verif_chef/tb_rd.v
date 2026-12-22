`timescale 1ns/1ps
module tb; reg clk=0; always #5 clk=~clk; reg rst_n=0,ds=0,iv=0,neg=0; reg [31:0] den=1,mag=0; wire rdy,ir,ov; wire [36:0] q;
 im1gfx_rdiv d(.clk(clk),.rst_n(rst_n),.den_start(ds),.den(den),.ready(rdy),.in_valid(iv),.in_ready(ir),.mag(mag),.neg(neg),.out_valid(ov),.q(q));
 reg [95:0] ex[0:15]; integer w=0,r=0,err=0,tot=0,t,k,n; reg [95:0] X; reg [95:0] DD;
 always @(negedge clk) if(ov) begin tot=tot+1; if(q!==ex[r&15][36:0]) begin err=err+1; if(err<4) $display("den %0d",den); end r=r+1; end
 // reference : floor(N*2^20/D), N = neg ? -(mag+1) : mag  -> neg : -ceil((mag+1)*2^20/D)
 task ref_; begin DD=den; if(neg) begin X=({64'd0,mag}+1)<<20; ex[w&15]= ~((X-1)/DD); end else begin X={64'd0,mag}<<20; ex[w&15]=X/DD; end w=w+1; end endtask
 initial begin repeat(4) @(negedge clk); rst_n=1; @(negedge clk);
  for(t=0;t<60000;t=t+1) begin
   case(t%8) 0:den=1+($urandom&15); 1:den=32'hffffffff-($urandom&7); 2:den=1<<($urandom&31); 3:den=(1<<($urandom&31))+($urandom&3)-1; 4:den=32'hfffe0001; default: den=$urandom>>($urandom&31); endcase if(den==0) den=1;
   ds=1; @(negedge clk); ds=0; n=1+($urandom%12); k=0;
   while(k<n) begin if(!iv) begin case($urandom&7) 0:mag=0;1:mag=32'hffffffff;2:mag=den;3:mag=den-1; default: mag=$urandom>>($urandom&31); endcase neg=$urandom; iv=1; end
     #1; if(ir) begin ref_; k=k+1; @(negedge clk); iv=0; end else @(negedge clk); end
   while(r<w) @(negedge clk); end
  $display("quotients %0d erreurs %0d",tot,err); $finish; end
endmodule
