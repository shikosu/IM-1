#!/usr/bin/env python3
# mutants.py : fautes injectées EXPRÈS dans une copie du contrôleur, pour vérifier que le banc les détecte.
# Chaque « mutant » remplace UN morceau de sdram_ctrl.v. Le banc (avec le modèle de la puce) doit répondre
# ECHEC ; si un mutant passe (OK), le banc est trop faible. Le fichier d'origine n'est jamais modifié.
#
#   python3 mutants.py            lance tous les mutants
#   python3 mutants.py M4 M9      lance ceux-là seulement
#
# Les mutants tournent avec le modèle d'avant le 22/12/2026 (-DTB_MODELE_ANCIEN : FICHE = 0, TENUE = 0), le plus
# strict sur l'instant d'échantillonnage. Le modèle corrigé (défaut) sort la donnée un cycle plus tôt, comme la
# puce (fiche) et comme la carte (rd_extra = 0, 1 et 2 marchent) : prendre la donnée un cycle trop tôt (M09) y
# rend encore la bonne valeur, ce n'est donc pas une faute visible avec lui.
import os, subprocess, sys, re

HERE = os.path.dirname(os.path.abspath(__file__))
BUILD = os.path.join(HERE, "build")
os.makedirs(BUILD, exist_ok=True)
SRC = open(os.path.join(HERE, "sdram_ctrl.v"), encoding="utf-8").read()

# (nom, description, ancien texte, nouveau texte, fréquence Hz, CL, horloge inversée, mode : "q" rapide ou "f" complet)
MUTANTS = [
    ("M01", "pas de rafraichissement du tout",
     "wire ref_due = init_done && (ref_acc >= REF_CYC);", "wire ref_due = 1'b0;", 25200000, 2, 1, "f"),
    ("M02", "rafraichissement 2 fois trop rare",
     "parameter integer REF_PS       = 14_000_000,", "parameter integer REF_PS       = 28_000_000,", 25200000, 2, 1, "f"),
    ("M03", "MODE REGISTER SET jamais envoye",
     "put_cmd(CMD_MRS); sd_addr <= MODE_REG;", "put_cmd(CMD_NOP); sd_addr <= MODE_REG;", 25200000, 2, 1, "q"),
    ("M04", "tRCD trop court (50 MHz)",
     "localparam integer T_RCD  = (T_RCD0 < 1) ? 1 : T_RCD0;", "localparam integer T_RCD  = 1;", 50000000, 2, 1, "q"),
    ("M05", "tRP trop court (50 MHz)",
     "localparam integer T_RP   = (TRP_PS  + PERIOD_PS - 1) / PERIOD_PS;", "localparam integer T_RP   = 1;", 50000000, 2, 1, "q"),
    ("M06", "recuperation d'ecriture tWR = 0",
     "parameter integer TWR_CLK      = 2,", "parameter integer TWR_CLK      = 0,", 25200000, 2, 1, "q"),
    ("M07", "moities DQM inversees a l'ecriture",
     "sd_dqm   <= p_addr[0] ? 4'b0011 : 4'b1100;", "sd_dqm   <= p_addr[0] ? 4'b1100 : 4'b0011;", 25200000, 2, 1, "q"),
    ("M08", "bits de banque inverses",
     "wire [1:0] bank = p_addr[10:9];", "wire [1:0] bank = {p_addr[9], p_addr[10]};", 25200000, 2, 1, "q"),
    ("M09", "donnee echantillonnee 1 cycle trop tot",
     "if (!p_we && cnt == T_RCD + RD_S + rd_extra)", "if (!p_we && cnt == T_RCD + RD_S + rd_extra - 1)", 25200000, 2, 1, "q"),
    ("M10", "donnee echantillonnee 1 cycle trop tard",
     "if (!p_we && cnt == T_RCD + RD_S + rd_extra)", "if (!p_we && cnt == T_RCD + RD_S + rd_extra + 1)", 25200000, 2, 1, "q"),
    ("M11", "REFRESH suivi trop vite d'une commande (tRC)",
     "go_after(S_IDLE, T_RC);\n                    end else if (pending)", "go_after(S_IDLE, 1);\n                    end else if (pending)", 25200000, 2, 1, "q"),
    ("M12", "attente de mise en route trop courte (100 us)",
     "parameter integer INIT_US      = 250,", "parameter integer INIT_US      = 100,", 25200000, 2, 1, "q"),
    ("M13", "PRECHARGE ALL jamais envoye",
     "put_cmd(CMD_PRE); sd_addr <= 11'h400; sd_dqm <= 4'hF;", "put_cmd(CMD_NOP); sd_addr <= 11'h400; sd_dqm <= 4'hF;", 25200000, 2, 1, "q"),
    ("M14", "ecriture sans masque DQM",
     "sd_dqm   <= p_addr[0] ? 4'b0011 : 4'b1100;", "sd_dqm   <= 4'b0000;", 25200000, 2, 1, "q"),
    ("M15", "donnee ecrite sur une seule moitie du bus",
     "sd_dq_o  <= {p_wdata, p_wdata};", "sd_dq_o  <= {16'h0000, p_wdata};", 25200000, 2, 1, "q"),
    ("M16", "requete perdue pendant l'initialisation",
     "if (req && !busy) begin", "if (req && !busy && init_done) begin", 25200000, 2, 1, "q"),
    # M17 (le rafraichissement pourrait etre affame par un flot de requetes) n'existe pas : mutant EQUIVALENT.
    # Le protocole (busy = 1 jusqu'a la fin, req ignoree pendant busy) garantit au moins un front de repos entre
    # deux acces ; le rafraichissement y passe toujours devant (priorite). Le test T5 le verifie sous charge.
    ("M18", "DQM = 1 pendant la lecture (donnee masquee)",
     "put_cmd(CMD_READ);\n                            sd_dqm <= 4'h0;", "put_cmd(CMD_READ);\n                            sd_dqm <= 4'hF;", 25200000, 2, 1, "q"),
    ("M19", "ligne sans le bit de poids faible (A0 perdu)",
     "sd_addr <= p_addr[21:11]; sd_ba <= bank;", "sd_addr <= {p_addr[21:12], 1'b0}; sd_ba <= bank;", 25200000, 2, 1, "q"),
    ("M20", "colonne decalee d'un bit",
     "sd_addr <= {3'b100, p_addr[8:1]}; sd_ba <= bank;", "sd_addr <= {3'b100, p_addr[7:0]}; sd_ba <= bank;", 25200000, 2, 1, "q"),
    ("M21", "pas d'auto-precharge (A10 = 0)",
     "sd_addr <= {3'b100, p_addr[8:1]}; sd_ba <= bank;", "sd_addr <= {3'b000, p_addr[8:1]}; sd_ba <= bank;", 25200000, 2, 1, "q"),
    ("M22", "mode CL = 3 programme alors que le controleur lit en CL = 2",
     "localparam [10:0] MODE_REG = (CAS_LAT == 3) ? 11'h030 : 11'h020;", "localparam [10:0] MODE_REG = 11'h030;", 25200000, 2, 1, "q"),
]


def run(m, only_full_sim=False):
    name, desc, old, new, freq, cl, inv, mode = m
    if SRC.count(old) != 1:
        return name, "ERREUR du script : le motif a remplacer apparait %d fois" % SRC.count(old), False
    mut = SRC.replace(old, new)
    mv = os.path.join(BUILD, "mut_%s.v" % name)
    open(mv, "w", encoding="utf-8").write(mut)
    exe = os.path.join(BUILD, "mut_%s" % name)
    defs = ["-DTB_CLK_HZ=%d" % freq, "-DTB_CL=%d" % cl, "-DTB_SDCLK_INV=%d" % inv, "-DTB_MODELE_ANCIEN"]
    if mode == "q":
        defs.append("-DTB_QUICK=1")
    cmd = ["iverilog", "-g2005", "-s", "tb_sdram_ref", "-o", exe] + defs + [
        os.path.join(HERE, "sdram_model.v"), mv, os.path.join(HERE, "tb_sdram_ref.v")]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        return name, "compilation impossible : " + r.stderr[:200], False
    try:
        out = subprocess.run(["vvp", "-n", exe], capture_output=True, text=True, timeout=900).stdout
    except subprocess.TimeoutExpired:
        return name, "temps depasse", False
    lines = [l for l in out.splitlines() if l.startswith("ECHEC") or l.startswith("MODELE ERR") or l.startswith("OK")]
    detected = any(l.startswith("ECHEC") or l.startswith("MODELE ERR") for l in lines) and not any(l.startswith("OK") for l in lines)
    first = next((l for l in lines if l.startswith("MODELE ERR") or l.startswith("ECHEC t=")), lines[0] if lines else "(aucune sortie)")
    return name, first[:110], detected


def main():
    wanted = set(sys.argv[1:])
    bad = 0
    for m in MUTANTS:
        if wanted and m[0] not in wanted:
            continue
        name, first, detected = run(m)
        print("%s %-9s %-58s -> %s" % (name, "detecte" if detected else "PASSE !!", m[1], first), flush=True)
        if not detected:
            bad += 1
    print("MUTANTS NON DETECTES : %d" % bad)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
