import 'dart:convert';

import 'models/form_field.dart';

/// "One choice per row" matrix (radio matrix): the rows and the choices live
/// in `options.rows` / `options.cols`. Stored value:
/// `{ "<row value>": "<choice value>" }` — a row without an answer is left
/// out. Same contract as the web (`libs/@ptb/forms` → `matrix-choice.ts`).
/// The grid-style matrix (`metadata.columns`) is a different shape and is not
/// handled here.
class MatrixChoiceShape {
  final List<FieldOption> rows;
  final List<FieldOption> cols;
  const MatrixChoiceShape(this.rows, this.cols);
}

/// The rows / choices of a field, or `null` when it is not a choice matrix
/// (not `matrix_input`, no `options.rows` + `options.cols`, or a grid matrix
/// with `metadata.columns`).
MatrixChoiceShape? matrixChoiceShape(FormField field) {
  if (field.fieldType != 'matrix_input') return null;
  final o = field.options;
  if (o.rows.isEmpty || o.cols.isEmpty) return null;
  if (field.metadata?['columns'] is List) return null;
  return MatrixChoiceShape(o.rows, o.cols);
}

/// A stored / submitted value as an answer map: an object, or the JSON text a
/// text column hands back (`value_text`). Non-string answers are dropped.
Map<String, String> parseMatrixChoiceValue(dynamic raw) {
  var v = raw;
  if (v is String && v.trim().startsWith('{')) {
    try {
      v = jsonDecode(v);
    } catch (_) {
      return const {};
    }
  }
  if (v is! Map) return const {};
  final out = <String, String>{};
  v.forEach((row, col) {
    if (col is String && col.isNotEmpty) out[row.toString()] = col;
  });
  return out;
}

/// Required rule: every row has an answer that is one of the choices.
bool isMatrixChoiceComplete(MatrixChoiceShape shape, dynamic raw) {
  final answers = parseMatrixChoiceValue(raw);
  return shape.rows.every(
      (r) => shape.cols.any((c) => c.value == answers[r.value.toString()]));
}
