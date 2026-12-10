import urllib.request,re
for u in ['https://www.nufusune.com/yenisehir-ilce-nufusu-bursa','https://www.nufusune.com/yenisehir-ilce-nufusu-mersin']:
    try:
        r=urllib.request.urlopen(urllib.request.Request(u,headers={'User-Agent':'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36','Accept-Language':'tr-TR'}),timeout=30)
        h=r.read().decode('utf8','replace'); print(u,r.status,len(h)); print(re.findall(r'20\d\d[^<]{0,5}</div>\s*<div[^>]*>([\d.]+)',h)[:5])
    except Exception as e: print(u,'HATA',e)
