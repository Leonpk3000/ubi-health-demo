import 'dart:async';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'directed_survey.dart';
import 'ema_controller.dart';
import 'ema_data.dart';
import 'firebase_config.dart';
import 'notification_service.dart';
import 'remote_notification_service.dart';
import 'sensor_prompt.dart';
import 'study_protocol_repository.dart';

const ink = Color(0xFF203B34);
const green = Color(0xFF326A52);
const muted = Color(0xFF78867E);
const canvas = Color(0xFFF5F6F2);
const line = Color(0xFFE7EBE5);
const pale = Color(0xFFEAF0E5);
const fakeSensorFeedUrl = String.fromEnvironment('FAKE_SENSOR_FEED_URL');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await FirebaseConfig.ensureInitialized();
    final auth = FirebaseAuth.instance;
    if (auth.currentUser == null) {
      await auth.signInAnonymously();
    }
    registerFirebaseMessagingBackgroundHandler();
    debugPrint('CURRENT FIREBASE PARTICIPANT UID: ${auth.currentUser!.uid}');
  } catch (error) {
    debugPrint('FIREBASE PARTICIPANT SIGN-IN ERROR: $error');
  }
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.controller, this.directedSurveyRepository});
  final EmaController? controller;
  final DirectedSurveyRepository? directedSurveyRepository;
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late final EmaController controller;
  @override
  void initState() {
    super.initState();
    controller =
        widget.controller ??
        EmaController(
          store: LocalEmaStore(),
          notifications: NotificationService(),
          remoteNotifications: RemoteNotificationService(),
          protocolRepository: FirestoreStudyProtocolRepository(),
          sensorPromptRepository: fakeSensorFeedUrl.isEmpty
              ? FirestoreSensorPromptRepository()
              : HttpSensorPromptRepository(baseUrl: fakeSensorFeedUrl),
        );
    if (!controller.ready) unawaited(controller.initialize());
  }

  @override
  void dispose() {
    if (widget.controller == null) controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Ubi Health',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: canvas,
      colorScheme: ColorScheme.fromSeed(
        seedColor: green,
        surface: Colors.white,
        primary: green,
        onSurface: ink,
      ),
      fontFamilyFallback: const [
        'PingFang SC',
        'Microsoft YaHei',
        'Noto Sans CJK SC',
      ],
      textTheme: const TextTheme(
        bodyMedium: TextStyle(fontSize: 14, height: 1.5, color: ink),
        bodyLarge: TextStyle(fontSize: 16, height: 1.5, color: ink),
        titleLarge: TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w600,
          color: ink,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 46),
          side: const BorderSide(color: line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: canvas,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: green),
        ),
      ),
      dividerTheme: const DividerThemeData(color: line, thickness: 1),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    home: EmaHome(
      controller: controller,
      enableDirectedSurveys:
          widget.controller == null || widget.directedSurveyRepository != null,
      repository: widget.directedSurveyRepository,
    ),
  );
}

class EmaHome extends StatefulWidget {
  const EmaHome({
    super.key,
    required this.controller,
    this.enableDirectedSurveys = true,
    this.repository,
  });
  final EmaController controller;
  final bool enableDirectedSurveys;
  final DirectedSurveyRepository? repository;
  @override
  State<EmaHome> createState() => _EmaHomeState();
}

class _EmaHomeState extends State<EmaHome> with WidgetsBindingObserver {
  EmaController get c => widget.controller;
  DirectedSurveyRepository? directedSurveyRepository;
  Future<void>? directedSurveyInitialization;
  int tab = 0;
  bool dialogOpen = false;
  bool busy = false;
  bool showDemoRecords = true;

  String _dateLabel(DateTime date) {
    final local = date.toLocal();
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  @override
  void initState() {
    super.initState();
    if (widget.enableDirectedSurveys) {
      directedSurveyRepository =
          widget.repository ?? DirectedSurveyRepository();
      directedSurveyInitialization = directedSurveyRepository!.initialize();
    }
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    c.foreground = state == AppLifecycleState.resumed;
    if (c.foreground && c.ready) {
      c.tick();
      unawaited(_refreshAfterResume());
      _changed();
    }
  }

  Future<void> _refreshAfterResume() async {
    await c.refreshStudyProtocol();
    await c.refreshNotifications();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (c.pendingSensorPrompt != null && !dialogOpen && c.foreground) {
      dialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final prompt = c.takeSensorPrompt();
        if (prompt != null) {
          _sensorQuestion(prompt);
        } else {
          dialogOpen = false;
        }
      });
    } else if (c.pendingPrompt != null && !dialogOpen && c.foreground) {
      dialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final prompt = c.takePrompt();
        if (prompt != null) {
          _question(prompt);
        } else {
          dialogOpen = false;
        }
      });
    }
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  String? get _participantUid {
    try {
      return directedSurveyRepository?.participantUid;
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyParticipantUid() async {
    final uid = _participantUid;
    if (uid == null) return;
    await Clipboard.setData(ClipboardData(text: uid));
    message('Participant UID copied: $uid');
  }

  Future<void> _refreshProtocol() async {
    await c.refreshStudyProtocol();
    if (!mounted) return;
    message(
      c.protocol.reminders.isEmpty
          ? 'No active study protocol is available yet.'
          : 'Study schedule checked. Protocol ${c.protocol.protocolVersion} is active.',
    );
  }

  void _selectTab(int value) {
    setState(() => tab = value);
    if (value == 0 && c.ready) unawaited(c.refreshStudyProtocol());
  }

  Future<void> _question(EmaPrompt prompt) async {
    dialogOpen = true;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CheckInDialog(controller: c, prompt: prompt),
    );
    dialogOpen = false;
    if (!mounted) return;
    if (saved == true) {
      message(
        prompt.source == 'demo'
            ? 'Demo complete. This sample is labeled separately and does not count toward today\'s responses.'
            : 'Moment saved. Thank you for checking in.',
      );
    }
    _changed();
  }

  Future<void> _addPastActivity() async {
    if (c.storageFailed || dialogOpen) return;
    final now = c.now;
    dialogOpen = true;
    final selectedDate = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year, now.month, now.day),
      firstDate: DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(const Duration(days: 30)),
      lastDate: DateTime(now.year, now.month, now.day),
      helpText: 'When did the activity happen?',
      cancelText: 'Cancel',
      confirmText: 'Choose time',
    );
    if (!mounted || selectedDate == null) {
      dialogOpen = false;
      return;
    }
    final initialTime = TimeOfDay.fromDateTime(
      now.subtract(const Duration(hours: 1)),
    );
    final selectedTime = await showTimePicker(
      context: context,
      initialTime: initialTime,
      helpText: 'What time did it happen?',
    );
    dialogOpen = false;
    if (!mounted || selectedTime == null) return;
    final activityAt = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
      selectedTime.hour,
      selectedTime.minute,
    );
    if (activityAt.isAfter(c.now)) {
      message('Choose a time that has already passed.');
      return;
    }
    await _question(c.selfReportPrompt(activityAt));
  }

  Future<void> _sensorQuestion(SensorInferencePrompt prompt) async {
    dialogOpen = true;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SensorConfirmationDialog(controller: c, prompt: prompt),
    );
    dialogOpen = false;
    if (!mounted) return;
    if (saved == true) {
      message(
        prompt.demo
            ? 'Sensor demo complete. The answer is labeled as demo data.'
            : 'Activity time saved. Thank you for helping verify the sensor.',
      );
    } else {
      c.deferSensorPrompt(prompt);
      message('Question postponed until the next app session.');
    }
    _changed();
  }

  Future<void> _directedSurvey(DirectedSurveyAssignment assignment) async {
    final repository = directedSurveyRepository;
    if (repository == null || dialogOpen) return;
    dialogOpen = true;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          DirectedSurveyDialog(repository: repository, assignment: assignment),
    );
    dialogOpen = false;
    if (!mounted) return;
    if (saved == true) {
      message('End of Day Survey submitted. Thank you.');
    }
  }

  Future<void> _savePersonalSchedule(
    List<Reminder> reminders,
    bool enabled,
  ) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await c.updatePersonalSchedule(reminders, enabled);
    } catch (_) {
      message(
        'Your personal reminder settings could not be saved. Please try again.',
      );
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _pickPersonalTime([Reminder? existing]) async {
    if (busy) return;
    if (existing == null && c.personalReminders.length >= 8) {
      message('You can add up to eight personal reminders per day.');
      return;
    }
    dialogOpen = true;
    final minute = existing?.minute ?? 12 * 60;
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
      initialEntryMode: TimePickerEntryMode.input,
      helpText: 'Personal reminder time',
      cancelText: 'Cancel',
      confirmText: 'Save',
      hourLabelText: 'Hour',
      minuteLabelText: 'Minute',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    dialogOpen = false;
    if (selected != null && mounted) {
      final value = selected.hour * 60 + selected.minute;
      if (c.reminders.any(
        (reminder) => reminder.minute == value && reminder != existing,
      )) {
        message(
          'That time is already used by a study prompt or personal reminder.',
        );
      } else {
        await _savePersonalSchedule([
          ...c.personalReminders.where((reminder) => reminder != existing),
          Reminder(value, enabled: existing?.enabled ?? true),
        ], c.personalRemindersEnabled);
      }
    }
    _changed();
  }

  Future<void> _permission() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final granted = await c.enableSystemNotifications();
      message(
        granted
            ? 'System notifications are on and your reminder times have been synchronized.'
            : 'Notification access was not granted. Allow Ubi Health in system settings; in-app reminders will still work while the app is open.',
      );
    } catch (_) {
      message(
        'System notifications could not be enabled. Check the app permission in system settings.',
      );
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 900;
      return Scaffold(
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: tab,
                onDestinationSelected: _selectTab,
                backgroundColor: Colors.white,
                indicatorColor: pale,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.grid_view_rounded),
                    label: 'Today',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.article_outlined),
                    label: 'Responses',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.schedule_rounded),
                    label: 'Schedule',
                  ),
                ],
              ),
        body: SafeArea(
          child: Row(
            children: [
              if (wide) _sidebar(),
              Expanded(
                child: !c.ready
                    ? const Center(child: CircularProgressIndicator())
                    : SingleChildScrollView(
                        key: ValueKey(tab),
                        padding: EdgeInsets.all(wide ? 36 : 22),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1040),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _header(wide),
                                const SizedBox(height: 30),
                                for (final warning in [
                                  c.warning,
                                  c.protocolWarning,
                                ].whereType<String>()) ...[
                                  _notice(Icons.info_outline_rounded, warning),
                                  const SizedBox(height: 20),
                                ],
                                if (tab == 0)
                                  _today()
                                else if (tab == 1)
                                  _records()
                                else
                                  _settings(),
                                const SizedBox(height: 28),
                                const Center(
                                  child: Text(
                                    'UBI HEALTH  /  EMA STUDY DEMO',
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 10,
                                      letterSpacing: 2,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _sidebar() => Container(
    width: 204,
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(22, 32, 22, 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Brand(),
        const SizedBox(height: 46),
        const Padding(
          padding: EdgeInsets.only(left: 14, bottom: 16),
          child: Text(
            'YOUR SPACE',
            style: TextStyle(fontSize: 10, letterSpacing: 2, color: muted),
          ),
        ),
        for (final item in [
          (Icons.grid_view_rounded, 'Today'),
          (Icons.article_outlined, 'My Responses'),
          (Icons.schedule_rounded, 'Study Schedule'),
        ].indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: Material(
              color: tab == item.$1 ? pale : Colors.transparent,
              borderRadius: BorderRadius.circular(13),
              child: InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: () => _selectTab(item.$1),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 15,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        item.$2.$1,
                        size: 20,
                        color: tab == item.$1 ? green : muted,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          item.$2.$2,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: tab == item.$1 ? green : muted,
                            fontWeight: tab == item.$1
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: canvas,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.spa_outlined, color: green, size: 24),
              SizedBox(height: 10),
              Text(
                'Every moment matters.',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
              ),
              SizedBox(height: 5),
              Text(
                'Brief check-ins reveal\nthe rhythm of daily life.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const Row(
          children: [
            Icon(Icons.lock_outline_rounded, size: 14, color: muted),
            SizedBox(width: 7),
            Text(
              'Stored on this device',
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _header(bool wide) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!wide) ...[const _Brand(), const SizedBox(height: 22)],
            Text(
              ['Today', 'My Responses', 'Study Schedule'][tab],
              style: const TextStyle(
                fontSize: 27,
                fontWeight: FontWeight.w600,
                letterSpacing: -.7,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              '${['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][c.now.weekday - 1]}, '
              '${['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][c.now.month - 1]} '
              '${c.now.day}',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      ),
      IconButton(
        tooltip: 'Refresh study schedule',
        onPressed: c.protocolRefreshing ? null : _refreshProtocol,
        icon: c.protocolRefreshing
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.sync_rounded, color: muted),
      ),
      const SizedBox(width: 4),
      if (wide) ...[
        const _Pill(
          label: 'DEMO',
          color: Color(0xFFF1EEDC),
          textColor: Color(0xFF847441),
        ),
        const SizedBox(width: 12),
      ],
      Tooltip(
        message: _participantUid == null
            ? 'Demo participant P001'
            : 'Click to copy participant UID\n$_participantUid',
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: _participantUid == null ? null : _copyParticipantUid,
          child: Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: pale,
            ),
            alignment: Alignment.center,
            child: const Text(
              'P',
              style: TextStyle(color: green, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    ],
  );

  Widget _today() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _hero(),
      const SizedBox(height: 22),
      _directedSurveyInbox(),
      if (directedSurveyRepository != null) const SizedBox(height: 22),
      LayoutBuilder(
        builder: (context, constraints) {
          final items = [
            _stat(
              "Today's Responses",
              '${c.todayEntries.length}',
              'check-ins',
              Icons.check_circle_outline,
              'Completed check-ins submitted today. Demo responses are excluded.',
            ),
            _stat(
              'Daily Prompts',
              '${c.activeReminders.length}',
              'times',
              Icons.notifications_none_rounded,
              '${c.protocol.reminders.length} required study times and ${c.personalReminders.where((reminder) => reminder.enabled && c.personalRemindersEnabled).length} active personal reminders.',
            ),
            _stat(
              'Latest Activity',
              c.todayEntries.firstOrNull?.label ?? 'No response yet',
              '',
              Icons.bubble_chart_outlined,
              c.todayEntries.isEmpty
                  ? 'Your most recent non-demo activity will appear here after the first check-in.'
                  : '${clockTime(c.todayEntries.first.activityAt ?? c.todayEntries.first.submittedAt)} · Saved locally on this device.',
            ),
          ];
          if (constraints.maxWidth < 650) {
            return Column(
              children: [
                Row(
                  children: [
                    Expanded(child: items[0]),
                    const SizedBox(width: 12),
                    Expanded(child: items[1]),
                  ],
                ),
                const SizedBox(height: 12),
                items[2],
              ],
            );
          }
          return Row(
            children: [
              for (final item in items.indexed) ...[
                if (item.$1 > 0) const SizedBox(width: 16),
                Expanded(child: item.$2),
              ],
            ],
          );
        },
      ),
    ],
  );

  Widget _directedSurveyInbox() {
    final repository = directedSurveyRepository;
    final initialization = directedSurveyInitialization;
    if (repository == null || initialization == null) {
      return const SizedBox.shrink();
    }
    return FutureBuilder<void>(
      future: initialization,
      builder: (context, initialized) {
        if (initialized.hasError) {
          return _notice(
            Icons.cloud_off_outlined,
            'Assigned surveys could not be loaded. Your self-reports remain available.',
          );
        }
        if (initialized.connectionState != ConnectionState.done) {
          return const _Panel(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          );
        }
        return StreamBuilder<List<DirectedSurveyAssignment>>(
          stream: repository.watchAssignments(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _notice(
                Icons.cloud_off_outlined,
                'Assigned surveys could not be refreshed. Please try again later.',
              );
            }
            final pending =
                (snapshot.data ?? const <DirectedSurveyAssignment>[])
                    .where((assignment) => assignment.status == 'pending')
                    .toList();
            if (pending.isEmpty) return const SizedBox.shrink();
            return _Panel(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.assignment_outlined, color: green),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'Assigned Surveys',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        _Pill(
                          label: '${pending.length} PENDING',
                          color: pale,
                          textColor: green,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (final assignment in pending) ...[
                      const Divider(),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: assignment.overdue
                              ? const Color(0xFFF9E3DF)
                              : pale,
                          child: Icon(
                            assignment.overdue
                                ? Icons.priority_high_rounded
                                : Icons.fact_check_outlined,
                            color: assignment.overdue
                                ? const Color(0xFF9D4037)
                                : green,
                          ),
                        ),
                        title: Text(assignment.surveyName),
                        subtitle: Text(
                          '${assignment.studyName} · ${assignment.questions.length} questions\n'
                          'Due ${_dateLabel(assignment.dueAt)} at ${clockTime(assignment.dueAt.toLocal())}',
                        ),
                        isThreeLine: true,
                        trailing: FilledButton(
                          onPressed: () => _directedSurvey(assignment),
                          child: const Text('Start'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _hero() {
    final next = c.nextReminder;
    final promptIsOpen = next != null && !next.isAfter(c.now);
    final nextIsRequired =
        next != null && c.isManagedMinute(next.hour * 60 + next.minute);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: ink,
        borderRadius: BorderRadius.circular(24),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 600;
          final text = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.circle, size: 6, color: Color(0xFFCEE5A0)),
                  SizedBox(width: 8),
                  Text(
                    'A MOMENT FOR YOURSELF',
                    style: TextStyle(
                      fontSize: 10,
                      letterSpacing: 2,
                      color: Color(0xFFC5D6CA),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Text(
                'Notice the moment.\nUnderstand your day.',
                style: TextStyle(
                  fontSize: compact ? 25 : 31,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                  height: 1.35,
                  letterSpacing: -1,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Capture what you are doing now, or add an activity that happened earlier.',
                style: TextStyle(
                  color: Color(0xFFC5D6CA),
                  height: 1.8,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 25),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: c.storageFailed
                        ? null
                        : () => _question(c.manualPrompt()),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFD9E8B8),
                      foregroundColor: ink,
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: const Text('Check In Now'),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.storageFailed ? null : _addPastActivity,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF8DA59B)),
                      padding: const EdgeInsets.symmetric(horizontal: 22),
                    ),
                    icon: const Icon(Icons.history_rounded, size: 19),
                    label: const Text('Add Past Activity'),
                  ),
                ],
              ),
            ],
          );
          final time = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                promptIsOpen
                    ? nextIsRequired
                          ? 'Current Required Prompt'
                          : 'Current Personal Reminder'
                    : nextIsRequired
                    ? 'Next Required Prompt'
                    : 'Next Personal Reminder',
                style: const TextStyle(color: Color(0xFFC5D6CA), fontSize: 12),
              ),
              const SizedBox(height: 4),
              Text(
                next == null ? '— —' : clockTime(next),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 48,
                  fontWeight: FontWeight.w300,
                  letterSpacing: -2,
                ),
              ),
              Text(
                next == null
                    ? 'No study prompts are configured'
                    : promptIsOpen
                    ? 'Reporting window is open · Local time'
                    : '${sameDay(next, c.now) ? 'Today' : 'Tomorrow'} · Local time',
                style: const TextStyle(color: Color(0xFFC5D6CA), fontSize: 11),
              ),
            ],
          );
          return Stack(
            children: [
              Positioned(
                right: -35,
                top: -35,
                width: 270,
                height: 300,
                child: ExcludeSemantics(
                  child: CustomPaint(painter: _OrbitPainter()),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(compact ? 25 : 34),
                child: compact
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          text,
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Divider(color: Color(0xFF486359)),
                          ),
                          time,
                        ],
                      )
                    : Row(
                        children: [
                          Expanded(flex: 3, child: text),
                          const SizedBox(width: 20),
                          Expanded(
                            flex: 2,
                            child: Align(
                              alignment: Alignment.center,
                              child: time,
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _stat(
    String label,
    String value,
    String unit,
    IconData icon,
    String note,
  ) => _Panel(
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: muted),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: unit.isEmpty ? 23 : 30,
                  fontWeight: FontWeight.w500,
                  height: 1.25,
                ),
              ),
            ),
            if (unit.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 3),
                child: Text(
                  unit,
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          note,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: muted, fontSize: 10, height: 1.4),
        ),
      ],
    ),
  );

  Widget _scheduleCard() => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle("Today's Prompt Schedule"),
        const Text(
          'Required times are locked by the study team. Personal reminders are added by the participant and appear in the same daily timeline.',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 20),
        for (final reminder in c.reminders) _scheduleRow(reminder),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              c.systemGranted
                  ? Icons.notifications_active_outlined
                  : Icons.desktop_windows_outlined,
              size: 14,
              color: muted,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                c.systemGranted
                    ? 'System notifications are enabled, so prompts can arrive when the app is closed.'
                    : 'In-app prompts are active only while Ubi Health is open.',
                style: const TextStyle(color: muted, fontSize: 11),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _scheduleRow(Reminder reminder) {
    final date = reminder.onDay(c.now);
    final next = c.nextReminder;
    final isNext = next != null && sameDay(next, c.now) && next == date;
    final past = date.isBefore(c.now);
    final completed = c.todayEntries.any(
      (entry) => entry.reminderMinute == reminder.minute,
    );
    final windowOpen =
        past && c.now.difference(date) <= c.protocol.responseWindow;
    final status = completed
        ? 'Completed'
        : windowOpen
        ? 'Due now'
        : past
        ? reminder.managed
              ? 'Missed'
              : 'Passed'
        : isNext
        ? 'Next'
        : 'Scheduled';
    final statusColor = completed || windowOpen || isNext
        ? green
        : reminder.managed && status == 'Missed'
        ? const Color(0xFF9A6546)
        : muted;
    final definition = c.protocol.forMinute(reminder.minute);
    final title = definition?.name ?? 'Personal reminder';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: completed || windowOpen || isNext ? pale : canvas,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            reminder.managed
                ? reminder.minute < 720
                      ? Icons.wb_sunny_outlined
                      : reminder.minute < 1080
                      ? Icons.wb_cloudy_outlined
                      : Icons.nightlight_outlined
                : Icons.person_outline_rounded,
            size: 18,
            color: completed || windowOpen || isNext ? green : muted,
          ),
          const SizedBox(width: 12),
          Text(
            minuteLabel(reminder.minute),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(color: muted, fontSize: 11),
            ),
          ),
          Text(
            status,
            style: TextStyle(
              color: statusColor,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _recentCard() => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Recent Responses'),
        const Text(
          'Your latest saved answers, including how each check-in was opened and when it was submitted.',
          style: TextStyle(color: muted, fontSize: 12),
        ),
        const SizedBox(height: 18),
        if (c.entries.isEmpty)
          _emptyState()
        else ...[
          for (final entry in c.entries.take(3)) _entryRow(entry),
          const SizedBox(height: 12),
          const Text(
            'EMA responses describe your experience in the moment. There are no right or wrong answers.',
            style: TextStyle(color: muted, fontSize: 11),
          ),
        ],
      ],
    ),
  );

  Widget _emptyState() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Center(
      child: Column(
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: const BoxDecoration(
              color: pale,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.spa_outlined, color: green, size: 26),
          ),
          const SizedBox(height: 15),
          const Text(
            'Your timeline starts here',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 6),
          const Text(
            'Complete a check-in and the response, source, date, and time will appear here.',
            style: TextStyle(color: muted, fontSize: 11),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: c.storageFailed
                ? null
                : () => _question(c.manualPrompt()),
            child: const Text(
              'Start my first check-in →',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _entryRow(EmaEntry entry) {
    final activityAt = entry.activityAt ?? entry.submittedAt;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: entry.isDemo ? const Color(0xFFF3EFE4) : pale,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(
              activityIcons[entry.activity] ?? Icons.more_horiz,
              color: entry.isDemo ? const Color(0xFF8D7C4B) : green,
              size: 21,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${entry.sourceLabel} · ${activityAt.month}/${activityAt.day}',
                  style: const TextStyle(color: muted, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            clockTime(activityAt),
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _demoCard() => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: const Color(0xFFEEEFDF),
      borderRadius: BorderRadius.circular(18),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final explanation = Row(
          children: [
            const Icon(
              Icons.auto_awesome_outlined,
              color: Color(0xFF7C8055),
              size: 23,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Try the prompt flows now',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    c.demoAt == null
                        ? 'Test either a scheduled check-in or an AI-selected sensor question. Demo responses are labeled separately.'
                        : 'Demo prompt in ${math.max(0, c.demoAt!.difference(c.now).inSeconds)} seconds. Keep this window open.',
                    style: const TextStyle(
                      color: Color(0xFF80836B),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
        final buttons = Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: c.pendingSensorPrompt != null || c.storageFailed
                  ? null
                  : c.startSensorDemo,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFD1D5BC)),
              ),
              icon: const Icon(Icons.sensors_rounded, size: 17),
              label: const Text(
                'Try AI Sensor Survey',
                style: TextStyle(fontSize: 12),
              ),
            ),
            OutlinedButton.icon(
              onPressed: c.demoAt != null || c.storageFailed
                  ? null
                  : c.startDemo,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFD1D5BC)),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 17),
              label: Text(
                c.demoAt == null ? 'Try Scheduled Prompt' : 'Waiting…',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        );
        return constraints.maxWidth < 550
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [explanation, const SizedBox(height: 14), buttons],
              )
            : Row(
                children: [
                  Expanded(child: explanation),
                  const SizedBox(width: 20),
                  buttons,
                ],
              );
      },
    ),
  );

  Widget _records() {
    final records = c.entries
        .where((entry) => showDemoRecords || !entry.isDemo)
        .toList();
    final sensorRecords = c.sensorConfirmations
        .where((entry) => showDemoRecords || !entry.demo)
        .toList();
    final inferenceRecords = c.sensorInferenceAudit
        .where((entry) => showDemoRecords || !entry.demo)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _recentCard(),
        const SizedBox(height: 18),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle('EMA Check-in History'),
              const SizedBox(height: 8),
              const Text(
                'This section lists standard scheduled and manual EMA check-ins. Sensor confirmation answers are listed separately below.',
                style: TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    label: const Text(
                      'Include demo responses',
                      style: TextStyle(fontSize: 12),
                    ),
                    selected: showDemoRecords,
                    onSelected: (value) =>
                        setState(() => showDemoRecords = value),
                  ),
                  OutlinedButton.icon(
                    onPressed: records.isEmpty
                        ? null
                        : () async {
                            try {
                              await Clipboard.setData(
                                ClipboardData(text: entriesCsv(records)),
                              );
                              message(
                                'Copied ${records.length} responses as CSV. Paste them into a spreadsheet or text file.',
                              );
                            } catch (_) {
                              message(
                                'The CSV could not be copied. Please try again.',
                              );
                            }
                          },
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: const Text(
                      'Copy CSV',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  Text(
                    '${records.length} ${records.length == 1 ? 'check-in' : 'check-ins'}',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (records.isEmpty)
                _emptyState()
              else
                for (final entry in records) ...[
                  _entryRow(entry),
                  const Divider(height: 1),
                ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle('Sensor Confirmation History'),
              const SizedBox(height: 8),
              const Text(
                'These are answers to AI-selected activity questions. Confidence is hidden while answering, then retained and displayed here for research testing and audit.',
                style: TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              Text(
                '${sensorRecords.length} sensor ${sensorRecords.length == 1 ? 'response' : 'responses'}',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 12),
              if (sensorRecords.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: canvas,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    'No sensor confirmation responses have been saved yet.',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                )
              else
                for (final confirmation in sensorRecords) ...[
                  _sensorConfirmationRow(confirmation),
                  const Divider(height: 1),
                ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle('Sensor Model Decision Audit'),
              const SizedBox(height: 8),
              const Text(
                'Every model event is retained here, including events that were not asked. Repeated activities remain separate time-stamped events, making the confidence threshold and daily burden cap auditable.',
                style: TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              Text(
                '${inferenceRecords.length} model ${inferenceRecords.length == 1 ? 'event' : 'events'}',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              const SizedBox(height: 12),
              if (inferenceRecords.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: canvas,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    'No model decisions have been recorded yet.',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                )
              else
                for (final inference in inferenceRecords) ...[
                  _sensorInferenceRow(inference),
                  const Divider(height: 1),
                ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        _notice(
          Icons.lock_outline,
          'Built-in demo answers are stored only on this device and are never uploaded. Answers to real Firestore sensor prompts are saved locally first and then synchronized back to the participant\'s Firestore inbox. Do not collect sensitive study data in this demo build.',
        ),
      ],
    );
  }

  Widget _sensorConfirmationRow(SensorConfirmation confirmation) {
    final answer = switch (confirmation.answer) {
      SensorConfirmationAnswer.confirmed => 'Yes',
      SensorConfirmationAnswer.rejected => 'No',
      SensorConfirmationAnswer.unsure => 'I am not sure',
    };
    final reportedTime = confirmation.reportedActivityAt == null
        ? ''
        : ' · reported time ${clockTime(confirmation.reportedActivityAt!)}';
    final status = confirmation.demo
        ? 'DEMO · LOCAL ONLY'
        : confirmation.synced
        ? 'FIRESTORE SYNCED'
        : 'SAVED LOCALLY';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 15),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(
              color: pale,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.sensors_rounded, color: green, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  confirmation.activityLabel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(
                  '$answer$reportedTime',
                  style: const TextStyle(color: ink, fontSize: 12),
                ),
                const SizedBox(height: 3),
                Text(
                  'Model confidence ${(confirmation.modelConfidence * 100).toStringAsFixed(0)}% · Answered ${_dateLabel(confirmation.answeredAt)} at ${clockTime(confirmation.answeredAt)} · ${confirmation.modelVersion}',
                  style: const TextStyle(color: muted, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _Pill(label: status),
        ],
      ),
    );
  }

  Widget _sensorInferenceRow(SensorInferencePrompt inference) {
    final answered = c.sensorConfirmations.any(
      (item) => item.promptId == inference.id,
    );
    final status = inference.selectedForQuestion
        ? answered
              ? 'ASKED · ANSWERED'
              : 'ASKED · PENDING'
        : switch (inference.selectionReason) {
            'below_confidence_band' => 'NOT ASKED · BELOW BAND',
            'above_confidence_band' => 'NOT ASKED · ABOVE BAND',
            'daily_question_cap' => 'NOT ASKED · DAILY CAP',
            _ => 'NOT ASKED',
          };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${inference.activityLabel} · ${clockTime(inference.detectedAt)}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'Confidence ${(inference.confidence * 100).toStringAsFixed(0)}% · ${inference.modelVersion}',
                  style: const TextStyle(color: muted, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _Pill(label: status),
        ],
      ),
    );
  }

  Widget _settings() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _scheduleCard(),
      const SizedBox(height: 20),
      _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Study-Managed Schedule',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 7),
            const Text(
              'These reporting times are part of the study protocol. Participants can view the schedule but cannot edit, pause, or remove a required prompt.',
              style: TextStyle(color: muted, fontSize: 12, height: 1.6),
            ),
            const SizedBox(height: 14),
            const Row(
              children: [
                Icon(Icons.lock_outline_rounded, size: 17, color: green),
                SizedBox(width: 8),
                _Pill(label: 'LOCKED FOR PARTICIPANTS'),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              'Protocol ${c.protocol.protocolVersion} · ${c.protocol.responseWindowMinutes}-minute response window. The app checks Firestore at launch, when returning to the foreground, and when refreshed.',
              style: const TextStyle(color: muted, fontSize: 11, height: 1.6),
            ),
            if (c.pendingProtocol != null) ...[
              const SizedBox(height: 6),
              Text(
                'Protocol ${c.pendingProtocol!.protocolVersion} is cached and will take effect on ${_dateLabel(c.pendingProtocol!.effectiveFrom!)}.',
                style: const TextStyle(color: green, fontSize: 11, height: 1.6),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 20),
      _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Personal Reminders',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Add optional times that help you remember to check in. These do not replace or change required study prompts.',
                        style: TextStyle(
                          color: muted,
                          fontSize: 12,
                          height: 1.6,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Switch(
                  value: c.personalRemindersEnabled,
                  onChanged: busy || c.storageFailed
                      ? null
                      : (value) =>
                            _savePersonalSchedule(c.personalReminders, value),
                ),
              ],
            ),
            const SizedBox(height: 22),
            if (c.personalReminders.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: canvas,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.alarm_add_outlined, color: muted, size: 21),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'No personal reminders yet. Your required study schedule remains active.',
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              )
            else
              for (final reminder in c.personalReminders)
                _personalReminderRow(reminder),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: busy || c.storageFailed
                  ? null
                  : () => _pickPersonalTime(),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add Personal Reminder'),
            ),
            const SizedBox(height: 14),
            const Text(
              'Up to eight personal reminders can be added. They may be edited, paused, or deleted at any time without affecting the study protocol.',
              style: TextStyle(color: muted, fontSize: 11, height: 1.6),
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(
              'System Notifications',
              trailing: _Pill(
                label: c.systemGranted ? 'ENABLED' : 'NOT ENABLED',
              ),
            ),
            const SizedBox(height: 10),
            Text(
              c.notifications.supported
                  ? 'Allowing notifications lets the operating system deliver prompts while Ubi Health is closed. Tapping a notification opens the check-in. Do Not Disturb, sleep, and Android battery policies may delay delivery.'
                  : 'This platform supports in-app prompts only, so Ubi Health must remain open. Native macOS, iOS, and Android builds also support system notifications.',
              style: const TextStyle(color: muted, fontSize: 12, height: 1.8),
            ),
            const SizedBox(height: 18),
            OutlinedButton.icon(
              onPressed: busy || !c.notifications.supported
                  ? null
                  : _permission,
              icon: const Icon(Icons.notifications_active_outlined, size: 18),
              label: Text(
                c.systemGranted
                    ? 'Check Notification Access'
                    : 'Enable System Notifications',
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      _demoCard(),
      const SizedBox(height: 20),
      _notice(
        Icons.info_outline,
        'Demo participant: P001. Required times can only be changed by the research team through the study protocol. Each prompt accepts one activity response; an unanswered prompt is shown as missed after its response window closes.',
      ),
    ],
  );

  Widget _personalReminderRow(Reminder reminder) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    decoration: BoxDecoration(
      color: canvas,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      children: [
        Expanded(
          child: TextButton(
            onPressed: busy || c.storageFailed
                ? null
                : () => _pickPersonalTime(reminder),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    minuteLabel(reminder.minute),
                    style: const TextStyle(
                      color: green,
                      fontSize: 24,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const Text(
                    'Optional personal reminder',
                    style: TextStyle(color: muted, fontSize: 10),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Edit personal reminder',
          onPressed: busy || c.storageFailed
              ? null
              : () => _pickPersonalTime(reminder),
          icon: const Icon(Icons.edit_outlined, size: 19, color: muted),
        ),
        Switch(
          value: reminder.enabled,
          onChanged: busy || c.storageFailed
              ? null
              : (value) => _savePersonalSchedule(
                  c.personalReminders
                      .map(
                        (item) => item == reminder
                            ? Reminder(item.minute, enabled: value)
                            : item,
                      )
                      .toList(),
                  c.personalRemindersEnabled,
                ),
        ),
        IconButton(
          tooltip: 'Delete personal reminder',
          onPressed: busy || c.storageFailed
              ? null
              : () => _savePersonalSchedule(
                  c.personalReminders
                      .where((item) => item != reminder)
                      .toList(),
                  c.personalRemindersEnabled,
                ),
          icon: const Icon(Icons.close_rounded, color: muted, size: 19),
        ),
      ],
    ),
  );

  Widget _notice(IconData icon, String text) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFFF0F0E8),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: muted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: muted, fontSize: 11, height: 1.7),
          ),
        ),
      ],
    ),
  );
}

const activityIcons = {
  'sitting': Icons.chair_outlined,
  'standing': Icons.accessibility_new_rounded,
  'walking': Icons.directions_walk_rounded,
  'exercise': Icons.fitness_center_rounded,
  'eating': Icons.restaurant_rounded,
  'working': Icons.laptop_mac_rounded,
  'resting': Icons.weekend_outlined,
  'other': Icons.more_horiz_rounded,
};

class DirectedSurveyDialog extends StatefulWidget {
  const DirectedSurveyDialog({
    super.key,
    required this.repository,
    required this.assignment,
  });

  final DirectedSurveyRepository repository;
  final DirectedSurveyAssignment assignment;

  @override
  State<DirectedSurveyDialog> createState() => _DirectedSurveyDialogState();
}

class _DirectedSurveyDialogState extends State<DirectedSurveyDialog> {
  final startedAt = DateTime.now();
  final Map<String, List<TimeOfDay>> times = {};
  final Map<String, bool> occurred = {};
  final Map<String, String> writtenAnswers = {};
  bool saving = false;
  String? error;

  Future<void> _pickTime(
    DirectedSurveyQuestion question, {
    required bool multiple,
  }) async {
    final existing = times[question.id] ?? const <TimeOfDay>[];
    final selected = await showTimePicker(
      context: context,
      initialTime: existing.isEmpty ? TimeOfDay.now() : existing.last,
      helpText: multiple ? 'Add another activity time' : 'Activity time',
    );
    if (!mounted || selected == null) return;
    setState(() {
      final values = multiple ? List<TimeOfDay>.from(existing) : <TimeOfDay>[];
      if (!values.any(
        (time) => time.hour == selected.hour && time.minute == selected.minute,
      )) {
        values.add(selected);
      }
      values.sort(
        (a, b) => (a.hour * 60 + a.minute).compareTo(b.hour * 60 + b.minute),
      );
      times[question.id] = values;
      error = null;
    });
  }

  void _removeTime(DirectedSurveyQuestion question, TimeOfDay time) {
    setState(() {
      times[question.id]?.removeWhere(
        (item) => item.hour == time.hour && item.minute == time.minute,
      );
    });
  }

  bool _valid(DirectedSurveyQuestion question) {
    if (question.responseType == 'short_text') {
      return writtenAnswers[question.id]?.trim().isNotEmpty == true;
    }
    final values = times[question.id] ?? const <TimeOfDay>[];
    if (question.responseType == 'yes_no_time') {
      final value = occurred[question.id];
      return value != null && (value == false || values.isNotEmpty);
    }
    return values.isNotEmpty;
  }

  Future<void> _submit() async {
    final invalid = widget.assignment.questions.where((item) => !_valid(item));
    if (invalid.isNotEmpty) {
      setState(() {
        error = 'Answer every question before submitting the survey.';
      });
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    final day = widget.assignment.dueAt.toLocal();
    try {
      await widget.repository.submit(
        assignment: widget.assignment,
        startedAt: startedAt,
        answers: [
          for (final question in widget.assignment.questions)
            DirectedSurveyAnswer(
              questionId: question.id,
              variableName: question.variableName,
              responseType: question.responseType,
              text: question.responseType == 'short_text'
                  ? writtenAnswers[question.id]?.trim()
                  : null,
              occurred: question.responseType == 'yes_no_time'
                  ? occurred[question.id]
                  : null,
              reportedTimes:
                  (occurred[question.id] == false
                          ? const <TimeOfDay>[]
                          : times[question.id] ?? const <TimeOfDay>[])
                      .map(
                        (time) => DateTime(
                          day.year,
                          day.month,
                          day.day,
                          time.hour,
                          time.minute,
                        ),
                      )
                      .toList(),
            ),
        ],
      );
      if (mounted) Navigator.pop(context, true);
    } catch (exception) {
      if (mounted) {
        setState(() {
          saving = false;
          error = 'The survey could not be submitted. Please try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.assignment.surveyName),
        const SizedBox(height: 4),
        Text(
          widget.assignment.studyName,
          style: const TextStyle(
            color: muted,
            fontSize: 13,
            fontWeight: FontWeight.normal,
          ),
        ),
      ],
    ),
    content: SizedBox(
      width: 700,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Answer each question below. When asked for activity times, enter your best estimate.',
              style: TextStyle(color: muted),
            ),
            const SizedBox(height: 16),
            for (final item in widget.assignment.questions.indexed)
              _questionCard(item.$1 + 1, item.$2),
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(error!, style: const TextStyle(color: Colors.red)),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.pop(context, false),
        child: const Text('Not Now'),
      ),
      FilledButton.icon(
        onPressed: saving ? null : _submit,
        icon: const Icon(Icons.cloud_upload_outlined),
        label: Text(saving ? 'Submitting…' : 'Submit Survey'),
      ),
    ],
  );

  Widget _questionCard(int number, DirectedSurveyQuestion question) {
    final values = times[question.id] ?? const <TimeOfDay>[];
    final multiple = question.responseType == 'multiple_times';
    final yesNo = question.responseType == 'yes_no_time';
    final shortText = question.responseType == 'short_text';
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$number. ${question.prompt}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            if (shortText)
              TextFormField(
                key: ValueKey(question.id),
                initialValue: writtenAnswers[question.id],
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Your answer'),
                enabled: !saving,
                onChanged: (value) => setState(() {
                  writtenAnswers[question.id] = value;
                  error = null;
                }),
              ),
            if (yesNo)
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Yes')),
                  ButtonSegment(value: false, label: Text('No')),
                ],
                selected: occurred[question.id] == null
                    ? const <bool>{}
                    : {occurred[question.id]!},
                emptySelectionAllowed: true,
                onSelectionChanged: (selection) => setState(() {
                  if (selection.isEmpty) {
                    occurred.remove(question.id);
                  } else {
                    occurred[question.id] = selection.first;
                    if (!selection.first) times.remove(question.id);
                  }
                  error = null;
                }),
              ),
            if (!shortText && (!yesNo || occurred[question.id] == true)) ...[
              if (yesNo) const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final time in values)
                    InputChip(
                      label: Text(time.format(context)),
                      onDeleted: () => _removeTime(question, time),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => _pickTime(question, multiple: multiple),
                    icon: Icon(
                      multiple || values.isEmpty
                          ? Icons.add_alarm_outlined
                          : Icons.edit_calendar_outlined,
                    ),
                    label: Text(
                      multiple
                          ? 'Add Time'
                          : values.isEmpty
                          ? 'Select Time'
                          : 'Change Time',
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class SensorConfirmationDialog extends StatefulWidget {
  const SensorConfirmationDialog({
    super.key,
    required this.controller,
    required this.prompt,
  });

  final EmaController controller;
  final SensorInferencePrompt prompt;

  @override
  State<SensorConfirmationDialog> createState() =>
      _SensorConfirmationDialogState();
}

class _SensorConfirmationDialogState extends State<SensorConfirmationDialog> {
  SensorConfirmationAnswer? answer;
  DateTime? activityAt;
  bool saving = false;
  String? error;

  Future<void> _pickTime() async {
    final initial = activityAt == null
        ? const TimeOfDay(hour: 12, minute: 0)
        : TimeOfDay.fromDateTime(activityAt!);
    final selected = await showTimePicker(
      context: context,
      initialTime: initial,
      initialEntryMode: TimePickerEntryMode.input,
      helpText: 'Approximate activity start time',
      cancelText: 'Cancel',
      confirmText: 'Use this time',
      hourLabelText: 'Hour',
      minuteLabelText: 'Minute',
    );
    if (selected == null || !mounted) return;
    final day = widget.prompt.detectedAt;
    setState(() {
      activityAt = DateTime(
        day.year,
        day.month,
        day.day,
        selected.hour,
        selected.minute,
      );
      error = null;
    });
  }

  Future<void> _submit() async {
    if (saving || answer == null) return;
    if (answer == SensorConfirmationAnswer.confirmed && activityAt == null) {
      setState(() => error = 'Please enter the approximate activity time.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.controller.submitSensorConfirmation(
        widget.prompt,
        answer!,
        activityAt,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = 'The answer could not be saved. Your selection is still here, so you can try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.prompt.activityLabel;
    final progress = widget.controller.sensorSurveyProgress(widget.prompt);
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 510),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _Pill(
                      label: widget.prompt.demo
                          ? 'AI DEMO · QUESTION ${progress.current}/${progress.total}'
                          : 'QUESTION ${progress.current}/${progress.total}',
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Answer later',
                      onPressed: saving
                          ? null
                          : () => Navigator.pop(context, false),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: muted,
                        size: 21,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Did $label happen around ${clockTime(widget.prompt.detectedAt)}?',
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.8,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'This question refers to one possible sensor event. The same activity may appear more than once at different times. Confirming each event helps the research team evaluate the model.',
                  style: TextStyle(color: muted, fontSize: 12, height: 1.6),
                ),
                const SizedBox(height: 22),
                RadioGroup<SensorConfirmationAnswer>(
                  groupValue: answer,
                  onChanged: saving
                      ? (_) {}
                      : (value) => setState(() {
                          answer = value;
                          if (value != SensorConfirmationAnswer.confirmed) {
                            activityAt = null;
                          }
                          error = null;
                        }),
                  child: Column(
                    children: [
                      for (final option in const [
                        (SensorConfirmationAnswer.confirmed, 'Yes'),
                        (SensorConfirmationAnswer.rejected, 'No'),
                        (SensorConfirmationAnswer.unsure, 'I am not sure'),
                      ])
                        RadioListTile<SensorConfirmationAnswer>(
                          value: option.$1,
                          enabled: !saving,
                          title: Text(option.$2),
                          contentPadding: EdgeInsets.zero,
                          activeColor: green,
                        ),
                    ],
                  ),
                ),
                if (answer == SensorConfirmationAnswer.confirmed) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'About what time did it start?',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: saving ? null : _pickTime,
                      icon: const Icon(Icons.schedule_rounded, size: 19),
                      label: Text(
                        activityAt == null
                            ? 'Choose approximate time'
                            : clockTime(activityAt!),
                      ),
                    ),
                  ),
                ],
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error!,
                      style: const TextStyle(
                        color: Color(0xFFB04B3F),
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: saving || answer == null ? null : _submit,
                    child: Text(saving ? 'Saving…' : 'Save Confirmation'),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: TextButton(
                    onPressed: saving
                        ? null
                        : () => Navigator.pop(context, false),
                    child: const Text(
                      'Answer later',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                ),
                const Center(
                  child: Text(
                    'The model confidence is hidden to avoid influencing your answer.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted, fontSize: 10),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CheckInDialog extends StatefulWidget {
  const CheckInDialog({
    super.key,
    required this.controller,
    required this.prompt,
  });
  final EmaController controller;
  final EmaPrompt prompt;
  @override
  State<CheckInDialog> createState() => _CheckInDialogState();
}

class _CheckInDialogState extends State<CheckInDialog> {
  String? activity;
  final other = TextEditingController();
  bool saving = false;
  String? error;

  @override
  void dispose() {
    other.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (saving || activity == null) return;
    if (activity == 'other' && other.text.trim().isEmpty) {
      setState(() => error = 'Describe what you are doing before saving.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.controller.submit(widget.prompt, activity!, other.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = 'The response could not be saved. Your answer is still here, so you can try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final requiredPrompt = widget.prompt.requiredByStudy;
    final isSelfReport = widget.prompt.source == 'self_report';
    final activityAt = widget.prompt.activityAt ?? widget.prompt.openedAt;
    final scheduledMinute = widget.prompt.reminderMinute;
    final contextLabel = requiredPrompt
        ? 'Required study prompt${scheduledMinute == null ? '' : ' · Scheduled ${minuteLabel(scheduledMinute)}'}'
        : widget.prompt.source == 'demo'
        ? 'Demo check-in'
        : isSelfReport
        ? 'Participant-added report'
        : scheduledMinute != null
        ? 'Personal reminder · Scheduled ${minuteLabel(scheduledMinute)}'
        : 'Voluntary check-in';
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 510),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    _Pill(
                      label: requiredPrompt
                          ? 'REQUIRED STUDY PROMPT'
                          : isSelfReport
                          ? 'PAST ACTIVITY'
                          : 'MOMENT CHECK-IN',
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Skip this prompt',
                      onPressed: saving
                          ? null
                          : () => Navigator.pop(context, false),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: muted,
                        size: 21,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  isSelfReport
                      ? 'What were you doing then?'
                      : 'What are you doing right now?',
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.8,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${activityAt.month}/${activityAt.day} at ${clockTime(activityAt)} · $contextLabel · Choose one activity',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
                const SizedBox(height: 24),
                LayoutBuilder(
                  builder: (context, constraints) => Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final option in activityLabels.entries)
                        SizedBox(
                          width: (constraints.maxWidth - 12) / 2,
                          child: Semantics(
                            selected: activity == option.key,
                            button: true,
                            child: Material(
                              color: activity == option.key ? pale : canvas,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(15),
                                side: BorderSide(
                                  color: activity == option.key ? green : line,
                                  width: 1,
                                ),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(15),
                                onTap: saving
                                    ? null
                                    : () => setState(() {
                                        activity = option.key;
                                        error = null;
                                      }),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 18,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        activityIcons[option.key],
                                        color: activity == option.key
                                            ? green
                                            : muted,
                                        size: 23,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          option.value,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: activity == option.key
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                            color: activity == option.key
                                                ? green
                                                : ink,
                                          ),
                                        ),
                                      ),
                                      if (activity == option.key)
                                        const Icon(
                                          Icons.check_circle,
                                          color: green,
                                          size: 15,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (activity == 'other') ...[
                  const SizedBox(height: 18),
                  TextField(
                    controller: other,
                    enabled: !saving,
                    autofocus: true,
                    maxLength: 160,
                    minLines: 2,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'What are you doing?',
                      hintText: 'For example: walking the dog, playing guitar, waiting for a bus…',
                    ),
                  ),
                ],
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error!,
                      style: const TextStyle(
                        color: Color(0xFFB04B3F),
                        fontSize: 12,
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: saving || activity == null ? null : _submit,
                    child: Text(saving ? 'Saving…' : 'Save Response'),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: TextButton(
                    onPressed: saving
                        ? null
                        : () => Navigator.pop(context, false),
                    child: const Text(
                      'Skip for now',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                ),
                const Center(
                  child: Text(
                    'There are no right or wrong answers. Choose what best fits this moment.',
                    style: TextStyle(color: muted, fontSize: 10),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();
  @override
  Widget build(BuildContext context) => const Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.spa_rounded, color: green, size: 27),
      SizedBox(width: 9),
      Text(
        'ubi',
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: -1.5,
        ),
      ),
      SizedBox(width: 4),
      Text(
        'health',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w400),
      ),
    ],
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.padding = const EdgeInsets.all(24)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: line),
    ),
    child: child,
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, this.color = pale, this.textColor = green});
  final String label;
  final Color color;
  final Color textColor;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 9,
        letterSpacing: .8,
        fontWeight: FontWeight.w600,
        color: textColor,
      ),
    ),
  );
}

Widget _sectionTitle(String text, {Widget? trailing}) => Row(
  children: [
    Expanded(
      child: Text(
        text,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ),
    ?trailing,
  ],
);

class _OrbitPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * .8, size.height * .45);
    final paint = Paint()
      ..color = const Color(0xFF9FBF9F).withValues(alpha: .13)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var radius = 45.0; radius < 260; radius += 32) {
      canvas.drawCircle(center, radius, paint);
    }
    canvas.drawCircle(
      Offset(size.width * .58, size.height * .16),
      9,
      Paint()..color = const Color(0xFFD9E8B8).withValues(alpha: .55),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
