## What and why

<!-- What changes, and why. Link the issue: "Closes #123". -->

## How it was checked

- [ ] `blood check`, `blood lint` and `blood test` pass
- [ ] New logic has a test that was seen failing without the change
- [ ] A new BACnet service has a file and a test file of its own
- [ ] Nothing changes a device unless the caller asks for exactly that; no `ffi`
- [ ] No file over 400 lines; public names and doc comments are deliberate
- [ ] `CHANGELOG.md` has a line under *Unreleased*
- [ ] No code copied from a GPL stack; no captures, addresses or names of a real site

## Not checked

<!-- For example: not tried against bacnet-stack or the simulators. -->
