import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../providers/core_providers.dart';
import '../providers/data_providers.dart';
import '../utils/current_user_identity.dart';

/// The greeting for the hour of [now].
String greetingFor(DateTime now) {
  final hour = now.hour;
  if (hour >= 5 && hour < 12) return 'Good morning';
  if (hour >= 12 && hour < 17) return 'Good afternoon';
  if (hour >= 17 && hour < 22) return 'Good evening';
  return 'Hello';
}

/// The top of Home: a greeting and today's date.
///
/// Home deliberately shows no "owed to you / you owe" totals. Groups can use
/// different currencies and the app has no exchange rates, so no single figure
/// is honest across all of them; balances are shown per friend and per group,
/// where one currency applies.
class HomeGreeting extends ConsumerWidget {
  const HomeGreeting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final google = ref.watch(authStateChangesProvider).value;
    final identity = resolveCurrentUserIdentity(
      cached: ref.watch(currentAppUserProvider).value,
      googleName: google?.displayName,
      googleEmail: google?.email,
    );
    final now = DateTime.now();
    final greeting = greetingFor(now);
    final firstName = _firstName(identity.name);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            firstName.isEmpty ? greeting : '$greeting, $firstName',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 2),
          Text(
            DateFormat('EEEE, d MMMM').format(now),
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

String _firstName(String name) {
  // The identity falls back to this label when it knows nothing better.
  if (name == 'Your account') return '';
  return name.trim().split(RegExp(r'\s+')).first;
}
