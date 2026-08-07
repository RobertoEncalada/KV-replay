from pathlib import Path
from math import floor
import statistics

REPO = Path(__file__).resolve().parents[2]

SOURCE = (
    REPO
    / "workloads"
    / "real_trace"
    / "youtube_1000_read.dat"
)

OUTPUT_DIR = (
    REPO
    / "workloads"
    / "saturation"
)

OUTPUT = (
    OUTPUT_DIR
    / "youtube_30000_read_extended.dat"
)

CYCLES = 30

FACTORS = [
    0.00030,
    0.00028,
    0.00026,
    0.00024,
    0.00022,
    0.00020,
    0.00018,
    0.00016,
]


def java_round(value):
    # Equivalente a Math.round() para valores positivos.
    return floor(value + 0.5)


rows = []

with SOURCE.open(
    "r",
    encoding="utf-8",
) as file:

    for line in file:

        line = line.strip()

        if not line:
            continue

        parts = line.split(",")

        if len(parts) != 4:
            raise ValueError(
                f"Línea inválida: {line}"
            )

        operation = parts[0]
        key = parts[1]
        timestamp = float(parts[2])
        size = parts[3]

        rows.append(
            (
                operation,
                key,
                timestamp,
                size,
            )
        )


if len(rows) != 1000:
    raise RuntimeError(
        f"Se esperaban 1000 eventos, "
        f"pero se encontraron {len(rows)}"
    )


timestamps = [
    row[2]
    for row in rows
]

deltas = [
    timestamps[i] - timestamps[i - 1]
    for i in range(1, len(timestamps))
]

if any(delta < 0 for delta in deltas):
    raise RuntimeError(
        "La traza original no es monotónica."
    )


original_span = (
    timestamps[-1]
    - timestamps[0]
)

mean_gap = statistics.mean(deltas)

cycle_length = (
    original_span
    + mean_gap
)


OUTPUT_DIR.mkdir(
    parents=True,
    exist_ok=True,
)


with OUTPUT.open(
    "w",
    encoding="utf-8",
) as target:

    for cycle in range(CYCLES):

        offset = (
            cycle
            * cycle_length
        )

        for (
            operation,
            key,
            timestamp,
            size,
        ) in rows:

            new_timestamp = (
                timestamp
                + offset
            )

            target.write(
                f"{operation},"
                f"{key},"
                f"{new_timestamp:.6f},"
                f"{size}\n"
            )


extended_timestamps = []

with OUTPUT.open(
    "r",
    encoding="utf-8",
) as file:

    for line in file:

        extended_timestamps.append(
            float(
                line.split(",")[2]
            )
        )


print()
print("=== TRACE ===")
print(f"source_events={len(rows)}")
print(
    f"extended_events="
    f"{len(extended_timestamps)}"
)
print(f"cycles={CYCLES}")

print(
    f"original_span_s="
    f"{original_span:.6f}"
)

print(
    f"mean_gap_s="
    f"{mean_gap:.9f}"
)

extended_span = (
    extended_timestamps[-1]
    - extended_timestamps[0]
)

print(
    f"extended_span_s="
    f"{extended_span:.6f}"
)

print(
    f"output={OUTPUT}"
)


print()
print(
    "=== EXACT SCHEDULE AFTER "
    "JAVA Math.round ==="
)

print(
    "factor,"
    "scheduled_ms,"
    "scheduled_s,"
    "offered_ops_s,"
    "zero_ms_gaps"
)


for factor in FACTORS:

    scheduled_ms = 0
    zero_ms_gaps = 0

    for index in range(
        1,
        len(extended_timestamps),
    ):

        delta_s = (
            extended_timestamps[index]
            - extended_timestamps[index - 1]
        )

        scaled_ms = (
            delta_s
            * 1000.0
            * factor
        )

        rounded_ms = (
            java_round(scaled_ms)
        )

        if rounded_ms == 0:
            zero_ms_gaps += 1

        scheduled_ms += rounded_ms


    scheduled_s = (
        scheduled_ms
        / 1000.0
    )

    if scheduled_s > 0:

        offered = (
            len(extended_timestamps)
            / scheduled_s
        )

    else:
        offered = float("inf")


    print(
        f"{factor},"
        f"{scheduled_ms},"
        f"{scheduled_s:.3f},"
        f"{offered:.3f},"
        f"{zero_ms_gaps}"
    )
