import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/sync/sync_signals.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/customer_gst.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../shared/admin_shell.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/widgets.dart';
import '../items/catalogue_sync.dart';

/// Mirrors `app/(admin)/admin/users/customers/new/page.tsx`.
class CustomerNewScreen extends ConsumerStatefulWidget {
  const CustomerNewScreen({super.key});

  @override
  ConsumerState<CustomerNewScreen> createState() => _CustomerNewScreenState();
}

class _CustomerNewScreenState extends ConsumerState<CustomerNewScreen> {
  final _workspace = ApiClient.pinWorkspace(ApiClient.workspace);
  final _form = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _gstCtrl = TextEditingController();
  final _stateCtrl = TextEditingController();
  final _stateCodeCtrl = TextEditingController();
  final _pincodeCtrl = TextEditingController();
  final _panCtrl = TextEditingController();

  List<Agent> _agents = const [];
  List<Transport> _transports = const [];
  int? _agent;
  int? _transport;
  String _gstRegistrationType = 'REGULAR';
  bool _loading = true;
  bool _agentsAvailable = false;
  bool _transportsAvailable = false;
  bool _submitting = false;

  static final _gstRegex =
      RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$');
  static final _contactRegex = RegExp(r'^\+?[\d\s\-]{10,}$');

  @override
  void initState() {
    super.initState();
    _load();
    SyncSignals.instance.transports.addListener(_refreshTransports);
    CatalogueSync.transports.directoryRevision.addListener(_readTransports);
    CatalogueSync.agents.directoryRevision.addListener(_readAgents);
  }

  @override
  void dispose() {
    SyncSignals.instance.transports.removeListener(_refreshTransports);
    CatalogueSync.transports.directoryRevision.removeListener(_readTransports);
    CatalogueSync.agents.directoryRevision.removeListener(_readAgents);
    _nameCtrl.dispose();
    _addressCtrl.dispose();
    _contactCtrl.dispose();
    _gstCtrl.dispose();
    _stateCtrl.dispose();
    _stateCodeCtrl.dispose();
    _pincodeCtrl.dispose();
    _panCtrl.dispose();
    super.dispose();
  }

  void _refreshTransports() {
    _loadTransports(forceRefresh: true);
  }

  void _readTransports() {
    _loadTransports();
  }

  void _readAgents() {
    _loadAgents();
  }

  Future<void> _loadTransports({bool forceRefresh = false}) async {
    try {
      final transports = await repos.transport.active(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        _transports = transports;
        _transportsAvailable = true;
        if (!transports.any((row) => row.id == _transport)) _transport = null;
      });
    } catch (_) {
      if (mounted) setState(() => _transportsAvailable = false);
    }
  }

  Future<void> _loadAgents() async {
    try {
      final agents = await repos.agent.list(options: true);
      if (!mounted) return;
      setState(() {
        _agents = agents;
        _agentsAvailable = true;
        if (!agents.any((row) => row.id == _agent)) _agent = null;
      });
    } catch (_) {
      if (mounted) setState(() => _agentsAvailable = false);
    }
  }

  Future<void> _load() async {
    await Future.wait([_loadAgents(), _loadTransports()]);
    if (mounted) setState(() => _loading = false);
  }

  String? _validateName(String? v) {
    if (v == null || v.trim().isEmpty) return 'Customer name is required';
    return null;
  }

  String? _validateAddress(String? v) {
    if (v == null || v.trim().isEmpty) return 'Address is required';
    return null;
  }

  String? _validateContact(String? v) {
    final val = v ?? '';
    if (val.trim().isEmpty) return 'Contact number is required';
    if (!_contactRegex.hasMatch(val)) return 'Invalid contact number format';
    return null;
  }

  String? _validateGst(String? value) => validateCustomerGstin(
        value, registrationType: _gstRegistrationType);

  String? _validateState(String? v) {
    if ((v ?? '').trim().isEmpty) return 'State is required';
    return null;
  }

  String? _validateStateCode(String? v) {
    final val = (v ?? '').trim();
    if (val.isEmpty) return 'State code is required';
    if (!RegExp(r'^\d{1,2}$').hasMatch(val)) return 'Invalid state code';
    final gst = _gstCtrl.text.trim().toUpperCase();
    if (_gstRegex.hasMatch(gst) && gst.substring(0, 2) != val.padLeft(2, '0')) {
      return 'State code must match GST state';
    }
    return null;
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_agent == null) {
      AppToast.error(context, 'Please select an agent');
      return;
    }
    setState(() => _submitting = true);
    try {
      await repos.customer.create({
        'name': _nameCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'contact': _contactCtrl.text.trim(),
        'agent': _agent,
        'gst': _gstCtrl.text.trim().toUpperCase(),
        'state': _stateCtrl.text.trim(),
        'state_code': customerStateCode(_stateCodeCtrl.text),
        'pincode': _pincodeCtrl.text.trim(),
        'pan': _panCtrl.text.trim().toUpperCase(),
        'gst_registration_type': _gstRegistrationType,
        'preferred_transport': _transport,
      }, workspace: _workspace);
      if (!mounted) return;
      AppToast.success(context, 'Customer created successfully');
      context.go('/admin/users');
    } catch (e) {
      if (mounted) {
        AppToast.error(context, e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminScaffold(
      activePath: '/admin/users',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('New Customer',
                    style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF111827))),
                SizedBox(height: 2),
                Text('Register a new client in the system',
                    style: TextStyle(fontSize: 13, color: Color(0xFF9CA3AF))),
              ],
            ),
          ),
          if (_loading)
            const Expanded(
              child: LoadingSkeleton(layout: LoadingSkeletonLayout.settings),
            )
          else
            Expanded(
              child: ListView(
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFF3F4F6)),
                    ),
                    child: Form(
                      key: _form,
                      child: Column(
                        children: [
                          _label('Assigned Agent'),
                          DropdownButtonFormField<int?>(
                            value: _agent,
                            hint: Text(_agentsAvailable ? 'Select agent...' : 'Agent options are unavailable'),
                            items: [
                              for (final a in _agents)
                                DropdownMenuItem(
                                    value: a.id, child: Text(a.displayName)),
                            ],
                            decoration: _fieldDecoration(),
                            onChanged: _agentsAvailable ? (v) => setState(() => _agent = v) : null,
                          ),
                          const SizedBox(height: 16),
                          _label('Customer / Shop Name'),
                          TextFormField(
                            controller: _nameCtrl,
                            validator: _validateName,
                            decoration:
                                _fieldDecoration(hint: 'e.g. Fashion Hub'),
                          ),
                          const SizedBox(height: 16),
                          _label('Shipping Address'),
                          TextFormField(
                            controller: _addressCtrl,
                            validator: _validateAddress,
                            minLines: 3,
                            maxLines: 3,
                            decoration: _fieldDecoration(
                                hint: 'Full mailing address...'),
                          ),
                          const SizedBox(height: 16),
                          _label('Contact detail'),
                          TextFormField(
                            controller: _contactCtrl,
                            validator: _validateContact,
                            keyboardType: TextInputType.phone,
                            decoration:
                                _fieldDecoration(hint: '+91 98765 43210'),
                          ),
                          const SizedBox(height: 16),
                          _label(customerGstinIsOptional(_gstRegistrationType)
                              ? 'GSTIN (optional)'
                              : 'GSTIN'),
                          TextFormField(
                            controller: _gstCtrl,
                            validator: _validateGst,
                            textCapitalization: TextCapitalization.characters,
                            decoration:
                                _fieldDecoration(hint: 'e.g. 29ABCDE1234F1Z5'),
                          ),
                          const SizedBox(height: 16),
                          if (customerGstinIsOptional(_gstRegistrationType))
                            const Padding(
                              padding: EdgeInsets.only(bottom: 12),
                              child: Text(
                                'Applicable GST can still be charged. Leave GSTIN blank if the customer does not have one.',
                                style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                              ),
                            ),
                          _label('GST Registration Type'),
                          DropdownButtonFormField<String>(
                            value: _gstRegistrationType,
                            items: const [
                              DropdownMenuItem(
                                  value: 'REGULAR', child: Text('Regular')),
                              DropdownMenuItem(
                                  value: 'COMPOSITION',
                                  child: Text('Composition')),
                              DropdownMenuItem(
                                  value: 'UNREGISTERED',
                                  child: Text('Unregistered')),
                              DropdownMenuItem(
                                  value: 'COMPOSITION_UNREGISTERED',
                                  child: Text('Composition (unregistered)')),
                              DropdownMenuItem(
                                  value: 'CONSUMER', child: Text('Consumer')),
                              DropdownMenuItem(
                                  value: 'OTHER', child: Text('Other')),
                            ],
                            decoration: _fieldDecoration(),
                            onChanged: (v) => setState(
                                () => _gstRegistrationType = v ?? 'REGULAR'),
                          ),
                          const SizedBox(height: 16),
                          _label('State'),
                          TextFormField(
                            controller: _stateCtrl,
                            validator: _validateState,
                            decoration:
                                _fieldDecoration(hint: 'e.g. Karnataka'),
                          ),
                          const SizedBox(height: 16),
                          _label('State Code'),
                          TextFormField(
                            controller: _stateCodeCtrl,
                            validator: _validateStateCode,
                            keyboardType: TextInputType.number,
                            maxLength: 2,
                            decoration: _fieldDecoration(hint: 'e.g. 29'),
                          ),
                          const SizedBox(height: 16),
                          _label('Pincode'),
                          TextFormField(
                            controller: _pincodeCtrl,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            decoration: _fieldDecoration(hint: 'e.g. 560001'),
                          ),
                          const SizedBox(height: 16),
                          _label('PAN'),
                          TextFormField(
                            controller: _panCtrl,
                            textCapitalization: TextCapitalization.characters,
                            maxLength: 10,
                            decoration:
                                _fieldDecoration(hint: 'e.g. ABCDE1234F'),
                          ),
                          const SizedBox(height: 16),
                          _label('Preferred Transport'),
                          DropdownButtonFormField<int?>(
                            value: _transport,
                            hint: Text(_transportsAvailable ? 'None' : 'Transport options are unavailable'),
                            items: [
                              const DropdownMenuItem<int?>(
                                  value: null, child: Text('None')),
                              for (final t in _transports)
                                DropdownMenuItem(
                                    value: t.id, child: Text(t.name)),
                            ],
                            decoration: _fieldDecoration(),
                            onChanged: _transportsAvailable ? (v) => setState(() => _transport = v) : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => context.canPop()
                        ? context.pop()
                        : context.go('/admin/users'),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: StockFlowButton(
                    label: _submitting ? 'Creating...' : 'Add Customer',
                    loading: _submitting,
                    onPressed: _submit,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
                color: Color(0xFF9CA3AF))),
      );

  InputDecoration _fieldDecoration({String? hint}) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF9CA3AF)),
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB))),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB))),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: AppColors.primary)),
      );
}
