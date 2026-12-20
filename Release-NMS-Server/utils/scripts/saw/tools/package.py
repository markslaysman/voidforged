"""Create a developer ZIP with editable source, a disabled preview, and checksums."""
import argparse
import hashlib
import json
import tempfile
import zipfile
from pathlib import Path
from build import ROOT, build

def package(output):
    output=Path(output)
    if output.exists():
        raise ValueError("Refusing to replace an existing archive")
    output.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="saw-package-") as td:
        preview=Path(td)/"preview"
        manifest=build(ROOT/"config/example.json",preview)
        files={}
        for folder in ("content","config","docs","runtime","tools","tests"):
            for f in sorted((ROOT/folder).rglob("*")):
                if not f.is_file() or "__pycache__" in f.parts or f.suffix==".pyc" or f.name=="local.json":
                    continue
                files["stay-a-while/"+f.relative_to(ROOT).as_posix()]=f
        for name in ("README.md",".gitignore"):
            files["stay-a-while/"+name]=ROOT/name
        for f in sorted(preview.rglob("*")):
            if f.is_file():
                files["stay-a-while/preview/"+f.relative_to(preview).as_posix()]=f
        hashes={name:hashlib.sha256(f.read_bytes()).hexdigest() for name,f in files.items()}
        with zipfile.ZipFile(output,"x",zipfile.ZIP_DEFLATED) as z:
            for name,f in files.items(): z.write(f,name)
            z.writestr("stay-a-while/CHECKSUMS.json",json.dumps(hashes,indent=2)+"\n")
        with zipfile.ZipFile(output) as z:
            if z.testzip() is not None:
                raise ValueError("Archive CRC validation failed")
            for name,digest in hashes.items():
                if hashlib.sha256(z.read(name)).hexdigest()!=digest:
                    raise ValueError("Archive checksum mismatch: "+name)
    digest=hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix(output.suffix+".sha256").write_text(digest+"  "+output.name+"\n",encoding="ascii")
    return {"archive":str(output.resolve()),"files":len(files)+1,"bytes":output.stat().st_size,
            "sha256":digest,"mode":manifest["mode"]}

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--out",type=Path,required=True)
    a=p.parse_args()
    print(json.dumps(package(a.out),indent=2))
