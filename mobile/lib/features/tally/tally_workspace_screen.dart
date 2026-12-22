import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/sync/sync_store.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/widgets.dart';
import '../items/catalogue_sync.dart';
import 'tally_connector_setup_screen.dart';
import 'tally_financial_archive.dart';
import 'tally_ui.dart';

part 'tally_company_review.dart';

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
    'UNAPPROVED_INVOICE': 'Review the invoices awaiting approval.',
    'UNKNOWN_VOUCHER_OUTCOME':
        'Resolve the uncertain voucher outcome in Invoice Sync.',
    'OPTIONAL_VOUCHER_REVIEW':
        'Review the unresolved Optional vouchers in Tally before switching.',
    'VOUCHER_OBSERVATION_REVIEW':
        'Review the voucher readback in Invoice Sync.',
    'DRAFT_ORDER':
        'Review the draft with items or stock reservations in Orders.',
    'PARTIALLY_PACKED_ORDER': 'Review partially packed orders in Orders.',
    'PARTIALLY_DISPATCHED_ORDER':
        'Review partially dispatched orders in Orders.',
    'UNRESOLVED_LEDGER_JOB': 'Review the pending ledger jobs in Sync Details.',
    'OPEN_MASTER_SYNC_REQUEST': 'Wait for the pending master sync to finish.',
    'ACTIVE_MASTER_SYNC': 'Wait for the active master sync to finish.',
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
  Timer? _checksRefresh;
  int _pollsRemaining = 0;
  bool _checking = false;
  bool _confirming = false;
  bool _switching = false;
  String? _switchNotice;
  late final Listenable _readinessEvents;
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
    final signals = SyncSignals.instance;
    _readinessEvents = Listenable.merge([
      signals.orders,
      signals.tallyStatus,
      signals.tallyConfiguration,
      signals.financial,
    ])
      ..addListener(_readinessChanged);
    _load();
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_workspaceChanged);
    _readinessEvents.removeListener(_readinessChanged);
    _workspaceRead?.cancel();
    _reviewRefresh?.cancel();
    _checksRefresh?.cancel();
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
    _checksRefresh?.cancel();
    setState(() {
      _workspaces = {};
      _preview = null;
      _reviews.clear();
      _reviewErrors.clear();
      _selectedId = null;
      _checking = false;
      _switchNotice = null;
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
      _workspaces['onboarding_enabled'] == true &&
      row['mode'] == 'TALLY' &&
      row['connection_removed'] != true;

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
    _checksRefresh?.cancel();
    final read = CancelToken();
    _workspaceRead = read;
    setState(() {
      _busy = true;
      if (!background) {
        _error = null;
        _preview = null;
        _selectedId = destination;
        if (destination == null) _checking = false;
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
      _scheduleCheck();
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
      if (!refreshList && !_checking) {
        await _loadReview(destination, scope, read);
      }
      if (!mounted || read.isCancelled) return;
      final review = _reviews[destination] ?? {};
      final initial = (review['initial_sync'] as Map?)?['status'];
      if (!_checking &&
          row['status'] != 'ARCHIVED' &&
          (review['automatic_pending'] == true ||
              (review['automatic'] == true &&
                  review['activation_approved'] != true &&
                  initial != 'FAILED') ||
              initial == 'QUEUED' ||
              initial == 'CLAIMED' ||
              (review['requested'] == true && review['prepared'] != true))) {
        _reviewRefresh = Timer(const Duration(seconds: 5),
            () => _load(destination: destination, background: true));
      }
    }
    if (row['status'] != 'ACTIVE' &&
        row['connection_removed'] != true &&
        _workspaces['switch_enabled'] != false) {
      final preview = await repos.tally
          .workspaces(datasetId: destination, cancelToken: read);
      if (!mounted || read.isCancelled) return;
      _checkScope(preview, scope);
      setState(() => _preview = preview);
    }
  }

  Future<void> _deleteCompany(Map row, int connection) async {
    final scope = ApiClient.workspace;
    if (_busy ||
        _confirming ||
        scope == null ||
        ApiClient.commercialRefreshPending) return;

    bool current() =>
        mounted &&
        ApiClient.workspace == scope &&
        !ApiClient.commercialRefreshPending;
    var removed = false;
    setState(() => _confirming = true);
    await PinDialog.showSheet(context,
        title: 'Delete Tally company',
        subject: tallyText(row['name'], 'Tally company'),
        confirmLabel: 'Delete company',
        validityChanges: ApiClient.commercialReadRevision,
        isValid: current, onConfirm: (pin) async {
      if (!current())
        return 'The active workspace changed. Open the company list again.';
      try {
        await repos.tally.deleteConnection(connection, pin, workspace: scope);
        removed = true;
        return null;
      } catch (error) {
        return ApiClient.mapError(error).message;
      }
    });
    if (!mounted) return;
    setState(() => _confirming = false);
    if (removed) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Tally company removed.')));
      await _load();
    }
  }

  Widget _deleteCompanyAction(Map row, int connection) => ListTile(
      leading: Icon(Icons.delete_outline,
          color: Theme.of(context).colorScheme.error),
      title: const Text('Delete company'),
      subtitle: const Text(
          'Remove from company switching and keep accounting history.'),
      onTap:
          _busy || _confirming ? null : () => _deleteCompany(row, connection));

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

  void _beginChecks() {
    setState(() {
      _checking = true;
      _preview = null;
      _switchNotice = null;
      _pollsRemaining = 8;
    });
    _checkReadiness();
  }

  void _backToCompanies() {
    if (_busy) return;
    if (_checking) {
      _checksRefresh?.cancel();
      setState(() {
        _checking = false;
        _switchNotice = null;
      });
    } else {
      unawaited(_load());
    }
  }

  void _checkReadiness() {
    final destination = _selectedId;
    if (!_checking ||
        _busy ||
        _confirming ||
        destination == null ||
        _workspaceNeedsRefresh) {
      return;
    }
    setState(() => _error = null);
    unawaited(_load(destination: destination, background: true));
  }

  void _readinessChanged() {
    if (!_checking || _busy || _confirming || _workspaceNeedsRefresh) return;
    // Coalesce related order and accounting events into a single preview read.
    _checksRefresh?.cancel();
    _checksRefresh = Timer(const Duration(milliseconds: 400), _checkReadiness);
  }

  void _scheduleCheck() {
    _checksRefresh?.cancel();
    if (!_checking ||
        _confirming ||
        _workspaceNeedsRefresh ||
        _switchReady(_preview) ||
        _pollsRemaining == 0) {
      return;
    }
    _checksRefresh = Timer(const Duration(seconds: 4), () {
      _pollsRemaining--;
      _checkReadiness();
    });
  }

  Future<void> _confirmSwitch(Map<String, dynamic> preview) async {
    if (_busy || _confirming || !_switchReady(preview)) return;
    final destination = preview['destination'] as Map;
    final id = destination['id'] as int;
    final name = tallyText(destination['name'], 'Company workspace');
    final scope = _scope(preview['workspace'] as Map?);
    final confirmation = preview['confirmation'] as String;
    final tallyCompany = destination['mode'] == 'TALLY';
    final migration = preview['initial_migration'] == true;
    final pinRequired = preview['pin_required'] == true;
    var switched = false;
    var recheck = false;
    _checksRefresh?.cancel();
    _confirming = true;

    Future<String?> submit(String? pin) async {
      if (!mounted) return null;
      if (scope == null ||
          scope != ApiClient.workspace ||
          ApiClient.commercialRefreshPending ||
          _preview != preview) {
        recheck = true;
        _switchNotice =
            'The active workspace changed. Review the current checks.';
        return null;
      }
      setState(() {
        _busy = true;
        _switching = true;
        _switchNotice = null;
      });
      var confirmed = false;
      try {
        try {
          await repos.tally.switchWorkspace(id, scope, confirmation, pin: pin);
          confirmed = true;
        } catch (error) {
          final failure = ApiClient.mapError(error);
          if (pinRequired &&
              (failure.statusCode == 403 || failure.statusCode == 429)) {
            return failure.message;
          }
          if (!failure.isNetwork &&
              failure.statusCode != 409 &&
              (failure.statusCode ?? 0) < 500) {
            _switchNotice =
                failure.data is List && (failure.data as List).isNotEmpty
                    ? (failure.data as List).first.toString()
                    : failure.message;
            recheck = true;
            return null;
          }
        }

        // A lost response can follow a successful commit. Reload the authorized
        // scope before allowing another submission.
        _workspaceNeedsRefresh = true;
        try {
          await SyncClient.instance.refreshAfterWorkspaceSwitch();
          switched = ApiClient.workspace
                      ?.startsWith('${scope.split(':').first}:dataset:$id@') ==
                  true &&
              !ApiClient.commercialRefreshPending;
          _workspaceNeedsRefresh = false;
          recheck = !switched;
          if (!switched) {
            _switchNotice =
                'The active company was refreshed. Review readiness before retrying.';
          }
        } catch (_) {
          _workspaceNeedsRefresh = true;
          _switchNotice = confirmed
              ? 'The switch was confirmed. Reload the active workspace to continue.'
              : 'The switch outcome could not be confirmed. Reload the active workspace before retrying.';
        }
        return null;
      } finally {
        if (mounted) setState(() => _switching = false);
        _finishWork();
      }
    }

    try {
      if (pinRequired) {
        await PinDialog.showSheet(context,
            title: 'Confirm company switch',
            subject: name,
            confirmLabel: 'Confirm switch',
            validityChanges: ApiClient.commercialReadRevision,
            isValid: () =>
                ApiClient.workspace == scope &&
                !ApiClient.commercialRefreshPending &&
                _preview == preview,
            onConfirm: submit);
      } else if (await confirmDialog(
        context,
        title: migration
            ? 'Archive StockFlow data and activate $name?'
            : tallyCompany
                ? 'Make $name active?'
                : 'Switch to $name?',
        message: migration
            ? 'Existing customers and orders will be kept in the StockFlow archive when the new workspace is activated. Items, stock and agents stay shared.'
            : 'Customers and orders stay with their financial workspace. Items, stock and agents are shared.',
        confirmLabel: migration
            ? 'Archive and activate'
            : tallyCompany
                ? 'Set as active'
                : 'Archive and switch',
      )) {
        await submit(null);
      }
    } finally {
      _confirming = false;
    }
    if (!mounted) return;
    if (switched) {
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      if (navigator.canPop()) navigator.pop(true);
      messenger.showSnackBar(SnackBar(content: Text('$name is now active.')));
      return;
    }
    if (recheck && _selectedId == id) {
      setState(() => _preview = null);
      _checkReadiness();
    } else {
      setState(() {});
      _scheduleCheck();
    }
  }

  Future<void> _refreshWorkspace() async {
    setState(() => _busy = true);
    try {
      await SyncClient.instance.refreshAfterWorkspaceSwitch();
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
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

  Future<void> _manageSwitch(
      int destination, String workspace, Map<String, dynamic> action) async {
    if (_busy || _confirming || ApiClient.workspace != workspace) return;
    _checksRefresh?.cancel();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repos.tally.manageWorkspaceSwitch(destination, workspace, action);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = ApiClient.mapError(error).message;
        });
      }
    } finally {
      if (mounted) {
        _busy = false;
        await _load(destination: destination, background: true);
      }
    }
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

  String? _requiredAction(Map review, {bool pinRequired = false}) {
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
      return pinRequired
          ? null
          : 'Contact your reviewer for activation approval.';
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
          if (row['mode'] == 'TALLY' && row['connection_removed'] != true) ...[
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
            if (selected)
              if (row['removable_connection_id'] case final int connection)
                _deleteCompanyAction(row, connection),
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
    if (selected != null && !_workspaceNeedsRefresh) {
      final row = datasets.firstWhere((row) => row['id'] == selected,
          orElse: () => const {});
      if (canSwitch &&
          row.isNotEmpty &&
          row['status'] != 'ACTIVE' &&
          row['connection_removed'] != true) {
        return _companyReview(row, preview);
      }
    }
    final companies = datasets
        .where((row) =>
            row['mode'] == 'TALLY' && row['connection_removed'] != true)
        .toList()
      ..sort((left, right) => (right['status'] == 'ACTIVE' ? 1 : 0)
          .compareTo(left['status'] == 'ACTIVE' ? 1 : 0));
    final archives = datasets.where((row) => row['mode'] != 'TALLY');
    final removedCompanies =
        datasets.where((row) => row['connection_removed'] == true);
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
          if (_error != null && datasets.isEmpty && CatalogueSync.ordersEnabled)
            if (SyncStore.instance.workspace case final String scope)
              ExpansionTile(title: const Text('Historical records'), children: [
                TallyFinancialArchive(key: ValueKey(scope), workspace: scope, ordersOnly: true),
              ]),
          if (_switchNotice != null && _workspaceNeedsRefresh)
            TallyErrorBox(_switchNotice!),
          if (_busy && _workspaces.isEmpty)
            const LoadingSkeleton(layout: LoadingSkeletonLayout.masters, inline: true)
          else if (_busy)
            const LinearProgressIndicator(),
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
              if (removedCompanies.isNotEmpty)
                ExpansionTile(
                    title: const Text('Removed Tally companies'),
                    children: [
                      for (final row in removedCompanies)
                        ListTile(
                          title: Text(tallyText(row['name'], 'Tally company')),
                          subtitle: const Text('Historical records'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _busy
                              ? null
                              : () => _load(destination: row['id'] as int),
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
          ],
        ],
      ),
    );
  }
}
