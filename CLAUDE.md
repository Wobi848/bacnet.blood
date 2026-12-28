# bacnet-blood

A trial: a BACnet reader written entirely in [Blood](https://github.com/anomalyco/blood) 0.0.25
(pre-alpha), the user interface included. It shows whether Blood carries a tool like bacnetio
(`~/Coding/bacnetio`, Rust), which stays as it is and is the reference for correct answers.

## Files
- `tag.blood`: BACnet's tagged encoding; `value.blood`: application values and their text
- `message.blood`: frames, network header, services; `client.blood`: UDP, retries, search and read
- `main.blood`: command line. The protocol files know no sockets and no output.

## Rules
- Read only: never add a service that writes to a device (WriteProperty and the like).
- Never send to a real network, not even a search. Try things only against the simulators, on
  loopback or in a network namespace (`unshare -Urn`).
- Everything is written in Blood, no Rust, C or JavaScript of our own. Shell scripts only for tests.
- Never edit `~/Coding/bacnetio`. Its built simulators and `bacnetio` are in
  `~/.cache/bacnet-blood-simulators/debug`.
- Input from the network is checked in the parser; a broken frame never crashes the program.
- Code, docs and commits in English; no AI attribution in commits.
- Never build into `/tmp`: it is a small RAM disk.

## Blood
`export PATH="$HOME/.blood/bin:$PATH"`. Do not guess the syntax: read
`~/.blood/toolchains/v0.0.25/share/skill/SKILL.md` and its `references/`, use `blood guide <topic>`,
`blood map --sig 'std.x.*'` and `blood show --docs NAME`.

## Check
`blood check && blood lint && blood test`
