import 'dart:async';

import 'package:flutter/foundation.dart';

import 'ema_data.dart';
import 'notification_service.dart';
import 'remote_notification_service.dart';
import 'sensor_prompt.dart';
import 'study_protocol.dart';
import 'study_protocol_repository.dart';

class EmaController extends ChangeNotifier {
  EmaController({
    required this.store,
    required this.notifications,
    required this.protocolRepository,
    this.sensorPromptRepository,
    this.remoteNotifications,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final EmaStore store;
  final NotificationService notifications;
  final StudyProtocolRepository protocolRepository;
  final SensorPromptRepository? sensorPromptRepository;
  final RemoteNotificationService? remoteNotifications;
  final DateTime Function() clock;
  StudyProtocol protocol = const StudyProtocol.unavailable();
  StudyProtocol? pendingProtocol;
  List<EmaEntry> entries = [];
  List<SensorConfirmation> sensorConfirmations = [];
  List<SensorInferencePrompt> sensorInferenceAudit = [];
  final List<Reminder> personalReminders = [];
  bool personalRemindersEnabled = true;
  bool systemGranted = false;
  bool ready = false;
  bool storageFailed = false;
  bool protocolRefreshing = false;
  bool foreground = true;
  DateTime? protocolLastCheckedAt;
  String? warning;
  String? protocolWarning;
  DateTime? demoAt;
  EmaPrompt? pendingPrompt;
  SensorInferencePrompt? pendingSensorPrompt;
  Timer? _ticker;
  StreamSubscription<List<SensorInferencePrompt>>? _sensorPromptSubscription;
  bool _sensorPromptStreamPrimed = false;
  final Set<String> _knownRemoteSensorPromptIds = {};
  final List<SensorInferencePrompt> _sensorPromptQueue = [];
  final List<String> _sensorSurveyPromptIds = [];
  final Set<String> _deferredSensorPromptIds = {};
  String? _activeSensorPromptId;
  Set<String> _handled = {};
  DateTime? _lastTick;
  bool _disposed = false;

  DateTime get now => clock();
  List<Reminder> get reminders =>
      List.unmodifiable([...protocol.reminders, ...personalReminders]);
  List<Reminder> get activeReminders => List.unmodifiable([
    ...protocol.reminders,
    if (personalRemindersEnabled)
      ...personalReminders.where((reminder) => reminder.enabled),
  ]);
  bool isManagedMinute(int minute) =>
      protocol.reminders.any((reminder) => reminder.minute == minute);
  List<EmaEntry> get todayEntries => entries
      .where((entry) => sameDay(entry.submittedAt, now) && !entry.isDemo)
      .toList();
  DateTime? get nextReminder {
    final openPrompts =
        activeReminders
            .map((item) => item.onDay(now))
            .where(
              (date) =>
                  !date.isAfter(now) &&
                  now.difference(date) <= protocol.responseWindow &&
                  !todayEntries.any(
                    (entry) =>
                        entry.reminderMinute == date.hour * 60 + date.minute,
                  ),
            )
            .toList()
          ..sort();
    if (openPrompts.isNotEmpty) return openPrompts.last;
    final dates = activeReminders.map((item) => item.nextAfter(now)).toList()
      ..sort();
    return dates.firstOrNull;
  }

  Future<void> initialize({bool startTimer = true}) async {
    try {
      protocol =
          await protocolRepository.loadCached(now: now) ??
          const StudyProtocol.unavailable();
    } catch (_) {
      warning = 'The cached study schedule could not be read.';
    }
    try {
      final data = await store.read();
      if (data != null) {
        final loadedEntries = (data['entries'] as List)
            .map((item) => EmaEntry.fromJson(Map<String, dynamic>.from(item)))
            .toList();
        entries = loadedEntries;
        sensorConfirmations = (data['sensor_confirmations'] as List? ?? [])
            .map(
              (item) => SensorConfirmation.fromLocalJson(
                Map<String, dynamic>.from(item as Map),
              ),
            )
            .toList();
        sensorInferenceAudit = (data['sensor_inference_audit'] as List? ?? [])
            .map(
              (item) => SensorInferencePrompt.fromLocalJson(
                Map<String, dynamic>.from(item as Map),
              ),
            )
            .toList();
        final storedReminders =
            (data['personal_reminders'] ?? data['reminders']) as List? ?? [];
        final loadedPersonal = storedReminders
            .map((item) => Reminder.fromJson(Map<String, dynamic>.from(item)))
            .where(
              (reminder) =>
                  !reminder.managed && !isManagedMinute(reminder.minute),
            )
            .map(
              (reminder) =>
                  Reminder(reminder.minute, enabled: reminder.enabled),
            );
        personalReminders
          ..clear()
          ..addAll(loadedPersonal);
        personalRemindersEnabled =
            data['personal_reminders_enabled'] as bool? ??
            data['enabled'] as bool? ??
            true;
        _handled = Set<String>.from(data['handled'] as List? ?? []);
      }
    } catch (_) {
      storageFailed = true;
      warning = 'Local records could not be loaded. Saving has been paused to protect existing data. Restart the app and try again.';
    }
    try {
      final launchPayload = await notifications.initialize(handleNotification);
      await refreshStudyProtocol(syncNotifications: false);
      systemGranted = await notifications.permitted();
      await notifications.sync(activeReminders, true);
      if (launchPayload != null) handleNotification(launchPayload);
    } catch (_) {
      warning ??= 'System notifications are currently unavailable. Scheduled check-ins will still appear while the app is open.';
    }
    try {
      await remoteNotifications?.initialize();
    } catch (error) {
      debugPrint('FCM initialization unavailable: $error');
    }
    ready = true;
    _startSensorPromptStream();
    unawaited(syncSensorConfirmations());
    _lastTick = now.subtract(const Duration(seconds: 1));
    if (startTimer) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    }
    _emit();
  }

  Map<String, dynamic> get _snapshot => {
    'version': 6,
    'study_protocol_version': protocol.protocolVersion,
    'entries': entries.map((item) => item.toJson()).toList(),
    'sensor_confirmations': sensorConfirmations
        .map((item) => item.toLocalJson())
        .toList(),
    'sensor_inference_audit': sensorInferenceAudit
        .map((item) => item.toLocalJson())
        .toList(),
    'personal_reminders': personalReminders
        .map((item) => item.toJson())
        .toList(),
    'personal_reminders_enabled': personalRemindersEnabled,
    'handled': _handled.toList(),
  };

  Future<void> _save() {
    if (storageFailed) throw StateError('Storage unavailable');
    return store.write(_snapshot);
  }

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void tick() {
    final time = now;
    if (!ready || !foreground) return;
    if (pendingProtocol?.isEffectiveAt(time) == true && !protocolRefreshing) {
      unawaited(refreshStudyProtocol());
    }
    if (demoAt != null && !time.isBefore(demoAt!) && pendingPrompt == null) {
      final at = demoAt!;
      demoAt = null;
      _offer(
        EmaPrompt(
          id: 'demo:${at.millisecondsSinceEpoch}',
          source: 'demo',
          openedAt: time,
          scheduledAt: at,
        ),
      );
    }
    for (final reminder in activeReminders) {
      final due = reminder.onDay(time);
      final kind = reminder.managed ? 'required' : 'personal';
      final id = 'scheduled:$kind:${dayKey(time)}:${reminder.minute}';
      // Resume within 15 minutes; do not backfill an entire day of missed surveys.
      if (!due.isAfter(time) &&
          time.difference(due) <= protocol.responseWindow &&
          due.isAfter(_lastTick ?? time) &&
          !_handled.contains(id) &&
          pendingPrompt == null) {
        _offer(
          EmaPrompt(
            id: id,
            source: 'scheduled',
            openedAt: time,
            scheduledAt: due,
            reminderMinute: reminder.minute,
            requiredByStudy: reminder.managed,
          ),
        );
      }
    }
    _lastTick = time;
    _emit();
  }

  void _offer(EmaPrompt prompt) {
    if (_handled.contains(prompt.id) || entries.any((e) => e.id == prompt.id)) {
      return;
    }
    if (pendingPrompt != null) return;
    _handled.add(prompt.id);
    // Bound the deduplication log without deleting collected responses.
    if (_handled.length > 200) {
      _handled = _handled.skip(_handled.length - 200).toSet();
    }
    pendingPrompt = prompt;
    if (!storageFailed) {
      unawaited(
        _save().catchError((Object _) {
          warning = 'The reminder state could not be saved. Check the available storage on this device.';
          _emit();
        }),
      );
    }
    _emit();
  }

  void handleNotification(String payload) {
    final value = int.tryParse(payload.split(':').last);
    if (value == null) return;
    if (payload.startsWith('demo:')) {
      demoAt = null;
      _offer(
        EmaPrompt(
          id: payload,
          source: 'demo',
          openedAt: now,
          scheduledAt: DateTime.fromMillisecondsSinceEpoch(value),
        ),
      );
    } else if (payload.startsWith('daily:') &&
        activeReminders.any((r) => r.minute == value)) {
      final reminder = activeReminders.firstWhere((r) => r.minute == value);
      // Repeating native notifications don't expose their actual delivery date.
      // Keep scheduled_at null rather than inventing an EMA delivery timestamp.
      _offer(
        EmaPrompt(
          id: 'notification:${reminder.managed ? 'required' : 'personal'}:${dayKey(now)}:$value',
          source: 'notification',
          openedAt: now,
          reminderMinute: value,
          requiredByStudy: reminder.managed,
        ),
      );
    }
  }

  EmaPrompt manualPrompt() => EmaPrompt(
    id: 'manual:${now.microsecondsSinceEpoch}',
    source: 'manual',
    openedAt: now,
  );
  EmaPrompt selfReportPrompt(DateTime activityAt) {
    if (activityAt.isAfter(now)) {
      throw ArgumentError('The activity time cannot be in the future.');
    }
    return EmaPrompt(
      id: 'self-report:${now.microsecondsSinceEpoch}',
      source: 'self_report',
      openedAt: now,
      activityAt: activityAt,
    );
  }

  EmaPrompt? takePrompt() {
    final value = pendingPrompt;
    pendingPrompt = null;
    return value;
  }

  SensorInferencePrompt? takeSensorPrompt() {
    final value = pendingSensorPrompt;
    pendingSensorPrompt = null;
    _activeSensorPromptId = value?.id;
    return value;
  }

  ({int current, int total}) sensorSurveyProgress(
    SensorInferencePrompt prompt,
  ) {
    final index = _sensorSurveyPromptIds.indexOf(prompt.id);
    return (
      current: index < 0 ? 1 : index + 1,
      total: _sensorSurveyPromptIds.isEmpty ? 1 : _sensorSurveyPromptIds.length,
    );
  }

  void deferSensorPrompt(SensorInferencePrompt prompt) {
    if (_activeSensorPromptId == prompt.id) _activeSensorPromptId = null;
    _deferredSensorPromptIds.add(prompt.id);
    _sensorPromptQueue.removeWhere((item) => item.id == prompt.id);
    _offerNextSensorPrompt();
    _emit();
  }

  void _startSensorPromptStream() {
    final repository = sensorPromptRepository;
    if (repository == null || _sensorPromptSubscription != null) return;
    unawaited(_refreshSensorInferenceAudit(repository));
    _sensorPromptSubscription = repository.watchPending().listen(
      _receiveSensorPrompts,
      onError: (Object _) {
        warning ??= 'Sensor questions could not be refreshed. Saved questions and regular check-ins are still available.';
        _emit();
      },
    );
  }

  Future<void> _refreshSensorInferenceAudit(
    SensorPromptRepository repository,
  ) async {
    try {
      final audit = await repository.fetchAudit();
      if (audit.isEmpty) return;
      for (final inference in audit) {
        final index = sensorInferenceAudit.indexWhere(
          (item) => item.id == inference.id,
        );
        if (index < 0) {
          sensorInferenceAudit.insert(0, inference);
        } else {
          sensorInferenceAudit[index] = inference;
        }
      }
      if (sensorInferenceAudit.length > 500) {
        sensorInferenceAudit.removeRange(500, sensorInferenceAudit.length);
      }
      if (!storageFailed) await _save();
      _emit();
    } catch (_) {
      // Audit retrieval must never prevent selected questions from loading.
    }
  }

  void _receiveSensorPrompts(List<SensorInferencePrompt> prompts) {
    final newRemotePrompts = prompts
        .where((prompt) => !_knownRemoteSensorPromptIds.contains(prompt.id))
        .toList();
    _knownRemoteSensorPromptIds.addAll(prompts.map((prompt) => prompt.id));
    if (_sensorPromptStreamPrimed &&
        newRemotePrompts.isNotEmpty &&
        !foreground &&
        notifications.localSensorFallbackSupported) {
      unawaited(
        notifications.showSensorBatch(newRemotePrompts.length).catchError((
          Object error,
        ) {
          debugPrint('Local sensor notification unavailable: $error');
        }),
      );
    }
    _sensorPromptStreamPrimed = true;
    for (final prompt in prompts) {
      if (!_sensorSurveyPromptIds.contains(prompt.id)) {
        _sensorSurveyPromptIds.add(prompt.id);
      }
      final auditIndex = sensorInferenceAudit.indexWhere(
        (item) => item.id == prompt.id,
      );
      if (auditIndex < 0) {
        sensorInferenceAudit.insert(0, prompt);
      } else {
        sensorInferenceAudit[auditIndex] = prompt;
      }
    }
    if (prompts.isNotEmpty && !storageFailed) {
      unawaited(_save().catchError((Object _) {}));
    }
    final answeredIds = sensorConfirmations
        .map((item) => item.promptId)
        .toSet();
    final pendingId = pendingSensorPrompt?.id;
    _sensorPromptQueue
      ..clear()
      ..addAll(
        prompts.where(
          (prompt) =>
              !prompt.isExpiredAt(now) &&
              !answeredIds.contains(prompt.id) &&
              !_deferredSensorPromptIds.contains(prompt.id) &&
              prompt.id != _activeSensorPromptId &&
              prompt.id != pendingId,
        ),
      );
    _offerNextSensorPrompt();
    _emit();
  }

  void _offerNextSensorPrompt() {
    if (pendingSensorPrompt != null || _sensorPromptQueue.isEmpty) return;
    pendingSensorPrompt = _sensorPromptQueue.removeAt(0);
  }

  Future<void> submitSensorConfirmation(
    SensorInferencePrompt prompt,
    SensorConfirmationAnswer answer,
    DateTime? reportedActivityAt,
  ) async {
    if (answer == SensorConfirmationAnswer.confirmed &&
        reportedActivityAt == null) {
      throw ArgumentError('Confirmed activity requires a reported time.');
    }
    if (sensorConfirmations.any((item) => item.promptId == prompt.id)) return;
    if (_activeSensorPromptId == prompt.id) _activeSensorPromptId = null;
    _sensorPromptQueue.removeWhere((item) => item.id == prompt.id);
    final answeredAt = now;
    var confirmation = SensorConfirmation(
      promptId: prompt.id,
      activityCode: prompt.activityCode,
      activityLabel: prompt.activityLabel,
      modelConfidence: prompt.confidence,
      modelDetectedAt: prompt.detectedAt,
      modelVersion: prompt.modelVersion,
      answer: answer,
      reportedActivityAt: answer == SensorConfirmationAnswer.confirmed
          ? reportedActivityAt
          : null,
      answeredAt: answeredAt,
      responseSeconds: answeredAt.difference(prompt.createdAt).inSeconds,
      utcOffsetMinutes: answeredAt.timeZoneOffset.inMinutes,
      demo: prompt.demo,
      synced: prompt.demo,
    );
    sensorConfirmations.insert(0, confirmation);
    try {
      await _save();
    } catch (_) {
      sensorConfirmations.remove(confirmation);
      rethrow;
    }

    if (!prompt.demo && sensorPromptRepository != null) {
      try {
        await sensorPromptRepository!.submit(confirmation);
        final index = sensorConfirmations.indexOf(confirmation);
        confirmation = confirmation.copyWith(synced: true);
        if (index >= 0) sensorConfirmations[index] = confirmation;
        await _save();
      } catch (_) {
        warning = 'Your sensor answer is saved on this device and will upload when the connection is available.';
      }
    }
    _offerNextSensorPrompt();
    _emit();
  }

  Future<void> syncSensorConfirmations() async {
    final repository = sensorPromptRepository;
    if (repository == null) return;
    for (var index = 0; index < sensorConfirmations.length; index++) {
      final item = sensorConfirmations[index];
      if (item.demo || item.synced) continue;
      try {
        await repository.submit(item);
        sensorConfirmations[index] = item.copyWith(synced: true);
        await _save();
      } catch (_) {
        return;
      }
    }
  }

  void startSensorDemo() {
    if (pendingSensorPrompt != null) return;
    final time = now;
    final batchId = time.microsecondsSinceEpoch;
    DateTime at(int hour, [int minute = 0]) =>
        DateTime(time.year, time.month, time.day, hour, minute);
    final candidates =
        <({String code, String label, double confidence, DateTime detectedAt})>[
          (
            code: 'opening_door',
            label: 'opening or passing through a door',
            confidence: .32,
            detectedAt: at(7, 20),
          ),
          (
            code: 'eating',
            label: 'eating a meal or snack',
            confidence: .58,
            detectedAt: at(8, 10),
          ),
          (
            code: 'bathing',
            label: 'bathing or showering',
            confidence: .53,
            detectedAt: at(10, 35),
          ),
          (
            code: 'eating',
            label: 'eating a meal or snack',
            confidence: .64,
            detectedAt: at(12, 45),
          ),
          (
            code: 'lying_on_sofa',
            label: 'lying on the sofa',
            confidence: .68,
            detectedAt: at(15, 20),
          ),
          (
            code: 'taking_medication',
            label: 'taking medication',
            confidence: .76,
            detectedAt: at(17, 10),
          ),
          (
            code: 'dressing',
            label: 'getting dressed',
            confidence: .83,
            detectedAt: at(18, 5),
          ),
          (
            code: 'eating',
            label: 'eating a meal or snack',
            confidence: .72,
            detectedAt: at(19, 10),
          ),
          (
            code: 'walking',
            label: 'walking around your home',
            confidence: .95,
            detectedAt: at(19, 35),
          ),
        ];
    final allInferences = candidates.indexed
        .map(
          (item) => SensorInferencePrompt(
            id: 'sensor-demo:$batchId:${item.$1 + 1}',
            activityCode: item.$2.code,
            activityLabel: item.$2.label,
            confidence: item.$2.confidence,
            detectedAt: item.$2.detectedAt,
            createdAt: time,
            modelVersion: 'DEMO-ADL-MODEL-1',
            demo: true,
            selectedForQuestion: false,
            selectionReason: item.$2.confidence < .50
                ? 'below_confidence_band'
                : item.$2.confidence > .85
                ? 'above_confidence_band'
                : 'daily_question_cap',
          ),
        )
        .toList();
    // Rank uncertain events by confidence, cap participant burden, then show
    // the selected events in chronological order. Repeated eating events keep
    // separate event IDs, confidence values, and reported times.
    final selectedIds =
        (allInferences
                .where(
                  (item) => item.confidence >= .50 && item.confidence <= .85,
                )
                .toList()
              ..sort((a, b) => a.confidence.compareTo(b.confidence)))
            .take(5)
            .map((item) => item.id)
            .toSet();
    final audited = allInferences
        .map(
          (item) => selectedIds.contains(item.id)
              ? item.copyWith(
                  selectedForQuestion: true,
                  selectionReason: 'uncertain_confidence',
                )
              : item,
        )
        .toList();
    final selected = audited.where((item) => item.selectedForQuestion).toList()
      ..sort((a, b) => a.detectedAt.compareTo(b.detectedAt));
    sensorInferenceAudit.insertAll(0, audited);
    if (sensorInferenceAudit.length > 500) {
      sensorInferenceAudit.removeRange(500, sensorInferenceAudit.length);
    }
    _sensorPromptQueue
      ..clear()
      ..addAll(selected);
    _sensorSurveyPromptIds
      ..clear()
      ..addAll(selected.map((item) => item.id));
    _deferredSensorPromptIds.clear();
    _activeSensorPromptId = null;
    _offerNextSensorPrompt();
    if (!storageFailed) unawaited(_save().catchError((Object _) {}));
    _emit();
  }

  Future<void> submit(EmaPrompt prompt, String activity, String other) async {
    if (!activityLabels.containsKey(activity) ||
        (activity == 'other' && other.trim().isEmpty)) {
      throw ArgumentError(
        'Select an activity and describe it when choosing Other.',
      );
    }
    if (entries.any((entry) => entry.id == prompt.id)) return;
    final entry = EmaEntry(
      id: prompt.id,
      activity: activity,
      other: activity == 'other' ? other.trim() : '',
      promptedAt: prompt.openedAt,
      submittedAt: now,
      activityAt: prompt.activityAt,
      source: prompt.source,
      scheduledAt: prompt.scheduledAt,
      reminderMinute: prompt.reminderMinute,
      utcOffsetMinutes: now.timeZoneOffset.inMinutes,
      protocolVersion: protocol.protocolVersion,
      requiredByStudy: prompt.requiredByStudy,
    );
    entries.insert(0, entry);
    try {
      await _save();
    } catch (_) {
      entries.remove(entry);
      rethrow;
    }
    _emit();
  }

  Future<void> updatePersonalSchedule(
    List<Reminder> updated,
    bool isEnabled,
  ) async {
    if (updated.length > 8 ||
        updated.map((r) => r.minute).toSet().length != updated.length ||
        updated.any(
          (r) =>
              r.minute < 0 ||
              r.minute >= 1440 ||
              r.managed ||
              isManagedMinute(r.minute),
        )) {
      throw ArgumentError(
        'Use up to eight unique personal times that do not overlap with required study prompts.',
      );
    }
    final previous = List<Reminder>.from(personalReminders);
    final wasEnabled = personalRemindersEnabled;
    final sorted = List<Reminder>.from(updated)
      ..sort((a, b) => a.minute.compareTo(b.minute));
    personalReminders
      ..clear()
      ..addAll(sorted);
    personalRemindersEnabled = isEnabled;
    try {
      await _save();
    } catch (_) {
      personalReminders
        ..clear()
        ..addAll(previous);
      personalRemindersEnabled = wasEnabled;
      rethrow;
    }
    _lastTick = now;
    await refreshNotifications();
    _emit();
  }

  /// Public refresh hook used at launch, foreground resume, manual refresh,
  /// and later by an FCM protocol-update message without changing this API.
  Future<void> refreshStudyProtocol({bool syncNotifications = true}) async {
    if (protocolRefreshing) return;
    protocolRefreshing = true;
    _emit();
    try {
      final current = protocol.protocolVersion == 'Unavailable'
          ? null
          : protocol;
      final result = await protocolRepository.sync(current: current, now: now);
      pendingProtocol = result.pendingProtocol;
      protocolLastCheckedAt = now;
      var pausedConflict = false;
      if (result.protocol != null && result.changed) {
        protocol = result.protocol!;
        for (var index = 0; index < personalReminders.length; index++) {
          final reminder = personalReminders[index];
          if (reminder.enabled && isManagedMinute(reminder.minute)) {
            personalReminders[index] = Reminder(
              reminder.minute,
              enabled: false,
            );
            pausedConflict = true;
          }
        }
        if (!storageFailed) await _save();
        if (syncNotifications) await notifications.sync(activeReminders, true);
        if (pausedConflict) {
          protocolWarning = 'A personal reminder was paused because the updated study schedule now uses the same time.';
        }
      }
      if (result.error != null) {
        protocolWarning = protocol.reminders.isEmpty
            ? 'The study schedule is unavailable. Connect to the internet after Firebase has been configured.'
            : 'The cloud schedule could not be checked. The last saved study protocol remains active.';
      } else if (!pausedConflict &&
          (result.changed || protocolWarning?.startsWith('The ') == true)) {
        protocolWarning = null;
      }
    } finally {
      protocolRefreshing = false;
      _emit();
    }
  }

  Future<void> refreshNotifications() async {
    try {
      systemGranted = await notifications.permitted();
      await notifications.sync(activeReminders, true);
    } catch (_) {
      systemGranted = false;
      warning = 'System reminders could not be configured. In-app reminders still work while Ubi Health is open.';
    }
    _emit();
  }

  Future<bool> enableSystemNotifications() async {
    if (!notifications.ready) {
      try {
        await notifications.initialize(handleNotification);
      } catch (_) {
        return false;
      }
    }
    final granted = await notifications.requestPermission();
    if (granted && remoteNotifications != null) {
      try {
        await remoteNotifications!.requestPermissionAndRegister();
      } catch (error) {
        warning = 'System reminders are enabled, but remote sensor notifications are not ready. Check the Firebase/APNs setup.';
        debugPrint('FCM registration unavailable: $error');
      }
    }
    await refreshNotifications();
    return granted && systemGranted;
  }

  Future<void> startDemo() async {
    if (demoAt != null) return;
    demoAt = now.add(const Duration(seconds: 10));
    _emit();
    try {
      await notifications.scheduleDemo(demoAt!);
    } catch (_) {
      warning = 'The demo will use an in-app reminder. Keep this window open for the next ten seconds.';
      _emit();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    unawaited(_sensorPromptSubscription?.cancel());
    remoteNotifications?.dispose();
    super.dispose();
  }
}
