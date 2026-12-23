import 'package:firebase_core/firebase_core.dart';

import 'firebase_options.dart';

/// Initializes the Firebase app selected by FlutterFire for the current target.
class FirebaseConfig {
  FirebaseConfig._();

  static Future<void> ensureInitialized() async {
    if (Firebase.apps.isNotEmpty) return;
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
}
