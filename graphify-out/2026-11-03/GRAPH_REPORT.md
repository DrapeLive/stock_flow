# Graph Report - stock_flow  (2026-11-03)

## Corpus Check
- 740 files · ~443,939 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 771 file(s) not represented in the graph (top: .dll 386, .gz 112, .so 84)

## Summary
- 6916 nodes · 15870 edges · 231 communities (151 shown, 80 thin omitted)
- Extraction: 92% EXTRACTED · 8% INFERRED · 0% AMBIGUOUS · INFERRED: 1224 edges (avg confidence: 0.92)
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `363d75c8`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- orders/views.py
- Database Migrations
- Mobile Models & Domain Helpers
- next
- Mobile Shared Widgets
- Mobile Dashboard Screens
- Mobile Order & Item Cards
- tally_customer_mapping_screen.dart
- .start_sync
- Mobile Repository Layer
- ItemVariantSize
- addColor.tsx
- OrderFlowContext.tsx
- tally/views.py
- ArchivedItemPurgeTests
- Mobile Order Creation
- Mobile Agent Management
- Mobile Inventory & Sync
- OrderItem.tsx
- Mobile Analytics Screen
- types/item.ts
- Mobile Stock Summary
- types/order.ts
- Ledger
- Mobile Bulk Import
- Mobile Item Creation Wizard
- Mobile Item Editing
- Agent
- Mobile Test Fixtures
- ConnectionSettings
- order_create_customer_screen.dart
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
- tally_settings_screen.dart
- get_auth_header
- Django App Registry
- Task
- order_edit_start_test.dart
- QR Label Fit Test
- SettingsView
- items_image_preview_test.dart
- item_analytics_screen.dart
- Mobile Domain Models
- item_categories_screen.dart
- Draft Order Tests
- Mobile Item Sync Service
- .admin_credentials
- Mobile Ordered Items
- Web Dependencies Manifest
- admin_company
- users_screen.dart
- Mobile Push Notifications
- auth/widgets.dart
- app_router.dart
- MainWindow
- Mobile Dio API Client
- App.g.cs
- Mobile Theme
- TallyCustomerWorkflowTests
- orders/tests.py
- TallyLedgerSerializer
- summary_row_navigation_test.dart
- TallyOutstandingLineSerializer
- app/layout.tsx
- ItemEditMatrixAPITests
- ItemAssignment.tsx
- data/repositories.dart
- devDependencies
- package:flutter_riverpod/flutter_riverpod.dart
- tally_customer_administration.dart
- agent_new_screen.dart
- Web Image Utilities
- variant_image_source_test.dart
- react
- Web Bulk Import
- Web Component Config
- TallyManagementStage2Tests
- Web TypeScript Config
- order_status_packing_test.dart
- Agent
- Notification Resilience Tests
- Analytics Tests
- Mobile Price Input
- Customer Tests
- formatters.dart
- stock_validators.dart
- Postgres Row Lock Tests
- tally/services.py
- TallyGroupAssignmentSerializer
- AgentItemAssignmentQRFlowTests
- .ledger
- order_create_search_screen.dart
- StockFlowTallyAgent.Infrastructure.csproj
- IReadOnlyList
- SyncAuditTests
- Mobile Perf Utils
- Mobile Display Order Utils
- StockFlowTallyAgent.Core.Models
- react
- tally_data_viewer_screen.dart
- Web NPM Scripts
- Verify PIN Tests
- BackendHttpError
- Mobile Text Symbols
- dispatch_invoice_review_screen.dart
- TallyTestBase
- measure_test.dart
- DeviceTokenEndpointTests
- analytics_date_range_bar.dart
- order_flow_utils.dart
- AdminDraftAcceptTests
- Mobile App Config
- agent_detail_lazy_items_test.dart
- Key Features
- UserControl
- AdminDraftRetrieveTests
- Stock Flow Mobile (Android Admin App)
- Item
- Web Auth Middleware
- package:flutter_test/flutter_test.dart
- Android MainActivity
- OrderEditBusinessScopeTests
- Web Size Constants
- CancellationToken
- frontend/AGENTS.md
- UserControl
- Web PostCSS Config
- summary/page.tsx
- qr_label_screen.dart
- FakeHandler
- StockFlow / XL Apparals: Tally-managed customer workflow
- App.xaml.cs
- Yaak Password Request
- Django Project Package
- frontend/README.md
- stock_flow_admin
- AGENTS.md
- ConnectorContextResult
- qr-label-parity.test.ts
- opencode.json
- OutboundInvoice
- dashboard/views.py
- TallyAgent
- TallyCompanyConnection
- UserControl
- helpers.dart
- notification/tests.py
- TallyConnectorKeyTests
- PostgresLockingRegressionTests
- AdminDraftRejectTests
- widgets_smoke_test.dart
- StockFlowTallyAgent.Core/Class1.cs
- ItemSyncService
- TallyConnectorApiKey
- Customer
- analytics_trend_test.dart
- TallyStockMasterConfiguration
- OrderEditFlowTests
- AnalyticsAgentBreakdownTests
- item_analytics_screen_test.dart
- ordered_items_test.dart
- XmlTallyDataSource
- tally-customer-migration.md
- pushInit.tsx
- status_maps.dart
- Session
- tally_invoice_status.dart
- .RunTest
- Route /admin/items
- scan_beep.dart
- _SummaryScreenState
- TallyTestBase
- lucide-react
- qr_label_test.dart
- ConnectorMapResult

## God Nodes (most connected - your core abstractions)
1. `get_auth_header()` - 118 edges
2. `react` - 113 edges
3. `lucide-react` - 98 edges
4. `Order` - 87 edges
5. `cn()` - 81 edges
6. `next` - 73 edges
7. `Agent` - 72 edges
8. `ConnectionSettings` - 72 edges
9. `PageLoading()` - 71 edges
10. `Customer` - 68 edges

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

## Communities (231 total, 80 thin omitted)

### Community 0 - "orders/views.py"
Cohesion: 0.04
Nodes (53): GET /orders/9/invoice (Invoive), POST /orders/1/add-item/ (Add Item), DELETE /orders/16/ (Delete order), POST /orders/ (Register orders), GET /orders/ (Show All orders), PATCH /orders/2/ (Partial Update), GET /orders/1 (Show 1 orders), Command (+45 more)

### Community 1 - "Database Migrations"
Cohesion: 0.02
Nodes (82): Migration, Migration, Migration, Migration, Migration, Migration, Migration, Migration (+74 more)

### Community 2 - "Mobile Models & Domain Helpers"
Cohesion: 0.02
Nodes (126): access, action, address, agentAnalytics, agentName, agents, asInt, assignedItems (+118 more)

### Community 3 - "next"
Cohesion: 0.05
Nodes (74): Profile(), CustomersPage(), Tab, AdminLayout(), AgentCustomersPage(), MyItemsPage(), normalizeAgentItem(), NewOrder() (+66 more)

### Community 4 - "Mobile Shared Widgets"
Cohesion: 0.02
Nodes (102): AnalyticsDateRangeBar, _AnalyticsDateRangeBarState, connectivityProvider, action, appImageDecodeSide, AppToast, _avatarPalette, borderColor (+94 more)

### Community 5 - "Mobile Dashboard Screens"
Cohesion: 0.02
Nodes (114): _acceptDraft, _actingDrafts, activeCount, AdminTab, _agentDropdown, _agentFilter, _agents, _applyFilters (+106 more)

### Community 6 - "Mobile Order & Item Cards"
Cohesion: 0.02
Nodes (127): _FilterToggleChip, _OrderCardView, PageArrowButton, _PaginationBar, _UnreadFilterChip, CartListChildren, _ItemCardView, _ItemsSearchField (+119 more)

### Community 7 - "tally_customer_mapping_screen.dart"
Cohesion: 0.08
Nodes (24): _autoMatch, build, connectionId, createState, _customerSearch, _data, didUpdateWidget, dispose (+16 more)

### Community 8 - ".start_sync"
Cohesion: 0.21
Nodes (3): StaleRunSweepTests, StartSyncTests, SyncFlowTests

### Community 9 - "Mobile Repository Layer"
Cohesion: 0.02
Nodes (131): acceptDraft, active, addItem, agent, AgentRepo, agents, allVariants, analytics (+123 more)

### Community 10 - "ItemVariantSize"
Cohesion: 0.06
Nodes (12): Command, ItemVariant, ItemVariantSize, Meta, delete_variant_image(), update_item_stock_status(), ManualDeleteRegressionTests, OrderSnapshotAfterPurgeAPITests (+4 more)

### Community 11 - "addColor.tsx"
Cohesion: 0.08
Nodes (48): Props, Step2AddColor(), ColorCard(), Props, ColorListScreen(), Props, Props, Step1CommonDetails() (+40 more)

### Community 12 - "OrderFlowContext.tsx"
Cohesion: 0.11
Nodes (21): AdminNewOrderLayout(), NoLayout(), MainLayout(), OrderLayout(), AgentProfileButton(), NavBar(), NavButton(), NavItem (+13 more)

### Community 13 - "tally/views.py"
Cohesion: 0.06
Nodes (63): _bearer_token(), TallyAgentAuthentication, TallyApiKeyAuthentication, IsTallyAdmin, IsTallyConnector, AgentRegistrationSerializer, SyncFailSerializer, SyncStartSerializer (+55 more)

### Community 14 - "ArchivedItemPurgeTests"
Cohesion: 0.08
Nodes (10): Command, ArchivedItemRecord, purge_archived_items(), _purge_eligibility(), purge_threshold(), PurgeResult, cleanup_orphaned_media_task(), purge_archived_items_task() (+2 more)

### Community 15 - "Mobile Order Creation"
Cohesion: 0.03
Nodes (68): _goBack, _messageScaffold, _addItem, build, _cardDecoration, _confirmMerge, createState, _customer (+60 more)

### Community 16 - "Mobile Agent Management"
Cohesion: 0.02
Nodes (80): _backToOrder, build, _busy, createState, customerId, _header, _onDetect, OrderCreateScannerScreen (+72 more)

### Community 17 - "Mobile Inventory & Sync"
Cohesion: 0.03
Nodes (73): active, _body, build, _categories, _category, _CategoryPickerSheet, _CategoryPickerSheetState, children (+65 more)

### Community 18 - "OrderItem.tsx"
Cohesion: 0.13
Nodes (21): DeleteConfirmDialog(), DeleteConfirmDialogProps, OrderItemRow(), OrderItemRowProps, OrderTotalsProps, OrderItem(), Props, OrderItemEditModal() (+13 more)

### Community 19 - "Mobile Analytics Screen"
Cohesion: 0.04
Nodes (56): _AnalyticsPreset, AnalyticsScreen, _AnalyticsScreenState, _applyCustom, _applyPreset, _body, build, _card (+48 more)

### Community 20 - "types/item.ts"
Cohesion: 0.04
Nodes (86): blankVariant(), CustomerRequirementsPage(), ItemsPage(), getAvailableSizeRanges(), getSizeGroupStock(), PriceCheckScannerPage(), EditProductDetailPage(), ProductHeader() (+78 more)

### Community 21 - "Mobile Stock Summary"
Cohesion: 0.03
Nodes (57): _breakdownRow, cmp, _compareNumeric, ComputedSummary, computeSummary, _content, createState, dispose (+49 more)

### Community 22 - "types/order.ts"
Cohesion: 0.05
Nodes (62): AdminHomePage(), AdminHomePageContent(), SimpleAgent, Tab, OrderCard(), OrderCardProps, statusConfig, EMPTY_LABELS (+54 more)

### Community 23 - "Ledger"
Cohesion: 0.06
Nodes (39): Ledger, Address, Alias, BankAccountHolder, BankAccountNumber, BankBranch, BankName, BillCreditPeriod (+31 more)

### Community 24 - "Mobile Bulk Import"
Cohesion: 0.04
Nodes (46): _addRow, _BackendError, _backendErrors, _badge, BulkImportScreen, _BulkImportScreenState, _cellText, _clearAll (+38 more)

### Community 25 - "Mobile Item Creation Wizard"
Cohesion: 0.04
Nodes (51): _backFromForm, _blankVariant, build, _categories, _categoriesLoading, _category, _ColorCardTile, _CommonBadgeEdit (+43 more)

### Community 26 - "Mobile Item Editing"
Cohesion: 0.04
Nodes (49): _avatarBlock, backendId, build, _buildGroups, capitalized, _categories, _category, createState (+41 more)

### Community 27 - "Agent"
Cohesion: 0.10
Nodes (17): POST /auth/login/ (Login), UserAdmin, PasswordResetToken, Meta, LoginRequestSerializer, LoginResponseSerializer, UserCreateSerializer, Meta (+9 more)

### Community 28 - "Mobile Test Fixtures"
Cohesion: 0.04
Nodes (43): agentDetailJson, agentJson, analyticsJson, asSyncItem, binding, customerJson, customerRequirementsJson, dioAdapter (+35 more)

### Community 29 - "ConnectionSettings"
Cohesion: 0.07
Nodes (43): ITallySyncClient, SyncRegistrationResult, AgentIdentifier, Message, Success, Token, SyncRequestResult, Found (+35 more)

### Community 30 - "order_create_customer_screen.dart"
Cohesion: 0.03
Nodes (57): build, createState, dispose, _email, _error, _loading, _sent, _shake (+49 more)

### Community 31 - "Mobile Size & Piece Math"
Cohesion: 0.05
Nodes (38): build, ColorVariantDraft, _CommonBadge, commonName, commonPrice, commonType, copyWith, createState (+30 more)

### Community 32 - "customers/views.py"
Cohesion: 0.03
Nodes (21): check_admin_pin(), IsAgent, IsSuperuser, AdminSerializer, Meta, AdminViewSet, BrandAdmin, BrandSerializer (+13 more)

### Community 33 - "qr_print_select_screen.dart"
Cohesion: 0.11
Nodes (18): _buildPdf, bytes, _category, createState, _error, _fabric, hasItem, initState (+10 more)

### Community 34 - "Mobile Order Item Selection"
Cohesion: 0.05
Nodes (42): _autoSelectSizeGroup, _availableStock, _back, build, byType, _content, createState, customerId (+34 more)

### Community 35 - "Mobile Customer Detail"
Cohesion: 0.03
Nodes (67): _body, _deleteAgent, _saveDetails, build, _addressCtrl, _agent, _agents, _avatar (+59 more)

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
Cohesion: 0.06
Nodes (31): _buildPrintAllPage, buildQrLabelsPdf, _buildSinglePage, byteData, canvas, caption, category, displayOrder (+23 more)

### Community 40 - "Mobile Profile & Archives"
Cohesion: 0.03
Nodes (54): build, _classify, createState, dispose, _email, _emailError, _errorSub, _errorTitle (+46 more)

### Community 41 - "tally/serializers.py"
Cohesion: 0.04
Nodes (41): TallyRegistrationKey, Meta, TallyStockMaster, Meta, TallySyncBatch, Meta, TallyVoucherBatch, Meta (+33 more)

### Community 42 - "Web Build Config"
Cohesion: 0.05
Nodes (37): eslintConfig, engines, node, name, packageManager, private, version, config (+29 more)

### Community 43 - "tally_settings_screen.dart"
Cohesion: 0.05
Nodes (34): build, build, _busy, _connections, _copyRow, createState, _error, _generateKey (+26 more)

### Community 44 - "get_auth_header"
Cohesion: 0.11
Nodes (6): AdminNonDraftActionTests, AdminPerformCreateTests, AnalyticsDraftTests, get_auth_header(), PatchGuardTests, UnpackedOrderItemsSuccessTests

### Community 45 - "Django App Registry"
Cohesion: 0.06
Nodes (11): AccountsConfig, AdminsConfig, AgentsConfig, BusinessConfig, CustomersConfig, DashboardConfig, ItemsConfig, NotificationConfig (+3 more)

### Community 46 - "Task"
Cohesion: 0.08
Nodes (8): CompanyMismatchException, ActualName, ExpectedName, BackendErrorReader, BackendErrorReaderTests, PeekStream, PositionAtDispose, XmlTallyDataSourceHttpTests

### Community 47 - "order_edit_start_test.dart"
Cohesion: 0.06
Nodes (22): customerName, draftOrderJson, draftsBody, expiresIn, main, container, main, mockDashboard (+14 more)

### Community 48 - "QR Label Fit Test"
Cohesion: 0.11
Nodes (16): a, concat, _contentStreams, _draw, _Drawn, kinds, _longName, main (+8 more)

### Community 49 - "SettingsView"
Cohesion: 0.07
Nodes (18): IFileLogger, LogFilePath, ISettingsRepository, CompanyNotFoundException, ITallyInvoiceSyncClient, SyncLogEntry, Action, Id (+10 more)

### Community 50 - "items_image_preview_test.dart"
Cohesion: 0.11
Nodes (15): categoryJson, container, entries, main, pumpInventory, stockItem, widgetText, base (+7 more)

### Community 51 - "item_analytics_screen.dart"
Cohesion: 0.03
Nodes (54): indexed, isOrderItemFullyPacked, sortOrderItemsUnpackedFirst, totalPieces, _agentList, _agentRow, _applyRange, _body (+46 more)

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
Nodes (24): attach, _attached, _bootstrap, _delta, detach, didChangeAppLifecycleState, _handleFailure, _inFlight (+16 more)

### Community 56 - ".admin_credentials"
Cohesion: 0.08
Nodes (6): AdminOverviewTests, AdminProvisioningTests, AdminViewerTests, auth_header(), CustomerProvisioningTests, GroupAssignmentTests

### Community 57 - "Mobile Ordered Items"
Cohesion: 0.05
Nodes (43): createState, customer, customerCount, customerName, _CustomerRow, _customers, _error, _ErrorState (+35 more)

### Community 58 - "Web Dependencies Manifest"
Cohesion: 0.07
Nodes (30): dependencies, axios, class-variance-authority, clsx, date-fns, heic2any, js-cookie, lucide-react (+22 more)

### Community 59 - "admin_company"
Cohesion: 0.07
Nodes (14): CustomerMigrationView, admin_company(), IsTallyAgent, user_company_id(), TallyInvoiceSyncJobSerializer, Meta, TallySyncRequestSerializer, Meta (+6 more)

### Community 60 - "users_screen.dart"
Cohesion: 0.05
Nodes (44): AgentAnalyticsScreen, _AgentAnalyticsScreenState, ItemAnalyticsScreen, _ItemAnalyticsScreenState, ForgotScreen, _ForgotScreenState, DashboardScreen, _DashboardScreenState (+36 more)

### Community 61 - "Mobile Push Notifications"
Cohesion: 0.07
Nodes (20): _available, init, _initialized, instance, itemId, _local, message, notification (+12 more)

### Community 62 - "auth/widgets.dart"
Cohesion: 0.07
Nodes (25): AuthAlert, AuthBranding, AuthCard, AuthSubmitButton, autofocus, build, children, controller (+17 more)

### Community 64 - "MainWindow"
Cohesion: 0.08
Nodes (16): Application, App, BtnAbout, BtnDashboard, BtnHistory, BtnSettings, MainContent, Window (+8 more)

### Community 65 - "Mobile Dio API Client"
Cohesion: 0.08
Nodes (20): ApiClient, ApiException, data, dio, _extractMessage, hasToken, init, isNetwork (+12 more)

### Community 67 - "Mobile Theme"
Cohesion: 0.08
Nodes (23): AppColors, AppTheme, border, cardBorder, dispatched, dispatchedBg, dispatchedFg, grayBg (+15 more)

### Community 69 - "orders/tests.py"
Cohesion: 0.05
Nodes (19): DispatchInvoice, Meta, DispatchInvoiceSerializer, Meta, SimpleAgentSerializer, Meta, SimpleBrandSerializer, Meta (+11 more)

### Community 70 - "TallyLedgerSerializer"
Cohesion: 0.07
Nodes (24): TallyCustomerMappingSerializer, Meta, TallyLedgerSerializer, Meta, _company_customers(), CustomerListWithOutstandingView, CustomerMappingListView, LedgerUnlinkView (+16 more)

### Community 71 - "summary_row_navigation_test.dart"
Cohesion: 0.08
Nodes (19): _allRenderedTexts, _expectNoMojibake, main, markers, out, container, lastEditLocation, main (+11 more)

### Community 72 - "TallyOutstandingLineSerializer"
Cohesion: 0.10
Nodes (16): TallyAgentOptionSerializer, Meta, TallyLedgerDetailSerializer, Meta, TallyOutstandingLineSerializer, Meta, TallySnapshotSummarySerializer, Meta (+8 more)

### Community 73 - "app/layout.tsx"
Cohesion: 0.24
Nodes (8): jakartha, metadata, RootLayout(), viewport, ServiceWorkerRegister(), AuthProvider(), initializeAuth(), sonner

### Community 74 - "ItemEditMatrixAPITests"
Cohesion: 0.06
Nodes (10): AdminDraftItemLookupTests, CustomerRequirementsAPITestBase, CustomerRequirementsIsolationTests, CustomerRequirementsSuccessTests, get_auth_header(), _image_bytes(), ItemCreateMultipartAPITests, ItemEditMatrixAPITests (+2 more)

### Community 75 - "ItemAssignment.tsx"
Cohesion: 0.08
Nodes (30): QRPrintPage(), QRScanModal(), QRScanModalProps, AssignedItemsPDF(), AssignedItemsPDFProps, PDFVariant, styles, totalStock() (+22 more)

### Community 76 - "data/repositories.dart"
Cohesion: 0.01
Nodes (170): kGentsSizes, kKidsSizes, kSizeRangePieceCount, kSizeRangeToSizes, null, pieceCountFor, singleSizeRangeFor, _settingsTab (+162 more)

### Community 77 - "devDependencies"
Cohesion: 0.11
Nodes (19): devDependencies, eslint, eslint-config-next, jsdom, openapi-typescript, tailwindcss, @tailwindcss/postcss, @testing-library/dom (+11 more)

### Community 78 - "package:flutter_riverpod/flutter_riverpod.dart"
Cohesion: 0.08
Nodes (18): includeAllTab, kDispatchedInList, _listBody, _listRows, main, mockOrdersDashboard, appliedQuery, container (+10 more)

### Community 79 - "tally_customer_administration.dart"
Cohesion: 0.09
Nodes (23): _assign, build, _confirm, _connection, connections, createState, _error, _generation (+15 more)

### Community 80 - "agent_new_screen.dart"
Cohesion: 0.08
Nodes (21): AgentNewScreen, _AgentNewScreenState, _contactCtrl, createState, dispose, _emailCtrl, _emailRegex, _existingUsernames (+13 more)

### Community 81 - "Web Image Utilities"
Cohesion: 0.19
Nodes (15): getCroppedFile(), getFitFile(), hasTransparency(), loadImage(), shrinkCanvas(), toFile(), computeShrinkSize(), JPEG_QUALITY (+7 more)

### Community 82 - "variant_image_source_test.dart"
Cohesion: 0.10
Nodes (12): container, main, pumpEditScreen, container, _imagePickerChannel, main, _mockImagePicker, openChooserFromVariantEditor (+4 more)

### Community 83 - "react"
Cohesion: 0.06
Nodes (94): AdminNewOrderPage(), EditOrderPage(), ItemCategoriesPage(), BrandDetailPage(), NewBrandPage(), SettingsPage(), Tab, EditTransportPage() (+86 more)

### Community 84 - "Web Bulk Import"
Cohesion: 0.15
Nodes (17): BackendError, BulkImportPage(), ColumnDef, COLUMNS, CustomerRow, EditableCell(), emptyRow(), ErrorMap (+9 more)

### Community 85 - "Web Component Config"
Cohesion: 0.11
Nodes (18): aliases, components, hooks, lib, ui, utils, iconLibrary, registries (+10 more)

### Community 86 - "TallyManagementStage2Tests"
Cohesion: 0.15
Nodes (4): auto_link_ledgers(), is_valid_gstin(), normalize_gstin(), TallyManagementStage2Tests

### Community 87 - "Web TypeScript Config"
Cohesion: 0.11
Nodes (18): compilerOptions, allowJs, esModuleInterop, incremental, isolatedModules, jsx, lib, module (+10 more)

### Community 88 - "order_status_packing_test.dart"
Cohesion: 0.08
Nodes (19): base, counter, deriveUsername, username, count, status, unpackedLineCount, container (+11 more)

### Community 89 - "Agent"
Cohesion: 0.05
Nodes (41): GET /admins/ (Show All Admins), PUT /agents/1/ (Update 1 Agent), POST /admins/ (Register Admin), GET /customers/ (Show All Customers), GET /agents/profile/2, GET /admins/1 (Show 1 Admin), GET /agents/ (Get All Agents), PATCH /customers/2/ (Partial Update) (+33 more)

### Community 92 - "Mobile Price Input"
Cohesion: 0.12
Nodes (14): decDigits, formatEditUpdate, hasDot, intDigits, kMaxItemPrice, kMaxPriceDecimalDigits, kMaxPriceIntegerDigits, out (+6 more)

### Community 93 - "Customer Tests"
Cohesion: 0.19
Nodes (3): CustomerCreateNotifyTests, CustomerListAdminTests, get_auth_header()

### Community 94 - "formatters.dart"
Cohesion: 0.09
Nodes (18): activeFilterCount, _apiDate, archiveCountdownLabel, count, date, _displayDate, formatDate, formatDateShort (+10 more)

### Community 95 - "stock_validators.dart"
Cohesion: 0.20
Nodes (8): every, itemOutOfStock, itemPartiallyOutOfStock, out, ranges, result, sizeMap, variantOutOfStock

### Community 97 - "tally/services.py"
Cohesion: 0.05
Nodes (44): TallyBillOutstanding, Meta, TallyCompanyConnection, Meta, TallyCustomerOutstanding, Meta, TallyInvoiceSyncAction, Meta (+36 more)

### Community 98 - "TallyGroupAssignmentSerializer"
Cohesion: 0.16
Nodes (9): TallyGroupAssignmentSerializer, Meta, TallyGroupSerializer, Meta, sync_customers_from_ledgers(), AdminAssignmentView, _agent_can_assign_to_company(), _assignment_input() (+1 more)

### Community 99 - "AgentItemAssignmentQRFlowTests"
Cohesion: 0.17
Nodes (4): AgentDeleteInfoTests, AgentItemAssignmentQRFlowTests, AgentItemAssignNotifyResilienceTests, get_auth_header()

### Community 101 - "order_create_search_screen.dart"
Cohesion: 0.10
Nodes (21): _applyQuery, _backToOrder, _body, build, createState, customerId, _entries, _error (+13 more)

### Community 102 - "StockFlowTallyAgent.Infrastructure.csproj"
Cohesion: 0.07
Nodes (27): net8.0-windows, coverlet.collector (6.0.0), Microsoft.Data.Sqlite (10.0.13), Microsoft.Extensions.DependencyInjection (10.0.13), Microsoft.Extensions.Hosting (10.0.13), Microsoft.Extensions.Logging.Abstractions (10.0.13), Microsoft.Extensions.Logging.Console (10.0.13), Microsoft.NET.Test.Sdk (17.8.0) (+19 more)

### Community 103 - "IReadOnlyList"
Cohesion: 0.05
Nodes (40): ITallyDataSource, LedgerGroup, Depth, ExternalId, Name, ParentExternalId, Path, StockMaster (+32 more)

### Community 105 - "Mobile Perf Utils"
Cohesion: 0.17
Nodes (7): enabled, end, log, Perf, _releaseEnabled, start, _sw

### Community 106 - "Mobile Display Order Utils"
Cohesion: 0.17
Nodes (11): colorNumberLabel, compareItemNamesAsc, compareItemNamesDesc, n, _numRegex, parsed, ta, tb (+3 more)

### Community 107 - "StockFlowTallyAgent.Core.Models"
Cohesion: 0.08
Nodes (9): StockFlowTallyAgent.Tests, StockFlowTallyAgent.Core.Models, StockFlowTallyAgent.Infrastructure.Logging, StockFlowTallyAgent.Core.Interfaces, StockFlowTallyAgent.Infrastructure.Data, StockFlowTallyAgent.Infrastructure.Sync, StockFlowTallyAgent.Infrastructure.Odbc, StockFlowTallyAgent.Infrastructure.Http (+1 more)

### Community 108 - "react"
Cohesion: 0.05
Nodes (75): ForgotPassword(), Status, classifyError(), ERROR_MESSAGES, ErrorType, Login(), ResetPasswordForm(), ResetPasswordPage() (+67 more)

### Community 109 - "tally_data_viewer_screen.dart"
Cohesion: 0.05
Nodes (39): _agents, build, _buildConnectionSelector, _buildGroupsTab, _buildInvoiceSyncTab, _buildLedgersTab, _buildOutstandingTab, _buildOverview (+31 more)

### Community 110 - "Web NPM Scripts"
Cohesion: 0.20
Nodes (10): scripts, build, dev, lint, local, mobile, start, test (+2 more)

### Community 111 - "Verify PIN Tests"
Cohesion: 0.24
Nodes (4): AdminBusinessTests, get_auth_header(), make_admin(), VerifyPinTests

### Community 112 - "BackendHttpError"
Cohesion: 0.25
Nodes (8): BackendHttpError, ContentType, Detail, IsHtml, Message, Operation, ReasonPhrase, StatusCode

### Community 113 - "Mobile Text Symbols"
Cohesion: 0.22
Nodes (8): kArrow, kBullet, kEllipsis, kEmDash, kEnDash, kMiddleDot, kMultiply, kRupee

### Community 114 - "dispatch_invoice_review_screen.dart"
Cohesion: 0.03
Nodes (50): build, StockFlowApp, routerProvider, routeObserver, _approve, build, _busy, createState (+42 more)

### Community 115 - "TallyTestBase"
Cohesion: 0.14
Nodes (10): _normalized_balance(), AuthorizationTests, BalanceNormalizationTests, FinalizeSyncTests, Test Coverage (`backend/apps/tally/tests.py`), 1. Ledger → Customer Mapping, 3. Summary of Delivered Changes, Naming conventions to support (+2 more)

### Community 117 - "measure_test.dart"
Cohesion: 0.13
Nodes (11): _busyCount, deadline, main, navLabel, pump, _pumpUntil, sw, _tabTtc (+3 more)

### Community 118 - "DeviceTokenEndpointTests"
Cohesion: 0.14
Nodes (3): DeviceTokenEndpointTests, get_auth_header(), SendFcmTaskTests

### Community 119 - "analytics_date_range_bar.dart"
Cohesion: 0.11
Nodes (17): _appliedFrom, _appliedTo, _apply, _applying, build, busy, createState, _dateField (+9 more)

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

### Community 125 - "UserControl"
Cohesion: 0.21
Nodes (13): ApiKeyBox, BackendUrlBox, BusinessText, CompanyNameBox, ConnectionStringBox, DsnBox, KeyHintText, StatusText (+5 more)

### Community 127 - "Stock Flow Mobile (Android Admin App)"
Cohesion: 0.25
Nodes (7): 1. Scaffold the Android platform, 2. Android manifest tweaks, 3. Dependencies, 4. Run / build, 5. Verify, Notes / known parity gaps, Stock Flow Mobile (Android Admin App)

### Community 128 - "Item"
Cohesion: 0.05
Nodes (40): PUT /items/2/ (Update 1 order), GET /items/size-ranges/ (Size Range), DELETE /items/1/ (Delete Item), POST /items/ (Register Items), PATCH /items/2/ (Partial Update), PUT /items/2/ (Update 1 item), GET /items/by-qr/ (Fetch With QR), GET /items/ (Show All Items) (+32 more)

### Community 130 - "Web Auth Middleware"
Cohesion: 0.67
Nodes (3): config, isTokenExpired(), proxy()

### Community 131 - "package:flutter_test/flutter_test.dart"
Cohesion: 0.06
Nodes (16): main, _item, main, name, price, type, _wrap, main (+8 more)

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

### Community 142 - "qr_label_screen.dart"
Cohesion: 0.11
Nodes (14): QrLabel, _buildPdf, _category, createState, _error, _fabric, initState, _itemName (+6 more)

### Community 143 - "FakeHandler"
Cohesion: 0.30
Nodes (5): FakeHandler, Calls, LastRequestBody, LastRequestUri, TallyBackendClientTests

### Community 144 - "StockFlow / XL Apparals: Tally-managed customer workflow"
Cohesion: 0.20
Nodes (9): Agent selection and orders, APIs and Admin UI, Classification, import and synchronization, Implementation and modified files, Known limitations and manual verification, Migration safety and rollback, Skills, StockFlow / XL Apparals: Tally-managed customer workflow (+1 more)

### Community 145 - "App.xaml.cs"
Cohesion: 0.22
Nodes (3): StockFlowTallyAgent.Infrastructure, StockFlowTallyAgent.Desktop.Services, Class1

### Community 182 - "ConnectorContextResult"
Cohesion: 0.50
Nodes (4): ConnectorContextResult, BusinessName, Message, Success

### Community 185 - "OutboundInvoice"
Cohesion: 0.05
Nodes (43): InvoiceSyncJobResult, Found, Invoice, InvoiceNumber, JobId, JobType, LedgerName, Message (+35 more)

### Community 186 - "dashboard/views.py"
Cohesion: 0.06
Nodes (8): AdminAnalyticsView, AdminDashboardView, OrderItemSerializer, Meta, OrderSerializer, Meta, PieceCountTests, get_piece_count()

### Community 187 - "TallyAgent"
Cohesion: 0.12
Nodes (5): Command, TallyAgent, Meta, TallyAgentSummarySerializer, Meta

### Community 188 - "TallyCompanyConnection"
Cohesion: 0.26
Nodes (12): TallyAgentAdmin, TallyAgentGroupAssignmentAdmin, TallyBillOutstandingAdmin, TallyCompanyConnectionAdmin, TallyConnectorApiKeyAdmin, TallyCustomerOutstandingAdmin, TallyLedgerAdmin, TallyLedgerGroupAdmin (+4 more)

### Community 189 - "UserControl"
Cohesion: 0.33
Nodes (5): LogsGrid, StatusText, UserControl, TextBlock, DataGrid

### Community 190 - "helpers.dart"
Cohesion: 0.18
Nodes (5): item, main, sizeRow, variant, main

### Community 192 - "notification/tests.py"
Cohesion: 0.07
Nodes (12): DeviceToken, PushSubscription, _get_fcm_app(), send_fcm_to_user(), send_push_to_user(), NotifyDispatchTests, admin_user_ids(), notify_user_safely() (+4 more)

### Community 196 - "widgets_smoke_test.dart"
Cohesion: 0.08
Nodes (10): StockFlowButton, container, main, pumpWizard, step1Field, typeInto, container, main (+2 more)

### Community 200 - "ItemSyncService"
Cohesion: 0.40
Nodes (4): Delta Sync with Checksum Reconcile, ItemStore, ItemSyncData, ItemSyncService

### Community 203 - "TallyConnectorApiKey"
Cohesion: 0.23
Nodes (7): TallyConnectorApiKey, Meta, TallyConnectorKeyCreateSerializer, TallyConnectorKeySerializer, Meta, _admin_connector_key(), AdminConnectorKeyView

### Community 204 - "Customer"
Cohesion: 0.10
Nodes (29): Command, Brand, Customer, _agent_company_ids(), ancestry(), assigned_agents(), assignment_conflicts(), authorized_customers() (+21 more)

### Community 205 - "analytics_trend_test.dart"
Cohesion: 0.08
Nodes (14): _analyticsPayload, container, main, _analyticsPayload, container, _kpiTiles, main, _analyticsPayload (+6 more)

### Community 206 - "TallyStockMasterConfiguration"
Cohesion: 0.21
Nodes (7): TallyStockMasterConfiguration, Meta, TallyStockMasterConfigurationSerializer, Meta, AdminStockMasterConfigurationDetailView, AdminStockMasterConfigurationView, AdminStockMasterVerifyView

### Community 213 - "item_analytics_screen_test.dart"
Cohesion: 0.15
Nodes (10): _analyticsPayload, container, _datePayload, enterText, main, payload, _pickDate, pumpAndSettle (+2 more)

### Community 214 - "ordered_items_test.dart"
Cohesion: 0.18
Nodes (9): container, itemId, lastOrderedLocation, main, pumpAndSettle, pumpItemsRouter, pumpOrderedRouter, pumpWidget (+1 more)

### Community 217 - "pushInit.tsx"
Cohesion: 0.56
Nodes (7): askNotificationPermission(), getOrCreateSubscription(), registerServiceWorker(), urlBase64ToUint8Array(), validateVapidKey(), PushNotificationInit(), initPush()

### Community 220 - "status_maps.dart"
Cohesion: 0.25
Nodes (5): from, OrderStatus, statusBadgeColors, statusBarColor, unknown

### Community 224 - "Route /admin/items"
Cohesion: 0.22
Nodes (8): _confirmDeletePin, _editHeader, _save, _commonStep, _submit, build, build, build

### Community 225 - "scan_beep.dart"
Cohesion: 0.29
Nodes (4): _beepPlayer, _playBeep, playConfirmBeep, playScanBeep

### Community 227 - "TallyTestBase"
Cohesion: 0.11
Nodes (5): AgentRegistrationTests, ControlledTestImportTests, StockMasterConfigurationTests, TallyTestBase, VoucherSyncTests

### Community 228 - "lucide-react"
Cohesion: 0.06
Nodes (37): DisplayOrderField(), DisplayOrderFieldProps, EditVariantRow(), Props, ItemEditPage(), uid(), ASPECTS, CropModal() (+29 more)

### Community 234 - "ConnectorMapResult"
Cohesion: 0.33
Nodes (6): ConnectorMapResult, BusinessName, CompanyName, Identifier, Message, Success

## Knowledge Gaps
- **2456 isolated node(s):** `stock_flow_backend`, `date-fns`, `react-dom`, `sharp`, `web-push` (+2451 more)
  These have ≤1 connection - possible missing edges or undocumented components. (Counts symbols only; 3576 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **80 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `Order` connect `types/order.ts` to `Agent`, `next`, `Mobile Domain Models`?**
  _High betweenness centrality (0.264) - this node is a cross-community bridge._
- **What connects `stock_flow_backend`, `date-fns`, `react-dom` to the rest of the system?**
  _2456 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `orders/views.py` be split into smaller, more focused modules?**
  _Cohesion score 0.038517926162868185 - nodes in this community are weakly interconnected._
- **Why does `Stock Flow Three-Tier Architecture` connect `Mobile Domain Models` to `orders/views.py`, `types/order.ts`?**
  _High betweenness centrality (0.196) - this node is a cross-community bridge._
- **Should `Database Migrations` be split into smaller, more focused modules?**
  _Cohesion score 0.015394165114835505 - nodes in this community are weakly interconnected._
- **Why does `Order` connect `orders/views.py` to `Item`, `Database Migrations`, `OrderEditBusinessScopeTests`, `ItemVariantSize`, `tally/views.py`, `ArchivedItemPurgeTests`, `customers/views.py`, `get_auth_header`, `Mobile Domain Models`, `Draft Order Tests`, `.admin_credentials`, `dashboard/views.py`, `AdminDraftRejectTests`, `TallyCustomerWorkflowTests`, `orders/tests.py`, `ItemEditMatrixAPITests`, `Customer`, `OrderEditFlowTests`, `AnalyticsAgentBreakdownTests`, `Agent`, `Analytics Tests`, `Customer Tests`, `Postgres Row Lock Tests`, `tally/services.py`, `AgentItemAssignmentQRFlowTests`, `SyncAuditTests`, `AdminDraftRetrieveTests`?**
  _High betweenness centrality (0.142) - this node is a cross-community bridge._
- **Should `Mobile Models & Domain Helpers` be split into smaller, more focused modules?**
  _Cohesion score 0.015267175572519083 - nodes in this community are weakly interconnected._