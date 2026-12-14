// Yedek kaynak teşhisi: ek Overpass sunucuları + Overture base (su) arşivi
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('yedekler', () async {
    const q = '[out:json][timeout:25];way[waterway](around:3000,40.2010,27.1420);out tags 5;';
    for (final u in [
      'https://overpass.osm.jp/api/interpreter',
      'https://overpass.openstreetmap.ru/api/interpreter',
      'https://overpass.nchc.org.tw/api/interpreter',
      'https://z.overpass-api.de/api/interpreter',
      'https://lz4.overpass-api.de/api/interpreter',
      'https://overpass.osm.ch/api/interpreter',
      'https://overpass.atownsend.org.uk/api/interpreter',
      'https://overpass-api.de/api/interpreter',
      'https://overpass.openstreetmap.fr/api/interpreter',
    ]) {
      final t0 = DateTime.now();
      try {
        final r = await http.post(Uri.parse(u), body: {'data': q}).timeout(const Duration(seconds: 40));
        final n = RegExp(r'"type": ?"way"').allMatches(r.body).length;
        print('${r.statusCode} $n yol ${DateTime.now().difference(t0).inMilliseconds}ms $u :: ${r.body.substring(0, r.body.length < 400 ? r.body.length : 400).replaceAll('\n', ' ')}');
      } catch (e) {
        print('HATA ${DateTime.now().difference(t0).inMilliseconds}ms $u $e');
      }
    }
    // Overture base teması (su) arşivi var mı
    for (final s in <String>[]) {
      for (final tema in ['base', 'buildings', 'places', 'transportation']) {
        try {
          final r = await http.get(
              Uri.parse('https://overturemaps-extras-us-west-2.s3.us-west-2.amazonaws.com/tiles/$s/$tema.pmtiles'),
              headers: {'Range': 'bytes=0-126'}).timeout(const Duration(seconds: 20));
          print('overture $s/$tema ${r.statusCode} ${r.bodyBytes.length}');
        } catch (e) {
          print('overture $s/$tema HATA $e');
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
