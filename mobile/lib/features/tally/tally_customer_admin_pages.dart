import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../data/repositories.dart';
import '../profile/tally_customer_administration.dart';
import 'tally_ui.dart';

class TallyCustomerMappingPage extends StatelessWidget {
  const TallyCustomerMappingPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const _CustomerAdminPage(
      title: 'Customer-Group Mapping',
      showAssignment: true,
      showMigration: false,
    );
  }
}

class TallyCustomerMigrationPage extends StatelessWidget {
  const TallyCustomerMigrationPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const _CustomerAdminPage(
      title: 'Customer Migration',
      showAssignment: false,
      showMigration: true,
    );
  }
}

class _CustomerAdminPage extends StatefulWidget {
  const _CustomerAdminPage({
    required this.title,
    required this.showAssignment,
    required this.showMigration,
  });

  final String title;
  final bool showAssignment;
  final bool showMigration;

  @override
  State<_CustomerAdminPage> createState() => _CustomerAdminPageState();
}

class _CustomerAdminPageState extends State<_CustomerAdminPage> {
  List<dynamic> _connections = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final connections = await repos.tally.connections();
      if (!mounted) return;
      setState(() {
        _connections = connections;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiClient.mapError(e).message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return TallyPage(
      title: widget.title,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally'),
      ),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: Color(0xFF991B1B)),
                    ),
                  ),
                TallyCustomerAdministration(
                  connections: _connections,
                  showAssignment: widget.showAssignment,
                  showMigration: widget.showMigration,
                ),
              ],
            ),
    );
  }
}
