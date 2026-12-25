import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/menu_shell_harness.dart';
import '../../helpers/widget_test_helpers.dart';

class _Entitlement extends Mock implements EntitlementService {}

/// A menu of [levels] levels: one page per level, every deeper page one group
/// further down (`Group 1` > `Group 2` > ...).
List<Map<String, dynamic>> _menu(int levels) => [
      menuRow('page1', path: '/t/1', title: 'Page 1'),
      for (var l = 2; l <= levels; l++) ...[
        menuRow('group${l - 1}',
            parent: l == 2 ? null : 'group${l - 2}',
            title: 'Group ${l - 1}',
            sort: 9),
        menuRow('page$l',
            parent: 'group${l - 1}', path: '/t/$l', title: 'Page $l'),
      ],
    ];

void main() {
  // Not after each test: a failed test leaves its screens mounted until the
  // next one starts, and they still need the services to be disposed.
  tearDownAll(tearDownMenuShell);

  group('drawer', () {
    for (var levels = 1; levels <= 4; levels++) {
      testWidgets('$levels level(s): every page can be opened', (tester) async {
        setUpMenuShell(_menu(levels));
        await pumpPhone(tester, const MainShellScreen());
        for (var target = 1; target <= levels; target++) {
          await openDrawer(tester);
          // The groups on the way may already be unfolded (last page opened).
          for (var g = 1; g < target; g++) {
            if (inDrawer(g + 1 == target ? 'Page $target' : 'Group ${g + 1}')
                .evaluate()
                .isEmpty) {
              await tapVisible(tester, inDrawer('Group $g'));
            }
          }
          await tapVisible(tester, inDrawer('Page $target'));
          expect(find.text('page /t/$target'), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
      });
    }

    testWidgets('no menu while the licence is locked', (tester) async {
      setUpMenuShell(_menu(3));
      final licence = _Entitlement();
      final state = ValueNotifier(LicenseAccessState.locked);
      when(() => licence.accessState).thenAnswer((_) => state.value);
      when(() => licence.accessStateListenable).thenReturn(state);
      when(() => licence.licenseListenable).thenReturn(ValueNotifier(null));
      when(() => licence.start()).thenAnswer((_) async => state.value);
      registerFake<EntitlementService>(licence);
      addTearDown(() => sl.unregister<EntitlementService>());
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      expect(inDrawer('Page 1'), findsNothing);
      expect(inDrawer('Group 1'), findsNothing);
      state.value = LicenseAccessState.full;
      await tester.pumpAndSettle();
      expect(inDrawer('Page 1'), findsOneWidget);
      expect(inDrawer('Group 1'), findsOneWidget);
    });

    testWidgets('a group inside a group opens and closes', (tester) async {
      setUpMenuShell(_menu(3));
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      await tapVisible(tester, inDrawer('Group 1'));
      expect(inDrawer('Page 3'), findsNothing);
      await tapVisible(tester, inDrawer('Group 2'));
      expect(inDrawer('Page 3'), findsOneWidget);
      await tapVisible(tester, inDrawer('Group 2'));
      expect(inDrawer('Page 3'), findsNothing);
      expect(inDrawer('Page 2'), findsOneWidget);
    });

    testWidgets('the indent stops growing after the third level',
        (tester) async {
      setUpMenuShell(_menu(5));
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      for (var g = 1; g <= 4; g++) {
        await tapVisible(tester, inDrawer('Group $g'));
      }
      double x(int l) => tester.getTopLeft(inDrawer('Page $l')).dx;
      expect(x(2) - x(1), 16);
      expect(x(3) - x(2), 16);
      expect(x(4), x(3));
      expect(x(5), x(3));
    });

    testWidgets('a group whose pages all have no screen is not drawn',
        (tester) async {
      setUpMenuShell([
        ..._menu(3),
        menuRow('web', title: 'Web group'),
        menuRow('web/sub', parent: 'web', title: 'Web sub-group'),
        menuRow('web/sub/x',
            parent: 'web/sub', path: '/web-only', title: 'Web page'),
        menuRow('mixed', parent: 'group1', title: 'Web sub-group 2'),
        menuRow('mixed/x', parent: 'mixed', path: '/web-only-2'),
      ]);
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      expect(inDrawer('Web group'), findsNothing);
      await tapVisible(tester, inDrawer('Group 1'));
      expect(inDrawer('Group 2'), findsOneWidget);
      expect(inDrawer('Web sub-group 2'), findsNothing);
    });

    testWidgets('an entry with an address and children opens and unfolds',
        (tester) async {
      setUpMenuShell([
        menuRow('top', title: 'Top'),
        menuRow('both', parent: 'top', path: '/t/both', title: 'Both'),
        menuRow('kid', parent: 'both', path: '/t/kid', title: 'Kid'),
      ]);
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      await tapVisible(tester, inDrawer('Top'));
      await tapVisible(tester, inDrawer('Both'));
      expect(inDrawer('Kid'), findsOneWidget);
      // Its own page is the first row inside the group.
      await tapVisible(tester, inDrawer('Both').last);
      expect(find.text('page /t/both'), findsOneWidget);
    });

    testWidgets('the groups of the page opened last are unfolded',
        (tester) async {
      setUpMenuShell([
        ..._menu(4),
        menuRow('other', title: 'Other', sort: 10),
        menuRow('other/x', parent: 'other', path: '/t/x', title: 'Other page'),
      ]);
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      expect(inDrawer('Page 2'), findsNothing);
      for (var g = 1; g <= 3; g++) {
        await tapVisible(tester, inDrawer('Group $g'));
      }
      await tapVisible(tester, inDrawer('Page 4'));
      await tester.pageBack();
      await tester.pumpAndSettle();

      await openDrawer(tester);
      expect(inDrawer('Page 4'), findsOneWidget);
      expect(inDrawer('Other page'), findsNothing);

      // Another product has another menu: nothing stays unfolded there.
      sl<PlatformContext>().setActivePlatform('p-other', code: 'OTH');
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(350, 400)); // closes the drawer
      await tester.pumpAndSettle();
      await openDrawer(tester);
      expect(inDrawer('Page 2'), findsNothing);
    });

    testWidgets('the administration group stays hidden at every level',
        (tester) async {
      setUpMenuShell([
        ..._menu(2),
        menuRow('admin', title: 'Admin'),
        menuRow('admin/people', parent: 'admin', title: 'People'),
        menuRow('admin/people/users',
            parent: 'admin/people', path: '/t/users', title: 'Users'),
        menuRow('group1/admin', parent: 'group1', title: 'Inner admin'),
        menuRow('group1/admin/roles',
            parent: 'group1/admin', path: '/t/roles', title: 'Roles'),
      ]);
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      expect(inDrawer('Admin'), findsNothing);
      expect(inDrawer('People'), findsNothing);
      await tapVisible(tester, inDrawer('Group 1'));
      expect(inDrawer('Page 2'), findsOneWidget);
      expect(inDrawer('Inner admin'), findsNothing);
    });

    testWidgets('a page that moved below the administration is still reached',
        (tester) async {
      setUpMenuShell([
        menuRow('admin', title: 'Admin', roles: ['ROLE_ADMIN']),
        menuRow('admin/company',
            parent: 'admin', title: 'Company', roles: ['ROLE_ADMIN']),
        menuRow('hr/departments',
            parent: 'admin/company', path: '/t/2', title: 'Departments'),
        menuRow('admin/company/tax',
            parent: 'admin/company', path: '/t/3', title: 'Tax offices'),
      ], role: 'ROLE_ADMIN');
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      await tapVisible(tester, inDrawer('Admin'));
      await tapVisible(tester, inDrawer('Company'));
      expect(inDrawer('Tax offices'), findsNothing);
      await tapVisible(tester, inDrawer('Departments'));
      expect(find.text('page /t/2'), findsOneWidget);
    });

    testWidgets(
        'rows of the administration group do not come up for a user whose '
        'role hides the group itself', (tester) async {
      setUpMenuShell([
        ..._menu(2),
        menuRow('admin', title: 'Admin', roles: ['ROLE_ADMIN']),
        menuRow('admin/audit',
            parent: 'admin', path: '/t/audit', title: 'Audit'),
        menuRow('admin/people', parent: 'admin', title: 'People'),
        menuRow('admin/people/users',
            parent: 'admin/people', path: '/t/users', title: 'Users'),
        menuRow('admin/system',
            parent: 'admin', title: 'System', roles: ['ROLE_ADMIN']),
        menuRow('admin/system/logs',
            parent: 'admin/system', path: '/t/logs', title: 'Logs'),
      ], role: 'ROLE_USER');
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      expect(inDrawer('Page 1'), findsOneWidget);
      for (final t in ['Audit', 'People', 'Logs']) {
        expect(inDrawer(t), findsNothing, reason: t);
      }
    });

    testWidgets('a two-level menu kept on the device still works',
        (tester) async {
      setUpMenuShell(const [], cached: _menu(2));
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      await tapVisible(tester, inDrawer('Group 1'));
      await tapVisible(tester, inDrawer('Page 2'));
      expect(find.text('page /t/2'), findsOneWidget);
    });

    testWidgets('a loop and an unknown parent do not stop it', (tester) async {
      setUpMenuShell([
        ..._menu(3),
        menuRow('a', parent: 'b', path: '/t/a', title: 'Loop a'),
        menuRow('b', parent: 'a', path: '/t/b', title: 'Loop b'),
        menuRow('self', parent: 'self', path: '/t/self', title: 'Self'),
        menuRow('lost', parent: 'nowhere', title: 'Lost'),
        menuRow('lost/x', parent: 'lost', path: '/t/lost', title: 'Lost page'),
      ]);
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      expect(inDrawer('Page 1'), findsOneWidget);
      await tapVisible(tester, inDrawer('Lost'));
      await tapVisible(tester, inDrawer('Lost page'));
      expect(find.text('page /t/lost'), findsOneWidget);
    });

    testWidgets('a double row that is its own parent does not empty the menu',
        (tester) async {
      setUpMenuShell([
        ..._menu(3),
        menuRow('twice', path: '/t/twice', title: 'Twice'),
        menuRow('twice', parent: 'twice', path: '/t/twice', title: 'Twice'),
      ]);
      await pumpPhone(tester, const MainShellScreen());
      await openDrawer(tester);
      expect(inDrawer('Page 1'), findsOneWidget);
      expect(inDrawer('Twice'), findsOneWidget);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      testWidgets('a group tells the screen reader open or closed',
          (tester) async {
        final semantics = tester.ensureSemantics();
        setUpMenuShell(_menu(3));
        await pumpPhone(tester, const MainShellScreen());
        await openDrawer(tester);
        await tapVisible(tester, inDrawer('Group 1'));

        SemanticsNode node(String title) =>
            tester.getSemantics(inDrawer(title));
        expect(
            node('Group 2'),
            isSemantics(
                label: 'Group 2',
                hasTapAction: true,
                hasExpandedState: true,
                isExpanded: false));
        // What VoiceOver and older Android versions read.
        expect(node('Group 2').hint, startsWith('Collapsed'));
        expect(node('Group 1').hint, startsWith('Expanded'));
        expect(
            node('Group 1'),
            isSemantics(
                label: 'Group 1', hasExpandedState: true, isExpanded: true));
        expect(node('Page 2'),
            isSemantics(label: 'Page 2', hasExpandedState: false));
        await tapVisible(tester, inDrawer('Group 2'));
        expect(node('Group 2'),
            isSemantics(hasExpandedState: true, isExpanded: true));
        await tester.pump(const Duration(seconds: 2)); // iOS announcement
        semantics.dispose();
      }, variant: TargetPlatformVariant.only(platform));
    }
  });

  group('large text on a 360 dp phone', () {
    const long = 'Organizasyonlar ve yetkilendirme sorumluları';
    final rows = [
      menuRow('g1', title: '1 $long'),
      menuRow('g1/p', parent: 'g1', path: '/t/p2', title: '2 $long'),
      menuRow('g1/g2', parent: 'g1', title: '3 $long', sort: 1),
      menuRow('g1/g2/p', parent: 'g1/g2', path: '/t/self-p3', title: '4 $long'),
      menuRow('g1/g2/g3', parent: 'g1/g2', title: '5 $long', sort: 1),
      menuRow('g1/g2/g3/p',
          parent: 'g1/g2/g3', path: '/t/self-p4', title: '6 $long'),
    ];

    /// The whole name is drawn: not cut by a line limit, not outside its box.
    void expectWhole(WidgetTester tester, Finder text) {
      final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: text, matching: find.byType(RichText)));
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
          paragraph.size.height + 0.01,
          greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicHeight(paragraph.size.width)));
    }

    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('drawer at $scale', (tester) async {
        setUpMenuShell(rows);
        await pumpPhone(tester, const MainShellScreen(), textScale: scale);
        await openDrawer(tester);
        for (final g in ['1 $long', '3 $long', '5 $long']) {
          await tapVisible(tester, inDrawer(g));
        }
        for (var i = 1; i <= 6; i++) {
          final text = inDrawer('$i $long');
          expectWhole(tester, text);
          final tile = tester.getRect(
              find.ancestor(of: text, matching: find.byType(ListTile)).first);
          final box = tester.getRect(text);
          expect(tile.height, greaterThanOrEqualTo(48));
          expect(tile.top <= box.top && box.bottom <= tile.bottom, isTrue);
          expect(box.right, lessThanOrEqualTo(tile.right));
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('modules page at $scale', (tester) async {
        setUpMenuShell(rows);
        await pumpPhone(tester, const ModulesScreen(), textScale: scale);
        for (final i in [1, 2, 4, 6]) {
          expectWhole(tester, find.text('$i $long'));
        }
        for (final i in [2, 4, 6]) {
          final card = tester.getRect(find.ancestor(
              of: find.text('$i $long'), matching: find.byType(AppCard)));
          final box = tester.getRect(find.text('$i $long'));
          expect(card.shortestSide, greaterThanOrEqualTo(48));
          expect(card.top <= box.top && box.bottom <= card.bottom, isTrue);
          // Large text gets wider tiles: three, two, one in a row.
          expect((328 / card.width).floor(), {1.0: 3, 1.3: 2, 2.0: 1}[scale]);
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('My Space at $scale', (tester) async {
        setUpMenuShell(rows);
        await pumpPhone(tester, const MySpaceScreen(), textScale: scale);
        for (final i in [4, 6]) {
          expectWhole(tester, find.text('$i $long'));
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('modules page', () {
    for (var levels = 1; levels <= 4; levels++) {
      testWidgets('$levels level(s): every page can be opened', (tester) async {
        setUpMenuShell(_menu(levels));
        await pumpPhone(tester, const ModulesScreen());
        for (var target = 1; target <= levels; target++) {
          await tapVisible(tester, find.text('Page $target'));
          expect(find.text('page /t/$target'), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
      });
    }

    testWidgets('sub-groups have a smaller heading below the group',
        (tester) async {
      setUpMenuShell([
        ..._menu(4),
        // Sorted after the sub-group, still a page of the group itself.
        menuRow('late',
            parent: 'group1', path: '/t/l', title: 'Late', sort: 99),
      ]);
      await pumpPhone(tester, const ModulesScreen());
      double y(String t) => tester.getTopLeft(find.text(t)).dy;
      expect(y('Page 1') < y('Group 1'), isTrue);
      expect(y('Group 1') < y('Page 2'), isTrue);
      expect(y('Page 2'), y('Late'));
      expect(y('Late') < y('Group 2'), isTrue);
      expect(y('Group 2') < y('Page 3'), isTrue);
      expect(y('Page 3') < y('Group 2 › Group 3'), isTrue);
      expect(y('Group 2 › Group 3') < y('Page 4'), isTrue);
      double size(String t) =>
          tester.widget<Text>(find.text(t)).style!.fontSize!;
      expect(size('Group 2') < size('Group 1'), isTrue);
    });

    testWidgets('an entry with an address keeps its children, nothing twice',
        (tester) async {
      setUpMenuShell([
        menuRow('both', path: '/t/both', title: 'Both'),
        menuRow('both/kid', parent: 'both', path: '/t/kid', title: 'Kid'),
        menuRow('top', title: 'Top', sort: 1),
        menuRow('top/in', parent: 'top', path: '/t/in', title: 'In'),
        menuRow('top/in/deep',
            parent: 'top/in', path: '/t/deep', title: 'Deep'),
      ]);
      await pumpPhone(tester, const ModulesScreen());
      for (final t in ['Both', 'Kid', 'In', 'Deep']) {
        expect(find.ancestor(of: find.text(t), matching: find.byType(AppCard)),
            findsOneWidget,
            reason: t);
      }
    });

    testWidgets('the administration group stays hidden, whatever the role',
        (tester) async {
      for (final role in ['ROLE_ADMIN', 'ROLE_USER']) {
        setUpMenuShell([
          ..._menu(2),
          menuRow('admin', title: 'Admin', roles: ['ROLE_ADMIN']),
          menuRow('admin/audit',
              parent: 'admin', path: '/t/audit', title: 'Audit'),
          menuRow('admin/people', parent: 'admin', title: 'People'),
          menuRow('admin/people/users',
              parent: 'admin/people', path: '/t/users', title: 'Users'),
        ], role: role);
        await pumpPhone(tester, ModulesScreen(key: ValueKey(role)));
        expect(find.text('Page 2'), findsOneWidget);
        expect(find.text('Audit'), findsNothing, reason: role);
        expect(find.text('Users'), findsNothing, reason: role);
      }
    });
  });

  group('My Space', () {
    testWidgets('takes the pages of a self-service group from every level',
        (tester) async {
      setUpMenuShell([
        ..._menu(2),
        menuRow('hr-self', title: 'Self service', sort: 1),
        menuRow('leave', parent: 'hr-self', path: '/t/leave', title: 'Leave'),
        menuRow('off',
            parent: 'hr-self', path: '/t/off', title: 'Off', disabled: true),
        menuRow('pay', parent: 'hr-self', title: 'Pay'),
        menuRow('slips', parent: 'pay', path: '/t/slips', title: 'Slips'),
        menuRow('admin', title: 'Admin'),
        menuRow('admin/business',
            parent: 'admin', path: '/t/rules', title: 'Business rules'),
      ]);
      await pumpPhone(tester, const MySpaceScreen());
      expect(find.text('Leave'), findsOneWidget);
      expect(find.text('Slips'), findsOneWidget);
      expect(find.text('Off'), findsNothing);
      expect(find.text('Page 2'), findsNothing);
      // The administration group is not a phone menu here either.
      expect(find.text('Business rules'), findsNothing);
    });
  });
}
