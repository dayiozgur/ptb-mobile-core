/// The `form-submit` Edge Function refuses values with HTTP 200:
/// `{ success: true, data: { valid: false, errors: { <field code>: [text] } } }`.
/// Such an answer is NOT a saved record. [FormSubmitAnswer.read] is the one
/// reader of the answer for every caller (form screen, offline replay,
/// CRM convert): it returns the saved data or throws.
class FormSubmitRefused implements Exception {
  /// Field code → refusal texts of the server.
  final Map<String, List<String>> fieldErrors;

  const FormSubmitRefused(this.fieldErrors);

  /// The first text, for one-line notices and logs.
  String get firstMessage {
    for (final texts in fieldErrors.values) {
      if (texts.isNotEmpty) return texts.first;
    }
    return 'form-submit refused the values';
  }

  @override
  String toString() => 'FormSubmitRefused($fieldErrors)';
}

class FormSubmitAnswer {
  const FormSubmitAnswer._();

  /// The data of a saved answer. Throws [FormSubmitRefused] for a refused
  /// value answer, an [Exception] for `success == false` or a payload that is
  /// not a map.
  static Map<String, dynamic> read(dynamic data) {
    if (data is! Map<String, dynamic>) {
      throw Exception('form-submit returned unexpected payload: $data');
    }
    if (data['success'] == false) {
      final error = data['error'];
      throw Exception('form-submit failed: ${error ?? 'unknown error'}');
    }
    final inner = data['data'];
    final body = inner is Map<String, dynamic> ? inner : data;
    if (body['valid'] == false) {
      throw FormSubmitRefused(_errorsOf(body['errors']));
    }
    return body;
  }

  static Map<String, List<String>> _errorsOf(dynamic raw) {
    final out = <String, List<String>>{};
    if (raw is Map) {
      raw.forEach((code, texts) {
        final list = texts is List
            ? [for (final t in texts) t.toString()]
            : [texts.toString()];
        out[code.toString()] = list;
      });
    }
    return out;
  }
}
