import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../storage/cache_manager.dart';
import '../storage/last_known.dart';
import '../utils/logger.dart';
import 'fixflow_session.dart';

/// An article of the knowledge base: a row of the search (with [excerpt]) or
/// the whole article (with [body]).
class KbArticle {
  const KbArticle({
    required this.id,
    required this.title,
    required this.status,
    required this.visibility,
    this.category,
    this.tags = const [],
    this.excerpt = '',
    this.body = '',
    this.updatedAt,
    this.helpfulYes = 0,
    this.helpfulNo = 0,
  });

  final String id;
  final String title;

  /// `draft`, `published` or `archived`.
  final String status;

  /// `internal` or `customer`.
  final String visibility;
  final String? category;
  final List<String> tags;
  final String excerpt;

  /// HTML of the web's editor.
  final String body;
  final DateTime? updatedAt;
  final int helpfulYes;
  final int helpfulNo;

  bool get isPublished => status == 'published';

  /// Percent of the votes that say "it helped"; null while nobody voted.
  int? get helpfulPercent {
    final all = helpfulYes + helpfulNo;
    return all == 0 ? null : (helpfulYes / all * 100).round();
  }

  /// Null = malformed (web `toKbSummary`: no id, no title, a status or a
  /// visibility nobody knows); such a row is not shown.
  static KbArticle? fromRow(Map<dynamic, dynamic> r) {
    final id = r['id'], title = r['title'];
    final status = r['status'], visibility = r['visibility'];
    if (id is! String || id.isEmpty || title is! String || title.isEmpty) {
      return null;
    }
    if (!const {'draft', 'published', 'archived'}.contains(status) ||
        !const {'internal', 'customer'}.contains(visibility)) {
      return null;
    }
    return KbArticle(
      id: id,
      title: title,
      status: status as String,
      visibility: visibility as String,
      category: switch (r['category']) {
        final String c when c.isNotEmpty => c,
        _ => null,
      },
      tags: [
        for (final t in (r['tags'] as List?) ?? const [])
          if (t is String && t.isNotEmpty) t,
      ],
      excerpt: r['excerpt'] as String? ?? '',
      body: r['body'] as String? ?? '',
      updatedAt: DateTime.tryParse('${r['updated_at']}'),
      helpfulYes: (r['helpful_yes'] as num?)?.toInt() ?? 0,
      helpfulNo: (r['helpful_no'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Reads the knowledge base (web `KbService`): search by `fn_kb_search`, an
/// article from `kb_articles`; the database decides what a person sees.
///
/// Without a connection: an article that was opened on this phone, and the
/// list of all articles as it was last seen (searched on the phone, in title,
/// tags and excerpt).
class FixflowKbService {
  FixflowKbService({
    SupabaseClient? supabase,
    FixflowSession? session,
    LastKnown? lastKnown,
  })  : _supabase = supabase,
        _ownSession = session,
        _lastKnown = lastKnown;

  final SupabaseClient? _supabase;
  final FixflowSession? _ownSession;
  final LastKnown? _lastKnown;

  /// The most `fn_kb_search` gives.
  static const int limit = 100;

  static const String _columns =
      'id, title, body, category, tags, status, visibility, updated_at, '
      'helpful_yes, helpful_no';

  SupabaseClient get _db => _supabase ?? sl<SupabaseClient>();
  FixflowSession get _session => _ownSession ?? AppFixflowSession(_db);
  LastKnown get _store => _lastKnown ?? LastKnown(sl<CacheManager>());

  String _key(String what) =>
      'fixflow.kb.${_session.tenantId ?? '-'}.${_session.userId ?? '-'}.$what';

  /// The best matches for [query] first; without words the newest first.
  Future<({List<KbArticle> articles, DateTime? savedAt})> search(
      {String query = '', String? category}) async {
    final words = query.trim();
    Future<Object> ask({String? words, String? category}) async {
      final res = await _db.rpc<dynamic>('fn_kb_search', params: {
        if (words != null) 'p_query': words,
        if (category != null) 'p_category': category,
        'p_limit': limit,
      });
      return res is List ? res : const <dynamic>[];
    }

    if (words.isEmpty && category == null) {
      final all = await _store.ask(_key('list'), ask);
      return (articles: _articles(all.value), savedAt: all.savedAt);
    }
    // A search is asked, not kept: without a connection the phone looks
    // through the list it has.
    DateTime? savedAt;
    List<KbArticle> found;
    try {
      found = _articles(await ask(
          words: words.isEmpty ? null : words, category: category));
    } catch (e) {
      final all = await _store.ask(_key('list'), () async => throw e);
      savedAt = all.savedAt;
      found = [
        for (final a in _articles(all.value))
          if ((category == null || a.category == category) &&
              _matches(a, words))
            a,
      ];
    }
    return (articles: found, savedAt: savedAt);
  }

  static List<KbArticle> _articles(Object rows) => [
        for (final r in rows as List)
          if (KbArticle.fromRow(r as Map) case final a?) a,
      ];

  /// Every word begins a word of the article, as in `fn_kb_search`.
  static bool _matches(KbArticle a, String query) {
    final split = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
    final text = '${a.title} ${a.tags.join(' ')} ${a.excerpt}'
        .toLowerCase()
        .split(split);
    return query
        .toLowerCase()
        .split(split)
        .where((w) => w.length >= 2)
        .every((w) => text.any((t) => t.startsWith(w)));
  }

  /// The categories in use; empty when they cannot be read (the search works
  /// without them).
  Future<List<String>> categories() async {
    try {
      final answer = await _store.ask(_key('categories'), () async {
        final res = await _db.rpc<dynamic>('fn_kb_categories');
        return res is List ? res : const <dynamic>[];
      });
      return [
        for (final r in answer.value as List)
          if ((r as Map)['category'] case final String c when c.isNotEmpty) c,
      ];
    } catch (e) {
      Logger.warning('Knowledge base: categories not read: $e');
      return const [];
    }
  }

  /// One article; null = it is not there, or not for this person.
  Future<({KbArticle article, DateTime? savedAt})?> read(String id) async {
    final answer = await _store.ask(
        _key(id),
        () async =>
            await _db
                .from('kb_articles')
                .select(_columns)
                .eq('id', id)
                .maybeSingle() ??
            const <String, dynamic>{});
    final article = KbArticle.fromRow(answer.value as Map);
    if (article == null) return null;
    if (answer.savedAt == null && article.isPublished) {
      unawaited(_countView(id));
    }
    return (article: article, savedAt: answer.savedAt);
  }

  /// The web counts the view of a published article; a counter that fails
  /// must not disturb reading.
  Future<void> _countView(String id) async {
    try {
      await _db.rpc<dynamic>('fn_kb_record_view', params: {'p_article': id});
    } catch (e) {
      Logger.warning('Knowledge base: view not counted: $e');
    }
  }
}
