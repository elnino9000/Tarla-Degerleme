import re, urllib.request, urllib.parse, email.utils
def k(s): return s.replace('I','ı').replace('İ','i').lower()
ekler=['larından','lerinden','larının','lerinin','ları','leri','lar','ler','ndan','nden','nın','nin','nun','nün','yla','yle','dan','den','tan','ten','nda','nde','sı','si','su','sü','ın','in','un','ün','da','de','ta','te','ya','ye','yı','yi','yu','yü','la','le','na','ne','ı','i','u','ü','a','e']
def govde(w):
    g=w
    for _ in range(3):
        e=next((x for x in ekler if g.endswith(x) and len(g)-len(x)>=3),None)
        if not e: break
        g=g[:-len(e)]
    return g
genel={govde(k(w)) for w in open('genel.txt').read().split()}
iller=[k(x) for x in open('iller.txt').read().split(',')]
def rss(q):
    out={}
    try: x=urllib.request.urlopen(urllib.request.Request('https://news.google.com/rss/search?hl=tr&gl=TR&ceid=TR:tr&q='+urllib.parse.quote(q),headers={'User-Agent':'x'}),timeout=30).read().decode()
    except Exception as e: print('HATA',e); return out
    for it in re.findall(r'<item>([\s\S]*?)</item>',x):
        t=re.search(r'<title>([\s\S]*?)</title>',it).group(1); s=(re.search(r'<source[^>]*>([\s\S]*?)</source>',it) or [None,''])[1]
        t=t.replace('&amp;','&').replace('&#39;',"'").replace('&quot;','"')
        if s and t.endswith(' - '+s): t=t[:-len(s)-3]
        d=re.search(r'<pubDate>(.*?)</pubDate>',it); y=email.utils.parsedate(d.group(1))[0] if d else None
        out[t]=(s,y)
    return out
def kelimeler(t):
    r=[]
    for p in re.split(r'\s+',t):
        p=re.split(r"['’`]",p)[0]
        r+= [w for w in re.split(r'[^A-Za-zÇĞİÖŞÜÂÎÛçğıöşüâîû]+',p) if w]
    return r
def govdeler(t,ka,yer):
    s=set()
    for w in kelimeler(t):
        kw=k(w)
        if len(kw)<3: continue
        g=govde(kw)
        if g in genel or kw in genel or g in yer or g.startswith(ka): continue
        s.add((g,kw))
    return s
for ad,ilce,il in [('Değirmencik','Biga','Çanakkale'),('Şirince','Selçuk','İzmir'),('Adatepe','Ayvacık','Çanakkale'),('Cumalıkızık','Yıldırım','Bursa'),('Gölyazı','Nilüfer','Bursa'),('Kozak','Bergama','İzmir')]:
    ka=k(ad); ham={}
    for q in [f'"{ad}" {ilce} {il}',f'"{ad} köyü" {ilce}',f'"{ad} köyü"',f'"{ad} köyünün"',f'"{ad}" {ilce} (ünlü OR meşhur OR "ile bilinen" OR "ile tanınan" OR hasat OR üretici OR kooperatif OR belgesel)',f'"{ad}" kooperatif']:
        ham.update(rss(q))
    bg=rss(f'"{ilce}" {il}'); bg.update(rss(f'"{ilce}"'))
    kal=re.compile(r'(^|[^a-zçğıöşüâîû])'+re.escape(ka)+r'\s?(köy|mahalle)')
    yer={govde(ka),govde(k(ilce)),govde(k(il))}
    hab=[]
    for t,(s,y) in ham.items():
        kt=' '+k(t)+' '
        if not (kal.search(kt) or (re.search(r'(^|[^a-zçğıöşüâîû])'+ka,kt) and (k(ilce) in kt or k(il) in kt))): continue
        if any(re.search(r'(^|[^a-zçğıöşüâîû])'+i+r'($|[^a-zçğıöşüâîû]|[\'’])',kt) for i in iller if i!=k(il)): continue
        hab.append((t,(s,y)))
    bgsay={}
    bgt=[t for t in bg if ka not in k(t)]
    for t in bgt:
        for g,_ in govdeler(t,ka,yer): bgsay[g]=bgsay.get(g,0)+1
    kume=[]
    for t,(s,y) in hab:
        gs=govdeler(t,ka,yer); st={g for g,_ in gs}
        for c in kume:
            if st and len(st & c['st'])/len(st | c['st'])>=0.4:
                c['k'].add(s); c['y'].add(y); c['gs']|=gs; break
        else: kume.append({'t':t,'st':st,'gs':set(gs),'k':{s},'y':{y}})
    say={}
    for c in kume:
        for g in {g for g,_ in c['gs']}:
            x=say.setdefault(g,{'h':[],'k':set(),'b':{},'y':set()}); x['h'].append(c['t']); x['k']|=c['k']; x['y']|={y for y in c['y'] if y}
            for gg,kw in c['gs']:
                if gg==g: x['b'][kw]=1
    n=max(len(kume),1); nb=max(len(bgt),1)
    kon=[(g,v) for g,v in say.items() if len(v['h'])>=3 and len(v['k'])>=2 and len(v['y'])>=2 and len(v['h'])/n >= 3*(bgsay.get(g,0)+1)/nb]
    kon.sort(key=lambda e:-len(e[1]['h']))
    print('==',ad,'köy',len(hab),'öykü',len(kume),'ilçe',len(bgt))
    for g,v in kon[:8]: print('  ',sorted(v['b'],key=len)[0],len(v['h']),sorted(v['y']),'ilçede',bgsay.get(g,0),'|',v['h'][0][:80])
