import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ubi_health_lt/ema_controller.dart';
import 'package:ubi_health_lt/ema_data.dart';
import 'package:ubi_health_lt/notification_service.dart';
import 'package:ubi_health_lt/sensor_prompt.dart';
import 'package:ubi_health_lt/study_protocol.dart';
import 'package:ubi_health_lt/study_protocol_repository.dart';

StudyProtocol protocol({
  List<int> times = const [8 * 60, 13 * 60, 19 * 60],
  String version = 'TEST-1',
  int window = 30,
  bool enabled = true,
  DateTime? effectiveFrom,
}) => StudyProtocol(
  requiredTimes: times,
  responseWindowMinutes: window,
  protocolVersion: version,
  enabled: enabled,
  updatedAt: null,
  effectiveFrom: effectiveFrom,
);

class FakeProtocolRepository implements StudyProtocolRepository {
  FakeProtocolRepository({StudyProtocol? cached, StudyProtocol? remote})
    : cached = cached ?? protocol(),
      remote = remote ?? cached ?? protocol();

  StudyProtocol? cached;
  StudyProtocol? remote;
  Object? syncError;
  int syncCount = 0;

  @override
  Future<StudyProtocol?> loadCached({required DateTime now}) async => cached;

  @override
  Future<StudyProtocol?> fetchRemote() async => remote;

  @override
  Future<ProtocolSyncResult> sync({
    required StudyProtocol? current,
    required DateTime now,
  }) async {
    syncCount++;
    if (syncError != null) {
      return ProtocolSyncResult(
        protocol: cached ?? current,
        changed:
            current?.protocolVersion != (cached ?? current)?.protocolVersion,
        fromRemote: false,
        error: syncError,
      );
    }
    final candidate = remote;
    if (candidate == null) {
      return ProtocolSyncResult(
        protocol: cached ?? current,
        changed: false,
        fromRemote: true,
      );
    }
    if (!candidate.isEffectiveAt(now)) {
      return ProtocolSyncResult(
        protocol: cached ?? current,
        changed: false,
        fromRemote: true,
        pendingProtocol: candidate,
      );
    }
    cached = candidate;
    return ProtocolSyncResult(
      protocol: candidate,
      changed: current?.protocolVersion != candidate.protocolVersion,
      fromRemote: true,
    );
  }

  @override
  Future<void> saveCurrent(StudyProtocol protocol) async {
    remote = protocol;
  }
}

class MemoryStore implements EmaStore {
  Map<String, dynamic>? value;
  @override
  Future<Map<String, dynamic>?> read() async => value;
  @override
  Future<void> write(Map<String, dynamic> data) async => value = data;
}

class FakeNotifications extends NotificationService {
  final List<List<Reminder>> syncHistory = [];
  final List<int> sensorBatchNotifications = [];
  @override
  bool get localSensorFallbackSupported => true;
  @override
  bool get supported => false;
  @override
  Future<String?> initialize(void Function(String) onTap) async => null;
  @override
  Future<bool> permitted() async => false;
  @override
  Future<void> sync(List<Reminder> reminders, bool enabled) async {
    syncHistory.add(List.from(reminders));
  }

  @override
  Future<void> scheduleDemo(DateTime at) async {}

  @override
  Future<void> showSensorBatch(int questionCount) async {
    sensorBatchNotifications.add(questionCount);
  }
}

class FakeSensorPromptRepository implements SensorPromptRepository {
  final StreamController<List<SensorInferencePrompt>> controller =
      StreamController<List<SensorInferencePrompt>>.broadcast();
  final List<SensorConfirmation> submissions = [];

  @override
  Stream<List<SensorInferencePrompt>> watchPending() => controller.stream;

  @override
  Future<void> submit(SensorConfirmation confirmation) async {
    submissions.add(confirmation);
  }

  @override
  Future<List<SensorInferencePrompt>> fetchAudit() async => const [];

  Future<void> close() => controller.close();
}

void main() {
  test('reminder finds the next local occurrence', () {
    const reminder = Reminder(480);
    expect(
      reminder.nextAfter(DateTime(2026, 8, 31, 7, 59)),
      DateTime(2026, 8, 31, 8),
    );
    expect(
      reminder.nextAfter(DateTime(2026, 8, 31, 8)),
      DateTime(2026, 9, 1, 8),
    );
  });

  test('other requires text and a prompt can only be submitted once', () async {
    final clock = DateTime(2026, 8, 31, 9);
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      clock: () => clock,
    );
    await controller.initialize(startTimer: false);
    final prompt = controller.manualPrompt();
    expect(
      () => controller.submit(prompt, 'other', '   '),
      throwsArgumentError,
    );
    await controller.submit(prompt, 'other', 'Walking the dog');
    await controller.submit(prompt, 'sitting', '');
    expect(controller.entries, hasLength(1));
    expect(controller.entries.single.label, 'Walking the dog');
    expect(controller.entries.single.toJson()['participant_id'], 'P001');
    controller.dispose();
  });

  test(
    'self report preserves activity time separately from submission time',
    () async {
      final submittedAt = DateTime(2026, 11, 4, 20, 30);
      final activityAt = DateTime(2026, 11, 4, 14, 15);
      final controller = EmaController(
        store: MemoryStore(),
        notifications: FakeNotifications(),
        protocolRepository: FakeProtocolRepository(),
        clock: () => submittedAt,
      );
      await controller.initialize(startTimer: false);

      final prompt = controller.selfReportPrompt(activityAt);
      await controller.submit(prompt, 'working', '');

      final entry = controller.entries.single;
      expect(entry.source, 'self_report');
      expect(entry.activityAt, activityAt);
      expect(entry.submittedAt, submittedAt);
      expect(
        entry.toJson()['activity_at'],
        activityAt.toUtc().toIso8601String(),
      );
      controller.dispose();
    },
  );

  test('scheduled prompt is offered once within the grace window', () async {
    var clock = DateTime(2026, 8, 31, 7, 59, 59);
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      clock: () => clock,
    );
    await controller.initialize(startTimer: false);
    clock = DateTime(2026, 8, 31, 8);
    controller.tick();
    final prompt = controller.takePrompt();
    expect(prompt?.source, 'scheduled');
    expect(prompt?.requiredByStudy, isTrue);
    controller.tick();
    expect(controller.takePrompt(), isNull);
    controller.dispose();
  });

  test(
    'saved personal reminders are preserved without overriding the protocol',
    () async {
      final store = MemoryStore()
        ..value = {
          'version': 1,
          'entries': <Map<String, dynamic>>[],
          'reminders': [const Reminder(10 * 60).toJson()],
          'enabled': false,
          'handled': <String>[],
        };
      final controller = EmaController(
        store: store,
        notifications: FakeNotifications(),
        protocolRepository: FakeProtocolRepository(),
        clock: () => DateTime(2026, 8, 31, 9),
      );
      await controller.initialize(startTimer: false);

      expect(
        controller.reminders
            .where((reminder) => reminder.managed)
            .map((reminder) => reminder.minute),
        controller.protocol.prompts.map((prompt) => prompt.minute),
      );
      expect(controller.personalReminders.single.minute, 10 * 60);
      expect(controller.personalRemindersEnabled, isFalse);
      controller.dispose();
    },
  );

  test('personal reminders cannot overlap required study times', () async {
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      clock: () => DateTime(2026, 8, 31, 9),
    );
    await controller.initialize(startTimer: false);

    await controller.updatePersonalSchedule([const Reminder(10 * 60)], true);
    expect(controller.personalReminders.single.minute, 10 * 60);
    await expectLater(
      controller.updatePersonalSchedule([const Reminder(8 * 60)], true),
      throwsArgumentError,
    );
    controller.dispose();
  });

  test('offline refresh keeps the last cached protocol active', () async {
    final cached = protocol(version: 'CACHED-4', times: const [9 * 60]);
    final repository = FakeProtocolRepository(cached: cached)
      ..syncError = StateError('offline');
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: repository,
      clock: () => DateTime(2026, 8, 31, 8),
    );

    await controller.initialize(startTimer: false);

    expect(controller.protocol.protocolVersion, 'CACHED-4');
    expect(controller.protocol.requiredTimes, [9 * 60]);
    expect(controller.protocolWarning, contains('last saved study protocol'));
    controller.dispose();
  });

  test(
    'new protocol pauses a conflicting personal reminder and resyncs',
    () async {
      final repository = FakeProtocolRepository(
        cached: protocol(version: 'V1', times: const [8 * 60]),
        remote: protocol(version: 'V1', times: const [8 * 60]),
      );
      final notifications = FakeNotifications();
      final controller = EmaController(
        store: MemoryStore(),
        notifications: notifications,
        protocolRepository: repository,
        clock: () => DateTime(2026, 8, 31, 9),
      );
      await controller.initialize(startTimer: false);
      await controller.updatePersonalSchedule([const Reminder(10 * 60)], true);

      repository.remote = protocol(version: 'V2', times: const [10 * 60]);
      await controller.refreshStudyProtocol();

      expect(controller.protocol.protocolVersion, 'V2');
      expect(controller.personalReminders.single.enabled, isFalse);
      expect(notifications.syncHistory.last.map((item) => item.minute), [
        10 * 60,
      ]);
      controller.dispose();
    },
  );

  test('future protocol is staged until its effective date', () async {
    final active = protocol(version: 'V1', times: const [8 * 60]);
    final future = protocol(
      version: 'V2',
      times: const [9 * 60],
      effectiveFrom: DateTime(2026, 9, 2),
    );
    final repository = FakeProtocolRepository(cached: active, remote: future);
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: repository,
      clock: () => DateTime(2026, 9, 1, 12),
    );

    await controller.initialize(startTimer: false);

    expect(controller.protocol.protocolVersion, 'V1');
    expect(controller.pendingProtocol?.protocolVersion, 'V2');
    controller.dispose();
  });

  test('uncertain sensor event asks only for confirmation and time', () async {
    final repository = FakeSensorPromptRepository();
    final store = MemoryStore();
    final clock = DateTime(2026, 10, 16, 20);
    final controller = EmaController(
      store: store,
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      sensorPromptRepository: repository,
      clock: () => clock,
    );
    await controller.initialize(startTimer: false);
    final prompt = SensorInferencePrompt(
      id: 'event-1',
      activityCode: 'lying_on_sofa',
      activityLabel: 'lying on the sofa',
      confidence: .70,
      detectedAt: DateTime(2026, 10, 16, 19, 10),
      createdAt: DateTime(2026, 10, 16, 19, 15),
      modelVersion: 'MODEL-7',
    );
    repository.controller.add([prompt]);
    await Future<void>.delayed(Duration.zero);

    expect(controller.takeSensorPrompt()?.id, 'event-1');
    final reportedAt = DateTime(2026, 10, 16, 19, 5);
    await controller.submitSensorConfirmation(
      prompt,
      SensorConfirmationAnswer.confirmed,
      reportedAt,
    );

    expect(controller.sensorConfirmations, hasLength(1));
    expect(
      controller.sensorConfirmations.single.reportedActivityAt,
      reportedAt,
    );
    expect(controller.sensorConfirmations.single.synced, isTrue);
    expect(repository.submissions.single.promptId, 'event-1');
    expect(store.value?['sensor_confirmations'], hasLength(1));

    repository.controller.add([prompt]);
    await Future<void>.delayed(Duration.zero);
    expect(controller.takeSensorPrompt(), isNull);
    controller.dispose();
    await repository.close();
  });

  test('confirmed sensor event requires an activity time', () async {
    final controller = EmaController(
      store: MemoryStore(),
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      clock: () => DateTime(2026, 10, 16, 20),
    );
    await controller.initialize(startTimer: false);
    final prompt = SensorInferencePrompt(
      id: 'event-2',
      activityCode: 'eating',
      activityLabel: 'eating',
      confidence: .55,
      detectedAt: DateTime(2026, 10, 16, 18),
      createdAt: DateTime(2026, 10, 16, 18, 1),
      modelVersion: 'MODEL-7',
    );

    await expectLater(
      controller.submitSensorConfirmation(
        prompt,
        SensorConfirmationAnswer.confirmed,
        null,
      ),
      throwsArgumentError,
    );
    controller.dispose();
  });

  test(
    'a polled survey batch does not repeat the question being answered',
    () async {
      final repository = FakeSensorPromptRepository();
      final controller = EmaController(
        store: MemoryStore(),
        notifications: FakeNotifications(),
        protocolRepository: FakeProtocolRepository(),
        sensorPromptRepository: repository,
        clock: () => DateTime(2026, 10, 18, 20),
      );
      await controller.initialize(startTimer: false);
      final prompts = [
        for (final item in const [
          ('event-a', 'eating', 'eating a meal'),
          ('event-b', 'bathing', 'bathing or showering'),
        ])
          SensorInferencePrompt(
            id: item.$1,
            activityCode: item.$2,
            activityLabel: item.$3,
            confidence: .65,
            detectedAt: DateTime(2026, 10, 18, 12),
            createdAt: DateTime(2026, 10, 18, 19, 55),
            modelVersion: 'FAKE-1',
          ),
      ];
      repository.controller.add(prompts);
      await Future<void>.delayed(Duration.zero);

      final first = controller.takeSensorPrompt()!;
      expect(controller.sensorSurveyProgress(first), (current: 1, total: 2));
      repository.controller.add(prompts);
      await Future<void>.delayed(Duration.zero);
      await controller.submitSensorConfirmation(
        first,
        SensorConfirmationAnswer.rejected,
        null,
      );

      final second = controller.takeSensorPrompt();
      expect(second?.id, 'event-b');
      expect(controller.sensorSurveyProgress(second!), (current: 2, total: 2));
      controller.dispose();
      await repository.close();
    },
  );

  test('new background sensor batch creates one local notification', () async {
    final repository = FakeSensorPromptRepository();
    final notifications = FakeNotifications();
    final controller = EmaController(
      store: MemoryStore(),
      notifications: notifications,
      protocolRepository: FakeProtocolRepository(),
      sensorPromptRepository: repository,
      clock: () => DateTime(2026, 10, 26, 12),
    );
    await controller.initialize(startTimer: false);
    repository.controller.add(const []);
    await Future<void>.delayed(Duration.zero);
    controller.foreground = false;
    repository.controller.add([
      for (var index = 0; index < 5; index++)
        SensorInferencePrompt(
          id: 'background-event-$index',
          activityCode: 'activity_$index',
          activityLabel: 'activity $index',
          confidence: .60,
          detectedAt: DateTime(2026, 10, 26, 10, index),
          createdAt: DateTime(2026, 10, 26, 11),
          modelVersion: 'FAKE-1',
        ),
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(notifications.sensorBatchNotifications, [5]);
    controller.dispose();
    await repository.close();
  });

  test('built-in sensor demo filters confidence into five questions', () async {
    final store = MemoryStore();
    final controller = EmaController(
      store: store,
      notifications: FakeNotifications(),
      protocolRepository: FakeProtocolRepository(),
      clock: () => DateTime(2026, 10, 19, 20),
    );
    await controller.initialize(startTimer: false);

    controller.startSensorDemo();
    final first = controller.takeSensorPrompt()!;

    expect(first.activityCode, 'eating');
    expect(first.confidence, .58);
    expect(controller.sensorSurveyProgress(first), (current: 1, total: 5));
    expect(first.demo, isTrue);
    expect(controller.sensorInferenceAudit, hasLength(9));
    expect(
      controller.sensorInferenceAudit.where(
        (item) => !item.selectedForQuestion,
      ),
      hasLength(4),
    );
    await Future<void>.delayed(Duration.zero);
    expect(store.value?['sensor_inference_audit'], hasLength(9));
    await controller.submitSensorConfirmation(
      first,
      SensorConfirmationAnswer.rejected,
      null,
    );
    final second = controller.takeSensorPrompt()!;
    expect(second.activityCode, 'bathing');
    expect(controller.sensorSurveyProgress(second), (current: 2, total: 5));
    final storedResponses = store.value?['sensor_confirmations'] as List;
    expect(storedResponses, hasLength(1));
    expect((storedResponses.single as Map)['model_confidence'], .58);
    controller.dispose();
  });
}
