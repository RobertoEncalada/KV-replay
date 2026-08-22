import argparse
import csv
import re
import statistics
from collections import Counter
from decimal import Decimal


parser = argparse.ArgumentParser()
parser.add_argument("--trace", required=True)
parser.add_argument("--monitor", required=True)
parser.add_argument("--ycsb", required=True)
parser.add_argument("--version", required=True)
parser.add_argument("--repetition", type=int, required=True)
args = parser.parse_args()


def percentile(values, p):
    ordered = sorted(values)
    index = round((len(ordered) - 1) * p / 100)
    return ordered[index]


# =========================================================
# Expected trace
# =========================================================

rows = []

with open(args.trace, newline="", encoding="utf-8") as f:
    for row in csv.reader(f):
        if row:
            rows.append(row)

expected_keys = [row[1] for row in rows]

expected_time = {
    row[1]: Decimal(row[2])
    for row in rows
}

expected_count = len(expected_keys)

if expected_count == 0:
    raise SystemExit("ERROR: trace vacía")


# =========================================================
# Valkey MONITOR
# =========================================================

pattern = re.compile(
    r'^([0-9]+\.[0-9]+).*"HMSET"\s+"[^"]*(scale-key-\d+)"'
)

events = []

with open(args.monitor, encoding="utf-8", errors="replace") as f:
    for line in f:
        match = pattern.search(line)

        if match:
            events.append(
                (
                    match.group(2),
                    Decimal(match.group(1)) * Decimal(1000)
                )
            )


if len(events) != expected_count:
    raise SystemExit(
        f"ERROR: se esperaban {expected_count} HMSET "
        f"pero se encontraron {len(events)}"
    )


counts = Counter(key for key, _ in events)

duplicates = [
    key
    for key, count in counts.items()
    if count != 1
]

if duplicates:
    raise SystemExit(
        f"ERROR: claves duplicadas: {duplicates[:10]}"
    )


observed_keys = [key for key, _ in events]

if observed_keys != expected_keys:
    for i, (expected, observed) in enumerate(
        zip(expected_keys, observed_keys)
    ):
        if expected != observed:
            raise SystemExit(
                "ERROR: orden de operaciones diferente "
                f"en posición {i}: "
                f"expected={expected}, observed={observed}"
            )

    raise SystemExit(
        "ERROR: secuencia observada no coincide con la traza"
    )


observed_time = dict(events)


# =========================================================
# YCSB output
# =========================================================

runtime_ms = None
throughput = None
insert_operations = None
returns = []


runtime_re = re.compile(
    r'^\[OVERALL\], RunTime\(ms\), ([0-9.]+)'
)

throughput_re = re.compile(
    r'^\[OVERALL\], Throughput\(ops/sec\), ([0-9.]+)'
)

operations_re = re.compile(
    r'^\[INSERT\], Operations, ([0-9]+)'
)

return_re = re.compile(
    r'^\[INSERT\], Return=([^,]+), ([0-9]+)'
)


with open(args.ycsb, encoding="utf-8", errors="replace") as f:
    for line in f:

        match = runtime_re.search(line)
        if match:
            runtime_ms = float(match.group(1))

        match = throughput_re.search(line)
        if match:
            throughput = float(match.group(1))

        match = operations_re.search(line)
        if match:
            insert_operations = int(match.group(1))

        match = return_re.search(line)
        if match:
            returns.append(
                (match.group(1), int(match.group(2)))
            )


if runtime_ms is None:
    raise SystemExit("ERROR: no se encontró RunTime(ms)")

if throughput is None:
    raise SystemExit("ERROR: no se encontró Throughput")

if insert_operations != expected_count:
    raise SystemExit(
        f"ERROR: INSERT Operations={insert_operations}, "
        f"expected={expected_count}"
    )

if len(returns) != 1 or returns[0][1] != expected_count:
    raise SystemExit(
        f"ERROR: resultados INSERT inesperados: {returns}"
    )


# =========================================================
# Timing accuracy
# =========================================================

expected_zero = expected_time[expected_keys[0]]
observed_zero = observed_time[expected_keys[0]]


signed_errors = []

for key in expected_keys:

    expected_relative = (
        expected_time[key]
        - expected_zero
    )

    observed_relative = (
        observed_time[key]
        - observed_zero
    )

    signed_errors.append(
        float(observed_relative - expected_relative)
    )


timing_errors = [
    abs(value)
    for value in signed_errors
]


observed_interarrivals = [
    float(
        observed_time[expected_keys[i]]
        - observed_time[expected_keys[i - 1]]
    )
    for i in range(1, len(expected_keys))
]


expected_interarrivals = [
    float(
        expected_time[expected_keys[i]]
        - expected_time[expected_keys[i - 1]]
    )
    for i in range(1, len(expected_keys))
]


interarrival_errors = [
    abs(
        observed_interarrivals[i]
        - expected_interarrivals[i]
    )
    for i in range(len(observed_interarrivals))
]


result = {
    "version": args.version,
    "repetition": args.repetition,
    "events": expected_count,

    "runtime_ms": runtime_ms,
    "throughput_ops_sec": throughput,

    "timing_mean_ms":
        statistics.mean(timing_errors),

    "timing_median_ms":
        statistics.median(timing_errors),

    "timing_p90_ms":
        percentile(timing_errors, 90),

    "timing_p95_ms":
        percentile(timing_errors, 95),

    "timing_max_ms":
        max(timing_errors),

    "interarrival_mean_ms":
        statistics.mean(observed_interarrivals),

    "interarrival_error_mean_ms":
        statistics.mean(interarrival_errors),

    "interarrival_error_median_ms":
        statistics.median(interarrival_errors),

    "interarrival_error_p90_ms":
        percentile(interarrival_errors, 90),

    "within_1ms":
        sum(x <= 1 for x in timing_errors),

    "within_2ms":
        sum(x <= 2 for x in timing_errors),

    "within_5ms":
        sum(x <= 5 for x in timing_errors),

    "within_10ms":
        sum(x <= 10 for x in timing_errors),

    "final_drift_ms":
        signed_errors[-1],
}


print(",".join(result.keys()))
print(",".join(str(result[key]) for key in result))
