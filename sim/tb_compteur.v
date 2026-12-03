`timescale 1ns/1ps
module tb_compteur;
    reg clk = 0, rst_n = 0;
    wire [3:0] q;
    always #20 clk = ~clk;                 // période 40 ns = 25 MHz

    compteur dut (.clk(clk), .rst_n(rst_n), .q(q));

    initial begin
        $dumpfile("compteur.vcd");         // fichier de chronogrammes
        $dumpvars(0, tb_compteur);
        #50 rst_n = 1;                     // on relâche le reset
        repeat (20) @(posedge clk);        // on attend 20 fronts d'horloge
        #1;
        if (q == 4'd4) $display("OK   : q = %0d", q);
        else           $display("ECHEC: q = %0d (attendu 4)", q);
        $finish;
    end
endmodule