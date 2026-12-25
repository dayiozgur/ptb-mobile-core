import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_core/src/core/storage/last_known.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../helpers/mem_cache.dart';
import '../../helpers/supabase_fakes.dart';
import 'fixflow_test_utils.dart';

/// The knowledge base: search and read, also without a connection.
void main() {
  late SupabaseHarness h;
  late MemCache cache;
  var now = DateTime.utc(2026, 12, 25, 7);
  const noNetwork = SocketException('gone');
  const refused = PostgrestException(message: 'no', code: '42501');

  Map<String, dynamic> row(String id, String title,
          [Map<String, dynamic> more = const {}]) =>
      {
        'id': id,
        'title': title,
        'status': 'published',
        'visibility': 'internal',
        'tags': const <String>[],
        'excerpt': '',
        'updated_at': '2026-12-01T10:00:00Z',
        ...more,
      };

  setUp(() {
    now = DateTime.utc(2026, 12, 25, 7);
    h = SupabaseHarness();
    cache = MemCache();
    h.stubRpc('fn_kb_search', result: [
      row('a1', 'Çözme adımları', const {'category': 'Soğutma'}),
      row('a2', 'Reset the router', const {
        'tags': ['wifi'],
        'excerpt': 'Hold the button for ten seconds.',
      }),
    ]);
    h.stubRpc('fn_kb_record_view');
    h.stubRpc('fn_kb_categories', result: [
      {'category': 'Soğutma', 'article_count': 1},
      {'category': null, 'article_count': 4},
    ]);
    h.stubFrom('kb_articles',
        result: row('a1', 'Çözme adımları', const {'body': '<p>x</p>'}));
  });

  FixflowKbService service({String user = 'me'}) => FixflowKbService(
        supabase: h.client,
        session: FixflowSession.fixed(userId: user, tenantId: 't1'),
        lastKnown: LastKnown(cache, now: () => now),
      );

  void unplug() {
    h.stubRpc('fn_kb_search', error: noNetwork);
    h.stubRpc('fn_kb_categories', error: noNetwork);
    h.stubFrom('kb_articles', error: noNetwork);
    now = now.add(const Duration(days: 2));
  }

  List<String> ids(List<KbArticle> articles) => [for (final a in articles) a.id];

  group('search', () {
    test('the words and the category go to the server', () async {
      await service().search(query: ' çöz ', category: 'Soğutma');
      expect(h.capturedRpcParams('fn_kb_search'),
          {'p_query': 'çöz', 'p_category': 'Soğutma', 'p_limit': 100});
      await service().search();
      expect(h.capturedRpcParams('fn_kb_search'), {'p_limit': 100});
    });

    test('a malformed row is left out', () async {
      h.stubRpc('fn_kb_search', result: [
        row('', 'no id'),
        row('b', ''),
        row('c', 'c', const {'status': 'secret'}),
        row('d', 'd', const {'visibility': 'nobody'}),
        row('e', 'e'),
      ]);
      expect(ids((await service().search()).articles), ['e']);
    });

    test('a refusal is thrown, not answered from the phone', () async {
      await service().search();
      h.stubRpc('fn_kb_search', error: refused);
      await expectLater(
          service().search(query: 'wifi'), throwsA(isA<PostgrestException>()));
      await expectLater(
          service().search(), throwsA(isA<PostgrestException>()));
    });

    test('without a connection: in the list of before, with its age',
        () async {
      await service().search();
      unplug();
      final all = await service().search();
      expect(ids(all.articles), ['a1', 'a2']);
      expect(all.savedAt, DateTime.utc(2026, 12, 25, 7));

      Future<List<String>> found(String words, [String? category]) async {
        final answer =
            await service().search(query: words, category: category);
        expect(answer.savedAt, DateTime.utc(2026, 12, 25, 7));
        return ids(answer.articles);
      }

      expect(await found('wif'), ['a2']); // a tag, the beginning of a word
      expect(await found('button router'), ['a2']); // every word, anywhere
      expect(await found('button çözme'), isEmpty);
      expect(await found('utton'), isEmpty); // not the middle of a word
      expect(await found('ÇÖZME'), ['a1']);
      expect(await found('', 'Soğutma'), ['a1']);
      expect(await found('wifi', 'Soğutma'), isEmpty);
    });

    test('a search does not replace the kept list', () async {
      await service().search();
      h.stubRpc('fn_kb_search', result: [row('a2', 'Reset the router')]);
      await service().search(query: 'reset');
      unplug();
      expect(ids((await service().search()).articles), ['a1', 'a2']);
    });
  });

  test('categories: an extra, never a reason to fail', () async {
    expect(await service().categories(), ['Soğutma']);
    unplug();
    expect(await service().categories(), ['Soğutma']);
    expect(await service(user: 'other').categories(), isEmpty);
  });

  group('an article', () {
    Future<void> counted(int times) async {
      await pumpEventQueue();
      verify(() => h.client.rpc<dynamic>('fn_kb_record_view',
          params: {'p_article': 'a1'})).called(times);
    }

    test('is read and its view counted', () async {
      final answer = (await service().read('a1'))!;
      expect(answer.article.body, '<p>x</p>');
      expect(answer.savedAt, isNull);
      expect(hasEq(h, 'kb_articles', 'id', 'a1'), isTrue);
      await counted(1);
    });

    test('a counter that fails does not disturb reading', () async {
      h.stubRpc('fn_kb_record_view', error: refused);
      expect((await service().read('a1'))!.article.id, 'a1');
      await counted(1);
    });

    test('a draft is not counted', () async {
      h.stubFrom('kb_articles',
          result: row('a1', 'x', const {'status': 'draft'}));
      expect((await service().read('a1'))!.article.isPublished, isFalse);
      await pumpEventQueue();
      verifyNever(() => h.client
          .rpc<dynamic>('fn_kb_record_view', params: any(named: 'params')));
    });

    test('that is not there', () async {
      h.stubFrom('kb_articles', result: null);
      expect(await service().read('a1'), isNull);
    });

    test('without a connection: as it was read, not counted again', () async {
      await service().read('a1');
      await counted(1);
      unplug();
      final answer = (await service().read('a1'))!;
      expect(answer.article.body, '<p>x</p>');
      expect(answer.savedAt, DateTime.utc(2026, 12, 25, 7));
      await pumpEventQueue();
      verifyNever(() => h.client
          .rpc<dynamic>('fn_kb_record_view', params: any(named: 'params')));
      await expectLater(
          service(user: 'other').read('a1'), throwsA(isA<SocketException>()));
    });
  });

  test('how many it helped', () {
    KbArticle votes(int yes, int no) => KbArticle.fromRow(
        row('a', 'a', {'helpful_yes': yes, 'helpful_no': no}))!;
    expect(votes(0, 0).helpfulPercent, isNull);
    expect(votes(2, 1).helpfulPercent, 67);
  });
}
