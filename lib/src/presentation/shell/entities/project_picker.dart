import 'dart:async';

import 'package:flutter/material.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// The project types the web lists in its "select a project first" picker
/// (`ppmCreateParentGate`, PROJECT_ROOT_TYPES).
const List<String> kProjectPickerTypes = ['project', 'arge_proje'];

/// A project the person chose.
class PickedProject {
  final String id;
  final String label;
  const PickedProject(this.id, this.label);
}

/// One page of the projects the signed-in person may see: the same read as the
/// project list ([EntityDataService.listEntities]: tenant, active, record
/// scope, platform), so a project the person cannot see is not offered.
/// A failed read throws (the picker shows an error with a retry, never "no
/// projects").
///
/// [offset] and [limit] count per project type, so a page holds up to [limit]
/// rows of EACH type and `hasMore` says whether any type had a full page.
Future<({List<PickedProject> projects, bool hasMore})> loadProjectPage({
  required int offset,
  required int limit,
  String? search,
}) async {
  final configs = sl<EntityConfigService>();
  final data = sl<EntityDataService>();
  final rows = <GenericEntity>[];
  var hasMore = false;
  for (final type in kProjectPickerTypes) {
    final config = await configs.getByCode(type);
    if (config == null) continue;
    final part = await data.listEntities(
      config,
      limit: limit,
      offset: offset,
      search: search,
    );
    rows.addAll(part);
    hasMore = hasMore || part.length >= limit;
  }
  rows.sort(
    (a, b) => _label(a).toLowerCase().compareTo(_label(b).toLowerCase()),
  );
  return (
    projects: [for (final r in rows) PickedProject(r.id, _label(r))],
    hasMore: hasMore,
  );
}

String _label(GenericEntity e) {
  final s = e.subject;
  if (s != null && s.isNotEmpty) return s;
  final c = e.code;
  return (c != null && c.isNotEmpty) ? c : e.id;
}

/// Opens the project picker; returns the chosen project or null.
Future<PickedProject?> showProjectPicker(BuildContext context) {
  return showModalBottomSheet<PickedProject>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _ProjectPickerSheet(),
  );
}

class _ProjectPickerSheet extends StatefulWidget {
  const _ProjectPickerSheet();

  @override
  State<_ProjectPickerSheet> createState() => _ProjectPickerSheetState();
}

class _ProjectPickerSheetState extends State<_ProjectPickerSheet> {
  static const _pageSize = 20;

  final _items = <PickedProject>[];
  Timer? _debounce;
  String _search = '';
  int _generation = 0;
  int _nextOffset = 0;
  bool _loading = true;
  bool _hasMore = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  String _t(String key, String fallback) {
    final v = sl<LocalizationService>().translate(key);
    return v == key ? fallback : v;
  }

  Future<void> _load({required bool reset}) async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _failed = false;
      if (reset) {
        _items.clear();
        _nextOffset = 0;
      }
    });
    try {
      final page = await loadProjectPage(
        offset: _nextOffset,
        limit: _pageSize,
        search: _search,
      );
      if (!mounted || generation != _generation) return; // a newer search
      setState(() {
        _items.addAll(page.projects);
        _hasMore = page.hasMore;
        _nextOffset += _pageSize;
        _loading = false;
      });
    } catch (e) {
      Logger.error('Project picker could not read the projects', e);
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _search = text.trim();
      _load(reset: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.7,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: AppSearchField(
                  placeholder: _t('common.search', 'Search...'),
                  onChanged: _onSearch,
                ),
              ),
              Expanded(child: _body()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_failed) {
      return Center(
        child: AppErrorView(
          message: _t(
            'agile.board.projects_load_error',
            'Projects could not be loaded',
          ),
          onRetry: () => _load(reset: true),
        ),
      );
    }
    if (_items.isEmpty) {
      if (_loading) {
        return const AppListSkeleton(itemCount: 5, showTrailing: false);
      }
      return Center(
        child: AppEmptyState(
          icon: Icons.folder_open_outlined,
          title: _t('entity.create.no_projects', 'No projects yet'),
        ),
      );
    }
    return ListView.builder(
      itemCount: _items.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == _items.length) {
          return Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: AppButton(
              label: _t('common.more', 'More'),
              isLoading: _loading,
              onPressed: _loading ? null : () => _load(reset: false),
            ),
          );
        }
        final p = _items[i];
        return ListTile(
          key: ValueKey('project-${p.id}'),
          title: Text(p.label),
          onTap: () => Navigator.of(context).pop(p),
        );
      },
    );
  }
}
