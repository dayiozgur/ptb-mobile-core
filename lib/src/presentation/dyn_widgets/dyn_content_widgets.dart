import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'dyn_w3_common.dart';
import 'dyn_widget_helpers.dart';

/// Side effects of the content widgets (open a link, open the web app).
/// Static hooks so widget tests never reach a platform channel.
class DynContentActions {
  DynContentActions._();

  /// Opens an https address. Default: the system browser.
  static Future<bool> Function(String url) openUrl = UrlActions.openUrl;

  /// Opens a web URL of the app (the "view on web" card).
  static Future<bool> Function(Uri url) openWeb = ComingSoonScreen.openOnWeb;
}

/// Only an absolute https address with a host passes (no http, no
/// `javascript:`, `data:`, relative path or userinfo).
Uri? dynSafeHttps(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  if (s.isEmpty || s.length > 2000) return null;
  final u = Uri.tryParse(s);
  if (u == null || u.scheme != 'https' || u.host.isEmpty) return null;
  if (u.userInfo.isNotEmpty) return null;
  return u;
}

String _cfgText(Map<String, dynamic> c, String k) {
  final v = c[k];
  return v is String ? v.trim() : '';
}

/// Single entry point of the "content" widget renderers (cheap web types that
/// need no data source, plus sparkline).
class DynContentWidget {
  DynContentWidget._();

  static const Set<String> types = {
    'spacer',
    'button',
    'image',
    'markdown',
    'notes',
    'greeting',
    'countdown',
    'link_list',
    'kpi_trend',
    'sparkline',
  };

  static bool handles(String type) => types.contains(type);

  static Widget build({
    required String type,
    required List<Map<String, dynamic>> rows,
    required Map<String, dynamic> config,
    required bool hasSource,
    String? label,
    String? greetingName,
  }) {
    switch (type) {
      case 'spacer':
        return DynSpacerWidget(config);
      case 'button':
        return DynButtonWidget(config, label: label);
      case 'image':
        return DynImageWidget(config, label: label);
      case 'markdown':
        return DynMarkdownWidget(config);
      case 'notes':
        return DynNotesWidget(config);
      case 'greeting':
        return DynGreetingWidget(config, name: greetingName);
      case 'countdown':
        return DynCountdownWidget(config, label: label);
      case 'link_list':
        return DynLinkListWidget(config, label: label);
      case 'kpi_trend':
        return DynKpiTrendWidget(config, label: label);
      case 'sparkline':
        return DynSparklineWidget(rows, config,
            hasSource: hasSource, label: label);
    }
    return const SizedBox.shrink();
  }
}

// ---------------------------------------------------------------------------
// Fallback: "view on web"
// ---------------------------------------------------------------------------

/// What an unknown or unsupported widget type becomes: a card that says so and
/// offers the web app (never an error). Without a web origin it only explains.
class DynViewOnWebCard extends StatelessWidget {
  final String type;
  final String? title;
  final String? subtitle;

  /// In-app path whose web twin is opened (default: the web root).
  final String? webPath;

  const DynViewOnWebCard({
    super.key,
    required this.type,
    this.title,
    this.subtitle,
    this.webPath,
  });

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final secondary = AppColors.textSecondary(b);
    final url = InAppRoute.webUrlFor(webPath ?? '/');
    final message = DynI18n.t('widgets.view_on_web.message',
        'This widget is not available in the app yet.');
    final open = DynI18n.t('common.open_on_web', 'Open on the web');
    return Semantics(
      container: true,
      label: '${title ?? type}. $message',
      child: DynWidgetCard(
        title: title,
        subtitle: subtitle,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Icon(Icons.desktop_windows_outlined,
                      size: AppSpacing.iconSizeSm, color: secondary),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(message,
                      style: AppTypography.withColor(
                          AppTypography.footnote, secondary)),
                ),
              ],
            ),
            if (url != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Semantics(
                button: true,
                label: open,
                excludeSemantics: true,
                child: TextButton.icon(
                  key: const ValueKey('view-on-web'),
                  onPressed: () => DynContentActions.openWeb(url),
                  icon: const Icon(Icons.open_in_new,
                      size: AppSpacing.iconSizeSm),
                  label: Text(open),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// spacer
// ---------------------------------------------------------------------------

/// Empty vertical space. `config.height` is a CSS length (`2rem`, `32px`).
class DynSpacerWidget extends StatelessWidget {
  final Map<String, dynamic> config;
  final double fallback;
  const DynSpacerWidget(this.config, {super.key, this.fallback = AppSpacing.lg});

  /// `2rem` / `1.5em` (16 px each) / `32px` / `32` → logical pixels, clamped
  /// to 0..400; null when unparsable.
  static double? parseHeight(Object? raw) {
    if (raw is num) return raw.toDouble().clamp(0, 400).toDouble();
    if (raw is! String) return null;
    final m = RegExp(r'^\s*(\d+(?:\.\d+)?)\s*(rem|em|px)?\s*$').firstMatch(raw);
    if (m == null) return null;
    final n = double.parse(m.group(1)!);
    final unit = m.group(2);
    final px = (unit == 'rem' || unit == 'em') ? n * 16 : n;
    return px.clamp(0, 400).toDouble();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
            height: parseHeight(config['height']) ?? fallback,
            width: double.infinity),
      );
}

// ---------------------------------------------------------------------------
// button
// ---------------------------------------------------------------------------

/// Web `button`: the label is the widget title; the action is
/// `config.clickRoute` (or `actionUrl`). An in-app path pushes the screen
/// (when the app has one, otherwise opens its web twin); an https address
/// opens in the browser. Anything else leaves the button disabled.
class DynButtonWidget extends StatelessWidget {
  final Map<String, dynamic> config;
  final String? label;
  const DynButtonWidget(this.config, {super.key, this.label});

  static String target(Map<String, dynamic> c) {
    final a = _cfgText(c, 'clickRoute');
    if (a.isNotEmpty) return a;
    final b = _cfgText(c, 'actionUrl');
    if (b.isNotEmpty) return b;
    return _cfgText(c, 'target');
  }

  static AppButtonVariant variantOf(String? v) {
    switch (v) {
      case 'secondary':
        return AppButtonVariant.secondary;
      case 'success':
        return AppButtonVariant.success;
      case 'danger':
        return AppButtonVariant.destructive;
      default:
        return AppButtonVariant.primary;
    }
  }

  void _press(BuildContext context, String t) {
    final https = dynSafeHttps(t);
    if (https != null) {
      DynContentActions.openUrl(https.toString());
      return;
    }
    if (!t.startsWith('/') || t.startsWith('//')) return;
    if (ScreenResolver.canOpen(t)) {
      // Resolved once: the route builder runs again whenever the app is drawn
      // again, and must not swap the open page for another answer.
      final screen = ScreenResolver.resolve(
          MenuItem(itemKey: '', title: label ?? '', path: t));
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));
      return;
    }
    final web = InAppRoute.webUrlFor(t);
    if (web != null) DynContentActions.openWeb(web);
  }

  @override
  Widget build(BuildContext context) {
    final t = target(config);
    final text = _cfgText(config, 'label').isNotEmpty
        ? _cfgText(config, 'label')
        : (label?.trim().isNotEmpty == true ? label!.trim() : '—');
    final usable = dynSafeHttps(t) != null ||
        (t.startsWith('/') && !t.startsWith('//'));
    return Align(
      alignment: Alignment.centerLeft,
      child: AppButton(
        label: text,
        isFullWidth: false,
        variant: variantOf(_cfgText(config, 'variant')),
        onPressed: usable ? () => _press(context, t) : null,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// image
// ---------------------------------------------------------------------------

/// Web `image`: `config.src` (https only), `config.alt`. Without a safe
/// address nothing is fetched and a quiet placeholder is shown.
class DynImageWidget extends StatelessWidget {
  final Map<String, dynamic> config;
  final String? label;
  const DynImageWidget(this.config, {super.key, this.label});

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final src = dynSafeHttps(config['src'] ?? config['target']);
    final alt = _cfgText(config, 'alt').isNotEmpty
        ? _cfgText(config, 'alt')
        : _cfgText(config, 'text').isNotEmpty
            ? _cfgText(config, 'text')
            : (label ?? '');
    final secondary = AppColors.textSecondary(b);
    Widget placeholder(IconData icon) => Container(
          constraints: const BoxConstraints(minHeight: AppSpacing.xxl),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.border(b)),
            borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          ),
          child: Icon(icon, color: secondary),
        );
    if (src == null) {
      return Semantics(
          container: true, label: alt, child: placeholder(Icons.image_outlined));
    }
    return Semantics(
      image: true,
      label: alt,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        child: Image.network(
          src.toString(),
          fit: BoxFit.cover,
          width: double.infinity,
          excludeFromSemantics: true,
          errorBuilder: (_, __, ___) => placeholder(Icons.broken_image_outlined),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// markdown
// ---------------------------------------------------------------------------

const int kDynMarkdownMaxChars = 20000;

/// Sanitised Markdown: headings, lists, paragraphs, **bold**, *italic*,
/// `code`, [links](https://…). Everything else, raw HTML included, is drawn as
/// literal text (a [Text] never interprets markup); links open only when https.
class DynMarkdownWidget extends StatefulWidget {
  final Map<String, dynamic> config;
  const DynMarkdownWidget(this.config, {super.key});

  @override
  State<DynMarkdownWidget> createState() => _DynMarkdownWidgetState();
}

class _DynMarkdownWidgetState extends State<DynMarkdownWidget> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  void _reset() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  static final _inline = RegExp(
      r'\*\*(.+?)\*\*|__(.+?)__|\*(.+?)\*|`([^`]+)`|\[([^\]]+)\]\(([^)\s]+)\)');

  List<InlineSpan> _spans(String text, TextStyle base) {
    final out = <InlineSpan>[];
    var i = 0;
    for (final m in _inline.allMatches(text)) {
      if (m.start > i) out.add(TextSpan(text: text.substring(i, m.start)));
      if (m.group(1) != null || m.group(2) != null) {
        out.add(TextSpan(
            text: m.group(1) ?? m.group(2),
            style: const TextStyle(fontWeight: FontWeight.w700)));
      } else if (m.group(3) != null) {
        out.add(TextSpan(
            text: m.group(3),
            style: const TextStyle(fontStyle: FontStyle.italic)));
      } else if (m.group(4) != null) {
        out.add(TextSpan(
            text: m.group(4),
            style: const TextStyle(fontFamily: 'monospace')));
      } else {
        final url = dynSafeHttps(m.group(6));
        if (url == null) {
          out.add(TextSpan(text: m.group(5)));
        } else {
          final r = TapGestureRecognizer()
            ..onTap = () => DynContentActions.openUrl(url.toString());
          _recognizers.add(r);
          out.add(TextSpan(
            text: m.group(5),
            style: TextStyle(
                color: AppColors.primary,
                decoration: TextDecoration.underline),
            recognizer: r,
          ));
        }
      }
      i = m.end;
    }
    if (i < text.length) out.add(TextSpan(text: text.substring(i)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    _reset();
    var text = _cfgText(widget.config, 'content');
    if (text.isEmpty) text = _cfgText(widget.config, 'text');
    if (text.isEmpty) {
      return DynHint(
          DynI18n.t('widgets.markdown.empty', 'No text to show.'));
    }
    final truncated = text.length > kDynMarkdownMaxChars;
    if (truncated) text = text.substring(0, kDynMarkdownMaxChars);
    final b = Theme.of(context).brightness;
    final primary = AppColors.textPrimary(b);
    final body = AppTypography.withColor(AppTypography.body, primary);
    final blocks = <Widget>[];
    final para = <String>[];

    void flush() {
      if (para.isEmpty) return;
      blocks.add(Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
        child: Text.rich(TextSpan(style: body, children: _spans(para.join(' '), body))),
      ));
      para.clear();
    }

    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trimRight();
      final h = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(line);
      final li = RegExp(r'^\s*(?:[-*+]|(\d+)[.)])\s+(.*)$').firstMatch(line);
      if (line.trim().isEmpty) {
        flush();
      } else if (h != null) {
        flush();
        final level = h.group(1)!.length;
        final style = AppTypography.withColor(
            level <= 2 ? AppTypography.title3 : AppTypography.headline,
            primary);
        blocks.add(Semantics(
          header: true,
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text.rich(
                TextSpan(style: style, children: _spans(h.group(2)!, style))),
          ),
        ));
      } else if (li != null) {
        flush();
        final marker = li.group(1) != null ? '${li.group(1)}.' : '•';
        blocks.add(Padding(
          padding: const EdgeInsets.only(
              left: AppSpacing.sm, bottom: AppSpacing.xxs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(child: Text('$marker ', style: body)),
              Expanded(
                child: Text.rich(TextSpan(
                    style: body, children: _spans(li.group(2)!, body))),
              ),
            ],
          ),
        ));
      } else {
        para.add(line.trim());
      }
    }
    flush();
    if (truncated) {
      blocks.add(DynNote(DynI18n.t('widgets.markdown.truncated',
          'The text was cut at {{max}} characters.',
          params: {'max': kDynMarkdownMaxChars})));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks,
    );
  }
}

// ---------------------------------------------------------------------------
// notes
// ---------------------------------------------------------------------------

/// Web `notes` keeps its text per user on the web page instance, which the app
/// does not read. Here it shows `config.text` when present, otherwise a
/// read-only hint (editing stays on the web).
class DynNotesWidget extends StatelessWidget {
  final Map<String, dynamic> config;
  const DynNotesWidget(this.config, {super.key});

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final secondary = AppColors.textSecondary(b);
    final text = _cfgText(config, 'text');
    final shown = text.isEmpty
        ? DynI18n.t('widgets.notes.placeholder_readonly',
            'Notes are written on the web for now.')
        : text;
    final body = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ExcludeSemantics(
            child: Icon(Icons.sticky_note_2_outlined,
                size: AppSpacing.iconSizeSm, color: AppColors.warning)),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(shown,
              style: AppTypography.withColor(
                  AppTypography.body, text.isEmpty ? secondary : AppColors.textPrimary(b))),
        ),
      ],
    );
    return Semantics(container: true, label: shown, child: ExcludeSemantics(child: body));
  }
}

// ---------------------------------------------------------------------------
// greeting
// ---------------------------------------------------------------------------

/// Time-of-day greeting with the first name, the time and today's date.
class DynGreetingWidget extends StatelessWidget {
  final Map<String, dynamic> config;
  final String? name;

  /// Clock override for tests.
  final DateTime Function()? now;
  const DynGreetingWidget(this.config, {super.key, this.name, this.now});

  /// 05-11 morning, 12-17 afternoon, 18-21 evening, else night.
  static String dayPart(int hour) {
    if (hour >= 5 && hour < 12) return 'morning';
    if (hour >= 12 && hour < 18) return 'afternoon';
    if (hour >= 18 && hour < 22) return 'evening';
    return 'night';
  }

  static const _fallback = {
    'morning': 'Good morning',
    'afternoon': 'Good afternoon',
    'evening': 'Good evening',
    'night': 'Good night',
  };

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final at = (now ?? DateTime.now)();
    final part = dayPart(at.hour);
    final showName = config['showName'] != false;
    final who = showName ? (name ?? '').trim() : '';
    final base = DynI18n.t('widgets.greeting.$part', _fallback[part]!);
    final greeting = who.isEmpty ? base : '$base, $who';
    final locale = Intl.defaultLocale;
    final time = DateFormat.Hm(locale).format(at);
    final date = DateFormat.MMMMEEEEd(locale).format(at);
    final primary = AppColors.textPrimary(b);
    final secondary = AppColors.textSecondary(b);
    return Semantics(
      container: true,
      label: '$greeting, $time, $date',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(greeting,
                style: AppTypography.withColor(AppTypography.headline, primary)),
            Text(time,
                style: AppTypography.withColor(AppTypography.largeTitle, primary)),
            Text(date,
                style: AppTypography.withColor(AppTypography.footnote, secondary)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// countdown
// ---------------------------------------------------------------------------

/// Days / hours / minutes (/ seconds) to `config.targetAt` (ISO 8601).
class DynCountdownWidget extends StatefulWidget {
  final Map<String, dynamic> config;
  final String? label;

  /// Clock override for tests.
  final DateTime Function()? now;
  const DynCountdownWidget(this.config, {super.key, this.label, this.now});

  /// Remaining parts at [nowMs] (done when the target has passed).
  static ({bool done, int days, int hours, int minutes, int seconds}) parts(
      int targetMs, int nowMs) {
    final diff = targetMs - nowMs;
    if (diff <= 0) return (done: true, days: 0, hours: 0, minutes: 0, seconds: 0);
    final s = diff ~/ 1000;
    return (
      done: false,
      days: s ~/ 86400,
      hours: (s % 86400) ~/ 3600,
      minutes: (s % 3600) ~/ 60,
      seconds: s % 60,
    );
  }

  @override
  State<DynCountdownWidget> createState() => _DynCountdownWidgetState();
}

class _DynCountdownWidgetState extends State<DynCountdownWidget> {
  Timer? _timer;
  late DateTime _now;

  DateTime? get _target {
    final raw = _cfgText(widget.config, 'targetAt');
    return raw.isEmpty ? null : DateTime.tryParse(raw);
  }

  DateTime _clock() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _now = _clock();
    _schedule();
  }

  @override
  void didUpdateWidget(DynCountdownWidget old) {
    super.didUpdateWidget(old);
    _now = _clock();
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final t = _target;
    if (t == null || !t.isAfter(_now)) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = _clock());
      if (!(_target?.isAfter(_now) ?? false)) _timer?.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final target = _target;
    if (target == null) {
      return DynHint(DynI18n.t('widgets.countdown.empty',
          'Set the target date and time in the widget settings.'));
    }
    final caption = _cfgText(widget.config, 'label');
    final p = DynCountdownWidget.parts(
        target.millisecondsSinceEpoch, _now.millisecondsSinceEpoch);
    final primary = AppColors.textPrimary(b);
    final secondary = AppColors.textSecondary(b);
    if (p.done) {
      final done = _cfgText(widget.config, 'doneText').isNotEmpty
          ? _cfgText(widget.config, 'doneText')
          : DynI18n.t('widgets.countdown.done', 'The time is up.');
      return Semantics(
        container: true,
        liveRegion: true,
        label: caption.isEmpty ? done : '$caption. $done',
        child: ExcludeSemantics(
          child: Text(done,
              style: AppTypography.withColor(AppTypography.headline, primary)),
        ),
      );
    }
    final showSeconds = widget.config['showSeconds'] != false;
    final units = <(String, String, int)>[
      ('days', 'Days', p.days),
      ('hours', 'Hours', p.hours),
      ('minutes', 'Minutes', p.minutes),
      if (showSeconds) ('seconds', 'Seconds', p.seconds),
    ];
    final labels = [
      for (final u in units)
        '${u.$3} ${DynI18n.t('widgets.countdown.${u.$1}', u.$2).toLowerCase()}'
    ];
    // Not a live region: a per-second announcement would be unusable.
    return Semantics(
      container: true,
      label: '${caption.isEmpty ? (widget.label ?? '') : caption} ${labels.join(', ')}'.trim(),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (caption.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Text(caption,
                    style: AppTypography.withColor(AppTypography.footnote, secondary)),
              ),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.sm,
              children: [
                for (final u in units)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${u.$3}',
                          style: AppTypography.withColor(
                              AppTypography.title2, primary)),
                      Text(DynI18n.t('widgets.countdown.${u.$1}', u.$2),
                          style: AppTypography.withColor(
                              AppTypography.caption1, secondary)),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// link_list
// ---------------------------------------------------------------------------

const int kDynLinkListMax = 30;

class DynLink {
  final String title;
  final Uri url;
  const DynLink(this.title, this.url);
}

/// One link per line, `Title | https://address` (an address alone shows its
/// host). Non-https lines are skipped and counted.
({List<DynLink> links, int skipped}) dynParseLinkLines(Object? raw,
    {int max = kDynLinkListMax}) {
  final links = <DynLink>[];
  var skipped = 0;
  final lines = raw is String
      ? raw.split(RegExp(r'\r?\n'))
      : raw is List
          ? raw.map((e) => '$e').toList()
          : const <String>[];
  for (final line in lines) {
    final s = line.trim();
    if (s.isEmpty) continue;
    if (links.length >= max) {
      skipped++;
      continue;
    }
    final i = s.lastIndexOf('|');
    final addr = i < 0 ? s : s.substring(i + 1).trim();
    final title = i < 0 ? '' : s.substring(0, i).trim();
    final url = dynSafeHttps(addr);
    if (url == null) {
      skipped++;
      continue;
    }
    links.add(DynLink(title.isEmpty ? url.host : title, url));
  }
  return (links: links, skipped: skipped);
}

class DynLinkListWidget extends StatelessWidget {
  final Map<String, dynamic> config;
  final String? label;
  const DynLinkListWidget(this.config, {super.key, this.label});

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final parsed = dynParseLinkLines(config['links'] ?? config['items']);
    final newTab = DynI18n.t('widgets.link_list.new_tab', 'opens in the browser');
    if (parsed.links.isEmpty && parsed.skipped == 0) {
      return DynHint(DynI18n.t('widgets.link_list.empty',
          'Add links in the widget settings.'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in parsed.links)
          Semantics(
            link: true,
            button: true,
            label: '${l.title}, $newTab',
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey('link:${l.url}'),
              onTap: () => DynContentActions.openUrl(l.url.toString()),
              child: ConstrainedBox(
                constraints:
                    const BoxConstraints(minHeight: AppSpacing.buttonHeightMd),
                child: Row(
                  children: [
                    Icon(Icons.open_in_new,
                        size: AppSpacing.iconSizeSm, color: AppColors.primary),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(l.title,
                          style: AppTypography.withColor(
                              AppTypography.body, AppColors.textPrimary(b))),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (parsed.skipped > 0)
          DynNote(DynI18n.t('widgets.link_list.skipped',
              '{{count}} entries were left out (only https addresses are shown).',
              params: {'count': parsed.skipped})),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// kpi_trend
// ---------------------------------------------------------------------------

/// `config`: title, value, unit, trendPct, series (numbers or "3,5,4").
class DynKpiTrendWidget extends StatelessWidget {
  final Map<String, dynamic> config;
  final String? label;
  const DynKpiTrendWidget(this.config, {super.key, this.label});

  static List<double> seriesOf(Object? raw) {
    final items = raw is String ? raw.split(',') : raw is List ? raw : const [];
    return [
      for (final e in items)
        if (DynWidgetHelpers.toNum('$e'.trim()) != null && e is! bool)
          DynWidgetHelpers.toNum('$e'.trim())!.toDouble()
    ];
  }

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final primary = AppColors.textPrimary(b);
    final secondary = AppColors.textSecondary(b);
    final title = _cfgText(config, 'title').isNotEmpty
        ? _cfgText(config, 'title')
        : (label ?? '');
    final value = DynWidgetHelpers.toNum(config['value']);
    final unit = _cfgText(config, 'unit');
    final trend = DynWidgetHelpers.toNum(config['trendPct']);
    final series = seriesOf(config['series']);
    final valueText = value == null
        ? '—'
        : '${DynWidgetHelpers.formatNumber(value)}${unit.isEmpty ? '' : ' $unit'}';
    final up = trend != null && trend > 0;
    final down = trend != null && trend < 0;
    final trendColor = up ? AppColors.success : down ? AppColors.error : secondary;
    final trendText = trend == null
        ? ''
        : '${up ? '+' : ''}${DynWidgetHelpers.formatNumber(trend)}%';
    final trendWord = up
        ? DynI18n.t('widgets.trend.up', 'up')
        : down
            ? DynI18n.t('widgets.trend.down', 'down')
            : DynI18n.t('widgets.trend.flat', 'flat');
    return Semantics(
      container: true,
      label: [
        if (title.isNotEmpty) title,
        valueText,
        if (trend != null) '$trendWord ${DynWidgetHelpers.formatNumber(trend.abs())}%',
      ].join(', '),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title.isNotEmpty)
              Text(title,
                  style: AppTypography.withColor(AppTypography.footnote, secondary)),
            Text(valueText,
                style: AppTypography.withColor(AppTypography.title1, primary)),
            if (trend != null)
              Row(
                children: [
                  Icon(up ? Icons.trending_up : down ? Icons.trending_down : Icons.trending_flat,
                      size: AppSpacing.iconSizeSm, color: trendColor),
                  const SizedBox(width: AppSpacing.xs),
                  Text(trendText,
                      style: AppTypography.withColor(AppTypography.footnote, trendColor)),
                ],
              ),
            if (series.length > 1) ...[
              const SizedBox(height: AppSpacing.sm),
              DynSparkline(series, color: trendColor == secondary ? AppColors.primary : trendColor),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// sparkline
// ---------------------------------------------------------------------------

/// A small painted trend (line | area | bar). Height follows the text scale.
class DynSparkline extends StatelessWidget {
  final List<double> data;
  final Color color;
  final String kind;
  const DynSparkline(this.data,
      {super.key, required this.color, this.kind = 'line'});

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.textScalerOf(context).scale(AppSpacing.xxl);
    return SizedBox(
      height: h,
      width: double.infinity,
      child: CustomPaint(
          painter: _SparkPainter(data, color, kind,
              AppColors.border(Theme.of(context).brightness))),
    );
  }
}

class _SparkPainter extends CustomPainter {
  final List<double> data;
  final Color color;
  final String kind;
  final Color baseline;
  _SparkPainter(this.data, this.color, this.kind, this.baseline);

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;
    final lo = data.reduce(math.min);
    final hi = data.reduce(math.max);
    final span = (hi - lo) == 0 ? 1.0 : hi - lo;
    const pad = 2.0;
    final w = size.width - pad * 2;
    final h = size.height - pad * 2;
    double x(int i) =>
        data.length == 1 ? size.width / 2 : pad + w * i / (data.length - 1);
    double y(double v) => pad + h - h * (v - lo) / span;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    if (kind == 'bar') {
      final bw = math.max(1.0, w / data.length * 0.7);
      final fill = Paint()..color = color;
      for (var i = 0; i < data.length; i++) {
        final top = y(data[i]);
        canvas.drawRect(
            Rect.fromLTRB(x(i) - bw / 2, top, x(i) + bw / 2, pad + h), fill);
      }
      return;
    }
    final path = Path()..moveTo(x(0), y(data[0]));
    for (var i = 1; i < data.length; i++) {
      path.lineTo(x(i), y(data[i]));
    }
    if (kind == 'area') {
      final area = Path.from(path)
        ..lineTo(x(data.length - 1), pad + h)
        ..lineTo(x(0), pad + h)
        ..close();
      canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.18));
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SparkPainter o) =>
      o.data != data || o.color != color || o.kind != kind;
}

/// Web `sparkline`: the last `maxPoints` values of `valueField` (or the first
/// numeric column) of the data source.
class DynSparklineWidget extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;
  final bool hasSource;
  final String? label;
  const DynSparklineWidget(this.rows, this.config,
      {super.key, required this.hasSource, this.label});

  @override
  Widget build(BuildContext context) {
    if (!hasSource) {
      return DynHint(DynI18n.t('widgets.not_configured',
          'Choose a data source in the widget settings.'));
    }
    final field = _cfgText(config, 'valueField');
    final all = DynMeasure.series(rows, field.isEmpty ? null : field)
        .map((n) => n.toDouble())
        .toList();
    if (all.isEmpty) {
      return DynHint(DynI18n.t('widgets.no_rows', 'No data to show.'));
    }
    final maxPts =
        (DynWidgetHelpers.toNum(config['maxPoints'])?.round() ?? 60).clamp(2, 200);
    final pts = all.length > maxPts ? all.sublist(all.length - maxPts) : all;
    final kindRaw = _cfgText(config, 'type');
    final kind = (kindRaw == 'area' || kindRaw == 'bar') ? kindRaw : 'line';
    final invert = config['invertTrend'] == true;
    final delta = pts.last - pts.first;
    final good = invert ? delta <= 0 : delta >= 0;
    final color = delta == 0
        ? AppColors.primary
        : good
            ? AppColors.success
            : AppColors.error;
    final b = Theme.of(context).brightness;
    final showLast = config['showLast'] != false;
    final unit = _cfgText(config, 'unit');
    final lastText =
        '${DynWidgetHelpers.formatNumber(pts.last)}${unit.isEmpty ? '' : ' $unit'}';
    final trendWord = delta == 0
        ? DynI18n.t('widgets.trend.flat', 'flat')
        : delta > 0
            ? DynI18n.t('widgets.trend.up', 'up')
            : DynI18n.t('widgets.trend.down', 'down');
    return Semantics(
      container: true,
      label: '${label ?? ''} $lastText, $trendWord, ${pts.length}'.trim(),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showLast)
              Text(lastText,
                  style: AppTypography.withColor(
                      AppTypography.title2, AppColors.textPrimary(b))),
            DynSparkline(pts, color: color, kind: kind),
          ],
        ),
      ),
    );
  }
}

/// [DynGreetingWidget] with the signed-in user's first name (looked up once;
/// no name when the profile is not available).
class DynGreetingTile extends StatefulWidget {
  final Map<String, dynamic> config;
  const DynGreetingTile(this.config, {super.key});

  @override
  State<DynGreetingTile> createState() => _DynGreetingTileState();
}

class _DynGreetingTileState extends State<DynGreetingTile> {
  String? _name;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      if (!sl.isRegistered<ProfileService>()) return;
      final p = await sl<ProfileService>().getProfileBundle();
      final first = (p?.firstName ?? p?.fullName?.split(' ').first ?? '').trim();
      if (mounted && first.isNotEmpty) setState(() => _name = first);
    } catch (_) {
      // Greeting without a name.
    }
  }

  @override
  Widget build(BuildContext context) =>
      DynGreetingWidget(widget.config, name: _name);
}
