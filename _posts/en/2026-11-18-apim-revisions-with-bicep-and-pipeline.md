---
title: "APIM revisions, managed by the pipeline (one folder = one API)"
date: 2026-11-18 00:00:00 +0100
categories: [Azure, APIM]
tags: [apim, api-management, revisions, bicep, azure-devops, ci-cd, azure-from-the-field]
mermaid: true
ref: apim-revisioni-con-bicep-e-pipeline
---

# APIM revisions, managed by the pipeline (one folder = one API)

Azure API Management revisions are a nice feature until someone manages them by hand. Then you end up with dev having revisions **1 and 3** (where did 2 go?), different API names across environments, and a Logic App `sig` or two committed in plain text. ☕

This is the story of how we took revisions out of people's hands (and out of the portal) and gave them to a pipeline, with one precise goal: **adding a new API has to mean adding a folder, and nothing else**.

## The problem

Two twin APIM instances, dev and prd, **Consumption** tier. Comparing them read-only, a few things turned up that make you wrinkle your nose:

- **Revisions created by hand** from the portal: in dev an API had revisions 1 and 3, without 2. Numbers decided by eye, with no logic thread.
- **Inconsistent naming:** the same API had different ids in the two environments. Any script or automated deploy trips over it.
- **Wrong `serviceUrl`s** that did no harm only because a `set-backend-service` policy overwrote them: a time bomb if someone removes that policy.
- **Secrets in plain text:** the Logic Apps' `sig`s were in the backend URL and in the policies, so in git.
- **A "copied" pipeline:** the existing pipeline file extended a template from another repo and used nonexistent variable groups. It didn't even start.

It all boils down to one question: **how do I release a new API, or a new version of an API, in a repeatable and safe way, on two environments?**

## The analysis

### How revisions really work

In APIM each revision is a copy of the API, identified as `api-name;rev=N`. Only one revision at a time is **current**: it's the one that answers at the normal URL. The others are reached by appending `;rev=N` to the path.

This gives you two interesting things for free:

- **immediate rollback**: the old revisions stay there, and going back just means making the previous one current;
- **closed-door testing**: you can try `;rev=N` while users keep using the current one.

The problem is only *who* decides the number N and *when* a revision becomes current. As long as a person does it from the portal, you're back to revisions 1 and 3.

### The two questions that decide everything

**1. Who picks the revision number?**

| | How it works | Pros | Cons |
|---|---|---|---|
| **A. "last + 1"** | the pipeline reads the highest revision from APIM and uses that +1, **per environment** | tidy numbers (1, 2, 3…) | dev and prd can have different numbers, because dev is released more often |
| **B. build number** | the revision takes the `Build.BuildId` | same number in all environments | high numbers with gaps (1534, 1601…) |

We chose **A**. The number misalignment between dev and prd is solved by writing the build number and the commit in each revision's *release note*: that way, looking at a revision, you always know which release it corresponds to.

**2. When does the revision become current?**

This is where the discussion was longest, because it's the difference between a safe deploy and one that can bring production down. The initial idea, nice on paper:

1. deploy revision N as **not current** (the normal URL keeps serving N-1);
2. automated test on N via `;rev=N`;
3. only if deploy and test pass, N becomes current;
4. cleanup of old revisions.

```mermaid
flowchart TD
    A[Push to main] --> B[Compute revision N<br/>from APIM, per environment]
    B --> C[Deploy N as<br/>not current]
    C --> D{Deploy succeeded?}
    D -- no --> X[Current stays N-1<br/>users untouched ✅]
    D -- yes --> E[N becomes current<br/>release note: build + commit]
    E --> F[Cleanup: keep the last 10]
```

In the end we simplified: **no automated test, the revision becomes current as soon as the deploy succeeds.** The flow stays per environment — dev becomes current at the end of its stage, prd at the end of its own (after approval). The automated test remains something that can be added tomorrow, but I didn't want to sell it as already done.

> The "current only at the end of the deploy, per environment" choice has an effect worth understanding: dev and prd are **independent**. Dev moves to the new version right away, prd only after approval, which may arrive days later. The alternative "everything current only at the end of the pipeline" keeps the two environments aligned, but blocks dev until someone approves prd. For us that's worse.
{: .prompt-info }

## The solution

### Shared templates, folders per API

The "a new API = a folder" promise is achieved by writing the logic **only once** in shared templates, and leaving each API with just its files:

```text
pipelines/
  templates/        # validate, deploy-dev, deploy-prd: written once
  scripts/          # revision computation, "set current", deploy
APIM/
  <MyApi>/v1/
    azure-pipelines.yml     # short: trigger on its folder
    params/dev.bicepparam
    params/prd.bicepparam
    swagger + policy
```

Adding an API means adding `APIM/<MyApi>/`, merging, and the pipeline starts. In Azure DevOps there's still one manual step the first time: registering the pipeline and creating the environments.

> I had considered a single pipeline for the whole repo, which spots the changed folders on its own: zero configuration for new APIs. I discarded it because the "which folders changed" logic is fragile and, if you touch two APIs together, they end up in a single run with a single approval for prd. A mini-pipeline per API costs one extra manual step, once, but keeps runs, history and approvals separate.
{: .prompt-tip }

### Bicep does little, the pipeline does the rest

A deliberate choice: Bicep **only deploys the revision**. Switching to current and cleanup are done by the pipeline with `az rest`, in the same job. That way the revision number (`apiRevision`) disappears from the `.bicepparam` files — the pipeline computes it and passes it to the template:

```bicep
resource api 'Microsoft.ApiManagement/service/apis@2023-05-01-preview' = {
  parent: apim
  name: '${apiId};rev=${apiRevision}'   // e.g. my-api-v1;rev=2
  properties: {
    apiRevision: string(apiRevision)
    apiVersionSetId: versionSet.id
    isCurrent: false                     // the pipeline makes it current afterwards
    path: apiPath
    // ...
  }
}
```

### Computing the number, with its edge cases

The script that reads the highest revision is simple, but the edge cases are the ones that get you. They have to be handled and tested:

- the API **doesn't exist yet** → N = 1 (ARM answers `200` with an empty list, not a `404`);
- revisions **with gaps** (1 and 3) → the last is 3, the next is 4;
- the list **paginated** over several pages;
- **numeric** comparison, not textual (`10 > 9`, not `"10" < "9"`).

Two bugs found in review, useful to know:

```powershell
# WRONG: PowerShell reads $revision?api as a single nonexistent variable
$uri = "...;rev=$revision?api-version=2023-05-01-preview"
# RIGHT: delimit the variable
$uri = "...;rev=${revision}?api-version=2023-05-01-preview"
```

Without those braces **no revision would ever have become current**, and the deploy would have failed on every run. The other bug: an `az` warning (like the new-version notice) ended up in the JSON to be parsed and broke the computation. Both now have a test.

> On `az` commands that return JSON to be read in a pipeline: isolate the output from warnings. A `--only-show-errors`, or a parse that tolerates non-JSON lines, avoids intermittent failures that are hard to understand.
{: .prompt-warning }

### Validate that publishes the what-if in the Summary

The validation stage runs on every branch: build, computation of the next revision and **what-if on dev and prd**, touching nothing. The stage has two twin jobs, `Validate dev` and `Validate prd`, which use the same template and only change the environment's parameters:

```yaml
# validate-steps.yml — a single file, two environments
parameters:
  - name: environment      # dev | prd
  - name: serviceConnection
  - name: resourceGroup
  - name: apimName
  - name: apiFolder

steps:
  - task: AzureCLI@2
    displayName: Build, next revision, what-if (${{ parameters.environment }})
    inputs:
      azureSubscription: ${{ parameters.serviceConnection }}
      scriptType: pscore
      scriptPath: pipelines/scripts/Invoke-ApiDeployment.ps1
      arguments: >-
        -Mode WhatIf
        -Environment ${{ parameters.environment }}
        -ApiFolder '${{ parameters.apiFolder }}'
        -SubscriptionId $(subscriptionId)
        -ResourceGroup ${{ parameters.resourceGroup }}
        -ApimName ${{ parameters.apimName }}
        -TemplateFile $(templateFile)
```

The same script serves what-if and deploy: only `-Mode` changes. The what-if part runs `az deployment group what-if`, converts the JSON into a Markdown table and publishes it in the Azure DevOps Summary with `##vso[task.uploadsummary]`, so whoever approves sees what would change without opening the logs:

```powershell
# Publishes a Markdown file on the build's Summary page (no-op outside Azure Pipelines)
function Publish-Summary([string] $Name, [string] $Markdown) {
    if (-not $env:TF_BUILD) { return }
    $dir  = if ($env:AGENT_TEMPDIRECTORY) { $env:AGENT_TEMPDIRECTORY } else { [IO.Path]::GetTempPath() }
    $file = Join-Path $dir "$Name.md"
    Set-Content -LiteralPath $file -Value $Markdown -Encoding utf8
    Write-Host "##vso[task.uploadsummary]$file"
}

if ($Mode -eq 'WhatIf') {
    $json = Join-Path ([IO.Path]::GetTempPath()) "whatif-$Environment-$PID.json"
    $md   = [IO.Path]::ChangeExtension($json, '.md')
    az deployment group what-if @common --no-pretty-print --output json | Set-Content -LiteralPath $json
    # ConvertTo-WhatIfSummary turns the JSON into a "Create/Modify/Delete" table
    & "$PSScriptRoot/ConvertTo-WhatIfSummary.ps1" -WhatIfJsonPath $json -OutputPath $md `
        -Title "What-if $Environment" -ApiId $apiId -Revision $revision
    Publish-Summary "whatif-$Environment" (Get-Content -LiteralPath $md -Raw)
    return
}
```

The result in the Summary is one section per environment:

```text
## What-if prd
API `my-api-v1` - revision 1
Resource changes: 8 to create, 1 to ignore.
| Create | apis/my-api-v1 |
| Create | backends/my-api-v1-... |
...
```

> Note the `--no-pretty-print --output json`: the "pretty" colored what-if is unreadable by a script, and ANSI coloring pollutes the parsing. Plain JSON is the only reliable format to turn into a table.
{: .prompt-tip }

### Why the what-if on prd matters as much as the one on dev

Here's the point that tends to slip away. The value of this pipeline **depends entirely on prd being structurally identical to dev.** If the two environments diverge, "I try it in dev and then approve prd" becomes a lie: what you validated in dev no longer tells you anything about what will happen in prd.

The initial comparison between the two environments had shown it concretely:

- **different API ids** between dev and prd for the same API: a script that works in dev points to the wrong resource in prd;
- **operations present on only one side** (one in dev, two in prd): prd's current exposes endpoints you never tested in dev;
- **wrong `serviceUrl`s in prd**, masked by a policy: as long as the policy is there nobody notices, but it's silent drift;
- **leftover resources in dev** (an orphaned backend, named value and product) that no policy uses.

That's why the what-if runs on **both** environments already in the validation stage, not just before the prd deploy:

- the dev what-if shows what would change in dev;
- the prd what-if, in parallel, shows what would change in prd **with the same files**;
- if the two tables diverge unexpectedly — resources created on one side only, changes that aren't there on the other — it's the signal that the environments have drifted apart, and you see it *before* approving.

The script also keeps a small explicit guard: it refuses to start if an environment's `.bicepparam` points to an APIM that isn't the expected one, so you don't accidentally deploy dev's parameters on the prd instance.

```powershell
if ($parameters.apimName.value -ne $ApimName) {
    throw "apimName in $paramsFile is '$($parameters.apimName.value)', expected '$ApimName' for $Environment"
}
```

> The operating rule: the **differences between dev and prd must live only in the `.bicepparam` files** (backend URLs, JWT audience, tenant, IP filter), never in the API's structure. Everything else — operations, policies, version set, names — must be identical, otherwise the dev what-if is no proof for prd. A prd what-if that creates resources that already exist in dev is a red flag: something was done by hand on one side only.
{: .prompt-warning }

## The effects

The pilot went all the way to the real deploy on dev, and the pattern was then used to bring a real production API with 57 operations under the pipeline.

- ✅ **A new API = a folder.** The common logic is written once; the dev deploy is automatic from `main`, prd behind approval.
- ✅ **Tidy revision numbers**, computed by the pipeline and no longer by hand. The gaps (1 and 3) don't repeat.
- ✅ **Rollback without a pipeline:** the revisions stay in APIM, you make the previous one current from the portal. Cleanup keeps the last 10.
- ✅ **If the deploy fails, the current stays the previous one:** users see nothing.
- ✅ **`sig` out of git** and correct backend: secrets go in named values or Key Vault, not in the URL.
- ⚠️ **Two simultaneous runs can compute the same N.** The defense is an **Exclusive lock** on the two ADO environments: it has to be set by hand, and if you forget, a double run overwrites the same revision.
- ⚠️ **Resources shared between revisions** (backend, named value, product, subscription) change immediately, even before the new revision becomes current. It's a property of APIM revisions, not a bug: a backend change reaches the current sooner than planned. Worth documenting well.
- ⚠️ **The what-if doesn't validate everything.** The Azure DevOps YAML schema and certain Consumption tier constraints only show up on the real run. And a local what-if is not a deploy: confirmation only comes in the pipeline.
- ⚠️ **One doubt stayed open for a long time:** whether redeploying the subscription **regenerates its keys**. The what-if flagged it as *Modify*, not as recreation, so the keys *probably* stay — but "probably" isn't "verified". It's only confirmed by looking after the second real deploy, and until I've seen it I haven't taken it for granted.

## TL;DR

> APIM revisions managed by hand lead to numbers with gaps and misaligned environments. We gave them to a pipeline: number computed as "last + 1" per environment, revision deployed by Bicep as **not current**, made current only if the deploy succeeds, rollback left to the old revisions and cleanup to the last 10. Common logic in the templates, each API is just a folder with swagger, policy and one `.bicepparam` per environment. Watch out for: concurrency between runs (Exclusive lock), resources shared between revisions that change immediately, and `az` warnings polluting the JSON. ✅
{: .prompt-tip }
