import 'dart:async';
import 'dart:io' show HttpException, SocketException, TlsException;

import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Did the server not answer (no network, a lost connection, a gateway without
/// a server behind it)? Then the last known data may be shown, and a write may
/// be held and sent again. Everything else IS an answer: a refusal, a missing
/// right, a wrong value.
bool isConnectionError(Object error) => switch (error) {
      SocketException() ||
      TlsException() ||
      HttpException() ||
      ClientException() ||
      TimeoutException() ||
      AuthRetryableFetchException() =>
        true,
      // The gateway's own answers; PostgREST uses SQLSTATE and PGRST codes.
      FunctionException(:final status) => _gateway.contains(status),
      PostgrestException(:final code) =>
        _gateway.contains(int.tryParse(code ?? '')),
      StorageException(:final statusCode) =>
        _gateway.contains(int.tryParse(statusCode ?? '')),
      _ => false,
    };

const Set<int?> _gateway = {502, 503, 504, 520, 521, 522, 523, 524};
