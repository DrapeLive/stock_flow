import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/utils/tally_invoice_status.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/widgets.dart';
import '../tally/tally_ui.dart';
import 'tally_invoice_display.dart';

class DispatchInvoiceReviewScreen extends ConsumerStatefulWidget {
  const DispatchInvoiceReviewScreen({super.key, required this.invoiceId});
  final int invoiceId;

  @override
  ConsumerState<DispatchInvoiceReviewScreen> createState() =>
      _DispatchInvoiceReviewScreenState();
}

class _DispatchInvoiceReviewScreenState
    extends ConsumerState<DispatchInvoiceReviewScreen>
    with WidgetsBindingObserver {
  Map<String, dynamic>? _invoice;
  Map<String, dynamic>? _readiness;
  bool _loading = true;
  bool _busy = false;
  bool _readinessLoading = false;
  bool _refreshing = false;
  bool _refreshRequested = false;
  bool _checkingSendStatus = false;
  Timer? _poll;
  String? _error;
  String? _invoiceWorkspace;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SyncSignals.instance.financial.addListener(_onFinancialChange);
    SyncSignals.instance.invoice.addListener(_onInvoiceChange);
    ApiClient.commercialReadRevision.addListener(_onWorkspaceChange);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SyncSignals.instance.financial.removeListener(_onFinancialChange);
    SyncSignals.instance.invoice.removeListener(_onInvoiceChange);
    ApiClient.commercialReadRevision.removeListener(_onWorkspaceChange);
    _poll?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _onFinancialChange();
  }

  void _onFinancialChange() {
    final mapping = _invoice?['tally_mapping'] as Map?;
    if (_poll != null ||
        mapping?['status'] == 'NEEDS_REVIEW' ||
        mapping?['optional_verified'] == true ||
        mapping?['current_tally_voucher'] != null) {
      _refreshOnChange();
    }
  }

  void _onInvoiceChange() {
    if (SyncSignals.instance.invoice.value?.entityId == widget.invoiceId) {
      _refreshOnChange();
    }
  }

  void _refreshOnChange() {
    if (_refreshing) {
      _refreshRequested = true;
    } else {
      unawaited(_load());
    }
  }

  void _onWorkspaceChange() {
    final opened = _invoiceWorkspace;
    if (opened == null) {
      if (!ApiClient.commercialRefreshPending && _invoice == null) {
        _refreshOnChange();
      }
      return;
    }
    if (ApiClient.commercialRefreshPending || opened != ApiClient.workspace) {
      _poll?.cancel();
      _poll = null;
      setState(() {
        _invoice = null;
        _readiness = null;
        _loading = false;
        _error = 'Reopen this invoice in the current workspace.';
      });
    } else {
      _refreshOnChange();
    }
  }

  Future<bool> _load() async {
    if (_refreshing || ApiClient.commercialRefreshPending ||
        (_invoiceWorkspace != null && _invoiceWorkspace != ApiClient.workspace)) {
      return false;
    }
    _refreshing = true;
    try {
      await SyncClient.instance.confirmCommercialWorkspace();
      if (!mounted) return false;
      final workspace = ApiClient.workspace;
      final invoice = await repos.invoice.getOne(widget.invoiceId);
      if (mounted && workspace == ApiClient.workspace &&
          !ApiClient.commercialRefreshPending) {
        setState(() {
          _invoice = invoice;
          _invoiceWorkspace = workspace;
          _error = null;
          _checkingSendStatus = false;
        });
        final mapping = invoice['tally_mapping'] as Map<String, dynamic>?;
        final syncStatus = mapping?['status'];
        if (mapping?['optional_execution_approved'] == true ||
            const [
              'WAITING_COMPANY_SETUP',
              'CHECKING_INVOICE',
              'QUEUED',
              'CLAIMED',
              'PROCESSING',
            ].contains(syncStatus)) {
          _pollInvoiceStatus();
        } else {
          _poll?.cancel();
          _poll = null;
        }
        final connectionId = mapping?['connection_id'] as int?;
        final reviewStatus =
            invoice['review_status']?.toString() ?? 'AWAITING_REVIEW';
        if (invoice['operating_mode'] == 'STANDALONE' ||
            syncStatus == 'WAITING_COMPANY_SETUP' ||
            ((mapping?['can_send_optional'] == true ||
                    mapping?['can_request_optional'] == true) &&
                mapping?['reviewed_draft'] is String) ||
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
      if (mounted) {
        setState(() => _loading = false);
        if (_refreshRequested) {
          _refreshRequested = false;
          unawaited(_load());
        }
      }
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
    final execute = mapping?['can_send_optional'] == true ||
        mapping?['can_request_optional'] == true;
    final reviewedDraft = mapping?['reviewed_draft'] as String?;
    final preparing = mapping?['can_prepare'] == true;
    setState(() => _busy = true);
    try {
      final job = await repos.tally.requestInvoiceSync(
        invoiceId: invoice['id'] as int,
        execute: execute,
        reviewedDraft: execute ? reviewedDraft : null,
        workspace: workspace,
      );
      if (!mounted) return;
      if (execute) _checkSendStatus();
      await _load();
      if (mounted) {
        AppToast.success(
            context,
            execute
                ? job['status'] == 'QUEUED'
                    ? 'Invoice queued for the Windows connector.'
                    : job['status'] == 'WAITING_COMPANY_SETUP'
                        ? 'Sync request saved. Waiting for company setup.'
                        : job['status'] == 'CHECKING_INVOICE'
                            ? 'Sync request saved. The connector will check the invoice in Tally.'
                            : 'Tally sync request recorded.'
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
        if (mounted &&
            checked &&
            _invoiceWorkspace == workspace &&
            (_invoice?['tally_mapping'] as Map?)?['can_send_optional'] ==
                true) {
          AppToast.error(context,
              'The connection was interrupted. The invoice is still ready to send.');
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
    if (_loading && _invoice == null) {
      return const TallyPage(
        title: 'Invoice',
        body: LoadingSkeleton(layout: LoadingSkeletonLayout.invoiceDetail),
      );
    }
    if (_invoice == null) {
      return TallyPage(
          title: 'Invoice',
          body: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error ?? 'The invoice is unavailable.'),
            TextButton(onPressed: _load, child: const Text('Retry'))
          ])));
    }
    final invoice = _invoice!;
    final tallyIntegrated = invoice['operating_mode'] != 'STANDALONE';
    final status = invoice['review_status']?.toString() ?? 'AWAITING_REVIEW';
    final mapping = invoice['tally_mapping'] as Map<String, dynamic>?;
    final syncStatus = mapping?['status']?.toString() ?? 'NOT_QUEUED';
    final currentTally = mapping?['current_tally_voucher'] as Map?;
    final lines = (invoice['grouped_lines'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .toList();
    final taxes = (invoice['tax_allocations'] as List<dynamic>? ?? const [])
        .whereType<Map>();
    final blocking = (_readiness?['blocking'] as List<dynamic>?) ?? [];
    final setupChanged = blocking.length == 1 &&
        blocking.single['code'] == 'dispatch_evidence_config_changed';
    final reviewUnsent = mapping?['can_review_unsent'] == true;
    final readinessReady = _readiness?['ready'] as bool? ?? false;
    final readinessError = _readiness?['error']?.toString();
    final connectionId = mapping?['connection_id'] as int?;
    final awaitingReview = tallyIntegrated && status == 'AWAITING_REVIEW';
    final canSendOptional = mapping?['can_send_optional'] == true ||
        mapping?['can_request_optional'] == true;
    final canPrepare = mapping?['can_prepare'] == true;
    final canValidate = mapping?['can_prepare'] == null &&
        mapping?['outbound_writes_enabled'] != false &&
        mapping?['eligible'] == true &&
        (syncStatus == 'NOT_QUEUED' ||
            (syncStatus == 'VALIDATION_ONLY' &&
                mapping?['outbound_writes_enabled'] == true));
    final canSync = (canSendOptional &&
            (status == 'APPROVED' || mapping?['reviewed_draft'] is String)) ||
        (status == 'APPROVED' && (canPrepare || canValidate));
    final titleStyle = Theme.of(context)
        .textTheme
        .titleLarge
        ?.copyWith(fontWeight: FontWeight.w800);
    final invoiceDate = DateTime.tryParse(
        '${invoice['tally_invoice_date'] ?? invoice['dispatched_at']}');
    final place = invoice['place_of_supply'] as String?;
    final code = invoice['place_of_supply_code'] as String?;
    final placeLabel = [
      if (place?.isNotEmpty == true) place,
      if (code?.isNotEmpty == true) '($code)'
    ].join(' ');
    final quantities = <String, int>{};
    for (final line in lines) {
      if (line['quantity_pieces'] case final int pieces) {
        final unit = line['unit']?.toString();
        final label = unit == null || unit.isEmpty ? 'pcs' : unit;
        quantities.update(label, (value) => value + pieces,
            ifAbsent: () => pieces);
      }
    }
    return TallyPage(
      title: 'Invoice',
      backgroundColor: invoiceCanvas,
      footer: switch ((awaitingReview, canSync, syncStatus)) {
        (_, _, _) when _checkingSendStatus =>
          const Text('Checking invoice send status…'),
        (_, false, 'WAITING_COMPANY_SETUP') =>
          const Text('Waiting for company setup.'),
        (_, _, 'CHECKING_INVOICE') =>
          const Text('Checking invoice details in Tally…'),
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
        (_, true, _) when canSendOptional => FilledButton(
            style: invoiceActionStyle(),
            onPressed: _busy ? null : _sync,
            child: const Text('Sync to Tally',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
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
            child: const Text('Approve in StockFlow'),
          ),
        (_, true, _) => FilledButton.icon(
            onPressed: _busy ? null : _sync,
            icon: const Icon(Icons.sync),
            label: Text(canPrepare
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
          TallyCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                if (invoice['tally_company_name'] case final String company)
                  Text(company, textAlign: TextAlign.center, style: titleStyle),
                Text(
                    (num.tryParse('${invoice['tax']}') ?? 0) > 0
                        ? 'GST Sales Invoice Preview'
                        : 'Sales Invoice Preview',
                    textAlign: TextAlign.center),
                const Divider(height: 22),
                InvoiceDetailRow('Invoice reference',
                    _invoiceText(invoice['invoice_number'])),
                if (invoiceDate != null)
                  InvoiceDetailRow(
                      invoice['tally_invoice_date'] != null
                          ? 'Invoice date'
                          : 'Dispatch date',
                      DateFormat('dd/MM/yyyy').format(invoiceDate)),
                InvoiceDetailRow(
                    'Order number', '#${invoice['dispatch_order']}'),
                if (placeLabel.isNotEmpty)
                  InvoiceDetailRow('Place of supply', placeLabel),
                const Divider(height: 22),
                Text('Bill to',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                Text(_invoiceText(
                    invoice['customer_name'] ?? invoice['customer'])),
                if (place?.isNotEmpty == true) Text(place!),
                const Divider(height: 22),
                InvoiceItemsTable(lines: [
                  for (final line in lines)
                    {
                      ...line,
                      'description':
                          mapping?['invoice_representation'] == 'ACCOUNTING'
                              ? line['sales_ledger']
                              : line['stock_item_description']
                    },
                ]),
                const SizedBox(height: 8),
                if (quantities.isNotEmpty)
                  InvoiceDetailRow(
                      'Total quantity',
                      quantities.entries
                          .map((row) => '${row.value} ${row.key}')
                          .join(' · ')),
                if ((num.tryParse('${invoice['discount']}') ?? 0) != 0) ...[
                  _total('Subtotal', invoice['subtotal']),
                  _total('Discount', invoice['discount']),
                ],
                if (invoice['taxable_amount'] != null)
                  _total('Taxable amount', invoice['taxable_amount'])
                else if ((num.tryParse('${invoice['discount']}') ?? 0) == 0)
                  _total('Subtotal', invoice['subtotal']),
                if (taxes.isEmpty)
                  _total('GST', invoice['tax'])
                else
                  for (final tax in taxes)
                    _total(
                        '${tax['kind'] ?? tax['ledger']} @ ${_displayRate(tax['rate'])}%',
                        tax['amount']),
                if (invoice['round_off'] case final Map roundOff)
                  _total('${roundOff['ledger']}', roundOff['amount']),
                DecoratedBox(
                  decoration: BoxDecoration(
                      color: const Color(0xffedeae7),
                      borderRadius: BorderRadius.circular(5)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 12),
                    child: Row(children: [
                      Expanded(child: Text('Grand total', style: titleStyle)),
                      Flexible(
                          child: Text(invoiceMoney(invoice['total']),
                              textAlign: TextAlign.end, style: titleStyle)),
                    ]),
                  ),
                ),
                if (invoice['amount_in_words'] case final String words) ...[
                  const SizedBox(height: 10),
                  const Text('Amount in words',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  Text(words),
                ],
                if (tallyIntegrated) ...[
                  const Divider(height: 22),
                  Text(
                      '${currentTally == null && mapping?['optional_verified'] == true ? 'Tally Optional voucher number' : 'Tally invoice number'}: ${tallyInvoiceNumberLabel(currentTally?['number'] ?? mapping?['tally_voucher_number'])}',
                      textAlign: TextAlign.center),
                ],
              ])),
          const SizedBox(height: 12),
          if (tallyIntegrated) ...[
            Text(currentTally != null
                ? 'Current in Tally: ${currentTally['state'].toString().toLowerCase()}'
                : 'Tally sync: ${reviewUnsent ? 'Stopped before sending' : tallyInvoiceSendingHeld(mapping) ? 'Sending on hold' : tallyInvoiceStatus(syncStatus, reconciliation: mapping?['reconciliation_status']?.toString(), review: status)}'),
            if (currentTally?['totals'] case final Map totals
                when totals['total'] != null)
              Text('Current Tally total ${invoiceMoney(totals['total'])}'),
            if (currentTally?['e_invoice'] case final Map einvoice)
              ExpansionTile(
                title: const Text('IRN imported from Tally'),
                children: [
                  SelectableText('${einvoice['irn']}'),
                  if (einvoice['acknowledgement_number']?.toString().isNotEmpty == true)
                    Text('Acknowledgement number: ${einvoice['acknowledgement_number']}'),
                  if (einvoice['acknowledgement_date']?.toString().isNotEmpty == true)
                    Text('Acknowledgement date (Tally): ${einvoice['acknowledgement_date']}'),
                ],
              ),
            if (currentTally?['item_lines'] case final List lines
                when lines.isNotEmpty)
              ExpansionTile(
                title: const Text('Current Tally items'),
                children: [
                  for (final line in lines.whereType<Map>())
                    ListTile(
                      title: Text('${line['tally_stock_item_name']}'),
                      subtitle: Text(
                          '${line['quantity_pieces']} ${line['unit']} × ${invoiceMoney(line['rate'])}'),
                      trailing: Text(invoiceMoney(line['amount'])),
                    ),
                ],
              ),
            if (currentTally == null &&
                tallyVoucherObservationLabel(mapping?['observation']) != null)
              Text(tallyVoucherObservationLabel(mapping?['observation'])!),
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
            if (mapping?['optional_verified'] == true &&
                currentTally == null &&
                mapping?['observation'] == null)
              const Text(
                  'Optional voucher verified. Awaiting accountant regularization in Tally.'),
            if (mapping?['prepared'] == true &&
                !canSendOptional &&
                mapping?['error_message']?.toString().isNotEmpty != true)
              const Text('Optional Sales prepared. Tally writes are held.'),
            ExpansionTile(
              title: const Text('Tally details'),
              children: [
                if (invoice['supplier_gstin'] case final String gstin)
                  InvoiceDetailRow('Supplier GSTIN', gstin),
                if (invoice['customer_gstin'] case final String gstin)
                  InvoiceDetailRow('Customer GSTIN', gstin),
                InvoiceDetailRow(
                    'Tally ledger', _invoiceText(mapping?['ledger_name'])),
                if (mapping?['sales_ledger_name'] case final String ledger)
                  InvoiceDetailRow('Sales ledger', ledger),
                if (mapping?['voucher_type_name'] case final String voucher)
                  InvoiceDetailRow('Voucher type', voucher),
                if (mapping?['voucher_class'] case final String voucherClass)
                  InvoiceDetailRow('GST voucher class', voucherClass),
                if (mapping?['invoice_representation'] case final String format)
                  InvoiceDetailRow(
                      'Tally format',
                      format == 'INVENTORY'
                          ? 'Item Invoice'
                          : 'Accounting Invoice'),
                if (invoice['supply_classification'] case final String supply
                    when supply.isNotEmpty)
                  InvoiceDetailRow('Supply classification', supply),
                if (invoice['gst_treatment'] case final String treatment
                    when treatment.isNotEmpty)
                  InvoiceDetailRow('GST treatment', treatment),
                InvoiceDetailRow('GST registration',
                    gstRegistrationLabel(invoice['gst_registration_type'])),
                for (final line in lines)
                  for (final item
                      in (line['original_items'] as List? ?? const [])
                          .whereType<Map>())
                    if (item['item_name'] case final String name
                        when name.isNotEmpty)
                      InvoiceDetailRow(name, '${item['quantity_pieces']} pcs'),
              ],
            ),
          ],
          if (_error != null) TallyErrorBox(_error!),
          if (mapping?['connection_message'] case final String message
              when message.isNotEmpty &&
                  mapping?['optional_verified'] != true) ...[
            Text(message),
            TextButton(
              onPressed: () async {
                await context.push('/admin/profile/tally/status');
                if (mounted) await _load();
              },
              child: const Text('View Connection Status'),
            ),
          ] else if (mapping?['error_message'] case final String message
              when message.isNotEmpty)
            TallyErrorBox(message),
          if (awaitingReview &&
              !canSendOptional &&
              mapping?['connection_hold'] == null) ...[
            if (_readinessLoading) const LinearProgressIndicator(),
            if (blocking.isNotEmpty) ...[
              TallyCard(
                  child: ListTile(
                title: const Text('Action needed'),
                subtitle: Text(blocking
                    .expand((issue) => [issue['message'], issue['action']])
                    .whereType<String>()
                    .toSet()
                    .join('\n')),
              )),
              TextButton(
                onPressed: () async {
                  await context.push('/admin/profile/tally/accounting');
                  if (mounted) await _load();
                },
                child: const Text('Open Invoice Setup'),
              ),
            ],
            if (readinessError != null) ...[
              TallyErrorBox(readinessError),
              if (connectionId != null)
                TextButton(
                  onPressed: _busy ? null : () => _loadReadiness(connectionId),
                  child: const Text('Retry invoice checks'),
                ),
            ],
          ],
          if (status == 'APPROVED' &&
              mapping?['outbound_writes_enabled'] == false &&
              !reviewUnsent &&
              !canSync &&
              !const [
                'WAITING_COMPANY_SETUP',
                'QUEUED',
                'CLAIMED',
                'PROCESSING'
              ].contains(syncStatus) &&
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

  String _displayRate(Object? value) => switch (num.tryParse('$value')) {
        final num rate => NumberFormat('0.##').format(rate),
        _ => '',
      };

  String _invoiceText(Object? value) => value?.toString() ?? '—';

  Widget _total(String label, dynamic value) =>
      InvoiceDetailRow(label, invoiceMoney(value));
}
