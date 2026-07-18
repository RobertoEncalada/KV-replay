#!/usr/bin/env python3
import argparse
import random
from pathlib import Path

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ops", type=int, default=100000)
    parser.add_argument("--keys", type=int, default=10000)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()

    random.seed(args.seed)
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)

    # Mezcla simple para prueba de throughput:
    # 80% READ, 15% UPDATE, 5% INSERT.
    # El timestamp y size se mantienen controlados.
    operations = []
    for i in range(args.ops):
        r = random.random()
        if r < 0.80:
            op = "READ"
            key = random.randint(1, args.keys)
        elif r < 0.95:
            op = "UPDATE"
            key = random.randint(1, args.keys)
        else:
            op = "INSERT"
            key = args.keys + i

        timestamp = i
        size = 128
        operations.append(f"{op},{key},{timestamp},{size}\n")

    out_path.write_text("".join(operations), encoding="utf-8")

if __name__ == "__main__":
    main()
