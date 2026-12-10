import urllib.request, json, gzip, struct, math, sys
def get(url, rng=None):
    h={'User-Agent':'TarlaAnaliz/1.0'}
    if rng: h['Range']='bytes=%d-%d'%rng
    r=urllib.request.urlopen(urllib.request.Request(url,headers=h),timeout=40)
    return r.status, r.read(), dict(r.headers)
for u in ['https://stac.overturemaps.org/catalog.json','https://labs.overturemaps.org/stac/catalog.json']:
    try:
        s,b,h=get(u); print('STAC',u,s,b[:600])
    except Exception as e: print('STAC fail',u,e)
cands=[]
for rel in ['2026-11-18.0','2026-11-18','2026-10-21.0','2026-10-21']:
    for host in ['https://overturemaps-extras-us-west-2.s3.us-west-2.amazonaws.com/tiles/%s/places.pmtiles','https://overturemaps-tiles-us-west-2-beta.s3.amazonaws.com/%s/places.pmtiles']:
        u=host%rel
        try:
            s,b,h=get(u,(0,126)); print('OK',u,s,b[:7],h.get('Content-Range')); cands.append(u)
        except Exception as e: print('fail',u,e)
if not cands: sys.exit()
U=cands[0]
s,hd,_=get(U,(0,126))
def u64(o): return struct.unpack('<Q',hd[o:o+8])[0]
rootOff,rootLen,metaOff,metaLen,leafOff,leafLen,dataOff,dataLen=[u64(8+8*i) for i in range(8)]
icomp=hd[97]; tcomp=hd[98]; ttype=hd[99]; minz=hd[100]; maxz=hd[101]
print('hdr',rootOff,rootLen,leafOff,leafLen,dataOff,'icomp',icomp,'tcomp',tcomp,'ttype',ttype,minz,maxz)
def dec(b,c): return gzip.decompress(b) if c==2 else b
_,m,_=get(U,(metaOff,metaOff+metaLen-1)); print('meta',dec(m,icomp)[:1500])
def varint(b,i):
    r=0;s=0
    while True:
        x=b[i];i+=1;r|=(x&0x7f)<<s
        if x<0x80: return r,i
        s+=7
def dir_(b):
    n,i=varint(b,0); ids=[];l=0
    for _ in range(n):
        v,i=varint(b,i); l+=v; ids.append(l)
    rl=[];
    for _ in range(n): v,i=varint(b,i); rl.append(v)
    ln=[]
    for _ in range(n): v,i=varint(b,i); ln.append(v)
    of=[]
    for k in range(n):
        v,i=varint(b,i)
        if v==0 and k>0: of.append(of[k-1]+ln[k-1])
        else: of.append(v-1)
    return list(zip(ids,rl,ln,of))
def zxy2id(z,x,y):
    acc=sum(4**t for t in range(z)) if z>0 else 0
    # hilbert
    n=2**z; d=0; s=n//2; xx,yy=x,y
    while s>0:
        rx=1 if (xx&s)>0 else 0; ry=1 if (yy&s)>0 else 0
        d+=s*s*((3*rx)^ry)
        if ry==0:
            if rx==1: xx=s-1-xx; yy=s-1-yy
            xx,yy=yy,xx
        s//=2
    return acc+d
def find(tid):
    _,b,_=get(U,(rootOff,rootOff+rootLen-1)); d=dir_(dec(b,icomp))
    for depth in range(4):
        e=None
        lo,hi=0,len(d)-1
        while lo<=hi:
            mid=(lo+hi)//2
            if d[mid][0]<=tid: e=d[mid]; lo=mid+1
            else: hi=mid-1
        if e is None: return None
        if e[1]>0:
            if tid< e[0]+e[1]: return (dataOff+e[3],e[2])
            return None
        _,b,_=get(U,(leafOff+e[3],leafOff+e[3]+e[2]-1)); d=dir_(dec(b,icomp))
    return None
for (lat,lon,nm) in [(40.4349,27.1197,'Degirmencik'),(40.024,30.181,'Sogut'),(40.117,30.2417,'Tuzakli')]:
  for z in [14,13,12]:
    n=2**z; x=int((lon+180)/360*n); y=int((1-math.log(math.tan(math.radians(lat))+1/math.cos(math.radians(lat)))/math.pi)/2*n)
    f=find(zxy2id(z,x,y))
    if not f: print(nm,z,'yok'); continue
    _,t,_=get(U,(f[0],f[0]+f[1]-1)); t=dec(t,tcomp)
    # minimal mvt decode: layer names + keys + some values
    def fields(b):
        i=0;out=[]
        while i<len(b):
            k,i=varint(b,i); fn,w=k>>3,k&7
            if w==0: v,i=varint(b,i)
            elif w==2: L,i=varint(b,i); v=b[i:i+L]; i+=L
            elif w==1: v=b[i:i+8];i+=8
            elif w==5: v=b[i:i+4];i+=4
            out.append((fn,v))
        return out
    for fn,lb in fields(t):
        if fn!=3: continue
        L=fields(lb); name=[v for f2,v in L if f2==1][0].decode()
        keys=[v.decode() for f2,v in L if f2==3]
        vals=[]
        for f2,v in L:
            if f2==4:
                for f3,vv in fields(v):
                    if f3==1: vals.append(vv.decode('utf8','replace'))
        feats=sum(1 for f2,v in L if f2==2)
        print(nm,z,'layer',name,'feats',feats,'keys',keys[:40]); print('  vals',vals[:80])
    break
