<p align="center"><img src="app/Resources/onit-app-icon.png" width="112" alt="OnIt app icon"></p>
<h1 align="center">OnIt</h1>
<p align="center">Tell your Mac what to do, by voice or text. OnIt does it in your own apps, with your own AI key.</p>

OnIt is a small bar that floats above your Dock. Say "fill in this form from my CV" or "open Notes and write today's date", and it clicks and types for you. It is free and open source, and there is no OnIt account or server.

<p align="center"><img src="docs/images/bar-rest.png" width="277" alt="The OnIt bar at rest, with its shortcut and a microphone button"></p>
<p align="center"><img src="docs/images/bar-hearing.png" width="464" alt="OnIt hearing the request: Tell Priya Thursday at 3 works"></p>
<p align="center"><img src="docs/images/bar-asking.png" width="464" alt="OnIt showing the message and asking: Send this to Priya Raman? Don't send, or Send"></p>

> **Early version.** Simple tasks often work, but many tasks still fail. Read the [known limits](#known-limits) first, and watch it while it works.

## What it does

- **Talk or type.** Hold <kbd>⌘</kbd> <kbd>⇧</kbd> <kbd>Space</kbd> and talk, or tap it and type. Speech becomes text on your Mac.
- **Works in the apps you have.** It reads the text and controls of the window in front, and takes a picture only when that isn't enough.
- **Checks first.** It asks before it clicks something that looks like send, delete or pay.
- **Stops when you say so.** <kbd>Esc</kbd> stops it, and moving the mouse pauses it.
- **Your choice of AI.** OpenAI, Claude, Gemini or DeepSeek, paid by you directly to them.

## How fast it is

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/benchmark-dark.png"><img src="docs/images/benchmark-light.png" width="760" alt="Bar chart of the median time to fill in the same job form: OnIt 8.7 seconds, Moonwalk 23.9, Skydive 24.1, openSkydive 35.7, Kalino 67.8, Freefall 71.3 and TuriX 207.1"></picture></p>

OnIt got all three Mac forms of [SkyBench](https://github.com/0xtigerclaw/skybench) completely right, in 8.9, 8.1 and 8.7 seconds, on an Apple M5 with OpenAI's gpt-6.1-terra. We ran OnIt ourselves, once per form. The other times are SkyBench's published ones, from other Macs, so they are a guide and not a race on the same computer. It is also one kind of form, and says little about other tasks.

This was measured with the version in [pull request 1](https://github.com/natworksai/onit/pull/1), which isn't in the download yet.

## Install

You need a Mac with an Apple chip, macOS 14 or later, and a key from one of the providers above.

1. Download `OnIt.zip` from the [releases page](https://github.com/natworksai/onit/releases) and open it.
2. Drag OnIt into your Applications folder and double-click it there. Apple hasn't checked this app, so your Mac refuses to open it. Click **Done**, not Move to Trash.
3. In System Settings > Privacy & Security, scroll down and click **Open Anyway**.

The setup window then asks for two permissions, Accessibility and Screen Recording, and for your key. The microphone is optional. `Start here.txt` in the download explains each step.

### Build it yourself

You also need [Rust](https://rustup.rs) and Xcode 26 or its command line tools (Swift 6.2 or later).

```sh
git clone https://github.com/natworksai/onit.git
cd onit
app/build.sh --with-driver
open app/build/OnIt.app
```

`--with-driver` puts [Cua Driver](https://github.com/trycua/cua), the part that clicks and types, inside the app. The script downloads it and checks it against the checksums published with its release.

macOS sees each build as a new app and asks for the permissions again. To avoid that, sign with a certificate of your own: `ONIT_SIGN="<name of your certificate>" app/build.sh --with-driver`.

## Your data

| What | Where it goes |
| --- | --- |
| Text of the window OnIt works in, and sometimes a picture of it | To the AI provider you chose |
| Your request, and recent ones for context | To the AI provider you chose |
| The sound of your voice | Stays on your Mac |
| Your key | In your Mac's Keychain, and sent only to that provider |
| How long each step took, without any words | `~/Library/Logs/OnIt/times.log` on your Mac |

**While voice stays on, every sentence it hears is sent to your provider as text**, because the AI decides whether it was meant for OnIt. Voice stays on after a task until you use the shortcut, say "go to sleep" or lock the screen. You can switch off "Keep listening" in Settings.

The speech models are downloaded from Hugging Face the first time they are needed: about 630 MB to understand you, and about 150 MB to speak.

## Known limits

- **Menus, dates and times in web forms** work in the forms we tried in Safari. Some sites draw their own, so check those before you send anything.
- **The question before sending, deleting or paying** goes by the words on a button, and knows only English ones. It can miss something, so watch what it does.
- **A web page can try to trick the AI** with hidden instructions. OnIt tells the AI to ignore them, but no such defence is complete.
- **Passwords, card numbers and codes** are left for you to type.
- **Tested mostly with OpenAI.** The other providers are built in but have had little or no real use.
- **Voice** understands English and 24 other European languages. Spoken replies use a natural voice on macOS 15 and later. On macOS 26.4 and 26.5, which have a fault that can crash it, and in languages other than English, the Mac's own voice speaks.
- **Mac only.** The core also builds on Linux, for testing.

## How it's built

| Folder | What it is |
| --- | --- |
| [`app/`](app) | The Mac app, in Swift: the bar, settings, setup and voice |
| [`core/`](core) | The program that does the work, in Rust. It also runs from a terminal |
| [`testbed/`](testbed) | Test pages and a stand-in AI, to try everything without a key |

[docs/architecture.md](docs/architecture.md) explains how the parts fit together.

## Contribute or make it your own

Bug reports, ideas and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) shows how to build and test, and what to change when you fork it. Please report security problems [privately](SECURITY.md).

## Licence and credits

OnIt is under the [MIT licence](LICENSE). It stands on [Cua Driver](https://github.com/trycua/cua), [FluidAudio](https://github.com/FluidInference/FluidAudio), Parakeet, Kokoro and two open fonts, each under its own licence: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

OnIt is an independent project. It isn't connected to OpenAI, Anthropic, Google or DeepSeek, or to Onit AI, a different Mac app with a similar name.
