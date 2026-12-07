`timescale 1ns/1ps
// tb_prog_rtl : lance un .asm (mots dans build/prog_words.hex, .org 0x1000) sur l'IM-1 complet + puce SDRAM simulee,
// puis rend compte de ce qu'il fait (UART, VRAM, mode graphique, acces SDRAM, HALT). Usage : vvp tb_prog_rtl +MS=80
module tb_run_fat;
    parameter FAULT = 0;
    reg clk_pix = 0, clk_usb = 0, rst_n = 0;
    always #19.8413 clk_pix = ~clk_pix;
    always #41.6667 clk_usb = ~clk_usb;
    wire dp, dm;
    assign (highz1, weak0) dp = 1'b0;
    assign (highz1, weak0) dm = 1'b0;
    wire dp_o, dm_o, oe;
    assign dp = oe ? dp_o : 1'bz;
    assign dm = oe ? dm_o : 1'bz;

    localparam CPB = 219;
    localparam real BIT = CPB * 39.6826;
    wire sd_sck, sd_mosi, sd_cs, sd_miso;
    sd_model_big sdc (.sck(sd_sck), .mosi(sd_mosi), .cs_n(~sd_cs), .miso(sd_miso));
    wire [5:0] leds; wire uart_tx, halted; reg uart_rx = 1;
    wire [9:0] qr, qg, qb;

    // ---- SDRAM : la puce (modèle) ----
    wire        s_cke, s_cs_n, s_ras_n, s_cas_n, s_we_n;
    wire [10:0] s_addr;
    wire [1:0]  s_ba;
    wire [3:0]  s_dqm;
    wire [31:0] dq, dq_o;
    wire        dq_oe;
    assign dq = dq_oe ? dq_o : 32'bz;
    wire        s_clk = ~clk_pix;                       // comme O_sdram_clk dans im1r_top (D7)
    // adresse fautive : banque 510, offset 0x123 -> adresse 16 bits, puis index {banque puce, ligne, colonne} du modèle
    localparam [21:0] FA   = (22'd510 << 13) | 22'h0123;
    localparam [20:0] FIDX = {FA[10:9], FA[21:11], FA[8:1]};
    localparam [31:0] FMSK = FA[0] ? 32'h0001_0000 : 32'h0000_0001;
    em638325_model #(.FAULT_EN(FAULT), .FAULT_IDX(FIDX), .FAULT_MASK(FMSK)) chip (
        .clk(s_clk), .cke(s_cke), .cs_n(s_cs_n), .ras_n(s_ras_n), .cas_n(s_cas_n), .we_n(s_we_n),
        .dqm(s_dqm), .ba(s_ba), .a(s_addr), .dq(dq));

    im1r_core #(.MONITOR_HEX("monitor_uart.hex"), .FONT_HEX("font_ref.hex"), .LED_MODE(2),
                .CLK_HZ(25200000), .UART_CPB(CPB), .USB_MS_TICKS(300), .USB_POLL_MS(2),
                // Le modele de la puce suit la fiche technique a la lettre : la donnee n'y est valide que pendant UN cycle
                // (l'auto-test sdt_test trouve donc seulement rd_extra = 0 en simulation). La vraie puce est plus tolerante :
                // sur la carte, 0, 1 et 2 marchent et le defaut du coeur est 1 (milieu). Ici on simule donc avec 0.
                .SDRAM_RD_EXTRA(0)) dut (
        .clk_pix(clk_pix), .rst_pix_n(rst_n), .rst_vid_n(rst_n), .clk_usb(clk_usb), .rst_usb_n(rst_n),
        .btn_s2(1'b0), .leds(leds), .uart_tx(uart_tx), .uart_rx(uart_rx),
        .sd_sck(sd_sck), .sd_mosi(sd_mosi), .sd_cs(sd_cs), .sd_miso(sd_miso),
        .usb_dp_i(dp), .usb_dm_i(dm), .usb_dp_o(dp_o), .usb_dm_o(dm_o), .usb_oe(oe),
        .tmds_r(qr), .tmds_g(qg), .tmds_b(qb),
        .sd_cke(s_cke), .sd_cs_n(s_cs_n), .sd_ras_n(s_ras_n), .sd_cas_n(s_cas_n), .sd_we_n(s_we_n),
        .sd_addr(s_addr), .sd_ba(s_ba), .sd_dqm(s_dqm), .sd_dq_i(dq), .sd_dq_o(dq_o), .sd_dq_oe(dq_oe),
        .halted(halted));

    // ---- mesure de l'attente du CPU : cycles où d_ready = 0, par accès SDRAM ----
    integer stall, rmin = 1000, rmax = 0, wmin = 1000, wmax = 0, nr = 0, nw_ = 0, rsum = 0, wsum = 0;
    reg     cur_w;
    reg     counting = 0;
    always @(posedge clk_pix) begin
        if (dut.sdr_req) begin counting <= 1; stall <= 1; cur_w <= dut.d_we; end   // le cycle de la demande compte déjà 1
        else if (counting) begin
            if (dut.d_ready) begin
                counting <= 0;
                if (cur_w) begin nw_ = nw_ + 1; wsum = wsum + stall; if (stall < wmin) wmin = stall; if (stall > wmax) wmax = stall; end
                else       begin nr  = nr  + 1; rsum = rsum + stall; if (stall < rmin) rmin = stall; if (stall > rmax) rmax = stall; end
            end else stall <= stall + 1;
        end
    end

    reg [7:0] txlog [0:8191];
    integer n = 0, b, err = 0;
    reg [7:0] cur;
    always begin
        wait (uart_tx == 0);
        #(BIT/2);
        for (b = 0; b < 8; b = b + 1) begin #(BIT); cur[b] = uart_tx; end
        #(BIT);
        txlog[n] = cur; n = n + 1;
    end

    task send_byte; input [7:0] v; integer i;
        begin
            uart_rx = 0; #(BIT);
            for (i = 0; i < 8; i = i + 1) begin uart_rx = v[i]; #(BIT); end
            uart_rx = 1; #(BIT);
        end
    endtask
    task send_str; input [8*80-1:0] s; integer i, len;
        begin
            len = 0;
            for (i = 0; i < 80; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
            for (i = len - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
        end
    endtask
    task send_hex4; input [15:0] v; integer i; reg [3:0] d;      // « 4 chiffres hexa en majuscules » + CR
        begin
            for (i = 3; i >= 0; i = i - 1) begin
                d = v[4*i +: 4];
                send_byte(d < 10 ? 8'h30 + d : 8'h37 + d);
            end
            send_byte(8'h0D);
        end
    endtask

    // nombre de « : » (deux-points + espace) reçus depuis l'octet « from »
    integer cc, ci;
    task count_colons; input integer from;
        begin
            cc = 0;
            for (ci = from; ci + 1 < n; ci = ci + 1)
                if (txlog[ci] == 8'h3A && txlog[ci+1] == 8'h20) cc = cc + 1;
        end
    endtask
    task wait_colons; input integer from, target; integer t;
        begin
            t = 0; count_colons(from);
            while (cc < target && t < 20000) begin #(BIT); t = t + 1; count_colons(from); end
            if (cc < target) begin $display("ECHEC : attente de %0d invites, recu %0d", target, cc); err = err + 1; end
        end
    endtask
    task wait_prompt; input integer from; integer t;               // attend « > » en fin de journal
        begin
            t = 0;
            while (!(n >= from + 2 && txlog[n-2] == 8'h3E && txlog[n-1] == 8'h20) && t < 20000) begin #(BIT); t = t + 1; end
            if (t >= 20000) begin $display("ECHEC : pas d'invite > apres l'octet %0d", from); err = err + 1; end
            #(BIT*40);
        end
    endtask

    integer ms, i, nz, n0;
    reg [8*80-1:0] cmd1, cmd2;
    integer sdr_acc = 0;
    always @(posedge clk_pix) if (dut.sdr_req) sdr_acc = sdr_acc + 1;
    task show; input integer from; integer k;
        begin
            $write("UART :");
            for (k = from; k < n && k < from + 600; k = k + 1) $write("%s", (txlog[k] >= 32 && txlog[k] < 127) ? txlog[k] : 8'h2E);
            $write("\n");
        end
    endtask
    initial begin
        if (!$value$plusargs("MS=%d", ms)) ms = 120;
        if (!$value$plusargs("C1=%s", cmd1)) cmd1 = "ls\015";
        if (!$value$plusargs("C2=%s", cmd2)) cmd2 = "";
        #500 rst_n = 1;
        sdc.load_img("build/card_run.img");
        #(BIT*600);
        wait_prompt(0);
        for (i = 0; i < 80; i = i + 1) if (cmd1[8*i +: 8] == "+") cmd1[8*i +: 8] = 8'h20;
        n0 = n; send_str(cmd1); send_byte(8'h0D);
        #(ms * 1000000.0);
        $display("--- apres [%0s] et %0d ms : halted=%0d gfx=%0d pc=%04h acces SDRAM=%0d lectures carte=%0d", cmd1, ms, halted, dut.gfx_mode, dut.u_cpu.pc, sdr_acc, sdc.n_rd);
        show(n0);
        nz = 0; for (i = 0; i < 3072; i = i + 1) if (dut.u_vram.mem[i] !== 16'h0000) nz = nz + 1;
        $display("mots VRAM non nuls = %0d", nz);
        $write("RAM 10FD..1102 :"); for (i = 16'h10FD; i <= 16'h1102; i = i + 1) $write(" %04h", dut.u_ram.mem[i]); $write("\n");
        $write("RAM 11FD..1204 :"); for (i = 16'h11FD; i <= 16'h1204; i = i + 1) $write(" %04h", dut.u_ram.mem[i]); $write("\n");
        $finish;
    end
endmodule
module sd_model_big (input sck, input mosi, input cs_n, output miso);
    reg [7:0] mem [0:17203199];
    reg       dead = 0, spi_mode = 0, idle = 1, app = 0, miso_r = 1;
    integer   acmd_cnt = 0, n_cmd = 0, n_rd = 0, n_wr = 0;
    reg [7:0] insh = 0, ob = 8'hFF, cmd = 0;
    reg [31:0] arg = 0, waddr = 0;
    integer   bitn = 0, cpos = 0, wmode = 0, wcnt = 0, i, k;
    reg [7:0] q [0:1023];
    integer   qh = 0, qt = 0;
    assign miso = dead ? 1'b1 : miso_r;
    initial for (i = 0; i < 17203200; i = i + 1) mem[i] = 8'h00;

    // charge une image brute (octets du secteur 0 en avant) créée par outils/im1sd.py
    task load_img; input [8*64-1:0] name; integer fd, r;
        begin fd = $fopen(name, "rb"); r = $fread(mem, fd); $fclose(fd); end
    endtask
    task push; input [7:0] v; begin q[qt % 1024] = v; qt = qt + 1; end endtask

    task exec_cmd;
        begin
            n_cmd = n_cmd + 1;
            if (!spi_mode && cmd != 0) begin end                      // mode SD : ignore
            else begin
                push(8'hFF);                                          // NCR = 1 octet
                case (cmd)
                    0:  begin spi_mode = 1; idle = 1; push(8'h01); end
                    8:  begin push(8'h01); push(8'h00); push(8'h00); push(8'h01); push(8'hAA); end
                    55: begin push(idle ? 8'h01 : 8'h00); end
                    41: if (app) begin
                            acmd_cnt = acmd_cnt + 1;
                            if (acmd_cnt >= 3) begin idle = 0; push(8'h00); end else push(8'h01);
                        end else push(8'h05);
                    58: begin push(8'h00); push(8'hC0); push(8'hFF); push(8'h80); push(8'h00); end
                    17: begin
                            push(8'h00); push(8'hFF); push(8'hFF); push(8'hFE);
                            for (k = 0; k < 512; k = k + 1) push(mem[arg*512 + k]);
                            push(8'h00); push(8'h00);
                            n_rd = n_rd + 1;
                        end
                    24: begin push(8'h00); waddr = arg; wmode = 1; end
                    default: push(8'h04);
                endcase
                app = (cmd == 55);
            end
        end
    endtask

    task on_byte; input [7:0] b;
        begin
            if (wmode == 1) begin if (b == 8'hFE) begin wmode = 2; wcnt = 0; end end
            else if (wmode == 2) begin
                mem[waddr*512 + wcnt] = b; wcnt = wcnt + 1;
                if (wcnt == 512) begin wmode = 3; wcnt = 0; end
            end else if (wmode == 3) begin
                wcnt = wcnt + 1;
                if (wcnt == 2) begin
                    wmode = 0; push(8'h05); n_wr = n_wr + 1;
                    for (k = 0; k < 40; k = k + 1) push(8'h00);      // occupée pendant l'écriture
                end
            end else if (cpos == 0) begin
                if (b[7:6] == 2'b01) begin cmd = {2'b00, b[5:0]}; cpos = 1; end
            end else if (cpos <= 4) begin arg = {arg[23:0], b}; cpos = cpos + 1; end
            else begin cpos = 0; exec_cmd; end
        end
    endtask

    always @(posedge cs_n) begin                                      // carte désélectionnée
        bitn = 0; cpos = 0; qh = qt; ob = 8'hFF; miso_r = 1;
        if (wmode != 0) wmode = 0;
    end
    always @(posedge sck) if (!cs_n) begin
        insh = {insh[6:0], mosi}; bitn = bitn + 1;
        if (bitn == 8) begin
            bitn = 0;
            on_byte(insh);
            if (qh != qt) begin ob = q[qh % 1024]; qh = qh + 1; end else ob = 8'hFF;
        end
    end
    always @(negedge sck) if (!cs_n) begin
        miso_r <= ob[7]; ob <= {ob[6:0], 1'b1};
    end
endmodule