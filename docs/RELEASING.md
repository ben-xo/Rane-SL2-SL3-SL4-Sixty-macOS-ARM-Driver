# Releasing

How a maintainer cuts a release of the Sixty-series driver: the version, the installers, the tag and the GitHub <!-- per-device: the driver -->
release. Contributors don't need this: their pull requests leave the version and the committed installers
alone (CONTRIBUTING.md, section 9).

A release goes through a pull request like any other change. The PR carries the version bump and the
rebuilt installers, and is tested before it is merged; the tag and the GitHub release are made from the
merge commit afterwards.

<!-- per-device { -->
Here that pull request is the batch's. Changes go on one batch branch, `batch/after-<version>`, with one draft pull
request to `main` per release (`docs/MAINTAINING.md`, section 8), and users get released versions, published as
pre-releases. The release's two commits are the version bump, "Version X.Y.Z" (step 2), and the rebuilt installers,
"Installers for X.Y.Z" (step 3); the next batch branch starts with a commit that points `make validate`'s restore
line at the new release (step 5).

<!-- } -->
## 1. Choose the version

`MAJOR.MINOR.PATCH`: the patch number for fixes only, the minor number when something is added (a tool,
an option, a status field), the major number for a change users must act on.

<!-- per-device { -->
The version never needs to pass Serato DJ Pro 2.5.5's driver check: Serato reads the stub kexts' version,
which is Rane's `2.0.0b3`, not this one.

<!-- } -->
## 2. Bump it, and close the CHANGELOG section

<!-- per-device { -->
Work on the batch branch, with any newer `main` merged in first (`git fetch origin && git merge origin/main`), so
the merge holds exactly the tree you test.

<!-- } -->
`VERSION` is the one source of the version: every build reads it there, and nothing else sets it. Besides `VERSION`,
a release changes the CHANGELOG (here), the committed installers (step 3) and, the first time, the testing status
issue's number in `docs/TESTING-STATUS.md` (step 5).
Every release here also changes `make validate`'s restore line in `tools/validate.sh` (step 5). <!-- per-device: what else changes -->
The Makefile passes it to the driver, the Api frameworks and the MIDI plug-in (`-DSIXTY_VERSION`, the frameworks' `-current_version`), and `make midi` stamps it into the MIDI plug-in's Info.plist. `Installer/build-pkg.sh`, <!-- per-device: what gets the version -->
`tools/install-sixty.sh` (`make install`) and `tools/controlpanel/build-app.sh` stamp it into the <!-- per-device: the install script -->
Info.plists they install or package; the repo copies (`plugin/Device-Info.plist`,
`tools/controlpanel/Info.plist`) hold `0.0.0`. All of them stop if `VERSION` is missing.
`midi/Info.plist`, the MIDI plug-in's repo copy, holds `0.0.0` too. <!-- per-device: the MIDI plug-in -->

```bash
echo X.Y.Z > VERSION
git grep -nF 'OLD' -- ':!CHANGELOG.md' ':!docs'
```

The search should find nothing that gives the version. What it may find, and leaves: a comment naming the version a
measurement was taken on, and a line a later step changes.

In `CHANGELOG.md`, turn `## [Unreleased]` into `## [X.Y.Z] — unreleased`, and put a new, empty
`## [Unreleased]` above it. The date goes in just before the merge (step 4). Commit this on its own
("Version X.Y.Z").

## 3. Build and check the installers

<!-- per-device { -->
```bash
make package STRICT=1   # build/RaneSixty-macOS-Universal.pkg and build/Rane-Sixty-Installer-macOS-Universal.zip
```
<!-- } -->

For a test package with its own numeric version, pass it without changing `VERSION` (for example,
`make package VERSION=0.1.4`). The package, driver, tools, control panel and test kit all receive that version. <!-- per-device: the example version -->

`make package` first runs `make hosttests`, every test that needs no box (the driver's code on stand-ins, the
panels, the kit, the flasher's arguments), and stops at the first that fails. `build-pkg.sh` then builds everything
from source (the release driver, no debug code), fills the version and the names in `CREDITS.md` into the installer's pages, and draws the
installer's background. On macOS 27, `pkgbuild` prints "write: Permission denied" four times on every build, even
for a one-file payload; it exits 0 and the package checks out, so the lines are harmless.

`make package` then runs `tools/check-package.sh` (its header lists the checks, the same in the four drivers: the
payload being exactly `Installer/package/payload.txt`, check 1; every part having the package's version; the stub
kext's version passing Serato DJ Pro 2.5.5's check, check 4; every binary's architectures, macOS and signature in
every slice; every script parsing in macOS's own `/bin/bash`; the tools and the zip's contents; the language checks
of `docs/LOCALISATION.md`; hwtest's and the kit's prompts; the one-line CHANGELOG; the retired phrases; the
commands' screen clear; the download's layout; the files the four drivers share; line-number citations), and fails
if one does. Among the language checks: that the English commands' ui-lang snippet speaks Spanish only when an
`Español/` command runs it, that every copy is the same and prints each message in both languages, and that
`Diagnostic-Capture.command` is English only (check 8); that the zip's `README.md` is the repository's, and that
each half of it names every command in its language (check 9); and that the zip is the download layout exactly (one folder,
`Rane-Sixty-Installer`), with each `Español/` command only setting the language and running its English twin (check <!-- per-device: the folder -->
14). If the payload changes on purpose, update `payload.txt` in the same commit.

<!-- per-device { -->
Here it also checks, without installing anything: that the parts with the package's version are the driver, the MIDI
plug-in, the Api frameworks, `sixtypanel` and the zip's test kit (these five in both slices), the control panel app
and the pages, with the package's receipt ID; that each of the four stub kexts' versions passes Serato's check (check
4); that the installer's background is there; that every binary is built for macOS 12.0, and the driver is a release
build; that `sixtypanel` and `sixtydump` are in `/usr/local/bin`; that the zip holds the commands, the test kit and
the diagnostic (`tools/kit/`, which run from the download); that neither the package nor the zip holds a firmware tool
(`sixtyflash`, anything from `tools/firmware`) or a firmware image; that the installer's `en.lproj` and `es.lproj`
hold the same files, each with the installer's title; that the zip's `tools/device.sh` and `tools/facts.sh` are the
repository's (`make factstest`, which `make package` runs first, fails where `tools/facts.sh` isn't what `make facts`
writes from `plugin/SixtyModels.h`); and that nothing in the package holds the simulated mixer (`docs/SIMULATOR.md`),
that `sixtysim` isn't in it, and that no page says "DEBUG / SIMULATOR BUILD". The debug run-through package (`make
package-sim`, in `build/sim/`) is never released or committed.

<!-- } -->
`STRICT=1` makes the shared-file check fail on a difference, whatever this Mac's setting
(`docs/MAINTAINING.md`, section 1).

Go on only if the last line `make package` prints is `check-package: PASS`, with nothing after it, and its check 16 line says
`the shared files (strict)`. Never pipe `make package` through
`grep`, `tee` or `head`: the pipe hides its exit status (`docs/TEST-DESIGN.md`, goal 13).

The zip holds no `tools/firmware` at all: no firmware tool or image is in the package or the download (`tools/firmware/README.md`, "Why it isn't in the package"). <!-- per-device: the zip's firmware tools -->
Then copy the results over the committed installers and commit them on their own:

<!-- per-device { -->
```bash
cp build/RaneSixty-macOS-Universal.pkg Installer/
cp build/Rane-Sixty-Installer-macOS-Universal.zip .
```
<!-- } -->

## 4. Test, and raise the pull request

<!-- per-device { -->
Test the release as for any change. Without a mixer:
- the builds and host-side tests `AGENTS.md`'s "Testing" lists: `make plugin`, `make plugin DEBUG=1` (each
  with `check-kernel-buffers`), and `make hosttests` (the Makefile's `hosttests` target names each), which `make package`
  has run already;
- the run-through, with no mixer attached, in one window with one sudo prompt, on the committed package, so that what
  it tests is the file the release ships:

      make runthrough ARGS="--package Installer/RaneSixty-macOS-Universal.pkg"

  It builds the debug run-through package from this checkout (and, without `--package`, the release package), installs it and
  walks the simulated mixer through every model, the control panel and the test kit, uninstalls it, then
  installs the release package, checks it took (step 6), uninstalls it and checks nothing is left
  (`docs/SIMULATOR.md`, "Run-through walkthrough"). Its summary must say "0 failed". It stops and says so if
  `coreaudiod` doesn't settle after an install;
- `make apitest`, then `./sixtyapitest 61`, `62` and `68` against the installed frameworks, each slice
  (`arch -x86_64` for the one Serato loads). A pass under Rosetta doesn't cover the driver's own x86_64 slice, which only
  an Intel Mac's coreaudiod loads.

With a mixer, where one is available, one validation run (`tools/validate.sh`; `docs/TEST-DESIGN.md`, goal 1a), on the
package committed in step 3. Before it: the mixer attached, the loopback through it set up (`tools/latency/README.md`),
and a released package installed once. It starts by listing the setup (the loopback through the mixer), says when the
steps at the box come and how long the run takes, and waits for Return; it then asks for administrator approval once
and checks the setup.

    make validate ARGS="--package Installer/RaneSixty-macOS-Universal.pkg"

Then the mixer in Audio MIDI Setup (audio and MIDI), the Sixty Control Panel and `sixtypanel`, playback and capture,
and Serato DJ Pro 2.5.5.
<!-- } -->

A plain `PASS` means everything ran. Otherwise the last line names each section that was left out or wasn't
done, such as "PASS, but sleep wasn't done (not a full validation)": whether a missing one matters for this
release is for you to judge. Paste the summary into the PR description: it gives the test configuration and what
wasn't tested. The run's output and the driver's log stay in `build/validate-<date>-<time>/`.

Then run the test kit once from the zip, as a tester would:

<!-- per-device { -->
    D=$(mktemp -d) && ditto -x -k Rane-Sixty-Installer-macOS-Universal.zip "$D" && open "$D/Rane-Sixty-Installer/Test-Kit.command"

With no mixer attached, the kit asks for one and waits 300 s, then saves the diagnostic instead and names it: that
still runs the download's commands as a tester gets them.

Once the tests pass, push the two commits to the batch branch. The pull request's description says what was tested
on hardware, on what, and what was not (the validation summary, where there is one), and the release notes say what is
left to test (`docs/TO-TEST.md`). The maintainer marks it ready.
<!-- } -->

Just before merging, set the version's CHANGELOG date to the day of the merge. Merge it when it is ready.

## 5. Tag the merge commit and publish the release

After the merge, check the merge commit holds what was tested, then tag it. Tags are annotated and
signed, like the commits.

<!-- per-device { -->
```bash
git fetch origin
C=$(gh pr view N -R ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver --json mergeCommit -q .mergeCommit.oid)   # N: the batch's pull request
git diff --stat $C origin/batch/after-OLD            # nothing: the merge holds the tested tree
git tag -s vX.Y.Z $C -m "Release X.Y.Z ..."          # a few lines on what the release brings
git tag -v vX.Y.Z
git push origin vX.Y.Z
```
<!-- } -->

The release's files come from the merge commit, so they are exactly what is committed.
Its notes are short, for a stranger to read first: that it is a test build, with what is left to test, the quick start, what to do if <!-- per-device: the notes -->
macOS blocks it, how to stay up to date, the version's CHANGELOG section down to its known gaps (what is new in it is <!-- per-device: the notes -->
left to the CHANGELOG, linked at the tag), and the files' SHA-256. A test build is published as a pre-release <!-- per-device: the notes -->
(`--prerelease`): <!-- per-device: the notes -->

<!-- per-device { -->
Until every model has been tested on a mixer, a release is published as a pre-release.

**Known gaps carry over.** Each gap in the last release's notes goes into this one's too, until it is fixed: compare the
two before publishing, and take a gap out of the block below only with the fix. `GAPS`, which the block puts at the
end of the CHANGELOG section's known gaps, holds any such gap that the section doesn't give itself; none at present.

```bash
D=$(mktemp -d)
git show $C:Installer/RaneSixty-macOS-Universal.pkg > $D/RaneSixty-macOS-Universal.pkg
git show $C:Rane-Sixty-Installer-macOS-Universal.zip > $D/Rane-Sixty-Installer-macOS-Universal.zip
export GAPS=''
{ echo '**This is a test build.** What is left to test, by model: [docs/TO-TEST.md](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/main/docs/TO-TEST.md). Never test before a gig. Nor on a Mac you can'"'"'t afford to have misbehave. Keep the mixer'"'"'s master, booth and headphone levels low. Installing it removes Rane'"'"'s own driver for these mixers; `Uninstall.command` removes this one.'
  echo
  echo '**Quick start: testing with your mixer**'
  echo '1. Download `Rane-Sixty-Installer-macOS-Universal.zip` below and double-click it. In the `Rane-Sixty-Installer` folder, double-click `Install.command` and approve it when macOS asks (with your Mac'"'"'s password or Touch ID). The first time, macOS blocks it (see below); it then unblocks the rest of the folder.'
  echo '2. Plug the mixer into the Mac with its USB cable.'
  echo '3. Double-click `Test-Kit.command` and follow it to the end (about 18 min on a Sixty-Four, without the optional steps).'
  echo '4. [Open a new issue](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose), choose your mixer'"'"'s "test report", and drag in the file the kit'"'"'s last lines name: the zip it left on your Desktop.'
  echo
  echo 'Run `Diagnostic-Capture.command` for when something'"'"'s wrong: no questions, one text file on your Desktop to attach to a Bug report, at the same link. `README.md` in the folder has the rest. En español: la segunda parte de `README.md`, y los comandos de la carpeta `Español` (`Instalar.command`, `Pruebas.command`).'
  echo
  echo '**If macOS blocks it** (macOS 15 and later): click "Done", then open System Settings → Privacy & Security, scroll down to Security, and click "Open Anyway" beside the message about the command. If macOS asks for your password or Touch ID, give it. macOS asks once more, with three buttons: click "Open Anyway". macOS 12 to 14: right-click the command → Open, then Open.'
  echo
  echo '**Stay up to date:** Watch → Custom → Releases on this page, or the feed, https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases.atom. Your own issue is your thread: we answer there, and say there when a build fixes what you found. For one short note per test build, subscribe to the pinned issue "Sixty testing: status".'
  echo
  git show $C:CHANGELOG.md | awk '/^## \[X\.Y\.Z\]/{f=1;next} /^## \[/{if(f)exit} f && /^### Known gaps/{g=1;print;next} g && /^### /{gaps()} f && /^### (Added|.*for people working on the driver)/{exit} f END{gaps()} function gaps(){if(!p && ENVIRON["GAPS"] != "")print ENVIRON["GAPS"] "\n"; p=1; g=0}'
  echo 'Everything in this build: [CHANGELOG.md](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/vX.Y.Z/CHANGELOG.md).'
  echo; echo '**SHA-256**'; echo '```'
  (cd $D && shasum -a 256 RaneSixty-macOS-Universal.pkg Rane-Sixty-Installer-macOS-Universal.zip)
  echo '```'; } > $D/notes.md
gh release create vX.Y.Z -R ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver --verify-tag --prerelease \
    --title "Rane Sixty-series driver X.Y.Z" --notes-file $D/notes.md \
    $D/RaneSixty-macOS-Universal.pkg $D/Rane-Sixty-Installer-macOS-Universal.zip
```
<!-- } -->

Check that what GitHub serves is what was committed:

<!-- per-device { -->
    gh release download vX.Y.Z -R ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver -D $D/check
    (cd $D/check && shasum -a 256 *)        # the same two lines as the notes'
<!-- } -->

The README sends testers to the Releases page, whose newest pre-release carries these two files; their names <!-- per-device: the README's links -->
stay the same from release to release. <!-- per-device: the README's links -->

Then mark every older release as out of date. Old comments and posts link to a release's own page
(`/releases/tag/vX`), so each older release's notes start with a banner saying there is a newer version and that
the latest is at the top of the Releases page. The script never touches the new release, skips any that already
have a banner, keeps the rest of each one's notes exactly, and reads each edit back:

```bash
tools/mark-old-releases.sh vX.Y.Z --dry-run    # which it would mark
tools/mark-old-releases.sh vX.Y.Z              # ends in mark-old-releases: PASS
```

Then the testing status issue that testers subscribe to (`docs/TESTING-STATUS.md`). The first release to ship that
file opens it from the file's post, pins and locks it, and writes its number into the file in a commit of its own;
every later release adds one comment to it, from the template at the file's end:

<!-- per-device { -->
```bash
gh issue comment 4 -R ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver --body-file $D/comment.md   # each release (#4 opened with 0.1.0)
awk '/^---$/ { n++; next } n == 1 && !/^\*\*Title:\*\*/' docs/TESTING-STATUS.md | sed -E 's/ *<!-- .* -->$//' \
    | grep -v '^<!-- ' > $D/post.md                      # the post: the text between the rules
gh issue edit 4 -R ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver --body-file $D/post.md   # a change to the post, once the maintainers have seen it
```

Section 7 says what each comment holds, and the one on each issue the release fixes.

Last, point `make validate`'s restore line at the new release. If a validation run fails, validate prints a
command that downloads and installs the released package (`RESTORE`, in `tools/validate.sh`'s device block). It
names the release by its tag: GitHub's `releases/latest` skips pre-releases, and every release here is one. Move
the tag once the release is published, so the command never names one that isn't there yet, and commit it on its
own ("validate: restore X.Y.Z"), as the first commit of the next batch branch, started from `main` after the merge:

```bash
git fetch origin && git switch -c batch/after-X.Y.Z origin/main
sed -i '' 's#/releases/download/v[0-9.]*/#/releases/download/vX.Y.Z/#' tools/validate.sh
git diff tools/validate.sh                     # one line: the RESTORE URL, now vX.Y.Z
curl -fsIL -o /dev/null -w '%{http_code}\n' https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases/download/vX.Y.Z/RaneSixty-macOS-Universal.pkg   # 200
```
<!-- } -->

## 6. Install it

<!-- per-device { -->
Install the released package (`open Installer/RaneSixty-macOS-Universal.pkg`) and check that it took:
- `pkgutil --pkg-info io.github.ben-xo.ranesixty.driver` shows the version;
- `pkgutil --pkg-files io.github.ben-xo.ranesixty.driver` lists the files in `Installer/package/payload.txt`;
- the installed binaries are the package's;
- the log (`log show --last 5m --predicate 'subsystem == "com.rane.sixty"'`) shows `SixtyDevice X.Y.Z
  (release) AudioServerPlugIn Initialized`, and `SixtyMidiDriver X.Y.Z started` once MIDIServer has loaded the
  MIDI plug-in (opening Audio MIDI Setup starts it).
<!-- } -->

Installing and uninstalling restart `coreaudiod`, with `AirPlayXPCHelper` (one left running can keep the new
`coreaudiod` busy: `sudo tools/restart-audio.sh`).
They also restart every logged-in user's `MIDIServer`. <!-- per-device: MIDI -->
<!-- per-device { -->

## 7. Tell the testers

Each release, once published:
- **One comment on the pinned "Sixty testing: status" issue** (#4), from the template at the end of
  `docs/TESTING-STATUS.md`: what is fixed (with its issues), and what to test, from `docs/TO-TEST.md`.
- **On each issue the release fixes**, one comment: "Fixed in X.Y.Z, please run Test-Kit again", with the
  release's link, so the tester who reported it hears in their own thread. Close it only when their new zip
  shows the fix, or they say so.
<!-- } -->
