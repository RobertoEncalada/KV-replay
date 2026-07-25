#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import itertools
import math
import random
import re
import statistics
from collections import Counter
from dataclasses import dataclass
from pathlib import Path


TECHNICAL_ERRORS = (
    "BUILD FAILURE",
    "ClassNotFoundException",
    "Connection refused",
    "JedisConnectionException",
    "Could not get a resource from the pool",
    "NoClassDefFoundError",
)

OPERATIONS = (
    "READ",
    "UPDATE",
    "INSERT",
    "SCAN",
    "READ-MODIFY-WRITE",
    "DELETE",
)


@dataclass
class Run:
    path: Path
    throughput: float
    runtime_ms: float
    total: int
    operations: Counter[str]
    status: Counter[str]
    dbsize: int | None
    indexed_keys: int | None
    used_memory: int | None


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("experiment", type=Path)
    parser.add_argument(
        "--out",
        type=Path,
        default=None,
    )
    return parser.parse_args()


def metric(text: str, pattern: str) -> str | None:
    match = re.search(pattern, text, re.MULTILINE)
    return match.group(1) if match else None


def normalize_status(value: str) -> str:
    value = value.strip().upper()

    if value in {"0", "OK"}:
        return "OK"

    return "ERROR"


def parse_run(path: Path) -> Run:
    text = path.read_text(
        encoding="utf-8",
        errors="replace",
    )

    for error in TECHNICAL_ERRORS:
        if error in text:
            raise ValueError(
                f"{path}: fallo técnico detectado: {error}"
            )

    throughput_value = metric(
        text,
        r"^\[HARNESS\],\s*CalculatedThroughput\(ops/sec\),\s*([0-9.]+)",
    )

    runtime_value = metric(
        text,
        r"^\[OVERALL\],\s*RunTime\(ms\),\s*([0-9.]+)",
    )

    total_value = metric(
        text,
        r"^\[HARNESS\],\s*TotalOperations,\s*(\d+)",
    )

    if throughput_value is None:
        raise ValueError(f"{path}: falta throughput")

    if runtime_value is None:
        raise ValueError(f"{path}: falta runtime")

    if total_value is None:
        raise ValueError(f"{path}: falta total de operaciones")

    operations: Counter[str] = Counter()

    for operation in OPERATIONS:
        value = metric(
            text,
            rf"^\[HARNESS\],\s*{re.escape(operation)}Operations,\s*(\d+)",
        )

        if value is not None:
            operations[operation] = int(value)

    status: Counter[str] = Counter()

    pattern = re.compile(
        r"^\[([A-Z-]+)\],\s*Return=([^,]+),\s*(\d+)",
        re.MULTILINE,
    )

    for operation, raw_status, count in pattern.findall(text):
        operation = operation.removesuffix("-FAILED")

        if operation not in OPERATIONS:
            continue

        normalized = normalize_status(raw_status)
        status[f"{operation}:{normalized}"] += int(count)

    failed_pattern = re.compile(
        r"^\[([A-Z-]+)-FAILED\],\s*Operations,\s*(\d+)",
        re.MULTILINE,
    )

    for operation, count in failed_pattern.findall(text):
        key = f"{operation}:ERROR"

        if status[key] == 0:
            status[key] = int(count)

    def optional_integer(label: str) -> int | None:
        value = metric(
            text,
            rf"^\[VALKEY\],\s*{re.escape(label)},\s*(\d+)",
        )
        return int(value) if value is not None else None

    return Run(
        path=path,
        throughput=float(throughput_value),
        runtime_ms=float(runtime_value),
        total=int(total_value),
        operations=operations,
        status=status,
        dbsize=optional_integer("DBSize"),
        indexed_keys=optional_integer("IndexedKeys"),
        used_memory=optional_integer("UsedMemory(bytes)"),
    )


def exact_sign_flip_pvalue(differences: list[float]) -> float:
    observed = abs(statistics.mean(differences))
    count = 0
    extreme = 0

    for signs in itertools.product((-1.0, 1.0), repeat=len(differences)):
        value = abs(
            statistics.mean(
                sign * difference
                for sign, difference in zip(signs, differences)
            )
        )

        count += 1

        if value >= observed - 1e-12:
            extreme += 1

    return extreme / count


def bootstrap_ci(
    values: list[float],
    samples: int = 20000,
    seed: int = 20260721,
) -> tuple[float, float]:
    random.seed(seed)

    estimates = []

    for _ in range(samples):
        sample = [
            random.choice(values)
            for _ in range(len(values))
        ]
        estimates.append(statistics.mean(sample))

    estimates.sort()

    lower_index = int(0.025 * (samples - 1))
    upper_index = int(0.975 * (samples - 1))

    return (
        estimates[lower_index],
        estimates[upper_index],
    )


def cv(values: list[float]) -> float:
    mean_value = statistics.mean(values)

    if mean_value == 0 or len(values) < 2:
        return 0.0

    return statistics.stdev(values) / mean_value * 100.0


def counter_text(counter: Counter[str]) -> str:
    return ", ".join(
        f"{key}={counter[key]}"
        for key in sorted(counter)
    )


def main() -> None:
    args = parse_args()
    root = args.experiment.resolve()

    original_files = sorted(
        (root / "original").glob("run_*.txt")
    )

    ported_files = sorted(
        (root / "ported").glob("run_*.txt")
    )

    if not original_files or not ported_files:
        raise SystemExit(
            "No se encontraron logs en original/ y ported/."
        )

    if len(original_files) != len(ported_files):
        raise SystemExit(
            "La cantidad de corridas originales y portadas no coincide."
        )

    original_runs = [parse_run(path) for path in original_files]
    ported_runs = [parse_run(path) for path in ported_files]

    pairs = len(original_runs)

    original_values = [
        run.throughput
        for run in original_runs
    ]

    ported_values = [
        run.throughput
        for run in ported_runs
    ]

    paired_percentages = [
        (ported.throughput / original.throughput - 1.0) * 100.0
        for original, ported in zip(original_runs, ported_runs)
    ]

    ratio_of_means = (
        statistics.mean(ported_values)
        / statistics.mean(original_values)
    )

    pvalue = exact_sign_flip_pvalue(paired_percentages)

    ci_low, ci_high = bootstrap_ci(paired_percentages)

    same_operations = all(
        original.operations == ported.operations
        for original, ported in zip(original_runs, ported_runs)
    )

    same_status = all(
        original.status == ported.status
        for original, ported in zip(original_runs, ported_runs)
    )

    all_totals_valid = all(
        run.total == 1_000_000
        for run in original_runs + ported_runs
    )

    order_file = root / "metadata" / "order.csv"
    order_by_pair: dict[int, tuple[str, str]] = {}

    if order_file.exists():
        with order_file.open(
            newline="",
            encoding="utf-8",
        ) as file:
            reader = csv.DictReader(file)

            for row in reader:
                order_by_pair[int(row["pair"])] = (
                    row["first"],
                    row["second"],
                )

    original_first = []
    ported_first = []

    for index, percentage in enumerate(
        paired_percentages,
        start=1,
    ):
        order = order_by_pair.get(index)

        if order is None:
            continue

        if order[0] == "original":
            original_first.append(percentage)
        else:
            ported_first.append(percentage)

    if ci_high < 0 and pvalue < 0.05:
        conclusion = (
            "La nueva prueba aporta evidencia estadística de que "
            "el port tiene menor throughput que la versión original "
            "bajo esta configuración."
        )
    elif ci_low > 0 and pvalue < 0.05:
        conclusion = (
            "La nueva prueba aporta evidencia estadística de que "
            "el port tiene mayor throughput que la versión original."
        )
    else:
        conclusion = (
            "La nueva prueba no aporta evidencia estadística "
            "suficiente para afirmar una diferencia de throughput."
        )

    lines = [
        "# Prueba pareada de ReplayWorkload con Valkey",
        "",
        "Configuración:",
        "",
        f"- Pares completos: {pairs}.",
        "- 1 000 000 de operaciones por corrida.",
        "- Un hilo.",
        "- Valkey vacío antes de cada corrida.",
        "- Orden contrabalanceado entre original y port.",
        "",
        "## Resultados por par",
        "",
        "| Par | Original | Port | Port/original | Diferencia | Orden |",
        "|---:|---:|---:|---:|---:|---|",
    ]

    for index, (
        original,
        ported,
        difference,
    ) in enumerate(
        zip(
            original_runs,
            ported_runs,
            paired_percentages,
        ),
        start=1,
    ):
        order = order_by_pair.get(index, ("N/D", "N/D"))

        lines.append(
            f"| {index} "
            f"| {original.throughput:.2f} "
            f"| {ported.throughput:.2f} "
            f"| {ported.throughput / original.throughput:.3f} "
            f"| {difference:+.2f}% "
            f"| {order[0]} → {order[1]} |"
        )

    lines.extend(
        [
            "",
            "## Resumen",
            "",
            f"- Promedio original: "
            f"`{statistics.mean(original_values):.2f} ops/s`.",
            f"- Promedio port: "
            f"`{statistics.mean(ported_values):.2f} ops/s`.",
            f"- Ratio de promedios: `{ratio_of_means:.3f}`.",
            f"- Diferencia pareada promedio: "
            f"`{statistics.mean(paired_percentages):+.2f}%`.",
            f"- Mediana de diferencias: "
            f"`{statistics.median(paired_percentages):+.2f}%`.",
            f"- IC bootstrap del 95%: "
            f"`[{ci_low:+.2f}%, {ci_high:+.2f}%]`.",
            f"- Valor p exacto por permutación pareada: "
            f"`{pvalue:.4f}`.",
            "",
            "## Estabilidad",
            "",
            f"- CV original: `{cv(original_values):.2f}%`.",
            f"- CV port: `{cv(ported_values):.2f}%`.",
        ]
    )

    if original_first:
        lines.append(
            f"- Diferencia promedio cuando original fue primero: "
            f"`{statistics.mean(original_first):+.2f}%`."
        )

    if ported_first:
        lines.append(
            f"- Diferencia promedio cuando port fue primero: "
            f"`{statistics.mean(ported_first):+.2f}%`."
        )

    lines.extend(
        [
            "",
            "## Equivalencia funcional",
            "",
            f"- Todas las corridas tienen 1 000 000 de operaciones: "
            f"`{'sí' if all_totals_valid else 'no'}`.",
            f"- Misma distribución por par: "
            f"`{'sí' if same_operations else 'no'}`.",
            f"- Mismos estados funcionales por par: "
            f"`{'sí' if same_status else 'no'}`.",
            "",
            f"- Distribución observada: "
            f"{counter_text(original_runs[0].operations)}.",
            f"- Estados observados: "
            f"{counter_text(original_runs[0].status)}.",
            "",
            "## Conclusión",
            "",
            conclusion,
            "",
            "Esta conclusión corresponde exclusivamente a la "
            "configuración evaluada: ReplayWorkload, Valkey, un hilo "
            "y la traza utilizada.",
            "",
        ]
    )

    output = (
        args.out
        if args.out is not None
        else root / "summary_paired_valkey_1m.md"
    )

    output.write_text(
        "\n".join(lines),
        encoding="utf-8",
    )

    print(f"Resumen generado: {output}")


if __name__ == "__main__":
    main()
