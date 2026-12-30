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

Saves every message of the senders you name, over any period, to one `chat-export.txt` on the
iPhone. Only Shortcuts can read Messages, and opening messages one by one is slow, so the Shortcut
hands hasoub the chat names of 500 messages at a time and opens only the positions hasoub picks.

Layout, oldest first:

```
yyyy-MM-dd HH:mm:ss | <chat name>
<full text>
----------
```

A sender name matches any chat name that contains it, ignoring case. A message fetched twice is
written once. The export stays in the app until you delete it or start a new one; it is not backed
up and is never sent anywhere by the app.

Actions: **New chat export**; **Chat positions to open** (Chat names, Wanted senders, Messages in
page, Last date of page); **Add message to chat export** (Date, Chat name, Text); **Get chat export
file** (optional, to use the file inside a Shortcut). If Shortcuts hands over fewer chat names than
there are messages, every message of that page is opened and checked, which is slow but complete;
the app counts such pages.

### Before the first run

- Settings > Apps > Shortcuts > Advanced: turn on "Allow Sharing Large Amounts of Data". Without it iOS may stop or ask when 500 chat names are handed to hasoub.
- The first run asks for permission to read Messages and to share with hasoub. Choose Always Allow.
- Keep the phone unlocked and charging during a long export.

### The Shortcut

1. New chat export (hasoub).
2. Ask for Input, type Text: "Sender names, separate several with |". Set Variable "wanted".
3. Ask for Input, type Date: "Export from which date?". Set Variable "cursor".
4. Repeat 500 times. Steps 5 to 11 are inside it.
5. Find Messages: ONE filter, Date is after "cursor". Sort by Date, Oldest First. Limit on, 500. No sender or content filter.
6. Count Items in the found Messages.
7. Get Item from List: Last Item of the found Messages.
8. Chat positions to open (hasoub): Chat names = the found Messages, then tap it and choose Conversation; Wanted senders = "wanted"; Messages in page = the Count; Last date of page = the Date of the last item.
9. Repeat with Each of the positions. Inside: Get Item from List, Item at Index = Repeat Item, from the found Messages; then Add message to chat export (hasoub): Date = its Date, Chat name = its Conversation, Text = its Content. End this Repeat.
10. If Count is less than 500: Stop This Shortcut. End If. (An empty page stops here too.)
11. Adjust Date: subtract 1 second from the Date of the last item. Set Variable "cursor" to the result.
12. End the Repeat 500 times.

Open hasoub > Chat export to see the count and dates, and to share chat-export.txt. Add no notification, alert or Show Result action.

### Prompt for the Shortcuts builder

The same text the app's copy button gives:

```
Create a shortcut named "Export Chat Fast". Use exactly these actions in this order.

1. The action "New chat export" from the app hasoub.
2. Ask for Input, type Text, with the prompt "Sender names, separate several with |". Set variable "wanted" to the answer.
3. Ask for Input, type Date, with the prompt "Export from which date?". Set variable "cursor" to the answer.
4. Repeat 500 times. Steps 5 to 11 are inside this repeat.
5. Find Messages with ONLY ONE filter: Date is after the variable "cursor". Sort by Date, order Oldest First. Turn Limit ON and get 500 items. Do NOT add a filter for sender, contact, conversation or content.
6. Count the items found in step 5.
7. Get Item from List: Last Item of the messages found in step 5.
8. The hasoub action "Chat positions to open": Chat names is the Conversation property of the messages found in step 5 (the whole list, not one item); Wanted senders is the variable "wanted"; Messages in page is the count from step 6; Last date of page is the Date property of the item from step 7.
9. Repeat with each item in the result of step 8. Inside this inner repeat: Get Item from List, Item at Index, using the inner Repeat Item as the index, from the messages found in step 5. Then the hasoub action "Add message to chat export": Date is that item's Date, Chat name is that item's Conversation, Text is that item's Content. End the inner repeat.
10. If the count from step 6 is less than 500, Stop This Shortcut. End the If.
11. Adjust Date: subtract 1 second from the Date property of the item from step 7. Set variable "cursor" to the result. Then end the Repeat 500 times.

Rules: do not add any notification, alert, Show Result or Quick Look action. Do not use any AI model. Do not send, delete or mark any message as read. Do not use Get Contents of URL.
```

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
