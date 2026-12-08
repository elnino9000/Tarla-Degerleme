// Havadan (drone bakışı) 3B görünüm: gerçek uydu görüntüsü (Esri) gerçek yükseklik verisinin
// (EU-DEM / SRTM, OpenTopoData) üzerine serilir. Yakın çevre yüksek çözünürlükte, uzak çevre
// ufka kadar daha düşük çözünürlükte çizilir; gökyüzü ve hava pusu eklenir. Yükseklik abartısı
// yalnızca kullanıcı seçerse uygulanır ve görüntünün üstüne yazılır; arazi uydurulmaz.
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

/// Bir çözünürlük katmanı: kare alan, uydu dokusu ve yükseklik ızgarası.
class Katman3B {
  final ui.Image doku;
  final int n;
  final double yari;
  final List<double> z; // tabana göre yükseklik (m), satır satır güneyden kuzeye
  final Offset Function(XY) dk; // yerel nokta → doku pikseli
  Katman3B(this.doku, this.n, this.yari, this.z, this.dk);

  double yukseklik(double x, double y) {
    final s = 2 * yari / (n - 1);
    final fx = ((x + yari) / s).clamp(0.0, n - 1.0001);
    final fy = ((y + yari) / s).clamp(0.0, n - 1.0001);
    final i = fx.floor(), j = fy.floor();
    final tx = fx - i, ty = fy - j;
    double v(int a, int b) => z[b * n + a];
    final alt = v(i, j) * (1 - tx) + v(i + 1, j) * tx;
    final ust = v(i, j + 1) * (1 - tx) + v(i + 1, j + 1) * tx;
    return alt * (1 - ty) + ust * ty;
  }
}

class Sahne3B {
  final Katman3B uzak, yakin;
  final List<List<XY>> parsel;
  final String kaynak;
  final bool duz;
  final double boy; // parselin merkezden en uzak noktası (m)
  double? parselFark;
  Sahne3B(this.uzak, this.yakin, this.parsel, this.kaynak, this.duz, this.boy) {
    if (!duz && parsel.isNotEmpty) {
      double a = 1e9, b = -1e9;
      for (final p in parsel.first) {
        final h = yukseklik(p.x, p.y);
        a = math.min(a, h);
        b = math.max(b, h);
      }
      parselFark = b - a;
    }
  }

  double yukseklik(double x, double y) {
    final s = yakin.yari * 0.97;
    if (x.abs() < s && y.abs() < s) return yakin.yukseklik(x, y);
    return uzak.yukseklik(x, y);
  }
}

class Gorunum3B {
  static double _px(double lon, int z) => (lon + 180) / 360 * 256 * math.pow(2, z);
  static double _py(double lat, int z) {
    final r = lat * math.pi / 180;
    return (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * 256 * math.pow(2, z);
  }

  static Future<ui.Image> resim(Uint8List b) => _resim(b);
  static double px(double lon, int z) => _px(lon, z);
  static double py(double lat, int z) => _py(lat, z);
  static Future<ui.Image> _resim(Uint8List b) async {
    final c = await ui.instantiateImageCodec(b);
    return (await c.getNextFrame()).image;
  }

  /// Kare alanın uydu dokusu (Esri karoları birleştirilir).
  static Future<(ui.Image, Offset Function(XY))> _doku(Yerel y, double yari, double hedefPx, int enCokZ) async {
    final mpp = 2 * yari / hedefPx;
    final cosL = math.cos(y.lat0 * math.pi / 180);
    final z = (math.log(156543.03 * cosL / mpp) / math.ln2).floor().clamp(12, enCokZ);
    final sw = y.geri(XY(-yari, -yari)), ne = y.geri(XY(yari, yari));
    final x0 = _px(sw.longitude, z), x1 = _px(ne.longitude, z);
    final y0 = _py(ne.latitude, z), y1 = _py(sw.latitude, z);
    final tx0 = (x0 / 256).floor(), tx1 = (x1 / 256).floor();
    final ty0 = (y0 / 256).floor(), ty1 = (y1 / 256).floor();
    final w = (x1 - x0).ceil(), h = (y1 - y0).ceil();
    final kayit = ui.PictureRecorder();
    final tuval = Canvas(kayit);
    tuval.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFF4A5A3A));
    final isler = <Future<void>>[];
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        isler.add(() async {
          try {
            final r = await http
                .get(Uri.parse(
                    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/$z/$ty/$tx'))
                .timeout(const Duration(seconds: 20));
            if (r.statusCode != 200) return;
            final img = await _resim(r.bodyBytes);
            tuval.drawImage(img, Offset(tx * 256 - x0, ty * 256 - y0), Paint()..filterQuality = FilterQuality.medium);
          } catch (_) {}
        }());
      }
    }
    await Future.wait(isler);
    final doku = await kayit.endRecording().toImage(w, h);
    Offset dk(XY p) {
      final ll = y.geri(p);
      return Offset(_px(ll.longitude, z) - x0, _py(ll.latitude, z) - y0);
    }

    return (doku, dk);
  }

  static List<LatLng> _izgara(Yerel y, double yari, int n) => [
        for (var j = 0; j < n; j++)
          for (var i = 0; i < n; i++) y.geri(XY(-yari + 2 * yari * i / (n - 1), -yari + 2 * yari * j / (n - 1)))
      ];

  static Future<Sahne3B> hazirla(List<List<LatLng>> halka, {void Function(String)? durum}) async {
    final tum = halka.expand((e) => e).toList();
    double minA = 90, maxA = -90, minO = 180, maxO = -180;
    for (final p in tum) {
      minA = math.min(minA, p.latitude);
      maxA = math.max(maxA, p.latitude);
      minO = math.min(minO, p.longitude);
      maxO = math.max(maxO, p.longitude);
    }
    final y = Yerel((minA + maxA) / 2, (minO + maxO) / 2);
    final parsel = halka.map((h) => h.map(y.p).toList()).toList();
    var boy = 0.0;
    for (final p in parsel.expand((e) => e)) {
      boy = math.max(boy, math.sqrt(p.x * p.x + p.y * p.y));
    }
    final yakinYari = (boy * 4.0).clamp(400.0, 900.0); // ön plan da net çizilsin
    const uzakYari = 2600.0;

    durum?.call('Uydu görüntüsü indiriliyor...');
    final dokular = await Future.wait([
      _doku(y, uzakYari, 1400, 16),
      _doku(y, yakinYari, 2600, 18),
    ]);

    durum?.call('Yükseklik verisi alınıyor...');
    const nU = 23, nY = 25;
    var zU = List<double>.filled(nU * nU, 0), zY = List<double>.filled(nY * nY, 0);
    var kaynak = '';
    var duz = false;
    try {
      final (ham, k) = await Analiz.yukseklikler([..._izgara(y, uzakYari, nU), ..._izgara(y, yakinYari, nY)], null);
      final dolu = ham.whereType<double>().toList();
      if (dolu.length < ham.length * 0.9) throw 'eksik';
      final ort = dolu.reduce((a, b) => a + b) / dolu.length;
      final enAz = dolu.reduce(math.min);
      final tumZ = [for (final v in ham) (v ?? ort) - enAz];
      zU = tumZ.sublist(0, nU * nU);
      zY = tumZ.sublist(nU * nU);
      kaynak = k;
    } catch (_) {
      duz = true;
      kaynak = 'yükseklik verisi alınamadı, düz gösteriliyor';
    }
    return Sahne3B(
      Katman3B(dokular[0].$1, nU, uzakYari, zU, dokular[0].$2),
      Katman3B(dokular[1].$1, nY, yakinYari, zY, dokular[1].$2),
      parsel,
      kaynak,
      duz,
      boy,
    );
  }
}

class Ressam3B extends CustomPainter {
  final Sahne3B s;
  final double yon; // kameranın baktığı yön (radyan, 0 = kuzeye)
  final String etiket; // boşsa parsel iğnesi çizilmez
  final double egimDer; // kamera eğimi (derece)
  final double abarti; // yükseklik abartısı (1 = gerçek)
  final double uzaklik; // kamera uzaklığı çarpanı (parsel boyuna göre)
  final bool tekKatman; // geniş alan görünümü: tek katman, ufuk pusu yok
  /// En sonda çizilecek ek katman (etiketler): yansıtma işlevi ve arazi yüksekliği verilir.
  final void Function(Canvas c, Size boyut, Offset? Function(double x, double y, double z) yansit,
      double Function(double x, double y) zOf)? ekCizim;
  Ressam3B(this.s, this.yon, this.etiket,
      {this.egimDer = 30,
      this.abarti = 1,
      this.uzaklik = 4.2,
      this.tekKatman = false,
      this.ekCizim,
      this.odak = 1,
      this.hedefY = 0.6,
      this.izgara = 96});
  final double odak; // odak uzaklığı çarpanı (büyük = dar açı, eşölçülüye yakın görünüm)
  final double hedefY; // hedef noktanın ekrandaki yüksekliği (0–1)
  final int izgara; // tek katman çiziminde ızgara sıklığı

  @override
  void paint(Canvas c, Size boyut) {
    final W = boyut.width, H = boyut.height;
    final egim = egimDer * math.pi / 180;
    double zOf(double x, double y) => s.yukseklik(x, y) * abarti;
    final hedefZ = zOf(0, 0);
    final D = math.max(s.boy * uzaklik, 160.0);
    final cx = -math.sin(yon) * D * math.cos(egim);
    final cy = -math.cos(yon) * D * math.cos(egim);
    final cz = hedefZ + D * math.sin(egim);
    var fx = -cx, fy = -cy, fz = hedefZ - cz;
    final fl = math.sqrt(fx * fx + fy * fy + fz * fz);
    fx /= fl;
    fy /= fl;
    fz /= fl;
    var rx = fy, ry = -fx;
    final rl = math.sqrt(rx * rx + ry * ry);
    rx /= rl;
    ry /= rl;
    final ux = ry * fz, uy = -rx * fz, uz = rx * fy - ry * fx;
    final F = W * odak;
    final merkezY = H * hedefY;
    Offset? yansit(double x, double y, double z) {
      final dx = x - cx, dy = y - cy, dz = z - cz;
      final derin = dx * fx + dy * fy + dz * fz;
      if (derin < 2) return null;
      return Offset(W / 2 + F * (dx * rx + dy * ry) / derin, merkezY - F * (dx * ux + dy * uy + dz * uz) / derin);
    }

    double derinlik(double x, double y, double z) => (x - cx) * fx + (y - cy) * fy + (z - cz) * fz;

    // ufuk çizgisi (yatay ileri yön)
    final hx = fx / math.sqrt(fx * fx + fy * fy), hy = fy / math.sqrt(fx * fx + fy * fy);
    final ufukY = merkezY - F * (hx * ux + hy * uy) / (hx * fx + hy * fy);

    // gökyüzü
    const gokUst = Color(0xFF3F74C4), gokAlt = Color(0xFFCFE0EE), pus = Color(0xFFD9E4EC);
    c.drawRect(
        Offset.zero & boyut,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, math.max(ufukY, 1)), [gokUst, gokAlt]));
    c.drawCircle(
        Offset(W * 0.78, ufukY - H * 0.05),
        W * 0.45,
        Paint()
          ..shader = ui.Gradient.radial(Offset(W * 0.78, ufukY - H * 0.05), W * 0.45,
              [const Color(0x66FFF3D6), const Color(0x00FFF3D6)]));

    final lx = -0.5, ly = 0.5, lz = 0.7071; // güneş: kuzeybatı, 45°

    void katmanCiz(Katman3B k, int m, {double kenarPayi = 0}) {
      final yari = k.yari - kenarPayi;
      final adim = 2 * yari / (m - 1);
      final pts = <XY>[], ek = <Offset?>[], zs = <double>[];
      for (var j = 0; j < m; j++) {
        for (var i = 0; i < m; i++) {
          final x = -yari + adim * i, y = -yari + adim * j;
          final z = zOf(x, y);
          pts.add(XY(x, y));
          zs.add(z);
          ek.add(yansit(x, y, z));
        }
      }
      final renk = <Color>[];
      for (var j = 0; j < m; j++) {
        for (var i = 0; i < m; i++) {
          final zl = zs[j * m + math.max(i - 1, 0)], zr = zs[j * m + math.min(i + 1, m - 1)];
          final zd = zs[math.max(j - 1, 0) * m + i], zu = zs[math.min(j + 1, m - 1) * m + i];
          final gx = (zr - zl) / (2 * adim), gy = (zu - zd) / (2 * adim);
          final isik = (-gx * lx - gy * ly + lz) / math.sqrt(gx * gx + gy * gy + 1);
          final v = (0.70 + 0.30 * (isik / 0.7071)).clamp(0.5, 1.0);
          final b = (v * 255).round();
          renk.add(Color.fromARGB(255, b, b, b));
        }
      }
      final hucre = <(double, int)>[];
      for (var j = 0; j < m - 1; j++) {
        for (var i = 0; i < m - 1; i++) {
          final kk = j * m + i;
          hucre.add((derinlik(pts[kk].x + adim / 2, pts[kk].y + adim / 2, zs[kk]), kk));
        }
      }
      hucre.sort((a, b) => b.$1.compareTo(a.$1));
      final dkl = [for (final p in pts) k.dk(p)];
      final konum = <Offset>[], tex = <Offset>[], rk = <Color>[];
      for (final h in hucre) {
        final a = h.$2, b = a + 1, cc = a + m, d = cc + 1;
        final pa = ek[a], pb = ek[b], pc = ek[cc], pd = ek[d];
        if (pa == null || pb == null || pc == null || pd == null) continue;
        konum.addAll([pa, pb, pd, pa, pd, pc]);
        tex.addAll([dkl[a], dkl[b], dkl[d], dkl[a], dkl[d], dkl[cc]]);
        rk.addAll([renk[a], renk[b], renk[d], renk[a], renk[d], renk[cc]]);
      }
      c.drawVertices(
          ui.Vertices(ui.VertexMode.triangles, konum, textureCoordinates: tex, colors: rk),
          BlendMode.modulate,
          Paint()
            ..shader = ImageShader(k.doku, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage)
            ..filterQuality = FilterQuality.medium);
    }

    if (tekKatman) {
      katmanCiz(s.uzak, izgara);
    } else {
      katmanCiz(s.uzak, 72);
    // uzak arazinin bittiği kenarı ve ufku saran hava pusu
    final pusBas = math.max(0.0, ufukY - H * 0.02), pusSon = ufukY + H * 0.22;
    c.drawRect(
        Rect.fromLTRB(0, 0, W, pusSon),
        Paint()
          ..shader = ui.Gradient.linear(Offset(0, pusBas), Offset(0, pusSon),
              [pus, pus.withValues(alpha: 0.55), pus.withValues(alpha: 0)], [0, 0.35, 1]));
    c.drawRect(
        Rect.fromLTRB(0, 0, W, pusBas),
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, math.max(pusBas, 1)), [gokUst, gokAlt]));
    katmanCiz(s.yakin, 64, kenarPayi: 1);
    }

    // parsel sınırı
    Offset? enUstNokta;
    var enUst = double.infinity;
    for (final halka in s.parsel) {
      final yol = Path();
      var ilk = true;
      final l = [...halka, halka.first];
      for (var k = 0; k + 1 < l.length; k++) {
        final a = l[k], b = l[k + 1];
        for (var t = 0; t < 8; t++) {
          final x = a.x + (b.x - a.x) * t / 8, y = a.y + (b.y - a.y) * t / 8;
          final q = yansit(x, y, zOf(x, y) + 0.6);
          if (q == null) continue;
          if (ilk) {
            yol.moveTo(q.dx, q.dy);
            ilk = false;
          } else {
            yol.lineTo(q.dx, q.dy);
          }
          if (q.dy < enUst) {
            enUst = q.dy;
            enUstNokta = q;
          }
        }
      }
      yol.close();
      c.drawPath(yol, Paint()..color = const Color(0x38FFD23F));
      c.drawPath(
          yol,
          Paint()
            ..color = const Color(0x99FFD23F)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 8
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
      c.drawPath(
          yol,
          Paint()
            ..color = const Color(0xFFFFD23F)
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 2.6);
    }

    final mp = s.parsel.isEmpty ? null : s.parsel.first;
    if (etiket.isNotEmpty && mp != null && enUstNokta != null) {
      var px = 0.0, py = 0.0;
      for (final p in mp) {
        px += p.x;
        py += p.y;
      }
      px /= mp.length;
      py /= mp.length;
      final dip = yansit(px, py, zOf(px, py) + 0.6) ?? enUstNokta;
      final tepe = Offset(dip.dx, math.max(60, math.min(enUst, dip.dy) - 48));
      c.drawLine(dip, tepe, Paint()
        ..color = Colors.white
        ..strokeWidth = 2.2);
      c.drawCircle(dip, 4.5, Paint()..color = const Color(0xFFFFD23F));
      final tp = TextPainter(
          text: TextSpan(
              text: etiket,
              style: const TextStyle(color: Color(0xFF1A1200), fontSize: 14, fontWeight: FontWeight.w900)),
          textDirection: TextDirection.ltr)
        ..layout();
      final r = RRect.fromRectAndRadius(
          Rect.fromCenter(center: tepe.translate(0, -13), width: tp.width + 20, height: tp.height + 10),
          const Radius.circular(11));
      c.drawRRect(r.shift(const Offset(0, 3)), Paint()..color = const Color(0x55000000));
      c.drawRRect(r, Paint()..color = const Color(0xFFFFD23F));
      tp.paint(c, Offset(r.left + 10, r.top + 5));
    }

    // kenar kararması (objektif etkisi)
    c.drawRect(
        Offset.zero & boyut,
        Paint()
          ..shader = ui.Gradient.radial(Offset(W / 2, H / 2), math.max(W, H) * 0.75,
              [const Color(0x00000000), const Color(0x55000000)], [0.6, 1]));

    // kuzey oku
    final ku = Offset(W - 30, 30);
    final kd = Offset(math.sin(-yon), -math.cos(-yon));
    c.drawCircle(ku, 15, Paint()..color = const Color(0x88000000));
    final ok = Path()
      ..moveTo(ku.dx + kd.dx * 11, ku.dy + kd.dy * 11)
      ..lineTo(ku.dx - kd.dy * 5 - kd.dx * 6, ku.dy + kd.dx * 5 - kd.dy * 6)
      ..lineTo(ku.dx + kd.dy * 5 - kd.dx * 6, ku.dy - kd.dx * 5 - kd.dy * 6)
      ..close();
    c.drawPath(ok, Paint()..color = const Color(0xFFFF5A5A));
    ekCizim?.call(c, boyut, yansit, zOf);
  }

  @override
  bool shouldRepaint(Ressam3B o) =>
      o.yon != yon || o.s != s || o.egimDer != egimDer || o.abarti != abarti || o.uzaklik != uzaklik;
}

/// Sonuç sayfasındaki kart: düğmeye basınca görünüm hazırlanır (sorgu süresine eklenmez),
/// parmakla sağa sola çevrilir, resim olarak paylaşılır.
class HavadanGorunum extends StatefulWidget {
  final List<List<LatLng>> halka;
  final String etiket;
  final String baslik;
  final double? egimYuzde; // uygulamanın ölçtüğü parsel eğimi (%)
  final String? baki; // arazinin indiği yön
  final bool egimTahmini;
  final double? fark; // parselin en yüksek ve en alçak noktası arasındaki yükseklik farkı (m)
  final double? uzunluk; // bu iki nokta arasındaki yatay mesafe (m)
  const HavadanGorunum(
      {super.key,
      required this.halka,
      required this.etiket,
      required this.baslik,
      this.egimYuzde,
      this.baki,
      this.egimTahmini = false,
      this.fark,
      this.uzunluk});
  @override
  State<HavadanGorunum> createState() => _HavadanGorunumState();
}

class _HavadanGorunumState extends State<HavadanGorunum> {
  Sahne3B? _s;
  String? _durum, _hata;
  bool _hazirlaniyor = false;
  double _yon = 0;
  double _egim = 30;
  double _abarti = 1; // varsayılan gerçek ölçü: abartı eğimi olduğundan dik gösterir
  final _sinir = GlobalKey();
  final _kesitSinir = GlobalKey();

  Future<void> _hazirla() async {
    setState(() {
      _hazirlaniyor = true;
      _hata = null;
    });
    try {
      final s = await Gorunum3B.hazirla(widget.halka, durum: (d) {
        if (mounted) setState(() => _durum = d);
      });
      if (mounted) setState(() => _s = s);
    } catch (e) {
      if (mounted) setState(() => _hata = 'Görünüm hazırlanamadı: $e');
    } finally {
      if (mounted) setState(() => _hazirlaniyor = false);
    }
  }

  /// 3B görünüm ve altındaki eğim kesiti (insanlı çizim) tek görselde paylaşılır.
  Future<void> _paylas() async {
    try {
      Future<ui.Image> yakala(GlobalKey k) =>
          (k.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage(pixelRatio: 3);
      final ust = await yakala(_sinir);
      final alt = _kesitSinir.currentContext == null ? null : await yakala(_kesitSinir);
      const pay = 36.0, ara = 30.0;
      final g = math.max(ust.width, alt?.width ?? 0).toDouble();
      final y = pay * 2 + ust.height + (alt == null ? 0 : ara + alt.height);
      final kayit = ui.PictureRecorder();
      final c = Canvas(kayit);
      c.drawRect(Rect.fromLTWH(0, 0, g + pay * 2, y), Paint()..color = const Color(0xFF05070F));
      c.drawImage(ust, Offset(pay + (g - ust.width) / 2, pay), Paint());
      if (alt != null) c.drawImage(alt, Offset(pay + (g - alt.width) / 2, pay + ust.height + ara), Paint());
      final resim = await kayit.endRecording().toImage((g + pay * 2).round(), y.round());
      final veri = await resim.toByteData(format: ui.ImageByteFormat.png);
      if (veri == null) throw 'görsel oluşturulamadı';
      final klasor = await getTemporaryDirectory();
      final dosya = File('${klasor.path}/havadan_${DateTime.now().millisecondsSinceEpoch}.png');
      await dosya.writeAsBytes(veri.buffer.asUint8List(), flush: true);
      await Share.shareXFiles([XFile(dosya.path, mimeType: 'image/png')]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Paylaşılamadı: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null) {
      return Material(
        color: const Color(0xFF12162A),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: _hazirlaniyor ? null : _hazirla,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: const LinearGradient(colors: [Color(0xFF5BC0FF), Color(0xFF3D6BFF)]),
                ),
                child: _hazirlaniyor
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white))
                    : const Icon(Icons.flight_rounded, color: Colors.white, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Havadan 3B görünüm',
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
                  Text(
                      _hata ??
                          (_hazirlaniyor
                              ? (_durum ?? 'Hazırlanıyor...')
                              : 'Uydu görüntüsü + gerçek arazi yükseltisi, drone bakışı'),
                      style: TextStyle(
                          color: _hata != null ? const Color(0xFFFF6B6B) : const Color(0xFF9AA3C7),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700)),
                ]),
              ),
            ]),
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GestureDetector(
        onPanUpdate: (d) => setState(() {
          _yon -= d.delta.dx * 0.01;
          _egim = (_egim + d.delta.dy * 0.25).clamp(12.0, 75.0);
        }),
        child: RepaintBoundary(
          key: _sinir,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: AspectRatio(
              aspectRatio: 4 / 5,
              child: Stack(fit: StackFit.expand, children: [
                CustomPaint(painter: Ressam3B(s, _yon, widget.etiket, egimDer: _egim, abarti: _abarti)),
                Positioned(
                  left: 12,
                  top: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(10)),
                    child: Text(
                        [
                          if (s.parselFark != null) 'Parsel içi yükseklik farkı ≈ ${s.parselFark!.round()} m',
                          _abarti == 1 ? 'Yükseklik gerçek ölçüde' : 'Yükseklik ${_abarti == 1.5 ? '1,5' : _abarti.round()} kat abartılı',
                        ].join('\n'),
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 40, 16, 12),
                    decoration: const BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x00000000), Color(0xCC000000)])),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(widget.baslik,
                          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 4),
                      Text('Uydu: Esri World Imagery · Yükseklik: ${s.kaynak}',
                          style: const TextStyle(color: Color(0xDDFFFFFF), fontSize: 10.5, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
      const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text('Sağa sola kaydır: çevir · yukarı aşağı kaydır: eğim açısı',
            style: TextStyle(color: Color(0xFF9AA3C7), fontSize: 12.5, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(height: 6),
      Row(children: [
        for (final a in const [1.0, 1.5, 3.0])
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              label: Text(a == 1 ? 'Gerçek' : '${a == 1.5 ? '1,5' : a.round()}x', style: const TextStyle(fontWeight: FontWeight.w900)),
              selected: _abarti == a,
              onSelected: (_) => setState(() => _abarti = a),
            ),
          ),
        const Spacer(),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF3D6BFF)),
          onPressed: _paylas,
          icon: const Icon(Icons.ios_share_rounded),
          label: const Text('Paylaş', style: TextStyle(fontWeight: FontWeight.w900)),
        ),
      ]),
      if (widget.egimYuzde != null) ...[
        const SizedBox(height: 12),
        RepaintBoundary(
          key: _kesitSinir,
          child: EgimKesiti(
              yuzde: widget.egimYuzde!,
              baki: widget.baki,
              tahmini: widget.egimTahmini,
              fark: widget.fark,
              uzunluk: widget.uzunluk),
        ),
      ],
    ]);
  }
}

/// Eğimi en bilgisiz kişinin bile anlayacağı yan kesit: gerçek oranda (yatay ve dikey aynı ölçek)
/// 10 metrelik yamaç, üstünde gerçek boyda (1,75 m) bir insan ve 10 m'de ne kadar yükseldiği.
String egimSinifi(double y) => y < 3
    ? 'Düz'
    : y < 6
        ? 'Hafif eğimli'
        : y < 12
            ? 'Orta eğimli'
            : y < 20
                ? 'Eğimli'
                : y < 35
                    ? 'Dik'
                    : 'Çok dik';

Color egimSinifRengi(double y) =>
    y < 6 ? const Color(0xFF2EE6A6) : (y < 12 ? const Color(0xFFFFB84D) : (y < 20 ? const Color(0xFFFF8A4D) : const Color(0xFFFF5C6C)));

class EgimKesiti extends StatelessWidget {
  final double yuzde;
  final String? baki;
  final bool tahmini;
  final double? fark, uzunluk;
  const EgimKesiti({super.key, required this.yuzde, this.baki, this.tahmini = false, this.fark, this.uzunluk});

  @override
  Widget build(BuildContext context) {
    final renk = egimSinifRengi(yuzde);
    final yukselis = yuzde / 10; // 10 m'de kaç metre
    final derece = math.atan(yuzde / 100) * 180 / math.pi;
    String m(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
    final insanKati = yukselis / 1.75;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: const Color(0xFF12162A), borderRadius: BorderRadius.circular(22)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('%${yuzde.round()}',
              style: TextStyle(color: renk, fontSize: 34, fontWeight: FontWeight.w900, height: 1)),
          const SizedBox(width: 10),
          Expanded(
            child: Text('${egimSinifi(yuzde)}${tahmini ? ' (tahmini)' : ''}',
                style: TextStyle(color: renk, fontSize: 20, fontWeight: FontWeight.w900)),
          ),
          Text('≈ ${derece.round()}°',
              style: const TextStyle(color: Color(0xFF9AA3C7), fontSize: 15, fontWeight: FontWeight.w800)),
        ]),
        const SizedBox(height: 10),
        LayoutBuilder(builder: (context, k) {
          final g = k.maxWidth;
          final olcek = (g - 70) / 10; // 1 m kaç piksel
          final yuk = math.max(150.0, yukselis * olcek + 1.75 * olcek + 46);
          return SizedBox(
            width: g,
            height: yuk,
            child: CustomPaint(painter: _KesitRessami(yuzde, olcek, renk)),
          );
        }),
        const SizedBox(height: 8),
        Text(
            yuzde < 1
                ? 'Arazi düz: yürürken yükselme yok denecek kadar az.'
                : '10 metre yürüdüğünde ${m(yukselis)} metre yükselirsin'
                    '${insanKati >= 0.5 ? ' (yaklaşık ${insanKati >= 1.5 ? '${insanKati.round()} insan boyu' : 'bir insan boyu'})' : ''}.',
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800, height: 1.25)),
        if (baki != null && baki != 'düz')
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Arazi $baki yönüne doğru iniyor.',
                style: const TextStyle(color: Color(0xFF9AA3C7), fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        if (fark != null && uzunluk != null && uzunluk! >= 5) ...[
          const SizedBox(height: 16),
          const Text('TARLANIN TAMAMI · GERÇEK ORANDA',
              style: TextStyle(color: Color(0xFF9AA3C7), fontSize: 12.5, fontWeight: FontWeight.w900, letterSpacing: 1)),
          const SizedBox(height: 8),
          LayoutBuilder(builder: (context, k) {
            final g = k.maxWidth;
            final olcek = (g - 40) / uzunluk!;
            final yuk = math.max(80.0, fark! * olcek + 1.75 * olcek + 44);
            return SizedBox(
                width: g, height: yuk, child: CustomPaint(painter: _KesitRessami(yuzde, olcek, renk, tamUzunluk: uzunluk, tamFark: fark)));
          }),
          const SizedBox(height: 8),
          Text(
              'En alçak köşeden en yüksek köşeye ${uzunluk!.round()} m yürürsün, '
              '${fark! < 0.5 ? 'yükseklik neredeyse hiç değişmez' : '${m(fark!)} m yükselirsin'}'
              '${fark! / 1.75 >= 0.5 ? ' (yaklaşık ${fark! / 1.75 >= 1.5 ? '${(fark! / 1.75).round()} insan boyu' : 'bir insan boyu'})' : ''}.',
              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800, height: 1.25)),
        ],
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Çizimler gerçek oranda: yükseklik abartılmadı, insan 1,75 m boyunda. '
              'Yükseklik: uygulamanın eğim ölçümü (sayısal yükseklik modeli).',
              style: TextStyle(color: Color(0xFF6F78A8), fontSize: 11.5, fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}

class _KesitRessami extends CustomPainter {
  final double yuzde, olcek;
  final Color renk;
  final double? tamUzunluk, tamFark; // doluysa tarlanın tamamı çizilir
  _KesitRessami(this.yuzde, this.olcek, this.renk, {this.tamUzunluk, this.tamFark});

  @override
  void paint(Canvas c, Size s) {
    const solPay = 14.0;
    final tabanY = s.height - 22; // 0 m yüksekliği
    Offset p(double x, double z) => Offset(solPay + x * olcek, tabanY - z * olcek);
    final L = tamUzunluk ?? 10.0;
    final egim = tamUzunluk != null ? (tamFark ?? 0) / L : yuzde / 100;

    // gökyüzü
    c.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(14)),
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF2B4C86), Color(0xFF1A2440)])
              .createShader(Offset.zero & s));
    // toprak (yamaç)
    final toprak = Path()
      ..moveTo(0, tabanY)
      ..lineTo(p(0, 0).dx, p(0, 0).dy)
      ..lineTo(p(L, L * egim).dx, p(L, L * egim).dy)
      ..lineTo(s.width, p(L, L * egim).dy)
      ..lineTo(s.width, s.height)
      ..lineTo(0, s.height)
      ..close();
    c.save();
    c.clipRRect(RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(14)));
    c.drawPath(
        toprak,
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF6B4E2E), Color(0xFF3B2A18)])
              .createShader(Offset.zero & s));
    // çimen çizgisi
    c.drawLine(p(0, 0), p(L, L * egim),
        Paint()
          ..color = const Color(0xFF5DBB4A)
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round);
    c.restore();

    // yatay seviye (kesikli) ve yükseliş oku
    final duz = Paint()
      ..color = const Color(0xCCFFFFFF)
      ..strokeWidth = 1.6;
    for (var x = 0.0; x < L; x += L * 0.06) {
      c.drawLine(p(x, 0), p(math.min(x + L * 0.035, L), 0), duz);
    }
    if (L * egim >= 0.1) {
      final ok = Paint()
        ..color = renk
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      final a = p(10, 0), b = p(L, L * egim);
      c.drawLine(a, b, ok);
      c.drawLine(b, b + const Offset(-6, 8), ok);
      c.drawLine(b, b + const Offset(6, 8), ok);
      final yaz = '${(L * egim).toStringAsFixed(1).replaceAll('.', ',')} m';
      _yazi(c, yaz, Offset(a.dx - 8, (a.dy + b.dy) / 2 - 10), renk, 15, sagaDayali: true);
    }
    _yazi(c, '${L.round()} m', p(L / 2, 0) + const Offset(-14, 4), Colors.white, 13);

    // insan (1,75 m, gerçek ölçek), yamacın alt tarafında dimdik duruyor
    _insan(c, p(L * 0.22, L * 0.22 * egim), olcek, etiket: tamUzunluk == null);
  }

  void _insan(Canvas c, Offset ayak, double o, {bool etiket = true}) {
    Offset q(double x, double z) => Offset(ayak.dx + x * o, ayak.dy - z * o);
    final govde = Paint()..color = const Color(0xFFF1F3FF);
    final golge = Paint()..color = const Color(0x55000000);
    c.drawOval(Rect.fromCenter(center: ayak + Offset(0.05 * o, 1), width: 0.7 * o, height: 0.12 * o), golge);
    RRect parca(double x0, double z0, double x1, double z1, double r) =>
        RRect.fromRectAndRadius(Rect.fromPoints(q(x0, z0), q(x1, z1)), Radius.circular(r * o));
    // bacaklar
    c.drawRRect(parca(-0.16, 0.02, -0.03, 0.9, 0.06), govde);
    c.drawRRect(parca(0.03, 0.02, 0.16, 0.9, 0.06), govde);
    // ayaklar
    c.drawRRect(parca(-0.17, 0.0, 0.0, 0.07, 0.03), govde);
    c.drawRRect(parca(0.02, 0.0, 0.2, 0.07, 0.03), govde);
    // gövde
    c.drawRRect(parca(-0.2, 0.85, 0.2, 1.46, 0.1), govde);
    // kollar
    c.drawRRect(parca(-0.29, 0.82, -0.2, 1.42, 0.045), govde);
    c.drawRRect(parca(0.2, 0.82, 0.29, 1.42, 0.045), govde);
    // boyun ve baş
    c.drawRRect(parca(-0.05, 1.42, 0.05, 1.52, 0.02), govde);
    c.drawCircle(q(0, 1.63), 0.115 * o, govde);
    // boy etiketi
    if (etiket) _yazi(c, '1,75 m', q(0.35, 1.0), const Color(0xFFDDE2FF), 11.5);
  }

  void _yazi(Canvas c, String t, Offset o, Color r, double boy, {bool sagaDayali = false}) {
    final tp = TextPainter(
        text: TextSpan(
            text: t,
            style: TextStyle(color: r, fontSize: boy, fontWeight: FontWeight.w900, shadows: const [Shadow(blurRadius: 4)])),
        textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(c, sagaDayali ? o - Offset(tp.width, 0) : o);
  }

  @override
  bool shouldRepaint(_KesitRessami o) => o.yuzde != yuzde || o.olcek != olcek || o.tamFark != tamFark;
}
