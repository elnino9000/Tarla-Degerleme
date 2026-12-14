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
  test('çevre düzeni planı', () async {
    try {
      for (final p in [(lat, lon), (40.3700, 27.2100), (40.3900, 27.1900), (40.3750, 27.2300)]) {
        for (var d = 0; d < 3; d++) {
          try {
            print('PLAN $p ${await cevreDuzeni('Çanakkale', p.$1, p.$2)}');
            break;
          } catch (e) {
            print('PLAN $p HATA $e');
          }
        }
      }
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
