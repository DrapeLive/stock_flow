part of 'tally_workspace_screen.dart';

const _orderChecks = {
  'DRAFT_ORDER',
  'PENDING_ORDER',
  'ORDER_EDIT_IN_PROGRESS',
  'PACKED_UNDISPATCHED_ORDER',
  'PARTIALLY_PACKED_ORDER',
  'PARTIALLY_DISPATCHED_ORDER',
};
const _invoiceChecks = {
  'UNRESOLVED_INVOICE_JOB',
  'UNAPPROVED_INVOICE',
  'UNKNOWN_VOUCHER_OUTCOME',
  'VOUCHER_OBSERVATION_REVIEW',
};
const _syncChecks = {
  'SYNC_IN_PROGRESS',
  'OPEN_MASTER_SYNC_REQUEST',
  'ACTIVE_MASTER_SYNC'
};
const _optionalChecks = {'OPTIONAL_VOUCHER_REVIEW'};
const _fleetChecks = {
  'FLEET_DRAIN_REQUIRED',
  'MANAGED_FLEET_LIFECYCLE_REQUIRED',
  'SOURCE_FLEET_ENROLLMENT_REQUIRED',
};
const _ledgerChecks = {
  'VERIFIED_LEDGER_SYNC_REQUIRED',
  'SOURCE_VERIFIED_MASTER_REQUIRED',
  'UNRESOLVED_LEDGER_JOB',
  'DESTINATION_CUSTOMER_REVIEW_REQUIRED',
  'CUSTOMER_SYNC_REVIEW_REQUIRED',
};
const _identityChecks = {
  'FINANCIAL_YEAR_APPROVAL_REQUIRED',
  'DESTINATION_NOT_READY',
  'DESTINATION_COMPANY_IDENTITY_REQUIRED',
  'DESTINATION_FLEET_ENROLLMENT_REQUIRED',
  'CURRENT_TALLY_LIFECYCLE_REQUIRED',
  'NO_VERIFIED_OPERATIONAL_CONNECTION',
  'AMBIGUOUS_OPERATIONAL_CONNECTION',
  'CONNECTION_IDENTITY_CONFLICT',
};

Map<String, int> _switchBlockers(Map? preview) => {
      for (final row
          in (preview?['blockers'] as List? ?? const []).whereType<Map>())
        if (row['code'] case final String code)
          code: (row['count'] as int?) ?? 1,
    };

bool _switchReady(Map? preview) {
  final fleet = preview?['fleet'] as Map?;
  return preview?['confirmation'] is String &&
      (preview?['blockers'] as List?)?.isEmpty == true &&
      (fleet == null ||
          (fleet['state'] == 'DRAINED' && fleet['purpose'] == 'RETIREMENT'));
}

extension _CompanyReview on _TallyWorkspaceScreenState {
  Widget _companyReview(Map row, Map<String, dynamic>? preview) {
    final name = tallyText(row['name'], 'Company workspace');
    final canConfirm = !_busy && !_confirming && _switchReady(preview);
    final archivesLegacyData = preview?['initial_migration'] == true;
    final hasFooter =
        _checking ? archivesLegacyData || _switchReady(preview) : preview != null;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_confirming) _backToCompanies();
      },
      child: TallyPage(
        title: 'Company review',
        backgroundColor: Colors.white,
        leading: BackButton(onPressed: _backToCompanies),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _busy || _confirming
                ? null
                : _checking
                    ? _beginChecks
                    : () => _load(destination: row['id'] as int),
            icon: const Icon(Icons.refresh),
          ),
        ],
        footer: hasFooter
            ? FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
                onPressed: _checking
                    ? (canConfirm ? () => _confirmSwitch(preview!) : null)
                    : (_busy ? null : _beginChecks),
                icon: Icon(!_checking
                    ? Icons.swap_horiz
                    : archivesLegacyData
                        ? Icons.archive_outlined
                        : Icons.lock_outline),
                label: Text(_switching
                    ? 'Switching company…'
                    : !_checking
                        ? 'Switch company'
                        : archivesLegacyData
                            ? 'Archive StockFlow data and switch'
                            : 'Continue to confirmation'),
              )
            : null,
        body: ListView(
          key: ValueKey(_checking),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          children: [
            if (_error case final message?) TallyErrorBox(message),
            if (_switchNotice case final notice?) TallyErrorBox(notice),
            if (_checking)
              ..._safetyChecks(preview)
            else ...[
              TallyCard(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  const TallyHubIcon(Icons.apartment_outlined),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w800)),
                        Text(_workspaceStatus(row)),
                      ],
                    ),
                  ),
                ]),
              ),
              if (_busy && preview == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: LoadingSkeleton(
                      layout: LoadingSkeletonLayout.masters, inline: true, count: 2),
                ),
              if (preview != null) ..._switchImpact(row, preview),
              if (preview != null || !_busy) _companyReviewExtras(row, preview),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _switchImpact(Map row, Map preview) {
    final masters = _reviews[row['id']]?['masters'] as Map?;
    final archive = preview['archive'] as Map? ?? const {};
    final current = preview['current'] as Map? ?? const {};
    const gap = SizedBox(height: 10);
    return [
      gap,
      if (row['mode'] == 'TALLY')
        TallyCard(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: ExpansionTile(
            title: const Text('Company details',
                style: TextStyle(fontWeight: FontWeight.w800)),
            leading: const Icon(Icons.article_outlined),
            initiallyExpanded: true,
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            children: [
              _reviewLine(
                  Icons.account_tree_outlined, 'Groups', masters?['groups']),
              const Divider(height: 1),
              _reviewLine(
                  Icons.menu_book_outlined, 'Ledgers', masters?['ledgers']),
              const Divider(height: 1),
              _reviewLine(
                  Icons.person_outline,
                  'Customers',
                  preview['destination_existing_customers'] ??
                      preview['destination_customers']),
              const Divider(height: 1),
              _reviewLine(Icons.local_shipping_outlined, 'Suppliers',
                  preview['destination_suppliers'] ?? masters?['suppliers']),
              if (tallyFinancialYear(row) case final period?)
                TallyDetailRow('Financial year', period),
            ],
          ),
        ),
      gap,
      TallyCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _ReviewHeading(Icons.swap_horiz, 'Switching from → to'),
          TallyDetailRow('Current workspace',
              tallyText(current['name'], 'Current company')),
          if (tallyFinancialYear(current) case final period?)
            TallyDetailRow('Current financial year', period),
          const Divider(height: 1),
          TallyDetailRow(
              'Target company', tallyText(row['name'], 'Company workspace')),
        ]),
      ),
      gap,
      TallyCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _ReviewHeading(Icons.bar_chart_outlined, 'Impact summary'),
          _reviewLine(Icons.people_outline, 'Customers in current workspace',
              archive['customers']),
          _reviewLine(Icons.inventory_2_outlined, 'Orders to archive',
              archive['orders']),
          _reviewLine(Icons.schedule_outlined, 'Orders with reserved stock',
              archive['reserved_orders']),
          _reviewLine(Icons.check,
              'Shared products, physical stock and agents are retained'),
        ]),
      ),
    ];
  }

  Widget _companyReviewExtras(Map row, Map? preview) {
    final id = row['id'] as int;
    final review = _reviews[id];
    final action = review == null
        ? null
        : _requiredAction(review,
            pinRequired: preview?['pin_required'] == true);
    final scope = _scope(_workspaces['workspace'] as Map?);
    final coverage =
        (preview?['destination'] as Map?)?['financial_coverage'] as Map? ??
            review?['financial_coverage'] as Map?;
    final initial = review?['initial_sync'] as Map?;
    final suggestions =
        (preview?['accounting_suggestions'] as Map?)?['matches'] as List? ??
            const [];
    return Column(children: [
      if (row['status'] == 'ARCHIVED' &&
          row['mode'] == 'TALLY' &&
          scope != null)
        ExpansionTile(
          title: const Text('Historical records'),
          children: [
            TallyFinancialArchive(
                key: ValueKey(scope), workspace: scope, datasetId: id),
          ],
        ),
      if (review != null || _reviewErrors[id] != null || suggestions.isNotEmpty)
        ExpansionTile(
          title: const Text('Synchronization and setup'),
          initiallyExpanded: action != null,
          children: [
            if (_reviewErrors[id] case final issue?) TallyErrorBox(issue),
            if (review != null) ...[
              TallyDetailRow('Verification', _verification(review)),
              TallyDetailRow('Synchronization', _syncReadiness(review, false)),
              if (action != null) TallyDetailRow('Action required', action),
              if (initial?['status'] == 'CLAIMED')
                _buildInitialProgress(initial!),
              _buildReviewActions(review, false),
            ],
            if (coverage != null)
              TallyDetailRow('Verified financial coverage',
                  '${coverage['from']} to ${coverage['to']}'),
            if (preview?['invoice_configuration'] case final String state)
              TallyDetailRow(
                  'Invoice configuration',
                  state == 'VERIFIED'
                      ? 'Verified setup'
                      : 'Review Invoice Setup'),
            for (final item in suggestions)
              TallyDetailRow(
                  '${item['field']} · ${item['name']}',
                  switch (item['status']) {
                    'MATCH' => 'Matching name',
                    'REVIEW' => 'Multiple matches',
                    _ => 'Missing in this company',
                  }),
          ],
        ),
      if (row['removable_connection_id'] case final int connection)
        _deleteCompanyAction(row, connection),
    ]);
  }

  List<Widget> _safetyChecks(Map? preview) {
    final blockers = _switchBlockers(preview);
    final archive = preview?['archive'] as Map?;
    final fleet = preview?['fleet'] as Map?;
    final ready = _switchReady(preview) && _error == null;
    final loading = _busy && preview == null;
    final outgoingScope = _scope(preview?['workspace'] as Map?);
    final switchPause = preview?['switch_pause'] as String?;
    final stoppable = (preview?['stoppable_sync_requests'] as List? ?? const [])
        .whereType<int>()
        .toList();
    final standaloneSource =
        (preview?['current'] as Map?)?['mode'] == 'STANDALONE';
    final awaitingFirstLedgerSync =
        (preview?['destination'] as Map?)?['status'] == 'PREPARING' &&
            blockers.containsKey('VERIFIED_LEDGER_SYNC_REQUIRED');
    final otherCodes = blockers.keys.toSet().difference({
      ..._orderChecks,
      ..._invoiceChecks,
      ..._syncChecks,
      ..._optionalChecks,
      ..._fleetChecks,
      ..._ledgerChecks,
      ..._identityChecks,
      'LEGACY_ARCHIVE_REQUIRED',
    });
    final checks = [
      _checkRow('Open orders and drafts', _orderChecks, blockers,
          value: archive?['open_orders'],
          checked: archive?['open_orders'] != null,
          note: (archive?['open_orders'] as int? ?? 0) > 0
              ? 'Open records and their reservations stay with the original company.'
              : null),
      _checkRow('Pending invoices', _invoiceChecks, blockers,
          value: archive?['pending_invoices'] ??
              blockers['UNRESOLVED_INVOICE_JOB'],
          checked: preview != null),
      _checkRow('Pending sync requests', _syncChecks, blockers,
          value: preview?['pending_sync'],
          checked: preview?['pending_sync'] != null,
          waiting: true),
      if (stoppable.isNotEmpty && outgoingScope != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: OutlinedButton.icon(
            onPressed: _busy || _confirming
                ? null
                : () => _manageSwitch(_selectedId!, outgoingScope, {
                      'action': 'stop_queued_sync',
                      'request_ids': stoppable,
                    }),
            icon: const Icon(Icons.stop_circle_outlined),
            label: Text(stoppable.length == 1
                ? 'Stop queued sync'
                : 'Stop ${stoppable.length} queued syncs'),
          ),
        ),
      _checkRow('Unresolved Optional vouchers', _optionalChecks, blockers,
          value:
              preview == null ? null : blockers['OPTIONAL_VOUCHER_REVIEW'] ?? 0,
          checked: preview != null),
      _checkRow('Outgoing connector', _fleetChecks, blockers,
          label: fleet == null
              ? (standaloneSource || ready ? 'Not required' : null)
              : switch (fleet['state']) {
                  'ACTIVE' => 'Active',
                  'DRAINED'
                      when fleet['purpose'] == 'RETIREMENT' &&
                          !blockers.keys.any(_fleetChecks.contains) =>
                    'Drained',
                  _ => 'Awaiting drain',
                },
          checked: standaloneSource ||
              ready ||
              fleet?['state'] == 'DRAINED' && fleet?['purpose'] == 'RETIREMENT',
          waiting: true,
          awaiting:
              fleet?['state'] == 'ACTIVE' || fleet?['state'] == 'DRAIN_BLOCKED',
          note: (fleet?['guidance'] as List?)?.whereType<String>().join(' ')),
      _checkRow('Verified ledger sync', _ledgerChecks, blockers,
          guidance: preview?['blocker_guidance'] as Map?,
          checked: ready || preview?['invoice_configuration'] != null),
      _checkRow(
          'Financial readiness and company identity', _identityChecks, blockers,
          checked: ready || preview?['invoice_configuration'] != null,
          awaiting: awaitingFirstLedgerSync,
          note: awaitingFirstLedgerSync
              ? 'Financial readiness is checked after the first verified ledger sync.'
              : null),
      if (preview?['initial_migration'] == true ||
          blockers.containsKey('LEGACY_ARCHIVE_REQUIRED'))
        _checkRow('Archive existing StockFlow data',
            const {'LEGACY_ARCHIVE_REQUIRED'}, blockers,
            checked: preview != null,
            guidance: preview?['blocker_guidance'] as Map?),
      if (otherCodes.isNotEmpty)
        _checkRow('Other switching requirements', otherCodes, blockers),
    ];
    return [
      _SwitchBanner(
        state: ready ? _CheckState.passed : _CheckState.waiting,
        title: ready ? 'All checks passed' : 'Automatic safety checks',
        message: ready
            ? 'You can now confirm the switch.'
            : loading
                ? 'Checking the latest workspace readiness…'
                : 'We check the current workspace and the target company.',
      ),
      const SizedBox(height: 12),
      TallyCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(children: [
          for (final (index, check) in checks.indexed) ...[
            if (index > 0) const Divider(height: 1),
            check,
          ],
          if (preview?['can_pause_for_switch'] == true && outgoingScope != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _manageSwitch(_selectedId!, outgoingScope,
                        {'action': 'pause_for_switch'}),
                icon: const Icon(Icons.pause_circle_outline),
                label: const Text('Pause connector fleet'),
              ),
            ),
          if (switchPause != null && outgoingScope != null) ...[
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                  'Resume the current company to finish pending work or return to normal operations.'),
            ),
            TextButton.icon(
              onPressed: _busy || _confirming
                  ? null
                  : () => _manageSwitch(_selectedId!, outgoingScope, {
                        'action': 'resume_after_switch_pause',
                        'pause': switchPause,
                      }),
              icon: const Icon(Icons.play_circle_outline),
              label: const Text('Resume current company'),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 10),
      const _SwitchBanner(
        state: _CheckState.waiting,
        icon: Icons.warning_amber_rounded,
        title: 'Reserved stock stays with its original company',
        message: 'Reservations remain attached to the orders that own them.',
      ),
      if (!ready) ...[
        const SizedBox(height: 10),
        TallyCard(
          child: _SwitchBanner(
            state: loading ? _CheckState.unchecked : _CheckState.blocked,
            title: 'Switch not ready',
            message: loading
                ? 'Waiting for the server’s checks.'
                : 'Resolve the reported issues before switching.',
            compact: true,
          ),
        ),
        if (_pollsRemaining > 0 && _error == null)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.sync, color: AppColors.primary),
              SizedBox(width: 8),
              Flexible(child: Text('Checking automatically…')),
            ]),
          )
        else
          TextButton(
              onPressed: _busy ? null : _beginChecks,
              child: const Text('Check again')),
      ],
    ];
  }

  Widget _checkRow(String title, Set<String> codes, Map<String, int> blockers,
      {Object? value,
      String? label,
      bool checked = false,
      bool waiting = false,
      bool awaiting = false,
      String? note,
      Map? guidance}) {
    final issues = codes.where(blockers.containsKey).toList();
    final state = issues.isNotEmpty
        ? (waiting ? _CheckState.waiting : _CheckState.blocked)
        : awaiting
            ? _CheckState.waiting
            : checked
                ? _CheckState.passed
                : _CheckState.unchecked;
    return _SafetyRow(
      title: title,
      state: state,
      value: label ?? (value != null ? tallyCount(value) : state.label),
      messages: {
        for (final code in issues)
          (guidance?[code] as String?) ??
              _TallyWorkspaceScreenState._messages[code] ??
              'Resolve this finding in the original workspace: ${code.toLowerCase().replaceAll('_', ' ')}.',
        if (note != null && note.isNotEmpty) note,
      },
    );
  }
}

Widget _reviewLine(IconData icon, String title, [Object? count]) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(icon, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(title)),
        if (count != null) ...[
          const SizedBox(width: 6),
          Text(tallyCount(count),
              style: const TextStyle(fontWeight: FontWeight.w800)),
        ],
      ]),
    );

class _ReviewHeading extends StatelessWidget {
  const _ReviewHeading(this.icon, this.title);
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(icon, size: 22),
        const SizedBox(width: 10),
        Expanded(
            child: Text(title,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800))),
      ]);
}

enum _CheckState {
  passed('Passed', Icons.check_circle, Color(0xFF17783C)),
  waiting('Awaiting action', Icons.schedule, Color(0xFFAD4800)),
  blocked('Blocked', Icons.error_outline, Color(0xFFBC211A)),
  unchecked('Not checked', Icons.radio_button_unchecked, Color(0xFF5B6170));

  const _CheckState(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;
}

class _SafetyRow extends StatelessWidget {
  const _SafetyRow(
      {required this.title,
      required this.state,
      required this.value,
      required this.messages});
  final String title;
  final _CheckState state;
  final String value;
  final Set<String> messages;

  @override
  Widget build(BuildContext context) {
    final status =
        Icon(state.icon, color: state.color, semanticLabel: state.label);
    final heading =
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600));
    final trailing = Text(value,
        style: TextStyle(color: state.color, fontWeight: FontWeight.w700));
    final summary = Row(children: [
      status,
      const SizedBox(width: 10),
      Expanded(flex: 3, child: heading),
      const SizedBox(width: 6),
      Flexible(
        flex: 2,
        child: Align(alignment: Alignment.centerRight, child: trailing),
      ),
    ]);
    if (messages.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: summary,
      );
    }
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      minTileHeight: 48,
      shape: const Border(),
      collapsedShape: const Border(),
      title: summary,
      children: [
        for (final message in messages)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 12, right: 8, bottom: 8),
              child: Text(message),
            ),
          ),
      ],
    );
  }
}

class _SwitchBanner extends StatelessWidget {
  const _SwitchBanner(
      {required this.state,
      required this.title,
      required this.message,
      this.icon,
      this.compact = false});
  final _CheckState state;
  final String title;
  final String message;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: compact ? Colors.white : state.color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: EdgeInsets.all(compact ? 0 : 14),
          child: Row(children: [
            Icon(icon ?? state.icon, color: state.color, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 16,
                            color: state.color,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Text(message),
                  ]),
            ),
          ]),
        ),
      );
}
