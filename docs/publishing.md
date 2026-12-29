# Publishing a version

A checklist for the maintainer. Nothing here is run by a tool; every command is for you to read first and then run.
Publishing is public and cannot be undone: a pushed commit or tag may be copied at once. Published history and published
tags are never rewritten.

`VERSION` stands for the version to publish with its `v` (such as `v0.2.0`), `LAST` for the one before it.

## 1. Prepare

On a branch, merged to `main` before step 2.

- [ ] **Compatibility.** Compare the public items with those of `LAST`. Nothing public is renamed or removed without a
  deprecation, and no signature changes. A new variant of a public enum breaks a `match` that names them all: say so in
  the changelog.
- [ ] **Changelog.** The section of the version says what is new, what was fixed, what users may have to change and the known
  limits. *Unreleased* says "Nothing yet."
- [ ] **Versions.** `package.blood`, the packages in `examples/`, and the install lines of the README and of
  [install.md](install.md). `tests/structure.sh` checks that they agree, also with the changelog, and that the Blood version of CI is
  the `toolchain` of `workspace.blood`.
- [ ] **Docs.** The limits in the README, [features.md](features.md), [SECURITY.md](../SECURITY.md), the state in [roadmap.md](roadmap.md) and
  the ideas in [first-issues.md](first-issues.md) are true for this version.

## 2. Check

On a clean checkout of `main`.

- [ ] **No private data.** Nothing found is the right result, apart from the no-reply address and the exceptions below:

  ```sh
  git log --format='%an <%ae>%n%cn <%ce>' main | sort -u     # names and mail addresses of authors and committers
  git log -p LAST..main | grep -nE '/home/|/Users/|[A-Za-z0-9._-]+@[A-Za-z0-9.-]+\.[a-z]{2,}'
  git log -p LAST..main | grep -nE '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' | grep -v -E '192\.168\.|192\.0\.2\.|10\.(30|77|88|99)\.|127\.0\.0\.|0\.0\.0\.0|255\.255\.255\.255'
  git grep -n -E '/home/|~/'
  ```

  The `10.x` addresses let pass are the test networks in `tests/`, and `192.0.2.x` is reserved for examples. This page finds
  itself, and [testing.md](testing.md) names cache folders that the reader can change.
- [ ] **No captures, addresses or names of a real site** in `tests/`, in test data or in the docs.
- [ ] **All checks pass:** `blood check && blood lint && blood test && tests/structure.sh && tests/simulators.sh`.

## 3. Publish

Push only `main` and the one tag, never `--all` or `--tags`: other branches and tags stay local. Wait for the green CI run of
`main` before the tag goes out.

```sh
git push origin main
gh run watch --repo Wobi848/bacnet.blood
git tag -a VERSION -m "VERSION" main
git push origin VERSION
```

- [ ] In an empty folder with an empty `HOME`, the install line of the README works:
  `blood pkg add github:Wobi848/bacnet.blood@VERSION --name bacnet --caps Net,Clock`, then `blood check` and `blood build`.
- [ ] Make a release from the tag with the section of `CHANGELOG.md`, marked as a pre-release. Its first line says that the library
  is pre-alpha and was not tried on real equipment. Links to `docs/` have to be full addresses there.
- [ ] The description of the repository is still true (`gh repo edit --description`).
- [ ] The README renders on GitHub and its links work.

## 4. Tell people

- [ ] Open the issues of [first-issues.md](first-issues.md) that you want, with the label `good first issue`.
- [ ] Say where it stands, in plain words: pre-alpha, writes only when called, tried against simulators and bacnet-stack,
  **not** on real equipment; and ask for device reports.
- [ ] Do not announce it as ready for plants.

## Settings of the repository

Done once, for 0.1.0: the topics, issues on, wiki and projects off, private vulnerability reporting, the label `device-report`.

Still open is the protection of `main` (*Settings → Rules*): block force pushes and deletion, and require the CI check `check`
for pull requests. Leave yourself a way to push `main` directly, or publish through a pull request; do not require an approving
review while you are the only maintainer, because you could not merge your own pull requests.
