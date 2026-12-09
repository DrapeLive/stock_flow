import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/api/api_client.dart';
import '../../core/cache/app_cache.dart';
import '../../data/repositories.dart';

/// Tracks a durable request; submission is never reported as completion.
class TallySyncControl extends StatefulWidget {
  const TallySyncControl(
      {super.key, required this.connection, required this.onCompleted});
  final Map<String, dynamic> connection;
  final Future<void> Function() onCompleted;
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
  bool _sending = false, _checking = false, _waiting = false, _timedOut = false;
  String? _error;
  DateTime? _watchStarted;
  int _missedPolls = 0;
  bool _observed = false;
  bool get _active => const ['QUEUED', 'CLAIMED'].contains(_request?['status']);
  int? get _requestId {
    final id = _request?['id'];
    return id is int ? id : null;
  }

  @override
  void initState() {
    super.initState();
    _check();
    if (widget.connection['ledger_sync_enabled'] == true) {
      _idleTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        final state = WidgetsBinding.instance.lifecycleState;
        if (mounted &&
            _timer == null &&
            ModalRoute.of(context)?.isCurrent != false &&
            (state == null || state == AppLifecycleState.resumed)) {
          _check();
        }
      });
    }
  }

  @override
  void dispose() {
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
    setState(() {
      _sending = true;
      _error = null;
      _timedOut = false;
    });
    try {
      final request = await repos.tally.requestSync(connectionId: id);
      if (!mounted) return;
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
    if (_checking) return;
    final connectionId = widget.connection['id'];
    if (connectionId is! int || connectionId <= 0) return;
    _checking = true;
    try {
      final data = await repos.tally.syncRequests(connectionId: connectionId);
      if (!mounted || widget.connection['id'] != connectionId) return;
      final results = data['results'];
      if (results is! List) {
        _fail('The server returned an invalid sync status.');
        return;
      }
      final fleet = data['fleet'];
      setState(() =>
          _fleet = fleet is Map ? Map<String, dynamic>.from(fleet) : null);
      final id = widget.connection['ledger_sync_enabled'] == true && !_waiting
          ? null
          : _requestId;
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
          _fail('The sync request is no longer available. Request a new sync.');
        }
        return;
      }
      _missedPolls = 0;
      final current = row;
      final status = current['status'];
      if (status is! String ||
          !const ['QUEUED', 'CLAIMED', 'COMPLETED', 'FAILED']
              .contains(status)) {
        _fail('The server returned an unknown sync status.');
        return;
      }
      final wasWaiting = _waiting;
      final newPublication = widget.connection['ledger_sync_enabled'] == true &&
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
        if (status == 'FAILED') {
          _error = current['error_message']?.toString();
        }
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
      _fail(ApiClient.mapError(e).message);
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
        Text(status == 'COMPLETED'
            ? 'Sync completed'
            : status == 'FAILED'
                ? 'Sync failed'
                : status == 'CLAIMED'
                    ? 'Sync processing'
                    : 'Sync requested'),
      if (_active && !online)
        const Text(
            'Connector offline or not recently seen. The request is queued; start the Windows connector, then tap Refresh status.'),
      if (progress is Map)
        Text(
            'Ledgers: ${progress['received_ledgers']} / ${progress['total_ledgers']}'),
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
