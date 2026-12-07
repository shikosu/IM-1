#!/usr/bin/env python3
"""Phase M6 (rapport 08) : l'extension du moniteur dans l'émulateur.

  - API fichiers EN FLUX (opérations 6 à 10) : lecture par morceaux, écriture par morceaux de toute taille, remplacement,
    deux flux ouverts ensemble, nom changé entre l'ouverture et la fermeture, erreurs, carte pleine ;
  - critère « fini quand » de M6 : copie d'un fichier de 100 Ko carte → SDRAM → nouveau fichier, fsck.fat ne trouve rien,
    les deux fichiers sont identiques ;
  - commandes BK et MT (avec une panne de SDRAM injectée).
La carte est contrôlée de l'extérieur par fsck.fat et par outils/fat_img.py (FAT32 en Python pur, sans mtools).
Usage : python3 outils/test_stream_emu.py [lecture] [ecriture] [melange] [pleine] [copie] [exemple] [bkmt]     (tout par défaut)
"""
import os, sys, random, subprocess, time
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import make_image, load_card, dump_card, new_session, run_api, cstr, chars, fsck
import fat_img, im1emu, asmpp
from im1asm import Asm

FAIL = 0
E_NOTF, E_FULLC, E_ISDIR, E_STATE = 0x1002, 0x1005, 0x1008, 0x1009


def check(name, cond, info=''):
    global FAIL
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        FAIL += 1


def pseudo(n, seed):
    """octets reproductibles qui contiennent aussi des CR (13) et des LF (10)"""
    r = random.Random(seed)
    return bytes(r.choice([13, 10, 0, 255, 32]) if r.random() < 0.12 else r.randrange(256) for _ in range(n))


def fresh(tag, spc=1, files=None, size_mb=40):
    img = f'build/st_{tag}.img'
    make_image(img, size_mb=size_mb, spc=spc)
    f = fat_img.load(img)
    for name, data in (files or {}).items():
        f.put(name, data)
    fat_img.save(f, img)
    sess, card = new_session(load_card(img, 0, False))
    return sess, card, size_mb * 2048


def audit(tag, card, total):
    """écrit la carte émulée dans un fichier, lance fsck.fat et rend (code, texte, Fat)"""
    path = f'build/st_{tag}_after.img'
    dump_card(card, path, 0, total)
    rc, out = fsck(path)
    return rc, out, fat_img.load(path)


def words_of(cpu, addr, n):
    return [cpu.mem[addr + i] for i in range(n)]


def packed(ws, size):
    b = b''.join(w.to_bytes(2, 'big') for w in ws)
    return b[:size]


# ----------------------------------------------------------------------------------------------------------------
def t_lecture():
    print('== lecture en flux (op 6, 7)')
    for spc in (1, 8):
        a = pseudo(5000, 1)
        b = pseudo(4999, 2)
        sess, card, total = fresh(f'lec{spc}', spc, {'A.BIN': a, 'B.BIN': b, 'VIDE.BIN': b'', 'UN.BIN': b'\x41'})
        cpu = sess.cpu
        for name, data in (('A.BIN', a), ('B.BIN', b), ('UN.BIN', b'\x41')):
            # mode 0 : morceaux de tailles variées (le dernier appel doit rendre 0 mot)
            sizes = [1, 2, 3, 7, 100, 255, 256, 257, 512, 700, 4000]
            calls = [(1, 'nm', 0, 0), (6, 0, 0, 0)]
            dst = 0x5000
            for mx in sizes:
                calls.append((7, dst, 0, mx))
                dst += mx
            res, _ = run_api(sess, calls, data={'nm': cstr(name)})
            nwords = (len(data) + 1) // 2
            got = [r2 for r1, r2 in res[2:]]
            ok = all(r1 == 0 for r1, _ in res)
            exp, left = [], nwords
            for mx in sizes:
                exp.append(min(mx, left)); left -= exp[-1]
            check(f'spc={spc} {name} : codes retour et nombres de mots', ok and got == exp, f'{got} / {exp}')
            ws = words_of(cpu, 0x5000, nwords)
            check(f'spc={spc} {name} : contenu mode 0', packed(ws, len(data)) == data and (len(data) % 2 == 0 or ws[-1] & 0xFF == 0))
            res, _ = run_api(sess, [(7, 0x5000, 0, 10)], data={})
            check(f'spc={spc} {name} : après la fin, 0 mot', res[0] == (0, 0), str(res))
            # mode 1 : un octet par mot, CR supprimés
            sizes = [3, 50, 300, 6000]
            calls = [(1, 'nm', 0, 0), (6, 0, 0, 0)]
            dst = 0x5000
            for mx in sizes:
                calls.append((7, dst, 1, mx))
                dst += mx
            res, _ = run_api(sess, calls, data={'nm': cstr(name)})
            want = bytes(c for c in data if c != 13)
            n1 = sum(r2 for r1, r2 in res[2:])
            ws = words_of(cpu, 0x5000, n1)
            check(f'spc={spc} {name} : mode 1 (CR supprimés)', bytes(ws) == want and all(w < 256 for w in ws), f'{n1} mots, attendu {len(want)}')
        # fichier vide, absent, état
        sess.line('fs')
        res, _ = run_api(sess, [(1, 'nm', 0, 0), (6, 0, 0, 0), (7, 0x5000, 0, 10)], data={'nm': cstr('vide.bin')})
        check(f'spc={spc} fichier vide : 0 mot', [r for r in res] == [(0, 0 if False else res[0][1]), (0, res[1][1]), (0, 0)] or (res[1][0] == 0 and res[2] == (0, 0)), str(res))
        res, _ = run_api(sess, [(1, 'nm', 0, 0), (6, 0, 0, 0)], data={'nm': cstr('absent.bin')})
        check(f'spc={spc} op 6 : fichier absent', res[1][0] == E_NOTF, str(res))
        res, _ = run_api(sess, [(1, 'nm', 0, 0), (6, 0, 0, 0)], data={'nm': cstr('trop_long_nom.txt')})
        check(f'spc={spc} op 6 : nom invalide', res[0][0] == 0x1003, str(res))
        # op 7 sans op 6 réussie : état refusé
        res, _ = run_api(sess, [(1, 'nm', 0, 0), (6, 0, 0, 0), (7, 0x5000, 0, 10)], data={'nm': cstr('absent.bin')})
        check(f'spc={spc} op 7 après une ouverture ratée', res[2][0] == E_STATE, str(res))
        res, _ = run_api(sess, [(11, 0, 0, 0), (12, 0, 0, 0)], data={})
        check(f'spc={spc} opérations inconnues', res[0][0] == 0x1003 and res[1][0] == 0x1003, str(res))
        rc, out, _ = audit(f'lec{spc}', card, total)
        check(f'spc={spc} la lecture ne change rien : fsck', rc == 0, out)


def split(n, rnd, mode):
    """découpe n octets en morceaux (certains vides, certains d'un octet) ; mode 0 : tailles paires sauf le dernier morceau"""
    out, left = [], n
    while left > 0:
        k = rnd.choice([0, 1, 2, 3, 100, 511, 512, 513, 1000, 4096, 5000])
        if mode == 0 and left > k and k % 2:
            k += 1
        k = min(k, left)
        out.append(k)
        left -= k
    return out or [0]


def t_ecriture():
    print('== écriture en flux (op 8, 9, 10)')
    rnd = random.Random(7)
    for spc in (1, 8):
        sess, card, total = fresh(f'ecr{spc}', spc, {'ANCIEN.BIN': pseudo(3000, 9), 'GARDE.BIN': b'je reste\n'})
        cpu = sess.cpu
        sizes = [0, 1, 2, 3, 511, 512, 513, 1023, 1024, 1025, 4095, 4096, 4097, 8193, 11000]
        if spc == 1:                          # la racine d'un volume à 1 secteur par cluster n'a que 16 entrées (E_FULLD au-delà)
            sizes = [0, 1, 3, 512, 513, 1025, 4097, 8193, 11000]
        expected = {}
        for k, S in enumerate(sizes):
            mode = k % 2
            data = pseudo(S, 100 + k)
            name = f'W{k:02d}.BIN'
            pieces = split(S, rnd, mode)
            calls = [(1, 'nm', 0, 0), (8, 0, 0, 0)]
            dat = {'nm': cstr(name)}
            pos = 0
            for j, pc in enumerate(pieces):
                chunk = data[pos:pos + pc]
                pos += pc
                if mode == 1:
                    dat[f'd{j}'] = chars(chunk)
                else:
                    dat[f'd{j}'] = [(chunk[i] << 8) | (chunk[i + 1] if i + 1 < len(chunk) else 0) for i in range(0, len(chunk), 2)]
                calls.append((9, f'd{j}' if pc else 0x2000, mode, pc))
            calls.append((10, 0, 0, 0))
            if len(calls) > 120:
                calls = calls[:2] + [(9, 'd0', mode, S)] + [(10, 0, 0, 0)]
                pieces = [S]; dat = {'nm': cstr(name), 'd0': chars(data) if mode == 1 else [(data[i] << 8) | (data[i + 1] if i + 1 < len(data) else 0) for i in range(0, len(data), 2)]}
            res, _ = run_api(sess, calls, data=dat)
            bad = [(i, r) for i, (r, _) in enumerate(res) if r != 0]
            check(f'spc={spc} {name} : {S} octets en {len(pieces)} morceaux, mode {mode} : codes retour', not bad, str(bad[:3]))
            expected[name] = data
        rc, out, fat = audit(f'ecr{spc}', card, total)
        check(f'spc={spc} écriture : fsck.fat', rc == 0, out)
        for name, data in expected.items():
            got = fat.read(name)
            check(f'spc={spc} {name} : contenu ({len(data)} octets)', got == data, f'{len(got)} octets')
        check(f'spc={spc} les autres fichiers sont intacts', fat.read('GARDE.BIN') == b'je reste\n' and fat.read('ANCIEN.BIN') == pseudo(3000, 9))
        # remplacement d'un fichier existant, plus grand puis plus petit : l'ancien contenu est libéré
        for S in (9000, 700):
            data = pseudo(S, 500 + S)
            res, _ = run_api(sess, [(1, 'nm', 0, 0), (8, 0, 0, 0), (9, 'd0', 1, S), (10, 0, 0, 0)], data={'nm': cstr('ancien.bin'), 'd0': chars(data)})
            check(f'spc={spc} remplacement par {S} octets : codes', all(r == 0 for r, _ in res), str(res))
            rc, out, fat = audit(f'ecr{spc}', card, total)
            check(f'spc={spc} remplacement par {S} octets : fsck + contenu', rc == 0 and fat.read('ANCIEN.BIN') == data, out)
        # on relit avec le moniteur ce qu'on vient d'écrire
        out = sess.line('cat garde.bin')
        check(f'spc={spc} cat après les écritures', 'je reste' in out, out)


def t_melange():
    print('== deux flux ouverts ensemble, nom changé, états')
    for spc in (1, 8):
        src = pseudo(9001, 33)
        sess, card, total = fresh(f'mel{spc}', spc, {'SRC.BIN': src})
        # copie par morceaux de 1000 mots : op 7 puis op 9 en alternance ; op 1 change le nom entre l'ouverture et la fermeture
        calls = [(1, 'ns', 0, 0), (6, 0, 0, 0), (1, 'nd', 0, 0), (8, 0, 0, 0), (1, 'nz', 0, 0)]
        left, nbytes = (len(src) + 1) // 2, len(src)
        while left > 0:
            mx = min(1000, left)
            calls.append((7, 0x5000, 0, mx))
            b = min(2 * mx, nbytes)
            calls.append((9, 0x5000, 0, b))
            left -= mx; nbytes -= b
        calls.append((10, 0, 0, 0))
        res, _ = run_api(sess, calls, data={'ns': cstr('src.bin'), 'nd': cstr('copie.bin'), 'nz': cstr('autre.bin')})
        check(f'spc={spc} copie 7/9 en alternance : codes', all(r == 0 for r, _ in res), str([(i, r) for i, (r, _) in enumerate(res) if r]))
        rc, out, fat = audit(f'mel{spc}', card, total)
        check(f'spc={spc} copie : fsck', rc == 0, out)
        check(f'spc={spc} copie : identique et nommée COPIE.BIN (pas AUTRE.BIN)', fat.read('COPIE.BIN') == src and 'AUTRE.BIN' not in fat.names(), str(fat.names()))
        res, _ = run_api(sess, [(7, 0x5000, 0, 5), (9, 0x5000, 0, 5), (10, 0, 0, 0)], data={})
        check(f'spc={spc} op 7 / 9 / 10 après la fin des flux : état refusé', [r for r, _ in res][1:] == [E_STATE, E_STATE], str(res))
        res, _ = run_api(sess, [(1, 'nm', 0, 0), (8, 0, 0, 0), (10, 0, 0, 0), (10, 0, 0, 0)], data={'nm': cstr('vide2.bin')})
        check(f'spc={spc} fichier créé puis fermé sans rien écrire', [r for r, _ in res] == [0, 0, 0, E_STATE], str(res))
        rc, out, fat = audit(f'mel{spc}', card, total)
        check(f'spc={spc} fichier vide : fsck et taille 0', rc == 0 and fat.read('VIDE2.BIN') == b'', out)
        # op 8 sur un nom qui existe + flux de lecture sur le même fichier : l'ancien contenu reste lisible jusqu'à la fermeture
        res, _ = run_api(sess, [(1, 'nc', 0, 0), (6, 0, 0, 0), (8, 0, 0, 0), (9, 'd0', 1, 10), (7, 0x5000, 0, 8), (10, 0, 0, 0)],
                         data={'nc': cstr('copie.bin'), 'd0': chars(b'0123456789')})
        check(f'spc={spc} relire un fichier pendant qu\'on le remplace : codes', all(r == 0 for r, _ in res) and res[4][1] == 8, str(res))
        rc, out, fat = audit(f'mel{spc}', card, total)
        check(f'spc={spc} … le fichier remplacé fait 10 octets, fsck ok', rc == 0 and fat.read('COPIE.BIN') == b'0123456789', out)
        cpu = sess.cpu
        check(f'spc={spc} … et la lecture ouverte avant voyait l\'ancien contenu', packed(words_of(cpu, 0x5000, 8), 16) == src[:16])


def t_pleine():
    print('== carte pleine pendant une écriture en flux')
    img = 'build/st_full.img'
    size_mb = 4
    make_image(img, size_mb=size_mb, spc=1)
    f = fat_img.load(img)
    free = len(f.free_clusters())
    keep = pseudo(2000, 5)
    f.put('KEEP.BIN', keep)
    f.put('FILL.BIN', b'z' * ((free - 6 - 20) * 512))               # il reste 20 clusters libres
    fat_img.save(f, img)
    total = size_mb * 2048
    sess, card = new_session(load_card(img, 0, False))
    data = pseudo(20000, 6)                                          # 40 clusters : ne tient pas
    res, _ = run_api(sess, [(1, 'nm', 0, 0), (8, 0, 0, 0), (9, 'd0', 1, 3000), (9, 'd1', 1, 17000), (10, 0, 0, 0)],
                     data={'nm': cstr('neuf.bin'), 'd0': chars(data[:3000]), 'd1': chars(data[3000:])})
    r = [x for x, _ in res]
    check('carte pleine : le 2e ajout rend E_FULLC, la fermeture réussit', r[:3] == [0, 0, 0] and r[3] == E_FULLC and r[4] == 0, str(r))
    rc, out, fat = audit('full', card, total)
    got = fat.read('NEUF.BIN')
    check('carte pleine : fsck et le fichier est un début de ce qu\'on voulait écrire', rc == 0 and 3000 <= len(got) < 20000 and got == data[:len(got)], f'rc={rc} {len(got)} octets {out[-200:]}')
    check('carte pleine : KEEP.BIN intact', fat.read('KEEP.BIN') == keep)
    # remplacer KEEP.BIN par un flux trop gros SANS fermer : l'ancien reste intact (des clusters sont perdus, pas de fichier abîmé)
    sess2, card2 = new_session(load_card(img, 0, False))
    res, _ = run_api(sess2, [(1, 'nm', 0, 0), (8, 0, 0, 0), (9, 'd1', 1, 20000)], data={'nm': cstr('keep.bin'), 'd1': chars(data)})
    check('carte pleine : l\'ajout échoue', res[2][0] == E_FULLC, str(res))
    path = 'build/st_full_noclose.img'
    dump_card(card2, path, 0, total)
    check('carte pleine, flux non fermé : l\'ancien KEEP.BIN est intact', fat_img.load(path).read('KEEP.BIN') == keep)


COPY_ASM = '''
.org 0x1000
.equ BUF,    0x3000
.equ V_W,    0x1F80
.equ V_N,    0x1F81
.equ V_ERR,  0x1F82
.equ V_P,    0x1F83
.equ V_K,    0x1F84
.equ BANK0R, 0xF060
.equ WIN0,   0xA000
        PUSH R7
        STV  R0, V_ERR, R3
        LLI  R1, 1
        LI   R2, n_src
        CALL api
        CALL chk
        LLI  R1, 6
        CALL api
        CALL chk
        STV  R0, V_W, R3
la:     LLI  R1, 7                  ; SD → RAM (mode 0, CHUNK mots)
        LI   R2, BUF
        LLI  R3, 0
        LI   R4, %(CHUNK)d
        CALL api
        TST  R1
        BNE  la_err
        TST  R2
        BEQ  la_done
        STV  R2, V_N, R3
        CALL setwin_w               ; BANK0 = W >> 13, R4 = 0xA000 + (W & 0x1FFF)
        LI   R5, BUF
        LDV  R3, V_N
lc:     LW   R1, 0(R5)              ; RAM → SDRAM par la fenêtre 0
        SW   R1, 0(R4)
        ADDI R5, R5, 1
        ADDI R4, R4, 1
        ADDI R3, R3, -1
        BNE  lc
        LDV  R1, V_W
        LDV  R2, V_N
        ADD  R1, R1, R2
        STV  R1, V_W, R2
        J    la
la_err: STV  R1, V_ERR, R3
la_done:
        LLI  R1, 1
        LI   R2, n_dst
        CALL api
        CALL chk
        LLI  R1, 8
        CALL api
        CALL chk
        STV  R0, V_P, R3
        LI   R1, %(NFULL)d
        STV  R1, V_K, R3
lb:     LDV  R1, V_K
        TST  R1
        BEQ  lb_tail
        LI   R1, %(CHUNK)d
        CALL sdr2buf
        LLI  R1, 9
        LI   R2, BUF
        LLI  R3, 0
        LI   R4, %(CHUNKB)d
        CALL api
        CALL chk
        LDV  R1, V_K
        ADDI R1, R1, -1
        STV  R1, V_K, R2
        J    lb
lb_tail:
        LI   R1, %(TAILB)d
        TST  R1
        BEQ  lb_close
        LI   R1, %(TAILW)d
        CALL sdr2buf
        LLI  R1, 9
        LI   R2, BUF
        LLI  R3, 0
        LI   R4, %(TAILB)d
        CALL api
        CALL chk
lb_close:
        LLI  R1, 10
        CALL api
        CALL chk
        POP  R7
        RET

api:    PUSH R7
        LLI  R5, 0x15
        JALR R7, R5, 0
        POP  R7
        RET
chk:    TST  R1                     ; garde le premier code d'erreur
        BEQ  chk_r
        LDV  R2, V_ERR
        TST  R2
        BNE  chk_r
        STV  R1, V_ERR, R2
chk_r:  RET

; BANK0 = V_W >> 13 ; R4 = 0xA000 + (V_W & 0x1FFF)
setwin_w:
        LDV  R1, V_W
        LLI  R2, 13
        SRL  R3, R1, R2
        LI   R2, BANK0R
        SW   R3, 0(R2)
        LI   R2, 0x1FFF
        AND  R1, R1, R2
        LI   R2, WIN0
        ADD  R4, R1, R2
        RET

; R1 = nombre de mots : SDRAM (à partir du mot V_P) → BUF ; V_P += R1
sdr2buf:
        PUSH R7
        STV  R1, V_N, R3
        LDV  R1, V_P
        LLI  R2, 13
        SRL  R3, R1, R2
        LI   R2, BANK0R
        SW   R3, 0(R2)
        LI   R2, 0x1FFF
        AND  R1, R1, R2
        LI   R2, WIN0
        ADD  R4, R1, R2
        LI   R5, BUF
        LDV  R3, V_N
sb_l:   LW   R1, 0(R4)
        SW   R1, 0(R5)
        ADDI R4, R4, 1
        ADDI R5, R5, 1
        ADDI R3, R3, -1
        BNE  sb_l
        LDV  R1, V_P
        LDV  R2, V_N
        ADD  R1, R1, R2
        STV  R1, V_P, R2
        POP  R7
        RET
n_src:  .string "GROS.BIN"
n_dst:  .string "COPIE.BIN"
'''


def t_copie(sizes=(100 * 1024, 100001)):
    print('== copie carte → SDRAM → nouveau fichier (critère de M6)')
    for S in sizes:
        for spc in (8,):
            data = pseudo(S, 77)
            sess, card, total = fresh(f'copie{spc}_{S}', spc, {'GROS.BIN': data}, size_mb=64)
            cpu = sess.cpu
            chunk = 2048
            text = COPY_ASM % dict(CHUNK=chunk, CHUNKB=2 * chunk, NFULL=S // (2 * chunk), TAILB=S % (2 * chunk), TAILW=((S % (2 * chunk)) + 1) // 2)
            mem = Asm(asmpp.expand(text)).assemble()
            for a, w in mem.items():
                cpu.mem[a] = w & 0xFFFF
            t0 = time.time()
            c0, n0 = cpu.cycles, len(cpu.history)
            sess.line('g 1000', max_instr=600_000_000)
            dt = time.time() - t0
            err = cpu.mem[0x1F82]
            words = cpu.mem[0x1F80]
            check(f'{S} octets, spc={spc} : aucune erreur d\'API', err == 0, f'code {err:04X}')
            check(f'{S} octets : {(S + 1) // 2} mots passés par la SDRAM', words == (S + 1) // 2, str(words))
            sd = cpu.sdram_dump(0, (S + 1) // 2)
            check(f'{S} octets : le contenu de la SDRAM est celui du fichier', packed(sd, S) == data)
            rc, out, fat = audit(f'copie{spc}_{S}', card, total)
            check(f'{S} octets : fsck.fat ne trouve rien', rc == 0, out)
            got = fat.read('COPIE.BIN')
            check(f'{S} octets : COPIE.BIN identique à GROS.BIN', got == data and fat.read('GROS.BIN') == data, f'{len(got)} octets')
            ms = (cpu.cycles - c0) * 1000 / 25.2e6
            print(f'      durée simulée : {ms:.0f} ms à 25,2 MHz (calcul : {dt:.0f} s)')


def t_exemple():
    print('== exemples/copiesd.asm (le programme à lancer sur la carte)')
    root = os.path.join(os.path.dirname(__file__), '..')
    text = open(os.path.join(root, 'exemples', 'copiesd.asm'), encoding='utf-8').read()
    mem = Asm(asmpp.expand(text)).assemble()
    for S, fault, want in ((100001, False, 'RESULTAT : OK'), (102400, True, 'RESULTAT : ECHEC'), (131072, False, 'moins de 128 Ko'),
                           (4096, False, 'RESULTAT : OK'), (1, False, 'RESULTAT : OK'), (0, False, 'RESULTAT : OK')):
        data = pseudo(S, 11)
        sess, card, total = fresh(f'ex{S}', 8, {'GROS.BIN': data}, size_mb=64)
        cpu = sess.cpu
        for a, w in mem.items():
            cpu.mem[a] = w & 0xFFFF
        if fault:                                   # un mot de la SDRAM relu faux (bit 3 collé à 0) : la vérification doit le voir
            orig = cpu.sdram_get
            cpu.sdram_get = lambda a, o=orig: o(a) & ~0x0008 if a == 5000 else o(a)
        out = sess.line('g 1100', max_instr=900_000_000)
        check(f'copiesd.asm, {S} octets{", mot 5000 de la SDRAM faux" if fault else ""} : « {want} »', want in out, out[-300:])
        if want == 'RESULTAT : OK':
            rc, o, fat = audit(f'ex{S}', card, total)
            check(f'copiesd.asm, {S} octets : fsck et COPIE.BIN identique', rc == 0 and fat.read('COPIE.BIN') == data, o)

def t_bkmt():
    print('== commandes BK et MT')
    sess, card, total = fresh('bkmt', 1)
    out = sess.line('bk')
    check('bk : affiche BANK0=0000 BANK1=0001', 'BANK0=0000 BANK1=0001' in out, out)
    out = sess.line('bk 5')
    check('bk 5 : BANK0 seul', 'BANK0=0005 BANK1=0001' in out and sess.cpu.bank == [5, 1], out)
    out = sess.line('bk 1FF 100')
    check('bk 1FF 100 : les deux', 'BANK0=01FF BANK1=0100' in out and sess.cpu.bank == [0x1FF, 0x100], out)
    out = sess.line('bk 200')
    check('bk 200 : refusé (9 bits)', out.strip().endswith('?\n>'.strip()) or '?' in out, out)
    check('bk 200 : rien n\'a changé', sess.cpu.bank == [0x1FF, 0x100], str(sess.cpu.bank))
    out = sess.line('bk zz')
    check('bk zz : refusé', 'BANK0' not in out and '?' in out, out)
    out = sess.line('bk 4 zz')
    check('bk 4 zz : refusé, BANK0 déjà changée est conservée seulement si le 1er nombre était bon', '?' in out, out)
    sess.line('bk 1FF 100')
    out = sess.line('BK 3 4')
    check('BK en majuscules', 'BANK0=0003 BANK1=0004' in out, out)
    sess.cpu.sdram_set(0, 0x1234)
    out = sess.line('mt 3 0')
    check('mt 3 0 : OK', 'MT : OK' in out and 'ECHEC' not in out, out)
    check('mt : BANK0 et BANK1 remis comme avant', sess.cpu.bank == [3, 4], str(sess.cpu.bank))
    check('mt : la SDRAM a été écrite (banque 0, mot 0 = motif)', sess.cpu.sdram_get(0) == 0 ^ 0, hex(sess.cpu.sdram_get(0)))
    check('mt : banque 2, mot 5 = 5 XOR (2 × 0x9E37)', sess.cpu.sdram_get(2 * 8192 + 5) == (5 ^ ((2 * 0x9E37) & 0xFFFF)), hex(sess.cpu.sdram_get(2 * 8192 + 5)))
    check('mt : les banques au-delà de n ne sont pas touchées', sess.cpu.sdram_get(3 * 8192 + 5) == sess.cpu.sdram_fill)
    for arg in ('0', '201', 'zz'):
        out = sess.line('mt ' + arg + ' 0')
        check(f'mt {arg} : refusé', '?' in out and 'MT :' not in out, out)
    # pannes : un bit collé dans une banque ; une banque repliée sur une autre (adresse non décodée)
    cpu = sess.cpu
    orig = cpu.sdram_get
    cpu.sdram_get = lambda a: (orig(a) & ~0x0008) if ((a >> 13) == 1 and (a & 1)) else orig(a)
    out = sess.line('mt 3 0')
    check('mt : bit collé détecté (ECHEC, erreurs : 1000, 4 lignes ERR)', 'ECHEC, erreurs : 1000' in out and out.count('ERR banque 0001') == 4, out)
    check('mt : même en échec, les banques sont remises', cpu.bank == [3, 4])
    cpu.sdram_get = orig
    orig_set = cpu.sdram_set
    def repli(a, v):
        orig_set(a & ~(1 << 14) if (a >> 13) & 2 else a, v)        # banque 2 → écrit dans la banque 0
    # (on simule le repli en modifiant l'accès par les fenêtres)
    real_write = cpu.write
    def write(a, v, _w=real_write):
        a &= 0xFFFF
        if 0xA000 <= a < 0xE000 and cpu.bank[(a >> 14) & 1] == 2:
            save = cpu.bank[(a >> 14) & 1]
            cpu.bank[(a >> 14) & 1] = 0
            _w(a, v)
            cpu.bank[(a >> 14) & 1] = save
        else:
            _w(a, v)
    cpu.write = write
    out = sess.line('mt 4 0')
    check('mt : banque repliée sur une autre détectée', 'ECHEC' in out and 'ERR banque' in out, out)
    cpu.write = real_write
    t0 = cpu.cycles
    out = sess.line('mt 1 1')
    ms = (cpu.cycles - t0) * 1000 / 25.2e6
    check('mt 1 1 : une pause de 1 s (au moins 1000 ms simulées)', 'MT : OK' in out and ms >= 1000, f'{ms:.0f} ms ; {out}')


if __name__ == '__main__':
    todo = sys.argv[1:] or ['lecture', 'ecriture', 'melange', 'pleine', 'copie', 'exemple', 'bkmt']
    os.makedirs('build', exist_ok=True)
    for t in todo:
        {'lecture': t_lecture, 'ecriture': t_ecriture, 'melange': t_melange, 'pleine': t_pleine, 'copie': t_copie, 'exemple': t_exemple, 'bkmt': t_bkmt}[t]()
    print(f'ECHECS : {FAIL}')
    sys.exit(1 if FAIL else 0)
