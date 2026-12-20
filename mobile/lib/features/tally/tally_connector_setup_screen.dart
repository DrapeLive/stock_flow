import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories.dart';
import 'tally_ui.dart';

const tallyConnectorSetupPath = '/admin/profile/tally/connect-device';

class TallyConnectorSetupScreen extends StatefulWidget {
  const TallyConnectorSetupScreen({super.key});

  @override
  State<TallyConnectorSetupScreen> createState() =>
      _TallyConnectorSetupScreenState();
}

class _TallyConnectorSetupScreenState extends State<TallyConnectorSetupScreen> {
  static final _deviceId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  final _device = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _code;
  DateTime? _expiresAt;
  Timer? _expiryTimer;
  List<Map> _devices = [];
  bool _loadingDevices = false;
  bool? _pairingExpanded;
  String? _deviceError;

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_reset);
    SyncSignals.instance.tallyStatus.addListener(_loadDevices);
    unawaited(_loadDevices());
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_reset);
    SyncSignals.instance.tallyStatus.removeListener(_loadDevices);
    _expiryTimer?.cancel();
    _device.dispose();
    super.dispose();
  }

  void _clearCode() {
    _expiryTimer?.cancel();
    _code = null;
    _expiresAt = null;
  }

  void _reset() {
    setState(() {
      _device.clear();
      _clearCode();
      _busy = false;
      _error = null;
      _devices = [];
      _deviceError = null;
      _loadingDevices = false;
    });
    unawaited(_loadDevices());
  }

  Future<void> _loadDevices() async {
    final workspace = ApiClient.workspace;
    if (_loadingDevices ||
        workspace == null ||
        ApiClient.commercialRefreshPending) {
      return;
    }
    final revision = ApiClient.commercialReadRevision.value;
    setState(() => _loadingDevices = true);
    try {
      final devices = await repos.tally.connectedTallyDevices(workspace);
      if (_current(revision)) {
        setState(() {
          _devices = devices;
          _deviceError = null;
        });
      }
    } catch (_) {
      if (_current(revision)) {
        setState(() {
          _devices = [];
          _deviceError = 'Could not check connected devices.';
        });
      }
    } finally {
      if (_current(revision)) setState(() => _loadingDevices = false);
    }
  }

  void _edit() => setState(() {
        _clearCode();
        _error = null;
      });

  bool _current(int revision) =>
      mounted && revision == ApiClient.commercialReadRevision.value;

  Future<void> _pasteDeviceId() async {
    final revision = ApiClient.commercialReadRevision.value;
    try {
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
      if (!_current(revision) || _busy) return;
      if (clipboard?.text?.trim() case final String text when text.isNotEmpty) {
        _device.text = text;
        _edit();
        return;
      }
    } on PlatformException {
      if (!_current(revision) || _busy) return;
    }
    setState(() => _error = 'Copy the device ID to this phone, or type it in.');
  }

  Future<void> _createCode() async {
    if (_busy) return;
    final workspace = ApiClient.workspace;
    final companyId = int.tryParse(workspace?.split(':').first ?? '');
    if (workspace == null ||
        companyId == null ||
        companyId <= 0 ||
        ApiClient.commercialRefreshPending) {
      return;
    }
    final device = _device.text.trim();
    if (!_deviceId.hasMatch(device) ||
        device == '00000000-0000-0000-0000-000000000000') {
      setState(() => _error = 'Enter the device ID shown in Windows Setup.');
      return;
    }
    FocusScope.of(context).unfocus();
    final revision = ApiClient.commercialReadRevision.value;
    setState(() {
      _busy = true;
      _error = null;
      _clearCode();
    });
    try {
      final result = await repos.tally.createDevicePairingCode(
        workspace: workspace,
        companyId: companyId,
        deviceId: device,
      );
      if (!_current(revision)) return;
      final code = result['code'];
      final expiresAt =
          DateTime.tryParse(result['expires_at']?.toString() ?? '');
      final remaining = expiresAt?.difference(DateTime.now());
      if (code is! String ||
          code.isEmpty ||
          remaining == null ||
          remaining <= Duration.zero) {
        setState(
            () => _error = 'No current pairing code was received. Try again.');
        return;
      }
      setState(() {
        _code = code;
        _expiresAt = expiresAt;
      });
      _expiryTimer = Timer(remaining, _expire);
    } catch (e) {
      if (_current(revision)) {
        setState(() => _error = ApiClient.mapError(e).message);
      }
    } finally {
      if (_current(revision)) setState(() => _busy = false);
    }
  }

  void _expire() => setState(() {
        _clearCode();
        _error = 'The pairing code expired. Create a new code if needed.';
      });

  Future<void> _copyCode() async {
    final code = _code;
    if (code == null) return;
    if (!_expiresAt!.isAfter(DateTime.now())) {
      _expire();
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (!mounted || _code != code) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Pairing code copied. Paste it in Windows Setup.')),
      );
    } on PlatformException {
      if (mounted && _code == code) {
        setState(() => _error = 'Select the pairing code text to copy it.');
      }
    }
  }

  Future<void> _copyDevice(String device) async {
    final revision = ApiClient.commercialReadRevision.value;
    try {
      await Clipboard.setData(ClipboardData(text: device));
      if (mounted && _current(revision)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Device ID copied.')),
        );
      }
    } on PlatformException {
      if (mounted && _current(revision)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not copy the device ID.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready =
        ApiClient.workspace != null && !ApiClient.commercialRefreshPending;
    final expanded = _pairingExpanded ?? (!_loadingDevices && _devices.isEmpty);
    return TallyPage(
      title: 'Connect Windows connector',
      backgroundColor: AppColors.scaffold,
      leading: BackButton(onPressed: () {
        final router = GoRouter.maybeOf(context);
        if (router != null && !router.canPop()) {
          router.go('/admin/profile/tally');
        } else {
          Navigator.maybePop(context);
        }
      }),
      body: RefreshIndicator(
        onRefresh: _loadDevices,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(12),
          children: [
            if (_loadingDevices && _devices.isEmpty)
              const LinearProgressIndicator(),
            if (_deviceError != null)
              ListTile(
                title: Text(_deviceError!),
                trailing: TextButton(
                    onPressed: _loadDevices, child: const Text('Retry')),
              ),
            for (final device in _devices) ...[
              _connectedDevice(device),
              const SizedBox(height: 12),
            ],
            _windowsSignIn(),
            const SizedBox(height: 12),
            TallyCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    expanded: expanded,
                    child: ListTile(
                      minVerticalPadding: 12,
                      leading: const TallyHubIcon(Icons.link, size: 36),
                      title: const Text('Use a pairing code',
                          style: TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: const Text('Alternative connection method'),
                      trailing: Icon(
                          expanded ? Icons.expand_less : Icons.expand_more,
                          color: AppColors.primary),
                      onTap: () => setState(() => _pairingExpanded = !expanded),
                    ),
                  ),
                  if (expanded) _pairingForm(ready),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _windowsSignIn() => TallyCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const TallyHubIcon(Icons.desktop_windows_outlined),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Sign in on Windows', style: _heading(context)),
                    const SizedBox(height: 4),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFEFE0),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Text('Recommended',
                            style: TextStyle(color: Color(0xFF9C3500))),
                      ),
                    ),
                  ],
                )),
              ],
            ),
            const SizedBox(height: 16),
            const _SetupStep(1, 'Open Tally Connector',
                'On the PC running Tally, open Setup.'),
            const _SetupStep(2, 'Sign in',
                'Use your StockFlow administrator email and password.'),
            const _SetupStep(3, 'Confirm your company',
                'Select your Tally company and complete setup on Windows.',
                last: true),
          ],
        ),
      );

  Widget _connectedDevice(Map device) {
    final id = tallyText(device['device_id'], '');
    final seen =
        DateTime.tryParse(tallyText(device['last_seen_at'], ''))?.toLocal();
    final status = switch (device['status']) {
      'ONLINE' => ('Online', AppColors.dispatchedFg, AppColors.dispatchedBg),
      'PAUSED' => ('Paused', AppColors.pendingFg, AppColors.pendingBg),
      'OFFLINE' => ('Offline', AppColors.grayFg, AppColors.grayBg),
      _ => ('Status unavailable', AppColors.grayFg, AppColors.grayBg),
    };
    return TallyCard(
        child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          const Icon(Icons.desktop_windows_outlined),
          const SizedBox(width: 10),
          Expanded(child: Text('Connected device', style: _heading(context))),
        ]),
        const SizedBox(height: 12),
        OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          spacing: 8,
          overflowSpacing: 8,
          overflowAlignment: OverflowBarAlignment.start,
          children: [
            Text(tallyText(device['name'], 'Windows connector'),
                style: _heading(context)),
            DecoratedBox(
              decoration: BoxDecoration(
                  color: status.$3, borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Text(status.$1,
                    style: TextStyle(
                        color: status.$2, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_deviceId.hasMatch(id)) ...[
          Row(children: [
            const Expanded(child: Text('Device ID')),
            Text('•••• ${id.substring(id.length - 4).toUpperCase()}'),
            IconButton(
              tooltip: 'Copy device ID',
              icon: const Icon(Icons.copy_outlined, size: 18),
              onPressed: () => _copyDevice(id),
            ),
          ]),
          const Divider(height: 1),
        ],
        _deviceDetail('Company', tallyText(device['company'], 'Unavailable')),
        const Divider(height: 1),
        _deviceDetail(
            'Connector version', tallyText(device['version'], 'Unavailable')),
        const Divider(height: 1),
        _deviceDetail(
            'Last seen',
            seen == null
                ? 'Unavailable'
                : '${MaterialLocalizations.of(context).formatShortDate(seen)} · ${TimeOfDay.fromDateTime(seen).format(context)}'),
      ],
    ));
  }

  Widget _deviceDetail(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          Expanded(child: Text(label)),
          const SizedBox(width: 12),
          Expanded(child: Text(value, textAlign: TextAlign.end)),
        ]),
      );

  Widget _pairingForm(bool ready) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Device ID',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            TextField(
              controller: _device,
              enabled: ready && !_busy,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => _edit(),
              decoration: InputDecoration(
                hintText: 'Enter device ID from Windows',
                suffixIcon: IconButton(
                  tooltip: 'Paste device ID',
                  onPressed: ready && !_busy ? _pasteDeviceId : null,
                  icon: const Icon(Icons.content_paste_outlined),
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
                'Find the device ID in Windows Connector → Setup after selecting your company.'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: ready && !_busy && _device.text.trim().isNotEmpty
                  ? _createCode
                  : null,
              child: Text(_busy
                  ? 'Creating code…'
                  : _code == null
                      ? 'Create pairing code'
                      : 'Create new code'),
            ),
            if (!ready)
              const TallyErrorBox(
                  'Reconnect to your StockFlow workspace to create a code.'),
            if (_error case final error?) TallyErrorBox(error),
            const SizedBox(height: 10),
            const Divider(),
            const TallySectionTitle('Finish on Windows'),
            if (_code case final code?) ...[
              Text(
                  'This one-time code expires at ${TimeOfDay.fromDateTime(_expiresAt!.toLocal()).format(context)}. Keep it private.'),
              const SizedBox(height: 8),
              SelectableText(code,
                  style: const TextStyle(fontFamily: 'monospace')),
              OutlinedButton.icon(
                onPressed: _copyCode,
                icon: const Icon(Icons.content_copy),
                label: const Text('Copy pairing code'),
              ),
              const SizedBox(height: 8),
            ],
            const Text(
                'Paste the pairing code into Setup, select Connect device, then confirm the company if prompted.'),
          ],
        ),
      );
}

TextStyle? _heading(BuildContext context) => Theme.of(context)
    .textTheme
    .titleMedium
    ?.copyWith(fontWeight: FontWeight.w800);

class _SetupStep extends StatelessWidget {
  const _SetupStep(this.number, this.title, this.description,
      {this.last = false});

  final int number;
  final String title;
  final String description;
  final bool last;

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          if (!last)
            const Positioned(
              left: 14.5,
              top: 28,
              bottom: 0,
              width: 1,
              child: ColoredBox(color: AppColors.border),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                    shape: BoxShape.circle, color: Color(0xFFFFEFE0)),
                child: ExcludeSemantics(
                    child: Text('$number',
                        style: const TextStyle(
                          color: Color(0xFF9C3500),
                          fontWeight: FontWeight.w800,
                        ))),
              ),
              const SizedBox(width: 12),
              Expanded(
                  child: Padding(
                padding: EdgeInsets.only(bottom: last ? 0 : 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: _heading(context)),
                    const SizedBox(height: 3),
                    Text(description),
                  ],
                ),
              )),
            ],
          ),
        ],
      );
}
