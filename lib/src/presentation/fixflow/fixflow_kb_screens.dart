import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

import '../../core/fixflow/fixflow_kb_service.dart';
import '../../core/fixflow/fixflow_services.dart';
import '../../core/localization/translate_or.dart';
import '../../core/utils/url_actions.dart';
import '../widgets/feedback/answer_view.dart';
import '../widgets/feedback/app_badge.dart';
import '../widgets/feedback/app_empty_state.dart';
import 'fixflow_common.dart';

/// What is worth a mark: an article that is not published, and one the
/// customer reads as well.
List<Widget> _marks(KbArticle a) => [
      if (!a.isPublished)
        IntrinsicWidth(
          child: AppBadge(
            label: a.status == 'draft'
                ? tOr('fixflow.kb.status_draft', 'Draft')
                : tOr('fixflow.kb.status_archived', 'Archived'),
            variant: AppBadgeVariant.warning,
            size: AppBadgeSize.small,
          ),
        ),
      if (a.visibility == 'customer')
        IntrinsicWidth(
          child: AppBadge(
            label: tOr('fixflow.kb.visibility_customer',
                'Customers can see it'),
            variant: AppBadgeVariant.info,
            size: AppBadgeSize.small,
          ),
        ),
    ];

/// **Knowledge base** (`/fixflow/kb`): search and read.
class FixflowKbScreen extends StatefulWidget {
  const FixflowKbScreen({super.key, this.clock});

  final DateTime Function()? clock;

  @override
  State<FixflowKbScreen> createState() => _FixflowKbScreenState();
}

class _FixflowKbScreenState extends State<FixflowKbScreen> {
  final _view = GlobalKey<AnswerViewState<List<KbArticle>>>();
  final _words = TextEditingController();
  Timer? _typing;
  List<String> _categories = const [];
  ({String words, String? category}) _question = (words: '', category: null);

  @override
  void initState() {
    super.initState();
    FixflowServices.kb.categories().then((c) {
      if (mounted) setState(() => _categories = c);
    });
  }

  @override
  void dispose() {
    _typing?.cancel();
    _words.dispose();
    super.dispose();
  }

  void _typed(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 300), _search);
  }

  void _search() {
    _typing?.cancel();
    setState(() => _question =
        (words: _words.text.trim(), category: _question.category));
  }

  Future<({List<KbArticle> value, DateTime? savedAt})> _read() async {
    final answer = await FixflowServices.kb
        .search(query: _question.words, category: _question.category);
    return (value: answer.articles, savedAt: answer.savedAt);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(tOr('fixflow.kb.title', 'Knowledge base')),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: tOr('common.refresh', 'Refresh'),
              onPressed: () => _view.currentState?.refresh(),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: TextField(
                key: const Key('fixflow_kb_search'),
                controller: _words,
                onChanged: _typed,
                onSubmitted: (_) => _search(),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: tOr('fixflow.kb.search_label', 'Search articles'),
                  hintText: tOr('fixflow.kb.search_placeholder',
                      'Search title, tags or text'),
                ),
              ),
            ),
            if (_categories.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    for (final c in _categories)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilterChip(
                          label: Text(c),
                          selected: _question.category == c,
                          onSelected: (on) => setState(() => _question = (
                                words: _question.words,
                                category: on ? c : null,
                              )),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: AnswerView<List<KbArticle>>(
                key: _view,
                clock: widget.clock,
                request: _question,
                read: _read,
                builder: _rows,
              ),
            ),
          ],
        ),
      );

  List<Widget> _rows(BuildContext context, List<KbArticle> articles) {
    if (articles.isEmpty) {
      return [
        AppEmptyState(
          icon: Icons.menu_book_outlined,
          title: _question.words.isEmpty && _question.category == null
              ? tOr('fixflow.kb.empty', 'No articles yet.')
              : tOr('fixflow.kb.empty_search',
                  'No article matches this search.'),
        ),
      ];
    }
    final theme = Theme.of(context);
    return [
      for (final a in articles)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('fixflow_kb_row_${a.id}'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => FixflowKbArticleScreen(
                    articleId: a.id, clock: widget.clock))),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.title, style: theme.textTheme.titleSmall),
                  if (a.excerpt.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(a.excerpt,
                          maxLines: 3, overflow: TextOverflow.ellipsis),
                    ),
                  const SizedBox(height: 4),
                  FixflowNote([
                    if (a.category case final c?) c,
                    fixflowDate(a.updatedAt),
                  ].where((s) => s.isNotEmpty).join(' · ')),
                  Wrap(spacing: 8, runSpacing: 4, children: _marks(a)),
                ],
              ),
            ),
          ),
        ),
    ];
  }
}

/// One article (`/fixflow/kb/<id>`).
class FixflowKbArticleScreen extends StatefulWidget {
  const FixflowKbArticleScreen(
      {super.key, required this.articleId, this.clock});

  final String articleId;
  final DateTime Function()? clock;

  @override
  State<FixflowKbArticleScreen> createState() => _FixflowKbArticleScreenState();
}

class _FixflowKbArticleScreenState extends State<FixflowKbArticleScreen> {
  final _view = GlobalKey<AnswerViewState<KbArticle?>>();

  Future<({KbArticle? value, DateTime? savedAt})> _read() async {
    final answer = await FixflowServices.kb.read(widget.articleId);
    return (value: answer?.article, savedAt: answer?.savedAt);
  }

  /// A link of the article opens outside the app: only what a page or a
  /// person can be reached by.
  Future<bool> _follow(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !const {'https', 'http', 'mailto', 'tel'}.contains(uri.scheme)) {
      return true;
    }
    if (!await UrlActions.openUri(url) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(tOr('fixflow.mobile.no_app',
              'There is no app on this phone for that.'))));
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(tOr('breadcrumb.fixflow_kb_edit', 'Article')),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: tOr('common.refresh', 'Refresh'),
              onPressed: () => _view.currentState?.refresh(),
            ),
          ],
        ),
        body: AnswerView<KbArticle?>(
          key: _view,
          clock: widget.clock,
          read: _read,
          builder: _page,
        ),
      );

  List<Widget> _page(BuildContext context, KbArticle? a) {
    if (a == null) {
      return [
        AppEmptyState(
          icon: Icons.menu_book_outlined,
          title: tOr('fixflow.kb.not_found',
              'Article not found, or you may not see it.'),
        ),
      ];
    }
    final theme = Theme.of(context);
    return [
      Text(a.title, style: theme.textTheme.titleLarge),
      const SizedBox(height: 4),
      FixflowNote([
        if (a.category case final c?) c,
        if (a.updatedAt case final at?)
          tOr('fixflow.kb.updated_on', 'Updated {{date}}',
              params: {'date': fixflowDateTime(at)}),
        if (a.helpfulPercent case final p?)
          '${tOr('fixflow.kb.col_helpful', 'Helpful')} $p%',
      ].join(' · ')),
      Wrap(spacing: 8, runSpacing: 4, children: _marks(a)),
      const SizedBox(height: 12),
      HtmlWidget(
        a.body,
        textStyle: theme.textTheme.bodyLarge,
        onTapUrl: _follow,
      ),
      if (a.tags.isNotEmpty) ...[
        const SizedBox(height: 16),
        FixflowNote(a.tags.map((t) => '#$t').join('  ')),
      ],
    ];
  }
}
