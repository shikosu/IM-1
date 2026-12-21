`timescale 1ns/1ps
// Banc de mise au point de im1gfx_geo : lit cmds.hex (mots de 20 bits : bit 16 = marqueur), journal dans +log=
//  marqueurs : 0x10000 = reset du bus (a l'arret) ; 0x10002 = la commande suivante est envoyee (prefixe aleatoire), puis reset au hasard
//  +n=nb de mots +pin=% de trous en entree +pout=% de out_ready=1 (100 = toujours) +dump=1 (attend la fin de chaque commande, vide le cache)
module tb_geo;
    reg clk = 0;
    always #6.734 clk = ~clk;
    reg rst_n = 0, in_valid = 0, out_ready = 1;
    reg [15:0] in_data = 0;
    wire in_ready, out_valid, rej_cache, busy;
    wire [15:0] out_data;
    im1gfx_geo dut(.clk(clk), .rst_n(rst_n), .in_valid(in_valid), .in_ready(in_ready), .in_data(in_data),
                   .out_valid(out_valid), .out_ready(out_ready), .out_data(out_data), .rej_cache(rej_cache), .busy(busy));
    integer cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;
    reg [19:0] cmd [0:2097151];
    integer n, f, pin, pout, dump, seed, i, j, len, k, nabort;
    reg [255:0] logname;
    reg [19:0] w;
    reg [7:0] code;
    reg [17:0] e0, e1, e2, e3;

    function integer rnd100(input integer dummy);
        integer r;
        begin r = $random(seed); rnd100 = (r & 32'h7fffffff) % 100; end
    endfunction

    // sorties
    always @(negedge clk) out_ready = (pout >= 100) ? 1'b1 : (rnd100(0) < pout);
    always @(posedge clk) begin
        if (out_valid && out_ready) $fwrite(f, "W %0d %04x\n", cyc, out_data);
        if (rej_cache) $fwrite(f, "R %0d\n", cyc);
    end

    task send_word(input [15:0] x, input first);
        begin
            while (pin > 0 && rnd100(0) < pin) begin @(negedge clk); in_valid = 0; end
            @(negedge clk); in_valid = 1; in_data = x;
            @(posedge clk);
            while (!in_ready) @(posedge clk);
            if (first) $fwrite(f, "H %0d %04x\n", cyc, x);
        end
    endtask

    task wait_idle;
        begin
            @(negedge clk); in_valid = 0;
            while (!(dut.st == 4'd1 && !out_valid)) @(negedge clk);
        end
    endtask

    task do_reset(input integer nc);
        integer mode;
        begin
            mode = rnd100(0) % 4;                       // 0,1 : attend la fin du balayage ; 2 : reprend aussitot ; 3 : 2e reset pendant le balayage
            @(negedge clk); in_valid = 0; rst_n = 0;
            repeat (nc) @(negedge clk);
            rst_n = 1;
            if (mode == 3) begin
                repeat (1 + rnd100(0) % 60 + rnd100(0) % 190) @(negedge clk);
                rst_n = 0; @(negedge clk); rst_n = 1;
            end
            @(negedge clk);
            if (mode != 2) while (dut.st != 4'd1) @(negedge clk);
            $fwrite(f, "RST %0d\n", cyc);
        end
    endtask

    function integer cmdlen(input [7:0] c);
        case (c) 8'h11: cmdlen = 13; 8'h12: cmdlen = 6; 8'h13: cmdlen = 5; 8'h14: cmdlen = 2; default: cmdlen = 1; endcase
    endfunction

    initial begin
        if (!$value$plusargs("n=%d", n)) n = 0;
        if (!$value$plusargs("pin=%d", pin)) pin = 0;
        if (!$value$plusargs("pout=%d", pout)) pout = 100;
        if (!$value$plusargs("dump=%d", dump)) dump = 0;
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("log=%s", logname)) logname = "geo.log";
        $readmemh("cmds.hex", cmd);
        f = $fopen(logname, "w");
        nabort = 0;
        rst_n = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        while (dut.st != 4'd1) @(negedge clk);
        i = 0;
        while (i < n) begin
            w = cmd[i];
            if (w[16]) begin
                if (w[15:0] == 16'h0000) begin
                    wait_idle; do_reset(1 + (rnd100(0) % 4));
                end else begin                                  // 0x10002 : abandon au milieu de la commande suivante
                    i = i + 1; code = cmd[i][15:8]; len = cmdlen(code);
                    k = 1 + (rnd100(0) % len);
                    wait_idle; @(negedge clk); @(negedge clk);
                    $fwrite(f, "A %0d\n", cyc);
                    out_ready = 1; pout = 100;
                    for (j = 0; j < k; j = j + 1) send_word(cmd[i + j][15:0], 0);
                    @(negedge clk); in_valid = 0;
                    k = rnd100(0) + (rnd100(0) % 80);
                    repeat (k) @(negedge clk);
                    do_reset(1 + (rnd100(0) % 3));
                    i = i + len - 1;
                end
                i = i + 1;
            end else begin
                code = w[15:8]; len = cmdlen(code);
                for (j = 0; j < len; j = j + 1) send_word(cmd[i + j][15:0], j == 0);
                if (dump) begin
                    wait_idle;
                    if (code == 8'h13) begin
                        k = cmd[i][7:0];
                        e0 = dut.cache[{k[7:0], 2'd0}]; e1 = dut.cache[{k[7:0], 2'd1}];
                        e2 = dut.cache[{k[7:0], 2'd2}]; e3 = dut.cache[{k[7:0], 2'd3}];
                        $fwrite(f, "V %0d %04x %04x %04x %04x %0d\n", k, e0[15:0], e1[15:0], e2[15:0], e3[15:0], e3[17:16]);
                    end
                end
                i = i + len;
            end
        end
        wait_idle;
        repeat (40) @(negedge clk);
        $fwrite(f, "FIN %0d\n", cyc);
        $fclose(f);
        $display("FIN %0d cycles", cyc);
        $finish;
    end
    initial begin
        #2000000000;
        $display("TIMEOUT"); $fwrite(f, "TIMEOUT\n"); $fclose(f); $finish;
    end
endmodule
