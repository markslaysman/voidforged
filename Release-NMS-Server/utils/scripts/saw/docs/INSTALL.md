# Developer installation and zone integration

## Status and prerequisites

This package targets the local NMS release's Perl quest APIs and SQL schemas. It has not been installed on the live server. Compare the live branch with the bundled release before deployment.

Requirements: Python 3.10+ to build; Perl with JSON::PP on the server; MariaDB/MySQL with stored procedure permissions and InnoDB tables; the existing NMS plugin loader for return_items. No API key or paid service is used by the running quest.

The overlay does not modify any existing global_player.pl or zone quest. Work on a staging database and stop its zone processes while installing or removing files/rows.

The server's existing global NPC callbacks may still run alongside package scripts. In the bundled snapshot, global_npc.pl can add rare loot and Slayer credit on deaths. Review those callbacks and any live custom reward hooks if quest enemies should be excluded. exp_mod=0, loottable_id=0, and skip_global_loot=1 do not suppress arbitrary scripted rewards.

## Confirm placements and appearance

The selected region is Freeport and the Commonlands. Package defaults:

| Role | Zone short name | Purpose |
| --- | --- | --- |
| H | freportw | Scholar and final audience |
| F | ecommons | Farmers, butcher, quartermaster, Hatred event |
| R | commons | Road clues, bandits, Wanderer, repossession event |
| S | commons | Separate ritual clearing, trials, finale |
| T | nektulos | Terror event in an outdoor camp |
| D | nro | Ruins, Destruction event, envoy rescue |

All five zone short names exist at version 0 in the bundled database. Nektulos has expansion-related metadata and North Ro has a shard threshold in that snapshot: verify the live server's expansion access and sharding behavior. Never place quest contacts inside a newly created instance.

Enter each zone as a GM and record verified coordinates in config/placements.csv. The 71 rows are contacts and evidence/ritual markers; they do not require 71 unique areas. Related markers should be grouped by scene.

Keep each event's NPC controller in a flat, navigable clearing. Enemies spawn on a 20-unit ring around the controller at its Z coordinate; check all eight ring positions. The default event boundary is 180 units. Keep ordinary roads, vendors and ordinary hostile spawns outside the event area.

Place Calf/Pasture/Milk/Pail/Crown near the Horadric Altar; place ward1/ward2/ward3 within the Challenge Stone encounter boundary; place the brazier within the Infernal Summons encounter boundary. Ward Stabilizer is the hold-the-line controller. Give the North Ro envoy a safe stationary rescue position.

Each key in npc_overrides may override fields from the configured profile (race, level, hp, damage, ac, size). Static keys match placements.csv; enemy keys are event_waveIndex_mobIndex (zero-based), listed in the generated data.json catalog. Choose cow/sheep/imp models known to render with the server's client files. The default race 1 is an explicit temporary human model.

Set the minimum level and combat profiles for the server's progression. Values in example.json are test values, not a balance recommendation. Set mechanic_damage separately. Telegraphed attacks use a fixed configured damage value; they do not auto-scale.

## Build a release candidate

From the source package directory:

1. Copy config/example.json to config/local.json.
2. Fill every placement row and run: python tools/configure.py --config config/local.json --placements config/placements.csv.
3. Review IDs, profile values, node appearance overrides, and level requirement. Keep Wymsidale disabled until the destination integration is ready.
4. Set enabled, placements_reviewed, and balance_reviewed to true.
5. Run: python tools/build.py --config config/local.json --release --out build/release-0.1.0.
6. Review manifest.json and sql/install.sql. The builder refuses missing placements and overlong suffixes.

The proposed ID bases are 1900100000. They are configuration defaults, not a claim that those IDs are unused on the live server. The SQL checks collisions in NPC, spawn, spawn-group, title, and already-granted title-set records and aborts instead of overwriting.

Run the automated tests described in TESTING.md before changing generated files. Edit source JSON/configuration and rebuild rather than hand-editing a package with published checksums.

## Install on staging

1. Back up the database and quest directory, then stop zone processes.
2. Dry-run the file installer: python tools/install_files.py --package build/release-0.1.0 --server-root PATH_TO_SERVER.
3. Review the destinations; rerun with --apply. It verifies the manifest and refuses to overwrite different existing files.
4. Import the generated sql/install.sql into the server's content database using its normal database client. Do not use an option that continues after SQL errors.
5. Confirm the transaction completed and the receipt fingerprint matches manifest.json. If SQL failed, leave the world offline and resolve the reported collision/configuration issue.
6. Start the server and reload title definitions using the server's supported operation, or restart world/zone services to load them.
7. Run the in-game checks in TESTING.md.

Files are 111 numeric NPC scripts under quests/global plus quests/saw/runtime.pl, quests/saw/data.json and quests/saw/lib/SAW/Progress.pm. Numeric scripts route only the package's reserved NPC IDs. No existing NPC script or global player script is replaced.

The install SQL uses a transaction for package records and a small persistent receipt table. An exact retry verifies the installed rows before returning success. A changed package fingerprint is refused; this first release does not perform automatic upgrades over a different configuration.

If file installation is interrupted, rerun the installer: identical completed files are skipped, while a partial/different file is reported and must be inspected. Database changes and filesystem writes are separate operations, so keeping the server stopped is essential.

## Wymsidale integration

Two character buckets are used:

- saw:progress:v1 — authoritative JSON quest progress, including A5.6 completion.
- saw:wymsidale:access:v1 — convenience eligibility flag for the destination team; set to 1 after A5.6.

The supplied gate revalidates final completion from the progress record. It does not trust a client command or a temporary possession item.

The destination team must provide the actual zone ID, safe arrival coordinates/heading, safe return coordinates/heading and every entrance route. The example return position is unset for deployment purposes; verify it rather than assuming origin coordinates are safe.

Merge the following into the destination's existing player EVENT_ENTERZONE (or the server's shared entry handler), preserving all its existing logic:

    require './quests/saw/runtime.pl';
    return unless SAW::Runtime::guard_entry($client, $zoneid);

The function returns true for unrelated zones. For Wymsidale, it permits entry only when the destination is enabled and that character has completed the chain. Otherwise it moves the character to the configured safe return point.

Check every normal teleport, door, zone line and reconnect path, including logout inside Wymsidale. A zone-entry check protects against an alternate entrance bypassing the quest NPC. Administrative GM overrides, if desired, are a separate explicit server policy.

After that guard has been tested, set wymsidale.entry_guard_verified to true, set enabled to true, and fill the zone and coordinates. Keep the package-level quest enabled independently from the destination enabled setting. The quest can be completed and all suffixes earned while the destination remains closed.

Configuration changes create a different build fingerprint. If an earlier package is already installed, the developer must review a configuration/data-only update and its receipt deliberately; do not delete player buckets, reassign title IDs, or blindly re-run install.sql. Keep stable objective IDs across updates.

## Remove or restore the world content

Stop affected zones. Run the matching sql/remove-world.sql. It verifies the receipt and the package-owned values before deleting only package spawns, spawn entries, spawn groups and NPC types. If any expected value differs, the transaction aborts for manual review.

Floating-point coordinates and size/speed fields are compared within 0.01 units to tolerate database FLOAT storage rounding. Other generated values are compared exactly.

Suffix definitions, player title sets, access eligibility, saved quest progress and the install receipt are retained. Remove or archive only the exact quest files listed in that package's manifest; do not recursively delete the server quest directory.

To restore the identical build after removal, restore its quest files and run its sql/restore-world.sql. It verifies the retained suffixes and receipt, then refuses any reused world IDs. Do not use install.sql to restore removed world rows.

This version does not automatically migrate a different installed build. For upgrades, compare manifests and apply a reviewed migration while preserving earned titles and stable progress keys.
