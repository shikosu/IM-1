# Annexes du rapport 17

- `fiches/` : les 5 fiches des sous-agents, telles quelles. En cas de désaccord (codes, bits, chiffres), **le rapport 17 fait foi**.
- `GOWIN_PAR_MODULE.md` : ressources par module relues dans tes rapports Gowin.
- `verif_A/` : code et tests de l'agent arithmétique. **`tri_etroit_dsp.v` est la version à retenir** (A-1 + A-6 + additionneurs gardés dans les DSP).
  `tri_etroit.v` (A-1) et `tri_partage.v` (A-1 + A-6) ne libèrent presque rien une fois synthétisés. `rdiv.v` (A-2) : synthétisé seul, pas encore branché.
  Résultats Gowin : rapport 17, §4.1. L'estimation de A-1 dans la fiche A est fausse.
- `verif_chef/` : mes contre-vérifications.

Lancer les bancs, depuis `verif_chef/` (Icarus Verilog, `-g2005` obligatoire : `inside` est un mot réservé en SystemVerilog) :

    G=../../../gfx
    # où passent les cycles (rapport §2.3)
    iverilog -g2005 -DIM1_SIM -o prof tb_prof.v $G/tri_gfx.v $G/sdram_gfx.v && vvp prof
    # diviseur A-2 contre une division exacte
    iverilog -g2005 -o rd tb_rd.v ../verif_A/rdiv.v && vvp rd
    # original contre version allégée, cycle par cycle (compter plusieurs minutes)
    python3 -c "t=open('../verif_A/tri_etroit_dsp.v').read();i=t.index('module im1gfx_tri ');j=t.index('endmodule',i)+9;open('dut.v','w').write('\`timescale 1ns/1ps\n'+t[i:j].replace('im1gfx_tri','dut',1)+'\n')"
    iverilog -g2005 -DIM1_SIM -o lk tb_lock.v $G/sdram_gfx.v $G/tri_gfx.v dut.v && vvp lk +NT=200
    # calculs
    python3 cycles_cumules.py ; python3 perspective.py
