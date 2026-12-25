import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_ppm/features/worklog/ppm_entity_actions.dart';

/// Hours and points can be entered on everything the server counts as work
/// (`fn_ppm_work_type_codes`): errors and work packages were left out.
void main() {
  testWidgets('each kind of work has points and hours, a project has not',
      (tester) async {
    registerPpmEntityActions();
    late BuildContext context;
    await tester.pumpWidget(Builder(builder: (c) {
      context = c;
      return const SizedBox();
    }));
    List<IconData> actions(String type) => [
          for (final w in EntityDetailExtensions.actionsFor(
              context,
              type,
              GenericEntity(id: 'r-1', entityType: type, subject: 'Work'),
              () async {}))
            (w as AppIconButton).icon,
        ];
    expect(kPpmWorkTypes,
        {'epic', 'story', 'task', 'bug', 'is_paketi', 'sub_task'});
    for (final type in kPpmWorkTypes) {
      expect(actions(type), [Icons.numbers, Icons.timer_outlined],
          reason: type);
    }
    expect(actions('project'), isEmpty);
  });
}
