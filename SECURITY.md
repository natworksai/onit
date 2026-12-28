# Security

OnIt can click, type and see your screen, so security reports matter a great deal here.

## Report a problem

Please don't open a public issue. On this repository's **Security** tab, choose **Report a vulnerability**. Only the maintainers see it. Say what happens, how to repeat it, and which version and macOS you use. Never include a real API key.

This is a small project without a bounty. Only the newest version gets fixes.

## What counts

- Something gets sent, deleted or paid for without OnIt asking, or after you said no
- A web page, email or document makes OnIt do something you didn't ask for
- A key, or words from your screen or voice, end up somewhere other than the provider you chose
- `app/build.sh` or `app/driver.sh` can be made to run or bundle something else

OnIt recognises risky buttons by their English names, so it can miss one. That is a [known limit](README.md#known-limits), but a common button that slips through is still worth reporting, as a normal issue.
