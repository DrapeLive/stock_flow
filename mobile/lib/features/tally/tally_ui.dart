import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';

class TallyPage extends StatelessWidget {
  const TallyPage({
    super.key,
    required this.title,
    required this.body,
    this.leading,
    this.actions,
    this.tabs,
    this.footer,
    this.backgroundColor,
  });

  final String title;
  final Widget body;
  final Widget? leading;
  final List<Widget>? actions;
  final PreferredSizeWidget? tabs;
  final Widget? footer;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final titleSize = MediaQuery.textScalerOf(context).scale(18);
    return Scaffold(
      backgroundColor: backgroundColor ?? AppColors.grayBg,
      appBar: AppBar(
        centerTitle: false,
        backgroundColor: backgroundColor,
        toolbarHeight:
            (titleSize * 2.4 + 8).clamp(kToolbarHeight, double.infinity),
        leading: leading,
        title: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        actions: actions,
        bottom: tabs,
      ),
      body: SafeArea(top: false, bottom: footer == null, child: body),
      bottomNavigationBar: footer == null
          ? null
          : Material(
              color: backgroundColor ?? Colors.white,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: footer!,
              ),
            ),
    );
  }
}

String? tallyFinancialYear(Map company) {
  if (company['fiscal_year_start'] case final String start) {
    if (company['fiscal_year_end'] case final String end) {
      return '$start to $end';
    }
  }
  if (company.containsKey('source_kind')) return null;
  final period = DateTime.tryParse('${company['period_start'] ?? ''}');
  if (period != null) {
    return 'Financial year ${period.year}–${(period.year + 1).toString().substring(2)}';
  }
  final match = RegExp(r'\b((?:20)?\d{2})\s*[-–]\s*((?:20)?\d{2})\b')
      .firstMatch(company['name']?.toString() ?? '');
  if (match == null) return null;
  final start = int.parse(match[1]!);
  final end = int.parse(match[2]!);
  final year = start < 100 ? start + 2000 : start;
  if (end % 100 != (year + 1) % 100) return null;
  return 'Financial year $year–${(year + 1).toString().substring(2)}';
}

String tallyCount(Object? value) =>
    value is num ? NumberFormat.decimalPattern().format(value) : '—';

class TallyHubIcon extends StatelessWidget {
  const TallyHubIcon(this.icon, {super.key, this.size = 46});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFFFFEFE0),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: const Color(0xFFDB5A00)),
      );
}

class TallyHubRow extends StatelessWidget {
  const TallyHubRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.tinted = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool tinted;

  @override
  Widget build(BuildContext context) => ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        tileColor: tinted ? const Color(0xFFF0F8EF) : null,
        dense: true,
        minTileHeight: 56,
        minVerticalPadding: 7,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        horizontalTitleGap: 10,
        leading: TallyHubIcon(icon, size: 36),
        title: Text(title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!, style: const TextStyle(fontSize: 12)),
        trailing: trailing ?? const Icon(Icons.chevron_right),
        onTap: onTap,
      );
}

class TallyCompanyCard extends StatelessWidget {
  const TallyCompanyCard(
      {super.key, required this.company, required this.onTap});

  final Map company;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TallyCard(
        padding: EdgeInsets.zero,
        color: const Color(0xFFFFF6EC),
        child: ListTile(
          minVerticalPadding: 12,
          leading: const TallyHubIcon(Icons.apartment_outlined, size: 50),
          title:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (company.isNotEmpty)
              const Text('Active company', style: TextStyle(fontSize: 12)),
            Text(tallyText(company['name'], 'Choose a Tally company'),
                style: const TextStyle(fontWeight: FontWeight.w800)),
            if (tallyFinancialYear(company) case final String year)
              Text(year, style: Theme.of(context).textTheme.bodySmall),
          ]),
          trailing: const Icon(Icons.expand_more),
          onTap: onTap,
        ),
      );
}

class TallyCard extends StatelessWidget {
  const TallyCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = Colors.white,
  });

  final Widget child;
  final EdgeInsets padding;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Material(color: Colors.transparent, child: child),
    );
  }
}

class TallySectionTitle extends StatelessWidget {
  const TallySectionTitle(this.title, {super.key, this.trailing, this.icon});

  final String title;
  final Widget? trailing;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      title,
      style: TextStyle(
          fontSize: icon == null ? 15 : 16, fontWeight: FontWeight.w800),
    );
    final heading = icon == null
        ? label
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22),
              const SizedBox(width: 12),
              Flexible(child: label),
            ],
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: trailing == null
          ? heading
          : OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: 8,
              overflowSpacing: 4,
              children: [heading, trailing!],
            ),
    );
  }
}

class TallyMetricGrid extends StatelessWidget {
  const TallyMetricGrid(
      {super.key, required this.children, this.maxColumns = 3});

  final List<TallyMetricCard> children;
  final int maxColumns;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final minWidth = 124 * MediaQuery.textScalerOf(context).scale(13) / 13;
        final columns = ((constraints.maxWidth + gap) / (minWidth + gap))
            .floor()
            .clamp(1, maxColumns);
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final card in children) SizedBox(width: width, child: card),
          ],
        );
      },
    );
  }
}

class TallyMetricCard extends StatelessWidget {
  const TallyMetricCard({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.onTap,
    this.horizontal = false,
  });

  final String label;
  final String value;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final count = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(label,
            style: const TextStyle(fontSize: 12, color: AppColors.grayFg)),
      ],
    );
    final details = Padding(
      padding: EdgeInsets.all(horizontal ? 10 : 12),
      child: horizontal && icon != null
          ? Row(children: [
              TallyHubIcon(icon!, size: 36),
              const SizedBox(width: 8),
              Expanded(child: count),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: AppColors.primary),
                const SizedBox(height: 8),
              ],
              count,
            ]),
    );
    return TallyCard(
      padding: EdgeInsets.zero,
      child: onTap == null ? details : InkWell(onTap: onTap, child: details),
    );
  }
}

class TallyDetailRow extends StatelessWidget {
  const TallyDetailRow(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final labelText =
        Text(label, style: const TextStyle(color: AppColors.grayFg));
    final valueText =
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth <
              MediaQuery.textScalerOf(context).scale(13) * 21) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [labelText, const SizedBox(height: 2), valueText],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 2, child: labelText),
              const SizedBox(width: 12),
              Expanded(flex: 3, child: valueText),
            ],
          );
        },
      ),
    );
  }
}

class TallyPostingAmounts extends StatelessWidget {
  const TallyPostingAmounts({super.key, required this.posting});

  final Map<String, dynamic> posting;

  @override
  Widget build(BuildContext context) {
    final currency = posting['currency'];
    final debit = posting['debit'];
    final credit = posting['credit'];
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        if (debit != '0.00') Text('Debit $currency $debit'),
        if (credit != '0.00') Text('Credit $currency $credit'),
        if (debit == '0.00' && credit == '0.00') Text('$currency 0.00'),
      ],
    );
  }
}

class TallyStatusPill extends StatelessWidget {
  const TallyStatusPill(this.status, {super.key});

  final String status;

  static Color colorFor(String status) {
    switch (status.toUpperCase()) {
      case 'CONNECTED':
      case 'SUCCESS':
      case 'SUCCEEDED':
      case 'COMPLETED':
      case 'VERIFIED':
      case 'ACTIVE':
      case 'MATCHED':
      case 'IMPORTED':
        return const Color(0xFF15803D);
      case 'SYNCING':
      case 'RUNNING':
      case 'CLAIMED':
      case 'QUEUED':
      case 'PENDING':
      case 'MAPPING_REQUIRED':
      case 'UNVERIFIED':
      case 'PARTIAL':
      case 'OPTIONAL_PENDING':
        return const Color(0xFFB45309);
      case 'FAILED':
      case 'ERROR':
      case 'DISABLED':
      case 'CANCELLED':
      case 'MISMATCH':
        return const Color(0xFFB91C1C);
      default:
        return AppColors.grayFg;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = colorFor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        status.replaceAll('_', ' '),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

class TallyEmpty extends StatelessWidget {
  const TallyEmpty(this.message, {super.key, this.icon = Icons.inbox_outlined});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        children: [
          Icon(icon, size: 36, color: AppColors.textMuted),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}

class TallyErrorBox extends StatelessWidget {
  const TallyErrorBox(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Text(message, style: const TextStyle(color: Color(0xFF991B1B))),
    );
  }
}

class TallyConnectionDropdown extends StatelessWidget {
  const TallyConnectionDropdown({
    super.key,
    required this.connections,
    required this.value,
    required this.onChanged,
    this.prefixIcon,
  });

  final List<dynamic> connections;
  final int? value;
  final ValueChanged<int?>? onChanged;
  final Widget? prefixIcon;

  @override
  Widget build(BuildContext context) {
    if (connections.isEmpty) {
      return const TallyCard(
        child: Text(
          'No Tally company connected yet. Add the connector key in the Tally agent to start syncing.',
          style: TextStyle(color: AppColors.textMuted),
        ),
      );
    }
    return DropdownButtonFormField<int>(
      initialValue: connections.any((c) => c['id'] == value) ? value : null,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Tally company',
        prefixIcon: prefixIcon,
      ),
      items: connections
          .map(
            (c) => DropdownMenuItem<int>(
              value: c['id'] as int,
              child: Text(
                (c['name'] ?? c['external_id'] ?? 'Tally company').toString(),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: onChanged,
    );
  }
}

String tallyText(dynamic value, [String fallback = 'Not provided']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

String? tallyReceivablesCoverageText(Object? coverage) {
  if (coverage is! Map || coverage['scope'] == 'COMPLETE') return null;
  final eligible = coverage['eligible_ledgers'];
  final verified = coverage['verified_ledgers'];
  if (eligible is! int || eligible < 1 || verified is! int) return null;
  final asOf = coverage['as_of'];
  final totals = coverage['verified_by_currency'];
  return [
    '$verified of $eligible ledgers verified',
    if (asOf is String) 'As of ${tallyDate(asOf)}',
    if (totals is List)
      for (final row in totals.whereType<Map>())
        'Verified subtotal · ${row['currency']} ${row['receivable']}',
  ].join('\n');
}

String tallyDate(dynamic value) {
  if (value == null) return 'Never';
  final parsed = DateTime.tryParse(value.toString());
  if (parsed == null) return value.toString();
  return DateFormat('d MMM yyyy, h:mm a').format(parsed.toLocal());
}

int tallyInt(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

bool tallyBool(dynamic value) => value == true || value?.toString() == 'true';
