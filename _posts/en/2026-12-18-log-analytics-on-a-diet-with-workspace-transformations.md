---
title: "Log Analytics on a diet: throwing logs away before they arrive (without throwing away the errors)"
date: 2026-12-18 00:00:00 +0100
categories: [Azure, Monitoring]
tags: [log-analytics, data-collection-rules, kql, bicep, logic-apps, costs, azure-from-the-field]
mermaid: true
ref: log-analytics-a-dieta-con-le-workspace-transformation
---

# Log Analytics on a diet: throwing logs away before they arrive (without throwing away the errors)

In the [previous post](/en/posts/log-analytics-bill-tripled/) we silenced the Logic Apps' dispatcher and the dev workspace dropped from 5.3 to about 2.5 GB of logs a day. Better, but still a lot for an environment with no users.

The second round started from a mysterious resource found in the monitoring resource group, with a name like `discard-...-traces`. Nobody really knew what it was. Spoiler: it was the right thing, just done halfway. 🔍

## The problem

In the resource group there was a resource that didn't exist in the repo's Bicep files. Taking a look:

- it was a **Data Collection Rule** of type `WorkspaceTransforms`;
- it was attached to the Log Analytics workspace as the **default rule**, hence active;
- a colleague had created it from the portal the day before, precisely to cut costs.

A DCR of this type is a filter **on ingestion**: everything that arrives in the workspace goes through a KQL query before being saved, and the discarded rows never end up in the tables. So they aren't paid for as ingestion.

The rule did two things:

```sql
// AppTraces: drop all of the scheduler's traces
source
| where AppRoleName != '<scheduler-function-name>'
```

```sql
// AppRequests: drop the most frequent successful Logic App actions
source
| where not(
    (Success == true or ResultCode in ("Succeeded", "200"))
    and Name in ("Initialize_variables", "List_Files", "For_each_File", "Did_we_find_anything" /* ... 19 actions */)
)
```

Did it work? Yes. But it raised three questions:

1. **It wasn't in the IaC.** A portal is handy, but a rule that decides what we see in the logs can't live only there.
2. **What happens to the errors?** The rule on the scheduler throws away *everything*, errors included.
3. **Does it break anything?** We have about ten monitoring workbooks that read exactly those tables.

## The analysis

### How much it was already cutting

First of all: measure. Comparing the hours before and after the rule's creation:

| Table | Before | After | Reduction |
|---|---|---|---|
| `AppTraces` | ~60 MB/h | ~33.5 MB/h | **−44%** |
| `AppRequests` | ~46.5 MB/h | ~15 MB/h | **−68%** |
| **Total** | ~2.5 GB/day | ~1.2 GB/day | **−54%** |

A useful detail: the filter is **not instantaneous**. In our case, both at creation and at every change, the rows stopped arriving about **an hour later**. If you make a change and five minutes later you still see the "forbidden" logs, it doesn't mean you got something wrong. ☕

> According to the documentation, if a transformation discards more than 50% of a table's data, the part beyond 50% is billed as *data processing*. It costs a lot less than ingestion, but it's not free. I haven't verified it on the invoice: factor it in.
{: .prompt-info }

### Where the weight is now

With the filters already active, I redid the breakdown by app and table. The Logic Apps were still worth about **1 GB a day**, almost three quarters of the workspace:

| Table (Logic Apps only) | MB/day | Do the workbooks read it? |
|---|---|---|
| `AppTraces` | ~616 | **No** |
| `AppRequests` | ~285 | **Yes**, everywhere: `trackedProperties`, outcome, action names |
| `AppDependencies` | ~130 | **No**, only the Functions' ones |

The reason is always frequency: 16 workflows every 30 seconds make about 46,000 runs a day, almost all empty. Each one still writes 3 traces of ~3.7 KB (dispatched, start, end) plus one request per action.

The right-hand column is the important part. Before proposing a filter I took the queries of **all the workbooks** and checked which tables, apps and actions they really read. That's where you find out whether a filter is harmless or breaks a dashboard.

And indeed: the already active rule was breaking a table in a workbook. It counted the warehouses processed starting from the **successful** `List_Files`, which the filter discarded. The column showed zero, and nobody had noticed.

### The golden rule: never throw away an error

The question I was asked, rightly, was: *"but in case of error what happens? Do I still log?"*

It depends on how you write the filter. The criterion we adopted:

- a rule can only discard **successful** rows (`Success == true`) or rows below **Warning** (`SeverityLevel < 2`, where 0 = Verbose and 1 = Information);
- `AppExceptions` is never touched;
- if a rule doesn't meet the criterion, it's an explicit, documented choice.

The rule on the scheduler, which throws everything away, is exactly one of these exceptions: on that app in dev we don't care about anything, and we left it like that, written in black and white in the README.

```mermaid
flowchart LR
    A[Incoming row] --> B{Error or warning?<br/>Success == false<br/>or SeverityLevel ≥ 2}
    B -- yes --> K[Kept ✅]
    B -- no --> C{Does a workbook<br/>read it?}
    C -- yes --> K
    C -- no --> D{High-volume noise?}
    D -- yes --> X[Discarded 🗑️]
    D -- no --> K
```

## The solution

### 1. Bringing the rule into Bicep

The DCR is a normal ARM resource. If you declare in Bicep a resource with **the same name in the same resource group**, on the first deploy it comes under the template's control: no import needed.

```bicep
type transformDefinition = {
  @description('Workspace table, e.g. Microsoft-Table-AppTraces.')
  stream: string
  @description('KQL applied to every incoming row. The input is called source.')
  transformKql: string
}

param dataCollectionRuleName string
param location string = resourceGroup().location
param logAnalyticsWorkspaceName string
param transforms transformDefinition[]

resource workspace 'Microsoft.OperationalInsights/workspaces@2022-10-01' existing = {
  name: logAnalyticsWorkspaceName
}

var workspaceDestinationName = replace(workspace.properties.customerId, '-', '')

resource dataCollectionRule 'Microsoft.Insights/dataCollectionRules@2023-03-11' = {
  name: dataCollectionRuleName
  location: location
  kind: 'WorkspaceTransforms'
  properties: {
    destinations: {
      logAnalytics: [
        {
          name: workspaceDestinationName
          workspaceResourceId: workspace.id
        }
      ]
    }
    dataFlows: [for transform in transforms: {
      streams: [transform.stream]
      destinations: [workspaceDestinationName]
      transformKql: transform.transformKql
    }]
  }
}
```

The queries live in separate `.kql` files, loaded by the `.bicepparam`. They read much better than JSON strings, and a list of actions is easy to review in diffs:

```bicep
using 'data-collection-rules.bicep'

param dataCollectionRuleName = '<dcr-name>'
param logAnalyticsWorkspaceName = '<workspace-name>'

param transforms = [
  { stream: 'Microsoft-Table-AppTraces',       transformKql: loadTextContent('transforms/app-traces.kql') }
  { stream: 'Microsoft-Table-AppRequests',     transformKql: loadTextContent('transforms/app-requests.kql') }
  { stream: 'Microsoft-Table-AppDependencies', transformKql: loadTextContent('transforms/app-dependencies.kql') }
]
```

Tables that aren't listed are ingested as they are.

The **link to the workspace**, on the other hand, I left out of the Bicep. It's the workspace's `defaultDataCollectionRuleResourceId` property, and managing it would mean declaring the whole workspace, with the risk of overwriting its sku, retention and the rest. As long as the rule's name doesn't change, the link stays valid. The pipeline just **checks** that the workspace still points to the rule and warns if it doesn't.

> A workspace accepts **only one** DCR of type `WorkspaceTransforms`. All the filters have to go in the same rule: if two teams create one each, the last one to be attached wins.
{: .prompt-warning }

The whole thing lives in a folder of its own, with a dedicated pipeline: automatic what-if on push, deploy behind the environment's approval. The rule lives in a different resource group from the apps', and it made no sense to tie it to their release cycle.

### 2. Two quirks of the what-if

- **The destination name always shows up as "changed".** The what-if can't compute in advance a value that depends on a property of the workspace (`customerId`). After the first deploy I checked: the name stayed identical. It's noise.
- **The what-if doesn't validate the KQL.** The syntax is only checked at deploy time. The good news: if the query is wrong the deploy fails and the previous rule stays in force, so you don't risk losing logs. The bad news: you find out late.

### 3. Simulating the filter on real data before the deploy

Since the what-if says nothing about the logic, before every change I ran the condition **in reverse** on the last 24 hours of real data: what would be discarded, how much it weighs, and above all whether any warning or error ends up in it.

```sql
AppTraces
| where TimeGenerated > ago(1d)
| extend Discarded = AppRoleName startswith '<logic-app-prefix>' and SeverityLevel < 2
| summarize
    Rows = count(),
    MB = sum(estimate_data_size(*)) / 1024 / 1024,
    WarningsOrErrors = countif(SeverityLevel >= 2)
    by Discarded
```

If in the `Discarded == true` row the `WarningsOrErrors` column isn't zero, the filter is wrong. Easy, but it's the step that gives you the peace of mind to press *deploy*.

For example, the filter on a Function's ASP.NET Core routing traces, over the last 24 hours:

| | Rows | MB | Warning or above |
|---|---|---|---|
| Discarded | 100,190 | 90.2 | **0** |
| Kept | 80,219 | 62.0 | 11, that is all of them |

### 4. The new rules

With the numbers in hand, these were the rules added:

```sql
// app-traces.kql (after the existing rules)
| where not(
    AppRoleName == '<bridge-function-name>'
    and tostring(Properties.CategoryName) startswith 'Microsoft.AspNetCore'
    and SeverityLevel < 2
)
| where not(
    AppRoleName startswith '<logic-app-prefix>'
    and SeverityLevel < 2
    and not(tostring(Properties.EventName) == 'WorkflowRunEnd'
            and tostring(Properties.status) !contains 'Succeeded')
)
```

```sql
// app-dependencies.kql
source
| where not(AppRoleName startswith '<logic-app-prefix>' and Success == true)
```

```sql
// app-requests.kql (after the list of actions)
| where not(
    AppRoleName startswith '<logic-app-prefix>'
    and Success == true
    and (Name startswith 'For_each' or Name startswith 'Filter_' or Name startswith 'List_')
)
```

Two traps met along the way:

- **The Logic Apps' traces don't have `CategoryName`**, but `Category`. The first breakdown by category came out empty because of this. Always look at a real row before writing the filter.
- **`Properties.status` contains the quotes** (`"Succeeded"` with double quotes inside the value), so an `==` doesn't work. Hence the `contains`.

The `WorkflowRunEnd` with a status other than `Succeeded` are kept explicitly because, in a week of data, there wasn't a single failed run: I couldn't see at what level the end of a failed run arrives, and I didn't want to take it for granted. In any case the failure also remains in `AppRequests`, where failed actions are recorded at Error level (this one, yes, verified).

### 5. Fixing the workbook instead of giving up on the filter

For the workbook table that counted the successful `List_Files`, the alternative was to remove `List_Files` from the filter. We did the opposite: we changed the workbook. The column that counted the warehouses processed now counts the **skipped** ones, that is, the failed listings, which the filter keeps. A two-line diff in the workbook's JSON, and the data became even more useful.

## The effects

Simulated on the last 24 hours, the new rules are worth:

| Rule | Discarded per day | Errors or warnings lost |
|---|---|---|
| Logic App traces below Warning | ~610 MB | 0 |
| Successful Logic App dependencies | ~128 MB | 0 (the 2 failed ones stay) |
| Successful `For_each*`, `Filter_*`, `List_*` actions | ~83 MB | 0 |

About **820 MB a day** less, on a workspace that was ingesting about 1.2 GB after the first filter.

> These are estimates made on the previous 24 hours' data. At the time of writing the last rules are committed but the deploy is waiting for approval: I don't have the measured "after" yet, and I'm not making it up.
{: .prompt-warning }

- ✅ **The rule is in the repo**: every filter has a diff, a review and a README that says what it discards, what it keeps and why.
- ✅ **No errors lost** (with one deliberate, documented exception), verified with the simulation before every deploy.
- ✅ **No redeploy of the apps**: you intervene in one place instead of touching the `host.json` of ten or so Logic Apps.
- ✅ **The workbooks were checked one by one**, and the one that the first filter had silently broken works now.
- ⚠️ **Changes made from the portal will be overwritten.** From now on the rule gets changed in the repo. The whole team has to be told, including whoever had created it.
- ⚠️ **The filter isn't immediate**: about an hour, in our experience. Check the effect without rushing.
- ⚠️ **You save ingestion, not telemetry.** The apps keep producing and sending those logs, and the data processing beyond 50% discarded is billed. The "clean" fix remains lowering the log levels at the source; the DCR is the fast, centralized fix.
- ⚠️ **A filter is a hypothesis about what isn't needed.** Today the workbooks don't read the Logic Apps' traces; tomorrow someone might write a query that looks for them and find nothing. The folder's README is there for that.

## TL;DR

> A Data Collection Rule of type `WorkspaceTransforms` filters logs **before** they're saved in Log Analytics, so before you pay for them. We brought it into Bicep (same resource, same name: no import), with the queries in `.kql` files loaded with `loadTextContent` and the link to the workspace only verified, not managed. Golden rule: discard only successful rows or rows below Warning, and check first which data the workbooks read. The what-if doesn't validate the KQL, so simulate the condition on the last 24 hours of real data. Result: from ~2.5 to ~1.2 GB a day with the original rule, and another ~820 MB a day estimated with the new rules. ✅
{: .prompt-tip }
