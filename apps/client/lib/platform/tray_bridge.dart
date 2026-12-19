/// Compact menu-bar / system-tray summary payload for macOS & Windows desktop.
class TraySummary {
  const TraySummary({
    required this.title,
    required this.tooltip,
    required this.activeCount,
    this.nextResetLabel,
    this.urgentLabel,
  });

  final String title;
  final String tooltip;
  final int activeCount;
  final String? nextResetLabel;
  final String? urgentLabel;
}

/// Platform abstraction for macOS NSStatusBar / Windows Shell_NotifyIcon tray.
abstract class TrayBridge {
  Future<void> updateSummary(TraySummary summary);

  TraySummary? get latestSummary;
}

class InMemoryTrayBridge implements TrayBridge {
  TraySummary? _latest;

  @override
  TraySummary? get latestSummary => _latest;

  @override
  Future<void> updateSummary(TraySummary summary) async {
    _latest = summary;
  }
}
