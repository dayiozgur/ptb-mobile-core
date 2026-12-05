import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

void main() {
  group('AccessRequestService.buildBody', () {
    test('same payload shape as the web form; source login; language set', () {
      final body = AccessRequestService.buildBody(
        email: '  User@Example.COM ',
        fullName: ' Ada ',
        company: '',
        phone: ' +900000000000 ',
        message: null,
        platformCode: 'FIXFLOW',
        language: 'de',
      );
      expect(body, {
        'email': 'user@example.com',
        'full_name': 'Ada',
        'phone': '+900000000000',
        'platform_code': 'FIXFLOW',
        'source': 'login',
        'language': 'de',
      });
    });
  });

  group('AccessRequestService.outcomeFor', () {
    test('maps EF error codes', () {
      expect(
        AccessRequestService.outcomeFor(
            status: 429, details: {'error': 'rate_limited'}),
        AccessRequestOutcome.rateLimited,
      );
      expect(
        AccessRequestService.outcomeFor(
            status: 400, details: '{"error":"invalid_email"}'),
        AccessRequestOutcome.invalidEmail,
      );
      expect(
        AccessRequestService.outcomeFor(
            status: 400, details: {'error': 'ERR_CAPTCHA'}),
        AccessRequestOutcome.captcha,
      );
      expect(
        AccessRequestService.outcomeFor(
            status: 413, details: {'error': 'payload_too_large'}),
        AccessRequestOutcome.invalidInput,
      );
      expect(
        AccessRequestService.outcomeFor(
            status: 400, details: {'error': 'invalid_body'}),
        AccessRequestOutcome.invalidInput,
      );
      expect(
        AccessRequestService.outcomeFor(
            status: 500, details: {'error': 'submit_failed'}),
        AccessRequestOutcome.failed,
      );
    });

    test('falls back on the HTTP status when the body is unreadable', () {
      expect(AccessRequestService.outcomeFor(status: 429, details: 'oops'),
          AccessRequestOutcome.rateLimited);
      expect(AccessRequestService.outcomeFor(status: 502, details: null),
          AccessRequestOutcome.failed);
    });
  });

  test('every outcome has a message key shipped in tr, en and de', () {
    for (final o in AccessRequestOutcome.values) {
      final key = AccessRequestService.messageKeyFor(o);
      for (final l in [AppLocale.turkish, AppLocale.english, AppLocale.german]) {
        expect(AppLocalizations.getTranslations(l)[key], isNotNull,
            reason: '$key missing for ${l.languageCode}');
      }
    }
  });
}
