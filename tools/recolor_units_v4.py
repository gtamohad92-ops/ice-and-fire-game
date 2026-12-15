# Unit art v4: keep the ground, mist and hills; the SKY becomes the house sigil colours,
# glowing out from the emblem, which rises behind the hills.
# usage: python3 recolor_units_v4.py <base.png> <cutout.png> <out_dir> [codes...]
import sys, os, json, numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, median_filter, binary_erosion
HERE=os.path.dirname(os.path.abspath(__file__))
v3=open(HERE+'/recolor_units_v3.py',encoding='utf-8').read()
base,cutp,outdir=sys.argv[1:4]; codes=sys.argv[4:]
sys.argv=[sys.argv[0],base,cutp,outdir]
ns={'__file__':HERE+'/recolor_units_v3.py'}
exec(v3[:v3.index('\ndef render(code):')],ns)
g=ns; im,wm,wg,lum,refm,refg,H,W,A0=[g[k] for k in ('im','wm','wg','lum','refm','refg','H','W','A0')]
tint,lift,L,load_sigil,sci,field_colors=g['tint'],g['lift'],g['L'],g['load_sigil'],g['sci'],g['field_colors']
yy,xx=np.mgrid[0:H,0:W].astype(np.float32)

# ---- horizon (top of the hills), measured only where no troop stands
gl=gaussian_filter(lum,2); dy=gl[2:]-gl[:-2]
hor=np.full(W,np.nan)
for x in range(W):
    if A0[380:720,x].mean()>0.15: continue
    hor[x]=380+1+int((-dy[380:720,x]).argmax())
# trust the clear left part; behind the troops continue smoothly to HORIZON_RIGHT (env, px)
ok=~np.isnan(hor); xs=np.where(ok)[0]; xs=xs[xs<W*0.34]
left=median_filter(np.interp(np.arange(W),xs,hor[xs]),size=41)
xe=int(xs.max()); yr=float(os.environ.get('HORIZON_RIGHT',H*0.53))
hor=left.copy(); hor[xe:]=np.interp(np.arange(xe,W),[xe,W-1],[left[xe],yr])
sky=np.clip((hor[None,:]-yy)/22,0,1)                 # 1 in the sky, soft edge at the hills
sky=sky*(1-np.clip(gaussian_filter(A0,1.5)*3,0,1))   # never over the troops
sky3=sky[...,None]
detail=(lum-gaussian_filter(lum,18))[...,None]        # the clouds' texture
skylum=lum[...,None]

def render(code):
    field,charge,_,_=sci(code)
    A=lift(field); B=lift(charge)
    c1,c2,share,sep=field_colors(code)
    if share>0.22 and sep>0.35: A=lift(c1); B=lift(c2); field=c1; charge=c2
    if code=='house_targaryen': A=np.array([0.10,0.09,0.09])
    out=im*(1-wm[...,None])+tint(A,lum,refm)*wm[...,None]
    out=out*(1-wg[...,None])+tint(B,lum,refg)*wg[...,None]
    # sky: house field colour, bright around the emblem, deep toward the edges, clouds kept
    F=np.clip(field,0,1); dark=L(F)<0.2
    cx,cy=W*0.22,H*0.30
    r=np.sqrt(((xx-cx)/(W*0.70))**2+((yy-cy)/(H*0.75))**2)
    t=np.clip(r,0,1)[...,None]
    near=np.clip(F*1.08+0.05,0,1) if not dark else np.clip(F+np.clip(charge,0,1)*0.25+0.08,0,1)
    far=F*0.30 if not dark else F*0.45
    sk=near*(1-t)+far*t
    sk=np.clip(sk*(0.85+skylum*0.5)+detail*1.1,0,1)
    if os.environ.get('SKYMODE')=='light':
        # keep the real night sky; the house colour shines out of the emblem like light
        gcol=F if L(F)>=0.2 else np.clip(charge,0,1)   # glow in the field colour; dark fields glow in the symbol's
        gcol=np.clip(gcol/max(gcol.max(),1e-3),0,1)
        rg=np.sqrt(((xx-cx)/(W*0.42))**2+((yy-cy)/(H*0.55))**2)
        glow=(np.exp(-rg**2*2.2)*0.85+np.exp(-rg**2*9)*0.35)[...,None]
        clouds=np.clip(0.75+detail*4,0.4,1.3)                    # light catches the clouds
        sk=1-(1-out)*(1-np.clip(gcol*glow*clouds,0,1))
        near=np.clip(im[int(cy),int(cx)]*0.4+gcol*0.6,0,1)
    # emblem in the sky, without the shield outline
    sg=load_sigil(code); sw_,sh_=sg.size
    th=int(H*0.50); tw=int(sw_*th/sh_)
    if tw>W*0.34: tw=int(W*0.34); th=int(sh_*tw/sw_)
    s=np.asarray(sg.resize((tw,th),Image.LANCZOS)).astype(np.float32)/255
    ox=int(cx-tw/2); oy=max(int(cy-th/2),8)
    inner=binary_erosion(s[...,3]>0.5,iterations=max(3,int(tw*0.03)))
    ring=inner & ~binary_erosion(inner,iterations=max(3,int(tw*0.06)))
    diff=float(np.abs(s[...,:3][ring]-F).mean()) if ring.any() else 0
    soft=0.40 if diff<0.12 else 0.75
    ly,lx=np.mgrid[0:th,0:tw].astype(np.float32)
    rr=np.sqrt(((lx-tw/2)/(tw*0.55))**2+((ly-th*0.45)/(th*0.58))**2)
    al=gaussian_filter(inner.astype(np.float32),2+8*(soft>0.5))*np.clip((1.0-rr)/soft,0,1)*0.92
    reg=sk[oy:oy+th,ox:ox+tw]
    emb=np.clip(s[...,:3]*0.95+near*0.05,0,1)
    if os.environ.get('SKYMODE')=='light':
        if not (share>0.22 and sep>0.35):
            # one-colour field: only the symbol floats in the sky, no shield
            cm=np.clip((np.abs(s[...,:3]-F).sum(-1)-0.25)/0.25,0,1)*inner
            al=gaussian_filter(cm.astype(np.float32),1.0)*0.95
        else: al=al*0.85
    sk[oy:oy+th,ox:ox+tw]=reg*(1-al[...,None])+emb*al[...,None]
    # vignette on the sky
    v=np.clip(np.sqrt(((xx-W/2)/(W*0.75))**2+((yy-H/2)/(H*0.75))**2)-0.55,0,1)[...,None]
    if os.environ.get('SKYMODE')!='light': sk=sk*(1-v*0.6)
    out=out*(1-sky3)+sk*sky3
    # house light reflected on the hills and mist just under the horizon
    below=np.clip(1-(yy-hor[None,:])/120,0,1)*(yy>hor[None,:])*(1-A0)
    out=np.clip(out+near*below[...,None]*0.18*(1-out),0,1)
    o=Image.fromarray((np.clip(out,0,1)*255+0.5).astype(np.uint8))
    o.save(f'{outdir}/{code}_full.png')
    o.resize((960,int(H*960/W)),Image.LANCZOS).save(f'{outdir}/{code}.webp','WEBP',quality=84)

os.makedirs(outdir,exist_ok=True)
codes=codes or list(json.load(open(g['SIG']+'colors.json')).keys())
for c in codes:
    try: render(c); print('ok',c)
    except Exception as e: print('FAIL',c,repr(e))
