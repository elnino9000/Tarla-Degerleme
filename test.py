import urllib.request, json, math, gzip, collections
def get(u): 
    r=urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'TarlaAnaliz/1.0'}),timeout=40); b=r.read()
    return b if b[:2]!=b'\x1f\x8b' else gzip.decompress(b)
tj=json.loads(get('https://tiles.openfreemap.org/planet'))
print('TILEJSON',tj.get('tiles'),tj.get('maxzoom'),[l['id'] for l in tj.get('vector_layers',[])])
def varint(b,i):
    r=0;s=0
    while True:
        x=b[i];i+=1;r|=(x&0x7f)<<s;s+=7
        if x<0x80: return r,i
def fields(b):
    i=0;out=[]
    while i<len(b):
        k,i=varint(b,i); f=k>>3; w=k&7
        if w==0: v,i=varint(b,i)
        elif w==2: n,i=varint(b,i); v=b[i:i+n]; i+=n
        elif w==1: v=b[i:i+8]; i+=8
        elif w==5: v=b[i:i+4]; i+=4
        out.append((f,w,v))
    return out
def packed(b):
    i=0;r=[]
    while i<len(b):
        v,i=varint(b,i); r.append(v)
    return r
lat,lon=40.4349,27.1197; z=14
n=2**z; tx=int((lon+180)/360*n); ty=int((1-math.log(math.tan(math.radians(lat))+1/math.cos(math.radians(lat)))/math.pi)/2*n)
url=tj['tiles'][0].replace('{z}',str(z)).replace('{x}',str(tx)).replace('{y}',str(ty))
b=get(url); print('KARO',url,len(b))
import struct
for f,w,lb in fields(b):
    if f!=3: continue
    L=fields(lb); name=[v for ff,ww,v in L if ff==1][0].decode()
    keys=[v.decode() for ff,ww,v in L if ff==3]
    vals=[]
    for ff,ww,v in L:
        if ff==4:
            vf=fields(v)[0]
            if vf[0]==1: vals.append(vf[2].decode())
            elif vf[0]==2: vals.append(struct.unpack('<f',vf[2])[0])
            elif vf[0]==3: vals.append(struct.unpack('<d',vf[2])[0])
            else: vals.append(vf[2])
    feats=[v for ff,ww,v in L if ff==2]
    ornek=collections.Counter()
    names=[]
    for fb in feats:
        F=fields(fb); tags=[]
        for ff,ww,v in F:
            if ff==2: tags=packed(v)
        d={keys[tags[i]]:vals[tags[i+1]] for i in range(0,len(tags),2)}
        ornek[(d.get('class'),d.get('subclass'))]+=1
        if d.get('name'): names.append(d.get('name'))
    print('KATMAN',name,len(feats),dict(ornek.most_common(10)),names[:8])
