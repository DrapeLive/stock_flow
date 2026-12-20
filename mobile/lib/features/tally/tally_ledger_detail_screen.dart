import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../shared/loading_skeleton.dart';
import 'customer_ledger_screen.dart';
import 'tally_financial_panel.dart';
import 'tally_ui.dart';

class TallyLedgerDetailScreen extends StatefulWidget {
  const TallyLedgerDetailScreen({
    super.key,
    required this.ledger,
    this.outstanding,
  });

  final Map<String, dynamic> ledger;
  final Map<String, dynamic>? outstanding;

  @override
  State<TallyLedgerDetailScreen> createState() =>
      _TallyLedgerDetailScreenState();
}

class _TallyLedgerDetailScreenState extends State<TallyLedgerDetailScreen> {
  late Future<Map<String, dynamic>> _detail = _loadDetail();

  @override
  void didUpdateWidget(covariant TallyLedgerDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ledger['id'] != oldWidget.ledger['id'] ||
        widget.ledger['expected_customer_id'] !=
            oldWidget.ledger['expected_customer_id']) {
      _detail = _loadDetail();
    }
  }

  Future<Map<String, dynamic>> _loadDetail() async {
    final ledger = widget.ledger;
    final id = asInt(ledger['id']);
    if (id == null) return ledger;
    final full = await repos.tally.ledgerDetail(id);
    final expectedCustomer = asInt(ledger['expected_customer_id']);
    if (expectedCustomer != null &&
        asInt(full['customer']) != expectedCustomer) {
      throw const FormatException(
          'The ledger link changed. Reopen the customer to refresh it.');
    }
    return {...ledger, ...full};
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

  @override
  Widget build(BuildContext context) {
    final ledger = widget.ledger;
    final linked =
        asInt(ledger['expected_customer_id']) ?? asInt(ledger['customer']);
    final ledgerId = asInt(ledger['id']);
    if (linked != null && ledgerId != null) {
      return CustomerLedgerScreen(ledgerId: ledgerId, customerId: linked);
    }
    return DefaultTabController(
      length: 2,
      child: TallyPage(
        title: _value(ledger, 'name', 'Ledger details'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/admin/tally'),
        ),
        tabs: const TabBar(tabs: [Tab(text: 'Vouchers'), Tab(text: 'Details')]),
        body: TabBarView(children: [
          if (ledgerId == null)
            const Center(child: Text('Open a ledger to see its vouchers.'))
          else
            CustomerLedgerScreen(
                key: ValueKey(ledgerId), ledgerId: ledgerId, embedded: true),
          FutureBuilder<Map<String, dynamic>>(
            future: _detail,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const LoadingSkeleton(layout: LoadingSkeletonLayout.ledger);
              }
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      snapshot.error is FormatException
                          ? (snapshot.error as FormatException).message
                          : 'Could not load ledger details. Reopen the ledger to try again.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                );
              }
              final data = snapshot.data ?? ledger;
              final customerId = asInt(data['customer']);
              final current = data.containsKey('outstanding')
                  ? data['outstanding'] as Map<String, dynamic>?
                  : widget.outstanding;
              final balance = data['ledger_balance'] as Map<String, dynamic>?;
              final bills = data['bills'] as List<dynamic>?;
              final agent = current?['existing_agent'] as Map<String, dynamic>?;
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _section('Ledger', [
                    TallyDetailRow('Name', _value(data, 'name')),
                    TallyDetailRow('External ID', _value(data, 'external_id')),
                    TallyDetailRow('Group', _value(data, 'group_path')),
                    TallyDetailRow('Customer',
                        _value(data, 'customer_name', 'Not mapped')),
                    TallyDetailRow('Customer ID', _value(data, 'customer')),
                    TallyDetailRow('Is customer',
                        data['is_customer'] == true ? 'Yes' : 'No'),
                    TallyDetailRow('Alias', _value(data, 'alias')),
                    TallyDetailRow('Mail Name', _value(data, 'mailing_name')),
                    TallyDetailRow('GSTIN', _value(data, 'gstin')),
                    TallyDetailRow('PAN', _value(data, 'pan')),
                    TallyDetailRow('Phone', _value(data, 'phone')),
                    TallyDetailRow('Mobile', _value(data, 'mobile')),
                    TallyDetailRow('Email', _value(data, 'email')),
                    TallyDetailRow('Address', _value(data, 'address')),
                    TallyDetailRow('State', _value(data, 'state')),
                    TallyDetailRow('Country', _value(data, 'country')),
                    TallyDetailRow('Pincode', _value(data, 'pincode')),
                    TallyDetailRow('Bank', _value(data, 'bank_name')),
                    TallyDetailRow('Branch', _value(data, 'bank_branch')),
                    TallyDetailRow(
                        'Account No', _value(data, 'bank_account_number')),
                    TallyDetailRow('IFSC', _value(data, 'ifsc_code')),
                    TallyDetailRow('SWIFT', _value(data, 'swift_code')),
                    TallyDetailRow(
                        'Holder', _value(data, 'bank_account_holder')),
                    TallyDetailRow(
                        'Transport', _value(data, 'source_transport')),
                    TallyDetailRow(
                        'Bill Credit', _value(data, 'bill_credit_period')),
                    TallyDetailRow('Last seen', _value(data, 'last_seen_at')),
                  ]),
                  _section(
                      'Ledger balances',
                      balance == null
                          ? [
                              const Text(
                                  'Verified ledger balances unavailable.')
                            ]
                          : [
                              TallyDetailRow(
                                  'Opening', _value(data, 'opening_balance')),
                              TallyDetailRow('Opening as of',
                                  _value(balance, 'opening_as_of')),
                              TallyDetailRow('Closing',
                                  _value(data, 'signed_closing_balance')),
                              TallyDetailRow(
                                  'Currency', _value(balance, 'currency')),
                              TallyDetailRow('As of', _value(balance, 'as_of')),
                            ]),
                  if (customerId != null)
                    TallyFinancialPanel(
                        key: ValueKey(customerId), customerId: customerId),
                  _section(
                      'Current outstanding',
                      current == null
                          ? [
                              const Text(
                                'No current outstanding record for this ledger.',
                                style: TextStyle(color: Color(0xFF6B7280)),
                              ),
                            ]
                          : [
                              TallyDetailRow('Receivable',
                                  _value(current, 'receivable_amount')),
                              TallyDetailRow(
                                  'Credit', _value(current, 'credit_amount')),
                              TallyDetailRow(
                                  'Currency', _value(current, 'currency')),
                              TallyDetailRow('Connection',
                                  _value(current, 'connection_name')),
                              TallyDetailRow(
                                  'Snapshot', _value(current, 'snapshot_at')),
                              TallyDetailRow('Last synced',
                                  _value(current, 'last_synced_at')),
                              if (agent != null)
                                TallyDetailRow('Assigned agent',
                                    agent['name']?.toString() ?? '—'),
                            ]),
                  if (bills == null || bills.isEmpty)
                    const Text('Bill-wise information unavailable')
                  else
                    _section('Verified bills', [
                      for (final row in bills.cast<Map<String, dynamic>>())
                        ListTile(
                          title: Text(_value(row, 'bill_reference', 'Bill')),
                          subtitle: Text([
                            _value(row, 'status').toLowerCase(),
                            if (row['aging_status'] == 'OVERDUE') 'overdue',
                            if (row['due_date'] == null)
                              'due date unavailable'
                            else
                              "due ${row['due_date']}",
                            "as of ${_value(row, 'as_of')}",
                            "${_value(row, 'currency')} ${_value(row, 'pending_amount')}",
                          ].join(' · ')),
                        ),
                    ]),
                ],
              );
            },
          ),
        ]),
      ),
    );
  }
}
