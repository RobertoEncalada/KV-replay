#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import itertools
import math
import random
import re
import statistics
from pathlib import Path
from typing import Any


TECHNICAL_ERROR_PATTERN = re.compile(
    r"BUILD FAILURE|"
    r"ClassNotFoundException|"
    r"NoClassDefFoundError|"
    r"JedisConnectionException|"
    r"Connection refused|"
    r"No buffer space available|"
    r"OutOfMemoryError|"
    r"unable to create native thread|"
    r"pthread_create|"
    r"\bKilled\b",
    re.IGNORECASE,
)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Resume los experimentos confirmatorios de varios "
            "niveles de concurrencia."
        )
    )
    parser.add_argument(
        "group_root",
        type=Path,
        help="Directorio replay_valkey_1m_confirmatory_threads_*",
    )
    parser.add_argument(
        "--bootstrap-samples",
        type=int,
        default=20_000,
        help="Cantidad de remuestras bootstrap. Predeterminado: 20000.",
    )
    return parser.parse_args()


def normalize_path(path: str | Path) -> Path:
    raw = str(path).strip()

    match = re.match(r"^/([A-Za-z])/(.*)$", raw)
    if match:
        drive = match.group(1).upper()
        remainder = match.group(2)
        return Path(f"{drive}:/{remainder}")

    return Path(raw)


def mean(values: list[float]) -> float:
    return statistics.fmean(values)


def cv_percent(values: list[float]) -> float:
    if len(values) < 2:
        return 0.0

    value_mean = mean(values)

    if value_mean == 0:
        return math.nan

    return statistics.stdev(values) / value_mean * 100.0


def percentile(sorted_values: list[float], probability: float) -> float:
    if not sorted_values:
        return math.nan

    position = (len(sorted_values) - 1) * probability
    lower = math.floor(position)
    upper = math.ceil(position)

    if lower == upper:
        return sorted_values[lower]

    fraction = position - lower
    return (
        sorted_values[lower] * (1.0 - fraction)
        + sorted_values[upper] * fraction
    )


def bootstrap_ci(
    values: list[float],
    samples: int,
    seed: int,
) -> tuple[float, float]:
    if not values:
        return math.nan, math.nan

    rng = random.Random(seed)
    n = len(values)
    estimates: list[float] = []

    for _ in range(samples):
        resample = [values[rng.randrange(n)] for _ in range(n)]
        estimates.append(mean(resample))

    estimates.sort()

    return (
        percentile(estimates, 0.025),
        percentile(estimates, 0.975),
    )


def exact_sign_flip_pvalue(values: list[float]) -> float:
    if not values:
        return math.nan

    observed = abs(mean(values))
    extreme = 0
    total = 0

    for signs in itertools.product((-1.0, 1.0), repeat=len(values)):
        statistic = abs(
            mean([
                value * sign
                for value, sign in zip(values, signs)
            ])
        )

        if statistic >= observed - 1e-12:
            extreme += 1

        total += 1

    return extreme / total


def inspect_log(log_path: Path) -> tuple[bool, int]:
    if not log_path.is_file():
        return False, 1

    text = log_path.read_text(
        encoding="utf-8",
        errors="replace",
    )

    errors = len(TECHNICAL_ERROR_PATTERN.findall(text))
    return errors == 0, errors


def analyze_experiment(
    threads: int,
    pairs_expected: int,
    experiment_root: Path,
    bootstrap_samples: int,
) -> dict[str, Any]:
    runs_csv = experiment_root / "metadata" / "runs.csv"

    if not runs_csv.is_file():
        raise FileNotFoundError(f"No existe {runs_csv}")

    pairs: dict[int, dict[str, float]] = {}
    all_totals_valid = True
    technical_error_count = 0
    run_count = 0

    with runs_csv.open(
        "r",
        encoding="utf-8",
        newline="",
    ) as handle:
        reader = csv.DictReader(handle)

        for row in reader:
            run_count += 1

            pair = int(row["pair"])
            version = row["version"].strip()
            throughput = float(row["throughput"])
            total_operations = int(float(row["total_operations"]))

            if total_operations != 1_000_000:
                all_totals_valid = False

            log_path = normalize_path(row["log"])
            log_ok, error_count = inspect_log(log_path)
            technical_error_count += error_count

            if not log_ok:
                all_totals_valid = False

            pairs.setdefault(pair, {})[version] = throughput

    complete_pairs: list[tuple[float, float]] = []

    for pair in sorted(pairs):
        values = pairs[pair]

        if "original" in values and "ported" in values:
            complete_pairs.append((
                values["original"],
                values["ported"],
            ))

    if len(complete_pairs) != pairs_expected:
        raise ValueError(
            f"{threads} hilos: se esperaban {pairs_expected} pares "
            f"completos y se encontraron {len(complete_pairs)}."
        )

    original_values = [value[0] for value in complete_pairs]
    ported_values = [value[1] for value in complete_pairs]

    paired_percent_differences = [
        ((ported - original) / original) * 100.0
        for original, ported in complete_pairs
    ]

    original_mean = mean(original_values)
    ported_mean = mean(ported_values)

    ci_low, ci_high = bootstrap_ci(
        paired_percent_differences,
        bootstrap_samples,
        seed=42 + threads,
    )

    p_value = exact_sign_flip_pvalue(
        paired_percent_differences
    )

    return {
        "threads": threads,
        "pairs": len(complete_pairs),
        "runs": run_count,
        "original_mean": original_mean,
        "ported_mean": ported_mean,
        "ratio": ported_mean / original_mean,
        "difference_percent": (
            (ported_mean - original_mean)
            / original_mean
            * 100.0
        ),
        "paired_mean_percent": mean(
            paired_percent_differences
        ),
        "paired_median_percent": statistics.median(
            paired_percent_differences
        ),
        "ci_low": ci_low,
        "ci_high": ci_high,
        "p_value": p_value,
        "original_cv": cv_percent(original_values),
        "ported_cv": cv_percent(ported_values),
        "combined_mean": (
            original_mean + ported_mean
        ) / 2.0,
        "all_totals_valid": all_totals_valid,
        "technical_error_count": technical_error_count,
        "experiment_root": str(experiment_root),
    }


def main() -> None:
    args = parse_args()

    group_root = normalize_path(args.group_root)
    experiments_csv = (
        group_root / "metadata" / "experiments.csv"
    )

    if not experiments_csv.is_file():
        raise FileNotFoundError(
            f"No existe {experiments_csv}"
        )

    results: list[dict[str, Any]] = []

    with experiments_csv.open(
        "r",
        encoding="utf-8",
        newline="",
    ) as handle:
        reader = csv.DictReader(handle)

        for row in reader:
            threads = int(row["threads"])
            pairs = int(row["pairs"])
            experiment_root = normalize_path(
                row["experiment_root"]
            )

            results.append(
                analyze_experiment(
                    threads=threads,
                    pairs_expected=pairs,
                    experiment_root=experiment_root,
                    bootstrap_samples=args.bootstrap_samples,
                )
            )

    if not results:
        raise ValueError(
            "experiments.csv no contiene experimentos."
        )

    results.sort(key=lambda item: item["threads"])

    csv_output = (
        group_root / "confirmatory_threads_results.csv"
    )

    fieldnames = [
        "threads",
        "pairs",
        "runs",
        "original_mean",
        "ported_mean",
        "ratio",
        "difference_percent",
        "paired_mean_percent",
        "paired_median_percent",
        "ci_low",
        "ci_high",
        "p_value",
        "original_cv",
        "ported_cv",
        "combined_mean",
        "all_totals_valid",
        "technical_error_count",
        "experiment_root",
    ]

    with csv_output.open(
        "w",
        encoding="utf-8",
        newline="",
    ) as handle:
        writer = csv.DictWriter(
            handle,
            fieldnames=fieldnames,
        )
        writer.writeheader()
        writer.writerows(results)

    best = max(
        results,
        key=lambda item: item["combined_mean"],
    )

    markdown_output = (
        group_root / "summary_confirmatory_threads.md"
    )

    lines = [
        "# Prueba confirmatoria por niveles de concurrencia",
        "",
        (
            "Cada nivel utiliza corridas pareadas, orden "
            "contrabalanceado y reinicio de Valkey antes de "
            "cada medición."
        ),
        "",
        (
            "| Hilos | Pares | Original | Port | Port/original | "
            "Diferencia | Media pareada | Mediana pareada | "
            "IC bootstrap 95% | p exacto | CV original | "
            "CV port | 1M ops | Errores técnicos |"
        ),
        (
            "|---:|---:|---:|---:|---:|---:|---:|---:|"
            "---:|---:|---:|---:|:---:|---:|"
        ),
    ]

    for result in results:
        valid_text = (
            "sí"
            if result["all_totals_valid"]
            else "no"
        )

        lines.append(
            "| "
            f"{result['threads']} | "
            f"{result['pairs']} | "
            f"{result['original_mean']:.2f} | "
            f"{result['ported_mean']:.2f} | "
            f"{result['ratio']:.4f} | "
            f"{result['difference_percent']:+.2f}% | "
            f"{result['paired_mean_percent']:+.2f}% | "
            f"{result['paired_median_percent']:+.2f}% | "
            f"[{result['ci_low']:+.2f}%, "
            f"{result['ci_high']:+.2f}%] | "
            f"{result['p_value']:.4f} | "
            f"{result['original_cv']:.2f}% | "
            f"{result['ported_cv']:.2f}% | "
            f"{valid_text} | "
            f"{result['technical_error_count']} |"
        )

    lines.extend([
        "",
        "## Máximo observado",
        "",
        (
            f"- Nivel con mayor throughput combinado: "
            f"`{best['threads']} hilos`."
        ),
        (
            f"- Throughput combinado promedio: "
            f"`{best['combined_mean']:.2f} ops/s`."
        ),
        "",
        "## Criterio de interpretación",
        "",
        (
            "- Un valor p mayor o igual que 0.05 no proporciona "
            "evidencia estadística suficiente de una diferencia "
            "entre las versiones."
        ),
        (
            "- Un intervalo bootstrap que contiene 0% es "
            "compatible con ausencia de diferencia sistemática."
        ),
        (
            "- Todas las corridas utilizadas deben registrar "
            "exactamente 1000000 operaciones y cero errores "
            "técnicos."
        ),
        "",
        f"Resultados tabulares: `{csv_output.name}`.",
        "",
    ])

    markdown_output.write_text(
        "\n".join(lines),
        encoding="utf-8",
    )

    print(f"Resumen: {markdown_output}")
    print(f"CSV:     {csv_output}")


if __name__ == "__main__":
    main()
