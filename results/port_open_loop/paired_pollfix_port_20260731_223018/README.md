# Open-loop equivalence experiment

## Objective

Compare the YCSB 0.18.0 KV-replay port against the original
KV-replay implementation while controlling the original client's
5-second scheduler polling artifact.

## Experimental setup

- Backend: Valkey 8.0.1 through the Redis binding
- Operating system: Windows 11
- Java: Temurin 17.0.19
- Trace: 1,000 INSERT operations
- Original interarrival time: 10 ms
- Temporal scaling factors: 2.0, 1.0 and 0.5
- Repetitions: 10 paired runs per factor
- Execution order: alternated
- Threads: 1
- Database reset before every run

The controlled original distribution changes only the scheduler
termination polling interval in ClientMulti from 5,000 ms to 1 ms.

## Validity criteria

Every run required:

- exit status 0
- 1,000 submitted operations
- 1,000 successful inserts
- zero failed inserts
- DBSIZE 1,001
- `_indices` cardinality 1,000
- zero rejected connections
- zero technical exceptions

All 60 runs satisfied these criteria.

## Main result

The throughput difference between the YCSB 0.18.0 port and the
controlled original implementation was below 0.1% for all temporal
scaling factors.

This supports functional and temporal equivalence of the open-loop
trace replay implementation.

Latency percentiles are reported descriptively because the original
and modern YCSB versions use different measurement implementations
and resolutions.
