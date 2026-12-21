#!/usr/bin/env python3
"""mk_gfx_2d.py : fabrique exemples/gfx_2d.asm (démo 2D de la carte graphique, rapport 16 étape 5).

    python3 outils/mk_gfx_2d.py            # écrit exemples/gfx_2d.asm à partir de outils/gfx_2d.tpl
    python3 outils/mk_gfx_2d.py --check    # vérifie que exemples/gfx_2d.asm est à jour (« OK … » / « PAS A JOUR … »)

Le programme est écrit à la main dans le gabarit outils/gfx_2d.tpl ; ce script remplace la ligne « ;@@DATA@@ » par les
tables de commandes et les pixels attendus, calculés par le modèle de référence outils/gfx_model.py. Ne pas modifier
exemples/gfx_2d.asm à la main : modifier le gabarit ou ce script, puis relancer. Il faut numpy.
"""
import os, sys, random
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gfx_model as gm
import numpy as np

KEY=0xF81F; BG=0x2104
RED=0xF800; GRN=0x07E0; BLU=0x001F; YEL=0xFFE0; CYA=0x07FF; WHI=0xFFFF; BLK=0x0000; MAG=0xF81F
def H(code,p=0): return (code<<8)|p
def st(sel,base,w,h): return [H(1,sel),(base>>16)&0x3F,base&0xFFFF,w,h]
def s16(v): return v&0xFFFF
def clear(c,z=0,p=1): return [H(2,p),c,z]
def rect(x,y,w,h,c): return [H(3),s16(x),s16(y),s16(w),s16(h),c]
def line(x0,y0,x1,y1,c): return [H(4),s16(x0),s16(y0),s16(x1),s16(y1),c]
def blit(p,sx,sy,w,h,dx,dy): return [H(5,p),s16(sx),s16(sy),s16(w),s16(h),s16(dx),s16(dy)]
def key(c): return [H(6),c]
def swap(p,base): return [H(7,p),(base>>16)&0x3F,base&0xFFFF]

B0=0x000000; B1=0x040000; SH=0x080000
# ---------------- init : tampon 1 noir -----------------
T_INIT = st(0,B1,640,360)+clear(BLK)
# ---------------- feuille de sprites -----------------
T_SHEET = st(0,SH,128,32)+clear(KEY)
for k in range(4):
    x0=32*k
    col=[RED,GRN,BLU,YEL][k]
    T_SHEET += rect(x0+6,0,20,32,col)+rect(x0,6,32,20,col)+rect(x0+3,3,26,26,col)
    if k==0: T_SHEET += rect(x0+10,10,12,12,WHI)
    if k==1: T_SHEET += line(x0+4,4,x0+27,27,BLK)+line(x0+27,4,x0+4,27,BLK)
    if k==2: T_SHEET += rect(x0+8,8,16,16,CYA)+rect(x0+13,13,6,6,BLK)
    if k==3: T_SHEET += line(x0+16,4,x0+27,15,CYA)+line(x0+27,15,x0+16,27,CYA)+line(x0+16,27,x0+4,15,CYA)+line(x0+4,15,x0+16,4,CYA)
# ---------------- scène de test (tampon 0) -----------------
T_TEST = st(0,B0,640,360)+key(KEY)+clear(BG)
T_TEST += rect(10,10,100,50,RED)+rect(-20,-20,40,40,GRN)+rect(620,340,100,100,BLU)
T_TEST += rect(200,200,0,10,WHI)+rect(210,200,10,-5,WHI)
T_TEST += line(300,20,340,20,WHI)+line(300,30,300,70,WHI)+line(400,20,440,60,WHI)+line(500,20,540,30,WHI)+line(500,50,510,90,WHI)
T_TEST += line(250,250,250,250,WHI)+line(-50,200,50,200,WHI)
OCT=[(490,310),(460,340),(440,340),(410,310),(410,290),(440,260),(460,260),(490,290)]
for (ex,ey) in OCT: T_TEST += line(450,300,ex,ey,WHI)
# BLIT recouvrants (source = cible) : 4 sens
T_TEST += st(2,B0,640,360)
OV = []   # (nom, x0,y0, dx,dy)
def pat(x0,y0): return rect(x0,y0,20,20,YEL)+rect(x0+10,y0+5,5,5,CYA)
for (x0,y0,ddx,ddy) in ((100,100,4,0),(160,100,-5,0),(220,100,0,4),(280,100,0,-5)):
    T_TEST += pat(x0,y0)+blit(0,x0,y0,20,20,x0+ddx,y0+ddy)
    OV.append((x0,y0,ddx,ddy))
# sprites et transparence
T_TEST += st(2,SH,128,32)
T_TEST += blit(1,0,0,32,32,300,250)
T_TEST += blit(0,0,0,32,32,400,250)
T_TEST += blit(1,32,0,32,32,-16,-16)
T_TEST += blit(0,-8,0,16,8,500,300)
T_TEST += blit(1,64,0,32,32,630,350)
# codes inconnus, 3D sautés
T_TEST += [0x7F00, 0x0A55]
T_TEST += [0x1405,0x0102]
T_TEST += [0x1300]+[0]*4 + [0x1200]+[0]*5 + [H(9),0x0003, H(0)]
T_TEST += rect(600,10,10,10,WHI)
EXP_CERR=2

def run(words):
    mem=np.zeros(1<<22,dtype=np.uint16); m=gm.Moteur(mem); 
    for w in (T_INIT,T_SHEET,T_TEST): pass
    return mem,m
mem=np.zeros(1<<22,dtype=np.uint16); m=gm.Moteur(mem)
m.execute(T_INIT); p0=m.compteurs['pix']
m.execute(T_SHEET); m.execute(T_TEST)
tot=m.compteurs['pix']
EXPPIX=(tot-p0)//256          # le plus petit résultat possible ; EXPPIX + 1 si le reste laissé par les pixels d'avant (GFX_PIX le garde) fait franchir un multiple de 256
assert m.compteurs['cerr']==EXP_CERR, m.compteurs
def px(x,y,base=B0,w=640): return int(mem[base+y*w+x])
# points de contrôle
CHK=[]
def c(x,y,tag=''): CHK.append((x,y,px(x,y),tag))
# rectangles
for (x,y) in ((10,10),(109,59),(110,59),(10,60),(9,10),(0,0),(19,19),(20,20),(20,19),(639,359),(620,340),(619,340),(200,200),(210,200)): c(x,y)
for (x,y) in ((300,20),(320,20),(340,20),(341,20),(299,20),(300,30),(300,70),(300,71),(400,20),(420,40),(440,60),(441,60),(421,40),(500,20),(540,30),(500,50),(510,90),(250,250),(0,200),(50,200),(51,200)): c(x,y)
for (ex,ey) in OCT: c(ex,ey)
c(450,300)
for (x0,y0,ddx,ddy) in OV:
    for (x,y) in ((x0,y0),(x0+19,y0+19),(x0+ddx,y0+ddy),(x0+19+ddx,y0+19+ddy),(x0+10+ddx,y0+5+ddy),(x0+14+ddx,y0+9+ddy),(x0+10,y0+5),(x0+15,y0+10)): c(x,y)
for (x,y) in ((300,250),(304,254),(331,281),(400,250),(404,254),(0,0),(15,15),(16,16),(500,300),(507,300),(508,300),(630,350),(639,359),(634,354),(600,10),(609,19),(610,19)): c(x,y)
# verifier : un test naïf (ligne par ligne, croissant) donnerait autre chose pour chaque BLIT recouvrant
for (x0,y0,ddx,ddy) in OV:
    mm=np.zeros(1<<22,dtype=np.uint16); mo=gm.Moteur(mm)
    mo.execute(st(0,B0,640,360)+pat(x0,y0)); 
    naive=mm.copy()
    xs=list(range(20)) if ddx>0 else list(range(19,-1,-1))
    ys=list(range(20)) if ddy>0 else list(range(19,-1,-1))
    for j in ys:
        for i in xs: naive[(y0+ddy+j)*640+x0+ddx+i]=naive[(y0+j)*640+x0+i]
    mo.execute(st(2,B0,640,360)+blit(0,x0,y0,20,20,x0+ddx,y0+ddy))
    diff=[(x,y) for (x,y,v,t) in CHK if mm[y*640+x]!=naive[y*640+x]]
    print('recouvrement',(x0,y0,ddx,ddy),'points qui distinguent:',len(diff))
    assert len(diff)>=1
if __name__=='__main__':
    print(len(T_INIT),len(T_SHEET),len(T_TEST),'EXPPIX',EXPPIX,'checks',len(CHK))

# ======================== données de la démo ========================
GREY=0xC618; MID=0x7BEF
T_SCENE = rect(0,0,640,4,GREY)+rect(0,356,640,4,GREY)+rect(0,0,4,360,GREY)+rect(636,0,4,360,GREY)
T_SCENE += rect(30,30,90,50,RED)+rect(140,30,90,50,GRN)+rect(250,30,90,50,BLU)+rect(-10,-10,40,40,0xFD20)+rect(610,330,60,60,CYA)
T_SCENE += rect(400,100,0,50,WHI)+rect(420,100,30,-10,WHI)
T_SCENE += line(-100,-50,740,410,MID)+line(639,0,0,359,MID)+line(0,180,639,180,0x39E7)+line(320,0,320,359,0x39E7)
T_CLR = clear(0x0010)
T_AR=[]
cols=[RED,GRN,YEL,CYA]
for k,(x0,vert) in enumerate(((20,1),(120,1),(220,0),(320,0))):
    w=[]
    for i in range(4):
        w += rect(x0+20*i,250,20,40,cols[i]) if vert else rect(x0,250+10*i,80,10,cols[i])
    dx,dy=[(20,250),(120,250),(220,250),(320,250)][k]
    w += blit(0,x0,250,80,40,dx,dy)
    assert len(w)==31
    T_AR.append(w)
T_SRCSH = st(2,SH,128,32); T_KEY=key(KEY)
import math
STAR=[]
R=90
dirs=[(90,0),(83,34),(64,64),(34,83),(0,90),(-34,83),(-64,64),(-83,34),(-90,0),(-83,-34),(-64,-64),(-34,-83),(0,-90),(34,-83),(64,-64),(83,-34)]
PAL16=[0xF800,0xFBE0,0xFFE0,0x87E0,0x07E0,0x07F0,0x07FF,0x041F,0x001F,0x801F,0xF81F,0xF810,0xFFFF,0xC618,0x8410,0xFD20]
T_OBJ=[320,3,180,2]
for (x,vx,y,vy) in ((100,3,60,2),(200,-4,120,3),(300,2,200,-3),(400,-3,260,2),(500,4,40,-2),(60,-2,300,4),(600,3,330,-3)):
    T_OBJ += [x,vx,y,vy,0]
SCR=0x0C0000
T_BSET = st(0,SCR,640,360)+st(2,SCR,640,360)
T_B1 = clear(0x1234); T_B2 = blit(0,0,0,320,180,1,1); T_B3 = line(0,0,639,359,WHI)
T_SW0 = swap(0,B1); T_SW1 = swap(1,B0)

def cmdlines(words):
    out=[]; i=0
    names={0:'NOP',1:'SET_TARGET',2:'CLEAR',3:'FILL_RECT',4:'LINE',5:'BLIT',6:'SET_KEY',7:'SWAP',8:'WAIT_VBL',9:'SET_STATE',0x10:'TRI_2D',0x11:'SET_MATRIX',0x12:'SET_VIEW',0x13:'VERTEX',0x14:'TRI'}
    while i<len(words):
        code=words[i]>>8; n=gm.LONGUEURS.get(code,1)
        seg=words[i:i+n]
        def f(v): return '0x%04X'%v if v>=0x100 or v==0 else str(v)
        txt=', '.join(('0x%04X'%seg[0],)+tuple(str(v) if v<0x8000 and v<10000 else '0x%04X'%v for v in seg[1:]))
        out.append('        .word %-52s ; %s' % (txt, names.get(code,'code inconnu 0x%02X'%code)))
        i+=n
    return out
def table(name, words):
    return '\n'.join(['%s:' % name]+cmdlines(words)+['%sE:' % name])
def raw(name, words, per=8, comment=''):
    lines=['%s:%s' % (name, ('   ; '+comment) if comment else '')]
    for i in range(0,len(words),per):
        lines.append('        .word '+', '.join('0x%04X'%(v&0xFFFF) for v in words[i:i+per]))
    lines.append('%sE:' % name)
    return '\n'.join(lines)
def data_block():
    o=[]
    o.append('; ---- commandes (mots de GFX_CMD) : chaque ligne = une commande complete (rapport 16 §10.2) ----')
    o.append(table('T_INIT',T_INIT)); o.append(table('T_SHEET',T_SHEET)); o.append(table('T_TEST',T_TEST))
    o.append(table('T_SW0',T_SW0)); o.append(table('T_SW1',T_SW1))
    o.append(table('T_CLR',T_CLR)); o.append(table('T_SCENE',T_SCENE))
    for k,w in enumerate(T_AR): o.append(table('T_AR%d'%(k+1),w))
    o.append(table('T_SRCSH',T_SRCSH)); o.append(table('T_KEY',T_KEY))
    o.append(table('T_BSET',T_BSET)); o.append(table('T_B1',T_B1)); o.append(table('T_B2',T_B2)); o.append(table('T_B3',T_B3))
    o.append(raw('STAR',[v for d in dirs for v in d],8,'16 rayons de l\'etoile : (dx, dy), rayon 90, tous les 22,5 degres (8 octants, 2 rayons chacun)'))
    o.append(raw('PAL16',PAL16,8,'couleurs des rayons'))
    o.append(raw('T_OBJ',T_OBJ,5,'objets : etoile (x, vx, y, vy), puis 7 sprites (x, vx, y, vy, libre)'))
    o.append('; ---- points de controle de la scene de test : x, y, couleur attendue (valeurs de gfx_model.py ; verifiees a la main dans test_gfx_2d_emu.py) ----')
    o.append(raw('CHK',[v for (x,y,e,t) in CHK for v in (x,y,e)],6))
    return '\n'.join(o)
if __name__=='__main__':
    print(len(CHK), len(T_OBJ))

def main():
    ici = os.path.dirname(os.path.abspath(__file__))
    tpl = open(os.path.join(ici, "gfx_2d.tpl"), encoding="utf-8").read()
    texte = tpl.replace(";@@DATA@@", data_block())
    cible = os.path.join(os.path.dirname(ici), "exemples", "gfx_2d.asm")
    if "--check" in sys.argv[1:]:
        ok = os.path.exists(cible) and open(cible, encoding="utf-8").read() == texte
        print("OK : exemples/gfx_2d.asm a jour" if ok else "PAS A JOUR : exemples/gfx_2d.asm (relancer python3 outils/mk_gfx_2d.py)")
        sys.exit(0 if ok else 1)
    open(cible, "w", encoding="utf-8").write(texte)
    print("exemples/gfx_2d.asm écrit")


if __name__ == "__main__":
    main()
