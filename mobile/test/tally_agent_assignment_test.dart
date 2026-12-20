import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stock_flow_admin/core/api/api_client.dart';
import 'package:stock_flow_admin/features/tally/tally_agent_assignment_screen.dart';

import 'helpers.dart';

const _parent = {
  'id': 10,
  'external_id': 'debtors',
  'name': 'Sundry Debtors',
  'path': 'Sundry Debtors',
  'customer_count': 0,
};
const _child = {
  'id': 20,
  'external_id': 'retail',
  'name': 'Retail',
  'parent_external_id': 'debtors',
  'path': 'Sundry Debtors / Retail',
  'customer_count': 2,
};

void main() {
  testWidgets(
      'groups show nested customers and an acknowledged assignment updates the tabs',
      (tester) async {
    await resetTestInfra();
    useTallSurface(tester);
    final posts = <RequestOptions>[];
    final reads = <int>[];
    Map<String, dynamic>? assignment;
    ApiClient.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (request, handler) {
      Object response;
      switch (request.path) {
        case '/api/tally/connections/':
          response = [
            {'id': 1, 'name': 'Test Company'}
          ];
        case '/api/tally/groups/':
          final page = request.queryParameters['page'] as int;
          reads.add(page);
          response = {
            'count': 2,
            'next': page == 1 ? 2 : null,
            'results': [
              if (page == 1)
                _parent
              else
                {
                  ..._child,
                  'assigned_agents': [if (assignment != null) assignment]
                },
            ],
          };
        case '/api/tally/groups/20/':
          response = {
            ..._child,
            'assignments': [if (assignment != null) assignment]
          };
        case '/api/tally/agents/':
          response = [
            {'id': 17, 'display_name': 'Reema', 'is_active': true},
            {'id': 18, 'display_name': 'Former agent', 'is_active': false},
            for (var id = 30; id < 46; id++)
              {'id': id, 'display_name': 'Test agent $id', 'is_active': true},
          ];
        case '/api/tally/assignments/':
          posts.add(request);
          assignment = {'id': 50, 'agent': 17, 'agent_display_name': 'Reema'};
          response = assignment!;
        default:
          handler.next(request);
          return;
      }
      handler.resolve(
          Response(requestOptions: request, data: response, statusCode: 200));
    }));
    await tester
        .pumpWidget(const MaterialApp(home: TallyAgentAssignmentScreen()));
    await tester.pumpAndSettle();

    expect(find.text('2 customers including subgroups'), findsOneWidget);
    expect(find.text('Unassigned 2'), findsOneWidget);
    expect(reads, [1, 2]);
    final retail =
        find.ancestor(of: find.text('Retail'), matching: find.byType(ListTile));
    await tester
        .tap(find.descendant(of: retail, matching: find.text('Assign')));
    await tester.pumpAndSettle();
    expect(find.text('Former agent'), findsNothing);
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Save assignment'))
            .onPressed,
        isNull);
    await tester.tap(find.text('Reema'));
    await tester.pumpAndSettle();
    final nestedOption = find.text('Include nested groups').hitTestable();
    expect(nestedOption, findsOneWidget);
    await tester.tap(nestedOption);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();

    expect(
        posts.single.data, {'agent': 17, 'group': 20, 'include_nested': false});
    expect(reads, [1, 2, 1, 2]);
    expect(find.text('Assigned 1'), findsOneWidget);
    await tester.tap(find.text('Assigned 1'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'reema');
    await tester.pumpAndSettle();
    expect(find.text('Retail'), findsOneWidget);
    expect(find.text('Manage'), findsOneWidget);
    expect(find.text('Assign'), findsNothing);
  });

  testWidgets(
      'assignment conflicts explain the overlapping group and a workspace change blocks saving',
      (tester) async {
    await resetTestInfra();
    useTallSurface(tester);
    ApiClient.setWorkspace('8:dataset:12@1');
    var saves = 0;
    ApiClient.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path == '/api/tally/assignments/') {
        saves++;
        expect(request.headers['X-StockFlow-Workspace'], '8:dataset:12@1');
        final response =
            Response(requestOptions: request, statusCode: 409, data: {
          'detail': 'Overlapping assignment. Resolve conflicts explicitly.',
          'conflicts': [
            {'group': 10, 'agent': 18, 'assignment': 72}
          ],
        });
        handler.reject(DioException(
          requestOptions: request,
          response: response,
          type: DioExceptionType.badResponse,
        ));
        return;
      }
      final data = switch (request.path) {
        '/api/tally/connections/' => [
            {'id': 1, 'name': 'Test Company'}
          ],
        '/api/tally/groups/' => {
            'results': [_parent, _child],
            'next': null
          },
        '/api/tally/groups/20/' => {..._child, 'assignments': []},
        '/api/tally/agents/' => [
            {'id': 17, 'display_name': 'Reema'}
          ],
        _ => null,
      };
      if (data == null) {
        handler.next(request);
      } else {
        handler.resolve(
            Response(requestOptions: request, data: data, statusCode: 200));
      }
    }));
    await tester
        .pumpWidget(const MaterialApp(home: TallyAgentAssignmentScreen()));
    await tester.pumpAndSettle();
    final retail =
        find.ancestor(of: find.text('Retail'), matching: find.byType(ListTile));
    await tester
        .tap(find.descendant(of: retail, matching: find.text('Assign')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reema'));
    await tester.pump();
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Assignment overlaps Sundry Debtors'),
        findsOneWidget);
    expect(find.text('Save assignment'), findsOneWidget);
    ApiClient.setWorkspace('8:dataset:13@2');
    await tester.pumpAndSettle();
    expect(find.textContaining('The active workspace changed'), findsOneWidget);
    expect(find.text('Reema'), findsNothing);
    expect(find.text('Save assignment'), findsNothing);
    expect(saves, 1);
  });
}
