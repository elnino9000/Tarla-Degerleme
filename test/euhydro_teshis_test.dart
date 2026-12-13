// EU-Hydro (Copernicus) dere ağı teşhisi: Sarıca 1032 çevresi
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('eu-hydro', () async {
    for (final h in ['https://copernicus.discomap.eea.europa.eu', 'https://noise.discomap.eea.europa.eu']) {
      for (final s in ['EUHydro/EUHydro_RiverNetworkDatabase', 'EUHydro/EU_Hydro_RiverNetworkDatabase']) {
        try {
          final r = await http.get(Uri.parse('$h/arcgis/rest/services/$s/MapServer/layers?f=json')).timeout(const Duration(seconds: 40));
          print('== $h $s ${r.statusCode} ${r.body.length}');
          for (final m in RegExp(r'"id"\s*:\s*(\d+)\s*,\s*"name"\s*:\s*"([^"]+)"[^{}]*?"type"\s*:\s*"([^"]+)"').allMatches(r.body)) {
            print('  ${m.group(1)} ${m.group(2)} ${m.group(3)}');
          }
        } catch (e) {
          print('HATA $h $s $e');
        }
        for (final id in [0, 1, 2, 3, 4, 14, 15, 16, 17, 18, 19, 20, 21, 22]) {
          try {
            final u = '$h/arcgis/rest/services/$s/MapServer/$id/query?geometry=27.1420,40.2010&geometryType=esriGeometryPoint'
                '&inSR=4326&spatialRel=esriSpatialRelIntersects&distance=1500&units=esriSRUnit_Meter&outFields=*'
                '&returnGeometry=false&f=json';
            final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 40));
            final b = r.body;
            final n = RegExp(r'"attributes"').allMatches(b).length;
            if (n > 0 || !b.contains('error')) print('  katman $id: ${r.statusCode} $n kayıt · ${b.substring(0, b.length > 900 ? 900 : b.length)}');
          } catch (e) {
            print('  katman $id HATA $e');
          }
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 15)));
}
