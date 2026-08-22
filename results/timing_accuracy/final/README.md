# Open-loop timing accuracy evaluation

## Objective

This experiment evaluates the temporal fidelity of the ported KV-replay
implementation on YCSB 0.18.0 by comparing it with the reference
original/pollfix implementation.

The experiment is an adapted methodological reproduction of the open-loop
timing-accuracy evaluation described for KV-replay. It is not intended as an
exact reproduction of the original paper's hardware or operating environment.

## Experimental setup

A controlled trace containing 1000 INSERT operations was used. Consecutive
operations have timestamps separated by 10 ms, giving an expected replay
duration of approximately 10 seconds.

Configuration:

- Operations per run: 1000 INSERTs
- Expected interarrival: 10 ms
- Temporal scaling: 1.0
- Replay mode: open loop
- Client threads: 1
- Datastore: Valkey
- Observation mechanism: Valkey MONITOR
- Logical operation observed: HMSET
- Formal repetitions: 30 paired original-port runs
- Execution order: alternated between original-first and port-first

Each run was validated to contain exactly 1000 successful INSERT operations
and exactly 1000 corresponding HMSET events in the expected trace order.

The server timestamps were converted to relative timestamps using the first
observed operation as the temporal origin. This removes startup offset and
measures relative timing fidelity during the replay.

## Formal results

The principal results over 30 paired repetitions were:

| Metric | Original | Port |
| --- | ---: | ---: |
| Mean runtime | 10064.47 ms | 10062.90 ms |
| Mean throughput | 99.3596 ops/s | 99.3751 ops/s |
| Mean temporal error | 7.6147 ms | 8.1816 ms |
| Median temporal error | 6.7763 ms | 6.3255 ms |
| Mean interarrival | 9.9991 ms | 9.9974 ms |
| Interarrival MAE | 4.7877 ms | 6.3988 ms |
| Median interarrival error | 3.9676 ms | 5.7413 ms |
| P90 interarrival error | 8.9436 ms | 8.9919 ms |
| Mean final drift | -0.8820 ms | -2.6376 ms |

The mean relative throughput difference was +0.0158%.

For throughput, the paired port-original difference had a 95% confidence
interval of approximately [-0.0500, +0.0811] ops/s. Therefore, no meaningful
throughput degradation was observed in this experiment.

The mean interarrival remained extremely close to the requested 10 ms in both
implementations. The paired difference was approximately -0.0018 ms, with a
95% confidence interval that included zero.

The port did, however, show greater short-term interarrival variability. Its
interarrival MAE was approximately 6.40 ms compared with 4.79 ms in the
reference implementation. The paired difference was +1.61 ms, with a 95%
confidence interval of approximately [+1.26, +1.96] ms.

The port also showed higher P90 and P95 temporal-error values in the formal
experiment, although the mean and median temporal-error differences were not
conclusive.

## Scheduler diagnostic

To investigate the additional short-term jitter, the port was temporarily
instrumented at the boundary between the requested scheduler deadline and the
actual start of ScheduledEvent.run().

The instrumentation did not perform per-event file or console I/O during the
replay. Samples were collected in memory and written after completion.

Five diagnostic runs produced the following aggregate behavior:

| Diagnostic metric | Mean |
| --- | ---: |
| Deadline MAE | 0.0119 ms |
| ScheduledEvent.run() interarrival MAE | 5.8325 ms |
| MONITOR interarrival MAE | 6.2649 ms |
| Scheduler lateness mean | 8.0529 ms |
| Scheduler lateness median | 6.9076 ms |
| Scheduler lateness P90 | 13.8899 ms |
| run() -> server mean absolute delta | 1.0267 ms |

The requested deadlines therefore preserve the 10 ms trace timing with very
small error, while most of the observed jitter appears between the requested
deadline and the effective execution of ScheduledEvent.run().

This indicates that the additional jitter is not caused by an incorrect
timestamp or delay calculation introduced during the port. Under this
environment, it appears mainly in the execution layer associated with the
single-thread ScheduledExecutorService, JVM/OS scheduling, and possible
waiting for a preceding scheduled operation to finish.

The temporary Java instrumentation was removed after this diagnostic and was
not used for the 30-run formal comparison.

## Conclusion

The port preserves the principal open-loop behavior of KV-replay. Throughput,
runtime, average request rate, and long-term temporal progression are very
close to the reference implementation.

A measurable difference exists in short-term timing jitter: consecutive
operations in the port have a higher interarrival error. Diagnostic
instrumentation showed that the port calculates the intended scheduling
deadlines correctly and that most of this variability appears during effective
task execution rather than in KV-replay's temporal calculation.

For this reason, the results support functional and performance equivalence
for the tested replay behavior while documenting a limitation in fine-grained
temporal precision under the current execution environment.

## Limitations

These experiments were executed on the current Windows/JVM/Docker/Valkey
environment and do not reproduce the hardware or real-time scheduling
configuration of the original KV-replay study.

Valkey MONITOR observes operations at the server and therefore includes
client, transport, container, and server-side effects. It does not directly
measure the exact client dispatch instant.

The controlled workload contains 1000 INSERT operations with a fixed 10 ms
interarrival. Results should therefore be interpreted as evidence for this
experimental configuration rather than universal timing guarantees.
