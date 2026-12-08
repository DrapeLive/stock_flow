# Graph Report - stock_flow  (2026-11-04)

## Corpus Check
- 758 files · ~455,665 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 771 file(s) not represented in the graph (top: .dll 386, .gz 112, .so 84)

## Summary
- 7162 nodes · 16521 edges · 242 communities (157 shown, 85 thin omitted)
- Extraction: 92% EXTRACTED · 8% INFERRED · 0% AMBIGUOUS · INFERRED: 1310 edges (avg confidence: 0.92)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `363d75c8`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- orders/views.py
- Database Migrations
- Mobile Models & Domain Helpers
- useAuth
- Mobile Shared Widgets
- Mobile Dashboard Screens
- order_status_screen.dart
- types/order.ts
- .agent_credentials
- Mobile Repository Layer
- List
- UserControl
- widgets_smoke_test.dart
- tally/views.py
- ArchivedItemPurgeTests
- Mobile Order Creation
- Mobile Agent Management
- Mobile Inventory & Sync
- SizeRangeContext.tsx
- Mobile Analytics Screen
- types/item.ts
- Mobile Stock Summary
- ProfilePage.tsx
- react
- Mobile Bulk Import
- item_edit_screen.dart
- tally/serializers.py
- accounts/views.py
- Mobile Test Fixtures
- ConnectionSettings
- order_create_customer_screen.dart
- Mobile Size & Piece Math
- return
- qr_print_select_screen.dart
- Mobile Order Item Selection
- Mobile Customer Detail
- Mobile Item Sync Store
- ImagePreview.tsx
- Mobile Hive Cache
- Mobile QR Label PDF
- Mobile Profile & Archives
- Ledger
- Web Build Config
- tally_settings_screen.dart
- get_auth_header
- Django App Registry
- Task
- customer_new_screen.dart
- QR Label Fit Test
- IFileLogger
- package:flutter_test/flutter_test.dart
- package:flutter/material.dart
- Mobile Domain Models
- item_categories_screen.dart
- Draft Order Tests
- Mobile Item Sync Service
- tally_customer_mapping_screen.dart
- Mobile Ordered Items
- Web Dependencies Manifest
- _outbound_invoice_snapshot
- users_screen.dart
- Mobile Push Notifications
- auth/widgets.dart
- app_router.dart
- MainWindow
- Mobile Dio API Client
- App.g.cs
- Mobile Theme
- TallyCustomerWorkflowTests
- Order
- tally_imported_masters_screen.dart
- .admin_credentials
- XmlTallyDataSourceTests
- TallyTestBase
- ItemEditMatrixAPITests
- ItemAssignment.tsx
- Map
- devDependencies
- package:flutter_riverpod/flutter_riverpod.dart
- DispatchInvoiceSerializer
- agent_new_screen.dart
- Web Image Utilities
- int?
- react
- Web Bulk Import
- Web Component Config
- Route /admin
- Web TypeScript Config
- (auth)/page.tsx
- summary_row_navigation_test.dart
- Notification Resilience Tests
- Analytics Tests
- Mobile Price Input
- Customer Tests
- formatters.dart
- status_maps.dart
- Postgres Row Lock Tests
- tally/services.py
- Customer
- AgentItemAssignmentQRFlowTests
- ItemVariantSize
- order_create_search_screen.dart
- StockFlowTallyAgent.Infrastructure.csproj
- Voucher
- SyncAuditTests
- Mobile Perf Utils
- Mobile Display Order Utils
- StockFlowTallyAgent.Core.Models
- cn
- tally_data_viewer_screen.dart
- Web NPM Scripts
- Agent
- BackendHttpError
- Mobile Text Symbols
- tally_sync_control.dart
- _OrderCreateScreenState
- customers/views.py
- measure_test.dart
- Session
- order_flow_utils.dart
- AdminDraftAcceptTests
- Mobile App Config
- agent_detail_lazy_items_test.dart
- Key Features
- _CustomerPickerSheet
- AdminDraftRetrieveTests
- Stock Flow Mobile (Android Admin App)
- Item
- Web Auth Middleware
- _SummaryScreenState
- Android MainActivity
- admin_company
- Web Size Constants
- CancellationToken
- frontend/AGENTS.md
- UserControl
- Web PostCSS Config
- summary/page.tsx
- agent/order/new/[id]/[qr]/page.tsx
- FakeHandler
- StockFlow / XL Apparals: Tally-managed customer workflow
- App.xaml.cs
- Yaak Password Request
- Django Project Package
- frontend/README.md
- stock_flow_admin
- AGENTS.md
- ImagePreview.tsx
- vitest
- opencode.json
- OutboundInvoice
- dashboard/views.py
- OrderSnapshotAfterPurgeAPITests
- TallyCompanyConnection
- OrderEditBusinessScopeTests
- TallyOutstandingLineSerializer
- notification/tests.py
- TallyCompanyConnection
- HistoryView
- AdminDraftRejectTests
- accounts/tests.py
- StockFlowTallyAgent.Core/Class1.cs
- TallyConnectorApiKey
- tally_customer_administration.dart
- Tally Fixes + Ledger-to-Customer Mapping - Progress Report
- ordered_items_test.dart
- tally_sync_control_test.dart
- OrderEditFlowTests
- TallyPrime Controlled Test-Company Validation Procedure
- LedgerSyncJobResult
- DeviceTokenEndpointTests
- XmlTallyDataSource
- tally-customer-migration.md
- item_analytics_screen_test.dart
- PageLoading
- TallyLedgerSyncJobSerializer
- tally_invoice_status.dart
- LedgerSyncJobTests
- tally_accounting_screen.dart
- TallyStockMasterConfigurationSerializer
- package:go_router/go_router.dart
- TallyConnectorKeyTests
- lucide-react
- LedgerHierarchyClassificationTests
- Command
- alert.tsx
- Window
- PostgresLockingRegressionTests
- ConnectorMapResult
- Tally ↔︎ Customer Mapping & Outstanding Amounts Visibility Proposal
- BackendErrorReader
- PeekStream
- .test_draft_excluded_from_total_trend_and_top_lists
- _DraftCardView
- ConnectorContextResult
- _SearchField

## God Nodes (most connected - your core abstractions)
1. `get_auth_header()` - 118 edges
2. `react` - 113 edges
3. `lucide-react` - 98 edges
4. `Order` - 89 edges
5. `ConnectionSettings` - 82 edges
6. `cn()` - 81 edges
7. `next` - 73 edges
8. `Agent` - 72 edges
9. `Customer` - 71 edges
10. `PageLoading()` - 71 edges

## Surprising Connections (you probably didn't know these)
- `1. Configure the test connection (backend)` --references--> `TallyCompanyConnection`  [INFERRED]
  docs/tally-test-company-validation.md → backend/apps/tally/models.py
- `GET /admins/ (Show All Admins)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_9C3cAmMRvy.yaml → backend/apps/accounts/models.py
- `POST /admins/ (Register Admin)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_FjuFmjxnh9.yaml → backend/apps/accounts/models.py
- `GET /admins/1 (Show 1 Admin)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_JYKUD58Qbv.yaml → backend/apps/accounts/models.py
- `PATCH /admins/1/ (Partial Update)` --references--> `User`  [INFERRED]
  api_client/yaak.rq_m3R8MSCQc6.yaml → backend/apps/accounts/models.py

## Import Cycles
- None detected.

## Hyperedges (group relationships)
- **Incremental Stock Sync Pipeline** — mobile_lib_features_items_item_sync_service_itemsyncservice, mobile_lib_data_item_store_itemstore, backend_apps_items_views_itemviewset_items_sync, backend_apps_items_models_item, docs_incremental_stock_sync_report_catalog_updated_at_cursor [INFERRED 0.85]
- **Order Edit Reservation Cycle** — backend_apps_orders_views_starteditview, backend_apps_orders_views_saveeditview, backend_apps_orders_views_orderviewset_cancel_edit, backend_apps_orders_views_return_stock_for_item, backend_apps_orders_models_order [INFERRED 0.90]
- **Order Placement Stock Transaction** — backend_apps_orders_views_placeorderview, backend_apps_orders_views_stock_shortages, backend_apps_orders_views_deduct_stock_for_item, backend_apps_items_models_itemvariantsize, backend_apps_orders_models_orderitem, backend_apps_items_signals_update_item_stock_status [INFERRED 0.95]

## Communities (242 total, 85 thin omitted)

### Community 0 - "orders/views.py"
Cohesion: 0.03
Nodes (52): GET /orders/9/invoice (Invoive), POST /orders/1/add-item/ (Add Item), DELETE /orders/16/ (Delete order), POST /orders/ (Register orders), GET /orders/ (Show All orders), PATCH /orders/2/ (Partial Update), GET /orders/1 (Show 1 orders), admin_business() (+44 more)

### Community 1 - "Database Migrations"
Cohesion: 0.02
Nodes (80): Migration, Migration, Migration, Migration, Migration, Migration, Migration, Migration (+72 more)

### Community 2 - "Mobile Models & Domain Helpers"
Cohesion: 0.01
Nodes (138): access, action, address, agentAnalytics, agentName, agents, asInt, assignedItems (+130 more)

### Community 3 - "useAuth"
Cohesion: 0.05
Nodes (68): Profile(), CustomersPage(), Tab, AgentCustomersPage(), jakartha, metadata, RootLayout(), viewport (+60 more)

### Community 4 - "Mobile Shared Widgets"
Cohesion: 0.02
Nodes (102): AnalyticsDateRangeBar, _AnalyticsDateRangeBarState, connectivityProvider, action, appImageDecodeSide, AppToast, _avatarPalette, borderColor (+94 more)

### Community 5 - "Mobile Dashboard Screens"
Cohesion: 0.02
Nodes (108): _acceptDraft, _actingDrafts, activeCount, AdminTab, _agentDropdown, _agentFilter, _agents, _applyFilters (+100 more)

### Community 6 - "order_status_screen.dart"
Cohesion: 0.02
Nodes (127): _FilterToggleChip, _OrderCardView, PageArrowButton, _PaginationBar, _UnreadFilterChip, CartListChildren, _ItemCardView, _ItemsSearchField (+119 more)

### Community 7 - "types/order.ts"
Cohesion: 0.09
Nodes (34): DeleteConfirmDialog(), DeleteConfirmDialogProps, OrderItemRow(), OrderItemRowProps, OrderTotalsProps, OrderItem(), Props, OrderItemEditModal() (+26 more)

### Community 8 - ".agent_credentials"
Cohesion: 0.13
Nodes (8): AuthorizationTests, FinalizeSyncTests, StaleRunSweepTests, StartSyncTests, SyncFlowTests, UploadLedgersTests, Test Coverage (`backend/apps/tally/tests.py`), 3. Summary of Delivered Changes

### Community 9 - "Mobile Repository Layer"
Cohesion: 0.01
Nodes (136): acceptDraft, active, addItem, agent, AgentRepo, agents, allVariants, analytics (+128 more)

### Community 10 - "List"
Cohesion: 0.04
Nodes (52): _connections, createState, _CustomerAdminPage, _CustomerAdminPageState, _error, initState, _load, _loading (+44 more)

### Community 11 - "UserControl"
Cohesion: 0.21
Nodes (13): ApiKeyBox, BackendUrlBox, BusinessText, CompanyNameBox, ConnectionStringBox, DsnBox, KeyHintText, StatusText (+5 more)

### Community 12 - "widgets_smoke_test.dart"
Cohesion: 0.06
Nodes (15): _analyticsPayload, container, _kpiTiles, main, _analyticsPayload, container, main, trendPaintFinder (+7 more)

### Community 13 - "tally/views.py"
Cohesion: 0.06
Nodes (71): TallyAgentAuthentication, TallyApiKeyAuthentication, TallyInvoiceSyncAction, Meta, TallyInvoiceSyncJob, Meta, IsTallyAdmin, IsTallyConnector (+63 more)

### Community 14 - "ArchivedItemPurgeTests"
Cohesion: 0.09
Nodes (10): Command, ArchivedItemRecord, delete_item_keep_history(), purge_archived_items(), _purge_eligibility(), purge_threshold(), PurgeResult, cleanup_orphaned_media_task() (+2 more)

### Community 15 - "Mobile Order Creation"
Cohesion: 0.03
Nodes (57): _addItem, build, _cardDecoration, _confirmMerge, createState, _customer, _customerCard, customerId (+49 more)

### Community 16 - "Mobile Agent Management"
Cohesion: 0.03
Nodes (64): _agent, agentId, agentName, _agents, _allVariants, _AssignScanSheet, _AssignScanSheetState, _AssignTab (+56 more)

### Community 17 - "Mobile Inventory & Sync"
Cohesion: 0.03
Nodes (71): active, _body, build, _categories, _category, _CategoryPickerSheet, _CategoryPickerSheetState, children (+63 more)

### Community 18 - "SizeRangeContext.tsx"
Cohesion: 0.08
Nodes (26): AdminNewOrderLayout(), AdminLayout(), NoLayout(), MainLayout(), OrderLayout(), LeaderboardItem, LeaderboardProps, AdminNavBar() (+18 more)

### Community 19 - "Mobile Analytics Screen"
Cohesion: 0.04
Nodes (54): _AnalyticsPreset, _applyCustom, _applyPreset, _body, build, _card, centered, createState (+46 more)

### Community 20 - "types/item.ts"
Cohesion: 0.04
Nodes (94): DisplayOrderField(), DisplayOrderFieldProps, EditVariantRow(), Props, ItemEditPage(), blankVariant(), uid(), Props (+86 more)

### Community 21 - "Mobile Stock Summary"
Cohesion: 0.03
Nodes (57): _breakdownRow, cmp, _compareNumeric, ComputedSummary, computeSummary, _content, createState, dispose (+49 more)

### Community 22 - "ProfilePage.tsx"
Cohesion: 0.06
Nodes (58): AdminHomePage(), AdminHomePageContent(), SimpleAgent, Tab, NewOrder(), OrderCard(), Preset, RangePresets() (+50 more)

### Community 23 - "react"
Cohesion: 0.08
Nodes (39): AdminNewOrderPage(), History(), Home(), Profile(), EditOrderScannerPage(), LoadError, OrderDetailsPage(), OrderScannerPage() (+31 more)

### Community 24 - "Mobile Bulk Import"
Cohesion: 0.04
Nodes (46): _addRow, _BackendError, _backendErrors, _badge, BulkImportScreen, _BulkImportScreenState, _cellText, _clearAll (+38 more)

### Community 25 - "item_edit_screen.dart"
Cohesion: 0.02
Nodes (106): _avatarBlock, backendId, build, _buildGroups, capitalized, _categories, _category, _confirmDeletePin (+98 more)

### Community 26 - "tally/serializers.py"
Cohesion: 0.04
Nodes (45): TallyRegistrationKey, Meta, TallyStockMaster, Meta, TallySyncBatch, Meta, TallyVoucherBatch, Meta (+37 more)

### Community 27 - "accounts/views.py"
Cohesion: 0.10
Nodes (17): POST /auth/login/ (Login), UserAdmin, PasswordResetToken, Meta, LoginRequestSerializer, LoginResponseSerializer, UserCreateSerializer, Meta (+9 more)

### Community 28 - "Mobile Test Fixtures"
Cohesion: 0.04
Nodes (43): agentDetailJson, agentJson, analyticsJson, asSyncItem, binding, customerJson, customerRequirementsJson, dioAdapter (+35 more)

### Community 29 - "ConnectionSettings"
Cohesion: 0.06
Nodes (45): ITallyInvoiceSyncClient, ITallyLedgerSyncClient, ITallySyncClient, SyncRegistrationResult, AgentIdentifier, Message, Success, Token (+37 more)

### Community 30 - "order_create_customer_screen.dart"
Cohesion: 0.04
Nodes (41): _body, build, createState, _creating, _customers, _customerTile, _debounce, dispose (+33 more)

### Community 31 - "Mobile Size & Piece Math"
Cohesion: 0.05
Nodes (38): build, ColorVariantDraft, _CommonBadge, commonName, commonPrice, commonType, copyWith, createState (+30 more)

### Community 32 - "return"
Cohesion: 0.06
Nodes (27): base, counter, deriveUsername, username, count, status, unpackedLineCount, every (+19 more)

### Community 33 - "qr_print_select_screen.dart"
Cohesion: 0.05
Nodes (36): QrLabel, _buildPdf, _category, createState, _error, _fabric, initState, _itemName (+28 more)

### Community 34 - "Mobile Order Item Selection"
Cohesion: 0.05
Nodes (42): _autoSelectSizeGroup, _availableStock, _back, build, byType, _content, createState, customerId (+34 more)

### Community 35 - "Mobile Customer Detail"
Cohesion: 0.04
Nodes (47): _body, _deleteAgent, _saveDetails, build, _addressCtrl, _agent, _agents, _avatar (+39 more)

### Community 36 - "Mobile Item Sync Store"
Cohesion: 0.05
Nodes (33): Delta Sync with Checksum Reconcile, adoptServerTime, applyStockRow, applyStockRows, archiveAfterDays, archiveCutoff, _box, check (+25 more)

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
Nodes (52): build, _classify, createState, dispose, _email, _emailError, _errorSub, _errorTitle (+44 more)

### Community 41 - "Ledger"
Cohesion: 0.07
Nodes (39): ISettingsRepository, Ledger, Address, Alias, BankAccountHolder, BankAccountNumber, BankBranch, BankName (+31 more)

### Community 42 - "Web Build Config"
Cohesion: 0.06
Nodes (34): eslintConfig, engines, node, name, packageManager, private, version, config (+26 more)

### Community 43 - "tally_settings_screen.dart"
Cohesion: 0.05
Nodes (28): build, build, _busy, _connections, _copyRow, createState, _error, _generateKey (+20 more)

### Community 44 - "get_auth_header"
Cohesion: 0.10
Nodes (5): AdminNonDraftActionTests, AdminPerformCreateTests, get_auth_header(), PatchGuardTests, UnpackedOrderItemsSuccessTests

### Community 45 - "Django App Registry"
Cohesion: 0.06
Nodes (11): AccountsConfig, AdminsConfig, AgentsConfig, BusinessConfig, CustomersConfig, DashboardConfig, ItemsConfig, NotificationConfig (+3 more)

### Community 46 - "Task"
Cohesion: 0.09
Nodes (5): CompanyMismatchException, ActualName, ExpectedName, BackendErrorReaderTests, XmlTallyDataSourceHttpTests

### Community 47 - "customer_new_screen.dart"
Cohesion: 0.06
Nodes (32): _addressCtrl, _agent, _agents, _contactCtrl, _contactRegex, createState, CustomerNewScreen, _CustomerNewScreenState (+24 more)

### Community 48 - "QR Label Fit Test"
Cohesion: 0.06
Nodes (25): a, concat, _contentStreams, _draw, _Drawn, kinds, _longName, main (+17 more)

### Community 49 - "IFileLogger"
Cohesion: 0.08
Nodes (11): SyncLogEntry, Action, Id, Message, RecordCount, Success, Timestamp, SqliteSettingsRepository (+3 more)

### Community 50 - "package:flutter_test/flutter_test.dart"
Cohesion: 0.03
Nodes (44): StockFlowButton, _analyticsPayload, container, main, main, main, container, main (+36 more)

### Community 51 - "package:flutter/material.dart"
Cohesion: 0.03
Nodes (71): indexed, isOrderItemFullyPacked, sortOrderItemsUnpackedFirst, totalPieces, _agentList, _agentRow, _applyRange, _body (+63 more)

### Community 52 - "Mobile Domain Models"
Cohesion: 0.06
Nodes (35): Agent, AgentAnalyticsRow, AgentAnalyticsSummary, AgentItemVariant, AgentUser, AnalyticsData, AnalyticsKpis, AssignedItem (+27 more)

### Community 53 - "item_categories_screen.dart"
Cohesion: 0.07
Nodes (28): _categoryField, _addCard, _addCategory, _body, build, _busyId, _cancelEdit, _categories (+20 more)

### Community 54 - "Draft Order Tests"
Cohesion: 0.10
Nodes (5): AdminAbandonedDraftListTests, AdminDraftVisibilityTests, DraftOwnershipTests, DraftSweepTests, OrderIdsCountTests

### Community 55 - "Mobile Item Sync Service"
Cohesion: 0.06
Nodes (25): attach, _attached, _bootstrap, _delta, detach, didChangeAppLifecycleState, _handleFailure, _inFlight (+17 more)

### Community 56 - "tally_customer_mapping_screen.dart"
Cohesion: 0.08
Nodes (24): _autoMatch, build, connectionId, createState, _customerSearch, _data, didUpdateWidget, dispose (+16 more)

### Community 57 - "Mobile Ordered Items"
Cohesion: 0.07
Nodes (30): createState, customer, customerCount, customerName, _CustomerRow, _customers, _error, _ErrorState (+22 more)

### Community 58 - "Web Dependencies Manifest"
Cohesion: 0.07
Nodes (30): dependencies, axios, class-variance-authority, clsx, date-fns, heic2any, js-cookie, lucide-react (+22 more)

### Community 59 - "_outbound_invoice_snapshot"
Cohesion: 0.08
Nodes (17): CustomerSerializer, Meta, classify_supply(), gst_state_code(), gst_state_name(), normalize_gst_registration_type(), tally_gst_registration_type(), validate_customer_gst() (+9 more)

### Community 60 - "users_screen.dart"
Cohesion: 0.05
Nodes (50): AgentAnalyticsScreen, _AgentAnalyticsScreenState, AnalyticsScreen, _AnalyticsScreenState, ItemAnalyticsScreen, _ItemAnalyticsScreenState, ForgotScreen, _ForgotScreenState (+42 more)

### Community 61 - "Mobile Push Notifications"
Cohesion: 0.07
Nodes (20): _available, init, _initialized, instance, itemId, _local, message, notification (+12 more)

### Community 62 - "auth/widgets.dart"
Cohesion: 0.07
Nodes (25): AuthAlert, AuthBranding, AuthCard, AuthSubmitButton, autofocus, build, children, controller (+17 more)

### Community 64 - "MainWindow"
Cohesion: 0.07
Nodes (11): IFileLogger, LogFilePath, Application, App, MainWindow, NavigationService, UserControl, AboutView (+3 more)

### Community 65 - "Mobile Dio API Client"
Cohesion: 0.08
Nodes (20): ApiClient, ApiException, data, dio, _extractMessage, hasToken, init, isNetwork (+12 more)

### Community 67 - "Mobile Theme"
Cohesion: 0.08
Nodes (23): AppColors, AppTheme, border, cardBorder, dispatched, dispatchedBg, dispatchedFg, grayBg (+15 more)

### Community 69 - "Order"
Cohesion: 0.05
Nodes (29): Command, AgentItemAssignNotifyResilienceTests, BrandAdmin, Command, Brand, Customer, ItemVariant, CustomerRequirementsAPITestBase (+21 more)

### Community 70 - "tally_imported_masters_screen.dart"
Cohesion: 0.10
Nodes (21): _connectionId, _connections, createState, _customerList, _customers, dispose, _error, _groupList (+13 more)

### Community 71 - ".admin_credentials"
Cohesion: 0.08
Nodes (7): AdminOverviewTests, AdminProvisioningTests, AdminViewerTests, auth_header(), CustomerProvisioningTests, GroupAssignmentTests, StockMasterConfigurationTests

### Community 73 - "TallyTestBase"
Cohesion: 0.07
Nodes (7): _normalized_balance(), AgentRegistrationTests, BalanceNormalizationTests, BrandlessAgentVisibilityTests, TallyManagementStage2Tests, TallyTestBase, VoucherSyncTests

### Community 74 - "ItemEditMatrixAPITests"
Cohesion: 0.07
Nodes (8): AdminDraftItemLookupTests, CustomerRequirementsIsolationTests, CustomerRequirementsSuccessTests, get_auth_header(), _image_bytes(), ItemEditMatrixAPITests, ItemSyncAPITests, _make_order_item()

### Community 75 - "ItemAssignment.tsx"
Cohesion: 0.16
Nodes (16): QRScanModal(), QRScanModalProps, AssignedItemsPDF(), AssignedItemsPDFProps, PDFVariant, styles, totalStock(), variantPieces() (+8 more)

### Community 76 - "Map"
Cohesion: 0.09
Nodes (19): kGentsSizes, kKidsSizes, kSizeRangePieceCount, kSizeRangeToSizes, null, pieceCountFor, singleSizeRangeFor, build (+11 more)

### Community 77 - "devDependencies"
Cohesion: 0.11
Nodes (19): devDependencies, eslint, eslint-config-next, jsdom, openapi-typescript, tailwindcss, @tailwindcss/postcss, @testing-library/dom (+11 more)

### Community 78 - "package:flutter_riverpod/flutter_riverpod.dart"
Cohesion: 0.05
Nodes (32): build, StockFlowApp, routerProvider, routeObserver, customerName, draftOrderJson, draftsBody, expiresIn (+24 more)

### Community 80 - "agent_new_screen.dart"
Cohesion: 0.08
Nodes (21): AgentNewScreen, _AgentNewScreenState, _contactCtrl, createState, dispose, _emailCtrl, _emailRegex, _existingUsernames (+13 more)

### Community 81 - "Web Image Utilities"
Cohesion: 0.27
Nodes (11): getCroppedFile(), getFitFile(), hasTransparency(), loadImage(), shrinkCanvas(), toFile(), computeShrinkSize(), JPEG_QUALITY (+3 more)

### Community 82 - "int?"
Cohesion: 0.02
Nodes (87): _settingsTab, build, _assigned, build, _connectionId, _connections, createState, dispose (+79 more)

### Community 83 - "react"
Cohesion: 0.08
Nodes (86): Step2AddColor(), Step1CommonDetails(), ASPECTS, CropModal(), Props, ItemCategoriesPage(), BrandDetailPage(), NewBrandPage() (+78 more)

### Community 84 - "Web Bulk Import"
Cohesion: 0.15
Nodes (17): BackendError, BulkImportPage(), ColumnDef, COLUMNS, CustomerRow, EditableCell(), emptyRow(), ErrorMap (+9 more)

### Community 85 - "Web Component Config"
Cohesion: 0.11
Nodes (18): aliases, components, hooks, lib, ui, utils, iconLibrary, registries (+10 more)

### Community 86 - "Route /admin"
Cohesion: 0.20
Nodes (9): _goBack, _messageScaffold, _errorScaffold, _handleLeave, _place, build, _deleteOrder, _header (+1 more)

### Community 87 - "Web TypeScript Config"
Cohesion: 0.11
Nodes (18): compilerOptions, allowJs, esModuleInterop, incremental, isolatedModules, jsx, lib, module (+10 more)

### Community 88 - "(auth)/page.tsx"
Cohesion: 0.18
Nodes (20): ForgotPassword(), Status, classifyError(), ERROR_MESSAGES, ErrorType, Login(), ResetPasswordForm(), ResetPasswordPage() (+12 more)

### Community 89 - "summary_row_navigation_test.dart"
Cohesion: 0.08
Nodes (19): _allRenderedTexts, _expectNoMojibake, main, markers, out, container, lastEditLocation, main (+11 more)

### Community 92 - "Mobile Price Input"
Cohesion: 0.12
Nodes (14): decDigits, formatEditUpdate, hasDot, intDigits, kMaxItemPrice, kMaxPriceDecimalDigits, kMaxPriceIntegerDigits, out (+6 more)

### Community 93 - "Customer Tests"
Cohesion: 0.19
Nodes (3): CustomerCreateNotifyTests, CustomerListAdminTests, get_auth_header()

### Community 94 - "formatters.dart"
Cohesion: 0.09
Nodes (18): activeFilterCount, _apiDate, archiveCountdownLabel, count, date, _displayDate, formatDate, formatDateShort (+10 more)

### Community 95 - "status_maps.dart"
Cohesion: 0.25
Nodes (5): from, OrderStatus, statusBadgeColors, statusBarColor, unknown

### Community 97 - "tally/services.py"
Cohesion: 0.04
Nodes (53): TallyBillOutstanding, Meta, TallyCustomerOutstanding, Meta, TallyLedger, Meta, TallyLedgerSyncAction, Meta (+45 more)

### Community 98 - "Customer"
Cohesion: 0.13
Nodes (20): _agent_company_ids(), ancestry(), assigned_agents(), assignment_conflicts(), company_customers(), execute_migration(), preview_migration(), publish_customers() (+12 more)

### Community 99 - "AgentItemAssignmentQRFlowTests"
Cohesion: 0.19
Nodes (3): AgentDeleteInfoTests, AgentItemAssignmentQRFlowTests, get_auth_header()

### Community 100 - "ItemVariantSize"
Cohesion: 0.06
Nodes (13): ItemVariantSize, Meta, CreateItemSerializer, ItemVariantRequestSerializer, ItemVariantSerializer, Meta, ItemVariantSizeRequestSerializer, ItemVariantSizeSerializer (+5 more)

### Community 101 - "order_create_search_screen.dart"
Cohesion: 0.10
Nodes (21): _applyQuery, _backToOrder, _body, build, createState, customerId, _entries, _error (+13 more)

### Community 102 - "StockFlowTallyAgent.Infrastructure.csproj"
Cohesion: 0.07
Nodes (27): net8.0-windows, coverlet.collector (6.0.0), Microsoft.Data.Sqlite (10.0.13), Microsoft.Extensions.DependencyInjection (10.0.13), Microsoft.Extensions.Hosting (10.0.13), Microsoft.Extensions.Logging.Abstractions (10.0.13), Microsoft.Extensions.Logging.Console (10.0.13), Microsoft.NET.Test.Sdk (17.8.0) (+19 more)

### Community 103 - "Voucher"
Cohesion: 0.12
Nodes (14): Voucher, AlterId, Date, ExternalId, IsCancelled, LedgerEntries, Narration, PartyLedgerName (+6 more)

### Community 105 - "Mobile Perf Utils"
Cohesion: 0.17
Nodes (7): enabled, end, log, Perf, _releaseEnabled, start, _sw

### Community 106 - "Mobile Display Order Utils"
Cohesion: 0.17
Nodes (11): colorNumberLabel, compareItemNamesAsc, compareItemNamesDesc, n, _numRegex, parsed, ta, tb (+3 more)

### Community 107 - "StockFlowTallyAgent.Core.Models"
Cohesion: 0.08
Nodes (11): StockFlowTallyAgent.Tests, StockFlowTallyAgent.Core.Models, StockFlowTallyAgent.Infrastructure.Logging, StockFlowTallyAgent.Core.Interfaces, StockFlowTallyAgent.Infrastructure.Data, StockFlowTallyAgent.Infrastructure.Sync, StockFlowTallyAgent.Infrastructure.Odbc, StockFlowTallyAgent.Infrastructure.Http (+3 more)

### Community 108 - "cn"
Cohesion: 0.11
Nodes (29): AccordionTrigger(), Avatar(), AvatarBadge(), AvatarFallback(), AvatarGroup(), AvatarGroupCount(), AvatarImage(), Card() (+21 more)

### Community 109 - "tally_data_viewer_screen.dart"
Cohesion: 0.05
Nodes (39): _agents, build, _buildConnectionSelector, _buildGroupsTab, _buildInvoiceSyncTab, _buildLedgersTab, _buildOutstandingTab, _buildOverview (+31 more)

### Community 110 - "Web NPM Scripts"
Cohesion: 0.20
Nodes (10): scripts, build, dev, lint, local, mobile, start, test (+2 more)

### Community 111 - "Agent"
Cohesion: 0.05
Nodes (43): GET /admins/ (Show All Admins), PUT /agents/1/ (Update 1 Agent), POST /admins/ (Register Admin), GET /customers/ (Show All Customers), GET /agents/profile/2, GET /admins/1 (Show 1 Admin), GET /agents/ (Get All Agents), PATCH /customers/2/ (Partial Update) (+35 more)

### Community 112 - "BackendHttpError"
Cohesion: 0.25
Nodes (8): BackendHttpError, ContentType, Detail, IsHtml, Message, Operation, ReasonPhrase, StatusCode

### Community 113 - "Mobile Text Symbols"
Cohesion: 0.22
Nodes (8): kArrow, kBullet, kEllipsis, kEmDash, kEnDash, kMiddleDot, kMultiply, kRupee

### Community 114 - "tally_sync_control.dart"
Cohesion: 0.03
Nodes (54): _approve, build, _busy, createState, DispatchInvoiceReviewScreen, _DispatchInvoiceReviewScreenState, dispose, _error (+46 more)

### Community 116 - "customers/views.py"
Cohesion: 0.04
Nodes (17): check_admin_pin(), IsAgent, IsSuperuser, AdminSerializer, Meta, AdminViewSet, BrandSerializer, Meta (+9 more)

### Community 117 - "measure_test.dart"
Cohesion: 0.13
Nodes (11): _busyCount, deadline, main, navLabel, pump, _pumpUntil, sw, _tabTtc (+3 more)

### Community 120 - "order_flow_utils.dart"
Cohesion: 0.09
Nodes (19): availableSizeRanges, availableStockForSizeGroup, clear, computeDuplicateGroups, customerId, groups, itemName, map (+11 more)

### Community 122 - "Mobile App Config"
Cohesion: 0.33
Nodes (4): AppConfig, baseUrl, mediaDomain, resolveImageUrl

### Community 123 - "agent_detail_lazy_items_test.dart"
Cohesion: 0.14
Nodes (11): agent, agentWithAssignedItems, allVariants, assignedCount, container, main, mockAgentDetail, _name (+3 more)

### Community 124 - "Key Features"
Cohesion: 0.18
Nodes (10): Access Control, Admin Dashboard, Inventory Management, Key Features, Order Management, Sales Agent Tools, Stock Flow, Tech Stack (+2 more)

### Community 127 - "Stock Flow Mobile (Android Admin App)"
Cohesion: 0.25
Nodes (7): 1. Scaffold the Android platform, 2. Android manifest tweaks, 3. Dependencies, 4. Run / build, 5. Verify, Notes / known parity gaps, Stock Flow Mobile (Android Admin App)

### Community 128 - "Item"
Cohesion: 0.04
Nodes (41): PUT /items/2/ (Update 1 order), GET /items/size-ranges/ (Size Range), DELETE /items/1/ (Delete Item), POST /items/ (Register Items), PATCH /items/2/ (Partial Update), PUT /items/2/ (Update 1 item), GET /items/by-qr/ (Fetch With QR), GET /items/ (Show All Items) (+33 more)

### Community 130 - "Web Auth Middleware"
Cohesion: 0.67
Nodes (3): config, isTokenExpired(), proxy()

### Community 133 - "admin_company"
Cohesion: 0.05
Nodes (26): admin_company(), IsTallyAgent, user_company_id(), TallyCustomerMappingSerializer, Meta, TallyGroupAssignmentSerializer, Meta, TallyGroupSerializer (+18 more)

### Community 135 - "CancellationToken"
Cohesion: 0.10
Nodes (12): CompanyInfo, Address, Email, Gstin, Guid, Name, Phone, OdbcTallyDataSource (+4 more)

### Community 136 - "frontend/AGENTS.md"
Cohesion: 0.40
Nodes (3): Architecture, Commands, Conventions

### Community 137 - "UserControl"
Cohesion: 0.24
Nodes (12): ActivityText, CompanyText, DsnText, LastSyncText, LastTestedText, RegistrationText, StateText, StatusText (+4 more)

### Community 141 - "summary/page.tsx"
Cohesion: 0.19
Nodes (15): ComputedSummary, computeSummary(), formatCurrency(), getPieceCount(), getSortName(), ItemSummary, normalizeAdminItem(), SINGLE_SIZE_PIECE_COUNT (+7 more)

### Community 142 - "agent/order/new/[id]/[qr]/page.tsx"
Cohesion: 0.17
Nodes (19): EditProductDetailPage(), ProductHeader(), ProductHeaderProps, ProductImage(), ProductImageProps, ProductInfo(), ProductInfoProps, QuantitySelector() (+11 more)

### Community 143 - "FakeHandler"
Cohesion: 0.30
Nodes (5): FakeHandler, Calls, LastRequestBody, LastRequestUri, TallyBackendClientTests

### Community 144 - "StockFlow / XL Apparals: Tally-managed customer workflow"
Cohesion: 0.20
Nodes (9): Agent selection and orders, APIs and Admin UI, Classification, import and synchronization, Implementation and modified files, Known limitations and manual verification, Migration safety and rollback, Skills, StockFlow / XL Apparals: Tally-managed customer workflow (+1 more)

### Community 145 - "App.xaml.cs"
Cohesion: 0.29
Nodes (3): StockFlowTallyAgent.Infrastructure, StockFlowTallyAgent.Desktop.Services, Class1

### Community 182 - "ImagePreview.tsx"
Cohesion: 0.15
Nodes (20): ImagePreviewProps, Button(), buttonVariants, Calendar(), CalendarDayButton(), Props, ShareImageButton(), DatePickerProps (+12 more)

### Community 183 - "vitest"
Cohesion: 0.10
Nodes (10): clearFormDataContentType(), itemToFormData(), objectToFormData(), appendFormData(), compareByVariantOrder(), variantOrderValue(), qrcode, @testing-library/react (+2 more)

### Community 185 - "OutboundInvoice"
Cohesion: 0.05
Nodes (48): InvoiceSyncJobResult, Found, Invoice, InvoiceNumber, JobId, JobType, LedgerName, Message (+40 more)

### Community 186 - "dashboard/views.py"
Cohesion: 0.12
Nodes (4): OrderItemSerializer, Meta, OrderSerializer, Meta

### Community 187 - "OrderSnapshotAfterPurgeAPITests"
Cohesion: 0.11
Nodes (4): ArchivedItemsAPITests, ItemCreateMultipartAPITests, ManualDeleteRegressionTests, OrderSnapshotAfterPurgeAPITests

### Community 188 - "TallyCompanyConnection"
Cohesion: 0.26
Nodes (12): TallyAgentAdmin, TallyAgentGroupAssignmentAdmin, TallyBillOutstandingAdmin, TallyCompanyConnectionAdmin, TallyConnectorApiKeyAdmin, TallyCustomerOutstandingAdmin, TallyLedgerAdmin, TallyLedgerGroupAdmin (+4 more)

### Community 190 - "TallyOutstandingLineSerializer"
Cohesion: 0.10
Nodes (16): TallyAgentOptionSerializer, Meta, TallyLedgerDetailSerializer, Meta, TallyOutstandingLineSerializer, Meta, TallySnapshotSummarySerializer, Meta (+8 more)

### Community 192 - "notification/tests.py"
Cohesion: 0.07
Nodes (12): DeviceToken, PushSubscription, _get_fcm_app(), send_fcm_to_user(), send_push_to_user(), NotifyDispatchTests, admin_user_ids(), notify_user_safely() (+4 more)

### Community 193 - "TallyCompanyConnection"
Cohesion: 0.11
Nodes (7): Command, TallyAgent, Meta, TallyCompanyConnection, Meta, TallyRegistrationKeyCreateSerializer, TallyRegistrationKeyView

### Community 194 - "HistoryView"
Cohesion: 0.29
Nodes (5): LogsGrid, StatusText, UserControl, TextBlock, DataGrid

### Community 196 - "accounts/tests.py"
Cohesion: 0.36
Nodes (3): get_auth_header(), make_admin(), VerifyPinTests

### Community 200 - "TallyConnectorApiKey"
Cohesion: 0.14
Nodes (9): _bearer_token(), TallyConnectorApiKey, Meta, TallyConnectorKeyCreateSerializer, TallyConnectorKeySerializer, Meta, _admin_connector_key(), AdminConnectorKeyRotateView (+1 more)

### Community 203 - "tally_customer_administration.dart"
Cohesion: 0.09
Nodes (23): _assign, build, _confirm, _connection, connections, createState, _error, _generation (+15 more)

### Community 204 - "Tally Fixes + Ledger-to-Customer Mapping - Progress Report"
Cohesion: 0.18
Nodes (10): Auto-Link Service (`backend/apps/tally/services.py`), Files Modified, Model Changes (`backend/apps/tally/models.py`), Part 2: Ledger-to-Customer Mapping Design, Part 3: Mobile Admin (Not Implemented Per Rules), Tally Agent (`tally-agent/.../Odbc/OdbcTallyDataSource.cs`), Tally Fixes + Ledger-to-Customer Mapping - Progress Report, Unit Tests (`tally-agent/tests/StockFlowTallyAgent.Tests/OdbcTallyDataSourceTests.cs`) (+2 more)

### Community 205 - "ordered_items_test.dart"
Cohesion: 0.06
Nodes (19): container, editCartMarker, main, pendingOrder, pumpStatus, router, main, container (+11 more)

### Community 206 - "tally_sync_control_test.dart"
Cohesion: 0.14
Nodes (12): advance, completions, connection, container, getCalls, main, mockStatus, mockSubmit (+4 more)

### Community 212 - "TallyPrime Controlled Test-Company Validation Procedure"
Cohesion: 0.20
Nodes (9): 0. Prerequisites, 1. Configure the test connection (backend), 2. Gate checks (must fail before the gate is opened), 3. Ledger masters — XML contract validation (TEST_IMPORT), 4. Sales voucher — XML contract validation (TEST_IMPORT), 5. Lease & unknown-outcome drills, 6. Statutory XML audit — known gaps and live-verification list, 7. Sign-off (+1 more)

### Community 213 - "LedgerSyncJobResult"
Cohesion: 0.09
Nodes (26): LedgerSyncJobResult, CustomerName, Found, JobId, JobType, Ledger, Message, Operation (+18 more)

### Community 214 - "DeviceTokenEndpointTests"
Cohesion: 0.14
Nodes (3): DeviceTokenEndpointTests, get_auth_header(), SendFcmTaskTests

### Community 215 - "XmlTallyDataSource"
Cohesion: 0.06
Nodes (20): CompanyNotFoundException, ITallyDataSource, LedgerGroup, Depth, ExternalId, Name, ParentExternalId, Path (+12 more)

### Community 217 - "item_analytics_screen_test.dart"
Cohesion: 0.07
Nodes (20): _item, main, name, price, type, _wrap, _analyticsPayload, container (+12 more)

### Community 220 - "PageLoading"
Cohesion: 0.19
Nodes (13): EditOrderPage(), QRPrintPage(), Item, QRLabelPdf(), QRLabelPdfProps, styles, Variant, QRPrintItem (+5 more)

### Community 221 - "TallyLedgerSyncJobSerializer"
Cohesion: 0.19
Nodes (8): TallyLedgerSyncJob, Meta, TallyLedgerSyncJobSerializer, Meta, AdminLedgerSyncJobView, AdminLedgerSyncReconcileView, AdminLedgerSyncRetryView, _apply_ledger_readback()

### Community 222 - "tally_invoice_status.dart"
Cohesion: 0.40
Nodes (4): gstRegistrationLabel, number, tallyInvoiceNumberLabel, tallyInvoiceStatus

### Community 224 - "tally_accounting_screen.dart"
Cohesion: 0.08
Nodes (25): _apply, _connectionId, _connections, createState, dispose, _error, initState, ledger (+17 more)

### Community 225 - "TallyStockMasterConfigurationSerializer"
Cohesion: 0.27
Nodes (5): TallyStockMasterConfigurationSerializer, Meta, AdminStockMasterConfigurationDetailView, AdminStockMasterConfigurationView, AdminStockMasterVerifyView

### Community 226 - "package:go_router/go_router.dart"
Cohesion: 0.04
Nodes (45): build, createState, dispose, _email, _error, _loading, _sent, _shake (+37 more)

### Community 228 - "lucide-react"
Cohesion: 0.06
Nodes (33): Page(), SettingsPage(), Tab, Page(), OrderDetailHeader(), OrderDetailHeaderProps, BrandsList(), TransportsList() (+25 more)

### Community 231 - "alert.tsx"
Cohesion: 0.42
Nodes (7): Alert(), AlertDescription(), AlertTitle(), alertVariants, AlertDestructive(), AlertDestructiveProps, class-variance-authority

### Community 232 - "Window"
Cohesion: 0.31
Nodes (8): BtnAbout, BtnDashboard, BtnHistory, BtnSettings, MainContent, Window, Button, ContentControl

### Community 234 - "ConnectorMapResult"
Cohesion: 0.33
Nodes (6): ConnectorMapResult, BusinessName, CompanyName, Identifier, Message, Success

### Community 235 - "Tally ↔︎ Customer Mapping & Outstanding Amounts Visibility Proposal"
Cohesion: 0.33
Nodes (5): 1. Ledger → Customer Mapping, 2. Outstanding Amounts Visibility, Naming conventions to support, Suggested approach, Tally ↔︎ Customer Mapping & Outstanding Amounts Visibility Proposal

### Community 240 - "ConnectorContextResult"
Cohesion: 0.50
Nodes (4): ConnectorContextResult, BusinessName, Message, Success

## Knowledge Gaps
- **2550 isolated node(s):** `stock_flow_backend`, `date-fns`, `react-dom`, `sharp`, `web-push` (+2545 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 3701 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **85 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Order` connect `useAuth` to `accounts/views.py`, `Mobile Domain Models`, `types/order.ts`?**
  _High betweenness centrality (0.231) - this node is a cross-community bridge._
- **What connects `stock_flow_backend`, `date-fns`, `react-dom` to the rest of the system?**
  _2550 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `orders/views.py` be split into smaller, more focused modules?**
  _Cohesion score 0.034819130199160005 - nodes in this community are weakly interconnected._
- **Why does `Stock Flow Three-Tier Architecture` connect `Mobile Domain Models` to `useAuth`, `Order`?**
  _High betweenness centrality (0.170) - this node is a cross-community bridge._
- **Should `Database Migrations` be split into smaller, more focused modules?**
  _Cohesion score 0.015078277180578602 - nodes in this community are weakly interconnected._
- **Why does `Order` connect `Order` to `orders/views.py`, `Item`, `tally/views.py`, `ArchivedItemPurgeTests`, `get_auth_header`, `Mobile Domain Models`, `Draft Order Tests`, `dashboard/views.py`, `OrderSnapshotAfterPurgeAPITests`, `_outbound_invoice_snapshot`, `OrderEditBusinessScopeTests`, `AdminDraftRejectTests`, `TallyCustomerWorkflowTests`, `.admin_credentials`, `ItemEditMatrixAPITests`, `OrderEditFlowTests`, `Analytics Tests`, `Customer Tests`, `Postgres Row Lock Tests`, `tally/services.py`, `Customer`, `AgentItemAssignmentQRFlowTests`, `SyncAuditTests`, `Agent`, `customers/views.py`, `AdminDraftRetrieveTests`?**
  _High betweenness centrality (0.129) - this node is a cross-community bridge._
- **Should `Mobile Models & Domain Helpers` be split into smaller, more focused modules?**
  _Cohesion score 0.013986013986013986 - nodes in this community are weakly interconnected._