# Open-loop smoke test

## Objective

Validate the port of `ReplayWorkloadScheduledMulti` to YCSB 0.18.0
using a timestamped trace and Valkey.

## Configuration

- Workload: ReplayWorkloadScheduledMulti
- Backend: Valkey through the YCSB Redis binding
- Threads: 1
- Operations: 10 INSERT
- Trace timestamps: 0 to 900 ms
- Temporal scaling: 1.0
- Value size: 100 bytes
- Java: Temurin 17.0.19
- Operating system: Windows 11

## Results

- Process exit status: 0
- Scheduled operations: 10
- Successful inserts: 10
- Failed inserts: 0
- YCSB runtime: 1020 ms
- Throughput: 9.8039 operations/second
- External runtime: 2862 ms
- Final Valkey DBSIZE: 11

The final database contains the 10 trace records and the `_indices`
metadata key maintained by the YCSB Redis binding.

## Conclusion

The port correctly schedules timestamped events and waits for all
scheduled operations to finish before closing the database connection.
