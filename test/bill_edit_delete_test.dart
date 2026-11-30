// Editing and deleting an expense: who may, what is allowed once a payment is
// recorded, and what is queued for the server (and for the other people in it).
import 'package:flutter_test/flutter_test.dart';

import 'package:splitwize/data/app_repository.dart';
import 'package:splitwize/data/local_database.dart';
import 'package:splitwize/models/models.dart';
import 'package:splitwize/services/firestore_service.dart';
import 'package:splitwize/services/secure_storage_service.dart';
import 'package:splitwize/utils/bill_edit_rules.dart';

import 'test_harness.dart';

Bill _ledgerBill({
  String id = 'b1',
  String? groupId = 'g1',
  double settled = 0,
  String createdBy = 'me',
}) =>
    Bill(
      id: id,
      title: 'Dinner',
      subtotal: 100,
      tipPercent: 0,
      total: 100,
      splitType: 'equal',
      createdBy: createdBy,
      createdByName: 'Me Myself',
      groupId: groupId,
      participantIds: const ['me', 'fa'],
      splits: const [
        BillSplit(uid: 'me', displayName: 'Me Myself', amount: 50),
        BillSplit(uid: 'fa', displayName: 'Friend A', amount: 50),
      ],
      merchantPayments: const {'me': 100},
      paymentDebts: [
        BillDebt(
          id: 'fa|me',
          debtorUid: 'fa',
          debtorName: 'Friend A',
          creditorUid: 'me',
          creditorName: 'Me Myself',
          amount: 50,
          settledAmount: settled,
        ),
      ],
    );

const _legacyBill = Bill(
  id: 'old',
  title: 'Old lunch',
  subtotal: 100,
  tipPercent: 0,
  total: 100,
  splitType: 'equal',
  createdBy: 'me',
  createdByName: 'Me Myself',
  participantIds: ['me', 'fa'],
  splits: [
    BillSplit(uid: 'me', displayName: 'Me Myself', amount: 50, paid: true),
    BillSplit(uid: 'fa', displayName: 'Friend A', amount: 50),
  ],
);

void main() {
  group('edit rules', () {
    test('a ledger expense is editable until a payment is recorded', () {
      expect(billHasRecordedPayments(_ledgerBill()), isFalse);
      expect(billDetailsEditable(_ledgerBill()), isTrue);
      final paid = _ledgerBill(settled: 10);
      expect(billHasRecordedPayments(paid), isTrue);
      expect(billDetailsEditable(paid), isFalse);
      expect(recordedPayments(paid).single.from, 'Friend A');
      expect(recordedPayments(paid).single.to, 'Me Myself');
      expect(recordedPayments(paid).single.amount, 10);
    });

    test('older expenses count a share paid by someone but the creator', () {
      expect(billHasRecordedPayments(_legacyBill), isFalse);
      final paid = Bill(
        id: _legacyBill.id,
        title: _legacyBill.title,
        subtotal: 100,
        tipPercent: 0,
        total: 100,
        splitType: 'equal',
        createdBy: 'me',
        createdByName: 'Me Myself',
        participantIds: const ['me', 'fa'],
        splits: const [
          BillSplit(uid: 'me', displayName: 'Me Myself', amount: 50, paid: true),
          BillSplit(uid: 'fa', displayName: 'Friend A', amount: 50, paid: true),
        ],
      );
      expect(billHasRecordedPayments(paid), isTrue);
      expect(recordedPayments(paid).single.from, 'Friend A');
    });

    test('only a grouped expense that says who paid can be re-split', () {
      expect(billDetailsEditable(_ledgerBill(groupId: null)), isFalse);
      expect(billDetailsEditable(_legacyBill), isFalse);
    });

    test('sameBillDetails compares what other people can see', () {
      final a = _ledgerBill();
      expect(sameBillDetails(a, _ledgerBill()), isTrue);
      expect(sameBillDetails(a, a.copyWith(title: 'Lunch')), isFalse);
      expect(sameBillDetails(a, a.copyWith(total: 120)), isFalse);
      expect(
        sameBillDetails(a, a.copyWith(merchantPayments: const {'fa': 100})),
        isFalse,
      );
      expect(
        sameBillDetails(
          a,
          a.copyWith(splits: const [
            BillSplit(uid: 'me', displayName: 'Me Myself', amount: 70),
            BillSplit(uid: 'fa', displayName: 'Friend A', amount: 30),
          ]),
        ),
        isFalse,
      );
    });
  });

  group('deleting and editing in the repository', () {
    setUpAll(initTestEnv);

    const uid = 'me';
    late LocalDatabase db;
    late AppRepository repo;

    setUp(() async {
      await LocalDatabase.deleteForUid(uid);
      db = await LocalDatabase.open(uid);
      repo = AppRepository(
        db: db,
        remote: FirestoreService(),
        secure: SecureStorageService(),
        myUid: uid,
      );
      await db.upsertUser('me', meUser.toProfileMap());
      await db.upsertUser('fa', friendA.toProfileMap());
      await db.upsertUser('fb', friendB.toProfileMap());
    });

    tearDown(() async {
      repo.dispose();
      await LocalDatabase.deleteForUid(uid);
    });

    Future<List<String>> outboxTypes() async =>
        [for (final op in await db.peekOutbox()) op['type'] as String];

    Future<String> create({double total = 100}) => repo.createBill(
          title: 'Dinner',
          subtotal: total,
          tipPercent: 0,
          creator: meUser,
          groupId: 'g1',
          groupName: 'Trip',
          splitType: 'equal',
          splits: [
            BillSplit(uid: 'me', displayName: 'Me Myself', amount: total / 2),
            BillSplit(uid: 'fa', displayName: 'Friend A', amount: total / 2),
          ],
          merchantPayments: {'me': total},
          currency: 'USD',
        );

    // What the sync service does once the create has reached the server.
    Future<void> markSynced(String id) async {
      for (final op in await db.peekOutbox()) {
        if (op['type'] == 'bill.create') await db.removeOutbox(op['id'] as int);
      }
      await db.markBillSynced(id);
    }

    List<BillSplit> shares(Map<String, double> amounts) => [
          for (final entry in amounts.entries)
            BillSplit(
              uid: entry.key,
              displayName: {
                'me': 'Me Myself',
                'fa': 'Friend A',
                'fb': 'Friend B',
              }[entry.key]!,
              amount: entry.value,
            ),
        ];

    group('delete', () {
      test('an expense that never synced simply disappears, with no trace',
          () async {
        final id = await create();
        expect(await repo.deleteBill(id), isTrue);
        expect(await repo.billById(id), isNull);
        // Nobody else ever heard of it: nothing to send, nobody to tell.
        expect(await outboxTypes(), isEmpty);
      });

      test('a synced expense is deleted remotely and everyone else is told',
          () async {
        final id = await create();
        await markSynced(id);
        expect(await repo.deleteBill(id), isTrue);
        expect(await repo.billById(id), isNull);
        final ops = await db.peekOutbox();
        expect([for (final op in ops) op['type']], ['bill.delete', 'notify']);
        expect(ops.first['payload'], {'billId': id});
        final notice = ops.last['payload'] as Map<String, dynamic>;
        expect(notice['toUid'], 'fa');
        expect(notice['type'], 'bill_deleted');
        expect(notice['billId'], id);
        expect(notice['body'], contains('Dinner'));
      });

      test('queued payments on the deleted expense are dropped', () async {
        final id = await create();
        await markSynced(id);
        await repo.setPaymentDebtSettled(
            billId: id, debtId: 'fa|me', settledAmount: 20);
        expect(await outboxTypes(), ['bill.setDebt']);
        await repo.deleteBill(id);
        expect(await outboxTypes(), ['bill.delete', 'notify']);
      });

      test('only the creator can delete, and a missing expense is a no-op',
          () async {
        final theirs = _ledgerBill(id: 'theirs', createdBy: 'fa');
        await db.upsertBill(theirs.id, theirs.toMap(), syncState: 'synced');
        expect(await repo.deleteBill('theirs'), isFalse);
        expect(await repo.billById('theirs'), isNotNull);
        expect(await repo.deleteBill('nope'), isFalse);
        expect(await outboxTypes(), isEmpty);
      });
    });

    group('edit', () {
      test('an edit before the first sync is folded into the queued create',
          () async {
        final id = await create();
        final done = await repo.updateBill(
          billId: id,
          title: ' Dinner at Kolachi ',
          subtotal: 120,
          splitType: 'equal',
          splits: shares({'me': 60, 'fa': 60}),
          merchantPayments: {'me': 120},
        );
        expect(done, isTrue);
        final stored = (await repo.billById(id))!;
        expect(stored.title, 'Dinner at Kolachi');
        expect(stored.total, 120);
        expect(stored.paymentDebts.single.amount, 60);
        expect(await db.billSyncState(id), 'pending');
        // Still one create, now carrying the edited expense; nobody has been
        // told about the first version, so nobody is told about the change.
        final ops = await db.peekOutbox();
        expect([for (final op in ops) op['type']], ['bill.create']);
        final queued = (ops.single['payload'] as Map)['bill'] as Map;
        expect(queued['title'], 'Dinner at Kolachi');
        expect(queued['total'], 120);
      });

      test('an edit of a synced expense is queued with a notice for each person',
          () async {
        final id = await create();
        await markSynced(id);
        final done = await repo.updateBill(
          billId: id,
          title: 'Dinner',
          subtotal: 150,
          splitType: 'equal',
          splits: shares({'me': 50, 'fa': 50, 'fb': 50}),
          merchantPayments: {'me': 150},
        );
        expect(done, isTrue);
        final stored = (await repo.billById(id))!;
        expect(stored.total, 150);
        expect(stored.participantIds, containsAll(['me', 'fa', 'fb']));
        expect(stored.paymentDebts.map((debt) => debt.debtorUid),
            unorderedEquals(['fa', 'fb']));
        expect(await db.billSyncState(id), 'pending');

        final ops = await db.peekOutbox();
        expect([for (final op in ops) op['type']],
            ['bill.update', 'notify', 'notify']);
        final fields = (ops.first['payload'] as Map)['fields'] as Map;
        expect(fields['total'], 150);
        expect(fields['participantIds'], containsAll(['me', 'fa', 'fb']));
        final notices = {
          for (final op in ops.skip(1))
            (op['payload'] as Map)['toUid']: op['payload'] as Map,
        };
        expect(notices.keys, unorderedEquals(['fa', 'fb']));
        expect(notices['fa']!['type'], 'bill_updated');
        expect(notices['fa']!['title'], 'Expense updated');
        expect(notices['fb']!['title'], 'Added to an expense');
        expect(notices['fb']!['billId'], id);
      });

      test('nothing is queued when nothing changed', () async {
        final id = await create();
        await markSynced(id);
        final done = await repo.updateBill(
          billId: id,
          title: 'Dinner',
          subtotal: 100,
          splitType: 'equal',
          splits: shares({'me': 50, 'fa': 50}),
          merchantPayments: {'me': 100},
        );
        expect(done, isTrue);
        expect(await outboxTypes(), isEmpty);
        expect(await db.billSyncState(id), 'synced');
      });

      test('once a payment is recorded the amounts can no longer change',
          () async {
        final id = await create();
        await markSynced(id);
        await repo.setPaymentDebtSettled(
            billId: id, debtId: 'fa|me', settledAmount: 20);
        final done = await repo.updateBill(
          billId: id,
          title: 'Dinner',
          subtotal: 200,
          splitType: 'equal',
          splits: shares({'me': 100, 'fa': 100}),
          merchantPayments: {'me': 200},
        );
        expect(done, isFalse);
        expect((await repo.billById(id))!.total, 100);
        expect(await outboxTypes(), ['bill.setDebt']);
      });

      test('someone else cannot edit it', () async {
        final theirs = _ledgerBill(id: 'theirs', createdBy: 'fa');
        await db.upsertBill(theirs.id, theirs.toMap(), syncState: 'synced');
        final done = await repo.updateBill(
          billId: 'theirs',
          title: 'Mine now',
          subtotal: 100,
          splitType: 'equal',
          splits: shares({'me': 50, 'fa': 50}),
          merchantPayments: {'me': 100},
        );
        expect(done, isFalse);
        expect((await repo.billById('theirs'))!.title, 'Dinner');
      });

      test('invalid edits are rejected and change nothing', () async {
        final id = await create();
        await markSynced(id);
        Future<void> attempt({
          String title = 'Dinner',
          double subtotal = 100,
          Map<String, double> amounts = const {'me': 50, 'fa': 50},
          Map<String, double> paid = const {'me': 100},
        }) =>
            repo.updateBill(
              billId: id,
              title: title,
              subtotal: subtotal,
              splitType: 'custom',
              splits: shares(amounts),
              merchantPayments: paid,
            );
        // Nobody can be removed from an expense.
        await expectLater(
            attempt(amounts: const {'me': 100}), throwsArgumentError);
        // Shares must add up to the total.
        await expectLater(attempt(subtotal: 120), throwsArgumentError);
        // It needs a title and someone who paid.
        await expectLater(attempt(title: '  '), throwsArgumentError);
        await expectLater(attempt(paid: const {}), throwsArgumentError);
        expect((await repo.billById(id))!.total, 100);
        expect(await outboxTypes(), isEmpty);
      });
    });

    group('rename', () {
      test('a synced expense can be renamed, even after a payment', () async {
        final id = await create();
        await markSynced(id);
        await repo.setPaymentDebtSettled(
            billId: id, debtId: 'fa|me', settledAmount: 20);
        expect(await repo.renameBill(id, ' Kolachi dinner '), isTrue);
        final stored = (await repo.billById(id))!;
        expect(stored.title, 'Kolachi dinner');
        expect(stored.total, 100);
        expect(await outboxTypes(), ['bill.setDebt', 'bill.rename', 'notify']);
        expect(await db.hasQueuedBillEdits(id), isTrue);
      });

      test('renaming before the first sync is folded into the create',
          () async {
        final id = await create();
        expect(await repo.renameBill(id, 'Kolachi dinner'), isTrue);
        final ops = await db.peekOutbox();
        expect([for (final op in ops) op['type']], ['bill.create']);
        expect(((ops.single['payload'] as Map)['bill'] as Map)['title'],
            'Kolachi dinner');
      });

      test('an empty, unchanged or foreign rename does nothing', () async {
        final id = await create();
        await markSynced(id);
        expect(await repo.renameBill(id, '   '), isFalse);
        expect(await repo.renameBill(id, 'Dinner'), isTrue);
        expect(await outboxTypes(), isEmpty);
        final theirs = _ledgerBill(id: 'theirs', createdBy: 'fa');
        await db.upsertBill(theirs.id, theirs.toMap(), syncState: 'synced');
        expect(await repo.renameBill('theirs', 'Mine'), isFalse);
      });
    });

    test('discarding queued edits keeps queued payments', () async {
      final id = await create();
      await markSynced(id);
      await repo.updateBill(
        billId: id,
        title: 'Dinner',
        subtotal: 120,
        splitType: 'equal',
        splits: shares({'me': 60, 'fa': 60}),
        merchantPayments: {'me': 120},
      );
      await repo.setPaymentDebtSettled(
          billId: id, debtId: 'fa|me', settledAmount: 10);
      await db.discardQueuedBillEdits(id);
      expect(await outboxTypes(), ['bill.setDebt']);
      expect(await db.hasQueuedBillEdits(id), isFalse);
    });
  });
}
