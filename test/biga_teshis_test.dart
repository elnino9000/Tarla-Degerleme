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
  test('Biga mahalle listesi', () async {
    final il = (await Tkgm.iller()).firstWhere((e) => e.ad.contains('ANAKKALE') || e.ad.contains('anakkale'));
    final ilceler = await Tkgm.ilceler(il.id);
    print('ILCELER: ${ilceler.map((e) => '${e.ad}#${e.id}').join(' | ')}');
    final biga = ilceler.firstWhere((e) => e.ad.toLowerCase().contains('biga'));
    final m = await Tkgm.mahalleler(biga.id);
    print('BIGA ${m.length}: ${m.map((e) => '${e.ad}#${e.id}').join(' | ')}');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
