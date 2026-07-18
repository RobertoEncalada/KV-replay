#!/usr/bin/env python3
import argparse
import re
import statistics
from pathlib import Path

THROUGHPUT_RE = re.compile(r"^\[OVERALL\], Throughput\(ops/sec\),\s*([0-9.]+)")
RUNTIME_RE = re.compile(r"^\[OVERALL\], RunTime\(ms\),\s*([0-9.]+)")
OPS_RE = re.compile(r"^\[(READ|UPDATE|INSERT)\], Operations,\s*([0-9.]+)")

def parse_file(path: Path):
    data = {
        "file": str(path),
        "throughput_reported": None,
        "throughput_used": None,
        "runtime_ms": None,
        "READ": 0,
        "UPDATE": 0,
        "INSERT": 0,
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
            data[m.group(1)] = int(float(m.group(2)))

    total_ops = data["READ"] + data["UPDATE"] + data["INSERT"]

    # Si YCSB reporta throughput válido, lo usamos.
    if data["throughput_reported"] is not None and data["throughput_reported"] > 0:
        data["throughput_used"] = data["throughput_reported"]

    # Si YCSB viejo reporta 0.0, calculamos throughput desde runtime y operaciones.
    elif data["runtime_ms"] is not None and data["runtime_ms"] > 0 and total_ops > 0:
        data["throughput_used"] = total_ops / (data["runtime_ms"] / 1000.0)

    return data

def summarize(name, files):
    rows = [parse_file(f) for f in files]
    valid_rows = [r for r in rows if r["throughput_used"] is not None]

    if not valid_rows:
        return None, rows

    throughputs = [r["throughput_used"] for r in valid_rows]
    last = valid_rows[-1]

    summary = {
        "name": name,
        "runs": len(throughputs),
        "mean": statistics.mean(throughputs),
        "stdev": statistics.stdev(throughputs) if len(throughputs) > 1 else 0.0,
        "min": min(throughputs),
        "max": max(throughputs),
        "read": last["READ"],
        "update": last["UPDATE"],
        "insert": last["INSERT"],
    }

    return summary, rows

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--original", default="results/throughput/original")
    parser.add_argument("--ported", default="results/throughput/ported")
    parser.add_argument("--out", default="results/throughput/summary_basicdb_100k.md")
    args = parser.parse_args()

    original_files = sorted(Path(args.original).glob("*.txt"))
    ported_files = sorted(Path(args.ported).glob("*.txt"))

    original_summary, original_rows = summarize("KV-replay original", original_files)
    ported_summary, ported_rows = summarize("Port YCSB 0.18.0", ported_files)

    out = []
    out.append("# Comparación de throughput con BasicDB\n")
    out.append("Prueba con la misma traza de 100000 operaciones, un hilo, `ascache=false` y `BasicDB`.\n")
    out.append("Cuando YCSB reporta throughput como `0.0`, el valor se calcula manualmente con `operaciones / tiempo de ejecución`.\n")

    out.append("| Versión | Runs | Throughput promedio ops/sec | Desv. est. | Mín | Máx | READ | UPDATE | INSERT |")
    out.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|")

    for s in [original_summary, ported_summary]:
        if s is None:
            out.append("| Sin datos válidos | 0 | - | - | - | - | - | - | - |")
        else:
            out.append(
                f"| {s['name']} | {s['runs']} | {s['mean']:.2f} | {s['stdev']:.2f} | "
                f"{s['min']:.2f} | {s['max']:.2f} | {s['read']} | {s['update']} | {s['insert']} |"
            )

    if original_summary and ported_summary:
        if original_summary["mean"] > 0:
            ratio = ported_summary["mean"] / original_summary["mean"]
            diff_pct = (ratio - 1.0) * 100.0

            out.append("\n## Interpretación\n")
            out.append(f"Ratio port/original: `{ratio:.3f}`.")
            out.append(f"Diferencia porcentual del port frente al original: `{diff_pct:.2f}%`.\n")

            if ratio >= 0.85:
                out.append(
                    "El throughput del port es comparable al original bajo esta prueba controlada. "
                    "No es necesario que sea idéntico, pero no se observa una degradación fuerte."
                )
            else:
                out.append(
                    "El throughput del port está por debajo del margen esperado. "
                    "Se debe revisar si la diferencia viene del port, de la versión nueva de YCSB o del entorno de ejecución."
                )
        else:
            out.append("\n## Interpretación\n")
            out.append("No se pudo calcular ratio porque el throughput promedio del original quedó en cero.")

    out.append("\n## Archivos procesados\n")
    out.append(f"- Original: {len(original_files)} archivos.")
    out.append(f"- Port: {len(ported_files)} archivos.")

    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text("\n".join(out), encoding="utf-8")
    print(f"Resumen generado en: {args.out}")

if __name__ == "__main__":
    main()
