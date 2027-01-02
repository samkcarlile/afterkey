# Afterkey Mac release runbook

**Local only until [redistribution review](Redistribution.md) is complete.**
This is the native AfterkeyKit app for Apple Silicon, macOS 15+. It ships
both Kasper members, the Rust decoder, a standalone FFmpeg executable and
Salamander samples. It needs no setup download, service or Python at runtime.

## Today · offline rehearsal

Use a configured [checkout](../DEVELOPMENT.md#setup), full Xcode, Swift 6, Rust
with rust-docs and an interactive Mac session for Core ML and the pasteboard.
One-time setup can download dependencies. Run `./afterkey prepare` for
[verified exports](../adapters/kasper/README.md#core-ml-investigation)
and compilation, `./piano fixtures` for synthetic audio and
`./mac/build-audio` to cache the verified archive
`mac/.build/ffmpeg-7.1.6.tar.xz`. Older unversioned caches are ignored.
See [FFmpeg](ffmpeg.md) for signature verification and offline rebuilds.
Then run from the checkout root

```sh
./mac/release --doctor 0.2.0
./mac/release 0.2.0
```

Doctor exits successfully when local prerequisites pass. It lists external
blockers separately, checks a configured identity read-only and never tests
online credentials. The second command always uses ad hoc signing, even
with production variables set. No tags, uploads, installs or Keychain writes.
The app, volume, DMG filename, notes and manifest identify local builds.

- Version is `MAJOR.MINOR.PATCH`. Build defaults to Git commit count.
  Use `--build 123` for a rebuild or if history changed. Ensure the number
  increases over the last shipped build. Use identical arguments at each step.
- Run one build at a time, including lower-level commands. The driver tests
  failure paths with substitutes, runs the Rust, SDK, CLI and Mac suites
  with disposable libraries, rebuilds FFmpeg offline from verified source,
  builds release Swift and locked Rust, checks both s42 and s137 tensors
  before and after compilation and verifies all 30 sample hashes.
- The app is at `mac/.build/distribution/Afterkey.app`. The driver prints
  the completed directory under `mac/.build/releases/local/`. Repeats
  get a unique suffix. Inspect Release.md, manifest.json, the DMG,
  corresponding source ZIP and SHA256SUMS.txt. Run
  `shasum -a 256 -c SHA256SUMS.txt` inside that directory.
- The offline test relocates the app into a temporary home, denies checkout
  reads and outbound connections, and checks FFmpeg pipes, MIDI, both WAVs,
  reuse and signatures. It repeats on a copy from the read-only mounted DMG.
  Headless tests cannot establish Finder or Gatekeeper behavior.

For a quicker development loop, in a shell without signing variables

```sh
./mac/package 0.2.0 1
.venv/bin/python mac/test-package.py mac/.build/distribution/Afterkey.app
./mac/dmg
```

These lower-level tools retain `mac/.build/native-images/` and honor
`AFTERKEY_SIGN_IDENTITY` directly, including network timestamps for Developer
ID. They never notarize. Only use `./mac/dmg --verify PATH.dmg` with trusted
local images because it runs the app. Keep `./mac/install` separate.

## Future one-time setup

1. [Enroll in the Apple Developer Program](https://developer.apple.com/programs/enroll/)
   with two-factor authentication. Choose a stable reverse-DNS bundle ID
   you control. Keep it and the signing team stable across releases.
2. As Account Holder, [create a Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/).
   Use Xcode Settings → Accounts → Manage Certificates, or use Keychain
   Access Certificate Assistant to save a CSR, upload that request in
   Certificates, Identifiers & Profiles, then import the downloaded certificate
   on the Mac that generated the key. Check My Certificates for its private key.
   Keep the key in the local login Keychain. Use the exact identity shown by
   `security find-identity -v -p codesigning`.
3. Create an [app-specific password](https://support.apple.com/en-us/102654).
   Run `xcrun notarytool store-credentials AfterkeyNotary` interactively.
   Choose Apple Account authentication, enter the account, Team ID and
   app-specific password at the prompts. This validates with Apple and
   saves a Keychain item. Never put passwords in shell arguments or Git.
4. Install GitHub CLI and [authenticate](https://cli.github.com/manual/gh_auth_login)
   with `gh auth login --hostname github.com --web`. Verify secure credential
   storage, the intended account and write access to `samkcarlile/afterkey`
   with `gh auth status --hostname github.com` and repository settings.
   Protect release tags against changes and review repository visibility.

Set these non-secret selectors in your release shell using your own values

```sh
export AFTERKEY_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID1234)'
export AFTERKEY_BUNDLE_ID='com.yourdomain.Afterkey'
export AFTERKEY_NOTARY_PROFILE='AfterkeyNotary'
```

## Future release · two explicit external actions

1. Complete [the rights checklist](Redistribution.md), including FFmpeg
   patch/security review, actual Kasper license texts and final credits.
   Keep private evidence outside the repository. In [clearance.json](clearance.json)
   set the exact version and lowercase SHA-256 of each written grant and the
   completed distribution review (`shasum -a 256 FILE`). If one grant covers both
   uses, record its digest twice. After review, copy the `inputs_sha256` printed
   by doctor for the final pins, packaging code, icon and notices. These hashes
   record a human decision. They cannot verify legal sufficiency. Reassess
   changes and commit only the public terms and review references.
2. From a clean full checkout run doctor and the local rehearsal. Review
   notes and the tag's entire source tree. Once authorized to submit to Apple,
   run `./mac/release 0.2.0 --notarize`. This signs nested code and the app
   with hardened runtime and secure timestamps, signs the DMG and submits
   that outer image using [notarytool](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).
   Only Accepted proceeds to stapling, validation, remount, offline retest
   and Gatekeeper assessment. Checksums cover the final stapled bytes.
3. **Clean Mac test.** Use the exact image under `releases/notarized/VERSION-BUILD/`
   on a fresh Apple Silicon Mac or VM without developer tools. Test the
   minimum and current macOS with a quarantined download through an approved
   channel. Verify checksums. Disconnect before opening the DMG. Drag to
   Applications, open through Finder with normal Gatekeeper settings and
   verify the expected developer. Drop synthetic audio, listen to both
   tracks, drag MIDI to a DAW and relaunch to check reuse. Repeat an upgrade
   over a prior build using only a disposable library. Record the tested
   DMG SHA-256. Never remove quarantine or weaken security to pass.
4. With separate authorization, push the reviewed commit and an annotated
   `v0.2.0` tag pointing at the manifest commit. The driver never does this.
   From that same checkout, when authorized to upload, run
   `./mac/release 0.2.0 --github-draft "$TESTED_DMG_SHA256"`.
   It checks the candidate, signatures, ticket, checksums, notes and remote
   [tag target](https://docs.github.com/en/rest/git/refs), then invokes
   [gh release create](https://cli.github.com/manual/gh_release_create)
   with `--draft --verify-tag`. Only the DMG, FFmpeg source ZIP and checksums
   are attached. Release.md supplies the body. Logs and manifests stay local.
5. Inspect the draft, automatic source archives and notices. Download the
   attachments and verify both hashes. Publish manually only after final
   approval. Keep the corresponding source available alongside every DMG.

## Troubleshooting

- Failed runs remain in `pending-*`. Never ship them. For missing assets
  rerun the relevant setup, without changing expected hashes to match a failure.
  If Core ML or pasteboard access fails, run in a normal logged-in session.
  For a busy mount quit processes using it and use `hdiutil detach MOUNTPOINT`.
- Check the certificate chain, team, expiry, private key and timestamp service.
  Rebuild on signature failure. Never re-sign or edit a stapled image.
- For [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
  inspect submission.json and notary-log.json in the printed working directory.
  A 45-minute timeout can leave a live request. Check
  `xcrun notarytool info ID --keychain-profile AfterkeyNotary` or use
  `history` if the ID was lost. Retrieve details with
  `xcrun notarytool log ID --keychain-profile AfterkeyNotary`.
  Resolve outstanding requests and issues before starting a fresh build.
- On a GitHub failure, check for an existing or partial draft before retrying.
  Never move a release tag or overwrite a published asset to bypass a mismatch.
