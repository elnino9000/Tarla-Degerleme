// Dere kaynakları teşhisi: EU-Hydro sunucuları + Sarıca 1032 çevresindeki tapu nitelikleri
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tarla_degerleme/analiz.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});
  final gecici = Directory.systemTemp.createTempSync('tarla');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => gecici.path);
  test('dere kaynakları', () async {
    for (final h in [
      'https://noise.discomap.eea.europa.eu',
      'https://copernicus.discomap.eea.europa.eu',
      'https://image.discomap.eea.europa.eu',
      'https://water.discomap.eea.europa.eu',
      'https://land.discomap.eea.europa.eu',
    ]) {
      try {
        final r = await http.get(Uri.parse('$h/arcgis/rest/services?f=json')).timeout(const Duration(seconds: 30));
        final t = RegExp(r'<title>([^<]*)').firstMatch(r.body)?.group(1);
        print('$h ${r.statusCode} ${r.body.length} title=$t ${r.body.contains('EUHydro') ? 'EUHydro VAR' : ''}');
        if (r.statusCode == 200) {
          final q = await http
              .get(Uri.parse('$h/arcgis/rest/services/EUHydro/EUHydro_RiverNetworkDatabase/MapServer/5/query?geometry=27.142,40.201'
                  '&geometryType=esriGeometryPoint&inSR=4326&distance=1500&units=esriSRUnit_Meter&outFields=*&returnGeometry=false&f=json'))
              .timeout(const Duration(seconds: 40));
          print('  sorgu ${q.statusCode}: ${q.body.substring(0, math.min(1500, q.body.length))}');
        }
      } catch (e) {
        print('$h HATA $e');
      }
    }
    // tapu: parselin çevresindeki noktaların nitelikleri (dere yatağı tapuda nasıl kayıtlı?)
    const la0 = 40.2010, lo0 = 27.1420;
    for (final r in [40.0, 80.0, 130.0]) {
      for (var a = 0; a < 360; a += 45) {
        final la = la0 + r * math.sin(a * math.pi / 180) / 110574;
        final lo = lo0 + r * math.cos(a * math.pi / 180) / (111320 * math.cos(la0 * math.pi / 180));
        try {
          final s = await TkgmNokta.sor(LatLng(la, lo));
          print('tapu r=$r a=$a: ${s.durum} ${s.nitelik} ${s.adaParsel} ${s.ozellik['mevkii'] ?? ''}');
        } catch (e) {
          print('tapu r=$r a=$a HATA $e');
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 15)));
}
