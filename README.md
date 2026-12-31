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

Saves every message of the chats you choose, between two dates, to one `chat-export.txt` on the
iPhone. Only Shortcuts can read Messages, so a Shortcut reads one page of at most 500 messages and
ends; the app then starts it again for the next page with a silent notification. When one run reads
several pages, iOS asks for permission again and again, even after Always Allow. The app chooses the
dates of each page and halves a page that is too full. A broken run is repeated, and a paused export
continues where it stopped. Needs iOS 27 (the notification automation); on iOS 26 the Shortcut can be
run by hand once per page.

The app shows the export one step per screen: chats, dates, start, progress (the date reached and a
percentage; Pause, Continue, Stop) and the finished file. The screen stays on while it reads and
Hasoub is in front.

A locked phone may answer a search with nothing, which must not pass for dates without messages. While
the phone's protected data is closed no run counts, a lock voids the run under way, and an empty run
just before a lock is read again. Reading goes on after unlocking; in case nothing starts it then, the
app retries after 1, 5, 15 and 30 minutes, later less often, or at once when hasoub is opened. How iOS
really behaves here has not been verified on a phone.

If the newest dates come back empty, they are read once more, at least 15 seconds later, before the
export counts as finished.

If Find Message's Limit is lower than 500, a cut-off run looks complete. A round count (10, 15, ...)
that no run has passed is therefore read again in smaller stretches of dates. If those hold more, the
app says to fix the limit; after three times that they hold no more, the count is taken as genuine.
A lower limit that is not a multiple of 5, or below 10, is not detected.

Layout, oldest first:

```
yyyy-MM-dd HH:mm:ss | <chat name>
<full text>
----------
```

The Shortcut hands over the chat names of a page and opens only the messages of the chosen chats. If the
names do not line up with the messages, it opens the whole page, and the app drops the other chats' messages
without saving them. The list of chat names stays on the iPhone. A message read twice is written
once. Chats with the most messages in earlier exports are listed first.

## My exports

The app keeps the last 10 finished exports in its own folder, and every unfinished one, which can be
continued. The oldest finished one goes only when a new one is finished. They are left out of iCloud
and computer backups. Each can be:

- **sent to your Hasoub** (nothing is sent without that tap): in parts of at most 500 messages, to
  `/ingest/upload/begin`, `part` and `finish` beside the address from pairing, with the same token and
  headers. A broken upload goes on with only the parts that are missing. The export then waits in
  Hasoub until you use or delete it there, for at most 14 days. A proxy in front of Hasoub must let
  `/ingest/upload/` through;
- **saved as a copy** through the iPhone's share sheet (Save to Files and the like);
- **deleted**, after a question.

The app is in English and Arabic, after the iPhone's language (or the language chosen for the app in
iOS Settings).

### The Shortcut

1. Import task (Hasoub).
2. If "Import task" is chats. Steps 3 to 5 are inside it.
3. Find Conversation, no filter. Sort by Date, Latest First. Limit on, 500.
4. Save chat list (Hasoub): Conversation > Display Name.
5. Stop this shortcut. Then End If.
6. Begin import page (Hasoub).
7. Import from date (Hasoub).
8. Import to date (Hasoub).
9. Find Message, All are true: Date is after "Import from date"; Date is before "Import to date". Sort by Date, Oldest First. Limit on, 500.
10. Count Items in Message.
11. Messages to read (Hasoub): Count; Page = Begin import page; Chat names = Message > Conversation.
12. Repeat with each item in "Messages to read". Steps 13 to 17 are inside it.
13. Get Item at Index "Repeat Item" from Message.
14. Format Date: Item from List > Date. Date Format: ISO 8601, Include ISO 8601 Time on.
15. Dictionary, three Text rows: chat = Item from List > Conversation; date = Formatted Date; body = Item from List > Body.
16. Text: Dictionary.
17. Save import message (Hasoub): Text. Then End Repeat.
18. Finish import page (Hasoub): Page = Begin import page.

Then add the automation "When I receive a notification from Hasoub", with the filter Title contains "hasoub import", running at once without asking. It starts the Shortcut again for the next messages. The app sends these notifications silently.

Then open Hasoub > Export chats, tap Scan chats, pick the chats, tap Next, pick the dates, and
tap Start export. Choose Always Allow when iOS asks. Keep the phone unlocked and charging during a long
export. Every message is saved as it is read: Pause keeps what is there, and Continue goes on.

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
docker run --rm -v "$PWD:/repo" -w /repo/HasoubCore swift:6.0 swift test --scratch-path /tmp/build
```

`LiveServerTests` also run the upload against a Hasoub with an empty database, when `HASOUB_URL` and
`HASOUB_TOKEN` name one. Running the build by hand with `screens` on takes pictures of every screen in a
simulator, with invented data.

The pixel letters in `App/Fonts` have their own licences (`App/Fonts/LICENSE.txt`).

## Rules for this repository

It is public. It never holds tokens, server addresses, pairing codes or real messages; CI runs a
secret scan on every push, and only GitHub-hosted runners are used.
