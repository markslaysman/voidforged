"""Build a self-contained EQEmu quest overlay without touching a live server."""
import argparse
import hashlib
import json
import math
import re
import shutil
import csv
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SITES = {"H", "F", "R", "S", "T", "D"}

def read(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))

def ident(s):
    if not re.fullmatch(r"[A-Za-z0-9_]+", s):
        raise ValueError("Unsafe SQL identifier")
    return chr(96) + s + chr(96)

def sql(value):
    if isinstance(value, bool):
        return str(int(value))
    if isinstance(value, (int, float)):
        if not math.isfinite(value):
            raise ValueError("Non-finite SQL number")
        return str(value)
    if "\\" in str(value):
        raise ValueError("Backslashes are not permitted in SQL text")
    return "'" + str(value).replace("'", "''") + "'"

def validate(campaign, encounters, cfg, production=False):
    errors = []
    if cfg.get("package_id") != "stay-a-while" or cfg.get("version") != campaign["version"]:
        errors.append("Package identity/version mismatch")
    if cfg.get("title_scope") != "character":
        errors.append("This release implements character-scoped titles/access only")
    if len(campaign["quests"]) != 30 or len(campaign["titles"]) != 5:
        errors.append("Expected 30 quests and 5 suffixes")
    for suffix in campaign["titles"]:
        if not suffix.startswith(", ") or not suffix.isascii() or len(suffix.encode()) > 31:
            errors.append("Invalid or overlong legacy-client suffix: " + suffix)
    seen, step_ids = set(), set()
    for q in campaign["quests"]:
        if q["id"] in seen or any(p not in seen for p in q["requires"]):
            errors.append("Duplicate quest or non-topological prerequisite: " + q["id"])
        seen.add(q["id"])
        phases = [s["phase"] for s in q["steps"]]
        if not phases or phases != sorted(phases) or set(phases) != set(range(1, max(phases) + 1)):
            errors.append("Invalid phases: " + q["id"])
        for s in q["steps"]:
            if s["id"] in step_ids or s["node"] not in campaign["nodes"]:
                errors.append("Invalid objective: " + s["id"])
            step_ids.add(s["id"])
            if s["kind"] not in ("talk", "encounter", "puzzle"):
                errors.append("Unsupported objective kind")
            if s["kind"] == "encounter" and s["event"] not in encounters:
                errors.append("Missing encounter: " + s["event"])
    for key, n in campaign["nodes"].items():
        if n["site"] not in SITES or not re.fullmatch(r"[A-Za-z0-9_]+", n["name"]):
            errors.append("Invalid node " + key)
    for site in SITES:
        s = cfg["sites"].get(site, {})
        if not re.fullmatch(r"[a-z0-9_]+", s.get("zone", "")):
            errors.append("Invalid zone for " + site)
        if not isinstance(s.get("version"), int) or s["version"] < 0:
            errors.append("Invalid zone version")
    for name in ("npc_base", "spawn_base", "title_base"):
        value = cfg["ids"].get(name)
        if not isinstance(value, int) or not 1 <= value <= 2147482000:
            errors.append("ID base outside signed 32-bit safe range: " + name)
    for field in ("interaction_radius", "event_radius", "roster_seconds", "reset_grace",
                  "retry_seconds", "event_timeout", "mechanic_interval", "warning_seconds"):
        v = cfg.get(field)
        if not isinstance(v, (float, int)) or not math.isfinite(v) or v <= 0:
            errors.append("Positive finite configuration required: " + field)
    if not isinstance(cfg.get("min_level"), int) or not 1 <= cfg["min_level"] <= 255:
        errors.append("min_level must be an integer between 1 and 255")
    if not isinstance(cfg.get("min_status", 0), int) or not 0 <= cfg.get("min_status", 0) <= 255:
        errors.append("min_status must be an integer between 0 and 255 (Voidforged GM gate)")
    if not isinstance(cfg.get("mechanic_damage"), int) or cfg["mechanic_damage"] <= 0:
        errors.append("mechanic_damage must be a positive integer")
    if cfg["event_radius"] <= cfg["interaction_radius"]:
        errors.append("event_radius must exceed interaction_radius")
    if cfg["warning_seconds"] >= cfg["mechanic_interval"]:
        errors.append("warning_seconds must be shorter than mechanic_interval")
    for name, profile in cfg["profiles"].items():
        for field in ("level", "race", "hp", "mindmg", "maxdmg", "ac", "size"):
            v = profile.get(field)
            if not isinstance(v, (int, float)) or not math.isfinite(v) or v < 0:
                errors.append("Invalid NPC profile: " + name + "." + field)
        if profile["hp"] <= 0 or profile["mindmg"] > profile["maxdmg"]:
            errors.append("Invalid NPC HP/damage range")
        if not 1 <= profile["level"] <= 255 or not 1 <= profile["race"] <= 65535:
            errors.append("NPC profile level/race out of range")
    if production:
        for field in ("enabled", "placements_reviewed", "balance_reviewed"):
            if cfg.get(field) is not True:
                errors.append(field + " must be true for --release")
        for key in campaign["nodes"]:
            pos = cfg.get("node_overrides", {}).get(key, {})
            for field in ("x", "y", "z", "heading"):
                if not isinstance(pos.get(field), (int, float)) or not math.isfinite(pos[field]):
                    errors.append("Verified placement required: " + key + "." + field)
            if isinstance(pos.get("heading"), (int,float)) and not 0 <= pos["heading"] < 512:
                errors.append("Heading outside 0..511: " + key)
    w = cfg["wymsidale"]
    if w["enabled"]:
        if not isinstance(w.get("zone_id"), int) or w["zone_id"] <= 0:
            errors.append("Wymsidale needs a verified zone_id")
        for field in ("x", "y", "z", "heading", "return_x", "return_y", "return_z", "return_heading"):
            if not isinstance(w.get(field), (int, float)) or not math.isfinite(w[field]):
                errors.append("Wymsidale missing position: " + field)
        if not w.get("return_zone_id") or not w.get("entry_guard_verified"):
            errors.append("Verify the zone-entry guard and return destination before enabling travel")
    # A destination ID activates the entry guard even before opening the zone.
    if w.get("zone_id"):
        for field in ("return_x", "return_y", "return_z", "return_heading"):
            if not isinstance(w.get(field), (int,float)) or not math.isfinite(w[field]):
                errors.append("Entry guard requires safe return coordinate: " + field)
        if not w.get("return_zone_id") or w["zone_id"] == w["return_zone_id"]:
            errors.append("Entry guard requires a different safe return zone")
    if errors:
        raise ValueError("\n".join(errors))

WRAPPER = """# Generated by Stay a While and Misinterpret.
require './quests/saw/runtime.pl';
sub EVENT_SPAWN { SAW::Runtime::spawn($npc); }
sub EVENT_SAY { SAW::Runtime::say($npc, $client, $text, $entity_list, $zonesn, $instanceid); }
sub EVENT_TIMER { SAW::Runtime::timer($npc, $timer, $entity_list); }
sub EVENT_DEATH_COMPLETE { SAW::Runtime::death($npc, $entity_list); }
sub EVENT_HP { SAW::Runtime::hp($npc, $hpevent, $entity_list); }
sub EVENT_ITEM { plugin::return_items(\\%itemcount); }
"""

def rows_for(campaign, encounters, cfg, release):
    rows, catalog = [], {}
    next_id = cfg["ids"]["npc_base"]
    def add(key, name, profile, kind, **extra):
        nonlocal next_id
        next_id += 1
        data = dict(cfg["profiles"][profile])
        override = cfg.get("npc_overrides", {}).get(key, {})
        if set(override) - set(data):
            raise ValueError("Unknown NPC override fields for " + key)
        data.update(override)
        if any(not isinstance(v, (int, float)) or not math.isfinite(v) or v < 0 for v in data.values()):
            raise ValueError("Invalid NPC override for " + key)
        if data["hp"] <= 0 or data["mindmg"] > data["maxdmg"]:
            raise ValueError("Invalid NPC override HP/damage")
        data = {"id": next_id, "name": name, "lastname": "SAW_0_1_0",
                **data, "class": 1, "bodytype": 1, "gender": 2,
                "loottable_id": 0, "npc_faction_id": 0, "aggroradius": 0,
                "assistradius": 0, "npc_aggro": 0, "exp_mod": 0,
                "skip_global_loot": 1, "runspeed": 1.25 if kind == "enemy" else 0,
                "special_abilities": "19,1^20,1^21,1^24,1^25,1^35,1" if kind != "enemy" else "14,1"}
        rows.append(("npc_types", data))
        catalog[str(next_id)] = {"key": key, "kind": kind, **extra}
        return next_id
    for key, node in campaign["nodes"].items():
        npc_id = add(key, node["name"], "friendly", "node", site=node["site"])
        node["npc_id"] = npc_id
        if release:
            pos = cfg["node_overrides"][key]
            site = cfg["sites"][node["site"]]
            spawn_id = cfg["ids"]["spawn_base"] + len([t for t, _ in rows if t == "spawn2"]) + 1
            rows.extend([
                ("spawngroup", {"id": spawn_id, "name": "SAW_" + key}),
                ("spawnentry", {"spawngroupID": spawn_id, "npcID": npc_id, "chance": 100}),
                ("spawn2", {"id": spawn_id, "spawngroupID": spawn_id, "zone": site["zone"],
                            "version": site["version"], **{k: pos[k] for k in ("x","y","z","heading")},
                            "respawntime": 60, "variance": 0})])
    for event_key, event in encounters.items():
        for wi, wave in enumerate(event["waves"]):
            for mi, mob in enumerate(wave["mobs"]):
                key = f"{event_key}_{wi}_{mi}"
                extra = {k:v for k,v in mob.items() if k not in ("name","profile")}
                mob["npc_id"] = add(key, mob["name"], mob["profile"], "enemy",
                                    event=event_key, combat_profile=mob["profile"], **extra)
    for key, name in [("king_add", "Royal_Standard_Bearer"), ("collector_add", "Repossession_Imp")]:
        cfg[key] = add(key, name, "minor", "enemy", event="support")
    for i, suffix in enumerate(campaign["titles"], 1):
        number = cfg["ids"]["title_base"] + i
        rows.append(("titles", {"id": number, "prefix": "", "suffix": suffix, "title_set": number,
                               "skill_id": -1, "class": -1, "gender": -1, "char_id": -1, "status": -1,
                               "item_id": -1, "min_aa_points": -1, "max_aa_points": -1,
                               "min_skill_value": -1, "max_skill_value": -1}))
    return rows, catalog

def condition(row):
    # MySQL FLOAT values do not round-trip as exact decimal literals.
    # Allow storage precision only, while checking all ownership/content fields.
    floating = {"x", "y", "z", "heading", "size", "runspeed"}
    return " AND ".join(
        f"ABS({ident(k)} - {sql(v)}) < 0.01" if k in floating
        else f"{ident(k)} <=> {sql(v)}" for k,v in row.items())

def make_sql(rows, fingerprint, cfg, release):
    intro = """-- Stop on errors; do NOT run this file with mysql --force.
CREATE TABLE IF NOT EXISTS saw_package_receipt (
 package_id VARCHAR(64) PRIMARY KEY, fingerprint CHAR(64) NOT NULL,
 installed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;
DELIMITER //
DROP PROCEDURE IF EXISTS saw_install//
CREATE PROCEDURE saw_install()
main: BEGIN
 DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
 START TRANSACTION;
"""
    install = [intro,
        f" IF EXISTS (SELECT 1 FROM saw_package_receipt WHERE package_id='stay-a-while' AND fingerprint={sql(fingerprint)}) THEN"]
    for table, row in rows:
        install.append(f"  IF NOT EXISTS (SELECT 1 FROM {ident(table)} WHERE {condition(row)}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Installed SAW rows changed or removed; use restore-world or review migration'; END IF;")
    install += ["  COMMIT; LEAVE main; END IF;",
        " IF EXISTS (SELECT 1 FROM saw_package_receipt WHERE package_id='stay-a-while') THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Different SAW build installed; follow upgrade instructions'; END IF;"]
    tables = sorted({t for t,_ in rows})
    table_list = ",".join(sql(t) for t in tables)
    install += [f" IF (SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=DATABASE() AND table_name IN ({table_list}) AND engine='InnoDB') <> {len(tables)} THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Required tables missing or not InnoDB'; END IF;"]
    for table, row in rows:
        key = "id" if "id" in row else "spawngroupID"
        collision = f"{ident(key)}={sql(row[key])}"
        if table == "titles":
            collision += f" OR title_set={sql(row['title_set'])}"
            install.append(f" IF EXISTS (SELECT 1 FROM player_titlesets WHERE title_set={sql(row['title_set'])}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Title set already granted: reserve different IDs'; END IF;")
        if table == "spawngroup":
            collision += f" OR name={sql(row['name'])}"
        install.append(f" IF EXISTS (SELECT 1 FROM {ident(table)} WHERE {collision}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='ID collision in {table}: {row[key]}'; END IF;")
    if release:
        for site in cfg["sites"].values():
            install.append(f" IF NOT EXISTS (SELECT 1 FROM zone WHERE short_name={sql(site['zone'])} AND version={site['version']}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Configured zone/version does not exist'; END IF;")
    for table,row in rows:
        install.append(f" INSERT INTO {ident(table)} ({','.join(ident(k) for k in row)}) VALUES ({','.join(sql(v) for v in row.values())});")
    install += [f" INSERT INTO saw_package_receipt(package_id,fingerprint) VALUES ('stay-a-while',{sql(fingerprint)});",
                " COMMIT;\nEND//\nCALL saw_install()//\nDROP PROCEDURE saw_install//\nDELIMITER ;\n"]
    world = [(t,r) for t,r in rows if t != "titles"]
    remove = ["-- Preserve titles, player_titlesets and all character buckets. Stop on errors.",
              "DELIMITER //\nDROP PROCEDURE IF EXISTS saw_remove_world//\nCREATE PROCEDURE saw_remove_world()\nBEGIN",
              " DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;\n START TRANSACTION;",
              f" IF NOT EXISTS (SELECT 1 FROM saw_package_receipt WHERE package_id='stay-a-while' AND fingerprint={sql(fingerprint)}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='SAW receipt mismatch'; END IF;"]
    for table,row in world:
        remove.append(f" IF NOT EXISTS (SELECT 1 FROM {ident(table)} WHERE {condition(row)}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Package row changed or missing; review uninstall manually'; END IF;")
    for table in ("spawn2","spawnentry","spawngroup","npc_types"):
        for t,row in world:
            if t==table: remove.append(f" DELETE FROM {ident(t)} WHERE {condition(row)};")
    remove += [" -- Receipt retained to protect suffix ID ownership and player awards.",
               " COMMIT;\nEND//\nCALL saw_remove_world()//\nDROP PROCEDURE saw_remove_world//\nDELIMITER ;\n"]
    restore = ["-- Restore only this exact build after remove-world.sql. Preserve player awards.",
        "DELIMITER //\nDROP PROCEDURE IF EXISTS saw_restore_world//\nCREATE PROCEDURE saw_restore_world()\nBEGIN",
        " DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;\n START TRANSACTION;",
        f" IF NOT EXISTS (SELECT 1 FROM saw_package_receipt WHERE package_id='stay-a-while' AND fingerprint={sql(fingerprint)}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='SAW receipt mismatch'; END IF;"]
    for table,row in rows:
        if table == "titles":
            restore.append(f" IF NOT EXISTS (SELECT 1 FROM titles WHERE {condition(row)}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Suffix definitions changed or missing'; END IF;")
    for table,row in world:
        key = "id" if "id" in row else "spawngroupID"
        restore.append(f" IF EXISTS (SELECT 1 FROM {ident(table)} WHERE {ident(key)}={sql(row[key])}) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='World rows still exist or IDs reused'; END IF;")
    for table,row in world:
        restore.append(f" INSERT INTO {ident(table)} ({','.join(ident(k) for k in row)}) VALUES ({','.join(sql(v) for v in row.values())});")
    restore += [" COMMIT;\nEND//\nCALL saw_restore_world()//\nDROP PROCEDURE saw_restore_world//\nDELIMITER ;\n"]
    return "\n".join(install), "\n".join(remove), "\n".join(restore)

def build(config, out, release=False):
    campaign, encounters, cfg = read(ROOT/"content/campaign.json"), read(ROOT/"content/encounters.json"), read(config)
    validate(campaign, encounters, cfg, release)
    if out.exists() and any(out.iterdir()):
        raise ValueError("Output directory must be new or empty; choose a new --out path")
    out.mkdir(parents=True, exist_ok=True)
    if not release:
        cfg["enabled"] = False
    rows, catalog = rows_for(campaign, encounters, cfg, release)
    cfg["catalog"] = catalog
    data = json.dumps({"campaign":campaign,"encounters":encounters,"config":cfg},indent=2,ensure_ascii=True)+"\n"
    runtime_hash = hashlib.sha256((ROOT/"runtime/runtime.pl").read_bytes() + (ROOT/"runtime/lib/SAW/Progress.pm").read_bytes()).hexdigest()
    fingerprint = hashlib.sha256((data+runtime_hash).encode()).hexdigest()
    target = out/"quests/saw"
    shutil.copytree(ROOT/"runtime", target)
    (target/"data.json").write_text(data, encoding="utf-8")
    global_dir = out/"quests/global"
    global_dir.mkdir()
    for number in catalog:
        (global_dir/(number+".pl")).write_text(WRAPPER, encoding="utf-8")
    sql_dir=out/"sql"
    sql_dir.mkdir()
    install, remove, restore=make_sql(rows,fingerprint,cfg,release)
    (sql_dir/"install.sql").write_text(install, encoding="utf-8")
    (sql_dir/"remove-world.sql").write_text(remove, encoding="utf-8")
    (sql_dir/"restore-world.sql").write_text(restore, encoding="utf-8")
    shutil.copytree(ROOT/"docs", out/"docs")
    shutil.copy2(ROOT/"README.md", out/"README.md")
    manifest = {"package":"stay-a-while","version":campaign["version"],"fingerprint":fingerprint,
                "mode":"release-candidate" if release else "disabled-developer-preview",
                "quests":len(campaign["quests"]),"objectives":sum(len(q["steps"]) for q in campaign["quests"]),
                "npc_types":len(catalog),"static_spawns":sum(t=="spawn2" for t,_ in rows),
                "suffixes":campaign["titles"],"wymsidale_enabled":cfg["wymsidale"]["enabled"],
                "files":{}}
    for f in sorted(out.rglob("*")):
        if f.is_file(): manifest["files"][str(f.relative_to(out)).replace("\\","/")]=hashlib.sha256(f.read_bytes()).hexdigest()
    (out/"manifest.json").write_text(json.dumps(manifest,indent=2)+"\n", encoding="utf-8")
    return manifest

def placement_template(path):
    c, cfg = read(ROOT/"content/campaign.json"), read(ROOT/"config/example.json")
    with open(path,"w",newline="",encoding="utf-8") as f:
        w=csv.writer(f)
        w.writerow(["node","name","site","zone","x","y","z","heading"])
        for key,n in c["nodes"].items():
            w.writerow([key,n["name"],n["site"],cfg["sites"][n["site"]]["zone"],"","","",""])

if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config",type=Path,default=ROOT/"config/example.json")
    parser.add_argument("--out",type=Path,default=ROOT/"build/preview")
    parser.add_argument("--release",action="store_true")
    parser.add_argument("--placement-template",type=Path)
    args=parser.parse_args()
    try:
        if args.placement_template:
            placement_template(args.placement_template)
        else:
            print(json.dumps(build(args.config,args.out,args.release),indent=2))
    except (ValueError, KeyError) as exc:
        parser.exit(2, str(exc)+"\n")
