import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/api/api_client.dart';
import '../../core/config/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/perf.dart';
import '../../core/utils/piece_counts.dart';
import '../../core/utils/stock_validators.dart';
import '../../core/utils/text_symbols.dart';
import '../../data/catalogue_database.dart';
import '../../data/item_store.dart';
import '../../data/repositories.dart';
import '../../models/models.dart';
import '../../providers.dart';
import '../../shared/admin_shell.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/scan_beep.dart';
import '../../shared/widgets.dart';
import 'display_order.dart';
import 'catalogue_sync.dart';
import 'catalogue_image_cache.dart';
import 'item_sync_service.dart';

enum StockTab { inStock, outOfStock, ordered }

class UnpackedItem {
  const UnpackedItem({
    required this.id,
    required this.itemName,
    required this.itemType,
    required this.variantDisplayOrder,
    required this.quantity,
    required this.sizeGroup,
    this.variantImage,
    required this.pieceCount,
  });
  final int id;
  final String itemName;
  final String itemType;
  final String variantDisplayOrder;
  final int quantity;
  final String sizeGroup;
  final String? variantImage;
  final int pieceCount;

  static UnpackedItem fromJson(Map<String, dynamic> j) => UnpackedItem(
        id: asInt(j['id']) ?? 0,
        itemName: s(j['item_name']),
        itemType: s(j['item_type']),
        variantDisplayOrder: s(j['variant_display_order']),
        quantity: asInt(j['quantity']) ?? 0,
        sizeGroup: s(j['size_group']),
        variantImage: j['variant_image'] as String?,
        pieceCount: asInt(j['piece_count']) ?? 1,
      );
}

class ItemsScreen extends ConsumerStatefulWidget {
  const ItemsScreen({super.key});

  @override
  ConsumerState<ItemsScreen> createState() => _ItemsScreenState();
}

class _ItemsScreenState extends ConsumerState<ItemsScreen> {
  final _firstContent = FirstContentTiming();
  StockTab _tab = StockTab.inStock;
  String _search = '';
  String? _qrFilter;
  ItemCategory? _category;
  List<ItemCategory> _categories = const [];
  final Set<int> _expanded = {};
  static const _pageSize = 40;
  int _visibleCount = _pageSize;
  bool _loading = true;
  bool _checkingInitialCatalogue = AppConfig.localCatalogue;
  bool _hasOrderedItems = false;
  String? _error;
  bool _hasMoreCatalogue = false;
  bool _hasRetainedCatalogue = false;
  bool _loadingMore = false;
  int? _catalogueTotal;
  (int, String)? _cataloguePublication;
  (StockTab, String, String, String)? _catalogueQuery;
  String? _displayedCatalogueOwner;
  int _catalogueRead = 0;
  Timer? _catalogueExpiry;
  Timer? _catalogueSearch;
  final _syncStatusChanges = Listenable.merge([
    ItemSyncService.instance.lastError,
    ItemSyncService.instance.syncing,
    ItemSyncService.instance.snapshotItems,
    CatalogueImageCache.instance.coverage,
  ]);

  bool get _showingRetainedStock =>
      AppConfig.localCatalogue &&
      _tab != StockTab.ordered &&
      _hasRetainedCatalogue &&
      _displayedCatalogueOwner == CatalogueSync.retainedOwner();

  List<ItemStockEntry> _itemRows = const [];
  List<ItemStockEntry> get _items {
    if (!AppConfig.localCatalogue && !CatalogueSync.isAgent) return _itemRows;
    if (AppConfig.localCatalogue && !_hasRetainedCatalogue &&
        ref.read(connectivityProvider).valueOrNull == false) {
      return const [];
    }
    final owner = _hasRetainedCatalogue
        ? CatalogueSync.retainedOwner()
        : CatalogueSync.owner();
    return owner != null && owner == _displayedCatalogueOwner
        ? _itemRows
        : const [];
  }

  set _items(List<ItemStockEntry> rows) => _itemRows = rows;
  List<UnpackedItem> _unpacked = const [];
  Map<String, List<String>> _orderGroups = const {};
  ({
    String owner,
    Future<List<ItemStockEntry>> response
  })? _liveCatalogueRequest;

  Future<List<ItemStockEntry>> _loadLiveCatalogue(String owner) async {
    final pending = _liveCatalogueRequest;
    if (pending?.owner == owner) return pending!.response;
    final request = (owner: owner, response: repos.item.liveStockList());
    _liveCatalogueRequest = request;
    try {
      return await request.response;
    } finally {
      if (identical(_liveCatalogueRequest, request)) {
        _liveCatalogueRequest = null;
      }
    }
  }

  @override
  void initState() {
    super.initState();
    Perf.start('items');
    if (AppConfig.localCatalogue || !CatalogueSync.isAgent) {
      ItemSyncService.instance.attach();
    }
    ItemSyncService.instance.revision.addListener(_onStoreChanged);
    ref.listenManual(connectivityProvider, (previous, next) {
      if (AppConfig.localCatalogue &&
          previous?.valueOrNull != next.valueOrNull) {
        unawaited(_readCatalogue());
      }
    });
    _load();
  }

  @override
  void dispose() {
    ItemSyncService.instance.revision.removeListener(_onStoreChanged);
    _catalogueExpiry?.cancel();
    _catalogueSearch?.cancel();
    super.dispose();
  }

  /// Re-reads the synced store whenever a sync round mutates it.
  void _onStoreChanged() {
    if (!mounted) return;
    if (AppConfig.localCatalogue) {
      unawaited(_readCatalogue());
      return;
    }
    if (CatalogueSync.isAgent) return;
    setState(() {
      _items = ItemStore.instance.entries();
      _loading = false;
      _error = null;
    });
  }

  Future<void> _readCatalogue({bool append = false}) async {
    final owner = CatalogueSync.retainedOwner();
    final tag = ++_catalogueRead;
    bool current() =>
        mounted &&
        tag == _catalogueRead &&
        CatalogueSync.retainedOwner() == owner;
    if (owner == null) {
      if (mounted) {
        setState(() {
          _items = const [];
          _catalogueTotal = null;
          _hasMoreCatalogue = false;
          _hasRetainedCatalogue = false;
          _loadingMore = false;
        });
      }
      return;
    }
    final search = _search.trim();
    final qr = _qrFilter ?? '';
    final category = _tab == StockTab.inStock ? _category?.name ?? '' : '';
    final tab = _tab;
    final query = (tab, search, qr, category);
    append = append && _catalogueQuery == query && _showingRetainedStock;
    final visible = _visibleCount;
    final items = append ? [..._items] : <ItemStockEntry>[];
    var before = items.lastOrNull?.id ?? (1 << 62);
    var publication = append ? _cataloguePublication : null;
    var catalogueTotal = append ? _catalogueTotal : null;
    var groups = _orderGroups;
    var matches =
        items.where((item) => _matchesStockTab(item, tab, groups, qr)).length;
    var more = false;
    int? expiry;
    final measureInitial = _checkingInitialCatalogue && Perf.enabled;
    final phase = measureInitial ? Stopwatch() : null;
    var readMicros = 0;
    var prepareMicros = 0;
    var pagesRead = 0;
    try {
      do {
        phase?.start();
        final cached = await CatalogueDatabase.instance.read(owner,
            limit: publication == null ? 2 * _pageSize : _pageSize,
            includeTotal: catalogueTotal == null,
            before: before,
            search: search,
            qr: qr,
            category: category);
        if (phase != null) {
          readMicros += phase.elapsedMicroseconds;
          phase.reset();
          pagesRead++;
        }
        if (!current()) return;
        if (cached == null) {
          items.clear();
          catalogueTotal = null;
          expiry = null;
          break;
        }
        final readPublication = (
          cached.state['slot'] as int,
          cached.state['cursor'] as String,
        );
        if (publication != null && readPublication != publication) {
          // A committed delta or replacement arrived between local pages.
          // Rebuild the visible window from that publication.
          await _readCatalogue();
          return;
        }
        publication = readPublication;
        phase?.start();
        catalogueTotal ??= cached.total;
        if (expiry == null) {
          final options = jsonDecode(cached.state['options'] as String)
              as Map<String, dynamic>;
          groups = _sizeGroups(options);
        }
        expiry = cached.state['expires_at'] as int;
        final rows = ItemSyncData.toEntries(cached.rows);
        items.addAll(rows);
        matches += rows
            .where((item) => _matchesStockTab(item, tab, groups, qr))
            .length;
        before = rows.lastOrNull?.id ?? before;
        more = cached.more;
        if (phase != null) {
          prepareMicros += phase.elapsedMicroseconds;
          phase.reset();
          phase.stop();
        }
      } while (more && tab != StockTab.ordered && matches <= visible);
    } catch (_) {
      if (!current()) return;
      expiry = null;
    }
    String? liveError;
    if (expiry == null && current()) {
      // A fresh restore or an unavailable offline grant can leave no readable
      // local catalogue even though the signed-in account has live access.
      items.clear();
      catalogueTotal = null;
      more = false;
      try {
        if (CatalogueSync.owner() == owner &&
            ref.read(connectivityProvider).valueOrNull != false) {
          final live = await _loadLiveCatalogue(owner);
          if (!current()) return;
          if (CatalogueSync.owner() == owner &&
              ref.read(connectivityProvider).valueOrNull != false) {
            items.addAll(live);
            catalogueTotal = live.length;
          }
        }
      } catch (error) {
        liveError = ApiClient.mapError(error).message;
      }
    }
    if (!current()) return;
    final retained =
        expiry != null && expiry > DateTime.now().millisecondsSinceEpoch;
    if (expiry != null && !retained) {
      items.clear();
      catalogueTotal = null;
    }
    _catalogueExpiry?.cancel();
    if (retained) {
      _catalogueExpiry = Timer(
          Duration(
              milliseconds: expiry - DateTime.now().millisecondsSinceEpoch),
          () {
        if (!mounted) return;
        setState(() {
          _items = const [];
          _catalogueTotal = null;
          _hasRetainedCatalogue = false;
        });
        unawaited(_readCatalogue());
      });
    }
    setState(() {
      _displayedCatalogueOwner = owner;
      _items = items;
      _catalogueTotal = catalogueTotal;
      _cataloguePublication = retained ? publication : null;
      _catalogueQuery = retained ? query : null;
      _orderGroups = groups;
      _hasMoreCatalogue = retained && more;
      _hasRetainedCatalogue = retained;
      _loadingMore = false;
      if (catalogueTotal != null || retained || liveError != null) {
        _loading = false;
        _error = liveError;
      }
    });
    if (items.isNotEmpty || retained) Perf.end('items', 'TTC');
    if (measureInitial) {
      Perf.log(
          'inventory:local',
          'pages=$pagesRead rows=${items.length} retained=$retained '
              'read=${readMicros}us prepare=${prepareMicros}us');
    }
  }

  Map<String, List<String>> _sizeGroups(Map<String, dynamic> options) => {
        for (final entry
            in (options['order_creation_sizes_by_type'] as Map? ?? const {})
                .entries)
          entry.key as String:
              List<String>.from(entry.value as List? ?? const []),
      };

  void _refreshCatalogueQuery() {
    if (!AppConfig.localCatalogue || _tab == StockTab.ordered) return;
    if (!_hasRetainedCatalogue && _catalogueTotal != null &&
        _displayedCatalogueOwner == CatalogueSync.owner()) {
      return;
    }
    _catalogueSearch?.cancel();
    _catalogueSearch = Timer(const Duration(milliseconds: 100), _readCatalogue);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // Items render instantly from the synced store (offline-safe); the network
    // round only brightens detail in the background.
    if (AppConfig.localCatalogue) {
      unawaited(ItemSyncService.instance.refreshIfNeeded());
      await _readCatalogue();
    } else if (CatalogueSync.isAgent) {
      final revision = ApiClient.commercialReadRevision.value;
      try {
        final visible = await repos.item.liveStockList();
        if (!mounted || revision != ApiClient.commercialReadRevision.value) {
          return;
        }
        setState(() {
          _displayedCatalogueOwner = CatalogueSync.owner();
          _items = visible;
          _loading = false;
        });
      } catch (error) {
        if (!mounted || revision != ApiClient.commercialReadRevision.value) {
          return;
        }
        setState(() {
          _loading = false;
          _error = ApiClient.mapError(error).message;
        });
        return;
      }
    } else {
      _items = ItemStore.instance.entries();
      Perf.end('items', 'TTC');
    }
    if (!mounted) return;
    if (_checkingInitialCatalogue) {
      setState(() => _checkingInitialCatalogue = false);
    }
    if (!AppConfig.localCatalogue && !CatalogueSync.isAgent) {
      unawaited(ItemSyncService.instance.refreshIfNeeded());
    }
    try {
      final results = await Future.wait([
        repos.order.unpacked(),
        if (!_showingRetainedStock || _orderGroups.isEmpty)
          repos.item.sizeRanges(),
      ]);
      final u = (results[0] as List)
          .map((e) => UnpackedItem.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
      if (mounted) {
        setState(() {
          _unpacked = u;
          _hasOrderedItems = true;
          if (results.length > 1 &&
              (!_showingRetainedStock || _orderGroups.isEmpty)) {
            _orderGroups = _sizeGroups(results[1] as Map<String, dynamic>);
          }
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (_tab == StockTab.ordered || !AppConfig.localCatalogue) {
            _error ??= ApiClient.mapError(e).message;
          }
          _loading = false;
        });
      }
    }
  }

  /// Pull-to-refresh / retry: re-reads live data and forces a sync round.
  Future<void> _refresh() async {
    await _load();
    if (AppConfig.localCatalogue || !CatalogueSync.isAgent) {
      ItemSyncService.instance.trigger(force: true);
    }
  }

  List<String> _groupsFor(String itemType) =>
      _orderGroups[
          (itemType == 'kids' || itemType == 'gents') ? itemType : 'gents'] ??
      const [];

  bool _isVariantOut(ItemVariantQR v, String itemType) => variantOutOfStock(
      sizes: v.sizes, itemType: itemType, orderGroups: _groupsFor(itemType));

  bool _isItemOut(ItemStockEntry item) => itemOutOfStock(
        variantSizes: item.variants.map((v) => v.sizes).toList(),
        itemType: item.type ?? 'gents',
        orderGroups: _groupsFor(item.type ?? 'gents'),
      );

  bool _matchesStockTab(ItemStockEntry item, StockTab tab,
      Map<String, List<String>> groups, String qr) {
    if (item.name.isEmpty) return false;
    final type = item.type ?? 'gents';
    final orderGroups = groups[type == 'kids' ? 'kids' : 'gents'] ?? const [];
    if (item.variants.isEmpty) return tab == StockTab.outOfStock && qr.isEmpty;
    final wantedQr = qr.toLowerCase();
    return item.variants.any((variant) {
      if (wantedQr.isNotEmpty &&
          !(variant.qrCode ?? '').toLowerCase().contains(wantedQr)) {
        return false;
      }
      final unavailable = variantOutOfStock(
          sizes: variant.sizes, itemType: type, orderGroups: orderGroups);
      return tab == StockTab.inStock ? !unavailable : unavailable;
    });
  }

  List<ItemStockEntry> get _filteredItems {
    final query = _search.trim().toLowerCase();
    final qr = _qrFilter?.toLowerCase() ?? '';
    final category = _tab == StockTab.inStock ? _category?.name : null;
    final inStock = _tab == StockTab.inStock;
    final result = <ItemStockEntry>[];
    for (final item in _items) {
      if (item.name.isEmpty ||
          (category != null && item.category != category) ||
          (query.isNotEmpty && !item.name.toLowerCase().contains(query))) {
        continue;
      }
      final variants = item.variants
          .where(
            (variant) =>
                _isVariantOut(variant, item.type ?? 'gents') != inStock,
          )
          .toList();
      if (variants.isEmpty && (inStock || item.variants.isNotEmpty)) continue;
      if (qr.isNotEmpty &&
          !variants.any(
            (variant) => (variant.qrCode ?? '').toLowerCase().contains(qr),
          )) {
        continue;
      }
      // The variants are immutable. Keep their identities for existing cards and image previews.
      result.add(variants.length == item.variants.length
          ? item
          : ItemStockEntry(
              id: item.id,
              name: item.name,
              type: item.type,
              category: item.category,
              price: item.price,
              image: item.image,
              variants: variants,
            ));
    }
    return result;
  }

  List<UnpackedItem> get _filteredOrdered {
    if (_search.trim().isEmpty) return _unpacked;
    final q = _search.trim().toLowerCase();
    return _unpacked
        .where((i) => i.itemName.toLowerCase().contains(q))
        .toList();
  }

  int get _inStockCount => _items.where((i) => !_isItemOut(i)).length;

  int get _outOfStockCount => _items.where((i) {
        final groups = _groupsFor(i.type ?? 'gents');
        return itemOutOfStock(
                variantSizes: i.variants.map((v) => v.sizes).toList(),
                itemType: i.type ?? 'gents',
                orderGroups: groups) ||
            itemPartiallyOutOfStock(
                variantSizes: i.variants.map((v) => v.sizes).toList(),
                itemType: i.type ?? 'gents',
                orderGroups: groups);
      }).length;

  bool get _hasActiveFilters =>
      _search.trim().isNotEmpty ||
      (_qrFilter?.isNotEmpty ?? false) ||
      (_tab == StockTab.inStock && _category != null);

  String get _filterSummary => [
        if (_tab == StockTab.inStock && _category != null)
          'Category: ${_category!.name}',
        if (_qrFilter != null)
          'QR: ${_qrFilter!.length > 12 ? _qrFilter!.substring(0, 12) : _qrFilter!}...',
        if (_search.isNotEmpty) 'Name: $_search',
      ].join(' • ');

  void _clearFilters() {
    setState(() {
      _search = '';
      _qrFilter = null;
      if (_tab == StockTab.inStock) _category = null;
      _visibleCount = _pageSize;
    });
    _refreshCatalogueQuery();
  }

  Future<List<ItemCategory>> _fetchCategories() async {
    final categories = await repos.item.categories();
    if (mounted) setState(() => _categories = categories);
    return categories;
  }

  Future<void> _openCategorySelector() async {
    final id = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _CategoryPickerSheet(
        selectedId: _category?.id,
        load: _fetchCategories,
      ),
    );
    if (!mounted || id == null) return;
    ItemCategory? picked;
    if (id != 0) {
      for (final category in _categories) {
        if (category.id == id) {
          picked = category;
          break;
        }
      }
      if (picked == null) return;
    }
    setState(() {
      _category = picked;
      _visibleCount = _pageSize;
    });
    _refreshCatalogueQuery();
  }

  void _selectTab(StockTab tab) {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      _visibleCount = _pageSize;
      _loadingMore = false;
    });
    if (AppConfig.localCatalogue && tab != StockTab.ordered) {
      _catalogueSearch?.cancel();
      unawaited(_readCatalogue());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isNotEmpty) _firstContent.submit('inventory', context);
    final isAgent = ref.watch(sessionProvider.select((s) => s?.user.role == 'AGENT'));
    if (AppConfig.localCatalogue) ref.watch(sessionProvider);
    final filtered =
        _tab == StockTab.ordered ? const <ItemStockEntry>[] : _filteredItems;
    final ordered = _filteredOrdered;
    final catalogueOwner = _hasRetainedCatalogue
        ? CatalogueSync.retainedOwner()
        : CatalogueSync.owner();
    final totalItems = !AppConfig.localCatalogue
        ? _items.length
        : _displayedCatalogueOwner == catalogueOwner ? _catalogueTotal : null;
    final stockCountsAvailable = _showingRetainedStock ||
        _items.isNotEmpty ||
        (!_checkingInitialCatalogue && !_loading && _error == null);

    return AdminScaffold(
      activePath: '/admin/items',
      title: isAgent ? 'Items' : 'Inventory',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
            child: Row(
              children: [
                const Text('Total Items',
                    style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF))),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.2)),
                  ),
                  child: Text(totalItems?.toString() ?? '—',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary)),
                ),
                const Spacer(),
                if (!isAgent) StockFlowButton(
                  label: 'Add',
                  icon: const Icon(Icons.add, size: 16, color: Colors.white),
                  onPressed: () => context.push('/admin/items/new'),
                  expand: false,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: _ItemsSearchField(
                    hint: _tab == StockTab.ordered
                        ? 'Search ordered items...'
                        : 'Search items...',
                    value: _search,
                    onChanged: (v) {
                      setState(() {
                        _search = v;
                        _visibleCount = _pageSize;
                      });
                      _refreshCatalogueQuery();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _openScanner(),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.qr_code_scanner,
                        size: 17, color: Color(0xFF6B7280)),
                  ),
                ),
              ],
            ),
          ),
          if (_hasActiveFilters)
            Container(
              margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.05),
                border:
                    Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _filterSummary,
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AppColors.primary),
                    ),
                  ),
                  InkWell(
                    onTap: _clearFilters,
                    child: const Icon(Icons.close,
                        size: 14, color: AppColors.primary),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  _TabChip(
                    label: stockCountsAvailable
                        ? 'Stock In ($_inStockCount)'
                        : 'Stock In',
                    active: _tab == StockTab.inStock,
                    onTap: () {
                      if (_tab == StockTab.inStock) {
                        _openCategorySelector();
                      } else {
                        _selectTab(StockTab.inStock);
                      }
                    },
                  ),
                  _TabChip(
                    label: stockCountsAvailable
                        ? 'Stock Out ($_outOfStockCount)'
                        : 'Stock Out',
                    active: _tab == StockTab.outOfStock,
                    onTap: () => _selectTab(StockTab.outOfStock),
                  ),
                  if (!isAgent)
                    _TabChip(
                      label: _hasOrderedItems
                          ? 'Ordered (${ordered.length})'
                          : 'Ordered',
                      active: _tab == StockTab.ordered,
                      onTap: () => _selectTab(StockTab.ordered),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          ListenableBuilder(
            listenable: _syncStatusChanges,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_hasRetainedCatalogue &&
                    (_loading && _items.isNotEmpty ||
                        ItemSyncService.instance.syncing.value))
                  const LinearProgressIndicator(minHeight: 2),
                if (ItemSyncService.instance.snapshotItems.value
                    case final int staged)
                  Text('Downloaded $staged items'),
                if (CatalogueImageCache.instance.coverage.value?.lowStorage == true)
                  const Text('Storage is low. Some item images may be unavailable offline.'),
                if (ItemSyncService.instance.lastError.value != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                    child: Row(
                      children: [
                        const Icon(Icons.cloud_off,
                            size: 13, color: Color(0xFFB45309)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${ItemSyncService.instance.lastError.value!}${_showingRetainedStock ? ' Showing last synced stock.' : ''}',
                            style: const TextStyle(
                                fontSize: 11, color: Color(0xFFB45309)),
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              ItemSyncService.instance.trigger(force: true),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 32),
                          ),
                          child: const Text('Retry',
                              style: TextStyle(
                                  fontSize: 11, color: Color(0xFFB45309))),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _checkingInitialCatalogue && _items.isEmpty
                ? const SizedBox.expand()
                : _loading && _items.isEmpty && !_showingRetainedStock
                ? const LoadingSkeleton(
                    layout: LoadingSkeletonLayout.stock,
                    label: 'Loading stock',
                    padding: EdgeInsets.fromLTRB(8, 4, 8, 0),
                  )
                : _error != null && _items.isEmpty && !_showingRetainedStock
                    ? EmptyState(
                        icon: Icons.cloud_off,
                        title: 'Could not load items',
                        subtitle: _error,
                        action: Align(
                          child: StockFlowButton(
                            label: 'Retry',
                            onPressed: _refresh,
                            expand: false,
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _refresh,
                        child: _tab == StockTab.ordered
                            ? _orderedList(ordered)
                            : _stockList(filtered),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _stockList(List<ItemStockEntry> filtered) {
    final isAgent = CatalogueSync.isAgent;
    if (filtered.isEmpty && !_hasMoreCatalogue) {
      return CartListChildren(children: [
        _emptyBox(
            'No items found',
            _hasActiveFilters
                ? 'Try a different search'
                : 'No items in this category')
      ]);
    }
    final visible = filtered.take(_visibleCount).toList(growable: false);
    final hasMore = _visibleCount < filtered.length || _hasMoreCatalogue;
    final indices = {
      for (final (index, item) in visible.indexed) item.id: index
    };
    return ListView.builder(
      key: PageStorageKey((_displayedCatalogueOwner, _tab)),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 96),
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: visible.length + (hasMore ? 1 : 0),
      findChildIndexCallback: (key) =>
          key is ValueKey<int> ? indices[key.value] : null,
      itemBuilder: (context, index) {
        if (index == visible.length) {
          if (_loadingMore) {
            return const LoadingSkeleton(
              layout: LoadingSkeletonLayout.stock,
              count: 1,
              inline: true,
              padding: EdgeInsets.zero,
              label: 'Loading more items',
            );
          }
          return StockFlowButton(
            label: _hasMoreCatalogue
                ? 'Show more'
                : 'Show More (${filtered.length - _visibleCount} remaining)',
            onPressed: () {
              final needsPage = _hasMoreCatalogue &&
                  filtered.length < _visibleCount + _pageSize;
              setState(() {
                _visibleCount += _pageSize;
                _loadingMore = needsPage;
              });
              if (needsPage) {
                _catalogueSearch?.cancel();
                unawaited(_readCatalogue(append: true));
              }
            },
            expand: false,
          );
        }
        final item = visible[index];
        return Padding(
          key: ValueKey(item.id),
          padding: const EdgeInsets.only(bottom: 8),
          child: _ItemCardView(
            item: item,
            liveImageOwner: AppConfig.localCatalogue && !_hasRetainedCatalogue
                ? _displayedCatalogueOwner
                : null,
            orderGroups: _groupsFor(item.type ?? 'gents'),
            expanded: _expanded.contains(item.id),
            onToggle: () => setState(() {
              if (_expanded.contains(item.id)) {
                _expanded.remove(item.id);
              } else {
                _expanded.add(item.id);
              }
            }),
            onEdit: isAgent ? null : () => context.push('/admin/items/edit/${item.id}'),
            onPrintAll: isAgent ? null : () =>
                context.push('/admin/items/qr-print?item=${item.id}'),
            onPrintQR: isAgent ? null : (qr) =>
                context.push('/admin/items/qr/${Uri.encodeComponent(qr)}'),
          ),
        );
      },
    );
  }

  Widget _orderedList(List<UnpackedItem> ordered) {
    if (ordered.isEmpty) {
      return CartListChildren(children: [
        _emptyBox('No ordered items', 'No unpacked items found'),
      ]);
    }
    final groups = <String, List<UnpackedItem>>{};
    for (final item in ordered) {
      (groups[item.itemName] ??= []).add(item);
    }
    final names = groups.keys.toList()..sort(compareItemNamesDesc);
    final indices = {for (final (index, name) in names.indexed) name: index};
    return ListView.builder(
      key: PageStorageKey((_displayedCatalogueOwner, StockTab.ordered)),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 96),
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: names.length,
      findChildIndexCallback: (key) =>
          key is ValueKey<String> ? indices[key.value] : null,
      itemBuilder: (context, index) {
        final name = names[index];
        final group = groups[name]!;
        return KeyedSubtree(
          key: ValueKey(name),
          child: OrderedGroupCard(
            group: group,
            onTap: () => context.push('/admin/items/ordered/${group.first.id}'),
          ),
        );
      },
    );
  }

  Widget _emptyBox(String title, String subtitle) => EmptyState(
        icon: Icons.shopping_bag_outlined,
        title: title,
        subtitle: subtitle,
        action: _hasActiveFilters
            ? Align(
                child: TextButton(
                  onPressed: _clearFilters,
                  child: const Text('Clear filters',
                      style: TextStyle(
                          fontSize: 13,
                          color: AppColors.primary,
                          fontWeight: FontWeight.w500)),
                ),
              )
            : null,
      );

  void _openScanner() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _QrScanSheet(
        onScanned: (qr) {
          Navigator.pop(ctx);
          setState(() {
            _qrFilter = qr;
            _visibleCount = _pageSize;
          });
          _refreshCatalogueQuery();
        },
      ),
    );
  }
}

/// Wraps ListView children for RefreshIndicator (mirrors a simple list).
class CartListChildren extends StatelessWidget {
  const CartListChildren({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 96),
      physics: const AlwaysScrollableScrollPhysics(),
      children: children,
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip(
      {required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: active ? const Color(0xFF111827) : const Color(0xFF6B7280),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryPickerSheet extends StatefulWidget {
  const _CategoryPickerSheet({
    required this.selectedId,
    required this.load,
  });

  final int? selectedId;
  final Future<List<ItemCategory>> Function() load;

  @override
  State<_CategoryPickerSheet> createState() => _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends State<_CategoryPickerSheet> {
  List<ItemCategory> _categories = const [];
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
      final categories = await widget.load();
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load categories';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SizedBox(
        height: 360,
        child: Column(
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFE5E7EB),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Filter by category',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827),
                  ),
                ),
              ),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const LoadingSkeleton(
        layout: LoadingSkeletonLayout.stock,
        label: 'Loading items in this category',
      );
    }
    if (_error != null) {
      return EmptyState(
        icon: Icons.cloud_off,
        title: _error!,
        subtitle: 'Check your connection and try again.',
        action: TextButton(
          onPressed: _load,
          child: const Text('Retry'),
        ),
      );
    }
    if (_categories.isEmpty) {
      return const EmptyState(
        icon: Icons.category_outlined,
        title: 'No categories yet',
        subtitle: 'Add a category when creating or editing an item.',
      );
    }
    return ListView(
      children: [
        ListTile(
          leading: const Icon(Icons.grid_view, size: 20),
          title: const Text('All Categories', style: TextStyle(fontSize: 14)),
          trailing: widget.selectedId == null
              ? const Icon(Icons.check, size: 18, color: AppColors.primary)
              : null,
          onTap: () => Navigator.pop(context, 0),
        ),
        const Divider(height: 1),
        for (final category in _categories)
          ListTile(
            leading: const Icon(Icons.label_outline, size: 20),
            title: Text(category.name, style: const TextStyle(fontSize: 14)),
            trailing: widget.selectedId == category.id
                ? const Icon(Icons.check, size: 18, color: AppColors.primary)
                : null,
            onTap: () => Navigator.pop(context, category.id),
          ),
      ],
    );
  }
}

class _ItemsSearchField extends StatelessWidget {
  const _ItemsSearchField(
      {required this.hint, required this.value, required this.onChanged});
  final String hint;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: TextField(
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
          prefixIcon:
              const Icon(Icons.search, size: 16, color: Color(0xFF9CA3AF)),
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide:
                BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Item card (mirrors components/items/ItemCard.tsx)
// ---------------------------------------------------------------------------

class _ItemCardView extends StatelessWidget {
  const _ItemCardView({
    required this.item,
    required this.liveImageOwner,
    required this.orderGroups,
    required this.expanded,
    required this.onToggle,
    required this.onEdit,
    required this.onPrintAll,
    required this.onPrintQR,
  });
  final ItemStockEntry item;
  final String? liveImageOwner;
  final List<String> orderGroups;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback? onEdit;
  final VoidCallback? onPrintAll;
  final void Function(String qr)? onPrintQR;

  bool get _itemOut => itemOutOfStock(
        variantSizes: item.variants.map((v) => v.sizes).toList(),
        itemType: item.type ?? 'gents',
        orderGroups: orderGroups,
      );

  @override
  Widget build(BuildContext context) {
    final variants = [...item.variants]..sort((a, b) =>
        variantOrderValue(a.displayOrder)
            .compareTo(variantOrderValue(b.displayOrder)));

    return Container(
      decoration: BoxDecoration(
        color: _itemOut
            ? const Color(0xFFFEF2F2)
            : expanded
                ? const Color(0xFFF9FAFB)
                : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color:
                _itemOut ? const Color(0xFFFECACA) : const Color(0xFFE5E7EB)),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF9FAFB),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFF3F4F6)),
                      ),
                    child: AppImage(item.image, iconSize: 20, liveImageOwner: liveImageOwner,
                        fallbackUrls: [
                          for (final variant in variants)
                            if (variant.image case final String url) url,
                        ],
                        previewEnabled: true),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF111827)),
                              ),
                            ),
                            if ((item.type ?? '').isNotEmpty) ...[
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF3F4F6),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                      color: const Color(0xFFE5E7EB)),
                                ),
                                child: Text(
                                  item.type!.toUpperCase(),
                                  style: const TextStyle(
                                      fontSize: 8,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF6B7280)),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${item.variants.length} variant${item.variants.length != 1 ? 's' : ''}',
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFF9CA3AF)),
                        ),
                      ],
                    ),
                  ),
                  if (onEdit != null) IconButton(
                    onPressed: onEdit,
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFF3F4F6),
                      foregroundColor: const Color(0xFF6B7280),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 15),
                  ),
                  if (onPrintAll != null) const SizedBox(width: 6),
                  if (onPrintAll != null) IconButton(
                    onPressed: onPrintAll,
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFF3F4F6),
                      foregroundColor: const Color(0xFF6B7280),
                    ),
                    icon: const Icon(Icons.qr_code, size: 15),
                  ),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 18,
                    color: const Color(0xFF6B7280),
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Column(
                children: [
                  for (var i = 0; i < variants.length; i++)
                    _VariantCardView(
                      variant: variants[i],
                      liveImageOwner: liveImageOwner,
                      index: i,
                      itemType: item.type ?? 'gents',
                      orderGroups: orderGroups,
                      onPrintQR: onPrintQR,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _VariantCardView extends StatelessWidget {
  const _VariantCardView({
    required this.variant,
    required this.liveImageOwner,
    required this.index,
    required this.itemType,
    required this.orderGroups,
    required this.onPrintQR,
  });
  final ItemVariantQR variant;
  final String? liveImageOwner;
  final int index;
  final String itemType;
  final List<String> orderGroups;
  final void Function(String qr)? onPrintQR;

  @override
  Widget build(BuildContext context) {
    final out = variantOutOfStock(
        sizes: variant.sizes, itemType: itemType, orderGroups: orderGroups);
    final ranges = sizeRangesWithStock(
        sizes: variant.sizes, itemType: itemType, orderGroups: orderGroups);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: out ? const Color(0xFFFEE2E2) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: out ? const Color(0xFFFECACA) : const Color(0xFFF3F4F6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                    width: 32,
                    height: 32,
                    child: AppImage(variant.image, previewEnabled: true, liveImageOwner: liveImageOwner)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      colorNumberLabel(variant.displayOrder, index + 1),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF374151)),
                    ),
                    if ((variant.qrCode ?? '').isNotEmpty)
                      Text(
                        variant.qrCode!.length > 10
                            ? '${variant.qrCode!.substring(0, 10)}...'
                            : variant.qrCode!,
                        style: const TextStyle(
                            fontSize: 9, color: Color(0xFF9CA3AF)),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 64,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final r in ranges)
                  _SizeStockChip(
                      sizeRange: r.sizeRange, stock: r.stock, disabled: out),
              ],
            ),
          ),
          if (onPrintQR != null && (variant.qrCode ?? '').isNotEmpty)
            Align(
              alignment: Alignment.bottomRight,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => onPrintQR!(variant.qrCode!),
                child: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.qr_code,
                      size: 12, color: Color(0xFF4B5563)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SizeStockChip extends StatelessWidget {
  const _SizeStockChip(
      {required this.sizeRange, required this.stock, required this.disabled});
  final String sizeRange;
  final int stock;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final piecesPerSet = pieceCountFor(sizeRange);
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      constraints: const BoxConstraints(minWidth: 80),
      decoration: BoxDecoration(
        color: disabled ? const Color(0xFFFEE2E2) : const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            sizeRange,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color:
                  disabled ? const Color(0xFF9CA3AF) : const Color(0xFF374151),
            ),
          ),
          Text(
            '$stock Sets',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color:
                  disabled ? const Color(0xFFF87171) : const Color(0xFF111827),
            ),
          ),
          Text(
            '$piecesPerSet pcs/set',
            style: const TextStyle(fontSize: 9, color: Color(0xFF9CA3AF)),
          ),
        ],
      ),
    );
  }
}

/// One ordered-item group card.
///
/// Cards are always tappable. Availability is decided by the detail screen's
/// live customer-requirements fetch (it shows "This item is no longer
/// available" for genuinely deleted items). Never gate a card here: the order
/// row's `item_name` is a snapshot captured at order time, so a local match
/// against the sync store's *current* names falsely blocks still-existing
/// items that were renamed after the order.
class OrderedGroupCard extends StatelessWidget {
  const OrderedGroupCard({super.key, required this.group, required this.onTap});
  final List<UnpackedItem> group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final first = group.first;
    final variantOrders = {
      for (final i in group)
        if (i.variantDisplayOrder.isNotEmpty) i.variantDisplayOrder
    }.toList()
      ..sort((a, b) => (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0));
    final totalQty = group.fold<int>(0, (s, i) => s + i.quantity);
    final pieceCount = first.pieceCount;

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(8),
              ),
              child: AppImage(first.variantImage, iconSize: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(first.itemName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF111827))),
                      ),
                      if (first.itemType.isNotEmpty) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF3F4F6),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(first.itemType.toUpperCase(),
                              style: const TextStyle(
                                  fontSize: 8,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF6B7280))),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (variantOrders.isNotEmpty)
                        Text('Color #${variantOrders.join(', #')}',
                            style: const TextStyle(
                                fontSize: 10, color: Color(0xFF9CA3AF))),
                      if (first.sizeGroup.isNotEmpty) ...[
                        const Text(kMiddleDot,
                            style: TextStyle(
                                fontSize: 10, color: Color(0xFFE5E7EB))),
                        Text('Size: ${first.sizeGroup}',
                            style: const TextStyle(
                                fontSize: 10, color: Color(0xFF9CA3AF))),
                      ],
                      const Text(kMiddleDot,
                          style: TextStyle(
                              fontSize: 10, color: Color(0xFFE5E7EB))),
                      Text('$totalQty $kMultiply $pieceCount pcs',
                          style: const TextStyle(
                              fontSize: 10, color: Color(0xFF9CA3AF))),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 16, color: Color(0xFFD1D5DB)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// QR scanner sheet
// ---------------------------------------------------------------------------

class _QrScanSheet extends StatefulWidget {
  const _QrScanSheet({required this.onScanned});
  final void Function(String qr) onScanned;

  @override
  State<_QrScanSheet> createState() => _QrScanSheetState();
}

class _QrScanSheetState extends State<_QrScanSheet> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: 420,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Scan QR code',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111827)),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: MobileScanner(
                    onDetect: (capture) {
                      if (_done) return;
                      final barcode = capture.barcodes.isNotEmpty
                          ? capture.barcodes.first
                          : null;
                      final raw = barcode?.rawValue;
                      if (raw != null && raw.isNotEmpty) {
                        playScanBeep();
                        _done = true;
                        widget.onScanned(raw);
                      }
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
