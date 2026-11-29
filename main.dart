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
    final s = sekilOzeti(halkalar(veri['geometry']));
    return sayiOku(s['alan']);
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
          Icon(Icons.landscape_rounded, color: kYesil, size: 30),
          SizedBox(width: 10),
          Text('Tarla Analiz'),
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
            if (_gecmis.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.only(left: 6, bottom: 10),
                child: Text('Son bakılanlar',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: Colors.white)),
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

// ---------------------------------------------------------------- sonuç
class SonucSayfasi extends StatefulWidget {
  final Kayit kayit;
  const SonucSayfasi({super.key, required this.kayit});
  @override
  State<SonucSayfasi> createState() => _SonucSayfasiState();
}

class _SonucSayfasiState extends State<SonucSayfasi> {
  bool _uydu = true;
  bool _calisiyor = false;
  String? _durum;
  List<Emsal> _emsaller = [];

  Kayit get k => widget.kayit;

  @override
  void initState() {
    super.initState();
    _emsalYukle();
    if (k.analiz == null) _calistir();
  }

  Future<void> _emsalYukle() async {
    final l = await EmsalDeposu.kiyas(k);
    if (mounted) setState(() => _emsaller = l);
  }

  Future<void> _calistir() async {
    setState(() {
      _calisiyor = true;
      _durum = 'Analiz başlıyor...';
    });
    final anahtar = await Ayarlar.googleAnahtar();
    final sonuc = await Analiz.calistir(
      rings: halkalar(k.veri['geometry']),
      ilAd: k.il,
      ilceAd: k.ilce,
      googleAnahtar: anahtar,
      durum: (s) {
        if (mounted) setState(() => _durum = s);
      },
    );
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
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text),
              child: const Text('Kaydet')),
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
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Vazgeç')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Ekle')),
        ],
      ),
    );
    if (ok != true) return;
    final a = double.tryParse(m2.text.trim());
    final f = double.tryParse(fiyat.text.trim());
    if (a == null || f == null || a <= 0 || f <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Alan ve fiyatı yazmalısın')));
      }
      return;
    }
    await EmsalDeposu.ekle(Emsal(k.il, k.ilce,
        mah.text.trim().isEmpty ? k.mahalle : mah.text.trim(), a, f,
        not.text.trim(), DateTime.now()));
    await _emsalYukle();
  }

  @override
  Widget build(BuildContext context) {
    final p = Map<String, dynamic>.from(k.veri['properties'] ?? {});
    final rings = halkalar(k.veri['geometry']);
    final sekil = sekilOzeti(rings);
    final alan = k.alan;
    final a = k.analiz;
    final merkezLat = sayiOku(sekil['merkezLat']);
    final merkezLon = sayiOku(sekil['merkezLon']);

    return Scaffold(
      appBar: AppBar(
        title: Text('${k.ada}/${k.parsel}'),
        actions: [
          IconButton(
            tooltip: 'Analizi yenile',
            icon: const Icon(Icons.refresh_rounded, color: kSoluk),
            onPressed: _calisiyor ? null : _calistir,
          ),
          IconButton(
            tooltip: 'Koordinatı kopyala',
            icon: const Icon(Icons.copy_rounded, color: kSoluk),
            onPressed: merkezLat == null
                ? null
                : () {
                    Clipboard.setData(ClipboardData(
                        text:
                            '${merkezLat.toStringAsFixed(6)}, ${merkezLon!.toStringAsFixed(6)}'));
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
            _harita(rings)
          else
            const _Kart(
                child: Text('Bu parselin sınır çizimi gelmedi.',
                    style: TextStyle(color: kKehribar))),
          const SizedBox(height: 12),
          if (merkezLat != null && merkezLon != null)
            Row(children: [
              Expanded(
                child: _KucukDugme(
                  yazi: 'Google Haritalar',
                  ikon: Icons.navigation_rounded,
                  renk: kMavi,
                  onTap: () => _ac(Uri.parse(
                      'https://www.google.com/maps/search/?api=1&query=$merkezLat,$merkezLon')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _KucukDugme(
                  yazi: 'Google Earth',
                  ikon: Icons.public_rounded,
                  renk: kYesil,
                  onTap: () => _ac(Uri.parse(
                      'https://earth.google.com/web/@$merkezLat,$merkezLon,300a,900d,35y,0h,45t,0r')),
                ),
              ),
            ]),
          const SizedBox(height: 14),
          if (_calisiyor)
            _Kart(
              child: Row(children: [
                const SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(
                        color: kYesil, strokeWidth: 3)),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(_durum ?? 'Analiz ediliyor...',
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Colors.white)),
                ),
              ]),
            ),
          if (_calisiyor) const SizedBox(height: 12),
          _OzetKarti(p: p, alan: alan, sekil: sekil, analiz: a),
          const SizedBox(height: 12),
          _UyariKarti(analiz: a),
          const SizedBox(height: 12),
          _FiyatKarti(
            kayit: k,
            alan: alan,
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
          if (a != null) ...[
            const SizedBox(height: 12),
            _UlasimKarti(analiz: a),
            const SizedBox(height: 12),
            _CevreKarti(analiz: a),
          ],
          const SizedBox(height: 12),
          _TkgmKarti(p: p),
          if (a != null && (a['hatalar'] as List? ?? const []).isNotEmpty) ...[
            const SizedBox(height: 12),
            _Kart(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Alınamayan veriler',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: kKehribar)),
                    const SizedBox(height: 8),
                    for (final h in (a['hatalar'] as List))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(h.toString(),
                            style: const TextStyle(
                                color: kSoluk,
                                fontWeight: FontWeight.w700,
                                fontSize: 13)),
                      ),
                    const Text('Sağ üstteki yenile düğmesiyle tekrar dene.',
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w800)),
                  ]),
            ),
          ],
          const SizedBox(height: 16),
          const Text(
            'Kaynaklar: Tapu ve Kadastro (parsel), OpenStreetMap katkıcıları (yol, yerleşim, çevre), OSRM (araçla mesafe), Copernicus / Google (yükseklik). Harita verisi köylerde eksik olabilir; uydu görüntüsüyle karşılaştır.',
            style: TextStyle(
                fontSize: 13, color: kSoluk, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _harita(List<List<LatLng>> rings) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: SizedBox(
        height: 340,
        child: Stack(children: [
          FlutterMap(
            options: MapOptions(
              initialCameraFit: CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(rings.expand((r) => r).toList()),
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
              ikon: _uydu ? Icons.map_rounded : Icons.satellite_alt_rounded,
              onTap: () => setState(() => _uydu = !_uydu),
            ),
          ),
          Positioned(
            bottom: 6,
            left: 10,
            child: Text(
                _uydu ? 'Uydu: Esri World Imagery' : '© OpenStreetMap katkıcıları',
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
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Icon(ikon, color: renk, size: 28),
        const SizedBox(width: 10),
        Expanded(
          child: Text(yazi,
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: Colors.white)),
        ),
      ]),
    );
  }
}

class _OzetKarti extends StatelessWidget {
  final Map<String, dynamic> p;
  final double? alan;
  final Map<String, dynamic> sekil;
  final Map<String, dynamic>? analiz;
  const _OzetKarti(
      {required this.p,
      required this.alan,
      required this.sekil,
      required this.analiz});

  @override
  Widget build(BuildContext context) {
    final seviye = sekil['seviye'] as int? ?? 0;
    final sekilRenk = seviye == 3 ? kYesil : (seviye == 2 ? kKehribar : kKirmizi);
    final egim = analiz?['egim'] as Map?;
    String egimYazi = analiz == null ? 'hesaplanıyor...' : 'alınamadı';
    Color egimRenk = kSoluk;
    if (egim != null) {
      final y = sayiOku(egim['yuzde']) ?? 0;
      final sinif = y < 2
          ? 'Düz'
          : y < 6
              ? 'Hafif eğimli'
              : y < 12
                  ? 'Orta eğimli'
                  : y < 20
                      ? 'Dik'
                      : 'Çok dik';
      egimRenk = y < 6 ? kYesil : (y < 12 ? kKehribar : kKirmizi);
      final baki = egim['baki'] == 'düz' ? '' : ', ${egim['baki']}e bakıyor';
      egimYazi =
          '$sinif (~%${sayi(y, ondalik: 1)}$baki) · rakım ${sayi(sayiOku(egim['rakim']) ?? 0)} m';
      if (egim['cevreEgimi'] == true) egimYazi += ' · çevre arazinin eğimi';
    }
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: _MiniBilgi(
              baslik: 'Alan',
              deger: alan == null ? '—' : '${sayi(alan!)} m²',
              alt: alan == null ? '' : '${sayi(alan! / 1000, ondalik: 2)} dönüm',
              renk: kYesil,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _MiniBilgi(
              baslik: 'Nitelik',
              deger: (p['nitelik'] ?? '—').toString(),
              alt: (p['mevkii'] ?? p['mevki'] ?? '').toString(),
              renk: kKehribar,
            ),
          ),
        ]),
        const SizedBox(height: 14),
        _RenkliSatir(
          ikon: Icons.pentagon_rounded,
          renk: sekilRenk,
          baslik: 'Şekil',
          yazi: sekil.isEmpty
              ? '—'
              : '${sekil['etiket']} · yaklaşık ${sayi(sayiOku(sekil['uzun']) ?? 0)} × ${sayi(sayiOku(sekil['kisa']) ?? 0)} m',
        ),
        _RenkliSatir(
          ikon: Icons.terrain_rounded,
          renk: egimRenk,
          baslik: 'Eğim',
          yazi: egimYazi,
        ),
        if (egim != null)
          Padding(
            padding: const EdgeInsets.only(left: 38, top: 2),
            child: Text('Kaynak: ${egim['kaynak']}',
                style: const TextStyle(
                    fontSize: 12, color: kSoluk, fontWeight: FontWeight.w600)),
          ),
      ]),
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
            child: Text('Harita verisinde göze çarpan bir sorun görünmedi.',
                style: TextStyle(color: kYesil, fontWeight: FontWeight.w800)),
          ),
        const Text(
          'Kesin ret kontrolü: Hisseli tapu, sit alanı, şerh/ipotek bu servislerde görünmez. Satıcıdan e-Devlet tapu kaydını iste ve beyanlar hanesine bak.',
          style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800, fontSize: 14),
        ),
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
    final birim = (fiyat != null && alan != null && alan! > 0) ? fiyat / alan! : null;
    final koyde = emsaller.where((e) => e.mahalle == kayit.mahalle).toList();
    List<Emsal> kullanilan;
    String kapsam;
    if (koyde.length >= 3) {
      kullanilan = koyde;
      kapsam = '${kayit.mahalle} içindeki ${koyde.length} emsal';
    } else {
      kullanilan = emsaller;
      kapsam = '${kayit.ilce} ilçesindeki ${emsaller.length} emsal';
    }
    final yeterli = kullanilan.length >= 3;
    final orta = yeterli ? ortanca(kullanilan.map((e) => e.birim).toList()) : null;

    Widget? karar;
    if (birim != null && orta != null && orta > 0) {
      final fark = (birim / orta - 1) * 100;
      String yazi;
      Color renk;
      if (fark < -15) {
        yazi = 'UYGUN · emsallerden %${sayi(fark.abs())} ucuz';
        renk = kYesil;
      } else if (fark > 15) {
        yazi = 'PAHALI · emsallerden %${sayi(fark)} pahalı';
        renk = kKirmizi;
      } else {
        yazi = 'NORMAL · emsallere yakın (%${fark >= 0 ? '+' : '−'}${sayi(fark.abs())})';
        renk = kMavi;
      }
      karar = Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: renk.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: renk),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(yazi,
              style: TextStyle(color: renk, fontWeight: FontWeight.w900, fontSize: 18)),
          const SizedBox(height: 4),
          Text('Kıyas: $kapsam, ortanca ${sayi(orta)} TL/m²',
              style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
          if (fark < -15)
            const Text('Çok ucuzsa nedenini araştır (yol, hisse, imar).',
                style: TextStyle(color: kKehribar, fontWeight: FontWeight.w800)),
        ]),
      );
    }

    final liste = [...kullanilan]..sort((a, b) => b.tarih.compareTo(a.tarih));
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
        if (karar != null) karar,
        if (!yeterli)
          Text(
            'Kıyas için bu ilçeden en az 3 emsal lazım (şu an ${emsaller.length}). Gördüğün ilanları "Emsal ekle" ile gir; fiyat girdiğin diğer parseller de otomatik emsal olur.',
            style: const TextStyle(color: kKehribar, fontWeight: FontWeight.w800),
          ),
        const SizedBox(height: 12),
        if (liste.isNotEmpty) ...[
          const Text('Emsaller',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: kSoluk)),
          const SizedBox(height: 6),
          for (final e in liste.take(10))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${e.mahalle} · ${sayi(e.m2)} m²',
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
                  yazi: 'Emsal ekle',
                  ikon: Icons.add_rounded,
                  renk: kMavi,
                  onTap: onEmsalEkle)),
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
          'Eşik: emsal ortancasından %15 ucuz = uygun, %15 pahalı = pahalı (uygulamanın kuralı).',
          style: TextStyle(fontSize: 12, color: kSoluk, fontWeight: FontWeight.w600),
        ),
      ]),
    );
  }
}

class _UlasimKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _UlasimKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final yol = analiz['yol'] as Map? ?? const {};
    final asfalt = yol['asfalt'] as Map?;
    final her = yol['herhangi'] as Map?;
    final merkezler = (analiz['merkezler'] as List? ?? const []);
    String yolYazi(Map? m) {
      if (m == null) return 'bulunamadı';
      final ad = (m['ad'] ?? '').toString();
      return '${mesafe(m['m'])} · ${m['tur']}${ad.isEmpty ? '' : ' ($ad)'}';
    }

    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.alt_route_rounded, kMavi, 'Yol ve uzaklıklar'),
        _RenkliSatir(
            ikon: Icons.add_road_rounded,
            renk: kMavi,
            baslik: 'En yakın asfalt yol',
            yazi: yolYazi(asfalt)),
        _RenkliSatir(
            ikon: Icons.route_rounded,
            renk: kMavi,
            baslik: 'En yakın yol (her tür)',
            yazi: yolYazi(her)),
        if (analiz['yerlesikAlan'] != null)
          _RenkliSatir(
              ikon: Icons.home_work_rounded,
              renk: kKehribar,
              baslik: 'Yerleşik alanın sınırı (yaklaşık imar)',
              yazi: mesafe(analiz['yerlesikAlan'])),
        const SizedBox(height: 8),
        if (merkezler.isEmpty)
          const Text('Yakında yerleşim bulunamadı.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
        for (final m in merkezler)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: kMor.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.location_on_rounded, color: kMor, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text((m['ad'] ?? '').toString(),
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17)),
                  Text((m['etiket'] ?? '').toString(),
                      style: const TextStyle(
                          color: kSoluk, fontWeight: FontWeight.w700, fontSize: 13)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(
                    m['yolM'] != null
                        ? '${mesafe(m['yolM'])} · ${sure(m['dk'])}'
                        : mesafe(m['kusM']),
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
                Text(
                    m['yolM'] != null
                        ? 'araçla · kuş uçuşu ${mesafe(m['kusM'])}'
                        : 'kuş uçuşu',
                    style: const TextStyle(
                        color: kSoluk, fontWeight: FontWeight.w700, fontSize: 12)),
              ]),
            ]),
          ),
      ]),
    );
  }
}

class _CevreKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _CevreKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final b = analiz['binalar'] as Map? ?? const {};
    final cevre = (analiz['cevre'] as List? ?? const []);
    final dere = analiz['dere'] as Map?;
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.radar_rounded, kYesil, 'Çevrede ne var'),
        _RenkliSatir(
          ikon: Icons.house_rounded,
          renk: kKehribar,
          baslik: 'Çevredeki binalar',
          yazi:
              '250 m: ${b['250'] ?? 0} · 500 m: ${b['500'] ?? 0} · 1 km: ${b['1000'] ?? 0}',
        ),
        if (b['enYakin'] != null)
          _RenkliSatir(
              ikon: Icons.near_me_rounded,
              renk: kKehribar,
              baslik: 'En yakın bina',
              yazi: mesafe(b['enYakin'])),
        if (analiz['hat'] != null)
          _RenkliSatir(
              ikon: Icons.electric_bolt_rounded,
              renk: kKehribar,
              baslik: 'Elektrik hattı',
              yazi: mesafe(analiz['hat'])),
        if (dere != null)
          _RenkliSatir(
              ikon: Icons.water_rounded,
              renk: kMavi,
              baslik: 'Dere / kanal',
              yazi:
                  '${mesafe(dere['m'])}${dere['ad'] != null ? ' (${dere['ad']})' : ''}'),
        const SizedBox(height: 8),
        if (cevre.isEmpty)
          const Text('6 km içinde haritada kayıtlı işletme/tesis yok.',
              style: TextStyle(color: kSoluk, fontWeight: FontWeight.w700)),
        for (final c in cevre)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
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
                        : kSoluk,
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
      ]),
    );
  }
}

class _RenkliSatir extends StatelessWidget {
  final IconData ikon;
  final Color renk;
  final String baslik, yazi;
  const _RenkliSatir(
      {required this.ikon,
      required this.renk,
      required this.baslik,
      required this.yazi});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(ikon, color: renk, size: 26),
        const SizedBox(width: 12),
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
      {required this.baslik,
      required this.deger,
      required this.alt,
      required this.renk});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: kYuzey2, borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(baslik,
            style: const TextStyle(
                fontSize: 13, fontWeight: FontWeight.w800, color: kSoluk)),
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
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w800, color: renk)),
      ]),
    );
  }
}

class _DiyalogAlani extends StatelessWidget {
  final TextEditingController ctrl;
  final String etiket;
  final bool sayi;
  const _DiyalogAlani(
      {required this.ctrl, required this.etiket, this.sayi = false});
  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: ctrl,
      keyboardType: sayi ? TextInputType.number : TextInputType.text,
      inputFormatters: sayi ? [FilteringTextInputFormatter.digitsOnly] : null,
      style: const TextStyle(
          fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
      decoration: InputDecoration(
        labelText: etiket,
        filled: true,
        fillColor: kYuzey2,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none),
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
