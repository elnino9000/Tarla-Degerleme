// Konum ve uzaklıklar · gerçek uydu görünümü (ÖRNEK AŞAMASI): 10 farklı bakış / etiket biçimi.
// Gerçek uydu fotoğrafı (Esri) gerçek arazi yüksekliğine (Terrarium) serilir, dar açılı kamerayla eğik
// (eşölçülüye yakın) bakılır; gökyüzü yoktur, çerçeve baştan sona fotoğraftır. Çerçeveye sığmayan yerler
// kenarda okla gösterilir. Kullanıcı birini seçince diğerleri kaldırılacak.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart' show LatLng;

import 'analiz.dart';
import 'gorunum3b.dart';

class KonumYeri {
  final String ad, alt;
  final Color renk;
  final LatLng konum;
  final double km;
  KonumYeri(this.ad, this.alt, this.renk, this.konum, this.km);
}

enum _Stil { kart, hap, renkli, yazi, numara, ok, serit, tabela }

class _Ornek {
  final double menzil; // çerçeveye alınacak en uzak yer (km)
  final double egim, yon;
  final _Stil stil;
  final double odak;
  const _Ornek(this.menzil, this.egim, this.yon, this.stil, {this.odak = 3});
}

const _ornekler = [
  _Ornek(12, 55, 0, _Stil.kart),
  _Ornek(12, 42, 0, _Stil.hap),
  _Ornek(999, 58, 0, _Stil.kart, odak: 2.2),
  _Ornek(25, 50, 0, _Stil.numara),
  _Ornek(12, 62, 0, _Stil.yazi),
  _Ornek(25, 46, 0, _Stil.renkli),
  _Ornek(12, 50, 0, _Stil.ok),
  _Ornek(999, 38, 0, _Stil.hap, odak: 2.2),
  _Ornek(12, 48, 90, _Stil.tabela),
  _Ornek(25, 55, 0, _Stil.serit),
];

class _Hazir {
  final Sahne3B sahne;
  final Yerel yerel;
  final double r; // çerçeve yarıçapı (m)
  _Hazir(this.sahne, this.yerel, this.r);
}

class KonumUydu extends StatefulWidget {
  final LatLng merkez;
  final List<List<LatLng>> halka;
  final List<KonumYeri> yerler;
  const KonumUydu({super.key, required this.merkez, required this.halka, required this.yerler});
  @override
  State<KonumUydu> createState() => _KonumUyduState();
}

class _KonumUyduState extends State<KonumUydu> {
  int _secili = 0;
  final Map<int, _Hazir> _hazir = {};
  final Map<int, String> _hata = {};
  String? _durum;
  bool _calisiyor = false;

  static double _tx(double lon, int z) => (lon + 180) / 360 * math.pow(2, z);
  static double _ty(double lat, int z) {
    final r = lat * math.pi / 180;
    return (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * math.pow(2, z);
  }

  Future<ui.Image?> _karo(String adres) async {
    try {
      final r = await http
          .get(Uri.parse(adres), headers: const {'User-Agent': 'TarlaAnaliz/1.0'})
          .timeout(const Duration(seconds: 25));
      if (r.statusCode != 200) return null;
      return await Gorunum3B.resim(r.bodyBytes);
    } catch (_) {
      return null;
    }
  }

  double _r(_Ornek o) {
    var enUzak = 0.0;
    for (final y in widget.yerler) {
      if (y.km <= o.menzil) enUzak = math.max(enUzak, y.km);
    }
    return (math.max(enUzak, 2.0) * 1000 * 1.12);
  }

  @override
  void initState() {
    super.initState();
    _hazirla(0);
  }

  Future<void> _hazirla(int i) async {
    if (_hazir.containsKey(i) || _calisiyor) return;
    final o = _ornekler[i];
    final r = _r(o);
    // aynı çerçeve daha önce hazırlandıysa yeniden indirme
    for (final e in _hazir.entries) {
      if ((e.value.r - r).abs() < 1) {
        setState(() => _hazir[i] = e.value);
        return;
      }
    }
    setState(() {
      _calisiyor = true;
      _hata.remove(i);
    });
    try {
      final y = Yerel(widget.merkez.latitude, widget.merkez.longitude);
      final yari = r * (1.25 / math.sin(o.egim * math.pi / 180) + 0.7);
      setState(() => _durum = 'Uydu fotoğrafı indiriliyor...');
      final sw = y.geri(XY(-yari, -yari)), ne = y.geri(XY(yari, yari));
      final cosL = math.cos(y.lat0 * math.pi / 180);
      final z = (math.log(156543.03 * cosL / (2 * yari / 2560)) / math.ln2).floor().clamp(6, 16);
      final x0 = Gorunum3B.px(sw.longitude, z), x1 = Gorunum3B.px(ne.longitude, z);
      final y0 = Gorunum3B.py(ne.latitude, z), y1 = Gorunum3B.py(sw.latitude, z);
      final w = (x1 - x0).ceil(), h = (y1 - y0).ceil();
      final kayit = ui.PictureRecorder();
      final tuval = Canvas(kayit);
      tuval.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFF4A5A3A));
      final karolar = <(int, int)>[
        for (var tx = (x0 / 256).floor(); tx <= (x1 / 256).floor(); tx++)
          for (var ty = (y0 / 256).floor(); ty <= (y1 / 256).floor(); ty++) (tx, ty)
      ];
      // aynı anda en çok 16 istek
      for (var k = 0; k < karolar.length; k += 16) {
        await Future.wait([
          for (final (tx, ty) in karolar.skip(k).take(16))
            () async {
              final img = await _karo(
                  'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/$z/$ty/$tx');
              if (img != null) {
                tuval.drawImage(
                    img, Offset(tx * 256 - x0, ty * 256 - y0), Paint()..filterQuality = FilterQuality.medium);
              }
            }()
        ]);
        if (mounted) setState(() => _durum = 'Uydu fotoğrafı indiriliyor... ${math.min(k + 16, karolar.length)}/${karolar.length}');
      }
      final doku = await kayit.endRecording().toImage(w, h);
      Offset dk(XY p) {
        final ll = y.geri(p);
        return Offset(Gorunum3B.px(ll.longitude, z) - x0, Gorunum3B.py(ll.latitude, z) - y0);
      }

      setState(() => _durum = 'Arazi yüksekliği alınıyor...');
      const n = 65;
      final zt = (z - 3).clamp(5, 12);
      final piksel = <String, ByteData>{};
      await Future.wait([
        for (var tx = _tx(sw.longitude, zt).floor(); tx <= _tx(ne.longitude, zt).floor(); tx++)
          for (var ty = _ty(ne.latitude, zt).floor(); ty <= _ty(sw.latitude, zt).floor(); ty++)
            () async {
              final img = await _karo('https://s3.amazonaws.com/elevation-tiles-prod/terrarium/$zt/$tx/$ty.png');
              final b = await img?.toByteData(format: ui.ImageByteFormat.rawRgba);
              if (b != null) piksel['$tx/$ty'] = b;
            }()
      ]);
      double? yuk(LatLng p) {
        final fx = _tx(p.longitude, zt), fy = _ty(p.latitude, zt);
        final b = piksel['${fx.floor()}/${fy.floor()}'];
        if (b == null) return null;
        final px = ((fx - fx.floor()) * 256).floor().clamp(0, 255), py = ((fy - fy.floor()) * 256).floor().clamp(0, 255);
        final k = (py * 256 + px) * 4;
        return b.getUint8(k) * 256 + b.getUint8(k + 1) + b.getUint8(k + 2) / 256 - 32768;
      }

      final zs = <double>[];
      var bos = 0;
      for (var j = 0; j < n; j++) {
        for (var i2 = 0; i2 < n; i2++) {
          final v = yuk(y.geri(XY(-yari + 2 * yari * i2 / (n - 1), -yari + 2 * yari * j / (n - 1))));
          if (v == null) bos++;
          zs.add(math.max(v ?? 0, 0));
        }
      }
      final duz = bos > zs.length * 0.2;
      final enAz = zs.reduce(math.min);
      final katman = Katman3B(doku, n, yari, duz ? List.filled(n * n, 0) : [for (final v in zs) v - enAz], dk);
      final parsel = widget.halka.map((hh) => hh.map(y.p).toList()).toList();
      final sahne = Sahne3B(katman, katman, parsel, 'Esri · Terrarium', duz, r);
      if (mounted) setState(() => _hazir[i] = _Hazir(sahne, y, r));
    } catch (e) {
      if (mounted) setState(() => _hata[i] = 'Hazırlanamadı: $e');
    } finally {
      if (mounted) setState(() => _calisiyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = _hazir[_secili];
    final o = _ornekler[_secili];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 38,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (var i = 0; i < _ornekler.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text('Örnek ${i + 1}', style: const TextStyle(fontWeight: FontWeight.w900)),
                selected: _secili == i,
                onSelected: (_) {
                  setState(() => _secili = i);
                  _hazirla(i);
                },
              ),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: AspectRatio(
          aspectRatio: 4 / 5,
          child: h == null
              ? Container(
                  color: const Color(0xFF12162A),
                  alignment: Alignment.center,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (_hata[_secili] == null) const CircularProgressIndicator(color: Color(0xFF2EE6A6)),
                    const SizedBox(height: 10),
                    Text(_hata[_secili] ?? _durum ?? 'Hazırlanıyor...',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF9AA3C7), fontWeight: FontWeight.w800)),
                    if (_hata[_secili] != null)
                      TextButton(onPressed: () => _hazirla(_secili), child: const Text('Tekrar dene')),
                  ]),
                )
              : CustomPaint(
                  painter: Ressam3B(h.sahne, o.yon * math.pi / 180, 'TARLA',
                      egimDer: o.egim,
                      uzaklik: 2 * o.odak,
                      odak: o.odak,
                      hedefY: 0.55,
                      tekKatman: true,
                      izgara: 110,
                      ekCizim: (c, b, yansit, zOf) => _ciz(c, b, yansit, zOf, h, o)),
                ),
        ),
      ),
      if (h != null && o.stil == _Stil.numara)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(children: [
            for (var i = 0; i < widget.yerler.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  _rozet(i + 1, widget.yerler[i].renk),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(widget.yerler[i].ad,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14))),
                  Text(widget.yerler[i].alt,
                      style: const TextStyle(color: Color(0xFFC3CAEE), fontWeight: FontWeight.w800, fontSize: 13)),
                ]),
              ),
          ]),
        ),
      const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text('Örnekler gerçek uydu fotoğrafıyla. Beğendiğini söyle, diğerleri kaldırılacak.',
            style: TextStyle(color: Color(0xFF9AA3C7), fontSize: 11.5, fontWeight: FontWeight.w700)),
      ),
    ]);
  }

  Widget _rozet(int no, Color renk) => Container(
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: renk, border: Border.all(color: Colors.white, width: 2)),
        child: Text('$no', style: const TextStyle(color: Color(0xFF0B0E1C), fontSize: 11, fontWeight: FontWeight.w900)),
      );

  TextPainter _tp(String t, double boy, Color r, {FontWeight w = FontWeight.w900, List<Shadow>? golge}) =>
      TextPainter(
          text: TextSpan(text: t, style: TextStyle(color: r, fontSize: boy, fontWeight: w, height: 1.15, shadows: golge)),
          textDirection: TextDirection.ltr)
        ..layout(maxWidth: 190);

  void _ciz(Canvas c, Size b, Offset? Function(double, double, double) yansit, double Function(double, double) zOf,
      _Hazir h, _Ornek o) {
    final tarla = yansit(0, 0, zOf(0, 0)) ?? Offset(b.width / 2, b.height * 0.55);
    final icerde = <(Offset, KonumYeri, int)>[];
    final disarda = <(KonumYeri, int)>[];
    for (var i = 0; i < widget.yerler.length; i++) {
      final y = widget.yerler[i];
      final p = h.yerel.p(y.konum);
      final q = (p.boy <= h.r * 1.02) ? yansit(p.x, p.y, zOf(p.x, p.y) + 2) : null;
      if (q == null || q.dx < 10 || q.dx > b.width - 10 || q.dy < 10 || q.dy > b.height - 10) {
        disarda.add((y, i));
      } else {
        icerde.add((q, y, i));
      }
    }
    final kartlar = <Rect>[Rect.fromCenter(center: tarla.translate(0, -34), width: 80, height: 40)];
    final engel = [for (final (q, _, _) in icerde) Rect.fromCircle(center: q, radius: 9)];

    // seçilen biçime göre noktalar ve etiketler
    if (o.stil == _Stil.serit) {
      for (final (q, y, _) in icerde) {
        _nokta(c, q, y.renk);
      }
      final liste = [...icerde.map((e) => e.$2), ...disarda.map((e) => e.$1)];
      final satirH = 17.0;
      final yuk = 16 + ((liste.length + 1) ~/ 2) * satirH;
      final r = Rect.fromLTWH(0, b.height - yuk - 24, b.width, yuk + 24);
      c.drawRect(
          r,
          Paint()
            ..shader = ui.Gradient.linear(r.topCenter, r.bottomCenter, [const Color(0x00000000), const Color(0xE6000000)],
                [0, 0.35]));
      for (var i = 0; i < liste.length; i++) {
        final y = liste[i];
        final x = 12 + (i % 2) * (b.width / 2);
        final yy = b.height - yuk + (i ~/ 2) * satirH;
        c.drawCircle(Offset(x + 4, yy + 8), 4, Paint()..color = y.renk);
        _tp('${y.ad}  ${y.alt}', 11, Colors.white).paint(c, Offset(x + 12, yy));
      }
      return;
    }
    if (o.stil == _Stil.ok) {
      for (final (q, y, _) in icerde) {
        final ok = Paint()
          ..color = const Color(0x99000000)
          ..strokeWidth = 6
          ..strokeCap = StrokeCap.round;
        c.drawLine(tarla, q, ok);
        c.drawLine(tarla, q, ok
          ..color = y.renk
          ..strokeWidth = 3);
        final a = math.atan2(q.dy - tarla.dy, q.dx - tarla.dx);
        final uc = Path()
          ..moveTo(q.dx, q.dy)
          ..lineTo(q.dx - 12 * math.cos(a - 0.45), q.dy - 12 * math.sin(a - 0.45))
          ..lineTo(q.dx - 12 * math.cos(a + 0.45), q.dy - 12 * math.sin(a + 0.45))
          ..close();
        c.drawPath(uc, Paint()..color = y.renk);
      }
    }
    for (final (q, y, i) in icerde..sort((a, b2) => b2.$1.dy.compareTo(a.$1.dy))) {
      switch (o.stil) {
        case _Stil.numara:
          final r = Rect.fromCircle(center: q, radius: 12);
          c.drawCircle(q, 13, Paint()..color = Colors.white);
          c.drawCircle(q, 11, Paint()..color = y.renk);
          final t = _tp('${i + 1}', 12, const Color(0xFF0B0E1C));
          t.paint(c, q - Offset(t.width / 2, t.height / 2));
          kartlar.add(r);
        case _Stil.yazi:
          _nokta(c, q, y.renk);
          const g = [Shadow(blurRadius: 3), Shadow(blurRadius: 8), Shadow(blurRadius: 14)];
          final a = _tp(y.ad, 14, Colors.white, golge: g), bb = _tp(y.alt, 11.5, y.renk, golge: g);
          final r = _yer(q, math.max(a.width, bb.width), a.height + bb.height, kartlar, engel, b);
          a.paint(c, Offset(r.center.dx - a.width / 2, r.top));
          bb.paint(c, Offset(r.center.dx - bb.width / 2, r.top + a.height));
          _direk(c, q, r, y.renk, ince: true);
        default:
          _etiket(c, q, y, o.stil, kartlar, engel, b);
      }
    }
    // çerçeve dışındakiler: kenarda, yönünü gösteren okla
    for (final (y, i) in disarda) {
      final p = h.yerel.p(y.konum);
      final yon = p.boy == 0 ? XY(1, 0) : p * (1 / p.boy);
      final ileri = yansit(yon.x * h.r * 0.25, yon.y * h.r * 0.25, zOf(0, 0)) ?? tarla;
      var d = ileri - tarla;
      if (d.distance < 0.001) d = const Offset(1, 0);
      d = d / d.distance;
      // tarladan bu yönde ekran kenarına
      double t = double.infinity;
      if (d.dx > 0) t = math.min(t, (b.width - 14 - tarla.dx) / d.dx);
      if (d.dx < 0) t = math.min(t, (14 - tarla.dx) / d.dx);
      if (d.dy > 0) t = math.min(t, (b.height - 14 - tarla.dy) / d.dy);
      if (d.dy < 0) t = math.min(t, (14 - tarla.dy) / d.dy);
      final k = tarla + d * t;
      final a = _tp(o.stil == _Stil.numara ? '${i + 1}' : y.ad, 12, Colors.white);
      final bb = o.stil == _Stil.numara ? null : _tp(y.alt, 10.5, const Color(0xFFE6E9FF));
      final kw = math.max(a.width, bb?.width ?? 0) + 30, kh = a.height + (bb?.height ?? 0) + 8;
      var r = Rect.fromCenter(center: k - d * (kw / 2 - 6), width: kw, height: kh);
      r = r.translate((4 - r.left).clamp(0, 999).toDouble() - (r.right - b.width + 4).clamp(0, 999).toDouble(),
          (4 - r.top).clamp(0, 999).toDouble() - (r.bottom - b.height + 4).clamp(0, 999).toDouble());
      for (var deneme = 0; deneme < 6 && kartlar.any((e) => e.inflate(2).overlaps(r)); deneme++) {
        r = r.translate(0, d.dy >= 0 ? -kh - 4 : kh + 4);
      }
      kartlar.add(r);
      final rr = RRect.fromRectAndRadius(r, const Radius.circular(10));
      c.drawRRect(rr.shift(const Offset(0, 2)), Paint()..color = const Color(0x66000000));
      c.drawRRect(rr, Paint()..color = y.renk);
      // ok ucu (gidiş yönü)
      final oc = Offset(d.dx >= 0 ? r.right - 10 : r.left + 10, r.center.dy);
      final ang = math.atan2(d.dy, d.dx);
      final okP = Path()
        ..moveTo(oc.dx + 7 * math.cos(ang), oc.dy + 7 * math.sin(ang))
        ..lineTo(oc.dx + 6 * math.cos(ang + 2.4), oc.dy + 6 * math.sin(ang + 2.4))
        ..lineTo(oc.dx + 6 * math.cos(ang - 2.4), oc.dy + 6 * math.sin(ang - 2.4))
        ..close();
      c.drawPath(okP, Paint()..color = Colors.white);
      final sol = d.dx >= 0 ? r.left + 8 : r.left + 22;
      a.paint(c, Offset(sol, r.top + 4));
      bb?.paint(c, Offset(sol, r.top + 4 + a.height));
    }
  }

  void _nokta(Canvas c, Offset q, Color renk) {
    c.drawCircle(q, 7.5, Paint()..color = Colors.white);
    c.drawCircle(q, 5.5, Paint()..color = renk);
  }

  void _direk(Canvas c, Offset q, Rect r, Color renk, {bool ince = false}) {
    final uc = Offset(q.dx.clamp(r.left + 6, r.right - 6), r.bottom < q.dy ? r.bottom : r.top);
    if ((uc - q).distance < 4) return;
    c.drawLine(q, uc, Paint()
      ..color = const Color(0xAA000000)
      ..strokeWidth = ince ? 3 : 4);
    c.drawLine(q, uc, Paint()
      ..color = Colors.white
      ..strokeWidth = ince ? 1.3 : 1.8);
  }

  /// Kart için yer: önce noktanın üstünde, olmazsa yanlarda / altta; hiçbir karta ve noktaya değmez.
  Rect _yer(Offset q, double kw, double kh, List<Rect> kartlar, List<Rect> engel, Size b) {
    Rect? sec;
    for (final yuk in const [14.0, 30.0, 50.0, 72.0, 96.0]) {
      for (final yan in const [0.0, -0.65, 0.65, -1.2, 1.2]) {
        var r = Rect.fromLTWH(q.dx - kw / 2 + yan * kw, q.dy - yuk - kh, kw, kh);
        r = r.translate((4 - r.left).clamp(0, 999).toDouble() - (r.right - b.width + 4).clamp(0, 999).toDouble(),
            (4 - r.top).clamp(0, 999).toDouble());
        if (r.bottom > q.dy - 8) continue;
        if (kartlar.any((k) => k.inflate(3).overlaps(r)) || engel.any((k) => k.overlaps(r))) continue;
        sec = r;
        break;
      }
      if (sec != null) break;
    }
    sec ??= () {
      for (final asagi in const [14.0, 36.0, 60.0]) {
        final r = Rect.fromLTWH((q.dx - kw / 2).clamp(4.0, b.width - kw - 4), q.dy + asagi, kw, kh);
        if (r.bottom < b.height - 4 && !kartlar.any((k) => k.inflate(3).overlaps(r))) return r;
      }
      return Rect.fromLTWH((q.dx - kw / 2).clamp(4.0, b.width - kw - 4), math.max(4.0, q.dy - 20 - kh), kw, kh);
    }();
    kartlar.add(sec);
    return sec;
  }

  void _etiket(Canvas c, Offset q, KonumYeri y, _Stil stil, List<Rect> kartlar, List<Rect> engel, Size b) {
    final tabela = stil == _Stil.tabela;
    final koyu = stil == _Stil.kart || stil == _Stil.ok;
    final yaziRenk = stil == _Stil.hap
        ? const Color(0xFF111111)
        : stil == _Stil.renkli
            ? const Color(0xFF0B0E1C)
            : Colors.white;
    final a = _tp(tabela ? y.ad.toUpperCase() : y.ad, 12, yaziRenk);
    final bb = _tp(y.alt, 10.5,
        stil == _Stil.hap ? const Color(0xFF555555) : (stil == _Stil.renkli ? const Color(0xFF1B2040) : (tabela ? const Color(0xFFFFF59A) : const Color(0xFFC3CAEE))));
    final tekSatir = stil == _Stil.hap || stil == _Stil.renkli;
    final kw = tekSatir ? a.width + bb.width + 30 : math.max(a.width, bb.width) + 16;
    final kh = tekSatir ? math.max(a.height, bb.height) + 8 : a.height + bb.height + 9;
    final r = _yer(q, kw, kh, kartlar, engel, b);
    _direk(c, q, r, y.renk);
    _nokta(c, q, y.renk);
    final rr = RRect.fromRectAndRadius(r, Radius.circular(tekSatir ? kh / 2 : (tabela ? 4 : 9)));
    c.drawRRect(rr.shift(const Offset(0, 2)), Paint()..color = const Color(0x66000000));
    c.drawRRect(
        rr,
        Paint()
          ..color = stil == _Stil.hap
              ? Colors.white
              : stil == _Stil.renkli
                  ? y.renk
                  : tabela
                      ? const Color(0xFF1D6B3A)
                      : const Color(0xF20B1020));
    if (koyu || tabela) {
      c.drawRRect(
          rr,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = tabela ? 2 : 1.6
            ..color = tabela ? Colors.white : y.renk);
    }
    if (tekSatir) {
      if (stil == _Stil.hap) c.drawCircle(Offset(r.left + 11, r.center.dy), 5, Paint()..color = y.renk);
      a.paint(c, Offset(r.left + (stil == _Stil.hap ? 20 : 10), r.center.dy - a.height / 2));
      bb.paint(c, Offset(r.right - bb.width - 10, r.center.dy - bb.height / 2));
    } else {
      a.paint(c, Offset(r.left + (r.width - a.width) / 2, r.top + 4));
      bb.paint(c, Offset(r.left + (r.width - bb.width) / 2, r.top + 4 + a.height));
    }
  }
}
