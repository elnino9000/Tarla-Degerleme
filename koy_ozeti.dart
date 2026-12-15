// Köy Özeti: parselin bağlı olduğu köy / mahalle hakkında yalnızca kaynağı gösterilebilen bilgiler.
// Kurallar (CLAUDE.md): uydurma yok, yorum yok; kaynağı bulunamayan başlık hiç gösterilmez.
// Kaynaklar: TÜİK (nüfus, parsel analizinden), Vikipedi (yalnızca köyün kendi maddesi; cümle aynen),
// Türk Patent (coğrafi işaret), OpenStreetMap (meşhur yer, doğa, turizm, bahçeler, köyde ne var),
// çevre il müdürlüğü duyuruları (proje başvuruları, sit tescilleri), haberler (yatırım, festival, afet).
// Tapu Kadastro'ya hiç soru sorulmaz: günlük tapu limitini etkilemez.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ilerleme.dart';

import 'analiz.dart';
import 'bolge.dart';
import 'vektor.dart';
import 'main.dart' show ArkaPlan;

class OzetSatir {
  final String metin;
  final String? alt;
  final String? url;
  final String? etiket; // ör. "Resmi kaynak", "Yetkili açıklaması", "Haber"
  OzetSatir(this.metin, {this.alt, this.url, this.etiket});
  Map<String, dynamic> toJson() => {'m': metin, 'a': alt, 'u': url, 'e': etiket};
  static OzetSatir fromJson(Map j) =>
      OzetSatir('${j['m']}', alt: j['a'] as String?, url: j['u'] as String?, etiket: j['e'] as String?);
}

class OzetKart {
  final String emoji, etiket, baslik;
  final Color renk;
  final String? aciklama, kaynak, url;
  final List<OzetSatir> satirlar;
  final Map? iklim; // doluysa iklim kutusu olarak çizilir
  final List<(String, double, String, Color?)> cubuklar; // (etiket, oran 0..1, değer, renk)
  final bool serit; // true: çubuklar tek şeritte (dağılım) + renk noktalı satırlar
  final List<int> egri; // küçük gidişat çizgisi (ör. nüfus)
  OzetKart(this.emoji, this.renk, this.etiket, this.baslik,
      {this.aciklama,
      this.kaynak,
      this.url,
      this.satirlar = const [],
      this.iklim,
      this.cubuklar = const [],
      this.serit = false,
      this.egri = const []});

  Map<String, dynamic> toJson() => {
        'em': emoji,
        'r': renk.toARGB32(),
        'et': etiket,
        'b': baslik,
        'ac': aciklama,
        'k': kaynak,
        'u': url,
        's': [for (final x in satirlar) x.toJson()],
        'ik': iklim,
        'c': [
          for (final c in cubuklar) [c.$1, c.$2, c.$3, c.$4?.toARGB32()]
        ],
        'se': serit,
        'eg': egri,
      };

  static OzetKart fromJson(Map j) => OzetKart('${j['em']}', Color((j['r'] as num).toInt()), '${j['et']}', '${j['b']}',
      aciklama: j['ac'] as String?,
      kaynak: j['k'] as String?,
      url: j['u'] as String?,
      satirlar: [for (final x in (j['s'] as List? ?? const [])) OzetSatir.fromJson(x as Map)],
      iklim: j['ik'] as Map?,
      cubuklar: [
        for (final c in (j['c'] as List? ?? const []))
          ('${c[0]}', (c[1] as num).toDouble(), '${c[2]}', c[3] == null ? null : Color((c[3] as num).toInt()))
      ],
      serit: j['se'] == true,
      egri: [for (final x in (j['eg'] as List? ?? const [])) (x as num).toInt()]);
}

/// Bir köyün özet sorgusu. Sayfadan bağımsız çalışır: sayfa kapansa ya da uygulamadan çıkılsa da sürer
/// (bildirimdeki ön plan hizmeti telefonu uyutmaz). Her kaynak bittikçe kartlar hemen görünür.
class OzetIs extends ChangeNotifier {
  final String anahtar;
  List<OzetKart> kartlar = const [];
  int biten = 0, toplam = 0;
  bool bitti = false;
  // her kaynağın süresi (ms) ve hâlâ beklenen kaynaklar (yükleme kartında ve süre kartında görünür)
  final Map<String, int> sureler = {};
  List<String> bekleyenler = const [];
  DateTime zaman = DateTime.now();
  // analizden gelecek köy bilgileri (nüfus, barajlar, köy merkezi) bu işin KENDİ bekleyişidir. Aynı köy için
  // sonradan başlatılan sorgu (ör. ön bakıştan sonra "Tam analiz") yeni bilgiyi buraya iletir.
  // (Hata: eski iş, hiç tamamlanmayacak eski bekleyişe bağlı kalıp 11 dakika "10/11 kaynak" diye asılı kalıyordu.)
  final Completer<(Map?, List<Map>?, double?, double?)> girdiC = Completer();
  void girdiVer((Map?, List<Map>?, double?, double?) g) {
    if (!girdiC.isCompleted) girdiC.complete(g);
  }

  OzetIs(this.anahtar);
  void _haber() => notifyListeners();
}

class KoyOzeti {
  static const _ua = {'User-Agent': 'TarlaAnaliz/1.0 (kisisel uygulama)'};

  static Future<String?> _getir(String url, {int sn = 25}) async {
    // geçici sunucu hatasında 2 sn sonra bir kez daha denenir (404 gibi kalıcı cevaplar tekrar sorulmaz)
    for (var deneme = 0; deneme < 2; deneme++) {
      try {
        final r = await http.get(Uri.parse(url), headers: _ua).timeout(Duration(seconds: sn));
        if (r.statusCode == 200) return utf8.decode(r.bodyBytes, allowMalformed: true);
        if (r.statusCode < 500 && r.statusCode != 429) return null;
      } catch (_) {}
      if (deneme == 0) await Future.delayed(const Duration(seconds: 2));
    }
    return null;
  }

  /// Haber araması: Google Haberler; yanıt vermez ya da boş dönerse Bing Haberler (aynı RSS biçimine çevrilir).
  static Future<String?> _haberAra(String q) async {
    final g = await _getir('https://news.google.com/rss/search?hl=tr&gl=TR&ceid=TR:tr&q=${Uri.encodeQueryComponent(q)}');
    if (g != null && g.contains('<item>')) return g;
    final b = await _getir('https://www.bing.com/news/search?q=${Uri.encodeQueryComponent(q)}&format=rss&setlang=tr&cc=TR');
    if (b == null || !b.contains('<item>')) return g;
    return b.replaceAll(RegExp(r'<News:Source>', caseSensitive: false), '<source>').replaceAll(
        RegExp(r'</News:Source>', caseSensitive: false), '</source>');
  }

  static String _k(String s) => trKucuk(s);

  /// Sözcük başında geçiyor mu (ekleri kabul eder: "Rumlar", "Alevilerin").
  static bool _kelime(String metin, String w) =>
      RegExp('(^|[^a-zçğıöşüâîû])${RegExp.escape(w)}').hasMatch(metin);

  static final Map<String, OzetIs> _isler = {};

  /// Bu köy için başlatılmış (sürüyor ya da bitmiş) özet; parsel sayfası ve afiş buradan okur.
  static OzetIs? mevcut(String il, String ilce, String koy) => _isler['$il|$ilce|$koy'];

  /// Köyün kapak fotoğrafı (parsel sayfası bulunca yazar; afiş de aynısını gösterir).
  static final Map<String, String> kapaklar = {};

  /// Nüfus gidişatı (son 10 yıl, sabit eşikli başlık); parsel sayfasındaki tek nüfus bölümünde yazılır.
  static OzetKart? nufusGidisi(Map? n) => _nufus(n);
  static const _diskSaat = 24;

  static Future<List<OzetKart>?> _diskOku(String anahtar) async {
    try {
      final sp = await SharedPreferences.getInstance();
      final ham = sp.getString('koy_ozeti|$anahtar');
      if (ham == null) return null;
      final j = jsonDecode(ham) as Map;
      final t = DateTime.fromMillisecondsSinceEpoch((j['t'] as num).toInt());
      if (DateTime.now().difference(t).inHours >= _diskSaat) return null;
      return [for (final k in (j['k'] as List)) OzetKart.fromJson(k as Map)];
    } catch (_) {
      return null;
    }
  }

  static Future<void> _diskYaz(String anahtar, List<OzetKart> l) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString('koy_ozeti|$anahtar',
          jsonEncode({'t': DateTime.now().millisecondsSinceEpoch, 'k': [for (final k in l) k.toJson()]}));
    } catch (_) {}
  }

  /// Sorguyu başlatır ya da süren / biten sorguyu verir (sayfa yeniden açılınca baştan başlamaz).
  static OzetIs baslat({
    required String il,
    required String ilce,
    required String koy,
    required double lat,
    required double lon,
    Map? koyNufus,
    List<Map>? barajlar,
    String? googleAnahtar,
    double? koyLat,
    double? koyLon,
    // parsel analiziyle aynı anda başlatıldıysa: köy nüfusu, barajlar ve köy merkezi analiz ilerledikçe gelir.
    // Bunlara bağlı olmayan kaynaklar hemen sorulur; bağlı olanlar (nüfus, baraj doluluğu, köyde ne var, arazi) bekler.
    Future<(Map?, List<Map>?, double?, double?)>? girdi,
  }) {
    final anahtar = '$il|$ilce|$koy';
    final eski = _isler[anahtar];
    void bagla(OzetIs i) {
      if (girdi != null) {
        girdi.then(i.girdiVer, onError: (Object _) => i.girdiVer((koyNufus, barajlar, koyLat, koyLon)));
      } else {
        // analiz zaten bitmiş: bilgiler elde, beklenecek bir şey yok
        i.girdiVer((koyNufus, barajlar, koyLat, koyLon));
      }
    }

    if (eski != null &&
        (!eski.bitti || (eski.kartlar.length >= 6 && DateTime.now().difference(eski.zaman).inHours < 12))) {
      bagla(eski);
      return eski;
    }
    final yeni = OzetIs(anahtar);
    _isler[anahtar] = yeni;
    bagla(yeni);
    () async {
      final disk = await _diskOku(anahtar);
      if (disk != null && disk.length >= 6) {
        yeni
          ..kartlar = disk
          ..bitti = true;
        yeni._haber();
        return;
      }
      final koyAd = adSade(koy);
      final yazi = koy.replaceAll(RegExp(r'\s+(Köyü|Mahallesi)$'), '');
      await ArkaPlan.baslat('Köy bilgileri · $yazi');
      var kn = koyNufus;
      var bj = barajlar;
      var kla = koyLat, klo = koyLon;
      final gF = () async {
        try {
          // parsel analizi en çok 10 dakika sürer (süre sınırı): daha fazla beklenmez, eldekiyle devam edilir
          // Fadil hatası (14 Aralık): "9/10 · bekleyen: Baraj doluluğu" diye 11 dk asılı kalıyordu. Analiz genelde
          // 4–5 dk sürer; en çok 6 dk beklenir, gelmezse baraj / nüfus kartı eldekiyle kurulur.
          final g = await yeni.girdiC.future.timeout(const Duration(minutes: 6));
          kn = g.$1 ?? kn;
          bj = g.$2 ?? bj;
          kla = g.$3 ?? kla;
          klo = g.$4 ?? klo;
        } catch (_) {}
      }();
      // her kaynak en çok 3 dk beklenir (analizden gelecek bilgiyi bekleme süresi buna dahil değil)
      Future<List<OzetKart>> sinir(Future<List<OzetKart>> f) => f.timeout(const Duration(minutes: 3));
      // Musakça kontrolü: tapuda "Musakça", haberlerde ve haritada "Misakça" (karides çiftliği haberleri bulunamıyordu).
      // Adreste tek harf farklı yazılış varsa metin kaynakları iki adla da sorulur; daha çok sonuç veren ad kullanılır.
      final varyantF = Analiz.koyAdVaryanti(lat, lon, koyAd)
          .timeout(const Duration(seconds: 40))
          .then<String?>((v) => v, onError: (Object _) => null);
      Future<List<OzetKart>> ikiAdla(Future<List<OzetKart>> Function(String koy, String koyAd) f) async {
        final v = await varyantF;
        if (v == null) return f(koy, koyAd);
        final r = await Future.wait([
          f(koy, koyAd).then<List<OzetKart>>((x) => x, onError: (Object _) => <OzetKart>[]),
          f(v, adSade(v)).then<List<OzetKart>>((x) => x, onError: (Object _) => <OzetKart>[]),
        ]);
        return r[1].length > r[0].length ? r[1] : r[0];
      }

      // bildirimde hangi kaynakların beklendiği yazılır (takılan kaynak görünsün)
      const kaynakAdlari = [
        'Vikipedi', 'Coğrafi işaret', 'Çevredeki doğa', 'Büyük tesisler', 'Haberler', 'Resmi duyurular', 'Bahçeler',
        'Baraj doluluğu', 'İklim', 'Köken',
      ];
      final kaynaklar = <Future<List<OzetKart>> Function()>[
        () => sinir(ikiAdla((k, ka) => _vikipedi(il, ilce, k, ka, lat, lon))),
        () => sinir(_cografiIsaret(il, ilce, koyAd)),
        () => sinir(_cevre(lat, lon)),
        // en çok 110 sn (iki sorgu aynı anda, her biri 60 sn; gelmezse yedekler 40 sn)
        () => _buyukTesisler(lat, lon).timeout(const Duration(seconds: 110), onTimeout: () => const <OzetKart>[]),
        () => sinir(ikiAdla((k, ka) => _haberler(il, ilce, k, ka, lat, lon))),
        () => sinir(ikiAdla((k, ka) => _resmiDuyurular(il, ilce, k, ka, lat, lon))),
        () => sinir(_bahceler(lat, lon)),
        () async {
          await gF;
          return sinir(_barajDoluluk(bj ?? const []));
        },
        () => sinir(_iklimKarti(koy, lat, lon)),
        () => sinir(ikiAdla((k, ka) => _kokenAra(il, ilce, k, ka, lat, lon))),
        // "Köyde ne var" kaldırıldı (kullanıcı: hep yalnızca cami çıkıyor; haritada köy içi kayıt yok denecek kadar az,
        // köydeki okul / sağlık evi gibi yerler zaten "Yakındaki hizmetler"de uzaklığıyla yazılıyor)
        // "Köyün arazisi" kartı kaldırıldı (kullanıcı: Bölge başlığında benzeri var, tekrar olmasın)
      ];
      var nufus = _nufus(kn);
      final parcalar = List<List<OzetKart>>.filled(kaynaklar.length, const []);
      final bekleyen = <int>{for (var i = 0; i < kaynaklar.length; i++) i};
      yeni.toplam = kaynaklar.length;
      if (nufus != null) yeni.kartlar = [nufus];
      yeni._haber();
      try {
        await Future.wait([
          for (var i = 0; i < kaynaklar.length; i++)
            () async {
              final t0 = DateTime.now();
              try {
                // bir kaynak takılırsa (yanıt vermeyen sunucu) özet onu sonsuza kadar beklemez
                parcalar[i] = await kaynaklar[i]();
              } catch (_) {}
              yeni.sureler[kaynakAdlari[i]] = DateTime.now().difference(t0).inMilliseconds;
              yeni.biten++;
              bekleyen.remove(i);
              yeni.bekleyenler = [for (final b in bekleyen) kaynakAdlari[b]];
              yeni.kartlar = _birlestir(nufus, parcalar);
              yeni._haber();
              final kalan = [for (final b in bekleyen) if (b < kaynakAdlari.length) kaynakAdlari[b]];
              ArkaPlan.guncelle('Köy bilgileri · $yazi · ${yeni.biten}/${yeni.toplam} kaynak'
                  '${kalan.isEmpty || kalan.length > 3 ? '' : ' · bekleyen: ${kalan.join(', ')}'}');
            }(),
          // köy nüfusu analizden gelince nüfus kartı eklenir
          () async {
            await gF;
            nufus = _nufus(kn);
            yeni.kartlar = _birlestir(nufus, parcalar);
            yeni._haber();
          }(),
          // köy bilgileri en çok 12 dakika beklenir: takılan kaynak yüzünden yükleme ve bildirim asılı kalmaz
        ]).timeout(const Duration(minutes: 12), onTimeout: () => const []);
      } finally {
        yeni
          ..bitti = true
          ..zaman = DateTime.now();
        yeni._haber();
        // kaynakların çoğu yanıt vermediyse (az kart) sonuç saklanmaz: sayfa yeniden açılınca tekrar sorulur
        if (yeni.kartlar.length >= 6) {
          await _diskYaz(anahtar, yeni.kartlar);
        }
        await ArkaPlan.bitir();
      }
    }();
    return yeni;
  }

  static List<OzetKart> _birlestir(OzetKart? nufus, List<List<OzetKart>> sonuclar) {
    final kartlar = <OzetKart>[];
    if (nufus != null) kartlar.add(nufus);
    // aynı başlıklı kartlar (ör. köken: köyün kendi maddesi + diğer kaynaklar) tek kartta birleşir
    for (final l in sonuclar) {
      for (final k in l) {
        final i = kartlar.indexWhere((x) => x.etiket == k.etiket && x.iklim == null && k.iklim == null);
        if (i < 0) {
          kartlar.add(k);
        } else {
          final o = kartlar[i];
          final gorulen = {for (final x in o.satirlar) x.metin};
          kartlar[i] = OzetKart(o.emoji, o.renk, o.etiket, o.baslik,
              aciklama: o.aciklama ?? k.aciklama,
              kaynak: o.kaynak,
              cubuklar: o.cubuklar.isNotEmpty ? o.cubuklar : k.cubuklar,
              serit: o.serit || k.serit,
              egri: o.egri.isNotEmpty ? o.egri : k.egri,
              url: o.url ?? k.url,
              satirlar: [
                ...o.satirlar,
                for (final x in k.satirlar)
                  if (!gorulen.contains(x.metin)) x
              ]);
        }
      }
    }
    // sıra: nüfus, köken, geçim, yatırım, turizm, meşhur yer, doğa, ürün, festival, afet, su, kişiler
    const sira = [
      'SU DURUMU', 'KÖY HAKKINDA', 'NÜFUS', 'KÖYÜN ARAZİSİ', 'KÖKENİ', 'KÖYDE NE VAR', 'BÜYÜK TESİSLER', 'NEYLE BİLİNİR', 'HABERLERDE KÖY', 'GEÇİM', 'KOOPERATİF', 'SİT TESCİLİ', 'RESMİ PROJE', 'BÖLGEYE GELEN YATIRIM', 'ÇEVREDEKİ BAHÇELER', 'TURİZM',
      'MEŞHUR YER', 'ÇEVREDEKİ DOĞA', 'MEŞHUR ÜRÜN',
      'FESTİVAL VE ŞENLİK', 'AFET', 'İKLİM'
    ];
    int sirasi(OzetKart k) {
      final v = sira.indexWhere((s) => k.etiket.startsWith(s));
      return v < 0 ? 99 : v;
    }
    // aynı sıradakiler geliş sırasını korur (sort kararlı değil: sıra numarası eşitse indeksle)
    final idx = {for (var i = 0; i < kartlar.length; i++) kartlar[i]: i};
    kartlar.sort((a, b) {
      final c = sirasi(a).compareTo(sirasi(b));
      return c != 0 ? c : idx[a]!.compareTo(idx[b]!);
    });
    return kartlar;
  }

  // ------------------------------------------------ nüfus (TÜİK, parsel analizinden)
  /// Nüfus özeti (kullanıcı isteği): son 10 yılın değişimi sabit eşiklerle tek başlıkta; son 3 yıl farklı
  /// gidiyorsa ayrıca yazılır. Yıl yıl liste yok, yalnızca küçük bir gidişat çizgisi.
  static String _gidis(double f, {bool kisa = false}) {
    if (f >= 10) return kisa ? 'artıyor' : 'Nüfus artıyor';
    if (f >= 3) return kisa ? 'hafif artıyor' : 'Nüfus hafif artıyor';
    if (f > -3) return kisa ? 'yerinde sayıyor' : 'Nüfus yerinde sayıyor';
    if (f > -10) return kisa ? 'hafif azalıyor' : 'Nüfus hafif azalıyor';
    if (f > -25) return kisa ? 'azalıyor' : 'Nüfus azalıyor';
    return kisa ? 'hızla azalıyor' : 'Nüfus hızla azalıyor';
  }

  static OzetKart? _nufus(Map? n) {
    final s = n?['seri'];
    if (n?['okuma'] != 3 || s is! Map || s.length < 2) return null;
    final yillar = s.keys.map((k) => int.tryParse('$k')).whereType<int>().toList()..sort();
    final son10 = yillar.length > 11 ? yillar.sublist(yillar.length - 11) : yillar;
    int d(int y) => (s['$y'] as num).toInt();
    final ilkY = son10.first, sonY = son10.last;
    final ilk = d(ilkY), son = d(sonY);
    if (ilk <= 0) return null;
    final f = (son - ilk) * 100 / ilk;
    String yz(double x) => x.abs() < 1 ? x.abs().toStringAsFixed(1).replaceAll('.', ',') : x.abs().round().toString();
    final isaret = son > ilk ? '+' : (son < ilk ? '−' : '');
    final baslik = _gidis(f);
    // son 3 yıl genel gidişten farklıysa
    String? yakin;
    if (son10.length >= 6) {
      final y3 = son10[son10.length - 4];
      if (d(y3) > 0) {
        final f3 = (son - d(y3)) * 100 / d(y3);
        final g3 = _gidis(f3 * 10 / 3, kisa: true); // 3 yılı 10 yıllık ölçeğe çevirerek aynı eşikler
        if (g3 != _gidis(f, kisa: true)) yakin = 'Son 3 yılda $g3 (${d(y3)} → $son)';
      }
    }
    final artis = f >= 3, azalis = f <= -3;
    return OzetKart(
      artis ? '📈' : (azalis ? '📉' : '➖'),
      artis ? const Color(0xFF2EE6A6) : (azalis ? const Color(0xFFFF7A85) : const Color(0xFFA3AAD6)),
      'NÜFUS · SON ${sonY - ilkY} YIL',
      baslik,
      aciklama: '$ilkY: ${_sayi(ilk)} → $sonY: ${_sayi(son)} kişi ($isaret%${yz(f)})${yakin == null ? '' : '\n$yakin'}',
      kaynak: 'TÜİK · Adrese Dayalı Nüfus Kayıt Sistemi',
      egri: [for (final y in son10) d(y)],
      url: 'https://biruni.tuik.gov.tr/medas/?kn=95&locale=tr',
    );
  }

  static String _sayi(int v) {
    final s = v.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
      b.write(s[i]);
    }
    return b.toString();
  }

  // ------------------------------------------------ köyün fotoğrafı: köyün kendi Wikidata kaydındaki resim (P18)
  // Doğru köy olduğundan emin olmak için: Vikipedi maddesi köy adıyla başlar ve ilçeyi anar; Wikidata kaydının
  // "bulunduğu yer" (P131) ilçenin (merkez ilçede ilin) adını taşır. Biri tutmazsa fotoğraf gösterilmez.
  /// Köyün gerçek fotoğrafı (Google Haritalar'daki köy kaydının fotoğrafı). Doğru köy olduğundan emin olmak için:
  /// kaydın türü yerleşim olmalı, adı köy adıyla başlamalı ve köy merkezine 6 km'den yakın olmalı.
  static Future<String?> googleKoyFotografi(
      String il, String ilce, String koy, double lat, double lon, String? anahtar) async {
    if (anahtar == null || anahtar.trim().isEmpty) return null;
    try {
      final koyAd = adSade(koy);
      final r = await http
          .post(Uri.parse('https://places.googleapis.com/v1/places:searchText'),
              headers: {
                'Content-Type': 'application/json',
                'X-Goog-Api-Key': anahtar.trim(),
                'X-Goog-FieldMask': 'places.displayName,places.types,places.location,places.photos',
              },
              body: jsonEncode({
                'textQuery': '${koy.replaceAll(RegExp(r'\s*\(.*?\)'), '')}, $ilce, $il',
                'languageCode': 'tr',
                'locationBias': {
                  'circle': {
                    'center': {'latitude': lat, 'longitude': lon},
                    'radius': 15000.0
                  }
                }
              }))
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return null;
      const yerlesim = {
        'locality', 'sublocality', 'sublocality_level_1', 'sublocality_level_2', 'neighborhood',
        'administrative_area_level_4', 'administrative_area_level_5', 'political'
      };
      for (final p in ((jsonDecode(utf8.decode(r.bodyBytes))['places'] as List?) ?? const [])) {
        final tur = ((p['types'] as List?) ?? const []).map((e) => '$e').toSet();
        if (tur.intersection(yerlesim).isEmpty) continue;
        final ad = _k('${p['displayName']?['text'] ?? ''}');
        if (!ad.startsWith(koyAd)) continue;
        final la = (p['location']?['latitude'] as num?)?.toDouble(), lo = (p['location']?['longitude'] as num?)?.toDouble();
        if (la == null || lo == null || Analiz.kmArasi(la, lo, lat, lon) > 6) continue;
        final fotolar = (p['photos'] as List?) ?? const [];
        if (fotolar.isEmpty) continue;
        return 'https://places.googleapis.com/v1/${fotolar.first['name']}/media?maxWidthPx=1400&key=${anahtar.trim()}';
      }
    } catch (_) {}
    return null;
  }

  static final Map<String, (String, String)?> _fotoOnbellek = {};
  static Future<(String, String)?> koyFotografi(String il, String ilce, String koy) async {
    final anahtar = '$il|$ilce|$koy';
    if (_fotoOnbellek.containsKey(anahtar)) return _fotoOnbellek[anahtar];
    (String, String)? sonuc;
    try {
      final koyAd = adSade(koy), ilceAd = adSade(ilce), ilAd = adSade(il);
      final ara = await _getir('https://tr.wikipedia.org/w/api.php?action=query&list=search&format=json&srlimit=6'
          '&srsearch=${Uri.encodeQueryComponent('$koyAd $ilceAd')}');
      String? baslik;
      for (final e in ((ara == null ? null : jsonDecode(ara)['query']?['search'] as List?) ?? const [])) {
        final t = _k('${e['title']}');
        if (t.startsWith(koyAd) && t.contains(ilceAd)) {
          baslik = '${e['title']}';
          break;
        }
      }
      if (baslik != null) {
        final pp = await _getir('https://tr.wikipedia.org/w/api.php?action=query&prop=pageprops&format=json&redirects=1'
            '&titles=${Uri.encodeQueryComponent(baslik)}');
        final sayfalar = (pp == null ? null : jsonDecode(pp)['query']?['pages'] as Map?) ?? const {};
        final qid = sayfalar.isEmpty ? null : (sayfalar.values.first['pageprops'] as Map?)?['wikibase_item'];
        if (qid != null) {
          final wd = await _getir(
              'https://www.wikidata.org/w/api.php?action=wbgetentities&ids=$qid&props=claims&format=json');
          final iddia = (wd == null ? null : jsonDecode(wd)['entities']?[qid]?['claims'] as Map?) ?? const {};
          final dosya = (iddia['P18'] as List?)?.firstOrNull?['mainsnak']?['datavalue']?['value'];
          final ustler = [
            for (final c in (iddia['P131'] as List?) ?? const []) c['mainsnak']?['datavalue']?['value']?['id']
          ].whereType<String>().toList();
          if (dosya is String && ustler.isNotEmpty) {
            final lb = await _getir('https://www.wikidata.org/w/api.php?action=wbgetentities&ids=${ustler.join('|')}'
                '&props=labels&languages=tr&format=json');
            final ent = (lb == null ? null : jsonDecode(lb)['entities'] as Map?) ?? const {};
            final adlar = [for (final e in ent.values) _k('${e['labels']?['tr']?['value'] ?? ''}')];
            final dogru = adlar.any((a) => a.contains(ilceAd) || (ilceAd == 'merkez' && a.contains(ilAd)));
            if (dogru) {
              sonuc = (
                'https://commons.wikimedia.org/wiki/Special:FilePath/${Uri.encodeComponent(dosya)}?width=1200',
                'https://commons.wikimedia.org/wiki/File:${Uri.encodeComponent(dosya.replaceAll(' ', '_'))}'
              );
            }
          }
        }
      }
    } catch (_) {}
    _fotoOnbellek[anahtar] = sonuc;
    return sonuc;
  }

  // ------------------------------------------------ Vikipedi: yalnızca köyün kendi maddesi (köken, geçim, köy hakkında)
  /// Vikipedi maddesi gerçekten bu köyün mü (ad benzerliği 3. aşama): maddenin Wikidata kaydındaki konum köy
  /// noktasına en çok 15 km olmalı; konum kaydı yoksa bağlı olduğu birim bu ilçe olmalı. İkisi de yoksa alınmaz.
  static Future<bool> _vikiKonumTutar(String dil, String baslik, String ilce, double lat, double lon) async {
    try {
      final pp = await _getir('https://$dil.wikipedia.org/w/api.php?action=query&prop=pageprops&format=json&redirects=1'
          '&titles=${Uri.encodeQueryComponent(baslik)}');
      final sayfalar = (pp == null ? null : jsonDecode(pp)['query']?['pages'] as Map?) ?? const {};
      final qid = sayfalar.isEmpty ? null : (sayfalar.values.first['pageprops'] as Map?)?['wikibase_item'];
      if (qid == null) return false;
      final wd = await _getir('https://www.wikidata.org/w/api.php?action=wbgetentities&ids=$qid&props=claims&format=json');
      final iddia = (wd == null ? null : jsonDecode(wd)['entities']?[qid]?['claims'] as Map?) ?? const {};
      final k = (iddia['P625'] as List?)?.firstOrNull?['mainsnak']?['datavalue']?['value'];
      if (k is Map && k['latitude'] is num && k['longitude'] is num) {
        return Analiz.kmArasi(lat, lon, (k['latitude'] as num).toDouble(), (k['longitude'] as num).toDouble()) <= 15;
      }
      final ustler = [
        for (final c in (iddia['P131'] as List?) ?? const []) c['mainsnak']?['datavalue']?['value']?['id']
      ].whereType<String>().toList();
      if (ustler.isEmpty) return false;
      final lb = await _getir('https://www.wikidata.org/w/api.php?action=wbgetentities&ids=${ustler.join('|')}'
          '&props=labels&languages=tr&format=json');
      final ent = (lb == null ? null : jsonDecode(lb)['entities'] as Map?) ?? const {};
      final ilceK = _k(adSade(ilce));
      return ent.values.any((e) => _kelime(_k('${e['labels']?['tr']?['value'] ?? ''}'), ilceK));
    } catch (_) {
      return false;
    }
  }

  /// Vikipedi düz metnini cümlelere ayırır; bölüm başlıkları ("== Tarihçe ==") cümleye yapışmaz.
  static List<String> vikiCumleleri(String metin) => metin
      .replaceAll(RegExp(r'=+[^=\n]*=+'), '\n')
      .replaceAll(RegExp(r'\n+'), ' ')
      .split(RegExp(r'(?<=[.!?])\s+'))
      .map((c) => c.trim())
      .where((c) => c.length > 20 && c.length < 400 && !c.startsWith('='))
      .toList();

  static Future<List<OzetKart>> _vikipedi(String il, String ilce, String koy, String koyAd, double lat, double lon) async {
    final ara = await _getir('https://tr.wikipedia.org/w/api.php?action=query&list=search&format=json&srlimit=6'
        '&srsearch=${Uri.encodeQueryComponent('$koyAd ${adSade(ilce)}')}');
    if (ara == null) return [];
    final adaylar = ((jsonDecode(ara)['query']?['search'] as List?) ?? const [])
        .map((e) => '${e['title']}')
        .toList();
    String? baslik;
    for (final t in adaylar) {
      final k = _k(t);
      if (k.startsWith(koyAd) && k.contains(_k(adSade(ilce)))) {
        baslik = t;
        break;
      }
    }
    if (baslik == null) return [];
    if (!await _vikiKonumTutar('tr', baslik, ilce, lat, lon)) return [];
    final ham = await _getir('https://tr.wikipedia.org/w/api.php?action=query&prop=extracts|pageprops&explaintext=1'
        '&format=json&redirects=1&titles=${Uri.encodeQueryComponent(baslik)}');
    if (ham == null) return [];
    final sayfalar = (jsonDecode(ham)['query']?['pages'] as Map?) ?? const {};
    if (sayfalar.isEmpty) return [];
    final sayfa = sayfalar.values.first as Map;
    final metin = '${sayfa['extract'] ?? ''}';
    // sayfa gerçekten bu ilçeyi anlatıyor mu
    if (!_k(metin).contains(_k(adSade(ilce)))) return [];
    final url = 'https://tr.wikipedia.org/wiki/${Uri.encodeComponent(baslik.replaceAll(' ', '_'))}';
    // bölüm başlıkları ("== Tarihçe ==") ayrı satırdır: kaldırılır. (Hata: başlık sonraki cümleye yapışıp "=" ile
    // başladığı için cümle atılıyordu → Sarıca / Dörtyol'un "Köyün adı 1902 kayıtlarında Sarıcak" bilgisi çıkmıyordu)
    final cumleler = vikiCumleleri(metin);

    const kokenSoz = [
      'muhacir', 'mübadil', 'mübadele', 'göçmen', 'yörük', 'türkmen', 'çerkez', 'abaza', 'gürcü', 'boşnak',
      'arnavut', 'pomak', 'tatar', 'kırım', 'alevi', 'bektaşi', 'tahtacı', 'rum', 'ermeni', 'süryani', 'kürt',
      'zaza', 'manav', 'çepni', 'yerleşmiş', 'yerleşti', 'kurulmuş', 'kurulduğu', 'iskân', 'iskan', 'göç ed',
      'rumeli', 'balkan', 'bulgaristan', 'yunanistan', 'kafkas', 'aşiret', 'oymak'
    ];
    final koken = <String>[], gecim = <String>[], un = <String>[];
    for (final c in cumleler) {
      final k = _k(c);
      if (un.isEmpty && _unKalibi.hasMatch(k)) {
        un.add(c);
      } else if (koken.length < 2 && kokenSoz.any((w) => _kelime(k, w))) {
        koken.add(c);
      } else if (gecim.isEmpty && _gecimKalibi.hasMatch(k)) {
        gecim.add(c);
      }
    }
    // köy hakkında: maddenin kendisinden, kalıp bilgi (bağlı olduğu ilçe, nüfus, altyapı listesi) dışındaki ilk 2 cümle
    final kalip = RegExp(r'bağlı bir (köy|mahalle)|nüfus|iklim|uzaklı|posta kodu|telefon|elektrik|şebeke|kanalizasyon|'
        r'sağlık ocağı|ptt|okulu? (yok|var)|ilköğretim|asfalt|muhtar|koordinat|rakım|yükselti|yüz ?ölçüm|'
        // her büyükşehir köyü için aynı yazılan kanun cümlesi köy hakkında bilgi değildir
        r'6360|mahalleye dönüş|mahalle oldu|mahalle statüsü|tüzel kişiliği');
    final kullanildi = {...un, ...koken, ...gecim};
    final hakkinda = [
      for (final c in cumleler)
        if (!kullanildi.contains(c) && !kalip.hasMatch(_k(c)) && _k(c).contains(' ')) c
    ].take(2).toList();
    final kartlar = <OzetKart>[];
    if (hakkinda.isNotEmpty) {
      kartlar.add(OzetKart('📖', const Color(0xFF8FB3FF), 'KÖY HAKKINDA',
          koy.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim(),
          aciklama: hakkinda.join(' '), url: url));
    }
    if (un.isNotEmpty) {
      kartlar.add(OzetKart('✨', const Color(0xFFFFC94D), 'NEYLE BİLİNİR', 'Kaynaklarda köy',
          aciklama: un.map((c) => '«$c»').join('\n'), kaynak: 'Vikipedi · $baslik', url: url));
    }
    if (koken.isNotEmpty) {
      kartlar.add(OzetKart('🧭', const Color(0xFFB57BFF), 'KÖKENİ VE KÜLTÜRÜ', 'Kaynaklarda köyün kökeni',
          aciklama: koken.map((c) => '«$c»').join('\n'), kaynak: 'Vikipedi · $baslik', url: url));
    }
    if (gecim.isNotEmpty) {
      kartlar.add(OzetKart('🌾', const Color(0xFFC5F27A), 'GEÇİM KAYNAĞI', 'Köy neyle geçiniyor?',
          aciklama: gecim.map((c) => '«$c»').join('\n'), kaynak: 'Vikipedi · $baslik', url: url));
    }

    return kartlar;
  }

  // ------------------------------------------------ Türk Patent: coğrafi işaretli ürünler
  static Future<List<OzetKart>> _cografiIsaret(String il, String ilce, String koyAd) async {
    final bulunan = <int, Map>{};
    final merkezIlce = _k(adSade(ilce)) == 'merkez';
    // il adıyla da aranır: "Bilecik Balı" (ilçesi Bozüyük) gibi il adını taşıyan ama bir ilçeye kayıtlı ürünler
    for (final terim in {adSade(ilce), koyAd, adSade(il)}) {
      if (terim.length < 3 || _k(terim) == 'merkez') continue;
      final j = await _getir('https://ci.turkpatent.gov.tr/api/public/signs?q=${Uri.encodeQueryComponent(terim)}'
          '&page=0&size=100');
      if (j == null) continue;
      for (final e in ((jsonDecode(j)['items'] as List?) ?? const [])) {
        if (e is! Map) continue;
        if (e['registered'] != true && '${e['status']?['name']}' != 'Tescilli') continue;
        if (_k('${e['city']?['name'] ?? ''}') != _k(il)) continue;
        final ad = _k('${e['name'] ?? ''}');
        final ilceKaydi = _k('${e['district']?['name'] ?? ''}');
        final ilceTut = ilceKaydi.isNotEmpty && ilceKaydi == _k(adSade(ilce));
        // merkez ilçedeki parsel: ilçesi yazılmamış ya da "Merkez" olan, il adını taşıyan ürünler şehrin ürünüdür
        final merkezUrunu = merkezIlce && (ilceKaydi.isEmpty || ilceKaydi == 'merkez') && ad.contains(_k(adSade(il)));
        if (!ilceTut && !merkezUrunu && !ad.contains(_k(adSade(ilce))) && !ad.contains(koyAd)) continue;
        // ad benzerliği: ürünün ilçesi kayıtlı ve başka ilçeyse (aynı adlı başka köy / yer) alınmaz
        if (ilceKaydi.isNotEmpty && !ilceTut && !merkezUrunu && !(merkezIlce && ilceKaydi == 'merkez')) continue;
        if (!ilceTut && !merkezUrunu && !ad.contains(_k(adSade(ilce))) &&
            !RegExp('(^|[^a-zçğıöşüâîû])${RegExp.escape(koyAd)}(\$|[^a-zçğıöşüâîû])').hasMatch(ad)) continue;
        bulunan[(e['id'] as num).toInt()] = e;
      }
    }
    if (bulunan.isEmpty) return [];
    final satirlar = [
      for (final e in bulunan.values)
        OzetSatir('${e['name']}',
            alt: [
              '${e['type']?['name'] ?? 'Coğrafi işaret'}',
              if (e['ab'] is Map && '${e['ab']['status']}' == 'TESCILLI') 'AB tescilli',
            ].join(' · '),
            url: 'https://ci.turkpatent.gov.tr/veri-tabani?q=${Uri.encodeQueryComponent('${e['name']}')}'),
    ];
    return [
      OzetKart('🏅', const Color(0xFFFFD95A), 'MEŞHUR ÜRÜN', 'Coğrafi işaretli ürünler',
          satirlar: satirlar, kaynak: 'Türk Patent ve Marka Kurumu')
    ];
  }

  // ------------------------------------------------ OpenStreetMap: 10 km içi meşhur yer, doğa, turizm
  // ------------------------------------------------ köken: köyün kendi maddesi dışındaki kaynaklar
  static const _kokenTr = [
    'muhacir', 'mübadil', 'mübadele', 'göçmen', 'yörük', 'türkmen', 'çerkez', 'çerkes', 'abaza', 'gürcü', 'boşnak',
    'arnavut', 'pomak', 'tatar', 'alevi', 'bektaşi', 'tahtacı', 'rum', 'ermeni', 'süryani', 'kürt', 'zaza', 'manav',
    'çepni', 'laz', 'rumeli', 'balkan', 'kafkas', 'aşiret', 'oymak', 'iskân', 'iskan', 'avşar', 'afşar', 'karakeçili',
    'sarıkeçili', 'kıpçak', 'oğuz', 'kayı', 'bayat', 'beydili', 'karapapak', 'terekeme', 'ahıska', 'kırım', 'dağıstan',
    'çeçen', 'lezgi', 'oset', 'kabartay', 'kazak', 'özbek', 'uygur', 'kırgız', 'afgan', 'bulgaristan', 'yunanistan',
    'selanik', 'makedon', 'kosova', 'sancak', 'arap', 'nusayri', 'yezidi', 'roman', 'çingene', 'kıbrıs', 'gacal',
    'torlak', 'dobruca', 'tatarlar', 'boşnaklar', 'yörükler', 'türkmenler', 'göç etmiş', 'göç eden', 'yerleştiril',
    'yerleşmiş', 'kurulmuş', 'kurucu', 'adını', 'aşireti', 'obası', 'cemaati', 'mezhep', 'caferi', 'şafi', 'hanefi'
  ];
  // İngilizce Vikipedi: anahtar kelime → Türkçe karşılığı (yorum değil, kelimenin karşılığı)
  static const _kokenEn = {
    'turkmen': 'Türkmen', 'yörük': 'Yörük', 'yoruk': 'Yörük', 'circassian': 'Çerkes', 'abkhaz': 'Abaza',
    'georgian': 'Gürcü', 'bosniak': 'Boşnak', 'albanian': 'Arnavut', 'pomak': 'Pomak', 'tatar': 'Tatar',
    'alevi': 'Alevi', 'kurd': 'Kürt', 'zaza': 'Zaza', 'laz': 'Laz', 'muhacir': 'muhacir',
    'population exchange': 'mübadil', 'immigrants': 'göçmen', 'manav': 'Manav', 'çepni': 'Çepni', 'chepni': 'Çepni',
    'armenian': 'Ermeni', 'greek': 'Rum', 'assyrian': 'Süryani', 'balkan': 'Balkan göçmeni',
  };

  static Future<List<OzetKart>> _kokenAra(String il, String ilce, String koy, String koyAd, double lat, double lon) async {
    final ad = koy.replaceAll(RegExp(r'\s*\(.*?\)'), '').replaceAll(RegExp(r'\s+(Köyü|Mahallesi)$'), '').trim();
    final satirlar = <OzetSatir>[];
    // 1) Türkçe Vikipedi: köy adını ve bir köken kelimesini aynı cümlede anan sayfalar (ilçe maddesi, listeler)
    final ara = await _getir('https://tr.wikipedia.org/w/api.php?action=query&list=search&format=json&srlimit=6'
        '&srsearch=${Uri.encodeQueryComponent('"$ad" $ilce (${_kokenTr.take(16).join(' OR ')})')}');
    final basliklar = [
      for (final e in ((ara == null ? null : jsonDecode(ara)['query']?['search'] as List?) ?? const [])) '${e['title']}'
    ];
    for (final b in basliklar.take(4)) {
      final x = await _getir('https://tr.wikipedia.org/w/api.php?action=query&prop=extracts&explaintext=1&format=json'
          '&titles=${Uri.encodeQueryComponent(b)}');
      final sayfa = (x == null ? null : jsonDecode(x)['query']?['pages'] as Map?)?.values.firstOrNull;
      final metin = '${sayfa?['extract'] ?? ''}';
      for (final c in metin.split(RegExp(r'(?<=[.!?])\s+|\n+'))) {
        final k = _k(c);
        if (c.length > 400 || !_kelime(k, koyAd) || !_kokenTr.any((w) => _kelime(k, w))) continue;
        // aynı adlı başka köyün cümlesi alınmaz ("Gündoğdu, Kürtün – Gümüşhane ili...": "kürt" sözcüğü de
        // "Kürtün" yer adından eşleşiyordu). Cümlede bu köyün ilçesi ya da ili geçmeli ve başka il geçmemeli.
        if (!ayniKoy(c, koyAd, ilce, il, baglam: b)) continue;
        // köken sözcüğü bir yer adının parçası olmamalı ("manav" ⊂ "Manavgat", "kürt" ⊂ "Kürtün")
        if (!_kokenTr.any((w) => RegExp('(^|[^a-zçğıöşüâîû])${RegExp.escape(w)}(\$|[^a-zçğıöşüâîû]|ler|lar|lerin|ların|lere|lara|ce|ca|çe|ça|dır|dir)').hasMatch(k))) continue;
        satirlar.add(OzetSatir('«${c.trim()}»',
            alt: b, url: 'https://tr.wikipedia.org/wiki/${Uri.encodeComponent(b.replaceAll(' ', '_'))}'));
        if (satirlar.length >= 3) break;
      }
      if (satirlar.length >= 3) break;
    }
    // 2) İngilizce Vikipedi: köyün kendi maddesi ("X, İlçe")
    final en = await _getir('https://en.wikipedia.org/w/api.php?action=query&prop=extracts&explaintext=1&format=json'
        '&redirects=1&titles=${Uri.encodeQueryComponent('$ad, $ilce')}');
    final enSayfa = (en == null ? null : jsonDecode(en)['query']?['pages'] as Map?)?.values.firstOrNull;
    final enMetin = '${enSayfa?['extract'] ?? ''}';
    if (enMetin.isNotEmpty && _k(enMetin).contains(_k(adSade(ilce))) &&
        await _vikiKonumTutar('en', '$ad, $ilce', ilce, lat, lon)) {
      for (final c in enMetin.split(RegExp(r'(?<=[.!?])\s+|\n+'))) {
        final k = c.toLowerCase();
        final bul = _kokenEn.entries.where((e) => k.contains(e.key)).map((e) => e.value).toSet();
        if (bul.isEmpty) continue;
        satirlar.add(OzetSatir(bul.join(', '),
            alt: '«${c.trim()}»',
            url: 'https://en.wikipedia.org/wiki/${Uri.encodeComponent('$ad, $ilce'.replaceAll(' ', '_'))}'));
        break;
      }
    }
    // 3) Haber başlıkları: köy adı + köken kelimesi aynı başlıkta
    final rss = await _haberAra('"$ad" $ilce (muhacir OR yörük OR çerkez OR pomak OR boşnak OR gürcü OR alevi OR manav OR türkmen OR mübadil)');
    if (rss != null) {
      final koyKalibi = RegExp('(^|[^a-zçğıöşüâîû])${RegExp.escape(koyAd)}\\s?(köy|mahalle)');
      final adaylar = <(String, String, DateTime?, String)>[];
      for (final m in RegExp(r'<item>([\s\S]*?)</item>').allMatches(rss)) {
        final it = m.group(1)!;
        String al(String e) => _duz(RegExp('<$e[^>]*>([\\s\\S]*?)</$e>').firstMatch(it)?.group(1) ?? '');
        var baslik = al('title');
        final kaynak = al('source');
        if (kaynak.isNotEmpty && baslik.endsWith(' - $kaynak')) baslik = baslik.substring(0, baslik.length - kaynak.length - 3);
        final b = ' ${_k(baslik)} ';
        if (!koyKalibi.hasMatch(b) || !_kokenTr.any((w) => _kelime(b, w))) continue;
        if (!ayniKoy(baslik, koyAd, ilce, il)) continue;
        DateTime? t;
        try {
          t = HttpDate.parse(al('pubDate'));
        } catch (_) {}
        adaylar.add((baslik, _k(kaynak), t, al('link')));
      }
      // iki yayın doğrulaması: aynı haber (başlık sözcüklerinin yarısı ortak) en az iki ayrı yayında çıkmış olmalı
      Set<String> soz(String b) => {for (final w in _k(b).split(RegExp(r'[^a-zçğıöşüâîû0-9]+'))) if (w.length >= 4) w};
      final yazilan = <String>{};
      for (final x in adaylar) {
        final a = soz(x.$1);
        final yayin = {
          for (final y in adaylar)
            if (a.isNotEmpty && soz(y.$1).isNotEmpty &&
                a.intersection(soz(y.$1)).length / math.min(a.length, soz(y.$1).length) >= 0.5)
              y.$2
        }..removeWhere((k) => k.isEmpty);
        if (yayin.length < 2 || !yazilan.add(_k(x.$1))) continue;
        final t = x.$3;
        satirlar.add(OzetSatir(x.$1,
            alt: t == null ? null : '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}.${t.year}',
            url: x.$4,
            etiket: 'Haber'));
        if (satirlar.length >= 6) break;
      }
    }
    if (satirlar.isEmpty) return [];
    return [OzetKart('🧬', const Color(0xFFB57BFF), 'KÖKENİ VE KÜLTÜRÜ', 'Kaynaklarda köyün kökeni', satirlar: satirlar)];
  }

  // ------------------------------------------------ köy neyle anılıyor: konu listesi yok, kalıp ve tekrar var
  // Vikipedi cümlesi: her konuya uyan "bilinir / ünlü / üretilir / geçimini sağlar" kalıpları.
  static final _unKalibi = RegExp(r'meşhur|ünlü|ününü|tanın[ıa]r|tanınmış|tanınan|bilinir|bilinen|ile anılır|'
      r'adını taşı|çekildi|çekilmiş|önde gelen|en büyük|en çok|en fazla|merkezi(dir)?(\s|$|[.,])');
  static final _gecimKalibi = RegExp(r'geçim|ekonomi|uğraş|ekil(ir|en|mekte)|yetiştiril|yetiştiricili|üretil|'
      r'üretim|üretici|gelir kaynağ|başlıca|faaliyet');

  /// Türkçe çekim eklerini (yalnızca dil bilgisi ekleri) atıp kelimenin gövdesini verir: "üzümleri" → "üzüm".
  static const _ekler = [
    'larından', 'lerinden', 'larının', 'lerinin', 'ları', 'leri', 'lar', 'ler', 'ndan', 'nden', 'nın', 'nin',
    'nun', 'nün', 'yla', 'yle', 'dan', 'den', 'tan', 'ten', 'nda', 'nde', 'sı', 'si', 'su', 'sü', 'ın', 'in',
    'un', 'ün', 'da', 'de', 'ta', 'te', 'ya', 'ye', 'yı', 'yi', 'yu', 'yü', 'la', 'le', 'na', 'ne', 'ı', 'i',
    'u', 'ü', 'a', 'e'
  ];
  static String _govde(String w) {
    var g = w;
    for (var tur = 0; tur < 3; tur++) {
      final e = _ekler.where((x) => g.endsWith(x) && g.length - x.length >= 3).firstOrNull;
      if (e == null) break;
      g = g.substring(0, g.length - e.length);
    }
    return g;
  }

  // haber dilinde her köy için geçen genel kelimeler (konu değil): bunlar sayılmaz
  static final Set<String> _genel = {
    for (final w in '''
ve ile için gibi olan oldu olarak daha çok en bir iki üç dört beş on yüz bin milyon yeni eski büyük küçük ilk son
her bu şu o da de mi ne neden nasıl kim hangi kadar sonra önce artık bile hem ama fakat ancak değil var yok tüm
bütün kendi göre karşı arasında üzerinde içinde yer yerde zaman gün günü yıl yılı yıllık ay hafta sabah akşam gece
bugün dün yarın saat dakika kişi kişiyi vatandaş vatandaşlar halk halkı aile ailesi çocuk çocuklar kadın kadınlar erkek
genç gençler yaşlı adam yaşayan yaşıyor yaşam hayat köy köyü köylü köylüler köylere köyde köyün köyler mahalle mahallesi
muhtar muhtarı muhtarlık belediye belediyesi başkan başkanı başkanlığı vali valisi valilik kaymakam kaymakamı kaymakamlık
bakan bakanı bakanlık bakanlığı milletvekili müdür müdürü müdürlüğü il ilçe ilçesi ilçede merkez merkezi türkiye
türk dünya devlet hükümet parti chp akp mhp iyi seçim aday adayı ziyaret ziyareti toplantı açılış açıldı
açılışı tören töreni program programı proje projesi çalışma çalışması hizmet hizmeti yatırım destek desteği
etkinlik etkinliği festival festivali şenlik şenliği kutlama kutladı düzenlendi düzenledi yapıldı yaptı yapılan
yapacak gerçekleşti gerçekleştirildi başladı başlıyor başlayan sürüyor devam edildi etti eden ediyor edilen verdi
verildi veren aldı alındı alan geldi gelen gitti giden çıktı çıkan oluyor olacak olmuş ettiler yaptılar
dedi diyor açıkladı açıklama açıklaması uyarı uyardı haber haberi haberleri video foto fotoğraf görüntü görüntüler
anlattı anlatıyor söyledi bekliyor istiyor tepki sorun sorunu çözüm talep şikayet büyükşehir kaza kazası yaralı
yaralandı öldü ölü hayatını kaybetti cenaze toprağa şehit jandarma polis gözaltı tutuklandı operasyon
cinayet silahlı kavga yangın sel deprem dolu fırtına heyelan su suyu yol yolu yolları elektrik okul okulu cami camii
sağlık hastane doktor öğrenci öğretmen eğitim spor maç takım futbol kupa şampiyon güzel özel önemli
milli ulusal uluslararası anadolu ajansı ihlas dha aa iha izle dakika flaş detaylar ortaya
hakkında nerede bilgi bilgiler özellikleri nasıl gidilir haberleri
'''.split(RegExp(r'\s+')))
      if (w.isNotEmpty) _govde(trKucuk(w))
  };

  static const _iller = 'adana,adıyaman,afyonkarahisar,ağrı,amasya,ankara,antalya,artvin,aydın,balıkesir,bilecik,'
      'bingöl,bitlis,bolu,burdur,bursa,çanakkale,çankırı,çorum,denizli,diyarbakır,edirne,elazığ,erzincan,erzurum,'
      'eskişehir,gaziantep,giresun,gümüşhane,hakkari,hatay,ısparta,mersin,istanbul,izmir,kars,kastamonu,kayseri,'
      'kırklareli,kırşehir,kocaeli,konya,kütahya,malatya,manisa,kahramanmaraş,mardin,muğla,muş,nevşehir,niğde,ordu,'
      'rize,sakarya,samsun,siirt,sinop,sivas,tekirdağ,tokat,trabzon,tunceli,şanlıurfa,uşak,van,yozgat,zonguldak,'
      'aksaray,bayburt,karaman,kırıkkale,batman,şırnak,bartın,ardahan,ığdır,yalova,karabük,kilis,osmaniye,düzce';

  /// Türkiye'deki ilçe adları (Wikidata "Türkiye'nin ilçeleri", Aralık 2026). Ad benzerliği doğrulamasının
  /// 3. aşamasında kullanılır: köy adının hemen yanında başka bir ilçe adı geçiyorsa haber o ilçedeki aynı adlı köyündür.
  static const _ilceler = 'abana,acıgöl,acıpayam,adaklı,adalar,adapazarı,adilcevaz,adıyaman,afyonkarahisar,afşin,ahlat,ahmetli,ahırlı,akdağmadeni,akdeniz,akhisar,akkuş,akkışla,akpınar,aksaray,akseki,aksu,akyaka,akyazı,akyurt,akçaabat,akçadağ,akçakale,akçakent,akçakoca,akören,akıncılar,akşehir,alaca,alacakaya,aladağ,alanya,alaplı,alaçam,alaşehir,aliağa,almus,alpu,altunhisar,altıeylül,altındağ,altınekin,altınova,altıntaş,altınyayla,altınözü,alucra,amasra,amasya,anamur,andırın,antakya,araban,araklı,aralık,arapgir,araç,ardahan,ardanuç,ardeşen,arguvan,arhavi,arife,arifiye,armutlu,arnavutköy,arpaçay,arsuz,artova,artuklu,artvin,arıcak,asarcık,aslanapa,atabey,atakum,ataşehir,atkaracalar,avanos,avcılar,ayancık,ayaş,aybastı,aydıncık,aydıntepe,ayrancı,ayvacık,ayvalık,azdavay,ağaçören,ağlasun,ağlı,ağrı,ağın,aşkale,babadağ,babaeski,bafra,bahçe,bahçelievler,bahçesaray,bahşılı,baklan,bakırköy,balya,balâ,balçova,balıkesir,balışeyh,banaz,bandırma,bartın,baskil,batman,battalgazi,bayat,bayburt,baykan,bayraklı,bayramiç,bayrampaşa,bayramören,bayındır,bağcılar,bağlar,başakşehir,başiskele,başkale,başmakçı,başyayla,başçiftlik,bekilli,belen,bergama,besni,beyağaç,beydağ,beykoz,beylikdüzü,beylikova,beyoğlu,beypazarı,beytüşşebap,beyşehir,beşikdüzü,beşiktaş,beşiri,biga,bigadiç,bilecik,bingöl,birecik,bismil,bitlis,bodrum,bolu,bolvadin,bor,bornova,borçka,boyabat,bozcaada,bozdoğan,bozkurt,bozkır,bozova,boztepe,bozyazı,bozüyük,boğazkale,boğazlıyan,buca,bucak,buharkent,bulancak,bulanık,buldan,burdur,burhaniye,bünyan,büyükorhan,büyükçekmece,canik,ceyhan,ceylanpınar,cide,cihanbeyli,cizre,cumayeri,daday,dadaşkent,dalaman,damal,darende,dargeçit,darıca,datça,dazkırı,defne,delice,demirci,demirköy,demirözü,demre,denizli,derbent,derebucak,derecik,dereli,derepazarı,derik,derince,derinkuyu,dernekpazarı,develi,devrek,devrekani,dicle,didim,digor,dikili,dikmen,dilovası,dinar,divriği,diyadin,dodurga,domaniç,doğanhisar,doğankent,doğanyol,doğanyurt,doğanşar,doğanşehir,doğubayazıt,dulkadiroğlu,dumlupınar,durağan,dursunbey,dörtdivan,dörtyol,düzce,düziçi,düzköy,eceabat,edirne,edremit,efeler,eflani,ekinözü,elazığ,elbeyli,elbistan,eldivan,eleşkirt,elmadağ,elmalı,emet,emirdağ,emirgazi,enez,erbaa,erciş,erdek,erdemli,erenler,ereğli,erfelek,ergani,ergene,ermenek,eruh,erzin,erzincan,erzurum,esenler,esenyurt,eskil,eskipazar,espiye,etimesgut,evciler,evren,eynesil,ezine,eğil,eğirdir,eşme,fatih,fatsa,feke,felahiye,ferizli,fethiye,finike,foça,fındıklı,gaziemir,gaziosmanpaşa,gazipaşa,gebze,gediz,gelendost,gelibolu,gemerek,gemlik,genç,gercüş,gerede,gerger,germencik,gerze,gevaş,geyve,giresun,göksun,gökçeada,gökçebey,gölbaşı,gölcük,göle,gölhisar,gölköy,gölmarmara,gölova,gölpazarı,gölyaka,gömeç,gönen,gördes,görele,göynücek,göynük,güce,gülağaç,gülnar,gülyalı,gülşehir,gümüşhacıköy,gümüşhane,gümüşova,gündoğmuş,güneysu,güneysınır,güngören,günyüzü,gürgentepe,güroymak,gürpınar,gürsu,gürün,güzelbahçe,güzelyurt,güçlükonak,hacıbektaş,hacılar,hadim,hafik,hakkâri,halfeti,halkapınar,hamamözü,hamur,han,hanak,hani,hanönü,harmancık,harran,hasanbeyli,hasankeyf,hasköy,hassa,havran,havsa,havza,haymana,hayrabolu,hayrat,hazro,hekimhan,hemşin,hendek,hilvan,hisarcık,hizan,hocalar,honaz,hopa,horasan,hozat,hüyük,hınıs,ılgın,ılıca,ısparta,ığdır,kabadüz,kabataş,kadirli,kadıköy,kadınhanı,kadışehri,kahramanmaraş,kahta,kale,kalecik,kalkandere,kaman,kandıra,kangal,kapaklı,karabağlar,karaburun,karabük,karacabey,karacasu,karadeniz ereğli,karahallı,karaisalı,karakeçili,karakoyunlu,karakoçan,karaman,karamanlı,karamürsel,karapürçek,karapınar,karasu,karatay,karataş,karayazı,karaçoban,karesi,kargı,karkamış,karpuzlu,kars,kartal,kartepe,karşıyaka,kastamonu,kavak,kayapınar,kaynarca,kaynaşlı,kazan,kazımkarabekir,kağıthane,kağızman,kaş,keban,keles,kelkit,kemah,kemaliye,kemalpaşa,kemer,kepez,kepsut,keskin,kestel,keçiborlu,keçiören,keşan,keşap,kilimli,kilis,kiraz,kocaali,kocaköy,kocasinan,kofçaz,konak,korgan,korgun,korkut,korkuteli,kovancılar,koyulhisar,kozaklı,kozan,kozlu,kozluk,koçarlı,kula,kulp,kulu,kuluncak,kumlu,kumluca,kumru,kurtalan,kurucaşile,kurşunlu,kuyucak,kuşadası,köprübaşı,köprüköy,körfez,köse,köyceğiz,köşk,küre,kürtün,kütahya,küçükçekmece,kıbrıscık,kınık,kırkağaç,kırklareli,kırıkhan,kırıkkale,kırşehir,kızılcahamam,kızıltepe,kızılören,kızılırmak,ladik,lalapaşa,lapseki,laçin,lice,lüleburgaz,maden,mahmudiye,malatya,malazgirt,malkara,maltepe,mamak,manavgat,manisa,manyas,marmara,marmara ereğlisi,marmaris,mazgirt,mazıdağı,maçka,mecitözü,melikgazi,menderes,menemen,mengen,menteşe,meram,meriç,merkez,merkezefendi,merzifon,mesudiye,mezitli,midyat,mihalgazi,mihalıççık,milas,mucur,mudanya,mudurnu,muradiye,murgul,musabeyli,mustafakemalpaşa,mutki,muğla,muş,nallıhan,narlıdere,narman,nazilli,nazımiye,nevşehir,niksar,nilüfer,nizip,nurdağı,nurhak,nusaybin,odunpazarı,of,oltu,olur,ondokuzmayıs,ordu,orhaneli,orhangazi,orta,ortaca,ortahisar,ortaköy,osmancık,osmaneli,osmangazi,osmaniye,otlukbeli,ovacık,oğuzeli,oğuzlar,palandöken,palu,pamukkale,pamukova,pasinler,patnos,payas,pazar,pazarcık,pazarlar,pazaryeri,pazaryolu,pehlivanköy,pendik,pertek,pervari,perşembe,piraziz,polateli,polatlı,posof,pozantı,pursaklar,pülümür,pütürge,pınarbaşı,pınarhisar,refahiye,reyhanlı,reşadiye,rize,safranbolu,saimbeyli,salihli,salıpazarı,samandağ,samsat,sancaktepe,sandıklı,sapanca,saray,saraydüzü,saraykent,sarayköy,sarayönü,saruhanlı,sarıcakaya,sarıgöl,sarıkamış,sarıkaya,sarıoğlan,sarıveliler,sarıyahşi,sarıyer,sarız,sarıçam,sason,savaştepe,savur,seben,seferihisar,selendi,selim,selçuk,selçuklular,senirkent,serdivan,serik,serinhisar,seydikemer,seydiler,seydişehir,seyhan,seyitgazi,siirt,silifke,silivri,silopi,silvan,simav,sinanpaşa,sincan,sincik,sinop,sivas,sivaslı,siverek,sivrice,sivrihisar,solhan,soma,sorgun,sulakyurt,sultanbeyli,sultandağı,sultangazi,sultanhanı,sultanhisar,suluova,sulusaray,sumbas,sungurlu,sur,suruç,susurluk,susuz,suşehri,söke,söğüt,söğütlü,süleymanpaşa,süloğlu,sütçüler,sındırgı,talas,taraklı,tarsus,tatvan,tavas,tavşanlı,taşkent,taşköprü,taşlıçay,taşmış,taşova,tefenni,tekkeköy,tekman,tepebaşı,tercan,termal,terme,tillo,tire,tirebolu,tokat,tomarza,tonya,toprakkale,torbalı,toroslar,tortum,torul,tosya,tufanbeyli,tunceli,turgutlu,turhal,tut,tutak,tuzla,tuzluca,tuzlukçu,tuşpa,türkeli,türkoğlu,ula,ulaş,ulubey,uluborlu,uludere,ulukışla,ulus,urla,uzundere,uzunköprü,uğurludağ,vakfıkebir,van,varto,vezirköprü,viranşehir,vize,yahyal,yahşihan,yakakent,yakutiye,yalova,yalvaç,yalıhüyük,yapraklı,yatağan,yavuzeli,yayladağı,yayladere,yazıhan,yağlıdere,yenice,yenifakılı,yenimahalle,yenipazar,yeniçağa,yenişarbademli,yenişehir,yerköy,yeşilhisar,yeşilli,yeşilova,yeşilyurt,yomra,yozgat,yumurtalık,yunak,yunusemre,yusufeli,yüksekova,yüreğir,yıldırım,yıldızeli,yığılca,zara,zeytinburnu,zile,zonguldak,çal,çaldıran,çamardı,çamaş,çameli,çamlıdere,çamlıhemşin,çamoluk,çan,çanakkale,çanakçı,çandır,çankaya,çankırı,çardak,çarşamba,çarşıbaşı,çat,çatak,çatalca,çatalpınar,çatalzeytin,çavdarhisar,çavdır,çay,çaybaşı,çaycuma,çayeli,çaykara,çayıralan,çayırlı,çayırova,çağlayancerit,çekerek,çelebi,çelikhan,çeltik,çeltikçi,çemişgezek,çerkezköy,çerkeş,çermik,çeşme,çifteler,çiftlik,çiftlikköy,çilimli,çine,çivril,çiçekdağı,çiğli,çobanlar,çorlu,çubuk,çukurca,çukurova,çumra,çüngüş,çıldır,çınar,çınarcık,ödemiş,ömerli,özalp,özvatan,ümraniye,ünye,ürgüp,üsküdar,üzümlü,ibradı,idil,ihsangazi,ihsaniye,ikizce,ikizdere,iliç,ilkadım,imamoğlu,imranlı,incesu,incirliova,inebolu,inegöl,inhisar,inönü,ipsala,iscehisar,iskenderun,iskilip,islahiye,ispir,ivrindi,iyidere,izmit,iznik,şabanözü,şahinbey,şalpazarı,şaphane,şarkikaraağaç,şarköy,şarkışla,şavşat,şebinkarahisar,şefaatli,şehitkâmil,şehzadeler,şemdinli,şenkaya,şenpazar,şereflikoçhisar,şile,şiran,şişli,şuhut,şırnak';
  static final Set<String> _ilceSet = _ilceler.split(',').toSet();

  /// AD BENZERLİĞİ DOĞRULAMASI (genel kural, 3 aşama). Bir metin (haber başlığı, Vikipedi cümlesi, duyuru)
  /// yalnızca üç aşamanın üçünü de geçerse BU köyü anlatıyor sayılır:
  ///  1) Tam ad: köy adı tam kelime olarak geçer ("Gündoğdu", "Gündoğdu Köyü", "Gündoğdu'da"); başka bir kelimenin
  ///     parçası (Gündoğdular) ya da kişi soyadı ("Ahmet Gündoğdu": önünde büyük harfli ad, arkasında köy /
  ///     mahalle sözü yok) sayılmaz.
  ///  2) Bağ: metinde bu köyün İLÇESİ ya da İLİ de geçer (merkez ilçede il adı). [baglam] verilirse (sayfa başlığı,
  ///     duyurunun açılan metni) ilçe / il orada da aranabilir.
  ///  3) Çelişki yok: metinde başka bir İL geçmez; köy adının 3 kelime yakınında ya da "ilçesi" sözüyle başka bir
  ///     İLÇE adı geçmez ("Bucak Gündoğdu Köyü", "Kürtün ilçesine bağlı Gündoğdu").
  /// Şüphede metin alınmaz: yanlış köyün bilgisi göstermektense hiç göstermemek tercih edilir.
  static bool ayniKoy(String metin, String koyAd, String ilce, String il, {String baglam = '', bool bagSart = true}) {
    final k = ' ${_k(metin)} ';
    final ad = _k(adSade(koyAd));
    final ilceK = _k(adSade(ilce)), ilK = _k(adSade(il));
    const h = 'a-zçğıöşüâîû';
    // 1) tam ad
    final adRe = RegExp('(^|[^$h])${RegExp.escape(ad)}(?=\$|[^$h]|köy|mahalle)');
    if (!adRe.hasMatch(k)) return false;
    // soyadı ayıklama: "Ahmet Gündoğdu" gibi önünde büyük harfli bir ad olan ve arkasında köy / mahalle sözü
    // olmayan geçişler köy sayılmaz; en az bir geçiş köy olarak geçmeli.
    final ham = metin.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final adKelime0 = ad.split(' ');
    var koyGecisi = false;
    for (var i = 0; i < ham.length; i++) {
      final w = _k(ham[i].split(RegExp("['’`]")).first).replaceAll(RegExp('[^$h]'), '');
      if (w != adKelime0.first) continue;
      final son = i + adKelime0.length < ham.length ? _k(ham[i + adKelime0.length]) : '';
      final once = i > 0 ? ham[i - 1].replaceAll(RegExp(r'[^A-Za-zÇĞİÖŞÜÂÎÛçğıöşüâîû]'), '') : '';
      final onceK = _k(once);
      if (son.startsWith('köy') || son.startsWith('mahalle') || ham[i].contains(RegExp("['’`]")) ||
          once.isEmpty || !RegExp(r'^[A-ZÇĞİÖŞÜ]').hasMatch(once) || onceK == ilceK || onceK == ilK ||
          i == 0) {
        koyGecisi = true;
        break;
      }
    }
    if (!koyGecisi) return false;
    // 2) bağ
    bool ilceVar(String x) => (ilceK != 'merkez' && _kelime(x, ilceK)) || _kelime(x, ilK);
    if (bagSart && !ilceVar(k) && !ilceVar(' ${_k(baglam)} ')) return false;
    // 3) çelişki
    if (_baskaIl(k, il)) return false;
    final kelimeler = k.split(RegExp('[^$h]+')).where((w) => w.isNotEmpty).toList();
    final adKelime = ad.split(' ');
    final kendi = {ilceK, ilK, ...adKelime};
    for (var i = 0; i < kelimeler.length; i++) {
      final w = kelimeler[i];
      // ilçe adı ekli de olabilir: "bucak'ın", "kürtün'e" → kesme işaretinde ayrılmış gövde aranır
      if (!_ilceSet.contains(w) || kendi.contains(w)) continue;
      final sonraki = i + 1 < kelimeler.length ? kelimeler[i + 1] : '';
      if (sonraki.startsWith('ilçe')) return false;
      for (var j = math.max(0, i - 3); j <= math.min(kelimeler.length - 1, i + 3); j++) {
        if (kelimeler[j] == adKelime.first) return false;
      }
    }
    return true;
  }

  /// Sözcük bir il adı mı (Türkçe harf / büyük-küçük farkı gözetmeden).
  static bool ilMi(String w) => _iller.split(',').contains(_k(adSade(w)));

  /// Sözcük bir ilçe adı mı.
  static bool ilceMi(String w) => _ilceSet.contains(_k(adSade(w)));

  /// Deneme düzeni için: metinde bu ilden başka bir il geçiyor mu.
  static bool baskaIlVar(String metin, String ilAd) => _baskaIl(' ${_k(metin)} ', ilAd);

  /// Başlık başka bir ili anıyorsa (ör. "Bayburt Değirmencik Köyü") aynı adlı başka köyün haberidir.
  static bool _baskaIl(String b, String ilAd) {
    final il = _k(adSade(ilAd));
    for (final x in _iller.split(',')) {
      if (x == il) continue;
      if (RegExp('(^|[^a-zçğıöşüâîû])${RegExp.escape(x)}(\$|[^a-zçğıöşüâîû])').hasMatch(b)) return true;
    }
    return false;
  }

  /// Başlığın kelime gövdeleri (kesme işaretinden sonraki ek atılır: "Köyü'nde" → "köyü").
  static Set<(String, String)> _basGovdeleri(String baslik, String koyAd, Set<String> yer) {
    final s = <(String, String)>{};
    for (var p in baslik.split(RegExp(r'\s+'))) {
      p = p.split(RegExp("['’`]")).first;
      for (final w in p.split(RegExp(r'[^A-Za-zÇĞİÖŞÜÂÎÛçğıöşüâîû]+'))) {
        final k = trKucuk(w);
        if (k.length < 3) continue;
        final g = _govde(k);
        if (_genel.contains(g) || _genel.contains(k) || yer.contains(g) || g.startsWith(koyAd)) continue;
        // yer adları (il / ilçe) konu sayılmaz: "Bucak" köyle anılan bir konu değil, başka ilçenin adıdır
        if (_ilceSet.contains(k) || _iller.split(',').contains(k)) continue;
        s.add((g, k));
      }
    }
    return s;
  }

  /// Köyle kalıcı olarak anılan konular. Konu listesi yoktur: köy haberlerinde öne çıkan kelimeler bulunur.
  /// - aynı haberin farklı sitelerdeki kopyaları tek haber sayılır,
  /// - kelime en az 3 ayrı haberde, en az 2 yayında ve en az 2 ayrı yılda geçmelidir (tek olay değil),
  /// - ilçenin genel haberlerinde de sık geçen kelime köye özgü değildir (köyde en az 3 kat daha sık olmalı).
  static List<OzetKart> _haberKonulari(List<Map<String, dynamic>> haberler, List<String> ilceHaberleri,
      String adGoster, String koyAd, String ilceAd, String ilAd) {
    final yer = {_govde(koyAd), _govde(_k(ilceAd)), _govde(_k(ilAd))};
    final kume = <Map<String, dynamic>>[];
    for (final h in haberler) {
      final gs = _basGovdeleri(h['baslik'] as String, koyAd, yer);
      final st = {for (final x in gs) x.$1};
      if (st.isEmpty) continue;
      final t = h['tarih'] as DateTime?;
      Map<String, dynamic>? bul;
      for (final c in kume) {
        final cs = c['st'] as Set<String>;
        if (st.intersection(cs).length / st.union(cs).length >= 0.4) {
          bul = c;
          break;
        }
      }
      if (bul == null) {
        kume.add({'h': h, 'st': st, 'gs': {...gs}, 'k': {_k(h['kaynak'] as String)}, 'y': {if (t != null) t.year}});
      } else {
        (bul['gs'] as Set<(String, String)>).addAll(gs);
        (bul['k'] as Set<String>).add(_k(h['kaynak'] as String));
        if (t != null) (bul['y'] as Set<int>).add(t.year);
        final eski = (bul['h'] as Map)['tarih'] as DateTime?;
        if (t != null && (eski == null || t.isAfter(eski))) bul['h'] = h;
      }
    }
    final arka = <String, int>{};
    final ilceBas = ilceHaberleri.where((b) => !_k(b).contains(koyAd)).toList();
    for (final b in ilceBas) {
      for (final g in {for (final x in _basGovdeleri(b, koyAd, yer)) x.$1}) {
        arka[g] = (arka[g] ?? 0) + 1;
      }
    }
    final say = <String, Map<String, dynamic>>{};
    for (final c in kume) {
      final gs = c['gs'] as Set<(String, String)>;
      for (final g in {for (final x in gs) x.$1}) {
        final x = say.putIfAbsent(g, () => {'h': <Map>[], 'k': <String>{}, 'y': <int>{}, 'b': <String>{}});
        (x['h'] as List<Map>).add(c['h'] as Map);
        (x['k'] as Set<String>).addAll(c['k'] as Set<String>);
        (x['y'] as Set<int>).addAll(c['y'] as Set<int>);
        (x['b'] as Set<String>).addAll(gs.where((e) => e.$1 == g).map((e) => e.$2));
      }
    }
    final n = math.max(kume.length, 1), nb = math.max(ilceBas.length, 1);
    final konular = say.entries.where((e) {
      final h = (e.value['h'] as List).length;
      return h >= 3 &&
          (e.value['k'] as Set).length >= 2 &&
          (e.value['y'] as Set).length >= 2 &&
          h / n >= 3 * ((arka[e.key] ?? 0) + 1) / nb;
    }).toList()
      ..sort((a, b) => (b.value['h'] as List).length.compareTo((a.value['h'] as List).length));
    if (konular.isEmpty) return [];
    String tarih(DateTime t) => '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}.${t.year}';
    String buyukBas(String w) => w.isEmpty ? w : '${w[0] == 'i' ? 'İ' : w[0].toUpperCase()}${w.substring(1)}';
    final satirlar = <OzetSatir>[];
    for (final e in konular.take(6)) {
      final ad = ((e.value['b'] as Set<String>).toList()..sort((a, b) => a.length.compareTo(b.length))).first;
      final hs = (e.value['h'] as List<Map>).toList()
        ..sort((a, b) =>
            ((b['tarih'] as DateTime?) ?? DateTime(1900)).compareTo((a['tarih'] as DateTime?) ?? DateTime(1900)));
      final yillar = (e.value['y'] as Set<int>).toList()..sort();
      final son = hs.first;
      satirlar.add(OzetSatir(buyukBas(ad),
          alt: [
            '${hs.length} haberde',
            '${yillar.first}–${yillar.last}',
            '«${son['baslik']}»${son['tarih'] == null ? '' : ' ${tarih(son['tarih'] as DateTime)}'}',
          ].join(' · '),
          url: 'https://news.google.com/search?hl=tr&gl=TR&ceid=TR:tr&q=${Uri.encodeQueryComponent('"$adGoster" $ad')}'));
    }
    return [
      OzetKart('📰', const Color(0xFFFFC94D), 'HABERLERDE KÖY', 'Yıllardır köyle birlikte anılan konular',
          satirlar: satirlar)
    ];
  }

  static List<OzetKart> _kooperatifler(List<Map<String, dynamic>> haberler, String adGoster, String koyAd,
      OzetSatir Function(Map h, {String? grup}) satir) {
    final re =
        RegExp('${RegExp.escape(koyAd)}\\s+(köyü\\s+|mahallesi\\s+)?((?:[a-zçğıöşüâîû]+\\s+){0,5}?)kooperatif');
    String buyukBas(String w) => w.isEmpty ? w : '${w[0] == 'i' ? 'İ' : w[0].toUpperCase()}${w.substring(1)}';
    final adlar = <String, List<Map>>{};
    for (final h in haberler) {
      if (h['iki'] != true) continue; // kooperatif haberi de iki ayrı yayında çıkmış olmalı
      final m = re.firstMatch(_k(h['baslik'] as String));
      if (m == null) continue;
      final ara = '${m.group(1) ?? ''}${m.group(2) ?? ''}'.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
      final ad = [adGoster, ...ara.map(buyukBas), 'Kooperatifi'].join(' ');
      (adlar[ad] ??= []).add(h);
    }
    if (adlar.isEmpty) return [];
    return [
      OzetKart('🤝', const Color(0xFF7ED957), 'KOOPERATİF', adlar.keys.first, satirlar: [
        for (final e in adlar.entries)
          for (final h in e.value.take(2)) satir(h, grup: adlar.length > 1 ? e.key : null)
      ])
    ];
  }

  // ------------------------------------------------ köyün arazisi: uydu arazi örtüsü haritası (10 m, yıllık)
  // Alan: köyün haritadaki idari sınırı; yoksa köy merkezinin 2 km çevresi (başlıkta açıkça yazılır).
  static const _arazi10m = 'https://ic.imagery1.arcgis.com/arcgis/rest/services/Sentinel2_10m_LandCover/ImageServer';
  // (ekranda yazan ad, başlıkta kısa ad, renk); su / deniz hesaba girmez: oranlar karanın dağılımıdır
  static const _araziSinif = {
    5: ('Tarla', 'tarla', Color(0xFFE3B341)),
    2: ('Ağaçlık (orman, zeytinlik, meyve bahçesi)', 'ağaçlık', Color(0xFF1FA34A)),
    11: ('Çayır, mera, çalılık', 'çayır ve mera', Color(0xFF9DB35A)),
    7: ('Yerleşim ve yollar', 'yerleşim', Color(0xFFFF6B6B)),
    8: ('Kayalık, çıplak toprak', 'kayalık', Color(0xFFB08A6A)),
    4: ('Sulak alan, saz', 'sulak alan', Color(0xFF3DD6F5)),
    9: ('Kar, buz', 'kar', Color(0xFFE8F0FF)),
  };

  static Future<List<OzetKart>> _arazi(String koyAd, double lat, double lon) async {
    // 1) köyün idari sınırı
    List<List<List<double>>>? halkalar;
    try {
      final el = await Analiz.overpassSorgu("""
[out:json][timeout:30];
is_in(${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)})->.a;
rel(pivot.a)[boundary=administrative][admin_level~"^(8|9|10)\$"];
out geom;
""", sn: 35);
      for (final e in el) {
        if (e is! Map || e['type'] != 'relation') continue;
        final t = (e['tags'] as Map?) ?? const {};
        if (_k(adSade('${t['name'] ?? ''}')) != _k(koyAd)) continue;
        final parcalar = <List<List<double>>>[];
        for (final m in (e['members'] as List? ?? const [])) {
          if (m is! Map || m['type'] != 'way' || (m['role'] ?? 'outer') == 'inner') continue;
          final g = [
            for (final p in (m['geometry'] as List? ?? const []))
              if (p is Map) [(p['lon'] as num).toDouble(), (p['lat'] as num).toDouble()]
          ];
          if (g.length >= 2) parcalar.add(g);
        }
        final h = _halkala(parcalar);
        if (h.isNotEmpty) {
          halkalar = h;
          break;
        }
      }
    } catch (_) {}
    final sinirli = halkalar != null;
    if (halkalar == null) {
      final dLat = 2 / 111.32, dLon = 2 / (111.32 * math.cos(lat * math.pi / 180));
      halkalar = [
        [
          for (var i = 0; i <= 48; i++)
            [lon + dLon * math.cos(i * math.pi / 24), lat + dLat * math.sin(i * math.pi / 24)]
        ]
      ];
    }
    // çok noktalı sınırlar seyreltilir (istek boyu)
    halkalar = [
      for (final h in halkalar)
        if (h.length > 600) [for (var i = 0; i < h.length; i += (h.length / 600).ceil()) h[i], h.first] else h
    ];
    // 2) en güncel yıl
    int? yil;
    final q = await _getir('$_arazi10m/query?where=1%3D1&outFields=Year&returnGeometry=false'
        '&orderByFields=Year+DESC&resultRecordCount=1&f=json');
    if (q != null) {
      yil = ((jsonDecode(q)['features'] as List?)?.firstOrNull?['attributes']?['Year'] as num?)?.toInt();
    }
    // 3) piksel sayımı
    final r = await http.post(Uri.parse('$_arazi10m/computeHistograms'), headers: _ua, body: {
      'f': 'json',
      'geometry': jsonEncode({'rings': halkalar, 'spatialReference': {'wkid': 4326}}),
      'geometryType': 'esriGeometryPolygon',
      'pixelSize': jsonEncode({'x': 10, 'y': 10, 'spatialReference': {'wkid': 3857}}),
      if (yil != null) 'mosaicRule': jsonEncode({'where': 'Year=$yil'}),
    }).timeout(const Duration(seconds: 40)).catchError((Object _) => http.Response('', 599));
    var sayim = <int>[];
    if (r.statusCode == 200) {
      final h = (jsonDecode(utf8.decode(r.bodyBytes))['histograms'] as List?)?.firstOrNull;
      sayim = [for (final v in (h?['counts'] as List? ?? const [])) (v as num).toInt()];
    }
    // yedek: Esri yanıt vermezse aynı veri Microsoft Planetary Computer'dan (aynı sınıf numaraları)
    if (sayim.length < 12) {
      try {
        final pc = await Bolge.ortuPcHalka(halkalar);
        final o = pc?['oran'] as Map?;
        if (o != null) {
          sayim = List.filled(12, 0);
          for (final e in o.entries) {
            final k = int.parse('${e.key}');
            if (k < 12) sayim[k] = ((e.value as num) * 1000000).round();
          }
          yil = pc!['yil'] as int?;
        }
      } catch (_) {}
    }
    if (sayim.length < 12) return [];
    final toplam = [for (final k in _araziSinif.keys) sayim[k]].fold<int>(0, (a, b) => a + b);
    if (toplam < 100) return [];
    final siniflar = _araziSinif.entries.where((e) => sayim[e.key] > 0).toList()
      ..sort((a, b) => sayim[b.key].compareTo(sayim[a.key]));
    final buyukler = siniflar.where((e) => sayim[e.key] * 100 / toplam >= 1).toList();
    final kalan = siniflar.where((e) => sayim[e.key] * 100 / toplam < 1).fold<int>(0, (a, e) => a + sayim[e.key]);
    String yuzde(int adet) {
      final y = adet * 100 / toplam;
      return y < 1 ? '%${y.toStringAsFixed(1).replaceAll('.', ',')}' : '%${y.round()}';
    }
    final ilk = buyukler.first;
    final ilkOran = sayim[ilk.key] / toplam;
    return [
      OzetKart('🗺️', const Color(0xFFE3B341),
          'KÖYÜN ARAZİSİ${sinirli ? '' : ' · 2 KM ÇEVRE'}${yil == null ? '' : ' · $yil'}',
          ilkOran >= 0.5 ? 'Arazinin çoğu ${ilk.value.$2}' : 'En geniş alan: ${ilk.value.$2}',
          url: 'https://livingatlas.arcgis.com/landcoverexplorer/#mapCenter=${lon.toStringAsFixed(5)}%2C'
              '${lat.toStringAsFixed(5)}%2C14&mode=step${yil == null ? '' : '&year=$yil'}',
          serit: true,
          cubuklar: [
            for (final e in buyukler) (e.value.$1, sayim[e.key] / toplam, yuzde(sayim[e.key]), e.value.$3),
            if (kalan / toplam >= 0.005) ('Diğer', kalan / toplam, yuzde(kalan), const Color(0xFF6F78A8)),
          ])
    ];
  }

  /// Sınır parçalarını uç uca ekleyip kapalı halkalar kurar.
  static List<List<List<double>>> _halkala(List<List<List<double>>> parcalar) {
    bool ayni(List<double> a, List<double> b) => (a[0] - b[0]).abs() < 1e-7 && (a[1] - b[1]).abs() < 1e-7;
    final kalan = [...parcalar];
    final sonuc = <List<List<double>>>[];
    while (kalan.isNotEmpty) {
      final h = [...kalan.removeAt(0)];
      var degisti = true;
      while (!ayni(h.first, h.last) && degisti) {
        degisti = false;
        for (var i = 0; i < kalan.length; i++) {
          final p = kalan[i];
          if (ayni(h.last, p.first)) {
            h.addAll(p.skip(1));
          } else if (ayni(h.last, p.last)) {
            h.addAll(p.reversed.skip(1));
          } else {
            continue;
          }
          kalan.removeAt(i);
          degisti = true;
          break;
        }
      }
      if (ayni(h.first, h.last) && h.length >= 4) sonuc.add(h);
    }
    return sonuc;
  }

  // ------------------------------------------------ köyde ne var: köy merkezine 1,5 km içinde (OpenStreetMap)
  static Future<List<OzetKart>> _koydeNeVar(double lat, double lon) async {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    // Önce köyün KENDİ idari sınırı içinde sayılır (yanındaki şehir, otoyol kenarı köye yazılmasın;
    // ör. Başköy'ün 1,5 km çevresi D650 kenarındaki lokantaları da kapsıyordu). Sınır kaydı yoksa 1 km çevresi.
    String filtre(String alan) => '''
  nwr[amenity~"^(school|kindergarten|place_of_worship|clinic|doctors|pharmacy|cafe|restaurant|post_office|townhall|bank|atm|fuel)\$"]($alan);
  nwr[healthcare]($alan);
  nwr[shop~"^(supermarket|convenience|general|bakery|butcher|greengrocer)\$"]($alan);
  nwr[natural=beach]($alan);
  nwr[man_made=pier]($alan);
  nwr[leisure~"^(park|playground|pitch|sports_centre)\$"]($alan);''';
    var sinirli = true;
    List el = const [];
    try {
      el = await Analiz.overpassSorgu('''
[out:json][timeout:30];
is_in($a)->.y;
area.y[boundary=administrative][admin_level~"^(8|9|10)\$"]->.k;
(
${filtre('area.k')}
);
out tags center qt;
''', sn: 35);
    } catch (_) {}
    if (el.isEmpty) {
      sinirli = false;
      el = await Analiz.overpassSorgu('''
[out:json][timeout:30];
(
${filtre('around:1000,$a')}
);
out tags center qt;
''', sn: 35).catchError((Object _) => Analiz.photonYakin(const ['okul', 'cami', 'sağlık ocağı', 'eczane', 'kahvehane', 'kahve', 'market', 'bakkal', 'fırın', 'kasap', 'ptt', 'muhtarlık', 'plaj', 'iskele', 'park', 'lokanta', 'akaryakıt'], lat, lon, 1.0));
    }
    String? tur(Map t) {
      final am = t['amenity'];
      if (am == 'school') return 'Okul';
      if (am == 'kindergarten') return 'Anaokulu';
      if (am == 'place_of_worship') {
        final r = t['religion'];
        return r == 'christian' ? 'Kilise' : r == 'jewish' ? 'Sinagog' : 'Cami';
      }
      // eczane (amenity=pharmacy ya da healthcare=pharmacy) sağlık ocağı sayılmaz
      if (am == 'pharmacy' || t['healthcare'] == 'pharmacy' || '${t['shop'] ?? ''}' == 'chemist') return 'Eczane';
      if (am == 'clinic' || am == 'doctors' || t['healthcare'] != null) return 'Sağlık evi / ocağı';
      if (am == 'cafe') return 'Kahvehane';
      if (am == 'restaurant') return 'Lokanta';
      if (am == 'post_office') return 'PTT';
      if (am == 'townhall') return 'Muhtarlık';
      if (am == 'bank' || am == 'atm') return 'Banka / ATM';
      if (am == 'fuel') return 'Akaryakıt';
      final sh = t['shop'];
      if (sh == 'bakery') return 'Fırın';
      if (sh == 'butcher') return 'Kasap';
      if (sh != null) return 'Market / bakkal';
      if (t['natural'] == 'beach') return 'Plaj';
      if (t['man_made'] == 'pier') return 'İskele';
      final le = t['leisure'];
      if (le == 'playground') return 'Çocuk parkı';
      if (le == 'park') return 'Park';
      if (le == 'pitch' || le == 'sports_centre') return 'Spor sahası';
      return null;
    }

    final enYakin = <String, (double, int, String)>{}; // tür → (km, adet, url)
    final adlar = <String, List<String>>{}; // tür → kayıtlı adlar (doğrulanabilsin diye yazılır)
    for (final e in el) {
      if (e is! Map) continue;
      final t = e['tags'] is Map ? Map<String, dynamic>.from(e['tags']) : <String, dynamic>{};
      final c = e['center'] is Map ? e['center'] as Map : e;
      final la = (c['lat'] as num?)?.toDouble(), lo = (c['lon'] as num?)?.toDouble();
      final g = tur(t);
      if (g == null || la == null || lo == null) continue;
      final km = Analiz.kmArasi(lat, lon, la, lo);
      final ad = '${t['name:tr'] ?? t['name'] ?? ''}'.trim();
      if (ad.isNotEmpty && !(adlar[g] ??= []).contains(ad)) adlar[g]!.add(ad);
      final o = enYakin[g];
      final url = 'https://www.openstreetmap.org/${e['type']}/${e['id']}';
      enYakin[g] = o == null ? (km, 1, url) : (km < o.$1 ? km : o.$1, o.$2 + 1, km < o.$1 ? url : o.$3);
    }
    if (enYakin.isEmpty) return [];
    final l = enYakin.entries.toList()..sort((p, q) => p.value.$1.compareTo(q.value.$1));
    String kmYaz(double k) => k < 1 ? '${(k * 1000).round()} metre' : '${k.toStringAsFixed(1).replaceAll('.', ',')} km';
    return [
      OzetKart('🏘️', const Color(0xFF2EE6A6), sinirli ? 'KÖYDE NE VAR · KÖY SINIRI İÇİNDE' : 'KÖYDE NE VAR · 1 KM',
          l.map((e) => e.key).take(4).join(', '),
          satirlar: [
            for (final e in l)
              OzetSatir(e.key,
                  alt: '${e.value.$2 > 1 ? '${e.value.$2} tane · ' : ''}köy merkezine ${kmYaz(e.value.$1)}'
                      '${(adlar[e.key] ?? const []).isEmpty ? '' : ' · ${adlar[e.key]!.join(', ')}'}',
                  url: e.value.$3)
          ])
    ];
  }

  /// Büyük tesisler (10 km): santraller (türü ve gücüyle), adı kayıtlı sanayi alanları, maden / taş ocakları,
  /// boru hattı tesisleri, limanlar. Kaynak: OpenStreetMap.
  static Future<List<OzetKart>> _buyukTesisler(double lat, double lon) async {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    // HIZ (kullanıcı: "dakikalardır bekliyorum", her parselde 9/10 kaynakta takılıyordu): iki sorgu AYNI ANDA ve her
    // biri en çok 60 sn beklenir. Ad aramalı sorgu çok ağırdı, harita sunucularının tur tekrarlarıyla her seferinde
    // 3 dakikalık sınıra dayanıyordu. Gelmeyen sorgu boş sayılır, kart gelen kayıtlarla kurulur.
    final Future<List> adlaF = Analiz.overpassSorgu('''
[out:json][timeout:40];
nwr[name~"${Analiz.adDesenSunucu()}",i][!highway][!"addr:street"][!place][!waterway][!boundary][!natural](around:10000,$a);
out tags center qt;
''', sn: 45).timeout(const Duration(seconds: 60)).catchError((Object _) => <dynamic>[]);
    final el = await Analiz.overpassSorgu('''
[out:json][timeout:45];
(
  nwr[power=plant](around:10000,$a);
  nwr[landuse=industrial][name](around:10000,$a);
  nwr[industrial][name](around:10000,$a);
  nwr[landuse=quarry][name](around:10000,$a);
  nwr[pipeline=substation][name](around:10000,$a);
  nwr[landuse=port][name](around:10000,$a);
  nwr[harbour][name](around:10000,$a);
  nwr[man_made~"^(mineshaft|adit|works)\$"][name](around:10000,$a);
);
out tags center qt;
''', sn: 50).timeout(const Duration(seconds: 60)).catchError((Object _) async {
      // YEDEK (kullanıcı: "kaynaktan çekemiyorsa yedek kaynaktan çeksin"): harita sunucuları yanıt vermezse iki ayrı
      // kaynak AYNI ANDA sorulur: Photon adres araması (adı tesis olanlar) + Overture yerleri (santral, maden / taş
      // ocağı, fabrika, çöp sahası türünde kayıtlılar). İkisinden gelenler birleşir.
      final sonuc = await Future.wait<List>([
        Analiz.photonYakin(Analiz.photonHizmetTesis, lat, lon, 10)
            .then<List>((l) => [
                  for (final e in l)
                    if (Analiz.adlaSinifla('${(e['tags'] as Map?)?['name'] ?? ''}')?.$1 == 'tesis') e
                ])
            .timeout(const Duration(seconds: 40))
            .catchError((Object _) => <dynamic>[]),
        OvertureYer.hizmetler(lat, lon, km: 10)
            .then<List>((l) => [
                  for (final e in l)
                    if (((e['tags'] as Map?) ?? const {}).entries.any((t) =>
                        (t.key == 'power' && t.value == 'plant') ||
                        (t.key == 'landuse' && (t.value == 'quarry' || t.value == 'landfill')) ||
                        (t.key == 'man_made' && t.value == 'works') ||
                        t.key == 'industrial'))
                      e
                ])
            .timeout(const Duration(seconds: 40))
            .catchError((Object _) => <dynamic>[]),
      ]);
      return [...sonuc[0], ...sonuc[1]];
    });
    // adından: etiketi eksik ya da farklı yazılmış tesisler (santral, ocak, fabrika, çiftlik, çöp sahası...)
    final List adla = await adlaF;
    el.addAll(adla.where((e) => e is Map && Analiz.adlaSinifla('${(e['tags'] as Map?)?['name'] ?? ''}')?.$1 == 'tesis'));
    String tur(Map t) {
      if (t['power'] == 'plant') {
        final k = '${t['plant:source'] ?? t['generator:source'] ?? ''}';
        final ad = _k('${t['name'] ?? ''}');
        final ana = k == 'coal' || k == 'lignite' || ad.contains('termik')
            ? 'Termik santral${k == 'coal' ? ' (kömür)' : k == 'lignite' ? ' (linyit)' : ''}'
            : k == 'gas' || ad.contains('doğalgaz')
                ? 'Doğalgaz santrali'
                : k == 'wind' || RegExp(r'(^|\s)res($|\s)').hasMatch(ad)
                    ? 'Rüzgar santrali (RES)'
                    : k == 'solar' || RegExp(r'(^|\s)ges($|\s)').hasMatch(ad)
                        ? 'Güneş santrali (GES)'
                        : k == 'hydro'
                            ? 'Hidroelektrik santrali (HES)'
                            : k == 'geothermal'
                                ? 'Jeotermal santral'
                                : const {'biogas', 'biomass', 'waste'}.contains(k)
                                    ? 'Biyogaz / biyokütle santrali'
                                    : 'Enerji santrali';
        final guc = '${t['plant:output:electricity'] ?? ''}'.trim();
        return guc.isEmpty ? ana : '$ana · $guc';
      }
      if (t['pipeline'] == 'substation' || _k('${t['name'] ?? ''}').contains('boru hatt')) return 'Boru hattı tesisi';
      if (t['landuse'] == 'quarry') return 'Maden / taş ocağı';
      if (t['landuse'] == 'port' || t['harbour'] != null || t['industrial'] == 'port') return 'Liman';
      final adTur = Analiz.adlaSinifla('${t['name'] ?? ''}');
      if (adTur != null && adTur.$1 == 'tesis') return adTur.$2;
      return 'Sanayi tesisi';
    }

    final l = <(double, String, String, String, bool)>[]; // km, ad, tür, url, santral mi
    for (final e in el) {
      if (e is! Map) continue;
      final t = e['tags'] is Map ? Map<String, dynamic>.from(e['tags']) : <String, dynamic>{};
      final c = e['center'] is Map ? e['center'] as Map : e;
      final la = (c['lat'] as num?)?.toDouble(), lo = (c['lon'] as num?)?.toDouble();
      if (la == null || lo == null) continue;
      final ad = '${t['name:tr'] ?? t['name'] ?? ''}'.trim();
      final santral = t['power'] == 'plant';
      if (ad.isEmpty && !santral) continue;
      l.add((Analiz.kmArasi(lat, lon, la, lo), ad, tur(t), 'https://www.openstreetmap.org/${e['type']}/${e['id']}', santral));
    }
    // aynı ad bir kez; santral kaydı sanayi kaydına üstün
    l.sort((x, y) => x.$5 == y.$5 ? x.$1.compareTo(y.$1) : (x.$5 ? -1 : 1));
    final gorulen = <String>{};
    final secilen = <(double, String, String, String, bool)>[];
    for (final x in l) {
      final anahtar = x.$2.isEmpty ? '${x.$3}${x.$1.toStringAsFixed(1)}' : _k(x.$2);
      if (!gorulen.add(anahtar)) continue;
      secilen.add(x);
    }
    if (secilen.isEmpty) return [];
    secilen.sort((x, y) => x.$1.compareTo(y.$1));
    String kmYaz(double k) => k < 1 ? '${(k * 1000).round()} metre' : '${k.toStringAsFixed(1).replaceAll('.', ',')} km';
    return [
      OzetKart('🏭', const Color(0xFFFF8A3D), 'BÜYÜK TESİSLER · 10 KM', 'Santraller ve sanayi',
          satirlar: [
            for (final x in secilen.take(10))
              OzetSatir(x.$2.isEmpty ? x.$3.split(' · ').first : x.$2, alt: '${x.$3} · ${kmYaz(x.$1)}', url: x.$4)
          ])
    ];
  }

  static Future<List<OzetKart>> _cevre(double lat, double lon) async {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    final el = await Analiz.overpassSorgu('''
[out:json][timeout:45];
(
  nwr[historic~"^(archaeological_site|castle|ruins|monument|fort|tomb|church|monastery|mosque|aqueduct|bridge)\$"][name](around:10000,$a);
  nwr[tourism~"^(attraction|museum|viewpoint)\$"][name](around:10000,$a);
  nwr[natural~"^(waterfall|cave_entrance|beach|spring|wetland|peak|gorge|bay|hot_spring)\$"][name](around:10000,$a);
  nwr[boundary~"^(national_park|protected_area)\$"][name](around:10000,$a);
  nwr[leisure=nature_reserve][name](around:10000,$a);
  nwr[tourism~"^(hotel|guest_house|hostel|camp_site|apartment|chalet|motel)\$"](around:10000,$a);
  nwr[amenity=ferry_terminal](around:10000,$a);
  nwr[leisure=marina](around:10000,$a);
);
out tags center qt;
''', sn: 50);
    final yerler = <String, (double, String, String?, String)>{}; // ad → (km, tür, url, grup)
    final konak = <String, int>{};
    String? iskele;
    double? iskeleKm;
    var marina = 0;
    for (final e in el) {
      if (e is! Map) continue;
      final t = e['tags'] is Map ? Map<String, dynamic>.from(e['tags']) : <String, dynamic>{};
      final c = e['center'] is Map ? e['center'] as Map : e;
      final la = (c['lat'] as num?)?.toDouble(), lo = (c['lon'] as num?)?.toDouble();
      if (la == null || lo == null) continue;
      final km = Analiz.kmArasi(lat, lon, la, lo);
      final ad = '${t['name:tr'] ?? t['name'] ?? ''}'.trim();
      final meshur = t['wikidata'] != null || t['wikipedia'] != null;
      String? url;
      final w = '${t['wikipedia'] ?? ''}';
      if (w.startsWith('tr:')) {
        url = 'https://tr.wikipedia.org/wiki/${Uri.encodeComponent(w.substring(3).replaceAll(' ', '_'))}';
      } else if (t['wikidata'] != null) {
        url = 'https://www.wikidata.org/wiki/${t['wikidata']}';
      } else {
        url = 'https://www.openstreetmap.org/${e['type']}/${e['id']}';
      }
      const konakTur = {
        'hotel': 'otel', 'motel': 'otel', 'guest_house': 'pansiyon', 'hostel': 'pansiyon',
        'apartment': 'apart', 'chalet': 'apart', 'camp_site': 'kamp yeri'
      };
      if (konakTur.containsKey(t['tourism'])) {
        konak[konakTur[t['tourism']]!] = (konak[konakTur[t['tourism']]!] ?? 0) + 1;
        continue;
      }
      if (t['amenity'] == 'ferry_terminal') {
        if (iskeleKm == null || km < iskeleKm) {
          iskeleKm = km;
          iskele = ad.isEmpty ? 'Feribot iskelesi' : ad;
        }
        continue;
      }
      if (t['leisure'] == 'marina') {
        marina++;
        continue;
      }
      if (ad.isEmpty) continue;
      // haritacının "emin değilim" notu taşıyan ad ("Lower Gymnasium (?)") teyitli değildir: alınmaz
      if (ad.contains('?')) continue;
      final dogal = t['natural'] != null || t['boundary'] != null || t['leisure'] == 'nature_reserve';
      // doğal yer diye kayıtlı ama adı bir yapıyı söylüyorsa (mağara kaydında "Gymnasium") kayıt çelişkili: alınmaz
      if (dogal &&
          RegExp(r'gymnasium|gimnazyum|temple|tapınak|theat|tiyatro|church|kilise|agora|stadium|stadyum|bath|hamam|'
                  r'bouleuterion|odeon|stoa|basilica|bazilika')
              .hasMatch(_k(ad))) {
        continue;
      }
      // "meşhur" ölçüsü: kendi Vikipedi / Wikidata kaydı olan yer. Doğada da tepe ve pınar ancak kaydı varsa.
      if (!dogal && !meshur) continue;
      if (dogal && const {'peak', 'spring', 'bay', 'ridge', 'hill'}.contains(t['natural'])) continue;
      const turAdi = {
        'archaeological_site': 'Ören yeri', 'castle': 'Kale', 'ruins': 'Kalıntı', 'monument': 'Anıt',
        'fort': 'Kale', 'tomb': 'Türbe / mezar', 'church': 'Kilise', 'monastery': 'Manastır',
        'mosque': 'Cami', 'aqueduct': 'Su kemeri', 'bridge': 'Tarihi köprü', 'museum': 'Müze',
        'attraction': 'Gezilecek yer', 'viewpoint': 'Seyir noktası', 'waterfall': 'Şelale',
        'cave_entrance': 'Mağara', 'beach': 'Plaj', 'spring': 'Pınar', 'wetland': 'Sulak alan', 'peak': 'Tepe',
        'gorge': 'Kanyon', 'bay': 'Koy', 'hot_spring': 'Kaplıca', 'national_park': 'Milli park',
        'protected_area': 'Koruma alanı', 'nature_reserve': 'Tabiat koruma alanı',
      };
      final tur = turAdi[t['historic'] ?? t['tourism'] ?? t['natural'] ?? t['boundary'] ?? t['leisure']] ?? 'Yer';
      final onceki = yerler[ad];
      if (onceki == null || onceki.$1 > km) yerler[ad] = (km, tur, url, dogal ? 'doga' : 'yer');
    }
    String kmYaz(double k) => k < 1 ? '${(k * 1000).round()} metre' : '${k.toStringAsFixed(1).replaceAll('.', ',')} km';
    List<OzetSatir> sec(String grup) {
      var l = yerler.entries.where((x) => x.value.$4 == grup).toList()
        ..sort((p, q) => p.value.$1.compareTo(q.value.$1));
      if (grup == 'yer') {
        // "Roman Baths (Parion)", "Parion, Theatre" gibi parçalar "Parion" satırında toplanır
        final parcalar = <String, List<String>>{};
        final ana = <MapEntry<String, (double, String, String?, String)>>[];
        final kisa = [...l]..sort((p, q) => p.key.length.compareTo(q.key.length));
        for (final x in kisa) {
          final ust = ana.where((a) => a.key.length >= 4 && _k(x.key).contains(_k(a.key))).firstOrNull;
          if (ust == null) {
            ana.add(x);
          } else {
            final parca = x.key
                .replaceAll(RegExp(RegExp.escape(ust.key), caseSensitive: false), '')
                .replaceAll(RegExp(r'[(),\-–]'), ' ')
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
            if (parca.isNotEmpty) (parcalar[ust.key] ??= []).add(parca);
          }
        }
        ana.sort((p, q) => p.value.$1.compareTo(q.value.$1));
        return <OzetSatir>[
          for (final x in ana.take(6))
            OzetSatir(x.key,
                alt: [
                  x.value.$2,
                  kmYaz(x.value.$1),
                  if (parcalar[x.key] != null) parcalar[x.key]!.join(', '),
                ].join(' · '),
                url: x.value.$3)
        ];
      }
      return <OzetSatir>[
        for (final x in l.take(6))
          OzetSatir(x.key,
              // geniş alanlarda (milli park, koruma alanı) orta nokta uzak kalabilir: alan 10 km içine giriyor
              alt: '${x.value.$2} · ${x.value.$1 > 10 ? 'alanı 10 km içine giriyor' : kmYaz(x.value.$1)}',
              url: x.value.$3)
      ];
    }

    final kartlar = <OzetKart>[];
    final yer = sec('yer'), doga = sec('doga');
    if (yer.isNotEmpty) {
      kartlar.add(OzetKart('🏛️', const Color(0xFFFFB84D), 'MEŞHUR YER · 10 KM', 'Vikipedi kaydı olan yerler',
          satirlar: yer, kaynak: 'OpenStreetMap · Vikipedi'));
    }
    if (doga.isNotEmpty) {
      kartlar.add(OzetKart('🌲', const Color(0xFF2EE6A6), 'ÇEVREDEKİ DOĞA · 10 KM', 'Kayıtlı doğal yerler',
          satirlar: doga, kaynak: 'OpenStreetMap'));
    }
    // Birkaç pansiyon / apart bir yeri turizm bölgesi yapmaz: konaklama yerleri ancak 10 km içinde
    // en az 10 tane kayıtlıysa yazılır. Feribot iskelesi ve marina ayrıca gösterilir.
    final toplamKonak = konak.values.fold<int>(0, (a, b) => a + b);
    final konakYaz = toplamKonak >= 10;
    if (konakYaz || iskele != null || marina > 0) {
      final parca = [
        if (konakYaz) for (final e in konak.entries) '${e.value} ${e.key}',
        if (marina > 0) '$marina marina',
      ];
      kartlar.add(OzetKart('🏖️', const Color(0xFF5BC0FF), 'TURİZM · 10 KM',
          iskele != null ? '$iskele · ${kmYaz(iskeleKm!)}' : (konakYaz ? '$toplamKonak konaklama yeri' : 'Marina'),
          aciklama: parca.isEmpty ? null : '10 km içinde haritada kayıtlı: ${parca.join(', ')}',
          kaynak: 'OpenStreetMap'));
    }
    return kartlar;
  }


  /// Türkçe ilgi eki (ses uyumuyla): Yenidoğan → ın, Gündoğdu → nun, Söke → nin.
  static String _ilgiEki(String ad) {
    final k = _k(ad);
    final unlu = RegExp('[aeıioöuü]').allMatches(k).map((m) => m.group(0)!).lastOrNull ?? 'a';
    final ek = const {'a': 'ın', 'ı': 'ın', 'e': 'in', 'i': 'in', 'o': 'un', 'u': 'un', 'ö': 'ün', 'ü': 'ün'}[unlu]!;
    return RegExp('[aeıioöuü]\$').hasMatch(k) ? 'n$ek' : ek;
  }

  // ------------------------------------------------ iklim: son 10 yılın günlük ölçümleri (Open-Meteo, ERA5)
  static Future<List<OzetKart>> _iklimKarti(String koy, double lat, double lon) async {
    final ik = await Analiz.iklim(lat, lon);
    if (ik == null) return [];
    final ad = koy.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();
    final iyelik = ad.endsWith('Köyü')
        ? "$ad'nün iklimi"
        : ad.endsWith('Mahallesi')
            ? "$ad'nin iklimi"
            // tapuda tür yazmıyorsa "Köyü" eklenmez (büyükşehirde mahalledir): "Yenidoğan'ın iklimi"
            : "$ad'${_ilgiEki(ad)} iklimi";
    return [
      OzetKart('🌦️', const Color(0xFF5AB8FF), 'İKLİM · SON 10 YIL', iyelik,
          kaynak: 'Open-Meteo (ERA5) · ${ik['yillar'] ?? ''}',
          url: 'https://open-meteo.com/en/docs/historical-weather-api',
          iklim: ik)
    ];
  }

  /// Türkiye'nin uzun yıllar yıllık yağış ortalaması (mm = m²'ye litre).
  static const turkiyeYagis = 573;

  /// Yağış, Türkiye ortalamasına göre sabit eşiklerle (kullanıcı: "Türkiye standartlarına göre kurak mı, bol yağışlı mı").
  static String yagisHukmu(num yag) => yag < 350
      ? 'Kurak'
      : yag < 480
          ? 'Az yağışlı'
          : yag < 680
              ? 'Orta (Türkiye ortalaması kadar)'
              : yag < 1000
                  ? 'Bol yağışlı'
                  : 'Çok bol yağışlı';

  /// Yaz gündüzlerinin ortalamasına (Haziran–Ağustos günlük en yüksek) göre sabit eşikler.
  static String yazHukmu(num g) => g >= 35 ? 'çok sıcak' : g >= 31 ? 'sıcak' : g >= 27 ? 'ılık' : 'serin';

  /// Kış gecelerinin ortalamasına (Aralık–Şubat günlük en düşük) göre sabit eşikler.
  static String kisHukmu(num g) => g <= -6 ? 'çok soğuk' : g <= -2 ? 'soğuk' : g <= 2 ? 'serin' : 'ılık';

  /// İklim değerlendirmesi: sabit eşiklerle, her hükmün rakamı kutularda yanında yazılır.
  /// Döner: [(metin, renk kodu)] — 0 düz, 1 kış/kar, 2 yaz, 3 yağış.
  /// Kış ve yaz hükmü mevsimin ORTALAMA sıcaklığından (kış Aralık–Şubat, yaz Haziran–Ağustos);
  /// eski kayıtlarda ortalama yoksa kış gecesi / yaz gündüzü değerlerinden.
  static List<(String, int)> iklimCumlesi(Map ik) {
    final ko = (ik['kisOrt'] as num?)?.toDouble(), yo = (ik['yazOrt'] as num?)?.toDouble();
    final kg = (ik['kisGece'] as num?)?.toDouble();
    final kar = (ik['karGun'] as num?)?.toDouble();
    final yg = (ik['yazGunduz'] as num?)?.toDouble();
    final yag = (ik['yagis'] as num?)?.toDouble();
    final l = <(String, int)>[];
    // HİSSEDİLEN değerlerle (15 Aralık 2026, kullanıcı: "25 derece yaz için sıcak sayılmaz"): kış hükmü kış
    // GECELERİNİN, yaz hükmü yaz GÜNDÜZLERİNİN ortalamasından. Gün ortalaması (gece + gündüz) yanıltıcıydı.
    final kgO = (ik['kisGeceOrt'] as num?)?.toDouble() ?? kg;
    final kis = kgO != null
        ? kisHukmu(kgO)
        : ko == null
            ? null
            : (ko <= -4 ? 'çok soğuk' : ko <= 1 ? 'soğuk' : ko <= 6 ? 'serin' : 'ılık');
    if (kis != null) {
      l.add(('Kışı ', 0));
      l.add((kis, 1));
      if (kar != null) {
        l.add((', ', 0));
        l.add((
          kar >= 30
              ? 'bol kar yağar'
              : kar >= 10
                  ? 'kar yağar'
                  : kar >= 2
                      ? 'ara sıra kar görür'
                      : kar >= 0.5
                          ? 'nadiren kar görür'
                          : 'kar görmez',
          1
        ));
      }
      l.add(('. ', 0));
    }
    final ygO = (ik['yazGunduzOrt'] as num?)?.toDouble() ?? yg;
    final yaz = ygO != null
        ? yazHukmu(ygO)
        : yo == null
            ? null
            : (yo >= 28 ? 'çok sıcak' : yo >= 24 ? 'sıcak' : yo >= 20 ? 'ılık' : 'serin');
    if (yaz != null) {
      l.add(('Yazı ', 0));
      l.add((yaz, 2));
      l.add(('. ', 0));
    }
    if (yag != null) {
      l.add((yagisHukmu(yag), 3));
      l.add(('.', 0));
    }
    return l;
  }

  // ------------------------------------------------ su: en yakın adlı barajın son doluluk oranı (tek satır)
  // Uygulama kendisi "sulu / kurak" hükmü vermez (kural 1); yalnızca habere geçmiş son doluluk oranını
  // kaynağı ve tarihiyle yazar. Baraj adı parsel analizinden (OpenStreetMap) gelir.
  static Future<List<OzetKart>> _barajDoluluk(List<Map> barajlar) async {
    for (final bj in barajlar.take(2)) {
      final ad = '${bj['ad'] ?? ''}'.trim();
      if (ad.isEmpty) continue;
      const tur = {'barajı', 'baraj', 'göleti', 'gölet', 'gölü', 'regülatörü'};
      final cekirdek = _k(ad)
          .split(RegExp(r'[\s\-–/]+'))
          .where((w) => w.length >= 3 && !tur.contains(w))
          .toList();
      if (cekirdek.isEmpty) continue;
      final x = await _haberAra('${cekirdek.join(' ')} baraj doluluk');
      if (x == null) continue;
      final simdi = DateTime.now();
      (DateTime, String, String, String, String)? enYeni;
      for (final m in RegExp(r'<item>([\s\S]*?)</item>').allMatches(x)) {
        final it = m.group(1)!;
        String al(String e) => _duz(RegExp('<$e[^>]*>([\\s\\S]*?)</$e>').firstMatch(it)?.group(1) ?? '');
        var baslik = al('title');
        final kaynak = al('source');
        if (kaynak.isNotEmpty && baslik.endsWith(' - $kaynak')) baslik = baslik.substring(0, baslik.length - kaynak.length - 3);
        final b = _k(baslik);
        if (!b.contains('doluluk') || !cekirdek.every((w) => _kelime(b, w))) continue;
        final yz = RegExp(r'(?:yüzde|%)\s*(\d{1,3}(?:[.,]\d{1,2})?)').firstMatch(b);
        if (yz == null) continue;
        DateTime? t;
        try {
          t = HttpDate.parse(al('pubDate'));
        } catch (_) {}
        if (t == null || simdi.difference(t).inDays > 365) continue;
        if (enYeni == null || t.isAfter(enYeni.$1)) enYeni = (t, yz.group(1)!.replaceAll('.', ','), kaynak, al('link'), baslik);
      }
      if (enYeni == null) continue;
      final t = enYeni.$1;
      final km = (bj['km'] as num?)?.toDouble();
      return [
        OzetKart('💧', const Color(0xFF3D8BFF), 'SU DURUMU',
            '$ad doluluğu %${enYeni.$2}',
            aciklama: [
              if (km != null) 'Parsele en yakın adlı baraj · ${km < 1 ? '${(km * 1000).round()} metre' : '${km.toStringAsFixed(1).replaceAll('.', ',')} km'}',
              '«${enYeni.$5}» · ${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}.${t.year}',
            ].join('\n'),
            kaynak: '${enYeni.$3.isEmpty ? 'Haber' : enYeni.$3} · '
                '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}.${t.year} · Haber',
            url: enYeni.$4)
      ];
    }
    return [];
  }

  // ------------------------------------------------ haberler: yatırım, festival, afet, su
  // yatırım: sektör / tür listesi yok; her türlü yatırımı anlatan genel sözcükler
  static final _yatirimIsaret = RegExp(r'yatırım|proje|temel(i)? at|temeli atıl|temel atma|ihale|(^|\s)çed|kurulacak|kuruluyor|'
      r'kurulması|kurulumu|yapımı|yapım işi|yapımına|inşa|inşaat|hizmete gir|hizmete açıl|'
      r'faaliyete|planlan|müjde|ruhsat|izin verildi|onaylandı|onay çıktı|tesis|fabrika|üretime başla|kapasite|'
      r'genişlet|modernizasyon|istihdam|organize sanayi|(^|\s)osb|sanayi bölge|sanayi sitesi|lojistik|depolama|'
      r'imza atıldı|protokol|sözleşme imzala|kamulaştırma|imar planı|imar değişikliği|plan değişikliği|'
      r'kentsel dönüşüm|toki|konut projesi|villa projesi|otel (projesi|inşaatı|yapılacak)|turizm (yatırım|merkezi|alanı)|'
      r'santral|(^|\s)ges($|\s)|(^|\s)res($|\s)|(^|\s)hes($|\s)|güneş enerji|rüzgar enerji|maden|ocağı|'
      r'yol çalışma|yol yapım|asfalt|köprü|tünel|baraj|gölet|sulama|kanal|liman|havalimanı|demiryolu|hızlı tren|'
      r'otoyol|çevre yolu|duble yol|bölünmüş yol|doğal ?gaz|altyapı|kanalizasyon|içme suyu (hattı|projesi|deposu)|'
      r'arıtma|okul (yapım|inşa)|hastane (yapım|inşa)|spor (salonu|tesisi)|millet bahçesi|sosyal tesis|'
      r'seracılık|jeotermal sera|hayvancılık yatırım|besi (çiftliği|tesisi)|tavuk (çiftliği|kümesi)|kümes|'
      r'soğuk hava|paketleme|zeytinyağı fabrika|un fabrika|şeker fabrika|yem fabrika|biyogaz|geri dönüşüm|'
      r'katı atık|çöp (tesisi|sahası)|hafriyat|taş ocağı|kum ocağı|mermer ocağı|ruhsat sahası');
  // kaza, ölüm, suç haberleri yatırım ya da festival değildir
  static final _olumsuzHaber = RegExp(r'cenaze|vefat|hayatını kaybet|öldü|ölü bulun|kaza|yaralı|cinayet|gözaltı|'
      r'tutuklan|kavga|silahlı|bıçaklı|intihar|kayıp|aranıyor|taziye|toprağa verildi|şehit');
  // festival: tür listesi yok; etkinlik adını taşıyan genel sözcükler
  static final _festival = RegExp(r'festival|şenli[kğ]|panayır|kermes|şölen|hasat (günü|günleri|şenli)|'
      r'(^|\s)\w+ günleri($|\s)|güreşleri|yarışmaları|kültür ve sanat|yayla (şenliği|göçü|bayramı)|'
      r'(kiraz|üzüm|bağ|zeytin|ceviz|kestane|elma|çilek|bal|kavun|karpuz|domates|biber|nar|incir|fındık|'
      r'portakal|muz|lavanta|gül|lale) (bayramı|günleri|şenliği|festivali|hasadı)');
  // afet: tek kelime değil gerçek afet ifadeleri (ör. "Kaymakam Dolu" soyadı dolu yağışı sayılmaz)
  static final _afet = RegExp(r'(^|\s)sel(de|e|den|i|in|ler)?(\s|,|$)|sel bask|su bask|taşkın|heyelan|toprak kay|'
      r'kaya düş|kaya parça|göçük|çökme|obruk|erozyon|orman yangın|anız yangın|örtü yangın|yangın çıktı|yangında|'
      r'yangını söndür|alevler|alev alev|kül oldu|deprem|sarsıntı|artçı|dolu yağ|dolu vurdu|doludan|dolu taneleri|'
      r'dolu zarar|zirai don|don vurdu|dondan|kırağı|fırtına|hortum|kasırga|tipi|kar fırtına|çığ|yıldırım düş|'
      r'kuraklık|kuraklık zarar|sağanak|şiddetli yağış|su altında kal|ekinler zarar|mahsul zarar|tarım arazileri zarar|'
      r'afet|felaket|afetzede|afad');
  static const _su = ['kuraklık', 'kurak', 'susuz', 'su kesinti', 'içme suyu', 'yeraltı suyu', 'kuyu', 'su sorunu', 'su sıkıntısı'];

  static String _duz(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '')
      .trim();

  static Future<List<OzetKart>> _haberler(
      String il, String ilce, String koy, String koyAd, double lat, double lon) async {
    final ham = <Map<String, dynamic>>[];
    final gorulen = <String>{};
    final adGoster = koy.replaceAll(RegExp(r'\s*\(.*?\)'), '').replaceAll(RegExp(r'\s+(Köyü|Mahallesi)$'), '').trim();
    final yakin = (await _yakinYerler(lat, lon)).where((y) => y.$2 != koyAd).toList();
    Future<void> topla(String q) async {
      final x = await _haberAra(q);
      if (x == null) return;
      for (final m in RegExp(r'<item>([\s\S]*?)</item>').allMatches(x)) {
        final it = m.group(1)!;
        String al(String etiket) =>
            _duz(RegExp('<$etiket[^>]*>([\\s\\S]*?)</$etiket>').firstMatch(it)?.group(1) ?? '');
        var baslik = al('title');
        final kaynak = al('source');
        if (kaynak.isNotEmpty && baslik.endsWith(' - $kaynak')) {
          baslik = baslik.substring(0, baslik.length - kaynak.length - 3);
        }
        if (!gorulen.add(baslik)) {
          // aynı başlık başka bir yayında da çıkmış: yayın sayısına eklenir (iki yayın doğrulaması için)
          for (final h in ham) {
            if (h['baslik'] == baslik) (h['yayinlar'] as Set<String>).add(_k(kaynak));
          }
          continue;
        }
        DateTime? tarih;
        try {
          tarih = HttpDate.parse(al('pubDate'));
        } catch (_) {}
        ham.add({'baslik': baslik, 'kaynak': kaynak, 'url': al('link'), 'tarih': tarih, 'yayinlar': <String>{_k(kaynak)}});
      }
    }

    await Future.wait([
      for (final q in [
        '"$adGoster" $ilce $il',
        '"$adGoster köyü" $ilce',
        '"$adGoster" $ilce $il (yatırım OR proje OR tesis OR festival OR şenlik OR sel OR yangın)',
        '"$adGoster köyü"',
        '"$adGoster köyünün"',
        '"$adGoster" $ilce (ünlü OR meşhur OR "ile bilinen" OR "ile tanınan" OR hasat OR üretici OR kooperatif OR belgesel)',
        '"$adGoster" kooperatif',
        '"$adGoster" (festivali OR şenliği OR şenlikleri OR panayırı)',
        // bölge: 10 km içindeki diğer köy / mahalleler (yalnızca genel yatırım sözcükleriyle aranır)
        for (final y in yakin.take(8)) '"${y.$1}" $ilce (yatırım OR proje OR tesis OR kurulacak OR yapılacak OR ihale OR ÇED)',
      ])
        topla(q)
    ]);
    final ilceHaberleri = <String>[];
    for (final x in await Future.wait([for (final q in ['"$ilce" $il', '"$ilce"']) _haberAra(q)])) {
      if (x == null) continue;
      for (final m in RegExp(r'<title>([\s\S]*?)</title>').allMatches(x).skip(1)) {
        ilceHaberleri.add(_duz(m.group(1)!));
      }
    }
    // İKİ YAYIN DOĞRULAMASI (kullanıcı isteği): bir haber ancak aynı olay en az iki ayrı yayında çıktıysa yazılır.
    // Aynı olay = başlıkların özel sözcüklerinin en az yarısı ortak (aynı başlık da sayılır).
    Set<String> sozler(String b) =>
        {for (final w in _k(b).split(RegExp(r'[^a-zçğıöşüâîû0-9]+'))) if (w.length >= 4) _govde(w)};
    final sozOnbellek = [for (final h in ham) sozler(h['baslik'] as String)];
    for (var i = 0; i < ham.length; i++) {
      final yayin = <String>{...(ham[i]['yayinlar'] as Set<String>)};
      for (var j = 0; j < ham.length && yayin.length < 2; j++) {
        if (i == j) continue;
        final a = sozOnbellek[i], b = sozOnbellek[j];
        if (a.isEmpty || b.isEmpty) continue;
        if (a.intersection(b).length / math.min(a.length, b.length) >= 0.5) yayin.addAll(ham[j]['yayinlar'] as Set<String>);
      }
      yayin.removeWhere((x) => x.isEmpty);
      ham[i]['iki'] = yayin.length >= 2;
    }
    final simdi = DateTime.now();
    final yatirim = <(String?, Map<String, dynamic>)>[];
    final fest = <Map<String, dynamic>>[], afet = <Map<String, dynamic>>[];
    final ilceAd = adSade(ilce), ilAd = adSade(il);
    // Haber gerçekten bu köyü anmalı: başlıkta "Çakır köyü / Çakırköy / Çakır Mahallesi" geçer ya da
    // köy adıyla birlikte ilçe veya il adı geçer. Aynı adı taşıyan kişi (soyadı) haberleri alınmaz.
    // Aynı adlı köy çok olabilir (Gündoğdu: Bucak, Kürtün, Manavgat... ). Başlıkta köy adıyla birlikte bu köyün
    // İLÇESİ ya da İLİ geçmezse haber alınmaz ("Bucak Gündoğdu Köyü..." Burdur'daki köyün haberidir).
    bool anildi(String baslik, String ad) => ayniKoy(baslik, ad, ilce, il);
    String kmYaz(double k) => k < 1 ? '${(k * 1000).round()} metre' : '${k.toStringAsFixed(1).replaceAll('.', ',')} km';
    final koyHaberi = <Map<String, dynamic>>[];
    for (final h in ham) {
      final b = ' ${_k(h['baslik'] as String)} ';
      if (_baskaIl(b, il)) continue;
      final t = h['tarih'] as DateTime?;
      final eski = t != null && simdi.difference(t).inDays > 365 * 8;
      if (anildi(h['baslik'] as String, koyAd)) {
        koyHaberi.add(h);
        if (eski || h['iki'] != true) continue;
        if (_festival.hasMatch(b) && !_olumsuzHaber.hasMatch(b)) {
          fest.add(h);
        } else if (_afet.hasMatch(b) && !b.contains('tatbikat')) {
          afet.add(h);
        } else if (_su.any(b.contains)) {
          continue; // su haberleri listelenmez; su durumu tek satırda (baraj doluluğu)
        } else if (_yatirimIsaret.hasMatch(b) && !_olumsuzHaber.hasMatch(b)) {
          yatirim.add((null, h));
        }
        continue;
      }
      // bölge: 10 km içindeki başka bir köy / mahallenin yatırım haberi
      if (eski || h['iki'] != true || _afet.hasMatch(b) || _su.any(b.contains) || !_yatirimIsaret.hasMatch(b) ||
          _olumsuzHaber.hasMatch(b)) {
        continue;
      }
      // komşu köy / mahalle: adı "… köyü / mahallesi" diye geçmeli ("Cumhuriyet Bayramı" Cumhuriyet Mahallesi değildir);
      // ilçe / il merkezinin (Söke) genel haberleri bölge yatırımı sayılmaz
      for (final y in yakin) {
        if (y.$2 == _k(adSade(ilce)) || y.$2 == _k(adSade(il))) continue;
        if (!RegExp('(^|[^a-zçğıöşüâîû])${RegExp.escape(y.$2)}\\s?(köy|mahalle)').hasMatch(b)) continue;
        if (anildi(h['baslik'] as String, y.$2)) {
          yatirim.add(('${y.$1} · ${kmYaz(y.$3)}', h));
          break;
        }
      }
    }
    int yeniOnce(Map a, Map b) =>
        ((b['tarih'] as DateTime?) ?? DateTime(1900)).compareTo((a['tarih'] as DateTime?) ?? DateTime(1900));
    String tarihYaz(DateTime t) => '${t.day.toString().padLeft(2, '0')}.${t.month.toString().padLeft(2, '0')}.${t.year}';
    OzetSatir satir(Map h, {String? grup}) {
      final b = _k(h['baslik'] as String), k = _k(h['kaynak'] as String);
      final resmi = RegExp(r'belediye|bakanlığ|valiliğ|kaymakamlığ|dsi|t\.c\.|resmi gazete|müdürlüğ').hasMatch(k);
      final yetkili = RegExp(r'bakan|vali |kaymakam|başkan|milletvekili|müdür').hasMatch(b);
      final t = h['tarih'] as DateTime?;
      return OzetSatir(h['baslik'] as String,
          alt: [if (grup != null) grup, if (t != null) tarihYaz(t)].join(' · '),
          url: h['url'] as String,
          etiket: resmi ? 'Resmi kaynak' : (yetkili ? 'Yetkili açıklaması' : 'Haber'));
    }

    final kartlar = <OzetKart>[];
    if (yatirim.isNotEmpty) {
      yatirim.sort((a, b) => yeniOnce(a.$2, b.$2));
      kartlar.add(OzetKart('🏗️', const Color(0xFFFF8A5B), 'BÖLGEYE GELEN YATIRIM · 10 KM',
          'Köy ve çevresindeki yatırım haberleri',
          satirlar: [for (final x in yatirim.take(10)) satir(x.$2, grup: x.$1)]));
    }
    // festival: tür listesi yok; başlıktaki "<ad> festivali / şenliği / panayırı / kermesi" adı alınır, aynı ad tek satır
    if (fest.isNotEmpty) {
      fest.sort(yeniOnce);
      final adlar = <String, List<Map<String, dynamic>>>{};
      final adRe = RegExp(r'((?:[a-zçğıöşüâîû0-9.]+\s+){1,4}?)(festival\w*|şenli\w*|panayır\w*|kermes\w*)');
      String buyukBas(String w) => w.isEmpty ? w : '${w[0] == 'i' ? 'İ' : w[0].toUpperCase()}${w.substring(1)}';
      for (final h in fest) {
        final m = adRe.firstMatch(_k(h['baslik'] as String));
        var ad = h['baslik'] as String;
        if (m != null) {
          final kelimeler = m.group(1)!
              .trim()
              .replaceAll(RegExp(r'^\d+\.?\s*'), '')
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty && !RegExp(r'^\d+\.?$').hasMatch(w));
          final tur = m.group(2)!.startsWith('festival')
              ? 'Festivali'
              : m.group(2)!.startsWith('şenli')
                  ? 'Şenliği'
                  : m.group(2)!.startsWith('panayır')
                      ? 'Panayırı'
                      : 'Kermesi';
          ad = [...kelimeler.map(buyukBas), tur].join(' ');
        }
        (adlar[_k(ad)] ??= []).add({...h, 'ad': ad});
      }
      kartlar.add(OzetKart('🎉', const Color(0xFFFF8FA3), 'FESTİVAL VE ŞENLİK', 'Köyde yapılan etkinlikler', satirlar: [
        for (final l in adlar.values.take(5))
          OzetSatir(l.first['ad'] as String,
              alt: [
                if (l.first['tarih'] != null) 'son: ${tarihYaz(l.first['tarih'] as DateTime)}',
                if (l.length > 1) '${l.length} haber',
              ].join(' · '),
              url: l.first['url'] as String)
      ]));
    }
    kartlar.addAll(_haberKonulari(koyHaberi, ilceHaberleri, adGoster, koyAd, ilceAd, ilAd));
    kartlar.addAll(_kooperatifler(koyHaberi, adGoster, koyAd, satir));
    if (afet.isNotEmpty) {
      afet.sort(yeniOnce);
      kartlar.add(OzetKart('⚠️', const Color(0xFFFF5C6C), 'AFET', 'Sel, yangın, heyelan haberleri',
          satirlar: [for (final h in afet.take(4)) satir(h)]));
    }
    return kartlar;
  }

  // ------------------------------------------------ 10 km içindeki köy / mahalleler (bölge haberleri ve duyurular)
  static final Map<String, Future<List<(String, String, double)>>> _yakinOnbellek = {};
  static Future<List<(String, String, double)>> _yakinYerler(double lat, double lon) {
    final a = '${lat.toStringAsFixed(3)},${lon.toStringAsFixed(3)}';
    return _yakinOnbellek[a] ??= () async {
      try {
        final el = await Analiz.overpassSorgu('''
[out:json][timeout:30];
node[place~"^(village|hamlet|neighbourhood|suburb|quarter)\$"][name](around:10000,${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)});
out qt;
''', sn: 35);
        final l = <(String, String, double)>[];
        final gor = <String>{};
        for (final e in el) {
          if (e is! Map) continue;
          final ad = '${(e['tags'] as Map?)?['name'] ?? ''}'.trim();
          final k = _k(adSade(ad));
          if (k.length < 3 || !gor.add(k)) continue;
          l.add((ad, k, Analiz.kmArasi(lat, lon, (e['lat'] as num).toDouble(), (e['lon'] as num).toDouble())));
        }
        l.sort((p, q) => p.$3.compareTo(q.$3));
        return l;
      } catch (_) {
        _yakinOnbellek.remove(a);
        return <(String, String, double)>[];
      }
    }();
  }

  // ------------------------------------------------ resmi duyurular: ilin çevre il müdürlüğü duyuru listesi
  // Proje başvuruları / kararları (her tür proje: tür listesi yok) ve sit tescilleri; köy ya da 10 km içindeki
  // bir köy / mahalle adıyla geçenler. Duyuru metni olduğu gibi yazılır.
  static String _ascii(String s) => trKucuk(s)
      .replaceAll('ç', 'c')
      .replaceAll('ğ', 'g')
      .replaceAll('ı', 'i')
      .replaceAll('ö', 'o')
      .replaceAll('ş', 's')
      .replaceAll('ü', 'u')
      .replaceAll('â', 'a')
      .replaceAll('î', 'i')
      .replaceAll('û', 'u')
      .replaceAll(RegExp(r'[^a-z]'), '');

  static const _aylar = {
    'ocak': 1, 'şubat': 2, 'mart': 3, 'nisan': 4, 'mayıs': 5, 'haziran': 6, 'temmuz': 7, 'ağustos': 8,
    'eylül': 9, 'ekim': 10, 'kasım': 11, 'aralık': 12
  };

  static Future<List<OzetKart>> _resmiDuyurular(
      String il, String ilce, String koy, String koyAd, double lat, double lon) async {
    final yerler = [
      (koy.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim(), koyAd, 0.0),
      ...(await _yakinYerler(lat, lon)).where((y) => y.$2 != koyAd),
    ];
    final ilceK = _k(adSade(ilce));
    final slug = _ascii(adSade(il));
    final alanlar = ['$slug.csb.gov.tr', if (slug == 'afyonkarahisar') 'afyon.csb.gov.tr'];
    final ogeler = <String, (String, DateTime?)>{}; // adres → (başlık, tarih)
    String duzMetin(String h) => _duz(h.replaceAll(RegExp(r'<[^>]+>'), ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();
    DateTime? tarihBul(String metin) {
      final m = RegExp(r'(\d{1,2})\s+(ocak|şubat|mart|nisan|mayıs|haziran|temmuz|ağustos|eylül|ekim|kasım|aralık)\s+(\d{4})')
          .firstMatch(_k(metin));
      if (m == null) return null;
      return DateTime(int.parse(m.group(3)!), _aylar[m.group(2)]!, int.parse(m.group(1)!));
    }

    // sayfa 1 hangi adres biçimiyle geliyorsa diğer sayfalar o biçimle, 5'er sayfa aynı anda istenir
    // (sırayla beklenmez); 3 yıldan eski duyurulara ulaşınca ya da yeni duyuru kalmayınca durulur.
    void isle(String a, String html) {
      for (final m in RegExp(r'<a[^>]+href="([^"]*-duyuru-\d+[^"]*)"[^>]*>([\s\S]*?)</a>').allMatches(html)) {
        var adres = m.group(1)!;
        if (adres.startsWith('/')) adres = 'https://$a$adres';
        final baslik = duzMetin(m.group(2)!);
        if (baslik.length < 15) continue;
        // tarih: bağlantının hemen çevresindeki "04 Mart 2026" yazısı
        final cevre = html.substring(math.max(0, m.start - 400), math.min(html.length, m.end + 600));
        final t = tarihBul(duzMetin(cevre));
        final o = ogeler[adres];
        if (o == null) {
          ogeler[adres] = (baslik, t);
        } else if (baslik.length > o.$1.length) {
          ogeler[adres] = (baslik, o.$2 ?? t);
        }
      }
    }

    for (final a in alanlar) {
      String Function(int)? bicim;
      for (final f in <String Function(int)>[
        (n) => 'https://$a/duyurular?page=$n',
        (n) => 'https://$a/duyurular/$n',
      ]) {
        final html = await _getir(f(1), sn: 20);
        if (html != null && html.contains('-duyuru-')) {
          bicim = f;
          isle(a, html);
          break;
        }
      }
      if (bicim == null) continue;
      for (var bas = 2; bas <= 15; bas += 5) {
        final once = ogeler.length;
        final sayfalar = await Future.wait([
          for (var n = bas; n < bas + 5 && n <= 15; n++) _getir(bicim(n), sn: 20),
        ]);
        for (final html in sayfalar) {
          if (html != null && html.contains('-duyuru-')) isle(a, html);
        }
        if (ogeler.length == once) break;
        final enEski = ogeler.values.map((x) => x.$2).whereType<DateTime>().fold<DateTime?>(
            null, (p, q) => p == null || q.isBefore(p) ? q : p);
        if (enEski != null && DateTime.now().difference(enEski).inDays > 365 * 3) break;
      }
      break;
    }
    if (ogeler.isEmpty) return [];
    // ad benzerliği doğrulaması: adın geçtiği cümle 3 aşamayı geçmeli (ilçe / il bağı başlıkta ya da duyuru metninde)
    (String, String, double)? yerOf(String metin, {String baglam = ''}) {
      for (final cumle in metin.split(RegExp(r'(?<=[.!?;])\s+'))) {
        final k = ' ${_k(cumle)} ';
        for (final y in yerler) {
          if (!RegExp('(^|[^a-zçğıöşüâîû])${RegExp.escape(y.$2)}\\s?(köy|mahalle|belde|mevki)').hasMatch(k)) continue;
          if (ayniKoy(cumle, y.$2, ilce, il, baglam: '$metin $baglam')) return y;
        }
      }
      return null;
    }
    bool adGeciyor(String metin) {
      final k = ' ${_k(metin)} ';
      return yerler.any((y) => RegExp('(^|[^a-zçğıöşüâîû])${RegExp.escape(y.$2)}\\s?(köy|mahalle|belde|mevki)').hasMatch(k));
    }

    // başlıkta köy adı yoksa ama ilçe geçiyorsa (eski biçim "… ili BİGA, ilcesi ÇED OLUMLU") duyuru açılıp okunur
    final eslesen = <(String, String, DateTime?, (String, String, double))>[];
    var acilan = 0;
    for (final e in ogeler.entries) {
      var metin = e.value.$1;
      var y = yerOf(metin);
      if (y == null && (_kelime(_k(metin), ilceK) || adGeciyor(metin)) && acilan < 25) {
        acilan++;
        final d = await _getir(e.key, sn: 20);
        if (d != null) {
          final h1 = RegExp(r'<h1[^>]*>([\s\S]*?)</h1>').firstMatch(d)?.group(1);
          final govde = duzMetin(d.substring(
              math.max(0, d.indexOf('<h1')), math.min(d.length, math.max(0, d.indexOf('<h1')) + 6000)));
          y = yerOf(govde, baglam: metin);
          if (y != null) {
            final cumle = RegExp(r'[^.]*?(planlanan|yapılması|kurulması|tescil)[^.]*\.').firstMatch(govde)?.group(0);
            metin = (cumle ?? (h1 == null ? metin : duzMetin(h1))).trim();
          }
        }
      }
      if (y == null) continue;
      eslesen.add((e.key, metin, e.value.$2, y));
    }
    if (eslesen.isEmpty) return [];
    eslesen.sort((a, b) => (b.$3 ?? DateTime(1900)).compareTo(a.$3 ?? DateTime(1900)));
    String kmYaz(double k) => k < 1 ? '${(k * 1000).round()} metre' : '${k.toStringAsFixed(1).replaceAll('.', ',')} km';
    String asama(String m) {
      final k = _k(m);
      if (k.contains('olumsuz')) return 'Olumsuz karar';
      if (k.contains('sonlandır') || k.contains('iptal') || k.contains('iade')) return 'Süreç sonlandı';
      if (k.contains('olumlu') || k.contains('gerekli değildir')) return 'Onaylandı';
      if (RegExp(r'toplantı|halkın katılım|idk|bilgilendirme').hasMatch(k)) return 'Halk toplantısı';
      if (k.contains('tescil')) return 'Tescil';
      if (k.contains('ihale')) return 'İhale';
      return 'Başvuru';
    }

    OzetSatir satirOf((String, String, DateTime?, (String, String, double)) x) => OzetSatir(x.$2,
        alt: [
          x.$4.$3 == 0 ? x.$4.$1 : '${x.$4.$1} · ${kmYaz(x.$4.$3)}',
          if (x.$3 != null) '${x.$3!.day.toString().padLeft(2, '0')}.${x.$3!.month.toString().padLeft(2, '0')}.${x.$3!.year}',
        ].join(' · '),
        url: x.$1,
        etiket: asama(x.$2));
    final sit = eslesen.where((x) => RegExp(r'(^|[^a-zçğıöşüâîû])sit(\s|$|[^a-zçğıöşüâîû])').hasMatch(_k(x.$2))).toList();
    final proje = eslesen.where((x) => !sit.contains(x)).toList();
    return [
      if (sit.isNotEmpty)
        OzetKart('🏛️', const Color(0xFFFF6B6B), 'SİT TESCİLİ · 10 KM', 'Köy ve çevresinde resmi sit duyuruları',
            satirlar: [for (final x in sit.take(6)) satirOf(x)]),
      if (proje.isNotEmpty)
        OzetKart('📋', const Color(0xFFFF9F43), 'RESMİ PROJE DUYURULARI · 10 KM',
            'Köy ve çevresinde planlanan projeler',
            satirlar: [for (final x in proje.take(10)) satirOf(x)]),
    ];
  }

  // ------------------------------------------------ çevredeki bahçeler: haritada türü işli bahçe / bağ alanları
  // Tür listesiyle sınırlanmaz: haritadaki "ağaç / ürün" kaydı ne ise o sayılır; bilinen kayıtlar Türkçeye çevrilir.
  static const _agacTr = {
    'olive': 'Zeytin', 'orange': 'Portakal', 'citrus': 'Narenciye', 'lemon': 'Limon', 'mandarin': 'Mandalina',
    'tangerine': 'Mandalina', 'grapefruit': 'Greyfurt', 'apple': 'Elma', 'pear': 'Armut', 'cherry': 'Kiraz',
    'sour_cherry': 'Vişne', 'peach': 'Şeftali', 'nectarine': 'Nektarin', 'apricot': 'Kayısı', 'plum': 'Erik',
    'fig': 'İncir', 'walnut': 'Ceviz', 'hazel': 'Fındık', 'hazelnut': 'Fındık', 'almond': 'Badem',
    'pistachio': 'Antep fıstığı', 'chestnut': 'Kestane', 'pomegranate': 'Nar', 'banana': 'Muz', 'date': 'Hurma',
    'avocado': 'Avokado', 'kiwi': 'Kivi', 'tea': 'Çay', 'mulberry': 'Dut', 'quince': 'Ayva', 'grape': 'Üzüm (bağ)',
    'grapes': 'Üzüm (bağ)', 'wine': 'Üzüm (bağ)', 'loquat': 'Yenidünya', 'persimmon': 'Trabzon hurması',
    'pine': 'Fıstık çamı', 'stone_pine': 'Fıstık çamı', 'carob': 'Keçiboynuzu', 'rose': 'Gül', 'lavender': 'Lavanta',
    'strawberry': 'Çilek', 'raspberry': 'Ahududu', 'blueberry': 'Yaban mersini', 'nut': 'Sert kabuklu',
    'tomato': 'Domates', 'wheat': 'Buğday', 'cotton': 'Pamuk', 'sunflower': 'Ayçiçeği', 'corn': 'Mısır',
    'maize': 'Mısır', 'rice': 'Çeltik', 'tobacco': 'Tütün', 'poppy': 'Haşhaş', 'sugar_beet': 'Şeker pancarı',
    'potato': 'Patates', 'vegetables': 'Sebze', 'fruit': 'Meyve', 'flowers': 'Çiçek',
  };

  static String agacAdi(String v) => _agacAdi(v);

  static String _agacAdi(String v) {
    var k = v.trim().toLowerCase().replaceAll(' ', '_');
    k = k.replaceAll(RegExp(r'_(trees?|plants?|palms?|bushes|shrubs|groves?|orchards?)$'), '');
    return _agacTr[k] ?? _agacTr[k.replaceAll(RegExp(r's$'), '')] ?? v.replaceAll('_', ' ');
  }

  static Future<List<OzetKart>> _bahceler(double lat, double lon) async {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    final el = await Analiz.overpassSorgu('''
[out:json][timeout:40];
(
  way[landuse~"^(orchard|vineyard|plant_nursery|greenhouse_horticulture)\$"](around:3000,$a);
  way[landuse=farmland][crop](around:3000,$a);
  way[landuse=farmland][produce](around:3000,$a);
);
out tags geom qt;
''', sn: 45);
    final kx = 111320 * math.cos(lat * math.pi / 180);
    final alanlar = <String, double>{};
    var parca = 0;
    for (final e in el) {
      if (e is! Map) continue;
      final g = (e['geometry'] as List?) ?? const [];
      if (g.length < 4) continue;
      var s = 0.0;
      for (var i = 0; i < g.length - 1; i++) {
        final p = g[i] as Map, q = g[i + 1] as Map;
        final x1 = (p['lon'] as num) * kx, y1 = (p['lat'] as num) * 110574.0;
        final x2 = (q['lon'] as num) * kx, y2 = (q['lat'] as num) * 110574.0;
        s += x1 * y2 - x2 * y1;
      }
      final m2 = s.abs() / 2;
      if (m2 <= 0) continue;
      final t = (e['tags'] as Map?) ?? const {};
      final lu = '${t['landuse'] ?? ''}';
      final kayit = '${t['trees'] ?? t['produce'] ?? t['crop'] ?? ''}'.trim();
      List<String> turler;
      if (kayit.isNotEmpty) {
        turler = [for (final v in kayit.split(';')) if (v.trim().isNotEmpty) _agacAdi(v)];
      } else if (lu == 'vineyard') {
        turler = ['Üzüm (bağ)'];
      } else if (lu == 'greenhouse_horticulture') {
        turler = ['Sera'];
      } else if (lu == 'plant_nursery') {
        turler = ['Fidanlık'];
      } else {
        continue; // türü işlenmemiş bahçe dağılım hakkında bir şey söylemez
      }
      parca++;
      for (final tr in turler.toSet()) {
        alanlar[tr] = (alanlar[tr] ?? 0) + m2 / turler.toSet().length;
      }
    }
    final toplam = alanlar.values.fold<double>(0, (p, q) => p + q);
    // türü işli en az 50 dönüm ve en az 3 ayrı kayıt yoksa dağılım söylemez
    if (toplam < 50000 || parca < 3) return [];
    final l = alanlar.entries.toList()..sort((p, q) => q.value.compareTo(p.value));
    const renkler = [
      Color(0xFF9DB35A), Color(0xFFFF9F43), Color(0xFFE3B341), Color(0xFFB57BFF), Color(0xFF3DD6F5),
      Color(0xFFFF7AC6), Color(0xFF2EE6A6), Color(0xFF8FB3FF),
    ];
    String yuzde(double v) {
      final y = v * 100 / toplam;
      return y < 1 ? '%${y.toStringAsFixed(1).replaceAll('.', ',')}' : '%${y.round()}';
    }
    final buyuk = l.where((e) => e.value / toplam >= 0.01).take(7).toList();
    final kalan = toplam - buyuk.fold<double>(0, (p, e) => p + e.value);
    final ilk = l.first;
    final ilkAd = trKucuk(ilk.key);
    return [
      OzetKart('🌳', const Color(0xFF9DB35A), 'ÇEVREDEKİ BAHÇELER · 3 KM',
          ilk.value / toplam >= 0.5 ? 'Bahçelerin çoğu $ilkAd' : 'En çok: $ilkAd',
          url: 'https://www.openstreetmap.org/#map=14/${lat.toStringAsFixed(5)}/${lon.toStringAsFixed(5)}',
          serit: true,
          cubuklar: [
            for (var i = 0; i < buyuk.length; i++)
              (buyuk[i].key, buyuk[i].value / toplam, yuzde(buyuk[i].value), renkler[i % renkler.length]),
            if (kalan / toplam >= 0.005) ('Diğer', kalan / toplam, yuzde(kalan), const Color(0xFF6F78A8)),
          ])
    ];
  }
}

// ================================================================== sayfa
class KoyOzetiSayfasi extends StatefulWidget {
  final String il, ilce, koy;
  final double lat, lon;
  final Map? koyNufus;
  final List<Map>? barajlar;
  final LatLng? koyMerkezi; // kapaktaki kuşbakışı uydu fotoğrafının merkezi (köyün kendi noktası)
  final Future<String?> Function()? anahtar;
  const KoyOzetiSayfasi(
      {super.key,
      required this.il,
      required this.ilce,
      required this.koy,
      required this.lat,
      required this.lon,
      this.koyNufus,
      this.barajlar,
      this.koyMerkezi,
      this.anahtar});
  @override
  State<KoyOzetiSayfasi> createState() => _KoyOzetiSayfasiState();
}

class _KoyOzetiSayfasiState extends State<KoyOzetiSayfasi> {
  OzetIs? _is;
  final _sinir = GlobalKey();

  @override
  void initState() {
    super.initState();
    _yukle();
  }

  @override
  void dispose() {
    // sayfa kapanınca sorgu durmaz; yalnızca bu sayfa dinlemeyi bırakır
    _is?.removeListener(_yenile);
    super.dispose();
  }

  void _yenile() {
    if (mounted) setState(() {});
  }

  String? _foto;
  Future<void> _yukle() async {
    String? anahtar;
    try {
      anahtar = await widget.anahtar?.call();
    } catch (_) {}
    if (!mounted) return;
    final m = widget.koyMerkezi ?? LatLng(widget.lat, widget.lon);
    () async {
      var f = await KoyOzeti.googleKoyFotografi(widget.il, widget.ilce, widget.koy, m.latitude, m.longitude, anahtar);
      f ??= (await KoyOzeti.koyFotografi(widget.il, widget.ilce, widget.koy))?.$1;
      if (mounted && f != null) setState(() => _foto = f);
    }();
    final i = KoyOzeti.baslat(
        googleAnahtar: anahtar,
        il: widget.il,
        ilce: widget.ilce,
        koy: widget.koy,
        lat: widget.lat,
        lon: widget.lon,
        koyNufus: widget.koyNufus,
        barajlar: widget.barajlar,
        koyLat: widget.koyMerkezi?.latitude,
        koyLon: widget.koyMerkezi?.longitude);
    i.addListener(_yenile);
    setState(() => _is = i);
  }

  Future<void> _ac(String? url) async {
    if (url == null || url.isEmpty) return;
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bağlantı açılamadı')));
    }
  }

  Future<void> _paylas() async {
    try {
      final sinir = _sinir.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final resim = await sinir.toImage(pixelRatio: 3);
      final veri = await resim.toByteData(format: ui.ImageByteFormat.png);
      if (veri == null) throw 'görsel oluşturulamadı';
      final klasor = await getTemporaryDirectory();
      final dosya = File('${klasor.path}/koy_ozeti_${DateTime.now().millisecondsSinceEpoch}.png');
      await dosya.writeAsBytes(veri.buffer.asUint8List(), flush: true);
      await Share.shareXFiles([XFile(dosya.path, mimeType: 'image/png')]);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Paylaşılamadı: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final koyAd = widget.koy.replaceAll(RegExp(r'\s+(Köyü|Mahallesi)$'), '');
    final is_ = _is;
    final kartlar = is_?.kartlar ?? const <OzetKart>[];
    final bitti = is_?.bitti ?? false;
    return Scaffold(
      backgroundColor: const Color(0xFF05070F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF05070F),
        foregroundColor: Colors.white,
        title: const Text('Köy Özeti', style: TextStyle(fontWeight: FontWeight.w900)),
        actions: [
          if (bitti)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2EE6A6), foregroundColor: const Color(0xFF00261A)),
                onPressed: _paylas,
                icon: const Icon(Icons.ios_share_rounded),
                label: const Text('Paylaş', style: TextStyle(fontWeight: FontWeight.w900)),
              ),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 40),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          RepaintBoundary(
            key: _sinir,
            child: Container(
              color: const Color(0xFF05070F),
              padding: const EdgeInsets.all(4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _kapak(koyAd),
                const SizedBox(height: 12),
                for (final k in kartlar) ...[_kart(k), const SizedBox(height: 10)],
              ]),
            ),
          ),
          // sürüyor: kaç kaynağın bittiği canlı görünür (paylaşım görseline girmez)
          if (!bitti) _ilerleme(is_),
        ]),
      ),
    );
  }

  Widget _ilerleme(OzetIs? i) {
    final toplam = i?.toplam ?? 0, biten = i?.biten ?? 0;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: const Color(0xFF12162A),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const SizedBox(
              width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFF2EE6A6))),
          const SizedBox(width: 12),
          Expanded(
            child: Text(toplam == 0 ? 'Kaynaklar taranıyor...' : 'Kaynaklar taranıyor · $biten / $toplam',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
          ),
        ]),
        const SizedBox(height: 10),
        IlerlemeCubugu(oran: toplam == 0 ? null : biten / toplam),
        const SizedBox(height: 10),
        const Text('Uygulamadan çıkabilirsin, tarama arka planda sürer.',
            style: TextStyle(color: Color(0xFFA3AAD6), fontWeight: FontWeight.w800, fontSize: 14)),
      ]),
    );
  }

  /// Kapak: köyün gerçek fotoğrafı (bulunamazsa renkli zemin). Yazılar koyu geçiş ve gölgeyle ayrılır.
  Widget _kapak(String koyAd) {
    const golge = [Shadow(color: Color(0xE6000000), blurRadius: 12), Shadow(color: Color(0x99000000), blurRadius: 3)];
    final foto = _foto;
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: SizedBox(
        height: foto == null ? 150 : 240,
        child: Stack(fit: StackFit.expand, children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF1D6FA5), Color(0xFF3AA0C8), Color(0xFFB9A86C), Color(0xFF6D8F5C)]),
            ),
          ),
          if (foto != null)
            Image.network(foto,
                fit: BoxFit.cover,
                headers: const {'User-Agent': 'TarlaAnaliz/1.0 (kisisel uygulama)'},
                errorBuilder: (_, __, ___) => const SizedBox()),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.5, 1],
                  colors: [Color(0x00000000), Color(0x11000000), Color(0xEE05070F)]),
            ),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 14,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(koyAd,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: -0.8, shadows: golge)),
              Text('${widget.ilce} / ${widget.il}',
                  style: const TextStyle(color: Color(0xFFFFC94D), fontSize: 16, fontWeight: FontWeight.w900, shadows: golge)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _kart(OzetKart k) => OzetKartGorunum(k, ac: _ac);
}

/// Köy Özeti kartı (parsel sayfasında ve afişte aynı görünüm). [ac] verilmezse dokunma yoktur (afiş).
class OzetKartGorunum extends StatelessWidget {
  final OzetKart k;
  final void Function(String?)? ac;
  const OzetKartGorunum(this.k, {super.key, this.ac});
  void _ac(String? url) => ac?.call(url);
  @override
  Widget build(BuildContext context) => _kart(k);

  /// İklim (15 Aralık 2026, kullanıcı: "bilgiler gerçekten uzak gibi, görselleri beğenmiyorum"): telefonun hava
  /// durumu uygulaması gibi HİSSEDİLEN değerler — yaz gündüzü / kış gecesi, yılın en sıcak günü / en soğuk gecesi —
  /// ve 12 ayın gündüz-gece aralığını gösteren ay şeridi. Yağış Türkiye ortalamasıyla yan yana.
  Widget _iklimKutusu(OzetKart k) {
    final ik = k.iklim!;
    String d(num v) => '${v.round() < 0 ? '−' : ''}${v.round().abs()}°';
    String sayi(num v) {
      final r = v.round().abs().toString();
      return r.length > 3 ? '${r.substring(0, r.length - 3)}.${r.substring(r.length - 3)}' : r;
    }

    final parca = KoyOzeti.iklimCumlesi(ik);
    String ilk(int kod) => parca.where((x) => x.$2 == kod).map((x) => x.$1).firstOrNull ?? '';
    final yazG = (ik['yazGunduzOrt'] ?? ik['yazGunduz']) as num?;
    final yazGe = ik['yazGeceOrt'] as num?;
    final kisGe = (ik['kisGeceOrt'] ?? ik['kisGece']) as num?;
    final kisG = ik['kisGunduzOrt'] as num?;
    final enS = ik['enSicakGun'] as num?, enG = ik['enSogukGece'] as num?;
    final s35 = (ik['sicak35'] as num?) ?? 0, don = (ik['donGun'] as num?) ?? 0, kar = (ik['karGun'] as num?) ?? 0;
    final yag = ik['yagis'] as num?;
    final ayG = (ik['ayGunduz'] as List?)?.cast<num>(), ayGe = (ik['ayGece'] as List?)?.cast<num>();

    Widget mevsim(IconData ic, Color renk, String ad, String hukum, String buyuk, String buyukAlt, List<String> alt) =>
        Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(colors: [renk.withValues(alpha: 0.22), renk.withValues(alpha: 0.05)]),
          ),
          child: Row(children: [
            Icon(ic, color: renk, size: 30),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(TextSpan(children: [
                  TextSpan(text: '$ad  ', style: TextStyle(color: renk)),
                  TextSpan(text: hukum, style: const TextStyle(color: Colors.white)),
                ]), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                for (final a in alt)
                  Text(a, style: const TextStyle(color: Color(0xFFC9CFEE), fontSize: 12.5, fontWeight: FontWeight.w800, height: 1.35)),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(buyuk, style: TextStyle(color: renk, fontSize: 30, fontWeight: FontWeight.w900, height: 1)),
              Text(buyukAlt, style: const TextStyle(color: Color(0xFF9AA3CC), fontSize: 11, fontWeight: FontWeight.w900)),
            ]),
          ]),
        );

    // ay şeridi: her ayın gece (alt) – gündüz (üst) ortalaması dikey çubuk; renk sıcaklığa göre
    Widget? serit;
    if (ayG != null && ayGe != null && ayG.length == 12 && ayGe.length == 12) {
      final mn = ayGe.reduce((a, b) => a < b ? a : b).toDouble(), mx = ayG.reduce((a, b) => a > b ? a : b).toDouble();
      const harf = ['O', 'Ş', 'M', 'N', 'M', 'H', 'T', 'A', 'E', 'E', 'K', 'A'];
      Color renkOf(num t) => Color.lerp(
          Color.lerp(const Color(0xFF4FA8FF), const Color(0xFFFFD25C), ((t + 5) / 25).clamp(0, 1).toDouble())!,
          const Color(0xFFFF5A3C),
          ((t - 20) / 18).clamp(0, 1).toDouble())!;
      const yuk = 84.0;
      serit = Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Aylara göre gündüz – gece', style: TextStyle(color: Color(0xFF9AA3CC), fontSize: 11.5, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var m = 0; m < 12; m++)
              Expanded(
                child: Column(children: [
                  Text(d(ayG[m]), style: TextStyle(color: renkOf(ayG[m]), fontSize: 10.5, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 2),
                  SizedBox(
                    height: yuk,
                    child: Stack(alignment: Alignment.bottomCenter, children: [
                      Positioned(
                        bottom: (ayGe[m] - mn) / (mx - mn + 0.01) * yuk,
                        child: Container(
                          width: 11,
                          height: ((ayG[m] - ayGe[m]) / (mx - mn + 0.01) * yuk).clamp(4, yuk).toDouble(),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: [renkOf(ayGe[m]), renkOf(ayG[m])]),
                          ),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 2),
                  Text(d(ayGe[m]), style: TextStyle(color: renkOf(ayGe[m]), fontSize: 10, fontWeight: FontWeight.w800)),
                  Text(harf[m], style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w900)),
                ]),
              ),
          ]),
        ]),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF0E1224),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF232A4D)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(children: [
          Icon(Icons.wb_cloudy_rounded, color: Color(0xFF5AB8FF), size: 18),
          SizedBox(width: 6),
          Expanded(child: Text('İklim', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900))),
          Text('son 10 yılın ölçümü', style: TextStyle(color: Color(0xFF8B93BD), fontSize: 11.5, fontWeight: FontWeight.w800)),
        ]),
        if (yazG != null)
          mevsim(Icons.wb_sunny_rounded, const Color(0xFFFF9F43), 'Yaz', ilk(2), d(yazG), 'gündüz', [
            [if (enS != null) 'en sıcak günler ${d(enS)}', if (yazGe != null) 'geceler ${d(yazGe)}'].join(' · '),
            if (s35 >= 1) 'yılda ${s35.round()} gün 35°\'yi geçer',
          ].where((x) => x.isNotEmpty).toList()),
        if (kisGe != null)
          mevsim(Icons.ac_unit_rounded, const Color(0xFF7CC4FF), 'Kış', ilk(1), d(kisGe), 'gece', [
            [if (enG != null) 'en soğuk geceler ${d(enG)}', if (kisG != null) 'gündüzler ${d(kisG)}'].join(' · '),
            [
              if (don >= 1) 'yılda ${don.round()} gece don',
              kar >= 0.5 ? '${kar.round()} gün kar' : 'kar yağmaz',
            ].join(' · '),
          ].where((x) => x.isNotEmpty).toList()),
        if (yag != null)
          mevsim(
              Icons.water_drop_rounded,
              const Color(0xFF5AB8FF),
              'Yağış',
              trKucuk(KoyOzeti.yagisHukmu(yag)).replaceAll(' (türkiye ortalaması kadar)', ''),
              sayi(yag),
              'mm / yıl',
              ['Türkiye ortalaması ${KoyOzeti.turkiyeYagis} mm']),
        if (serit != null) serit,
      ]),
    );
  }

  Widget _kart(OzetKart k) {
    if (k.iklim != null) return GestureDetector(onTap: () => _ac(k.url), child: _iklimKutusu(k));
    final govde = Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0x17FFFFFF)),
        gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [k.renk.withValues(alpha: 0.16), const Color(0x0AFFFFFF)]),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(colors: [k.renk, Color.lerp(k.renk, Colors.black, 0.35)!]),
              boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 4))],
            ),
            child: Text(k.emoji, style: const TextStyle(fontSize: 22)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(k.etiket,
                  style: const TextStyle(
                      color: Color(0xFFA3AAD6), fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: 1.3)),
              Text(k.baslik,
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900, height: 1.15)),
            ]),
          ),
          if (k.url != null) const Icon(Icons.chevron_right_rounded, color: Color(0xFFA3AAD6), size: 28),
        ]),
        if (k.aciklama != null)
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Text(k.aciklama!,
                style: const TextStyle(color: Color(0xFFDDE2FF), fontSize: 14, fontWeight: FontWeight.w700, height: 1.35)),
          ),
        if (k.egri.length >= 2)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SizedBox(height: 46, width: double.infinity, child: CustomPaint(painter: _EgriRessam(k.egri, k.renk))),
          ),
        if (k.serit && k.cubuklar.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Column(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SizedBox(
                  height: 18,
                  child: Row(children: [
                    for (final c in k.cubuklar)
                      Expanded(
                        flex: math.max(1, (c.$2 * 1000).round()),
                        child: Container(
                          margin: const EdgeInsets.only(right: 2),
                          color: c.$4 ?? k.renk,
                        ),
                      ),
                  ]),
                ),
              ),
              const SizedBox(height: 10),
              for (final c in k.cubuklar)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(children: [
                    Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(color: c.$4 ?? k.renk, borderRadius: BorderRadius.circular(5)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(c.$1,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800, height: 1.2))),
                    const SizedBox(width: 10),
                    Text(c.$3,
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
                  ]),
                ),
            ]),
          ),
        if (!k.serit && k.cubuklar.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(children: [
              for (final c in k.cubuklar)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    SizedBox(
                        width: 118,
                        child: Text(c.$1,
                            style: const TextStyle(color: Color(0xFFDDE2FF), fontSize: 13, fontWeight: FontWeight.w800))),
                    Expanded(
                      child: Container(
                        height: 12,
                        decoration: BoxDecoration(
                            color: const Color(0x14FFFFFF), borderRadius: BorderRadius.circular(6)),
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: c.$2.clamp(0.02, 1.0),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              gradient: LinearGradient(colors: [
                                c.$4 ?? k.renk,
                                Color.lerp(c.$4 ?? k.renk, Colors.white, 0.25)!,
                              ]),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(
                        width: 92,
                        child: Text(c.$3,
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900))),
                  ]),
                ),
            ]),
          ),
        for (final s in k.satirlar)
          InkWell(
            onTap: s.url == null ? null : () => _ac(s.url),
            child: Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (s.etiket != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: s.etiket == 'Resmi kaynak'
                              ? const Color(0x332EE6A6)
                              : (s.etiket == 'Yetkili açıklaması' ? const Color(0x33FFC94D) : const Color(0x22FFFFFF)),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(s.etiket!,
                            style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                                color: s.etiket == 'Resmi kaynak'
                                    ? const Color(0xFF2EE6A6)
                                    : (s.etiket == 'Yetkili açıklaması' ? const Color(0xFFFFC94D) : const Color(0xFFA3AAD6)))),
                      ),
                    Text(s.metin,
                        style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800, height: 1.25)),
                    if (s.alt != null && s.alt!.isNotEmpty)
                      Text(s.alt!,
                          style: const TextStyle(color: Color(0xFF9AA3C7), fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ]),
                ),
                if (s.url != null)
                  const Padding(
                    padding: EdgeInsets.only(left: 6, top: 2),
                    child: Icon(Icons.open_in_new_rounded, color: Color(0xFF6F78A8), size: 16),
                  ),
              ]),
            ),
          ),
      ]),
    );
    return k.url == null
        ? govde
        : GestureDetector(onTap: () => _ac(k.url), child: govde);
  }
}

/// Küçük gidişat çizgisi: değerler kendi en az / en çok aralığında çizilir, altı hafif dolgulu.
class _EgriRessam extends CustomPainter {
  final List<int> d;
  final Color renk;
  _EgriRessam(this.d, this.renk);
  @override
  void paint(Canvas c, Size z) {
    final enAz = d.reduce(math.min).toDouble(), enCok = d.reduce(math.max).toDouble();
    final ara = enCok - enAz == 0 ? 1.0 : enCok - enAz;
    Offset p(int i) => Offset(i * z.width / (d.length - 1), 6 + (1 - (d[i] - enAz) / ara) * (z.height - 12));
    final yol = Path()..moveTo(p(0).dx, p(0).dy);
    for (var i = 1; i < d.length; i++) {
      yol.lineTo(p(i).dx, p(i).dy);
    }
    final dolgu = Path.from(yol)
      ..lineTo(z.width, z.height)
      ..lineTo(0, z.height)
      ..close();
    c.drawPath(
        dolgu,
        Paint()
          ..shader = LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [renk.withValues(alpha: 0.35), renk.withValues(alpha: 0.0)])
              .createShader(Offset.zero & z));
    c.drawPath(
        yol,
        Paint()
          ..color = renk
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round);
    c.drawCircle(p(d.length - 1), 4.5, Paint()..color = renk);
  }

  @override
  bool shouldRepaint(covariant _EgriRessam o) => o.d != d || o.renk != renk;
}
