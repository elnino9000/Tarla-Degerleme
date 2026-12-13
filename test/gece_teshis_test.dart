// Gece ışığı kaynakları teşhisi: NASA GIBS katmanları ve yedek adaylar (yalnızca teşhis çalışmasında).
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('gece ışığı katmanları', () async {
    for (final yol in ['epsg3857/best', 'epsg3857/all']) {
      final r = await http.get(Uri.parse('https://gibs.earthdata.nasa.gov/wmts/$yol/1.0.0/WMTSCapabilities.xml'));
      print('== $yol ${r.statusCode} ${r.body.length}');
      final katmanlar = r.body.split('<Layer>');
      for (final k in katmanlar) {
        final id = RegExp(r'<ows:Identifier>([^<]+)</ows:Identifier>').firstMatch(k)?.group(1) ?? '';
        if (!RegExp(r'Night|Marble|City|DNB|NTL|Light', caseSensitive: false).hasMatch(id)) continue;
        final tms = RegExp(r'<TileMatrixSet>([^<]+)</TileMatrixSet>').firstMatch(k)?.group(1);
        final fmt = RegExp(r'<Format>([^<]+)</Format>').firstMatch(k)?.group(1);
        final def = RegExp(r'<Default>([^<]+)</Default>').firstMatch(k)?.group(1);
        final vals = RegExp(r'<Value>([^<]+)</Value>').allMatches(k).map((m) => m.group(1)).toList();
        final vs = vals.length > 6 ? [...vals.take(3), '...', ...vals.skip(vals.length - 3)] : vals;
        print('$id | $tms | $fmt | def=$def | ${vals.length} değer: $vs');
      }
    }
    // Denizli (Babadağ) karosu 8. yakınlıkta
    const lat = 37.81, lon = 28.86;
    for (final z in [7, 8, 9]) {
      final n = math.pow(2, z);
      final x = ((lon + 180) / 360 * n).floor();
      final y = ((1 - math.log(math.tan(lat * math.pi / 180) + 1 / math.cos(lat * math.pi / 180)) / math.pi) / 2 * n).floor();
      for (final u in [
        'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_Black_Marble/default/2016-01-01/GoogleMapsCompatible_Level8/$z/$y/$x.png',
        'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_Black_Marble/default/2012-01-01/GoogleMapsCompatible_Level8/$z/$y/$x.png',
        'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_CityLights_2012/default/default/GoogleMapsCompatible_Level8/$z/$y/$x.jpg',
        'https://tiles.arcgis.com/tiles/P3ePLMYs2RVChkJx/arcgis/rest/services/Earth_at_Night_2016/MapServer/tile/$z/$y/$x',
        'https://services.arcgisonline.com/arcgis/rest/services/World_Imagery/MapServer/tile/$z/$y/$x',
      ]) {
        try {
          final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 30));
          print('z$z ${r.statusCode} ${r.headers['content-type']} ${r.bodyBytes.length} $u');
        } catch (e) {
          print('z$z HATA $e $u');
        }
      }
    }
    for (final u in [
      'https://tiles.arcgis.com/tiles/P3ePLMYs2RVChkJx/arcgis/rest/services/Earth_at_Night_2016/MapServer?f=json',
      'https://www.arcgis.com/sharing/rest/search?q=title:%22night%22%20AND%20type:%22Map%20Service%22%20AND%20owner:esri&num=30&f=json',
      'https://www.arcgis.com/sharing/rest/search?q=VIIRS%20nighttime%20lights%20tile%20layer&num=30&f=json',
    ]) {
      try {
        final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 30));
        final b = r.body;
        print('${r.statusCode} $u');
        for (final m in RegExp(r'"title":"([^"]+)"[^{}]*?"url":"([^"]*)"').allMatches(b)) {
          print('  ${m.group(1)} -> ${m.group(2)}');
        }
        if (!b.contains('"results"')) print(b.substring(0, math.min(1500, b.length)));
      } catch (e) {
        print('HATA $e $u');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
