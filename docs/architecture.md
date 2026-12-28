# How OnIt works

```mermaid
flowchart LR
    You -->|voice or text| App[Mac app, Swift]
    App -->|the request| Core[onit-core, Rust]
    Core <-->|window text and actions| AI[Your AI provider]
    Core <-->|read, click, type| Driver[Cua Driver]
    Driver <--> Mac[Your apps]
    Core -->|progress and questions| App
```

## One request

1. The **app** turns speech into text on the Mac and starts `onit-core` with the request.
2. The **core** has the driver describe the window in front as rows of text, such as `12 textfield "Email"`. At the same time it connects to the AI provider.
3. The **AI** answers with actions, one JSON object per line. Each line runs as soon as it has arrived, while the rest is still being written. Most of the speed comes from this.
4. Before each action, `safety.rs` decides whether the person has to say yes first.
5. After the actions, the core reads the window again, checks that what it wrote is really there, and shows the AI what changed. This goes on until the task is done.

Simple commands, such as "scroll down", skip the AI altogether (`instant.rs`).

## Between the app and the core

The core prints one JSON object per line: `working`, `asking`, `done`, `failed` and so on. The app writes plain words back: `stop`, `pause`, `resume`, `yes`, `no`, or `say` and more words. `talking` and `silent` tell it whether someone is in the middle of a sentence. You can do the same in a terminal:

```sh
core/target/release/onit-core --provider openai "open Notes"
```

It takes the key from `ONIT_API_KEY`, or on a Mac from the Keychain item that the app saves.

## The files of the core

| File | Job |
| --- | --- |
| `agent.rs` | The loop: look, ask, act, check |
| `action.rs` | The actions the AI may ask for |
| `screen.rs` | Turns a window into rows, and finds what changed |
| `driver.rs` | Talks to Cua Driver |
| `model.rs` | Talks to the AI providers |
| `safety.rs` | What needs the person's yes |
| `control.rs` | Stop, pause, yes and no |
| `instant.rs` | Commands that need no AI |

## Two Cua Drivers

Built with `--with-driver`, the app has a driver of its own, which works with the permissions given to OnIt. Until OnIt has both permissions, or without that option, it uses a Cua Driver already installed on the Mac, if there is one. It never changes that one.
