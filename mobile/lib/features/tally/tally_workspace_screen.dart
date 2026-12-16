import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_client.dart';
import '../../data/repositories.dart';
import '../../shared/widgets.dart';
import 'tally_connector_setup_screen.dart';
import 'tally_financial_archive.dart';
import 'tally_ui.dart';

const tallyWorkspacesPath = '/admin/profile/tally/workspaces';

class TallyWorkspaceScreen extends StatefulWidget {
  const TallyWorkspaceScreen({super.key});

  @override
  State<TallyWorkspaceScreen> createState() => _TallyWorkspaceScreenState();
}

class _TallyWorkspaceScreenState extends State<TallyWorkspaceScreen> {
  static const _messages = {
    'LEGACY_ARCHIVE_REQUIRED':
        'The existing customers and orders need a verified archive before the first switch.',
    'VERIFIED_LEDGER_SYNC_REQUIRED':
        'Run a verified ledger sync for this company before switching.',
    'MANAGED_FLEET_LIFECYCLE_REQUIRED':
        'The Windows connector fleet needs an approved drain and handover.',
    'CURRENT_TALLY_LIFECYCLE_REQUIRED':
        'The current Tally company needs an approved handover.',
    'FLEET_DRAIN_REQUIRED':
        'Pause the current fleet and acknowledge the pause in the Windows connector after its work finishes.',
    'SOURCE_FLEET_ENROLLMENT_REQUIRED':
        'Verify the current company’s connector enrollment before switching.',
    'SOURCE_VERIFIED_MASTER_REQUIRED':
        'Complete a verified master sync for the current company before switching.',
    'DESTINATION_FLEET_ENROLLMENT_REQUIRED':
        'Verify the next company’s saved connector enrollment and resolve its previous work.',
    'DESTINATION_COMPANY_IDENTITY_REQUIRED':
        'Verify the next company’s exact Tally identity and restore its approved setup.',
    'FINANCIAL_YEAR_APPROVAL_REQUIRED':
        'The next company needs an approved synchronization profile for this activation.',
    'UNRESOLVED_INVOICE_JOB':
        'Review pending or uncertain Tally invoices in the current company.',
    'SYNC_IN_PROGRESS': 'Wait for the pending Tally sync to finish.',
    'COMMERCIAL_MAINTENANCE': 'The workspace is paused for maintenance.',
    'DESTINATION_CUSTOMER_REVIEW_REQUIRED':
        'Review the destination customer ledger links before switching.',
    'DESTINATION_NOT_READY': 'This workspace is still being prepared.',
    'SELECT_ANOTHER_WORKSPACE': 'Select a different workspace.',
  };

  Map<String, dynamic> _workspaces = {};
  Map<String, dynamic>? _preview;
  final _reviews = <int, Map<String, dynamic>>{};
  final _reviewErrors = <int, String>{};
  int? _selectedId;
  Timer? _reviewRefresh;
  String? _error;
  bool _busy = false;
  bool _workspaceNeedsRefresh = false;
  bool _workspaceReloadPending = false;
  String? _observedWorkspace;
  CancelToken? _workspaceRead;

  @override
  void initState() {
    super.initState();
    _observedWorkspace = ApiClient.workspace;
    ApiClient.commercialReadRevision.addListener(_workspaceChanged);
    _load();
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_workspaceChanged);
    _workspaceRead?.cancel();
    _reviewRefresh?.cancel();
    super.dispose();
  }

  void _workspaceChanged() {
    final scope = ApiClient.workspace;
    if (scope == _observedWorkspace &&
        !ApiClient.commercialRefreshPending &&
        !_workspaceReloadPending) {
      return;
    }
    _observedWorkspace = scope;
    _workspaceReloadPending = true;
    _workspaceRead?.cancel();
    _reviewRefresh?.cancel();
    setState(() {
      _workspaces = {};
      _preview = null;
      _reviews.clear();
      _reviewErrors.clear();
      _selectedId = null;
      _error = null;
      _workspaceNeedsRefresh = false;
    });
    _reloadWorkspace();
  }

  void _reloadWorkspace() {
    if (!_workspaceReloadPending ||
        _busy ||
        ApiClient.commercialRefreshPending ||
        ApiClient.workspace == null) {
      return;
    }
    _workspaceReloadPending = false;
    unawaited(_load());
  }

  void _finishWork() {
    if (!mounted) return;
    setState(() => _busy = false);
    _reloadWorkspace();
  }

  bool _canReview(Map row) =>
      _workspaces['onboarding_enabled'] == true && row['mode'] == 'TALLY';

  List<Map> get _datasets =>
      (_workspaces['datasets'] as List? ?? const []).cast<Map>();

  String? _scope(Map? metadata) {
    if (metadata?['company_id'] is! int || metadata?['workspace'] is! String) {
      return null;
    }
    return '${metadata!['company_id']}:${metadata['workspace']}';
  }

  bool _stale(ApiException error) =>
      ApiClient.commercialRefreshPending ||
      (error.statusCode == 409 &&
          error.data is Map &&
          error.data['code'] == 'workspace_revision_mismatch');

  void _checkScope(Map data, String? expected) {
    final observed = _scope(data['workspace'] as Map?);
    if (ApiClient.commercialRefreshPending ||
        ApiClient.workspace != expected ||
        (observed != null && observed != expected)) {
      throw ApiException('The active workspace changed.',
          statusCode: 409, data: const {'code': 'workspace_revision_mismatch'});
    }
  }

  Future<void> _load({int? destination, bool background = false}) async {
    if (_busy) return;
    _reviewRefresh?.cancel();
    final read = CancelToken();
    _workspaceRead = read;
    setState(() {
      _busy = true;
      if (!background) {
        _error = null;
        _preview = null;
        _selectedId = destination;
      }
    });
    try {
      try {
        await _loadCurrent(destination, read);
      } catch (error) {
        if (read.isCancelled) return;
        if (!mounted || !_stale(ApiClient.mapError(error))) rethrow;
        setState(() {
          _preview = null;
          _reviews.clear();
        });
        await SyncClient.instance.refreshAfterWorkspaceSwitch();
        if (mounted && !read.isCancelled) {
          await _loadCurrent(destination, read, refreshList: true);
        }
      }
    } catch (error) {
      if (mounted && !read.isCancelled) {
        final failure = ApiClient.mapError(error);
        setState(() {
          _preview = null;
          _workspaceNeedsRefresh = _stale(failure);
          _error = failure.message;
        });
      }
    } finally {
      _workspaceRead = null;
      _finishWork();
    }
  }

  Future<void> _loadCurrent(int? destination, CancelToken read,
      {bool refreshList = false}) async {
    final scope = ApiClient.workspace;
    if (destination == null || refreshList) {
      final result = await repos.tally.workspaces(cancelToken: read);
      if (!mounted || read.isCancelled) return;
      _checkScope(result, scope);
      setState(() {
        _workspaces = result;
        _reviews.clear();
        _reviewErrors.clear();
      });
      await Future.wait(_datasets
          .where(_canReview)
          .map((row) => _loadReview(row['id'] as int, scope, read)));
    }
    if (!mounted || read.isCancelled || destination == null) return;
    final index = _datasets.indexWhere((row) => row['id'] == destination);
    if (index < 0) {
      setState(() => _selectedId = null);
      return;
    }
    final row = _datasets[index];
    if (_canReview(row)) {
      if (!refreshList) await _loadReview(destination, scope, read);
      if (!mounted || read.isCancelled) return;
      final review = _reviews[destination] ?? {};
      final initial = (review['initial_sync'] as Map?)?['status'];
      if (review['automatic_pending'] == true ||
          (review['automatic'] == true &&
              review['activation_approved'] != true &&
              initial != 'FAILED') ||
          initial == 'QUEUED' ||
          initial == 'CLAIMED' ||
          (review['requested'] == true && review['prepared'] != true)) {
        _reviewRefresh = Timer(const Duration(seconds: 5),
            () => _load(destination: destination, background: true));
      }
    }
    if (row['status'] != 'ACTIVE' && _workspaces['switch_enabled'] != false) {
      final preview = await repos.tally
          .workspaces(datasetId: destination, cancelToken: read);
      if (!mounted || read.isCancelled) return;
      _checkScope(preview, scope);
      setState(() => _preview = preview);
    }
  }

  Future<void> _loadReview(int id, String? scope, CancelToken read) async {
    try {
      final review = await repos.tally.companyOnboarding(id, cancelToken: read);
      if (!mounted || read.isCancelled) return;
      _checkScope(review, scope);
      setState(() {
        _reviews[id] = review;
        _reviewErrors.remove(id);
      });
    } catch (error) {
      if (read.isCancelled) return;
      final failure = ApiClient.mapError(error);
      if (_stale(failure)) rethrow;
      if (mounted) {
        setState(() {
          _reviews.remove(id);
          _reviewErrors[id] = failure.message;
        });
      }
    }
  }

  Future<void> _reviewCompany(String action) async {
    final destination = _selectedId;
    final review = _reviews[destination];
    final scope = _scope(review?['workspace'] as Map?);
    if (_busy ||
        destination == null ||
        review == null ||
        scope == null ||
        ApiClient.workspace != scope ||
        (action != 'request' && review['reviewer'] != true)) {
      return;
    }
    setState(() => _busy = true);
    try {
      Map<String, dynamic>? evidence;
      if (action == 'prepare') {
        final result = await FilePicker.platform.pickFiles(
            type: FileType.custom, allowedExtensions: ['json'], withData: true);
        if (result == null || !mounted || ApiClient.workspace != scope) return;
        final bytes = result.files.single.bytes;
        if (bytes == null || bytes.length > 65536) {
          throw const FormatException();
        }
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map<String, dynamic>) throw const FormatException();
        evidence = decoded;
      }
      await repos.tally
          .reviewTallyCompany(destination, scope, action, evidence: evidence);
      if (mounted && ApiClient.workspace == scope) {
        _busy = false;
        await _load(destination: destination);
      }
    } on FormatException {
      if (mounted) {
        setState(() =>
            _error = 'Choose a valid verification reference from support.');
      }
    } catch (error) {
      if (mounted) setState(() => _error = ApiClient.mapError(error).message);
    } finally {
      _finishWork();
    }
  }

  Future<void> _switch(int destination, String name, String confirmation,
      String? scope, bool initialMigration, bool tallyCompany,
      {required bool pinRequired}) async {
    const message = 'Customers and orders in your current workspace will move '
        'out of the active view. Items, stock and agents are shared.';
    String? pin;
    if (pinRequired) {
      pin = await PinDialog.show(context,
          title: 'Make $name active?', message: message);
      if (pin == null) return;
    } else if (!await confirmDialog(
      context,
      title: initialMigration
          ? 'Migrate data and activate $name?'
          : tallyCompany
              ? 'Make $name active?'
              : 'Switch to $name?',
      message: message,
      confirmLabel: initialMigration
          ? 'Archive and activate'
          : tallyCompany
              ? 'Set as active'
              : 'Archive and switch',
    )) {
      return;
    }
    if (!mounted || _busy) return;
    if (scope == null ||
        ApiClient.workspace != scope ||
        ApiClient.commercialRefreshPending) {
      await _load(destination: destination);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repos.tally
          .switchWorkspace(destination, scope, confirmation, pin: pin);
      _workspaceNeedsRefresh = true;
      await SyncClient.instance.refreshAfterWorkspaceSwitch();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      final mapped = ApiClient.mapError(error);
      if (mapped.isNetwork || mapped.statusCode == 409) {
        _workspaceNeedsRefresh = true;
        ApiClient.commercialRefreshPending = true;
      }
      if (!mounted) return;
      setState(() {
        if (!pinRequired || mapped.statusCode != 403) _preview = null;
        _error = _workspaceNeedsRefresh
            ? '${mapped.message} Reload the active workspace before trying again.'
            : mapped.message;
      });
    } finally {
      _finishWork();
    }
  }

  Future<void> _refreshWorkspace() async {
    setState(() => _busy = true);
    try {
      await SyncClient.instance.refreshAfterWorkspaceSwitch();
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not reload the active workspace. Try again.';
        });
      }
    } finally {
      _finishWork();
    }
  }

  Future<void> _pauseForSwitch(int destination, String workspace) async {
    if (_busy || ApiClient.workspace != workspace) return;
    setState(() => _busy = true);
    try {
      await repos.tally.pauseForWorkspaceSwitch(destination, workspace);
      if (!mounted) return;
      _busy = false;
      await _load(destination: destination);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = ApiClient.mapError(error).message;
        });
      }
    } finally {
      _finishWork();
    }
  }

  Widget _buildPreview(Map<String, dynamic> preview) {
    final destination = preview['destination'] as Map;
    final name = destination['name'] as String;
    final tallyCompany = destination['mode'] == 'TALLY';
    final source = preview['current'] as Map;
    final archive = preview['archive'] as Map;
    final blockers = preview['blockers'] as List;
    final confirmation = preview['confirmation'];
    final initialMigration = preview['initial_migration'] == true;
    final workspace = preview['workspace'] as Map?;
    final initialSync = preview['initial_sync'] as Map?;
    final fleet = preview['fleet'] as Map?;
    final coverage = destination['financial_coverage'] as Map?;
    final suggestions =
        (preview['accounting_suggestions'] as Map?)?['matches'] as List? ??
            const [];
    return TallyCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TallySectionTitle('Switch to $name'),
          TallyDetailRow('Current workspace', '${source['name']}'),
          if (tallyFinancialYear(source) case final String period)
            TallyDetailRow('Current financial year', period),
          if (tallyFinancialYear(destination) case final String period)
            TallyDetailRow('Destination financial year', period),
          TallyDetailRow('Customers to archive', '${archive['customers']}'),
          TallyDetailRow('Orders to archive', '${archive['orders']}'),
          TallyDetailRow('Open orders and drafts', '${archive['open_orders']}'),
          if (archive.containsKey('reserved_orders'))
            TallyDetailRow(
                'Orders with reserved stock', '${archive['reserved_orders']}'),
          if (archive.containsKey('pending_dispatches'))
            TallyDetailRow(
                'Awaiting dispatch', '${archive['pending_dispatches']}'),
          if (archive.containsKey('pending_invoices'))
            TallyDetailRow(
                'Pending Tally invoices', '${archive['pending_invoices']}'),
          TallyDetailRow(
              'Customers in $name', '${preview['destination_customers']}'),
          if (preview['destination_suppliers'] != null)
            TallyDetailRow(
                'Suppliers in $name', '${preview['destination_suppliers']}'),
          if (preview['pending_sync'] != null)
            TallyDetailRow('Pending synchronization requests',
                '${preview['pending_sync']}'),
          if (coverage != null)
            TallyDetailRow('Verified financial coverage',
                '${coverage['from']} to ${coverage['to']}'),
          if (preview['invoice_configuration'] case final String state)
            TallyDetailRow(
                'Invoice configuration',
                state == 'VERIFIED'
                    ? 'Verified setup'
                    : 'Review Invoice Setup'),
          if (fleet != null) ...[
            TallyDetailRow(
                'Outgoing connector fleet',
                switch (fleet['state']) {
                  'DRAINED' => 'Drained',
                  'DRAIN_BLOCKED' => 'Waiting for drain',
                  _ => 'Active',
                }),
            for (final guidance in (fleet['guidance'] as List? ?? const []))
              Text('$guidance'),
          ],
          if (initialSync?['status'] == 'CLAIMED')
            TallyDetailRow('Importing masters',
                "${initialSync?['received_batches']} of ${initialSync?['expected_batches']} batches"),
          if (initialSync?['status'] == 'FAILED')
            Text(tallyText(initialSync?['error'],
                'Open the connector and retry the initial synchronization.')),
          const Text('Items, stock and agents are shared across workspaces.'),
          if (tallyCompany)
            const Text(
                'Review customer group assignments in the destination company.'),
          if (suggestions.isNotEmpty) ...[
            const SizedBox(height: 12),
            const TallySectionTitle('Accounting setup suggestions'),
            const Text('Review these in Invoice Setup after switching.'),
            for (final suggestion in suggestions)
              TallyDetailRow(
                  '${suggestion['field']} · ${suggestion['name']}',
                  switch (suggestion['status']) {
                    'MATCH' => 'Matching name',
                    'REVIEW' => 'Multiple matches',
                    _ => 'Missing in this company',
                  }),
          ],
          if (blockers.isNotEmpty) ...[
            const SizedBox(height: 12),
            const TallySectionTitle('Before switching'),
            for (final blocker in blockers)
              Text(_messages[blocker['code']] ??
                  tallyText(blocker['code'], 'Workspace review required')
                      .replaceAll('_', ' ')),
          ],
          if (preview['can_pause_for_switch'] == true && workspace != null)
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _pauseForSwitch(destination['id'] as int,
                      '${workspace['company_id']}:${workspace['workspace']}'),
              child: const Text('Pause connector fleet'),
            ),
          if (blockers.isNotEmpty)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _load(destination: destination['id'] as int),
              child: const Text('Check switch readiness'),
            ),
          if (confirmation is String && blockers.isEmpty) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _switch(destination['id'] as int, name, confirmation,
                      _scope(workspace), initialMigration, tallyCompany,
                      pinRequired: preview['pin_required'] == true),
              child: Text(initialMigration
                  ? 'Review data migration'
                  : tallyCompany
                      ? 'Set as active'
                      : 'Review and confirm'),
            ),
          ],
        ],
      ),
    );
  }

  String _workspaceStatus(Map row) => switch (row['status']) {
        'ACTIVE' => 'Active workspace',
        'ARCHIVED' => 'Historical',
        _ => switch (
              (_reviews[row['id']]?['initial_sync'] as Map?)?['status']) {
            'FAILED' => 'Requires attention',
            'CLAIMED' || 'QUEUED' => 'Synchronizing',
            'COMPLETED'
                when _reviews[row['id']]?['activation_approved'] == true =>
              'Ready to activate',
            _ => 'Preparing',
          },
      };

  String _verification(Map review) => review['activation_approved'] == true
      ? 'Verified for activation'
      : review['prepared'] == true
          ? 'Master preparation approved'
          : review['automatic_pending'] == true
              ? 'Automatic verification in progress'
              : review['requested'] == true
                  ? 'Verification requested'
                  : 'Verification required';

  String _syncReadiness(Map review, bool active) {
    if (review['sync_pause'] != null) {
      return switch (review['sync_pause']) {
        'RETIREMENT' => 'Paused for company switch',
        'CREDENTIAL_REPLACEMENT' => 'Paused for connector setup',
        _ => 'Paused for maintenance',
      };
    }
    final initial = review['initial_sync'] as Map?;
    switch (initial?['status']) {
      case 'FAILED':
        return 'Initial synchronization failed';
      case 'QUEUED':
        return 'Initial synchronization queued';
      case 'CLAIMED':
        return '${initial?['received_batches']} of ${initial?['expected_batches']} batches';
    }
    if (review['activation_approved'] == true) {
      return active ? 'Ready to use' : 'Ready for switch review';
    }
    if (initial?['status'] == 'COMPLETED') {
      return 'Initial synchronization complete';
    }
    if (review['prepared'] == true) return 'Ready for initial synchronization';
    return 'Awaiting verification';
  }

  String? _requiredAction(Map review) {
    final initial = review['initial_sync'] as Map?;
    if (initial?['status'] == 'FAILED') {
      return tallyText(initial?['error'],
          'Open the Windows connector and retry synchronization.');
    }
    if (review['device_enrolled'] != true) {
      return 'Connect this company in the Windows connector.';
    }
    if (review['automatic_pending'] == true ||
        review['activation_approved'] == true) {
      return null;
    }
    if (review['requested'] == true && review['prepared'] != true) {
      return 'Wait for company verification or contact support.';
    }
    if (review['prepared'] != true) {
      return 'Request verification for this company.';
    }
    if (initial?['status'] == 'COMPLETED') {
      return 'Contact your reviewer for activation approval.';
    }
    if (initial == null) {
      return review['initial_automatic'] == true
          ? 'Keep the Windows connector and this company open. Initial sync starts automatically.'
          : 'Open the Windows connector and run the initial sync.';
    }
    return null;
  }

  Widget _buildCompanyStatus(Map row, {required bool selected}) {
    final id = row['id'] as int;
    final review = _reviews[id];
    final issue = _reviewErrors[id];
    final active = row['status'] == 'ACTIVE';
    final showSetActive = !active &&
        _workspaces['switch_enabled'] != false &&
        review?['activation_approved'] == true;
    final masters = review?['masters'] as Map?;
    final initial = review?['initial_sync'] as Map?;
    final coverage = review?['financial_coverage'] as Map?;
    final action = review == null ? null : _requiredAction(review);
    final lastSync =
        DateTime.tryParse('${review?['last_successful_sync'] ?? ''}')
            ?.toLocal();
    return TallyCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tallyText(row['name'], 'Company workspace')),
            subtitle: Text(_workspaceStatus(row)),
            trailing: selected ? null : const Icon(Icons.chevron_right),
            onTap: selected || _busy ? null : () => _load(destination: id),
          ),
          if (tallyFinancialYear(row) case final String period)
            TallyDetailRow('Financial year', period),
          if (row['source_kind'] == 'IN_YEAR_SPLIT')
            TallyDetailRow('In-year cutover', '${row['books_from']}'),
          if (selected && row['status'] == 'ARCHIVED' && row['mode'] == 'TALLY')
            if (_scope(_workspaces['workspace'] as Map?)
                case final String scope)
              ExpansionTile(
                title: const Text('Historical records'),
                children: [
                  TallyFinancialArchive(
                      key: ValueKey(scope), workspace: scope, datasetId: id)
                ],
              ),
          if (row['mode'] == 'TALLY') ...[
            TallyDetailRow(
                'Connection',
                review == null
                    ? 'Status unavailable'
                    : review['device_enrolled'] == true
                        ? 'Windows device enrolled'
                        : 'Device setup required'),
            TallyDetailRow('Verification',
                review == null ? 'Status unavailable' : _verification(review)),
            TallyDetailRow(
                'Synchronization',
                review == null
                    ? 'Status unavailable'
                    : _syncReadiness(review, active)),
            if (coverage != null)
              TallyDetailRow('Verified financial coverage',
                  '${coverage['from']} to ${coverage['to']}'),
            if (selected && initial?['status'] == 'CLAIMED')
              _buildInitialProgress(initial!),
            TallyDetailRow(
                'Last successful sync',
                lastSync == null
                    ? (review == null
                        ? 'Status unavailable'
                        : 'No verified sync recorded')
                    : '${MaterialLocalizations.of(context).formatShortDate(lastSync)} '
                        '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(lastSync))}'),
            TallyDetailRow(
                'Ledger groups', '${masters?['groups'] ?? 'Unavailable'}'),
            TallyDetailRow(
                'Ledgers', '${masters?['ledgers'] ?? 'Unavailable'}'),
            TallyDetailRow(active ? 'Linked customers' : 'Customer ledgers',
                '${masters?[active ? 'customers' : 'customer_ledgers'] ?? 'Unavailable'}'),
            if (masters?['suppliers'] != null)
              TallyDetailRow('Suppliers', '${masters?['suppliers']}'),
            if (_workspaces['onboarding_enabled'] != true)
              const Text(
                  'Company verification is unavailable on this backend. Contact your administrator.'),
            if (issue != null) TallyErrorBox(issue),
            if (action != null) TallyDetailRow('Action required', action),
            if (selected && review != null) _buildReviewActions(review, active),
          ],
          if (!selected)
            TextButton.icon(
              onPressed: _busy ? null : () => _load(destination: id),
              icon:
                  Icon(showSetActive ? Icons.swap_horiz : Icons.arrow_forward),
              label: Text(showSetActive ? 'Set as active' : 'Review workspace'),
            ),
        ],
      ),
    );
  }

  Widget _buildInitialProgress(Map initial) {
    const labels = {
      'ledger_groups': 'Ledger groups',
      'ledgers': 'Ledgers',
      'stock_groups': 'Stock groups',
      'stock_masters': 'Stock items',
      'units': 'Units',
      'voucher_types': 'Voucher types',
      'gst_registrations': 'GST registrations',
    };
    final components = initial['components'] as Map? ?? const {};
    final received = initial['received_batches'] as int? ?? 0;
    final expected = initial['expected_batches'] as int? ?? 0;
    final current = labels[initial['current_component']];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (current != null) Text('Processing $current'),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: LinearProgressIndicator(
            value: expected > 0 ? (received / expected).clamp(0.0, 1.0) : null,
          ),
        ),
        for (final entry in components.entries)
          if (entry.value is Map && labels[entry.key] != null)
            TallyDetailRow(
                labels[entry.key]!,
                '${entry.value['processed']} of ${entry.value['expected']} records'
                '${entry.value['staged'] == true ? ' ready to publish' : ''}'),
      ],
    );
  }

  Widget _buildReviewActions(Map<String, dynamic> review, bool active) {
    final initial = review['initial_sync'] as Map?;
    final approved = review['prepared'] == true;
    final requested = review['requested'] == true;
    final automatic = review['automatic_pending'] == true;
    final reviewer = review['reviewer'] == true;
    final activated = review['activation_approved'] == true;
    return Wrap(
      children: [
        if (!approved &&
            !automatic &&
            review['can_request'] == true &&
            !requested)
          TextButton(
              onPressed: _busy ? null : () => _reviewCompany('request'),
              child: const Text('Request verification')),
        if (reviewer && requested && !approved)
          TextButton(
              onPressed: _busy ? null : () => _reviewCompany('prepare'),
              child: const Text('Approve master preparation')),
        if (reviewer &&
            requested &&
            approved &&
            !activated &&
            (active || initial?['status'] == 'COMPLETED'))
          TextButton(
              onPressed: _busy ? null : () => _reviewCompany('activate'),
              child: const Text('Approve activation')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final datasets = _datasets;
    final workspace = _workspaces['workspace'] as Map?;
    final canSwitch = _workspaces['switch_enabled'] != false;
    final preview = _preview;
    final selected = _selectedId;
    final companies = datasets.where((row) => row['mode'] == 'TALLY').toList()
      ..sort((left, right) => (right['status'] == 'ACTIVE' ? 1 : 0)
          .compareTo(left['status'] == 'ACTIVE' ? 1 : 0));
    final archives = datasets.where((row) => row['mode'] != 'TALLY');
    return TallyPage(
      title: selected == null ? 'Switch Company' : 'Company review',
      leading: BackButton(onPressed: () {
        if (selected != null) {
          _load();
        } else if (context.canPop()) {
          context.pop();
        } else {
          context.go('/admin/profile/tally');
        }
      }),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _busy || _workspaceNeedsRefresh
              ? null
              : () => _load(destination: _selectedId),
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_error != null) TallyErrorBox(_error!),
          if (_busy) const LinearProgressIndicator(),
          if (_workspaceNeedsRefresh)
            FilledButton(
              onPressed: _busy ? null : _refreshWorkspace,
              child: const Text('Reload active workspace'),
            )
          else ...[
            if (selected != null)
              TextButton.icon(
                onPressed: _busy ? null : () => _load(),
                icon: const Icon(Icons.arrow_back),
                label: const Text('All company workspaces'),
              ),
            if (selected == null && workspace?['workspace'] == 'legacy')
              const ListTile(
                title: Text('Existing StockFlow data'),
                subtitle: Text('Active workspace'),
              ),
            if (selected != null)
              for (final row in datasets.where((row) => row['id'] == selected))
                _buildCompanyStatus(row, selected: true)
            else ...[
              const Text('Select your active Tally company',
                  style: TextStyle(fontSize: 16)),
              const SizedBox(height: 14),
              if (companies.isNotEmpty)
                TallyCard(
                    padding: const EdgeInsets.all(6),
                    child: Column(children: [
                      for (final (index, row) in companies.indexed) ...[
                        if (index > 0)
                          const Divider(height: 12, indent: 12, endIndent: 12),
                        TallyHubRow(
                          icon: Icons.apartment_outlined,
                          title: tallyText(row['name'], 'Tally company'),
                          subtitle: tallyFinancialYear(row),
                          tinted: row['status'] == 'ACTIVE',
                          trailing: row['status'] == 'ACTIVE'
                              ? const TallyStatusPill('Active')
                              : Row(mainAxisSize: MainAxisSize.min, children: [
                                  Text(canSwitch &&
                                          _reviews[row['id']]
                                                  ?['activation_approved'] ==
                                              true
                                      ? 'Switch'
                                      : 'Review'),
                                  const Icon(Icons.chevron_right),
                                ]),
                          onTap: _busy
                              ? null
                              : () => _load(destination: row['id'] as int),
                        ),
                      ],
                    ])),
              const SizedBox(height: 14),
              TallyCard(
                  padding: EdgeInsets.zero,
                  child: TallyHubRow(
                    icon: Icons.add,
                    title: 'Connect another company',
                    subtitle: 'Add or pair a new Tally company',
                    onTap: () async {
                      await context.push(tallyConnectorSetupPath);
                      if (mounted) await _load();
                    },
                  )),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline),
                      SizedBox(width: 10),
                      Expanded(
                          child: Text(
                              'Company-specific customers, mappings and invoice settings change when you switch.')),
                    ]),
              ),
              if (archives.isNotEmpty)
                ExpansionTile(
                    title: const Text('StockFlow workspaces'),
                    children: [
                      for (final archive in archives)
                        ListTile(
                          title: Text(tallyText(
                              archive['name'], 'StockFlow workspace')),
                          subtitle: Text(_workspaceStatus(archive)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _busy
                              ? null
                              : () => _load(destination: archive['id'] as int),
                        ),
                    ]),
            ],
            if (!canSwitch)
              const ListTile(
                title: Text('Switching is unavailable on this backend.'),
                subtitle: Text(
                    'Contact your administrator to enable workspace switching.'),
              ),
            if (!_busy &&
                _error == null &&
                datasets.isEmpty &&
                workspace != null)
              const TallyEmpty('No Tally company or archive is available.'),
            if (preview != null) _buildPreview(preview),
          ],
        ],
      ),
    );
  }
}
