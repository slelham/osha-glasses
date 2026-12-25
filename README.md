# Osha launcher for Meta glasses

Say **"Hey Meta, open the Grok app"** on your Meta glasses, and this app starts a
Grok Bot voice chat with your Bot named Osha. You talk through the glasses.

```
"Hey Meta, open the Grok app"
        │
   Meta glasses ──► Meta AI app ──► Osha (this app)
                                       │  runs the "Call Osha" shortcut
                                       ▼
                         Grok Bot › Start Voice Chat › Osha
```

**On your Home Screen this app is labeled "Grok", not "Osha".** Meta matches the
display name against what you say, so the name has to stay. The real Grok Bot app
keeps its own "Grok Bot" icon; this launcher is the "Grok" icon and shows "Osha"
at the top when opened.

## What you need

- An iPhone on iOS 18 or later with the Meta AI app, the Grok Bot app, and supported
  glasses (Ray-Ban Meta Gen 1 or Gen 2, Ray-Ban Display, Oakley Meta HSTN or Oakley Meta
  Vanguard)
- Developer Mode on in Meta AI (Settings → App Info → tap the version 5 times)
- A GitHub account (to download builds) and a free Apple ID
- AltStore Classic on your iPhone (installed once from a Windows PC or Mac)

## 1. Make the "Call Osha" shortcut

1. In the Shortcuts app, create a shortcut named exactly **Call Osha**.
2. Give it one action: **Grok Bot → Start Voice Chat**, with the Bot set to **Osha**.
3. Run it once by hand to allow any prompts and check that Osha answers.

## 2. Get Osha.ipa

GitHub builds the app, so you don't need a Mac or Xcode. This repo is public, so the
macOS build machines are free.

- **From a build:** open the repo's **Actions** tab, open a green **Build Osha** run, and
  download the **Osha-ipa** artifact while signed in to GitHub. It's a zip; unzip it to get
  **Osha.ipa**. Artifacts are kept for 30 days.
- **From Releases:** once the code is merged to `main`, open the **Releases** page on your
  iPhone and download **Osha.ipa** from the "latest" release.

## 3. Install with AltStore

1. Install AltStore Classic on your iPhone using AltServer on your PC (one time).
2. On the iPhone, turn on Developer Mode (Settings → Privacy & Security), install
   LocalDevVPN from the App Store, and tap **Set up Remote AltServer** in AltStore's settings.
3. In AltStore, go to **My Apps**, tap **+**, and choose **Osha.ipa**.

AltStore refreshes the app in the background every week. The PC can stay off. SideStore
also works if you already use it: add **Osha.ipa** from its **My Apps** tab.

## 4. Connect Osha to Meta AI

1. Open Osha (the new "Grok" icon) and tap **Connect to Meta AI**.
2. Approve it in the Meta AI app. You'll come back to Osha.
3. Status should show **Meta AI: Connected** and **Hey Meta: Listening**.
4. Tap **Test: call Osha now** to check the shortcut.

## 5. Use it

Put on your glasses and say **"Hey Meta, open the Grok app."** Include "the", and say
"open" rather than "start".

## If something doesn't work

- **The test button doesn't call Osha:** the shortcut name in the app must match the
  Shortcuts app exactly. The default is **Call Osha**.
- **Meta AI says it can't open the app:** wait up to an hour after connecting, restart
  the glasses, and try again. Voice launch in Developer Mode isn't officially supported
  by Meta, though it has worked for other developers.
- **Nothing happens with the phone locked:** iOS may need you to unlock before Osha
  can switch to Shortcuts. Try with the phone unlocked first.
- **Backup:** set your iPhone's Action Button to the "Call Osha" shortcut.

The **Recent activity** list in the app shows each step, which helps pinpoint where it stops.

## Repo layout and SDK notes

- `Osha/` holds the Swift sources. The duplicate copies at the repo root were removed.
- `project.yml` is the XcodeGen spec. The Xcode project is generated during the build.
- `Config/Info.plist` has to stay at that path because `project.yml` references it.
- Meta AI returns to this app at the Universal Link `https://www.lelham.dev`. That full HTTPS URL is `MWDAT.AppLinkURLScheme` and must match the Universal link on Wearables Developer Center project `UPQKH469LQ.dev.lelham.osha-glasses`. `Config/Osha.entitlements` claims `applinks:www.lelham.dev` and `applinks:lelham.dev`. Host an `apple-app-site-association` file at `https://www.lelham.dev/.well-known/apple-app-site-association` that lists this app. The custom scheme `oshaglasses` stays registered as a Developer Mode fallback.
- `.github/workflows/build.yml` builds every push and pull request. Only pushes to `main`
  update the "latest" release.
- Meta's Wearables Device Access Toolkit (DAT) is pinned to exactly **1.0.1**. Voice
  invocations are an Experimental API that may change between minor releases, and this code
  was written against 1.0.1. Before upgrading, recheck the voice code in
  `Osha/OshaLauncher.swift`.

Forked from [mrbadana/Jarvis](https://github.com/mrbadana/Jarvis), which did the original
work. The voice-launch code follows Meta's BirdSpotter sample.
