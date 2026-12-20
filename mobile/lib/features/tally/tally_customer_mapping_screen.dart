import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

class TallyCustomerMappingScreen extends StatefulWidget {
  const TallyCustomerMappingScreen(
      {super.key, this.connectionId, this.initiallyUnlinked = false});
  final int? connectionId;
  final bool initiallyUnlinked;

  @override
  State<TallyCustomerMappingScreen> createState() =>
      _TallyCustomerMappingScreenState();
}

class _TallyCustomerMappingScreenState
    extends State<TallyCustomerMappingScreen> {
  final _customerSearch = TextEditingController();
  final _ledgerSearch = TextEditingController();
  Map<String, dynamic> _data = {};
  Map<String, dynamic> _suggestions = {};
  bool? _mapped;
  bool _loading = true;
  int _loadGeneration = 0;
  String? _error;
  int? _selectedCustomer;
  int? _selectedLedger;

  @override
  void initState() {
    super.initState();
    if (widget.initiallyUnlinked) _mapped = false;
    _load();
  }

  @override
  void didUpdateWidget(covariant TallyCustomerMappingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.connectionId != widget.connectionId) {
      _selectedCustomer = null;
      _selectedLedger = null;
      _load();
    }
  }

  @override
  void dispose() {
    _customerSearch.dispose();
    _ledgerSearch.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final values = await Future.wait([
        repos.tally.customerMapping(
          connectionId: widget.connectionId,
          customerSearch: _customerSearch.text.trim(),
          ledgerSearch: _ledgerSearch.text.trim(),
          mapped: _mapped,
          pageSize: 200,
        ),
        repos.tally.unmatchedLedgers(connectionId: widget.connectionId),
      ]);
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _data = values[0];
        _suggestions = values[1];
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = ApiClient.mapError(e).message;
        _loading = false;
      });
    }
  }

  Future<void> _autoMatch() async {
    try {
      final result = await repos.tally.autoMatchCustomers(
        connectionId: widget.connectionId,
      );
      if (!mounted) return;
      final linked = result['linked'] ?? 0;
      final ambiguous = result['ambiguous'] ?? 0;
      final conflicts = result['conflicts'] ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Auto-match complete: $linked linked, $ambiguous ambiguous, $conflicts conflicts')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ApiClient.mapError(e).message)));
    }
  }

  Future<void> _link() async {
    if (_selectedCustomer == null || _selectedLedger == null) return;
    try {
      await repos.tally.linkLedger(_selectedLedger!, _selectedCustomer!);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Customer linked')));
      _selectedCustomer = null;
      _selectedLedger = null;
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    }
  }

  String _evidenceLabel(dynamic evidence) {
    switch (evidence) {
      case 'gstin':
        return 'GSTIN match';
      case 'name':
        return 'Name match - review';
      default:
        return evidence.toString();
    }
  }

  Future<void> _linkSuggestion(
      int ledgerId, int customerId, String customerName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Link this ledger to $customerName?'),
        content: const Text(
            'Suggestions are not linked automatically. Confirm only after checking the ledger and customer are the same party.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Link')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await repos.tally.linkLedger(ledgerId, customerId);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Customer linked')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    }
  }

  Future<void> _unlink(int ledgerId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Unlink customer?'),
        content: const Text('This removes the mapping for this connection.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Unlink')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await repos.tally.unlinkLedger(ledgerId);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ApiClient.mapError(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final customers =
        (_data['customers']?['results'] as List<dynamic>? ?? []).cast<Map>();
    final ledgers =
        (_data['ledgers']?['results'] as List<dynamic>? ?? []).cast<Map>();
    final suggestions = _suggestions['suggestions'] as List<dynamic>? ?? [];
    return Material(
      type: MaterialType.transparency,
      child: _loading
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.list)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null) TallyErrorBox(_error!),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 220,
                        child: TextField(
                          controller: _customerSearch,
                          decoration: const InputDecoration(
                              labelText: 'Search customers'),
                          onSubmitted: (_) => _load(),
                        ),
                      ),
                      SizedBox(
                        width: 220,
                        child: TextField(
                          controller: _ledgerSearch,
                          decoration: const InputDecoration(
                              labelText: 'Search ledgers'),
                          onSubmitted: (_) => _load(),
                        ),
                      ),
                      SizedBox(
                        width: 220,
                        child: DropdownButtonFormField<bool>(
                          value: _mapped,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Mapping status',
                            hintText: 'All',
                          ),
                          items: const [
                            DropdownMenuItem<bool>(child: Text('All')),
                            DropdownMenuItem(
                                value: true, child: Text('Linked')),
                            DropdownMenuItem(
                                value: false, child: Text('Unlinked')),
                          ],
                          onChanged: (value) {
                            setState(() => _mapped = value);
                            _load();
                          },
                        ),
                      ),
                      IconButton(
                          onPressed: _load,
                          tooltip: 'Refresh',
                          icon: const Icon(Icons.refresh)),
                      FilledButton.icon(
                        onPressed: _autoMatch,
                        icon: const Icon(Icons.auto_fix_high),
                        label: const Text('Run GSTIN auto-match'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Automatic linking uses exact GSTIN only. Name matches below are suggestions and need review before linking.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DropdownButtonFormField<int>(
                        value: _selectedCustomer,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: 'StockFlow customer'),
                        items: customers
                            .map((item) => DropdownMenuItem<int>(
                                  value: item['id'] as int,
                                  child: Text(item['name'].toString(),
                                      overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (value) =>
                            setState(() => _selectedCustomer = value),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int>(
                        value: _selectedLedger,
                        isExpanded: true,
                        decoration:
                            const InputDecoration(labelText: 'Tally ledger'),
                        items: ledgers
                            .map((item) => DropdownMenuItem<int>(
                                  value: item['id'] as int,
                                  child: Text(item['name'].toString(),
                                      overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (value) =>
                            setState(() => _selectedLedger = value),
                      ),
                      const SizedBox(height: 8),
                      FilledButton(
                          onPressed: _selectedCustomer != null &&
                                  _selectedLedger != null
                              ? _link
                              : null,
                          child: const Text('Link')),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text('Suggested matches (${suggestions.length})',
                      style: Theme.of(context).textTheme.titleMedium),
                  if (suggestions.isEmpty)
                    const Card(
                      child: ListTile(
                        leading: Icon(Icons.check_circle_outline),
                        title:
                            Text('No suggested matches for unmatched ledgers'),
                      ),
                    ),
                  ...suggestions.map((raw) {
                    final item = raw as Map<String, dynamic>;
                    final matches = item['suggestions'] as List<dynamic>? ?? [];
                    final ledgerId = (item['ledger_id'] as num?)?.toInt();
                    if (matches.isEmpty) return const SizedBox.shrink();
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: Text(
                                item['ledger_name'].toString(),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                            ...matches.map((rawMatch) {
                              final match = rawMatch as Map<String, dynamic>;
                              final customerId =
                                  (match['customer_id'] as num?)?.toInt();
                              final evidence =
                                  match['evidence'] as List<dynamic>? ?? [];
                              return Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 8, 16, 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(match['customer_name'].toString()),
                                    Text(evidence
                                        .map(_evidenceLabel)
                                        .join(' • ')),
                                    TextButton(
                                      onPressed:
                                          ledgerId == null || customerId == null
                                              ? null
                                              : () => _linkSuggestion(
                                                    ledgerId,
                                                    customerId,
                                                    match['customer_name']
                                                        .toString(),
                                                  ),
                                      child: const Text('Review & link'),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 12),
                  Text('Current ledger mappings',
                      style: Theme.of(context).textTheme.titleMedium),
                  ...ledgers.map((item) {
                    final ledger = item as Map<String, dynamic>;
                    final customer = ledger['customer_name'];
                    return Card(
                      child: ListTile(
                        title: Text(ledger['name'].toString()),
                        subtitle: Text(customer == null
                            ? '${ledger['mapping_status'] ?? 'UNMATCHED'} • GSTIN: ${ledger['gstin'] ?? '—'} • ${ledger['group_path'] ?? ''}'
                            : 'Linked to $customer • ${ledger['mapping_method'] ?? 'MANUAL'} • GSTIN: ${ledger['gstin'] ?? '—'}'),
                        trailing: customer == null
                            ? const Icon(Icons.link_off)
                            : IconButton(
                                tooltip: 'Unlink',
                                icon: const Icon(Icons.link_off),
                                onPressed: () => _unlink(ledger['id'] as int),
                              ),
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}
