module d; integer n; initial begin if(!$value$plusargs("n=%d", n)) n=-1; $display("n=%0d",n); end endmodule
