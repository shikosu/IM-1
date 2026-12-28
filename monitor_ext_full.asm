; =============================================================================
; FICHIER GÉNÉRÉ par outils/mk_monitor_ext.py : ne pas modifier à la main.
; Partie 1 : constantes et adresses du moniteur (monitor_uart.asm)
; =============================================================================
.equ AWRAP, 0x7EFA
.equ BUF, 0x0F10
.equ CLU, 0x7EB7
.equ CURSOR_CTRL, 0xF011
.equ CURSOR_POS, 0xF010
.equ DATREL, 0x7EF4
.equ DCLU, 0x7EBF
.equ DIDX, 0x7EC2
.equ DLBA, 0x7EC4
.equ DOFF, 0x7EC3
.equ DSEC, 0x7EC1
.equ EXT_BOOT, 0x97FD
.equ E_BIG, 0x1006
.equ E_CORR, 0x1007
.equ E_END, 0xFFFF
.equ E_FULLC, 0x1005
.equ E_FULLD, 0x1004
.equ E_ISDIR, 0x1008
.equ E_NAME, 0x1003
.equ E_NOFAT, 0x1001
.equ E_NOTF, 0x1002
.equ FATBUF, 0x7D00
.equ FC_LBA, 0x7EB3
.equ FS_ATTR, 0x7ECA
.equ FS_CL, 0x7EC8
.equ FS_CNT, 0x7EF8
.equ FS_DAT, 0x7EA7
.equ FS_DIRTY, 0x7EB0
.equ FS_ENTRY, 0x7EE3
.equ FS_FAT, 0x7EA3
.equ FS_FSI, 0x7EAE
.equ FS_FSZ, 0x7EA5
.equ FS_HDR, 0x7EE2
.equ FS_HINT, 0x7EB1
.equ FS_LEN, 0x7ED8
.equ FS_LIMIT, 0x7EDA
.equ FS_MAXCL, 0x7EAC
.equ FS_MODE, 0x7EDC
.equ FS_N, 0x7ECB
.equ FS_NFAT, 0x7EAB
.equ FS_OK, 0x7EA0
.equ FS_ROOT, 0x7EA9
.equ FS_SH, 0x7EA1
.equ FS_SIZE, 0x7EC6
.equ FS_SPC, 0x7EA2
.equ FS_SRC, 0x7EDB
.equ HIST, 0x7E00
.equ HOLD, 0x7EF7
.equ KBD_STATUS, 0xF000
.equ LASTCH, 0x7EF9
.equ LBA, 0x7EB5
.equ NB, 0x7EE4
.equ NXT, 0x7EB9
.equ ODD, 0x7EF6
.equ PART, 0x7EF0
.equ PREV, 0x7EDF
.equ REM, 0x7EDD
.equ RLV, 0x0F0A
.equ SD_ADR, 0x0F06
.equ SD_CNT, 0x0F07
.equ SD_CTRL, 0xF050
.equ SD_DATA, 0xF051
.equ SD_HI, 0x0F09
.equ SD_OK, 0x0F04
.equ SD_RW, 0x0F08
.equ SD_SEC, 0x0F05
.equ SD_STAT, 0xF052
.equ SD_TMS, 0xF020
.equ SECBUF, 0x7C00
.equ SECI, 0x7EE1
.equ T1, 0x7EBB
.equ T2, 0x7EBD
.equ TIMER, 0xF020
.equ TOT, 0x7EF2
.equ UART_STATUS, 0xF040
.equ VARS, 0x0F00
.equ VRAM, 0x8000
.equ VRAM_END, 0x8960
.equ VRAM_LAST, 0x8910
.equ W_DLBA, 0x7ED1
.equ W_DOFF, 0x7ED3
.equ W_FC, 0x7ED6
.equ W_NEW, 0x7EFB
.equ W_OCL, 0x7ED4
.equ M_readline, 0x0018
.equ M_putc, 0x0020
.equ M_pu_n2, 0x002D
.equ M_pu_nc, 0x0035
.equ M_pu_ok, 0x003C
.equ M_pc_cr, 0x0050
.equ M_pc_lf, 0x0059
.equ M_pc_l1, 0x005F
.equ M_pc_bs, 0x0061
.equ M_pc_bs1, 0x0067
.equ M_pc_store, 0x006C
.equ M_getc, 0x007E
.equ M_gc_wt, 0x0080
.equ M_gc_ur, 0x008C
.equ M_gc_ue, 0x0094
.equ M_gc_kb, 0x0095
.equ M_gc_n, 0x00A6
.equ M_gc_lk, 0x00A8
.equ M_gc_lo, 0x00B2
.equ M_gc_ck, 0x00B4
.equ M_utb, 0x00B7
.equ M_ub_w, 0x00B9
.equ M_utx, 0x00BF
.equ M_ux_hi, 0x00CC
.equ M_ux_1, 0x00D0
.equ M_puts, 0x00D5
.equ M_ps_lp, 0x00DA
.equ M_ps_end, 0x00E0
.equ M_putsp, 0x00E5
.equ M_sp_lp, 0x00EC
.equ M_sp_end, 0x00F8
.equ M_print_hex16, 0x00FF
.equ M_ph_lp, 0x0107
.equ M_ph_dig, 0x010D
.equ M_vaddr, 0x011B
.equ M_scroll, 0x0125
.equ M_sc_cp, 0x012D
.equ M_sc_clr, 0x0137
.equ M_cls, 0x013E
.equ M_cl_lp, 0x0144
.equ M_parse_hex, 0x0151
.equ M_px_sp, 0x0156
.equ M_px_go, 0x015C
.equ M_px_dig, 0x015E
.equ M_px_let, 0x016C
.equ M_px_ok, 0x016D
.equ M_px_end, 0x0174
.equ M_px_ret, 0x0178
.equ M_init, 0x017D
.equ M_main, 0x018A
.equ M_m_rl, 0x018F
.equ M_m_sp, 0x0192
.equ M_m_cmd, 0x0198
.equ M_m_up, 0x01A4
.equ M_m_nl, 0x01C1
.equ M_m_ni, 0x01C5
.equ M_err, 0x01C9
.equ M_cmd_h, 0x01CD
.equ M_cmd_c, 0x01D1
.equ M_cmd_r, 0x01D3
.equ M_cmd_w, 0x01E1
.equ M_cmd_d, 0x01EC
.equ M_d_line, 0x01F2
.equ M_d_word, 0x01F6
.equ M_cmd_e, 0x0204
.equ M_e_lp, 0x0209
.equ M_e_bad, 0x0219
.equ M_e_end, 0x021D
.equ M_cmd_g, 0x021E
.equ M_cmd_k, 0x0224
.equ M_k_wt, 0x0226
.equ M_sd_xfer, 0x0237
.equ M_sx_w, 0x023A
.equ M_sd_dt, 0x0243
.equ M_sd_ctl, 0x0249
.equ M_sd_desel, 0x024D
.equ M_sd_cmd, 0x0256
.equ M_sc_c8, 0x0283
.equ M_sc_crc, 0x0287
.equ M_sc_rsp, 0x028A
.equ M_sc_ok, 0x0291
.equ M_sd_init, 0x0299
.equ M_si_clk, 0x02A2
.equ M_si_8, 0x02B1
.equ M_si_r7, 0x02BA
.equ M_si_e2, 0x02C1
.equ M_si_ac0, 0x02C3
.equ M_si_ac, 0x02C5
.equ M_si_58, 0x02D6
.equ M_si_oc, 0x02E0
.equ M_si_e4, 0x02E8
.equ M_si_up, 0x02EA
.equ M_si_fail, 0x02F1
.equ M_si_end, 0x02F8
.equ M_sd_ens, 0x02FF
.equ M_sd_rd, 0x0306
.equ M_sd_rdx, 0x0309
.equ M_rd_tok, 0x031C
.equ M_rd_wt, 0x031E
.equ M_rd_dat, 0x0328
.equ M_rd_lp, 0x032A
.equ M_sd_end, 0x033A
.equ M_sd_wr, 0x0344
.equ M_sd_wrx, 0x0347
.equ M_wr_go, 0x035A
.equ M_wr_lp, 0x0360
.equ M_wr_bz0, 0x0377
.equ M_wr_bz, 0x0379
.equ M_wr_ok, 0x0384
.equ M_cmd_i, 0x0386
.equ M_cmd_s, 0x038B
.equ M_cmd_l, 0x038D
.equ M_sl_go, 0x038E
.equ M_sl_n, 0x03A4
.equ M_sl_lp, 0x03AC
.equ M_sl_rd, 0x03B9
.equ M_sl_nx, 0x03BA
.equ M_sl_err, 0x03D0
.equ M_sd_rep, 0x03D1
.equ M_sr_e, 0x03D7
.equ M_msg_ok, 0x03E0
.equ M_msg_sderr, 0x03E2
.equ M_m32cp, 0x03E8
.equ M_m32add, 0x03ED
.equ M_m32a1, 0x03F8
.equ M_m32addk, 0x03FD
.equ M_m32k1, 0x0405
.equ M_m32sub, 0x0406
.equ M_m32s1, 0x0410
.equ M_m32subk, 0x0415
.equ M_m32t1, 0x041C
.equ M_m32shl, 0x041D
.equ M_shl_lp, 0x0423
.equ M_shl_dn, 0x042E
.equ M_m32shr, 0x0435
.equ M_shr_lp, 0x043B
.equ M_shr_dn, 0x0446
.equ M_m32cmp, 0x044D
.equ M_mc_1, 0x0456
.equ M_mc_lt, 0x045A
.equ M_mc_eq, 0x045C
.equ M_mc_dn, 0x045D
.equ M_swap16, 0x0460
.equ M_lba_rd, 0x0465
.equ M_lba_wr, 0x0474
.equ M_sb_get, 0x0483
.equ M_sg_lo, 0x048E
.equ M_sb_le16, 0x0491
.equ M_sb_le32, 0x04A6
.equ M_fs_mount, 0x04BA
.equ M_fm_pl, 0x04E0
.equ M_fm_pf, 0x04F1
.equ M_fm_bpb, 0x050A
.equ M_fm_lg, 0x0524
.equ M_fm_lgd, 0x052B
.equ M_fm_t, 0x0554
.equ M_fm_nf, 0x0561
.equ M_fm_nd, 0x056A
.equ M_fm_nfi, 0x05A3
.equ M_fm_nofat, 0x05B9
.equ M_fm_ret, 0x05BB
.equ M_fs_ens, 0x05C2
.equ M_fe_done, 0x05CA
.equ M_clu2lba, 0x05CC
.equ M_fat_pos, 0x05E5
.equ M_fp_have, 0x0606
.equ M_fp_ret, 0x0610
.equ M_fat_get, 0x0613
.equ M_fg_ret, 0x0629
.equ M_fat_set, 0x062E
.equ M_fe_ok, 0x065A
.equ M_fe_ret, 0x065B
.equ M_nxt_end, 0x0660
.equ M_ne_hi, 0x066A
.equ M_ne_no, 0x0672
.equ M_ne_yes, 0x0674
.equ M_dir_open, 0x0676
.equ M_dir_next, 0x0688
.equ M_dn_sec, 0x06AE
.equ M_dn_have, 0x06CA
.equ M_dn_ret, 0x06D3
.equ M_dn_end, 0x06D6
.equ M_de_word, 0x06D9
.equ M_de_byte, 0x06E2
.equ M_db_lo, 0x06EF
.equ M_de_kind, 0x06F6
.equ M_dk_1, 0x06FE
.equ M_dk_2, 0x0703
.equ M_dk_dir, 0x0711
.equ M_dk_skip, 0x0713
.equ M_dk_ret, 0x0714
.equ M_de_match, 0x0717
.equ M_dm_lp, 0x071C
.equ M_dm_last, 0x0729
.equ M_dm_no, 0x072F
.equ M_dm_ret, 0x0730
.equ M_fs_pname, 0x0735
.equ M_pn_s, 0x073C
.equ M_pn_s2, 0x0742
.equ M_pn_f, 0x0746
.equ M_pn_b, 0x074B
.equ M_pn_dot, 0x075F
.equ M_pn_e, 0x0763
.equ M_pn_eb, 0x0777
.equ M_pn_pk, 0x0779
.equ M_pn_k, 0x077A
.equ M_pn_sp, 0x078B
.equ M_pn_ok, 0x0791
.equ M_pn_bad, 0x0794
.equ M_pn_ret, 0x0797
.equ M_pn_up, 0x079E
.equ M_fs_find, 0x07A1
.equ M_ff_lp, 0x07A4
.equ M_ff_nf, 0x07AB
.equ M_ff_ent, 0x07AE
.equ M_ff_cmp, 0x07B5
.equ M_ff_ret, 0x07D8
.equ M_fs_slot, 0x07DB
.equ M_fl_lp, 0x07DE
.equ M_fl_ent, 0x07E8
.equ M_fl_ok, 0x07ED
.equ M_fl_ret, 0x07EE
.equ M_put_out, 0x07F1
.equ M_po_n, 0x0805
.equ M_po_w, 0x080F
.equ M_po_big, 0x081D
.equ M_emit, 0x0820
.equ M_em_od, 0x0839
.equ M_em_chr, 0x0842
.equ M_em_con, 0x0847
.equ M_em_pc, 0x084E
.equ M_em_skip, 0x0852
.equ M_em_ret, 0x0853
.equ M_fs_rd, 0x0856
.equ M_rd_cl, 0x0880
.equ M_rd_sec, 0x0883
.equ M_rd_full, 0x08A1
.equ M_rd_n, 0x08A2
.equ M_rd_by, 0x08A7
.equ M_rd_lo, 0x08B4
.equ M_rd_sd, 0x08BB
.equ M_rd_nx, 0x08C9
.equ M_rd_corr, 0x08D5
.equ M_rd_done, 0x08D8
.equ M_rd_ret, 0x08EA
.equ M_alloc_one, 0x08F1
.equ M_ao_lp, 0x08FB
.equ M_ao_ok, 0x0914
.equ M_ao_got, 0x0922
.equ M_ao_full, 0x0937
.equ M_ao_ret, 0x0939
.equ M_chain_free, 0x093C
.equ M_cf_lp, 0x093E
.equ M_cf_go, 0x0947
.equ M_cf_ok, 0x0964
.equ M_cf_ret, 0x0965
.equ M_fill_sec, 0x0968
.equ M_fl_f, 0x0978
.equ M_fl_n, 0x0979
.equ M_fl_w, 0x097E
.equ M_fl_c, 0x0981
.equ M_fl_c1, 0x098F
.equ M_fl_st, 0x0992
.equ M_fl_z, 0x0997
.equ M_fl_nx, 0x099B
.equ M_fsi_inv, 0x09A8
.equ M_fi_mk, 0x09D7
.equ M_fi_ok, 0x09DB
.equ M_fi_ret, 0x09DC
.equ M_fs_wr, 0x09DF
.equ M_fw_ex, 0x09FE
.equ M_fw_e2, 0x0A07
.equ M_fw_go, 0x0A0F
.equ M_fw_cl, 0x0A27
.equ M_fw_lk, 0x0A3C
.equ M_fw_fl, 0x0A53
.equ M_fw_sc, 0x0A5B
.equ M_fw_ent, 0x0A7E
.equ M_we_nm, 0x0A94
.equ M_we_z, 0x0AA7
.equ M_we_zl, 0x0AA8
.equ M_we_up, 0x0AAE
.equ M_fw_fail, 0x0AD4
.equ M_fw_ret, 0x0ADE
.equ M_fs_del, 0x0AE5
.equ M_fd_ok, 0x0AF9
.equ M_fd_ret, 0x0B20
.equ M_div10, 0x0B23
.equ M_dv_lp, 0x0B2D
.equ M_dv_n, 0x0B3B
.equ M_pd32, 0x0B47
.equ M_pd_lp, 0x0B50
.equ M_pd_pr, 0x0B5A
.equ M_fs_rep, 0x0B66
.equ M_fr_e, 0x0B6C
.equ M_fr_fs, 0x0B72
.equ M_fr_unk, 0x0B7D
.equ M_cmd_fs, 0x0B7F
.equ M_cmd_ls, 0x0B84
.equ M_ls_lp, 0x0B88
.equ M_ls_ent, 0x0B90
.equ M_ls_k, 0x0B94
.equ M_ls_ok, 0x0B98
.equ M_ls_nm, 0x0B9A
.equ M_ls_nx, 0x0BA1
.equ M_ls_e, 0x0BAE
.equ M_ls_pad, 0x0BB9
.equ M_ls_dir, 0x0BD2
.equ M_ls_cr, 0x0BD5
.equ M_nm_find, 0x0BD8
.equ M_nf_ret, 0x0BE3
.equ M_cmd_cat, 0x0BE6
.equ M_ct_f, 0x0BF2
.equ M_ct_e, 0x0C06
.equ M_fs_rl, 0x0C07
.equ M_ld_err, 0x0C08
.equ M_cmd_rm, 0x0C0C
.equ M_cmd_run, 0x0C12
.equ M_fs_api, 0x0C30
.equ M_ap_1, 0x0C36
.equ M_ap_2, 0x0C3B
.equ M_ap_3, 0x0C48
.equ M_ap_4, 0x0C61
.equ M_ap_5, 0x0C6F
.equ M_ap_bad, 0x0C73
.equ M_ap_ret, 0x0C76
.equ M_msg_dir, 0x0C79
.equ M_fs_m1, 0x0C7C
.equ M_fs_m2, 0x0C83
.equ M_fs_m3, 0x0C8A
.equ M_fs_m4, 0x0C93
.equ M_fs_m5, 0x0C9C
.equ M_fs_m6, 0x0CA3
.equ M_fs_m7, 0x0CA9
.equ M_fs_m8, 0x0CB1
.equ M_fs_msgs, 0x0CB6
.equ M_wc_try, 0x0CBE
.equ M_wt_ent, 0x0CC4
.equ M_wt_cmp, 0x0CC8
.equ M_wt_u, 0x0CD0
.equ M_wt_term, 0x0CD8
.equ M_wt_skip, 0x0CDD
.equ M_wt_hit, 0x0CE3
.equ M_wt_none, 0x0CE6
.equ M_fp_putc, 0x0CEB
.equ M_fp_puts, 0x0CED
.equ M_fp_getc, 0x0CEF
.equ M_fp_putsp, 0x0CF1
.equ M_fp_main, 0x0CF4
.equ M_fp_parse, 0x0CF7
.equ M_rl_main, 0x0CFA
.equ M_rl_lp, 0x0D05
.equ M_rl_dp, 0x0D06
.equ M_rl_i1, 0x0D2D
.equ M_rl_i2, 0x0D36
.equ M_rl_bs, 0x0D42
.equ M_rl_dl, 0x0D46
.equ M_rl_del, 0x0D48
.equ M_rl_d1, 0x0D4A
.equ M_rl_d2, 0x0D53
.equ M_rl_lf, 0x0D56
.equ M_rl_rt, 0x0D58
.equ M_rl_hm, 0x0D5A
.equ M_rl_nd, 0x0D5E
.equ M_rl_up, 0x0D60
.equ M_rl_dn, 0x0D61
.equ M_rl_esc, 0x0D62
.equ M_rl_end, 0x0D63
.equ M_rl_l1, 0x0D64
.equ M_rl_r1, 0x0D69
.equ M_rl_ed, 0x0D71
.equ M_rl_ed1, 0x0D73
.equ M_rl_ed2, 0x0D77
.equ M_rl_ret, 0x0D79
.equ M_rl_tl, 0x0D7A
.equ M_rl_t1, 0x0D80
.equ M_rl_t2, 0x0D89
.equ M_rl_t3, 0x0D90
.equ M_rl_t4, 0x0D97
.equ M_msg_banner, 0x0D9C
.equ M_msg_prompt, 0x0DA9
.equ M_msg_colon, 0x0DAC
.equ M_msg_err, 0x0DAE
.equ M_msg_help, 0x0DB1
.equ M_TAB_N, 0x0E9A
.equ M_TAB_S, 0x0ECD
.equ M_rp_lp, 0x0F60
.equ M_rl_end2, 0x0F61
.equ M_rl_up2, 0x0F73
.equ M_rl_dn2, 0x0F7B
.equ M_rl_hs, 0x0F81
.equ M_rl_h1, 0x0F83
.equ M_rl_h2, 0x0F89
.equ M_rl_h3, 0x0F99
.equ M_rl_h4, 0x0FA3
.equ M_rl_esc2, 0x0FA6
.equ M_rl_et, 0x0FB7
.equ M_rl_sv, 0x0FBF
.equ M_rl_s1, 0x0FCE
.equ M_rl_s2, 0x0FD8
.equ M_rl_sr, 0x0FE5
.equ M_rl_pol, 0x0FE6
.equ M_rl_p1, 0x0FEC
.equ M_rl_p2, 0x0FF4
; Partie 2 : outils/monitor_ext.asm
; =============================================================================
;  monitor_ext.asm : EXTENSION DU MONITEUR, 0x9000-0x9FFF (rapport 08, phase M6)
;
;  Ce fichier est assemblé par outils/mk_monitor_ext.py, qui ajoute DEVANT lui :
;    - les .equ du moniteur (SECBUF, FS_N, E_NOTF, ...) et, pour chaque étiquette du moniteur, un .equ M_<nom>
;      (l'extension est trop loin du moniteur pour des CALL directs) ;
;    - APRÈS lui : des relais « rl_<nom> » (LI R3, adresse ; JALR R0, R3, 0) pour les routines du moniteur qu'il appelle.
;  Dans ce fichier on écrit donc simplement « CALL fat_get » : le script le remplace par « CALL rl_fat_get ».
;
;  Ce qu'il contient :
;    0x9000  entrée API : opérations 6 à 10 de l'API fichiers 0x15 (lecture et écriture EN FLUX)
;    0x9001  commande BK [a] [b]  : affiche ou change BANK0 / BANK1
;    0x9002  commande MT [n] [s]  : test de la SDRAM (n banques, pause de s secondes)
;    0x9003  commande GIF nom.ima : lecteur de GIF animé (rapport 14), texte généré par outils/gif_ext.py
;    0x9004  caractère d'un nom 8.3 : majuscule et refus des caractères interdits en FAT (appelé par fs_pname du moniteur)
;    0x9005  table des mots-commandes du moniteur (FS, LS, CAT, …, CP), lue par wc_try
;    ls /usb et cp /usb/… /sd/… (ou /sd/… /usb/…) : lancent USB.IMX, qui lit la ligne tapée (rapport 15 §21)
;
;  Conventions (comme le moniteur) : arguments R1-R4, résultat R1, R6 = pile, R7 = retour.
;  Les routines du moniteur détruisent R1-R3 et gardent R4-R5. Les macros LDV, STV, CP32, ADDK... sont celles d'asmpp.py.
;
;  ---- API en flux : ce que le programme voit ----
;    op 6  ouvrir en lecture   nom déjà choisi (op 1)                       → R1
;    op 7  lire la suite       R2 = destination, R3 = mode, R4 = nb max de mots → R1, R2 = mots lus (0 = fin du fichier)
;                              mode 0 : 2 octets par mot (octet haut d'abord) ; mode 1 : 1 octet par mot, CR supprimés
;    op 8  créer en écriture   nom déjà choisi (op 1) ; remplace le fichier s'il existe (l'ancien n'est libéré qu'à la fermeture)
;    op 9  ajouter à la fin    R2 = source, R3 = mode (0 ou 1, comme op 7, mais CR conservés), R4 = nombre d'OCTETS → R1
;                              n'importe quelle taille (R4 = 0 accepté) ; le dernier secteur partiel est relu et complété
;    op 10 fermer              écrit la taille et le 1er cluster dans le dossier ; libère l'ancien contenu → R1
;  Un seul flux de lecture et un seul flux d'écriture à la fois, ouverts ensemble si on veut (copie). Entre op 8 et op 10 :
;  ne PAS utiliser les opérations 4 et 5 (elles se serviraient des mêmes variables). Le nom (op 1) peut changer : l'extension
;  garde sa propre copie du nom du fichier en cours d'écriture.
; =============================================================================

.equ E_STATE,  0x1009         ; flux non ouvert (op 7, 9, 10 sans op 6 / 8 réussie)

.equ XBANK0,   0xF060
.equ XBANK1,   0xF061
.equ XWIN0,    0xA000
.equ XWIN1,    0xC000

; ---- variables : RAM haute 0x7E80-0x7E9F (le moniteur n'y met rien : l'historique de ligne est en 0x7E00-0x7E7F) ----
.equ X_RON,    0x7E80         ; 1 = flux de lecture ouvert
.equ X_RCL,    0x7E81         ; (2) cluster courant de la lecture
.equ X_RSEC,   0x7E83         ; secteur courant dans ce cluster
.equ X_ROFF,   0x7E84         ; octet courant dans ce secteur (0..511)
.equ X_RREM,   0x7E85         ; (2) octets restants du fichier
.equ X_WON,    0x7E87         ; 1 = flux d'écriture ouvert
.equ X_WN,     0x7E88         ; (6) copie du nom (FS_N) du fichier en cours d'écriture   → 0x7E88-0x7E8D
; temporaires (une seule opération ou commande à la fois les utilise)
.equ X_DST,    0x7E8E         ; op 7 : destination ; MT : nombre de banques
.equ X_MODE,   0x7E8F         ; op 7 : mode ; MT : pause en secondes
.equ X_MAX,    0x7E90         ; op 7 : nombre maximal de mots ; MT : erreurs
.equ X_CNT,    0x7E91         ; op 7 : mots écrits ; MT : banque en cours
.equ X_HAVE,   0x7E92         ; op 7 : 1 = le secteur courant est dans SECBUF ; MT : BANK0 d'origine
.equ X_ODD,    0x7E93         ; op 7 : un octet haut attend dans X_HOLD ; MT : BANK1 d'origine
.equ X_HOLD,   0x7E94
.equ X_SRC,    0x7E95         ; op 9 : adresse de la source
.equ X_SMODE,  0x7E96         ; op 9 : mode de la source
.equ X_SODD,   0x7E97         ; op 9 : mode 0, l'octet haut du mot courant est déjà pris
.equ X_N,      0x7E98         ; op 9 : octets restants à ajouter
.equ X_C,      0x7E99         ; op 9 : octets de ce tour (au plus un secteur)
.equ X_BO,     0x7E9A         ; op 9 : position dans le secteur (taille actuelle modulo 512)
.equ X_POS,    0x7E9B         ; op 9 : numéro du secteur dans le cluster courant
.equ X_NB,     0x7E8E
.equ X_SECS,   0x7E8F
.equ X_ERR,    0x7E90
.equ X_BK,     0x7E91
.equ X_SV0,    0x7E92
.equ X_SV1,    0x7E93

; ---- 0x97FD EXT_BOOT : démarrage automatique (x_boot, plus bas), appelé par init du moniteur. Adresse fixe : la table de
;      0x9000 est pleine (0x9005 = EXT_TAB). Pas en 0x9FFD : avec 3 mots tout en haut, Gowin ne range plus la ROM dans ses
;      4 BSRAM (7 BSRAM + 1 056 LUT, et CPU_VIDEO = 1 ne tient plus) ; le code doit donc finir avant 0x97FD ----
.org 0x97FD
        LI   R5, x_boot
        JALR R0, R5, 0

.org 0x9000
; ---- table d'entrée (adresses fixes, utilisées par le moniteur : EXT_API, EXT_BK, EXT_MT) ----
        J    x_api              ; 0x9000
        J    x_bk               ; 0x9001
        J    x_mt               ; 0x9002
        JAL  x_gif              ; 0x9003 (JAL : x_gif est à la fin de la ROM, trop loin pour un J ; R7 écrasé sans importance)
        J    x_pnup             ; 0x9004 EXT_PNUP (R7 = retour dans fs_pname : surtout pas de JAL)

; ---- 0x9005 EXT_TAB : mots-commandes du moniteur : nom (0 final) puis adresse du gestionnaire ; 0 = fin (voir wc_try) ----
; Un gestionnaire reçoit R4 = reste de la ligne (sur l'espace ou le 0 qui suit le mot) et finit par un saut à main.
x_tab:  .string "FS"
        .word M_cmd_fs
        .string "LS"
        .word x_ls
        .string "CAT"
        .word M_cmd_cat
        .string "RM"
        .word M_cmd_rm
        .string "RUN"
        .word M_cmd_run
        .string "CP"
        .word x_usb
        .string "BK"
        .word x_bk
        .string "MT"
        .word x_mt
        .string "GIF"
        .word x_gif
        .word 0

; ---- x_pnup : R1 = caractère d'un nom tapé → R1 = majuscule. Interdit en FAT (< 0x20 ou " * + , / : ; < = > ? [ \ ] |) : saute
;      à pn_bad dans fs_pname (nom invalide). Garde R4 et R5 ; détruit R2, R3. ----
x_pnup: LLI  R2, 0x61
        CMP  R1, R2
        BLTU x_pn_u
        LLI  R2, 0x7B
        CMP  R1, R2
        BGEU x_pn_u
        ADDI R1, R1, -32
x_pn_u: LLI  R2, 0x20
        CMP  R1, R2
        BLTU x_pn_b
        LI   R2, x_pn_t
x_pn_l: LW   R3, 0(R2)
        TST  R3
        BEQ  x_pn_r
        CMP  R1, R3
        BEQ  x_pn_b
        ADDI R2, R2, 1
        J    x_pn_l
x_pn_r: RET
x_pn_b: LI   R3, M_pn_bad
        JALR R0, R3, 0
x_pn_t: .word 0x22, 0x2A, 0x2B, 0x2C, 0x2F, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x5B, 0x5C, 0x5D, 0x7C, 0

; =============================================================================
;  GIF nom.ima : équivaut à « run gif.imx nom.ima » (le texte de x_gif est ajouté par outils/mk_monitor_ext.py).
; =============================================================================

; =============================================================================
;  API : R1 = opération (6 à 10). Appelée par JALR R7 depuis fs_api ; R2-R4 = arguments du programme.
; =============================================================================
x_api:  PUSH R7
        ADDI R5, R1, -6
        BNE  x_a7
        CALL x_ropen
        J    x_aret
x_a7:   ADDI R5, R1, -7
        BNE  x_a8
        CALL x_rread
        J    x_aret
x_a8:   ADDI R5, R1, -8
        BNE  x_a9
        CALL x_wopen
        J    x_aret
x_a9:   ADDI R5, R1, -9
        BNE  x_a10
        CALL x_wapp
        J    x_aret
x_a10:  ADDI R5, R1, -10
        BNE  x_abad
        CALL x_wclose
        J    x_aret
x_abad: LI   R1, E_NAME         ; opération inconnue
x_aret: POP  R7
        RET

; ---- accès à la console par la table de saut (saut sans lien : la routine rend la main à l'appelant de x_...) ----
x_putc: LLI  R2, 0x10
        JALR R0, R2, 0
x_puts: LLI  R2, 0x12
        JALR R0, R2, 0
x_hex:  LLI  R2, 0x13
        JALR R0, R2, 0
x_main: LI   R3, M_main         ; retour au prompt (la pile est remise à neuf par main)
        JALR R0, R3, 0

; =============================================================================
;  BK [a] [b] : sans argument, affiche BANK0 et BANK1 ; avec a : BANK0 = a ; avec a et b : BANK0 = a, BANK1 = b (0..1FF)
; =============================================================================
x_bk:   MOV  R1, R4
        CALL rl_parse_hex          ; R1 = valeur, R2 = pointeur après le nombre, R3 = 0 si un nombre a été lu
        TST  R3
        BEQ  x_bk_a
        LW   R1, 0(R2)          ; pas de nombre : soit la ligne est finie (on affiche), soit c'est du texte (« ? »)
        TST  R1
        BNE  x_bk_e
        J    x_bk_p
x_bk_a: MOV  R4, R2
        LI   R2, 0x200
        CMP  R1, R2
        BGEU x_bk_e             ; une banque va de 0 à 0x1FF
        LI   R2, XBANK0
        SW   R1, 0(R2)
        MOV  R1, R4
        CALL rl_parse_hex
        TST  R3
        BEQ  x_bk_b
        LW   R1, 0(R2)
        TST  R1
        BNE  x_bk_e
        J    x_bk_p
x_bk_b: LI   R2, 0x200
        CMP  R1, R2
        BGEU x_bk_e
        LI   R2, XBANK1
        SW   R1, 0(R2)
x_bk_p: LI   R1, x_sb0
        CALL x_puts
        LI   R2, XBANK0
        LW   R1, 0(R2)
        CALL x_hex
        LI   R1, x_sb1
        CALL x_puts
        LI   R2, XBANK1
        LW   R1, 0(R2)
        CALL x_hex
        LLI  R1, 13
        CALL x_putc
        J    x_main
x_bk_e: LI   R1, M_msg_err      ; « ? »
        CALL x_puts
        J    x_main

; =============================================================================
;  MT [n] [s] : test de la SDRAM, DESTRUCTIF (écrase les banques 0 à n-1 ; n = 0x200 par défaut = les 8 Mo, 1..0x200).
;  1. écrit chaque banque par la fenêtre 0 avec le motif  mot = (n° de mot dans la banque) XOR (n° de banque × 0x9E37)
;  2. relit tout par la fenêtre 1 (banque dans BANK1) ; 3. pause de s secondes (10 par défaut : le rafraîchissement doit
;  tenir les données) ; 4. relit une 2e fois. BANK0 et BANK1 sont remis comme avant. Affiche OK ou les erreurs.
; =============================================================================
x_mt:   LI   R1, 0x200
        LI   R2, X_NB   ; STV  R1, X_NB, R2
        SW   R1, 0(R2)
        LLI  R1, 10
        LI   R2, X_SECS   ; STV  R1, X_SECS, R2
        SW   R1, 0(R2)
        MOV  R1, R4
        CALL rl_parse_hex
        TST  R3
        BEQ  x_mt_a
        LW   R1, 0(R2)          ; pas de nombre : ligne finie (valeurs par défaut) ou du texte (« ? »)
        TST  R1
        BNE  x_mt_e
        J    x_mt_go
x_mt_a: MOV  R4, R2
        TST  R1
        BEQ  x_mt_e             ; 0 banque : refusé
        LI   R2, 0x201
        CMP  R1, R2
        BGEU x_mt_e
        LI   R2, X_NB   ; STV  R1, X_NB, R2
        SW   R1, 0(R2)
        MOV  R1, R4
        CALL rl_parse_hex
        TST  R3
        BEQ  x_mt_b
        LW   R1, 0(R2)
        TST  R1
        BNE  x_mt_e
        J    x_mt_go
x_mt_b: LI   R2, X_SECS   ; x_mt_b: STV  R1, X_SECS, R2
SW   R1, 0(R2)
x_mt_go:
        LI   R2, XBANK0
        LW   R1, 0(R2)
        LI   R3, X_SV0   ; STV  R1, X_SV0, R3
        SW   R1, 0(R3)
        LI   R2, XBANK1
        LW   R1, 0(R2)
        LI   R3, X_SV1   ; STV  R1, X_SV1, R3
        SW   R1, 0(R3)
        LI   R1, X_ERR   ; STV  R0, X_ERR, R1
        SW   R0, 0(R1)
        LI   R1, x_s1
        CALL x_puts
        CALL x_mtw
        LI   R1, x_s2
        CALL x_puts
        CALL x_mtv
        LI   R1, x_s3
        CALL x_puts
        CALL x_mtp
        LI   R1, x_s4
        CALL x_puts
        CALL x_mtv
        LI   R1, X_SV0   ; LDV  R1, X_SV0
        LW   R1, 0(R1)
        LI   R2, XBANK0
        SW   R1, 0(R2)
        LI   R1, X_SV1   ; LDV  R1, X_SV1
        LW   R1, 0(R1)
        LI   R2, XBANK1
        SW   R1, 0(R2)
        LI   R1, X_ERR   ; LDV  R1, X_ERR
        LW   R1, 0(R1)
        TST  R1
        BNE  x_mt_ko
        LI   R1, x_sok
        CALL x_puts
        J    x_main
x_mt_ko: LI  R1, x_sko
        CALL x_puts
        LI   R1, X_ERR   ; LDV  R1, X_ERR
        LW   R1, 0(R1)
        CALL x_hex
        LLI  R1, 13
        CALL x_putc
        J    x_main
x_mt_e: LI   R1, M_msg_err
        CALL x_puts
        J    x_main

; x_mtw : écriture des banques 0 à NB-1 par la fenêtre 0
x_mtw:  PUSH R7
        LI   R1, X_BK   ; STV  R0, X_BK, R1
        SW   R0, 0(R1)
x_mw_b: LI   R1, X_BK   ; x_mw_b: LDV  R1, X_BK
LW   R1, 0(R1)
        LI   R2, X_NB   ; LDV  R2, X_NB
        LW   R2, 0(R2)
        CMP  R1, R2
        BGEU x_mw_r
        LI   R2, XBANK0
        SW   R1, 0(R2)
        LI   R2, 0x9E37
        MUL  R3, R1, R2         ; K = banque × 0x9E37 (16 bits)
        LI   R2, XWIN0
        XOR  R3, R3, R2         ; adresse XOR K' = (n° de mot) XOR K, pour une adresse 0xA000 + n° de mot
        LI   R1, XWIN0
        LI   R5, XWIN1          ; fin de la fenêtre 0
x_mw_w: XOR  R2, R1, R3
        SW   R2, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R5
        BNE  x_mw_w
        LI   R1, X_BK   ; LDV  R1, X_BK
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, X_BK   ; STV  R1, X_BK, R2
        SW   R1, 0(R2)
        J    x_mw_b
x_mw_r: POP  R7
        RET

; x_mtv : relecture par la fenêtre 1 (banque dans BANK1) ; compte les erreurs
x_mtv:  PUSH R7
        LI   R1, X_BK   ; STV  R0, X_BK, R1
        SW   R0, 0(R1)
x_mv_b: LI   R1, X_BK   ; x_mv_b: LDV  R1, X_BK
LW   R1, 0(R1)
        LI   R2, X_NB   ; LDV  R2, X_NB
        LW   R2, 0(R2)
        CMP  R1, R2
        BGEU x_mv_r
        LI   R2, XBANK1
        SW   R1, 0(R2)
        LI   R2, 0x9E37
        MUL  R3, R1, R2
        LI   R2, XWIN1
        XOR  R3, R3, R2         ; adresse (0xC000 + n° de mot) XOR K'' = (n° de mot) XOR K
        LI   R1, XWIN1
        LI   R5, 0xE000         ; fin de la fenêtre 1
x_mv_w: LW   R4, 0(R1)
        XOR  R2, R1, R3
        CMP  R4, R2
        BNE  x_mv_bad
x_mv_nx: ADDI R1, R1, 1
        CMP  R1, R5
        BNE  x_mv_w
        LI   R1, X_BK   ; LDV  R1, X_BK
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, X_BK   ; STV  R1, X_BK, R2
        SW   R1, 0(R2)
        J    x_mv_b
x_mv_bad:
        CALL x_mterr            ; R1 = adresse lue, R2 = attendu, R4 = lu ; garde R1, R3, R5
        J    x_mv_nx
x_mv_r: POP  R7
        RET

; x_mterr : une erreur. Compte (sans dépasser 0xFFFF) et détaille les 4 premières. Garde R1, R3, R5.
x_mterr:
        PUSH R7
        PUSH R1
        PUSH R3
        PUSH R5
        PUSH R2
        PUSH R4                 ; pile : R4 en 0(R6), R2 en 1, R5 en 2, R3 en 3, R1 en 4
        LI   R1, X_ERR   ; LDV  R1, X_ERR
        LW   R1, 0(R1)
        ADDI R2, R1, 1
        BEQ  x_me_n             ; déjà 0xFFFF : on ne compte plus
        LI   R3, X_ERR   ; STV  R2, X_ERR, R3
        SW   R2, 0(R3)
x_me_n: LLI  R2, 4
        CMP  R1, R2
        BGEU x_me_r             ; seules les 4 premières erreurs sont détaillées
        LI   R1, x_se1
        CALL x_puts
        LI   R1, X_BK   ; LDV  R1, X_BK
        LW   R1, 0(R1)
        CALL x_hex
        LI   R1, x_se2
        CALL x_puts
        LW   R1, 4(R6)
        LI   R2, 0x1FFF
        AND  R1, R1, R2
        CALL x_hex
        LI   R1, x_se3
        CALL x_puts
        LW   R1, 1(R6)
        CALL x_hex
        LI   R1, x_se4
        CALL x_puts
        LW   R1, 0(R6)
        CALL x_hex
        LLI  R1, 13
        CALL x_putc
x_me_r: POP  R4
        POP  R2
        POP  R5
        POP  R3
        POP  R1
        POP  R7
        RET

; x_mtp : pause de X_SECS secondes (TIMER = millisecondes, 16 bits)
x_mtp:  PUSH R7
x_mp_s: LI   R1, X_SECS   ; x_mp_s: LDV  R1, X_SECS
LW   R1, 0(R1)
        TST  R1
        BEQ  x_mp_r
        ADDI R1, R1, -1
        LI   R2, X_SECS   ; STV  R1, X_SECS, R2
        SW   R1, 0(R2)
        LI   R2, TIMER
        LW   R4, 0(R2)
x_mp_w: LW   R1, 0(R2)
        SUB  R1, R1, R4
        LI   R3, 1000
        CMP  R1, R3
        BLTU x_mp_w
        J    x_mp_s
x_mp_r: POP  R7
        RET

x_sb0:  .string "BANK0="
x_sb1:  .string " BANK1="
x_s1:   .string "MT : ecriture\r"
x_s2:   .string "MT : verification 1\r"
x_s3:   .string "MT : pause\r"
x_s4:   .string "MT : verification 2\r"
x_sok:  .string "MT : OK\r"
x_sko:  .string "MT : ECHEC, erreurs : "
x_se1:  .string "ERR banque "
x_se2:  .string " mot "
x_se3:  .string " attendu "
x_se4:  .string " lu "

; =============================================================================
;  Lecture en flux
;  Etat : X_RCL (cluster), X_RSEC (secteur dans le cluster), X_ROFF (octet dans le secteur), X_RREM (octets restants).
;  Chaque appel de l'op 7 relit le secteur courant (SECBUF sert à d'autres opérations entre deux appels).
; =============================================================================
; ---- op 6 : ouvrir en lecture ----
x_ropen:
        PUSH R7
        LI   R2, X_RON   ; STV  R0, X_RON, R2      ; fermé tant que l'ouverture n'a pas réussi
        SW   R0, 0(R2)
        CALL rl_fs_ens
        TST  R1
        BNE  x_ro_r
        CALL rl_fs_find
        TST  R1
        BNE  x_ro_r
        LI   R1, FS_ATTR   ; LDV  R1, FS_ATTR
        LW   R1, 0(R1)
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  x_ro_f
        LI   R1, E_ISDIR
        J    x_ro_r
x_ro_f: LI   R1, X_RREM   ; x_ro_f: CP32 X_RREM, FS_SIZE
LI   R2, FS_SIZE
CALL rl_m32cp
        LI   R1, X_RCL   ; CP32 X_RCL, FS_CL
        LI   R2, FS_CL
        CALL rl_m32cp
        LI   R2, X_RSEC   ; STV  R0, X_RSEC, R2
        SW   R0, 0(R2)
        LI   R2, X_ROFF   ; STV  R0, X_ROFF, R2
        SW   R0, 0(R2)
        LLI  R1, 1
        LI   R2, X_RON   ; STV  R1, X_RON, R2
        SW   R1, 0(R2)
        MOV  R1, R0
x_ro_r: POP  R7
        RET

; ---- op 7 : lire la suite (R2 = destination, R3 = mode, R4 = nombre maximal de mots) → R1, R2 = mots écrits ----
x_rread:
        PUSH R7
        PUSH R4
        PUSH R5
        LI   R5, X_RON   ; LDV  R5, X_RON
        LW   R5, 0(R5)
        TST  R5
        BEQ  x_rr_st
        LI   R5, X_DST   ; STV  R2, X_DST, R5
        SW   R2, 0(R5)
        LI   R5, X_MODE   ; STV  R3, X_MODE, R5
        SW   R3, 0(R5)
        LI   R5, X_MAX   ; STV  R4, X_MAX, R5
        SW   R4, 0(R5)
        LI   R5, X_CNT   ; STV  R0, X_CNT, R5
        SW   R0, 0(R5)
        LI   R5, X_HAVE   ; STV  R0, X_HAVE, R5
        SW   R0, 0(R5)
        LI   R5, X_ODD   ; STV  R0, X_ODD, R5
        SW   R0, 0(R5)
x_rr_lp:
        LI   R1, X_RREM         ; fichier fini ?
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BEQ  x_rr_eof
        LI   R1, X_ODD   ; LDV  R1, X_ODD          ; un octet haut en attente : on finit son mot même si la limite est atteinte
        LW   R1, 0(R1)
        TST  R1
        BNE  x_rr_go
        LI   R1, X_CNT   ; LDV  R1, X_CNT
        LW   R1, 0(R1)
        LI   R2, X_MAX   ; LDV  R2, X_MAX
        LW   R2, 0(R2)
        CMP  R1, R2
        BGEU x_rr_end           ; il n'y a plus de place pour un mot
x_rr_go:
        LI   R1, X_HAVE   ; LDV  R1, X_HAVE         ; le secteur courant est-il chargé ?
        LW   R1, 0(R1)
        TST  R1
        BNE  x_rr_by
        CALL x_rload
        TST  R1
        BNE  x_rr_ret
x_rr_by:
        LI   R1, X_ROFF   ; LDV  R1, X_ROFF         ; octet courant
        LW   R1, 0(R1)
        LLI  R2, 1
        SRL  R3, R1, R2
        LI   R2, SECBUF
        ADD  R3, R3, R2
        LW   R3, 0(R3)          ; le mot qui le contient
        LLI  R2, 1
        AND  R2, R1, R2
        BNE  x_rr_lo
        LLI  R2, 8
        SRL  R3, R3, R2         ; indice pair : octet haut
x_rr_lo:
        LLI  R2, 0xFF
        AND  R4, R3, R2         ; R4 = l'octet
        ADDI R1, R1, 1          ; avance : position, octets restants
        LI   R2, X_ROFF   ; STV  R1, X_ROFF, R2
        SW   R1, 0(R2)
        LI   R1, X_RREM   ; SUBK X_RREM, 1
        LLI  R2, 1
        CALL rl_m32subk
        LI   R1, X_ROFF   ; LDV  R1, X_ROFF
        LW   R1, 0(R1)
        LI   R2, 512
        CMP  R1, R2
        BNE  x_rr_em
        LI   R2, X_ROFF   ; STV  R0, X_ROFF, R2     ; fin du secteur : le suivant (cluster suivant quand SECS = SPC, dans x_rload)
        SW   R0, 0(R2)
        LI   R2, X_HAVE   ; STV  R0, X_HAVE, R2
        SW   R0, 0(R2)
        LI   R1, X_RSEC   ; LDV  R1, X_RSEC
        LW   R1, 0(R1)
        ADDI R1, R1, 1
        LI   R2, X_RSEC   ; STV  R1, X_RSEC, R2
        SW   R1, 0(R2)
x_rr_em:
        LI   R1, X_MODE   ; LDV  R1, X_MODE
        LW   R1, 0(R1)
        TST  R1
        BNE  x_rr_m1
        LI   R1, X_ODD   ; LDV  R1, X_ODD          ; mode 0 : 2 octets par mot, octet haut d'abord
        LW   R1, 0(R1)
        TST  R1
        BNE  x_rr_od
        LLI  R2, 8
        SLL  R1, R4, R2
        LI   R2, X_HOLD   ; STV  R1, X_HOLD, R2
        SW   R1, 0(R2)
        LLI  R1, 1
        LI   R2, X_ODD   ; STV  R1, X_ODD, R2
        SW   R1, 0(R2)
        J    x_rr_lp
x_rr_od:
        LI   R1, X_HOLD   ; LDV  R1, X_HOLD
        LW   R1, 0(R1)
        OR   R1, R1, R4
        LI   R2, X_ODD   ; STV  R0, X_ODD, R2
        SW   R0, 0(R2)
        J    x_rr_put
x_rr_m1:
        LLI  R2, 13             ; mode 1 : un octet par mot, CR supprimés
        CMP  R4, R2
        BEQ  x_rr_lp
        MOV  R1, R4
x_rr_put:                       ; écrit le mot R1 à la destination
        LI   R2, X_DST   ; LDV  R2, X_DST
        LW   R2, 0(R2)
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        LI   R3, X_DST   ; STV  R2, X_DST, R3
        SW   R2, 0(R3)
        LI   R2, X_CNT   ; LDV  R2, X_CNT
        LW   R2, 0(R2)
        ADDI R2, R2, 1
        LI   R3, X_CNT   ; STV  R2, X_CNT, R3
        SW   R2, 0(R3)
        J    x_rr_lp
x_rr_eof:
        LI   R1, X_ODD   ; LDV  R1, X_ODD          ; mode 0 : dernier octet seul, complété par 0
        LW   R1, 0(R1)
        TST  R1
        BEQ  x_rr_end
        LI   R1, X_HOLD   ; LDV  R1, X_HOLD
        LW   R1, 0(R1)
        LI   R2, X_ODD   ; STV  R0, X_ODD, R2
        SW   R0, 0(R2)
        LI   R2, X_DST   ; LDV  R2, X_DST
        LW   R2, 0(R2)
        SW   R1, 0(R2)
        ADDI R2, R2, 1
        LI   R3, X_DST   ; STV  R2, X_DST, R3
        SW   R2, 0(R3)
        LI   R2, X_CNT   ; LDV  R2, X_CNT
        LW   R2, 0(R2)
        ADDI R2, R2, 1
        LI   R3, X_CNT   ; STV  R2, X_CNT, R3
        SW   R2, 0(R3)
x_rr_end:
        MOV  R1, R0
x_rr_ret:
        LI   R2, X_CNT   ; LDV  R2, X_CNT          ; R2 = mots écrits (R1 déjà posé)
        LW   R2, 0(R2)
        POP  R5
        POP  R4
        POP  R7
        RET
x_rr_st:
        LI   R1, E_STATE
        J    x_rr_ret

; x_rload : charge dans SECBUF le secteur (X_RCL, X_RSEC), après être passé au cluster suivant si X_RSEC = SPC → R1 = 0 / code
x_rload:
        PUSH R7
        LI   R1, X_RSEC   ; LDV  R1, X_RSEC
        LW   R1, 0(R1)
        LI   R2, FS_SPC   ; LDV  R2, FS_SPC
        LW   R2, 0(R2)
        CMP  R1, R2
        BLTU x_rl_ok
        LI   R1, CLU   ; CP32 CLU, X_RCL         ; fin du cluster : suivant dans la chaîne
        LI   R2, X_RCL
        CALL rl_m32cp
        CALL rl_fat_get
        TST  R1
        BNE  x_rl_r
        CALL rl_nxt_end
        TST  R1
        BNE  x_rl_cor           ; la chaîne s'arrête alors qu'il reste des octets
        LI   R1, X_RCL   ; CP32 X_RCL, NXT
        LI   R2, NXT
        CALL rl_m32cp
        LI   R2, X_RSEC   ; STV  R0, X_RSEC, R2
        SW   R0, 0(R2)
x_rl_ok:
        LI   R1, X_RCL          ; cluster 0 ou 1 : FAT incohérente
        LW   R2, 1(R1)
        TST  R2
        BNE  x_rl_g
        LW   R2, 0(R1)
        LLI  R3, 2
        CMP  R2, R3
        BLTU x_rl_cor
x_rl_g: LI   R1, CLU   ; x_rl_g: CP32 CLU, X_RCL
LI   R2, X_RCL
CALL rl_m32cp
        CALL rl_clu2lba
        LI   R2, X_RSEC   ; LDV  R2, X_RSEC
        LW   R2, 0(R2)
        LI   R1, LBA
        CALL rl_m32addk
        LI   R2, SECBUF
        CALL rl_lba_rd
        TST  R1
        BNE  x_rl_r
        LLI  R1, 1
        LI   R2, X_HAVE   ; STV  R1, X_HAVE, R2
        SW   R1, 0(R2)
        MOV  R1, R0
        J    x_rl_r
x_rl_cor:
        LI   R1, E_CORR
x_rl_r: POP  R7
        RET

; =============================================================================
;  Écriture en flux
;  Etat (variables du moniteur, voir fs_wr) : W_DLBA, W_DOFF, W_NEW (entrée de dossier), W_OCL (ancien contenu), W_FC (1er
;  cluster), PREV (dernier cluster), FS_LEN (octets écrits). Tout est écrit sur la carte à chaque appel (secteur partiel
;  complété par des 0), sauf l'entrée de dossier, mise à jour à la fermeture : sans fermeture l'ancien fichier reste intact.
; =============================================================================
; ---- op 8 : créer en écriture ----
x_wopen:
        PUSH R7
        PUSH R4
        PUSH R5
        LI   R2, X_WON   ; STV  R0, X_WON, R2
        SW   R0, 0(R2)
        CALL rl_fs_ens
        TST  R1
        BNE  x_wo_r
        CALL rl_fsi_inv
        TST  R1
        BNE  x_wo_r
        CALL rl_fs_find
        TST  R1
        BEQ  x_wo_ex
        LI   R2, E_NOTF
        CMP  R1, R2
        BNE  x_wo_r
        CALL rl_fs_slot            ; nouveau fichier : une entrée libre
        TST  R1
        BNE  x_wo_r
        LI   R1, W_OCL   ; CLR32 W_OCL
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LLI  R1, 1
        LI   R2, W_NEW   ; STV  R1, W_NEW, R2
        SW   R1, 0(R2)
        J    x_wo_go
x_wo_ex:
        LI   R1, FS_ATTR   ; LDV  R1, FS_ATTR
        LW   R1, 0(R1)
        LLI  R2, 0x10
        AND  R1, R1, R2
        BEQ  x_wo_e2
        LI   R1, E_ISDIR
        J    x_wo_r
x_wo_e2:
        LI   R1, W_OCL   ; CP32 W_OCL, FS_CL       ; remplacement : l'ancien contenu est libéré à la fermeture
        LI   R2, FS_CL
        CALL rl_m32cp
        LI   R2, W_NEW   ; STV  R0, W_NEW, R2
        SW   R0, 0(R2)
x_wo_go:
        LI   R1, W_DLBA   ; CP32 W_DLBA, DLBA
        LI   R2, DLBA
        CALL rl_m32cp
        LI   R1, DOFF   ; LDV  R1, DOFF
        LW   R1, 0(R1)
        LI   R2, W_DOFF   ; STV  R1, W_DOFF, R2
        SW   R1, 0(R2)
        LI   R1, W_FC   ; CLR32 W_FC
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, PREV   ; CLR32 PREV
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        LI   R1, FS_LEN   ; CLR32 FS_LEN
        SW   R0, 0(R1)
        SW   R0, 1(R1)
        MOV  R4, R0             ; copie du nom FS_N → X_WN (6 mots)
x_wo_n: LI   R1, FS_N
        ADD  R1, R1, R4
        LW   R2, 0(R1)
        LI   R1, X_WN
        ADD  R1, R1, R4
        SW   R2, 0(R1)
        ADDI R4, R4, 1
        LLI  R2, 6
        CMP  R4, R2
        BNE  x_wo_n
        LLI  R1, 1
        LI   R2, X_WON   ; STV  R1, X_WON, R2
        SW   R1, 0(R2)
        MOV  R1, R0
x_wo_r: POP  R5
        POP  R4
        POP  R7
        RET

; ---- op 9 : ajouter à la fin (R2 = source, R3 = mode, R4 = nombre d'octets) → R1 ----
x_wapp: PUSH R7
        PUSH R4
        PUSH R5
        LI   R5, X_WON   ; LDV  R5, X_WON
        LW   R5, 0(R5)
        TST  R5
        BEQ  x_wa_st
        LI   R5, X_SRC   ; STV  R2, X_SRC, R5
        SW   R2, 0(R5)
        LI   R5, X_SMODE   ; STV  R3, X_SMODE, R5
        SW   R3, 0(R5)
        LI   R5, X_SODD   ; STV  R0, X_SODD, R5
        SW   R0, 0(R5)
        LI   R5, X_N   ; STV  R4, X_N, R5
        SW   R4, 0(R5)
x_wa_lp:
        LI   R1, X_N   ; LDV  R1, X_N
        LW   R1, 0(R1)
        TST  R1
        BEQ  x_wa_ok
        CALL x_wpos             ; X_BO = taille mod 512, X_POS = secteur dans le cluster
        LI   R1, X_BO   ; LDV  R1, X_BO
        LW   R1, 0(R1)
        TST  R1
        BNE  x_wa_rm
        LI   R1, X_POS   ; LDV  R1, X_POS          ; début de secteur ; début de cluster aussi ?
        LW   R1, 0(R1)
        TST  R1
        BNE  x_wa_nn
        CALL x_wnew             ; oui : cluster neuf, relié à la chaîne
        TST  R1
        BNE  x_wa_r
x_wa_nn:
        CALL x_wchunk
        LI   R1, X_C   ; LDV  R1, X_C
        LW   R1, 0(R1)
        LI   R2, 512
        CMP  R1, R2
        BEQ  x_wa_fl            ; secteur entier : rien à effacer d'avance
        CALL x_zero
        J    x_wa_fl
x_wa_rm:                        ; fin d'un secteur déjà commencé : on le relit pour le compléter
        CALL x_wchunk
        CALL x_wlba
        LI   R2, SECBUF
        CALL rl_lba_rd
        TST  R1
        BNE  x_wa_r
x_wa_fl:
        CALL x_wfill
        CALL x_wlba
        LI   R2, SECBUF
        CALL rl_lba_wr
        TST  R1
        BNE  x_wa_r
        LI   R1, FS_LEN         ; taille += X_C
        LI   R2, X_C   ; LDV  R2, X_C
        LW   R2, 0(R2)
        CALL rl_m32addk
        LI   R1, X_N   ; LDV  R1, X_N
        LW   R1, 0(R1)
        LI   R2, X_C   ; LDV  R2, X_C
        LW   R2, 0(R2)
        SUB  R1, R1, R2
        LI   R2, X_N   ; STV  R1, X_N, R2
        SW   R1, 0(R2)
        J    x_wa_lp
x_wa_ok:
        MOV  R1, R0
        J    x_wa_r
x_wa_st:
        LI   R1, E_STATE
x_wa_r: POP  R5
        POP  R4
        POP  R7
        RET

; x_wpos : X_BO = FS_LEN mod 512 ; X_POS = (FS_LEN / 512) mod (secteurs par cluster)   (feuille ; détruit R1-R3)
x_wpos: LI   R2, FS_LEN   ; x_wpos: LDV  R2, FS_LEN
LW   R2, 0(R2)
        LI   R3, 511
        AND  R3, R2, R3
        LI   R1, X_BO   ; STV  R3, X_BO, R1
        SW   R3, 0(R1)
        LLI  R1, 9
        SRL  R2, R2, R1
        LI   R1, FS_SPC   ; LDV  R1, FS_SPC
        LW   R1, 0(R1)
        ADDI R1, R1, -1
        AND  R2, R2, R1         ; (nombre de secteurs par cluster : puissance de 2, 128 au plus : tient dans le mot bas)
        LI   R1, X_POS   ; STV  R2, X_POS, R1
        SW   R2, 0(R1)
        RET

; x_wchunk : X_C = min(512 - X_BO, X_N)   (feuille ; détruit R1, R2)
x_wchunk:
        LI   R2, 512
        LI   R1, X_BO   ; LDV  R1, X_BO
        LW   R1, 0(R1)
        SUB  R2, R2, R1
        LI   R1, X_N   ; LDV  R1, X_N
        LW   R1, 0(R1)
        CMP  R1, R2
        BGEU x_wc1
        MOV  R2, R1
x_wc1:  LI   R1, X_C   ; x_wc1:  STV  R2, X_C, R1
SW   R2, 0(R1)
        RET

; x_wlba : LBA = secteur (PREV, X_POS)
x_wlba: PUSH R7
        LI   R1, CLU   ; CP32 CLU, PREV
        LI   R2, PREV
        CALL rl_m32cp
        CALL rl_clu2lba
        LI   R2, X_POS   ; LDV  R2, X_POS
        LW   R2, 0(R2)
        LI   R1, LBA
        CALL rl_m32addk
        POP  R7
        RET

; x_zero : met SECBUF à 0 (feuille ; détruit R1, R2)
x_zero: LI   R1, SECBUF
        LI   R2, SECBUF+256
x_zr_l: SW   R0, 0(R1)
        ADDI R1, R1, 1
        CMP  R1, R2
        BNE  x_zr_l
        RET

; x_wnew : alloue un cluster et le relie à la fin de la chaîne → PREV = ce cluster ; 1er cluster : W_FC
x_wnew: PUSH R7
        CALL rl_alloc_one          ; CLU = cluster neuf, déjà marqué « fin de chaîne »
        TST  R1
        BNE  x_wn_r
        LI   R1, PREV
        LW   R2, 0(R1)
        LW   R3, 1(R1)
        OR   R2, R2, R3
        BNE  x_wn_lk
        LI   R1, W_FC   ; CP32 W_FC, CLU          ; premier cluster du fichier
        LI   R2, CLU
        CALL rl_m32cp
        J    x_wn_set
x_wn_lk:
        LI   R1, T1   ; CP32 T1, CLU            ; l'ancien dernier cluster pointe vers le neuf
        LI   R2, CLU
        CALL rl_m32cp
        LI   R1, CLU   ; CP32 CLU, PREV
        LI   R2, PREV
        CALL rl_m32cp
        LI   R1, NXT   ; CP32 NXT, T1
        LI   R2, T1
        CALL rl_m32cp
        CALL rl_fat_set
        TST  R1
        BNE  x_wn_r
        LI   R1, CLU   ; CP32 CLU, T1
        LI   R2, T1
        CALL rl_m32cp
x_wn_set:
        LI   R1, PREV   ; CP32 PREV, CLU
        LI   R2, CLU
        CALL rl_m32cp
        MOV  R1, R0
x_wn_r: POP  R7
        RET

; x_wfill : met X_C octets de la source dans SECBUF à partir de l'octet X_BO
x_wfill:
        PUSH R7
        PUSH R4
        PUSH R5
        LI   R4, X_BO   ; LDV  R4, X_BO
        LW   R4, 0(R4)
        LI   R5, X_C   ; LDV  R5, X_C
        LW   R5, 0(R5)
        ADD  R5, R4, R5         ; R5 = indice de fin
        LLI  R1, 1
        AND  R1, R4, R1
        BEQ  x_wf_lp
        LLI  R3, 1              ; on commence sur un octet bas : on vide cet octet bas (l'octet haut est déjà là)
        SRL  R3, R4, R3
        LI   R2, SECBUF
        ADD  R3, R3, R2
        LW   R1, 0(R3)
        LLI  R2, 8
        SRL  R1, R1, R2
        SLL  R1, R1, R2
        SW   R1, 0(R3)
x_wf_lp:
        CMP  R4, R5
        BGEU x_wf_r
        CALL x_sbyte            ; R1 = octet suivant de la source
        LLI  R2, 1
        SRL  R3, R4, R2
        LI   R2, SECBUF
        ADD  R3, R3, R2         ; R3 = adresse du mot
        LLI  R2, 1
        AND  R2, R4, R2
        BNE  x_wf_od
        LLI  R2, 8
        SLL  R1, R1, R2         ; indice pair : le mot devient (octet << 8)
        SW   R1, 0(R3)
        J    x_wf_nx
x_wf_od:
        LW   R2, 0(R3)          ; indice impair : l'octet bas, déjà à 0, reçoit l'octet
        OR   R1, R1, R2
        SW   R1, 0(R3)
x_wf_nx:
        ADDI R4, R4, 1
        J    x_wf_lp
x_wf_r: POP  R5
        POP  R4
        POP  R7
        RET

; x_sbyte : R1 = octet suivant de la source (X_SRC, X_SMODE, X_SODD) (feuille ; détruit R2, R3)
x_sbyte:
        LI   R2, X_SRC   ; LDV  R2, X_SRC
        LW   R2, 0(R2)
        LW   R1, 0(R2)
        LI   R3, X_SMODE   ; LDV  R3, X_SMODE
        LW   R3, 0(R3)
        TST  R3
        BNE  x_sb_c
        LI   R3, X_SODD   ; LDV  R3, X_SODD
        LW   R3, 0(R3)
        TST  R3
        BNE  x_sb_lo
        LLI  R3, 1              ; mode 0, 1er octet du mot : l'octet haut
        LI   R2, X_SODD   ; STV  R3, X_SODD, R2
        SW   R3, 0(R2)
        LLI  R2, 8
        SRL  R1, R1, R2
        RET
x_sb_lo:
        LI   R3, X_SODD   ; STV  R0, X_SODD, R3     ; mode 0, 2e octet : l'octet bas, puis mot suivant
        SW   R0, 0(R3)
x_sb_c: ADDI R2, R2, 1
        LI   R3, X_SRC   ; STV  R2, X_SRC, R3
        SW   R2, 0(R3)
        LLI  R2, 0xFF
        AND  R1, R1, R2
        RET

; ---- op 10 : fermer ----
x_wclose:
        PUSH R7
        PUSH R4
        PUSH R5                 ; même état de pile que fs_wr quand il arrive à fw_ent
        LI   R1, X_WON   ; LDV  R1, X_WON
        LW   R1, 0(R1)
        TST  R1
        BEQ  x_wcl_st
        LI   R1, X_WON   ; STV  R0, X_WON, R1
        SW   R0, 0(R1)
        MOV  R4, R0             ; le nom du fichier en cours d'écriture revient dans FS_N (un op 1 a pu le changer)
x_wcl_n:
        LI   R1, X_WN
        ADD  R1, R1, R4
        LW   R2, 0(R1)
        LI   R1, FS_N
        ADD  R1, R1, R4
        SW   R2, 0(R1)
        ADDI R4, R4, 1
        LLI  R2, 6
        CMP  R4, R2
        BNE  x_wcl_n
        LI   R3, M_fw_ent       ; la fin de fs_wr : met à jour le dossier (nom, taille, 1er cluster), libère l'ancien contenu, rend R1
        JALR R0, R3, 0
x_wcl_st:
        LI   R1, E_STATE
        POP  R5
        POP  R4
        POP  R7
        RET

; =============================================================================
;  Clé USB au prompt (rapport 15 §21) : « ls /usb », « cp /usb/A [/sd/B] », « cp /sd/A [/usb/B] ».
;  Le code (4 900 mots) ne tient pas en ROM : on lance USB.IMX, qui relit la ligne tapée dans BUF, fait la commande et revient.
; =============================================================================
; ---- LS [/usb] : la clé si l'argument est /usb ou /usb/…, sinon la carte SD comme avant ----
x_ls:   MOV  R2, R4
x_ls_s: LW   R1, 0(R2)
        LLI  R3, 0x20
        CMP  R1, R3
        BNE  x_ls_c
        ADDI R2, R2, 1
        J    x_ls_s
x_ls_c: LI   R3, x_ls_t         ; compare à « /usb » (majuscules et minuscules : OU 0x20)
x_ls_l: LW   R5, 0(R3)
        TST  R5
        BEQ  x_ls_e
        LW   R1, 0(R2)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        PUSH R3
        LLI  R3, 0x20
        OR   R1, R1, R3
        POP  R3
        CMP  R1, R5
        BEQ  x_ls_l
x_ls_d: LI   R3, M_cmd_ls       ; autre chose : la carte SD
        JALR R0, R3, 0
x_ls_e: LW   R1, 0(R2)          ; après « /usb » : fin, espace ou « / »
        TST  R1
        BEQ  x_usb
        LLI  R3, 0x20
        CMP  R1, R3
        BEQ  x_usb
        LLI  R3, 0x2F
        CMP  R1, R3
        BNE  x_ls_d

; ---- CP … et LS /usb : lance USB.IMX (message clair s'il manque ; les autres erreurs sont dites par cmd_run) ----
x_usb:  LI   R1, x_usb_n
        CALL rl_fs_pname
        CALL rl_fs_ens
        TST  R1
        BNE  x_us_g
        CALL rl_fs_find
        LI   R2, E_NOTF
        CMP  R1, R2
        BNE  x_us_g
        LI   R1, x_usb_m
        CALL x_puts
        J    x_us_m
x_us_g: LI   R4, x_usb_n
        LI   R3, M_cmd_run
        JALR R0, R3, 0
x_us_m: LI   R3, M_main
        JALR R0, R3, 0
x_ls_t:  .string "/usb"
x_usb_n: .string " usb.imx"
x_usb_m: .string "il faut USB.IMX sur la carte SD\r"

; =============================================================================
;  Démarrage automatique (contrat 06 d'Irchystem §7). init du moniteur saute ici (EXT_BOOT) une fois le message d'accueil écrit.
;  On écrit l'invite tout de suite (un banc ou im1send qui attend « > » peut taper), puis on attend 1 s (TIMER_MS) :
;    - un octet arrive sur l'UART : on le LAISSE dans la FIFO, readline le lira (im1send marche comme avant) ;
;    - une touche est appuyée (Échap ou une autre) : l'événement reste lui aussi dans la FIFO du clavier, readline le lira
;      (Échap seule y est ignorée ; une commande tapée au clavier juste après l'invite n'est pas perdue, cf. tb_top_sansusb) ;
;    - Échap est tenue (TOUCHES, mot 2 bit 9 ; enfoncée dès le reset par exemple) ;
;  dans ces trois cas le moniteur garde la main : readline (m_rl), l'invite est déjà là. Au bout de 1 s : IRCHYS.IMX sur la
;  carte → « RUN IRCHYS.IMX » écrit dans BUF et à l'écran, puis cmd_run comme si on l'avait tapé ; pas de carte, pas de FAT32
;  ou pas de fichier → readline, sans message.
; =============================================================================
.equ X_TMS,    0xF020         ; TIMER_MS
.equ X_TOUCH2, 0xF00A         ; TOUCHES, mot 2 : codes HID 0x20-0x2F (Échap = 0x29 → bit 9)
x_boot: LI   R1, M_msg_prompt
        CALL x_puts
        LI   R2, X_TMS
        LW   R5, 0(R2)          ; R5 = heure du début (x_puts est passé avant : il détruit R5)
x_bt_l: ADDI R3, R0, 1
        LI   R2, UART_STATUS
        LW   R1, 0(R2)
        AND  R1, R1, R3
        BNE  x_bt_m             ; un octet attend sur l'UART : le moniteur garde la main (l'octet reste pour readline)
        LI   R2, KBD_STATUS
        LW   R1, 0(R2)
        AND  R1, R1, R3
        BNE  x_bt_m             ; une touche (Échap ou autre) : le moniteur garde la main, l'événement reste pour readline
        LI   R2, X_TOUCH2
        LW   R1, 0(R2)
        LI   R3, 0x0200
        AND  R1, R1, R3
        BNE  x_bt_m             ; Échap tenue
        LI   R2, X_TMS
        LW   R1, 0(R2)
        SUB  R1, R1, R5         ; millisecondes écoulées
        LI   R3, 1000
        CMP  R1, R3
        BLTU x_bt_l
        LI   R1, x_bt_r+3       ; « IRCHYS.IMX » est-il sur la carte ? (rien n'est écrit à l'écran)
        CALL rl_fs_pname
        CALL rl_fs_ens
        TST  R1
        BNE  x_bt_m
        CALL rl_fs_find
        TST  R1
        BNE  x_bt_m
        LI   R2, x_bt_r         ; « RUN IRCHYS.IMX » dans BUF, comme une ligne tapée
        LI   R3, BUF
x_bt_c: LW   R1, 0(R2)
        SW   R1, 0(R3)
        ADDI R2, R2, 1
        ADDI R3, R3, 1
        TST  R1
        BNE  x_bt_c
        LI   R1, x_bt_r
        CALL x_puts             ; et à l'écran (et sur l'UART), à la suite de l'invite
        LLI  R1, 13
        CALL x_putc
        LI   R4, BUF+3          ; reste de la ligne après « RUN », comme main le passe à cmd_run
        LI   R3, M_cmd_run
        JALR R0, R3, 0
x_bt_m: LI   R3, M_m_rl
        JALR R0, R3, 0
x_bt_r: .string "RUN IRCHYS.IMX"
x_gif:  LI   R4, x_gif_n
        LI   R3, M_cmd_run
        JALR R0, R3, 0
x_gif_n: .string " gif.imx"

; ---- relais vers le moniteur (R3 est libre : les routines appelées reçoivent leurs arguments dans R1, R2) ----
rl_alloc_one: LI   R3, M_alloc_one
        JALR R0, R3, 0
rl_clu2lba: LI   R3, M_clu2lba
        JALR R0, R3, 0
rl_fat_get: LI   R3, M_fat_get
        JALR R0, R3, 0
rl_fat_set: LI   R3, M_fat_set
        JALR R0, R3, 0
rl_fs_ens: LI   R3, M_fs_ens
        JALR R0, R3, 0
rl_fs_find: LI   R3, M_fs_find
        JALR R0, R3, 0
rl_fs_pname: LI   R3, M_fs_pname
        JALR R0, R3, 0
rl_fs_slot: LI   R3, M_fs_slot
        JALR R0, R3, 0
rl_fsi_inv: LI   R3, M_fsi_inv
        JALR R0, R3, 0
rl_lba_rd: LI   R3, M_lba_rd
        JALR R0, R3, 0
rl_lba_wr: LI   R3, M_lba_wr
        JALR R0, R3, 0
rl_m32addk: LI   R3, M_m32addk
        JALR R0, R3, 0
rl_m32cp: LI   R3, M_m32cp
        JALR R0, R3, 0
rl_m32subk: LI   R3, M_m32subk
        JALR R0, R3, 0
rl_nxt_end: LI   R3, M_nxt_end
        JALR R0, R3, 0
rl_parse_hex: LI   R3, M_parse_hex
        JALR R0, R3, 0
