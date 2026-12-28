# Publishing the repository

A checklist for the maintainer for the day the repository goes public. Nothing here is run by a tool;
every command is for you to read first and then run. Publishing is public and cannot be undone: a pushed
commit may be copied at once, even if the repository is deleted later.

Replace `VERSION` by the version to publish (`v0.1.0` for the first release) and use the account and name
`Wobi848/bacnet.blood`.

## 1. Before

Work on a clean checkout of `main`.

- [x] **History has no private data.** Done: the history was rewritten to GitHub's no-reply address, and every
  commit of `main` has it as author and committer. Run the three commands once more on the final `main`
  (nothing found is the right result; any new commit after the rewrite must use the same address):

  ```sh
  git log --format='%an <%ae>%n%cn <%ce>' main | sort -u     # names and mail addresses of authors and committers
  git log -p main | grep -nE '/home/|/Users/|[A-Za-z0-9._-]+@[A-Za-z0-9.-]+\.[a-z]{2,}'
  git log -p main | grep -nE '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' | grep -v -E '192\.168\.|10\.(30|77|88|99)\.|127\.0\.0\.|0\.0\.0\.0|255\.255\.255\.255'
  ```

  The second command finds only the no-reply address and the lines of this page; the `10.x` addresses that the
  third command lets pass are the test networks in `tests/`.
- [ ] **Files in the tree.** `git ls-files` lists only what should be public. Search every file for local
  paths (`git grep -n -E '/home/|~/'`) and decide for each hit: a cache folder named in docs/testing.md for the
  simulators is a setting the reader can change; a path of your own machine is not. Notes meant only for
  yourself or for tools do not belong in the public tree.
- [ ] **No captures, addresses or names of a real site** in `tests/`, in test data or in the docs.
- [ ] **Install lines in the README.** They name `Wobi848/bacnet.blood` and the version of `package.blood`
  already. Take out the one line of the README that says the repository is not published yet: the quote
  that begins "Not published yet" and ends with the HTML comment `remove this line at the release`. Fix the
  sentences that say only a local clone was tried (`docs/install.md`). After the push, try the line in an
  empty folder (step 3).
- [ ] **Licence and versions.** `LICENSE` is the MIT text with the right year and name; `package.blood` and
  `examples/reader/package.blood` have the version to publish; `CHANGELOG.md` has the section `0.1.0` (and
  *Unreleased* says "Nothing yet."). `tests/structure.sh` checks that the other versions (the install lines of the README and
  of `docs/install.md`, the examples, the newest numbered section of the changelog) are the one of `package.blood`, and
  that `BLOOD_VERSION` of the CI file is the `toolchain` of `workspace.blood`.
- [ ] **CI.** `.github/workflows/ci.yml` could not be run on GitHub before. Read it again; the Blood version
  and checksum are in its `env` block and must match `toolchain` in `workspace.blood`. After the push, the
  first run must be green (step 3).
- [ ] **Local checks pass:** `blood check && blood lint && blood test && tests/simulators.sh`.
- [x] **Compatibility.** This is the first release, so there is nothing to compare with. From the next release on,
  nothing public may be renamed or removed without a deprecation.

## 2. Create the repository and push

Push only `main` and the version tag. Other branches and tags stay local.

```sh
gh repo create Wobi848/bacnet.blood --public \
  --description "BACnet/IP client library for Blood: search for devices and read from them. Pre-alpha."
git remote add origin https://github.com/Wobi848/bacnet.blood.git
git tag -a VERSION -m "VERSION" main
git push origin main
git push origin VERSION
```

`gh repo create` without `--source` and `--push` creates an empty repository and sends nothing. Do not use
`git push --all` or `--tags`. Check afterwards that GitHub shows one branch and one tag.

## 3. Check what GitHub has

- [ ] The *Actions* tab shows a green run of CI for `main`.
- [ ] In an empty folder (and an empty `HOME`), the install line of the README works:
  `blood pkg add github:Wobi848/bacnet.blood@VERSION --name bacnet --caps Net,Clock`, then `blood check`.
- [ ] The README renders, links work, the three issue forms open, and the security tab offers *Report a
  vulnerability* (after step 4).

## 4. Settings

```sh
gh repo edit Wobi848/bacnet.blood \
  --add-topic blood-lang --add-topic bacnet --add-topic building-automation --add-topic bacnet-ip \
  --enable-issues --enable-wiki=false --enable-projects=false
gh api -X PUT repos/Wobi848/bacnet.blood/private-vulnerability-reporting
gh label create device-report --description "What a device answered" --repo Wobi848/bacnet.blood
```

The labels `bug`, `enhancement` and `good first issue` exist by default; the issue forms name `bug`, `enhancement` and
`device-report`.

Branch protection for `main` (*Settings → Rules*, or the command below): require the CI check `check` to pass
before merging, block force pushes and deletion. Do not require an approving review while you are the only
maintainer; you could not merge your own pull requests.

```sh
gh api -X PUT repos/Wobi848/bacnet.blood/branches/main/protection --input - <<'JSON'
{
  "required_status_checks": { "strict": true, "contexts": ["check"] },
  "enforce_admins": false,
  "required_pull_request_reviews": null,
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false
}
JSON
```

Branch protection works only after the first CI run has made the check known to GitHub. Under *Settings →
Actions → General*, set the default workflow permissions to read-only and require approval for workflows from
outside collaborators.

Then make a release from the tag: copy the section of `CHANGELOG.md`, mark it as a pre-release, and say in
the first line that the library is pre-alpha and not tried on real equipment.

Open the issues of [first-issues.md](first-issues.md) that you want, with the label `good first issue`.

## 5. Tell people

- [ ] Add the project to the awesome-blood list (the list of Blood projects; find its repository from the Blood
  project's page and follow its rules for a pull request). One line: name, link, what it is, "pre-alpha".
- [ ] Say where it stands, in plain words: pre-alpha, writes only when called, tried against simulators and bacnet-stack,
  **not** on real equipment; and ask for device reports.
- [ ] Do not announce it as ready for plants.
