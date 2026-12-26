# Prism

Prism is a phone app for Android: a dialer, a call log, contacts, and the screen you use during a call. It is a modified fork of One Dialer by Syed Arham Raza, changed and kept for personal daily use. Its main addition is call recording that captures both sides of a call, without root.

## Based on One Dialer

Prism is based on One Dialer by Syed Arham Raza:

https://github.com/syedarhamraza/one-dialer

It is licensed under the GNU General Public License v3.0, with the additional terms the upstream project adds under section 7 of that licence. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

This repository is a modified version. It is not an official build of One Dialer, and it is not affiliated with or endorsed by the original author. As the upstream trademark terms require, it is not named One Dialer and it does not use One Dialer's name, logo or icons.

The attribution those terms require is kept in the app. **Settings › About Prism** shows "Based on One Dialer by Syed Arham Raza (https://github.com/syedarhamraza/one-dialer)", and under it: "Prism is a modified version of One Dialer, not an official build. It is not affiliated with or endorsed by the original author."

## What it does

- **Keypad with T9 search.** Type digits and the keypad finds contacts by name, by initials, or by any part of a number. Speed dial on the keys, and a copied number can be pasted with one tap.
- **Contacts.** Favourites, an A–Z index, search, merging duplicates, and a default SIM per contact.
- **Recents.** Call history with notes, a missed-calls filter, and call back with the SIM you choose.
- **A full in-call screen.** Answer and decline, hold, swap, merge into a conference, mute, the in-call keypad, and audio to the speaker, earpiece, Bluetooth or a headset. Dual SIM throughout: a default SIM per contact, or ask every time.
- **Call screening and blocking.** Android's own block list and screening role, so a blocked number is rejected before it rings: block a number, a prefix or a contact, and add rules for private and unknown callers.
- **Copied numbers.** A phone number you copy is offered above the keypad as a chip, or as a Paste key, and it is pasted only when you tap it (Settings › Keypad › Copied numbers).
- **Call recording.** Described below.

## Call recording

Recording both sides of a call is the reason this fork exists, and it needs one setup step before it will work.

Android does not give an ordinary app call audio. The call's audio can only be opened by a process that holds `CAPTURE_AUDIO_OUTPUT`, and on a stock phone that means the shell user. So Prism runs a small helper as the shell user (uid 2000), started once from a computer over a USB cable with `adb`. Nothing is rooted and nothing is installed system-wide: the helper is code inside Prism's own APK, started with `app_process`.

**To arm it:** Settings › Call recording shows the exact command, with the APK path, the recordings folder and the token already in it, and a Copy button. Connect the phone by USB, paste the command into a terminal on the computer, and it stays armed. The same command is also printed for a terminal app on the phone, if you would rather not use a computer.

Two things you need to know:

- **Developer options must stay on while you record on this device.** Turning them off kills the helper.
- **The helper stops when the phone restarts.** Arm it again with the same command. The app notices and says so, instead of going quiet and losing the recording.

The helper tries the call's own audio first, then captures uplink and downlink separately and mixes them, then the voice-communication path, and only then the microphone. If it has to settle for the microphone it says so, in the app and in that recording's log, because a microphone recording holds only your side.

Recordings are WAV files (48 kHz, mono, 16-bit) in the app's own folder. Prism lists them with the date, length, size and the source that recorded each one, plays them, and lets you rename, star, share and delete them. On the call screen, Record sits in the call's More menu.

Call recording laws differ by country and region, and some places require everyone on the call to agree. Check the rules where you are.

## Privacy

No telemetry, no analytics, and no crash reporting. The release manifest asks for no `INTERNET` permission, so the app has no way to send anything anywhere, even if something asked it to.

That is checked against the built APK rather than claimed. The merged manifest of the APK attached to v0.1.0 has no `android.permission.INTERNET`, and no SMS, storage or location permission either. The app and its recording helper talk through files in the app's own folder rather than a socket, for the same reason.

The permissions it asks for are the ones a dialer needs: phone and call log, contacts, camera for carrier video calls, notifications and full-screen intent for ringing, Bluetooth for audio routing, vibrate and a wake lock for the call screen, the phone's own fingerprint or face prompt for the app lock and the private vault, and the call screening role only if you turn on a blocking rule.

## Install

Download the APK from [Releases](https://github.com/kedarnathdev/one-dialer/releases).

It is debug-signed, so Play Protect will warn you about an unknown developer, and Android will ask you to allow installs from the browser or file manager you downloaded it with. That is expected for this build, not a sign that something is wrong.

The release notes list the sha256 of the APK they attach. Compare it before installing:

```
sha256sum prism-0.1.0-recording-arm64.apk
```

Prism needs Android 10 or newer. After installing, open it and set it as your default phone app; calls only route through it once it is the default.

## Build from source

Prism is a Flutter app with a Kotlin layer that talks to Android's Telecom framework. It builds with **Flutter 3.47.5** (stable) and **Java 17**. The Dart SDK constraint in `pubspec.yaml` is `^3.13.4`. It compiles against API 37 and runs on Android 10 (API 29) and newer.

```
flutter pub get
flutter build apk --release --target-platform android-arm64
```

The APK lands in `build/app/outputs/flutter-apk/`. Release builds use the debug key unless `android/key.properties` points at a keystore, which is why the published APK is debug-signed.

## Known limitations

- **Debug-signed.** Fine for sideloading, not acceptable for Google Play.
- **Recording needs developer options on**, and turning them off stops the helper.
- **Re-arming after a reboot.** The helper does not survive a restart; the app tells you it needs arming again.
- **If Prism is killed mid-recording, the helper can hold the audio source open** until it exits, because the stop command never arrives. The fix is designed and not built yet.
- **Tested on one phone only** (Realme, Android 17 / ColorOS). Another phone may refuse the call-audio sources; the app says which source it had to use.
