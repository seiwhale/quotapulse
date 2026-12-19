import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../state/app_controller.dart';

class TimelineScreen extends StatelessWidget {
  const TimelineScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final now = controller.nowUtc;
    final events = controller.timelineEvents;

    final today = <TimelineEvent>[];
    final next7 = <TimelineEvent>[];
    final thisMonth = <TimelineEvent>[];

    for (final e in events) {
      final diff = e.atUtc.difference(now);
      if (diff.inHours < 24) {
        today.add(e);
      } else if (diff.inDays < 7) {
        next7.add(e);
      } else if (diff.inDays <= 31) {
        thisMonth.add(e);
      }
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              s.timelineTitle,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            FilledButton.tonalIcon(
              key: const Key('export_ics_button'),
              onPressed: () => _showIcsDialog(context, s),
              icon: const Icon(Icons.calendar_month, size: 18),
              label: Text(s.exportIcs),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (events.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                s.timelineEmpty,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          )
        else ...<Widget>[
          if (today.isNotEmpty)
            _TimelineSection(
              heading: s.groupToday,
              events: today,
              nowUtc: now,
              strings: s,
            ),
          if (next7.isNotEmpty)
            _TimelineSection(
              heading: s.groupNext7Days,
              events: next7,
              nowUtc: now,
              strings: s,
            ),
          if (thisMonth.isNotEmpty)
            _TimelineSection(
              heading: s.groupThisMonth,
              events: thisMonth,
              nowUtc: now,
              strings: s,
            ),
        ],
      ],
    );
  }

  Future<void> _showIcsDialog(BuildContext context, AppStrings s) {
    final ics = controller.exportIcs();
    return showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(s.icsPreviewTitle),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: SelectableText(
                ics,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
          actions: <Widget>[
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: ics));
                if (dialogContext.mounted) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text(s.copied)),
                  );
                }
              },
              icon: const Icon(Icons.copy, size: 16),
              label: Text(s.copy),
            ),
            FilledButton(
              key: const Key('close_dialog_button'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(s.close),
            ),
          ],
        );
      },
    );
  }
}

class _TimelineSection extends StatelessWidget {
  const _TimelineSection({
    required this.heading,
    required this.events,
    required this.nowUtc,
    required this.strings,
  });

  final String heading;
  final List<TimelineEvent> events;
  final DateTime nowUtc;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: 8, top: 4),
          child: Text(
            heading,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
        Card(
          child: Column(
            children: <Widget>[
              for (var i = 0; i < events.length; i++) ...<Widget>[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    events[i].kind == TimelineEventKind.reset
                        ? Icons.refresh
                        : Icons.receipt_long,
                    color: events[i].kind == TimelineEventKind.reset
                        ? cs.primary
                        : cs.tertiary,
                  ),
                  title: Text(
                    events[i].title,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${events[i].subtitle}'
                    '${events[i].amountLabel != null ? ' · ${events[i].amountLabel}' : ''}',
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(
                    strings.formatCountdown(
                      events[i].atUtc.difference(nowUtc),
                    ),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
