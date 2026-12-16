# Place recolored troops (cut out of the base art) on each house background from backgrounds/<code>.webp
# usage: python3 compose_units.py <base.png> <cutout.png> <out_dir> [codes...]
import sys, os, json, numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter
HERE=os.path.dirname(os.path.abspath(__file__)); ROOT=os.path.dirname(HERE)
v3=open(HERE+'/recolor_units_v3.py',encoding='utf-8').read()
base,cutp,outdir=sys.argv[1:4]; codes=sys.argv[4:]
sys.argv=[sys.argv[0],base,cutp,outdir]
ns={'__file__':HERE+'/recolor_units_v3.py'}
exec(v3[:v3.index('\ndef render(code):')],ns)
g=ns; im,wm,wg,lum,refm,refg,H,W,A0=[g[k] for k in ('im','wm','wg','lum','refm','refg','H','W','A0')]
tint,lift,sci,field_colors=g['tint'],g['lift'],g['sci'],g['field_colors']
yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
A=np.clip(A0,0,1)
# optional: shrink the group and push it right, anchored at the bottom-right (env GROUP_SCALE)
SC=float(os.environ.get('GROUP_SCALE',1))
def warp(arr):
    if SC==1: return arr
    import cv2
    ys,xs=np.where(A>0.5); ax,ay=W-8,int(ys.max())
    M=np.float32([[SC,0,ax*(1-SC)],[0,SC,ay*(1-SC)]])
    return cv2.warpAffine(arr.astype(np.float32),M,(W,H),flags=cv2.INTER_LINEAR,borderValue=0)
A=warp(A)
# contact shadow under the feet + soft long shadow
foot=np.zeros((H,W),np.float32)
cols=np.where(A.max(0)>0.5)[0]
bottom=np.array([np.where(A[:,x]>0.5)[0].max() if A[:,x].max()>0.5 else 0 for x in range(W)])
for x in cols: foot[max(bottom[x]-6,0):min(bottom[x]+10,H),x]=1
shadow=np.clip(gaussian_filter(foot,(10,26))*2.2,0,0.75)
ground=np.clip(gaussian_filter((A>0.5).astype(np.float32),(4,60))*np.clip((yy-H*0.80)/(H*0.12),0,1)*1.5,0,0.5)

def render(code):
    field,charge,_,_=sci(code)
    Ac=lift(field); Bc=lift(charge)
    c1,c2,share,sep=field_colors(code)
    if share>0.22 and sep>0.35: Ac=lift(c1); Bc=lift(c2)
    if code=='house_targaryen': Ac=np.array([0.10,0.09,0.09])
    fig=im*(1-wm[...,None])+tint(Ac,lum,refm)*wm[...,None]
    fig=fig*(1-wg[...,None])+tint(Bc,lum,refg)*wg[...,None]
    if os.environ.get('NEUTRAL_STEEL'):
        # steel and mail: remove the warm cast from low-saturation, non-cloth pixels
        mx=im.max(-1); mn=im.min(-1); sat=(mx-mn)/(mx+1e-6)
        k=np.clip((0.42-sat)/0.2,0,1)*(1-np.clip(wm+wg,0,1))*0.75
        grey=fig.mean(-1,keepdims=True)*np.array([0.97,1.0,1.05])
        fig=fig*(1-k[...,None])+grey*k[...,None]
    fig=warp(fig)
    bg=np.asarray(Image.open(f'{ROOT}/backgrounds/{code}.webp').convert('RGB').resize((W,H))).astype(np.float32)/255
    if os.environ.get('DIM_BG'):
        k=float(os.environ['DIM_BG']); g=bg.mean(-1,keepdims=True)
        bg=(bg*0.6+g*0.4)*k          # darker and a little desaturated: a somber mood
    amb=bg.reshape(-1,3).mean(0)
    # shadows on the background
    bg=bg*(1-(shadow+ground)[...,None])
    # the background light on the troops: soft rim from the left (where the emblem glows)
    edge=np.clip(A-gaussian_filter(A,3),0,1)*np.clip((W*0.8-xx)/(W*0.6),0,1)
    glow=np.clip(bg.max(-1,keepdims=True),0,1)
    fig=np.clip(fig+edge[...,None]*np.clip(amb*1.8,0,1)*0.45,0,1)
    fig=fig*0.92+fig*amb/max(amb.mean(),0.05)*0.08        # a touch of the house light
    out=bg*(1-A[...,None])+fig*A[...,None]
    o=Image.fromarray((np.clip(out,0,1)*255+0.5).astype(np.uint8))
    o.save(f'{outdir}/{code}_full.png')
    o.resize((960,int(H*960/W)),Image.LANCZOS).save(f'{outdir}/{code}.webp','WEBP',quality=84)

os.makedirs(outdir,exist_ok=True)
codes=codes or list(json.load(open(ROOT+'/sigils/colors.json')).keys())
for c in codes:
    try: render(c); print('ok',c)
    except Exception as e: print('FAIL',c,repr(e))
