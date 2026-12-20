import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_diagnostic_navigation.dart';
import 'tally_ui.dart';

export 'tally_diagnostic_navigation.dart' show tallyDiagnosticDestination;

class TallyDiagnosticsScreen extends StatefulWidget {
  const TallyDiagnosticsScreen({super.key});

  @override
  State<TallyDiagnosticsScreen> createState() => _TallyDiagnosticsScreenState();
}

class _TallyDiagnosticsScreenState extends State<TallyDiagnosticsScreen> {
  Map<String, dynamic> _listing = {};
  Map<String, dynamic>? _detail;
  String? _severity;
  String? _feature;
  String? _error;
  int _page = 1;
  int _request = 0;
  bool _loading = true;

  final _signals = [
    ApiClient.commercialReadRevision,
    SyncSignals.instance.orders,
    SyncSignals.instance.customers,
    SyncSignals.instance.agents,
    SyncSignals.instance.financial,
  ];

  @override
  void initState() {
    super.initState();
    for (final signal in _signals) {
      signal.addListener(_invalidate);
    }
    _load();
  }

  @override
  void dispose() {
    for (final signal in _signals) {
      signal.removeListener(_invalidate);
    }
    super.dispose();
  }

  void _invalidate() {
    setState(() {
      _listing = {};
      _detail = null;
      _page = 1;
    });
    _load();
  }

  bool _current(int request, String workspace, int revision) =>
      mounted &&
      _request == request &&
      workspace == ApiClient.workspace &&
      revision == ApiClient.commercialReadRevision.value &&
      !ApiClient.commercialRefreshPending;

  Future<void> _load({Map<String, dynamic>? finding, bool open = false}) async {
    final request = ++_request;
    final workspace = ApiClient.workspace;
    final revision = ApiClient.commercialReadRevision.value;
    final company = int.tryParse(workspace?.split(':').first ?? '');
    setState(() {
      _loading = true;
      _error = null;
    });
    if (workspace == null ||
        company == null ||
        company <= 0 ||
        ApiClient.commercialRefreshPending) {
      setState(() {
        _loading = false;
        _error = 'Reconnect to the current workspace to view diagnostics.';
      });
      return;
    }
    try {
      final id = finding?['id'];
      if (finding != null &&
          (id is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(id))) {
        throw const FormatException('The current finding is unavailable.');
      }
      final result = await ApiClient.dio.get<Map<String, dynamic>>(
        finding == null
            ? '/api/tally/diagnostics/'
            : '/api/tally/diagnostics/$id/',
        queryParameters: finding == null
            ? {
                'company': company,
                'page': _page,
                'overview': 'true',
                if (_severity != null) 'severity': _severity,
                if (_feature != null) 'feature': _feature,
              }
            : {
                'company': company,
                'entity_type': finding['entity_type'],
                'entity_id': finding['entity_id'],
                'feature': finding['feature'],
              },
        options: ApiClient.pinWorkspace(workspace),
      );
      if (!_current(request, workspace, revision)) return;
      final body = result.data!;
      final scope = body['workspace'] as Map;
      if ('${scope['company_id']}:${scope['workspace']}' != workspace) {
        throw const FormatException('The commercial workspace changed.');
      }
      if (finding == null) {
        setState(() => _listing = body);
      } else {
        final detail = Map<String, dynamic>.from(body['finding'] as Map);
        if (detail['id'] != id) {
          throw const FormatException('The current finding changed.');
        }
        setState(() => _detail = detail);
        if (open) {
          final path = tallyDiagnosticDestination(detail);
          if (path != null && mounted) {
            await context.push<void>(path);
            if (mounted) _invalidate();
          }
        }
      }
    } catch (error) {
      if (!_current(request, workspace, revision)) return;
      setState(() {
        if (finding != null) _detail = null;
        _error = error is FormatException
            ? error.message
            : ApiClient.mapError(error).message;
      });
    } finally {
      if (mounted && _request == request) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final finding = _detail;
    return TallyPage(
      title: finding == null ? 'Diagnostics' : 'Diagnostic Details',
      leading: finding == null
          ? null
          : BackButton(onPressed: () => setState(() => _detail = null)),
      actions: [
        if (finding == null)
          TextButton(
            onPressed: () => context.push(tallyIncidentsPath),
            child: const Text('Incidents'),
          ),
        IconButton(
          tooltip: 'Refresh diagnostics',
          onPressed: _loading ? null : _invalidate,
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: _loading
          ? const LoadingSkeleton(layout: LoadingSkeletonLayout.settings)
          : _error != null
              ? Center(child: Text(_error!, textAlign: TextAlign.center))
              : finding == null
                  ? _buildList()
                  : _buildDetail(finding),
    );
  }

  Widget _buildList() {
    final results = (_listing['results'] as List? ?? const []);
    final summary = _listing['summary'] as Map? ?? const {};
    final coverage = _listing['coverage'] as Map? ?? const {};
    final truncated = coverage['truncated_entity_types'] as List? ?? const [];
    final schedule = _listing['scheduling'] as Map?;
    final master = schedule?['master'] as Map?;
    final health = _listing['integration_health'] as Map?;
    final incidents = health?['incident_totals'] as Map?;
    final discovery = health?['discovery'] as Map?;
    final deliveries = health?['delivery_totals'] as Map?;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (health != null) ...[
          Text('Persistent incidents',
              style: Theme.of(context).textTheme.titleLarge),
          Text(
              '${incidents?['blocking'] ?? 0} blocking · ${incidents?['warning'] ?? 0} warnings · ${incidents?['info'] ?? 0} informational'),
          Text(
              '${incidents?['unacknowledged_open'] ?? 0} awaiting your acknowledgment · ${incidents?['acknowledged_open'] ?? 0} acknowledged and open'),
          Text(
              '${incidents?['resolved'] ?? 0} resolved · ${incidents?['superseded_history'] ?? 0} superseded in history'),
          if (incidents?['unacknowledged_open'] == 0 &&
              incidents?['acknowledged_open'] == 0)
            const Text(
                'No open incidents. Source evidence may still be unavailable.'),
          Text(
              'Notification service · ${deliveries?['outstanding'] ?? 0} awaiting outcome · ${deliveries?['failures'] ?? 0} failed · ${deliveries?['uncertain'] ?? 0} uncertain'),
          if ((deliveries?['failures'] as int? ?? 0) > 0)
            const Text(
                'Review failed endpoints and authorization in the incident detail.'),
          Text('Incident processing · ${health['processing']}'),
          Text('Reminder and escalation policy · ${health['notice_policy']}'),
          Text('Pending evaluation work · ${discovery?['pending'] ?? 0}'),
          Text(discovery?['last_complete'] == null
              ? 'Discovery incomplete'
              : "Last completed traversal · ${discovery?['last_complete']}"),
          if (discovery?['lane'] != null)
            Text("Traversal lane · ${discovery?['lane']}"),
          if (discovery?['last_evaluation'] != null)
            Text("Latest evaluation · ${discovery?['last_evaluation']}"),
          if (discovery?['last_failure_at'] != null)
            Text("Last failed evaluation · ${discovery?['last_failure_at']}"),
          if ((discovery?['unavailable_lanes'] as List?)?.isNotEmpty == true)
            Text(
                "Unavailable or partial evidence · ${(discovery!['unavailable_lanes'] as List).join(', ')}"),
        ],
        Text('Live diagnostic sample',
            style: Theme.of(context).textTheme.titleLarge),
        Text(
            '${summary['blocking'] ?? 0} blocking · ${summary['warning'] ?? 0} warnings · ${summary['info'] ?? 0} informational'),
        if (truncated.isNotEmpty)
          const Text('This summary covers a limited set of current records.'),
        if (schedule != null) ...[
          Text(
              'Connector enrollment · ${schedule['enrollment'] ?? 'Unavailable'}'),
          Text(
              'Last authorized contact · ${schedule['last_authorized_contact'] ?? 'Unknown'}'),
          Text(
              'Last master attempt · ${master?['last_attempt'] ?? 'Unavailable'}'),
          Text(
              'Last verified master publication · ${schedule['last_verified_master_publication'] ?? 'Unavailable'}'),
          Text(
              'Next eligible refresh · ${master?['next_due_at'] ?? 'Unavailable'}'),
          Text("Refresh state · ${master?['request_state'] ?? 'Unavailable'}"),
          for (final line
              in (schedule['synchronization_status'] as List? ?? const [])
                  .whereType<String>())
            Text(line),
          if (master?['blocked_reason'] != null || master?['failure'] != null)
            Text(
                "Refresh issue · ${master?['blocked_reason'] ?? master?['failure']}"),
          if (master?['retry_count'] != null)
            Text("Retry count · ${master?['retry_count']}"),
        ],
        Wrap(
          spacing: 20,
          children: [
            _filter(
                'Severity', _severity, const ['blocking', 'warning', 'info'],
                (value) {
              _severity = value;
            }),
            _filter('Feature', _feature, const [
              'connector',
              'accounting',
              'invoice',
              'financial',
              'fleet',
              'switching'
            ], (value) {
              _feature = value;
            }),
          ],
        ),
        if (results.isEmpty)
          const Text('No evaluated findings in this selection.'),
        for (final row in results.whereType<Map>())
          ListTile(
            title: Text(row['problem'].toString()),
            subtitle: Text(
                '${row['severity']} · ${row['entity_type']} ${row['entity_id']}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _load(finding: Map<String, dynamic>.from(row)),
          ),
        if (_listing['previous'] != null || _listing['next'] != null)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: _listing['previous'] == null
                    ? null
                    : () {
                        _page--;
                        _load();
                      },
                child: const Text('Previous'),
              ),
              TextButton(
                onPressed: _listing['next'] == null
                    ? null
                    : () {
                        _page++;
                        _load();
                      },
                child: const Text('Next'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _filter(String label, String? value, List<String> options,
      ValueChanged<String?> change) {
    return DropdownButton<String>(
      value: value ?? '',
      items: [
        DropdownMenuItem(value: '', child: Text('All ${label.toLowerCase()}')),
        for (final option in options)
          DropdownMenuItem(value: option, child: Text(option)),
      ],
      onChanged: (option) {
        change(option == '' ? null : option);
        _page = 1;
        _load();
      },
    );
  }

  Widget _buildDetail(Map<String, dynamic> finding) {
    final evidence = finding['evidence'] as Map? ?? const {};
    final reference = evidence['reference'] as Map? ?? const {};
    final assessment = finding['source_assessment'] as Map?;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(finding['problem'].toString(),
            style: Theme.of(context).textTheme.titleLarge),
        Text(
            '${finding['severity']} · ${finding['entity_type']} ${finding['entity_id']}'),
        if (finding['operational_effect'] case final String effect)
          Text('Affected operation · ${effect.replaceAll('_', ' ')}'),
        const SizedBox(height: 16),
        Text(finding['guidance'].toString()),
        const SizedBox(height: 16),
        Text('Evidence · ${evidence['verification'] ?? 'Unavailable'}'),
        Text('As of · ${evidence['as_of'] ?? 'Unknown'}'),
        Text('Freshness · ${evidence['freshness'] ?? 'Unknown'}'),
        if (assessment != null) ...[
          Text(assessment['problem'].toString()),
          Text('Review evidence · ${assessment['verification']}'),
        ],
        for (final key in const [
          'run_id',
          'job_id',
          'audit_id',
          'observation_audit_id',
          'correction_audit_id',
          'attempt_id',
          'pause',
          'mapping_id'
        ])
          if (reference[key] != null)
            Text('${key.replaceAll('_', ' ')} · ${reference[key]}'),
        if (tallyDiagnosticDestination(finding) != null)
          TextButton(
            onPressed: () => _load(finding: finding, open: true),
            child: const Text('Open corrective workflow'),
          ),
      ],
    );
  }
}
