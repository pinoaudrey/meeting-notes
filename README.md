# Meeting Notes

A macOS menu bar app that shows your next calendar event, records meetings on
demand, transcribes them on your Mac, and drafts notes with Claude when you
press a button.

## What it does

- **Next event in the menu bar:** `Standup · 12m` before an event,
  `Standup · 18m left` during one. Click it for today's list.
- **Record on demand:** **Join & record** or **Record** on a calendar event, or
  **New recording** for a call, an in-person talk, or a voice note. It records
  your mic and the sound your Mac plays, so it works with Zoom, Meet, Teams,
  and anything else, with no bot in the call.
- **Transcribe on your Mac:** press **Stop**, and the transcript is ready soon
  after, split by speaker. **Mark who was there** puts names on the voices, and
  the app suggests people it has heard before.
- **Draft notes with Claude:** one button sends the transcript to Claude and
  saves a summary, decisions, action items, and open questions. Click a time in
  the notes to jump to that moment in the transcript.
- **Join reminder:** a notification 1 minute before each event.

Tell people when you record them. In many places the law requires it.

## Set it up

To build it, you need Xcode 26 or later, on a macOS version that runs it. Open
Xcode once so it finishes installing. The built app runs on macOS 14.2 or later.
The notes need [Claude Code](https://claude.com/claude-code). Everything else
works without it.

1. Build and install the app:

   ```bash
   ./make-app.sh --allow-bundle-id-signing
   mkdir -p ~/Applications
   cp -R "build/Meeting Notes.app" ~/Applications/
   open ~/Applications/"Meeting Notes.app"
   ```

2. Allow Calendar and Notifications when macOS asks. The first recording asks
   for Microphone and System Audio Recording.
3. **Calendar:** the app reads every account in the macOS Calendar app. To add
   Google or Outlook, open System Settings › Internet Accounts, add the
   account, and turn on Calendars. Choose which calendars count in the app's
   Settings.
4. **Claude:** run `claude` once in Terminal and log in. The app uses that
   login, and drafts count toward your Claude plan.

The first transcription downloads the speech model, so it takes longer.

### Signing

`--allow-bundle-id-signing` is the quick way. Its weak point: any app on your
Mac that claims the same bundle id also gets this app's microphone and system
audio access. For a stronger signature, run `./make-app.sh` with no option. It
prints the steps to create a local certificate, once.

## What leaves your Mac

- **Audio never does.** Transcription and speaker separation run on your Mac
  with [FluidAudio](https://github.com/FluidInference/FluidAudio). The app
  downloads their models from Hugging Face on first use.
- **A transcript leaves only when you press Draft notes.** It goes to Claude
  through Claude Code: the text, the title, and the names or emails of the
  people invited. That run has no tools and none of your own Claude Code
  settings, so nothing said in a meeting can make Claude act on your Mac.
- **Voiceprints stay local.** They are in `~/Meetings/people.json` and in each
  meeting's `speakers.json`.

## Your files

Each meeting is a folder in `~/Meetings`, readable only by you:

| File | What it holds |
| --- | --- |
| `transcript.md` | The transcript, with names |
| `notes.md` | The notes. Edit it freely |
| `mic.m4a`, `system.m4a` | Your side and the other side |
| `meeting.json`, `transcript.json`, `speakers.json` | What the app needs |

To delete a meeting, delete its folder.

## Good to know

- Use headphones when you can. Through speakers, your mic also hears the call.
  The app removes the repeats, but headphones give a cleaner transcript.
- You can draft notes before you name the voices. The notes then say
  "Speaker 2". Name them later, then use the pencil button in the Meetings
  window to draft again.
- **Shared mic** is for a mic that more than one person spoke into. Its turns
  show as "In the room".
- To change what the notes look like, edit `instructions` in
  `Sources/NextMeetingCore/NotesDraft.swift` and build again.

## Development

```bash
swift test
```

`NextMeetingCore` holds the logic with no Mac frameworks, `MeetingAudio` records
and transcribes, and `NextMeeting` is the app. Inside the built app,
`MeetingNotes --render-panel <dir>` and `--render-meetings <dir>` draw the
windows to PNGs from made-up data.

## License

[MIT](LICENSE)
