import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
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

class _OnemliYerlerKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  final VoidCallback onEkle;
  final void Function(Map) onSil;
  const _OnemliYerlerKarti({required this.analiz, required this.onEkle, required this.onSil});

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
          ikon = tur.startsWith('Plaj')
              ? Icons.beach_access_rounded
              : tur.startsWith('Havalimanı')
                  ? Icons.flight_rounded
                  : tur.startsWith('Liman')
                      ? Icons.directions_boat_rounded
                      : tur.startsWith('Organize')
                          ? Icons.factory_rounded
                          : Icons.account_balance_rounded;
          renk = kMavi;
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
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: renk.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12)),
            child: Icon(ikon, color: renk, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text((m['ad'] ?? '').toString(),
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17)),
              Text(
                  nufus == null
                      ? (m['etiket'] ?? '').toString()
                      : '${m['etiket']} · nüfus ${sayi(nufus['nufus'] as num)}${(nufus['yil'] ?? '').toString().isEmpty ? '' : ' (${nufus['yil']})'}',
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
          if (grup == 'ozel')
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close_rounded, color: kSoluk, size: 20),
              onPressed: () => onSil(m),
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
        if (ozel.isNotEmpty) ...[altBaslik('Senin eklediklerin'), ...ozel.map(satir)],
        if (koyNufus == null && analiz['bitti'] == true)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Köy nüfusu açık kaynakta bulunamadı.',
                style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800)),
          ),
        const SizedBox(height: 4),
        _KucukDugme(
            yazi: 'Önemli yer ekle (ör. Assos, Geyikli)',
            ikon: Icons.add_location_alt_rounded,
            renk: kYesil,
            onTap: onEkle),
        const SizedBox(height: 8),
        Text(
          'Eklediğin yerler bu ildeki bütün parsellerde görünür. Araç mesafesi OSRM ile yol ağından hesaplanır. Nüfus kaynağı: ${koyNufus?['kaynak'] ?? ilceNufus?['kaynak'] ?? '—'}; yılı yanında yazar, en son TÜİK rakamı olmayabilir.',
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
                  const SizedBox(height: 12),
                  _SayiAlani(ctrl: _fiyat, etiket: 'İlan fiyatı (TL) – isteğe bağlı'),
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
    if (a == null || a['surum'] != 13 || a['bitti'] != true) _calistir();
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
    final ozelYerler = await OnemliYerDeposu.oku(k.il);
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
        'surum': 13,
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
        title: const Text('Önemli yer ekle',
            style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${k.il} ilinde aranır. Örnek: Assos, Geyikli, Ayvacık',
              style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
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
      yer = await Analiz.adresBul('${ad.trim()}, ${k.il}');
      yer ??= await Analiz.adresBul('${ad.trim()}, Türkiye');
    } catch (_) {}
    if (yer == null) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('"${ad.trim()}" bulunamadı')));
      }
      return;
    }
    final kayitli = {'ad': ad.trim(), 'lat': yer['lat'], 'lon': yer['lon']};
    final liste = await OnemliYerDeposu.oku(k.il);
    liste.add(kayitli);
    await OnemliYerDeposu.yaz(k.il, liste);
    final m = <String, dynamic>{
      ...kayitli,
      'etiket': 'Senin eklediğin yer',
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
    final liste = await OnemliYerDeposu.oku(k.il);
    liste.removeWhere((e) => e['ad'] == m['ad']);
    await OnemliYerDeposu.yaz(k.il, liste);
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
          _Harita(rings: rings, yukseklik: 340, ekler: a == null ? const [] : _katmanlar(a)),
          const SizedBox(height: 8),
          const _Lejant([
            (Color(0xFF2EE6A6), 'Kadastro yolu'),
            (Color(0xFFFF9F43), 'Özel parselden geçen yol'),
            (Color(0xFFFFB84D), 'Yapı (numaralı)'),
            (Color(0xFFB57BFF), 'Tesis'),
            (Color(0xFF3DDC84), 'Orman parseli'),
            (Color(0xB3FFFFFF), 'Komşu parsel'),
          ]),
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
          _OzetKarti(kayit: k, p: p, analiz: a, emsaller: _emsaller, git: _git),
          bosluk,
          _UyariKarti(analiz: a),
          if (a != null && a['erisim'] != null) ...[
            bosluk,
            KeyedSubtree(key: _bolumler['yol'], child: _ErisimKarti(analiz: a)),
            if (a['yollar'] != null) ...[bosluk, _YollarKarti(analiz: a)],
            bosluk,
            KeyedSubtree(
              key: _bolumler['merkez'],
              child: a['merkezler'] != null
                  ? _OnemliYerlerKarti(analiz: a, onEkle: _yerEkle, onSil: _yerSil)
                  : const _BekleKarti('Önemli yerlere uzaklık hesaplanıyor...'),
            ),
            bosluk,
            KeyedSubtree(
              key: _bolumler['cevre'],
              child: a['komsular'] != null
                  ? _KomsularKarti(analiz: a)
                  : const _BekleKarti('Çevredeki parseller Tapu Kadastro\'ya soruluyor...'),
            ),
            if (a['yapilar'] != null && !osmYok(a) && ((a['yapiSayisi'] as Map?)?['1000'] ?? 0) > 0)
              ...[bosluk, _YapilarKarti(analiz: a)],
            bosluk,
            KeyedSubtree(key: _bolumler['altyapi'], child: _AltyapiKarti(analiz: a)),
            bosluk,
            KeyedSubtree(
                key: _bolumler['imar'], child: _ImarKarti(analiz: a, rings: rings)),
            bosluk,
            _TesislerKarti(analiz: a),
            bosluk,
            KeyedSubtree(
              key: _bolumler['egim'],
              child: (a['egim'] != null || a['bitti'] == true)
                  ? _EgimKarti(analiz: a)
                  : const _BekleKarti('Eğim hesaplanıyor...'),
            ),
          ],
          bosluk,
          KeyedSubtree(
            key: _bolumler['fiyat'],
            child: _FiyatKarti(
              kayit: k,
              alan: k.alan,
              emsaller: _emsaller,
              onFiyat: _fiyatGir,
              onEmsalEkle: _emsalEkle,
              onEmsalSil: (e) async {
                await EmsalDeposu.sil(e);
                await _emsalYukle();
              },
              onIlanAra: () => _ac(Uri.https('www.google.com', '/search', {
                'q': 'satılık tarla ${k.mahalle} ${k.ilce} ${k.il}',
              })),
            ),
          ),
          bosluk,
          _TkgmKarti(p: p),
          bosluk,
          _KucukDugme(
            yazi: 'WhatsApp\'tan gönder',
            ikon: Icons.send_rounded,
            renk: kYesil,
            onTap: () => whatsappGonder(context, k),
          ),
          bosluk,
          _KucukDugme(
            yazi: 'İmar durumu (e-Plan)',
            ikon: Icons.apartment_rounded,
            renk: kMor,
            onTap: () => _ac(Uri.parse('https://e-plan.gov.tr/e-plan/html/imarDurumu.html')),
          ),
          if (a != null && (a['hatalar'] as List? ?? const []).isNotEmpty) ...[
            bosluk,
            _HataKarti(hatalar: (a['hatalar'] as List).map((e) => e.toString()).toList()),
          ],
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
    Color renk(dynamic kad) => kad == true
        ? const Color(0xFF2EE6A6)
        : (kad == false ? const Color(0xFFFF9F43) : kSoluk);
    final yollar = (a['yollar'] as List? ?? const []);
    final kenarlar = (a['kenarlar'] as List? ?? const []);
    final yapilar = (a['yapilar'] as List? ?? const []);
    final cevre = (a['cevre'] as List? ?? const []);
    final e = a['egim'] as Map?;
    LatLng ll(Map m) => LatLng((m['lat'] as num).toDouble(), (m['lon'] as num).toDouble());
    Marker yuvarlak(LatLng p, Color c, Widget icerik, {double boyut = 26}) => Marker(
          point: p,
          width: boyut,
          height: boyut,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
                shape: BoxShape.circle, color: c, border: Border.all(color: Colors.white, width: 2)),
            child: icerik,
          ),
        );
    final komsular = (a['komsular'] as List? ?? const []);
    Color grupRengi(dynamic g) => g == 'yapi'
        ? kKehribar
        : g == 'orman'
            ? const Color(0xFF3DDC84)
            : g == 'kamu'
                ? kMavi
                : Colors.white70;
    return [
      PolylineLayer(polylines: [
        for (final kp in komsular)
          if (kp['cizgi'] is List && (kp['cizgi'] as List).length > 2)
            Polyline(
              points: [
                for (final p in (kp['cizgi'] as List))
                  LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble())
              ],
              color: grupRengi(kp['grup']),
              strokeWidth: 2,
            ),
      ]),
      PolylineLayer(polylines: [
        for (final y in yollar)
          if (y['cizgi'] is List)
            Polyline(
              points: [
                for (final p in (y['cizgi'] as List))
                  LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble())
              ],
              color: renk(y['kadastro']),
              strokeWidth: 5,
            ),
      ]),
      MarkerLayer(markers: [
        for (final n in ((a['koyYerlesim'] as Map?)?['noktalar'] as List? ?? const []))
          Marker(
            point: ll(n as Map),
            width: 10,
            height: 10,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: n['d'] == 'parsel' ? Colors.white : kKehribar,
                border: Border.all(color: Colors.black54, width: 1),
              ),
            ),
          ),
        if ((a['koyYerlesim'] as Map?)?['lat'] != null)
          yuvarlak(ll(a['koyYerlesim'] as Map), kKehribar,
              const Icon(Icons.cottage_rounded, color: Colors.black, size: 15),
              boyut: 26),
        for (final kn in kenarlar)
          if (kn['durum'] == 'bos')
            yuvarlak(ll(kn as Map), kn['dere'] == true ? kMavi : const Color(0xFF2EE6A6),
                const SizedBox(), boyut: 16),
        for (final c in cevre)
          if ((c['m'] as num) < 3000)
            Marker(
              point: ll(c as Map),
              width: 26,
              height: 26,
              child: const Icon(Icons.location_on_rounded, color: kMor, size: 26),
            ),
        for (var i = 0; i < yapilar.length; i++)
          yuvarlak(
              ll(yapilar[i] as Map),
              kKehribar,
              Text('${i + 1}',
                  style: const TextStyle(
                      color: Colors.black, fontWeight: FontWeight.w900, fontSize: 12))),
        if (e != null && e['enYuksek'] is Map)
          yuvarlak(ll(e['enYuksek'] as Map), kKirmizi,
              const Icon(Icons.arrow_upward_rounded, color: Colors.black, size: 16),
              boyut: 24),
        if (e != null && e['enAlcak'] is Map)
          yuvarlak(ll(e['enAlcak'] as Map), kMavi,
              const Icon(Icons.arrow_downward_rounded, color: Colors.black, size: 16),
              boyut: 24),
      ]),
    ];
  }
}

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

class _OzetKarti extends StatelessWidget {
  final Kayit kayit;
  final Map<String, dynamic> p;
  final Map<String, dynamic>? analiz;
  final List<Emsal> emsaller;
  final void Function(String) git;
  const _OzetKarti(
      {required this.kayit,
      required this.p,
      required this.analiz,
      required this.emsaller,
      required this.git});

  @override
  Widget build(BuildContext context) {
    final a = analiz;
    final alan = kayit.alan;
    final e = a?['erisim'] as Map?;
    final merkezler = (a?['merkezler'] as List? ?? const []);
    final bitti = a?['bitti'] == true;
    Map? merkezBul(String grup) {
      for (final m in merkezler) {
        if (m['grup'] == grup) return m as Map;
      }
      return null;
    }

    String merkezYazi(Map? m) {
      if (m == null) return (a?['merkezler'] == null && !bitti) ? 'hesaplanıyor...' : 'bulunamadı';
      return m['yolM'] != null
          ? '${m['ad']} · ${mesafe(m['yolM'])}, ${sure(m['dk'])}'
          : '${m['ad']} · kuş uçuşu ${mesafe(m['kusM'])}';
    }

    final koy = merkezBul('koy');
    final ilce = merkezBul('ilce');
    final nufus = a?['koyNufus'] as Map?;
    String nufusYazi(Map? n) {
      if (n == null) return bitti ? 'nüfus bilgisi yok' : 'nüfus aranıyor...';
      final yil = (n['yil'] ?? '').toString();
      return 'nüfus ${sayi(n['nufus'] as num)}${yil.isEmpty ? '' : ' ($yil)'}';
    }
    final komsular = (a?['komsular'] as List? ?? const []);
    final yapiliKomsu = komsular.where((m) => m['grup'] == 'yapi').toList();
    final ormanKomsu = komsular.where((m) => m['grup'] == 'orman').toList();
    final egim = a?['egim'] as Map?;
    String kadastroYazi() {
      if (e == null) return '—';
      if (e['durum'] == 'bilinmiyor') return 'Kontrol edilemedi';
      if (e['durum'] == 'kadastro') return 'Cephesi var';
      if (e['kadastroYolM'] != null) return '${mesafe(e['kadastroYolM'])} uzakta';
      return '1,5 km içinde bulunamadı';
    }

    String egimYazi() {
      if (egim == null) return a == null ? 'hesaplanıyor...' : 'alınamadı';
      final y = sayiOku(egim['yuzde']) ?? 0;
      final baki = egim['baki'] == 'düz' ? '' : ', ${yoneBakar('${egim['baki']}')}';
      return '${egimSinifi(y)} · ~%${sayi(y, ondalik: 1)}$baki';
    }

    String asfaltYazi() {
      if (osmYok(a)) return 'Harita verisi alınamadı';
      final asf = e?['asfalt'] as Map?;
      if (asf == null) return '8 km içinde haritada asfalt yol yok';
      final ad = (asf['ad'] ?? '').toString();
      return '${mesafe(asf['m'])} · ${asf['tur']}${ad.isEmpty ? '' : ' ($ad)'}';
    }

    final fiyat = kayit.fiyat;
    final birim = (fiyat != null && alan != null && alan > 0) ? fiyat / alan : null;
    final karar = fiyatKarari(kayit, birim, emsaller);
    final yuk = a == null ? 'hesaplanıyor...' : null;
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: _MiniBilgi(
              baslik: 'Alan',
              deger: alan == null ? '—' : '${sayi(alan)} m²',
              alt: alan == null ? '' : '${sayi(alan / 1000, ondalik: 2)} dönüm',
              renk: kYesil,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _MiniBilgi(
              baslik: 'Tapudaki nitelik',
              deger: (p['nitelik'] ?? '—').toString(),
              alt: (p['mevkii'] ?? '').toString(),
              renk: kKehribar,
            ),
          ),
        ]),
        const SizedBox(height: 8),
        _OzetSatiri(
            ikon: Icons.directions_car_rounded,
            renk: erisimRengi(e),
            baslik: 'Araçla ulaşım (tapuya göre)',
            yazi: yuk ?? erisimYazisi(e),
            onTap: () => git('yol')),
        _OzetSatiri(
            ikon: Icons.signpost_rounded,
            renk: kYesil,
            baslik: 'Kadastro yolu',
            yazi: yuk ?? kadastroYazi(),
            onTap: () => git('yol')),
        _OzetSatiri(
            ikon: Icons.add_road_rounded,
            renk: kMavi,
            baslik: 'Asfalt yola',
            yazi: yuk ?? asfaltYazi(),
            onTap: () => git('yol')),
        _OzetSatiri(
            ikon: Icons.holiday_village_rounded,
            renk: kMor,
            baslik: 'Bağlı olduğu köy · ${nufusYazi(nufus)}',
            yazi: yuk ?? merkezYazi(koy),
            onTap: () => git('merkez')),
        if (koy != null)
          _OzetSatiri(
              ikon: Icons.cottage_rounded,
              renk: kKehribar,
              baslik: 'Köy yerleşiminin başladığı yer (tapuya göre)',
              yazi: a?['koyYerlesim'] == null && bitti
                  ? 'ölçülemedi'
                  : koyYerlesimYazisi(a?['koyYerlesim'] as Map?),
              onTap: () => git('cevre')),
        _OzetSatiri(
            ikon: Icons.location_city_rounded,
            renk: kMor,
            baslik: 'İlçe merkezine · ${nufusYazi(a?['ilceNufus'] as Map?)}',
            yazi: yuk ?? merkezYazi(ilce),
            onTap: () => git('merkez')),
        _OzetSatiri(
            ikon: Icons.house_rounded,
            renk: kKehribar,
            baslik: 'Çevredeki yapılı parseller (tapuya göre)',
            yazi: yuk ??
                (a?['komsular'] == null && !bitti
                    ? 'hesaplanıyor...'
                    : yapiliKomsu.isEmpty
                    ? 'Sorulan çevre parsellerinde tapuda yapı kaydı yok'
                    : '${mesafe(yapiliKomsu.first['m'])} · ${yapiliKomsu.first['nitelik']}'),
            onTap: () => git('cevre')),
        for (final x in (a?['sit'] as List? ?? const []))
          _OzetSatiri(
              ikon: Icons.account_balance_rounded,
              renk: kKirmizi,
              baslik: 'SİT / KORUMA ALANI İÇİNDE',
              yazi: (x['ad'] ?? '').toString().isEmpty ? '${x['tur']}' : '${x['ad']} · ${x['tur']}',
              onTap: () {}),
        _OzetSatiri(
            ikon: Icons.architecture_rounded,
            renk: kYesil,
            baslik: 'Çevre düzeni planında',
            yazi: planOzet(a, bitti),
            onTap: () => git('imar')),
        _OzetSatiri(
            ikon: Icons.electric_bolt_rounded,
            renk: kKehribar,
            baslik: 'Elektrik',
            yazi: yuk ?? altyapiOzet(a, 'elektrik', bitti),
            onTap: () => git('altyapi')),
        _OzetSatiri(
            ikon: Icons.water_drop_rounded,
            renk: kMavi,
            baslik: 'Su kaynağı / şebeke',
            yazi: yuk ?? altyapiOzet(a, 'su', bitti),
            onTap: () => git('altyapi')),
        _OzetSatiri(
            ikon: Icons.water_rounded,
            renk: kMavi,
            baslik: 'Dere / çay / nehir',
            yazi: yuk ??
                (osmYok(a)
                    ? 'Harita verisi alınamadı'
                    : (a?['sular'] as List? ?? const []).isEmpty
                        ? (a?['sular'] == null && !bitti
                            ? 'hesaplanıyor...'
                            : '3 km içinde haritada su yolu yok')
                        : suYazisi((a!['sular'] as List).first as Map)),
            onTap: () => git('cevre')),
        if (ormanKomsu.isNotEmpty)
          _OzetSatiri(
              ikon: Icons.forest_rounded,
              renk: kYesil,
              baslik: 'Orman parseli (tapuya göre)',
              yazi: '${mesafe(ormanKomsu.first['m'])} · ada/parsel ${ormanKomsu.first['adaParsel']}',
              onTap: () => git('cevre')),
        _OzetSatiri(
            ikon: Icons.terrain_rounded,
            renk: egimRenk(sayiOku(egim?['yuzde'])),
            baslik: 'Eğim',
            yazi: egimYazi(),
            onTap: () => git('egim')),
        _OzetSatiri(
            ikon: Icons.payments_rounded,
            renk: karar?.$2 ?? kSoluk,
            baslik: 'm² fiyatı',
            yazi: birim == null
                ? 'İlan fiyatı girilmedi'
                : '${sayi(birim)} TL · ${karar?.$1 ?? 'kıyas için emsal yok'}',
            onTap: () => git('fiyat')),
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
        Text(erisimYazisi(e),
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: erisimRengi(e))),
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
        if (durum == 'kadastro' && e['kadastroYolTur'] == null)
          const _RenkliSatir(
              ikon: Icons.signpost_rounded,
              renk: kYesil,
              baslik: 'Cephedeki yol (haritada)',
              yazi: 'Haritada çizili değil; kadastro yolu açılmamış ya da işlenmemiş olabilir'),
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
        _RenkliSatir(
          ikon: Icons.add_road_rounded,
          renk: kMavi,
          baslik: 'En yakın asfalt yol',
          yazi: osmYok(analiz)
              ? 'Harita verisi alınamadı'
              : asfalt == null
              ? '8 km içinde haritada asfalt yol yok'
              : '${mesafe(asfalt['m'])} · ${asfalt['tur']}${(asfalt['ad'] ?? '').toString().isEmpty ? '' : ' (${asfalt['ad']})'}',
        ),
        if (analiz['anaYol'] != null)
          _RenkliSatir(
            ikon: Icons.alt_route_rounded,
            renk: kMavi,
            baslik: 'Otoyol / devlet yolu',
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
        for (final w in (analiz['sular'] as List? ?? const []))
          _RenkliSatir(
              ikon: Icons.water_rounded,
              renk: kMavi,
              baslik: 'Su yolu',
              yazi: suYazisi(w as Map)),
        if (dere == null && !osmYok(analiz))
          const _RenkliSatir(
              ikon: Icons.water_rounded,
              renk: kMavi,
              baslik: 'Su yolu',
              yazi: '3 km içinde haritada dere, çay, nehir yok'),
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
          for (final g in gruplar.take(2))
            if (!l.any((w) => w['grup'] == g.$1))
              _RenkliSatir(
                  ikon: g.$3, renk: g.$4, baslik: g.$2, yazi: 'Yakında haritada kayıtlı yok'),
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
  const _Harita({required this.rings, required this.yukseklik, this.ekler = const []});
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
      borderRadius: BorderRadius.circular(26),
      child: SizedBox(
        height: widget.yukseklik,
        child: Stack(children: [
          FlutterMap(
            options: MapOptions(
              initialCameraFit: CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(tum),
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
            bottom: 6,
            left: 10,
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
        _Simge(ikon, renk, boy: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Text(yazi,
              style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -0.3)),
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
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.terrain_rounded, kYesil, 'Eğim'),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('%${sayi(y, ondalik: 1)}',
              style: TextStyle(
                  fontSize: 46, height: 1, fontWeight: FontWeight.w900, color: renk)),
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(egimSinifi(y),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: renk)),
          ),
        ]),
        const SizedBox(height: 12),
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
        Text('Kaynak: ${e['kaynak']} · ${e['nokta']} nokta ölçüldü',
            style: const TextStyle(fontSize: 13, color: kSoluk, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        const Text(
            'Haritada kırmızı ok en yüksek, mavi ok en alçak ölçüm noktası. Google anahtarı Ayarlar\'dan girilirse Google verisi kullanılır.',
            style: TextStyle(fontSize: 12.5, color: kSoluk, fontWeight: FontWeight.w600)),
      ]),
    );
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
        _Simge(ikon, renk, boy: 36),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(baslik,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w800, color: kSoluk)),
            Text(yazi,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white)),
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
  if (e['durum'] == 'bilinmiyor') return 'Kontrol edilemedi';
  if (e['durum'] == 'kadastro') return 'Cephesi var';
  if (e['kadastroYolM'] != null) return '${mesafe(e['kadastroYolM'])} uzakta';
  return '1,5 km içinde bulunamadı';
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
  return '%${y.toStringAsFixed(1)} · ${egimSinifi(y)}';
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
  if (k.fiyat != null) {
    b.writeln('💰 İlan: ${sayi(k.fiyat!)} TL${_m2Fiyat(k) != null ? ' (${_m2Fiyat(k)})' : ''}');
  }
  for (final x in (a?['sit'] as List? ?? const [])) {
    final ad = (x['ad'] ?? '').toString();
    b.writeln('⛔ *SİT / KORUMA ALANI İÇİNDE*: ${ad.isEmpty ? x['tur'] : '$ad (${x['tur']})'}');
  }
  if (a != null) {
    b.writeln('🚗 Ulaşım: ${erisimYazisi(a['erisim'] as Map?)}');
    b.writeln('🛣️ Kadastro yolu: ${_kadastroKisa(a)}');
    b.writeln('🛤️ Asfalt: ${_asfaltKisa(a)}');
    b.writeln('🏘️ Köy: ${_merkezKisa(_merkez(a, 'koy'))} · nüfus ${_nufusKisa(a['koyNufus'] as Map?)}');
    if (a['koyYerlesim'] != null) {
      b.writeln('🏠 Köy yerleşimi: ${koyYerlesimYazisi(a['koyYerlesim'] as Map?)}');
    }
    b.writeln('🏙️ İlçe: ${_merkezKisa(_merkez(a, 'ilce'))} · nüfus ${_nufusKisa(a['ilceNufus'] as Map?)}');
    b.writeln('⛰️ Eğim: ${_egimKisa(a)}');
    b.writeln('💧 Dere/çay: ${_dereKisa(a)}');
    b.writeln('⚡ Elektrik: ${altyapiOzet(a, 'elektrik', true)}');
    b.writeln('🚰 Su: ${altyapiOzet(a, 'su', true)}');
    b.writeln('📜 Çevre düzeni planı: ${planOzet(a, true)}');
  } else {
    b.writeln('(Analiz henüz yapılmadı.)');
  }
  final r = halkalar(k.veri['geometry']).expand((x) => x).toList();
  if (r.isNotEmpty) {
    final lat = r.map((p) => p.latitude).reduce((x, y) => x + y) / r.length;
    final lon = r.map((p) => p.longitude).reduce((x, y) => x + y) / r.length;
    b.writeln('🗺️ Konum: https://www.google.com/maps?q=${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}');
  }
  b.writeln('Kaynak: Tapu Kadastro, OpenStreetMap, ÇŞB planı (Tarla Analiz)');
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
      (Icons.payments_rounded, kKehribar, 'İlan fiyatı', (k) => k.fiyat == null ? '—' : '${sayi(k.fiyat!)} TL'),
      (Icons.price_change_rounded, kKehribar, 'm² fiyatı', (k) => _m2Fiyat(k) ?? '—'),
      (Icons.directions_car_rounded, kMavi, 'Araçla ulaşım', (k) => erisimYazisi(k.analiz?['erisim'] as Map?)),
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
      (Icons.architecture_rounded, kYesil, 'Çevre düzeni planı', (k) => k.analiz == null ? '—' : planOzet(k.analiz, true)),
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

// ---------------------------------------------------------------- parçalar
class _Kart extends StatelessWidget {
  final Widget child;
  const _Kart({required this.child});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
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
    final acik = Color.lerp(renk, Colors.white, 0.35)!;
    return Container(
      width: boy,
      height: boy,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [acik, renk],
        ),
        borderRadius: BorderRadius.circular(boy * 0.3),
        boxShadow: [
          BoxShadow(color: renk.withValues(alpha: 0.45), blurRadius: 14, offset: const Offset(0, 4)),
        ],
      ),
      child: Icon(ikon, color: Colors.white, size: boy * 0.56),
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
