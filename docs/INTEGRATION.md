# Development integration

The public demo runs via `flutter run -d chrome -t lib/demo_main.dart` against synthetic session data. This document describes the retained cloud and sensor integration source.

## Data model

| Firestore path | Purpose |
| --- | --- |
| `study_protocol/current` | Shared required check-ins and response window |
| `studies/{studyId}/question_bank/{questionId}` | Reusable ADL questions and conditions |
| `studies/{studyId}/surveys/end_of_day/versions/{versionId}` | Published question snapshots |
| `studies/{studyId}/participants/{uid}` | Participant enrollment |
| `participant_inboxes/{uid}/surveys/{assignmentId}` | Targeted surveys and submitted answers |
| `sensor_prompt_inbox/{uid}/prompts/{eventId}` | Sensor confirmation questions and replies |
| `sensor_model_audit/{uid}/events/{eventId}` | Model inference and selection audit |

Patient-specific questionnaire content is selected by evaluating the template conditions against each participant's available events. Movement events use a Zigbee MQTT topic and event code. Model events use the activity code, model version, and confidence. Fixed-time questions are always included in the assigned EOD survey.

## Preview simulated sensor records

With Python 3.11 or newer, generate a synthetic confidence decision batch:

```bash
python3 tools/firestore_fake_sensor_publisher.py --participant-uid demo-participant-a
```

The default behavior prints a preview. Actual cloud writes require `--commit`, an explicit development project ID and authorized Firebase Admin credentials. Use a separate development Firebase project and credentials held outside this repository.

For the real PIR path, pair a Zigbee motion sensor with Zigbee2MQTT, run a local MQTT broker, and configure the bridge topic to match the device's friendly name. The bridge supports preview mode:

```bash
python3 -m pip install -r tools/requirements-zigbee-bridge.txt
python3 tools/zigbee_mqtt_firestore_bridge.py --participant-uid demo-participant-a --topic zigbee2mqtt/living_room_motion_01 --create-prompts
```

The bridge parses occupancy events and can create direct motion-confirmation prompts. PIR detects movement, while ADL prediction and confidence are supplied by a separate model.

## Optional personal Firebase development project

Create a separate Firebase development project with FlutterFire, enable anonymous participant authentication and email/password researcher authentication, and review the rules for your intended use. The FlutterFire CLI can generate the platform-specific files if you need to run cloud mode on mobile. For web development, supply your own values to the configuration defined in `lib/firebase_options.dart`:

```bash
flutter run -d chrome -t lib/admin_main.dart \
  --dart-define=FIREBASE_API_KEY=YOUR_FIREBASE_WEB_KEY \
  --dart-define=FIREBASE_APP_ID=YOUR_WEB_APP_ID \
  --dart-define=FIREBASE_MESSAGING_SENDER_ID=YOUR_SENDER_ID \
  --dart-define=FIREBASE_PROJECT_ID=YOUR_DEVELOPMENT_PROJECT_ID \
  --dart-define=FIREBASE_AUTH_DOMAIN=YOUR_DEVELOPMENT_PROJECT.firebaseapp.com
```

For mobile cloud builds, register the application and add your generated Firebase platform configuration to the target with FlutterFire/Xcode/Gradle. Choose your own signing team and provisioning profile. Firebase Messaging on Apple devices requires a compatible APNs setup. Test these platform-specific capabilities in your own development environment.

The repository contains no live cloud configuration, account credentials, or study records. The public browser demo is independent of Firebase.
