// Havadan (eğik) 3B görünüm: gerçek uydu görüntüsü (Esri) gerçek yükseklik verisinin
// (EU-DEM / SRTM, OpenTopoData) üzerine serilir; arazi bir maket bloğu gibi gösterilir,
// yamaçlar güneş ışığıyla gölgelenir. Yükseklik abartısı kullanıcı seçerse uygulanır ve
// görüntünün üstüne yazılır; hiçbir şey eklenmez ya da uydurulmaz.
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

class Sahne3B {
  final ui.Image doku;
  final int n; // yükseklik ızgarası n x n
  final double yari; // karenin yarı genişliği (m)
  final List<double> z; // göreli yükseklik (m), satır satır güneyden kuzeye
  final List<List<XY>> parsel;
  final List<Offset> Function(List<XY>) dokuKoord;
  final String kaynak;
  final bool duz;
  double? parselFark; // parsel köşeleri arasındaki yükseklik farkı (m, ızgaradan)
  Sahne3B(this.doku, this.n, this.yari, this.z, this.parsel, this.dokuKoord, this.kaynak, this.duz) {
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

  /// (x, y) noktasında ızgaradan çift doğrusal yükseklik.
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

class Gorunum3B {
  static double _px(double lon, int z) => (lon + 180) / 360 * 256 * math.pow(2, z);
  static double _py(double lat, int z) {
    final r = lat * math.pi / 180;
    return (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * 256 * math.pow(2, z);
  }

  static Future<ui.Image> _resim(Uint8List b) async {
    final c = await ui.instantiateImageCodec(b);
    return (await c.getNextFrame()).image;
  }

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
      boy = math.max(boy, math.max(p.x.abs(), p.y.abs()));
    }
    final yari = (boy * 2.6).clamp(120.0, 600.0);

    // ---- uydu karoları
    durum?.call('Uydu görüntüsü indiriliyor...');
    final mpp = 2 * yari / 1100;
    final cosL = math.cos(y.lat0 * math.pi / 180);
    final z = (math.log(156543.03 * cosL / mpp) / math.ln2).floor().clamp(13, 18);
    final sw = y.geri(XY(-yari, -yari)), ne = y.geri(XY(yari, yari));
    final x0 = _px(sw.longitude, z), x1 = _px(ne.longitude, z);
    final y0 = _py(ne.latitude, z), y1 = _py(sw.latitude, z);
    final tx0 = (x0 / 256).floor(), tx1 = (x1 / 256).floor();
    final ty0 = (y0 / 256).floor(), ty1 = (y1 / 256).floor();
    final w = (x1 - x0).ceil(), h = (y1 - y0).ceil();
    final kayit = ui.PictureRecorder();
    final tuval = Canvas(kayit);
    tuval.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFF2A3326));
    final isler = <Future<void>>[];
    for (var tx = tx0; tx <= tx1; tx++) {
      for (var ty = ty0; ty <= ty1; ty++) {
        isler.add(() async {
          final r = await http
              .get(Uri.parse(
                  'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/$z/$ty/$tx'))
              .timeout(const Duration(seconds: 20));
          if (r.statusCode != 200) return;
          final img = await _resim(r.bodyBytes);
          tuval.drawImage(img, Offset(tx * 256 - x0, ty * 256 - y0), Paint()..filterQuality = FilterQuality.medium);
        }());
      }
    }
    await Future.wait(isler);
    final doku = await kayit.endRecording().toImage(w, h);

    List<Offset> dokuKoord(List<XY> l) => [
          for (final p in l)
            () {
              final ll = y.geri(p);
              return Offset(_px(ll.longitude, z) - x0, _py(ll.latitude, z) - y0);
            }()
        ];

    // ---- yükseklik ızgarası
    durum?.call('Yükseklik verisi alınıyor...');
    const n = 21;
    final noktalar = <LatLng>[
      for (var j = 0; j < n; j++)
        for (var i = 0; i < n; i++) y.geri(XY(-yari + 2 * yari * i / (n - 1), -yari + 2 * yari * j / (n - 1)))
    ];
    var zz = List<double>.filled(n * n, 0);
    var kaynak = '';
    var duz = false;
    try {
      final (ham, k) = await Analiz.yukseklikler(noktalar, null);
      final dolu = ham.whereType<double>().toList();
      if (dolu.length < ham.length * 0.9) throw 'eksik';
      final ort = dolu.reduce((a, b) => a + b) / dolu.length;
      final enAz = dolu.reduce(math.min);
      zz = [for (final v in ham) (v ?? ort) - enAz];
      kaynak = k;
    } catch (_) {
      duz = true;
      kaynak = 'yükseklik verisi alınamadı, düz gösteriliyor';
    }
    return Sahne3B(doku, n, yari, zz, parsel, dokuKoord, kaynak, duz);
  }
}

class Ressam3B extends CustomPainter {
  final Sahne3B s;
  final double yon; // kameranın baktığı yön (radyan, 0 = kuzeye)
  final String etiket; // boşsa parsel iğnesi çizilmez
  final double merkezOran; // eski kullanım için (yerleşim artık otomatik sığdırılır)
  final double egimDer; // kamera eğimi (derece)
  final double abarti; // yükseklik abartısı (1 = gerçek)
  Ressam3B(this.s, this.yon, this.etiket, {this.merkezOran = 0.5, this.egimDer = 40, this.abarti = 1});

  @override
  void paint(Canvas c, Size boyut) {
    final W = boyut.width, H = boyut.height;
    final egim = egimDer * math.pi / 180;
    final yari = s.yari;
    double zOf(double x, double y) => s.yukseklik(x, y) * abarti;
    var zMax = 0.0;
    for (final v in s.z) {
      zMax = math.max(zMax, v * abarti);
    }
    final taban = -math.max(yari * 0.06, zMax * 0.25 + 8);
    final hedefZ = zMax / 2;
    final D = yari * 3.2;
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

    // ham izdüşüm (odak 1), sonra bloğun tamamı ekrana sığdırılır: kırpılma olmaz
    Offset? ham(double x, double y, double z) {
      final dx = x - cx, dy = y - cy, dz = z - cz;
      final derin = dx * fx + dy * fy + dz * fz;
      if (derin < 1) return null;
      return Offset((dx * rx + dy * ry) / derin, -(dx * ux + dy * uy + dz * uz) / derin);
    }

    double derinlik(double x, double y, double z) => (x - cx) * fx + (y - cy) * fy + (z - cz) * fz;

    // sığdırma: kenar boyunca yüzey ve taban noktaları
    double minX = 1e9, maxX = -1e9, minY = 1e9, maxY = -1e9;
    void kat(Offset? o) {
      if (o == null) return;
      minX = math.min(minX, o.dx);
      maxX = math.max(maxX, o.dx);
      minY = math.min(minY, o.dy);
      maxY = math.max(maxY, o.dy);
    }

    for (var k = 0; k <= 20; k++) {
      final t = -yari + 2 * yari * k / 20;
      for (final p in [XY(t, -yari), XY(t, yari), XY(-yari, t), XY(yari, t)]) {
        kat(ham(p.x, p.y, zOf(p.x, p.y)));
        kat(ham(p.x, p.y, taban));
      }
    }
    const ustBosluk = 54.0, altBosluk = 70.0;
    final olcek = math.min((W * 0.94) / (maxX - minX), (H - ustBosluk - altBosluk) / (maxY - minY));
    final ox = W / 2 - (minX + maxX) / 2 * olcek;
    final oy = ustBosluk + (H - ustBosluk - altBosluk) / 2 - (minY + maxY) / 2 * olcek;
    Offset? yansit(double x, double y, double z) {
      final h = ham(x, y, z);
      return h == null ? null : Offset(ox + h.dx * olcek, oy + h.dy * olcek);
    }

    // arka plan
    c.drawRect(
        Offset.zero & boyut,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, H),
              [const Color(0xFF1B2A4A), const Color(0xFF0B1020)]));
    c.drawOval(
        Rect.fromCenter(center: Offset(W / 2, oy + (maxY - minY) * olcek * 0.45), width: W * 0.9, height: H * 0.18),
        Paint()
          ..color = const Color(0x66000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18));

    // yüzey ağı
    const m = 64;
    final pts = <XY>[];
    final ek = <Offset?>[];
    final zs = <double>[];
    for (var j = 0; j < m; j++) {
      for (var i = 0; i < m; i++) {
        final x = -yari + 2 * yari * i / (m - 1), y = -yari + 2 * yari * j / (m - 1);
        final z = zOf(x, y);
        pts.add(XY(x, y));
        zs.add(z);
        ek.add(yansit(x, y, z));
      }
    }
    // güneş ışığı (kuzeybatıdan, 45°): yamaçlar gölgelenir, eğim gözle görülür
    final adim = 2 * yari / (m - 1);
    const lx = -0.5, ly = 0.5, lz = 0.7071;
    final renk = <Color>[];
    for (var j = 0; j < m; j++) {
      for (var i = 0; i < m; i++) {
        final zl = zs[j * m + math.max(i - 1, 0)], zr = zs[j * m + math.min(i + 1, m - 1)];
        final zd = zs[math.max(j - 1, 0) * m + i], zu = zs[math.min(j + 1, m - 1) * m + i];
        final gx = (zr - zl) / (2 * adim), gy = (zu - zd) / (2 * adim);
        final nl = math.sqrt(gx * gx + gy * gy + 1);
        final isik = ((-gx * lx - gy * ly + lz) / nl);
        final v = (0.42 + 0.58 * (isik / 0.7071)).clamp(0.38, 1.0);
        final b = (v * 255).round();
        renk.add(Color.fromARGB(255, b, b, b));
      }
    }

    // blok kenarları (toprak kesit), sonra yüzey üstüne çizilir
    final kenar = Path();
    final kenarlar = [
      [for (var i = 0; i < m; i++) 0 * m + i], // güney
      [for (var i = 0; i < m; i++) (m - 1) * m + i], // kuzey
      [for (var j = 0; j < m; j++) j * m], // batı
      [for (var j = 0; j < m; j++) j * m + m - 1], // doğu
    ];
    for (final kn in kenarlar) {
      final ust = [for (final k in kn) ek[k]];
      final alt = [for (final k in kn) yansit(pts[k].x, pts[k].y, taban)];
      if (ust.contains(null) || alt.contains(null)) continue;
      final p = Path()..moveTo(ust.first!.dx, ust.first!.dy);
      for (final o in ust.skip(1)) {
        p.lineTo(o!.dx, o.dy);
      }
      for (final o in alt.reversed) {
        p.lineTo(o!.dx, o.dy);
      }
      p.close();
      kenar.addPath(p, Offset.zero);
    }
    c.drawPath(
        kenar,
        Paint()
          ..shader = ui.Gradient.linear(Offset(0, oy + minY * olcek), Offset(0, oy + maxY * olcek),
              [const Color(0xFF8A6A48), const Color(0xFF4A3524)]));

    final doku = s.dokuKoord(pts);
    final hucreler = <(double, int, int)>[];
    for (var j = 0; j < m - 1; j++) {
      for (var i = 0; i < m - 1; i++) {
        final k = j * m + i;
        final p = pts[k];
        hucreler.add((derinlik(p.x + adim / 2, p.y + adim / 2, zs[k]), i, j));
      }
    }
    hucreler.sort((a, b) => b.$1.compareTo(a.$1)); // uzaktan yakına
    final konum = <Offset>[], tex = <Offset>[], rk = <Color>[];
    for (final h in hucreler) {
      final a = h.$3 * m + h.$2, b = a + 1, cc = a + m, d = cc + 1;
      final pa = ek[a], pb = ek[b], pc = ek[cc], pd = ek[d];
      if (pa == null || pb == null || pc == null || pd == null) continue;
      konum.addAll([pa, pb, pd, pa, pd, pc]);
      tex.addAll([doku[a], doku[b], doku[d], doku[a], doku[d], doku[cc]]);
      rk.addAll([renk[a], renk[b], renk[d], renk[a], renk[d], renk[cc]]);
    }
    final boya = Paint()
      ..shader = ImageShader(s.doku, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage)
      ..filterQuality = FilterQuality.medium;
    c.drawVertices(ui.Vertices(ui.VertexMode.triangles, konum, textureCoordinates: tex, colors: rk),
        BlendMode.modulate, boya);

    // parsel sınırı (arazinin üstünde)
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
          final q = yansit(x, y, zOf(x, y) + 0.8);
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
      c.drawPath(yol, Paint()..color = const Color(0x40FFD23F));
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

    // parsel etiketi (iğne)
    final mp = s.parsel.isEmpty ? null : s.parsel.first;
    if (etiket.isNotEmpty && mp != null && enUstNokta != null) {
      var px = 0.0, py = 0.0;
      for (final p in mp) {
        px += p.x;
        py += p.y;
      }
      px /= mp.length;
      py /= mp.length;
      final dip = yansit(px, py, zOf(px, py) + 0.8) ?? enUstNokta;
      final tepe = Offset(dip.dx, math.max(ustBosluk + 20, math.min(enUst, dip.dy) - 40));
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

    // kuzey oku
    final ku = Offset(W - 30, ustBosluk + 2);
    final kd = Offset(math.sin(-yon), -math.cos(-yon));
    c.drawCircle(ku, 15, Paint()..color = const Color(0x88000000));
    final ok = Path()
      ..moveTo(ku.dx + kd.dx * 11, ku.dy + kd.dy * 11)
      ..lineTo(ku.dx - kd.dy * 5 - kd.dx * 6, ku.dy + kd.dx * 5 - kd.dy * 6)
      ..lineTo(ku.dx + kd.dy * 5 - kd.dx * 6, ku.dy - kd.dx * 5 - kd.dy * 6)
      ..close();
    c.drawPath(ok, Paint()..color = const Color(0xFFFF5A5A));
    final kt = TextPainter(
        text: const TextSpan(text: 'K', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w900)),
        textDirection: TextDirection.ltr)
      ..layout();
    kt.paint(c, ku - Offset(kt.width / 2, kt.height / 2) - kd * 1);
  }

  @override
  bool shouldRepaint(Ressam3B o) => o.yon != yon || o.s != s || o.egimDer != egimDer || o.abarti != abarti;
}

/// Sonuç sayfasındaki kart: düğmeye basınca görünüm hazırlanır (sorgu süresine eklenmez),
/// parmakla sağa sola çevrilir, resim olarak paylaşılır.
class HavadanGorunum extends StatefulWidget {
  final List<List<LatLng>> halka;
  final String etiket;
  final String baslik;
  const HavadanGorunum({super.key, required this.halka, required this.etiket, required this.baslik});
  @override
  State<HavadanGorunum> createState() => _HavadanGorunumState();
}

class _HavadanGorunumState extends State<HavadanGorunum> {
  Sahne3B? _s;
  String? _durum, _hata;
  bool _hazirlaniyor = false;
  double _yon = 0;
  double _egim = 40;
  double _abarti = 2;
  final _sinir = GlobalKey();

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

  Future<void> _paylas() async {
    try {
      final sinir = _sinir.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final resim = await sinir.toImage(pixelRatio: 3);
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
          _egim = (_egim + d.delta.dy * 0.25).clamp(18.0, 80.0);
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
                          _abarti == 1 ? 'Yükseklik gerçek ölçüde' : 'Yükseklik ${_abarti.round()} kat abartılı',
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
                      Text('Uydu: Esri World Imagery · Yükseklik: ${s.kaynak} · 3B görünüm, ölçek abartısız',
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
        for (final a in const [1.0, 2.0, 3.0])
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              label: Text(a == 1 ? 'Gerçek' : '${a.round()}x', style: const TextStyle(fontWeight: FontWeight.w900)),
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
    ]);
  }
}
