import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' show LatLng;

class ParselKrokisi extends StatelessWidget {
  final List<List<LatLng>> halkalar;
  final String no;
  final List komsular;
  const ParselKrokisi({
    super.key,
    required this.halkalar,
    required this.no,
    required this.komsular,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Parsel krokisi, $no',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: ColoredBox(
          color: const Color(0xfff6f8f9),
          child: SizedBox(
            width: double.infinity,
            height: 150,
            child: RepaintBoundary(
              child: CustomPaint(painter: _Kroki(halkalar, no, komsular)),
            ),
          ),
        ),
      ),
    );
  }
}

class _Kroki extends CustomPainter {
  final List<List<LatLng>> halkalar;
  final String no;
  final List komsular;
  _Kroki(this.halkalar, this.no, this.komsular);

  @override
  void paint(Canvas canvas, Size size) {
    final noktalar = halkalar.expand((r) => r);
    if (noktalar.isEmpty || size.isEmpty) return;
    final ilk = noktalar.first;
    final oran = math.cos(ilk.latitude * math.pi / 180);
    Offset yerel(double lat, double lon) =>
        Offset((lon - ilk.longitude) * oran, ilk.latitude - lat);
    final ana = Path()..fillType = PathFillType.evenOdd;
    for (final r in halkalar) {
      if (r.length >= 3)
        ana.addPolygon([
          for (final p in r) yerel(p.latitude, p.longitude),
        ], true);
    }
    final sinir = ana.getBounds();
    if (sinir.isEmpty) return;
    final olcek =
        math.min(size.width / sinir.width, size.height / sinir.height) * .66;
    final merkez = size.center(Offset.zero);
    final matris = Matrix4.identity()
      ..translate(merkez.dx, merkez.dy)
      ..scale(olcek, olcek)
      ..translate(-sinir.center.dx, -sinir.center.dy);
    final secili = ana.transform(matris.storage);
    final kenar = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = const Color(0xff294759);
    final etiketler = <(Path, String)>[];
    for (final k in komsular.whereType<Map>()) {
      final c = k['cizgi'];
      if (c is! List || c.length < 3) continue;
      final pts = <Offset>[];
      for (final p in c) {
        if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
          pts.add(yerel((p[0] as num).toDouble(), (p[1] as num).toDouble()));
        }
      }
      if (pts.length != c.length) continue;
      final yol = (Path()..addPolygon(pts, true)).transform(matris.storage);
      if (!yol.getBounds().overlaps(Offset.zero & size)) continue;
      canvas.drawPath(yol, Paint()..color = const Color(0xffd7e4e9));
      canvas.drawPath(yol, kenar);
      etiketler.add((yol, '${k['adaParsel'] ?? ''}'));
    }
    canvas.drawPath(secili, Paint()..color = const Color(0xff085e60));
    canvas.drawPath(secili, kenar..strokeWidth = 2);
    // Etiketi görünür alanın içine taşı. Küçük parsellerde üst üste yazma.
    final kullanilan = <Rect>[];
    for (final (yol, ad) in [(secili, no), ...etiketler]) {
      if (ad.isEmpty || ad == '/') continue;
      final odak = yol == secili;
      final alan = yol.getBounds().intersect((Offset.zero & size).deflate(4));
      if (alan.isEmpty) continue;
      final metin = TextPainter(
        text: TextSpan(
          text: ad,
          style: TextStyle(
            fontFamily: 'Roboto',
            fontSize: odak ? 11 : 10,
            fontWeight: FontWeight.w800,
            color: odak ? Colors.white : const Color(0xff15344a),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      Offset? en;
      var puan = double.infinity;
      for (var i = 0; i < 15; i++) {
        for (var j = 0; j < 15; j++) {
          final p = Offset(
            alan.left + alan.width * (i + .5) / 15,
            alan.top + alan.height * (j + .5) / 15,
          );
          final d = (p - alan.center).distanceSquared;
          if (d >= puan || !yol.contains(p)) continue;
          final r = Rect.fromCenter(
            center: p,
            width: metin.width + 6,
            height: metin.height + 4,
          );
          if (!(Offset.zero & size).contains(r.topLeft) ||
              !(Offset.zero & size).contains(r.bottomRight) ||
              kullanilan.any(r.overlaps))
            continue;
          if (![
            r.topLeft,
            r.topRight,
            r.bottomLeft,
            r.bottomRight,
          ].every(yol.contains))
            continue;
          en = p;
          puan = d;
        }
      }
      final rozet = odak && en == null;
      if (rozet) en = alan.center;
      if (en != null) {
        final r = Rect.fromCenter(
          center: en,
          width: metin.width + 6,
          height: metin.height + 4,
        );
        kullanilan.add(r);
        if (rozet) {
          canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(5)), Paint()..color = const Color(0xff085e60));
        }
        metin.paint(canvas, r.topLeft + const Offset(3, 2));
      }
      metin.dispose();
    }
  }

  @override
  bool shouldRepaint(_Kroki old) =>
      old.no != no || old.halkalar != halkalar || old.komsular != komsular;
}
