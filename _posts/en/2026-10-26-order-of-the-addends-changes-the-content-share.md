---
title: "Changing the order of the addends changes the content share"
date: 2026-10-26 00:00:00 +0100
categories: [Azure, Bicep]
tags: [bicep, iac, azure-functions, azure-files, incident, azure-from-the-field]
mermaid: true
ref: l-ordine-degli-addendi-cambia-il-content-share
---

# Changing the order of the addends changes the content share

In primary school they taught us that changing the order of the addends doesn't change the sum. Bicep wasn't in class that day. 🙃

This is the story of a PR that added four Function Apps to a list and, the next day, left a handful of the ones that **were already there** stranded. Nobody had touched their code or their configuration: they had simply moved a few positions in an array.

## The problem

The context: about twenty Function Apps in production, across two regions, deployed from **a single Bicep template** that loops over an array of parameters. Each element of the array is an app: name, settings, database, metrics. An IaC pipeline deploys first to one region and then to the other.

One day the PR arrives that adds four new apps. It inserts them **in the middle of the list**, next to the apps of the same family, because that's tidier. Review ok, merge, the pipeline starts.

Then this happens:

- in the first region, **30 seconds** after the Functions deploy, APIM starts answering `503` on several backends;
- in the second region the symptoms arrive **hours later**, in the middle of the night;
- the affected apps stop executing, but there's no exception or stack trace anywhere. The host is alive, the functions are not there;
- we notice the next morning, about 21 hours after the first `503`. ☕

And the strangest detail: **each app recovers at the exact moment someone redeploys its code**. Not with a restart, but with a redeploy.

## The analysis

### The package lives in the share

The apps run with `WEBSITE_RUN_FROM_PACKAGE=1`. In this mode the code's zip package is saved under `data/SitePackages`, in the app's `/home`. On this plan `/home` is an **Azure Files share** on the storage account, and the name of that share is decided by the `WEBSITE_CONTENTSHARE` app setting.

So, if you change `WEBSITE_CONTENTSHARE`, the app ends up pointing to a **new, empty** share. At the first restart it doesn't find the package, loads 0 functions and just sits there in silence. A code redeploy uploads the zip into the new share again, and indeed that's what puts the app back on its feet.

What remained was to understand why `WEBSITE_CONTENTSHARE` had changed.

### The culprit is `index`

The single Function's module computed it like this:

```bicep
// single-function.bicep
WEBSITE_CONTENTSHARE: '${functionAppName}-${index}'
WEBSITE_RUN_FROM_PACKAGE: '1'
```

And `index` came from the main template's loop:

```bicep
// main-functions.bicep
module functions 'single-function.bicep' = [for (functionName, index) in functionNames: {
  name: 'fa-${functionName.Name}-${index}'
  params: {
    functionAppName: '<prefix>-${functionName.Name}-<region>-<env>'
    index: index   // 👈 the position in the array
    // ...
  }
}]
```

So the share name was tied to the **app's position in the list**. The four new apps, inserted in the middle, pushed forward everything that came after:

| App | Index before | Index after | Share |
|---|---|---|---|
| the first four in the list | 0–3 | 0–3 | unchanged ✅ |
| `<app-store>` | 4 | 7 | new, empty 💥 |
| `<app-products>` | 8 | 12 | new, empty 💥 |
| `<app-stock-1>` | 9 | 13 | new, empty 💥 |
| `<app-stock-2>` | 10 | 14 | new, empty 💥 |
| `<app-prices>` | 13 | 17 | new, empty 💥 |

On the second region's storage account, the shares with the new suffixes turned out to have been created **right during the pipeline run**. The numbers in the table match exactly what you get by comparing the list before and after the PR.

And here the post about the [app settings wiped by the redeploy](/en/posts/redeploy-wipes-app-settings/) comes in handy again: settings are applied with `union(current, desired)`, and if a key is in the template, **the template wins**. The new `WEBSITE_CONTENTSHARE` therefore overwrote the old one without anyone noticing.

```mermaid
flowchart TD
    A["PR: 4 new apps<br/>inserted in the middle of the array"] --> B["The following apps<br/>change index"]
    B --> C["WEBSITE_CONTENTSHARE =<br/>app-name + index<br/>changes value"]
    C --> D["union(): the template wins,<br/>the setting gets overwritten"]
    D --> E["The app points to a<br/>new, empty share"]
    E --> F["At restart: no package<br/>in data/SitePackages"]
    F --> G["0 functions loaded,<br/>APIM answers 503"]
    G --> H["Code redeploy:<br/>the zip lands in the new share ✅"]
```

### What doesn't add up (yet)

Honesty first: the cause is **backed by the data, but not 100% proven**.

- **The delay in the second region.** Writing the app settings restarts the app immediately, and that explains the 30 seconds in the first region. The same restart should have hit the second one too, but instead the symptoms arrived hours later. "Instances that are already running keep going until they get recycled" is a hypothesis, but it doesn't entirely fit the code. I don't take it for granted.
- **I haven't seen the empty share with my own eyes.** I had no access to the storage data plane. The definitive proof would be checking that `data/SitePackages` is missing from the new share and present in the old one.
- **Another change went out in the same run**: the storage account went from `Storage` to `StorageV2`. Normally the upgrade has no downtime and doesn't touch the shares, so it's a weak suspect. It still needs to be named and ruled out, not ignored.

There are also two cheap checks that can confirm or dismantle the theory:

1. the **first four apps**, which didn't change index, should have **no** `503` after the run. If they do, the explanation is wrong or incomplete;
2. in the **development and test environments** the same index shift had gone through a few days earlier. Where nobody had redeployed the code, the symptom should be the same.

> When a diagnosis "adds up", the temptation is to stop looking. The points that don't add up have to be written down in black and white, along with the test that would close them. Otherwise at the next incident you start from a certainty you didn't have.
{: .prompt-info }

## The solution

### The temptation: remove the index

The most obvious fix seems to be this:

```bicep
WEBSITE_CONTENTSHARE: functionAppName   // no more index
```

And it's **exactly the same incident**, just bigger: it changes the share name of **all** the apps at once, and all of them point to a new, empty share. 💥

> Any change to the computation of `WEBSITE_CONTENTSHARE` on existing apps is equivalent to moving them to an empty share. If you really have to do it, it must be accompanied by a code redeploy of all the apps right afterwards.
{: .prompt-danger }

### The real fix: a hand-fixed index

The idea is to separate the **share name** from the **position in the array**. Each app declares its own `ContentShareIndex`, initialized with the value it uses **today**, so the next deploy doesn't move anything.

In the `.bicepparam` files:

```bicep
param functionNames = [
  {
    Name: '<app-1>'
    ContentShareIndex: 0
    AppSettings: {}
    // ...
  }
  {
    Name: '<app-2>'
    ContentShareIndex: 1
    AppSettings: {}
    // ...
  }
]
```

In the main template the array becomes **typed**, so the field is mandatory:

```bicep
type functionDefinition = {
  Name: string
  @description('Fixed suffix of WEBSITE_CONTENTSHARE. Never change it for an existing app.')
  @minValue(0)
  ContentShareIndex: int
  AppSettings: object
  // ...
}

param functionNames functionDefinition[]
```

If someone adds an app without `ContentShareIndex`, the build stops before touching Azure:

```text
BCP035: ... missing the following required properties: "ContentShareIndex"
```

Then there's the opposite mistake: two apps with the same index would end up **on the same share**, which would be a different but equally nasty incident. So I add a check for duplicates:

```bicep
var contentShareIndexes = map(functionNames, f => f.ContentShareIndex)
var duplicatedContentShareIndexes = filter(
  union(contentShareIndexes, []),   // union with [] = distinct values
  i => length(filter(contentShareIndexes, j => j == i)) > 1
)

module functions 'single-function.bicep' = [for (functionName, index) in functionNames: {
  name: 'fa-${functionName.Name}-${index}'
  params: {
    // ...
    contentShareIndex: empty(duplicatedContentShareIndexes)
      ? functionName.ContentShareIndex
      : fail('Duplicated ContentShareIndex in functionNames: ${string(duplicatedContentShareIndexes)}')
  }
}]
```

And in the Function's module:

```bicep
WEBSITE_CONTENTSHARE: '${functionAppName}-${contentShareIndex}'
```

The loop's `index` stays, but only in the ARM deployment names, where it does no harm.

> I did the negative test on the missing field, and the build fails as expected. The duplicates check, on the other hand, uses `fail()` and only fires at deploy time on Azure, so I haven't yet seen it really fail. It needs to be verified on the first run in development.
{: .prompt-warning }

### Before the merge: what-if

Since I deduced the initial values from the list's current order, before the merge a **what-if** on production is needed, in both regions:

```bash
az deployment group what-if \
  --resource-group <rg-name> \
  --template-file Functions/main-functions.bicep \
  --parameters Functions/Parameters/functions-prd.bicepparam
```

The expected result is **no change to `WEBSITE_CONTENTSHARE`** on any app. If one shows up, it means the value on Azure is different from what I thought (maybe someone fixed it by hand during the incident) and that app's `ContentShareIndex` needs to be aligned with the real value.

### The rules for the team

The three rules are simple:

1. **New app**: put it wherever you like in the list and give it the **first free number** (18, 19, …).
2. **Removed app**: its number is **not reused**.
3. **Existing app**: its number is **never changed**.

### The backdrop: why we noticed after 21 hours

The fix addresses the cause, but the incident also revealed a hole in monitoring:

- on the Functions there was **no alert**: the metrics module was there, but all the apps had `MetricSettings: []`;
- the APIM alert only checked failed events towards Event Hub, not request errors;
- Application Insights' **Smart Detector** (*Failure Anomalies*) **had fired** six minutes after the first `503`, with severity 3. No action group attached, so nobody saw it. 🙃

The proposal: an APIM alert that fires when a backend has at least 10 requests with at least 20% `5xx` in 5 minutes, for two consecutive evaluations. Simulated on the logs of those days, it would have fired **a few minutes after the deploy**, and in the previous 18 hours it gave no false positives. It gets deployed **separately**, not with the Functions pipeline, so that adding an alert doesn't risk touching the apps again.

## The effects

- ✅ The **array order no longer matters**: you can insert, move and group the apps as you like without changing anyone's share.
- ✅ Errors become **loud and early**: a missing index breaks the build, a duplicate index blocks the deploy before it starts.
- ✅ The first deploy after the fix **moves nothing**, because the indexes are initialized with the current values (provided the what-if confirms it).
- ⚠️ It's a **rule to respect**, not an absolute guarantee: the template prevents a missing or duplicate index, but doesn't prevent someone from changing the number of an existing app. The `@description` says so, and the review has to say so too.
- ⚠️ The cause is **very likely but not entirely proven**: the delay in the second region remains unexplained, and the empty share wasn't seen directly.
- ⚠️ The fix doesn't touch monitoring. Without an alert and an action group, you'll discover the next silent problem the day after, again.

## TL;DR

> If `WEBSITE_CONTENTSHARE` depends on the `index` of a Bicep loop, adding an app **in the middle** of the array changes the share of all the ones after it. With `WEBSITE_RUN_FROM_PACKAGE=1` the package lives in that share, so the apps restart on an empty share with 0 functions until you redeploy the code. Pin a `ContentShareIndex` per app with the current values, make it mandatory with a type, block duplicates with `fail()` and check with what-if that nothing changes. And hook that Smart Detector up to someone. 🔔
{: .prompt-tip }
