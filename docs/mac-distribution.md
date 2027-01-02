# Shipping Afterkey for Mac

> Historical plan for the Python beta. Publishing is paused. For the local native build see [AfterkeyKit packaging](../mac/Beta.md).

**Private beta v0.1.0 · Apple Silicon · macOS 15 or later**

The goal is a free, open-source menu bar app. Download a DMG from GitHub
Releases, drag Afterkey to Applications, open it and click **Download & Set Up**.
After setup, transcription, audition and MIDI export work offline. Recordings
and predictions stay on the Mac. Updates initially mean replacing the app.

Phases 1–3 target the private GitHub repository. A trusted version tag should
publish a real DMG to its Releases page. Keep model credits and track upstream
terms throughout. Private access limits the audience but does not grant rights
to share third-party files. Check applicable permissions before sharing builds
with testers. Reserve the full public launch review for phase 4.

Today the [Mac installer](../mac/Launch.md) needs a configured checkout.
Keep that development workflow working while adding a separate distribution
build. The commands and release workflow below are proposed.

## What ships where

| Location | Contents |
| --- | --- |
| Read-only app bundle | Swift app, private relocatable Python 3.12 runtime, isolated API and Kasper dependencies, backend, Kasper inference code, JAX, compiled Rust decoder, FFmpeg and ffprobe, playback samples with notices, built workbench |
| Application Support/Afterkey/Models | Verified, versioned Kasper weights downloaded on first use |
| Application Support/Afterkey/Library | Recordings, results and annotations under the existing library rules |
| Caches/Afterkey | Regenerable data including compilation and inference caches |
| Build machine only | Swift toolchain, Git, uv, Cargo, Bun, Node and other build tools |

User folders above live under `~/Library`. Preserve existing activated libraries,
including Keyframe. **Transkun is optional and deferred.** Omit PyTorch and
Transkun from v0.1.0. Later, offer them together as a separate install with
their own isolated worker. Keep both models available in the source checkout.

## Phase 1 — Build a standalone app

Start with a local, ad hoc signed development bundle and a preinstalled model
in a disposable user directory. This lets us test packaging independently of
the downloader. Build the smallest working transcription path first.

1. Add `./mac/package` alongside [mac/build](../mac/build). Stage a clean bundle
   from an explicit file list. Resolve resources relative to the installed app.
   Remove the release build's dependence on `Checkout`, `ToolPath`, shell startup
   files and absolute build paths. Keep `./mac/install` for development.
2. Build a relocatable arm64 Python distribution with pinned dependencies
   and distinct API and worker import paths. Avoid copying development virtual
   environments with links back to the build machine. Compile the Rust plugin
   ahead of time. Check native library dependencies and sign nested code first.
3. Adapt [worker discovery](../lab/workers.py) and the Kasper adapter to use
   packaged interpreters, external weights and writable user caches. Verify the
   pinned upstream revision at build time and check packaged files against a
   bundled manifest at runtime. Keep Git checks for checkout runs and preserve
   weight verification and inference cache identities.
4. Use the [library rules](library.md) for existing users. For a fresh packaged
   install, initialize a stable library without requiring a checkout or writing
   inside the app. Never silently replace a broken marker or move an old library.
5. Bundle audio tools and just the samples needed for playback. Serve the built
   workbench through FastAPI on loopback. Update native launch, health checks
   and diagnostics accordingly. Offer only installed models and hide comparison
   actions that require two. Keep the Vite development path.
6. Record actual bundle size, installed model size and first-run latency using
   synthetic material. Keep private paths and raw outputs out of reports.

**Done when** a relocated app launches from Finder on a clean Mac without
developer tools or the checkout. With verified weights preinstalled and the
network disconnected, import synthetic audio, transcribe, audition, open the
workbench and export a readable MIDI file. Quit and reopen to verify persistence.
Check that the bundle signature still verifies after use.

## Phase 2 — First launch

Use one native setup screen. Show the model name, download size, offline
behavior and a single **Download & Set Up** button. The current Kasper ensemble
archive is about 62 MiB. Derive the displayed size from the pinned release
metadata. Explain that first initialization can take a little longer.

- Ship the approved upstream URL, version, byte count and expected hashes
  with the app. Reuse the [Kasper pins](../adapters/kasper/assets.json).
  Download data only. Keep executable code in the signed app.
- Show download, verification and preparation progress. Stage in a temporary
  directory, verify the archive, extract safely, verify the extracted files
  and activate atomically. Retain the last working version on failure.
- Handle cancellation, offline launch, low disk space, interrupted downloads
  and corrupt files with a clear retry action. Reuse valid files across launches
  and app upgrades without contacting the network.
- Run a short synthetic readiness check. On success show **Drop a recording
  onto the menu bar icon → Listen back → Drag the MIDI into your DAW** and
  **Get Started**. Make setup and repair available from Settings.

**Done when** a fresh user can complete setup without Terminal, recover from
an interrupted download and transcribe offline after relaunch. Replacing the
app with a build using the same model preserves the library and skips setup.

## Phase 3 — Automate private beta releases

Add `.github/workflows/release.yml` with a manual dry run and a
[tag push trigger](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax).
Use an Apple Silicon macOS runner and the same packaging command as local builds.

1. Validate a tag such as `v0.1.0`, check out its exact commit and derive
   `CFBundleShortVersionString` from it. Set a numeric `CFBundleVersion`.
2. Install pinned build tools, run the repository checks and build the app.
   Use synthetic fixtures and a disposable library. Never upload recordings,
   raw predictions, caches, credentials or the checkout.
3. Test the relocated bundle. Use ad hoc signing for the private beta and
   disclose the lack of notarization in the release notes. Gatekeeper may
   block the downloaded app. Create `Afterkey-0.1.0-arm64.dmg`, mount it and test
   the copied app. Generate `SHA256SUMS.txt` from the final DMG.
4. Give only the publish job `contents: write`. Run it only after tests pass
   on a trusted version tag push in the intended private repository. Skip
   publication on manual runs, forks or public repositories. Use
   [gh release create](https://cli.github.com/manual/gh_release_create) with
   `--verify-tag`, generated notes, system requirements, install instructions
   and both files. Avoid overwriting an existing release.

**Done when** a dry run exercises packaging and validation without publishing,
and a trusted tag can publish the tested DMG and checksum to the private
repository automatically. Verify the first authorized release by downloading
both files and checking the checksum. Until then, report that step as pending.

## Phase 4 — Public distribution checklist

- Verify that the app includes [Afterkey’s MIT license](../LICENSE) and
  all applicable third-party notices. Free distribution and attribution
  alone do not grant redistribution rights. See [GitHub's licensing guide](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository).
- Confirm terms for the pinned [Kasper code and decoder](../adapters/kasper/README.md)
  and separately for model downloads. No top-level license was identified in
  the pinned checkout. Obtain permission where needed. Check [sample credits](assets.md),
  FFmpeg build terms and runtime dependencies. Review Transkun when adding it.
- Set up Apple Developer ID signing and protected release credentials.
  Validate hardened runtime behavior with Python and JAX, follow
  [Apple's notarization process](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
  and staple the ticket. Keep credentials out of untrusted builds.
- Test the downloaded DMG through Finder on a clean Mac, including Gatekeeper,
  offline reuse and an upgrade. Review the private-only workflow guard
  before enabling public releases.

## Kickoff for phases 1–3

Copy this into a new coding session.

> Implement phases 1–3 of docs/mac-distribution.md in order. Read AGENTS.md
> and the linked Mac, library and adapter docs first. Preserve the existing
> source workflow and both developer adapters. Start by tracing the Swift
> launcher → FastAPI → Kasper worker path. Add ./mac/package and prove one
> synthetic recording can become MIDI from a relocated bundle with a disposable
> library, preinstalled verified weights and no checkout access. Then finish
> playback and the single-model workbench, build first-launch setup and add
> the dry-run and tag-driven GitHub Actions workflow. Keep Transkun optional
> and out of the package. Test each phase against its acceptance criteria,
> record synthetic experiments in EXPERIMENTS.md and report anything that
> still needs a clean Mac or hosted runner. Configure trusted version tags to
> publish the tested DMG and checksum to private GitHub Releases automatically.
> Manual runs must never publish. Leave public distribution for phase 4.
> Implement and test the workflow without pushing tags, publishing a release,
> changing repository secrets or choosing a project license in this session.
