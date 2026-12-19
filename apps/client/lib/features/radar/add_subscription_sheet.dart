import 'package:flutter/material.dart';

import '../../core/models/catalog_models.dart';
import '../../state/app_controller.dart';

Future<void> showAddSubscriptionSheet(
  BuildContext context,
  AppController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (BuildContext sheetContext) {
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: AddSubscriptionSheet(controller: controller),
      );
    },
  );
}

class AddSubscriptionSheet extends StatefulWidget {
  const AddSubscriptionSheet({super.key, required this.controller});

  final AppController controller;

  @override
  State<AddSubscriptionSheet> createState() => _AddSubscriptionSheetState();
}

class _AddSubscriptionSheetState extends State<AddSubscriptionSheet> {
  late String _providerId;
  late String _tierId;
  String _currency = 'USD';
  late final TextEditingController _labelCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _billingDayCtrl;

  @override
  void initState() {
    super.initState();
    final providers = widget.controller.catalog.providers;
    final defaultProvider = providers.isNotEmpty ? providers.first : null;
    _providerId = defaultProvider?.id ?? 'claude';
    final defaultTier = _resolveDefaultTier(defaultProvider);
    _tierId = defaultTier?.id ?? 'pro';
    _currency = defaultTier?.currency ?? 'USD';
    _labelCtrl = TextEditingController();
    _priceCtrl = TextEditingController(
      text: (defaultTier?.monthlyPriceUsd ?? 20).toStringAsFixed(0),
    );
    _billingDayCtrl = TextEditingController(
      text: widget.controller.nowUtc.day.toString(),
    );
  }

  TierSpec? _resolveDefaultTier(ProviderSpec? provider) {
    if (provider == null || provider.tiers.isEmpty) return null;
    for (final t in provider.tiers) {
      if (t.id == 'pro' || t.id == 'plus') return t;
    }
    return provider.tiers.first;
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _priceCtrl.dispose();
    _billingDayCtrl.dispose();
    super.dispose();
  }

  void _onProviderChanged(String? newProviderId) {
    if (newProviderId == null) return;
    final provider = widget.controller.catalog.findProvider(newProviderId);
    final tier = _resolveDefaultTier(provider);
    setState(() {
      _providerId = newProviderId;
      _tierId = tier?.id ?? '';
      _currency = tier?.currency ?? 'USD';
      _priceCtrl.text = (tier?.monthlyPriceUsd ?? 0).toStringAsFixed(0);
    });
  }

  void _onTierChanged(String? newTierId) {
    if (newTierId == null) return;
    final tier = widget.controller.catalog.findTier(_providerId, newTierId);
    setState(() {
      _tierId = newTierId;
      if (tier != null) {
        _currency = tier.currency;
        _priceCtrl.text = (tier.monthlyPriceUsd ?? 0).toStringAsFixed(0);
      }
    });
  }

  Future<void> _submit() async {
    final parsedPrice = double.tryParse(_priceCtrl.text.trim());
    final parsedDay = int.tryParse(_billingDayCtrl.text.trim())?.clamp(1, 31);
    await widget.controller.addSubscription(
      providerId: _providerId,
      tierId: _tierId,
      customLabel: _labelCtrl.text.trim(),
      monthlyPrice: parsedPrice,
      currency: _currency,
      billingDay: parsedDay,
    );
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.controller.strings;
    final providers = widget.controller.catalog.providers;
    final selectedProvider =
        widget.controller.catalog.findProvider(_providerId);
    final tiers = selectedProvider?.tiers ?? const <TierSpec>[];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  s.addSubscription,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: providers.any((p) => p.id == _providerId)
                ? _providerId
                : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: s.selectProvider,
              border: const OutlineInputBorder(),
            ),
            items: providers
                .map(
                  (p) => DropdownMenuItem<String>(
                    value: p.id,
                    child: Text(p.name, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: _onProviderChanged,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: tiers.any((t) => t.id == _tierId) ? _tierId : null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: s.selectTier,
              border: const OutlineInputBorder(),
            ),
            items: tiers
                .map(
                  (t) => DropdownMenuItem<String>(
                    value: t.id,
                    child: Text(
                      '${t.name} (${t.currency} ${(t.monthlyPriceUsd ?? 0).toStringAsFixed(0)}/mo)',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: _onTierChanged,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _labelCtrl,
            decoration: InputDecoration(
              labelText: s.customLabelField,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _priceCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: s.monthlyPriceField,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  value: _currency,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: s.currencyField,
                    border: const OutlineInputBorder(),
                  ),
                  items: const <String>['USD', 'CNY', 'EUR', 'JPY']
                      .map(
                        (c) => DropdownMenuItem<String>(
                          value: c,
                          child: Text(c, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (String? v) {
                    if (v != null) setState(() => _currency = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _billingDayCtrl,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: s.billingDayField,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            key: const Key('confirm_add_subscription_button'),
            onPressed: _submit,
            icon: const Icon(Icons.radar),
            label: Text(s.confirmAdd),
          ),
        ],
      ),
    );
  }
}
