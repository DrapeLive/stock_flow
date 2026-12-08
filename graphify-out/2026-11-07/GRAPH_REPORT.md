# Graph Report - stock_flow  (2026-11-07)

## Corpus Check
- 801 files · ~479,039 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 859 file(s) not represented in the graph (top: .dll 461, .gz 112, .so 84)

## Summary
- 7706 nodes · 17975 edges · 243 communities (150 shown, 93 thin omitted)
- Extraction: 92% EXTRACTED · 8% INFERRED · 0% AMBIGUOUS · INFERRED: 1473 edges (avg confidence: 0.92)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `363d75c8`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- orders/views.py
- django_db
- Mobile Models & Domain Helpers
- next
- Mobile Shared Widgets
- Mobile Dashboard Screens
- order_status_screen.dart
- PageLoading
- .agent_credentials
- Mobile Repository Layer
- ../../shared/widgets.dart
- UserControl
- items_image_preview_test.dart
- tally/views.py
- ArchivedItemPurgeTests
- Mobile Order Creation
- Mobile Agent Management
- Mobile Inventory & Sync
- django_db_models_deletion
- Mobile Analytics Screen
- types/item.ts
- Mobile Stock Summary
- agent/order/new/[id]/[qr]/page.tsx
- item_edit_screen.dart
- Mobile Bulk Import
- orderList/OrderList.tsx
- e2e_sync_check.py
- User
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
- package:flutter/services.dart
- get_auth_header
- Django App Registry
- Task
- XmlTallyDataSourceTests
- QR Label Fit Test
- IFileLogger
- syncClient
- item_analytics_screen.dart
- Mobile Domain Models
- item_categories_screen.dart
- Draft Order Tests
- Mobile Item Sync Service
- data/repositories.dart
- Mobile Ordered Items
- Web Dependencies Manifest
- _outbound_invoice_snapshot
- users_screen.dart
- Mobile Push Notifications
- accounts/views.py
- app_router.dart
- MainWindow
- Mobile Dio API Client
- App.g.cs
- Mobile Theme
- TallyCustomerWorkflowTests
- Agent
- events.py
- .admin_credentials
- tally/serializers.py
- TallyConnectorKeyTests
- ItemEditMatrixAPITests
- ItemAssignment.tsx
- dispatch_invoice_review_screen.dart
- devDependencies
- helpers.dart
- SyncAuditTests
- tally_settings_screen.dart
- Web Image Utilities
- int?
- react
- Web Bulk Import
- Web Component Config
- next
- Web TypeScript Config
- order_flow_utils.dart
- summary_row_navigation_test.dart
- Notification Resilience Tests
- Analytics Tests
- Mobile Price Input
- Customer Tests
- formatters.dart
- status_maps.dart
- Postgres Row Lock Tests
- qr_label_screen.dart
- summary/page.tsx
- AgentItemAssignmentQRFlowTests
- agent_detail_lazy_items_test.dart
- order_create_search_screen.dart
- StockFlowTallyAgent.Infrastructure.csproj
- Voucher
- widgets_smoke_test.dart
- Mobile Perf Utils
- Mobile Display Order Utils
- StockFlowTallyAgent.Core.Models
- react
- tally_data_viewer_screen.dart
- Web NPM Scripts
- sync_client.dart
- BackendHttpError
- Mobile Text Symbols
- dispatch_invoice_review_screen.dart
- OrderEditBusinessScopeTests
- OrderSnapshotAfterPurgeAPITests
- sync_device_test.dart
- Session
- 3. Summary of Delivered Changes
- AdminDraftAcceptTests
- Mobile App Config
- variant_image_source_test.dart
- Key Features
- tally/services.py
- AdminDraftRetrieveTests
- Stock Flow Mobile (Android Admin App)
- Item
- Web Auth Middleware
- accounts/migrations/0001_initial.py
- Android MainActivity
- DispatchInvoiceSerializer
- Web Size Constants
- IReadOnlyList
- frontend/AGENTS.md
- UserControl
- Web PostCSS Config
- Tally Fixes + Ledger-to-Customer Mapping - Progress Report
- SendFcmTaskTests
- FakeHandler
- StockFlow / XL Apparals: Tally-managed customer workflow
- app/layout.tsx
- Yaak Password Request
- Django Project Package
- frontend/README.md
- stock_flow_admin
- AGENTS.md
- notify_user_safely
- sync_store.dart
- opencode.json
- OutboundInvoice
- vitest
- App.xaml.cs
- Window
- AdminDraftEndToEndTests
- order_status_packing_test.dart
- notification/tasks.py
- TallyAgent
- AdminSerializer
- accounts/admin.py
- VerifyPinTests
- StockFlowTallyAgent.Core/Class1.cs
- Command
- tally_customer_administration.dart
- sys
- widgets_smoke_test.dart
- tally_sync_control_test.dart
- qr_label_test.dart
- TallyPrime Controlled Test-Company Validation Procedure
- LedgerSyncJobResult
- DeviceTokenEndpointTests
- XmlTallyDataSource
- tally-customer-migration.md
- package:flutter_test/flutter_test.dart
- TallyManagementStage2Tests
- tally_invoice_status.dart
- LedgerSyncJobTests
- tally_accounting_screen.dart
- compareByVariantOrder
- AdminDraftAcceptTests
- UserCreateSerializer
- admin/order/status/[id]/page.tsx
- record_change
- LedgerHierarchyClassificationTests
- AnalyticsAgentBreakdownTests
- ConcurrentFinalizePostgresTests
- ConnectorMapResult
- tally_accounting_screen_test.dart
- Realtime sync deployment
- AdminNonDraftActionTests
- SimpleBrandSerializer
- AgentSerializer

## God Nodes (most connected - your core abstractions)
1. `get_auth_header()` - 118 edges
2. `react` - 114 edges
3. `Order` - 98 edges
4. `lucide-react` - 98 edges
5. `ConnectionSettings` - 84 edges
6. `Agent` - 83 edges
7. `cn()` - 81 edges
8. `Customer` - 78 edges
9. `next` - 73 edges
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

## Communities (243 total, 93 thin omitted)

### Community 0 - "orders/views.py"
Cohesion: 0.03
Nodes (61): GET /orders/9/invoice (Invoive), POST /orders/1/add-item/ (Add Item), DELETE /orders/16/ (Delete order), POST /orders/ (Register orders), GET /orders/ (Show All orders), PATCH /orders/2/ (Partial Update), GET /orders/1 (Show 1 orders), admin_business() (+53 more)

### Community 1 - "django_db"
Cohesion: 0.02
Nodes (45): Migration, Migration, Migration, Migration, Migration, Migration, Migration, Migration (+37 more)

### Community 2 - "Mobile Models & Domain Helpers"
Cohesion: 0.01
Nodes (139): access, action, address, agentAnalytics, agentName, agents, asInt, assignedItems (+131 more)

### Community 3 - "next"
Cohesion: 0.06
Nodes (59): CustomersPage(), Tab, AdminLayout(), AgentCustomersPage(), MyItemsPage(), normalizeAgentItem(), AdminsList(), AgentsList() (+51 more)

### Community 4 - "Mobile Shared Widgets"
Cohesion: 0.02
Nodes (118): AnalyticsDateRangeBar, _AnalyticsDateRangeBarState, PasswordField, _PasswordFieldState, TallyAgentAssignmentScreen, _TallyAgentAssignmentScreenState, _CustomerAdminPage, _CustomerAdminPageState (+110 more)

### Community 5 - "Mobile Dashboard Screens"
Cohesion: 0.02
Nodes (116): _acceptDraft, _actingDrafts, activeCount, AdminTab, _agentDropdown, _agentFilter, _agents, _applyFilters (+108 more)

### Community 6 - "order_status_screen.dart"
Cohesion: 0.01
Nodes (150): AuthAlert, AuthBranding, AuthCard, AuthSubmitButton, autofocus, build, children, controller (+142 more)

### Community 7 - "PageLoading"
Cohesion: 0.05
Nodes (67): AdminNewOrderPage(), EditOrderPage(), QRPrintPage(), EditOrderPage(), LoadError, OrderDetailsPage(), InvoicePage(), urlToDataUrl() (+59 more)

### Community 8 - ".agent_credentials"
Cohesion: 0.19
Nodes (4): FinalizeSyncTests, StaleRunSweepTests, StartSyncTests, SyncFlowTests

### Community 9 - "Mobile Repository Layer"
Cohesion: 0.01
Nodes (145): acceptDraft, accountingReadiness, active, addItem, agent, AgentRepo, agents, allVariants (+137 more)

### Community 10 - "../../shared/widgets.dart"
Cohesion: 0.06
Nodes (29): _appliedFrom, _appliedTo, _apply, _applying, build, busy, createState, _dateField (+21 more)

### Community 11 - "UserControl"
Cohesion: 0.21
Nodes (13): ApiKeyBox, BackendUrlBox, BusinessText, CompanyNameBox, ConnectionStringBox, DsnBox, KeyHintText, StatusText (+5 more)

### Community 12 - "items_image_preview_test.dart"
Cohesion: 0.06
Nodes (21): _analyticsPayload, container, main, categoryJson, container, entries, main, pumpInventory (+13 more)

### Community 13 - "tally/views.py"
Cohesion: 0.02
Nodes (146): _bearer_token(), TallyAgentAuthentication, TallyApiKeyAuthentication, TallyInvoiceSyncAction, Meta, TallyLedgerSyncAction, Meta, TallyLedgerSyncJob (+138 more)

### Community 14 - "ArchivedItemPurgeTests"
Cohesion: 0.08
Nodes (8): Command, ArchivedItemRecord, purge_archived_items(), PurgeResult, cleanup_orphaned_media_task(), purge_archived_items_task(), ArchivedItemPurgeTests, ArchivedItemsAPITests

### Community 15 - "Mobile Order Creation"
Cohesion: 0.03
Nodes (66): _goBack, _messageScaffold, _addItem, build, _cardDecoration, _confirmMerge, createState, _customer (+58 more)

### Community 16 - "Mobile Agent Management"
Cohesion: 0.03
Nodes (66): _agent, AgentDetailScreen, _AgentDetailScreenState, agentId, agentName, _agents, _allVariants, _AssignScanSheet (+58 more)

### Community 17 - "Mobile Inventory & Sync"
Cohesion: 0.03
Nodes (71): active, _body, build, _categories, _category, _CategoryPickerSheet, _CategoryPickerSheetState, children (+63 more)

### Community 18 - "django_db_models_deletion"
Cohesion: 0.02
Nodes (40): Migration, Migration, Migration, Migration, Migration, Migration, Migration, Migration (+32 more)

### Community 19 - "Mobile Analytics Screen"
Cohesion: 0.03
Nodes (66): indexed, isOrderItemFullyPacked, sortOrderItemsUnpackedFirst, totalPieces, _AnalyticsPreset, _applyCustom, _applyPreset, _body (+58 more)

### Community 20 - "types/item.ts"
Cohesion: 0.04
Nodes (96): DisplayOrderField(), DisplayOrderFieldProps, EditVariantRow(), Props, ItemEditPage(), blankVariant(), uid(), Props (+88 more)

### Community 21 - "Mobile Stock Summary"
Cohesion: 0.03
Nodes (59): _breakdownRow, cmp, _compareNumeric, ComputedSummary, computeSummary, _content, createState, dispose (+51 more)

### Community 22 - "agent/order/new/[id]/[qr]/page.tsx"
Cohesion: 0.08
Nodes (40): Profile(), History(), Home(), Profile(), EditProductDetailPage(), EditOrderScannerPage(), ProductHeader(), ProductHeaderProps (+32 more)

### Community 23 - "item_edit_screen.dart"
Cohesion: 0.02
Nodes (108): _avatarBlock, backendId, build, _buildGroups, capitalized, _categories, _category, _confirmDeletePin (+100 more)

### Community 24 - "Mobile Bulk Import"
Cohesion: 0.04
Nodes (46): _addRow, _BackendError, _backendErrors, _badge, BulkImportScreen, _BulkImportScreenState, _cellText, _clearAll (+38 more)

### Community 25 - "orderList/OrderList.tsx"
Cohesion: 0.07
Nodes (42): AdminHomePage(), AdminHomePageContent(), SimpleAgent, Tab, OrderCard(), OrderCardProps, statusConfig, EMPTY_LABELS (+34 more)

### Community 26 - "e2e_sync_check.py"
Cohesion: 0.12
Nodes (30): auth(), check(), connect_ws(), create_item(), drain(), _durable_rows(), get_ticket(), is_event() (+22 more)

### Community 27 - "User"
Cohesion: 0.07
Nodes (25): GET /admins/ (Show All Admins), PUT /agents/1/ (Update 1 Agent), POST /admins/ (Register Admin), GET /customers/ (Show All Customers), GET /agents/profile/2, GET /admins/1 (Show 1 Admin), GET /agents/ (Get All Agents), PATCH /customers/2/ (Partial Update) (+17 more)

### Community 28 - "Mobile Test Fixtures"
Cohesion: 0.04
Nodes (44): agentDetailJson, agentJson, analyticsJson, asSyncItem, binding, clearSync, customerJson, customerRequirementsJson (+36 more)

### Community 29 - "ConnectionSettings"
Cohesion: 0.06
Nodes (45): ITallyInvoiceSyncClient, ITallyLedgerSyncClient, ITallySyncClient, SyncRegistrationResult, AgentIdentifier, Message, Success, Token (+37 more)

### Community 30 - "order_create_customer_screen.dart"
Cohesion: 0.03
Nodes (58): build, createState, dispose, _email, _error, ForgotScreen, _ForgotScreenState, _loading (+50 more)

### Community 31 - "Mobile Size & Piece Math"
Cohesion: 0.05
Nodes (38): build, ColorVariantDraft, _CommonBadge, commonName, commonPrice, commonType, copyWith, createState (+30 more)

### Community 32 - "return"
Cohesion: 0.06
Nodes (25): base, counter, deriveUsername, username, count, status, unpackedLineCount, every (+17 more)

### Community 33 - "qr_print_select_screen.dart"
Cohesion: 0.10
Nodes (20): _buildPdf, bytes, _category, createState, _error, _fabric, hasItem, initState (+12 more)

### Community 34 - "Mobile Order Item Selection"
Cohesion: 0.05
Nodes (42): _autoSelectSizeGroup, _availableStock, _back, build, byType, _content, createState, customerId (+34 more)

### Community 35 - "Mobile Customer Detail"
Cohesion: 0.03
Nodes (79): _body, _deleteAgent, _saveDetails, build, _addressCtrl, _agent, _agents, _avatar (+71 more)

### Community 36 - "Mobile Item Sync Store"
Cohesion: 0.06
Nodes (33): Delta Sync with Checksum Reconcile, adoptServerTime, applyStockRow, applyStockRows, archiveAfterDays, archiveCutoff, _box, check (+25 more)

### Community 37 - "ImagePreview.tsx"
Cohesion: 0.10
Nodes (30): AdminAnalyticsPage(), AgentHorizontalBarChart(), AgentHorizontalBarChartProps, CustomerBarChart(), CustomerBarChartProps, ItemBarChart(), ItemBarChartProps, KpiTilesProps (+22 more)

### Community 38 - "Mobile Hive Cache"
Cohesion: 0.05
Nodes (37): AppCache, cacheBox, cacheBoxName, _cacheLog, clearAll, clearItemSync, clearSession, clearSync (+29 more)

### Community 39 - "Mobile QR Label PDF"
Cohesion: 0.06
Nodes (31): _buildPrintAllPage, buildQrLabelsPdf, _buildSinglePage, byteData, canvas, caption, category, displayOrder (+23 more)

### Community 40 - "Mobile Profile & Archives"
Cohesion: 0.03
Nodes (54): routeObserver, build, _classify, createState, dispose, _email, _emailError, _errorSub (+46 more)

### Community 41 - "Ledger"
Cohesion: 0.05
Nodes (44): Ledger, Address, Alias, BankAccountHolder, BankAccountNumber, BankBranch, BankName, BillCreditPeriod (+36 more)

### Community 42 - "Web Build Config"
Cohesion: 0.05
Nodes (36): eslintConfig, engines, node, name, packageManager, private, version, config (+28 more)

### Community 43 - "package:flutter/services.dart"
Cohesion: 0.29
Nodes (4): _beepPlayer, _playBeep, playConfirmBeep, playScanBeep

### Community 44 - "get_auth_header"
Cohesion: 0.09
Nodes (5): AdminPerformCreateTests, get_auth_header(), OrderEditFlowTests, PatchGuardTests, UnpackedOrderItemsSuccessTests

### Community 45 - "Django App Registry"
Cohesion: 0.06
Nodes (38): AccountsConfig, AdminsConfig, AgentsConfig, BusinessConfig, CustomersConfig, DashboardConfig, ItemsConfig, NotificationConfig (+30 more)

### Community 46 - "Task"
Cohesion: 0.08
Nodes (8): CompanyMismatchException, ActualName, ExpectedName, BackendErrorReader, BackendErrorReaderTests, PeekStream, PositionAtDispose, XmlTallyDataSourceHttpTests

### Community 48 - "QR Label Fit Test"
Cohesion: 0.11
Nodes (16): a, concat, _contentStreams, _draw, _Drawn, kinds, _longName, main (+8 more)

### Community 49 - "IFileLogger"
Cohesion: 0.08
Nodes (18): ApiException, IFileLogger, LogFilePath, ISettingsRepository, CompanyNotFoundException, SyncLogEntry, Action, Id (+10 more)

### Community 50 - "syncClient"
Cohesion: 0.09
Nodes (10): ChangesResponse, EventListener, ResyncListener, syncClient, SyncEvent, TicketResponse, websocketUrl(), FakeSocket (+2 more)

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
Nodes (4): AdminAbandonedDraftListTests, AdminDraftVisibilityTests, DraftOwnershipTests, DraftSweepTests

### Community 55 - "Mobile Item Sync Service"
Cohesion: 0.06
Nodes (25): attach, _attached, _bootstrap, _delta, detach, didChangeAppLifecycleState, _handleFailure, _inFlight (+17 more)

### Community 56 - "data/repositories.dart"
Cohesion: 0.03
Nodes (63): kGentsSizes, kKidsSizes, kSizeRangePieceCount, kSizeRangeToSizes, null, pieceCountFor, singleSizeRangeFor, _autoMatch (+55 more)

### Community 57 - "Mobile Ordered Items"
Cohesion: 0.07
Nodes (30): createState, customer, customerCount, customerName, _CustomerRow, _customers, _error, _ErrorState (+22 more)

### Community 58 - "Web Dependencies Manifest"
Cohesion: 0.07
Nodes (30): dependencies, axios, class-variance-authority, clsx, date-fns, heic2any, js-cookie, lucide-react (+22 more)

### Community 59 - "_outbound_invoice_snapshot"
Cohesion: 0.07
Nodes (17): CustomerSerializer, Meta, classify_supply(), gst_state_code(), gst_state_name(), normalize_gst_registration_type(), tally_gst_registration_type(), validate_customer_gst() (+9 more)

### Community 60 - "users_screen.dart"
Cohesion: 0.04
Nodes (61): AgentAnalyticsScreen, _AgentAnalyticsScreenState, _agentList, _agentRow, _applyRange, _body, build, createState (+53 more)

### Community 61 - "Mobile Push Notifications"
Cohesion: 0.07
Nodes (20): _available, init, _initialized, instance, itemId, _local, message, notification (+12 more)

### Community 62 - "accounts/views.py"
Cohesion: 0.14
Nodes (14): POST /auth/login/ (Login), PasswordResetToken, Meta, LoginRequestSerializer, LoginResponseSerializer, UserSerializer, Meta, VerifyPinRequestSerializer (+6 more)

### Community 64 - "MainWindow"
Cohesion: 0.06
Nodes (13): Application, App, MainWindow, NavigationService, UserControl, AboutView, DashboardView, LogsGrid (+5 more)

### Community 65 - "Mobile Dio API Client"
Cohesion: 0.08
Nodes (19): ApiClient, data, dio, _extractMessage, hasToken, init, isNetwork, kPerfStartKey (+11 more)

### Community 67 - "Mobile Theme"
Cohesion: 0.08
Nodes (23): AppColors, AppTheme, border, cardBorder, dispatched, dispatchedBg, dispatchedFg, grayBg (+15 more)

### Community 69 - "Agent"
Cohesion: 0.02
Nodes (75): Command, check_admin_pin(), IsAdminOrSelfAgent, IsSuperuser, AdminViewSet, Agent, AgentItem, Meta (+67 more)

### Community 70 - "events.py"
Cohesion: 0.08
Nodes (17): _cursor(), _origin_allowed(), SyncConsumer, agent_group_name(), audience_groups(), company_key(), event_payload(), group_name() (+9 more)

### Community 71 - ".admin_credentials"
Cohesion: 0.06
Nodes (7): AdminOverviewTests, AdminProvisioningTests, AdminViewerTests, auth_header(), GroupAssignmentTests, StockMasterConfigurationTests, TallyManagementStage2Tests

### Community 72 - "tally/serializers.py"
Cohesion: 0.04
Nodes (54): TallyConnectorApiKey, Meta, TallyRegistrationKey, Meta, TallyStockGroup, Meta, TallySyncBatch, Meta (+46 more)

### Community 74 - "ItemEditMatrixAPITests"
Cohesion: 0.06
Nodes (9): AdminDraftItemLookupTests, CustomerRequirementsIsolationTests, CustomerRequirementsSuccessTests, get_auth_header(), _image_bytes(), ItemCreateMultipartAPITests, ItemEditMatrixAPITests, ItemSyncAPITests (+1 more)

### Community 75 - "ItemAssignment.tsx"
Cohesion: 0.21
Nodes (12): AssignedItemsPDF(), AssignedItemsPDFProps, PDFVariant, styles, totalStock(), variantPieces(), ItemAssignmentProps, ScanMode (+4 more)

### Community 76 - "dispatch_invoice_review_screen.dart"
Cohesion: 0.08
Nodes (22): _approve, build, _busy, createState, DispatchInvoiceReviewScreen, _DispatchInvoiceReviewScreenState, dispose, _error (+14 more)

### Community 77 - "devDependencies"
Cohesion: 0.11
Nodes (19): devDependencies, eslint, eslint-config-next, jsdom, openapi-typescript, tailwindcss, @tailwindcss/postcss, @testing-library/dom (+11 more)

### Community 78 - "helpers.dart"
Cohesion: 0.05
Nodes (32): customerName, draftOrderJson, draftsBody, expiresIn, main, includeAllTab, kDispatchedInList, _listBody (+24 more)

### Community 80 - "tally_settings_screen.dart"
Cohesion: 0.04
Nodes (43): build, build, _busy, _confirmDelete, _connections, _copyRow, createState, _error (+35 more)

### Community 81 - "Web Image Utilities"
Cohesion: 0.19
Nodes (15): getCroppedFile(), getFitFile(), hasTransparency(), loadImage(), shrinkCanvas(), toFile(), computeShrinkSize(), JPEG_QUALITY (+7 more)

### Community 82 - "int?"
Cohesion: 0.02
Nodes (146): action, entity, entityId, eventId, isRemoval, scope, sequence, SyncEvent (+138 more)

### Community 83 - "react"
Cohesion: 0.07
Nodes (94): Step2AddColor(), Step1CommonDetails(), ASPECTS, CropModal(), Props, ItemCategoriesPage(), BrandDetailPage(), NewBrandPage() (+86 more)

### Community 84 - "Web Bulk Import"
Cohesion: 0.15
Nodes (17): BackendError, BulkImportPage(), ColumnDef, COLUMNS, CustomerRow, EditableCell(), emptyRow(), ErrorMap (+9 more)

### Community 85 - "Web Component Config"
Cohesion: 0.11
Nodes (18): aliases, components, hooks, lib, ui, utils, iconLibrary, registries (+10 more)

### Community 86 - "next"
Cohesion: 0.10
Nodes (29): AdminNewOrderLayout(), NoLayout(), MainLayout(), OrderLayout(), AgentProfileButton(), NavBar(), NavButton(), NavItem (+21 more)

### Community 87 - "Web TypeScript Config"
Cohesion: 0.11
Nodes (18): compilerOptions, allowJs, esModuleInterop, incremental, isolatedModules, jsx, lib, module (+10 more)

### Community 88 - "order_flow_utils.dart"
Cohesion: 0.09
Nodes (19): availableSizeRanges, availableStockForSizeGroup, clear, computeDuplicateGroups, customerId, groups, itemName, map (+11 more)

### Community 89 - "summary_row_navigation_test.dart"
Cohesion: 0.08
Nodes (19): _allRenderedTexts, _expectNoMojibake, main, markers, out, container, lastEditLocation, main (+11 more)

### Community 90 - "Notification Resilience Tests"
Cohesion: 0.14
Nodes (6): AnalyticsDraftTests, DraftTestBase, NotifyFailureResilienceTests, OrderIdsCountTests, PartialDispatchNotificationTests, StockDepletionNotifyTests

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

### Community 97 - "qr_label_screen.dart"
Cohesion: 0.11
Nodes (16): QrLabel, _buildPdf, _category, createState, _error, _fabric, initState, _itemName (+8 more)

### Community 98 - "summary/page.tsx"
Cohesion: 0.19
Nodes (15): ComputedSummary, computeSummary(), formatCurrency(), getPieceCount(), getSortName(), ItemSummary, normalizeAdminItem(), SINGLE_SIZE_PIECE_COUNT (+7 more)

### Community 100 - "agent_detail_lazy_items_test.dart"
Cohesion: 0.14
Nodes (11): agent, agentWithAssignedItems, allVariants, assignedCount, container, main, mockAgentDetail, _name (+3 more)

### Community 101 - "order_create_search_screen.dart"
Cohesion: 0.10
Nodes (21): _applyQuery, _backToOrder, _body, build, createState, customerId, _entries, _error (+13 more)

### Community 102 - "StockFlowTallyAgent.Infrastructure.csproj"
Cohesion: 0.07
Nodes (27): net8.0-windows, coverlet.collector (6.0.0), Microsoft.Data.Sqlite (10.0.13), Microsoft.Extensions.DependencyInjection (10.0.13), Microsoft.Extensions.Hosting (10.0.13), Microsoft.Extensions.Logging.Abstractions (10.0.13), Microsoft.Extensions.Logging.Console (10.0.13), Microsoft.NET.Test.Sdk (17.8.0) (+19 more)

### Community 103 - "Voucher"
Cohesion: 0.07
Nodes (26): BillAllocation, Amount, BillName, BillType, Voucher, AlterId, Date, ExternalId (+18 more)

### Community 104 - "widgets_smoke_test.dart"
Cohesion: 0.08
Nodes (10): StockFlowButton, container, main, pumpWizard, step1Field, typeInto, container, main (+2 more)

### Community 105 - "Mobile Perf Utils"
Cohesion: 0.10
Nodes (12): agents, customers, instance, orders, SyncSignals, enabled, end, log (+4 more)

### Community 106 - "Mobile Display Order Utils"
Cohesion: 0.17
Nodes (11): colorNumberLabel, compareItemNamesAsc, compareItemNamesDesc, n, _numRegex, parsed, ta, tb (+3 more)

### Community 107 - "StockFlowTallyAgent.Core.Models"
Cohesion: 0.07
Nodes (11): StockFlowTallyAgent.Tests, StockFlowTallyAgent.Core.Models, StockFlowTallyAgent.Infrastructure.Logging, StockFlowTallyAgent.Core.Interfaces, StockFlowTallyAgent.Infrastructure.Data, StockFlowTallyAgent.Infrastructure.Sync, StockFlowTallyAgent.Infrastructure.Odbc, StockFlowTallyAgent.Infrastructure.Http (+3 more)

### Community 108 - "react"
Cohesion: 0.05
Nodes (79): ForgotPassword(), Status, classifyError(), ERROR_MESSAGES, ErrorType, Login(), ResetPasswordForm(), ResetPasswordPage() (+71 more)

### Community 109 - "tally_data_viewer_screen.dart"
Cohesion: 0.05
Nodes (39): _agents, build, _buildConnectionSelector, _buildGroupsTab, _buildInvoiceSyncTab, _buildLedgersTab, _buildOutstandingTab, _buildOverview (+31 more)

### Community 110 - "Web NPM Scripts"
Cohesion: 0.20
Nodes (10): scripts, build, dev, lint, local, mobile, start, test (+2 more)

### Community 111 - "sync_client.dart"
Cohesion: 0.05
Nodes (31): _apply, _attempt, _catchUp, _catchUpFrom, _catchUpTimer, _connect, _connecting, enabled (+23 more)

### Community 112 - "BackendHttpError"
Cohesion: 0.25
Nodes (8): BackendHttpError, ContentType, Detail, IsHtml, Message, Operation, ReasonPhrase, StatusCode

### Community 113 - "Mobile Text Symbols"
Cohesion: 0.22
Nodes (8): kArrow, kBullet, kEllipsis, kEmDash, kEnDash, kMiddleDot, kMultiply, kRupee

### Community 114 - "dispatch_invoice_review_screen.dart"
Cohesion: 0.03
Nodes (53): build, StockFlowApp, routerProvider, TallyLedgerDetailScreen, _active, build, _check, connection (+45 more)

### Community 117 - "sync_device_test.dart"
Cohesion: 0.07
Nodes (17): _busyCount, deadline, main, navLabel, pump, _pumpUntil, sw, _tabTtc (+9 more)

### Community 120 - "3. Summary of Delivered Changes"
Cohesion: 0.15
Nodes (9): _normalized_balance(), AuthorizationTests, BalanceNormalizationTests, Test Coverage (`backend/apps/tally/tests.py`), 1. Ledger → Customer Mapping, 3. Summary of Delivered Changes, Naming conventions to support, Suggested approach (+1 more)

### Community 122 - "Mobile App Config"
Cohesion: 0.33
Nodes (4): AppConfig, baseUrl, mediaDomain, resolveImageUrl

### Community 123 - "variant_image_source_test.dart"
Cohesion: 0.09
Nodes (13): main, container, main, pumpEditScreen, container, _imagePickerChannel, main, _mockImagePicker (+5 more)

### Community 124 - "Key Features"
Cohesion: 0.18
Nodes (10): Access Control, Admin Dashboard, Inventory Management, Key Features, Order Management, Sales Agent Tools, Stock Flow, Tech Stack (+2 more)

### Community 125 - "tally/services.py"
Cohesion: 0.03
Nodes (98): Migration, DispatchInvoice, Meta, _agent_company_ids(), ancestry(), assigned_agents(), assignment_conflicts(), authorized_customers() (+90 more)

### Community 127 - "Stock Flow Mobile (Android Admin App)"
Cohesion: 0.25
Nodes (7): 1. Scaffold the Android platform, 2. Android manifest tweaks, 3. Dependencies, 4. Run / build, 5. Verify, Notes / known parity gaps, Stock Flow Mobile (Android Admin App)

### Community 128 - "Item"
Cohesion: 0.07
Nodes (25): PUT /items/2/ (Update 1 order), GET /items/size-ranges/ (Size Range), DELETE /items/1/ (Delete Item), POST /items/ (Register Items), PATCH /items/2/ (Partial Update), PUT /items/2/ (Update 1 item), GET /items/by-qr/ (Fetch With QR), GET /items/ (Show All Items) (+17 more)

### Community 130 - "Web Auth Middleware"
Cohesion: 0.67
Nodes (3): config, isTokenExpired(), proxy()

### Community 131 - "accounts/migrations/0001_initial.py"
Cohesion: 0.18
Nodes (4): Migration, Migration, Migration, Migration

### Community 133 - "DispatchInvoiceSerializer"
Cohesion: 0.10
Nodes (8): DispatchInvoiceSerializer, Meta, DispatchInvoiceGroupingTests, DispatchInvoiceView, applicable_tax_ledgers(), group_invoice_items(), money(), invoice_readiness()

### Community 135 - "IReadOnlyList"
Cohesion: 0.07
Nodes (20): ITallyDataSource, CompanyInfo, Address, Email, Gstin, Guid, Name, Phone (+12 more)

### Community 136 - "frontend/AGENTS.md"
Cohesion: 0.40
Nodes (3): Architecture, Commands, Conventions

### Community 137 - "UserControl"
Cohesion: 0.24
Nodes (12): ActivityText, CompanyText, DsnText, LastSyncText, LastTestedText, RegistrationText, StateText, StatusText (+4 more)

### Community 141 - "Tally Fixes + Ledger-to-Customer Mapping - Progress Report"
Cohesion: 0.18
Nodes (10): Auto-Link Service (`backend/apps/tally/services.py`), Files Modified, Model Changes (`backend/apps/tally/models.py`), Part 2: Ledger-to-Customer Mapping Design, Part 3: Mobile Admin (Not Implemented Per Rules), Tally Agent (`tally-agent/.../Odbc/OdbcTallyDataSource.cs`), Tally Fixes + Ledger-to-Customer Mapping - Progress Report, Unit Tests (`tally-agent/tests/StockFlowTallyAgent.Tests/OdbcTallyDataSourceTests.cs`) (+2 more)

### Community 143 - "FakeHandler"
Cohesion: 0.29
Nodes (5): FakeHandler, Calls, LastRequestBody, LastRequestUri, TallyBackendClientTests

### Community 144 - "StockFlow / XL Apparals: Tally-managed customer workflow"
Cohesion: 0.20
Nodes (9): Agent selection and orders, APIs and Admin UI, Classification, import and synchronization, Implementation and modified files, Known limitations and manual verification, Migration safety and rollback, Skills, StockFlow / XL Apparals: Tally-managed customer workflow (+1 more)

### Community 145 - "app/layout.tsx"
Cohesion: 0.24
Nodes (8): jakartha, metadata, RootLayout(), viewport, ServiceWorkerRegister(), AuthProvider(), initializeAuth(), sonner

### Community 182 - "notify_user_safely"
Cohesion: 0.12
Nodes (7): _get_fcm_app(), send_fcm_to_user(), send_push_to_user(), NotifyDispatchTests, admin_user_ids(), notify_user_safely(), queue_safely()

### Community 183 - "sync_store.dart"
Cohesion: 0.09
Nodes (15): _box, clearBusinessData, cursor, hasSeen, instance, markSeen, _metaKey, page (+7 more)

### Community 185 - "OutboundInvoice"
Cohesion: 0.04
Nodes (55): 13-Item Validation Checklist, Artifacts, Exact Blockers to First Test Invoice, Phase 4: StockFlow–TallyPrime Integration Validation Report, Test-Company Invoice Authorization Recommendation, InvoiceSyncJobResult, Found, Invoice (+47 more)

### Community 186 - "vitest"
Cohesion: 0.13
Nodes (8): clearFormDataContentType(), itemToFormData(), objectToFormData(), appendFormData(), qrcode, @testing-library/react, @vitejs/plugin-react, vitest

### Community 187 - "App.xaml.cs"
Cohesion: 0.22
Nodes (3): StockFlowTallyAgent.Infrastructure, StockFlowTallyAgent.Desktop.Services, Class1

### Community 188 - "Window"
Cohesion: 0.31
Nodes (8): BtnAbout, BtnDashboard, BtnHistory, BtnSettings, MainContent, Window, Button, ContentControl

### Community 190 - "order_status_packing_test.dart"
Cohesion: 0.07
Nodes (20): container, editCartMarker, main, pendingOrder, pumpStatus, router, container, _dy (+12 more)

### Community 192 - "notification/tasks.py"
Cohesion: 0.19
Nodes (5): DeviceToken, PushSubscription, RegisterDeviceTokenView, SaveSubscriptionView, UnregisterDeviceTokenView

### Community 193 - "TallyAgent"
Cohesion: 0.08
Nodes (15): TallyAgentAdmin, TallyAgentGroupAssignmentAdmin, TallyBillOutstandingAdmin, TallyCompanyConnectionAdmin, TallyConnectorApiKeyAdmin, TallyCustomerOutstandingAdmin, TallyLedgerAdmin, TallyLedgerGroupAdmin (+7 more)

### Community 196 - "VerifyPinTests"
Cohesion: 0.24
Nodes (4): AdminBusinessTests, get_auth_header(), make_admin(), VerifyPinTests

### Community 203 - "tally_customer_administration.dart"
Cohesion: 0.09
Nodes (23): _assign, build, _confirm, _connection, connections, createState, _error, _generation (+15 more)

### Community 205 - "widgets_smoke_test.dart"
Cohesion: 0.11
Nodes (11): _analyticsPayload, container, _kpiTiles, main, _analyticsPayload, container, main, trendPaintFinder (+3 more)

### Community 206 - "tally_sync_control_test.dart"
Cohesion: 0.14
Nodes (12): advance, completions, connection, container, getCalls, main, mockStatus, mockSubmit (+4 more)

### Community 212 - "TallyPrime Controlled Test-Company Validation Procedure"
Cohesion: 0.20
Nodes (9): 0. Prerequisites, 1. Configure the test connection (backend), 2. Gate checks (must fail before the gate is opened), 3. Ledger masters — XML contract validation (TEST_IMPORT), 4. Sales voucher — XML contract validation (TEST_IMPORT), 5. Lease & unknown-outcome drills, 6. Statutory XML audit — known gaps and live-verification list, 7. Sign-off (+1 more)

### Community 213 - "LedgerSyncJobResult"
Cohesion: 0.09
Nodes (25): LedgerSyncJobResult, CustomerName, Found, JobId, JobType, Ledger, Message, Operation (+17 more)

### Community 215 - "XmlTallyDataSource"
Cohesion: 0.06
Nodes (29): StockGroup, Depth, ExternalId, Guid, Name, Parent, ParentExternalId, Path (+21 more)

### Community 217 - "package:flutter_test/flutter_test.dart"
Cohesion: 0.05
Nodes (20): _item, main, name, price, type, _wrap, main, item (+12 more)

### Community 220 - "TallyManagementStage2Tests"
Cohesion: 0.10
Nodes (5): CategoryStockMappingTests, AgentRegistrationTests, BrandlessAgentVisibilityTests, TallyTestBase, VoucherSyncTests

### Community 222 - "tally_invoice_status.dart"
Cohesion: 0.40
Nodes (4): gstRegistrationLabel, number, tallyInvoiceNumberLabel, tallyInvoiceStatus

### Community 224 - "tally_accounting_screen.dart"
Cohesion: 0.06
Nodes (34): _apply, _autoConfigure, _autoConfiguring, _connectionId, _connections, createState, dispose, _error (+26 more)

### Community 228 - "admin/order/status/[id]/page.tsx"
Cohesion: 0.07
Nodes (30): Page(), Page(), OrderDetailHeader(), OrderDetailHeaderProps, OrderDetailHeader(), OrderDetailHeaderProps, OrderDetailItems(), OrderFooter() (+22 more)

### Community 229 - "record_change"
Cohesion: 0.09
Nodes (13): record_change(), SyncChange, Meta, SyncSequence, Meta, prune_sync_changes_task(), ChangeLogTests, SyncApiTests (+5 more)

### Community 230 - "LedgerHierarchyClassificationTests"
Cohesion: 0.11
Nodes (5): assert_no_nullable_side_lock(), PostgresLockingRegressionTests, CustomerProvisioningTests, LedgerHierarchyClassificationTests, UploadLedgersTests

### Community 233 - "ConcurrentFinalizePostgresTests"
Cohesion: 0.19
Nodes (5): ConcurrentFinalizePostgresTests, do_fail(), do_finalize(), make_finalize(), call()

### Community 234 - "ConnectorMapResult"
Cohesion: 0.18
Nodes (10): ConnectorContextResult, BusinessName, Message, Success, ConnectorMapResult, BusinessName, CompanyName, Identifier (+2 more)

### Community 238 - "Realtime sync deployment"
Cohesion: 0.25
Nodes (7): Backend, Mobile, Next.js, Nginx, Operations, Realtime sync deployment, Scaling

## Knowledge Gaps
- **2674 isolated node(s):** `stock_flow_backend`, `date-fns`, `react-dom`, `sharp`, `web-push` (+2669 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 3928 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **93 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Order` connect `orderList/OrderList.tsx` to `accounts/views.py`, `Mobile Domain Models`, `agent/order/new/[id]/[qr]/page.tsx`, `PageLoading`?**
  _High betweenness centrality (0.245) - this node is a cross-community bridge._
- **What connects `stock_flow_backend`, `date-fns`, `react-dom` to the rest of the system?**
  _2674 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `orders/views.py` be split into smaller, more focused modules?**
  _Cohesion score 0.02735587130491589 - nodes in this community are weakly interconnected._
- **Why does `Stock Flow Three-Tier Architecture` connect `Mobile Domain Models` to `orders/views.py`, `orderList/OrderList.tsx`?**
  _High betweenness centrality (0.189) - this node is a cross-community bridge._
- **Should `django_db` be split into smaller, more focused modules?**
  _Cohesion score 0.02197802197802198 - nodes in this community are weakly interconnected._
- **Why does `Order` connect `orders/views.py` to `Item`, `DispatchInvoiceSerializer`, `tally/views.py`, `ArchivedItemPurgeTests`, `User`, `get_auth_header`, `Mobile Domain Models`, `Draft Order Tests`, `_outbound_invoice_snapshot`, `AdminDraftEndToEndTests`, `TallyCustomerWorkflowTests`, `Agent`, `events.py`, `ItemEditMatrixAPITests`, `SyncAuditTests`, `Notification Resilience Tests`, `Analytics Tests`, `Customer Tests`, `Postgres Row Lock Tests`, `AdminDraftAcceptTests`, `LedgerHierarchyClassificationTests`, `AnalyticsAgentBreakdownTests`, `OrderEditBusinessScopeTests`, `OrderSnapshotAfterPurgeAPITests`, `AdminDraftAcceptTests`, `tally/services.py`, `AdminDraftRetrieveTests`?**
  _High betweenness centrality (0.154) - this node is a cross-community bridge._
- **Should `Mobile Models & Domain Helpers` be split into smaller, more focused modules?**
  _Cohesion score 0.013888888888888888 - nodes in this community are weakly interconnected._