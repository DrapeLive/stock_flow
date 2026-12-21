import 'package:flutter/material.dart';

import '../../core/api/api_client.dart';

class OfflineOrderSettings extends StatefulWidget {
  const OfflineOrderSettings({super.key});

  @override
  State<OfflineOrderSettings> createState() => _OfflineOrderSettingsState();
}

class _OfflineOrderSettingsState extends State<OfflineOrderSettings> {
  static const _path = '/api/orders/offline-submission-policy/';
  static const _settings = {
    'automatic_submission': 'Submit queued orders on reconnect',
    'reduce_partial': 'Adjust quantities to available stock',
    'remove_unavailable': 'Remove unavailable items from confirmed orders',
    'adjustment_notifications': 'Notify agents of order adjustments',
  };
  Map<String, dynamic>? _policy;
  bool _busy = false;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    ApiClient.commercialReadRevision.addListener(_clear);
  }

  @override
  void dispose() {
    ApiClient.commercialReadRevision.removeListener(_clear);
    super.dispose();
  }

  void _clear() {
    setState(() {
      _policy = null;
      _busy = false;
    });
    if (_expanded) _request();
  }

  Future<void> _request([String? key, bool? value]) async {
    final workspace = ApiClient.workspace;
    final revision = ApiClient.commercialReadRevision.value;
    bool current() =>
        mounted &&
        workspace == ApiClient.workspace &&
        revision == ApiClient.commercialReadRevision.value;
    if (workspace == null || _busy) return;
    setState(() => _busy = true);
    try {
      final response = key == null
          ? await ApiClient.getCommercial<Map<String, dynamic>>(_path,
              workspace: workspace)
          : await ApiClient.dio.patch<Map<String, dynamic>>(_path,
              data: {key: value}, options: ApiClient.pinWorkspace(workspace));
      if (current()) setState(() => _policy = response.data);
    } catch (_) {
      if (current()) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not verify offline order settings.'),
        ));
      }
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        child: ExpansionTile(
          leading: const Icon(Icons.offline_bolt_outlined),
          title: const Text('Offline order submission'),
          onExpansionChanged: (expanded) {
            _expanded = expanded;
            if (expanded) _request();
          },
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_policy == null && !_busy)
              TextButton(
                  onPressed: _request, child: const Text('Load settings')),
            if (_policy != null)
              for (final setting in _settings.entries)
                SwitchListTile(
                  title: Text(setting.value),
                  value: _policy?[setting.key] == true,
                  onChanged:
                      _busy ? null : (value) => _request(setting.key, value),
                ),
          ],
        ),
      );
}
