import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../state/app_controller.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _syncUrlCtrl;
  late final TextEditingController _ntfyTopicCtrl;

  @override
  void initState() {
    super.initState();
    _syncUrlCtrl = TextEditingController(text: widget.controller.syncServerUrl);
    _ntfyTopicCtrl = TextEditingController(text: widget.controller.ntfyTopic);
  }

  @override
  void dispose() {
    _syncUrlCtrl.dispose();
    _ntfyTopicCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.strings;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _SectionCard(
          title: s.appearanceSection,
          children: <Widget>[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.translate),
              title: Text(s.languageLabel),
              trailing: SegmentedButton<AppLocale>(
                segments: const <ButtonSegment<AppLocale>>[
                  ButtonSegment<AppLocale>(
                    value: AppLocale.en,
                    label: Text('EN'),
                  ),
                  ButtonSegment<AppLocale>(
                    value: AppLocale.zh,
                    label: Text('中文'),
                  ),
                ],
                selected: <AppLocale>{c.locale},
                onSelectionChanged: (Set<AppLocale> next) {
                  if (next.isNotEmpty) c.setLocale(next.first);
                },
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.dark_mode_outlined),
              title: Text(s.darkThemeLabel),
              value: c.themeMode == ThemeMode.dark,
              onChanged: (_) => c.toggleThemeMode(),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _SectionCard(
          title: s.alertsSection,
          children: <Widget>[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.quietHoursLabel),
              subtitle: Text(
                '${s.quietWindowLabel}: ${c.quietStartHour.toString().padLeft(2, '0')}:00 - ${c.quietEndHour.toString().padLeft(2, '0')}:00',
              ),
              value: c.quietHoursEnabled,
              onChanged: (bool v) =>
                  c.updateAlertSettings(quietHoursEnabled: v),
            ),
            Text(
              '${s.warningThresholdLabel}: ${c.warningThresholdPercent.clamp(50.0, 90.0).toStringAsFixed(0)}%',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            Builder(
              builder: (BuildContext context) {
                final warningValue = c.warningThresholdPercent.clamp(50.0, 90.0);
                final criticalMin = warningValue;
                final criticalValue =
                    c.criticalThresholdPercent.clamp(criticalMin, 100.0);
                final criticalDivisions =
                    ((100.0 - criticalMin) / 5.0).round().clamp(1, 10);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Slider(
                      key: const Key('warning_threshold_slider'),
                      value: warningValue,
                      min: 50,
                      max: 90,
                      divisions: 8,
                      onChanged: (double v) =>
                          c.updateAlertSettings(warningThresholdPercent: v),
                    ),
                    Text(
                      '${s.criticalThresholdLabel}: ${criticalValue.toStringAsFixed(0)}%',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    Slider(
                      key: const Key('critical_threshold_slider'),
                      value: criticalValue,
                      min: criticalMin,
                      max: 100,
                      divisions: criticalDivisions,
                      onChanged: (double v) =>
                          c.updateAlertSettings(criticalThresholdPercent: v),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildSyncCard(context, c, s),
        const SizedBox(height: 12),
        _buildNtfyCard(context, c, s),
        const SizedBox(height: 12),
        _buildLoopbackCard(context, c, s),
      ],
    );
  }

  Widget _buildSyncCard(
    BuildContext context,
    AppController c,
    AppStrings s,
  ) {
    return _SectionCard(
      title: s.syncSection,
      children: <Widget>[
        TextField(
          controller: _syncUrlCtrl,
          decoration: InputDecoration(
            labelText: s.syncServerUrlLabel,
            hintText: 'http://127.0.0.1:8787',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: const Icon(Icons.check),
              onPressed: () => c.updateSyncServerUrl(_syncUrlCtrl.text),
            ),
          ),
          onSubmitted: c.updateSyncServerUrl,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            FilledButton.tonalIcon(
              key: const Key('sync_now_button'),
              onPressed: () => c.syncNow(),
              icon: const Icon(Icons.sync, size: 18),
              label: Text(s.syncNowButton),
            ),
            FilledButton.tonalIcon(
              key: const Key('pairing_code_button'),
              onPressed: () => _showPairingDialog(context, c, s),
              icon: const Icon(Icons.phonelink_lock, size: 18),
              label: Text(s.pairingCodeButton),
            ),
            Chip(
              label: Text('${c.pairedDeviceCount} paired'),
            ),
          ],
        ),
        if (c.syncStatusMessage != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            c.syncStatusMessage!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ],
    );
  }

  Widget _buildNtfyCard(
    BuildContext context,
    AppController c,
    AppStrings s,
  ) {
    return _SectionCard(
      title: s.ntfySection,
      children: <Widget>[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.ntfyEnableLabel),
          value: c.ntfyEnabled,
          onChanged: (bool v) => c.updateNtfyConfig(enabled: v),
        ),
        TextField(
          key: const Key('ntfy_topic_field'),
          controller: _ntfyTopicCtrl,
          decoration: InputDecoration(
            labelText: s.ntfyTopicLabel,
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              key: const Key('ntfy_topic_save_button'),
              icon: const Icon(Icons.check),
              onPressed: () => c.updateNtfyConfig(topic: _ntfyTopicCtrl.text),
            ),
          ),
          onSubmitted: (String v) => c.updateNtfyConfig(topic: v),
        ),
      ],
    );
  }

  Widget _buildLoopbackCard(
    BuildContext context,
    AppController c,
    AppStrings s,
  ) {
    final cs = Theme.of(context).colorScheme;
    return _SectionCard(
      title: s.loopbackSection,
      children: <Widget>[
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            c.loopbackRunning ? Icons.check_circle : Icons.radio_button_off,
            color: c.loopbackRunning ? Colors.green : cs.outline,
          ),
          title: Text(s.loopbackEndpointLabel),
          subtitle: Text('http://127.0.0.1:${c.loopbackPort}'),
          trailing: FilledButton.tonal(
            onPressed: () => c.toggleLoopbackServer(),
            child: Text(c.loopbackRunning ? s.loopbackStop : s.loopbackStart),
          ),
        ),
        if (c.loopbackError != null)
          Text(
            c.loopbackError!,
            style: TextStyle(color: cs.error, fontSize: 12),
          ),
        const SizedBox(height: 6),
        Text(
          '${s.loopbackTokenLabel}: ${c.loopbackToken}',
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            FilledButton.tonalIcon(
              key: const Key('claude_hook_script_button'),
              onPressed: () => _showClaudeHookDialog(context, c, s),
              icon: const Icon(Icons.terminal, size: 18),
              label: Text(s.claudeHookButton),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: c.loopbackToken));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(s.copied)),
                  );
                }
              },
              icon: const Icon(Icons.copy, size: 16),
              label: Text(s.copy),
            ),
          ],
        ),
        const Divider(height: 22),
        Text(
          s.extensionGuideTitle,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        Text(
          s.extensionGuideBody,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
        ),
      ],
    );
  }

  Future<void> _showPairingDialog(
    BuildContext context,
    AppController c,
    AppStrings s,
  ) async {
    final code = await c.generatePairingCode();
    if (!context.mounted) return;
    return showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(s.pairingDialogTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SelectableText(
                code,
                key: const Key('pairing_code_display'),
                style: Theme.of(dialogContext).textTheme.displaySmall?.copyWith(
                      letterSpacing: 6,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 12),
              Text(s.pairingDialogHint),
            ],
          ),
          actions: <Widget>[
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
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

  Future<void> _showClaudeHookDialog(
    BuildContext context,
    AppController c,
    AppStrings s,
  ) {
    final script = c.generateClaudeHookScript();
    return showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(s.claudeHookTitle),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: SelectableText(
                script,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
          actions: <Widget>[
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: script));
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

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}
