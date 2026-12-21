import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../data/company_logo.dart';
import '../../shared/widgets.dart';

class CompanyLogoCard extends StatefulWidget {
  const CompanyLogoCard({super.key});

  @override
  State<CompanyLogoCard> createState() => _CompanyLogoCardState();
}

class _CompanyLogoCardState extends State<CompanyLogoCard> {
  static const _path = '/api/business/profile/';
  String? _name;
  Uint8List? _currentLogo;
  Uint8List? _selectedLogo;
  String? _selectedName;
  bool _loading = true;
  bool _choosing = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final response = await ApiClient.dio.get<Map<String, dynamic>>(_path);
      final company = response.data!;
      final logo = await loadCompanyLogo(company['logo_url']);
      if (!mounted) return;
      setState(() {
        _name = company['name'] as String?;
        _currentLogo = logo;
      });
    } catch (_) {
      // Retry is shown only for this section of the profile.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _choose() async {
    setState(() => _choosing = true);
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (file == null || !mounted) return;
      if (await file.length() > companyLogoMaxBytes) {
        if (mounted)
          AppToast.error(context, 'Choose a JPEG or PNG logo under 1 MB.');
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _selectedLogo = bytes;
        _selectedName = file.name;
      });
    } catch (_) {
      if (mounted)
        AppToast.error(context, 'Could not open the selected image.');
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  Future<void> _save() async {
    final image = _selectedLogo;
    if (_saving || image == null) return;
    setState(() => _saving = true);
    try {
      final response = await ApiClient.dio.patch<Map<String, dynamic>>(
        _path,
        data: FormData.fromMap({
          'logo': MultipartFile.fromBytes(image, filename: _selectedName),
        }),
      );
      final logo = await loadCompanyLogo(response.data?['logo_url']);
      if (!mounted) return;
      setState(() {
        _currentLogo = logo;
        _selectedLogo = null;
        _selectedName = null;
      });
      AppToast.success(context, 'Company logo saved');
    } catch (error) {
      if (mounted) {
        final payload = error is DioException ? error.response?.data : null;
        final messages = payload is Map ? payload['logo'] : null;
        final message = messages is List ? messages.firstOrNull : null;
        AppToast.error(
            context, message?.toString() ?? ApiClient.mapError(error).message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final logo = _selectedLogo ?? _currentLogo;
    final name = _name;
    final busy = _saving || _choosing;
    const placeholder = Icon(Icons.business_outlined, size: 32);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              SizedBox.square(
                dimension: 60,
                child: logo == null
                    ? placeholder
                    : Image.memory(logo,
                        fit: BoxFit.contain,
                        semanticLabel: 'Company logo',
                        errorBuilder: (_, __, ___) => placeholder),
              ),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Company logo',
                      style: Theme.of(context).textTheme.titleMedium),
                  if (name != null) Text(name),
                  if (_loading) const Text('Loading…'),
                  if (!_loading && name == null)
                    const Text('Company profile unavailable'),
                ],
              )),
            ]),
            if (!_loading)
              Wrap(children: [
                if (name == null)
                  TextButton(onPressed: _load, child: const Text('Retry'))
                else if (_selectedLogo == null)
                  TextButton.icon(
                    onPressed: busy ? null : _choose,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit logo'),
                  )
                else ...[
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                              _selectedLogo = null;
                              _selectedName = null;
                            }),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: busy ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save logo'),
                  ),
                ],
              ]),
          ],
        ),
      ),
    );
  }
}
