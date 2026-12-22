#!/usr/bin/env python3
# gfx/mutants.py : fautes injectées EXPRÈS dans une copie de la carte graphique et du pont du CPU (rapport 16), pour
# vérifier que les bancs les détectent. Même principe que sdram/mutants.py : chaque « mutant » remplace UN morceau de
# code ; un banc qui répond ECHEC (ou ne finit pas) « tue » le mutant. Les fichiers d'origine ne sont jamais modifiés :
# les copies vont dans build/mut/<mutant>/.
#   M01-M24 : étape 1, la liaison  → bancs de tb_glink.v (tb_glink, tb_glink_absent, tb_glink_timeout, tb_glink_sys, tb_glink_sys_absent)
#   V01-V21 : étape 2, la vidéo    → bancs de tb_gvid.v  (tb_gmire, tb_gmire720, tb_gtexte, tb_gtexte720)
#   S01-S19 : étape 3, la SDRAM    → bancs de tb_gsdram.v (tb_gsdram 74,25 MHz, tb_gsdram54 54 MHz) ; fautes dans gfx/sdram_gfx.v et la fenêtre / GFX_SDCAL de gfx/gfx_ref.v
#   S20-S22 : étape 3, le MODÈLE de puce gfx/verif/sdram_rafale_model.v → banc tb_gmodel (le modèle seul)
#   I01-I15 : étape 4, l'image F16 → bancs de tb_gimg.v (tb_gimg SIM_PETIT, tb_gimg480, tb_gimg720, tb_gdbuf) ; ils se compilent
#             avec tb_gvid.v (gvid_chk) et le modèle de puce
#   D01-D25 : étape 5, FIFO de commandes + moteur 2D → bancs de tb_g2d.v (tb_g2dfifo, tb_g2dswap, tb_g2d, tb_g2d720, tb_g2d54) ;
#             fautes dans gfx/moteur_gfx.v et dans la partie FIFO / registres de gfx/gfx_ref.v ; gen_2d.py est lancé avant
#   T01-Tnn : étape 6, TRI_2D (3D en coordonnées d'écran) → bancs de tb_gtri.v (tb_gtri_rej, tb_gtri_z, tb_gtri_maille, tb_gtri,
#             tb_gtri720 ; tb_gtri54 seulement avec -b) ; fautes dans gfx/tri_gfx.v (et le compteur GFX_REJ / GFX_PIX de gfx/gfx_ref.v). Ils se
#             compilent avec tb_gvid.v et le modèle de puce ; gfx/verif/gen_tri.py est lancé tout seul avant les bancs.
#   G01-Gnn : étape 7, la géométrie 3D (SET_MATRIX, SET_VIEW, VERTEX, TRI) → bancs de tb_ggeo.v (tb_ggeo54, tb_ggeo, tb_ggeo_ale, tb_ggeo_rst) ;
#             fautes dans gfx/geo_gfx.v et dans son branchement (aiguillage 0x11-0x14, comptage de GFX_REJ, GFX_STAT[1], reset de
#             gfx/moteur_gfx.v et gfx/gfx_ref.v). gfx/verif/gen_geo.py est lancé tout seul avant les bancs.
#   H01-H31 : étape 8, les modes graphiques hérités et le miroir → bancs de tb_gher.v (tb_gherabs, tb_gherstat, tb_gher720b, tb_gher720a,
#             tb_gher480a, tb_gher480b : CPU réel + carte + deux puces SDRAM ; gen_her.py d'abord). Fautes dans gfx/video_gfx.v (images
#             1 bit, couleur par case, 4 bits, palette, FB_SHOW), gfx/gfx_ref.v (miroir côté carte, GFX_STAT[7]) et im1_ref.v (miroir côté CPU)
#   X01-Xnn : étape 9, tramage de Bayer et textures → bancs de tb_gtex.v (tb_gtex_bayer, tb_gtex_ale, tb_gtex, tb_gtex720) ; fautes dans
#             gfx/tri_gfx.v (tramage, mémoire et lecture de texture, modulation), gfx/moteur_gfx.v (décodage de 0x15 / 0x16, longueurs)
#             et gfx/gfx_ref.v (mot d'état). gfx/verif/gen_tex.py est lancé tout seul avant les bancs.
#   C01-C09 : étape 11, CPU_VIDEO = 0 (carte CPU allégée) → bancs de tb_cpuvid0.v (tb_cpuvid0_prog, tb_cpuvid0_mon, tb_cpuvid0_card : une
#             carte CPU CPU_VIDEO = 1 et une CPU_VIDEO = 0 côte à côte, la seconde avec ou sans carte graphique). Fautes dans im1_ref.v
#             (lecture des attributs, miroir des attributs, balayage allégé, show_l, palette) ; gfx/verif/cv0_prog.asm est assemblé d'abord
#   Y01-Ynn : étape 9e, transparence 50 % (SET_STATE[5] des triangles, BLIT p[1]) → bancs de tb_gtransp.v (tb_gtransp_ale, tb_gtransp_blit,
#             tb_gtransp_tri, tb_gtransp720) ; fautes dans gfx/tri_gfx.v (moyenne, lecture de la couleur de la cible, phases), gfx/moteur_gfx.v
#             (état S_BS7, tampon dmem, KEY, sélection p[1]) et gfx/gfx_ref.v (mot d'état). gfx/verif/gen_transp.py est lancé tout seul avant les bancs.
#   Z01-Znn : rapport 18, version 2 du moteur → bancs tb_gv2, tb_gv2_ale (tb_gtransp.v) ; gfx/verif/gen_v2.py est lancé tout seul avant les bancs.
#
#   python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v                             tous les mutants, chacun avec ses bancs
#   python3 gfx/mutants.py gfx/gfx_ref.v im1_ref.v M05 V12                     ceux-là seulement
#   options : -j N (simulations en parallèle, défaut : nombre de cœurs) ; -b tb_glink,tb_gmire (ces bancs pour tous) ;
#             -k (un mutant déjà tué par un banc n'est plus essayé sur les bancs suivants de sa liste : bien plus rapide pour
#             la série I, dont les bancs durent jusqu'à 6 min ; l'original passe toujours tous les bancs ; chaque banc n'est
#             alors crédité que des mutants qu'il tue en premier, d'où l'ordre du plus court au plus long)
#
# Les fichiers donnés sont reconnus par leur contenu :
#   carte  = celui qui contient « module im1gfx_core » (esclave im1gfx_link, FIFO asynchrone, registres) ;
#   CPU    = celui qui contient « module im1r_gbridge » (pont) et im1r_top / im1r_core (bancs système) ;
#   autres = fichiers en plus, compilés tels quels (ex. gfx/video_gfx.v). Sans eux, les compagnons de la carte
#            (COMPAGNONS ci-dessous : gfx/video_gfx.v, gfx/tmds_gfx.v, gfx/sdram_gfx.v) sont ajoutés tout seuls s'ils existent et ne
#            redéfinissent aucun module déjà présent : la commande de l'étape 1 (carte + CPU) reste valable.
# Un mutant vise un module : il est appliqué au fichier (carte, CPU ou autre) qui définit ce module.
# Les motifs sont des expressions régulières COURTES, cherchées hors commentaires, dans le module indiqué et après
# une « ancre » éventuelle : de petites retouches du code ne les cassent pas. Un motif introuvable donne
# « NON APPLIQUÉ » (à revoir : le code a changé ou la règle n'est pas encore écrite).
#
# Dernière ligne : « OK … » si l'original passe tous les bancs, si chaque mutant est tué par au moins un banc et si
# chaque banc en tue au moins un ; sinon « ECHEC … » avec la liste.
import os, re, subprocess, sys, shutil
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "build", "mut")
PROG_ASM = os.path.join(ROOT, "exemples", "gfx_link_sim.asm")
PROG_HEX = os.path.join("build", "mut", "gfx_link_prog.hex")          # relatif à ROOT (les bancs tournent depuis ROOT)
ES_FILES = ["es/es_ref.v", "es/usb_host_es.v", "es/audio_es.v"]
PRIMS = "gfx/verif/gowin_prims_sim.v"
MODELE = "gfx/verif/sdram_rafale_model.v"                             # modèle de puce de l'étape 3 (compagnon des bancs tb_gsdram*)
BENCHES = ["tb_glink", "tb_glink_absent", "tb_glink_timeout", "tb_glink_sys", "tb_glink_sys_absent"]
SYS = {"tb_glink_sys", "tb_glink_sys_absent"}
TB_FILE = {"tb_gmire": "tb_gvid.v", "tb_gmire720": "tb_gvid.v", "tb_gtexte": "tb_gvid.v", "tb_gtexte720": "tb_gvid.v",
           "tb_gsdram": "tb_gsdram.v", "tb_gsdram54": "tb_gsdram.v", "tb_gmodel": "tb_gsdram.v",
           "tb_gimg": ("tb_gimg.v", "tb_gvid.v"), "tb_gimg480": ("tb_gimg.v", "tb_gvid.v"),
           "tb_gimg720": ("tb_gimg.v", "tb_gvid.v"), "tb_gdbuf": ("tb_gimg.v", "tb_gvid.v"),
           "tb_g2d": ("tb_g2d.v", "tb_gvid.v"), "tb_g2dfifo": ("tb_g2d.v", "tb_gvid.v"), "tb_g2dswap": ("tb_g2d.v", "tb_gvid.v"),
           "tb_g2d720": ("tb_g2d.v", "tb_gvid.v"), "tb_g2d54": ("tb_g2d.v", "tb_gvid.v")}
for _b in ("tb_gtri", "tb_gtri_rej", "tb_gtri_maille", "tb_gtri_z", "tb_gtri720", "tb_gtri54"):   # étape 6
    TB_FILE[_b] = ("tb_gtri.v", "tb_gvid.v")
for _b in ("tb_ggeo", "tb_ggeo54", "tb_ggeo_ale", "tb_ggeo_rst"):                  # étape 7 : géométrie
    TB_FILE[_b] = "tb_ggeo.v"
for _b in ("tb_gtex_bayer", "tb_gtex", "tb_gtex_ale", "tb_gtex720"):               # étape 9 : tramage de Bayer et textures
    TB_FILE[_b] = ("tb_gtex.v", "tb_gvid.v")
CV0_BENCHES = ["tb_cpuvid0_prog", "tb_cpuvid0_mon", "tb_cpuvid0_card"]    # étape 11 (du plus court au plus long)
CV0_HEX = os.path.join("build", "cv0_prog.hex")                       # relatif à ROOT, comme le défaut CV0_PROG de tb_cpuvid0.v
for _b in CV0_BENCHES:
    TB_FILE[_b] = "tb_cpuvid0.v"
for _b in ("tb_gtransp_tri", "tb_gtransp_blit", "tb_gtransp_ale", "tb_gtransp720"):   # étape 9e : transparence 50 %
    TB_FILE[_b] = ("tb_gtransp.v", "tb_gvid.v")
for _b in ("tb_gv2", "tb_gv2_ale"):
    TB_FILE[_b] = ("tb_gtransp.v", "tb_gvid.v")
HER_TAG = {"tb_gher480a": "a480", "tb_gher480b": "b480", "tb_gher720a": "a720", "tb_gher720b": "b720",
           "tb_gherstat": "s", "tb_gherabs": "x"}                      # étape 8 : programme du CPU de chaque banc (build/gher/prog_<tag>.hex)
for _b in HER_TAG:
    TB_FILE[_b] = ("tb_gher.v", "tb_gvid.v")
COMPAGNONS = ["gfx/video_gfx.v", "gfx/tmds_gfx.v", "gfx/sdram_gfx.v", "gfx/moteur_gfx.v", "gfx/tri_gfx.v", "gfx/geo_gfx.v", MODELE]
RUN_TIMEOUT = 2400                                                    # s par simulation

# (nom, description, rôle du fichier, module (ou None = tout le fichier), ancre (regex ou None), motif (regex),
#  remplacement, tous (True = toutes les occurrences après l'ancre, sinon la première))
MUTANTS = [
    # ---------------- carte : esclave du bus (protocole, compteurs, abandon) ----------------
    ("M01", "esclave : une ecriture de 3 octets est acceptee", "carte", "im1gfx_link", None,
     r"wr\s*&&\s*cnt\s*==\s*3'd4", "wr && cnt >= 3'd3", False),
    ("M02", "esclave : octets haut et bas de la reponse inverses", "carte", "im1gfx_link", None,
     r"ad_o\s*<=\s*rd_data\[15:8\]\s*;\s*lo_buf\s*<=\s*rd_data\[7:0\]\s*;", "ad_o <= rd_data[7:0]; lo_buf <= rd_data[15:8];", False),
    ("M03", "compteur : une lecture n'est pas comptee dans GFX_CNT", "carte", "im1gfx_link", None,
     r"(rd_valid\s*<=\s*1'b1\s*;\s*)n_ok\s*<=\s*n_ok\s*\+\s*16'd1\s*;", r"\1", False),
    ("M04", "compteur : un paquet mal forme n'est pas compte dans GFX_ERR", "carte", "im1gfx_link", r"cnt\s*==\s*3'd2",
     r"n_err\s*<=\s*n_err\s*\+\s*16'd1\s*;", "n_err <= n_err;", False),
    ("M05", "abandon : REQ qui remonte pendant l'attente d'une lecture est ignore", "carte", "im1gfx_link", r"S_RDW\s*:",
     r"else\s+if\s*\(\s*req_r\s*\)", "else if (1'b0)", False),
    ("M12", "abandon : la carte se tait apres 1000 cycles au lieu de 768", "carte", None, None,
     r"(WAIT_MAX\s*=\s*)768\b", r"\g<1>1000", False),
    # ---------------- carte : FIFO asynchrone, Gray, poignée de main, registres ----------------
    ("M06", "FIFO asynchrone : pointeur d'ecriture passe en binaire (pas en Gray)", "carte", "im1gfx_afifo", None,
     r"wgray_n\s*=\s*\(\s*wbin_n\s*>>\s*1\s*\)\s*\^\s*wbin_n", "wgray_n = wbin_n", False),
    ("M07", "FIFO asynchrone : jamais pleine (ecrase les cases)", "carte", "im1gfx_afifo", None,
     r"full\s*<=\s*\(\s*wgray_n\s*==[^;]*;", "full <= 1'b0;", False),
    ("M08", "poignee de main : la reponse du coeur n'est jamais consommee", "carte", "im1gfx_core", None,
     r"resp_seen\s*<=\s*resp_s\[1\]", "resp_seen <= resp_seen", False),
    ("M09", "poignee de main : la reponse en retard d'une lecture abandonnee n'est pas jetee", "carte", "im1gfx_core", None,
     r"r_drop\s*<=\s*1'b1", "r_drop <= 1'b0", False),
    ("M10", "reset : les registres du coeur ne suivent pas le reset du bus", "carte", "im1gfx_core", None,
     r"(u_rs_c\s*\(\s*\.clk\s*\(\s*clk_core\s*\)\s*,\s*\.arst_n\s*\(\s*)bus_ok", r"\1rst_loc_n", False),
    ("M11", "registres : DISP_BASE_L garde son bit 0", "carte", "im1gfx_core", None,
     r"disp_base_l\s*<=\s*\{\s*c_d\[15:1\]\s*,\s*1'b0\s*\}", "disp_base_l <= c_d", False),
    # ---------------- CPU : pont im1r_gbridge ----------------
    ("M13", "arbitrage : le pont graphique ignore bus_free", "cpu", "im1r_gbridge", None,
     r"else\s+if\s*\(\s*bus_free\s*\)", "else if (1'b1)", False),
    ("M14", "ordre : une lecture passe avant les ecritures postees", "cpu", "im1r_gbridge", None,
     r"if\s*\(\s*!\s*f_empty\s*\)", "if (!f_empty && !rd_pend)", False),
    ("M15", "FIFO des ecritures postees : moitie des places", "cpu", "im1r_gbridge", None,
     r"f_full\s*=\s*\(\s*f_n\s*==\s*FIFO_D\s*\)", "f_full = (f_n == FIFO_D / 2)", False),
    ("M16", "carte absente : une lecture rend 0xFFFF", "cpu", "im1r_gbridge", r"if\s*\(\s*start_rd\s*\)",
     r"rdata\s*<=\s*16'h0000", "rdata <= 16'hFFFF", False),
    ("M17", "delai : le depassement n'est pas signale (stat[1])", "cpu", "im1r_gbridge", None,
     r"tmo_flag\s*<=\s*1'b1", "tmo_flag <= 1'b0", False),
    ("M18", "delai : deux fois GTIMEOUT", "cpu", "im1r_gbridge", None,
     r"tmo\s*(==|>=)\s*GTIMEOUT\b", r"tmo \1 2 * GTIMEOUT", True),
    ("M19", "delai : la FIFO d'ecritures postees n'est plus videe apres un delai", "cpu", "im1r_gbridge", None,
     r"(wire\s+flush\s*=\s*)[^;]*;", r"\1(st == S_IDLE) & ~ready;", False),
    ("M20", "arbitrage : la carte E/S n'a plus la priorite (br_stall oublie)", "cpu", None, r"\bu_gbridge\b",
     r"(\.bus_free\s*\()([^()]*?)\s*&\s*~\s*br_stall(\s*\))", r"\1\2\3", False),
    # ---------------- carte : filtre de RST_N (parasites vus sur les vraies cartes, §28.6) ----------------
    ("M21", "filtre de RST_N court-circuite : un parasite remet la carte a zero", "carte", "im1gfx_core", None,
     r"bus_ok\s*=\s*bus_rst_f_n", "bus_ok = bus_rst_n", False),
    ("M22", "filtre de RST_N : 2 echantillons a 0 suffisent au lieu de 16", "carte", "im1gfx_rstfilt", None,
     r"n\s*==\s*N\s*-\s*1", "n == 1", False),
    ("M23", "filtre de RST_N : un vrai reset du bus n'est jamais transmis", "carte", "im1gfx_rstfilt", r"n\s*==\s*N\s*-\s*1",
     r"q_n\s*<=\s*1'b0\s*;", "q_n <= q_n;", False),
    # ---------------- CPU : réglages par défaut de im1r_top (fenêtre oubliée à 0 jusqu'aux essais réels, §28.6) ----------------
    ("M24", "im1r_top : fenetre 0xE000 desactivee (GFX_WIN = 0)", "cpu", "im1r_top", None,
     r"(GFX_WIN\s*=\s*)1", r"\g<1>0", False),
    # ================ ÉTAPE 2 : vidéo (bancs de tb_gvid.v ; mutants « V ») ================
    # ---- balayage (§8.1) ----
    ("V01", "balayage : synchro H un pixel trop tard", "carte", "im1gfx_video", None,
     r"in_hs\s*=\s*\(x\s*>=\s*HS_DEB\)", "in_hs = (x >= HS_DEB + 1)", False),
    ("V02", "balayage : synchros positives aussi en 480p", "carte", "im1gfx_video", None,
     r"S_POS\s*=\s*PET\s*\|\s*V720", "S_POS  = 1'b1", False),
    ("V03", "balayage : synchro V d'une ligne de trop", "carte", "im1gfx_video", None,
     r"\(y\s*<=\s*VS_FIN\)", "(y <= VS_FIN + 1)", False),
    ("V04", "balayage : une ligne active de moins", "carte", "im1gfx_video", None,
     r"de0\s*=\s*\(x\s*<\s*H_ACT\)\s*&&\s*\(y\s*<\s*V_ACT\)", "de0 = (x < H_ACT) && (y < V_ACT - 1)", False),
    ("V05", "balayage 720p : synchro H en 1391 (au lieu de 1390)", "carte", "im1gfx_video", None,
     r"(HS_DEB\s*=\s*PET\s*\?\s*170\s*:\s*V720\s*\?\s*)1390\b", r"\g<1>1391", False),
    # ---- mire (§8.3, §4.3) ----
    ("V06", "mire : rouge et vert echanges (cyan -> magenta)", "carte", "im1gfx_video", None,
     r"\{\{8\{~bar4\[1\]\}\},\s*\{8\{~bar4\[2\]\}\}", "{{8{~bar4[2]}}, {8{~bar4[1]}}", False),
    ("V07", "mire : pas de cadre sur la derniere ligne", "carte", "im1gfx_video", r"bord0\s*=",
     r"\|\|\s*\(y\s*==\s*10'd0\)\s*\|\|\s*\(y\s*==\s*V_ACT\s*-\s*1\)", "|| (y == 10'd0)", False),
    ("V08", "mire : le chien de garde de bus_clk est oublie", "carte", "im1gfx_core", None,
     r"mire_on\s*=\s*bus_mort\s*\|\s*~rst_p_n", "mire_on  = ~rst_p_n", False),
    ("V09", "mire : le reset du bus est oublie", "carte", "im1gfx_core", None,
     r"mire_on\s*=\s*bus_mort\s*\|\s*~rst_p_n", "mire_on  = bus_mort", False),
    # ---- registres d'affichage, GFX_VFRAME, GFX_STAT[6] (§4.2, §6.2) ----
    ("V10", "registres d'affichage : copies au milieu de l'image (melange)", "carte", "im1gfx_video", None,
     r"if\s*\(fin_ligne\s*&&\s*y\s*==\s*V_ACT\s*-\s*1\)\s*vb_tgl", "if (fin_ligne && y == V_ACT / 2 - 1) vb_tgl", False),
    ("V11", "GFX_STAT[6] : vrai seulement a partir de la synchro V", "carte", "im1gfx_video", None,
     r"vblank\s*<=\s*\(y\s*>=\s*V_ACT\)", "vblank <= (y >= VS_DEB)", False),
    ("V12", "GFX_VFRAME : +2 par image", "carte", "im1gfx_core", None,
     r"if\s*\(vb_new\)\s*vframe\s*<=\s*vframe\s*\+\s*16'd1", "if (vb_new) vframe <= vframe + 16'd2", False),
    # ---- texte (§8.2, 480p = carte CPU) ----
    ("V13", "texte : encre et fond echanges", "carte", "im1gfx_video", None,
     r"pix_on\s*\?\s*attr3\[3:0\]\s*:\s*attr3\[7:4\]", "pix_on ? attr3[7:4] : attr3[3:0]", False),
    ("V14", "texte 480p : pixel de la police decale d'un cran", "carte", "im1gfx_video", None,
     r"V720\s*\?\s*x\[3:1\]\s*:\s*x\[2:0\]", "V720 ? x[3:1] : x[2:0] + 3'd1", False),
    ("V15", "texte 480p : curseur sur les lignes 13-15", "carte", "im1gfx_video", None,
     r"\(y\[3:0\]\s*>=\s*4'd14\)", "(y[3:0] >= 4'd13)", False),
    ("V16", "texte 720p : plus proche voisin (pas de OU de deux lignes)", "carte", "im1gfx_video", None,
     r"pb_now\s*=\s*fq3\s*\|\s*fq2", "pb_now = fq3", False),
    ("V17", "texte 720p : curseur sur k = 18-23", "carte", "im1gfx_video", None,
     r"V720\s*\?\s*\(tj\s*==\s*3'd7\)", "V720 ? (tj >= 3'd6)", False),
    ("V18", "VRAM miroir : mot i ecrit a l'adresse i + 1", "carte", "im1gfx_core", r"\bu_vram\b",
     r"\.waddr\s*\(\s*c_a\[11:0\]\s*\)", ".waddr(c_a[11:0] + 12'd1)", False),
    # ---- TMDS (norme DVI) ----
    ("V19", "TMDS : hsync et vsync echanges sur le canal bleu", "carte", "im1gfx_video", None,
     r"\.c\(\{dbg_vs,\s*dbg_hs\}\)", ".c({dbg_hs, dbg_vs})", False),
    ("V20", "TMDS : disparite pas remise a 0 pendant le blanking", "carte", "im1gfx_tmds_encoder", r"else\s+if\s*\(\s*!de\s*\)",
     r"cnt\s*<=\s*5'sd0\s*;", "cnt <= cnt;", False),
    ("V21", "TMDS : choix XOR/XNOR a egalite (N1 = 4) inverse (decodable, mais pas la norme)", "carte", "im1gfx_tmds_encoder", None,
     r"\(n1_d\s*==\s*4'd4\s*&&\s*d\[0\]\s*==\s*1'b0\)", "(n1_d == 4'd4 && d[0] == 1'b1)", False),
    # ================ ÉTAPE 3 : SDRAM (bancs de tb_gsdram.v ; mutants « S ») ================
    # ---- contrôleur (gfx/sdram_gfx.v) : délais, rafales, BURST TERMINATE, masques, rafraîchissement ----
    ("S01", "SDRAM : tRCD - 1 cycle (READ/WRITE 13 ns apres l'ACTIVE)", "carte", "im1gfx_sdram", None,
     r"\(T_RCD0\s*<\s*2\)\s*\?\s*2\s*:\s*T_RCD0\b", "(T_RCD0 < 2) ? 2 : T_RCD0 - 1", False),
    ("S02", "SDRAM : tWR oublie (PRECHARGE juste apres le dernier mot ecrit)", "carte", "im1gfx_sdram", None,
     r"(PRE_OFF\s*=\s*)\(TWR_CLK[^;]*;", r"\g<1>0;", False),
    ("S03", "SDRAM : BURST TERMINATE un cycle trop tot", "carte", "im1gfx_sdram", None,
     r"if\s*\(cnt\s*==\s*b_end\)\s*put_cmd\(CMD_BST\)", "if (cnt == b_end - 10'd1) put_cmd(CMD_BST)", False),
    ("S04", "SDRAM : BURST TERMINATE un cycle trop tard", "carte", "im1gfx_sdram", None,
     r"if\s*\(cnt\s*==\s*b_end\)\s*put_cmd\(CMD_BST\)", "if (cnt == b_end + 10'd1) put_cmd(CMD_BST)", False),
    ("S05", "SDRAM : mauvaise banque dans le READ/WRITE (bits 10:9 au lieu de 9:8)", "carte", "im1gfx_sdram", r"cnt\s*==\s*T_RCD\)\s*begin",
     r"sd_ba\s*<=\s*b_addr\[9:8\]", "sd_ba <= b_addr[10:9]", False),
    ("S06", "SDRAM : DQM d'ecriture inverse", "carte", "im1gfx_sdram", None,
     r"(sd_dqm\s*<=\s*)(\{m_sel\[1\],[^;]*;)", r"\1~\2", False),
    ("S07", "SDRAM : rafraichissement 3 fois trop rare (42 us au lieu de 14 us)", "carte", "im1gfx_sdram", None,
     r"(REF_PS\s*=\s*)14_000_000", r"\g<1>42_000_000", False),
    ("S08", "SDRAM : capture sur front montant decalee d'un cycle (dq_p2 pris trop tot)", "carte", "im1gfx_sdram", None,
     r"dq_p2\s*<=\s*dq_p\s*;", "dq_p2 <= sd_dq_i;", False),
    ("S09", "SDRAM : front de capture inverse (GFX_SDCAL[2] lu a l'envers)", "carte", "im1gfx_sdram", None,
     r"c_rdata\s*<=\s*h_edge\s*\?\s*dq_nr\s*:\s*dq_p2", "c_rdata <= h_edge ? dq_p2 : dq_nr", False),
    ("S10", "fenetre : GWIN_BANK ignore (banque 0 toujours)", "carte", "im1gfx_core", None,
     r"\{gwin_bank\s*,\s*c_a\[11:1\]\}", "{10'd0, c_a[11:1]}", False),
    ("S11", "GFX_SDCAL : remis a SDCAL_INIT par le reset du BUS (devrait survivre, §4.3 / §6)", "carte", "im1gfx_core", None,
     r"(negedge\s+)rst_cl_n(\s*\)\s*if\s*\(\s*!\s*)rst_cl_n(\s*\)\s*begin\s*sdcal\s*<=)", r"\1rst_c_n\2rst_c_n\3", False),
    ("S12", "auto-test : relance par le reset du BUS (devrait suivre le reset local seulement)", "carte", "im1gfx_core", r"im1gfx_sdtest\b",
     r"\.rst_n\s*\(\s*rst_cl_n\s*\)", ".rst_n(rst_c_n)", False),
    ("S13", "fenetre : moitie haute / basse du mot lu echangees", "carte", "im1gfx_core", None,
     r"win_q\s*=\s*win_h\s*\?\s*sd_rdata\[31:16\]\s*:\s*sd_rdata\[15:0\]", "win_q  = win_h ? sd_rdata[15:0] : sd_rdata[31:16]", False),
    ("S14", "fenetre : masque d'ecriture echange (l'autre moitie du mot est ecrasee)", "carte", "im1gfx_core", None,
     r"win_m\s*<=\s*c_a\[0\]\s*\?\s*2'b01\s*:\s*2'b10", "win_m <= c_a[0] ? 2'b10 : 2'b01", False),
    ("S15", "SDRAM : tRP - 1 cycle (ACTIVE 13 ns apres le PRECHARGE)", "carte", "im1gfx_sdram", None,
     r"T_RP\s*=\s*\(T_RP0\s*<\s*1\)\s*\?\s*1\s*:\s*T_RP0\b", "T_RP = (T_RP0 < 1) ? 1 : T_RP0 - 1", False),
    ("S16", "SDRAM : registre de mode CL = 3 alors que le contrôleur compte CL = 2", "carte", "im1gfx_sdram", None,
     r"MODE_REG\s*=\s*11'h027", "MODE_REG = 11'h037", False),
    ("S17", "SDRAM : tRC - 2 cycles (rafraichissement suivi trop vite d'une commande)", "carte", "im1gfx_sdram", None,
     r"(T_RC\s*=\s*\(TRC_PS\s*\+\s*PERIOD_PS\s*-\s*1\)\s*/\s*PERIOD_PS)", r"\1 - 2", False),
    ("S18", "auto-test : le dernier mot n'est pas compare", "carte", "im1gfx_sdtest", None,
     r"cmp_v\s*<=\s*rvalid\s*;", "cmp_v <= rvalid & (ra != NW - 22'd1);", False),
    ("S19", "auto-test : le premier mot n'est pas compare", "carte", "im1gfx_sdtest", None,
     r"cmp_v\s*<=\s*rvalid\s*;", "cmp_v <= rvalid & (ra != 22'd0);", False),
    # ---- le MODÈLE de puce lui-même (banc : tb_gmodel) ----
    ("S20", "modele de puce : BURST STOP sans effet", "carte", "em638325_rafale", None,
     r"(3'b110\s*:\s*begin\s*n_bst\s*=\s*n_bst\s*\+\s*1\s*;\s*)s_act\s*=\s*0\s*;", r"\1", False),
    ("S21", "modele de puce : DQM de lecture ignore", "carte", "em638325_rafale", None,
     r"out_mask\s*=\s*\{\{8\{~dqm_h1\[3\]\}\}[^;]*;", "out_mask = 32'hFFFFFFFF;", False),
    ("S22", "modele de puce : tRRD non verifie", "carte", "em638325_rafale", None,
     r"if\s*\(tnow\s*-\s*last_act_any\s*<\s*TRRD_NS[^;]*;", "", False),
    # ================ ÉTAPE 4 : image F16 (bancs de tb_gimg.v ; mutants « I ») ================
    # ---- conversion, doublement, centrage, adresses (gfx/video_gfx.v : im1gfx_video, im1gfx_fetch, im1gfx_linebuf) ----
    ("I01", "image : conversion RGB565 fausse (3 bits bas du rouge a 0 au lieu de R5[4:2])", "carte", "im1gfx_video", None,
     r"\{ip4\[15:11\],\s*ip4\[15:13\]", "{ip4[15:11], 3'b000", False),
    ("I02", "image x2 : une nouvelle ligne source est relue pour chaque ligne de sortie", "carte", "im1gfx_video", None,
     r"&\s*\(~gx2\s*\|\s*ph\)\s*;", ";", False),
    ("I03", "image x2 : les pixels ne sont pas doubles horizontalement", "carte", "im1gfx_video", None,
     r"if\s*\(!gx2\s*\|\|\s*hph\)\s*ix\s*<=\s*ix\s*\+\s*11'd1", "ix <= ix + 11'd1", False),
    ("I04", "double tampon : la base est prise ligne par ligne, tout de suite (au lieu du blanking)", "carte", "im1gfx_fetch", None,
     r"(wb\s*<=\s*nfet\[0\]\s*;\s*)wa\s*<=\s*lsa\s*;", r"\1wa <= lsa - f_base + {r_base_h, r_base_l[15:1]};", False),
    ("I05", "image : centrage horizontal decale de 2 pixels", "carte", "im1gfx_fetch", None,
     r"x0\s*=\s*\(HA\s*-\s*t_dw\)\s*>>\s*1", "x0 = ((HA - t_dw) >> 1) + 11'd2", False),
    ("I06", "image : centrage vertical (V_ACT - hauteur) / 4 au lieu de / 2", "carte", "im1gfx_fetch", None,
     r"y0\s*=\s*\(VA\s*-\s*t_dh\)\s*>>\s*1", "y0 = (VA - t_dh) >> 2", False),
    ("I07", "SDRAM : une rafale de ligne traverse la frontiere de page (256 mots) sans etre coupee", "carte", "im1gfx_fetch", None,
     r"rq_len\s*=\s*\(rq_rem\s*<\s*\{1'b0,\s*room\}\)\s*\?\s*rq_rem\s*:\s*\{1'b0,\s*room\}", "rq_len = rq_rem", False),
    ("I08", "image : moitie haute et basse du mot de 32 bits echangees (pixels pair / impair)", "carte", "im1gfx_fetch", None,
     r"assign\s+lb_data\s*=\s*rdata\s*;", "assign lb_data = {rdata[15:0], rdata[31:16]};", False),
    ("I09", "texte par-dessus l'image : le fond de la case est dessine aussi (pas transparent)", "carte", "im1gfx_video", None,
     r"(ovl3\s*=[^;]*?)\s*&\s*pix_on", r"\1", False),
    # (La priorite inversee du balayage et de la fenetre, c_req[0] / c_req[1] dans g_sel, n'a pas de mutant : avec le seul CPU comme
    #  concurrent, la fenetre ne prend jamais plus de ~18 % de la SDRAM et aucun banc ne peut voir la difference ; essayee, elle passe.)
    ("I10", "arbitre : la fenetre du CPU n'est jamais servie entre deux rafales du balayage", "carte", "im1gfx_sdram", None,
     r"\(c_req\[1\]\s*&\s*win_first\)", "1'b0", False),
    ("I11", "GFX_STAT[3] : jamais remis a 0 apres le blanking", "carte", "im1gfx_core", None,
     r"else\s+if\s*\(vb_new\)\s*swap_pend\s*<=\s*1'b0\s*;", "", False),
    ("I12", "tampon de ligne : coupure des 2 lignes dans les 3 memoires decalee (mots 384-447 de la ligne B)", "carte", "im1gfx_linebuf", None,
     r"w_bas\s*=\s*~widx\[9\]\s*&\s*~\(widx\[8\]\s*&\s*widx\[7\]\)", "w_bas = ~widx[9] & ~(widx[8] & widx[7] & widx[6])", False),
    ("I13", "480p : V_TOT du lecteur de lignes 524 au lieu de 525", "carte", "im1gfx_core", None,
     r"(V_TOT_G\s*=\s*SIM_PETIT\s*\?\s*100\s*:\s*V720\s*\?\s*750\s*:\s*)525", r"\g<1>524", False),
    ("I14", "registres d'affichage du lecteur de lignes : pas de photo au blanking (valeurs vives)", "carte", "im1gfx_fetch", None,
     r"if\s*\(\s*(snap|sh\[2\])\s*\)\s*begin", "if (1'b1) begin", True),
    ("I15", "image : le bord droit est un pixel trop loin (X1 + 1)", "carte", "im1gfx_fetch", None,
     r"o_x1m\s*<=\s*x1\s*-\s*11'd1", "o_x1m <= x1", False),
    # ================ ÉTAPE 5 : FIFO de commandes et moteur 2D (bancs de tb_g2d.v ; mutants « D ») ================
    # ---- FIFO, registres (gfx/moteur_gfx.v : im1gfx_moteur ; gfx/gfx_ref.v : im1gfx_core) ----
    ("D01", "FIFO de commandes : 512 places au lieu de 1 024", "carte", "im1gfx_moteur", None,
     r"wire\s+f_full\s*=\s*fcnt\[10\]", "wire        f_full = fcnt[10] | fcnt[9]", False),
    ("D02", "GFX_FREE : une place de moins que la realite (1023 au repos)", "carte", "im1gfx_moteur", None,
     r"assign\s+free\s*=\s*11'd1024\s*-\s*fcnt", "assign free     = 11'd1023 - fcnt", False),
    ("D03", "GFX_STAT[10] : la lecture de GFX_LOST ne remet pas le drapeau a 0", "carte", "im1gfx_core", None,
     r"lost_flag\s*<=\s*cmd_lost\s*;", "lost_flag <= lost_flag | cmd_lost;", False),
    ("D04", "GFX_STAT[1] : moteur occupe seulement si la FIFO n'est pas vide", "carte", "im1gfx_core", None,
     r"swap_pend,\s*mot_empty,\s*mot_busy,", "swap_pend, mot_empty, mot_busy & ~mot_empty,", False),
    ("D05", "reset du bus : KEY remise a 1 au lieu de 0", "carte", "im1gfx_moteur", None,
     r"(st_state\s*<=\s*16'h0003\s*;\s*st_key\s*<=\s*)16'd0", r"\g<1>16'd1", False),
    ("D06", "reset du bus : le moteur n'est remis a zero que par le reset local (FIFO et KEY gardees)", "carte", "im1gfx_core", None,
     r"(u_moteur\s*\(\s*\.clk\s*\(\s*clk_core\s*\)\s*,\s*\.rst_n\s*\(\s*)rst_c_n", r"\1rst_loc_n", False),
    ("D07", "GFX_PIX : la lecture ne remet pas le compteur a 0", "carte", "im1gfx_moteur", None,
     r"if\s*\(rd_pix\)\s*pix_hi\s*<=\s*\{15'd0,\s*lo_sum\[8\]\}", "if (1'b0) pix_hi <= {15'd0, lo_sum[8]}", False),
    ("D08", "GFX_CERR : la lecture ne remet pas le compteur a 0", "carte", "im1gfx_core", None,
     r"if\s*\(rd_cerr\)\s*cerr_cnt\s*<=\s*\{15'd0,\s*cmd_unknown\}", "if (1'b0) cerr_cnt <= {15'd0, cmd_unknown}", False),
    # ---- interpréteur : longueurs, codes inconnus ----
    ("D09", "code 0x14 (TRI) compte comme commande inconnue (etape 7 : bancs tb_ggeo)", "carte", "im1gfx_moteur", r"known\s*=",
     r"c\s*<=\s*8'h14\s*\)", "c <= 8'h13)", False),
    ("D10", "code 0x10 (TRI_2D) : 11 mots lus au lieu de 12 apres l'en-tete", "carte", "im1gfx_moteur", None,
     r"(8'h10:\s*plen\s*=\s*)(\d+)'d12", r"\g<1>\g<2>'d11", False),
    # ---- commandes 2D ----
    ("D11", "CLEAR p = 2 : le plan Z recoit la couleur (champs couleur et z echanges)", "carte", "im1gfx_moteur", None,
     r"bx_c\s*<=\s*cl_z\s*\?\s*pr1\s*:\s*pr0", "bx_c <= cl_z ? pr0 : pr1", False),
    ("D12", "FILL_RECT : le bas n'est pas decoupe a H (une ligne de trop)", "carte", "im1gfx_moteur", None,
     r"fy1\s*<=\s*\(ys\s*<\s*tH18\)\s*\?\s*ys\s*:\s*tH18", "fy1 <= (ys < tH18) ? ys : tH18 + 18'sd1", False),
    ("D13", "LINE : le pixel x = W est ecrit (decoupage a droite faux)", "carte", "im1gfx_moteur", None,
     r"\(lx18\s*<\s*tW18\)", "(lx18 <= tW18)", False),
    ("D14", "LINE : Bresenham e2 >= dy devient e2 > dy", "carte", "im1gfx_moteur", None,
     r"fxs\s*<=\s*\(le2\s*>=\s*ldy21\)", "fxs <= (le2 > ldy21)", False),
    ("D15", "BLIT meme surface vers le bas : les lignes ne sont pas parcourues de bas en haut", "carte", "im1gfx_moteur", None,
     r"rdown\s*<=\s*samesurf\s*&\s*\(s5\s*>\s*s1\)", "rdown <= 1'b0", False),
    ("D16", "BLIT meme surface vers la droite : les segments ne sont pas parcourus de droite a gauche", "carte", "im1gfx_moteur", None,
     r"rf\s*<=\s*samesurf\s*&\s*\(s4\s*>\s*s0\)", "rf <= 1'b0", False),
    ("D17", "BLIT transparent : la moitie haute du mot est comparee a KEY avec la mauvaise moitie", "carte", "im1gfx_moteur", None,
     r"o32\[31:16\]\s*==\s*st_key", "o32[15:0] == st_key", False),
    ("D18", "ecriture en rafale : le premier pixel d'adresse impaire ecrase son voisin (masque oublie)", "carte", "im1gfx_moteur", None,
     r"mk0\s*=\s*\(bfirst\s*&\s*bx_pd\)\s*\|\s*km0", "mk0 = km0", False),
    ("D19", "rafale du moteur : la frontiere de page de 256 mots n'est pas respectee", "carte", "im1gfx_moteur", None,
     r"\[8:0\]\s*room\s*=\s*9'd256\s*-", "[8:0]  room = 9'd257 -", False),
    # ---- SWAP, WAIT_VBL, double tampon ----
    ("D20", "SWAP p[0] = 1 : le moteur n'attend pas l'echange", "carte", "im1gfx_moteur", None,
     r"`GO\(S_SW0,\s*hdr\[0\]\s*\?\s*S_SW1\s*:\s*S_IDLE\)", "`GO(S_SW0, S_IDLE)", False),
    ("D21", "WAIT_VBL : n'attend pas le blanking", "carte", "im1gfx_moteur", None,
     r"if\s*\(sh\[S_VBL\]\)\s*if\s*\(vb_new\)", "if (sh[S_VBL]) if (1'b1)", False),
    ("D22", "SWAP : GFX_STAT[3] ne monte pas (swap_wr n'arme pas swap_pend)", "carte", "im1gfx_core", None,
     r"\|\|\s*swap_wr\s*\)\s*swap_pend", ") swap_pend", False),
    ("D23", "SWAP : le bit 0 de DISP_BASE_L n'est pas force a 0", "carte", "im1gfx_moteur", None,
     r"swap_l\s*<=\s*\{pr1\[15:1\],\s*1'b0\}", "swap_l <= pr1", False),
    # ---- arbitre SDRAM avec le moteur (bancs 720p) ----
    ("D24", "arbitre : le moteur passe avant le balayage (les lignes d'image arrivent en retard en 720p)", "carte", "im1gfx_sdram", None,
     r"(\?\s*2'd1\s*:\s*)(c_req\[0\]\s*\?\s*2'd0\s*:\s*c_req\[1\]\s*\?\s*2'd1\s*:\s*)c_req\[2\]\s*\?\s*2'd2", r"\1c_req[2] ? 2'd2 : \2c_req[2] ? 2'd2", False),
    # (La priorite fenetre / balayage inversee (c_req[1] avant c_req[0] dans g_sel) n'a toujours pas de mutant : essayee avec le moteur,
    #  tb_g2d720 passe (latence 202 cycles au lieu de 332, aucune ligne en retard, GFX_STAT[11] = 0) : le CPU ne peut pas occuper la
    #  SDRAM assez longtemps (une ecriture de la fenetre par ~12 cycles du bus) pour affamer le balayage, qui a 13 us d'avance par ligne.
    #  Ce n'est pas un defaut observable avec ce CPU : inversion sans effet, a ne pas ecrire dans le rapport comme verifiee.)
    ("D25", "moteur : rafales de 256 mots (au lieu de 64) : la fenetre attend trop longtemps", "carte", "im1gfx_core", None,
     r"(MOT_BURST\s*=\s*)64\b", r"\g<1>256", False),
    # ================ ÉTAPE 6 : TRI_2D (bancs de tb_gtri.v ; mutants « T ») ================
    # ---- rejets, échange des sommets, compteur GFX_REJ (R12-R15) ----
    ("T01", "TRI_2D : D = 0 n'est pas rejete (triangle plat dessine avec une division par 0)", "carte", "im1gfx_tri", None,
     r"dz\s*<=\s*\(ps\s*==\s*37'sd0\)", "dz <= 1'b0", False),
    ("T02", "TRI_2D : l'elimination des faces arriere (SET_STATE[3]) est ignoree", "carte", "im1gfx_tri", None,
     'dz\\s*\\|\\s*\\(\\s*dn\\s*\\&\\s*cull\\s*\\)', 'dz', False),
    ("T03", "GFX_REJ : un rejet compte pour 2", "carte", "im1gfx_core", None,
     r"rej_cnt\s*<=\s*rej_cnt\s*\+\s*\{15'd0,\s*tri_rej\}", "rej_cnt <= rej_cnt + {14'd0, tri_rej, 1'b0}", False),
    ("T04", "GFX_REJ : la lecture ne remet pas le compteur a 0", "carte", "im1gfx_core", None,
     r"if\s*\(rd_rej\)\s*rej_cnt\s*<=\s*\{15'd0,\s*tri_rej\}", "if (1'b0) rej_cnt <= {15'd0, tri_rej}", False),
    ("T05", "TRI_2D : l'echange des sommets 1 et 2 oublie la couleur (ombrage de Gouraud)", "carte", "im1gfx_tri", None,
     r"(vz1\s*<=\s*vz2;\s*)vc1\s*<=\s*vc2;", r"\1", False),
    ("T06", "TRI_2D : l'echange des sommets 1 et 2 oublie le z", "carte", "im1gfx_tri", None,
     r"(vy1\s*<=\s*vy2;\s*)vz1\s*<=\s*vz2;", r"\1", False),
    # ---- règle haut-gauche, boîte englobante, découpe en travées ----
    ("T07", "TRI_2D : regle haut-gauche de l'arete 0 inversee quand A = 0 (arete horizontale)", "carte", "im1gfx_tri", None,
     '\\~\\s*Br0\\s*\\[\\s*17\\s*\\]\\s*\\&\\s*\\(\\s*\\|\\s*Br0\\s*\\)', 'Br0[17] & (|Br0)', False),
    ("T08", "TRI_2D : arete 2 incluse quand E = 0 (pixels de l'arete dessines par les deux triangles voisins)", "carte", "im1gfx_tri", None,
     '\\{\\s*33\\s*\\{\\s*\\~\\s*tl2\\s*\\}\\s*\\}', "33'd0", False),
    ("T09", "TRI_2D : boite englobante, bord gauche arrondi a 8/16 au lieu de 7/16 (pixel dont le centre est sur le bord perdu)", "carte", "im1gfx_tri", None,
     r"t_pxmin\s*=\s*\(bxn\s*\+\s*18'sd7\)", "t_pxmin = (bxn + 18'sd8)", False),
    ("T10", "TRI_2D : le bas de la boite n'est coupe qu'a la ligne H (une ligne sous la cible est ecrite)", "carte", "im1gfx_tri", None,
     r"\(t_pymax\s*>\s*hm1\)\s*\?", "(t_pymax > hm1 + 18'sd1) ?", False),
    ("T19", "TRI_2D : une rangee de plus de 254 pixels n'est pas coupee (la travee deborde du tampon)", "carte", "im1gfx_tri", None,
     'w_en\\s*\\&\\s*\\(\\s*coupe\\s*\\|', 'w_en & (', False),
    # ---- test Z et écriture Z (R13) ----
    ("T11", "TRI_2D : test Z non strict (>= au lieu de >)", "carte", "im1gfx_tri", None,
     r"qE\[31:16\]\s*>\s*qZ\[15:0\]", "qE[31:16] >= qZ[15:0]", False),
    ("T12", "TRI_2D : l'ecriture Z (SET_STATE[1]) n'a lieu qu'avec le test Z (SET_STATE[0])", "carte", "im1gfx_tri", None,
     'zwr\\s*=\\s*st\\s*\\[\\s*1\\s*\\]', 'zwr = st[1] & st[0]', False),
    ("T13", "TRI_2D : le Z du tampon n'est jamais lu (test toujours passe)", "carte", "im1gfx_tri", None,
     'ztest\\s*=\\s*st\\s*\\[\\s*0\\s*\\]', "ztest = 1'b0", False),
    ("T14", "TRI_2D : comparaison Z faite en nombres signes (z >= 32768 se croit negatif)", "carte", "im1gfx_tri", None,
     r"qE\[31:16\]\s*>\s*qZ\[15:0\]", "$signed(qE[31:16]) > $signed(qZ[15:0])", False),
    # ---- Gouraud, gradients (diviseur), saturation ----
    ("T15", "TRI_2D : la couleur de Gouraud n'est pas utilisee (couleur du sommet 0 partout)", "carte", "im1gfx_tri", None,
     r"usec\s*\?\s*\{r5", "1'b0 ? {r5", False),
    ("T16", 'TRI_2D : diviseur, quotient negatif : bits non complementes (tronque vers 0 au lieu de floor)', "carte", "im1gfx_rdiv", None,
     'yn\\s*\\[\\s*36\\s*:\\s*0\\s*\\]\\s*\\^\\s*\\{\\s*37\\s*\\{\\s*n3\\s*\\}\\s*\\}', 'yn[36:0]', False),
    ("T17", 'TRI_2D : diviseur, numerateur negatif : le -1 (20 uns) est remplace par 0 (ceil au lieu de floor)', "carte", "im1gfx_rdiv", None,
     "\\(\\s*ln\\s*\\?\\s*mask\\s*:\\s*52'd0\\s*\\)", "52'd0", False),
    ("T18", "TRI_2D : saturation d'une composante de couleur negative oubliee (u < 0 donne un mod 256)", "carte", "im1gfx_tri", None,
     r"ucur[123]\[24\]\s*\?\s*8'd0\s*:\s*", "", True),
    # ---- GFX_PIX, masque d'écriture, arbitrage ----
    ("T20", "TRI_2D : GFX_PIX compte 1 quand les 2 pixels d'un mot sont ecrits", "carte", "im1gfx_tri", None,
     r"\{~wmask\[1\]\s*&\s*~wmask\[0\],\s*wmask\[1\]\s*\^\s*wmask\[0\]\}", "{1'b0, ~wmask[1] | ~wmask[0]}", False),
    ("T21", "SDRAM : le moteur / triangle passe avant la fenetre du CPU (latence de la fenetre non bornee)", "carte", "im1gfx_sdram", None,
     r"c_req\[1\]\s*\?\s*2'd1\s*:\s*c_req\[2\]\s*\?\s*2'd2", "c_req[2] ? 2'd2 : c_req[1] ? 2'd1", False),
    # ================ ÉTAPE 7 : géométrie 3D (bancs de tb_ggeo.v ; mutants « G ») ================
    # ---- gfx/geo_gfx.v : calcul d'un VERTEX (§11.1, R24, R25, R28) ----
    ("G01", "geometrie : division sans l'arrondi (ze >> 1) : tronque au lieu d'arrondir au plus proche", "carte", "im1gfx_geo", None,
     r"\+\s*\{15'd0,\s*ze\[14:1\]\}", "+ 29'd0", False),
    ("G02", "geometrie : ys = cy + qy au lieu de cy - qy (y de l'ecran vers le bas)", "carte", "im1gfx_geo", None,
     r"xysub\s*=\s*\(dw\s*==\s*2'd0\)\s*\?\s*sx\s*:\s*~sy", "xysub = (dw == 2'd0) ? sx : sy", False),
    ("G03", "geometrie : plan proche, ze = NEAR est devant (ze < NEAR au lieu de ze <= NEAR)", "carte", "im1gfx_geo", None,
     r"ze_derriere\s*=\s*\(ze17\s*<=\s*near17\)", "ze_derriere = (ze17 < near17)", False),
    ("G04", "geometrie : xe, ye, ze ne sont pas satures (repli sur 16 bits, R24)", "carte", "im1gfx_geo", None,
     r"rovf\s*\?\s*\{rsum\[20\],\s*\{15\{~rsum\[20\]\}\}\}\s*:\s*rsum\[15:0\]", "rsum[15:0]", False),
    ("G05", "geometrie : K >= ze compare sans le bit 15 de K (K = 32 768 pris pour 0, R28)", "carte", "im1gfx_geo", None,
     r"\(\{1'b0,\s*kk\}\s*>=", "({2'b00, kk[14:0]} >=", False),
    ("G06", "geometrie : l'arrondi + 8 192 de la somme des produits est oublie (R24)", "carte", "im1gfx_geo", None,
     r"34'sd8192", "34'sd0", False),
    ("G07", "geometrie : un sommet hors format en y n'est pas detecte", "carte", "im1gfx_geo", None,
     r"hy\s*<=\s*xy_hors", "hy <= 1'b0", False),
    ("G08", "geometrie : un sommet hors format en x n'est pas detecte", "carte", "im1gfx_geo", None,
     r"hx\s*<=\s*xy_hors", "hx <= 1'b0", False),
    ("G09", "geometrie : balayage du cache apres reset : l'entree 255 reste valide", "carte", "im1gfx_geo", None,
     r"if\s*\(sw\s*==\s*8'd255\)\s*st\s*<=\s*S_IDLE", "if (sw == 8'd254) st <= S_IDLE", False),
    ("G10", 'geometrie : le balayage invalide le mot 2 de chaque entree au lieu du mot 3 (drapeau)', "carte", "im1gfx_geo", None,
     "wr_a\\s*=\\s*\\{\\s*sw\\s*,\\s*3'd3\\s*\\}", "wr_a = {sw, 3'd2}", False),
    ("G11", "geometrie : le reset du bus ne remet pas la matrice a l'identite", "carte", "im1gfx_geo", None,
     r"mch\s*<=\s*\{16'd16384,[^;]*;", "mch <= mch;", False),
    ("G12", "geometrie : le reset du bus ne remet pas la vue (cx, cy, f, K, NEAR)", "carte", "im1gfx_geo", None,
     r"wch\s*<=\s*\{16'd1,[^;]*;", "wch <= wch;", False),
    ("G13", "geometrie : un TRI ne controle que deux des trois entrees du cache", "carte", "im1gfx_geo", None,
     r"bad\s*<=\s*bad\s*\|\s*\(rdq\[17:16\]\s*!=\s*2'b00\);", "bad <= bad;", False),
    ("G14", "geometrie : zs lu 1 bit trop haut dans le quotient", "carte", "im1gfx_geo", None,
     r"\{2'b00,\s*nq\[15:0\]\}\s*;", "{2'b00, nq[16:1]};", False),
    ("G15", "geometrie : zs = 65 534 au lieu de 65 535 quand K >= ze", "carte", "im1gfx_geo", None,
     r"18'h0FFFF", "18'h0FFFE", False),
    ("G16", "geometrie : TRI : les indices i1 et i2 du mot sont echanges", "carte", "im1gfx_geo", None,
     r"ti1\s*<=\s*in_data\[15:8\]\s*;\s*ti2\s*<=\s*in_data\[7:0\]\s*;", "ti1 <= in_data[7:0]; ti2 <= in_data[15:8];", False),
    ("G17", "geometrie : un VERTEX derriere le plan proche est range comme valide", "carte", "im1gfx_geo", None,
     r"flag_w\s*=\s*behind\s*\?\s*2'b01\s*:", "flag_w = behind ? 2'b00 :", False),
    ("G18", "geometrie : f lu sur 9 bits seulement (f >= 512 faux)", "carte", "im1gfx_geo", None,
     r"fo\s*=\s*wch\[41:32\]", "fo = {1'b0, wch[40:32]}", False),
    ("G19", "geometrie : SET_MATRIX s'arrete au 11e mot (le 12e est pris pour un en-tete)", "carte", "im1gfx_geo", None,
     r"if\s*\(cnt\s*==\s*4'd11\)\s*st\s*<=\s*S_IDLE", "if (cnt == 4'd10) st <= S_IDLE", False),
    ("G20", "geometrie : le signe de xe * f est oublie (qx toujours positif)", "carte", "im1gfx_geo", None,
     r"sx\s*<=\s*pn\[25\]", "sx <= 1'b0", False),
    ("G21", 'geometrie : TRI_2D emis avec 11 mots de parametres au lieu de 12', "carte", "im1gfx_geo", None,
     "tex\\s*\\?\\s*3'd5\\s*:\\s*3'd3", "tex ? 3'd5 : 3'd2", False),
    ("G22", "geometrie : zs : 15 pas de division au lieu de 16", "carte", "im1gfx_geo", None,
     r"dcnt\s*<=\s*5'd15", "dcnt <= 5'd14", False),
    ("G23", "geometrie : le test hors format n'accepte que 15 bits (|xs| < 1 024 pixels)", "carte", "im1gfx_geo", None,
     r"xy_hors\s*=\s*\(xyf\[30:15\]\s*!=\s*\{16\{xyf\[15\]\}\}\)", "xy_hors = (xyf[30:14] != {17{xyf[14]}})", False),
    # ---- branchement : aiguillage 0x11-0x14, GFX_REJ, GFX_STAT[1], reset (gfx/moteur_gfx.v, gfx/gfx_ref.v) ----
    ("G30", "aiguillage : TRI (0x14) n'est plus envoye a la geometrie (commande inconnue)", "carte", "im1gfx_moteur", 'function\\s+is3d',
     "c\\s*<\\s*=\\s*8'h14", "c <= 8'h13", False),
    ("G31", "aiguillage : SET_MATRIX (0x11) n'est plus envoye a la geometrie (commande inconnue)", "carte", "im1gfx_moteur", 'function\\s+is3d',
     "c\\s*>\\s*=\\s*8'h11", "c >= 8'h12", False),
    ("G32", "aiguillage : l'envoi d'un mot a la geometrie ne attend pas in_ready", "carte", "im1gfx_moteur", r"sh\[S_G1\]\s*\)\s*if",
     r"\(g_in_ready\)", "(1'b1)", False),
    ("G33", "aiguillage : TRI_2D de la geometrie : mot d'indice decale (tw_i = oc au lieu de oc - 1)", "carte", "im1gfx_moteur", None,
     ":\\s*oc\\s*\\-\\s*5'd1\\s*;\\s*tw_d\\s*<\\s*=\\s*g_out_data", ': oc; tw_d <= g_out_data', False),
    ("G34", "GFX_REJ : les rejets du cache de la geometrie ne sont pas comptes", "carte", "im1gfx_core", None,
     r"\+\s*\{15'd0,\s*geo_rej\}", "", True),
    ("G35", "GFX_REJ : un rejet du cache compte pour 2", "carte", "im1gfx_core", None,
     r"\{15'd0,\s*geo_rej\}", "{14'd0, geo_rej, 1'b0}", True),
    ("G36", "reset : la geometrie ne suit pas le reset du bus (cache, matrice, vue gardes)", "carte", "im1gfx_moteur", r"im1gfx_geo\s+u_geo",
     r"\.rst_n\(rst_n\)", ".rst_n(1'b1)", False),
    ("G37", "GFX_STAT[1] : le moteur n'est plus occupe pendant un calcul de geometrie ni FIFO non vide", "carte", "im1gfx_moteur", None,
     r"assign\s+busy\s*=\s*~sh\[S_IDLE\]\s*\|\s*\(fcnt\s*!=\s*11'd0\)\s*\|\s*geo_busy", "assign busy = 1'b0", False),
    ("G39", "GFX_STAT[1] : sans l'etat du moteur (seulement FIFO non vide ou geometrie occupee)", "carte", "im1gfx_moteur", None,
     r"assign\s+busy\s*=\s*~sh\[S_IDLE\]\s*\|", "assign busy = ", False),
    ("G40", "GFX_STAT[1] : la FIFO non vide n'occupe plus le moteur (moteur et geometrie seulement)", "carte", "im1gfx_moteur", None,
     r"\|\s*\(fcnt\s*!=\s*11'd0\)\s*\|\s*geo_busy", "| geo_busy", False),
    # ================ ÉTAPE 8 : modes graphiques hérités et miroir (bancs de tb_gher.v ; mutants « H ») ================
    # ---- carte : image 1 bit, couleur par case, image 4 bits, palette (gfx/video_gfx.v) ----
    ("H01", "couleur par case : octets haut et bas de l'attribut echanges (case paire / impaire)", "carte", "im1gfx_video", None,
     r"lpx2\[3\]\s*\?\s*lc2\[7:0\]\s*:\s*lc2\[15:8\]", "lpx2[3] ? lc2[15:8] : lc2[7:0]", False),
    ("H02", "priorite : la couleur par case passe devant l'image 4 bits", "carte", "im1gfx_video", None,
     r"\(lin2\s*&\s*p_mode\[2\]\)\s*\?\s*gnib2", "(lin2 & p_mode[2] & ~p_mode[1]) ? gnib2", False),
    ("H03", "palette programmable ignoree dans les modes graphiques", "carte", "im1gfx_video", None,
     r"rgb_txt\s*=\s*p_mode\[3\]\s*\?", "rgb_txt = (p_mode[3] & ~p_mode[0]) ?", False),
    ("H04", "image 1 bit : encre et fond de VID_COLORS echanges", "carte", "im1gfx_video", None,
     r"\(\(lin2\s*&\s*gbit2\)\s*\?\s*p_colors\[3:0\]\s*:\s*p_colors\[7:4\]\)", "((lin2 & gbit2) ? p_colors[7:4] : p_colors[3:0])", False),
    ("H05", "bordure : le fond n'est plus force hors de l'image (le dernier mot lu s'y voit)", "carte", "im1gfx_video", None,
     r"\(\(lin2\s*&\s*gbit2\)\s*\?\s*p_colors\[3:0\]", "((gbit2) ? p_colors[3:0]", False),
    ("H06", "image 4 bits : pixel de gauche = bits 3-0 au lieu de 15-12", "carte", "im1gfx_video", None,
     r"\(lpx2\[1:0\]\s*==\s*2'd0\)\s*\?\s*lw2\[15:12\]", "(lpx2[1:0] == 2'd0) ? lw2[3:0]", False),
    ("H07", "image 4 bits : moitiés du mot de 32 bits echangees (mots de 16 bits pair / impair)", "carte", "im1gfx_video", None,
     r"lpx1\[2\]\s*\?\s*ext_q\[31:16\]\s*:\s*ext_q\[15:0\]", "lpx1[2] ? ext_q[15:0] : ext_q[31:16]", False),
    ("H08", "480p : image 1 bit une ligne trop bas (y0 = 49 au lieu de 48)", "carte", "im1gfx_video", None,
     r"(LGY0\s*=\s*V720\s*\?\s*72\s*:\s*)48\b", r"\g<1>49", False),
    ("H09", "720p : image 1 bit / couleur par case un pixel a gauche (x0 = 255 au lieu de 256)", "carte", "im1gfx_video", None,
     r"(LGX0\s*=\s*V720\s*\?\s*)256\b", r"\g<1>255", False),
    ("H10", "720p : image 4 bits x4 au lieu de x5", "carte", "im1gfx_video", None,
     r"(L4S\s*=\s*V720\s*\?\s*)5\b", r"\g<1>4", False),
    ("H11", "couleur par case : adresse de l'attribut decalee (ligne de cases de lpy[6:2])", "carte", "im1gfx_video", None,
     r"attr_addr\s*=\s*\{lpy\[7:3\]", "attr_addr = {lpy[6:2]", False),
    ("H12", "image 4 bits : FB_SHOW = 0 lit l'image 1 et FB_SHOW = 1 l'image 0", "carte", "im1gfx_fetch4", None,
     r"BASE32\s*\+\s*\(show_n\s*\?\s*IMG1\s*:\s*21'd0\)", "BASE32 + (show_n ? 21'd0 : IMG1)", False),
    # ---- carte : GFX_STAT[7] ----
    ("H13", "GFX_STAT[7] : la photo de FB_SHOW n'est prise que si l'image 4 bits est affichee", "carte", "im1gfx_fetch4", None,
     r"show_l\s*<=\s*r_show\s*;\s*start_pend", "if (r_act) show_l <= r_show; start_pend", False),
    ("H14", "GFX_STAT[7] : la photo de FB_SHOW vaut 1 apres le reset du bus", "carte", "im1gfx_fetch4", None,
     r"done_tgl\s*<=\s*1'b0\s*;\s*show_l\s*<=\s*1'b0", "done_tgl <= 1'b0; show_l <= 1'b1", False),
    ("H15", "FB_SHOW : le miroir ecrit le bit 1 au lieu du bit 0", "carte", "im1gfx_core", None,
     r"3'd5\s*:\s*fb_show\s*<=\s*c_d\[0\]", "3'd5: fb_show     <= c_d[1]", False),
    # ---- carte : miroir des attributs, de BANK0 / BANK1 et des fenetres ----
    ("H16", "miroir : attribut i ecrit a l'indice i + 1", "carte", "im1gfx_core", r"\bu_attr\b",
     r"\.waddr\s*\(\s*c_a\[8:0\]\s*\)", ".waddr(c_a[8:0] + 9'd1)", False),
    ("H17", "miroir : la fenetre 0xA000 utilise BANK1 et la fenetre 0xC000 BANK0", "carte", "im1gfx_core", None,
     r"fen_bank\s*=\s*c_a\[14\]\s*\?\s*bank1\s*:\s*bank0", "fen_bank = c_a[14] ? bank0 : bank1", False),
    ("H18", "miroir : BANK0 et BANK1 echanges (0xF060 -> bank1)", "carte", "im1gfx_core", None,
     r"if\s*\(c_a\[0\]\)\s*bank1\s*<=\s*c_d\[8:0\]\s*;\s*else\s*bank0\s*<=\s*c_d\[8:0\]\s*;",
     "if (c_a[0]) bank0 <= c_d[8:0]; else bank1 <= c_d[8:0];", False),
    ("H19", "miroir : BANK1 copie sur 8 bits seulement", "carte", "im1gfx_core", None,
     r"bank1\s*<=\s*c_d\[8:0\]", "bank1 <= {1'b0, c_d[7:0]}", False),
    ("H20", "miroir : ecriture de fenetre rangee a l'adresse sur 12 bits (A[11:0] au lieu de A[12:0])", "carte", "im1gfx_core", None,
     r"\{fen_bank\s*,\s*c_a\[12:1\]\}", "{fen_bank, 1'b0, c_a[11:1]}", False),
    ("H21", "miroir : la carte n'accepte que les banques 504-506 (fenetre de 3 banques)", "carte", "im1gfx_core", None,
     r"\(fen_bank\s*-\s*FB_BANK0\)\s*<\s*9'd4", "(fen_bank - FB_BANK0) < 9'd3", False),
    # ---- CPU : le miroir (im1_ref.v) ----
    ("H31", "480p : image 4 bits une ligne trop bas (y0 = 97 au lieu de 96)", "carte", "im1gfx_video", None,
     r"(L4Y0\s*=\s*V720\s*\?\s*0\s*:\s*)96\b", r"\g<1>97", False),
    ("H22", "CPU : les attributs 0x8C00-0x8D7F ne sont pas envoyes", "cpu", "im1r_core", None,
     r"\|\s*mir_vreg\s*\|\s*mir_attr\s*\|", "| mir_vreg |", False),
    ("H23", "CPU : BANK1 (0xF061) n'est pas envoye, seulement BANK0", "cpu", "im1r_core", None,
     r"d_addr\[15:1\]\s*==\s*15'h7830", "d_addr[15:0] == 16'hF060", False),
    ("H24", "CPU : une banque de trop est envoyee (504-508)", "cpu", "im1r_core", None,
     r"\(fb_rel\s*<\s*9'd4\)", "(fb_rel < 9'd5)", False),
    ("H25", "CPU : la banque 507 n'est pas envoyee (504-506)", "cpu", "im1r_core", None,
     r"\(fb_rel\s*<\s*9'd4\)", "(fb_rel < 9'd3)", False),
    ("H26", "CPU : le test de banque ignore BANK1 (fenetre 0xC000 jugee avec BANK0)", "cpu", "im1r_core", None,
     r"win_bank\s*=\s*sel_win1\s*\?\s*bank1\s*:\s*bank0", "win_bank = bank0", False),
    ("H27", "CPU : le miroir de fenetre oublie de verifier l'adresse (toute ecriture part si la banque est bonne)", "cpu", "im1r_core", None,
     r"GFX_MIRROR\[2\]\s*&\s*sel_sdr\s*&", "GFX_MIRROR[2] &", False),
    ("H28", "CPU : le filtre de la VRAM laisse passer 0x8D80-0x8FFF", "cpu", "im1r_core", None,
     r"\(d_addr\[11:10\]\s*!=\s*2'b11\)", "1'b1", False),
    ("H29", "CPU : la lecture d'un attribut rend la reponse de la carte (au lieu de la valeur locale)", "cpu", "im1r_core", None,
     r"sel_attr\s*\?\s*4'd4", "sel_attr ? 4'd8", False),
    ("H30", "CPU : la lecture d'un attribut est envoyee a la carte (paquet de lecture en trop)", "cpu", "im1r_core", None,
     r"wire\s+gfx_rd\s*=\s*io_gfx\s*\|\s*sel_gwin\s*;", "wire gfx_rd = io_gfx | sel_gwin | sel_attr;", False),
    # ================ ÉTAPE 9 : tramage de Bayer et textures (bancs de tb_gtex.v ; mutants « X ») ================
    # ---- tramage (§15.1) : gfx/tri_gfx.v, étage P3 du pipeline de couleur ----
    ("X01", "tramage : matrice de Bayer, case (1, 0) = 11 au lieu de 12", "carte", "im1gfx_tri", None,
     r"(4'h4:\s*bayer\s*=\s*)4'd12", r"\g<1>4'd11", False),
    ("X02", "tramage : matrice de Bayer, case (0, 1) = 7 au lieu de 8", "carte", "im1gfx_tri", None,
     r"(4'h1:\s*bayer\s*=\s*)4'd8", r"\g<1>4'd7", False),
    ("X03", 'tramage : rouge et bleu ajoutent d >> 2 au lieu de d >> 1 (decalage du rouge)', "carte", "im1gfx_tri", None,
     "mr10\\s*\\[\\s*15\\s*:\\s*8\\s*\\]\\s*\\}\\s*\\+\\s*\\{\\s*6'd0\\s*,\\s*dv\\s*\\[\\s*3\\s*:\\s*1\\s*\\]\\s*\\}", "mr10[15:8]} + {7'd0, dv[3:2]}", False),
    ("X04", 'tramage : le vert ajoute d >> 1 au lieu de d >> 2 (decalage du vert)', "carte", "im1gfx_tri", None,
     "mg10\\s*\\[\\s*15\\s*:\\s*8\\s*\\]\\s*\\}\\s*\\+\\s*\\{\\s*7'd0\\s*,\\s*dv\\s*\\[\\s*3\\s*:\\s*2\\s*\\]\\s*\\}", "mg10[15:8]} + {6'd0, dv[3:1]}", False),
    ("X05", "tramage : pas de saturation du rouge (31 + 1 repasse a 0)", "carte", "im1gfx_tri", None,
     r"rd9\[8\]\s*\?\s*5'd31\s*:\s*rd9\[7:3\]", "rd9[7:3]", False),
    ("X06", "tramage : pas de saturation du vert (63 + 1 repasse a 0)", "carte", "im1gfx_tri", None,
     r"gd9\[8\]\s*\?\s*6'd63\s*:\s*gd9\[7:2\]", "gd9[7:2]", False),
    ("X07", "tramage : pas de saturation du bleu (31 + 1 repasse a 0)", "carte", "im1gfx_tri", None,
     r"bd9\[8\]\s*\?\s*5'd31\s*:\s*bd9\[7:3\]", "bd9[7:3]", False),
    ("X08", 'tramage : indices de la matrice transposes (BAYER[px & 3][py & 3])', "carte", "im1gfx_tri", None,
     '\\{\\s*py\\s*\\[\\s*1\\s*:\\s*0\\s*\\]\\s*,\\s*px\\s*\\[\\s*1\\s*:\\s*0\\s*\\]\\s*\\}', '{px[1:0], py[1:0]}', False),
    ("X09", "tramage : le bit 4 n'agit qu'avec Gouraud (un triangle texture plat n'est pas trame)", "carte", "im1gfx_tri", None,
     'dith\\s*\\?\\s*bayer', '(dith & gour) ? bayer', False),
    ("X10", 'tramage : un triangle plat non texture est aussi trame (c0 change avec le bit 4)', "carte", "im1gfx_tri", None,
     'usec\\s*=\\s*gour\\s*\\|\\s*w_tex', 'usec = gour | w_tex | dith', False),
    ("X11", "tramage : SET_STATE[4] n'arrive pas au triangle (mot d'etat sur 4 bits)", "carte", "im1gfx_core", None,
     '\\.\\s*st\\s*\\(\\s*mot_state\\s*\\)', ".st({mot_state[15:5], 1'b0, mot_state[3:0]})", False),
    # ---- LOAD_TEX (§15.2) : gfx/moteur_gfx.v (commande), im1gfx_texmem (mémoire) ----
    ("X12", "LOAD_TEX : largeur et hauteur echangees (wl = p[3:2], hl = p[1:0])", "carte", "im1gfx_moteur", None,
     r"tx_wl\s*<=\s*hdr\[1:0\];\s*tx_hl\s*<=\s*hdr\[3:2\]", "tx_wl <= hdr[3:2]; tx_hl <= hdr[1:0]", False),
    ("X13", "LOAD_TEX : seule la moitie des texels est lue", "carte", "im1gfx_moteur", r"if\s*\(sh\[S_LT0\]\)",
     r"22'd32\s*<<", "22'd16 <<", False),
    ("X14", "LOAD_TEX : adresse A16 sur 21 bits (base_h[5] perdu : le tour de 2^22 est faux)", "carte", "im1gfx_moteur", r"if\s*\(sh\[S_LT0\]\)",
     r"\{pr0\[5:0\],\s*pr1\[15:1\]\}", "{1'b0, pr0[4:0], pr1[15:1]}", False),
    ("X15", "LOAD_TEX : base impaire non reconnue (parite du texel (0, 0) ignoree)", "carte", "im1gfx_moteur", None,
     r"lt_pd\s*<=\s*pr1\[0\]", "lt_pd <= 1'b0", False),
    ("X16", "texture : le mot de trop d'une base impaire est range (il ecrase un texel de la texture ou de sa voisine)", "carte", "im1gfx_texmem", None,
     'we_e\\s*=\\s*lt_v\\s*\\&\\s*\\~\\s*\\(\\s*pd\\s*\\&\\s*lt_l\\s*\\)', 'we_e = lt_v', False),
    # (X17 retire : « le mot n° 0 d'une base impaire ecrase le texel 4 095 » est EQUIVALENT : le mot n° 2048 de la meme texture 64 x 64 reecrit le texel 4 095,
    #  et pour toute texture plus petite le texel 4 095 n'est jamais lu.)
    # ---- TRI_TEX (§15.2) : gfx/tri_gfx.v et décodage dans gfx/moteur_gfx.v ----
    ("X18", 'TRI_TEX : tu masque par H - 1 au lieu de W - 1', "carte", "im1gfx_tri", None,
     'tuu\\s*=\\s*uf\\s*\\[\\s*13\\s*:\\s*8\\s*\\]\\s*\\&\\s*tumask', 'tuu = uf[13:8] & tvmask', False),
    ("X19", "TRI_TEX : masque de u pour W = 64 faux (31 au lieu de 63)", "carte", "im1gfx_tri", None,
     r"default:\s*tumask\s*=\s*6'b111111", "default: tumask = 6'b011111", False),
    ("X20", 'TRI_TEX : indice du texel pour W = 16 avec un pas de 8 (tv * 8 + tu)', "carte", "im1gfx_tri", None,
     "2'd1\\s*:\\s*ti8\\s*<\\s*=\\s*\\{\\s*tx_sl\\s*,\\s*9'd0\\s*\\}\\s*\\|\\s*\\{\\s*3'd0\\s*,\\s*tvv\\s*,\\s*4'd0\\s*\\}", "2'd1: ti8 <= {tx_sl, 9'd0} | {4'd0, tvv, 3'd0}", False),
    ("X21", "TRI_TEX : modulation par C8 au lieu de C8 + 1 (le blanc 0xFFFF n'est plus le texel exact)", "carte", "im1gfx_tri", None,
     "kc\\s*\\[\\s*8\\s*\\]\\s*\\[\\s*15\\s*:\\s*8\\s*\\]\\s*\\}\\s*\\+\\s*9'd1", "kc[8][15:8]} + 9'd0", False),
    ("X22", "TRI_TEX : T8 sans recopie des bits de poids fort ({R5, 000})", "carte", "im1gfx_tri", None,
     r"\{tq\[15:11\],\s*tq\[15:13\]\}", "{tq[15:11], 3'b000}", False),
    ("X23", "TRI_TEX : u et v du sommet 0 echanges a l'arrivee des mots", "carte", "im1gfx_moteur", None,
     r"(5'd4:\s*txmap\s*=\s*)5'd12;(\s*5'd5:\s*txmap\s*=\s*)5'd13;", r"\g<1>5'd13;\g<2>5'd12;", False),
    ("X24", "TRI_TEX : l'echange des sommets 1 et 2 oublie u et v", "carte", "im1gfx_tri", None,
     r"vu1\s*<=\s*vu2;\s*vv1\s*<=\s*vv2;\s*vu2\s*<=\s*vu1;\s*vv2\s*<=\s*vv1;", "", False),
    ("X25", 'TRI_TEX plat : u et v ne sont pas interpoles (sans Gouraud)', "carte", "im1gfx_tri", None,
     "suiv\\s*=\\s*g\\s*\\?\\s*3'd1\\s*:\\s*t\\s*\\?\\s*3'd4\\s*:\\s*3'd6", "suiv = g ? 3'd1 : 3'd6", False),
    ("X26", "TRI_TEX : commande de 18 mots au lieu de 19 (une valeur de u2 / v2 manque)", "carte", "im1gfx_moteur", None,
     r"8'h16:\s*plen\s*=\s*5'd18", "8'h16: plen = 5'd17", False),
    # ---- décodage 0x15 / 0x16 ----
    ("X27", 'decodage : 0x16 (TRI_TEX) est une commande inconnue', "carte", "im1gfx_moteur", 'function\\s+known',
     "c\\s*<\\s*=\\s*8'h19", "c <= 8'h19 && c != 8'h16", False),
    ("X28", "decodage : LOAD_TEX (0x15) est lu puis ignore", "carte", "im1gfx_moteur", None,
     r"8'h15:\s*dispatch\s*=\s*S_LT0", "8'h15: dispatch = S_IDLE", False),
    # ---- charge : la SDRAM partagee avec le balayage et la fenetre du CPU ----
    ("X29", "SDRAM : le moteur (LOAD_TEX, TRI_TEX) passe avant la fenetre du CPU (latence de la fenetre non bornee)", "carte", "im1gfx_sdram", None,
     r"c_req\[1\]\s*\?\s*2'd1\s*:\s*c_req\[2\]\s*\?\s*2'd2", "c_req[2] ? 2'd2 : c_req[1] ? 2'd1", False),
    # ---------------- étape 11 : CPU_VIDEO = 0 (bancs de tb_cpuvid0.v) ----------------
    ("C01", "CPU_VIDEO = 0 : la lecture d'un attribut rend 0 au lieu de la reponse de la carte", "cpu", "im1r_core", None,
     r"\(CPU_VIDEO\s*!=\s*0\)\s*\?\s*attr_loc\s*:\s*gb_rdata", "(CPU_VIDEO != 0) ? attr_loc : 16'h0000", False),
    ("C02", "CPU_VIDEO = 0 : la lecture d'un attribut n'est pas envoyee a la carte (aucun paquet de lecture)", "cpu", "im1r_core", None,
     r"wire\s+attr_rem\s*=\s*\(CPU_VIDEO\s*==\s*0\)\s*&", "wire attr_rem = 1'b0 &", False),
    ("C03", "CPU_VIDEO = 0 : les ecritures d'attributs ne sont postees que si GFX_MIRROR[1] = 1", "cpu", "im1r_core", None,
     r"\(GFX_MIRROR\[1\]\s*\|\s*\(CPU_VIDEO\s*==\s*0\)\)", "GFX_MIRROR[1]", False),
    ("C04", "CPU_VIDEO = 1 : la lecture d'un attribut est aussi envoyee a la carte (attente du pont en trop)", "cpu", "im1r_core", None,
     r"wire\s+attr_rem\s*=\s*\(CPU_VIDEO\s*==\s*0\)\s*&\s*sel_attr", "wire attr_rem = sel_attr", False),
    ("C05", "balayage : VID_FRAME +1 une ligne trop tot (en (799, 478) au lieu de (799, 479))", "cpu", "im1r_video", None,
     r"x\s*==\s*10'd799\s*&&\s*y\s*==\s*10'd479", "x == 10'd799 && y == 10'd478", False),
    ("C06", "CPU_VIDEO = 0 : show_l pris en compte une ligne trop tard (ligne 95 au lieu de 94)", "cpu", "im1r_video", None,
     r"\(y\s*==\s*10'd94\)", "(y == 10'd95)", False),
    ("C07", "palette : l'ecriture de PAL_DATA ne change rien (la relecture rend la palette CGA)", "cpu", "im1r_video", None,
     r"if\s*\(pal_we\)\s*pal\[pal_wa\]\s*<=\s*pal_wd", "if (1'b0) pal[pal_wa] <= pal_wd", False),
    ("C08", "vf_go sans le mode image 4 bits : show_l suit FB_SHOW meme en texte", "cpu", "im1r_video", None,
     r"gfx_mode\s*&\s*gfx_fb4\s*&\s*\(x\s*==\s*10'd0\)", "gfx_mode & (x == 10'd0)", False),
    ("C09", "CPU_VIDEO = 0 : show_l reste a 1 (FB_SHOW = 0 n'est jamais pris en compte)", "cpu", "im1r_vfetch", None,
     r"show_l\s*<=\s*fb_show", "show_l <= 1'b1", False),
    # ================ ÉTAPE 9e : transparence 50 % (bancs de tb_gtransp.v ; mutants « Y ») ================
    # ---- moyenne et phases des triangles : gfx/tri_gfx.v ----
    ("Y01", "moy (triangle) : masque 0xF7DE perdu sur a (la retenue d'une composante passe a la voisine)", "carte", "im1gfx_tri", r"function\s+\[15:0\]\s+moy",
     r"(\{1'b0,\s*a\[15:1\]\s*&\s*)15'h7BEF", r"\g<1>15'h7FFF", False),
    ("Y02", "moy (triangle) : le bit de poids faible du rouge de b est garde (masque 0x7FEF)", "carte", "im1gfx_tri", r"function\s+\[15:0\]\s+moy",
     r"(\+\s*\{1'b0,\s*b\[15:1\]\s*&\s*)15'h7BEF", r"\g<1>15'h7FEF", False),
    ("Y03", "moy (triangle) : OU au lieu de la somme des deux moities", "carte", "im1gfx_tri", r"function\s+\[15:0\]\s+moy",
     r"(a\[15:1\]\s*&\s*15'h7BEF\}\s*)\+", r"\g<1>|", False),
    ("Y04", 'triangle : les deux moities du mot de la cible sont inversees (pixel pair moyenne avec le voisin)', "carte", "im1gfx_tri", None,
     'melange\\s*\\(\\s*qO\\s*\\[\\s*15\\s*:\\s*0\\s*\\]\\s*,\\s*qC\\s*\\[\\s*31\\s*:\\s*16\\s*\\]\\s*,\\s*bl\\s*\\)\\s*,\\s*melange\\s*\\(\\s*qE\\s*\\[\\s*15\\s*:\\s*0\\s*\\]\\s*,\\s*qC\\s*\\[\\s*15\\s*:\\s*0\\s*\\]\\s*,\\s*bl\\s*\\)', 'melange(qO[15:0], qC[15:0], bl), melange(qE[15:0], qC[31:16], bl)', False),
    ("Y05", 'triangle : la moyenne est faite meme sans SET_STATE[5] (les triangles opaques sont moyennes)', "carte", "im1gfx_tri", None,
     ':\\s*tr\\s*\\?\\s*mel', ": 1'b1 ? mel", False),
    ("Y06", 'triangle : pas de moyenne quand le test Z est actif (bit 0)', "carte", "im1gfx_tri", None,
     ':\\s*tr\\s*\\?\\s*mel', ': (tr & ~ztest) ? mel', False),
    ("Y07", 'triangle : la transparence est ignoree en Gouraud (tr = st[5] & ~st[2])', "carte", "im1gfx_tri", None,
     'tr\\s*=\\s*st\\s*\\[\\s*5\\s*\\]', 'tr = st[5] & ~st[2]', False),
    ("Y08", 'triangle : la transparence est ignoree pour TRI_TEX (tr = st[5] & ~tx)', "carte", "im1gfx_tri", None,
     ':\\s*tr\\s*\\?\\s*mel', ': (tr & ~w_tex) ? mel', False),
    ("Y09", "triangle : la couleur de la cible n'est pas lue sans test Z (phase 3 sautee au depart)", "carte", "im1gfx_tri", None,
     'ztest\\s*\\?\\s*Q_ZR\\s*:\\s*tr\\s*\\?\\s*Q_CR\\s*:\\s*Q_CW', 'ztest ? Q_ZR : Q_CW', False),
    ("Y10", "triangle : la couleur de la cible n'est pas lue apres la lecture du Z (phase 3 sautee)", "carte", "im1gfx_tri", None,
     '\\(\\s*rq\\s*=\\s*=\\s*Q_ZR\\s*\\)\\s*\\?\\s*\\(\\s*tr\\s*\\?\\s*Q_CR\\s*:\\s*Q_CW\\s*\\)', '(rq == Q_ZR) ? Q_CW', False),
    ("Y11", "triangle : la couleur de la cible est lue a l'adresse du plan Z", "carte", "im1gfx_tri", None,
     '\\(\\s*rq\\s*\\[\\s*1\\s*\\]\\s*\\^\\s*rq\\s*\\[\\s*0\\s*\\]\\s*\\)\\s*\\?\\s*tb', '(rq == Q_CW) ? tb', False),
    ("Y12", 'triangle : le tampon COLD est ecrit avec un mot de decalage', "carte", "im1gfx_tri", None,
     'COLD\\s*\\[\\s*rc_i\\s*\\]', "COLD[rc_i + 7'd1]", False),
    ("Y13", "triangle : COLD est relu a l'adresse du mot courant (pas d'avance sur le suivant)", "carte", "im1gfx_tri", None,
     'qC\\s*<\\s*=\\s*COLD\\s*\\[\\s*wreq\\s*\\?\\s*wi_n\\s*:\\s*wi\\s*\\]', 'qC <= COLD[wi]', False),
    ("Y14", 'triangle : la lecture de la couleur de la cible ecrit dans la SDRAM', "carte", "im1gfx_tri", None,
     'we\\s*<\\s*=\\s*rq\\s*\\[\\s*1\\s*\\]', 'we <= rq[1] | rq[0]', False),
    ("Y15", "melange additif : le rouge n'est pas sature", "carte", "im1gfx_tri", 'function\\s*\\[15:0\\]\\s*ajout',
     '\\{\\s*5\\s*\\{\\s*r\\s*\\[\\s*5\\s*\\]\\s*\\}\\s*\\}', "5'd0", False),
    ("Y16", "carte : SET_STATE[5] n'arrive pas au triangle (mot d'etat sur 5 bits)", "carte", "im1gfx_core", None,
     '\\.\\s*st\\s*\\(\\s*mot_state\\s*\\)', ".st({mot_state[15:6], 1'b0, mot_state[4:0]})", False),
    # ---- BLIT p[1] : gfx/moteur_gfx.v ----
    ("Y17", "BLIT : p[0] au lieu de p[1] choisit la lecture de la destination (S_BS7)", "carte", "im1gfx_moteur", None,
     r"hdr\[1\]\s*\?\s*S_BS7\s*:\s*S_BS5", "hdr[0] ? S_BS7 : S_BS5", False),
    ("Y18", "BLIT : p[0] au lieu de p[1] choisit la moyenne (bx_tr)", "carte", "im1gfx_moteur", None,
     r"bx_tr\s*<=\s*hdr\[1\]", "bx_tr <= hdr[0]", False),
    ("Y19", "BLIT : la destination est lue a l'adresse de la source", "carte", "im1gfx_moteur", r"if\s*\(sh\[S_BS7\]\)",
     r"(bx_dst\s*<=\s*1'b1;\s*bx_wa\s*<=\s*)da\[21:1\]", r"\g<1>sa[21:1]", False),
    ("Y20", "BLIT : la destination est lue sur le nombre de mots de la SOURCE (parites differentes : un mot de moins)", "carte", "im1gfx_moteur", r"if\s*\(sh\[S_BS7\]\)",
     r"(bx_nw\s*<=\s*\{4'd0,\s*)bl_sum_w", r"\g<1>bl_sum_r", False),
    ("Y21", "BLIT : la lecture de la destination va dans le tampon de la source (bx_dst = 0)", "carte", "im1gfx_moteur", r"if\s*\(sh\[S_BS7\]\)",
     r"bx_dst\s*<=\s*1'b1", "bx_dst <= 1'b0", False),
    ("Y22", "BLIT : bx_dst n'est pas remis a 0 : la source du BLIT suivant est lue dans dmem", "carte", "im1gfx_moteur", r"if\s*\(sh\[S_BS4\]\)",
     r"bx_dst\s*<=\s*1'b0;\s*", "", False),
    ("Y23", "BLIT : dmem ecrit avec les mots deux a deux inverses (adresse ^ 1)", "carte", "im1gfx_moteur", None,
     r"dmem\[bwp\]\s*<=\s*rdata", "dmem[bwp ^ 9'd1] <= rdata", False),
    ("Y24", "BLIT : le mot de dmem lu n'a pas d'avance (dra = dp : un mot de retard)", "carte", "im1gfx_moteur", None,
     r"dra\s*=\s*wreq\s*\?\s*dp\s*\+\s*9'd1\s*:\s*dp", "dra = dp", False),
    ("Y25", "BLIT : dp n'est pas remis a 0 au depart d'un transfert", "carte", "im1gfx_moteur", r"if\s*\(bx_go\)\s*begin",
     r"(bwp\s*<=\s*9'd0;\s*)dp\s*<=\s*9'd0;", r"\g<1>", False),
    ("Y26", "BLIT : moitie haute de la destination remplacee par la moitie basse", "carte", "im1gfx_moteur", None,
     r"qd\[31:17\]\s*&\s*15'h7BEF", "qd[15:1] & 15'h7BEF", False),
    ("Y27", "BLIT : masque 0xF7DE perdu sur la source (moitie basse)", "carte", "im1gfx_moteur", None,
     r"o32\[15:1\]\s*&\s*15'h7BEF", "o32[15:1] & 15'h7FFF", False),
    ("Y28", "BLIT : OU au lieu de la somme (moitie haute)", "carte", "im1gfx_moteur", None,
     r"(o32\[31:17\]\s*&\s*15'h7BEF\}\s*)\+", r"\g<1>|", False),
    ("Y29", 'BLIT : KEY testee sur le pixel moyenne (pas sur la source)', "carte", "im1gfx_moteur", None,
     '\\(\\s*o32\\s*\\[\\s*15\\s*:\\s*0\\s*\\]\\s*=\\s*=\\s*st_key\\s*\\)', '(t32[15:0] == st_key)', False),
    ("Y30", 'BLIT : KEY testee sur la destination (moitie haute)', "carte", "im1gfx_moteur", None,
     '\\(\\s*o32\\s*\\[\\s*31\\s*:\\s*16\\s*\\]\\s*=\\s*=\\s*st_key\\s*\\)', '(qd[31:16] == st_key)', False),
    ("Y31", "CLEAR / FILL_RECT : la couleur constante est moyennee apres un BLIT transparent (bx_tr collant prioritaire)", "carte", "im1gfx_moteur", None,
     r"bx_cm\s*\?\s*\{bx_c,\s*bx_c\}\s*:\s*bx_tr\s*\?\s*t32\s*:\s*o32", "bx_tr ? t32 : bx_cm ? {bx_c, bx_c} : o32", False),
    ("Y32", "BLIT : bx_tr est collant (un BLIT p[1] = 0 suivant est moyenne)", "carte", "im1gfx_moteur", None,
     r"bx_tr\s*<=\s*hdr\[1\]", "bx_tr <= bx_tr | hdr[1]", False),
    ("Y33", "BLIT : KEY ignoree quand p[1] = 1", "carte", "im1gfx_moteur", None,
     r"bx_key\s*<=\s*hdr\[0\];\s*bx_tr", "bx_key <= hdr[0] & ~hdr[1]; bx_tr", False),
    # ---- version 2 (rapport 18) ----
    ("Z01", "perspective : la table des inverses est prise au debut de l'intervalle (2 048 au lieu de 2 049)", "carte", "im1gfx_tri", None,
     '\\(\\s*2049\\s*\\+\\s*2\\s*\\*\\s*pti\\s*\\)', '(2048 + 2 * pti)', False),
    ("Z02", "perspective : u n'est pas multiplie par z au bon rang (decalage de 15 bits)", "carte", "im1gfx_tri", None,
     'wp\\s*\\?\\s*pa\\s*\\[\\s*31\\s*:\\s*16\\s*\\]', 'wp ? pa[30:15]', False),
    ("Z03", "perspective : z = 0 n'est pas remplace par 1", "carte", "im1gfx_tri", None,
     "\\(\\s*z16\\s*=\\s*=\\s*16'd0\\s*\\)\\s*\\?\\s*32'h0001_0000\\s*:", '', False),
    ("Z04", 'etiquette de Z : les 2 bits de poids fort de z sont perdus au lieu des 2 bits de poids faible', "carte", "im1gfx_tri", None,
     '\\{\\s*tagv\\s*,\\s*z16\\s*\\[\\s*15\\s*:\\s*2\\s*\\]\\s*\\}', '{tagv, z16[13:0]}', False),
    ("Z05", 'filtrage : decalage de -128 au lieu de -96', "carte", "im1gfx_tri", None,
     "9'd416", "9'd384", False),
    ("Z06", 'filtrage : damier sans la parite de la ligne', "carte", "im1gfx_tri", None,
     'kd\\s*\\[\\s*7\\s*\\]\\s*\\[\\s*0\\s*\\]\\s*\\^\\s*kd\\s*\\[\\s*7\\s*\\]\\s*\\[\\s*2\\s*\\]\\s*,\\s*kd\\s*\\[\\s*7\\s*\\]\\s*\\[\\s*2\\s*\\]', 'kd[7][0], kd[7][2]', False),
    ("Z07", 'melange : 25 pour cent et 75 pour cent inverses', "carte", "im1gfx_tri", None,
     'm\\s*\\[\\s*0\\s*\\]\\s*\\?\\s*d\\s*:\\s*s', 'm[0] ? s : d', False),
    ("Z08", "melange additif : le vert n'est pas sature", "carte", "im1gfx_tri", None,
     '\\{\\s*6\\s*\\{\\s*g\\s*\\[\\s*6\\s*\\]\\s*\\}\\s*\\}', "6'd0", False),
    ("Z09", 'SET_TEX : LOAD_TEX range toujours au bloc 0', "carte", "im1gfx_texmem", None,
     "base\\s*=\\s*\\{\\s*sl\\s*,\\s*8'd0\\s*\\}", "base = 12'd0", False),
    ("Z10", 'SET_TEX : une texture de largeur 64 est toujours lue au bloc 0', "carte", "im1gfx_tri", None,
     "default\\s*:\\s*ti8\\s*<\\s*=\\s*\\{\\s*tx_sl\\s*,\\s*9'd0\\s*\\}\\s*\\|", 'default: ti8 <= ', False),
    ("Z11", "CALL : le bit 0 de l'adresse de la liste est ignore", "carte", "im1gfx_moteur", None,
     "lra\\s*<\\s*=\\s*\\{\\s*8'd0\\s*,\\s*la_l\\s*\\[\\s*0\\s*\\]\\s*\\}", "lra <= 9'd0", False),
    ("Z12", 'CALL : une liste a une adresse impaire lit 512 mots par bloc au lieu de 511', "carte", "im1gfx_moteur", None,
     "10'd512\\s*\\-\\s*\\{\\s*9'd0\\s*,\\s*la_l\\s*\\[\\s*0\\s*\\]\\s*\\}", "10'd512", False),
    ("Z13", 'CALL : un CALL dans une liste est execute', "carte", "im1gfx_moteur", 'S_CA\\]\\)\\s*begin',
     'if\\s*\\(\\s*\\~\\s*lst\\s*\\)\\s*begin', "if (1'b1) begin", False),
    ("Z14", "CALL : le bloc suivant d'une liste est lu 512 mots plus loin, meme si le precedent en avait 511", "carte", "im1gfx_moteur", None,
     r"la_l\s*\+\s*\{12'd0,\s*l_n\}", "la_l + 22'd512", False),
    ("Z15", 'GLYPH : un caractere coupe par le bord est dessine', "carte", "im1gfx_moteur", None,
     "\\(\\s*mono\\s*\\&\\s*\\&\\s*\\(\\s*fn\\s*\\[\\s*3\\s*:\\s*0\\s*\\]\\s*!\\s*=\\s*4'd8\\s*\\|\\s*\\|\\s*\\~\\s*frows\\s*\\[\\s*4\\s*\\]\\s*\\)\\s*\\)", "1'b0", False),
    ("Z16", 'GLYPH : le fond transparent est ecrit (moitie basse du mot)', "carte", "im1gfx_moteur", None,
     '\\(\\s*mono\\s*\\&\\s*gtr\\s*\\&\\s*\\~\\s*gsh\\s*\\[\\s*9\\s*\\]\\s*\\)', "1'b0", False),
    ("Z17", 'GLYPH : x avance de 9', "carte", "im1gfx_moteur", None,
     "gx\\s*\\+\\s*16'd8", "gx + 16'd9", False),
    ("Z18", "GLYPH : les lignes du caractere sont decalees d'une ligne", "carte", "im1gfx_moteur", 'S_GL\\]\\)\\s*begin',
     "grow\\s*<\\s*=\\s*4'd0", "grow <= 4'd1", False),
    ("Z19", 'LINE horizontale tracee de droite a gauche : mauvais depart', "carte", "im1gfx_moteur", None,
     'if\\s*\\(\\s*\\~\\s*sxp\\s*\\)\\s*pr0\\s*<\\s*=\\s*pr2\\s*;', '', False),
    ("Z20", 'VERTEX_TEX : u et v echanges', "carte", "im1gfx_geo", None,
     "\\{\\s*vn\\s*,\\s*2'b10\\s*,\\s*cnt\\s*\\[\\s*0\\s*\\]\\s*\\}", "{vn, 2'b10, ~cnt[0]}", False),
    ("Z21", "triangles en parallele : les sommets sont ecrits alors qu'un triangle attend deja", "carte", "im1gfx_tri", None,
     'rdy\\s*=\\s*\\~\\s*gp\\s*\\&', 'rdy = ', False),
    ("Z22", "triangles en parallele : SET_STATE n'attend pas la fin du dessin", "carte", "im1gfx_moteur", None,
     'is_tri\\s*\\?\\s*tri_rdy\\s*:\\s*\\~\\s*tri_busy', 'tri_rdy', False),
    ("Z23", "tampons de travee : le parcours n'attend pas un tampon libre", "carte", "im1gfx_tri", None,
     r"\(n_att_n\s*!=\s*2'd2\)", "1'b1", True),
    ("Z24", 'tampons de travee : la travee part avant que ses derniers pixels soient ranges', "carte", "im1gfx_tri", None,
     "n_pre\\s*\\+\\s*\\{\\s*1'b0\\s*,\\s*kt\\s*\\[\\s*NK\\s*\\]\\s*\\}", "n_pre + {1'b0, kt[2]}", False),
    ("Z25", 'diviseur : la correction du chiffre est oubliee', "carte", "im1gfx_rdiv", None,
     'c\\s*=\\s*\\~\\s*dm\\s*\\[\\s*34\\s*\\]', "c = 1'b0", False),
    ("Z26", "parcours : une arete dont on sort est confondue avec une arete ou l'on entre", "carte", "im1gfx_tri", None,
     'bm\\s*<\\s*=\\s*fm\\s*;\\s*fm\\s*<\\s*=\\s*bm\\s*;', '', False),
]

# famille d'un mutant → bancs lancés par défaut (option -b : ces bancs-là pour tous les mutants choisis)
BENCHES_VIDEO = ["tb_gmire", "tb_gmire720", "tb_gtexte", "tb_gtexte720"]
BENCHES_SDRAM = ["tb_gsdram", "tb_gsdram54"]                           # étape 3 : S01-S19
BENCHES_MODELE = ["tb_gmodel"]                                         # étape 3 : S20-S22 (modèle de puce)
BENCHES_HERITE = ["tb_gherabs", "tb_gherstat", "tb_gher720b", "tb_gher720a", "tb_gher480a", "tb_gher480b"]   # étape 8 : H01-H31 (du plus court au plus long)
# étape 8 : les bancs d'image durent 5 à 10 min : chaque mutant n'essaie que le banc le plus court qui le voit (puis, s'il passe, le suivant)
HER_LISTE = {"H01": ["tb_gher720a", "tb_gher480a"], "H02": ["tb_gher720b", "tb_gher480b"], "H03": ["tb_gher720a", "tb_gher480a"],
             "H04": ["tb_gher720a", "tb_gher480a"], "H05": ["tb_gher720a", "tb_gher480a"], "H06": ["tb_gher720b", "tb_gher480b"],
             "H07": ["tb_gher720b", "tb_gher480b"], "H08": ["tb_gher480a"], "H09": ["tb_gher720a"], "H10": ["tb_gher720b"],
             "H11": ["tb_gher720a", "tb_gher480a"], "H12": ["tb_gher720b", "tb_gher480b"], "H13": ["tb_gherstat", "tb_gher480b"],
             "H14": ["tb_gherstat"], "H15": ["tb_gherstat", "tb_gher480b"], "H16": ["tb_gher720a", "tb_gher480a"],
             "H17": ["tb_gherstat", "tb_gher720b"], "H18": ["tb_gherstat", "tb_gher720b"], "H19": ["tb_gherstat", "tb_gher720b"],
             "H20": ["tb_gherstat", "tb_gher720b"], "H21": ["tb_gherstat", "tb_gher720b"], "H22": ["tb_gherstat", "tb_gher720a"],
             "H23": ["tb_gherstat", "tb_gher720b"], "H24": ["tb_gherstat"], "H25": ["tb_gherstat", "tb_gher720b"],
             "H26": ["tb_gherstat", "tb_gher720b"], "H27": ["tb_gherstat"], "H28": ["tb_gherstat"],
             "H29": ["tb_gherabs", "tb_gherstat"], "H30": ["tb_gherstat"], "H31": ["tb_gher480b"]}
BENCHES_CV0 = CV0_BENCHES                                              # étape 11 : C01-C09
CV0_LISTE = {"C01": ["tb_cpuvid0_card"], "C02": ["tb_cpuvid0_card"], "C03": ["tb_cpuvid0_card"], "C04": ["tb_cpuvid0_mon"],
             "C05": ["tb_cpuvid0_prog"], "C06": ["tb_cpuvid0_prog", "tb_cpuvid0_mon"], "C07": ["tb_cpuvid0_mon"], "C08": ["tb_cpuvid0_mon"],
             "C09": ["tb_cpuvid0_prog", "tb_cpuvid0_mon"]}
BENCHES_IMAGE = ["tb_gdbuf", "tb_gimg", "tb_gimg480", "tb_gimg720"]    # étape 4 : I01-I15 (du plus court au plus long : voir -k)
BENCHES_MOTEUR = ["tb_g2dfifo", "tb_g2dswap", "tb_g2d", "tb_g2d720", "tb_g2d54"]   # étape 5 : D01-D25 (du plus court au plus long)
BENCHES_TRI = ["tb_gtri_rej", "tb_gtri_z", "tb_gtri_maille", "tb_gtri", "tb_gtri720"]   # étape 6 : T01-Tnn (tb_gtri54 : -b)
BENCHES_TEX = ["tb_gtex_bayer", "tb_gtex_ale", "tb_gtex", "tb_gtex720"]   # étape 9 : X01-Xnn (du plus court au plus long ; XLISTE : ordre propre à certains mutants)
XLISTE = {}                                                            # X01-Xnn : bancs essayés (dans cet ordre) quand ce n'est pas BENCHES_TEX
BENCHES_TRANSP = ["tb_gtransp_ale", "tb_gtransp_blit", "tb_gtransp_tri", "tb_gtransp720"]   # étape 9e : Y01-Ynn (du plus court au plus long)
# Y01-Ynn : ordre propre à un mutant (avec -k, le premier banc qui tue est crédité). tb_gtransp_ale, qui mêle tout, les tue TOUS (mesuré : 33 sur 33) ;
# pour que chaque banc ait aussi son crédit, les mutants des triangles essaient d'abord tb_gtransp_tri, ceux du BLIT d'abord tb_gtransp_blit, et deux
# mutants (Y05 : triangles opaques moyennés, Y22 : bx_dst collant) d'abord tb_gtransp720 et 4 (Y04, Y13, Y20, Y27) d'abord tb_gtransp_ale (qui les voit tous les deux : lancer -b tb_gtransp720 Y05 Y22).
YLISTE = {}
for _n in range(1, 17):
    YLISTE["Y%02d" % _n] = ["tb_gtransp_tri", "tb_gtransp_ale", "tb_gtransp_blit", "tb_gtransp720"]
for _n in range(17, 34):
    YLISTE["Y%02d" % _n] = ["tb_gtransp_blit", "tb_gtransp_ale", "tb_gtransp_tri", "tb_gtransp720"]
for _n in ("Y04", "Y13", "Y20", "Y27"):                                 # quelques mutants d'abord sur tb_gtransp_ale (le plus court des quatre bancs)
    YLISTE[_n] = ["tb_gtransp_ale", "tb_gtransp_tri", "tb_gtransp_blit", "tb_gtransp720"]
YLISTE["Y05"] = ["tb_gtransp720", "tb_gtransp_tri", "tb_gtransp_ale", "tb_gtransp_blit"]
YLISTE["Y22"] = ["tb_gtransp720", "tb_gtransp_blit", "tb_gtransp_ale", "tb_gtransp_tri"]
BENCHES_GEO = ["tb_ggeo54", "tb_ggeo_ale", "tb_ggeo", "tb_ggeo_rst"]   # étape 7 : G01-Gnn (avec -k, l'ordre répartit les mutants tués en premier : tb_ggeo54 = un choix des autres à 54 MHz)


BENCHES_V2 = ["tb_gv2", "tb_gv2_ale"]                          # rapport 18 : Z01-Znn


def famille(name):
    if name.startswith("Z"):
        return BENCHES_V2
    if name.startswith("Y"):
        return YLISTE.get(name, BENCHES_TRANSP)
    if name.startswith("X"):
        return XLISTE.get(name, BENCHES_TEX)
    if name.startswith("C"):
        return CV0_LISTE.get(name, BENCHES_CV0)
    if name.startswith("G"):
        return BENCHES_GEO
    if name.startswith("H"):
        return HER_LISTE.get(name, BENCHES_HERITE)
    if name.startswith("V"):
        return BENCHES_VIDEO
    if name.startswith("I"):
        return BENCHES_IMAGE
    if name == "D09":                                                  # étape 7 : le banc 2D n'envoie plus de 0x14 ; ce sont les bancs de la géométrie qui l'envoient
        return BENCHES_GEO
    if name == "D10":                                                  # étape 6 : TRI_2D est dessiné, plus sauté ; seuls ses bancs l'envoient
        return BENCHES_TRI
    if name.startswith("D"):
        return BENCHES_MOTEUR
    if name.startswith("T"):
        return BENCHES_TRI
    if name.startswith("S"):
        return BENCHES_MODELE if int(name[1:]) >= 20 else BENCHES_SDRAM
    return BENCHES


def mask_comments(t):
    """Même longueur que t, commentaires (// et /* */) remplacés par des espaces : les positions restent valables."""
    out = list(t)
    i, n = 0, len(t)
    while i < n:
        if t.startswith("//", i):
            j = t.find("\n", i)
            j = n if j < 0 else j
            for k in range(i, j):
                out[k] = " "
            i = j
        elif t.startswith("/*", i):
            j = t.find("*/", i + 2)
            j = n if j < 0 else j + 2
            for k in range(i, j):
                if out[k] != "\n":
                    out[k] = " "
            i = j
        elif t[i] == '"':                                             # chaîne : on la saute (elle peut contenir //)
            j = t.find('"', i + 1)
            i = n if j < 0 else j + 1
        else:
            i += 1
    return "".join(out)


def apply(src, module, anchor, pat, repl, every):
    """Rend (texte muté, None) ou (None, raison)."""
    m = mask_comments(src)
    lo, hi = 0, len(src)
    if module:
        mm = re.search(r"\bmodule\s+%s\b" % re.escape(module), m)
        if not mm:
            return None, "module %s introuvable" % module
        lo = mm.start()
        me = re.search(r"\bendmodule\b", m[lo:])
        hi = lo + me.end() if me else len(src)
    if anchor:
        ma = re.compile(anchor).search(m, lo, hi)
        if not ma:
            return None, "ancre /%s/ introuvable" % anchor
        lo = ma.end()
    rx = re.compile(pat)
    hits = list(rx.finditer(m, lo, hi))
    if not hits:
        return None, "motif /%s/ introuvable" % pat
    if not every:
        hits = hits[:1]
    res, last = [], 0
    for h in hits:                                                     # remplacement sur le texte d'origine, mêmes positions
        res.append(src[last:h.start()])
        res.append(rx.sub(repl, src[h.start():h.end()], count=1))
        last = h.end()
    res.append(src[last:])
    new = "".join(res)
    if new == src:
        return None, "remplacement sans effet (la regle n'est pas ecrite ainsi dans le code)"
    return new, None


def modules_of(text):
    return set(re.findall(r"\bmodule\s+(\w+)", mask_comments(text)))


def bench_cmd(bench, cpu, gfx, extra, exe):
    tbf = TB_FILE.get(bench, "tb_glink.v")
    files = (list(tbf) if isinstance(tbf, tuple) else [tbf]) + [cpu]
    if bench in SYS:
        files += ES_FILES + [gfx] + extra + [PRIMS]
    else:
        files += [gfx] + extra
    if bench in CV0_BENCHES:                                           # étape 11 : deux cartes CPU (CPU_VIDEO = 1 et 0) + puces SDRAM (+ carte graphique pour _card)
        return ["iverilog", "-g2005", "-DIM1_SIM", "-s", bench, "-o", exe, "sdram/sdram_model.v"] + files
    if bench in HER_TAG:                                               # étape 8 : CPU réel + sa puce SDRAM (sdram/sdram_model.v) + carte
        return ["iverilog", "-g2005", "-DIM1_SIM", '-DGHER_PROG="build/gher/prog_%s.hex"' % HER_TAG[bench], "-s", bench, "-o", exe,
                "sdram/sdram_model.v"] + files
    return ["iverilog", "-g2005", "-DIM1_SIM", '-DGLINK_PROG="%s"' % PROG_HEX, "-s", bench, "-o", exe] + files


def run_bench(tag, bench, cpu, gfx, extra):
    """Rend (état, première ligne utile) : état = 'OK', 'ECHEC', 'COMPIL' (ne compile pas) ou 'TEMPS'."""
    d = os.path.join(OUT, tag)
    os.makedirs(d, exist_ok=True)
    exe = os.path.join(d, bench)
    r = subprocess.run(bench_cmd(bench, cpu, gfx, extra, exe), cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0:
        err = [l for l in r.stderr.splitlines() if "error" in l.lower() or "erreur" in l.lower()]
        return "COMPIL", (err[0] if err else r.stderr.strip()[:150])
    try:
        out = subprocess.run(["vvp", "-n", exe], cwd=ROOT, capture_output=True, text=True, timeout=RUN_TIMEOUT).stdout
    except subprocess.TimeoutExpired:
        return "TEMPS", "simulation trop longue (> %d s)" % RUN_TIMEOUT
    open(os.path.join(d, bench + ".log"), "w", encoding="utf-8").write(out)
    lines = out.splitlines()
    fin = [l for l in lines if l.startswith("OK") or l.startswith("ECHEC")]
    if fin and fin[-1].startswith("OK") and not any(l.startswith("ECHEC") for l in fin):
        return "OK", fin[-1]
    first = next((l.strip() for l in lines if "ERREUR" in l), fin[-1] if fin else "(aucune ligne OK/ECHEC)")
    return "ECHEC", first


def main():
    args = sys.argv[1:]
    jobs, only_b, files, wanted, stop_kill = os.cpu_count() or 4, None, [], set(), False
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-j":
            jobs = int(args[i + 1]); i += 2; continue
        if a == "-k":
            stop_kill = True; i += 1; continue
        if a == "-b":
            only_b = args[i + 1].split(","); i += 2; continue
        if re.fullmatch(r"[MVSIDTGHXYC]\d+", a):
            wanted.add(a)
        else:
            files.append(a)
        i += 1
    sel = [m for m in MUTANTS if not wanted or m[0] in wanted]
    def mb(name):                                                      # bancs lancés pour ce mutant
        return list(only_b) if only_b else famille(name)
    if only_b:
        benches = list(only_b)
    else:
        benches = [b for b in BENCHES + BENCHES_VIDEO + BENCHES_SDRAM + BENCHES_MODELE + BENCHES_IMAGE + BENCHES_MOTEUR + BENCHES_TRI + BENCHES_GEO + BENCHES_TEX + BENCHES_TRANSP + BENCHES_V2 + BENCHES_HERITE + BENCHES_CV0 if any(b in mb(m[0]) for m in sel)]
    role, others = {}, []
    for f in files:
        p = f if os.path.isabs(f) else os.path.join(ROOT, f)
        t = open(p, encoding="utf-8").read()
        known = False
        if re.search(r"\bmodule\s+im1gfx_core\b", t):
            role["carte"] = (p, t); known = True
        if re.search(r"\bmodule\s+im1r_gbridge\b", t):
            role["cpu"] = (p, t); known = True
        if not known:
            others.append((p, t))
    if "carte" not in role or "cpu" not in role:
        print("usage : python3 gfx/mutants.py <fichier de la carte (im1gfx_core)> <fichier du CPU (im1r_gbridge, im1r_top)> [autres fichiers] [M01 …] [-j N] [-b bancs]")
        print("ECHEC gfx/mutants.py : fichier de la carte ou du CPU manquant")
        sys.exit(2)
    os.makedirs(OUT, exist_ok=True)
    if any(b in SYS for b in benches):
        r = subprocess.run([sys.executable, os.path.join(ROOT, "outils", "im1asm.py"), PROG_ASM,
                            os.path.join(ROOT, PROG_HEX)], capture_output=True, text=True)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : assemblage de %s impossible : %s" % (PROG_ASM, r.stderr[:200]))
            sys.exit(2)
    gfx0, cpu0 = role["carte"][0], role["cpu"][0]
    if not others:                                                     # compagnons de la carte (étape 2 et suivantes)
        defined = modules_of(role["carte"][1]) | modules_of(role["cpu"][1])
        for c in COMPAGNONS:
            p = os.path.join(ROOT, c)
            if os.path.exists(p):
                t = open(p, encoding="utf-8").read()
                if not (modules_of(t) & defined):
                    others.append((p, t)); defined |= modules_of(t)
    extra0 = [p for (p, _) in others]
    if any(b.startswith("tb_gtexte") for b in benches):                # VRAM, registres et image attendue du texte
        r = subprocess.run([sys.executable, os.path.join(ROOT, "gfx", "verif", "modele_texte720.py")],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : gfx/verif/modele_texte720.py : " + (r.stdout + r.stderr)[-200:])
            sys.exit(2)
    if any(b.startswith("tb_g2d") for b in benches):                   # listes de commandes, zones, résultats attendus (tb_g2d.v)
        r = subprocess.run([sys.executable, os.path.join(ROOT, "gfx", "verif", "gen_2d.py")], capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : gfx/verif/gen_2d.py : " + (r.stdout + r.stderr)[-300:])
            sys.exit(2)
    if any(b.startswith("tb_gtri") for b in benches):                   # listes de commandes et mémoire attendue de l'étape 6
        r = subprocess.run([sys.executable, os.path.join(ROOT, "gfx", "verif", "gen_tri.py")],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : gfx/verif/gen_tri.py : " + (r.stdout + r.stderr)[-200:])
            sys.exit(2)
    if any(b.startswith("tb_ggeo") for b in benches):                   # listes de commandes et mémoire attendue de l'étape 7
        r = subprocess.run([sys.executable, os.path.join(ROOT, "gfx", "verif", "gen_geo.py")],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : gfx/verif/gen_geo.py : " + (r.stdout + r.stderr)[-300:])
            sys.exit(2)
    if any(b.startswith("tb_gtex") for b in benches):                  # listes de commandes, textures et mémoire attendue de l'étape 9
        r = subprocess.run([sys.executable, os.path.join(ROOT, "gfx", "verif", "gen_tex.py")], capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : gfx/verif/gen_tex.py : " + (r.stdout + r.stderr)[-300:])
            sys.exit(2)
    if any(b in CV0_BENCHES for b in benches):                         # programme du banc tb_cpuvid0_prog (étape 11)
        os.makedirs(os.path.join(ROOT, "build"), exist_ok=True)
        r = subprocess.run([sys.executable, os.path.join(ROOT, "outils", "im1asm.py"), os.path.join(ROOT, "gfx", "verif", "cv0_prog.asm"),
                            os.path.join(ROOT, CV0_HEX)], capture_output=True, text=True)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : assemblage de gfx/verif/cv0_prog.asm impossible : " + r.stderr[:200])
            sys.exit(2)
    if any(b.startswith("tb_gtransp") for b in benches):               # listes de commandes, surfaces et mémoire attendue de l'étape 9e
        r = subprocess.run([sys.executable, os.path.join(ROOT, "gfx", "verif", "gen_transp.py")], capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : gfx/verif/gen_transp.py : " + (r.stdout + r.stderr)[-300:])
            sys.exit(2)
    if any(b.startswith("tb_gv2") for b in benches):                   # version 2 (rapport 18)
        r = subprocess.run([sys.executable, os.path.join(ROOT, "gfx", "verif", "gen_v2.py")], capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : gfx/verif/gen_v2.py : " + (r.stdout + r.stderr)[-300:])
            sys.exit(2)
    if any(b in HER_TAG for b in benches):                             # programmes du CPU et images attendues des bancs de l'étape 8
        r = subprocess.run([sys.executable, os.path.join(ROOT, "gfx", "verif", "gen_her.py")], capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print("ECHEC gfx/mutants.py : gfx/verif/gen_her.py : " + (r.stdout + r.stderr)[-200:])
            sys.exit(2)
    print("carte : %s ; CPU : %s ; autres : %s ; bancs : %s" % (os.path.relpath(gfx0, ROOT), os.path.relpath(cpu0, ROOT),
          " ".join(os.path.relpath(p, ROOT) for p in extra0) or "-", " ".join(benches)), flush=True)

    # ---- copies mutées ----
    muts, napp = [], {}
    for (name, desc, rl, module, anchor, pat, repl, every) in MUTANTS:
        if wanted and name not in wanted:
            continue
        path, src = role[rl]
        if module and not re.search(r"\bmodule\s+%s\b" % re.escape(module), mask_comments(src)):   # module dans un autre fichier ?
            for (p, t) in [role["carte"], role["cpu"]] + others:
                if re.search(r"\bmodule\s+%s\b" % re.escape(module), mask_comments(t)):
                    path, src = p, t
                    break
        new, why = apply(src, module, anchor, pat, repl, every)
        if new is None:
            napp[name] = why
            continue
        d = os.path.join(OUT, name)
        os.makedirs(d, exist_ok=True)
        mp = os.path.join(d, os.path.basename(path))
        open(mp, "w", encoding="utf-8").write(new)
        muts.append((name, desc, mp if path == cpu0 else cpu0, mp if path == gfx0 else gfx0,
                     [mp if p == path else p for p in extra0]))

    # ---- simulations (l'original d'abord, dans le même lot) ----
    tasks = [("ORIG", b, cpu0, gfx0, extra0) for b in benches] + [(n, b, c, g, x) for (n, _, c, g, x) in muts for b in mb(n)]
    killed = set()
    def work(t):                                                       # -k : plus de simulation pour un mutant déjà tué
        if stop_kill and t[0] != "ORIG" and t[0] in killed:
            return "SAUT", "(non essaye : deja tue)"
        r = run_bench(*t)
        if t[0] != "ORIG" and r[0] in ("ECHEC", "TEMPS"):
            killed.add(t[0])
        return r
    if stop_kill:
        # -k : un mutant = UNE unité de travail, ses bancs lancés l'un après l'autre (du plus court au plus long) et arrêtés au premier
        # banc qui le tue ; les unités (ORIG, un banc chacune ; un mutant) tournent en parallèle. Sans cela, les bancs d'un même mutant
        # démarreraient ensemble et les plus longs seraient lancés pour rien.
        units = [[t] for t in tasks if t[0] == "ORIG"]
        for (n, _, c, g, x) in muts:
            units.append([(n, b, c, g, x) for b in mb(n)])
        def work_unit(unit):
            out, dead = [], False
            for t in unit:
                if dead:
                    out.append(((t[0], t[1]), ("SAUT", "(non essaye : deja tue)")))
                    continue
                r = run_bench(*t)
                out.append(((t[0], t[1]), r))
                if t[0] != "ORIG" and r[0] in ("ECHEC", "TEMPS"):
                    dead = True
            return out
        with ThreadPoolExecutor(max_workers=jobs) as ex:
            res = {k: v for lst in ex.map(work_unit, units) for (k, v) in lst}
    else:
        with ThreadPoolExecutor(max_workers=jobs) as ex:
            res = dict(zip([(t[0], t[1]) for t in tasks], ex.map(work, tasks)))

    base_bad = [b for b in benches if res[("ORIG", b)][0] != "OK"]
    print("original : " + ", ".join("%s %s" % (b, res[("ORIG", b)][0]) for b in benches))
    for b in base_bad:
        print("  %s : %s" % (b, res[("ORIG", b)][1][:140]))
    good = [b for b in benches if b not in base_bad]                  # seuls les bancs que l'original passe comptent
    kills = {b: 0 for b in benches}
    alive, broken = [], []
    for (name, desc, _, _, _) in sorted(muts):
        st = {b: res[(name, b)] for b in mb(name)}
        if any(s[0] == "COMPIL" for s in st.values()):
            broken.append(name)
            first = next(s[1] for s in st.values() if s[0] == "COMPIL")
            print("%s NE COMPILE PAS  %-66s %s" % (name, desc, first[:80]))
            continue
        killers = [b for b in good if b in st and st[b][0] not in ("OK", "SAUT")]
        for b in killers:
            kills[b] += 1
        if killers:
            why = st[killers[0]][1]
            print("%s tue par %-44s %-66s %s" % (name, ",".join(killers), desc, why[:90]), flush=True)
        else:
            alive.append(name)
            print("%s PASSE (aucun banc)                                   %s" % (name, desc), flush=True)
    for n, why in napp.items():
        desc = next(m[1] for m in MUTANTS if m[0] == n)
        print("%s NON APPLIQUE  %-66s %s" % (n, desc, why))
    for b in benches:
        print("banc %-20s : %2d mutant(s) tue(s)%s" % (b, kills[b], "   (l'original echoue : non compte)" if b in base_bad else ""))
    nobody = [b for b in good if kills[b] == 0]
    if not base_bad and not alive and not broken and not napp and not nobody and muts:
        print("OK gfx/mutants.py : %d mutants, tous tues ; chaque banc en tue au moins un" % len(muts))
        sys.exit(0)
    parts = []
    if base_bad:
        parts.append("original en echec : " + " ".join(base_bad))
    if alive:
        parts.append("mutants non tues : " + " ".join(alive))
    if napp:
        parts.append("non appliques : " + " ".join(napp))
    if broken:
        parts.append("ne compilent pas : " + " ".join(broken))
    if nobody:
        parts.append("bancs sans mutant tue : " + " ".join(nobody))
    print("ECHEC gfx/mutants.py : " + " ; ".join(parts))
    sys.exit(1)


if __name__ == "__main__":
    main()
