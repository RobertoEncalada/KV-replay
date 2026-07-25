#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import re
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
    total_operations: int
    operations: Counter[str]
    statuses: Counter[str]
    read_average_us: float | None
    read_p95_us: float | None
    read_p99_us: float | None
    update_average_us: float | None
    update_p95_us: float | None
    update_p99_us: float | None
    insert_average_us: float | None
    insert_p95_us: float | None
    insert_p99_us: float | None


def arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("experiment", type=Path)
    return parser.parse_args()


def metric(text: str, pattern: str) -> str | None:
    match = re.search(pattern, text, re.MULTILINE)
    return match.group(1) if match else None


def latency_us(
    text: str,
    operation: str,
    metric_name: str,
) -> float | None:
    match = re.search(
        rf"^\[{re.escape(operation)}\],\s*"
        rf"{re.escape(metric_name)}Latency\((us|ms)\),\s*([0-9.]+)",
        text,
        re.MULTILINE,
    )

    if not match:
        return None

    unit = match.group(1)
    value = float(match.group(2))

    return value * 1000.0 if unit == "ms" else value


def normalize_status(raw: str) -> str:
    value = raw.strip().upper()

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
        r"^\[HARNESS\],\s*"
        r"CalculatedThroughput\(ops/sec\),\s*([0-9.]+)",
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
        raise ValueError(f"{path}: falta TotalOperations")

    operations: Counter[str] = Counter()

    for operation in OPERATIONS:
        value = metric(
            text,
            rf"^\[HARNESS\],\s*"
            rf"{re.escape(operation)}Operations,\s*(\d+)",
        )

        if value is not None:
            operations[operation] = int(value)

    statuses: Counter[str] = Counter()

    return_pattern = re.compile(
        r"^\[([A-Z-]+)\],\s*Return=([^,]+),\s*(\d+)",
        re.MULTILINE,
    )

    for operation, raw_status, count in return_pattern.findall(text):
        base_operation = operation.removesuffix("-FAILED")

        if base_operation not in OPERATIONS:
            continue

        normalized = normalize_status(raw_status)
        statuses[f"{base_operation}:{normalized}"] += int(count)

    failed_pattern = re.compile(
        r"^\[([A-Z-]+)-FAILED\],\s*Operations,\s*(\d+)",
        re.MULTILINE,
    )

    for operation, count in failed_pattern.findall(text):
        key = f"{operation}:ERROR"

        if statuses[key] == 0:
            statuses[key] = int(count)

    return Run(
        path=path,
        throughput=float(throughput_value),
        runtime_ms=float(runtime_value),
        total_operations=int(total_value),
        operations=operations,
        statuses=statuses,
        read_average_us=latency_us(text, "READ", "Average"),
        read_p95_us=latency_us(text, "READ", "95thPercentile"),
        read_p99_us=latency_us(text, "READ", "99thPercentile"),
        update_average_us=latency_us(text, "UPDATE", "Average"),
        update_p95_us=latency_us(text, "UPDATE", "95thPercentile"),
        update_p99_us=latency_us(text, "UPDATE", "99thPercentile"),
        insert_average_us=latency_us(text, "INSERT", "Average"),
        insert_p95_us=latency_us(text, "INSERT", "95thPercentile"),
        insert_p99_us=latency_us(text, "INSERT", "99thPercentile"),
    )


def format_optional(value: float | None) -> str:
    return "N/D" if value is None else f"{value:.2f}"


def counter_text(counter: Counter[str]) -> str:
    if not counter:
        return "N/D"

    return ", ".join(
        f"{key}={counter[key]}"
        for key in sorted(counter)
    )


def main() -> None:
    args = arguments()
    root = args.experiment.resolve()

    directories = sorted(
        root.glob("threads_*"),
        key=lambda path: int(path.name.split("_")[-1]),
    )

    if not directories:
        raise SystemExit(
            f"No se encontraron directorios threads_* en {root}"
        )

    rows: list[dict[str, object]] = []

    previous_original: float | None = None
    previous_ported: float | None = None

    for directory in directories:
        threads = int(directory.name.split("_")[-1])

        original_path = directory / "original" / "run_1.txt"
        ported_path = directory / "ported" / "run_1.txt"

        if not original_path.exists():
            raise SystemExit(f"Falta {original_path}")

        if not ported_path.exists():
            raise SystemExit(f"Falta {ported_path}")

        original = parse_run(original_path)
        ported = parse_run(ported_path)

        if original.total_operations != 1_000_000:
            raise SystemExit(
                f"{original_path}: total distinto de 1M"
            )

        if ported.total_operations != 1_000_000:
            raise SystemExit(
                f"{ported_path}: total distinto de 1M"
            )

        original_gain = (
            None
            if previous_original is None
            else (
                original.throughput / previous_original - 1.0
            ) * 100.0
        )

        ported_gain = (
            None
            if previous_ported is None
            else (
                ported.throughput / previous_ported - 1.0
            ) * 100.0
        )

        ratio = ported.throughput / original.throughput
        difference = (ratio - 1.0) * 100.0

        rows.append(
            {
                "threads": threads,
                "original": original,
                "ported": ported,
                "ratio": ratio,
                "difference": difference,
                "original_gain": original_gain,
                "ported_gain": ported_gain,
                "combined": (
                    original.throughput + ported.throughput
                ) / 2.0,
                "same_operations": (
                    original.operations == ported.operations
                ),
                "same_statuses": (
                    original.statuses == ported.statuses
                ),
            }
        )

        previous_original = original.throughput
        previous_ported = ported.throughput

    best_index = max(
        range(len(rows)),
        key=lambda index: float(rows[index]["combined"]),
    )

    best_threads = int(rows[best_index]["threads"])
    highest_threads = int(rows[-1]["threads"])

    recommendation_path = root / "recommended_threads.txt"

    if best_index == len(rows) - 1:
        next_threads = highest_threads * 2
        recommendation = (
            f"EXTEND {next_threads}\n"
        )
        recommendation_explanation = (
            f"El mayor throughput combinado apareció en el límite "
            f"superior ({highest_threads} hilos). Debe ampliarse el "
            f"barrido hasta al menos {next_threads} hilos antes de "
            f"seleccionar los puntos finales."
        )
    elif best_index == 0:
        selected = [
            int(row["threads"])
            for row in rows[: min(3, len(rows))]
        ]
        recommendation = " ".join(map(str, selected)) + "\n"
        recommendation_explanation = (
            "El mejor punto apareció en el límite inferior. "
            "Se seleccionaron los primeros niveles para confirmar "
            "si existe degradación inmediata al aumentar concurrencia."
        )
    else:
        selected = [
            int(rows[best_index - 1]["threads"]),
            best_threads,
            int(rows[best_index + 1]["threads"]),
        ]

        recommendation = " ".join(map(str, selected)) + "\n"
        recommendation_explanation = (
            "Se seleccionó un nivel anterior al máximo, el nivel de "
            "máximo throughput combinado y un nivel posterior."
        )

    recommendation_path.write_text(
        recommendation,
        encoding="utf-8",
    )

    csv_path = root / "thread_sweep_results.csv"

    with csv_path.open(
        "w",
        newline="",
        encoding="utf-8",
    ) as file:
        writer = csv.writer(file)

        writer.writerow(
            [
                "threads",
                "original_throughput",
                "ported_throughput",
                "ratio",
                "difference_percent",
                "original_gain_percent",
                "ported_gain_percent",
                "original_read_p95_us",
                "ported_read_p95_us",
                "same_operations",
                "same_statuses",
            ]
        )

        for row in rows:
            original = row["original"]
            ported = row["ported"]

            assert isinstance(original, Run)
            assert isinstance(ported, Run)

            writer.writerow(
                [
                    row["threads"],
                    f"{original.throughput:.2f}",
                    f"{ported.throughput:.2f}",
                    f"{float(row['ratio']):.6f}",
                    f"{float(row['difference']):.2f}",
                    (
                        ""
                        if row["original_gain"] is None
                        else f"{float(row['original_gain']):.2f}"
                    ),
                    (
                        ""
                        if row["ported_gain"] is None
                        else f"{float(row['ported_gain']):.2f}"
                    ),
                    (
                        ""
                        if original.read_p95_us is None
                        else f"{original.read_p95_us:.2f}"
                    ),
                    (
                        ""
                        if ported.read_p95_us is None
                        else f"{ported.read_p95_us:.2f}"
                    ),
                    row["same_operations"],
                    row["same_statuses"],
                ]
            )

    lines = [
        "# Barrido de concurrencia de ReplayWorkload con Valkey",
        "",
        "Este barrido es exploratorio: existe una sola corrida "
        "por versión en cada nivel de concurrencia. No debe usarse "
        "todavía para afirmar significancia estadística.",
        "",
        "| Hilos | Original | Port | Port/original | Diferencia | "
        "Ganancia original | Ganancia port | READ p95 original | "
        "READ p95 port | Ops. iguales | Estados iguales |",
        "|---:|---:|---:|---:|---:|---:|---:|---:|---:|:---:|:---:|",
    ]

    for row in rows:
        original = row["original"]
        ported = row["ported"]

        assert isinstance(original, Run)
        assert isinstance(ported, Run)

        original_gain_text = (
            "—"
            if row["original_gain"] is None
            else f"{float(row['original_gain']):+.2f}%"
        )

        ported_gain_text = (
            "—"
            if row["ported_gain"] is None
            else f"{float(row['ported_gain']):+.2f}%"
        )

        lines.append(
            f"| {row['threads']} "
            f"| {original.throughput:.2f} "
            f"| {ported.throughput:.2f} "
            f"| {float(row['ratio']):.3f} "
            f"| {float(row['difference']):+.2f}% "
            f"| {original_gain_text} "
            f"| {ported_gain_text} "
            f"| {format_optional(original.read_p95_us)} µs "
            f"| {format_optional(ported.read_p95_us)} µs "
            f"| {'sí' if row['same_operations'] else 'no'} "
            f"| {'sí' if row['same_statuses'] else 'no'} |"
        )

    best_row = rows[best_index]
    best_original = best_row["original"]
    best_ported = best_row["ported"]

    assert isinstance(best_original, Run)
    assert isinstance(best_ported, Run)

    lines.extend(
        [
            "",
            "## Máximos observados",
            "",
            f"- Máximo original: "
            f"`{max(rows, key=lambda row: row['original'].throughput)['original'].throughput:.2f} ops/s`.",
            f"- Máximo port: "
            f"`{max(rows, key=lambda row: row['ported'].throughput)['ported'].throughput:.2f} ops/s`.",
            f"- Mejor nivel por promedio combinado: "
            f"`{best_threads} hilos`.",
            f"- Promedio combinado en ese nivel: "
            f"`{float(best_row['combined']):.2f} ops/s`.",
            "",
            "## Recomendación",
            "",
            recommendation_explanation,
            "",
            f"Contenido de `recommended_threads.txt`: "
            f"`{recommendation.strip()}`.",
            "",
            "## Equivalencia funcional",
            "",
            f"- Distribución original en el primer nivel: "
            f"{counter_text(rows[0]['original'].operations)}.",
            f"- Distribución port en el primer nivel: "
            f"{counter_text(rows[0]['ported'].operations)}.",
            "",
            "Con varios hilos, el orden de finalización de las "
            "operaciones puede variar. Por eso se exige igualdad del "
            "total y la distribución de operaciones; cualquier cambio "
            "en estados READ debe revisarse antes de interpretar el "
            "throughput.",
            "",
        ]
    )

    summary_path = root / "summary_thread_sweep.md"

    summary_path.write_text(
        "\n".join(lines),
        encoding="utf-8",
    )

    print(f"Resumen:       {summary_path}")
    print(f"CSV:           {csv_path}")
    print(f"Recomendación: {recommendation_path}")


if __name__ == "__main__":
    main()
