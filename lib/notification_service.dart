import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'ema_data.dart';

class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool ready = false;
  bool get supported =>
      !kIsWeb &&
      [
        TargetPlatform.macOS,
        TargetPlatform.iOS,
        TargetPlatform.android,
      ].contains(defaultTargetPlatform);
  bool get localSensorFallbackSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  static const details = NotificationDetails(
    android: AndroidNotificationDetails(
      'ema_checkins',
      'EMA check-ins',
      channelDescription: 'Daily activity check-in reminders',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: false,
      presentSound: false,
      presentBanner: false,
      presentList: false,
    ),
    macOS: DarwinNotificationDetails(
      presentAlert: false,
      presentSound: false,
      presentBanner: false,
      presentList: false,
    ),
  );

  static const sensorDetails = NotificationDetails(
    macOS: DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
      presentBanner: true,
      presentList: true,
    ),
  );

  Future<String?> initialize(void Function(String) onTap) async {
    if (!supported) return null;
    tzdata.initializeTimeZones();
    await _setTimezone();
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_ubi'),
        iOS: darwin,
        macOS: darwin,
      ),
      onDidReceiveNotificationResponse: (response) {
        if (response.payload != null) onTap(response.payload!);
      },
    );
    ready = true;
    final launch = await _plugin.getNotificationAppLaunchDetails();
    return launch?.didNotificationLaunchApp == true
        ? launch?.notificationResponse?.payload
        : null;
  }

  Future<void> _setTimezone() async {
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone.identifier));
  }

  Future<bool> permitted() async {
    if (!ready) return false;
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      return (await _plugin
                  .resolvePlatformSpecificImplementation<
                    MacOSFlutterLocalNotificationsPlugin
                  >()
                  ?.checkPermissions())
              ?.isEnabled ??
          false;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return (await _plugin
                  .resolvePlatformSpecificImplementation<
                    IOSFlutterLocalNotificationsPlugin
                  >()
                  ?.checkPermissions())
              ?.isEnabled ??
          false;
    }
    return await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.areNotificationsEnabled() ??
        false;
  }

  Future<bool> requestPermission() async {
    if (!ready) return false;
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      return await _plugin
              .resolvePlatformSpecificImplementation<
                MacOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: false, sound: true) ??
          false;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return await _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: false, sound: true) ??
          false;
    }
    return await _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission() ??
        false;
  }

  Future<void> sync(List<Reminder> reminders, bool enabled) async {
    if (!ready) return;
    await _setTimezone();
    // Only cancel our recurring requests; keep any ten-second demo request.
    final pending = await _plugin.pendingNotificationRequests();
    for (final request in pending.where((item) => item.id < 1440)) {
      await _plugin.cancel(id: request.id);
    }
    if (!enabled || !await permitted()) return;
    final now = tz.TZDateTime.now(tz.local);
    for (final reminder in reminders.where((item) => item.enabled)) {
      var date = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day,
        reminder.minute ~/ 60,
        reminder.minute % 60,
      );
      if (!date.isAfter(now)) {
        date = tz.TZDateTime(
          tz.local,
          now.year,
          now.month,
          now.day + 1,
          reminder.minute ~/ 60,
          reminder.minute % 60,
        );
      }
      await _plugin.zonedSchedule(
        id: reminder.minute,
        title: reminder.managed
            ? 'Ubi Health · Required Check-in'
            : 'Ubi Health · Personal Reminder',
        body: reminder.managed
            ? 'This is a scheduled study prompt. What are you doing right now?'
            : 'Your personal check-in reminder is ready. What are you doing right now?',
        scheduledDate: date,
        notificationDetails: details,
        // Avoid special exact-alarm permission for this demo. Android may delay.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
        payload: 'daily:${reminder.minute}',
      );
    }
  }

  Future<void> scheduleDemo(DateTime at) async {
    if (!ready || !await permitted()) return;
    await _plugin.zonedSchedule(
      id: 9000,
      title: 'Ubi Health · Demo Reminder',
      body: 'What are you doing right now? Tap to complete a sample check-in.',
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: 'demo:${at.millisecondsSinceEpoch}',
    );
  }

  Future<void> showSensorBatch(int questionCount) async {
    if (!localSensorFallbackSupported ||
        !ready ||
        questionCount < 1 ||
        !await permitted()) {
      return;
    }
    await _plugin.show(
      id: 9101,
      title: 'Ubi Health · Sensor Check-in',
      body: questionCount == 1
          ? 'One sensor check-in is ready.'
          : '$questionCount sensor check-ins are ready.',
      notificationDetails: sensorDetails,
      payload: 'sensor-batch',
    );
  }
}
