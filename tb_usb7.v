// =============================================================================
//  IM-1 — banc SYSTEME de l'etape 7 (rapport 15 §19) : le code FAT32 reel de exemples/usb.asm lit une vraie cle FAT32
// =============================================================================
//  Le CPU (im1r_core) execute exemples/usb_fat_sim.asm (genere par outils/mk_usb.py : memes routines que usb.asm, sans le moniteur) :
//  il attend la cle, MONTE la FAT32 (MBR -> partition -> BPB), parcourt la racine, puis lit A.BIN (contigu) et FRAG.BIN (clusters
//  entrelaces, dans le desordre) en entier par les registres DSK_* de la carte E/S (im1es_top, vraie), et range en RAM la geometrie,
//  le nombre d'entrees de la racine, les tailles et des empreintes du contenu. La cle est le modele de simulation (fake_keyboard KIND 1,
//  BOT + SCSI) qui sert les secteurs d'une IMAGE (build/usb7.img, fabriquee par outils/mk_usb7.py avec ses valeurs attendues
//  build/usb7_expect.vh). Le banc compare tout.
//  Compiler : python3 outils/mk_usb.py ; python3 outils/im1asm.py exemples/usb_fat_sim.asm build/usb_fat_sim.hex ; python3 outils/mk_usb7.py
//             iverilog -g2005 -DIM1_SIM -s tb_usb7 -o build/tb_usb7 tb_usb7.v tb_usb6.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v
// =============================================================================
`timescale 1ns/1ps

module tb_usb7;
    `include "build/usb7_expect.vh"
    reg clk = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #18.5185 clk27 = ~clk27;
    wire halted;
    wire [5:0] es_led_n;
    usb6_wires #(.ROM("build/usb_fat_sim.hex")) w (.clk(clk), .rst_n(rst_n), .clk27(clk27), .halted(halted), .es_led_n(es_led_n));
    fake_keyboard #(.BIT(83.3333), .FS(1), .KIND(1), .MPS(64), .BMPS(64), .NSEC(NSEC_IMG), .IMG("build/usb7.img")) d1 (.dp(w.usb_dp),  .dm(w.usb_dm));
    fake_keyboard #(.BIT(83.3333), .FS(1), .KIND(1), .MPS(64), .BMPS(64)) d2 (.dp(w.usb2_dp), .dm(w.usb2_dm));
    initial begin #1; d2.connected = 1'b0; end
    function [15:0] ram; input [15:0] a; ram = w.dut.u_ram.mem[a]; endfunction
    integer err = 0, k;
    task chk(input [15:0] got, input [15:0] exp, input [8*50-1:0] what);
        if (got !== exp) begin err = err + 1; $display("  ERREUR %0s : %h, attendu %h", what, got, exp); end
        else $display("  %0s = %h", what, got);
    endtask
    initial begin
        #300 rst_n = 1;
        k = 0;
        while (ram(16'h0FA0) !== 16'hD0E6 && k < 600) begin #1_000_000; k = k + 1; end
        if (ram(16'h0FA0) !== 16'hD0E6) begin err = err + 1; $display("  ERREUR : le programme n'a pas fini au bout de %0d ms", k); end
        else $display("  programme termine apres %0d ms", k);
        chk(ram(16'h0F80), X_MOUNT, "montage (0 = bon)");
        chk(ram(16'h0F81), X_SPC, "secteurs par cluster");
        chk(ram(16'h0F82), X_ROOT, "cluster de la racine");
        chk(ram(16'h0F83), X_DAT_LO, "1er secteur de donnees (bas)");
        chk(ram(16'h0F84), X_DAT_HI, "1er secteur de donnees (haut)");
        chk(ram(16'h0F85), X_PART, "debut de la partition");
        chk(ram(16'h0F86), X_FAT, "1er secteur de la FAT");
        chk(ram(16'h0F88), X_CNT, "entrees de la racine");
        chk(ram(16'h0F89), X_LSUM, "empreinte de la racine");
        chk(ram(16'h0F90), 16'h0000, "A.BIN : code");
        chk(ram(16'h0F91), X_A_SZ, "A.BIN : taille annoncee");
        chk(ram(16'h0F93), X_A_SZ, "A.BIN : octets lus (bas)");
        chk(ram(16'h0F94), 16'h0000, "A.BIN : octets lus (haut)");
        chk(ram(16'h0F95), X_A_SUM, "A.BIN : empreinte du contenu");
        chk(ram(16'h0F98), 16'h0000, "FRAG.BIN : code");
        chk(ram(16'h0F99), X_F_SZ, "FRAG.BIN : taille annoncee");
        chk(ram(16'h0F9B), X_F_SZ, "FRAG.BIN : octets lus (bas)");
        chk(ram(16'h0F9C), 16'h0000, "FRAG.BIN : octets lus (haut)");
        chk(ram(16'h0F9D), X_F_SUM, "FRAG.BIN : empreinte du contenu");
        $display("  READ(10) recus par la cle : %0d, CBW invalides : %0d", d1.n_read, d1.n_bad_cbw);
        if (d1.n_bad_cbw != 0) err = err + 1;
        if (err == 0) $display("OK tb_usb7");
        else          $display("ECHEC tb_usb7 : %0d erreur(s)", err);
        $finish;
    end
    initial begin #1_000_000_000; $display("ECHEC tb_usb7 : delai depasse"); $finish; end
endmodule
