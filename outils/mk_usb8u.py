#!/usr/bin/env python3
"""mk_usb8u.py : fabrique build/usb8u.img (1000 secteurs, motif de fake_keyboard.secbyte) pour le banc tb_usb8u (étape 8).
L'image est recréée à chaque lancement (le banc écrit dedans)."""
import os, sys
NSEC = int(sys.argv[2]) if len(sys.argv) > 2 else 1000
out = sys.argv[1] if len(sys.argv) > 1 else 'build/usb8u.img'
def secbyte(L, j):
    if L == 0 and j == 510: return 0x55
    if L == 0 and j == 511: return 0xAA
    return (j * 13 + L * 101 + (j // 256) * 7) & 0xFF
os.makedirs(os.path.dirname(out) or '.', exist_ok=True)
with open(out, 'wb') as f:
    for L in range(NSEC):
        f.write(bytes(secbyte(L, j) for j in range(512)))
print(out, NSEC, 'secteurs')
