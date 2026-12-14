import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tarla_degerleme/analiz.dart';
import 'package:tarla_degerleme/vektor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});
  final gecici = Directory.systemTemp.createTempSync('tarla');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => gecici.path);
  const lat = 40.3817, lon = 27.2056; // Örtülüce köyü (Biga)
  const q = '[out:json][timeout:50];('
      'nwr["proposed:landuse"](around:15000,$lat,$lon);'
      'nwr[landuse~"^(industrial|residential|commercial|retail)\$"][proposed](around:15000,$lat,$lon);'
      'nwr[construction~"^(industrial|dam|reservoir)\$"](around:25000,$lat,$lon);'
      'nwr[landuse=industrial](around:15000,$lat,$lon);'
      ');out tags center qt;';
  for (final s in [
    'https://overpass-api.de/api/interpreter',
    'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
    'https://overpass.kumi.systems/api/interpreter',
    'https://overpass.private.coffee/api/interpreter',
    'https://overpass.openstreetmap.fr/api/interpreter',
  ]) {
    test('overpass $s', () async {
      try {
        final r = await http.post(Uri.parse(s), body: {'data': q},
            headers: {'User-Agent': 'TarlaAnaliz/1.0 (github.com/elnino9000/Tarla-Degerleme)'}).timeout(const Duration(seconds: 70));
        final b = utf8.decode(r.bodyBytes, allowMalformed: true);
        print('OVP $s ${r.statusCode} ${b.length}');
        if (r.statusCode == 200 && b.startsWith('{')) {
          for (final e in (jsonDecode(b)['elements'] as List)) {
            print('  EL ${e['type']} ${e['tags']} ${e['center'] ?? ''}');
          }
        } else {
          print('  GOVDE ${b.substring(0, b.length.clamp(0, 300))}');
        }
      } catch (e) {
        print('OVP $s HATA $e');
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
  test('çevre düzeni planı', () async {
    try {
      print('PLAN ${await cevreDuzeni('Çanakkale', lat, lon)}');
    } catch (e) {
      print('PLAN HATA $e');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
  test('overture/openfreemap sanayi', () async {
    try {
      final h = await OvertureYer.hizmetler(lat, lon, km: 10);
      for (final e in h) {
        final t = '${e['tags']}';
        if (RegExp('industr|osb|organize|sanayi', caseSensitive: false).hasMatch(t)) print('OVT $t');
      }
    } catch (e) {
      print('OVT HATA $e');
    }
    try {
      final k = await VektorKaro.ogeler(lat, lon);
      for (final e in k) {
        final t = '${e['tags']}';
        if (RegExp('industr|osb|organize|sanayi', caseSensitive: false).hasMatch(t)) print('OFM $t');
      }
    } catch (e) {
      print('OFM HATA $e');
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
