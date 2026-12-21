---
title: "The Log Analytics bill tripled (and nobody touched anything)"
date: 2026-12-11 00:00:00 +0100
categories: [Azure, Monitoring]
tags: [log-analytics, application-insights, logic-apps, costs, host-json, azure-from-the-field]
mermaid: true
ref: la-bolletta-di-log-analytics-triplicata
---

# The Log Analytics bill tripled (and nobody touched anything)

There's a sentence everyone working on Azure has said at least once: *"but I didn't change anything!"*. Usually it's false. This time it was true: we hadn't changed anything. Somebody else had. 🙃

It's the story of a **development** Log Analytics workspace that went from 1.6 to 5.3 GB of logs per day in the span of a week, and of how the culprit turned up.

## The problem

The context: an integration with about ten **Logic App Standard** apps and a few Azure Functions, all connected to the same Application Insights (workspace-based). A scheduler, a Function with a timer trigger, calls the workflows every 30 seconds to check whether there are new files to process. Almost always there's nothing.

At the beginning of December somebody looks at the workspace cost and does a double take:

| | Value |
|---|---|
| Ingestion in November | ~1.6 GB/day |
| Ingestion at the beginning of December | ~5.3 GB/day |
| Last 30 days | ~63 GB, about €158 |
| Projection at the current rate | **about €420 a month** |

For a dev environment, with no users, that's a lot. The workspace had no daily cap, so nobody noticed until the bill arrived. ☕

> Prices are calculated on the public pay-as-you-go list price (about €2.73/GB in our region, with the first 5 GB per month free). It's not the invoice, it's an estimate: for the exact figure, Cost Management is the authority.
{: .prompt-info }

## The analysis

### Who's writing all this stuff?

The first step is always the same: ask the workspace which tables are growing. The `Usage` table answers in a few seconds:

```sql
Usage
| where TimeGenerated > ago(30d)
| where IsBillable == true
| summarize GB = sum(Quantity) / 1024 by DataType, bin(TimeGenerated, 1d)
| render columnchart
```

`AppTraces` had grown more than all the others. Then you go down one level: which app, which log category, which message.

```sql
AppTraces
| where TimeGenerated > ago(1d)
| summarize Rows = count(), MB = sum(estimate_data_size(*)) / 1024 / 1024
    by AppRoleName, Category = tostring(Properties.Category)
| order by MB desc
```

The result was fairly clear-cut. About half of the volume came from the **Logic App runtime**, and in particular from lines like these, about 2 million a day:

```text
Executing 'Functions.WorkflowDispatcher' (Reason='...', Id=...)
Executed 'Functions.WorkflowDispatcher' (Succeeded, Id=..., Duration=1ms)
```

The rest was a combination of other things: the scheduler calling the workflows every 30 seconds (18 crons, plus a polling every 5 seconds), the `HttpClient` logs that had grown about 7 times since the end of November, and the fact that **99.97%** of the rows were at Information level, with no filter either in `host.json` or in `Program.cs`.

### "These lines weren't there before"

The interesting part is the *when*. The `WorkflowDispatcher` lines didn't appear gradually: they appeared **suddenly, app by app**, on different days. One on December 3, two on the 4th, all the others on the morning of the 8th at the same hour.

Crossing the times with the runtime version reported in the telemetry, the match was exact: the lines showed up the moment each app went from runtime `1.194.31` to `1.194.47`.

And who had updated it? None of us. Azure did, because that's exactly what we had asked it to do:

```json
{
  "version": "2.0",
  "extensionBundle": {
    "id": "Microsoft.Azure.Functions.ExtensionBundle.Workflows",
    "version": "[1.*, 2.0.0)"
  }
}
```

That range means *"give me any 1.x"*. When a new bundle version comes out, the apps pick it up at the first restart or the first platform update round, without a deploy on our side.

> I haven't found a Microsoft note saying "from this version the dispatcher logs at Information". The correlation with the version change is clear-cut (same times, app by app), but the exact reason is my own deduction. Take it as a very solid hypothesis, not as a documented fact.
{: .prompt-warning }

```mermaid
flowchart TD
    A["host.json: bundle [1.*, 2.0.0)"] --> B[Azure updates the runtime<br/>1.194.31 → 1.194.47]
    B --> C["The WorkflowDispatcher logs<br/>Executing/Executed at Information"]
    D[Scheduler every 30 s<br/>→ thousands of empty runs] --> E[~19 dispatches per run]
    C --> F["~2 million rows a day"]
    E --> F
    F --> G["Ingestion ×3 💸"]
```

### Why does a line saying "nothing" cost so much?

A single line costs very little. The problem is the multiplication. Take the chattiest Logic App, with 24 hours of data:

| Factor | Value | Where it comes from |
|---|---|---|
| Runs per day | ~11,500 | two workflows called every 30 seconds |
| Dispatches per run | ~19 | the runtime handles every action, every trigger and the run's bookkeeping as separate jobs, and every job goes through the dispatcher |
| Rows per dispatch | 2 | one `Executing` and one `Executed`, plus about one dependency to storage, where the runtime keeps the job queue |
| Weight per row | ~1.2 KB | the message is about 70 bytes, the rest is the fixed columns of every Application Insights row: role, instance, operation id, SDK version, custom properties |

The back-of-the-envelope math matches what's measured:

- 11,500 runs × 19 dispatches ≈ **218,000 dispatches** a day, exactly the number of `Executing` rows found;
- 218,000 × 2 rows × ~1.15 KB ≈ **500 MB a day** of traces alone, to which about 300 MB of dependencies to storage are added;
- multiplied across all the Logic Apps, you get to about **2.6 GB a day**.

And the cherry on top: most of those dispatches last **0–2 ms**. The runtime checks the queue, finds nothing to do and writes it down. In practice we were paying 1.2 KB to read *"I executed nothing in 0 ms"*. 🔍

> A row's weight is not the message. On Application Insights every row drags along quite a few fixed columns: even a 70-character log weighs more than a KB. When you estimate a cost, measure with `estimate_data_size(*)` instead of looking at the text length.
{: .prompt-tip }

## The solution

### 1. Silencing the dispatcher in `host.json`

The main fix is one line of configuration, the same for all the Logic Apps:

```json
{
  "version": "2.0",
  "extensionBundle": {
    "id": "Microsoft.Azure.Functions.ExtensionBundle.Workflows",
    "version": "[1.*, 2.0.0)"
  },
  "logging": {
    "logLevel": {
      "Function.WorkflowDispatcher": "Warning"
    }
  }
}
```

It removes the dispatcher's `Executing/Executed` lines and leaves the runs, the actions and the `trackedProperties` intact, which the monitoring workbooks need.

### 2. Lowering the Functions' noise

In the scheduler, which is a .NET isolated Function, two smaller interventions:

- the `System.Net.Http.HttpClient` logs moved to Warning: every call to a workflow wrote its own "start request / end request" lines;
- the polling logs ("I checked, there's nothing") moved to Debug.

```csharp
builder.Logging.AddFilter("System.Net.Http.HttpClient", LogLevel.Warning);
```

### 3. Estimating the savings honestly

Before applying everything, I did the math with a range, because not everything was certain:

| Intervention | Worst case | Best case |
|---|---|---|
| Logic Apps' dispatcher at Warning | ~€143/month | ~€208/month |
| `HttpClient` at Warning in the scheduler | ~€24/month | ~€24/month |
| Polling logs at Debug | ~€7/month | ~€14/month |
| Superfluous OpenTelemetry metrics (GC, Kestrel) | ~€10/month | ~€24/month |
| **Total** | **~€185/month** | **~€270/month** |

The reason for the range on the dispatcher: the level filter definitely removes the traces. I wasn't sure it also removed the **dependencies to storage** made by the same dispatcher, because the runtime might record them anyway. In the worst case they stay.

> The savings count per GB removed, regardless of the 5 free GB: those 5 GB are already "consumed" by the baseline, and every GB less is worth the full price.
{: .prompt-info }

## The effects

A few days later, before other interventions, the workspace was at around **2.5 GB a day**: less than half of the peak. I don't attribute the whole drop to `host.json`, because in the meantime other things had changed too, such as the frequency of some crons. But the main item is gone.

- ✅ **One line of config, no line of code** for the biggest item. The Logic Apps' deploy did the rest.
- ✅ **Runs, actions and `trackedProperties` intact**: the workbooks noticed nothing.
- ✅ **We know where every GB comes from**, with the queries above. Next time the bill goes up, it takes 10 minutes to understand why.
- ⚠️ **The extension bundle range is a choice.** `[1.*, 2.0.0)` brings fixes and news without doing anything, but it also brings new behaviors, like this one. Narrowing the range gives more control, but means following updates by hand. For now we left it as it is: the lesson is more *"keep an eye on ingestion"* than *"pin the versions"*.
- ⚠️ **Volume follows frequency.** Everything grows in proportion to runs: a scheduler every 30 seconds in dev generates thousands of empty runs a day, and each one leaves a trail of telemetry. Slowing down the crons in dev is the single most effective intervention, if dev doesn't need that responsiveness.
- ⚠️ **A daily cap on the dev workspace** is an economic safety net. Careful though: when it kicks in, you stop collecting logs until the next day, so it's not a substitute for filters.
- ⚠️ **Quite a lot remained**: 2.5 GB a day is a lot for a dev. The second round, with a filter directly on ingestion, is [the next post](/en/posts/log-analytics-on-a-diet-with-workspace-transformations/).

## TL;DR

> Log Analytics ingestion tripled with no deploy on our side: the Logic App Standard extension bundle (`[1.*, 2.0.0)`) brought a runtime that logs every `WorkflowDispatcher` at Information, about 2 million rows a day, almost all "nothing to do in 0 ms". Fix: `"Function.WorkflowDispatcher": "Warning"` in `host.json`, plus `HttpClient` at Warning and polling at Debug in the Functions. Moral: cost is runs × rows × weight per row, and the weight of an App Insights row is not the message. Measure with `Usage` and `estimate_data_size(*)`, and put a daily cap on dev workspaces. ✅
{: .prompt-tip }
