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
  test('ortak adlı köyde geçerli parsel', () async {
    final il = (await Tkgm.iller()).firstWhere((e) => e.ad.contains('Denizli') || e.ad.contains('DENİZLİ'));
    final ilce = (await Tkgm.ilceler(il.id)).firstWhere((e) => e.ad.toLowerCase().contains('babada'));
    final m = (await Tkgm.mahalleler(ilce.id)).firstWhere((e) => e.ad.contains('Gündoğdu'));
    print('MAH ${m.ad}#${m.id}');
    for (final (a, p) in [('0', '100'), ('101', '1'), ('0', '500'), ('102', '5'), ('0', '1000'), ('110', '3')]) {
      try {
        final r = await Tkgm.parsel(m.id, a, p);
        print('BULUNDU $a/$p ${(r['properties'] as Map?)?['nitelik']}');
      } catch (e) {
        print('YOK $a/$p $e');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
