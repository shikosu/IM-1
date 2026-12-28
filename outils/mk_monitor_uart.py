#!/usr/bin/env python3
"""Fabrique monitor_uart.asm / monitor_uart.hex à partir de monitor_ref.asm.

Le moniteur « UART » est le moniteur de référence + une console série :
  - tout ce qui est écrit à l'écran (putc) est AUSSI envoyé sur l'UART (115200 8N1),
    en UTF-8 (Latin-1 converti), CR → CR LF, retour arrière → BS espace BS ;
  - getc accepte AUSSI les octets reçus sur l'UART (LF ignoré, DEL 127 → retour arrière).
On peut donc piloter le système depuis un terminal série du Mac, sans clavier USB
(et même sans écran). monitor_ref.asm reste la référence fidèle au rapport 06 :
ce script ne le modifie pas, il fabrique une variante à côté.
Usage : python3 outils/mk_monitor_uart.py   (depuis le dossier ref/)
"""
import subprocess, sys, re, os
sys.path.insert(0, 'outils')
import asmpp

src = open('monitor_ref.asm', encoding='utf-8').read()

def sub(old, new):
    global src
    assert src.count(old) == 1, f'ancre introuvable ou multiple : {old[:50]!r}'
    src = src.replace(old, new)

sub('IM-1 — MONITEUR DE RÉFÉRENCE v0.1 (rapport 06)',
    'IM-1 — MONITEUR DE RÉFÉRENCE v0.1 + CONSOLE UART (variante de bring-up)\n'
    ';  Fichier GÉNÉRÉ par outils/mk_monitor_uart.py : ne pas modifier à la main.')

sub('.equ KBD_STATUS,  0xF000      ; [0] événement en attente',
    '.equ KBD_STATUS,  0xF000      ; [0] événement en attente\n'
    '.equ UART_STATUS, 0xF040      ; [0] octet reçu, [1] émetteur libre ; +1 = UART_DATA')

# putc : copie sur l'UART avant tout le reste
sub('''putc:   PUSH R7
        PUSH R4
        PUSH R5
        LI   R2, VARS
''', '''putc:   PUSH R7
        PUSH R4
        PUSH R5
        ADDI R2, R0, 2
        CMP  R1, R2
        BNE  pu_n2
        ADDI R1, R0, 8          ; code 2 (curseur à gauche) : le terminal reçoit un simple BS
        CALL utx
        ADDI R1, R0, 2
        J    pu_ok
pu_n2:  CALL utx                ; copie du caractère sur l'UART (détruit R2-R5, garde R1)
        ADDI R2, R0, 13
        CMP  R1, R2
        BNE  pu_nc
        ADDI R1, R0, 10         ; CR : le terminal reçoit CR puis LF
        CALL utx
        ADDI R1, R0, 13
        J    pu_ok
pu_nc:  ADDI R2, R0, 8
        CMP  R1, R2
        BNE  pu_ok
        LLI  R1, 32             ; retour arrière : BS, espace, BS (efface sur le terminal)
        CALL utx
        ADDI R1, R0, 8
        CALL utx
pu_ok:  LI   R2, VARS
''')

# getc : clavier USB OU UART
sub('''gc_wt:  LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BEQ  gc_wt              ; rien dans la FIFO
        LW   R1, 1(R2)          ; KBD_DATA = {modificateurs, code} (retire l'événement)
''', '''gc_wt:  LW   R1, 0(R2)
        ADDI R3, R0, 1
        AND  R1, R1, R3
        BNE  gc_kb              ; une touche attend dans la FIFO clavier
        LI   R2, UART_STATUS
        LW   R1, 0(R2)
        AND  R1, R1, R3         ; bit 0 : un octet est arrivé sur l'UART
        BNE  gc_ur
        LI   R2, KBD_STATUS
        J    gc_wt
gc_ur:  LW   R1, 1(R2)          ; UART_DATA : lit l'octet et l'efface
        ADDI R2, R0, 10
        CMP  R1, R2
        BEQ  getc               ; LF ignoré (terminal qui envoie CR LF)
        LLI  R2, 127
        CMP  R1, R2
        BNE  gc_ue
        ADDI R1, R0, 8          ; DEL du terminal = retour arrière
gc_ue:  RET
gc_kb:  LW   R1, 1(R2)          ; KBD_DATA = {modificateurs, code} (retire l'événement)
''')

# readline : édition de ligne (curseur mobile, historique) — code dans outils/readline_fragment.asm
# (partie 1 à la place de l'ancien readline, partie 2 à la fin du moniteur, page 0x0F60)
rlf = open('outils/readline_fragment.asm', encoding='utf-8').read()
rl1, rl2 = rlf.split(';@@PART2@@\n')
i0 = src.index('readline:\n        PUSH R7')
i1 = src.index('; -----------------------------------------------------------------------------\n; vaddr')
src = src[:i0] + src[i1:]

# tables clavier compactées (2 caractères par mot) : elles finissent en 0x0EFF, le code gagne la place libérée
sys.path.insert(0, 'outils')
import gen_tables
j0 = src.index('; =============================================================================\n; Tables HID')
NBASE = 0x0F00 - 2 * (0x66 // 2)
if os.environ.get('IM1_SIZE'):
    NBASE = 0x1800          # mesure de la taille du code seul
tabs, SBASE = gen_tables.packed(NBASE)
src = src[:j0] + f'; Tables HID -> caractere (AZERTY, Latin-1), compactees : 2 caracteres par mot (code HID pair = octet haut)\n.org 0x{NBASE:04X}\n' + tabs + '\n' + rl2
sub('.equ TAB_N,       0x0E00', '; TAB_N, TAB_S : etiquettes des tables compactees (fin du moniteur)')
sub('.equ TAB_S,       0x0E80', '')
# getc : lecture d'un caractère dans une table compactée
sub('''        LLI  R2, 128
        CMP  R3, R2
        BGEU getc               ; code hors des tables''', '''        LLI  R2, 0x66
        CMP  R3, R2
        BGEU getc               ; code hors des tables''')
sub('''gc_lk:  ADD  R2, R2, R3
        LW   R1, 0(R2)
        TST  R1
        BEQ  getc               ; 0 = pas de caractère
        RET''', '''gc_lk:  LLI  R1, 1
        SRL  R1, R3, R1
        ADD  R2, R2, R1         ; mot contenant le caractère (2 par mot)
        LW   R1, 0(R2)
        ADDI R2, R0, 1
        AND  R2, R3, R2
        BNE  gc_lo              ; code HID impair : octet bas
        LLI  R2, 8
        SRL  R1, R1, R2         ; code HID pair : octet haut
        J    gc_ck
gc_lo:  LLI  R2, 0xFF
        AND  R1, R1, R2
gc_ck:  TST  R1
        BEQ  getc               ; 0 = pas de caractère
        RET''')

# putc : code 2 = curseur à gauche sans effacer (UART : BS)
sub('''pu_ok:  LI   R2, VARS
        LW   R3, 3(R2)          ; R3 = colonne
        LW   R4, 2(R2)          ; R4 = ligne
        ADDI R5, R0, 13
        CMP  R1, R5
        BEQ  pc_cr''', '''pu_ok:  LI   R2, VARS
        LW   R3, 3(R2)          ; R3 = colonne
        LW   R4, 2(R2)          ; R4 = ligne
        ADDI R5, R0, 13
        CMP  R1, R5
        BEQ  pc_cr
        ADDI R5, R0, 2
        CMP  R1, R5
        BEQ  pc_lf''')
sub('''pc_bs:  TST  R3''', '''pc_lf:  TST  R3              ; code 2 : une case à gauche, sans effacer
        BNE  pc_l1
        TST  R4
        BEQ  pc_store
        ADDI R4, R4, -1
        LLI  R3, 80
pc_l1:  ADDI R3, R3, -1
        J    pc_store
pc_bs:  TST  R3''')

# putsp : comme puts, mais la chaîne est COMPACTÉE (2 caractères par mot, octet haut d'abord, 0 final)
sub('''ps_end: POP  R4
        POP  R7
        RET
''', '''ps_end: POP  R4
        POP  R7
        RET

; putsp : R1 = adresse d'une chaîne compactée (2 caractères par mot, octet haut d'abord ; octet 0 = fin)
putsp:  PUSH R7
        PUSH R4
        PUSH R5
        MOV  R4, R1
sp_lp:  LW   R5, 0(R4)
        LLI  R1, 8
        SRL  R1, R5, R1
        TST  R1
        BEQ  sp_end
        CALL putc
        LLI  R1, 0xFF
        AND  R1, R5, R1
        BEQ  sp_end
        CALL putc
        ADDI R4, R4, 1
        J    sp_lp
sp_end: POP  R5
        POP  R4
        POP  R7
        RET
''')

# routines d'émission UART, avant puts
sub('''; -----------------------------------------------------------------------------
; puts : R1''', '''; -----------------------------------------------------------------------------
; utb : envoie l'octet R1 sur l'UART (attend que l'émetteur soit libre).
;       Détruit R2, R3, R4. Garde R1.
; utx : idem pour un caractère Latin-1, envoyé en UTF-8 (0x80-0xBF → C2 xx,
;       0xC0-0xFF → C3 xx-0x40). Détruit R2-R5. Garde R1.
; -----------------------------------------------------------------------------
utb:    LI   R2, UART_STATUS
ub_w:   LW   R3, 0(R2)
        ADDI R4, R0, 2
        AND  R3, R3, R4
        BEQ  ub_w               ; émetteur occupé
        SW   R1, 1(R2)          ; UART_DATA : lance l'envoi
        RET

utx:    PUSH R7
        MOV  R5, R1             ; copie du caractère
        LLI  R2, 128
        CMP  R1, R2
        BLTU ux_1               ; ASCII : un seul octet
        LLI  R2, 0xC0
        CMP  R1, R2
        BGEU ux_hi
        LLI  R1, 0xC2           ; 0x80-0xBF : C2 puis l'octet tel quel
        CALL utb
        MOV  R1, R5
        J    ux_1
ux_hi:  LLI  R1, 0xC3           ; 0xC0-0xFF : C3 puis (octet - 0x40)
        CALL utb
        LLI  R2, 0x40
        SUB  R1, R5, R2
ux_1:   CALL utb
        MOV  R1, R5
        POP  R7
        RET

; -----------------------------------------------------------------------------
; puts : R1''')


# ---------------------------------------------------------------------------
# Carte microSD : commandes I, S, L (secteurs bruts) — code dans outils/sd_fragment.asm
# ---------------------------------------------------------------------------
sd = open('outils/sd_fragment.asm', encoding='utf-8').read()
RL1 = rl1
fsf = open('outils/fs_fragment.asm', encoding='utf-8').read()
# pn_up (majuscule d'un caractère de nom) : dans le MONITEUR elle passe dans la ROM d'extension, qui refuse aussi les caractères interdits en
# FAT (rapport 15 §12 point 20 et §21). fs_fragment.asm garde l'ancienne : usb.imx (mk_usb.py) la recopie et ne doit pas dépendre de la ROM.
_a, _b = fsf.index('pn_up:  LLI  R2, 0x61'), fsf.index('pu_r:   RET\n') + len('pu_r:   RET\n')
fsf = (fsf[:_a] + "pn_up:  LI   R3, EXT_PNUP      ; R1 → majuscule ; caractère interdit : part dans pn_bad (R3 est libre dans fs_pname)\n"
       "        JALR R0, R3, 0\n" + fsf[_b:])
# le code FAT32 est trop loin du début du moniteur pour des CALL directs : passe par des relais
fsf = re.sub(r'(CALL\s+)putc\b', r'\1fp_putc', fsf)
fsf = re.sub(r'(CALL\s+)puts\b', r'\1fp_puts', fsf)
fsf = re.sub(r'JAL(\s+)main\b', r'JAL\1fp_main', fsf)
sub("""; -----------------------------------------------------------------------------
; Messages (1 caractère Latin-1 par mot)""", sd + fsf + RL1 + """
; -----------------------------------------------------------------------------
; Messages (1 caractère Latin-1 par mot)""")
# entrée 0x15 de la table de saut : API du système de fichiers (LI R5,fs_api ; JALR R0,R5,0)
sub('''        RET                     ; 0x0015-0x001F réservés : retour immédiat
        RET
        RET
''', '''        LI   R5, fs_api         ; 0x0015 : API fichiers (R1 = opération, R5 détruit)
        JALR R0, R5, 0
''')
# readline : relais dans les cases réservées de la table de saut (l'éditeur lui-même, rl_main, est en fin de moniteur)
sub('''        JALR R0, R5, 0
        RET
        RET
        RET
''', '''        JALR R0, R5, 0
readline: LI R2, rl_main        ; 0x0018 : relais vers l'éditeur de ligne rl_main (saut sans lien : le RET revient à l'appelant)
        JALR R0, R2, 0
''')
# commandes à plusieurs lettres (FS, LS, CAT, …) : testées avant les commandes d'une lettre
sub("""m_cmd:  TST  R1
        BEQ  main               ; ligne vide
""", """m_cmd:  TST  R1
        BEQ  main               ; ligne vide
        LI   R5, wc_try         ; FS, LS, CAT… (ne revient ici que si ce n'est pas un mot-commande)
        JALR R7, R5, 0
""")
# distribution des commandes S, L, I (JAL : les gestionnaires sont trop loin pour un Bcc)
sub("""        BEQ  cmd_k
err:    LI   R1, msg_err""", """        BEQ  cmd_k
        LLI  R2, 0x53           ; 'S'
        CMP  R1, R2
        BNE  m_nl
        JAL  cmd_s
m_nl:   LLI  R2, 0x4C           ; 'L'
        CMP  R1, R2
        BNE  m_ni
        JAL  cmd_l
m_ni:   LLI  R2, 0x49           ; 'I'
        CMP  R1, R2
        BNE  err
        JAL  cmd_i
err:    LI   R1, msg_err""")
# (aide : remplacée plus bas par une version compacte, voir pack_strings)

# démarrage automatique (contrat 06 d'Irchystem §7) : après le message d'accueil, init saute dans l'extension (x_boot de
# outils/monitor_ext.asm, adresse fixe EXT_BOOT) ; x_boot écrit l'invite, attend 1 s puis lance IRCHYS.IMX, ou revient dans
# main à m_rl (lecture de la ligne, l'invite déjà écrite). Place : msg_ok et msg_colon passent en chaînes compactées.
sub('''        LI   R1, msg_banner
        CALL puts

main:''', '''        LI   R1, msg_banner
        CALL puts
.equ EXT_BOOT, 0x97FD           ; extension : démarrage automatique (contrat 06 d'Irchystem §7)
        LI   R5, EXT_BOOT       ; écrit l'invite, attend 1 s (une touche ou un octet UART : on reste ici) puis RUN IRCHYS.IMX ;
        JALR R0, R5, 0          ; revient à m_rl si le moniteur garde la main

main:''')
sub('''        CALL readline
        LI   R4, BUF
m_sp:''', '''m_rl:   CALL readline
        LI   R4, BUF
m_sp:''')

sub('msg_banner: .string "IM-1 Moniteur v0.1 - référence\\r"',
    'msg_banner: .string "IM-1 Moniteur v0.2 FAT32\\r"')


# ---- chaînes compactées : messages et aide (2 caractères par mot) ----
sys.path.insert(0, 'outils')
from im1asm import parse_string
HELP = ("R a        lire un mot\\rW a v      écrire un mot\\rD a        64 mots\\rE a        saisir des mots (vide = fin)\\r"
        "G a        exécuter\\rC          effacer l'écran\\rK          codes clavier\\r"
        "I          init SD\\rS n a [c]  sauver c secteurs bruts\\rL n a [c]  charger c secteurs bruts\\r"
        "FS         monter la carte FAT32\\rLS         fichiers\\rCAT nom     afficher\\r"
        "RM nom      supprimer\\rRUN nom [x] lancer un .IMX\\r"
        "LS /usb     clé USB\\rCP /usb/a [/sd/b] copier\\rCP /sd/a [/usb/b] copier\\r")
src = re.sub(r'^msg_help:.*$', lambda m: 'msg_help:   .string "' + HELP + '"', src, flags=re.M)
PACK = {'msg_help', 'msg_banner', 'msg_sderr', 'msg_dir', 'msg_ok', 'msg_colon'} | {f'fs_m{i}' for i in range(1, 9)}
def pack_line(m):
    if m.group(1) not in PACK:
        return m.group(0)
    chars = parse_string('"' + m.group(2) + '"') + [0]
    if len(chars) % 2:
        chars.append(0)
    words = [(chars[i] << 8) | chars[i + 1] for i in range(0, len(chars), 2)]
    out = [f'{m.group(1)}:']
    for k in range(0, len(words), 8):
        out.append('        .word ' + ', '.join(f'0x{w:04X}' for w in words[k:k + 8]))
    return '\n'.join(out)
src = re.sub(r'^(\w+):\s*\.string\s+"(.*)"\s*$', pack_line, src, flags=re.M)
# les appels qui affichent un de ces messages passent par putsp
src = re.sub(r'(LI\s+R1,\s*(\w+)[^\n]*\n\s*CALL\s+)(fp_)?puts\b',
             lambda m: m.group(1) + (m.group(3) or '') + 'putsp' if m.group(2) in PACK else m.group(0), src)
src = re.sub(r'(LW\s+R1, -1\(R2\)\n\s*CALL\s+)(fp_)?puts\b', lambda m: m.group(1) + (m.group(2) or '') + 'putsp', src)
src = asmpp.expand(src)
import os
if os.environ.get('IM1_SIZE'):
    src = src.replace('.org 0x0E00', '.org 0x2000').replace('.org 0x0E80', '.org 0x2100')
open('monitor_uart.asm', 'w', encoding='utf-8').write(src)
out = subprocess.run([sys.executable, 'outils/im1asm.py', 'monitor_uart.asm', 'monitor_uart.lst',
                      'monitor_uart.asm : moniteur de reference + console UART'],
                     capture_output=True, text=True)
if out.returncode:
    print(out.stderr); sys.exit(1)
labels = dict(l.split()[::-1] for l in out.stdout.split('\n') if l)
subprocess.run([sys.executable, 'outils/densehex.py', 'monitor_uart.lst', 'monitor_uart.hex'], check=True)
print('monitor_uart.hex genere ; fin du code :', max(int(a, 16) for a in labels.values() if int(a, 16) < 0xE00) if labels else '?')
