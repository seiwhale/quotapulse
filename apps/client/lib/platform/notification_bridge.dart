import '../core/engine/alert_scheduler.dart';

/// Platform abstraction for scheduling local OS notifications
/// (macOS UNUserNotificationCenter, Windows Toast, iOS/Android notifications).
abstract class NotificationBridge {
  Future<void> scheduleAlerts(List<ScheduledAlert> alerts);

  Future<void> cancelAll();

  List<ScheduledAlert> get scheduledAlerts;
}

class InMemoryNotificationBridge implements NotificationBridge {
  List<ScheduledAlert> _scheduled = const <ScheduledAlert>[];

  @override
  List<ScheduledAlert> get scheduledAlerts => _scheduled;

  @override
  Future<void> scheduleAlerts(List<ScheduledAlert> alerts) async {
    _scheduled = List<ScheduledAlert>.unmodifiable(alerts);
  }

  @override
  Future<void> cancelAll() async {
    _scheduled = const <ScheduledAlert>[];
  }
}
