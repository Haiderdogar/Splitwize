import 'dart:ui' as ui;

import 'package:currency_picker/currency_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'quick_split_math.dart';
import 'split_wheel.dart';

void openQuickSplit(BuildContext context, {String currency = 'PKR'}) {
  FocusScope.of(context).unfocus();
  final still = MediaQuery.disableAnimationsOf(context);
  Navigator.of(context).push(PageRouteBuilder<void>(
    transitionDuration: still ? Duration.zero : const Duration(milliseconds: 340),
    reverseTransitionDuration:
        still ? Duration.zero : const Duration(milliseconds: 230),
    pageBuilder: (_, animation, secondary) =>
        QuickSplitScreen(currency: currency),
    transitionsBuilder: (_, animation, secondary, child) {
      final progress = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: progress,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, .055), end: Offset.zero)
              .animate(progress),
          child: child,
        ),
      );
    },
  ));
}

class QuickSplitTile extends StatelessWidget {
  const QuickSplitTile({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.sizeOf(context).width < 350 ||
        MediaQuery.textScalerOf(context).scale(14) > 21;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: SplitwizePalette.forest,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Row(children: [
              if (!small) ...[
                const SplitWheel(people: 4, payer: 1, size: 66),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Quick split',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            color: Colors.white, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    const Text('Divide a bill without a group',
                        style: TextStyle(color: Color(0xffd7e9df))),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const CircleAvatar(
                radius: 18,
                backgroundColor: SplitwizePalette.lime,
                foregroundColor: SplitwizePalette.forestDark,
                child: Icon(Icons.arrow_forward_rounded, size: 21),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A temporary calculator. Closing this route discards all input.
/// No provider, local ledger, analytics or Firebase writes are involved.
class QuickSplitScreen extends StatefulWidget {
  const QuickSplitScreen({super.key, this.currency = 'PKR'});
  final String currency;

  @override
  State<QuickSplitScreen> createState() => _QuickSplitScreenState();
}

class _QuickSplitScreenState extends State<QuickSplitScreen> {
  late QuickMoney _money = QuickMoney(widget.currency);
  final _amount = TextEditingController();
  final _names = <String>['Organizer', 'Guest 1'];
  int _payer = 0;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _resize(int delta) {
    FocusScope.of(context).unfocus();
    setState(() {
      if (delta > 0) {
        var number = _names.length;
        while (_names.any((n) => n.toLowerCase() == 'guest $number')) {
          number++;
        }
        _names.add('Guest $number');
      } else {
        // Keep the payer stable even when the last slot paid the bill.
        final index = _payer == _names.length - 1
            ? _names.length - 2
            : _names.length - 1;
        _names.removeAt(index);
        if (index < _payer) _payer--;
      }
    });
  }

  Future<void> _rename(int index) async {
    FocusScope.of(context).unfocus();
    final form = GlobalKey<FormState>();
    var draft = _names[index];
    final value = await showDialog<String>(
      context: context,
      builder: (context) {
        void save() {
          if (form.currentState!.validate()) {
            Navigator.pop(context, draft.trim());
          }
        }

        return AlertDialog(
          scrollable: true,
          title: const Text('Edit name'),
          content: Form(
            key: form,
            child: TextFormField(
              initialValue: draft,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              maxLength: 32,
              decoration: const InputDecoration(labelText: 'Name'),
              onChanged: (value) => draft = value,
              onFieldSubmitted: (_) => save(),
              validator: (input) {
                final name = input?.trim().toLowerCase() ?? '';
                if (name.isEmpty) return 'Enter a name';
                for (var i = 0; i < _names.length; i++) {
                  if (index != i && _names[i].toLowerCase() == name) {
                    return 'Choose a different name';
                  }
                }
                return null;
              },
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(onPressed: save, child: const Text('Save')),
          ],
        );
      },
    );
    if (mounted && value != null) setState(() => _names[index] = value);
  }

  Future<void> _preview(QuickSplit split) async {
    FocusScope.of(context).unfocus();
    final copied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Split summary',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 16),
              SelectableText(split.summary,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      height: 1.65, fontFeatures: const [ui.FontFeature.tabularFigures()])),
              const Divider(height: 32),
              const Text('Copy the summary to share it in your chat.'),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Copy summary'),
                onPressed: () async {
                  try {
                    await Clipboard.setData(ClipboardData(text: split.summary));
                    if (context.mounted) Navigator.pop(context, true);
                  } on PlatformException {
                    if (context.mounted) Navigator.pop(context, false);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || copied == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(copied
          ? 'Summary copied'
          : 'Could not copy. Select the summary text to copy it manually.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = _money.parse(_amount.text);
    final split = total == null
        ? null
        : QuickSplit(total: total, payer: _payer, names: _names, money: _money);
    final hasError = _amount.text.isNotEmpty && split == null;
    final large = MediaQuery.textScalerOf(context).scale(14) > 21;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quick split', maxLines: 1,
            overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Reset split',
            onPressed: () {
              FocusScope.of(context).unfocus();
              setState(() {
                _amount.clear();
                _names
                  ..clear()
                  ..addAll(['Organizer', 'Guest 1']);
                _payer = 0;
              });
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 570),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _AmountCard(
                    split: split,
                    count: _names.length,
                    payer: _payer,
                    money: _money,
                    controller: _amount,
                    onChanged: (_) => setState(() {}),
                    onCurrency: () {
                      FocusScope.of(context).unfocus();
                      showCurrencyPicker(
                        context: context,
                        favorite: const ['PKR', 'USD', 'AED', 'GBP', 'EUR'],
                        onSelect: (c) {
                          if (mounted) setState(() => _money = QuickMoney(c.code));
                        },
                      );
                    },
                  ),
                  if (hasError)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          'Enter a positive amount with up to 10 whole digits '
                          'and ${_money.digits} decimal places. Use a dot and no commas.',
                          style: TextStyle(color: scheme.error),
                        ),
                      ),
                    ),
                  const SizedBox(height: 20),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 6,
                    children: [
                      Text('People', style: theme.textTheme.titleLarge),
                      Material(
                        borderRadius: BorderRadius.circular(30),
                        color: scheme.surfaceContainer,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: 'Remove last non-paying guest',
                            onPressed: _names.length == 2 ? null : () => _resize(-1),
                            icon: const Icon(Icons.remove_rounded),
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 34),
                            child: Text('${_names.length}',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.titleMedium),
                          ),
                          IconButton(
                            tooltip: 'Add person',
                            onPressed: _names.length == 20 ? null : () => _resize(1),
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ]),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Tap a name to choose who paid the bill.',
                      style: TextStyle(color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 12),
                  for (var i = 0; i < _names.length; i++)
                    _Person(
                      name: _names[i],
                      amount: split == null ? '—' : _money.format(split.share(i)),
                      selected: i == _payer,
                      large: large,
                      onEdit: () => _rename(i),
                      onSelect: () {
                        FocusScope.of(context).unfocus();
                        setState(() => _payer = i);
                      },
                    ),
                  if (split != null && split.total % _names.length != 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('Rounding adds ${_money.code} ${_money.format(1)} '
                          'to each of the first ${split.total % _names.length} '
                          'shares in the list.',
                          style: theme.textTheme.bodySmall),
                    ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: split == null ? null : () => _preview(split),
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('Preview summary'),
                  ),
                  const SizedBox(height: 14),
                  Text('Private calculation • Cleared when you leave',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AmountCard extends StatelessWidget {
  const _AmountCard({
    required this.split,
    required this.count,
    required this.payer,
    required this.money,
    required this.controller,
    required this.onChanged,
    required this.onCurrency,
  });

  final QuickSplit? split;
  final int count;
  final int payer;
  final QuickMoney money;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onCurrency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final result = split;
    final digits = money.digits;
    final share = result == null
        ? '—'
        : result.total % count == 0
            ? money.format(result.share(0))
            : '${money.format(result.share(count - 1))} – ${money.format(result.share(0))}';
    const lime = SplitwizePalette.lime;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff205448), SplitwizePalette.forestDark],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              children: [
                Text('Bill total', style: theme.textTheme.titleMedium
                    ?.copyWith(color: Colors.white)),
                TextButton.icon(
                  onPressed: onCurrency,
                  style: TextButton.styleFrom(
                      foregroundColor: lime, backgroundColor: Colors.white10,
                      shape: const StadiumBorder()),
                  icon: const Icon(Icons.expand_more_rounded),
                  label: Text(money.code),
                ),
              ],
            ),
            Semantics(
              label: 'Bill amount in ${money.code}',
              child: TextField(
                key: const ValueKey('quick-total'),
                controller: controller,
                onChanged: onChanged,
                keyboardType: TextInputType.numberWithOptions(decimal: digits > 0),
                cursorColor: lime,
                style: const TextStyle(
                    color: Colors.white, fontSize: 38, letterSpacing: -1.1,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [ui.FontFeature.tabularFigures()]),
                decoration: InputDecoration(
                  filled: false,
                  hintText: money.format(0),
                  hintStyle: const TextStyle(color: Color(0xffaed0c4)),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  isDense: true,
                ),
              ),
            ),
            const Divider(height: 24, color: Colors.white24),
            LayoutBuilder(builder: (context, constraints) {
              final compact = constraints.maxWidth < 255 ||
                  MediaQuery.textScalerOf(context).scale(14) > 21;
              final label = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Per person',
                      style: TextStyle(color: Color(0xffd5e9dd))),
                  const SizedBox(height: 6),
                  Semantics(
                    liveRegion: true,
                    label: '${money.code} $share per person',
                    excludeSemantics: true,
                    child: AnimatedSwitcher(
                      duration: still ? Duration.zero : const Duration(milliseconds: 190),
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.centerLeft,
                        children: [...previous, if (current != null) current],
                      ),
                      child: Text(share,
                          key: ValueKey(share),
                          style: theme.textTheme.headlineSmall?.copyWith(
                              color: lime,
                              fontFeatures: const [ui.FontFeature.tabularFigures()])),
                    ),
                  ),
                ],
              );
              final wheel = SplitWheel(people: count, payer: payer, size: 87);
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [label, Center(child: wheel)],
                );
              }
              return Row(children: [
                Expanded(child: label),
                const SizedBox(width: 8),
                wheel,
              ]);
            }),
          ],
        ),
      ),
    );
  }
}

class _Person extends StatelessWidget {
  const _Person({
    required this.name,
    required this.amount,
    required this.selected,
    required this.large,
    required this.onEdit,
    required this.onSelect,
  });

  final String name;
  final String amount;
  final bool selected;
  final bool large;
  final VoidCallback onEdit;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final amountLabel = Text(amount, style: theme.textTheme.titleMedium
        ?.copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()]));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AnimatedContainer(
        duration: duration,
        decoration: BoxDecoration(
          color: selected ? colors.secondaryContainer : colors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? colors.primary : colors.outlineVariant),
        ),
        child: Row(children: [
          Expanded(
            child: Semantics(
              button: true,
              selected: selected,
              inMutuallyExclusiveGroup: true,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: onSelect,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 6, 14),
                    child: Row(children: [
                      AnimatedScale(
                        duration: duration,
                        scale: selected ? 1 : .85,
                        child: Icon(selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                            color: selected ? colors.primary : colors.outline),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: LayoutBuilder(builder: (context, size) {
                        final stack = large || size.maxWidth < 190 ||
                            amount.length > 10;
                        final person = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, style: theme.textTheme.titleMedium),
                            if (selected) Text('Paid the bill',
                                style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.primary, fontWeight: FontWeight.w700)),
                            if (stack) amountLabel,
                          ],
                        );
                        if (stack) return person;
                        return Row(children: [
                          Expanded(child: person),
                          const SizedBox(width: 6),
                          Flexible(child: amountLabel),
                        ]);
                      })),
                    ]),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Rename $name',
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined, size: 19),
          ),
        ]),
      ),
    );
  }
}
