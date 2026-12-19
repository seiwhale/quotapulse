import 'catalog_models.dart';

export 'catalog_models.dart' show Provenance, WindowType;

enum SourceMode {
  manualClock('manual_clock'),
  autoDesktop('auto_desktop'),
  officialApi('official_api'),
  browserExt('browser_ext');

  const SourceMode(this.wireValue);

  final String wireValue;

  static SourceMode fromWire(String value) {
    return SourceMode.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => throw FormatException('Unknown SourceMode: $value'),
    );
  }
}

class WeeklyAnchor {
  const WeeklyAnchor({
    required this.dayOfWeek,
    required this.hour,
    this.minute = 0,
    this.timezone = 'UTC',
  });

  factory WeeklyAnchor.fromJson(Map<String, dynamic> json) {
    return WeeklyAnchor(
      dayOfWeek: (json['dayOfWeek'] as num).toInt(),
      hour: (json['hour'] as num).toInt(),
      minute: (json['minute'] as num?)?.toInt() ?? 0,
      timezone: (json['timezone'] as String?) ?? 'UTC',
    );
  }

  /// 0 = Sunday, 1 = Monday, ..., 6 = Saturday (JS Date.getUTCDay()).
  final int dayOfWeek;
  final int hour;
  final int minute;
  final String timezone;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'dayOfWeek': dayOfWeek,
        'hour': hour,
        'minute': minute,
        'timezone': timezone,
      };
}

class QuietHours {
  const QuietHours({
    required this.startHour,
    required this.endHour,
    this.timezone,
  });

  factory QuietHours.fromJson(Map<String, dynamic> json) {
    return QuietHours(
      startHour: (json['startHour'] as num).toInt(),
      endHour: (json['endHour'] as num).toInt(),
      timezone: json['timezone'] as String?,
    );
  }

  final int startHour;
  final int endHour;
  final String? timezone;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'startHour': startHour,
        'endHour': endHour,
        if (timezone != null) 'timezone': timezone,
      };
}

class AlertConfig {
  const AlertConfig({
    this.resetSoonMinutes = 15,
    this.antiWasteMinutes = 180,
    this.antiWasteMinRemainingPercent = 30.0,
    this.thresholdWarningPercent = 80.0,
    this.thresholdCriticalPercent = 95.0,
    this.muted = false,
    this.enableResetRecovery = true,
    this.enableAntiWaste = true,
    this.quietHours,
  });

  factory AlertConfig.fromJson(Map<String, dynamic> json) {
    final rawQuiet = json['quietHours'] as Map<String, dynamic>?;
    return AlertConfig(
      resetSoonMinutes: (json['resetSoonMinutes'] as num?)?.toInt() ?? 15,
      antiWasteMinutes: (json['antiWasteMinutes'] as num?)?.toInt() ?? 180,
      antiWasteMinRemainingPercent:
          (json['antiWasteMinRemainingPercent'] as num?)?.toDouble() ?? 30.0,
      thresholdWarningPercent:
          (json['thresholdWarningPercent'] as num?)?.toDouble() ?? 80.0,
      thresholdCriticalPercent:
          (json['thresholdCriticalPercent'] as num?)?.toDouble() ?? 95.0,
      muted: (json['muted'] as bool?) ?? false,
      enableResetRecovery: (json['enableResetRecovery'] as bool?) ?? true,
      enableAntiWaste: (json['enableAntiWaste'] as bool?) ?? true,
      quietHours: rawQuiet == null ? null : QuietHours.fromJson(rawQuiet),
    );
  }

  final int resetSoonMinutes;
  final int antiWasteMinutes;
  final double antiWasteMinRemainingPercent;
  final double thresholdWarningPercent;
  final double thresholdCriticalPercent;
  final bool muted;
  final bool enableResetRecovery;
  final bool enableAntiWaste;
  final QuietHours? quietHours;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'resetSoonMinutes': resetSoonMinutes,
        'antiWasteMinutes': antiWasteMinutes,
        'antiWasteMinRemainingPercent': antiWasteMinRemainingPercent,
        'thresholdWarningPercent': thresholdWarningPercent,
        'thresholdCriticalPercent': thresholdCriticalPercent,
        'muted': muted,
        'enableResetRecovery': enableResetRecovery,
        'enableAntiWaste': enableAntiWaste,
        'quietHours': quietHours?.toJson(),
      };
}

class Subscription {
  const Subscription({
    required this.id,
    required this.providerId,
    required this.tierId,
    this.customLabel,
    this.monthlyPrice,
    this.currency = 'USD',
    this.billingDay,
    this.weeklyResetAnchor,
    this.sourceMode = SourceMode.manualClock,
    this.shareToTeamId,
    this.alertConfig,
    this.deleted = false,
    required this.updatedAt,
  });

  factory Subscription.fromJson(Map<String, dynamic> json) {
    final rawAnchor = json['weeklyResetAnchor'] as Map<String, dynamic>?;
    final rawAlert = json['alertConfig'] as Map<String, dynamic>?;
    final rawSourceMode = json['sourceMode'] as String?;
    return Subscription(
      id: json['id'] as String,
      providerId: json['providerId'] as String,
      tierId: json['tierId'] as String,
      customLabel: json['customLabel'] as String?,
      monthlyPrice: (json['monthlyPrice'] as num?)?.toDouble(),
      currency: (json['currency'] as String?) ?? 'USD',
      billingDay: (json['billingDay'] as num?)?.toInt(),
      weeklyResetAnchor:
          rawAnchor == null ? null : WeeklyAnchor.fromJson(rawAnchor),
      sourceMode: rawSourceMode == null
          ? SourceMode.manualClock
          : SourceMode.fromWire(rawSourceMode),
      shareToTeamId: json['shareToTeamId'] as String?,
      alertConfig: rawAlert == null ? null : AlertConfig.fromJson(rawAlert),
      deleted: (json['deleted'] as bool?) ?? false,
      updatedAt: DateTime.parse(json['updatedAt'] as String).toUtc(),
    );
  }

  final String id;
  final String providerId;
  final String tierId;
  final String? customLabel;
  final double? monthlyPrice;
  final String currency;
  final int? billingDay;
  final WeeklyAnchor? weeklyResetAnchor;
  final SourceMode sourceMode;
  final String? shareToTeamId;
  final AlertConfig? alertConfig;
  final bool deleted;
  final DateTime updatedAt;

  String get displayName =>
      (customLabel != null && customLabel!.trim().isNotEmpty)
          ? customLabel!.trim()
          : '$providerId ($tierId)';

  Subscription copyWith({
    String? tierId,
    String? customLabel,
    double? monthlyPrice,
    String? currency,
    int? billingDay,
    WeeklyAnchor? weeklyResetAnchor,
    SourceMode? sourceMode,
    String? shareToTeamId,
    AlertConfig? alertConfig,
    bool? deleted,
    DateTime? updatedAt,
  }) {
    return Subscription(
      id: id,
      providerId: providerId,
      tierId: tierId ?? this.tierId,
      customLabel: customLabel ?? this.customLabel,
      monthlyPrice: monthlyPrice ?? this.monthlyPrice,
      currency: currency ?? this.currency,
      billingDay: billingDay ?? this.billingDay,
      weeklyResetAnchor: weeklyResetAnchor ?? this.weeklyResetAnchor,
      sourceMode: sourceMode ?? this.sourceMode,
      shareToTeamId: shareToTeamId ?? this.shareToTeamId,
      alertConfig: alertConfig ?? this.alertConfig,
      deleted: deleted ?? this.deleted,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'providerId': providerId,
        'tierId': tierId,
        'customLabel': customLabel,
        'monthlyPrice': monthlyPrice,
        'currency': currency,
        'billingDay': billingDay,
        'weeklyResetAnchor': weeklyResetAnchor?.toJson(),
        'sourceMode': sourceMode.wireValue,
        'shareToTeamId': shareToTeamId,
        'alertConfig': alertConfig?.toJson(),
        'deleted': deleted,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };
}

class QuotaWindowState {
  const QuotaWindowState({
    required this.subscriptionId,
    required this.windowKey,
    this.windowType = WindowType.rollingFromFirstUse,
    this.usedPercent,
    this.usedCredits,
    this.totalCredits,
    this.resetsAt,
    this.startedAt,
    required this.provenance,
    required this.capturedAt,
    this.isStale = false,
    this.rolloverMonths = 0,
  });

  factory QuotaWindowState.fromJson(Map<String, dynamic> json) {
    final rawType = json['windowType'] as String?;
    final rawResetsAt = json['resetsAt'] as String?;
    final rawStartedAt = json['startedAt'] as String?;
    return QuotaWindowState(
      subscriptionId: json['subscriptionId'] as String,
      windowKey: json['windowKey'] as String,
      windowType: rawType == null
          ? WindowType.rollingFromFirstUse
          : WindowType.fromWire(rawType),
      usedPercent: (json['usedPercent'] as num?)?.toDouble(),
      usedCredits: (json['usedCredits'] as num?)?.toDouble(),
      totalCredits: (json['totalCredits'] as num?)?.toDouble(),
      resetsAt: rawResetsAt == null ? null : DateTime.parse(rawResetsAt).toUtc(),
      startedAt:
          rawStartedAt == null ? null : DateTime.parse(rawStartedAt).toUtc(),
      provenance: Provenance.fromWire(json['provenance'] as String),
      capturedAt: DateTime.parse(json['capturedAt'] as String).toUtc(),
      isStale: (json['isStale'] as bool?) ?? false,
      rolloverMonths: (json['rolloverMonths'] as num?)?.toInt() ?? 0,
    );
  }

  final String subscriptionId;
  final String windowKey;
  final WindowType windowType;
  final double? usedPercent;
  final double? usedCredits;
  final double? totalCredits;
  final DateTime? resetsAt;
  final DateTime? startedAt;
  final Provenance provenance;
  final DateTime capturedAt;
  final bool isStale;
  final int rolloverMonths;

  double? get effectiveUsedPercent {
    if (usedPercent != null) return usedPercent!.clamp(0.0, 100.0);
    if (usedCredits != null && totalCredits != null && totalCredits! > 0) {
      return (usedCredits! / totalCredits! * 100.0).clamp(0.0, 100.0);
    }
    return null;
  }

  QuotaWindowState copyWith({
    double? usedPercent,
    double? usedCredits,
    double? totalCredits,
    DateTime? resetsAt,
    DateTime? startedAt,
    Provenance? provenance,
    DateTime? capturedAt,
    bool? isStale,
    int? rolloverMonths,
  }) {
    return QuotaWindowState(
      subscriptionId: subscriptionId,
      windowKey: windowKey,
      windowType: windowType,
      usedPercent: usedPercent ?? this.usedPercent,
      usedCredits: usedCredits ?? this.usedCredits,
      totalCredits: totalCredits ?? this.totalCredits,
      resetsAt: resetsAt ?? this.resetsAt,
      startedAt: startedAt ?? this.startedAt,
      provenance: provenance ?? this.provenance,
      capturedAt: capturedAt ?? this.capturedAt,
      isStale: isStale ?? this.isStale,
      rolloverMonths: rolloverMonths ?? this.rolloverMonths,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'subscriptionId': subscriptionId,
        'windowKey': windowKey,
        'windowType': windowType.wireValue,
        'usedPercent': usedPercent,
        'usedCredits': usedCredits,
        'totalCredits': totalCredits,
        'resetsAt': resetsAt?.toUtc().toIso8601String(),
        'startedAt': startedAt?.toUtc().toIso8601String(),
        'provenance': provenance.wireValue,
        'capturedAt': capturedAt.toUtc().toIso8601String(),
        'isStale': isStale,
        'rolloverMonths': rolloverMonths,
      };
}

class UsageSnapshotPoint {
  const UsageSnapshotPoint({
    this.id,
    required this.subscriptionId,
    required this.windowKey,
    this.usedPercent,
    this.usedCredits,
    this.provenance = Provenance.manualClock,
    required this.capturedAt,
  });

  factory UsageSnapshotPoint.fromJson(Map<String, dynamic> json) {
    final rawProv = json['provenance'] as String?;
    return UsageSnapshotPoint(
      id: json['id'] as String?,
      subscriptionId: json['subscriptionId'] as String,
      windowKey: json['windowKey'] as String,
      usedPercent: (json['usedPercent'] as num?)?.toDouble(),
      usedCredits: (json['usedCredits'] as num?)?.toDouble(),
      provenance: rawProv == null
          ? Provenance.manualClock
          : Provenance.fromWire(rawProv),
      capturedAt: DateTime.parse(json['capturedAt'] as String).toUtc(),
    );
  }

  final String? id;
  final String subscriptionId;
  final String windowKey;
  final double? usedPercent;
  final double? usedCredits;
  final Provenance provenance;
  final DateTime capturedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (id != null) 'id': id,
        'subscriptionId': subscriptionId,
        'windowKey': windowKey,
        'usedPercent': usedPercent,
        'usedCredits': usedCredits,
        'provenance': provenance.wireValue,
        'capturedAt': capturedAt.toUtc().toIso8601String(),
      };
}
