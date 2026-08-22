import argparse
import csv
import math
import statistics


parser = argparse.ArgumentParser()
parser.add_argument("summary")
args = parser.parse_args()


with open(args.summary, newline="", encoding="utf-8") as f:
    rows = list(csv.DictReader(f))


original = {
    int(row["repetition"]): row
    for row in rows
    if row["version"] == "original"
}

port = {
    int(row["repetition"]): row
    for row in rows
    if row["version"] == "port"
}


pairs = sorted(set(original) & set(port))

if not pairs:
    raise SystemExit("ERROR: no hay pares original-port")


if len(original) != len(port):
    raise SystemExit(
        "ERROR: número distinto de corridas "
        f"original={len(original)}, port={len(port)}"
    )


# t crítico bilateral 95 %.
# Para n=30, df=29 -> 2.04523.
T_CRITICAL = {
    5: 2.77645,
    10: 2.26216,
    20: 2.09302,
    30: 2.04523,
    50: 2.00958,
}

t_value = T_CRITICAL.get(len(pairs), 1.96)


metrics = [
    ("runtime_ms", "Runtime"),
    ("throughput_ops_sec", "Throughput"),
    ("timing_mean_ms", "Timing mean error"),
    ("timing_median_ms", "Timing median error"),
    ("timing_p90_ms", "Timing P90"),
    ("timing_p95_ms", "Timing P95"),
    ("interarrival_mean_ms", "Interarrival mean"),
    (
        "interarrival_error_mean_ms",
        "Interarrival MAE"
    ),
    (
        "interarrival_error_median_ms",
        "Interarrival median error"
    ),
    (
        "interarrival_error_p90_ms",
        "Interarrival P90 error"
    ),
    ("final_drift_ms", "Final drift"),
]


print("==============================================")
print("FORMAL TIMING ACCURACY SUMMARY")
print("==============================================")
print(f"Paired repetitions: {len(pairs)}")
print()


for key, label in metrics:

    original_values = [
        float(original[rep][key])
        for rep in pairs
    ]

    port_values = [
        float(port[rep][key])
        for rep in pairs
    ]

    differences = [
        port_values[i] - original_values[i]
        for i in range(len(pairs))
    ]


    original_mean = statistics.mean(original_values)
    port_mean = statistics.mean(port_values)

    original_sd = (
        statistics.stdev(original_values)
        if len(original_values) > 1
        else 0
    )

    port_sd = (
        statistics.stdev(port_values)
        if len(port_values) > 1
        else 0
    )

    diff_mean = statistics.mean(differences)

    diff_sd = (
        statistics.stdev(differences)
        if len(differences) > 1
        else 0
    )

    se = diff_sd / math.sqrt(len(differences))

    ci_low = diff_mean - t_value * se
    ci_high = diff_mean + t_value * se


    print(label)

    print(
        f"  original: "
        f"mean={original_mean:.6f}  "
        f"sd={original_sd:.6f}"
    )

    print(
        f"  port:     "
        f"mean={port_mean:.6f}  "
        f"sd={port_sd:.6f}"
    )

    print(
        f"  paired port-original: "
        f"{diff_mean:+.6f}"
    )

    print(
        f"  95% CI difference: "
        f"[{ci_low:+.6f}, {ci_high:+.6f}]"
    )

    print()


relative_throughput = [
    (
        float(port[rep]["throughput_ops_sec"])
        / float(original[rep]["throughput_ops_sec"])
        - 1
    ) * 100
    for rep in pairs
]


print("Throughput relative difference")

print(
    f"  mean={statistics.mean(relative_throughput):+.4f}%"
)

print(
    f"  median={statistics.median(relative_throughput):+.4f}%"
)

print(
    f"  min={min(relative_throughput):+.4f}%"
)

print(
    f"  max={max(relative_throughput):+.4f}%"
)
