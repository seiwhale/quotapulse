import 'dart:convert';

enum Provenance {
  officialCli('official_cli', 4),
  officialApi('official_api', 3),
  browserExt('browser_ext', 2),
  manualClock('manual_clock', 1);

  const Provenance(this.wireValue, this.priority);

  final String wireValue;
  final int priority;

  static Provenance fromWire(String value) {
    return Provenance.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => throw FormatException('Unknown Provenance: $value'),
    );
  }
}

enum ProviderCategory {
  frontier('frontier'),
  codingIde('coding_ide'),
  generalAgent('general_agent');

  const ProviderCategory(this.wireValue);

  final String wireValue;

  static ProviderCategory fromWire(String value) {
    return ProviderCategory.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => throw FormatException('Unknown ProviderCategory: $value'),
    );
  }
}

enum BillingUnit {
  account('account'),
  seat('seat'),
  contract('contract');

  const BillingUnit(this.wireValue);

  final String wireValue;

  static BillingUnit fromWire(String value) {
    return BillingUnit.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => throw FormatException('Unknown BillingUnit: $value'),
    );
  }
}

enum WindowType {
  rollingFromFirstUse('rolling_from_first_use'),
  fixedWeeklyAnchor('fixed_weekly_anchor'),
  dailyUtc('daily_utc'),
  monthlyCalendarFirst('monthly_calendar_first'),
  monthlyBillingDay('monthly_billing_day');

  const WindowType(this.wireValue);

  final String wireValue;

  static WindowType fromWire(String value) {
    return WindowType.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => throw FormatException('Unknown WindowType: $value'),
    );
  }
}

enum QuotaUnit {
  percent('percent'),
  credits('credits'),
  usd('usd'),
  messages('messages'),
  tasks('tasks'),
  acu('acu'),
  uploads('uploads');

  const QuotaUnit(this.wireValue);

  final String wireValue;

  static QuotaUnit fromWire(String value) {
    return QuotaUnit.values.firstWhere(
      (e) => e.wireValue == value,
      orElse: () => throw FormatException('Unknown QuotaUnit: $value'),
    );
  }
}

class SpeedMultiplier {
  const SpeedMultiplier({
    required this.label,
    required this.minMultiplier,
    required this.maxMultiplier,
  });

  factory SpeedMultiplier.fromJson(Map<String, dynamic> json) {
    return SpeedMultiplier(
      label: json['label'] as String,
      minMultiplier: (json['minMultiplier'] as num).toDouble(),
      maxMultiplier: (json['maxMultiplier'] as num).toDouble(),
    );
  }

  final String label;
  final double minMultiplier;
  final double maxMultiplier;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'label': label,
        'minMultiplier': minMultiplier,
        'maxMultiplier': maxMultiplier,
      };
}

class WindowRule {
  const WindowRule({
    required this.windowKey,
    required this.windowType,
    this.durationHours,
    this.resetUtcHour,
    this.resetDayOfWeek,
    this.rolloverMonths = 0,
    required this.unit,
    this.includedAmount,
    this.monthlyCap,
    this.speedMultipliers = const <SpeedMultiplier>[],
    this.notes,
  });

  factory WindowRule.fromJson(Map<String, dynamic> json) {
    final rawMultipliers = json['speedMultipliers'] as List<dynamic>?;
    return WindowRule(
      windowKey: json['windowKey'] as String,
      windowType: WindowType.fromWire(json['windowType'] as String),
      durationHours: (json['durationHours'] as num?)?.toDouble(),
      resetUtcHour: (json['resetUtcHour'] as num?)?.toInt(),
      resetDayOfWeek: (json['resetDayOfWeek'] as num?)?.toInt(),
      rolloverMonths: (json['rolloverMonths'] as num?)?.toInt() ?? 0,
      unit: QuotaUnit.fromWire(json['unit'] as String),
      includedAmount: (json['includedAmount'] as num?)?.toDouble(),
      monthlyCap: (json['monthlyCap'] as num?)?.toDouble(),
      speedMultipliers: rawMultipliers == null
          ? const <SpeedMultiplier>[]
          : rawMultipliers
              .map((e) => SpeedMultiplier.fromJson(e as Map<String, dynamic>))
              .toList(growable: false),
      notes: json['notes'] as String?,
    );
  }

  final String windowKey;
  final WindowType windowType;
  final double? durationHours;
  final int? resetUtcHour;

  /// Day of week in UTC using JS Date.getUTCDay() numbering:
  /// 0 = Sunday, 1 = Monday, ..., 6 = Saturday.
  final int? resetDayOfWeek;
  final int rolloverMonths;
  final QuotaUnit unit;
  final double? includedAmount;
  final double? monthlyCap;
  final List<SpeedMultiplier> speedMultipliers;
  final String? notes;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'windowKey': windowKey,
        'windowType': windowType.wireValue,
        if (durationHours != null) 'durationHours': durationHours,
        if (resetUtcHour != null) 'resetUtcHour': resetUtcHour,
        if (resetDayOfWeek != null) 'resetDayOfWeek': resetDayOfWeek,
        'rolloverMonths': rolloverMonths,
        'unit': unit.wireValue,
        if (includedAmount != null) 'includedAmount': includedAmount,
        if (monthlyCap != null) 'monthlyCap': monthlyCap,
        if (speedMultipliers.isNotEmpty)
          'speedMultipliers': speedMultipliers.map((e) => e.toJson()).toList(),
        if (notes != null) 'notes': notes,
      };
}

class TierSpec {
  const TierSpec({
    required this.id,
    required this.name,
    required this.monthlyPriceUsd,
    required this.currency,
    this.billingUnit,
    this.waivedWindows = const <String>[],
    this.notes,
    required this.windows,
  });

  factory TierSpec.fromJson(Map<String, dynamic> json) {
    final rawWaived = json['waivedWindows'] as List<dynamic>?;
    final rawWindows = json['windows'] as List<dynamic>;
    final rawUnit = json['billingUnit'] as String?;
    return TierSpec(
      id: json['id'] as String,
      name: json['name'] as String,
      monthlyPriceUsd: (json['monthlyPriceUsd'] as num?)?.toDouble(),
      currency: json['currency'] as String,
      billingUnit: rawUnit == null ? null : BillingUnit.fromWire(rawUnit),
      waivedWindows: rawWaived == null
          ? const <String>[]
          : rawWaived.map((e) => e as String).toList(growable: false),
      notes: json['notes'] as String?,
      windows: rawWindows
          .map((e) => WindowRule.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  final String id;
  final String name;
  final double? monthlyPriceUsd;
  final String currency;
  final BillingUnit? billingUnit;
  final List<String> waivedWindows;
  final String? notes;
  final List<WindowRule> windows;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'monthlyPriceUsd': monthlyPriceUsd,
        'currency': currency,
        if (billingUnit != null) 'billingUnit': billingUnit!.wireValue,
        if (waivedWindows.isNotEmpty) 'waivedWindows': waivedWindows,
        if (notes != null) 'notes': notes,
        'windows': windows.map((w) => w.toJson()).toList(),
      };
}

class ProviderSpec {
  const ProviderSpec({
    required this.id,
    required this.name,
    required this.category,
    required this.usageUrl,
    required this.supportedSources,
    this.sourceNotes,
    required this.tiers,
  });

  factory ProviderSpec.fromJson(Map<String, dynamic> json) {
    final rawSources = json['supportedSources'] as List<dynamic>;
    final rawTiers = json['tiers'] as List<dynamic>;
    return ProviderSpec(
      id: json['id'] as String,
      name: json['name'] as String,
      category: ProviderCategory.fromWire(json['category'] as String),
      usageUrl: json['usageUrl'] as String,
      supportedSources: rawSources
          .map((e) => Provenance.fromWire(e as String))
          .toList(growable: false),
      sourceNotes: json['sourceNotes'] as String?,
      tiers: rawTiers
          .map((e) => TierSpec.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  final String id;
  final String name;
  final ProviderCategory category;
  final String usageUrl;
  final List<Provenance> supportedSources;
  final String? sourceNotes;
  final List<TierSpec> tiers;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'category': category.wireValue,
        'usageUrl': usageUrl,
        'supportedSources': supportedSources.map((s) => s.wireValue).toList(),
        if (sourceNotes != null) 'sourceNotes': sourceNotes,
        'tiers': tiers.map((t) => t.toJson()).toList(),
      };
}

class ProviderCatalog {
  const ProviderCatalog({
    required this.schemaVersion,
    required this.updatedAt,
    required this.providers,
  });

  factory ProviderCatalog.fromJson(Map<String, dynamic> json) {
    final rawProviders = json['providers'] as List<dynamic>;
    return ProviderCatalog(
      schemaVersion: json['schemaVersion'] as String,
      updatedAt: json['updatedAt'] as String,
      providers: rawProviders
          .map((e) => ProviderSpec.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
    );
  }

  factory ProviderCatalog.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    return ProviderCatalog.fromJson(decoded);
  }

  final String schemaVersion;
  final String updatedAt;
  final List<ProviderSpec> providers;

  ProviderSpec? findProvider(String providerId) {
    for (final provider in providers) {
      if (provider.id == providerId) return provider;
    }
    return null;
  }

  TierSpec? findTier(String providerId, String tierId) {
    final provider = findProvider(providerId);
    if (provider == null) return null;
    for (final tier in provider.tiers) {
      if (tier.id == tierId) return tier;
    }
    return null;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': schemaVersion,
        'updatedAt': updatedAt,
        'providers': providers.map((p) => p.toJson()).toList(),
      };
}
