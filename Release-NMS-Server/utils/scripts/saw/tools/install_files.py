"""Copy verified package quest files into a stopped staging server; never runs SQL."""
import argparse
import hashlib
import json
import os
from pathlib import Path

def install(package, server, apply=False):
    package, server = Path(package).resolve(), Path(server).resolve()
    manifest=json.loads((package/"manifest.json").read_text(encoding="utf-8"))
    if manifest["mode"] != "release-candidate":
        raise ValueError("Only a configured release candidate can be installed")
    pending=[]
    for name,digest in manifest["files"].items():
        relative=Path(name)
        source=(package/relative).resolve()
        if not source.is_relative_to(package):
            raise ValueError("Manifest path escapes package")
        if hashlib.sha256(source.read_bytes()).hexdigest()!=digest:
            raise ValueError("Checksum mismatch: "+name)
        if relative.parts[0] != "quests":
            continue
        destination=(server/relative).resolve()
        if not destination.is_relative_to(server):
            raise ValueError("Destination escapes server root")
        if destination.exists():
            if destination.read_bytes()!=source.read_bytes():
                raise ValueError("Refusing to overwrite existing file: "+str(destination))
        else:
            pending.append((source,destination))
    if apply:
        for source,destination in pending:
            destination.parent.mkdir(parents=True,exist_ok=True)
            # Exclusive creation also protects against a race after preflight.
            with destination.open("xb") as out:
                out.write(source.read_bytes())
    return len(pending)

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--package",required=True,type=Path)
    p.add_argument("--server-root",required=True,type=Path)
    p.add_argument("--apply",action="store_true")
    a=p.parse_args()
    print(f"{install(a.package,a.server_root,a.apply)} files {'installed' if a.apply else 'ready; dry run only'}")
