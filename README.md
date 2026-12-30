# hasoub for iPhone

A small companion app for [hasoub](https://github.com/The-HBA), a self-hosted tracker that books
bank SMS messages on your own server. The app also exports chats to a text file (below). For tracking, it takes bank messages from an iOS Shortcut, keeps them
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

## Chat export

Saves every message of the senders you name, from a date until now, to one `chat-export.txt` on the
iPhone. Only Shortcuts can read Messages, so a Shortcut reads one page of at most 500 messages and
ends; the app then starts it again for the next page with a silent notification. When one run reads
several pages, iOS asks for permission again and again, even after Always Allow. The app chooses the
dates of each page and halves a page that is too full. A broken run is repeated, and a paused export
continues where it stopped. Needs iOS 27 (the notification automation); on iOS 26 the Shortcut can be
run by hand once per page.

Layout, oldest first:

```
yyyy-MM-dd HH:mm:ss | <chat name>
<full text>
----------
```

A sender name matches any chat name that contains it, ignoring case. A message read twice is written
once. The export stays in the app until you delete it or start a new one; it is not backed up and is
never sent anywhere by the app.

### The Shortcut

1. Begin import page (hasoub).
2. Import from date (hasoub).
3. Import to date (hasoub).
4. Find Message, All are true: Date is after "Import from date"; Date is before "Import to date". Sort by Date, Oldest First. Limit on, 500.
5. Count Items in Message.
6. Import senders (hasoub).
7. Messages to read (hasoub): Count, and Page = Begin import page.
8. Repeat with each item in "Messages to read". Steps 9 to 15 are inside it.
9. Get Item at Index "Repeat Item" from Message.
10. Match "Import senders" in Item from List > Conversation.
11. If Matches has any value. Steps 12 to 15 are inside it.
12. Format Date: Item from List > Date. Date Format: ISO 8601, Include ISO 8601 Time on.
13. Dictionary, three Text rows: chat = Item from List > Conversation; date = Formatted Date; body = Item from List > Body.
14. Text: Dictionary.
15. Save import message (hasoub): Text. Then End If, End Repeat.
16. Finish import page (hasoub), after End Repeat: Page = Begin import page.

Then add the automation "When I receive a notification from hasoub", with no filter, running at once without asking. It starts the Shortcut again for every page. The app sends these notifications silently.

Then open hasoub > Chat export, type the senders, choose the date and tap Start export. Choose Always
Allow when iOS asks during the first page. Keep the phone unlocked and charging during a long export.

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
