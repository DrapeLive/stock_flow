import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/cache/app_cache.dart';
import '../../core/sync/sync_signals.dart';
import '../../data/repositories.dart';
import 'tally_ui.dart';

/// Tracks a durable request; submission is never reported as completion.
class TallySyncControl extends StatefulWidget {
  const TallySyncControl(
      {super.key,
      required this.connection,
      required this.onCompleted,
      this.compact = false,
      this.onDetails});
  final Map<String, dynamic> connection;
  final Future<void> Function() onCompleted;
  final bool compact;
  final VoidCallback? onDetails;
  @override
  State<TallySyncControl> createState() => _TallySyncControlState();
}

class _TallySyncControlState extends State<TallySyncControl> {
  static const _pollInterval = Duration(seconds: 3);
  static const _maxWait = Duration(minutes: 10);

  Timer? _timer;
  Timer? _idleTimer;
  Map<String, dynamic>? _request;
  Map<String, dynamic>? _fleet;
  bool _financialRefreshHeld = false;
  bool _sending = false, _checking = false, _waiting = false, _timedOut = false;
  String? _error;
  DateTime? _watchStarted;
  int _missedPolls = 0;
  int _submission = 0;
  String? _blockedReason;
  bool _observed = false;
  bool get _trackLatest =>
      widget.compact || widget.connection['ledger_sync_enabled'] == true;
  bool get _active => const ['QUEUED', 'CLAIMED'].contains(_request?['status']);
  int? get _requestId {
    final id = _request?['id'];
    return id is int ? id : null;
  }

  @override
  void initState() {
    super.initState();
    _check();
    SyncSignals.instance.tallyStatus.addListener(_check);
    _idleTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        final state = WidgetsBinding.instance.lifecycleState;
        if (mounted &&
            _timer == null && (_trackLatest || _waiting) &&
            ModalRoute.of(context)?.isCurrent != false &&
            (state == null || state == AppLifecycleState.resumed)) {
          _check();
        }
    });
  }

  @override
  void dispose() {
    SyncSignals.instance.tallyStatus.removeListener(_check);
    _idleTimer?.cancel();
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TallySyncControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.connection['id'] != widget.connection['id']) {
      _stop();
      _request = null;
      _observed = false;
      _fleet = null;
      _financialRefreshHeld = false;
      _waiting = false;
      _timedOut = false;
      _error = null;
      _watchStarted = null;
      _missedPolls = 0;
      _check();
    }
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _watch() {
    _timer ??= Timer.periodic(_pollInterval, (_) => _check());
  }

  void _fail(String message) {
    _stop();
    if (!mounted) return;
    setState(() {
      _error = message;
      _waiting = false;
    });
  }

  Future<void> _submit() async {
    if (_sending || _active || _fleet?['pause'] != null) return;
    final id = widget.connection['id'];
    if (id is! int || id <= 0 || widget.connection['is_enabled'] == false) {
      setState(() => _error = 'Select an enabled Tally company first.');
      return;
    }
    final revision = ApiClient.commercialReadRevision.value;
    _submission++;
    setState(() {
      _sending = true;
      _error = null;
      _timedOut = false;
    });
    try {
      final request = await repos.tally.requestSync(connectionId: id, workspace: ApiClient.workspace);
      if (!mounted || widget.connection['id'] != id ||
          revision != ApiClient.commercialReadRevision.value) return;
      if (request['id'] is! int) {
        setState(() => _error = 'The server returned an invalid sync request.');
        return;
      }
      setState(() {
        _request = request;
        _waiting = true;
        _watchStarted = DateTime.now();
        _missedPolls = 0;
      });
      // A queued request is durable server-side; polling an absent connector
      // just spams the API. The next manual refresh resumes tracking.
      if (request['connector_online'] == false) {
        _stop();
      } else {
        _watch();
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiClient.mapError(e).message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _refresh() async {
    _watchStarted = DateTime.now();
    if (mounted) setState(() => _timedOut = false);
    await _check();
  }

  Future<void> _check() async {
    if (_checking || _sending) return;
    final connectionId = widget.connection['id'];
    if (connectionId is! int || connectionId <= 0) return;
    _checking = true;
    final submission = _submission;
    final revision = ApiClient.commercialReadRevision.value;
    try {
      final data = await repos.tally.syncRequests(connectionId: connectionId,
          workspace: ApiClient.workspace, requestId: _waiting ? _requestId : null);
      if (!mounted || widget.connection['id'] != connectionId ||
          submission != _submission || revision != ApiClient.commercialReadRevision.value) return;
      final results = data['results'];
      if (results is! List) {
        _fail('The server returned an invalid sync status.');
        return;
      }
      final fleet = data['fleet'];
      final components = data['components'];
      final schedule = data['scheduling'];
      setState(() {
        _fleet = fleet is Map ? Map<String, dynamic>.from(fleet) : null;
        _blockedReason = schedule is Map && schedule['request_state'] == 'BLOCKED'
            ? schedule['action']?.toString() : null;
        _financialRefreshHeld = components is Map &&
            ['voucher_history', 'ledger_balance', 'outstanding'].every((key) =>
                components[key] is Map &&
                components[key]['automatic'] == false);
      });
      final id = _trackLatest && !_waiting ? null : _requestId;
      final previouslyObserved = _observed;
      _observed = true;
      Map<String, dynamic>? row;
      for (final raw in results) {
        if (raw is! Map) continue;
        if (id == null || raw['id'] == id) {
          row = Map<String, dynamic>.from(raw);
          break;
        }
      }
      if (row == null) {
        if (id == null) return;
        _missedPolls++;
        if (_missedPolls >= 3) {
          _request = null;
          _fail('The sync request is no longer available. Request a new sync.');
        }
        return;
      }
      _missedPolls = 0;
      final current = row;
      final status = current['status'];
      if (status is! String ||
          !const ['QUEUED', 'CLAIMED', 'COMPLETED', 'FAILED', 'CANCELLED']
              .contains(status)) {
        _fail('The server returned an unknown sync status.');
        return;
      }
      final wasWaiting = _waiting;
      final newPublication = _trackLatest &&
          previouslyObserved &&
          status == 'COMPLETED' &&
          current['id'] != _requestId;
      if (id == null) {
        _watchStarted =
            DateTime.tryParse(current['requested_at']?.toString() ?? '') ??
                DateTime.now();
      }
      setState(() {
        _request = current;
        _waiting = status == 'QUEUED' || status == 'CLAIMED';
        _error = status == 'FAILED' && current['verification_pending'] != true
            ? current['error_message']?.toString()
            : null;
      });
      if (_waiting) {
        final started = _watchStarted ?? DateTime.now();
        if (current['connector_online'] == false) {
          _stop();
        } else if (DateTime.now().difference(started) > _maxWait) {
          _stop();
          setState(() => _timedOut = true);
        } else {
          _watch();
        }
      } else {
        _stop();
        if (status == 'COMPLETED' && (wasWaiting || newPublication)) {
          await AppCache.invalidate('customers');
          if (mounted) await widget.onCompleted();
        }
      }
    } catch (e) {
      if (!mounted || submission != _submission ||
          revision != ApiClient.commercialReadRevision.value) return;
      if (_active) {
        setState(() => _error = 'Could not check sync status. The existing request will be checked again.');
        _stop();
      } else {
        _fail(ApiClient.mapError(e).message);
      }
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _request?['status'];
    final progress = _request?['progress'];
    final online = _request?['connector_online'] == true;
    final paused = _fleet?['pause'] != null;
    final guidance = _fleet?['guidance'];
    final verificationPending = _request?['verification_pending'] == true;
    if (widget.compact) {
      final received =
          progress is Map ? tallyInt(progress['received_ledgers']) : 0;
      final total = progress is Map ? tallyInt(progress['total_ledgers']) : 0;
      final lastSync = _request?['last_successful_sync_at'] ??
          widget.connection['last_successful_sync_at'];
      final summary = TallySyncSummary(
        lastSync: lastSync,
        status: paused
            ? 'Sync paused'
            : verificationPending
                ? 'Ledger verification in progress'
                : switch (status) {
                    'QUEUED' => online
                        ? 'Sync requested'
                        : 'Waiting for Windows connector',
                    'CLAIMED' => 'Sync in progress',
                    'FAILED' => 'Sync failed',
                    'CANCELLED' => 'Sync cancelled',
                    'COMPLETED' when _financialRefreshHeld =>
                      'Master sync completed',
                    'COMPLETED' => 'Sync completed',
                    _ => null,
                  },
      );
      final button = FilledButton.icon(
        style: widget.onDetails == null
            ? null
            : FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12))),
        onPressed: _sending ||
                _active ||
                paused ||
                widget.connection['is_enabled'] == false
            ? null
            : _submit,
        icon: const Icon(Icons.sync),
        label: Text(_sending ? 'Requesting sync…' : 'Sync Now'),
      );
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LayoutBuilder(builder: (context, constraints) {
          if (widget.onDetails == null &&
              constraints.maxWidth >= 280 &&
              MediaQuery.textScalerOf(context).scale(16) <= 18) {
            return Row(children: [
              Expanded(child: summary),
              const SizedBox(width: 12),
              button,
            ]);
          }
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                summary,
                const SizedBox(height: 12),
                button,
              ]);
        }),
        if (status == 'CLAIMED' && total > 0) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: (received / total).clamp(0.0, 1.0).toDouble(),
            semanticsLabel: 'Ledger upload progress',
          ),
          const SizedBox(height: 4),
          Text('Ledgers: ${tallyCount(received)} / ${tallyCount(total)}'),
        ],
        if (_error?.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        if (verificationPending && !paused)
          const Text('The next refresh continues verification.'),
        if (_active && _blockedReason != null) Text(_blockedReason!),
        if (_timedOut) const Text('Still waiting for the existing sync request.'),
        if (widget.onDetails != null)
          TextButton(
              onPressed: widget.onDetails,
              child: const Text('View sync details ›')),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
                onPressed: _sending || _active || paused ? null : _submit,
                icon: const Icon(Icons.sync),
                label: Text(_sending ? 'Requesting sync?' : 'Sync Now')),
            TextButton(
                onPressed: _refresh, child: const Text('Refresh status')),
          ]),
      if (paused)
        Text(_fleet?['state'] == 'DRAINED'
            ? 'Server pause. The fleet has acknowledged drain.'
            : 'Server pause. Fleet drain is blocked.'),
      if (paused && guidance is List)
        for (final message in guidance.whereType<String>()) Text(message),
      if (_request != null)
        Text(verificationPending
            ? 'Ledger verification continues on the next refresh'
            : switch (status) {
                'COMPLETED' when _financialRefreshHeld =>
                  'Master sync completed',
                'COMPLETED' => 'Sync completed',
                'FAILED' => 'Sync failed',
                'CLAIMED' => 'Sync processing',
                'CANCELLED' => 'Sync cancelled',
                _ => 'Sync requested',
              }),
      if (_active && !online)
        const Text(
            'Connector offline or not recently seen. The request is queued; start the Windows connector, then tap Refresh status.'),
      if (progress is Map)
        Text(
            'Ledgers: ${progress['received_ledgers']} / ${progress['total_ledgers']}'),
      if (_active && _blockedReason != null) Text(_blockedReason!),
      if (_timedOut)
        const Text(
            'Still waiting after 10 minutes. The request remains queued; refresh status to check again.'),
      if (_error?.isNotEmpty == true)
        Text(_error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
      Text(
          'Last successful sync: ${_request?['last_successful_sync_at'] ?? widget.connection['last_successful_sync_at'] ?? 'Never'}'),
      if (widget.connection['last_error']?.toString().isNotEmpty == true)
        Text(widget.connection['last_error'].toString()),
    ]);
  }
}

class TallySyncSummary extends StatelessWidget {
  const TallySyncSummary(
      {super.key, this.lastSync, this.status, this.ledger = false});

  final Object? lastSync;
  final String? status;
  final bool ledger;

  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(lastSync?.toString() ?? '');
    final completed = date != null && status == null;
    final color = completed
        ? const Color(0xFF238024)
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(children: [
      Icon(completed ? Icons.check_circle : Icons.sync, color: color, size: 30),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              status ??
                  (completed
                      ? (ledger ? 'Ledger sync completed' : 'Sync completed')
                      : 'No sync recorded'),
              style: TextStyle(
                  color: color, fontWeight: FontWeight.w800, fontSize: 16)),
          if (date != null) Text('Last synced: ${tallyDate(lastSync)}'),
        ]),
      ),
    ]);
  }
}
