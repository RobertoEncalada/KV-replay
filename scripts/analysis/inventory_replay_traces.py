from __future__ import annotations

import csv
from collections import Counter
from pathlib import Path
from statistics import mean

REPO_ROOT = Path(__file__).resolve().parents[2]

ROOTS = {
    "port": REPO_ROOT / "workloads",
    "original": Path(
        "C:/dev/KV-replay-original/workloads"
    ),
}

OPERATIONS = {
    "READ",
    "UPDATE",
    "INSERT",
    "SCAN",
    "RMW",
    "READMODIFYWRITE",
}

output = (
    REPO_ROOT
    / "results"
    / "trace_inventory"
    / "trace_inventory.csv"
)

output.parent.mkdir(
    parents=True,
    exist_ok=True,
)

rows = []

for source, root in ROOTS.items():
    if not root.exists():
        continue

    for path in root.rglob("*"):
        if not path.is_file():
            continue

        counters = Counter()
        timestamps = []
        sizes = []
        total_lines = 0
        malformed = 0

        try:
            with path.open(
                "r",
                encoding="utf-8",
                errors="replace",
            ) as trace:
                for line in trace:
                    line = line.strip()

                    if not line:
                        continue

                    total_lines += 1
                    columns = [
                        value.strip()
                        for value in line.split(",")
                    ]

                    operation = columns[0].upper()

                    if operation not in OPERATIONS:
                        malformed += 1
                        continue

                    if operation == "READMODIFYWRITE":
                        operation = "RMW"

                    counters[operation] += 1

                    if len(columns) >= 3:
                        try:
                            timestamps.append(
                                float(columns[2])
                            )
                        except ValueError:
                            pass

                    if len(columns) >= 4:
                        try:
                            sizes.append(
                                int(float(columns[3]))
                            )
                        except ValueError:
                            pass

        except OSError:
            continue

        valid_events = sum(counters.values())

        if valid_events == 0:
            continue

        rows.append({
            "source": source,
            "relative_path": str(
                path.relative_to(root)
            ),
            "bytes": path.stat().st_size,
            "total_lines": total_lines,
            "valid_events": valid_events,
            "malformed_lines": malformed,
            "read": counters["READ"],
            "update": counters["UPDATE"],
            "insert": counters["INSERT"],
            "scan": counters["SCAN"],
            "rmw": counters["RMW"],
            "timestamp_min": (
                min(timestamps) if timestamps else ""
            ),
            "timestamp_max": (
                max(timestamps) if timestamps else ""
            ),
            "timestamp_span": (
                max(timestamps) - min(timestamps)
                if timestamps else ""
            ),
            "size_min": min(sizes) if sizes else "",
            "size_max": max(sizes) if sizes else "",
            "size_mean": (
                f"{mean(sizes):.2f}" if sizes else ""
            ),
        })

rows.sort(
    key=lambda row: row["valid_events"],
    reverse=True,
)

fieldnames = list(rows[0].keys()) if rows else []

with output.open(
    "w",
    encoding="utf-8",
    newline="",
) as target:
    writer = csv.DictWriter(
        target,
        fieldnames=fieldnames,
    )
    writer.writeheader()
    writer.writerows(rows)

print(
    "source | eventos | R | U | I | S | RMW | archivo"
)

for row in rows[:25]:
    print(
        f"{row['source']:8} | "
        f"{row['valid_events']:7} | "
        f"{row['read']:5} | "
        f"{row['update']:5} | "
        f"{row['insert']:5} | "
        f"{row['scan']:5} | "
        f"{row['rmw']:5} | "
        f"{row['relative_path']}"
    )

print(f"\nInventario guardado en: {output}")
