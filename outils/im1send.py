#!/usr/bin/env python3
"""im1send.py : envoie un programme .asm DIRECTEMENT dans la RAM de l'IM-1 par le câble USB (UART), puis le lance.

  python3 outils/im1send.py exemples/hello.asm            détecte le port, envoie, lance (G)
  python3 outils/im1send.py prog.asm -p /dev/cu.usbserial-XXXX
  python3 outils/im1send.py prog.asm --no-run             envoie seulement (tu tapes « g 1100 » toi-même)
  python3 outils/im1send.py prog.asm --follow             après G, continue d'afficher ; Ctrl-C = envoie une touche à la carte
  python3 outils/im1send.py prog.asm --sd PROG.IMX        en plus : écrit le programme sur la carte SD (FAT32) sous ce nom ;
                                                          ensuite, au moniteur :  run prog.imx     (sans --no-run, il se lance aussi)
  python3 outils/im1send.py --list                        liste les ports série possibles

Comment ça marche : le script « tape » à ta place dans le moniteur, comme si tu étais au clavier :
      e 1100          ← commande « saisir des mots » à partir de l'adresse 1100
      1234            ← un mot par ligne ... (le moniteur répond « 1101: » après chaque ligne)
      (ligne vide)    ← fin de la saisie
      g 1100          ← lance le programme
Il n'envoie une ligne que si le moniteur a de la place : la FIFO de réception de l'IM-1 ne garde que
16 octets, et chaque ligne (5 octets) met plus de temps à être traitée qu'à arriver. À la fin, il compare
tout ce que le moniteur a renvoyé (l'« écho ») avec ce qu'il attendait : un octet perdu serait détecté.

Il ne faut PAS qu'un autre programme (screen, minicom…) utilise le port en même temps.
Pas besoin de « stty » ni de bibliothèque : le script règle lui-même le port (115 200 bauds, 8N1, brut).
"""
import argparse
import glob
import os
import select
import subprocess
import sys
import termios
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

PROMPT = b'> '          # invite du moniteur
COLON = b': '           # « aaaa: » : le moniteur attend un mot en mode E


class LinkError(Exception):
    pass


# --------------------------------------------------------------------------------------------
#  Le port série
# --------------------------------------------------------------------------------------------
class Link:
    def __init__(self, path):
        self.path = path
        try:
            self.fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        except OSError as e:
            raise LinkError(f'impossible d\'ouvrir {path} : {e.strerror} (un autre programme l\'utilise ?)')
        attr = termios.tcgetattr(self.fd)
        attr[0] = 0                                           # iflag : aucun traitement (pas de CR→LF, pas d'XON)
        attr[1] = 0                                           # oflag
        attr[2] = ((attr[2] & ~(termios.CSIZE | termios.PARENB | termios.CSTOPB | getattr(termios, 'CRTSCTS', 0)))
                   | termios.CS8 | termios.CREAD | termios.CLOCAL)   # 8N1, sans contrôle de flux
        attr[3] = 0                                           # lflag : brut, SANS ÉCHO (sinon ça boucle)
        attr[4] = attr[5] = termios.B115200
        attr[6][termios.VMIN] = 0
        attr[6][termios.VTIME] = 0
        termios.tcsetattr(self.fd, termios.TCSANOW, attr)
        self.rx = bytearray()
        self._pcount = 0          # nombre de « : » vus dans rx
        self._pscan = 0

    def close(self):
        try:
            os.close(self.fd)
        except OSError:
            pass

    def reset(self):
        """Jette ce qui est en attente et recommence à zéro."""
        try:
            termios.tcflush(self.fd, termios.TCIFLUSH)
        except termios.error:
            pass
        self.clear()

    def clear(self):
        self.rx.clear()
        self._pcount = 0
        self._pscan = 0

    def send(self, data):
        while data:
            _, w, _ = select.select([], [self.fd], [], 2.0)
            if not w:
                raise LinkError('le port ne reçoit plus rien (câble débranché ?)')
            try:
                n = os.write(self.fd, data)
            except BlockingIOError:
                continue
            data = data[n:]

    def pump(self, timeout):
        """Lit ce qui arrive pendant au plus « timeout » secondes. Vrai s'il est arrivé quelque chose."""
        r, _, _ = select.select([self.fd], [], [], max(timeout, 0))
        if not r:
            return False
        try:
            d = os.read(self.fd, 4096)
        except BlockingIOError:
            return False
        except OSError:
            raise LinkError('le port série a disparu (câble débranché ?)')
        self.rx += d
        return bool(d)

    def wait(self, cond, timeout):
        end = time.monotonic() + timeout
        while True:
            if cond():
                return True
            left = end - time.monotonic()
            if left <= 0:
                return False
            self.pump(min(left, 0.05))
            if b'?' in self.rx:
                raise LinkError('le moniteur a répondu « ? » : une ligne n\'a pas été comprise')

    def quiet(self, gap=0.1):
        """Attend que plus rien n'arrive pendant « gap » secondes."""
        while self.pump(gap):
            pass

    def prompts(self):
        """Nombre de « aaaa: » reçus (une invite de saisie après chaque mot traité)."""
        i = self._pscan
        while True:
            j = self.rx.find(COLON, i)
            if j < 0:
                break
            self._pcount += 1
            i = j + len(COLON)
        self._pscan = max(i, len(self.rx) - 1)
        return self._pcount

    def at_prompt(self):
        return bytes(self.rx).endswith(PROMPT)


# --------------------------------------------------------------------------------------------
#  Le programme
# --------------------------------------------------------------------------------------------
def load_program(path):
    from im1asm import Asm, AsmError
    import asmpp                      # macros (LDV, BEQI, BLTUI...) : développées avant l'assemblage
    try:
        from im1asm import expand_includes     # les .include d'abord : le fichier inclus peut contenir des macros
        mem = Asm(asmpp.expand(expand_includes(open(path, encoding='utf-8').read(), os.path.dirname(os.path.abspath(path))))).assemble()
    except AsmError as e:
        raise SystemExit(f'erreur d\'assemblage : {e}')
    except OSError as e:
        raise SystemExit(f'erreur : {e}')
    adr = sorted(mem)
    if not adr:
        raise SystemExit('erreur : le programme est vide')
    if adr != list(range(adr[0], adr[-1] + 1)):
        raise SystemExit('erreur : le programme a des trous : un seul bloc .org est attendu')
    return adr[0], [mem[a] & 0xFFFF for a in adr]


# --------------------------------------------------------------------------------------------
#  Écrire le programme sur la carte SD (--sd) : un petit utilitaire est envoyé en RAM puis lancé
# --------------------------------------------------------------------------------------------
HELPER_ADDR = 0x7B00          # sous les tampons de secteur du moniteur (0x7C00-0x7DFF)
NAME_RE = r'[A-Za-z0-9_\-]{1,8}\.[A-Za-z0-9]{1,3}'


def sd_helper(addr, words, name):
    """Utilitaire IM-1 qui range « addr, mots… » dans un tampon (2 octets par mot, octet haut d'abord, précédés de
    l'adresse de chargement : c'est le format .IMX) et l'écrit dans le fichier « name » par l'API 0x15 du moniteur.
    Retourne (adresse, mots) à envoyer."""
    import re
    from im1asm import Asm
    if not re.fullmatch(NAME_RE, name):
        raise SystemExit(f'erreur : « {name} » n\'est pas un nom 8.3 (8 caractères, un point, 3 caractères : CUBE.IMX)')
    if not name.upper().endswith('.IMX'):
        print(f'attention : « {name} » ne finit pas par .IMX : la commande « run » du moniteur ne le lancera pas.')
    n = len(words)
    stg = (addr + n + 0xFF) & ~0xFF                   # tampon juste au-dessus du programme
    nbytes = 2 + 2 * n
    if stg + nbytes > HELPER_ADDR:
        raise SystemExit(f'erreur : le programme est trop gros pour --sd ({n} mots ; 4 000 au plus à cette adresse)')
    nm = name.upper()
    src = f"""
.org {HELPER_ADDR}
start:  PUSH R7
        LI   R1, {stg}
        LI   R2, {addr}
        LLI  R3, 8
        SRL  R5, R2, R3            ; 1er octet : adresse de chargement, octet haut
        SW   R5, 0(R1)
        LLI  R3, 255
        AND  R5, R2, R3
        SW   R5, 1(R1)
        ADDI R1, R1, 2
        LI   R4, {addr + n}
cp:     LW   R5, 0(R2)             ; chaque mot du programme → 2 octets
        LLI  R3, 8
        SRL  R3, R5, R3
        SW   R3, 0(R1)
        LLI  R3, 255
        AND  R3, R5, R3
        SW   R3, 1(R1)
        ADDI R1, R1, 2
        ADDI R2, R2, 1
        CMP  R2, R4
        BNE  cp
        LLI  R1, 1                 ; API fichiers : choisir le nom
        LI   R2, name
        LLI  R5, 0x15
        JALR R7, R5, 0
        TST  R1
        BNE  fail
        LLI  R1, 4                 ; API fichiers : écrire
        LI   R2, {stg}
        LLI  R3, 1
        LI   R4, {nbytes}
        LLI  R5, 0x15
        JALR R7, R5, 0
        TST  R1
        BNE  fail
        LI   R1, msgok
        CALL say
        J    done
fail:   PUSH R1
        LI   R1, msgerr
        CALL say
        POP  R1
        LLI  R2, 0x13              ; print_hex16
        JALR R7, R2, 0
        LLI  R1, 13
        LLI  R2, 0x10              ; putc
        JALR R7, R2, 0
done:   POP  R7
        RET
say:    PUSH R7                    ; affiche la chaîne R1 (1 caractère par mot)
        MOV  R4, R1
sy_l:   LW   R1, 0(R4)
        TST  R1
        BEQ  sy_d
        LLI  R2, 0x10
        JALR R7, R2, 0
        ADDI R4, R4, 1
        J    sy_l
sy_d:   POP  R7
        RET
name:   .string "{nm}"
msgok:  .string "SD : {nm} ecrit ({nbytes} octets)\\r"
msgerr: .string "SD ERREUR "
"""
    mem = Asm(src).assemble()
    a = sorted(mem)
    return a[0], [mem[x] & 0xFFFF for x in a]


# --------------------------------------------------------------------------------------------
#  Le dialogue avec le moniteur
# --------------------------------------------------------------------------------------------
def sync(link, tries=3, wait=1.0):
    """Une ligne vide : le moniteur répond par une invite « > », même s'il était au milieu d'une saisie E."""
    for _ in range(tries):
        link.reset()
        link.send(b'\r')
        if link.wait(link.at_prompt, wait):
            link.quiet(0.1)
            link.clear()
            return True
    return False


def candidates():
    return sorted(glob.glob('/dev/cu.usbserial*') + glob.glob('/dev/cu.usbmodem*') + glob.glob('/dev/ttyUSB*')
                  + glob.glob('/dev/ttyACM*'))


def is_jtag(path, ports):
    """Une Tang Nano 20K donne DEUX ports sur le Mac : …0 = JTAG (programmation par Gowin), …1 = UART (le moniteur).
    Vrai pour un port …0 dont le jumeau …1 existe : on ne lui envoie rien."""
    return 'usbserial' in path and path.endswith('0') and path[:-1] + '1' in ports


def port_user(path):
    """Nom du programme qui a déjà ouvert ce port (« screen »…), ou None. Un port partagé perd des octets : chacun en lit une partie."""
    try:
        out = subprocess.run(['lsof', '-w', '-F', 'pc', path], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return None                                           # pas de lsof : on ne sait pas
    pid = None
    for line in out.splitlines():
        if line.startswith('p'):
            pid = line[1:]
        elif line.startswith('c') and pid != str(os.getpid()):
            return line[1:]
    return None


def find_ports(ports=None, tries=5, wait=0.8):
    """Cherche le moniteur sur tous les ports EN MÊME TEMPS : une ligne vide sur chacun, au plus « tries » fois, à « wait » s d'écart
    (avec plusieurs cartes branchées, essayer les ports l'un après l'autre était lent et abandonnait trop tôt).
    → (ports où une invite « > » est arrivée, {port : pourquoi il est écarté})"""
    ports = candidates() if ports is None else ports
    links, why, found = {}, {}, []
    for p in ports:
        if is_jtag(p, ports):
            why[p] = 'port JTAG de la carte (programmation) : pas essayé'
            continue
        user = port_user(p)
        if user:
            why[p] = f'OCCUPÉ par « {user} » : ferme-le (dans screen : Ctrl-A puis K puis Y)'
            continue
        try:
            links[p] = Link(p)
        except (LinkError, termios.error) as e:
            why[p] = str(e)
    for p, link in links.items():
        why[p] = 'aucune réponse'
        link.reset()
    try:
        for _ in range(tries):
            for p in [p for p in links if p not in found]:
                try:
                    links[p].send(b'\r')
                except (LinkError, OSError) as e:
                    why[p] = str(e)
                    links.pop(p).close()
            end = time.monotonic() + wait
            while time.monotonic() < end and len(found) < len(links):
                for p in [p for p in links if p not in found]:
                    try:
                        links[p].pump(0.02)
                    except LinkError as e:
                        why[p] = str(e)
                        links.pop(p).close()
                        continue
                    if links[p].at_prompt():
                        found.append(p)
                    elif links[p].rx:
                        why[p] = 'des octets arrivent, mais pas l\'invite « > » du moniteur (un programme tourne ? appuie sur S1)'
            if found:                                         # une invite : les autres ports ont eu tout ce tour pour répondre aussi
                break
    finally:
        for link in links.values():
            link.close()
    return sorted(found), {p: w for p, w in why.items() if p not in found}


def choose_port():
    """Le port du moniteur, ou SystemExit avec l'état de chaque port."""
    found, why = find_ports()
    if len(found) == 1:
        return found[0]
    if found:
        raise SystemExit('erreur : plusieurs cartes répondent comme un moniteur IM-1 ; choisis avec -p :\n'
                         + ''.join(f'        -p {p}\n' for p in found).rstrip('\n'))
    lines = [f'        {p} : {w}\n' for p, w in sorted(why.items())] or ['        (aucun port série USB trouvé)\n']
    raise SystemExit('erreur : aucun port ne répond comme un moniteur IM-1.\n' + ''.join(lines)
                     + '        - la carte est branchée et programmée ? (appuie sur S1)\n'
                       '        - avec la carte E/S, le port du moniteur est celui du câble USB-C de la CARTE E/S\n'
                       '        - sinon, choisis le port à la main : -p /dev/cu.usbserial-XXXX1')


def upload(link, addr, words, window, show, progres=None):
    """progres(mots envoyés, total) est appelée à chaque mot ; pour annuler, elle lève une exception."""
    n = len(words)
    link.clear()
    link.send(b'e %04X\r' % addr)
    if not link.wait(lambda: link.prompts() >= 1, 2.0):
        raise LinkError('pas de réponse à la commande « e » : le moniteur tourne-t-il ? (appuie sur S1)')
    sent = 0
    t0 = time.monotonic()
    for i, w in enumerate(words):
        # au plus « window » lignes envoyées mais pas encore traitées (le moniteur répond « aaaa: » à chacune)
        if not link.wait(lambda: sent - (link.prompts() - 1) < window, 3.0):
            raise LinkError(f'le moniteur ne répond plus au mot {i} (adresse {addr + i:04X})')
        link.send(b'%04X\r' % w)
        sent += 1
        if progres:
            progres(sent, n)
        if show and (i % 16 == 0 or i == n - 1):
            sys.stderr.write(f'\r  envoi : {i + 1}/{n} mots')
            sys.stderr.flush()
    if not link.wait(lambda: link.prompts() >= n + 1, 3.0):
        raise LinkError('le moniteur n\'a pas fini de traiter les derniers mots')
    link.send(b'\r')                                           # ligne vide : fin de la saisie
    if not link.wait(link.at_prompt, 2.0):
        raise LinkError('le moniteur n\'est pas revenu à l\'invite « > »')
    if show:
        sys.stderr.write(f'\r  envoi : {n}/{n} mots en {time.monotonic() - t0:.1f} s            \n')
    # Vérification : tout ce que le moniteur a renvoyé doit être exactement ce qu'on attendait
    exp = bytearray(b'e %04X\r\n' % addr)
    for i, w in enumerate(words):
        exp += b'%04X: %04X\r\n' % (addr + i, w)
    exp += b'%04X: \r\n> ' % (addr + n)
    if bytes(link.rx) != bytes(exp):
        got = bytes(link.rx)
        k = next((j for j in range(min(len(got), len(exp))) if got[j] != exp[j]), min(len(got), len(exp)))
        raise LinkError('l\'écho du moniteur ne correspond pas (octet perdu ou abîmé ?) :\n'
                        f'    attendu : …{bytes(exp[max(k - 12, 0):k + 12])!r}\n'
                        f'    reçu    : …{got[max(k - 12, 0):k + 12]!r}')


def run(link, entry, timeout, follow):
    link.clear()
    link.send(b'g %04X\r' % entry)
    head = b'g %04X\r\n' % entry
    shown = 0

    def flush_new(final=False):
        nonlocal shown
        data = bytes(link.rx)
        if len(data) < len(head) and head.startswith(data):
            return                                   # on est encore en train de recevoir l'écho « g 1100 »
        if data.startswith(head):
            body = data[len(head):]
        else:
            body = data
        if final and body.endswith(PROMPT):
            body = body[:-len(PROMPT)]
        text = body.decode('utf-8', errors='replace').replace('\r\n', '\n').replace('\r', '\n')
        if len(text) > shown:
            sys.stdout.write(text[shown:])
            sys.stdout.flush()
            shown = len(text)

    try:
        if follow:
            try:
                while True:
                    link.pump(0.1)
                    flush_new()
            except KeyboardInterrupt:
                # Ctrl-C : on « appuie sur une touche » pour la carte (un octet CR), ce qui arrête les programmes
                # qui attendent une touche ; on attend ensuite l'invite « > » du moniteur.
                link.send(b'\r')
                if link.wait(link.at_prompt, 1.5):
                    link.quiet(0.1)
                    flush_new(final=True)
                    sys.stdout.write('--- touche envoyée : le programme a rendu la main ---\n')
                else:
                    sys.stdout.write('\n--- touche envoyée, mais le programme tourne encore (S1 pour réinitialiser) ---\n')
                return True
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            link.pump(0.05)
            if link.at_prompt() and len(link.rx) >= len(head):
                link.quiet(0.1)
                flush_new(final=True)
                return True
        flush_new()
        return False
    except KeyboardInterrupt:
        sys.stdout.write('\n')
        return True


# --------------------------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description='Envoie un programme .asm dans la RAM de l\'IM-1 par l\'UART.')
    ap.add_argument('fichier', nargs='?', help='programme en assembleur (un seul bloc .org)')
    ap.add_argument('-p', '--port', help='port série (par défaut : détecté tout seul)')
    ap.add_argument('--no-run', action='store_true', help='envoie sans lancer (G)')
    ap.add_argument('--follow', action='store_true', help='après G, continue d\'afficher la sortie ; Ctrl-C envoie une touche (CR) à la carte pour arrêter le programme')
    ap.add_argument('--timeout', type=float, default=3.0, help='secondes d\'attente de la fin du programme (3)')
    ap.add_argument('--window', type=int, default=2, help='lignes envoyées d\'avance, 1 à 3 (2)')
    ap.add_argument('--go', help='adresse de lancement en hexa (par défaut : début du bloc .org)')
    ap.add_argument('--force', action='store_true', help='autorise une adresse sous 0x1000')
    ap.add_argument('--sd', metavar='NOM.IMX', help='écrit aussi le programme sur la carte SD (FAT32), sous ce nom 8.3 ; ensuite : run nom.imx')
    ap.add_argument('--list', action='store_true', help='liste les ports série possibles et quitte')
    ap.add_argument('--words-out', metavar='FICHIER', help='écrit les mots (hexa, un par ligne) et quitte (tests)')
    a = ap.parse_args()

    if a.list:
        ports = candidates()
        for p in ports or ['(aucun port série USB trouvé)']:
            user = port_user(p) if ports else None
            print(p + ('   (JTAG : programmation)' if is_jtag(p, ports) else '') + (f'   (occupé par « {user} »)' if user else ''))
        return 0
    if not a.fichier:
        ap.print_help()
        return 2
    if not 1 <= a.window <= 3:
        raise SystemExit('erreur : --window doit valoir 1, 2 ou 3 (la FIFO ne garde que 16 octets)')

    addr, words = load_program(a.fichier)
    entry = int(a.go, 16) if a.go else addr
    if a.words_out:
        open(a.words_out, 'w').write(''.join(f'{w:04X}\n' for w in words))
        print(f'{len(words)} mots pour l\'adresse {addr:04X} écrits dans {a.words_out}')
        return 0
    if addr < 0x1000 and not a.force:
        raise SystemExit(f'erreur : l\'adresse {addr:04X} est dans la zone du moniteur (protégée en écriture).\n'
                         '        Utilise « .org 0x1100 » (la RAM utilisateur commence à 0x1000), ou --force.')
    if addr + len(words) > 0x8000:
        raise SystemExit('erreur : le programme dépasse la RAM (0x7FFF)')
    print(f'{a.fichier} : {len(words)} mots à l\'adresse {addr:04X}'
          f'  (≈ {max(len(words) / 800, 0.1):.1f} s d\'envoi)')

    port = a.port
    if not port:
        port = choose_port()
    print(f'port : {port}')
    try:
        link = Link(port)
        if not sync(link):
            raise LinkError('le moniteur ne répond pas (appuie sur S1 sur la carte, ou essaie l\'autre port)')
        upload(link, addr, words, a.window, sys.stderr.isatty())
        print('envoi vérifié : l\'écho du moniteur est identique à ce qui a été envoyé.')
        if a.sd:
            haddr, hwords = sd_helper(addr, words, a.sd)
            upload(link, haddr, hwords, a.window, sys.stderr.isatty())
            print(f'--- écriture de {a.sd.upper()} sur la carte SD ---')
            if not run(link, haddr, 10.0, False):
                print('\n--- l\'utilitaire n\'a pas rendu la main ; S1 pour réinitialiser ---')
                return 1
            print('(erreurs possibles : 1001 la carte n\'est pas en FAT32 · 1004 dossier plein · 1005 carte pleine · '
                  '00xx / 0xxx erreur de carte SD)')
        if a.no_run:
            print(f'Pour lancer : g {entry:04X}')
            return 0
        print(f'--- g {entry:04X} ---')
        if not run(link, entry, a.timeout, a.follow):
            print('\n--- le programme n\'a pas rendu la main (boucle sans fin ?) ; S1 pour réinitialiser ---')
    except LinkError as e:
        raise SystemExit(f'erreur : {e}')
    finally:
        try:
            link.close()
        except NameError:
            pass
    return 0


if __name__ == '__main__':
    sys.exit(main())
