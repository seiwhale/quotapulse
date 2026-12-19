import '../models/catalog_models.dart';
import '../models/subscription_models.dart';

class ResetCalculator {
  const ResetCalculator._();

  /// Returns the number of calendar days in [month] (1..12) of [year].
  static int daysInMonth(int year, int month) {
    return DateTime.utc(year, month + 1, 0).day;
  }

  /// Parses fixed UTC offset strings such as 'UTC', 'Z', 'GMT', '+08:00',
  /// '-05:00', 'UTC+8', 'UTC-05:30'. Defaults to 0 (UTC) for unrecognized names.
  static int parseUtcOffsetMinutes(String? timezone) {
    if (timezone == null || timezone.trim().isEmpty) return 0;
    final tz = timezone.trim().toUpperCase();
    if (tz == 'UTC' || tz == 'GMT' || tz == 'Z') return 0;
    final match = RegExp(
      r'^(?:UTC|GMT)?([+-])(\d{1,2})(?::?(\d{2}))?$',
    ).firstMatch(tz);
    if (match == null) return 0;
    final sign = match.group(1) == '-' ? -1 : 1;
    final hours = int.parse(match.group(2)!);
    final minutes = match.group(3) != null ? int.parse(match.group(3)!) : 0;
    return sign * (hours * 60 + minutes);
  }

  /// Computes the next UTC reset timestamp strictly after [nowUtc].
  static DateTime nextResetAt(
    WindowRule rule,
    DateTime nowUtc, {
    DateTime? startedAtUtc,
    int? billingDay,
    WeeklyAnchor? weeklyAnchor,
  }) {
    final now = nowUtc.toUtc();
    switch (rule.windowType) {
      case WindowType.rollingFromFirstUse:
        return _nextRolling(rule, now, startedAtUtc?.toUtc());
      case WindowType.fixedWeeklyAnchor:
        return _nextFixedWeekly(rule, now, weeklyAnchor);
      case WindowType.dailyUtc:
        return _nextDailyUtc(rule, now);
      case WindowType.monthlyCalendarFirst:
        return _nextMonthlyCalendarFirst(rule, now);
      case WindowType.monthlyBillingDay:
        return _nextMonthlyBillingDay(rule, now, billingDay);
    }
  }

  static DateTime _nextRolling(
    WindowRule rule,
    DateTime now,
    DateTime? startedAt,
  ) {
    final hours = (rule.durationHours != null && rule.durationHours! > 0)
        ? rule.durationHours!
        : 5.0;
    final duration = Duration(
      microseconds: (hours * Duration.microsecondsPerHour).round(),
    );
    if (startedAt == null) {
      return now.add(duration);
    }
    final firstEnd = startedAt.add(duration);
    if (firstEnd.isAfter(now)) {
      return firstEnd;
    }
    final elapsedUs = now.difference(startedAt).inMicroseconds;
    final cycles = (elapsedUs ~/ duration.inMicroseconds) + 1;
    return startedAt.add(
      Duration(microseconds: cycles * duration.inMicroseconds),
    );
  }

  static DateTime _nextFixedWeekly(
    WindowRule rule,
    DateTime now,
    WeeklyAnchor? weeklyAnchor,
  ) {
    final targetDow = (weeklyAnchor?.dayOfWeek ?? rule.resetDayOfWeek ?? 1) % 7;
    final targetHour = (weeklyAnchor?.hour ?? rule.resetUtcHour ?? 0).clamp(0, 23);
    final targetMinute = (weeklyAnchor?.minute ?? 0).clamp(0, 59);
    final offsetMin = parseUtcOffsetMinutes(weeklyAnchor?.timezone);
    final offset = Duration(minutes: offsetMin);

    final localNow = now.add(offset);
    // Map Dart DateTime.weekday (1=Mon..7=Sun) to JS Date.getUTCDay() (0=Sun..6=Sat).
    final currentDow = localNow.weekday % 7;
    final daysAhead = (targetDow - currentDow + 7) % 7;

    var candidate = DateTime.utc(
      localNow.year,
      localNow.month,
      localNow.day + daysAhead,
      targetHour,
      targetMinute,
    );
    if (!candidate.isAfter(localNow)) {
      candidate = DateTime.utc(
        candidate.year,
        candidate.month,
        candidate.day + 7,
        targetHour,
        targetMinute,
      );
    }
    return candidate.subtract(offset);
  }

  static DateTime _nextDailyUtc(WindowRule rule, DateTime now) {
    final resetHour = (rule.resetUtcHour ?? 0).clamp(0, 23);
    final today = DateTime.utc(now.year, now.month, now.day, resetHour);
    if (today.isAfter(now)) {
      return today;
    }
    return DateTime.utc(now.year, now.month, now.day + 1, resetHour);
  }

  static DateTime _nextMonthlyCalendarFirst(WindowRule rule, DateTime now) {
    final resetHour = (rule.resetUtcHour ?? 0).clamp(0, 23);
    final thisMonth = DateTime.utc(now.year, now.month, 1, resetHour);
    if (thisMonth.isAfter(now)) {
      return thisMonth;
    }
    final nextYear = now.month == 12 ? now.year + 1 : now.year;
    final nextMonth = now.month == 12 ? 1 : now.month + 1;
    return DateTime.utc(nextYear, nextMonth, 1, resetHour);
  }

  static DateTime _nextMonthlyBillingDay(
    WindowRule rule,
    DateTime now,
    int? billingDay,
  ) {
    final targetDay = (billingDay ?? 1).clamp(1, 31);
    final resetHour = (rule.resetUtcHour ?? 0).clamp(0, 23);

    final thisMonthDim = daysInMonth(now.year, now.month);
    final thisMonthClamped = targetDay > thisMonthDim ? thisMonthDim : targetDay;
    final thisMonthReset = DateTime.utc(
      now.year,
      now.month,
      thisMonthClamped,
      resetHour,
    );
    if (thisMonthReset.isAfter(now)) {
      return thisMonthReset;
    }

    final nextYear = now.month == 12 ? now.year + 1 : now.year;
    final nextMonth = now.month == 12 ? 1 : now.month + 1;
    final nextMonthDim = daysInMonth(nextYear, nextMonth);
    final nextMonthClamped = targetDay > nextMonthDim ? nextMonthDim : targetDay;
    return DateTime.utc(nextYear, nextMonth, nextMonthClamped, resetHour);
  }
}
