#!/usr/bin/env python3

import socket
import statistics
import time


HOST = "127.0.0.1"
PORT = 6379

OPERATIONS = 30000
WARMUP = 3000
REPETITIONS = 5

KEY = "__kvreplay_tcp_benchmark__"
VALUE = "x" * 100


def command(*parts):
    result = (
        f"*{len(parts)}\r\n"
    ).encode()

    for part in parts:
        data = str(part).encode()

        result += (
            f"${len(data)}\r\n".encode()
            + data
            + b"\r\n"
        )

    return result


def read_response(reader):
    prefix = reader.read(1)

    if not prefix:
        raise RuntimeError(
            "Conexión cerrada."
        )

    line = reader.readline()

    if not line.endswith(b"\r\n"):
        raise RuntimeError(
            "Respuesta RESP incompleta."
        )

    if prefix == b"$":
        length = int(
            line[:-2]
        )

        if length == -1:
            return None

        data = reader.read(
            length + 2
        )

        if len(data) != length + 2:
            raise RuntimeError(
                "Bulk string incompleto."
            )

        return data[:-2]

    if prefix == b"+":
        return line[:-2]

    if prefix == b":":
        return int(
            line[:-2]
        )

    if prefix == b"-":
        raise RuntimeError(
            "Redis error: "
            + line[:-2].decode(
                errors="replace"
            )
        )

    raise RuntimeError(
        f"RESP desconocido: {prefix!r}"
    )


def execute(sock, reader, cmd):
    sock.sendall(cmd)
    return read_response(reader)


def run_once():
    get_cmd = command(
        "GET",
        KEY,
    )

    with socket.create_connection(
        (HOST, PORT),
        timeout=5,
    ) as sock:

        sock.setsockopt(
            socket.IPPROTO_TCP,
            socket.TCP_NODELAY,
            1,
        )

        reader = sock.makefile(
            "rb",
            buffering=65536,
        )

        for _ in range(WARMUP):
            result = execute(
                sock,
                reader,
                get_cmd,
            )

            if result is None:
                raise RuntimeError(
                    "Benchmark key missing."
                )

        start = time.perf_counter()

        for _ in range(OPERATIONS):
            result = execute(
                sock,
                reader,
                get_cmd,
            )

            if result is None:
                raise RuntimeError(
                    "Benchmark key missing."
                )

        elapsed = (
            time.perf_counter()
            - start
        )

        reader.close()

    return OPERATIONS / elapsed


def setup_key():
    with socket.create_connection(
        (HOST, PORT),
        timeout=5,
    ) as sock:

        reader = sock.makefile(
            "rb",
            buffering=65536,
        )

        response = execute(
            sock,
            reader,
            command(
                "SET",
                KEY,
                VALUE,
            ),
        )

        if response != b"OK":
            raise RuntimeError(
                f"SET falló: {response!r}"
            )

        reader.close()


def cleanup_key():
    with socket.create_connection(
        (HOST, PORT),
        timeout=5,
    ) as sock:

        reader = sock.makefile(
            "rb",
            buffering=65536,
        )

        execute(
            sock,
            reader,
            command(
                "DEL",
                KEY,
            ),
        )

        reader.close()


def main():
    setup_key()

    results = []

    try:
        for repetition in range(
            1,
            REPETITIONS + 1,
        ):
            throughput = run_once()

            results.append(
                throughput
            )

            print(
                f"run={repetition} "
                f"throughput="
                f"{throughput:.2f} ops/s"
            )

    finally:
        cleanup_key()

    print()
    print(
        f"mean="
        f"{statistics.mean(results):.2f}"
    )

    print(
        f"sd="
        f"{statistics.stdev(results):.2f}"
    )

    print(
        f"min="
        f"{min(results):.2f}"
    )

    print(
        f"max="
        f"{max(results):.2f}"
    )


if __name__ == "__main__":
    main()
