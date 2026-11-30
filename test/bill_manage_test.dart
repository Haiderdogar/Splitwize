import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splitwize/models/models.dart';
import 'package:splitwize/providers/core_providers.dart';
import 'package:splitwize/providers/data_providers.dart'
    show billProvider, currentAppUserProvider;
import 'package:splitwize/providers/form_providers.dart';
import 'package:splitwize/screens/bill_detail_screen.dart';
import 'package:splitwize/screens/create_bill_screen.dart';
import 'package:splitwize/theme.dart';

import 'responsive_overflow_test.dart' as fixture;

// Ali (me) paid the whole bill; Alex owes half of it.
Bill _bill({String createdBy = 'me', double settled = 0}) => Bill(
      id: 'b1',
      title: 'Dinner',
      subtotal: 100,
      tipPercent: 0,
      total: 100,
      splitType: 'equal',
      createdBy: createdBy,
      createdByName: 'Ali Haider',
      groupId: 'g1',
      participantIds: const ['me', 'f1'],
      splits: const [
        BillSplit(uid: 'me', displayName: 'Ali Haider', amount: 50),
        BillSplit(uid: 'f1', displayName: 'Alex', amount: 50),
      ],
      merchantPayments: const {'me': 100},
      paymentDebts: [
        BillDebt(
          id: 'f1|me',
          debtorUid: 'f1',
          debtorName: 'Alex',
          creditorUid: 'me',
          creditorName: 'Ali Haider',
          amount: 50,
          settledAmount: settled,
        ),
      ],
    );

Future<void> _pumpDetail(WidgetTester tester, Bill bill) async {
  tester.view.physicalSize = const Size(390, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: fixture.testOverrides(bill: bill),
    child: MaterialApp(
      theme: splitwizeLightTheme,
      home: BillDetailScreen(billId: bill.id),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Manage expense'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(fixture.loadRoboto);

  group('the creator\'s menu', () {
    testWidgets('offers edit and delete while nobody has paid', (tester) async {
      await _pumpDetail(tester, _bill());
      await _openMenu(tester);
      expect(find.text('Edit expense'), findsOneWidget);
      expect(find.text('Delete expense'), findsOneWidget);
      expect(find.text('Rename'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('after a payment only rename and delete remain',
        (tester) async {
      await _pumpDetail(tester, _bill(settled: 20));
      await _openMenu(tester);
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Amounts are locked — a payment was recorded'),
          findsOneWidget);
      expect(find.text('Delete expense'), findsOneWidget);
      expect(find.text('Edit expense'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('is missing on an expense someone else created',
        (tester) async {
      await _pumpDetail(tester, _bill(createdBy: 'f1'));
      expect(find.byTooltip('Manage expense'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('delete asks first, and says which payments go with it',
        (tester) async {
      await _pumpDetail(tester, _bill(settled: 20));
      await _openMenu(tester);
      await tester.tap(find.text('Delete expense'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this expense?'), findsOneWidget);
      expect(find.textContaining('"Dinner" will be removed for everyone'),
          findsOneWidget);
      expect(find.text('Payments already recorded on it will be removed too:'),
          findsOneWidget);
      expect(find.textContaining('Alex paid Ali Haider'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this expense?'), findsNothing);
      // Nothing was deleted.
      expect(find.text('Dinner'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('delete has no payment warning when none were recorded',
        (tester) async {
      await _pumpDetail(tester, _bill());
      await _openMenu(tester);
      await tester.tap(find.text('Delete expense'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this expense?'), findsOneWidget);
      expect(find.textContaining('Payments already recorded'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('an expense that was deleted says so', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUidProvider.overrideWith((ref) => 'me'),
        billProvider.overrideWith((ref, id) => Stream<Bill?>.value(null)),
        currentAppUserProvider
            .overrideWith((ref) => Stream.value(fixture.me)),
        authStateChangesProvider.overrideWith((ref) => Stream.value(null)),
      ],
      child: MaterialApp(
        theme: splitwizeLightTheme,
        home: const BillDetailScreen(billId: 'gone'),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('This expense was deleted'), findsOneWidget);
    expect(find.byTooltip('Manage expense'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('the edit form', () {
    Future<void> pumpEdit(WidgetTester tester, Bill bill) async {
      await fixture.pumpAt(
        tester,
        CreateBillScreen(editBill: bill),
        size: const Size(390, 1400),
      );
      addTearDown(tester.view.reset);
      await tester.pump(const Duration(milliseconds: 120));
    }

    testWidgets('opens filled in from the expense', (tester) async {
      await pumpEdit(tester, _bill());
      expect(find.text('Edit expense'), findsOneWidget);
      expect(find.text('Save changes'), findsOneWidget);
      expect(find.text('Create & notify everyone'), findsNothing);
      // Title and amount are the expense's own.
      expect(find.text('Dinner'), findsOneWidget);
      expect(find.text('100'), findsOneWidget);
      final container = ProviderScope.containerOf(
          tester.element(find.byType(CreateBillScreen)));
      final form = container.read(createBillFormProvider);
      expect(form.editingBillId, 'b1');
      expect(form.groupId, 'g1');
      expect(form.selected, {'me', 'f1'});
      expect(form.paymentMode, 'single');
      expect(form.payerUid, 'me');
      expect(form.total, 100);
      // A receipt is only added when an expense is created.
      expect(find.text('Add receipt photo'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('keeps the group and the people already in the expense',
        (tester) async {
      await pumpEdit(tester, _bill());
      final dropdown = tester.widget<DropdownButtonFormField<String>>(
          find.byType(DropdownButtonFormField<String>).first);
      expect(dropdown.onChanged, isNull);
      expect(find.text('The group cannot be changed.'), findsOneWidget);

      final boxes = find.byType(Checkbox);
      expect(boxes, findsNWidgets(3));
      // Ali (me) and Alex are in the expense and cannot be removed;
      // Hamza is in the group and can be added.
      expect(tester.widget<Checkbox>(boxes.at(0)).onChanged, isNull);
      expect(tester.widget<Checkbox>(boxes.at(1)).onChanged, isNull);
      expect(tester.widget<Checkbox>(boxes.at(2)).onChanged, isNotNull);

      final container = ProviderScope.containerOf(
          tester.element(find.byType(CreateBillScreen)));
      final notifier = container.read(createBillFormProvider.notifier);
      notifier.toggleMember('f1', false);
      expect(container.read(createBillFormProvider).selected, contains('f1'));
      notifier.toggleMember('f2', true);
      expect(
          container.read(createBillFormProvider).selected, contains('f2'));
      // "Clear others" never takes out anyone already in the expense.
      notifier.selectAllMembers(
          [fixture.me, fixture.longNameFriend, fixture.friend2], false);
      expect(container.read(createBillFormProvider).selected, {'me', 'f1'});
      // Nor can the group be switched under it.
      notifier.setGroup('other');
      expect(container.read(createBillFormProvider).groupId, 'g1');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a new expense is unchanged: no notice, receipt offered',
        (tester) async {
      await fixture.pumpAt(
        tester,
        const CreateBillScreen(),
        size: const Size(390, 1400),
      );
      addTearDown(tester.view.reset);
      expect(find.text('New expense'), findsOneWidget);
      expect(find.text('Create & notify everyone'), findsOneWidget);
      expect(find.textContaining('add people, but not remove them'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
