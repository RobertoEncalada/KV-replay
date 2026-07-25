#!/usr/bin/env python3
from pathlib import Path

COMMON = """recordcount=1000000
operationcount=1000000
fieldcount=10
fieldlength=100
readallfields=true
writeallfields=true
requestdistribution=zipfian
basicdb.verbose=false
"""

WORKLOADS = {
    "workloada": """readproportion=0.5
updateproportion=0.5
scanproportion=0
insertproportion=0
""",
    "workloadb": """readproportion=0.95
updateproportion=0.05
scanproportion=0
insertproportion=0
""",
    "workloadc": """readproportion=1
updateproportion=0
scanproportion=0
insertproportion=0
""",
}

VERSIONS = {
    "original": "com.yahoo.ycsb.workloads.CoreWorkload",
    "ported": "site.ycsb.workloads.CoreWorkload",
}

def main():
    base = Path("experiments/core_throughput/workloads")

    for version, workload_class in VERSIONS.items():
        out_dir = base / version
        out_dir.mkdir(parents=True, exist_ok=True)

        for name, props in WORKLOADS.items():
            content = f"workload={workload_class}\n" + COMMON + props
            (out_dir / name).write_text(content, encoding="utf-8")
            print(f"created {out_dir / name}")

if __name__ == "__main__":
    main()
