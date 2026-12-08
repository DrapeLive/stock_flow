# Graph Report - stock_flow  (2026-11-02)

## Corpus Check
- 710 files · ~421,560 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 698 file(s) not represented in the graph (top: .dll 336, .gz 112, .so 70)

## Summary
- 6489 nodes · 14820 edges · 229 communities (150 shown, 79 thin omitted)
- Extraction: 92% EXTRACTED · 8% INFERRED · 0% AMBIGUOUS · INFERRED: 1127 edges (avg confidence: 0.92)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `363d75c8`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- orders/views.py
- Database Migrations
- Mobile Models & Domain Helpers
- AuthContext.tsx
- Mobile Shared Widgets
- Mobile Dashboard Screens
- Mobile Order & Item Cards
- String?
- .start_sync
- Mobile Repository Layer
- orders/tests.py
- Agent
- agent/order/new/[id]/page.tsx
- tally/views.py
- ArchivedItemPurgeTests
- Mobile Order Creation
- Mobile Agent Management
- Mobile Inventory & Sync
- agent_new_screen.dart
- Mobile Analytics Screen
- types/item.ts
- Mobile Stock Summary
- PageLoading
- Ledger
- Mobile Bulk Import
- Mobile Item Creation Wizard
- Mobile Item Editing
- accounts/views.py
- Mobile Test Fixtures
- ConnectionSettings
- agent/order/new/[id]/[qr]/page.tsx
- Mobile Size & Piece Math
- customers/views.py
- qr_print_select_screen.dart
- Mobile Order Item Selection
- Mobile Customer Detail
- Mobile Item Sync Store
- ImagePreview.tsx
- Mobile Hive Cache
- Mobile QR Label PDF
- Mobile Profile & Archives
- tally/serializers.py
- Web Build Config
- order_create_customer_screen.dart
- get_auth_header
- Django App Registry
- Task
- package:flutter/services.dart
- QR Label Fit Test
- SettingsView
- widgets_smoke_test.dart
- item_analytics_screen.dart
- Mobile Domain Models
- item_categories_screen.dart
- Draft Order Tests
- Mobile Item Sync Service
- .admin_credentials
- Mobile Ordered Items
- Web Dependencies Manifest
- TallyAgentGroupAssignment
- users_screen.dart
- Mobile Push Notifications
- analytics_date_range_bar.dart
- app_router.dart
- SyncLogEntry
- Mobile Dio API Client
- App.g.cs
- Mobile Theme
- customer_new_screen.dart
- stock_validators.dart
- Tally Fixes + Ledger-to-Customer Mapping - Progress Report
- summary_row_navigation_test.dart
- admin_company
- app/layout.tsx
- ItemEditMatrixAPITests
- ../../shared/widgets.dart
- package:flutter_riverpod/flutter_riverpod.dart
- devDependencies
- package:flutter_riverpod/flutter_riverpod.dart
- dispatch_invoice_review_screen.dart
- PageLoading
- Web Image Utilities
- ItemAssignment.tsx
- StockFlowButton
- Web Bulk Import
- Web Component Config
- auth/widgets.dart
- Web TypeScript Config
- IReadOnlyList
- Agent
- Notification Resilience Tests
- Analytics Tests
- Mobile Price Input
- Customer Tests
- formatters.dart
- XmlTallyDataSourceTests
- Postgres Row Lock Tests
- tally/services.py
- OrderSerializer
- Agent Item QR Tests
- .ledger
- order_edit_start_test.dart
- StockFlowTallyAgent.Infrastructure.csproj
- Voucher
- App.xaml.cs
- Mobile Perf Utils
- Mobile Display Order Utils
- StockFlowTallyAgent.Core.Models
- react
- tally_data_viewer_screen.dart
- Web NPM Scripts
- Verify PIN Tests
- OrderEditFlowTests
- Mobile Text Symbols
- ItemEditMatrixAPITests
- TallyTestBase
- TallyStockMasterConfiguration
- measure_test.dart
- DeviceTokenEndpointTests
- .ReadAsync
- order_flow_utils.dart
- AdminDraftAcceptTests
- Mobile App Config
- helpers.dart
- Key Features
- TallyInvoiceSyncJobSerializer
- AdminDraftRetrieveTests
- Stock Flow Mobile (Android Admin App)
- Item
- Web Auth Middleware
- item_analytics_screen_test.dart
- Android MainActivity
- package:go_router/go_router.dart
- Web Size Constants
- CompanyInfo
- frontend/AGENTS.md
- UserControl
- Web PostCSS Config
- order_status_packing_test.dart
- utils_test.dart
- pushInit.tsx
- ../core/theme/app_theme.dart
- TallyLedgerSerializer
- Yaak Password Request
- Django Project Package
- frontend/README.md
- stock_flow_admin
- AGENTS.md
- DispatchInvoiceSerializer
- vitest
- opencode.json
- OutboundInvoice
- FakeHandler
- agent_detail_lazy_items_test.dart
- tally/admin.py
- APIView
- summary/page.tsx
- notification/tests.py
- TallyConnectorKeyTests
- PostgresLockingRegressionTests
- AdminDraftRejectTests
- package:flutter_test/flutter_test.dart
- StockFlowTallyAgent.Core/Class1.cs
- Route /admin/profile
- alert.tsx
- TallyCompanyConnection
- MainWindow
- SyncFlowTests
- UserControl
- BrandViewSet
- Command
- item-api.test.ts
- StockMaster
- OrderEditBusinessScopeTests
- ProviderContainer
- ItemSyncService
- Session
- TallyTestBase
- manage.py
- ConnectorMapResult
- login_screen.dart
- .test_draft_excluded_from_total_trend_and_top_lists

## God Nodes (most connected - your core abstractions)
1. `get_auth_header()` - 115 edges
2. `react` - 113 edges
3. `lucide-react` - 98 edges
4. `cn()` - 81 edges
5. `Order` - 78 edges
6. `next` - 73 edges
7. `PageLoading()` - 71 edges
8. `Agent` - 70 edges
9. `ConnectionSettings` - 69 edges
10. `StockFlowButton()` - 63 edges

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

## Communities (229 total, 79 thin omitted)

### Community 0 - "orders/views.py"
Cohesion: 0.04
Nodes (48): GET /orders/9/invoice (Invoive), POST /orders/1/add-item/ (Add Item), DELETE /orders/16/ (Delete order), POST /orders/ (Register orders), GET /orders/ (Show All orders), PATCH /orders/2/ (Partial Update), GET /orders/1 (Show 1 orders), IsAgentOrAdmin (+40 more)

### Community 1 - "Database Migrations"
Cohesion: 0.02
Nodes (77): Migration, Migration, Migration, Migration, Migration, Migration, Migration, Migration (+69 more)

### Community 2 - "Mobile Models & Domain Helpers"
Cohesion: 0.02
Nodes (126): access, action, address, agentAnalytics, agentName, agents, asInt, assignedItems (+118 more)

### Community 3 - "AuthContext.tsx"
Cohesion: 0.04
Nodes (73): Profile(), CustomersPage(), Tab, AdminLayout(), NoLayout(), MainLayout(), OrderCardProps, statusConfig (+65 more)

### Community 4 - "Mobile Shared Widgets"
Cohesion: 0.02
Nodes (92): connectivityProvider, action, appImageDecodeSide, AppToast, _avatarPalette, borderColor, borderRadius, build (+84 more)

### Community 5 - "Mobile Dashboard Screens"
Cohesion: 0.02
Nodes (108): _acceptDraft, _actingDrafts, activeCount, AdminTab, _agentDropdown, _agentFilter, _agents, _applyFilters (+100 more)

### Community 6 - "Mobile Order & Item Cards"
Cohesion: 0.02
Nodes (99): _EmptyCardBody, _KpiTile, _FilterToggleChip, _OrderCardView, PageArrowButton, _PaginationBar, _UnreadFilterChip, CartListChildren (+91 more)

### Community 7 - "String?"
Cohesion: 0.05
Nodes (38): kGentsSizes, kKidsSizes, kSizeRangePieceCount, kSizeRangeToSizes, null, pieceCountFor, singleSizeRangeFor, _autoMatch (+30 more)

### Community 9 - "Mobile Repository Layer"
Cohesion: 0.02
Nodes (128): acceptDraft, active, addItem, agent, AgentRepo, agents, allVariants, analytics (+120 more)

### Community 10 - "orders/tests.py"
Cohesion: 0.04
Nodes (40): Command, BrandAdmin, Command, Brand, BrandSerializer, Meta, ItemVariant, ItemVariantSize (+32 more)

### Community 11 - "Agent"
Cohesion: 0.07
Nodes (31): GET /admins/ (Show All Admins), PUT /agents/1/ (Update 1 Agent), POST /admins/ (Register Admin), GET /customers/ (Show All Customers), GET /agents/profile/2, GET /admins/1 (Show 1 Admin), GET /agents/ (Get All Agents), PATCH /customers/2/ (Partial Update) (+23 more)

### Community 12 - "agent/order/new/[id]/page.tsx"
Cohesion: 0.08
Nodes (36): AdminNewOrderLayout(), AdminNewOrderPage(), History(), Home(), Profile(), EditOrderPage(), EditOrderScannerPage(), LoadError (+28 more)

### Community 13 - "tally/views.py"
Cohesion: 0.07
Nodes (42): _bearer_token(), TallyAgentAuthentication, TallyApiKeyAuthentication, TallyInvoiceSyncJob, Meta, TallySyncRequest, Meta, IsTallyConnector (+34 more)

### Community 14 - "ArchivedItemPurgeTests"
Cohesion: 0.06
Nodes (11): Command, ArchivedItemRecord, purge_archived_items(), PurgeResult, cleanup_orphaned_media_task(), purge_archived_items_task(), ArchivedItemPurgeTests, ArchivedItemsAPITests (+3 more)

### Community 15 - "Mobile Order Creation"
Cohesion: 0.03
Nodes (66): _goBack, _messageScaffold, _addItem, build, _cardDecoration, _confirmMerge, createState, _customer (+58 more)

### Community 16 - "Mobile Agent Management"
Cohesion: 0.03
Nodes (64): _agent, agentId, agentName, _agents, _allVariants, _AssignScanSheet, _AssignScanSheetState, _AssignTab (+56 more)

### Community 17 - "Mobile Inventory & Sync"
Cohesion: 0.03
Nodes (67): active, _body, build, _categories, _category, children, _clearFilters, createState (+59 more)

### Community 18 - "agent_new_screen.dart"
Cohesion: 0.08
Nodes (21): AgentNewScreen, _AgentNewScreenState, _contactCtrl, createState, dispose, _emailCtrl, _emailRegex, _existingUsernames (+13 more)

### Community 19 - "Mobile Analytics Screen"
Cohesion: 0.03
Nodes (60): _AnalyticsPreset, _applyCustom, _applyPreset, _body, build, _card, centered, createState (+52 more)

### Community 20 - "types/item.ts"
Cohesion: 0.04
Nodes (99): DisplayOrderField(), DisplayOrderFieldProps, EditVariantRow(), Props, ItemEditPage(), blankVariant(), uid(), Props (+91 more)

### Community 21 - "Mobile Stock Summary"
Cohesion: 0.03
Nodes (59): _breakdownRow, cmp, _compareNumeric, ComputedSummary, computeSummary, _content, createState, dispose (+51 more)

### Community 22 - "PageLoading"
Cohesion: 0.06
Nodes (58): EditOrderPage(), AdminHomePage(), AdminHomePageContent(), SimpleAgent, Tab, QRPrintPage(), AgentCustomersPage(), OrderCard() (+50 more)

### Community 23 - "Ledger"
Cohesion: 0.05
Nodes (35): Ledger, Address, Alias, BankAccountHolder, BankAccountNumber, BankBranch, BankName, BillCreditPeriod (+27 more)

### Community 24 - "Mobile Bulk Import"
Cohesion: 0.04
Nodes (46): _addRow, _BackendError, _backendErrors, _badge, BulkImportScreen, _BulkImportScreenState, _cellText, _clearAll (+38 more)

### Community 25 - "Mobile Item Creation Wizard"
Cohesion: 0.04
Nodes (51): _backFromForm, _blankVariant, build, _categories, _categoriesLoading, _category, _ColorCardTile, _CommonBadgeEdit (+43 more)

### Community 26 - "Mobile Item Editing"
Cohesion: 0.03
Nodes (57): _avatarBlock, backendId, build, _buildGroups, capitalized, _categories, _category, _confirmDeletePin (+49 more)

### Community 27 - "accounts/views.py"
Cohesion: 0.08
Nodes (18): POST /auth/login/ (Login), UserAdmin, PasswordResetToken, Meta, check_admin_pin(), LoginRequestSerializer, LoginResponseSerializer, UserCreateSerializer (+10 more)

### Community 28 - "Mobile Test Fixtures"
Cohesion: 0.04
Nodes (43): agentDetailJson, agentJson, analyticsJson, asSyncItem, binding, customerJson, customerRequirementsJson, dioAdapter (+35 more)

### Community 29 - "ConnectionSettings"
Cohesion: 0.07
Nodes (44): ITallyInvoiceSyncClient, ITallySyncClient, SyncRegistrationResult, AgentIdentifier, Message, Success, Token, SyncRequestResult (+36 more)

### Community 30 - "agent/order/new/[id]/[qr]/page.tsx"
Cohesion: 0.14
Nodes (23): EditProductDetailPage(), ProductHeader(), ProductHeaderProps, ProductImage(), ProductImageProps, ProductInfo(), ProductInfoProps, QuantitySelector() (+15 more)

### Community 31 - "Mobile Size & Piece Math"
Cohesion: 0.05
Nodes (36): build, ColorVariantDraft, _CommonBadge, commonName, commonPrice, commonType, copyWith, createState (+28 more)

### Community 32 - "customers/views.py"
Cohesion: 0.05
Nodes (11): AdminSerializer, Meta, AdminViewSet, bulk_import_customers(), CustomerPagination, TransportAdmin, Transport, TransportSerializer (+3 more)

### Community 33 - "qr_print_select_screen.dart"
Cohesion: 0.05
Nodes (40): indexed, isOrderItemFullyPacked, sortOrderItemsUnpackedFirst, totalPieces, QrLabel, _buildPdf, _category, createState (+32 more)

### Community 34 - "Mobile Order Item Selection"
Cohesion: 0.05
Nodes (42): _autoSelectSizeGroup, _availableStock, _back, build, byType, _content, createState, customerId (+34 more)

### Community 35 - "Mobile Customer Detail"
Cohesion: 0.05
Nodes (42): _body, _deleteAgent, _saveDetails, build, _addressCtrl, _agent, _agents, _avatar (+34 more)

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
Cohesion: 0.04
Nodes (37): routeObserver, _login, _handleDelete, initState, _Action, _actionCard, _actionRow, _archivedItems (+29 more)

### Community 41 - "tally/serializers.py"
Cohesion: 0.04
Nodes (40): TallyRegistrationKey, Meta, TallyStockMaster, Meta, TallySyncBatch, Meta, TallyVoucherBatch, Meta (+32 more)

### Community 42 - "Web Build Config"
Cohesion: 0.05
Nodes (36): eslintConfig, engines, node, name, packageManager, private, version, config (+28 more)

### Community 43 - "order_create_customer_screen.dart"
Cohesion: 0.06
Nodes (29): _body, build, createState, _creating, _customers, _customerTile, _debounce, dispose (+21 more)

### Community 44 - "get_auth_header"
Cohesion: 0.11
Nodes (5): AdminNonDraftActionTests, AdminPerformCreateTests, get_auth_header(), PatchGuardTests, UnpackedOrderItemsSuccessTests

### Community 45 - "Django App Registry"
Cohesion: 0.06
Nodes (11): AccountsConfig, AdminsConfig, AgentsConfig, BusinessConfig, CustomersConfig, DashboardConfig, ItemsConfig, NotificationConfig (+3 more)

### Community 46 - "Task"
Cohesion: 0.11
Nodes (4): CompanyMismatchException, ActualName, ExpectedName, XmlTallyDataSourceHttpTests

### Community 47 - "package:flutter/services.dart"
Cohesion: 0.15
Nodes (7): _beepPlayer, _playBeep, playConfirmBeep, playScanBeep, main, _new, _old

### Community 48 - "QR Label Fit Test"
Cohesion: 0.06
Nodes (25): a, concat, _contentStreams, _draw, _Drawn, kinds, _longName, main (+17 more)

### Community 49 - "SettingsView"
Cohesion: 0.14
Nodes (14): ApiKeyBox, BackendUrlBox, BusinessText, CompanyNameBox, ConnectionStringBox, DsnBox, KeyHintText, StatusText (+6 more)

### Community 50 - "widgets_smoke_test.dart"
Cohesion: 0.07
Nodes (12): _analyticsPayload, container, _kpiTiles, main, _analyticsPayload, container, main, trendPaintFinder (+4 more)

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
Cohesion: 0.11
Nodes (4): AdminProvisioningTests, AdminViewerTests, auth_header(), GroupAssignmentTests

### Community 57 - "Mobile Ordered Items"
Cohesion: 0.07
Nodes (30): createState, customer, customerCount, customerName, _CustomerRow, _customers, _error, _ErrorState (+22 more)

### Community 58 - "Web Dependencies Manifest"
Cohesion: 0.07
Nodes (30): dependencies, axios, class-variance-authority, clsx, date-fns, heic2any, js-cookie, lucide-react (+22 more)

### Community 59 - "TallyAgentGroupAssignment"
Cohesion: 0.14
Nodes (14): TallyAgentGroupAssignment, Meta, TallyLedgerGroup, Meta, TallyGroupAssignmentSerializer, Meta, TallyGroupSerializer, Meta (+6 more)

### Community 60 - "users_screen.dart"
Cohesion: 0.04
Nodes (59): AgentAnalyticsScreen, _AgentAnalyticsScreenState, _agentList, _agentRow, _applyRange, _body, build, createState (+51 more)

### Community 61 - "Mobile Push Notifications"
Cohesion: 0.07
Nodes (20): _available, init, _initialized, instance, itemId, _local, message, notification (+12 more)

### Community 62 - "analytics_date_range_bar.dart"
Cohesion: 0.09
Nodes (30): AnalyticsDateRangeBar, _AnalyticsDateRangeBarState, _CustomerPickerSheet, _CustomerPickerSheetState, DashboardScreen, _DashboardScreenState, _DraftCardView, _DraftCardViewState (+22 more)

### Community 64 - "SyncLogEntry"
Cohesion: 0.11
Nodes (13): ApiException, CompanyNotFoundException, SyncLogEntry, Action, Id, Message, RecordCount, Success (+5 more)

### Community 65 - "Mobile Dio API Client"
Cohesion: 0.08
Nodes (19): ApiClient, data, dio, _extractMessage, hasToken, init, isNetwork, kPerfStartKey (+11 more)

### Community 67 - "Mobile Theme"
Cohesion: 0.08
Nodes (23): AppColors, AppTheme, border, cardBorder, dispatched, dispatchedBg, dispatchedFg, grayBg (+15 more)

### Community 68 - "customer_new_screen.dart"
Cohesion: 0.08
Nodes (25): _addressCtrl, _agent, _agents, _contactCtrl, _contactRegex, createState, CustomerNewScreen, _CustomerNewScreenState (+17 more)

### Community 69 - "stock_validators.dart"
Cohesion: 0.20
Nodes (8): every, itemOutOfStock, itemPartiallyOutOfStock, out, ranges, result, sizeMap, variantOutOfStock

### Community 70 - "Tally Fixes + Ledger-to-Customer Mapping - Progress Report"
Cohesion: 0.17
Nodes (11): Auto-Link Service (`backend/apps/tally/services.py`), Files Modified, Model Changes (`backend/apps/tally/models.py`), New Endpoints (`backend/apps/tally/views.py`), Part 2: Ledger-to-Customer Mapping Design, Part 3: Mobile Admin (Not Implemented Per Rules), Tally Agent (`tally-agent/.../Odbc/OdbcTallyDataSource.cs`), Tally Fixes + Ledger-to-Customer Mapping - Progress Report (+3 more)

### Community 71 - "summary_row_navigation_test.dart"
Cohesion: 0.12
Nodes (14): container, lastEditLocation, main, manyStockEntries, mockItemOneFor, names, null, pumpAndSettle (+6 more)

### Community 72 - "admin_company"
Cohesion: 0.08
Nodes (27): AgentRegistrationSerializer, TallyAgentOptionSerializer, Meta, TallyLedgerDetailSerializer, Meta, TallyOutstandingLineSerializer, Meta, TallySnapshotSummarySerializer (+19 more)

### Community 73 - "app/layout.tsx"
Cohesion: 0.24
Nodes (8): jakartha, metadata, RootLayout(), viewport, ServiceWorkerRegister(), AuthProvider(), initializeAuth(), sonner

### Community 74 - "ItemEditMatrixAPITests"
Cohesion: 0.10
Nodes (6): AdminDraftItemLookupTests, CustomerRequirementsIsolationTests, CustomerRequirementsSuccessTests, get_auth_header(), ItemSyncAPITests, _make_order_item()

### Community 75 - "../../shared/widgets.dart"
Cohesion: 0.06
Nodes (28): _appliedFrom, _appliedTo, _apply, _applying, build, busy, createState, _dateField (+20 more)

### Community 76 - "package:flutter_riverpod/flutter_riverpod.dart"
Cohesion: 0.04
Nodes (43): build, StockFlowApp, routerProvider, build, _busy, _connections, _copyRow, createState (+35 more)

### Community 77 - "devDependencies"
Cohesion: 0.11
Nodes (19): devDependencies, eslint, eslint-config-next, jsdom, openapi-typescript, tailwindcss, @tailwindcss/postcss, @testing-library/dom (+11 more)

### Community 78 - "package:flutter_riverpod/flutter_riverpod.dart"
Cohesion: 0.08
Nodes (18): includeAllTab, kDispatchedInList, _listBody, _listRows, main, mockOrdersDashboard, appliedQuery, container (+10 more)

### Community 79 - "dispatch_invoice_review_screen.dart"
Cohesion: 0.06
Nodes (27): _approve, build, _busy, createState, DispatchInvoiceReviewScreen, _DispatchInvoiceReviewScreenState, _error, initState (+19 more)

### Community 80 - "PageLoading"
Cohesion: 0.04
Nodes (66): Page(), Page(), InvoicePage(), urlToDataUrl(), DeleteConfirmDialog(), DeleteConfirmDialogProps, OrderItemRow(), OrderItemRowProps (+58 more)

### Community 81 - "Web Image Utilities"
Cohesion: 0.19
Nodes (15): getCroppedFile(), getFitFile(), hasTransparency(), loadImage(), shrinkCanvas(), toFile(), computeShrinkSize(), JPEG_QUALITY (+7 more)

### Community 82 - "ItemAssignment.tsx"
Cohesion: 0.12
Nodes (19): AssignedItemsPDF(), AssignedItemsPDFProps, PDFVariant, styles, totalStock(), variantPieces(), ItemAssignmentProps, ScanMode (+11 more)

### Community 83 - "StockFlowButton"
Cohesion: 0.08
Nodes (87): Step2AddColor(), Step1CommonDetails(), ASPECTS, CropModal(), Props, ItemCategoriesPage(), BrandDetailPage(), NewBrandPage() (+79 more)

### Community 84 - "Web Bulk Import"
Cohesion: 0.15
Nodes (17): BackendError, BulkImportPage(), ColumnDef, COLUMNS, CustomerRow, EditableCell(), emptyRow(), ErrorMap (+9 more)

### Community 85 - "Web Component Config"
Cohesion: 0.11
Nodes (18): aliases, components, hooks, lib, ui, utils, iconLibrary, registries (+10 more)

### Community 86 - "auth/widgets.dart"
Cohesion: 0.07
Nodes (25): AuthAlert, AuthBranding, AuthCard, AuthSubmitButton, autofocus, build, children, controller (+17 more)

### Community 87 - "Web TypeScript Config"
Cohesion: 0.11
Nodes (18): compilerOptions, allowJs, esModuleInterop, incremental, isolatedModules, jsx, lib, module (+10 more)

### Community 88 - "IReadOnlyList"
Cohesion: 0.09
Nodes (14): IFileLogger, LogFilePath, ISettingsRepository, ITallyDataSource, LedgerGroup, Depth, ExternalId, Name (+6 more)

### Community 89 - "Agent"
Cohesion: 0.05
Nodes (24): admin_business(), IsAdminOrSelfAgent, IsAgent, AgentItem, Meta, AgentItemListSerializer, AgentItemSerializer, Meta (+16 more)

### Community 92 - "Mobile Price Input"
Cohesion: 0.12
Nodes (14): decDigits, formatEditUpdate, hasDot, intDigits, kMaxItemPrice, kMaxPriceDecimalDigits, kMaxPriceIntegerDigits, out (+6 more)

### Community 93 - "Customer Tests"
Cohesion: 0.21
Nodes (3): CustomerCreateNotifyTests, CustomerListAdminTests, get_auth_header()

### Community 94 - "formatters.dart"
Cohesion: 0.09
Nodes (18): activeFilterCount, _apiDate, archiveCountdownLabel, count, date, _displayDate, formatDate, formatDateShort (+10 more)

### Community 97 - "tally/services.py"
Cohesion: 0.05
Nodes (43): TallyBillOutstanding, Meta, TallyCustomerOutstanding, Meta, TallyLedger, Meta, TallyManagementAudit, Meta (+35 more)

### Community 98 - "OrderSerializer"
Cohesion: 0.12
Nodes (4): OrderItemSerializer, Meta, OrderSerializer, Meta

### Community 99 - "Agent Item QR Tests"
Cohesion: 0.17
Nodes (4): AgentDeleteInfoTests, AgentItemAssignmentQRFlowTests, AgentItemAssignNotifyResilienceTests, get_auth_header()

### Community 101 - "order_edit_start_test.dart"
Cohesion: 0.08
Nodes (19): customerName, draftOrderJson, draftsBody, expiresIn, main, container, main, mockDashboard (+11 more)

### Community 102 - "StockFlowTallyAgent.Infrastructure.csproj"
Cohesion: 0.07
Nodes (27): net8.0-windows, coverlet.collector (6.0.0), Microsoft.Data.Sqlite (10.0.13), Microsoft.Extensions.DependencyInjection (10.0.13), Microsoft.Extensions.Hosting (10.0.13), Microsoft.Extensions.Logging.Abstractions (10.0.13), Microsoft.Extensions.Logging.Console (10.0.13), Microsoft.NET.Test.Sdk (17.8.0) (+19 more)

### Community 103 - "Voucher"
Cohesion: 0.07
Nodes (26): BillAllocation, Amount, BillName, BillType, Voucher, AlterId, Date, ExternalId (+18 more)

### Community 104 - "App.xaml.cs"
Cohesion: 0.22
Nodes (3): StockFlowTallyAgent.Infrastructure, StockFlowTallyAgent.Desktop.Services, Class1

### Community 105 - "Mobile Perf Utils"
Cohesion: 0.17
Nodes (7): enabled, end, log, Perf, _releaseEnabled, start, _sw

### Community 106 - "Mobile Display Order Utils"
Cohesion: 0.17
Nodes (11): colorNumberLabel, compareItemNamesAsc, compareItemNamesDesc, n, _numRegex, parsed, ta, tb (+3 more)

### Community 107 - "StockFlowTallyAgent.Core.Models"
Cohesion: 0.08
Nodes (10): StockFlowTallyAgent.Tests, StockFlowTallyAgent.Core.Models, StockFlowTallyAgent.Infrastructure.Logging, StockFlowTallyAgent.Core.Interfaces, StockFlowTallyAgent.Infrastructure.Data, StockFlowTallyAgent.Infrastructure.Sync, StockFlowTallyAgent.Infrastructure.Odbc, StockFlowTallyAgent.Infrastructure.Http (+2 more)

### Community 108 - "react"
Cohesion: 0.05
Nodes (72): ForgotPassword(), Status, classifyError(), ERROR_MESSAGES, ErrorType, Login(), ResetPasswordForm(), ResetPasswordPage() (+64 more)

### Community 109 - "tally_data_viewer_screen.dart"
Cohesion: 0.05
Nodes (40): _agents, build, _buildGroupsTab, _buildInvoiceSyncTab, _buildLedgersTab, _buildOutstandingTab, _buildOverview, _buildSyncRunsTab (+32 more)

### Community 110 - "Web NPM Scripts"
Cohesion: 0.20
Nodes (10): scripts, build, dev, lint, local, mobile, start, test (+2 more)

### Community 111 - "Verify PIN Tests"
Cohesion: 0.36
Nodes (3): get_auth_header(), make_admin(), VerifyPinTests

### Community 113 - "Mobile Text Symbols"
Cohesion: 0.22
Nodes (8): kArrow, kBullet, kEllipsis, kEmDash, kEnDash, kMiddleDot, kMultiply, kRupee

### Community 115 - "TallyTestBase"
Cohesion: 0.18
Nodes (7): _normalized_balance(), AuthorizationTests, BalanceNormalizationTests, FinalizeSyncTests, StartSyncTests, Test Coverage (`backend/apps/tally/tests.py`), 3. Summary of Delivered Changes

### Community 116 - "TallyStockMasterConfiguration"
Cohesion: 0.21
Nodes (7): TallyStockMasterConfiguration, Meta, TallyStockMasterConfigurationSerializer, Meta, AdminStockMasterConfigurationDetailView, AdminStockMasterConfigurationView, AdminStockMasterVerifyView

### Community 117 - "measure_test.dart"
Cohesion: 0.13
Nodes (11): _busyCount, deadline, main, navLabel, pump, _pumpUntil, sw, _tabTtc (+3 more)

### Community 118 - "DeviceTokenEndpointTests"
Cohesion: 0.14
Nodes (3): DeviceTokenEndpointTests, get_auth_header(), SendFcmTaskTests

### Community 119 - ".ReadAsync"
Cohesion: 0.15
Nodes (4): BackendErrorReader, BackendErrorReaderTests, PeekStream, PositionAtDispose

### Community 120 - "order_flow_utils.dart"
Cohesion: 0.09
Nodes (19): availableSizeRanges, availableStockForSizeGroup, clear, computeDuplicateGroups, customerId, groups, itemName, map (+11 more)

### Community 122 - "Mobile App Config"
Cohesion: 0.33
Nodes (4): AppConfig, baseUrl, mediaDomain, resolveImageUrl

### Community 123 - "helpers.dart"
Cohesion: 0.08
Nodes (14): _analyticsPayload, container, main, container, main, pumpEditScreen, item, main (+6 more)

### Community 124 - "Key Features"
Cohesion: 0.18
Nodes (10): Access Control, Admin Dashboard, Inventory Management, Key Features, Order Management, Sales Agent Tools, Stock Flow, Tech Stack (+2 more)

### Community 125 - "TallyInvoiceSyncJobSerializer"
Cohesion: 0.14
Nodes (10): TallyInvoiceSyncAction, Meta, TallyInvoiceSyncJobSerializer, Meta, enqueue_dispatch_invoice(), _outbound_invoice_snapshot(), AdminInvoiceReconcileView, AdminInvoiceSyncJobView (+2 more)

### Community 127 - "Stock Flow Mobile (Android Admin App)"
Cohesion: 0.25
Nodes (7): 1. Scaffold the Android platform, 2. Android manifest tweaks, 3. Dependencies, 4. Run / build, 5. Verify, Notes / known parity gaps, Stock Flow Mobile (Android Admin App)

### Community 128 - "Item"
Cohesion: 0.06
Nodes (34): PUT /items/2/ (Update 1 order), GET /items/size-ranges/ (Size Range), DELETE /items/1/ (Delete Item), POST /items/ (Register Items), PATCH /items/2/ (Partial Update), PUT /items/2/ (Update 1 item), GET /items/by-qr/ (Fetch With QR), GET /items/ (Show All Items) (+26 more)

### Community 130 - "Web Auth Middleware"
Cohesion: 0.67
Nodes (3): config, isTokenExpired(), proxy()

### Community 131 - "item_analytics_screen_test.dart"
Cohesion: 0.07
Nodes (20): _item, main, name, price, type, _wrap, _analyticsPayload, container (+12 more)

### Community 133 - "package:go_router/go_router.dart"
Cohesion: 0.04
Nodes (40): _applyQuery, _backToOrder, _body, build, createState, customerId, _entries, _error (+32 more)

### Community 135 - "CompanyInfo"
Cohesion: 0.10
Nodes (12): CompanyInfo, Address, Email, Gstin, Guid, Name, Phone, OdbcTallyDataSource (+4 more)

### Community 136 - "frontend/AGENTS.md"
Cohesion: 0.40
Nodes (3): Architecture, Commands, Conventions

### Community 137 - "UserControl"
Cohesion: 0.19
Nodes (13): ActivityText, CompanyText, DsnText, LastSyncText, LastTestedText, RegistrationText, StateText, StatusText (+5 more)

### Community 141 - "order_status_packing_test.dart"
Cohesion: 0.15
Nodes (12): container, _dy, _itemBJson, _itemEntryA, _itemEntryB, main, order, _packedOrderJson (+4 more)

### Community 142 - "utils_test.dart"
Cohesion: 0.11
Nodes (7): main, _allRenderedTexts, _expectNoMojibake, main, markers, out, main

### Community 143 - "pushInit.tsx"
Cohesion: 0.56
Nodes (7): askNotificationPermission(), getOrCreateSubscription(), registerServiceWorker(), urlBase64ToUint8Array(), validateVapidKey(), PushNotificationInit(), initPush()

### Community 144 - "../core/theme/app_theme.dart"
Cohesion: 0.06
Nodes (29): build, createState, dispose, _email, _error, ForgotScreen, _ForgotScreenState, _loading (+21 more)

### Community 145 - "TallyLedgerSerializer"
Cohesion: 0.12
Nodes (11): TallyCustomerMappingSerializer, Meta, TallyLedgerSerializer, Meta, CustomerListWithOutstandingView, CustomerMappingListView, LedgerLinkView, LedgerUnlinkView (+3 more)

### Community 182 - "DispatchInvoiceSerializer"
Cohesion: 0.15
Nodes (4): DispatchInvoiceSerializer, Meta, DispatchInvoiceGroupingTests, freeze_invoice_stock_mappings()

### Community 183 - "vitest"
Cohesion: 0.13
Nodes (7): compareByVariantOrder(), variantOrderValue(), archiveCountdownLabel(), qrcode, @testing-library/react, @vitejs/plugin-react, vitest

### Community 185 - "OutboundInvoice"
Cohesion: 0.05
Nodes (35): InvoiceSyncJobResult, Found, Invoice, InvoiceNumber, JobId, JobType, LedgerName, Message (+27 more)

### Community 186 - "FakeHandler"
Cohesion: 0.39
Nodes (3): FakeHandler, Calls, TallyBackendClientTests

### Community 187 - "agent_detail_lazy_items_test.dart"
Cohesion: 0.08
Nodes (18): base, counter, deriveUsername, username, count, status, unpackedLineCount, agent (+10 more)

### Community 188 - "tally/admin.py"
Cohesion: 0.26
Nodes (12): TallyAgentAdmin, TallyAgentGroupAssignmentAdmin, TallyBillOutstandingAdmin, TallyCompanyConnectionAdmin, TallyConnectorApiKeyAdmin, TallyCustomerOutstandingAdmin, TallyLedgerAdmin, TallyLedgerGroupAdmin (+4 more)

### Community 189 - "APIView"
Cohesion: 0.06
Nodes (30): TallyConnectorApiKey, Meta, admin_company(), IsTallyAdmin, IsTallyAgent, user_company_id(), TallyConnectorKeyCreateSerializer, TallyConnectorKeySerializer (+22 more)

### Community 190 - "summary/page.tsx"
Cohesion: 0.19
Nodes (15): ComputedSummary, computeSummary(), formatCurrency(), getPieceCount(), getSortName(), ItemSummary, normalizeAdminItem(), SINGLE_SIZE_PIECE_COUNT (+7 more)

### Community 192 - "notification/tests.py"
Cohesion: 0.11
Nodes (9): DeviceToken, PushSubscription, _get_fcm_app(), send_fcm_to_user(), send_push_to_user(), queue_safely(), RegisterDeviceTokenView, SaveSubscriptionView (+1 more)

### Community 196 - "package:flutter_test/flutter_test.dart"
Cohesion: 0.08
Nodes (17): StockFlowButton, main, main, container, main, pumpWizard, step1Field, typeInto (+9 more)

### Community 200 - "Route /admin/profile"
Cohesion: 0.50
Nodes (3): build, build, build

### Community 203 - "alert.tsx"
Cohesion: 0.42
Nodes (7): Alert(), AlertDescription(), AlertTitle(), alertVariants, AlertDestructive(), AlertDestructiveProps, class-variance-authority

### Community 204 - "TallyCompanyConnection"
Cohesion: 0.11
Nodes (7): Command, TallyAgent, Meta, TallyCompanyConnection, Meta, TallyRegistrationKeyCreateSerializer, TallyRegistrationKeyView

### Community 205 - "MainWindow"
Cohesion: 0.07
Nodes (15): Application, App, BtnAbout, BtnDashboard, BtnHistory, BtnSettings, MainContent, Window (+7 more)

### Community 207 - "UserControl"
Cohesion: 0.29
Nodes (5): LogsGrid, StatusText, UserControl, TextBlock, DataGrid

### Community 214 - "item-api.test.ts"
Cohesion: 0.36
Nodes (4): clearFormDataContentType(), itemToFormData(), objectToFormData(), appendFormData()

### Community 215 - "StockMaster"
Cohesion: 0.25
Nodes (7): StockMaster, ExternalId, GstClassification, Hsn, Name, ParentGroup, Unit

### Community 217 - "ProviderContainer"
Cohesion: 0.11
Nodes (13): from, OrderStatus, statusBadgeColors, statusBarColor, unknown, categoryJson, container, entries (+5 more)

### Community 220 - "ItemSyncService"
Cohesion: 0.40
Nodes (4): Delta Sync with Checksum Reconcile, ItemStore, ItemSyncData, ItemSyncService

### Community 222 - "TallyTestBase"
Cohesion: 0.13
Nodes (5): AgentRegistrationTests, ControlledTestImportTests, StockMasterConfigurationTests, TallyTestBase, VoucherSyncTests

### Community 224 - "ConnectorMapResult"
Cohesion: 0.10
Nodes (18): BackendHttpError, ContentType, Detail, IsHtml, Message, Operation, ReasonPhrase, StatusCode (+10 more)

### Community 225 - "login_screen.dart"
Cohesion: 0.11
Nodes (17): build, _classify, createState, dispose, _email, _emailError, _errorSub, _errorTitle (+9 more)

## Knowledge Gaps
- **2260 isolated node(s):** `stock_flow_backend`, `date-fns`, `react-dom`, `sharp`, `web-push` (+2255 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 3339 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **79 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Order` connect `AuthContext.tsx` to `PageLoading`, `accounts/views.py`, `Mobile Domain Models`?**
  _High betweenness centrality (0.269) - this node is a cross-community bridge._
- **What connects `stock_flow_backend`, `date-fns`, `react-dom` to the rest of the system?**
  _2260 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `orders/views.py` be split into smaller, more focused modules?**
  _Cohesion score 0.04162419300033979 - nodes in this community are weakly interconnected._
- **Why does `Stock Flow Three-Tier Architecture` connect `Mobile Domain Models` to `orders/views.py`, `AuthContext.tsx`?**
  _High betweenness centrality (0.198) - this node is a cross-community bridge._
- **Should `Database Migrations` be split into smaller, more focused modules?**
  _Cohesion score 0.015993788819875777 - nodes in this community are weakly interconnected._
- **Why does `Order` connect `orders/views.py` to `Item`, `orders/tests.py`, `Agent`, `ArchivedItemPurgeTests`, `customers/views.py`, `get_auth_header`, `Mobile Domain Models`, `Draft Order Tests`, `DispatchInvoiceSerializer`, `AdminDraftRejectTests`, `admin_company`, `ItemEditMatrixAPITests`, `OrderEditBusinessScopeTests`, `Agent`, `Analytics Tests`, `Customer Tests`, `Postgres Row Lock Tests`, `OrderSerializer`, `Agent Item QR Tests`, `OrderEditFlowTests`, `AdminDraftRetrieveTests`?**
  _High betweenness centrality (0.142) - this node is a cross-community bridge._
- **Should `Mobile Models & Domain Helpers` be split into smaller, more focused modules?**
  _Cohesion score 0.015267175572519083 - nodes in this community are weakly interconnected._