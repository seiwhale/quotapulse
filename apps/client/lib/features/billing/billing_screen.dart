import 'package:flutter/material.dart';

import '../../core/engine/roi_analyzer.dart';
import '../../state/app_controller.dart';

class BillingScreen extends StatelessWidget {
  const BillingScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final cs = Theme.of(context).colorScheme;
    final monthlyUsd = controller.totalMonthlySpendUsd;
    final annualUsd = monthlyUsd * 12.0;
    final byCurrency = controller.monthlySpendByCurrency;
    final byProvider = controller.spendByProviderUsd;
    final renewals = controller.timelineEvents
        .where(
          (e) =>
              e.kind == TimelineEventKind.renewal &&
              e.atUtc.difference(controller.nowUtc).inDays <= 7,
        )
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: <Widget>[
            _SpendStatCard(
              title: s.monthlySpend,
              value: '\$${monthlyUsd.toStringAsFixed(2)}',
              subtitle: byCurrency.isEmpty
                  ? 'USD 0.00'
                  : byCurrency.entries
                      .map(
                        (e) => '${e.key} ${e.value.toStringAsFixed(0)}',
                      )
                      .join(' · '),
              icon: Icons.payments_outlined,
            ),
            _SpendStatCard(
              title: s.annualSpend,
              value: '\$${annualUsd.toStringAsFixed(0)}',
              subtitle: '${controller.subscriptions.length} active plans',
              icon: Icons.trending_up,
            ),
          ],
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  s.spendByProvider,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                if (byProvider.isEmpty)
                  Text(
                    '\$0.00',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  )
                else
                  for (final entry in byProvider.entries) ...<Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            entry.key,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          '\$${entry.value.toStringAsFixed(2)}/mo',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: monthlyUsd > 0
                            ? (entry.value / monthlyUsd).clamp(0.0, 1.0)
                            : 0.0,
                        minHeight: 7,
                        backgroundColor: cs.outlineVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  s.upcomingRenewals,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                if (renewals.isEmpty)
                  Text(
                    s.noUpcomingRenewals,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  )
                else
                  for (final r in renewals)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.event_repeat),
                      title: Text(r.title, overflow: TextOverflow.ellipsis),
                      subtitle: Text(r.amountLabel ?? ''),
                      trailing: Text(
                        s.formatCountdown(r.atUtc.difference(controller.nowUtc)),
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          s.roiSectionTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        for (final sub in controller.subscriptions)
          _RoiCard(
            displayName: sub.displayName,
            report: controller.roiFor(sub),
            controller: controller,
          ),
      ],
    );
  }
}

class _SpendStatCard extends StatelessWidget {
  const _SpendStatCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
  });

  final String title;
  final String value;
  final String subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 165, maxWidth: 280),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(icon, size: 18, color: cs.primary),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.labelMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(value, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoiCard extends StatelessWidget {
  const _RoiCard({
    required this.displayName,
    required this.report,
    required this.controller,
  });

  final String displayName;
  final RoiReport report;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  displayName,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('${s.roiScoreLabel}: ${report.score0to100}/100'),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(s.roiLabel(report.label)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              report.suggestedAction,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: <Widget>[
                Text(
                  '${s.capHits}: ${report.hitCapCount}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                if (report.estimatedMonthlySavingsUsd > 0)
                  Text(
                    '${s.estimatedSavings}: \$${report.estimatedMonthlySavingsUsd.toStringAsFixed(2)}/mo',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
