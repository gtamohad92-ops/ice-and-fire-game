# Cut troops out of a unit image: rembg, then drop small stray blobs and faint ground at the bottom.
# usage: python3 cut_unit.py <base.png> <cut.png>   (prints the green hue histogram)
import sys, numpy as np
from PIL import Image
from rembg import remove, new_session
from scipy.ndimage import label, binary_dilation
im=Image.open(sys.argv[1]).convert('RGB')
c=np.asarray(remove(im, session=new_session('isnet-general-use'))).copy()
a=c[...,3].astype(float)/255
lab,n=label(a>0.4); sizes=np.bincount(lab.ravel()); keep=np.zeros_like(sizes,bool); keep[1:]=sizes[1:]>0.02*sizes[1:].sum()
mask=keep[lab]; a=np.where(mask|(a<0.4),a,0)*binary_dilation(mask,iterations=3)
# fill enclosed holes (e.g. shield faces the cutter mistook for background)
from scipy.ndimage import binary_fill_holes
filled=binary_fill_holes(a>0.5); a=np.where(filled&(a<0.5),1.0,a)
H=a.shape[0]; yy=np.arange(H)[:,None]; a=np.where((yy>0.86*H)&(a<0.8),0,a)
c[...,3]=(a*255).astype(np.uint8); Image.fromarray(c).save(sys.argv[2])
hsv=np.asarray(im.convert('HSV')).astype(float); h=hsv[...,0]/255*360; s=hsv[...,1]/255
hist,e=np.histogram(h[(a>0.5)&(s>0.25)],bins=36,range=(0,360))
print([(int(e[i]),int(v)) for i,v in enumerate(hist) if v>3000 and 40<=e[i]<=160])
