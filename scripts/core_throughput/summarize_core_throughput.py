#!/usr/bin/env python3
import argparse
import re
import statistics
from pathlib import Path

THROUGHPUT_RE = re.compile(r"^\[OVERALL\], Throughput\(ops/sec\),\s*([0-9.]+)")
RUNTIME_RE = re.compile(r"^\[OVERALL\], RunTime\(ms\),\s*([0-9.]+)")
OPS_RE = re.compile(r"^\[(READ|UPDATE|INSERT|SCAN|READ-MODIFY-WRITE)\], Operations,\s*([0-9.]+)")

WORKLOADS = ["workloada", "workloadb", "workloadc"]

def parse_file(path: Path):
    data = {
        "throughput_reported": None,
        "throughput_used": None,
        "runtime_ms": None,
        "ops": {},
    }

    for line in path.read_text(errors="ignore").splitlines():
        m = THROUGHPUT_RE.match(line)
        if m:
            data["throughput_reported"] = float(m.group(1))
            continue

        m = RUNTIME_RE.match(line)
        if m:
            data["runtime_ms"] = float(m.group(1))
            continue

        m = OPS_RE.match(line)
        if m:
            data["ops"][m.group(1)] = int(float(m.group(2)))

    total_ops = sum(data["ops"].values())

    if data["throughput_reported"] is not None and data["throughput_reported"] > 0:
        data["throughput_used"] = data["throughput_reported"]
    elif data["runtime_ms"] is not None and data["runtime_ms"] > 0 and total_ops > 0:
        data["throughput_used"] = total_ops / (data["runtime_ms"] / 1000.0)

    data["total_ops"] = total_ops
    return data

def summarize(files):
    rows = [parse_file(f) for f in files]
    valid = [r for r in rows if r["throughput_used"] is not None]

    if not valid:
        return None

    values = [r["throughput_used"] for r in valid]

    return {
        "runs": len(values),
        "mean": statistics.mean(values),
        "stdev": statistics.stdev(values) if len(values) > 1 else 0.0,
        "min": min(values),
        "max": max(values),
        "total_ops": valid[-1]["total_ops"],
        "ops": valid[-1]["ops"],
    }

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--original", default="results/core_throughput/original")
    parser.add_argument("--ported", default="results/core_throughput/ported")
    parser.add_argument("--out", default="results/core_throughput/summary_core_basicdb.md")
    args = parser.parse_args()

    original_dir = Path(args.original)
    ported_dir = Path(args.ported)

    out = []
    out.append("# Comparación de throughput con workloads estándar de YCSB\n")
    out.append("Objetivo: verificar si la degradación observada en `ReplayWorkload` también aparece con `CoreWorkload` en YCSB 0.18.0.\n")
    out.append("Configuración: `BasicDB`, 1000000 operaciones, un hilo, 5 corridas por workload.\n")

    out.append("| Workload | Original ops/sec | Port YCSB 0.18 ops/sec | Ratio port/original | Diferencia | Runs | Operaciones |")
    out.append("|---|---:|---:|---:|---:|---:|---:|")

    ratios = []

    for workload in WORKLOADS:
        original_files = sorted(original_dir.glob(f"{workload}_run_*.txt"))
        ported_files = sorted(ported_dir.glob(f"{workload}_run_*.txt"))

        original = summarize(original_files)
        ported = summarize(ported_files)

        if original is None or ported is None or original["mean"] == 0:
            out.append(f"| {workload} | - | - | - | - | - | - |")
            continue

        ratio = ported["mean"] / original["mean"]
        diff_pct = (ratio - 1.0) * 100.0
        ratios.append(ratio)

        out.append(
            f"| {workload} | {original['mean']:.2f} | {ported['mean']:.2f} | "
            f"{ratio:.3f} | {diff_pct:.2f}% | {ported['runs']} | {ported['total_ops']} |"
        )

    out.append("\n## Interpretación\n")

    if ratios:
        avg_ratio = statistics.mean(ratios)
        avg_diff = (avg_ratio - 1.0) * 100.0

        out.append(f"Ratio promedio port/original en workloads estándar: `{avg_ratio:.3f}`.")
        out.append(f"Diferencia promedio: `{avg_diff:.2f}%`.\n")

        out.append("Criterio de lectura:")
        out.append("- Si estos workloads también muestran una caída parecida a la de `ReplayWorkload`, la diferencia probablemente viene del cambio de versión de YCSB.")
        out.append("- Si estos workloads no muestran caída, entonces la degradación observada en `ReplayWorkload` probablemente viene de nuestra implementación del port.")
        out.append("- Si los resultados son mixtos, se necesitan más corridas o pruebas con Redis/Valkey.")

    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text("\n".join(out), encoding="utf-8")
    print(f"Resumen generado en: {args.out}")

if __name__ == "__main__":
    main()
