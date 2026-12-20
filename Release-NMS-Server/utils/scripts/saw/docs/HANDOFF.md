# Handoff: Stay a While and Misinterpret 0.1.0

The user approved the five-act plan, requested comma-prefixed suffix rewards, chose the shorter Act III title ", Honorary Moo Order Member", and selected the Freeport/Commonlands route.

## Included

- Complete executable progression for 30 quests and 128 objectives.
- Fourteen open-world encounter definitions, waves, trial yield, interrupts, delayed damage warnings, and the final boss's two shield phases.
- Character-specific saved progress and five suffix unlocks.
- Character-specific Wymsidale eligibility plus an optional entrance/zone guard.
- Generated NPC and title SQL, reserved-ID collision checks, transactional insert/remove/restore scripts.
- A no-overwrite file installer, checksum manifest, source files, and automated tests.
- Placement worksheet and detailed installation/testing instructions.

The preview is disabled and contains no spawn rows. It is for code/database review, not immediate live installation. Generate a release candidate after configuration.

## Developer decisions still needed

1. Confirm the live server revision and choose an entry progression tier.
2. Populate the 71 contact/marker placements in the selected regions, verifying enemy spawn rings and ritual controls.
3. Replace temporary human appearances with supported cow/sheep/demon models.
4. Tune enemy HP/damage and telegraphed mechanic damage; test the intended group size and bots/mercenaries.
5. Check the reserved ID range against the live database; SQL also enforces collision checks.
6. Review global NPC callbacks for unintended ordinary loot/Slayer rewards.
7. Obtain Wymsidale's actual zone ID, arrival/return positions, and implement the supplied entry guard on all entry paths.
8. Run a staging playthrough and record results before enabling production.

## Implementation choices to review

Quest items are persistent journal records, not physical inventory items. The journal is accessed through NPC say links rather than the native task window. The Moo Order's nonlethal trial uses health-event yield. Scene allies are stationary contacts; the rescue uses a successful conversation rather than a pathing escort. Optional discovery quests from the planning guide are not part of 0.1.0.

Some environmental clues are represented by named interactable NPC markers. There are no new zone meshes or custom visual assets in this package. Charge/cleave mechanics announce a direction and apply damage after a delay; they do not physically animate a charge or draw a ground telegraph. Test readability in the actual client.

Progress and encounter logic passed local automated tests. The server APIs are mocked in runtime tests; no live server, database import, pathing test, or zone travel was performed. See validation-report.json and TESTING.md.

## First useful staging milestone

Configure and place Act I's contacts, but retain the full package's stable objective/NPC IDs. For the current release builder, all placement rows must be filled before producing an enabled build. If staging only Act I, keep the other contacts in a GM-only test area and do not expose that build to ordinary players. Complete A1.1 through A1.6 with two characters, confirm the suffix after relog, and test an abandoned encounter before proceeding through the remaining acts.
