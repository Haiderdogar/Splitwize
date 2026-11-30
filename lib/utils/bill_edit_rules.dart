import '../models/models.dart';

/// Whether anyone has already recorded a payment against [bill].
///
/// Once money has been recorded the amounts and split are fixed: a recorded
/// payment is an absolute figure, so changing the total or the shares under it
/// would make it wrong. Only the title can still change.
bool billHasRecordedPayments(Bill bill) =>
    recordedPayments(bill).isNotEmpty;

/// Whether the creator can still change [bill]'s amounts and split: nobody has
/// recorded a payment against it, it belongs to a group, and it says who paid
/// (older expenses without that cannot be re-split, only renamed or deleted).
bool billDetailsEditable(Bill bill) =>
    bill.groupId != null &&
    bill.hasPaymentLedger &&
    !billHasRecordedPayments(bill);

/// One recorded payment, for showing what a delete would also remove.
class RecordedPayment {
  const RecordedPayment({
    required this.from,
    required this.to,
    required this.amount,
  });

  final String from;
  final String to;
  final double amount;
}

/// The payments recorded so far, as "from paid to".
///
/// Expenses with a payment ledger record them on the debts. Older expenses
/// record them on each share; the creator's own share never counts, because it
/// is "paid" from the start.
List<RecordedPayment> recordedPayments(Bill bill) {
  if (bill.hasPaymentLedger) {
    return [
      for (final debt in bill.paymentDebts)
        if (debt.settledAmount > 0.004)
          RecordedPayment(
            from: debt.debtorName,
            to: debt.creditorName,
            amount: debt.settledAmount,
          ),
    ];
  }
  return [
    for (final split in bill.splits)
      if (split.uid != bill.createdBy && split.settledAmount > 0.004)
        RecordedPayment(
          from: split.displayName,
          to: bill.createdByName,
          amount: split.settledAmount,
        ),
  ];
}

/// Whether [a] and [b] describe the same expense as far as other people can
/// see: title, total, split method, who pays what and who owes what.
bool sameBillDetails(Bill a, Bill b) {
  if (a.title != b.title ||
      a.total != b.total ||
      a.splitType != b.splitType ||
      a.splits.length != b.splits.length ||
      a.merchantPayments.length != b.merchantPayments.length) {
    return false;
  }
  final shares = {for (final split in b.splits) split.uid: split.amount};
  for (final split in a.splits) {
    if (shares[split.uid] != split.amount) return false;
  }
  for (final entry in a.merchantPayments.entries) {
    if (b.merchantPayments[entry.key] != entry.value) return false;
  }
  return true;
}
