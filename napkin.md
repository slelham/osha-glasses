# Napkin

## Corrections
| Date | Source | What Went Wrong | What To Do Instead |
|------|--------|----------------|-------------------|
| 2026-11-04 | self | Early sketch guessed DAT API names (`invocation.action`, `respond(.success)`) | Use real API from MWDATCore 1.0.1 swiftinterface: `VoiceInvocationsStream(wearables:)`, `invocationsPublisher.listen`, `LaunchApp.responseHandle.sendSuccess(actionOutput:)` |
| 2026-11-04 | self | Suggested "Hey Meta, start <app>" | Meta staff say use "Hey Meta, open the <App> app"; "start" is unreliable |

## User Preferences
- Wants the simplest path, short bullet summaries, and claims verified online.
- Can't run Xcode; builds happen on GitHub Actions; installs via AltStore (remote AltServer, PC off).

## Patterns That Work
- Mirror Meta's BirdSpotter `DatGlassesVoiceRepository`: wait for `.registered`, open channel, follow `devicesStream()` + link-state listeners, answer LaunchApp before acting, reopen on `errorPublisher` drops.
- Meta AI opens the app via its URL scheme for a voice launch, then delivers LaunchApp on the voice channel.

## Patterns That Don't Work
- (none logged yet)

## Domain Notes
- DAT 1.0.1 binaries were built with Xcode 26.6 (17F113), Swift 6.3.3, min iOS 17.2. Build on `macos-26` with Xcode_26.6.
- SPM: https://github.com/facebook/meta-wearables-dat-ios, exactVersion 1.0.1; product `MWDATCore` (dynamic framework, must end up in Jarvis.app/Frameworks).
- Developer Mode: `MetaAppID` and `ClientToken` = "0"; registration always allowed; only one 3rd-party app registered at a time.
- AltStore 2.3.1 randomizes sideloaded bundle IDs, so the release-channel route (bundle ID + Team ID registered with Meta) may not match; Developer Mode avoids that.
- Code has not been compiled locally (no macOS here); the first GitHub Actions run is the compile check.

## Jarvis display name + Mini Glasses Relay (2026-12-25)
- User-facing name is Jarvis again because Meta glasses were confusing "Osha" with other phrases. Bundle ID, URL scheme, Universal Links, DAT 1.2.0, and Developer Mode MetaAppID/ClientToken stay unchanged.
- Primary talk path is Stevens-Mini HTTPS Glasses Client Mode (`MiniGlassesClient`) using URLSession, Keychain for the Bearer Token, and on-device `SFSpeechRecognizer` dictation. Default turn posts `{"text":"..."}`; WAV upload remains an optional helper. Grok Bot Shortcut remains secondary.
- Mini Glasses Relay is conversational: after speech, ~1.2s of silence auto-sends; playback waits for `AVAudioPlayerDelegate`; then the app listens again. Hang-up phrases end the session. Keep a manual Send now and Stop.
- Never hardcode the Mini Bearer Token. `Config/LocalToken.txt` is gitignored and may seed Keychain once when empty.

## Osha fork (2026-12-22)
Everything above is upstream (mrbadana/Jarvis) history.
- Renamed Jarvis to Osha. The display name is "Osha" because Meta matches it for the voice phrases "Hey Meta, start Osha" and "Hey Meta, open the Osha app". Keep "Grok Bot" for the Grok Bot iOS app and the Shortcuts action.
- DAT bumped to 1.2.0. VoiceInvocationsStream APIs used by OshaLauncher are unchanged. CrashReporting OptOut was removed in 1.1.0; Analytics OptOut now covers crash reporting too.
- Layout fixes: `Info.plist` moved to `Config/` (where `project.yml` looks), `build.yml` moved to `.github/workflows/` (GitHub ignores it at the root), and duplicate root Swift files and `download` deleted.
- Not compiled locally; the first "Build Osha" run is the compile check.
