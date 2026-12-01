// =====================================================================================
// DEĞİŞMEZ KURAL (kullanıcının isteği):
//  * Uygulama asla öngöremez, tahmin yürütemez. Eğim dışında hiçbir veriyi kendince yorumlayamaz.
//  * Çevrede ev / yapı görünmesi imar olduğu anlamına gelmez (evler kaçak olabilir);
//    köy içi, köy civarı, imarlı gibi hükümler resmi kaynakla teyit edilmeden yazılmaz.
//  * Sorgulanmamış, teyit edilmemiş hiçbir bilgi gösterilmez. Bilgi yoksa "bilgi yok" yazılır.
//  * Veriler kaynağından geldiği gibi gösterilir, kaynağı belirtilir; kendi kuralımızla elenmez.
// =====================================================================================
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'analiz.dart';

void main() => runApp(const TarlaApp());

// ---------------------------------------------------------------- renkler
const kArka = Color(0xFF05070F);
const kYuzey = Color(0xFF12162A);
const kYuzey2 = Color(0xFF1C2244);
const kKenar = Color(0x1FFFFFFF);
const kYesil = Color(0xFF2EE6A6);
const kMavi = Color(0xFF3D8BFF);
const kKehribar = Color(0xFFFFB84D);
const kKirmizi = Color(0xFFFF5C6C);
const kMor = Color(0xFFB57BFF);
const kSoluk = Color(0xFFA3AAD6);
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

// ---------------------------------------------------------------- kayıtlar
double? sayiOku(dynamic v) => v is num ? v.toDouble() : null;

class Kayit {
  final String il, ilce, mahalle, ada, parsel;
  final Map<String, dynamic> veri;
  final DateTime tarih;
  double? fiyat;
  Map<String, dynamic>? analiz;
  Kayit(this.il, this.ilce, this.mahalle, this.ada, this.parsel, this.veri,
      this.tarih,
      {this.fiyat, this.analiz});

  String get baslik => '$mahalle  ·  $ada/$parsel';
  String get altBaslik => '$il / $ilce';

  double? get alan {
    final p = veri['properties'];
    if (p is Map) {
      final a = tkgmSayi(p['alan'] ?? p['Alan']);
      if (a != null && a > 0) return a;
    }
    final a = halkaAlani(halkalar(veri['geometry']));
    return a > 0 ? a : null;
  }

  bool ayni(Kayit k) =>
      k.mahalle == mahalle && k.ilce == ilce && k.ada == ada && k.parsel == parsel;

  Map<String, dynamic> toJson() => {
        'il': il,
        'ilce': ilce,
        'mahalle': mahalle,
        'ada': ada,
        'parsel': parsel,
        'veri': veri,
        'tarih': tarih.toIso8601String(),
        if (fiyat != null) 'fiyat': fiyat,
        if (analiz != null) 'analiz': analiz,
      };

  static Kayit fromJson(Map<String, dynamic> j) => Kayit(
        (j['il'] ?? '').toString(),
        (j['ilce'] ?? '').toString(),
        (j['mahalle'] ?? '').toString(),
        (j['ada'] ?? '').toString(),
        (j['parsel'] ?? '').toString(),
        Map<String, dynamic>.from(j['veri'] ?? {}),
        DateTime.tryParse((j['tarih'] ?? '').toString()) ?? DateTime.now(),
        fiyat: sayiOku(j['fiyat']),
        analiz: j['analiz'] is Map ? Map<String, dynamic>.from(j['analiz']) : null,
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

  static Future<void> _yaz(List<Kayit> l) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_anahtar, jsonEncode(l.map((e) => e.toJson()).toList()));
  }

  /// Ekler ya da günceller; yeni sorguda eski fiyatı korur.
  static Future<Kayit> kaydet(Kayit k, {bool basaAl = true}) async {
    final l = await oku();
    final i = l.indexWhere((e) => e.ayni(k));
    if (i >= 0) {
      k.fiyat ??= l[i].fiyat;
      l.removeAt(i);
      if (!basaAl) {
        l.insert(i, k);
        await _yaz(l);
        return k;
      }
    }
    l.insert(0, k);
    if (l.length > 80) l.removeRange(80, l.length);
    await _yaz(l);
    return k;
  }

  static Future<void> sil(Kayit k) async {
    final l = await oku();
    l.removeWhere((e) => e.ayni(k));
    await _yaz(l);
  }
}

class Emsal {
  final String il, ilce, mahalle, not;
  final double m2, fiyat;
  final DateTime tarih;
  final bool parselden; // geçmişteki başka bir parselden geldi
  Emsal(this.il, this.ilce, this.mahalle, this.m2, this.fiyat, this.not,
      this.tarih,
      {this.parselden = false});
  double get birim => m2 > 0 ? fiyat / m2 : 0;

  Map<String, dynamic> toJson() => {
        'il': il,
        'ilce': ilce,
        'mahalle': mahalle,
        'm2': m2,
        'fiyat': fiyat,
        'not': not,
        'tarih': tarih.toIso8601String(),
      };
  static Emsal fromJson(Map<String, dynamic> j) => Emsal(
        (j['il'] ?? '').toString(),
        (j['ilce'] ?? '').toString(),
        (j['mahalle'] ?? '').toString(),
        sayiOku(j['m2']) ?? 0,
        sayiOku(j['fiyat']) ?? 0,
        (j['not'] ?? '').toString(),
        DateTime.tryParse((j['tarih'] ?? '').toString()) ?? DateTime.now(),
      );
}

class EmsalDeposu {
  static const _anahtar = 'emsal_v1';
  static Future<List<Emsal>> oku() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_anahtar);
    if (s == null) return [];
    try {
      return (jsonDecode(s) as List)
          .map((e) => Emsal.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _yaz(List<Emsal> l) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_anahtar, jsonEncode(l.map((e) => e.toJson()).toList()));
  }

  static Future<void> ekle(Emsal e) async {
    final l = await oku();
    l.insert(0, e);
    await _yaz(l);
  }

  static Future<void> sil(Emsal e) async {
    final l = await oku();
    l.removeWhere((x) =>
        x.tarih.toIso8601String() == e.tarih.toIso8601String() &&
        x.fiyat == e.fiyat &&
        x.m2 == e.m2);
    await _yaz(l);
  }

  /// Bu parsel için kıyas listesi: aynı ilçedeki emsaller + fiyatı girilmiş diğer parseller.
  static Future<List<Emsal>> kiyas(Kayit k) async {
    final l = (await oku()).where((e) => e.ilce == k.ilce && e.il == k.il).toList();
    for (final g in await Gecmis.oku()) {
      if (g.ayni(k) || g.ilce != k.ilce || g.il != k.il || g.fiyat == null) continue;
      final a = g.alan;
      if (a == null || a <= 0) continue;
      l.add(Emsal(g.il, g.ilce, g.mahalle, a, g.fiyat!, 'Ada ${g.ada} / Parsel ${g.parsel}',
          g.tarih,
          parselden: true));
    }
    return l.where((e) => e.m2 > 0 && e.fiyat > 0).toList();
  }
}

class Ayarlar {
  static Future<String?> googleAnahtar() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString('google_anahtar');
    return (s == null || s.trim().isEmpty) ? null : s.trim();
  }

  static Future<void> googleAnahtarYaz(String s) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString('google_anahtar', s.trim());
  }
}

double ortanca(List<double> l) {
  final s = [...l]..sort();
  final n = s.length;
  if (n == 0) return 0;
  return n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2;
}

String mesafe(dynamic m) {
  final v = sayiOku(m);
  if (v == null) return '—';
  if (v < 1) return 'bitişik';
  if (v < 1000) return '${v.round()} m';
  return '${sayi(v / 1000, ondalik: v < 10000 ? 1 : 0)} km';
}

String sure(dynamic dk) {
  final v = sayiOku(dk);
  if (v == null) return '';
  if (v < 60) return '${v.round()} dk';
  final s = v ~/ 60, d = (v % 60).round();
  return d == 0 ? '$s sa' : '$s sa $d dk';
}

class OnemliYerDeposu {
  static String _anahtar(String il) => 'onemli_${trKucuk(il)}';
  static Future<List<Map<String, dynamic>>> oku(String il) async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_anahtar(il));
    if (s == null) return [];
    try {
      return (jsonDecode(s) as List).map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> yaz(String il, List<Map<String, dynamic>> l) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_anahtar(il), jsonEncode(l));
  }
}

List<Widget> _golDenizSatirlari(Map a, Widget Function(String) altBaslik) {
  final gd = a['golDeniz'] as Map?;
  if (gd == null) return const [];
  Widget satir(IconData ikon, Color renk, String ad, String alt, double km) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          _Simge(ikon, renk, boy: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ad,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17)),
              Text(alt, style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 13)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${sayi(km, ondalik: km < 10 ? 1 : 0)} km',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
            const Text('kuş uçuşu',
                style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 12)),
          ]),
        ]),
      );
  final l = <Widget>[altBaslik('Göl ve deniz (40 km içinde)')];
  if (gd['hata'] == true) {
    l.add(const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child: Text('Harita verisi alınamadı; yenile ile tekrar dene.',
            style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800))));
    return l;
  }
  final deniz = sayiOku(gd['denizKm']);
  if (deniz != null) l.add(satir(Icons.sailing_rounded, kMavi, 'Deniz', 'En yakın kıyı', deniz));
  for (final g in (gd['goller'] as List? ?? const [])) {
    l.add(satir(Icons.water_rounded, const Color(0xFF3DD6F5), '${g['ad']}', '${g['tur']}',
        sayiOku(g['km']) ?? 0));
  }
  if (deniz == null && (gd['goller'] as List? ?? const []).isEmpty) {
    l.add(const Padding(
        padding: EdgeInsets.only(bottom: 10),
        child: Text('40 km içinde haritada kayıtlı deniz ya da göl yok.',
            style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700))));
  }
  return l;
}

class _OnemliYerlerKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  final VoidCallback? onEkle;
  final void Function(Map)? onSil;
  const _OnemliYerlerKarti({required this.analiz, this.onEkle, this.onSil});

  @override
  Widget build(BuildContext context) {
    final merkezler = (analiz['merkezler'] as List? ?? const []);
    final koyNufus = analiz['koyNufus'] as Map?;
    final ilceNufus = analiz['ilceNufus'] as Map?;
    Widget satir(Map m) {
      final grup = m['grup'];
      final IconData ikon;
      final Color renk;
      switch (grup) {
        case 'koy':
          ikon = Icons.holiday_village_rounded;
          renk = kKehribar;
          break;
        case 'bolge':
          final tur = (m['etiket'] ?? '').toString();
          ikon = tur.startsWith('Turizm')
              ? Icons.hotel_rounded
              : tur.startsWith('Plaj')
              ? Icons.beach_access_rounded
              : tur.startsWith('Havalimanı')
                  ? Icons.flight_rounded
                  : tur.startsWith('Liman')
                      ? Icons.directions_boat_rounded
                      : tur.startsWith('Organize')
                          ? Icons.factory_rounded
                          : Icons.account_balance_rounded;
          renk = tur.startsWith('Turizm') ? kKehribar : kMavi;
          break;
        case 'ozel':
          ikon = Icons.star_rounded;
          renk = kYesil;
          break;
        default:
          ikon = Icons.location_city_rounded;
          renk = kMor;
      }
      Map? nufus;
      if (grup == 'koy') nufus = koyNufus;
      if (grup == 'ilce') nufus = ilceNufus;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(children: [
          _Simge(ikon, renk, boy: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((m['ad'] ?? '').toString(),
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17)),
              Text(
                  nufus == null
                      ? (m['etiket'] ?? '').toString()
                      : '${m['etiket']} · nüfus ${sayi(nufus['nufus'] as num)}${(nufus['yil'] ?? '').toString().isEmpty ? '' : ' (${nufus['yil']})'}'
                          '${(int.tryParse('${nufus['yil'] ?? ''}') ?? 0) < 2025 ? ' · eski veri' : ''}',
                  style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 13)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(m['yolM'] != null ? mesafe(m['yolM']) : mesafe(m['kusM']),
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
            Text(m['yolM'] != null ? 'araçla ${sure(m['dk'])}' : 'kuş uçuşu',
                style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 12)),
          ]),
          if (grup == 'ozel' && onSil != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close_rounded, color: kSoluk, size: 20),
              onPressed: () => onSil!(m),
            ),
        ]),
      );
    }

    List<Map> grup(Set<String> g) =>
        merkezler.where((m) => g.contains(m['grup'])).map((m) => m as Map).toList();
    final yerlesim = grup({'koy', 'ilce', 'il', 'yerlesim'});
    final bolge = grup({'bolge'});
    final ozel = grup({'ozel'});
    Widget altBaslik(String y) => Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Text(y,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kSoluk)),
        );
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.near_me_rounded, kMor, 'Önemli yerlere uzaklık'),
        if (yerlesim.isNotEmpty) ...[altBaslik('Yerleşimler'), ...yerlesim.map(satir)],
        if (bolge.isNotEmpty) ...[
          altBaslik('Bölgede öne çıkanlar (plaj, tarihi yer, ulaşım, sanayi)'),
          ...bolge.map(satir)
        ],
        if (ozel.isNotEmpty) ...[altBaslik('Sorguladığın yerler'), ...ozel.map(satir)],
        ..._golDenizSatirlari(analiz, altBaslik),
        if (koyNufus == null && analiz['bitti'] == true)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Köy nüfusu açık kaynakta bulunamadı.',
                style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800)),
          ),
        const SizedBox(height: 4),
        if (onEkle != null) ...[
          _KucukDugme(
              yazi: 'Uzaklık sorgula (il, ilçe ya da yer)',
              ikon: Icons.add_location_alt_rounded,
              renk: kYesil,
              onTap: onEkle!),
          const SizedBox(height: 8),
        ],
        Text(
          'Sorguladığın yerler yalnızca bu parselde kalır. Araç mesafesi OSRM ile yol ağından hesaplanır. Nüfus kaynağı: ${koyNufus?['kaynak'] ?? ilceNufus?['kaynak'] ?? '—'}; yılı yanında yazar. 2025\'ten eskiyse "eski veri" yazar: TÜİK\'in 31.12.2025 sonuçları henüz bağlanmadı.',
          style: const TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600),
        ),
      ]),
    );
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
  final _fiyat = TextEditingController();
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

  Future<void> _ilSec() => _sec('İl', Tkgm.iller, (s) {
        _il = s;
        _ilce = null;
        _mahalle = null;
      }, sonra: _ilceSec);

  Future<void> _ilceSec() => _sec('İlçe', () => Tkgm.ilceler(_il!.id), (s) {
        _ilce = s;
        _mahalle = null;
      }, sonra: _mahalleSec);

  Future<void> _mahalleSec() => _sec('Mahalle / Köy', () => Tkgm.mahalleler(_ilce!.id), (s) {
        _mahalle = s;
      });

  /// Seçim yapılırsa [sonra] ile bir sonraki liste kendiliğinden açılır (il → ilçe → mahalle/köy).
  Future<void> _sec(String baslik, Future<List<Idari>> Function() getir,
      void Function(Idari) secildi, {Future<void> Function()? sonra}) async {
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
    if (secim == null || !mounted) return;
    setState(() => secildi(secim));
    if (sonra != null) await sonra();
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
    final fiyat = double.tryParse(_fiyat.text.replaceAll('.', '').trim());
    setState(() {
      _yukleniyor = true;
      _durum = 'Tapu Kadastro\'ya soruluyor...';
    });
    try {
      final veri = await Tkgm.parsel(_mahalle!.id, ada, parsel);
      var k = Kayit(_il!.ad, _ilce!.ad, _mahalle!.ad, ada, parsel, veri,
          DateTime.now(),
          fiyat: (fiyat != null && fiyat > 0) ? fiyat : null);
      k = await Gecmis.kaydet(k);
      await _gecmisYukle();
      if (!mounted) return;
      setState(() {
        _yukleniyor = false;
        _durum = null;
      });
      _fiyat.clear();
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => SonucSayfasi(kayit: k)));
      _gecmisYukle();
    } catch (e) {
      setState(() {
        _yukleniyor = false;
        _durum = null;
      });
      _hata(e);
    }
  }

  Future<void> _ayarlar() async {
    final ctrl = TextEditingController(text: await Ayarlar.googleAnahtar() ?? '');
    if (!mounted) return;
    final kaydet = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: kYuzey,
        title: const Text('Ayarlar',
            style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text(
            'Google API anahtarı (eğim için). Boş bırakılırsa ücretsiz Copernicus 90 m verisi kullanılır.',
            style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              hintText: 'AIza...',
              filled: true,
              fillColor: kYuzey2,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none),
            ),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Kaydet')),
        ],
      ),
    );
    if (kaydet == true) {
      await Ayarlar.googleAnahtarYaz(ctrl.text);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Kaydedildi')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          _Simge(Icons.landscape_rounded, kYesil, boy: 38),
          SizedBox(width: 12),
          Text('Tarla Analiz',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -0.4)),
        ]),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_rounded, color: kSoluk),
            onPressed: _ayarlar,
          ),
        ],
      ),
      body: Stack(children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
          children: [
            _Kart(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(children: [
                    _Simge(Icons.travel_explore_rounded, kMavi, boy: 40),
                    SizedBox(width: 12),
                    Text('Parsel sorgula',
                        style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            color: Colors.white)),
                  ]),
                  const SizedBox(height: 14),
                  _SecimSatiri(
                    ikon: Icons.map_rounded,
                    renk: kMavi,
                    etiket: 'İl',
                    deger: _il?.ad,
                    onTap: _yukleniyor
                        ? null
                        : _ilSec,
                  ),
                  _SecimSatiri(
                    ikon: Icons.location_city_rounded,
                    renk: kMor,
                    etiket: 'İlçe',
                    deger: _ilce?.ad,
                    onTap: (_il == null || _yukleniyor)
                        ? null
                        : _ilceSec,
                  ),
                  _SecimSatiri(
                    ikon: Icons.holiday_village_rounded,
                    renk: kKehribar,
                    etiket: 'Mahalle / Köy',
                    deger: _mahalle?.ad,
                    onTap: (_ilce == null || _yukleniyor)
                        ? null
                        : _mahalleSec,
                  ),
                  const SizedBox(height: 6),
                  Row(children: [
                    Expanded(child: _SayiAlani(ctrl: _ada, etiket: 'Ada')),
                    const SizedBox(width: 12),
                    Expanded(
                        child: _SayiAlani(ctrl: _parsel, etiket: 'Parsel')),
                  ]),
                  const SizedBox(height: 12),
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
            if (_gecmis.length >= 2) ...[
              _GradyanDugme(
                yazi: 'Parselleri karşılaştır',
                ikon: Icons.compare_arrows_rounded,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => KarsilastirmaSayfasi(kayitlar: _gecmis))),
              ),
              const SizedBox(height: 22),
            ],
            if (_gecmis.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.only(left: 6, bottom: 10),
                child: Row(children: [
                  _Simge(Icons.history_rounded, kMor, boy: 34),
                  SizedBox(width: 10),
                  Text('Son bakılanlar',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: Colors.white)),
                ]),
              ),
              for (final k in _gecmis)
                _GecmisSatiri(
                  kayit: k,
                  onTap: () async {
                    await Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => SonucSayfasi(kayit: k)));
                    _gecmisYukle();
                  },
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

// ---------------------------------------------------------------- sonuç (tek sayfa)
class SonucSayfasi extends StatefulWidget {
  final Kayit kayit;
  const SonucSayfasi({super.key, required this.kayit});
  @override
  State<SonucSayfasi> createState() => _SonucSayfasiState();
}

class _SonucSayfasiState extends State<SonucSayfasi> {
  /// Detay kartları iki sütun halinde yan yana (sekme yok).
  List<Widget> _sekmeliKartlar(Map<String, dynamic> a, Map<String, dynamic> p) {
    final kartlar = analizSekmeleri(a, onEkle: _yerEkle, onSil: _yerSil).map((s) => s.$4).toList();
    if (kartlar.isEmpty) return const [];
    final sol = <Widget>[], sag = <Widget>[];
    for (var i = 0; i < kartlar.length; i++) {
      (i.isEven ? sol : sag).addAll([kartlar[i], const SizedBox(height: 10)]);
    }
    return [
      if ((a['sit'] as List? ?? const []).isNotEmpty) ...[_SitKarti(analiz: a), const SizedBox(height: 12)],
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: sol)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: sag)),
      ]),
      const SizedBox(height: 2),
    ];
  }


  bool _calisiyor = false;
  String? _durum;
  int _sn = 0;
  Timer? _saat;
  List<Emsal> _emsaller = [];
  final _bolumler = {
    for (final k in ['yol', 'merkez', 'cevre', 'altyapi', 'imar', 'egim', 'fiyat']) k: GlobalKey()
  };

  Kayit get k => widget.kayit;

  @override
  void initState() {
    super.initState();
    _emsalYukle();
    final a = k.analiz;
    if (a == null || a['surum'] != 21 || a['bitti'] != true) _calistir();
  }

  void _git(String bolum) {
    final c = _bolumler[bolum]?.currentContext;
    if (c != null) {
      Scrollable.ensureVisible(c,
          duration: const Duration(milliseconds: 400), curve: Curves.easeOut);
    }
  }

  Future<void> _emsalYukle() async {
    final l = await EmsalDeposu.kiyas(k);
    if (mounted) setState(() => _emsaller = l);
  }

  @override
  void dispose() {
    _saat?.cancel();
    super.dispose();
  }

  Future<void> _calistir() async {
    _saat?.cancel();
    _sn = 0;
    _saat = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _sn++);
    });
    setState(() {
      _calisiyor = true;
      _durum = 'Analiz başlıyor...';
    });
    final anahtar = await Ayarlar.googleAnahtar();
    var ilAdlari = <String>[];
    var ilceAdlari = <String>[];
    try {
      final iller = await Tkgm.iller();
      ilAdlari = iller.map((e) => e.ad).toList();
      final il = iller.where((e) => trKucuk(e.ad) == trKucuk(k.il)).toList();
      if (il.isNotEmpty) {
        ilceAdlari = (await Tkgm.ilceler(il.first.id)).map((e) => e.ad).toList();
      }
    } catch (_) {}
    final ozelYerler = [
      for (final m in (k.analiz?['merkezler'] as List? ?? const []))
        if (m['grup'] == 'ozel') {'ad': m['ad'], 'lat': m['lat'], 'lon': m['lon']}
    ];
    Map<String, dynamic> sonuc;
    try {
      sonuc = await Analiz.calistir(
        rings: halkalar(k.veri['geometry']),
        ilAd: k.il,
        ilceAd: k.ilce,
        mahalleAd: k.mahalle,
        ada: k.ada,
        parselNo: k.parsel,
        ilAdlari: ilAdlari,
        ilceAdlari: ilceAdlari,
        ozelYerler: ozelYerler,
        googleAnahtar: anahtar,
        ara: (p) {
          if (mounted) setState(() => k.analiz = p);
        },
        durum: (s) {
          if (mounted) setState(() => _durum = s);
        },
      );
    } catch (e) {
      sonuc = {
        ...?k.analiz,
        'surum': 16,
        'bitti': true,
        'hatalar': ['Analiz yarıda kaldı: $e'],
      };
    }
    _saat?.cancel();
    k.analiz = sonuc;
    await Gecmis.kaydet(k, basaAl: false);
    if (mounted) {
      setState(() {
        _calisiyor = false;
        _durum = null;
      });
    }
  }

  Future<void> _ac(Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Bağlantı açılamadı')));
    }
  }

  Future<void> _yerEkle() async {
    final c = TextEditingController();
    final ad = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kYuzey,
        title: const Text('Uzaklık sorgula',
            style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('İl, ilçe ya da yer adı yaz. Örnek: İzmir · Kuşadası, Aydın · Pamukkale',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          _DiyalogAlani(ctrl: c, etiket: 'Yer adı'),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Bul')),
        ],
      ),
    );
    if (ad == null || ad.trim().isEmpty) return;
    final rings = halkalar(k.veri['geometry']);
    final tum = rings.expand((r) => r).toList();
    if (tum.isEmpty) return;
    final lat0 = tum.map((e) => e.latitude).reduce((x, y) => x + y) / tum.length;
    final lon0 = tum.map((e) => e.longitude).reduce((x, y) => x + y) / tum.length;
    Map<String, dynamic>? yer;
    try {
      yer = await Analiz.adresBul('${ad.trim()}, Türkiye');
      yer ??= await Analiz.adresBul('${ad.trim()}, ${k.il}');
    } catch (_) {}
    if (yer == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('"${ad.trim()}" bulunamadı')));
      }
      return;
    }
    final kayitli = {'ad': ad.trim(), 'lat': yer['lat'], 'lon': yer['lon']};
    final m = <String, dynamic>{
      ...kayitli,
      'etiket': 'Sorguladığın yer',
      'grup': 'ozel',
      'kusM': const Distance().as(LengthUnit.Meter, LatLng(lat0, lon0),
          LatLng(yer['lat'] as double, yer['lon'] as double)),
    };
    try {
      await Analiz.rotaHesapla(lat0, lon0, [m]);
    } catch (_) {}
    final a = Map<String, dynamic>.from(k.analiz ?? {});
    a['merkezler'] = [...(a['merkezler'] as List? ?? const []), m];
    k.analiz = a;
    await Gecmis.kaydet(k, basaAl: false);
    if (mounted) setState(() {});
  }

  Future<void> _yerSil(Map m) async {
    final a = Map<String, dynamic>.from(k.analiz ?? {});
    a['merkezler'] = (a['merkezler'] as List? ?? const [])
        .where((e) => !(e['grup'] == 'ozel' && e['ad'] == m['ad']))
        .toList();
    k.analiz = a;
    await Gecmis.kaydet(k, basaAl: false);
    if (mounted) setState(() {});
  }

  void _teshisKopyala() {
    final a = k.analiz;
    final rapor = {
      'parsel': '${k.il}/${k.ilce}/${k.mahalle} ${k.ada}/${k.parsel}',
      'nitelik': (k.veri['properties'] is Map) ? k.veri['properties']['nitelik'] : null,
      'erisim': a?['erisim'],
      'merkezler': (a?['merkezler'] as List?)
          ?.map((m) => {'ad': m['ad'], 'etiket': m['etiket'], 'kusM': m['kusM'], 'yolM': m['yolM']})
          .toList(),
      'yapilar': a?['yapilar'],
      'komsular': a?['komsular'],
      'hatalar': a?['hatalar'],
      'sureler': a?['sureler'],
      'teshis': a?['teshis'],
    };
    Clipboard.setData(ClipboardData(text: jsonEncode(rapor)));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Teşhis raporu kopyalandı. Sohbete yapıştırabilirsin.')));
  }

  Future<void> _fiyatGir() async {
    final c = TextEditingController(
        text: k.fiyat == null ? '' : k.fiyat!.toStringAsFixed(0));
    final s = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kYuzey,
        title: const Text('İlan fiyatı (TL)',
            style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
        content: _DiyalogAlani(ctrl: c, etiket: 'Fiyat', sayi: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Kaydet')),
        ],
      ),
    );
    if (s == null) return;
    final v = double.tryParse(s.trim());
    k.fiyat = (v != null && v > 0) ? v : null;
    await Gecmis.kaydet(k, basaAl: false);
    if (mounted) setState(() {});
  }

  Future<void> _emsalEkle() async {
    final mah = TextEditingController(text: k.mahalle);
    final m2 = TextEditingController();
    final fiyat = TextEditingController();
    final not = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kYuzey,
        title: const Text('Emsal ilan ekle',
            style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text(
              'Aynı köy ya da yakın köylerde gördüğün satılık tarla ilanlarını ekle. Kıyas bunlarla yapılır.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            _DiyalogAlani(ctrl: mah, etiket: 'Mahalle / köy'),
            const SizedBox(height: 10),
            _DiyalogAlani(ctrl: m2, etiket: 'Alan (m²)', sayi: true),
            const SizedBox(height: 10),
            _DiyalogAlani(ctrl: fiyat, etiket: 'Fiyat (TL)', sayi: true),
            const SizedBox(height: 10),
            _DiyalogAlani(ctrl: not, etiket: 'Not (ör. yola cepheli, düz)'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ekle')),
        ],
      ),
    );
    if (ok != true) return;
    final a = double.tryParse(m2.text.trim());
    final f = double.tryParse(fiyat.text.trim());
    if (a == null || f == null || a <= 0 || f <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Alan ve fiyatı yazmalısın')));
      }
      return;
    }
    await EmsalDeposu.ekle(Emsal(k.il, k.ilce,
        mah.text.trim().isEmpty ? k.mahalle : mah.text.trim(), a, f, not.text.trim(),
        DateTime.now()));
    await _emsalYukle();
  }

  @override
  Widget build(BuildContext context) {
    final rings = halkalar(k.veri['geometry']);
    final p = Map<String, dynamic>.from(k.veri['properties'] ?? {});
    final a = k.analiz;
    final tum = rings.expand((r) => r).toList();
    LatLng? merkez;
    if (tum.isNotEmpty) {
      merkez = LatLng(tum.map((e) => e.latitude).reduce((x, y) => x + y) / tum.length,
          tum.map((e) => e.longitude).reduce((x, y) => x + y) / tum.length);
    }
    final mk = merkez;
    const bosluk = SizedBox(height: 12);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 70,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${k.ada}/${k.parsel}',
              style: const TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w900, color: Colors.white)),
          Text('${k.mahalle} · ${k.ilce} / ${k.il}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kSoluk)),
        ]),
        actions: [
          IconButton(
            tooltip: 'Analizi yenile',
            icon: _calisiyor
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 3, color: kYesil))
                : const Icon(Icons.refresh_rounded, color: Colors.white),
            onPressed: _calisiyor ? null : _calistir,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 48),
        children: [
          _Harita(rings: rings, yukseklik: 280, ekler: a == null ? const [] : _katmanlar(a)),
          bosluk,
          if (mk != null)
            Row(children: [
              Expanded(
                child: _KucukDugme(
                  yazi: 'Google Haritalar',
                  ikon: Icons.navigation_rounded,
                  renk: kMavi,
                  onTap: () => _ac(Uri.parse(
                      'https://www.google.com/maps/search/?api=1&query=${mk.latitude},${mk.longitude}')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _KucukDugme(
                  yazi: 'Google Earth',
                  ikon: Icons.public_rounded,
                  renk: kYesil,
                  onTap: () => _ac(Uri.parse(
                      'https://earth.google.com/web/@${mk.latitude},${mk.longitude},300a,900d,35y,0h,45t,0r')),
                ),
              ),
            ]),
          bosluk,
          if (_calisiyor) ...[_IlerlemeKarti(durum: '${_durum ?? 'Analiz ediliyor...'}  ($_sn sn)'), bosluk],
          _BilgiListesi(kayit: k, p: p, analiz: a, onSorgula: _yerEkle, onSil: _yerSil),
          bosluk,
          _KucukDugme(
            yazi: 'WhatsApp\'tan gönder',
            ikon: Icons.send_rounded,
            renk: kYesil,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => RaporSayfasi(
                    kayit: k,
                    rings: rings,
                    ekler: a == null ? const [] : _katmanlar(a)))),
          ),
          bosluk,
          if (a?['sureler'] is Map && (a!['sureler'] as Map)['toplam'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('Analiz süresi: ${(a['sureler'] as Map)['toplam']} sn',
                  style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w800)),
            ),
          _KucukDugme(
            yazi: 'Teşhis raporunu kopyala',
            ikon: Icons.bug_report_rounded,
            renk: kKehribar,
            onTap: _teshisKopyala,
          ),
          const SizedBox(height: 16),
          const Text(
            'Kaynaklar: Tapu ve Kadastro (parsel ve koordinat sorgusu), OpenStreetMap katkıcıları (yollar, yerleşimler, yapılar, tesisler), Nominatim (adres), OSRM (araçla mesafe), Google / OpenTopoData (yükseklik).',
            style: TextStyle(fontSize: 13, color: kSoluk, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  List<Widget> _katmanlar(Map<String, dynamic> a) {
    const yesil = Color(0xFF2EE6A6);
    const turuncu = Color(0xFFFF9F43);
    LatLng ll(dynamic p) => LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble());
    LatLng orta(List<LatLng> l) => LatLng(
        l.map((e) => e.latitude).reduce((x, y) => x + y) / l.length,
        l.map((e) => e.longitude).reduce((x, y) => x + y) / l.length);
    Marker etiket(LatLng p, String yazi, Color renk) => Marker(
          point: p,
          width: 175,
          height: 26,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: renk.withValues(alpha: 0.9)),
              ),
              child: Text(yazi,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: renk, fontWeight: FontWeight.w900, fontSize: 11)),
            ),
          ),
        );
    final komsular = (a['komsular'] as List? ?? const []);
    final yollar = (a['yollar'] as List? ?? const []);
    final kenarlar = (a['kenarlar'] as List? ?? const []);
    final komsuCizgi = <Polyline>[];
    final yolCizgi = <Polyline>[];
    final etiketler = <Marker>[];
    for (final kp in komsular) {
      final c = kp['cizgi'];
      if (c is! List || c.length < 3) continue;
      final pts = [for (final p in c) ll(p)];
      final nit = '${kp['nitelik'] ?? ''}'.trim();
      if (yolNiteligi(nit)) {
        yolCizgi.add(Polyline(points: pts, color: yesil, strokeWidth: 4));
        etiketler.add(etiket(orta(pts), 'Kadastro yolu', yesil));
      } else {
        komsuCizgi.add(Polyline(points: pts, color: Colors.white70, strokeWidth: 1.5));
        if (nit.isNotEmpty) {
          final ap = '${kp['adaParsel'] ?? ''}'.trim();
          etiketler.add(etiket(orta(pts), ap.isEmpty ? nit : '$nit · $ap', Colors.white));
        }
      }
    }
    var oncekiBos = false;
    for (final kn in kenarlar) {
      final c = kn['cizgi'];
      if (kn['durum'] != 'bos' || kn['dere'] == true || kn['yolParsel'] == true || c is! List || c.length < 2) {
        oncekiBos = false;
        continue;
      }
      final pts = [for (final p in c) ll(p)];
      yolCizgi.add(Polyline(points: pts, color: yesil, strokeWidth: 6));
      if (!oncekiBos) etiketler.add(etiket(orta(pts), 'Kadastro yolu', yesil));
      oncekiBos = true;
    }
    for (final y in yollar) {
      final c = y['cizgi'];
      if (c is! List || c.length < 2 || y['kadastro'] == null) continue;
      final pts = [for (final p in c) ll(p)];
      final kad = y['kadastro'] == true;
      yolCizgi.add(Polyline(points: pts, color: kad ? yesil : turuncu, strokeWidth: 4));
      etiketler.add(etiket(pts[pts.length ~/ 2], kad ? 'Kadastro yolu' : 'Toprak yol (tapuda yol değil)',
          kad ? yesil : turuncu));
    }
    return [
      PolylineLayer(polylines: komsuCizgi),
      PolylineLayer(polylines: yolCizgi),
      MarkerLayer(markers: etiketler),
    ];
  }
}

/// Analiz kartları, mantıklı sırayla ve her bilgi tek yerde. Rapor görselinde her grup bir sayfa olur.
/// Sonuç ekranındaki sekmeler: (ad, simge, renk, kart). Yalnızca bilgisi olanlar.
List<(String, IconData, Color, Widget)> analizSekmeleri(Map<String, dynamic> a,
    {VoidCallback? onEkle, void Function(Map)? onSil}) {
  return [
    if (_erisimVeriVar(a)) ('Yol cephesi', Icons.signpost_rounded, kYesil, _ErisimKarti(analiz: a)),
    if (a['merkezler'] != null)
      ('Yakın yerler', Icons.near_me_rounded, kMor, _OnemliYerlerKarti(analiz: a, onEkle: onEkle, onSil: onSil)),
    if (_degerVar(a)) ('Projeler', Icons.trending_up_rounded, kYesil, _DegerKarti(analiz: a)),
    if (_altyapiVar(a)) ('Altyapı', Icons.bolt_rounded, kKehribar, _AltyapiKarti(analiz: a)),
    if ((a['yollar'] as List? ?? const []).isNotEmpty)
      ('Yollar', Icons.route_rounded, kMavi, _YollarKarti(analiz: a)),
    if (_tesisVar(a)) ('Çevre', Icons.factory_rounded, kMor, _TesislerKarti(analiz: a)),
  ];
}

List<List<Widget>> analizKartGruplari(Map<String, dynamic> a, Kayit k, Map<String, dynamic> p,
    {VoidCallback? onEkle, void Function(Map)? onSil}) {
  final g = <List<Widget>>[
    [
      if ((a['sit'] as List? ?? const []).isNotEmpty) _SitKarti(analiz: a),
      if (_erisimVeriVar(a)) _ErisimKarti(analiz: a),
      if ((a['yollar'] as List? ?? const []).isNotEmpty) _YollarKarti(analiz: a),
    ],
    [if (_degerVar(a)) _DegerKarti(analiz: a)],
    [
      if (a['merkezler'] != null) _OnemliYerlerKarti(analiz: a, onEkle: onEkle, onSil: onSil),
    ],
    [
      if (_altyapiVar(a)) _AltyapiKarti(analiz: a),
      if (_tesisVar(a)) _TesislerKarti(analiz: a),
    ],
  ];
  return g.where((x) => x.isNotEmpty).toList();
}

class _DegerKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _DegerKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final d = analiz['deger'] as Map? ?? const {};
    final projeler = (d['projeler'] as List? ?? const []);
    final tesisler = (d['tesisler'] as List? ?? const []);
    Widget satir(Map x, bool proje) {
      final durum = '${x['durum']}';
      final renk = durum == 'Yapımda' ? kYesil : (durum == 'Planlı' ? kKehribar : kMavi);
      final tur = '${x['tur']}';
      final ikon = tur.contains('demiryolu') || tur.contains('istasyon')
          ? Icons.train_rounded
          : tur.contains('kavşak') || tur.contains('yol')
              ? Icons.add_road_rounded
              : tur.contains('baraj') || tur.contains('gölet')
                  ? Icons.water_rounded
                  : tur.contains('sanayi')
                      ? Icons.factory_rounded
                      : tur.contains('konut')
                          ? Icons.apartment_rounded
                          : tur.contains('niversite')
                              ? Icons.school_rounded
                              : tur.contains('astane')
                                  ? Icons.local_hospital_rounded
                                  : Icons.construction_rounded;
      final ad = '${x['ad'] ?? ''}';
      final km = sayiOku(x['km']) ?? 0;
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Simge(ikon, renk, boy: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ad.isEmpty ? tur : '$tur · $ad',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
              if ('${x['etki'] ?? ''}'.isNotEmpty) Text('${x['etki']}',
                  style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 13)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${sayi(km, ondalik: km < 10 ? 1 : 0)} km',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
            Text(durum, style: TextStyle(color: renk, fontWeight: FontWeight.w900, fontSize: 12.5)),
          ]),
        ]),
      );
    }

    const alt = TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kSoluk);
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.trending_up_rounded, kYesil, 'Değeri etkileyebilecek projeler'),
        if (d['hata'] == true)
          const Text('Harita verisi alınamadı; yenile ile tekrar dene.',
              style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800))
        else ...[
          if (projeler.isNotEmpty)
            const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('Yapımı süren ve planlanan (25 km)', style: alt)),
          for (final x in projeler) satir(x as Map, true),
          if (tesisler.isNotEmpty) ...[
            const Padding(
                padding: EdgeInsets.only(top: 4, bottom: 8),
                child: Text('Değeri destekleyen yakın tesisler', style: alt)),
            for (final x in tesisler) satir(x as Map, false),
          ],
        ],
        const Text(
            'Mesafeler kuş uçuşu. Kaynak: OpenStreetMap; haritaya işlenmemiş projeler görünmez. Yorumlar genel değerlendirmedir. Kesin bilgi için Karayolları, DSİ, belediye meclis kararları ve e-Plan\'a bak.',
            style: TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _SitKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _SitKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.account_balance_rounded, kKirmizi, 'SİT / KORUMA ALANI'),
        for (final x in (analiz['sit'] as List? ?? const []))
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
                (x['ad'] ?? '').toString().isEmpty ? '${x['tur']}' : '${x['ad']} · ${x['tur']}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: kKirmizi)),
          ),
        const Text('Haritada parsel bu sınırın içinde görünüyor. e-Plan\'dan ve tapu beyanlarından doğrula.',
            style: TextStyle(fontSize: 13, color: kSoluk, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

bool _degerVar(Map a) {
  final d = a['deger'] as Map?;
  if (d == null || d['hata'] == true) return false;
  return (d['projeler'] as List? ?? const []).isNotEmpty || (d['tesisler'] as List? ?? const []).isNotEmpty;
}

bool _erisimVeriVar(Map a) {
  final e = a['erisim'] as Map?;
  return e != null && e['durum'] != null && e['durum'] != 'bekliyor';
}

bool _altyapiVar(Map a) =>
    !osmYok(a) &&
    ((a['altyapi'] as List? ?? const []).isNotEmpty || (a['sular'] as List? ?? const []).isNotEmpty);

bool _tesisVar(Map a) =>
    !osmYok(a) &&
    ((a['cevre'] as List? ?? const []).isNotEmpty || a['orman'] != null || a['demiryolu'] != null);

String erisimYazisi(Map? e) {
  switch (e?['durum']) {
    case 'kadastro':
      return 'Var · kadastro yoluna cephesi var (${mesafe(e!['cepheM'])} kenar)';
    case 'fiili':
      return 'Fiili yolla · yol başkasının parselinden geçiyor';
    case 'yok':
      return 'Tapuya göre kadastro yoluna cephesi yok';
    case 'bilinmiyor':
      return 'Kontrol edilemedi (Tapu Kadastro net yanıt vermedi)';
    case 'bekliyor':
      return 'Tapu Kadastro\'ya soruluyor...';
  }
  return '—';
}

// ---------------------------------------------------------------- tek liste: tüm bilgiler bir arada
class _BilgiListesi extends StatelessWidget {
  final Kayit kayit;
  final Map<String, dynamic> p;
  final Map<String, dynamic>? analiz;
  final VoidCallback? onSorgula;
  final void Function(Map)? onSil;
  const _BilgiListesi(
      {required this.kayit, required this.p, required this.analiz, this.onSorgula, this.onSil});

  static Widget _bolum(String ad) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 4),
        child: Row(children: [
          Text(ad.toUpperCase(),
              style: const TextStyle(
                  color: kKehribar, fontSize: 12.5, fontWeight: FontWeight.w900, letterSpacing: 1.6)),
          const SizedBox(width: 10),
          const Expanded(child: Divider(color: kKenar, thickness: 1)),
        ]),
      );

  static Widget _satir(IconData ikon, Color renk, String baslik, String deger,
          {Color degerRenk = Colors.white, Widget? sag, String? not}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Simge(ikon, renk, boy: 26),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(TextSpan(children: [
                TextSpan(
                    text: '$baslik  ',
                    style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w800, fontSize: 14.5)),
                TextSpan(
                    text: deger,
                    style: TextStyle(color: degerRenk, fontWeight: FontWeight.w900, fontSize: 15.5)),
              ])),
              if (not != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(not,
                      style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w600, fontSize: 12.5)),
                ),
            ]),
          ),
          if (sag != null) sag,
        ]),
      );

  static String _km(dynamic v) {
    final k = sayiOku(v) ?? 0;
    return '${sayi(k, ondalik: k < 10 ? 1 : 0)} km';
  }

  @override
  Widget build(BuildContext context) {
    final a = analiz ?? const <String, dynamic>{};
    final bitti = a['bitti'] == true;
    final al = kayit.alan;
    final c = <Widget>[];

    // ---------------- sit uyarısı en üstte
    for (final x in (a['sit'] as List? ?? const [])) {
      final ad = '${x['ad'] ?? ''}';
      c.add(_satir(Icons.account_balance_rounded, kKirmizi, 'SİT / KORUMA ALANI',
          ad.isEmpty ? '${x['tur']}' : '$ad · ${x['tur']}',
          degerRenk: kKirmizi, not: 'e-Plan ve tapu beyanından doğrula.'));
    }

    // ---------------- parsel
    c.add(_bolum('Parsel'));
    final nitelik = '${p['nitelik'] ?? ''}'.trim();
    final mevki = '${p['mevkii'] ?? p['mevki'] ?? p['Mevkii'] ?? ''}'.trim();
    if (al != null) {
      c.add(_satir(Icons.straighten_rounded, kYesil, 'Alan',
          '${sayi(al)} m² · ${sayi(al / 1000, ondalik: 2)} dönüm${nitelik.isEmpty ? '' : ' · $nitelik'}'));
    }
    if (mevki.isNotEmpty) c.add(_satir(Icons.place_rounded, kMor, 'Mevki', mevki));
    final g = a['egim'] as Map?;
    final ey = sayiOku(g?['yuzde']);
    if (ey != null) {
      c.add(_satir(Icons.terrain_rounded, egimRenk(ey), 'Eğim',
          '%${ey.round()}${g?['tahmini'] == true ? ' (tahmini)' : ''}', degerRenk: egimRenk(ey)));
    } else if (!bitti) {
      c.add(_satir(Icons.terrain_rounded, kSoluk, 'Eğim', 'ölçülüyor...', degerRenk: kSoluk));
    }
    final e = a['erisim'] as Map?;
    if (al != null && al >= 5000 && e?['durum'] == 'kadastro') {
      final hak = al * 0.05 < 250 ? al * 0.05 : 250.0;
      final cephe = sayiOku(e?['cepheM']) ?? 0;
      c.add(_satir(Icons.house_rounded, kYesil, 'Bağ evi şartı',
          'alan 5.000 m² üstü ve kadastro yolu cephesi var · yönetmeliğe göre en çok ${sayi(hak)} m²',
          not: 'İzin belediye ve Tarım Müdürlüğü kararına bağlıdır.${cephe < 25 ? ' Cephe 25 m altında.' : ''}'));
    }
    if (al != null) {
      for (final s in const [(20000.0, 'tarla ise'), (5000.0, 'bağ/bahçe ise'), (3000.0, 'sera ise')]) {
        final parca = (al / s.$1).floor();
        if (parca >= 2) {
          c.add(_satir(Icons.grid_view_rounded, kYesil, 'Bölünebilir', '${s.$2} en çok $parca parça'));
          break;
        }
      }
    }

    final izinli = imarIzinliYerler(a);
    if (izinli.isNotEmpty) {
      c.add(_bolum('İmar izinli yerler (tapu niteliği)'));
      for (final x in izinli) {
        c.add(_satir(Icons.home_work_rounded, x.$1 <= 100 ? kYesil : (x.$1 <= 300 ? kKehribar : kMor),
            x.$2, '${mesafe(x.$1)}${x.$3.isEmpty ? '' : ' · ${x.$3}'}'));
      }
    } else if (bitti) {
      c.add(_satir(Icons.home_work_rounded, kSoluk, 'İmar izinli yer',
          'yakın çevrede tapuda arsa / yapı nitelikli parsel bulunamadı', degerRenk: kSoluk));
    }

    // ---------------- ulaşım
    final ulasim = <Widget>[];
    if (e?['durum'] == 'kadastro') {
      ulasim.add(_satir(Icons.signpost_rounded, kYesil, 'Kadastro yoluna cephe',
          '${(sayiOku(e!['cepheM']) ?? 0).round()} metre', degerRenk: kYesil));
    } else if (e?['kadastroYolM'] != null) {
      ulasim.add(_satir(Icons.signpost_rounded, kKehribar, 'En yakın kadastro yolu',
          '${mesafe(e!['kadastroYolM'])}${e['kadastroYolTur'] == null ? '' : ' · ${e['kadastroYolTur']}'}'));
    } else if (!bitti) {
      ulasim.add(_satir(Icons.signpost_rounded, kSoluk, 'Kadastro yolu', 'aranıyor...', degerRenk: kSoluk));
    }
    final asf = e?['asfalt'] as Map?;
    if (asf != null) {
      ulasim.add(_satir(Icons.add_road_rounded, kMavi, 'Asfalt yol',
          '${mesafe(asf['m'])} · ${asf['tur']}${'${asf['ad'] ?? ''}'.isEmpty ? '' : ' (${asf['ad']})'}'));
    }
    final ana = a['anaYol'] as Map?;
    if (ana != null && (asf == null || (ana['m'] as num) > (asf['m'] as num) + 50)) {
      ulasim.add(_satir(Icons.alt_route_rounded, kMavi, 'Ana yol',
          '${mesafe(ana['m'])} · ${ana['tur']}${'${ana['ad'] ?? ''}'.isEmpty ? '' : ' (${ana['ad']})'}'));
    }
    for (final y in (a['yollar'] as List? ?? const []).take(3)) {
      final kad = y['kadastro'];
      final durum = kad == true
          ? 'kadastro yolu'
          : kad == false
              ? 'başka parselin içinden geçiyor'
              : 'tapu durumu bilinmiyor';
      ulasim.add(_satir(Icons.route_rounded, kad == true ? kYesil : (kad == false ? kKehribar : kSoluk),
          '${y['tur']}${'${y['ad'] ?? ''}'.isEmpty ? '' : ' (${y['ad']})'}', '${mesafe(y['m'])} · $durum'));
    }
    if (ulasim.isNotEmpty) c..add(_bolum('Ulaşım'))..addAll(ulasim);

    // ---------------- konum
    final konum = <Widget>[];
    Map? nufusOf(String grup) => grup == 'koy'
        ? a['koyNufus'] as Map?
        : grup == 'ilce'
            ? a['ilceNufus'] as Map?
            : null;
    for (final m in (a['merkezler'] as List? ?? const [])) {
      final grup = '${m['grup']}';
      final n = nufusOf(grup);
      final uz = m['yolM'] != null
          ? '${mesafe(m['yolM'])} (araçla ${sure(m['dk'])})'
          : '${mesafe(m['kusM'])} kuş uçuşu';
      final yil = int.tryParse('${n?['yil'] ?? ''}');
      final nufus = n == null ? '' : ' · nüfus ${sayi(n['nufus'] as num)}${yil == null ? '' : ' ($yil${yil < 2025 ? ', eski veri' : ''})'}';
      konum.add(_satir(
        grup == 'koy'
            ? Icons.holiday_village_rounded
            : grup == 'ozel'
                ? Icons.star_rounded
                : grup == 'bolge'
                    ? Icons.place_rounded
                    : Icons.location_city_rounded,
        grup == 'ozel' ? kYesil : (grup == 'koy' ? kKehribar : kMor),
        '${m['ad']}',
        '$uz$nufus',
        sag: grup == 'ozel' && onSil != null
            ? GestureDetector(
                onTap: () => onSil!(m as Map),
                child: const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(Icons.close_rounded, color: kSoluk, size: 20),
                ))
            : null,
      ));
    }
    final gd = a['golDeniz'] as Map?;
    if (sayiOku(gd?['denizKm']) != null) {
      konum.add(_satir(Icons.sailing_rounded, kMavi, 'Deniz', '${_km(gd!['denizKm'])} kuş uçuşu'));
    }
    for (final gl in (gd?['goller'] as List? ?? const [])) {
      konum.add(_satir(Icons.water_rounded, const Color(0xFF3DD6F5), '${gl['ad']}',
          '${_km(gl['km'])} kuş uçuşu${golAdiTuruIceriyor(gl) ? '' : ' · ${gl['tur']}'}'));
    }
    if (konum.isNotEmpty || onSorgula != null) {
      c.add(_bolum('Konum ve uzaklıklar'));
      c.addAll(konum);
      if (onSorgula != null && bitti) {
        c.add(Padding(
          padding: const EdgeInsets.only(top: 6),
          child: _KucukDugme(
              yazi: 'Uzaklık sorgula (il, ilçe ya da yer)',
              ikon: Icons.add_location_alt_rounded,
              renk: kYesil,
              onTap: onSorgula!),
        ));
      }
    }

    // ---------------- altyapı ve su
    final alt = <Widget>[];
    if (!osmYok(a)) {
      const renkler = {'elektrik': kKehribar, 'su': kMavi, 'gaz': kKirmizi, 'iletisim': kMor};
      const ikonlar = {
        'elektrik': Icons.electric_bolt_rounded,
        'su': Icons.water_drop_rounded,
        'gaz': Icons.local_fire_department_rounded,
        'iletisim': Icons.cell_tower_rounded,
      };
      for (final w in (a['altyapi'] as List? ?? const [])) {
        final grup = '${w['grup']}';
        alt.add(_satir(ikonlar[grup] ?? Icons.plumbing_rounded, renkler[grup] ?? kSoluk, '${w['tur']}',
            '${mesafe(w['m'])}${'${w['ad'] ?? ''}'.isEmpty ? '' : ' · ${w['ad']}'}'));
      }
      for (final w in (a['sular'] as List? ?? const [])) {
        alt.add(_satir(Icons.water_rounded, const Color(0xFF3DD6F5), 'Dere / çay', suYazisi(w as Map)));
      }
    }
    if (alt.isNotEmpty) c..add(_bolum('Altyapı ve su'))..addAll(alt);

    // ---------------- çevre (3 km)
    final cevre = <Widget>[];
    if (a['orman'] != null) cevre.add(_satir(Icons.forest_rounded, kYesil, 'Orman alanı', mesafe(a['orman'])));
    if (a['demiryolu'] != null) cevre.add(_satir(Icons.train_rounded, kSoluk, 'Demiryolu', mesafe(a['demiryolu'])));
    for (final x in (a['cevre'] as List? ?? const [])) {
      cevre.add(_satir(Icons.factory_rounded, kMor,
          '${x['tur']}', '${mesafe(x['m'])}${'${x['ad'] ?? ''}'.isEmpty ? '' : ' · ${x['ad']}'}'));
    }
    if (cevre.isNotEmpty) c..add(_bolum('Çevre (3 km)'))..addAll(cevre);

    // ---------------- projeler
    final d = a['deger'] as Map?;
    final proje = <Widget>[];
    for (final x in [...(d?['projeler'] as List? ?? const []), ...(d?['tesisler'] as List? ?? const [])]) {
      final durum = '${x['durum']}';
      final renk = durum == 'Yapımda' ? kYesil : (durum == 'Planlı' ? kKehribar : kMavi);
      final ad = '${x['ad'] ?? ''}';
      proje.add(_satir(Icons.trending_up_rounded, renk, '${x['tur']}${ad.isEmpty ? '' : ' ($ad)'}',
          '${_km(x['km'])} · $durum'));
    }
    if (proje.isNotEmpty) c..add(_bolum('Yakındaki projeler ve tesisler'))..addAll(proje);

    c.add(const Padding(
      padding: EdgeInsets.only(top: 12),
      child: Text(
          'Kaynak: Tapu Kadastro, OpenStreetMap, Wikidata. Mesafeler parsel sınırından. Haritaya işlenmemiş şeyler görünmez.',
          style: TextStyle(fontSize: 12, color: kSoluk, fontWeight: FontWeight.w600)),
    ));
    return _Kart(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: c));
  }
}

class _ParselKutusu extends StatelessWidget {
  final Kayit kayit;
  final Map<String, dynamic> p;
  final Map<String, dynamic>? analiz;
  const _ParselKutusu({required this.kayit, required this.p, required this.analiz});
  @override
  Widget build(BuildContext context) {
    final alan = kayit.alan;
    final nitelik = '${p['nitelik'] ?? ''}'.trim();
    final mevki = '${p['mevkii'] ?? p['mevki'] ?? p['Mevkii'] ?? ''}'.trim();
    Widget hucre(String baslik, String deger, {Color renk = Colors.white}) =>
        _Hucre(baslik, deger, renk, genis: deger.length > 24);
    return LayoutBuilder(
      builder: (context, kutu) {
        final ikili = (kutu.maxWidth - 10) / 2;
        final hepsi = [
        hucre('Ada / Parsel', '${kayit.ada} / ${kayit.parsel}'),
        hucre('Yer', '${kayit.mahalle} · ${kayit.ilce} / ${kayit.il}'),
        if (alan != null)
          hucre('Tapu alanı', '${sayi(alan)} m²  (${sayi(alan / 1000, ondalik: 2)} dönüm)',
              renk: kYesil),
        if (nitelik.isNotEmpty) hucre('Nitelik', nitelik),
        if (mevki.isNotEmpty) hucre('Mevki', mevki),
        ..._ekSatirlar(hucre),
        ];
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final w in hepsi)
            SizedBox(width: (w is _Hucre && !w.genis) ? ikili : kutu.maxWidth, child: w),
        ]);
      },
    );
  }

  List<Widget> _ekSatirlar(Widget Function(String, String, {Color renk}) hucre) {
    final a = analiz;
    if (a == null) return const [];
    final l = <Widget>[];
    final bitti = a['bitti'] == true;
    // eğim: yalnızca yüzde
    final g = a['egim'] as Map?;
    final ey = sayiOku(g?['yuzde']);
    if (ey != null) {
      l.add(hucre('Eğim', '%${ey.round()}${g?['tahmini'] == true ? ' (tahmini)' : ''}', renk: egimRenk(ey)));
    } else if (!bitti) {
      l.add(hucre('Eğim', 'ölçülüyor...', renk: kSoluk));
    }
    // köy içi / civarı
    final yk = koyYakinligi(a);
    if (yk != null) {
      final kd = koyDurumuMesafe(yk.$1);
      l.add(hucre('Köy durumu',
          yk.$1 < 1 ? kd.$1 : '${kd.$1}\n${mesafe(yk.$1)} (${yk.$2})',
          renk: kd.$2));
      if (yk.$1 <= 300) {
        l.add(const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(
              'Valilik köy yerleşik alanı sınırını belirlemişse, en dış evlerden 100 m (il kararıyla 300 m) içinde ruhsatsız ev yapılabilir (İmar Kanunu m.27). Sınırı il özel idaresinden sor.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 12.5)),
        ));
      }
    } else if (!bitti) {
      l.add(hucre('Köy durumu', 'ölçülüyor...', renk: kSoluk));
    }
    // bağ evi: yalnızca şartlar uygunsa
    final al = kayit.alan;
    final e = a['erisim'] as Map?;
    if (al != null && al >= 5000 && e?['durum'] == 'kadastro') {
      final hak = al * 0.05 < 250 ? al * 0.05 : 250.0;
      final cephe = sayiOku(e?['cepheM']) ?? 0;
      l.add(hucre('Bağ evi',
          'Yapılabilir · en çok ${sayi(hak)} m², 6,50 m${cephe < 25 ? ' (cephe 25 m altı, belediyeye sor)' : ''}',
          renk: kYesil));
    }
    // bölünme: yalnızca bölünebiliyorsa
    if (al != null) {
      for (final s in const [
        (20000.0, 'tarla ise'),
        (5000.0, 'bağ/bahçe ise'),
        (3000.0, 'sera ise'),
      ]) {
        final parca = (al / s.$1).floor();
        if (parca >= 2) {
          l.add(hucre('Bölünebilir', '${s.$2} en çok $parca parça', renk: kYesil));
          break;
        }
      }
    }
    return l;
  }
}

/// Parsel bilgisi kutucuğu (iki sütunlu düzen; uzun bilgi tam genişlik).
class _Hucre extends StatelessWidget {
  final String baslik, deger;
  final Color renk;
  final bool genis;
  const _Hucre(this.baslik, this.deger, this.renk, {this.genis = false});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            renk == Colors.white ? const Color(0xFF1C2244) : renk.withValues(alpha: 0.18),
            const Color(0xFF10142A),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
            color: renk == Colors.white ? kKenar : renk.withValues(alpha: 0.5), width: 1.2),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(baslik, style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w800, fontSize: 13)),
        const SizedBox(height: 3),
        Text(deger, style: TextStyle(color: renk, fontWeight: FontWeight.w900, fontSize: 17, height: 1.2)),
      ]),
    );
  }
}

class _OlcumKarti extends StatelessWidget {
  final Map<String, dynamic>? analiz;
  const _OlcumKarti({required this.analiz});

  @override
  Widget build(BuildContext context) {
    final a = analiz;
    if (a == null) return const SizedBox.shrink();
    final bitti = a['bitti'] == true;
    final e = a['erisim'] as Map?;
    Map? merkez(String grup) {
      for (final m in (a['merkezler'] as List? ?? const [])) {
        if (m['grup'] == grup) return m as Map;
      }
      return null;
    }

    String uzaklik(Map m) => m['yolM'] != null
        ? '${mesafe(m['yolM'])} yol (${sure(m['dk'])})'
        : '${mesafe(m['kusM'])} kuş uçuşu';
    String? nufus(Map? n) {
      if (n == null) return null;
      final yil = (n['yil'] ?? '').toString();
      return 'nüfus ${sayi(n['nufus'] as num)}${yil.isEmpty ? '' : ' ($yil)'}';
    }

    final satirlar = <Widget>[];
    void ekle(IconData ikon, Color renk, String baslik, String yazi) => satirlar
        .add(_RenkliSatir(ikon: ikon, renk: renk, baslik: baslik, yazi: yazi));

    for (final x in (a['sit'] as List? ?? const [])) {
      final ad = (x['ad'] ?? '').toString();
      ekle(Icons.account_balance_rounded, kKirmizi, 'SİT / KORUMA ALANI İÇİNDE',
          ad.isEmpty ? '${x['tur']}' : '$ad · ${x['tur']}');
    }
    // kadastro yolu
    if (e?['durum'] == 'kadastro') {
      ekle(Icons.signpost_rounded, const Color(0xFF2EE6A6), 'Kadastro yoluna cephe',
          '${(sayiOku(e!['cepheM']) ?? 0).round()} metre cephe var (tapuya göre)');
    } else if (e?['durum'] == 'fiili' || e?['durum'] == 'yok') {
      ekle(Icons.signpost_rounded, kKirmizi, 'Kadastro yoluna cephe',
          '0 metre · cephe yok${e?['kadastroYolM'] != null ? ' (kadastro yol ${mesafe(e!['kadastroYolM'])} uzakta)' : ''}');
    } else if (e?['kadastroYolM'] != null) {
      ekle(Icons.signpost_rounded, const Color(0xFF2EE6A6), 'Kadastro yolu',
          'Kadastro yola ${mesafe(e!['kadastroYolM'])}');
    }
    final ana = a['anaYol'] as Map?;
    if (ana != null) {
      final ad = (ana['ad'] ?? '').toString();
      ekle(Icons.add_road_rounded, kMavi, 'Ana yola',
          '${mesafe(ana['m'])} · ${ana['tur']}${ad.isEmpty ? '' : ' ($ad)'}');
    }
    final asf = e?['asfalt'] as Map?;
    if (asf != null && (ana == null || (asf['m'] as num) < (ana['m'] as num) - 50)) {
      ekle(Icons.route_rounded, kMavi, 'Asfalt yola', '${mesafe(asf['m'])} · ${asf['tur']}');
    }
    final koy = merkez('koy');
    if (koy != null) {
      final n = nufus(a['koyNufus'] as Map?);
      ekle(Icons.holiday_village_rounded, kMor, 'Köye (${koy['ad']})',
          '${uzaklik(koy)}${n == null ? '' : ' · $n'}');
    }
    final ky = a['koyYerlesim'] as Map?;
    if (ky != null && (ky['m'] != null || ky['tur'] == 'icinde')) {
      final kd = koyDurumu(ky);
      ekle(Icons.cottage_rounded, kd.$2, 'Köy içi / köy civarı', '${kd.$1} · ${koyYerlesimYazisi(ky)}');
    }
    final ilce = merkez('ilce');
    if (ilce != null) {
      final n = nufus(a['ilceNufus'] as Map?);
      ekle(Icons.location_city_rounded, kMor, 'İlçe merkezine (${ilce['ad']})',
          '${uzaklik(ilce)}${n == null ? '' : ' · $n'}');
    }
    // imar: tapuda "Arsa" nitelikli en yakın parsel
    final arsalar = (a['komsular'] as List? ?? const [])
        .where((k) => RegExp(r'(^|[^a-zçğıöşü])arsa').hasMatch(trKucuk('${k['nitelik'] ?? ''}')))
        .toList()
      ..sort((x, y) => (x['m'] as num).compareTo(y['m'] as num));
    if (arsalar.isNotEmpty && (arsalar.first['m'] as num) <= 1000) {
      ekle(Icons.home_work_rounded, kYesil, 'İmara (tapuda arsa parsel)',
          '${mesafe(arsalar.first['m'])} · ${arsalar.first['adaParsel']}');
    }
    // altyapı ve dere: yalnızca 1 km içindeyse
    const yakin = 1000;
    if (!osmYok(a)) {
      final alt = (a['altyapi'] as List? ?? const []);
      for (final g in const [
        ('elektrik', 'Elektrik', Icons.electric_bolt_rounded, kKehribar),
        ('su', 'Su', Icons.water_drop_rounded, kMavi),
        ('gaz', 'Doğalgaz', Icons.local_fire_department_rounded, kKirmizi),
      ]) {
        final l = alt.where((w) => w['grup'] == g.$1 && (w['m'] as num) <= yakin).toList();
        if (l.isNotEmpty) ekle(g.$3, g.$4, g.$2, '${mesafe(l.first['m'])} · ${l.first['tur']}');
      }
      final sular = (a['sular'] as List? ?? const []).where((w) => (w['m'] as num) <= yakin).toList();
      if (sular.isNotEmpty) ekle(Icons.water_rounded, kMavi, 'Dere / çay / nehir', suYazisi(sular.first as Map));
    }
    if (satirlar.isEmpty) {
      return bitti ? const SizedBox.shrink() : const _BekleKarti('Ölçümler yapılıyor...');
    }
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.straighten_rounded, kYesil, 'Ölçümler'),
        ...satirlar,
        if (!bitti)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Diğer ölçümler geliyor...',
                style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
          ),
      ]),
    );
  }
}

class _ErisimKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _ErisimKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final e = analiz['erisim'] as Map? ?? const {};
    final durum = e['durum'];
    String aciklama;
    switch (durum) {
      case 'kadastro':
        aciklama =
            'Parselin kenarının hemen dışındaki nokta Tapu Kadastro\'da hiçbir parsele ait değil: orası kamu alanı, yani kadastro yolu.';
        break;
      case 'fiili':
        aciklama =
            'Kenarların dışı başka parsellere ait. Yanından geçen yol da Tapu Kadastro\'ya göre başka birinin parseli içinde: fiili yol, sahibi kapatabilir.';
        break;
      case 'yok':
        aciklama =
            'Tapu Kadastro\'ya göre kenarların dışı başka parsellere ait. Araçla gidiliyorsa yol büyük ihtimalle başka bir parselin içinden geçiyor.';
        break;
      default:
        aciklama =
            'Tapu Kadastro bazı noktalarda net yanıt vermedi. Yenile düğmesiyle tekrar dene; sürerse teşhis raporunu gönder.';
    }
    final asfalt = e['asfalt'] as Map?;
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.directions_car_rounded, kYesil, 'Yol cephesi ve ulaşım'),
        Text(
            durum == 'kadastro'
                ? 'Kadastro yoluna ${(sayiOku(e['cepheM']) ?? 0).round()} metre cephesi var'
                : (durum == 'fiili' || durum == 'yok')
                    ? 'Kadastro yoluna cephe yok (0 metre)'
                    : 'Kadastro yolu ölçülemedi',
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Color(0xFF2EE6A6))),
        const SizedBox(height: 8),
        Text(aciklama,
            style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 14)),
        const SizedBox(height: 10),
        if (durum == 'kadastro' && e['kadastroYolTur'] != null)
          _RenkliSatir(
              ikon: Icons.signpost_rounded,
              renk: kYesil,
              baslik: 'Cephedeki yol (haritada)',
              yazi: '${e['kadastroYolTur']}'),
        if (durum != 'kadastro' && e['kadastroYolM'] != null)
          _RenkliSatir(
              ikon: Icons.signpost_rounded,
              renk: kYesil,
              baslik: 'En yakın kadastro yolu',
              yazi: '${mesafe(e['kadastroYolM'])} · ${e['kadastroYolTur']}'),
        if ((sayiOku(e['dereCepheM']) ?? 0) > 0)
          _RenkliSatir(
              ikon: Icons.water_rounded,
              renk: kMavi,
              baslik: 'Dere / kanala bakan kenar',
              yazi: mesafe(e['dereCepheM'])),
        if (asfalt != null)
          _RenkliSatir(
            ikon: Icons.add_road_rounded,
            renk: kMavi,
            baslik: 'En yakın asfalt yol',
            yazi:
                '${mesafe(asfalt['m'])} · ${asfalt['tur']}${(asfalt['ad'] ?? '').toString().isEmpty ? '' : ' (${asfalt['ad']})'}',
          ),
        if (analiz['anaYol'] != null)
          _RenkliSatir(
            ikon: Icons.alt_route_rounded,
            renk: kMavi,
            baslik: 'Ana yol',
            yazi:
                '${mesafe(analiz['anaYol']['m'])} · ${analiz['anaYol']['tur']}${(analiz['anaYol']['ad'] ?? '').toString().isEmpty ? '' : ' (${analiz['anaYol']['ad']})'}',
          ),
      ]),
    );
  }
}

class _KomsularKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _KomsularKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final l = (analiz['komsular'] as List? ?? const []);
    (IconData, Color) gorunum(String g) {
      switch (g) {
        case 'yapi':
          return (Icons.house_rounded, kKehribar);
        case 'orman':
          return (Icons.forest_rounded, const Color(0xFF3DDC84));
        case 'kamu':
          return (Icons.public_rounded, kMavi);
        case 'tarim':
          return (Icons.grass_rounded, kYesil);
      }
      return (Icons.crop_square_rounded, kSoluk);
    }

    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.grid_view_rounded, kKehribar, 'Çevredeki parseller (tapuya göre)'),
        if (analiz['koyYerlesim'] != null)
          _RenkliSatir(
              ikon: Icons.cottage_rounded,
              renk: kKehribar,
              baslik: 'Köy yönünde ilk yapı / köy alanı',
              yazi: koyYerlesimYazisi(analiz['koyYerlesim'] as Map)),
        if (l.isEmpty)
          const Text('Tapu Kadastro\'dan çevre parsel bilgisi alınamadı.',
              style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800)),
        for (final p in l)
          Builder(builder: (_) {
            final (ikon, renk) = gorunum((p['grup'] ?? '').toString());
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(children: [
                _Simge(ikon, renk, boy: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text((p['nitelik'] ?? '').toString().isEmpty ? 'Nitelik yazılmamış' : '${p['nitelik']}',
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15.5)),
                    Text('Ada/parsel ${p['adaParsel']} · ${p['yon']}',
                        style: const TextStyle(
                            color: kSoluk, fontWeight: FontWeight.w700, fontSize: 13)),
                  ]),
                ),
                Text(mesafe(p['m']),
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
              ]),
            );
          }),
        const Text(
          'Mesafeler, Tapu Kadastro\'dan alınan parsel sınırları arasında kenardan kenara ölçüldü. Haritada bu parseller renkli çizgiyle görünür.',
          style: TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600),
        ),
      ]),
    );
  }
}

class _TesislerKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _TesislerKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final cevre = (analiz['cevre'] as List? ?? const []);
    final dere = analiz['dere'] as Map?;
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.factory_rounded, kMor, '3 km içindeki önemli yerler'),
        if (analiz['orman'] != null)
          _RenkliSatir(
              ikon: Icons.forest_rounded,
              renk: kYesil,
              baslik: 'Orman alanı',
              yazi: mesafe(analiz['orman'])),
        if (analiz['demiryolu'] != null)
          _RenkliSatir(
              ikon: Icons.train_rounded,
              renk: kSoluk,
              baslik: 'Demiryolu',
              yazi: mesafe(analiz['demiryolu'])),
        const SizedBox(height: 6),
        if (osmYok(analiz))
          const Text('Harita verisi alınamadı; bu bölümün bilgisi yok. Yenile düğmesiyle tekrar dene.',
              style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800))
        else if (cevre.isEmpty)
          const Text('3 km içinde haritada kayıtlı fabrika, maden, santral, çiftlik vb. yok.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
        for (final c in cevre)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              Icon(
                (c['isaret'] as num? ?? 0) > 0
                    ? Icons.add_circle_rounded
                    : (c['isaret'] as num? ?? 0) < 0
                        ? Icons.remove_circle_rounded
                        : Icons.circle_rounded,
                color: (c['isaret'] as num? ?? 0) > 0
                    ? kYesil
                    : (c['isaret'] as num? ?? 0) < 0
                        ? kKirmizi
                        : kMor,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                    '${c['tur']}${(c['ad'] ?? '').toString().isEmpty ? '' : ' · ${c['ad']}'}',
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
              ),
              Text(mesafe(c['m']),
                  style: const TextStyle(
                      color: kSoluk, fontWeight: FontWeight.w900, fontSize: 15)),
            ]),
          ),
        const Text(
          'Kaynak: OpenStreetMap. Haritaya işlenmemiş tesisler burada görünmez.',
          style: TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600),
        ),
      ]),
    );
  }
}


class _BekleKarti extends StatelessWidget {
  final String yazi;
  const _BekleKarti(this.yazi);
  @override
  Widget build(BuildContext context) {
    return _Kart(
      child: Row(children: [
        const SizedBox(
            width: 22, height: 22, child: CircularProgressIndicator(color: kYesil, strokeWidth: 3)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(yazi,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
        ),
      ]),
    );
  }
}

String yoneBakar(String yon) {
  const ek = {
    'kuzey': 'kuzeye', 'kuzeydoğu': 'kuzeydoğuya', 'doğu': 'doğuya', 'güneydoğu': 'güneydoğuya',
    'güney': 'güneye', 'güneybatı': 'güneybatıya', 'batı': 'batıya', 'kuzeybatı': 'kuzeybatıya',
  };
  return '${ek[yon] ?? yon} bakıyor';
}

bool osmYok(Map? a) => a?['osmTamam'] == false;

/// Köy evlerine / imarlı parsele en yakın mesafe (tapuya göre): (metre, neye göre). Yoksa null.
/// Tapuda niteliği ev olan en yakın parsel: (metre, "kargir ev · 1215/3"). Yoksa null.
/// Yalnızca tapu kaydı kullanılır; arsa, depo, ahır gibi nitelikler ev sayılmaz, tahmin yapılmaz.
final _evNiteligi = RegExp(r'(^|[^a-zçğıöşü])(ev|evi|bina|binası|kargir|ahşap|konut|hane)([^a-zçğıöşü]|$)');

(double, String)? koyYakinligi(Map? a) {
  if (a == null) return null;
  double? m;
  String ne = '';
  final ky = a['koyYerlesim'] as Map?;
  final km = sayiOku(ky?['m']);
  if (km != null && ky?['tur'] == 'yapi' && _evNiteligi.hasMatch(trKucuk('${ky?['nitelik'] ?? ''}'))) {
    m = km;
    ne = '${'${ky?['nitelik']}'.toLowerCase()} · ${ky?['adaParsel'] ?? ''}';
  }
  for (final x in (a['komsular'] as List? ?? const [])) {
    if (!_evNiteligi.hasMatch(trKucuk('${x['nitelik'] ?? ''}'))) continue;
    final d = sayiOku(x['m']);
    if (d == null) continue;
    if (m == null || d < m) {
      m = d;
      ne = '${'${x['nitelik']}'.toLowerCase()} · ${x['adaParsel'] ?? ''}';
    }
  }
  return m == null ? null : (m, ne);
}

/// Tapuda arsa, ev/bina, depo, ahır, ağıl nitelikli yakın parseller (kullanıcının kararı: bunlar imar izinli yerlerdir).
/// Kaynak yalnızca tapu kaydı; en yakından uzağa, tekrarsız.
final _imarIzinliNitelik = RegExp(
    r'(^|[^a-zçğıöşü])(arsa|arsası|ev|evi|bina|binası|kargir|ahşap|konut|depo|deposu|ahır|ahırı|ağıl|ağılı)([^a-zçğıöşü]|$)');

List<(double, String, String)> imarIzinliYerler(Map? a, {int enFazla = 5}) {
  if (a == null) return const [];
  final l = <(double, String, String)>[];
  final gorulen = <String>{};
  void ekle(dynamic nitelik, dynamic ap, dynamic m) {
    final n = '${nitelik ?? ''}'.trim();
    final d = sayiOku(m);
    if (n.isEmpty || d == null || !_imarIzinliNitelik.hasMatch(trKucuk(n))) return;
    final anahtar = '${ap ?? n}';
    if (!gorulen.add(anahtar)) return;
    l.add((d, n, '${ap ?? ''}'));
  }

  final ky = a['koyYerlesim'] as Map?;
  if (ky?['tur'] == 'yapi') ekle(ky?['nitelik'], ky?['adaParsel'], ky?['m']);
  for (final x in (a['komsular'] as List? ?? const [])) {
    ekle(x['nitelik'], x['adaParsel'], x['m']);
  }
  l.sort((x, y) => x.$1.compareTo(y.$1));
  return l.take(enFazla).toList();
}

/// Yalnızca ölçülen mesafeyi sınıflar; köy içi / köy civarı hükmü vermez (resmi sınırı valilik belirler).
(String, Color) koyDurumuMesafe(double? m) {
  if (m == null) return ('ölçülemedi', kSoluk);
  if (m <= 100) return ('100 m içinde', kYesil);
  if (m <= 300) return ('100–300 m arası', kKehribar);
  return ('300 m dışında', kSoluk);
}

(String, Color) koyDurumu(Map? k) => koyDurumuMesafe(sayiOku(k?['m']));

String koyYerlesimYazisi(Map? k) {
  if (k == null) return 'hesaplanıyor...';
  switch (k['tur']) {
    case 'icinde':
      return 'Parsel köy merkezinin içinde';
    case 'yapi':
      return '${mesafe(k['m'])} · tapuda ${k['nitelik']} (${k['adaParsel']})';
    case 'kadastrosuz':
      return '${mesafe(k['m'])} · kadastrosu yapılmamış köy alanı başlıyor';
    case 'bilinmiyor':
      return 'Tapu Kadastro yanıt vermedi, ölçülemedi';
  }
  return 'Köye doğru ${mesafe(k['arananM'])} içinde yapı kaydı bulunamadı';
}

String suYazisi(Map w) {
  final ad = (w['ad'] ?? '').toString();
  final ms = w['mevsimlik'] == true ? ' (mevsimlik)' : '';
  return '${mesafe(w['m'])} · ${w['tur']}${ad.isEmpty ? '' : ' – $ad'}$ms';
}

String altyapiOzet(Map? a, String grup, bool bitti) {
  if (a == null || (a['altyapi'] == null && !bitti)) return 'hesaplanıyor...';
  if (osmYok(a)) return 'Harita verisi alınamadı';
  final l = (a['altyapi'] as List? ?? const []).where((w) => w['grup'] == grup).toList();
  if (l.isEmpty) return 'Haritada yakında kayıtlı yok (bu, olmadığı anlamına gelmez)';
  final w = l.first as Map;
  return '${mesafe(w['m'])} · ${w['tur']}';
}

class _AltyapiKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _AltyapiKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final l = (analiz['altyapi'] as List? ?? const []);
    const gruplar = [
      ('elektrik', 'Elektrik', Icons.electric_bolt_rounded, kKehribar),
      ('su', 'Su', Icons.water_drop_rounded, kMavi),
      ('gaz', 'Doğalgaz', Icons.local_fire_department_rounded, kKirmizi),
      ('iletisim', 'Telefon / internet', Icons.cell_tower_rounded, kMor),
      ('diger', 'Diğer', Icons.plumbing_rounded, kSoluk),
    ];
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.bolt_rounded, kKehribar, 'Altyapı'),
        if (osmYok(analiz))
          const Text('Harita verisi alınamadı; bu bölümün bilgisi yok. Yenile düğmesiyle tekrar dene.',
              style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800))
        else if (analiz['altyapi'] == null && analiz['bitti'] != true)
          const Text('Hesaplanıyor...', style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700))
        else ...[
          for (final g in gruplar)
            for (final w in l.where((w) => w['grup'] == g.$1))
              _RenkliSatir(
                  ikon: g.$3,
                  renk: g.$4,
                  baslik: '${g.$2} · ${w['tur']}',
                  yazi: '${mesafe(w['m'])}${(w['ad'] ?? '').toString().isEmpty ? '' : ' – ${w['ad']}'}'),
          for (final w in (analiz['sular'] as List? ?? const []))
            _RenkliSatir(
                ikon: Icons.water_rounded,
                renk: const Color(0xFF3DD6F5),
                baslik: 'Dere / çay / nehir',
                yazi: suYazisi(w as Map)),
          const SizedBox(height: 6),
          const Text(
              'Kaynak: OpenStreetMap. Köylerde direk, kuyu ve çeşmelerin çoğu haritaya işlenmemiştir; '
              '"kayıtlı yok" demek "yok" demek değildir. Elektrik bağlatma için dağıtım şirketine, '
              'su için belediye/köy muhtarlığına ve DSİ\'ye sor.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w600, fontSize: 13)),
        ],
      ]),
    );
  }
}

String planOzet(Map? a, bool bitti) {
  final p = a?['plan'] as Map?;
  if (p == null) return bitti ? 'alınamadı' : 'resmi plana soruluyor...';
  if (p['yok'] == true) return 'Bu il için açık plan servisi yok';
  if (p['hata'] != null) return 'Plan servisi cevap vermedi';
  final b = (p['bilgi'] as List? ?? const []);
  if (b.isEmpty) return 'Yazılı bilgi gelmedi, plan haritasına bak';
  final s = '${b.first}';
  return s.length > 90 ? '${s.substring(0, 90)}…' : s;
}

class _ImarKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  final List<List<LatLng>> rings;
  const _ImarKarti({required this.analiz, required this.rings});
  @override
  Widget build(BuildContext context) {
    final p = analiz['plan'] as Map?;
    final bitti = analiz['bitti'] == true;
    final komsular = (analiz['komsular'] as List? ?? const []);
    final arsalar = komsular
        .where((k) => trKucuk('${k['nitelik'] ?? ''}').contains('arsa'))
        .toList()
      ..sort((x, y) => (x['m'] as num).compareTo(y['m'] as num));
    final merkezler = (analiz['merkezler'] as List? ?? const []);
    Map? ilce;
    for (final x in merkezler) {
      if (x['grup'] == 'ilce') {
        ilce = x as Map;
        break;
      }
    }
    final projeler = (analiz['projeler'] as List? ?? const []);
    final katmanlar = (p?['katmanlar'] as List? ?? const []).map((e) => '$e').toList();
    const yaziStil = TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15);
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.architecture_rounded, kYesil, 'İmar ihtimali'),
        // ---- resmi plan
        const Text('Resmi çevre düzeni planı',
            style: TextStyle(color: kSoluk, fontWeight: FontWeight.w800, fontSize: 13)),
        const SizedBox(height: 6),
        if (p == null)
          Text(bitti ? 'Plan bilgisi alınamadı.' : 'Bakanlık plan servisine soruluyor...',
              style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700))
        else if (p['yok'] == true)
          Text('${p['not']}', style: const TextStyle(color: kKehribar, fontWeight: FontWeight.w800))
        else ...[
          Text('${p['ad']}', style: const TextStyle(color: kYesil, fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 6),
          if (p['hata'] != null)
            Text('${p['hata']}', style: const TextStyle(color: kKehribar, fontWeight: FontWeight.w800))
          else if ((p['bilgi'] as List? ?? const []).isEmpty)
            const Text('Servis bu nokta için yazılı bilgi döndürmedi. Aşağıdaki plan haritasında parselin üstündeki renge bak.',
                style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700))
          else
            for (final b in (p['bilgi'] as List))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 3),
                    child: Icon(Icons.description_rounded, color: kYesil, size: 18),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text('$b', style: yaziStil)),
                ]),
              ),
          if (katmanlar.isNotEmpty) ...[
            const SizedBox(height: 10),
            _Harita(
              rings: rings,
              yukseklik: 300,
              ekler: [
                Opacity(
                  opacity: 0.6,
                  child: TileLayer(
                    wmsOptions: WMSTileLayerOptions(
                      baseUrl: '${p['adres']}?',
                      layers: katmanlar,
                      format: 'image/png',
                      transparent: true,
                    ),
                    userAgentPackageName: 'com.tarladegerleme.tarla_degerleme',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text('Renkli pafta: Çevre, Şehircilik ve İklim Değişikliği Bakanlığı · ULASAV Açık Veri',
                style: TextStyle(color: kSoluk, fontSize: 12, fontWeight: FontWeight.w700)),
          ],
        ],
        const SizedBox(height: 14),
        // ---- göstergeler
        const Text('Yakın çevrede imarı gösteren ölçümler',
            style: TextStyle(color: kSoluk, fontWeight: FontWeight.w800, fontSize: 13)),
        const SizedBox(height: 4),
        _RenkliSatir(
            ikon: Icons.home_work_rounded,
            renk: kKehribar,
            baslik: '"Arsa" nitelikli parsel (tapuya göre)',
            yazi: analiz['komsular'] == null
                ? (bitti ? 'bilgi yok' : 'hesaplanıyor...')
                : arsalar.isEmpty
                    ? 'Sorgulanan yakın parsellerde (≈200 m) yok'
                    : '${mesafe(arsalar.first['m'])} · ${arsalar.first['adaParsel']}${arsalar.length > 1 ? ' (+${arsalar.length - 1} tane daha)' : ''}'),
        _RenkliSatir(
            ikon: Icons.cottage_rounded,
            renk: kKehribar,
            baslik: 'Köy yerleşimine',
            yazi: analiz['koyYerlesim'] == null
                ? (bitti ? 'ölçülemedi' : 'hesaplanıyor...')
                : koyYerlesimYazisi(analiz['koyYerlesim'] as Map?)),
        _RenkliSatir(
            ikon: Icons.location_city_rounded,
            renk: kMor,
            baslik: 'İlçe merkezine',
            yazi: ilce == null
                ? (bitti ? 'bulunamadı' : 'hesaplanıyor...')
                : ilce['yolM'] != null
                    ? '${ilce['ad']} · ${mesafe(ilce['yolM'])}, ${sure(ilce['dk'])}'
                    : '${ilce['ad']} · kuş uçuşu ${mesafe(ilce['kusM'])}'),
        const SizedBox(height: 10),
        const Text('Yapımı süren / planlanan projeler (haritaya göre)',
            style: TextStyle(color: kSoluk, fontWeight: FontWeight.w800, fontSize: 13)),
        const SizedBox(height: 4),
        if (osmYok(analiz))
          const Text('Harita verisi alınamadı.', style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800))
        else if (analiz['projeler'] == null && !bitti)
          const Text('hesaplanıyor...', style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700))
        else if (projeler.isEmpty)
          const Text('Yakında haritada kayıtlı proje yok.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700))
        else
          for (final x in projeler)
            _RenkliSatir(
                ikon: Icons.construction_rounded,
                renk: kKehribar,
                baslik: '${x['tur']}',
                yazi: '${mesafe(x['m'])}${(x['ad'] ?? '').toString().isEmpty ? '' : ' – ${x['ad']}'}'),
        const SizedBox(height: 10),
        const Text(
            'Not: 1/100.000 ölçekli çevre düzeni planı şematiktir, plan hükümlerine göre ölçü alınarak uygulanmaz. '
            'Parsel iki renk sınırına yakınsa belediyeye ya da il müdürlüğüne sor. '
            'Nazım ve uygulama imar planları (1/5000, 1/1000) bu serviste yok; onlar için e-Plan düğmesini kullan. '
            'Bu kart tahmin yürütmez; yalnızca ölçülen ve resmi kaynaktan okunan bilgileri gösterir.',
            style: TextStyle(color: kSoluk, fontWeight: FontWeight.w600, fontSize: 13)),
      ]),
    );
  }
}

// ---------------------------------------------------------------- harita
class _Harita extends StatefulWidget {
  final List<List<LatLng>> rings;
  final double yukseklik;
  final List<Widget> ekler;
  final bool sade;
  const _Harita({required this.rings, required this.yukseklik, this.ekler = const [], this.sade = false});
  @override
  State<_Harita> createState() => _HaritaState();
}

class _HaritaState extends State<_Harita> {
  bool _uydu = true;
  @override
  Widget build(BuildContext context) {
    final tum = widget.rings.expand((r) => r).toList();
    if (tum.length < 3) {
      return const _Kart(
          child: Text('Bu parselin sınır çizimi gelmedi.',
              style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800)));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.sade ? 0 : 26),
      child: SizedBox(
        height: widget.yukseklik,
        child: Stack(children: [
          FlutterMap(
            options: MapOptions(
              initialCameraFit: CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(tum),
                padding: EdgeInsets.all(widget.sade ? 45 : 95),
                maxZoom: 17.5,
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
                maxNativeZoom: 19,
                maxZoom: 20,
              ),
              ...widget.ekler,
              PolygonLayer(polygons: [
                for (final r in widget.rings)
                  Polygon(
                    points: r,
                    color: const Color(0x26FFE14D),
                    borderColor: const Color(0xFFFFE14D),
                    borderStrokeWidth: 3,
                  ),
              ]),
            ],
          ),
          if (!widget.sade)
          Positioned(
            top: 10,
            right: 10,
            child: _HaritaDugmesi(
              yazi: _uydu ? 'Harita' : 'Uydu',
              ikon: _uydu ? Icons.map_rounded : Icons.satellite_alt_rounded,
              onTap: () => setState(() => _uydu = !_uydu),
            ),
          ),
          Positioned(
            bottom: widget.sade ? null : 6,
            top: widget.sade ? 14 : null,
            left: widget.sade ? null : 10,
            right: widget.sade ? 10 : null,
            child: Text(_uydu ? 'Uydu: Esri World Imagery' : '© OpenStreetMap katkıcıları',
                style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white70,
                    fontWeight: FontWeight.w700,
                    shadows: [Shadow(blurRadius: 4)])),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- kartlar
class _Baslik extends StatelessWidget {
  final IconData ikon;
  final Color renk;
  final String yazi;
  const _Baslik(this.ikon, this.renk, this.yazi);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(children: [
        _Simge(ikon, renk, boy: 32),
        const SizedBox(width: 10),
        Expanded(
          child: Text(yazi,
              style: const TextStyle(
                  fontSize: 18, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -0.3, height: 1.1)),
        ),
      ]),
    );
  }
}

class _IlerlemeKarti extends StatelessWidget {
  final String? durum;
  const _IlerlemeKarti({required this.durum});
  @override
  Widget build(BuildContext context) {
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(color: kYesil, strokeWidth: 3)),
          const SizedBox(width: 14),
          Expanded(
            child: Text(durum ?? 'Analiz ediliyor...',
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white)),
          ),
        ]),
        const SizedBox(height: 8),
        const Text(
            'Tapu Kadastro sunucusunu yormamak için sorgular aralıklı yapılır; 1 dakika kadar sürebilir.',
            style: TextStyle(fontSize: 13, color: kSoluk, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

class _Lejant extends StatelessWidget {
  final List<(Color, String)> ogeler;
  const _Lejant(this.ogeler);
  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 14, runSpacing: 6, children: [
      for (final (renk, yazi) in ogeler)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: 18,
              height: 6,
              decoration: BoxDecoration(color: renk, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 6),
          Text(yazi,
              style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w800, fontSize: 13)),
        ]),
    ]);
  }
}

Color erisimRengi(Map? e) {
  switch (e?['durum']) {
    case 'kadastro':
      return kYesil;
    case 'fiili':
      return kKehribar;
    case 'yok':
      return kKirmizi;
  }
  return kSoluk;
}

String yapiEtiketi(Map y) {
  final osm = (y['osm'] ?? '').toString();
  final ad = (y['ad'] ?? '').toString();
  final nitelik = (y['nitelik'] ?? '').toString();
  final parca = <String>[osm.isNotEmpty ? osm : 'Yapı'];
  if (ad.isNotEmpty) parca.add(ad);
  if (nitelik.isNotEmpty) parca.add('tapuda: $nitelik');
  return parca.join(' · ');
}

bool tarimNiteligi(String n) {
  final t = trKucuk(n);
  return ['tarla', 'bağ', 'bahçe', 'zeytin', 'mera', 'fındık', 'çayır']
          .any((k) => t.contains(k)) &&
      !['ev', 'ahır', 'bina', 'depo', 'samanlık', 'kargir', 'ahşap']
          .any((k) => t.contains(k));
}

String egimSinifi(double y) => y < 2
    ? 'Düz'
    : y < 6
        ? 'Hafif eğimli'
        : y < 12
            ? 'Orta eğimli'
            : y < 20
                ? 'Dik'
                : 'Çok dik';

Color egimRenk(double? y) {
  if (y == null) return kSoluk;
  return y < 6 ? kYesil : (y < 12 ? kKehribar : kKirmizi);
}

/// (kısa karar, renk, kapsam, ortanca, fark%)
(String, Color, String, double, double)? fiyatKarari(
    Kayit kayit, double? birim, List<Emsal> emsaller) {
  final koyde = emsaller.where((e) => e.mahalle == kayit.mahalle).toList();
  final kullan = koyde.length >= 3 ? koyde : emsaller;
  if (kullan.length < 3 || birim == null) return null;
  final orta = ortanca(kullan.map((e) => e.birim).toList());
  if (orta <= 0) return null;
  final kapsam = koyde.length >= 3
      ? '${kayit.mahalle} içindeki ${koyde.length} emsal'
      : '${kayit.ilce} ilçesindeki ${emsaller.length} emsal';
  final fark = (birim / orta - 1) * 100;
  if (fark < -15) return ('Uygun (%${sayi(fark.abs())} ucuz)', kYesil, kapsam, orta, fark);
  if (fark > 15) return ('Pahalı (%${sayi(fark)} pahalı)', kKirmizi, kapsam, orta, fark);
  return ('Normal', kMavi, kapsam, orta, fark);
}

class _OzetSatiri extends StatelessWidget {
  final IconData ikon;
  final Color renk;
  final String baslik, yazi;
  final VoidCallback onTap;
  const _OzetSatiri(
      {required this.ikon,
      required this.renk,
      required this.baslik,
      required this.yazi,
      required this.onTap});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.035),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: renk.withValues(alpha: 0.18)),
        ),
        child: Row(children: [
          _Simge(ikon, renk, boy: 40),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(baslik,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w800, color: kSoluk)),
              Text(yazi,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white)),
            ]),
          ),
          Icon(Icons.chevron_right_rounded, color: renk.withValues(alpha: 0.8)),
        ]),
      ),
    );
  }
}

class _UyariKarti extends StatelessWidget {
  final Map<String, dynamic>? analiz;
  const _UyariKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final u = (analiz?['uyarilar'] as List? ?? const []).map((e) => e.toString()).toList();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF2A1420),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: kKirmizi.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.warning_amber_rounded, kKirmizi, 'Dikkat'),
        for (final s in u)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('•  ',
                  style: TextStyle(color: kKirmizi, fontWeight: FontWeight.w900, fontSize: 16)),
              Expanded(
                child: Text(s,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
              ),
            ]),
          ),
        if (u.isEmpty && analiz != null)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Verilerde göze çarpan bir sorun çıkmadı.',
                style: TextStyle(color: kYesil, fontWeight: FontWeight.w800)),
          ),
        const Text(
          'Şerh ve ipotek bu servislerde görünmez. Satıcıdan e-Devlet tapu kaydını iste, beyanlar hanesine bak.',
          style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800, fontSize: 14),
        ),
      ]),
    );
  }
}

class _HataKarti extends StatelessWidget {
  final List<String> hatalar;
  const _HataKarti({required this.hatalar});
  @override
  Widget build(BuildContext context) {
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Alınamayan veriler',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: kKehribar)),
        const SizedBox(height: 8),
        for (final h in hatalar)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(h,
                style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        const Text('Sağ üstteki yenile düğmesiyle tekrar dene.',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      ]),
    );
  }
}

class _YollarKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _YollarKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final yollar = (analiz['yollar'] as List? ?? const []);
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.route_rounded, kMavi, 'Yakındaki yollar'),
        if (yollar.isEmpty)
          Text(osmYok(analiz) ? 'Harita verisi alınamadı; bu bölümün bilgisi yok.' : '1,5 km içinde haritada yol yok.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
        for (final y in yollar)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 6,
                height: 42,
                margin: const EdgeInsets.only(top: 2, right: 12),
                decoration: BoxDecoration(
                  color: y['kadastro'] == true
                      ? const Color(0xFF2EE6A6)
                      : (y['kadastro'] == false ? const Color(0xFFFF9F43) : kSoluk),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${y['tur']}${(y['ad'] ?? '').toString().isEmpty ? '' : ' (${y['ad']})'}',
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
                  Text(
                      y['kadastro'] == true
                          ? 'Kadastro yolu: kamu alanında'
                          : y['kadastro'] == false
                              ? 'Özel parsel içinden geçiyor${(y['uzerindeNitelik'] ?? '').toString().isEmpty ? '' : ' (tapuda: ${y['uzerindeNitelik']})'}'
                              : 'Kadastro durumu kontrol edilemedi',
                      style: const TextStyle(
                          color: kSoluk, fontWeight: FontWeight.w700, fontSize: 13.5)),
                ]),
              ),
              Text(mesafe(y['m']),
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
            ]),
          ),
        const Text(
          'Yolun parsele en yakın noktası Tapu Kadastro\'ya soruldu: orada parsel yoksa yol kamu alanındadır.',
          style: TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600),
        ),
      ]),
    );
  }
}

class _YapilarKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _YapilarKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final yapilar = (analiz['yapilar'] as List? ?? const []);
    final say = analiz['yapiSayisi'] as Map? ?? const {};
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.house_rounded, kKehribar, 'Haritada çizili yapılar'),
        if (osmYok(analiz))
          const Text('Harita verisi alınamadı; bu bölümün bilgisi yok.',
              style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800))
        else if ((say['1000'] ?? 0) == 0)
          const Text(
              'Bu çevrede haritada yapı çizimi yok, bu yüzden yapı sayısı ve mesafesi bilinmiyor. Köy evleri haritaya işlenmemiş olabilir; uydu görüntüsüne ve yukarıdaki tapu bilgisine bak.',
              style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800))
        else
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in ['100', '250', '500', '1000'])
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration:
                  BoxDecoration(color: kYuzey2, borderRadius: BorderRadius.circular(14)),
              child: Text('${r == '1000' ? '1 km' : '$r m'}: ${say[r] ?? 0} yapı',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
            ),
        ]),
        const SizedBox(height: 12),

        for (var i = 0; i < yapilar.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                margin: const EdgeInsets.only(right: 12),
                decoration: const BoxDecoration(color: kKehribar, shape: BoxShape.circle),
                child: Text('${i + 1}',
                    style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900)),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(yapiEtiketi(yapilar[i] as Map),
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15.5)),
                  if (tarimNiteligi((yapilar[i]['nitelik'] ?? '').toString()))
                    const Text(
                        'Tapuda tarım arazisi: kayıtsız yapı olabilir (ahır, konteyner, prefabrik). Uydudan bak.',
                        style: TextStyle(
                            color: kKehribar, fontWeight: FontWeight.w700, fontSize: 13)),
                ]),
              ),
              Text(mesafe(yapilar[i]['m']),
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
            ]),
          ),
        const Text(
          'Yapı türü haritadaki etiketten; "tapuda" bilgisi yapının bulunduğu parselin Tapu Kadastro niteliğinden gelir. Konteyner ve prefabrik çoğu zaman ne haritada ne tapuda görünür.',
          style: TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600),
        ),
      ]),
    );
  }
}

class _EgimKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _EgimKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final e = analiz['egim'] as Map?;
    if (e == null) {
      if (analiz['bitti'] != true) return const _BekleKarti('Eğim ölçülüyor...');
      return const _Kart(
          child: Text('Eğim hesaplanamadı. Yenile düğmesiyle tekrar dene.',
              style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800)));
    }
    final y = sayiOku(e['yuzde']) ?? 0;
    final renk = egimRenk(y);
    final baki = (e['baki'] ?? '').toString();
    final bakiYazi = baki == 'düz' || baki.isEmpty
        ? 'Düz (belirgin yön yok)'
        : '${baki[0].toUpperCase()}${baki.substring(1)} (${yoneBakar(baki)})';
    final genel = sayiOku(e['genelYuzde']);
    final dik = sayiOku(e['enDik']);
    final dag = e['dagilim'] as Map?;
    Widget dagilimCubugu(Map d) {
      final parcalar = [
        ('Düz / hafif', sayiOku(d['duz']) ?? 0, kYesil),
        ('Orta', sayiOku(d['orta']) ?? 0, kKehribar),
        ('Dik', sayiOku(d['dik']) ?? 0, const Color(0xFFFF8A4D)),
        ('Çok dik', sayiOku(d['cokDik']) ?? 0, kKirmizi),
      ].where((p) => p.$2 >= 0.5).toList();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Arazinin ne kadarı ne eğimde',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kSoluk)),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            height: 18,
            child: Row(children: [
              for (final p in parcalar)
                Expanded(flex: (p.$2 * 10).round() < 1 ? 1 : (p.$2 * 10).round(), child: Container(color: p.$3)),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 14, runSpacing: 6, children: [
          for (final p in parcalar)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(color: p.$3, borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 6),
              Text('${p.$1} %${p.$2.round()}',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white)),
            ]),
        ]),
        const SizedBox(height: 10),
      ]);
    }

    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.terrain_rounded, kYesil, 'Eğim'),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('%${sayi(y, ondalik: 1)}',
              style: TextStyle(
                  fontSize: 46, height: 1, fontWeight: FontWeight.w900, color: renk)),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('${egimSinifi(y)}${e['tahmini'] == true ? ' (tahmini)' : ''}',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: renk)),
            ),
          ),
        ]),
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 8),
          child: Text('Ortalama eğim',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kSoluk)),
        ),
        if (dag != null) dagilimCubugu(dag),
        if (dik != null)
          _RenkliSatir(
              ikon: Icons.trending_up_rounded,
              renk: egimRenk(dik),
              baslik: 'En dik bölüm',
              yazi: 'yaklaşık %${dik.round()} · ${egimSinifi(dik)}'),
        if (genel != null)
          _RenkliSatir(
              ikon: Icons.straighten_rounded,
              renk: kMavi,
              baslik: 'Uçtan uca genel eğim',
              yazi: '%${sayi(genel, ondalik: 1)}'),
        _RenkliSatir(
            ikon: Icons.explore_rounded, renk: kMavi, baslik: 'Baktığı yön', yazi: bakiYazi),
        _RenkliSatir(
            ikon: Icons.height_rounded,
            renk: kKehribar,
            baslik: 'En yüksek ile en alçak nokta farkı',
            yazi: '${sayi(sayiOku(e['fark']) ?? 0, ondalik: 1)} m'),
        _RenkliSatir(
            ikon: Icons.landscape_rounded,
            renk: kMor,
            baslik: 'Ortalama rakım',
            yazi: '${sayi(sayiOku(e['rakim']) ?? 0)} m'),
        _RenkliSatir(
            ikon: Icons.verified_rounded,
            renk: kYesil,
            baslik: 'Güvenilirlik',
            yazi: (e['guven'] ?? '').toString()),
        const SizedBox(height: 6),
        Text(
            'Kaynak: ${e['kaynak']} · ${e['nokta']} nokta'
            '${e['aralik'] == null ? '' : ', her ${(sayiOku(e['aralik']) ?? 0).round()} m\'de bir'} ölçüldü',
            style: const TextStyle(fontSize: 13, color: kSoluk, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        const Text(
            'Uydu yükseklik verisinden hesaplanır, yaklaşık değerdir. Google anahtarı Ayarlar\'dan girilirse Google verisi kullanılır.',
            style: TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

const _buyuksehirler = {
  'adana', 'ankara', 'antalya', 'aydın', 'balıkesir', 'bursa', 'denizli', 'diyarbakır',
  'erzurum', 'eskişehir', 'gaziantep', 'hatay', 'istanbul', 'izmir', 'kahramanmaraş',
  'kayseri', 'kocaeli', 'konya', 'malatya', 'manisa', 'mardin', 'mersin', 'muğla', 'ordu',
  'sakarya', 'samsun', 'şanlıurfa', 'tekirdağ', 'trabzon', 'van',
};

/// durum: 1 uygun, 0 kontrol et, -1 uygun değil
class _KuralSatiri extends StatelessWidget {
  final int durum;
  final String baslik, yazi;
  const _KuralSatiri(this.durum, this.baslik, this.yazi);
  @override
  Widget build(BuildContext context) {
    final (ikon, renk) = durum > 0
        ? (Icons.check_circle_rounded, kYesil)
        : durum < 0
            ? (Icons.cancel_rounded, kKirmizi)
            : (Icons.error_rounded, kKehribar);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _Simge(ikon, renk, boy: 34),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(baslik,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kSoluk)),
            Text(yazi,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white)),
          ]),
        ),
      ]),
    );
  }
}

class _YapilasmaKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  final Kayit kayit;
  final Map<String, dynamic> p;
  const _YapilasmaKarti({required this.analiz, required this.kayit, required this.p});

  @override
  Widget build(BuildContext context) {
    final a = analiz;
    final bitti = a['bitti'] == true;
    final alan = kayit.alan;
    const not = TextStyle(fontSize: 13, color: kSoluk, fontWeight: FontWeight.w700);
    const altBaslik = TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white);
    final c = <Widget>[
      const _Baslik(Icons.home_work_rounded, kMor, 'Yapılaşma ve imar'),
    ];

    // ---------------- bağ evi
    c.add(const Text('Tarlaya bağ evi yapılabilir mi?', style: altBaslik));
    if (alan == null) {
      c.add(const _KuralSatiri(0, 'Parsel büyüklüğü', 'Tapu alanı bilgisi yok'));
    } else if (alan >= 5000) {
      c.add(_KuralSatiri(1, 'Parsel en az 5.000 m² olmalı', '${sayi(alan)} m² · şart sağlanıyor'));
    } else {
      c.add(_KuralSatiri(-1, 'Parsel en az 5.000 m² olmalı',
          '${sayi(alan)} m² · küçük, bağ evi izni çıkmaz'));
    }
    final e = a['erisim'] as Map?;
    final durum = e?['durum'];
    final cephe = sayiOku(e?['cepheM']);
    if (durum == 'kadastro' && cephe != null) {
      c.add(_KuralSatiri(
          cephe >= 25 ? 1 : 0,
          'Kadastro yoluna cephe',
          cephe >= 25
              ? 'Yeterli görünüyor (25 m üstü, tapuya göre)'
              : 'Kaynaklarda en az 25 m geçiyor; bu parselde daha az, belediyeye sor'));
    } else if (durum == 'fiili' || durum == 'yok') {
      c.add(const _KuralSatiri(-1, 'Kadastro yoluna cephe',
          'Şart sağlanmıyor. Komşudan geçit hakkı bu şartı karşılamaz'));
    } else if (!bitti) {
      c.add(const _KuralSatiri(0, 'Kadastro yoluna cephe', 'ölçülüyor...'));
    } else {
      c.add(const _KuralSatiri(0, 'Kadastro yoluna cephe', 'Tapu Kadastro yanıt vermedi, ölçülemedi'));
    }
    if (alan != null && alan >= 5000) {
      final hak = alan * 0.05 < 250 ? alan * 0.05 : 250.0;
      c.add(_KuralSatiri(1, 'Yapılabilecek ev',
          'En çok ${sayi(hak)} m² (parselin %5\'i, en çok 250 m²) · en çok 6,50 m yükseklik'));
    }
    c.add(const Padding(
      padding: EdgeInsets.only(top: 2, bottom: 12),
      child: Text(
          'Yola ve komşu parsele en az 5 m çekme. Önce Tarım Müdürlüğü uygun görüşü, sonra belediye ruhsatı gerekir. Çevre düzeni planı varsa onun kuralı geçerlidir.',
          style: not),
    ));

    // ---------------- köy yerleşik alanı ve civarı
    c.add(const Text('Köy yerleşik alanı ve civarı', style: altBaslik));
    final ky = a['koyYerlesim'] as Map?;
    if (ky != null) {
      final kd = koyDurumu(ky);
      c.add(Container(
        margin: const EdgeInsets.only(top: 8, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: kd.$2.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: kd.$2, width: 2),
        ),
        child: Text(kd.$1,
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: kd.$2)),
      ));
    }
    final m = sayiOku(ky?['m']);
    final tur = ky?['tur'];
    if (tur == 'icinde' || (m != null && m < 1)) {
      c.add(const _KuralSatiri(1, 'Köy evlerine uzaklık', 'Parsel köy yerleşim alanının içinde görünüyor'));
    } else if (m != null) {
      final ne = tur == 'kadastrosuz' ? 'kadastrosu yapılmamış köy alanına' : 'köydeki ilk yapı parseline';
      if (m <= 100) {
        c.add(_KuralSatiri(1, 'Köy evlerine uzaklık',
            'Yaklaşık ${mesafe(m)} ($ne) · köy civarı sınırı (100 m) içinde olabilir'));
      } else if (m <= 300) {
        c.add(_KuralSatiri(0, 'Köy evlerine uzaklık',
            'Yaklaşık ${mesafe(m)} ($ne) · ancak il genel meclisi civarı 300 m\'ye çıkardıysa köy civarında'));
      } else {
        c.add(_KuralSatiri(-1, 'Köy evlerine uzaklık',
            'Yaklaşık ${mesafe(m)} ($ne) · köy civarı sınırının (en çok 300 m) dışında'));
      }
    } else if (!bitti) {
      c.add(const _KuralSatiri(0, 'Köy evlerine uzaklık', 'ölçülüyor...'));
    } else {
      c.add(_KuralSatiri(0, 'Köy evlerine uzaklık',
          tur == 'bilinmiyor' ? 'Tapu Kadastro yanıt vermedi, ölçülemedi' : 'Köye doğru yapı kaydı bulunamadı · bilgi yok'));
    }
    c.add(const Padding(
      padding: EdgeInsets.only(top: 2, bottom: 6),
      child: Text(
          'Köy yerleşik alanı: köyün en dıştaki evlerinin dış kenarından çizilen çizginin içi. Köy civarı: bu çizgiden en çok 300 m dışarısı (300 m için valilik tespiti ve il genel meclisi kararı gerekir, yoksa 100 m). Burada konut için ruhsat aranmaz; valilik proje onayı ve muhtarlığa bildirim yeterli. En çok 2 kat, parselin en çok %40\'ı.',
          style: not),
    ));
    if (alan != null && alan >= 1500) {
      c.add(const _KuralSatiri(1, 'Köy alanındaysa hisseli parselde',
          '1.500 m² üstü hisseli parselde hissedar sayısınca en çok 3 ev (her biri en çok 250 m²)'));
    }
    if (_buyuksehirler.contains(trKucuk(kayit.il).trim())) {
      c.add(Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
            '${kayit.il} büyükşehir: köyler mahalle oldu. Nüfusu 5.000\'in altındaki mahallenin kırsal sayılmasına büyükşehir meclisi karar verir; kırsal sayılmazsa bu köy kuralları uygulanmaz.',
            style: const TextStyle(fontSize: 13.5, color: kKehribar, fontWeight: FontWeight.w800)),
      ));
    }
    c.add(const Padding(
      padding: EdgeInsets.only(top: 4, bottom: 12),
      child: Text('Mesafe tapuda köy yönündeki ilk yapı parseline göre yaklaşık ölçüldü. Resmi sınırı valilik / il özel idaresi belirler.',
          style: not),
    ));

    // en yakın imarlı (tapuda arsa) parsel
    final arsalar = (a['komsular'] as List? ?? const [])
        .where((x) => RegExp(r'(^|[^a-zçğıöşü])arsa').hasMatch(trKucuk('${x['nitelik'] ?? ''}')))
        .toList()
      ..sort((x, y) => (x['m'] as num).compareTo(y['m'] as num));
    if (arsalar.isNotEmpty && (arsalar.first['m'] as num) <= 1000) {
      c.add(_KuralSatiri(1, 'En yakın imarlı parsel (tapuda arsa)',
          '${mesafe(arsalar.first['m'])} · ${arsalar.first['adaParsel']}'));
      c.add(const SizedBox(height: 8));
    }

    // ---------------- bölünebilirlik
    c.add(const Text('Bölünebilir mi? (satarken önemli)', style: altBaslik));
    if (alan == null) {
      c.add(const _KuralSatiri(0, 'Bölünme', 'Tapu alanı bilgisi yok'));
    } else {
      for (final s in const [
        (20000.0, 'Mutlak / marjinal tarım arazisi ise (20 dönüm sınırı)'),
        (5000.0, 'Dikili arazi ise: bağ, bahçe, meyve (5 dönüm sınırı)'),
        (3000.0, 'Örtü altı ise: sera (3 dönüm sınırı)'),
      ]) {
        final parca = (alan / s.$1).floor();
        c.add(_KuralSatiri(
            parca >= 2 ? 1 : -1,
            s.$2,
            parca >= 2 ? 'En çok $parca parçaya bölünebilir' : 'Bölünemez'));
      }
    }
    c.add(const Padding(
      padding: EdgeInsets.only(top: 2, bottom: 12),
      child: Text('Arazinin türünü (mutlak, dikili vb.) Tarım Müdürlüğü belirler. Bakanlık bu sınırları yükseltebilir.',
          style: not),
    ));

    c.add(const Padding(
      padding: EdgeInsets.only(top: 10),
      child: Text(
          'Dayanak: Plansız Alanlar İmar Yönetmeliği (11.07.2021 değişikliği), İmar Kanunu m.27, 5403 sayılı Kanun m.8. Bunlar genel kurallardır; almadan önce belediye, Tarım Müdürlüğü ya da bir avukata danış.',
          style: TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600)),
    ));
    return _Kart(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: c));
  }
}

class _FiyatKarti extends StatelessWidget {
  final Kayit kayit;
  final double? alan;
  final List<Emsal> emsaller;
  final VoidCallback onFiyat, onEmsalEkle, onIlanAra;
  final void Function(Emsal) onEmsalSil;
  const _FiyatKarti(
      {required this.kayit,
      required this.alan,
      required this.emsaller,
      required this.onFiyat,
      required this.onEmsalEkle,
      required this.onEmsalSil,
      required this.onIlanAra});

  @override
  Widget build(BuildContext context) {
    final fiyat = kayit.fiyat;
    final a = alan;
    final birim = (fiyat != null && a != null && a > 0) ? fiyat / a : null;
    final karar = fiyatKarari(kayit, birim, emsaller);
    final koyde = emsaller.where((e) => e.mahalle == kayit.mahalle).toList();
    final liste = [...(koyde.length >= 3 ? koyde : emsaller)]
      ..sort((x, y) => y.tarih.compareTo(x.tarih));
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.payments_rounded, kYesil, 'Fiyat'),
        Row(children: [
          Expanded(
            child: _MiniBilgi(
              baslik: 'İlan fiyatı',
              deger: fiyat == null ? 'Girilmedi' : '${sayi(fiyat)} TL',
              alt: '',
              renk: kYesil,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _MiniBilgi(
              baslik: 'm² fiyatı',
              deger: birim == null ? '—' : '${sayi(birim)} TL',
              alt: '',
              renk: kYesil,
            ),
          ),
        ]),
        const SizedBox(height: 10),
        _KucukDugme(
            yazi: fiyat == null ? 'İlan fiyatını gir' : 'Fiyatı değiştir',
            ikon: Icons.edit_rounded,
            renk: kYesil,
            onTap: onFiyat),
        const SizedBox(height: 12),
        if (karar != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: karar.$2.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: karar.$2),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(karar.$1,
                  style: TextStyle(color: karar.$2, fontWeight: FontWeight.w900, fontSize: 20)),
              const SizedBox(height: 4),
              Text('Kıyas: ${karar.$3}, ortanca ${sayi(karar.$4)} TL/m²',
                  style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
              if (karar.$5 < -15)
                const Text('Çok ucuzsa nedenini araştır (yol, imar).',
                    style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800)),
            ]),
          )
        else
          Text(
            emsaller.length < 3
                ? 'Kıyas için bu ilçeden en az 3 emsal ilan lazım (şu an ${emsaller.length}). Gördüğün ilanları "Emsal ekle" ile gir; fiyat girdiğin diğer parseller de otomatik emsal olur.'
                : 'Kıyas için bu parselin ilan fiyatını gir.',
            style: const TextStyle(color: kKehribar, fontWeight: FontWeight.w800),
          ),
        const SizedBox(height: 12),
        if (liste.isNotEmpty) ...[
          const Text('Emsaller',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: kSoluk)),
          const SizedBox(height: 6),
          for (final e in liste.take(12))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${e.mahalle} · ${sayi(e.m2)} m² · ${sayi(e.fiyat)} TL',
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
                    if (e.not.isNotEmpty)
                      Text(e.not,
                          style: const TextStyle(
                              color: kSoluk, fontWeight: FontWeight.w600, fontSize: 13)),
                  ]),
                ),
                Text('${sayi(e.birim)} TL/m²',
                    style: const TextStyle(
                        color: kYesil, fontWeight: FontWeight.w900, fontSize: 15)),
                if (!e.parselden)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, color: kSoluk, size: 20),
                    onPressed: () => onEmsalSil(e),
                  )
                else
                  const SizedBox(width: 12),
              ]),
            ),
          const SizedBox(height: 6),
        ],
        Row(children: [
          Expanded(
              child: _KucukDugme(
                  yazi: 'Emsal ekle', ikon: Icons.add_rounded, renk: kMavi, onTap: onEmsalEkle)),
          const SizedBox(width: 10),
          Expanded(
              child: _KucukDugme(
                  yazi: 'İlan ara',
                  ikon: Icons.travel_explore_rounded,
                  renk: kMor,
                  onTap: onIlanAra)),
        ]),
        const SizedBox(height: 8),
        const Text(
          'Eşik: emsal ortancasından %15 ucuz = uygun, %15 pahalı = pahalı (uygulamanın kuralı). İnternette güvenilir otomatik tarla fiyatı kaynağı yok; kıyas senin girdiğin emsallerle yapılır.',
          style: TextStyle(fontSize: 12, color: kSoluk, fontWeight: FontWeight.w600),
        ),
      ]),
    );
  }
}

class _RenkliSatir extends StatelessWidget {
  final IconData ikon;
  final Color renk;
  final String baslik, yazi;
  const _RenkliSatir(
      {required this.ikon, required this.renk, required this.baslik, required this.yazi});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        _Simge(ikon, renk, boy: 30),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(baslik,
                style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w800, color: kSoluk)),
            Text(yazi,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white)),
          ]),
        ),
      ]),
    );
  }
}

class _MiniBilgi extends StatelessWidget {
  final String baslik, deger, alt;
  final Color renk;
  const _MiniBilgi(
      {required this.baslik, required this.deger, required this.alt, required this.renk});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: kYuzey2, borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(baslik,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kSoluk)),
        const SizedBox(height: 4),
        Text(deger,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 19, fontWeight: FontWeight.w900, color: Colors.white)),
        if (alt.isNotEmpty)
          Text(alt,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: renk)),
      ]),
    );
  }
}

class _DiyalogAlani extends StatelessWidget {
  final TextEditingController ctrl;
  final String etiket;
  final bool sayi;
  const _DiyalogAlani({required this.ctrl, required this.etiket, this.sayi = false});
  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: ctrl,
      keyboardType: sayi ? TextInputType.number : TextInputType.text,
      inputFormatters: sayi ? [FilteringTextInputFormatter.digitsOnly] : null,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
      decoration: InputDecoration(
        labelText: etiket,
        filled: true,
        fillColor: kYuzey2,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      ),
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
          'Şerh ve ipotek bilgisi bu serviste yok; tapu kaydından (e-Devlet) kontrol edilmeli.',
          style: TextStyle(
              fontSize: 13, color: kKehribar, fontWeight: FontWeight.w700),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- paylaşım ve karşılaştırma ortak değerleri
Map? _merkez(Map? a, String grup) {
  for (final m in (a?['merkezler'] as List? ?? const [])) {
    if (m['grup'] == grup) return m as Map;
  }
  return null;
}

String _merkezKisa(Map? m) {
  if (m == null) return '—';
  return m['yolM'] != null
      ? '${m['ad']} · ${mesafe(m['yolM'])} (${sure(m['dk'])})'
      : '${m['ad']} · kuş uçuşu ${mesafe(m['kusM'])}';
}

String _kadastroKisa(Map? a) {
  final e = a?['erisim'] as Map?;
  if (e == null) return '—';
  if (e['durum'] == 'kadastro') return 'Cephesi var';
  if (e['kadastroYolM'] != null) return '${mesafe(e['kadastroYolM'])}';
  return '—';
}

String _anaYolKisa(Map? a) {
  final y = a?['anaYol'] as Map?;
  if (y == null) return '—';
  return '${mesafe(y['m'])} · ${y['tur']}';
}

String _asfaltKisa(Map? a) {
  if (a == null) return '—';
  if (osmYok(a)) return 'alınamadı';
  final asf = (a['erisim'] as Map?)?['asfalt'] as Map?;
  if (asf == null) return '8 km içinde yok';
  return '${mesafe(asf['m'])} · ${asf['tur']}';
}

String _egimKisa(Map? a) {
  final g = a?['egim'] as Map?;
  if (g == null) return '—';
  final y = sayiOku(g['yuzde']);
  if (y == null) return '—';
  if (g['yeterli'] == false) return 'Ölçülemez (parsel dar)';
  return 'yaklaşık %${y.round()} · ${egimSinifi(y)}';
}

String _dereKisa(Map? a) {
  if (a == null) return '—';
  if (osmYok(a)) return 'alınamadı';
  final l = (a['sular'] as List? ?? const []);
  return l.isEmpty ? '3 km içinde kayıtlı yok' : suYazisi(l.first as Map);
}

String _nufusKisa(Map? n) {
  if (n == null) return 'bilgi yok';
  final yil = (n['yil'] ?? '').toString();
  return '${sayi(n['nufus'] as num)}${yil.isEmpty ? '' : ' ($yil)'}';
}

String? _m2Fiyat(Kayit k) {
  final f = k.fiyat, al = k.alan;
  if (f == null || al == null || al <= 0) return null;
  return '${sayi(f / al)} TL/m²';
}

String? _nitelik(Kayit k) {
  final p = k.veri['properties'];
  if (p is Map) {
    final n = (p['nitelik'] ?? p['Nitelik'] ?? '').toString().trim();
    if (n.isNotEmpty) return n;
  }
  return null;
}

/// WhatsApp'a gidecek özet: yalnızca analizde gerçekten bulunan bilgiler.
String paylasimMetni(Kayit k) {
  final a = k.analiz;
  final b = StringBuffer();
  b.writeln('📍 *${k.mahalle} ${k.ada}/${k.parsel}* – ${k.ilce} / ${k.il}');
  final al = k.alan;
  if (al != null) b.writeln('📐 Alan: ${sayi(al)} m²${_nitelik(k) != null ? ' · ${_nitelik(k)}' : ''}');
  for (final x in (a?['sit'] as List? ?? const [])) {
    final ad = (x['ad'] ?? '').toString();
    b.writeln('⛔ *SİT / KORUMA ALANI İÇİNDE*: ${ad.isEmpty ? x['tur'] : '$ad (${x['tur']})'}');
  }
  if (a != null) {
    final er = a['erisim'] as Map?;
    if (er?['durum'] == 'kadastro') {
      b.writeln('🛣️ Kadastro yoluna cephe: ${(sayiOku(er!['cepheM']) ?? 0).round()} metre');
    } else if (_kadastroKisa(a) != '—') {
      b.writeln('🛣️ Kadastro yolu: ${_kadastroKisa(a)}');
    }
    if (a['anaYol'] != null) b.writeln('🚗 Ana yol: ${_anaYolKisa(a)}');
    b.writeln('🛤️ Asfalt: ${_asfaltKisa(a)}');
    b.writeln('🏘️ Köy: ${_merkezKisa(_merkez(a, 'koy'))} · nüfus ${_nufusKisa(a['koyNufus'] as Map?)}');
    if (a['koyYerlesim'] != null) {
      final iz = imarIzinliYerler(a, enFazla: 1);
      if (iz.isNotEmpty) b.writeln('🏠 En yakın imar izinli yer: ${mesafe(iz.first.$1)} · ${iz.first.$2} ${iz.first.$3}');
    }
    b.writeln('🏙️ İlçe: ${_merkezKisa(_merkez(a, 'ilce'))} · nüfus ${_nufusKisa(a['ilceNufus'] as Map?)}');
    if (_egimKisa(a) != '—') b.writeln('⛰️ Eğim: ${_egimKisa(a)}');
    final gd = a['golDeniz'] as Map?;
    final dz = sayiOku(gd?['denizKm']);
    if (dz != null) b.writeln('🌊 Denize: ${sayi(dz, ondalik: dz < 10 ? 1 : 0)} km (kuş uçuşu)');
    for (final g in (gd?['goller'] as List? ?? const []).take(1)) {
      b.writeln('🏞️ ${g['ad']}: ${sayi(sayiOku(g['km']) ?? 0, ondalik: 1)} km (kuş uçuşu)');
    }
    for (final x in ((a['deger'] as Map?)?['projeler'] as List? ?? const []).take(3)) {
      b.writeln('🏗️ ${x['tur']}${'${x['ad'] ?? ''}'.isEmpty ? '' : ' (${x['ad']})'}: ${sayi(sayiOku(x['km']) ?? 0, ondalik: 1)} km · ${x['durum']}');
    }
    final dere = (a['sular'] as List? ?? const []).where((w) => (w['m'] as num) <= 1000).toList();
    if (dere.isNotEmpty) b.writeln('💧 Dere/çay: ${suYazisi(dere.first as Map)}');
    for (final g in const [('elektrik', '⚡ Elektrik'), ('su', '🚰 Su'), ('gaz', '🔥 Doğalgaz')]) {
      final l = (a['altyapi'] as List? ?? const [])
          .where((w) => w['grup'] == g.$1 && (w['m'] as num) <= 1000)
          .toList();
      if (l.isNotEmpty) b.writeln('${g.$2}: ${mesafe(l.first['m'])} · ${l.first['tur']}');
    }
  } else {
    b.writeln('(Analiz henüz yapılmadı.)');
  }
  final r = halkalar(k.veri['geometry']).expand((x) => x).toList();
  if (r.isNotEmpty) {
    final lat = r.map((p) => p.latitude).reduce((x, y) => x + y) / r.length;
    final lon = r.map((p) => p.longitude).reduce((x, y) => x + y) / r.length;
    b.writeln('🗺️ Konum: https://www.google.com/maps?q=${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}');
  }
  b.writeln('Kaynak: Tapu Kadastro, OpenStreetMap (Tarla Analiz)');
  return b.toString().trim();
}

Future<void> whatsappGonder(BuildContext context, Kayit k) async {
  final metin = paylasimMetni(k);
  final ok = await launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(metin)}'),
      mode: LaunchMode.externalApplication);
  if (!ok) {
    await Clipboard.setData(ClipboardData(text: metin));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('WhatsApp açılamadı; özet panoya kopyalandı.')));
    }
  }
}

// ---------------------------------------------------------------- emlakçı ilanı tarzı paylaşım afişi
const double _ilanG = 360, _ilanY = 640; // 9:16, 3 katıyla 1080x1920 resim

typedef _IlanSatir = (IconData, Color, String, String);

String _donum(double m2) => sayi(m2 / 1000, ondalik: m2 % 1000 == 0 ? 0 : 1);

/// Afişteki bilgiler: yalnızca analizde gerçekten bulunanlar, her biri bir kez.
List<_IlanSatir> ilanSatirlari(Kayit k, Map a) {
  final l = <_IlanSatir>[];
  final e = a['erisim'] as Map?;
  if (e?['durum'] == 'kadastro') {
    l.add((Icons.signpost_rounded, kYesil, 'Kadastro yoluna cephe',
        '${(sayiOku(e!['cepheM']) ?? 0).round()} metre'));
  } else if (e?['kadastroYolM'] != null) {
    l.add((Icons.signpost_rounded, kKehribar, 'En yakın kadastro yolu', mesafe(e!['kadastroYolM'])));
  }
  final izinli = imarIzinliYerler(a, enFazla: 1);
  if (izinli.isNotEmpty) {
    final x = izinli.first;
    l.add((Icons.home_work_rounded, x.$1 <= 100 ? kYesil : (x.$1 <= 300 ? kKehribar : kMor),
        'En yakın imar izinli yer', '${mesafe(x.$1)} · ${x.$2}'));
  }
  final eg = a['egim'] as Map?;
  final ey = sayiOku(eg?['yuzde']);
  if (ey != null) l.add((Icons.terrain_rounded, egimRenk(ey), 'Eğim', '%${ey.round()}'));
  final koy = _merkez(a, 'koy');
  if (koy != null) {
    l.add((Icons.holiday_village_rounded, kMor, 'Köy merkezi',
        '${_merkezKisa(koy)}${a['koyNufus'] != null ? ' · nüfus ${_nufusKisa(a['koyNufus'] as Map?)}' : ''}'));
  } else if (a['koyNufus'] != null) {
    l.add((Icons.holiday_village_rounded, kMor, 'Köy nüfusu', _nufusKisa(a['koyNufus'] as Map?)));
  }
  final ilce = _merkez(a, 'ilce');
  if (ilce != null) l.add((Icons.location_city_rounded, kMor, 'İlçe merkezi', _merkezKisa(ilce)));
  final il = _merkez(a, 'il');
  if (il != null) l.add((Icons.apartment_rounded, kMor, 'İl merkezi', _merkezKisa(il)));
  final asf = e?['asfalt'] as Map?;
  if (asf != null) l.add((Icons.add_road_rounded, kMavi, 'Asfalt yol', '${mesafe(asf['m'])} · ${asf['tur']}'));
  for (final g in const [
    ('elektrik', 'Elektrik', Icons.electric_bolt_rounded, kKehribar),
    ('su', 'Su', Icons.water_drop_rounded, kMavi),
    ('gaz', 'Doğalgaz', Icons.local_fire_department_rounded, kKirmizi),
  ]) {
    final x = (a['altyapi'] as List? ?? const [])
        .where((w) => w['grup'] == g.$1 && (w['m'] as num) <= 1000)
        .toList();
    if (x.isNotEmpty) l.add((g.$3, g.$4, g.$2, '${mesafe(x.first['m'])} · ${x.first['tur']}'));
  }
  final dere = (a['sular'] as List? ?? const []).where((w) => (w['m'] as num) <= 1000).toList();
  if (dere.isNotEmpty) {
    l.add((Icons.water_rounded, const Color(0xFF3DD6F5), 'Dere / çay', suYazisi(dere.first as Map)));
  }
  final gd = a['golDeniz'] as Map?;
  final deniz = sayiOku(gd?['denizKm']);
  if (deniz != null) {
    l.add((Icons.sailing_rounded, kMavi, 'Denize', '${sayi(deniz, ondalik: deniz < 10 ? 1 : 0)} km'));
  }
  for (final g in (gd?['goller'] as List? ?? const []).take(1)) {
    final km = sayiOku(g['km']) ?? 0;
    l.add((Icons.water_rounded, const Color(0xFF3DD6F5), '${g['ad']}', '${sayi(km, ondalik: km < 10 ? 1 : 0)} km'));
  }
  final al = k.alan;
  if (al != null && al >= 5000 && e?['durum'] == 'kadastro') {
    final hak = al * 0.05 < 250 ? al * 0.05 : 250.0;
    l.add((Icons.house_rounded, kYesil, 'Bağ evi alan ve cephe şartı', 'sağlanıyor · en çok ${sayi(hak)} m²'));
  }
  if (al != null) {
    for (final s in const [(20000.0, 'tarla'), (5000.0, 'bağ/bahçe'), (3000.0, 'sera')]) {
      final parca = (al / s.$1).floor();
      if (parca >= 2) {
        l.add((Icons.grid_view_rounded, kYesil, 'Bölünebilir', '${s.$2} ise $parca parça'));
        break;
      }
    }
  }
  for (final m in (a['merkezler'] as List? ?? const [])) {
    if (m['grup'] != 'bolge' && m['grup'] != 'ozel') continue;
    l.add((Icons.place_rounded, kMor, '${m['ad']}', _merkezKisa(m as Map).replaceFirst('${m['ad']} · ', '')));
  }
  final d = a['deger'] as Map?;
  for (final x in [...(d?['projeler'] as List? ?? const []), ...(d?['tesisler'] as List? ?? const [])]) {
    final km = sayiOku(x['km']) ?? 0;
    final durum = '${x['durum']}';
    final ad = '${x['ad'] ?? ''}';
    l.add((
      Icons.trending_up_rounded,
      durum == 'Yapımda' ? kYesil : (durum == 'Planlı' ? kKehribar : kMavi),
      '${x['tur']}${durum == 'Mevcut' ? '' : ' ($durum)'}',
      '${ad.isEmpty ? '' : '$ad · '}${sayi(km, ondalik: km < 10 ? 1 : 0)} km'
    ));
  }
  return l;
}

Widget _afisKutusu(_IlanSatir s) => Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 9),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [s.$2.withValues(alpha: 0.22), const Color(0xFF141A36)],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: s.$2.withValues(alpha: 0.45), width: 1.2),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _Simge(s.$1, s.$2, boy: 26),
        const SizedBox(width: 7),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.$3,
                style: const TextStyle(color: kSoluk, fontSize: 10.5, fontWeight: FontWeight.w800, height: 1.15)),
            const SizedBox(height: 1),
            Text(s.$4,
                style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w900, height: 1.12)),
          ]),
        ),
      ]),
    );

/// Göl adı türü zaten söylüyorsa (Bafa Gölü, Derince Barajı) türü ayrıca yazma.
bool golAdiTuruIceriyor(Map g) {
  final ad = trKucuk('${g['ad'] ?? ''}');
  return ad.contains('göl') || ad.contains('baraj') || ad.contains('gölet') || ad.contains('lagün');
}

/// Kutunun yaklaşık yüksekliği (iki sütuna dengeli dağıtmak ve afişi tam doldurmak için).
double _kutuBoyu(_IlanSatir s) {
  int satir(String t, int harf) => (t.length / harf).ceil().clamp(1, 6).toInt();
  final ic = satir(s.$3, 19) * 12.1 + 1 + satir(s.$4, 14) * 15.2;
  return (ic < 26 ? 26 : ic) + 17 + 2.4;
}

class _IlanAfis extends StatelessWidget {
  final Kayit kayit;
  final Widget harita;
  const _IlanAfis({required this.kayit, required this.harita});
  @override
  Widget build(BuildContext context) {
    final k = kayit;
    final a = k.analiz ?? const <String, dynamic>{};
    final al = k.alan;
    final nit = (_nitelik(k) ?? 'Tarla').toUpperCase();
    final baslik = al == null ? nit : '${_donum(al)} DÖNÜM $nit';
    final satirlar = ilanSatirlari(k, a);
    // uyarılar: kutularda zaten olan (cephe, eğim) tekrar yazılmaz
    final uyari = (a['uyarilar'] as List? ?? const [])
        .map((x) => '$x')
        .where((u) =>
            !u.startsWith('Tapu Kadastro') && !u.startsWith('Parselin yanındaki yol') && !u.startsWith('Eğim'))
        .toList();

    // iki sütun, boşluksuz (her kutu kısa olan sütuna)
    const ara = 8.0;
    final sol = <_IlanSatir>[], sag = <_IlanSatir>[];
    var hSol = 0.0, hSag = 0.0;
    for (final s in satirlar) {
      final h = _kutuBoyu(s) + ara;
      if (hSol <= hSag) {
        sol.add(s);
        hSol += h;
      } else {
        sag.add(s);
        hSag += h;
      }
    }
    var icerikH = (hSol > hSag ? hSol : hSag);
    if (uyari.isNotEmpty) {
      icerikH += 6 + 10 + 14 + uyari.fold<double>(0, (t, u) => t + ((u.length / 48).ceil()) * 15.5 + 3) + 10;
    }
    // harita bilgi azsa büyür, çoksa küçülür; yine sığmazsa içerik orantılı küçülür ve genişliği doldurur
    const altYazi = 30.0, ust = 12.0;
    var haritaH = _ilanY - altYazi - ust - icerikH;
    if (haritaH > 360) haritaH = 360;
    if (haritaH < 210) haritaH = 210;
    final kalan = _ilanY - altYazi - ust - haritaH;
    final olcek = icerikH > kalan ? kalan / icerikH : 1.0;
    final icG = (_ilanG - 24) / olcek;
    const golge = [Shadow(color: Colors.black, blurRadius: 10), Shadow(color: Colors.black54, blurRadius: 3)];

    Widget sutun(List<_IlanSatir> l) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final s in l) ...[_afisKutusu(s), const SizedBox(height: ara)]
          ],
        );

    return SizedBox(
      width: _ilanG,
      height: _ilanY,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0B1030), Color(0xFF070A18), Color(0xFF140C2C)],
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: haritaH,
            child: Stack(fit: StackFit.expand, children: [
              harita,
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x66000000), Color(0x00000000), Color(0x00000000), Color(0xF0070A18)],
                    stops: [0, 0.25, 0.45, 1],
                  ),
                ),
              ),
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: kKehribar, borderRadius: BorderRadius.circular(10)),
                  child: Text('Ada ${k.ada} · Parsel ${k.parsel}',
                      style: const TextStyle(color: Color(0xFF1A1200), fontSize: 12.5, fontWeight: FontWeight.w900)),
                ),
              ),
              Positioned(
                left: 14,
                right: 14,
                bottom: 10,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(baslik,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900,
                            height: 1.0, letterSpacing: -0.5, shadows: golge)),
                  ),
                  const SizedBox(height: 5),
                  Text('${k.mahalle} · ${k.ilce} / ${k.il}${al == null ? '' : '  ·  ${sayi(al)} m²'}',
                      style: const TextStyle(
                          color: kKehribar, fontSize: 15, fontWeight: FontWeight.w900, shadows: golge)),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: ust),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: icG,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: sutun(sol)),
                      const SizedBox(width: ara),
                      Expanded(child: sutun(sag)),
                    ]),
                    if (uyari.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: kKehribar.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: kKehribar.withValues(alpha: 0.6)),
                        ),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Text('DİKKAT',
                              style: TextStyle(color: kKehribar, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
                          for (final u in uyari)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text('• $u',
                                  style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
                            ),
                        ]),
                      ),
                  ]),
                ),
              ),
            ),
          ),
          const SizedBox(
            height: altYazi,
            child: Center(
              child: Text('Tapu Kadastro ve OpenStreetMap verileriyle hazırlanmıştır · satın almadan önce teyit edin',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: kSoluk, fontSize: 9, fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Paylaşılacak afiş(ler).
List<Widget> ilanSayfalari(Kayit k, Widget harita) => [_IlanAfis(kayit: k, harita: harita)];

// ---------------------------------------------------------------- karşılaştırma ekranı
class KarsilastirmaSayfasi extends StatefulWidget {
  final List<Kayit> kayitlar;
  const KarsilastirmaSayfasi({super.key, required this.kayitlar});
  @override
  State<KarsilastirmaSayfasi> createState() => _KarsilastirmaSayfasiState();
}

class _KarsilastirmaSayfasiState extends State<KarsilastirmaSayfasi> {
  late final Set<int> _secili;

  @override
  void initState() {
    super.initState();
    _secili = {};
    for (var i = 0; i < widget.kayitlar.length && _secili.length < 3; i++) {
      if (widget.kayitlar[i].analiz != null) _secili.add(i);
    }
  }

  @override
  Widget build(BuildContext context) {
    final secilenler = [for (var i = 0; i < widget.kayitlar.length; i++) if (_secili.contains(i)) widget.kayitlar[i]];
    final sitVar = secilenler.any((k) => (k.analiz?['sit'] as List? ?? const []).isNotEmpty);
    final satirlar = <(IconData, Color, String, String Function(Kayit))>[
      if (sitVar)
        (Icons.account_balance_rounded, kKirmizi, 'Sit / koruma', (k) {
          final l = (k.analiz?['sit'] as List? ?? const []);
          return l.isEmpty ? '' : 'İÇİNDE: ${l.first['tur']}';
        }),
      (Icons.straighten_rounded, kYesil, 'Alan', (k) => k.alan == null ? '—' : '${sayi(k.alan!)} m²'),
      (Icons.grass_rounded, kYesil, 'Nitelik', (k) => _nitelik(k) ?? '—'),
      (Icons.alt_route_rounded, kMavi, 'Ana yol', (k) => _anaYolKisa(k.analiz)),
      (Icons.signpost_rounded, kMavi, 'Kadastro yolu', (k) => _kadastroKisa(k.analiz)),
      (Icons.add_road_rounded, kMavi, 'Asfalt', (k) => _asfaltKisa(k.analiz)),
      (Icons.holiday_village_rounded, kMor, 'Köy', (k) => _merkezKisa(_merkez(k.analiz, 'koy'))),
      (Icons.groups_rounded, kMor, 'Köy nüfusu', (k) => k.analiz == null ? '—' : _nufusKisa(k.analiz?['koyNufus'] as Map?)),
      (Icons.cottage_rounded, kKehribar, 'Köy yerleşimine',
          (k) => k.analiz?['koyYerlesim'] == null ? '—' : koyYerlesimYazisi(k.analiz?['koyYerlesim'] as Map?)),
      (Icons.location_city_rounded, kMor, 'İlçe merkezi', (k) => _merkezKisa(_merkez(k.analiz, 'ilce'))),
      (Icons.terrain_rounded, kYesil, 'Eğim', (k) => _egimKisa(k.analiz)),
      (Icons.water_rounded, kMavi, 'Dere / çay', (k) => _dereKisa(k.analiz)),
      (Icons.electric_bolt_rounded, kKehribar, 'Elektrik', (k) => k.analiz == null ? '—' : altyapiOzet(k.analiz, 'elektrik', true)),
      (Icons.water_drop_rounded, kMavi, 'Su', (k) => k.analiz == null ? '—' : altyapiOzet(k.analiz, 'su', true)),
    ];
    const sutun = 190.0;
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          _Simge(Icons.compare_arrows_rounded, kMavi, boy: 36),
          SizedBox(width: 12),
          Text('Karşılaştır', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        ]),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          const Text('Karşılaştırılacak parselleri seç (en çok 4)',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < widget.kayitlar.length; i++)
              FilterChip(
                selected: _secili.contains(i),
                showCheckmark: true,
                backgroundColor: kYuzey2,
                selectedColor: kMavi.withValues(alpha: 0.35),
                side: BorderSide(color: _secili.contains(i) ? kMavi : kKenar),
                label: Text(
                    '${widget.kayitlar[i].mahalle} ${widget.kayitlar[i].ada}/${widget.kayitlar[i].parsel}',
                    style: const TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
                onSelected: (v) => setState(() {
                  if (v && _secili.length < 4) {
                    _secili.add(i);
                  } else {
                    _secili.remove(i);
                  }
                }),
              ),
          ]),
          const SizedBox(height: 16),
          if (secilenler.length < 2)
            const _Kart(
                child: Text('En az iki parsel seç.',
                    style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800, fontSize: 16)))
          else
            _Kart(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const SizedBox(width: 130),
                    for (final k in secilenler)
                      SizedBox(
                        width: sutun,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 12, bottom: 10),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('${k.mahalle} ${k.ada}/${k.parsel}',
                                style: const TextStyle(
                                    color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
                            Text(k.ilce, style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
                            if (k.analiz == null)
                              const Text('Analiz yok: parseli açıp analiz et',
                                  style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800, fontSize: 12)),
                          ]),
                        ),
                      ),
                  ]),
                  for (final s in satirlar)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: const BoxDecoration(
                          border: Border(top: BorderSide(color: kKenar))),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(
                          width: 130,
                          child: Row(children: [
                            _Simge(s.$1, s.$2, boy: 28),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(s.$3,
                                    style: const TextStyle(
                                        color: kSoluk, fontWeight: FontWeight.w800, fontSize: 13))),
                          ]),
                        ),
                        for (final k in secilenler)
                          SizedBox(
                            width: sutun,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: Text(s.$4(k),
                                  style: TextStyle(
                                      color: s.$2 == kKirmizi ? kKirmizi : Colors.white,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14.5)),
                            ),
                          ),
                      ]),
                    ),
                ]),
              ),
            ),
          const SizedBox(height: 10),
          const Text('Her hücre ilgili parselin kendi analizinden gelir; "—" o bilgi yok demektir.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w600, fontSize: 13)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- görsel rapor (WhatsApp)
class RaporSayfasi extends StatefulWidget {
  final Kayit kayit;
  final List<List<LatLng>> rings;
  final List<Widget> ekler;
  const RaporSayfasi({super.key, required this.kayit, required this.rings, required this.ekler});
  @override
  State<RaporSayfasi> createState() => _RaporSayfasiState();
}

class _RaporSayfasiState extends State<RaporSayfasi> {
  final _sayfalar = <GlobalKey>[];
  bool _hazirlaniyor = false;

  /// Her sayfa telefon ekranı görüntüsü gibi ayrı bir resim olur; WhatsApp küçültüp yazıları
  /// okunmaz hale getirmesin ve hiçbir bilgi kırpılmasın diye tek uzun resim yapılmaz.
  Future<void> _paylas() async {
    setState(() => _hazirlaniyor = true);
    try {
      // harita karolarının yüklenmesi için bekleme
      await Future.delayed(const Duration(milliseconds: 2500));
      await WidgetsBinding.instance.endOfFrame;
      final klasor = await getTemporaryDirectory();
      final k = widget.kayit;
      final dosyalar = <XFile>[];
      for (var i = 0; i < _sayfalar.length; i++) {
        final ctx = _sayfalar[i].currentContext;
        if (ctx == null) continue;
        final sinir = ctx.findRenderObject() as RenderRepaintBoundary;
        final resim = await sinir.toImage(pixelRatio: 3);
        final veri = await resim.toByteData(format: ui.ImageByteFormat.png);
        if (veri == null) throw 'görsel oluşturulamadı';
        final dosya = File('${klasor.path}/tarla_${k.ada}_${k.parsel}_${i + 1}.png');
        await dosya.writeAsBytes(veri.buffer.asUint8List(), flush: true);
        dosyalar.add(XFile(dosya.path, mimeType: 'image/png'));
      }
      if (dosyalar.isEmpty) throw 'görsel oluşturulamadı';
      await Share.shareXFiles(dosyalar);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Görsel paylaşılamadı: $e')));
      }
    } finally {
      if (mounted) setState(() => _hazirlaniyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kayit;
    final a = k.analiz;
    final p = Map<String, dynamic>.from(k.veri['properties'] ?? {});
    final bitti = a?['bitti'] == true;
    final sayfalar = ilanSayfalari(
        k,
        IgnorePointer(
          child: _Harita(rings: widget.rings, yukseklik: 290, ekler: const [], sade: true),
        ));
    while (_sayfalar.length < sayfalar.length) {
      _sayfalar.add(GlobalKey());
    }
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          _Simge(Icons.image_rounded, kYesil, boy: 36),
          SizedBox(width: 12),
          Text('Görsel rapor', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        ]),
      ),
      body: Column(children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                    'Bu afiş telefon ekranı boyutunda tek resim olarak gönderilir.',
                    style: const TextStyle(color: kSoluk, fontSize: 14, fontWeight: FontWeight.w800)),
              ),
              for (var i = 0; i < sayfalar.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: FittedBox(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: RepaintBoundary(key: _sayfalar[i], child: sayfalar[i]),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: _GradyanDugme(
              yazi: _hazirlaniyor
                  ? 'Görseller hazırlanıyor...'
                  : (bitti ? 'Afişi paylaş (WhatsApp)' : 'Analiz bitmeden paylaşılamaz'),
              ikon: Icons.ios_share_rounded,
              onTap: (_hazirlaniyor || !bitti) ? null : _paylas,
            ),
          ),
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
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF181D38), Color(0xFF0E1124)],
        ),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: kKenar),
        boxShadow: const [
          BoxShadow(color: Color(0x66000000), blurRadius: 24, offset: Offset(0, 10)),
        ],
      ),
      child: child,
    );
  }
}

/// Parlak, degrade dolgulu, hafif ışıltılı simge kutusu
class _Simge extends StatelessWidget {
  final IconData ikon;
  final Color renk;
  final double boy;
  const _Simge(this.ikon, this.renk, {this.boy = 42});
  @override
  Widget build(BuildContext context) {
    final acik = Color.lerp(renk, Colors.white, 0.45)!;
    final koyu = Color.lerp(renk, Colors.black, 0.28)!;
    final r = BorderRadius.circular(boy * 0.3);
    return Container(
      width: boy,
      height: boy,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [acik, renk, koyu],
          stops: const [0, 0.55, 1],
        ),
        borderRadius: r,
        border: Border.all(color: Colors.white.withValues(alpha: 0.28), width: 1),
        boxShadow: [
          BoxShadow(color: renk.withValues(alpha: 0.55), blurRadius: 16, offset: const Offset(0, 5)),
        ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: Stack(alignment: Alignment.center, children: [
          // üst cam parlaması
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: boy * 0.48,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white.withValues(alpha: 0.38), Colors.white.withValues(alpha: 0.04)],
                ),
              ),
            ),
          ),
          Icon(ikon, color: Colors.white, size: boy * 0.58, shadows: [
            Shadow(color: koyu.withValues(alpha: 0.8), blurRadius: 6, offset: const Offset(0, 2)),
          ]),
        ]),
      ),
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
              Opacity(opacity: aktif ? 1 : 0.35, child: _Simge(ikon, renk, boy: 40)),
              const SizedBox(width: 14),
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
