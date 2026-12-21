---
title: "Approve the deploy you actually saw (what-if + GitHub environment)"
date: 2026-11-28 00:00:00 +0100
categories: [Azure, DevOps]
tags: [github-actions, bicep, what-if, approvals, iac, azure-from-the-field]
mermaid: true
ref: approvare-il-deploy-che-hai-visto
---

# Approve the deploy you actually saw (what-if + GitHub environment)

"Approve the deploy." Ok, but approve *what*? In most pipelines, when you click "approve" you're giving the green light to something that will be **recompiled and recalculated** at deploy time, that is, to a template nobody has seen yet. Between what you looked at and what runs there's a leap of faith. 🙃

This is the story of how we removed that leap of faith: an incremental deploy from a single Bicep template, where a human approves **exactly** the diff that will run, no more, no less.

## The problem

The context: Azure infrastructure described in Bicep, deployed by GitHub Actions in **incremental** mode. A single template, parameterized per environment with `.bicepparam` files. The incremental deploy is handy — it only touches what has changed — but it has two uncomfortable faces:

1. **You don't know in advance what it will touch.** "Incremental" means ARM compares the template with the real state and changes the difference. But you only discover that difference *afterwards*, unless you look at it beforehand.
2. **The approval is blind.** The classic scheme — preview job, then deploy job behind an approval — usually recompiles the Bicep in the deploy job. So between the preview and the deploy things can change: a commit that landed in the meantime, a different `az bicep` version, a parameter resolved at runtime. You approve A, B runs.

And in an environment where we had already seen a redeploy [wipe the app settings](/en/posts/redeploy-wipes-app-settings/) and a loop index [shift the content shares](/en/posts/order-of-the-addends-changes-the-content-share/), "blindly approving an incremental deploy" was exactly the kind of risk we wanted to close.

## The analysis

### What the what-if gives you

`az deployment group what-if` compares the template with the real state and tells you, resource by resource, what would be **created, modified, deleted or left as is** — with, for modifications, the before → after value. It's the only way to answer "what really changes?" before changing it.

But on its own it's not enough. If the what-if runs in one job and the deploy in another one that recompiles everything, the what-if is just an indication, not a guarantee.

### The idea: approve an artifact, not an intention

The key point is to separate **what gets computed** from **what gets applied**, and to freeze the former:

```mermaid
flowchart TD
    A[Push / manual start] --> B[Preview job]
    B --> C["az bicep build + build-params<br/>→ template.json + params.json"]
    C --> D["what-if on those files<br/>→ published in the Summary"]
    D --> E["upload-artifact:<br/>the compiled JSONs"]
    E --> F{Approval<br/>GitHub environment}
    F -- approved --> G[Deploy job]
    G --> H["download-artifact:<br/>the SAME JSONs"]
    H --> I["az deployment group create<br/>on the same files"]
```

The preview job **compiles** the Bicep and the `.bicepparam` files into JSON, runs the what-if on them, and then **uploads those JSONs as an artifact**. The deploy job recompiles nothing: it **downloads the same JSONs** and applies them. What the reviewer approved is, byte for byte, what runs.

## The solution

### The preview job: compile, show, freeze

```yaml
jobs:
  preview:
    name: What-if
    runs-on: ubuntu-latest
    outputs:
      subscription-id: ${{ steps.resolve.outputs.subscription-id }}
      resource-group: ${{ steps.resolve.outputs.resource-group }}
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ env.REF }}
          persist-credentials: false

      - uses: azure/login@v2
        with:
          creds: ${{ secrets.AZURE_CREDENTIALS }}

      - name: Compile the Bicep and the parameters to JSON
        run: |
          set -euo pipefail
          az bicep build-params --file "$PARAM_FILE"    --outfile "$RUNNER_TEMP/params.json"   --only-show-errors
          az bicep build        --file "$TEMPLATE_FILE" --outfile "$RUNNER_TEMP/template.json" --only-show-errors

      - name: What-if (in the run's Summary)
        run: |
          set -euo pipefail
          az deployment group what-if -g "$RESOURCE_GROUP" \
            -f "$RUNNER_TEMP/template.json" -p "@$RUNNER_TEMP/params.json" \
            --exclude-change-types Ignore | tee "$RUNNER_TEMP/whatif.txt"
          {
            echo "## What-if"; echo; echo '```'; cat "$RUNNER_TEMP/whatif.txt"; echo '```'
          } >> "$GITHUB_STEP_SUMMARY"

      # The deploy job applies EXACTLY these files:
      # what the reviewer approves is what runs
      - name: Upload the compiled JSONs
        if: env.MODE == 'deploy'
        uses: actions/upload-artifact@v4
        with:
          name: compiled
          path: |
            ${{ runner.temp }}/template.json
            ${{ runner.temp }}/params.json
          retention-days: 7
```

Two details worth their weight in gold:

- **`--exclude-change-types Ignore`** removes from the what-if the noise of resources that exist in the resource group but aren't in the template: in incremental mode they aren't touched, so listing them is pointless. Only the real changes remain. A readable Summary is a Summary people actually read.
- **`--only-show-errors`** on the `az bicep` commands: `az` warnings would end up mixed into the output and, if you then parse it, break it. (A lesson learned the hard way elsewhere too.)

### The deploy job: download and apply, behind approval

```yaml
  deploy:
    name: Deploy
    needs: preview
    if: (inputs.mode || 'deploy') == 'deploy'
    runs-on: ubuntu-latest
    environment: <environment-name-with-approval>   # 👈 the gate is here
    steps:
      - name: Download the SAME compiled JSONs
        uses: actions/download-artifact@v4
        with:
          name: compiled
          path: ${{ runner.temp }}

      - uses: azure/login@v2
        with:
          creds: ${{ secrets.AZURE_CREDENTIALS }}

      - name: Deploy (incremental, on the approved files)
        run: |
          set -euo pipefail
          az deployment group create -g "$RESOURCE_GROUP" -n "deploy-$(date -u +%Y%m%d%H%M%S)" \
            -f "$RUNNER_TEMP/template.json" -p "@$RUNNER_TEMP/params.json" -o json
```

The line that makes all the difference is **`environment: <environment-name>`**. In GitHub, an *environment* can have a **required reviewers** *protection rule*: until a reviewer approves, the job stays paused and nothing runs. No code needed: it's a rule you configure once in the repo settings.

The result is that the reviewer, on the run page, sees the what-if Summary (what changes), and only then clicks "approve". And what runs is the artifact they saw, not a new compilation.

> The environment's approval applies to the **job**, not to the files. On its own it doesn't guarantee that the deploy uses the same bits as the what-if: that's guaranteed by passing the compiled JSONs along as an artifact. The two things together close the circle; either one alone leaves a crack.
{: .prompt-warning }

### "I only change what's needed": that's the incremental deploy, read properly

Here the title's point comes full circle. We deploy **from a single Bicep** that describes the whole environment, but we don't rewrite the whole environment on every run: ARM's incremental mode applies only the delta between template and real state. The what-if is the **advance reading of that delta**. So:

- if you change a single key in a `.bicepparam`, the what-if shows a single `Modify` line, and the deploy touches only that;
- if the what-if shows `Modify` or `Delete` on something you didn't expect, it's an alarm signal to understand **before** approving, not damage to discover afterwards.

### One more guard for side effects

The what-if tells you what changes *inside* the template. It doesn't tell you what breaks *outside*. In our case a resource had an external link (a workspace that had to point to a certain rule), and a deploy could leave it misaligned without the what-if saying anything. We added an explicit check that writes a **warning in the Summary** if that link is no longer valid:

```bash
if [ "${linked_id,,}" != "${expected_id,,}" ]; then
  echo "::warning::the external link is no longer valid: resource deployed but inactive"
  echo "> **Warning:** invalid link, the resource is inactive." >> "$GITHUB_STEP_SUMMARY"
fi
```

The what-if covers the template; custom checks cover what the template doesn't see.

## The effects

- ✅ **You approve the diff you saw.** The deploy applies the artifact compiled in the preview, not a later recompilation. No more "you approve A, B runs".
- ✅ **The what-if is at the top of the run page**, in the Summary: whoever approves doesn't have to dig through the logs.
- ✅ **The gate is a setting, not code:** the GitHub environment with *required reviewers* is configured once and applies to every run.
- ✅ **The incremental deploy stops being scary**, because you read its delta beforehand. An unexpected `Modify` gets stopped at approval.
- ⚠️ **The artifact has a validity window.** If days pass between preview and approval, Azure's real state may have changed under your feet, and the approved artifact no longer reflects reality. For sensitive changes it's worth rerunning the what-if right before approving.
- ⚠️ **The what-if is not omniscient.** Some properties it can't compute in advance and always flags as "to change" (typically values that depend on properties of other resources), and it doesn't see links to external resources. Custom checks remain necessary.
- ⚠️ **`environment` doesn't protect secrets by itself.** Required reviewers stop the job, but whoever has write access to the workflows can still exfiltrate a secret if you let them: real protection lies in the repo's permissions, not just in the approval gate.

## TL;DR

> In an incremental deploy from a single Bicep, "approve" often means giving the green light to a template that hasn't been compiled yet. The fix: the preview job compiles Bicep + `.bicepparam` into JSON, runs `az deployment group what-if` on them (with `--exclude-change-types Ignore` for readability) and **uploads those JSONs as an artifact**; the deploy job, behind the approval of a **GitHub environment with required reviewers**, downloads the **same** JSONs and applies them. That way you approve exactly the diff you saw. The what-if is the advance reading of the incremental delta — and for what the template doesn't see (external links), add custom checks that write to the Summary. ✅
{: .prompt-tip }
