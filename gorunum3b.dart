// Havadan (eğik) 3B görünüm: gerçek uydu görüntüsü (Esri) gerçek yükseklik verisinin
// (EU-DEM / SRTM, OpenTopoData) üzerine serilir, kamera eğik bakar. Yükseklikler abartılmaz,
// hiçbir şey eklenmez ya da uydurulmaz; yalnızca bakış açısı değişir.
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
  Sahne3B(this.doku, this.n, this.yari, this.z, this.parsel, this.dokuKoord, this.kaynak, this.duz);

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
    final yari = (boy * 3.2).clamp(220.0, 900.0);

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
    const n = 15;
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
  final double merkezOran; // parselin ekrandaki yüksekliği (0 üst, 1 alt)
  Ressam3B(this.s, this.yon, this.etiket, {this.merkezOran = 0.56});

  @override
  void paint(Canvas c, Size boyut) {
    final W = boyut.width, H = boyut.height;
    const egim = 34 * math.pi / 180;
    final hedefZ = s.yukseklik(0, 0);
    final D = s.yari * 1.15;
    final cx = -math.sin(yon) * D * math.cos(egim);
    final cy = -math.cos(yon) * D * math.cos(egim);
    final cz = hedefZ + D * math.sin(egim);
    // ileri, sağ, yukarı vektörleri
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
    final F = W * 1.05;
    Offset? yansit(double x, double y, double z) {
      final dx = x - cx, dy = y - cy, dz = z - cz;
      final derin = dx * fx + dy * fy + dz * fz;
      if (derin < 1) return null;
      return Offset(W / 2 + F * (dx * rx + dy * ry) / derin, H * merkezOran - F * (dx * ux + dy * uy + dz * uz) / derin);
    }

    double derinlik(double x, double y, double z) => (x - cx) * fx + (y - cy) * fy + (z - cz) * fz;

    // gökyüzü
    c.drawRect(
        Offset.zero & boyut,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, H * 0.5),
              [const Color(0xFF5B8FD6), const Color(0xFFBFD8EE)]));

    // arazi ağı (ince ızgara, yükseklik çift doğrusal)
    const m = 56;
    final yari = s.yari;
    final pts = <XY>[];
    final ek = <Offset?>[];
    final zs = <double>[];
    for (var j = 0; j < m; j++) {
      for (var i = 0; i < m; i++) {
        final x = -yari + 2 * yari * i / (m - 1), y = -yari + 2 * yari * j / (m - 1);
        final z = s.yukseklik(x, y);
        pts.add(XY(x, y));
        zs.add(z);
        ek.add(yansit(x, y, z));
      }
    }
    final doku = s.dokuKoord(pts);
    final hucreler = <(double, int, int)>[];
    for (var j = 0; j < m - 1; j++) {
      for (var i = 0; i < m - 1; i++) {
        final k = j * m + i;
        final p = pts[k];
        hucreler.add((derinlik(p.x, p.y, zs[k]), i, j));
      }
    }
    hucreler.sort((a, b) => b.$1.compareTo(a.$1)); // uzaktan yakına
    final konum = <Offset>[], tex = <Offset>[];
    var ufuk = H;
    for (final h in hucreler) {
      final a = h.$3 * m + h.$2, b = a + 1, cc = a + m, d = cc + 1;
      final pa = ek[a], pb = ek[b], pc = ek[cc], pd = ek[d];
      if (pa == null || pb == null || pc == null || pd == null) continue;
      konum.addAll([pa, pb, pd, pa, pd, pc]);
      tex.addAll([doku[a], doku[b], doku[d], doku[a], doku[d], doku[cc]]);
      ufuk = math.min(ufuk, math.min(math.min(pa.dy, pb.dy), math.min(pc.dy, pd.dy)));
    }
    final boya = Paint()
      ..shader = ImageShader(s.doku, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage)
      ..filterQuality = FilterQuality.medium;
    c.drawVertices(ui.Vertices(ui.VertexMode.triangles, konum, textureCoordinates: tex), BlendMode.srcOver, boya);

    // uzak kenarı gizleyen pus
    c.drawRect(
        Rect.fromLTWH(0, 0, W, ufuk + H * 0.2),
        Paint()
          ..shader = ui.Gradient.linear(Offset(0, ufuk - 4), Offset(0, ufuk + H * 0.2),
              [const Color(0xFFBFD8EE), const Color(0x00BFD8EE)]));
    c.drawRect(
        Rect.fromLTWH(0, 0, W, ufuk),
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, ufuk),
              [const Color(0xFF5B8FD6), const Color(0xFFBFD8EE)]));

    // parsel sınırı (arazinin üstünde)
    Offset? merkezEkran;
    var enUst = double.infinity;
    for (final halka in s.parsel) {
      final yol = Path();
      var ilk = true;
      final l = [...halka, halka.first];
      for (var k = 0; k + 1 < l.length; k++) {
        final a = l[k], b = l[k + 1];
        for (var t = 0; t < 6; t++) {
          final x = a.x + (b.x - a.x) * t / 6, y = a.y + (b.y - a.y) * t / 6;
          final q = yansit(x, y, s.yukseklik(x, y) + 1.5);
          if (q == null) continue;
          if (ilk) {
            yol.moveTo(q.dx, q.dy);
            ilk = false;
          } else {
            yol.lineTo(q.dx, q.dy);
          }
          if (q.dy < enUst) {
            enUst = q.dy;
            merkezEkran = q;
          }
        }
      }
      yol.close();
      c.drawPath(yol, Paint()..color = const Color(0x40FFD23F));
      c.drawPath(
          yol,
          Paint()
            ..color = const Color(0x88FFD23F)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 9
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
      c.drawPath(
          yol,
          Paint()
            ..color = const Color(0xFFFFD23F)
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 3);
    }

    // parsel etiketi (iğne)
    final mp = s.parsel.isEmpty ? null : s.parsel.first;
    if (etiket.isNotEmpty && mp != null && merkezEkran != null) {
      var ox = 0.0, oy = 0.0;
      for (final p in mp) {
        ox += p.x;
        oy += p.y;
      }
      ox /= mp.length;
      oy /= mp.length;
      final dip = yansit(ox, oy, s.yukseklik(ox, oy) + 1.5) ?? merkezEkran;
      final tepe = Offset(dip.dx, math.min(enUst, dip.dy) - 46);
      c.drawLine(dip, tepe, Paint()
        ..color = Colors.white
        ..strokeWidth = 2.5);
      c.drawCircle(dip, 5, Paint()..color = const Color(0xFFFFD23F));
      final tp = TextPainter(
          text: TextSpan(
              text: etiket,
              style: const TextStyle(color: Color(0xFF1A1200), fontSize: 15, fontWeight: FontWeight.w900)),
          textDirection: TextDirection.ltr)
        ..layout();
      final r = RRect.fromRectAndRadius(
          Rect.fromCenter(center: tepe.translate(0, -14), width: tp.width + 22, height: tp.height + 12),
          const Radius.circular(12));
      c.drawRRect(r.shift(const Offset(0, 3)), Paint()..color = const Color(0x55000000));
      c.drawRRect(r, Paint()..color = const Color(0xFFFFD23F));
      tp.paint(c, Offset(r.left + 11, r.top + 6));
    }
  }

  @override
  bool shouldRepaint(Ressam3B o) => o.yon != yon || o.s != s;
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
        onHorizontalDragUpdate: (d) => setState(() => _yon -= d.delta.dx * 0.01),
        child: RepaintBoundary(
          key: _sinir,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: AspectRatio(
              aspectRatio: 4 / 5,
              child: Stack(fit: StackFit.expand, children: [
                CustomPaint(painter: Ressam3B(s, _yon, widget.etiket)),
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
      const SizedBox(height: 8),
      Row(children: [
        const Expanded(
          child: Text('Parmağınla sağa sola kaydırarak çevir',
              style: TextStyle(color: Color(0xFF9AA3C7), fontSize: 13, fontWeight: FontWeight.w700)),
        ),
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
