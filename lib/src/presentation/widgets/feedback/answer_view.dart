import 'package:flutter/material.dart';

import '../../../core/connectivity/connection_error.dart';
import '../../../core/localization/translate_or.dart';
import 'app_empty_state.dart';
import 'saved_answer_banner.dart';

/// Shows one answer of the server that is also kept on the phone: loading, not
/// readable (with "Retry"), how old a kept answer is, pull to refresh. A
/// refresh that fails leaves what is shown and says so.
///
/// A new [request] (other words in a search) asks again; the answer to an
/// earlier question never replaces that to a later one, and never stands for
/// it when the later one fails.
class AnswerView<T> extends StatefulWidget {
  const AnswerView({
    super.key,
    required this.read,
    required this.builder,
    this.request,
    this.clock,
  });

  final Future<({T value, DateTime? savedAt})> Function() read;

  /// What stands in the list below the banners.
  final List<Widget> Function(BuildContext context, T value) builder;
  final Object? request;
  final DateTime Function()? clock;

  @override
  State<AnswerView<T>> createState() => AnswerViewState<T>();
}

class AnswerViewState<T> extends State<AnswerView<T>> {
  ({T value, DateTime? savedAt})? _answer;
  Object? _error;
  bool _busy = true;
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(AnswerView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request) _ask(another: true);
  }

  /// Asks the server again (pull to refresh, the button of the page).
  Future<void> refresh() async {
    setState(() => _busy = true);
    await _ask();
  }

  Future<void> _ask({bool another = false}) async {
    final turn = ++_turn;
    _busy = true;
    try {
      final answer = await widget.read();
      if (!mounted || turn != _turn) return;
      setState(() {
        _answer = answer;
        _error = null;
        _busy = false;
      });
    } catch (e) {
      if (!mounted || turn != _turn) return;
      setState(() {
        if (another) _answer = null;
        _error = e;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final answer = _answer, error = _error;
    if (answer == null) {
      return Center(
        child: error == null || _busy
            ? const CircularProgressIndicator()
            : SingleChildScrollView(
                child: AppEmptyState(
                  icon: Icons.error_outline,
                  title: tOr('common.load_failed', 'This could not be loaded.'),
                  message: isConnectionError(error)
                      ? tOr('common.load_failed_connection',
                          'Check your connection and try again.')
                      : tOr('common.load_failed_server',
                          'The server did not give an answer. Try again later.'),
                  actionLabel: tOr('common.retry', 'Retry'),
                  onAction: refresh,
                ),
              ),
      );
    }
    return Column(
      children: [
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        if (answer.savedAt case final at?)
          SavedAnswerBanner(
              savedAt: at, now: (widget.clock ?? DateTime.now)()),
        if (error != null)
          MaterialBanner(
            key: const Key('answer_refresh_failed'),
            content: Text(tOr('common.refresh_failed',
                'This could not be refreshed. What you see is the answer from before.')),
            actions: [
              TextButton(
                  onPressed: refresh,
                  child: Text(tOr('common.retry', 'Retry'))),
            ],
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: refresh,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: widget.builder(context, answer.value),
            ),
          ),
        ),
      ],
    );
  }
}
