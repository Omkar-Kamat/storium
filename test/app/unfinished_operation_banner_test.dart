import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_shell.dart';
import 'package:storage_keeper/app/shell/unfinished_operation_banner.dart';
import 'package:storage_keeper/core/services/operation_journal_service.dart';
import 'package:storage_keeper/core/services/operation_recovery_models.dart';

class _FakeOperationJournalService implements OperationJournalService {
  _FakeOperationJournalService({
    this.unfinished = const <UnfinishedOperationSummary>[],
  });

  final List<UnfinishedOperationSummary> unfinished;
  String? rolledBackId;
  String? discardedId;

  @override
  Future<List<UnfinishedOperationSummary>> detectUnfinishedOperations() async =>
      unfinished;

  @override
  Future<void> discardOperation(String operationId) async {
    discardedId = operationId;
  }

  @override
  Future<LongOperationRecord?> getRecord(String id) async => null;

  @override
  Future<List<LongOperationRecord>> listRecords() async =>
      const <LongOperationRecord>[];

  @override
  Future<void> pruneFinished({int keepRecent = 20}) async {}

  @override
  Future<OperationRollbackResult> rollbackOperation(String operationId) async {
    rolledBackId = operationId;
    return const OperationRollbackResult(revertedCount: 4);
  }

  @override
  Future<void> saveRecord(LongOperationRecord record) async {}
}

void main() {
  testWidgets('UnfinishedOperationBanner renders Resume and Roll back buttons', (
    tester,
  ) async {
    var resumed = false;
    var rolledBack = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnfinishedOperationBanner(
            operations: const <UnfinishedOperationSummary>[
              UnfinishedOperationSummary(
                id: 'op_1',
                kind: LongOperationKind.batchMove,
                title: 'Moving 10 files to Finance',
                description: 'Interrupted — 4 of 10 items completed.',
                canResume: true,
                canRollBack: true,
                completedCount: 4,
                totalCount: 10,
              ),
            ],
            onResume: (_) async => resumed = true,
            onRollback: (_) async => rolledBack = true,
            onDiscard: (_) async {},
            onDismiss: () {},
          ),
        ),
      ),
    );

    expect(find.text('Moving 10 files to Finance'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    expect(find.text('Roll back'), findsOneWidget);

    await tester.tap(find.text('Resume'));
    await tester.pump();
    expect(resumed, isTrue);

    await tester.tap(find.text('Roll back'));
    await tester.pump();
    expect(rolledBack, isTrue);
  });

  testWidgets('AppShell detects unfinished operation on start and rolls back', (
    tester,
  ) async {
    final journal = _FakeOperationJournalService(
      unfinished: const <UnfinishedOperationSummary>[
        UnfinishedOperationSummary(
          id: 'op_crash',
          kind: LongOperationKind.batchMove,
          title: 'Moving 8 files to Photos',
          description: 'Interrupted — 4 of 8 items completed.',
          canResume: true,
          canRollBack: true,
          completedCount: 4,
          totalCount: 8,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppShell(
          operationJournalService: journal,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Moving 8 files to Photos'), findsOneWidget);
    expect(find.text('Roll back'), findsOneWidget);

    await tester.tap(find.text('Roll back'));
    await tester.pumpAndSettle();

    expect(journal.rolledBackId, 'op_crash');
    expect(
      find.text('Rolled back 4 items using the action log.'),
      findsOneWidget,
    );
  });
}
