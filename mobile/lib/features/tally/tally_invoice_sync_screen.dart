import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/tally_invoice_status.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_ui.dart';

class TallyInvoiceSyncScreen extends StatefulWidget {
  const TallyInvoiceSyncScreen({super.key});

  @override
  State<TallyInvoiceSyncScreen> createState() => _TallyInvoiceSyncScreenState();
}

class _TallyInvoiceSyncScreenState extends State<TallyInvoiceSyncScreen> {
  final _search = TextEditingController();
  List<dynamic> _connections = [];
  List<dynamic> _jobs = [];
  String _status = '';
  bool _pending = false;
  int _page = 1;
  bool _hasMore = false;
  int? _busyJob;
  bool _loading = true;
  String? _error;
  bool? _outboundWrites;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        repos.tally.connections(),
        repos.tally.invoiceSyncJobs(
          pending: _pending,
          status: _pending || _status.isEmpty ? null : _status,
          search: _search.text.trim(),
          page: _page,
          pageSize: 100,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _connections = results[0] as List<dynamic>;
        final page = results[1] as Map<String, dynamic>;
        _outboundWrites = page['outbound_writes_enabled'] as bool?;
        _jobs = page['results'] as List<dynamic>? ?? [];
        _hasMore = page['next'] != null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiClient.mapError(e).message;
        _loading = false;
      });
    }
  }

  Future<void> _queueInvoice() async {
    final invoice = TextEditingController();
    int? connectionId =
        _connections.isNotEmpty ? _connections.first['id'] as int : null;
    final submitted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Queue invoice sync'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: invoice,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Dispatch invoice ID',
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                value: _connections.any((c) => c['id'] == connectionId)
                    ? connectionId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Tally company',
                ),
                items: _connections
                    .map(
                      (c) => DropdownMenuItem<int>(
                        value: c['id'] as int,
                        child: Text(
                          (c['name'] ?? c['external_id'] ?? '').toString(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) =>
                    setDialogState(() => connectionId = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Queue'),
            ),
          ],
        ),
      ),
    );
    if (submitted != true) return;
    final invoiceId = int.tryParse(invoice.text.trim());
    if (invoiceId == null) return;
    try {
      await repos.tally.requestInvoiceSync(
        invoiceId: invoiceId,
        connectionId: connectionId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invoice queued for Tally sync')),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    }
  }

  Future<void> _action(Map job, String action) async {
    final id = tallyInt(job['id']);
    setState(() => _busyJob = id);
    try {
      Map<String, dynamic> result;
      if (action == 'retry') {
        result = await repos.tally.retryInvoiceSync(id);
      } else if (action == 'validate') {
        result = await repos.tally.validateInvoiceSync(id);
      } else if (action == 'reconcile') {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Request Tally read-back'),
            content: const Text(
                'The connector will check for the existing voucher without creating one.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Request read-back'),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        result = await repos.tally.retryInvoiceSync(id, reconcileOnly: true);
      } else if (action == 'test') {
        final invoiceId = tallyInt(job['invoice']);
        if (invoiceId == 0) return;
        result = await repos.tally.testImportInvoice(
          invoiceId: invoiceId,
          connectionId: tallyInt(job['connection']),
        );
      } else {
        return;
      }
      if (!mounted) return;
      if (action == 'validate') {
        final missing = result['missing'] as List<dynamic>? ?? [];
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              missing.isEmpty
                  ? 'Validation passed.'
                  : 'Validation failed: ${missing.join(', ')}',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invoice sync updated')),
        );
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.mapError(e).message)),
      );
    } finally {
      if (mounted) setState(() => _busyJob = null);
    }
  }

  Future<bool> _recordReview(int jobId, Map evidence, String decision) async {
    var reason = '';
    var authorization = '';
    final settling = decision == 'RESOLVE_VERIFIED_CORRECTION';
    final submitted = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(_reviewActionLabel(decision)),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                autofocus: true,
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Review reason'),
                onChanged: (value) => update(() => reason = value.trim()),
              ),
              if (settling)
                TextField(
                  obscureText: true,
                  autocorrect: false,
                  decoration: const InputDecoration(
                      labelText: 'Signed settlement authorization'),
                  onChanged: (value) =>
                      update(() => authorization = value.trim()),
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: reason.isEmpty || (settling && authorization.isEmpty)
                  ? null
                  : () => Navigator.pop(context, reason),
              child: const Text('Record decision'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || submitted == null) return false;
    try {
      await repos.tally.recordInvoiceReview(jobId, {
        'decision': decision,
        'reason': submitted,
        if (settling) 'authorization': authorization,
        for (final key in [
          'finding_audit_id',
          'approval_sha256',
          'observation_id',
          'observation_sha256'
        ])
          key: evidence[key],
      });
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ApiClient.mapError(e).message)),
        );
      }
      return false;
    }
  }

  String _reviewActionLabel(String value) => switch (value) {
        'KEEP_INVESTIGATING' => 'Keep under investigation',
        'REQUEST_TALLY_CORRECTION' => 'Record correction request',
        'RESOLVE_VERIFIED_CORRECTION' => 'Confirm verified resolution',
        'INVOICE_CORRECTION_SETTLED' => 'Correction settled',
        _ => value,
      };

  Future<void> _details(Map job) async {
    final actions = job['actions'] as List<dynamic>? ?? [];
    final reconciliation = job['reconciliation_details'] as Map? ?? const {};
    final jobId = tallyInt(job['id']);
    Map<String, dynamic>? review;
    String? reviewError;
    if (reconciliation['managed_observation'] == true) {
      try {
        review = await repos.tally.invoiceReviewEvidence(jobId);
      } catch (e) {
        reviewError = ApiClient.mapError(e).message;
      }
    }
    if (!mounted) return;
    final assessment = review;
    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                TallySectionTitle(
                  'StockFlow reference ${tallyText(job['invoice_number'])}',
                  trailing: TallyStatusPill((job['status'] ?? '').toString()),
                ),
                const SizedBox(height: 8),
                TallyDetailRow('Customer', tallyText(job['customer_name'])),
                TallyDetailRow('Ledger', tallyText(job['ledger_name'])),
                TallyDetailRow('Connection', tallyText(job['connection_name'])),
                TallyDetailRow(
                    'Sync intent', tallyText(job['sync_intent'], 'REGULAR')),
                TallyDetailRow('Voucher state',
                    tallyText(job['voucher_state'], 'UNKNOWN')),
                TallyDetailRow(
                    'Optional read-back',
                    tallyText(reconciliation['is_optional']?.toString(),
                        'Unreported')),
                TallyDetailRow('Attempts', '${job['attempt_count'] ?? 0}'),
                TallyDetailRow(
                  'Tally invoice number',
                  tallyInvoiceNumberLabel(job['tally_voucher_number']),
                ),
                TallyDetailRow(
                  'Tally voucher date',
                  tallyText(job['tally_voucher_date'], 'Pending'),
                ),
                TallyDetailRow(
                  'Tally voucher identity',
                  tallyText(job['tally_voucher_identifier']),
                ),
                TallyDetailRow(
                    'Error code', tallyText(job['error_code'], 'None')),
                if ((job['error_message'] ?? '').toString().isNotEmpty)
                  TallyDetailRow('Error', tallyText(job['error_message'])),
                if (reviewError != null) Text(reviewError),
                if (assessment != null) ...[
                  const Divider(),
                  TallyDetailRow('Observed Tally number',
                      tallyInvoiceNumberLabel(assessment['observed_number'])),
                  TallyDetailRow('Reconciliation status',
                      tallyText(assessment['reconciliation_status'])),
                  Text(tallyText(assessment['instruction'])),
                  if (assessment['classification'] ==
                          'ACCOUNTING_DISCREPANCY' &&
                      (assessment['blocked_decisions']
                              as Map?)?['ACCEPT_ACCOUNTING_DIFFERENCE'] ==
                          'acceptance_policy_required')
                    const Text(
                        'Accounting acceptance requires an approved policy.'),
                  if (assessment['representation'] == 'ACCOUNTING')
                    const Text(
                        'Tally returned accounting allocations. Shipment quantities come from the StockFlow approval.'),
                  for (final diff
                      in (assessment['differences'] as List? ?? const [])
                          .whereType<Map>())
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tallyText(diff['field'])
                          .replaceAll('.', ' · ')
                          .replaceAll('_', ' ')),
                      subtitle: Text(
                          'Approved ${tallyText(diff['approved'], 'Unavailable')} · '
                          'Observed ${tallyText(diff['observed'], 'Unavailable')}\n${tallyText(diff['explanation'])}'
                          '${diff['identity'] == null ? '' : '\nRecord ${diff['identity']}'}'),
                    ),
                  if (assessment['decision'] case final Map decision)
                    TallyDetailRow(
                        _reviewActionLabel(tallyText(decision['decision'])),
                        tallyText(decision['reason'])),
                  if (assessment['settlement'] case final Map settlement)
                    TallyDetailRow('Last authorized settlement',
                        tallyText(settlement['reason'])),
                  if (assessment['settlement'] != null &&
                      assessment['reconciliation_status'] == 'REQUIRED')
                    const Text('Review reopened after settlement.'),
                  if (assessment['evidence']
                      case {'capture_complete': final bool complete})
                    TallyDetailRow('Accounting capture',
                        complete ? 'Complete' : 'Incomplete'),
                  if (assessment['correction'] case final Map correction) ...[
                    TallyDetailRow('Corrected voucher verified',
                        tallyInvoiceNumberLabel(correction['observed_number'])),
                    if (correction['quantity_pieces'] != null)
                      TallyDetailRow('Verified voucher pieces',
                          tallyText(correction['quantity_pieces'])),
                    TallyDetailRow('Verified taxable value',
                        tallyText(correction['subtotal'])),
                    TallyDetailRow(
                        'Verified GST total', tallyText(correction['tax'])),
                    TallyDetailRow(
                        'Verified total', tallyText(correction['total'])),
                    const Text(
                        'Settlement requires a separate signed authorization.'),
                    if (assessment['evidence'] case final Map evidence)
                      OutlinedButton(
                        onPressed: () async {
                          if (await _recordReview(jobId, evidence,
                                  'RESOLVE_VERIFIED_CORRECTION') &&
                              context.mounted) {
                            Navigator.pop(context, true);
                          }
                        },
                        child: const Text('Confirm verified resolution'),
                      ),
                  ] else if (assessment['decision'] != null &&
                      assessment['reconciliation_status'] == 'REQUIRED')
                    const Text(
                        'Verify the corrected voucher through an authorized read-only observation before settlement.'),
                  if (assessment['evidence'] case final Map evidence)
                    for (final action
                        in (assessment['available_decisions'] as List? ??
                                const [])
                            .whereType<String>())
                      OutlinedButton(
                        onPressed: () async {
                          if (await _recordReview(jobId, evidence, action) &&
                              context.mounted) {
                            Navigator.pop(context, true);
                          }
                        },
                        child: Text(_reviewActionLabel(action)),
                      ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'Action log',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                if (actions.isEmpty)
                  const Text(
                    'No actions recorded yet.',
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                for (final raw in actions)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _reviewActionLabel((raw['action'] ?? '').toString()),
                      style: const TextStyle(fontSize: 12),
                    ),
                    subtitle: Text(
                      '${raw['previous_status'] ?? ''} → ${raw['new_status'] ?? ''} • ${tallyDate(raw['created_at'])}',
                      style: const TextStyle(fontSize: 10),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (updated == true && mounted) await _load();
  }

  Widget _pendingList() {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        children: [
          for (final row in _jobs.cast<Map>())
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${row['invoice_number']} · ${row['customer_name']}'),
              subtitle: Text(
                  'Order #${row['order']} · ${switch (row['review_status']) {
                'APPROVED' => 'Approved',
                'NEEDS_CORRECTION' => 'Needs correction',
                _ => 'Awaiting review',
              }}'),
              trailing: Text(formatInr(num.parse('${row['total']}'))),
              onTap: () async {
                await context.push('/admin/invoice/${row['id']}');
                if (mounted) await _load();
              },
            ),
          if (_page > 1 || _hasMore)
            OverflowBar(
              children: [
                if (_page > 1)
                  TextButton(
                      onPressed: () {
                        _page--;
                        _load();
                      },
                      child: const Text('Previous')),
                if (_hasMore)
                  TextButton(
                      onPressed: () {
                        _page++;
                        _load();
                      },
                      child: const Text('Next')),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _outboundWrites == false ||
        (_outboundWrites == null &&
            _jobs.isNotEmpty &&
            _jobs.first['outbound_writes_enabled'] == false);
    return TallyPage(
      title: 'Invoice Sync',
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally'),
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
      footer: _pending
          ? null
          : FilledButton.icon(
              onPressed: _loading || disabled || _connections.isEmpty
                  ? null
                  : _queueInvoice,
              icon: const Icon(Icons.add),
              label: const Text('Queue invoice'),
            ),
      body: _loading
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.ledger)
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_error != null) TallyErrorBox(_error!),
                      Row(
                        children: [
                          for (final (pending, label) in const [
                            (false, 'Sync jobs'),
                            (true, 'Pending invoices')
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(label),
                                selected: _pending == pending,
                                onSelected: (_) {
                                  setState(() {
                                    _pending = pending;
                                    _page = 1;
                                  });
                                  _load();
                                },
                              ),
                            ),
                        ],
                      ),
                      if (disabled && !_pending)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: const Text(
                            'Outbound Tally writes are temporarily unavailable. You can inspect, validate, or reconcile existing jobs.',
                            style: TextStyle(fontSize: 11),
                          ),
                        ),
                      TextField(
                        controller: _search,
                        onSubmitted: (_) {
                          _page = 1;
                          _load();
                        },
                        decoration: const InputDecoration(
                          hintText: 'Search invoice, customer or ledger',
                          prefixIcon: Icon(Icons.search),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (!_pending)
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final option in const [
                                ('', 'All'),
                                ('VALID', 'Valid'),
                                ('QUEUED', 'Queued'),
                                ('FAILED', 'Failed'),
                                ('NEEDS_REVIEW', 'Needs review'),
                                ('OPTIONAL_PENDING', 'Optional pending'),
                                ('VERIFIED', 'Verified'),
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    label: Text(option.$2),
                                    selected: _status == option.$1,
                                    onSelected: (_) {
                                      setState(() => _status = option.$1);
                                      _load();
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: _pending && _jobs.isNotEmpty
                      ? _pendingList()
                      : _jobs.isEmpty
                          ? TallyEmpty(
                              _pending
                                  ? 'No pending invoices match this filter.'
                                  : 'No invoice sync jobs match this filter.',
                              icon: Icons.receipt_long_outlined,
                            )
                          : RefreshIndicator(
                              onRefresh: _load,
                              child: ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 4, 16, 16),
                                itemCount: _jobs.length,
                                itemBuilder: (context, index) {
                                  final job = _jobs[index] as Map;
                                  final status =
                                      (job['status'] ?? '').toString();
                                  final reconciliation =
                                      job['reconciliation_details'] as Map?;
                                  final observation =
                                      reconciliation?['review_observation'] ??
                                          reconciliation?['last_observation'];
                                  final canRetry = !disabled &&
                                      status == 'FAILED' &&
                                      job['error_code'] == 'VALIDATION_FAILED';
                                  final canReconcile = const {
                                        'OPTIONAL_PENDING',
                                        'NEEDS_REVIEW',
                                        'FAILED'
                                      }.contains(status) &&
                                      reconciliation?['managed_observation'] !=
                                          true &&
                                      reconciliation?.containsKey(
                                              'synthetic_claim') !=
                                          true;
                                  final canTest = !disabled &&
                                      tallyBool(
                                        job['test_import_enabled'],
                                      );
                                  final busy = _busyJob == tallyInt(job['id']);
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    child: TallyCard(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          TallySectionTitle(
                                            'StockFlow reference ${tallyText(job['invoice_number'])}',
                                            trailing: TallyStatusPill(status),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${tallyText(job['customer_name'])} • ${tallyText(job['ledger_name'])}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppColors.textMuted,
                                            ),
                                          ),
                                          Text(
                                            'Tally invoice number: ${tallyInvoiceNumberLabel(job['tally_voucher_number'])}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppColors.textMuted,
                                            ),
                                          ),
                                          if (tallyVoucherObservationLabel(
                                                  observation)
                                              case final label?)
                                            Text(label),
                                          if ((job['error_message'] ?? '')
                                              .toString()
                                              .isNotEmpty)
                                            Text(
                                              job['error_message'].toString(),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: Color(0xFFB91C1C),
                                              ),
                                            ),
                                          const SizedBox(height: 4),
                                          Wrap(
                                            spacing: 4,
                                            children: [
                                              TextButton.icon(
                                                onPressed: busy
                                                    ? null
                                                    : () => _action(
                                                        job, 'validate'),
                                                icon: const Icon(
                                                  Icons.fact_check_outlined,
                                                  size: 16,
                                                ),
                                                label: const Text('Validate'),
                                              ),
                                              Tooltip(
                                                message: canRetry
                                                    ? 'Re-queue this failed validation'
                                                    : 'Retry is only available after a failed validation',
                                                child: TextButton.icon(
                                                  onPressed: busy || !canRetry
                                                      ? null
                                                      : () =>
                                                          _action(job, 'retry'),
                                                  icon: const Icon(
                                                    Icons.replay,
                                                    size: 16,
                                                  ),
                                                  label: const Text('Retry'),
                                                ),
                                              ),
                                              if (canReconcile)
                                                TextButton.icon(
                                                  onPressed: busy
                                                      ? null
                                                      : () => _action(
                                                          job, 'reconcile'),
                                                  icon: const Icon(
                                                    Icons.rule,
                                                    size: 16,
                                                  ),
                                                  label:
                                                      const Text('Reconcile'),
                                                ),
                                              if (canTest &&
                                                  tallyInt(job['invoice']) != 0)
                                                TextButton.icon(
                                                  onPressed: busy
                                                      ? null
                                                      : () =>
                                                          _action(job, 'test'),
                                                  icon: const Icon(
                                                    Icons.science_outlined,
                                                    size: 16,
                                                  ),
                                                  label:
                                                      const Text('Test import'),
                                                ),
                                              TextButton(
                                                onPressed: () => _details(job),
                                                child: const Text('Details'),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                ),
              ],
            ),
    );
  }
}
