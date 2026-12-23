import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubi_health_lt/adl_question_editor.dart';
import 'package:ubi_health_lt/adl_question_template.dart';
import 'package:ubi_health_lt/research_portal_models.dart';

void main() {
  testWidgets('researcher can build a sensor question with a custom phrase', (
    tester,
  ) async {
    AdlQuestionDraft? draft;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: TextButton(
                onPressed: () async {
                  draft = await showDialog<AdlQuestionDraft>(
                    context: context,
                    builder: (_) => const AdlQuestionEditor(),
                  );
                },
                child: const Text('Open'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Variable name'), findsNothing);
    expect(find.text('Activity code'), findsNothing);
    expect(find.text('Use the kitchen'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Topic'), 'Eating');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sensor event').last);
    await tester.pumpAndSettle();
    expect(find.text('Reports'), findsNothing);
    expect(find.text('Response type'), findsNothing);
    expect(find.text('Ask whether they'), findsOneWidget);
    expect(find.text('is triggered.'), findsOneWidget);
    expect(
      tester.getCenter(find.text('Use the kitchen')).dy,
      closeTo(tester.getCenter(find.text('Ask whether they')).dy, 1),
    );
    await tester.tap(find.text('Use the kitchen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Activity phrase (e.g. walk the dog)'),
      'eat a snack',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(draft?.topic, 'Eating');
    expect(
      draft?.prompt,
      'Did you eat a snack today? If yes, about what time?',
    );
    expect(draft?.template?.kind, AdlQuestionKind.sensor);
    expect(draft?.template?.sensorEvent, 'motion_detected');
    expect(draft?.responseType, 'yes_no_time');
  });

  testWidgets('model and fixed-time sentences wrap on a narrow screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AdlQuestionEditor())),
    );

    final questionType = find.byType(DropdownButtonFormField<String>);
    await tester.tap(questionType);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Model confidence').last);
    await tester.pumpAndSettle();
    expect(find.text('ADL algorithm (demo)'), findsOneWidget);
    expect(find.text('with confidence below'), findsOneWidget);
    expect(find.text('80%'), findsOneWidget);

    await tester.tap(questionType);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fixed time').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('08:00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('17:00'));
    await tester.pumpAndSettle();
    expect(find.text('How did you feel at 17:00 today?'), findsOneWidget);
    expect(find.text('Response type'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('template metadata matches the selected PIR independently of topic', () {
    const sensor = AdlQuestionTemplate(
      kind: AdlQuestionKind.sensor,
      phrase: 'eat dinner',
      sensorTopic: 'zigbee2mqtt/kitchen_motion_01',
      sensorEvent: 'motion_detected',
    );
    final event = <String, dynamic>{
      'source': 'real_zigbee_pir',
      'mqtt_topic': sensor.sensorTopic,
      'raw_payload': {'occupancy': true},
    };
    final saved = AdlQuestionTemplate.fromMap(sensor.toMap())!;
    expect(saved.includesFor([event]), isTrue);
    expect(
      saved.includesFor([
        {...event, 'mqtt_topic': 'zigbee2mqtt/other'},
      ]),
      isFalse,
    );
    expect(
      saved.includesFor([
        {
          ...event,
          'raw_payload': {'occupancy': false},
        },
      ]),
      isFalse,
    );
    expect(saved.includesFor([]), isFalse);
  });

  test(
    'confidence threshold only matches the configured prediction and model',
    () {
      const model = AdlQuestionTemplate(
        kind: AdlQuestionKind.confidence,
        phrase: 'eat dinner',
        modelVersion: 'VIBRATION-FAKE-1',
        predictionCode: 'eating',
        confidenceBelow: 80,
      );
      final event = <String, dynamic>{
        'model_version': 'VIBRATION-FAKE-1',
        'activity_code': 'eating',
        'confidence': 0.79,
      };
      expect(model.includesFor([event]), isTrue);
      expect(
        model.includesFor([
          {...event, 'confidence': 0.80},
        ]),
        isFalse,
      );
      expect(
        model.includesFor([
          {...event, 'activity_code': 'bathing'},
        ]),
        isFalse,
      );
      expect(
        model.includesFor([
          {...event, 'model_version': 'other'},
        ]),
        isFalse,
      );
      expect(
        model.includesFor([
          {...event, 'source': 'real_zigbee_pir'},
        ]),
        isFalse,
      );
    },
  );

  test(
    'fixed time works without events and existing questions read safely',
    () {
      const fixedTime = AdlQuestionTemplate(
        kind: AdlQuestionKind.fixedTime,
        phrase: 'How did you feel',
        timeOfDay: '08:00',
      );
      expect(fixedTime.includesFor([]), isTrue);
      expect(
        fixedTime.prompt('short_text'),
        'How did you feel at 08:00 today?',
      );
      expect(adlTopicCode(' Eating '), 'eating');
      expect(adlTopicCode('Meal Preparation'), 'meal_preparation');
      final old = AdlQuestion.fromMap('eating_time', {
        'variable_name': 'eating_time',
        'activity_code': 'eating',
        'prompt': 'When did you eat today?',
      });
      expect(old.displayTopic, 'eating');
      expect(old.variableName, 'eating_time');
      expect(old.template, isNull);
    },
  );
}
