import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

void main() => runApp(const TarlaApp());

// ---------------------------------------------------------------- renkler
const kArka = Color(0xFF0A0E1F);
const kYuzey = Color(0xFF151A33);
const kYuzey2 = Color(0xFF1E2550);
const kKenar = Color(0xFF2A3160);
const kYesil = Color(0xFF2EE6A6);
const kMavi = Color(0xFF3D8BFF);
const kKehribar = Color(0xFFFFB84D);
const kKirmizi = Color(0xFFFF5C6C);
const kMor = Color(0xFFB57BFF);
const kSoluk = Color(0xFF8E96C7);
const kGradyan = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF0FA97A), Color(0xFF3D6BFF)],
);

ThemeData _tema() {
  final cs =
      ColorScheme.fromSeed(seedColor: kYesil, brightness: Brightness.dark);
  return ThemeData(
    useMaterial3: true,
    colorScheme: cs,
    scaffoldBackgroundColor: kArka,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
          fontSize: 26, fontWeight: FontWeight.w900, color: Colors.white),
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      bodyLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );
}

class TarlaApp extends StatelessWidget {
  const TarlaApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tarla Analiz',
      debugShowCheckedModeBanner: false,
      theme: _tema(),
      home: const AnaSayfa(),
    );
  }
}

// ---------------------------------------------------------------- yardımcılar
String trKucuk(String s) =>
    s.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();

String sayi(num v, {int ondalik = 0}) {
  final s = v.toStringAsFixed(ondalik);
  final parcalar = s.split('.');
  final tam = parcalar[0];
  final buf = StringBuffer();
  final negatif = tam.startsWith('-');
  final rakam = negatif ? tam.substring(1) : tam;
  for (var i = 0; i < rakam.length; i++) {
    if (i > 0 && (rakam.length - i) % 3 == 0) buf.write('.');
    buf.write(rakam[i]);
  }
  var sonuc = (negatif ? '-' : '') + buf.toString();
  if (parcalar.length > 1) sonuc += ',${parcalar[1]}';
  return sonuc;
}

double? tkgmSayi(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  final s = v.toString().trim();
  if (s.isEmpty) return null;
  // "12.345,67" veya "12345.67" biçimlerini oku
  if (s.contains(',')) {
    return double.tryParse(s.replaceAll('.', '').replaceAll(',', '.'));
  }
  return double.tryParse(s);
}

// ---------------------------------------------------------------- TKGM
class Idari {
  final int id;
  final String ad;
  Idari(this.id, this.ad);
  Map<String, dynamic> toJson() => {'id': id, 'ad': ad};
  static Idari fromJson(Map<String, dynamic> j) =>
      Idari((j['id'] as num).toInt(), j['ad'] as String);
}

class TkgmHatasi implements Exception {
  final String mesaj;
  TkgmHatasi(this.mesaj);
  @override
  String toString() => mesaj;
}

class Tkgm {
  static const _adresler = [
    'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/',
    'https://cbsservis.tkgm.gov.tr/megsiswebapi.v3/api/',
  ];
  static const _basliklar = {
    'Accept': 'application/json, text/plain, */*',
    'Origin': 'https://parselsorgu.tkgm.gov.tr',
    'Referer': 'https://parselsorgu.tkgm.gov.tr/',
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36',
  };
  static DateTime _sonIstek = DateTime.fromMillisecondsSinceEpoch(0);

  /// İstekleri aralıklı yapar (en az 1,5 sn arayla), sunucuyu yormaz.
  static Future<void> _bekle() async {
    final gecen = DateTime.now().difference(_sonIstek);
    const aralik = Duration(milliseconds: 1500);
    if (gecen < aralik) await Future.delayed(aralik - gecen);
    _sonIstek = DateTime.now();
  }

  static Future<dynamic> _getir(String yol) async {
    Object? sonHata;
    for (final adres in _adresler) {
      for (var deneme = 0; deneme < 2; deneme++) {
        await _bekle();
        try {
          final r = await http
              .get(Uri.parse(adres + yol), headers: _basliklar)
              .timeout(const Duration(seconds: 20));
          if (r.statusCode == 200 && r.body.trim().isNotEmpty) {
            return jsonDecode(utf8.decode(r.bodyBytes));
          }
          if (r.statusCode == 404 || r.statusCode == 204 ||
              (r.statusCode == 200 && r.body.trim().isEmpty)) {
            throw TkgmHatasi('bulunamadi');
          }
          sonHata = 'Sunucu yanıtı: ${r.statusCode}';
          // 429 / 5xx: biraz bekleyip bir kez daha dene
          await Future.delayed(Duration(seconds: 3 + deneme * 3));
        } on TkgmHatasi {
          rethrow;
        } catch (e) {
          sonHata = e;
        }
      }
    }
    throw TkgmHatasi(
        'Tapu Kadastro şu an yanıt vermiyor. Biraz sonra tekrar dene.\n($sonHata)');
  }

  static List<Idari> _listeOku(dynamic j) {
    final List features = (j is Map && j['features'] is List)
        ? j['features'] as List
        : (j is List ? j : const []);
    final sonuc = <Idari>[];
    for (final f in features) {
      final p = (f is Map && f['properties'] is Map) ? f['properties'] : f;
      if (p is! Map) continue;
      final id = p['id'] ?? p['ID'];
      final ad = p['text'] ?? p['ad'] ?? p['name'];
      if (id == null || ad == null) continue;
      final idSayi = id is num ? id.toInt() : int.tryParse(id.toString());
      if (idSayi == null) continue;
      sonuc.add(Idari(idSayi, ad.toString()));
    }
    sonuc.sort((a, b) => trKucuk(a.ad).compareTo(trKucuk(b.ad)));
    return sonuc;
  }

  static Future<List<Idari>> _onbellekli(String anahtar, String yol) async {
    final sp = await SharedPreferences.getInstance();
    final kayit = sp.getString(anahtar);
    if (kayit != null) {
      final l = (jsonDecode(kayit) as List)
          .map((e) => Idari.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      if (l.isNotEmpty) return l;
    }
    final liste = _listeOku(await _getir(yol));
    if (liste.isNotEmpty) {
      await sp.setString(
          anahtar, jsonEncode(liste.map((e) => e.toJson()).toList()));
    }
    return liste;
  }

  static Future<List<Idari>> iller() =>
      _onbellekli('il_liste', 'idariYapi/ilListe');
  static Future<List<Idari>> ilceler(int ilId) =>
      _onbellekli('ilce_$ilId', 'idariYapi/ilceListe/$ilId');
  static Future<List<Idari>> mahalleler(int ilceId) =>
      _onbellekli('mah_$ilceId', 'idariYapi/mahalleListe/$ilceId');

  static Future<Map<String, dynamic>> parsel(
      int mahalleId, String ada, String parsel) async {
    try {
      final j = await _getir('parsel/$mahalleId/$ada/$parsel');
      if (j is Map && j['geometry'] != null) {
        return Map<String, dynamic>.from(j);
      }
      if (j is Map && j['features'] is List && (j['features'] as List).isNotEmpty) {
        return Map<String, dynamic>.from((j['features'] as List).first);
      }
      throw TkgmHatasi('bulunamadi');
    } on TkgmHatasi catch (e) {
      if (e.mesaj == 'bulunamadi') {
        throw TkgmHatasi(
            'Bu ada/parsel bulunamadı. Mahalleyi, ada ve parsel numarasını kontrol et.');
      }
      rethrow;
    }
  }
}

// ---------------------------------------------------------------- geometri
class XY {
  final double x, y;
  const XY(this.x, this.y);
}

/// GeoJSON geometrisinden dış halkaları çıkarır (her poligonun dış sınırı).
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

class SekilSonucu {
  final double alan; // m²
  final double cevre; // m
  final double uzunKenar; // en küçük çevreleyen dikdörtgen
  final double kisaKenar;
  final double dikdortgensellik; // 0..1
  final int koseSayisi;
  final double puan; // 0..100
  final LatLng merkez;
  SekilSonucu({
    required this.alan,
    required this.cevre,
    required this.uzunKenar,
    required this.kisaKenar,
    required this.dikdortgensellik,
    required this.koseSayisi,
    required this.puan,
    required this.merkez,
  });

  double get enBoy => kisaKenar <= 0 ? 0 : uzunKenar / kisaKenar;

  String get etiket {
    if (puan >= 80) return 'Çok düzgün';
    if (puan >= 65) return 'Düzgün';
    if (puan >= 45) return 'Orta';
    return 'Düzensiz';
  }

  Color get renk {
    if (puan >= 80) return kYesil;
    if (puan >= 65) return kMavi;
    if (puan >= 45) return kKehribar;
    return kKirmizi;
  }
}

SekilSonucu? sekilHesapla(List<List<LatLng>> rings) {
  final tum = rings.expand((r) => r).toList();
  if (tum.length < 3) return null;
  final lat0 = tum.map((p) => p.latitude).reduce((a, b) => a + b) / tum.length;
  final lon0 =
      tum.map((p) => p.longitude).reduce((a, b) => a + b) / tum.length;
  final kx = 111320.0 * math.cos(lat0 * math.pi / 180);
  const ky = 110574.0;
  XY xy(LatLng p) => XY((p.longitude - lon0) * kx, (p.latitude - lat0) * ky);

  double alan = 0, cevre = 0;
  final noktalar = <XY>[];
  for (final r in rings) {
    final pts = r.map(xy).toList();
    if (pts.length > 1 &&
        pts.first.x == pts.last.x &&
        pts.first.y == pts.last.y) {
      pts.removeLast();
    }
    if (pts.length < 3) continue;
    double a = 0;
    for (var i = 0; i < pts.length; i++) {
      final p = pts[i], q = pts[(i + 1) % pts.length];
      a += p.x * q.y - q.x * p.y;
      cevre += math.sqrt(math.pow(q.x - p.x, 2) + math.pow(q.y - p.y, 2));
    }
    alan += a.abs() / 2;
    noktalar.addAll(pts);
  }
  if (noktalar.length < 3 || alan <= 0) return null;

  // dışbükey örtü (monotone chain)
  final s = [...noktalar]..sort((a, b) => a.x != b.x
      ? a.x.compareTo(b.x)
      : a.y.compareTo(b.y));
  double cross(XY o, XY a, XY b) =>
      (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  final alt = <XY>[];
  for (final p in s) {
    while (alt.length >= 2 && cross(alt[alt.length - 2], alt.last, p) <= 0) {
      alt.removeLast();
    }
    alt.add(p);
  }
  final ust = <XY>[];
  for (final p in s.reversed) {
    while (ust.length >= 2 && cross(ust[ust.length - 2], ust.last, p) <= 0) {
      ust.removeLast();
    }
    ust.add(p);
  }
  final ortu = [...alt.sublist(0, alt.length - 1), ...ust.sublist(0, ust.length - 1)];

  // en küçük alanlı çevreleyen dikdörtgen
  double enKucukAlan = double.infinity, uzun = 0, kisa = 0;
  for (var i = 0; i < ortu.length; i++) {
    final p = ortu[i], q = ortu[(i + 1) % ortu.length];
    final dx = q.x - p.x, dy = q.y - p.y;
    final l = math.sqrt(dx * dx + dy * dy);
    if (l < 1e-9) continue;
    final ux = dx / l, uy = dy / l;
    double minU = double.infinity, maxU = -double.infinity;
    double minV = double.infinity, maxV = -double.infinity;
    for (final r in ortu) {
      final u = r.x * ux + r.y * uy;
      final v = -r.x * uy + r.y * ux;
      minU = math.min(minU, u);
      maxU = math.max(maxU, u);
      minV = math.min(minV, v);
      maxV = math.max(maxV, v);
    }
    final w = maxU - minU, h = maxV - minV;
    if (w * h < enKucukAlan) {
      enKucukAlan = w * h;
      uzun = math.max(w, h);
      kisa = math.min(w, h);
    }
  }
  final dikdortgensellik =
      enKucukAlan.isFinite && enKucukAlan > 0 ? (alan / enKucukAlan).clamp(0.0, 1.0) : 0.0;

  // köşe sayısı: yönün 25 dereceden fazla döndüğü noktalar (1 m altı kenarlar atlanır)
  int kose = 0;
  for (final r in rings) {
    final pts = r.map(xy).toList();
    if (pts.length > 1 &&
        pts.first.x == pts.last.x &&
        pts.first.y == pts.last.y) {
      pts.removeLast();
    }
    final temiz = <XY>[];
    for (final p in pts) {
      if (temiz.isEmpty ||
          math.sqrt(math.pow(p.x - temiz.last.x, 2) +
                  math.pow(p.y - temiz.last.y, 2)) >
              1.0) {
        temiz.add(p);
      }
    }
    final n = temiz.length;
    if (n < 3) continue;
    for (var i = 0; i < n; i++) {
      final a = temiz[(i - 1 + n) % n], b = temiz[i], c = temiz[(i + 1) % n];
      final a1 = math.atan2(b.y - a.y, b.x - a.x);
      final a2 = math.atan2(c.y - b.y, c.x - b.x);
      var d = (a2 - a1).abs();
      if (d > math.pi) d = 2 * math.pi - d;
      if (d > 25 * math.pi / 180) kose++;
    }
  }

  final enBoyOrani = uzun > 0 ? kisa / uzun : 0.0;
  final enBoyPuani = math.min(1.0, enBoyOrani / 0.5);
  final kosecezasi = math.max(0, kose - 4) * 3.0;
  final puan =
      (dikdortgensellik * 60 + enBoyPuani * 40 - kosecezasi).clamp(0.0, 100.0);

  final merkez = LatLng(
    tum.map((p) => p.latitude).reduce((a, b) => a + b) / tum.length,
    tum.map((p) => p.longitude).reduce((a, b) => a + b) / tum.length,
  );

  return SekilSonucu(
    alan: alan,
    cevre: cevre,
    uzunKenar: uzun,
    kisaKenar: kisa,
    dikdortgensellik: dikdortgensellik.toDouble(),
    koseSayisi: kose,
    puan: puan.toDouble(),
    merkez: merkez,
  );
}

// ---------------------------------------------------------------- geçmiş
class Kayit {
  final String il, ilce, mahalle, ada, parsel;
  final Map<String, dynamic> veri;
  final DateTime tarih;
  Kayit(this.il, this.ilce, this.mahalle, this.ada, this.parsel, this.veri,
      this.tarih);

  String get baslik => '$mahalle  ·  $ada/$parsel';
  String get altBaslik => '$il / $ilce';

  Map<String, dynamic> toJson() => {
        'il': il,
        'ilce': ilce,
        'mahalle': mahalle,
        'ada': ada,
        'parsel': parsel,
        'veri': veri,
        'tarih': tarih.toIso8601String(),
      };

  static Kayit fromJson(Map<String, dynamic> j) => Kayit(
        j['il'] ?? '',
        j['ilce'] ?? '',
        j['mahalle'] ?? '',
        j['ada'] ?? '',
        j['parsel'] ?? '',
        Map<String, dynamic>.from(j['veri'] ?? {}),
        DateTime.tryParse(j['tarih'] ?? '') ?? DateTime.now(),
      );
}

class Gecmis {
  static const _anahtar = 'gecmis_v1';
  static Future<List<Kayit>> oku() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_anahtar);
    if (s == null) return [];
    try {
      return (jsonDecode(s) as List)
          .map((e) => Kayit.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> ekle(Kayit k) async {
    final l = await oku();
    l.removeWhere((e) =>
        e.mahalle == k.mahalle &&
        e.ilce == k.ilce &&
        e.ada == k.ada &&
        e.parsel == k.parsel);
    l.insert(0, k);
    if (l.length > 60) l.removeRange(60, l.length);
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_anahtar, jsonEncode(l.map((e) => e.toJson()).toList()));
  }

  static Future<void> sil(Kayit k) async {
    final l = await oku();
    l.removeWhere((e) =>
        e.mahalle == k.mahalle &&
        e.ilce == k.ilce &&
        e.ada == k.ada &&
        e.parsel == k.parsel);
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_anahtar, jsonEncode(l.map((e) => e.toJson()).toList()));
  }
}

// ---------------------------------------------------------------- ana sayfa
class AnaSayfa extends StatefulWidget {
  const AnaSayfa({super.key});
  @override
  State<AnaSayfa> createState() => _AnaSayfaState();
}

class _AnaSayfaState extends State<AnaSayfa> {
  Idari? _il, _ilce, _mahalle;
  final _ada = TextEditingController();
  final _parsel = TextEditingController();
  bool _yukleniyor = false;
  String? _durum;
  List<Kayit> _gecmis = [];

  @override
  void initState() {
    super.initState();
    _gecmisYukle();
  }

  Future<void> _gecmisYukle() async {
    final g = await Gecmis.oku();
    if (mounted) setState(() => _gecmis = g);
  }

  void _hata(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: kKirmizi,
      content: Text(e.toString(),
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
    ));
  }

  Future<void> _sec(String baslik, Future<List<Idari>> Function() getir,
      void Function(Idari) secildi) async {
    setState(() {
      _yukleniyor = true;
      _durum = '$baslik listesi alınıyor...';
    });
    List<Idari> liste;
    try {
      liste = await getir();
    } catch (e) {
      setState(() {
        _yukleniyor = false;
        _durum = null;
      });
      _hata(e);
      return;
    }
    setState(() {
      _yukleniyor = false;
      _durum = null;
    });
    if (!mounted) return;
    final secim = await showModalBottomSheet<Idari>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kYuzey,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => SecimListesi(baslik: baslik, liste: liste),
    );
    if (secim != null) setState(() => secildi(secim));
  }

  Future<void> _sorgula() async {
    FocusScope.of(context).unfocus();
    if (_mahalle == null) {
      _hata('Önce il, ilçe ve mahalle/köy seç.');
      return;
    }
    final parsel = _parsel.text.trim();
    var ada = _ada.text.trim();
    if (parsel.isEmpty) {
      _hata('Parsel numarasını yaz.');
      return;
    }
    if (ada.isEmpty) ada = '0';
    setState(() {
      _yukleniyor = true;
      _durum = 'Tapu Kadastro\'ya soruluyor...';
    });
    try {
      final veri = await Tkgm.parsel(_mahalle!.id, ada, parsel);
      final k = Kayit(_il!.ad, _ilce!.ad, _mahalle!.ad, ada, parsel, veri,
          DateTime.now());
      await Gecmis.ekle(k);
      await _gecmisYukle();
      if (!mounted) return;
      setState(() {
        _yukleniyor = false;
        _durum = null;
      });
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => SonucSayfasi(kayit: k)));
    } catch (e) {
      setState(() {
        _yukleniyor = false;
        _durum = null;
      });
      _hata(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          Icon(Icons.landscape_rounded, color: kYesil, size: 30),
          SizedBox(width: 10),
          Text('Tarla Analiz'),
        ]),
      ),
      body: Stack(children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
          children: [
            _Kart(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Parsel sorgula',
                      style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          color: Colors.white)),
                  const SizedBox(height: 14),
                  _SecimSatiri(
                    ikon: Icons.map_rounded,
                    renk: kMavi,
                    etiket: 'İl',
                    deger: _il?.ad,
                    onTap: _yukleniyor
                        ? null
                        : () => _sec('İl', Tkgm.iller, (s) {
                              _il = s;
                              _ilce = null;
                              _mahalle = null;
                            }),
                  ),
                  _SecimSatiri(
                    ikon: Icons.location_city_rounded,
                    renk: kMor,
                    etiket: 'İlçe',
                    deger: _ilce?.ad,
                    onTap: (_il == null || _yukleniyor)
                        ? null
                        : () => _sec('İlçe', () => Tkgm.ilceler(_il!.id), (s) {
                              _ilce = s;
                              _mahalle = null;
                            }),
                  ),
                  _SecimSatiri(
                    ikon: Icons.holiday_village_rounded,
                    renk: kKehribar,
                    etiket: 'Mahalle / Köy',
                    deger: _mahalle?.ad,
                    onTap: (_ilce == null || _yukleniyor)
                        ? null
                        : () => _sec('Mahalle / Köy',
                            () => Tkgm.mahalleler(_ilce!.id), (s) {
                              _mahalle = s;
                            }),
                  ),
                  const SizedBox(height: 6),
                  Row(children: [
                    Expanded(child: _SayiAlani(ctrl: _ada, etiket: 'Ada')),
                    const SizedBox(width: 12),
                    Expanded(
                        child: _SayiAlani(ctrl: _parsel, etiket: 'Parsel')),
                  ]),
                  const SizedBox(height: 16),
                  _GradyanDugme(
                    yazi: 'Analiz et',
                    ikon: Icons.search_rounded,
                    onTap: _yukleniyor ? null : _sorgula,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            if (_gecmis.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.only(left: 6, bottom: 10),
                child: Text('Son bakılanlar',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: Colors.white)),
              ),
              for (final k in _gecmis) _GecmisSatiri(
                kayit: k,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => SonucSayfasi(kayit: k))),
                onSil: () async {
                  await Gecmis.sil(k);
                  await _gecmisYukle();
                },
              ),
            ],
          ],
        ),
        if (_yukleniyor)
          Positioned.fill(
            child: Container(
              color: Colors.black54,
              alignment: Alignment.center,
              child: _Kart(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(color: kYesil),
                  const SizedBox(height: 16),
                  Text(_durum ?? 'Bekle...',
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Colors.white)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

class SecimListesi extends StatefulWidget {
  final String baslik;
  final List<Idari> liste;
  const SecimListesi({super.key, required this.baslik, required this.liste});
  @override
  State<SecimListesi> createState() => _SecimListesiState();
}

class _SecimListesiState extends State<SecimListesi> {
  String _ara = '';
  @override
  Widget build(BuildContext context) {
    final filtre = widget.liste
        .where((e) => trKucuk(e.ad).contains(trKucuk(_ara)))
        .toList();
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.8,
          child: Column(children: [
            const SizedBox(height: 10),
            Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                    color: kKenar, borderRadius: BorderRadius.circular(3))),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
              child: Row(children: [
                Text('${widget.baslik} seç',
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: Colors.white)),
                const Spacer(),
                Text('${filtre.length}',
                    style: const TextStyle(
                        color: kSoluk, fontWeight: FontWeight.w800)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: widget.liste.length > 15,
                style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Ara...',
                  prefixIcon: const Icon(Icons.search_rounded, color: kYesil),
                  filled: true,
                  fillColor: kYuzey2,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide.none),
                ),
                onChanged: (v) => setState(() => _ara = v),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: filtre.length,
                itemBuilder: (_, i) => ListTile(
                  title: Text(filtre[i].ad,
                      style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Colors.white)),
                  trailing:
                      const Icon(Icons.chevron_right_rounded, color: kSoluk),
                  onTap: () => Navigator.of(context).pop(filtre[i]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- sonuç
class SonucSayfasi extends StatefulWidget {
  final Kayit kayit;
  const SonucSayfasi({super.key, required this.kayit});
  @override
  State<SonucSayfasi> createState() => _SonucSayfasiState();
}

class _SonucSayfasiState extends State<SonucSayfasi> {
  bool _uydu = true;

  Future<void> _ac(String url) async {
    final ok = await launchUrl(Uri.parse(url),
        mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bağlantı açılamadı')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kayit;
    final p = Map<String, dynamic>.from(k.veri['properties'] ?? {});
    final rings = halkalar(k.veri['geometry']);
    final sekil = sekilHesapla(rings);
    final tkgmAlan = tkgmSayi(p['alan'] ?? p['Alan']);
    final alan = tkgmAlan ?? sekil?.alan;

    return Scaffold(
      appBar: AppBar(
        title: Text('${k.ada}/${k.parsel}'),
        actions: [
          IconButton(
            tooltip: 'Koordinatı kopyala',
            icon: const Icon(Icons.copy_rounded, color: kSoluk),
            onPressed: sekil == null
                ? null
                : () {
                    Clipboard.setData(ClipboardData(
                        text:
                            '${sekil.merkez.latitude.toStringAsFixed(6)}, ${sekil.merkez.longitude.toStringAsFixed(6)}'));
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Koordinat kopyalandı')));
                  },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          Text('${k.mahalle} · ${k.ilce} / ${k.il}',
              style: const TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w800, color: kSoluk)),
          const SizedBox(height: 12),
          if (rings.isNotEmpty && rings.first.length >= 3)
            ClipRRect(
              borderRadius: BorderRadius.circular(26),
              child: SizedBox(
                height: 340,
                child: Stack(children: [
                  FlutterMap(
                    options: MapOptions(
                      initialCameraFit: CameraFit.bounds(
                        bounds: LatLngBounds.fromPoints(
                            rings.expand((r) => r).toList()),
                        padding: const EdgeInsets.all(48),
                        maxZoom: 18,
                      ),
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                      ),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: _uydu
                            ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                            : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.tarladegerleme.tarla_degerleme',
                        maxNativeZoom: _uydu ? 19 : 19,
                        maxZoom: 20,
                      ),
                      PolygonLayer(polygons: [
                        for (final r in rings)
                          Polygon(
                            points: r,
                            color: const Color(0x33FFE14D),
                            borderColor: const Color(0xFFFFE14D),
                            borderStrokeWidth: 3,
                          ),
                      ]),
                    ],
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: _HaritaDugmesi(
                      yazi: _uydu ? 'Harita' : 'Uydu',
                      ikon: _uydu
                          ? Icons.map_rounded
                          : Icons.satellite_alt_rounded,
                      onTap: () => setState(() => _uydu = !_uydu),
                    ),
                  ),
                  Positioned(
                    bottom: 6,
                    left: 10,
                    child: Text(
                        _uydu
                            ? 'Uydu: Esri World Imagery'
                            : '© OpenStreetMap katkıcıları',
                        style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white70,
                            fontWeight: FontWeight.w700,
                            shadows: [Shadow(blurRadius: 4)])),
                  ),
                ]),
              ),
            )
          else
            const _Kart(
                child: Text('Bu parselin sınır çizimi gelmedi.',
                    style: TextStyle(color: kKehribar))),
          const SizedBox(height: 12),
          if (sekil != null)
            Row(children: [
              Expanded(
                child: _KucukDugme(
                  yazi: 'Google Haritalar',
                  ikon: Icons.navigation_rounded,
                  renk: kMavi,
                  onTap: () => _ac(
                      'https://www.google.com/maps/search/?api=1&query=${sekil.merkez.latitude},${sekil.merkez.longitude}'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _KucukDugme(
                  yazi: 'Google Earth',
                  ikon: Icons.public_rounded,
                  renk: kYesil,
                  onTap: () => _ac(
                      'https://earth.google.com/web/@${sekil.merkez.latitude},${sekil.merkez.longitude},300a,900d,35y,0h,45t,0r'),
                ),
              ),
            ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: _BuyukBilgi(
                baslik: 'Alan',
                deger: alan == null ? '—' : '${sayi(alan)} m²',
                alt: alan == null
                    ? ''
                    : '${sayi(alan / 1000, ondalik: 2)} dönüm',
                renk: kYesil,
                ikon: Icons.square_foot_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _BuyukBilgi(
                baslik: 'Nitelik',
                deger: (p['nitelik'] ?? '—').toString(),
                alt: (p['mevkii'] ?? p['mevki'] ?? '').toString(),
                renk: kKehribar,
                ikon: Icons.grass_rounded,
              ),
            ),
          ]),
          const SizedBox(height: 12),
          if (sekil != null) _SekilKarti(sekil: sekil, tkgmAlan: tkgmAlan),
          const SizedBox(height: 12),
          _TkgmKarti(p: p),
          const SizedBox(height: 16),
          const Text(
            'Veri: Tapu ve Kadastro Genel Müdürlüğü parsel sorgu servisi. Şekil ölçüleri sınır çiziminden uygulama tarafından hesaplanır.',
            style: TextStyle(
                fontSize: 13, color: kSoluk, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _SekilKarti extends StatelessWidget {
  final SekilSonucu sekil;
  final double? tkgmAlan;
  const _SekilKarti({required this.sekil, required this.tkgmAlan});

  @override
  Widget build(BuildContext context) {
    final fark = (tkgmAlan != null && tkgmAlan! > 0)
        ? ((sekil.alan - tkgmAlan!) / tkgmAlan! * 100)
        : null;
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.pentagon_rounded, color: kMor, size: 28),
          const SizedBox(width: 10),
          const Text('Şekil',
              style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: Colors.white)),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: sekil.renk.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: sekil.renk),
            ),
            child: Text(sekil.etiket,
                style: TextStyle(
                    color: sekil.renk,
                    fontWeight: FontWeight.w900,
                    fontSize: 15)),
          ),
        ]),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(sekil.puan.toStringAsFixed(0),
              style: TextStyle(
                  fontSize: 48,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  color: sekil.renk)),
          const Padding(
            padding: EdgeInsets.only(left: 6, bottom: 6),
            child: Text('/ 100 düzgünlük',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800, color: kSoluk)),
          ),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: sekil.puan / 100,
            minHeight: 10,
            backgroundColor: kYuzey2,
            color: sekil.renk,
          ),
        ),
        const SizedBox(height: 16),
        _Satir('Dikdörtgene benzerlik',
            '%${(sekil.dikdortgensellik * 100).toStringAsFixed(0)}'),
        _Satir('Boyutlar (yaklaşık)',
            '${sayi(sekil.uzunKenar)} m × ${sayi(sekil.kisaKenar)} m'),
        _Satir('En dar genişlik (yaklaşık)', '${sayi(sekil.kisaKenar)} m'),
        _Satir('Uzunluk / genişlik oranı',
            sekil.enBoy == 0 ? '—' : '${sayi(sekil.enBoy, ondalik: 1)} : 1'),
        _Satir('Köşe sayısı', '${sekil.koseSayisi}'),
        _Satir('Çevre uzunluğu', '${sayi(sekil.cevre)} m'),
        _Satir('Çizimden hesaplanan alan', '${sayi(sekil.alan)} m²'),
        if (fark != null && fark.abs() >= 5)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Uyarı: Çizimden hesaplanan alan tapudaki alandan %${sayi(fark.abs(), ondalik: 1)} farklı. Geçici koordinatlı parsellerde olabilir.',
              style: const TextStyle(
                  color: kKehribar, fontWeight: FontWeight.w800, fontSize: 14),
            ),
          ),
        const SizedBox(height: 8),
        const Text(
          'Düzgünlük puanı uygulamanın kendi hesabıdır: dikdörtgene benzerlik (%60) + uzunluk/genişlik dengesi (%40), 4\'ten fazla her köşe için −3.',
          style: TextStyle(
              fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600),
        ),
      ]),
    );
  }
}

class _TkgmKarti extends StatelessWidget {
  final Map<String, dynamic> p;
  const _TkgmKarti({required this.p});

  static const _adlar = {
    'ilAd': 'İl',
    'ilceAd': 'İlçe',
    'mahalleAd': 'Mahalle / Köy',
    'mevkii': 'Mevkii',
    'adaNo': 'Ada',
    'parselNo': 'Parsel',
    'nitelik': 'Nitelik',
    'alan': 'Tapu alanı (m²)',
    'pafta': 'Pafta',
    'zeminKmdurum': 'Koordinat durumu',
    'durum': 'Durum',
    'zeminId': 'Zemin no',
    'ozet': 'Özet',
  };

  @override
  Widget build(BuildContext context) {
    final satirlar = <Widget>[];
    final kullanilan = <String>{};
    _adlar.forEach((anahtar, ad) {
      final v = p[anahtar];
      if (v != null && v.toString().trim().isNotEmpty) {
        satirlar.add(_Satir(ad, v.toString()));
        kullanilan.add(anahtar);
      }
    });
    p.forEach((anahtar, v) {
      if (kullanilan.contains(anahtar) || v == null) return;
      final s = v is String ? v : jsonEncode(v);
      if (s.trim().isEmpty || s.length > 120) return;
      satirlar.add(_Satir(anahtar, s));
    });
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.description_rounded, color: kMavi, size: 28),
          SizedBox(width: 10),
          Text('Tapu Kadastro bilgisi',
              style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: Colors.white)),
        ]),
        const SizedBox(height: 12),
        if (satirlar.isEmpty)
          const Text('Ek bilgi gelmedi.', style: TextStyle(color: kSoluk))
        else
          ...satirlar,
        const SizedBox(height: 8),
        const Text(
          'Hisse, şerh, ipotek ve sit bilgisi bu serviste yok; tapu kaydından (e-Devlet) kontrol edilmeli.',
          style: TextStyle(
              fontSize: 13, color: kKehribar, fontWeight: FontWeight.w700),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- parçalar
class _Kart extends StatelessWidget {
  final Widget child;
  const _Kart({required this.child});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: kYuzey,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: kKenar),
      ),
      child: child,
    );
  }
}

class _Satir extends StatelessWidget {
  final String ad, deger;
  const _Satir(this.ad, this.deger);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 5,
          child: Text(ad,
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w700, color: kSoluk)),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 6,
          child: Text(deger,
              textAlign: TextAlign.right,
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: Colors.white)),
        ),
      ]),
    );
  }
}

class _SecimSatiri extends StatelessWidget {
  final IconData ikon;
  final Color renk;
  final String etiket;
  final String? deger;
  final VoidCallback? onTap;
  const _SecimSatiri(
      {required this.ikon,
      required this.renk,
      required this.etiket,
      required this.deger,
      required this.onTap});
  @override
  Widget build(BuildContext context) {
    final aktif = onTap != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: kYuzey2,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: renk.withValues(alpha: aktif ? 0.22 : 0.08),
                    borderRadius: BorderRadius.circular(12)),
                child: Icon(ikon,
                    color: aktif ? renk : renk.withValues(alpha: 0.4),
                    size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(etiket,
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: kSoluk)),
                      const SizedBox(height: 2),
                      Text(deger ?? 'Seç',
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: deger == null
                                  ? Colors.white38
                                  : Colors.white)),
                    ]),
              ),
              Icon(Icons.expand_more_rounded,
                  color: aktif ? Colors.white : Colors.white24),
            ]),
          ),
        ),
      ),
    );
  }
}

class _SayiAlani extends StatelessWidget {
  final TextEditingController ctrl;
  final String etiket;
  const _SayiAlani({required this.ctrl, required this.etiket});
  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: ctrl,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      style: const TextStyle(
          fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white),
      decoration: InputDecoration(
        labelText: etiket,
        labelStyle: const TextStyle(
            fontSize: 16, fontWeight: FontWeight.w800, color: kSoluk),
        filled: true,
        fillColor: kYuzey2,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide.none),
      ),
    );
  }
}

class _GradyanDugme extends StatelessWidget {
  final String yazi;
  final IconData ikon;
  final VoidCallback? onTap;
  const _GradyanDugme(
      {required this.yazi, required this.ikon, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Container(
        decoration: BoxDecoration(
            gradient: kGradyan, borderRadius: BorderRadius.circular(20)),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 17),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(ikon, color: Colors.white, size: 26),
                const SizedBox(width: 10),
                Text(yazi,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: Colors.white)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _KucukDugme extends StatelessWidget {
  final String yazi;
  final IconData ikon;
  final Color renk;
  final VoidCallback onTap;
  const _KucukDugme(
      {required this.yazi,
      required this.ikon,
      required this.renk,
      required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Material(
      color: renk.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(ikon, color: renk, size: 22),
            const SizedBox(width: 8),
            Flexible(
              child: Text(yazi,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w900, color: renk)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _HaritaDugmesi extends StatelessWidget {
  final String yazi;
  final IconData ikon;
  final VoidCallback onTap;
  const _HaritaDugmesi(
      {required this.yazi, required this.ikon, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(ikon, color: Colors.white, size: 20),
            const SizedBox(width: 6),
            Text(yazi,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w900)),
          ]),
        ),
      ),
    );
  }
}

class _BuyukBilgi extends StatelessWidget {
  final String baslik, deger, alt;
  final Color renk;
  final IconData ikon;
  const _BuyukBilgi(
      {required this.baslik,
      required this.deger,
      required this.alt,
      required this.renk,
      required this.ikon});
  @override
  Widget build(BuildContext context) {
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(ikon, color: renk, size: 24),
          const SizedBox(width: 8),
          Text(baslik,
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w800, color: kSoluk)),
        ]),
        const SizedBox(height: 10),
        Text(deger,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w900,
                color: Colors.white)),
        if (alt.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(alt,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w800, color: renk)),
        ],
      ]),
    );
  }
}

class _GecmisSatiri extends StatelessWidget {
  final Kayit kayit;
  final VoidCallback onTap;
  final VoidCallback onSil;
  const _GecmisSatiri(
      {required this.kayit, required this.onTap, required this.onSil});
  @override
  Widget build(BuildContext context) {
    final p = Map<String, dynamic>.from(kayit.veri['properties'] ?? {});
    final alan = tkgmSayi(p['alan']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: kYuzey,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 6, 14),
            child: Row(children: [
              const Icon(Icons.landscape_rounded, color: kYesil, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(kayit.baslik,
                          style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                              color: Colors.white)),
                      const SizedBox(height: 2),
                      Text(
                          alan == null
                              ? kayit.altBaslik
                              : '${kayit.altBaslik} · ${sayi(alan)} m²',
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: kSoluk)),
                    ]),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: kSoluk),
                onPressed: onSil,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
