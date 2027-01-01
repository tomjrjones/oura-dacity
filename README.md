<p align="center"><img src="docs/icon.png" width="120" alt="The Oura-dacity icon, a glowing reactor with a white pulse line"></p>

# Oura-dacity

An iPhone app that reads an Oura ring directly over Bluetooth, then puts sleep, recovery, food, weight, training and blood tests in one place. No Oura account, no subscription and no server.

I own an Oura Gen3. Without a membership I couldn't see most of my own data, so I built the app I wanted instead. It's designed around losing fat while getting stronger: it tells me what to eat, when to train, when to back off, and whether my lifts are holding up as my weight comes down.

> **Unofficial.** Not affiliated with, endorsed by or supported by Oura. "Oura" is a trademark of its owner. This is a personal project, not a medical device, and nothing in it is medical advice.

## Watch the demo

<p align="center"><a href="https://tomjrjones.github.io/oura-dacity/"><img src="docs/demo-video.webp" width="520" alt="Play the 40-second Oura-dacity demo video"></a></p>

<p align="center"><a href="https://tomjrjones.github.io/oura-dacity/"><b>Watch the 40-second demo</b></a> (plays in your browser, with sound) · <a href="https://github.com/tomjrjones/oura-dacity/releases/download/demo-video/oura-dacity-demo.mp4">Download it</a></p>

## Screenshots

| Today | Live heart rate | Sleep |
|---|---|---|
| <img src="docs/screenshots/today.webp" width="260" alt="Today, with a recovery score of 45 and advice to swap the gym for a walk"> | <img src="docs/screenshots/live.webp" width="260" alt="Live heart rate at 61 bpm with a moving heart line"> | <img src="docs/screenshots/sleep.webp" width="260" alt="Sleep score of 74 with a chart of estimated sleep stages"> |

| Vitals | Train | Muscle guard |
|---|---|---|
| <img src="docs/screenshots/vitals.webp" width="260" alt="Vitals, with HRV, resting heart rate, daytime stress and a body check"> | <img src="docs/screenshots/train.webp" width="260" alt="Train, with the weekly goal, the predicted next session and a deadlift chart"> | <img src="docs/screenshots/muscle.webp" width="260" alt="Muscle guard warning that lifts are slipping while weight comes down"> |

| Body | Comparing blood tests | Your plan |
|---|---|---|
| <img src="docs/screenshots/body.webp" width="260" alt="Body, with food, protein and the weight trend"> | <img src="docs/screenshots/bloods.webp" width="260" alt="Two blood tests compared, showing what moved in and out of range"> | <img src="docs/screenshots/goals.webp" width="260" alt="A plan built from the goal questions"> |

Every number in these screenshots is made up. They come from the app's demo mode.

## Contents

- [What it does](#what-it-does)
- [How it works](#how-it-works)
- [How the numbers are worked out](#how-the-numbers-are-worked-out)
- [Privacy](#privacy)
- [What's been tested](#whats-been-tested)
- [Build it yourself](#build-it-yourself)
- [Finding your way around the code](#finding-your-way-around-the-code)
- [Credits](#credits)
- [Licence](#licence)

## What it does

### Today
- A recovery score, the main reason behind it, and one clear thing to do next.
- Four goals: Eat, Move, Rest and Train, each showing what's left.
- A morning brief with the day's targets.
- "Did you train?" and "Did you go for a walk?" when it spots something you didn't log.

### Live heart rate
- Streams beats from the ring and shows your current rate and zone.
- The phone taps along with your pulse.
- A heart line whose spikes are spaced by the real gaps between your beats. The shape is a drawing: the ring measures pulse with light, so this is not an ECG.

### Sleep and vitals
- Estimated sleep stages, time asleep, efficiency, overnight heart rate and HRV. You can correct the times.
- Resting heart rate, HRV, skin temperature, breathing rate and blood oxygen against your own normal.
- Daytime stress, naps and a body check that flags several overnight readings shifting together.
- Tags for caffeine, alcohol and late meals, including a caffeine log in milligrams.

### Train
- Start and end workouts with a timer, zones and estimated calories, plus a Live Activity on the lock screen.
- Personal bests as a multiple of bodyweight, which is fairer when your weight is changing.
- A prediction of your next gym session from the days and times you usually go.
- **Muscle guard**, which compares recent lifts with the months before and warns you if strength drops while you're losing weight.

### Body
- Food, protein, carbs, fat, weight and body fat from Apple Health, so it works with whichever apps you already use.
- Your weight trend and weekly rate of loss.
- Maintenance calories worked back from what you really ate and what your weight really did.
- Blood tests from HL7 v2 or FHIR files, pasted text, or typed in. Compare two tests and see what changed next to your weight, food and training at the time.

### Widgets and reminders
- Home screen and lock screen widgets for recovery, last heart rate, the four goals and the day's checks.
- Reminders for meals, water, standing up, weigh-ins, the gym and bedtime. Each can be turned off.

<p align="center"><img src="docs/screenshots/widgets.webp" width="320" alt="Home screen and lock screen widgets"></p>

## How it works

```mermaid
flowchart LR
  Ring["Oura ring"] <-- "Bluetooth" --> BLE["BLETransport.swift<br/>CoreBluetooth"]
  BLE <-- "UniFFI" --> Core["Rust core<br/>handshake, sync, decoding"]
  Core --> DB[("SQLite<br/>on the phone")]
  DB --> UI["SwiftUI app"]
  Apps["Food, scales and<br/>workout apps"] --> Health["Apple Health"]
  Health --> UI
  Labs["HL7 or FHIR file"] --> UI
  UI --> Widgets["Widgets and<br/>Live Activity"]
  UI --> Alerts["Local notifications"]
```

1. **Pairing.** A factory-reset ring accepts a new key. The app makes a random one, saves it to the iPhone's Keychain *before* sending it, and uses it to log in from then on. Saving it first means a dropped connection can't lock you out of your own ring.
2. **Syncing.** The ring records on its own and stores its readings. The app drains that history when it's opened, every ten minutes or so while it's open, and in the background when iOS allows it.
3. **Decoding.** Swift owns the Bluetooth connection and Rust owns the protocol. They meet at a small transport interface, so the protocol can be tested against a fake ring with no hardware.
4. **Everything else.** Scores, stress, predictions and comparisons are plain Swift functions that take data in and give an answer back, which keeps them easy to test.

## How the numbers are worked out

These are my own estimates. They aren't Oura's scores and won't match them.

| Number | Method |
|---|---|
| **Recovery** | Starts at 75. Last night's HRV and resting heart rate are compared with your last 14 nights, then sleep and a raised skin temperature adjust it. Needs six nights. |
| **Daytime stress** | Heart rate above your own daytime normal, counting only times you were sitting still and not within 45 minutes of a workout. It can't tell worry from coffee. |
| **Body check** | Flags a night when temperature and resting heart rate rise together, or when three or more readings shift. It's a nudge, not a diagnosis. |
| **Workout detection** | At least 15 minutes with your heart rate 30% of the way from resting to maximum, while the ring also saw movement. Always a question, never saved without a yes. |
| **Maintenance calories** | Average food logged, adjusted by your weight trend at 7,700 kcal per kg. Needs about two weeks of weigh-ins. |
| **Muscle guard** | Best estimated one-rep max (Epley, ten reps or fewer) in the last three weeks against the three months before. |
| **Gym prediction** | Weekdays you've trained on at least half the time over six weeks, at your usual time. |

## Privacy

- The app has no server, account, analytics or tracking. Ring data, blood tests and settings stay on the phone.
- The ring's key lives in the iPhone's Keychain.
- Blood test imports keep the results and the date. Names, dates of birth and patient numbers are not saved.
- Apple Health access is optional, and writing to it is off until you turn it on.
- `.gitignore` blocks keys, databases and HL7 files, so they're harder to commit by accident.

## What's been tested

**On a real ring (Oura Gen3, iPhone 13):** pairing, syncing and live heart rate.

**With automated tests or demo data only:** most of the analysis, including stress, the body check, walk and workout detection, gym prediction and muscle guard. I'm wearing the ring to check these against real life.

**Known limits**
- I've only tried a Gen3. The ring library is designed for Gen3, Ring 4 and Ring 5.
- Heart rate from a finger is unreliable while you grip a bar.
- Sleep stages are estimates and haven't been compared with a sleep lab.
- Step counts from a Gen3 are unproven.
- iOS decides when background syncing runs.
- Apple Health doesn't carry sets, reps or weights, so lifts are logged in the app.

## Build it yourself

> **Read this first.** You need to factory reset your ring, which wipes it and stops it working with the official Oura app until you reset it again and set it up there. Export anything you want to keep beforehand. You do this at your own risk.

You'll need a Mac with Xcode, an iPhone on iOS 17 or later, an Apple developer account, [Rust](https://rustup.rs) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

1. Replace `com.example.ouradacity` with your own identifier throughout `apps/ios/OuraApp`, including the two `.entitlements` files, `Info.plist`, `BackgroundSync.swift` and `WidgetShared.swift`.
2. Put your team ID in `DEVELOPMENT_TEAM` in `apps/ios/OuraApp/project.yml`.
3. Build the Rust core:

   ```bash
   ./apps/ios/build-xcframework.sh
   ```

4. Generate the Xcode project and open it:

   ```bash
   cd apps/ios/OuraApp && xcodegen generate && open OuraApp.xcodeproj
   ```

5. Run it on your iPhone. The Simulator has no Bluetooth, but demo mode works there.
6. Reset your ring. open_oura has a [guide](https://github.com/Th0rgal/open_oura/blob/main/docs/factory-reset.md).
7. Tap **Pair a factory-reset ring**, then save the key somewhere safe, such as a password manager. Never share it or commit it.

**Demo mode** needs no ring. In a debug build, add `-demo` to the scheme's launch arguments. `-demo -tab train`, `-demo -openLive` and `-demoWidget` jump to particular screens.

**Tests**

```bash
cargo test
```

```bash
cd apps/ios/OuraApp && xcodebuild test -project OuraApp.xcodeproj -scheme OuraApp -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Finding your way around the code

| Where | What's there |
|---|---|
| `crates/oura-core` | The Rust interface the app calls: pairing, syncing, live heart rate |
| `crates/oura-summary` | Turns stored readings into nights, days and trends |
| `apps/ios/generated` | Swift bindings made by UniFFI |
| `apps/ios/OuraApp/RingSync.swift`, `BLETransport.swift` | Connecting, pairing and syncing |
| `LiveHeartView.swift`, `Heartbeat.swift` | Live heart rate, vibration and the heart line |
| `Scores.swift`, `Stress.swift`, `BodyCheck.swift` | Recovery, stress and the body check |
| `WorkoutDetector.swift`, `WalkFinder.swift`, `GymHabit.swift` | Spotting workouts and walks, predicting the gym |
| `Lifts.swift`, `MuscleGuard.swift`, `Cut.swift` | Strength, muscle guard and maintenance calories |
| `Bloods.swift`, `BloodAnalysis.swift`, `BloodCompareView.swift` | Reading and comparing blood tests |
| `Reactor.swift`, `Motion.swift`, `Theme.swift` | The look: dials, glow and animation |
| `OuraWidget` | Widgets and the Live Activity |
| `Tests` | Unit tests |

## Credits

This app stands on two open-source projects by [Thomas Marchand](https://github.com/Th0rgal). Without them it wouldn't exist.

- **[Open Health](https://github.com/Th0rgal/open_health)** (MIT): the iOS app this one started from. Its Bluetooth transport, sync flow, summary engine, model-free sleep staging and Apple Health export are still underneath.
- **[open_oura](https://github.com/Th0rgal/open_oura)** (MIT): the reverse-engineered ring protocol and Rust libraries for connecting, decoding, storing and analysing ring data.

**What I added:** the new interface and design, always-on sensors and live heart rate on the phone, heartbeat vibration and heart line, recovery score, goals and daily coaching, workouts, walk and workout detection, gym prediction, personal bests, muscle guard, food and weight analysis, blood test import and comparison, stress, tags, caffeine, the body check, reminders, background syncing, widgets, and saving the key before pairing.

**Rust libraries**

| Library | Used for | Licence |
|---|---|---|
| [UniFFI](https://github.com/mozilla/uniffi-rs) | Calling Rust from Swift | MPL-2.0 |
| [Tokio](https://github.com/tokio-rs/tokio) | Async work | MIT |
| [rusqlite](https://github.com/rusqlite/rusqlite) | SQLite storage | MIT |
| [Serde](https://github.com/serde-rs/serde) and [serde_json](https://github.com/serde-rs/json) | JSON | MIT or Apache-2.0 |
| [async-trait](https://github.com/dtolnay/async-trait), [thiserror](https://github.com/dtolnay/thiserror), [anyhow](https://github.com/dtolnay/anyhow) | Traits and errors | MIT or Apache-2.0 |
| [getrandom](https://github.com/rust-random/getrandom) | Making the ring key | MIT or Apache-2.0 |
| [zip](https://github.com/zip-rs/zip) | Research export | MIT |

`Cargo.lock` lists everything else they bring in.

**Apple frameworks:** SwiftUI, CoreBluetooth, HealthKit, Swift Charts, WidgetKit, ActivityKit, CoreHaptics, CoreMotion, BackgroundTasks and UserNotifications.

**Tools:** [XcodeGen](https://github.com/yonaskolb/XcodeGen) (MIT) and [Claude Code](https://claude.com/claude-code), which I used throughout to write and test the app.

No Oura model files, artwork or app code are included.

## Licence

[MIT](LICENSE). The original copyright notice for Open Health and open_oura is kept in the licence file.
