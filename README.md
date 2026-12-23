# Ubi Health | Sensor-informed mobile health platform

**Flutter · Dart · Firebase · Cloud Firestore · Python · MQTT · Zigbee · iOS**

Ubi Health is a research prototype that links in-home activity sensing with ecological momentary assessment (EMA). Participants record daily activities and confirm sensor-detected events. Researchers can design questionnaires, tailor the questions to each participant, and collect structured responses for later analysis.

This repository is my portfolio demonstration of the application and integration work. All sample users, events, confidence scores, and answers are synthetic. The browser demo runs locally with in-memory repositories, so anyone can explore the workflow without credentials or hardware.

## My engineering contributions

- **Participant application:** Developed the Flutter check-in, retrospective self-report, personal reminder, assigned-survey, and response-history experiences. Tested an iOS release build on a physical iPhone.
- **Researcher portal:** Implemented study workspaces, reusable activities-of-daily-living (ADL) question templates, survey drafts and immutable versions, study team roles, and participant-specific assignments.
- **Adaptive prompting:** Built the workflow that chooses questions from motion events, confidence thresholds, and fixed-time schedules. Tracked model confidence and question-selection decisions, including events that did not produce a question.
- **Cloud integration:** Implemented Firebase Authentication, Firestore repositories, access-control rules, real-time inbox subscriptions, and response write-back. Added local persistence, retries, and event-ID deduplication for sensor confirmations.
- **Sensor integration:** Connected a SONOFF PIR sensor through a Zigbee coordinator, Zigbee2MQTT, and a Python MQTT bridge. Tested sensor-driven prompting from hardware detection through the participant app and Firestore.

My work focuses on full-stack application development, data integration, and the participant/researcher workflow. The underlying activity-recognition model is a separate research responsibility. The confidence-based examples here use simulated model predictions; PIR hardware supplies movement events.

## See the interface

| Participant dashboard | Assigned survey | Sensor confirmation |
| :---: | :---: | :---: |
| <img src="docs/screenshots/app-today.png" width="235" alt="Participant dashboard"> | <img src="docs/screenshots/app-assigned-survey.png" width="235" alt="Assigned end-of-day survey"> | <img src="docs/screenshots/app-model-question.png" width="235" alt="Sensor confirmation question"> |

**Researcher portal — study overview and reusable question templates**

![Researcher study overview](docs/screenshots/portal-overview.png)

| Sensor-triggered question | Confidence-based question |
| :---: | :---: |
| ![Sensor event template](docs/screenshots/portal-sensor.png) | ![Confidence threshold template](docs/screenshots/portal-confidence.png) |

**Publish a survey version and assign it to selected participants**

| Published questionnaire | Targeted assignment |
| :---: | :---: |
| ![Published survey](docs/screenshots/portal-survey-published.png) | ![Select survey recipients](docs/screenshots/portal-assign.png) |

The screenshots show the actual Flutter interface rendered with demonstration data.

Further participant views: [activity check-in](docs/screenshots/app-check-in.png), [assigned survey inbox](docs/screenshots/app-inbox.png), and [confidence / question-selection audit](docs/screenshots/app-model-audit.png).

## System architecture

```mermaid
flowchart LR
    PIR["PIR sensor"] --> Z2M["Zigbee dongle / Zigbee2MQTT"]
    Z2M --> MQTT["Mosquitto MQTT broker"]
    MQTT --> Bridge["Python event bridge"]
    Model["External activity model / simulated predictions"] --> Publisher["Python decision publisher"]
    Bridge --> DB[("Cloud Firestore")]
    Publisher --> DB
    Portal["Flutter researcher portal"] <-->|"Study configuration / survey assignments"| DB
    DB <-->|"Inbox / confirmations / survey responses"| App["Flutter participant app"]
    Auth["Firebase Authentication"] --> Portal
    Auth --> App
    App --> Local["Local response storage / CSV"]
```

The sensor bridge records movement with a timestamp and deduplicates repeated MQTT state messages. For model-based prompting, an event includes a predicted activity, detection time, confidence, and selection reason. Repeated detections of the same activity can generate distinct confirmation questions. Firestore stores the participant-specific inbox and response, with researcher access enforced by security rules.

The researcher portal publishes question snapshots so a later edit to a question bank does not silently change an already assigned questionnaire. At assignment, sensor and confidence predicates filter the published questions against each participant's events.

## Run the interactive demo

Install Flutter with Dart 3.13.2 or later and Chrome. From the repository root:

```bash
flutter pub get
flutter run -d chrome -t lib/demo_main.dart
```

Start in **Researcher Portal**. The demo includes a synthetic study, three question templates, one published version, and two participants. Try this workflow:

1. Open **ADL Questions** and select **New Question**. Explore the sensor-event, model-confidence, and fixed-time sentence templates.
2. In **EOD Survey**, select questions, save a draft, and publish a new version.
3. In **Participants**, assign that version to either participant for today.
4. Switch to **Participant A** or **Participant B** in the top bar to answer the assigned survey. Participant A has a simulated kitchen movement and a high-confidence eating prediction. Participant B has a lower-confidence eating prediction. The fixed-time question can be included for both.
5. Use **Check In Now**, **Add Past Activity**, and **Responses** to explore self-reporting. Under **Schedule**, try the scheduled prompt and AI sensor survey demos. The sensor decision audit shows confidence and selection outcomes.

The two participant views have separate session data. Reloading the page resets the sample workspace. The public demo simulates cloud repositories in memory while retaining the actual Flutter widgets, template predicates, and EMA controller.

## Technology and source map

| Area | Technology | Key implementation |
| --- | --- | --- |
| Participant interface | Flutter, Dart, Material | [main.dart](lib/main.dart), [ema_controller.dart](lib/ema_controller.dart), [ema_data.dart](lib/ema_data.dart) |
| Researcher portal | Flutter web, Dart | [admin_main.dart](lib/admin_main.dart), [adl_question_editor.dart](lib/adl_question_editor.dart) |
| Adaptive survey logic | Typed templates, versioned snapshots | [adl_question_template.dart](lib/adl_question_template.dart), [research_portal_repository.dart](lib/research_portal_repository.dart) |
| Authentication and data access | Firebase Auth, Firestore, Security Rules | [firestore.rules](firestore.rules), [directed_survey.dart](lib/directed_survey.dart), [sensor_prompt.dart](lib/sensor_prompt.dart) |
| Notifications | Firebase Messaging, local notifications | [remote_notification_service.dart](lib/remote_notification_service.dart), [notification_service.dart](lib/notification_service.dart) |
| IoT bridge | Python, Paho MQTT, Zigbee2MQTT, Firebase Admin | [zigbee_mqtt_firestore_bridge.py](tools/zigbee_mqtt_firestore_bridge.py) |
| Sensor simulation | Python, deterministic event generation | [fake_sensor_server.py](tools/fake_sensor_server.py), [firestore_fake_sensor_publisher.py](tools/firestore_fake_sensor_publisher.py) |
| Offline demo | Dependency injection, in-memory data | [demo_main.dart](lib/demo_main.dart), [demo_repositories.dart](lib/demo_repositories.dart) |
| Verification | Flutter unit/widget tests, Python unittest | [test/](test/), [tools/test_*.py](tools/) |

## Cloud and hardware integration

The cloud entry points are `lib/main.dart` (participant) and `lib/admin_main.dart` (researcher). To connect a personal development Firebase project, configure the target platform with FlutterFire, enable the appropriate authentication providers, and deploy the supplied Firestore rules to that project's test database. Researcher accounts require a researcher/admin custom claim.

The Firebase configuration in this repository accepts developer-supplied Dart defines. Native setup additionally requires platform-specific Firebase registration and signing for the developer's own account. The public browser demo requires none of this setup. See [integration notes](docs/INTEGRATION.md) for the field schema and Python preview commands.

## Verification

```bash
flutter analyze
flutter test
python3 -m unittest discover -s tools -p 'test_*.py'
```

The test suites cover schedule calculations, EMA storage and duplicate handling, sensor-prompt parsing, question-template conditions, directed survey data, MQTT event processing, and the portable demo workflow.

## Project context

Built as part of a collaborative university research project on daily living activities and sensor-informed self-reports. This repository presents an independently runnable demonstration of my application and integration contributions using sample data and a fresh history. It is a research prototype and portfolio example.
