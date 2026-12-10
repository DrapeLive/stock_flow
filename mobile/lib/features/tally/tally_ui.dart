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

class TallyCard extends StatelessWidget {
  const TallyCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Material(color: Colors.transparent, child: child),
    );
  }
}

class TallySectionTitle extends StatelessWidget {
  const TallySectionTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final heading = Text(
      title,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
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
  const TallyMetricGrid({super.key, required this.children});

  final List<TallyMetricCard> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final minWidth = 124 * MediaQuery.textScalerOf(context).scale(13) / 13;
        final columns = ((constraints.maxWidth + gap) / (minWidth + gap))
            .floor()
            .clamp(1, 3);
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
  });

  final String label;
  final String value;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return TallyCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: AppColors.primary),
            const SizedBox(height: 8),
          ],
          Text(
            value,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppColors.grayFg),
          ),
        ],
      ),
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
  });

  final List<dynamic> connections;
  final int? value;
  final ValueChanged<int?>? onChanged;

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
      value: connections.any((c) => c['id'] == value) ? value : null,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Tally company'),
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
