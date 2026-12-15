import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/logger.dart';

/// Result of an access request submission.
enum AccessRequestOutcome {
  /// Stored (or idempotent resubmit / honeypot — the EF answers 200 either way).
  ok,

  /// 429 `rate_limited` — too many requests from this IP / e-mail.
  rateLimited,

  /// 400 `invalid_email`.
  invalidEmail,

  /// 400 `ERR_CAPTCHA` (the app has no captcha client; only if the project forces it).
  captcha,

  /// 400 `invalid_body` / 413 `payload_too_large`.
  invalidInput,

  /// 500 `submit_failed` / `internal_error`, network errors, anything else.
  failed,
}

/// Submits an access request through the `submit-access-request` Edge Function.
///
/// The `access_requests` table is NOT writable by `anon` (insert grant + policy
/// removed 2026-11-12): the EF (service role) is the only way in. Same payload
/// as the web form (`request-access.component.ts`).
///
/// `source`: the EF accepts only `login | website | console` (anything else is
/// stored as `login`), so mobile sends `login` explicitly.
class AccessRequestService {
  AccessRequestService({required SupabaseClient supabase}) : _supabase = supabase;

  final SupabaseClient _supabase;

  static const String functionName = 'submit-access-request';
  static const String source = 'login';

  /// Localization key of the message for an [outcome].
  static String messageKeyFor(AccessRequestOutcome outcome) {
    switch (outcome) {
      case AccessRequestOutcome.ok:
        return 'auth.request_access.received_message';
      case AccessRequestOutcome.rateLimited:
        return 'auth.request_access.error_rate_limited';
      case AccessRequestOutcome.invalidEmail:
        return 'auth.request_access.error_invalid_email';
      case AccessRequestOutcome.captcha:
        return 'auth.request_access.error_captcha';
      case AccessRequestOutcome.invalidInput:
        return 'auth.request_access.error_invalid_input';
      case AccessRequestOutcome.failed:
        return 'auth.request_access.error';
    }
  }

  /// Maps an EF error (`{ error: '<code>' }` + HTTP status) to an outcome.
  static AccessRequestOutcome outcomeFor({int? status, Object? details}) {
    var code = '';
    Object? body = details;
    if (body is String) {
      try {
        body = jsonDecode(body);
      } catch (_) {
        body = null;
      }
    }
    if (body is Map && body['error'] is String) {
      code = body['error'] as String;
    }
    switch (code) {
      case 'rate_limited':
        return AccessRequestOutcome.rateLimited;
      case 'invalid_email':
        return AccessRequestOutcome.invalidEmail;
      case 'ERR_CAPTCHA':
        return AccessRequestOutcome.captcha;
      case 'invalid_body':
      case 'payload_too_large':
        return AccessRequestOutcome.invalidInput;
    }
    if (status == 429) return AccessRequestOutcome.rateLimited;
    if (status == 413) return AccessRequestOutcome.invalidInput;
    return AccessRequestOutcome.failed;
  }

  /// Builds the EF body (empty optional fields are omitted).
  static Map<String, dynamic> buildBody({
    required String email,
    required String fullName,
    String? company,
    String? phone,
    String? message,
    required String platformCode,
    required String language,
  }) {
    String? clean(String? v) {
      final t = v?.trim();
      return (t == null || t.isEmpty) ? null : t;
    }

    return {
      'email': email.trim().toLowerCase(),
      'full_name': fullName.trim(),
      if (clean(company) != null) 'company': clean(company),
      if (clean(phone) != null) 'phone': clean(phone),
      if (clean(message) != null) 'message': clean(message),
      'platform_code': platformCode,
      'source': source,
      'language': language,
    };
  }

  Future<AccessRequestOutcome> submit({
    required String email,
    required String fullName,
    String? company,
    String? phone,
    String? message,
    required String platformCode,
    required String language,
  }) async {
    try {
      final response = await _supabase.functions.invoke(
        functionName,
        body: buildBody(
          email: email,
          fullName: fullName,
          company: company,
          phone: phone,
          message: message,
          platformCode: platformCode,
          language: language,
        ),
      );
      if (response.status >= 200 && response.status < 300) {
        return AccessRequestOutcome.ok;
      }
      return outcomeFor(status: response.status, details: response.data);
    } on FunctionException catch (e) {
      Logger.warning('submit-access-request failed (${e.status})');
      return outcomeFor(status: e.status, details: e.details);
    } catch (e) {
      Logger.error('submit-access-request error', e);
      return AccessRequestOutcome.failed;
    }
  }
}
