import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:splitwize/data/app_repository.dart';
import 'package:splitwize/data/local_database.dart';
import 'package:splitwize/models/models.dart';
import 'package:splitwize/services/firestore_service.dart';
import 'package:splitwize/services/secure_storage_service.dart';
import 'package:splitwize/services/sync_service.dart';

import 'test_harness.dart';

class RecordingRemote extends FirestoreService {
  final writes = <String>[];
  final bills = <Map<String, dynamic>>[];
  final uploads = <String>[];
  Completer<void>? writeGate;
  final writeStarted = Completer<void>();
  bool failWrites = false;
  bool currencyForbidden = false;
  int pulls = 0;
  Future<void> Function()? beforePull;
  List<AppUser> connections = [];
  int connectionPulls = 0;
  bool failConnections = false;
  Completer<void>? connectionGate;
  List<AppUser> profiles = [];
  BillGroup? invitationGroup;
  bool invitationForbidden = false;
  @override
  Future<BillGroup?> getGroup(String groupId) async {
    if (invitationForbidden) {
      throw FirebaseException(
          plugin: 'cloud_firestore', code: 'permission-denied');
    }
    return invitationGroup;
  }

  @override
  Future<List<AppUser>> fetchUsers(List<String> uids) async =>
      profiles.where((user) => uids.contains(user.uid)).toList();

  @override
  Future<void> setGroupCurrency(String groupId, String code) async {
    if (!writeStarted.isCompleted) writeStarted.complete();
    await writeGate?.future;
    if (currencyForbidden) {
      throw FirebaseException(
          plugin: 'cloud_firestore', code: 'permission-denied');
    }
    if (failWrites) throw StateError('Network unavailable');
    writes.add(groupId);
  }

  /// Runs while a bill create is on its way to the server.
  Future<void> Function()? duringBillPush;

  @override
  Future<void> pushBill(Map<String, dynamic> map) async {
    if (failWrites) throw StateError('Network unavailable');
    bills.add(Map.of(map));
    await duringBillPush?.call();
  }

  final deletedBills = <String>[];
  final billUpdates = <String, Map<String, dynamic>>{};
  final renames = <String, String>{};
  final settlements = <String>[];
  final notices = <Map<String, String?>>[];
  bool refuseBillUpdates = false;
  Bill? serverBill;

  @override
  Future<void> deleteBill(String billId) async => deletedBills.add(billId);

  @override
  Future<bool> updateBillDetails(
      String billId, Map<String, dynamic> fields) async {
    if (refuseBillUpdates) return false;
    billUpdates[billId] = Map.of(fields);
    return true;
  }

  @override
  Future<void> renameBill(String billId, String title) async =>
      renames[billId] = title;

  @override
  Future<Bill?> fetchBill(String billId) async => serverBill;

  @override
  Future<void> setPaymentDebtSettled({
    required String billId,
    required String debtId,
    required double settledAmount,
  }) async =>
      settlements.add('$billId/$debtId/$settledAmount');

  @override
  Future<void> sendNotification({
    required String toUid,
    required String title,
    required String body,
    required String type,
    String? billId,
    String? groupId,
    String? fromUid,
    String? fromName,
    String? fromEmail,
    String? groupName,
  }) async =>
      notices.add({'toUid': toUid, 'type': type, 'billId': billId});

  @override
  Future<String> uploadReceipt(String billId, File file) async {
    uploads.add(billId);
    return 'https://example.com/$billId.jpg';
  }

  @override
  Future<List<Bill>> fetchBillsDelta(String uid, {DateTime? since}) async {
    pulls++;
    await beforePull?.call();
    return [];
  }

  @override
  Future<List<BillGroup>> fetchGroupsDelta(String uid,
          {DateTime? since}) async =>
      [];

  @override
  Future<List<AppNotification>> fetchNotificationsDelta(String uid,
          {DateTime? since}) async =>
      [];

  @override
  Future<List<ConnectionRequest>> fetchRequests(String uid,
          {DateTime? since}) async =>
      [];

  @override
  Future<List<AppUser>> fetchConnectionMirrors(String uid) async {
    connectionPulls++;
    await connectionGate?.future;
    if (failConnections) throw StateError('Could not load friends');
    return connections;
  }
}

void main() {
  setUpAll(initTestEnv);
  late LocalDatabase db;
  late AppRepository repo;
  late RecordingRemote remote;
  late SyncService sync;
  var online = true;

  setUp(() async {
    await LocalDatabase.deleteForUid('sync-test');
    db = await LocalDatabase.open('sync-test');
    remote = RecordingRemote();
    repo = AppRepository(
        db: db,
        remote: remote,
        secure: SecureStorageService(),
        myUid: 'sync-test');
    sync = SyncService(repository: repo, remote: remote);
    online = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => [online ? 'wifi' : 'none'],
    );
  });

  tearDown(() async {
    sync.dispose();
    repo.dispose();
    await LocalDatabase.deleteForUid('sync-test');
  });

  Future<void> enqueueCurrency(String id) =>
      db.enqueue('group.currency', {'groupId': id, 'currency': 'USD'});

  test(
      'a rejected legacy member currency edit restores the group and unblocks sync',
      () async {
    const current = BillGroup(
      id: 'g1',
      name: 'Shared group',
      createdBy: 'owner',
      members: ['owner', 'sync-test'],
      invited: [],
      currency: 'USD',
    );
    await db.upsertGroup(current.id, current.copyWith(currency: 'EUR').toMap());
    await db
        .enqueue('group.currency', {'groupId': current.id, 'currency': 'EUR'});
    remote.invitationGroup = current;
    remote.currencyForbidden = true;

    await sync.syncNow();

    expect(remote.writes, isEmpty);
    expect((await repo.groupById(current.id))!.currency, 'USD');
    expect(await db.outboxCount(), 0);
    expect(remote.pulls, greaterThan(0));
    expect(sync.current.error, isNull);
  });

  test('drains more than one outbox batch in order before pulling', () async {
    for (var i = 0; i < 205; i++) {
      await enqueueCurrency('$i');
    }
    remote.beforePull = () async => expect(await db.outboxCount(), 0);
    await sync.syncNow();
    expect(remote.writes, List.generate(205, (i) => '$i'));
    expect(sync.current.pending, 0);
    expect(sync.current.error, isNull);
  });

  test('friends refresh bypasses a failed outbox and updates live connections',
      () async {
    await enqueueCurrency('blocked');
    remote.failWrites = true;
    await sync.syncNow();
    expect(remote.connectionPulls, 0);
    remote.connections = [friendA, friendB];
    final next =
        repo.watchConnections().firstWhere((users) => users.length == 2);
    await sync.refreshConnections();
    expect((await next).map((user) => user.uid).toSet(), {'fa', 'fb'});
    expect(await db.outboxCount(), 1);
    expect(remote.pulls, 0);
  });

  test('failed friends refresh preserves cached connections and can retry',
      () async {
    await repo.applyRemoteConnections([friendA]);
    remote.failConnections = true;
    await expectLater(sync.refreshConnections(), throwsStateError);
    expect((await repo.watchConnections().first).single.uid, 'fa');
    remote.failConnections = false;
    remote.connections = [friendA, friendB];
    await sync.refreshConnections();
    expect((await repo.watchConnections().first).length, 2);
  });

  test('overlapping friends refreshes share one remote read', () async {
    remote.connectionGate = Completer<void>();
    final first = sync.refreshConnections();
    final second = sync.refreshConnections();
    expect(remote.connectionPulls, 1);
    remote.connectionGate!.complete();
    await Future.wait([first, second]);
    expect(remote.connectionPulls, 1);
  });

  test('friends refresh retains rich profiles from sparse mirrors', () async {
    await db.upsertUser(friendA.uid, friendA.toProfileMap());
    remote.connections = [
      const AppUser(uid: 'fa', displayName: 'Friend A', email: '')
    ];
    await sync.refreshConnections();
    expect((await repo.watchConnections().first).single.email, friendA.email);
    expect((await repo.getCachedUser('fa'))!.email, friendA.email);
  });

  test('friends refresh fetches missing emails for existing connections',
      () async {
    remote.connections = [
      const AppUser(uid: 'fa', displayName: 'Friend A', email: '')
    ];
    remote.profiles = [friendA];
    await sync.refreshConnections();
    expect((await repo.watchConnections().first).single.email, friendA.email);
  });

  test('friends refresh preserves pending accepts and pending removals',
      () async {
    const request = ConnectionRequest(
        id: 'accept-me',
        fromUid: 'fa',
        fromName: 'Friend A',
        toUid: 'sync-test',
        toName: 'Me',
        status: 'pending');
    await repo.acceptConnectionRequest(request);
    remote.connections = [];
    await sync.refreshConnections();
    expect((await repo.watchConnections().first).single.uid, 'fa');
    await repo.removeConnection('fa');
    remote.connections = [friendA];
    await sync.refreshConnections();
    expect(await repo.watchConnections().first, isEmpty);
  });

  test('failed writes preserve FIFO order and retry on the next sync',
      () async {
    await enqueueCurrency('first');
    await enqueueCurrency('second');
    remote.failWrites = true;
    await sync.syncNow();
    expect(await db.outboxCount(), 2);
    expect((await db.peekOutbox()).first['retries'], 1);
    expect(remote.pulls, 0);
    expect(sync.current.error, isNotNull);
    remote.failWrites = false;
    await sync.syncNow();
    expect(remote.writes, ['first', 'second']);
    expect(await db.outboxCount(), 0);
    expect(sync.current.error, isNull);
  });

  test('offline sync retains pending changes', () async {
    await enqueueCurrency('first');
    online = false;
    await sync.syncNow();
    expect(sync.current.online, isFalse);
    expect(sync.current.pending, 1);
    expect(remote.writes, isEmpty);
    expect(remote.pulls, 0);
  });

  test('a cancelled group invitation is removed when access is withdrawn',
      () async {
    const invitation = BillGroup(
        id: 'cancelled',
        name: 'Trip',
        createdBy: 'owner',
        members: ['owner'],
        invited: ['sync-test']);
    await repo.applyRemoteGroup(invitation);
    remote.invitationForbidden = true;
    await sync.refreshGroupInvitation(invitation.id);
    expect(await repo.groupById(invitation.id), isNull);
    expect(await repo.watchGroupInvites().first, isEmpty);
  });

  test(
      'an invitation refresh fetches the inviter profile for older invitations',
      () async {
    remote.invitationGroup = const BillGroup(
        id: 'legacy-invite',
        name: 'Trip',
        createdBy: 'fa',
        members: ['fa'],
        invited: ['sync-test']);
    remote.profiles = [friendA];
    await sync.refreshGroupInvitation('legacy-invite');
    expect((await repo.getCachedUser('fa'))!.email, friendA.email);
  });

  test('concurrent callers wait for the active sync to complete', () async {
    await enqueueCurrency('first');
    remote.writeGate = Completer<void>();
    final first = sync.syncNow();
    await remote.writeStarted.future;
    var completed = false;
    final second = sync.syncNow().then((_) => completed = true);
    await Future<void>.delayed(Duration.zero);
    expect(completed, isFalse);
    remote.writeGate!.complete();
    await Future.wait([first, second]);
    expect(completed, isTrue);
    expect(remote.writes, ['first']);
    expect(sync.current.syncing, isFalse);
  });

  test('disposing during a write stops sync before accessing the closed DB',
      () async {
    await enqueueCurrency('first');
    remote.writeGate = Completer<void>();
    final pending = sync.syncNow();
    await remote.writeStarted.future;
    sync.dispose();
    await LocalDatabase.close();
    remote.writeGate!.complete();
    await pending;
    expect(remote.pulls, 0);
    await sync.syncNow();
  });

  test('a removed receipt is not resurrected from the queued create', () async {
    final file =
        File('${Directory.systemTemp.path}/splitwize-sync-receipt.jpg');
    await file.writeAsBytes([1, 2, 3]);
    addTearDown(() async {
      if (await file.exists()) await file.delete();
    });
    const bill = Bill(
        id: 'receipt-test',
        title: 'Lunch',
        subtotal: 10,
        tipPercent: 0,
        total: 10,
        splitType: 'equal',
        createdBy: 'sync-test',
        createdByName: 'Me',
        participantIds: ['sync-test'],
        splits: []);
    await db.upsertBill(bill.id, bill.toMap(), syncState: 'pending');
    await db.enqueue('bill.create', {
      'bill': {
        ...bill.toMap(),
        'id': bill.id,
        'receiptLocalPath': file.path,
        'receiptImageUrl': 'https://example.com/old.jpg',
      }
    });
    await sync.syncNow();
    expect(remote.uploads, isEmpty);
    expect(remote.bills.single['receiptImageUrl'], isNull);
    expect((await repo.billById(bill.id))!.receiptImageUrl, isNull);
  });

  group('editing and deleting an expense', () {
    const me = AppUser(uid: 'sync-test', displayName: 'Me', email: 'me@x.com');

    Future<String> syncedBill() async {
      final id = await repo.createBill(
        title: 'Dinner',
        subtotal: 100,
        tipPercent: 0,
        creator: me,
        groupId: 'g1',
        groupName: 'Trip',
        splitType: 'equal',
        splits: const [
          BillSplit(uid: 'sync-test', displayName: 'Me', amount: 50),
          BillSplit(uid: 'f1', displayName: 'Friend', amount: 50),
        ],
        merchantPayments: const {'sync-test': 100},
        currency: 'USD',
      );
      await sync.syncNow();
      expect(remote.bills.single['id'], id);
      expect(await db.billSyncState(id), 'synced');
      return id;
    }

    Future<void> editTotal(String id, double total) => repo.updateBill(
          billId: id,
          title: 'Dinner',
          subtotal: total,
          splitType: 'equal',
          splits: [
            BillSplit(uid: 'sync-test', displayName: 'Me', amount: total / 2),
            BillSplit(uid: 'f1', displayName: 'Friend', amount: total / 2),
          ],
          merchantPayments: {'sync-test': total},
        );

    test('an edit is sent as an update and the expense is synced again',
        () async {
      final id = await syncedBill();
      await editTotal(id, 120);
      expect(await db.billSyncState(id), 'pending');

      await sync.syncNow();

      expect(remote.billUpdates[id]!['total'], 120);
      expect(remote.notices.single['toUid'], 'f1');
      expect(remote.notices.single['type'], 'bill_updated');
      expect(await db.billSyncState(id), 'synced');
      expect(await db.outboxCount(), 0);
    });

    test('an edit made while the create was being sent still reaches the server',
        () async {
      remote.duringBillPush = () => repo.renameBill(
            remote.bills.single['id'] as String,
            'Renamed mid-flight',
          );
      final id = await syncedBill();
      remote.duringBillPush = null;

      // The server first got the original, then the edit was sent on top.
      expect(remote.bills.single['title'], 'Dinner');
      expect(remote.billUpdates[id]!['title'], 'Renamed mid-flight');
      expect((await repo.billById(id))!.title, 'Renamed mid-flight');
      expect(await db.billSyncState(id), 'synced');
      expect(await db.outboxCount(), 0);
    });

    test('a rename and a delete reach the server in order', () async {
      final id = await syncedBill();
      await repo.renameBill(id, 'Kolachi dinner');
      await sync.syncNow();
      expect(remote.renames[id], 'Kolachi dinner');
      expect(await db.billSyncState(id), 'synced');

      await repo.deleteBill(id);
      await sync.syncNow();
      expect(remote.deletedBills, [id]);
      expect(remote.notices.last['type'], 'bill_deleted');
      expect(await repo.billById(id), isNull);
      expect(await db.outboxCount(), 0);
    });

    test(
        'an edit refused because a payment landed first is undone, '
        'its notices dropped and the payment kept', () async {
      final id = await syncedBill();
      await editTotal(id, 120);
      await repo.setPaymentDebtSettled(
          billId: id, debtId: 'f1|sync-test', settledAmount: 10);
      // Meanwhile a friend recorded a payment on another phone.
      remote.refuseBillUpdates = true;
      remote.serverBill = (await repo.billById(id))!.copyWith(
        title: 'Dinner (server copy)',
        total: 100,
      );

      await sync.syncNow();

      final stored = (await repo.billById(id))!;
      expect(stored.title, 'Dinner (server copy)');
      expect(stored.total, 100);
      expect(remote.billUpdates, isEmpty);
      expect(remote.notices, isEmpty);
      // The payment recorded on this phone is still sent.
      expect(remote.settlements, ['$id/f1|sync-test/10.0']);
      expect(await db.billSyncState(id), 'synced');
      expect(await db.outboxCount(), 0);
    });
  });
}
