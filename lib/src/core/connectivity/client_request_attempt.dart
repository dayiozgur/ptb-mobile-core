import 'dart:convert';

import 'package:uuid/uuid.dart';

/// The request id of the write a screen is trying to make (web
/// `ClientRequestAttempt`). The server answers a repeated `clientRequestId`
/// with the record of the first send instead of writing a second one, so the
/// id stays the same while the same thing is being saved (the answer was lost
/// and the person presses "save" again) and changes as soon as something else
/// is being saved.
///
/// One instance per write action of a screen; call [idFor] before every send.
class ClientRequestAttempt {
  String? _id;
  String? _fingerprint;

  /// The id to send for [payload] (what is being saved; JSON-like).
  String idFor(Object payload) {
    final fingerprint = jsonEncode(payload, toEncodable: (o) => '$o');
    final id = _id;
    if (id != null && fingerprint == _fingerprint) return id;
    _fingerprint = fingerprint;
    return _id = const Uuid().v4();
  }
}
