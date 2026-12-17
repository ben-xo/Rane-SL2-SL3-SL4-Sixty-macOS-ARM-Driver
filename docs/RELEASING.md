# Releasing

How a maintainer cuts a release of the Sixty-series driver: the version, the installers, the tag and the
GitHub release. Contributors don't need this: their pull requests leave the version and the committed
installers alone.

Changes are committed straight to `main`, and users get released versions, published as pre-releases. A
release is two commits on `main`, "Version X.Y.Z" (step 2) and "Installers for X.Y.Z" (step 3), tested before
they are pushed; the tag and the GitHub release are made from the second afterwards, and a last commit points
`make validate`'s restore line at the new release (step 5).

## 1. Choose the version

`MAJOR.MINOR.PATCH`: the patch number for fixes only, the minor number when something is added (a tool,
an option, a status field), the major number for a change users must act on.

The version never needs to pass Serato DJ Pro 2.5.5's driver check: Serato reads the stub kexts' version,
which is Rane's `2.0.0b3`, not this one.

## 2. Bump it, and close the CHANGELOG section

`VERSION` is the one source of the version, and the only file a release changes besides the CHANGELOG.
The Makefile passes it to the driver, the Api frameworks and the MIDI plug-in (`-DSIXTY_VERSION`, the
frameworks' `-current_version`), and `make midi` stamps it into the MIDI plug-in's Info.plist.
`Installer/build-pkg.sh`, `tools/install-sixty.sh` (`make install`) and `tools/controlpanel/build-app.sh`
stamp it into the Info.plists they install or package; the repo copies (`plugin/Device-Info.plist`,
`midi/Info.plist`, `tools/controlpanel/Info.plist`) hold `0.0.0`. All of them stop if `VERSION` is missing.

```bash
echo X.Y.Z > VERSION
git grep -n 'OLD' -- ':!CHANGELOG.md' ':!docs'     # nothing should be left
```

In `CHANGELOG.md`, turn `## [Unreleased]` into
`## [X.Y.Z] — YYYY-MM-DD`, and put a new, empty `## [Unreleased]` above it. Commit this on its own
("Version X.Y.Z").

## 3. Build and check the installers

```bash
make package STRICT=1   # build/RaneSixty-macOS-Universal.pkg and build/Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip
```

For a test package with its own numeric version, pass it without changing `VERSION` (for example,
`make package VERSION=0.1.4`). The package, driver, tools, control panel and test kit all receive that version.

`make package` first runs `make hosttests`, every test that needs no mixer, and stops at the first that fails.
`build-pkg.sh` then builds everything from source (the release driver, no debug code) and fills the version into
the installer's pages. `make package` then runs `tools/check-package.sh`, which must end in `check-package:
PASS`. It checks, without installing anything:
- the payload against `Installer/package/payload.txt` (change that list in the same commit as anything that
  changes what the package installs);
- the receipt ID and the version of the package, the driver, the MIDI plug-in, the Api frameworks, `sixtypanel`,
  the test kit (these five in both slices), the control panel app and the pages, and that the installer's
  background is there;
- that every binary has both architectures, is built for macOS 12.0 and is
  signed, and that the driver is a release build;
- that each stub kext's version passes Serato's check;
- every script's syntax;
- that `sixtypanel`, `sixtydump`, `sixtydiag` and `sixtykit` are in `/usr/local/bin`, that the zip holds the
  commands and the diagnostic, and that there is no firmware tool (`sixtyflash`, anything from
  `tools/firmware`) and no firmware image in either.
- that the installer's `en.lproj` and `es.lproj` hold the same files, each with the installer's title.
- that the English commands' ui-lang snippet speaks Spanish only when an `Español/` command runs it, that
  every copy is the same and prints each message in both languages, and that `Diagnostic-Capture.command` is
  English only.
- that the zip holds the instructions in English and Spanish, `README.txt` and `Español/LEEME.txt`, each
  naming the other and every command in its language.
- that the zip is the download layout exactly (one folder, `Rane-Sixty-Installer`; `docs/LOCALISATION.md`),
  and that each `Español/` command only sets the language and runs its English twin.
- that `tools/device.sh`'s USB IDs are `plugin/SixtyModels.h`'s, and that `sixtydiag`, which is installed on its
  own and so holds its facts itself, has the same ones as `tools/device.sh`.
- that nothing in the package holds the simulated mixer (`docs/SIMULATOR.md`), that `sixtysim` isn't in it, and
  that no page says "DEBUG / SIMULATOR BUILD". The debug run-through package (`make package-sim`, in
  `build/sim/`) is never released or committed.

On macOS 27, `pkgbuild` prints "write: Permission denied" four times on every build, even for a one-file
payload; it exits 0 and the package checks out, so the lines are harmless. Never pipe `make package` through
`grep`, `tee` or `head`: the pipe hides its exit status (`docs/TEST-DESIGN.md`, goal 13).

`STRICT=1` makes the shared-file check fail on a difference, whatever this Mac's setting (`docs/MAINTAINING.md`,
section 1). Go on only if the last line `make package` prints is `check-package: PASS`, and its check 16 line says
`the shared files (strict)`.

Then copy the results over the committed installers and commit them on their own:

```bash
cp build/RaneSixty-macOS-Universal.pkg Installer/
cp build/Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip .
```

## 4. Test, and push to main (from the first full release, raise a pull request)

Test the release as for any change. Without a mixer:
- the builds and host-side tests `AGENTS.md`'s "Testing" lists: `make plugin`, `make plugin DEBUG=1` (each
  with `check-kernel-buffers`), and `make hosttests` (`captest reporttest faulttest sixctest apisettest miditest midipushtest
  kittest sixstest simtest mixtest flashargstest usbmatchtest controlpaneltest`), which `make package` has run already;
- the run-through, with no mixer attached, in one window with one sudo prompt, on the committed package, so that what
  it tests is the file the release ships:

      make runthrough ARGS="--package Installer/RaneSixty-macOS-Universal.pkg"

  It builds the debug run-through package from this checkout (and, without `--package`, the release package), installs it and
  walks the simulated mixer through every model, the control panel and the test kit, uninstalls it, then
  installs the release package, checks it took (step 6), uninstalls it and checks nothing is left
  (`docs/SIMULATOR.md`, "Run-through walkthrough"). Its summary must say "0 failed";
- `make apitest`, then `./sixtyapitest 61`, `62` and `68` against the installed frameworks, each slice
  (`arch -x86_64` for the one Serato loads).

Installing and uninstalling restart `coreaudiod`, with `AirPlayXPCHelper` (one left running can keep the new
`coreaudiod` busy: `sudo tools/restart-audio.sh`), and every logged-in user's `MIDIServer`. The run-through
stops and says so if `coreaudiod` doesn't settle.

With a mixer, where one is available: `make validate ARGS="--package Installer/RaneSixty-macOS-Universal.pkg"`
(the loopback through the mixer, `tools/latency/README.md`; the package installed once before). It starts by
listing the setup (the loopback through the mixer), says when the steps at the box come and how long the run
takes, and waits for Return; it then asks for administrator approval once and checks the setup. A plain `PASS` means
everything ran. Otherwise the last line names each section that was left out or wasn't done, such as "PASS, but sleep
wasn't done (not a full validation)": whether a missing one matters for this release is for you to judge. Then the mixer
in Audio MIDI Setup (audio and MIDI), the Sixty Control Panel and `sixtypanel`, playback and capture, and
Serato DJ Pro 2.5.5. While releases are pre-releases, push the two commits to `main` once the tests pass, and
the release notes say what was tested on hardware, on what, and what was not. From the first full release,
raise a pull request instead: its description says what was tested on hardware, on what, and what was not,
and it is merged when it is ready.

## 5. Tag the "Installers" commit and publish the release (from the first full release, the merge commit)

After the push, check `main` holds what was tested, then tag its "Installers for X.Y.Z" commit. Tags are
annotated and signed, like the commits.

```bash
git fetch origin
C=$(git rev-parse HEAD)                              # the "Installers for X.Y.Z" commit you tested
git diff --stat $C origin/main                       # nothing: main holds the tested tree
git tag -s vX.Y.Z $C -m "Release X.Y.Z ..."          # a few lines on what the release brings
git tag -v vX.Y.Z
git push origin vX.Y.Z
```

The release's files come from that commit, so they are exactly what is committed. Its notes are short,
for a stranger to read first: whether the release has been tested on hardware, the quick start, what to do if
macOS blocks it, how to stay up to date, the version's CHANGELOG section down to its known gaps (what is new
in it is left to the CHANGELOG, linked at the tag), and the files' SHA-256. Until every model has been tested
on a mixer, its notes say plainly which have and which haven't, and it is published as a pre-release
(`--prerelease`).

**Known gaps carry over.** Each gap in the last release's notes goes into this one's too, until it is fixed: compare the
two before publishing, and take a gap out of the block below only with the fix. `GAPS`, which the block puts at the
end of the CHANGELOG section's known gaps, holds any such gap that the section doesn't give itself; none at present. Intel
Macs, the last one, came out with 0.2.0, which has the fix, and its section says no mixer has been tried on one:

```bash
D=$(mktemp -d)
git show $C:Installer/RaneSixty-macOS-Universal.pkg > $D/RaneSixty-macOS-Universal.pkg
git show $C:Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip > $D/Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip
export GAPS=''
{ echo '**Tested on one Sixty-Four so far** (#8), with 0.1.1: the driver changes since then haven'"'"'t been tried on a mixer. The Sixty-One, Sixty-Two and Sixty-Eight have never been tried, nor any mixer on macOS 12 to 15 or on an Intel Mac. Never test before a gig. Nor on a Mac you can'"'"'t afford to have misbehave. Keep the mixer'"'"'s master, booth and headphone levels low. Installing it removes Rane'"'"'s own driver for these mixers; `Uninstall.command` removes this one.'
  echo
  echo '**Quick start: testing with your mixer**'
  echo '1. Download `Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip` below and double-click it. In the `Rane-Sixty-Installer` folder, double-click `Install.command` and approve it when macOS asks (with your Mac'"'"'s password or Touch ID). The first time, macOS blocks it (see below); it then unblocks the rest of the folder.'
  echo '2. Plug the mixer into the Mac with its USB cable.'
  echo '3. Double-click `Test-Kit.command` and follow it to the end (about 18 min on a Sixty-Four; not yet timed on the other models. That'"'"'s without the optional steps).'
  echo '4. [Open a new issue](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose), choose your mixer'"'"'s "test report", and drag in the file the kit'"'"'s last lines name: the zip it left on your Desktop.'
  echo
  echo 'Run `Diagnostic-Capture.command` for when something'"'"'s wrong: no questions, one text file on your Desktop to attach to a Bug report, at the same link. `README.txt` in the folder has the rest. En español: la carpeta `Español` (`LEEME.txt`, `Instalar.command`, `Pruebas.command`).'
  echo
  echo '**If macOS blocks it** (macOS 15 and later): click "Done", then open System Settings → Privacy & Security, scroll down to Security, and click "Open Anyway" beside the message about the command. If macOS asks for your password or Touch ID, give it. macOS asks once more, with three buttons: click "Open Anyway". macOS 12 to 14: right-click the command → Open, then Open.'
  echo
  echo '**Stay up to date:** Watch → Custom → Releases on this page, or the feed, https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases.atom. Your own issue is your thread: we answer there, and say there when a build fixes what you found. For one short note per test build, subscribe to the pinned issue "Sixty testing: status".'
  echo
  git show $C:CHANGELOG.md | awk '/^## \[X\.Y\.Z\]/{f=1;next} /^## \[/{if(f)exit} f && /^### Known gaps/{g=1;print;next} g && /^### /{gaps()} f && /^### (Added|.*for people working on the driver)/{exit} f END{gaps()} function gaps(){if(!p && ENVIRON["GAPS"] != "")print ENVIRON["GAPS"] "\n"; p=1; g=0}'
  echo 'Everything in this build: [CHANGELOG.md](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/vX.Y.Z/CHANGELOG.md).'
  echo; echo '**SHA-256**'; echo '```'
  (cd $D && shasum -a 256 RaneSixty-macOS-Universal.pkg Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip)
  echo '```'; } > $D/notes.md
gh release create vX.Y.Z -R ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver --verify-tag --prerelease \
    --title "Rane Sixty-series driver X.Y.Z" --notes-file $D/notes.md \
    $D/RaneSixty-macOS-Universal.pkg $D/Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip
```

Check that what GitHub serves is what was committed:

    gh release download vX.Y.Z -R ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver -D $D/check
    (cd $D/check && shasum -a 256 *)        # the same two lines as the notes'

The README sends testers to the Releases page, whose newest pre-release carries these two files; their names
stay the same from release to release.

Then mark every older release as out of date. Old comments and posts link to a release's own page
(`/releases/tag/vX`), so each older release's notes start with a banner saying there is a newer test build and that
the latest is at the top of the Releases page (Ben, 2026-12-07). The script never touches the new release, skips
any that already have the banner, keeps the rest of each one's notes exactly, and reads each edit back:

```bash
tools/mark-old-releases.sh vX.Y.Z --dry-run    # which it would mark
tools/mark-old-releases.sh vX.Y.Z              # ends in mark-old-releases: PASS
```

Last, point `make validate`'s restore line at the new release. If a validation run fails, validate prints a
command that downloads and installs the released package (`RESTORE`, in `tools/validate.sh`'s device block). It
names the release by its tag: GitHub's `releases/latest` skips pre-releases, and every release here is one. Move
the tag once the release is published, so the command never names one that isn't there yet, and commit it on its
own ("validate: restore X.Y.Z"):

```bash
sed -i '' 's#/releases/download/v[0-9.]*/#/releases/download/vX.Y.Z/#' tools/validate.sh
git diff tools/validate.sh                     # one line: the RESTORE URL, now vX.Y.Z
curl -fsIL -o /dev/null -w '%{http_code}\n' https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases/download/vX.Y.Z/RaneSixty-macOS-Universal.pkg   # 200
```

## 6. Install it

Install the released package (`open Installer/RaneSixty-macOS-Universal.pkg`) and check that it took:
- `pkgutil --pkg-info io.github.ben-xo.ranesixty.driver` shows the version;
- `pkgutil --pkg-files io.github.ben-xo.ranesixty.driver` lists the files in `Installer/package/payload.txt`;
- the installed binaries are the package's;
- the log (`log show --last 5m --predicate 'subsystem == "com.rane.sixty"'`) shows `SixtyDevice X.Y.Z
  (release) AudioServerPlugIn Initialized`, and `SixtyMidiDriver X.Y.Z started` once MIDIServer has loaded the
  MIDI plug-in (opening Audio MIDI Setup starts it).

## 7. Tell the testers

Each release, once published:
- **One comment on the pinned "Sixty testing: status" issue**, from the template at the end of
  `docs/TESTING-STATUS.md`: what is fixed (with its issues), what to test, what is still known. On 0.1.0's
  release day the issue is created instead, from that document's first post, shown to the maintainers before it
  is posted, then pinned and locked (Issues → the issue → Pin issue, Lock conversation), so that only maintainers
  post there and a subscriber gets one notification per release.
- **On each issue the release fixes**, one comment: "Fixed in X.Y.Z, please run Test-Kit again", with the
  release's link, so the tester who reported it hears in their own thread. Close it only when their new zip
  shows the fix, or they say so.
