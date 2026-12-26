import 'package:flutter_test/flutter_test.dart';
import 'package:kumpaw/services/maps_link.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('positions are read from full links and coordinates', () {
    const place = LatLng(-6.2441, 106.8003);
    for (final text in [
      'https://www.google.com/maps/place/Klinik/@-6.2,106.9,17z/data=!3m1!8m2!3d-6.2441!4d106.8003',
      'https://www.google.com/maps/@-6.2441,106.8003,17z',
      'https://www.google.com/maps/search/?api=1&query=-6.2441%2C106.8003',
      'https://www.google.com/maps/search/-6.2441,+106.8003',
      'https://maps.google.com/?q=-6.2441,106.8003',
      'www.google.co.id/maps?q=-6.2441,106.8003',
      '-6.2441, 106.8003',
      '(-6.2441,106.8003)',
    ]) {
      expect(MapsLink.tryParse(text)?.point, place, reason: text);
    }
    expect(
      '${MapsLink.tryParse('-6.2441, 106.8003')!.url}',
      'https://www.google.com/maps/search/?api=1&query=-6.2441%2C106.8003',
    );
  });

  test('short links and shared text work, without a position', () {
    for (final text in [
      'https://maps.app.goo.gl/AbC123?g_st=ic',
      'Klinik Hewan Sehat\nhttps://maps.app.goo.gl/AbC123?g_st=ic',
      'maps.app.goo.gl/AbC123?g_st=ic',
      'HTTP://MAPS.APP.GOO.GL/AbC123?g_st=ic',
    ]) {
      final link = MapsLink.tryParse(text);
      expect('${link?.url}', 'https://maps.app.goo.gl/AbC123?g_st=ic');
      expect(link!.point, isNull);
    }
  });

  test('a position outside Indonesia is not used for the map', () {
    final link = MapsLink.tryParse(
      'https://www.google.com/maps/@48.85,2.29,17z',
    );
    expect(link, isNotNull);
    expect(link!.point, isNull);
  });

  test('anything else is refused', () {
    for (final text in [
      '',
      'Jl. Contoh 2',
      '48.85, 2.29',
      'https://evil.example/maps',
      'https://evil.example/https://www.google.com/maps/',
      'https://evil.example/google.com/maps/',
      'https://evil-google.com/maps/',
      'https://www.google.com.evil.example/maps/',
      'https://www.google.com@evil.example/maps/',
      'https://maps.app.goo.gl.evil.example/x',
      'https://www.google.com/url?q=https://evil.example',
      'https://maps.google.com/url?q=https://evil.example',
      'https://maps.app.goo.gl/',
      'javascript:alert(1)//google.com/maps/',
      'https://www.google.com/maps/${'a' * 1000}',
    ]) {
      expect(MapsLink.tryParse(text), isNull, reason: text);
    }
  });
}
