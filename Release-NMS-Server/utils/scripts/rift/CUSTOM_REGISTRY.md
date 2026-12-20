# Voidforged custom content registry

Every zone and creature we make gets a row here, the day it is made. Check this table before picking a new number.

- **Zone ids:** 900-995 for new zones (902 and 905 still free). 700-760, 998 and 999 are stock zones.
- **Race numbers:** M2 creatures from 10000 up. 10000-10099 and 10200-10299 Ryzom (open licence, can ship); 10100-10199 Whymsydale toys (Grab3D CC0 + Sketchfab CC BY); 10300-10499 Sketchfab/other open-licence NPCs; 10500+ bring-your-own
  (other games' art, never shipped). Older EQG creatures reuse unused RoF2 race rows.
- **Shipped?** BYO = made from another game's art: stays on the user's PC, never in the patcher or packs.

## 1. Zones

| Id | Short name | Long name | Source / art | Shipped? | Notes |
|---|---|---|---|---|---|
| 412 | highpasskeep | HighKeep | stock zone files | n/a | guild hall, GM only |
| 900 | vfrift01 | Hailstone Zone Test | zone kit | Hailstone | |
| 901 | vfrift02 | Verdant Hollow | zone kit | Hailstone | |
| 903 | gilgrave | Gilberts Grave | zone kit | Hailstone | |
| 904 | vfrift04 | The Shattered Bastion | zone kit | Hailstone | |
| 906 | vfyule | Clugg's Winterhold | zone kit | Hailstone | Xmas rift |
| 907 | prisbre | Prison Breach | BYO (other game) | **never** | GM-only test |
| 908 | lqtest | LibreQuake Test | LibreQuake (open licence) | Hailstone | |
| 909 | scitest | Sci-fi Test | zone kit | Hailstone | |
| 910 | rzforest | Ryzom Forest Test | Ryzom (CC-BY-SA 3.0) | Hailstone | |
| 911 | rzsilan | Silan Breach | Ryzom | Hailstone | |
| 912 | rzdesert | Burning Desert | Ryzom | Hailstone | |
| 913 | rzverdant | Verdant Heights | Ryzom | Hailstone | |
| 914 | rzwither | The Witherings | Ryzom | Hailstone | |
| 915 | rzabyss | Abyss of Ichor | Ryzom | Hailstone | |
| 916 | toybox | Toybox Meadow (Whymsydale) | Grab3D toys (CC0) + zone kit | Hailstone | SunnyD reward zone, GM-only for now |
| 917 | vfnexus | VF Nexus | BYO (user's OBJ) | **never** | built 2026-12-09 |
| 918 | vfvagarde | VF Valgarde | BYO (WoW map 574 area) | **never** | deployed |
| 919 | vfutgarde | VF Utgarde Keep | BYO (WoW map 574) | **never** | parked: needs the map offset |
| 920 | vfstormwindjail | VF Stormwind Stockades | BYO (WoW map 34) | **never** | deployed; 93 real WoW mobs; 12-14 dressed WoW bodies swapped to EQ races (official Hailstone can't draw them) |
| 921 | vfrazorfenkraul | VF Razorfen Kraul | BYO (WoW map 47) | **never** | built + deployed 2026-12-14; 145 of 189 real WoW spawns, 36 npc types; 12-14 dressed WoW bodies swapped to EQ races (official Hailstone can't draw them) |
| 922 | vfrazorfendowns | VF Razorfen Downs | BYO (WoW map 129) | **never** | built + deployed 2026-12-14; 96 of 174 real WoW spawns, 26 npc types; 12-14 dressed WoW bodies swapped to EQ races (official Hailstone can't draw them) |
| 923 | vfunderbog | VF Underbog | BYO (WoW map 546) | **never** | built + deployed 2026-12-14; redeployed with 2342 WoW props (bushes walk-through), 151 of 214 real WoW spawns, 27 npc types; 12-14 dressed WoW bodies swapped to EQ races (official Hailstone can't draw them) |
| 924 | vfsteamvault | VF Steamvault | BYO (WoW map 545) | **never** | built + deployed 2026-12-14; 99 of 171 real WoW spawns, 24 npc types; dressed bodies swapped to EQ races |
| 925 | vfslavepens | VF Slave Pens | BYO (WoW map 547) | **never** | built + deployed 2026-12-14; 194 of 239 real WoW spawns, 24 npc types (script markers, Midsummer NPCs, friendly captives skipped); dressed bodies swapped to EQ races |
| 926 | vfazjolnerub | VF Azjol-Nerub | BYO (WoW map 601) | **never** | built 2026-12-15, deployed 2026-12-15 with exact WoW placement (--modf): 81 of 100 spawns |
| 927 | vfdraktharon | VF Drak'Tharon Keep | BYO (WoW map 600) | **never** | rebuilt 2026-12-15 from DrakTharon_72_Wing.wmo (the dungeon model) with exact placement: 112 spawns, deployed 2026-12-15 |
| 996 | arttest | The Shattered Orrery | zone kit | Hailstone | GM-only test |

### Instance versions of stock zones (event copies; no new client files)

| Zone | Version | Used by | Ids | Notes |
|---|---|---|---|---|
| (rift zones) | 1 | rifts | | |
| (raid zones) | 50 | raid portal | | |
| anguish | 60 | Hold the Line | npc 1210000-12100xx, titles 300200-300205 | |
| sebilis | 61 | Seb siege | | |
| karnor | 62 | Exodus (rift/exodus) | npc + spawngroups 1210200-1210299 (1210200 unused: hub is the Herald of Events 1210100), faction 12102, titles 300206-300299 | added 2026-12-16, not installed yet |
| oot | 77 | Timestream Angling (rift/angling) | npc 1210300-1210303, items 982000-982018, spells 44905-44911, titles 300500-300509 | staged 2026-12-19 |

## 2. Creatures (mob race -> creature)

> **M2 display ids (from the 12-20 patch):** the "display N" below is the creature's local id in zonekit. The shipped
> tables and `eq_race_model_overrides.txt` use **display N + 70000** and **model N + 20000** (zonekit `ryzom_m2.py`
> DOFF/MOFF), clear of WoW 3.3.5's ids, so a player's own merged WoW pack takes our rows unchanged. Race numbers
> are not affected. Players' own races start at 20000.

| Race | Creature | Kind | Source / art | Shipped? | Notes |
|---|---|---|---|---|---|
| 479 | Mektoub (code ALR) | EQG | Ryzom | Sunday patch | works in game |
| 480 | Kitinagan (BAR) | EQG | Ryzom | Sunday patch | |
| 481 | Kitikil (SCW) | EQG | Ryzom | Sunday patch | flying |
| 483 | Kitin Queen (SPW) | EQG | Ryzom | Sunday patch | |
| 603 | Kitinarak (FGG) | EQG | Ryzom | Sunday patch | |
| 619 | Yber (PYS) | EQG | Ryzom | Sunday patch | |
| 10000 | Messab (Ryzom "mektoub" files, eye-checked 12-10) | M2, display 1 | Ryzom | not yet | works in game 2026-12-10 (test npc 1299001) |
| 10001 | Kitinagan | M2, display 2 | Ryzom | not yet | built 2026-12-10, untested |
| 10002 | Kitikil | M2, display 3 | Ryzom | not yet | built 2026-12-10, untested |
| 10003 | Kitinarak | M2, display 4 | Ryzom | not yet | built 2026-12-10, untested |
| 10004 | Kitin Queen | M2, display 5 | Ryzom | not yet | built 2026-12-10, untested |
| 10005 | Javing (Ryzom "yber" files, eye-checked 12-10) | M2, display 6 | Ryzom | not yet | built 2026-12-10, untested |
| 10006 | Frahar | M2 Ryzom, display 7 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10007 | Frahar Elder | M2 Ryzom, display 8 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10008 | Goo Cutedo | M2 Ryzom, display 9 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10009 | Goo Ragus | M2 Ryzom, display 10 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10010 | Goo Cray | M2 Ryzom, display 11 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10011 | Goo Clopper | M2 Ryzom, display 12 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10012 | Goo Clapclap | M2 Ryzom, display 13 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10013 | Goo Cococlaw | M2 Ryzom, display 14 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10014 | Goo Cute | M2 Ryzom, display 15 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10015 | Goo Diranak | M2 Ryzom, display 16 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10016 | Goo Estrasson | M2 Ryzom, display 17 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10017 | Goo Filin | M2 Ryzom, display 18 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10018 | Goo Frahar | M2 Ryzom, display 19 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10019 | Goo Gibbai | M2 Ryzom, display 20 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10020 | Goo Bawaab Variant (h03) | M2 Ryzom, display 21 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10021 | Goo Igara | M2 Ryzom, display 22 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10022 | Goo Hachtaha | M2 Ryzom, display 23 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10023 | Goo Raglan | M2 Ryzom, display 24 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10024 | Goo Shalah (eye-checked 12-10) | M2 Ryzom, display 25 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10025 | Goo Kitifly | M2 Ryzom, display 26 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10026 | Goo Kitihank | M2 Ryzom, display 27 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10027 | Goo Kitikil | M2 Ryzom, display 28 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10028 | Goo Kitimandib | M2 Ryzom, display 29 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10029 | Goo Kitinagan | M2 Ryzom, display 30 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10030 | Goo Kitinarak | M2 Ryzom, display 31 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10031 | Goo Kitinega | M2 Ryzom, display 32 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10032 | Goo Kitinocto | M2 Ryzom, display 33 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10033 | Goo Gingo (eye-checked 12-10) | M2 Ryzom, display 34 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10034 | Goo Ryzerb | M2 Ryzom, display 35 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10035 | Goo Ryzoholo | M2 Ryzom, display 36 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10036 | Goo Ryzoholok | M2 Ryzom, display 37 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10037 | Goo Vampignon | M2 Ryzom, display 38 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10038 | Goo Najab | M2 Ryzom, display 39 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10039 | Endrobouchea | M2 Ryzom, display 40 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10040 | Endrobouchea Elder | M2 Ryzom, display 41 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10041 | Mektoub mount/packer (Ryzom "arma" files, eye-checked 12-10) | M2 Ryzom, display 42 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10042 | Mektoub Elder ("arma" files) | M2 Ryzom, display 43 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10043 | Balduse | M2 Ryzom, display 44 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10044 | Balduse Elder | M2 Ryzom, display 45 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10045 | Bul | M2 Ryzom, display 46 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10046 | Bul Elder | M2 Ryzom, display 47 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10047 | Varinx (eye-checked 12-10) | M2 Ryzom, display 48 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10048 | Varinx Elder | M2 Ryzom, display 49 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10049 | Cutedo (eye-checked 12-10) | M2 Ryzom, display 50 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10050 | Cutedo Elder | M2 Ryzom, display 51 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10051 | Ragus (c04, eye-checked 12-10) | M2 Ryzom, display 52 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10052 | Ragus Elder (c04) | M2 Ryzom, display 53 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10053 | Cray (c05, eye-checked 12-10) | M2 Ryzom, display 54 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10054 | Cray Elder (c05) | M2 Ryzom, display 55 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10055 | unknown (c06) | M2 Ryzom, display 56 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10056 | unknown boss (c06) | M2 Ryzom, display 57 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10057 | Kinrey | M2 Ryzom, display 58 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10058 | Kinrey Elder | M2 Ryzom, display 59 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10059 | Capryni? (Ryzom "capryni" files, not yet eye-checked) | M2 Ryzom, display 60 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10060 | Capryni? Elder ("capryni" files) | M2 Ryzom, display 61 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10061 | Clopper (eye-checked 12-10) | M2 Ryzom, display 62 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10062 | Clopper Elder | M2 Ryzom, display 63 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10063 | Clapclap | M2 Ryzom, display 64 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10064 | Clapclap Elder | M2 Ryzom, display 65 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10065 | Cococlaw | M2 Ryzom, display 66 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10066 | Cococlaw Elder | M2 Ryzom, display 67 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10067 | Cute | M2 Ryzom, display 68 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10068 | Cute Elder | M2 Ryzom, display 69 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10069 | Dag | M2 Ryzom, display 70 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10070 | Diranak | M2 Ryzom, display 71 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10071 | Diranak Elder | M2 Ryzom, display 72 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10072 | Estrasson | M2 Ryzom, display 73 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10073 | Estrasson Elder | M2 Ryzom, display 74 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10074 | Filin | M2 Ryzom, display 75 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10075 | Filin Elder | M2 Ryzom, display 76 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10076 | Capryni (h01, eye-checked 12-10) | M2 Ryzom, display 77 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10077 | Capryni Elder (h01) | M2 Ryzom, display 78 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10078 | Bawaab (h02, eye-checked 12-10) | M2 Ryzom, display 79 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10079 | Bawaab Elder (h02) | M2 Ryzom, display 80 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10080 | Bawaab Variant (h03, eye-checked 12-10) | M2 Ryzom, display 81 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10081 | Igara | M2 Ryzom, display 82 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10082 | Igara Elder | M2 Ryzom, display 83 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10083 | Gubani (h05, eye-checked 12-10) | M2 Ryzom, display 84 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10084 | Gubani Elder (h05) | M2 Ryzom, display 85 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10085 | Bodoc (h06, eye-checked 12-10) | M2 Ryzom, display 86 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10086 | Bodoc Elder (h06) | M2 Ryzom, display 87 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10087 | Timari (h07, eye-checked 12-10) | M2 Ryzom, display 88 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10088 | Timari Elder (h07) | M2 Ryzom, display 89 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10089 | Lumper (h08, eye-checked 12-10) | M2 Ryzom, display 90 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10090 | Lumper Elder (h08) | M2 Ryzom, display 91 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10091 | Yelk (h09) | M2 Ryzom, display 92 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10092 | Yelk Elder (h09, eye-checked 12-10) | M2 Ryzom, display 93 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10093 | Arma (h10, eye-checked 12-10) | M2 Ryzom, display 94 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10094 | Arma Elder (h10) | M2 Ryzom, display 95 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10095 | Rendor (h11, eye-checked 12-10) | M2 Ryzom, display 96 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10096 | Rendor Elder (h11) | M2 Ryzom, display 97 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10097 | Yubo (h12, eye-checked 12-10) | M2 Ryzom, display 98 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10098 | Yubo Elder (h12) | M2 Ryzom, display 99 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10099 | Hachtaha | M2 Ryzom, display 200 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10200 | Hachtaha Elder | M2 Ryzom, display 201 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10201 | Raglan (eye-checked 12-10) | M2 Ryzom, display 202 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10202 | Raglan Elder | M2 Ryzom, display 203 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10203 | Shalah | M2 Ryzom, display 204 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10204 | Shalah Elder | M2 Ryzom, display 205 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10205 | Kami Fighter | M2 Ryzom, display 206 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10206 | Kitifly | M2 Ryzom, display 207 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10207 | Kitifly Elder | M2 Ryzom, display 208 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10208 | Kitihank | M2 Ryzom, display 209 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10209 | Kitihank Elder | M2 Ryzom, display 210 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10210 | Kitikil Elder | M2 Ryzom, display 211 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10211 | Kitimandib | M2 Ryzom, display 212 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10212 | Kitimandib Elder | M2 Ryzom, display 213 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10213 | Kitinagan Elder | M2 Ryzom, display 214 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10214 | Kitinarak Elder | M2 Ryzom, display 215 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10215 | Kitinega | M2 Ryzom, display 216 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10216 | Kitinega Elder | M2 Ryzom, display 217 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10217 | Kitinocto | M2 Ryzom, display 218 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10218 | Kitinocto Elder | M2 Ryzom, display 219 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10219 | Mektoub Elder | M2 Ryzom, display 220 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10220 | Pucetron | M2 Ryzom, display 221 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10221 | Pucetron Elder | M2 Ryzom, display 222 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10222 | Gingo | M2 Ryzom, display 223 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10223 | Gingo Elder | M2 Ryzom, display 224 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10224 | Ryzerb | M2 Ryzom, display 225 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10225 | Ryzerb Elder | M2 Ryzom, display 226 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10226 | Ryzoholo | M2 Ryzom, display 227 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10227 | Ryzoholo Elder | M2 Ryzom, display 228 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10228 | Ryzoholok | M2 Ryzom, display 229 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10229 | Ryzoholok Elder | M2 Ryzom, display 230 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10230 | Vampignon | M2 Ryzom, display 231 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10231 | Vampignon Elder | M2 Ryzom, display 232 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10232 | Najab (eye-checked 12-10) | M2 Ryzom, display 233 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10233 | Najab Elder | M2 Ryzom, display 234 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10234 | Zerx | M2 Ryzom, display 235 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10235 | Zerx Elder | M2 Ryzom, display 236 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10236 | Gibbai | M2 Ryzom, display 237 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10237 | Gibbai Elder | M2 Ryzom, display 238 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch) |
| 10238 | Swarmplant | M2 Ryzom, display 239 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10239 | Swarmplant Elder | M2 Ryzom, display 240 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10240 | Goo Kazoar | M2 Ryzom, display 241 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10241 | Goo Javing | M2 Ryzom, display 242 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10242 | Sapenslaver | M2 Ryzom, display 243 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10243 | Sapenslaver Elder | M2 Ryzom, display 244 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10244 | Phytopsy | M2 Ryzom, display 245 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10245 | Phytopsy Elder | M2 Ryzom, display 246 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10246 | Kipee (c01, eye-checked 12-10) | M2 Ryzom, display 247 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10247 | Kipee Elder (c01) | M2 Ryzom, display 248 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10248 | Kami Guide 2 | M2 Ryzom, display 249 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10249 | Kami Preacher 2 | M2 Ryzom, display 250 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10250 | Kamiforet | M2 Ryzom, display 251 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10251 | Kamiguard | M2 Ryzom, display 252 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10252 | Kazoar | M2 Ryzom, display 253 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10253 | Kazoar Elder | M2 Ryzom, display 254 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10254 | Izam (lightbird, eye-checked 12-10) | M2 Ryzom, display 255 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10255 | Izam Elder (lightbird) | M2 Ryzom, display 256 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10256 | Javing Elder | M2 Ryzom, display 257 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2) |
| 10257 | Goo Bodoc (checked 12-10) | M2 Ryzom, display 258 | Ryzom Core (CC-BY-SA 3.0) | not yet | built 2026-12-10 (auto batch 2, goo look made by us) |
| 10100 | Teddy Bear | M2 toy, display 100 | Sketchfab, theacidrose (CC BY 4.0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012; Captain_Cuddles 1210104 (Seb sample, size 9) |
| 10101 | Rocking Unicorn (boss look, added horn) | M2 toy, display 101 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10102 | Toy Robot | M2 toy, display 102 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10103 | Jack in the Box | M2 toy, display 103 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10104 | Rubber Duck | M2 toy, display 104 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10105 | Toy Car | M2 toy, display 105 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10106 | Wooden Train | M2 toy, display 106 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10107 | Toy Rocket | M2 toy, display 107 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10108 | Spinning Top | M2 toy, display 108 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10109 | Toy Drum | M2 toy, display 109 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10110 | Piggy Bank | M2 toy, display 110 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10111 | Music Box | M2 toy, display 111 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10112 | Stacking Rings | M2 toy, display 112 | Grab3D (CC0) | not yet | Whymsydale; built 2026-12-10; toybox NPCs 1291000-1291012 |
| 10300 | Minotaur Berserker | M2 rigged glTF, display 300 | Sketchfab, Yury Misiyuk (CC BY 4.0) | checked 12-10 | built 2026-12-10; own walk/idle + authored chop/hook/slam/kick |
| 10301 | Red Dragon | M2 rigged glTF, display 301 | Sketchfab, OSCAR CREATIVO (CC BY-NC 4.0, VF non-commercial) | checked 12-10 | built 2026-12-10; cut to 20k tris; generated walk/run, attacks sliced from its reel |
| 10302 | Monster Orc | M2 auto-rigged (Minotaur skeleton), display 302 | Sketchfab, Trident.AI (Sketchfab Standard) | checked 12-10 | built 2026-12-10; Minotaur walk/idle, damped arms, brute attacks (headbutt/shoulder/stomp/kick) |
| 10303 | Animated Cow | M2 rigged (own skeleton, 27 clips), display 303 | Sketchfab, emptypen2477 (CC BY 4.0) | checked 12-17 (user checked uploader) | built into local pack 2026-12-17 for Corpus quest (Stay a While); clip_pick picks NeutralStand/Walk_100/Run_600 |
| 10304 | Animated Sheep | M2 auto-rigged (Animated Cow skeleton), display 304 | Sketchfab, igor-lir (CC BY 4.0) | checked 12-17 | built into local pack 2026-12-17; own morph animation dropped, wears the cow's clips |
| 10305 | Baphomet | M2 auto-rigged (Minotaur skeleton), display 305 | Sketchfab, 7PLUS (CC BY 4.0) | checked 12-17 | built into local pack 2026-12-17, 320k -> 20k tris; Corpus quest demon |
| 10306 | Bloodhorn Tyrant (Krovath) | M2 auto-rigged (Minotaur skeleton), display 306 | Sketchfab, 6 (CC BY 4.0) | checked 12-17 | built into local pack 2026-12-17, 852k -> 20k tris (ragged); stand-in for the bull |
| 10307 | Shadow Demon | M2 auto-rigged (Minotaur skeleton), display 307 | Sketchfab, Pigcraft (CC BY 4.0, Tripo AI mesh) | checked 12-17 | left out of pack 12-17 (ragged AI mesh); entry parked in zonekit/npckits_shadow_demon_parked.json |
| 10308 | Ancient Runestone (prop) | M2 still toy, display 308 | Sketchfab, katja.charfreitag (CC BY 4.0) | checked 12-17 | built into local pack 2026-12-17; Corpus quest stones/wards |
| 10309 | Brazier (prop) | M2 still toy, display 309 | Sketchfab, Helley (CC BY 4.0) | checked 12-17 | built into local pack 2026-12-17 |
| 10310 | Wood Crates (prop) | M2 still toy, display 310 | Sketchfab, Jonnie (CC BY 4.0) | checked 12-17 | built into local pack 2026-12-17 |
| 10311 | Farm Cart (prop) | M2 still toy, display 311 | Sketchfab (CC0) | checked 12-17 | built into local pack 2026-12-17 |
| 10312 | Magic Scroll (prop) | M2 still toy, display 312 | Sketchfab, Chenchanchong (CC BY 4.0) | checked 12-17 | built into local pack 2026-12-17; lies flat, small |
| 10313 | Imperial Crown (prop) | M2 still toy, display 313 | Sketchfab, macksle (CC BY-NC 4.0, VF non-commercial) | checked 12-17 | built into local pack 2026-12-17; 43k tris, heavy |
| 10314 | Stone Well (prop) | M2 still toy, display 314 | Sketchfab, Pigcraft (CC BY 4.0, Tripo AI mesh) | checked 12-17 | built into local pack 2026-12-17 |
| 10315 | Red Mane Beast Warrior | M2 auto-rigged (Minotaur skeleton), display 315 | Sketchfab, Pigcraft (CC BY 4.0, Tripo AI mesh) | checked 12-17 | built into local pack 2026-12-17 for later, no NPC yet |
| 10316 | Big Balls Bull | M2 auto-rigged (Minotaur skeleton), display 316 | Sketchfab, mahmood.indie.dev (Sketchfab Free Standard, treated like Monster Orc 10302 per user 12-17) | checked 12-17 | built into local pack 2026-12-17, not shipped |
| 10317 | Wooden Bucket | M2 still prop, display 317 | Sketchfab (Free Standard, treated like 10302 per user 12-17) | checked 12-17 | built into local pack 2026-12-17, not shipped |
| 10318 | Wooden Crate | M2 still prop, display 318 | Sketchfab (Free Standard, treated like 10302 per user 12-17) | checked 12-17 | built into local pack 2026-12-17, not shipped |

## Silan Breach creature matches (confirmed only, 2026-12-10)
- Gingo = Ryzom `regus` (race 10033 Goo copy, 10222 plain, 10223 boss copy): user checked 10033 by eye in game 2026-12-10. (Earlier "Ragus" was a guess from the similar spelling, wrongly marked confirmed.)
- Kipee = c01 (race 10246, boss copy 10247): user checked 10246 by eye in game 2026-12-10. (Earlier note had Kipee = kitihank 10026; the user only said 10026 "is a Kitin", so kitihank 10026/10208/10209 is an unnamed kitin.)
- Kirosta = kitifly (race 10206 plain, 10025 Goo copy, 10207 boss copy): user checked 10206 by eye in game 2026-12-10, not confirmed from Ryzom data.
- Kidinak = kitinega (race 10031 Goo copy, 10215 plain, 10216 boss copy): user checked 10031 by eye in game 2026-12-10. Not used in Silan; free for later zones.
- Torbak = c07 (race 10057 and its copies): user checked 10057 by eye in game 2026-12-10.
- Varinx = c02 (race 10047, boss copy 10048): user checked 10047 by eye in game 2026-12-10. The models built from files named "varinx" (10038, 10232, 10233) are unknown.
- Kinrey = kitikil (race 10002 hand-made, 10027 Goo copy, 10210 boss copy): user checked 10002 by eye in game 2026-12-10.
- Raglan = jungler (race 10201 plain, 10023 Goo copy, 10202 boss copy): user checked 10201 by eye in game 2026-12-10.
- Kincher = kitimandib (race 10028 Goo copy, 10211 plain, 10212 boss copy): user checked 10028 by eye in game 2026-12-10.
- Kipucka = kitinagan (race 10029 Goo copy, 10001 hand-made, 10213 boss copy): user checked 10029 by eye in game 2026-12-10.
- Kiban = kitinarak (race 10030 Goo copy, 10003 hand-made, 10214 boss copy): user checked 10030 by eye in game 2026-12-10.
- Kiban (variant 2) = kitinocto (race 10032 Goo copy, 10217 plain, 10218 boss copy): user checked 10032 by eye in game 2026-12-10. Two Kiban models: kitinarak and kitinocto.
- Slaveni: STAND-IN chosen by the user 2026-12-10: stock EQ plant race 540 (Plant2). Goo-touched slaveni uses 540 too, unless the user says otherwise.
- Kipesta: no Ryzom model. STAND-IN approved by the user 2026-12-10: kitifly boss copy 10207 spawned at a smaller size.
- Najab = Ryzom "varinx" files (race 10232 plain, 10038 Goo copy, 10233 boss copy): user checked 10232 by eye in game 2026-12-10.
- Clopper = Ryzom "chorani" files (race 10061 plain, 10011 Goo copy, 10062 boss copy): user checked 10061 by eye in game 2026-12-10.
- Cutedo = c03 (race 10049 plain, 10008 Goo copy, 10050 boss copy): user checked 10049 by eye in game 2026-12-10.
- Capryni = h01 (race 10076, boss copy 10077): user checked 10076 by eye in game 2026-12-10. A second, separate model is built from files named "capryni" (10059, boss copy 10060): its own skeleton and skin, so probably another Capryni variant. Not eye-checked yet.
- Gubani = h05 (race 10083, boss copy 10084): user checked 10083 by eye in game 2026-12-10.
- Ragus = c04 (race 10051 plain, 10009 Goo copy, 10052 boss copy): user checked 10051 by eye in game 2026-12-10.
- Bawaab = h02 (race 10078, boss copy 10079): user checked 10078 by eye in game 2026-12-10.
- Bodoc = h06 (race 10085, boss copy 10086): user checked 10085 by eye in game 2026-12-10. Ryzom has no Goo copy of h06.
- Cray = c05 (race 10053 plain, 10010 Goo copy, 10054 boss copy): user checked 10053 by eye in game 2026-12-10.
- Yelk = h09 (race 10091 plain, 10092 boss copy): user checked 10092 by eye in game 2026-12-10.
- Bawaab variant = h03 (race 10080 plain, 10020 Goo copy): user checked 10080 by eye in game 2026-12-10.
- Yubo = h12 (race 10097, boss copy 10098): user checked 10097 by eye in game 2026-12-10.
- Shalah = Ryzom "kakty" files (race 10203 plain, 10024 Goo copy, 10204 boss copy): user checked 10024 by eye in game 2026-12-10.
- Izam = Ryzom "lightbird" files (race 10254, boss copy 10255): user checked 10254 by eye in game 2026-12-10.
- Javing = Ryzom "yber" files (race 10005 hand-made, 10241 Goo copy, 10256 boss copy): user checked 10005 by eye in game 2026-12-10.
- Eye-checked by the user 2026-12-10: Messab = 10000 (Ryzom "mektoub" files); Mektoub mount/packer = 10041 (Ryzom "arma" files, boss copy 10042); Timari = h07 10087/10088; Lumper = h08 10089/10090; Arma = h10 10093/10094; Rendor = h11 10095/10096.
- Matches marked as guesses (Yubo, Bodoc, Cray and others) are kept in the Silan plan, not here.

## Reserved id blocks: Stay a While and Misinterpret (Corpus quest chain, utils/scripts/saw, 2026-12-17)

No new zones and no new races (stock models only). Staged GM-only, not installed yet.

| Table | Ids | What |
| --- | --- | --- |
| npc_types | 1900100001-1900100999 (build uses 1900100001-1900100111 today) | 71 contacts/markers + encounter mobs + 2 support adds; lastname SAW_0_1_0. global_npc.pl skips rare drop + Slayer credit for this block |
| spawn2 / spawngroup / spawnentry | 1900100001-1900100071 | one per contact/marker (freportw, ecommons, commons, nektulos, nro; version 0) |
| titles (id + title_set) | 1900100001-1900100005 | five suffixes |
| table saw_package_receipt | new table | install receipt |
| data buckets | saw:progress:v1, saw:wymsidale:access:v1 (+ character title sets) | per-character progress |

## Reserved: races 20000 and up
Player / bring-your-own models (e.g. from your own WoW install). Never shipped. VoidPatcher 1.4.0 keeps any `[race 20000+]` blocks in a player's m2/eq_race_model_overrides.txt when it updates ours. Our own creatures stay below 20000.

## Ryzom people (Hailstone creature pack)
| Race | Model |
|---|---|
| 10400 | Fyros Ranger (masked, male) |
| 10401 | Fyros Villager |
| 10402 | Fyros Ranger (masked, female) |
| 10403 | Chiang the Strong (Fyros, armoured) |
| 10404 | Guilan Guiter (Fyros, armoured) |
| 10405 | Unnoirin Cepao (Matis woman) |
| 10406 | Nomis Merclao (Zorai man) |
| 10407 | Milles Dodoine (Tryker man) |
| 10408 | Sterga Hamla (Matis woman) |
| 10409 | Aryu Ken (Matis man) |
| 10410 | Faecan Delared (Tryker, armoured) |
| 10411 | Kami Envoy (Zorai woman) |
| 10412 | Karavan Envoy (Tryker woman, helmeted) |

## Reserved id blocks: Timestream Angling (fishing event, utils/scripts/rift/angling, 2026-12-19)

Staged, not installed. Ids checked against repo SQL/scripts; live read-only check by ops before install.

| Table | Ids | What |
| --- | --- | --- |
| zone | oot (69) version 77 | event-only instance copy (no spawns) |
| npc_types | 1210300-1210303 | Captain Ysolde Brinewright, Timecurrent marker, Timestream Leviathan, Herald of Leisure (Bazaar hub for no-level events; takes Apocrypha's spawn, buff sales dropped) |
| items | 982000-982018 | rod, bait, Leviathan trophy, Rod of Every Hour, 3 lures, 6 fabled trophies + 6 page rewards |
| spells_new (client) | 44905-44911 | 3 lure buffs + 4 era illusions |
| titles (title_set) | 300500-300509 | Angler, Tearcatcher, Leviathan Crew, Keeper + 6 page titles |
| data buckets | vf_angling_* | tickets, fish log, boards, claims |
