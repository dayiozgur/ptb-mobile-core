import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/src/presentation/shell/ppm/project_wizard_metadata.dart';

void main() {
  test('keys the wizard does not know survive the save', () {
    final out = mergeProjectWizardMetadata(
      {'recordFields': {'assignee': 'u1'}, 'budget': 5, 'methodology': 'kanban'},
      methodology: 'scrum',
      description: 'd',
    );
    expect(out['recordFields'], {'assignee': 'u1'});
    expect(out['budget'], 5);
    expect(out['methodology'], 'scrum');
    expect(out['description'], 'd');
  });

  test('a cleared description is removed, not stored as null', () {
    final out = mergeProjectWizardMetadata(
      {'description': 'old', 'x': 1},
      methodology: 'kanban',
      description: '  ',
    );
    expect(out.containsKey('description'), isFalse);
    expect(out['x'], 1);
  });

  test('null or non-map stored metadata starts empty', () {
    expect(
      mergeProjectWizardMetadata(null, methodology: 'scrum', description: ''),
      {'methodology': 'scrum'},
    );
    expect(
      mergeProjectWizardMetadata([1], methodology: 'scrum', description: ''),
      {'methodology': 'scrum'},
    );
  });
}
