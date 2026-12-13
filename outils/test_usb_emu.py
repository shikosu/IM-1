#!/usr/bin/env python3
"""Etape 7 (rapport 15 §19) : exemples/usb.asm (ls et cp /usb/... /sd/...) dans l'emulateur, avec une cle USB emulee (DiskKey, registres DSK_*
de la carte E/S) et la carte SD emulee du moniteur. La cle est un vrai FAT32 (mkfs.fat, mtools, fat_img) place derriere un MBR (type 0C, debut au
secteur 32 comme sur la cle de Teo). On verifie : ls, copies octet par octet (tailles limites, plusieurs tailles de cluster, fichier fragmente,
noms longs), fsck.fat de la SD apres copie, erreurs (fichier absent, dossier, cle absente, cle retiree en pleine copie, secteur en erreur),
retour au moniteur. Usage : python3 outils/test_usb_emu.py [ls] [cp] [tailles] [erreurs]   (tout par defaut)"""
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
    check('sens SD -> cle refuse', 'ecriture sur la cle non geree' in out, out)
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


if __name__ == '__main__':
    todo = sys.argv[1:] or ['ls', 'cp', 'tailles', 'erreurs']
    for t in todo:
        {'ls': t_ls, 'cp': t_cp, 'tailles': t_tailles, 'erreurs': t_erreurs}[t]()
    print('ECHECS :', FAIL)
    sys.exit(1 if FAIL else 0)
