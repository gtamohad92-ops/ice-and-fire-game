# Recolor a unit image (magenta = clothing, green = trims) for every family,
# and place the family sigil on the left of the background with a soft color glow.
# usage: python3 recolor_units_v2.py <base.png> <out_dir> [codes...]
import sys, os, json, re, numpy as np
from PIL import Image, ImageFilter
from scipy.ndimage import maximum_filter, gaussian_filter
HERE=os.path.dirname(os.path.abspath(__file__)); ROOT=os.path.dirname(HERE)
SIG=ROOT+'/sigils/'
# reuse the sigil colour extraction from v1 without running its module code
src1=open(HERE+'/recolor_units.py',encoding='utf-8').read()
ns={'np':np,'Image':Image,'ImageFilter':ImageFilter,'SIG':SIG}
exec('from scipy.ndimage import binary_erosion\n'+src1[src1.index('import os'):src1.index('def tint')], ns)
sigil_colors_and_tex=ns['sigil_colors_and_tex']; lift=ns['lift']; load_sigil=ns['load_sigil']

base=sys.argv[1]; outdir=sys.argv[2]; os.makedirs(outdir,exist_ok=True)
srcimg=Image.open(base).convert('RGB')
im=np.asarray(srcimg).astype(np.float32)/255
H,W,_=im.shape
mx=im.max(-1); mn=im.min(-1); sat=(mx-mn)/(mx+1e-6)
lum=0.299*im[...,0]+0.587*im[...,1]+0.114*im[...,2]
hue=np.asarray(srcimg.convert('HSV')).astype(np.float32)[...,0]/255*360
def hw(c,h):
    d=np.abs((hue-c+180)%360-180); return np.clip((h-d)/(h*0.35),0,1)
sw=np.clip((sat-0.16)/0.22,0,1)
GH=float(os.environ.get('GREEN_HUE',100)); GW=float(os.environ.get('GREEN_HALF',40))
wm=hw(312,40)*sw; wg=hw(GH,GW)*sw
wm=np.maximum(wm, maximum_filter(wm,3)*hw(312,58)*np.clip((sat-0.08)/0.2,0,1))
wg=np.maximum(wg, maximum_filter(wg,3)*hw(GH,GW*1.35)*np.clip((sat-0.08)/0.2,0,1))
# misty figures in the back have dull olive hoods: grow the green mask through
# connected olive/green areas that touch clearly green pixels
from scipy.ndimage import label, binary_dilation
cand=(hue>max(36,GH-GW-8))&(hue<GH+GW+40)&(sat>0.18)&(np.asarray(srcimg.convert('HSV'))[...,2]>40)
lab,_=label(cand); keep=np.unique(lab[(wg>0.9)&cand]); keep=keep[keep>0]
grown=np.isin(lab,keep)&~(wm>0.3)
# optional boxes (x0,y0,x1,y1) for dull hoods not touching any clear green, via GREEN_BOXES env
for bx in [list(map(int,t.split(','))) for t in os.environ.get('GREEN_BOXES','').split(';') if t]:
    x0,y0,x1,y1=bx; z=np.zeros_like(grown); z[y0:y1,x0:x1]=True
    grown|=z&(hue>38)&(hue<125)&(sat>0.14)
wg=np.maximum(wg, gaussian_filter(grown.astype(np.float32),0.8))
refm=np.percentile(lum[wm>0.9],60); refg=np.percentile(lum[wg>0.9],60)
yy,xx=np.mgrid[0:H,0:W].astype(np.float32)

def tint(col,l,ref):
    f=l/ref
    return np.clip(np.where(f[...,None]<=1, col*f[...,None], col+(1-col)*np.clip(f-1,0,1)[...,None]*0.9),0,1)
def L(c): return 0.299*c[0]+0.587*c[1]+0.114*c[2]

def render(code):
    field,charge,_,_=sigil_colors_and_tex(code)
    A=lift(field); B=lift(charge)
    if code=='house_targaryen': A=np.array([0.10,0.09,0.09])
    res=im*(1-wm[...,None])+tint(A,lum,refm)*wm[...,None]
    res=res*(1-wg[...,None])+tint(B,lum,refg)*wg[...,None]
    # glow colour: the brighter, more saturated of the two house colours
    cands=[field,charge]; gc=max(cands,key=lambda c:(c.max()-c.min())+0.5*L(c))
    gc=np.clip(gc/max(gc.max(),1e-3),0,1)
    cx,cy=W*0.20,H*0.40
    # 1) colour wash from the left edge, keeps the dusk dark (tint, not fog)
    side=(np.clip((W*0.55-xx)/(W*0.55),0,1)**1.4)[...,None]
    Lr=(0.299*res[...,0]+0.587*res[...,1]+0.114*res[...,2])[...,None]
    ac=lift(field) if (field.max()-field.min())>0.15 else gc
    ac=np.clip(ac/max(L(ac),0.25)*0.5,0,1)
    tinted=np.clip(ac*Lr*2.2,0,1)
    res=res*(1-side*0.5)+tinted*side*0.5
    # 2) soft light behind the emblem
    r=np.sqrt(((xx-cx)/(W*0.26))**2+((yy-cy)/(H*0.40))**2)
    glow=(np.clip(1-r,0,1)**2)[...,None]
    res=np.clip(res+gc*glow*0.42*(1-res),0,1)
    # 3) the emblem itself, large and translucent, dissolving at its edges
    sg=load_sigil(code); sw_,sh_=sg.size
    th=int(H*0.56); tw=int(sw_*th/sh_)
    if tw>W*0.32: tw=int(W*0.32); th=int(sh_*tw/sw_)
    s=np.asarray(sg.resize((tw,th),Image.LANCZOS)).astype(np.float32)/255
    rgb=s[...,:3]; al=s[...,3]
    ox=int(cx-tw/2); oy=int(cy-th/2)
    ly,lx=np.mgrid[0:th,0:tw].astype(np.float32)
    rr=np.sqrt(((lx-tw/2)/(tw*0.62))**2+((ly-th*0.42)/(th*0.66))**2)
    fadeE=np.clip((1-rr)/0.45,0,1)
    fadeB=np.clip(1-(ly-th*0.60)/(th*0.40),0,1)
    al=al*0.62*fadeE*fadeB
    rgb=np.clip(rgb*0.92+gc*0.08,0,1)
    reg=res[oy:oy+th,ox:ox+tw]
    res[oy:oy+th,ox:ox+tw]=reg*(1-al[...,None])+rgb*al[...,None]
    g=np.random.default_rng(7).normal(0,0.02,(th,tw,1)).astype(np.float32)
    res[oy:oy+th,ox:ox+tw]=np.clip(res[oy:oy+th,ox:ox+tw]+g*al[...,None],0,1)
    # 4) a little mist back over the lower part so the field stays in front
    mist=np.clip((yy-H*0.55)/(H*0.25),0,1)*np.clip((W*0.45-xx)/(W*0.2),0,1)
    res=res*(1-mist[...,None]*0.25)+im*mist[...,None]*0.25
    out=Image.fromarray((res*255+0.5).astype(np.uint8))
    out.save(f'{outdir}/{code}_full.png')
    out.resize((960,int(H*960/W)),Image.LANCZOS).save(f'{outdir}/{code}.webp','WEBP',quality=84)

codes=sys.argv[3:] or list(json.load(open(SIG+'colors.json')).keys())
for c in codes:
    try: render(c); print('ok',c)
    except Exception as e: print('FAIL',c,e)
