# Murmur — the free, open-source voice dictation app for Mac

## No need for Wispr Flow. No need for Superwhisper. No need for any closed-source dictation tool.

**Just get Murmur.** Tap a key, talk, tap again — your words are typed into whatever app you're in.
Slack, Notes, your browser, your code editor, Terminal, email, ChatGPT… anywhere you can type, you can talk.

- 🆓 **Free forever.** MIT licensed. No subscription, no account, no paywall, no telemetry.
- 🔓 **Open source.** Read every line (~3,300 of Swift), change it, ship your own version.
- ⚡ **Dead easy.** One key. That's the whole app.
- 🍎 **Native Mac.** Real Liquid Glass bar that drops out of the top of your screen like a Dynamic Island. No Electron.

<!-- Add a screen recording / GIF here: it is the single biggest thing for stars. -->

## What you get

- **One key.** Tap **Right ⌥** to start, tap again to insert. Hands-free, as long as you like.
- **Optional hold-to-talk.** Turn it on in Settings: hold a key, release to insert.
- **Works in every app.** It types where your cursor is. No copy-paste dance — your clipboard is restored afterwards.
- **Looks like it belongs on your Mac.** Real macOS Liquid Glass, a morphing top-of-screen bar, a live waveform.
  Invisible when you're not dictating.
- **Private.** Uses Apple's built-in speech recognition, with an optional fully on-device mode. No servers of ours.
- **Simple.** Esc cancels. Everything in Settings is explained in plain words.
- **Native.** Pure Swift / SwiftUI / AppKit. No Electron, no Python, no model downloads.

## Install

Requires **macOS 26 (Tahoe) or later**.

```bash
git clone https://github.com/SAILInnovate/murmur.git
cd murmur
./build.sh run
```

Then allow the three permissions Murmur asks for:

| Permission | Why |
| --- | --- |
| Microphone | To hear you — only while you're dictating. |
| Speech Recognition | Apple's engine turns your voice into text. |
| Accessibility | Lets Murmur notice your key and press ⌘V to type the text for you. |

> **Tip — sign your build.** macOS ties permissions to the app's code signature. An unsigned/ad-hoc build gets a new
> signature on every rebuild, so macOS forgets Accessibility and Murmur can only copy text instead of typing it.
> `build.sh` signs with the first "Apple Development" certificate in your keychain (a free Apple ID in Xcode creates one),
> or set `SIGN_IDENTITY` / create a `.sign-identity` file.

## Use

| Key | What it does |
| --- | --- |
| **Tap Right ⌥** | Start dictating. Tap again to insert. |
| **Esc** | Cancel — nothing gets typed. |
| *(optional)* **Hold a key** | Hold while you speak, release to insert. |

Change keys, language, punctuation, on-device mode and more from the menu-bar icon → Settings.

## Troubleshooting

Murmur writes a plain-text log to `~/Library/Logs/Murmur.log` — every key press, what it heard, and whether the paste was sent.

- *"Copied" but nothing typed* → Accessibility isn't granted to this exact build. System Settings → Privacy & Security →
  Accessibility → remove Murmur with **−**, then add it again.
- Preview the bar without a microphone: `open -n HoldToDictate.app --args --demo-hud`

## Roadmap / ideas

Contributions welcome — open an issue or PR.

- [ ] Notarized, downloadable release (no build step)
- [ ] Optional Whisper / on-device model backend
- [ ] Custom vocabulary & snippets
- [ ] Per-app behaviour

## License

MIT — do whatever you like. If Murmur is useful to you, a ⭐ helps others find it.

<sub>Keywords: macOS dictation app, speech to text Mac, voice typing, push-to-talk, push to talk dictation, open source Wispr Flow alternative, Superwhisper alternative, Swift, SwiftUI, Liquid Glass, Dynamic Island, menu bar app.</sub>
