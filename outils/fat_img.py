#!/usr/bin/env python3
"""Lecture / écriture minimale d'une image FAT32 en Python pur (racine seulement, noms 8.3, secteurs de 512 octets).

Sert aux tests quand mtools n'est pas installé (mcopy / mdir / mcat) : fabriquer une image avec des fichiers,
relire un fichier ou lister la racine, SANS passer par le moniteur. fsck.fat reste le juge de la cohérence.
"""
import struct


class Fat:
    def __init__(self, data):
        self.d = bytearray(data) if not isinstance(data, bytearray) else data
        b = self.d
        self.bps = struct.unpack_from('<H', b, 11)[0]
        assert self.bps == 512
        self.spc = b[13]
        self.rsvd = struct.unpack_from('<H', b, 14)[0]
        self.nfat = b[16]
        self.fsz = struct.unpack_from('<I', b, 36)[0]
        self.root = struct.unpack_from('<I', b, 44)[0]
        self.fat0 = self.rsvd
        self.data0 = self.rsvd + self.nfat * self.fsz
        self.total = struct.unpack_from('<I', b, 32)[0] or struct.unpack_from('<H', b, 19)[0]
        self.ncl = (self.total - self.data0) // self.spc

    # ---- FAT ----
    def get(self, c):
        o = self.fat0 * 512 + 4 * c
        return struct.unpack_from('<I', self.d, o)[0] & 0x0FFFFFFF

    def set(self, c, v):
        for k in range(self.nfat):
            o = (self.fat0 + k * self.fsz) * 512 + 4 * c
            old = struct.unpack_from('<I', self.d, o)[0]
            struct.pack_into('<I', self.d, o, (old & 0xF0000000) | (v & 0x0FFFFFFF))

    def chain(self, c):
        out = []
        while 2 <= c < 0x0FFFFFF8:
            out.append(c)
            if len(out) > self.ncl + 2:
                raise ValueError('boucle dans la chaîne')
            c = self.get(c)
        return out

    def clu_off(self, c):
        return (self.data0 + (c - 2) * self.spc) * 512

    # ---- répertoire racine ----
    def root_entries(self):
        """liste de (nom 'NOM.EXT', cluster, taille, adresse de l'entrée dans l'image) pour les entrées normales"""
        out = []
        for c in self.chain(self.root):
            base = self.clu_off(c)
            for i in range(self.spc * 16):
                o = base + 32 * i
                first = self.d[o]
                if first == 0:
                    return out
                if first == 0xE5 or self.d[o + 11] == 0x0F or self.d[o + 11] & 0x08:
                    continue
                name = self.d[o:o + 8].decode('latin-1').rstrip()
                ext = self.d[o + 8:o + 11].decode('latin-1').rstrip()
                cl = (struct.unpack_from('<H', self.d, o + 20)[0] << 16) | struct.unpack_from('<H', self.d, o + 26)[0]
                size = struct.unpack_from('<I', self.d, o + 28)[0]
                out.append((name + ('.' + ext if ext else ''), cl, size, o))
        return out

    def names(self):
        return [e[0] for e in self.root_entries()]

    def read(self, name):
        for n, cl, size, _ in self.root_entries():
            if n == name.upper():
                if size == 0:
                    return b''
                buf = b''.join(bytes(self.d[self.clu_off(c):self.clu_off(c) + self.spc * 512]) for c in self.chain(cl))
                return buf[:size]
        raise FileNotFoundError(name)

    def free_clusters(self):
        return [c for c in range(2, self.ncl + 2) if self.get(c) == 0]

    def invalidate_fsinfo(self):
        """nombre de clusters libres et prochain cluster libre du secteur FSInfo = « inconnu » (0xFFFFFFFF), comme le fait le moniteur"""
        fsi = struct.unpack_from('<H', self.d, 48)[0]
        if fsi and fsi != 0xFFFF:
            struct.pack_into('<II', self.d, fsi * 512 + 488, 0xFFFFFFFF, 0xFFFFFFFF)

    # ---- écriture d'un fichier (clusters contigus) ----
    def put(self, name, data):
        self.invalidate_fsinfo()
        n8, _, e3 = name.upper().partition('.')
        need = (len(data) + self.spc * 512 - 1) // (self.spc * 512)
        free = self.free_clusters()
        cl = []
        run = []
        for c in free:                                    # premiers clusters libres contigus
            if run and c != run[-1] + 1:
                run = []
            run.append(c)
            if len(run) == need:
                cl = run
                break
        assert need == 0 or cl, 'pas assez de place'
        for i, c in enumerate(cl):
            self.set(c, cl[i + 1] if i + 1 < len(cl) else 0x0FFFFFFF)
            chunk = data[i * self.spc * 512:(i + 1) * self.spc * 512]
            o = self.clu_off(c)
            self.d[o:o + self.spc * 512] = chunk.ljust(self.spc * 512, b'\0')
        # entrée dans la racine : première place libre
        for c in self.chain(self.root):
            base = self.clu_off(c)
            for i in range(self.spc * 16):
                o = base + 32 * i
                if self.d[o] in (0, 0xE5):
                    ent = bytearray(32)
                    ent[0:8] = n8.ljust(8).encode('latin-1')
                    ent[8:11] = e3.ljust(3).encode('latin-1')
                    ent[11] = 0x20
                    first = cl[0] if cl else 0
                    struct.pack_into('<H', ent, 20, first >> 16)
                    struct.pack_into('<H', ent, 26, first & 0xFFFF)
                    struct.pack_into('<I', ent, 28, len(data))
                    self.d[o:o + 32] = ent
                    return
        raise RuntimeError('racine pleine')


def load(path):
    return Fat(bytearray(open(path, 'rb').read()))


def save(f, path):
    open(path, 'wb').write(bytes(f.d))
