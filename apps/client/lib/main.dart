import 'dart:async';

import 'package:flutter/material.dart';

import 'data/local_store.dart';
import 'features/billing/billing_screen.dart';
import 'features/radar/radar_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/team/team_screen.dart';
import 'features/timeline/timeline_screen.dart';
import 'state/app_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const QuotaPulseApp(usePersistentStorage: true));
}

class QuotaPulseApp extends StatefulWidget {
  const QuotaPulseApp({
    super.key,
    this.controller,
    this.usePersistentStorage = false,
  });

  final AppController? controller;
  final bool usePersistentStorage;

  @override
  State<QuotaPulseApp> createState() => _QuotaPulseAppState();
}

class _QuotaPulseAppState extends State<QuotaPulseApp> {
  late final AppController _controller;
  late final bool _ownsController;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ??
        (widget.usePersistentStorage
            ? AppController.forDataDir(resolveDefaultDataDir())
            : AppController());
    unawaited(_controller.initialize());
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  ThemeData _buildTheme(Brightness brightness) {
    final seed = brightness == Brightness.dark
        ? const Color(0xFF4F8CFF)
        : const Color(0xFF2563EB);
    final cs = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      cardTheme: CardTheme(
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: cs.outlineVariant),
        ),
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
        backgroundColor: cs.surface,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (BuildContext context, _) {
        final s = _controller.strings;
        return MaterialApp(
          title: s.appTitle,
          debugShowCheckedModeBanner: false,
          themeMode: _controller.themeMode,
          theme: _buildTheme(Brightness.light),
          darkTheme: _buildTheme(Brightness.dark),
          home: _ResponsiveShell(
            controller: _controller,
            selectedIndex: _selectedIndex,
            onSelectIndex: (int idx) => setState(() => _selectedIndex = idx),
          ),
        );
      },
    );
  }
}

class _ResponsiveShell extends StatelessWidget {
  const _ResponsiveShell({
    required this.controller,
    required this.selectedIndex,
    required this.onSelectIndex,
  });

  final AppController controller;
  final int selectedIndex;
  final ValueChanged<int> onSelectIndex;

  Widget _buildBody() {
    switch (selectedIndex) {
      case 0:
        return RadarScreen(controller: controller);
      case 1:
        return TimelineScreen(controller: controller);
      case 2:
        return BillingScreen(controller: controller);
      case 3:
        return TeamScreen(controller: controller);
      case 4:
        return SettingsScreen(controller: controller);
      default:
        return RadarScreen(controller: controller);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = controller.strings;
    final width = MediaQuery.of(context).size.width;
    final isDesktop = width >= 840;
    final cs = Theme.of(context).colorScheme;

    final appBar = AppBar(
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.radar, color: cs.primary, size: 22),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              s.appTitle,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        IconButton(
          key: const Key('tray_preview_toggle'),
          tooltip: controller.trayPreviewMode ? s.fullView : s.trayPreview,
          onPressed: controller.toggleTrayPreview,
          icon: Icon(
            controller.trayPreviewMode ? Icons.open_in_full : Icons.dock,
          ),
        ),
        TextButton(
          key: const Key('locale_toggle_button'),
          onPressed: controller.toggleLocale,
          child: Text(s.localeToggleLabel),
        ),
        IconButton(
          key: const Key('theme_toggle_button'),
          tooltip: s.darkThemeLabel,
          onPressed: controller.toggleThemeMode,
          icon: Icon(
            controller.themeMode == ThemeMode.dark
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
          ),
        ),
        const SizedBox(width: 4),
      ],
    );

    if (isDesktop) {
      return Scaffold(
        appBar: appBar,
        body: Row(
          children: <Widget>[
            NavigationRail(
              selectedIndex: selectedIndex,
              onDestinationSelected: onSelectIndex,
              labelType: NavigationRailLabelType.all,
              destinations: <NavigationRailDestination>[
                NavigationRailDestination(
                  icon: const Icon(Icons.radar_outlined),
                  selectedIcon: const Icon(Icons.radar),
                  label: Text(s.navRadar),
                ),
                NavigationRailDestination(
                  icon: const Icon(Icons.timeline_outlined),
                  selectedIcon: const Icon(Icons.timeline),
                  label: Text(s.navTimeline),
                ),
                NavigationRailDestination(
                  icon: const Icon(Icons.payments_outlined),
                  selectedIcon: const Icon(Icons.payments),
                  label: Text(s.navBilling),
                ),
                NavigationRailDestination(
                  icon: const Icon(Icons.groups_outlined),
                  selectedIcon: const Icon(Icons.groups),
                  label: Text(s.navTeam),
                ),
                NavigationRailDestination(
                  icon: const Icon(Icons.settings_outlined),
                  selectedIcon: const Icon(Icons.settings),
                  label: Text(s.navSettings),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: _buildBody()),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: appBar,
      body: _buildBody(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: onSelectIndex,
        destinations: <NavigationDestination>[
          NavigationDestination(
            icon: const Icon(Icons.radar_outlined),
            selectedIcon: const Icon(Icons.radar),
            label: s.navRadar,
          ),
          NavigationDestination(
            icon: const Icon(Icons.timeline_outlined),
            selectedIcon: const Icon(Icons.timeline),
            label: s.navTimeline,
          ),
          NavigationDestination(
            icon: const Icon(Icons.payments_outlined),
            selectedIcon: const Icon(Icons.payments),
            label: s.navBilling,
          ),
          NavigationDestination(
            icon: const Icon(Icons.groups_outlined),
            selectedIcon: const Icon(Icons.groups),
            label: s.navTeam,
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_outlined),
            selectedIcon: const Icon(Icons.settings),
            label: s.navSettings,
          ),
        ],
      ),
    );
  }
}
