import 'dart:convert';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

String imarAd(String s) => s
    .trim()
    .toLowerCase()
    .replaceAll('i\u0307', 'i')
    .replaceAll('ı', 'i')
    .replaceAll('ö', 'o')
    .replaceAll('ü', 'u')
    .replaceAll('ş', 's')
    .replaceAll('ç', 'c')
    .replaceAll('ğ', 'g')
    .replaceAll(RegExp(r'\s+'), ' ');
String _mah(String s) =>
    imarAd(s).replaceFirst(RegExp(r' (mahallesi|mah\.?|koyu)$'), '');
String _alan(String s) => imarAd(s).replaceAll(RegExp(r'[.:]'), '').trim();

class ImarParsel {
  final String il, ilce, mahalle, ada, parsel;
  const ImarParsel(this.il, this.ilce, this.mahalle, this.ada, this.parsel);
  bool get uygun =>
      [il, ilce, mahalle].every((x) => x.trim().isNotEmpty) &&
      [ada, parsel].every((x) => RegExp(r'^\d{1,12}$').hasMatch(x));
  String get numara => '$ada/$parsel';
  int? sec(List<String> satirlar) {
    final eslesen = <int>[];
    for (var i = 0; i < satirlar.length; i++) {
      final m = RegExp(
        r'^(\d+)\s*/\s*(\d+)\s+(.+)$',
      ).firstMatch(satirlar[i].trim().replaceAll(RegExp(r'\s+'), ' '));
      if (m != null &&
          m[1] == ada &&
          m[2] == parsel &&
          _mah(m[3]!) == _mah(mahalle))
        eslesen.add(i);
    }
    return eslesen.length == 1 ? eslesen.single : null;
  }

  // Raporun kendi kimliğini kontrol et. İdari mahalle tapu mahallesinden farklı olabilir.
  Map<String, String>? rapor(List<List<String>> satirlar) {
    final d = <String, String>{};
    for (final row in satirlar) {
      if (row.length != 2) continue;
      final ad = _alan(row.first);
      final deger = row.last.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (d.containsKey(ad) && d[ad] != deger) return null;
      d[ad] = deger;
    }
    if (!uygun ||
        imarAd(d['il'] ?? '') != imarAd(il) ||
        imarAd(d['ilce'] ?? '') != imarAd(ilce) ||
        _mah(d['tapu kutugu'] ?? d['tapu mahallesi'] ?? '') != _mah(mahalle) ||
        (d['ada/parsel'] ?? '').replaceAll(' ', '') != numara)
      return null;
    final sonuc = <String, String>{};
    const alanlar = {
      'plan fonksiyonu': 'Plan kararı',
      'plan fonsiyon uyari(²)': 'Plan uyarısı',
      'plan fonksiyon uyari(²)': 'Plan uyarısı',
      'plani adi': 'Plan adı',
      'plan adi': 'Plan adı',
      'tasdik tarihi - no\'su': 'Onay',
      'plan ozel notu': 'Plan notu',
      'kisitlama aciklama': 'Kısıtlama',
      'koy yerlesik alani': 'Belediye açıklaması',
      'kat adedi': 'Kat adedi',
      'insaat nizami': 'Yapı düzeni',
      'bina yuksekligi': 'Bina yüksekliği',
      'taks': 'TAKS',
      'kaks (emsal)': 'KAKS (emsal)',
      'emsal': 'Emsal',
    };
    for (final a in alanlar.entries) {
      final v = d[a.key];
      if (v == null ||
          RegExp(r'^[-–—.\s]*$').hasMatch(v) ||
          const {
            'null',
            'emptyrow',
            'undefined',
            'bilgi yok',
            'mevcut degil',
            'bilinmiyor',
          }.contains(imarAd(v)))
        continue;
      if (v.length > 1800 || v.contains('<')) return null;
      if (sonuc.containsKey(a.value) && sonuc[a.value] != v) return null;
      sonuc[a.value] = v;
    }
    if (!sonuc.containsKey('Plan kararı') && !sonuc.containsKey('Plan adı'))
      return null;
    final karar = imarAd(sonuc['Plan kararı'] ?? '');
    if (karar.contains('mevcut degil') || karar.contains('bulunmamak')) {
      sonuc.removeWhere(
        (k, v) => !{
          'Plan kararı',
          'Plan uyarısı',
          'Plan notu',
          'Kısıtlama',
          'Belediye açıklaması',
        }.contains(k),
      );
    }
    return sonuc;
  }
}

// Yalnız resmi dizindeki belediye ve kendi sayfasından yayımlanan HTTPS bağlantıları.
class ImarDizini {
  static final _bellek = <String, Uri>{};
  static final _devlet = Uri.https('www.turkiye.gov.tr', '/');
  static bool resmi(Uri u) =>
      u.scheme == 'https' &&
      u.userInfo.isEmpty &&
      u.port == 443 &&
      (u.host == _devlet.host || u.host.endsWith('.bel.tr'));
  static Future<String> _oku(http.Client c, Uri u) async {
    for (int i = 0; i < 4; i++) {
      if (!resmi(u)) return '';
      final r = await c.send(http.Request('GET', u)..followRedirects = false);
      if (r.isRedirect && r.headers['location'] != null) {
        await r.stream.drain<void>();
        u = u.resolve(r.headers['location']!);
        continue;
      }
      if (r.statusCode != 200) return '';
      final bytes = <int>[];
      await for (final b in r.stream) {
        if (bytes.length + b.length > 3000000) return '';
        bytes.addAll(b);
      }
      return utf8.decode(bytes, allowMalformed: true);
    }
    return '';
  }

  static String? kurum(String kaynak, String il, String ilce) {
    final bolge = imarAd(ilce) == 'merkez' ? imarAd(il) : imarAd(ilce);
    final adaylar = <String>{};
    for (final a
        in html.parse(kaynak).querySelectorAll('a.agencyContainer[href]')) {
      final baslik = imarAd(a.querySelector('h3')?.text ?? '');
      if (baslik != '$bolge belediyesi' &&
          baslik != '${imarAd(il)} $bolge belediyesi')
        continue;
      final path = a.attributes['href']!;
      if (RegExp(r'^/[a-z0-9-]+$').hasMatch(path)) adaylar.add(path);
    }
    return adaylar.length == 1 ? adaylar.single : null;
  }

  static Uri? site(String kaynak) {
    final adresler = <String>{};
    for (final a in html.parse(kaynak).querySelectorAll('a[href]')) {
      final u = Uri.tryParse(a.attributes['href']!);
      if (u == null ||
          !u.host.endsWith('.bel.tr') ||
          !['http', 'https'].contains(u.scheme))
        continue;
      if (a.text.toLowerCase().contains(u.host))
        adresler.add(u.host.replaceFirst(RegExp(r'^www\.'), ''));
    }
    return adresler.length == 1
        ? Uri.https('www.${adresler.single}', '/')
        : null;
  }

  static Uri? form(String kaynak, Uri belediye) {
    final alan = belediye.host.replaceFirst(RegExp(r'^www\.'), '');
    for (final a in html.parse(kaynak).querySelectorAll('a[href]')) {
      final u = Uri.tryParse(a.attributes['href']!);
      if (u == null) continue;
      final hedef = belediye.resolveUri(u);
      if (!resmi(hedef) ||
          !(hedef.host == alan || hedef.host.endsWith('.$alan')))
        continue;
      if (RegExp(
            r'/(imardurumu|eimar|e-imar|imar-durumu|imar)(/(index|default)\.aspx|/)?$',
            caseSensitive: false,
          ).hasMatch(hedef.path) &&
          !hedef.hasQuery)
        return hedef;
    }
    return null;
  }

  // Duyurular yapı hakkı vermez. Çok mahalleli veya çok adalı ilanları ele.
  static Map<String, String>? ilan(String kaynak, Uri ana, ImarParsel p) {
    if (!p.uygun || !resmi(ana)) return null;
    final ilce = RegExp.escape(imarAd(p.ilce)),
        mah = RegExp.escape(_mah(p.mahalle));
    final adres = RegExp(
      '(?:^| )$ilce ilcesi $mah (?:mahallesi|koyu) ${p.ada} ada ([0-9 ]+) parsel',
    );
    for (final a in html.parse(kaynak).querySelectorAll('a[href]')) {
      final url = Uri.tryParse(a.attributes['href']!);
      if (url == null) continue;
      final u = ana.resolveUri(url);
      if (!resmi(u) || u.host != ana.host) continue;
      final baslik = a.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (baslik.length > 500) continue;
      final metin = imarAd(baslik).replaceAll(RegExp('[^a-z0-9]+'), ' ');
      if (!RegExp(
        r'\b(imar|kamulastirma|toplulastirma|sulama|ced|parselasyon)\b',
      ).hasMatch(metin))
        continue;
      if (RegExp(r'\bada\b').allMatches(metin).length != 1) continue;
      final m = adres.firstMatch(metin);
      if (m != null && m[1]!.split(' ').contains(p.parsel))
        return {'baslik': baslik, 'adres': u.toString()};
    }
    return null;
  }

  static Future<Map<String, String>?> duyuru(ImarParsel p) async {
    final il = imarAd(p.il);
    if (!p.uygun || !RegExp(r'^[a-z]+$').hasMatch(il)) return null;
    final c = http.Client();
    try {
      Future<Map<String, String>?> oku() async {
        final dizin = await _oku(c, _devlet.resolve('/$il-belediyeleri'));
        for (final ad in ['$il buyuksehir', p.ilce]) {
          final yol = kurum(dizin, il, ad);
          if (yol == null) continue;
          final ana = site(await _oku(c, _devlet.resolve(yol)));
          if (ana == null) continue;
          final sonuc = ilan(await _oku(c, ana), ana, p);
          if (sonuc != null) return sonuc;
        }
        return null;
      }

      return await oku().timeout(const Duration(seconds: 18));
    } catch (_) {
      return null;
    } finally {
      c.close();
    }
  }

  static Future<Uri?> bul(ImarParsel p) async {
    final il = imarAd(p.il);
    if (!p.uygun || !RegExp(r'^[a-z]+$').hasMatch(il)) return null;
    final anahtar = '$il/${imarAd(p.ilce)}';
    if (_bellek.containsKey(anahtar)) return _bellek[anahtar];
    if (anahtar == 'balikesir/bandirma')
      return Uri.parse('https://keos.bandirma.bel.tr/imardurumu/');
    final c = http.Client();
    try {
      Future<Uri?> sorgu() async {
        final path = kurum(
          await _oku(c, _devlet.resolve('/$il-belediyeleri')),
          il,
          p.ilce,
        );
        if (path == null) return null;
        final ana = site(await _oku(c, _devlet.resolve(path)));
        if (ana == null) return null;
        final sayfa = await _oku(c, ana);
        final dogrudan = form(sayfa, ana);
        if (dogrudan != null) return dogrudan;
        final alan = ana.host.replaceFirst(RegExp(r'^www\.'), '');
        for (final a in html.parse(sayfa).querySelectorAll('a[href]')) {
          final u = Uri.tryParse(a.attributes['href']!);
          if (u == null) continue;
          final hedef = ana.resolveUri(u);
          if (!resmi(hedef) ||
              !(hedef.host == alan || hedef.host.endsWith('.$alan')) ||
              hedef.hasQuery)
            continue;
          if (!RegExp(
            r'^/(e-belediye|e-hizmetler|online-islemler|imar-planlari|kent-rehberi)/?$',
          ).hasMatch(hedef.path))
            continue;
          return form(await _oku(c, hedef), hedef);
        }
        return null;
      }

      final u = await sorgu().timeout(const Duration(seconds: 16));
      if (u != null) _bellek[anahtar] = u;
      return u;
    } catch (_) {
      return null;
    } finally {
      c.close();
    }
  }
}
