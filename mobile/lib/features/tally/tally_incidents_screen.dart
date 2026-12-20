import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../shared/loading_skeleton.dart';
import 'tally_diagnostic_navigation.dart';
import 'tally_ui.dart';

class TallyIncidentsScreen extends StatefulWidget {
  const TallyIncidentsScreen(
      {super.key, this.incidentId, this.history = false});

  final String? incidentId;
  final bool history;

  @override
  State<TallyIncidentsScreen> createState() => _TallyIncidentsScreenState();
}

class _TallyIncidentsScreenState extends State<TallyIncidentsScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  String? _state;
  String? _severity;
  String? _feature;
  int _request = 0;
  int _page = 1;
  int _endpointPage = 1;

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_refresh);
    _load();
  }

  @override
  void didUpdateWidget(covariant TallyIncidentsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.incidentId != oldWidget.incidentId ||
        widget.history != oldWidget.history) {
      _refresh();
    }
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    _page = 1;
    _endpointPage = 1;
    _load();
  }

  Future<void> _load(
      {bool openCorrective = false, int? acknowledgeRevision}) async {
    final request = ++_request;
    final workspace = ApiClient.workspace;
    final roleRevision = ApiClient.commercialReadRevision.value;
    final company = int.tryParse(workspace?.split(':').first ?? '');
    setState(() {
      _data = null;
      _error = null;
    });
    if (workspace == null ||
        company == null ||
        company < 1 ||
        ApiClient.commercialRefreshPending ||
        (widget.incidentId != null && !isTallyIncidentId(widget.incidentId))) {
      setState(
          () => _error = 'Verify the active workspace to view this incident.');
      return;
    }
    bool current() =>
        mounted &&
        request == _request &&
        roleRevision == ApiClient.commercialReadRevision.value &&
        workspace == ApiClient.workspace &&
        !ApiClient.commercialRefreshPending;
    final id = widget.incidentId;
    try {
      if (id != null && acknowledgeRevision != null && !widget.history) {
        await ApiClient.dio.post<void>(
          '/api/tally/incidents/$id/acknowledgment/',
          queryParameters: {'company': company},
          data: {'revision': acknowledgeRevision},
          options: ApiClient.pinWorkspace(workspace),
        );
        if (!current()) return;
      }
      final result = await ApiClient.dio.get<Map<String, dynamic>>(
        id == null ? '/api/tally/incidents/' : '/api/tally/incidents/$id/',
        queryParameters: {
          'company': company,
          'page': _page,
          if (id != null && _endpointPage > 1) 'endpoint_page': _endpointPage,
          if (widget.history) 'history': 'true',
          if (_state != null && id == null) 'state': _state,
          if (_severity != null && id == null) 'severity': _severity,
          if (_feature != null && id == null) 'feature': _feature,
        },
        options: ApiClient.pinWorkspace(workspace),
      );
      if (!current()) return;
      final data = result.data!;
      final scope = data['workspace'] as Map;
      if ('${scope['company_id']}:${scope['workspace']}' != workspace ||
          (id != null && (data['incident'] as Map?)?['id'] != id)) {
        throw const FormatException();
      }
      setState(() => _data = data);
      if (openCorrective && id != null) {
        final finding = Map<String, dynamic>.from(data['finding'] as Map);
        final target = tallyDiagnosticDestination(finding);
        if (target != null && mounted) await context.push<void>(target);
      }
    } catch (error) {
      if (!current()) return;
      setState(() => _error = acknowledgeRevision != null
          ? ApiClient.mapError(error).message
          : 'This incident is unavailable in your authorized workspace.');
    }
  }

  Widget _filter(String label, String? value, List<String> choices,
          ValueChanged<String?> change) =>
      DropdownButton<String>(
        value: value ?? '',
        items: [
          DropdownMenuItem(value: '', child: Text(label)),
          for (final choice in choices)
            DropdownMenuItem(value: choice, child: Text(choice)),
        ],
        onChanged: (selected) {
          change(selected == '' ? null : selected);
          _refresh();
        },
      );

  String _delivery(Map row) {
    final stage = row['notice__stage'];
    final kind =
        stage == null ? 'Initial' : '$stage ${row['notice__sequence']}';
    return "$kind · ${row['channel']} · ${tallyDeliveryLabel(row)} · ${row['count']} endpoints"
        "${row['ambiguous'] == true ? ' · earlier outcome uncertain' : ''}";
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final incident = data?['incident'] as Map?;
    final finding = data?['finding'] as Map?;
    final evidence = finding?['evidence'] as Map?;
    final reference = evidence?['reference'] as Map? ?? const {};
    final outcomes = data?['endpoint_outcomes'] as Map?;
    final proof = data?['resolution'] as Map?;
    final acknowledgment = data?['acknowledgment'] as Map?;
    final rows = data?['results'] as List? ?? const [];
    return TallyPage(
      title: widget.incidentId == null ? 'Tally Incidents' : 'Incident',
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh incidents',
          onPressed: _refresh,
        ),
      ],
      body: _error != null
          ? Center(child: Text(_error!))
          : data == null
              ? const LoadingSkeleton(layout: LoadingSkeletonLayout.cards)
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (incident == null) ...[
                      Wrap(
                        spacing: 16,
                        children: [
                          _filter(
                              'All incident states',
                              _state,
                              const ['OPEN', 'RESOLVED', 'SUPERSEDED'],
                              (value) => _state = value),
                          _filter(
                              'All severities',
                              _severity,
                              const ['blocking', 'warning', 'info'],
                              (value) => _severity = value),
                          _filter(
                              'All features',
                              _feature,
                              const [
                                'connector',
                                'accounting',
                                'invoice',
                                'financial',
                                'fleet',
                                'switching'
                              ],
                              (value) => _feature = value),
                        ],
                      ),
                      TextButton(
                        onPressed: () => context.push(
                          widget.history
                              ? tallyIncidentsPath
                              : '$tallyIncidentsPath?history=true',
                        ),
                        child: Text(widget.history
                            ? 'Current incidents'
                            : 'Review incident history'),
                      ),
                      if (rows.isEmpty) const Text('No incidents found.'),
                      for (final row in rows.whereType<Map>())
                        ListTile(
                          title: Text('${row['reason']}'.replaceAll('_', ' ')),
                          subtitle: Text(
                              '${row['state']} · ${row['severity']} · ${row['entity_type']} ${row['entity_id']}'
                              "${row['acknowledged'] == true ? ' · acknowledged by you' : ''}"),
                          onTap: isTallyIncidentId(row['id'])
                              ? () => context.push(
                                  "$tallyIncidentsPath/${row['id']}${widget.history ? '?history=true' : ''}")
                              : null,
                        ),
                    ] else ...[
                      Text(finding?['problem']?.toString() ?? ''),
                      Text('${incident['state']} · ${incident['reason']}'),
                      Text(
                          '${incident['severity']} · ${incident['entity_type']} ${incident['entity_id']}'),
                      Text(
                          "Occurrence ${incident['occurrence']} · Revision ${incident['revision']}"),
                      if (finding?['operational_effect'] != null)
                        Text(
                            "Operational effect · ${finding?['operational_effect']}"),
                      Text('First detected · ${incident['first_detected_at']}'),
                      Text('Last observed · ${incident['last_observed_at']}'),
                      if (evidence != null)
                        Text(
                            "${incident['state'] == 'OPEN' && !widget.history ? 'Source evidence' : 'Original finding evidence'} · ${evidence['verification']} · ${evidence['as_of'] ?? 'Unknown date'}"),
                      for (final key in const [
                        'run_id',
                        'mapping_id',
                        'stock_master_id',
                        'job_id',
                        'audit_id',
                        'attempt_id',
                        'pause',
                        'observation_audit_id'
                      ])
                        if (reference[key] != null)
                          Text(
                              "${key.replaceAll('_', ' ')} · ${reference[key]}"),
                      if (finding?['source_assessment']
                          case final Map assessment)
                        Text(
                            "${assessment['problem']} · ${assessment['verification']}"),
                      if (proof != null) ...[
                        Text(proof['outcome'] == 'CLEARED'
                            ? "Positive resolution · ${proof['evaluated_at']}"
                            : 'Retained resolution record · current-source proof unavailable'),
                        if (proof['source'] case final Map source)
                          Text(source.entries
                              .where((entry) =>
                                  !entry.key.toString().contains('fingerprint'))
                              .map((entry) => '${entry.key}: ${entry.value}')
                              .join('\n')),
                        if (proof['settlement_audit_id'] != null)
                          Text(
                              "Authorized settlement audit ${proof['settlement_audit_id']}"),
                      ],
                      if (incident['historical'] == true || widget.history)
                        const Text('Historical review · read only'),
                      if (acknowledgment != null)
                        Text(
                            "Acknowledged by you · ${acknowledgment['acknowledged_at']}"),
                      if (data['can_acknowledge'] == true &&
                          acknowledgment == null &&
                          incident['revision'] is int)
                        TextButton(
                          onPressed: () => _load(
                              acknowledgeRevision: incident['revision'] as int),
                          child: const Text('Acknowledge this revision'),
                        ),
                      Text(finding?['guidance']?.toString() ?? ''),
                      if (finding != null &&
                          tallyDiagnosticDestination(
                                  Map<String, dynamic>.from(finding)) !=
                              null)
                        TextButton(
                          onPressed: () => _load(openCorrective: true),
                          child: const Text('Open corrective workflow'),
                        ),
                      for (final delivery
                          in (data['delivery_status'] as List).whereType<Map>())
                        Text(_delivery(delivery)),
                      if (outcomes != null &&
                          (outcomes['count'] as int? ?? 0) > 0)
                        ExpansionTile(
                          title: const Text('Individual endpoint outcomes'),
                          children: [
                            for (final row
                                in (outcomes['results'] as List? ?? const [])
                                    .whereType<Map>())
                              ListTile(
                                title: Text(
                                    "${row['channel']} · ${tallyDeliveryLabel(row)}"),
                                subtitle: Text(
                                    "${row['notice__stage'] ?? 'Initial'} · Attempts ${row['attempts']}"
                                    "${row['ambiguous'] == true ? ' · earlier outcome uncertain' : ''}"),
                              ),
                            Wrap(children: [
                              TextButton(
                                onPressed: outcomes['previous'] == null
                                    ? null
                                    : () {
                                        _endpointPage--;
                                        _load();
                                      },
                                child: const Text('Previous endpoints'),
                              ),
                              TextButton(
                                onPressed: outcomes['next'] == null
                                    ? null
                                    : () {
                                        _endpointPage++;
                                        _load();
                                      },
                                child: const Text('Next endpoints'),
                              ),
                            ]),
                          ],
                        ),
                      for (final notice
                          in (data['notices'] as List? ?? const [])
                              .whereType<Map>())
                        Text(
                            "${notice['stage']} ${notice['sequence']} · ${notice['state']} · ${notice['ready_at']}"),
                      for (final row in rows.whereType<Map>())
                        ListTile(
                          title: Text(
                              "Revision ${row['number']} · ${row['transition']}"),
                          subtitle: Text([
                            '${row['observed_at']}',
                            for (final delivery
                                in (row['delivery_status'] as List? ?? const [])
                                    .whereType<Map>())
                              _delivery(delivery),
                            if (row['acknowledgment'] case final Map previous)
                              "Acknowledged by you · ${previous['acknowledged_at']}",
                          ].join('\n')),
                        ),
                    ],
                    Row(
                      children: [
                        TextButton(
                          onPressed: data['previous'] == null
                              ? null
                              : () {
                                  _page--;
                                  _load();
                                },
                          child: const Text('Previous'),
                        ),
                        TextButton(
                          onPressed: data['next'] == null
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
                ),
    );
  }
}
