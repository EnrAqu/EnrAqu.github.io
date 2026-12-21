---
title: "The database was slow but the query plans were perfect"
date: 2026-10-02 00:00:00 +0200
categories: [Azure, SQL]
tags: [azure-sql, azure-functions, ef-core, query-store, performance, azure-from-the-field]
mermaid: true
ref: database-lento-query-plan-perfetti
---

# The database was slow but the query plans were perfect

A stress test on an API. At some point the **503s** start showing up, and in the logs a sentence we all know:

```
Execution Timeout Expired. The timeout period elapsed prior to completion
of the operation or the server is not responding. (Error Number: -2)
```

The culprit seems obvious: the database. Spoiler: the database was innocent. But finding that out took a little whodunit. 🔍

## The problem

An HTTP Azure Function exposes a `/Products` endpoint. Behind it, EF Core calls a stored procedure on Azure SQL with `FromSqlRaw("EXEC ...")`. Under load, requests start failing with the timeout above, and the Function answers 503.

The first hypotheses on the table:

1. **"Too many connections, let's make the `DbContext` a singleton."**
2. **"The DB is saturated, let's optimize the stored procedure."**

The catch is that the query plans were **perfect**. And a "slow" DB with perfect plans is already a clue.

## The analysis

### Clue #1: the error isn't about connections

`Execution Timeout Expired` with Error Number **-2** is SqlClient's **command timeout** (30 seconds by default): the connection was obtained, but the response didn't arrive in time. Had the pool been exhausted, the error would have been a different one: `Timeout expired... obtaining a connection from the pool... max pool size was reached`.

And the singleton? **No, thanks.** `DbContext` isn't thread-safe: with concurrent requests you get `A second operation was started on this context...`. Connections are already reused by the ADO.NET pool, regardless of the context's lifetime. And with keyless entities read from stored procedures, EF tracks nothing: creating a context per request costs practically zero.

### Clue #2: the DB metrics (the right ones)

First attempt, the classic:

```sql
SELECT end_time, avg_cpu_percent, avg_data_io_percent, max_worker_percent
FROM sys.dm_db_resource_stats
ORDER BY end_time DESC;
```

Result: numbers close to zero. Suspicious. Because:

- `sys.dm_db_resource_stats` keeps **only the last hour**, and the test was two hours earlier;
- it returns the data of the **current database**, so it has to be run on the application DB, not on `master`;
- and watch out for the **server**: with a geo-replica, looking at the replica that gets no traffic is a great way to convince yourself everything is fine. 🙃

To go back in time there's `sys.resource_stats`, **from `master`**, with samples every 5 minutes and 14 days of history (and no memory column, so don't ask for it):

```sql
-- connected to master of the right server
SELECT start_time, end_time,
       avg_cpu_percent, avg_data_io_percent, avg_log_write_percent,
       max_worker_percent, max_session_percent
FROM sys.resource_stats
WHERE database_name = '<db-name>'
  AND start_time >= DATEADD(HOUR, -5, SYSUTCDATETIME())
ORDER BY start_time DESC;
```

Times are in **UTC**, keep that in mind before saying "but there's nothing at three o'clock".

In the test window:

| Metric | Max | Translation |
|---|---|---|
| CPU | 36% | far from saturation |
| Workers | 1.5% | no request queue |
| Sessions | 0.11% | so much for "too many connections" |
| Data IO | < 1% | the data fit in memory |

### Clue #3: Query Store doesn't lie

On the application DB, Query Store said two decisive things:

- **maximum server-side duration: 2.5 seconds.** No execution even came close to 30;
- among the waits, **`ASYNC_NETWORK_IO`** stood out, with an average of about 255 ms. In that state SQL Server already has the results ready and is **waiting for the client to read them**.

The litmus test is to look for executions interrupted by the client:

```sql
SELECT rs.execution_type_desc,
       SUM(rs.count_executions)  AS executions,
       MAX(rs.max_duration)/1000 AS max_duration_ms
FROM sys.query_store_runtime_stats rs
JOIN sys.query_store_runtime_stats_interval i
  ON i.runtime_stats_interval_id = rs.runtime_stats_interval_id
WHERE i.start_time >= DATEADD(HOUR, -5, SYSUTCDATETIME())
GROUP BY rs.execution_type_desc;
```

If the Function had cut off a query that was still running, we would have seen `Aborted` rows with a duration close to 30 seconds. **Zero.** The server never saw a long query.

### The culprit: the Function

So the 30 seconds were being lost **entirely on the Function side**. And looking at the code, the numbers added up:

- the stored procedure always returned **199 columns**, but the default response DTO used **78**: about 60% of the data was read, transferred, materialized and then thrown away;
- `limit` defaulted to **1000** and had **no maximum cap**;
- back-of-the-envelope: a few MB of JSON per response, double that in memory (UTF-16 strings, plus entities, DTOs and serialization buffers all living together);
- all of it on a **Consumption** plan: about 1 vCPU and 1.5 GB per instance.

A few dozen concurrent requests are enough to send the instance into GC and **thread pool** trouble. SqlClient's async continuations don't run in time, the timeout fires even though the DB has already answered, and the Function returns 503.

```mermaid
flowchart LR
    A["Concurrent requests<br/>(limit 1000, 199 columns)"] --> B["Function on Consumption:<br/>CPU, memory and thread pool at the limit"]
    B --> C["SqlClient doesn't read in time<br/>(ASYNC_NETWORK_IO on the DB)"]
    C --> D["Timeout -2 after 30s"]
    D --> E["503"]
    F["DB: max 2.5s, CPU 36%"] -.->|"had already answered"| C
```

## The solution

Optimizing the stored procedure, at that point, was of little use: it was already answering in under 2.5 seconds. The real levers were **less data per request** or **more resources for the Function**. In order, from quickest to most structural:

1. **A maximum cap on `limit`.** One line of code, a `BadRequest` above the threshold. It doesn't break anyone using the default and blocks anomalous requests.
2. **A "slim" variant of the stored procedure**, with only the columns the DTO really uses. About 60% less data for calls that use the default response, without changing the API contract.
3. **A dedicated plan** (Elastic Premium or App Service) if that load is real: more CPU and memory per instance, instances already warm, no cold start.

> Before optimizing the database, ask it whether it's really the one at fault. `sys.resource_stats` and Query Store answer in five minutes, a wrong refactoring costs weeks.
{: .prompt-tip }

## The effects

- ✅ **A harmful refactoring avoided**: the singleton `DbContext` would have broken the service under load, without solving anything.
- ✅ **A useless tuning avoided**: weeks spent polishing a stored procedure that was already answering in 2.5 seconds.
- ✅ **The problem is finally in the right place**: response size and the Function's hosting plan, with a clear order of what to do first.
- ⚠️ Lesson for next time: with a **-2** timeout, look at **both ends of the wire**. "The DB didn't answer in time" and "the client didn't read in time" produce the exact same error.

## TL;DR

> `Execution Timeout Expired (-2)` doesn't necessarily mean "slow DB". Check `sys.resource_stats` (from `master`, in UTC, on the right server) and Query Store: if the maximum server-side duration is low, there are no `Aborted` executions and you see `ASYNC_NETWORK_IO`, the bottleneck is the client. In my case: too much data per request on a Function that was too small. 🐢➡️🐇
{: .prompt-tip }
