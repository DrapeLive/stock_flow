# Graph Report - stock_flow  (2026-11-08)

## Corpus Check
- 829 files · ~510,368 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 945 file(s) not represented in the graph (top: .dll 511, .gz 112, .so 98)

## Summary
- 8049 nodes · 18717 edges · 253 communities (169 shown, 84 thin omitted)
- Extraction: 91% EXTRACTED · 9% INFERRED · 0% AMBIGUOUS · INFERRED: 1740 edges (avg confidence: 0.92)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `363d75c8`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- orders/views.py
- django_db
- Mobile Models & Domain Helpers
- types/order.ts
- Mobile Shared Widgets
- Mobile Dashboard Screens
- StatelessWidget
- lucide-react
- .agent_credentials
- Mobile Repository Layer
- tally_accounting_screen.dart
- UserControl
- admin_company
- tally/views.py
- ArchivedItemPurgeTests
- Mobile Order Creation
- Mobile Agent Management
- Mobile Inventory & Sync
- TallyConnectorApiKey
- Mobile Analytics Screen
- ImagePreview
- Mobile Stock Summary
- useBackButton
- item_edit_screen.dart
- Mobile Bulk Import
- AuthContext.tsx
- e2e_sync_check.py
- SizeRangeContext.tsx
- Mobile Test Fixtures
- ConnectionSettings
- Item
- Mobile Size & Piece Math
- tally/tests.py
- qr_print_select_screen.dart
- Mobile Order Item Selection
- Mobile Customer Detail
- Mobile Item Sync Store
- ImagePreview.tsx
- Mobile Hive Cache
- Mobile QR Label PDF
- profile_screen.dart
- Ledger
- Web Build Config
- 5. Exact test-deployment commands
- get_auth_header
- Django App Registry
- Task
- FakeHandler
- QR Label Fit Test
- IFileLogger
- syncClient
- item_analytics_screen.dart
- Mobile Domain Models
- State
- Draft Order Tests
- Mobile Item Sync Service
- dispatch_invoice_review_screen.dart
- Mobile Ordered Items
- Web Dependencies Manifest
- _outbound_invoice_snapshot
- item_categories_screen.dart
- Mobile Push Notifications
- User
- app_router.dart
- MainWindow
- Mobile Dio API Client
- App.g.cs
- Mobile Theme
- TallyCustomerWorkflowTests
- Brand
- LedgerSyncJobResult
- .admin_credentials
- Agent
- TallyConnectorKeyTests
- order_status_screen.dart
- tally/serializers.py
- events.py
- devDependencies
- tally_customer_mapping_screen.dart
- SyncAuditTests
- PageLoading
- Web Image Utilities
- int?
- StockFlowButton
- Web Bulk Import
- Web Component Config
- TallyLedgerSyncJobSerializer
- Web TypeScript Config
- types/item.ts
- summary_row_navigation_test.dart
- Notification Resilience Tests
- Analytics Tests
- Mobile Price Input
- Customer Tests
- formatters.dart
- IsAdmin
- Postgres Row Lock Tests
- ../../shared/widgets.dart
- ImporterAttributionTests
- tally/admin.py
- Phase 4B.5 Controlled Local Test Deployment Report
- order_create_search_screen.dart
- StockFlowTallyAgent.Infrastructure.csproj
- Voucher
- auth/widgets.dart
- Mobile Perf Utils
- Mobile Display Order Utils
- StockFlowTallyAgent.Core.Models
- react
- tally_data_viewer_screen.dart
- VoucherType
- sync_client.dart
- BackendHttpError
- Mobile Text Symbols
- users_screen.dart
- OrderEditBusinessScopeTests
- AdminDraftAcceptTests
- sync_device_test.dart
- Session
- Phase 4B.6 First Master Import Result
- ItemEditMatrixAPITests
- Mobile App Config
- ../models/models.dart
- Key Features
- tally/services.py
- StockMaster
- Stock Flow Mobile (Android Admin App)
- DeviceTokenEndpointTests
- Web Auth Middleware
- ApprovalReadinessTests
- Android MainActivity
- TallyCompanyConnection
- Web Size Constants
- IReadOnlyList
- frontend/AGENTS.md
- UserControl
- Web PostCSS Config
- Tally Fixes + Ledger-to-Customer Mapping - Progress Report
- PostgresLockingRegressionTests
- ../core/utils/text_symbols.dart
- StockFlow / XL Apparals: Tally-managed customer workflow
- item_wizard_screen.dart
- Yaak Password Request
- Django Project Package
- frontend/README.md
- stock_flow_admin
- AGENTS.md
- admin_shell.dart
- sync_store.dart
- opencode.json
- order_create_customer_screen.dart
- Phase 4B.8: Deployment and Stock Balance Backfill
- App.xaml.cs
- qr_label_screen.dart
- AgentItemAssignmentQRFlowTests
- customer_new_screen.dart
- tally_settings_screen.dart
- Phase 4B.8: Balance Backfill — Stage 4 Result
- .ledger
- Phase 4B.3 - Test Deployment Preflight
- VerifyPinTests
- StockFlowTallyAgent.Core/Class1.cs
- tally_stock_master_configuration_screen.dart
- tally_customer_administration.dart
- login_screen.dart
- OrderEditFlowTests
- package:flutter/services.dart
- gst.py
- TallyPrime Controlled Test-Company Validation Procedure
- InvoiceSyncJobResult
- notification/tasks.py
- XmlTallyDataSource
- tally-customer-migration.md
- package:flutter_test/flutter_test.dart
- summary/page.tsx
- Phase 4B.9: Accounting Configuration & Stock-Master Mapping Readiness
- tally_invoice_status.dart
- LedgerSyncJobTests
- Route /admin/items
- StockGroup
- AdminDraftRejectTests
- push_route_test.dart
- _SummaryScreenState
- SyncConsumerTests
- app/layout.tsx
- Dispatched orders to Tally invoices
- scripts
- StockMasterBalanceMappingTests
- ConnectorMapResult
- accounting_config_readiness
- tally_accounting_screen_test.dart
- Realtime sync deployment
- ConnectorContextResult
- qr-label-parity.test.ts
- AdminDraftRetrieveTests
- package:flutter/material.dart
- TallyAgent
- status_maps.dart
- TallyManagementStage2Tests
- TallyTestBase
- UserControl
- ItemVariant
- ImporterAttributionTests
- compareByVariantOrder

## God Nodes (most connected - your core abstractions)
1. `get_auth_header()` - 118 edges
2. `react` - 114 edges
3. `Order` - 100 edges
4. `lucide-react` - 98 edges
5. `ConnectionSettings` - 88 edges
6. `Agent` - 83 edges
7. `cn()` - 81 edges
8. `Customer` - 78 edges
9. `XmlTallyDataSource` - 76 edges
10. `next` - 73 edges

## Surprising Connections (you probably didn't know these)
- `7. Missing prerequisites (checklist)` --references--> `TallyCompanyConnection`  [INFERRED]
  docs/tally/PHASE3A_TEST_ENVIRONMENT.md → backend/apps/tally/models.py
- `2. Connection Inventory (`TallyCompanyConnection`)` --references--> `TallyCompanyConnection`  [INFERRED]
  docs/tally/PHASE4A_BACKEND_CONFIGURATION_AUDIT.md → backend/apps/tally/models.py
- `Problem addressed` --references--> `TallyCompanyConnection`  [INFERRED]
  docs/tally/PHASE4B4_REGISTRATION_DEPLOYMENT_READINESS.md → backend/apps/tally/models.py
- `1. Configure the test connection (backend)` --references--> `TallyCompanyConnection`  [INFERRED]
  docs/tally-test-company-validation.md → backend/apps/tally/models.py
- `Residual risks / not verified` --references--> `TallyAgent`  [INFERRED]
  docs/tally/PHASE4B2_IMPORTER_FIX_REPORT.md → backend/apps/tally/models.py

## Import Cycles
- None detected.

## Hyperedges (group relationships)
- **Incremental Stock Sync Pipeline** — mobile_lib_features_items_item_sync_service_itemsyncservice, mobile_lib_data_item_store_itemstore, backend_apps_items_views_itemviewset_items_sync, backend_apps_items_models_item, docs_incremental_stock_sync_report_catalog_updated_at_cursor [INFERRED 0.85]
- **Order Edit Reservation Cycle** — backend_apps_orders_views_starteditview, backend_apps_orders_views_saveeditview, backend_apps_orders_views_orderviewset_cancel_edit, backend_apps_orders_views_return_stock_for_item, backend_apps_orders_models_order [INFERRED 0.90]
- **Order Placement Stock Transaction** — backend_apps_orders_views_placeorderview, backend_apps_orders_views_stock_shortages, backend_apps_orders_views_deduct_stock_for_item, backend_apps_items_models_itemvariantsize, backend_apps_orders_models_orderitem, backend_apps_items_signals_update_item_stock_status [INFERRED 0.95]

## Communities (253 total, 84 thin omitted)

### Community 0 - "orders/views.py"
Cohesion: 0.03
Nodes (53): GET /orders/9/invoice (Invoive), POST /orders/1/add-item/ (Add Item), DELETE /orders/16/ (Delete order), POST /orders/ (Register orders), GET /orders/ (Show All orders), PATCH /orders/2/ (Partial Update), GET /orders/1 (Show 1 orders), admin_business() (+45 more)

### Community 1 - "django_db"
Cohesion: 0.01
Nodes (95): Migration, Migration, Migration, Migration, Migration, Migration, Migration, Migration (+87 more)

### Community 2 - "Mobile Models & Domain Helpers"
Cohesion: 0.01
Nodes (139): access, action, address, agentAnalytics, agentName, agents, asInt, assignedItems (+131 more)

### Community 3 - "types/order.ts"
Cohesion: 0.06
Nodes (57): EditOrderPage(), InvoicePage(), urlToDataUrl(), DeleteConfirmDialog(), DeleteConfirmDialogProps, OrderItemRow(), OrderItemRowProps, OrderItem() (+49 more)

### Community 4 - "Mobile Shared Widgets"
Cohesion: 0.02
Nodes (92): connectivityProvider, action, appImageDecodeSide, AppToast, _avatarPalette, borderColor, borderRadius, build (+84 more)

### Community 5 - "Mobile Dashboard Screens"
Cohesion: 0.02
Nodes (110): _acceptDraft, _actingDrafts, activeCount, AdminTab, _agentDropdown, _agentFilter, _agents, _applyFilters (+102 more)

### Community 6 - "StatelessWidget"
Cohesion: 0.03
Nodes (64): _FilterToggleChip, _OrderCardView, PageArrowButton, _PaginationBar, _UnreadFilterChip, CartListChildren, _ItemCardView, _ItemsSearchField (+56 more)

### Community 7 - "lucide-react"
Cohesion: 0.09
Nodes (18): Page(), OrderDetailHeader(), OrderDetailHeaderProps, OrderFooter(), OrderFooterProps, OrderItemsSection(), actionLabels, OrderLogs() (+10 more)

### Community 8 - ".agent_credentials"
Cohesion: 0.19
Nodes (4): FinalizeSyncTests, StaleRunSweepTests, StartSyncTests, SyncFlowTests

### Community 9 - "Mobile Repository Layer"
Cohesion: 0.01
Nodes (145): acceptDraft, accountingReadiness, active, addItem, agent, AgentRepo, agents, allVariants (+137 more)

### Community 10 - "tally_accounting_screen.dart"
Cohesion: 0.06
Nodes (33): _apply, _autoConfigure, _autoConfiguring, _connectionId, _connections, createState, dispose, _error (+25 more)

### Community 11 - "UserControl"
Cohesion: 0.21
Nodes (13): ApiKeyBox, BackendUrlBox, BusinessText, CompanyNameBox, ConnectionStringBox, DsnBox, KeyHintText, StatusText (+5 more)

### Community 12 - "admin_company"
Cohesion: 0.03
Nodes (30): admin_company(), IsTallyAgent, user_company_id(), TallyAgentOptionSerializer, Meta, TallyGroupAssignmentSerializer, Meta, TallyGroupSerializer (+22 more)

### Community 13 - "tally/views.py"
Cohesion: 0.05
Nodes (91): _bearer_token(), TallyAgentAuthentication, TallyApiKeyAuthentication, TallyInvoiceSyncAction, Meta, IsTallyAdmin, IsTallyConnector, SyncFailSerializer (+83 more)

### Community 14 - "ArchivedItemPurgeTests"
Cohesion: 0.06
Nodes (12): Command, ArchivedItemRecord, purge_archived_items(), _purge_eligibility(), purge_threshold(), PurgeResult, cleanup_orphaned_media_task(), purge_archived_items_task() (+4 more)

### Community 15 - "Mobile Order Creation"
Cohesion: 0.03
Nodes (66): _goBack, _messageScaffold, _addItem, build, _cardDecoration, _confirmMerge, createState, _customer (+58 more)

### Community 16 - "Mobile Agent Management"
Cohesion: 0.03
Nodes (64): _agent, agentId, agentName, _agents, _allVariants, _AssignScanSheet, _AssignScanSheetState, _AssignTab (+56 more)

### Community 17 - "Mobile Inventory & Sync"
Cohesion: 0.03
Nodes (69): active, _body, build, _categories, _category, _CategoryPickerSheet, _CategoryPickerSheetState, children (+61 more)

### Community 18 - "TallyConnectorApiKey"
Cohesion: 0.09
Nodes (25): TallyConnectorApiKey, Meta, TallyConnectorKeyCreateSerializer, TallyConnectorKeySerializer, Meta, RegistrationDeploymentFlowTests, _admin_connector_key(), AdminConnectorKeyRotateView (+17 more)

### Community 19 - "Mobile Analytics Screen"
Cohesion: 0.04
Nodes (54): _AnalyticsPreset, _applyCustom, _applyPreset, _body, build, _card, centered, createState (+46 more)

### Community 20 - "ImagePreview"
Cohesion: 0.06
Nodes (58): ItemsPage(), getItemImage(), hasOutOfStockVariants(), ItemCard(), ItemCardProps, filterItems(), ItemList(), ItemListProps (+50 more)

### Community 21 - "Mobile Stock Summary"
Cohesion: 0.03
Nodes (57): _breakdownRow, cmp, _compareNumeric, ComputedSummary, computeSummary, _content, createState, dispose (+49 more)

### Community 22 - "useBackButton"
Cohesion: 0.12
Nodes (23): History(), Home(), EditOrderScannerPage(), OrderDetailsPage(), OrderScannerPage(), NewOrder(), ScannerPage(), ScannerPageProps (+15 more)

### Community 23 - "item_edit_screen.dart"
Cohesion: 0.04
Nodes (47): _avatarBlock, backendId, build, _buildGroups, capitalized, _categories, _category, createState (+39 more)

### Community 24 - "Mobile Bulk Import"
Cohesion: 0.04
Nodes (46): _addRow, _BackendError, _backendErrors, _badge, BulkImportScreen, _BulkImportScreenState, _cellText, _clearAll (+38 more)

### Community 25 - "AuthContext.tsx"
Cohesion: 0.07
Nodes (42): Profile(), MyItemsPage(), normalizeAgentItem(), Profile(), OrderCard(), OrderCardProps, statusConfig, ActionRow() (+34 more)

### Community 26 - "e2e_sync_check.py"
Cohesion: 0.10
Nodes (31): main(), auth(), check(), connect_ws(), create_item(), drain(), _durable_rows(), get_ticket() (+23 more)

### Community 27 - "SizeRangeContext.tsx"
Cohesion: 0.14
Nodes (19): AdminNewOrderLayout(), NoLayout(), MainLayout(), OrderLayout(), AgentProfileButton(), NavBar(), NavButton(), NavItem (+11 more)

### Community 28 - "Mobile Test Fixtures"
Cohesion: 0.04
Nodes (44): agentDetailJson, agentJson, analyticsJson, asSyncItem, binding, clearSync, customerJson, customerRequirementsJson (+36 more)

### Community 29 - "ConnectionSettings"
Cohesion: 0.07
Nodes (33): SyncRegistrationResult, AgentIdentifier, Message, Success, Token, SyncRequestResult, Found, Message (+25 more)

### Community 30 - "Item"
Cohesion: 0.08
Nodes (25): PUT /items/2/ (Update 1 order), GET /items/size-ranges/ (Size Range), DELETE /items/1/ (Delete Item), POST /items/ (Register Items), PATCH /items/2/ (Partial Update), PUT /items/2/ (Update 1 item), GET /items/by-qr/ (Fetch With QR), GET /items/ (Show All Items) (+17 more)

### Community 31 - "Mobile Size & Piece Math"
Cohesion: 0.05
Nodes (38): build, ColorVariantDraft, _CommonBadge, commonName, commonPrice, commonType, copyWith, createState (+30 more)

### Community 32 - "tally/tests.py"
Cohesion: 0.07
Nodes (42): _agent_company_ids(), ancestry(), assigned_agents(), assignment_conflicts(), company_customers(), execute_migration(), preview_migration(), publish_customers() (+34 more)

### Community 33 - "qr_print_select_screen.dart"
Cohesion: 0.10
Nodes (20): _buildPdf, bytes, _category, createState, _error, _fabric, hasItem, initState (+12 more)

### Community 34 - "Mobile Order Item Selection"
Cohesion: 0.05
Nodes (42): _autoSelectSizeGroup, _availableStock, _back, build, byType, _content, createState, customerId (+34 more)

### Community 35 - "Mobile Customer Detail"
Cohesion: 0.04
Nodes (45): _body, _deleteAgent, _saveDetails, build, _addressCtrl, _agent, _agents, _avatar (+37 more)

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

### Community 40 - "profile_screen.dart"
Cohesion: 0.05
Nodes (37): routeObserver, _login, _handleDelete, initState, _Action, _actionCard, _actionRow, _archivedItems (+29 more)

### Community 41 - "Ledger"
Cohesion: 0.04
Nodes (54): ITallySyncClient, SyncRunResult, Message, Status, Success, UploadBatchResult, Duplicate, Message (+46 more)

### Community 42 - "Web Build Config"
Cohesion: 0.05
Nodes (37): eslintConfig, engines, node, name, packageManager, private, version, config (+29 more)

### Community 43 - "5. Exact test-deployment commands"
Cohesion: 0.06
Nodes (30): 1. Files changed, 2. Registration bug fix, 3. Company identity verification design, 4. Test results, 5.10 Verify the connector artifact contains the 4B.2 importer fix, 5.1 Re-run the current verification suite, 5.2 Back up the local PostgreSQL volume, 5.3 Preserve a rollback image tag (+22 more)

### Community 44 - "get_auth_header"
Cohesion: 0.09
Nodes (6): AdminNonDraftActionTests, AdminPerformCreateTests, AnalyticsDraftTests, get_auth_header(), PatchGuardTests, UnpackedOrderItemsSuccessTests

### Community 45 - "Django App Registry"
Cohesion: 0.06
Nodes (38): AccountsConfig, AdminsConfig, AgentsConfig, BusinessConfig, CustomersConfig, DashboardConfig, ItemsConfig, NotificationConfig (+30 more)

### Community 46 - "Task"
Cohesion: 0.08
Nodes (8): CompanyMismatchException, ActualName, ExpectedName, BackendErrorReader, BackendErrorReaderTests, PeekStream, PositionAtDispose, XmlTallyDataSourceHttpTests

### Community 47 - "FakeHandler"
Cohesion: 0.29
Nodes (5): FakeHandler, Calls, LastRequestBody, LastRequestUri, TallyBackendClientTests

### Community 48 - "QR Label Fit Test"
Cohesion: 0.09
Nodes (18): a, concat, _contentStreams, _draw, _Drawn, kinds, _longName, main (+10 more)

### Community 49 - "IFileLogger"
Cohesion: 0.07
Nodes (18): .NET 8 Agent Connector (`tally-agent/`), 1. Connector connectivity status, IFileLogger, LogFilePath, ISettingsRepository, CompanyNotFoundException, SyncLogEntry, Action (+10 more)

### Community 50 - "syncClient"
Cohesion: 0.09
Nodes (10): ChangesResponse, EventListener, ResyncListener, syncClient, SyncEvent, TicketResponse, websocketUrl(), FakeSocket (+2 more)

### Community 51 - "item_analytics_screen.dart"
Cohesion: 0.04
Nodes (46): AgentAnalyticsScreen, _AgentAnalyticsScreenState, _agentList, _agentRow, _applyRange, _body, build, createState (+38 more)

### Community 52 - "Mobile Domain Models"
Cohesion: 0.06
Nodes (35): Agent, AgentAnalyticsRow, AgentAnalyticsSummary, AgentItemVariant, AgentUser, AnalyticsData, AnalyticsKpis, AssignedItem (+27 more)

### Community 53 - "State"
Cohesion: 0.06
Nodes (46): AnalyticsDateRangeBar, _AnalyticsDateRangeBarState, _CustomerPickerSheet, _CustomerPickerSheetState, DashboardScreen, _DashboardScreenState, _DraftCardView, _DraftCardViewState (+38 more)

### Community 54 - "Draft Order Tests"
Cohesion: 0.10
Nodes (5): AdminAbandonedDraftListTests, AdminDraftVisibilityTests, DraftOwnershipTests, DraftSweepTests, OrderIdsCountTests

### Community 55 - "Mobile Item Sync Service"
Cohesion: 0.06
Nodes (25): attach, _attached, _bootstrap, _delta, detach, didChangeAppLifecycleState, _handleFailure, _inFlight (+17 more)

### Community 56 - "dispatch_invoice_review_screen.dart"
Cohesion: 0.03
Nodes (55): _approve, build, _busy, createState, DispatchInvoiceReviewScreen, _DispatchInvoiceReviewScreenState, dispose, _error (+47 more)

### Community 57 - "Mobile Ordered Items"
Cohesion: 0.07
Nodes (28): createState, customer, customerCount, customerName, _CustomerRow, _customers, _error, _ErrorState (+20 more)

### Community 58 - "Web Dependencies Manifest"
Cohesion: 0.07
Nodes (30): dependencies, axios, class-variance-authority, clsx, date-fns, heic2any, js-cookie, lucide-react (+22 more)

### Community 59 - "_outbound_invoice_snapshot"
Cohesion: 0.07
Nodes (17): DispatchInvoice, Meta, DispatchInvoiceSerializer, Meta, DispatchInvoiceView, classify_invoice_gst(), enqueue_dispatch_invoice(), freeze_invoice_gst() (+9 more)

### Community 60 - "item_categories_screen.dart"
Cohesion: 0.07
Nodes (28): _categoryField, _addCard, _addCategory, _body, build, _busyId, _cancelEdit, _categories (+20 more)

### Community 61 - "Mobile Push Notifications"
Cohesion: 0.07
Nodes (20): _available, init, _initialized, instance, itemId, _local, message, notification (+12 more)

### Community 62 - "User"
Cohesion: 0.11
Nodes (16): POST /auth/login/ (Login), PasswordResetToken, Meta, LoginRequestSerializer, LoginResponseSerializer, UserCreateSerializer, Meta, UserSerializer (+8 more)

### Community 64 - "MainWindow"
Cohesion: 0.06
Nodes (16): Application, App, BtnAbout, BtnDashboard, BtnHistory, BtnSettings, MainContent, Window (+8 more)

### Community 65 - "Mobile Dio API Client"
Cohesion: 0.08
Nodes (20): ApiClient, ApiException, data, dio, _extractMessage, hasToken, init, isNetwork (+12 more)

### Community 67 - "Mobile Theme"
Cohesion: 0.08
Nodes (23): AppColors, AppTheme, border, cardBorder, dispatched, dispatchedBg, dispatchedFg, grayBg (+15 more)

### Community 69 - "Brand"
Cohesion: 0.03
Nodes (45): check_admin_pin(), BrandAdmin, Command, Brand, BrandSerializer, Meta, CustomerPagination, ItemCategory (+37 more)

### Community 70 - "LedgerSyncJobResult"
Cohesion: 0.09
Nodes (27): ITallyLedgerSyncClient, LedgerSyncJobResult, CustomerName, Found, JobId, JobType, Ledger, Message (+19 more)

### Community 71 - ".admin_credentials"
Cohesion: 0.06
Nodes (7): AdminProvisioningTests, AdminViewerTests, auth_header(), CustomerProvisioningTests, GroupAssignmentTests, StockMasterConfigurationTests, TallyManagementStage2Tests

### Community 72 - "Agent"
Cohesion: 0.04
Nodes (37): GET /admins/ (Show All Admins), PUT /agents/1/ (Update 1 Agent), POST /admins/ (Register Admin), GET /customers/ (Show All Customers), GET /agents/profile/2, GET /admins/1 (Show 1 Admin), GET /agents/ (Get All Agents), PATCH /customers/2/ (Partial Update) (+29 more)

### Community 74 - "order_status_screen.dart"
Cohesion: 0.03
Nodes (63): active, activeTab, _anyItemPacked, bg, border, busy, color, _completePacking (+55 more)

### Community 75 - "tally/serializers.py"
Cohesion: 0.04
Nodes (47): TallyRegistrationKey, Meta, TallySyncBatch, Meta, TallyVoucherBatch, Meta, SyncStartSerializer, TallyAgentSummarySerializer (+39 more)

### Community 76 - "events.py"
Cohesion: 0.05
Nodes (33): CustomerSerializer, Meta, _cursor(), _identity(), _origin_allowed(), SyncConsumer, agent_group_name(), audience_groups() (+25 more)

### Community 77 - "devDependencies"
Cohesion: 0.11
Nodes (19): devDependencies, eslint, eslint-config-next, jsdom, openapi-typescript, tailwindcss, @tailwindcss/postcss, @testing-library/dom (+11 more)

### Community 78 - "tally_customer_mapping_screen.dart"
Cohesion: 0.05
Nodes (33): _autoMatch, build, connectionId, createState, _customerSearch, _data, didUpdateWidget, dispose (+25 more)

### Community 80 - "PageLoading"
Cohesion: 0.04
Nodes (90): AdminNewOrderPage(), AdminHomePage(), AdminHomePageContent(), SimpleAgent, Tab, SettingsPage(), Tab, CustomersPage() (+82 more)

### Community 81 - "Web Image Utilities"
Cohesion: 0.19
Nodes (15): getCroppedFile(), getFitFile(), hasTransparency(), loadImage(), shrinkCanvas(), toFile(), computeShrinkSize(), JPEG_QUALITY (+7 more)

### Community 82 - "int?"
Cohesion: 0.02
Nodes (127): build, StockFlowApp, routerProvider, action, entity, entityId, eventId, isRemoval (+119 more)

### Community 83 - "StockFlowButton"
Cohesion: 0.07
Nodes (95): Step2AddColor(), Step1CommonDetails(), ASPECTS, CropModal(), Props, ItemCategoriesPage(), BrandDetailPage(), NewBrandPage() (+87 more)

### Community 84 - "Web Bulk Import"
Cohesion: 0.15
Nodes (17): BackendError, BulkImportPage(), ColumnDef, COLUMNS, CustomerRow, EditableCell(), emptyRow(), ErrorMap (+9 more)

### Community 85 - "Web Component Config"
Cohesion: 0.11
Nodes (18): aliases, components, hooks, lib, ui, utils, iconLibrary, registries (+10 more)

### Community 86 - "TallyLedgerSyncJobSerializer"
Cohesion: 0.08
Nodes (20): TallyLedgerSyncAction, Meta, TallyLedgerSyncJob, Meta, TallySyncRequest, Meta, TallyLedgerSyncJobSerializer, Meta (+12 more)

### Community 87 - "Web TypeScript Config"
Cohesion: 0.11
Nodes (18): compilerOptions, allowJs, esModuleInterop, incremental, isolatedModules, jsx, lib, module (+10 more)

### Community 88 - "types/item.ts"
Cohesion: 0.04
Nodes (80): DisplayOrderField(), DisplayOrderFieldProps, EditVariantRow(), Props, ItemEditPage(), blankVariant(), uid(), Props (+72 more)

### Community 89 - "summary_row_navigation_test.dart"
Cohesion: 0.03
Nodes (43): base, counter, deriveUsername, username, agent, agentWithAssignedItems, allVariants, assignedCount (+35 more)

### Community 92 - "Mobile Price Input"
Cohesion: 0.12
Nodes (14): decDigits, formatEditUpdate, hasDot, intDigits, kMaxItemPrice, kMaxPriceDecimalDigits, kMaxPriceIntegerDigits, out (+6 more)

### Community 93 - "Customer Tests"
Cohesion: 0.19
Nodes (3): CustomerCreateNotifyTests, CustomerListAdminTests, get_auth_header()

### Community 94 - "formatters.dart"
Cohesion: 0.09
Nodes (18): activeFilterCount, _apiDate, archiveCountdownLabel, count, date, _displayDate, formatDate, formatDateShort (+10 more)

### Community 95 - "IsAdmin"
Cohesion: 0.06
Nodes (9): IsAdmin, IsAgent, IsSuperuser, BrandViewSet, AdminAnalyticsView, AdminDashboardView, ItemCategoryViewSet, ItemVariantViewSet (+1 more)

### Community 97 - "../../shared/widgets.dart"
Cohesion: 0.06
Nodes (29): _appliedFrom, _appliedTo, _apply, _applying, build, busy, createState, _dateField (+21 more)

### Community 99 - "tally/admin.py"
Cohesion: 0.26
Nodes (12): TallyAgentAdmin, TallyAgentGroupAssignmentAdmin, TallyBillOutstandingAdmin, TallyCompanyConnectionAdmin, TallyConnectorApiKeyAdmin, TallyCustomerOutstandingAdmin, TallyLedgerAdmin, TallyLedgerGroupAdmin (+4 more)

### Community 100 - "Phase 4B.5 Controlled Local Test Deployment Report"
Cohesion: 0.12
Nodes (15): Connector Settings Preservation, Current Backend Live Code Check, Current Database State After Deployment, Image Rollback, Next Allowed Steps, Phase 4B.5 Controlled Local Test Deployment Report, Post-Deployment Migration State, PostgreSQL Backup (+7 more)

### Community 101 - "order_create_search_screen.dart"
Cohesion: 0.10
Nodes (21): _applyQuery, _backToOrder, _body, build, createState, customerId, _entries, _error (+13 more)

### Community 102 - "StockFlowTallyAgent.Infrastructure.csproj"
Cohesion: 0.07
Nodes (27): net8.0-windows, coverlet.collector (6.0.0), Microsoft.Data.Sqlite (10.0.13), Microsoft.Extensions.DependencyInjection (10.0.13), Microsoft.Extensions.Hosting (10.0.13), Microsoft.Extensions.Logging.Abstractions (10.0.13), Microsoft.Extensions.Logging.Console (10.0.13), Microsoft.NET.Test.Sdk (17.8.0) (+19 more)

### Community 103 - "Voucher"
Cohesion: 0.08
Nodes (22): Voucher, AlterId, Date, ExternalId, IsCancelled, LedgerEntries, Narration, PartyLedgerName (+14 more)

### Community 104 - "auth/widgets.dart"
Cohesion: 0.07
Nodes (25): AuthAlert, AuthBranding, AuthCard, AuthSubmitButton, autofocus, build, children, controller (+17 more)

### Community 105 - "Mobile Perf Utils"
Cohesion: 0.10
Nodes (12): agents, customers, instance, orders, SyncSignals, enabled, end, log (+4 more)

### Community 106 - "Mobile Display Order Utils"
Cohesion: 0.17
Nodes (11): colorNumberLabel, compareItemNamesAsc, compareItemNamesDesc, n, _numRegex, parsed, ta, tb (+3 more)

### Community 107 - "StockFlowTallyAgent.Core.Models"
Cohesion: 0.08
Nodes (11): StockFlowTallyAgent.Tests, StockFlowTallyAgent.Core.Models, StockFlowTallyAgent.Infrastructure.Logging, StockFlowTallyAgent.Core.Interfaces, StockFlowTallyAgent.Infrastructure.Data, StockFlowTallyAgent.Infrastructure.Sync, StockFlowTallyAgent.Infrastructure.Odbc, StockFlowTallyAgent.Infrastructure.Http (+3 more)

### Community 108 - "react"
Cohesion: 0.06
Nodes (65): ForgotPassword(), Status, classifyError(), ERROR_MESSAGES, ErrorType, Login(), ResetPasswordForm(), ResetPasswordPage() (+57 more)

### Community 109 - "tally_data_viewer_screen.dart"
Cohesion: 0.05
Nodes (41): _agents, build, _buildConnectionSelector, _buildGroupsTab, _buildInvoiceSyncTab, _buildLedgersTab, _buildOutstandingTab, _buildOverview (+33 more)

### Community 110 - "VoucherType"
Cohesion: 0.15
Nodes (12): VoucherType, ExternalId, Guid, IsInventoryVoucher, Name, NumberingMethod, Prefix, PreventDuplicates (+4 more)

### Community 111 - "sync_client.dart"
Cohesion: 0.05
Nodes (31): _apply, _attempt, _catchUp, _catchUpFrom, _catchUpTimer, _connect, _connecting, enabled (+23 more)

### Community 112 - "BackendHttpError"
Cohesion: 0.25
Nodes (8): BackendHttpError, ContentType, Detail, IsHtml, Message, Operation, ReasonPhrase, StatusCode

### Community 113 - "Mobile Text Symbols"
Cohesion: 0.22
Nodes (8): kArrow, kBullet, kEllipsis, kEmDash, kEnDash, kMiddleDot, kMultiply, kRupee

### Community 114 - "users_screen.dart"
Cohesion: 0.03
Nodes (69): AnalyticsScreen, _AnalyticsScreenState, build, ForgotScreen, _ForgotScreenState, LoginScreen, _LoginScreenState, build (+61 more)

### Community 117 - "sync_device_test.dart"
Cohesion: 0.07
Nodes (17): _busyCount, deadline, main, navLabel, pump, _pumpUntil, sw, _tabTtc (+9 more)

### Community 120 - "Phase 4B.6 First Master Import Result"
Cohesion: 0.17
Nodes (11): 10. Recommendation, 1. Safety Verification Results, 2. Sync Request and Run IDs, 3. Connection and Agent Attribution, 4. Imported Master-Data Counts (run 104), 5. Stock-Master Verification, 6. Errors and Warnings, 7. Before/After Database Counts (+3 more)

### Community 121 - "ItemEditMatrixAPITests"
Cohesion: 0.06
Nodes (9): AdminDraftItemLookupTests, CustomerRequirementsIsolationTests, CustomerRequirementsSuccessTests, get_auth_header(), _image_bytes(), ItemCreateMultipartAPITests, ItemEditMatrixAPITests, ItemSyncAPITests (+1 more)

### Community 122 - "Mobile App Config"
Cohesion: 0.33
Nodes (4): AppConfig, baseUrl, mediaDomain, resolveImageUrl

### Community 123 - "../models/models.dart"
Cohesion: 0.05
Nodes (34): indexed, isOrderItemFullyPacked, sortOrderItemsUnpackedFirst, totalPieces, count, status, unpackedLineCount, every (+26 more)

### Community 124 - "Key Features"
Cohesion: 0.18
Nodes (10): Access Control, Admin Dashboard, Inventory Management, Key Features, Order Management, Sales Agent Tools, Stock Flow, Tech Stack (+2 more)

### Community 125 - "tally/services.py"
Cohesion: 0.04
Nodes (58): TallyBillOutstanding, Meta, TallyCustomerOutstanding, Meta, TallyOutstandingSnapshot, Meta, TallySyncRun, Meta (+50 more)

### Community 126 - "StockMaster"
Cohesion: 0.13
Nodes (14): StockMaster, AlterId, ClosingBalance, ClosingBalanceUnit, ExternalId, GstClassification, Guid, Hsn (+6 more)

### Community 127 - "Stock Flow Mobile (Android Admin App)"
Cohesion: 0.25
Nodes (7): 1. Scaffold the Android platform, 2. Android manifest tweaks, 3. Dependencies, 4. Run / build, 5. Verify, Notes / known parity gaps, Stock Flow Mobile (Android Admin App)

### Community 128 - "DeviceTokenEndpointTests"
Cohesion: 0.14
Nodes (3): DeviceTokenEndpointTests, get_auth_header(), SendFcmTaskTests

### Community 130 - "Web Auth Middleware"
Cohesion: 0.67
Nodes (3): config, isTokenExpired(), proxy()

### Community 133 - "TallyCompanyConnection"
Cohesion: 0.03
Nodes (57): applicable_tax_ledgers(), group_invoice_items(), money(), TallyCompanyConnection, Meta, freeze_invoice_stock_mappings(), resolve_invoice_stock_mappings(), 1. Inbound Sync (Tally → StockFlow) (+49 more)

### Community 135 - "IReadOnlyList"
Cohesion: 0.06
Nodes (24): ITallyDataSource, CompanyInfo, Address, Email, Gstin, Guid, Name, Phone (+16 more)

### Community 136 - "frontend/AGENTS.md"
Cohesion: 0.40
Nodes (3): Architecture, Commands, Conventions

### Community 137 - "UserControl"
Cohesion: 0.24
Nodes (12): ActivityText, CompanyText, DsnText, LastSyncText, LastTestedText, RegistrationText, StateText, StatusText (+4 more)

### Community 141 - "Tally Fixes + Ledger-to-Customer Mapping - Progress Report"
Cohesion: 0.14
Nodes (13): 1a. OdbcTallyDataSource.TestConnectionAsync (`tally-agent/.../Odbc/OdbcTallyDataSource.cs`), 2. Migration Summary, Auto-Link Service (`backend/apps/tally/services.py`), Files Modified, Model Changes (`backend/apps/tally/models.py`), Part 1: Two Fixes (Backend + Tally Agent), Part 2: Ledger-to-Customer Mapping Design, Part 3: Mobile Admin (Not Implemented Per Rules) (+5 more)

### Community 143 - "../core/utils/text_symbols.dart"
Cohesion: 0.09
Nodes (16): createState, dispose, _email, _error, _loading, _sent, _shake, _submit (+8 more)

### Community 144 - "StockFlow / XL Apparals: Tally-managed customer workflow"
Cohesion: 0.20
Nodes (9): Agent selection and orders, APIs and Admin UI, Classification, import and synchronization, Implementation and modified files, Known limitations and manual verification, Migration safety and rollback, Skills, StockFlow / XL Apparals: Tally-managed customer workflow (+1 more)

### Community 145 - "item_wizard_screen.dart"
Cohesion: 0.04
Nodes (49): _backFromForm, _blankVariant, build, _categories, _categoriesLoading, _category, _ColorCardTile, _CommonBadgeEdit (+41 more)

### Community 182 - "admin_shell.dart"
Cohesion: 0.09
Nodes (16): build, build, build, TallyLedgerDetailScreen, activePath, _AdminHeader, AdminNavBar, AdminProfileButton (+8 more)

### Community 183 - "sync_store.dart"
Cohesion: 0.09
Nodes (15): _box, clearBusinessData, cursor, hasSeen, instance, markSeen, _metaKey, page (+7 more)

### Community 185 - "order_create_customer_screen.dart"
Cohesion: 0.07
Nodes (29): _body, build, createState, _creating, _customers, _customerTile, _debounce, dispose (+21 more)

### Community 186 - "Phase 4B.8: Deployment and Stock Balance Backfill"
Cohesion: 0.12
Nodes (16): Backend build & migration, Backfilled Stock Master Data, Balance semantics verified, Connector publish, GO / NO-GO for Phase 4B.9, GUID / AlterId verification, Must resolve before invoice sync (Phase 4B.9), Phase 4B.8: Deployment and Stock Balance Backfill (+8 more)

### Community 187 - "App.xaml.cs"
Cohesion: 0.22
Nodes (3): StockFlowTallyAgent.Infrastructure, StockFlowTallyAgent.Desktop.Services, Class1

### Community 188 - "qr_label_screen.dart"
Cohesion: 0.11
Nodes (16): QrLabel, _buildPdf, _category, createState, _error, _fabric, initState, _itemName (+8 more)

### Community 189 - "AgentItemAssignmentQRFlowTests"
Cohesion: 0.17
Nodes (4): AgentDeleteInfoTests, AgentItemAssignmentQRFlowTests, AgentItemAssignNotifyResilienceTests, get_auth_header()

### Community 190 - "customer_new_screen.dart"
Cohesion: 0.06
Nodes (32): _addressCtrl, _agent, _agents, _contactCtrl, _contactRegex, createState, CustomerNewScreen, _CustomerNewScreenState (+24 more)

### Community 192 - "tally_settings_screen.dart"
Cohesion: 0.04
Nodes (39): _busy, _confirmDelete, _connections, _copyRow, createState, _error, _generateKey, initState (+31 more)

### Community 193 - "Phase 4B.8: Balance Backfill — Stage 4 Result"
Cohesion: 0.15
Nodes (12): Backfilled Stock Master Data, Balance semantics verified, Connector Logs (summary), GO / NO-GO for Phase 4B.9, GUID / AlterId verification, Must resolve before invoice sync (Phase 4B.9), Phase 4B.8: Balance Backfill — Stage 4 Result, Preflight Results (All PASS) (+4 more)

### Community 195 - "Phase 4B.3 - Test Deployment Preflight"
Cohesion: 0.18
Nodes (10): Backend deployment state, Connector state, Database state, Migration `0028` preflight, Phase 4B.3 - Test Deployment Preflight, Required deployment sequence, Residual risks, Rollback (+2 more)

### Community 196 - "VerifyPinTests"
Cohesion: 0.24
Nodes (4): AdminBusinessTests, get_auth_header(), make_admin(), VerifyPinTests

### Community 200 - "tally_stock_master_configuration_screen.dart"
Cohesion: 0.11
Nodes (17): _autoMatch, build, _categories, connectionId, _connections, createState, _edit, _ensureLookups (+9 more)

### Community 203 - "tally_customer_administration.dart"
Cohesion: 0.04
Nodes (40): kGentsSizes, kKidsSizes, kSizeRangePieceCount, kSizeRangeToSizes, null, pieceCountFor, singleSizeRangeFor, _assign (+32 more)

### Community 204 - "login_screen.dart"
Cohesion: 0.11
Nodes (15): build, _classify, createState, dispose, _email, _emailError, _errorSub, _errorTitle (+7 more)

### Community 206 - "package:flutter/services.dart"
Cohesion: 0.15
Nodes (7): _beepPlayer, _playBeep, playConfirmBeep, playScanBeep, main, _new, _old

### Community 207 - "gst.py"
Cohesion: 0.18
Nodes (7): classify_supply(), gst_state_code(), gst_state_name(), normalize_gst_registration_type(), tally_gst_registration_type(), validate_customer_gst(), validate_state_and_gstin()

### Community 212 - "TallyPrime Controlled Test-Company Validation Procedure"
Cohesion: 0.20
Nodes (9): 0. Prerequisites, 1. Configure the test connection (backend), 2. Gate checks (must fail before the gate is opened), 3. Ledger masters — XML contract validation (TEST_IMPORT), 4. Sales voucher — XML contract validation (TEST_IMPORT), 5. Lease & unknown-outcome drills, 6. Statutory XML audit — known gaps and live-verification list, 7. Sign-off (+1 more)

### Community 213 - "InvoiceSyncJobResult"
Cohesion: 0.04
Nodes (59): H. Task 6 — E-invoicing / IRN, 13-Item Validation Checklist, Artifacts, Exact Blockers to First Test Invoice, Phase 4: StockFlow–TallyPrime Integration Validation Report, Test-Company Invoice Authorization Recommendation, InvoiceSyncJobResult, Found (+51 more)

### Community 214 - "notification/tasks.py"
Cohesion: 0.07
Nodes (12): DeviceToken, PushSubscription, _get_fcm_app(), send_fcm_to_user(), send_push_to_user(), NotifyDispatchTests, admin_user_ids(), notify_user_safely() (+4 more)

### Community 215 - "XmlTallyDataSource"
Cohesion: 0.05
Nodes (10): 8. First live test procedure (proposed, not executed), 8. Invoice Import Readiness, 4.1 Reproduction, 4.2 Why it fails silently, 4.3 Secondary gaps confirmed, 4. Finding A — Stock masters are never imported (root cause proven), 8. Remediation plan, risks, and exit criteria, Tally agent (+2 more)

### Community 217 - "package:flutter_test/flutter_test.dart"
Cohesion: 0.05
Nodes (25): _item, main, name, price, type, _wrap, _analyticsPayload, container (+17 more)

### Community 220 - "summary/page.tsx"
Cohesion: 0.19
Nodes (15): ComputedSummary, computeSummary(), formatCurrency(), getPieceCount(), getSortName(), ItemSummary, normalizeAdminItem(), SINGLE_SIZE_PIECE_COUNT (+7 more)

### Community 221 - "Phase 4B.9: Accounting Configuration & Stock-Master Mapping Readiness"
Cohesion: 0.15
Nodes (12): 1. Accounting Config State, 2. Voucher Types (count = 24), 4. Tax Ledgers (CGST/SGST/IGST), 5. Stock Masters & Mapping, 6. Customer Ledgers, 7. Blocking Summary — Invoice Readiness for Connection 2, 8. Actions by System, 9. GO/NO-GO for Phase 4B.10 (Invoice Sync) (+4 more)

### Community 222 - "tally_invoice_status.dart"
Cohesion: 0.40
Nodes (4): gstRegistrationLabel, number, tallyInvoiceNumberLabel, tallyInvoiceStatus

### Community 224 - "Route /admin/items"
Cohesion: 0.22
Nodes (8): _confirmDeletePin, _editHeader, _save, _commonStep, _submit, build, build, build

### Community 225 - "StockGroup"
Cohesion: 0.20
Nodes (9): StockGroup, Depth, ExternalId, Guid, Name, Parent, ParentExternalId, Path (+1 more)

### Community 229 - "SyncConsumerTests"
Cohesion: 0.36
Nodes (4): SyncConsumerTests, run(), run(), run()

### Community 230 - "app/layout.tsx"
Cohesion: 0.24
Nodes (8): jakartha, metadata, RootLayout(), viewport, ServiceWorkerRegister(), AuthProvider(), initializeAuth(), sonner

### Community 231 - "Dispatched orders to Tally invoices"
Cohesion: 0.33
Nodes (5): Dispatched orders to Tally invoices, Issues corrected, Mobile workflow, Primary research, Rollout and limits

### Community 232 - "scripts"
Cohesion: 0.20
Nodes (10): scripts, build, dev, lint, local, mobile, start, test (+2 more)

### Community 234 - "ConnectorMapResult"
Cohesion: 0.33
Nodes (6): ConnectorMapResult, BusinessName, CompanyName, Identifier, Message, Success

### Community 235 - "accounting_config_readiness"
Cohesion: 0.10
Nodes (14): diagnostic(), accounting_config_readiness(), add(), invoice_readiness(), add(), ImporterDiagnosticsTests, 3. Master data readiness, 5. Inventory risks (+6 more)

### Community 238 - "Realtime sync deployment"
Cohesion: 0.25
Nodes (7): Backend, Mobile, Next.js, Nginx, Operations, Realtime sync deployment, Scaling

### Community 239 - "ConnectorContextResult"
Cohesion: 0.50
Nodes (4): ConnectorContextResult, BusinessName, Message, Success

### Community 240 - "qr-label-parity.test.ts"
Cohesion: 0.12
Nodes (8): clearFormDataContentType(), itemToFormData(), objectToFormData(), appendFormData(), qrcode, @testing-library/react, @vitejs/plugin-react, vitest

### Community 243 - "package:flutter/material.dart"
Cohesion: 0.02
Nodes (127): StockFlowButton, customerName, draftOrderJson, draftsBody, expiresIn, main, _analyticsPayload, container (+119 more)

### Community 244 - "TallyAgent"
Cohesion: 0.05
Nodes (27): TallyAgent, Meta, AgentRegistrationSerializer, TallyRegistrationKeyCreateSerializer, AgentRegistrationView, 1. Purpose and scope, 2. Environment and evidence sources, 5. Finding B — Voucher type metadata is incomplete by construction (+19 more)

### Community 245 - "status_maps.dart"
Cohesion: 0.25
Nodes (5): from, OrderStatus, statusBadgeColors, statusBarColor, unknown

### Community 247 - "TallyManagementStage2Tests"
Cohesion: 0.07
Nodes (6): CategoryStockMappingTests, GroupedLineTraceabilityTests, AgentRegistrationTests, BrandlessAgentVisibilityTests, TallyTestBase, VoucherSyncTests

### Community 248 - "TallyTestBase"
Cohesion: 0.15
Nodes (9): _normalized_balance(), AuthorizationTests, BalanceNormalizationTests, Test Coverage (`backend/apps/tally/tests.py`), 1. Ledger → Customer Mapping, 3. Summary of Delivered Changes, Naming conventions to support, Suggested approach (+1 more)

### Community 255 - "UserControl"
Cohesion: 0.29
Nodes (5): LogsGrid, StatusText, UserControl, TextBlock, DataGrid

### Community 257 - "ItemVariant"
Cohesion: 0.07
Nodes (20): Command, IsAdminOrSelfAgent, AgentItem, Meta, AgentItemListSerializer, AgentItemSerializer, Meta, AgentSerializer (+12 more)

### Community 260 - "ImporterAttributionTests"
Cohesion: 0.18
Nodes (10): Backend, Changes, Diagnostics contract, GO / NO-GO, Next phase, Phase 4B.2 — Importer Fix Report, Residual risks / not verified, Root causes addressed (+2 more)

## Knowledge Gaps
- **2685 isolated node(s):** `stock_flow_backend`, `date-fns`, `react-dom`, `sharp`, `web-push` (+2680 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 4091 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **84 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Order` connect `AuthContext.tsx` to `types/order.ts`, `Mobile Domain Models`, `User`?**
  _High betweenness centrality (0.243) - this node is a cross-community bridge._
- **What connects `stock_flow_backend`, `date-fns`, `react-dom` to the rest of the system?**
  _2685 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `orders/views.py` be split into smaller, more focused modules?**
  _Cohesion score 0.03383458646616541 - nodes in this community are weakly interconnected._
- **Why does `Stock Flow Three-Tier Architecture` connect `Mobile Domain Models` to `orders/views.py`, `AuthContext.tsx`?**
  _High betweenness centrality (0.189) - this node is a cross-community bridge._
- **Should `django_db` be split into smaller, more focused modules?**
  _Cohesion score 0.013501852697832597 - nodes in this community are weakly interconnected._
- **Why does `Order` connect `orders/views.py` to `ItemVariant`, `ApprovalReadinessTests`, `tally/views.py`, `ArchivedItemPurgeTests`, `Item`, `tally/tests.py`, `get_auth_header`, `Mobile Domain Models`, `Draft Order Tests`, `_outbound_invoice_snapshot`, `AgentItemAssignmentQRFlowTests`, `TallyCustomerWorkflowTests`, `Brand`, `.admin_credentials`, `Agent`, `events.py`, `OrderEditFlowTests`, `SyncAuditTests`, `Analytics Tests`, `Customer Tests`, `IsAdmin`, `Postgres Row Lock Tests`, `AdminDraftRejectTests`, `AdminDraftRetrieveTests`, `OrderEditBusinessScopeTests`, `TallyManagementStage2Tests`, `ItemEditMatrixAPITests`, `tally/services.py`?**
  _High betweenness centrality (0.174) - this node is a cross-community bridge._
- **Should `Mobile Models & Domain Helpers` be split into smaller, more focused modules?**
  _Cohesion score 0.013888888888888888 - nodes in this community are weakly interconnected._