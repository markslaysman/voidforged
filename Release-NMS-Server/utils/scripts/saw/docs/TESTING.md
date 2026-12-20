# Validation and staging checklist

## Automated tests

Run from the source package directory:

For the full local suite, run python tools/check.py --perl PATH_TO_PERL. It creates an isolated fixture, runs both Perl suites and the Python tests, and syntax-checks all generated NPC scripts. The individual commands below are useful during development.

1. perl tests/progress.t
2. python -m unittest discover -s tests -p "test_*.py" -v
3. python tools/build.py --out build/runtime-test
4. perl tests/runtime.t build/runtime-test/quests/saw/data.json
5. perl -c runtime/runtime.pl

Use a new output folder if runtime-test already exists, then pass its data.json path to runtime.t. The runtime test copies current source into a temporary directory and enables only its synthetic fixture. It never contacts a server or database.

Progression tests exercise all 128 objectives, alternate-order dialogue, prerequisite joins, stone mistakes, reload after every action, title milestones and final access isolation.

Runtime tests simulate the NPC/client APIs and play the full chain through its actual scripts. They cover 14 encounters, multi-wave advancement, nonlethal yield, the collector interrupt and extra imp, Dreadablo's delayed howl, both final-boss shield phases, shared eligible-player credit, rejected unqualified credit, duplicate turn-ins, closed-zone behavior, abandonment, cooldown, missing-enemy resets and orphan cleanup.

Package tests check suffix storage limits, required placements, disabled previews, prerequisite structure, encounter references, safe IDs, guarded SQL generation, manifest integrity, dry-run behavior, idempotent copying and refusal to overwrite unrelated quest files.

These are automated logic tests and mocked API integration tests. They do not establish live pathing, client rendering, SQL execution on a running database, damage balance, or production compatibility.

## Before deployment

- Import the SQL into a disposable copy of the live schema. Confirm it commits, an exact retry is harmless, and a deliberate ID collision aborts without partial rows.
- Check remove-world.sql refuses modified package rows and retains player/title data; verify restore-world.sql restores the identical package.
- Confirm all 71 contact/marker positions and all eight spawn-ring positions per event are safe and reachable.
- Confirm dialogue, journal links, punctuation and all five suffixes display correctly in the actual client.
- Verify human placeholders have been replaced with approved cow/sheep/imp appearances wherever intended.
- Play the entire chain on a new character, including ingredients and wards in different orders.
- Confirm no physical item, rare drop, rift entry, daily reset or unreleased zone is required.
- Test a two-player group, two independent groups joining before combat, a late arriver, and an unqualified helper. Check bot/mercenary behavior separately.
- Die near the boss and remain in the zone; verify the intended credit rule. Releasing to another zone or disconnecting before victory requires a retry in this version.
- Disconnect/relog between objectives. Reload the quest scripts during an event; verify orphan cleanup and retained prior progress.
- Try burst damage through the king's 70% and 40% thresholds. Incomplete phase deaths fail closed and must not grant credit.
- Check three-second warnings on a laggy connection. Test melee, ranged, pet and caster groups; balance attacks accordingly.
- Test removing a spawned enemy administratively; the event must reset without free completion.
- Inspect an ordinary nearby passerby and ordinary world NPCs for unintended aggro or despawns.
- Confirm titles award only to the completing character and are selectable after relog.
- Keep Wymsidale closed, finish A5.6, and verify eligibility persists. Then enable the tested entry guard and confirm eligible travel and rejection of every alternate unqualified entrance.

## Release sign-off

Record the live server revision, content database version, placement reviewer, combat tier, tested group composition, client build, zone-entry integration owner and observed issues. Mark placements_reviewed and balance_reviewed only after the corresponding staging work.
