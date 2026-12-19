import 'dart:convert';

import '../core/models/subscription_models.dart';
import '../data/sync_client.dart';
import 'collector_types.dart';

class GitHubCopilotBillingAdapter {
  const GitHubCopilotBillingAdapter();

  static DateTime _nextMonthFirstUtc(DateTime refUtc) {
    final u = refUtc.toUtc();
    return u.month == 12
        ? DateTime.utc(u.year + 1, 1, 1)
        : DateTime.utc(u.year, u.month + 1, 1);
  }

  static CollectorResult parseUsageJson(
    Map<String, dynamic> payload, {
    required String subscriptionId,
    required double includedCredits,
    DateTime? resetsAtUtc,
    DateTime? capturedAtUtc,
  }) {
    try {
      final capturedAt = (capturedAtUtc ?? DateTime.now().toUtc()).toUtc();
      double? usedCredits;

      final usageItems = payload['usageItems'];
      if (usageItems is List<dynamic>) {
        var sum = 0.0;
        for (final item in usageItems) {
          if (item is! Map<String, dynamic>) continue;
          final qty =
              item['grossQuantity'] ?? item['netQuantity'] ?? item['quantity'];
          if (qty is num && qty.isFinite) {
            sum += qty.toDouble();
          }
        }
        usedCredits = sum;
      } else {
        final direct = payload['total_quantity'] ??
            payload['usedCredits'] ??
            payload['used_credits'];
        if (direct is num && direct.isFinite) {
          usedCredits = direct.toDouble();
        }
      }

      if (usedCredits == null) {
        return CollectorResult.error(
          'GitHub Copilot billing payload missing usageItems or total_quantity',
          errorCode: 'malformed_payload',
        );
      }

      final payloadCap =
          payload['included_quantity'] ?? payload['totalCredits'];
      final totalCredits = includedCredits > 0
          ? includedCredits
          : (payloadCap is num && payloadCap > 0 ? payloadCap.toDouble() : 0.0);

      final usedPercent = totalCredits > 0
          ? (usedCredits / totalCredits * 100.0).clamp(0.0, 100.0)
          : null;

      DateTime? resetsAt = resetsAtUtc?.toUtc();
      final rawReset = payload['resets_at'] ?? payload['resetsAt'];
      if (resetsAt == null && rawReset is String) {
        resetsAt = DateTime.tryParse(rawReset)?.toUtc();
      }
      resetsAt ??= _nextMonthFirstUtc(capturedAt);

      return CollectorResult.ok(<QuotaWindowState>[
        QuotaWindowState(
          subscriptionId: subscriptionId,
          windowKey: 'monthly',
          windowType: WindowType.monthlyBillingDay,
          usedPercent: usedPercent,
          usedCredits: usedCredits,
          totalCredits: totalCredits > 0 ? totalCredits : null,
          resetsAt: resetsAt,
          provenance: Provenance.officialApi,
          capturedAt: capturedAt,
        ),
      ]);
    } catch (e) {
      return CollectorResult.error(
        'Failed to parse GitHub Copilot billing payload: $e',
        errorCode: 'malformed_payload',
      );
    }
  }

  /// Fetches directly from GitHub REST API. The [githubPat] stays strictly on-device
  /// in the outbound Authorization header and is never placed into the returned state.
  Future<CollectorResult> fetch({
    required HttpTransport transport,
    required Uri endpoint,
    required String githubPat,
    required String subscriptionId,
    required double includedCredits,
    DateTime? resetsAtUtc,
    DateTime? nowUtc,
  }) async {
    try {
      final res = await transport.send(
        method: 'GET',
        uri: endpoint,
        headers: <String, String>{
          'accept': 'application/vnd.github+json',
          'authorization': 'Bearer $githubPat',
          'x-github-api-version': '2022-11-28',
        },
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return CollectorResult.error(
          'GitHub billing API returned HTTP ${res.statusCode}',
          errorCode: 'http_${res.statusCode}',
        );
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        return CollectorResult.error(
          'GitHub billing API returned non-object JSON',
          errorCode: 'invalid_json',
        );
      }
      return parseUsageJson(
        decoded,
        subscriptionId: subscriptionId,
        includedCredits: includedCredits,
        resetsAtUtc: resetsAtUtc,
        capturedAtUtc: nowUtc,
      );
    } catch (e) {
      return CollectorResult.error(
        'GitHub billing API request failed: $e',
        errorCode: 'network_error',
      );
    }
  }
}

enum AdminProvider {
  openAiOrg('openai_org'),
  anthropicAdmin('anthropic_admin'),
  grokBuildTeams('grok_build');

  const AdminProvider(this.providerId);

  final String providerId;
}

class SpendCapAdminAdapter {
  const SpendCapAdminAdapter();

  static double? _extractUsdSpend(
    AdminProvider provider,
    Map<String, dynamic> payload,
  ) {
    final direct = payload['total_spend_usd'] ??
        payload['spendUsd'] ??
        payload['usedUsd'] ??
        payload['total_cost_usd'];
    if (direct is num && direct.isFinite) {
      return direct.toDouble();
    }

    final data = payload['data'];
    if (data is List<dynamic>) {
      var sum = 0.0;
      var found = false;
      for (final bucket in data) {
        if (bucket is! Map<String, dynamic>) continue;
        final results = bucket['results'];
        final items = results is List<dynamic> ? results : <dynamic>[bucket];
        for (final item in items) {
          if (item is! Map<String, dynamic>) continue;
          final usd = _parseResultUsd(item, provider);
          if (usd != null) {
            sum += usd;
            found = true;
          }
        }
      }
      if (found) return sum;
    }
    return null;
  }

  static double? _parseResultUsd(
    Map<String, dynamic> item,
    AdminProvider provider,
  ) {
    final directUsd = item['amount_usd'] ?? item['cost_usd'] ?? item['usd'];
    if (directUsd is num && directUsd.isFinite) return directUsd.toDouble();

    final cents = item['amount_cents'];
    if (cents is num && cents.isFinite) return cents.toDouble() / 100.0;

    final amount = item['amount'];
    if (amount is Map<String, dynamic>) {
      final v = amount['value'];
      if (v is num && v.isFinite) return v.toDouble();
      if (v is String) return double.tryParse(v);
    } else if (amount is num && amount.isFinite) {
      final isCents = item['unit'] == 'cents';
      return isCents ? amount.toDouble() / 100.0 : amount.toDouble();
    } else if (amount is String) {
      final parsed = double.tryParse(amount);
      if (parsed == null) return null;
      final isCents =
          item['unit'] == 'cents' || provider == AdminProvider.anthropicAdmin;
      return isCents ? parsed / 100.0 : parsed;
    }
    return null;
  }

  static CollectorResult parseCostJson({
    required AdminProvider provider,
    required Map<String, dynamic> payload,
    required String subscriptionId,
    required double monthlyBudgetUsd,
    DateTime? resetsAtUtc,
    DateTime? capturedAtUtc,
  }) {
    try {
      final capturedAt = (capturedAtUtc ?? DateTime.now().toUtc()).toUtc();
      final usedUsd = _extractUsdSpend(provider, payload);
      if (usedUsd == null) {
        return CollectorResult.error(
          'Unable to extract USD spend from ${provider.providerId} cost payload',
          errorCode: 'malformed_payload',
        );
      }

      final usedPercent = monthlyBudgetUsd > 0
          ? (usedUsd / monthlyBudgetUsd * 100.0).clamp(0.0, 100.0)
          : null;
      final resetsAt = resetsAtUtc?.toUtc() ??
          GitHubCopilotBillingAdapter._nextMonthFirstUtc(capturedAt);

      return CollectorResult.ok(<QuotaWindowState>[
        QuotaWindowState(
          subscriptionId: subscriptionId,
          windowKey: 'monthly',
          windowType: WindowType.monthlyCalendarFirst,
          usedPercent: usedPercent,
          usedCredits: usedUsd,
          totalCredits: monthlyBudgetUsd > 0 ? monthlyBudgetUsd : null,
          resetsAt: resetsAt,
          provenance: Provenance.officialApi,
          capturedAt: capturedAt,
        ),
      ]);
    } catch (e) {
      return CollectorResult.error(
        'Failed to parse ${provider.providerId} spend payload: $e',
        errorCode: 'malformed_payload',
      );
    }
  }

  static TeamPoolSnapshot toTeamPoolSnapshot({
    required AdminProvider provider,
    required QuotaWindowState window,
    String? poolLabel,
  }) {
    return TeamPoolSnapshot(
      providerId: provider.providerId,
      poolLabel: poolLabel,
      usedUsd: window.usedCredits,
      budgetUsd: window.totalCredits,
      usedPercent: window.effectiveUsedPercent,
      resetsAt: window.resetsAt,
      provenance: Provenance.officialApi,
      capturedAt: window.capturedAt,
    );
  }

  /// Fetches directly from the provider Admin/Cost API. The [adminApiKey] is used
  /// strictly for the outbound provider request and never leaves the device to QuotaPulse Server.
  Future<CollectorResult> fetch({
    required AdminProvider provider,
    required HttpTransport transport,
    required Uri endpoint,
    required String adminApiKey,
    required String subscriptionId,
    required double monthlyBudgetUsd,
    DateTime? resetsAtUtc,
    DateTime? nowUtc,
  }) async {
    try {
      final headers = <String, String>{'accept': 'application/json'};
      if (provider == AdminProvider.anthropicAdmin) {
        headers['x-api-key'] = adminApiKey;
        headers['anthropic-version'] = '2023-06-01';
      } else {
        headers['authorization'] = 'Bearer $adminApiKey';
      }

      final res = await transport.send(
        method: 'GET',
        uri: endpoint,
        headers: headers,
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return CollectorResult.error(
          '${provider.providerId} cost API returned HTTP ${res.statusCode}',
          errorCode: 'http_${res.statusCode}',
        );
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        return CollectorResult.error(
          '${provider.providerId} cost API returned non-object JSON',
          errorCode: 'invalid_json',
        );
      }
      return parseCostJson(
        provider: provider,
        payload: decoded,
        subscriptionId: subscriptionId,
        monthlyBudgetUsd: monthlyBudgetUsd,
        resetsAtUtc: resetsAtUtc,
        capturedAtUtc: nowUtc,
      );
    } catch (e) {
      return CollectorResult.error(
        '${provider.providerId} cost API request failed: $e',
        errorCode: 'network_error',
      );
    }
  }
}
