#!/usr/bin/env python3

from __future__ import annotations

import argparse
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
    runtime_ms: float
    throughput: float
    total_operations: int
    operations: Counter[str]
    status: Counter[str]
    dbsize: int | None
    user_keys: int | None
    indexed_keys: int | None
    used_memory: int | None


def arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser()

    parser.add_argument("--original", required=True, type=Path)
    parser.add_argument("--ported", required=True, type=Path)
    parser.add_argument("--backend", required=True)
    parser.add_argument("--out", required=True, type=Path)

    return parser.parse_args()


def metric(text: str, pattern: str) -> str | None:
    match = re.search(pattern, text, re.MULTILINE)
    return match.group(1) if match else None


def normalize_status(value: str) -> str:
    normalized = value.strip().upper()

    if normalized in {"0", "OK"}:
        return "OK"

    return "ERROR"


def parse_run(path: Path) -> Run:
    text = path.read_text(encoding="utf-8", errors="replace")

    for error in TECHNICAL_ERRORS:
        if error in text:
            raise ValueError(f"{path}: fallo técnico detectado: {error}")

    runtime_value = metric(
        text,
        r"^\[OVERALL\],\s*RunTime\(ms\),\s*([0-9.]+)",
    )

    throughput_value = metric(
        text,
        r"^\[HARNESS\],\s*CalculatedThroughput\(ops/sec\),\s*([0-9.]+)",
    )

    total_value = metric(
        text,
        r"^\[HARNESS\],\s*TotalOperations,\s*(\d+)",
    )

    if runtime_value is None:
        raise ValueError(f"{path}: falta RunTime(ms)")

    if throughput_value is None:
        raise ValueError(f"{path}: falta CalculatedThroughput")

    if total_value is None:
        raise ValueError(f"{path}: falta TotalOperations")

    operations: Counter[str] = Counter()

    for operation in OPERATIONS:
        value = metric(
            text,
            rf"^\[HARNESS\],\s*{re.escape(operation)}Operations,\s*(\d+)",
        )

        if value is not None:
            operations[operation] = int(value)

    status: Counter[str] = Counter()

    return_pattern = re.compile(
        r"^\[([A-Z-]+)\],\s*Return=([^,]+),\s*(\d+)",
        re.MULTILINE,
    )

    for operation, raw_status, count in return_pattern.findall(text):
        base_operation = operation.removesuffix("-FAILED")

        if base_operation not in OPERATIONS:
            continue

        normalized = normalize_status(raw_status)
        status[f"{base_operation}:{normalized}"] += int(count)

    failed_pattern = re.compile(
        r"^\[([A-Z-]+)-FAILED\],\s*Operations,\s*(\d+)",
        re.MULTILINE,
    )

    for operation, count in failed_pattern.findall(text):
        key = f"{operation}:ERROR"

        if status[key] == 0:
            status[key] += int(count)

    def optional_int(label: str) -> int | None:
        value = metric(
            text,
            rf"^\[VALKEY\],\s*{re.escape(label)},\s*(\d+)",
        )

        return int(value) if value is not None else None

    return Run(
        path=path,
        runtime_ms=float(runtime_value),
        throughput=float(throughput_value),
        total_operations=int(total_value),
        operations=operations,
        status=status,
        dbsize=optional_int("DBSize"),
        user_keys=optional_int("UserKeys"),
        indexed_keys=optional_int("IndexedKeys"),
        used_memory=optional_int("UsedMemory(bytes)"),
    )


def load_runs(directory: Path) -> list[Run]:
    paths = sorted(directory.glob("run_*.txt"))

    if len(paths) != 5:
        raise ValueError(
            f"{directory}: se esperaban 5 corridas y se encontraron {len(paths)}"
        )

    return [parse_run(path) for path in paths]


def average(values: list[float]) -> float:
    return statistics.mean(values)


def deviation(values: list[float]) -> float:
    return statistics.stdev(values) if len(values) > 1 else 0.0


def coefficient_variation(values: list[float]) -> float:
    mean_value = average(values)

    if mean_value == 0:
        return 0.0

    return deviation(values) / mean_value * 100.0


def same(values: list[object]) -> bool:
    return all(value == values[0] for value in values[1:])


def summarize(runs: list[Run]) -> dict[str, object]:
    throughputs = [run.throughput for run in runs]
    runtimes = [run.runtime_ms for run in runs]

    return {
        "runs": len(runs),
        "mean": average(throughputs),
        "median": statistics.median(throughputs),
        "stdev": deviation(throughputs),
        "cv": coefficient_variation(throughputs),
        "minimum": min(throughputs),
        "maximum": max(throughputs),
        "runtime": average(runtimes),
        "operations": runs[0].operations,
        "operations_consistent": same(
            [run.operations for run in runs]
        ),
        "status": runs[0].status,
        "status_consistent": same(
            [run.status for run in runs]
        ),
        "total_consistent": same(
            [run.total_operations for run in runs]
        ),
    }


def counter_text(counter: Counter[str]) -> str:
    if not counter:
        return "No disponible."

    return ", ".join(
        f"{key}={counter[key]}"
        for key in sorted(counter)
    )


def optional_average(
    runs: list[Run],
    attribute: str,
) -> float | None:
    values = [
        getattr(run, attribute)
        for run in runs
        if getattr(run, attribute) is not None
    ]

    if not values:
        return None

    return statistics.mean(values)


def main() -> None:
    args = arguments()

    original_runs = load_runs(args.original)
    ported_runs = load_runs(args.ported)

    original = summarize(original_runs)
    ported = summarize(ported_runs)

    original_mean = float(original["mean"])
    ported_mean = float(ported["mean"])

    ratio = ported_mean / original_mean
    difference = (ratio - 1.0) * 100.0

    same_operations = (
        original["operations"] == ported["operations"]
    )

    same_status = (
        original["status"] == ported["status"]
    )

    if ratio >= 1.05:
        interpretation = (
            "El port presenta un throughput superior al original."
        )
    elif ratio >= 0.95:
        interpretation = (
            "El throughput del port es equivalente al original "
            "dentro de un margen del 5%."
        )
    elif ratio >= 0.85:
        interpretation = (
            "El port presenta una reducción moderada de throughput."
        )
    else:
        interpretation = (
            "El port presenta una degradación importante de throughput."
        )

    lines = [
        f"# ReplayWorkload con {args.backend}",
        "",
        "Configuración experimental:",
        "",
        "- 1 000 000 de operaciones por corrida.",
        "- Un hilo.",
        "- Una corrida de calentamiento por versión.",
        "- Cinco corridas medidas por versión.",
        "- Estado inicial de Valkey vacío antes de cada ejecución.",
        "",
        "| Versión | Runs | Promedio | Mediana | Desv. est. | "
        "CV | Mínimo | Máximo | Runtime promedio |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]

    for label, summary in (
        ("KV-replay original", original),
        ("Port YCSB 0.18.0", ported),
    ):
        lines.append(
            f"| {label} "
            f"| {summary['runs']} "
            f"| {summary['mean']:.2f} ops/s "
            f"| {summary['median']:.2f} "
            f"| {summary['stdev']:.2f} "
            f"| {summary['cv']:.2f}% "
            f"| {summary['minimum']:.2f} "
            f"| {summary['maximum']:.2f} "
            f"| {summary['runtime']:.2f} ms |"
        )

    lines.extend(
        [
            "",
            "## Distribución de operaciones",
            "",
            f"- Original: {counter_text(original['operations'])}",
            f"- Port: {counter_text(ported['operations'])}",
            f"- Consistencia interna del original: "
            f"`{'sí' if original['operations_consistent'] else 'no'}`.",
            f"- Consistencia interna del port: "
            f"`{'sí' if ported['operations_consistent'] else 'no'}`.",
            f"- Misma distribución entre versiones: "
            f"`{'sí' if same_operations else 'no'}`.",
            "",
            "## Resultados funcionales normalizados",
            "",
            f"- Original: {counter_text(original['status'])}",
            f"- Port: {counter_text(ported['status'])}",
            f"- Consistencia interna del original: "
            f"`{'sí' if original['status_consistent'] else 'no'}`.",
            f"- Consistencia interna del port: "
            f"`{'sí' if ported['status_consistent'] else 'no'}`.",
            f"- Mismos resultados entre versiones: "
            f"`{'sí' if same_status else 'no'}`.",
            "",
            "## Comparación de rendimiento",
            "",
            f"- Ratio port/original: `{ratio:.3f}`.",
            f"- Diferencia porcentual del port: `{difference:+.2f}%`.",
            f"- Interpretación: {interpretation}",
            "",
            "## Estabilidad",
            "",
            f"- CV del original: `{original['cv']:.2f}%`.",
            f"- CV del port: `{ported['cv']:.2f}%`.",
        ]
    )

    if args.backend.lower() == "valkey":
        lines.extend(
            [
                "",
                "## Estado final promedio de Valkey",
                "",
                "| Versión | DBSIZE | User keys | Índices | Memoria |",
                "|---|---:|---:|---:|---:|",
            ]
        )

        for label, runs in (
            ("Original", original_runs),
            ("Port", ported_runs),
        ):
            dbsize = optional_average(runs, "dbsize")
            user_keys = optional_average(runs, "user_keys")
            indexed = optional_average(runs, "indexed_keys")
            memory = optional_average(runs, "used_memory")

            lines.append(
                f"| {label} "
                f"| {dbsize:.2f} "
                f"| {user_keys:.2f} "
                f"| {indexed:.2f} "
                f"| {memory / (1024 * 1024):.2f} MiB |"
            )

    lines.extend(
        [
            "",
            "## Conclusión",
            "",
            interpretation,
            "",
            "La equivalencia funcional debe considerarse confirmada "
            "únicamente cuando la distribución de operaciones y los "
            "resultados normalizados coincidan entre ambas versiones.",
            "",
        ]
    )

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(
        "\n".join(lines),
        encoding="utf-8",
    )

    print(f"Resumen generado: {args.out}")


if __name__ == "__main__":
    main()
