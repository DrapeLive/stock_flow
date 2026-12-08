# Graph Report - stock_flow  (2026-10-24)

## Corpus Check
- 605 files · ~358,345 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 425 file(s) not represented in the graph (top: .dll 183, .gz 112, .so 28)

## Summary
- 5072 nodes · 10536 edges · 193 communities (126 shown, 67 thin omitted)
- Extraction: 95% EXTRACTED · 5% INFERRED · 0% AMBIGUOUS · INFERRED: 497 edges (avg confidence: 0.93)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `363d75c8`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- Orders API & Lifecycle
- Database Migrations
- Mobile Models & Domain Helpers
- StockFlowButton
- Mobile Shared Widgets
- Mobile Dashboard Screens
- Mobile Order & Item Cards
- orders/tests.py
- react
- Mobile Repository Layer
- Item
- Agent
- TransportsList.tsx
- QRPageContent.tsx
- package:flutter/services.dart
- Mobile Order Creation
- Mobile Agent Management
- Mobile Inventory & Sync
- customer_new_screen.dart
- Mobile Analytics Screen
- data/repositories.dart
- Mobile Stock Summary
- PageLoading
- Web Agent Order Types
- Mobile Bulk Import
- Mobile Item Creation Wizard
- Mobile Item Editing
- Mobile App Shell & Auth UI
- Mobile Test Fixtures
- Task
- agents/[id]/page.tsx
- Mobile Size & Piece Math
- ItemList.tsx
- qr_print_select_screen.dart
- Mobile Order Item Selection
- Mobile Customer Detail
- Mobile Item Sync Store
- ImagePreview.tsx
- Mobile Hive Cache
- Mobile QR Label PDF
- Mobile Profile & Archives
- Mobile Order QR Scanner
- Web Build Config
- accounts/views.py
- Order Edit Tests
- Django App Registry
- admin/order/status/[id]/page.tsx
- Mobile Customer Selection
- QR Label Fit Test
- Mobile Formatters
- agents/views.py
- item_analytics_screen.dart
- Mobile Domain Models
- item_categories_screen.dart
- Draft Order Tests
- Mobile Item Sync Service
- customers/views.py
- Mobile Ordered Items
- Web Dependencies Manifest
- notification/utils.py
- users_screen.dart
- Mobile Push Notifications
- ArchivedItemPurgeTests
- Mobile Route Registry
- package:flutter/material.dart
- Mobile Dio API Client
- App.g.cs
- Mobile Theme
- package:flutter_test/flutter_test.dart
- widgets_smoke_test.dart
- react
- Mobile Summary Tests
- agent/order/new/[id]/[qr]/page.tsx
- main.dart
- get_auth_header
- Mobile Order Flow Utils
- State
- devDependencies
- package:flutter_riverpod/flutter_riverpod.dart
- types/order.ts
- types/item.ts
- Web Image Utilities
- package:flutter/material.dart
- FCM Token Tests
- Web Bulk Import
- Web Component Config
- agent_detail_lazy_items_test.dart
- Web TypeScript Config
- Command
- items/edit/[id]/page.tsx
- Notification Resilience Tests
- Analytics Tests
- Mobile Price Input
- Customer Tests
- OrderSerializer
- Edit Business Scope Tests
- Postgres Row Lock Tests
- colorList.tsx
- Mobile Perf Integration Test
- Agent Item QR Tests
- MainWindow
- ../../shared/widgets.dart
- StockFlowTallyAgent.Infrastructure.csproj
- OrderSnapshotAfterPurgeAPITests
- Draft Reject Tests
- Mobile Perf Utils
- Mobile Display Order Utils
- StockFlowTallyAgent.Core.Models
- Web Root Layout
- package:go_router/go_router.dart
- Web NPM Scripts
- Verify PIN Tests
- AnalyticsAgentBreakdownTests
- Mobile Text Symbols
- BrandViewSet
- order_status_packing_test.dart
- VariantRow.tsx
- vitest
- alert.tsx
- SettingsView
- Route /admin/items
- DebuggerNonUserCodeAttribute
- Mobile App Config
- Session
- Key Features
- ImagePreview
- DraftTestBase
- Stock Flow Mobile (Android Admin App)
- AssignedItemsPDF.tsx
- Web Auth Middleware
- connectivityProvider
- Android MainActivity
- summary/page.tsx
- Web Size Constants
- _FirstOrNull
- frontend/AGENTS.md
- item_analytics_screen_test.dart
- Web PostCSS Config
- build
- agents/[id]/page.tsx
- OrderCreateItemScreen
- ItemVariantSize
- AdminDraftAcceptTests
- Yaak Password Request
- Django Project Package
- frontend/README.md
- stock_flow_admin
- AGENTS.md
- SizeRangeContext.tsx
- _SummaryScreenState
- opencode.json
- Order
- DashboardView
- AdminNonDraftActionTests
- StockFlowTallyAgent.Core/Class1.cs
- _startAdd

## God Nodes (most connected - your core abstractions)
1. `get_auth_header()` - 115 edges
2. `react` - 113 edges
3. `lucide-react` - 98 edges
4. `cn()` - 81 edges
5. `Order` - 76 edges
6. `next` - 73 edges
7. `PageLoading()` - 71 edges
8. `StockFlowButton()` - 63 edges
9. `toastError()` - 63 edges
10. `Agent` - 59 edges

## Surprising Connections (you probably didn't know these)
- `GET /admins/ (Show All Admins)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_9C3cAmMRvy.yaml → backend/apps/accounts/models.py
- `POST /admins/ (Register Admin)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_FjuFmjxnh9.yaml → backend/apps/accounts/models.py
- `GET /admins/1 (Show 1 Admin)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_JYKUD58Qbv.yaml → backend/apps/accounts/models.py
- `PATCH /admins/1/ (Partial Update)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_m3R8MSCQc6.yaml → backend/apps/accounts/models.py
- `DELETE /admins/4/ (Delete Admin)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_qxw2B3UMST.yaml → backend/apps/accounts/models.py

## Import Cycles
- None detected.

## Hyperedges (group relationships)
- **Incremental Stock Sync Pipeline** — mobile_lib_features_items_item_sync_service_itemsyncservice, mobile_lib_data_item_store_itemstore, backend_apps_items_views_itemviewset_items_sync, backend_apps_items_models_item, docs_incremental_stock_sync_report_catalog_updated_at_cursor [INFERRED 0.85]
- **Order Edit Reservation Cycle** — backend_apps_orders_views_starteditview, backend_apps_orders_views_saveeditview, backend_apps_orders_views_orderviewset_cancel_edit, backend_apps_orders_views_return_stock_for_item, backend_apps_orders_models_order [INFERRED 0.90]
- **Order Placement Stock Transaction** — backend_apps_orders_views_placeorderview, backend_apps_orders_views_stock_shortages, backend_apps_orders_views_deduct_stock_for_item, backend_apps_items_models_itemvariantsize, backend_apps_orders_models_orderitem, backend_apps_items_signals_update_item_stock_status [INFERRED 0.95]

## Communities (193 total, 67 thin omitted)

### Community 0 - "Orders API & Lifecycle"
Cohesion: 0.04
Nodes (53): GET /orders/9/invoice (Invoive), POST /orders/1/add-item/ (Add Item), DELETE /orders/16/ (Delete order), POST /orders/ (Register orders), GET /orders/ (Show All orders), PATCH /orders/2/ (Partial Update), GET /orders/1 (Show 1 orders), Command (+45 more)

### Community 1 - "Database Migrations"
Cohesion: 0.02
Nodes (57): Migration, Migration, Migration, Migration, Migration, Migration, Migration, Migration (+49 more)

### Community 2 - "Mobile Models & Domain Helpers"
Cohesion: 0.02
Nodes (124): access, action, address, agentAnalytics, agentName, agents, asInt, assignedItems (+116 more)

### Community 3 - "StockFlowButton"
Cohesion: 0.10
Nodes (71): Step2AddColor(), Step1CommonDetails(), CropModal(), blankVariant(), NewItemPage(), uid(), ItemCategoriesPage(), BrandDetailPage() (+63 more)

### Community 4 - "Mobile Shared Widgets"
Cohesion: 0.02
Nodes (89): action, appImageDecodeSide, AppToast, _avatarPalette, borderColor, borderRadius, color, _colorFromId (+81 more)

### Community 5 - "Mobile Dashboard Screens"
Cohesion: 0.02
Nodes (108): _acceptDraft, _actingDrafts, activeCount, AdminTab, _agentDropdown, _agentFilter, _agents, _applyFilters (+100 more)

### Community 6 - "Mobile Order & Item Cards"
Cohesion: 0.02
Nodes (97): _DonutPainter, _EmptyCardBody, _FilterToggleChip, _OrderCardView, PageArrowButton, _PaginationBar, _UnreadFilterChip, CartListChildren (+89 more)

### Community 7 - "orders/tests.py"
Cohesion: 0.06
Nodes (15): BrandAdmin, Command, Brand, BrandSerializer, Meta, ItemVariant, ItemVariantRequestSerializer, ItemVariantSizeRequestSerializer (+7 more)

### Community 8 - "react"
Cohesion: 0.10
Nodes (20): History(), Home(), EditOrderScannerPage(), OrderDetailsPage(), OrderScannerPage(), QRScanModalProps, LeaderboardItem, LeaderboardProps (+12 more)

### Community 9 - "Mobile Repository Layer"
Cohesion: 0.02
Nodes (84): acceptDraft, active, addItem, agent, AgentRepo, allVariants, analytics, archived (+76 more)

### Community 10 - "Item"
Cohesion: 0.07
Nodes (32): PUT /items/2/ (Update 1 order), GET /items/size-ranges/ (Size Range), DELETE /items/1/ (Delete Item), POST /items/ (Register Items), PATCH /items/2/ (Partial Update), PUT /items/2/ (Update 1 item), GET /items/by-qr/ (Fetch With QR), GET /items/ (Show All Items) (+24 more)

### Community 11 - "Agent"
Cohesion: 0.06
Nodes (23): GET /admins/ (Show All Admins), PUT /agents/1/ (Update 1 Agent), POST /admins/ (Register Admin), GET /agents/profile/2, GET /admins/1 (Show 1 Admin), GET /agents/ (Get All Agents), PATCH /admins/1/ (Partial Update), GET /agents/1/ (get 1 Agent) (+15 more)

### Community 12 - "TransportsList.tsx"
Cohesion: 0.19
Nodes (12): SettingsPage(), Tab, BrandsList(), TransportsList(), BrandAllResponse, BrandDeleteInfo, BrandFormData, BrandResponse (+4 more)

### Community 13 - "QRPageContent.tsx"
Cohesion: 0.18
Nodes (12): QRPrintPage(), Item, QRLabelPdf(), QRLabelPdfProps, styles, Variant, QRPrintItem, QRPrintPageContent() (+4 more)

### Community 14 - "package:flutter/services.dart"
Cohesion: 0.15
Nodes (7): _beepPlayer, _playBeep, playConfirmBeep, playScanBeep, main, _new, _old

### Community 15 - "Mobile Order Creation"
Cohesion: 0.03
Nodes (66): _goBack, _messageScaffold, _addItem, build, _cardDecoration, _confirmMerge, createState, _customer (+58 more)

### Community 16 - "Mobile Agent Management"
Cohesion: 0.03
Nodes (64): _agent, agentId, agentName, _agents, _allVariants, _AssignScanSheet, _AssignScanSheetState, _AssignTab (+56 more)

### Community 17 - "Mobile Inventory & Sync"
Cohesion: 0.03
Nodes (67): active, _body, build, _categories, _category, children, _clearFilters, createState (+59 more)

### Community 18 - "customer_new_screen.dart"
Cohesion: 0.04
Nodes (46): AgentNewScreen, _AgentNewScreenState, _contactCtrl, createState, dispose, _emailCtrl, _emailRegex, _existingUsernames (+38 more)

### Community 19 - "Mobile Analytics Screen"
Cohesion: 0.04
Nodes (52): _AnalyticsPreset, _applyCustom, _applyPreset, _body, build, _card, centered, createState (+44 more)

### Community 20 - "data/repositories.dart"
Cohesion: 0.04
Nodes (46): build, createState, dispose, _email, _error, ForgotScreen, _ForgotScreenState, _loading (+38 more)

### Community 21 - "Mobile Stock Summary"
Cohesion: 0.03
Nodes (57): _breakdownRow, cmp, _compareNumeric, ComputedSummary, computeSummary, _content, createState, dispose (+49 more)

### Community 22 - "PageLoading"
Cohesion: 0.10
Nodes (31): blankVariant(), CustomerRequirementsPage(), AdminNewOrderPage(), getAvailableSizeRanges(), getSizeGroupStock(), PriceCheckScannerPage(), NewOrder(), AdminCustomerSelect() (+23 more)

### Community 23 - "Web Agent Order Types"
Cohesion: 0.08
Nodes (43): AdminHomePage(), AdminHomePageContent(), SimpleAgent, Tab, OrderCard(), OrderCardProps, statusConfig, EMPTY_LABELS (+35 more)

### Community 24 - "Mobile Bulk Import"
Cohesion: 0.04
Nodes (46): _addRow, _BackendError, _backendErrors, _badge, BulkImportScreen, _BulkImportScreenState, _cellText, _clearAll (+38 more)

### Community 25 - "Mobile Item Creation Wizard"
Cohesion: 0.04
Nodes (50): _backFromForm, _blankVariant, build, _categories, _categoriesLoading, _category, _ColorCardTile, _CommonBadgeEdit (+42 more)

### Community 26 - "Mobile Item Editing"
Cohesion: 0.04
Nodes (46): _avatarBlock, backendId, build, _buildGroups, capitalized, _categories, _category, createState (+38 more)

### Community 27 - "Mobile App Shell & Auth UI"
Cohesion: 0.04
Nodes (37): build, StockFlowApp, routerProvider, AuthAlert, AuthBranding, AuthCard, AuthSubmitButton, autofocus (+29 more)

### Community 28 - "Mobile Test Fixtures"
Cohesion: 0.04
Nodes (43): agentDetailJson, agentJson, analyticsJson, asSyncItem, binding, customerJson, customerRequirementsJson, dioAdapter (+35 more)

### Community 29 - "Task"
Cohesion: 0.10
Nodes (16): ISettingsRepository, ITallyDataSource, ConnectionSettings, CompanyName, ConnectionString, Dsn, LastTestedAt, SyncLogEntry (+8 more)

### Community 30 - "agents/[id]/page.tsx"
Cohesion: 0.09
Nodes (32): Profile(), getColorFromId(), MyItemsPage(), normalizeAgentItem(), Profile(), ItemAssignment(), ItemAssignmentProps, ScanMode (+24 more)

### Community 31 - "Mobile Size & Piece Math"
Cohesion: 0.04
Nodes (43): kGentsSizes, kKidsSizes, kSizeRangePieceCount, kSizeRangeToSizes, null, pieceCountFor, singleSizeRangeFor, build (+35 more)

### Community 32 - "ItemList.tsx"
Cohesion: 0.12
Nodes (30): ItemsPage(), getItemImage(), hasOutOfStockVariants(), ItemCard(), ItemCardProps, filterItems(), ItemList(), ItemListProps (+22 more)

### Community 33 - "qr_print_select_screen.dart"
Cohesion: 0.05
Nodes (36): QrLabel, _buildPdf, _category, createState, _error, _fabric, initState, _itemName (+28 more)

### Community 34 - "Mobile Order Item Selection"
Cohesion: 0.05
Nodes (40): _autoSelectSizeGroup, _availableStock, _back, build, byType, _content, createState, customerId (+32 more)

### Community 35 - "Mobile Customer Detail"
Cohesion: 0.05
Nodes (40): _body, _deleteAgent, _saveDetails, build, _addressCtrl, _agent, _agents, _avatar (+32 more)

### Community 36 - "Mobile Item Sync Store"
Cohesion: 0.05
Nodes (33): Delta Sync with Checksum Reconcile, adoptServerTime, applyStockRow, applyStockRows, archiveAfterDays, archiveCutoff, _box, check (+25 more)

### Community 37 - "ImagePreview.tsx"
Cohesion: 0.09
Nodes (34): AdminAnalyticsPage(), AgentHorizontalBarChart(), AgentHorizontalBarChartProps, CustomerBarChart(), CustomerBarChartProps, ItemBarChart(), ItemBarChartProps, KpiTilesProps (+26 more)

### Community 38 - "Mobile Hive Cache"
Cohesion: 0.05
Nodes (34): AppCache, cacheBox, cacheBoxName, _cacheLog, clearAll, clearItemSync, clearSession, _evictOldest (+26 more)

### Community 39 - "Mobile QR Label PDF"
Cohesion: 0.05
Nodes (33): _buildPrintAllPage, buildQrLabelsPdf, _buildSinglePage, byteData, canvas, caption, category, displayOrder (+25 more)

### Community 40 - "Mobile Profile & Archives"
Cohesion: 0.05
Nodes (38): _login, _handleDelete, ItemEditScreen, _ItemEditScreenState, initState, _Action, _actionCard, _actionRow (+30 more)

### Community 41 - "Mobile Order QR Scanner"
Cohesion: 0.10
Nodes (21): _applyQuery, _backToOrder, _body, build, createState, customerId, _entries, _error (+13 more)

### Community 42 - "Web Build Config"
Cohesion: 0.06
Nodes (34): eslintConfig, engines, node, name, packageManager, private, version, config (+26 more)

### Community 43 - "accounts/views.py"
Cohesion: 0.10
Nodes (17): POST /auth/login/ (Login), PasswordResetToken, Meta, check_admin_pin(), LoginRequestSerializer, LoginResponseSerializer, UserCreateSerializer, Meta (+9 more)

### Community 44 - "Order Edit Tests"
Cohesion: 0.10
Nodes (5): AdminPerformCreateTests, get_auth_header(), OrderEditFlowTests, PatchGuardTests, UnpackedOrderItemsSuccessTests

### Community 45 - "Django App Registry"
Cohesion: 0.06
Nodes (10): AccountsConfig, AdminsConfig, AgentsConfig, BusinessConfig, CustomersConfig, DashboardConfig, ItemsConfig, NotificationConfig (+2 more)

### Community 46 - "admin/order/status/[id]/page.tsx"
Cohesion: 0.12
Nodes (22): Page(), Page(), OrderDetailHeader(), OrderDetailHeaderProps, OrderDetailHeader(), OrderDetailHeaderProps, OrderDetailItems(), OrderFooter() (+14 more)

### Community 47 - "Mobile Customer Selection"
Cohesion: 0.04
Nodes (40): _body, build, createState, _creating, _customers, _customerTile, _debounce, dispose (+32 more)

### Community 48 - "QR Label Fit Test"
Cohesion: 0.06
Nodes (25): a, concat, _contentStreams, _draw, _Drawn, kinds, _longName, main (+17 more)

### Community 49 - "Mobile Formatters"
Cohesion: 0.06
Nodes (26): activeFilterCount, _apiDate, archiveCountdownLabel, count, date, _displayDate, formatDate, formatDateShort (+18 more)

### Community 50 - "agents/views.py"
Cohesion: 0.06
Nodes (20): admin_business(), IsAdminOrSelfAgent, AgentItem, Meta, AgentItemListSerializer, AgentItemSerializer, Meta, AgentSerializer (+12 more)

### Community 51 - "item_analytics_screen.dart"
Cohesion: 0.03
Nodes (56): indexed, isOrderItemFullyPacked, sortOrderItemsUnpackedFirst, totalPieces, _agentList, _agentRow, _applyRange, _body (+48 more)

### Community 52 - "Mobile Domain Models"
Cohesion: 0.06
Nodes (33): Agent, AgentAnalyticsRow, AgentAnalyticsSummary, AgentItemVariant, AgentUser, AnalyticsData, AnalyticsKpis, AssignedItem (+25 more)

### Community 53 - "item_categories_screen.dart"
Cohesion: 0.07
Nodes (28): _categoryField, _addCard, _addCategory, _body, build, _busyId, _cancelEdit, _categories (+20 more)

### Community 54 - "Draft Order Tests"
Cohesion: 0.10
Nodes (5): AdminAbandonedDraftListTests, AdminDraftVisibilityTests, DraftOwnershipTests, DraftSweepTests, OrderIdsCountTests

### Community 55 - "Mobile Item Sync Service"
Cohesion: 0.06
Nodes (25): attach, _attached, _bootstrap, _delta, detach, didChangeAppLifecycleState, _handleFailure, _inFlight (+17 more)

### Community 56 - "customers/views.py"
Cohesion: 0.05
Nodes (21): GET /customers/ (Show All Customers), PATCH /customers/2/ (Partial Update), PUT /customers/2/ (Update 1Customer), DELETE /customers/2/ (Delete Admin), POST /customers/ (Register Customers), GET /customers/1 (Show 1 customers), Customer, CustomerSerializer (+13 more)

### Community 57 - "Mobile Ordered Items"
Cohesion: 0.05
Nodes (36): createState, customer, customerCount, customerName, _CustomerRow, _customers, _error, _ErrorState (+28 more)

### Community 58 - "Web Dependencies Manifest"
Cohesion: 0.07
Nodes (30): dependencies, axios, class-variance-authority, clsx, date-fns, heic2any, js-cookie, lucide-react (+22 more)

### Community 59 - "notification/utils.py"
Cohesion: 0.12
Nodes (8): PushSubscription, _get_fcm_app(), send_fcm_to_user(), send_push_to_user(), queue_safely(), RegisterDeviceTokenView, SaveSubscriptionView, UnregisterDeviceTokenView

### Community 60 - "users_screen.dart"
Cohesion: 0.05
Nodes (46): AgentAnalyticsScreen, _AgentAnalyticsScreenState, AnalyticsScreen, _AnalyticsScreenState, ItemAnalyticsScreen, _ItemAnalyticsScreenState, ItemsScreen, _ItemsScreenState (+38 more)

### Community 61 - "Mobile Push Notifications"
Cohesion: 0.07
Nodes (20): _available, init, _initialized, instance, itemId, _local, message, notification (+12 more)

### Community 62 - "ArchivedItemPurgeTests"
Cohesion: 0.09
Nodes (8): Command, ArchivedItemRecord, purge_archived_items(), PurgeResult, cleanup_orphaned_media_task(), purge_archived_items_task(), ArchivedItemPurgeTests, ArchivedItemsAPITests

### Community 64 - "package:flutter/material.dart"
Cohesion: 0.09
Nodes (14): routeObserver, from, OrderStatus, statusBadgeColors, statusBarColor, unknown, categoryJson, container (+6 more)

### Community 65 - "Mobile Dio API Client"
Cohesion: 0.08
Nodes (19): ApiClient, data, dio, _extractMessage, hasToken, init, isNetwork, kPerfStartKey (+11 more)

### Community 66 - "App.g.cs"
Cohesion: 0.21
Nodes (3): StockFlowTallyAgent.Desktop.Views, StockFlowTallyAgent.Desktop.Services, StockFlowTallyAgent.Desktop

### Community 67 - "Mobile Theme"
Cohesion: 0.08
Nodes (23): AppColors, AppTheme, border, cardBorder, dispatched, dispatchedBg, dispatchedFg, grayBg (+15 more)

### Community 68 - "package:flutter_test/flutter_test.dart"
Cohesion: 0.08
Nodes (12): _item, main, name, price, type, _wrap, main, main (+4 more)

### Community 69 - "widgets_smoke_test.dart"
Cohesion: 0.13
Nodes (4): container, main, _mockDashboard, settle

### Community 70 - "react"
Cohesion: 0.07
Nodes (48): ForgotPassword(), Status, classifyError(), ERROR_MESSAGES, ErrorType, Login(), ResetPasswordForm(), ResetPasswordPage() (+40 more)

### Community 71 - "Mobile Summary Tests"
Cohesion: 0.08
Nodes (19): _allRenderedTexts, _expectNoMojibake, main, markers, out, container, lastEditLocation, main (+11 more)

### Community 72 - "agent/order/new/[id]/[qr]/page.tsx"
Cohesion: 0.16
Nodes (22): EditProductDetailPage(), ProductHeader(), ProductHeaderProps, ProductImage(), ProductInfo(), ProductInfoProps, QuantitySelector(), QuantitySelectorProps (+14 more)

### Community 74 - "get_auth_header"
Cohesion: 0.06
Nodes (9): AdminDraftItemLookupTests, CustomerRequirementsIsolationTests, CustomerRequirementsSuccessTests, get_auth_header(), _image_bytes(), ItemCreateMultipartAPITests, ItemEditMatrixAPITests, ItemSyncAPITests (+1 more)

### Community 75 - "Mobile Order Flow Utils"
Cohesion: 0.09
Nodes (19): availableSizeRanges, availableStockForSizeGroup, clear, computeDuplicateGroups, customerId, groups, itemName, map (+11 more)

### Community 76 - "State"
Cohesion: 0.10
Nodes (26): AnalyticsDateRangeBar, _AnalyticsDateRangeBarState, PasswordField, _PasswordFieldState, _CustomerPickerSheet, _CustomerPickerSheetState, DashboardScreen, _DashboardScreenState (+18 more)

### Community 77 - "devDependencies"
Cohesion: 0.11
Nodes (19): devDependencies, eslint, eslint-config-next, jsdom, openapi-typescript, tailwindcss, @tailwindcss/postcss, @testing-library/dom (+11 more)

### Community 78 - "package:flutter_riverpod/flutter_riverpod.dart"
Cohesion: 0.06
Nodes (26): _analyticsPayload, container, main, includeAllTab, kDispatchedInList, _listBody, _listRows, main (+18 more)

### Community 79 - "types/order.ts"
Cohesion: 0.06
Nodes (51): EditOrderPage(), EditOrderPage(), LoadError, InvoicePage(), urlToDataUrl(), DeleteConfirmDialog(), DeleteConfirmDialogProps, OrderItemRow() (+43 more)

### Community 80 - "types/item.ts"
Cohesion: 0.10
Nodes (24): Props, itemApi, SizeRangeResponse, ApiError, parseErrorMessage(), CustomerRequirementCustomer, CustomerRequirementItem, CustomerRequirementResponse (+16 more)

### Community 81 - "Web Image Utilities"
Cohesion: 0.19
Nodes (15): getCroppedFile(), getFitFile(), hasTransparency(), loadImage(), shrinkCanvas(), toFile(), computeShrinkSize(), JPEG_QUALITY (+7 more)

### Community 82 - "package:flutter/material.dart"
Cohesion: 0.07
Nodes (20): StockFlowButton, main, main, container, main, pumpEditScreen, container, main (+12 more)

### Community 83 - "FCM Token Tests"
Cohesion: 0.13
Nodes (4): DeviceToken, DeviceTokenEndpointTests, get_auth_header(), SendFcmTaskTests

### Community 84 - "Web Bulk Import"
Cohesion: 0.15
Nodes (17): BackendError, BulkImportPage(), ColumnDef, COLUMNS, CustomerRow, EditableCell(), emptyRow(), ErrorMap (+9 more)

### Community 85 - "Web Component Config"
Cohesion: 0.11
Nodes (18): aliases, components, hooks, lib, ui, utils, iconLibrary, registries (+10 more)

### Community 86 - "agent_detail_lazy_items_test.dart"
Cohesion: 0.14
Nodes (11): agent, agentWithAssignedItems, allVariants, assignedCount, container, main, mockAgentDetail, _name (+3 more)

### Community 87 - "Web TypeScript Config"
Cohesion: 0.11
Nodes (18): compilerOptions, allowJs, esModuleInterop, incremental, isolatedModules, jsx, lib, module (+10 more)

### Community 89 - "items/edit/[id]/page.tsx"
Cohesion: 0.19
Nodes (14): DisplayOrderField(), DisplayOrderFieldProps, EditVariantRow(), ItemEditPage(), uid(), ASPECTS, Props, Accordion() (+6 more)

### Community 92 - "Mobile Price Input"
Cohesion: 0.12
Nodes (14): decDigits, formatEditUpdate, hasDot, intDigits, kMaxItemPrice, kMaxPriceDecimalDigits, kMaxPriceIntegerDigits, out (+6 more)

### Community 93 - "Customer Tests"
Cohesion: 0.21
Nodes (3): CustomerCreateNotifyTests, CustomerListAdminTests, get_auth_header()

### Community 94 - "OrderSerializer"
Cohesion: 0.13
Nodes (4): OrderItemSerializer, Meta, OrderSerializer, Meta

### Community 97 - "colorList.tsx"
Cohesion: 0.29
Nodes (10): Props, ColorCard(), Props, ColorListScreen(), Props, Props, CommonDetailsBadge(), Props (+2 more)

### Community 98 - "Mobile Perf Integration Test"
Cohesion: 0.13
Nodes (11): _busyCount, deadline, main, navLabel, pump, _pumpUntil, sw, _tabTtc (+3 more)

### Community 99 - "Agent Item QR Tests"
Cohesion: 0.17
Nodes (4): AgentDeleteInfoTests, AgentItemAssignmentQRFlowTests, AgentItemAssignNotifyResilienceTests, get_auth_header()

### Community 100 - "MainWindow"
Cohesion: 0.08
Nodes (19): BtnAbout, BtnDashboard, BtnHistory, BtnSettings, MainContent, Window, MainWindow, NavigationService (+11 more)

### Community 101 - "../../shared/widgets.dart"
Cohesion: 0.11
Nodes (17): _appliedFrom, _appliedTo, _apply, _applying, build, busy, createState, _dateField (+9 more)

### Community 102 - "StockFlowTallyAgent.Infrastructure.csproj"
Cohesion: 0.08
Nodes (22): net8.0-windows, coverlet.collector (6.0.0), Microsoft.Data.Sqlite (10.0.13), Microsoft.Extensions.DependencyInjection (10.0.13), Microsoft.Extensions.Hosting (10.0.13), Microsoft.Extensions.Logging.Abstractions (10.0.13), Microsoft.Extensions.Logging.Console (10.0.13), Microsoft.NET.Test.Sdk (17.8.0) (+14 more)

### Community 105 - "Mobile Perf Utils"
Cohesion: 0.17
Nodes (7): enabled, end, log, Perf, _releaseEnabled, start, _sw

### Community 106 - "Mobile Display Order Utils"
Cohesion: 0.17
Nodes (11): colorNumberLabel, compareItemNamesAsc, compareItemNamesDesc, n, _numRegex, parsed, ta, tb (+3 more)

### Community 107 - "StockFlowTallyAgent.Core.Models"
Cohesion: 0.05
Nodes (25): StockFlowTallyAgent.Infrastructure, StockFlowTallyAgent.Tests, StockFlowTallyAgent.Core.Models, StockFlowTallyAgent.Infrastructure.Logging, StockFlowTallyAgent.Core.Interfaces, StockFlowTallyAgent.Infrastructure.Data, StockFlowTallyAgent.Infrastructure.Odbc, CompanyInfo (+17 more)

### Community 108 - "Web Root Layout"
Cohesion: 0.24
Nodes (8): jakartha, metadata, RootLayout(), viewport, ServiceWorkerRegister(), AuthProvider(), initializeAuth(), sonner

### Community 109 - "package:go_router/go_router.dart"
Cohesion: 0.05
Nodes (29): ApiException, customerName, draftOrderJson, draftsBody, expiresIn, main, container, main (+21 more)

### Community 110 - "Web NPM Scripts"
Cohesion: 0.20
Nodes (10): scripts, build, dev, lint, local, mobile, start, test (+2 more)

### Community 111 - "Verify PIN Tests"
Cohesion: 0.36
Nodes (3): get_auth_header(), make_admin(), VerifyPinTests

### Community 113 - "Mobile Text Symbols"
Cohesion: 0.22
Nodes (8): kArrow, kBullet, kEllipsis, kEmDash, kEnDash, kMiddleDot, kMultiply, kRupee

### Community 115 - "order_status_packing_test.dart"
Cohesion: 0.08
Nodes (19): base, counter, deriveUsername, username, count, status, unpackedLineCount, container (+11 more)

### Community 116 - "VariantRow.tsx"
Cohesion: 0.33
Nodes (7): StockBadge(), StockBadgeProps, deriveSizeGroups(), VariantRow(), VariantRowProps, ItemVariantQR, SIZE_RANGE_TO_SIZES

### Community 117 - "vitest"
Cohesion: 0.11
Nodes (10): clearFormDataContentType(), itemToFormData(), objectToFormData(), appendFormData(), compareByVariantOrder(), variantOrderValue(), qrcode, @testing-library/react (+2 more)

### Community 118 - "alert.tsx"
Cohesion: 0.42
Nodes (7): Alert(), AlertDescription(), AlertTitle(), alertVariants, AlertDestructive(), AlertDestructiveProps, class-variance-authority

### Community 119 - "SettingsView"
Cohesion: 0.11
Nodes (13): IFileLogger, LogFilePath, CompanyNameBox, ConnectionStringBox, DsnBox, StatusText, UserControl, SettingsView (+5 more)

### Community 120 - "Route /admin/items"
Cohesion: 0.22
Nodes (8): _confirmDeletePin, _editHeader, _save, _commonStep, _submit, build, build, build

### Community 122 - "Mobile App Config"
Cohesion: 0.33
Nodes (4): AppConfig, baseUrl, mediaDomain, resolveImageUrl

### Community 124 - "Key Features"
Cohesion: 0.18
Nodes (10): Access Control, Admin Dashboard, Inventory Management, Key Features, Order Management, Sales Agent Tools, Stock Flow, Tech Stack (+2 more)

### Community 125 - "ImagePreview"
Cohesion: 0.15
Nodes (21): ProductImageProps, ImagePreview(), ImagePreviewProps, Button(), buttonVariants, Calendar(), CalendarDayButton(), Props (+13 more)

### Community 126 - "DraftTestBase"
Cohesion: 0.17
Nodes (5): AdminDraftEndToEndTests, AdminDraftRetrieveTests, AnalyticsDraftTests, DraftTestBase, PartialDispatchNotificationTests

### Community 127 - "Stock Flow Mobile (Android Admin App)"
Cohesion: 0.25
Nodes (7): 1. Scaffold the Android platform, 2. Android manifest tweaks, 3. Dependencies, 4. Run / build, 5. Verify, Notes / known parity gaps, Stock Flow Mobile (Android Admin App)

### Community 128 - "AssignedItemsPDF.tsx"
Cohesion: 0.43
Nodes (6): AssignedItemsPDF(), AssignedItemsPDFProps, PDFVariant, styles, totalStock(), variantPieces()

### Community 130 - "Web Auth Middleware"
Cohesion: 0.67
Nodes (3): config, isTokenExpired(), proxy()

### Community 131 - "connectivityProvider"
Cohesion: 0.67
Nodes (3): connectivityProvider, build, OfflineBanner

### Community 133 - "summary/page.tsx"
Cohesion: 0.21
Nodes (14): ComputedSummary, computeSummary(), formatCurrency(), getPieceCount(), getSortName(), ItemSummary, normalizeAdminItem(), SINGLE_SIZE_PIECE_COUNT (+6 more)

### Community 136 - "frontend/AGENTS.md"
Cohesion: 0.40
Nodes (3): Architecture, Commands, Conventions

### Community 137 - "item_analytics_screen_test.dart"
Cohesion: 0.07
Nodes (18): _analyticsPayload, container, _kpiTiles, main, _analyticsPayload, container, main, trendPaintFinder (+10 more)

### Community 141 - "build"
Cohesion: 0.50
Nodes (3): build, build, build

### Community 142 - "agents/[id]/page.tsx"
Cohesion: 0.08
Nodes (38): CustomersPage(), Tab, AdminLayout(), AgentCustomersPage(), AdminsList(), AgentsList(), CustomerList(), OrderSummaryProps (+30 more)

### Community 144 - "ItemVariantSize"
Cohesion: 0.06
Nodes (13): ItemVariantSize, Meta, CreateItemSerializer, ItemVariantSerializer, Meta, ItemVariantSizeSerializer, Meta, _purge_eligibility() (+5 more)

### Community 182 - "SizeRangeContext.tsx"
Cohesion: 0.11
Nodes (26): AdminNewOrderLayout(), NoLayout(), MainLayout(), OrderLayout(), NavBar(), NavButton(), OrderFlowContext, OrderFlowContextValue (+18 more)

### Community 192 - "DashboardView"
Cohesion: 0.39
Nodes (7): ActivityText, CompanyText, DsnText, LastTestedText, StatusText, UserControl, TextBlock

## Knowledge Gaps
- **1948 isolated node(s):** `stock_flow_backend`, `date-fns`, `react-dom`, `sharp`, `web-push` (+1943 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 2804 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **67 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Order` connect `Web Agent Order Types` to `Order`, `accounts/views.py`, `agents/[id]/page.tsx`, `types/order.ts`?**
  _High betweenness centrality (0.320) - this node is a cross-community bridge._
- **Are the 60 inferred relationships involving `Order` (e.g. with `GET /orders/9/invoice (Invoive)` and `POST /orders/1/add-item/ (Add Item)`) actually correct?**
  _`Order` has 60 INFERRED edges - model-reasoned connections that need verification._
- **What connects `stock_flow_backend`, `date-fns`, `react-dom` to the rest of the system?**
  _1948 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `Orders API & Lifecycle` be split into smaller, more focused modules?**
  _Cohesion score 0.03673225998807394 - nodes in this community are weakly interconnected._
- **Why does `Stock Flow Three-Tier Architecture` connect `Order` to `Orders API & Lifecycle`, `Web Agent Order Types`?**
  _High betweenness centrality (0.229) - this node is a cross-community bridge._
- **Should `Database Migrations` be split into smaller, more focused modules?**
  _Cohesion score 0.02071220930232558 - nodes in this community are weakly interconnected._
- **Why does `Order` connect `Order` to `Mobile Models & Domain Helpers`, `accounts/views.py`, `Mobile Domain Models`?**
  _High betweenness centrality (0.197) - this node is a cross-community bridge._