from __future__ import annotations

import csv
import shutil
from collections import Counter, defaultdict
from pathlib import Path
from statistics import mean

repo_root = Path(__file__).resolve().parents[2]

source_trace = Path(
    "C:/dev/KV-replay-original/workloads/"
    "workload-rpYoutube-012908-withTimestamp-withSizes-1000.dat"
)

output_dir = repo_root / "workloads" / "real_trace"
output_dir.mkdir(parents=True, exist_ok=True)

replay_trace = output_dir / "youtube_1000_read.dat"
preload_trace = output_dir / "youtube_1000_preload.dat"
report_file = output_dir / "youtube_1000_analysis.csv"

events = []
sizes_by_key = defaultdict(list)
operations = Counter()

with source_trace.open(
    "r",
    encoding="utf-8",
    errors="replace",
) as source:
    for number, line in enumerate(source, start=1):
        columns = [
            value.strip()
            for value in line.strip().split(",")
        ]

        if len(columns) < 4:
            raise ValueError(
                f"Línea {number} incompleta: {line}"
            )

        operation = columns[0].upper()
        key = columns[1]
        timestamp = float(columns[2])
        size = int(float(columns[3]))

        events.append({
            "line": number,
            "operation": operation,
            "key": key,
            "timestamp": timestamp,
            "size": size,
        })

        operations[operation] += 1
        sizes_by_key[key].append(size)

timestamps = [
    event["timestamp"]
    for event in events
]

deltas = [
    current - previous
    for previous, current in zip(
        timestamps,
        timestamps[1:],
    )
]

monotonic_violations = sum(
    delta < 0
    for delta in deltas
)

zero_deltas = sum(
    delta == 0
    for delta in deltas
)

unique_keys = len(sizes_by_key)
repeated_events = len(events) - unique_keys

shutil.copyfile(
    source_trace,
    replay_trace,
)

with preload_trace.open(
    "w",
    encoding="utf-8",
    newline="",
) as target:
    for key in sorted(sizes_by_key):
        size = max(sizes_by_key[key])

        # Un INSERT por clave para preparar Valkey.
        target.write(
            f"INSERT,{key},0,{size}\n"
        )

with report_file.open(
    "w",
    encoding="utf-8",
    newline="",
) as target:
    fieldnames = [
        "metric",
        "value",
    ]

    writer = csv.DictWriter(
        target,
        fieldnames=fieldnames,
    )
    writer.writeheader()

    metrics = {
        "events": len(events),
        "unique_keys": unique_keys,
        "repeated_events": repeated_events,
        "read_operations": operations["READ"],
        "timestamp_min": min(timestamps),
        "timestamp_max": max(timestamps),
        "timestamp_span_seconds": (
            max(timestamps) - min(timestamps)
        ),
        "mean_interarrival_seconds": (
            mean(deltas) if deltas else 0
        ),
        "minimum_interarrival_seconds": (
            min(deltas) if deltas else 0
        ),
        "maximum_interarrival_seconds": (
            max(deltas) if deltas else 0
        ),
        "monotonic_violations": monotonic_violations,
        "zero_deltas": zero_deltas,
        "zero_size_events": sum(
            event["size"] == 0
            for event in events
        ),
        "minimum_size": min(
            event["size"]
            for event in events
        ),
        "maximum_size": max(
            event["size"]
            for event in events
        ),
        "maximum_key_length": max(
            len(event["key"])
            for event in events
        ),
    }

    for metric, value in metrics.items():
        writer.writerow({
            "metric": metric,
            "value": value,
        })

print("=== TRAZA REAL ===")
print(f"Eventos: {len(events)}")
print(f"Claves únicas: {unique_keys}")
print(f"Eventos repetidos: {repeated_events}")
print(f"Operaciones: {dict(operations)}")
print(
    "Duración original: "
    f"{max(timestamps) - min(timestamps):.3f} segundos"
)
print(
    f"Violaciones temporales: {monotonic_violations}"
)
print(f"Timestamps repetidos: {zero_deltas}")
print(
    "Eventos con tamaño cero: "
    f"{sum(event['size'] == 0 for event in events)}"
)
print(
    "Longitud máxima de clave: "
    f"{max(len(event['key']) for event in events)}"
)

print(f"\nReplay: {replay_trace}")
print(f"Preload: {preload_trace}")
print(f"Reporte: {report_file}")
