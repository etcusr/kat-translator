"""Bound a functional experiment including model load; never use its wall clock as benchmark."""
import argparse,datetime,json,os,signal,subprocess,time,hashlib
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument("--out",type=Path,required=True)
p.add_argument("--timeout-seconds",type=float,required=True)
p.add_argument("command",nargs=argparse.REMAINDER)
a=p.parse_args()
cmd=a.command[1:] if a.command and a.command[0]=="--" else a.command
assert cmd and 0<a.timeout_seconds<=3600
assert subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max"
a.out.mkdir(parents=True,exist_ok=False)
rec={"schema":"kat.functional.outer-guard.v1","host_id":"m1-max","argv":cmd,"cwd":os.getcwd(),
 "started":datetime.datetime.now().astimezone().isoformat(),"timeout_seconds":a.timeout_seconds,
 "scope":"Whole functional experiment including native model load; only owned process group is terminated on timeout; no speed claim from supervisor wall time.",
 "helper_sha256":hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),"status":"starting"}
def save(): (a.out/"receipt.json").write_text(json.dumps(rec,indent=2)+"\n")
save()
start=time.monotonic()
with (a.out/"process.log").open("x") as log:
 proc=subprocess.Popen(cmd,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
 rec.update(status="running",pid=proc.pid);save()
 try:
  code=proc.wait(timeout=a.timeout_seconds)
  rec.update(status="completed" if code==0 else "failed",exit_code=code)
 except subprocess.TimeoutExpired:
  rec.update(status="timed_out",timeout_at=datetime.datetime.now().astimezone().isoformat());save()
  os.killpg(proc.pid,signal.SIGTERM)
  try: proc.wait(timeout=10)
  except subprocess.TimeoutExpired:
   os.killpg(proc.pid,signal.SIGKILL);proc.wait()
  rec["exit_code"]=proc.returncode
rec.update(finished=datetime.datetime.now().astimezone().isoformat(),elapsed_seconds=time.monotonic()-start)
save()
print(json.dumps({k:rec[k] for k in ("status","exit_code","elapsed_seconds")}),flush=True)
raise SystemExit(0 if rec["status"]=="completed" else 1)
