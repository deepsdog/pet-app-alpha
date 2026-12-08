import 'package:flutter_test/flutter_test.dart';
import 'package:petaround/services/demo_store.dart';
import 'package:petaround/models/pet.dart';

void main() {
  test('species and radius are both enforced', () {
    final s = DemoStore();
    expect(s.nearby('Dog', 1).map((p) => p.name), ['Milo']);
    expect(s.nearby('Fish', 5), isEmpty);
    s.dispose();
  });
  test('block hides pet and prevents messaging', () {
    final s = DemoStore();
    s.connect('1');
    s.send('1', 'hello');
    s.block('1');
    s.send('1', 'again');
    expect(s.requests, isEmpty);
    expect(s.messages['1'], isNull);
    expect(s.nearby('All', 50).any((p) => p.id == '1'), isFalse);
    s.dispose();
  });
  test('live is opt-in friends only and can be revoked', () {
    final s = DemoStore();
    s.startLive(30);
    expect(s.live, isFalse);
    s.setVisibility(VisibilityMode.friends);
    s.startLive(30);
    expect(s.live, isTrue);
    s.setVisibility(VisibilityMode.invisible);
    expect(s.live, isFalse);
    s.dispose();
  });
  test('multiple pets and local messages', () {
    final s = DemoStore();
    s.onboard('Alex');
    s.addPet('A', 'Dog', 'Mix', 2);
    s.addPet('B', 'Cat', 'Mix', 1);
    expect(s.myPets.length, 2);
    s.send('1', ' Hi ');
    expect(s.messages['1'], ['Hi']);
    s.dispose();
  });
}
