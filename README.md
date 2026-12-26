# Plants

Plants is a private, adaptive houseplant care companion for iOS 26. It replaces rigid “water now” schedules with soil-check reminders, then learns from each plant’s observed drying rhythm.

Built with SwiftUI, SwiftData, native Liquid Glass controls, and SF Symbols.

<p align="center">
  <img src="docs/screenshots/01-today.jpg" alt="Today care overview" width="220">
  <img src="docs/screenshots/02-garden.jpg" alt="Searchable Garden photo grid" width="220">
  <img src="docs/screenshots/03-plant-detail.jpg" alt="Adaptive plant detail" width="220">
</p>
<p align="center">
  <img src="docs/screenshots/04-care-plan-history.jpg" alt="Care notes and history" width="220">
  <img src="docs/screenshots/05-check-soil.jpg" alt="Soil-check outcomes" width="220">
  <img src="docs/screenshots/06-add-plant.jpg" alt="Photo-first Add Plant flow" width="220">
</p>
<p align="center">
  <img src="docs/screenshots/07-settings.jpg" alt="ChatGPT and recovery settings" width="220">
</p>

## Features

- **Today and Garden.** Today prioritizes due and upcoming soil checks. Garden provides a searchable, sortable photo grid with native per-tab navigation.
- **Adaptive care timing.** Species-specific seasonal intervals provide the starting point. Logged watering cycles then teach the app how quickly each plant actually dries in its current pot, substrate, light, temperature, and humidity.
- **Check soil, then act.** Every reminder offers **Dry, watered**, **Still damp**, or **Remind tomorrow**. Damp observations schedule a short recheck; snoozes do not distort the learned interval.
- **Growth-aware feeding.** Fertilizer reminders respect active, resting, or automatic growth state. Feeding is offered with watering only after the user confirms the potting mix is ready.
- **Photo identification.** ChatGPT identifies plants with structured output for identity, seasonal check baselines, feeding, light, toxicity, and care notes. Uncertain or malformed results are never saved silently.
- **Watering photos.** In Check Soil, choose **Dry, watered**. Add a photo from the camera or library. Tap **Analyze with ChatGPT** for a review. You choose whether to apply suggested changes when saving. Photos are attached to watering history and open at full size.
- **Sign in with ChatGPT.** Both photo features use the same account. You can still add a plant manually, save a photo and track care while signed out.
- **Actionable notifications.** One pending soil-check reminder is maintained per plant at the chosen local time. Notification actions mirror the in-app outcomes and normal taps deep-link to the plant.
- **Safe local history.** Photos, plants, and care events stay in SwiftData. Every care action provides Undo, and migration failures show recovery options instead of deleting the database.
- **Native accessibility.** Dynamic Type, VoiceOver summaries, dark mode, Reduce Motion, Reduce Transparency, semantic colors, and 44-point controls are built in.

## How recommendations work

1. Photo identification supplies four species-specific seasonal soil-check baselines.
2. Hemisphere selects the relevant fallback season. It does not impose a universal winter multiplier.
3. After at least two valid cycles, the median of up to three recent watering cycles from the current season becomes authoritative.
4. A damp-soil result schedules a recheck after 20% of the predicted interval, clamped to 1–3 days.
5. When the feeding interval elapses, Today and the next soil reminder flag a feeding check. In automatic mode, confirm new growth each time, including winter. Resting plants and zero-day feeding intervals suppress the prompt. Logging watering never implies feeding.
6. A photo review can move the next check up by at most 25% or extend an enabled feeding interval by up to 14 days. It cannot mark feed as applied or replace seasonal estimates. Undo removes the watering photo and restores the previous plan.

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
- While signed in, selecting a photo in Add Plant sends it to OpenAI for identification. Watering photos stay local unless you request analysis. Analysis sends the current photo, plant names, season, growth setting and care intervals to OpenAI with storage disabled.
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
