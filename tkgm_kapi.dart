import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Tapu Kadastro kapısı (30 Aralık 2026, kullanıcı: "e-Devlet kutusunu ben doldururum, tüm verileri çekmeye devam
/// etmek istiyorum").
///
/// Parsel Sorgu 23 Aralık 2026'dan beri e-Devlet girişi istiyor; yeni servis (megsiswebapi.v8.x) girişte oluşan
/// oturum çereziyle çalışıyor. Uygulama içinde resmî Parsel Sorgu sayfası görünmez bir pencerede açık durur;
/// kullanıcı e-Devlet bilgilerini YALNIZCA resmî e-Devlet sayfasına kendisi girer (uygulama şifreyi görmez,
/// saklamaz). Tapu istekleri o sayfanın içinden, kullanıcının kendi oturumuyla, sitenin yaptığı gibi yapılır.
/// Giriş yoksa ya da oturum düştüyse eski şifresiz servis (hâlâ açıksa) denenir; o da yoksa giriş istenir.
/// Hiçbir giriş / doğrulama adımı atlatılmaz, sorgular arası bekleme korunur.
class TkgmYanit {
  final int kod;
  final String govde;
  const TkgmYanit(this.kod, this.govde);
}

class TkgmKapi {
  static const parselSorgu = 'https://parselsorgu.tkgm.gov.tr/';
  static const _eskiAdresler = [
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

  /// Yeni servis adresi (sayfanın kendi ayarından okunur; okunamazsa sitenin kodundaki varsayılan).
  static String yeniTaban = 'https://cbsapi.tkgm.gov.tr/megsiswebapi.v8.1/api/';

  static WebViewController? _wv;
  static bool _sayfaHazir = false;

  /// e-Devlet oturumu açık ve yeni servis cevap veriyor.
  static final oturum = ValueNotifier<bool>(false);

  /// Tapu bilgisi için e-Devlet girişi gerekiyor (oturum yok / düştü ve eski servis de cevap vermiyor).
  static final girisGerekli = ValueNotifier<bool>(false);

  /// Eski şifresiz servis son denemede cevap verdi mi (veriyorsa giriş istenmez).
  static bool eskiAcik = true;

  /// Son yeni servis denemesinin sonucu (giriş kutusunda teşhis için gösterilir).
  static final sonDurum = ValueNotifier<String>('');

  /// Yeni servisin yol adları eskisinden farklı (sitenin kodundan, 30 Aralık 2026): il / ilçe / mahalle listeleri
  /// "idariyapi/illiste", "idariyapi/ilceliste/{id}", "idariyapi/mahalleliste/{id}"; parsel ve nokta sorguları aynı
  /// ("parsel/{mahalle}/{ada}/{parsel}", "parsel/{enlem}/{boylam}/").
  static String yeniYol(String yol) {
    final m = RegExp(r'^idariYapi/(il|ilce|mahalle)Liste(/.*)?$', caseSensitive: false).firstMatch(yol);
    if (m == null) return yol;
    return 'idariyapi/${m[1]!.toLowerCase()}liste${m[2] ?? ''}';
  }

  static final _bekleyen = <int, Completer<TkgmYanit>>{};
  static int _no = 0;

  static Future<void> _kanal(JavaScriptMessage m) async {
    try {
      final j = jsonDecode(m.message) as Map;
      final c = _bekleyen.remove((j['id'] as num).toInt());
      c?.complete(TkgmYanit((j['k'] as num).toInt(), '${j['b'] ?? ''}'));
    } catch (_) {}
  }

  /// Görünmez pencereyi kurar (uygulama açılınca bir kez).
  static WebViewController denetleyici() {
    if (_wv != null) return _wv!;
    final c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('TarlaTapu', onMessageReceived: _kanal)
      ..setNavigationDelegate(NavigationDelegate(onPageFinished: (_) {
        _sayfaHazir = true;
        unawaited(oturumYokla());
      }));
    c.loadRequest(Uri.parse(parselSorgu));
    _wv = c;
    return c;
  }

  /// Giriş sayfası kapandıktan sonra: görünmez pencere oturumla yeniden yüklenir ve yoklanır.
  static Future<void> yenidenYukle() async {
    _sayfaHazir = false;
    await _wv?.loadRequest(Uri.parse(parselSorgu));
  }

  /// Oturum açık mı: sayfanın ayarından servis adresini okur, il listesini sorar.
  static Future<bool> oturumYokla() async {
    final wv = _wv;
    if (wv == null || !_sayfaHazir) return false;
    try {
      final r = await wv.runJavaScriptReturningResult(
          '(function(){try{var c=window.__PARSEL_SORGU_CONFIG__;return (c&&c.apiBaseUrl)||"";}catch(e){return "";}})()');
      var s = '$r'.replaceAll('"', '').trim();
      if (s.startsWith('/')) s = 'https://parselsorgu.tkgm.gov.tr$s';
      if (s.startsWith('https://')) yeniTaban = s.endsWith('/') ? s : '$s/';
    } catch (_) {}
    final y = await _wvGetir('${yeniTaban}idariyapi/illiste', const Duration(seconds: 20));
    final acik = y.kod == 200 && y.govde.trim().isNotEmpty;
    final g = y.govde.replaceAll(RegExp(r'\s+'), ' ');
    sonDurum.value = acik ? '' : 'son deneme: ${y.kod == 0 ? '' : 'yanıt ${y.kod} · '}${g.length > 70 ? g.substring(0, 70) : g}';
    oturum.value = acik;
    if (acik) girisGerekli.value = false;
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setBool('tkgm_oturum_vardi', acik || (sp.getBool('tkgm_oturum_vardi') ?? false));
    } catch (_) {}
    return acik;
  }

  static Future<TkgmYanit> _wvGetir(String url, Duration sure) async {
    final wv = _wv;
    if (wv == null || !_sayfaHazir) return const TkgmYanit(0, 'sayfa hazır değil');
    final id = ++_no;
    final c = Completer<TkgmYanit>();
    _bekleyen[id] = c;
    // Sitenin kendi yaptığı gibi: girişte oluşan oturum çereziyle "auth/refreshToken" çağrılıp kısa ömürlü erişim
    // anahtarı (parselSorguJwt) alınır, istek "Authorization: Bearer" ile yapılır; 401 gelirse anahtar yenilenip
    // bir kez daha denenir. (Hata, 30 Aralık 2026: anahtar alınmadığı için giriş yapılmış olsa da 401 dönüyordu.)
    final js = '(async function(id,u,b){'
        'var post=function(k,g){TarlaTapu.postMessage(JSON.stringify({id:id,k:k,b:g}));};'
        'var tok=async function(yeni){'
        ' try{var t=localStorage.getItem("ParselSorguJwt")||localStorage.getItem("accessToken");'
        '  if(!yeni&&t&&t!=="bypass-mode-active")return t;}catch(e){}'
        ' if(!yeni&&window.__tj&&window.__tjExp>Date.now()+30000)return window.__tj;'
        ' var r=await fetch(b+"auth/refreshToken",{method:"POST",credentials:"include",'
        '  headers:{"Accept":"application/json","Content-Type":"application/json"},body:"{}"});'
        ' window.__tjDurum="anahtar "+r.status; if(!r.ok)return null;'
        ' var j=await r.json(); var d=(j&&(j.data||j.Data))||j; var t2=d&&(d.parselSorguJwt||d.ParselSorguJwt);'
        ' if(!t2)return null;'
        ' try{var p=JSON.parse(atob(t2.split(".")[1].replace(/-/g,"+").replace(/_/g,"/")));window.__tjExp=p.exp*1000;}'
        ' catch(e){window.__tjExp=Date.now()+300000;}'
        ' window.__tj=t2; return t2;};'
        'var iste=async function(t){var h={"Accept":"application/json, text/plain, */*"};'
        ' if(t)h["Authorization"]="Bearer "+t; return fetch(u,{credentials:"include",headers:h});};'
        'try{var t=await tok(false); var r=await iste(t);'
        ' if(r.status===401){t=await tok(true); r=await iste(t);}'
        ' var g=await r.text(); if(r.status!==200&&window.__tjDurum)g=window.__tjDurum+" · "+g;'
        ' post(r.status,g);}catch(e){post(0,String(e)+(window.__tjDurum?" · "+window.__tjDurum:""));}'
        '})($id,${jsonEncode(url)},${jsonEncode(yeniTaban)});';
    try {
      await wv.runJavaScript(js);
    } catch (e) {
      _bekleyen.remove(id);
      return TkgmYanit(0, '$e');
    }
    return c.future.timeout(sure, onTimeout: () {
      _bekleyen.remove(id);
      return const TkgmYanit(0, 'zaman aşımı');
    });
  }

  /// Bir tapu isteği ([yol] servis kökünden sonraki kısım, ör. "parsel/123/45/6").
  /// Sıra: e-Devlet oturumu (yeni servis) → eski şifresiz servis. İkisi de olmazsa giriş istenir.
  static Future<TkgmYanit> getir(String yol, {Duration sure = const Duration(seconds: 20)}) async {
    if (oturum.value) {
      final y = await _wvGetir(yeniTaban + yeniYol(yol), sure);
      if (y.kod == 401 || y.kod == 403 || y.kod == 423) {
        // oturum düştü: kullanıcıdan yeniden giriş istenir (atlatılmaz)
        oturum.value = false;
      } else if (y.kod != 0) {
        return y;
      }
    }
    var son = const TkgmYanit(0, '');
    for (final adres in _eskiAdresler) {
      try {
        final r = await http.get(Uri.parse(adres + yol), headers: _basliklar).timeout(sure);
        final g = utf8.decode(r.bodyBytes, allowMalformed: true);
        son = TkgmYanit(r.statusCode, g);
        if (r.statusCode == 200 || r.statusCode == 404 || r.statusCode == 204) {
          eskiAcik = true;
          return son;
        }
      } catch (e) {
        son = TkgmYanit(0, '$e');
      }
    }
    eskiAcik = false;
    if (!oturum.value) girisGerekli.value = true;
    return son;
  }

  /// Hata mesajı: giriş gerekiyorsa bunu söyler.
  static String yanitsizMesaj(Object? ayrinti) => girisGerekli.value
      ? 'Tapu bilgisi için e-Devlet ile giriş gerekiyor. "e-Devlet ile giriş" tuşuna dokun.'
      : 'Tapu Kadastro şu an yanıt vermiyor. Biraz sonra tekrar dene.\n($ayrinti)';
}

/// Uygulamanın her sayfasının arkasında duran görünmez Parsel Sorgu penceresi + giriş gerektiğinde üstte şerit.
class TkgmKatmani extends StatelessWidget {
  final Widget child;
  const TkgmKatmani({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      // 1x1 görünmez pencere: platform penceresinin canlı kalması için ağaçta durur
      Positioned(
        left: 0,
        top: 0,
        width: 1,
        height: 1,
        child: IgnorePointer(child: Opacity(opacity: 0.01, child: WebViewWidget(controller: TkgmKapi.denetleyici()))),
      ),
      Positioned.fill(child: child),
      ValueListenableBuilder<bool>(
        valueListenable: TkgmKapi.girisGerekli,
        builder: (ctx, gerekli, _) => !gerekli
            ? const SizedBox.shrink()
            : Positioned(
                left: 12,
                right: 12,
                bottom: MediaQuery.of(ctx).padding.bottom + 12,
                child: Material(
                  color: Colors.transparent,
                  child: GestureDetector(
                    onTap: () => tkgmGirisAc(ctx),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        gradient: const LinearGradient(colors: [Color(0xFFE30A17), Color(0xFFB00812)]),
                        boxShadow: const [BoxShadow(color: Color(0x88000000), blurRadius: 16, offset: Offset(0, 6))],
                      ),
                      child: const Row(children: [
                        Icon(Icons.verified_user_rounded, color: Colors.white, size: 26),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text('Tapu bilgisi için e-Devlet ile giriş yap',
                              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900)),
                        ),
                        Icon(Icons.chevron_right_rounded, color: Colors.white, size: 28),
                      ]),
                    ),
                  ),
                ),
              ),
      ),
    ]);
  }
}

/// Resmî Parsel Sorgu giriş sayfasını açar; kullanıcı e-Devlet bilgilerini kendisi girer.
Future<void> tkgmGirisAc(BuildContext context) async {
  final nav = Navigator.maybeOf(context) ?? tkgmNavigator.currentState;
  if (nav == null) return;
  await nav.push(MaterialPageRoute(builder: (_) => const TkgmGirisSayfasi()));
  await TkgmKapi.yenidenYukle();
}

final tkgmNavigator = GlobalKey<NavigatorState>();

class TkgmGirisSayfasi extends StatefulWidget {
  const TkgmGirisSayfasi({super.key});
  @override
  State<TkgmGirisSayfasi> createState() => _TkgmGirisSayfasiState();
}

class _TkgmGirisSayfasiState extends State<TkgmGirisSayfasi> {
  late final WebViewController _c;
  bool _bitti = false;

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(onUrlChange: (d) {
        final u = Uri.tryParse(d.url ?? '');
        // giriş tamamlanınca resmî site arama sayfasına geçer
        if (!_bitti && u != null && u.host == 'parselsorgu.tkgm.gov.tr' && u.path.startsWith('/ara')) {
          _bitti = true;
          if (mounted) Navigator.of(context).maybePop();
        }
      }))
      ..loadRequest(Uri.parse('${TkgmKapi.parselSorgu}login'));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('e-Devlet ile giriş', style: TextStyle(fontWeight: FontWeight.w900)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Tamam', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900)),
            ),
          ],
        ),
        body: WebViewWidget(controller: _c),
      );
}
