#!/usr/bin/env python3

from __future__ import annotations

import csv
import math
import statistics
import sys
from collections import defaultdict
from pathlib import Path


# t crítico bilateral 95 %, df = 9
# Tenemos 10 pares por factor.
T_CRIT_95_DF9 = 2.262157


def mean(values):
    return statistics.mean(values)


def sd(values):
    if len(values) < 2:
        return 0.0
    return statistics.stdev(values)


def paired_ci95(differences):
    n = len(differences)

    m = mean(differences)

    if n < 2:
        return m, m

    standard_error = (
        sd(differences)
        / math.sqrt(n)
    )

    margin = (
        T_CRIT_95_DF9
        * standard_error
    )

    return (
        m - margin,
        m + margin,
    )


def load_rows(path):
    with path.open(
        "r",
        encoding="utf-8",
        newline="",
    ) as file:
        return list(
            csv.DictReader(file)
        )


def f(row, key):
    return float(row[key])


def i(row, key):
    return int(row[key])


def main():
    if len(sys.argv) != 2:
        raise SystemExit(
            "Uso: analyze_saturation_paired.py "
            "<directorio_resultados>"
        )

    root = Path(sys.argv[1])

    source = root / "summary.csv"

    if not source.exists():
        raise FileNotFoundError(source)

    rows = load_rows(source)

    print(
        f"rows={len(rows)}"
    )

    invalid = [
        row
        for row in rows
        if i(row, "valid") != 1
    ]

    print(
        f"invalid_runs={len(invalid)}"
    )

    if invalid:
        raise RuntimeError(
            "Hay ejecuciones inválidas."
        )

    factors = sorted(
        {
            f(row, "factor")
            for row in rows
        },
        reverse=True,
    )

    versions = [
        "original_pollfix",
        "port",
    ]

    groups = defaultdict(list)

    for row in rows:
        groups[
            (
                f(row, "factor"),
                row["version"],
            )
        ].append(row)

    #
    # 1. Aggregate summary
    #
    aggregate_path = (
        root
        / "aggregate_summary.csv"
    )

    aggregate_fields = [
        "factor",
        "version",
        "runs",
        "offered_ops_s",
        "achieved_mean_ops_s",
        "achieved_sd_ops_s",
        "runtime_mean_ms",
        "runtime_sd_ms",
        "schedule_ratio_mean",
        "schedule_ratio_sd",
        "throughput_ratio_mean",
        "throughput_ratio_sd",
        "average_latency_mean_us",
        "average_latency_sd_us",
    ]

    with aggregate_path.open(
        "w",
        encoding="utf-8",
        newline="",
    ) as file:

        writer = csv.DictWriter(
            file,
            fieldnames=aggregate_fields,
        )

        writer.writeheader()

        for factor in factors:
            for version in versions:

                group = groups[
                    (
                        factor,
                        version,
                    )
                ]

                achieved = [
                    f(r, "achieved_ops_s")
                    for r in group
                ]

                runtime = [
                    f(r, "runtime_ms")
                    for r in group
                ]

                schedule_ratio = [
                    f(r, "schedule_ratio")
                    for r in group
                ]

                throughput_ratio = [
                    f(r, "throughput_ratio")
                    for r in group
                ]

                latency = [
                    f(
                        r,
                        "average_latency_us",
                    )
                    for r in group
                ]

                writer.writerow({
                    "factor":
                        f"{factor:.8f}",
                    "version":
                        version,
                    "runs":
                        len(group),
                    "offered_ops_s":
                        f"{mean([
                            f(r, 'offered_ops_s')
                            for r in group
                        ]):.6f}",
                    "achieved_mean_ops_s":
                        f"{mean(achieved):.6f}",
                    "achieved_sd_ops_s":
                        f"{sd(achieved):.6f}",
                    "runtime_mean_ms":
                        f"{mean(runtime):.3f}",
                    "runtime_sd_ms":
                        f"{sd(runtime):.3f}",
                    "schedule_ratio_mean":
                        f"{mean(schedule_ratio):.6f}",
                    "schedule_ratio_sd":
                        f"{sd(schedule_ratio):.6f}",
                    "throughput_ratio_mean":
                        f"{mean(throughput_ratio):.6f}",
                    "throughput_ratio_sd":
                        f"{sd(throughput_ratio):.6f}",
                    "average_latency_mean_us":
                        f"{mean(latency):.3f}",
                    "average_latency_sd_us":
                        f"{sd(latency):.3f}",
                })

    #
    # 2. Paired comparison
    #
    paired_path = (
        root
        / "paired_summary.csv"
    )

    paired_fields = [
        "factor",
        "offered_ops_s",
        "original_throughput_mean",
        "port_throughput_mean",
        "throughput_diff_ops_s",
        "throughput_diff_pct",
        "throughput_diff_ci95_low",
        "throughput_diff_ci95_high",
        "original_runtime_mean_ms",
        "port_runtime_mean_ms",
        "runtime_diff_ms",
        "runtime_diff_pct",
        "runtime_diff_ci95_low",
        "runtime_diff_ci95_high",
        "original_throughput_ratio",
        "port_throughput_ratio",
    ]

    with paired_path.open(
        "w",
        encoding="utf-8",
        newline="",
    ) as file:

        writer = csv.DictWriter(
            file,
            fieldnames=paired_fields,
        )

        writer.writeheader()

        for factor in factors:

            original = {
                i(r, "repetition"): r
                for r in groups[
                    (
                        factor,
                        "original_pollfix",
                    )
                ]
            }

            port = {
                i(r, "repetition"): r
                for r in groups[
                    (
                        factor,
                        "port",
                    )
                ]
            }

            repetitions = sorted(
                set(original)
                & set(port)
            )

            if len(repetitions) != 10:
                raise RuntimeError(
                    f"Factor {factor}: "
                    f"{len(repetitions)} pares"
                )

            original_tp = [
                f(
                    original[rep],
                    "achieved_ops_s",
                )
                for rep in repetitions
            ]

            port_tp = [
                f(
                    port[rep],
                    "achieved_ops_s",
                )
                for rep in repetitions
            ]

            original_runtime = [
                f(
                    original[rep],
                    "runtime_ms",
                )
                for rep in repetitions
            ]

            port_runtime = [
                f(
                    port[rep],
                    "runtime_ms",
                )
                for rep in repetitions
            ]

            throughput_diff = [
                p - o
                for p, o in zip(
                    port_tp,
                    original_tp,
                )
            ]

            runtime_diff = [
                p - o
                for p, o in zip(
                    port_runtime,
                    original_runtime,
                )
            ]

            tp_diff_mean = mean(
                throughput_diff
            )

            runtime_diff_mean = mean(
                runtime_diff
            )

            tp_ci_low, tp_ci_high = (
                paired_ci95(
                    throughput_diff
                )
            )

            rt_ci_low, rt_ci_high = (
                paired_ci95(
                    runtime_diff
                )
            )

            orig_tp_mean = mean(
                original_tp
            )

            port_tp_mean = mean(
                port_tp
            )

            orig_rt_mean = mean(
                original_runtime
            )

            port_rt_mean = mean(
                port_runtime
            )

            original_ratio = mean([
                f(
                    original[rep],
                    "throughput_ratio",
                )
                for rep in repetitions
            ])

            port_ratio = mean([
                f(
                    port[rep],
                    "throughput_ratio",
                )
                for rep in repetitions
            ])

            offered = mean([
                f(
                    original[rep],
                    "offered_ops_s",
                )
                for rep in repetitions
            ])

            writer.writerow({
                "factor":
                    f"{factor:.8f}",
                "offered_ops_s":
                    f"{offered:.6f}",
                "original_throughput_mean":
                    f"{orig_tp_mean:.6f}",
                "port_throughput_mean":
                    f"{port_tp_mean:.6f}",
                "throughput_diff_ops_s":
                    f"{tp_diff_mean:.6f}",
                "throughput_diff_pct":
                    f"{(
                        tp_diff_mean
                        / orig_tp_mean
                        * 100
                    ):.4f}",
                "throughput_diff_ci95_low":
                    f"{tp_ci_low:.6f}",
                "throughput_diff_ci95_high":
                    f"{tp_ci_high:.6f}",
                "original_runtime_mean_ms":
                    f"{orig_rt_mean:.3f}",
                "port_runtime_mean_ms":
                    f"{port_rt_mean:.3f}",
                "runtime_diff_ms":
                    f"{runtime_diff_mean:.3f}",
                "runtime_diff_pct":
                    f"{(
                        runtime_diff_mean
                        / orig_rt_mean
                        * 100
                    ):.4f}",
                "runtime_diff_ci95_low":
                    f"{rt_ci_low:.3f}",
                "runtime_diff_ci95_high":
                    f"{rt_ci_high:.3f}",
                "original_throughput_ratio":
                    f"{original_ratio:.6f}",
                "port_throughput_ratio":
                    f"{port_ratio:.6f}",
            })

    print(
        f"aggregate={aggregate_path}"
    )

    print(
        f"paired={paired_path}"
    )


if __name__ == "__main__":
    main()
