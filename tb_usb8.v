// =============================================================================
//  IM-1 — banc SYSTEME de l'etape 8 (rapport 15 §20) : le code FAT32 reel d'ECRITURE de exemples/usb.asm ecrit un fichier sur une cle FAT32
// =============================================================================
//  Le CPU (im1r_core) execute exemples/usb_fat_wsim.asm (genere par outils/mk_usb.py) : il MONTE la cle, CREE NEW.BIN (5001 octets, motif connu)
//  avec kw_wopen / kw_wapp / kw_wclose (allocation de clusters, FAT en double, entree de dossier), verifie qu'un nom existant (A.BIN) est refuse
//  (E_EXIST), puis RELIT NEW.BIN et A.BIN avec le code de lecture. Tout passe par les registres DSK_* de la carte E/S RTL (im1es_top) et le
//  moteur USB BOT : WRITE(10) vers la cle simulee, qui ecrit dans l'IMAGE build/usb8.img. Apres la simulation, outils/mk_usb8.py --verifie lance
//  fsck.fat et mtools sur l'image et compare les fichiers.
//  Compiler : python3 outils/mk_usb.py ; python3 outils/im1asm.py exemples/usb_fat_wsim.asm build/usb_fat_wsim.hex ; python3 outils/mk_usb8.py
//             iverilog -g2005 -DIM1_SIM -s tb_usb8 -o build/tb_usb8 tb_usb8.v tb_usb6.v tb_system_ref.v es/es_ref.v es/usb_host_es.v es/audio_es.v im1_ref.v
// =============================================================================
`timescale 1ns/1ps

module tb_usb8;
    `include "build/usb7_expect.vh"
    `include "build/usb8_expect.vh"
    reg clk = 0, clk27 = 0, rst_n = 0;
    always #19.8413 clk = ~clk;
    always #18.5185 clk27 = ~clk27;
    wire halted;
    wire [5:0] es_led_n;
    usb6_wires #(.ROM("build/usb_fat_wsim.hex")) w (.clk(clk), .rst_n(rst_n), .clk27(clk27), .halted(halted), .es_led_n(es_led_n));
    fake_keyboard #(.BIT(83.3333), .FS(1), .KIND(1), .MPS(64), .BMPS(64), .NSEC(NSEC_IMG), .IMG("build/usb8.img")) d1 (.dp(w.usb_dp),  .dm(w.usb_dm));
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
        while (ram(16'h0FA0) !== 16'hD0E6 && k < 900) begin #1_000_000; k = k + 1; end
        if (ram(16'h0FA0) !== 16'hD0E6) begin err = err + 1; $display("  ERREUR : le programme n'a pas fini au bout de %0d ms", k); end
        else $display("  programme termine apres %0d ms", k);
        chk(ram(16'h0F80), 16'h0000, "montage (0 = bon)");
        chk(ram(16'h0F81), 16'h0000, "kw_wopen NEW.BIN");
        chk(ram(16'h0F82), 16'h0000, "kw_wapp 4096 octets");
        chk(ram(16'h0F83), 16'h0000, "kw_wapp 905 octets");
        chk(ram(16'h0F84), 16'h0000, "kw_wclose");
        chk(ram(16'h0F85), 16'h100A, "kw_wopen A.BIN : E_EXIST");
        chk(ram(16'h0F90), 16'h0000, "NEW.BIN relu : code");
        chk(ram(16'h0F91), Y_NEW_SZ, "NEW.BIN : taille annoncee");
        chk(ram(16'h0F93), Y_NEW_SZ, "NEW.BIN : octets lus (bas)");
        chk(ram(16'h0F94), 16'h0000, "NEW.BIN : octets lus (haut)");
        chk(ram(16'h0F95), Y_NEW_SUM, "NEW.BIN : empreinte du contenu");
        chk(ram(16'h0F98), 16'h0000, "A.BIN : code");
        chk(ram(16'h0F99), X_A_SZ, "A.BIN : taille annoncee");
        chk(ram(16'h0F9B), X_A_SZ, "A.BIN : octets lus (bas)");
        chk(ram(16'h0F9D), X_A_SUM, "A.BIN : empreinte (intact)");
        $display("  READ(10) : %0d, WRITE(10) : %0d (doublons %0d), CBW invalides : %0d", d1.n_read, d1.n_write, d1.n_wdup, d1.n_bad_cbw);
        if (d1.n_bad_cbw != 0) err = err + 1;
        if (d1.n_write == 0) err = err + 1;
        if (err == 0) $display("OK tb_usb8");
        else          $display("ECHEC tb_usb8 : %0d erreur(s)", err);
        $finish;
    end
    initial begin #1_000_000_000; $display("ECHEC tb_usb8 : delai depasse"); $finish; end
endmodule
