import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/src/core/reporting/report_query_service.dart';

void main() {
  group('ReportQueryService.buildBody', () {
    test('organizasyon yoksa organizationId anahtarı gönderilmez', () {
      final b = ReportQueryService.buildBody(dataSourceId: 'ds');
      expect(b.containsKey('organizationId'), isFalse);
      expect(b['dataSourceId'], 'ds');
      expect(b['queryConfig'], <String, dynamic>{});
      expect(b['filterValues'], <String, dynamic>{});
    });

    test('boş organizasyon gönderilmez', () {
      final b = ReportQueryService.buildBody(dataSourceId: 'ds', organizationId: '');
      expect(b.containsKey('organizationId'), isFalse);
    });

    test('organizasyon varsa gövdeye eklenir', () {
      final b = ReportQueryService.buildBody(dataSourceId: 'ds', organizationId: 'org-1');
      expect(b['organizationId'], 'org-1');
    });
  });

  group('ReportQueryService.parseMetaOrganizationId', () {
    test('çözümlenen id okunur', () {
      expect(
          ReportQueryService.parseMetaOrganizationId({
            'meta': {'organizationId': 'org-1'}
          }),
          'org-1');
    });
    test('null / eksik / bozuk meta -> null', () {
      expect(ReportQueryService.parseMetaOrganizationId({'meta': {'organizationId': null}}), isNull);
      expect(ReportQueryService.parseMetaOrganizationId({'meta': {}}), isNull);
      expect(ReportQueryService.parseMetaOrganizationId({'meta': 'x'}), isNull);
      expect(ReportQueryService.parseMetaOrganizationId([]), isNull);
    });
  });
}
