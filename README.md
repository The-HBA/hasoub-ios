# hasoub for iPhone

A small companion app for [hasoub](https://github.com/The-HBA), a self-hosted tracker that books
bank SMS messages on your own server. The app takes bank messages from an iOS Shortcut, keeps them
in a queue on the phone, and delivers them to your own hasoub when it can be reached.

Status: early test build (step P4.S12 of the hasoub plan). No App Store, no paid developer account:
the app is sideloaded with SideStore and a free Apple ID.

## What it does

- **Send to hasoub** (Shortcuts action): adds one message to the queue. No network, so it is fast in
  a Repeat over many messages and safe offline. A message already waiting or sent in the last
  14 days is skipped.
- **Send waiting messages**: delivers the queue to your hasoub's `POST /ingest` in batches. If
  hasoub cannot be reached, everything stays waiting for the next run.
- **hasoub last sent date**: the date to search messages from, so Find Messages only returns new ones.
- Pairing by scanning the code in hasoub's Settings > Phone setup (or pasting its text). The token
  and proxy headers stay in the iPhone's Keychain, on this device only.

## Install (SideStore)

1. Install SideStore on the iPhone, following https://docs.sidestore.io (needs a computer once,
   to make the pairing file).
2. On the iPhone, download the newest `hasoub-<build>.ipa` from this repository's
   [Releases](https://github.com/The-HBA/hasoub-ios/releases) (every green build of main is published
   there as a pre-release).
3. In SideStore: My Apps > + > pick the `.ipa`. Sign in with your Apple ID when asked.
4. Open hasoub, tap "Pair with hasoub", scan the pairing code.
5. Set up the Shortcut with the steps under "How to set up the Shortcut" in the app.

A free Apple ID signs apps for 7 days. Keep SideStore's background refresh on, or refresh by hand;
the app shows the days left.

## Build

CI builds it on a GitHub-hosted macOS runner (`.github/workflows/build.yml`): XcodeGen generates
the project from `project.yml`, `xcodebuild` builds with code signing off, and the `.app` is zipped
into `Payload/` as an unsigned `.ipa`, and a green build of main is published as a pre-release. The pure logic lives in the Swift package `HasoubCore`
(Foundation only); its tests also run on Linux:

```
docker run --rm -v "$PWD/HasoubCore:/pkg" -w /pkg swift:6.0 swift test
```

## Rules for this repository

It is public. It never holds tokens, server addresses, pairing codes or real messages; CI runs a
secret scan on every push, and only GitHub-hosted runners are used.
