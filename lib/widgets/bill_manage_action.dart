import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/models.dart';
import '../providers/core_providers.dart';
import '../providers/data_providers.dart';
import '../screens/create_bill_screen.dart';
import '../utils/bill_edit_rules.dart';
import '../utils/money.dart';

enum _ManageChoice { edit, rename, delete }

/// The creator's menu on the expense screen: edit, rename, delete.
///
/// Only the person who created an expense sees it. Editing the amounts and the
/// split is offered until a payment is recorded; after that only the title can
/// change, because a recorded payment is an exact figure that a new total or
/// share would make wrong.
class BillManageAction extends ConsumerWidget {
  const BillManageAction({super.key, required this.billId});

  final String billId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bill = ref.watch(billProvider(billId)).value;
    final uid = ref.watch(currentUidProvider);
    if (bill == null || uid == null || bill.createdBy != uid) {
      return const SizedBox.shrink();
    }
    final canEdit = billDetailsEditable(bill);
    final theme = Theme.of(context);
    return PopupMenuButton<_ManageChoice>(
      tooltip: 'Manage expense',
      onSelected: (choice) => _run(context, ref, bill, choice),
      itemBuilder: (context) => [
        if (canEdit)
          const PopupMenuItem(
            value: _ManageChoice.edit,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.edit_outlined),
              title: Text('Edit expense'),
            ),
          )
        else
          PopupMenuItem(
            value: _ManageChoice.rename,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('Rename'),
              subtitle: billHasRecordedPayments(bill)
                  ? const Text('Amounts are locked — a payment was recorded')
                  : null,
            ),
          ),
        PopupMenuItem(
          value: _ManageChoice.delete,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.delete_outline, color: theme.colorScheme.error),
            title: Text('Delete expense',
                style: TextStyle(color: theme.colorScheme.error)),
          ),
        ),
      ],
    );
  }

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Bill bill,
    _ManageChoice choice,
  ) async {
    switch (choice) {
      case _ManageChoice.edit:
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => CreateBillScreen(editBill: bill),
        ));
      case _ManageChoice.rename:
        final title = await showDialog<String>(
          context: context,
          builder: (_) => _RenameDialog(initial: bill.title),
        );
        if (title == null || !context.mounted) return;
        final repo = await ref.read(appRepositoryProvider.future);
        final done = await repo.renameBill(bill.id, title);
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(done ? 'Expense renamed.' : 'Could not rename it.'),
        ));
      case _ManageChoice.delete:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (_) => _DeleteDialog(bill: bill),
        );
        if (confirmed != true || !context.mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        final navigator = Navigator.of(context);
        final repo = await ref.read(appRepositoryProvider.future);
        final done = await repo.deleteBill(bill.id);
        messenger.showSnackBar(SnackBar(
          content:
              Text(done ? 'Expense deleted.' : 'Could not delete the expense.'),
        ));
        if (done && navigator.mounted) navigator.pop();
    }
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});

  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final title = _controller.text.trim();
    if (title.isNotEmpty) Navigator.of(context).pop(title);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename expense'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Title',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

class _DeleteDialog extends StatelessWidget {
  const _DeleteDialog({required this.bill});

  final Bill bill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final payments = recordedPayments(bill);
    return AlertDialog(
      title: const Text('Delete this expense?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '"${bill.title}" will be removed for everyone in it, and '
              'balances will update. This cannot be undone.',
            ),
            if (payments.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Payments already recorded on it will be removed too:',
                style: theme.textTheme.titleSmall
                    ?.copyWith(color: theme.colorScheme.error),
              ),
              const SizedBox(height: 6),
              for (final payment in payments)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    '• ${payment.from} paid ${payment.to} '
                    '${formatMoney(payment.amount, bill.currency)}',
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}
