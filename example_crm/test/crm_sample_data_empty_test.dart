import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_crm/features/companies/crm_companies_screen.dart';
import 'package:protoolbag_crm/features/companies/crm_companies_service.dart';
import 'package:protoolbag_crm/features/leads/crm_leads_screen.dart';
import 'package:protoolbag_crm/features/pipeline/crm_pipeline_screen.dart';
import 'package:protoolbag_crm/features/pipeline/crm_stage_service.dart';
import 'package:protoolbag_crm/features/shared/crm_records_service.dart';

import 'helpers/fake_crm.dart';

/// MB-09: empty CRM lists point (read-only, no action button) at the web
/// "Örnek veriyle dene" offer; lists render rows shaped like the sample set
/// (metadata with numbers / nested company refs, won / lost deals).
void main() {
  const hint = ValueKey('sample-data-hint');
  Widget app(Widget c) => MaterialApp(home: c);

  setUp(() => registerFakeLocalization());

  final sampleStatusDefs = {
    'deal': [
      statusRow('lead', sort: 10),
      statusRow('qualified', sort: 20),
      statusRow('proposal', sort: 30),
      statusRow('won', sort: 40, isFinal: true),
      statusRow('lost', sort: 50, isFinal: true),
    ],
    'lead': [
      statusRow('new', sort: 10),
      statusRow('contacted', sort: 20),
      statusRow('qualified', sort: 30),
    ],
  };

  Widget pipeline(FakeCrmBackend be) => app(CrmPipelineScreen(
        records: CrmRecordsService(backend: be),
        stageService: CrmStageService(backend: be, translate: (k) => k),
        onOpenDeal: (_, __) {},
      ));

  Widget leads(FakeCrmBackend be) => app(CrmLeadsScreen(
        records: CrmRecordsService(backend: be),
        stageService: CrmStageService(backend: be, translate: (k) => k),
        onOpenLead: (_, __) {},
      ));

  Widget companies(FakeCrmBackend be) => app(CrmCompaniesScreen(
        records: CrmRecordsService(backend: be),
        companies: CrmCompaniesService(backend: be),
        onOpenCompany: (_, __) {},
      ));

  testWidgets('empty companies: hint in Turkish, no action button',
      (tester) async {
    await tester.pumpWidget(companies(FakeCrmBackend()));
    await tester.pumpAndSettle();
    expect(find.byKey(hint), findsOneWidget);
    expect(find.textContaining('Try with sample data'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(hint), matching: find.byType(ButtonStyleButton)),
        findsNothing);
  });

  testWidgets('empty leads: hint', (tester) async {
    await tester.pumpWidget(leads(FakeCrmBackend(statusDefs: sampleStatusDefs)));
    await tester.pumpAndSettle();
    expect(find.byKey(hint), findsOneWidget);
  });

  testWidgets('empty pipeline: hint', (tester) async {
    await tester
        .pumpWidget(pipeline(FakeCrmBackend(statusDefs: sampleStatusDefs)));
    await tester.pumpAndSettle();
    expect(find.byKey(hint), findsOneWidget);
  });

  testWidgets('hint reads the dotted keyword when it is live', (tester) async {
    registerFakeLocalization({'sample_data.mobile.hint': 'Anahtardan metin'});
    await tester.pumpWidget(companies(FakeCrmBackend()));
    await tester.pumpAndSettle();
    expect(find.text('Anahtardan metin'), findsOneWidget);
  });

  testWidgets('sample-shaped companies render, no hint', (tester) async {
    final be = FakeCrmBackend(submissions: {
      'company': [
        for (var i = 1; i <= 3; i++)
          {
            'id': '00000000-0000-4000-8000-00000000000$i',
            'subject': 'Sample Co $i',
            'status': i == 3 ? 'prospect' : 'active',
            'metadata': {
              'name': 'Sample Co $i',
              'sector': 'retail',
              'city': 'Istanbul',
              'country': 'TR',
              'website': 'https://example.com',
              'email': 'info@example.com',
              'employee_count': 40 * i,
            },
          },
      ],
    });
    await tester.pumpWidget(companies(be));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Sample Co 1'), findsOneWidget);
    expect(find.byKey(hint), findsNothing);
  });

  testWidgets('sample-shaped leads render, no hint', (tester) async {
    final be = FakeCrmBackend(statusDefs: sampleStatusDefs, submissions: {
      'lead': [
        {
          'id': '00000000-0000-4000-8000-000000000011',
          'status': 'new',
          'subject': 'Sample lead',
          'metadata': {
            'contact_name': 'Sample Person',
            'source': 'web',
            'est_value': 45000,
          },
        },
      ],
    });
    await tester.pumpWidget(leads(be));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Sample lead'), findsOneWidget);
    expect(find.byKey(hint), findsNothing);
  });

  testWidgets('sample-shaped deals (all stages, nested company ref) render',
      (tester) async {
    const stages = ['lead', 'qualified', 'proposal', 'won', 'lost'];
    final be = FakeCrmBackend(statusDefs: sampleStatusDefs, submissions: {
      'deal': [
        for (var i = 0; i < stages.length; i++)
          {
            'id': '00000000-0000-4000-8000-00000000002$i',
            'subject': 'Sample deal $i',
            'status': stages[i],
            'metadata': {
              'amount': 40000 + i * 1000,
              'currency': 'TRY',
              'pipeline': 'new_business',
              'deal_source': 'inbound',
              'expected_close': '2026-12-20',
              'company': {
                'entityId': '00000000-0000-4000-8000-000000000001',
                'entityType': 'company',
                'displayValue': 'Sample Co 1',
              },
              if (stages[i] == 'won') 'won_reason': 'product_fit',
              if (stages[i] == 'lost') 'lost_reason': 'price',
            },
          },
      ],
    });
    await tester.pumpWidget(pipeline(be));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Sample deal 0'), findsOneWidget);
    expect(find.byKey(hint), findsNothing);
  });
}
