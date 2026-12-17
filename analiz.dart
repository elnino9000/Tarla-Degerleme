// =====================================================================================
// DEĞİŞMEZ KURAL (kullanıcının isteği):
//  * Uygulama asla öngöremez, tahmin yürütemez. Eğim dışında hiçbir veriyi kendince yorumlayamaz.
//  * Çevrede ev / yapı görünmesi imar olduğu anlamına gelmez (evler kaçak olabilir);
//    köy içi, köy civarı, imarlı gibi hükümler resmi kaynakla teyit edilmeden yazılmaz.
//  * Sorgulanmamış, teyit edilmemiş hiçbir bilgi gösterilmez. Bilgi yoksa "bilgi yok" yazılır.
//  * Veriler kaynağından geldiği gibi gösterilir, kaynağı belirtilir; kendi kuralımızla elenmez.
// =====================================================================================
// Parsel çevre analizi.
// Kaynaklar: Tapu Kadastro koordinat sorgusu (kadastro yolu, yapıların tapu niteliği),
// OpenStreetMap / Overpass (yollar, yerleşimler, yapılar, tesisler),
// OSRM (araçla mesafe), Google veya OpenTopoData (yükseklik).
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'dart:io';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import 'vektor.dart';
import 'bolge.dart';
import 'yedek.dart';
import 'package:path_provider/path_provider.dart';
import 'package:latlong2/latlong.dart';

// ---------------------------------------------------------------- yardımcı
String trKucuk(String s) =>
    s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase().trim();

/// Türkçe harfsiz yazım (kalıcı denetim, 41. madde): kayıtlarda "Saglık Ocagı", "Saglik Evi" gibi yazımlar çok;
/// ad kuralları hem Türkçe hem harfsiz biçimde eşleştirilir. ç→c ğ→g ı→i ö→o ş→s ü→u (küçük harfe çevirerek).
/// Adın yabancı dilde (İngilizce) olduğu açıkça belli mi: Türkçe yer adlarında geçmeyen genel İngilizce sözcükler.
bool yabanciAd(String s) => RegExp(
        r'\b(the|of|baths?|beach|ancient|theat(er|re)|temple|church|castle|ruins?|tomb|museum|bridge|gate|wall|'
        r'harbou?r|hill|lake|river|road|street|park|tower|city|village|site|house|old|new|roman|byzantine|greek)\b',
        caseSensitive: false)
    .hasMatch(s);

String trHarfsiz(String s) {
  const m = {'ç': 'c', 'ğ': 'g', 'ı': 'i', 'ö': 'o', 'ş': 's', 'ü': 'u', 'â': 'a', 'î': 'i', 'û': 'u'};
  final k = trKucuk(s);
  final b = StringBuffer();
  for (final r in k.runes) {
    final c = String.fromCharCode(r);
    b.write(m[c] ?? c);
  }
  return b.toString();
}

/// Su adlarında harita kaydındaki yazım hatası düzeltilir ("Baraji" → "Barajı") ve kullanıcı isteğiyle
/// barajın göl kısmı "X Barajı Gölü" değil "X Barajı" diye yazılır. Ad başka türlü değiştirilmez.
String suAdiDuzelt(String ad) => ad
    .replaceAll(RegExp(r'Baraji(?![a-zçğıöşü])'), 'Barajı')
    .replaceAll(RegExp(r'Baraj[ıi]?\s+G[öo]l[üu]\s*$'), 'Barajı');

/// "Kocabaş Mahallesi", "KOCABAŞ KÖYÜ" → "kocabaş"
String adSade(String s) {
  var t = trKucuk(s).replaceAll(RegExp(r'\s*\([^)]*\)\s*'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  for (final ek in [' mahallesi', ' mah.', ' köyü', ' mh.', ' mh', ' köy']) {
    if (t.endsWith(ek)) t = t.substring(0, t.length - ek.length);
  }
  return t.trim();
}

/// Adın parantez içindeki ikinci hâli ("Gümüşkavak(Kababeledan)" → "kababeledan"), yoksa null.
String? adParantez(String s) {
  final p = RegExp(r'\(([^)]+)\)').firstMatch(s)?.group(1);
  return p == null ? null : adSade(p);
}

List<List<LatLng>> halkalar(dynamic geometri) {
  if (geometri is! Map) return [];
  final tip = geometri['type'];
  final coords = geometri['coordinates'];
  List<LatLng> halka(List h) => h
      .whereType<List>()
      .where((p) => p.length >= 2)
      .map((p) => LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()))
      .toList();
  if (tip == 'Polygon' && coords is List && coords.isNotEmpty) {
    return [halka(coords.first as List)];
  }
  if (tip == 'MultiPolygon' && coords is List) {
    return coords
        .whereType<List>()
        .where((poly) => poly.isNotEmpty)
        .map((poly) => halka(poly.first as List))
        .toList();
  }
  return [];
}

double halkaAlani(List<List<LatLng>> rings) {
  final tum = rings.expand((r) => r).toList();
  if (tum.length < 3) return 0;
  final y = Yerel(tum.first.latitude, tum.first.longitude);
  double alan = 0;
  for (final r in rings) {
    final pts = r.map(y.p).toList();
    double a = 0;
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i], q = pts[(i + 1) % pts.length];
      a += p.x * q.y - q.x * p.y;
    }
    alan += a.abs() / 2;
  }
  return alan;
}

/// Delikli ve çok parçalı parselin alanı (m²): her parçanın dış halkası eksi iç halkaları (delikler).
/// (Dışarıdan inceleme, 17 Aralık 2026: `halkalar` yalnızca dış halkayı aldığı için delikli parselde yedek alan
/// hesabı büyük çıkabilirdi. Ekranda önce tapudaki resmî alan yazılır; bu hesap yalnızca yedektir.)
double geometriAlani(dynamic geometri) {
  if (geometri is! Map) return 0;
  final tip = geometri['type'];
  final coords = geometri['coordinates'];
  final List polys = tip == 'Polygon' ? [coords] : tip == 'MultiPolygon' && coords is List ? coords : const [];
  List<LatLng> halka(List h) => h
      .whereType<List>()
      .where((p) => p.length >= 2)
      .map((p) => LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()))
      .toList();
  double toplam = 0;
  for (final poly in polys.whereType<List>()) {
    final rs = poly.whereType<List>().map(halka).where((r) => r.length >= 3).toList();
    if (rs.isEmpty) continue;
    var a = halkaAlani([rs.first]);
    for (final ic in rs.skip(1)) {
      a -= halkaAlani([ic]);
    }
    if (a > 0) toplam += a;
  }
  return toplam;
}

class XY {
  final double x, y;
  const XY(this.x, this.y);
  XY operator +(XY o) => XY(x + o.x, y + o.y);
  XY operator -(XY o) => XY(x - o.x, y - o.y);
  XY operator *(double k) => XY(x * k, y * k);
  double get boy => math.sqrt(x * x + y * y);
}

class Yerel {
  final double lat0, lon0, kx, ky;
  Yerel(this.lat0, this.lon0)
      : kx = 111320.0 * math.cos(lat0 * math.pi / 180),
        ky = 110574.0;
  XY xy(double lat, double lon) => XY((lon - lon0) * kx, (lat - lat0) * ky);
  XY p(LatLng l) => xy(l.latitude, l.longitude);
  LatLng geri(XY p) => LatLng(lat0 + p.y / ky, lon0 + p.x / kx);
}

XY izdusum(XY p, XY a, XY b) {
  final d = b - a;
  final l2 = d.x * d.x + d.y * d.y;
  if (l2 < 1e-9) return a;
  var t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / l2;
  t = t.clamp(0.0, 1.0);
  return a + d * t;
}

bool icinde(XY p, List<XY> poly) {
  var ic = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i], b = poly[j];
    if ((a.y > p.y) != (b.y > p.y) &&
        p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) {
      ic = !ic;
    }
  }
  return ic;
}

bool parselIcinde(XY p, List<List<XY>> parsel) =>
    parsel.any((poly) => poly.length >= 3 && icinde(p, poly));

double noktaParsel(XY p, List<List<XY>> parsel) {
  if (parselIcinde(p, parsel)) return 0;
  var enKucuk = double.infinity;
  for (final poly in parsel) {
    for (var i = 0; i < poly.length; i++) {
      final q = izdusum(p, poly[i], poly[(i + 1) % poly.length]);
      enKucuk = math.min(enKucuk, (p - q).boy);
    }
  }
  return enKucuk;
}

/// Çizginin parsele en yakın noktası ve mesafesi.
(double, XY) cizgiParsel(List<XY> cizgi, List<List<XY>> parsel) {
  var enKucuk = double.infinity;
  var nokta = cizgi.first;
  for (final p in cizgi) {
    final d = noktaParsel(p, parsel);
    if (d < enKucuk) {
      enKucuk = d;
      nokta = p;
    }
    if (d == 0) return (0.0, p);
  }
  for (final poly in parsel) {
    for (final q in poly) {
      for (var i = 0; i + 1 < cizgi.length; i++) {
        final r = izdusum(q, cizgi[i], cizgi[i + 1]);
        final d = (q - r).boy;
        if (d < enKucuk) {
          enKucuk = d;
          nokta = r;
        }
      }
    }
  }
  return (enKucuk, nokta);
}

/// İki parselin sınırları arasındaki en kısa mesafe (bitişikse ~0).
double parselParsel(List<List<XY>> a, List<List<XY>> b) {
  var m = double.infinity;
  for (final p in a.expand((e) => e)) {
    m = math.min(m, noktaParsel(p, b));
  }
  for (final q in b.expand((e) => e)) {
    m = math.min(m, noktaParsel(q, a));
  }
  return m;
}

/// Tapu niteliğini gruba ayırır: yapi, orman, kamu, tarim, diger.
/// Tapuda yapı bulunan / yapı yapılabilecek nitelikler (kullanıcının kararı).
/// Yalnızca tapudaki nitelik yazısına bakılır; haritadaki bina ya da çevre yorumlanmaz.
final _imarNitelikRe = RegExp(r'(^|[^a-zçğıöşü])(arsa|ev|evi|evler|bina|kargir|ahşap|konut|hane|depo|ahır|ağıl|'
    r'dam|damı|samanlık|ambar|müştemilat|dükkan|dükkân|mağaza|işyeri|atölye|fabrika|imalathane|kümes|'
    r'avlu|lojman|apartman|tesis|değirmen|fırın)');
bool imarNiteligi(dynamic n) => _imarNitelikRe.hasMatch(trKucuk('${n ?? ''}'));

String nitelikGrubu(String n) {
  final t = trKucuk(n);
  if (t.isEmpty) return 'diger';
  if (t.contains('orman')) return 'orman';
  const yapi = ['ev', 'ahır', 'bina', 'depo', 'samanlık', 'kargir', 'ahşap', 'fabrika',
    'dükkan', 'arsa', 'avlu', 'ağıl', 'kümes', 'okul', 'cami', 'işyeri', 'atölye', 'tesis'];
  if (imarNiteligi(t) || yapi.any((k) => RegExp('(^|[^a-zçğıöşü])$k').hasMatch(t))) return 'yapi';
  if (['mera', 'hazine', 'yol', 'dere', 'harman', 'çayırlık'].any((k) => t.contains(k))) {
    return 'kamu';
  }
  if (['tarla', 'bağ', 'bahçe', 'zeytin', 'fındık', 'çayır', 'fidan', 'sebze']
      .any((k) => t.contains(k))) {
    return 'tarim';
  }
  return 'diger';
}

/// Alanın (orman vb.) parsele uzaklığı; iç içeyse 0.
double alanParsel(List<XY> alan, List<List<XY>> parsel) {
  for (final poly in parsel) {
    for (final q in poly) {
      if (icinde(q, alan)) return 0;
    }
  }
  final (d, _) = cizgiParsel([...alan, alan.first], parsel);
  return d;
}

// ---------------------------------------------------------------- Tapu Kadastro koordinat sorgusu
enum Yoklama { parsel, bos, bilinmiyor }

class YoklamaSonucu {
  final Yoklama durum;
  final Map<String, dynamic> ozellik;
  final int kod;
  final String not;
  final dynamic geometri;
  YoklamaSonucu(this.durum,
      [this.ozellik = const {}, this.kod = 0, this.not = '', this.geometri]);
  String get nitelik => (ozellik['nitelik'] ?? '').toString();
  String get adaParsel => '${ozellik['adaNo'] ?? ''}/${ozellik['parselNo'] ?? ''}';
  Map<String, dynamic> kisa() => {
        'd': durum.name,
        'kod': kod,
        if (durum == Yoklama.parsel) 'p': adaParsel,
        if (durum == Yoklama.parsel) 'n': nitelik,
        if (not.isNotEmpty) 'not': not,
      };
}

class TkgmNokta {
  // iki tapu sunucusu: ilki yanıt vermezse ikincisi
  static const _adresler = [
    'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/parsel/',
    'https://cbsservis.tkgm.gov.tr/megsiswebapi.v3/api/parsel/',
  ];
  static const _basliklar = {
    'Accept': 'application/json, text/plain, */*',
    'Origin': 'https://parselsorgu.tkgm.gov.tr',
    'Referer': 'https://parselsorgu.tkgm.gov.tr/',
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36',
  };
  static DateTime _son = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<void> _kuyruk = Future.value();
  static int _ardArdaYanitsiz = 0;
  static DateTime _yanitsizZaman = DateTime.fromMillisecondsSinceEpoch(0);
  static int sorguSayisi = 0;

  /// Hangi adımın kaç tapu sorgusu harcadığı (yalnızca teşhis/ölçüm içindir, uygulamada gösterilmez).
  /// Paralel çalışan adımlar Zone değeriyle (#tkgmAsama), sıralı adımlar bu alanla etiketlenir.
  static String asama = 'diger';
  static final Map<String, int> asamaSayac = {};
  static void _say(String a) => asamaSayac[a] = (asamaSayac[a] ?? 0) + 1;

  /// Tapu Kadastro günlük sorgu limiti doldu: bu oturumda başka sorgu gönderilmez.
  static bool limitDoldu = false;

  /// Ön bakış: parselin kendisi dışında Tapu Kadastro'ya hiç soru gönderilmez (günlük hak harcanmaz).
  static bool onBakis = false;

  /// Ön bakışta yalnızca en yakın yolların kadastro durumu için kullanılabilecek sorgu hakkı.
  static int onBakisHak = 0;

  /// Bir analizde Tapu Kadastro'ya gidebilecek en çok nokta sorgusu (önbellekten gelenler sayılmaz).
  static const int butce = 45;

  // nokta sonuçları yalnızca o analiz süresince bellekte tutulur (aynı analizde aynı nokta iki kez sorulmaz);
  // cihazda saklanmaz, her analiz taze sorgu yapar. Eski sürümün sakladığı dosya silinir.
  static Map<String, dynamic>? _onbellek;
  static bool _eskiDosyaSilindi = false;
  static Future<void> _onbellekYukle() async {
    _onbellek ??= <String, dynamic>{};
    if (_eskiDosyaSilindi) return;
    _eskiDosyaSilindi = true;
    try {
      final f = File('${(await getApplicationSupportDirectory()).path}/tkgm_nokta_onbellek.json');
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  static void _onbellekYaz() {}

  // Bu analizde Tapu Kadastro'dan gelen parseller (sınırları dahil, delikli parseller de).
  // Yeni nokta bunlardan birinin İÇİNDE ve sınırına en az 3 m uzaktaysa cevap kesin olarak
  // aynıdır: Tapu Kadastro'ya tekrar sorulmaz (günlük hak boşa harcanmaz). Sınıra yakın
  // ya da emin olunamayan her noktada yine Tapu Kadastro'ya sorulur.
  static final List<(List<List<LatLng>>, YoklamaSonucu)> _bilinenler = [];

  static List<List<LatLng>> _tumHalkalar(dynamic g) {
    final l = <List<LatLng>>[];
    if (g is! Map) return l;
    void poligon(dynamic poly) {
      if (poly is! List) return;
      for (final h in poly) {
        if (h is! List) continue;
        final r = <LatLng>[
          for (final p in h)
            if (p is List && p.length >= 2) LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble())
        ];
        if (r.length >= 3) l.add(r);
      }
    }

    if (g['type'] == 'Polygon') poligon(g['coordinates']);
    if (g['type'] == 'MultiPolygon' && g['coordinates'] is List) {
      for (final poly in g['coordinates'] as List) {
        poligon(poly);
      }
    }
    return l;
  }

  static YoklamaSonucu? _bilinenden(LatLng p) {
    final kx = 111320.0 * math.cos(p.latitude * math.pi / 180), ky = 110574.0;
    for (final (halkalar, sonuc) in _bilinenler) {
      var icinde = false;
      var enYakin = double.infinity;
      for (final h in halkalar) {
        for (var i = 0, j = h.length - 1; i < h.length; j = i++) {
          final ax = (h[j].longitude - p.longitude) * kx, ay = (h[j].latitude - p.latitude) * ky;
          final bx = (h[i].longitude - p.longitude) * kx, by = (h[i].latitude - p.latitude) * ky;
          // çift-tek kuralı: delikler (içindeki başka parseller) dışarıda sayılır
          if ((ay > 0) != (by > 0) && 0 < ax + (bx - ax) * (0 - ay) / (by - ay)) icinde = !icinde;
          final dx = bx - ax, dy = by - ay;
          final uz = dx * dx + dy * dy;
          final t = uz == 0 ? 0.0 : (-(ax * dx + ay * dy) / uz).clamp(0.0, 1.0);
          final px = ax + t * dx, py = ay + t * dy;
          enYakin = math.min(enYakin, math.sqrt(px * px + py * py));
        }
      }
      if (icinde && enYakin >= 3) return sonuc;
    }
    return null;
  }

  /// Bu analizde Tapu Kadastro'nun "burada parsel yok" dediği noktalar (tekrar sorulmadan kullanılır).
  static List<LatLng> bilinenBoslar() {
    final l = <LatLng>[];
    for (final e in (_onbellek ?? const <String, dynamic>{}).entries) {
      final v = e.value;
      if (v is! Map || v['d'] != 'bos') continue;
      final p = e.key.split(',');
      if (p.length != 2) continue;
      final a = double.tryParse(p[0]), o = double.tryParse(p[1]);
      if (a != null && o != null) l.add(LatLng(a, o));
    }
    return l;
  }

  static String _anahtar(LatLng p) => '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}';

  /// Sonuç sayfası kapanınca true: kalan tapu sorguları gönderilmez (ana ekrandaki
  /// il/ilçe/mahalle listeleri Tapu Kadastro'da sıraya girip yavaşlamasın).
  static bool durdu = false;

  /// Yeni analiz başında sayaçları sıfırla.
  static void sifirla() {
    // her yeni analizde limit yeniden denenir (ör. mobil veriye geçildiyse)
    limitDoldu = false;
    _ardArdaYanitsiz = 0;
    sorguSayisi = 0;
    durdu = false;
    _onbellek = null;
    _bilinenler.clear();
    asama = 'diger';
    asamaSayac.clear();
  }

  /// Sorgular sıraya girer; aynı anda tek sorgu, aralarında kısa bekleme.
  static Future<YoklamaSonucu> sor(LatLng p) {
    final et = (Zone.current[#tkgmAsama] as String?) ?? asama;
    final onceki = _kuyruk;
    final bitti = Completer<void>();
    _kuyruk = bitti.future;
    return () async {
      await onceki;
      try {
        if (durdu) return YoklamaSonucu(Yoklama.bilinmiyor, const {}, 0, 'durduruldu');
        if (onBakis) {
          if (et != 'yol' || onBakisHak <= 0) return YoklamaSonucu(Yoklama.bilinmiyor, const {}, 0, 'ön bakış');
          onBakisHak--;
        }
        await _onbellekYukle();
        final k = _anahtar(p);
        final o = _onbellek![k];
        if (o is Map) {
          _say('$et~tekrar');
          return YoklamaSonucu(Yoklama.values.byName('${o['d']}'),
              Map<String, dynamic>.from(o['o'] ?? const {}), 200, '', o['g']);
        }
        final b = _bilinenden(p);
        if (b != null) {
          _say('$et~bilinen');
          return b;
        }
        if (limitDoldu) return YoklamaSonucu(Yoklama.bilinmiyor, const {}, 0, 'limit doldu');
        if (sorguSayisi >= butce) return YoklamaSonucu(Yoklama.bilinmiyor, const {}, 0, 'sorgu sınırı');
        _say(et);
        final r = await _sor(p);
        if (r.durum == Yoklama.parsel && r.geometri != null) {
          final h = _tumHalkalar(r.geometri);
          if (h.isNotEmpty) _bilinenler.add((h, r));
        }
        if (r.durum != Yoklama.bilinmiyor) {
          _onbellek![k] = {
            'd': r.durum.name,
            if (r.ozellik.isNotEmpty) 'o': r.ozellik,
            if (r.geometri != null) 'g': r.geometri,
          };
          _onbellekYaz();
        }
        return r;
      } finally {
        bitti.complete();
      }
    }();
  }

  static Future<YoklamaSonucu> _sor(LatLng p) async {
    // sunucu art arda 3 kez yanıt vermediyse beklemeden geç
    // sunucu art arda 3 kez yanıt vermediyse 20 sn dinlenir, sonra yeniden dener (analizin geri kalanı boşa gitmesin)
    if (_ardArdaYanitsiz >= 3) {
      if (DateTime.now().difference(_yanitsizZaman) < const Duration(seconds: 20)) {
        return YoklamaSonucu(Yoklama.bilinmiyor, const {}, 0, 'atlandı');
      }
      _ardArdaYanitsiz = 2;
    }
    final sonuc = await _sorGercek(p);
    _ardArdaYanitsiz = sonuc.durum == Yoklama.bilinmiyor ? _ardArdaYanitsiz + 1 : 0;
    if (_ardArdaYanitsiz >= 3) _yanitsizZaman = DateTime.now();
    return sonuc;
  }

  static Future<YoklamaSonucu> _sorGercek(LatLng p) async {
    sorguSayisi++;
    var kod = 0;
    var not = '';
    for (var deneme = 0; deneme < 2; deneme++) {
      final gecen = DateTime.now().difference(_son);
      const aralik = Duration(milliseconds: 700);
      if (gecen < aralik) await Future.delayed(aralik - gecen);
      _son = DateTime.now();
      try {
        final r = await http
            .get(
                Uri.parse(
                    '${_adresler[deneme % 2]}${p.latitude.toStringAsFixed(7)}/${p.longitude.toStringAsFixed(7)}/'),
                headers: _basliklar)
            .timeout(const Duration(seconds: 12));
        kod = r.statusCode;
        final govde = utf8.decode(r.bodyBytes, allowMalformed: true);
        not = govde.length > 120 ? govde.substring(0, 120) : govde;
        if (trKucuk(govde).contains('limit')) {
          limitDoldu = true;
          return YoklamaSonucu(Yoklama.bilinmiyor, const {}, kod, 'Tapu Kadastro günlük sorgu limiti doldu');
        }
        if (kod == 429 || kod >= 500) {
          if (deneme == 0) await Future.delayed(const Duration(seconds: 2));
          continue;
        }
        if (kod == 200) {
          if (govde.trim().isEmpty) return YoklamaSonucu(Yoklama.bos, const {}, kod, not);
          dynamic j;
          try {
            j = jsonDecode(govde);
          } catch (_) {
            // JSON olmayan yanıt (hata sayfası vb.) "parsel yok" sayılmaz
            return YoklamaSonucu(Yoklama.bilinmiyor, const {}, kod, not);
          }
          if (j is Map && j['type'] == 'Feature' && j['properties'] is Map) {
            return YoklamaSonucu(Yoklama.parsel,
                Map<String, dynamic>.from(j['properties']), kod, '', j['geometry']);
          }
          return YoklamaSonucu(Yoklama.bos, const {}, kod, not);
        }
        // yalnızca "bulunamadı" yanıtları parsel yok demektir; erişim / yetki hataları bilinmiyor
        if (kod == 404 || kod == 204 || kod == 400) return YoklamaSonucu(Yoklama.bos, const {}, kod, not);
        return YoklamaSonucu(Yoklama.bilinmiyor, const {}, kod, not);
      } catch (e) {
        not = e.toString();
      }
    }
    return YoklamaSonucu(Yoklama.bilinmiyor, const {}, kod, not);
  }
}

// ---------------------------------------------------------------- analiz
typedef DurumBildir = void Function(String);

class _Yol {
  final Map<String, dynamic> tags;
  final List<XY> cizgi;
  final double m;
  final XY yakin;
  _Yol(this.tags, this.cizgi, this.m, this.yakin);
}

class _Kenar {
  final double uzunluk;
  final XY orta;
  final YoklamaSonucu? sonuc;
  final XY a, b;
  _Kenar(this.uzunluk, this.orta, this.sonuc, this.a, this.b);
}

/// Tapuda niteliği yol olan parsel (kadastro yolu tescilli parsel olarak da kayıtlı olabilir)
bool yolNiteligi(String n) => RegExp(r'(^|[^a-zçğıöşü])yol(u|lar)?($|[^a-zçğıöşü])').hasMatch(trKucuk(n));
bool dereNiteligi(String n) => RegExp(r'(^|[^a-zçğıöşü])(dere|çay|ark|kanal)($|[^a-zçğıöşü])').hasMatch(trKucuk(n));

class _TkgmSonuc {
  final bool calisti;
  final List<_Kenar> kenarlar;
  final Map<String, Map<String, dynamic>> komsular;
  _TkgmSonuc(this.calisti, this.kenarlar, this.komsular);
}

class _Yapi {
  final Map<String, dynamic> tags;
  final XY merkez;
  final double m;
  _Yapi(this.tags, this.merkez, this.m);
}

class Analiz {
  // Musakça kontrolü (Aralık 2026): kumi / private.coffee veritabanı hatası, mail.ru 504 veriyordu; sorgular tek
  // sunucuda sıra bekleyip süre doluyordu. Hızlı ve çalışan beşinci sunucu eklendi (overpass.openstreetmap.fr).
  // 14 Aralık 2026: overpass.openstreetmap.fr artık yalnızca izin verilmiş kullanıcılara açık ("only available to
  // white-listed usages") → sıranın sonuna alındı; harita bilgisi için Overture ve OpenFreeMap eşit ortaktır.
  static const _overpass = [
    'https://overpass-api.de/api/interpreter',
    'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
    'https://overpass.kumi.systems/api/interpreter',
    'https://overpass.private.coffee/api/interpreter',
    'https://overpass.openstreetmap.fr/api/interpreter',
  ];
  static const _asfaltTur = {
    'motorway', 'trunk', 'primary', 'secondary', 'tertiary',
    'motorway_link', 'trunk_link', 'primary_link', 'secondary_link',
    'tertiary_link',
  };
  static const _kaplamali = {'asphalt', 'paved', 'concrete', 'paving_stones', 'sett'};
  static const _toprak = {
    'unpaved', 'gravel', 'dirt', 'ground', 'compacted', 'fine_gravel',
    'earth', 'mud', 'sand', 'grass', 'pebblestone'
  };

  /// Yolu sade Türkçeyle adlandırır.
  static String yolTuru(Map<String, dynamic> t) {
    final hw = (t['highway'] ?? '').toString();
    final yuzey = (t['surface'] ?? '').toString();
    if (_toprak.contains(yuzey)) return 'Toprak / stabilize yol';
    if (hw == 'motorway' || hw == 'motorway_link') return 'Otoyol';
    if (hw == 'trunk' || hw == 'trunk_link') return 'Devlet yolu (asfalt)';
    if (hw == 'primary' || hw == 'primary_link') return 'Ana yol (asfalt)';
    if (hw == 'secondary' || hw == 'secondary_link') return 'İl yolu (asfalt)';
    if (hw == 'tertiary' || hw == 'tertiary_link') return 'Asfalt yol';
    if (_kaplamali.contains(yuzey)) return 'Asfalt / beton yol';
    if (hw == 'track') return 'Toprak / tarla yolu';
    if (hw == 'unclassified' || hw == 'residential' || hw == 'living_street') {
      return 'Köy yolu';
    }
    return 'Toprak / stabilize yol';
  }

  static bool asfaltMi(Map<String, dynamic> t) {
    final hw = (t['highway'] ?? '').toString();
    final yuzey = (t['surface'] ?? '').toString();
    if (_toprak.contains(yuzey)) return false;
    return _asfaltTur.contains(hw) || _kaplamali.contains(yuzey);
  }

  /// Fabrika / sanayi kaydında ne üretildiği (haritadaki industrial / product / craft kaydının Türkçesi)
  static String? _uretim(Map t) {
    const ad = {
      'factory': 'fabrika', 'brickyard': 'tuğla fabrikası', 'brick': 'tuğla', 'concrete_plant': 'beton santrali',
      'cement': 'çimento', 'sawmill': 'kereste / ağaç işleme', 'wood': 'ağaç işleme', 'furniture': 'mobilya',
      'slaughterhouse': 'mezbaha', 'mine': 'maden', 'quarry': 'taş ocağı', 'oil': 'petrol', 'refinery': 'rafineri',
      'scrap_yard': 'hurdalık', 'food': 'gıda', 'food_industry': 'gıda', 'bakery': 'fırın / unlu mamul',
      'dairy': 'süt ürünleri', 'milk': 'süt ürünleri', 'textile': 'tekstil', 'clothes': 'hazır giyim',
      'metal_processing': 'metal işleme', 'metal': 'metal', 'steelmaking': 'demir çelik', 'steel': 'çelik',
      'chemical': 'kimya', 'ceramics': 'seramik', 'ceramic': 'seramik', 'glass': 'cam', 'aggregate': 'kum / çakıl',
      'gravel': 'kum / çakıl', 'asphalt_plant': 'asfalt plenti', 'asphalt': 'asfalt', 'recycling': 'geri dönüşüm',
      'shipyard': 'tersane', 'distributor': 'dağıtım deposu', 'warehouse': 'depo', 'logistics': 'lojistik',
      'feed': 'yem', 'flour': 'un', 'olive_oil': 'zeytinyağı', 'wine': 'şarap', 'winery': 'şarap',
      'marble': 'mermer', 'plastic': 'plastik', 'paper': 'kâğıt', 'automotive': 'otomotiv', 'electronics': 'elektronik',
      'machinery': 'makine', 'pharmaceutical': 'ilaç', 'fertilizer': 'gübre', 'sugar': 'şeker', 'tea': 'çay',
      'tobacco': 'tütün', 'leather': 'deri', 'poultry': 'tavukçuluk', 'chicken': 'tavukçuluk', 'egg': 'yumurta',
      'meat': 'et', 'fish': 'balık', 'water': 'su', 'beverage': 'içecek', 'mining': 'madencilik', 'boron': 'bor',
      'power_plant': 'enerji', 'gas': 'gaz', 'kiln': 'fırın', 'tile': 'kiremit / karo', 'stone': 'taş işleme',
    };
    for (final k in ['product', 'industrial', 'craft', 'works']) {
      final v = '${t[k] ?? ''}'.toLowerCase().trim();
      if (v.isEmpty || v == 'yes') continue;
      final parcalar = v.split(RegExp(r'[;,]')).map((x) => x.trim()).where((x) => x.isNotEmpty);
      final tr = [for (final x in parcalar) if (ad[x] != null) ad[x]!];
      if (tr.isNotEmpty && !(tr.length == 1 && tr.first == 'fabrika')) return tr.toSet().join(', ');
    }
    // Overture kaydının türü (ör. "textile_mill", "dairy_manufacturer"): sözcüklerinden üretim
    final ot = '${t['overture_tur'] ?? ''}'.toLowerCase();
    if (ot.isNotEmpty) {
      final tr = [for (final x in ot.split(RegExp(r'[_\s]+'))) if (ad[x] != null && ad[x] != 'fabrika') ad[x]!];
      if (tr.isNotEmpty) return tr.toSet().join(', ');
    }
    return null;
  }

  static String yapiTuru(Map<String, dynamic> t) {
    final b = (t['building'] ?? '').toString();
    switch (b) {
      case 'house':
      case 'detached':
      case 'semidetached_house':
      case 'residential':
      case 'apartments':
        return 'Ev';
      case 'farm':
      case 'farmhouse':
        return 'Çiftlik evi';
      case 'barn':
      case 'cowshed':
      case 'stable':
      case 'sty':
      case 'farm_auxiliary':
        return 'Ahır / hayvan barınağı';
      case 'greenhouse':
        return 'Sera';
      case 'industrial':
      case 'manufacture':
        return 'Fabrika / sanayi yapısı';
      case 'warehouse':
        return 'Depo';
      case 'container':
        return 'Konteyner';
      case 'static_caravan':
        return 'Prefabrik / karavan';
      case 'shed':
      case 'hut':
      case 'cabin':
        return 'Baraka / kulübe';
      case 'construction':
        return 'İnşaat';
      case 'ruins':
        return 'Yıkık yapı';
    }
    return '';
  }

  static Future<Map<String, dynamic>> calistir({
    required List<List<LatLng>> rings,
    required String ilAd,
    required String ilceAd,
    required String mahalleAd,
    required String ada,
    required String parselNo,
    List<String> ilceAdlari = const [],
    List<String> ilAdlari = const [],
    List<Map<String, dynamic>> ozelYerler = const [],
    String? googleAnahtar,
    bool onBakis = false,
    DurumBildir? durum,
    void Function(Map<String, dynamic>)? ara,
    void Function(double)? ilerleme,
  }) async {
    final s = <String, dynamic>{
      'surum': 44,
      'zaman': DateTime.now().toIso8601String(),
      'hatalar': <String>[],
    };
    final teshis = <String, dynamic>{};
    s['teshis'] = teshis;
    void hata(String h) => (s['hatalar'] as List).add(h);
    void yayinla() => ara?.call(Map<String, dynamic>.from(s));
    final tum = rings.expand((r) => r).toList();
    if (tum.length < 3) {
      hata('Parsel çizimi yok, analiz yapılamadı.');
      return s;
    }
    final lat0 = tum.map((p) => p.latitude).reduce((a, b) => a + b) / tum.length;
    final lon0 = tum.map((p) => p.longitude).reduce((a, b) => a + b) / tum.length;
    teshis['merkez'] = [lat0, lon0];
    final y = Yerel(lat0, lon0);
    final parsel = rings.map((r) {
      final l = r.map(y.p).toList();
      if (l.length > 1 && (l.first - l.last).boy < 0.01) l.removeLast();
      return l;
    }).toList();
    bool kendisi(YoklamaSonucu r) =>
        r.durum == Yoklama.parsel &&
        '${r.ozellik['adaNo']}' == ada &&
        '${r.ozellik['parselNo']}' == parselNo;

    TkgmNokta.sifirla();
    TkgmNokta.onBakis = onBakis;
    TkgmNokta.onBakisHak = onBakis ? 3 : 0;
    if (onBakis) s['onBakis'] = true;
    final saat = Stopwatch()..start();
    final sureler = <String, int>{};
    s['sureler'] = sureler;
    // ilerleme: gerçekten biten işlerin oranı + harcanan tapu sorgusu oranı (tahmini süre yok); geri gitmez
    const beklenen = {
      'harita', 'bolge', 'egim', 'tkgmKenarCevre', 'deger', 'onemliYerler', 'gecmisUydu', 'golDeniz',
      'merkezAdres', 'yakinIlceler', 'rota', 'cevreDuzeniPlani', 'nufusTuik', 'ilceNufus',
    };
    final biten = <String>{};
    var sonOran = 0.0;
    var tkBitti = false; // tapu aşaması bittiyse (ön bakışta hiç sorgu gerekmese de) payı tam sayılır
    void oranBildir() {
      if (ilerleme == null) return;
      final tkButce = onBakis ? 3 : TkgmNokta.butce;
      final tk = tkBitti ? 1.0 : (TkgmNokta.sorguSayisi / tkButce).clamp(0.0, 1.0);
      final o = ((biten.length + tk * 6) / (beklenen.length + 6)).clamp(0.0, 0.98);
      if (o > sonOran) {
        sonOran = o;
        ilerleme(o);
      }
    }

    final oranSaati = Timer.periodic(const Duration(milliseconds: 700), (_) => oranBildir());
    Future<T> olc<T>(String ad, Future<T> f) async {
      final bas = saat.elapsedMilliseconds;
      try {
        return await f;
      } finally {
        sureler[ad] = ((saat.elapsedMilliseconds - bas) / 1000).round();
        if (beklenen.contains(ad)) biten.add(ad);
        oranBildir();
      }
    }

    durum?.call('Veriler aynı anda alınıyor: harita, Tapu Kadastro, eğim...');

    // ---- aynı anda başlayan işler
    // sorgular sunucuya 40 sn süre veriyor: uygulama da cevabı en az o kadar bekler (önceden 15 sn'de kesiliyordu)
    // harita sunucuları hiç yanıt vermezse yedek: OpenFreeMap vektör karoları (aynı OpenStreetMap verisi)
    // karolar en baştan aynı anda indirilir: harita sunucuları pes ederse ayrıca beklenmez
    final fKaro = VektorKaro.ogeler(lat0, lon0).then<List<Map<String, dynamic>>?>((v) => v, onError: (Object e) {
      teshis['karoHata'] = '$e';
      return null;
    });
    // Overture altyapı (elektrik hatları, direkler, trafo, boru hattı): OpenFreeMap karolarında bunlar yok
    final fAltyapi = OvertureYer.altyapi(lat0, lon0, km: 2)
        .timeout(const Duration(seconds: 60))
        .then<List<Map<String, dynamic>>?>((v) => v, onError: (Object e) {
      teshis['overtureAltyapiHata'] = '$e';
      return null;
    });
    final fOsm = olc('harita', _overpassGetir(_sorgu(lat0, lon0), sn: 55).catchError((Object e) async {
      // harita sunucuları yanıt vermedi: OpenFreeMap (yollar, sular, köyler, arazi) + Overture (altyapı) BİRLİKTE
      final k = await fKaro;
      final o = await fAltyapi;
      if (k == null && o == null) throw e;
      teshis['haritaYedek'] = 'OpenFreeMap ${k?.length ?? '-'} + Overture altyapı ${o?.length ?? '-'} (harita sunucuları: $e)';
      return <dynamic>[...?k, ...?o];
    }));
    // merkezlere bağlı olmayan resmi sorgular da en baştan başlar (sırayla beklenmez)
    final fPlan = olc('cevreDuzeniPlani', _cevreDuzeniPlani(ilAd, lat0, lon0))
        .then<List<Map<String, dynamic>>?>((v) => v, onError: (Object e) {
      teshis['planHata'] = '$e';
      return null;
    });
    final fKoyTuik = olc('nufusTuik', _nufusTuik(ilAd, ilceAd, mahalleAd)).then<Map<String, dynamic>?>(
        (v) => v, onError: (Object e) {
      teshis['nufusTuikHata'] = '$e';
      return null;
    });
    final fIlceTuik = olc('ilceNufus', _ilceNufusTuik(ilAd, ilceAd)).then<Map<String, dynamic>?>(
        (v) => v, onError: (Object e) => null);
    final fBolge = olc('bolge', _overpassGetir(_bolgeSorgu(lat0, lon0), sn: 55));
    final fEgim = olc('egim', _egim(y, parsel, googleAnahtar));
    // erken biten ama sonra beklenen işlerin hatası "yakalanmamış hata" sayılmasın (hata beklenince yine gelir)
    for (final f in <Future>[fBolge, fEgim]) {
      f.then((_) {}, onError: (Object _) {});
    }
    final fTkgm = olc('tkgmKenarCevre',
        runZoned(() => _tkgmCevre(y, parsel, kendisi, teshis), zoneValues: {#tkgmAsama: 'kenarCevre'}));
    fTkgm.then((_) {}, onError: (Object _) {}).whenComplete(() {
      tkBitti = true;
      oranBildir();
    });
    final fDeger = olc('deger', _degerProjeleri(lat0, lon0)).then<Map<String, dynamic>>((v) => v,
        onError: (Object e) {
      hata('Bölgedeki projeler (OpenStreetMap) alınamadı: $e');
      return <String, dynamic>{'hata': true};
    });
    final fOnemli = olc('onemliYerler', _onemliYerler(lat0, lon0, googleAnahtar, ilAd)).then<List<Map<String, dynamic>>?>((v) => v,
        onError: (Object e) {
      hata('Yakındaki hizmet ve tesisler (OpenStreetMap) alınamadı: $e');
      return null;
    });
    // kullanıcı kararı (14 Aralık 2026): gece ışığı bulanıktı, yerine yine 2019–2026 gündüz uydu fotoğrafları
    final fGecmis = olc('gecmisUydu', _gecmisUydu(lat0, lon0)).then<Map<String, dynamic>?>((v) => v,
        onError: (Object e) => null);
    final fGolDeniz = olc('golDeniz', _golDeniz(lat0, lon0)).then<Map<String, dynamic>>((v) => v,
        onError: (Object e) {
      hata('Göl / deniz verisi (OpenStreetMap) alınamadı: $e');
      return <String, dynamic>{'hata': true};
    });
    // bölgeyi tanıtan ölçümler (arazi şekli, örtü, değişim, geçim, diri fay, manzara)
    final fBolgeOzet = olc('bolgeOzeti',
            Bolge.ozet(lat0, lon0, fGolDeniz.then<Map<String, dynamic>?>((v) => v['hata'] == true ? null : v)))
        .then<Map<String, dynamic>?>((v) => v, onError: (Object e) => null);


    // ------------------------------------------------ 1) OpenStreetMap (yakın çevre)
    final yollar = <_Yol>[];
    final sular = <List<XY>>[];
    final yapilar = <_Yapi>[];
    final yerler = <Map<String, dynamic>>[];
    final cevre = <Map<String, dynamic>>[];
    double? hat, ormanM, demiryoluM, dere;
    String? dereAd;
    final suListe = <Map<String, dynamic>>[];
    final suUclar = <List<XY>>[];
    final altyapi = <Map<String, dynamic>>[];
    final sitler = <Map<String, dynamic>>[];
    final projeler = <Map<String, dynamic>>[];
    void altEkle(String grup, String tur, double m, Map t) {
      altyapi.add({
        'grup': grup,
        'tur': tur,
        'ad': (t['name:tr'] ?? t['name'] ?? '').toString(),
        'm': m,
      });
    }

    final gorulen = <String>{};
    void yerEkle(Map e, Map<String, dynamic> t) {
      final ad = (t['name:tr'] ?? t['name'] ?? '').toString();
      if (ad.isEmpty) return;
      if (!gorulen.add('${t['place']}|$ad')) return;
      final p = _nokta(e, y);
      if (p == null) return;
      final ll = y.geri(p);
      yerler.add({
        'ad': ad,
        'place': t['place'],
        'kusM': noktaParsel(p, parsel),
        'lat': ll.latitude,
        'lon': ll.longitude,
        if (t['wikidata'] != null) 'wikidata': t['wikidata'],
        if (t['population'] != null) 'nufusEtiket': t['population'],
        if (t['population:date'] != null) 'nufusTarih': t['population:date'],
        if (t['source:population'] != null) 'nufusKaynak': t['source:population'],
      });
    }

    try {
      final el = await fOsm;
      teshis['osmOge'] = el.length;
      s['osmTamam'] = true;
      for (final ham in el) {
        if (ham is! Map) continue;
        final e = ham;
        final t = e['tags'] is Map ? Map<String, dynamic>.from(e['tags']) : <String, dynamic>{};
        final tip = e['type'];
        {
          final hw = t['highway'], rw = t['railway'], lu = t['landuse'], ins = '${t['construction'] ?? ''}';
          final ptLu = t['proposed:landuse'];
          String? tur;
          const yolTur = {
            'motorway': 'otoyol', 'trunk': 'devlet yolu', 'primary': 'ana yol',
            'secondary': 'il yolu', 'tertiary': 'bağlantı yolu',
          };
          String yolAdi(String v) => yolTur[v] ?? 'yol';
          final yolDegeri = hw == 'construction' ? ins : (hw == 'proposed' ? '${t['proposed'] ?? ''}' : '');
          final anaYol = yolTur.containsKey(yolDegeri) || yolDegeri.endsWith('_link');
          if (hw == 'construction') {
            tur = 'Yapımı süren ${yolAdi(ins)}';
          } else if (hw == 'proposed') {
            tur = 'Planlanan ${yolAdi('${t['proposed'] ?? ''}')}';
          } else if (rw == 'construction') {
            tur = 'Yapımı süren demiryolu';
          } else if (rw == 'proposed') {
            tur = 'Planlanan demiryolu';
          } else if (ins == 'dam' || ins == 'reservoir') {
            tur = 'Yapımı süren baraj / gölet';
          } else if (ins == 'industrial' || (lu == 'industrial' && t['proposed'] != null)) {
            tur = 'Yapımı süren / planlanan sanayi alanı';
          } else if (lu == 'construction') {
            tur = 'İnşaat alanı';
          } else if (ptLu != null) {
            tur = 'Planlanan alan (${ptLu == 'industrial' ? 'sanayi' : ptLu == 'residential' ? 'konut' : ptLu})';
          }
          if (tur != null) {
            double? d;
            if (tip == 'way') {
              final c = _geom(e, y);
              if (c.length >= 3 && c.first.x == c.last.x && c.first.y == c.last.y) {
                d = alanParsel(c, parsel);
              } else if (c.length >= 2) {
                d = cizgiParsel(c, parsel).$1;
              }
            } else if (tip == 'node') {
              final p = _nokta(e, y);
              if (p != null) d = noktaParsel(p, parsel);
            }
            final yolMu = hw == 'construction' || hw == 'proposed';
            // mahalle sokağı / site yolu işleri yalnızca parselin dibindeyse (500 m) önemlidir
            if (d != null && yolMu && !anaYol && d > 500) continue;
            if (d != null) {
              projeler.add({
                'tur': tur,
                'ad': (t['name:tr'] ?? t['name'] ?? '').toString(),
                'm': d,
                if (yolMu) 'yol': true,
                if (yolMu) 'durum': hw == 'construction' ? 'Yapımda' : 'Planlı',
              });
            }
            continue;
          }
        }
        if (tip == 'area') {
          final ad = (t['name:tr'] ?? t['name'] ?? '').toString();
          var tur = t['historic'] == 'archaeological_site'
              ? 'Arkeolojik sit / ören yeri'
              : t['boundary'] == 'national_park'
                  ? 'Milli park'
                  : t['leisure'] == 'nature_reserve'
                      ? 'Tabiat koruma alanı'
                      : t['heritage'] != null && t['boundary'] != 'protected_area'
                          ? 'Kültürel miras / sit alanı'
                          : 'Koruma alanı';
          // Alanın adı resmi türünü söylüyorsa ("… Sulak Alanı Koruma Alanı") tür adından alınır: haritadaki tür
          // etiketi yanlış olabilir (Gönen Çayı Deltası sulak alanı "national_park" diye işaretlenmiş, milli park değil)
          final adK = trKucuk(ad);
          final adTuru = adK.contains('milli park')
              ? 'Milli park'
              : adK.contains('sulak alan')
                  ? 'Sulak alan koruma alanı'
                  : adK.contains('tabiat park')
                      ? 'Tabiat parkı'
                      : adK.contains('tabiat anıt')
                          ? 'Tabiat anıtı'
                          : adK.contains('tabiatı koruma')
                              ? 'Tabiatı koruma alanı'
                              : adK.contains('yaban hayat')
                                  ? 'Yaban hayatı geliştirme sahası'
                                  : adK.contains('özel çevre koruma')
                                      ? 'Özel çevre koruma bölgesi'
                                      : adK.contains('sit alan')
                                          ? 'Sit alanı'
                                          : adK.contains('koruma alan')
                                              ? 'Koruma alanı'
                                              : null;
          if (adTuru != null) tur = adTuru;
          if (!sitler.any((x) => x['tur'] == tur && x['ad'] == ad)) {
            sitler.add({'tur': tur, 'ad': ad});
          }
          continue;
        }
        if (tip == 'way' && t['highway'] != null) {
          final c = _geom(e, y);
          if (c.length < 2) continue;
          final (d, nokta) = cizgiParsel(c, parsel);
          yollar.add(_Yol(t, c, d, nokta));
          continue;
        }
        if (tip == 'node' && t['place'] != null) {
          yerEkle(e, t);
          continue;
        }
        if (tip == 'way' && (t['power'] == 'line' || t['power'] == 'minor_line' || t['power'] == 'cable')) {
          final c = _geom(e, y);
          if (c.length >= 2) {
            final (d, _) = cizgiParsel(c, parsel);
            if (t['power'] == 'line') hat = math.min(hat ?? double.infinity, d);
            altEkle(
                'elektrik',
                t['power'] == 'line'
                    ? 'Yüksek gerilim hattı'
                    : t['power'] == 'cable'
                        ? 'Yer altı elektrik kablosu'
                        : 'Dağıtım hattı (köy elektriği)',
                d,
                t);
          }
          continue;
        }
        if (tip == 'way' && t['man_made'] == 'pipeline') {
          final c = _geom(e, y);
          if (c.length >= 2) {
            final (d, _) = cizgiParsel(c, parsel);
            final mad = '${t['substance'] ?? t['type'] ?? ''}';
            final tur = mad.contains('gas')
                ? 'Doğalgaz boru hattı'
                : mad.contains('water')
                    ? 'Su boru hattı'
                    : mad.contains('oil')
                        ? 'Petrol boru hattı'
                        : mad.contains('sewage')
                            ? 'Kanalizasyon hattı'
                            : 'Boru hattı';
            altEkle(mad.contains('gas') ? 'gaz' : mad.contains('water') || mad.contains('sewage') ? 'su' : 'diger',
                tur, d, t);
          }
          continue;
        }
        {
          String? grup, tur;
          final pw = t['power'], mm = t['man_made'], am = t['amenity'];
          if (pw == 'pole') {
            grup = 'elektrik';
            tur = 'Elektrik direği';
          } else if (pw == 'tower') {
            grup = 'elektrik';
            tur = 'Yüksek gerilim direği';
          } else if (pw == 'substation') {
            grup = 'elektrik';
            tur = 'Trafo merkezi';
          } else if (pw == 'transformer') {
            grup = 'elektrik';
            tur = 'Trafo';
          } else if (t['natural'] == 'spring') {
            grup = 'su';
            tur = 'Pınar / su kaynağı';
          } else if (mm == 'water_well') {
            grup = 'su';
            tur = 'Su kuyusu';
          } else if (mm == 'water_tower' || mm == 'reservoir_covered' ||
              (mm == 'storage_tank' && '${t['content'] ?? 'water'}' == 'water')) {
            grup = 'su';
            tur = 'Su deposu';
          } else if (mm == 'water_works') {
            grup = 'su';
            tur = 'Su arıtma / şebeke tesisi';
          } else if (mm == 'pumping_station') {
            grup = 'su';
            tur = 'Pompa istasyonu';
          } else if (am == 'drinking_water' || am == 'fountain' || am == 'water_point') {
            grup = 'su';
            tur = 'Çeşme';
          } else if (mm == 'mast' || mm == 'communications_tower' ||
              (mm == 'tower' && t['tower:type'] == 'communication')) {
            grup = 'iletisim';
            tur = 'Baz istasyonu / iletişim kulesi';
          }
          if (grup != null) {
            final p = _nokta(e, y);
            if (p != null) altEkle(grup, tur!, noktaParsel(p, parsel), t);
            continue;
          }
        }
        if (tip == 'way' && t['railway'] != null) {
          final c = _geom(e, y);
          if (c.length >= 2) {
            final (d, _) = cizgiParsel(c, parsel);
            demiryoluM = math.min(demiryoluM ?? double.infinity, d);
          }
          continue;
        }
        if (tip == 'way' && t['waterway'] != null) {
          final c = _geom(e, y);
          if (c.length >= 2) {
            sular.add(c);
            final (d, _) = cizgiParsel(c, parsel);
            const turAdi = {
              'river': 'Nehir / çay', 'stream': 'Dere', 'canal': 'Kanal', 'ditch': 'Arık / hendek',
              'drain': 'Tahliye kanalı',
            };
            suListe.add({
              'tur': turAdi[t['waterway']] ?? 'Su yolu',
              'ad': (t['name:tr'] ?? t['name'] ?? '').toString().trim(),
              'm': d,
              'mevsimlik': t['intermittent'] == 'yes',
            });
            suUclar.add([c.first, c.last]);
            if (dere == null || d < dere) {
              dere = d;
              dereAd = t['name']?.toString();
            }
          }
          continue;
        }
        if (tip == 'way' &&
            (t['landuse'] == 'forest' || t['natural'] == 'wood') &&
            e['geometry'] is List) {
          final c = _geom(e, y);
          if (c.length >= 3) {
            ormanM = math.min(ormanM ?? double.infinity, alanParsel(c, parsel));
          }
          continue;
        }
        final p = _nokta(e, y);
        if (p == null) continue;
        final d = noktaParsel(p, parsel);
        if (t['building'] != null && tip == 'way') yapilar.add(_Yapi(t, p, d));
        final kat = _kategori(t);
        if (kat != null && d <= 3000 && _degereEtkiler(kat[0] as String, d)) {
          final ll = y.geri(p);
          cevre.add({
            'tur': kat[0],
            'isaret': kat[1],
            'ad': (t['name:tr'] ?? t['name'] ?? t['operator'] ?? t['brand'] ?? '').toString(),
            if (_uretim(t) != null) 'uretim': _uretim(t),
            'm': d,
            'lat': ll.latitude,
            'lon': ll.longitude,
          });
        }
      }
    } catch (e) {
      s['osmTamam'] = false;
      hata('Harita verisi (OpenStreetMap) alınamadı: $e');
    }
    yollar.sort((a, b) => a.m.compareTo(b.m));
    yapilar.sort((a, b) => a.m.compareTo(b.m));

    // çevre (3 km, tekrarsız)
    cevre.sort((a, b) => (a['m'] as double).compareTo(b['m'] as double));
    final cevreSon = <Map<String, dynamic>>[];
    for (final c in cevre) {
      final tekrar = cevreSon.any((x) {
        if (x['tur'] != c['tur']) return false;
        if ((c['ad'] as String).isNotEmpty && x['ad'] == c['ad']) return true;
        final dx = ((x['lat'] as double) - (c['lat'] as double)) * 110574;
        final dy = ((x['lon'] as double) - (c['lon'] as double)) * y.kx;
        return math.sqrt(dx * dx + dy * dy) < 250;
      });
      if (tekrar) continue;
      if (cevreSon.where((x) => x['tur'] == c['tur']).length >= 3) continue;
      // adı da ne ürettiği de kayıtlı olmayan aynı türden ikinci satır yazılmaz (anlamsız tekrar)
      if ((c['ad'] as String).isEmpty && c['uretim'] == null &&
          cevreSon.any((x) => x['tur'] == c['tur'] && (x['ad'] as String).isEmpty && x['uretim'] == null)) {
        continue;
      }
      cevreSon.add(c);
    }
    s['cevre'] = cevreSon;
    if (hat != null) s['hat'] = hat;
    // altyapı: her türün en yakını
    altyapi.sort((a, b) => (a['m'] as double).compareTo(b['m'] as double));
    final altSon = <Map<String, dynamic>>[];
    // aynı adlı hat hem yüksek gerilim hem dağıtım diye kayıtlıysa (Söke: "Söke TM - Söke RES TM EİH") tek satır:
    // yüksek gerilim olan kalır; adlı bir kayıt iki farklı türde iki satır olmaz (kalıcı denetim, 41. madde)
    final yuksekAdlar = {
      for (final w in altyapi)
        if (w['tur'] == 'Yüksek gerilim hattı' && '${w['ad']}'.trim().isNotEmpty) trKucuk('${w['ad']}')
    };
    for (final w in altyapi) {
      if (w['tur'] != 'Yüksek gerilim hattı' && w['grup'] == 'elektrik' && yuksekAdlar.contains(trKucuk('${w['ad']}'))) {
        continue;
      }
      if (altSon.any((x) => x['tur'] == w['tur'])) continue;
      altSon.add(w);
    }
    s['altyapi'] = altSon;
    s['sit'] = sitler;
    projeler.sort((a, b) => (a['m'] as double).compareTo(b['m'] as double));
    final projeSon = <Map<String, dynamic>>[];
    for (final w in projeler) {
      if (projeSon.any((x) => x['tur'] == w['tur'] && x['ad'] == w['ad'])) continue;
      projeSon.add(w);
      if (projeSon.length >= 6) break;
    }
    s['projeler'] = projeSon;
    // parselin dibindeki (500 m) yol yapımları / planlanan yollar: hepsi, yakından uzağa
    final onundeki = projeler.where((w) => w['yol'] == true && (w['m'] as double) <= 500).toList()
      ..sort((p, q) => (p['m'] as double).compareTo(q['m'] as double));
    final onSon = <Map<String, dynamic>>[];
    for (final w in onundeki) {
      if (onSon.any((x) => x['tur'] == w['tur'] && x['ad'] == w['ad'])) continue;
      onSon.add(w);
    }
    if (onSon.isNotEmpty) s['onundekiYol'] = onSon;
    if (ormanM != null) s['orman'] = ormanM;
    if (demiryoluM != null) s['demiryolu'] = demiryoluM;
    if (dere != null) s['dere'] = {'m': dere, if (dereAd != null) 'ad': dereAd};
    // su yolları (3 km): hiçbiri elenmez. Haritada bir dere birden çok parça hâlinde kayıtlıdır;
    // adlı parçalar adına göre, adsız parçalar uç uca bağlı oldukları (aynı akarsu) için birleştirilir.
    final kok = List<int>.generate(suListe.length, (i) => i);
    int suKok(int i) => kok[i] == i ? i : (kok[i] = suKok(kok[i]));
    for (var i = 0; i < suListe.length; i++) {
      for (var j = i + 1; j < suListe.length; j++) {
        final ai = suListe[i]['ad'] as String, aj = suListe[j]['ad'] as String;
        var ayni = false;
        if (ai.isNotEmpty || aj.isNotEmpty) {
          ayni = ai == aj;
        } else if (suListe[i]['tur'] == suListe[j]['tur']) {
          for (final p in suUclar[i]) {
            for (final q in suUclar[j]) {
              if ((p - q).boy < 2) ayni = true;
            }
          }
        }
        if (ayni) kok[suKok(i)] = suKok(j);
      }
    }
    final gruplar = <int, Map<String, dynamic>>{};
    for (var i = 0; i < suListe.length; i++) {
      final w = suListe[i];
      final g = gruplar[suKok(i)];
      if (g == null || (g['m'] as double) > (w['m'] as double)) gruplar[suKok(i)] = w;
    }
    final suGrup = gruplar.values.toList()..sort((a, b) => (a['m'] as double).compareTo(b['m'] as double));
    // adı olan dere / çaylar (her biri bir kez); adı olmayanlardan yalnızca parsele en yakın olanı (1 km içinde)
    final suSon = <Map<String, dynamic>>[];
    var adsizAlindi = false;
    for (final w in suGrup) {
      final ad = w['ad'] as String;
      if (ad.isNotEmpty) {
        // adlı dere / çaylar 3 km içinde (daha uzaktaki en yakın adlı nehir ayrıca "su kaynakları"nda yazılır)
        if ((w['m'] as double) <= 3000 && !suSon.any((x) => x['ad'] == ad)) suSon.add(w);
      } else if (!adsizAlindi && (w['m'] as double) <= 1000) {
        suSon.add(w);
        adsizAlindi = true;
      }
    }
    s['sular'] = suSon;
    final asfaltlar = yollar.where((e) => asfaltMi(e.tags)).toList();
    final erisim = <String, dynamic>{'durum': 'bekliyor'};
    if (asfaltlar.isNotEmpty) {
      final a = asfaltlar.first;
      erisim['asfalt'] = {
        'm': a.m,
        'tur': yolTuru(a.tags),
        'ad': (a.tags['ref'] ?? a.tags['name'] ?? '').toString(),
      };
    }
    final anaYollar =
        yollar.where((e) => {'motorway', 'trunk', 'primary', 'secondary'}.contains(e.tags['highway'])).toList();
    if (anaYollar.isNotEmpty) {
      final a = anaYollar.first;
      s['anaYol'] = {
        'm': a.m,
        'tur': yolTuru(a.tags),
        'ad': (a.tags['ref'] ?? a.tags['name'] ?? '').toString(),
      };
    }
    s['erisim'] = erisim;
    s['yapiSayisi'] = {
      for (final r in [100, 250, 500, 1000]) '$r': yapilar.where((e) => e.m <= r).length,
    };
    yayinla();

    // ------------------------------------------------ 2) önemli yerler + nüfus (TKGM ile aynı anda)
    final fMerkez = () async {
      List bolge = const [];
      try {
        bolge = await fBolge;
      } catch (e) {
        hata('Bölge verisi alınamadı: $e');
      }
      final ozel = <Map<String, dynamic>>[];
      final konaklama = <String, int>{};
      String? sonYerAd;
      Map<String, dynamic>? sonKavsak; // kavşak kaydından hemen sonra üzerinde olduğu otoyolun kaydı gelir
      for (final ham in bolge) {
        if (ham is! Map) continue;
        final t = ham['tags'] is Map ? Map<String, dynamic>.from(ham['tags']) : <String, dynamic>{};
        if (ham['type'] == 'count') {
          final top = int.tryParse('${t['total'] ?? ''}');
          if (sonYerAd != null && top != null) konaklama[sonYerAd] = top;
          sonYerAd = null;
          continue;
        }
        if (t['place'] != null && ham['type'] == 'node') {
          yerEkle(ham, t);
          sonYerAd = (t['name:tr'] ?? t['name'] ?? '').toString();
          continue;
        }
        // otoyol kaydı: bir önceki kavşağın hangi otoyolda olduğu ("O-5 İstanbul-İzmir Otoyolu")
        if (ham['type'] == 'way' && t['highway'] == 'motorway') {
          final k = sonKavsak;
          sonKavsak = null;
          if (k != null) {
            final ref = '${t['ref'] ?? ''}'.trim();
            final adO = '${t['name:tr'] ?? t['name'] ?? ''}'.trim();
            final otoyol = [
              if (ref.isNotEmpty && !adO.contains(ref)) ref,
              if (adO.isNotEmpty) adO,
            ].join(' ');
            if (otoyol.isNotEmpty) k['cins'] = '${otoyol.contains(RegExp('otoyol', caseSensitive: false)) ? otoyol : '$otoyol otoyolu'} üzerinde';
          }
          continue;
        }
        final p = _nokta(ham, y);
        if (p == null) continue;
        var ad = (t['name:tr'] ?? t['name'] ?? '').toString();
        // haritada ad yerine genel İngilizce sözcük yazılmışsa ("Beach") ad sayılmaz
        if (RegExp(r'^(beach|plaj|public beach|sandy beach)$', caseSensitive: false).hasMatch(ad.trim())) ad = '';
        // PLAJ mı, KUMLUK mu: haritadaki "kumsal" kaydı dere / nehir kenarındaki kum yığını, kum ocağı ya da
        // sıradan bir kıyı şeridi de olabilir. Plaj sayılması için şu işaretlerden en az biri gerekir:
        //   - kendi adı (genel sözcük değil) ve adında kumluk / ocak / dere yatağı gibi sözcük olmaması,
        //   - plaj tesisi (leisure=beach_resort), cankurtaran / gözetim, mavi bayrak, duş / soyunma kabini,
        //     ücret / açık-kapalı saatleri gibi insanların denize girdiğini gösteren kayıtlar.
        // Hiçbiri yoksa kumluk sayılır ve yazılmaz.
        String? plajNotu;
        if (t['natural'] == 'beach' || t['leisure'] == 'beach_resort') {
          final adK = trKucuk(ad);
          if (RegExp(r'kumluk|kum ocağı|kum ocagi|ocağı|çakıllık|yatağı|yatagi|kum alanı|mıcır|taşlık').hasMatch(adK)) {
            continue;
          }
          final isaretler = <String>[
            if (t['leisure'] == 'beach_resort') 'Plaj tesisi',
            if ('${t['blue_flag'] ?? t['award:blue_flag'] ?? ''}'.isNotEmpty ||
                '${t['award'] ?? ''}'.toLowerCase().contains('blue'))
              'Mavi bayraklı',
            if (t['supervised'] == 'yes' || t['lifeguard'] != null || t['emergency'] == 'lifeguard') 'Cankurtaranlı',
            if (t['shower'] == 'yes' || t['changing_room'] == 'yes' || t['toilets'] == 'yes') 'Duş / kabin var',
            if (t['fee'] != null || t['opening_hours'] != null) 'İşletilen plaj',
          ];
          if (ad.isEmpty && isaretler.isEmpty) continue; // adı da işareti de yok: kumluk
          if (ad.isEmpty) ad = 'Plaj';
          if (isaretler.isNotEmpty) plajNotu = isaretler.join(' · ');
        }
        // iskele / terminal adı yalnızca genel sözcüklerden oluşuyorsa ("Feribot Terminali, Gemi İskelesi") ad
        // sayılmaz; iskelenin 5 km içindeki kasaba / şehir kaydının adıyla yazılır ("Feribot iskelesi (Erdek)")
        if (t['amenity'] == 'ferry_terminal' &&
            trKucuk(ad).split(RegExp(r'[^a-zçğıöşü]+')).where((w) => w.isNotEmpty).every((w) =>
                RegExp(r'^(feribot|terminal|terminali|gemi|iskele|iskelesi|liman|limanı|deniz|otobüsü|vapur|'
                        r'vapuru|yolcu|araç|araba|ferry|port|pier|station|stop|sefer|seferleri|ve)$')
                    .hasMatch(w))) {
          ad = '';
          final ll0 = y.geri(p);
          Map<String, dynamic>? enYakin;
          var enAz = 5.0;
          for (final yer in yerler) {
            if (yer['place'] != 'town' && yer['place'] != 'city') continue;
            final d = _kmArasi(ll0.latitude, ll0.longitude, yer['lat'] as double, yer['lon'] as double);
            if (d < enAz) {
              enAz = d;
              enYakin = yer;
            }
          }
          if (enYakin != null) ad = 'Feribot iskelesi (${enYakin['ad']})';
        } else if (t['amenity'] == 'ferry_terminal' &&
            ad.isNotEmpty &&
            !RegExp(r'iskele|liman|terminal|feribot|port|marina|pier|ferry', caseSensitive: false).hasMatch(ad)) {
          // adı yalnızca yer adıysa ("Kuşadası") ne olduğu eklenir; aynı adlı ilçe satırıyla karışmaz
          ad = '$ad feribot iskelesi';
        }
        // otoyol kavşağı = otoyola girilip çıkılan yer. Kullanıcıya anlaşılır yazılır: "Susurluk otoyol
        // giriş-çıkışı" ve altında hangi otoyolun üzerinde olduğu (çıkış numarası yazılmaz)
        if (t['highway'] == 'motorway_junction') {
          final kAd = ad.replaceAll(RegExp(r'\s*(kavşağı|kavşak|gişeleri|gişesi|çıkışı|bağlantısı)\s*$', caseSensitive: false), '').trim();
          ad = kAd.isEmpty ? 'Otoyol giriş-çıkışı' : '$kAd otoyol giriş-çıkışı';
        }
        if (ad.isEmpty) continue;
        String? tur;
        if (t['natural'] == 'beach' || t['leisure'] == 'beach_resort') {
          tur = 'Plaj / sahil';
        } else if (t['aeroway'] == 'aerodrome') {
          // Yolcu havalimanı = DHMİ'nin yıllık yolcu istatistiğinde yolcusu olan havalimanı (ICAO koduyla).
          // Haritadaki tür etiketine güvenilmez: İstanbul Atatürk "public" kayıtlı ama 2019'dan beri yolcu
          // uçuşu yok; Çanakkale ve Koca Seyit türsüz / "civil" kayıtlı ama tarifeli uçuşu var.
          if (!_yolcuHavalimani.contains('${t['icao'] ?? ''}'.trim().toUpperCase())) continue;
          // aynı pistin askerî üs kaydı (ör. "Yenişehir Hava Meydan Komutanlığı") havalimanı satırı olmaz
          if (t['military'] != null) continue;
          tur = 'Havalimanı';
        } else if (t['amenity'] == 'ferry_terminal') {
          tur = 'Liman / feribot';
        } else if (t['landuse'] == 'industrial') {
          tur = 'Organize sanayi';
        } else if (t['highway'] == 'motorway_junction') {
          tur = 'Otoyol bağlantısı';
        } else if (t['tourism'] != null || t['historic'] != null) {
          tur = 'Tarihi / turistik yer';
        }
        if (tur == null) continue;
        final ll = y.geri(p);
        final cins = _yerCinsi(t);
        final kavsak = t['highway'] == 'motorway_junction';
        ozel.add({
          'ad': ad,
          'tur': tur,
          if (plajNotu != null) 'cins': 'Plaj · $plajNotu' else if (cins != null && !kavsak) 'cins': cins,
          if (tur == 'Havalimanı') 'icao': '${t['icao']}'.trim().toUpperCase(),
          // Türkçe adı haritada işli değilse (ör. "Kargı Han Caravanserai") Wikidata'daki Türkçe adı alınır;
          // Wikidata'daki Türkçe kısa açıklaması ("antik kent" gibi) her yer için alınır
          if (t['wikidata'] != null) 'wikidata': '${t['wikidata']}',
          if (t['name:tr'] == null && t['wikidata'] != null) 'adWikidata': true,
          'kusM': noktaParsel(p, parsel),
          'lat': ll.latitude,
          'lon': ll.longitude,
        });
        sonKavsak = kavsak ? ozel.last : null;
      }
      ozel.sort((a, b) => (a['kusM'] as double).compareTo(b['kusM'] as double));
      // aynı havalimanının iki kaydı (sivil + askerî alan) tek satır: aynı ICAO kodu bir kez
      final icaoGor = <String>{};
      ozel.removeWhere((o) => o['tur'] == 'Havalimanı' && !icaoGor.add('${o['icao']}'));
      await _turkceAdlar(ozel);
      // tarihi / turistik yer: Wikidata kaydı gerçekten var ve konumu tutuyor olmalı (harita + Wikidata = iki kaynak)
      ozel.removeWhere((o) =>
          o.remove('_dogrulanamadi') == true || (o['tur'] == 'Tarihi / turistik yer' && o.remove('_wikidataVar') != true));
      for (final o in ozel) {
        o.remove('_wikidataVar');
      }
      for (final yer in yerler) {
        final k = konaklama[yer['ad']];
        if (k != null) yer['konaklama'] = k;
      }
      teshis['konaklama'] = konaklama;
      final m = await olc('merkezAdres', _merkezler(
        y: y,
        parsel: parsel,
        yerler: yerler,
        ozel: ozel,
        ozelYerler: ozelYerler,
        ilAd: ilAd,
        ilceAd: ilceAd,
        mahalleAd: mahalleAd,
        ilceAdlari: ilceAdlari,
        ilAdlari: ilAdlari,
        teshis: teshis,
        hata: hata,
      ));
      try {
        final komsu = await olc('yakinIlceler', _yakinIlceler(lat0, lon0, ilAd, ilceAd, m, ilAdlari));
        m.addAll(komsu);
      } catch (e) {
        teshis['yakinIlceHata'] = '$e';
      }
      try {
        await olc('rota', _rota(lat0, lon0, m));
      } catch (e) {
        hata('Araçla mesafe (OSRM) alınamadı, kuş uçuşu gösteriliyor: $e');
      }
      // Musakça kontrolü: kuş uçuşu en yakın havalimanı (Çorlu, 96 km) yolla 3 saat 51 dk; araçla en yakını yazılır.
      // Yol süresi yoksa (feribot / tarif alınamadı) kuş uçuşu uzaklığa göre sıralanır.
      final hv = m.where((x) => x['etiket'] == 'Havalimanı').toList();
      if (hv.length > 1) {
        final sureli = hv.where((x) => x['dk'] is num).toList();
        final secim = sureli.isNotEmpty
            ? (sureli..sort((a, b) => (a['dk'] as num).compareTo(b['dk'] as num))).first
            : (hv..sort((a, b) => (a['kusM'] as num).compareTo(b['kusM'] as num))).first;
        m.removeWhere((x) => x['etiket'] == 'Havalimanı' && !identical(x, secim));
      }
      // yakın ilçe: kuş uçuşu yakın ama karayoluyla çok uzak olanlar (deniz / körfez arkası) alınmaz;
      // yol uzaklığı ölçülemediyse de alınmaz
      m.removeWhere((x) =>
          x['grup'] == 'komsuIlce' &&
          ((x['yolM'] as num?) == null ||
              (x['yolM'] as num) > 75000 ||
              (x['yolM'] as num) > (x['kusM'] as num) * 1.8));
      s['merkezler'] = m;
      // KÖYÜN İLK EVİ (kullanıcı isteği): köye uzaklık köyün ortasından değil, parsele en yakın evinden ölçülür.
      // Binalar: Overture (OpenStreetMap + Microsoft + Google uydu çizimleri) → yedek: haritadaki (OSM) yapılar.
      // Köyün evleri = köy merkezinin 250 m içindeki binalardan başlayıp aralarında en çok 100 m olan binalarla
      // büyüyen küme. Parsele en yakın küme binası "ilk ev"dir. En yakın bina da (hangi köyden olursa olsun) yazılır.
      final koyK = m.where((x) => x['grup'] == 'koy').toList();
      try {
        final pm = y.geri(XY(0, 0));
        final kc = koyK.isEmpty ? null : koyK.first;
        final kusK = (kc?['kusM'] as num?)?.toDouble() ?? 0;
        // tek okumada hem parselin hem köyün çevresi: ikisinin ortası, yeterli yarıçap
        final oLat = kc == null ? pm.latitude : (pm.latitude + (kc['lat'] as double)) / 2;
        final oLon = kc == null ? pm.longitude : (pm.longitude + (kc['lon'] as double)) / 2;
        final yaricap = math.min(4.5, kusK / 2000 + 1.5);
        List<(double, double)> bl;
        try {
          bl = await olc('binalar', OvertureYer.binalar(oLat, oLon, km: yaricap).timeout(const Duration(seconds: 90)));
          teshis['binaKaynak'] = 'overture ${bl.length}';
        } catch (e) {
          bl = [for (final yp in yapilar) (y.geri(yp.merkez).latitude, y.geri(yp.merkez).longitude)];
          teshis['binaKaynak'] = 'osm ${bl.length} ($e)';
        }
        double uz((double, double) p) => noktaParsel(y.xy(p.$1, p.$2), parsel);
        if (bl.isNotEmpty) {
          final en = bl.map(uz).reduce(math.min);
          if (en <= 1000) s['enYakinBina'] = en < 1 ? 0.0 : en;
        }
        if (kc != null && bl.isNotEmpty) {
          final ilk = koyIlkEv(bl, kc['lat'] as double, kc['lon'] as double, uz);
          if (ilk != null) {
            kc['ilkEvM'] = ilk.$3 < 1 ? 0.0 : ilk.$3;
            kc['ilkEvLat'] = ilk.$1;
            kc['ilkEvLon'] = ilk.$2;
          }
        }
      } catch (e) {
        teshis['ilkEvHata'] = '$e';
      }
      // köy yerleşiminin başladığı yer: parselden köy merkezine doğru tapuya sor
      final koyM = m.where((x) => x['grup'] == 'koy').toList();
      if (koyM.isNotEmpty) {
        try {
          final ky = await olc(
              'koyHatti',
              runZoned(
                  () => _koyHatti(y, parsel, kendisi, yollar,
                      LatLng(koyM.first['lat'] as double, koyM.first['lon'] as double)),
                  zoneValues: {#tkgmAsama: 'koyHatti'}));
          // ölçülemediyse ya da bulunamadıysa satır hiç gösterilmez
          if (const {'icinde', 'yapi', 'kadastrosuz'}.contains(ky['tur'])) s['koyYerlesim'] = ky;
        } catch (e) {
          teshis['koyHattiHata'] = '$e';
        }
      }
      // nüfus
      final koy = m.where((x) => x['grup'] == 'koy').toList();
      final ilce = m.where((x) => x['grup'] == 'ilce').toList();
      Map<String, dynamic>? haritaNufus(Map? m) {
        if (m == null) return null;
        final n = int.tryParse('${m['nufusEtiket'] ?? ''}'.replaceAll('.', '').trim());
        if (n == null) return null;
        final tarih = '${m['nufusTarih'] ?? ''}';
        final yil = RegExp(r'(19|20)\d\d').firstMatch(tarih)?.group(0) ?? '';
        final kaynak = '${m['nufusKaynak'] ?? ''}';
        return {
          'nufus': n,
          'yil': yil,
          'kaynak': 'OpenStreetMap köy kaydı${kaynak.isEmpty ? '' : ' ($kaynak)'}',
        };
      }

      // önce TÜİK ADNKS (en güncel yıl), yoksa eski kaynaklar
      // ÜÇ KAYNAK: TÜİK yayını (nufusune) + Wikidata + harita kaydı. Değer en az iki kaynakta tutmazsa yazılmaz.
      final tuikKoy = await fKoyTuik;
      Map<String, dynamic>? wdKoy;
      try {
        wdKoy = await olc('nufus', _nufus(
            koy.isNotEmpty ? koy.first['wikidata'] as String? : null, mahalleAd, ilceAd, lat: lat0, lon: lon0));
      } catch (e) {
        teshis['nufusHata'] = '$e';
      }
      final osmKoy = haritaNufus(koy.isNotEmpty ? koy.first : null);
      if (_tuikGuncel(tuikKoy)) {
        s['koyNufus'] = tuikKoy;
      } else if (tuikKoy == null && _nufusTutar(wdKoy, [osmKoy])) {
        s['koyNufus'] = wdKoy;
      } else {
        s['koyNufus'] = null;
        teshis['koyNufusDogrulanamadi'] =
            'TÜİK: ${tuikKoy?['nufus']} (${tuikKoy?['yil']}) · Wikidata: ${wdKoy?['nufus']} (${wdKoy?['yil']}) · harita: ${osmKoy?['nufus']}';
      }
      final osmIlce = haritaNufus(ilce.isNotEmpty ? ilce.first : null);
      final fIlceIkinci = _ilceNufusIkinci(ilAd, ilceAd);
      s['ilceNufus'] = null;
      try {
        final t = await fIlceTuik;
        if (t != null) {
          final liste = t.remove('liste') as Map<String, List<List<dynamic>>>;
          // ilçe nüfusu: TÜİK yayını + nufusu.com + harita kaydı; en az iki kaynak tutmalı
          if (_tuikGuncel(t)) s['ilceNufus'] = t;
          // köyün / mahallenin ilçedeki nüfus sırası (aynı sayfadan, ek sorgu yok)
          final hedef = _slug(adSade(mahalleAd));
          for (final e in liste.entries) {
            final i = e.value.indexWhere((x) => _slug(adSade('${x[0]}')) == hedef);
            if (i < 0) continue;
            final n = e.value[i][1] as int;
            final sira = e.value.where((x) => (x[1] as int) > n).length + 1;
            s['koySirasi'] = {
              'ad': e.value[i][0],
              'tur': e.key,
              'sira': sira,
              'toplam': e.value.length,
              'ilce': ilceAd,
              'kaynak': 'TÜİK ADNKS (nufusune.com)',
            };
            break;
          }
        }
      } catch (_) {}
      // il: bütün ilçelerin toplamı değil, şehir merkezini oluşturan merkez ilçelerin toplamı (TÜİK ilçe sayfaları)
      try {
        final ilM = m.where((x) => x['grup'] == 'il').toList();
        // büyükşehirde sabit merkez ilçe listesi; diğer illerde şehir merkezi TÜİK'te "Merkez" ilçedir.
        // (Eskiden il merkezinin adresinden ilçe adı çıkarılıyordu: Çanakkale'de "Kemalpaşa Mahallesi" gibi bir
        //  mahalle adı gelip nüfusu 1.615 yazılıyordu. Bu kaynak kaldırıldı.)
        final adlar = _merkezIlceler[_slug(ilAd)] ?? const ['Merkez'];
        // her merkez ilçenin nüfusu iki kaynakta (TÜİK yayını + nufusu.com, yoksa Wikidata) tutmalı
        Future<Map<String, dynamic>?> ilceN(String a) async {
          final ikinci = _ilceNufusIkinci(ilAd, a);
          final wd = _nufus(null, a == 'Merkez' ? ilAd : a, ilAd, ilce: true).catchError((Object _) => null);
          for (var deneme = 0; deneme < 2; deneme++) {
            final t = await _ilceNufusTuik(ilAd, a).catchError((Object _) => null);
            if (t != null) return _tuikGuncel(t) ? t : null;
            await Future.delayed(const Duration(seconds: 2));
          }
          final w = await wd;
          return _nufusTutar(w, [await ikinci]) ? w : null;
        }
        final sonuc = await Future.wait([for (final a in adlar) ilceN(a)]);
        if (sonuc.every((x) => x != null)) {
          var top = 0;
          var yil = 9999;
          for (final x in sonuc) {
            top += (x!['nufus'] as num).toInt();
            yil = math.min(yil, int.tryParse('${x['yil']}') ?? 9999);
          }
          s['ilNufus'] = {
            'nufus': top,
            'yil': yil == 9999 ? '' : '$yil',
            'merkezIlce': adlar.join(', '),
            'adet': adlar.length,
          };
        }
      } catch (_) {}
      if (s['ilceNufus'] == null) try {
        final w = await _nufus(
            ilce.isNotEmpty ? ilce.first['wikidata'] as String? : null, ilceAd, ilAd,
            ilce: true, lat: lat0, lon: lon0, km: 60);
        if (_nufusTutar(w, [await fIlceIkinci, osmIlce])) s['ilceNufus'] = w;
      } catch (_) {}
      // resmi çevre düzeni planı: parselin noktasındaki plan kararı (sit ise sit satırında da)
      final plan = await fPlan;
      if (plan != null && plan.isNotEmpty) s['plan'] = plan;
      if (planNeden != null) teshis['planNeden'] = planNeden;
      yayinla();
      // planın parselin çevresindeki kararları (yalnızca servis parselin noktasında cevap verdiyse)
      if (plan != null && plan.isNotEmpty) {
        try {
          final c = await olc('planCevre', _planCevre(ilAd, lat0, lon0, plan))
              .timeout(const Duration(seconds: 150));
          if (c.isNotEmpty) s['planCevre'] = c;
        } catch (e) {
          teshis['planCevreHata'] = '$e';
        }
        yayinla();
      }
    }();

    // ------------------------------------------------ 3) eğim
    final fEgimBitti = () async {
      try {
        s['egim'] = await fEgim;
      } catch (e) {
        hata('Eğim hesaplanamadı: $e');
      }
      yayinla();
    }();

    // ------------------------------------------------ 4) Tapu Kadastro: kenarlar + çevre parseller
    durum?.call('Tapu Kadastro\'ya parselin kenarları ve çevresi soruluyor...');
    final tk = await fTkgm;
    var tkgmCalisti = tk.calisti;
    final kenarlar = <Map<String, dynamic>>[];
    for (final kn in tk.kenarlar) {
      double yakinlik(List<XY> c) {
        var m = double.infinity;
        for (var i = 0; i + 1 < c.length; i++) {
          m = math.min(m, (kn.orta - izdusum(kn.orta, c[i], c[i + 1])).boy);
        }
        return m;
      }

      _Yol? yakinYol;
      var yolM = double.infinity;
      for (final yol in yollar.take(60)) {
        final m = yakinlik(yol.cizgi);
        if (m < yolM) {
          yolM = m;
          yakinYol = yol;
        }
      }
      var suM = double.infinity;
      for (final su in sular) {
        suM = math.min(suM, yakinlik(su));
      }
      final r = kn.sonuc;
      final ll = y.geri(kn.orta);
      final yolParsel = r?.durum == Yoklama.parsel && yolNiteligi(r!.nitelik);
      final dereParsel = r?.durum == Yoklama.parsel && !yolParsel && dereNiteligi(r!.nitelik);
      final la = y.geri(kn.a), lb = y.geri(kn.b);
      kenarlar.add({
        'uzunluk': kn.uzunluk,
        'durum': (yolParsel || dereParsel)
            ? 'bos'
            : (r == null || r.durum == Yoklama.bilinmiyor)
                ? 'bilinmiyor'
                : r.durum.name,
        'yolParsel': yolParsel,
        'cizgi': [
          [la.latitude, la.longitude],
          [lb.latitude, lb.longitude]
        ],
        'komsu': r?.durum == Yoklama.parsel ? r!.nitelik : '',
        'komsuParsel': r?.durum == Yoklama.parsel ? r!.adaParsel : '',
        'yolVar': yolM <= 20,
        'yolTuru': (yolM <= 20 && yakinYol != null) ? yolTuru(yakinYol.tags) : null,
        'dere': dereParsel || (!yolParsel && suM <= 15),
        'lat': ll.latitude,
        'lon': ll.longitude,
      });
    }

    // yakındaki yollar ve haritadaki yapılar (az sayıda ek sorgu)
    durum?.call('Yakındaki yolların kadastro durumu soruluyor...');
    TkgmNokta.asama = 'yol';
    final yolKayit = <Map<String, dynamic>>[];
    final yolAnahtar = <String>{};
    for (final yol in yollar) {
      // kadastro yolu bulunana kadar daha uzak yollara da bak (en çok 7 yol, 3 km)
      if (yol.m > 3000 || yolKayit.length >= 7) break;
      if (yolKayit.length >= 3 && yolKayit.any((k) => k['kadastro'] == true)) break;
      final ad = (yol.tags['ref'] ?? yol.tags['name'] ?? '').toString();
      if (!yolAnahtar.add('${yolTuru(yol.tags)}|$ad|${(yol.m / 30).round()}')) continue;
      final ll = y.geri(yol.yakin);
      final r = await TkgmNokta.sor(ll);
      // "burada parsel yok" de kesin bir tapu cevabıdır (ön bakışta tek cevap bu olabilir)
      if (r.durum != Yoklama.bilinmiyor) tkgmCalisti = true;
      final kad = kendisi(r)
          ? null
          : (r.durum == Yoklama.bos ? true : (r.durum == Yoklama.parsel ? false : null));
      yolKayit.add({
        'tur': yolTuru(yol.tags),
        'asfalt': asfaltMi(yol.tags),
        'ad': ad,
        'm': yol.m,
        'kadastro': kad,
        'uzerindeNitelik': r.nitelik,
        'lat': ll.latitude,
        'lon': ll.longitude,
        'cizgi': _cizgiKaydi(yol.cizgi, y),
      });
      (teshis['yol'] ??= <dynamic>[]).add({'tur': yol.tags['highway'], 'm': yol.m.round(), ...r.kisa()});
    }
    final yapiKayit = <Map<String, dynamic>>[];
    TkgmNokta.asama = 'yapi';
    for (final yp in yapilar.take(4)) {
      final ll = y.geri(yp.merkez);
      final r = yp.m <= 1500 ? await TkgmNokta.sor(ll) : YoklamaSonucu(Yoklama.bilinmiyor);
      if (r.durum == Yoklama.parsel) tkgmCalisti = true;
      yapiKayit.add({
        'm': yp.m,
        'osm': yapiTuru(yp.tags),
        'ad': (yp.tags['name'] ?? '').toString(),
        'nitelik': r.nitelik,
        'lat': ll.latitude,
        'lon': ll.longitude,
      });
    }
    s['yapilar'] = yapiKayit;
    // en yakın yapıların bulunduğu parselleri tapuya sor; tapu niteliği yapıya uygunsa
    // (arsa, ev, ahır, depo, dam...) ya da mevki Köyiçi ise parsel sınırından sınıra ölç
    durum?.call('Yakındaki yapı parsellerinin tapu niteliği soruluyor...');
    TkgmNokta.asama = 'yapiParsel';
    final yapiParselleri = <String, Map<String, dynamic>>{};
    var soruldu = 0;
    for (final yp in yapilar) {
      if (soruldu >= 10 || yp.m > 1500) break;
      final ll = y.geri(yp.merkez);
      // aynı parsele düşen yapıyı tekrar sorma
      if (yapiParselleri.values.any((v) => v['_xy'] != null && parselIcinde(yp.merkez, v['_xy'] as List<List<XY>>))) {
        continue;
      }
      soruldu++;
      final r = await TkgmNokta.sor(ll);
      if (r.durum != Yoklama.parsel || kendisi(r)) continue;
      final mevki = (r.ozellik['mevkii'] ?? r.ozellik['mevki'] ?? '').toString();
      final halka = halkalar(r.geometri);
      final xy = halka.map((h) => h.map(y.p).toList()).toList();
      if (xy.isEmpty || xy.first.length < 3) continue; // sınırı gelmediyse ölçü uydurma
      final anahtar = '${r.ozellik['mahalleAd']}|${r.adaParsel}';
      final uygun = imarNiteligi(r.nitelik) ||
          trKucuk(mevki).replaceAll(RegExp(r'[\s.\-]'), '').contains('köyiçi');
      final d = parselParsel(xy, parsel);
      yapiParselleri[anahtar] = {
        '_xy': xy,
        'uygun': uygun,
        'nitelik': r.nitelik,
        'adaParsel': r.adaParsel,
        'mevki': mevki,
        'm': d < 1 ? 0.0 : d,
        'cizgi': [
          for (final p in halka.first) [p.latitude, p.longitude]
        ],
      };
    }
    s['yapiParselleri'] = [
      for (final v in yapiParselleri.values)
        if (v['uygun'] == true) {for (final e in v.entries) if (!e.key.startsWith('_') && e.key != 'uygun') e.key: e.value}
    ]..sort((p, q) => (p['m'] as double).compareTo(q['m'] as double));
    s['tkgmCalisti'] = tkgmCalisti;

    // komşular (gerçek sınır mesafesiyle)
    s['komsular'] = tk.komsular.values.toList()
      ..sort((a, b) => (a['m'] as double).compareTo(b['m'] as double));

    // yol cephesi özeti
    if (!tkgmCalisti) {
      erisim['durum'] = 'bilinmiyor';
      hata('Tapu Kadastro koordinat sorgusu yanıt vermedi; kadastro yolu kontrolü yapılamadı.');
    } else {
      double topla(bool Function(Map) f) => kenarlar
          .where((k) => f(k))
          .fold<double>(0, (a, k) => a + (k['uzunluk'] as double));
      // "kadastro yolu" yalnızca teyitliyse: tapuda yol parseli ya da haritada orada bir yol var.
      // Aksi hâlde tapuda parsel olmayan alan yol, dere yatağı ya da hazine arazisi olabilir (tahmin yapılmaz).
      bool yolTeyitli(Map k) => k['yolParsel'] == true || k['yolVar'] == true;
      final kamuYol = topla((k) => k['durum'] == 'bos' && k['dere'] != true && yolTeyitli(k));
      final kamuBelirsiz = topla((k) => k['durum'] == 'bos' && k['dere'] != true && !yolTeyitli(k));
      for (final k in kenarlar) {
        k['belirsiz'] = k['durum'] == 'bos' && k['dere'] != true && !yolTeyitli(k);
      }
      final kamuDere = topla((k) => k['durum'] == 'bos' && k['dere'] == true);
      final bilinmeyen = topla((k) => k['durum'] == 'bilinmiyor');
      final kadastroYollar = yolKayit.where((k) => k['kadastro'] == true).toList();
      final fiili = yolKayit
          .where((k) => k['kadastro'] == false && (k['m'] as double) <= 15)
          .toList();
      erisim['cepheM'] = kamuYol;
      erisim['dereCepheM'] = kamuDere;
      if (kamuBelirsiz > 0) erisim['belirsizCepheM'] = kamuBelirsiz;
      erisim['bilinmeyenKenarM'] = bilinmeyen;
      if (kamuYol > 0) {
        erisim['durum'] = 'kadastro';
        erisim['kadastroYolTur'] =
            kenarlar.firstWhere((k) => k['durum'] == 'bos' && k['dere'] != true && yolTeyitli(k))['yolTuru'];
      } else {
        if (kadastroYollar.isNotEmpty) {
          TkgmNokta.asama = 'kadastroKenar';
          final ky = kadastroYollar.first;
          var m = ky['m'] as double;
          try {
            final kesin = await _kamuKenari(
                y, parsel, y.p(LatLng(ky['lat'] as double, ky['lon'] as double)));
            if (kesin < m) m = kesin;
          } catch (_) {}
          erisim['kadastroYolM'] = m;
          erisim['kadastroYolTur'] = ky['tur'];
        }
        // tapuda "yol" nitelikli parsel: gerçek sınırdan sınıra mesafe
        for (final k in (s['komsular'] as List)) {
          if (!yolNiteligi('${k['nitelik']}')) continue;
          final m = k['m'] as double;
          if (erisim['kadastroYolM'] == null || m < (erisim['kadastroYolM'] as double)) {
            erisim['kadastroYolM'] = m;
            erisim['kadastroYolTur'] = 'Tapuda yol parseli (${k['adaParsel']})';
          }
          break;
        }
        erisim['durum'] = fiili.isNotEmpty ? 'fiili' : (bilinmeyen > 0 ? 'bilinmiyor' : 'yok');
        // hâlâ bulunamadıysa: parselin çevresinde halka halka tapuya sor, parsel olmayan (kamu) alanı ara
        if (erisim['kadastroYolM'] == null) {
          durum?.call('En yakın kadastro yolu aranıyor...');
          TkgmNokta.asama = 'kamuAlani';
          final m = await _enYakinKamuAlani(y, parsel, sular);
          if (m != null) {
            erisim['kadastroYolM'] = m;
            erisim['kadastroYolTur'] = 'tapuda parsel olmayan alan';
            erisim['kadastroYolBelirsiz'] = true;
          }
        }
      }
    }
    s['kenarlar'] = kenarlar;
    s['yollar'] = yolKayit;
    yayinla();

    durum?.call('Son veriler bekleniyor (merkezler, eğim)...');
    // SÜRE SINIRI (kullanıcı isteği: bir parsel sorgusu 10 dakikayı geçmez). Toplam 9,5 dakika dolunca hâlâ
    // bekleyen kaynaklar beklenmez; o bölümler "eksik" sayılır ve parsel açılınca tapu kotası harcamadan
    // yeniden sorulup tamamlanır (15. kural). Yanlış bilgi değil, eksik bölüm olur.
    const butce = Duration(seconds: 570);
    Duration kalan() {
      final k = butce - saat.elapsed;
      return k < const Duration(seconds: 5) ? const Duration(seconds: 5) : k;
    }

    final yetismeyen = <String>[];
    Future<T?> sinirli<T>(String ad, Future<T> f) => f.then<T?>((v) => v).timeout(kalan(), onTimeout: () {
          yetismeyen.add(ad);
          return null;
        });
    await sinirli('merkezler', fMerkez);
    await sinirli('eğim', fEgimBitti);
    s['golDeniz'] = await sinirli('göl / deniz', fGolDeniz);
    if (s['golDeniz'] == null) s.remove('golDeniz');
    final bo = await sinirli('bölge', fBolgeOzet);
    if (bo != null && bo.isNotEmpty) s['bolgeOzeti'] = bo;
    s['deger'] = await sinirli('çevre', fDeger);
    if (s['deger'] == null) s.remove('deger');
    // konumdaki plaj / iskele / OSB / otoyol giriş-çıkışı: ikinci kaynakla doğrulama
    if (s['merkezler'] is List) {
      try {
        await sinirli('konum doğrulama', _konumDogrula(s['merkezler'] as List, googleAnahtar));
      } catch (_) {}
    }
    var on = await sinirli('hizmetler', fOnemli);
    // süre dolduğu için gelmeyen hizmetler: eksik işareti (parsel açılınca yeniden sorulur)
    if (on == null && yetismeyen.contains('hizmetler')) on = [{'grup': 'eksik', 'tur': 'hizmet', 'km': 0.0}];
    // Şube adı yer adı taşıyorsa ("Ziraat Bankası Gönen/Balıkesir Şubesi") kayıt o yerin 7 km içinde olmalı;
    // adındaki yerlerin hiçbirine yakın değilse kaydın konumu yanlıştır (adres eşlemesi hatası): alınmaz
    if (on != null) {
      final kasabalar = [
        for (final m in yerler)
          if (const {'town', 'city'}.contains(m['place'])) (_slug('${m['ad']}'), m['lat'] as double, m['lon'] as double)
      ];
      on.removeWhere((h) {
        final ad = trKucuk('${h['ad'] ?? ''}');
        final la = (h['lat'] as num?)?.toDouble(), lo = (h['lon'] as num?)?.toDouble();
        if (la == null || lo == null || !RegExp(r'şube').hasMatch(ad)) return false;
        final kelimeler = _slug(ad).split(RegExp(r'[^a-z]+')).toSet();
        final anilan = kasabalar.where((k) => k.$1.length >= 4 && kelimeler.contains(k.$1)).toList();
        if (anilan.isEmpty) return false;
        return !anilan.any((k) => _kmArasi(la, lo, k.$2, k.$3) <= 7);
      });
      s['onemliYerler'] = on;
      // adı kayıtlı olmayan fabrika / sanayi alanına, 600 m içindeki adlı işletmenin adı (ad zaten ne ürettiğini söyler:
      // "İpek Un Fabrikası"; kullanıcı: fabrikanın adı ve üretimi kısaca yazsın)
      for (final c in (s['cevre'] as List? ?? const [])) {
        if (c is! Map || !'${c['tur']}'.startsWith('Fabrika') || '${c['ad'] ?? ''}'.isNotEmpty) continue;
        final la = (c['lat'] as num?)?.toDouble(), lo = (c['lon'] as num?)?.toDouble();
        if (la == null || lo == null) continue;
        Map? en;
        var enD = 0.6;
        for (final f in sonFabrikalar) {
          final d = _kmArasi(la, lo, f['lat'] as double, f['lon'] as double);
          if (d < enD) {
            enD = d;
            en = f;
          }
        }
        if (en != null) c['ad'] = en['ad'];
      }
    }
    final gu = await sinirli('eski uydu fotoğrafı', fGecmis);
    if (gu != null) s['gecmisUydu'] = gu;
    if (yetismeyen.isNotEmpty) teshis['sureDoldu'] = yetismeyen;
    _uyarilar(s);
    oranSaati.cancel();
    ilerleme?.call(1);
    sureler['toplam'] = (saat.elapsedMilliseconds / 1000).round();
    sureler['tkgmSorgu'] = TkgmNokta.sorguSayisi;
    teshis['tkgmAsama'] = Map<String, int>.from(TkgmNokta.asamaSayac);
    s['bitti'] = true;
    TkgmNokta.onBakis = false;
    return s;
  }

  /// Parselin kenarından [bos] noktasına (tapuda parsel olmayan yer) doğru ikiye bölerek
  /// kamu alanının başladığı kenarı bulur; parsele olan gerçek mesafeyi döner.
  static Future<double> _kamuKenari(Yerel y, List<List<XY>> parsel, XY bos) async {
    var q = parsel.first.first;
    var enKisa = double.infinity;
    for (final poly in parsel) {
      for (var i = 0; i < poly.length; i++) {
        final t = izdusum(bos, poly[i], poly[(i + 1) % poly.length]);
        final d = (bos - t).boy;
        if (d < enKisa) {
          enKisa = d;
          q = t;
        }
      }
    }
    var lo = q, hi = bos;
    for (var i = 0; i < 5 && (hi - lo).boy > 2; i++) {
      final orta = (lo + hi) * 0.5;
      final r = await TkgmNokta.sor(y.geri(orta));
      if (r.durum == Yoklama.bos) {
        hi = orta;
      } else if (r.durum == Yoklama.parsel) {
        lo = orta;
      } else {
        break;
      }
    }
    return noktaParsel(hi, parsel);
  }

  /// Parselin her kenarından dışarı doğru (kenara dik) giderek tapuya sorar; parsel olmayan
  /// (dere değil) ilk noktaları bulur, sonra kenarlarını ikiye bölerek kesinleştirir.
  static Future<double?> _enYakinKamuAlani(Yerel y, List<List<XY>> parsel, List<List<XY>> sular) async {
    // en uzun 8 kenarın ortası ve dışa bakan dikmesi
    final kenarlar = <(double, XY, XY)>[];
    for (final poly in parsel) {
      for (var i = 0; i < poly.length; i++) {
        final a = poly[i], b = poly[(i + 1) % poly.length];
        final d = b - a;
        final l = d.boy;
        if (l < 4) continue;
        final orta = (a + b) * 0.5;
        var n = XY(-d.y / l, d.x / l);
        if (parselIcinde(orta + n * 2, parsel)) n = n * -1;
        kenarlar.add((l, orta, n));
      }
    }
    kenarlar.sort((p, q) => q.$1.compareTo(p.$1));
    final secilen = kenarlar.take(6).toList();
    bool dereUstunde(XY p) {
      for (final su in sular) {
        for (var j = 0; j + 1 < su.length; j++) {
          if ((p - izdusum(p, su[j], su[j + 1])).boy < 15) return true;
        }
      }
      return false;
    }

    // Kenar, çevre ve köy taramasında zaten "parsel yok" çıkmış noktalar: en yakını bilinir.
    // Ondan daha uzak halkalar sorulmaz (sonuç aynı kalır ya da daha yakın bir alan bulunur).
    final bilinen = <(double, XY)>[];
    for (final ll in TkgmNokta.bilinenBoslar()) {
      final p = y.p(ll);
      if (parselIcinde(p, parsel)) continue;
      final d = noktaParsel(p, parsel);
      if (d < 15 || dereUstunde(p)) continue;
      bilinen.add((d, p));
    }
    bilinen.sort((a, b) => a.$1.compareTo(b.$1));
    final ust = bilinen.isEmpty ? double.infinity : bilinen.first.$1;
    for (final ek in const [20.0, 50.0, 100.0, 180.0, 300.0, 450.0, 600.0]) {
      if (ek >= ust) break;
      final bulunan = <XY>[];
      for (final k in secilen) {
        final p = k.$2 + k.$3 * ek;
        if (noktaParsel(p, parsel) < 5) continue;
        final r = await TkgmNokta.sor(y.geri(p));
        if (r.durum == Yoklama.bos && !dereUstunde(p)) bulunan.add(p);
      }
      if (bulunan.isEmpty) continue;
      double? enKisa;
      for (final p in bulunan.take(1)) {
        final d = await _kamuKenari(y, parsel, p);
        if (enKisa == null || d < enKisa) enKisa = d;
      }
      return enKisa;
    }
    if (bilinen.isNotEmpty) return await _kamuKenari(y, parsel, bilinen.first.$2);
    return null;
  }

  /// Kenar dışları ve çevre halkası için Tapu Kadastro yoklaması (sıralı, sunucuyu yormadan).
  static Future<_TkgmSonuc> _tkgmCevre(Yerel y, List<List<XY>> parsel,
      bool Function(YoklamaSonucu) kendisi, Map<String, dynamic> teshis) async {
    var calisti = false;
    final kenarAdaylari = <(double, XY, XY)>[];
    for (final poly in parsel) {
      for (var i = 0; i < poly.length; i++) {
        final a = poly[i], b = poly[(i + 1) % poly.length];
        final d = b - a;
        final l = d.boy;
        if (l < 3) continue;
        var n = XY(-d.y / l, d.x / l);
        final orta = a + d * 0.5;
        if (parselIcinde(orta + n * 1.5, parsel)) n = n * -1;
        kenarAdaylari.add((l, orta, n));
      }
    }
    // Her kenar 10–15 m'lik parçalara bölünür; her parçanın ortasının hemen dışı tapuya sorulur.
    // Böylece yolun kenarın hangi kısmına baktığı ölçülür (en çok 16 parça; komşu parselin içine düşen
    // noktalar önceki cevaptan bilinir, tapuya tekrar sorulmaz).
    final cevre = kenarAdaylari.fold<double>(0, (t, e) => t + e.$1);
    final adim = math.max(15.0, cevre / 16);
    final parcalar = <(double, XY, XY)>[];
    for (final (l, orta, n) in kenarAdaylari) {
      final yon0 = XY(-n.y, n.x);
      final bas = orta - yon0 * (l / 2);
      final adet = math.max(1, (l / adim).round());
      for (var i = 0; i < adet; i++) {
        parcalar.add((l / adet, bas + yon0 * (l / adet * (i + 0.5)), n));
      }
    }
    final kenarlar = <_Kenar>[];
    for (final (l, orta, n) in parcalar) {
      final denemeler = <Map<String, dynamic>>[];
      YoklamaSonucu? sonuc;
      for (final m in [4.0, 10.0]) {
        final r = await TkgmNokta.sor(y.geri(orta + n * m));
        denemeler.add({'m': m, ...r.kisa()});
        if (r.durum == Yoklama.parsel) calisti = true;
        if (kendisi(r)) continue;
        sonuc = r;
        break;
      }
      final yon = XY(-n.y, n.x);
      kenarlar.add(_Kenar(l, orta, sonuc, orta + yon * (l / 2), orta - yon * (l / 2)));
      (teshis['kenar'] ??= <dynamic>[]).add({'l': l.round(), 'deneme': denemeler});
    }
    var yaricap = 0.0;
    for (final p in parsel.expand((e) => e)) {
      yaricap = math.max(yaricap, p.boy);
    }
    final komsular = <String, Map<String, dynamic>>{};
    const yonAd = ['kuzey', 'kuzeydoğu', 'doğu', 'güneydoğu', 'güney', 'güneybatı', 'batı', 'kuzeybatı'];
    String yonu(XY p) {
      final aci = (math.atan2(p.x, p.y) * 180 / math.pi + 360) % 360;
      return yonAd[((aci + 22.5) % 360 ~/ 45)];
    }

    void komsuEkle(YoklamaSonucu r) {
      if (r.durum != Yoklama.parsel || kendisi(r)) return;
      final anahtar = '${r.ozellik['mahalleAd']}|${r.adaParsel}';
      if (komsular.containsKey(anahtar)) return;
      final halka = halkalar(r.geometri);
      final xy = halka.map((h) => h.map(y.p).toList()).toList();
      if (xy.isEmpty || xy.first.length < 3) return; // sınırı gelmediyse ölçü uydurma
      final m = parselParsel(xy, parsel);
      final tum = xy.expand((e) => e).toList();
      final mx = tum.map((e) => e.x).reduce((a, b) => a + b) / tum.length;
      final my = tum.map((e) => e.y).reduce((a, b) => a + b) / tum.length;
      komsular[anahtar] = {
        'nitelik': r.nitelik,
        'grup': nitelikGrubu(r.nitelik),
        'adaParsel': r.adaParsel,
        'mevki': (r.ozellik['mevkii'] ?? r.ozellik['mevki'] ?? '').toString(),
        'm': m < 1 ? 0.0 : m,
        'yon': m < 1 ? 'bitişik' : yonu(XY(mx, my)),
        'cizgi': [
          for (final p in halka.first) [p.latitude, p.longitude]
        ],
      };
    }

    for (final k in kenarlar) {
      final r = k.sonuc;
      if (r != null) komsuEkle(r);
    }
    for (final ek in [60.0]) {
      for (var i = 0; i < 8; i++) {
        final aci = i * math.pi / 4;
        final p = XY(math.sin(aci), math.cos(aci)) * (yaricap + ek);
        final r = await TkgmNokta.sor(y.geri(p));
        if (r.durum == Yoklama.parsel) calisti = true;
        (teshis['halka'] ??= <dynamic>[]).add({'yon': yonAd[i], 'r': (yaricap + ek).round(), ...r.kisa()});
        komsuEkle(r);
      }
    }
    return _TkgmSonuc(calisti, kenarlar, komsular);
  }

  /// Parselden köy merkezine giden çizgi üzerinde 25 m arayla Tapu Kadastro'ya sorar.
  /// İlk yapı/arsa nitelikli parsel ya da kadastrosuz köy alanı (art arda boş, yol olmayan noktalar)
  /// nerede başlıyorsa oraya parselin kenarından ölçülen mesafeyi verir.
  static Future<Map<String, dynamic>> _koyHatti(Yerel y, List<List<XY>> parsel,
      bool Function(YoklamaSonucu) kendisi, List<_Yol> yollar, LatLng koy) async {
    final hedef = y.p(koy);
    // parselin köye en yakın kenar noktası
    var bas = parsel.first.first;
    var enKisa = double.infinity;
    for (final poly in parsel) {
      for (var i = 0; i < poly.length; i++) {
        final q = izdusum(hedef, poly[i], poly[(i + 1) % poly.length]);
        final d = (hedef - q).boy;
        if (d < enKisa) {
          enKisa = d;
          bas = q;
        }
      }
    }
    if (enKisa < 1) return {'m': 0.0, 'tur': 'icinde', 'noktalar': <dynamic>[]};
    final yon = (hedef - bas) * (1 / enKisa);
    final uzunluk = math.min(enKisa + 75, 1500.0);
    final noktalar = <Map<String, dynamic>>[];
    var ardBos = 0;
    XY? ilkBos;
    for (var d = 15.0; d <= uzunluk; d += 35) {
      final p = bas + yon * d;
      if (parselIcinde(p, parsel)) continue;
      // köye doğru ölçüm en çok 12 gerçek tapu sorgusu harcar (bilinen parselin içine düşenler sayılmaz)
      if ((TkgmNokta.asamaSayac['koyHatti'] ?? 0) >= 12) return {'tur': 'bilinmiyor', 'noktalar': noktalar};
      final ll = y.geri(p);
      final r = await TkgmNokta.sor(ll);
      var yolUstu = false;
      for (final yol in yollar.take(80)) {
        for (var i = 0; i + 1 < yol.cizgi.length; i++) {
          if ((p - izdusum(p, yol.cizgi[i], yol.cizgi[i + 1])).boy < 10) {
            yolUstu = true;
            break;
          }
        }
        if (yolUstu) break;
      }
      final grup = r.durum == Yoklama.parsel ? nitelikGrubu(r.nitelik) : '';
      noktalar.add({
        'lat': ll.latitude,
        'lon': ll.longitude,
        'd': r.durum.name,
        if (r.durum == Yoklama.parsel) 'n': r.nitelik,
        if (r.durum == Yoklama.parsel) 'p': r.adaParsel,
      });
      if (r.durum == Yoklama.parsel && !kendisi(r) && grup == 'yapi') {
        return {
          'm': noktaParsel(p, parsel),
          'tur': 'yapi',
          'nitelik': r.nitelik,
          'adaParsel': r.adaParsel,
          'lat': ll.latitude,
          'lon': ll.longitude,
          'noktalar': noktalar,
        };
      }
      if (r.durum == Yoklama.bos && !yolUstu) {
        ardBos++;
        ilkBos ??= p;
        if (ardBos >= 2) {
          final ilk = ilkBos;
          final ilkLl = y.geri(ilk);
          return {
            'm': noktaParsel(ilk, parsel),
            'tur': 'kadastrosuz',
            'lat': ilkLl.latitude,
            'lon': ilkLl.longitude,
            'noktalar': noktalar,
          };
        }
      } else {
        ardBos = 0;
        ilkBos = null;
      }
      if (r.durum == Yoklama.bilinmiyor) {
        return {'tur': 'bilinmiyor', 'noktalar': noktalar};
      }
    }
    return {'tur': 'bulunamadi', 'arananM': uzunluk, 'noktalar': noktalar};
  }

  /// Bölgenin önemli yerleri (resmi adlarla eşleşen merkezler + plaj, tarihi yer, ulaşım, sanayi).
  static Future<List<Map<String, dynamic>>> _merkezler({
    required Yerel y,
    required List<List<XY>> parsel,
    required List<Map<String, dynamic>> yerler,
    required List<Map<String, dynamic>> ozel,
    required List<Map<String, dynamic>> ozelYerler,
    required String ilAd,
    required String ilceAd,
    required String mahalleAd,
    required List<String> ilceAdlari,
    required List<String> ilAdlari,
    required Map<String, dynamic> teshis,
    required void Function(String) hata,
  }) async {
    final secilen = <Map<String, dynamic>>[];
    void ekle(Map<String, dynamic>? m, String etiket, String grup) {
      if (m == null) return;
      if (secilen.any((x) =>
          x['ad'] == m['ad'] && ((x['lat'] as double) - (m['lat'] as double)).abs() < 0.01)) {
        return;
      }
      secilen.add({...m, 'etiket': etiket, 'grup': grup});
    }

    yerler.sort((a, b) => (a['kusM'] as double).compareTo(b['kusM'] as double));
    Map<String, dynamic>? adla(String ad, Set<String> turler, double enFazla) {
      final hedef = adSade(ad);
      for (final m in yerler) {
        if (!turler.contains(m['place'])) continue;
        if ((m['kusM'] as double) > enFazla) continue;
        if (_ayniAd(m['ad'] as String, hedef)) return m;
      }
      return null;
    }

    Future<Map<String, dynamic>?> adresle(String sorgu, double enFazla) async {
      Map<String, dynamic>? n;
      try {
        n = await _nominatim(sorgu, yakinLat: y.lat0, yakinLon: y.lon0);
      } catch (_) {}
      teshis['adres:$sorgu'] = n == null ? 'yok' : '${n['ad']}';
      if (n == null) return null;
      final p = y.xy(n['lat'] as double, n['lon'] as double);
      final d = noktaParsel(p, parsel);
      if (d > enFazla) return null;
      return {...n, 'kusM': d, 'place': 'adres'};
    }

    const tumYer = {'village', 'hamlet', 'neighbourhood', 'suburb', 'quarter', 'town', 'city'};
    // Parselin tapuda bağlı olduğu köyün merkezi parsele en çok 15 km kuş uçuşu uzakta olabilir. Daha uzaktaki
    // aynı adlı yer başka bir köydür (Hanpaşa / Akhisar kontrolü: 61 km yazıyordu). Bulunamazsa satır yazılmaz.
    const koyEnFazla = 15000.0;
    var koy = adla(mahalleAd, tumYer, koyEnFazla);
    final ikinciAd = adParantez(mahalleAd);
    if (koy == null && ikinciAd != null) koy = adla(ikinciAd, tumYer, koyEnFazla);
    for (final q in [
      '$mahalleAd, $ilceAd, $ilAd',
      '${adSade(mahalleAd)}, $ilceAd, $ilAd',
      '${adSade(mahalleAd)} köyü, $ilceAd',
      '${adSade(mahalleAd)}, $ilceAd',
    ]) {
      if (koy != null) break;
      final n = await adresle(q, koyEnFazla);
      // adres servisi başka bir yeri verirse kullanma: adı eşleşmeli
      if (n != null &&
          (_ayniAd('${n['ad']}', mahalleAd) || (ikinciAd != null && _ayniAd('${n['ad']}', ikinciAd)))) {
        koy = n;
      }
    }
    // Tapudaki ad haritadakinden bir harf farklı olabilir (Musakça kontrolü: tapuda "Musakça", haritada "Misakça").
    // Yalnızca parselin noktasının ADRESİ (Nominatim) o köyü gösteriyorsa ve fark tek harfse aynı köy sayılır;
    // köy merkezi o adla 15 km içinde aranır (ad + adres + uzaklık birlikte tutmalı, 19. kural).
    if (koy == null) {
      try {
        final o = y.geri(XY(0, 0));
        final adres = await _adresGeri(o.latitude, o.longitude, 14);
        teshis['koyAdres'] = adres;
        for (final alan in const ['village', 'hamlet', 'suburb', 'quarter', 'neighbourhood', 'town']) {
          final a = '${adres?[alan] ?? ''}'.trim();
          if (a.isEmpty || !birHarfFarkli(a, mahalleAd)) continue;
          koy = adla(a, tumYer, koyEnFazla);
          if (koy == null) {
            final n = await adresle('$a, $ilceAd, $ilAd', koyEnFazla);
            if (n != null && _ayniAd('${n['ad']}', a)) koy = n;
          }
          if (koy != null) {
            teshis['koyAdFarki'] = '$mahalleAd → $a';
            break;
          }
        }
      } catch (_) {}
    }
    if (koy != null) {
      ekle({...koy, 'ad': mahalleAd}, 'Bağlı olduğu köy / mahalle', 'koy');
    } else {
      hata('$mahalleAd köy/mahalle merkezi haritada bulunamadı.');
    }
    final ilceSade = adSade(ilceAd);
    // adres servisinden gelen yer yalnızca adı tutuyorsa kullanılır
    Future<Map<String, dynamic>?> adlaAdres(String ad, String sorgu, double enFazla) async {
      final n = await adresle(sorgu, enFazla);
      // il / bölge sınırının ortası bir yerleşim merkezi değildir
      if (n != null && const {'province', 'state', 'region', 'county'}.contains(n['adresTipi'])) return null;
      return n != null && _ayniAd('${n['ad']}', ad) ? n : null;
    }

    // haritadan ada göre ayrıca sor (genel bölge sorgusu yanıt vermediyse)
    Future<Map<String, dynamic>?> adlaHarita(String ad, double enFazla) async {
      try {
        final el = await _overpassGetir(
            '[out:json][timeout:25];node[place~"^(city|town)\$"]["name"="${ad.replaceAll('"', '')}"](around:${enFazla.round()},${y.lat0},${y.lon0});out qt;',
            sn: 30);
        for (final e in el) {
          if (e is! Map || e['lat'] == null) continue;
          final p = y.xy((e['lat'] as num).toDouble(), (e['lon'] as num).toDouble());
          return {'ad': ad, 'lat': (e['lat'] as num).toDouble(), 'lon': (e['lon'] as num).toDouble(),
                  'kusM': noktaParsel(p, parsel), 'place': 'town'};
        }
      } catch (_) {}
      return null;
    }

    Map<String, dynamic>? ilceM;
    if (ilceSade != 'merkez') {
      ilceM = adla(ilceAd, {'town', 'city', 'village', 'suburb'}, 150000) ??
          await adlaHarita(ilceAd, 150000) ??
          await adlaAdres(ilceAd, '$ilceAd, $ilAd', 150000);
    }
    final ilM = adla(ilAd, {'city', 'town'}, 300000) ??
        await adlaHarita(ilAd, 300000) ??
        await adlaAdres(ilAd, '$ilAd, Türkiye', 300000);
    if (ilceM != null) {
      ekle(ilceM, 'İlçe merkezi', 'ilce');
    } else if (ilceSade == 'merkez' && ilM != null) {
      // ilçenin adı gerçekten "Merkez" ise merkezi il merkezidir
      ekle(ilM, 'İlçe merkezi (il merkezi)', 'ilce');
    } else {
      hata('$ilceAd ilçe merkezi haritada bulunamadı (il merkezi onun yerine konmadı).');
    }
    if (ilM != null) ekle(ilM, 'İl merkezi', 'il');
    final digerIlce = ilceAdlari.map(adSade).where((a) => a != ilceSade && a != 'merkez').toSet();
    // başka bir ilçenin merkezi, parselin bağlı olduğu ilçe merkezinden daha yakınsa gösterilir
    final ilceKus = (ilceM ?? ilM)?['kusM'] as double? ?? double.infinity;
    var say = 0;
    for (final m in yerler) {
      if (say >= 2) break;
      if ((m['kusM'] as double) >= ilceKus) break;
      if ((m['place'] == 'town' || m['place'] == 'city') &&
          digerIlce.contains(adSade(m['ad'] as String))) {
        ekle(m, 'Daha yakın ilçe merkezi', 'yerlesim');
        say++;
      }
    }
    final digerIl = ilAdlari.map(adSade).where((a) => a != adSade(ilAd)).toSet();
    say = 0;
    final ilKus = ilM?['kusM'] as double? ?? double.infinity;
    for (final m in yerler) {
      if (say >= 1) break;
      if ((m['kusM'] as double) >= ilKus) break;
      if (m['place'] == 'city' && digerIl.contains(adSade(m['ad'] as String))) {
        ekle(m, 'Komşu il merkezi', 'yerlesim');
        say++;
      }
    }
    // bölgesel önemli yerler: her türden en yakınlar
    const adet = {
      'Plaj / sahil': 1,
      'Tarihi / turistik yer': 3,
      'Havalimanı': 3, // kuş uçuşu en yakın üç yolcu havalimanı; yol tarifinden sonra araçla en yakını kalır
      'Liman / feribot': 1,
      'Organize sanayi': 1,
      'Otoyol bağlantısı': 1,
    };
    final sayac = <String, int>{};
    // aynı yerin parçaları (aynı ören yerinde hamam, tiyatro...) 600 m içinde ayrı satır olmaz; biri yabancı dilde
    // adlıysa ("Roman Baths (Parion)") Türkçe adlı olan kalır (kalıcı denetim, 41. madde)
    bool yabanci(String s) => yabanciAd(s);
    for (final o in ozel) {
      final tur = o['tur'] as String;
      final n = sayac[tur] ?? 0;
      if (tur == 'Tarihi / turistik yer') {
        final olat = (o['lat'] as num?)?.toDouble(), olon = (o['lon'] as num?)?.toDouble();
        final yakin = olat == null || olon == null
            ? null
            : secilen.where((x) =>
                x['etiket'] == tur &&
                x['lat'] is num &&
                _kmArasi(olat, olon, (x['lat'] as num).toDouble(), (x['lon'] as num).toDouble()) < 0.6).firstOrNull;
        if (yakin != null) {
          if (yabanci('${yakin['ad']}') && !yabanci('${o['ad']}')) {
            secilen[secilen.indexOf(yakin)] = {...o, 'etiket': tur, 'grup': 'bolge'};
          }
          continue;
        }
      }
      if (n >= (adet[tur] ?? 0)) continue;
      if (secilen.any((x) => x['ad'] == o['ad'])) continue;
      sayac[tur] = n + 1;
      ekle(o, tur, 'bolge');
    }
    // kullanıcının eklediği yerler
    for (final o in ozelYerler) {
      final lat = (o['lat'] as num).toDouble(), lon = (o['lon'] as num).toDouble();
      final d = noktaParsel(y.xy(lat, lon), parsel);
      ekle({'ad': o['ad'], 'lat': lat, 'lon': lon, 'kusM': d}, 'Sorguladığın yer', 'ozel');
    }
    return secilen;
  }

  /// Köy/ilçe nüfusu: Wikidata (TÜİK kaynaklı nüfus kayıtları), yılıyla.
  // ------------------------------------------------ Çevre Düzeni Planı (Bakanlığın açık plan servisi)
  // Parselin orta noktasındaki plan kararı (tarım arazisi, orman, yerleşme, sit vb.) olduğu gibi alınır.
  // Servis 29 planlama bölgesini kapsar; ili kapsamayan ya da cevap vermeyen durumda satır hiç gösterilmez.
  static const _cdpServis = {
    'adiyaman': 'asd', 'sanliurfa': 'asd', 'diyarbakir': 'asd', 'amasya': 'amasya',
    'antalya': 'abi', 'burdur': 'abi', 'isparta': 'abi', 'ardahan': 'akia', 'kars': 'akia', 'igdir': 'akia',
    'agri': 'akia', 'aydin': 'amd', 'mugla': 'amd', 'denizli': 'amd', 'balikesir': 'cb', 'canakkale': 'cb',
    'bartin': 'zbk', 'zonguldak': 'zbk', 'karabuk': 'zbk', 'bilecik': 'bilecik', 'bolu': 'bolu',
    'erzurum': 'eeb', 'erzincan': 'eeb', 'bayburt': 'eeb', 'izmir': 'im', 'manisa': 'im', 'kirikkale': 'kirikkale',
    'kirsehir': 'knna', 'nigde': 'knna', 'nevsehir': 'knna', 'aksaray': 'knna', 'kilis': 'kilis',
    'konya': 'kk', 'karaman': 'kk', 'malatya': 'mebt', 'elazig': 'mebt', 'bingol': 'mebt', 'tunceli': 'mebt',
    'mardin': 'mbssh', 'batman': 'mbssh', 'siirt': 'mbssh', 'sirnak': 'mbssh', 'hakkari': 'mbssh',
    'mersin': 'ma', 'adana': 'ma', 'mus': 'mbv', 'bitlis': 'mbv', 'van': 'mbv', 'ordu': 'otrgga',
    'trabzon': 'otrgga', 'rize': 'otrgga', 'gumushane': 'otrgga', 'giresun': 'otrgga', 'artvin': 'otrgga',
    'osmaniye': 'osmaniye', 'samsun': 'sct', 'corum': 'sct', 'tokat': 'sct', 'sinop': 'skc', 'kastamonu': 'skc',
    'cankiri': 'skc', 'tekirdag': 'ergene', 'kirklareli': 'ergene', 'edirne': 'ergene', 'usak': 'usak',
    'yalova': 'yalova', 'yozgat': 'ysk', 'sivas': 'ysk', 'kayseri': 'ysk',
  };

  /// Plan satırı neden gelmedi (analiz süresi kartında gösterilir; afişe girmez)
  static String? planNeden;
  static final _cdpYetenek = <String, String>{};
  static final _cdpBicim = <String, String>{};

  /// Çevre düzeni planında parselin ÇEVRESİNDEKİ kararlar (kullanıcı isteği: Örtülüce'nin yanındaki planlı
  /// depolama alanı / liman / demiryolu parselin noktasında olmadığı için görünmüyordu). Aynı resmî servis,
  /// parselin çevresinde 4 km yarıçaplı dairede 800 m aralıklı noktalarda sorulur; parselin kendi kararlarından
  /// FARKLI her karar en yakın uzaklığı ve yönüyle olduğu gibi yazılır (karar türü listesi / elemesi yok).
  static Future<List<Map<String, dynamic>>> _planCevre(String ilAd, double lat, double lon,
      List<Map<String, dynamic>> kendi, {double km = 4, double aralik = 0.8}) async {
    final kendiAd = {for (final k in kendi) trKucuk('${k['deger']}')};
    final dLat = 1 / 110.574, dLon = 1 / (111.320 * math.cos(lat * math.pi / 180));
    final noktalar = <(double, double, double, int)>[]; // lat, lon, km, yön
    final n = (km / aralik).floor();
    for (var i = -n; i <= n; i++) {
      for (var j = -n; j <= n; j++) {
        final dx = j * aralik, dy = i * aralik, d = math.sqrt(dx * dx + dy * dy);
        if (d == 0 || d > km) continue;
        final yon = ((math.atan2(dx, dy) * 180 / math.pi + 360 + 22.5) % 360) ~/ 45;
        noktalar.add((lat + dy * dLat, lon + dx * dLon, d, yon));
      }
    }
    noktalar.sort((a, b) => a.$3.compareTo(b.$3));
    final bulunan = <String, Map<String, dynamic>>{};
    final eskiNeden = planNeden;
    var sira = 0, hata = 0;
    Future<void> isci() async {
      while (sira < noktalar.length) {
        final p = noktalar[sira++];
        try {
          final l = await _cevreDuzeniPlaniIc(ilAd, p.$1, p.$2).timeout(const Duration(seconds: 30));
          for (final k in l) {
            final ad = trKucuk('${k['deger']}');
            if (kendiAd.contains(ad)) continue;
            final o = bulunan[ad];
            if (o == null || (o['km'] as double) > p.$3) {
              bulunan[ad] = {...k, 'km': p.$3, 'yon': _yonAd[p.$4]};
            }
          }
        } catch (_) {
          hata++;
        }
      }
    }

    await Future.wait([for (var i = 0; i < 6; i++) isci()]);
    planNeden = eskiNeden;
    if (bulunan.isEmpty && hata > noktalar.length ~/ 2) throw Exception('plan servisi çevre sorularına yanıt vermedi');
    final l = bulunan.values.toList()..sort((a, b) => (a['km'] as double).compareTo(b['km'] as double));
    return l.take(10).toList();
  }

  static const _yonAd = ['kuzey', 'kuzeydoğu', 'doğu', 'güneydoğu', 'güney', 'güneybatı', 'batı', 'kuzeybatı'];

  /// Deneme için dışa açık.
  static Future<List<Map<String, dynamic>>> planNoktaDene(String ilAd, double lat, double lon) =>
      _cevreDuzeniPlaniIc(ilAd, lat, lon);
  static Future<List<Map<String, dynamic>>> planCevreDene(String ilAd, double lat, double lon) async =>
      _planCevre(ilAd, lat, lon, await _cevreDuzeniPlaniIc(ilAd, lat, lon));

  static Future<List<Map<String, dynamic>>> _cevreDuzeniPlani(String ilAd, double lat, double lon) async {
    planNeden = null;
    try {
      final l = await _cevreDuzeniPlaniIc(ilAd, lat, lon);
      if (l.isEmpty) planNeden ??= 'plan servisi bu nokta için kayıt döndürmedi';
      return l;
    } catch (e) {
      planNeden = 'plan servisi: $e';
      rethrow;
    }
  }

  static Future<List<Map<String, dynamic>>> _cevreDuzeniPlaniIc(String ilAd, double lat, double lon) async {
    final kod = _cdpServis[_slug(ilAd).replaceAll('-', '')];
    if (kod == null) {
      planNeden = '$ilAd için plan servisi yok';
      return const [];
    }
    final adres = 'https://tucbs-public-api.csb.gov.tr/csb_cdp_${kod}_wms';
    const ua = {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'};
    var x = _cdpYetenek[adres];
    if (x == null) {
      final cap = await http
          .get(Uri.parse('$adres?service=WMS&request=GetCapabilities&version=1.1.1'), headers: ua)
          .timeout(const Duration(seconds: 25));
      if (cap.statusCode != 200) {
        planNeden = 'plan servisi yanıtı ${cap.statusCode}';
        return const [];
      }
      x = utf8.decode(cap.bodyBytes, allowMalformed: true);
      _cdpYetenek[adres] = x;
    }
    // sorgulanabilir katmanlar: ad → başlık
    final katmanlar = <String, String>{};
    for (final m in RegExp(r'<Layer[^>]*queryable="1"[^>]*>\s*<Name>([^<]+)</Name>\s*<Title>([^<]*)</Title>').allMatches(x)) {
      katmanlar[m.group(1)!.trim()] = _xmlDuz(m.group(2)!.trim());
    }
    if (katmanlar.isEmpty) {
      for (final m in RegExp(r'<Name>([^<]+)</Name>\s*<Title>([^<]*)</Title>').allMatches(x).skip(1)) {
        katmanlar[m.group(1)!.trim()] = _xmlDuz(m.group(2)!.trim());
      }
    }
    if (katmanlar.isEmpty) {
      planNeden = 'plan servisinde katman okunamadı (${x.length} harf)';
      return const [];
    }
    final bicimler = RegExp(r'<GetFeatureInfo>([\s\S]*?)</GetFeatureInfo>').firstMatch(x)?.group(1) ?? '';
    final d = 0.0004;
    final adlar = katmanlar.keys.join(',');
    final sonuc = <Map<String, dynamic>>[];
    final gorulen = <String>{};
    final denenen = <String>[];
    // Örtülüce (15 Aralık 2026): servis üç biçimde de 343 harflik aynı cevabı verdi (plan boş göründü). Cevabın
    // kendisi teşhise yazılır ve istek başka biçimlerde de denenir: WMS 1.3.0 (enlem-boylam sırası), Web Mercator,
    // katmanlar tek tek. İlk dolu cevabın biçimi saklanır, çevre taraması onu kullanır.
    final mx = lon * 20037508.34 / 180;
    final my = math.log(math.tan((90 + lat) * math.pi / 360)) / (math.pi / 180) * 20037508.34 / 180;
    const dm = 45.0;
    final turler = <String, Map<String, String> Function(String)>{
      '111': (k) => {'version': '1.1.1', 'srs': 'EPSG:4326', 'bbox': '${lon - d},${lat - d},${lon + d},${lat + d}', 'x': '50', 'y': '50', 'layers': k, 'query_layers': k},
      '130': (k) => {'version': '1.3.0', 'crs': 'EPSG:4326', 'bbox': '${lat - d},${lon - d},${lat + d},${lon + d}', 'i': '50', 'j': '50', 'layers': k, 'query_layers': k},
      '3857': (k) => {'version': '1.1.1', 'srs': 'EPSG:3857', 'bbox': '${mx - dm},${my - dm},${mx + dm},${my + dm}', 'x': '50', 'y': '50', 'layers': k, 'query_layers': k},
    };
    final denemeler = <(String, String, String)>[]; // tür, katmanlar, biçim
    final sabit = _cdpBicim[adres];
    if (sabit != null) {
      final p = sabit.split('|');
      denemeler.add((p[0], p[1] == '*' ? adlar : p[1], p[2]));
    } else {
      final bicimListe = ['application/json', 'text/xml', 'application/vnd.ogc.gml', 'text/plain', 'text/html']
          .where((b) => bicimler.isEmpty || bicimler.contains(b))
          .toList();
      for (final tur in turler.keys) {
        for (final b in bicimListe) {
          denemeler.add((tur, adlar, b));
        }
      }
      // katmanlar tek tek (bazı sunucular çoklu sorguda boş döner)
      for (final k in katmanlar.keys.take(12)) {
        denemeler.add(('111', k, bicimListe.contains('text/plain') ? 'text/plain' : bicimListe.first));
      }
    }
    String? ornek;
    for (final (tur, kat, bicim) in denemeler) {
      final u = Uri.parse(adres).replace(queryParameters: {
        'service': 'WMS', 'request': 'GetFeatureInfo', 'styles': '', 'width': '101', 'height': '101',
        'info_format': bicim, 'feature_count': '20', 'format': 'image/png', ...turler[tur]!(kat),
      });
      final http.Response r;
      try {
        r = await http.get(u, headers: ua).timeout(const Duration(seconds: 25));
      } catch (e) {
        denenen.add('$tur/$bicim:hata');
        continue;
      }
      if (r.statusCode != 200) {
        denenen.add('$tur/$bicim:${r.statusCode}');
        continue;
      }
      final t = utf8.decode(r.bodyBytes, allowMalformed: true);
      denenen.add('$tur/$bicim:${t.length}');
      // Örtülüce (15 Aralık 2026): servis hata raporu (ServiceExceptionReport) döndürüyordu; içindeki
      // xmlns="http://www.opengis.net/ogc" satırı plan kararı diye yazıldı. Hata raporu karar değildir: metni teşhise yazılır.
      if (t.contains('ServiceException') || t.contains('ExceptionReport')) {
        final hataMetni = RegExp(r'<(?:\w+:)?(?:ServiceException|ExceptionText)[^>]*>([\s\S]*?)</').firstMatch(t)?.group(1);
        final kod = RegExp(r'code="([^"]*)"').firstMatch(t)?.group(1);
        ornek ??= 'hata${kod == null ? '' : ' $kod'}: ${_xmlDuz((hataMetni ?? t).replaceAll(RegExp(r'\s+'), ' ').trim())}';
        if (ornek.length > 180) ornek = ornek.substring(0, 180);
        continue;
      }
      ornek ??= t.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (ornek.length > 180) ornek = ornek.substring(0, 180);
      // alan adı → değer çiftleri (Esri: <FIELDS a="b"/>, GML: <x:alan>değer</x:alan>, düz metin: alan = değer)
      final ciftler = <(String, String, String)>[]; // (katman başlığı, alan, değer)
      var katman = '';
      // GeoJSON cevabı: features[].properties
      if (bicim == 'application/json') {
        try {
          final j = jsonDecode(t);
          for (final f in (j is Map ? (j['features'] as List? ?? const []) : const [])) {
            if (f is! Map) continue;
            final id = '${f['id'] ?? ''}';
            final kat = id.contains('.') ? id.substring(0, id.lastIndexOf('.')) : id;
            final kb = katmanlar[kat] ?? katmanlar.entries.where((e) => e.key.endsWith(':$kat')).map((e) => e.value).firstOrNull ?? kat;
            for (final e in ((f['properties'] as Map?) ?? const {}).entries) {
              if (e.value is String) ciftler.add((kb, '${e.key}', e.value as String));
            }
          }
        } catch (_) {}
      }
      for (final m in RegExp(r'<(?:FeatureInfoCollection|esri_wms:FeatureInfoCollection)[^>]*layername="([^"]*)"|'
              r'<FIELDS\s([^>]*)/?>|'
              r'<(?:\w+:)?FieldName>([^<]*)</(?:\w+:)?FieldName>\s*<(?:\w+:)?FieldValue>([^<]*)</(?:\w+:)?FieldValue>|'
              r'<(?:\w+:)?(\w+)>([^<>]{2,120})</(?:\w+:)?\5>|^\s*([\wÇĞİÖŞÜçğıöşü_]+)\s*=\s*(.+)$',
              multiLine: true)
          .allMatches(t)) {
        if (m.group(3) != null) {
          ciftler.add((katman, m.group(3)!.trim(), _xmlDuz(m.group(4)!.trim())));
          continue;
        }
        if (m.group(5) != null && RegExp(r'^Field(Name|Value)$').hasMatch(m.group(5)!)) continue;
        if (m.group(1) != null) {
          katman = katmanlar[m.group(1)!] ?? m.group(1)!;
        } else if (m.group(2) != null) {
          for (final a in RegExp(r'([\w]+)="([^"]*)"').allMatches(m.group(2)!)) {
            ciftler.add((katman, a.group(1)!, _xmlDuz(a.group(2)!)));
          }
        } else if (m.group(5) != null) {
          ciftler.add((katman, m.group(5)!, _xmlDuz(m.group(6)!.trim())));
        } else if (m.group(7) != null) {
          ciftler.add((katman, m.group(7)!, m.group(8)!.trim()));
        }
      }
      for (final c in ciftler) {
        final alan = trKucuk(c.$2), deger = c.$3.trim();
        // kimlik, sayı, tarih, geometri alanları ve boş değerler plan kararı değildir
        if (RegExp(r'objectid|^fid$|^id$|shape|geom|alan$|area|length|uzunluk|tarih|date|globalid|kod$|code').hasMatch(alan)) continue;
        if (deger.isEmpty || deger.toLowerCase() == 'null' || !RegExp(r'[A-Za-zÇĞİÖŞÜçğıöşü]{3}').hasMatch(deger)) continue;
        // XML ad alanı / şema bağlantısı / adres plan kararı değildir
        if (RegExp(r'^xmlns|schemalocation|^version$|^encoding$').hasMatch(alan)) continue;
        if (RegExp(r'^"?(https?:|www\.)', caseSensitive: false).hasMatch(deger)) continue;
        if (deger.length > 120) continue;
        if (!gorulen.add(trKucuk(deger))) continue;
        sonuc.add({
          'katman': c.$1,
          'deger': deger,
          'sit': RegExp(r'(^|[^a-zçğıöşü])sit($|[^a-zçğıöşü])|koruma alan|arkeolojik|doğal sit|kentsel sit').hasMatch(trKucuk('${c.$1} $deger')),
        });
      }
      if (sonuc.isNotEmpty) {
        // çevre taraması aynı biçimle tek istekte sorar (tek katmanlı denemede de bütün katmanlar o biçimle sorulur)
        _cdpBicim[adres] = '$tur|${kat == adlar ? '*' : kat}|$bicim';
        break;
      }
    }
    if (sonuc.isEmpty) {
      planNeden = 'plan servisi boş döndü (${denenen.take(8).join(', ')}${denenen.length > 8 ? '…' : ''})'
          '${ornek == null ? '' : ' · cevap: $ornek'}';
    }
    return sonuc.take(6).toList();
  }

  static String _xmlDuz(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)));

  /// İki yer adı aynı mı: büyük/küçük harf, Türkçe harf, boşluk / tire ve "köyü / mahallesi" eki farkı sayılmaz.
  /// Tapudaki köy adının haritadaki / haberlerdeki öbür yazılışı ("Musakça" → "Misakça"): parselin noktasının
  /// adresinde tapudaki addan TEK harf farklı bir köy / mahalle adı varsa o döner (yoksa null). Köy Özeti metin
  /// kaynaklarını (haber, Vikipedi, duyuru) iki adla da arar.
  static Future<String?> koyAdVaryanti(double lat, double lon, String mahalleAd) async {
    final adres = await _adresGeri(lat, lon, 14);
    for (final alan in const ['village', 'hamlet', 'suburb', 'quarter', 'neighbourhood', 'town']) {
      final a = '${adres?[alan] ?? ''}'.trim();
      if (a.isNotEmpty && birHarfFarkli(a, mahalleAd)) return a;
    }
    return null;
  }

  /// İki yer adı (boşluk, Türkçe harf, "köyü / mahallesi" farkı sayılmadan) tam olarak bir harf farklı mı
  /// (bir harf değişmiş, eklenmiş ya da düşmüş). Kısa adlarda (5 harften az) kullanılmaz.
  static bool birHarfFarkli(String a, String b) {
    String sade(String x) => _slug(adSade(x)).replaceAll(RegExp(r'[^a-z]'), '');
    final x = sade(a), y = sade(b);
    if (x == y || x.length < 5 || y.length < 5 || (x.length - y.length).abs() > 1) return false;
    var i = 0, j = 0, fark = 0;
    while (i < x.length && j < y.length) {
      if (x[i] == y[j]) {
        i++;
        j++;
        continue;
      }
      if (++fark > 1) return false;
      if (x.length > y.length) {
        i++;
      } else if (y.length > x.length) {
        j++;
      } else {
        i++;
        j++;
      }
    }
    return fark + (x.length - i) + (y.length - j) == 1;
  }

  static bool _ayniAd(String a, String b) =>
      _slug(adSade(a)).replaceAll('-', '') == _slug(adSade(b)).replaceAll('-', '');

  static String slug(String s) => _slug(s);
  static String _slug(String s) {
    const harf = {
      'ç': 'c', 'ğ': 'g', 'ı': 'i', 'i̇': 'i', 'ö': 'o', 'ş': 's', 'ü': 'u', 'â': 'a', 'î': 'i', 'û': 'u',
    };
    var t = trKucuk(s);
    harf.forEach((k, v) => t = t.replaceAll(k, v));
    t = t.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    return t.replaceAll(RegExp(r'^-+|-+$'), '');
  }

  /// Sayfadaki "Yıl | Toplam (| Erkek | Kadın)" tablosunu satır satır okur: {yıl: toplam}.
  /// Başka tablo ya da metin okunmaz. Erkek+kadın toplamı tutmayan satır, ya da yılları
  /// art arda olmayan tablo şüpheli sayılır ve boş döner (gösterilmez).
  static Map<int, int> _yilTablosu(String html) {
    String duz(String s) => s
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    int? sayiOku(String s) =>
        RegExp(r'^(\d{1,3}(\.\d{3})+|\d+)$').hasMatch(s) ? int.parse(s.replaceAll('.', '')) : null;
    var enIyi = <int, int>{};
    // 1) nufusune.com: <div role="row"> içinde <div role="cell"> hücreleri (Yıl | Toplam | Erkek | Kadın)
    if (trKucuk(html).contains('toplam')) {
      final yillar = <int, int>{};
      var bozuk = false;
      final hucreRe = RegExp(r'role="(?:cell|columnheader)"[^>]*>([\s\S]*?)</div>', caseSensitive: false);
      for (final sat in RegExp(r'role="row"[^>]*>([\s\S]*?)</div>\s*</div>', caseSensitive: false).allMatches(html)) {
        final h = [for (final c in hucreRe.allMatches(sat.group(1)! + '</div>')) duz(c.group(1)!)];
        if (h.length < 2 || !RegExp(r'^20\d\d$').hasMatch(h[0])) continue;
        final yil = int.parse(h[0]);
        // sayfadaki gelecek yıl projeksiyonları (tahmin) alınmaz
        if (yil > DateTime.now().year) continue;
        final top = sayiOku(h[1]);
        if (top == null) {
          bozuk = true;
          continue;
        }
        if (h.length >= 4) {
          final e = sayiOku(h[2]), k = sayiOku(h[3]);
          if (e != null && k != null && e + k != top) bozuk = true;
        }
        // aynı yıl iki kez geçerse (başka tablo) ilki alınır
        yillar.putIfAbsent(yil, () => top);
      }
      if (!bozuk && yillar.length >= 2) {
        final s = yillar.keys.toList()..sort();
        var ardArda = true;
        for (var i = 1; i < s.length; i++) {
          if (s[i] - s[i - 1] != 1) ardArda = false;
        }
        if (ardArda) enIyi = yillar;
      }
    }
    // 2) klasik <table> tabloları
    for (final t in RegExp(r'<table[\s\S]*?</table>', caseSensitive: false).allMatches(html)) {
      final tablo = t.group(0)!;
      final satirlar = RegExp(r'<tr[\s\S]*?</tr>', caseSensitive: false).allMatches(tablo).toList();
      if (satirlar.isEmpty) continue;
      final baslik = trKucuk(duz(satirlar.first.group(0)!));
      if (!baslik.contains('yıl') || !baslik.contains('toplam')) continue;
      final yillar = <int, int>{};
      var bozuk = false;
      for (final tr in satirlar) {
        final hucreler = [
          for (final h in RegExp(r'<t[dh][^>]*>([\s\S]*?)</t[dh]>', caseSensitive: false)
              .allMatches(tr.group(0)!))
            duz(h.group(1)!)
        ];
        if (hucreler.length < 2 || !RegExp(r'^20\d\d$').hasMatch(hucreler[0])) continue;
        final yil = int.parse(hucreler[0]);
        final top = sayiOku(hucreler[1]);
        if (top == null) {
          bozuk = true;
          continue;
        }
        if (hucreler.length >= 4) {
          final e = sayiOku(hucreler[2]), k = sayiOku(hucreler[3]);
          if (e != null && k != null && e + k != top) bozuk = true;
        }
        yillar[yil] = top;
      }
      if (bozuk || yillar.length < 2) continue;
      final s = yillar.keys.toList()..sort();
      var ardArda = true;
      for (var i = 1; i < s.length; i++) {
        if (s[i] - s[i - 1] != 1) ardArda = false;
      }
      if (ardArda && yillar.length > enIyi.length && enIyi.isEmpty) enIyi = yillar;
    }
    return enIyi;
  }

  /// İl nüfusu: TÜİK ADNKS (nufusune.com il sayfası), en güncel yıl.
  static Future<Map<String, dynamic>?> _ilNufusTuik(String il) async {
    final ilS = _slug(il);
    if (ilS.isEmpty) return null;
    final url = 'https://www.nufusune.com/$ilS-nufusu';
    final r = await http.get(Uri.parse(url), headers: const {
      'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
      'Accept-Language': 'tr-TR,tr;q=0.9',
    }).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    final yillar = _yilTablosu(utf8.decode(r.bodyBytes, allowMalformed: true));
    if (yillar.isEmpty) return null;
    final son = yillar.keys.reduce(math.max);
    return {'nufus': yillar[son], 'yil': '$son', 'kaynak': 'TÜİK ADNKS (nufusune.com)', 'url': url};
  }

  /// Büyükşehirlerde şehir merkezini oluşturan merkez ilçeler (diğer illerde "Merkez" ilçe).
  static const Map<String, List<String>> _merkezIlceler = {
    'adana': ['Seyhan', 'Yüreğir', 'Çukurova', 'Sarıçam'],
    'ankara': ['Altındağ', 'Çankaya', 'Etimesgut', 'Gölbaşı', 'Keçiören', 'Mamak', 'Pursaklar', 'Sincan', 'Yenimahalle'],
    'antalya': ['Aksu', 'Döşemealtı', 'Kepez', 'Konyaaltı', 'Muratpaşa'],
    'aydin': ['Efeler'],
    'balikesir': ['Altıeylül', 'Karesi'],
    'bursa': ['Osmangazi', 'Nilüfer', 'Yıldırım'],
    'denizli': ['Merkezefendi', 'Pamukkale'],
    'diyarbakir': ['Bağlar', 'Kayapınar', 'Sur', 'Yenişehir'],
    'erzurum': ['Aziziye', 'Palandöken', 'Yakutiye'],
    'eskisehir': ['Odunpazarı', 'Tepebaşı'],
    'gaziantep': ['Şahinbey', 'Şehitkamil'],
    'hatay': ['Antakya', 'Defne'],
    'izmir': ['Balçova', 'Bayraklı', 'Bornova', 'Buca', 'Çiğli', 'Gaziemir', 'Güzelbahçe', 'Karabağlar', 'Karşıyaka',
      'Konak', 'Narlıdere'],
    'kahramanmaras': ['Dulkadiroğlu', 'Onikişubat'],
    'kayseri': ['Kocasinan', 'Melikgazi', 'Talas'],
    'kocaeli': ['İzmit'],
    'konya': ['Karatay', 'Meram', 'Selçuklu'],
    'malatya': ['Battalgazi', 'Yeşilyurt'],
    'manisa': ['Şehzadeler', 'Yunusemre'],
    'mardin': ['Artuklu'],
    'mersin': ['Akdeniz', 'Mezitli', 'Toroslar', 'Yenişehir'],
    'mugla': ['Menteşe'],
    'ordu': ['Altınordu'],
    'sakarya': ['Adapazarı', 'Arifiye', 'Erenler', 'Serdivan'],
    'samsun': ['Atakum', 'Canik', 'İlkadım', 'Tekkeköy'],
    'sanliurfa': ['Eyyübiye', 'Haliliye', 'Karaköprü'],
    'tekirdag': ['Süleymanpaşa'],
    'trabzon': ['Ortahisar'],
    'van': ['Edremit', 'İpekyolu', 'Tuşba'],
  };

  /// Yakındaki önemli ilçeler: 60 km içindeki ilçe merkezlerinden nüfusu (TÜİK) en az 50.000 olanlar,
  /// en yakın 4 tanesi. Parselin kendi ilçesi ve zaten listede olanlar alınmaz.
  static Future<List<Map<String, dynamic>>> _yakinIlceler(
      double lat, double lon, String ilAd, String ilceAd, List<Map<String, dynamic>> mevcut,
      [List<String> ilAdlari = const []]) async {
    final el = await _overpassGetir('''
[out:json][timeout:40];
rel(around:60000,$lat,$lon)[boundary=administrative][admin_level=6][name];
out tags;
rel(around:60000,$lat,$lon)[boundary=administrative][admin_level=4][name];
out tags;
node(around:60000,$lat,$lon)[place~"^(city|town)\$"][name];
out;
''', sn: 45);
    final ilceAdlari = <String>{};
    final ilSlug = <String>{}; // haritadaki il sınırları (slug); [ilAdlari] parametresi Tapu'nun il adlarıdır
    final adaylar = <Map<String, dynamic>>[];
    for (final e in el) {
      if (e is! Map) continue;
      final ad = '${(e['tags'] as Map?)?['name'] ?? ''}'.trim();
      if (ad.isEmpty) continue;
      if (e['type'] == 'relation') {
        if ('${(e['tags'] as Map?)?['admin_level']}' == '4') {
          ilSlug.add(_slug(ad.replaceAll(RegExp(r'\s*(İli|ili)\s*$'), '')));
        } else {
          ilceAdlari.add(_slug(ad));
        }
      }
    }
    // yalnızca yerleşim satırları dışarıda bırakılır: aynı adı taşıyan iskele / plaj / yer ("Kuşadası" feribot
    // iskelesi) ilçenin kendisini listeden düşürmemeli (Söke'de Kuşadası ilçesi bu yüzden çıkmıyordu)
    final haric = {
      _slug(ilceAd), _slug(ilAd),
      for (final x in mevcut)
        if (const {'koy', 'ilce', 'il', 'yerlesim', 'komsuIlce'}.contains('${x['grup']}')) _slug('${x['ad']}'),
      // il merkezi satırı zaten yazılıyorsa onu oluşturan merkez ilçe(ler) ayrı satır olmaz
      // ("Efeler" ve "Aydın (Efeler merkez ilçe)" aynı yer, aynı nüfus)
      if (mevcut.any((x) => x['grup'] == 'il'))
        for (final x in _merkezIlceler[_slug(ilAd)] ?? const <String>[]) _slug(x),
    };
    for (final e in el) {
      if (e is! Map || e['type'] != 'node') continue;
      final ad = '${(e['tags'] as Map?)?['name'] ?? ''}'.trim();
      final sl = _slug(ad);
      // başka bir ilin merkezi (şehir): ilçe adıyla kayıtlı değildir (ör. Eskişehir = Odunpazarı + Tepebaşı)
      final sehir = '${(e['tags'] as Map?)?['place']}' == 'city' && ilSlug.contains(sl) && sl != _slug(ilAd);
      if ((!ilceAdlari.contains(sl) && !sehir) || haric.contains(sl)) continue;
      final la = (e['lat'] as num).toDouble(), lo = (e['lon'] as num).toDouble();
      adaylar.add({'ad': ad, 'lat': la, 'lon': lo, 'kusM': _kmArasi(lat, lon, la, lo) * 1000, if (sehir) 'sehir': true});
      haric.add(sl);
    }
    adaylar.sort((a, b) => (a['kusM'] as double).compareTo(b['kusM'] as double));
    final sonuc = <Map<String, dynamic>>[];
    for (final a in adaylar.take(8)) {
      if (sonuc.length >= 4) break;
      if (a['sehir'] == true) {
        // il merkezi: merkez ilçelerin toplamı (büyükşehirde sabit liste, diğerlerinde "Merkez" ilçe)
        final il = a['ad'] as String;
        final adlar = _merkezIlceler[_slug(il)] ?? const ['Merkez'];
        final nl = await Future.wait([
          for (final x in adlar)
            () async {
              final t = await _ilceNufusTuik(il, x).catchError((Object _) => null);
              if (_tuikGuncel(t)) return t; // TÜİK tek başına yeter
              // TÜİK yoksa: nufusu.com + Wikidata birbirini teyit etmeli
              final ik = await _ilceNufusIkinci(il, x);
              final w = await _nufus(null, x, il, ilce: true).catchError((Object _) => null);
              return _nufusTutar(ik, [w]) ? ik : null;
            }(),
        ]);
        if (nl.any((x) => x == null)) continue;
        var top = 0, yil = 9999;
        for (final x in nl) {
          top += (x!['nufus'] as num).toInt();
          yil = math.min(yil, int.tryParse('${x['yil']}') ?? 9999);
        }
        if (top < 50000) continue;
        sonuc.add({
          ...a,
          'grup': 'komsuIlce',
          'il': il,
          'nufus': top,
          'nufusYil': yil == 9999 ? '' : '$yil',
          'nufusEtiket': adlar.length > 1 ? 'şehir merkezi (${adlar.length} merkez ilçe) nüfusu' : 'il merkezi nüfusu',
        });
        continue;
      }
      // ilçenin bağlı olduğu il (Nominatim)
      String? il;
      try {
        final adr = await _adresGeri((a['lat'] as num).toDouble(), (a['lon'] as num).toDouble(), 8) ?? const {};
        // adresin hangi alanı il ise o alınır (bazı kayıtlarda "state" bölge adıdır: "Marmara Bölgesi")
        // il adı yazımı: Tapu'nun il listesi (doğru Türkçe harflerle), o yoksa haritadaki adların kendisi
        final ilSluglari = {
          for (final x in ilAdlari) _slug(x): _baslikHarfi(trKucuk(x)),
        };
        for (final v in adr.values) {
          final x = ilSluglari[_slug('$v'.replaceAll(RegExp(r'\s*(İli|ili)\s*$'), ''))];
          if (x != null) {
            il = x;
            break;
          }
        }
        il ??= (adr['province'] ?? adr['city'] ?? adr['state']) as String?;
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 1100));
      if (il == null) continue;
      il = _baslikHarfi(trKucuk(il.replaceAll(RegExp(r'\s*(İli|ili)\s*$'), '').trim()));
      Map<String, dynamic>? n;
      for (var deneme = 0; deneme < 2 && n == null; deneme++) {
        try {
          n = await _ilceNufusTuik(il, a['ad'] as String);
        } catch (_) {}
        if (n == null && deneme == 0) await Future.delayed(const Duration(seconds: 2));
      }
      // ilçe nüfusu iki kaynakta tutmalı: TÜİK yayını (nufusune) + nufusu.com, yoksa Wikidata (yalnızca ilçe kaydı)
      final ikinci = await _ilceNufusIkinci(il, a['ad'] as String);
      Map<String, dynamic>? wd;
      try {
        wd = await _nufus(null, a['ad'] as String, il,
            ilce: true, lat: a['lat'] as double?, lon: a['lon'] as double?, km: 20);
      } catch (_) {}
      if (!_tuikGuncel(n)) n = null; // TÜİK güncelse tek başına yeter
      if (n == null && _nufusTutar(ikinci, [wd])) n = ikinci; // yoksa diğer iki kaynak birbirini teyit etmeli
      final nufus = (n?['nufus'] as num?)?.toInt();
      if (nufus == null || nufus < 50000) continue;
      sonuc.add({...a, 'grup': 'komsuIlce', 'il': il, 'nufus': nufus, 'nufusYil': n!['yil']});
    }
    return sonuc;
  }

  /// İlçe nüfusu: TÜİK ADNKS (nufusune.com ilçe sayfası), en güncel yıl.
  /// NÜFUSUN İKİNCİ KAYNAĞI: nufusu.com ilçe sayfası ("Söke nüfusu 2025 yılına göre 123.843").
  static Future<Map<String, dynamic>?> _ilceNufusIkinci(String il, String ilce) async {
    final ilS = _slug(il).replaceAll('-', ''), ilceS0 = _slug(ilce).replaceAll('-', '');
    final ilceS = ilceS0.contains('merkez') ? 'merkez' : ilceS0;
    if (ilS.isEmpty || ilceS.isEmpty) return null;
    try {
      final r = await http.get(Uri.parse('https://www.nufusu.com/ilce/${ilceS}_$ilS-nufusu'), headers: const {
        'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
      }).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      // sayfadaki etiketler (<strong> vb.) cümleyi böler: önce düz yazıya çevrilir
      final duz = utf8
          .decode(r.bodyBytes, allowMalformed: true)
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll('&nbsp;', ' ')
          .replaceAll(RegExp(r'\s+'), ' ');
      final m = RegExp(r'nüfusu\s+(\d{4})\s+yılına göre\s+([\d.]+)').firstMatch(duz);
      if (m == null) return null;
      return {'nufus': int.parse(m.group(2)!.replaceAll('.', '')), 'yil': m.group(1)};
    } catch (_) {
      return null;
    }
  }

  /// ÜÇ KAYNAK DOĞRULAMASI (nüfus): [ana] kaynağın değeri, öteki kaynaklardan en az birinde AYNI YIL için %1 farkla
  /// (yılı yazılı olmayan harita kaydında herhangi bir yılla %2 farkla) tutmalı. Tutmazsa nüfus yazılmaz.
  /// KAYNAK SIRASI (kullanıcı kuralı): önce en güvenilir kaynak; o varsa tek başına yeter. TÜİK sayımı (yayını)
  /// en güvenilir nüfus kaynağıdır: güncelse (en çok 2 yıl önceki sayım) teyit beklemeden yazılır.
  /// TÜİK yoksa öteki kaynaklar (Wikidata, nufusu.com, harita) ancak birbirini teyit ederse yazılır.
  static bool _tuikGuncel(Map? t) {
    final y = int.tryParse('${t?['yil'] ?? ''}');
    return t != null && t['nufus'] is num && y != null && y >= DateTime.now().year - 2;
  }

  static bool _nufusTutar(Map? ana, List<Map?> digerleri) {
    if (ana == null) return false;
    // başka bir kaynak daha yeni bir yılı biliyorsa eski yılın değeri yazılmaz (Gönen "73.829 (2018)" çıkıyordu)
    final anaYil = int.tryParse('${ana['yil'] ?? ''}');
    // güncel olmayan sayım yazılmaz: en çok 2 yıl önceki sayım (yılı bilinmeyen değer de kabul edilmez)
    if (anaYil == null || anaYil < DateTime.now().year - 2) return false;
    if (anaYil != null &&
        digerleri.any((d) => d != null && (int.tryParse('${d['yil'] ?? ''}') ?? 0) > anaYil)) {
      return false;
    }
    Map<int, int> seri(Map m) {
      final l = <int, int>{};
      final s0 = m['seri'];
      if (s0 is Map) {
        for (final e in s0.entries) {
          final y = int.tryParse('${e.key}'), v = (e.value as num?)?.toInt();
          if (y != null && v != null) l[y] = v;
        }
      }
      final y = int.tryParse('${m['yil'] ?? ''}'), v = (m['nufus'] as num?)?.toInt();
      if (y != null && v != null) l[y] = v;
      if (m['oncekiYil'] != null && m['onceki'] is num) {
        l[int.parse('${m['oncekiYil']}')] = (m['onceki'] as num).toInt();
      }
      return l;
    }

    final a = seri(ana);
    if (a.isEmpty) return false;
    for (final d in digerleri) {
      if (d == null) continue;
      final b = seri(d);
      for (final e in b.entries) {
        final x = a[e.key];
        if (x != null && x > 0 && (x - e.value).abs() / x <= 0.01) return true;
      }
      // yılı yazılı olmayan kayıt (harita etiketi): herhangi bir yılla %2
      final v = (d['nufus'] as num?)?.toInt();
      if (v != null && '${d['yil'] ?? ''}'.isEmpty && a.values.any((x) => x > 0 && (x - v).abs() / x <= 0.02)) return true;
    }
    return false;
  }

  static Future<Map<String, dynamic>?> _ilceNufusTuik(String il, String ilce) async {
    final ilS = _slug(il);
    var ilceS = _slug(ilce);
    if (ilceS.contains('merkez')) ilceS = 'merkez';
    if (ilS.isEmpty || ilceS.isEmpty) return null;
    final url = 'https://www.nufusune.com/$ilceS-ilce-nufusu-$ilS';
    final r = await http.get(Uri.parse(url), headers: const {
      'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
      'Accept-Language': 'tr-TR,tr;q=0.9',
    }).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    final html = utf8.decode(r.bodyBytes, allowMalformed: true);
    final yillar = _yilTablosu(html);
    if (yillar.isEmpty) return null;
    final son = yillar.keys.reduce(math.max);
    return {
      'nufus': yillar[son],
      'yil': '$son',
      'kaynak': 'TÜİK ADNKS (nufusune.com)',
      'url': url,
      'liste': _koyMahalleListesi(html),
    };
  }

  /// İlçe sayfasındaki "Köyler (N)" ve "Mahalleler (N)" tabloları: tür → [(ad, nüfus)].
  /// Tablo okunamaz ya da satır sayısı başlıktaki sayıyla tutmazsa o tablo alınmaz.
  static Map<String, List<List<dynamic>>> _koyMahalleListesi(String html) {
    String duz(String s) =>
        s.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll('&nbsp;', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final sonuc = <String, List<List<dynamic>>>{};
    final parcalar = html.split(RegExp(r'<h2[\s>]', caseSensitive: false));
    for (final p in parcalar.skip(1)) {
      final bm = RegExp(r'^[^>]*>?([\s\S]*?)</h2>', caseSensitive: false).firstMatch(p);
      if (bm == null) continue;
      final baslik = trKucuk(duz(bm.group(1)!));
      final sm = RegExp(r'^(köyler|mahalleler)\s*\((\d+)\)').firstMatch(baslik);
      if (sm == null) continue;
      final beklenen = int.parse(sm.group(2)!);
      final satirlar = <List<dynamic>>[];
      final hucreRe = RegExp(r'role="cell"[^>]*>([\s\S]*?)</div>', caseSensitive: false);
      for (final sat in RegExp(r'role="row"[^>]*>([\s\S]*?)</div>\s*</div>', caseSensitive: false).allMatches(p)) {
        final h = [for (final c in hucreRe.allMatches(sat.group(1)! + '</div>')) duz(c.group(1)!)];
        if (h.length < 2) continue;
        final n = RegExp(r'^(\d{1,3}(\.\d{3})+|\d+)$').hasMatch(h[1]) ? int.parse(h[1].replaceAll('.', '')) : null;
        if (n == null || h[0].isEmpty) continue;
        satirlar.add([h[0], n]);
      }
      if (satirlar.isNotEmpty && satirlar.length == beklenen) {
        sonuc[sm.group(1) == 'köyler' ? 'köy' : 'mahalle'] = satirlar;
      }
    }
    return sonuc;
  }

  /// Köy / mahalle nüfusu: TÜİK ADNKS sonuçları (nufusune.com yayını, köy köy yıllık tablo).
  /// Bulunamazsa null; tahmin yapılmaz.
  static Future<Map<String, dynamic>?> _nufusTuik(String il, String ilce, String mahalle) async {
    const ua = {
      'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
      'Accept-Language': 'tr-TR,tr;q=0.9',
    };
    final ad = mahalle
        .replaceAll(RegExp(r'\s*\([^)]*\)'), '')
        .replaceAll(RegExp(r'\s+(köyü|köy|koyu|mahallesi|mahalle|mah\.?)$', caseSensitive: false), '')
        .trim();
    final ilS = _slug(il), adS = _slug(ad);
    var ilceS = _slug(ilce);
    if (ilceS.contains('merkez')) ilceS = 'merkez';
    if (ilS.isEmpty || ilceS.isEmpty || adS.isEmpty) return null;
    final liste = await http
        .get(Uri.parse('https://www.nufusune.com/$ilceS-mahalleleri-koyleri-$ilS'), headers: ua)
        .timeout(const Duration(seconds: 15));
    if (liste.statusCode != 200) return null;
    final lHtml = utf8.decode(liste.bodyBytes, allowMalformed: true);
    // ad yazımı farkı (boşluk / tire: "Yeni Köy" - "yenikoy") tolere edilir
    RegExpMatch? m;
    for (final aday in {adS, adS.replaceAll('-', '')}) {
      m = RegExp('(\\d+-[a-z0-9-]*?-${RegExp.escape(aday)}-(koy|mahallesi)-nufusu)').firstMatch(lHtml);
      if (m != null) break;
    }
    if (m == null) return null;
    final url = 'https://www.nufusune.com/${m.group(1)}';
    final sayfa = await http.get(Uri.parse(url), headers: ua).timeout(const Duration(seconds: 15));
    if (sayfa.statusCode != 200) return null;
    final html = utf8.decode(sayfa.bodyBytes, allowMalformed: true);
    final yillar = _yilTablosu(html);
    if (yillar.isEmpty) return null;
    final son = yillar.keys.reduce(math.max);
    return {
      'nufus': yillar[son],
      'yil': '$son',
      if (yillar[son - 1] != null) 'oncekiYil': '${son - 1}',
      if (yillar[son - 1] != null) 'onceki': yillar[son - 1],
      'kaynak': 'TÜİK ADNKS (nufusune.com)',
      'url': url,
      'okuma': 3, // satır satır tablo okuma (eski okumalar gösterilmez)
      // son 11 yıl (Köy Özeti 10 yıllık değişim; parsel tablosu son 5 yılı kullanır)
      'seri': {
        for (final y in (yillar.keys.toList()..sort()).reversed.take(11)) '$y': yillar[y],
      },
    };
  }

  static Future<String?> _wikidataAdlaApi(String arama, String ustEtiket) async {
    const ua = {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)', 'Accept': 'application/json'};
    Future<Map> api(Map<String, String> p) async {
      final r = await http
          .get(Uri.https('www.wikidata.org', '/w/api.php', {...p, 'format': 'json'}), headers: ua)
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) throw Exception('Wikidata arayüzü ${r.statusCode}');
      return jsonDecode(utf8.decode(r.bodyBytes)) as Map;
    }

    final ara = await api({
      'action': 'wbsearchentities', 'search': arama, 'language': 'tr', 'uselang': 'tr', 'type': 'item', 'limit': '30',
    });
    final idler = [for (final x in (ara['search'] as List? ?? const [])) '${(x as Map)['id']}'];
    if (idler.isEmpty) return null;
    final ent = ((await api({'action': 'wbgetentities', 'ids': idler.join('|'), 'props': 'claims'}))['entities']
            as Map?) ??
        const {};
    List<String> deger(Map e, String p) => [
          for (final c in ((e['claims'] as Map?)?[p] as List? ?? const []))
            if (c is Map && c['mainsnak']?['datavalue']?['value'] is Map)
              '${c['mainsnak']['datavalue']['value']['id'] ?? ''}'
            else if (c is Map && c['mainsnak']?['datavalue'] != null)
              '${c['mainsnak']['datavalue']['value']}'
        ];
    final uygun = <String, List<String>>{};
    for (final id in idler) {
      final e = ent[id] as Map?;
      if (e == null || !deger(e, 'P17').contains('Q43') || deger(e, 'P1082').isEmpty) continue;
      uygun[id] = deger(e, 'P131');
    }
    final ustler = uygun.values.expand((x) => x).where((x) => x.startsWith('Q')).toSet().take(50).toList();
    if (ustler.isEmpty) return null;
    final ue = ((await api({'action': 'wbgetentities', 'ids': ustler.join('|'), 'props': 'labels', 'languages': 'tr'}))[
            'entities'] as Map?) ??
        const {};
    for (final e in uygun.entries) {
      for (final u in e.value) {
        final etiket = '${(ue[u] as Map?)?['labels']?['tr']?['value'] ?? ''}';
        if (etiket.startsWith(ustEtiket)) return e.key;
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>?> _nufus(String? qid, String ad, String ust,
      {bool ilce = false, double? lat, double? lon, double km = 15}) async {
    final aramayla = qid == null;
    const ua = {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)', 'Accept': 'application/json'};
    var id = qid;
    if (id == null) {
      // önek araması: tapudaki ad ile Wikidata adı tam tutmayabilir (Bağdamlar / Bağdamları)
      final ustEtiket = _baslikHarfi(adSade(ust));
      final arama = _baslikHarfi(adSade(ad));
      final sparql2 = '''
SELECT ?item WHERE {
  SERVICE wikibase:mwapi {
    bd:serviceParam wikibase:endpoint "www.wikidata.org"; wikibase:api "EntitySearch";
      mwapi:search "$arama"; mwapi:language "tr"; mwapi:limit "30" .
    ?item wikibase:apiOutputItem mwapi:item .
    ?sira wikibase:apiOrdinal true .
  }
  ?item wdt:P17 wd:Q43 ; wdt:P1082 ?n ; wdt:P131 ?ust .
  ?ust rdfs:label ?ustAd . FILTER(LANG(?ustAd) = "tr" && STRSTARTS(?ustAd, "$ustEtiket"))
} ORDER BY ?sira LIMIT 1''';
      try {
        final r2 = await http
            .get(Uri.https('query.wikidata.org', '/sparql', {'format': 'json', 'query': sparql2}),
                headers: ua)
            .timeout(const Duration(seconds: 12));
        if (r2.statusCode == 200) {
          final b2 = (jsonDecode(utf8.decode(r2.bodyBytes))['results']?['bindings'] as List?) ?? const [];
          if (b2.isNotEmpty) id = (b2.first['item']['value'] as String).split('/').last;
        }
      } catch (_) {}
    }
    if (id == null) {
      final etiket = _baslikHarfi(adSade(ad));
      final ustEtiket = _baslikHarfi(adSade(ust));
      final sparql = '''
SELECT ?item WHERE {
  { ?item rdfs:label "$etiket"@tr } UNION { ?item rdfs:label "$etiket, $ustEtiket"@tr }
  ?item wdt:P17 wd:Q43 ; wdt:P131 ?ust .
  ?ust rdfs:label ?ustAd . FILTER(LANG(?ustAd) = "tr" && STRSTARTS(?ustAd, "$ustEtiket"))
} LIMIT 1''';
      try {
        final r = await http
            .get(Uri.https('query.wikidata.org', '/sparql', {'format': 'json', 'query': sparql}),
                headers: ua)
            .timeout(const Duration(seconds: 10));
        if (r.statusCode == 200) {
          final b = (jsonDecode(utf8.decode(r.bodyBytes))['results']?['bindings'] as List?) ?? const [];
          if (b.isNotEmpty) id = (b.first['item']['value'] as String).split('/').last;
        }
      } catch (_) {}
    }
    // yedek: Wikidata sorgu sunucusu kısıtlıysa (Aralık 2026: dakikada 1 soru) aynı arama Wikidata'nın kendi
    // arama arayüzünden yapılır: ad araması → Türkiye'de, nüfusu kayıtlı, üst birimi bu ilçe / il olan ilk öğe
    if (id == null) {
      try {
        id = await _wikidataAdlaApi(_baslikHarfi(adSade(ad)), _baslikHarfi(adSade(ust)));
      } catch (_) {}
    }
    if (id == null) return null;
    final r = await http
        .get(Uri.parse('https://www.wikidata.org/wiki/Special:EntityData/$id.json'), headers: ua)
        .timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final ent = (j['entities'] as Map).values.first as Map;
    // AD BENZERLİĞİ 3. AŞAMA: adla bulunan öğe (ad + üst birim tuttu) konumla da doğrulanır. Aynı adlı başka
    // köy / ilçe (Aksu-Antalya / Aksu-Isparta) alınmaz. Köy için konum kaydı yoksa da alınmaz.
    if (aramayla && lat != null && lon != null) {
      final k = (ent['claims']?['P625'] as List?)?.firstOrNull?['mainsnak']?['datavalue']?['value'];
      if (k is Map && k['latitude'] is num && k['longitude'] is num) {
        if (_kmArasi(lat, lon, (k['latitude'] as num).toDouble(), (k['longitude'] as num).toDouble()) > km) return null;
      } else if (!ilce) {
        return null;
      }
    }
    // ilçe nüfusu sorulduysa bulunan öğe gerçekten ilçe olmalı (aynı adlı mahalle / köy / semt alınmaz)
    if (ilce) {
      final ac = trKucuk('${ent['descriptions']?['tr']?['value'] ?? ''} ${ent['descriptions']?['en']?['value'] ?? ''}');
      if (!RegExp(r'ilçe|district').hasMatch(ac) || RegExp(r'mahalle|neighbourhood|neighborhood|village|köy|quarter').hasMatch(ac)) {
        return null;
      }
    }
    final iddialar = (ent['claims']?['P1082'] as List?) ?? const [];
    int? enIyiNufus;
    String enIyiTarih = '';
    final seri = <int, int>{};
    for (final c in iddialar) {
      final miktar = c['mainsnak']?['datavalue']?['value']?['amount'];
      if (miktar == null) continue;
      final n = int.tryParse('$miktar'.replaceAll('+', ''));
      if (n == null) continue;
      final zaman = (c['qualifiers']?['P585'] as List?)?.first['datavalue']?['value']?['time']
              ?.toString() ??
          '';
      if (enIyiNufus == null || zaman.compareTo(enIyiTarih) > 0) {
        enIyiNufus = n;
        enIyiTarih = zaman;
      }
      final y = zaman.length >= 5 ? int.tryParse(zaman.substring(1, 5)) : null;
      if (y != null) seri[y] = n;
    }
    if (enIyiNufus == null) return null;
    final yil = enIyiTarih.length >= 5 ? enIyiTarih.substring(1, 5) : '';
    final yillar = seri.keys.toList()..sort();
    final yi = int.tryParse(yil);
    return {
      'nufus': enIyiNufus,
      'yil': yil,
      'kaynak': 'Wikidata ($id)',
      'url': 'https://www.wikidata.org/wiki/$id',
      if (yi != null && seri[yi - 1] != null) 'oncekiYil': '${yi - 1}',
      if (yi != null && seri[yi - 1] != null) 'onceki': seri[yi - 1],
      // yıllık kayıtlar varsa (TÜİK aktarımı) 10 yıllık değişim için seri
      if (yillar.length >= 2) 'okuma': 3,
      if (yillar.length >= 2) 'seri': {for (final y in yillar.reversed.take(11)) '$y': seri[y]},
    };
  }

  static String _baslikHarfi(String s) => s
      .split(' ')
      .where((w) => w.isNotEmpty)
      .map((w) {
        final ilk = w[0] == 'i' ? 'İ' : (w[0] == 'ı' ? 'I' : w[0].toUpperCase());
        return '$ilk${w.substring(1)}';
      })
      .join(' ');

  /// Kullanıcının adını yazdığı yeri bulur (il içinde).
  static Future<Map<String, dynamic>?> adresBul(String sorgu, {double? yakinLat, double? yakinLon}) =>
      _nominatim(sorgu, yakinLat: yakinLat, yakinLon: yakinLon);

  /// Tek tek eklenen yerler için araçla mesafe.
  static Future<void> rotaHesapla(double lat, double lon, List<Map<String, dynamic>> yerler) =>
      _rota(lat, lon, yerler);

  static DateTime _sonAdres = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<Map<String, dynamic>?> _nominatim(String sorgu, {double? yakinLat, double? yakinLon}) async {
    // adres servisi saniyede en fazla 1 sorgu istiyor
    final gecen = DateTime.now().difference(_sonAdres);
    if (gecen < const Duration(seconds: 1)) {
      await Future.delayed(const Duration(seconds: 1) - gecen);
    }
    _sonAdres = DateTime.now();
    final r = await http.get(
        Uri.https('nominatim.openstreetmap.org', '/search', {
          'format': 'jsonv2',
          'limit': '5',
          'countrycodes': 'tr',
          'accept-language': 'tr',
          'q': sorgu,
        }),
        headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'}).timeout(const Duration(seconds: 10))
        .catchError((Object _) => http.Response('', 599));
    var j = r.statusCode == 200 ? jsonDecode(utf8.decode(r.bodyBytes)) : null;
    if (j is! List || j.isEmpty) {
      // yedek: Photon (OpenStreetMap verisi), Türkiye kutusu içinde
      try {
        final p = await http.get(
            Uri.https('photon.komoot.io', '/api/', {'q': sorgu, 'limit': '5', 'bbox': '25.6,35.8,44.9,42.2'}),
            headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'}).timeout(const Duration(seconds: 12));
        if (p.statusCode == 200) {
          j = [
            for (final f in ((jsonDecode(utf8.decode(p.bodyBytes))['features'] as List?) ?? const []))
              if (f is Map && f['geometry']?['coordinates'] is List)
                {
                  'lat': '${(f['geometry']['coordinates'] as List)[1]}',
                  'lon': '${(f['geometry']['coordinates'] as List)[0]}',
                  'name': f['properties']?['name'],
                  'category': f['properties']?['osm_key'],
                  'addresstype': f['properties']?['osm_value'],
                }
          ];
        }
      } catch (_) {}
    }
    if (j is! List || j.isEmpty) {
      // üçüncü kaynak: Open-Meteo yer adı araması (GeoNames; il / ilçe alanıyla süzülür)
      try {
        final parca = sorgu.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
        final ad = adSade(parca.first.replaceAll(RegExp(r'\s+(köyü|mahallesi)$', caseSensitive: false), ''));
        final r = await http.get(
            Uri.https('geocoding-api.open-meteo.com', '/v1/search',
                {'name': ad, 'count': '10', 'language': 'tr', 'countryCode': 'TR'}),
            headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'}).timeout(const Duration(seconds: 12));
        if (r.statusCode == 200) {
          final ust = [for (final x in parca.skip(1)) _slug(adSade(x))];
          j = [
            for (final f in ((jsonDecode(utf8.decode(r.bodyBytes))['results'] as List?) ?? const []))
              if (f is Map &&
                  (ust.isEmpty ||
                      ust.every((u) => _slug('${f['admin1'] ?? ''} ${f['admin2'] ?? ''} ${f['admin3'] ?? ''}').contains(u))))
                {
                  'lat': '${f['latitude']}',
                  'lon': '${f['longitude']}',
                  'name': f['name'],
                  'category': 'place',
                  'addresstype': '${f['feature_code']}'.startsWith('PPLA') ? 'town' : 'village',
                }
          ];
        }
      } catch (_) {}
    }
    if (j is! List || j.isEmpty) return null;
    // il / ilçe adı sorulduğunda servis bazen yerleşimin kendisi yerine il sınırının ortasını verir:
    // yerleşim (place) kaydı varsa o seçilir
    const yerlesimTipi = {'city', 'town', 'village', 'municipality', 'suburb', 'hamlet', 'neighbourhood', 'quarter'};
    // İSİM BENZERLİĞİ (40. madde): aynı adı taşıyan birden çok yer dönebilir (Yeniköy, Gündoğdu...). Parselin
    // konumu verildiyse adaylardan parsele EN YAKIN olan seçilir; ilk sonuç (başka ildeki aynı adlı yer) değil.
    var adaylar = [for (final x in j) if (x is Map && double.tryParse('${x['lat']}') != null) x];
    if (adaylar.isEmpty) return null;
    if (yakinLat != null && yakinLon != null) {
      double u(Map x) => _kmArasi(yakinLat, yakinLon, double.parse('${x['lat']}'), double.parse('${x['lon']}'));
      adaylar = [...adaylar]..sort((p, q) => u(p).compareTo(u(q)));
    }
    final e = adaylar.firstWhere(
        (x) => x['category'] == 'place' || yerlesimTipi.contains(x['addresstype']),
        orElse: () => adaylar.first);
    final lat = double.tryParse('${e['lat']}');
    final lon = double.tryParse('${e['lon']}');
    if (lat == null || lon == null) return null;
    return {
      'ad': (e['name'] ?? sorgu.split(',').first).toString(),
      'lat': lat,
      'lon': lon,
      'adresTipi': '${e['addresstype'] ?? ''}',
    };
  }

  static List<List<double>> _cizgiKaydi(List<XY> c, Yerel y) {
    final adim = math.max(1, c.length ~/ 40);
    final l = <List<double>>[];
    for (var i = 0; i < c.length; i += adim) {
      final p = y.geri(c[i]);
      l.add([p.latitude, p.longitude]);
    }
    final son = y.geri(c.last);
    l.add([son.latitude, son.longitude]);
    return l;
  }

  // ------------------------------------------------ Overpass
  static String _sorgu(double lat, double lon) {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    return '''
[out:json][timeout:40];
way[highway~"^(motorway|trunk|primary|secondary|tertiary|motorway_link|trunk_link|primary_link|secondary_link|tertiary_link)\$"](around:8000,$a);
out tags geom qt;
way[highway~"^(unclassified|residential|track|service|road|living_street)\$"](around:1500,$a);
out tags geom qt;
node[place~"^(village|hamlet|suburb|neighbourhood|quarter)\$"](around:30000,$a);
out qt;
(
  nwr[landuse~"^(industrial|quarry|landfill|farmyard|greenhouse_horticulture|cemetery|military|reservoir)\$"](around:3000,$a);
  nwr[man_made~"^(works|wastewater_plant|silo)\$"](around:3000,$a);
  nwr[industrial](around:3000,$a);
  nwr[power~"^(plant|substation)\$"](around:3000,$a);
  nwr[amenity=fuel](around:3000,$a);
  nwr[historic=archaeological_site](around:3000,$a);
  nwr[natural=water](around:3000,$a);
  nwr[building~"^(cowshed|barn|stable|sty|farm_auxiliary|industrial|warehouse|greenhouse)\$"](around:3000,$a);
);
out tags center qt;
way[power~"^(line|minor_line|cable)\$"](around:2000,$a);
out tags geom qt;
way[man_made=pipeline](around:3000,$a);
out tags geom qt;
(
  node[power~"^(pole|tower)\$"](around:1000,$a);
  nwr[power=substation](around:5000,$a);
  node[power=transformer](around:2000,$a);
  nwr[natural=spring](around:3000,$a);
  nwr[man_made~"^(water_well|water_tower|storage_tank|reservoir_covered|water_works|pumping_station)\$"](around:3000,$a);
  nwr[amenity~"^(drinking_water|fountain|water_point)\$"](around:3000,$a);
  nwr[man_made~"^(mast|communications_tower)\$"](around:5000,$a);
  nwr[man_made=tower]["tower:type"="communication"](around:5000,$a);
);
out tags center qt;
way[railway~"^(rail|light_rail)\$"](around:5000,$a);
out tags geom qt;
way[waterway~"^(river|stream|canal|ditch|drain)\$"](around:3000,$a);
out tags geom qt;
way[landuse=forest](around:800,$a);
out tags geom qt;
way[natural=wood](around:800,$a);
out tags geom qt;
way[building](around:700,$a);
out tags center qt;
(
  way[highway~"^(construction|proposed)\$"](around:5000,$a);
  way[railway~"^(construction|proposed)\$"](around:8000,$a);
  way[landuse=construction](around:3000,$a);
  nwr[construction~"^(dam|reservoir|industrial)\$"](around:10000,$a);
  way["proposed:landuse"](around:5000,$a);
  way[landuse=industrial][proposed](around:5000,$a);
);
out tags geom qt;
is_in(${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)})->.ia;
(
  area.ia[boundary~"^(protected_area|national_park)\$"];
  area.ia[leisure=nature_reserve];
  area.ia[historic=archaeological_site];
  area.ia[heritage];
);
out tags qt;
''';
  }

  /// Haritada yalnızca yabancı adla kayıtlı yerlere (Türkçe adı işli değil) Wikidata'daki Türkçe adı yazılır.
  /// Türkçe ad bulunamazsa haritadaki ad olduğu gibi kalır.
  static Future<void> _turkceAdlar(List<Map<String, dynamic>> l) async {
    final ids = {for (final x in l) if (x['wikidata'] is String) x['wikidata'] as String}.toList();
    for (var i = 0; i < ids.length; i += 50) {
      final parca = ids.sublist(i, math.min(i + 50, ids.length));
      try {
        final r = await http.get(
            Uri.https('www.wikidata.org', '/w/api.php', {
              'action': 'wbgetentities',
              'ids': parca.join('|'),
              'props': 'labels|descriptions|claims',
              'languages': 'tr',
              'format': 'json',
            }),
            headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'}).timeout(const Duration(seconds: 15));
        if (r.statusCode != 200) continue;
        final e = (jsonDecode(utf8.decode(r.bodyBytes))['entities'] as Map?) ?? const {};
        for (final x in l) {
          // İKİNCİ KAYNAK: Wikidata kaydının konumu haritadaki yerle tutmalı (5 km); tutmazsa bağlantı yanlış
          final k = (e[x['wikidata']]?['claims']?['P625'] as List?)?.firstOrNull?['mainsnak']?['datavalue']?['value'];
          if (k is Map && k['latitude'] is num && x['lat'] is double &&
              _kmArasi(x['lat'] as double, x['lon'] as double, (k['latitude'] as num).toDouble(),
                      (k['longitude'] as num).toDouble()) >
                  5) {
            x['_dogrulanamadi'] = true;
          }
          if (e[x['wikidata']] != null) x['_wikidataVar'] = true;
          final ad = e[x['wikidata']]?['labels']?['tr']?['value'];
          if (x['adWikidata'] == true && ad is String && ad.trim().isNotEmpty) x['ad'] = ad.trim();
          final ac = e[x['wikidata']]?['descriptions']?['tr']?['value'];
          if (ac is String && ac.trim().isNotEmpty) x['aciklama'] = ac.trim();
        }
      } catch (_) {}
    }
    for (final x in l) {
      x.remove('wikidata');
      x.remove('adWikidata');
    }
  }

  /// Yerin ne olduğu: haritadaki kaydının türü, Türkçe adıyla (yorum yok; kayıtta ne yazıyorsa).
  static String? _yerCinsi(Map t) {
    String v(String k) => '${t[k] ?? ''}'.toLowerCase();
    final h = v('historic'), site = v('site_type').isNotEmpty ? v('site_type') : v('archaeological_site');
    const siteAd = {
      'tumulus': 'Tümülüs (eski mezar tepesi)', 'settlement': 'Antik yerleşim', 'city': 'Antik kent',
      'fortification': 'Antik sur / kale', 'necropolis': 'Antik mezarlık (nekropol)', 'tell': 'Höyük',
      'megalith': 'Dikili taş (megalit)', 'temple': 'Antik tapınak', 'sanctuary': 'Antik kutsal alan',
      'theatre': 'Antik tiyatro', 'roman_villa': 'Roma villası', 'mine': 'Antik maden', 'petroglyph': 'Kaya resmi',
    };
    if (h == 'archaeological_site') return siteAd[site] ?? 'Ören yeri (arkeolojik alan)';
    const tarihi = {
      'castle': 'Kale', 'ruins': 'Tarihi kalıntı', 'tomb': 'Tarihi mezar / türbe', 'monument': 'Anıt',
      'memorial': 'Anıt / anma yeri', 'tumulus': 'Tümülüs (eski mezar tepesi)', 'fort': 'Tabya / kale',
      'aqueduct': 'Su kemeri', 'bridge': 'Tarihi köprü', 'caravanserai': 'Kervansaray', 'mosque': 'Tarihi cami',
      'church': 'Tarihi kilise', 'monastery': 'Manastır', 'city_gate': 'Tarihi kent kapısı', 'citywalls': 'Tarihi sur',
      'battlefield': 'Savaş alanı', 'building': 'Tarihi yapı', 'fountain': 'Tarihi çeşme', 'bath': 'Tarihi hamam',
    };
    if (tarihi.containsKey(h)) return tarihi[h];
    if (v('tourism') == 'museum') return 'Müze';
    const dogal = {
      'cave_entrance': 'Mağara', 'waterfall': 'Şelale', 'peak': 'Tepe / dağ', 'beach': 'Plaj', 'spring': 'Kaynak / pınar',
      'hot_spring': 'Kaplıca / termal kaynak', 'canyon': 'Kanyon', 'gorge': 'Kanyon / boğaz', 'wetland': 'Sulak alan',
      'water': 'Göl', 'volcano': 'Volkan', 'rock': 'Kaya oluşumu', 'cliff': 'Yar / falez', 'tree': 'Anıt ağaç',
    };
    if (dogal.containsKey(v('natural'))) return dogal[v('natural')];
    if (v('waterway') == 'waterfall') return 'Şelale';
    if (v('amenity') == 'place_of_worship') return 'İbadet yeri';
    if (v('leisure') == 'park' || v('leisure') == 'nature_reserve') return v('leisure') == 'park' ? 'Park' : 'Doğa koruma alanı';
    if (v('boundary') == 'national_park') return 'Milli park';
    if (v('aeroway') == 'aerodrome') return 'Havalimanı';
    if (v('amenity') == 'ferry_terminal') return 'Feribot iskelesi';
    if (v('landuse') == 'industrial') return 'Sanayi bölgesi';
    if (v('highway') == 'motorway_junction') return 'Otoyol kavşağı';
    if (v('tourism') == 'viewpoint') return 'Seyir terası';
    if (v('tourism') == 'attraction') return 'Gezilecek yer';
    if (h.isNotEmpty) return 'Tarihi yer';
    return null;
  }

  /// ANAHTARSIZ BAĞIMSIZ KAYNAK: Wikidata'da konumu kayıtlı, Türkçe adlı yerler ([km] yarıçap). Hizmet / tesis ve
  /// konum doğrulamasında harita (OpenStreetMap) ve Overture'dan ayrı üçüncü kaynak olarak kullanılır.
  static Future<List<Map<String, dynamic>>> _wikidataYakin(double lat, double lon, double km) async {
    final nokta = '${lon.toStringAsFixed(5)} ${lat.toStringAsFixed(5)}';
    final q = 'SELECT ?i ?l ?k WHERE { SERVICE wikibase:around { ?i wdt:P625 ?k . '
        'bd:serviceParam wikibase:center "Point($nokta)"^^geo:wktLiteral . '
        'bd:serviceParam wikibase:radius "${km.toStringAsFixed(1)}" . } '
        '?i rdfs:label ?l . FILTER(lang(?l) = "tr") } LIMIT 6000';
    // QLever: aynı Wikidata verisinin bağımsız sorgu sunucusu (Freiburg Üniversitesi); uzaklık süzgeci farklı yazılır
    final qQlever = 'PREFIX wdt: <http://www.wikidata.org/prop/direct/> '
        'PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#> '
        'PREFIX geof: <http://www.opengis.net/def/function/geosparql/> '
        'PREFIX geo: <http://www.opengis.net/ont/geosparql#> '
        'SELECT ?i ?l ?k WHERE { ?i wdt:P625 ?k . '
        'FILTER(geof:distance(?k, "POINT($nokta)"^^geo:wktLiteral) < ${km.toStringAsFixed(1)}) '
        '?i rdfs:label ?l . FILTER(lang(?l) = "tr") } LIMIT 6000';
    const h = {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)', 'Accept': 'application/sparql-results+json'};
    Future<List> sor(String adres, String sorgu) async {
      final r = await http.get(Uri.parse('$adres?format=json&query=${Uri.encodeQueryComponent(sorgu)}'), headers: h);
      if (r.statusCode != 200) throw Exception('Wikidata yanıtı ${r.statusCode}');
      return ((jsonDecode(utf8.decode(r.bodyBytes))['results']?['bindings'] as List?) ?? const []);
    }

    final bindings = await Yedek.sirayla<List>([
      ('Wikidata sorgu (WDQS)', () => sor('https://query.wikidata.org/sparql', q)),
      ('Wikidata sorgu (WDQS ana)', () => sor('https://query-main.wikidata.org/sparql', q)),
      ('Wikidata sorgu (QLever)', () => sor('https://qlever.cs.uni-freiburg.de/api/wikidata', qQlever)),
      // dördüncü kaynak: Türkçe Vikipedi konum araması (ayrı altyapı; en çok 10 km), aynı biçime çevrilir
      ('Vikipedi konum araması', () async {
        final r = await http.get(
            Uri.https('tr.wikipedia.org', '/w/api.php', {
              'action': 'query', 'list': 'geosearch', 'format': 'json', 'gslimit': '500',
              'gscoord': '${lat.toStringAsFixed(5)}|${lon.toStringAsFixed(5)}',
              'gsradius': '${(math.min(km, 10) * 1000).round()}',
            }),
            headers: h);
        if (r.statusCode != 200) throw Exception('Vikipedi yanıtı ${r.statusCode}');
        return [
          for (final g in (((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['query'] as Map?)?['geosearch'] as List? ?? const []))
            if (g is Map)
              {
                'k': {'value': 'Point(${g['lon']} ${g['lat']})'},
                'l': {'value': '${g['title']}'.replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '')},
              }
        ];
      }),
    ], sure: const Duration(seconds: 40));
    final l = <Map<String, dynamic>>[];
    for (final b in bindings) {
      final m = RegExp(r'point\(([-\d.]+) ([-\d.]+)\)', caseSensitive: false).firstMatch('${b['k']?['value'] ?? ''}');
      final ad = '${b['l']?['value'] ?? ''}'.trim();
      if (m == null || ad.isEmpty) continue;
      l.add({
        'lat': double.parse(m.group(2)!),
        'lon': double.parse(m.group(1)!),
        'tags': {'name': ad},
        'kaynak': 'wikidata',
      });
    }
    return l;
  }

  /// KONUM İKİNCİ KAYNAK DOĞRULAMASI (plaj, iskele, organize sanayi, otoyol giriş-çıkışı): yerin adı Google
  /// Haritalar'da (kullanıcının anahtarıyla) aranır; aynı yerin 3 km içinde ortak özel sözcüklü bir kaydı çıkarsa
  /// doğrulanmış sayılır. Doğrulanamayan yer yazılmaz. Havalimanı (DHMİ listesi) ve tarihi yerler (Wikidata)
  /// ikinci kaynağını kendisi taşır.
  static Future<void> _konumDogrula(List merkezler, String? anahtar) async {
    const sorulacak = {'Plaj / sahil', 'Liman / feribot', 'Organize sanayi', 'Otoyol bağlantısı'};
    final hedef = [for (final m in merkezler) if (m is Map && m['grup'] == 'bolge' && sorulacak.contains(m['etiket'])) m];
    if (hedef.isEmpty) return;
    final googleVar = anahtar != null && anahtar.trim().isNotEmpty;
    const genel = {
      'plaj', 'plajı', 'sahil', 'sahili', 'beach', 'feribot', 'iskele', 'iskelesi', 'terminal', 'terminali', 'liman',
      'limanı', 'organize', 'sanayi', 'bölgesi', 'otoyol', 'otoyolu', 'giriş', 'çıkışı', 'giriş-çıkışı', 'gişe',
      'gişeleri', 'kavşağı', 'kavşak',
    };
    Set<String> soz(String a) =>
        {for (final w in trKucuk(a).split(RegExp(r'[^a-zçğıöşüâîû0-9]+'))) if (w.length >= 4 && !genel.contains(w)) w};
    final dogru = <Map>{};
    await Future.wait([
      for (final m in hedef)
        () async {
          final ad0 = '${m['ad']}'.replaceAll(RegExp(r'\s*\(([^)]*)\)'), r' $1');
          // anahtarsız ikinci kaynak: Wikidata'da 3 km içinde ortak özel sözcüklü kayıt
          try {
            final s1 = soz(ad0);
            if (s1.isNotEmpty) {
              final w = await _wikidataYakin(m['lat'] as double, m['lon'] as double, 3);
              if (w.any((x) => soz('${(x['tags'] as Map)['name']}').intersection(s1).isNotEmpty)) {
                dogru.add(m);
                return;
              }
            }
          } catch (_) {}
          if (!googleVar) return;
          final ad = ad0;
          final aranan = m['etiket'] == 'Otoyol bağlantısı'
              ? '${ad.replaceAll(RegExp('otoyol giriş-çıkışı', caseSensitive: false), '').trim()} otoyol gişeleri'
              : ad;
          final s0 = soz(ad);
          if (s0.isEmpty) return;
          try {
            final r = await http
                .post(Uri.parse('https://places.googleapis.com/v1/places:searchText'),
                    headers: {
                      'Content-Type': 'application/json',
                      'X-Goog-Api-Key': anahtar!.trim(),
                      'X-Goog-FieldMask': 'places.displayName,places.location',
                    },
                    body: jsonEncode({
                      'textQuery': aranan,
                      'languageCode': 'tr',
                      'maxResultCount': 5,
                      'locationBias': {
                        'circle': {
                          'center': {'latitude': m['lat'], 'longitude': m['lon']},
                          'radius': 3000.0,
                        }
                      },
                    }))
                .timeout(const Duration(seconds: 20));
            if (r.statusCode != 200) return;
            for (final p in ((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['places'] as List? ?? const [])) {
              final yer = (p as Map)['location'] as Map?;
              final gAd = '${(p['displayName'] as Map?)?['text'] ?? ''}';
              if (yer == null) continue;
              final d = _kmArasi(m['lat'] as double, m['lon'] as double, (yer['latitude'] as num).toDouble(),
                  (yer['longitude'] as num).toDouble());
              if (d <= 3 && soz(gAd).intersection(s0).isNotEmpty) {
                dogru.add(m);
                return;
              }
            }
          } catch (_) {}
        }(),
    ]);
    merkezler.removeWhere((m) => hedef.contains(m) && !dogru.contains(m));
  }

  /// DHMİ yolcu trafiği istatistiği (2025 Aralık sonu): yıl içinde en az 20.000 yolcusu olan havalimanları (ICAO).
  /// Yolcusu olmayanlar (İstanbul Atatürk, Adana, Balıkesir Merkez, Çanakkale Gökçeada, Uşak, Aydın Çıldır) ve
  /// çok az olanlar (Kocaeli Cengiz Topel) yoktur. Her yıl DHMİ'nin yeni istatistiğiyle güncellenir.
  static const _yolcuHavalimani = {
    'LTFM', 'LTFJ', 'LTAC', 'LTBJ', 'LTAI', 'LTFG', 'LTBS', 'LTFE', 'LTDB', 'LTCG', 'LTCE', 'LTAJ', 'LTCP',
    'LTCO', 'LTAP', 'LTFD', 'LTCJ', 'LTCU', 'LTBR', 'LTBH', 'LTAY', 'LTCC', 'LTCA', 'LTCD', 'LTBY', 'LTCW',
    'LTDA', 'LTCT', 'LTFC', 'LTCN', 'LTAZ', 'LTCF', 'LTAL', 'LTAU', 'LTAN', 'LTAT', 'LTCR', 'LTCK', 'LTCB',
    'LTFO', 'LTFH', 'LTCL', 'LTCM', 'LTAR', 'LTCS', 'LTCV', 'LTBU', 'LTAW', 'LTCI', 'LTBZ', 'LTAS',
  };

  static String _bolgeSorgu(double lat, double lon) {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    return '''
[out:json][timeout:40];
node[place~"^(city|town)\$"](around:150000,$a);
out qt;
nwr[natural=beach](around:50000,$a);
out tags center qt;
nwr[leisure=beach_resort](around:50000,$a);
out tags center qt;
nwr[tourism~"^(attraction|museum)\$"][wikidata](around:50000,$a);
out tags center qt;
nwr[historic~"^(archaeological_site|castle|ruins)\$"][wikidata](around:50000,$a);
out tags center qt;
nwr[aeroway=aerodrome][iata](around:200000,$a);
out tags center qt;
nwr[amenity=ferry_terminal](around:60000,$a);
out tags center qt;
nwr[landuse=industrial][name~"Organize|OSB",i](around:60000,$a);
out tags center qt;
way[highway~"^motorway(_link)?\$"](around:60000,$a)->.acikOtoyol;
node(w.acikOtoyol)[highway=motorway_junction]->.kavsak;
foreach.kavsak->.k(
  .k out qt;
  way(bn.k)[highway=motorway];
  out tags 1;
);
''';
  }

  static Future<List> _overpassTek(String adres, String sorgu, {int sn = 15}) async {
    final r = await http
        .post(Uri.parse(adres),
            headers: {
              'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)',
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: {'data': sorgu})
        .timeout(Duration(seconds: sn));
    if (r.statusCode != 200) throw Exception('sunucu yanıtı ${r.statusCode}');
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    // zaman aşımında sunucu eksik veri döner; eksik veri gösterilmez
    if (j is Map && '${j['remark'] ?? ''}'.contains('error')) throw Exception('sorgu yarıda kaldı');
    if (j is Map && j['elements'] is List) return j['elements'] as List;
    throw Exception('beklenmeyen yanıt');
  }

  /// İki sunucuya aynı anda sorar, ilk gelen doğru yanıtı kullanır; olmazsa üçüncüyü dener.
  /// Köy Özeti gibi başka bölümler için dışarıya açık harita sorgusu.
  /// Koordinattan adres (il, ilçe): önce Nominatim, yanıt vermezse Photon (ikisi de OpenStreetMap verisi).
  static Future<Map<String, dynamic>?> _adresGeri(double lat, double lon, int zoom) async {
    const ua = {'User-Agent': 'TarlaAnaliz/1.0 (kisisel)'};
    // Nominatim → Photon → BigDataCloud (üçü de anahtarsız; boş adres dönen kaynak geçilir)
    try {
      return await Yedek.sirayla<Map<String, dynamic>?>([
        ('Nominatim (adres)', () async {
          final r = await http.get(
              Uri.parse('https://nominatim.openstreetmap.org/reverse?format=jsonv2&zoom=$zoom&accept-language=tr'
                  '&lat=$lat&lon=$lon'),
              headers: ua);
          if (r.statusCode != 200) throw Exception('${r.statusCode}');
          final ad = (jsonDecode(utf8.decode(r.bodyBytes))['address'] as Map?);
          return ad == null ? null : Map<String, dynamic>.from(ad);
        }),
        ('Photon (adres)', () async {
          final r = await http.get(Uri.parse('https://photon.komoot.io/reverse?lat=$lat&lon=$lon&limit=1'), headers: ua);
          if (r.statusCode != 200) throw Exception('${r.statusCode}');
          final f = ((jsonDecode(utf8.decode(r.bodyBytes))['features'] as List?) ?? const []).firstOrNull;
          final p = (f is Map ? f['properties'] as Map? : null) ?? const {};
          // Photon: state = il, county = ilçe (Nominatim adlarına çevrilir)
          return {
            if (p['state'] != null) 'province': p['state'],
            if (p['state'] != null) 'state': p['state'],
            if (p['county'] != null) 'county': p['county'],
            if (p['city'] != null) 'town': p['city'],
            if (p['district'] != null) 'district': p['district'],
          };
        }),
        ('BigDataCloud (adres)', () async {
          final r = await http.get(
              Uri.parse('https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=$lat&longitude=$lon'
                  '&localityLanguage=tr'),
              headers: ua);
          if (r.statusCode != 200) throw Exception('${r.statusCode}');
          final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
          String? seviye(int n) {
            for (final x in ((j['localityInfo'] as Map?)?['administrative'] as List? ?? const [])) {
              if (x is Map && x['adminLevel'] == n && '${x['name'] ?? ''}'.isNotEmpty) return '${x['name']}';
            }
            return null;
          }

          final il = '${j['principalSubdivision'] ?? ''}'.trim();
          final ilce = seviye(6), koy = seviye(8);
          return {
            if (il.isNotEmpty) 'province': il,
            if (il.isNotEmpty) 'state': il,
            if (ilce != null) 'county': ilce,
            if (ilce != null) 'town': ilce,
            if (koy != null) 'village': koy,
          };
        }),
      ], sure: const Duration(seconds: 15), gecerli: (m) => m != null && m.isNotEmpty);
    } catch (_) {
      return null;
    }
  }

  /// Harita (Overpass) sunucularının hepsi yanıt vermezse yedek: Photon adres arama servisinde parselin çevresinde
  /// adıyla arama. Sonuçlar Overpass kaydı biçimine çevrilir (etiket + konum); en çok [km] uzaklıktakiler alınır.
  static Future<List> photonYakin(List<String> kelimeler, double lat, double lon, double km) async {
    final sonuc = <Map<String, dynamic>>[];
    final gorulen = <String>{};
    for (var i = 0; i < kelimeler.length; i += 4) {
      await Future.wait([
        for (final k in kelimeler.skip(i).take(4))
          () async {
            try {
              final r = await http
                  .get(
                      Uri.https('photon.komoot.io', '/api/', {
                        'q': k,
                        'lat': '$lat',
                        'lon': '$lon',
                        'limit': '30',
                        'location_bias_scale': '0.1',
                        'zoom': '12',
                      }),
                      headers: const {'User-Agent': 'TarlaAnaliz/1.0 (kisisel)'})
                  .timeout(const Duration(seconds: 20));
              if (r.statusCode != 200) return;
              for (final f in ((jsonDecode(utf8.decode(r.bodyBytes))['features'] as List?) ?? const [])) {
                if (f is! Map) continue;
                final c = f['geometry']?['coordinates'];
                final p = f['properties'] as Map? ?? const {};
                if (c is! List || c.length < 2) continue;
                // sokak / cadde adları ("Hastane Caddesi") ve yerleşim / sınır kayıtları yer değildir
                if (const {'highway', 'place', 'boundary', 'railway', 'waterway', 'route'}.contains(p['osm_key'])) continue;
                final la = (c[1] as num).toDouble(), lo = (c[0] as num).toDouble();
                if (_kmArasi(lat, lon, la, lo) > km) continue;
                final kimlik = '${p['osm_type']}${p['osm_id']}';
                if (!gorulen.add(kimlik)) continue;
                sonuc.add({
                  'type': p['osm_type'] == 'N' ? 'node' : (p['osm_type'] == 'W' ? 'way' : 'relation'),
                  'id': p['osm_id'],
                  'lat': la,
                  'lon': lo,
                  'tags': {
                    if (p['name'] != null) 'name': p['name'],
                    if (p['osm_key'] != null && p['osm_value'] != null) '${p['osm_key']}': p['osm_value'],
                  },
                });
              }
            } catch (_) {}
          }()
      ]);
    }
    return sonuc;
  }

  /// Yedek aramada kullanılan Türkçe arama sözcükleri (hizmetler ve tesisler).
  static const photonHizmetTesis = [
    'hastane', 'devlet hastanesi', 'sağlık ocağı', 'aile sağlığı merkezi', 'eczane', 'okul', 'ilkokul', 'ortaokul',
    'lise', 'anaokulu', 'üniversite', 'market', 'bakkal', 'migros', 'bim', 'a101', 'şok', 'pazar yeri', 'petrol',
    'akaryakıt', 'opet', 'shell', 'termal', 'kaplıca', 'ılıca', 'otogar', 'terminal', 'tren istasyonu', 'jandarma',
    'karakol', 'ptt', 'veteriner', 'itfaiye', 'taş ocağı', 'maden', 'kum ocağı', 'santral', 'termik santral', 'ges',
    'res', 'hes', 'biyogaz', 'fabrika', 'çimento', 'hazır beton', 'asfalt plent', 'organize sanayi', 'çöp',
    'katı atık', 'arıtma', 'mezbaha', 'tavuk çiftliği', 'besi çiftliği', 'hayvan çiftliği', 'kümes', 'askeri',
    'kışla', 'hurda', 'lpg', 'baz istasyonu', 'trafo',
  ];

  static Future<List> overpassSorgu(String sorgu, {int sn = 15}) => _overpassGetir(sorgu, sn: sn);
  static double kmArasi(double a1, double o1, double a2, double o2) => _kmArasi(a1, o1, a2, o2);

  // ---- harita cevabı önbelleği: aynı sorgu (aynı yer) 7 gün içinde yeniden sorulmaz; yalnızca dolu cevaplar saklanır.
  // Ön bakıştan sonra "Tam analiz", eksik tamamlama ve Köy Özeti aynı harita bilgisini sunucuları beklemeden alır.
  static final _osmBellek = <String, (DateTime, List)>{};
  static const _osmOmur = Duration(days: 7);

  static String _ozet(String metin) {
    var a = 0x811c9dc5, b = 0x01000193 ^ 0x5bd1e995;
    for (final c in utf8.encode(metin)) {
      a = ((a ^ c) * 0x01000193) & 0xffffffff;
      b = ((b ^ c) * 0x01000193 + 7) & 0xffffffff;
    }
    return '${a.toRadixString(16)}${b.toRadixString(16)}${metin.length}';
  }

  static Future<Directory?> _osmKlasor() async {
    try {
      final d = Directory('${(await getApplicationSupportDirectory()).path}/harita_onbellek');
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    } catch (_) {
      return null;
    }
  }

  static Future<List> _overpassGetir(String sorgu, {int sn = 15}) async {
    final a = _ozet(sorgu);
    final m = _osmBellek[a];
    if (m != null && DateTime.now().difference(m.$1) < _osmOmur) return m.$2;
    final d = await _osmKlasor();
    if (d != null) {
      try {
        final f = File('${d.path}/$a.json');
        if (await f.exists()) {
          final zaman = await f.lastModified();
          if (DateTime.now().difference(zaman) < _osmOmur) {
            final l = jsonDecode(await f.readAsString()) as List;
            _osmBellek[a] = (zaman, l);
            return l;
          }
          await f.delete();
        }
      } catch (_) {}
    }
    // bir harita sorusu ne olursa olsun en çok 2,5 dk beklenir (sıra bekleme dahil): analiz sonsuza uzamasın
    final l = await _overpassAg(sorgu, sn: sn).timeout(const Duration(seconds: 150));
    if (l.isNotEmpty) {
      _osmBellek[a] = (DateTime.now(), l);
      if (d != null) {
        () async {
          try {
            await File('${d.path}/$a.json').writeAsString(jsonEncode(l));
            // eskiyen dosyalar silinir
            await for (final e in d.list()) {
              if (e is File && DateTime.now().difference(await e.lastModified()) > _osmOmur) await e.delete();
            }
          } catch (_) {}
        }();
      }
    }
    return l;
  }

  // ---- sunucu havuzu: her sunucuya aynı anda en çok 2 sorgu (fazlası "çok istek" hatası alır);
  // son 90 sn içinde hata veren sunucu sıranın sonuna alınır (yavaş sunucu her sorguda yeniden beklenmez)
  static final _aktif = <String, int>{};
  static final _sonHata = <String, DateTime>{};
  static final _sonBasari = <String, DateTime>{};

  static Future<List> _slotluTek(String adres, String sorgu, int sn) async {
    while ((_aktif[adres] ?? 0) >= 2) {
      await Future.delayed(const Duration(milliseconds: 300));
    }
    _aktif[adres] = (_aktif[adres] ?? 0) + 1;
    try {
      final l = await _overpassTek(adres, sorgu, sn: sn);
      _sonHata.remove(adres);
      _sonBasari[adres] = DateTime.now();
      return l;
    } catch (_) {
      _sonHata[adres] = DateTime.now();
      rethrow;
    } finally {
      _aktif[adres] = (_aktif[adres] ?? 1) - 1;
    }
  }

  static List<String> _sunucuSirasi() {
    final simdi = DateTime.now();
    bool saglam(String a) {
      final h = _sonHata[a];
      return h == null || simdi.difference(h).inSeconds > 90;
    }

    // son 10 dakikada cevap veren sunucular öne (en yeni cevap veren en önde): bozuk sunucu yarışta yer tutmaz
    bool yeniBasari(String a) => _sonBasari[a] != null && simdi.difference(_sonBasari[a]!).inMinutes < 10;
    final basarili = _overpass.where((a) => saglam(a) && yeniBasari(a)).toList()
      ..sort((x, y) => _sonBasari[y]!.compareTo(_sonBasari[x]!));
    return [
      ...basarili,
      ..._overpass.where((a) => saglam(a) && !yeniBasari(a)),
      ..._overpass.where((a) => !saglam(a)),
    ];
  }

  /// Verilen sunucular aynı anda sorulur: ilk DOLU cevap döner; hiçbiri dolu değilse boş cevap sayısı ve son hata.
  static Future<(List?, int, Object?)> _yaris(List<String> adresler, String sorgu, int sn) {
    final c = Completer<(List?, int, Object?)>();
    var kalan = adresler.length, bos = 0;
    Object? hata;
    for (final a in adresler) {
      _slotluTek(a, sorgu, sn).then((l) {
        if (c.isCompleted) return;
        if (l.isNotEmpty) {
          c.complete((l, bos, null));
        } else {
          bos++;
        }
      }).catchError((Object e) {
        hata = e;
      }).whenComplete(() {
        kalan--;
        if (kalan == 0 && !c.isCompleted) c.complete((null, bos, hata));
      });
    }
    return c.future;
  }

  static Future<List> _overpassAg(String sorgu, {int sn = 15}) async {
    // Önce sağlam iki sunucu aynı anda; olmazsa diğer ikisi aynı anda (sırayla beklenmez).
    // BOŞ cevap tek sunucudan gelirse kabul edilmez, ikinci bir sunucunun da boş demesi gerekir.
    // Hepsi olmazsa 5 / 15 sn arayla tekrar; toplam bekleme 3 dakikayı geçmez.
    final saat = Stopwatch()..start();
    Object? son;
    // bütün sunucular son 1 dakikada hata verdiyse aynı soruyu üç tur bekletmek boşa zaman: tek tur
    final simdi = DateTime.now();
    final hepsiDustu =
        _overpass.every((a) => _sonHata[a] != null && simdi.difference(_sonHata[a]!).inSeconds < 60);
    for (var tur = 0; tur < (hepsiDustu ? 1 : 3); tur++) {
      if (tur > 0 && saat.elapsed.inSeconds > 180 - sn) break;
      final sira = _sunucuSirasi();
      var bosSayi = 0;
      for (final grup in [sira.take(2).toList(), sira.skip(2).toList()]) {
        if (grup.isEmpty) continue;
        final (dolu, bos, hata) = await _yaris(grup, sorgu, sn);
        if (dolu != null) return dolu;
        bosSayi += bos;
        if (hata != null) son = hata;
        if (bosSayi >= 2) return const []; // iki sunucu boş dediyse gerçekten boştur
      }
      if (bosSayi == 1) return const []; // tek boş cevap var, diğerleri yanıt vermedi: bundan iyisi yok
      if (tur < 2 && !hepsiDustu) await Future.delayed(Duration(seconds: tur == 0 ? 5 : 15));
    }
    throw Exception(son ?? 'harita sunucularının hiçbiri yanıt vermedi');
  }

  /// Deniz (50 km'ye kadar, 10 → 25 → 50 km adım adım) ve adlı göller / barajlar (40 km):
  /// kuş uçuşu en yakın nokta (km). Sorgu hata verirse işaretlenir, tahmin yapılmaz.
  static Future<Map<String, dynamic>> _golDeniz(double lat, double lon) async {
    String kutu(double r) {
      final dLat = r / 110574.0;
      final dLon = r / (111320.0 * math.cos(lat * math.pi / 180));
      return '${(lat - dLat).toStringAsFixed(5)},${(lon - dLon).toStringAsFixed(5)},'
          '${(lat + dLat).toStringAsFixed(5)},${(lon + dLon).toStringAsFixed(5)}';
    }

    double km(double a1, double o1) => _kmArasi(lat, lon, a1, o1);

    List<List<double>> noktalar(Map e) {
      final l = <List<double>>[];
      void ekle(dynamic g) {
        if (g is! List) return;
        for (final p in g) {
          if (p is Map && p['lat'] != null && p['lon'] != null) {
            l.add([(p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()]);
          }
        }
      }

      ekle(e['geometry']);
      for (final m in (e['members'] as List? ?? const [])) {
        if (m is Map) ekle(m['geometry']);
      }
      return l;
    }

    final sonuc = <String, dynamic>{};

    // ---- deniz: önce uygulamadaki kıyı çizgisinden (internet gerekmez), sonra OpenStreetMap ile kesinleştir.
    //      Deniz ve göller aynı anda sorulur (sırayla beklenmez).
    final denizIs = () async {
    double? neKm;
    try {
      neKm = await _kiyiMesafe(lat, lon);
    } catch (_) {}
    if (neKm != null) {
      if (neKm <= 52) {
        try {
          final bb = kutu((neKm + 3) * 1000);
          final el = await _overpassGetir('[out:json][timeout:30][bbox:$bb];way[natural=coastline];out geom($bb) qt;',
              sn: 35);
          double? enYakin;
          for (final ham in el) {
            if (ham is! Map) continue;
            for (final p in noktalar(ham)) {
              final d = km(p[0], p[1]);
              if (enYakin == null || d < enYakin) {
                enYakin = d;
                sonuc['denizNokta'] = [p[0], p[1]];
              }
            }
          }
          if (enYakin != null && enYakin <= 50) sonuc['denizKm'] = enYakin;
        } catch (_) {}
        if (sonuc['denizKm'] == null && neKm <= 50) {
          sonuc['denizKm'] = neKm;
          sonuc['denizYaklasik'] = true; // Natural Earth 1:10M kıyı çizgisi
          sonuc.remove('denizNokta');
        }
      }
    } else try {
      for (final r in const [10000.0, 25000.0, 50000.0]) {
        final bb = kutu(r);
        final el = await _overpassGetir('[out:json][timeout:40][bbox:$bb];way[natural=coastline];out geom($bb) qt;',
            sn: 40);
        double? enYakin;
        for (final ham in el) {
          if (ham is! Map) continue;
          for (final p in noktalar(ham)) {
            final d = km(p[0], p[1]);
            if (enYakin == null || d < enYakin) {
              enYakin = d;
              sonuc['denizNokta'] = [p[0], p[1]];
            }
          }
        }
        if (enYakin != null && enYakin <= r / 1000) {
          sonuc['denizKm'] = enYakin;
          break;
        }
      }
    } catch (e) {
      sonuc['denizHata'] = true;
    }
    }();

    // ---- su kaynakları: adlı baraj / göl / gölet (15 km içi hepsi, ötesi en yakın 3), adlı nehirler (20 km),
    //      10 km içindeki her baraj seddesi (adlı adsız), adsız göller yalnızca gerçek göl boyundaysa (250 m+).
    //      Havuzlar ve atık su / arıtma havuzları su kaynağı sayılmaz.
    try {
      final bb = kutu(40000);
      final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
      final el = await _overpassGetir('''
[out:json][timeout:60][bbox:$bb];
(
  way[natural=water][name][water~"^(lake|reservoir|lagoon|oxbow)\$"];
  relation[natural=water][name][water~"^(lake|reservoir|lagoon|oxbow)\$"];
  way[natural=water][name][!water];
  relation[natural=water][name][!water];
  way[landuse=reservoir][name];
  relation[landuse=reservoir][name];
  way[natural=water](around:10000,$a);
  relation[natural=water](around:10000,$a);
  way[landuse=reservoir](around:10000,$a);
  relation[landuse=reservoir](around:10000,$a);
  way[waterway=dam](around:10000,$a);
  way[waterway=dam][name];
  way[waterway=river][name](around:20000,$a);
);
out geom($bb) qt;
''', sn: 60);
      const suTurleri = {
        'reservoir': 'Baraj / gölet', 'pond': 'Gölet', 'lake': 'Göl', 'lagoon': 'Lagün', 'oxbow': 'Göl',
      };
      final havuzAdi =
          RegExp(r'havuz|atık ?su|atiksu|arıtma|aritma|yüzme|pool|lagünü|çeşme|cesme|sebil|yalak', caseSensitive: false);
      final goller = <String, Map<String, dynamic>>{};
      final sular = <Map<String, dynamic>>[]; // adsız su yüzeyleri (sedde eşleştirmesi için)
      final seddeler = <Map<String, dynamic>>[];
      final adliSular = <List<List<double>>>[];
      for (final ham in el) {
        if (ham is! Map) continue;
        final t = ham['tags'] is Map ? Map<String, dynamic>.from(ham['tags']) : <String, dynamic>{};
        final l = noktalar(ham);
        if (l.isEmpty) continue;
        var enYakin = double.infinity;
        var ep = l.first;
        double minA = 90, maxA = -90, minO = 180, maxO = -180;
        for (final p in l) {
          final dd = km(p[0], p[1]);
          if (dd < enYakin) {
            enYakin = dd;
            ep = p;
          }
          minA = math.min(minA, p[0]);
          maxA = math.max(maxA, p[0]);
          minO = math.min(minO, p[1]);
          maxO = math.max(maxO, p[1]);
        }
        if (enYakin > 40) continue;
        final boyKm = math.max((maxA - minA) * 110.574, (maxO - minO) * 111.32 * math.cos(lat * math.pi / 180));
        var ad = suAdiDuzelt((t['name:tr'] ?? t['name'] ?? '').toString().trim());
        // ad yerine genel sözcük yazılmışsa ("Su birikintisi", "Gölet", "Pond") ad sayılmaz; birikinti hiç gösterilmez
        if (RegExp('birikinti', caseSensitive: false).hasMatch(ad)) continue;
        if (RegExp(r'^(su|göl|gol|gölet|golet|gölcük|pond|lake|water|reservoir|baraj|dam|sulama göleti)$',
                caseSensitive: false)
            .hasMatch(ad)) {
          ad = '';
        }
        if (t['waterway'] == 'dam') {
          // adı yalnızca seddesinde kayıtlı göletler de var (Söke: "Çavdar Göleti" sedde kaydı, göl yüzeyi adsız):
          // adlı sedde 40 km içinde, adsız sedde 10 km içinde sayılır
          if (enYakin <= 10 || ad.isNotEmpty) seddeler.add({'ad': ad, 'km': enYakin, 'n': l, 'lat': ep[0], 'lon': ep[1]});
          continue;
        }
        if (t['waterway'] == 'river') {
          if (enYakin > 20 || ad.isEmpty) continue;
          final anahtar = 'nehir:$ad';
          final onceki = goller[anahtar];
          if (onceki == null || (onceki['km'] as double) > enYakin) {
            goller[anahtar] = {'ad': ad, 'tur': 'Nehir / çay', 'km': enYakin, 'lat': ep[0], 'lon': ep[1]};
          }
          continue;
        }
        final w = t['water']?.toString();
        // akarsu yatağı alanları dere / nehir çizgisi olarak zaten sayılıyor; havuz, atık su vb. su kaynağı değil
        if (w != null && t['landuse'] != 'reservoir' && !suTurleri.containsKey(w)) continue;
        if (ad.isNotEmpty && havuzAdi.hasMatch(ad)) continue;
        final tur = t['landuse'] == 'reservoir' ? 'Baraj / gölet' : (suTurleri[w] ?? 'Göl');
        if (ad.isEmpty) {
          if (enYakin <= 10) sular.add({'km': enYakin, 'n': l, 'boy': boyKm, 'tur': tur, 'lat': ep[0], 'lon': ep[1]});
          continue;
        }
        adliSular.add(l);
        // adı olsa da birkaç metrelik su (çeşme yalağı, havuz) göl değildir: seddesiz göl en az 150 m olmalı
        if (tur != 'Baraj / gölet' && boyKm < 0.15) continue;
        final onceki = goller[ad];
        if (onceki == null || (onceki['km'] as double) > enYakin) {
          goller[ad] = {'ad': ad, 'tur': tur, 'km': enYakin, 'lat': ep[0], 'lon': ep[1]};
        }
      }
      // iki şekil birbirine 300 m'den yakın mı (sedde ile göl yüzeyi)
      bool yakin(List<List<double>> x, List<List<double>> y) {
        for (final p in x) {
          for (final q in y) {
            if (_kmArasi(p[0], p[1], q[0], q[1]) < 0.3) return true;
          }
        }
        return false;
      }

      final kullanilanSu = <int>{};
      for (final sd in seddeler) {
        final n = sd['n'] as List<List<double>>;
        if (adliSular.any((x) => yakin(n, x))) continue; // adlı baraj / gölet olarak zaten listede
        var km0 = sd['km'] as double;
        for (var i = 0; i < sular.length; i++) {
          if (yakin(n, sular[i]['n'] as List<List<double>>)) {
            kullanilanSu.add(i);
            if ((sular[i]['km'] as double) < km0) {
              km0 = sular[i]['km'] as double;
              sd['lat'] = sular[i]['lat'];
              sd['lon'] = sular[i]['lon'];
            }
          }
        }
        final sAd = (sd['ad'] as String);
        final anahtar = sAd.isEmpty ? '#sedde${goller.length}' : sAd;
        if (goller.containsKey(anahtar) && (goller[anahtar]!['km'] as double) <= km0) continue;
        goller[anahtar] = sAd.isEmpty
            ? {'ad': 'Baraj / gölet', 'tur': 'adı haritada kayıtlı değil', 'km': km0, 'adsiz': true, 'sedde': true,
                'lat': sd['lat'], 'lon': sd['lon']}
            : {'ad': sAd, 'tur': 'Baraj / gölet', 'km': km0, 'sedde': true, 'lat': sd['lat'], 'lon': sd['lon']};
      }
      // Sade ve gerçekçi seçim: bir yerleşimin yakınında adı bilinen bir göl, bir (nadiren iki) baraj ve
      // bir nehir olur. Her su birikintisi göl sayılmaz.
      //  - baraj / gölet: en yakın ADLI olan; ondan daha yakında seddesi kayıtlı adsız bir baraj varsa o da (en çok 2)
      //  - göl: en yakın ADLI doğal göl (1)
      //  - nehir: en yakın ADLI nehir / çay (1)
      //  - seddesi olmayan adsız sular hiç gösterilmez (maden çukuru, atık havuzu, birikinti olabilir)
      int kmSira(Map<String, dynamic> p, Map<String, dynamic> q) => (p['km'] as double).compareTo(q['km'] as double);
      bool barajMi(Map<String, dynamic> g) {
        final ad = trKucuk('${g['ad']}');
        return g['sedde'] == true || g['tur'] == 'Baraj / gölet' || g['tur'] == 'Gölet' ||
            ad.contains('baraj') || ad.contains('gölet');
      }
      final tum = goller.values.toList()..sort(kmSira);
      final adliBaraj = tum.where((g) => g['adsiz'] != true && g['tur'] != 'Nehir / çay' && barajMi(g)).toList();
      final adsizBaraj = tum.where((g) => g['adsiz'] == true && g['sedde'] == true).toList();
      final adliGol = tum.where((g) => g['adsiz'] != true && g['tur'] != 'Nehir / çay' && !barajMi(g)).toList();
      final nehir = tum.where((g) => g['tur'] == 'Nehir / çay').toList();
      final secilen = <Map<String, dynamic>>[
        if (adliBaraj.isNotEmpty) adliBaraj.first,
        if (adsizBaraj.isNotEmpty &&
            (adsizBaraj.first['km'] as double) <= 10 &&
            (adliBaraj.isEmpty || (adsizBaraj.first['km'] as double) < (adliBaraj.first['km'] as double)))
          adsizBaraj.first,
        if (adliGol.isNotEmpty) adliGol.first,
        if (nehir.isNotEmpty) nehir.first,
      ]..sort(kmSira);
      sonuc['goller'] = secilen;
    } catch (e) {
      sonuc['golHata'] = true;
      sonuc['goller'] = <Map<String, dynamic>>[];
    }
    await denizIs;
    return sonuc;
  }

  static List<List<double>>? _kiyi;

  /// Uygulamaya gömülü kıyı çizgisine (Natural Earth 1:10M, Türkiye çevresi) kuş uçuşu en kısa mesafe (km).
  static Future<double?> _kiyiMesafe(double lat, double lon) async {
    _kiyi ??= [
      for (final l in jsonDecode(await rootBundle.loadString('assets/deniz_kiyi.json')) as List)
        [for (final v in l as List) (v as num).toDouble()]
    ];
    if (_kiyi!.isEmpty) return null;
    final kx = 111320.0 * math.cos(lat * math.pi / 180), ky = 110574.0;
    double? enAz;
    for (final l in _kiyi!) {
      for (var i = 0; i + 3 < l.length; i += 2) {
        final ax = (l[i] - lon) * kx, ay = (l[i + 1] - lat) * ky;
        final bx = (l[i + 2] - lon) * kx, by = (l[i + 3] - lat) * ky;
        final dx = bx - ax, dy = by - ay;
        final uz = dx * dx + dy * dy;
        var t = uz == 0 ? 0.0 : -(ax * dx + ay * dy) / uz;
        t = t.clamp(0.0, 1.0);
        final px = ax + t * dx, py = ay + t * dy;
        final d = math.sqrt(px * px + py * py);
        if (enAz == null || d < enAz) enAz = d;
      }
    }
    return enAz == null ? null : enAz / 1000;
  }

  /// Parselin çevresindeki önemli yerler (ilçe sınırına bakılmaz, yarıçapla): her türden en yakın bir tane.
  /// 'hizmet': hastane, okul, market, akaryakıt, kaplıca, istasyon...  'tesis': taş ocağı, santral, çöplük...
  /// Yalnızca türü ve kuş uçuşu mesafesi yazılır; iyi / kötü yorumu yapılmaz.
  // Adından tanıma: Türkçe yazılış biçimleri ve yaygın marka adları (etiketi eksik ya da farklı olan kayıtlar için).
  // Sıra önemlidir: üstteki eşleşme kazanır.
  static final List<(RegExp, String, String)> _adKurallari = [
    // tesisler
    (RegExp(r'termik|kömür santral'), 'tesis', 'Termik santral'),
    (RegExp(r'jeotermal'), 'tesis', 'Jeotermal santral'),
    (RegExp(r'doğal ?gaz (çevrim )?santral|kombine çevrim|dgkç'), 'tesis', 'Doğalgaz santrali'),
    (RegExp(r'biyogaz|biogaz|biyokütle|biyometan'), 'tesis', 'Biyogaz / biyokütle santrali'),
    (RegExp(r'(^|\s)ges($|\s)|güneş enerji|güneş santral|solar'), 'tesis', 'Güneş enerjisi santrali (GES)'),
    (RegExp(r'(^|\s)res($|\s)|rüzg[aâ]r (enerji|santral|türbin)'), 'tesis', 'Rüzgar santrali (RES)'),
    (RegExp(r'(^|\s)hes($|\s)|hidroelektrik|regülatör'), 'tesis', 'Hidroelektrik santrali'),
    (RegExp(r'taş ?ocağı|kum ocağı|çakıl ocağı|kireç ocağı|mermer ocağı|granit ocağı|kalker|maden|madencilik|'
        r'konkasör|kırma ?eleme|mıcır|agrega|kömür ocağı|linyit|ocakları'), 'tesis', 'Maden / taş ocağı'),
    (RegExp(r'hazır beton|beton santral|beton tesis|asfalt plent|plent|asfalt şantiye|bitüm'), 'tesis', 'Beton / asfalt santrali'),
    (RegExp(r'çimento|tuğla|kiremit|fabrika|kimya|gübre|tabakhane|deri sanayi|dökümhane|haddehane|demir çelik|'
        r'yem fabrika|un fabrika|şeker fabrika|kağıt fabrika|seramik|cam fabrika|plastik|boya sanayi'), 'tesis', 'Fabrika'),
    // "çöp" tek başına yetmez: "Ali Baba Çöpşiş" bir lokanta (çöp şiş)
    (RegExp(r'çöplük|çöplüğü|çöp (döküm|depolama|toplama|aktarma|sahası|alanı|tesisi|deposu|imha)|katı atık|düzenli depolama|vahşi depolama|hafriyat|döküm sahası|döküm alanı|atık depolama|'
        r'atık bertaraf|tıbbi atık'), 'tesis', 'Çöplük / döküm alanı'),
    (RegExp(r'arıtma'), 'tesis', 'Atık su arıtma tesisi'),
    (RegExp(r'mezbaha|kesimhane|kombina|et entegre'), 'tesis', 'Mezbaha / kesimhane'),
    (RegExp(r'hurda|geri dönüşüm|hurdalık|oto mezarlığı|ömrünü tamamlamış'), 'tesis', 'Hurda / geri dönüşüm'),
    (RegExp(r'lpg dolum|tüp dolum|akaryakıt depo|yakıt depo|petrol depo|gaz depo|dolum tesis'), 'tesis', 'Akaryakıt / LPG depolama'),
    (RegExp(r'tavuk|piliç|yumurta|kanatlı|kümes|hindi|besihane|besi (çiftlik|tesis|ahır)|hayvancılık|mandıra|'
        r'ahırı|ağılı|çiftliği|koyunculuk|keçicilik|büyükbaş|küçükbaş|domuz|kaz çiftlik|ördek|bıldırcın'), 'tesis', 'Hayvan çiftliği'),
    (RegExp(r'kışla|garnizon|askeri|atış (alanı|sahası)|poligon|tugay|alay komutan|tabur|mühimmat|cephanelik|'
        r'jandarma komando|hudut'), 'tesis', 'Askeri alan'),
    (RegExp(r'baz istasyon|gsm (anten|kule)|turkcell (baz|kule)|vodafone (baz|kule)|türk telekom (baz|kule)|'
        r'verici|röle istasyon'), 'tesis', 'Baz istasyonu / verici'),
    // hizmetler
    (RegExp(r'termal|kaplıca|kaplica|ılıca|ilıca|şifalı su'), 'hizmet', 'Kaplıca / termal'),
    (RegExp(r'veteriner|hayvan hastane'), 'hizmet', 'Veteriner'),
    (RegExp(r'hastane|hastanesi|tıp merkez|tip merkez|medical'), 'hizmet', 'Hastane'),
    (RegExp(r'sağlık ocağı|aile sağlığı|(^|\s)asm($|\s)|sağlık merkez|sağlık evi|poliklinik|toplum sağlığı'), 'hizmet', 'Sağlık ocağı / ASM'),
    (RegExp(r'eczane|eczanesi'), 'hizmet', 'Eczane'),
    (RegExp(r'üniversite|fakülte|yüksekokul|meslek yüksek'), 'hizmet', 'Üniversite'),
    (RegExp(r'okulu|ilkokul|ortaokul|lisesi|anaokulu|ilköğretim|imam hatip|kolej'), 'hizmet', 'Okul'),
    (RegExp(r'jandarma|karakol|emniyet|polis'), 'hizmet', 'Jandarma / polis'),
    (RegExp(r'(^|\s)ptt($|\s)|postane'), 'hizmet', 'PTT'),
    (RegExp(r'itfaiye'), 'hizmet', 'İtfaiye'),
    (RegExp(r'pazar ?yeri|semt pazarı|köylü pazarı|halk pazarı|kapalı pazar|üretici pazarı'), 'hizmet', 'Pazar yeri'),
    (RegExp(r'otogar|otobüs terminal|şehirler ?arası'), 'hizmet', 'Otobüs terminali'),
    (RegExp(r'akaryakıt|petrol ofisi|(^|\s)opet|shell|aytemiz|(^|\s)bp($|\s)|(^|\s)po($|\s)|lukoil|total(energies)?|'
        r'türkiye petrolleri|moil|kadoil|alpet|sunpet|go petrol|petline|termo petrol|soil'), 'hizmet', 'Akaryakıt istasyonu'),
    (RegExp(r'market|bakkal|süpermarket|migros|(^|\s)bim($|\s)|a101|a-101|şok market|(^|\s)şok($|\s)|carrefour|'
        r'tarım kredi|file market|hakmar|bizim toptan|metro gross|onur market|yunus market|bakkaliye'), 'hizmet', 'Market'),
  ];
  // sunucuya gönderilen ad deseni: kuralların hepsini kapsayan kaba arama (sınıflandırma yukarıdaki kurallarla)
  static const _adDesen = 'termik|santral|biyogaz|biyokütle|jeotermal|güneş enerji|rüzgar|regülatör|hidroelektrik|'
      'ocağı|maden|kalker|konkasör|kırma eleme|mıcır|agrega|linyit|beton|plent|asfalt|çimento|tuğla|kiremit|'
      'fabrika|kimya|gübre|tabakhane|dökümhane|demir çelik|seramik|çöp|katı atık|depolama|hafriyat|döküm|bertaraf|'
      'arıtma|mezbaha|kesimhane|kombina|hurda|geri dönüşüm|lpg|tüp dolum|dolum tesis|tavuk|piliç|yumurta|kanatlı|'
      'kümes|hindi|besihane|hayvancılık|mandıra|çiftliği|koyunculuk|büyükbaş|küçükbaş|kışla|garnizon|askeri|'
      'atış|poligon|tugay|alay|mühimmat|baz istasyon|verici|röle|termal|kaplıca|kaplica|ılıca|ilıca|şifalı|'
      'veteriner|hastane|tıp merkez|sağlık|poliklinik|eczane|üniversite|fakülte|yüksekokul|okulu|ilkokul|ortaokul|'
      'lisesi|anaokulu|imam hatip|jandarma|karakol|emniyet|ptt|postane|itfaiye|pazar|otogar|terminal|akaryakıt|'
      'petrol|opet|shell|aytemiz|lukoil|market|bakkal|migros|bim|a101|şok|carrefour|tarım kredi|hakmar';

  /// Dışarıdan (Köy Özeti) kullanım: yerin adından tür (grup, tür) ve sunucu arama deseni.
  static (String, String)? adlaSinifla(String ad) {
    final k = trKucuk(ad), kA = trHarfsiz(ad);
    for (var i = 0; i < _adKurallari.length; i++) {
      final (re, grup, tur) = _adKurallari[i];
      if (re.hasMatch(k) || _adKurallariA[i].hasMatch(kA)) return (grup, tur);
    }
    return null;
  }

  /// Ad kurallarının Türkçe harfsiz eşi (aynı sıra): "saglik ocagi" de "Sağlık ocağı / ASM" olur.
  // "şok" harfsiz "sok" olur ve "sok" sokak kısaltmasıdır: harfsiz eşte o seçenek kullanılmaz
  static final List<RegExp> _adKurallariA = [
    for (final (re, _, _) in _adKurallari) RegExp(trHarfsiz(re.pattern).replaceAll(r'|(^|\s)sok($|\s)', ''))
  ];

  static String adDesenSunucu() => _adDesenSunucu();

  /// Harita sunucusu Türkçe büyük/küçük harfi (Ç, Ş, Ğ, İ, Ö, Ü) eşleştirmez: her sözcüğün ilk harfi iki biçimde yazılır.
  static String _adDesenSunucu() {
    const buyuk = {'ç': 'Ç', 'ş': 'Ş', 'ğ': 'Ğ', 'ı': 'I', 'i': 'İ', 'ö': 'Ö', 'ü': 'Ü'};
    return _adDesen.split('|').map((p) {
      return p.split(' ').map((w) {
        if (w.isEmpty) return w;
        final b = buyuk[w[0]];
        return b == null ? w : '[${w[0]}$b]${w.substring(1)}';
      }).join(' ');
    }).join('|');
  }

  // ---- hizmet yedekleri: Google Haritalar yer araması (kullanıcının Google anahtarıyla) ve OpenFreeMap karoları.
  // Sonuçlar harita kaydı biçimine çevrilir (amenity / shop etiketi + ad + konum); sınıflandırma aynı kurallarla yapılır.
  static const _googleHizmetTurleri = <(String, String, String, int)>[
    // (Google türü, etiket, değer, yarıçap m)
    ('hospital', 'amenity', 'hospital', 30000),
    ('doctor', 'amenity', 'clinic', 15000),
    ('pharmacy', 'amenity', 'pharmacy', 15000),
    ('primary_school', 'amenity', 'school', 10000),
    ('secondary_school', 'amenity', 'school', 10000),
    ('school', 'amenity', 'school', 10000),
    ('supermarket', 'shop', 'supermarket', 10000),
    ('grocery_store', 'shop', 'convenience', 10000),
    ('gas_station', 'amenity', 'fuel', 15000),
    ('police', 'amenity', 'police', 15000),
    ('post_office', 'amenity', 'post_office', 15000),
    ('bank', 'amenity', 'bank', 15000),
    ('veterinary_care', 'amenity', 'veterinary', 15000),
    ('fire_station', 'amenity', 'fire_station', 15000),
    ('university', 'amenity', 'university', 30000),
    ('bus_station', 'amenity', 'bus_station', 30000),
  ];

  static Future<List> _googleHizmet(double lat, double lon, String? anahtar) async {
    if (anahtar == null || anahtar.trim().isEmpty) return const [];
    final sonuc = <Map<String, dynamic>>[];
    await Future.wait([
      for (final (gt, k, v, r) in _googleHizmetTurleri)
        () async {
          try {
            final cevap = await http
                .post(Uri.parse('https://places.googleapis.com/v1/places:searchNearby'),
                    headers: {
                      'Content-Type': 'application/json',
                      'X-Goog-Api-Key': anahtar.trim(),
                      'X-Goog-FieldMask': 'places.displayName,places.location,places.businessStatus',
                    },
                    body: jsonEncode({
                      'includedTypes': [gt],
                      'maxResultCount': 6,
                      'rankPreference': 'DISTANCE',
                      'languageCode': 'tr',
                      'locationRestriction': {
                        'circle': {
                          'center': {'latitude': lat, 'longitude': lon},
                          'radius': r.toDouble(),
                        }
                      },
                    }))
                .timeout(const Duration(seconds: 20));
            if (cevap.statusCode != 200) return;
            for (final p in ((jsonDecode(utf8.decode(cevap.bodyBytes)) as Map)['places'] as List? ?? const [])) {
              if (p is! Map) continue;
              if (p['businessStatus'] != null && p['businessStatus'] != 'OPERATIONAL') continue;
              final ad = '${(p['displayName'] as Map?)?['text'] ?? ''}'.trim();
              final yer = p['location'] as Map?;
              if (ad.isEmpty || yer == null) continue;
              // "doktor" türü özel muayenehaneleri de kapsar: yalnızca ASM / sağlık ocağı / sağlık merkezi alınır
              if (gt == 'doctor' &&
                  !RegExp(r'asm|aile sağlığı|aile sagligi|sağlık ocağı|saglik ocagi|sağlık merkezi|saglik merkezi|sağlık evi',
                          caseSensitive: false)
                      .hasMatch(ad)) {
                continue;
              }
              sonuc.add({
                'type': 'node',
                'lat': (yer['latitude'] as num).toDouble(),
                'lon': (yer['longitude'] as num).toDouble(),
                'tags': {'name': ad, k: v},
                'kaynak': 'google',
              });
            }
          } catch (_) {}
        }(),
    ]);
    return sonuc;
  }

  static Future<List> _karoHizmet(double lat, double lon) async {
    try {
      final l = await VektorKaro.ogeler(lat, lon, yakinM: 7000, uzakM: 100);
      // yalnızca adı olan hizmet / dükkân noktaları
      return [
        for (final e in l)
          if (e['type'] == 'node' && (e['tags'] as Map?)?['name'] != null && (e['tags'] as Map)['place'] == null) e
      ];
    } catch (_) {
      return const [];
    }
  }

  // ---- hizmet sınıflandırmasının son kontrolü (her kaynak için: harita, Google, Overture, adla arama)
  // Kontrolden çıkan dersler: "Toki İlköğretim Okulu" üniversite değildir; "ING ATM" banka şubesi değildir;
  // "Trafik Polisi Kontrol Noktası" karakol değildir; "İl Afet Acil Durum Müdürlüğü" itfaiye değildir;
  // "Diş Hastanesi" genel hastane değildir (ağız ve diş sağlığı ayrı satır).
  /// Deneme düzeni (test/kontrol_test.dart) için dışarıya açık kapılar.
  static (String, String)? hizmetDuzeltDene((String, String)? g, Map t) => _hizmetDuzelt(g, t);
  static Future<Map<String, dynamic>?> ilceNufusIkinciDene(String il, String ilce) => _ilceNufusIkinci(il, ilce);
  static Future<Map<String, dynamic>?> ilceNufusTuikDene(String il, String ilce) => _ilceNufusTuik(il, ilce);
  static Future<bool> mebOkulVarDene(String il, String ad) => _mebOkulVar(il, ad);
  static bool yolcuHavalimaniMi(String icao) => _yolcuHavalimani.contains(icao.trim().toUpperCase());
  static bool nufusTutarDene(Map? ana, List<Map?> digerleri) => _nufusTutar(ana, digerleri);

  static (String, String)? _hizmetDuzelt((String, String)? g, Map t) {
    if (g == null || g.$1 != 'hizmet') return g;
    final ad = trKucuk('${t['name:tr'] ?? t['name'] ?? ''}');
    final okulAdi = RegExp(r'ilkokul|ortaokul|ilköğretim|ilkogretim|lisesi|lise\b|anaokul|anasınıf|kreş|okulu');
    // adı bir yol / cadde adıysa ("İzmir - Gönen Yolu") kayıt bir yolun ya da yol üstündeki durağın kaydıdır,
    // o hizmetin kendisi değildir: alınmaz
    if (RegExp(r'(^|\s)(yolu|caddesi|cad\.?|sokağı|sokak|sok\.?|bulvarı|karayolu|otoyolu|çevre yolu|kavşağı|köprüsü)$')
        .hasMatch(ad.trim())) {
      return null;
    }
    switch (g.$2) {
      case 'Sağlık ocağı / ASM':
        // köy sağlık evi aile sağlığı merkezi değildir (ASM ekibinin belirli günlerde geldiği oda): ayrı satır
        if (RegExp(r'sağlık evi|saglik evi').hasMatch(ad)) return ('hizmet', 'Sağlık evi');
        return g;
      case 'Üniversite':
        // "College" tek başına üniversite değildir (Söke'de "American Culture College" bir dil kursu)
        if (RegExp(r'üniversite|universite|fakülte|fakulte|yüksekokul|yuksekokul|meslek yüksek|\bmyo\b|enstitü|kampüs|kampus|university')
            .hasMatch(ad)) {
          return g;
        }
        return okulAdi.hasMatch(ad) ? ('hizmet', 'Okul') : null;
      case 'Okul':
        // kurs, dershane, rehabilitasyon / özel eğitim merkezi, halk eğitim merkezi okul değildir
        if (RegExp(r'sürücü|surucu|dershane|kurs|etüt|etut|dil okulu|müzik|dans|yüzme|rehabilitasyon|eğitim merkezi|'
                r'egitim merkezi|akademi|college|culture|etüd|rehberlik')
            .hasMatch(ad)) {
          return null;
        }
        return g;
      case 'Hastane':
        // adı sağlık ocağı / aile sağlığı merkezi / sağlık evi olan kayıt hastane değildir (Söke: "Savucu Sağlık Ocağı";
        // Türkçe harfsiz "Saglık Ocagı" da: ad harfsiz biçimiyle de denetlenir)
        final adA = trHarfsiz(ad);
        if (RegExp(r'saglik evi').hasMatch(adA)) return ('hizmet', 'Sağlık evi');
        if (RegExp(r'saglik ocagi|aile sagligi|(^|\s)asm($|\s)|toplum sagligi|saglik merkezi').hasMatch(adA)) {
          return ('hizmet', 'Sağlık ocağı / ASM');
        }
        if (RegExp(r'diş|dis hastane|ağız ve diş|agiz ve dis|adsm|dental').hasMatch(ad) ||
            '${t['healthcare:speciality'] ?? ''}'.contains('dentist')) {
          return ('hizmet', 'Ağız ve diş sağlığı');
        }
        if (RegExp(r'tıp merkezi|tip merkezi|poliklinik|fizik tedavi|diyaliz|göz merkezi|estetik|laboratuvar|görüntüleme')
            .hasMatch(ad)) {
          return ('hizmet', 'Tıp merkezi / poliklinik');
        }
        return g;
      case 'Banka':
        if (RegExp(r'\batm\b|bankamatik|para çekme').hasMatch(ad) || t['amenity'] == 'atm') return null;
        return g;
      case 'Jandarma / polis':
        if (RegExp(r'kontrol noktası|kontrol noktasi|uygulama noktası|checkpoint|denetim noktası|lojman|sosyal tesis|okulu|eğitim')
            .hasMatch(ad)) {
          return null;
        }
        return g;
      case 'İtfaiye':
        if (RegExp(r'afet|afad|acil durum').hasMatch(ad)) return null;
        return g;
      case 'Veteriner':
        // akvaryum / pet shop / mama satıcısı veteriner değildir (Söke: "Melissa Akvaryum")
        if (RegExp(r'akvaryum|pet ?shop|petshop|\bpet\b|evcil|mama|yem |kuşçu|kuş evi').hasMatch(ad) &&
            !RegExp(r'veteriner|klinik|hekim').hasMatch(ad)) {
          return null;
        }
        return g;
      case 'PTT':
        if (RegExp(r'kargo').hasMatch(ad) && !ad.contains('ptt')) return null;
        return g;
    }
    return g;
  }

  /// Kurumun devlet / özel / üniversite olduğu: yalnızca kaydında ya da adında açıkça yazıyorsa (yorum yok)
  static String? _sahiplik(Map t) {
    final ad = trKucuk('${t['name:tr'] ?? t['name'] ?? ''}');
    final op = '${t['operator:type'] ?? ''}'.toLowerCase();
    if (op == 'private' || RegExp(r'^özel |\bözel\b').hasMatch(ad)) return 'özel';
    if (RegExp(r'üniversite|universite').hasMatch(ad) && RegExp(r'hastane|tıp|tip').hasMatch(ad)) return 'üniversite';
    if (op == 'public' || op == 'government' ||
        RegExp(r'devlet hastane|şehir hastane|sehir hastane|eğitim ve araştırma|egitim ve arastirma|ağız ve diş sağlığı merkezi|toplum sağlığı|aile sağlığı|asm\b|sağlık ocağı')
            .hasMatch(ad)) {
      return 'devlet';
    }
    return null;
  }

  /// İl plaka kodları (MEB okul listesi sorgusu için).
  static const _plakaIller = [
    'adana', 'adıyaman', 'afyonkarahisar', 'ağrı', 'amasya', 'ankara', 'antalya', 'artvin', 'aydın', 'balıkesir',
    'bilecik', 'bingöl', 'bitlis', 'bolu', 'burdur', 'bursa', 'çanakkale', 'çankırı', 'çorum', 'denizli',
    'diyarbakır', 'edirne', 'elazığ', 'erzincan', 'erzurum', 'eskişehir', 'gaziantep', 'giresun', 'gümüşhane',
    'hakkari', 'hatay', 'ısparta', 'mersin', 'istanbul', 'izmir', 'kars', 'kastamonu', 'kayseri', 'kırklareli',
    'kırşehir', 'kocaeli', 'konya', 'kütahya', 'malatya', 'manisa', 'kahramanmaraş', 'mardin', 'muğla', 'muş',
    'nevşehir', 'niğde', 'ordu', 'rize', 'sakarya', 'samsun', 'siirt', 'sinop', 'sivas', 'tekirdağ', 'tokat',
    'trabzon', 'tunceli', 'şanlıurfa', 'uşak', 'van', 'yozgat', 'zonguldak', 'aksaray', 'bayburt', 'karaman',
    'kırıkkale', 'batman', 'şırnak', 'bartın', 'ardahan', 'ığdır', 'yalova', 'karabük', 'kilis', 'osmaniye', 'düzce',
  ];

  /// EN GÜVENİLİR KAYNAK (okul): Milli Eğitim Bakanlığı'nın okul listesi. Okul adı bu ilin MEB listesinde aynı
  /// adla (ve aynı okul türüyle) kayıtlıysa doğrulanmış sayılır; başka kaynak beklenmez.
  static Future<bool> _mebOkulVar(String ilAd, String okulAd) async {
    final plaka = _plakaIller.indexOf(trKucuk(ilAd).replaceAll('i̇', 'i')) + 1;
    final sl = _plakaIller.map(_slug).toList().indexOf(_slug(ilAd)) + 1;
    final il = plaka > 0 ? plaka : sl;
    if (il <= 0) return false;
    const tur = ['anaokulu', 'ilkokulu', 'ortaokulu', 'lisesi', 'ilköğretim', 'imam hatip', 'meslek'];
    String sade(String x) => trKucuk(x).replaceAll(RegExp(r'[^a-zçğıöşüâîû0-9 ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final aranan = sade(okulAd);
    final kelimeler = aranan.split(' ').where((w) => w.length >= 3).toSet();
    if (kelimeler.isEmpty) return false;
    final d = <String, String>{
      'draw': '1', 'start': '0', 'length': '25', 'search[value]': okulAd, 'search[regex]': 'false',
      'order[0][column]': '0', 'order[0][dir]': 'asc', 'il': '$il', 'ilce': '0',
    };
    for (var i = 0; i < 3; i++) {
      d['columns[$i][data]'] = 'OKUL_ADI';
      d['columns[$i][searchable]'] = 'true';
      d['columns[$i][orderable]'] = 'true';
    }
    try {
      final r = await http.post(Uri.parse('https://www.meb.gov.tr/baglantilar/okullar/okullar_ajax.php'),
          headers: const {
            'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124 Mobile Safari/537.36',
            'X-Requested-With': 'XMLHttpRequest',
            'Referer': 'https://www.meb.gov.tr/baglantilar/okullar/index.php',
          },
          body: d).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return false;
      for (final o in ((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['data'] as List? ?? const [])) {
        // "ORDU - ÜNYE - Fatih Meydan Ortaokulu" → okul adı kısmı
        final ad = sade('${(o as Map)['OKUL_ADI'] ?? ''}'.split(' - ').last);
        final adK = ad.split(' ').toSet();
        if (!kelimeler.every(adK.contains)) continue;
        // okul türü tutmalı (ilkokul ≠ ortaokul)
        if (tur.any((t) => aranan.contains(t) != ad.contains(t))) continue;
        return true;
      }
    } catch (_) {}
    return false;
  }

  static List<String> hizmetTeshis = [];

  /// Köyün parsele en yakın evi: köy merkezinin 250 m içindeki binalardan (yoksa merkeze 500 m içindeki en yakın
  /// binadan) başlayıp birbirine en çok [bag] metre olan binalarla büyüyen küme; kümenin parsele en yakın binası.
  /// Döner: (enlem, boylam, parsele uzaklık metre) ya da köyün binası yoksa null.
  static (double, double, double)? koyIlkEv(List<(double, double)> binalar, double mLat, double mLon,
      double Function((double, double)) parseleUzaklik, {double bag = 100}) {
    if (binalar.isEmpty) return null;
    final kx = 111320.0 * math.cos(mLat * math.pi / 180), ky = 110574.0;
    final xs = [for (final b in binalar) ((b.$2 - mLon) * kx, (b.$1 - mLat) * ky)];
    double d0(int i) => math.sqrt(xs[i].$1 * xs[i].$1 + xs[i].$2 * xs[i].$2);
    final kume = <int>{for (var i = 0; i < xs.length; i++) if (d0(i) <= 250) i};
    if (kume.isEmpty) {
      var en = -1;
      for (var i = 0; i < xs.length; i++) {
        if (d0(i) <= 500 && (en < 0 || d0(i) < d0(en))) en = i;
      }
      if (en < 0) return null;
      kume.add(en);
    }
    // ızgara: her hücre bag metre
    final izgara = <(int, int), List<int>>{};
    for (var i = 0; i < xs.length; i++) {
      (izgara[((xs[i].$1 / bag).floor(), (xs[i].$2 / bag).floor())] ??= []).add(i);
    }
    final kuyruk = [...kume];
    while (kuyruk.isNotEmpty) {
      final i = kuyruk.removeLast();
      final cx = (xs[i].$1 / bag).floor(), cy = (xs[i].$2 / bag).floor();
      for (var dx = -1; dx <= 1; dx++) {
        for (var dy = -1; dy <= 1; dy++) {
          for (final j in izgara[(cx + dx, cy + dy)] ?? const <int>[]) {
            if (kume.contains(j)) continue;
            final ex = xs[j].$1 - xs[i].$1, ey = xs[j].$2 - xs[i].$2;
            if (ex * ex + ey * ey <= bag * bag) {
              kume.add(j);
              kuyruk.add(j);
            }
          }
        }
      }
    }
    int? en;
    double enD = double.infinity;
    for (final i in kume) {
      final d = parseleUzaklik(binalar[i]);
      if (d < enD) {
        enD = d;
        en = i;
      }
    }
    return en == null ? null : (binalar[en].$1, binalar[en].$2, enD);
  }
  static List<Map<String, dynamic>> sonFabrikalar = [];
  static Future<List<Map<String, dynamic>>> _onemliYerler(double lat, double lon,
      [String? googleAnahtar, String? ilAd]) async {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    // iki hafif sorgu, aynı anda (ada göre arama yapılmaz: sunucuyu çok yoruyor)
    // harita sunucusu yoğunken bu sorgular 1 dakikayı bulabiliyor: süre dolarsa bir kez daha denenir
    var basarisiz = 0;
    final dusen = <int>{};
    Future<List> dene(Future<List> Function() f, [int no = -1]) async {
      try {
        return await f();
      } catch (_) {
        basarisiz++;
        dusen.add(no);
        return <dynamic>[];
      }
    }

    // ÜÇ BAĞIMSIZ KAYNAK (kullanıcı isteği): harita (OpenStreetMap) + Overture (Meta / Microsoft / Foursquare) +
    // Google Haritalar her zaman birlikte sorulur. Bir yer ancak en az İKİ kaynakta aynı türle, birbirine yakın
    // konumda çıkarsa yazılır (aşağıda "doğrulama").
    var overtureHata = false;
    final fBagimsiz = Future.wait<List>([
      // Overture bir veri birleştiricisidir: içindeki Meta, Microsoft, Foursquare, AllThePlaces kayıtları birbirinden
      // BAĞIMSIZ kaynaklardır (23. madde). Kaynak adı veri kümesiyle yazılır; aynı yerin Meta ve Foursquare kayıtları
      // birbirini doğrular (Kozaklı kontrolü: akaryakıt, termal oteller tek "overture" sayıldığı için düşüyordu).
      OvertureYer.hizmetler(lat, lon, km: 12).then<List>(
          (v) => [
                for (final x in v)
                  {
                    ...x,
                    'kaynak': (x['veriler'] as List? ?? const []).isEmpty
                        ? 'overture'
                        : 'overture:${(x['veriler'] as List).first}',
                  }
              ],
          onError: (Object _) {
        overtureHata = true; // kaynak yanıt vermedi (boş cevap hata değildir: kırsalda kayıt olmayabilir)
        return <dynamic>[];
      }),
      _googleHizmet(lat, lon, googleAnahtar).catchError((Object _) => <dynamic>[]),
      // anahtarsız üçüncü kaynak: Wikidata (hastane, okul, üniversite, kamu binaları çoğunlukla kayıtlı)
      _wikidataYakin(lat, lon, 15).then<List>((v) => v, onError: (Object _) => <dynamic>[]),
    ]);
    final sonuclar = await Future.wait([
      // 1) hizmetler: haritadaki etiketlerden
      dene(() => _overpassGetir('''
[out:json][timeout:50];
(
  nwr[amenity=hospital](around:30000,$a);
  nwr[healthcare=hospital](around:30000,$a);
  nwr[amenity~"^(clinic|doctors|pharmacy|police|post_office|bank|veterinary|fire_station)\$"](around:15000,$a);
  nwr[healthcare~"^(centre|clinic|doctor|pharmacy)\$"](around:15000,$a);
  nwr[amenity~"^(school|kindergarten)\$"](around:10000,$a);
  nwr[amenity~"^(university|college)\$"](around:30000,$a);
  nwr[shop~"^(supermarket|convenience|general|grocery|department_store|mall|wholesale)\$"](around:10000,$a);
  nwr[amenity=marketplace](around:15000,$a);
  nwr[amenity=fuel](around:15000,$a);
  nwr[natural=hot_spring](around:30000,$a);
  nwr[amenity=public_bath](around:30000,$a);
  nwr[tourism~"^(hotel|motel|guest_house|apartment|resort)\$"][name~"termal|kaplıca|kaplica|ılıca|ilıca|thermal",i](around:30000,$a);
  nwr[leisure~"^(spa|resort|water_park|swimming_pool|hot_spring)\$"][name~"termal|kaplıca|kaplica|ılıca|ilıca|thermal",i](around:30000,$a);
  nwr[railway~"^(station|halt)\$"](around:10000,$a);
  nwr[amenity=bus_station](around:30000,$a);
  nwr[public_transport=station][bus=yes](around:30000,$a);
);
out center qt;
''', sn: 70), 0),
      // 2) tesisler: haritadaki etiketlerden
      dene(() => _overpassGetir('''
[out:json][timeout:50];
(
  nwr[landuse=quarry](around:3000,$a);
  nwr[man_made~"^(mineshaft|adit|works|mast|tower)\$"](around:3000,$a);
  nwr[industrial](around:3000,$a);
  nwr[landuse=industrial][name](around:3000,$a);
  nwr[power=plant](around:20000,$a);
  node[power=generator]["generator:source"=wind](around:5000,$a);
  nwr[landuse~"^(landfill|brownfield)\$"](around:5000,$a);
  nwr[amenity~"^(waste_disposal|recycling)\$"][recycling_type!=container](around:3000,$a);
  nwr[man_made=wastewater_plant](around:2000,$a);
  nwr[landuse=animal_keeping](around:1000,$a);
  nwr[building~"^(cowshed|stable|sty|barn|farm_auxiliary)\$"][name](around:1000,$a);
  nwr[landuse=military](around:3000,$a);
  nwr[military](around:3000,$a);
);
out center qt;
''', sn: 70)),
      // 3) adından: etiketi eksik ya da farklı yazılmış yerler (yol adları hariç)
      dene(() => _overpassGetir('''
[out:json][timeout:50];
nwr[name~"${_adDesenSunucu()}",i][!highway][!"addr:street"][!place][!waterway][!boundary][!natural](around:15000,$a);
out center qt;
''', sn: 70)),
    ]);
    final el = <dynamic>[
      for (final x in [...sonuclar[0], ...sonuclar[1], ...sonuclar[2]])
        if (x is Map) {...x, 'kaynak': 'osm'}
    ];
    final bagimsiz = await fBagimsiz;
    final overtureGeldi = !overtureHata, googleGeldi = bagimsiz[1].isNotEmpty;
    el.addAll([...bagimsiz[0], ...bagimsiz[1], ...bagimsiz[2]]);
    // harita sunucularının hepsi yanıt vermediyse: haritanın kendi yedekleri (aynı OpenStreetMap verisi)
    if (basarisiz >= 2 || dusen.contains(0)) {
      final yedekler = await Future.wait<List>([
        photonYakin(photonHizmetTesis, lat, lon, 30)
            .then<List>((v) => [for (final x in v) if (x is Map) {...x, 'kaynak': 'osm'}], onError: (Object _) => <dynamic>[]),
        _karoHizmet(lat, lon).then<List>((v) => [for (final x in v) if (x is Map) {...x, 'kaynak': 'osm'}]),
      ]);
      final yedek = [for (final l in yedekler) ...l];
      el.addAll(yedek);
      // hiçbir kaynak cevap vermediyse "boş" değil "alınamadı" sayılır (parsel açılınca yeniden sorulur)
      if (el.isEmpty || (dusen.contains(0) && yedek.isEmpty)) {
        throw Exception('hizmet kaynakları yanıt vermedi');
      }
    }
    // ikiden az kaynak yanıt verdiyse doğrulama yapılamaz: sonuç eksik sayılır, parsel açılınca yeniden sorulur
    final yedektenHizmet = dusen.contains(0) || !overtureGeldi || (!googleGeldi && googleAnahtar != null && googleAnahtar.trim().isNotEmpty);
    (String, String)? tur(Map t) {
      final am = t['amenity'], ad = trKucuk('${t['name:tr'] ?? t['name'] ?? ''}');
      if (am == 'hospital' || t['healthcare'] == 'hospital') {
        if (ad.contains('veteriner') || ad.contains('hayvan')) return ('hizmet', 'Veteriner');
        return ('hizmet', 'Hastane');
      }
      if (am == 'pharmacy' || t['healthcare'] == 'pharmacy') return ('hizmet', 'Eczane');
      if (am == 'veterinary') return ('hizmet', 'Veteriner');
      if (am == 'police') return ('hizmet', 'Jandarma / polis');
      if (am == 'post_office') return ('hizmet', 'PTT');
      if (am == 'fire_station') return ('hizmet', 'İtfaiye');
      if (am == 'bank') return ('hizmet', 'Banka');
      if (am == 'university' || am == 'college') return ('hizmet', 'Üniversite');
      if (am == 'clinic' || am == 'doctors' || const {'centre', 'clinic', 'doctor'}.contains(t['healthcare'])) {
        // İlçe Sağlık Müdürlüğü (ISM) gibi idari binalar muayene yeri değildir: ASM satırına yazılmaz
        final adHam = '${t['name:tr'] ?? t['name'] ?? ''}';
        if (ad.contains('müdürlü') || RegExp(r'\b(İSM|ISM)\b').hasMatch(adHam)) return null;
        return ('hizmet', 'Sağlık ocağı / ASM');
      }
      if (am == 'school' || am == 'kindergarten') return ('hizmet', 'Okul');
      if (const {'supermarket', 'convenience', 'general', 'grocery', 'department_store', 'mall', 'wholesale'}
          .contains(t['shop'])) {
        return ('hizmet', 'Market');
      }
      if (am == 'marketplace') return ('hizmet', 'Pazar yeri');
      if (am == 'fuel') return ('hizmet', 'Akaryakıt istasyonu');
      if (t['natural'] == 'hot_spring' || t['leisure'] == 'hot_spring') return ('hizmet', 'Kaplıca / termal');
      // hamam kaplıca değildir: yalnızca adında kaplıca / termal / ılıca geçenler
      if (am == 'public_bath') {
        return RegExp('kaplıca|kaplica|termal|ılıca|ilica').hasMatch(ad) ? ('hizmet', 'Kaplıca / termal') : null;
      }
      // termal otel / kaplıca tesisi: haritada otel ya da spa olarak kayıtlı, adında termal / kaplıca / ılıca geçenler
      if ((t['tourism'] != null || t['leisure'] != null) && RegExp('kaplıca|kaplica|termal|ılıca|ilica|thermal').hasMatch(ad)) {
        return ('hizmet', 'Kaplıca / termal');
      }
      if (t['railway'] == 'station' || t['railway'] == 'halt') return ('hizmet', 'Tren istasyonu');
      if (am == 'bus_station' || (t['public_transport'] == 'station' && t['bus'] == 'yes')) {
        return ('hizmet', 'Otobüs terminali');
      }
      if (t['highway'] == 'motorway_junction') return ('hizmet', 'Otoyol giriş-çıkışı');
      if (t['landuse'] == 'quarry') return ('tesis', 'Maden / taş ocağı');
      if (t['power'] == 'plant') {
        // haritada santral diye işaretlenmiş TEİAŞ trafo merkezleri (adı "... TM") santral değildir
        if (RegExp(r'(^|[\s-])tm$').hasMatch(ad) || ad.contains('trafo') || ad.contains('işletme ve bakım') ||
            trKucuk('${t['operator'] ?? ''}') == 'teiaş') {
          return ('tesis', 'Trafo merkezi');
        }
        var k = '${t['plant:source'] ?? t['generator:source'] ?? ''}';
        final yontem = '${t['plant:method'] ?? ''}';
        // biyogaz tesisleri bazen "gas" diye işaretlenir: adı ya da üretim yöntemi biyogaz diyorsa o yazılır
        if (ad.contains('biyogaz') || ad.contains('biogaz') || ad.contains('biyokütle') ||
            yontem == 'anaerobic_digestion' || yontem == 'gasification' ||
            const {'biogas', 'biomass', 'biofuel', 'waste'}.contains(k)) {
          return ('tesis', 'Biyogaz / biyokütle santrali');
        }
        if (k.isEmpty) {
          if (ad.contains('doğalgaz') || ad.contains('dgkç') || ad.contains('kombine çevrim')) k = 'gas';
          if (ad.contains('güneş') || RegExp(r'(^|\s)ges($|\s)').hasMatch(ad)) k = 'solar';
          if (ad.contains('rüzgar') || ad.contains('rüzgâr') || RegExp(r'(^|\s)res($|\s)').hasMatch(ad)) k = 'wind';
        }
        if (k == 'coal' || k == 'lignite') return ('tesis', 'Termik santral');
        if (k == 'gas') return ('tesis', 'Doğalgaz santrali');
        if (k == 'solar') return ('tesis', 'Güneş enerjisi santrali (GES)');
        if (k == 'wind') return ('tesis', 'Rüzgar santrali (RES)');
        if (k == 'hydro') return ('tesis', 'Hidroelektrik santrali');
        if (k == 'geothermal') return ('tesis', 'Jeotermal santral');
        return ('tesis', 'Enerji santrali');
      }
      if (t['power'] == 'generator') {
        return t['generator:source'] == 'solar' ? ('tesis', 'Güneş enerjisi santrali (GES)') : ('tesis', 'Rüzgar türbini (RES)');
      }
      if (t['man_made'] == 'mineshaft' || t['man_made'] == 'adit' || t['industrial'] == 'mine') {
        return ('tesis', 'Maden / taş ocağı');
      }
      if ((t['man_made'] == 'mast' || t['man_made'] == 'tower') &&
          RegExp('communication|telecom|mobile|gsm').hasMatch('${t['tower:type'] ?? ''}${t['communication:mobile_phone'] ?? ''}${t['mast:type'] ?? ''}')) {
        return ('tesis', 'Baz istasyonu / verici');
      }
      if (t['industrial'] == 'slaughterhouse') return ('tesis', 'Mezbaha / kesimhane');
      if (t['industrial'] == 'scrap_yard' || t['amenity'] == 'recycling') return ('tesis', 'Hurda / geri dönüşüm');
      if (t['amenity'] == 'waste_disposal') return ('tesis', 'Çöplük / döküm alanı');
      if (t['industrial'] == 'concrete_plant' || t['industrial'] == 'asphalt_plant') return ('tesis', 'Beton / asfalt santrali');
      if (t['military'] != null) return ('tesis', 'Askeri alan');
      if (t['landuse'] == 'landfill' || t['landuse'] == 'brownfield') return ('tesis', 'Çöplük / döküm alanı');
      if (t['man_made'] == 'wastewater_plant') return ('tesis', 'Atık su arıtma tesisi');
      if (t['landuse'] == 'animal_keeping') return ('tesis', 'Hayvan çiftliği');
      if (t['landuse'] == 'military') return ('tesis', 'Askeri alan');
      // ada göre (etiketi olmayan ya da farklı etiketlenmiş kayıtlar); köy / mahalle, dere, tepe, sınır adları yer değildir
      // lokanta / kafe / dükkân kaydı adındaki sözcük yüzünden tesis sayılmaz ("Ali Baba Çöpşiş" çöplük değildir)
      final isletme = const {'restaurant', 'fast_food', 'cafe', 'bar', 'pub', 'food_court', 'ice_cream'}.contains(am) ||
          t['cuisine'] != null || t['shop'] != null;
      if (ad.isNotEmpty && t['place'] == null && t['waterway'] == null && t['natural'] == null && t['boundary'] == null) {
        final adA = trHarfsiz(ad);
        for (var i = 0; i < _adKurallari.length; i++) {
          final (re, grup, tur) = _adKurallari[i];
          if (isletme && grup == 'tesis') continue;
          if (re.hasMatch(ad) || _adKurallariA[i].hasMatch(adA)) return (grup, tur);
        }
      }
      // adı yoksa ve etiketi de bilinen bir tür değilse: sanayi alanı / fabrika
      if (t['landuse'] == 'industrial' || t['industrial'] != null || t['man_made'] == 'works') return ('tesis', 'Fabrika');
      return null;
    }

    final adaylar = <(Map<String, dynamic>, (String, String), double, double)>[];
    final kaynakOf = <int, String>{};
    final veriSayisi = <int, int>{};
    for (final e in el) {
      if (e is! Map) continue;
      final t = e['tags'] is Map ? Map<String, dynamic>.from(e['tags']) : <String, dynamic>{};
      final g = _hizmetDuzelt(tur(t), t);
      if (g == null) continue;
      final la = (e['lat'] ?? (e['center'] is Map ? e['center']['lat'] : null)) as num?;
      final lo = (e['lon'] ?? (e['center'] is Map ? e['center']['lon'] : null)) as num?;
      if (la == null || lo == null) continue;
      kaynakOf[adaylar.length] = '${e['kaynak'] ?? 'osm'}';
      veriSayisi[adaylar.length] = (e['veriler'] as List? ?? const []).length;
      adaylar.add((t, g, la.toDouble(), lo.toDouble()));
    }
    // DOĞRULAMA: aday, BAŞKA bir kaynaktaki aynı türden kayda yakınsa (nokta yerler 300 m; santral, ocak, çöplük,
    // askerî alan, fabrika gibi geniş alanlar 1,5 km) ya da adları ortak bir özel sözcük taşıyıp 1 km içindeyse
    // doğrulanmış sayılır. Doğrulanmayan aday yazılmaz.
    const genisTur = {
      'Enerji santrali', 'Rüzgar santrali (RES)', 'Rüzgar türbini (RES)', 'Güneş enerjisi santrali (GES)',
      'Hidroelektrik santrali', 'Termik santral', 'Doğalgaz santrali', 'Jeotermal santral', 'Biyogaz / biyokütle santrali',
      'Maden / taş ocağı', 'Çöplük / döküm alanı', 'Askeri alan', 'Fabrika', 'Hurda / geri dönüşüm', 'Üniversite',
      'Hastane', 'Pazar yeri',
    };
    const genelSoz = {
      'market', 'marketi', 'eczane', 'eczanesi', 'okulu', 'ilkokulu', 'ortaokulu', 'lisesi', 'camii', 'şubesi',
      'bankası', 'hastanesi', 'devlet', 'sağlık', 'merkezi', 'aile', 'ocağı', 'petrol', 'akaryakıt', 'istasyonu',
      'müdürlüğü', 'mahallesi', 'köyü', 'türkiye', 'cumhuriyeti', 'anadolu', 'özel', 'sanayi', 'ticaret', 'limited',
    };
    Set<String> sozler(Map t) => {
          for (final w in trKucuk('${t['name:tr'] ?? t['name'] ?? ''}').split(RegExp(r'[^a-zçğıöşüâîû0-9]+')))
            if (w.length >= 4 && !genelSoz.contains(w)) w
        };
    final dogrulandi = <int>{};
    // tek Overture kaydı birden çok bağımsız veri kümesinden geliyorsa (ör. Meta + Microsoft) kendisi doğrulanmıştır
    for (var i = 0; i < adaylar.length; i++) {
      if ((veriSayisi[i] ?? 0) >= 2) dogrulandi.add(i);
    }
    // ad hangi kayıttan yazılır: harita > Google > Overture (Overture adları Türkçe harfsiz / başka kurumun adı
    // olabiliyor: Söke'de bir hastane "Adnan Menderes Egitim Arastirma Hastanesi" diye geliyordu)
    const adOnceligi = {'osm': 0, 'google': 1, 'wikidata': 2, 'overture': 3};
    final adKaydi = <int, int>{};
    for (var i = 0; i < adaylar.length; i++) {
      final (ti, gi, lai, loi) = adaylar[i];
      final si = sozler(ti);
      for (var j = 0; j < adaylar.length; j++) {
        if (i == j || kaynakOf[i] == kaynakOf[j]) continue;
        final (tj, gj, laj, loj) = adaylar[j];
        if (gi.$2 != gj.$2) continue;
        final d = _kmArasi(lai, loi, laj, loj);
        final sinir = genisTur.contains(gi.$2) ? 1.5 : 0.3;
        if (d <= sinir || (d <= 1.0 && si.intersection(sozler(tj)).isNotEmpty)) {
          dogrulandi.add(i);
          final simdiki = adKaydi[i] ?? i;
          int on(String? k) => adOnceligi[k] ?? ((k ?? '').startsWith('overture') ? 3 : 4);
          if (on(kaynakOf[j]) < on(kaynakOf[simdiki])) adKaydi[i] = j;
        }
      }
    }
    // türü yazılı santrallerin konumu: aynı sahayı saran türü yazısız "santral" kaydı ikinci kez yazılmaz
    final turluSantral = [
      for (final x in adaylar)
        if (x.$1['power'] == 'plant' && x.$2.$2 != 'Enerji santrali' && x.$2.$2 != 'Trafo merkezi') (x.$3, x.$4)
    ];
    // EN GÜVENİLİR KAYNAK (MEB): başka kaynakta bulunamayan okullar adıyla MEB okul listesinde aranır (en yakın 6)
    if (ilAd != null && ilAd.isNotEmpty) {
      final okullar = [
        for (var i = 0; i < adaylar.length; i++)
          if (!dogrulandi.contains(i) && adaylar[i].$2.$2 == 'Okul' &&
              '${adaylar[i].$1['name:tr'] ?? adaylar[i].$1['name'] ?? ''}'.trim().isNotEmpty)
            i
      ]..sort((x, y) => _kmArasi(lat, lon, adaylar[x].$3, adaylar[x].$4)
          .compareTo(_kmArasi(lat, lon, adaylar[y].$3, adaylar[y].$4)));
      final sonuc = await Future.wait([
        for (final i in okullar.take(6))
          _mebOkulVar(ilAd, '${adaylar[i].$1['name:tr'] ?? adaylar[i].$1['name']}').catchError((Object _) => false),
      ]);
      for (var k = 0; k < sonuc.length; k++) {
        if (sonuc[k]) dogrulandi.add(okullar[k]);
      }
    }
    // SAĞLIK (kullanıcı kararı, Aralık 2026): hastane, ASM / sağlık ocağı, sağlık evi, tıp merkezi, ağız ve diş
    // sağlığı TEK kaynakla da yazılır (ilçe devlet hastanesi çoğu zaman yalnızca bir kaynakta kayıtlı). Ad türüyle
    // çelişmemeli (sınıflandırma zaten bunu denetler). Eczane bu istisnaya girmez.
    const saglik = {'Hastane', 'Sağlık ocağı / ASM', 'Sağlık evi', 'Tıp merkezi / poliklinik', 'Ağız ve diş sağlığı'};
    for (var i = 0; i < adaylar.length; i++) {
      if (saglik.contains(adaylar[i].$2.$2) &&
          '${adaylar[i].$1['name:tr'] ?? adaylar[i].$1['name'] ?? ''}'.trim().isNotEmpty) {
        dogrulandi.add(i);
      }
    }
    // fabrika / sanayi adları (Çevre listesindeki adsız fabrika kaydına, aynı yerdeki işletmenin adı yazılır)
    sonFabrikalar = [
      for (final x in adaylar)
        if (x.$2.$2 == 'Fabrika' && '${x.$1['name:tr'] ?? x.$1['name'] ?? ''}'.trim().isNotEmpty)
          {'ad': '${x.$1['name:tr'] ?? x.$1['name']}'.trim(), 'lat': x.$3, 'lon': x.$4}
    ];
    // teşhis (yalnızca sınav / teşhis çalışmasında okunur): adayların kaynağı ve doğrulanıp doğrulanmadığı
    hizmetTeshis = [
      for (var i = 0; i < adaylar.length; i++)
        '${adaylar[i].$2.$2} | ${adaylar[i].$1['name:tr'] ?? adaylar[i].$1['name'] ?? ''} | ${kaynakOf[i]} | '
            '${_kmArasi(lat, lon, adaylar[i].$3, adaylar[i].$4).toStringAsFixed(1)} km | ${dogrulandi.contains(i) ? 'DOĞRULANDI' : 'tek kaynak'}'
    ];
    final enYakin = <String, Map<String, dynamic>>{};
    for (var i = 0; i < adaylar.length; i++) {
      if (!dogrulandi.contains(i)) continue;
      final (_, g, la, lo) = adaylar[i];
      final t = adaylar[adKaydi[i] ?? i].$1; // ad ve sahiplik, en güvenilir kaynaktaki eşinden
      if (g.$2 == 'Enerji santrali' && turluSantral.any((p) => _kmArasi(la, lo, p.$1, p.$2) < 2)) continue;
      final km = _kmArasi(lat, lon, la, lo);
      if (!_degereEtkiler(g.$2, km * 1000)) continue;
      final o = enYakin[g.$2];
      if (o == null || (o['km'] as double) > km) {
        enYakin[g.$2] = {
          'grup': g.$1,
          'tur': g.$2,
          'km': km,
          'lat': la,
          'lon': lo,
          'ad': '${t['name:tr'] ?? t['name'] ?? ''}',
          if (_sahiplik(t) != null) 'sahip': _sahiplik(t),
          // fabrika: ne ürettiği (haritadaki product / industrial kaydının Türkçesi)
          if (g.$2 == 'Fabrika' && _uretim(t) != null) 'uretim': _uretim(t),
        };
      }
    }
    // aynı rüzgar santralinin tek türbini ayrıca yazılmaz
    final res = enYakin['Rüzgar santrali (RES)'], tur0 = enYakin['Rüzgar türbini (RES)'];
    if (res != null && tur0 != null && '${res['ad']}'.isNotEmpty && res['ad'] == tur0['ad']) {
      enYakin.remove('Rüzgar türbini (RES)');
    }
    final liste = enYakin.values.toList()..sort((p, q) => (p['km'] as double).compareTo(q['km'] as double));
    // hizmetler yedek aramadan geldiyse eksik olabilir: işaret konur, parsel açılınca harita sunucularına yeniden sorulur
    if (yedektenHizmet) liste.add({'grup': 'eksik', 'tur': 'hizmet', 'km': 0.0});
    return liste;
  }

  /// GECE IŞIĞI (kullanıcı isteği, Aralık 2026; eski / bugün uydu fotoğrafının yerine): NASA Black Marble
  /// (VIIRS gece ışığı, ay ışığı ve bulut düzeltilmiş, boşlukları doldurulmuş) parselin çevresi, önce ve şimdi.
  /// İki görüntü aynı üründen ve aynı mevsimden (yaz başı: kar ve uzun gece parlaması yok) alınır ki
  /// karşılaştırma doğru olsun. Uygulama yorum yapmaz; yalnızca iki görüntüyü ve tarihini gösterir.
  /// Yedek: Suomi NPP uydusu → NOAA-20 → NOAA-21 (aynı ürün, ayrı uydular).
  static const _gibs = 'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best';
  static String geceKaro(String katman, String tarih) =>
      '$_gibs/$katman/default/$tarih/GoogleMapsCompatible_Level8/{z}/{y}/{x}.png';
  static Future<Map<String, dynamic>?> geceIsigi(double lat, double lon, {DateTime? bugun}) async {
    const z = 8;
    const n = 1 << z;
    final col = ((lon + 180) / 360 * n).floor();
    final rad = lat * math.pi / 180;
    final row = ((1 - math.log(math.tan(rad) + 1 / math.cos(rad)) / math.pi) / 2 * n).floor();
    Future<bool> dolu(String katman, String tarih) async {
      for (var deneme = 0; deneme < 2; deneme++) {
        try {
          final t = await http
              .get(Uri.parse(geceKaro(katman, tarih)
                  .replaceAll('{z}', '$z')
                  .replaceAll('{y}', '$row')
                  .replaceAll('{x}', '$col')))
              .timeout(const Duration(seconds: 25));
          // boş (saydam) karo birkaç yüz bayttır; gerçek gece görüntüsü onlarca KB
          if (t.statusCode == 200) return t.bodyBytes.length > 8000;
          if (t.statusCode < 500) return false;
        } catch (_) {}
      }
      return false;
    }

    const snpp = 'VIIRS_SNPP_GapFilled_BRDF_Corrected_DayNightBand_Radiance';
    const n20 = 'VIIRS_NOAA20_GapFilled_BRDF_Corrected_DayNightBand_Radiance';
    const n21 = 'VIIRS_NOAA21_GapFilled_BRDF_Corrected_DayNightBand_Radiance';
    const gunler = ['06-15', '06-22', '07-01', '07-08', '06-08'];
    Future<(String, String)?> bul(List<String> katmanlar, List<int> yillar) async {
      for (final y in yillar) {
        for (final k in katmanlar) {
          for (final g in gunler) {
            if (await dolu(k, '$y-$g')) return (k, '$y-$g');
          }
        }
      }
      return null;
    }

    final b = bugun ?? DateTime.now();
    final sonYil = b.month >= 8 ? b.year : b.year - 1;
    // önce: 2019 (kullanıcı: 2013 çok eski, 2019–2026 karşılaştırması)
    final once = await bul([snpp, n20], [2019, 2020]);
    if (once == null) return null;
    // şimdi: mümkünse öncekiyle aynı uydu (aynı parlaklık ölçeği)
    final simdi = await bul(once.$1 == snpp ? [snpp, n20, n21] : [n20, n21, snpp], [sonYil, sonYil - 1]);
    if (simdi == null) return null;
    return {
      'tur': 'gece',
      'once': geceKaro(once.$1, once.$2),
      'onceTarih': once.$2,
      'simdi': geceKaro(simdi.$1, simdi.$2),
      'simdiTarih': simdi.$2,
    };
  }


  /// Kayıtlı parselde gece ışığı (eski sürüm) varsa, yalnızca geçmiş / bugün uydu fotoğrafı sorulur (tapu harcamaz).
  static Future<Map<String, dynamic>?> gecmisUydu(double lat, double lon) => _gecmisUydu(lat, lon);

  /// Esri uydu arşivi (Wayback): parselin bugünkü fotoğrafı ve ondan yaklaşık 6 yıl önce arşive eklenmiş
  /// fotoğrafı. Yalnızca o noktada gerçekten daha eski, farklı bir fotoğraf varsa döner (yoksa hiç gösterilmez).
  /// Tarih, fotoğrafın arşive eklendiği tarihtir (çekim tarihi biraz daha eski olabilir).
  static Future<Map<String, dynamic>?> _gecmisUydu(double lat, double lon) async {
    final r = await http
        .get(Uri.parse('https://s3-us-west-2.amazonaws.com/config.maptiles.arcgis.com/waybackconfig.json'))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) return null;
    final cfg = jsonDecode(r.body);
    if (cfg is! Map) return null;
    final surumler = <(int, DateTime)>[];
    for (final e in cfg.entries) {
      final no = int.tryParse('${e.key}');
      final m = RegExp(r'(\d{4})-(\d{2})-(\d{2})').firstMatch('${(e.value is Map ? e.value['itemTitle'] : '')}');
      if (no == null || m == null) continue;
      surumler.add((no, DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!))));
    }
    if (surumler.length < 2) return null;
    surumler.sort((p, q) => p.$2.compareTo(q.$2));
    final tarihi = {for (final x in surumler) x.$1: x.$2};
    const z = 17;
    final n = 1 << z;
    final col = ((lon + 180) / 360 * n).floor();
    final rad = lat * math.pi / 180;
    final row = ((1 - math.log(math.tan(rad) + 1 / math.cos(rad)) / math.pi) / 2 * n).floor();
    // bu sürümde parselin karesi gerçekte hangi sürümün fotoğrafı
    Future<int?> kaynak(int surum) async {
      final t = await http
          .get(Uri.parse('https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/'
              'tilemap/$surum/$z/$row/$col'))
          .timeout(const Duration(seconds: 15));
      if (t.statusCode != 200) return null;
      final j = jsonDecode(t.body);
      if (j is! Map) return null;
      final sec = j['select'];
      if (sec is List && sec.isNotEmpty && sec.first is num) return (sec.first as num).toInt();
      final d = j['data'];
      if (d is List && d.isNotEmpty && d.first == 1) return surum;
      return null;
    }

    // Arşivin bazı sürümleri bazı yerlerde boş (tek renk gri) kare verir: "fotoğraf var" denen sürümün karesi
    // gerçekten indirilip bakılır (gerçek uydu fotoğrafı karesi birkaç KB'tır, boş kare ~0,5 KB). Boşsa bir önceki
    // sürüm denenir; gri kutu hiç gösterilmez.
    final doluOnbellek = <int, bool>{};
    Future<bool> dolu(int surum) async {
      final v = doluOnbellek[surum];
      if (v != null) return v;
      var sonuc = true;
      for (final (zz, r, c) in [(z, row, col)]) {
        try {
          final t = await http
              .get(Uri.parse('https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/WMTS/1.0.0/'
                  'default028mm/MapServer/tile/$surum/$zz/$r/$c'))
              .timeout(const Duration(seconds: 15));
          if (t.statusCode != 200 || t.bodyBytes.length < 1500) sonuc = false;
        } catch (_) {
          sonuc = false;
        }
        if (!sonuc) break;
      }
      return doluOnbellek[surum] = sonuc;
    }

    int? yeni;
    for (final x in surumler.reversed.take(12)) {
      final k = await kaynak(x.$1);
      if (k != null && await dolu(k)) {
        yeni = k;
        break;
      }
    }
    if (yeni == null) return null;
    final yeniT = tarihi[yeni] ?? surumler.last.$2;
    final hedef = DateTime(yeniT.year - 6, yeniT.month, yeniT.day);
    // hedef tarihten (≈6 yıl önce) geriye doğru, sonra en eskiden ileri doğru: karesi dolu, farklı bir fotoğraf
    final adaylar = [
      ...surumler.where((x) => !x.$2.isAfter(hedef)).toList().reversed,
      ...surumler.where((x) => x.$2.isAfter(hedef) && x.$2.isBefore(yeniT)),
    ];
    int? eski;
    var denenen = 0;
    final bakilan = <int>{};
    for (final x in adaylar) {
      if (denenen >= 10) break;
      final k = await kaynak(x.$1);
      if (k == null || k == yeni || !bakilan.add(k)) continue;
      denenen++;
      if (await dolu(k)) {
        eski = k;
        break;
      }
    }
    if (eski == null || eski == yeni) return null;
    final eskiT = tarihi[eski];
    if (eskiT == null || !eskiT.isBefore(yeniT)) return null;
    String yaz(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return {'eski': eski, 'eskiTarih': yaz(eskiT), 'yeni': yeni, 'yeniTarih': yaz(yeniT)};
  }

  /// İklim: son 10 tam yılın günlük verisi (Open-Meteo arşivi, ERA5 tabanlı). Hesap yalnızca ortalama:
  /// kış gecesi = Aralık–Mart günlük en düşüklerin ortalaması, yaz gündüzü = Haziran–Eylül günlük en
  /// yüksekleri ortalaması, don = yılda en düşüğü 0 °C altındaki gün sayısı ortalaması, yağış = yıllık toplam ortalaması.
  /// Köyün iklimi (Köy Özeti): son 10 yılın günlük ölçümlerinden ortalamalar.
  static Future<Map<String, dynamic>?> iklim(double lat, double lon) async {
    final son = DateTime.now().year - 1, ilk = son - 9;
    List<String> gun;
    List tmax, tmin, yag, kar, tort;
    var kaynak = 'Open-Meteo (ERA5)';
    try {
      final r = await http
          .get(Uri.parse('https://archive-api.open-meteo.com/v1/archive'
              '?latitude=${lat.toStringAsFixed(4)}&longitude=${lon.toStringAsFixed(4)}'
              '&start_date=$ilk-01-01&end_date=$son-12-31'
              '&daily=temperature_2m_max,temperature_2m_min,temperature_2m_mean,precipitation_sum,snowfall_sum&timezone=Europe%2FIstanbul'))
          .timeout(const Duration(seconds: 40));
      if (r.statusCode != 200) throw Exception('sunucu yanıtı ${r.statusCode}');
      final d = (jsonDecode(r.body) as Map)['daily'] as Map;
      gun = (d['time'] as List).cast<String>();
      tmax = d['temperature_2m_max'] as List;
      tmin = d['temperature_2m_min'] as List;
      tort = (d['temperature_2m_mean'] as List?) ?? const [];
      yag = d['precipitation_sum'] as List;
      kar = (d['snowfall_sum'] as List?) ?? const [];
    } catch (_) {
      // yedek: NASA POWER günlük verisi (sıcaklık, yağış; kar = kar olarak düşen yağış, mm su → cm kar ≈ ×1,43)
      final r = await http
          .get(Uri.parse('https://power.larc.nasa.gov/api/temporal/daily/point'
              '?parameters=T2M,T2M_MAX,T2M_MIN,PRECTOTCORR,PRECSNOLAND&community=AG'
              '&latitude=${lat.toStringAsFixed(4)}&longitude=${lon.toStringAsFixed(4)}'
              '&start=${ilk}0101&end=${son}1231&format=JSON'))
          .timeout(const Duration(seconds: 60));
      if (r.statusCode != 200) throw Exception('sunucu yanıtı ${r.statusCode}');
      final p = ((jsonDecode(r.body) as Map)['properties'] as Map)['parameter'] as Map;
      final anahtarlar = ((p['T2M_MAX'] as Map).keys.cast<String>().toList())..sort();
      num? v(String k, String g) {
        final x = (p[k] as Map?)?[g];
        return x is num && x > -900 ? x : null;
      }
      gun = [for (final g in anahtarlar) '${g.substring(0, 4)}-${g.substring(4, 6)}-${g.substring(6, 8)}'];
      tmax = [for (final g in anahtarlar) v('T2M_MAX', g)];
      tmin = [for (final g in anahtarlar) v('T2M_MIN', g)];
      tort = [for (final g in anahtarlar) v('T2M', g)];
      yag = [for (final g in anahtarlar) v('PRECTOTCORR', g)];
      kar = [for (final g in anahtarlar) (v('PRECSNOLAND', g) == null ? null : v('PRECSNOLAND', g)! * 1.43)];
      kaynak = 'NASA POWER';
    }
    var karGun = 0, sicak35 = 0;
    double kisT = 0, yazT = 0, yagT = 0;
    var kisN = 0, yazN = 0, don = 0, yagN = 0;
    // ortalama sıcaklık (kullanıcı isteği): kış = Aralık–Şubat, yaz = Haziran–Ağustos günlük ortalamaları
    double kisO = 0, yazO = 0;
    var kisON = 0, yazON = 0;
    // HİSSEDİLEN değerler (kullanıcı: "yaz ortalaması 25 °C sıcak sayılmaz, Denizli yazın 38'i görüyor"):
    // yaz GÜNDÜZÜ (Haziran–Ağustos günlük en yüksek ortalaması), kış GECESİ (Aralık–Şubat günlük en düşük
    // ortalaması), her yılın en sıcak günü / en soğuk gecesi (10 yılın ortalaması) ve 12 ayın gündüz / gece ortalaması.
    double yazMx = 0, yazMn = 0, kisMn = 0, kisMx = 0;
    var yazMxN = 0, yazMnN = 0, kisMnN = 0, kisMxN = 0;
    final ayMx = List<double>.filled(12, 0), ayMn = List<double>.filled(12, 0);
    final ayMxN = List<int>.filled(12, 0), ayMnN = List<int>.filled(12, 0);
    final yilMax = <int, double>{}, yilMin = <int, double>{};
    for (var i = 0; i < gun.length; i++) {
      final ay = int.parse(gun[i].substring(5, 7));
      final yl = int.parse(gun[i].substring(0, 4));
      final mn = tmin[i], mx = tmax[i], y = yag[i];
      if (mx is num) {
        ayMx[ay - 1] += mx;
        ayMxN[ay - 1]++;
        if (yilMax[yl] == null || mx > yilMax[yl]!) yilMax[yl] = mx.toDouble();
        if (ay >= 6 && ay <= 8) {
          yazMx += mx;
          yazMxN++;
        }
        if (ay == 12 || ay <= 2) {
          kisMx += mx;
          kisMxN++;
        }
      }
      if (mn is num) {
        ayMn[ay - 1] += mn;
        ayMnN[ay - 1]++;
        if (yilMin[yl] == null || mn < yilMin[yl]!) yilMin[yl] = mn.toDouble();
        if (ay == 12 || ay <= 2) {
          kisMn += mn;
          kisMnN++;
        }
        if (ay >= 6 && ay <= 8) {
          yazMn += mn;
          yazMnN++;
        }
      }
      final to = i < tort.length ? tort[i] : null;
      if (to is num && (ay == 12 || ay <= 2)) {
        kisO += to;
        kisON++;
      }
      if (to is num && ay >= 6 && ay <= 8) {
        yazO += to;
        yazON++;
      }
      if (mn is num && (ay == 12 || ay <= 3)) {
        kisT += mn;
        kisN++;
      }
      if (mx is num && ay >= 6 && ay <= 9) {
        yazT += mx;
        yazN++;
      }
      if (mn is num && mn < 0) don++;
      if (i < kar.length && kar[i] is num && (kar[i] as num) >= 1) karGun++;
      if (mx is num && mx >= 35) sicak35++;
      if (y is num) {
        yagT += y;
        yagN++;
      }
    }
    // eksik veri varsa (günlerin %95'inden azı) gösterilmez
    if (kisN == 0 || yazN == 0 || yagN < gun.length * 0.95) return null;
    final yil = son - ilk + 1;
    return {
      'kisGece': kisT / kisN,
      'yazGunduz': yazT / yazN,
      'donGun': don / yil,
      'karGun': karGun / yil,
      'sicak35': sicak35 / yil,
      'yagis': yagT / yil,
      if (kisON > 60) 'kisOrt': kisO / kisON,
      if (yazON > 60) 'yazOrt': yazO / yazON,
      if (yazMxN > 60) 'yazGunduzOrt': yazMx / yazMxN,
      if (yazMnN > 60) 'yazGeceOrt': yazMn / yazMnN,
      if (kisMnN > 60) 'kisGeceOrt': kisMn / kisMnN,
      if (kisMxN > 60) 'kisGunduzOrt': kisMx / kisMxN,
      if (yilMax.length >= 5) 'enSicakGun': yilMax.values.reduce((x, y) => x + y) / yilMax.length,
      if (yilMin.length >= 5) 'enSogukGece': yilMin.values.reduce((x, y) => x + y) / yilMin.length,
      if (ayMxN.every((n) => n > 20) && ayMnN.every((n) => n > 20)) ...{
        'ayGunduz': [for (var m = 0; m < 12; m++) ayMx[m] / ayMxN[m]],
        'ayGece': [for (var m = 0; m < 12; m++) ayMn[m] / ayMnN[m]],
      },
      'yillar': '$ilk–$son',
      'kaynak': kaynak,
    };
  }

  static double kmArasiDene(double a1, double o1, double a2, double o2) => _kmArasi(a1, o1, a2, o2);
  static double _kmArasi(double a1, double o1, double a2, double o2) {
    const r = 6371.0;
    final p1 = a1 * math.pi / 180, p2 = a2 * math.pi / 180;
    final dp = p2 - p1, dl = (o2 - o1) * math.pi / 180;
    final h = math.sin(dp / 2) * math.sin(dp / 2) +
        math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
    return 2 * r * math.asin(math.min(1.0, math.sqrt(h)));
  }

  /// Arazinin değerini etkileyebilecek projeler (yapımda / planlı) ve yakın büyük tesisler.
  /// Kaynak OpenStreetMap: haritaya işlenmemiş proje görünmez.
  static Future<Map<String, dynamic>> _degerProjeleri(double lat, double lon) async {
    final a = '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';
    const r = 25000.0;
    final dLat = r / 110574.0;
    final dLon = r / (111320.0 * math.cos(lat * math.pi / 180));
    final bb = '${(lat - dLat).toStringAsFixed(5)},${(lon - dLon).toStringAsFixed(5)},'
        '${(lat + dLat).toStringAsFixed(5)},${(lon + dLon).toStringAsFixed(5)}';
    final sorgu = '''
[out:json][timeout:50];
(
  way[highway=construction][construction~"^(motorway|trunk|primary|secondary|motorway_link|trunk_link)\$"](around:25000,$a);
  way[highway=proposed][proposed~"^(motorway|trunk|primary|secondary|motorway_link|trunk_link)\$"](around:25000,$a);
  way[railway~"^(construction|proposed)\$"](around:25000,$a);
);
out tags geom($bb) qt;
node[highway=motorway_junction](around:15000,$a);
out qt;
nwr[railway~"^(station|halt)\$"](around:10000,$a);
out tags center qt;
nwr[amenity~"^(university|college)\$"](around:25000,$a);
out tags center qt;
nwr[amenity=hospital](around:15000,$a);
out tags center qt;
(
  // yollar yukarıda yalnızca ana yollar olarak alınıyor; şantiye içi sokak / site yolu / otopark proje sayılmaz
  nwr[construction~"^(dam|reservoir|industrial|residential|commercial|university|hospital|retail)\$"][!highway][construction!=parking][amenity!=parking](around:25000,$a);
  nwr["proposed:landuse"](around:15000,$a);
  nwr[landuse~"^(industrial|residential|commercial|retail)\$"][proposed](around:15000,$a);
  nwr[landuse=construction](around:5000,$a);
);
out tags center qt;
''';
    final el = await _overpassGetir(sorgu, sn: 45);
    const yolAd = {
      'motorway': 'otoyol', 'trunk': 'devlet yolu', 'primary': 'ana yol', 'secondary': 'il yolu',
      'motorway_link': 'otoyol bağlantısı', 'trunk_link': 'devlet yolu bağlantısı',
    };
    const alanAd = {
      'industrial': 'sanayi alanı', 'residential': 'konut alanı', 'commercial': 'ticaret alanı',
      'retail': 'ticaret alanı', 'dam': 'baraj', 'reservoir': 'gölet / baraj gölü',
      'university': 'üniversite', 'hospital': 'hastane',
    };
    final projeler = <String, Map<String, dynamic>>{};
    final tesisler = <String, Map<String, dynamic>>{};
    void ekle(Map<String, Map<String, dynamic>> hedef, String tur, String ad, String durum,
        String etki, double km) {
      final anahtar = '$tur|$ad';
      final o = hedef[anahtar];
      if (o == null || (o['km'] as double) > km) {
        hedef[anahtar] = {'tur': tur, 'ad': ad, 'durum': durum, 'etki': etki, 'km': km};
      }
    }

    for (final ham in el) {
      if (ham is! Map) continue;
      final t = ham['tags'] is Map ? Map<String, dynamic>.from(ham['tags']) : <String, dynamic>{};
      // en yakın nokta
      double? km;
      final g = ham['geometry'];
      if (g is List) {
        for (final p in g) {
          if (p is Map && p['lat'] != null) {
            final d = _kmArasi(lat, lon, (p['lat'] as num).toDouble(), (p['lon'] as num).toDouble());
            if (km == null || d < km) km = d;
          }
        }
      }
      final c = ham['center'];
      if (km == null && c is Map && c['lat'] != null) {
        km = _kmArasi(lat, lon, (c['lat'] as num).toDouble(), (c['lon'] as num).toDouble());
      }
      if (km == null && ham['lat'] != null) {
        km = _kmArasi(lat, lon, (ham['lat'] as num).toDouble(), (ham['lon'] as num).toDouble());
      }
      if (km == null) continue;
      final ad = (t['name:tr'] ?? t['name'] ?? t['ref'] ?? '').toString();
      final hw = t['highway'], rw = t['railway'];
      if (hw == 'construction') {
        ekle(projeler, 'Yapımı süren ${yolAd[t['construction']] ?? 'yol'}', ad, 'Yapımda',
            '', km);
      } else if (hw == 'proposed') {
        ekle(projeler, 'Planlanan ${yolAd[t['proposed']] ?? 'yol'}', ad, 'Planlı',
            '', km);
      } else if (rw == 'construction' || rw == 'proposed') {
        ekle(projeler, rw == 'construction' ? 'Yapımı süren demiryolu' : 'Planlanan demiryolu', ad,
            rw == 'construction' ? 'Yapımda' : 'Planlı',
            '', km);
      } else if (hw == 'motorway_junction') {
        ekle(tesisler, 'Otoyol giriş-çıkışı', ad, 'Mevcut',
            '', km);
      } else if (rw == 'station' || rw == 'halt') {
        ekle(tesisler, 'Tren istasyonu', ad, 'Mevcut', '', km);
      } else if (t['amenity'] == 'university') {
        ekle(tesisler, 'Üniversite', ad, 'Mevcut', '', km);
      } else if (t['amenity'] == 'college') {
        // haritada "college" özel kolejler (lise) için de kullanılabiliyor: yalnızca üniversiteye bağlı olanlar
        final kim = trKucuk('$ad ${t['operator'] ?? ''}');
        if (RegExp('üniversite|universite|yüksekokul|yuksekokul|fakülte|fakulte|yerleşke|kampüs|banü').hasMatch(kim)) {
          ekle(tesisler, 'Üniversite yerleşkesi', ad, 'Mevcut', '', km);
        }
      } else if (t['amenity'] == 'hospital') {
        ekle(tesisler, 'Hastane', ad, 'Mevcut', '', km);
      } else if (t['construction'] != null) {
        final n = alanAd[t['construction']] ?? 'proje';
        ekle(projeler, 'Yapımı süren $n', ad, 'Yapımda',
            n.contains('sanayi')
                ? ''
                : '',
            km);
      } else if (t['proposed:landuse'] != null || t['proposed'] != null) {
        final n = alanAd[t['proposed:landuse'] ?? t['landuse']] ?? 'alan';
        ekle(projeler, 'Planlanan $n', ad, 'Planlı', '', km);
      } else if (t['landuse'] == 'construction') {
        ekle(projeler, 'İnşaat alanı', ad, 'Yapımda', '', km);
      }
    }
    List<Map<String, dynamic>> sirala(Map<String, Map<String, dynamic>> m, int n) {
      final l = m.values.toList()..sort((x, y) => (x['km'] as double).compareTo(y['km'] as double));
      // aynı türden en fazla 2
      final son = <Map<String, dynamic>>[];
      for (final x in l) {
        if (son.where((s) => s['tur'] == x['tur']).length >= 2) continue;
        son.add(x);
        if (son.length >= n) break;
      }
      return son;
    }

    return {'projeler': sirala(projeler, 10), 'tesisler': sirala(tesisler, 10)};
  }

  static List<XY> _geom(Map e, Yerel y) {
    final g = e['geometry'];
    if (g is! List) return [];
    return g
        .whereType<Map>()
        .where((p) => p['lat'] != null && p['lon'] != null)
        .map((p) => y.xy((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble()))
        .toList();
  }

  static XY? _nokta(Map e, Yerel y) {
    if (e['lat'] != null && e['lon'] != null) {
      return y.xy((e['lat'] as num).toDouble(), (e['lon'] as num).toDouble());
    }
    final c = e['center'];
    if (c is Map && c['lat'] != null) {
      return y.xy((c['lat'] as num).toDouble(), (c['lon'] as num).toDouble());
    }
    return null;
  }

  /// Kullanıcının kararı: yalnızca parselin değerini etkileyebilecek yerler, etkileyebileceği mesafe içinde gösterilir.
  /// Değeri etkilemeyen türler (cezaevi, kamp alanı, ilçe sağlık müdürlüğü, sera, depo, silo, kooperatif,
  /// süt toplama, soğuk hava deposu) hiç listelenmez. Bu bir yorum değil, arama alanının sınırıdır:
  /// bulunan yer kaynağından geldiği gibi yazılır.
  static const _etkisizTurler = {
    'Cezaevi', 'Kamp alanı', 'Sera', 'Depo / antrepo', 'Silo', 'Kooperatif', 'Süt toplama merkezi',
    'Soğuk hava deposu',
  };
  static const _etkiMesafesiM = {
    'Mezarlık': 1000,
    'Hayvan çiftliği': 1000,
    'Hayvancılık yapısı (ahır, ağıl)': 1000,
    'Çiftlik': 1000,
    'Atık su arıtma tesisi': 2000,
    'Beton / asfalt santrali': 2000,
    'Fabrika': 2000,
    'Mezbaha / kesimhane': 2000,
    'Hurda / geri dönüşüm': 1000,
    'Akaryakıt / LPG depolama': 1000,
    'Baz istasyonu / verici': 500,
    'Trafo merkezi': 3000,
    'Güneş enerjisi santrali (GES)': 3000,
    'Biyogaz / biyokütle santrali': 3000,
    'Maden / taş ocağı': 3000,
    'Askeri alan': 3000,
    'Rüzgar santrali (RES)': 5000,
    'Rüzgar türbini (RES)': 5000,
    'Doğalgaz santrali': 5000,
    'Hidroelektrik santrali': 5000,
    'Jeotermal santral': 5000,
    'Enerji santrali': 5000,
    'Çöplük / döküm alanı': 5000,
    'Termik santral': 15000,
  };
  static bool _degereEtkiler(String tur, double m) {
    if (_etkisizTurler.contains(tur)) return false;
    final sinir = _etkiMesafesiM[tur];
    return sinir == null || m <= sinir;
  }

  static List<dynamic>? kategoriDene(Map<String, dynamic> t) => _kategori(t);
  static List<dynamic>? _kategori(Map<String, dynamic> t) {
    final landuse = t['landuse'], manMade = t['man_made'], power = t['power'];
    final b = t['building'];
    if (landuse == 'landfill') return ['Çöplük / döküm alanı', -1];
    if (landuse == 'quarry') return ['Maden / taş ocağı', -1];
    if (manMade == 'wastewater_plant') return ['Atık su arıtma tesisi', -1];
    if (landuse == 'military') return ['Askeri alan', -1];
    if (t['historic'] == 'archaeological_site') return ['Arkeolojik alan / ören yeri', -1];
    if (landuse == 'cemetery') return ['Mezarlık', 0];
    if ({'cowshed', 'barn', 'stable', 'sty', 'farm_auxiliary'}.contains(b)) {
      return ['Hayvancılık yapısı (ahır, ağıl)', 0];
    }
    if (landuse == 'farmyard') return ['Çiftlik', 0];
    if (landuse == 'greenhouse_horticulture' || b == 'greenhouse') return ['Sera', 0];
    if (landuse == 'industrial' || t['industrial'] != null || manMade == 'works' ||
        b == 'industrial') {
      return ['Fabrika / sanayi', 0];
    }
    if (b == 'warehouse') return ['Depo / antrepo', 0];
    if (manMade == 'silo') return ['Silo', 0];
    if (power == 'plant') {
      final k = (t['plant:source'] ?? '').toString();
      if (k == 'solar') return ['Güneş enerjisi santrali (GES)', 0];
      if (k == 'wind') return ['Rüzgar santrali (RES)', 0];
      if (k == 'hydro') return ['Hidroelektrik santrali', 0];
      return ['Enerji santrali', 0];
    }
    if (power == 'substation') return ['Trafo merkezi', 1];
    // adsız su (maden çukuru, birikinti) çevre satırı olmaz (9. madde; Örtülüce: taş ocağının çukuru "Göl" yazılıyordu)
    if (t['natural'] == 'water' || landuse == 'reservoir') {
      return '${t['name:tr'] ?? t['name'] ?? ''}'.trim().isEmpty ? null : ['Göl / gölet / baraj', 0];
    }
    if (t['amenity'] == 'fuel') return ['Akaryakıt istasyonu', 0];
    return null;
  }
  // ------------------------------------------------ OSRM
  static Future<void> _rota(double lat, double lon, List<Map<String, dynamic>> yerler) async {
    final koordinat = [
      '${lon.toStringAsFixed(6)},${lat.toStringAsFixed(6)}',
      ...yerler.map((m) =>
          '${(m['lon'] as double).toStringAsFixed(6)},${(m['lat'] as double).toStringAsFixed(6)}'),
    ].join(';');
    // yol süresi: iki ayrı yol tarifi sunucusu (biri yanıt vermezse diğeri)
    Map? j;
    Object? hata;
    for (final adres in const [
      'https://router.project-osrm.org/table/v1/driving/',
      'https://routing.openstreetmap.de/routed-car/table/v1/driving/',
    ]) {
      try {
        final r = await http.get(Uri.parse('$adres$koordinat?sources=0&annotations=duration,distance'),
            headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'}).timeout(const Duration(seconds: 20));
        if (r.statusCode != 200) throw Exception('sunucu yanıtı ${r.statusCode}');
        final x = jsonDecode(r.body);
        if (x is Map && x['durations'] is List) {
          j = x;
          break;
        }
      } catch (e) {
        hata = e;
      }
    }
    // üçüncü sunucu: Valhalla (farklı yazılım, aynı yol verisi); cevabı OSRM biçimine çevrilir
    if (j == null) {
      try {
        final govde = jsonEncode({
          'sources': [
            {'lat': lat, 'lon': lon}
          ],
          'targets': [
            {'lat': lat, 'lon': lon},
            for (final m in yerler) {'lat': m['lat'], 'lon': m['lon']}
          ],
          'costing': 'auto',
        });
        final r = await http.get(
            Uri.parse('https://valhalla1.openstreetmap.de/sources_to_targets?json=${Uri.encodeQueryComponent(govde)}'),
            headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'}).timeout(const Duration(seconds: 30));
        if (r.statusCode != 200) throw Exception('Valhalla yanıtı ${r.statusCode}');
        final satir = ((jsonDecode(r.body) as Map)['sources_to_targets'] as List).first as List;
        j = {
          'durations': [
            [for (final x in satir) (x as Map)['time']]
          ],
          'distances': [
            [for (final x in satir) ((x as Map)['distance'] as num?) == null ? null : (x['distance'] as num) * 1000]
          ],
        };
      } catch (e) {
        hata = e;
      }
    }
    if (j == null) throw Exception(hata ?? 'yol süresi alınamadı');
    final sure = (j['durations'] as List).first as List;
    final mesafe = (j['distances'] as List).first as List;
    final hedefler = j['destinations'] as List? ?? const [];
    for (var i = 0; i < yerler.length; i++) {
      // yer araç yolundan 1 km'den uzaksa (ada, yolsuz alan) yol tarifi başka bir noktaya gider: süre yazılmaz
      final kopuk = i + 1 < hedefler.length && ((hedefler[i + 1] as Map?)?['distance'] as num? ?? 0) > 1000;
      if (kopuk) continue;
      final su = sure[i + 1], me = mesafe[i + 1];
      if (su is num) yerler[i]['dk'] = su / 60.0;
      if (me is num) yerler[i]['yolM'] = me.toDouble();
    }
    // Feribotlu yol: yol tarifi denizi feribotla geçiyorsa (ada, karşı kıyı) süreye iskele bekleme / sefer süresi
    // girer ("98 km, 7 saat 22 dk" gibi). Yol kuş uçuşunun 1,8 katından uzun ve 15 km'den uzun yerlerde rota
    // adım adım sorulur; adımlardan biri feribotsa araçla süre yazılmaz, "feribotla ulaşılır" yazılır.
    final supheli = [
      for (final m in yerler)
        if ((m['yolM'] as double? ?? 0) > 15000 && (m['yolM'] as double) > 1.8 * ((m['kusM'] as num?) ?? 1e12)) m
    ];
    await Future.wait([
      for (final m in supheli.take(6))
        () async {
          for (final adres in const [
            'https://router.project-osrm.org/route/v1/driving/',
            'https://routing.openstreetmap.de/routed-car/route/v1/driving/',
          ]) {
            try {
              final r = await http.get(
                  Uri.parse('$adres${lon.toStringAsFixed(6)},${lat.toStringAsFixed(6)};'
                      '${(m['lon'] as double).toStringAsFixed(6)},${(m['lat'] as double).toStringAsFixed(6)}'
                      '?overview=false&steps=true'),
                  headers: {'User-Agent': 'TarlaAnaliz/1.0 (kisisel kullanim)'}).timeout(const Duration(seconds: 20));
              if (r.statusCode != 200) continue;
              final x = jsonDecode(r.body);
              final rt = (x is Map ? x['routes'] as List? : null)?.firstOrNull as Map?;
              if (rt == null) continue;
              final feribot = ((rt['legs'] as List?) ?? const []).any((l) =>
                  (((l as Map)['steps'] as List?) ?? const []).any((st) => (st as Map)['mode'] == 'ferry'));
              if (feribot) {
                m.remove('dk');
                m.remove('yolM');
                m['feribot'] = true;
              }
              return;
            } catch (_) {}
          }
        }(),
    ]);
  }

  // ------------------------------------------------ eğim
  static Future<List<double?>> _opentopo(String veri, List<LatLng> ll) async {
    final loc = ll
        .map((p) => '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}')
        .join('|');
    final r = await http
        .get(Uri.parse('https://api.opentopodata.org/v1/$veri?locations=$loc'))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) throw Exception('OpenTopoData yanıtı ${r.statusCode}');
    final j = jsonDecode(r.body);
    return (j['results'] as List)
        .map((e) => (e['elevation'] as num?)?.toDouble())
        .toList();
  }

  /// Dışarıdan (3B görünüm) kullanım için yükseklik sorgusu.
  static Future<(List<double?>, String)> yukseklikler(List<LatLng> ll, String? googleAnahtar) =>
      _yukseklikler(ll, googleAnahtar);

  /// Yükseklikleri parça parça ister (Google 200'lük, OpenTopoData 100'lük paket).
  static Future<(List<double?>, String)> _yukseklikler(List<LatLng> ll, String? googleAnahtar) async {
    final google = googleAnahtar != null && googleAnahtar.trim().isNotEmpty;
    if (google) {
      try {
        return await _yukseklikGoogle(ll, googleAnahtar);
      } catch (_) {}
    }
    try {
      return await _yukseklikAcik(ll);
    } catch (_) {}
    try {
      final z = await _yukseklikOpenMeteo(ll);
      if (z.where((e) => e == null).length <= z.length ~/ 10) return (z, 'Copernicus 90 m (Open-Meteo)');
    } catch (_) {}
    return (await yukseklikOpenElevation(ll), 'SRTM (Open-Elevation)');
  }

  /// Dördüncü yükseklik kaynağı: Open-Elevation (anahtarsız), 100'lük paketler.
  static Future<List<double?>> yukseklikOpenElevation(List<LatLng> ll) async {
    final z = <double?>[];
    for (var i = 0; i < ll.length; i += 100) {
      final p = ll.sublist(i, math.min(i + 100, ll.length));
      final r = await http
          .get(Uri.parse('https://api.open-elevation.com/api/v1/lookup?locations='
              '${p.map((e) => '${e.latitude.toStringAsFixed(6)},${e.longitude.toStringAsFixed(6)}').join('|')}'))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw Exception('Open-Elevation yanıtı ${r.statusCode}');
      z.addAll(((jsonDecode(r.body) as Map)['results'] as List).map((e) => ((e as Map)['elevation'] as num?)?.toDouble()));
    }
    return z;
  }

  /// Open-Meteo yükseklik servisi (yedek): 100'lük paketler.
  static Future<List<double?>> _yukseklikOpenMeteo(List<LatLng> ll) async {
    final z = <double?>[];
    for (var i = 0; i < ll.length; i += 100) {
      final p = ll.sublist(i, math.min(i + 100, ll.length));
      final r = await http
          .get(Uri.parse('https://api.open-meteo.com/v1/elevation'
              '?latitude=${p.map((e) => e.latitude.toStringAsFixed(6)).join(',')}'
              '&longitude=${p.map((e) => e.longitude.toStringAsFixed(6)).join(',')}'))
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw Exception('Open-Meteo yükseklik yanıtı ${r.statusCode}');
      z.addAll(((jsonDecode(r.body) as Map)['elevation'] as List).map((e) => (e as num?)?.toDouble()));
    }
    return z;
  }

  static Future<(List<double?>, String)> _yukseklikGoogle(List<LatLng> ll, String? googleAnahtar) async {
    {
      final z = <double?>[];
      for (var i = 0; i < ll.length; i += 200) {
        final parca = ll.sublist(i, math.min(i + 200, ll.length));
        final loc = parca
            .map((p) => '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}')
            .join('|');
        final r = await http
            .get(Uri.parse(
                'https://maps.googleapis.com/maps/api/elevation/json?locations=$loc&key=${googleAnahtar!.trim()}'))
            .timeout(const Duration(seconds: 20));
        final j = jsonDecode(r.body);
        if (j['status'] != 'OK') {
          throw Exception('Google: ${j['status']} ${j['error_message'] ?? ''}');
        }
        z.addAll((j['results'] as List).map((e) => (e['elevation'] as num?)?.toDouble()));
      }
      return (z, 'Google Elevation');
    }
  }

  static Future<(List<double?>, String)> _yukseklikAcik(List<LatLng> ll) async {
    Future<List<double?>> hepsi(String veri) async {
      final z = <double?>[];
      for (var i = 0; i < ll.length; i += 100) {
        if (i > 0) await Future.delayed(const Duration(milliseconds: 1100));
        z.addAll(await _opentopo(veri, ll.sublist(i, math.min(i + 100, ll.length))));
      }
      return z;
    }

    var z = await hepsi('eudem25m');
    if (z.where((e) => e == null).length > z.length ~/ 10) {
      await Future.delayed(const Duration(milliseconds: 1100));
      return (await hepsi('srtm30m'), 'SRTM 30 m (OpenTopoData)');
    }
    return (z, 'EU-DEM 25 m (OpenTopoData)');
  }

  /// Eğim: parselin üstüne düzenli bir ızgara atılır, her noktada komşularıyla
  /// yerel eğim hesaplanır (ortalama, en dik bölüm, dağılım). Ayrıca tüm parsele
  /// oturtulan düzlemden genel eğim ve baktığı yön çıkarılır.
  static Future<Map<String, dynamic>> _egim(
      Yerel y, List<List<XY>> parsel, String? googleAnahtar) async {
    final tum = parsel.expand((p) => p).toList();
    double minX = double.infinity, maxX = -double.infinity;
    double minY = double.infinity, maxY = -double.infinity;
    for (final p in tum) {
      minX = math.min(minX, p.x);
      maxX = math.max(maxX, p.x);
      minY = math.min(minY, p.y);
      maxY = math.max(maxY, p.y);
    }
    final darlik = math.min(maxX - minX, maxY - minY);
    final google = googleAnahtar != null && googleAnahtar.trim().isNotEmpty;
    final cozunurluk = google ? 30.0 : 25.0;

    // ızgara aralığı: veri çözünürlüğü kadar, dar parselde daha sık (en az 8 m)
    var s = math.max(8.0, math.min(cozunurluk, darlik / 3));
    final sinir = google ? 400 : 300;
    int nx() => ((maxX - minX) / s).ceil() + 3;
    int ny() => ((maxY - minY) / s).ceil() + 3;
    while (nx() * ny() > sinir) {
      s *= 1.15;
    }
    final gx = nx(), gy = ny();
    final x0 = minX - s, y0 = minY - s;
    final izgara = <XY>[
      for (var j = 0; j < gy; j++)
        for (var i = 0; i < gx; i++) XY(x0 + i * s, y0 + j * s)
    ];
    final (zHam, kaynak) = await _yukseklikler(izgara.map(y.geri).toList(), googleAnahtar);
    double? z(int i, int j) {
      if (i < 0 || j < 0 || i >= gx || j >= gy) return null;
      final k = j * gx + i;
      return k < zHam.length ? zHam[k] : null;
    }

    // parsele ait noktalar: içinde ya da kenara yarım aralıktan yakın
    final yerel = <double>[];
    final pts = <XY>[];
    final zz = <double>[];
    var dikMax = -1.0;
    XY? dikNokta;
    for (var j = 0; j < gy; j++) {
      for (var i = 0; i < gx; i++) {
        final p = izgara[j * gx + i];
        final v = z(i, j);
        if (v == null || noktaParsel(p, parsel) > s / 2) continue;
        pts.add(p);
        zz.add(v);
        final dx1 = z(i + 1, j), dx0 = z(i - 1, j), dy1 = z(i, j + 1), dy0 = z(i, j - 1);
        if (dx1 == null || dx0 == null || dy1 == null || dy0 == null) continue;
        final gxz = (dx1 - dx0) / (2 * s), gyz = (dy1 - dy0) / (2 * s);
        final e = math.sqrt(gxz * gxz + gyz * gyz) * 100;
        yerel.add(e);
        if (e > dikMax) {
          dikMax = e;
          dikNokta = p;
        }
      }
    }
    if (zz.length < 3) throw Exception('yükseklik verisi gelmedi');

    // genel düzlem (yön için)
    double sxx = 0, sxy = 0, syy = 0, sx = 0, sy = 0, sz = 0, sxz = 0, syz = 0;
    final n = zz.length.toDouble();
    for (var i = 0; i < zz.length; i++) {
      final p = pts[i];
      sxx += p.x * p.x;
      sxy += p.x * p.y;
      syy += p.y * p.y;
      sx += p.x;
      sy += p.y;
      sz += zz[i];
      sxz += p.x * zz[i];
      syz += p.y * zz[i];
    }
    double det3(List<double> m) =>
        m[0] * (m[4] * m[8] - m[5] * m[7]) -
        m[1] * (m[3] * m[8] - m[5] * m[6]) +
        m[2] * (m[3] * m[7] - m[4] * m[6]);
    final d = det3([sxx, sxy, sx, sxy, syy, sy, sx, sy, n]);
    double a = 0, b = 0;
    if (d.abs() > 1e-9) {
      a = det3([sxz, sxy, sx, syz, syy, sy, sz, sy, n]) / d;
      b = det3([sxx, sxz, sx, sxy, syz, sy, sx, sz, n]) / d;
    }
    final genel = math.sqrt(a * a + b * b) * 100;
    final azimut = (math.atan2(-a, -b) * 180 / math.pi + 360) % 360;
    const yonler = [
      'kuzey', 'kuzeydoğu', 'doğu', 'güneydoğu',
      'güney', 'güneybatı', 'batı', 'kuzeybatı'
    ];
    final yon = yonler[((azimut + 22.5) % 360 ~/ 45)];

    // yerel eğim istatistiği
    double? ortalama, enDik;
    final dagilim = <String, double>{};
    if (yerel.isNotEmpty) {
      ortalama = yerel.reduce((x, y) => x + y) / yerel.length;
      final sirali = [...yerel]..sort();
      enDik = sirali[((sirali.length - 1) * 0.9).round()];
      int say(bool Function(double) f) => yerel.where(f).length;
      final top = yerel.length.toDouble();
      dagilim['duz'] = say((e) => e < 6) * 100 / top;
      dagilim['orta'] = say((e) => e >= 6 && e < 12) * 100 / top;
      dagilim['dik'] = say((e) => e >= 12 && e < 20) * 100 / top;
      dagilim['cokDik'] = say((e) => e >= 20) * 100 / top;
    }
    final yuzde = ortalama ?? genel;

    var iMin = 0, iMax = 0;
    for (var i = 1; i < zz.length; i++) {
      if (zz[i] < zz[iMin]) iMin = i;
      if (zz[i] > zz[iMax]) iMax = i;
    }
    final enAlcak = y.geri(pts[iMin]), enYuksek = y.geri(pts[iMax]);
    final tahmini = darlik < cozunurluk * 2;
    String guven;
    if (tahmini) {
      guven = 'Tahmini: parsel dar (${darlik.round()} metre), eğim çevresiyle birlikte ölçüldü. Genel fikir verir; yerinde kontrol et.';
    } else if (darlik < cozunurluk * 5) {
      guven = 'Orta: genel eğimi verir, küçük çukur ve tümsekleri göstermez.';
    } else {
      guven = 'İyi: parsel bu veri için yeterince büyük.';
    }
    return {
      'yuzde': yuzde,
      'genelYuzde': genel,
      if (enDik != null) 'enDik': enDik,
      if (dikNokta != null) 'enDikNokta': {
        'lat': y.geri(dikNokta).latitude,
        'lon': y.geri(dikNokta).longitude,
      },
      if (dagilim.isNotEmpty) 'dagilim': dagilim,
      'baki': genel < 2 ? 'düz' : yon,
      'fark': zz[iMax] - zz[iMin],
      'rakim': sz / n,
      'enYuksek': {'z': zz[iMax], 'lat': enYuksek.latitude, 'lon': enYuksek.longitude},
      'enAlcak': {'z': zz[iMin], 'lat': enAlcak.latitude, 'lon': enAlcak.longitude},
      'nokta': zz.length,
      'aralik': s,
      'kaynak': kaynak,
      'guven': guven,
      'tahmini': tahmini,
      // eski kayıtlarla uyum: artık dar parselde de tahmini değer veriliyor
      'yeterli': true,
      'cozunurluk': cozunurluk,
    };
  }

  // ------------------------------------------------ uyarılar
  static void _uyarilar(Map<String, dynamic> s) {
    final u = <String>[];
    final e = s['erisim'] as Map? ?? const {};
    switch (e['durum']) {
      case 'fiili':
        u.add('Parselin yanındaki yol Tapu Kadastro\'ya göre başka bir parselin içinden geçiyor (fiili yol). Kadastro yoluna cephesi bulunamadı.');
        break;
      case 'yok':
        u.add('Tapu Kadastro\'ya göre parselin kenarlarının dışı başka parsellere ait: kadastro yoluna cephesi görünmüyor. Uydudan ve tapudan kontrol et.');
        break;
    }
    for (final x in (s['sit'] as List? ?? const [])) {
      final ad = (x['ad'] ?? '').toString();
      u.insert(0,
          'SİT / KORUMA ALANI: parsel haritada "${ad.isEmpty ? x['tur'] : '$ad (${x['tur']})'}" sınırı içinde görünüyor. e-Plan\'dan ve tapu beyanlarından doğrula.');
    }
    final hat = s['hat'];
    if (hat is num && hat < 50) {
      u.add(hat == 0
          ? 'Parselin üzerinden elektrik hattı geçiyor.'
          : 'Elektrik hattı parsele ${hat.round()} metre mesafede.');
    }
    final orman = s['orman'];
    if (orman is num && orman < 50) {
      u.add(orman == 0
          ? 'Haritada parsel orman alanıyla çakışıyor.'
          : 'Orman alanı parsele ${orman.round()} metre.');
    }
    final dere = s['dere'] as Map?;
    if (dere != null && (dere['m'] as num) < 100) {
      u.add('Dere/kanal parsele ${(dere['m'] as num).round()} metre.');
    }
    for (final c in (s['cevre'] as List? ?? const [])) {
      final m = (c['m'] as num).toDouble();
      final tur = c['tur'] as String;
      if ((tur.startsWith('Çöplük') || tur.startsWith('Maden') || tur.startsWith('Atık')) &&
          m < 2000) {
        u.add('$tur: ${m.round()} metre.');
      }
    }
    final egim = s['egim'] as Map?;
    if (egim != null && (egim['yuzde'] as num) > 15) {
      u.add('Eğim yüksek: yaklaşık %${(egim['yuzde'] as num).round()}.');
    }
    s['uyarilar'] = u;
  }
}


// ---------------------------------------------------------------- çevre düzeni planı (ÇŞB, ULASAV açık veri WMS)
const _cdpIller = {
  'csb_cdp_asd': ['adıyaman', 'şanlıurfa', 'diyarbakır'],
  'csb_cdp_amasya': ['amasya'],
  'csb_cdp_abi': ['antalya', 'burdur', 'ısparta'],
  'csb_cdp_akia': ['ardahan', 'kars', 'ığdır', 'ağrı'],
  'csb_cdp_amd': ['aydın', 'muğla', 'denizli'],
  'csb_cdp_cb': ['balıkesir', 'çanakkale'],
  'csb_cdp_bilecik': ['bilecik'],
  'csb_cdp_bolu': ['bolu'],
  'csb_cdp_eeb': ['erzurum', 'erzincan', 'bayburt'],
  'csb_cdp_im': ['izmir', 'manisa'],
  'csb_cdp_kirikkale': ['kırıkkale'],
  'csb_cdp_knna': ['kırşehir', 'niğde', 'nevşehir', 'aksaray'],
  'csb_cdp_kilis': ['kilis'],
  'csb_cdp_kk': ['konya', 'karaman'],
  'csb_cdp_mebt': ['malatya', 'elazığ', 'bingöl', 'tunceli'],
  'csb_cdp_mbssh': ['mardin', 'batman', 'siirt', 'şırnak', 'hakkari'],
  'csb_cdp_ma': ['mersin', 'adana'],
  'csb_cdp_mbv': ['muş', 'bitlis', 'van'],
  'csb_cdp_otrgga': ['ordu', 'trabzon', 'rize', 'gümüşhane', 'giresun', 'artvin'],
  'csb_cdp_osmaniye': ['osmaniye'],
  'csb_cdp_sct': ['samsun', 'çorum', 'tokat'],
  'csb_cdp_skc': ['sinop', 'kastamonu', 'çankırı'],
  'csb_cdp_ergene': ['tekirdağ', 'kırklareli', 'edirne'],
  'csb_cdp_usak': ['uşak'],
  'csb_cdp_yalova': ['yalova'],
  'csb_cdp_ysk': ['yozgat', 'sivas', 'kayseri'],
  'csb_cdp_zbk': ['zonguldak', 'bartın', 'karabük'],
};

const _cdpAdlari = {
  'csb_cdp_asd': 'Adıyaman-Şanlıurfa-Diyarbakır', 'csb_cdp_amasya': 'Amasya',
  'csb_cdp_abi': 'Antalya-Burdur-Isparta', 'csb_cdp_akia': 'Ardahan-Kars-Iğdır-Ağrı',
  'csb_cdp_amd': 'Aydın-Muğla-Denizli', 'csb_cdp_cb': 'Balıkesir-Çanakkale',
  'csb_cdp_bilecik': 'Bilecik', 'csb_cdp_bolu': 'Bolu', 'csb_cdp_eeb': 'Erzurum-Erzincan-Bayburt',
  'csb_cdp_im': 'İzmir-Manisa', 'csb_cdp_kirikkale': 'Kırıkkale',
  'csb_cdp_knna': 'Kırşehir-Niğde-Nevşehir-Aksaray', 'csb_cdp_kilis': 'Kilis',
  'csb_cdp_kk': 'Konya-Karaman', 'csb_cdp_mebt': 'Malatya-Elazığ-Bingöl-Tunceli',
  'csb_cdp_mbssh': 'Mardin-Batman-Siirt-Şırnak-Hakkari', 'csb_cdp_ma': 'Mersin-Adana',
  'csb_cdp_mbv': 'Muş-Bitlis-Van', 'csb_cdp_otrgga': 'Doğu Karadeniz',
  'csb_cdp_osmaniye': 'Osmaniye', 'csb_cdp_sct': 'Samsun-Çorum-Tokat',
  'csb_cdp_skc': 'Sinop-Kastamonu-Çankırı', 'csb_cdp_ergene': 'Tekirdağ-Kırklareli-Edirne (Ergene)',
  'csb_cdp_usak': 'Uşak', 'csb_cdp_yalova': 'Yalova', 'csb_cdp_ysk': 'Yozgat-Sivas-Kayseri',
  'csb_cdp_zbk': 'Zonguldak-Bartın-Karabük',
};

String? cdpServisi(String ilAd) {
  final il = trKucuk(ilAd).trim();
  for (final e in _cdpIller.entries) {
    if (e.value.contains(il)) return e.key;
  }
  return null;
}

String cdpAdresi(String servis) => 'https://tucbs-public-api.csb.gov.tr/${servis}_wms';

final _cdpKatmanOnbellek = <String, List<String>>{};

/// GetCapabilities'ten katman adlarını çıkarır (yaprak katmanlar).
Future<List<String>> cdpKatmanlari(String servis) async {
  final hazir = _cdpKatmanOnbellek[servis];
  if (hazir != null) return hazir;
  final r = await http
      .get(Uri.parse('${cdpAdresi(servis)}?service=WMS&request=GetCapabilities'))
      .timeout(const Duration(seconds: 15));
  if (r.statusCode != 200) throw 'GetCapabilities HTTP ${r.statusCode}';
  final xml = utf8.decode(r.bodyBytes, allowMalformed: true);
  final adlar = <String>[];
  final sorgulanir = <String>[];
  // her <Layer ...> bloğunun hemen ardından gelen <Name>
  final re = RegExp(r'<Layer([^>]*)>\s*(?:<[^N][^>]*>[^<]*</[^>]+>\s*)*<Name>([^<]+)</Name>', multiLine: true);
  for (final m in re.allMatches(xml)) {
    final ad = m.group(2)!.trim();
    if (ad.isEmpty || adlar.contains(ad)) continue;
    adlar.add(ad);
    if ((m.group(1) ?? '').contains('queryable="1"')) sorgulanir.add(ad);
  }
  if (adlar.isEmpty) {
    for (final m in RegExp(r'<Name>([^<]+)</Name>').allMatches(xml)) {
      final ad = m.group(1)!.trim();
      if (ad != 'WMS' && !adlar.contains(ad)) adlar.add(ad);
    }
  }
  final son = sorgulanir.isNotEmpty ? sorgulanir : adlar;
  _cdpKatmanOnbellek[servis] = son;
  return son;
}

/// Parselin merkezinde çevre düzeni planının ne dediğini sorar.
Future<Map<String, dynamic>> cevreDuzeni(String ilAd, double lat, double lon) async {
  final servis = cdpServisi(ilAd);
  if (servis == null) {
    return {'yok': true, 'not': '$ilAd için Bakanlığın açık çevre düzeni planı servisi yok.'};
  }
  final sonuc = <String, dynamic>{
    'servis': servis,
    'ad': '${_cdpAdlari[servis]} Çevre Düzeni Planı',
    'adres': cdpAdresi(servis),
  };
  final katmanlar = await cdpKatmanlari(servis);
  sonuc['katmanlar'] = katmanlar;
  if (katmanlar.isEmpty) {
    sonuc['hata'] = 'Plan servisinde katman bulunamadı.';
    return sonuc;
  }
  const d = 0.0006;
  final bbox = '${lon - d},${lat - d},${lon + d},${lat + d}';
  final k = katmanlar.join(',');
  final bilgiler = <String>[];
  for (final bicim in ['application/json', 'text/plain', 'text/html']) {
    try {
      final u = Uri.parse('${cdpAdresi(servis)}?service=WMS&version=1.1.1&request=GetFeatureInfo'
          '&layers=$k&query_layers=$k&styles=&srs=EPSG:4326&bbox=$bbox'
          '&width=101&height=101&x=50&y=50&feature_count=10&info_format=${Uri.encodeComponent(bicim)}');
      final r = await http.get(u).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) continue;
      final govde = utf8.decode(r.bodyBytes, allowMalformed: true).trim();
      if (govde.isEmpty || govde.contains('ServiceException')) continue;
      if (bicim == 'application/json') {
        final j = jsonDecode(govde);
        for (final f in (j['features'] as List? ?? const [])) {
          final p = (f is Map ? f['properties'] : null);
          if (p is! Map) continue;
          final satir = p.entries
              .where((e) => e.value != null && '${e.value}'.trim().isNotEmpty)
              .where((e) => !RegExp(r'^(objectid|fid|gid|id|shape.*|globalid)$', caseSensitive: false)
                  .hasMatch('${e.key}'))
              .map((e) => '${e.key}: ${e.value}')
              .join(' · ');
          if (satir.isNotEmpty) bilgiler.add(satir);
        }
        sonuc['bicim'] = bicim;
        break;
      } else {
        final duz = govde
            .replaceAll(RegExp(r'<(script|style)[\s\S]*?</\1>'), ' ')
            .replaceAll(RegExp(r'<[^>]+>'), ' ')
            .replaceAll(RegExp(r'&nbsp;'), ' ')
            .replaceAll(RegExp(r'[ \t]+'), ' ')
            .split('\n')
            .map((x) => x.trim())
            .where((x) => x.isNotEmpty && !x.startsWith('GetFeatureInfo results'))
            .toList();
        if (duz.isEmpty) continue;
        bilgiler.addAll(duz.take(30));
        sonuc['bicim'] = bicim;
        break;
      }
    } catch (_) {
      continue;
    }
  }
  sonuc['bilgi'] = bilgiler;
  return sonuc;
}
