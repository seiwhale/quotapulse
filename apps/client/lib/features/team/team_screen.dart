import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../state/app_controller.dart';

class TeamScreen extends StatelessWidget {
  const TeamScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final cs = Theme.of(context).colorScheme;
    final ws = controller.teamWorkspace;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Text(
              ws?.name ?? s.teamWorkspaceTitle,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.tonalIcon(
                  onPressed: () => _showCreateDialog(context, s),
                  icon: const Icon(Icons.group_add, size: 18),
                  label: Text(s.createTeam),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showJoinDialog(context, s),
                  icon: const Icon(Icons.vpn_key_outlined, size: 18),
                  label: Text(s.joinTeam),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (ws == null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                s.noTeamHint,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
            ),
          )
        else ...<Widget>[
          _buildBudgetCard(context, s, ws),
          const SizedBox(height: 12),
          _buildMembersCard(context, s, ws),
          const SizedBox(height: 12),
          _buildBoardLinkCard(context, s),
        ],
        const SizedBox(height: 12),
        _buildShareableSubsCard(context, s),
      ],
    );
  }

  Widget _buildBudgetCard(
    BuildContext context,
    AppStrings s,
    TeamWorkspaceState ws,
  ) {
    final cs = Theme.of(context).colorScheme;
    final spend = controller.aggregateTeamSpendUsd;
    final ratio = ws.monthlyBudgetUsd > 0
        ? (spend / ws.monthlyBudgetUsd).clamp(0.0, 1.0)
        : 0.0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    s.teamBudgetUsage,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  '\$${spend.toStringAsFixed(0)} / \$${ws.monthlyBudgetUsd.toStringAsFixed(0)}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 9,
                backgroundColor: cs.outlineVariant,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${s.inviteCodeField}: ${ws.inviteCode}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMembersCard(
    BuildContext context,
    AppStrings s,
    TeamWorkspaceState ws,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              s.teamMembersTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final m in ws.members)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  child: Text(m.name.isNotEmpty ? m.name[0] : '?'),
                ),
                title: Text(m.name, overflow: TextOverflow.ellipsis),
                subtitle: Text('${m.role} · ${m.sharedCount} shared'),
                trailing: Text('\$${m.monthlyContributionUsd.toStringAsFixed(0)}/mo'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBoardLinkCard(BuildContext context, AppStrings s) {
    final url = controller.teamBoardCapabilityUrl;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              s.teamBoardLink,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SelectableText(
              url,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: url));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(s.copied)),
                  );
                }
              },
              icon: const Icon(Icons.copy, size: 16),
              label: Text(s.copyBoardLink),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildShareableSubsCard(BuildContext context, AppStrings s) {
    final subs = controller.subscriptions;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              s.shareableSubsTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (subs.isEmpty)
              Text(s.radarEmptyTitle)
            else
              for (final sub in subs)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    sub.displayName,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${sub.currency} ${(sub.monthlyPrice ?? 0).toStringAsFixed(0)}/mo',
                  ),
                  value: sub.shareToTeamId != null,
                  onChanged: (bool value) =>
                      controller.toggleShareToTeam(sub.id, value),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateDialog(BuildContext context, AppStrings s) async {
    final nameCtrl = TextEditingController(text: 'AI Platform Team');
    final budgetCtrl = TextEditingController(text: '500');
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(s.createTeam),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: nameCtrl,
                decoration: InputDecoration(labelText: s.teamNameField),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: budgetCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: s.teamBudgetField),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                await controller.createTeamWorkspace(
                  nameCtrl.text,
                  double.tryParse(budgetCtrl.text) ?? 500.0,
                );
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop();
                }
              },
              child: Text(s.save),
            ),
          ],
        );
      },
    );
    nameCtrl.dispose();
    budgetCtrl.dispose();
  }

  Future<void> _showJoinDialog(BuildContext context, AppStrings s) async {
    final codeCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(s.joinTeam),
          content: TextField(
            controller: codeCtrl,
            decoration: InputDecoration(
              labelText: s.inviteCodeField,
              hintText: 'QP-8492',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                await controller.joinTeamWorkspace(codeCtrl.text);
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop();
                }
              },
              child: Text(s.joinTeam),
            ),
          ],
        );
      },
    );
    codeCtrl.dispose();
  }
}
