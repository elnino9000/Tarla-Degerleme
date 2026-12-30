// =====================================================================================
// DEĞİŞMEZ KURAL (kullanıcının isteği):
//  * Uygulama asla öngöremez, tahmin yürütemez. Eğim dışında hiçbir veriyi kendince yorumlayamaz.
//  * Çevrede ev / yapı görünmesi imar olduğu anlamına gelmez (evler kaçak olabilir);
//    köy içi, köy civarı, imarlı gibi hükümler resmi kaynakla teyit edilmeden yazılmaz.
//  * Sorgulanmamış, teyit edilmemiş hiçbir bilgi gösterilmez. Bilgi yoksa "bilgi yok" yazılır.
//  * Veriler kaynağından geldiği gibi gösterilir, kaynağı belirtilir; kendi kuralımızla elenmez.
// =====================================================================================
import 'dart:async';
import 'yol.dart';
import 'kroki.dart';
import 'imar.dart';
import 'imar_form.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'analiz.dart';
import 'bolge.dart';
import 'gorunum3b.dart';
import 'ilerleme.dart';
import 'koy_ozeti.dart';
import 'tkgm_kapi.dart';
part 'inceleme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  ArkaPlan.hazirla();
  ArkaPlan.eskiyiKapat();
  runApp(const TarlaApp());
}

/// Sorgu sürerken başka uygulamaya geçilirse telefon uygulamayı uyutmasın diye
/// bildirimde "Tarla sorgusu sürüyor" gösteren ön plan hizmeti. Sorgu bitince kapanır.
@pragma('vm:entry-point')
void arkaPlanBaslat() => FlutterForegroundTask.setTaskHandler(_BosGorev());

class _BosGorev extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}
  @override
  void onRepeatEvent(DateTime timestamp) {}
  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

class ArkaPlan {
  static void hazirla() {
    try {
      FlutterForegroundTask.initCommunicationPort();
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          // SESSİZ (kullanıcı: "bildirim gelmesin"): Android, arka planda çalışan uygulamanın bir bildirim
          // göstermesini zorunlu tutar. En düşük önemde: ses / titreşim yok, durum çubuğunda simge yok,
          // kilit ekranında görünmez; yalnızca bildirim listesinin en altında küçük satır olarak durur.
          // Kanal önemi sonradan değiştirilemediği için yeni kanal adı.
          channelId: 'tarla_sorgu_sessiz',
          channelName: 'Tarla sorgusu (sessiz)',
          channelDescription: 'Sorgu sürerken uygulama arka planda çalışmaya devam eder',
          channelImportance: NotificationChannelImportance.MIN,
          priority: NotificationPriority.MIN,
          visibility: NotificationVisibility.VISIBILITY_SECRET,
          enableVibration: false,
          playSound: false,
          showBadge: false,
          showWhen: false,
          onlyAlertOnce: true,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          autoRunOnBoot: false,
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
    } catch (_) {}
  }

  // parsel analizi ve köy özeti aynı anda sürebilir: hizmet, sonuncusu bitince kapanır
  static int _sayac = 0;
  static String _baslik = 'Tarla sorgusu sürüyor';

  static Future<void> baslat(String yazi, {String baslik = 'Tarla sorgusu sürüyor'}) async {
    _sayac++;
    _baslik = baslik;
    try {
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(notificationTitle: baslik, notificationText: yazi);
      } else {
        await FlutterForegroundTask.startService(
          serviceId: 731,
          notificationTitle: baslik,
          notificationText: yazi,
          callback: arkaPlanBaslat,
        );
      }
    } catch (_) {}
  }

  /// Bildirimdeki ilerleme yazısı.
  static Future<void> guncelle(String yazi) async {
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(notificationTitle: _baslik, notificationText: yazi);
      }
    } catch (_) {}
  }

  static Future<void> bitir() async {
    _sayac = _sayac > 0 ? _sayac - 1 : 0;
    if (_sayac > 0) return;
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }

  /// Uygulama açılırken: önceki çalışmadan kalmış bildirim varsa kapatılır (o işlerin hiçbiri artık sürmüyor;
  /// kullanıcı: "Köy özeti hazırlanıyor · 10/11" bildirimi kapanmadan kalıyordu).
  static Future<void> eskiyiKapat() async {
    try {
      if (_sayac == 0 && await FlutterForegroundTask.isRunningService) await FlutterForegroundTask.stopService();
    } catch (_) {}
  }
}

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
      navigatorKey: tkgmNavigator,
      // görünmez resmî Parsel Sorgu penceresi (e-Devlet oturumu) her sayfanın arkasında; giriş gerekince şerit
      builder: (context, child) => TkgmKatmani(child: child ?? const SizedBox.shrink()),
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
    for (var deneme = 0; deneme < 2; deneme++) {
      await _bekle();
      // e-Devlet oturumu (yeni servis) → eski şifresiz servis (TkgmKapi)
      final r = await TkgmKapi.getir(yol);
      final govde = r.govde;
      if (r.kod != 0 && trKucuk(govde).contains('limit')) {
        TkgmNokta.limitDoldu = true;
        throw TkgmHatasi(
            'Tapu Kadastro günlük sorgu limiti doldu. Yarın tekrar dene ya da başka bir internete (ör. mobil veri) geçip dene.');
      }
      if (r.kod == 200 && govde.trim().isNotEmpty) {
        TkgmNokta.limitDoldu = false;
        try {
          return jsonDecode(govde);
        } catch (_) {
          sonHata = 'Sunucu yanıtı okunamadı';
          continue;
        }
      }
      if (r.kod == 404 || r.kod == 204 || (r.kod == 200 && govde.trim().isEmpty)) {
        throw TkgmHatasi('bulunamadi');
      }
      sonHata = r.kod == 0 ? govde : 'Sunucu yanıtı: ${r.kod}';
      if (TkgmKapi.girisGerekli.value) break;
      await Future.delayed(Duration(seconds: 3 + deneme * 3));
    }
    throw TkgmHatasi(TkgmKapi.yanitsizMesaj(sonHata));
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
  Map<String,dynamic>? onceki;
  Map<String, dynamic>? analiz;
  Kayit(this.il, this.ilce, this.mahalle, this.ada, this.parsel, this.veri,
      this.tarih,
      {this.fiyat, this.analiz});

  /// Ekranda yazılan köy / mahalle adı. Tapu listesindeki ad Türkçe harf hatasıyla gelebiliyor ("Kizildağ");
  /// haritadaki köy kaydı aynı adın yalnızca ı/i farkıyla doğru yazılışıysa o yazılır, başka değişiklik yapılmaz.
  String get mahalleYazi {
    final m = analiz?['merkezler'];
    if (m is List) {
      for (final x in m) {
        if (x is Map && x['grup'] == 'koy') {
          final ad = '${x['ad'] ?? ''}'.replaceAll(RegExp(r'\s+(Köyü|Mahallesi)$'), '').trim();
          String n(String v) => adSade(v).replaceAll('ı', 'i');
          if (ad.isNotEmpty && n(ad) == n(mahalle) && adSade(ad) != adSade(mahalle)) return ad;
          break;
        }
      }
    }
    return mahalle;
  }

  String get baslik => '$mahalleYazi  ·  $ada/$parsel';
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
      k.il == il && k.mahalle == mahalle && k.ilce == ilce && k.ada == ada && k.parsel == parsel;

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
        analiz: yolKaydiniOku(j['analiz']),
      );
}

class Gecmis {
  static const _anahtar = 'gecmis_v1';
  static Future<List<Kayit>> oku() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_anahtar);
    if (s == null) return [];
    try {
      final l=<Kayit>[];
      for(final v in jsonDecode(s) as List){
        try{
          final k=Kayit.fromJson(Map<String,dynamic>.from(v));
          if([k.il,k.ilce,k.mahalle,k.parsel].every((x)=>x.trim().isNotEmpty))l.add(k);
        }catch(_){continue;}
      }
      return l;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _yaz(List<Kayit> l) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_anahtar, jsonEncode(l.map((e) => e.toJson()).toList()));
  }

  /// Ekler ya da günceller; yeni sorguda eski fiyatı korur.
  static Future<Kayit> kaydet(Kayit k, {bool basaAl = true, bool fiyatGuncelle=false}) async {
    final l = await oku();
    final i = l.indexWhere((e) => e.ayni(k));
    if (i >= 0) {
      if(!fiyatGuncelle)k.fiyat ??= l[i].fiyat;
      if(basaAl && k.analiz==null) k.onceki=l[i].analiz;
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
      if(_nitelik(k)==null || _nitelik(k)!=_nitelik(g))continue;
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
  if (v < 1000) return '${v.round()} metre';
  return '${sayi(v / 1000, ondalik: v < 10000 ? 1 : 0)} km';
}

String sure(dynamic dk) {
  final v = sayiOku(dk);
  if (v == null) return '';
  if (v < 60) return '${v.round()} dk';
  final s = v ~/ 60, d = (v % 60).round();
  return d == 0 ? '$s saat' : '$s saat $d dk';
}

/// Konum ve uzaklıklar: her tür kendi simgesi ve kendi rengiyle (kullanıcı: aynı türler aynı renk,
/// her şey sarı olmasın). Afişte ve uygulamada aynı.
const kRenkIl = Color(0xFFFF7A85), kRenkIlce = Color(0xFFB57BFF), kRenkKoy = Color(0xFF7BD88F),
    kRenkTarih = Color(0xFFE0A15E), kRenkOtoyol = Color(0xFFFF9F43), kRenkHava = Color(0xFF5AC8FA),
    kRenkPlaj = Color(0xFF4FE3C1), kRenkLiman = Color(0xFF4D8DFF), kRenkSanayi = Color(0xFFA3AEC9),
    kRenkSu = Color(0xFF3DD6F5), kRenkDeniz = Color(0xFF2F8CFF), kRenkDiger = Color(0xFFFF6FB5);
/// "Çevre (3 km)" satırlarının türüne göre simgesi ve rengi (Örtülüce: su, ocak, çöplük hepsi fabrika simgesiyle
/// yazılıyordu). Tür adı kaynaktaki kaydın türüdür; simge yalnızca görünüştür.
(IconData, Color) cevreSimge(String tur) {
  final t = trKucuk(tur);
  if (t.contains('göl') || t.contains('baraj')) return (Icons.water_rounded, kRenkSu);
  if (t.contains('maden') || t.contains('ocağı')) return (Icons.terrain_rounded, const Color(0xFFB0855A));
  if (t.contains('çöplük') || t.contains('döküm') || t.contains('hurda')) return (Icons.delete_rounded, const Color(0xFF9E9D24));
  if (t.contains('arıtma')) return (Icons.water_drop_rounded, kRenkSu);
  if (t.contains('askeri')) return (Icons.shield_rounded, kKirmizi);
  if (t.contains('arkeolojik') || t.contains('ören')) return (Icons.account_balance_rounded, kRenkTarih);
  if (t.contains('mezarlık')) return (Icons.park_rounded, kSoluk);
  if (t.contains('güneş')) return (Icons.solar_power_rounded, const Color(0xFFFFB300));
  if (t.contains('rüzgar')) return (Icons.wind_power_rounded, const Color(0xFF4FC3F7));
  if (t.contains('trafo')) return (Icons.electrical_services_rounded, const Color(0xFFFFB300));
  if (t.contains('santral')) return (Icons.bolt_rounded, const Color(0xFFFFB300));
  if (t.contains('akaryakıt') || t.contains('lpg')) return (Icons.local_gas_station_rounded, const Color(0xFFFF7043));
  if (t.contains('çiftlik') || t.contains('hayvan') || t.contains('ahır')) return (Icons.agriculture_rounded, kYesil);
  if (t.contains('sera')) return (Icons.eco_rounded, kYesil);
  if (t.contains('depo') || t.contains('silo')) return (Icons.warehouse_rounded, kMor);
  return (Icons.factory_rounded, kMor);
}

(IconData, Color) konumSimge(Map m) {
  final grup = '${m['grup']}', et = '${m['etiket'] ?? ''}', cins = trKucuk('${m['cins'] ?? ''} ${m['ad'] ?? ''}');
  switch (grup) {
    case 'koy':
      return (Icons.holiday_village_rounded, kRenkKoy);
    case 'ozel':
      return (Icons.star_rounded, kYesil);
    case 'il':
      return (Icons.location_city_rounded, kRenkIl);
    case 'ilce':
      return et.contains('il merkezi')
          ? (Icons.location_city_rounded, kRenkIl)
          : (Icons.apartment_rounded, kRenkIlce);
    case 'komsuIlce':
      return (Icons.apartment_rounded, kRenkIlce);
    case 'yerlesim':
      return et.contains('il merkezi') ? (Icons.location_city_rounded, kRenkIl) : (Icons.apartment_rounded, kRenkIlce);
  }
  if (et.startsWith('Otoyol')) return (Icons.add_road_rounded, kRenkOtoyol);
  if (et.startsWith('Havalimanı')) return (Icons.flight_rounded, kRenkHava);
  if (et.startsWith('Plaj')) return (Icons.beach_access_rounded, kRenkPlaj);
  if (et.startsWith('Liman')) return (Icons.directions_boat_rounded, kRenkLiman);
  if (et.startsWith('Organize')) return (Icons.factory_rounded, kRenkSanayi);
  if (et.startsWith('Tarihi')) {
    if (cins.contains('müze')) return (Icons.museum_rounded, kRenkTarih);
    if (cins.contains('kale') || cins.contains('hisar') || cins.contains('sur')) return (Icons.castle_rounded, kRenkTarih);
    if (cins.contains('cami') || cins.contains('kilise') || cins.contains('manastır') || cins.contains('türbe')) {
      return (Icons.mosque_rounded, kRenkTarih);
    }
    return (Icons.account_balance_rounded, kRenkTarih);
  }
  return (Icons.place_rounded, kRenkDiger);
}

/// Su türüne göre simge: göl / baraj / gölet → su yüzeyi, nehir / çay / dere → dalga.
IconData suSimge(String tur) {
  final t = trKucuk(tur);
  if (t.contains('nehir') || t.contains('çay') || t.contains('dere') || t.contains('ırmak') || t.contains('kanal')) {
    return Icons.waves_rounded;
  }
  if (t.contains('baraj') || t.contains('gölet')) return Icons.water_drop_rounded;
  return Icons.water_rounded;
}

/// Yol süresi mantıklı mı (kullanıcı: "6 km yol 25 dakikada gidilmez").
/// Ortalama hız 8 dakikadan uzun yolculukta saatte 25 km'nin altındaysa ya da saatte 130 km'nin üstündeyse
/// yol tarifi verisi saçmadır: süre ve yol uzaklığı yazılmaz, yalnızca kuş uçuşu uzaklık yazılır.
bool yolMakul(Map? m) {
  final km = (sayiOku(m?['yolM']) ?? -1) / 1000, dk = sayiOku(m?['dk']);
  if(m?['rotaSapma']!=null && !rotaYakin(m?['rotaSapma']))return false;
  if (km < 0 || dk == null || dk <= 0) return false;
  final hiz = km / (dk / 60);
  if (hiz > 130) return false;
  if (dk >= 8 && hiz < 25) return false;
  return true;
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
  if (deniz != null && (gd['denizYaklasik'] != true || deniz >= 3)) {
    l.add(satir(Icons.sailing_rounded, kMavi, 'Deniz',
        gd['denizYaklasik'] == true ? 'En yakın kıyı (yaklaşık)' : 'En yakın kıyı', deniz));
  }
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
                          : tur.startsWith('Otoyol')
                              ? Icons.add_road_rounded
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
                      : '${m['etiket']} · nüfus ${sayi(nufus['nufus'] as num)}${(nufus['yil'] ?? '').toString().isEmpty ? '' : ' (${nufus['yil']})'}',
                  style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w700, fontSize: 13)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(yolMakul(m) ? mesafe(m['yolM']) : mesafe(m['kusM'] ?? m['yolM']),
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
            Text(yolMakul(m) ? 'araçla ${sure(m['dk'])}' : 'kuş uçuşu',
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
          'Sorguladığın yerler yalnızca bu parselde kalır. Araç mesafesi OSRM ile yol ağından hesaplanır. Nüfus kaynağı: ${koyNufus?['kaynak'] ?? ilceNufus?['kaynak'] ?? '—'}; yılı yanında yazar.',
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
  final _adaOdak = FocusNode();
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
        // yeni il seçilince diğer kutular temizlenir
        _il = s;
        _ilce = null;
        _mahalle = null;
        _ada.clear();
        _parsel.clear();
        _fiyat.clear();
      }, sonra: _ilceSec);

  Future<void> _ilceSec() => _sec('İlçe', () => Tkgm.ilceler(_il!.id), (s) {
        _ilce = s;
        _mahalle = null;
      }, sonra: _mahalleSec);

  Future<void> _mahalleSec() => _sec('Mahalle / Köy', () => Tkgm.mahalleler(_ilce!.id), (s) {
        _mahalle = s;
      }, sonra: () async {
        // seçimden sonra ada kutusu açılsın, klavye gelsin
        await Future.delayed(const Duration(milliseconds: 350));
        if (mounted) _adaOdak.requestFocus();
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
            // e-Devlet oturumu durumu (Parsel Sorgu 23 Aralık 2026'dan beri e-Devlet girişi istiyor)
            ValueListenableBuilder<bool>(
              valueListenable: TkgmKapi.oturum,
              builder: (ctx, acik, _) => GestureDetector(
                onTap: acik ? null : () => tkgmGirisAc(ctx),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    color: acik ? const Color(0x2234C759) : const Color(0x33E30A17),
                    border: Border.all(color: acik ? const Color(0x5534C759) : const Color(0x66E30A17)),
                  ),
                  child: Row(children: [
                    Icon(acik ? Icons.verified_rounded : Icons.verified_user_rounded,
                        color: acik ? kYesil : const Color(0xFFFF4D4D), size: 26),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(acik ? 'e-Devlet ile tapuya bağlı' : 'Tapu için e-Devlet ile giriş yap',
                            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900)),
                        // giriş yapıldığı halde bağlanamıyorsa nedeni (teşhis için) küçük yazıyla
                        if (!acik)
                          ValueListenableBuilder<String>(
                            valueListenable: TkgmKapi.sonDurum,
                            builder: (_, d, __) => d.isEmpty
                                ? const SizedBox.shrink()
                                : Text(d.length > 90 ? d.substring(0, 90) : d,
                                    style: const TextStyle(color: Color(0xFFFFB3B3), fontSize: 12, fontWeight: FontWeight.w800)),
                          ),
                      ]),
                    ),
                    if (!acik) const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 26),
                  ]),
                ),
              ),
            ),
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
                    Expanded(child: _SayiAlani(ctrl: _ada, etiket: 'Ada', odak: _adaOdak)),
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
              for (final k in _gecmis.take(4))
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
                  const SizedBox(width: 240, child: IlerlemeCubugu()),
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
  // Türkçe harf farkı aramayı engellemesin: ı/i, ş/s, ğ/g, ü/u, ö/o, ç/c, â/a aynı sayılır
  static String _sade(String s) {
    const d = {'ı': 'i', 'İ': 'i', 'I': 'i', 'ş': 's', 'Ş': 's', 'ğ': 'g', 'Ğ': 'g', 'ü': 'u', 'Ü': 'u',
      'ö': 'o', 'Ö': 'o', 'ç': 'c', 'Ç': 'c', 'â': 'a', 'Â': 'a', 'î': 'i', 'û': 'u'};
    final b = StringBuffer();
    for (final c in s.split('')) {
      b.write(d[c] ?? c.toLowerCase());
    }
    return b.toString();
  }
  @override
  Widget build(BuildContext context) {
    final filtre = widget.liste
        .where((e) => _sade(e.ad).contains(_sade(_ara)))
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
                autofocus: true,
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
  bool _ucBAcik = false; // havadan 3B görünüm açıldı mı (açıkken üstteki harita gizli)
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
  // Köy Özeti artık bu sayfanın parçası: parsel sorgusuyla aynı anda sorulur, kartları burada görünür
  OzetIs? _ozet;
  void _ozetDegisti() {
    if (mounted) setState(() {});
  }

  void _ozetBagla(OzetIs i) {
    if (identical(_ozet, i)) return;
    _ozet?.removeListener(_ozetDegisti);
    _ozet = i;
    i.addListener(_ozetDegisti);
    _kapakGetir();
    if (mounted) setState(() {});
  }

  /// Köyün kapak fotoğrafı (Köy bölümünün başında; afişte de aynısı)
  Future<void> _kapakGetir() async {
    final anahtarK = '${k.il}|${k.ilce}|${k.mahalleYazi}';
    if (KoyOzeti.kapaklar.containsKey(anahtarK)) return;
    final mk = _parselMerkezi();
    if (mk == null) return;
    final m = _koyOzetiSayfasi(mk).koyMerkezi ?? mk;
    String? anahtar;
    try {
      anahtar = await Ayarlar.googleAnahtar();
    } catch (_) {}
    try {
      var f = await KoyOzeti.googleKoyFotografi(k.il, k.ilce, k.mahalleYazi, m.latitude, m.longitude, anahtar);
      f ??= (await KoyOzeti.koyFotografi(k.il, k.ilce, k.mahalleYazi))?.$1;
      if (f != null) {
        KoyOzeti.kapaklar[anahtarK] = f;
        if (mounted) setState(() {});
      }
    } catch (_) {}
  }

  String? _durum;
  double? _oran;
  int _sn = 0;
  Timer? _saat;
  List<Emsal> _emsaller = [];
  final _bolumler = {
    for (final k in ['yol', 'merkez', 'cevre', 'altyapi', 'imar', 'egim', 'fiyat']) k: GlobalKey()
  };

  Kayit get k => widget.kayit;
  int _imarSorgu = 0;
  Map<String,dynamic>? _rapor;
  ImarParsel get _kimlik=>ImarParsel(k.il,k.ilce,k.mahalle,k.ada,k.parsel);
  void _imarGeldi(Uri uri,Map<String,String> bilgiler){
    if(!mounted)return;
    setState((){
      _rapor={'host':uri.host,'veri':bilgiler,'tarih':DateTime.now().toIso8601String()};
      if(!_calisiyor && k.analiz!=null) k.analiz!['imarRapor']=_rapor;
    });
    if(!_calisiyor && k.analiz!=null)unawaited(Gecmis.kaydet(k,basaAl:false));
  }

  @override
  void initState() {
    super.initState();
    _emsalYukle();
    final a = k.analiz;
    // yeni parsel önce ön bakışla açılır (tapu hakkı harcamaz); beğenilirse "Tam analiz"e basılır
    // DAHA ÖNCE SORGULANAN PARSEL YENİDEN SORGULANMAZ (kullanıcı: "tekrar girince yeniden sorguluyor, mantıksız").
    // Kayıtlı sonuç hemen gösterilir. Yalnızca yarıda kalmış analiz kaldığı yerden sürer. O sırada yanıt
    // vermemiş bir kaynak varsa, ekranı kapatmadan ARKADA ve günde en çok bir kez yeniden sorulur.
    // Tapu limiti yüzünden eksik kalan analiz kendiliğinden tekrarlanmaz (tapu hakkı harcamamak için):
    // kullanıcı yenile tuşuna basarsa yapılır.
    if (a == null) {
      _calistir(onBakis: true);
    } else if (a['bitti'] != true) {
      _calistir(onBakis: a['onBakis'] == true);
    } else if (_kaynakEksik(a) && _eksikDenenebilir(a)) {
      _eksikleriTamamla(sessiz: true);
    } else {
      _koyOzetiOnceden();
    }
    // bir önceki sürümde gece ışığı kaydedilmiş parsel: yalnızca uydu fotoğrafları arkada sorulur (kullanıcı kararı)
    if (a != null && a['bitti'] == true && (a['gecmisUydu'] as Map?)?['tur'] == 'gece') {
      _uyduYenile();
    }
  }

  Future<void> _uyduYenile() async {
    final mk = _parselMerkezi();
    if (mk == null) return;
    Map<String, dynamic>? g;
    try {
      g = await Analiz.gecmisUydu(mk.latitude, mk.longitude).timeout(const Duration(seconds: 90));
    } catch (_) {}
    final a = k.analiz;
    if (a == null) return;
    final yeni = Map<String, dynamic>.from(a);
    if (g != null) {
      yeni['gecmisUydu'] = g;
    } else {
      yeni.remove('gecmisUydu');
    }
    if (mounted) {
      setState(() => k.analiz = yeni);
    } else {
      k.analiz = yeni;
    }
    await Gecmis.kaydet(k, basaAl: false);
  }

  LatLng? _parselMerkezi() {
    final tum = halkalar(k.veri['geometry']).expand((r) => r).toList();
    if (tum.isEmpty) return null;
    return LatLng(tum.map((e) => e.latitude).reduce((x, y) => x + y) / tum.length,
        tum.map((e) => e.longitude).reduce((x, y) => x + y) / tum.length);
  }

  KoyOzetiSayfasi _koyOzetiSayfasi(LatLng mk) {
    final a = k.analiz;
    return KoyOzetiSayfasi(
      il: k.il,
      ilce: k.ilce,
      koy: k.mahalleYazi,
      lat: mk.latitude,
      lon: mk.longitude,
      koyNufus: a?['koyNufus'] as Map?,
      barajlar: [
        for (final g in (((a?['golDeniz'] as Map?)?['goller'] as List?) ?? const []))
          if (g is Map &&
              g['adsiz'] != true &&
              g['tur'] != 'Nehir / çay' &&
              (g['sedde'] == true ||
                  '${g['tur']}${trKucuk('${g['ad']}')}'.contains(RegExp('baraj|Baraj|gölet|Gölet'))))
            g
      ],
      koyMerkezi: () {
        for (final m in (a?['merkezler'] as List? ?? const [])) {
          if (m is Map && m['grup'] == 'koy' && sayiOku(m['lat']) != null && sayiOku(m['lon']) != null) {
            return LatLng(sayiOku(m['lat'])!, sayiOku(m['lon'])!);
          }
        }
        return null;
      }(),
      anahtar: Ayarlar.googleAnahtar,
    );
  }

  /// Köy Özeti parsel analiziyle AYNI ANDA arka planda başlar (kullanıcı parsel sonucunu beklerken köy bilgileri de
  /// toplanır). Analize bağlı bilgiler (köy nüfusu, barajlar, köy merkezi) analiz ilerledikçe [girdi] ile verilir.
  Completer<(Map?, List<Map>?, double?, double?)>? _ozetGirdi;

  (Map?, List<Map>?, double?, double?) _ozetBilgileri() {
    final mk = _parselMerkezi();
    if (mk == null) return (null, null, null, null);
    final w = _koyOzetiSayfasi(mk);
    return (w.koyNufus, w.barajlar, w.koyMerkezi?.latitude, w.koyMerkezi?.longitude);
  }

  void _ozetGirdiTamamla() {
    final c = _ozetGirdi;
    if (c == null || c.isCompleted) return;
    // bilgiler okunamasa da (sayfa kapanmış olabilir) Köy Özeti bekletilmez: eldekiyle devam eder
    try {
      c.complete(_ozetBilgileri());
    } catch (_) {
      c.complete((null, null, null, null));
    }
  }

  Future<void> _koyOzetiEsZamanli() async {
    final mk = _parselMerkezi();
    if (mk == null) return;
    _ozetGirdi = Completer();
    String? anahtar;
    try {
      anahtar = await Ayarlar.googleAnahtar();
    } catch (_) {}
    _ozetBagla(KoyOzeti.baslat(
      googleAnahtar: anahtar,
      il: k.il,
      ilce: k.ilce,
      koy: k.mahalleYazi,
      lat: mk.latitude,
      lon: mk.longitude,
      girdi: _ozetGirdi!.future,
    ));
  }

  /// Analiz zaten bitmiş bir parsel açılınca: Köy Özeti hazır değilse arka planda başlar.
  Future<void> _koyOzetiOnceden() async {
    final mk = _parselMerkezi();
    if (mk == null || k.analiz == null) return;
    final w = _koyOzetiSayfasi(mk);
    String? anahtar;
    try {
      anahtar = await Ayarlar.googleAnahtar();
    } catch (_) {}
    _ozetBagla(KoyOzeti.baslat(
      googleAnahtar: anahtar,
      il: w.il,
      ilce: w.ilce,
      koy: w.koy,
      lat: w.lat,
      lon: w.lon,
      koyNufus: w.koyNufus,
      barajlar: w.barajlar,
      koyLat: w.koyMerkezi?.latitude,
      koyLon: w.koyMerkezi?.longitude,
    ));
  }

  /// Analiz bitti ama bir kaynak o sırada yanıt vermemiş mi (harita, hizmetler, göl / deniz, projeler, merkezler)
  static bool _kaynakEksik(Map a) =>
      a['osmTamam'] == false ||
      a['onemliYerler'] == null ||
      // hizmetler yedek aramadan geldiyse (harita sunucusu o an yanıt vermedi) yeniden sorulur
      (a['onemliYerler'] as List? ?? const []).any((x) => x is Map && x['grup'] == 'eksik') ||
      (a['golDeniz'] is Map &&
          ((a['golDeniz'] as Map)['hata'] == true || (a['golDeniz'] as Map)['golHata'] == true)) ||
      (a['deger'] is Map && (a['deger'] as Map)['hata'] == true) ||
      (a['merkezler'] as List? ?? const []).isEmpty ||
      // bölge ölçümlerinden biri gelmediyse (harita sunucusu / uydu arazi haritası o an yanıt vermedi)
      (a['bitti'] == true &&
          (a['bolgeOzeti'] is! Map ||
              !const ['sekil', 'ortu', 'gecim'].every((x) => (a['bolgeOzeti'] as Map).containsKey(x))));

  /// Eksik bölüm için son deneme 24 saatten eskiyse (ya da hiç denenmediyse) yeniden denenebilir.
  static bool _eksikDenenebilir(Map a) {
    final t = DateTime.tryParse('${a['eksikDenendi'] ?? ''}');
    return t == null || DateTime.now().difference(t).inHours >= 24;
  }

  /// Eksik kalan kaynakları tapu kotası harcamadan yeniden sorar (ön bakış kipinde) ve mevcut sonuçla birleştirir:
  /// tapudan gelen bilgiler (kenarlar, komşular, yol cephesi...) korunur, yalnızca eksik olanlar doldurulur.
  Future<void> _eksikleriTamamla({bool sessiz = false}) async {
    final eski = Map<String, dynamic>.from(k.analiz!);
    // deneme zamanı hemen kaydedilir: sayfa kapanıp açılsa da aynı gün tekrar sorulmaz
    eski['eksikDenendi'] = DateTime.now().toIso8601String();
    k.analiz = eski;
    await Gecmis.kaydet(k, basaAl: false);
    if (!sessiz) {
      setState(() {
        _calisiyor = true;
        _oran = 0;
        _durum = 'Eksik kalan bilgiler yeniden soruluyor...';
      });
    }
    try {
      final yeni = await Analiz.calistir(
        rings: halkalar(k.veri['geometry']),
        ilAd: k.il,
        ilceAd: k.ilce,
        mahalleAd: k.mahalle,
        ada: k.ada,
        parselNo: k.parsel,
        googleAnahtar: await Ayarlar.googleAnahtar(),
        onBakis: true,
        durum: (d) {
          if (mounted && !sessiz) setState(() => _durum = d);
        },
        ilerleme: (o) {
          if (mounted && !sessiz) setState(() => _oran = o);
        },
      );
      if (TkgmNokta.durdu) return;
      const tapudan = {
        'komsular', 'kenarlar', 'erisim', 'yapiParselleri', 'koyYerlesim', 'tkgmCalisti', 'yollar', 'yapilar',
        'onBakis', 'tkgmEksik', 'teshis', 'sureler', 'zaman', 'surum', 'bitti', 'hatalar',
      };
      bool bos(dynamic v) =>
          v == null ||
          (v is List && v.isEmpty) ||
          (v is Map && (v.isEmpty || v['hata'] == true || v['golHata'] == true));
      final birlesik = {...eski};
      for (final e in yeni.entries) {
        if (tapudan.contains(e.key)) continue;
        if(const {'analizTarih','suKot','rotaSapma'}.contains(e.key))continue;
        if (bos(eski[e.key]) && !bos(e.value)){
          birlesik[e.key] = e.value;
          birlesik['tamamlamaTarih']=DateTime.now().toIso8601String();
        }
      }
      if (yeni['osmTamam'] == true) birlesik['osmTamam'] = true;
      // eski hizmet listesi eksik işaretliyse ve yenisi tamsa yenisi alınır
      bool eksikHizmet(dynamic v) => (v as List? ?? const []).any((x) => x is Map && x['grup'] == 'eksik');
      if (eksikHizmet(eski['onemliYerler']) && yeni['onemliYerler'] is List && !eksikHizmet(yeni['onemliYerler'])) {
        birlesik['onemliYerler'] = yeni['onemliYerler'];
      }
      // bölge: eksik ölçümler yeni sonuçtan tamamlanır, kısa özet yeniden kurulur
      if (yeni['bolgeOzeti'] is Map) {
        final m = <String, dynamic>{...?(eski['bolgeOzeti'] as Map?)?.cast<String, dynamic>()};
        for (final e in (yeni['bolgeOzeti'] as Map).entries) {
          if (m['${e.key}'] == null) m['${e.key}'] = e.value;
        }
        m.remove('fayKm');
        final b = Bolge.baslik(m);
        if (b != null) m['baslik'] = b;
        birlesik['bolgeOzeti'] = m;
      }
      // tapu cevabı olmayan (önceki analizde harita yoktu) yol bilgisi: yeni haritadan
      if (bos(eski['yollar']) && !bos(yeni['yollar'])) birlesik['yollar'] = yeni['yollar'];
      if ((eski['erisim'] as Map?)?['asfalt'] == null && (yeni['erisim'] as Map?)?['asfalt'] != null) {
        birlesik['erisim'] = {...?(eski['erisim'] as Map?), 'asfalt': (yeni['erisim'] as Map)['asfalt']};
      }
      birlesik['eksikDenendi'] = eski['eksikDenendi'];
      if (mounted) {
        setState(() => k.analiz = birlesik);
      } else {
        k.analiz = birlesik;
      }
      await Gecmis.kaydet(k, basaAl: false);
    } catch (_) {
    } finally {
      if (mounted) {
        setState(() {
          _calisiyor = false;
          _durum = null;
        });
      }
    }
    _koyOzetiOnceden();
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
    _ozet?.removeListener(_ozetDegisti);
    // sayfa kapandı: yarım kalan analizin tapu sorguları durur, sonuç kaydedilmez
    if (_calisiyor) TkgmNokta.durdu = true;
    // köy bilgileri analizden gelecek bilgiyi beklemesin (sayfa kapandı): eldekiyle tamamlanır
    _ozetGirdiTamamla();
    super.dispose();
  }

  Future<void> _calistir({bool onBakis = false}) async {
    _imarSorgu++;
    _rapor=null;
    final onceki=k.onceki??k.analiz;
    final ilan=onBakis?null:ImarDizini.duyuru(_kimlik);
    _saat?.cancel();
    _sn = 0;
    _saat = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _sn++);
    });
    setState(() {
      _calisiyor = true;
      _oran = 0;
      _durum = 'Analiz başlıyor...';
    });
    ArkaPlan.baslat('${k.mahalleYazi} · ${adaParselYazi(k.ada, k.parsel)}');
    // Köy Özeti beklenmeden, parsel analiziyle aynı anda toplanmaya başlar
    _koyOzetiEsZamanli();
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
        onBakis: onBakis,
        ara: (p) {
          if (mounted) setState(() => k.analiz = p);
          k.analiz = p;
          // köy merkezi ve göller geldiyse Köy Özeti'nin onlara bağlı kısımları da başlar
          if (p['golDeniz'] != null && (p['merkezler'] as List? ?? const []).isNotEmpty) _ozetGirdiTamamla();
        },
        durum: (s) {
          if (mounted) setState(() => _durum = s);
        },
        ilerleme: (o) {
          if (mounted) setState(() => _oran = o);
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
    ArkaPlan.bitir();
    _ozetGirdiTamamla();
    // sayfa kapatılıp yarıda kesildiyse eksik sonuç kaydedilmez; parsel açılınca yeniden analiz edilir
    if (TkgmNokta.durdu) return;
    // limit dolduysa tapu bilgileri eksik: işaretle, parsel sonra açılınca (limit açılmışsa) yeniden analiz edilir
    sonuc['tkgmEksik'] = TkgmNokta.limitDoldu;
    if(ilan!=null){
      final d=await ilan;
      if(d!=null)sonuc['resmiDuyuru']=d;
    }
    if(TkgmNokta.durdu)return;
    if(_rapor!=null)sonuc['imarRapor']=_rapor;
    if(onceki?['onBakis']==true && onceki?['oncekiOzet']!=null){
      sonuc['oncekiOzet']=onceki!['oncekiOzet'];
      sonuc['oncekiTarih']=onceki['oncekiTarih'];
    }else if(onceki!=null && onceki['analizTarih']!=null){
      sonuc['oncekiOzet']=karsilastir(onceki);
      sonuc['oncekiTarih']=onceki['analizTarih'];
    }
    k.onceki=null;
    k.analiz = sonuc;
    _ozetGirdiTamamla();
    await Gecmis.kaydet(k, basaAl: false);
    if (mounted) {
      setState(() {
        _calisiyor = false;
        _durum = null;
      });
    }
    _koyOzetiOnceden();
  }

  /// Ortak yükleme oranı: parsel analizi (biten adımlar) ile köy kaynaklarının (biten / toplam) ağırlıklı toplamı.
  double? _ortakOran() {
    final o = _ozet;
    final koy = (o == null || o.toplam == 0) ? null : (o.bitti ? 1.0 : o.biten / o.toplam);
    final analiz = _calisiyor ? _oran : 1.0;
    if (analiz == null) return null;
    if (koy == null) return _calisiyor ? analiz * 0.8 : null;
    return analiz * 0.8 + koy * 0.2;
  }

  /// Google Earth: uygulama Türkiye'de Google Play'de yok; doğrudan Google Earth Web açılır,
  /// parselin konumuna iner (dosya / "Şununla aç" penceresi çıkmaz).
  Future<void> _earthAc(List<List<LatLng>> rings, LatLng mk) async {
    await _ac(Uri.parse(
        'https://earth.google.com/web/search/${mk.latitude},${mk.longitude}/@${mk.latitude},${mk.longitude},300a,700d,35y,0h,0t,0r'));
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
      // isim benzerliği: önce parselin ilinde, sonra Türkiye'de; aynı adlı yerlerden parsele en yakını
      yer = await Analiz.adresBul('${ad.trim()}, ${k.il}', yakinLat: lat0, yakinLon: lon0);
      yer ??= await Analiz.adresBul('${ad.trim()}, Türkiye', yakinLat: lat0, yakinLon: lon0);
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
    final v=double.tryParse(s.trim().replaceAll('.','').replaceAll(',','.'));
    if(s.trim().isNotEmpty && (v==null||!v.isFinite||v<=0))return;
    k.fiyat = (v != null && v > 0) ? v : null;
    await Gecmis.kaydet(k, basaAl: false,fiyatGuncelle:true);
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
    final a = tkgmSayi(m2.text.trim());
    final f = double.tryParse(fiyat.text.trim().replaceAll('.','').replaceAll(',','.'));
    if (a == null || f == null || !a.isFinite || !f.isFinite || a <= 0 || f <= 0) {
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
          Text('${k.mahalleYazi} · ${k.ilce} / ${k.il}',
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
      body: Stack(children: [
        ImarFormu(
          key: ValueKey(_imarSorgu),
          parsel:_kimlik, sonuc:_imarGeldi,
        ),
        ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 48),
        children: [
          if (rings.isNotEmpty) ...[
            _HaritaOnizleme(
              rings: rings, no: '${k.ada}/${k.parsel}', analiz: a,
              child: ParselKrokisi(halkalar: rings, no: '${k.ada}/${k.parsel}',
                  komsular: a?['komsular'] as List? ?? const []),
            ),
            bosluk,
          ],
          // 3B görünüm açılınca aynı görüntü iki kez görünmesin diye üst harita gizlenir.
          if (!_ucBAcik) _HaritaOnizleme(
            rings: rings, no: '${k.ada}/${k.parsel}', analiz: a,
            child: _Harita(rings: rings, yukseklik: 190, sade: true),
          ),
          if (_ucBAcik) const SizedBox.shrink() else bosluk,
          HavadanGorunum(
            key: const ValueKey('havadan3b'),
            onAcildi: () {
              if (mounted) setState(() => _ucBAcik = true);
            },
            halka: rings,
            etiket: adaParselYazi(k.ada, k.parsel),
            baslik: '${k.alan == null ? '' : '${sayi(k.alan!)} m² · '}${k.mahalleYazi}',
            egimYuzde: sayiOku((a?['egim'] as Map?)?['yuzde']),
            baki: (a?['egim'] as Map?)?['baki']?.toString(),
            egimTahmini: (a?['egim'] as Map?)?['tahmini'] == true,
            fark: sayiOku((a?['egim'] as Map?)?['fark']),
            uzunluk: () {
              final e = a?['egim'] as Map?;
              final y = e?['enYuksek'] as Map?, d = e?['enAlcak'] as Map?;
              final la1 = sayiOku(y?['lat']), lo1 = sayiOku(y?['lon']), la2 = sayiOku(d?['lat']), lo2 = sayiOku(d?['lon']);
              if (la1 == null || lo1 == null || la2 == null || lo2 == null) return null;
              return Analiz.kmArasi(la1, lo1, la2, lo2) * 1000;
            }(),
          ),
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
                  onTap: () => _earthAc(rings, mk),
                ),
              ),
            ]),
          bosluk,
          // ORTAK yükleme: parsel analizi ve köy bilgileri tek çubukta (biten işlerin oranı)
          if (_calisiyor || (_ozet != null && !_ozet!.bitti && _ozet!.toplam > 0)) ...[
            _IlerlemeKarti(
                durum: _calisiyor
                    ? (_durum ?? 'Analiz ediliyor...')
                    : 'Köy bilgileri taranıyor · ${_ozet!.biten} / ${_ozet!.toplam} kaynak'
                        '${_ozet!.bekleyenler.isEmpty || _ozet!.bekleyenler.length > 3 ? '' : ' · bekleyen: ${_ozet!.bekleyenler.join(', ')}'}',
                oran: _ortakOran(),
                sn: _sn),
            bosluk
          ],
          if (!_calisiyor && a?['onBakis'] == true) ...[
            _KucukDugme(
              yazi: 'Tam analiz yap',
              ikon: Icons.manage_search_rounded,
              renk: kYesil,
              onTap: () => _calistir(onBakis: false),
            ),
            const Padding(
              padding: EdgeInsets.zero,
              child: Text('',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: kSoluk, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
            bosluk,
          ],
          if(a!=null && !_calisiyor)...[
            ParselInceleme(k,()=>_FiyatKarti(kayit:k,alan:k.alan,emsaller:_emsaller,onFiyat:_fiyatGir,onEmsalEkle:_emsalEkle,
              onEmsalSil:(e)async{await EmsalDeposu.sil(e);await _emsalYukle();},
              onIlanAra:()=>_ac(Uri.https('www.google.com','/search',{'q':'${k.il} ${k.ilce} ${k.mahalle} satılık ${_nitelik(k)??"arazi"}'})))),
            bosluk,
          ],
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
          if (!_calisiyor && a?['sureler'] is Map) ...[_SureKarti(a!['sureler'] as Map, planNeden: '${(a!['teshis'] as Map?)?['planNeden'] ?? ''}'), bosluk],
        ],
      ),
      ]),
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
    final komsular = [...(a['komsular'] as List? ?? const []), ...(a['yapiParselleri'] as List? ?? const [])];
    final numara = {for (final (no, x) in cevreParselleri(a)) '${x['adaParsel']}|${x['nitelik']}': no};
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
        etiketler.add(etiket(orta(pts), 'Yol parseli', yesil));
      } else {
        final renk = nitelikRengi(nit);
        komsuCizgi.add(Polyline(points: pts, color: renk.withValues(alpha: 0.85), strokeWidth: 2));
        final no = numara['${kp['adaParsel']}|${kp['nitelik']}'];
        if (no != null) {
          etiketler.add(Marker(point: orta(pts), width: 26, height: 26, child: numaraRozeti(no, renk, boy: 24)));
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
      final belirsiz = !yolKenari(kn);
      const turuncuA = Color(0xFFFFB347);
      yolCizgi.add(Polyline(points: pts, color: belirsiz ? turuncuA : yesil, strokeWidth: 6));
      if (!oncekiBos) {
        etiketler.add(etiket(orta(pts), belirsiz ? 'Niteliği belirsiz' : 'Yol parseli', belirsiz ? turuncuA : yesil));
      }
      oncekiBos = true;
    }
    for (final y in yollar) {
      final c = y['cizgi'];
      if (c is! List || c.length < 2) continue;
      final pts = [for (final p in c) ll(p)];
      if (y['kadastro'] == null) {
        yolCizgi.add(Polyline(points: pts, color: kMavi, strokeWidth: 3));
        continue;
      }
      final kad = y['kadastro'] == true;
      yolCizgi.add(Polyline(points: pts, color: kad ? yesil : turuncu, strokeWidth: 4));
      etiketler.add(etiket(pts[pts.length ~/ 2], kad ? 'Yol parseli örneği' : 'Parselle örtüşüyor',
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
                sitAdi(x as Map),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: kKirmizi)),
          ),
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

String erisimYazisi(Map? e) => yolOzeti(e);

/// TÜİK nüfus serisi: son 5 yıl ve her yılın bir önceki yıla göre değişimi. Yorum yok, yalnızca sayı.
List<(int, int, int?)> nufusSerisi(Map? n, {int adet = 5}) {
  final s = n?['seri'];
  if (n?['okuma'] != 3 || s is! Map || s.length < 2) return const [];
  final yillar = s.keys.map((k) => int.tryParse('$k')).whereType<int>().toList()..sort();
  final l = <(int, int, int?)>[];
  for (var i = 0; i < yillar.length; i++) {
    final y = yillar[i];
    final v = (s['$y'] as num).toInt();
    final once = i > 0 ? (s['${yillar[i - 1]}'] as num).toInt() : null;
    l.add((y, v, once == null ? null : v - once));
  }
  return l.length > adet ? l.sublist(l.length - adet) : l;
}

Color _degisimRengi(int? d) => d == null || d == 0 ? kSoluk : (d > 0 ? kYesil : kKirmizi);
String _degisimYazi(int? d, {bool isaretli = true}) =>
    d == null ? '–' : (d == 0 ? '=' : '${d > 0 ? '▲' : '▼'}${isaretli ? (d > 0 ? ' +' : ' −') : ''}${d.abs()}');

/// Uygulamadaki nüfus tablosu (başlıklı bölüm içinde).
class _NufusTablosu extends StatelessWidget {
  final List<(int, int, int?)> seri;
  const _NufusTablosu(this.seri);
  @override
  Widget build(BuildContext context) {
    final ilk = seri.first, son = seri.last;
    final fark = son.$2 - ilk.$2;
    final yuzde = ilk.$2 == 0 ? null : fark * 100 / ilk.$2;
    final yilSay = son.$1 - ilk.$1 + 1;
    Widget hucre(Widget w, {bool vurgu = false, Color? zemin}) => Expanded(
          child: Container(
            color: zemin ?? (vurgu ? kKehribar.withValues(alpha: 0.13) : null),
            alignment: Alignment.center,
            child: w,
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        margin: const EdgeInsets.only(top: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF2A3260)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          Container(
            color: const Color(0xFF1A2148),
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              for (final s in seri)
                hucre(Text('${s.$1}',
                    style: TextStyle(
                        color: s == son ? kKehribar : kSoluk, fontWeight: FontWeight.w800, fontSize: 12.5))),
            ]),
          ),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final s in seri)
                hucre(
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(sayi(s.$2),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
                      const SizedBox(height: 2),
                      Text(_degisimYazi(s.$3),
                          style: TextStyle(
                              color: _degisimRengi(s.$3), fontWeight: FontWeight.w800, fontSize: 11.5)),
                    ]),
                  ),
                  vurgu: s == son,
                ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 6),
      Text(
          '$yilSay yılda ${sayi(ilk.$2)} → ${sayi(son.$2)} · '
          '${fark == 0 ? 'değişmedi' : '${fark > 0 ? '▲' : '▼'} ${sayi(fark.abs())} kişi'}'
          '${yuzde == null || fark == 0 ? '' : ' (${fark > 0 ? '+' : '−'}%${sayi(yuzde.abs(), ondalik: 0)})'}',
          style: TextStyle(color: _degisimRengi(fark), fontWeight: FontWeight.w900, fontSize: 14)),
    ]);
  }
}

/// Afişteki küçük nüfus tablosu.
Widget _afisNufusTablosu(List<(int, int, int?)> seri) {
  final ilk = seri.first, son = seri.last;
  final fark = son.$2 - ilk.$2;
  final yuzde = ilk.$2 == 0 ? null : fark * 100 / ilk.$2;
  final yilSay = son.$1 - ilk.$1 + 1;
  return Container(
    padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [kKehribar.withValues(alpha: 0.14), const Color(0xFF141A36)],
      ),
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: kKehribar.withValues(alpha: 0.5), width: 1.2),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Expanded(
          child: Text('KÖY NÜFUSU',
              style: TextStyle(color: kKehribar, fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: 1)),
        ),
        if (yuzde != null)
          Text('$yilSay yılda ${fark == 0 ? '%0' : '${fark > 0 ? '+' : '−'}%${sayi(yuzde.abs(), ondalik: 0)}'}',
              style: TextStyle(color: _degisimRengi(fark), fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: 0.5)),
      ]),
      const SizedBox(height: 3),
      Row(children: [
        for (final s in seri)
          Expanded(
            child: Column(children: [
              Text('${s.$1}',
                  style: TextStyle(
                      color: s == son ? kKehribar : kSoluk, fontSize: 10, fontWeight: FontWeight.w800)),
              Text(sayi(s.$2),
                  style: TextStyle(
                      color: s == son ? kKehribar : Colors.white, fontSize: 14, fontWeight: FontWeight.w900)),
              Text(_degisimYazi(s.$3, isaretli: false),
                  style: TextStyle(color: _degisimRengi(s.$3), fontSize: 9.5, fontWeight: FontWeight.w800)),
            ]),
          ),
      ]),
    ]),
  );
}

/// Tek bilgi satırı. Uygulamadaki liste ve WhatsApp afişi AYNI listeden üretilir:
/// uygulamada ne görünüyorsa afişte de o görünür.
class Bilgi {
  final String bolum;
  final IconData ikon;
  final Color renk;
  final String baslik, deger;
  final Color degerRenk;
  final String? not;
  final Map? ozelYer; // kullanıcının sorguladığı yer (uygulamada silinebilir)
  final (double, double)? hedef; // dokununca Google Haritalar'da parselden buraya yol tarifi
  const Bilgi(this.bolum, this.ikon, this.renk, this.baslik, this.deger,
      {this.degerRenk = Colors.white, this.not, this.ozelYer, this.hedef});
}

const _nufusBolumu = '§nüfus';

/// Bölge: parselin bulunduğu yeri tanıtan okunur özet (bolge.dart). Gelmeyen parça yazılmaz.
List<Bilgi> bolgeSatirlari(Map? b, {num? parselRakim, num? parselEgim}) {
  if (b == null) return const [];
  const bb = 'Bölge';
  const simge = {
    'sekil': (Icons.terrain_rounded, kKehribar),
    'manzara': (Icons.visibility_rounded, kMavi),
    'ortu': (Icons.forest_rounded, Color(0xFF9DB35A)),
    'degisim': (Icons.update_rounded, kMor),
    'urun': (Icons.eco_rounded, kYesil),
    'gecim': (Icons.insights_rounded, kSoluk),
  };
  return [
    if (b['baslik'] != null)
      Bilgi(bb, Icons.travel_explore_rounded, kYesil, 'Kısaca', '${b['baslik']}', degerRenk: kYesil),
    for (final c in Bolge.cumleler(b, parselRakim: parselRakim, parselEgim: parselEgim))
      Bilgi(bb, simge[c.$3]?.$1 ?? Icons.place_rounded, simge[c.$3]?.$2 ?? kSoluk, c.$1, c.$2),
  ];
}

String _kmYaz(dynamic v) {
  final k = sayiOku(v) ?? 0;
  return '${sayi(k, ondalik: k < 10 ? 1 : 0)} km';
}


/// Parselin bütün bilgileri, bölüm sırasıyla. [_nufusBolumu] satırı nüfus tablosunun yerini işaretler.
List<Bilgi> bilgiListesi(Kayit kayit, Map<String, dynamic> p, Map a) {

  final al = kayit.alan;
  final l = <Bilgi>[...incelemeSatirlari(a,al)];

  if (a['tkgmEksik'] == true) {
    l.add(const Bilgi('', Icons.error_rounded, kKirmizi, 'TAPU KADASTRO LİMİTİ',
        'Günlük sorgu limiti doldu, tapu bilgileri eksik',
        degerRenk: kKirmizi));
  }
  for (final x in (a['sit'] as List? ?? const [])) {
    final ad = '${x['ad'] ?? ''}';
    l.add(Bilgi('', Icons.account_balance_rounded, kKirmizi, 'SİT / KORUMA ALANI',
        ad.isEmpty ? '${x['tur']}' : sitAdi(x as Map),
        degerRenk: kKirmizi));
  }
  // resmi çevre düzeni planı: parselin bulunduğu yerdeki plan kararı, olduğu gibi
  for (final x in (a['plan'] as List? ?? const [])) {
    if (x is! Map) continue;
    final sit = x['sit'] == true;
    l.add(Bilgi('', sit ? Icons.account_balance_rounded : Icons.map_rounded, sit ? kKirmizi : kMavi,
        sit ? 'SİT / KORUMA ALANI · ÇEVRE DÜZENİ PLANI' : 'ÇEVRE DÜZENİ PLANI', '${x['deger']}',
        degerRenk: sit ? kKirmizi : Colors.white));
  }
  // aynı planda parselin çevresindeki (4 km) farklı kararlar: en yakın uzaklık ve yönle, olduğu gibi
  for (final x in (a['planCevre'] as List? ?? const [])) {
    if (x is! Map) continue;
    final sit = x['sit'] == true;
    final km = sayiOku(x['km']) ?? 0;
    final uz = km < 1 ? '${(km * 1000).round()} metre' : '${km.toStringAsFixed(1).replaceAll('.', ',')} km';
    l.add(Bilgi('', sit ? Icons.account_balance_rounded : Icons.map_outlined, sit ? kKirmizi : kMavi,
        'ÇEVRE DÜZENİ PLANI · YAKINDA', '${x['deger']} · $uz ${x['yon'] ?? ''}'.trim(),
        degerRenk: sit ? kKirmizi : Colors.white));
  }

  // parsel
  const pb = 'Parsel';
  final nitelik = tapuYazisi(p['nitelik']);
  final mevki = '${p['mevkii'] ?? p['mevki'] ?? p['Mevkii'] ?? ''}'.trim();
  if (al != null) {
    l.add(Bilgi(pb, Icons.straighten_rounded, kYesil, 'Alan', '${sayi(al)} m²${nitelik.isEmpty ? '' : ' · $nitelik'}'));
  }
  if (koyiciMevki(mevki)) {
    l.add(Bilgi(pb, Icons.cottage_rounded, kYesil, 'Köy içi', 'tapuda mevki: $mevki',not:'Mevki adı, resmî köy yerleşik alan sınırını göstermez.',
        degerRenk: kYesil));
  } else if (mevki.isNotEmpty) {
    l.add(Bilgi(pb, Icons.place_rounded, kMor, 'Mevki', mevki));
  }
  final g = a['egim'] as Map?;
  final ey = sayiOku(g?['yuzde']);
  if (ey != null) {
    l.add(Bilgi(pb, Icons.terrain_rounded, egimRenk(ey), 'Eğim',
        '%${ey.round()}${g?['tahmini'] == true ? ' (tahmini)' : ''}', degerRenk: egimRenk(ey)));
  }
  // en yakın bina (uydu çizimli bina kayıtları): yalnızca uzaklık; imar / köy içi hükmü vermez (2. madde)
  final eb = sayiOku(a['enYakinBina']);
  if (eb != null) {
    l.add(Bilgi(pb, Icons.house_rounded, kKehribar, 'En yakın bina noktası', eb < 1 ? 'parselde veya sınırda' : mesafe(eb)));
  }
  // parselin dibindeki (50 m) dere / kanal: üstte ayrıca, ne olduğu ve kaç metre olduğu yazılır
  for (final w in (a['sular'] as List? ?? const [])) {
    if (w is! Map || (sayiOku(w['m']) ?? 1e9) > 50) continue;
    final ad = suAdi(w);
    l.add(Bilgi(pb, Icons.water_rounded, const Color(0xFF3DD6F5), 'Parselin dibinde',
        '${ad ?? '${w['tur']} (adı haritada kayıtlı değil)'} · ${mesafe(w['m'])}${w['mevsimlik'] == true ? ' (mevsimlik)' : ''}',
        degerRenk: const Color(0xFF3DD6F5)));
  }
  l.addAll(bolgeSatirlari(a['bolgeOzeti'] as Map?,
      parselRakim: (a['egim'] as Map?)?['rakim'] as num?, parselEgim: (a['egim'] as Map?)?['yuzde'] as num?));

  // yakındaki yapı ve arsalar
  const ib = 'Yakındaki yapı ve arsalar (tapu niteliği)';
  final izinli = imarIzinliYerler(a);
  if (izinli.isNotEmpty) {
    for (final x in izinli) {
      l.add(Bilgi(ib, Icons.home_work_rounded, x.$1 <= 100 ? kYesil : (x.$1 <= 300 ? kKehribar : kMor),
          x.$2, '${mesafe(x.$1)}${x.$3.isEmpty ? '' : ' · ${x.$3}'}'));
    }
  }

  // ulaşım
  const ub = 'Ulaşım';
  // parselin dibindeki (500 m) yol yapımları ve planlanan yollar (OpenStreetMap)
  for (final w in (a['onundekiYol'] as List? ?? const [])) {
    if (w is! Map) continue;
    final ad = '${w['ad'] ?? ''}';
    final yapim = w['durum'] == 'Yapımda';
    l.add(Bilgi(ub, yapim ? Icons.construction_rounded : Icons.hourglass_top_rounded, yapim ? kYesil : kKehribar,
        '${w['tur']}${ad.isEmpty ? '' : ' ($ad)'}',
        '${mesafe(w['m'])} · ${yapim ? 'yapımda' : 'planlı'}',
        degerRenk: yapim ? kYesil : kKehribar));
  }
  final e = a['erisim'] as Map?;
  final yl = (a['yollar'] as List? ?? const []).whereType<Map>()
      .where((y) => sayiOku(y['m']) != null).toList()
    ..sort((p,q) => sayiOku(p['m'])!.compareTo(sayiOku(q['m'])!));
  final enYakinYol = yl.isEmpty ? null : yl.first;
  l.add(Bilgi(ub, Icons.signpost_rounded, erisimRengi(e), 'Kadastro yolu', yolOzeti(e)));
  if (enYakinYol != null) {
    if(enYakinYol['kisit']!=null)l.add(Bilgi(ub,Icons.no_transfer,kKehribar,'En yakın yolda kısıtlama','${enYakinYol['kisit']} · OpenStreetMap'));
    final ad = yolAdi('${enYakinYol['ad'] ?? ''}');
    l.add(Bilgi(ub, Icons.route_rounded, kMavi, 'Haritadaki en yakın yol',
        '${mesafe(enYakinYol['m'])} · ${enYakinYol['tur']}${ad.isEmpty ? '' : ' ($ad)'}'));
  }
  // satırın değeri etiketini tekrar etmez ("En yakın asfalt yol · 1,4 km · Asfalt yol" olmaz; 16. madde)
  String yolDegeri(Map y, [String etiket = '']) {
    var tur = '${y['tur'] ?? ''}';
    if (tur.isNotEmpty && trKucuk(etiket).contains(trKucuk(tur))) tur = '';
    final ad = yolAdi('${y['ad'] ?? ''}');
    return '${mesafe(y['m'])}${tur.isEmpty ? '' : ' · $tur'}${ad.isEmpty ? '' : ' · $ad'}';
  }

  final asf = e?['asfalt'] as Map?;
  final asfAyni = enYakinYol?['asfalt'] == true;
  if (asf != null && !asfAyni) {
    l.add(Bilgi(ub, Icons.add_road_rounded, kMavi, 'En yakın asfalt yol', yolDegeri(asf, 'En yakın asfalt yol')));
  }
  final ana = a['anaYol'] as Map?;
  if (ana != null) {
    l.add(Bilgi(ub, Icons.alt_route_rounded, kMavi, 'En yakın ana yol', yolDegeri(ana, 'En yakın ana yol')));
  }

  // nüfus tablosu yeri
  final seri = nufusSerisi(a['koyNufus'] as Map?);
  if (seri.length >= 2) l.add(Bilgi(_nufusBolumu, Icons.groups_rounded, kKehribar, '', ''));

  // konum (en yakından uzağa sıralı)
  const kb = 'Konum ve uzaklıklar';
  final konum = <(double, Bilgi)>[];
  // parselin ilçesi ilin (tek) merkez ilçesiyse (ör. Muğla'da Menteşe) il merkezi ile ilçe merkezi aynı yerdir:
  // aynı yer ve aynı nüfus iki satır olmaz, tek satırda "il merkezi · X ilçesi" yazılır.
  final ilN = a['ilNufus'] as Map?;
  final ilceIlMerkezi = ((ilN?['adet'] as num?)?.toInt() ?? 1) == 1 &&
      '${ilN?['merkezIlce'] ?? ''}'.isNotEmpty &&
      trKucuk('${ilN?['merkezIlce']}') == trKucuk(kayit.ilce) &&
      (a['merkezler'] as List? ?? const []).any((m) => m['grup'] == 'il');
  Map? nufusOf(String grup) => grup == 'koy'
      ? a['koyNufus'] as Map?
      : grup == 'ilce'
          ? a['ilceNufus'] as Map?
          : grup == 'il'
              // eski analizlerde il merkezi nüfusu yanlışlıkla bir mahalleden alınmış olabilir: gösterilmez
              ? ((a['ilNufus'] as Map?)?['merkezIlce'] != null &&
                      !RegExp(r'mahalle|köyü|koyu', caseSensitive: false)
                          .hasMatch('${(a['ilNufus'] as Map)['merkezIlce']}')
                  ? a['ilNufus'] as Map?
                  : null)
              : null;
  String nufusTuru(String grup) {
    if (grup == 'ilce') return trKucuk(kayit.ilce) == 'merkez' ? 'il merkezi · merkez ilçe nüfusu' : 'ilçe nüfusu';
    if (grup != 'il') return 'nüfus';
    final n = a['ilNufus'] as Map?;
    final adet = (n?['adet'] as num?)?.toInt() ?? 1;
    if (adet > 1) return 'şehir merkezi ($adet merkez ilçe) nüfusu';
    final ad = '${n?['merkezIlce'] ?? ''}';
    if (ilceIlMerkezi) return 'il merkezi · $ad ilçesi nüfusu';
    return ad.isEmpty || ad == 'Merkez' ? 'merkez ilçe nüfusu' : '$ad (merkez ilçe) nüfusu';
  }
  for (final m in (a['merkezler'] as List? ?? const [])) {
    final grup = '${m['grup']}';
    if (ilceIlMerkezi && grup == 'ilce') continue;
    final n = grup == 'komsuIlce'
        ? {'nufus': m['nufus'], 'yil': m['nufusYil']}
        : (grup == 'koy' && seri.length >= 2)
            ? null
            : nufusOf(grup);
    // parsel tapuda köyün içindeyse (mevki "Köyiçi") köye uzaklık yazılmaz: "köyün içinde"
    // köye uzaklık köyün ilk evinden (kullanıcı isteği); merkezine uzaklık ve süresi yanında
    final ilkEv = grup == 'koy' ? sayiOku(m['ilkEvM']) : null;
    final uz = ilkEv != null
            ? '${ilkEv < 1 ? 'bitişik' : mesafe(ilkEv)} · yerleşim kümesindeki yapıya kuş uçuşu · köy merkezine '
                '${yolMakul(m) ? '${mesafe(m['yolM'])}, araçla ${sure(m['dk'])}' : '${mesafe(m['kusM'])} kuş uçuşu'}'
        : yolMakul(m)
            ? '${mesafe(m['yolM'])} (araçla ${sure(m['dk'])})'
                // yol kuş uçuşunun 2,5 katından uzunsa (dağ, göl, köprü yok) kuş uçuşu da yazılır
                '${(sayiOku(m['kusM']) ?? 0) > 500 && (sayiOku(m['yolM']) ?? 0) > 2.5 * (sayiOku(m['kusM']) ?? 1e12) ? ' · kuş uçuşu ${mesafe(m['kusM'])}' : ''}'
            : '${mesafe(m['kusM'] ?? m['yolM'])} kuş uçuşu${m['feribot'] == true ? ' · feribotla ulaşılır' : ''}';
    final yil = int.tryParse('${n?['yil'] ?? ''}');
    // nüfusu doğrulanamasa da yerin ne olduğu yazılır (kullanıcı: "köy mü ilçe mi bilemiyorum")
    final tip = switch (grup) {
      'ilce' => trKucuk(kayit.ilce) == 'merkez' ? 'il merkezi' : 'ilçe merkezi',
      'il' => 'il merkezi',
      'komsuIlce' => 'ilçe merkezi',
      'yerlesim' => '${m['etiket']}'.contains('il merkezi') ? 'komşu il merkezi' : 'ilçe merkezi',
      'koy' => 'parselin köyü / mahallesi',
      _ => '',
    };
    final nufus = n == null || n['nufus'] == null
        ? (tip.isEmpty ? '' : ' · $tip')
        : ' · ${grup == 'komsuIlce' ? (m['nufusEtiket'] ?? 'ilçe nüfusu') : nufusTuru(grup)} ${sayi(n['nufus'] as num)}${yil == null ? '' : ' ($yil)'}'
            '${n['onceki'] == null || n['okuma'] != 3 ? '' : ' · ${n['oncekiYil']}: ${sayi(n['onceki'] as num)}'}';
    final metre = ilkEv ?? ((yolMakul(m) ? sayiOku(m['yolM']) : null) ?? sayiOku(m['kusM']) ?? sayiOku(m['yolM']) ?? double.infinity);
    // yerin ne olduğu (haritadaki türü + Wikidata'daki Türkçe kısa açıklaması)
    final cins = '${m['cins'] ?? ''}', aciklama = '${m['aciklama'] ?? ''}';
    final cinsAddaVar = cins.isNotEmpty && trKucuk('${m['ad']}').contains(trKucuk(cins));
    final ne = grup != 'bolge'
        ? ''
        : [
            if (cins.isNotEmpty && !cinsAddaVar) cins,
            if (aciklama.isNotEmpty && !trKucuk(aciklama).contains(trKucuk(cins.split(' ').first))) aciklama,
          ].join(' · ');
    final (ikon, renk) = konumSimge(m);
    konum.add((metre, Bilgi(
      kb,
      ikon,
      renk,
      grup == 'komsuIlce' && '${m['il'] ?? ''}'.isNotEmpty && Analiz.slug('${m['il']}') != Analiz.slug(kayit.il) &&
              Analiz.slug('${m['il']}') != Analiz.slug('${m['ad']}')
          ? '${m['ad']} (${m['il']})'
          : '${m['ad']}',
      '$uz$nufus${ne.isEmpty ? '' : ' · $ne'}',
      ozelYer: grup == 'ozel' ? m as Map : null,
      hedef: sayiOku(m['lat']) == null || sayiOku(m['lon']) == null
          ? null
          : (sayiOku(m['lat'])!, sayiOku(m['lon'])!),
    )));
  }
  final gd = a['golDeniz'] as Map?;
  if (sayiOku(gd?['denizKm']) != null) {
    konum.add((sayiOku(gd!['denizKm'])! * 1000,
        Bilgi(kb, Icons.sailing_rounded, kRenkDeniz, 'Deniz',
            denizYazisi(gd))));
  }
  final dereAdlari = {for (final w in (a['sular'] as List? ?? const [])) if (w is Map) '${w['ad'] ?? ''}'};
  for (final gl in (gd?['goller'] as List? ?? const [])) {
    // aynı nehir dereler listesinde (3 km) zaten yazıyorsa ikinci kez yazılmaz
    if (gl['tur'] == 'Nehir / çay' && dereAdlari.contains('${gl['ad']}')) continue;
    konum.add(((sayiOku(gl['km']) ?? 0) * 1000,
        Bilgi(kb, suSimge('${gl['tur']}'), kRenkSu, suAdiDuzelt('${gl['ad']}'),
            '${_kmYaz(gl['km'])} kuş uçuşu · ${trKucuk('${gl['tur']}')}')));
  }
  // dereler, çaylar, kanallar da konum listesinde, uzaklık sırasıyla (kullanıcı isteği)
  if (!osmYok(a)) {
    for (final w in (a['sular'] as List? ?? const [])) {
      if (w is! Map || (sayiOku(w['m']) ?? 1e9) <= 50) continue; // "Parselin dibinde" satırında yazılı
      final ad = suAdi(w);
      // suyun türü her zaman yazılır ("Kocaçay · 2,0 km · dere"): ad türünü söylese de söylemese de
      konum.add((sayiOku(w['m']) ?? 1e9, Bilgi(kb, suSimge('${w['tur']}'), kRenkSu, ad ?? '${w['tur']}',
          '${mesafe(w['m'])}${ad == null ? ' · adı haritada kayıtlı değil' : ' · ${trKucuk('${w['tur']}')}'}'
          '${w['mevsimlik'] == true ? ' · mevsimlik' : ''}')));
    }
  }
  konum.sort((x, y) => x.$1.compareTo(y.$1));
  l.addAll(konum.map((e) => e.$2));

  // altyapı ve su
  const ab = 'Altyapı ve su';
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
      final ad = '${w['ad'] ?? ''}'.trim();
      // adı olmayan uzak çeşme / kuyu / pınar hangisi olduğu bilinemeyeceği için yazılmaz (1 km'den uzaksa)
      if (ad.isEmpty &&
          const {'Çeşme', 'Su kuyusu', 'Pınar / su kaynağı'}.contains('${w['tur']}') &&
          (sayiOku(w['m']) ?? 1e9) > 1000) {
        continue;
      }
      l.add(Bilgi(ab, ikonlar[grup] ?? Icons.plumbing_rounded, renkler[grup] ?? kSoluk,
          ad.isEmpty ? '${w['tur']}' : '${w['tur']} · $ad', [mesafe(w['m']),if(w['volt']!=null)'${w['volt']} V',if(w['operator']!=null)'${w['operator']}'].join(' · ')));
    }
  }

  // çevredeki önemli yerler (ilçe sınırı yok): hizmetler ve tesisler, her türden en yakını
  final varolanAd = <String>{
    for (final x in [
      ...(a['deger'] is Map ? ((a['deger'] as Map)['projeler'] as List? ?? const []) : const []),
      ...(a['deger'] is Map ? ((a['deger'] as Map)['tesisler'] as List? ?? const []) : const []),
      ...(a['projeler'] as List? ?? const []),
      ...(a['cevre'] as List? ?? const []),
    ])
      if (x is Map && '${x['ad'] ?? ''}'.isNotEmpty) trKucuk('${x['ad']}')
  };
  final varolanTur = <String>{for (final x in (a['cevre'] as List? ?? const [])) if (x is Map) '${x['tur']}'};
  const hizmetIkon = {
    'Hastane': Icons.local_hospital_rounded,
    'Ağız ve diş sağlığı': Icons.medical_services_rounded,
    'Tıp merkezi / poliklinik': Icons.medical_services_rounded,
    'Sağlık ocağı / ASM': Icons.medical_services_rounded,
    'Sağlık evi': Icons.medical_services_rounded,
    'Okul': Icons.school_rounded,
    'Market': Icons.shopping_cart_rounded,
    'Pazar yeri': Icons.storefront_rounded,
    'Akaryakıt istasyonu': Icons.local_gas_station_rounded,
    'Kaplıca / termal': Icons.hot_tub_rounded,
    'Tren istasyonu': Icons.train_rounded,
    'Otobüs terminali': Icons.directions_bus_rounded,
    'Otoyol giriş-çıkışı': Icons.alt_route_rounded,
    'Kamp alanı': Icons.cabin_rounded,
    'Soğuk hava deposu': Icons.ac_unit_rounded,
    'Süt toplama merkezi': Icons.water_drop_rounded,
    'Kooperatif': Icons.groups_rounded,
    'Eczane': Icons.local_pharmacy_rounded,
    'Veteriner': Icons.pets_rounded,
    'Jandarma / polis': Icons.local_police_rounded,
    'PTT': Icons.local_post_office_rounded,
    'İtfaiye': Icons.fire_truck_rounded,
    'Banka': Icons.account_balance_rounded,
    'Üniversite': Icons.account_balance_rounded,
    'Baz istasyonu / verici': Icons.cell_tower_rounded,
    'Hayvan çiftliği': Icons.agriculture_rounded,
    'Maden / taş ocağı': Icons.landscape_rounded,
    'Askeri alan': Icons.shield_rounded,
    'Çöplük / döküm alanı': Icons.delete_rounded,
  };
  for (final grup in const ['hizmet', 'tesis']) {
    final bolum = grup == 'hizmet' ? 'Yakındaki hizmetler · kuş uçuşu' : 'Yakındaki tesisler · kuş uçuşu';
    for (final x in (a['onemliYerler'] as List? ?? const [])) {
      if (x is! Map || x['grup'] != grup) continue;
      final ad = '${x['ad'] ?? ''}';
      if (ad.isNotEmpty && varolanAd.contains(trKucuk(ad))) continue;
      if (varolanTur.contains('${x['tur']}')) continue;
      l.add(Bilgi(bolum, hizmetIkon[x['tur']] ?? Icons.factory_rounded, grup == 'hizmet' ? kYesil : kMor,
          '${x['tur']}',
          '${mesafe((sayiOku(x['km']) ?? 0) * 1000)}${ad.isEmpty ? '' : ' · $ad'}${x['sahip'] == null || trKucuk(ad).contains(trKucuk('${x['sahip']}')) ? '' : ' (${x['sahip']})'}'
          '${x['uretim'] == null || trKucuk(ad).contains(trKucuk('${x['uretim']}')) ? '' : ' · ${x['uretim']}'}',
          hedef: sayiOku(x['lat']) == null || sayiOku(x['lon']) == null ? null : (sayiOku(x['lat'])!, sayiOku(x['lon'])!)));
    }
  }

  // çevre
  const cb = 'Çevre (3 km)';
  // TAPU (resmî kaynak, kullanıcı: önce resmî kaynak): çevredeki parsellerden niteliği orman / dere olan en yakını
  (double, Map)? tapuEnYakin(bool Function(String) uyar) {
    (double, Map)? en;
    for (final x in [
      ...(a['komsular'] as List? ?? const []),
      ...(a['yapiParselleri'] as List? ?? const []),
    ]) {
      if (x is! Map || !uyar(trKucuk('${x['nitelik'] ?? ''}'))) continue;
      final d = sayiOku(x['m']);
      if (d != null && (en == null || d < en.$1)) en = (d, x);
    }
    return en;
  }
  final mera=tapuEnYakin((n)=>RegExp(r'(^|\s)mera(\s|$)').hasMatch(n));
  if(mera!=null)l.add(Bilgi(cb,Icons.grass,kYesil,'Tapuda mera','${mesafe(mera.$1)} · ${adaParselMetni(mera.$2['adaParsel'])}'));
  final tOrman = tapuEnYakin((n) => n.contains('orman'));
  if (tOrman != null) {
    l.add(Bilgi(cb, Icons.forest_rounded, kYesil, 'Tapuda orman',
        '${tOrman.$1 < 1 ? 'bitişik' : mesafe(tOrman.$1)} · ${tapuYazisi(tOrman.$2['nitelik'])} · ${adaParselMetni(tOrman.$2['adaParsel'])}'));
  }
  final tDere = tapuEnYakin((n) => RegExp(r'(^|[^a-zçğıöşü])(dere|çay|ırmak|nehir|ark|kanal)').hasMatch(n));
  if (tDere != null) {
    l.add(Bilgi(cb, Icons.waves_rounded, kRenkSu, 'Tapuda dere / su',
        '${tDere.$1 < 1 ? 'bitişik' : mesafe(tDere.$1)} · ${tapuYazisi(tDere.$2['nitelik'])} · ${adaParselMetni(tDere.$2['adaParsel'])}'));
  }
  if (a['orman'] != null) l.add(Bilgi(cb, Icons.forest_rounded, kYesil, 'Haritada ağaçlık alan', mesafe(a['orman'])));
  // "Çevre (3 km)" başlığı altında 3 km'den uzak demiryolu yazılmaz
  if (a['demiryolu'] != null && (sayiOku(a['demiryolu']) ?? 1e9) <= 3000) l.add(Bilgi(cb, Icons.train_rounded, kSoluk, 'Demiryolu', mesafe(a['demiryolu'])));
  for (final x in (a['cevre'] as List? ?? const [])) {
    // Örtülüce: eski kayıtlardaki adsız su (maden çukuru) yazılmaz (9. madde)
    if ('${x['tur']}' == 'Göl / gölet / baraj' && '${x['ad'] ?? ''}'.trim().isEmpty) continue;
    final (ik, rk) = cevreSimge('${x['tur']}');
    l.add(Bilgi(cb, ik, rk, '${x['tur']}',
        '${mesafe(x['m'])}${'${x['ad'] ?? ''}'.isEmpty ? '' : ' · ${x['ad']}'}${x['uretim'] == null ? '' : ' · ${x['uretim']}'}'));
  }

  // projeler
  const prb = 'Yakındaki projeler ve tesisler';
  final d = a['deger'] as Map?;
  // parselin çevresindeki inşaat alanları, yapımı süren baraj / gölet, planlanan sanayi / konut alanları,
  // planlanan ya da yapımı süren yollar (500 m'dekiler yukarıda ulaşımda yazılı)
  final buyukProjeAdlari = {
    for (final x in (d?['projeler'] as List? ?? const [])) if (x is Map && '${x['ad'] ?? ''}'.isNotEmpty) trKucuk('${x['ad']}')
  };
  // iki listedeki projeler tek listede toplanır, aynı proje tek satıra iner (kullanıcı: aynı bilgi iki kez yazılmaz)
  final adaylar = <({String tur, String ad, double km, String durum, bool bolge})>[];
  for (final w in (a['projeler'] as List? ?? const [])) {
    if (w is! Map) continue;
    if (w['yol'] == true && (sayiOku(w['m']) ?? 0) <= 500) continue;
    final ad = '${w['ad'] ?? ''}';
    if (ad.isNotEmpty && buyukProjeAdlari.contains(trKucuk(ad))) continue;
    // aynı proje bölge listesinde de varsa (adsız: aynı tür, yakın mesafe) ikinci kez yazılmaz
    final km = (sayiOku(w['m']) ?? 0) / 1000;
    if ((d?['projeler'] as List? ?? const []).any((x) =>
        x is Map &&
        trKucuk('${x['tur']}').contains(trKucuk('${w['tur']}').replaceAll('yapımı süren ', '').replaceAll('planlanan ', '')) &&
        ((sayiOku(x['km']) ?? 99) - km).abs() < 0.5)) {
      continue;
    }
    adaylar.add((tur: '${w['tur']}', ad: ad, km: km, durum: '${w['durum'] ?? ''}', bolge: false));
  }
  for (final x in (d?['projeler'] as List? ?? const [])) {
    if (x is! Map) continue;
    adaylar.add((tur: '${x['tur']}', ad: '${x['ad'] ?? ''}', km: sayiOku(x['km']) ?? 0, durum: '${x['durum']}', bolge: true));
  }
  adaylar.sort((p, q) => p.km.compareTo(q.km));
  // yolun ana türü: "Yapımı süren devlet yolu bağlantısı" → "devlet yolu"
  String anaTur(String tur) => trKucuk(tur)
      .replaceAll('yapımı süren ', '')
      .replaceAll('planlanan ', '')
      .replaceAll(RegExp(r'\s*bağlantısı$'), '')
      .trim();
  bool baglanti(({String tur, String ad, double km, String durum, bool bolge}) x) =>
      trKucuk(x.tur).endsWith('bağlantısı') || trKucuk(x.ad).contains('bağlantı') || trKucuk(x.ad).contains('kavşağı');
  final secilen = <({String tur, String ad, double km, String durum, bool bolge})>[];
  for (final x in adaylar) {
    final ad = trKucuk(x.ad);
    // aynı adlı proje (aynı yolun parçaları) yalnızca en yakın haliyle
    if (ad.isNotEmpty && secilen.any((y) => trKucuk(y.ad) == ad)) continue;
    // adsız parça: aynı türde ve aynı durumda adlı bir parça 1 km içindeyse o yolun parçasıdır
    if (ad.isEmpty &&
        adaylar.any((y) =>
            y.ad.isNotEmpty && y.durum == x.durum && anaTur(y.tur) == anaTur(x.tur) && (y.km - x.km).abs() <= 1)) {
      continue;
    }
    if (ad.isEmpty && secilen.any((y) => y.ad.isEmpty && y.tur == x.tur && y.durum == x.durum)) continue;
    // kavşak / bağlantı kolları: her yol türü ve durum için yalnızca en yakın kavşak
    if (baglanti(x) &&
        secilen.any((y) => baglanti(y) && y.durum == x.durum && anaTur(y.tur) == anaTur(x.tur))) {
      continue;
    }
    secilen.add(x);
  }
  for (final x in secilen) {
    final renk = x.durum == 'Yapımda' ? kYesil : (x.durum == 'Planlı' ? kKehribar : kMavi);
    // planlanan proje kum saati, yapımı süren inşaat simgesiyle (kullanıcı isteği)
    final planli = x.durum == 'Planlı' || trKucuk('${x.tur} ${x.durum}').contains('planlan');
    l.add(Bilgi(prb, planli ? Icons.hourglass_top_rounded : (x.bolge ? Icons.trending_up_rounded : Icons.construction_rounded), renk,
        '${x.tur}${x.ad.isEmpty ? '' : ' (${x.ad})'}',
        x.bolge ? '${_kmYaz(x.km)} · ${x.durum}' : '${mesafe(x.km * 1000)}${x.durum.isEmpty ? '' : ' · ${trKucuk(x.durum)}'}'));
  }
  return satirDenetimi(l);
}

/// KALICI SATIR DENETİMİ (kullanıcı: "her hatayı tek tek söyleyemem, kalıcı düzeltme ekle"; 39. madde).
/// Ekrana ve afişe giden HER satır buradan geçer. Tek bir parsele değil, hata TÜRLERİNE karşıdır:
/// - Bozuk / ham veri satırı yazılmaz: internet adresi, XML / HTML parçası, ad alanı (opengis), "null", "NaN",
///   "Infinity", "Instance of", süslü / köşeli parantezli ham kayıt.
/// - Boş bilgi satırı yazılmaz: "bulunamadı / alınamadı / bilgi yok" (3. madde).
/// - Aynı satır iki kez yazılmaz; değerin içinde aynı parça iki kez ya da başlığın kendisi tekrar edilmez
///   ("Asfalt yol · Asfalt yol" olmaz).
/// - Başlığında yarıçap yazan bölümde ("Çevre (3 km)") o yarıçaptan uzak satır yazılmaz.
/// - Sayı yazımı Türkçe: "2.6 km" → "2,6 km".
/// Atılan her satır [sonAtilanSatirlar]'a yazılır: deneme düzeni (kontrol_test) bunu HATA sayar, yani uygulama
/// bozuk satırı kullanıcıya göstermez, ama hatanın kaynağı yine de bulunup düzeltilir.
final sonAtilanSatirlar = <String>[];
final _bozukVeri = RegExp(
    r'https?://|www\.|xmlns|opengis|schemaLocation|<\/?[A-Za-z][^>]*>|(^|[\s:(])null($|[\s,)])|\bNaN\b|Infinity|Instance of|[{}\[\]]|ServiceException',
    caseSensitive: false);
final _bosBilgi = RegExp(r'bulunamad|alınamad|bilgi yok|veri yok|undefined', caseSensitive: false);

List<Bilgi> satirDenetimi(List<Bilgi> l) {
  sonAtilanSatirlar.clear();
  final sonuc = <Bilgi>[];
  final gorulen = <String>{};
  String sade(String s) => trKucuk(s).replaceAll(RegExp(r'[\s·:,.()-]+'), ' ').trim();
  for (final b0 in l) {
    // Vikipedi kaynak işaretleri ("[1]", "[kaynak belirtilmeli]") metnin parçası değildir
    final b = RegExp(r'\[[^\]]{0,30}\]').hasMatch(b0.deger)
        ? Bilgi(b0.bolum, b0.ikon, b0.renk, b0.baslik,
            b0.deger.replaceAll(RegExp(r'\s?\[[^\]]{0,30}\]'), '').trim(),
            degerRenk: b0.degerRenk, not: b0.not, ozelYer: b0.ozelYer, hedef: b0.hedef)
        : b0;
    final metin = '${b.baslik} ${b.deger} ${b.not ?? ''}';
    if (_bozukVeri.hasMatch(metin)) {
      sonAtilanSatirlar.add('bozuk veri: ${b.bolum} | ${b.baslik} | ${b.deger}');
      continue;
    }
    if (_bosBilgi.hasMatch(metin)) {
      sonAtilanSatirlar.add('boş bilgi: ${b.bolum} | ${b.baslik} | ${b.deger}');
      continue;
    }
    // değerin parçaları: başlığı ya da birbirini tekrar eden parça atılır
    var deger = b.deger;
    final parcalar = deger.split(' · ');
    if (parcalar.length > 1 || (b.baslik.isNotEmpty && sade(deger) == sade(b.baslik))) {
      final kalan = <String>[];
      final ps = <String>{};
      for (final p in parcalar) {
        final s = sade(p);
        if (s.isEmpty || (s == sade(b.baslik) && b.baslik.isNotEmpty) || !ps.add(s)) continue;
        kalan.add(p);
      }
      deger = kalan.join(' · ');
    }
    deger = deger.replaceAllMapped(RegExp(r'(\d)\.(\d) ?(km|m)\b'), (x) => '${x[1]},${x[2]} ${x[3]}');
    // yalnızca yer adından oluşan "ad" (adres) ad değildir: "Erdek/Balıkesir", "Söke, Aydın" (41. madde)
    if (deger.contains(' · ')) {
      final ps = deger.split(' · ');
      final kalan = [
        for (final p in ps)
          if (!(RegExp(r'^[A-ZÇĞİÖŞÜ][^\s/,-]+(\s*[/,-]\s*[A-ZÇĞİÖŞÜ][^\s/,-]+)+$').hasMatch(p.trim()) &&
              p.split(RegExp(r'\s*[/,-]\s*')).every((w) => KoyOzeti.ilMi(w) || KoyOzeti.ilceMi(w))))
            p
      ];
      if (kalan.length != ps.length) deger = kalan.join(' · ');
    }
    // karışık büyük-küçük harfli bozuk yazım düzeltilir: "ÖZel Aydin GÖZ SÖKe Tip Merkezİ" → "Özel Aydin GÖZ Söke Tip Merkezi"
    if (RegExp(r'[a-zçğıöşü][A-ZÇĞİÖŞÜ]|\b[A-ZÇĞİÖŞÜ]{2}[a-zçğıöşü]').hasMatch(deger)) {
      deger = deger.split(' ').map((w) {
        // sözcükte baştan sonra bir büyük harf ve bir küçük harf birlikteyse bozuk yazımdır ("SÖKe", "Merkezİ", "ÖZel")
        final ic = w.length > 1 ? w.substring(1) : '';
        final bozuk = RegExp('[A-ZÇĞİÖŞÜ]').hasMatch(ic) && RegExp('[a-zçğıöşü]').hasMatch(w);
        if ((!bozuk && !RegExp(r'^[A-ZÇĞİÖŞÜ]{2,}$').hasMatch(w)) || w.length < 2) return w;
        if (RegExp(r'^[A-ZÇĞİÖŞÜ0-9]{2,4}$').hasMatch(w)) return w; // kısaltma (ASM, TOKİ, PTT)
        final k = trKucuk(w);
        final ilk = k.substring(0, 1);
        return (ilk == 'i' ? 'İ' : ilk == 'ı' ? 'I' : ilk.toUpperCase()) + k.substring(1);
      }).join(' ');
    }
    // yarıçaplı bölüm: ilk uzaklık bölüm yarıçapını aşamaz
    final yc = RegExp(r'\((\d+(?:,\d+)?) km\)').firstMatch(b.bolum);
    final ilk = RegExp(r'^(\d+(?:[.,]\d+)?) (km|metre|m)\b').firstMatch(deger.trim());
    if (yc != null && ilk != null) {
      final r = double.parse(yc[1]!.replaceAll(',', '.'));
      var u = double.parse(ilk[1]!.replaceAll('.', '').replaceAll(',', '.'));
      if (ilk[2] != 'km') u /= 1000;
      if (u > r + 0.05) {
        sonAtilanSatirlar.add('yarıçap dışı: ${b.bolum} | ${b.baslik} | ${b.deger}');
        continue;
      }
    }
    if (!gorulen.add('${b.bolum}|${sade(b.baslik)}|${sade(deger)}')) {
      // aynı satır ikinci kez: hata değil sessizce birleşir ama denemede görünür
      if (b.baslik.isNotEmpty || deger.isNotEmpty) sonAtilanSatirlar.add('iki kez: ${b.bolum} | ${b.baslik} | ${b.deger}');
      continue;
    }
    sonuc.add(deger == b.deger
        ? b
        : Bilgi(b.bolum, b.ikon, b.renk, b.baslik, deger,
            degerRenk: b.degerRenk, not: b.not, ozelYer: b.ozelYer, hedef: b.hedef));
  }
  return sonuc;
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
          Flexible(
            child: Text(trBuyuk(ad),
                style: const TextStyle(
                    color: kKehribar, fontSize: 12.5, fontWeight: FontWeight.w900, letterSpacing: 1.6)),
          ),
          const SizedBox(width: 10),
          const Expanded(child: Divider(color: kKenar, thickness: 1)),
        ]),
      );

  static Widget _satir(Bilgi b, {Widget? sag}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Simge(b.ikon, b.renk, boy: 26),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(TextSpan(children: [
                TextSpan(
                    text: '${b.baslik}  ',
                    style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w800, fontSize: 14.5)),
                TextSpan(
                    text: b.deger,
                    style: TextStyle(color: b.degerRenk, fontWeight: FontWeight.w900, fontSize: 15.5)),
              ])),
              if (b.not != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(b.not!,
                      style: const TextStyle(color: kSoluk, fontWeight: FontWeight.w600, fontSize: 12.5)),
                ),
            ]),
          ),
          if (sag != null) sag,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final a = analiz ?? const <String, dynamic>{};
    final (ozet, icerik, mevki) = afisBolumleri(kayit, p, a, onSorgula: onSorgula, onSil: onSil, uygulama: true);
    final nufus = a['koyNufus'] as Map?;
    // afişle aynı düzen; telefonda rahat okunsun diye yazılar biraz büyük
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.15)),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF0A0E1C),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: _afisCizgi),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (mevki != null) Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 8), child: _mevkiSatiri(mevki)),
          if (ozet != null) ozet,
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ...icerik,
            ]),
          ),
        ]),
      ),
    );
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

class _ErisimKarti extends StatelessWidget {
  final Map<String, dynamic> analiz;
  const _ErisimKarti({required this.analiz});
  @override
  Widget build(BuildContext context) {
    final e = analiz['erisim'] as Map? ?? const {};
    final asfalt = e['asfalt'] as Map?;
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const _Baslik(Icons.directions_car_rounded, kYesil, 'Yol cephesi ve ulaşım'),
        Text(yolOzeti(e), style: TextStyle(fontSize: 17, color: erisimRengi(e))),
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
                    Text((p['nitelik'] ?? '').toString().isEmpty ? 'Nitelik yazılmamış' : tapuYazisi(p['nitelik']),
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15.5)),
                    Text('${adaParselMetni(p['adaParsel'])} · ${p['yon']}',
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
    ne = '${tapuYazisi(ky?['nitelik'])} · ${adaParselMetni(ky?['adaParsel'])}';
  }
  for (final x in (a['komsular'] as List? ?? const [])) {
    if (!_evNiteligi.hasMatch(trKucuk('${x['nitelik'] ?? ''}'))) continue;
    final d = sayiOku(x['m']);
    if (d == null) continue;
    if (m == null || d < m) {
      m = d;
      ne = '${tapuYazisi(x['nitelik'])} · ${adaParselMetni(x['adaParsel'])}';
    }
  }
  return m == null ? null : (m, ne);
}

/// Türkçe büyük harf (i → İ, ı → I).
String trBuyuk(String s) => s.replaceAll('i', 'İ').replaceAll('ı', 'I').toUpperCase();

/// Tapu niteliğini cümle düzeninde yazar ("İÇİNDE AHŞAP EV OLAN TARLA" → "İçinde ahşap ev olan tarla").
/// Kelimeler değiştirilmez, yalnızca harf büyüklüğü düzeltilir.
String tapuYazisi(dynamic s) {
  final t = trKucuk('${s ?? ''}').replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return '';
  return trBuyuk(t.substring(0, 1)) + t.substring(1);
}

/// Ada 0 ya da boşsa yalnızca parsel yazılır.
String adaParselYazi(dynamic ada, dynamic parsel) {
  final a = '${ada ?? ''}'.trim(), p = '${parsel ?? ''}'.trim();
  final adaYok = a.isEmpty || int.tryParse(a) == 0;
  if (p.isEmpty) return adaYok ? '' : 'Ada $a';
  return adaYok ? 'Parsel $p' : 'Ada $a · Parsel $p';
}

/// "0/584", "/584", "12/5" biçimindeki tapu kaydını okunur yazar.
String adaParselMetni(dynamic ap) {
  final s = '${ap ?? ''}'.trim();
  if (s.isEmpty) return '';
  final i = s.indexOf('/');
  if (i < 0) return s;
  return adaParselYazi(s.substring(0, i), s.substring(i + 1));
}

/// Tapuda arsa, ev/bina, depo, ahır, ağıl nitelikli yakın parseller.
/// Kaynak yalnızca tapu kaydı; en yakından uzağa, tekrarsız.

/// Tapu Kadastro'da mevki "Köyiçi" / "Köy içi" mi? (köy içi bilgisinin tek kaynağı budur)
bool koyiciMevki(dynamic mevki) {
  final t = trKucuk('${mevki ?? ''}').replaceAll(RegExp(r'[\s.\-]'), '');
  return t.contains('köyiçi') || t.contains('koyici') || t.contains('köyici');
}

List<(double, String, String)> imarIzinliYerler(Map? a, {int enFazla = 5}) {
  if (a == null) return const [];
  final l = <(double, String, String)>[];
  final gorulen = <String>{};
  void ekle(dynamic nitelik, dynamic ap, dynamic m, [dynamic mevki]) {
    var n = '${nitelik ?? ''}'.trim();
    final d = sayiOku(m);
    final koyici = koyiciMevki(mevki);
    if (d == null) return;
    if (n.isEmpty || !imarNiteligi(n)) return;
    n = tapuYazisi(n);
    if (koyici) n = n.isEmpty ? 'Köyiçi' : '$n · Köyiçi';
    final anahtar = '${ap ?? n}';
    if (!gorulen.add(anahtar)) return;
    l.add((d, n, adaParselMetni(ap)));
  }

  final ky = a['koyYerlesim'] as Map?;
  if (ky?['tur'] == 'yapi') ekle(ky?['nitelik'], ky?['adaParsel'], ky?['m']);
  for (final x in (a['komsular'] as List? ?? const [])) {
    ekle(x['nitelik'], x['adaParsel'], x['m'], x['mevki']);
  }
  for (final x in (a['yapiParselleri'] as List? ?? const [])) {
    ekle(x['nitelik'], x['adaParsel'], x['m'], x['mevki']);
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
      return '${mesafe(k['m'])} · tapuda ${tapuYazisi(k['nitelik'])} (${adaParselMetni(k['adaParsel'])})';
    case 'kadastrosuz':
      return '${mesafe(k['m'])} · kadastrosu yapılmamış köy alanı başlıyor';
  }
  return '—';
}

/// Suyun okunur adı: haritadaki ad türünü söylemiyorsa türü eklenir ("Karasu" → "Karasu Deresi").
String? suAdi(Map w) {
  final ad = '${w['ad'] ?? ''}'.trim();
  if (ad.isEmpty) return null;
  if (RegExp(r'(dere|deresi|çay|çayı|nehri|ırmak|ırmağı|kanal|kanalı|arık|arığı|suyu|gölü|göleti|barajı)$',
          caseSensitive: false)
      .hasMatch(trKucuk(ad))) {
    return ad;
  }
  switch ('${w['tur']}') {
    case 'Dere':
      return '$ad Deresi';
    case 'Kanal':
    case 'Tahliye kanalı':
      return '$ad Kanalı';
    case 'Arık / hendek':
      return '$ad Arığı';
    case 'Nehir / çay':
      return '$ad (nehir / çay)';
  }
  return ad;
}

String suYazisi(Map w) {
  final ad = (w['ad'] ?? '').toString();
  final ms = w['mevsimlik'] == true ? ' (mevsimlik)' : '';
  return '${mesafe(w['m'])} · ${w['tur']}${ad.isEmpty ? ' – adı haritada kayıtlı değil' : ' – $ad'}$ms';
}

String altyapiOzet(Map? a, String grup, bool bitti) {
  if (a == null || (a['altyapi'] == null && !bitti)) return 'hesaplanıyor...';
  final l = (a['altyapi'] as List? ?? const []).where((w) => w['grup'] == grup).toList();
  if (l.isEmpty) return '—';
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

// ---------------------------------------------------------------- harita
class _HaritaOnizleme extends StatelessWidget {
  final List<List<LatLng>> rings;
  final String no;
  final Map? analiz;
  final Widget child;
  const _HaritaOnizleme({required this.rings, required this.no, required this.analiz, required this.child});

  void _ac(BuildContext context) {
    final komsular = <Polygon>[];
    for (final k in (analiz?['komsular'] as List? ?? const []).whereType<Map>()) {
      final c = k['cizgi'];
      if (c is! List || c.length < 3) continue;
      final pts = [
        for (final p in c)
          if (p is List && p.length >= 2 && p[0] is num && p[1] is num)
            LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble())
      ];
      if (pts.length != c.length) continue;
      komsular.add(Polygon(
        points: pts, color: const Color(0x183DDBED),
        borderColor: const Color(0xFFE0FAFF), borderStrokeWidth: 1.5,
        label: k['adaParsel']?.toString(),
        labelStyle: const TextStyle(color: Colors.white, fontSize: 13,
            fontWeight: FontWeight.bold, backgroundColor: Color(0xAA122232)),
      ));
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(no)),
        body: SafeArea(child: LayoutBuilder(builder: (_, kutu) => _Harita(
          rings: rings, yukseklik: kutu.maxHeight,
          ekler: [if (komsular.isNotEmpty) PolygonLayer(polygons: komsular)],
        ))),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true, label: 'Haritada aç, $no',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _ac(context),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(children: [
          IgnorePointer(child: child),
          const Positioned(right: 9, top: 9, child: DecoratedBox(
            decoration: BoxDecoration(color: Color(0xCC102032), shape: BoxShape.circle),
            child: Padding(padding: EdgeInsets.all(7), child: Icon(Icons.open_in_full_rounded,
                size: 16, color: Colors.white)),
          )),
        ]),
      ),
    ),
  );
}

class _Harita extends StatefulWidget {
  final List<List<LatLng>> rings;
  final double yukseklik;
  final List<Widget> ekler;
  final bool sade;
  final double altPay; // afişte başlık yazısı için alttan bırakılan boşluk
  final String? karoAdresi; // başka bir uydu kaynağı (ör. Esri arşivi) {z}/{y}/{x}
  final String? kaynakYazisi;
  final double? cevreMetre; // doluysa parselin çevresi bu kadar metre genişletilip uzaktan gösterilir
  // kilitliyse sayfa kaydırılırken parmak değince harita kaymaz; fotoğrafa bir dokunuş kaydırmayı açar, bir dokunuş kilitler
  final bool kilitli;
  const _Harita(
      {required this.rings,
      required this.yukseklik,
      this.ekler = const [],
      this.sade = false,
      this.altPay = 0,
      this.karoAdresi,
      this.kaynakYazisi,
      this.cevreMetre,
      this.kilitli = false});
  @override
  State<_Harita> createState() => _HaritaState();
}

class _HaritaState extends State<_Harita> {
  bool _uydu = true;
  bool _acik = false; // kilitli haritada kaydırma açık mı

  EdgeInsets _pay(BoxConstraints k) {
    final g = k.maxWidth.isFinite ? k.maxWidth : 360.0;
    final y = k.maxHeight.isFinite ? k.maxHeight : widget.yukseklik;
    if (!widget.sade) {
      final p = math.min(95.0, math.min(g, y) * 0.25);
      return EdgeInsets.all(p);
    }
    // parsel için alanın en az %40'ı kalsın
    final yan = math.min(40.0, g * 0.1);
    final ust = math.min(50.0, y * 0.12);
    final alt = math.min(40.0 + widget.altPay, y * 0.45);
    return EdgeInsets.fromLTRB(yan, ust, yan, alt);
  }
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
        child: LayoutBuilder(builder: (context, kutu) => Stack(children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.kilitli && !_acik ? () => setState(() => _acik = true) : null,
            child: IgnorePointer(
          ignoring: widget.kilitli && !_acik,
          child: FlutterMap(
            options: MapOptions(
              onTap: widget.kilitli ? (_, __) => setState(() => _acik = false) : null,
              initialCameraFit: CameraFit.bounds(
                bounds: widget.cevreMetre == null
                    ? LatLngBounds.fromPoints(tum)
                    : () {
                        final b = LatLngBounds.fromPoints(tum);
                        final m = widget.cevreMetre!;
                        final dLat = m / 110574.0, dLon = m / (111320.0 * math.cos(b.center.latitude * math.pi / 180));
                        return LatLngBounds(LatLng(b.south - dLat, b.west - dLon), LatLng(b.north + dLat, b.east + dLon));
                      }(),
                padding: widget.cevreMetre == null ? _pay(kutu) : const EdgeInsets.all(2),
                maxZoom: 17.5,
                minZoom: 12,
              ),
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
            ),
            children: [
              TileLayer(
                urlTemplate: widget.karoAdresi ?? (_uydu
                    ? 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}'
                    : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'),
                userAgentPackageName: 'com.tarladegerleme.tarla_degerleme',
                // yedek: ana karo sunucusu yanıt vermezse
                fallbackUrl: widget.karoAdresi != null
                    ? null
                    : (_uydu
                        ? 'https://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}'
                        : 'https://a.tile.openstreetmap.fr/hot/{z}/{x}/{y}.png'),
                // Esri arşivinin eski sürümlerinde 18-19. yakınlıkta fotoğraf yok (gri "veri yok" karesi gelir);
                // arşivde fotoğrafı doğrulanan yakınlık 17: arşiv karoları oradan büyütülerek gösterilir
                // Arşiv sürümü fotoğrafını yalnızca 17. yakınlıkta taşır; daha uzak yakınlıklarda (15-16) o sürümün
                // karesi boş gri gelir (Söke / Gönen'de geçmiş fotoğraflar gri çıkıyordu). Bu yüzden arşiv karoları her
                // yakınlıkta 17'den alınıp küçültülerek gösterilir.
                minNativeZoom: widget.karoAdresi != null ? 17 : 0,
                maxNativeZoom: widget.karoAdresi != null ? 17 : 19,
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
          ),
          ),
          // kilit açıkken küçük bir işaret (kilitliyken hiçbir şey görünmez; paylaşılan görsele girmez)
          if (widget.kilitli && _acik)
            Positioned(
              right: 8,
              bottom: 8,
              child: GestureDetector(
                onTap: () => setState(() => _acik = false),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(color: const Color(0xCC0B1020), borderRadius: BorderRadius.circular(10)),
                  child: const Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.lock_open_rounded, color: kYesil, size: 15),
                    SizedBox(width: 5),
                    Text('Kaydırma açık', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900)),
                  ]),
                ),
              ),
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
            child: Text(widget.kaynakYazisi ?? '',
                style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white70,
                    fontWeight: FontWeight.w700,
                    shadows: [Shadow(blurRadius: 4)])),
          ),
        ])),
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
  final String durum;
  final double? oran;
  final int sn;
  const _IlerlemeKarti({required this.durum, required this.oran, required this.sn});
  @override
  Widget build(BuildContext context) {
    final sure = sn >= 60 ? '${sn ~/ 60} dk ${sn % 60} sn' : '$sn sn';
    return _Kart(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.travel_explore_rounded, color: kYesil, size: 26),
          const SizedBox(width: 10),
          const Expanded(
            child: Text('Analiz yapılıyor',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Colors.white)),
          ),
          Text(sure, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kSoluk)),
        ]),
        const SizedBox(height: 14),
        IlerlemeCubugu(oran: oran),
        const SizedBox(height: 4),
        Text(durum, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white)),
      ]),
    );
  }
}

/// Analizin hangi adımı ne kadar sürdü (yavaşlığın nereden geldiğini görmek için; afişe girmez).
class _SureKarti extends StatelessWidget {
  final Map sureler;
  final String planNeden; // çevre düzeni planı satırı neden gelmedi (yalnızca bu kartta)
  const _SureKarti(this.sureler, {this.planNeden = ''});
  static const _adlar = {
    'harita': 'Harita (yollar, dereler, çevre)',
    'bolge': 'Bölge haritası (köyler, merkezler)',
    'egim': 'Eğim',
    'tkgmKenarCevre': 'Tapu: kenarlar ve çevre parseller',
    'deger': 'Yakındaki projeler',
    'onemliYerler': 'Hizmetler ve tesisler',
    'gecmisUydu': 'Eski uydu görüntüleri',
    'golDeniz': 'Göl, baraj, deniz',
    'merkezAdres': 'İl, ilçe, köy merkezleri',
    'yakinIlceler': 'Yakındaki ilçeler',
    'rota': 'Yol süreleri',
    'koyHatti': 'Tapu: köye doğru ölçüm',
    'nufusTuik': 'Köy nüfusu',
    'ilceNufus': 'İlçe nüfusu',
    'nufus': 'Köy nüfusu (yedek)',
    'cevreDuzeniPlani': 'Çevre düzeni planı',
    'planCevre': 'Çevre düzeni planı (çevresi)',
  };
  static String _yaz(int sn) => sn >= 60 ? '${sn ~/ 60} dk ${sn % 60} sn' : '$sn sn';
  @override
  Widget build(BuildContext context) {
    final toplam = (sureler['toplam'] as num?)?.toInt();
    final satirlar = [
      for (final e in sureler.entries)
        if (_adlar.containsKey(e.key) && e.value is num) (_adlar[e.key]!, (e.value as num).toInt())
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    if (toplam == null || satirlar.isEmpty) return const SizedBox.shrink();
    final enUzun = satirlar.first.$2 == 0 ? 1 : satirlar.first.$2;
    return _Kart(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.zero,
          iconColor: Colors.white,
          collapsedIconColor: kSoluk,
          leading: const _Simge(Icons.timer_rounded, kMavi, boy: 34),
          title: Text('Analiz süresi: ${_yaz(toplam)}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white)),
          subtitle: Text('Tapu sorgusu: ${sureler['tkgmSorgu'] ?? 0}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kSoluk)),
          children: [
            const SizedBox(height: 6),
            if (planNeden.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text('Çevre düzeni planı gelmedi: $planNeden',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kKehribar)),
              ),
            for (final (ad, sn) in satirlar)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(
                        child: Text(ad,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white))),
                    Text(_yaz(sn),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: kSoluk)),
                  ]),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: sn / enUzun,
                      minHeight: 6,
                      backgroundColor: kYuzey2,
                      color: sn / enUzun > 0.6 ? kKehribar : kMavi,
                    ),
                  ),
                ]),
              ),
          ],
        ),
      ),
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
    case 'olasi':
    case 'belirsizAlan':
    case 'yolParseli':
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
  if (nitelik.isNotEmpty) parca.add('tapuda: ${tapuYazisi(nitelik)}');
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
  final kullan=koyde.where((e)=>kayit.alan!=null && e.m2>=kayit.alan!/2 && e.m2<=kayit.alan!*2 && DateTime.now().difference(e.tarih).inDays.abs()<=180).toList();
  if (kullan.length < 3 || birim == null) return null;
  final orta = ortanca(kullan.map((e) => e.birim).toList());
  if (orta <= 0) return null;
  final kapsam = '${kayit.mahalleYazi} içindeki ${kullan.length} emsal';
  final fark = (birim / orta - 1) * 100;
  if (fark < -15) return ('Ortancanın %${sayi(fark.abs())} altında', kYesil, kapsam, orta, fark);
  if (fark > 15) return ('Ortancanın %${sayi(fark)} üzerinde', kKirmizi, kapsam, orta, fark);
  return ('Ortancaya yakın', kMavi, kapsam, orta, fark);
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
          Text(osmYok(analiz) ? 'Harita verisi alınamadı; bu bölümün bilgisi yok.' : 'Taranan alanda yol kaydı görülmedi.',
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
                          ? 'TKGM örneği · yol parseli'
                          : y['kadastro'] == false
                              ? 'Başka parselle örtüşüyor${(y['uzerindeNitelik'] ?? '').toString().isEmpty ? '' : ' (tapuda: ${y['uzerindeNitelik']})'}'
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
          'Harita çizgisi ve boş TKGM sonucu geçiş hakkını göstermez.',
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
              child: Text('${r == '1000' ? '1 km' : '$r metre'}: ${say[r] ?? 0} yapı',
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

const _buyuksehirler = {
  'adana', 'ankara', 'antalya', 'aydın', 'balıkesir', 'bursa', 'denizli', 'diyarbakır',
  'erzurum', 'eskişehir', 'gaziantep', 'hatay', 'istanbul', 'izmir', 'kahramanmaraş',
  'kayseri', 'kocaeli', 'konya', 'malatya', 'manisa', 'mardin', 'mersin', 'muğla', 'ordu',
  'sakarya', 'samsun', 'şanlıurfa', 'tekirdağ', 'trabzon', 'van',
};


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
                ? 'Kıyas için fiyat ve en az üç benzer mahalle ilanı gerekir.'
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
          'İlan kıyası · Son 180 gün, aynı mahalle, yarısı ile iki katı arasında alan. ±%15 yakın kabul edilir. Yol ve imar farklı olabilir. Satış bedeli değildir.',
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
  return yolMakul(m)
      ? '${m['ad']} · ${mesafe(m['yolM'])} (${sure(m['dk'])})'
      : '${m['ad']} · kuş uçuşu ${mesafe(m['kusM'])}';
}

String _kadastroKisa(Map? a) => yolOzeti(a?['erisim'] as Map?);

String _anaYolKisa(Map? a) {
  final y = a?['anaYol'] as Map?;
  if (y == null) return '—';
  return '${mesafe(y['m'])} · ${y['tur']}';
}

String _asfaltKisa(Map? a) {
  if (a == null) return '—';
  final asf = (a['erisim'] as Map?)?['asfalt'] as Map?;
  if (asf == null) return '—';
  return '${mesafe(asf['m'])} · ${asf['tur']}';
}

String _egimKisa(Map? a) {
  final g = a?['egim'] as Map?;
  if (g == null) return '—';
  final y = sayiOku(g['yuzde']);
  if (y == null) return '—';
  if (g['yeterli'] == false) return '—';
  return 'yaklaşık %${y.round()} · ${egimSinifi(y)}';
}

String _dereKisa(Map? a) {
  if (a == null) return '—';
  final l = (a['sular'] as List? ?? const []);
  return l.isEmpty ? '—' : suYazisi(l.first as Map);
}

String _nufusKisa(Map? n) {
  if (n == null) return '—';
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
    if (n.isNotEmpty) return tapuYazisi(n);
  }
  return null;
}

/// WhatsApp'a gidecek özet: yalnızca analizde gerçekten bulunan bilgiler.
String paylasimMetni(Kayit k) {
  final a = k.analiz;
  final b = StringBuffer();
  b.writeln('📍 *${k.mahalleYazi} ${k.ada}/${k.parsel}* – ${k.ilce} / ${k.il}');
  final al = k.alan;
  if (al != null) b.writeln('📐 Alan: ${sayi(al)} m²${_nitelik(k) != null ? ' · ${_nitelik(k)}' : ''}');
  for (final x in (a?['sit'] as List? ?? const [])) {
    final ad = (x['ad'] ?? '').toString();
    b.writeln('⛔ *SİT / KORUMA ALANI İÇİNDE*: ${ad.isEmpty ? x['tur'] : sitAdi(x as Map)}');
  }
  if (a != null) {
    b.writeln('🛣️ Kadastro yolu: ${_kadastroKisa(a)}');
    final im=a['imarRapor'];
    if(im is Map && im['veri'] is Map){
      b.writeln('Belediye · ${im['host']} · ${_gun(im['tarih'])}');
      for(final e in (im['veri'] as Map).entries)b.writeln('${e.key} · ${e.value}');
    }
    if (a['anaYol'] != null) b.writeln('🚗 Ana yol: ${_anaYolKisa(a)}');
    final yollar = a['yollar'] as List?;
    if (yollar != null && yollar.isNotEmpty && yollar.first['m'] != null) {
      b.writeln('Haritadaki en yakın yol: ${mesafe(yollar.first['m'])}');
    }
    if (_asfaltKisa(a) != '—') b.writeln('🛤️ Asfalt: ${_asfaltKisa(a)}');
    b.writeln('🏘️ Köy: ${_merkezKisa(_merkez(a, 'koy'))} · nüfus ${_nufusKisa(a['koyNufus'] as Map?)}');
    if (a['koyYerlesim'] != null) {
      final iz = imarIzinliYerler(a, enFazla: 1);
      if (iz.isNotEmpty) b.writeln('🏠 En yakın yapı veya arsa (tapu): ${mesafe(iz.first.$1)} · ${iz.first.$2} ${iz.first.$3}');
    }
    b.writeln('🏙️ İlçe: ${_merkezKisa(_merkez(a, 'ilce'))} · nüfus ${_nufusKisa(a['ilceNufus'] as Map?)}');
    if (_egimKisa(a) != '—') b.writeln('⛰️ Eğim: ${_egimKisa(a)}');
    final gd = a['golDeniz'] as Map?;
    final dz = sayiOku(gd?['denizKm']);
    if (dz != null) b.writeln('🌊 Deniz: ${denizYazisi(gd!)}');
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
// ---------------------------------------------------------------- afiş (WhatsApp): uygulamadaki her bilgi
const _afisCizgi = Color(0xFF222B4A);

Widget _afisBaslik(String ad, {Widget? sag}) => Padding(
      padding: const EdgeInsets.only(top: 9, bottom: 4),
      child: Row(children: [
        Expanded(
          child: Text(trBuyuk(ad),
              style: const TextStyle(color: kKehribar, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1.4)),
        ),
        if (sag != null) sag,
      ]),
    );

Widget _altinSimge(IconData i, {double boy = 36}) => Container(
      width: boy,
      height: boy,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const RadialGradient(
            center: Alignment(-0.4, -0.5), colors: [Color(0xFF3A3320), Color(0xFF1B1A16)]),
        border: Border.all(color: kKehribar.withValues(alpha: 0.6), width: 1.5),
        boxShadow: [BoxShadow(color: kKehribar.withValues(alpha: 0.25), blurRadius: 12)],
      ),
      child: Icon(i, color: kKehribar, size: boy * 0.55),
    );

Widget _mevkiSatiri(String mevki, {List<Shadow>? golge}) => Text.rich(
      TextSpan(children: [
        const TextSpan(text: '📍 Mevki: '),
        TextSpan(text: mevki),
      ]),
      style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800, shadows: golge),
    );

/// iOS uygulama simgesi tarzı rozet (degrade zemin, üstte parlama, beyaz simge).
Widget _iosSimge(IconData i, Color a, Color b, {double boy = 36}) => Container(
      width: boy,
      height: boy,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(boy * 0.27),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [a, b]),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 3))],
      ),
      child: Stack(children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: boy / 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.vertical(top: Radius.circular(boy * 0.27)),
              gradient: const LinearGradient(
                  begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x55FFFFFF), Color(0x00FFFFFF)]),
            ),
          ),
        ),
        Center(child: Icon(i, color: Colors.white, size: boy * 0.56)),
      ]),
    );

const _ozetSimge = {
  'alan': (Icons.crop_free_rounded, Color(0xFF34C759), Color(0xFF1E8E3E)),
  'egim': (Icons.trending_up_rounded, Color(0xFFFF9F0A), Color(0xFFD9700B)),
  'yol': (Icons.add_road_rounded, Color(0xFF30B0C7), Color(0xFF1C7F92)),
  'rakim': (Icons.landscape_rounded, Color(0xFF5E5CE6), Color(0xFF3634A3)),
};

/// Üstteki özet: alan, eğim, yola cephe, rakım tek sırada (bilgisi olmayan hücre hiç çıkmaz).
Widget _afisOzet(List<(String, String, String, String?, Color)> h) {
  return Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF161E3A), Color(0xFF0E1428)]),
      border: Border(bottom: BorderSide(color: _afisCizgi)),
    ),
    child: IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < h.length; i++) ...[
          if (i > 0) Container(width: 1, color: _afisCizgi),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(2, 8, 2, 7),
              child: Column(children: [
                () {
                  final s = _ozetSimge[h[i].$1] ?? (Icons.info_rounded, kMor, kMor);
                  return _iosSimge(s.$1, s.$2, s.$3);
                }(),
                const SizedBox(height: 4),
                Text(trBuyuk(h[i].$2),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: kSoluk, fontSize: 8, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                Text(h[i].$3,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: h[i].$5, fontSize: 15.5, fontWeight: FontWeight.w900, height: 1.15)),
                if (h[i].$4 != null && h[i].$4!.isNotEmpty)
                  Text(h[i].$4!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: kSoluk, fontSize: 8.5, fontWeight: FontWeight.w600, height: 1.15)),
              ]),
            ),
          ),
        ],
      ]),
    ),
  );
}

/// Çevredeki parsellerin tapu nitelikleri: renkli çubuk + "N parsel sorgulandı" (Tapu Kadastro).
Widget? _afisCevre(Map a) {
  final gorulen = <String>{};
  final say = <String, int>{};
  for (final x in [...(a['komsular'] as List? ?? const []), ...(a['yapiParselleri'] as List? ?? const [])]) {
    if (x is! Map) continue;
    final n = trKucuk(tapuYazisi(x['nitelik']));
    final ap = '${x['adaParsel'] ?? ''}';
    if (n.isEmpty || ap.isEmpty || !gorulen.add(ap)) continue;
    say[n] = (say[n] ?? 0) + 1;
  }
  if (say.isEmpty) return null;
  final s = say.entries.toList()..sort((p, q) => q.value.compareTo(p.value));
  final toplam = say.values.fold<int>(0, (p, q) => p + q);
  const sabit = {
    'tarla': Color(0xFFC9A55A),
    'bağ': Color(0xFF8E5BD8),
    'bahçe': Color(0xFF5BC97A),
    'mera': Color(0xFF5BE3A0),
    'arsa': Color(0xFFFFC857),
    'orman': Color(0xFF2E8B57),
    'zeytinlik': Color(0xFF9DB35A),
  };
  const yedek = [Color(0xFF4FB3FF), Color(0xFFFF8A8A), Color(0xFF7F8AB5), Color(0xFFE07BD8), Color(0xFF3DD6F5)];
  var yi = 0;
  final renk = {for (final e in s) e.key: sabit[e.key] ?? yedek[(yi++) % yedek.length]};
  return Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.symmetric(vertical: 6),
    decoration: const BoxDecoration(border: Border(top: BorderSide(color: _afisCizgi), bottom: BorderSide(color: _afisCizgi))),
    child: Row(children: [
      _altinSimge(Icons.map_outlined, boy: 34),
      const SizedBox(width: 9),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(
              child: Text('ÇEVREDEKİ PARSELLER · TAPU',
                  style: TextStyle(color: kSoluk, fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: 0.9)),
            ),
            Text('$toplam parsel sorgulandı',
                style: const TextStyle(color: Color(0xFFC9D0EA), fontSize: 9.5, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: SizedBox(
              height: 8,
              child: Row(children: [
                for (final e in s) Expanded(flex: e.value, child: ColoredBox(color: renk[e.key]!)),
              ]),
            ),
          ),
          const SizedBox(height: 4),
          Wrap(spacing: 10, runSpacing: 2, children: [
            for (final e in s)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: renk[e.key], borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 4),
                Text('${e.value} ${e.key}',
                    style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
              ]),
          ]),
        ]),
      ),
    ]),
  );
}

/// Kıvrımlı yol parçası (yakındaki yapı ve arsalar, yakından uzağa).
class _YolParcasi extends CustomPainter {
  final int no; // 0 = parsel başlangıcı
  final bool sonuncu;
  _YolParcasi(this.no, this.sonuncu);
  @override
  void paint(Canvas c, Size s) {
    final x = s.width / 2;
    final yol = ui.Path();
    if (no == 0) {
      yol.moveTo(x, s.height * 0.55);
      yol.lineTo(x, s.height);
    } else {
      final sag = no.isOdd ? 1.0 : -1.0;
      yol.moveTo(x, 0);
      yol.cubicTo(x + 15 * sag, s.height * 0.22, x - 15 * sag, s.height * 0.38, x, s.height * 0.5);
      if (!sonuncu) yol.lineTo(x, s.height);
    }
    c.drawPath(
        yol,
        Paint()
          ..color = const Color(0xFF2C313D)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 14);
    final cizgi = Paint()
      ..color = const Color(0xFFF5F1E4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in yol.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 8) {
        c.drawPath(m.extractPath(d, math.min(d + 4, m.length)), cizgi);
      }
    }
    if (no == 0) {
      final r = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x, s.height * 0.45), width: 24, height: 16), const Radius.circular(5));
      c.drawRRect(r, Paint()..color = kKehribar);
      final t = TextPainter(
          text: const TextSpan(
              text: 'P', style: TextStyle(color: Color(0xFF1A1200), fontSize: 10, fontWeight: FontWeight.w900)),
          textDirection: TextDirection.ltr)
        ..layout();
      t.paint(c, Offset(x - t.width / 2, s.height * 0.45 - t.height / 2));
    } else {
      final o = Offset(x, s.height * 0.5);
      c.drawCircle(o, 11.5, Paint()..color = const Color(0xFF0A0E1C));
      c.drawCircle(o, 9.5, Paint()..color = kYesil);
      final t = TextPainter(
          text: TextSpan(
              text: '$no', style: const TextStyle(color: Color(0xFF0A1F17), fontSize: 11, fontWeight: FontWeight.w900)),
          textDirection: TextDirection.ltr)
        ..layout();
      t.paint(c, o - Offset(t.width / 2, t.height / 2));
    }
  }

  @override
  bool shouldRepaint(_YolParcasi o) => false;
}

Widget _afisImarYolu(List<(double, String, String)> l) {
  final satirlar = <Widget>[
    SizedBox(
      height: 22,
      child: Row(children: [
        SizedBox(width: 46, height: 22, child: CustomPaint(painter: _YolParcasi(0, false))),
        const SizedBox(width: 8),
        const Text('parsel', style: TextStyle(color: kSoluk, fontSize: 10, fontWeight: FontWeight.w700)),
      ]),
    ),
  ];
  for (var i = 0; i < l.length; i++) {
    final x = l[i];
    var nit = x.$2;
    var koyici = false;
    if (nit.endsWith('Köyiçi')) {
      koyici = true;
      nit = nit.replaceAll(RegExp(r'\s*·?\s*Köyiçi$'), '');
    }
    satirlar.add(IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 46, child: CustomPaint(painter: _YolParcasi(i + 1, i == l.length - 1))),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: SizedBox(
            width: 54,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(mesafe(x.$1),
                  style: const TextStyle(color: kYesil, fontSize: 15, fontWeight: FontWeight.w900)),
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text.rich(TextSpan(children: [
                TextSpan(text: nit.isEmpty ? 'Köyiçi' : nit),
                if (koyici && nit.isNotEmpty)
                  const TextSpan(text: ' · Köyiçi', style: TextStyle(color: kYesil, fontSize: 10.5)),
              ]), style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800, height: 1.2)),
              if (x.$3.isNotEmpty)
                Text(x.$3, style: const TextStyle(color: kSoluk, fontSize: 10, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ]),
    ));
  }
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: satirlar);
}

/// Nüfus: çizgi grafik; altında yıl (üstte, soluk) ve nüfus (altta, kalın beyaz) ayrı renklerde.
class _NufusCizgisi extends CustomPainter {
  final List<(int, int, int?)> seri;
  _NufusCizgisi(this.seri);
  @override
  void paint(Canvas c, Size s) {
    final enAz = seri.map((e) => e.$2).reduce(math.min).toDouble();
    final enCok = seri.map((e) => e.$2).reduce(math.max).toDouble();
    final aralik = (enCok - enAz) == 0 ? 1.0 : enCok - enAz;
    final adim = s.width / seri.length;
    final noktalar = [
      for (var i = 0; i < seri.length; i++)
        Offset(adim * (i + 0.5), 5 + (s.height - 10) * (1 - (seri[i].$2 - enAz) / aralik))
    ];
    final alan = ui.Path()..moveTo(noktalar.first.dx, s.height);
    for (final p in noktalar) {
      alan.lineTo(p.dx, p.dy);
    }
    alan
      ..lineTo(noktalar.last.dx, s.height)
      ..close();
    c.drawPath(
        alan,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, s.height),
              [kKehribar.withValues(alpha: 0.45), kKehribar.withValues(alpha: 0)]));
    final cizgi = ui.Path()..moveTo(noktalar.first.dx, noktalar.first.dy);
    for (final p in noktalar.skip(1)) {
      cizgi.lineTo(p.dx, p.dy);
    }
    c.drawPath(
        cizgi,
        Paint()
          ..color = kKehribar
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round);
    for (final p in noktalar) {
      c.drawCircle(p, 3.5, Paint()..color = kKehribar);
    }
  }

  @override
  bool shouldRepaint(_NufusCizgisi o) => false;
}

Widget _afisNufus(List<(int, int, int?)> seri, {String? sira, OzetKart? gidis}) {
  final ilk = seri.first, son = seri.last;
  final fark = son.$2 - ilk.$2;
  final yuzde = ilk.$2 == 0 ? null : fark * 100 / ilk.$2;
  final yilSay = son.$1 - ilk.$1 + 1;
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    _afisBaslik('Köy nüfusu',
        sag: yuzde == null
            ? null
            : Text('$yilSay yılda ${fark == 0 ? '%0' : '${fark > 0 ? '+' : '−'}%${sayi(yuzde.abs(), ondalik: 0)}'}',
                style: TextStyle(color: _degisimRengi(fark), fontSize: 10, fontWeight: FontWeight.w900))),
    // tek nüfus bölümü (Köy Özeti'ndeki ayrı nüfus kartı buraya katıldı): son 10 yılın sabit eşikli gidişi
    if (gidis != null)
      Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text.rich(
            TextSpan(children: [
              TextSpan(text: '${gidis.baslik}  ', style: TextStyle(color: gidis.renk, fontSize: 13.5, fontWeight: FontWeight.w900)),
              TextSpan(
                  text: gidis.aciklama ?? '',
                  style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
            ]),
            style: const TextStyle(height: 1.3)),
      ),
    SizedBox(height: 30, child: CustomPaint(painter: _NufusCizgisi(seri))),
    const SizedBox(height: 3),
    Row(children: [
      for (final s in seri)
        Expanded(
          child: Column(children: [
            Text('${s.$1}',
                style: const TextStyle(color: Color(0xFF7F8AB5), fontSize: 9.5, fontWeight: FontWeight.w700)),
            Text(sayi(s.$2),
                style: TextStyle(
                    color: s == son ? kKehribar : Colors.white, fontSize: 14, fontWeight: FontWeight.w900, height: 1.15)),
            Text(_degisimYazi(s.$3, isaretli: false),
                style: TextStyle(color: _degisimRengi(s.$3), fontSize: 9, fontWeight: FontWeight.w800)),
          ]),
        ),
    ]),
    if (sira != null)
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(sira, style: const TextStyle(color: kKehribar, fontSize: 10.5, fontWeight: FontWeight.w800)),
      ),
  ]);
}

/// Köy bölümü (eskiden ayrı "Köy Özeti" sayfası): parsel sorgusuyla aynı anda sorulan köy bilgileri.
/// Uygulamada ve afişte aynı kartlar. Tekrar etmesin diye: nüfus kartı nüfus bölümüne katıldı; "köyün arazisi"
/// kaldırıldı (Bölge'de var); Bölge'de ürün satırı varsa "çevredeki bahçeler" kartı yazılmaz.
List<Widget> _afisKoy(Kayit k, Map a, {bool uygulama = false}) {
  final ozet = KoyOzeti.mevcut(k.il, k.ilce, k.mahalleYazi);
  final bolgeUrun = a['bolgeOzeti'] is Map && Bolge.cumleler(a['bolgeOzeti'] as Map).any((c) => c.$3 == 'urun');
  final kartlar = [
    for (final x in ozet?.kartlar ?? const <OzetKart>[])
      if (!x.etiket.startsWith('NÜFUS') &&
          !x.etiket.startsWith('KÖYÜN ARAZİSİ') &&
          !x.etiket.startsWith('KÖYDE NE VAR') &&
          !(bolgeUrun && x.etiket.startsWith('ÇEVREDEKİ BAHÇELER')))
        x
  ];
  final foto = KoyOzeti.kapaklar['${k.il}|${k.ilce}|${k.mahalleYazi}'];
  if (kartlar.isEmpty && foto == null) return const [];
  final ad = k.mahalleYazi.replaceAll(RegExp(r'\s+(Köyü|Mahallesi)$'), '');
  void ac(String? url) {
    if (url == null || url.isEmpty) return;
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  return [
    _afisBaslik('Köy · $ad'),
    if (foto != null)
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 170,
            child: Stack(fit: StackFit.expand, children: [
              Image.network(foto,
                  fit: BoxFit.cover,
                  headers: const {'User-Agent': 'TarlaAnaliz/1.0 (kisisel uygulama)'},
                  errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF1D3A55))),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.45, 1],
                      colors: [Color(0x00000000), Color(0xE605070F)]),
                ),
              ),
              Positioned(
                left: 12,
                bottom: 8,
                right: 12,
                child: Text('$ad · ${k.ilce} / ${k.il}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        shadows: [Shadow(color: Colors.black, blurRadius: 8)])),
              ),
            ]),
          ),
        ),
      ),
    for (final x in kartlar) Padding(padding: const EdgeInsets.only(top: 8), child: OzetKartGorunum(x, ac: uygulama ? ac : null)),
  ];
}

/// İlçe içindeki nüfus sırası; yalnızca ilk 5'teyse yazılır (TÜİK, ilçe sayfasındaki tablo).
String? nufusSirasiYazi(Map a) {
  final s = a['koySirasi'];
  if (s is! Map) return null;
  final sira = s['sira'], toplam = s['toplam'];
  if (sira is! int || toplam is! int || sira > 5) return null;
  final ilce = tapuYazisi(s['ilce']);
  return '${s['ad']}, $ilce ilçesinin $toplam ${s['tur'] == 'köy' ? 'köyü' : 'mahallesi'} arasında en kalabalık $sira.';
}

/// Dipnotlar: çevredeki parsellerin tapu nitelikleri ve rakım (ek sorgu yok, eldeki veriden).
List<String> dipnotlar(Map a) {
  final l = <String>[];
  final gorulen = <String>{};
  final say = <String, int>{};
  for (final x in [...(a['komsular'] as List? ?? const []), ...(a['yapiParselleri'] as List? ?? const [])]) {
    if (x is! Map) continue;
    final n = trKucuk(tapuYazisi(x['nitelik']));
    final ap = '${x['adaParsel'] ?? ''}';
    if (n.isEmpty || ap.isEmpty || !gorulen.add(ap)) continue;
    say[n] = (say[n] ?? 0) + 1;
  }
  if (say.isNotEmpty) {
    final s = say.entries.toList()..sort((p, q) => q.value.compareTo(p.value));
    final toplam = say.values.fold<int>(0, (p, q) => p + q);
    l.add('Çevrede tapusu sorgulanan $toplam parsel: ${s.map((e) => '${e.value} ${e.key}').join(', ')} (Tapu Kadastro)');
  }
  final g = a['egim'];
  final r = g is Map ? g['rakim'] : null;
  if (r is num) {
    l.add('Rakım ≈ ${sayi(r.round())} metre (${g['kaynak'] ?? 'yükseklik verisi'})');
  }
  return l;
}

/// Konum ve uzaklıklar: zaman çizelgesi; yerleşimler bir renk, su (deniz, göl, baraj) bir renk.
/// Sıralı satır: sıra numarası, simge, ad ve altında ek bilgi; sağda uzaklık ve altında süre.
Widget _siraliSatir(int no, IconData ikon, Color renk, String ad, String? alt, String uzak, String? sure,
        {Widget? son, bool tesis = false}) =>
    Container(
      margin: const EdgeInsets.only(bottom: 5),
      padding: const EdgeInsets.fromLTRB(8, 7, 10, 7),
      decoration: BoxDecoration(
        color: tesis ? const Color(0xFF26131B) : const Color(0xFF131833),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: tesis ? const Color(0x44FF5C6C) : const Color(0xFF20264A)),
      ),
      child: Row(children: [
        if (no > 0) ...[
          SizedBox(
            width: 16,
            child: Text('$no',
                textAlign: TextAlign.center,
                style: const TextStyle(color: kSoluk, fontSize: 11, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(width: 6),
        ],
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [renk.withValues(alpha: 0.95), renk.withValues(alpha: 0.6)]),
          ),
          child: Icon(ikon, color: Colors.white, size: 17),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ad, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900, height: 1.2)),
            if (alt != null && alt.isNotEmpty)
              Text(alt, style: const TextStyle(color: kSoluk, fontSize: 10.5, fontWeight: FontWeight.w700, height: 1.2)),
          ]),
        ),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(uzak, style: TextStyle(color: renk, fontSize: 14.5, fontWeight: FontWeight.w900, height: 1.15)),
          if (sure != null && sure.isNotEmpty)
            Text(sure, style: const TextStyle(color: Color(0xFFC9D0EA), fontSize: 10.5, fontWeight: FontWeight.w800)),
        ]),
        if (son != null) son,
      ]),
    );

/// Parselden bir yere Google Haritalar yol tarifi (yalnızca bağlantı açar; uygulamaya ek yük yok)
Future<void> yolTarifiAc((double, double) parsel, (double, double) hedef) async {
  final u = Uri.parse('https://www.google.com/maps/dir/?api=1'
      '&origin=${parsel.$1.toStringAsFixed(6)},${parsel.$2.toStringAsFixed(6)}'
      '&destination=${hedef.$1.toStringAsFixed(6)},${hedef.$2.toStringAsFixed(6)}&travelmode=driving');
  await launchUrl(u, mode: LaunchMode.externalApplication);
}

Widget _dokunYol(Widget w, Bilgi b, (double, double)? parsel) => parsel == null || b.hedef == null
    ? w
    : GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => yolTarifiAc(parsel, b.hedef!), child: w);

Widget _afisKonum(List<Bilgi> l, {void Function(Map)? onSil, (double, double)? parsel}) {
  Color renk(Bilgi b) {
    if (b.renk == kSoluk) return kSoluk;
    return b.renk; // her türün kendi rengi (konumSimge)
  }

  final mesafeRe = RegExp(r'^([\d.,]+ (?:metre|km|m))(?![a-zçğıöşü])\s*(.*)$');
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    _afisBaslik('Konum ve uzaklıklar · yakından uzağa'),
    SizedBox(
      height: 22,
      child: Row(children: [
        SizedBox(width: 34, height: 22, child: CustomPaint(painter: _YolParcasi(0, false))),
        const SizedBox(width: 8),
        const Text('parsel', style: TextStyle(color: kSoluk, fontSize: 10, fontWeight: FontWeight.w700)),
      ]),
    ),
    for (var i = 0; i < l.length; i++)
      () {
        final b = l[i];
        final r = renk(b);
        final m = mesafeRe.firstMatch(b.deger);
        // değer sayıyla başlamıyorsa ("3 km'den yakın · kuş uçuşu") ilk parça sağa, gerisi başlığın altına:
        // uzun değer başlığı sıkıştırıp harf harf bölmesin ("Den / iz" oluyordu)
        final parca = b.deger.split(' · ');
        final uz = m?.group(1) ?? parca.first;
        var ayr = (m?.group(2) ?? parca.skip(1).join(' · ')).trim();
        String? sure;
        final arac = RegExp(r'^\(araçla ([^)]*)\)').firstMatch(ayr);
        if (arac != null) {
          sure = '${arac.group(1)} araçla';
          ayr = ayr.substring(arac.end).trim();
        }
        if (ayr.startsWith('·')) ayr = ayr.substring(1).trim();
        // soldaki yol şeridi (yakındaki yapı ve arsalardeki gibi): parselden yakından uzağa
        return IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 34, child: CustomPaint(painter: _YolParcasi(i + 1, i == l.length - 1))),
          const SizedBox(width: 4),
          Expanded(
              child: _dokunYol(_siraliSatir(0, b.ikon, r, b.baslik, ayr, uz, sure,
            son: b.ozelYer != null && onSil != null
                ? GestureDetector(
                    onTap: () => onSil(b.ozelYer!),
                    child: const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(Icons.close_rounded, color: kSoluk, size: 18),
                    ),
                  )
                : null), b, parsel)),
        ]));
      }(),
  ]);
}

/// Diğer bilgiler (uyarılar, yollar, altyapı, çevre, projeler): simgeli sade satır.
Widget _afisSatir(Bilgi b) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(shape: BoxShape.circle, color: b.renk.withValues(alpha: 0.16),
              border: Border.all(color: b.renk.withValues(alpha: 0.6))),
          child: Icon(b.ikon, color: b.renk, size: 13),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(
              TextSpan(children: [
                TextSpan(text: b.baslik),
                TextSpan(
                    text: '  ${b.deger}',
                    style: TextStyle(
                        color: b.degerRenk == Colors.white ? const Color(0xFFC9D0EA) : b.degerRenk,
                        fontWeight: FontWeight.w700)),
              ]),
              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800, height: 1.25),
            ),
            if (b.not != null)
              Text(b.not!, style: const TextStyle(color: kSoluk, fontSize: 9.5, fontWeight: FontWeight.w600, height: 1.25)),
          ]),
        ),
      ]),
    );

/// Afiş ve uygulama aynı düzeni kullanır: üstte özet şeridi, altında bölümler.
/// [onSorgula] / [onSil] yalnızca uygulamada verilir (uzaklık sorgulama düğmesi, eklenen yeri silme).
(Widget?, List<Widget>, String?) afisBolumleri(Kayit k, Map<String, dynamic> p, Map a,
    {VoidCallback? onSorgula, void Function(Map)? onSil, bool uygulama = false}) {
    // uygulamadaki listenin aynısı: her satır afişte bir yere yerleşir, hiçbiri atlanmaz
  final tum = bilgiListesi(k, p, a);
  // satıra dokununca yol tarifi yalnızca uygulamada (paylaşılan afiş görseli değişmez)
  (double, double)? yolParsel;
  if (uygulama) {
    final nk = halkalar(k.veri['geometry']).expand((r) => r).toList();
    if (nk.isNotEmpty) {
      yolParsel = (nk.map((e) => e.latitude).reduce((x, y) => x + y) / nk.length,
          nk.map((e) => e.longitude).reduce((x, y) => x + y) / nk.length);
    }
  }
    final ozet = <(String, String, String, String?, Color)>[];
    String? mevki;
    final uyarilar = <Bilgi>[], konum = <Bilgi>[];
    final digerBolumler = <(String, List<Bilgi>)>[];
    var imarVar = false, nufusVar = false;
    void digere(Bilgi b) {
      if (digerBolumler.isEmpty || digerBolumler.last.$1 != b.bolum) digerBolumler.add((b.bolum, []));
      digerBolumler.last.$2.add(b);
    }

    for (final b in tum) {
      final v = b.deger;
      if (b.bolum == '') {
        uyarilar.add(b);
      } else if (b.bolum == 'Parsel' && b.baslik == 'Alan') {
        final i = v.indexOf(' · ');
        ozet.add(('alan', 'Alan', i < 0 ? v : v.substring(0, i), i < 0 ? null : v.substring(i + 3), Colors.white));
      } else if (b.bolum == 'Parsel' && b.baslik == 'Eğim') {
        final t = v.contains('(tahmini)');
        ozet.add(('egim', 'Eğim', v.replaceAll(' (tahmini)', ''), t ? 'tahmini' : null, b.degerRenk));
      } else if (b.bolum == 'Parsel' && b.baslik == 'Mevki') {
        mevki = v;
      } else if (b.bolum == 'Parsel' && b.baslik == 'Köy içi') {
        mevki = v.replaceFirst('tapuda mevki: ', '');
        if (b.not != null) uyarilar.add(Bilgi('', b.ikon, kYesil, 'Köy içi', '', not: b.not));
      } else if (b.bolum == 'Ulaşım' && b.baslik == 'Kadastro yolu') {
        final i = v.indexOf(' · ');
        ozet.add(('yol', 'Kadastro yolu', i < 0 ? v : v.substring(0, i), i < 0 ? null : v.substring(i + 3), b.renk));
      } else if (b.bolum.startsWith('Yakındaki yapı ve arsalar')) {
        imarVar = true;
      } else if (b.bolum == _nufusBolumu) {
        nufusVar = true;
      } else if (b.bolum == 'Konum ve uzaklıklar') {
        konum.add(b);
      } else {
        digere(b);
      }
    }
    final eg = a['egim'];
    if (eg is Map && eg['rakim'] is num) {
      ozet.add(('rakim', 'Rakım', '${sayi((eg['rakim'] as num).round())} metre', 'deniz seviyesinden', Colors.white));
    }
    final izinli = imarIzinliYerler(a);
    final nSeri = nufusSerisi(a['koyNufus'] as Map?);

    final icerik = <Widget>[
      if (uyarilar.isNotEmpty) ...[const SizedBox(height: 6), for (final b in uyarilar) _afisSatir(b)],
      if (imarVar) ...[
        _afisBaslik('Yakındaki yapı ve arsalar · parsele uzaklık',
            sag: const Text('tapu niteliği', style: TextStyle(color: kSoluk, fontSize: 9.5, fontWeight: FontWeight.w700))),
        if (izinli.isNotEmpty)
          _afisImarYolu(izinli)
        else
          for (final b in tum.where((b) => b.bolum.startsWith('Yakındaki yapı ve arsalar'))) _afisSatir(b),
      ],
      for (final bl in digerBolumler.where((x) => x.$1 == 'Ulaşım')) ...[
        _afisBaslik(bl.$1),
        for (final b in bl.$2) _afisSatir(b),
      ],
      if (nufusVar && nSeri.length >= 2)
        _afisNufus(nSeri, sira: nufusSirasiYazi(a), gidis: KoyOzeti.nufusGidisi(a['koyNufus'] as Map?)),
      if (konum.isNotEmpty) _afisKonum(konum, onSil: onSil, parsel: yolParsel),
      if (onSorgula != null && a['bitti'] == true) ...[
        if (konum.isEmpty) _afisBaslik('Konum ve uzaklıklar'),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: _KucukDugme(
              yazi: 'Uzaklık sorgula (il, ilçe ya da yer)',
              ikon: Icons.add_location_alt_rounded,
              renk: kYesil,
              onTap: onSorgula),
        ),
      ],
      if (_afisCevreListesi(a) case final w?) w,
      for (final bl in digerBolumler.where((x) => x.$1 != 'Ulaşım')) ...[
        _afisBaslik(bl.$1),
        if (bl.$1.startsWith('Yakındaki hizmetler') || bl.$1.startsWith('Yakındaki tesisler'))
          _afisHizmetIzgarasi(bl.$2, tesis: bl.$1.startsWith('Yakındaki tesisler'), parsel: yolParsel)
        else
          for (final b in bl.$2) _afisSatir(b),
      ],
      ..._afisKoy(k, a, uygulama: uygulama),
      if (_afisGecmisUydu(k, a) case final w?) w,
      const SizedBox(height: 4),
    ];

  return (ozet.isEmpty ? null : _afisOzet(ozet), icerik, mevki);
}

const double _ilanG = 360, _ilanFoto = 330; // genişlik sabit; boy içeriğe göre uzar (hiçbir bilgi kırpılmaz, küçültülmez)

class _IlanAfis extends StatelessWidget {
  final Kayit kayit;
  final Widget harita;
  const _IlanAfis({required this.kayit, required this.harita});
  @override
  Widget build(BuildContext context) {
    final k = kayit;
    final a = k.analiz ?? const <String, dynamic>{};
    final p = Map<String, dynamic>.from(k.veri['properties'] ?? {});
    final nit = trBuyuk(_nitelik(k) ?? 'Tarla');
    final baslik = nit; // alan özet şeridinde yazıyor (iki kez yazılmaz)

    final (ozet, icerik, mevki) = afisBolumleri(k, p, a);

    const altYazi = 30.0;
    const golge = [Shadow(color: Colors.black, blurRadius: 10), Shadow(color: Colors.black54, blurRadius: 3)];

    return SizedBox(
      width: _ilanG,
      child: ColoredBox(
        color: const Color(0xFF0A0E1C),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: _ilanFoto,
            child: Stack(fit: StackFit.expand, children: [
                harita,
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x66000000), Color(0x00000000), Color(0x00000000), Color(0xF00A0E1C)],
                      stops: [0, 0.25, 0.5, 1],
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: kKehribar, borderRadius: BorderRadius.circular(10)),
                    child: Text(adaParselYazi(k.ada, k.parsel),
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
                    Text('${k.mahalleYazi} · ${k.ilce} / ${k.il}',
                        style: const TextStyle(
                            color: kKehribar, fontSize: 15, fontWeight: FontWeight.w900, shadows: golge)),
                    if (mevki != null) ...[const SizedBox(height: 3), _mevkiSatiri(mevki, golge: golge)],
                  ]),
                ),
            ]),
          ),
          // özet ve bütün bilgiler: kendi boyunda, küçültülmez; bilgi çoksa afiş aşağı doğru uzar
          if (ozet != null) ozet,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: icerik),
          ),
          const SizedBox(
            height: altYazi,
            child: Center(
              child: Text('',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: kSoluk, fontSize: 8.5, fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Göl adı türü zaten söylüyorsa (Bafa Gölü, Derince Barajı) türü ayrıca yazma.
bool golAdiTuruIceriyor(Map g) {
  if (g['adsiz'] == true) return false;
  final ad = trKucuk('${g['ad'] ?? ''}');
  return ad.contains('göl') || ad.contains('baraj') || ad.contains('lagün') || ad.contains('dere') ||
      ad.contains('çay') || ad.contains('nehir') || ad.contains('ırmak');
}

/// Paylaşılacak afiş(ler).
List<Widget> ilanSayfalari(Kayit k, Widget harita) => [_IlanAfis(kayit: k, harita: harita)];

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
          child: _Harita(rings: widget.rings, yukseklik: 290, ekler: const [], sade: true, altPay: 95),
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
                    'Afiş bütün bilgilerle tek resim olarak gönderilir; bilgi çoksa resim aşağı doğru uzar, hiçbir bilgi kırpılmaz.',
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
  final FocusNode? odak;
  const _SayiAlani({required this.ctrl, required this.etiket, this.odak});
  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: ctrl,
      focusNode: odak,
      textInputAction: TextInputAction.next,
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


/// Yol numarası sade yazılır: Karayolları kesim eki atılır ("D200-03" → "D200").
String yolAdi(String ad) => ad.replaceAllMapped(RegExp(r'\b([DOE])[\s.-]?(\d{1,4})-\d{1,3}\b'), (m) => '${m[1]}${m[2]}');

/// Sit / koruma alanı satırı: adı türünü zaten söylüyorsa ("… Sulak Alanı Koruma Alanı") tür tekrar yazılmaz.
String sitAdi(Map x) {
  final ad = '${x['ad'] ?? ''}'.trim(), tur = '${x['tur'] ?? ''}';
  if (ad.isEmpty) return tur;
  final adK = trKucuk(ad);
  final turK = trKucuk(tur).replaceAll(RegExp(r'ı$|i$'), '');
  if (adK.contains(turK) || (tur == 'Sulak alan koruma alanı' && adK.contains('sulak alan'))) return ad;
  return '$ad · $tur';
}

/// Deniz uzaklığı. Harita sunucusu yanıt vermediyse uygulamadaki kaba kıyı çizgisi kullanılır;
/// onun yanılma payı 1-2 km olabildiği için yakın mesafede sayı verilmez.
String denizYazisi(Map gd) {
  final km = sayiOku(gd['denizKm']) ?? 0;
  if (gd['denizYaklasik'] != true) return '${_kmYaz(km)} kuş uçuşu';
  if (km < 3) return "3 km'den yakın · kuş uçuşu";
  return '${km.round()} km kuş uçuşu · yaklaşık';
}


/// Aynı parselin Esri uydu arşivindeki eski fotoğrafı ile bugünkü fotoğrafı yan yana.
/// Uygulama yorum yapmaz; yalnızca iki fotoğrafı ve arşive eklendikleri tarihi gösterir.
Widget? _afisGecmisUydu(Kayit k, Map a) {
  final g = a['gecmisUydu'];
  if (g is! Map || g['eski'] == null || g['yeni'] == null) return null;
  final rings = halkalar(k.veri['geometry']);
  if (rings.expand((r) => r).length < 3) return null;
  String yil(dynamic t) => '$t'.length >= 4 ? '$t'.substring(0, 4) : '$t';
  String karo(dynamic s) =>
      'https://wayback.maptiles.arcgis.com/arcgis/rest/services/World_Imagery/WMTS/1.0.0/default028mm/MapServer/tile/$s/{z}/{y}/{x}';
  Widget foto(dynamic surum, dynamic tarih, String etiket) => Stack(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: _Harita(
                rings: rings,
                yukseklik: 230,
                sade: true,
                karoAdresi: karo(surum),
                kaynakYazisi: '',
                cevreMetre: 200,
                kilitli: true),
          ),
          Positioned(
            left: 8,
            top: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xCC0B1020), borderRadius: BorderRadius.circular(10)),
              child: Text('$etiket ${yil(tarih)}',
                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900)),
            ),
          ),
        ]);
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    _afisBaslik('Esri Wayback · arşiv yılları (çekim tarihi değişebilir)',
),
    foto(g['eski'], g['eskiTarih'], 'Önce'),
    const SizedBox(height: 8),
    if(g['orta']!=null)...[foto(g['orta'],g['ortaTarih'],'Ara dönem'),const SizedBox(height:8)],
    foto(g['yeni'], g['yeniTarih'], 'Son arşiv'),
    const SizedBox(height: 4),
  ]);
}

// ============================================================== konum haritası (yön gerçek, uzaklık sıkıştırılmış)
class KonumNoktasi {
  final String ad, alt;
  final Color renk;
  final double km, aci; // aci: tarladan bakış açısı (radyan, doğu = 0, saat yönünün tersi)
  final double lat, lon;
  KonumNoktasi(this.ad, this.alt, this.renk, this.km, this.aci, this.lat, this.lon);
}

List<KonumNoktasi> konumNoktalari(Kayit k, Map a) {
  final tum = halkalar(k.veri['geometry']).expand((r) => r).toList();
  if (tum.isEmpty) return const [];
  final la0 = tum.map((e) => e.latitude).reduce((x, y) => x + y) / tum.length;
  final lo0 = tum.map((e) => e.longitude).reduce((x, y) => x + y) / tum.length;
  final kos = math.cos(la0 * math.pi / 180);
  double? aci(dynamic la, dynamic lo) {
    final a1 = sayiOku(la), o1 = sayiOku(lo);
    if (a1 == null || o1 == null) return null;
    return math.atan2(a1 - la0, (o1 - lo0) * kos);
  }

  final l = <KonumNoktasi>[];
  for (final m in (a['merkezler'] as List? ?? const [])) {
    if (m is! Map) continue;
    final t = aci(m['lat'], m['lon']);
    final metre = sayiOku(m['yolM']) ?? sayiOku(m['kusM']);
    if (t == null || metre == null) continue;
    final kus = sayiOku(m['kusM']) ?? metre;
    final grup = '${m['grup']}';
    final renk = grup == 'koy'
        ? const Color(0xFFFFB65C)
        : grup == 'ozel'
            ? kYesil
            : grup == 'il'
                ? const Color(0xFFFF7A85)
                : const Color(0xFFB57BFF);
    l.add(KonumNoktasi('${m['ad']}',
        yolMakul(m)
            ? '${mesafe(m['kusM'] ?? m['yolM'])} kuş uçuşu\nyolla ${mesafe(m['yolM'])} · ${sure(m['dk'])}'
            : '${mesafe(m['kusM'])} kuş uçuşu',
        renk,
        kus / 1000,
        t,
        sayiOku(m['lat'])!, sayiOku(m['lon'])!));
  }
  final gd = a['golDeniz'] as Map?;
  final dn = gd?['denizNokta'];
  if (dn is List && dn.length == 2 && gd?['denizYaklasik'] != true && sayiOku(gd?['denizKm']) != null) {
    final t = aci(dn[0], dn[1]);
    if (t != null) {
      l.add(KonumNoktasi('Deniz', denizYazisi(gd!), const Color(0xFF3DA5FF), sayiOku(gd['denizKm'])!, t,
          sayiOku(dn[0])!, sayiOku(dn[1])!));
    }
  }
  for (final g in (gd?['goller'] as List? ?? const [])) {
    if (g is! Map) continue;
    final t = aci(g['lat'], g['lon']);
    final km = sayiOku(g['km']);
    if (t == null || km == null) continue;
    l.add(KonumNoktasi('${g['ad']}', '${_kmYaz(km)} kuş uçuşu', const Color(0xFF3DD6F5), km, t,
        sayiOku(g['lat'])!, sayiOku(g['lon'])!));
  }
  l.sort((x, y) => x.km.compareTo(y.km));
  return l;
}

Widget? konumHaritasi(Kayit k, Map a) {
  final l = konumNoktalari(k, a);
  if (l.isEmpty) return null;
  return Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: LayoutBuilder(builder: (context, kutu) {
      final g = kutu.maxWidth.isFinite ? kutu.maxWidth : 360.0;
      return ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(width: g, height: g * 0.95, child: CustomPaint(painter: _KonumRessami(l))),
      );
    }),
  );
}

class _KonumRessami extends CustomPainter {
  final List<KonumNoktasi> l;
  _KonumRessami(this.l);

  TextPainter _tp(String t, double boy, Color r, FontWeight w) => TextPainter(
      text: TextSpan(text: t, style: TextStyle(color: r, fontSize: boy, fontWeight: w, height: 1.1)),
      textDirection: TextDirection.ltr)
    ..layout();

  @override
  void paint(Canvas c, Size s) {
    c.drawRect(
        Offset.zero & s,
        Paint()
          ..shader = const RadialGradient(colors: [Color(0xFF1A2A4A), Color(0xFF0E1830)], radius: 0.9)
              .createShader(Offset.zero & s));
    final cx = s.width / 2, cy = s.height / 2;
    final rMax = math.min(s.width, s.height) / 2 - 26;
    // Gerçek ölçek (doğrusal): çerçeve, 25 km içindeki en uzak yere göre. Daha uzaktakiler kenarda, yönlerinde.
    final yakinlar = l.where((e) => e.km <= 25).map((e) => e.km);
    final cerceve = math.max(yakinlar.isEmpty ? l.map((e) => e.km).reduce(math.min) : yakinlar.reduce(math.max), 1.0) * 1.08;
    double r(double km) => km > cerceve ? rMax : math.max(km / cerceve * rMax, 16);
    final kutular = <Rect>[Rect.fromCenter(center: Offset(cx, cy + 14), width: 54, height: 34)];
    final noktalar = <(Offset, KonumNoktasi)>[];
    for (final n in l) {
      final rr = r(n.km);
      var p = Offset(cx + math.cos(n.aci) * rr, cy - math.sin(n.aci) * rr);
      p = Offset(p.dx.clamp(12.0, s.width - 12), p.dy.clamp(12.0, s.height - 12));
      noktalar.add((p, n));
      kutular.add(Rect.fromCircle(center: p, radius: 9));
    }
    // kuzey oku (harf yok)
    final ok = ui.Path()
      ..moveTo(s.width - 20, 10)
      ..lineTo(s.width - 26, 24)
      ..lineTo(s.width - 20, 21)
      ..lineTo(s.width - 14, 24)
      ..close();
    c.drawPath(ok, Paint()..color = const Color(0x99FFFFFF));
    // kenara konan uzak yerler: çerçevenin dışında olduğunu gösteren halka
    c.drawCircle(Offset(cx, cy), rMax, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x22FFFFFF));
    for (final (p, n) in noktalar) {
      if (n.km > cerceve) {
        c.drawCircle(p, 9, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = n.renk);
      }
      c.drawCircle(p, 6.5, Paint()..color = n.renk);
      c.drawCircle(p, 6.5, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xFF0E1830));
    }
    // tarla
    c.drawCircle(Offset(cx, cy), 8, Paint()..color = const Color(0xFFFFE14D));
    c.drawCircle(Offset(cx, cy), 8, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0xFF0E1830));
    {
      const adim = [0.5, 1.0, 2.0, 5.0, 10.0, 20.0];
      final km = adim.lastWhere((a) => a / cerceve * rMax <= s.width * 0.3, orElse: () => 0.5);
      final w = km / cerceve * rMax;
      final y0 = s.height - 14.0;
      final cz = Paint()
        ..color = const Color(0xCCFFFFFF)
        ..strokeWidth = 2;
      c.drawLine(Offset(14, y0), Offset(14 + w, y0), cz);
      c.drawLine(Offset(14, y0 - 5), Offset(14, y0 + 1), cz);
      c.drawLine(Offset(14 + w, y0 - 5), Offset(14 + w, y0 + 1), cz);
      final o = _tp('${km < 1 ? '500 metre' : '${km.round()} km'}', 10.5, const Color(0xCCFFFFFF), FontWeight.w900);
      o.paint(c, Offset(14 + w + 6, y0 - o.height / 2 - 2));
    }
    final tt = _tp('TARLA', 10.5, const Color(0xFFFFE14D), FontWeight.w900);
    tt.paint(c, Offset(cx - tt.width / 2, cy + 11));
    // etiketler: noktanın çevresinde 8 yönde, yakından uzağa denenir; hiçbir yazıya ve noktaya değmeyen ilk yer.
    // Yazı noktadan uzağa konduysa ince bir çizgiyle noktasına bağlanır.
    for (final (p, n) in noktalar) {
      final a = _tp(n.ad, 12, Colors.white, FontWeight.w900);
      final b = _tp(n.alt, 10, const Color(0xFFA9B1D6), FontWeight.w800);
      final w = math.max(a.width, b.width) + 6, h = a.height + b.height + 4;
      Rect yer(double ux, double uy, double ara) {
        // ux, uy: -1 / 0 / 1 (sol-orta-sağ, üst-orta-alt)
        final x = ux < 0 ? p.dx - ara - w : (ux > 0 ? p.dx + ara : p.dx - w / 2);
        final y = uy < 0 ? p.dy - ara - h : (uy > 0 ? p.dy + ara : p.dy - h / 2);
        return Rect.fromLTWH(x.clamp(2.0, s.width - w - 2), y.clamp(2.0, s.height - h - 2), w, h);
      }

      const yonler = [(0.0, -1.0), (0.0, 1.0), (1.0, 0.0), (-1.0, 0.0), (1.0, -1.0), (-1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)];
      Rect? sec;
      var uzak = false;
      for (final ara in const [9.0, 22.0, 38.0, 58.0, 80.0]) {
        for (final (ux, uy) in yonler) {
          final rc = yer(ux, uy, ara);
          if (!kutular.any((k) => k.overlaps(rc))) {
            sec = rc;
            uzak = ara > 9;
            break;
          }
        }
        if (sec != null) break;
      }
      // hiç boş yer yoksa en az çakışan yer
      if (sec == null) {
        double alan(Rect rc) => kutular.fold(0.0, (t, k) {
              final i = k.intersect(rc);
              return t + (i.width > 0 && i.height > 0 ? i.width * i.height : 0);
            });
        sec = [for (final ara in const [9.0, 38.0, 80.0]) for (final (ux, uy) in yonler) yer(ux, uy, ara)]
            .reduce((x, y) => alan(x) <= alan(y) ? x : y);
        uzak = true;
      }
      kutular.add(sec);
      if (uzak) {
        final hedef = Offset(p.dx.clamp(sec.left, sec.right), p.dy.clamp(sec.top, sec.bottom));
        c.drawLine(p, hedef, Paint()
          ..color = n.renk.withValues(alpha: 0.7)
          ..strokeWidth = 1.4);
      }
      c.drawRRect(RRect.fromRectAndRadius(sec, const Radius.circular(6)), Paint()..color = const Color(0xD90E1830));
      a.paint(c, Offset(sec.left + (sec.width - a.width) / 2, sec.top + 2));
      b.paint(c, Offset(sec.left + (sec.width - b.width) / 2, sec.top + 2 + a.height));
    }
  }

  @override
  bool shouldRepaint(_KonumRessami o) => o.l != l;
}

// ============================================================== çevredeki parseller: numaralı liste (haritayla aynı numara)
Color nitelikRengi(String nitelik) {
  final n = trKucuk(nitelik);
  if (n.contains('arsa')) return const Color(0xFFFF8A3D); // turuncu
  if (_evNiteligi.hasMatch(n) || n.contains('ahır') || n.contains('depo') || n.contains('ağıl')) {
    return const Color(0xFFFF5C6C); // kırmızı
  }
  if (n.contains('orman')) return const Color(0xFF1FA34A); // koyu yeşil
  if (n.contains('zeytin')) return const Color(0xFF9DB35A); // zeytin
  if (n.contains('bağ')) return const Color(0xFFB57BFF); // mor
  if (n.contains('bahçe')) return const Color(0xFFFF7AC6); // pembe
  if (n.contains('mera') || n.contains('çayır') || n.contains('otlak')) return const Color(0xFF3DD6F5); // camgöbeği
  if (n.contains('tarla')) return const Color(0xFFE3B341); // buğday sarısı
  if (n.contains('fundalık') || n.contains('makilik') || n.contains('taşlık') || n.contains('kayalık')) {
    return const Color(0xFFB08A6A); // kahve
  }
  if (n.contains('su') || n.contains('dere') || n.contains('göl')) return const Color(0xFF3D8BFF); // mavi
  // diğer cinsler: adına göre sabit, birbirinden ayrı renkler
  const yedek = [Color(0xFF7F8AB5), Color(0xFFE07BD8), Color(0xFF5BC0A0), Color(0xFFD6A35B), Color(0xFF8FB3FF)];
  return yedek[n.codeUnits.fold<int>(0, (x, y) => x + y) % yedek.length];
}

/// Haritadaki numaralarla aynı sırada (yakından uzağa) çevre parselleri; kadastro yolları hariç.
List<(int, Map)> cevreParselleri(Map a) {
  final gorulen = <String>{};
  final l = <Map>[];
  for (final x in [...(a['komsular'] as List? ?? const []), ...(a['yapiParselleri'] as List? ?? const [])]) {
    if (x is! Map) continue;
    final nit = '${x['nitelik'] ?? ''}'.trim();
    final ap = '${x['adaParsel'] ?? ''}';
    if (nit.isEmpty || yolNiteligi(nit) || sayiOku(x['m']) == null) continue;
    if (!gorulen.add(ap.isEmpty ? nit + '${x['m']}' : ap)) continue;
    l.add(x);
  }
  l.sort((p, q) => sayiOku(p['m'])!.compareTo(sayiOku(q['m'])!));
  return [for (var i = 0; i < l.length; i++) (i + 1, l[i])];
}

Widget numaraRozeti(int no, Color renk, {double boy = 22}) => Container(
      width: boy,
      height: boy,
      alignment: Alignment.center,
      decoration: BoxDecoration(
          shape: BoxShape.circle, color: renk, border: Border.all(color: const Color(0xFF0B0E1C), width: 2)),
      child: Text('$no',
          style: TextStyle(color: const Color(0xFF0B0E1C), fontSize: boy * 0.5, fontWeight: FontWeight.w900, height: 1)),
    );

Widget? _afisCevreListesi(Map a) {
  final l = cevreParselleri(a);
  if (l.isEmpty) return null;
  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    _afisBaslik('Çevredeki parseller · tapuya göre',
        sag: const Text('haritadaki numaralar', style: TextStyle(color: kSoluk, fontSize: 9.5, fontWeight: FontWeight.w700))),
    for (final (no, x) in l)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.5),
        child: Row(children: [
          numaraRozeti(no, nitelikRengi('${x['nitelik']}')),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(
                  text: tapuYazisi(x['nitelik']),
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w900)),
              TextSpan(
                  text: '  ${adaParselMetni(x['adaParsel'])}',
                  style: const TextStyle(color: kSoluk, fontSize: 11, fontWeight: FontWeight.w700)),
            ])),
          ),
          Text(mesafe(x['m']),
              style: TextStyle(
                  color: sayiOku(x['m'])! < 1 ? kYesil : Colors.white, fontSize: 12.5, fontWeight: FontWeight.w900)),
        ]),
      ),
  ]);
}


/// Yakındaki hizmetler / tesisler: ikişerli küçük kutular (simge + uzaklık, adı, yerin adı).
const _hizmetRengi = {
  'Hastane': Color(0xFFFF6B7A),
  'Ağız ve diş sağlığı': Color(0xFFFF9FB0),
  'Tıp merkezi / poliklinik': Color(0xFFFF9FB0),
  'Sağlık ocağı / ASM': Color(0xFFFF9FB0),
  'Sağlık evi': Color(0xFFFF9FB0),
  'Okul': Color(0xFFFFC94D),
  'Market': Color(0xFF2EE6A6),
  'Pazar yeri': Color(0xFFFFA24D),
  'Akaryakıt istasyonu': Color(0xFFFF5C6C),
  'Kaplıca / termal': Color(0xFFFF8FD8),
  'Tren istasyonu': Color(0xFF8FB3FF),
  'Otobüs terminali': Color(0xFF4FB3FF),
  'Otoyol giriş-çıkışı': Color(0xFFB57BFF),
  'Kamp alanı': Color(0xFF7BD88F),
  'Eczane': Color(0xFF2EE6A6),
  'Veteriner': Color(0xFFC5F27A),
  'Jandarma / polis': Color(0xFF6FA8FF),
  'PTT': Color(0xFFFFD84D),
  'İtfaiye': Color(0xFFFF7A5C),
  'Banka': Color(0xFF8FD3FF),
  'Üniversite': Color(0xFFB57BFF),
};

Widget _afisHizmetIzgarasi(List<Bilgi> l, {bool tesis = false, (double, double)? parsel}) {
  return Padding(
    padding: const EdgeInsets.only(top: 2, bottom: 4),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < l.length; i++)
        () {
          final b = l[i];
          final j = b.deger.indexOf(' · ');
          final uzak = j < 0 ? b.deger : b.deger.substring(0, j);
          final yer = j < 0 ? null : b.deger.substring(j + 3);
          final renk = tesis ? const Color(0xFFFF7A85) : (_hizmetRengi[b.baslik] ?? kYesil);
          return _dokunYol(_siraliSatir(i + 1, b.ikon, renk, b.baslik, yer, uzak, null, tesis: tesis), b, parsel);
        }(),
    ]),
  );
}
