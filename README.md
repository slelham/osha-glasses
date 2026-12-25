# Jarvis launcher for Meta glasses

Say **"Hey Meta, start Jarvis"** on your Meta glasses, and this app starts a
Mini Glasses Relay session on Stevens-Mini. Speech is transcribed on the iPhone
with on-device `SFSpeechRecognizer`, the transcript is posted as JSON, and the
Mini's Daniel-voice WAV plays back on the glasses.
**"Hey Meta, open the Jarvis app"** also works.

The Grok Bot Shortcut remains available as a secondary path.

```
"Hey Meta, start Jarvis"
        │
   Meta glasses ──► Meta AI app ──► Jarvis (this app)
                                       │  primary: HTTPS Mini Glasses Relay
                                       │  POST /glasses/trigger
                                       │  POST /glasses/sessions/<id>/audio
                                       ▼
                         Stevens-Mini  https://grok-mini.taildcf19f.ts.net
```

**On your Home Screen this app is labeled "Jarvis".** Meta matches the display
name against what you say. The bundle ID stays `dev.lelham.osha-glasses`.
The real Grok Bot app keeps its own "Grok Bot" icon.

## What you need

- An iPhone on iOS 18 or later with the Meta AI app and supported glasses
  (Ray-Ban Meta Gen 1 or Gen 2, Ray-Ban Display, Oakley Meta HSTN or Oakley Meta
  Vanguard)
- Developer Mode on in Meta AI (Settings → App Info → tap the version 5 times)
- The Mini glasses Bearer Token (entered in the app; never committed to git)
- A GitHub account (to download builds) and a free Apple ID
- AltStore Classic on your iPhone (installed once from a Windows PC or Mac)

## 1. Get Osha.ipa

GitHub builds the app, so you don't need a Mac or Xcode. This repo is public, so the
macOS build machines are free.

- **From a build:** open the repo's **Actions** tab, open a green **Build Osha** run, and
  download the **Osha-ipa** artifact while signed in to GitHub. It's a zip; unzip it to get
  **Osha.ipa**. Artifacts are kept for 30 days.
- **From Releases:** once the code is merged to `main`, open the **Releases** page on your
  iPhone and download **Osha.ipa** from the "latest" release.

The Home Screen name is **Jarvis**. The IPA file is still named `Osha.ipa` because the
Xcode product name stays `Osha`.

## 2. Install with AltStore

1. Install AltStore Classic on your iPhone using AltServer on your PC (one time).
2. On the iPhone, turn on Developer Mode (Settings → Privacy & Security), install
   LocalDevVPN from the App Store, and tap **Set up Remote AltServer** in AltStore's settings.
3. In AltStore, go to **My Apps**, tap **+**, and choose **Osha.ipa**.

AltStore refreshes the app in the background every week. The PC can stay off. SideStore
also works if you already use it: add **Osha.ipa** from its **My Apps** tab.

## 3. Connect Jarvis to Meta AI

1. Open Jarvis and tap **Connect to Meta AI**.
2. Approve it in the Meta AI app. You'll come back to Jarvis.
3. Status should show **Meta AI: Connected** and **Hey Meta: Listening**.

## 4. Configure Mini Glasses Relay

1. Leave **Talk path** on **Mini Glasses Relay**.
2. Server URL defaults to `https://grok-mini.taildcf19f.ts.net`.
3. Paste the Bearer Token and tap **Save Token**. The token is stored in the iOS Keychain. A local `Config/LocalToken.txt` file, if present at build time, can seed the Keychain once; that file is gitignored and is never committed.
4. Bot Name defaults to `jarvis`.
5. Tap **Check Mini connection**.

The app talks to the Mini with plain `URLSession` HTTPS:

- `GET /glasses/status`
- `POST /glasses/trigger` with `{"source":"ios-glasses","bot":"<bot>"}`
- `POST /glasses/sessions/<session_id>/audio` with `{"text":"<transcribed speech>"}` (default)
- Optional helper: the same path can still upload a 16 kHz mono 16-bit PCM WAV
- `POST /glasses/stop` with `{"session_id":"<session_id>"}`

Every request sends `Authorization: Bearer <token>`. There is no VoIP background mode
and no PushKit.

## 5. Use it

Put on your glasses and say **"Hey Meta, start Jarvis."** **"Hey Meta, open the Jarvis app"**
also works.

Then:

1. Voice launch, or tap **Start**, opens a Mini session and begins listening.
2. Speak normally. After you pause for about 1.2 seconds, Jarvis sends the transcript as JSON. **Send now** is an optional shortcut.
3. The app shows `X-Transcript` and `X-Reply-Text`, plays the returned WAV, then listens again for the next turn.
4. Say **stop**, **goodbye**, **bye**, **bye jarvis**, **end session**, or **hang up**, or tap **Stop**, to end the session.

## Secondary path: Grok Bot Shortcut

If you switch **Talk path** to **Grok Bot Shortcut**, or tap **Test: call Jarvis now**:

1. In the Shortcuts app, create a shortcut named exactly **Call Jarvis**.
2. Give it one action: **Grok Bot → Start Voice Chat**, with the Bot set to **Jarvis**.
3. The shortcut name in this app must match the Shortcuts app exactly.

## If something doesn't work

- **Mini returns unauthorized:** save the current Bearer Token again. The app never ships a token.
- **The test button doesn't call Jarvis:** the shortcut name in the app must match the
  Shortcuts app exactly. The default is **Call Jarvis**.
- **Meta AI says it can't open the app:** wait up to an hour after connecting, restart
  the glasses, and try again. Voice launch in Developer Mode isn't officially supported
  by Meta, though it has worked for other developers.
- **Nothing happens with the phone locked:** iOS may need you to unlock before Jarvis
  can start recording. Try with the phone unlocked first.

The **Recent activity** list in the app shows each step, which helps pinpoint where it stops.

## Repo layout and SDK notes

- `Osha/` holds the Swift sources. Mini Glasses Client Mode lives in `Osha/MiniGlasses/`.
- `OshaTests/` holds unit tests for the typed API contract, WAV codec, and secret scan.
- `project.yml` is the XcodeGen spec. The Xcode project is generated during the build.
- `Config/Info.plist` has to stay at that path because `project.yml` references it.
  `CFBundleDisplayName` is `Jarvis`.
- Meta AI returns to this app at the Universal Link `https://lelham.dev/wearables`. That full HTTPS URL is `MWDAT.AppLinkURLScheme` and must match the Universal link on Wearables Developer Center project `UPQKH469LQ.dev.lelham.osha-glasses`. `Config/Osha.entitlements` claims `applinks:lelham.dev` and `applinks:www.lelham.dev`. Host an `apple-app-site-association` file at `https://lelham.dev/.well-known/apple-app-site-association` that lists this app and allows `/wearables`. The custom scheme `oshaglasses` stays registered as a Developer Mode fallback.
- `.github/workflows/build.yml` builds every push and pull request. Only pushes to `main`
  update the "latest" release.
- Meta's Wearables Device Access Toolkit (DAT) is pinned to exactly **1.2.0**. Voice
  invocations are an Experimental API that may change between minor releases, and this code
  was checked against the 1.2.0 `MWDATCore` interface. Before upgrading, recheck the voice
  code in `Osha/OshaLauncher.swift`.
- `MetaAppID` and `ClientToken` stay `0` for Developer Mode. Team ID for the Wearables
  project is `UPQKH469LQ`.

Forked from [mrbadana/Jarvis](https://github.com/mrbadana/Jarvis), which did the original
work. The voice-launch code follows Meta's BirdSpotter sample.
