import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_client.dart';
import '../../data/repositories.dart';
import '../../shared/widgets.dart';
import 'tally_ui.dart';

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
    'SYNC_IN_PROGRESS': 'Wait for the pending Tally sync to finish.',
    'COMMERCIAL_MAINTENANCE': 'The workspace is paused for maintenance.',
    'DESTINATION_CUSTOMER_REVIEW_REQUIRED':
        'Review the destination customer ledger links before switching.',
    'DESTINATION_NOT_READY': 'This workspace is still being prepared.',
    'SELECT_ANOTHER_WORKSPACE': 'Select a different workspace.',
  };

  Map<String, dynamic> _workspaces = {};
  Map<String, dynamic>? _preview;
  String? _error;
  bool _busy = false;
  bool _workspaceNeedsRefresh = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({int? destination}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
    });
    try {
      final result = await repos.tally.workspaces(datasetId: destination);
      if (!mounted) return;
      setState(() {
        if (destination == null) {
          _workspaces = result;
        } else {
          _preview = result;
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = ApiClient.mapError(error).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _switch(int destination, String name, String confirmation,
      bool initialMigration) async {
    final accepted = await confirmDialog(
      context,
      title: initialMigration
          ? 'Migrate data and activate $name?'
          : 'Switch to $name?',
      message: 'Customers and orders in your current workspace will move out '
          'of the active view. You can choose that workspace again here. '
          'Items, stock and agents are shared.',
      confirmLabel:
          initialMigration ? 'Archive and activate' : 'Archive and switch',
    );
    if (!accepted || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repos.tally.switchWorkspace(destination, confirmation);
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
        _preview = null;
        _error = _workspaceNeedsRefresh
            ? 'Reload the active workspace to confirm where you are working.'
            : mapped.message;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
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
          _busy = false;
          _error = 'Could not reload the active workspace. Try again.';
        });
      }
    }
  }

  Widget _buildPreview(Map<String, dynamic> preview) {
    final destination = preview['destination'] as Map;
    final name = destination['name'] as String;
    final source = preview['current'] as Map;
    final archive = preview['archive'] as Map;
    final blockers = preview['blockers'] as List;
    final confirmation = preview['confirmation'];
    final initialMigration = preview['initial_migration'] == true;
    return TallyCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TallySectionTitle('Switch to $name'),
          TallyDetailRow('Current workspace', '${source['name']}'),
          TallyDetailRow('Customers to archive', '${archive['customers']}'),
          TallyDetailRow('Orders to archive', '${archive['orders']}'),
          TallyDetailRow('Open orders and drafts', '${archive['open_orders']}'),
          TallyDetailRow(
              'Customers in $name', '${preview['destination_customers']}'),
          const Text('Items, stock and agents are shared across workspaces.'),
          if (blockers.isNotEmpty) ...[
            const SizedBox(height: 12),
            const TallySectionTitle('Before switching'),
            for (final blocker in blockers)
              Text(_messages[blocker['code']] ??
                  tallyText(blocker['code'], 'Workspace review required')
                      .replaceAll('_', ' ')),
          ],
          if (confirmation is String && blockers.isEmpty) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _switch(destination['id'] as int, name, confirmation,
                      initialMigration),
              child: Text(initialMigration
                  ? 'Review data migration'
                  : 'Review and confirm'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final datasets = _workspaces['datasets'] as List? ?? const [];
    final workspace = _workspaces['workspace'] as Map?;
    final preview = _preview;
    return TallyPage(
      title: 'Company workspaces',
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _busy || _workspaceNeedsRefresh ? null : () => _load(),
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
            if (workspace?['workspace'] == 'legacy')
              const ListTile(
                title: Text('Existing StockFlow data'),
                subtitle: Text('Active workspace'),
              ),
            for (final row in datasets)
              ListTile(
                title: Text(tallyText(row['name'], 'Company workspace')),
                subtitle: Text(switch (row['status']) {
                  'ACTIVE' => 'Active workspace',
                  'ARCHIVED' => 'Archived workspace',
                  _ => 'Preparing',
                }),
                trailing: row['status'] == 'ACTIVE'
                    ? null
                    : const Icon(Icons.chevron_right),
                onTap: _busy || row['status'] == 'ACTIVE'
                    ? null
                    : () => _load(destination: row['id'] as int),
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
