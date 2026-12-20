# Stay a While and Misinterpret

Developer package 0.1.0 for the NMS/EQEmu Perl quest system.

**30 quests, 128 objectives, five comma-prefixed suffixes, and character-specific Wymsidale access eligibility.** The route uses West Freeport, East/West Commonlands, Nektulos Forest, and North Ro. All objectives run in existing, non-instanced zones.

This is a configurable developer package, not a live deployment. The included preview deliberately has no world spawns and cannot advance quests. Developers must supply verified placements and balance values, then build a release candidate and playtest it. No server source compilation or client modification is required by this package.

## Rewards

- , Stayed a While and Listened
- , Following in Wirt's Footsteps
- , Honorary Moo Order Member
- , An Udderly Unlikely Hero
- , There Is No Cow Title

Each suffix has an empty prefix and its own title set. Names fit the server's 31-byte suffix payload. Act III uses the user's approved shorter wording. Wirt uses an ASCII apostrophe for the legacy client.

The package uses character-specific title sets directly. It deliberately does not call NMS AddTitleFlag, which also adds account-wide flags. Titles are selectable in the normal title interface; the package does not replace a player's currently equipped suffix.

## Contents

- content/campaign.json — all prerequisites, objectives, NPC contacts, dialogue beats, puzzle, and suffixes.
- content/encounters.json — wave definitions and boss mechanics.
- runtime/ — Perl progress engine, journal interactions, public event coordination, and access gate hook.
- config/example.json — disabled configuration with the selected regions; coordinates are intentionally unset.
- config/placements.csv — one row per contact/marker to complete in-game.
- tools/build.py — validation and deterministic generation of the quest overlay and database scripts.
- tools/configure.py — import placement coordinates into a local configuration.
- tools/install_files.py — checksum-verified, no-overwrite overlay installer.
- tests/ — progression, encounter integration, and package validation tests.
- docs/QUEST_GUIDE.md — review guide snapshot with suffix corrections.
- docs/INSTALL.md — installation, removal, restoration, and zone integration.
- docs/TESTING.md — automated coverage and remaining staging tests.

## Build

Requires Python 3.10+ with standard-library modules. Server runtime requires Perl with JSON::PP and the existing NMS quest environment.

1. Copy config/example.json to config/local.json.
2. Fill config/placements.csv with in-game verified x/y/z/heading values.
3. Run python tools/configure.py --config config/local.json --placements config/placements.csv.
4. Set min_level and combat profiles for the intended server tier. Assign verified NPC appearances in npc_overrides.
5. Set enabled, placements_reviewed and balance_reviewed to true only after reviewing those settings.
6. Run python tools/build.py --config config/local.json --release --out build/release-0.1.0.
7. Follow docs/INSTALL.md on a staging server.

Without --release, the builder produces a disabled developer preview with NPC definitions, suffixes, and scripts but no spawn placements. Do not install that preview into a production database. Build outputs must use a new or empty directory so earlier packages are never silently overwritten.

## Player interaction

Hail a quest contact and select the displayed say links. The journal link lists available objectives and destinations. Ritual stones use their own “Use this marker” link. Event preparation opens a roster; eligible nearby group members join automatically, and other players can join before someone chooses Begin. Players who are not on the required step cannot receive advance credit.

Story items are journal records rather than physical inventory items. This avoids lost-item, duplicate hand-in and full-inventory failures. All 30 quests use the custom journal, not the native task window. Combat objectives require the actual encounter victory; dialogue cannot complete them.

## Deployment boundaries

The runtime and generated SQL are new package files. Existing global_player.pl, zone player scripts, NPC scripts, ordinary spawns, and rift systems are not overwritten. Integration into every Wymsidale entrance must be completed with its developers. The package can grant eligibility while the zone is closed.

Coordinates, NPC model availability, level balance, pathing, and live multiplayer behavior have not been verified in-game. Human NPC models and modest test combat values in example.json are placeholders, not finished cow art or production tuning.

Optional discoveries in the review guide are not included in this first package; all 30 required quests are represented. The field journal carries full context, while some interaction responses use concise acknowledgments. Expand dialogue in campaign.json as desired without changing objective IDs.
