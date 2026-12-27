# Plants

Plants is a private, adaptive houseplant care companion for iOS 26. It replaces rigid “water now” schedules with soil-check reminders, then learns from each plant’s observed drying rhythm.

Built with SwiftUI, SwiftData, native Liquid Glass controls, and SF Symbols.

<p align="center">
  <img src="docs/screenshots/01-today.jpg" alt="Today, with the plants to check" width="220">
  <img src="docs/screenshots/02-soil-check.jpg" alt="One question per plant: dry or still damp" width="220">
  <img src="docs/screenshots/03-watered.jpg" alt="Watering saved, with a quick photo offered" width="220">
</p>
<p align="center">
  <img src="docs/screenshots/04-photo-check.jpg" alt="Photo check that found yellow leaves and updated the care plan" width="220">
  <img src="docs/screenshots/05-plant.jpg" alt="Plant page" width="220">
  <img src="docs/screenshots/06-garden.jpg" alt="Garden photo grid" width="220">
</p>
<p align="center">
  <img src="docs/screenshots/07-add-plant.jpg" alt="Adding a plant" width="220">
</p>

## Features

- **Today and Garden.** Today lists the plants to check, what is done and what is coming up. **Check All** walks through every due plant. Garden is a searchable, sortable photo grid.
- **Adaptive care timing.** Species-specific seasonal intervals provide the starting point. Logged watering cycles then teach the app how quickly each plant actually dries in its current pot, substrate, light, temperature, and humidity.
- **Check soil, then act.** One question per plant: **Dry**, **Still damp**, or **Remind me tomorrow**. The first tap saves. Damp soil schedules a short recheck and never moves a check closer than planned; snoozes do not distort the learned interval.
- **Growth-aware feeding.** Fertilizer reminders respect active, resting, or automatic growth state. Feeding is offered after a watering is saved, and only for new growth.
- **Photo identification.** ChatGPT identifies plants with structured output for identity, seasonal check baselines, feeding, light, toxicity, and care notes. Uncertain or malformed results are never saved silently.
- **Photo checks.** After a watering, tap **Take Photo**. While you are signed in, ChatGPT looks for problems, explains what it sees and updates the care plan. The check continues if you leave the screen. **Keep My Old Plan** reverts the changes. Photos stay in the plant’s history.
- **Sign in with ChatGPT.** Both photo features use the same account. You can still add a plant manually, save a photo and track care while signed out.
- **Actionable notifications.** One pending soil-check reminder is maintained per plant at the chosen local time. Notification actions mirror the in-app outcomes and a tap opens the soil check, starting with that plant. A check that is still due reminds again at the next reminder time after you open the app.
- **Safe local history.** Photos, plants, and care events stay in SwiftData. Every care action provides Undo, history entries can be deleted, and migration failures show recovery options instead of deleting the database.
- **Native accessibility.** Dynamic Type, VoiceOver summaries, dark mode, Reduce Motion, Reduce Transparency, semantic colors, and 44-point controls are built in.

## How recommendations work

1. Photo identification supplies four species-specific seasonal soil-check baselines.
2. Hemisphere selects the relevant fallback season. It does not impose a universal winter multiplier.
3. After at least two valid cycles, the median of up to three recent watering cycles from the current season becomes authoritative.
4. A damp-soil result schedules a recheck after 20% of the predicted interval, clamped to 1–3 days.
5. When the feeding interval elapses, Today and the next soil reminder flag a feeding check. In automatic mode, confirm new growth each time, including winter. Resting plants and zero-day feeding intervals suppress the prompt. Logging watering never implies feeding.
6. A photo check that finds a problem can move the next check by at most 25% in either direction, or extend an enabled feeding interval by up to 14 days. It applies automatically, unless the plan changed in the meantime. It cannot mark feed as applied or replace seasonal estimates. Undoing the watering removes the photo and restores the previous plan.

These recommendations are prompts to observe the plant and potting mix, not instructions to water blindly.

## Requirements

- Xcode 26+
- iOS 26+ simulator or device
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- An eligible ChatGPT plan for photo identification and watering reviews.

Manual care and local photos need no account. The app has no backend and does not require location or weather access.

## Run locally

```bash
brew install xcodegen
xcodegen generate
open Plants.xcodeproj
```

Select the `Plants` scheme and run it on an iOS 26 simulator or device. Add Plant supports both photo identification and manual entry.

Open **Settings → ChatGPT → Continue with ChatGPT** and approve plan usage in the system browser. The app uses [Sign in with ChatGPT for open-source clients](https://developers.openai.com/siwc/token-sharing-open-source) with a device-local loopback callback. The first listed image-capable model is used.

OpenAI requires an HTTP redirect to the device’s own loopback address (`127.0.0.1`). The browser may warn about HTTP. The app accepts only the matching request on its local listener. It uses PKCE, verifies the signed ID token against OpenAI’s public keys and checks the issuer, app registration, expiration and nonce before saving the session. If reporting a sign-in issue, share the error shown in Plants and keep the browser URL private.

## TestFlight

Xcode Cloud runs **Plants TestFlight** on pushes to `main` in the upstream repository. It archives the shared Plants scheme and delivers internal-only builds to the Plants Internal group. A newer push can supersede a running build. Manual branch builds are available in Xcode Cloud. The workflow and tester group are managed in App Store Connect.

## Test

Run the `Plants` scheme’s test action in Xcode, or use:

```bash
xcodebuild \
  -project Plants.xcodeproj \
  -scheme Plants \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  test
```

The test target covers adaptive intervals, season and hemisphere mapping, fertilizer growth states, undo, DST-safe reminder dates, notification replacement, ChatGPT response validation, PKCE, local callbacks, signed ID tokens, Keychain cleanup, and SwiftData migration.

## Privacy

- Plant data, photos, settings, and care history are stored locally.
- While signed in, selecting a photo in Add Plant sends it to OpenAI for identification. A photo added after a watering is also sent, with the plant names, season, growth setting and care intervals. Storage is disabled. While signed out, photos stay on the device.
- ChatGPT credentials use the device-only Keychain. Disconnect clears the local session and requests revocation. Manage usage opens ChatGPT settings.
- Upgrading removes the previous provider’s key from this app’s device storage. It does not revoke keys with the provider.
- There is no Plants account, analytics backend, location access, or weather integration.

## Stack

- Swift 6, SwiftUI, and SwiftData
- UserNotifications
- AuthenticationServices, CryptoKit, and Keychain Services
- OpenAI Responses API
- XcodeGen

## Project layout

```text
Plants/
  Models/            SwiftData models, migration schemas, seasons, care recommendations
  Services/          Adaptive care, notifications, ChatGPT, OAuth, Keychain, and settings
  Views/             Today, Garden, detail, Add Plant, Settings, and care flows
    Components/      Reusable plant photos and care rows
  Resources/         Asset catalog
PlantsTests/         Domain, persistence, notification, OAuth, and networking tests
project.yml          XcodeGen source of truth
```

## License

MIT.
