import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';

import '../../core/api/api_client.dart';
import '../../core/config/app_config.dart';
import '../../core/utils/status_maps.dart';
import '../../shared/widgets.dart';
import 'order_form.dart';

class OrderFormScreen extends StatefulWidget {
  const OrderFormScreen({super.key, required this.orderId});

  final int orderId;

  @override
  State<OrderFormScreen> createState() => _OrderFormScreenState();
}

class _OrderFormScreenState extends State<OrderFormScreen> {
  static const _previewLines = 6;
  late int _revision;
  OrderForm? _form;
  Future<Uint8List?>? _logoRequest;
  Uint8List? _logo;
  bool _loading = true;
  bool _busy = false;
  bool _expanded = false;

  bool get _current =>
      _revision == ApiClient.commercialReadRevision.value &&
      !ApiClient.commercialRefreshPending;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _revision = ApiClient.commercialReadRevision.value;
    final revision = _revision;
    setState(() {
      _form = null;
      _logo = null;
      _logoRequest = null;
      _loading = true;
      _expanded = false;
    });
    try {
      final response = await ApiClient.getCommercial<Map<String, dynamic>>(
        '/api/orders/${widget.orderId}/invoice/',
      );
      final form = OrderForm.fromJson(response.data!);
      if (!mounted || !_current || revision != _revision) return;
      final logoRequest = _loadLogo(form.brand['logo_url']);
      setState(() {
        _form = form;
        _logoRequest = logoRequest;
      });
      final logo = await logoRequest;
      if (mounted && _current && identical(_form, form)) {
        setState(() => _logo = logo);
      }
    } catch (_) {
      // Offer a retry without returning the user to order submission.
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
    }
  }

  Future<Uint8List?> _loadLogo(Object? url) async {
    try {
      final origin = Uri.parse(AppConfig.baseUrl);
      final uri = origin.resolve(url?.toString() ?? '');
      if (uri.scheme != origin.scheme ||
          uri.origin != origin.origin ||
          uri.userInfo.isNotEmpty ||
          !uri.path.startsWith('/media/brands/')) {
        return null;
      }
      final response = await ApiClient.dio.get<List<int>>(
        uri.path,
        options: Options(responseType: ResponseType.bytes),
      );
      final data = response.data;
      if (data != null && data.length <= 1024 * 1024) {
        return Uint8List.fromList(data);
      }
    } catch (_) {
      // The order content is available even when the logo isn't.
    }
    return null;
  }

  Future<void> _pdf({required bool share}) async {
    final form = _form;
    if (_busy || form == null || !_current) return;
    final revision = _revision;
    bool current() => mounted && _current && revision == _revision;
    setState(() => _busy = true);
    try {
      final logo = await _logoRequest;
      if (!current()) return;
      final bytes = await renderOrderForm(form, logo);
      if (!mounted || !current()) return;
      if (share) {
        final box = context.findRenderObject() as RenderBox?;
        await Printing.sharePdf(
          bytes: bytes,
          filename: form.filename,
          bounds:
              box == null ? null : box.localToGlobal(Offset.zero) & box.size,
        );
      } else {
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ValueListenableBuilder<int>(
            valueListenable: ApiClient.commercialReadRevision,
            builder: (_, __, ___) => Scaffold(
              appBar: AppBar(title: const Text('Purchase order PDF')),
              body: current()
                  ? PdfPreview(
                      build: (_) => bytes,
                      allowSharing: false,
                      allowPrinting: false,
                      canChangePageFormat: false,
                      canChangeOrientation: false,
                      pdfFileName: form.filename,
                    )
                  : const Center(
                      child: Text('Reopen the order form to continue.')),
            ),
          ),
        ));
      }
    } catch (_) {
      if (mounted && current()) {
        AppToast.error(context, 'Could not open the order PDF. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: ApiClient.commercialReadRevision,
        builder: (context, _, __) {
          final form = _current ? _form : null;
          return Scaffold(
            appBar: AppBar(
              title: const Text('Order form'),
              leading: BackButton(
                  onPressed: () =>
                      context.canPop() ? context.pop() : context.go('/admin')),
              actions: [
                IconButton(
                  tooltip: 'View PDF',
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  color: Theme.of(context).colorScheme.primary,
                  onPressed:
                      form == null || _busy ? null : () => _pdf(share: false),
                ),
              ],
            ),
            body: form == null
                ? Center(
                    child: _loading && _current
                        ? const CircularProgressIndicator()
                        : Column(mainAxisSize: MainAxisSize.min, children: [
                            const Text('Could not load the order form.'),
                            TextButton(
                                onPressed: _load, child: const Text('Retry')),
                          ]))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                    children: [
                      _summary(form),
                      const SizedBox(height: 12),
                      _items(form),
                      const SizedBox(height: 12),
                      _totals(form),
                    ],
                  ),
            bottomNavigationBar: form == null
                ? null
                : SafeArea(
                    minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Row(children: [
                      Expanded(
                          child: OutlinedButton.icon(
                        onPressed: _busy ? null : () => _pdf(share: false),
                        icon: const Icon(Icons.description_outlined),
                        label: const Text('View PDF'),
                      )),
                      const SizedBox(width: 8),
                      Expanded(
                          child: FilledButton.icon(
                        onPressed: _busy ? null : () => _pdf(share: true),
                        icon: const Icon(Icons.share_outlined),
                        label: Text(_busy ? 'Preparing…' : 'Share PDF'),
                      )),
                    ]),
                  ),
          );
        },
      );

  Widget _panel(Widget child) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.all(14),
      child: child,
    );
  }

  Widget _summary(OrderForm form) {
    final text = Theme.of(context).textTheme;
    final order = form.order;
    return _panel(
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        if (_logo case final Uint8List bytes) ...[
          Image.memory(bytes,
              width: 62,
              height: 62,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const SizedBox.shrink()),
          const SizedBox(width: 12),
        ],
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(form.brandName,
              style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          if (form.address.isNotEmpty)
            Text(form.address, style: text.bodyMedium),
        ])),
      ]),
      const Divider(height: 24),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
            child: Text('Order #${order.id}',
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
        if (form.date.isNotEmpty) Text(form.date, style: text.bodySmall),
      ]),
      if (order.status case final String status) ...[
        const SizedBox(height: 6),
        StatusBadge(OrderStatus.from(status)),
      ],
      const SizedBox(height: 16),
      _contact(Icons.person_outline, 'Customer', order.customer.name,
          order.customer.contact),
      if (order.agent.id != 0) ...[
        const SizedBox(height: 12),
        _contact(Icons.badge_outlined, 'Agent', order.agent.name,
            order.agent.contact),
      ],
    ]));
  }

  Widget _contact(IconData icon, String label, String name, String? phone) {
    final text = Theme.of(context).textTheme;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 22),
      const SizedBox(width: 12),
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: text.bodySmall),
        Text(name, style: text.titleSmall),
        if ((phone ?? '').isNotEmpty) Text(phone!),
      ])),
    ]);
  }

  Widget _items(OrderForm form) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final lines = form.order.items;
    return _panel(
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Ordered items',
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            Text('${lines.length} lines · ${form.pieces} pcs',
                style: text.bodySmall),
          ]),
      const SizedBox(height: 10),
      DecoratedBox(
        decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6)),
        child: _line(OrderForm.columns, heading: true),
      ),
      for (final line in (_expanded ? lines : lines.take(_previewLines))) ...[
        _line(form.cells(line)),
        const Divider(height: 1),
      ],
      if (lines.length > _previewLines)
        Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                  _expanded
                      ? 'Showing all ${lines.length} lines'
                      : 'Showing $_previewLines of ${lines.length} lines',
                  style: text.bodySmall),
              TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded ? 'Show fewer items' : 'View all items'),
              ),
            ]),
    ]));
  }

  Widget _line(List<String> cells, {bool heading = false}) {
    final style = Theme.of(context).textTheme.bodySmall;
    const widths = [25, 16, 20, 15, 24];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < cells.length; i++)
          Expanded(
              flex: widths[i],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(cells[i],
                    textAlign: i < 2 ? TextAlign.start : TextAlign.end,
                    style: heading
                        ? style?.copyWith(fontWeight: FontWeight.bold)
                        : style),
              )),
      ]),
    );
  }

  Widget _totals(OrderForm form) {
    Widget row(String label, String value, {bool bold = false}) {
      final theme = Theme.of(context).textTheme;
      final style = bold
          ? theme.titleLarge?.copyWith(fontWeight: FontWeight.w800)
          : theme.bodyLarge;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(label, style: style)),
          Text(value, textAlign: TextAlign.end, style: style),
        ]),
      );
    }

    return _panel(Column(children: [
      row('Subtotal', form.subtotal),
      row(form.taxLabel, form.tax),
      const Divider(),
      row('Order total', form.total, bold: true),
    ]));
  }
}
