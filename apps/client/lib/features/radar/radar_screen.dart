import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../../core/engine/alert_scheduler.dart';
import '../../core/engine/pace_predictor.dart';
import '../../core/models/subscription_models.dart';
import '../../l10n/app_strings.dart';
import '../../state/app_controller.dart';
import 'add_subscription_sheet.dart';

class RadarScreen extends StatelessWidget {
  const RadarScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final subs = controller.subscriptions;
    if (subs.isEmpty) {
      return _buildEmptyState(context, s);
    }
    if (controller.trayPreviewMode) {
      return _buildTrayPreview(context, s, subs);
    }

    final summary = controller.trayBridge.latestSummary;
    final antiWaste = controller.allAlerts
        .where((a) => a.type == AlertType.antiWaste)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _UrgentBanner(
          strings: s,
          nextResetLabel: summary?.nextResetLabel,
          antiWasteAlert: antiWaste.isNotEmpty ? antiWaste.first : null,
          onAdd: () => showAddSubscriptionSheet(context, controller),
        ),
        const SizedBox(height: 14),
        for (final sub in subs) ...<Widget>[
          _SubscriptionRadarCard(
            controller: controller,
            subscription: sub,
            windows: controller.windowsFor(sub.id),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context, AppStrings s) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.radar, size: 52, color: cs.primary),
                  const SizedBox(height: 14),
                  Text(
                    s.radarEmptyTitle,
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    s.radarEmptySubtitle,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: <Widget>[
                      FilledButton.icon(
                        key: const Key('add_subscription_button'),
                        onPressed: () =>
                            showAddSubscriptionSheet(context, controller),
                        icon: const Icon(Icons.add),
                        label: Text(s.addSubscription),
                      ),
                      OutlinedButton.icon(
                        key: const Key('load_demo_button'),
                        onPressed: () => controller.loadDemoSubscriptions(),
                        icon: const Icon(Icons.auto_awesome),
                        label: Text(s.loadDemo),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTrayPreview(
    BuildContext context,
    AppStrings s,
    List<Subscription> subs,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Card(
            elevation: 3,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(Icons.dock, size: 18, color: cs.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          s.compactTrayHeader,
                          style: Theme.of(context).textTheme.titleSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 18),
                  for (final sub in subs) ...<Widget>[
                    _CompactTrayRow(
                      controller: controller,
                      subscription: sub,
                      windows: controller.windowsFor(sub.id),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UrgentBanner extends StatelessWidget {
  const _UrgentBanner({
    required this.strings,
    required this.nextResetLabel,
    required this.antiWasteAlert,
    required this.onAdd,
  });

  final AppStrings strings;
  final String? nextResetLabel;
  final ScheduledAlert? antiWasteAlert;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.primaryContainer.withOpacity(0.45),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.schedule, color: cs.primary, size: 20),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '${strings.nextResetLabel}: ${nextResetLabel ?? '--'}',
                    style: Theme.of(context).textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            if (antiWasteAlert != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: cs.tertiaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.bolt,
                      size: 15,
                      color: cs.onTertiaryContainer,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '${strings.antiWasteLabel}: ${antiWasteAlert!.body}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: cs.onTertiaryContainer,
                            ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            FilledButton.tonalIcon(
              key: const Key('add_subscription_button'),
              onPressed: onAdd,
              icon: const Icon(Icons.add, size: 18),
              label: Text(strings.addSubscription),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactTrayRow extends StatelessWidget {
  const _CompactTrayRow({
    required this.controller,
    required this.subscription,
    required this.windows,
  });

  final AppController controller;
  final Subscription subscription;
  final List<QuotaWindowState> windows;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final now = controller.nowUtc;
    final primary = windows.isNotEmpty ? windows.first : null;
    final pct = primary?.effectiveUsedPercent ?? 0.0;
    final countdown = primary?.resetsAt != null
        ? s.formatCountdown(primary!.resetsAt!.difference(now))
        : '--';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                subscription.displayName,
                style: Theme.of(context).textTheme.labelLarge,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '${pct.toStringAsFixed(0)}% · $countdown',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (pct / 100.0).clamp(0.0, 1.0),
            minHeight: 6,
          ),
        ),
      ],
    );
  }
}

class _SubscriptionRadarCard extends StatelessWidget {
  const _SubscriptionRadarCard({
    required this.controller,
    required this.subscription,
    required this.windows,
  });

  final AppController controller;
  final Subscription subscription;
  final List<QuotaWindowState> windows;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final cs = Theme.of(context).colorScheme;
    final price = subscription.monthlyPrice;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        subscription.displayName,
                        style: Theme.of(context).textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${subscription.providerId} · ${subscription.tierId}'
                        '${price != null ? ' · ${subscription.currency} ${price.toStringAsFixed(0)}/mo' : ''}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: s.delete,
                  onPressed: () =>
                      controller.removeSubscription(subscription.id),
                  icon: const Icon(Icons.delete_outline, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < windows.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 20),
              _WindowProgressSection(
                controller: controller,
                subscription: subscription,
                window: windows[i],
              ),
            ],
            if (windows.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                s.evenPaceHint,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WindowProgressSection extends StatelessWidget {
  const _WindowProgressSection({
    required this.controller,
    required this.subscription,
    required this.window,
  });

  final AppController controller;
  final Subscription subscription;
  final QuotaWindowState window;

  Color _barColor(ColorScheme cs, double pct, PaceStatus status) {
    if (window.isStale) return cs.outline;
    if (pct >= 95 || status == PaceStatus.critical) return cs.error;
    if (pct >= 80 || status == PaceStatus.fast) return Colors.amber.shade700;
    return cs.primary;
  }

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final cs = Theme.of(context).colorScheme;
    final forecast = controller.forecastFor(window);
    final usedPct = window.effectiveUsedPercent ?? 0.0;
    final timePct = forecast.timeProgressPercent.clamp(0.0, 100.0);
    final resetsAt = window.resetsAt;
    final countdown = resetsAt == null
        ? '--'
        : s.formatCountdown(resetsAt.difference(controller.nowUtc));
    final isRolling = window.windowType == WindowType.rollingFromFirstUse;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              s.windowLabel(window.windowKey),
              style: Theme.of(context).textTheme.labelLarge,
            ),
            _StatusPill(
              label: s.provenanceLabel(window.provenance),
              background: cs.secondaryContainer,
              foreground: cs.onSecondaryContainer,
            ),
            _StatusPill(
              label: s.paceLabel(forecast.status),
              background: cs.outlineVariant,
              foreground: cs.onSurface,
            ),
            if (window.isStale)
              _StatusPill(
                label: s.staleBadge,
                background: cs.outlineVariant,
                foreground: cs.onSurfaceVariant,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Text(
              '${usedPct.toStringAsFixed(0)}%',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
            ),
            const Spacer(),
            Icon(Icons.timer_outlined, size: 15, color: cs.onSurfaceVariant),
            const SizedBox(width: 4),
            Text(
              countdown,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final width = constraints.maxWidth;
            final tickLeft =
                ((timePct / 100.0) * width).clamp(0.0, width - 2.0);
            return SizedBox(
              height: 14,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: <Widget>[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: LinearProgressIndicator(
                      value: (usedPct / 100.0).clamp(0.0, 1.0),
                      minHeight: 8,
                      color: _barColor(cs, usedPct, forecast.status),
                      backgroundColor: cs.outlineVariant,
                    ),
                  ),
                  if (timePct > 0)
                    Positioned(
                      left: tickLeft,
                      top: 0,
                      bottom: 0,
                      child: Container(
                        width: 2,
                        decoration: BoxDecoration(
                          color: cs.onSurface,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        if (isRolling ||
            window.provenance == Provenance.manualClock ||
            window.isStale)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              if (isRolling)
                OutlinedButton.icon(
                  key: const Key('start_timer_button'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => controller.startRollingWindowTimer(
                    subscription.id,
                    window.windowKey,
                  ),
                  icon: const Icon(Icons.play_arrow, size: 16),
                  label: Text(
                    window.windowKey == 'five_hour'
                        ? s.startFiveHourTimer
                        : s.startRollingTimer,
                  ),
                ),
              if (window.provenance == Provenance.manualClock ||
                  window.isStale) ...<Widget>[
                Text(
                  '${s.quickCalibrate}:',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
                for (final preset in const <int>[25, 50, 75, 100])
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text('$preset%'),
                    onPressed: () => controller.calibrateWindowUsage(
                      subscription.id,
                      window.windowKey,
                      preset.toDouble(),
                    ),
                  ),
              ],
            ],
          ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}
