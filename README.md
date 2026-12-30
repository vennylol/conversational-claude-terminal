# Conversational Claude Terminal

Talk to [Claude Code](https://claude.com/claude-code) hands-free, from any window on your PC.

Press a shortcut once, say what you want, and stop talking. Your message is written up, sent to your Claude Code
session, and it starts listening again. You don't press Enter, switch windows or touch the keyboard, so you can be
reading something else, or playing a game, while you talk.

> An unofficial hobby project. It isn't made or endorsed by Anthropic, OpenWhispr or Herdr.

## How it works

```mermaid
flowchart LR
    you([You talk]) --> ow[OpenWhispr<br>speech to clean text]
    ahk[claude-voice.ahk<br>shortcut, silence detection, status bar] -- start / stop --> ow
    ow -- finished text --> ahk
    ahk -- SSH --> say[say.py]
    say --> herdr[Herdr]
    herdr --> claude[Claude Code tab]
    subgraph Windows PC
        ow
        ahk
    end
    subgraph Machine running Claude Code
        say
        herdr
        claude
    end
```

1. **You press Win+H.** The script tells OpenWhispr to start recording, through OpenWhispr's local API.
2. **You talk, then stop.** The script watches the microphone's volume level. After 2 seconds of quiet it stops the recording.
3. **OpenWhispr writes it up**, removing the "um"s, and the script reads the finished text from OpenWhispr's history.
4. **The text goes over SSH to `say.py`**, which asks Herdr to submit it to the Claude Code tab you have open.
5. **It listens again**, until you say "stop listening", press the shortcut, or say nothing for 30 seconds.

Nothing is typed or pasted on your PC, which is why the window you're using keeps its focus.

A small bar in the bottom right shows what's happening: *Listening*, *Hearing you*, *Sending in 2*, *Writing it up*, *Sending*.

## What you need

On your Windows PC:

- Windows 11 (the only version tested)
- [OpenWhispr](https://github.com/OpenWhispr/openwhispr), for recording and transcription
- [AutoHotkey v2](https://www.autohotkey.com/)
- The OpenSSH client, which comes with Windows

On the machine where Claude Code runs (Linux tested):

- Claude Code, running inside [Herdr](https://herdr.dev)
- Python 3
- An SSH server you can log in to with a key, without typing a password

Herdr matters. An ordinary terminal has no way to accept a message from outside, but Herdr can type into a tab in the
background. It also knows which tabs are running Claude and whether Claude is waiting for an answer.

Built with OpenWhispr 1.12.8, AutoHotkey 2.0.36 and Herdr 0.9.5.

## Setup

**1. On the machine running Claude Code,** clone this repo into your home folder, then try a dry run with a Claude tab open in Herdr:

```bash
echo "hello" | ~/conversational-claude-terminal/server/say.py --dry-run
```

It should print `DRYRUN` and the name of your tab. Nothing is sent.

**2. In OpenWhispr,** choose your microphone and models, make one test dictation, then set:

| Setting | Value | Why |
|---|---|---|
| Activation | Tap, not hold | The script starts and stops it |
| Save history | On | The script reads your messages from it |
| Paste at cursor | Off | Otherwise it also pastes into whatever window you're in |
| Live transcription preview | Off | It makes OpenWhispr's panel flicker |
| Dictation sounds | Off | Otherwise it beeps on every message |
| Meeting detection | Off | It pops up when other apps use the mic |

Then add the lines from [docs/cleanup-prompt.md](docs/cleanup-prompt.md) to its cleanup prompt.

With "Paste at cursor" off, OpenWhispr's own dictation shortcut no longer types for you either.

**3. On your PC,** copy the `windows` folder somewhere permanent. Copy `config.example.ini` to `config.ini` and set `Host`
to the machine from step 1.

**4. Check it.** In a terminal in that folder:

```powershell
& "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe" claude-voice.ahk --check
```

This writes `check.txt`, which should say `ok` for OpenWhispr, history and the server, and list your microphones.

**5. Run `claude-voice.ahk`** and press Win+H. To start it with Windows, put a shortcut to it in the folder that opens
when you press Win+R and type `shell:startup`.

### If Win+H opens Windows voice typing

Set a different `Hotkey` in `config.ini`. Or, in PowerToys Keyboard Manager, remap the shortcut Win+H to F24, which the script always listens for.

## Using it

- **"Stop listening"** anywhere in a message sends the rest of it, then switches off.
- **The shortcut** switches off straight away and throws away anything unsent.
- **Coughs and "mm-hmm"** are ignored.
- **If a message can't be sent**, the bar says why and the message is left on your clipboard. That includes when Claude
  is waiting for you to answer a question.
- **Misheard names:** add them to OpenWhispr's dictionary:
  `powershell -ExecutionPolicy Bypass -File dictionary.ps1 add "Herdr" "Kubernetes"`

Timings, the shortcut and the microphone are in `config.ini`. Restart the script after changing it.

## Know this before you use it

- **Everything it hears goes to Claude Code.** That includes people in the room and voice chat, if your mic picks them up.
  Claude Code can run commands, so keep its permission prompts on and switch this off when you're not using it.
- **Privacy:** with local models, OpenWhispr transcribes on your PC. The text then goes to your own machine over SSH, and
  from there to Claude like anything else you type. OpenWhispr keeps its own history. The script's `log.txt` holds
  volume levels, timings and errors, not your words.
- **Games with anti-cheat:** this is an AutoHotkey script, and some anti-cheat systems object to AutoHotkey even when it
  does nothing to the game. Check the rules of your game. Using it is at your own risk.
- **It can break.** It relies on OpenWhispr's local API, which could change in an update.

## Troubleshooting

| Problem | Try |
|---|---|
| "OpenWhispr isn't answering" | Open OpenWhispr. The script finds it through `%USERPROFILE%\.openwhispr\cli-bridge.json`. |
| "Couldn't reach the server" | Run `ssh -o BatchMode=yes yourhost hostname`. It must work without asking anything. |
| "No Claude tab open in Herdr" | Click the Claude tab in Herdr, so it's the one in front. |
| It never sends | Background noise counts as talking. Raise `MinLevel`, using the `room=` and `max=` values in `log.txt`. |
| It misses quiet speech | Lower `MinLevel`. |
| It sends too early | Raise `QuietMs`. |
| It follows the wrong microphone | Set `Mic` to part of the right one's name, as listed in `check.txt`. Useful with Voicemeeter and similar. |

## Files

| File | What it does |
|---|---|
| `windows/claude-voice.ahk` | The script that runs on your PC |
| `windows/config.example.ini` | Settings, to copy to `config.ini` |
| `windows/dictionary.ps1` | Lists, adds and removes words in OpenWhispr's dictionary |
| `server/say.py` | Submits a message to the open Claude Code tab in Herdr |
| `docs/cleanup-prompt.md` | Lines to add to OpenWhispr's cleanup prompt |
