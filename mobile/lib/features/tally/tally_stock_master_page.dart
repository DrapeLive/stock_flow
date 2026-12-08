import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'tally_stock_master_configuration_screen.dart';
import 'tally_ui.dart';

class TallyStockMasterPage extends StatelessWidget {
  const TallyStockMasterPage({super.key});

  @override
  Widget build(BuildContext context) {
    return TallyPage(
      title: 'Stock Master Config',
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        onPressed: () => context.canPop()
            ? context.pop()
            : context.go('/admin/profile/tally'),
      ),
      body: const Padding(
        padding: EdgeInsets.all(16),
        child: TallyStockMasterConfigurationScreen(),
      ),
    );
  }
}
