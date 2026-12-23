import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubi_health_lt/ema_controller.dart';
import 'package:ubi_health_lt/main.dart';

import 'ema_controller_test.dart';

void main() {
  testWidgets('check-in validates Other and saves the response', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      clock: () => DateTime(2026, 8, 31, 9),
    );
    await tester.pumpWidget(MyApp(controller: controller));
    await tester.pumpAndSettle();

    expect(
      find.text('Notice the moment.\nUnderstand your day.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Check In Now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other'));
    await tester.pump();
    await tester.ensureVisible(find.text('Save Response'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Response'));
    await tester.pump();
    expect(
      find.text('Describe what you are doing before saving.'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), 'Playing guitar');
    await tester.ensureVisible(find.text('Save Response'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Response'));
    await tester.pumpAndSettle();

    expect(controller.entries.single.label, 'Playing guitar');
    expect(tester.takeException(), isNull);
    controller.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('required times are locked while personal controls remain', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      clock: () => DateTime(2026, 8, 31, 9),
    );
    await tester.pumpWidget(MyApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Schedule'));
    await tester.pumpAndSettle();
    expect(find.text('Study-Managed Schedule'), findsOneWidget);
    expect(find.text('LOCKED FOR PARTICIPANTS'), findsOneWidget);
    expect(find.text('08:00'), findsOneWidget);
    expect(find.text('13:00'), findsOneWidget);
    expect(find.text('19:00'), findsOneWidget);
    expect(find.text('Add Prompt Time'), findsNothing);
    expect(find.text('Add Personal Reminder'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byType(Switch), findsOneWidget);

    controller.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('participant can add an activity for an earlier time', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      clock: () => DateTime(2026, 11, 4, 9),
    );
    await tester.pumpWidget(MyApp(controller: controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add Past Activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('What were you doing then?'), findsOneWidget);
    expect(find.textContaining('11/4 at 08:00'), findsOneWidget);
    await tester.ensureVisible(find.text('Walking'));
    await tester.tap(find.text('Walking'));
    await tester.pump();
    await tester.ensureVisible(find.text('Save Response'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Response'));
    await tester.pumpAndSettle();

    expect(controller.entries.single.source, 'self_report');
    expect(controller.entries.single.activityAt, DateTime(2026, 11, 4, 8));
    controller.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'sensor demo creates a confidence-selected multi-question survey',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      final controller = EmaController(
        store: MemoryStore(),
        notifications: FakeNotifications(),
        protocolRepository: FakeProtocolRepository(),
        clock: () => DateTime(2026, 10, 16, 20),
      );
      await tester.pumpWidget(MyApp(controller: controller));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Schedule'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Try AI Sensor Survey'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Try AI Sensor Survey'));
      await tester.pumpAndSettle();

      expect(find.text('AI DEMO · QUESTION 1/5'), findsOneWidget);
      expect(
        find.text('Did eating a meal or snack happen around 08:10?'),
        findsOneWidget,
      );
      expect(find.textContaining('58%'), findsNothing);
      await tester.tap(find.text('No'));
      await tester.pump();
      expect(find.text('About what time did it start?'), findsNothing);
      await tester.ensureVisible(find.text('Save Confirmation'));
      await tester.tap(find.text('Save Confirmation'));
      await tester.pumpAndSettle();

      expect(controller.sensorConfirmations, hasLength(1));
      expect(controller.sensorConfirmations.single.demo, isTrue);
      expect(controller.sensorConfirmations.single.reportedActivityAt, isNull);
      expect(find.text('AI DEMO · QUESTION 2/5'), findsOneWidget);
      expect(
        find.text('Did bathing or showering happen around 10:35?'),
        findsOneWidget,
      );

      final remainingQuestions = [
        'Did bathing or showering happen around 10:35?',
        'Did eating a meal or snack happen around 12:45?',
        'Did lying on the sofa happen around 15:20?',
        'Did eating a meal or snack happen around 19:10?',
      ];
      for (var index = 0; index < remainingQuestions.length; index++) {
        final questionNumber = index + 2;
        expect(
          find.text('AI DEMO · QUESTION $questionNumber/5'),
          findsOneWidget,
        );
        expect(find.text(remainingQuestions[index]), findsOneWidget);
        await tester.tap(find.text('No'));
        await tester.pump();
        await tester.ensureVisible(find.text('Save Confirmation'));
        await tester.tap(find.text('Save Confirmation'));
        await tester.pumpAndSettle();
      }

      expect(controller.sensorConfirmations, hasLength(5));
      expect(
        controller.sensorConfirmations.where(
          (item) => item.activityCode == 'eating',
        ),
        hasLength(3),
      );
      expect(find.byType(SensorConfirmationDialog), findsNothing);
      await tester.tap(find.text('Responses'));
      await tester.pumpAndSettle();
      expect(find.text('Sensor Confirmation History'), findsOneWidget);
      expect(find.text('5 sensor responses'), findsOneWidget);
      expect(find.text('DEMO · LOCAL ONLY'), findsNWidgets(5));
      expect(find.text('Sensor Model Decision Audit'), findsOneWidget);
      expect(find.text('9 model events'), findsOneWidget);
      expect(find.text('NOT ASKED · BELOW BAND'), findsOneWidget);
      expect(find.text('NOT ASKED · ABOVE BAND'), findsOneWidget);
      expect(find.text('NOT ASKED · DAILY CAP'), findsNWidgets(2));
      expect(find.textContaining('Model confidence 58%'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
