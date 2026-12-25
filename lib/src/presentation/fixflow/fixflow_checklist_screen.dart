import 'package:flutter/material.dart';

import '../../core/connectivity/offline_sync_service.dart';
import '../../core/di/service_locator.dart';
import '../../core/entity/entity_data_service.dart';
import '../../core/entity/form_submit_answer.dart';
import '../../core/errors/access_errors.dart';
import '../../core/fixflow/fixflow_job.dart';
import '../../core/fixflow/fixflow_services.dart';
import '../../core/form/form_template_service.dart';
import '../../core/form/models/form_template.dart';
import '../../core/localization/translate_or.dart';
import '../../core/utils/logger.dart';
import '../dynamic_form/dynamic_form_widget.dart';
import '../shell/refused_writes.dart';
import '../widgets/feedback/answer_view.dart';
import '../widgets/feedback/app_confirm_dialog.dart';
import '../widgets/feedback/app_empty_state.dart';
import 'fixflow_common.dart';

/// The checklist of a job: the form its maintenance plan has bound to it, shown
/// by the generic form of the core. Filled in once; [answer] shows what was
/// stored. Pops with `true` when it was stored or kept on the phone.
class FixflowChecklistScreen extends StatefulWidget {
  const FixflowChecklistScreen({
    super.key,
    required this.job,
    required this.templateId,
    this.answer,
  });

  final FixflowJob job;
  final String templateId;
  final RecordFormAnswer? answer;

  @override
  State<FixflowChecklistScreen> createState() => _FixflowChecklistScreenState();
}

class _FixflowChecklistScreenState extends State<FixflowChecklistScreen> {
  bool _dirty = false;
  bool _sending = false;
  Map<String, List<String>> _serverErrors = const {};

  Future<({FormTemplate? value, DateTime? savedAt})> _read() async => (
        value: await sl<FormTemplateService>().getById(widget.templateId),
        // A form changes rarely, and the server checks what is sent with it.
        savedAt: null,
      );

  /// A picture that could not be uploaded is only a path on this phone: sent
  /// like that, nobody else could ever open it.
  static bool _onlyHere(Object? value) => switch (value) {
        {'path': final String path} => path.startsWith('/'),
        final List<dynamic> many => many.any(_onlyHere),
        _ => false,
      };

  static String _inWords(FormTemplate form, Map<String, dynamic> values) => [
        for (final f in form.allFields)
          if (values[f.code] case final v?
              when '$v'.isNotEmpty && v is! Map && v is! List)
            '${f.label}: $v',
      ].join('\n');

  Future<void> _send(FormTemplate form, Map<String, dynamic> values) async {
    if (_sending) return;
    final notSent = [
      for (final f in form.allFields)
        if (_onlyHere(values[f.code])) f.label,
    ];
    if (notSent.isNotEmpty) {
      await showRefusedNow(
          context,
          tOr('fixflow.mobile.checklist_file_missing',
              'Not uploaded yet: {what}. Pictures, files and signatures need a connection; add them again when there is one.',
              params: {'what': notSent.join(', ')}));
      return;
    }
    setState(() {
      _sending = true;
      _serverErrors = const {};
    });
    final typed = _inWords(form, values);
    try {
      final kept = await FixflowServices.writes.fillForm(
        entityType: widget.job.entityType,
        id: widget.job.id,
        templateId: form.id,
        values: values,
        typed: typed,
        code: widget.job.code,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(kept
              ? tOr('fixflow.mobile.entry_kept',
                  'Kept on this phone. It is sent when there is a connection.')
              : tOr('fixflow.pm.job.checklist_saved', 'Checklist saved'))));
      setState(() => _dirty = false);
      Navigator.of(context).pop(true);
    } on FormSubmitRefused catch (e) {
      // The form stays open with what was typed; the reasons stand at the
      // fields.
      if (!mounted) return;
      setState(() => _serverErrors = Map.of(e.fieldErrors));
    } catch (e) {
      Logger.warning('FixFlow checklist refused: $e');
      if (!mounted) return;
      setState(() => _sending = false);
      await showRefusedNow(
          context,
          e is OfflineWriteRejected && e.messageKey != null
              ? tOr(e.messageKey!, e.fallback ?? '', params: e.params)
              : AccessErrors.actionMessage(e,
                  fallback: tOr('fixflow.mobile.checklist_failed',
                      'The checklist could not be saved.')),
          typed: typed);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final answer = widget.answer;
    return UnsavedChangesGuard(
      hasChanges: _dirty && !_sending,
      child: Scaffold(
        appBar: AppBar(
            title: Text(tOr('fixflow.mobile.checklist', 'Checklist'))),
        body: AnswerView<FormTemplate?>(
          read: _read,
          builder: (_, form) => form == null
              ? [
                  AppEmptyState(
                    icon: Icons.checklist_outlined,
                    title: tOr('fixflow.mobile.checklist_gone',
                        'The form of this checklist is not there, or you may not see it.'),
                  ),
                ]
              : [
                  Text(form.name,
                      style: Theme.of(context).textTheme.titleLarge),
                  if (answer?.at case final at?) FixflowNote(fixflowDateTime(at)),
                  const SizedBox(height: 12),
                  DynamicFormWidget(
                    template: form,
                    initialValues: answer?.values,
                    viewMode: answer != null,
                    submitting: _sending,
                    serverErrors: _serverErrors,
                    onSubmit:
                        answer != null ? null : (values) => _send(form, values),
                    onDirtyChanged: (d) {
                      if (mounted && d != _dirty) setState(() => _dirty = d);
                    },
                  ),
                ],
        ),
      ),
    );
  }
}
