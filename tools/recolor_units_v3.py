# Unit art v3: recolor the troops per house and replace the whole background with the
# house sigil: its field colour fills the card and fades darker away from the emblem.
# usage: python3 recolor_units_v3.py <base.png> <cutout.png> <out_dir> [codes...]
import sys, os, json, numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter
HERE=os.path.dirname(os.path.abspath(__file__))
v2=open(HERE+'/recolor_units_v2.py',encoding='utf-8').read()
base,cutp,outdir=sys.argv[1:4]; codes=sys.argv[4:]
sys.argv=[sys.argv[0],base,outdir]
ns={'__file__':HERE+'/recolor_units_v2.py'}
exec(v2[:v2.index('def render')],ns)
im,wm,wg,lum,refm,refg,H,W=[ns[k] for k in ('im','wm','wg','lum','refm','refg','H','W')]
tint,lift,L,load_sigil,sci=ns['tint'],ns['lift'],ns['L'],ns['load_sigil'],ns['sigil_colors_and_tex']
cut=np.asarray(Image.open(cutp).convert('RGBA')).astype(np.float32)/255
A0=np.clip(cut[...,3]*1.5,0,1)          # misty back figures become solid
yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
grain=np.random.default_rng(3).normal(0,1,(H,W,1)).astype(np.float32)
grain=gaussian_filter(grain,(0.7,0.7,0))*0.028

from scipy.ndimage import binary_erosion
def field_colors(code):
    s=load_sigil(code).copy(); s.thumbnail((400,400)); a=np.asarray(s).astype(np.float32)/255
    m=a[...,3]>0.5; n=m.shape[0]
    inner=binary_erosion(m,iterations=max(2,int(n*0.05)))
    ring=inner & ~binary_erosion(inner,iterations=max(2,int(n*0.06)))
    px=a[...,:3][ring]
    # simple 2-means
    c1=np.median(px,0); d=np.linalg.norm(px-c1,1)
    c2=px[d.argmax()]
    for _ in range(12):
        l=np.linalg.norm(px-c1,axis=1)>np.linalg.norm(px-c2,axis=1)
        if l.all() or (~l).all(): break
        c1=np.median(px[~l],0); c2=np.median(px[l],0)
    share=l.mean(); share=min(share,1-share)
    sep=np.linalg.norm(c1-c2)
    if (~l).mean()<l.mean(): c1,c2=c2,c1
    return c1,c2,share,sep

def render(code):
    field,charge,_,_=sci(code)
    A=lift(field); B=lift(charge)
    c1,c2,share,sep=field_colors(code)
    if share>0.22 and sep>0.35:          # field of two colours: use only the field colours
        A=lift(c1); B=lift(c2); field=c1; charge=c2
    if code=='house_targaryen': A=np.array([0.10,0.09,0.09])
    fig=im*(1-wm[...,None])+tint(A,lum,refm)*wm[...,None]
    fig=fig*(1-wg[...,None])+tint(B,lum,refg)*wg[...,None]
    # background: field colour, brighter around the emblem, deep toward the far edges
    F=np.clip(field,0,1); dark=L(F)<0.2
    cx,cy=W*0.25,H*0.44
    r=np.sqrt(((xx-cx)/(W*0.62))**2+((yy-cy)/(H*0.85))**2)
    t=np.clip(r,0,1.25)[...,None]
    near=np.clip(F*1.10+0.06,0,1) if not dark else np.clip(F+np.clip(charge,0,1)*0.22+0.07,0,1)
    far=F*0.28 if not dark else F*0.5
    bg=near*(1-np.clip(t,0,1))+far*np.clip(t,0,1)
    # emblem: sigil drawn large on the left; its own field blends into the background
    sg=load_sigil(code); sw_,sh_=sg.size
    th=int(H*0.74); tw=int(sw_*th/sh_)
    if tw>W*0.42: tw=int(W*0.42); th=int(sh_*tw/sw_)
    s=np.asarray(sg.resize((tw,th),Image.LANCZOS)).astype(np.float32)/255
    ox=int(cx-tw/2); oy=int(cy-th/2)
    ly,lx=np.mgrid[0:th,0:tw].astype(np.float32)
    rr=np.sqrt(((lx-tw/2)/(tw*0.55))**2+((ly-th*0.45)/(th*0.58))**2)
    from scipy.ndimage import binary_erosion
    inner=binary_erosion(s[...,3]>0.5,iterations=max(3,int(tw*0.03)))
    # how different is the shield's outer ring from the plain background colour?
    ring=inner & ~binary_erosion(inner,iterations=max(3,int(tw*0.06)))
    diff=float(np.abs(s[...,:3][ring]-F).mean()) if ring.any() else 0
    soft=0.40 if diff<0.12 else 0.75
    al=gaussian_filter(inner.astype(np.float32),2+8*(soft>0.5))*np.clip((1.0-rr)/soft,0,1)*0.9
    reg=bg[oy:oy+th,ox:ox+tw]
    shade=reg.mean(-1,keepdims=True)/max(L(near),0.05)      # follow the gradient light
    em=np.clip(s[...,:3]*(0.55+0.45*np.clip(shade,0,1.1)),0,1)
    bg[oy:oy+th,ox:ox+tw]=reg*(1-al[...,None])+em*al[...,None]
    # ground: darker band at the bottom and a soft shadow under the troops
    gnd=np.clip((yy-H*0.70)/(H*0.30),0,1)[...,None]
    bg=bg*(1-gnd*0.55)
    sh=gaussian_filter((A0>0.5).astype(np.float32),18)
    sh*=np.clip((yy-H*0.55)/(H*0.2),0,1)
    bg=bg*(1-np.clip(sh*0.6,0,0.6)[...,None])
    # vignette and grain
    v=np.clip(np.sqrt(((xx-W/2)/(W*0.75))**2+((yy-H/2)/(H*0.75))**2)-0.55,0,1)[...,None]
    bg=np.clip(bg*(1-v*0.7)+grain,0,1)
    # rim of house light on the troops' left edges
    edge=np.clip(A0-gaussian_filter(A0,3),0,1)[...,None]*np.clip((W*0.75-xx)/(W*0.5),0,1)[...,None]
    fig=np.clip(fig+near*edge*0.35,0,1)
    out=bg*(1-A0[...,None])+fig*A0[...,None]
    o=Image.fromarray((out*255+0.5).astype(np.uint8))
    o.save(f'{outdir}/{code}_full.png')
    o.resize((960,int(H*960/W)),Image.LANCZOS).save(f'{outdir}/{code}.webp','WEBP',quality=84)

os.makedirs(outdir,exist_ok=True)
codes=codes or list(json.load(open(ns['SIG']+'colors.json')).keys())
for c in codes:
    try: render(c); print('ok',c)
    except Exception as e: print('FAIL',c,repr(e))
