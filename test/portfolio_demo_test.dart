import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubi_health_lt/demo_main.dart';
import 'package:ubi_health_lt/demo_repositories.dart';
import 'package:ubi_health_lt/directed_survey.dart';

void main() {
  test(
    'event predicates produce different assignments and save responses',
    () async {
      final workspace = DemoWorkspace();
      final researcher = DemoResearcherRepository(workspace);
      await researcher.seed();
      final a = DemoParticipantRepository(
        workspace,
        DemoWorkspace.participantA,
      );
      final b = DemoParticipantRepository(
        workspace,
        DemoWorkspace.participantB,
      );
      final assignmentA = (await a.watchAssignments().first).single;
      final assignmentB = (await b.watchAssignments().first).single;
      expect(assignmentA.questions.map((q) => q.activityCode), [
        'kitchen_use',
        'morning_mood',
      ]);
      expect(assignmentB.questions.map((q) => q.activityCode), [
        'eating',
        'morning_mood',
      ]);
      await a.submit(
        assignment: assignmentA,
        startedAt: DateTime.now(),
        answers: [
          for (final q in assignmentA.questions)
            DirectedSurveyAnswer(
              questionId: q.id,
              variableName: q.variableName,
              responseType: q.responseType,
              occurred: q.responseType == 'yes_no_time' ? false : null,
              reportedTimes: const [],
              text: q.responseType == 'short_text' ? 'Rested' : null,
            ),
        ],
      );
      expect((await a.watchAssignments().first).single.status, 'completed');
      expect((await b.watchAssignments().first).single.status, 'pending');
      await workspace.dispose();
    },
  );

  testWidgets('open both real UI views without Firebase configuration', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final workspace = DemoWorkspace();
    final portal = DemoResearcherRepository(workspace);
    await portal.seed();
    await tester.pumpWidget(
      PortfolioDemo(workspace: workspace, portal: portal),
    );
    await tester.pumpAndSettle();
    expect(find.text('Daily Activity Demo'), findsWidgets);
    await tester.tap(find.text('ADL Questions'));
    await tester.pumpAndSettle();
    expect(find.text('New Question'), findsOneWidget);
    await tester.tap(find.text('Participant A'));
    await tester.pumpAndSettle();
    expect(find.text('Assigned Surveys'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
