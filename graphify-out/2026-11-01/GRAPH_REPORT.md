# Graph Report - stock_flow  (2026-11-01)

## Corpus Check
- 660 files · ~393,938 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 509 file(s) not represented in the graph (top: .dll 224, .gz 112, .so 42)

## Summary
- 5965 nodes · 13284 edges · 219 communities (142 shown, 77 thin omitted)
- Extraction: 93% EXTRACTED · 7% INFERRED · 0% AMBIGUOUS · INFERRED: 905 edges (avg confidence: 0.92)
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
- SettingsView
- TallyTestBase
- Mobile Repository Layer
- Item
- orders/tests.py
- .ReadAsync
- ItemAssignment.tsx
- package:flutter/services.dart
- Mobile Order Creation
- Mobile Agent Management
- Mobile Inventory & Sync
- customer_new_screen.dart
- Mobile Analytics Screen
- package:go_router/go_router.dart
- Mobile Stock Summary
- next
- react
- Mobile Bulk Import
- Mobile Item Creation Wizard
- Mobile Item Editing
- Mobile App Shell & Auth UI
- Mobile Test Fixtures
- ConnectionSettings
- items/new/page.tsx
- Mobile Size & Piece Math
- summary/page.tsx
- qr_print_select_screen.dart
- Mobile Order Item Selection
- Mobile Customer Detail
- Mobile Item Sync Store
- ImagePreview.tsx
- Mobile Hive Cache
- Mobile QR Label PDF
- Mobile Profile & Archives
- order_create_search_screen.dart
- Web Build Config
- accounts/views.py
- Order Edit Tests
- Django App Registry
- Task
- Mobile Customer Selection
- QR Label Fit Test
- Mobile Formatters
- agents/views.py
- item_analytics_screen.dart
- Mobile Domain Models
- item_categories_screen.dart
- Draft Order Tests
- Mobile Item Sync Service
- .admin_credentials
- Mobile Ordered Items
- Web Dependencies Manifest
- customers/views.py
- users_screen.dart
- Mobile Push Notifications
- ArchivedItemPurgeTests
- Mobile Route Registry
- List
- Mobile Dio API Client
- App.g.cs
- Mobile Theme
- utils_test.dart
- widgets_smoke_test.dart
- react
- Mobile Summary Tests
- react
- orderList/OrderList.tsx
- get_auth_header
- Mobile Order Flow Utils
- accounts/models.py
- devDependencies
- admin_abandoned_drafts_test.dart
- lucide-react
- types/item.ts
- Web Image Utilities
- package:flutter/material.dart
- FCM Token Tests
- Web Bulk Import
- Web Component Config
- admin_company
- Web TypeScript Config
- XmlTallyDataSourceTests
- dashboard/views.py
- Notification Resilience Tests
- Analytics Tests
- Mobile Price Input
- Customer Tests
- tally/serializers.py
- Edit Business Scope Tests
- Postgres Row Lock Tests
- tally/services.py
- measure_test.dart
- Agent Item QR Tests
- MainWindow
- order_status_packing_test.dart
- StockFlowTallyAgent.Infrastructure.csproj
- IReadOnlyList
- agent/order/new/[id]/[qr]/page.tsx
- Mobile Perf Utils
- Mobile Display Order Utils
- StockFlowTallyAgent.Core.Models
- Web Root Layout
- tally_data_viewer_screen.dart
- Web NPM Scripts
- Verify PIN Tests
- AnalyticsAgentBreakdownTests
- Mobile Text Symbols
- alert.tsx
- order_status_packing_test.dart
- tally_settings_screen.dart
- vitest
- agent_analytics_screen.dart
- ConnectorContextResult
- items_image_preview_test.dart
- agent_new_screen.dart
- Mobile App Config
- providers.dart
- Key Features
- AgentRegistrationTests
- AdminDraftRetrieveTests
- Stock Flow Mobile (Android Admin App)
- OrderSerializer
- Web Auth Middleware
- item_analytics_screen_test.dart
- Android MainActivity
- FakeHandler
- Web Size Constants
- OdbcTallyDataSource
- frontend/AGENTS.md
- AdminDraftAcceptTests
- Web PostCSS Config
- App.xaml.cs
- _SummaryScreenState
- String?
- Route /admin/users
- manage.py
- Yaak Password Request
- Django Project Package
- frontend/README.md
- stock_flow_admin
- AGENTS.md
- SizeRangeContext.tsx
- opencode.json
- TallyLedgerSerializer
- AdminDraftAcceptTests
- item-api.test.ts
- TallyAgent
- tally/views.py
- SyncLogEntry
- DashboardView
- Tally Fixes + Ledger-to-Customer Mapping - Progress Report
- Command
- BackendHttpError
- status_maps.dart
- StockFlowTallyAgent.Core/Class1.cs
- .RunTest
- AdminNonDraftActionTests
- UserControl
- lucide-react
- ConnectorMapResult
- ItemSyncService
- SimpleBrandSerializer
- CustomPainter
- AnalyticsScreen

## God Nodes (most connected - your core abstractions)
1. `get_auth_header()` - 115 edges
2. `react` - 113 edges
3. `lucide-react` - 98 edges
4. `cn()` - 81 edges
5. `Order` - 76 edges
6. `next` - 73 edges
7. `PageLoading()` - 71 edges
8. `Agent` - 69 edges
9. `StockFlowButton()` - 63 edges
10. `toastError()` - 63 edges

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

## Communities (219 total, 77 thin omitted)

### Community 0 - "Orders API & Lifecycle"
Cohesion: 0.04
Nodes (49): GET /orders/9/invoice (Invoive), POST /orders/1/add-item/ (Add Item), DELETE /orders/16/ (Delete order), POST /orders/ (Register orders), GET /orders/ (Show All orders), PATCH /orders/2/ (Partial Update), GET /orders/1 (Show 1 orders), admin_business() (+41 more)

### Community 1 - "Database Migrations"
Cohesion: 0.02
Nodes (61): Migration, Migration, Migration, Migration, Migration, Migration, Migration, Migration (+53 more)

### Community 2 - "Mobile Models & Domain Helpers"
Cohesion: 0.02
Nodes (124): access, action, address, agentAnalytics, agentName, agents, asInt, assignedItems (+116 more)

### Community 3 - "StockFlowButton"
Cohesion: 0.08
Nodes (91): DisplayOrderField(), DisplayOrderFieldProps, EditVariantRow(), ItemEditPage(), uid(), Step2AddColor(), Step1CommonDetails(), ASPECTS (+83 more)

### Community 4 - "Mobile Shared Widgets"
Cohesion: 0.02
Nodes (104): AnalyticsDateRangeBar, _AnalyticsDateRangeBarState, PasswordField, _PasswordFieldState, connectivityProvider, action, appImageDecodeSide, AppToast (+96 more)

### Community 5 - "Mobile Dashboard Screens"
Cohesion: 0.02
Nodes (114): _acceptDraft, _actingDrafts, activeCount, AdminTab, _agentDropdown, _agentFilter, _agents, _applyFilters (+106 more)

### Community 6 - "Mobile Order & Item Cards"
Cohesion: 0.02
Nodes (95): _FilterToggleChip, _OrderCardView, PageArrowButton, _PaginationBar, _UnreadFilterChip, CartListChildren, _ItemCardView, _ItemsSearchField (+87 more)

### Community 7 - "SettingsView"
Cohesion: 0.14
Nodes (13): ApiKeyBox, BackendUrlBox, BusinessText, CompanyNameBox, ConnectionStringBox, DsnBox, KeyHintText, StatusText (+5 more)

### Community 8 - "TallyTestBase"
Cohesion: 0.10
Nodes (11): assert_no_nullable_side_lock(), PostgresLockingRegressionTests, AuthorizationTests, FinalizeSyncTests, StaleRunSweepTests, StartSyncTests, SyncFlowTests, TallyTestBase (+3 more)

### Community 9 - "Mobile Repository Layer"
Cohesion: 0.02
Nodes (99): acceptDraft, active, addItem, agent, AgentRepo, allVariants, analytics, archived (+91 more)

### Community 10 - "Item"
Cohesion: 0.09
Nodes (23): PUT /items/2/ (Update 1 order), GET /items/size-ranges/ (Size Range), DELETE /items/1/ (Delete Item), POST /items/ (Register Items), PATCH /items/2/ (Partial Update), PUT /items/2/ (Update 1 item), GET /items/by-qr/ (Fetch With QR), GET /items/ (Show All Items) (+15 more)

### Community 11 - "orders/tests.py"
Cohesion: 0.04
Nodes (37): Command, BrandAdmin, Command, Brand, BrandSerializer, Meta, ItemCategory, Meta (+29 more)

### Community 12 - ".ReadAsync"
Cohesion: 0.15
Nodes (4): BackendErrorReader, BackendErrorReaderTests, PeekStream, PositionAtDispose

### Community 13 - "ItemAssignment.tsx"
Cohesion: 0.21
Nodes (12): AssignedItemsPDF(), AssignedItemsPDFProps, PDFVariant, styles, totalStock(), variantPieces(), ItemAssignmentProps, ScanMode (+4 more)

### Community 14 - "package:flutter/services.dart"
Cohesion: 0.15
Nodes (7): _beepPlayer, _playBeep, playConfirmBeep, playScanBeep, main, _new, _old

### Community 15 - "Mobile Order Creation"
Cohesion: 0.03
Nodes (66): _goBack, _messageScaffold, _addItem, build, _cardDecoration, _confirmMerge, createState, _customer (+58 more)

### Community 16 - "Mobile Agent Management"
Cohesion: 0.03
Nodes (68): _agent, AgentDetailScreen, _AgentDetailScreenState, agentId, agentName, _agents, _allVariants, _AssignScanSheet (+60 more)

### Community 17 - "Mobile Inventory & Sync"
Cohesion: 0.03
Nodes (71): active, _body, build, _categories, _category, _CategoryPickerSheet, _CategoryPickerSheetState, children (+63 more)

### Community 18 - "customer_new_screen.dart"
Cohesion: 0.08
Nodes (25): _addressCtrl, _agent, _agents, _contactCtrl, _contactRegex, createState, CustomerNewScreen, _CustomerNewScreenState (+17 more)

### Community 19 - "Mobile Analytics Screen"
Cohesion: 0.04
Nodes (52): _AnalyticsPreset, _applyCustom, _applyPreset, _body, build, _card, centered, createState (+44 more)

### Community 20 - "package:go_router/go_router.dart"
Cohesion: 0.03
Nodes (56): build, createState, dispose, _email, _error, ForgotScreen, _ForgotScreenState, _loading (+48 more)

### Community 21 - "Mobile Stock Summary"
Cohesion: 0.03
Nodes (57): _breakdownRow, cmp, _compareNumeric, ComputedSummary, computeSummary, _content, createState, dispose (+49 more)

### Community 22 - "next"
Cohesion: 0.06
Nodes (55): Profile(), CustomersPage(), Tab, AdminLayout(), AgentCustomersPage(), LeaderboardItem, LeaderboardProps, AdminsList() (+47 more)

### Community 23 - "react"
Cohesion: 0.07
Nodes (44): AdminNewOrderPage(), EditOrderPage(), QRPrintPage(), getAvailableSizeRanges(), getSizeGroupStock(), PriceCheckScannerPage(), NewOrder(), DeleteConfirmDialog() (+36 more)

### Community 24 - "Mobile Bulk Import"
Cohesion: 0.04
Nodes (46): _addRow, _BackendError, _backendErrors, _badge, BulkImportScreen, _BulkImportScreenState, _cellText, _clearAll (+38 more)

### Community 25 - "Mobile Item Creation Wizard"
Cohesion: 0.04
Nodes (51): _backFromForm, _blankVariant, build, _categories, _categoriesLoading, _category, _ColorCardTile, _CommonBadgeEdit (+43 more)

### Community 26 - "Mobile Item Editing"
Cohesion: 0.03
Nodes (57): _avatarBlock, backendId, build, _buildGroups, capitalized, _categories, _category, _confirmDeletePin (+49 more)

### Community 27 - "Mobile App Shell & Auth UI"
Cohesion: 0.08
Nodes (23): AuthAlert, AuthBranding, AuthCard, AuthSubmitButton, autofocus, build, children, controller (+15 more)

### Community 28 - "Mobile Test Fixtures"
Cohesion: 0.04
Nodes (43): agentDetailJson, agentJson, analyticsJson, asSyncItem, binding, customerJson, customerRequirementsJson, dioAdapter (+35 more)

### Community 29 - "ConnectionSettings"
Cohesion: 0.09
Nodes (28): ITallySyncClient, SyncStartResult, Message, Status, Success, SyncId, UploadBatchResult, Duplicate (+20 more)

### Community 30 - "items/new/page.tsx"
Cohesion: 0.18
Nodes (18): blankVariant(), Props, ColorCard(), Props, ColorListScreen(), Props, Props, CommonDetailsBadge() (+10 more)

### Community 31 - "Mobile Size & Piece Math"
Cohesion: 0.04
Nodes (45): kGentsSizes, kKidsSizes, kSizeRangePieceCount, kSizeRangeToSizes, null, pieceCountFor, singleSizeRangeFor, build (+37 more)

### Community 32 - "summary/page.tsx"
Cohesion: 0.21
Nodes (14): ComputedSummary, computeSummary(), formatCurrency(), getPieceCount(), getSortName(), ItemSummary, normalizeAdminItem(), SINGLE_SIZE_PIECE_COUNT (+6 more)

### Community 33 - "qr_print_select_screen.dart"
Cohesion: 0.05
Nodes (36): QrLabel, _buildPdf, _category, createState, _error, _fabric, initState, _itemName (+28 more)

### Community 34 - "Mobile Order Item Selection"
Cohesion: 0.05
Nodes (42): _autoSelectSizeGroup, _availableStock, _back, build, byType, _content, createState, customerId (+34 more)

### Community 35 - "Mobile Customer Detail"
Cohesion: 0.06
Nodes (33): _addressCtrl, _agent, _agents, _avatar, build, _colorFromId, _contactCtrl, createState (+25 more)

### Community 36 - "Mobile Item Sync Store"
Cohesion: 0.05
Nodes (30): adoptServerTime, applyStockRow, applyStockRows, archiveAfterDays, archiveCutoff, _box, check, clearStore (+22 more)

### Community 37 - "ImagePreview.tsx"
Cohesion: 0.10
Nodes (30): AdminAnalyticsPage(), AgentHorizontalBarChart(), AgentHorizontalBarChartProps, CustomerBarChart(), CustomerBarChartProps, ItemBarChart(), ItemBarChartProps, KpiTilesProps (+22 more)

### Community 38 - "Mobile Hive Cache"
Cohesion: 0.05
Nodes (34): AppCache, cacheBox, cacheBoxName, _cacheLog, clearAll, clearItemSync, clearSession, _evictOldest (+26 more)

### Community 39 - "Mobile QR Label PDF"
Cohesion: 0.05
Nodes (33): _buildPrintAllPage, buildQrLabelsPdf, _buildSinglePage, byteData, canvas, caption, category, displayOrder (+25 more)

### Community 40 - "Mobile Profile & Archives"
Cohesion: 0.05
Nodes (37): _login, _handleDelete, initState, _Action, _actionCard, _actionRow, _archivedItems, _archivedOrderRow (+29 more)

### Community 41 - "order_create_search_screen.dart"
Cohesion: 0.10
Nodes (21): _applyQuery, _backToOrder, _body, build, createState, customerId, _entries, _error (+13 more)

### Community 42 - "Web Build Config"
Cohesion: 0.06
Nodes (35): eslintConfig, engines, node, name, packageManager, private, version, config (+27 more)

### Community 43 - "accounts/views.py"
Cohesion: 0.10
Nodes (17): POST /auth/login/ (Login), PasswordResetToken, Meta, check_admin_pin(), LoginRequestSerializer, LoginResponseSerializer, UserCreateSerializer, Meta (+9 more)

### Community 44 - "Order Edit Tests"
Cohesion: 0.10
Nodes (5): AdminPerformCreateTests, get_auth_header(), OrderEditFlowTests, PatchGuardTests, UnpackedOrderItemsSuccessTests

### Community 45 - "Django App Registry"
Cohesion: 0.06
Nodes (11): AccountsConfig, AdminsConfig, AgentsConfig, BusinessConfig, CustomersConfig, DashboardConfig, ItemsConfig, NotificationConfig (+3 more)

### Community 46 - "Task"
Cohesion: 0.13
Nodes (4): CompanyMismatchException, ActualName, ExpectedName, XmlTallyDataSourceHttpTests

### Community 47 - "Mobile Customer Selection"
Cohesion: 0.03
Nodes (57): _appliedFrom, _appliedTo, _apply, _applying, build, busy, createState, _dateField (+49 more)

### Community 48 - "QR Label Fit Test"
Cohesion: 0.06
Nodes (25): a, concat, _contentStreams, _draw, _Drawn, kinds, _longName, main (+17 more)

### Community 49 - "Mobile Formatters"
Cohesion: 0.06
Nodes (26): activeFilterCount, _apiDate, archiveCountdownLabel, count, date, _displayDate, formatDate, formatDateShort (+18 more)

### Community 50 - "agents/views.py"
Cohesion: 0.05
Nodes (46): GET /admins/ (Show All Admins), PUT /agents/1/ (Update 1 Agent), POST /admins/ (Register Admin), GET /customers/ (Show All Customers), GET /agents/profile/2, GET /admins/1 (Show 1 Admin), GET /agents/ (Get All Agents), PATCH /customers/2/ (Partial Update) (+38 more)

### Community 51 - "item_analytics_screen.dart"
Cohesion: 0.08
Nodes (25): _applyRange, _body, build, createState, _data, _error, _fetch, _fetching (+17 more)

### Community 52 - "Mobile Domain Models"
Cohesion: 0.06
Nodes (35): Agent, AgentAnalyticsRow, AgentAnalyticsSummary, AgentItemVariant, AgentUser, AnalyticsData, AnalyticsKpis, AssignedItem (+27 more)

### Community 53 - "item_categories_screen.dart"
Cohesion: 0.07
Nodes (28): _categoryField, _addCard, _addCategory, _body, build, _busyId, _cancelEdit, _categories (+20 more)

### Community 54 - "Draft Order Tests"
Cohesion: 0.11
Nodes (5): AdminAbandonedDraftListTests, AdminDraftVisibilityTests, DraftOwnershipTests, DraftSweepTests, OrderIdsCountTests

### Community 55 - "Mobile Item Sync Service"
Cohesion: 0.06
Nodes (24): attach, _attached, _bootstrap, _delta, detach, didChangeAppLifecycleState, _handleFailure, _inFlight (+16 more)

### Community 56 - ".admin_credentials"
Cohesion: 0.09
Nodes (5): AdminProvisioningTests, AdminViewerTests, auth_header(), GroupAssignmentTests, TallyConnectorKeyTests

### Community 57 - "Mobile Ordered Items"
Cohesion: 0.04
Nodes (42): indexed, isOrderItemFullyPacked, sortOrderItemsUnpackedFirst, totalPieces, createState, customer, customerCount, customerName (+34 more)

### Community 58 - "Web Dependencies Manifest"
Cohesion: 0.07
Nodes (30): dependencies, axios, class-variance-authority, clsx, date-fns, heic2any, js-cookie, lucide-react (+22 more)

### Community 59 - "customers/views.py"
Cohesion: 0.04
Nodes (16): CustomerSerializer, Meta, bulk_import_customers(), CustomerPagination, DeviceToken, PushSubscription, _get_fcm_app(), send_fcm_to_user() (+8 more)

### Community 60 - "users_screen.dart"
Cohesion: 0.06
Nodes (36): AgentAnalyticsScreen, _AgentAnalyticsScreenState, DashboardScreen, _DashboardScreenState, ItemsScreen, _ItemsScreenState, OrderCreateScreen, _OrderCreateScreenState (+28 more)

### Community 61 - "Mobile Push Notifications"
Cohesion: 0.07
Nodes (20): _available, init, _initialized, instance, itemId, _local, message, notification (+12 more)

### Community 62 - "ArchivedItemPurgeTests"
Cohesion: 0.07
Nodes (11): Command, ArchivedItemRecord, purge_archived_items(), purge_threshold(), PurgeResult, cleanup_orphaned_media_task(), purge_archived_items_task(), ArchivedItemPurgeTests (+3 more)

### Community 64 - "List"
Cohesion: 0.07
Nodes (28): ISettingsRepository, SyncRunResult, Message, Status, Success, Ledger, ClosingBalance, ExternalId (+20 more)

### Community 65 - "Mobile Dio API Client"
Cohesion: 0.07
Nodes (20): ApiClient, ApiException, data, dio, _extractMessage, hasToken, init, isNetwork (+12 more)

### Community 67 - "Mobile Theme"
Cohesion: 0.08
Nodes (23): AppColors, AppTheme, border, cardBorder, dispatched, dispatchedBg, dispatchedFg, grayBg (+15 more)

### Community 68 - "utils_test.dart"
Cohesion: 0.07
Nodes (17): _item, main, name, price, type, _wrap, main, item (+9 more)

### Community 69 - "widgets_smoke_test.dart"
Cohesion: 0.07
Nodes (15): agent, agentWithAssignedItems, allVariants, assignedCount, container, main, mockAgentDetail, _name (+7 more)

### Community 70 - "react"
Cohesion: 0.06
Nodes (56): ForgotPassword(), Status, classifyError(), ERROR_MESSAGES, ErrorType, Login(), ResetPasswordForm(), ResetPasswordPage() (+48 more)

### Community 71 - "Mobile Summary Tests"
Cohesion: 0.08
Nodes (19): _allRenderedTexts, _expectNoMojibake, main, markers, out, container, lastEditLocation, main (+11 more)

### Community 72 - "react"
Cohesion: 0.12
Nodes (24): History(), Home(), Profile(), EditOrderPage(), EditOrderScannerPage(), LoadError, OrderDetailsPage(), OrderScannerPage() (+16 more)

### Community 73 - "orderList/OrderList.tsx"
Cohesion: 0.07
Nodes (46): AdminHomePage(), AdminHomePageContent(), SimpleAgent, Tab, OrderCard(), OrderCardProps, statusConfig, EMPTY_LABELS (+38 more)

### Community 74 - "get_auth_header"
Cohesion: 0.06
Nodes (9): AdminDraftItemLookupTests, CustomerRequirementsIsolationTests, CustomerRequirementsSuccessTests, get_auth_header(), _image_bytes(), ItemCreateMultipartAPITests, ItemEditMatrixAPITests, ItemSyncAPITests (+1 more)

### Community 75 - "Mobile Order Flow Utils"
Cohesion: 0.09
Nodes (19): availableSizeRanges, availableStockForSizeGroup, clear, computeDuplicateGroups, customerId, groups, itemName, map (+11 more)

### Community 76 - "accounts/models.py"
Cohesion: 0.06
Nodes (9): UserAdmin, AdminSerializer, Meta, AdminViewSet, TransportAdmin, TransportSerializer, Meta, IsAdminUser (+1 more)

### Community 77 - "devDependencies"
Cohesion: 0.11
Nodes (19): devDependencies, eslint, eslint-config-next, jsdom, openapi-typescript, tailwindcss, @tailwindcss/postcss, @testing-library/dom (+11 more)

### Community 78 - "admin_abandoned_drafts_test.dart"
Cohesion: 0.06
Nodes (21): customerName, draftOrderJson, draftsBody, expiresIn, main, container, main, mockDashboard (+13 more)

### Community 79 - "lucide-react"
Cohesion: 0.09
Nodes (37): InvoicePage(), urlToDataUrl(), OrderItem(), Props, OrderItemEditModal(), OrderItemEditModalProps, getAvailableSizeGroups(), getAvailableStockForSizeGroup() (+29 more)

### Community 80 - "types/item.ts"
Cohesion: 0.05
Nodes (76): Props, CustomerRequirementsPage(), ItemsPage(), MyItemsPage(), normalizeAgentItem(), getItemImage(), hasOutOfStockVariants(), ItemCard() (+68 more)

### Community 81 - "Web Image Utilities"
Cohesion: 0.19
Nodes (15): getCroppedFile(), getFitFile(), hasTransparency(), loadImage(), shrinkCanvas(), toFile(), computeShrinkSize(), JPEG_QUALITY (+7 more)

### Community 82 - "package:flutter/material.dart"
Cohesion: 0.04
Nodes (36): build, StockFlowApp, routerProvider, routeObserver, StockFlowButton, _analyticsPayload, container, main (+28 more)

### Community 83 - "FCM Token Tests"
Cohesion: 0.14
Nodes (3): DeviceTokenEndpointTests, get_auth_header(), SendFcmTaskTests

### Community 84 - "Web Bulk Import"
Cohesion: 0.15
Nodes (17): BackendError, BulkImportPage(), ColumnDef, COLUMNS, CustomerRow, EditableCell(), emptyRow(), ErrorMap (+9 more)

### Community 85 - "Web Component Config"
Cohesion: 0.11
Nodes (18): aliases, components, hooks, lib, ui, utils, iconLibrary, registries (+10 more)

### Community 86 - "admin_company"
Cohesion: 0.06
Nodes (23): TallyConnectorApiKey, Meta, admin_company(), IsTallyAgent, user_company_id(), TallyConnectorKeyCreateSerializer, TallyConnectorKeySerializer, Meta (+15 more)

### Community 87 - "Web TypeScript Config"
Cohesion: 0.11
Nodes (18): compilerOptions, allowJs, esModuleInterop, incremental, isolatedModules, jsx, lib, module (+10 more)

### Community 89 - "dashboard/views.py"
Cohesion: 0.07
Nodes (9): IsAdmin, IsAgent, IsSuperuser, BrandViewSet, AdminAnalyticsView, AdminDashboardView, ItemCategoryViewSet, ItemVariantViewSet (+1 more)

### Community 90 - "Notification Resilience Tests"
Cohesion: 0.18
Nodes (3): AnalyticsDraftTests, NotifyFailureResilienceTests, StockDepletionNotifyTests

### Community 92 - "Mobile Price Input"
Cohesion: 0.12
Nodes (14): decDigits, formatEditUpdate, hasDot, intDigits, kMaxItemPrice, kMaxPriceDecimalDigits, kMaxPriceIntegerDigits, out (+6 more)

### Community 93 - "Customer Tests"
Cohesion: 0.21
Nodes (3): CustomerCreateNotifyTests, CustomerListAdminTests, get_auth_header()

### Community 94 - "tally/serializers.py"
Cohesion: 0.07
Nodes (23): TallyRegistrationKey, Meta, TallySyncBatch, Meta, TallyAgentOptionSerializer, Meta, TallyAgentSummarySerializer, Meta (+15 more)

### Community 97 - "tally/services.py"
Cohesion: 0.05
Nodes (43): Meta, TallyBillOutstanding, Meta, TallyCustomerOutstanding, Meta, TallyLedger, TallyLedgerGroup, Meta (+35 more)

### Community 98 - "measure_test.dart"
Cohesion: 0.13
Nodes (11): _busyCount, deadline, main, navLabel, pump, _pumpUntil, sw, _tabTtc (+3 more)

### Community 99 - "Agent Item QR Tests"
Cohesion: 0.17
Nodes (4): AgentDeleteInfoTests, AgentItemAssignmentQRFlowTests, AgentItemAssignNotifyResilienceTests, get_auth_header()

### Community 100 - "MainWindow"
Cohesion: 0.11
Nodes (13): BtnAbout, BtnDashboard, BtnHistory, BtnSettings, MainContent, Window, MainWindow, Button (+5 more)

### Community 101 - "order_status_packing_test.dart"
Cohesion: 0.15
Nodes (12): container, _dy, _itemBJson, _itemEntryA, _itemEntryB, main, order, _packedOrderJson (+4 more)

### Community 102 - "StockFlowTallyAgent.Infrastructure.csproj"
Cohesion: 0.07
Nodes (27): net8.0-windows, coverlet.collector (6.0.0), Microsoft.Data.Sqlite (10.0.13), Microsoft.Extensions.DependencyInjection (10.0.13), Microsoft.Extensions.Hosting (10.0.13), Microsoft.Extensions.Logging.Abstractions (10.0.13), Microsoft.Extensions.Logging.Console (10.0.13), Microsoft.NET.Test.Sdk (17.8.0) (+19 more)

### Community 103 - "IReadOnlyList"
Cohesion: 0.08
Nodes (25): ITallyDataSource, BillAllocation, Amount, BillName, BillType, Voucher, AlterId, Date (+17 more)

### Community 104 - "agent/order/new/[id]/[qr]/page.tsx"
Cohesion: 0.16
Nodes (20): EditProductDetailPage(), ProductHeader(), ProductHeaderProps, ProductImage(), ProductImageProps, ProductInfo(), ProductInfoProps, QuantitySelector() (+12 more)

### Community 105 - "Mobile Perf Utils"
Cohesion: 0.17
Nodes (7): enabled, end, log, Perf, _releaseEnabled, start, _sw

### Community 106 - "Mobile Display Order Utils"
Cohesion: 0.17
Nodes (11): colorNumberLabel, compareItemNamesAsc, compareItemNamesDesc, n, _numRegex, parsed, ta, tb (+3 more)

### Community 107 - "StockFlowTallyAgent.Core.Models"
Cohesion: 0.07
Nodes (14): StockFlowTallyAgent.Tests, StockFlowTallyAgent.Core.Models, StockFlowTallyAgent.Infrastructure.Logging, StockFlowTallyAgent.Core.Interfaces, StockFlowTallyAgent.Infrastructure.Data, StockFlowTallyAgent.Infrastructure.Sync, StockFlowTallyAgent.Infrastructure.Odbc, StockFlowTallyAgent.Infrastructure.Http (+6 more)

### Community 108 - "Web Root Layout"
Cohesion: 0.24
Nodes (8): jakartha, metadata, RootLayout(), viewport, ServiceWorkerRegister(), AuthProvider(), initializeAuth(), sonner

### Community 109 - "tally_data_viewer_screen.dart"
Cohesion: 0.07
Nodes (26): build, _buildGroupsTab, _buildLedgersTab, _buildOutstandingTab, _buildSyncRunsTab, _connections, createState, dispose (+18 more)

### Community 110 - "Web NPM Scripts"
Cohesion: 0.20
Nodes (10): scripts, build, dev, lint, local, mobile, start, test (+2 more)

### Community 111 - "Verify PIN Tests"
Cohesion: 0.36
Nodes (3): get_auth_header(), make_admin(), VerifyPinTests

### Community 113 - "Mobile Text Symbols"
Cohesion: 0.22
Nodes (8): kArrow, kBullet, kEllipsis, kEmDash, kEnDash, kMiddleDot, kMultiply, kRupee

### Community 114 - "alert.tsx"
Cohesion: 0.42
Nodes (7): Alert(), AlertDescription(), AlertTitle(), alertVariants, AlertDestructive(), AlertDestructiveProps, class-variance-authority

### Community 115 - "order_status_packing_test.dart"
Cohesion: 0.10
Nodes (15): base, counter, deriveUsername, username, count, status, unpackedLineCount, every (+7 more)

### Community 116 - "tally_settings_screen.dart"
Cohesion: 0.09
Nodes (21): build, build, _busy, _connections, _copyRow, createState, _error, _generateKey (+13 more)

### Community 117 - "vitest"
Cohesion: 0.13
Nodes (7): compareByVariantOrder(), variantOrderValue(), archiveCountdownLabel(), qrcode, @testing-library/react, @vitejs/plugin-react, vitest

### Community 118 - "agent_analytics_screen.dart"
Cohesion: 0.09
Nodes (19): _agentList, _agentRow, _applyRange, _body, build, createState, _data, _error (+11 more)

### Community 119 - "ConnectorContextResult"
Cohesion: 0.50
Nodes (4): ConnectorContextResult, BusinessName, Message, Success

### Community 120 - "items_image_preview_test.dart"
Cohesion: 0.11
Nodes (15): categoryJson, container, entries, main, pumpInventory, stockItem, widgetText, base (+7 more)

### Community 121 - "agent_new_screen.dart"
Cohesion: 0.08
Nodes (21): AgentNewScreen, _AgentNewScreenState, _contactCtrl, createState, dispose, _emailCtrl, _emailRegex, _existingUsernames (+13 more)

### Community 122 - "Mobile App Config"
Cohesion: 0.33
Nodes (4): AppConfig, baseUrl, mediaDomain, resolveImageUrl

### Community 123 - "providers.dart"
Cohesion: 0.09
Nodes (14): container, init, Session, build, conn, _current, isOnline, login (+6 more)

### Community 124 - "Key Features"
Cohesion: 0.18
Nodes (10): Access Control, Admin Dashboard, Inventory Management, Key Features, Order Management, Sales Agent Tools, Stock Flow, Tech Stack (+2 more)

### Community 127 - "Stock Flow Mobile (Android Admin App)"
Cohesion: 0.25
Nodes (7): 1. Scaffold the Android platform, 2. Android manifest tweaks, 3. Dependencies, 4. Run / build, 5. Verify, Notes / known parity gaps, Stock Flow Mobile (Android Admin App)

### Community 128 - "OrderSerializer"
Cohesion: 0.14
Nodes (4): OrderItemSerializer, Meta, OrderSerializer, Meta

### Community 130 - "Web Auth Middleware"
Cohesion: 0.67
Nodes (3): config, isTokenExpired(), proxy()

### Community 131 - "item_analytics_screen_test.dart"
Cohesion: 0.15
Nodes (10): _analyticsPayload, container, _datePayload, enterText, main, payload, _pickDate, pumpAndSettle (+2 more)

### Community 133 - "FakeHandler"
Cohesion: 0.35
Nodes (3): FakeHandler, Calls, TallyBackendClientTests

### Community 135 - "OdbcTallyDataSource"
Cohesion: 0.11
Nodes (12): CompanyInfo, Address, Email, Gstin, Guid, Name, Phone, OdbcTallyDataSource (+4 more)

### Community 136 - "frontend/AGENTS.md"
Cohesion: 0.40
Nodes (3): Architecture, Commands, Conventions

### Community 141 - "App.xaml.cs"
Cohesion: 0.13
Nodes (6): StockFlowTallyAgent.Infrastructure, StockFlowTallyAgent.Desktop.Services, StockFlowTallyAgent.Desktop, Application, App, Class1

### Community 143 - "String?"
Cohesion: 0.17
Nodes (9): container, itemId, lastOrderedLocation, main, pumpAndSettle, pumpItemsRouter, pumpOrderedRouter, pumpWidget (+1 more)

### Community 144 - "Route /admin/users"
Cohesion: 0.20
Nodes (9): _body, _deleteAgent, _saveDetails, build, _body, _delete, _save, build (+1 more)

### Community 182 - "SizeRangeContext.tsx"
Cohesion: 0.11
Nodes (25): AdminNewOrderLayout(), NoLayout(), MainLayout(), OrderLayout(), NavBar(), NavButton(), OrderFlowContext, OrderFlowContextValue (+17 more)

### Community 185 - "TallyLedgerSerializer"
Cohesion: 0.32
Nodes (4): TallyLedgerSerializer, Meta, LedgerLinkView, LedgerUnlinkView

### Community 187 - "item-api.test.ts"
Cohesion: 0.36
Nodes (4): clearFormDataContentType(), itemToFormData(), objectToFormData(), appendFormData()

### Community 188 - "TallyAgent"
Cohesion: 0.09
Nodes (17): TallyAgentAdmin, TallyAgentGroupAssignmentAdmin, TallyBillOutstandingAdmin, TallyCompanyConnectionAdmin, TallyConnectorApiKeyAdmin, TallyCustomerOutstandingAdmin, TallyLedgerAdmin, TallyLedgerGroupAdmin (+9 more)

### Community 189 - "tally/views.py"
Cohesion: 0.06
Nodes (51): _bearer_token(), TallyAgentAuthentication, TallyApiKeyAuthentication, TallyAgentGroupAssignment, Meta, IsTallyAdmin, IsTallyConnector, AgentRegistrationSerializer (+43 more)

### Community 190 - "SyncLogEntry"
Cohesion: 0.10
Nodes (14): IFileLogger, LogFilePath, CompanyNotFoundException, SyncLogEntry, Action, Id, Message, RecordCount (+6 more)

### Community 192 - "DashboardView"
Cohesion: 0.17
Nodes (13): ActivityText, CompanyText, DsnText, LastSyncText, LastTestedText, RegistrationText, StateText, StatusText (+5 more)

### Community 193 - "Tally Fixes + Ledger-to-Customer Mapping - Progress Report"
Cohesion: 0.18
Nodes (10): Auto-Link Service (`backend/apps/tally/services.py`), Files Modified, Model Changes (`backend/apps/tally/models.py`), Part 2: Ledger-to-Customer Mapping Design, Part 3: Mobile Admin (Not Implemented Per Rules), Tally Agent (`tally-agent/.../Odbc/OdbcTallyDataSource.cs`), Tally Fixes + Ledger-to-Customer Mapping - Progress Report, Unit Tests (`tally-agent/tests/StockFlowTallyAgent.Tests/OdbcTallyDataSourceTests.cs`) (+2 more)

### Community 196 - "BackendHttpError"
Cohesion: 0.25
Nodes (8): BackendHttpError, ContentType, Detail, IsHtml, Message, Operation, ReasonPhrase, StatusCode

### Community 197 - "status_maps.dart"
Cohesion: 0.25
Nodes (5): from, OrderStatus, statusBadgeColors, statusBarColor, unknown

### Community 204 - "UserControl"
Cohesion: 0.29
Nodes (5): LogsGrid, StatusText, UserControl, TextBlock, DataGrid

### Community 205 - "lucide-react"
Cohesion: 0.06
Nodes (38): Page(), SettingsPage(), Tab, Page(), OrderDetailHeader(), OrderDetailHeaderProps, BrandsList(), TransportsList() (+30 more)

### Community 206 - "ConnectorMapResult"
Cohesion: 0.33
Nodes (6): ConnectorMapResult, BusinessName, CompanyName, Identifier, Message, Success

### Community 207 - "ItemSyncService"
Cohesion: 0.40
Nodes (4): Delta Sync with Checksum Reconcile, ItemStore, ItemSyncData, ItemSyncService

## Knowledge Gaps
- **2087 isolated node(s):** `stock_flow_backend`, `date-fns`, `react-dom`, `sharp`, `web-push` (+2082 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 3082 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **77 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Order` connect `orderList/OrderList.tsx` to `accounts/views.py`, `Mobile Domain Models`, `next`, `lucide-react`?**
  _High betweenness centrality (0.301) - this node is a cross-community bridge._
- **What connects `stock_flow_backend`, `date-fns`, `react-dom` to the rest of the system?**
  _2087 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `Orders API & Lifecycle` be split into smaller, more focused modules?**
  _Cohesion score 0.042667509481668774 - nodes in this community are weakly interconnected._
- **Why does `Stock Flow Three-Tier Architecture` connect `Mobile Domain Models` to `Orders API & Lifecycle`, `orderList/OrderList.tsx`?**
  _High betweenness centrality (0.223) - this node is a cross-community bridge._
- **Should `Database Migrations` be split into smaller, more focused modules?**
  _Cohesion score 0.019743217054263566 - nodes in this community are weakly interconnected._
- **Why does `Order` connect `Orders API & Lifecycle` to `OrderSerializer`, `Item`, `orders/tests.py`, `Order Edit Tests`, `agents/views.py`, `Mobile Domain Models`, `Draft Order Tests`, `AdminDraftAcceptTests`, `customers/views.py`, `ArchivedItemPurgeTests`, `get_auth_header`, `dashboard/views.py`, `Analytics Tests`, `Customer Tests`, `Edit Business Scope Tests`, `Postgres Row Lock Tests`, `Agent Item QR Tests`, `AnalyticsAgentBreakdownTests`, `AdminDraftRetrieveTests`?**
  _High betweenness centrality (0.157) - this node is a cross-community bridge._
- **Should `Mobile Models & Domain Helpers` be split into smaller, more focused modules?**
  _Cohesion score 0.015503875968992248 - nodes in this community are weakly interconnected._