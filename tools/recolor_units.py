import sys, json, numpy as np
from PIL import Image
from scipy.ndimage import maximum_filter, binary_erosion, distance_transform_edt
BASE='/tmp/rc/peasants_base.png'
SIG='/home/claude/ice-and-fire-game/sigils/'
src=Image.open(BASE).convert('RGB')
im=np.asarray(src).astype(np.float32)/255
H,W,_=im.shape
r,g,b=im[...,0],im[...,1],im[...,2]
mx=im.max(-1); mn=im.min(-1); sat=(mx-mn)/(mx+1e-6)
lum=0.299*r+0.587*g+0.114*b
hue=np.asarray(src.convert('HSV')).astype(np.float32)[...,0]/255*360
def hw(center,half):
    d=np.abs((hue-center+180)%360-180); return np.clip((half-d)/(half*0.35),0,1)
sw=np.clip((sat-0.14)/0.22,0,1)
wm=hw(305,42)*sw; wg=hw(95,38)*sw
wm=np.maximum(wm, maximum_filter(wm,3)*(hw(305,60)*np.clip((sat-0.08)/0.2,0,1)))
wg=np.maximum(wg, maximum_filter(wg,3)*(hw(95,55)*np.clip((sat-0.08)/0.2,0,1)))
refm=np.median(lum[wm>0.9]); refg=np.median(lum[wg>0.9])
# flag zone
flag=np.zeros_like(wm); flag[:335,620:]=wm[:335,620:]
fm=flag>0.5
cols=np.where(fm.any(0))[0]; X0,X1=cols.min(),cols.max()
top=np.full(W,-1.0); bot=np.full(W,-1.0)
for x in range(X0,X1+1):
    ys=np.where(fm[:,x])[0]
    if len(ys): top[x]=ys.min(); bot[x]=ys.max()
# smooth edges
k=15
valid=top>=0
for arr in (top,bot):
    v=arr.copy(); s=np.convolve(np.where(valid,v,0),np.ones(k),'same'); c=np.convolve(valid.astype(float),np.ones(k),'same'); arr[valid]=(s/np.maximum(c,1))[valid]

import os
from PIL import ImageFilter
INSET={'house_cassel','house_bracken','house_redfort','house_ryswell'}
SEME={'house_royce'}
INSET_FULL={'house_bracken','house_redfort','house_ryswell'}
def load_sigil(code):
    p=f'/tmp/rc/orig/{code}.png'
    return Image.open(p if os.path.exists(p) else SIG+code+'.webp').convert('RGBA')
def sigil_colors_and_tex(code, sg=None, depth=0):
    if sg is None: sg=np.asarray(load_sigil(code)).astype(np.float32)/255
    a=sg[...,3]>0.5
    n=a.shape[0]
    inner=binary_erosion(a,iterations=max(2,int(n*0.06)))
    ring=inner & ~binary_erosion(inner,iterations=max(2,int(n*0.05)))
    field=np.median(sg[...,:3][ring],0)
    d=np.linalg.norm(sg[...,:3]-field,axis=-1)
    cm=np.clip((d-0.10)/0.18,0,1)*inner
    ch=cm>0.5
    charge=np.median(sg[...,:3][ch],0) if ch.sum()>20 else np.clip(1-field,0,1)
    ys,xs=np.where(cm>0.3)
    if len(ys)<20: ys,xs=np.where(inner)
    y0,y1,x0,x1=ys.min(),ys.max()+1,xs.min(),xs.max()+1
    fill=(cm[y0:y1,x0:x1]>0.5).mean()
    _px=sg[...,:3][ring]; _fr=(np.linalg.norm(_px-np.median(_px,0),axis=1)>0.2).mean()
    _iy,_ix=np.where(inner); _iw=_ix.max()-_ix.min()+1; _ih=_iy.max()-_iy.min()+1
    if depth==0 and code in INSET_FULL:
        from scipy.ndimage import binary_fill_holes, label
        outer=field
        far=inner & (np.linalg.norm(sg[...,:3]-outer,axis=-1)>0.3)
        q=np.round(sg[...,:3][far]*8)/8
        vals,counts=np.unique(q,axis=0,return_counts=True); ib=vals[counts.argmax()]
        ibm=inner & (np.linalg.norm(sg[...,:3]-ib,axis=-1)<0.22)
        lab,nl=label(ibm); 
        if nl>1:
            sizes=np.bincount(lab.ravel()); sizes[0]=0; ibm=lab==sizes.argmax()
        region=binary_fill_holes(ibm)
        chm=region & ~ibm
        ys2,xs2=np.where(chm)
        y0,y1,x0,x1=ys2.min(),ys2.max()+1,xs2.min(),xs2.max()+1
        ibc=np.median(sg[...,:3][ibm],0)
        chc=np.median(sg[...,:3][chm],0)
        return ibc, outer, sg[y0:y1,x0:x1,:3], chm[y0:y1,x0:x1].astype(np.float32)
    if depth==0 and code in INSET:
        sub=sg[y0:y1,x0:x1].copy(); sub[...,3]=(cm[y0:y1,x0:x1]>0.5).astype(np.float32)
        try:
            res=sigil_colors_and_tex(code, sub, 1)
            if res[2].size>100: return res
        except Exception: pass
    px=sg[...,:3][ring]; frac=(np.linalg.norm(px-np.median(px,0),axis=1)>0.2).mean()
    iys,ixs=np.where(inner); iw=ixs.max()-ixs.min()+1
    cov=(cm>0.5).sum()/max(inner.sum(),1)
    ih=iys.max()-iys.min()+1
    complex_=frac>0.3 or (cov>0.65 and (x1-x0)/iw>0.85) or code in SEME or (depth==1 and code in INSET_FULL)
    if complex_:
        widths=inner.sum(1); full=np.where(widths>=widths.max()*0.92)[0]
        r0,r1=full.min(),full.max()+1
        mid=(r0+r1)//2; cs=np.where(inner[mid])[0]; pad=int(len(cs)*0.02)
        crop=sg[r0:r1, cs.min()+pad:cs.max()+1-pad, :3]
        # field/charge colors from the crop's two dominant colours
        flat=crop.reshape(-1,3); med=np.median(flat,0)
        far=flat[np.linalg.norm(flat-med,axis=1)>0.25]
        field=med; charge=np.median(far,0) if len(far)>50 else np.clip(1-med,0,1)
        return field, charge, crop, None
    tex=sg[y0:y1,x0:x1,:3]; alpha=cm[y0:y1,x0:x1]
    return field, charge, tex, alpha
def lift(c):
    L=0.299*c[0]+0.587*c[1]+0.114*c[2]
    return c+(0.15-L) if L<0.15 else c
def tint(col,l,ref):
    f=l/ref
    out=np.where(f[...,None]<=1, col*f[...,None], col+(1-col)*np.clip(f-1,0,1)[...,None]*0.9)
    return np.clip(out,0,1)
def render(code,out,width=960):
    field,charge,tex,alpha=sigil_colors_and_tex(code)
    A=lift(field); B=lift(charge)
    res=im*(1-wm[...,None])+tint(A,lum,refm)*wm[...,None]
    res=res*(1-wg[...,None])+tint(B,lum,refg)*wg[...,None]
    # build flag texture: uniform field + extracted charge, centered, ~78% of flag height
    fh=int(np.nanmedian((bot-top)[valid])); fw=X1-X0+1
    T=np.ones((fh,fw,3),np.float32)*field
    if alpha is None:
        th,tw=tex.shape[:2]; nw=max(1,int(tw*fh/th))
        cimg=np.asarray(Image.fromarray((tex*255).astype(np.uint8)).resize((nw,fh),Image.LANCZOS).filter(ImageFilter.UnsharpMask(radius=2,percent=70,threshold=2))).astype(np.float32)/255
        start=int(fw*0.45-nw/2); band=max(3,int(nw*0.06))
        bv=max(cimg[:, :band*2].std(axis=1).mean(), cimg[:, -band*2:].std(axis=1).mean())
        if bv>0.10:
            for x in range(fw):
                k=(x-start)//nw; off=(x-start)%nw
                T[:,x]=cimg[:, off if k%2==0 else nw-1-off]
        else:
            Lc=np.median(cimg[:, :band], axis=1); Rc=np.median(cimg[:, -band:], axis=1)
            T[:, :max(start,0)]=Lc[:,None,:]
            if start+nw<fw: T[:, start+nw:]=Rc[:,None,:]
            x0=max(start,0); x1=min(start+nw,fw)
            T[:, x0:x1]=cimg[:, x0-start:x1-start]
            for sx in (start, start+nw):
                for d in range(-band, band):
                    x=sx+d
                    if 0<x<fw-1: T[:,x]=(T[:,x-1]+T[:,x]+T[:,x+1])/3
    else:
        th,tw=tex.shape[:2]
        sc=min(fh*0.84/th, fw*0.52/tw)
        nh,nw=max(1,int(th*sc)),max(1,int(tw*sc))
        timg=Image.fromarray((tex*255).astype(np.uint8)).resize((nw,nh),Image.LANCZOS).filter(ImageFilter.UnsharpMask(radius=2,percent=80,threshold=2))
        aimg=Image.fromarray((alpha*255).astype(np.uint8)).resize((nw,nh),Image.LANCZOS)
        st=np.asarray(timg).astype(np.float32)/255; sa=np.asarray(aimg).astype(np.float32)[...,None]/255
        ox=int(fw*0.45-nw/2); oy=int(fh*0.5-nh/2)
        T[oy:oy+nh, ox:ox+nw]=T[oy:oy+nh, ox:ox+nw]*(1-sa)+st*sa
    # warp onto flag
    ys,xs=np.where(flag>0.02)
    u=(xs-X0)/(fw-1); v=(ys-top[xs])/np.maximum(bot[xs]-top[xs],1)
    u=np.clip(u,0,1); v=np.clip(v,0,1)
    samp=T[(v*(fh-1)).astype(int),(u*(fw-1)).astype(int)]
    shadef=np.clip((lum[ys,xs]/refm-1)*0.85+1,0.5,1.3)
    col=np.where(shadef[:,None]<=1, samp*shadef[:,None], samp+(1-samp)*(shadef[:,None]-1)*0.6)
    w=flag[ys,xs][:,None]
    res[ys,xs]=res[ys,xs]*(1-w)+np.clip(col,0,1)*w
    full=Image.fromarray((res*255).astype(np.uint8)); full.save(out.replace('.webp','_full.png'))
    img=full.resize((width,int(H*width/W)),Image.LANCZOS)
    img.save(out,'WEBP',quality=84)
    return field,charge
if __name__=='__main__':
    for code in sys.argv[1:]:
        f,c=render(code,f'/tmp/rc/{code}.webp'); print(code,(f*255).astype(int),(c*255).astype(int))
