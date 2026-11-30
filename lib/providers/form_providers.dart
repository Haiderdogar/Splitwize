import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/app_repository.dart';
import '../models/models.dart';
import '../utils/invitation_notification_content.dart';
import '../utils/money.dart';
import 'core_providers.dart';
import 'data_providers.dart';

part 'form_providers.g.dart';

// ---------------------------------------------------------------------------
// Sign in
// ---------------------------------------------------------------------------

/// Holds the in-progress state of the Google sign-in button.
@riverpod
class SignIn extends _$SignIn {
  @override
  bool build() => false;

  /// Returns null on success/cancellation, an error message otherwise.
  Future<String?> signIn() async {
    // The button is disabled while busy; also guard overlapping calls from
    // callbacks that were already queued before the widget rebuilt.
    if (state) return null;
    state = true;
    try {
      // A successful Firebase sign-in updates authStateChangesProvider,
      // replacing SignInScreen with HomeShell. Since this generated provider
      // is autoDispose, it may be destroyed *during* this await.
      await ref.read(authServiceProvider).signInWithGoogle();

      // Notification registration is owned by initNotificationsProvider,
      // which AuthFlow watches after the auth state changes. Running it here
      // again is redundant and could outlive the sign-in button's provider.
      return null;
    } catch (e) {
      return 'Sign-in failed: $e';
    } finally {
      // Riverpod 3 rejects any use of a disposed Notifier/Ref. After the
      // sign-in screen disappears, the async login can still finish.
      if (ref.mounted) state = false;
    }
  }
}

// ---------------------------------------------------------------------------
// Create bill form
// ---------------------------------------------------------------------------

class CreateBillFormState {
  final String title;
  final String subtotal; // raw text from the field
  final String? groupId;
  final Set<String> selected; // uids to split between
  final String splitType; // equal | percentage | custom
  final Map<String, String> percents; // uid -> raw text
  final Map<String, String> amounts; // uid -> raw text
  final String paymentMode; // single | multiple merchant payers
  final String? payerUid; // required when a single friend paid
  final Map<String, String> payments; // uid -> raw merchant payment
  final bool saving;
  final String? selectionInitializedFor; // groupId or null

  /// Local path of the compressed receipt photo (optional), stored in the
  /// app documents folder until SyncService uploads it to Firebase Storage.
  final String? receiptPath;

  /// True while the camera/gallery picker or compression is running.
  final bool receiptBusy;

  /// The expense being edited, or null when creating a new one.
  final String? editingBillId;

  /// People who are already in the expense being edited. They stay in it:
  /// someone removed here would never be told, and their phone would keep
  /// the old copy.
  final Set<String> lockedUids;

  const CreateBillFormState({
    this.title = '',
    this.subtotal = '',
    this.groupId,
    this.selected = const {},
    this.splitType = 'equal',
    this.percents = const {},
    this.amounts = const {},
    this.paymentMode = 'single',
    this.payerUid,
    this.payments = const {},
    this.saving = false,
    this.selectionInitializedFor,
    this.receiptPath,
    this.receiptBusy = false,
    this.editingBillId,
    this.lockedUids = const {},
  });

  bool get isEditing => editingBillId != null;

  double get subtotalValue {
    final value = double.tryParse(subtotal.replaceAll(',', '.'));
    // Keep cents within the exact integer range, and keep invalid pasted
    // values out of previews as well as submission.
    if (value == null || !value.isFinite || value.abs() > 90071992547409) {
      return 0;
    }
    return (value * 100).round() / 100;
  }

  double get total => subtotalValue;

  CreateBillFormState copyWith({
    String? title,
    String? subtotal,
    Set<String>? selected,
    String? splitType,
    Map<String, String>? percents,
    Map<String, String>? amounts,
    String? paymentMode,
    String? payerUid,
    bool clearPayer = false,
    Map<String, String>? payments,
    bool? saving,
    String? selectionInitializedFor,
    String? receiptPath,
    bool clearReceipt = false,
    bool? receiptBusy,
  }) {
    return CreateBillFormState(
      title: title ?? this.title,
      subtotal: subtotal ?? this.subtotal,
      groupId: groupId,
      selected: selected ?? this.selected,
      splitType: splitType ?? this.splitType,
      percents: percents ?? this.percents,
      amounts: amounts ?? this.amounts,
      paymentMode: paymentMode ?? this.paymentMode,
      payerUid: clearPayer ? null : (payerUid ?? this.payerUid),
      payments: payments ?? this.payments,
      saving: saving ?? this.saving,
      selectionInitializedFor:
          selectionInitializedFor ?? this.selectionInitializedFor,
      receiptPath: clearReceipt ? null : (receiptPath ?? this.receiptPath),
      receiptBusy: receiptBusy ?? this.receiptBusy,
      editingBillId: editingBillId,
      lockedUids: lockedUids,
    );
  }
}

/// The text of a money amount as a person would type it: whole amounts
/// without decimals, everything else with two.
String _amountText(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(2);

@riverpod
class CreateBillForm extends _$CreateBillForm {
  @override
  CreateBillFormState build() => const CreateBillFormState();

  void setTitle(String v) => state = state.copyWith(title: v);

  void setSubtotal(String v) => state = state.copyWith(subtotal: v);

  void setSplitType(String v) => state = state.copyWith(splitType: v);

  /// A new group starts with a fresh selection and empty share inputs,
  /// while the expense details and receipt are preserved.
  void setGroup(String? id) {
    // An existing expense stays in its group.
    if (state.isEditing || state.groupId == id) return;
    state = CreateBillFormState(
      title: state.title,
      subtotal: state.subtotal,
      groupId: id,
      splitType: state.splitType,
      // Group changes clear prior payer selections and payment inputs.
      receiptPath: state.receiptPath,
    );
  }

  void toggleMember(String uid, bool selected) {
    // The creator must always be included in a shared expense.
    if (!selected &&
        state.groupId != null &&
        uid == ref.read(currentUidProvider)) {
      return;
    }
    // People already in an expense being edited cannot be taken out of it.
    if (!selected && state.lockedUids.contains(uid)) return;
    final next = Set<String>.of(state.selected);
    if (selected) {
      next.add(uid);
    } else {
      next.remove(uid);
    }
    final remainingPayments = Map<String, String>.of(state.payments)
      ..removeWhere((key, value) => !next.contains(key));
    state = state.copyWith(
      selected: next,
      payments: remainingPayments,
      clearPayer: state.payerUid != null && !next.contains(state.payerUid),
    );
  }

  /// Select everyone in this group, or clear everybody except the creator.
  void selectAllMembers(List<AppUser> members, bool selectAll) {
    if (state.groupId == null) return;
    final uid = ref.read(currentUidProvider);
    final next = selectAll
        ? members.map((m) => m.uid).toSet()
        : members
            .where((m) => m.uid == uid || state.lockedUids.contains(m.uid))
            .map((m) => m.uid)
            .toSet();
    final remainingPayments = Map<String, String>.of(state.payments)
      ..removeWhere((key, value) => !next.contains(key));
    state = state.copyWith(
      selected: next,
      payments: remainingPayments,
      clearPayer: state.payerUid != null && !next.contains(state.payerUid),
    );
  }

  /// The recorder may choose any selected member as the merchant payer.
  void setPayer(String? uid) {
    if (uid != null && !state.selected.contains(uid)) return;
    state = state.copyWith(payerUid: uid, clearPayer: uid == null);
  }

  void setPaymentMode(String mode) {
    if (mode != 'single' && mode != 'multiple') return;
    state = state.copyWith(
      paymentMode: mode,
      clearPayer: mode != 'single',
      payments: const {},
    );
  }

  void setMerchantPayment(String uid, String value) {
    if (!state.selected.contains(uid)) return;
    state = state.copyWith(
      payments: Map<String, String>.of(state.payments)..[uid] = value,
    );
  }

  void setPercent(String uid, String v) {
    final next = Map<String, String>.of(state.percents)..[uid] = v;
    state = state.copyWith(percents: next);
  }

  void setAmount(String uid, String v) {
    final next = Map<String, String>.of(state.amounts)..[uid] = v;
    state = state.copyWith(amounts: next);
  }

  /// Fills the form with an existing expense so it can be edited. Replaces
  /// everything: the group and the people already in the expense are fixed,
  /// the rest can change.
  void loadFromBill(Bill bill) {
    final single = bill.merchantPayments.length == 1;
    state = CreateBillFormState(
      title: bill.title,
      subtotal: _amountText(bill.total),
      groupId: bill.groupId,
      selected: bill.splits.map((split) => split.uid).toSet(),
      splitType: bill.splitType,
      percents: {
        for (final split in bill.splits)
          if (split.percent != null) split.uid: _amountText(split.percent!),
      },
      amounts: {
        for (final split in bill.splits) split.uid: _amountText(split.amount),
      },
      paymentMode: single ? 'single' : 'multiple',
      payerUid: single ? bill.merchantPayments.keys.single : null,
      payments: single
          ? const {}
          : {
              for (final entry in bill.merchantPayments.entries)
                entry.key: _amountText(entry.value),
            },
      // The selection is already known; don't reset it to just me.
      selectionInitializedFor: bill.groupId,
      editingBillId: bill.id,
      lockedUids: bill.splits.map((split) => split.uid).toSet(),
    );
  }

  /// Picks a receipt photo from the gallery or camera, compresses it
  /// (max 1280px, JPEG quality 70 — typically 150–300 KB instead of
  /// several MB) and stores it in the app documents folder until sync
  /// uploads it. Returns null on success/cancel, an error otherwise.
  Future<String?> pickReceipt(ImageSource source) async {
    if (state.receiptBusy) return null;
    state = state.copyWith(receiptBusy: true);
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
      );
      if (picked == null) return null; // user cancelled
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'receipts'));
      if (!await dir.exists()) await dir.create(recursive: true);
      final target = p.join(
        dir.path,
        'receipt_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      final compressed = await FlutterImageCompress.compressAndGetFile(
        picked.path,
        target,
        minWidth: 1280,
        minHeight: 1280,
        quality: 70,
        format: CompressFormat.jpeg,
      );
      final path = compressed?.path ?? picked.path;
      final old = state.receiptPath;
      if (old != null && old != path) {
        try {
          await File(old).delete();
        } catch (_) {}
      }
      state = state.copyWith(receiptPath: path);
      return null;
    } catch (e) {
      return 'Could not attach photo: $e';
    } finally {
      state = state.copyWith(receiptBusy: false);
    }
  }

  /// Removes the attached receipt photo (and its temp file).
  Future<void> removeReceipt() async {
    final path = state.receiptPath;
    state = state.copyWith(clearReceipt: true);
    if (path != null) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
  }

  /// The creator is the only default participant for a selected group.
  /// Never overwrite subsequent manual selections.
  void autoSelect(List<AppUser> members) {
    final key = state.groupId;
    if (key == null ||
        state.selectionInitializedFor == key ||
        members.isEmpty) {
      return;
    }
    final uid = ref.read(currentUidProvider);
    state = state.copyWith(
      selected: members.where((m) => m.uid == uid).map((m) => m.uid).toSet(),
      selectionInitializedFor: key,
    );
  }

  /// Validates and creates the bill. Returns null on success, an error
  /// message otherwise.
  Future<String?> submit() async {
    if (state.saving) return 'A bill is already being saved.';
    if (state.receiptBusy) return 'Wait for the receipt photo to finish.';
    final draft = state;
    // Lock before the first await so quick repeated taps cannot create
    // duplicates. Use one snapshot even if fields change during a save.
    state = state.copyWith(saving: true);
    try {
      return await _submit(draft);
    } finally {
      if (ref.mounted) state = state.copyWith(saving: false);
    }
  }

  Future<String?> _submit(CreateBillFormState draft) async {
    final uid = ref.read(currentUidProvider);
    if (uid == null) return 'Not signed in.';
    if (draft.groupId == null) return 'Select a group first.';
    final members =
        ref.read(createBillMembersProvider).value ?? const <AppUser>[];
    final selectedMembers =
        members.where((m) => draft.selected.contains(m.uid)).toList();

    if (draft.title.trim().isEmpty) return 'Give the bill a title.';
    if (draft.subtotalValue <= 0 || draft.total <= 0) {
      return 'Enter a valid bill amount.';
    }
    if (selectedMembers.length < 2 ||
        !selectedMembers.any((member) => member.uid == uid)) {
      return 'Select at least two group members, including yourself.';
    }
    if (draft.lockedUids
        .any((lockedUid) => !selectedMembers.any((m) => m.uid == lockedUid))) {
      return 'Someone in this expense is no longer in the group, so it cannot '
          'be edited. Delete it and add it again instead.';
    }

    late final AppRepository repo;
    late final AppUser me;
    // The bill's currency: the group's currency when splitting in a
    // group, otherwise my default currency (Profile → settings).
    var currency = 'USD';
    String? groupName;
    try {
      repo = await ref.read(appRepositoryProvider.future);
      final profile = await repo.getUser(uid);
      if (profile == null) return 'Profile not found.';
      me = profile;
      currency = me.currencyCode;
      final groups = await ref.read(myGroupsProvider.future);
      final matches = groups.where((g) => g.id == draft.groupId);
      if (matches.isEmpty) return 'Selected group is no longer available.';
      final group = matches.first;
      groupName = group.name;
      currency = group.currency;
    } catch (e) {
      return 'Could not create bill: $e';
    }

    final total = draft.total;
    final splits = <BillSplit>[];

    if (draft.splitType == 'equal') {
      // Whole cents so shares always add up exactly.
      final totalCents = (total * 100).round();
      final base = totalCents ~/ selectedMembers.length;
      final remainder = totalCents % selectedMembers.length;
      for (var i = 0; i < selectedMembers.length; i++) {
        splits.add(BillSplit(
          uid: selectedMembers[i].uid,
          displayName: selectedMembers[i].displayName,
          amount: (base + (i < remainder ? 1 : 0)) / 100,
        ));
      }
    } else if (draft.splitType == 'percentage') {
      double sum = 0;
      final pcts = <String, double>{};
      for (final m in selectedMembers) {
        final p =
            double.tryParse((draft.percents[m.uid] ?? '').replaceAll(',', '.'));
        if (p == null || !p.isFinite || p < 0 || p > 100) {
          return 'Enter a valid percentage for ${m.displayName}.';
        }
        pcts[m.uid] = p;
        sum += p;
      }
      if ((sum - 100).abs() > 0.01) {
        return 'Percentages add up to ${sum.toStringAsFixed(1)}% — they must total 100%.';
      }
      // Largest-remainder allocation keeps the sum exact even when every
      // individual percentage would round down (or up).
      final totalCents = (total * 100).round();
      final quotas = [
        for (final m in selectedMembers) totalCents * (pcts[m.uid]! / sum),
      ];
      final cents = quotas.map((q) => q.floor()).toList();
      final order = List.generate(cents.length, (i) => i)
        ..sort((a, b) {
          final comparison =
              (quotas[b] - cents[b]).compareTo(quotas[a] - cents[a]);
          return comparison == 0 ? a.compareTo(b) : comparison;
        });
      final remainder = totalCents - cents.fold<int>(0, (a, b) => a + b);
      for (var i = 0; i < remainder; i++) {
        cents[order[i % order.length]]++;
      }
      for (var i = 0; i < selectedMembers.length; i++) {
        final m = selectedMembers[i];
        splits.add(BillSplit(
          uid: m.uid,
          displayName: m.displayName,
          amount: cents[i] / 100,
          percent: pcts[m.uid],
        ));
      }
    } else {
      var sumCents = 0;
      final amts = <String, int>{};
      for (final m in selectedMembers) {
        final a =
            double.tryParse((draft.amounts[m.uid] ?? '').replaceAll(',', '.'));
        if (a == null || !a.isFinite || a < 0 || a > 90071992547409) {
          return 'Enter a valid amount for ${m.displayName}.';
        }
        amts[m.uid] = (a * 100).round();
        sumCents += amts[m.uid]!;
      }
      if (sumCents != (total * 100).round()) {
        return 'Custom amounts total ${formatMoney(sumCents / 100, currency)} but the bill is ${formatMoney(total, currency)}.';
      }
      for (final m in selectedMembers) {
        splits.add(BillSplit(
          uid: m.uid,
          displayName: m.displayName,
          amount: amts[m.uid]! / 100,
        ));
      }
    }

    // Merchant payments must be explicit, independently of who records
    // the expense. Validate in integer cents; even one unpaid cent blocks
    // submission rather than silently altering someone's share.
    final totalCents = (total * 100).round();
    final merchantPayments = <String, double>{};
    if (draft.paymentMode == 'single') {
      final payer = draft.payerUid;
      if (payer == null || !selectedMembers.any((m) => m.uid == payer)) {
        return 'Choose who paid the restaurant bill.';
      }
      merchantPayments[payer] = total;
    } else if (draft.paymentMode == 'multiple') {
      var amountPaidCents = 0;
      for (final member in selectedMembers) {
        final text = (draft.payments[member.uid] ?? '0').trim();
        final amount = double.tryParse(text.replaceAll(',', '.'));
        if (amount == null ||
            !amount.isFinite ||
            amount < 0 ||
            amount > 90071992547409) {
          return 'Enter a valid payment for ${member.displayName}.';
        }
        final cents = (amount * 100).round();
        amountPaidCents += cents;
        if (cents > 0) merchantPayments[member.uid] = cents / 100;
      }
      if (merchantPayments.isEmpty) {
        return 'Select at least one friend who paid the bill.';
      }
      if (amountPaidCents != totalCents) {
        return 'Payments total ${formatMoney(amountPaidCents / 100, currency)} '
            'but the bill is ${formatMoney(total, currency)}.';
      }
    } else {
      return 'Choose how the bill was paid.';
    }

    final editingId = draft.editingBillId;
    if (editingId != null) {
      try {
        final saved = await repo.updateBill(
          billId: editingId,
          title: draft.title,
          subtotal: draft.subtotalValue,
          splitType: draft.splitType,
          splits: splits,
          merchantPayments: merchantPayments,
        );
        if (!saved) {
          return 'This expense can no longer be edited — a payment has been '
              'recorded. You can still rename it.';
        }
        return null;
      } catch (e) {
        return 'Could not save changes: $e';
      }
    }

    try {
      // Local-first: store who paid the merchant and calculate exactly
      // who must reimburse whom. The creator need not be the payer.
      await repo.createBill(
        title: draft.title.trim(),
        subtotal: draft.subtotalValue,
        tipPercent: 0,
        creator: me,
        groupId: draft.groupId,
        groupName: groupName,
        splitType: draft.splitType,
        splits: splits,
        merchantPayments: merchantPayments,
        receiptLocalPath: draft.receiptPath,
        currency: currency,
      );
      return null;
    } catch (e) {
      return 'Could not create bill: $e';
    }
  }
}

/// Currency for the selected group, or the user's default while choosing.
@riverpod
String billFormCurrency(Ref ref) {
  final uid = ref.watch(currentUidProvider);
  final groupId = ref.watch(createBillFormProvider.select((s) => s.groupId));
  if (groupId != null) {
    final groups = ref.watch(myGroupsProvider).value ?? const <BillGroup>[];
    for (final g in groups) {
      if (g.id == groupId) return g.currency;
    }
  }
  if (uid == null) return 'USD';
  return ref.watch(currentAppUserProvider).value?.currencyCode ?? 'USD';
}

/// Load only the selected group's members, never people from other groups.
@riverpod
Future<List<AppUser>> createBillMembers(Ref ref) async {
  final groupId = ref.watch(createBillFormProvider.select((s) => s.groupId));
  if (groupId == null || ref.watch(currentUidProvider) == null) {
    return const <AppUser>[];
  }
  return ref.watch(groupMembersProvider(groupId).future);
}

// ---------------------------------------------------------------------------
// Create group form
// ---------------------------------------------------------------------------

class CreateGroupFormState {
  final String name;
  final Set<String> selected;
  final bool saving;

  /// The group's currency (ISO code). Null means "use my default" —
  /// resolved at submit time.
  final String? currency;

  const CreateGroupFormState({
    this.name = '',
    this.selected = const {},
    this.saving = false,
    this.currency,
  });

  CreateGroupFormState copyWith({
    String? name,
    Set<String>? selected,
    bool? saving,
    String? currency,
  }) {
    return CreateGroupFormState(
      name: name ?? this.name,
      selected: selected ?? this.selected,
      saving: saving ?? this.saving,
      currency: currency ?? this.currency,
    );
  }
}

@riverpod
class CreateGroupForm extends _$CreateGroupForm {
  @override
  CreateGroupFormState build() => const CreateGroupFormState();

  void setName(String v) => state = state.copyWith(name: v);

  /// The currency picked for the group (see the currency picker row on
  /// the create-group screen). Null = fall back to my default.
  void setCurrency(String code) => state = state.copyWith(currency: code);

  void toggle(String uid, bool selected) {
    final next = Set<String>.of(state.selected);
    if (selected) {
      next.add(uid);
    } else {
      next.remove(uid);
    }
    state = state.copyWith(selected: next);
  }

  /// Bulk invite or clear all friends currently shown in the checklist.
  /// The creator is never included in the invitee selection.
  void selectAllFriends(List<AppUser> friends, bool selected) {
    final me = ref.read(currentUidProvider);
    final uids = friends
        .where((friend) => friend.uid != me)
        .map((friend) => friend.uid)
        .toSet();
    final next = Set<String>.of(state.selected);
    if (selected) {
      next.addAll(uids);
    } else {
      next.removeAll(uids);
    }
    state = state.copyWith(selected: next);
  }

  /// Returns null on success, an error message otherwise.
  Future<String?> submit() async {
    final name = state.name.trim();
    if (name.isEmpty) return 'Give the group a name.';
    final uid = ref.read(currentUidProvider);
    if (uid == null) return 'Not signed in.';
    state = state.copyWith(saving: true);
    try {
      final repo = await ref.read(appRepositoryProvider.future);
      final me = await repo.getUser(uid);
      if (me == null) return 'Profile not found.';
      final connections = await ref.read(connectionsProvider.future);
      final invitees =
          connections.where((c) => state.selected.contains(c.uid)).toList();
      // Created locally (works offline); invites are queued behind it.
      final groupId = await repo.createGroup(
        name: name,
        creator: me,
        invitees: invitees,
        currency: state.currency ?? me.currencyCode,
      );
      for (final u in invitees) {
        await repo.sendNotification(
          toUid: u.uid,
          title: 'Group invitation',
          body: invitationNotificationBody(
                type: 'group_invite',
                fromName: me.displayName,
                fromEmail: me.email,
                groupName: name,
              ) ??
              'A group member invited you to join "$name".',
          type: 'group_invite',
          groupId: groupId,
          fromUid: me.uid,
          fromName: me.displayName,
          fromEmail: me.email,
          groupName: name,
        );
      }
      return null;
    } catch (e) {
      return 'Could not create group: $e';
    } finally {
      state = state.copyWith(saving: false);
    }
  }
}

// ---------------------------------------------------------------------------
// Add friend dialog
// ---------------------------------------------------------------------------

class AddFriendState {
  final String email;
  final bool searching;
  final AppUser? found;
  final String? error;

  const AddFriendState({
    this.email = '',
    this.searching = false,
    this.found,
    this.error,
  });

  AddFriendState copyWith({
    String? email,
    bool? searching,
    AppUser? found,
    String? error,
  }) {
    return AddFriendState(
      email: email ?? this.email,
      searching: searching ?? this.searching,
      found: found,
      error: error,
    );
  }
}

@riverpod
class AddFriend extends _$AddFriend {
  @override
  AddFriendState build() => const AddFriendState();

  void setEmail(String v) =>
      state = state.copyWith(email: v, found: null, error: null);

  Future<void> search() async {
    final email = state.email.trim();
    if (email.isEmpty) return;
    final myEmail = ref.read(firebaseAuthProvider).currentUser?.email ?? '';
    if (email.toLowerCase() == myEmail.toLowerCase()) {
      state = state.copyWith(error: 'That is your own email.');
      return;
    }
    state = state.copyWith(searching: true, error: null, found: null);
    try {
      // Needs the network; fails gracefully offline.
      final repo = await ref.read(appRepositoryProvider.future);
      final user = await repo.getUserByEmail(email);
      state = state.copyWith(
        searching: false,
        found: user,
        error: user == null ? 'No Splitwize account found for $email.' : null,
      );
    } catch (e) {
      state = state.copyWith(searching: false, error: 'Search failed: $e');
    }
  }

  /// Returns null on success, an error message otherwise.
  Future<String?> sendInvite() async {
    final found = state.found;
    final uid = ref.read(currentUidProvider);
    if (found == null || uid == null) return 'Nothing to send.';
    try {
      final repo = await ref.read(appRepositoryProvider.future);
      final me = await repo.getUser(uid);
      if (me == null) return 'Profile not found.';
      // Queued locally — the request is visible immediately and sent
      // to Firestore when the device is back online.
      await repo.sendConnectionRequest(from: me, to: found);
      await repo.sendNotification(
        toUid: found.uid,
        title: 'Connection invitation',
        body: invitationNotificationBody(
              type: 'friend_request',
              fromName: me.displayName,
              fromEmail: me.email,
            ) ??
            'Someone invited you to connect on Splitwize.',
        type: 'friend_request',
        fromUid: me.uid,
        fromName: me.displayName,
        fromEmail: me.email,
      );
      return null;
    } catch (e) {
      return 'Could not send invite: $e';
    }
  }
}

// ---------------------------------------------------------------------------
// Group invite dialog selection
// ---------------------------------------------------------------------------

/// Uids ticked inside the "invite to group" dialog.
@riverpod
class GroupInviteSelection extends _$GroupInviteSelection {
  @override
  Set<String> build() => {};

  void toggle(String uid, bool selected) {
    final next = Set<String>.of(state);
    if (selected) {
      next.add(uid);
    } else {
      next.remove(uid);
    }
    state = next;
  }

  void clear() => state = {};
}

// ---------------------------------------------------------------------------
// Onboarding flow (shown once per install)
// ---------------------------------------------------------------------------

class OnboardingFlowState {
  final int page;

  const OnboardingFlowState({this.page = 0});

  OnboardingFlowState copyWith({int? page}) =>
      OnboardingFlowState(page: page ?? this.page);
}

/// Drives the 3-page onboarding: owns the [PageController] (so the
/// screen itself can stay a StatelessWidget) and the current page
/// index used for the dots, background tint and button labels.
@riverpod
class OnboardingFlow extends _$OnboardingFlow {
  late final PageController _controller;

  PageController get controller => _controller;

  @override
  OnboardingFlowState build() {
    _controller = PageController();
    ref.onDispose(_controller.dispose);
    return const OnboardingFlowState();
  }

  void onPageChanged(int index) => state = state.copyWith(page: index);

  void next() => _controller.animateToPage(
        state.page + 1,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOutCubic,
      );

  void previous() => _controller.animateToPage(
        state.page - 1,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOutCubic,
      );
}
