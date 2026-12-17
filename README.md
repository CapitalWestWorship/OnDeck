# On Deck

Stage alerts for the worship team. A MIDI cue from ProPresenter (or a Send button) texts the people scheduled on the current service in Planning Center.

## Build the DMG

You need Xcode, or just the Command Line Tools (`xcode-select --install`).

```bash
cd ~/ClaudeCodeApps/OnDeck
chmod +x build.sh
./build.sh
```

This creates `build/OnDeck-<version>.dmg` (for example `OnDeck-0.2.0.dmg`), using the version in `Support/Info.plist`. Open it and drag **On Deck** into Applications.

The app is signed for your own Mac only (ad-hoc). If you copy the DMG to another Mac, right-click the app and choose **Open** the first time.

## First run

1. **Demo mode is on.** The roster is a sample and nothing is actually sent. The log shows what *would* have gone out.
2. **Settings → Planning Center:** paste a Personal Access Token (Application ID + Secret from api.planningcenteronline.com/oauth/applications), click **Connect**, then choose your service type. Settings open in their own window and save as you type, so you can switch to a browser to copy keys.
3. **Settings → Service windows:** set the days and times your services run each week, and add **one-time services** (Christmas Eve, Easter) with their own date. Each window can use its own Planning Center service type. Cues and messages only send while a window is live.
4. **Settings → Sending:** everything sends from the Messages app on this Mac. Pick **iMessage** (Apple devices only) or **Text messages through a linked iPhone** (reaches iPhone and Android). For text messages, sign an iPhone in to the same Apple account and turn on Settings → Apps → Messages → Text Message Forwarding → this Mac. Click **Check Messages**, then **Send test** with your own number. The first send asks for permission to control Messages.
5. **Settings → MIDI:** On Deck creates its own MIDI port called **On Deck**. In ProPresenter, add a MIDI note action to a slide, choose **On Deck** as the output, and check that **Last note received** updates. (No IAC Driver needed. To also listen to other MIDI devices, turn on **Also listen to other MIDI sources**.) Under **Note names**, pick whether note 60 is called C3 or C4 so names match ProPresenter. In a cue, you can type the note as a number (60) or a name (C3).
6. Turn **demo mode** off (Settings → Planning Center, or the Service menu).

## How it decides who gets a message

- A cue or custom message only sends while a **service window** is live.
- It goes to people on the Planning Center plan whose **service time** falls in that window (from an hour before it opens to when it closes).
- **Confirmed and pending** people get it. People who **declined** don't.
- Each cue chooses its **teams** (none checked = everyone on the service). The message bar requires picking teams every time.
- The same MIDI cue firing twice within 20 seconds only sends once.

## Menu bar

- **On Deck → Settings…** (⌘,)
- **File → New Cue** (⌘N)
- **Service:** Refresh Roster (⌘R), Pause MIDI Cues (⇧⌘P), Demo Mode
- **Send:** Send Via (iMessage / text messages through iPhone), Send Test Message (⇧⌘T)

## Where things are stored

- Settings and log: `~/Library/Application Support/On Deck/`
- API keys and secrets: `keys.json` in the same folder, readable only by your Mac account. They're not in the Keychain, so the app never asks for your login password.
- **Settings → Export settings…** saves cues, windows and phrases (no API keys) for backup or another Mac.

## Notes

- iMessage only reaches Apple devices. To reach Android phones, use text messages through a linked iPhone, and keep that iPhone on and connected.
- Split teams (people assigned to only one of several service times on a plan) are treated as on every time in that plan for now.
- Fonts: Barlow and Barlow Condensed, SIL Open Font License (`Resources/Fonts/OFL.txt`).

## Project layout

```
Package.swift            Swift package (macOS 13+)
Sources/OnDeck/
  OnDeckApp.swift        App, window, menu bar commands
  AppModel.swift         Engine: clock, roster, MIDI, sending, log
  Models.swift           Cues, service windows, settings
  Schedule.swift         Service window math, phone numbers, MIDI parsing
  PlanningCenter.swift   Services + People API client, demo roster
  Senders.swift          Messages app sender (iMessage or text via linked iPhone)
  MIDI.swift             CoreMIDI: the "On Deck" virtual port (+ optional listening to other sources)
  Store.swift            JSON settings + API keys file
  Theme.swift            Colors, type, cue lamp
  StatusStrip.swift, CueSheet.swift, CueEditor.swift,
  SidePanel.swift, MessageBar.swift, SettingsPanel.swift
Resources/               Icon and fonts
Support/Info.plist
build.sh
```
