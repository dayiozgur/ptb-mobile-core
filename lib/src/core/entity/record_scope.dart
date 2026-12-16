import 'package:supabase_flutter/supabase_flutter.dart';

/// Types whose SENT forms count as records (web `RecordRightsPolicy.
/// sentFormsAreRecords`): the list shows promoted rows (`is_standalone`) and
/// the forms that were sent (status other than `draft`). Every other type
/// lists promoted rows only.
const Set<String> sentFormRecordTypes = {'hr_advance', 'hr_expense'};

/// The `or` filter of the web `RECORDS_AND_SENT_FORMS`.
const String recordsAndSentForms = 'is_standalone.eq.true,status.neq.draft';

/// Limits a `form_submissions` list query to the rows the list shows: promoted
/// rows, plus sent forms for [sentFormRecordTypes].
PostgrestFilterBuilder<T> applyRecordScope<T>(
  PostgrestFilterBuilder<T> query,
  String entityType,
) {
  return sentFormRecordTypes.contains(entityType)
      ? query.or(recordsAndSentForms)
      : query.eq('is_standalone', true);
}
