import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/utils/formatters.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

class TallyVoucherDetailScreen extends StatefulWidget {
  const TallyVoucherDetailScreen({
    super.key,
    required this.voucherId,
    this.voucher,
    this.postedVersion,
  });

  final int voucherId;
  final Map<String, dynamic>? voucher;
  final int? postedVersion;

  @override
  State<TallyVoucherDetailScreen> createState() =>
      _TallyVoucherDetailScreenState();
}

class _TallyVoucherDetailScreenState extends State<TallyVoucherDetailScreen> {
  late final int _openedRevision;
  late Future<Map<String, dynamic>> _detail = _load();
  final _changes = SyncSignals.instance.vouchers;

  @override
  void initState() {
    super.initState();
    _openedRevision = ApiClient.commercialReadRevision.value;
    _changes.addListener(_refreshIfAffected);
  }

  @override
  void dispose() {
    _changes.removeListener(_refreshIfAffected);
    super.dispose();
  }

  Future<Map<String, dynamic>> _load() => repos.tally
      .voucherDetail(widget.voucherId, postedVersion: widget.postedVersion);

  void _refreshIfAffected() {
    if (widget.postedVersion != null ||
        ApiClient.commercialRefreshPending ||
        _openedRevision != ApiClient.commercialReadRevision.value) {
      return;
    }
    final affected = _changes.value;
    if (affected.contains(0) || affected.contains(widget.voucherId)) {
      final next = _load();
      setState(() {
        _detail = next;
      });
    }
  }

  String _value(Map<String, dynamic> map, String key, [String fallback = '—']) {
    final value = map[key];
    if (value == null || value.toString().isEmpty) return fallback;
    return value.toString();
  }

  Widget _section(String title, List<Widget> children) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF3F4F6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }

  Widget _entries(List<dynamic> entries) {
    if (entries.isEmpty) {
      return const Text('No ledger entries in this voucher.',
          style: TextStyle(color: Color(0xFF6B7280)));
    }
    return Column(
      children: entries.map((raw) {
        final entry = raw as Map<String, dynamic>;
        final allocations = entry['bill_allocations'] as List<dynamic>? ?? [];
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _value(entry, 'ledger_name', 'Entry'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    _value(entry, 'amount', 'Unavailable'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              if (entry['is_deemed_positive'] == true)
                const Text('Deemed positive',
                    style: TextStyle(fontSize: 11, color: Color(0xFF6B7280))),
              if (_value(entry, 'bill_name', '').isNotEmpty)
                Text('Bill: ${_value(entry, 'bill_name', '')}',
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF6B7280))),
              if (_value(entry, 'due_date', '').isNotEmpty)
                Text('Due: ${_value(entry, 'due_date', '')}',
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF6B7280))),
              ...allocations.map((rawAllocation) {
                final allocation = rawAllocation as Map<String, dynamic>;
                return Text(
                  '${_value(allocation, 'bill_name', 'Allocation')} • ${_value(allocation, 'bill_type', '')} ${_value(allocation, 'amount', 'unavailable')}',
                  style:
                      const TextStyle(fontSize: 11, color: Color(0xFF6B7280)),
                );
              }),
            ],
          ),
        );
      }).toList(),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: ApiClient.commercialReadRevision,
        builder: (context, revision, _) => revision == _openedRevision &&
                !ApiClient.commercialRefreshPending
            ? _buildVoucher(context)
            : TallyPage(
                title: 'Voucher',
                body: const Center(
                  child: Text('Reopen this voucher in the current workspace.'),
                ),
              ),
      );

  Widget _buildVoucher(BuildContext context) {
    final initial = widget.voucher ?? {};
    return TallyPage(
      title: _value(
          initial, 'voucher_number', _value(initial, 'external_id', 'Voucher')),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () =>
            context.canPop() ? context.pop() : context.go('/admin/tally'),
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _detail,
        builder: (context, snapshot) {
          if (!snapshot.hasData &&
              snapshot.connectionState == ConnectionState.waiting) {
            return const LoadingSkeleton(layout: LoadingSkeletonLayout.invoiceDetail);
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Could not load voucher details.\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            );
          }
          final data = {...initial, ...?snapshot.data};
          final posted = data['postings'] as List<dynamic>?;
          final entries = data['entries'] as List<dynamic>? ?? [];
          final financial = data['financial_evidence'] as Map<String, dynamic>?;
          final rawXml = _value(data, 'raw_xml', '');
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _section('Voucher', [
                if (data['financial_verification'] == 'UNVERIFIED_GENERIC')
                  const Text('Unverified financial history'),
                TallyDetailRow(
                    'Number',
                    _value(
                        data, 'voucher_number', _value(data, 'external_id'))),
                TallyDetailRow('Type', _value(data, 'voucher_type')),
                TallyDetailRow(
                    'Date', formatDate(data['voucher_date'] as String?)),
                TallyDetailRow('Party', _value(data, 'party_ledger_name')),
                TallyDetailRow('Reference', _value(data, 'reference_number')),
                TallyDetailRow('Connection', _value(data, 'connection_name')),
                if (posted == null) ...[
                  TallyDetailRow(
                      'Cancelled', data['is_cancelled'] == true ? 'Yes' : 'No'),
                  TallyDetailRow('Transport', _value(data, 'source_transport')),
                  TallyDetailRow('Last seen', _value(data, 'last_seen_at')),
                ],
                if (financial != null) ...[
                  TallyDetailRow('Verification', 'Verified financial history'),
                  TallyDetailRow(
                      'Source as of', _value(data, 'financial_as_of')),
                  TallyDetailRow('Category',
                      _value(financial, 'category').replaceAll('_', ' ')),
                  TallyDetailRow('Source state', _value(financial, 'state')),
                  TallyDetailRow('Signed amount',
                      "${_value(financial, 'currency')} ${_value(financial, 'amount')}"),
                ],
                if (_value(data, 'narration', '').isNotEmpty)
                  TallyDetailRow('Narration', _value(data, 'narration')),
              ]),
              if (posted != null)
                _section('Voucher postings', [
                  for (final posting in posted.cast<Map<String, dynamic>>())
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_value(posting, 'ledger_name', 'Ledger')),
                      subtitle: TallyPostingAmounts(posting: posting),
                    ),
                ])
              else if (financial == null)
                _section('Ledger entries', [_entries(entries)])
              else
                _section('Verified postings', [
                  for (final posting in (financial['postings'] as List)
                      .cast<Map<String, dynamic>>()) ...[
                    TallyDetailRow(_value(posting, 'balance_type'),
                        "${_value(posting, 'currency')} ${_value(posting, 'amount')}"),
                    for (final allocation in (posting['allocations'] as List)
                        .cast<Map<String, dynamic>>())
                      TallyDetailRow(
                          _value(allocation, 'classification')
                              .replaceAll('_', ' '),
                          "${_value(posting, 'currency')} ${_value(allocation, 'amount')}"),
                  ],
                ]),
              if (rawXml.isNotEmpty)
                _section('Raw XML', [
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Show source payload'),
                    children: [
                      SelectableText(
                        rawXml,
                        style: const TextStyle(
                            fontSize: 11, fontFamily: 'monospace'),
                      ),
                    ],
                  ),
                ]),
            ],
          );
        },
      ),
    );
  }
}
