# Contributing to OnIt

Thank you for helping. Small fixes can go straight to a pull request. For anything bigger, please open an issue first, so nobody does work that can't be used.

## Set up

Fork the repository, clone your fork, then:

```sh
cd core && cargo test          # the core, on Mac or Linux, no key needed
cd .. && app/build.sh --with-driver   # the Mac app, in app/build/OnIt.app
```

You need Rust, and for the app Xcode 26 or its command line tools (Swift 6.2 or later).

## Where things are

- `app/Sources/OnIt`: `Session.swift` holds the state of a request, `BarView.swift` draws the bar, `Voice.swift` listens and `Core.swift` talks to the Rust program.
- `core/src`: `agent.rs` is the main loop, `safety.rs` decides when to ask the person, `model.rs` talks to the AI providers and `driver.rs` clicks and types.

[docs/architecture.md](docs/architecture.md) shows how they work together.

## Test

**Every change to the core**

```sh
cd core
cargo test
cargo clippy --all-targets -- -D warnings
```

**The whole loop, free and without a key.** The testbed runs the core in real Chrome on Linux against a stand-in AI that already knows the answers. On Ubuntu 24.04, install Google Chrome and `xvfb openbox xdotool at-spi2-core libatk-adaptor dbus-x11 libx11-dev libxi-dev libxkbcommon-dev pkg-config`.

It also needs Cua Driver, built from source, because the released Linux file can't fill in Chrome's text fields:

```sh
git clone https://github.com/trycua/cua.git
cd cua && git checkout aef755fce7390fd32908e98d6d406b6357df4952
cd libs/cua-driver/rust && cargo build --bin cua-driver
```

Then, in the OnIt folder:

```sh
(cd core && cargo build --release)
testbed/desk.sh &
python3 testbed/standin.py &
sleep 15
. /tmp/desk.env
OWN=yes DRIVER=/path/to/cua/libs/cua-driver/rust/target/debug/cua-driver python3 testbed/check.py
```

Every line should start with `ok`. It uses ports 8123 and 8124 and writes to `/tmp`.

**The Mac app, without touching your screen**

```sh
OnIt=app/build/OnIt.app/Contents/MacOS/OnIt
$OnIt --look pictures                        # a picture of every state of the bar and windows
$OnIt --say af_bella hello.wav "Hello"       # speech, written to a file
$OnIt --hear recording.wav                   # voice, from a recording
```

`$OnIt --run stand-in "Fill in the form"`, with `testbed/server.py` and `testbed/standin.py` running and the test page in front, does take over the mouse and keyboard.

## What a good change looks like

- **General, not special.** Fix the cause for every app. No special cases for one browser, website or form.
- **Careful by default.** Anything that could send, delete or pay must still ask first. A change to `safety.rs` needs a test.
- **Private.** Nothing may be sent anywhere except to the provider the person chose. Logs never hold words from the screen or the request.
- **Plain words.** What the app shows should make sense to someone who doesn't know how it works.
- **One thing per pull request**, with how you tested it. Match the style of the code around it; `cargo fmt` is switched off on purpose, because the lines are laid out by hand.

Never put a real key, or a screenshot or log with personal details, in an issue or pull request.

Contributions are accepted under the project's [licence](LICENSE), and everyone here follows the [code of conduct](CODE_OF_CONDUCT.md).

## Making your own version

You may fork OnIt and ship your own version under the terms of the licence. If you share it, please:

- change the name in `app/Info.plist` and the icon in `app/Resources`, so people can tell the two apart;
- change the identifier `ai.natworks.onit` in both `app/Info.plist` and `core/src/driver.rs`. They must match, or the permissions won't work;
- keep `LICENSE` and `THIRD_PARTY_NOTICES.md`.

To add an AI provider, edit `PROVIDERS` in `core/src/model.rs` and `Provider.swift`. For a local model or any server that speaks the OpenAI chat API, the core needs no change:

```sh
ONIT_API_KEY=anything core/target/release/onit-core --provider local --base http://127.0.0.1:11434/v1 --model your-model "open Notes"
```
