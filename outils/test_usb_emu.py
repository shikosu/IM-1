#!/usr/bin/env python3
"""Etape 7 (rapport 15 §19) : exemples/usb.asm (ls et cp /usb/... /sd/...) dans l'emulateur, avec une cle USB emulee (DiskKey, registres DSK_*
de la carte E/S) et la carte SD emulee du moniteur. La cle est un vrai FAT32 (mkfs.fat, mtools, fat_img) place derriere un MBR (type 0C, debut au
secteur 32 comme sur la cle de Teo). On verifie : ls, copies octet par octet (tailles limites, plusieurs tailles de cluster, fichier fragmente,
noms longs), fsck.fat de la SD apres copie, erreurs (fichier absent, dossier, cle absente, cle retiree en pleine copie, secteur en erreur),
retour au moniteur. Etape 8 (rapport 15 §20) : `cp /sd/NOM /usb/NOM` (ecriture sur la cle) : tailles limites, tailles de cluster, FAT fragmentee,
fichier existant refuse, dossier racine plein, cle pleine, cle protegee / en erreur / retiree, fsck.fat + mcopy de la cle, SD intacte.
Etape 8, injection d'erreurs (ecrire_inj) : on balaie la n-ieme ecriture sur la cle, pour tous les n d'une copie de 3 clusters, avec une erreur
« ecriture refusee » ou « ecriture faite mais erreur rendue », une fois ou en permanence, et on juge l'etat de la cle apres coup.
Usage : python3 outils/test_usb_emu.py [ls] [cp] [tailles] [erreurs] [ecrire] [ecrire_err] [ecrire_inj] [ecrire_plus] [natif]   (tout par defaut)"""
import os, sys, random, struct, subprocess
sys.path.insert(0, os.path.dirname(__file__))
from fs_test_util import make_image, load_card, dump_card, new_session, fsck
import fat_img, im1emu, asmpp
from im1asm import Asm

FAIL = 0
ROOT = os.path.join(os.path.dirname(__file__), '..')


def check(name, cond, info=''):
    global FAIL
    print(('OK    ' if cond else 'ECHEC '), name, '' if cond else info)
    if not cond:
        FAIL += 1


def pseudo(n, seed):
    r = random.Random(seed)
    return bytes(r.choice([13, 10, 0, 255, 32]) if r.random() < 0.12 else r.randrange(256) for _ in range(n))


PROG = None


def program():
    global PROG
    if PROG is None:
        text = open(os.path.join(ROOT, 'exemples', 'usb.asm'), encoding='utf-8').read()
        PROG = Asm(asmpp.expand(text)).assemble()
    return PROG


def make_key(tag, files, spc=8, size_mb=40, frag=None, lfn=None, subdirs=(), offset=32):
    """cle : MBR + FAT32. files : dict nom -> octets (contigus) ; frag : dict nom -> octets (clusters entrelaces avec d'autres) ;
    lfn : liste de noms longs copies par mcopy ; subdirs : dossiers a creer"""
    img = f'build/usb_{tag}.img'
    make_image(img, size_mb=size_mb, spc=spc)
    for d in subdirs:
        subprocess.run(['mmd', '-i', img, '::' + d], check=True)
    for name, data in (lfn or {}).items():
        tmp = f'build/usb_tmp_{tag}'
        open(tmp, 'wb').write(data)
        subprocess.run(['mcopy', '-i', img, tmp, '::' + name], check=True)
        os.unlink(tmp)
    f = fat_img.load(img)
    for name, data in (files or {}).items():
        f.put(name, data)
    if frag:
        # fichiers fragmentes : on prend des clusters libres pris un sur deux, dans le desordre, pour chaque fichier
        for name, data in frag.items():
            need = (len(data) + f.spc * 512 - 1) // (f.spc * 512)
            free = f.free_clusters()
            cl = free[0:2 * need:2][::-1] if len(free) >= 2 * need else free[:need]
            f.invalidate_fsinfo()
            for i, c in enumerate(cl):
                f.set(c, cl[i + 1] if i + 1 < len(cl) else 0x0FFFFFFF)
                chunk = data[i * f.spc * 512:(i + 1) * f.spc * 512]
                o = f.clu_off(c)
                f.d[o:o + f.spc * 512] = chunk.ljust(f.spc * 512, b'\0')
            n8, _, e3 = name.upper().partition('.')
            for c in f.chain(f.root):
                base = f.clu_off(c)
                done = False
                for i in range(f.spc * 16):
                    o = base + 32 * i
                    if f.d[o] in (0, 0xE5):
                        ent = bytearray(32)
                        ent[0:8] = n8.ljust(8).encode()
                        ent[8:11] = e3.ljust(3).encode()
                        ent[11] = 0x20
                        struct.pack_into('<H', ent, 20, cl[0] >> 16)
                        struct.pack_into('<H', ent, 26, cl[0] & 0xFFFF)
                        struct.pack_into('<I', ent, 28, len(data))
                        f.d[o:o + 32] = ent
                        done = True
                        break
                if done:
                    break
    fat_img.save(f, img)
    body = open(img, 'rb').read()
    total = len(body) // 512
    mbr = bytearray(offset * 512)
    e = bytearray(16)
    e[0] = 0x00
    e[4] = 0x0C
    struct.pack_into('<II', e, 8, offset, total)
    mbr[446:462] = e
    mbr[510:512] = b'\x55\xaa'
    return bytes(mbr) + body, img


def fresh(tag, key_image, sd_files=None, sd_spc=8, sd_mb=64, latency=3000):
    sd = f'build/usbsd_{tag}.img'
    make_image(sd, size_mb=sd_mb, spc=sd_spc)
    f = fat_img.load(sd)
    for name, data in (sd_files or {}).items():
        f.put(name, data)
    fat_img.save(f, sd)
    sess, card = new_session(load_card(sd, 0, False))
    cpu = sess.cpu
    for a, w in program().items():
        cpu.mem[a] = w & 0xFFFF
    cpu.key = im1emu.DiskKey(key_image, latency=latency)
    return sess, card, sd_mb * 2048


def start(sess):
    out = sess.line('g 1100', max_instr=300_000_000)
    return out


def cmd(sess, text, maxi=2_000_000_000):
    return sess.line(text, max_instr=maxi)


def sd_after(tag, card, total):
    path = f'build/usbsd_{tag}_after.img'
    dump_card(card, path, 0, total)
    rc, out = fsck(path)
    return rc, out, fat_img.load(path)


def t_ls():
    print('== ls')
    files = {'A.BIN': pseudo(5000, 1), 'B.TXT': b'x', 'VIDE.DAT': b'', 'GROS.BIN': pseudo(70000, 2)}
    img, _ = make_key('ls', files, spc=8, lfn={'Long File Name.txt': pseudo(33, 3)}, subdirs=('SUB',))
    sess, card, total = fresh('ls', img, sd_files={'SDFILE.TXT': b'abc'})
    out = start(sess)
    check('titre et invite', 'USB :' in out and out.rstrip().endswith('usb>'), out)
    out = cmd(sess, 'ls')
    for want in ('A.BIN', '5000', 'B.TXT', 'VIDE.DAT', 'GROS.BIN', '70000', 'SUB', '<DIR>', 'LONGFI~1.TXT'):
        check(f'ls montre {want}', want in out, out)
    check('ls : VIDE.DAT a pour taille 0', any(l.startswith('VIDE.DAT') and l.rstrip().endswith('0') for l in out.split('\n')), out)
    check('ls : seulement des fichiers de la racine (pas de morceaux de nom long)', out.count('\n') <= 9, out)
    out = cmd(sess, 'LS')
    check('LS en majuscules', 'A.BIN' in out, out)
    out = cmd(sess, 'ls')
    check('ls une 2e fois (remontage)', 'GROS.BIN' in out, out)
    out = cmd(sess, 'abc')
    check('commande inconnue', 'commande inconnue' in out, out)
    out = cmd(sess, '?')
    check('aide', 'cp /usb/NOM' in out, out)
    out = cmd(sess, '')
    check('ligne vide', out.strip() == 'usb>' or out.strip() == '', repr(out))
    cmd(sess, 'q')
    sess.wait_prompt()
    out = sess.line('ls')                              # le moniteur est revenu et sa carte SD est intacte
    check('apres q : le moniteur fonctionne et sa carte SD est lisible (ls du moniteur montre SDFILE.TXT)', 'SDFILE.TXT' in out and 'A.BIN' not in out, out)


def t_cp():
    print('== cp')
    data = {'A.BIN': pseudo(5000, 11), 'B.TXT': b'hello', 'GROS.BIN': pseudo(100001, 12)}
    img, _ = make_key('cp', data, spc=8)
    sess, card, total = fresh('cp', img)
    start(sess)
    out = cmd(sess, 'cp /usb/A.BIN /sd/A.BIN')
    check('cp A.BIN : OK', 'OK : 5000 octets copies et verifies' in out, out)
    out = cmd(sess, 'cp /usb/B.TXT')
    check('cp B.TXT (nom SD par defaut) : OK', 'OK : 5 octets' in out, out)
    out = cmd(sess, 'cp /usb/B.TXT /sd/AUTRE.TXT')
    check('cp B.TXT /sd/AUTRE.TXT : OK', 'OK : 5 octets' in out, out)
    out = cmd(sess, 'CP /USB/gros.bin /SD/grosse.bin')
    check('cp en majuscules/minuscules, 100001 octets : OK', 'OK : 100001 octets' in out, out)
    cmd(sess, 'q')
    sess.wait_prompt()
    rc, o, fat = sd_after('cp', card, total)
    check('fsck.fat de la SD', rc == 0, o)
    check('A.BIN identique', fat.read('A.BIN') == data['A.BIN'])
    check('B.TXT identique', fat.read('B.TXT') == b'hello')
    check('AUTRE.TXT identique', fat.read('AUTRE.TXT') == b'hello')
    check('GROSSE.BIN identique (100001 octets)', fat.read('GROSSE.BIN') == data['GROS.BIN'])


def t_tailles():
    print('== tailles et clusters')
    sizes = [0, 1, 2, 511, 512, 513, 1023, 1024, 4095, 4096, 4097, 8192, 8193, 20000]
    for spc in (1, 8, 32):
        files = {f'F{n}.BIN': pseudo(n, 100 + n) for n in sizes}
        frag = {'FRAG.BIN': pseudo(30000, 5)}
        img, _ = make_key(f'sz{spc}', files, spc=spc, frag=frag, size_mb=64 if spc == 32 else 40)
        sess, card, total = fresh(f'sz{spc}', img, sd_spc=spc)
        start(sess)
        bad = []
        for n in sizes + ['FRAG']:
            name = f'F{n}.BIN' if n != 'FRAG' else 'FRAG.BIN'
            want = len(files[name]) if n != 'FRAG' else 30000
            out = cmd(sess, f'cp /usb/{name} /sd/{name}')
            if f'OK : {want} octets' not in out:
                bad.append((name, out[-200:]))
        check(f'spc={spc} : {len(sizes) + 1} copies OK', not bad, str(bad))
        cmd(sess, 'q')
        sess.wait_prompt()
        rc, o, fat = sd_after(f'sz{spc}', card, total)
        check(f'spc={spc} : fsck.fat', rc == 0, o)
        ok = all(fat.read(f'F{n}.BIN') == files[f'F{n}.BIN'] for n in sizes) and fat.read('FRAG.BIN') == frag['FRAG.BIN']
        check(f'spc={spc} : tous les fichiers identiques (dont le fichier fragmente)', ok)
        reads = sess.cpu.key.reads
        check(f'spc={spc} : le MBR et le secteur de demarrage sont relus a chaque commande, jamais d\'ecriture', 0 in reads and 32 in reads)


def t_erreurs():
    print('== erreurs')
    data = {'A.BIN': pseudo(30000, 21), 'B.TXT': b'ok'}
    img, _ = make_key('err', data, spc=8, subdirs=('DOSSIER',))
    sess, card, total = fresh('err', img)
    start(sess)
    out = cmd(sess, 'cp /usb/NOPE.BIN /sd/NOPE.BIN')
    check('fichier absent', 'fichier introuvable' in out, out)
    out = cmd(sess, 'cp /usb/DOSSIER /sd/DOSSIER')
    check('un dossier', "c'est un dossier" in out, out)
    out = cmd(sess, 'cp /sd/A.BIN /usb/A.BIN')
    check('sens SD -> cle : source absente de la SD', 'fichier introuvable' in out, out)
    out = cmd(sess, 'cp A.BIN B.BIN')
    check('syntaxe', 'syntaxe' in out, out)
    out = cmd(sess, 'cp /usb/A.BIN /usb/A.BIN')
    check('destination /usb refusee', 'syntaxe' in out, out)
    out = cmd(sess, 'cp /usb/A*B.BIN /sd/X.BIN')
    check('nom invalide (source)', 'nom invalide' in out, out)
    out = cmd(sess, 'cp /usb/B.TXT /sd/X*.TXT')
    check('nom invalide (destination)', 'nom invalide' in out, out)
    # cle absente
    sess.cpu.key.present = False
    out = cmd(sess, 'ls')
    check('ls sans cle : « cle : absente ou pas prete »', 'cle : absente ou pas prete' in out, out)
    out = cmd(sess, 'cp /usb/A.BIN /sd/A.BIN')
    check('cp sans cle', 'cle : absente ou pas prete' in out, out)
    sess.cpu.key.present = True
    out = cmd(sess, 'ls')
    check('cle rebranchee : ls refonctionne', 'A.BIN' in out, out)
    # secteur en erreur au milieu du fichier : A.BIN est a partir du cluster 3 ; on fait echouer un secteur de ses donnees
    fat = fat_img.Fat(bytearray(img[32 * 512:]))
    ent = [e for e in fat.root_entries() if e[0] == 'A.BIN'][0]
    first = fat.data0 + (ent[1] - 2) * fat.spc + 32 + 3        # 4e secteur du fichier
    sess.cpu.key.fail[first] = 0x0305
    out = cmd(sess, 'cp /usb/A.BIN /sd/PARTIEL.BIN')
    check('secteur en erreur : message cle + fichier SD incomplet', 'cle : erreur SCSI' in out and 'incomplet' in out, out)
    del sess.cpu.key.fail[first]
    # cle debranchee pendant une copie : le 3e secteur du fichier repond « cle retiree »
    sess.cpu.key.fail[first - 1] = 0x0002
    out = cmd(sess, 'cp /usb/A.BIN /sd/PARTIEL.BIN')
    check('cle retiree en pleine copie', 'retiree pendant' in out and 'incomplet' in out, out)
    del sess.cpu.key.fail[first - 1]
    out = cmd(sess, 'cp /usb/A.BIN /sd/PARTIEL.BIN')
    check('apres l\'incident : la copie reussit et remplace le fichier incomplet', 'OK : 30000' in out, out)
    cmd(sess, 'q')
    sess.wait_prompt()
    rc, o, fatsd = sd_after('err', card, total)
    check('fsck.fat apres les incidents', rc == 0, o)
    check('PARTIEL.BIN final = A.BIN', fatsd.read('PARTIEL.BIN') == data['A.BIN'])


def key_after(tag, sess, offset=32):
    """ecrit l'image de la cle (apres les ecritures du CPU) et rend (fsck rc, sortie, chemin de l'image de la partition)"""
    key = sess.cpu.key
    path = f'build/usbkey_{tag}_after.img'
    open(path, 'wb').write(bytes(key.image[offset * 512:]))
    rc, out = fsck(path)
    return rc, out, path


def t_ecrire():
    print('== ecriture sur la cle (cp /sd/X /usb/X)')
    ALL = [0, 1, 2, 3, 511, 512, 513, 1023, 1024, 4095, 4096, 4097, 8192, 8193, 20000]
    for spc in (1, 8, 32):
        sizes = ALL if spc != 1 else [0, 1, 511, 512, 513, 4097, 8193, 20000]    # spc=1 : la racine (1 secteur) ne tient que 16 entrees
        sd_files = {f'F{n}.BIN': pseudo(n, 300 + n) for n in sizes}
        sd_files['SRC.TXT'] = b'hello world'
        img, _ = make_key(f'w{spc}', {'DEJA.BIN': b'ancien contenu'}, spc=spc, size_mb=64 if spc == 32 else 40, lfn={'Un nom long.txt': b'abc'})
        sess, card, total = fresh(f'w{spc}', img, sd_files=sd_files, sd_spc=8)
        start(sess)
        bad = []
        for n in sizes:
            name = f'F{n}.BIN'
            out = cmd(sess, f'cp /sd/{name} /usb/{name}')
            if f'OK : {n} octets' not in out:
                bad.append((name, out[-300:]))
        check(f'spc={spc} : {len(sizes)} copies SD -> cle OK', not bad, str(bad))
        out = cmd(sess, 'cp /sd/SRC.TXT /usb/AUTRE.TXT')
        check(f'spc={spc} : nom different sur la cle', 'OK : 11 octets' in out, out)
        out = cmd(sess, 'cp /sd/SRC.TXT')
        check(f'spc={spc} : sans destination : meme nom sur la cle', 'OK : 11 octets' in out, out)
        out = cmd(sess, 'cp /sd/SRC.TXT /usb/AUTRE.TXT')
        check(f'spc={spc} : fichier deja sur la cle : refuse', 'existe deja' in out, out)
        out = cmd(sess, 'cp /sd/F1.BIN /usb/DEJA.BIN')
        check(f'spc={spc} : fichier DEJA.BIN (ancien) refuse', 'existe deja' in out, out)
        out = cmd(sess, 'ls')
        check(f'spc={spc} : ls de la cle montre les nouveaux fichiers', all(f'F{n}.BIN' in out for n in (1, 512, 20000)) and 'AUTRE.TXT' in out, out)
        cmd(sess, 'q')
        sess.wait_prompt()
        rc, o, path = key_after(f'w{spc}', sess)
        check(f'spc={spc} : fsck.fat de la cle apres ecriture', rc == 0, o)
        ok, badn = True, []
        for n in sizes:
            rc2, got = fs_mcat(path, f'F{n}.BIN')
            if rc2 != 0 or got != sd_files[f'F{n}.BIN']:
                ok = False
                badn.append(n)
        check(f'spc={spc} : tous les fichiers relus par mtools sont identiques', ok, str(badn))
        rc2, got = fs_mcat(path, 'SRC.TXT')
        check(f'spc={spc} : SRC.TXT (sans destination) identique', rc2 == 0 and got == b'hello world')
        rc2, got = fs_mcat(path, 'AUTRE.TXT')
        check(f'spc={spc} : AUTRE.TXT identique', rc2 == 0 and got == b'hello world')
        rc2, got = fs_mcat(path, 'DEJA.BIN')
        check(f'spc={spc} : DEJA.BIN (existant) intact', rc2 == 0 and got == b'ancien contenu')
        rc2, got = fs_mcat(path, 'Un nom long.txt')
        check(f'spc={spc} : le fichier a nom long deja present est intact', rc2 == 0 and got == b'abc')
        k = sess.cpu.key
        check(f'spc={spc} : le MBR (secteur 0) et le secteur de demarrage ne sont jamais ecrits', 0 not in k.writes and 32 not in k.writes)
        rc, o, fatsd = sd_after(f'w{spc}', card, total)
        check(f'spc={spc} : la SD est intacte (fsck.fat, fichiers identiques)', rc == 0 and fatsd.read('F4097.BIN') == sd_files['F4097.BIN'], o)


def fs_mcat(img, name):
    r = subprocess.run(['mcopy', '-i', img, '::' + name, '-'], capture_output=True)
    return r.returncode, r.stdout


def t_ecrire_err():
    print('== ecriture : cas limites et erreurs')
    big = pseudo(30000, 41)
    # (a) FAT fragmentee : des clusters libres un sur deux
    files = {f'X{i}.BIN': pseudo(5000, 50 + i) for i in range(8)}
    img, _ = make_key('we_frag', files, spc=1, size_mb=40)
    # on libere un cluster sur deux dans la FAT en supprimant des fichiers via mtools
    kpart = img[32 * 512:]
    tmp = 'build/usbkey_we_frag_pre.img'
    open(tmp, 'wb').write(kpart)
    for i in (1, 3, 5, 7):
        subprocess.run(['mdel', '-i', tmp, f'::X{i}.BIN'], check=True)
    img = img[:32 * 512] + open(tmp, 'rb').read()
    sess, card, total = fresh('we_frag', img, sd_files={'BIG.BIN': big}, sd_spc=1)
    start(sess)
    out = cmd(sess, 'cp /sd/BIG.BIN /usb/BIG.BIN')
    check('FAT fragmentee (trous de 5000 octets) : copie OK', 'OK : 30000 octets' in out, out)
    cmd(sess, 'q')
    sess.wait_prompt()
    rc, o, path = key_after('we_frag', sess)
    rc2, got = fs_mcat(path, 'BIG.BIN')
    check('fragmentee : fsck.fat OK et contenu identique', rc == 0 and rc2 == 0 and got == big, o)
    rc2, got = fs_mcat(path, 'X0.BIN')
    check('fragmentee : les fichiers voisins sont intacts', rc2 == 0 and got == files['X0.BIN'])

    # (b) erreurs de nom, source absente, dossier
    img, _ = make_key('we_err', {'A.BIN': b'a'}, spc=8)
    sess, card, total = fresh('we_err', img, sd_files={'S.BIN': pseudo(9000, 7), 'T.BIN': b't'})
    start(sess)
    out = cmd(sess, 'cp /sd/NOPE.BIN /usb/NOPE.BIN')
    check('source absente de la SD', 'fichier introuvable' in out, out)
    out = cmd(sess, 'cp /sd/S*.BIN /usb/X.BIN')
    check('nom invalide (source)', 'nom invalide' in out, out)
    out = cmd(sess, 'cp /sd/T.BIN /usb/X*.BIN')
    check('nom invalide (destination)', 'nom invalide' in out, out)
    out = cmd(sess, 'cp /sd/T.BIN /sd/U.BIN')
    check('destination /sd refusee', 'syntaxe' in out, out)
    out = cmd(sess, 'cp /sd/T.BIN /usb/A.BIN')
    check('cp sur un nom existant de la cle : refuse', 'existe deja' in out, out)
    k = sess.cpu.key
    n0 = len(k.writes)
    check('le refus n\'ecrit rien sur la cle', n0 == 0, str(k.writes))
    # (c) cle protegee en ecriture
    k.wfail = {lba: 0x0705 for lba in range(k.size)}
    out = cmd(sess, 'cp /sd/S.BIN /usb/S.BIN')
    check('cle protegee en ecriture : message clair', 'protegee en ecriture' in out, out)
    out = cmd(sess, 'ls')
    check('apres l\'echec : S.BIN n\'est PAS dans le dossier de la cle', 'S.BIN' not in out and 'A.BIN' in out, out)
    # (d) la protection est levee : la meme copie reussit (les erreurs d'ecriture a un secteur precis, une fois ou en permanence, sont balayees par ecrire_inj)
    k.wfail = {}
    out = cmd(sess, 'cp /sd/S.BIN /usb/S.BIN')
    check('apres l\'incident : la copie reussit', 'OK : 9000' in out, out)
    # (e) cle retiree
    k.present = False
    out = cmd(sess, 'cp /sd/T.BIN /usb/T.BIN')
    check('cle absente : message clair', 'cle : absente ou pas prete' in out, out)
    k.present = True
    # (f) etat final de la cle apres tous ces incidents
    cmd(sess, 'q')
    sess.wait_prompt()
    rc, o, path = key_after('we_err', sess)
    rc2, got = fs_mcat(path, 'S.BIN')
    check('apres les incidents : fsck.fat OK, S.BIN identique, A.BIN intact', rc == 0 and rc2 == 0 and got == pseudo(9000, 7) and fs_mcat(path, 'A.BIN')[1] == b'a', o)

    # (g) erreur d'ecriture en cours de copie : rien dans le dossier, clusters liberes (fsck propre)
    img, _ = make_key('we_mid', {'A.BIN': b'a'}, spc=1)
    sess, card, total = fresh('we_mid', img, sd_files={'M.BIN': pseudo(20000, 9)}, sd_spc=1)
    k = sess.cpu.key
    fat0 = fat_img.Fat(bytearray(img[32 * 512:]))
    d0 = fat0.data0
    # le 8e cluster de donnees libre commence ici : 0x0305 sur un secteur de donnees du fichier en cours d'ecriture
    free = fat0.free_clusters()
    k.wfail = {32 + d0 + (free[6] - 2): 0x0305}
    start(sess)
    out = cmd(sess, 'cp /sd/M.BIN /usb/M.BIN')
    check('erreur d\'ecriture en cours de copie : message + copie annulee', 'cle : erreur SCSI' in out and 'copie annulee' in out, out)
    out = cmd(sess, 'ls')
    check('rien dans le dossier de la cle', 'M.BIN' not in out, out)
    k.wfail = {}
    out = cmd(sess, 'cp /sd/M.BIN /usb/M.BIN')
    check('nouvel essai : OK', 'OK : 20000' in out, out)
    cmd(sess, 'q')
    sess.wait_prompt()
    rc, o, path = key_after('we_mid', sess)
    rc2, got = fs_mcat(path, 'M.BIN')
    check('fsck.fat propre apres l\'echec et le 2e essai, M.BIN identique', rc == 0 and rc2 == 0 and got == pseudo(20000, 9), o)

    # (h) dossier racine plein (cluster de 1 secteur = 16 entrees)
    names = {f'R{i}.TXT': b'x' for i in range(15)}
    img, _ = make_key('we_root', names, spc=1)
    sess, card, total = fresh('we_root', img, sd_files={'Z.TXT': b'zz'}, sd_spc=1)
    start(sess)
    out = cmd(sess, 'cp /sd/Z.TXT /usb/Z.TXT')
    check('dossier racine plein : message, rien d\'ecrit', 'repertoire plein' in out and 'OK :' not in out, out)
    cmd(sess, 'q')
    sess.wait_prompt()
    rc, o, path = key_after('we_root', sess)
    check('dossier plein : fsck.fat propre', rc == 0, o)


# ---------------------------------------------------------------------------------------------------------------------------------------
#  Injection d'erreurs sur les ECRITURES de la cle (DiskKey.winj) : balayage de la n-ieme ecriture
# ---------------------------------------------------------------------------------------------------------------------------------------
INJ = {}
INJ_DATA = pseudo(1300, 73)


def inj_base():
    """deux cles (clusters de 512 octets : une copie de 1300 octets = 3 clusters) et la SD, faites une seule fois :
    'plain' : FAT avec des trous (fichier fragmente) ; 'bord' : les 3 clusters neufs sont 127, 128, 129 : le lien 127 -> 128 change de secteur de FAT"""
    if INJ:
        return INJ
    files = {'A.BIN': pseudo(1200, 71), 'B.TXT': b'hello'}
    frag = {'FRAG.BIN': pseudo(2500, 72)}
    img, _ = make_key('inj', files, spc=1, size_mb=40, frag=frag, lfn={'Un nom long.txt': b'abc'})
    img2, _ = make_key('injb', files, spc=1, size_mb=40, lfn={'Un nom long.txt': b'abc'})
    body = bytearray(img2[32 * 512:])
    f = fat_img.Fat(body)
    f0 = f.free_clusters()[0]
    fill = pseudo((127 - f0) * 512, 74)
    f.put('FILL.BIN', fill)
    assert f.free_clusters()[0] == 127, f.free_clusters()[:3]
    sd = 'build/usbsd_inj.img'
    make_image(sd, size_mb=34, spc=1)
    g = fat_img.load(sd)
    g.put('SRC.BIN', INJ_DATA)
    fat_img.save(g, sd)
    INJ['key'] = {'plain': img, 'bord': img2[:32 * 512] + bytes(body)}
    INJ['sd'] = load_card(sd, 0, False)
    INJ['base'] = {'plain': {'A.BIN': files['A.BIN'], 'B.TXT': files['B.TXT'], 'FRAG.BIN': frag['FRAG.BIN']},
                   'bord': {'A.BIN': files['A.BIN'], 'B.TXT': files['B.TXT'], 'FILL.BIN': fill}}
    return INJ


def key_audit(image, base, new_name='NEW.BIN', new_data=INJ_DATA):
    """juge l'etat d'une cle (octets de la partition) : -> (problemes, new_present, new_ok)"""
    bad = []
    f = fat_img.Fat(bytearray(image))
    owner = {}
    try:
        ents = f.root_entries()
    except Exception as e:                                         # noqa
        return ['racine illisible : %s' % e], False, False
    roots = f.chain(f.root)
    for c in roots:
        owner[c] = '<racine>'
    present = ok = False
    for name, cl, size, _ in ents:
        seen, c, ch = set(), cl, []
        while 0 < cl and c < 0x0FFFFFF8:
            if c < 2 or c >= f.ncl + 2 or c in seen:
                bad.append(f'{name} : chaine invalide (cluster {c}, la chaine pointe vers un cluster LIBRE ou hors limites)')
                break
            if f.get(c) == 0:
                bad.append(f'{name} : le cluster {c} est LIBRE dans la FAT')
                break
            seen.add(c)
            ch.append(c)
            c = f.get(c)
        for c in ch:
            if c in owner:
                bad.append(f'clusters CROISES : {c} appartient a {owner[c]} et a {name}')
            owner[c] = name
        need = (size + 511) // 512
        if cl and len(ch) != need and not bad:
            bad.append(f'{name} : {len(ch)} clusters pour {size} octets')
        if name == new_name:
            present = True
            try:
                ok = f.read(name) == new_data
            except Exception:                                      # noqa
                ok = False
    for name, data in base.items():
        try:
            if f.read(name) != data:
                bad.append(f'{name} : contenu CHANGE')
        except Exception:                                          # noqa
            bad.append(f'{name} : fichier DISPARU')
    return bad, present, ok


def inj_case(arg):
    """une copie cp /sd/SRC.BIN /usb/NEW.BIN avec injection (arg = (cle, n, mode, err, perm, rdead, tag)) -> (etiquette, problemes, resume)
    mode : 'refuse' / 'done' = ecriture n refusee / faite mais erreur rendue ; 'lecture' = la lecture n echoue"""
    geom, n, mode, err, perm, rdead, tag = arg
    I = inj_base()
    label = f'{geom:5s} {"lecture" if mode == "lecture" else "ecriture"} n={-1 if n is None else n:2d} {mode:7s} err=0x{err:04X}' + (' permanent' if perm else '') + (' + cle illisible ensuite' if rdead else '')
    sess, card = new_session(dict(I['sd']))
    for a, w in program().items():
        sess.cpu.mem[a] = w & 0xFFFF
    k = sess.cpu.key = im1emu.DiskKey(I['key'][geom], latency=200)
    if n is not None and mode == 'lecture':
        k.rinj = {'n': n, 'err': err, 'perm': perm}
    elif n is not None:
        k.winj = {'n': n, 'mode': mode, 'err': err, 'perm': perm, 'rdead': rdead}
    start(sess)
    bad = []
    out = cmd(sess, 'cp /sd/SRC.BIN /usb/NEW.BIN')
    out = out.replace('INCERTAIN', 'incertain')
    nw1, nr1 = k.nw, k.nr
    res = 'OK' if f'OK : {len(INJ_DATA)} octets' in out else ('incertain' if 'incertain' in out else ('annulee' if 'copie annulee' in out else ('refus' if 'ERREUR' in out and 'copie ' not in out else ('verif' if 'ERREUR' in out else '?'))))
    sane = not perm and not rdead
    pb, present, ok = key_audit(bytes(k.image[32 * 512:]), I['base'][geom])
    bad += [('apres la 1re copie : ' + b) for b in pb]
    if 'aucune entree' in out and present:
        bad.append("le message « aucune entree n'a ete creee » est FAUX : NEW.BIN est dans le dossier de la cle")
    if res == 'OK' and not (present and ok):
        bad.append('la copie dit OK mais NEW.BIN est absent ou different')
    if present and not ok and 'differe' not in out and 'incertain' not in out:
        bad.append('NEW.BIN est dans le dossier avec un contenu faux et rien ne le dit')
    if res == 'verif' and not (present and ok):
        bad.append("erreur apres le debut de la copie, ni « copie annulee » ni « incertain », et NEW.BIN n'est pas correct dans le dossier")
    if res == '?':
        bad.append('message inattendu : ' + out[-200:].replace('\r', ' | '))
    if sane:
        path = f'build/usbkey_inj_{tag}_a.img'
        open(path, 'wb').write(bytes(k.image[32 * 512:]))
        rc, o = fsck(path)
        os.unlink(path)
        if rc != 0:
            bad.append('fsck.fat apres la 1re copie (la cle remarche) : ' + ' / '.join(l for l in o.split('\n') if l.strip())[:200])
        out2 = cmd(sess, 'cp /sd/SRC.BIN /usb/NEW.BIN')
        if present and ok:
            if 'existe deja' not in out2:
                bad.append('2e copie : NEW.BIN existe, elle devait etre refusee : ' + out2[-100:].replace('\r', ' | '))
        elif not present:
            if f'OK : {len(INJ_DATA)} octets' not in out2:
                bad.append('2e copie : elle devait reussir : ' + out2[-150:].replace('\r', ' | '))
    cmd(sess, 'q')
    sess.wait_prompt()
    image = bytes(k.image[32 * 512:])
    pb, present, ok = key_audit(image, I['base'][geom])
    bad += [('final : ' + b) for b in pb]
    path = f'build/usbkey_inj_{tag}.img'
    open(path, 'wb').write(image)
    rc, o = fsck(path)
    if sane:
        if rc != 0:
            bad.append('fsck.fat final : ' + ' / '.join(l for l in o.split('\n') if l.strip())[:200])
        if not (present and ok):
            bad.append('final : NEW.BIN absent ou faux alors que la cle marche')
        rc2, got = fs_mcat(path, 'NEW.BIN')
        if rc2 != 0 or got != INJ_DATA:
            bad.append('mcopy : NEW.BIN illisible ou different')
    if not sane and rc != 0 and 'fsck' not in out and 'verifier' not in out:
        bad.append('la cle n\'est pas propre (fsck.fat) et le message ne le dit pas : ' + out[-200:].replace('\r', ' | '))
    for name, data in I['base'][geom].items():
        rc2, got = fs_mcat(path, name)
        if rc2 != 0 or got != data:
            bad.append(f'mcopy : {name} illisible ou different')
    os.unlink(path)
    return label, bad, f'{res:9s} fsck-final={rc} ecritures={nw1} lectures={nr1}'


def t_ecrire_inj():
    print('== ecriture : injection d\'erreurs, balayage de la n-ieme ecriture / lecture sur la cle')
    import multiprocessing
    inj_base()
    jobs = []
    for geom in ('plain', 'bord'):
        label, bad, info = inj_case((geom, None, 'refuse', 0, False, False, 'ref_' + geom))
        check(f'reference {geom} sans erreur : copie OK, cle propre', not bad and info.startswith('OK'), str(bad) + info)
        nw = int(info.split('ecritures=')[1].split()[0])
        nr = int(info.split('lectures=')[1])
        print(f'      copie de reference ({geom}) : {nw} commandes d\'ecriture et {nr} de lecture sur la cle')
        variants = [('refuse', 0x0305, False, False), ('done', 0x0009, False, False), ('refuse', 0x0305, True, False),
                    ('done', 0x0009, True, False), ('done', 0x0009, False, True)]
        for i, (m, e, p, r) in enumerate(variants):
            jobs += [(geom, n, m, e, p, r, f'{geom}_w{i}_{n}') for n in range(nw)]
        for i, p in enumerate((False, True)):
            jobs += [(geom, n, 'lecture', 0x0305, p, False, f'{geom}_r{i}_{n}') for n in range(nr)]
    try:
        pool = multiprocessing.get_context('fork').Pool(min(8, os.cpu_count() or 1))
        results = pool.map(inj_case, jobs, chunksize=1)
        pool.close()
    except (OSError, ValueError):
        results = [inj_case(j) for j in jobs]
    nbad = 0
    for label, bad, info in results:
        if bad:
            nbad += 1
        check('injection ' + label + '  [' + info + ']', not bad, '\n         ' + '\n         '.join(bad))
    print(f'      {len(results) - nbad} / {len(results)} cas corrects')


class MutImg:
    """image de cle qui DEFORME l'entree NEW.BIN au moment ou elle est ecrite dans le dossier : octet pos ^= val, ou octet pos = val (pose = True)"""
    def __init__(self, b, pos, val, pose=False):
        self.b, self.pos, self.val, self.pose = bytearray(b), pos, val, pose

    def __len__(self):
        return len(self.b)

    def __getitem__(self, s):
        return self.b[s]

    def __setitem__(self, s, v):
        v = bytearray(v)
        i = v.find(b'NEW     BIN')
        if i >= 0 and i % 32 == 0:
            v[i + self.pos] = self.val if self.pose else v[i + self.pos] ^ self.val
        self.b[s] = v


def t_ecrire_dossier():
    print("== ecriture : la fermeture rend une erreur ; ce que le programme deduit de l'entree relue sur la cle")
    I = inj_base()
    _, _, info = inj_case(('plain', None, 'refuse', 0, False, False, 'ref_dossier'))
    nw = int(info.split('ecritures=')[1].split()[0])               # la derniere ecriture est celle du dossier
    for name, pos, val, pose, want in (
            ('entree intacte', 0, 0, False, 'OK'),
            ('taille fausse', 28, 1, False, 'INCERTAIN'), ('taille fausse (mot haut)', 30, 1, False, 'INCERTAIN'),
            ('1er cluster faux', 26, 1, False, 'INCERTAIN'), ('1er cluster faux (mot haut)', 20, 1, False, 'INCERTAIN'),
            ('attribut faux', 11, 1, False, 'INCERTAIN'), ('nom faux', 3, 1, False, 'INCERTAIN'), ('extension fausse', 10, 1, False, 'INCERTAIN'),
            ('entree effacee (E5)', 0, 0xE5, True, 'aucune entree'), ('emplacement vide (00)', 0, 0, True, 'aucune entree')):
        sess, card = new_session(dict(I['sd']))
        for a, w in program().items():
            sess.cpu.mem[a] = w & 0xFFFF
        k = sess.cpu.key = im1emu.DiskKey(I['key']['plain'], latency=200)
        k.image = MutImg(I['key']['plain'], pos, val, pose)
        k.winj = {'n': nw - 1, 'mode': 'done', 'err': 0x0009, 'perm': False, 'rdead': False}
        start(sess)
        out = cmd(sess, 'cp /sd/SRC.BIN /usb/NEW.BIN')
        good = (f'OK : {len(INJ_DATA)} octets' if want == 'OK' else want) in out
        if want != 'aucune entree':
            good = good and k.nw == nw                             # RIEN n'est libere : aucune ecriture apres celle du dossier
        else:
            f, g = fat_img.Fat(bytearray(k.image[32 * 512:])), fat_img.Fat(bytearray(I['key']['plain'][32 * 512:]))
            good = good and f.free_clusters() == g.free_clusters()  # tout est libere
        check(f'dossier relu, {name} : {want}', good, f'ecritures={k.nw}/{nw} ' + out[-200:])
        cmd(sess, 'q')


# ---------------------------------------------------------------------------------------------------------------------------------------
#  Etape 8 : cas supplementaires (fichiers caches / systeme, ecritures perdues en silence, quartet reserve de la FAT, grande cle, cle pleine)
# ---------------------------------------------------------------------------------------------------------------------------------------
OFF = 32


class DropImg:
    """image de cle dont les ECRITURES d'un secteur >= thr sont perdues EN SILENCE (fausse capacite : la cle repond « bon » et ne garde rien)"""
    def __init__(self, b, thr):
        self.b = bytearray(b)
        self.thr = thr

    def __len__(self):
        return len(self.b)

    def __getitem__(self, s):
        return self.b[s]

    def __setitem__(self, s, v):
        if s.start // 512 >= self.thr:
            return
        self.b[s] = v


class SparseImage:
    """grande cle (16 Go) vue par DiskKey : MBR + 31 secteurs vides + partition = fichier creux (mmap en copie sur ecriture, les secteurs ecrits en memoire)"""
    def __init__(self, path, mbr):
        import mmap
        self.path = path
        self.f = open(path, 'rb')
        self.n = os.path.getsize(path) // 512
        self.mm = mmap.mmap(self.f.fileno(), 0, access=mmap.ACCESS_COPY)
        self.mbr = bytes(mbr)
        self.over = {}
        self.size_sectors = self.n + OFF

    def __len__(self):
        return self.size_sectors * 512

    def sector(self, lba):
        if lba in self.over:
            return self.over[lba]
        if lba == 0:
            return self.mbr
        if lba < OFF:
            return bytes(512)
        return self.mm[(lba - OFF) * 512:(lba - OFF + 1) * 512]

    def __getitem__(self, s):
        return self.sector(s.start // 512)

    def __setitem__(self, s, v):
        self.over[s.start // 512] = bytes(v)

    def save_copy(self, dst):
        if subprocess.run(['cp', '-c', self.path, dst], capture_output=True).returncode != 0:
            subprocess.run(['cp', '--sparse=always', self.path, dst], check=True)
        with open(dst, 'r+b') as g:
            for lba, d in self.over.items():
                if lba >= OFF:
                    g.seek((lba - OFF) * 512)
                    g.write(d)


def make_big(path, gb=16, spc=32, rsvd=1452, files=None, fill_clusters=0):
    """partition FAT32 creuse ; fill_clusters : un fichier FILL.BIN de cette longueur (chaine contigue ecrite a la main) : les clusters libres commencent au-dela"""
    if os.path.exists(path):
        os.unlink(path)
    with open(path, 'wb') as f:
        f.truncate(gb * 1024 ** 3 - OFF * 512)
    subprocess.run(['mkfs.fat', '-F', '32', '-s', str(spc), '-R', str(rsvd), '-n', 'CLE16G', path], check=True, capture_output=True)
    for name, data in (files or {}).items():
        open(path + '.tmp', 'wb').write(data)
        subprocess.run(['mcopy', '-i', path, path + '.tmp', '::' + name], check=True)
        os.unlink(path + '.tmp')
    if fill_clusters:
        open(path + '.tmp', 'wb').write(b'x')
        subprocess.run(['mcopy', '-i', path, path + '.tmp', '::FILL.BIN'], check=True)
        os.unlink(path + '.tmp')
        with open(path, 'r+b') as f:
            b = bytearray(f.read(2 * 1024 * 1024))
            rs = struct.unpack_from('<H', b, 14)[0]
            fsz = struct.unpack_from('<I', b, 36)[0]
            nfat = b[16]
            root = struct.unpack_from('<I', b, 44)[0]
            data0 = rs + nfat * fsz
            f.seek((data0 + (root - 2) * spc) * 512)
            d = bytearray(f.read(spc * 512))
            c0 = None
            for i in range(0, len(d), 32):
                if d[i:i + 8] == b'FILL    ':
                    c0 = struct.unpack_from('<H', d, i + 26)[0] | (struct.unpack_from('<H', d, i + 20)[0] << 16)
                    struct.pack_into('<I', d, i + 28, fill_clusters * spc * 512)
                    break
            f.seek((data0 + (root - 2) * spc) * 512)
            f.write(d)
            for k in range(nfat):
                f.seek((rs + k * fsz) * 512 + 4 * c0)
                f.write(b''.join(struct.pack('<I', (c0 + j + 1) if j + 1 < fill_clusters else 0x0FFFFFFF) for j in range(fill_clusters)))
    total = os.path.getsize(path) // 512 + OFF
    mbr = bytearray(512)
    e = bytearray(16)
    e[4] = 0x0C
    struct.pack_into('<II', e, 8, OFF, total - OFF)
    mbr[446:462] = e
    mbr[510:512] = b'\x55\xaa'
    return SparseImage(path, mbr)


def session_with_image(tag, image, size_sectors, sd_files, sd_spc=8, sd_mb=64, latency=300):
    """session dont la cle est `image` (objet qui se laisse decouper par secteurs de 512 octets)"""
    sess, card, total = fresh(tag, b'', sd_files=sd_files, sd_spc=sd_spc, sd_mb=sd_mb, latency=latency)
    k = sess.cpu.key
    k.image = image
    k.size = size_sectors
    return sess, card, total


def fat_raw(image, f, c, k):
    """entree FAT BRUTE (32 bits, quartet reserve compris) du cluster c dans la copie k de la FAT ; image : octets de la cle entiere (MBR compris)"""
    return struct.unpack_from('<I', image, OFF * 512 + (f.fat0 + k * f.fsz) * 512 + 4 * c)[0]


def t_ecrire_plus():
    print('== ecriture : fichiers caches / systeme, ecritures perdues, quartet reserve de la FAT, grande cle, cle pleine')
    # ---- A : un fichier cache (+h) ou systeme (+s) qui existe deja n'est jamais remplace (sinon : deux entrees de meme nom, « Duplicate directory entry »)
    kb, path = make_key('wpA', {'OK.TXT': b'ok'}, spc=8, lfn={'HID.TXT': b'cache-ancien', 'SYS.TXT': b'systeme'})
    subprocess.run(['mattrib', '-i', path, '+h', '::HID.TXT'], check=True)
    subprocess.run(['mattrib', '-i', path, '+s', '::SYS.TXT'], check=True)
    kb = kb[:OFF * 512] + open(path, 'rb').read()
    sess, card, total = fresh('wpA', kb, sd_files={'HID.TXT': b'nouveau', 'SYS.TXT': b'nouveau2'}, latency=300)
    start(sess)
    for n in ('HID.TXT', 'SYS.TXT'):
        out = cmd(sess, f'cp /sd/{n} /usb/{n}')
        check(f'A : {n} (cache / systeme) existant : refuse « existe deja »', 'existe deja' in out and 'OK :' not in out, out)
    check('A : rien n\'a ete ecrit sur la cle', sess.cpu.key.writes == [], str(sess.cpu.key.writes))
    out = cmd(sess, 'ls')
    check('A : ls montre les fichiers caches et systeme', 'HID.TXT' in out and 'SYS.TXT' in out, out)
    cmd(sess, 'q')
    sess.wait_prompt()
    rc, o, path = key_after('wpA', sess)
    check('A : fsck.fat propre (pas de doublon de nom), anciens contenus intacts',
          rc == 0 and fs_mcat(path, 'HID.TXT')[1] == b'cache-ancien' and fs_mcat(path, 'SYS.TXT')[1] == b'systeme', o)

    # ---- B : une cle qui perd les ecritures de donnees en silence (131072 octets = 65536 mots TOUS faux) ne doit PAS donner « OK »
    kb, path = make_key('wpB', {'OK.TXT': b'ok'}, spc=8, size_mb=40)
    f = fat_img.load(path)
    data = bytes([0x5A, 0xA5]) * 65536
    sess, card, total = session_with_image('wpB', DropImg(kb, OFF + f.data0 + f.spc), len(kb) // 512, {'BIG.BIN': data})
    start(sess)
    out = cmd(sess, 'cp /sd/BIG.BIN /usb/BIG.BIN')
    check('B : 131072 octets entierement faux (ecritures perdues) : PAS de « OK »', 'OK :' not in out and 'differe' in out, out[-300:])

    # ---- C : le quartet haut reserve d'une entree FAT32 est conserve (dans les deux FAT) a l'allocation et a la liberation
    kb, path = make_key('wpC', {'A.BIN': b'a' * 700}, spc=1, size_mb=40)
    f = fat_img.load(path)
    free = f.free_clusters()[:40]
    body = bytearray(kb)
    for c in free:
        for k in range(f.nfat):
            struct.pack_into('<I', body, OFF * 512 + (f.fat0 + k * f.fsz) * 512 + 4 * c, 0xA0000000)
    kb = bytes(body)
    for what, inj in (('copie reussie', None), ('copie annulee (ecriture de donnees refusee)', {'n': 8, 'mode': 'refuse', 'err': 0x0305}),
                      ('1re allocation ratee (2e copie de FAT refusee)', {'n': 2, 'mode': 'refuse', 'err': 0x0305})):
        sess, card, total = fresh('wpC', kb, sd_files={'N.BIN': pseudo(1300, 5)}, sd_spc=1, latency=300)
        sess.cpu.key.winj = inj
        start(sess)
        out = cmd(sess, 'cp /sd/N.BIN /usb/N.BIN')
        img = bytes(sess.cpu.key.image)
        if inj is None:
            used = [c for c in free if (fat_raw(img, f, c, 0) & 0x0FFFFFFF) != 0]
            exp = 3
        else:
            used = [c for c in free if (fat_raw(img, f, c, 0) & 0x0FFFFFFF) != 0 or (fat_raw(img, f, c, 1) & 0x0FFFFFFF) != 0]
            exp = 0
        check(f'C : {what} : {exp} clusters occupes', len(used) == exp, f'{used} {out[-120:]}')
        bad = [(c, k, hex(fat_raw(img, f, c, k))) for c in free for k in range(f.nfat) if fat_raw(img, f, c, k) >> 28 != 0xA]
        check(f'C : {what} : quartet reserve 0xA conserve dans les deux FAT (40 clusters)', not bad, str(bad[:4]))
        cmd(sess, 'q')

    # ---- grande cle comme celle de Teo : 16 Go creux, clusters de 16 Ko, 1452 secteurs reserves, partition au secteur 32, 1er cluster libre > 65535
    import time
    t0 = time.time()
    big = make_big('build/usb_big.img', gb=16, spc=32, rsvd=1452, files={'OLD.TXT': b'ancien'}, fill_clusters=70000)
    data = pseudo(100001, 77)
    sess, card, total = session_with_image('big', big, big.size_sectors, {'D.BIN': data, 'Z.BIN': b''})
    start(sess)
    out = cmd(sess, 'cp /sd/D.BIN /usb/D.BIN')
    check('grande cle (16 Go, clusters de 16 Ko, 1452 secteurs reserves) : copie de 100001 octets OK', 'OK : 100001 octets' in out, out[-200:])
    out = cmd(sess, 'cp /sd/Z.BIN /usb/Z.BIN')
    check('grande cle : fichier vide OK', 'OK : 0 octets' in out, out[-200:])
    cmd(sess, 'q')
    sess.wait_prompt()
    p = 'build/usb_big_after.img'
    if os.path.exists(p):
        os.unlink(p)
    big.save_copy(p)
    rc, o = fsck(p)
    rc2, got = fs_mcat(p, 'D.BIN')
    check('grande cle : fsck.fat propre, D.BIN identique (mcopy), OLD.TXT intact', rc == 0 and rc2 == 0 and got == data and fs_mcat(p, 'OLD.TXT')[1] == b'ancien', o)
    with open(p, 'rb') as g:
        h = g.read(512)
        rs, nfat, spc = struct.unpack_from('<H', h, 14)[0], h[16], h[13]
        g.seek((rs + nfat * struct.unpack_from('<I', h, 36)[0] + (struct.unpack_from('<I', h, 44)[0] - 2) * spc) * 512)
        root = g.read(spc * 512)
    cl = [struct.unpack_from('<H', root, i + 26)[0] | (struct.unpack_from('<H', root, i + 20)[0] << 16) for i in range(0, len(root), 32) if root[i:i + 11] == b'D       BIN']
    check('grande cle : D.BIN commence apres le cluster 65535', cl and cl[0] > 65535, str(cl))
    os.unlink(p)
    os.unlink('build/usb_big.img')
    print(f'      (grande cle : {time.time() - t0:.0f} s)')

    # ---- cle PLEINE en cours de copie : « copie annulee », FAT revenue identique octet pour octet
    for libres, want_ok in ((19, False), (20, True)):
        kb, path = make_key('wpF', {'A.TXT': b'a'}, spc=1, size_mb=40)
        f = fat_img.load(path)
        fr = f.free_clusters()
        f2 = fat_img.Fat(bytearray(kb[OFF * 512:]))
        for c in fr[libres:]:
            f2.set(c, 0x0FFFFFFF)                      # tous les autres clusters sont « occupes »
        kb = kb[:OFF * 512] + bytes(f2.d)
        sess, card, total = fresh('wpF', kb, sd_files={'BIG.BIN': pseudo(10000, 9)}, sd_spc=8, latency=300)
        k = sess.cpu.key
        fat_av = bytes(k.image[OFF * 512 + f.fat0 * 512: OFF * 512 + (f.fat0 + f.nfat * f.fsz) * 512])
        start(sess)
        out = cmd(sess, 'cp /sd/BIG.BIN /usb/BIG.BIN')
        fat_ap = bytes(k.image[OFF * 512 + f.fat0 * 512: OFF * 512 + (f.fat0 + f.nfat * f.fsz) * 512])
        if want_ok:
            check(f'cle pleine : {libres} clusters libres pour 20 necessaires : copie OK', 'OK : 10000' in out, out[-200:])
        else:
            check(f'cle pleine : {libres} clusters libres pour 20 necessaires : copie annulee, FAT (2 copies) identique octet pour octet, rien dans le dossier',
                  'plus de cluster libre' in out and 'copie annulee' in out and fat_ap == fat_av and 'BIG.BIN' not in cmd(sess, 'ls'), out[-200:])
        cmd(sess, 'q')


def imx():
    """USB.IMX fabrique a partir de exemples/usb.asm (et non lu sur le disque : le fichier livre est compare a part)"""
    import mkimx
    return mkimx.build(os.path.join(ROOT, 'exemples', 'usb.asm'))[0]


def t_natif():
    """rapport 15 §21 : « ls /usb » et « cp ... » tapes au prompt du MONITEUR (vraies ROM) ; USB.IMX est charge depuis la SD a chaque commande"""
    print('== commandes au prompt du moniteur')
    data = {'A.BIN': pseudo(5000, 41), 'B.TXT': b'hello'}
    sdf = {'S.BIN': pseudo(9001, 42), 'SDFILE.TXT': b'abc'}
    img, _ = make_key('nat', data, spc=8, subdirs=('SUB',))
    prog = imx()
    check('exemples/USB.IMX a jour (= usb.asm assemble)', open(os.path.join(ROOT, 'exemples', 'USB.IMX'), 'rb').read() == prog)
    sess, card, total = fresh('nat', img, sd_files={**sdf, 'USB.IMX': prog})

    def one(text, efface=True):
        if efface:                                     # rien d'une commande precedente ne doit servir : la RAM des programmes est salie
            for a in range(0x1000, 0x7A00):
                sess.cpu.mem[a] = 0xDEAD
        out = cmd(sess, text)
        check(f'« {text} » rend la main au moniteur', out.rstrip().endswith('>') and 'usb>' not in out and 'USB : cle' not in out, out[-200:])
        return out

    for c in ('ls /usb', 'LS /USB', 'ls /usb/', '  ls   /usb  '):
        out = one(c)
        check(f'« {c} » : la cle', all(x in out for x in ('A.BIN', '5000', 'B.TXT', 'SUB', '<DIR>')) and 'SDFILE' not in out, out)
    for c in ('ls', 'ls /sd', 'ls /us', 'ls /usbx', 'LS '):
        out = one(c)
        check(f'« {c} » : la carte SD, comme avant', 'SDFILE.TXT' in out and 'B.TXT' not in out, out)
    for c in ('ls /usb/SUB', 'ls /usb x'):
        out = one(c)
        check(f'« {c} » : refuse', 'syntaxe' in out and 'A.BIN' not in out, out)
    check('cp /usb/A.BIN /sd/A2.BIN', 'OK : 5000 octets copies et verifies' in one('cp /usb/A.BIN /sd/A2.BIN'))
    check('cp /usb/b.txt (meme nom)', 'OK : 5 octets' in one('CP /usb/b.txt'))
    check('cp /sd/S.BIN /usb/S2.BIN', 'OK : 9001 octets copies et verifies' in one('cp /sd/S.BIN /usb/S2.BIN'))
    check('deuxieme fois : refuse', 'existe deja' in one('cp /sd/S.BIN /usb/S2.BIN'))
    check('source absente', 'introuvable' in one('cp /sd/ABSENT.TXT /usb/ABSENT.TXT'))
    for c in ('cp', 'cp A.BIN B.BIN', 'cp /usb/A.BIN /usb/C.BIN', 'cp /sd/S.BIN /sd/T.BIN'):
        check(f'« {c} » : syntaxe', 'syntaxe' in one(c))
    out = one('ls /usb')
    check('ls /usb montre S2.BIN et pas ABSENT.TXT', 'S2.BIN' in out and 'ABSENT' not in out, out)
    sess.cpu.key.present = False
    check('ls /usb sans cle', 'cle : absente ou pas prete' in one('ls /usb'))
    sess.cpu.key.present = True
    # l'ancienne facon marche toujours
    out = cmd(sess, 'run usb.imx')
    check('run usb.imx : titre et invite usb>', 'USB : cle' in out and out.rstrip().endswith('usb>'), out)
    check('usb> ls', 'S2.BIN' in cmd(sess, 'ls'))
    check('usb> ls /usb', 'S2.BIN' in cmd(sess, 'ls /usb'))
    cmd(sess, 'q')
    # noms interdits en FAT, refuses par le moniteur (§12 point 20)
    for c in ('cat A*B.TXT', 'cat A?.TXT', 'rm A/B', 'run X+Y.IMX', 'cat A.T:T', 'cat "A".TXT', 'cat A|B', 'cat [A].TXT', 'cat A,B', 'cat A=B', 'cat A;B', 'cat <A>', 'cat A\\B'):
        check(f'moniteur : « {c} » : nom invalide', 'nom 8.3 invalide' in one(c))
    for c in ('cat ABSENT~1.TXT', 'cat a_b-c.t$t', "cat {a}.!@#", 'cat zZ9%&.TXT'):
        check(f'moniteur : « {c} » : nom permis (introuvable)', 'introuvable' in one(c))
    check('cat sdfile.txt (minuscules)', 'abc' in one('cat sdfile.txt'))
    check('aide', all(x in cmd(sess, 'h') for x in ('LS /usb', 'CP /usb/a [/sd/b]', 'CP /sd/a [/usb/b]')))
    # USB.IMX absent de la SD
    check('rm usb.imx', 'OK' in one('rm usb.imx'))
    for c in ('ls /usb', 'cp /usb/A.BIN /sd/Z.BIN'):
        check(f'« {c} » sans USB.IMX : message clair', 'il faut USB.IMX sur la carte SD' in one(c))
    check('ls marche encore', 'A2.BIN' in one('ls'))
    rc, o, path = key_after('nat', sess)
    check('fsck.fat de la cle', rc == 0, o)
    check('S2.BIN identique (mtools)', fs_mcat(path, 'S2.BIN') == (0, sdf['S.BIN']))
    rc, o, fatsd = sd_after('nat', card, total)
    check('fsck.fat de la SD', rc == 0, o)
    check('A2.BIN et B.TXT identiques', fatsd.read('A2.BIN') == data['A.BIN'] and fatsd.read('B.TXT') == b'hello')


if __name__ == '__main__':
    todo = sys.argv[1:] or ['ls', 'cp', 'tailles', 'erreurs', 'ecrire', 'ecrire_err', 'ecrire_inj', 'ecrire_dossier', 'ecrire_plus', 'natif']
    for t in todo:
        {'ls': t_ls, 'cp': t_cp, 'tailles': t_tailles, 'erreurs': t_erreurs, 'ecrire': t_ecrire, 'ecrire_err': t_ecrire_err,
         'ecrire_inj': t_ecrire_inj, 'ecrire_dossier': t_ecrire_dossier, 'ecrire_plus': t_ecrire_plus, 'natif': t_natif}[t]()
    print('ECHECS :', FAIL)
    sys.exit(1 if FAIL else 0)
