# Tarla Analiz – değişmez kurallar

Bu uygulamada çalışan herkes (Claude dahil) bu kurallara uyar:

1. **Uygulama asla öngöremez, tahmin yürütemez.** Eğim ve iklim dışında hiçbir veriyi kendince yorumlayamaz.
   İklim (kullanıcı isteği, 15 Aralık 2026: "yaz için 25 °C sıcak sayılmaz, Denizli 38'i görüyor; bilgiler gerçekten
   uzak gibi"): HİSSEDİLEN değerler. Yaz hükmü yaz GÜNDÜZLERİNİN ortalamasından (Haziran–Ağustos günlük en yüksek;
   ≥35 çok sıcak, ≥31 sıcak, ≥27 ılık, altı serin); kış hükmü kış GECELERİNİN ortalamasından (Aralık–Şubat günlük
   en düşük; ≤−6 çok soğuk, ≤−1 soğuk, ≤4 serin, üstü ılık; Denizli 3 °C serin). Gün ortalaması (gece + gündüz) hüküm için kullanılmaz.
   Yanında: yılın en sıcak günü / en soğuk gecesi (10 yılın ortalaması), yaz geceleri / kış gündüzleri, 35°'yi geçen
   gün, don gecesi, kar günü. Aylara göre gündüz–gece şeridi YOK (kullanıcı kaldırttı, 15 Aralık 2026).
   Yağış Türkiye ortalamasına (573 mm) göre: <350 kurak, <480 az yağışlı, <680 orta (Türkiye ortalaması kadar),
   <1000 bol yağışlı, üstü çok bol yağışlı.
   Nüfus (kullanıcı isteği): TEK nüfus bölümü (parsel sayfasındaki tablo); son 10 yılın değişimi sabit eşiklerle
   tek başlıkta (artıyor / hafif artıyor / yerinde sayıyor / hafif azalıyor / azalıyor / hızla azalıyor), son 3 yıl
   farklıysa ayrıca, bu bölümün başında yazılır. Köy bilgilerinde ayrı nüfus kartı yoktur (iki kez yazılmaz).
   Köy düzeyinde göç / ölüm verisi yayımlanmadığı için "göç veriyor" gibi sebep yazılmaz.
   Bölge (kullanıcı isteği): parsel sayfasındaki "Bölge" başlığında arazi şekli ve tek satırlık "Kısaca" özeti
   sabit eşiklerle ölçümden kurulur (27. madde); dayandığı rakamlar aynı başlıkta yazılır.
2. **Çevrede ev ya da yapı görünmesi imar olduğu anlamına gelmez.** Evler kaçak yapı olabilir.
   "Köy içi", "köy civarı", "imarlı" gibi hükümler resmi kaynakla teyit edilmeden yazılmaz.
3. **Sorgulanmamış, teyit edilmemiş hiçbir bilgi gösterilmez.** Bir bilgi çekilemediyse ya da bulunamadıysa
   o satır uygulamada da afişte de hiç gösterilmez (boş, "bilgi yok", "bulunamadı", "alınamadı" satırı olmaz).
   İstisnalar: Tapu Kadastro sorgu limiti dolduğunda verilerin eksik olduğunu söyleyen uyarı ve
   "Ön bakış" uyarısı (yeni parsel önce tapu çevre sorgusu yapılmadan açılır; "Tam analiz yap" ile tamamlanır).
   Ön bakış tapuya yalnızca en yakın haritadaki yolların üstünü sorar (en çok 3 sorgu): kadastro yolu mesafesi için.
   Tam analiz bütçesi 45 sorgu: kenarlar en çok 16 parça, çevre halkası 60 m, köye doğru ölçüm en çok 12 sorgu.
4. **Veriler kaynağından geldiği gibi gösterilir**; kendi kuralımızla elenmez, yanlışsa kaynak sorgulanır.
   Uygulamada ve afişte kaynak adı, "kaynak:" yazısı, açıklama / bilgi mesajı yazılmaz (kullanıcı isteği).
   İl için bütün ilçelerin toplam nüfusu yazılmaz; şehir merkezini oluşturan merkez ilçelerin toplamı yazılır
   (büyükşehirlerde sabit merkez ilçe listesi, diğerlerinde "Merkez" ilçe).
   Konum listesinde en yakın otoyol çıkışı da yol uzaklığıyla yazılır (tren istasyonu yazılmaz).
   Çevre düzeni planı (Bakanlığın açık plan servisi, 29 planlama bölgesi): parselin noktasındaki plan kararı
   olduğu gibi yazılır; içinde sit / koruma geçiyorsa "SİT / KORUMA ALANI" olarak kırmızı gösterilir.
   Yakındaki önemli ilçeler: 60 km içinde, nüfusu en az 50.000 olan en yakın 4 ilçe merkezi uzaklık ve süreyle yazılır.
   Konum ve uzaklıklar şema harita olmadan, yakından uzağa sıralı satırlarla; hizmetler de tek sütun sıralı.
5. Tapuda niteliği arsa, ev/bina/kargir/ahşap/konut, depo, ahır, ağıl olan parseller kullanıcının kararıyla
   "İmar izinli yerler" listesinde gösterilir (kaynak: tapu kaydı, mesafe ve ada/parsel ile).
   Bu liste, sorgulanan parselin kendisi için imar / köy içi hükmü vermez.
6. Alan büyüklüğü ya da kadastro yolu cephesinden imar / yapı izni sonucu çıkarılmaz (bağ evi satırı yoktur).
   Parselin niteliği her yerde tapuda ne yazıyorsa o yazılır.
7. **Köy içi** bilgisi yalnızca Tapu Kadastro'daki **mevki = "Köyiçi"** kaydından alınır (parselin kendisi ve
   komşuları için). Mevkisi Köyiçi olan parseller "İmar izinli yerler" listesine girer. Başka hiçbir
   işaretten (çevredeki ev, arsa, mesafe) köy içi sonucu çıkarılmaz.
8. **Hiçbir bilgi kırpılmaz, küçültülmez, atlanmaz** (temel kural). Uygulamada edinilen her bilgi afişte de
   aynen görünür. Bilgi çoksa afiş aşağı doğru uzar; sığdırmak için yazı küçültülmez, satır gizlenmez.
9. **Su kaynakları sade ve gerçekçi gösterilir:** bir yerleşimin yakınında adı bilinen bir göl, bir (nadiren iki) baraj
   ve bir nehir olur. Gösterilen: en yakın adlı baraj / gölet; ondan daha yakında (10 km içinde) seddesi kayıtlı adsız
   bir baraj varsa o da ("adı haritada kayıtlı değil" notuyla); en yakın adlı göl; en yakın adlı nehir / çay.
   3 km içindeki adlı dereler / çaylar ve parsele 1 km içindeki en yakın adsız dere. Seddesi olmayan adsız sular
   (maden çukuru, atık havuzu, birikinti, havuz) hiç gösterilmez. "Baraj gölü" gibi uydurma ad konmaz.
10. Kaba (yaklaşık) bir ölçümün yanılma payı mesafeden büyükse sayı yazılmaz (ör. deniz "3 km'den yakın, yaklaşık").
11. **Köy bilgileri (eski "Köy Özeti") parsel sayfasının parçasıdır** (kullanıcı isteği, Aralık 2026): ayrı sayfa / tuş
    yoktur; parsel sorgusuyla AYNI ANDA sorulur, yükleme çubuğu ORTAKTIR (analiz adımları + köy kaynakları birlikte).
    Kartlar parsel listesinde "Köy · <ad>" başlığında (kapak fotoğrafıyla) görünür ve afişe de aynen girer (8. madde).
    Tekrar yok: "köyün arazisi" kartı kaldırıldı (Bölge'de var); Bölge'de ürün satırı varsa "çevredeki bahçeler"
    yazılmaz; nüfus tek bölümde (1. madde).
    Yalnızca kaynağı gösterilebilen bilgi yazılır (Vikipedi cümlesi aynen, Türk Patent, TÜİK, OpenStreetMap,
    haberler). Haberler "Resmi kaynak / Yetkili açıklaması / Haber" diye ayrılır, kaynak ve tarihle yazılır.
    "Meşhur" yer = kendi Vikipedi/Wikidata kaydı olan yer; meşhur ürün = Türk Patent'te tescilli coğrafi işaret.
    Kaynağı bulunamayan başlık hiç gösterilmez. Tapu Kadastro'ya soru sorulmaz.
    Su durumu Köy Özeti'nde tek satırdır: parsele en yakın adlı barajın haberdeki son doluluk oranı (kaynak ve tarihle).
    Uygulama "sulu / kurak" hükmü vermez, su haberleri listelenmez.
    Kaynak adları ekranda yazılmaz; her kutu / satır dokununca kaynağını açar (haberlerde tarih yazılır).
    Köken: köyün kendi maddesi + Türkçe Vikipedi'de köy adını köken kelimesiyle aynı cümlede anan sayfalar +
    İngilizce Vikipedi köy maddesi (kelime karşılığı ve cümlesi) + başlığında köy ve köken kelimesi geçen haberler.
    Köy neyle anılıyor: KONU ÖRNEK LİSTESİ YAZILMAZ (üzüm, kasap, balık gibi örnekler kullanıcının örneğidir,
    kod bunlarla sınırlanmaz). Haberlerde köy: köy haberlerinin başlıklarında köyle kalıcı olarak birlikte geçen kelimeler
    (aynı haberin kopyaları tek sayılır; en az 3 haber, 2 yayın, 2 ayrı yıl; ilçenin genel haberlerinden en az 3 kat
    sık), haber sayısı ve son başlıkla. Başlık başka bir ili anıyorsa aynı adlı başka köyün haberidir, alınmaz. Vikipedi'de (köy maddesi + köy adını anan diğer maddeler) "bilinir / ünlü / üretilir / geçim" gibi her konuya
    uyan kalıplar aranır, cümle aynen yazılır. Kooperatif: başlıkta geçen "<köy> … Kooperatifi" adı.
    Köy hakkında: yalnızca köyün kendi Vikipedi maddesinden en çok 2 cümle (il / ilçe maddesinden cümle alınmaz).
    Burada doğanlar ve yeme içme bölümleri yoktur (kullanıcı isteği).
    Yatırım: SEKTÖR LİSTESİ YOK; köy ve 10 km içindeki köy / mahallelerin genel yatırım sözcükleri geçen haberleri.
    Resmi proje duyuruları ve sit tescilleri: ilin çevre il müdürlüğü duyuru listesinde köy ya da 10 km içindeki
    köy / mahalle adıyla geçenler (her tür proje; aşaması: başvuru / halk toplantısı / onay / olumsuz / sonlandı).
    Festival: tür listesi yok; başlıktaki "<ad> festivali / şenliği / panayırı / kermesi" adı, aynı ad tek satır.
    Çevredeki bahçeler (3 km, OpenStreetMap): haritada işli bahçe / bağ / ürün kayıtlarının tür yüzdeleri
    (tür listesiyle sınırlanmaz; yalnızca türü işli kayıtlar; en az 50 dönüm ve 3 kayıt yoksa gösterilmez).
    Köyde ne var (köy merkezine 1,5 km, OpenStreetMap).
    Köyün arazisi: köyün idari sınırı (yoksa köy merkezinin 2 km çevresi, başlıkta yazılır) içinde uydu arazi
    örtüsü haritasının (10 m, en güncel yıl) karadaki sınıf yüzdeleri (su / deniz hesaba girmez; dönüm yazılmaz;
    tek şerit + açık adlı satırlar; %1 altı "Diğer").
    Meşhur yer: aynı yerin parçaları tek satırda; doğada adı olan sıradan tepe / pınar / koy gösterilmez.
    Büyük tesisler (10 km): santraller (tür ve güçle), adı kayıtlı sanayi alanları, maden ocakları, boru hattı
    tesisleri, limanlar (OpenStreetMap) mutlaka gösterilir.
    İlçe geneli bilgi (ilçede üretim vb.) gösterilmez. Turizm: konaklama yerleri 10 km içinde en az 10 tane
    kayıtlıysa yazılır.
    Köy haberi sayılması için başlıkta köy adı "köyü / mahallesi" ile ya da ilçe / il adıyla birlikte geçmelidir
    (aynı adı soyadı olarak taşıyan kişilerin haberleri alınmaz).
12. **3B görünüm yalnızca gerçek ölçüdedir** (abartı seçeneği yok; abartı eğimi olduğundan dik gösterir).
    Parsel sayfasının üst haritasında komşu parseller çizilmez; 3B görünüm açılınca üst harita gizlenir (aynı görüntü iki kez olmaz). Eğim kesitleri gerçek
    oranda çizilir; Paylaş tuşu 3B görünümü ve insanlı eğim kesitini tek görselde paylaşır.
13. **Her kaynağın yedeği vardır; tek kaynağa bağlı kalınmaz.** Harita (Overpass): 5 sunucu (son 10 dakikada cevap
    veren önde; önce iki, sonra diğerleri aynı anda; sunucu başına en çok 2 eş zamanlı sorgu; son 90 sn'de hata veren sona alınır), 3 tur (aralar 5 / 15 sn,
    sorgu başına toplam en çok ~3 dk), boş cevap ikinci sunucuyla teyit edilir. Ana harita sorgusu hiç gelmezse OpenFreeMap vektör karoları (aynı
    OpenStreetMap verisi: yollar, dereler, göller, köyler, yerler, sanayi / ocak / orman alanları, koruma alanları;
    elektrik ve boru hatları bu kaynakta yoktur). Hizmet / tesis sorguları gelmezse Photon adres aramasında adıyla arama.
    Uzun bekleme kabul edilir (kullanıcı: eksiksiz tarama öncelikli).
    Hız (bilgi kaybetmeden): harita karoları ana sorguyla aynı anda iner; plan / nüfus sorguları en baştan başlar;
    dolu harita cevapları 7 gün saklanır (ön bakış → tam analiz, eksik tamamlama, Köy Özeti yeniden sormaz).
    Yükleme çubuğu yalnızca gerçekten biten işlerin oranıyla dolar; parsel sayfasının altında adım adım analiz süresi. Yol süresi: iki yol tarifi sunucusu.
    Adres: Nominatim → Photon. Yükseklik: Google → OpenTopoData → Open-Meteo. İklim: Open-Meteo → NASA POWER.
    Nüfus: TÜİK (nufusune) → Wikidata (yıllık seri) → harita etiketi. Haberler: Google Haberler → Bing Haberler.
    Uydu karosu: Esri → Google. Sayfa isteklerinde geçici sunucu hatası bir kez daha denenir.
14. **Arama tek etikete / tek kelimeye bağlı kalmaz.** Hizmet ve tesisler hem haritadaki etiketlerden hem de yerin
    ADINDAN (Türkçe yazılışlar, marka adları, yüzlerce ifade) aranır; termal otel gibi farklı kaydedilmiş yerler de bulunur.
15. **Eksik kalan analiz kendini tamamlar — ama kayıtlı parsel yeniden sorgulanmaz (kullanıcı isteği).** Daha önce
    sorgulanan parsel açılınca kayıtlı sonuç hemen gösterilir; yalnızca yarıda kalmış analiz kaldığı yerden sürer.
    Analiz sırasında bir kaynak yanıt vermediyse (harita, hizmetler, göl / deniz, projeler, merkezler) o kaynaklar
    ekranı kapatmadan ARKADA ve günde en çok BİR kez yeniden sorulur, mevcut sonuçla birleştirilir (tapudan gelen
    bilgiler korunur). Tapu limiti yüzünden eksik kalan analiz kendiliğinden tekrarlanmaz (yenile tuşuyla yapılır).
    Boş cevap (kırsalda Overture'da kayıt olmaması) "yanıt vermedi" sayılmaz. Köy Özeti az kartla dönerse sonuç saklanmaz, yeniden sorulur.
    Harita sorguları sunucuya verilen süre kadar beklenir (ana sorgu 55 sn). Yer adları karşılaştırılırken boşluk,
    tire, Türkçe harf ve "köyü / mahallesi" eki farkı sayılmaz. Karşılaştırma tablosunda bilgisi olmayan hücre "—",
    hiçbir parselde bilgisi olmayan satır gösterilmez.
16. **Kontrolden çıkan dersler (Kızıldağ / Manavgat kontrolü, Aralık 2026) — tüm parseller için geçerli:**
    - Otoyol çıkışı yalnızca trafiğe AÇIK otoyolun (highway=motorway / motorway_link) üzerindeki kavşaksa yazılır;
      yapımı süren otoyolun kavşağı konumda "çıkış" diye yazılmaz (projelerde "yapımı süren" olarak kalır).
    - Haritada Türkçe adı (name:tr) işli olmayıp yabancı adla kayıtlı yerlere Wikidata'daki Türkçe ad yazılır.
    - Tapudaki köy adı Türkçe harf hatalıysa (ı/i, ör. "Kizildağ") ve haritadaki köy kaydı aynı adın doğru
      yazılışıysa ekranda o yazılır; başka türlü ad değiştirilmez.
    - Su adlarında "Baraji" → "Barajı", "X Barajı Gölü" → "X Barajı".
    - Aynı yol / aynı proje iki satırda yazılmaz: asfalt / ana yol satırı yol listesindeki aynı yolun tapu durumunu
      taşır; projelerde aynı adlı parçalar, adlı parçanın 1 km içindeki adsız parçaları ve aynı yolun kavşak kolları
      (en yakını kalır) tek satıra iner. Satırın değeri etiketini tekrar etmez ("Asfalt yol · Asfalt yol" olmaz).
    - Köy Özeti sayfadan bağımsız sürer (sayfa kapansa / uygulamadan çıkılsa da), kartlar kaynak bittikçe görünür,
      biten özet telefonda 24 saat saklanır.
      Parsel analizi bitince Köy Özeti kendiliğinden arka planda başlar (tuşa basılınca hazır / yarı yolda olur).
      Her Köy Özeti kaynağı en çok 3 dk beklenir (takılan kaynak özeti durdurmaz). Duyuru sayfaları 5'er aynı anda.
    - Konumdaki bölgesel yerlerin altında ne oldukları yazılır: haritadaki kaydın türü (antik kent, tümülüs, kale,
      müze, plaj...) + Wikidata'daki Türkçe kısa açıklama. Vikipedi bağlantısı konmaz (kullanıcı isteği).
    - Parsele 50 m içindeki dere / kanal Parsel bölümünde "Parselin dibinde" satırıyla (türü, adı, metresi) ayrıca yazılır.
    - Havalimanı: askerî / özel / kapanmış / küçük pist sayılmaz; türü kayıtlı yolcu havalimanı varsa türü belirsiz
      pist (ör. Bodrum-Imsık) alınmaz. Araç yolundan 1 km'den uzak yerde (ada) araçla süre yazılmaz.
    - Ad yerine genel sözcük ("Beach", "Su birikintisi", "Gölet") ad sayılmaz; birikinti hiç gösterilmez.
    - "En yakın araç yolu" satırındaki yol, yol listesinde ikinci kez yazılmaz.
    - "Parselin dibinde" yazılan su, Altyapı ve su bölümünde tekrar yazılmaz; su satırının adı suyun kendi adıdır.
    - Geçmiş / bugün uydu fotoğrafları kilitlidir (sayfa kayarken harita kaymaz); bir dokunuş açar, bir dokunuş kilitler.
    - Hız sınırı: bir harita sorusu en çok 2,5 dk beklenir; dört sunucu da son 1 dk'da hata verdiyse tek tur denenir;
      deniz ve göl sorguları aynı anda. Hizmet sorgusu tek başına düşerse de adıyla yedek arama yapılır; o da boşsa
      hizmetler "alınamadı" sayılır ve parsel açılınca yeniden sorulur.
      Hizmetler yedek aramadan geldiyse eksik işaretlenir; parsel açılınca harita sunucularına yeniden sorulur.
    - Yakındaki önemli yerleşimlere başka ilin merkezi (şehir, ör. Eskişehir) de girer: nüfusu merkez ilçelerin toplamı.
    - Adı kayıtlı olmayan plaj konuma yazılmaz; alt yazı başlığı tekrar etmez ("Plaj · Plaj" olmaz).
    - En yakın araç yolu asfalt yolsa "Asfalt yol" satırı ikinci kez yazılmaz.
    - Hizmet yedekleri (harita sunucusu düşerse, üçü aynı anda): Photon adıyla arama + Google Haritalar yer araması
      (Places API, kullanıcının Google anahtarıyla; "doktor" türünden yalnızca ASM / sağlık ocağı / sağlık merkezi)
      + OpenFreeMap karoları (7 km) + Overture Maps yerleri (anahtarsız; Meta / Microsoft / Foursquare / AllThePlaces
      kayıtları; aylık PMTiles arşivinden 10 km içindeki karolar aralık isteğiyle okunur; güven ≥ 0,6; kapalı işletme
      alınmaz; sağlık merkezi türünden yalnızca adı ASM / sağlık ocağı / sağlık merkezi olanlar).
      Kapalı (OPERATIONAL olmayan) işletme alınmaz.
    - Plaj / kumluk ayrımı: plaj sayılması için kendi adı (kumluk / ocak / yatak sözcüğü olmadan) ya da plaj tesisi,
      mavi bayrak, cankurtaran, duş / kabin, ücret / saat kaydı gerekir; hiçbiri yoksa kumluktur, yazılmaz.
    - Köy Özeti parsel analiziyle AYNI ANDA başlar; nüfus, baraj doluluğu, köyde ne var ve arazi kartları analizden
      gelen köy nüfusu / barajlar / köy merkezi gelince tamamlanır (diğer kaynaklar beklemez).
    - Çevre düzeni planı gelmezse nedeni yalnızca "Analiz süresi" kartında yazılır (afişe girmez).
17. **Başköy (Bilecik) kontrolünden çıkan dersler — tüm parseller için geçerli:**
    - Parsel tapuda köyün içindeyse (mevki Köyiçi) köy satırına mesafe yazılmaz: "köyün içinde".
    - "283 metre" gibi değerler bölünmeden okunur (metre / km / m birimi; "283 m" + "etre" hatası olmaz).
    - Üstteki KADASTRO YOLU kutusunda yazan yol, Ulaşım listesinde ikinci kez yazılmaz.
    - Başka ildeki ilçe adıyla birlikte ili yazılır: "Yenişehir (Bursa)". Merkez ilçede ilçe satırı "il merkezi".
    - Su adı türünü söylemiyorsa türü eklenir: "Karasu" (dere) → "Karasu Deresi"; satır başlığı suyun adıdır.
    - Adı olmayan çeşme / kuyu / pınar 1 km'den uzaksa yazılmaz (hangisi olduğu bilinemez); adı varsa adıyla.
    - Hizmet adı türüyle çelişiyorsa o türe yazılmaz: ilk/orta okul, ilköğretim, lise "Üniversite" olmaz (Okul olur);
      ATM banka şubesi değildir; trafik / uygulama kontrol noktası karakol değildir; AFAD / afet müdürlüğü itfaiye
      değildir; diş hastanesi "Ağız ve diş sağlığı", tıp merkezi / poliklinik ayrı satır (genel hastane değil).
      Devlet / özel / üniversite yalnızca kaydında ya da adında açıkça yazıyorsa parantez içinde yazılır.
    - Fabrika / sanayi satırında adı (ad, işletmeci, marka) ve ne ürettiği (industrial / product kaydının Türkçesi)
      yazılır; adı da ürünü de olmayan aynı türden ikinci satır yazılmaz.
    - Köy Özeti "Köyde ne var": köyün kendi idari sınırı içinde sayılır (yoksa 1 km), kayıtlı adlar da yazılır.
    - Komşu ilçenin ili, adres alanlarından il listesiyle eşleşen alandan alınır ("Marmara Bölgesi" il sayılmaz);
      TÜİK sorusu bir kez daha denenir (yoksa Wikidata'nın eski yılı yazılıyordu: Yenişehir 2018).
    - Büyükşehir olmayan ilde şehir merkezi nüfusu TÜİK'in "Merkez" ilçesidir; il merkezinin adresinden ilçe adı
      çıkarma kaynağı KALDIRILDI (Çanakkale'de "Kemalpaşa Mahallesi 1.615" yazıyordu). TÜİK iki kez denenir.
      Wikidata yedeği yalnızca kaydı gerçekten ilçe olan öğeyi kabul eder (açıklamasında ilçe / district;
      mahalle / köy / semt değil).
    - Coğrafi işaret: ilçe, köy ve il adıyla aranır; ilçesi kayıtlı ürün o ilçede; merkez ilçedeki parselde il adını
      taşıyan ve ilçesi yazılmamış ürünler de gösterilir (Bilecik Merkez → Bilecik Papaz Yahnisi gibi).
    - Bağlı olduğu köyün merkezi parsele en çok 15 km kuş uçuşu uzakta olabilir; daha uzaktaki aynı adlı yer başka
      köydür, alınmaz (Hanpaşa / Akhisar: 61 km yazıyordu). Bulunamazsa köy satırı yazılmaz.
    - Yol uzaklığı kuş uçuşunun 2,5 katından fazlaysa satırda kuş uçuşu da yazılır (dağ / göl dolanması).
    - Konum, hizmet ve tesis satırına dokununca Google Haritalar'da parselden oraya yol tarifi açılır (yalnızca
      uygulamada; paylaşılan afiş görseli değişmez).
18. **Gündoğdu (Babadağ / Denizli) kontrolünden çıkan dersler — tüm parseller için geçerli:**
    - Köy adı yaygın olabilir (Gündoğdu: Bucak, Kürtün, Manavgat...). Köy haberi sayılması için başlıkta köy adıyla
      birlikte bu köyün İLÇESİ ya da İLİ geçmelidir; "köyü / mahallesi" tek başına yetmez (11. maddeyi daraltır).
    - Köken cümlesi: başka il geçen cümle alınmaz; cümlede (ya da sayfa başlığında) bu köyün ilçesi / ili geçmeli;
      köken sözcüğü bir yer adının parçası olamaz ("manav" ⊂ Manavgat, "kürt" ⊂ Kürtün).
    - Köyde ne var: eczane (amenity / healthcare = pharmacy) "Sağlık evi / ocağı" değil "Eczane"dir.
    - Yüzde kartlarında yuvarlanınca %0 olan "Diğer" satırı yazılmaz.
19. **AD BENZERLİĞİ — KESİN DOĞRULAMA (genel kural, her kaynak ve her parsel için).** Türkiye'de aynı adı taşıyan
    çok köy / ilçe vardır (Gündoğdu, Yeniköy, Aksu...). Ad ile bulunan HİÇBİR bilgi tek eşleşmeyle alınmaz;
    şu aşamaların hepsini geçmeyen bilgi gösterilmez (şüphede gösterilmez; yanlış köyün bilgisi olmaz):
    - **Metin (haber başlığı, Vikipedi cümlesi, duyuru) — `KoyOzeti.ayniKoy`, 3 aşama:**
      1) Tam ad: köy adı tam kelime geçer; başka kelimenin parçası ya da kişi soyadı ("Ahmet Gündoğdu") sayılmaz.
      2) Bağ: aynı metinde (ya da sayfa başlığında / duyurunun açılan metninde) bu köyün İLÇESİ ya da İLİ geçer.
      3) Çelişki yok: metinde başka İL geçmez; köy adının 3 kelime yakınında ya da "ilçesi" sözüyle başka bir
         İLÇE adı geçmez (Türkiye ilçe listesi kodda). Yer adları (il / ilçe) "Haberlerde köy" konusu olamaz.
    - **Kayıt (Vikipedi maddesi, Wikidata öğesi):** 1) ad tutar, 2) bağlı olduğu ilçe / il tutar, 3) konumu tutar
      (köy için 15 km; ilçe için 20–60 km). Konum kaydı yoksa köy öğesi alınmaz (Vikipedi maddesinde üst birim
      bu ilçe olmalı).
    - **Harita yeri (köy merkezi vb.):** ad + tür + uzaklık sınırı (15 km) birlikte tutmalı.
    - **Coğrafi işaret:** il tutmalı; ilçesi kayıtlı ve başka ilçeyse ad benzerliğiyle alınmaz.
    - **Resmi duyuru:** adın geçtiği cümle 3 aşamayı geçmeli; ilçe başlıkta yoksa duyuru açılıp metinde aranır.
    Yeni bir kaynak eklenirken de ad ile eşleşen her bilgi bu aşamalardan geçirilir.
20. **Çifteçeşmeler (Gönen / Balıkesir) kontrolünden çıkan dersler — tüm parseller için geçerli:**
    - Havalimanı = DHMİ'nin yıllık yolcu istatistiğinde yolcusu (≥ 20.000) olan havalimanı (ICAO listesi kodda,
      her yıl güncellenir). Haritadaki tür etiketine bakılmaz: İstanbul Atatürk "public" kayıtlı ama yolcu uçuşu
      yok; Çanakkale / Koca Seyit türsüz ya da "civil" kayıtlı ama tarifeli uçuşu var. Yurt dışı havalimanı yazılmaz.
    - Yol tarifi feribot içeriyorsa (ada, karşı kıyı) araçla süre yazılmaz: "kuş uçuşu · feribotla ulaşılır".
    - Başka ildeki ilçenin ili Türkçe harfleriyle ve büyük harfle yazılır ("Biga (Çanakkale)"); aynı ildeki
      ilçeye il yazılmaz (karşılaştırma harf / büyük-küçük farkı gözetmeden).
    - İskele / terminal adı yalnızca genel sözcüklerse ("Feribot Terminali, Gemi İskelesi") 5 km içindeki
      kasabanın adıyla yazılır: "Feribot iskelesi (Erdek)"; kasaba yoksa yazılmaz.
    - Koruma alanının adı resmi türünü söylüyorsa tür addan alınır, haritadaki tür etiketi değil (Gönen Çayı
      Deltası sulak alanı haritada "milli park" etiketli); ad türü söylüyorsa tür ikinci kez yazılmaz.
    - Adlı dereler yalnızca 3 km içinde (daha uzaktaki en yakın adlı nehir "su kaynakları"nda).
    - Hizmet adı yol / cadde adıysa ("İzmir - Gönen Yolu") o hizmet değildir, yazılmaz. Köy sağlık evi
      "Sağlık ocağı / ASM" değildir, ayrı satır "Sağlık evi". Şube adındaki yer (Gönen Şubesi) kaydın 7 km
      yakınında değilse konum yanlıştır, alınmaz.
    - Geçmiş uydu fotoğrafı: seçilen arşiv sürümünün karesi indirilip bakılır; boş (gri) kareyse başka sürüm.
21. **Ulaşım tek bakışta anlaşılır (kullanıcı isteği):**
    - İlk satır her zaman KADASTRO (tapudaki) yolu: "Kadastro yoluna cephe: 45 metre · parsel tapudaki yola bitişik"
      ya da "En yakın kadastro yolu: 350 metre · parsel tapudaki yola bitişik değil"; ön bakışta "tam analizde ölçülür".
    - Sonra yalnızca EN YAKIN araç yolu (kadastro satırındaki yolun kendisi değilse), tapu durumu sade sözle:
      "187 metre · toprak yol · tapuda yol değil, tarla parselinin içinden geçiyor". Başka tarla yolu seçenekleri
      listelenmez. Sonra en yakın asfalt yol ve (farklıysa) en yakın ana yol.
    - Yol numarasındaki Karayolları kesim eki yazılmaz ("D200-03" → "D200").
    - Otoyol kavşağı kullanıcıya "otoyol giriş-çıkışı" diye yazılır: "Susurluk otoyol giriş-çıkışı" ve altında
      hangi otoyolun üzerinde olduğu ("O-5 İstanbul-İzmir Otoyolu üzerinde"); çıkış numarası yazılmaz.
    - Aynı havalimanının askerî üs kaydı ayrı satır olmaz (aynı ICAO kodu bir kez).
22. **Yenidoğan (Söke / Aydın) kontrolünden çıkan dersler:**
    - Arşiv (geçmiş) uydu fotoğrafı sürümü fotoğrafı yalnızca 17. yakınlıkta taşır; 15-16'da boş gri kare gelir.
      Arşiv karoları her yakınlıkta 17'den alınıp küçültülür (minNativeZoom = maxNativeZoom = 17).
    - Adı yalnızca seddesinde kayıtlı göletler de sayılır (adlı sedde 40 km, adsız sedde 10 km).
    - Yakın ilçelerden, aynı adı taşıyan iskele / plaj satırı yüzünden ilçe düşmez; il merkezi satırı varken onu
      oluşturan merkez ilçe (Efeler) ayrı satır olmaz. Adı yalnızca yer adı olan iskele: "Kuşadası feribot iskelesi".
    - "College" üniversite değildir; rehabilitasyon / özel eğitim / halk eğitim merkezi, kurs okul değildir;
      adı sağlık ocağı / ASM olan kayıt hastane değildir; akvaryum / pet shop veteriner değildir; lokanta / dükkân
      kaydı adındaki sözcükten tesis sayılmaz ("Ali Baba Çöpşiş" çöplük değil). Ad zaten "Özel / Devlet" diyorsa
      parantez tekrar yazılmaz. Kadastro yolu asfaltsa asfalt satırı tekrar yazılmaz. "Çevre (3 km)"da 3 km'den uzak satır olmaz.
    - Köy Özeti: büyükşehir köyleri için yazılan 6360 sayılı kanun cümlesi "köy hakkında" değildir; bölge
      yatırımı haberlerinde ilçe / il merkezinin genel haberleri alınmaz, komşu yer adı "… köyü / mahallesi" diye
      geçmeli ("Cumhuriyet Bayramı" Cumhuriyet Mahallesi değil); "(?)" notlu ya da yapı adı taşıyan doğa kaydı alınmaz.
23. **KAYNAK SIRASI VE TEYİT (kullanıcı kuralı):** bir bilgi önce EN GÜVENİLİR kaynaktan alınır; o kaynak
    varsa tek başına yeter (resmi / birincil kaynak: TÜİK sayımı, DHMİ, Tapu Kadastro, Türk Patent, Bakanlık
    duyurusu). En güvenilir kaynak yoksa ya da böyle bir kaynak hiç yoksa bilgi, birbirinden BAĞIMSIZ en az iki
    güvenilir kaynakta tutmadıkça yazılmaz:
    - Kullanıcı Google anahtarı GİRMİYOR (kararı): her doğrulama anahtarsız da çalışmalı. Anahtarsız bağımsız
      kaynaklar: Overture ve Wikidata (konumu kayıtlı Türkçe adlı yerler). Google yalnızca anahtar varsa ek kaynaktır.
    - Hizmetler ve tesisler: OpenStreetMap + Overture (Meta / Microsoft / Foursquare) + Wikidata (15 km) + (anahtar
      varsa) Google Haritalar HER ZAMAN birlikte sorulur. Bir yer, başka bir kaynakta aynı türle 300 m içinde (geniş alanlar 1,5 km) ya da ortak
      özel adla 1 km içinde çıkmazsa yazılmaz. İkiden az kaynak yanıt verirse sonuç eksik sayılır, yeniden sorulur.
    - Okul: en güvenilir kaynak MEB okul listesi (meb.gov.tr okullar, il plaka koduyla adla arama): okulun adı
      ve türü (ilkokul / ortaokul / lise / anaokulu...) bu ilin listesinde tutarsa başka kaynak beklenmez.
      Sağlık tesisi ve eczane için anahtarsız açık resmi liste bulunamadı (TİTCK eczane sorgusu e-Devlet girişli
      ve yalnızca nöbetçileri gösteriyor); bunlar iki bağımsız kaynak kuralına bağlı.
    - Konum: havalimanı = harita + DHMİ; tarihi yer = harita + Wikidata (konumu 5 km içinde); plaj, iskele, OSB,
      otoyol giriş-çıkışı = harita + Wikidata (3 km içinde ortak özel sözcüklü kayıt; anahtar varsa Google ad araması da).
      Doğrulanmayan yazılmaz.
    - Nüfus: TÜİK sayımı (yayını) güncelse (en çok 2 yıl önce) tek başına yazılır. TÜİK yoksa köy = Wikidata +
      harita kaydı, ilçe = nufusu.com + Wikidata; aynı yıl için %1 (yılsız harita kaydında %2) tutmazsa yazılmaz.
    - Köy Özeti haberleri: aynı olay en az iki ayrı yayında çıkmamışsa yazılmaz (köken haberleri dahil).
24. **DENEME DÜZENİ (kullanıcı isteği):** `test/kontrol_test.dart` her güncellemede APK'dan ÖNCE çalışır; bir sınav
    düşerse sürüm yayımlanmaz. Kullanıcının ekran görüntüsünde bulunan HER hata için: düzeltme + o hatanın sınavı
    (kural sınavı ve/veya o parselin gerçek analiz kontrolü; parsel `parseller` listesine eklenir). Kaynak yanıt
    vermezse ilgili kontrol atlanır (uygulama hatası değil). Eski sınavlar silinmez — düzeltilen hata geri gelemez.
    Nüfus: başka bir kaynak daha yeni yılı biliyorsa eski yılın değeri yazılmaz.
25. **Süre sınırı (kullanıcı isteği):** bir parsel sorgusu 10 dakikayı geçmez. 9,5 dakika dolunca hâlâ bekleyen
    kaynaklar (merkezler, eğim, göl / deniz, çevre, konum doğrulama, hizmetler, eski uydu) beklenmez; o bölümler
    eksik sayılır, parsel açılınca yeniden sorulup tamamlanır. Deneme düzeni de süreyi denetler (600 sn).
26. **Beylerce (Ünye / Ordu) kontrolünden çıkan dersler:**
    - Kadastro yoluna 5 metreden yakın ölçüm yanılma payı içindedir: sayı yazılmaz; ön bakışta "parselin hemen
      kenarında · bitişik mi, tam analizde kesinleşir", tam analizde "5 metreden yakın · tapu haritasında parsele değmiyor".
    - Konumdaki her yerleşim satırı ne olduğunu söyler (ilçe merkezi / il merkezi / komşu il merkezi / parselin
      köyü / mahallesi), nüfusu doğrulanamasa da.
    - Konum değeri sayıyla başlamıyorsa ilk parça sağa, gerisi başlığın altına yazılır ("19 km kuş uçuşu · yaklaşık").
    - İkinci nüfus kaynağının (nufusu.com) sayfası etiketlerden arındırılıp okunur; sınavı internetten denetler.
27. **Bölge başlığı (kullanıcı isteği, Aralık 2026):** parsel sayfasında Parsel bölümünün altında, ayrı kutu değil,
    satır satır "Bölge" başlığı (afişe de girer). Yeri hiç bilmeyen birine tanıtır; her satır ölçüm ya da kayıttır,
    ürün / bölge örnek listesi koda yazılmaz (`bolge.dart`). Gelmeyen parça yazılmaz.
    - YARIÇAP 2 KM (kullanıcı isteği, Aralık 2026): parsel ortada, her yöne 2 km'lik daire (şekil, örtü, değişim);
      cümle ölçüldüğü yarıçapı yazar ("Parselin çevresindeki 2 km'lik dairede ..."), eski kayıtlar 3 km yazar.
    - Arazi şekli: 2 km yükseklik ızgarasında rakım farkı: <40 m ova / düzlük, <150 hafif engebeli, <350 tepelik,
      <700 dağlık, üstü sarp dağlık; fark <150 ve en düşük rakım ≥900 m ise yüksek ova / plato. Parselin rakımı ve
      çevresine göre yeri (noktaların %80'inden yüksek: sırt / tepe; %20'sinden alçak: vadi / ova tabanı; arası yamaç).
      **Bakı (yamacın yönü) yazılmaz** (kullanıcı: gereksiz).
    - Manzara: yükseklik kesitiyle parselden deniz (25 km) / en yakın adlı göl-baraj (15 km) görünüyorsa yazılır.
    - Arazi örtüsü (2 km, en güncel yıl) ve değişim (ilk yıl → son yıl): yerleşim 1 puan ve %25, diğerleri 3 puan.
    - Bahçe ve ürünler (5 km, haritada türü işli bahçe / bağ / ekili alan kayıtları; en az 100 dönüm ve 5 kayıt);
      kısa özette "<ürün> ağırlıklı" (çeltik bahçe değildir), sera → seracılık, bağ → bağlık.
    - 10 km içinde kayıt sayıları: konaklama, sanayi / fabrika, maden / taş ocağı, rüzgâr türbini, güneş santrali, sera.
    - **Diri fay yazılmaz** (kullanıcı: istemiyor; Musakça kontrolü, Aralık 2026).
    - Kısaca: en az iki ölçümden: şekil · baskın örtü (≥%40) · baskın ürün (≥%50) · konaklama ≥50 "turizmi yoğun" ·
      sanayi ≥15 · sera ≥50 · yerleşim artışı · deniz manzarası.
    - YAZIM (kullanıcı: yüzdeler anlaşılmıyor, bölgenin özeti olsun): satırlar cümledir; yüzde yazılmaz. Örtü ve
      ürün "her 10 dönümün 7'si tarla, 2'si ağaçlık" diye (toplam 10), değişim dönümle ("yerleşim yaklaşık 400 dönüm
      arttı"), yükseklik "3 km çevrede yükseklik deniz seviyesinden 261 metreye çıkıyor; parsel 75 metrede, yamaçta".
      Yerleşim payı %5'in altındaysa "Yerleşim çok az." (`Bolge.cumleler`).
    - "İmar gelecek" gibi tahmin yazılmaz; resmi statü (turizm merkezi, büyük ova vb.) açık kaynağı bulunmadığı için yok.
      Deprem / fay bilgisi yoktur.
28. **Musakça (Bandırma / Balıkesir) kontrolünden çıkan dersler:**
    - Harita sunucularından üçü bozuk / çok yavaştı (kumi, private.coffee veritabanı hatası; mail.ru 504); bütün
      sorgular tek sunucuda sıra bekleyip 2,5 dk'da düşüyordu → yollar, altyapı, hizmetler, köy, bölge eksik kaldı.
      Çalışan hızlı sunucu eklendi (overpass.openstreetmap.fr, dünya verisi); son 10 dk'da cevap veren sunucu öne alınır.
    - Tapudaki köy adı haritadakinden TEK harf farklı olabilir ("Musakça" / "Misakça"): parselin noktasının adresi
      (Nominatim) o köyü gösteriyorsa ve fark tek harfse (5+ harfli adlar) aynı köy sayılır; ekranda tapudaki ad yazılır.
    - İlerleme çubuğu: tapu aşaması bitince (ön bakışta hiç sorgu gerekmese de) payı tam sayılır (%70'te kalmaz).
    - Bölge ölçümlerinden biri (şekil, örtü, geçim) gelmediyse analiz eksik sayılır; parsel açılınca arkada (günde bir)
      yeniden sorulup tamamlanır. Uydu arazi haritası geçici hatada bir kez daha sorulur.
    - Havalimanı: kuş uçuşu en yakın üç yolcu havalimanının yol süresi alınır, ARAÇLA en yakını yazılır (Çorlu kuş
      uçuşu 96 km ama yolla 3 saat 51 dk'ydı). Kısa özette "ağırlıklı" iki kez yazılmaz ("tarım ağırlıklı · en çok çeltik").
    - Diri fay yazılmaz (kullanıcı isteği).
    - Köy Özeti metin kaynakları (haber, Vikipedi, resmi duyuru, köken) köyün adresteki tek harf farklı yazılışıyla
      da aranır, daha çok sonuç veren ad kullanılır (karides çiftliği haberleri "Misakça" adıyla çıkıyordu).
29. **YEDEK KAYNAK KURALI (kullanıcı kuralı, Aralık 2026 — her kaynak, her yeni kaynak için):**
    - Her bilgi en az İKİ bağımsız, çalıştığı gerçek istekle denenmiş kaynaktan sorulabilmelidir. Bir kaynak süresi
      içinde cevap vermezse, hata ya da boş / bozuk cevap verirse sıradaki kaynağa KENDİLİĞİNDEN geçilir
      (`yedek.dart` → `Yedek.sirayla`: her denemenin süresi sınırlı; düşen kaynak 5 dk sıranın sonuna alınır,
      sonraki sorular önce çalışan kaynağa gider). Harita sunucuları kendi havuzunda aynı mantıkla çalışır (13. madde).
    - Kaynak zinciri (Aralık 2026 denetimi; hepsi anahtarsız, hepsi denendi):
      Harita: overpass-api.de → mail.ru → kumi → private.coffee → overpass.openstreetmap.fr (14 Aralık 2026'dan beri
      yalnızca izinli kullanıcılara açık, sonda) → OpenFreeMap karoları (yollar, sular, köyler, arazi) + Overture
      "base" altyapı katmanı (elektrik hatları, direkler, trafo, boru hattı; `OvertureYer.altyapi`) BİRLİKTE.
      Bir sunucunun engeli asla dolanılmaz (tanıtım bilgisi / adres değiştirilmez); engelleyen sunucu sona alınır.
      Adres (koordinattan): Nominatim → Photon → BigDataCloud. Adres (adla): Nominatim → Photon → Open-Meteo yer adı.
      Yükseklik: (Google anahtarı varsa) → OpenTopoData EU-DEM → SRTM → Open-Meteo → Open-Elevation.
      Yol süresi: OSRM (project-osrm) → OSRM (openstreetmap.de) → Valhalla (openstreetmap.de).
      Wikidata yakındaki yerler: WDQS → WDQS ana → QLever (Freiburg) → Vikipedi konum araması (10 km). Wikidata adla kayıt: WDQS → Wikidata arayüzü.
      Arazi örtüsü (bölge ve Köy Özeti): Esri → Microsoft Planetary Computer (aynı veri, aynı sınıf numaraları).
      Uydu: Esri → Google. Harita görüntüsü: OpenStreetMap → OSM Fransa. Nüfus: TÜİK → nufusu.com + Wikidata.
      İklim: Open-Meteo → NASA POWER. Haberler: Google → Bing.
    - Resmi tek kaynaklar (Tapu Kadastro, MEB, Türk Patent, Bakanlık plan servisi, DHMİ listesi) aynı bilgiyi veren
      başka resmî kaynak olmadığı için yedeksizdir: cevap vermezse o satır yazılmaz (3. madde), uydurulmaz.
      Geçmiş uydu fotoğrafının (Esri Wayback) da başka kaynağı yoktur.
    - Denetim: `.github/kaynak_denetimi.py` her gün (Kaynak denetimi çalışması) bütün kaynakları gerçek istekle
      dener; bir bilgide çalışan kaynak 2'nin altına düşerse çalışma başarısız olur ve GitHub e-postayla bildirir →
      yeni çalışan yedek bulunup eklenir. Yeni yedeklerin cevabını uygulamanın doğru okuduğu her sürümde
      `kontrol_test.dart` ("Kaynak yedekleri") sınavında denetlenir. Yeni kaynak eklenirken yedeği de eklenir,
      denetim betiğine de yazılır.

30. **Dörtyol (Kozaklı / Nevşehir) kontrolünden çıkan dersler (Aralık 2026):**
    - Overture bir veri birleştiricisidir; içindeki Meta, Microsoft, Foursquare, AllThePlaces, Uberall kayıtları
      birbirinden BAĞIMSIZ kaynaklardır (23. madde). Hizmet doğrulamasında kaynak adı "overture:<veri kümesi>" olur;
      aynı yerin iki ayrı veri kümesindeki kayıtları birbirini doğrular, birden çok veri kümesinden gelen tek kayıt
      kendisi doğrulanmıştır. (Hata: hepsi tek "overture" sayıldığı için akaryakıt, termal oteller, hastane düşüyordu.)
    - Overture "hot_springs" türü ve adında termal / kaplıca geçen otel / spa kayıtları "Kaplıca / termal" sayılır.
    - "Köyde ne var" kartı kaldırıldı (kullanıcı: hep yalnızca cami çıkıyordu; köy içi kayıtlar haritada yok denecek
      kadar az, köydeki okul / sağlık evi gibi yerler zaten "Yakındaki hizmetler"de).
    - Köy bilgileri işi, analizden gelecek köy bilgisini KENDİ bekleyişinde tutar; aynı köy için sonradan başlatılan
      sorgu (ön bakış → Tam analiz) bilgiyi buraya iletir. (Hata: iş, hiç tamamlanmayacak eski bekleyişe bağlı kalıp
      bildirimde "10/11 kaynak" diye 11 dakika asılı kalıyordu.) Köy işi en çok 12 dakika sürer; uygulama açılırken
      önceki çalışmadan kalmış bildirim kapatılır.
    - Bölge cümlesindeki parsel rakımı, sayfanın üstündeki ölçülmüş rakımla aynı yazılır (iki farklı rakım görünmez).
    - Yol satırında tür etiketle aynıysa yazılmaz ("En yakın asfalt yol · 1,4 km · Asfalt yol" olmaz).

31. **Aralık 2026 kullanıcı istekleri:**
    - Parselleri karşılaştırma ekranı KALDIRILDI (kullanıcı istemiyor).
    - Yol süresi mantık kuralı (`yolMakul`): ortalama hız 8 dakikadan uzun yolda saatte 25 km'nin altında ya da
      saatte 130 km'nin üstündeyse yol tarifi verisi saçmadır; süre / yol uzaklığı yazılmaz, kuş uçuşu km yazılır.
    - Konum ve uzaklıklar: her türün kendi simgesi ve rengi (`konumSimge`): il merkezi, ilçe merkezi, köy, otoyol,
      havalimanı, plaj, liman, OSB, tarihî yer (müze / kale / cami-kilise ayrı simge, aynı renk), su, deniz. Aynı tür
      aynı renk; her şey tek renk (sarı) olmaz.
    - Dereler / çaylar / kanallar da (adlı 3 km, adsız 1 km; 50 m içindeki "Parselin dibinde"de) Konum ve
      uzaklıklar listesinde uzaklık sırasıyla yazılır; Altyapı bölümünde su yazılmaz.
    - SAĞLIK İSTİSNASI (kullanıcı kararı): hastane, ASM / sağlık ocağı, sağlık evi, tıp merkezi, ağız ve diş sağlığı
      TEK kaynakla da yazılır (adı kayıtlı olmalı); eczane ve diğer hizmetler iki bağımsız kaynak kuralındadır (23).
    - Fabrika / sanayi satırı: adı + ne ürettiği. Haritadaki sanayi alanının adı yoksa 600 m içindeki adlı fabrika
      kaydının (harita / Overture) adı yazılır.
    - (GERİ ALINDI, 14 Aralık 2026) Gece ışığı denendi; uydu geceyi 500 m'lik karelerle ölçtüğü için parsel ölçeğinde
      bulanık kaldı. Kullanıcı kararı: yine 2019–2026 GÜNDÜZ uydu fotoğrafları (Esri Wayback, geçmiş ve bugün).
      Gece ışığı kaydedilmiş eski parsellerde yalnızca uydu fotoğrafları arkada yeniden sorulur.

32. **Sarıca (Biga / Çanakkale, 0/1032) kontrolünden çıkan dersler (Aralık 2026):**
    - "Yamaç" eğimli yerdir: Bölge cümlesinde parselin yeri, parselin KENDİ ölçülen eğimiyle yazılır; eğim %6 altıysa
      "düz bir yerde", üstündeyse "eğimli bir yamaçta" (2 km'lik dairenin yükseklik farkı parselin kendisini anlatmaz).
    - Köye uzaklık köyün İLK EVİNDEN ölçülür (`Analiz.koyIlkEv`): binalar Overture "buildings" (OpenStreetMap +
      Microsoft + Google uydu çizimleri; yedek: haritadaki OSM yapıları); köyün evleri = köy merkezinin 250 m
      içindeki binalardan başlayıp aralarında en çok 100 m olan binalarla büyüyen küme. Satır: "X · köyün ilk evine
      kuş uçuşu · köy merkezine Y, araçla Z". Parsele 1 km içindeki "En yakın bina" uzaklığı Parsel bölümünde
      yazılır (yalnızca uzaklık; imar / köy içi hükmü yok, 2. madde).
    - Haritada çizilmemiş dere / elektrik / su gösterilemez (3. madde). Elektrik / su aboneliği için açık resmî kaynak
      yok. EU-Hydro (Copernicus) dere ağı denendi: sunucusu yanıt vermedi (503), eklenmedi.

33. **Kaynak önceliği (kullanıcı kararı, Aralık 2026):** projenin çoğu harita bilgisidir; her bilgi önce RESMÎ kurumdan,
    sonra uluslararası bilimsel kaynaktan (Copernicus, ESA, NASA, JRC), en son açık haritadan (OpenStreetMap,
    Overture) alınır. Overture hiçbir bilgide tek dayanak olmaz. Onaylı sıra: dere → orman sınırı → maden ruhsatı →
    tarım arazisi sınıfı → imar planı. Her yeni kaynak gerçek istekle denenir; giriş isteyen / veri vermeyen resmî
    portal kullanılamaz, kullanıcıya açıkça söylenir.
    - Orman ve dere için resmî kayıt: çevredeki parsellerin TAPU NİTELİĞİ ("Orman", "Dere" vb.) Çevre bölümünde
      "Tapuda orman" / "Tapuda dere / su" satırıyla (uzaklık, nitelik, ada/parsel) yazılır; haritadaki (OSM) orman
      "Haritada orman alanı" diye ayrı satırdır. Orman Genel Müdürlüğü'nün açık harita servisi bulunamadı.
34. **Sarıca ekran kontrolü (14 Aralık 2026):**
    - Vikipedi metninde bölüm başlıkları ("== Tarihçe ==") cümleye yapışıp cümleyi düşürüyordu; `KoyOzeti.vikiCumleleri`
      başlıkları ayırır (köyün eski adı gibi bilgiler yeniden çıkar).
    - Gece ışığı ~500 m çözünürlüktedir: karolarının kendi yakınlığında (8) gösterilir, büyütülmez; bulanıklaştırma
      filtresi KULLANILMAZ (Eğridere / Milas'ta haritayı boş gösterdi). "Önce" 2019, "şimdi" son yaz (kullanıcı:
      2013 çok eski); eski kayıtlardaki 2013 görüntüsü ekranda 2019'a çevrilir.
    - Konum ve uzaklıklar listesinde solda imar izinli yerlerdeki gibi yol şeridi; su satırlarında türü her zaman yazılır
      ("Kocaçay · 2,0 km · dere"). Planlanan proje kum saati simgesiyle.
    - Bölge kısa cümlelerle (her satır ≤130 harf): "Tepelik. Parsel 53 metrede, düz bir yerde; çevrede yükseklik ..."
      başlıklar: Arazi / Çevre (2 km) / Değişim / Ürün (5 km) / 10 km içinde.
    - İklim tek bakış: her satır mevsim + tek kelime hüküm + büyük rakam (kış / yaz ortalama °C, yıllık mm);
      altında yalnızca kar günü ve Türkiye ortalaması.
35. **Köy bilgileri bekleme hatası (14 Aralık 2026):** "Büyük tesisler" kaynağı her parselde 3 dakikalık sınıra
    dayanıyordu (ad aramalı ağır harita sorgusu, sunucu tur tekrarlarıyla) ve yükleme %98'de "9/10 kaynak · bekleyen:
    Büyük tesisler" diye asılı kalıyordu. Artık iki sorgusu aynı anda, her biri en çok 60 sn; harita sunucuları
    yanıt vermezse YEDEKLER aynı anda sorulur (Photon adıyla arama + Overture yerleri: santral, ocak, fabrika, çöp
    sahası; en çok 40 sn); kaynağın tamamı en çok 110 sn. Yeni bir köy kaynağı eklenirken süresi teşhis çalışmasında ölçülür
    (`test/koy_teshis_test.dart`, `sureler`), sınırına dayanan kaynak kabul edilmez.
36. **Fadil bildirimi (14 Aralık 2026):** köy bilgileri "9/10 · bekleyen: Baraj doluluğu" diye asılı kalıyordu:
    analizden gelecek baraj / nüfus bilgisi 11 dk bekleniyordu. Artık en çok 6 dk; sayfa kapanınca da eldekiyle
    hemen tamamlanır. Bildirim (Android'in arka plan çalışması için zorunlu tuttuğu) SESSİZ kanalda: en düşük önem,
    ses / titreşim / durum çubuğu simgesi yok, kilit ekranında görünmez (kullanıcı: "bildirim gelmesin, uygulamadan
    çıksam da veriler çekilmeye devam etsin").
37. **Çevre düzeni planının çevresi (Örtülüce / Biga, 15 Aralık 2026):** emlakçının paylaştığı plan paftasında
    parselin birkaç km yakınında planlı depolama alanı, liman ve demiryolu vardı; uygulama planı yalnızca parselin
    NOKTASINDA sorduğu için görünmüyordu. Aynı resmî servis parselin çevresinde 4 km yarıçapta 800 m aralıklı
    noktalarda sorulur (6 eş zamanlı, en çok 150 sn); parselin kendi kararından farklı her karar
    "ÇEVRE DÜZENİ PLANI · YAKINDA" satırında en yakın uzaklık ve yönle, olduğu gibi yazılır (karar türü listesi /
    elemesi yok, en çok 10 satır). Servis parselin noktasında cevap vermediyse çevre sorulmaz. Plan servisi
    yurt dışından (GitHub) yanıt vermiyor; sınavı yanıt yoksa atlanır.
    Telefonda servis üç biçimde de 343 harflik aynı (boş) cevabı verdi: istek artık WMS 1.1.1, 1.3.0 (enlem-boylam
    sırası) ve Web Mercator ile, gerekirse katmanlar tek tek sorulur; plan boşsa "Analiz süresi" kartında servisin
    cevabının ilk 180 harfi de yazılır (teşhis için).
38. **Örtülüce ekran kontrolü (15 Aralık 2026):**
    - Plan servisi bir hata raporu (ServiceExceptionReport) döndürüyordu; içindeki xmlns="http://www.opengis.net/ogc"
      satırı plan kararı diye yazıldı. Hata raporu karar değildir (metni "Analiz süresi" kartına yazılır); adres /
      XML ad alanı / şema değerleri plan kararı sayılmaz.
    - "Çevre (3 km)"da taş ocağının adsız su çukuru "Göl / gölet / baraj" yazılıyordu: adsız su çevre satırı olmaz
      (9. madde). Çevre satırları türüne göre kendi simgesiyle (`cevreSimge`): su, ocak, çöplük, santral ... hepsi
      fabrika simgesi olmaz. Üç satırın aynı 2,6 km olması doğruydu (ocak, çukur ve döküm alanı yan yana, ölçüldü).
39. **KALICI DENETİM (kullanıcı kuralı, 15 Aralık 2026: "her hatayı tek tek söyleyemem, kalıcı düzeltme ekle"):**
    - Ekrana ve afişe giden HER satır `satirDenetimi` (main.dart) süzgecinden geçer. Hata TÜRLERİNE karşıdır, tek
      parsele değil: bozuk / ham veri (internet adresi, XML / HTML, opengis / xmlns, null, NaN, Infinity,
      "Instance of", süslü / köşeli parantezli ham kayıt), boş bilgi ("bulunamadı / alınamadı / bilgi yok"), aynı
      satır iki kez, değerin içinde tekrar eden ya da başlığı tekrar eden parça, başlığında yarıçap yazan bölümde
      ("Çevre (3 km)") yarıçap dışı satır. "2.6 km" → "2,6 km". Vikipedi kaynak işaretleri ("[1]") silinir.
    - Atılan her satır `sonAtilanSatirlar`'a yazılır; deneme düzeninde her parselde bu liste BOŞ olmalı (yoksa sürüm
      yayımlanmaz). Yani kullanıcı bozuk satırı hiç görmez, ama hatanın kaynağı yine bulunup düzeltilir.
    - Kullanıcının bildirdiği her hata için yalnızca o örnek düzeltilmez: önce hatanın TÜRÜ bulunur, o tür bu
      denetime (ya da kural sınavlarına) GENEL kural olarak eklenir; sonra örnek düzeltilir.
40. **İSİM BENZERLİĞİ — KALICI DENETİM (kullanıcı: "isim benzerliğine yoğunlaş", 15 Aralık 2026):** 19. madde
    kodda uygulanır, ayrıca HER parselin sınavında denetlenir:
    - Deneme düzeni her parsel için köy bilgilerini de gerçekten çalıştırır (`KoyOzeti.baslat`); adla bulunan metin
      kartlarının (neyle bilinir, festival, meşhur ürün, yatırım, sit, duyuru, köy hakkında, haberler, kooperatif,
      geçim) hiçbir satırında BAŞKA BİR İL geçmemeli (`KoyOzeti.baskaIlVar`); köy merkezi parsele 15 km'den
      uzak olmamalı. Köken ve köy hakkında metinleri göçün geldiği yerleri doğal olarak anar (Misakça: "Selanik,
      Kavala ... Çanakkale"): onlarda başka il aranmaz, köken satırında köyün adı (tek harf farklı yazılışı dahil)
      ya da köyün kendi maddesi olmalı. Bulunursa sürüm yayımlanmaz.
    - Adla yer arama (`_nominatim`, "Uzaklık sorgula"): aynı adlı birden çok aday dönerse parsele EN YAKIN olan
      seçilir; kullanıcının sorduğu yer önce parselin ilinde, sonra Türkiye'de aranır.
    - Yeni eklenen her adla eşleştirme bu sınavın kapsamına girer; parsel listesi büyüdükçe denetim de büyür.
41. **GEÇMİŞ HATALARIN KALICI DENETİMİ (kullanıcı: "geçmiş ekran görüntülerindeki, eksik veri alan, hatalı ölçüm
    yapan tüm hataları denetle, kalıcı kaydet", 15 Aralık 2026).** Tek parsele bağlı sınavlar genelleştirildi ve
    her parselde şu TÜRLER denetlenir (bulunursa sürüm yayımlanmaz):
    - EKSİK VERİ: köy satırı, ilçe / il merkezi, eğim, hizmetler, göl / deniz, bölge şekli ve örtüsü, köy nüfusu,
      yollar boşsa nedeni (kaynak yanıt vermedi kaydı) olmalı; nedensiz boşluk kod hatasıdır. Kaynakta (Overture)
      olan hastane / ASM / sağlık evi listede olmalı. Adres köyü (tek harf farkla da) gösteriyorsa köy satırı olmalı.
    - HATALI ÖLÇÜM: yol uzaklığı kuş uçuşundan kısa olamaz; köyün ilk evi köy merkezinden uzak olamaz; süre ve eğim
      makul aralıkta; parsel rakımı çevredeki yükseklik aralığında; en yakın bina ≤ 1 km; en yakın araç yolu ≤
      asfalt ≤ ana yol; konum listesi yakından uzağa sıralı.
    - AD HATALARI: Türkçe harfsiz yazım ("Saglık Ocagı") ad kurallarında Türkçe yazımla aynı sayılır (`trHarfsiz`;
      "şok" harfsiz eşte kullanılmaz, "sok" sokak kısaltmasıdır); hastane satırında sağlık ocağı / evi adı olmaz;
      konumda yabancı dilde ad olmaz (`yabanciAd`; aynı ören yerinin 600 m içindeki parçaları tek satır, Türkçe adlı
      kalır: "Roman Baths (Parion)" / "Parion Tiyatrosu"); yalnızca yer adından oluşan ad ("Erdek/Balıkesir") ad
      yazılmaz; bozuk büyük-küçük harf ("SÖKe Tip Merkezİ") düzeltilir (4 harfe kadar kısaltmalar korunur);
      "İlçe (İl)" yazımında parantezdeki gerçek il olmalı; il merkezi varken merkez ilçesi ayrı satır olmaz;
      aynı adlı kayıt aynı bölümde iki türde yazılmaz (aynı adlı hat hem yüksek gerilim hem dağıtım ise yüksek
      gerilim kalır).
42. **e-Devlet girişi (30 Aralık 2026):** Parsel Sorgu 23 Aralık 2026'dan beri e-Devlet girişi istiyor; yeni servis
    (`megsiswebapi.v8.x`, sitenin ayarı `__PARSEL_SORGU_CONFIG__.apiBaseUrl`) girişte oluşan oturumla çalışır.
    Kullanıcı kararı: "e-Devlet kutusunu ben doldururum, tüm verileri çekmeye devam etmek istiyorum".
    - `tkgm_kapi.dart`: uygulamanın arkasında görünmez resmî Parsel Sorgu penceresi; kullanıcı "e-Devlet ile giriş"
      tuşuyla resmî giriş sayfasını açar, bilgileri RESMÎ e-Devlet sayfasına kendisi girer. Uygulama şifre / kimlik
      görmez, saklamaz, otomatik doldurmaz. Tapu istekleri o sayfanın içinden kullanıcının oturumuyla yapılır.
    - Sıra: e-Devlet oturumu (yeni servis) → eski şifresiz servis (hâlâ açıksa). İkisi de yoksa giriş şeridi çıkar.
      Oturum düşerse (401 / 403 / 423) yeniden giriş istenir; hiçbir doğrulama atlatılmaz, sorgu aralıkları korunur.
    - Yeni servisin yol adları farklı (`TkgmKapi.yeniYol`): idariyapi/illiste, idariyapi/ilceliste/{id},
      idariyapi/mahalleliste/{id}; parsel ve nokta sorguları aynı. (Hata: giriş yapılmış olsa da oturum yoklaması eski
      "idariYapi/ilListe" yolunu sorduğu için bağlı sayılmıyordu.) Bağlanamazsa nedeni giriş kutusunda küçük yazılır.
    - Erişim anahtarı: site her istekte "Authorization: Bearer <parselSorguJwt>" gönderir; anahtar oturum çereziyle
      POST auth/refreshToken'dan alınır (kısa ömürlü, süresi dolunca / 401'de yenilenir). Uygulama da aynısını
      sayfanın içinde yapar. (Hata: anahtarsız istek 401 dönüyordu.)
    - Deneme düzeninde (GitHub) oturum olmadığı için tapu adımları eski servise gider; o da yanıt vermezse parsel
      sınavı atlanır (24. madde).

