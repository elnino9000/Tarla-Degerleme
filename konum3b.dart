// Konum ve uzaklıklar · havadan: bulunan yerlerin (köy, ilçe, il, göl, baraj, deniz) hepsini içine alacak
// kadar uzaktan, gerçek uydu fotoğrafı (Esri) gerçek arazi yüksekliğinin (Terrarium / AWS) üzerine serilerek
// eğik bakışla çizilir. Etiketler koyu kartlarda, birbirine ve fotoğrafa karışmadan durur.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'analiz.dart';
import 'gorunum3b.dart';

class KonumYeri {
  final String ad, alt;
  final Color renk;
  final LatLng konum;
  KonumYeri(this.ad, this.alt, this.renk, this.konum);
}

class _Hazir {
  final Sahne3B sahne;
  final Yerel yerel;
  final double yari;
  _Hazir(this.sahne, this.yerel, this.yari);
}

/// Görünüm seçenekleri: (ad, kamera eğimi derece, uzaklık çarpanı)
const _gorunumler = [('Kuşbakışı', 62.0, 2.35), ('Eğik', 40.0, 2.7), ('Alçaktan', 24.0, 3.1)];

class KonumHavadan extends StatefulWidget {
  final LatLng merkez; // tarla
  final List<KonumYeri> yerler;
  const KonumHavadan({super.key, required this.merkez, required this.yerler});
  @override
  State<KonumHavadan> createState() => _KonumHavadanState();
}

class _KonumHavadanState extends State<KonumHavadan> {
  _Hazir? _h;
  bool _hazirlaniyor = false;
  String? _durum, _hata;
  double _yon = 0;
  int _gorunum = 0;
  double _abarti = 1;
  final _sinir = GlobalKey();

  static double _ty(double lat, int z) {
    final r = lat * math.pi / 180;
    return (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * math.pow(2, z);
  }

  static double _tx(double lon, int z) => (lon + 180) / 360 * math.pow(2, z);

  Future<ui.Image?> _karo(String adres) async {
    try {
      final r = await http.get(Uri.parse(adres), headers: const {'User-Agent': 'TarlaAnaliz/1.0'}).timeout(
          const Duration(seconds: 25));
      if (r.statusCode != 200) return null;
      return await Gorunum3B.resim(r.bodyBytes);
    } catch (_) {
      return null;
    }
  }

  Future<void> _hazirla() async {
    setState(() {
      _hazirlaniyor = true;
      _hata = null;
    });
    try {
      // alan: tarla ve bütün yerler, biraz pay bırakılarak
      final tum = [widget.merkez, ...widget.yerler.map((e) => e.konum)];
      double minA = 90, maxA = -90, minO = 180, maxO = -180;
      for (final p in tum) {
        minA = math.min(minA, p.latitude);
        maxA = math.max(maxA, p.latitude);
        minO = math.min(minO, p.longitude);
        maxO = math.max(maxO, p.longitude);
      }
      final y = Yerel((minA + maxA) / 2, (minO + maxO) / 2);
      var yari = 0.0;
      for (final p in tum) {
        final q = y.p(p);
        yari = math.max(yari, math.max(q.x.abs(), q.y.abs()));
      }
      yari = (yari * 1.18).clamp(2500.0, 90000.0);

      // uydu dokusu
      setState(() => _durum = 'Uydu fotoğrafı indiriliyor...');
      final sw = y.geri(XY(-yari, -yari)), ne = y.geri(XY(yari, yari));
      final cosL = math.cos(y.lat0 * math.pi / 180);
      final z = (math.log(156543.03 * cosL / (2 * yari / 2048)) / math.ln2).floor().clamp(6, 15);
      final x0 = Gorunum3B.px(sw.longitude, z), x1 = Gorunum3B.px(ne.longitude, z);
      final y0 = Gorunum3B.py(ne.latitude, z), y1 = Gorunum3B.py(sw.latitude, z);
      final w = (x1 - x0).ceil(), h = (y1 - y0).ceil();
      final kayit = ui.PictureRecorder();
      final tuval = Canvas(kayit);
      tuval.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFF4A5A3A));
      final isler = <Future<void>>[];
      for (var tx = (x0 / 256).floor(); tx <= (x1 / 256).floor(); tx++) {
        for (var ty = (y0 / 256).floor(); ty <= (y1 / 256).floor(); ty++) {
          isler.add(() async {
            final img = await _karo(
                'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/$z/$ty/$tx');
            if (img != null) {
              tuval.drawImage(img, Offset(tx * 256 - x0, ty * 256 - y0), Paint()..filterQuality = FilterQuality.medium);
            }
          }());
        }
      }
      await Future.wait(isler);
      final doku = await kayit.endRecording().toImage(w, h);
      Offset dk(XY p) {
        final ll = y.geri(p);
        return Offset(Gorunum3B.px(ll.longitude, z) - x0, Gorunum3B.py(ll.latitude, z) - y0);
      }

      // arazi yüksekliği: Terrarium karoları (yükseklik = R·256 + G + B/256 − 32768)
      setState(() => _durum = 'Arazi yüksekliği alınıyor...');
      const n = 61;
      final zt = (z - 3).clamp(5, 12);
      final kx0 = _tx(sw.longitude, zt).floor(), kx1 = _tx(ne.longitude, zt).floor();
      final ky0 = _ty(ne.latitude, zt).floor(), ky1 = _ty(sw.latitude, zt).floor();
      final piksel = <String, ByteData>{};
      final yIsler = <Future<void>>[];
      for (var tx = kx0; tx <= kx1; tx++) {
        for (var ty = ky0; ty <= ky1; ty++) {
          yIsler.add(() async {
            final img = await _karo('https://s3.amazonaws.com/elevation-tiles-prod/terrarium/$zt/$tx/$ty.png');
            final b = await img?.toByteData(format: ui.ImageByteFormat.rawRgba);
            if (b != null) piksel['$tx/$ty'] = b;
          }());
        }
      }
      await Future.wait(yIsler);
      double? yuk(LatLng p) {
        final fx = _tx(p.longitude, zt), fy = _ty(p.latitude, zt);
        final b = piksel['${fx.floor()}/${fy.floor()}'];
        if (b == null) return null;
        final px = ((fx - fx.floor()) * 256).floor().clamp(0, 255), py = ((fy - fy.floor()) * 256).floor().clamp(0, 255);
        final i = (py * 256 + px) * 4;
        return b.getUint8(i) * 256 + b.getUint8(i + 1) + b.getUint8(i + 2) / 256 - 32768;
      }

      final zs = <double>[];
      var bos = 0;
      for (var j = 0; j < n; j++) {
        for (var i = 0; i < n; i++) {
          final v = yuk(y.geri(XY(-yari + 2 * yari * i / (n - 1), -yari + 2 * yari * j / (n - 1))));
          if (v == null) bos++;
          zs.add(math.max(v ?? 0, 0)); // deniz tabanı düz su yüzeyi olarak çizilir
        }
      }
      final duz = bos > zs.length * 0.2;
      final enAz = zs.reduce(math.min);
      final katman = Katman3B(doku, n, yari, duz ? List.filled(n * n, 0) : [for (final v in zs) v - enAz], dk);
      final sahne = Sahne3B(katman, katman, const [], duz ? 'düz' : 'Terrarium (AWS)', duz, yari);
      if (mounted) setState(() => _h = _Hazir(sahne, y, yari));
    } catch (e) {
      if (mounted) setState(() => _hata = 'Hazırlanamadı: $e');
    } finally {
      if (mounted) setState(() => _hazirlaniyor = false);
    }
  }

  Future<void> _paylas() async {
    try {
      final sinir = _sinir.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final resim = await sinir.toImage(pixelRatio: 3);
      final veri = await resim.toByteData(format: ui.ImageByteFormat.png);
      if (veri == null) throw 'görsel oluşturulamadı';
      final klasor = await getTemporaryDirectory();
      final dosya = File('${klasor.path}/konum_${DateTime.now().millisecondsSinceEpoch}.png');
      await dosya.writeAsBytes(veri.buffer.asUint8List(), flush: true);
      await Share.shareXFiles([XFile(dosya.path, mimeType: 'image/png')]);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Paylaşılamadı: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = _h;
    if (h == null) {
      return Material(
        color: const Color(0xFF12162A),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _hazirlaniyor ? null : _hazirla,
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Row(children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: const LinearGradient(colors: [Color(0xFF2EE6A6), Color(0xFF1C8C6A)])),
                child: _hazirlaniyor
                    ? const Padding(
                        padding: EdgeInsets.all(11), child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white))
                    : const Icon(Icons.travel_explore_rounded, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Havadan konum görünümü',
                      style: TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w900)),
                  Text(_hata ?? (_hazirlaniyor ? (_durum ?? 'Hazırlanıyor...') : 'Bütün yerler gerçek uydu fotoğrafında'),
                      style: TextStyle(
                          color: _hata != null ? const Color(0xFFFF6B6B) : const Color(0xFF9AA3C7),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700)),
                ]),
              ),
            ]),
          ),
        ),
      );
    }
    final (_, egim, uzak) = _gorunumler[_gorunum];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GestureDetector(
        onPanUpdate: (d) => setState(() => _yon -= d.delta.dx * 0.008),
        child: RepaintBoundary(
          key: _sinir,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: AspectRatio(
              aspectRatio: 4 / 5,
              child: Stack(fit: StackFit.expand, children: [
                CustomPaint(
                  painter: Ressam3B(h.sahne, _yon, '',
                      egimDer: egim,
                      abarti: _abarti,
                      uzaklik: uzak,
                      tekKatman: true,
                      ekCizim: (c, boyut, yansit, zOf) => _etiketler(c, boyut, yansit, zOf, h)),
                ),
                Positioned(
                  left: 10,
                  top: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(color: const Color(0xCC0B1020), borderRadius: BorderRadius.circular(9)),
                    child: Text(
                        _abarti == 1 ? 'Yükseklik gerçek ölçüde' : 'Yükseklik ${_abarti.round()} kat abartılı',
                        style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
      const Padding(
        padding: EdgeInsets.only(top: 5),
        child: Text('Sağa sola kaydır: çevir',
            style: TextStyle(color: Color(0xFF9AA3C7), fontSize: 12, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(height: 4),
      Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (var i = 0; i < _gorunumler.length; i++)
          ChoiceChip(
            label: Text(_gorunumler[i].$1, style: const TextStyle(fontWeight: FontWeight.w900)),
            selected: _gorunum == i,
            onSelected: (_) => setState(() => _gorunum = i),
          ),
        ChoiceChip(
          label: Text(_abarti == 1 ? 'Gerçek' : '${_abarti.round()}x', style: const TextStyle(fontWeight: FontWeight.w900)),
          selected: _abarti != 1,
          onSelected: (_) => setState(() => _abarti = _abarti == 1 ? 3 : 1),
        ),
        IconButton.filled(
          onPressed: _paylas,
          style: IconButton.styleFrom(backgroundColor: const Color(0xFF3D6BFF)),
          icon: const Icon(Icons.ios_share_rounded, color: Colors.white),
        ),
      ]),
    ]);
  }

  /// Etiketler: noktadan yukarı ince bir direk, ucunda koyu kart. Kartlar birbirinin üstüne binmez.
  void _etiketler(Canvas c, Size boyut, Offset? Function(double, double, double) yansit,
      double Function(double, double) zOf, _Hazir h) {
    final kartlar = <Rect>[];
    final noktalar = <(Offset, KonumYeri?)>[];
    Offset? nokta(LatLng ll) {
      final p = h.yerel.p(ll);
      return yansit(p.x, p.y, zOf(p.x, p.y) + 2);
    }

    final tarla = nokta(widget.merkez);
    for (final y in widget.yerler) {
      final p = nokta(y.konum);
      if (p == null || p.dx < 4 || p.dx > boyut.width - 4 || p.dy < 4 || p.dy > boyut.height - 4) continue;
      noktalar.add((p, y));
    }
    if (tarla != null) noktalar.insert(0, (tarla, null));
    // önce noktaların kendisi kartlara engel sayılır
    final engeller = [for (final (p, _) in noktalar) Rect.fromCircle(center: p, radius: 8)];
    // yakındakiler önce yerleşsin (ekranın altı = kameraya yakın)
    noktalar.sort((a, b) => b.$1.dy.compareTo(a.$1.dy));
    TextPainter tp(String t, double boy, Color r) => TextPainter(
        text: TextSpan(text: t, style: TextStyle(color: r, fontSize: boy, fontWeight: FontWeight.w900, height: 1.15)),
        textDirection: TextDirection.ltr)
      ..layout(maxWidth: 170);
    for (final (p, y) in noktalar) {
      final tarlaMi = y == null;
      final a = tp(tarlaMi ? 'TARLA' : y.ad, tarlaMi ? 13 : 12.5, tarlaMi ? const Color(0xFF1A1200) : Colors.white);
      final b = tarlaMi ? null : tp(y.alt, 10.5, const Color(0xFFC3CAEE));
      final kw = math.max(a.width, b?.width ?? 0) + 16, kh = a.height + (b?.height ?? 0) + 9;
      Rect? sec;
      for (final yuk in const [30.0, 52.0, 76.0, 100.0, 126.0]) {
        for (final yan in const [0.0, -0.6, 0.6, -1.1, 1.1]) {
          var r = Rect.fromLTWH(p.dx - kw / 2 + yan * kw, p.dy - yuk - kh, kw, kh);
          if (r.top < 4) r = r.translate(0, 4 - r.top);
          if (r.left < 4) r = r.translate(4 - r.left, 0);
          if (r.right > boyut.width - 4) r = r.translate(boyut.width - 4 - r.right, 0);
          if (r.bottom > p.dy - 10) continue;
          if (kartlar.any((k) => k.inflate(3).overlaps(r)) || engeller.any((k) => k.overlaps(r))) continue;
          sec = r;
          break;
        }
        if (sec != null) break;
      }
      // yukarıda yer yoksa aşağı
      sec ??= () {
        for (final asagi in const [16.0, 40.0, 64.0]) {
          final r = Rect.fromLTWH((p.dx - kw / 2).clamp(4.0, boyut.width - kw - 4), p.dy + asagi, kw, kh);
          if (r.bottom < boyut.height - 4 && !kartlar.any((k) => k.inflate(3).overlaps(r))) return r;
        }
        return Rect.fromLTWH((p.dx - kw / 2).clamp(4.0, boyut.width - kw - 4), math.max(4.0, p.dy - 30 - kh), kw, kh);
      }();
      kartlar.add(sec);
      final renk = tarlaMi ? const Color(0xFFFFD23F) : y.renk;
      final uc = Offset(p.dx.clamp(sec.left + 8, sec.right - 8), sec.bottom < p.dy ? sec.bottom : sec.top);
      // direk: koyu gölgeli beyaz çizgi (fotoğrafta kaybolmasın)
      c.drawLine(p, uc, Paint()
        ..color = const Color(0xAA000000)
        ..strokeWidth = 4);
      c.drawLine(p, uc, Paint()
        ..color = Colors.white
        ..strokeWidth = 1.8);
      c.drawCircle(p, 6.5, Paint()..color = const Color(0xFF0B1020));
      c.drawCircle(p, 4.5, Paint()..color = renk);
      final rr = RRect.fromRectAndRadius(sec, const Radius.circular(9));
      c.drawRRect(rr.shift(const Offset(0, 2)), Paint()..color = const Color(0x66000000));
      c.drawRRect(rr, Paint()..color = tarlaMi ? const Color(0xFFFFD23F) : const Color(0xF20B1020));
      if (!tarlaMi) {
        c.drawRRect(
            rr,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6
              ..color = renk);
      }
      a.paint(c, Offset(sec.left + (sec.width - a.width) / 2, sec.top + 4));
      b?.paint(c, Offset(sec.left + (sec.width - b.width) / 2, sec.top + 4 + a.height));
    }
  }
}
