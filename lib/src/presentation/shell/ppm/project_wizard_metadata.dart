/// The `form_submissions.metadata` the PPM project wizard writes after creating a project.
///
/// The stored metadata is the base (the form-submit edge function, web and other screens put keys there that the
/// wizard does not show); the wizard changes only the keys it owns, same rule as the web side
/// (`mergeEditMetadata` in form-submit): a key the wizard sets is replaced, a key it clears is removed, every other
/// key stays.
Map<String, dynamic> mergeProjectWizardMetadata(
  Object? stored, {
  required String methodology,
  required String description,
}) {
  final merged = <String, dynamic>{
    if (stored is Map) ...stored.map((k, v) => MapEntry(k.toString(), v)),
  };
  merged['methodology'] = methodology;
  final desc = description.trim();
  if (desc.isEmpty) {
    merged.remove('description');
  } else {
    merged['description'] = desc;
  }
  return merged;
}
