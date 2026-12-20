import copy
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"tools"))
import build
import install_files

class PackageTests(unittest.TestCase):
    def setUp(self):
        self.c=build.read(ROOT/"content/campaign.json")
        self.e=build.read(ROOT/"content/encounters.json")
        self.cfg=build.read(ROOT/"config/example.json")

    def release_config(self):
        cfg=copy.deepcopy(self.cfg)
        cfg.update(enabled=True,placements_reviewed=True,balance_reviewed=True)
        # Synthetic coordinates for unit tests only, never shipped as real placements.
        cfg["node_overrides"]={key:dict(x=1,y=2,z=3,heading=0) for key in self.c["nodes"]}
        return cfg

    def test_defaults_disabled(self):
        build.validate(self.c,self.e,self.cfg)
        with self.assertRaisesRegex(ValueError,"placements_reviewed"):
            build.validate(self.c,self.e,self.cfg,True)

    def test_titles_are_legacy_safe_suffixes(self):
        for s in self.c["titles"]:
            self.assertTrue(s.startswith(", "))
            self.assertLessEqual(len(s.encode("ascii")),31)
        self.assertEqual(self.c["titles"][2],", Honorary Moo Order Member")

    def test_bad_ids_and_unsafe_values(self):
        self.cfg["ids"]["npc_base"]=2**31
        with self.assertRaises(ValueError): build.validate(self.c,self.e,self.cfg)
        with self.assertRaises(ValueError): build.sql(float("nan"))
        with self.assertRaises(ValueError): build.sql("bad\\value")
        self.assertEqual(build.sql("Wirt's"),"'Wirt''s'")
        self.assertIn("ABS(",build.condition({"x":12.3,"id":123}))

    def test_missing_encounter_and_branch(self):
        del self.e["king"]
        with self.assertRaisesRegex(ValueError,"Missing encounter"): build.validate(self.c,self.e,self.cfg)
        self.c["quests"][0]["requires"]=["A5.6"]
        with self.assertRaisesRegex(ValueError,"prerequisite"): build.validate(self.c,self.e,self.cfg)

    def test_gate_cannot_open_without_destination_guard(self):
        self.cfg["wymsidale"]["enabled"]=True
        with self.assertRaisesRegex(ValueError,"guard"): build.validate(self.c,self.e,self.cfg)

    def test_generated_sql_and_scripts(self):
        cfg=self.release_config()
        build.validate(self.c,self.e,cfg,True)
        rows,catalog=build.rows_for(self.c,self.e,cfg,True)
        self.assertEqual(sum(t=="spawn2" for t,r in rows),len(self.c["nodes"]))
        titles=[r for t,r in rows if t=="titles"]
        self.assertTrue(all(r["prefix"]=="" and r["title_set"]==r["id"] for r in titles))
        sql,remove,restore=build.make_sql(rows,"a"*64,cfg,True)
        self.assertIn("ROLLBACK; RESIGNAL",sql)
        self.assertIn("ID collision",sql)
        self.assertIn("player_titlesets",sql)
        self.assertNotIn("DELETE FROM "+build.ident("titles"),remove)
        self.assertNotIn("DELETE FROM "+build.ident("player_titlesets"),remove)
        self.assertIn("World rows still exist",restore)
        self.assertIn("$zonesn",build.WRAPPER)
        self.assertIn(r"\%itemcount",build.WRAPPER)

    def test_build_manifest_and_installer(self):
        with tempfile.TemporaryDirectory() as td:
            temp=Path(td)
            config=temp/"cfg.json"
            config.write_text(json.dumps(self.release_config()),encoding="utf-8")
            result=build.build(config,temp/"package",True)
            self.assertEqual(result["quests"],30)
            self.assertEqual(result["objectives"],128)
            self.assertEqual(result["static_spawns"],71)
            count=install_files.install(temp/"package",temp/"server")
            self.assertGreater(count,71)
            self.assertFalse((temp/"server").exists(),"dry run must not mutate server")
            self.assertEqual(install_files.install(temp/"package",temp/"server",True),count)
            self.assertEqual(install_files.install(temp/"package",temp/"server",True),0)
            runtime=temp/"server/quests/saw/runtime.pl"
            runtime.write_text("different",encoding="utf-8")
            with self.assertRaisesRegex(ValueError,"overwrite"):
                install_files.install(temp/"package",temp/"server",True)
            with self.assertRaisesRegex(ValueError,"new or empty"):
                build.build(config,temp/"package",True)

    def test_preview_has_no_spawns(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)/"preview"
            result=build.build(ROOT/"config/example.json",out)
            self.assertEqual(result["static_spawns"],0)
            with self.assertRaisesRegex(ValueError,"release candidate"):
                install_files.install(out,Path(td)/"server")

if __name__=="__main__": unittest.main()
