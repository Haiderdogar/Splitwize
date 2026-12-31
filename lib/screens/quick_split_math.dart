import 'package:intl/intl.dart';

/// Money for private calculations. Do not convert a user's input to double:
/// even a single lost minor unit makes the shared summary incorrect.
class QuickMoney {
  QuickMoney(this.code)
      : digits = NumberFormat.currency(locale: 'en', name: code)
            .maximumFractionDigits,
        _group = NumberFormat.decimalPattern(
            code == 'PKR' || code == 'INR' ? 'en_IN' : 'en_US');

  final String code;
  final int digits;
  final NumberFormat _group;

  int get _unit => int.parse('1'.padRight(digits + 1, '0'));

  int? parse(String input) {
    final raw = input.trim();
    if (!RegExp(r'^[0-9]{1,10}(\.[0-9]*)?$').hasMatch(raw)) return null;
    final parts = raw.split('.');
    if (digits == 0 && parts.length > 1) return null;
    final fraction = parts.length == 2 ? parts.last : '';
    if (fraction.length > digits) return null;
    final value = int.parse(parts.first) * _unit +
        (int.tryParse(fraction.padRight(digits, '0')) ?? 0);
    return value > 0 ? value : null;
  }

  String format(int value) {
    final whole = _group.format(value ~/ _unit);
    if (digits == 0) return whole;
    final tail = (value % _unit).toString().padLeft(digits, '0');
    return '$whole.$tail';
  }
}

/// The organizer is always slot zero. Renaming a slot never moves the
/// remainder. This draft has no account, group or remote expense IDs.
class QuickSplit {
  QuickSplit({
    required this.total,
    required this.payer,
    required List<String> names,
    required this.money,
  }) : names = List.unmodifiable(names) {
    if (total <= 0 || names.length < 2 || payer < 0 || payer >= names.length) {
      throw ArgumentError('Invalid quick split');
    }
  }

  final int total;
  final int payer;
  final List<String> names;
  final QuickMoney money;

  int share(int index) =>
      total ~/ names.length + (index < total % names.length ? 1 : 0);

  int get reimbursement => total - share(payer);

  String get summary {
    String amount(int units) => '${money.code} ${money.format(units)}';
    return [
      'Splitwize · ${amount(total)} for ${names.length} people',
      '${names[payer]} paid the bill.',
      'Payer’s share: ${amount(share(payer))}',
      for (var i = 0; i < names.length; i++)
        if (i != payer)
          '${names[i]} → ${names[payer]}: ${amount(share(i))}',
      'Total to reimburse: ${amount(reimbursement)}',
    ].join('\n');
  }
}
