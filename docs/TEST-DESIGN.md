# Design goals for the hardware tests

These hold for every test that needs a mixer or a person at one: `tools/hwtest.sh` (`make hwtest`), the latency
and glitch tools (`tools/latency/`) and the community test kit (`sixtykit`, `docs/COMMUNITY-TESTING.md`). They are
the SL drivers' goals too, worded the same there. The person running a test may be the maintainer or a tester who
has never seen the code; the goals are the same for both.

## Running it

1. **Easy to run, with as few manual steps as possible.** One test pass per batch of changes, not one per pull
   request. The person runs it in their own terminal from one message of commands, in order, and pastes the output
   back.
2. **Automatic parts first.** Nothing asks for the person until the physical part begins, and the first physical
   step's own wait is the gate: no separate "ready?" Enter, and no up-front list for them to read and then act on.
3. **Physical steps are minimised.** Every step must test something the change needs; steps that disturb
   everything else (sleeping the Mac) are opt-in, for batches that touch them. Never add one for a condition that
   doesn't matter: the loopback cable stays in (a loop through it is harmless), and the wiring and hub depth stay
   as they are.
4. **Safe with whatever is attached.** Nothing writes to a mixer's firmware in a test run. A flasher runs only as
   an approved step, behind the attached-device guard (`tools/firmware/rane-attached.sh`) where a script runs it.

## Prompts

5. **Each physical prompt is clear and stands alone.** It leads with the instruction, names the control by the
   text printed on the mixer, disambiguated (the Sixty-Four prints 'DECK 3' on its leftmost fader; the Sixty-Eight
   prints 'PGM 1' on its leftmost: `sixtysim controls` lists each model's), and makes sense without reading anything
   else. Machine detail (the wait, the step id) goes on the next line, after it:
   ```
   >>> Move the leftmost fader, printed 'DECK 3', all the way up.
       (waits up to 300 s for the change; phys.fader.leftmost)
   ```
6. **Easy for a session to detect.** Sessions read the output line by line, so a prompt must be a complete line,
   newline-terminated and flushed at once, starting with the fixed marker `>>>`. A prompt left at the end of a line
   without a newline isn't seen until after the step, which defeats the point.
7. **Generous waits, and lateness isn't failure.** A wait allows for walking to the mixer. A physical step nobody
   does is reported as SKIPPED with the reason, not as a failure of the driver.

## Output

8. **Results print as the run goes,** not only at the end, so an interrupted run still leaves its results.
9. **A short summary at the end** that's easy to paste: passed, failed and skipped counts, each failure's name and
   one-line reason, and the test configuration (model, firmware, rate, USB port, hub depth, build, macOS). No
   personal details.
10. **Say what wasn't tested,** and why, in the summary and in the pull request.
11. **Tools say what they assume.** A tool that doesn't follow a replug or a change of device says so, or refuses,
    rather than reporting nonsense.

## Evidence

12. **The driver's log streams to disk with a periodic sync** during every hardware run, so a crash can't take the
    last seconds with it: reading the log afterwards (`log show`) loses what a crash cut off.
13. **Every claim comes from a check that ran** and whose output was read, and a gate's result is never piped
    away before what depends on it runs (a push on a `check-package: PASS` is tested in the shell, never chained
    after a `grep` of the build's output).
