import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/features/tally/tally_accounting_controls.dart';
import 'package:stock_flow_admin/features/tally/tally_invoice_setup_screen.dart';
import 'package:stock_flow_admin/features/tally/tally_stock_master_page.dart';

import 'helpers.dart';

void main() {
  setUp(() async {
    await resetTestInfra();
    seedAdminSession();
    mockGet('/api/tally/overview/', body: {
      'outbound_writes_enabled': false,
      'connections': [
        {
          'id': 41,
          'name': 'Stock_flow',
          'accounting_config': {
            'voucher_type': 'Sales',
            'sales_ledger': 'Trends',
            'voucher_mode': 'INVENTORY',
            'supplier_state': 'Kerala',
            'supplier_state_code': '32',
            'tax_ledgers': <dynamic>[],
          },
        }
      ],
    });
    mockGet('/api/tally/connections/41/accounting-readiness/', query: {
      'preview': 'true'
    }, body: {
      'ready': false,
      'configuration_present': true,
      'accounting_config_valid': false,
      'invoice_ready': null,
      'issues': [
        {
          'severity': 'warning',
          'code': 'voucher_numbering_unverified',
          'message':
              "Voucher type 'Sales' reports 'Default'; this does not establish its actual numbering mode.",
          'action':
              'Inspect the voucher type numbering settings in TallyPrime.',
        },
        {
          'severity': 'warning',
          'code': 'voucher_inventory_capability_unverified',
          'message': 'Inventory capability is unverified.',
          'action': 'Confirm inventory capability in TallyPrime.',
        },
        {
          'severity': 'warning',
          'code': 'tax_ledgers_missing',
          'message': 'No tax ledgers are configured.',
          'action': 'Add GST ledgers when GST applies.',
        },
        {
          'severity': 'warning',
          'code': 'stock_mapping_coverage',
          'message': 'Stock mapping coverage is incomplete.',
          'action': 'Verify stock mappings.',
        },
        {
          'severity': 'error',
          'code': 'sales_ledger_classification_invalid',
          'message': 'Sales ledger Trends is a customer ledger.',
          'action': 'Select a Sales Accounts ledger.',
        },
      ],
    });
    mockGet('/api/tally/voucher-types/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': [
        {
          'id': 7,
          'name': 'Sales',
          'numbering_method': 'Default',
          'is_inventory_voucher': null
        },
        {
          'id': 8,
          'name': 'Gst Sale',
          'numbering_method': 'None',
          'is_inventory_voucher': null
        },
      ],
    });
    mockGet('/api/tally/ledgers/', query: {
      'connection': 41,
      'purpose': 'invoice_setup',
      'page_size': 500,
      'page': 1,
    }, body: {
      'results': [
        {
          'id': 1,
          'name': 'Local Sale',
          'group_path': 'Sales Accounts',
          'is_customer': false
        },
        {
          'id': 2,
          'name': 'Trends',
          'group_path': 'Sundry Debtors',
          'is_customer': true
        },
      ],
    });
    mockGet('/api/tally/indian-states/', body: [
      {'code': '32', 'name': 'Kerala'}
    ]);
    mockGet('/api/tally/connections/41/sales-rules/', body: {
      'rules': <dynamic>[],
      'default_registration_id': null,
      'automatic': false,
      'catalog': <String, dynamic>{},
    });
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': <dynamic>[]
    });
    mockGet('/api/tally/units/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': <dynamic>[]
    });
    mockGet('/api/tally/gst-registrations/', query: {
      'connection': 41,
    }, body: {
      'results': [
        {
          'id': 1,
          'name': 'Kerala Registration',
          'gstin': '32AAAFX2362C1ZP',
          'state': 'Kerala',
          'registration_type': 'Regular',
          'effective_from': '2026-04-01',
          'is_active': true,
        }
      ]
    });
  });

  testWidgets('Company stock mapping renders as a standalone page',
      (tester) async {
    mockGet('/api/tally/stock-master-configurations/', query: {
      'connection': 41,
      'page_size': 100,
    }, body: {
      'results': <dynamic>[]
    });

    await tester.pumpWidget(
      const MaterialApp(home: TallyStockMasterPage(connectionId: 41)),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Stock mapping'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('No stock master configurations'), findsOneWidget);
  });

  testWidgets('Invoice Setup sends only format and stock selections',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/connections/41/sales-rules/', body: {
      'catalog': {'registrations': []},
      'rules': [],
    });
    mockGet('/api/tally/connections/41/mapping-rules/', body: {'rules': []});
    mockGet('/api/tally/connections/41/tax-ledger-rules/', body: {'rules': []});
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': [
        {'id': 9, 'name': 'Invoice Shirt', 'unit': 'pcs'},
      ],
    });
    dioAdapter.onPatch(
      '/api/tally/connections/41/',
      (server) => server.reply(200, {'saved': true}),
      data: const JsonBody({
        'accounting_config': {
          'invoice_representation': 'INVENTORY',
          'invoice_stock_master_id': 9,
          'invoice_stock_catalog_id': null,
        },
      }),
    );
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyInvoiceSetupScreen(), container);
    await tester.pumpAndSettle();
    expect(find.text('General preferences'), findsOneWidget);
    expect(find.text('Sales rules'), findsOneWidget);
    expect(find.text('Invoice & stock mapping'), findsOneWidget);
    expect(find.text('Advanced settings'), findsOneWidget);
    expect(find.text('Diagnostics'), findsNothing);
    expect(find.text('Item Invoice'), findsOneWidget);
    expect(find.text('Default invoice stock item'), findsOneWidget);
    expect(find.text('Sales voucher type'), findsNothing);
    expect(find.text('GST voucher class'), findsNothing);
    expect(find.text('Sales ledger'), findsNothing);
    expect(find.text('Allow Optional GST stock-effect testing'), findsNothing);
    final menu = find.byType(DropdownMenu<(int?, String?)>);
    await tester.ensureVisible(menu);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: menu, matching: find.byType(IconButton)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Invoice Shirt · pcs').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('Invoice setup saved.'), findsOneWidget);

    await tester.tap(find.text('Advanced settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accounting controls'));
    await tester.pumpAndSettle();
    expect(find.text('Invoice setup checks'), findsOneWidget);
    expect(find.text('Invoice Diagnostics'), findsNothing);
  });

  testWidgets('Durably onboarded company shows its saved catalog item',
      (tester) async {
    mockGet('/api/tally/overview/', body: {
      'connections': [
        {
          'id': 41,
          'name': 'Isolated Tally company',
          'hosted_invoice_draft_enabled': false,
          'accounting_config': {
            'invoice_representation': 'INVENTORY',
            'invoice_stock_catalog_id': 'verified-shirt',
          },
        },
      ],
    });
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41, 'page_size': 500,
    }, body: {'results': []});
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41, 'page_size': 500, 'catalog': 'true',
    }, body: {
      'results': [
        {'catalog_only': true, 'external_id': 'verified-shirt', 'name': 'Invoice Shirt'},
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyInvoiceSetupScreen(), container);
    await tester.pumpAndSettle();

    final menu = tester.widget<DropdownMenu<(int?, String?)>>(
      find.byType(DropdownMenu<(int?, String?)>),
    );
    expect(menu.enabled, isTrue);
    expect(menu.initialSelection, (null, 'verified-shirt'));
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save changes')).onPressed,
        isNotNull);
  });

  testWidgets('Verified Item Invoice setup can save explicit stock-effect approval',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/overview/', body: {
      'connections': [
        {
          'id': 41,
          'name': 'Isolated Tally company',
          'installed_optional_preparation': true,
          'hosted_invoice_draft_enabled': true,
          'installed_gst_item_setup': true,
          'optional_stock_effect_approved': false,
          'accounting_config': {
            'invoice_representation': 'INVENTORY',
            'invoice_stock_catalog_id': 'verified-shirt',
            'tally_stock_deduction_allowed': true,
          },
        },
      ],
    });
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41, 'page_size': 500, 'catalog': 'true',
    }, body: {
      'results': [
        {'catalog_only': true, 'external_id': 'verified-shirt', 'name': 'Invoice Shirt'},
      ],
    });
    dioAdapter.onPatch(
      '/api/tally/connections/41/',
      (server) => server.reply(200, {
        'saved': true, 'optional_stock_effect_approved': true,
      }),
      data: const JsonBody({
        'accounting_config': {
          'invoice_representation': 'INVENTORY',
          'invoice_stock_master_id': null,
          'invoice_stock_catalog_id': 'verified-shirt',
          'tally_stock_deduction_allowed': true,
        },
      }),
    );
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const TallyInvoiceSetupScreen(), container);
    await tester.pumpAndSettle();
    final checkbox = find.widgetWithText(
      CheckboxListTile, 'Allow Optional GST stock-effect testing',
    );
    expect(tester.widget<CheckboxListTile>(checkbox).value, isFalse);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('Invoice setup saved.'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(checkbox).value, isTrue);
  });

  testWidgets('shows saved invalid ledger and separates eligible sales ledgers',
      (tester) async {
    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    expect(find.textContaining('Saved sales ledger "Trends" is not eligible'),
        findsOneWidget);
    expect(find.textContaining('32AAAFX2362C1ZP'), findsOneWidget);
    expect(
        find.textContaining(
            'Customer ledgers (not eligible as sales ledgers): Trends'),
        findsOneWidget);

    await tester.tap(find.text('Sales ledger (from imported Tally ledgers)'));
    await tester.pumpAndSettle();
    expect(find.text('Local Sale'), findsOneWidget);
    expect(find.text('Trends'), findsNothing);
  });

  testWidgets('shows actionable accounting readiness diagnostics',
      (tester) async {
    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    expect(find.textContaining('One check needs attention before invoice sync'),
        findsOneWidget);
    expect(find.text('Voucher type and invoice format'), findsOneWidget);
    expect(
        find.text('Confirm inventory capability in TallyPrime.'), findsNothing);
    for (final section in [
      'Voucher type and invoice format',
      'GST and tax ledgers',
      'Stock items and units'
    ]) {
      await tester.ensureVisible(find.text(section).first);
      await tester.tap(find.text(section).first);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('does not establish its actual numbering mode'),
        findsOneWidget);
    expect(find.text('Confirm inventory capability in TallyPrime.'),
        findsOneWidget);
    expect(find.text('Add GST ledgers when GST applies.'), findsOneWidget);
    expect(find.text('Verify stock mappings.'), findsOneWidget);
  });

  testWidgets('None numbering requires current voucher-type confirmation',
      (tester) async {
    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    final field = find.text('Voucher type (from imported Tally masters)');
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Gst Sale · numbering None').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('XML reports None. Confirm Automatic'),
        findsOneWidget);
    expect(find.text('I verified automatic numbering in TallyPrime'),
        findsNothing);
  });

  testWidgets(
      'isolated draft keeps sending controls held and reports readiness failures',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/overview/', body: {
      'outbound_writes_enabled': false,
      'connections': [
        {
          'id': 41,
          'name': 'Qualification',
          'installed_optional_preparation': true,
          'hosted_invoice_draft_enabled': true,
        }
      ],
    });
    mockGet('/api/tally/connections/41/accounting-readiness/',
        query: {'preview': 'true'},
        status: 503,
        body: {'detail': 'Setup service unavailable.'});
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();
    expect(find.text('Save invoice setup'), findsOneWidget);
    expect(find.text('Setup service unavailable.'), findsOneWidget);
    expect(find.text('Auto-configure'), findsNothing);
    expect(find.text('Check test authorization'), findsNothing);
    expect(find.text('Accounting setup checks passed.'), findsNothing);
    expect(find.byType(ExpansionTile), findsNothing);
  });

  testWidgets('shows a matched test invoice while sending stays held',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/overview/', body: {
      'connections': [
        {
          'id': 41,
          'name': 'Qualification',
          'installed_optional_preparation': true,
          'hosted_invoice_draft_enabled': true,
        }
      ],
    });
    mockGet('/api/tally/connections/41/accounting-readiness/', query: {
      'preview': 'true'
    }, body: {
      'ready': false,
      'optional_sales_setup': {
        'manual_send_configured': false,
        'test_reference': {'date': '2026-11-01', 'voucher_class': '5%'},
      },
      'issues': [
        {
          'code': 'connector_invoice_execution_held',
          'severity': 'error',
          'invoice_blocking': true,
          'message':
              'Sending to Tally is unavailable with this read-only connector.',
        }
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();
    expect(find.text('Saved setup matches a verified test invoice.'),
        findsOneWidget);
    expect(find.text('Class 5% on 1 November 2026'), findsOneWidget);
    expect(find.text('DRAFT'), findsOneWidget);
    expect(find.text('Saved setup is ready for manual Optional invoices.'),
        findsNothing);
    await tester.ensureVisible(find.text('Company and policies'));
    await tester.tap(find.text('Company and policies'));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Sending to Tally is unavailable with this read-only connector.'),
        findsOneWidget);
  });

  // ===== NEW TESTS FOR tally_stock_deduction_allowed =====

  testWidgets('hosted draft can select an item from the Tally catalog',
      (tester) async {
    useTallSurface(tester);
    mockGet('/api/tally/overview/', body: {
      'connections': [
        {
          'id': 41,
          'name': 'Qualification',
          'installed_optional_preparation': true,
          'hosted_invoice_draft_enabled': true,
        },
      ],
    });
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41,
      'page_size': 500,
      'catalog': 'true',
    }, body: {
      'results': [
        {
          'external_id': 'tally-shirt',
          'name': 'Finished Shirts',
          'unit': 'pcs',
          'catalog_only': true
        },
      ],
    });
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();
    final menu = find.byType(DropdownMenu<String>);
    expect(
        tester
            .widget<DropdownMenu<String>>(menu)
            .dropdownMenuEntries
            .single
            .value,
        'tally-shirt');
    await tester
        .tap(find.descendant(of: menu, matching: find.byType(IconButton)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finished Shirts · pcs').last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownMenu<String>>(menu).initialSelection,
        'tally-shirt');
    expect(find.text('Invoice format'), findsOneWidget);
    expect(find.text('Clear stock item'), findsOneWidget);
  });

  testWidgets(
      'tally_stock_deduction_allowed checkbox visible in INVENTORY mode',
      (tester) async {
    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    // Default representation is INVENTORY (from accounting_config.voucher_mode)
    // Checkbox should be visible
    expect(find.text('Allow Tally stock deduction'), findsOneWidget);
    expect(
        find.text(
            'A posted inventory invoice can reduce Tally stock below zero.'),
        findsOneWidget);

    // Verify it's a CheckboxListTile
    final checkbox = find.byType(CheckboxListTile).first;
    expect(tester.widget<CheckboxListTile>(checkbox).value, false);
    expect(tester.widget<CheckboxListTile>(checkbox).onChanged, isNotNull);
  });

  testWidgets(
      'tally_stock_deduction_allowed checkbox hidden in ACCOUNTING mode',
      (tester) async {
    // Mock with ACCOUNTING representation - override the setUp mock
    mockGet('/api/tally/overview/', body: {
      'outbound_writes_enabled': false,
      'connections': [
        {
          'id': 41,
          'name': 'Stock_flow',
          'accounting_config': {
            'voucher_type': 'Sales',
            'sales_ledger': 'Local Sale',
            'voucher_mode': 'ACCOUNTING',
            'supplier_state': 'Kerala',
            'supplier_state_code': '32',
            'tax_ledgers': <dynamic>[],
          },
        }
      ],
    });

    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    // In ACCOUNTING mode, checkbox should NOT be visible
    expect(find.text('Allow Tally stock deduction'), findsNothing);
  });

  testWidgets('tally_stock_deduction_allowed loads true from saved config',
      (tester) async {
    // Mock with tally_stock_deduction_allowed = true in config
    mockGet('/api/tally/overview/', body: {
      'outbound_writes_enabled': false,
      'connections': [
        {
          'id': 41,
          'name': 'Stock_flow',
          'accounting_config': {
            'voucher_type': 'Sales',
            'sales_ledger': 'Local Sale',
            'voucher_mode': 'INVENTORY',
            'supplier_state': 'Kerala',
            'supplier_state_code': '32',
            'tax_ledgers': <dynamic>[],
            'tally_stock_deduction_allowed': true,
          },
        }
      ],
    });

    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    // Checkbox should be checked (true)
    final checkbox = find.byType(CheckboxListTile).first;
    expect(tester.widget<CheckboxListTile>(checkbox).value, true);
  });

  testWidgets('tally_stock_deduction_allowed saves and reloads correctly',
      (tester) async {
    // Mock save response
    mockPatch('/api/tally/connections/41/', body: {
      'invoice_representation': 'INVENTORY',
      'voucher_mode': 'INVENTORY',
      'voucher_type_id': 7,
      'voucher_type': 'Sales',
      'sales_ledger_id': 1,
      'sales_ledger': 'Local Sale',
      'unit_id': null,
      'unit': '',
      'party_ledger_required': true,
      'supplier_state': 'Kerala',
      'supplier_state_code': '32',
      'supplier_gstin': '',
      'voucher_numbering_verified': false,
      'tally_stock_deduction_allowed': true,
      'tax_ledgers': <dynamic>[],
      'blocking': <dynamic>[],
    });

    // Mock reload response with tally_stock_deduction_allowed = true
    void mockReload() => mockGet('/api/tally/overview/', body: {
          'outbound_writes_enabled': false,
          'connections': [
            {
              'id': 41,
              'name': 'Stock_flow',
              'accounting_config': {
                'voucher_type': 'Sales',
                'sales_ledger': 'Local Sale',
                'voucher_mode': 'INVENTORY',
                'supplier_state': 'Kerala',
                'supplier_state_code': '32',
                'tax_ledgers': <dynamic>[],
                'tally_stock_deduction_allowed': true,
              },
            }
          ],
        });

    // Mock lookups for reload
    mockGet('/api/tally/voucher-types/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': [
        {
          'id': 7,
          'name': 'Sales',
          'numbering_method': 'Default',
          'is_inventory_voucher': null
        },
        {
          'id': 8,
          'name': 'Gst Sale',
          'numbering_method': 'None',
          'is_inventory_voucher': null
        },
      ],
    });
    mockGet('/api/tally/ledgers/', query: {
      'connection': 41,
      'purpose': 'invoice_setup',
      'page_size': 500,
      'page': 1,
    }, body: {
      'results': [
        {
          'id': 1,
          'name': 'Local Sale',
          'group_path': 'Sales Accounts',
          'is_customer': false
        },
        {
          'id': 2,
          'name': 'Trends',
          'group_path': 'Sundry Debtors',
          'is_customer': true
        },
      ],
    });
    mockGet('/api/tally/indian-states/', body: [
      {'code': '32', 'name': 'Kerala'}
    ]);
    mockGet('/api/tally/stock-masters/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': <dynamic>[]
    });
    mockGet('/api/tally/units/', query: {
      'connection': 41,
      'page_size': 500,
    }, body: {
      'results': <dynamic>[]
    });
    mockGet('/api/tally/gst-registrations/', query: {
      'connection': 41
    }, body: {
      'results': [
        {
          'id': 1,
          'name': 'Kerala Registration',
          'gstin': '32AAAFX2362C1ZP',
          'state': 'Kerala',
          'registration_type': 'Regular',
          'effective_from': '2026-04-01',
          'is_active': true
        }
      ]
    });
    mockGet('/api/tally/connections/41/accounting-readiness/', query: {
      'preview': 'true'
    }, body: {
      'ready': false,
      'configuration_present': true,
      'accounting_config_valid': false,
      'invoice_ready': null,
      'issues': []
    });

    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    // Find the checkbox via the Checkbox widget inside CheckboxListTile
    final checkbox = find.byType(Checkbox).last;
    expect(checkbox, findsOneWidget);

    // Verify initial state is false
    expect(tester.widget<Checkbox>(checkbox).value, false);

    // Toggle checkbox to true by tapping the Checkbox directly
    await tester.tap(checkbox);
    await tester.pumpAndSettle();

    // Verify it's checked
    expect(tester.widget<Checkbox>(checkbox).value, true);

    mockReload();
    final save = find.text('Save invoice setup');
    await tester.scrollUntilVisible(save, 360,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(save);
    await tester.pumpAndSettle();

    // Wait for reload to complete
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pumpAndSettle();

    // After reload, checkbox should still be true
    final checkboxAfterReload = find.byType(Checkbox).last;
    expect(checkboxAfterReload, findsOneWidget);
    expect(tester.widget<Checkbox>(checkboxAfterReload).value, true);
  });

  testWidgets('tally_stock_deduction_allowed checkbox toggles correctly',
      (tester) async {
    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    final checkbox = find.byType(CheckboxListTile).first;

    // Initially false
    expect(tester.widget<CheckboxListTile>(checkbox).value, false);

    // Tap to toggle on
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(checkbox).value, true);

    // Tap to toggle off
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(checkbox).value, false);
  });

  testWidgets(
      'tally_stock_deduction_allowed persists when switching connections',
      (tester) async {
    // Mock overview with two connections
    mockGet('/api/tally/overview/', body: {
      'outbound_writes_enabled': false,
      'connections': [
        {
          'id': 41,
          'name': 'Stock_flow',
          'accounting_config': {
            'voucher_type': 'Sales',
            'sales_ledger': 'Local Sale',
            'voucher_mode': 'INVENTORY',
            'supplier_state': 'Kerala',
            'supplier_state_code': '32',
            'tax_ledgers': <dynamic>[],
            'tally_stock_deduction_allowed': true,
          },
        },
        {
          'id': 42,
          'name': 'Test_Company',
          'accounting_config': {
            'voucher_type': 'Sales',
            'sales_ledger': 'Local Sale',
            'voucher_mode': 'INVENTORY',
            'supplier_state': 'Kerala',
            'supplier_state_code': '32',
            'tax_ledgers': <dynamic>[],
            'tally_stock_deduction_allowed': false,
          },
        }
      ],
    });

    // Mock readiness for both connections
    mockGet('/api/tally/connections/41/accounting-readiness/', query: {
      'preview': 'true'
    }, body: {
      'ready': false,
      'configuration_present': true,
      'accounting_config_valid': false,
      'invoice_ready': null,
      'issues': []
    });
    mockGet('/api/tally/connections/42/accounting-readiness/', query: {
      'preview': 'true'
    }, body: {
      'ready': false,
      'configuration_present': true,
      'accounting_config_valid': false,
      'invoice_ready': null,
      'issues': []
    });

    // Mock lookups for both connections
    mockGet('/api/tally/voucher-types/', query: {
      'connection': 41,
      'page_size': 500
    }, body: {
      'results': [
        {
          'id': 7,
          'name': 'Sales',
          'numbering_method': 'Default',
          'is_inventory_voucher': null
        }
      ]
    });
    mockGet('/api/tally/voucher-types/', query: {
      'connection': 42,
      'page_size': 500
    }, body: {
      'results': [
        {
          'id': 7,
          'name': 'Sales',
          'numbering_method': 'Default',
          'is_inventory_voucher': null
        }
      ]
    });
    mockGet('/api/tally/ledgers/', query: {
      'connection': 41,
      'purpose': 'invoice_setup',
      'page_size': 500,
      'page': 1
    }, body: {
      'results': [
        {
          'id': 1,
          'name': 'Local Sale',
          'group_path': 'Sales Accounts',
          'is_customer': false
        }
      ]
    });
    mockGet('/api/tally/ledgers/', query: {
      'connection': 42,
      'purpose': 'invoice_setup',
      'page_size': 500,
      'page': 1
    }, body: {
      'results': [
        {
          'id': 1,
          'name': 'Local Sale',
          'group_path': 'Sales Accounts',
          'is_customer': false
        }
      ]
    });
    mockGet('/api/tally/indian-states/', body: [
      {'code': '32', 'name': 'Kerala'}
    ]);
    mockGet('/api/tally/stock-masters/',
        query: {'connection': 41, 'page_size': 500},
        body: {'results': <dynamic>[]});
    mockGet('/api/tally/stock-masters/',
        query: {'connection': 42, 'page_size': 500},
        body: {'results': <dynamic>[]});
    mockGet('/api/tally/units/',
        query: {'connection': 41, 'page_size': 500},
        body: {'results': <dynamic>[]});
    mockGet('/api/tally/units/',
        query: {'connection': 42, 'page_size': 500},
        body: {'results': <dynamic>[]});
    mockGet('/api/tally/gst-registrations/',
        query: {'connection': 41}, body: {'results': []});
    mockGet('/api/tally/gst-registrations/',
        query: {'connection': 42}, body: {'results': []});

    useTallSurface(tester);
    final container = makeTestContainer();
    addTearDown(container.dispose);
    await pumpScreen(
        tester, const Scaffold(body: TallyAccountingControls()), container);
    await tester.pumpAndSettle();

    // First connection (41) should have checkbox = true
    var checkbox = find.byType(CheckboxListTile).first;
    expect(tester.widget<CheckboxListTile>(checkbox).value, true);

    // Switch to connection 42
    await tester.tap(find.text('Stock_flow'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test_Company'));
    await tester.pumpAndSettle();

    // Should now show false
    checkbox = find.byType(CheckboxListTile).first;
    expect(tester.widget<CheckboxListTile>(checkbox).value, false);
  });
}
