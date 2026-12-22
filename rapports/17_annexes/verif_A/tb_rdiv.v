`timescale 1ns/1ps
module tb;
    reg clk=0, rst_n=0, den_start=0, in_valid=0, neg=0; reg [31:0] den=0, mag=0;
    wire ready, in_ready, out_valid; wire [36:0] q;
    im1gfx_rdiv u(.clk(clk),.rst_n(rst_n),.den_start(den_start),.den(den),.ready(ready),.in_valid(in_valid),.in_ready(in_ready),
                  .mag(mag),.neg(neg),.out_valid(out_valid),.q(q));
    always #5 clk=~clk;
    reg [31:0] D[0:11], Mg[0:11]; reg Ng[0:11]; reg [39:0] Ex[0:11];
    integer f, k, nin, nout, err=0, tot=0, cyc, sumc=0, maxc=0, ntri=0, r;
    initial begin
        f=$fopen("vec.hex","r"); repeat(3) @(negedge clk); rst_n=1;
        while (!$feof(f)) begin
            for (k=0;k<12;k=k+1) r=$fscanf(f,"%h %d %h %h\n",D[k],Ng[k],Mg[k],Ex[k]);
            @(negedge clk); den=D[0]; den_start=1; @(negedge clk); den_start=0; cyc=1; nin=0; nout=0;
            while (nout<12) begin
                if (ready && nin<12) begin in_valid=1; mag=Mg[nin]; neg=Ng[nin]; end else in_valid=0;
                #1; if (in_valid && in_ready) nin=nin+1;
                @(negedge clk); cyc=cyc+1;
                if (out_valid) begin if (q!==Ex[nout][36:0]) begin err=err+1; if (err<5) $display("ECHEC D=%h k=%0d q=%h att=%h",D[0],nout,q,Ex[nout]); end nout=nout+1; tot=tot+1; end
                if (cyc>500) begin $display("BLOQUE"); $finish; end
            end
            in_valid=0; sumc=sumc+cyc; if (cyc>maxc) maxc=cyc; ntri=ntri+1;
        end
        $display("quotients=%0d erreurs=%0d ; cycles den_start -> 12e quotient : moyenne %0d, max %0d", tot, err, sumc/ntri, maxc);
        $finish;
    end
endmodule
