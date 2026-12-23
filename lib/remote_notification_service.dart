import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'firebase_config.dart';

// Personal Team builds cannot provision native macOS push notifications.
// Keep macOS FCM opt-in so the current development build uses the Firestore
// listener + local-notification fallback without attempting APNs registration.
const enableMacosFcm = bool.fromEnvironment(
  'ENABLE_MACOS_FCM',
  defaultValue: false,
);

bool get _remoteMessagingSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        (defaultTargetPlatform == TargetPlatform.macOS && enableMacosFcm));

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await FirebaseConfig.ensureInitialized();
}

void registerFirebaseMessagingBackgroundHandler() {
  if (!_remoteMessagingSupported) return;
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
}

class RemoteNotificationService {
  RemoteNotificationService({
    FirebaseMessaging? messaging,
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    this.onOpened,
  }) : _messaging = messaging ?? FirebaseMessaging.instance,
       _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance;

  final FirebaseMessaging _messaging;
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final void Function(RemoteMessage message)? onOpened;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  bool _initialized = false;

  bool get supported => _remoteMessagingSupported;

  Future<void> initialize() async {
    if (!supported || _initialized) return;
    _initialized = true;

    // A foreground data change is already rendered by the Firestore stream.
    // Keep this listener so receipt is observable without displaying a second
    // notification or treating FCM payload data as the survey source of truth.
    _messageSubscription = FirebaseMessaging.onMessage.listen((message) {
      debugPrint(
        'FCM sensor wake-up received: ${message.messageId ?? 'unknown'}',
      );
    });
    _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen(
      (message) => onOpened?.call(message),
    );
    _tokenSubscription = _messaging.onTokenRefresh.listen(
      (token) => unawaited(_saveToken(token)),
      onError: (Object error) {
        debugPrint('FCM token refresh failed: $error');
      },
    );

    final initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) onOpened?.call(initialMessage);

    final settings = await _messaging.getNotificationSettings();
    if (_isAuthorized(settings.authorizationStatus)) {
      await _registerCurrentToken();
    }
  }

  Future<bool> requestPermissionAndRegister() async {
    if (!supported) return false;
    if (!_initialized) await initialize();
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: false,
      sound: true,
      provisional: false,
    );
    final authorized = _isAuthorized(settings.authorizationStatus);
    if (authorized) await _registerCurrentToken();
    return authorized;
  }

  bool _isAuthorized(AuthorizationStatus status) =>
      status == AuthorizationStatus.authorized ||
      status == AuthorizationStatus.provisional;

  Future<void> _registerCurrentToken() async {
    if (_auth.currentUser == null) return;

    // Firebase Messaging requires APNs registration to finish before token
    // retrieval on Apple platforms. Give the OS a short bounded window.
    if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      String? apnsToken;
      for (var attempt = 0; attempt < 20 && apnsToken == null; attempt++) {
        apnsToken = await _messaging.getAPNSToken();
        if (apnsToken == null) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      if (apnsToken == null) {
        throw StateError(
          'APNs token unavailable. Check the Apple Push Notifications capability and Firebase APNs key.',
        );
      }
    }

    final token = await _messaging.getToken();
    if (token == null || token.isEmpty) {
      throw StateError('Firebase Messaging did not return a device token.');
    }
    await _saveToken(token);
  }

  Future<void> _saveToken(String token) async {
    final user = _auth.currentUser;
    if (user == null || token.isEmpty) return;
    await _firestore
        .collection('participant_devices')
        .doc(user.uid)
        .collection('registrations')
        .doc('current')
        .set({
          'fcm_token': token,
          'platform': _platformName,
          'enabled': true,
          'updated_at': FieldValue.serverTimestamp(),
        });
  }

  String get _platformName => switch (defaultTargetPlatform) {
    TargetPlatform.android => 'android',
    TargetPlatform.iOS => 'ios',
    TargetPlatform.macOS => 'macos',
    _ => 'unsupported',
  };

  void dispose() {
    unawaited(_tokenSubscription?.cancel());
    unawaited(_messageSubscription?.cancel());
    unawaited(_openedSubscription?.cancel());
  }
}
