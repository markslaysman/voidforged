"""Import reviewed placement CSV values; never enables a package automatically."""
import argparse
import csv
import json
import math
from pathlib import Path
from build import ROOT, read

def configure(config, placements):
    cfg=read(config)
    nodes=read(ROOT/"content/campaign.json")["nodes"]
    result={}
    with open(placements,newline="",encoding="utf-8-sig") as f:
        for row in csv.DictReader(f):
            key=row["node"]
            if key not in nodes or key in result:
                raise ValueError("Unknown or duplicate node: "+key)
            site=nodes[key]["site"]
            if row["zone"] != cfg["sites"][site]["zone"]:
                raise ValueError("CSV zone disagrees with configured site: "+key)
            point={k:float(row[k]) for k in ("x","y","z","heading")}
            if not all(math.isfinite(v) for v in point.values()) or not 0 <= point["heading"] < 512:
                raise ValueError("Invalid coordinates or heading for "+key)
            result[key]=point
    if set(result) != set(nodes):
        raise ValueError("Placement CSV must include every node")
    cfg["node_overrides"]=result
    # No automatic assertion that positions have actually been reviewed.
    Path(config).write_text(json.dumps(cfg,indent=2)+"\n",encoding="utf-8")

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--config",required=True,type=Path)
    p.add_argument("--placements",required=True,type=Path)
    a=p.parse_args()
    configure(a.config,a.placements)
