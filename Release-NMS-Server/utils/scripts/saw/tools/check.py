"""Run package checks with an isolated generated fixture; never contacts a server."""
import argparse
import json
import subprocess
import tempfile
from pathlib import Path
from build import ROOT, build

def run(argv, cwd=ROOT):
    result=subprocess.run(argv,cwd=cwd,text=True,capture_output=True)
    if result.returncode:
        raise RuntimeError(" ".join(map(str,argv))+"\n"+result.stdout+"\n"+result.stderr)
    return result

if __name__=="__main__":
    import sys
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--perl",default="perl")
    p.add_argument("--report",type=Path)
    args=p.parse_args()
    report={"progress":"", "runtime":"", "python":"", "perl_syntax_files":0,
            "live_server_tested":False,"database_execution_tested":False}
    with tempfile.TemporaryDirectory(prefix="saw-check-") as td:
        out=Path(td)/"preview"
        build(ROOT/"config/example.json",out)
        for filename in ["tests/progress.t","tests/runtime.t"]:
            cmd=[args.perl,filename]
            if filename.endswith("runtime.t"):
                cmd.append(str(out/"quests/saw/data.json"))
            r=run(cmd)
            report["runtime" if "runtime" in filename else "progress"]=r.stdout.strip().splitlines()[-1]
        r=run([sys.executable,"-m","unittest","discover","-s","tests","-p","test_*.py","-v"])
        report["python"]=r.stderr.strip()
        files=[ROOT/"runtime/runtime.pl",ROOT/"runtime/lib/SAW/Progress.pm",*sorted((out/"quests/global").glob("*.pl"))]
        for file in files:
            run([args.perl,"-c",file.as_posix()])
        report["perl_syntax_files"]=len(files)
    value=json.dumps(report,indent=2)+"\n"
    if args.report:
        args.report.write_text(value,encoding="utf-8")
    print(value)
