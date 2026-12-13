// Gece ışığı karolarını indirir (teşhis): teshis_cikti/ klasörüne.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('gece karoları', () async {
    Directory('teshis_cikti').createSync();
    const yerler = {'denizli': (37.81, 28.86), 'kozakli': (39.19, 34.85)};
    const g = 'https://gibs.earthdata.nasa.gov/wmts/epsg3857/best';
    for (final y in yerler.entries) {
      final (lat, lon) = y.value;
      (int, int) xy(int z) {
        final n = math.pow(2, z);
        return (((lon + 180) / 360 * n).floor(),
            ((1 - math.log(math.tan(lat * math.pi / 180) + 1 / math.cos(lat * math.pi / 180)) / math.pi) / 2 * n).floor());
      }
      final (x8, y8) = xy(8);
      final (x9, y9) = xy(9);
      final adlar = {
        'bm2012': '$g/VIIRS_Black_Marble/default/2012-01-01/GoogleMapsCompatible_Level8/8/$y8/$x8.png',
        'bm2016': '$g/VIIRS_Black_Marble/default/2016-01-01/GoogleMapsCompatible_Level8/8/$y8/$x8.png',
        'city2012': '$g/VIIRS_CityLights_2012/default/default/GoogleMapsCompatible_Level8/8/$y8/$x8.jpg',
        'esri2016_z9': 'https://tiles.arcgis.com/tiles/P3ePLMYs2RVChkJx/arcgis/rest/services/Earth_at_Night_2016/MapServer/tile/9/$y9/$x9',
        'n20_20261210': '$g/VIIRS_NOAA20_GapFilled_BRDF_Corrected_DayNightBand_Radiance/default/2026-12-10/GoogleMapsCompatible_Level8/8/$y8/$x8.png',
        'n20_20260615': '$g/VIIRS_NOAA20_GapFilled_BRDF_Corrected_DayNightBand_Radiance/default/2026-06-15/GoogleMapsCompatible_Level8/8/$y8/$x8.png',
        'n20_20190615': '$g/VIIRS_NOAA20_GapFilled_BRDF_Corrected_DayNightBand_Radiance/default/2019-06-15/GoogleMapsCompatible_Level8/8/$y8/$x8.png',
        'snpp_20130615': '$g/VIIRS_SNPP_GapFilled_BRDF_Corrected_DayNightBand_Radiance/default/2013-06-15/GoogleMapsCompatible_Level8/8/$y8/$x8.png',
        'snpp_20190615': '$g/VIIRS_SNPP_GapFilled_BRDF_Corrected_DayNightBand_Radiance/default/2019-06-15/GoogleMapsCompatible_Level8/8/$y8/$x8.png',
        'n21_20261210': '$g/VIIRS_NOAA21_GapFilled_BRDF_Corrected_DayNightBand_Radiance/default/2026-12-10/GoogleMapsCompatible_Level8/8/$y8/$x8.png',
      };
      for (final a in adlar.entries) {
        try {
          final r = await http.get(Uri.parse(a.value)).timeout(const Duration(seconds: 40));
          print('${y.key}_${a.key} ${r.statusCode} ${r.headers['content-type']} ${r.bodyBytes.length}');
          if (r.statusCode == 200) {
            final uz = (r.headers['content-type'] ?? '').contains('png') ? 'png' : 'jpg';
            File('teshis_cikti/${y.key}_${a.key}.$uz').writeAsBytesSync(r.bodyBytes);
            final b = base64Encode(r.bodyBytes);
            for (var i = 0; i < b.length; i += 900) {
              print('B64 ${y.key}_${a.key}.$uz ${b.substring(i, math.min(b.length, i + 900))}');
            }
          }
        } catch (e) {
          print('${y.key}_${a.key} HATA $e');
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
