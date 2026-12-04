#!/usr/bin/env python3
"""Test de im1send.py sans carte : un faux moniteur (thread) répond sur un pseudo-terminal.

Le faux moniteur imite ce qui compte pour le protocole :
  - une FIFO de réception de 16 octets (les octets en trop sont PERDUS, comme sur la carte) ;
  - l'écho de chaque caractère, CR → CR LF, l'invite « > », le mode E (« aaaa: » après chaque ligne) ;
  - une vitesse de sortie lente (chaque octet émis prend du temps), donc une FIFO qui se remplit.
Lancer : python3 outils/test_im1send.py
"""
import io
import os
import pty
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import im1send


class FakeMonitor(threading.Thread):
    def __init__(self, master, out_delay=0.0002):
        super().__init__(daemon=True)
        self.master = master
        self.out_delay = out_delay
        self.fifo = []
        self.lock = threading.Lock()
        self.dropped = 0
        self.ram = {}
        self.mode = 'cmd'
        self.addr = 0
        self.line = ''
        self.ran = []
        self.stop = False
        self.max_fifo = 0
        self.waiting = False

    def out(self, data):
        for b in data:
            time.sleep(self.out_delay)          # un octet sort lentement (UART 115 200 : 87 µs)
            os.write(self.master, bytes([b]))

    def reader(self):
        import select
        while not self.stop:
            r, _, _ = select.select([self.master], [], [], 0.05)
            if r:
                try:
                    d = os.read(self.master, 256)
                except OSError:
                    return
                with self.lock:
                    for b in d:
                        if len(self.fifo) < 16:
                            self.fifo.append(b)
                        else:
                            self.dropped += 1
                    self.max_fifo = max(self.max_fifo, len(self.fifo))

    def run(self):
        threading.Thread(target=self.reader, daemon=True).start()
        self.out(b'> ')
        while not self.stop:
            with self.lock:
                b = self.fifo.pop(0) if self.fifo else None
            if b is None:
                time.sleep(0.00005)
                continue
            if self.waiting:                     # le programme lit la touche et rend la main
                self.waiting = False
                self.out(b'> ')
                continue
            if b == 10:
                continue                         # LF ignoré
            if b == 13:
                self.out(b'\r\n')
                self.on_line(self.line)
                self.line = ''
                continue
            self.line += chr(b)
            self.out(bytes([b]))                  # écho

    def on_line(self, line):
        if self.mode == 'e':
            if line == '':
                self.mode = 'cmd'
                self.out(b'> ')
                return
            try:
                v = int(line, 16)
            except ValueError:
                self.out(b'?\r\n')
                self.out(b'%04X: ' % self.addr)
                return
            self.ram[self.addr] = v
            self.addr += 1
            self.out(b'%04X: ' % self.addr)
            return
        s = line.strip().upper()
        if s.startswith('E '):
            self.addr = int(s[2:], 16)
            self.mode = 'e'
            self.out(b'%04X: ' % self.addr)
        elif s.startswith('G 2000'):             # programme qui attend une touche (comme arcenciel.asm)
            self.ran.append(0x2000)
            self.waiting = True
        elif s.startswith('G '):
            self.ran.append(int(s[2:], 16))
            self.out(b'Hello, World!\r\n> ')
        else:
            self.out(b'> ')


def one(window, nwords, expect_ok):
    master, slave = pty.openpty()
    path = os.ttyname(slave)
    mon = FakeMonitor(master)
    mon.start()
    link = im1send.Link(path)
    ok = im1send.sync(link)
    assert ok, 'sync a échoué'
    words = [(0x1234 * (i + 1) + i) & 0xFFFF for i in range(nwords)]
    try:
        im1send.upload(link, 0x1100, words, window, False)
        good = all(mon.ram.get(0x1100 + i) == w for i, w in enumerate(words)) and mon.dropped == 0
        res = 'OK' if good else 'FAUX'
    except im1send.LinkError as e:
        res = 'ERREUR'
    mon.stop = True
    link.close()
    print(f'  window={window:<2} mots={nwords:<4} → {res:6} (octets perdus : {mon.dropped}, FIFO max : {mon.max_fifo})')
    return (res == 'OK') == expect_ok, mon


def main():
    fails = 0
    print('1) protocole normal (window 1, 2 et 3 : aucun octet ne doit être perdu)')
    for w in (1, 2, 3):
        ok, _ = one(w, 150, True)
        fails += not ok
    print('2) contrôle négatif : une fenêtre trop grande (10 lignes = 50 octets) doit PERDRE des octets et être détectée')
    ok, _ = one(10, 150, False)
    fails += not ok
    print('3) lancement (G) : la sortie du programme est affichée')
    master, slave = pty.openpty()
    mon = FakeMonitor(master)
    mon.start()
    link = im1send.Link(os.ttyname(slave))
    assert im1send.sync(link)
    im1send.upload(link, 0x1100, [1, 2, 3], 2, False)
    buf, old = io.StringIO(), sys.stdout
    sys.stdout = buf
    done = im1send.run(link, 0x1100, 2.0, False)
    sys.stdout = old
    mon.stop = True
    link.close()
    good = done and mon.ran == [0x1100] and buf.getvalue() == 'Hello, World!\n'
    print(f'  G 1100 → {"OK" if good else "FAUX"} (sortie : {buf.getvalue()!r})')
    fails += not good
    print('4) --follow : Ctrl-C envoie une touche et le programme qui l\'attendait rend la main')
    import signal
    master, slave = pty.openpty()
    mon = FakeMonitor(master)
    mon.start()
    link = im1send.Link(os.ttyname(slave))
    assert im1send.sync(link)
    im1send.upload(link, 0x2000, [1, 2, 3], 2, False)
    threading.Timer(0.6, lambda: os.kill(os.getpid(), signal.SIGINT)).start()
    buf, old = io.StringIO(), sys.stdout
    sys.stdout = buf
    done = im1send.run(link, 0x2000, 2.0, True)
    sys.stdout = old
    mon.stop = True
    link.close()
    good = done and mon.ran == [0x2000] and not mon.waiting and 'a rendu la main' in buf.getvalue()
    print(f'  Ctrl-C → {"OK" if good else "FAUX"} (sortie : {buf.getvalue()!r})')
    fails += not good
    print('OK   test_im1send : protocole sûr, perte détectée, lancement, Ctrl-C' if fails == 0 else f'ECHEC test_im1send : {fails}')
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
