// Photo posts must show an animal (migration 028, Edge Function
// check-post-photo): what the app does with the answer.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kumpaw/services/pet_posts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late List<String> calls;

  SupabasePosts posts(http.Response Function() check) {
    calls = [];
    final client = MockClient((r) async {
      final path = r.url.path;
      http.Response ok(Object? body) => http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
        request: r,
      );
      if (path.endsWith('/functions/v1/check-post-photo')) {
        calls.add('check ${jsonDecode(r.body)['path']}'.split('.').first);
        final a = check();
        return http.Response(
          a.body,
          a.statusCode,
          headers: {'content-type': 'application/json'},
          request: r,
        );
      }
      if (path.endsWith('/rpc/create_pet_post')) {
        calls.add('post');
        return ok('post-1');
      }
      if (path.contains('/storage/v1/object')) {
        calls.add(r.method == 'DELETE' ? 'remove' : 'upload');
        return ok(r.method == 'DELETE' ? [] : {'Key': 'k', 'Id': 'i'});
      }
      return http.Response('unexpected $path', 500, request: r);
    });
    final db = SupabaseClient(
      'http://localhost',
      'anon',
      httpClient: client,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(db.dispose);
    return SupabasePosts(db, 'me');
  }

  PreparedMedia media(String kind) => PreparedMedia(
    kind: kind,
    bytes: Uint8List.fromList([1, 2, 3]),
    contentType: kind == 'video' ? 'video/mp4' : 'image/jpeg',
    extension: kind == 'video' ? 'mp4' : 'jpg',
  );

  test('animal in the photo: posted', () async {
    final p = posts(() => http.Response('{"animal":true}', 200));
    expect(await p.publishPost(petId: 'x', media: media('photo')), 'post-1');
    expect(calls, ['upload', startsWith('check me/p/'), 'post']);
  });

  test('no animal: refused with a clear message, file removed', () async {
    final p = posts(() => http.Response('{"animal":false}', 200));
    await expectLater(
      p.publishPost(petId: 'x', media: media('photo')),
      throwsA(
        isA<PostMediaError>().having(
          (e) => e.message,
          'message',
          contains('Tidak ada hewan yang terlihat'),
        ),
      ),
    );
    expect(calls, ['upload', startsWith('check me/p/'), 'remove']);
  });

  test('check unreachable: posted, the server keeps it hidden', () async {
    final p = posts(() => http.Response('{"error":"check failed"}', 500));
    expect(await p.publishPost(petId: 'x', media: media('photo')), 'post-1');
    expect(calls.last, 'post');
  });

  test('videos are not checked', () async {
    final p = posts(() => http.Response('{"animal":false}', 200));
    expect(await p.publishPost(petId: 'x', media: media('video')), 'post-1');
    expect(calls, ['upload', 'post']);
  });
}
