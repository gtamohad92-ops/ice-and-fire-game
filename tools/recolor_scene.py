# Recolor the magenta (#FF00FF) cloth in a full scene to each house's colour (same rule as the units).
# usage: python3 recolor_scene.py <scene.png> <out_dir> [codes...]   -> <out_dir>/<code>.webp (1200x800)
import sys, os, json, numpy as np
from PIL import Image
_pct=np.percentile
np.percentile=lambda a,q,*k,**kw: _pct(a,q,*k,**kw) if np.size(a) else 0.5
HERE=os.path.dirname(os.path.abspath(__file__)); ROOT=os.path.dirname(HERE)
scene,outdir=sys.argv[1:3]; codes=sys.argv[3:]
v3=open(HERE+'/recolor_units_v3.py',encoding='utf-8').read()
sys.argv=[sys.argv[0],scene,scene,outdir]
ns={'__file__':HERE+'/recolor_units_v3.py'}
exec(v3[:v3.index('\ndef render(code):')],ns)
im,wm,lum,refm=[ns[k] for k in ('im','wm','lum','refm')]
tint,lift,sci,field_colors=ns['tint'],ns['lift'],ns['sci'],ns['field_colors']
os.makedirs(outdir,exist_ok=True)
codes=codes or list(json.load(open(ROOT+'/sigils/colors.json')).keys())
for code in codes:
    field,charge,_,_=sci(code); Ac=lift(field)
    c1,c2,share,sep=field_colors(code)
    if share>0.22 and sep>0.35: Ac=lift(c1)
    if code=='house_targaryen': Ac=np.array([0.10,0.09,0.09])
    out=im*(1-wm[...,None])+tint(Ac,lum,refm)*wm[...,None]
    o=Image.fromarray((np.clip(out,0,1)*255+0.5).astype(np.uint8))
    o.resize((1200,800),Image.LANCZOS).save(f'{outdir}/{code}.webp','WEBP',quality=86)
    print(code)
