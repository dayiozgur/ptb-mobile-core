import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/fixflow/fixflow_models.dart';
import '../../core/time/app_clock.dart';
import 'fixflow_common.dart';

/// A chosen photo.
typedef FixflowPickedFile = ({Uint8List bytes, String name, String? mimeType});

/// Takes or chooses a photo (tests give their own).
typedef FixflowPhotoPicker = Future<FixflowPickedFile?> Function(
  ImageSource source,
);

/// Longest side of a photo that is sent, and its JPEG quality: a nameplate can
/// be read, and it is a tenth of what the camera takes.
const double kFixflowPhotoSide = 1600;
const int kFixflowPhotoQuality = 80;

/// The camera or the gallery of the phone. The photo is made smaller before
/// this app ever holds it.
Future<FixflowPickedFile?> fixflowPickPhoto(ImageSource source) async {
  final x = await ImagePicker().pickImage(
    source: source,
    maxWidth: kFixflowPhotoSide,
    maxHeight: kFixflowPhotoSide,
    imageQuality: kFixflowPhotoQuality,
  );
  if (x == null) return null;
  final mime = x.mimeType ??
      switch (x.name.split('.').last.toLowerCase()) {
        'png' => 'image/png',
        'heic' => 'image/heic',
        _ => 'image/jpeg',
      };
  return (bytes: await x.readAsBytes(), name: x.name, mimeType: mime);
}

/// Camera or gallery?
Future<ImageSource?> askPhotoSource(BuildContext context) =>
    showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(ffT('fixflow.mobile.take_photo', 'Take photo')),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(ffT(
                  'fixflow.mobile.choose_from_gallery', 'Choose from gallery')),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

/// One of the steps the server allows. A step that needs a filled-in form
/// first is shown, with the reason why it cannot be taken here.
Future<FixflowTransition?> pickStep(
        BuildContext context, List<FixflowTransition> steps) =>
    showModalBottomSheet<FixflowTransition>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                ffT('fixflow.mobile.change_status', 'Change status'),
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            for (final t in steps)
              ListTile(
                enabled: !t.requiresForm,
                leading: Icon(Icons.circle,
                    size: 14,
                    color:
                        t.toStatus.color ?? Theme.of(ctx).colorScheme.outline),
                title: Text(t.toStatus.name),
                subtitle: t.requiresForm
                    ? Text(ffT('fixflow.mobile.step_needs_form',
                        'A form has to be filled in for this step. Do it on the web.'))
                    : (t.name ?? '').isEmpty
                        ? null
                        : Text(t.name!),
                onTap: () => Navigator.of(ctx).pop(t),
              ),
          ],
        ),
      ),
    );

/// Confirms a step and asks for the comment; null = not taken, '' = without a
/// comment. A tap beside the form does not throw away what was typed.
Future<String?> askStepComment(BuildContext context, FixflowTransition step) =>
    showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _StepDialog(step),
    );

class _StepDialog extends StatefulWidget {
  const _StepDialog(this.step);

  final FixflowTransition step;

  @override
  State<_StepDialog> createState() => _StepDialogState();
}

class _StepDialogState extends State<_StepDialog> {
  final _comment = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  void _confirm() {
    final text = _comment.text.trim();
    if (widget.step.requiresComment && text.isEmpty) {
      setState(() => _error = ffT('fixflow.mobile.comment_required',
          'This change requires a comment.'));
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(ffT(
            'fixflow.mobile.change_status_to', 'Change status to "{status}"?',
            params: {'status': widget.step.toStatus.name})),
        content: TextField(
          key: const Key('fixflow_transition_comment'),
          controller: _comment,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: widget.step.requiresComment
                ? ffT('fixflow.mobile.comment_required_label',
                    'Comment (required)')
                : ffT('fixflow.mobile.comment_optional_label',
                    'Comment (optional)'),
            errorText: _error,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(ffT('common.cancel', 'Cancel')),
          ),
          FilledButton(
            key: const Key('fixflow_transition_confirm'),
            onPressed: _confirm,
            child: Text(ffT('common.confirm', 'Confirm')),
          ),
        ],
      );
}

/// Labour as it was entered: how long, on which day, what was done.
typedef FixflowLabourEntry = ({int minutes, DateTime day, String text});

Future<FixflowLabourEntry?> askLabour(BuildContext context) =>
    showDialog<FixflowLabourEntry>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _LabourDialog(),
    );

class _LabourDialog extends StatefulWidget {
  const _LabourDialog();

  @override
  State<_LabourDialog> createState() => _LabourDialogState();
}

class _LabourDialogState extends State<_LabourDialog> {
  final _minutes = TextEditingController();
  final _text = TextEditingController();
  DateTime _day = AppClock.todayDate();
  String? _error;

  @override
  void dispose() {
    _minutes.dispose();
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final m = int.tryParse(_minutes.text.trim());
    if (m == null || m <= 0) {
      setState(() => _error = ffT('fixflow.mobile.worklog_invalid',
          'Enter a positive number of minutes.'));
      return;
    }
    Navigator.of(context).pop((minutes: m, day: _day, text: _text.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(ffT('fixflow.mobile.log_work', 'Log work')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('fixflow_worklog_minutes'),
              controller: _minutes,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: ffT(
                    'fixflow.mobile.worklog_minutes', 'Time spent (minutes)'),
                errorText: _error,
              ),
            ),
            FixflowDayField(
              key: const Key('fixflow_worklog_day'),
              day: _day,
              onChanged: (d) => setState(() => _day = d),
            ),
            TextField(
              key: const Key('fixflow_worklog_desc'),
              controller: _text,
              maxLines: 3,
              decoration: InputDecoration(
                labelText:
                    ffT('fixflow.mobile.worklog_description', 'What was done?'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(ffT('common.cancel', 'Cancel')),
          ),
          FilledButton(
            key: const Key('fixflow_worklog_save'),
            onPressed: _save,
            child: Text(ffT('common.save', 'Save')),
          ),
        ],
      );
}

/// The day the work was done: today in the zone of the workspace, or a day
/// before it.
class FixflowDayField extends StatelessWidget {
  const FixflowDayField(
      {super.key, required this.day, required this.onChanged});

  final DateTime day;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () async {
          final today = AppClock.todayDate();
          final picked = await showDatePicker(
            context: context,
            initialDate: day,
            firstDate: DateTime(today.year - 1, today.month, today.day),
            lastDate: today,
          );
          if (picked != null) onChanged(picked);
        },
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: ffT('fixflow.mobile.work_day', 'Day of the work'),
            suffixIcon: const Icon(Icons.event_outlined),
          ),
          child: Text(AppClock.date(day)),
        ),
      );
}
