import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tarla_degerleme/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  SharedPreferences.setMockInitialValues({});
  final gecici = Directory.systemTemp.createTempSync('tarla');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), (c) async => gecici.path);
  test('Örtülüce 198/95', () async {
    final il = (await Tkgm.iller()).firstWhere((e) => e.ad.contains('anakkale') || e.ad.contains('ANAKKALE'));
    final biga = (await Tkgm.ilceler(il.id)).firstWhere((e) => e.ad.toLowerCase().contains('biga'));
    final m = (await Tkgm.mahalleler(biga.id)).firstWhere((e) => e.ad.contains('Örtülüce'));
    final p = await Tkgm.parsel(m.id, '198', '95');
    print('PRS ${p['geometry']}');
  }, timeout: const Timeout(Duration(minutes: 4)));
}
