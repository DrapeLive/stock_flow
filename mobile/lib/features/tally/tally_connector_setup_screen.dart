import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/api_client.dart';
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

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_reset);
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_reset);
    _expiryTimer?.cancel();
    _device.dispose();
    super.dispose();
  }

  void _clearCode() {
    _expiryTimer?.cancel();
    _code = null;
    _expiresAt = null;
  }

  void _reset() => setState(() {
        _device.clear();
        _clearCode();
        _busy = false;
        _error = null;
      });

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

  @override
  Widget build(BuildContext context) {
    final ready =
        ApiClient.workspace != null && !ApiClient.commercialRefreshPending;
    return TallyPage(
      title: 'Connect Windows connector',
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const TallyCard(
            child: Text(
              'In the Windows connector, open Setup and sign in with your '
              'StockFlow administrator email and password. Use a pairing '
              'code below if you need the alternate setup.',
            ),
          ),
          const SizedBox(height: 12),
          TallyCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const TallySectionTitle('1. Get the device ID from Windows'),
                const Text(
                  'On the PC running Tally, open Tally Connector → Setup. '
                  'Find and select your company, then copy or type the device ID below.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _device,
                  enabled: ready && !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => _edit(),
                  decoration: InputDecoration(
                    labelText: 'Device ID from Windows',
                    suffixIcon: IconButton(
                      tooltip: 'Paste device ID',
                      onPressed: ready && !_busy ? _pasteDeviceId : null,
                      icon: const Icon(Icons.content_paste),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                const TallySectionTitle('2. Create a pairing code'),
                const Text(
                    'The code lets this device verify the Tally company for your account.'),
                const SizedBox(height: 10),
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
                if (_error != null) TallyErrorBox(_error!),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TallyCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const TallySectionTitle('3. Finish in Windows'),
                if (_code case final code?) ...[
                  Text(
                    'This one-time code expires at ${TimeOfDay.fromDateTime(_expiresAt!.toLocal()).format(context)}. '
                    'Keep it private.',
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    code,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _copyCode,
                    icon: const Icon(Icons.content_copy),
                    label: const Text('Copy pairing code'),
                  ),
                  const SizedBox(height: 8),
                ],
                const Text(
                  'On the PC, paste the code into Setup and choose Connect device. '
                  'If the connector asks you to confirm the company, choose Confirm company.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
