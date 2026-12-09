import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_client.dart';
import '../../core/utils/tally_invoice_status.dart';
import '../../data/repositories.dart';
import '../../shared/widgets.dart';
import '../tally/tally_ui.dart';

class DispatchInvoiceReviewScreen extends ConsumerStatefulWidget {
  const DispatchInvoiceReviewScreen({super.key, required this.invoiceId});
  final int invoiceId;

  @override
  ConsumerState<DispatchInvoiceReviewScreen> createState() =>
      _DispatchInvoiceReviewScreenState();
}

class _DispatchInvoiceReviewScreenState
    extends ConsumerState<DispatchInvoiceReviewScreen> {
  Map<String, dynamic>? _invoice;
  Map<String, dynamic>? _readiness;
  bool _loading = true;
  bool _busy = false;
  bool _readinessLoading = false;
  bool _refreshing = false;
  bool _checkingSendStatus = false;
  Timer? _poll;
  String? _error;
  String? _invoiceWorkspace;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<bool> _load() async {
    if (_refreshing) return false;
    _refreshing = true;
    try {
      await SyncClient.instance.confirmCommercialWorkspace();
      if (!mounted) return false;
      final workspace = ApiClient.workspace;
      final invoice = await repos.invoice.getOne(widget.invoiceId);
      if (mounted) {
        setState(() {
          _invoice = invoice;
          _invoiceWorkspace = workspace;
          _error = null;
          _checkingSendStatus = false;
        });
        final mapping = invoice['tally_mapping'] as Map<String, dynamic>?;
        final syncStatus = mapping?['status'];
        if (mapping?['optional_execution_approved'] == true ||
            const ['QUEUED', 'CLAIMED', 'PROCESSING'].contains(syncStatus)) {
          _pollInvoiceStatus();
        } else {
          _poll?.cancel();
          _poll = null;
        }
        final connectionId = mapping?['connection_id'] as int?;
        final reviewStatus =
            invoice['review_status']?.toString() ?? 'AWAITING_REVIEW';
        if (invoice['operating_mode'] == 'STANDALONE' ||
            reviewStatus != 'AWAITING_REVIEW' ||
            connectionId == null) {
          _readiness = null;
        } else {
          await _loadReadiness(connectionId);
        }
      }
      return mounted;
    } catch (e) {
      if (mounted && !_checkingSendStatus) {
        setState(() => _error = ApiClient.mapError(e).message);
      }
      return false;
    } finally {
      _refreshing = false;
      if (mounted) setState(() => _loading = false);
    }
  }

  void _pollInvoiceStatus() {
    _poll ??= Timer.periodic(const Duration(seconds: 3), (_) => _load());
  }

  void _checkSendStatus() {
    setState(() {
      _checkingSendStatus = true;
      _error = null;
    });
    _pollInvoiceStatus();
  }

  Future<void> _loadReadiness(int connectionId) async {
    setState(() => _readinessLoading = true);
    try {
      final readiness = await repos.invoice.readiness(
        invoiceId: widget.invoiceId,
        connectionId: connectionId,
      );
      if (mounted) {
        setState(() => _readiness = readiness);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _readiness = {
              'ready': false,
              'blocking': [],
              'warnings': [],
              'error': ApiClient.mapError(e).message
            });
      }
    } finally {
      if (mounted) setState(() => _readinessLoading = false);
    }
  }

  Future<void> _approve({String? action}) async {
    if (_busy) return;
    final workspace = _invoiceWorkspace;
    if (workspace == null || workspace != ApiClient.workspace) {
      await _load();
      return;
    }
    final blocking = (_readiness?['blocking'] as List<dynamic>?) ?? [];
    if (action == null && blocking.isNotEmpty) {
      final issues = blocking
          .map((e) => e['message'] as String? ?? e.toString())
          .join('\n');
      AppToast.error(context, 'Cannot approve: $issues');
      return;
    }
    setState(() => _busy = true);
    try {
      final invoice = await repos.invoice
          .approve(widget.invoiceId, workspace: workspace, action: action);
      if (mounted) {
        setState(() {
          _invoice = invoice;
          _readiness = null;
        });
        AppToast.success(
            context,
            switch (action) {
              'review_unsent' =>
                'Bill reference confirmed. The invoice is ready to send.',
              'refresh_accounting' =>
                'Invoice updated. Review the GST and total before approving.',
              _ => 'Invoice approved',
            });
        await _load();
      }
    } catch (e) {
      if (mounted) AppToast.error(context, ApiClient.mapError(e).message);
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewBillReference(String number) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm Tally Bill Reference'),
        content: Text(
            'Tally tracks open bills for this customer. The Optional invoice will '
            'use $number as its bill reference. The items, GST and total stay the same.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirm Bill Reference'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _approve(action: 'review_unsent');
  }

  Future<void> _sync() async {
    final invoice = _invoice;
    if (invoice == null || _busy || _checkingSendStatus) return;
    final workspace = _invoiceWorkspace;
    if (workspace == null || workspace != ApiClient.workspace) {
      await _load();
      return;
    }
    final mapping = invoice['tally_mapping'] as Map?;
    final execute = mapping?['can_send_optional'] == true;
    final preparing = mapping?['can_prepare'] == true;
    setState(() => _busy = true);
    try {
      if (execute) {
        final date = invoice['tally_invoice_date'];
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Send Optional invoice to Tally?'),
            content: Text(
              '${invoice['invoice_number']} · ${invoice['customer_name']}\n'
              'Total ₹${invoice['total']}${date == null ? '' : '\nVoucher date $date'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Send Optional invoice'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      if (workspace != ApiClient.workspace) {
        await _load();
        return;
      }
      await repos.tally.requestInvoiceSync(
        invoiceId: invoice['id'] as int,
        execute: execute,
        workspace: workspace,
      );
      if (!mounted) return;
      if (execute) _checkSendStatus();
      await _load();
      if (mounted) {
        AppToast.success(
            context,
            execute
                ? 'Invoice queued for the Windows connector.'
                : preparing
                    ? 'Optional Sales prepared. Tally writes are held.'
                    : 'Invoice validation requested.');
      }
    } catch (e) {
      if (!mounted) return;
      final error = ApiClient.mapError(e);
      if (execute && (error.isNetwork || (error.statusCode ?? 0) >= 500)) {
        _checkSendStatus();
        final checked = await _load();
        if (mounted && checked && _invoiceWorkspace == workspace &&
            (_invoice?['tally_mapping'] as Map?)?['can_send_optional'] == true) {
          AppToast.error(context,
              'The test backend was temporarily unavailable. The invoice is still ready to send.');
        }
      } else {
        AppToast.error(context, error.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retry({bool reconcileOnly = false}) async {
    final id = (_invoice?['tally_mapping'] as Map?)?['job_id'];
    if (id is! int || _busy) return;
    setState(() => _busy = true);
    try {
      await repos.tally.retryInvoiceSync(id, reconcileOnly: reconcileOnly);
      await _load();
    } catch (e) {
      if (mounted) AppToast.error(context, ApiClient.mapError(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testImport() async {
    final invoice = _invoice;
    final options = invoice?['test_import'] as Map<String, dynamic>?;
    final connections = options?['connections'] as List<dynamic>? ?? const [];
    if (invoice == null || connections.isEmpty) return;
    final connection = connections.first as Map<String, dynamic>;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Test Import to Tally'),
        content: Text(
          'Create a real voucher in ${connection['name']} for '
          '${invoice['invoice_number']} (${invoice['total']}). '
          'This is only allowed for the explicitly configured test company.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm Test Import'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final job = await repos.tally.testImportInvoice(
        invoiceId: invoice['id'] as int,
        connectionId: connection['id'] as int,
      );
      if (!mounted) return;
      AppToast.success(
          context, 'Test import request recorded: ${job['status']}');
      await _load();
    } catch (e) {
      if (mounted) AppToast.error(context, ApiClient.mapError(e).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const TallyPage(
        title: 'Invoice',
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null && _invoice == null) {
      return TallyPage(
          title: 'Invoice',
          body: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!),
            TextButton(onPressed: _load, child: const Text('Retry'))
          ])));
    }
    final invoice = _invoice!;
    final tallyIntegrated = invoice['operating_mode'] != 'STANDALONE';
    final status = invoice['review_status']?.toString() ?? 'AWAITING_REVIEW';
    final mapping = invoice['tally_mapping'] as Map<String, dynamic>?;
    final syncStatus = mapping?['status']?.toString() ?? 'NOT_QUEUED';
    final lines = invoice['grouped_lines'] as List<dynamic>? ?? const [];
    final blocking = (_readiness?['blocking'] as List<dynamic>?) ?? [];
    final setupChanged = blocking.length == 1 &&
        blocking.single['code'] == 'dispatch_evidence_config_changed';
    final reviewUnsent = mapping?['can_review_unsent'] == true;
    final warnings = (_readiness?['warnings'] as List<dynamic>?) ?? [];
    final readinessReady = _readiness?['ready'] as bool? ?? false;
    final readinessError = _readiness?['error']?.toString();
    final connectionId = mapping?['connection_id'] as int?;
    final awaitingReview = tallyIntegrated && status == 'AWAITING_REVIEW';
    final canSendOptional = mapping?['can_send_optional'] == true;
    final canPrepare = mapping?['can_prepare'] == true;
    final canValidate = mapping?['can_prepare'] == null &&
        mapping?['outbound_writes_enabled'] != false &&
        mapping?['eligible'] == true &&
        (syncStatus == 'NOT_QUEUED' ||
            (syncStatus == 'VALIDATION_ONLY' &&
                mapping?['outbound_writes_enabled'] == true));
    final canSync =
        status == 'APPROVED' && (canSendOptional || canPrepare || canValidate);
    return TallyPage(
      title: invoice['invoice_number']?.toString() ?? 'Invoice',
      footer: switch ((awaitingReview, canSync, syncStatus)) {
        (_, _, _) when _checkingSendStatus =>
          const Text('Checking invoice send status…'),
        (_, _, _) when reviewUnsent && _invoiceWorkspace != null =>
          FilledButton(
            onPressed: _busy
                ? null
                : () =>
                    _reviewBillReference(invoice['invoice_number'] as String),
            child: const Text('Review Bill Reference'),
          ),
        (true, _, _) ||
        (_, true, _) when _invoiceWorkspace == null =>
          OutlinedButton.icon(
            onPressed: _refreshing ? null : _load,
            icon: const Icon(Icons.refresh),
            label: const Text('Reconnect to approve or send'),
          ),
        (true, _, _) when setupChanged => FilledButton(
            onPressed: _busy || _readinessLoading
                ? null
                : () => _approve(action: 'refresh_accounting'),
            child: const Text('Use Current Invoice Setup'),
          ),
        (true, _, _) => FilledButton(
            onPressed:
                _busy || _readinessLoading || !readinessReady ? null : _approve,
            child: const Text('Approve Invoice'),
          ),
        (_, true, _) => FilledButton.icon(
            onPressed: _busy ? null : _sync,
            icon: const Icon(Icons.sync),
            label: Text(canSendOptional
                ? 'Send Optional Invoice to Tally'
                : canPrepare
                    ? 'Prepare Optional Sales'
                    : mapping?['outbound_writes_enabled'] == true
                        ? 'Sync Invoice to Tally'
                        : 'Validate for Tally'),
          ),
        (_, _, 'QUEUED') => const Text('Waiting for the Windows connector.'),
        _ => null,
      },
      actions: [
        IconButton(
          tooltip: 'Refresh invoice status',
          onPressed: _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
              'Items at the same selling price are combined into one line, sorted by price.'),
          const SizedBox(height: 8),
          Text('Customer: ${invoice['customer_name'] ?? invoice['customer']}'),
          Text('Dispatch: #${invoice['dispatch_order']}'),
          if (invoice['place_of_supply']?.toString().isNotEmpty == true)
            Text('Place of supply: ${invoice['place_of_supply']}'),
          if (invoice['supply_classification']?.toString().isNotEmpty == true)
            Text('Supply classification: ${invoice['supply_classification']}'),
          if (invoice['gst_treatment']?.toString().isNotEmpty == true)
            Text('GST treatment: ${invoice['gst_treatment']}'),
          if (invoice['intra_state'] != null)
            Text(invoice['intra_state'] == true
                ? 'Tax split: Intra-state (CGST + SGST)'
                : 'Tax split: Inter-state (IGST)'),
          Text(
              'GST registration: ${gstRegistrationLabel(invoice['gst_registration_type'])}'),
          Text('StockFlow reference: ${invoice['invoice_number'] ?? ''}'),
          if (tallyIntegrated) ...[
            Text(
                'Tally invoice number: ${tallyInvoiceNumberLabel(mapping?['tally_voucher_number'])}'),
            Text(
                'Tally ledger: ${mapping?['ledger_name'] ?? 'Mapping Required'}'),
            if (mapping?['sales_ledger_name'] case final String ledger)
              Text('Sales ledger: $ledger'),
            if (mapping?['voucher_type_name'] case final String voucherType)
              Text('Sales voucher type: $voucherType'),
            if (mapping?['voucher_class'] case final String voucherClass)
              Text('GST voucher class: $voucherClass'),
            if (mapping?['invoice_representation'] == 'INVENTORY')
              const Text('Tally format: Item Invoice'),
            if (mapping?['invoice_representation'] == 'ACCOUNTING')
              const Text(
                  'Tally format: Accounting Invoice, ledger entries only'),
            if (invoice['tally_invoice_date'] case final String voucherDate)
              Text('Tally voucher date: $voucherDate'),
            Text('Review: $status'),
            if (mapping?['optional_execution_approved'] == true)
              const Text('Ready to send from the Windows connector.'),
            if (mapping?['prepared'] == true &&
                !canSendOptional &&
                mapping?['optional_execution_approved'] != true)
              const Text('Optional Sales prepared. Tally writes are held.'),
            if (mapping?['optional_verified'] == true &&
                mapping?['observation'] == null)
              const Text(
                  'Optional voucher verified. Awaiting accountant regularization in Tally.'),
            if (tallyVoucherObservationLabel(mapping?['observation'])
                case final label?)
              Text(label),
            if (mapping?['observation'] case final Map observation) ...[
              if (observation['number_verified'] == false &&
                  observation['observed_number']?.toString().isNotEmpty == true)
                Text(
                    'Observed Tally number: ${observation['observed_number']}'),
              if (observation['fields'] case final List fields
                  when fields.isNotEmpty)
                Text('Accounting fields to review: ${fields.join(', ')}'),
            ],
            if (mapping?['error_code'] == 'OUTCOME_UNKNOWN')
              const Text(
                  'External outcome unknown. Review the original attempt.'),
            Text(
                'Tally sync: ${reviewUnsent ? 'Stopped before sending' : tallyInvoiceStatus(syncStatus, reconciliation: mapping?['reconciliation_status']?.toString(), review: status)}'),
          ],
          const SizedBox(height: 12),
          if (_error != null)
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (mapping?['error_message']?.toString().isNotEmpty == true)
            Text(mapping!['error_message'].toString(),
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (awaitingReview) ...[
            const Divider(),
            Text('Accounting Readiness',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (_readinessLoading)
              const Center(child: CircularProgressIndicator())
            else if (blocking.isNotEmpty) ...[
              for (final issue in blocking)
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: ListTile(
                    leading: const Icon(Icons.error_outline, color: Colors.red),
                    title:
                        Text(issue['message']?.toString() ?? issue.toString()),
                    subtitle: issue['action'] == null
                        ? null
                        : Text(issue['action'].toString()),
                  ),
                ),
              const SizedBox(height: 8),
              if (connectionId != null)
                TextButton.icon(
                  onPressed: _busy ? null : () => _loadReadiness(connectionId),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh Validation'),
                ),
            ] else if (readinessError != null) ...[
              Text(
                'Readiness could not be loaded: $readinessError',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              if (connectionId != null)
                TextButton.icon(
                  onPressed: _busy ? null : () => _loadReadiness(connectionId),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh Validation'),
                ),
            ] else if (readinessReady) ...[
              const Row(
                children: [
                  Icon(Icons.check_circle, color: Colors.green),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text('All accounting checks passed',
                        style: TextStyle(color: Colors.green)),
                  ),
                ],
              ),
            ],
            if (blocking.isNotEmpty)
              TextButton.icon(
                onPressed: () async {
                  await context.push('/admin/profile/tally/accounting');
                  if (mounted) await _load();
                },
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Open Invoice Setup'),
              ),
            if (warnings.isNotEmpty)
              ExpansionTile(
                title: const Text('Accounting advisories'),
                children: [
                  for (final issue in warnings)
                    ListTile(
                      title: Text(
                          issue['message']?.toString() ?? issue.toString()),
                      subtitle: issue['action'] != null
                          ? Text(issue['action'].toString())
                          : null,
                    ),
                ],
              ),
          ],
          const Divider(),
          for (final raw in lines)
            ExpansionTile(
              title: Text('₹${raw['rate']} · ${raw['quantity_pieces']} pcs'),
              subtitle: tallyIntegrated
                  ? Text(
                      '${raw['stock_item_description'] ?? 'Stock master required'}'
                      ' · HSN ${raw['hsn'] ?? ''}\nAmount ₹${raw['amount']}',
                    )
                  : Text('Amount ₹${raw['amount']}'),
              children: [
                if (tallyIntegrated && raw['mapping_conflict'] == true)
                  const ListTile(
                      title: Text(
                          'Choose a shared invoice stock item in Invoice Setup.')),
                for (final item
                    in (raw['original_items'] as List<dynamic>? ?? const []))
                  ListTile(
                    dense: true,
                    title: Text(item['item_name']?.toString() ?? ''),
                    subtitle: Text('${item['quantity_pieces']} pcs'),
                  ),
              ],
            ),
          if (tallyIntegrated &&
              lines.any((line) =>
                  (line as Map<String, dynamic>)['stock_mapping_status'] !=
                  'VERIFIED'))
            TextButton.icon(
              onPressed: () async {
                await context.push('/admin/profile/tally/accounting');
                if (mounted) await _load();
              },
              icon: const Icon(Icons.settings),
              label: const Text('Open Invoice Setup'),
            ),
          const Divider(),
          _total('Subtotal', invoice['subtotal']),
          _total('Discount', invoice['discount']),
          _total('Tax', invoice['tax']),
          _total('Grand total', invoice['total']),
          const SizedBox(height: 16),
          if (status == 'APPROVED' &&
              mapping?['outbound_writes_enabled'] == false &&
              !reviewUnsent &&
              !canSync &&
              !const ['QUEUED', 'CLAIMED', 'PROCESSING'].contains(syncStatus) &&
              mapping?['optional_execution_approved'] != true &&
              mapping?['prepared'] != true &&
              mapping?['optional_verified'] != true)
            const Text('Sending to Tally is unavailable for this invoice.'),
          if (status == 'APPROVED' &&
              mapping?['outbound_writes_enabled'] != false &&
              (invoice['test_import'] as Map<String, dynamic>?)?['eligible'] ==
                  true)
            OutlinedButton.icon(
              onPressed: _testImport,
              icon: const Icon(Icons.science_outlined),
              label: const Text('Test Import to Tally'),
            ),
          if (mapping?['readback_available'] != false &&
              (syncStatus == 'NEEDS_REVIEW' ||
                  syncStatus == 'OPTIONAL_PENDING'))
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _retry(reconcileOnly: true),
              icon: const Icon(Icons.search),
              label: const Text('Check Tally for Invoice'),
            ),
          if (syncStatus == 'FAILED' &&
              mapping?['outbound_writes_enabled'] != false &&
              mapping?['retry_safe'] == true)
            TextButton(
                onPressed: _busy ? null : _retry,
                child: const Text('Retry validation')),
          if (tallyIntegrated && mapping?['ledger_id'] == null)
            TextButton(
              onPressed: () async {
                await context.push('/admin/profile/tally/mapping');
                if (mounted) await _load();
              },
              child: const Text('Open Customer Mapping'),
            ),
        ],
      ),
    );
  }

  Widget _total(String label, dynamic value) =>
      TallyDetailRow(label, '₹${value ?? '0.00'}');
}
