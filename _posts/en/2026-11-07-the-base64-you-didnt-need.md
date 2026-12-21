---
title: "The base64 you didn't need (and the credentials I thought I'd lost)"
date: 2026-11-07 00:00:00 +0100
categories: [DevOps, Security]
tags: [github-actions, secrets, azure, entra-id, azure-from-the-field]
mermaid: true
ref: il-base64-che-non-ti-serviva
---

# The base64 you didn't need (and the credentials I thought I'd lost)

Confession: I started out with a wrong idea, and luckily it got blocked. This is the story of an old "trick" for reading secrets from a pipeline, why it's pointless, and what to actually do when you think you've lost some credentials. 🙃

## The problem

A classic spine-chilling scenario: an Azure service principal used by a GitHub Actions pipeline. The `clientSecret` is in GitHub Secrets, it's been working for months, but **the plain-text value is written down nowhere** and we don't remember where it was noted. Worse: we don't know for sure *who else* uses that same app registration, so regenerating the secret is scary — we risk breaking unknown consumers.

The first idea, the laziest: "the secrets are already in there, in the pipeline. I'll have the pipeline print them again and recover them". The plan was a workflow that would `echo` the secrets and show them to me in the logs.

It doesn't work. And the reason it doesn't work is exactly the reason the idea was wrong from the start.

## The analysis

### GitHub masks secrets in the logs

GitHub Actions records every value marked as a secret in a list of strings to mask. When one of those strings would show up in the run's logs, it gets replaced with `***`. So:

```yaml
- run: echo "${{ secrets.MY_SECRET }}"
```

doesn't print the value in the logs, it prints `***`. It's not a smart filter for "looks like a password": it's a textual match on the exact value of the secret.

And here the temptation of the old trick kicks in. If masking is a match on the exact string, you just need to **transform** the string — typically with a base64 encoding — and the log shows something GitHub no longer recognizes as a secret, but that anyone reading the logs can then decode back.

```mermaid
flowchart LR
    A["plain-text secret"] --> B{"does it end up in the logs?"}
    B -- "direct echo" --> C["GitHub recognizes it<br/>→ ***"]
    B -- "after a transformation" --> D["GitHub no longer recognizes it<br/>→ readable value 💥"]
```

Let's call it by its name: it's not "recovering a secret", it's **exfiltrating it**. A pipeline that does this is, in fact, the real tool of an attack, regardless of the intention of whoever writes it. Anyone with read access to the run's logs walks away with a production credential. That's why it's not something to build — not even "just on a branch", not even "just for me".

> Actions' secret masking is not a strong security measure: it's a net for accidents, not a wall against someone who really wants to extract the value. Treat anyone with write access to the workflows as someone who can read the secrets. Real protection lies in permissions, environments with approval and rotation, not in the `***`.
{: .prompt-warning }

### But above all: those values weren't secrets

The most instructive part is a different one. Looking at the five "secrets" I wanted to recover, four weren't secrets at all:

| Value | Is it a secret? |
|---|---|
| `AZURE_CLIENT_ID` | No, it's a public identifier of the app registration |
| `AZURE_TENANT_ID` | No, it identifies the Entra ID tenant |
| `AZURE_SUBSCRIPTION_ID` | No, it's the subscription id |
| name of a resource (e.g. App Configuration) | No, it's a name |
| `AZURE_CLIENT_SECRET` | **Yes**, this one is |

They had ended up in GitHub Secrets out of convenience, but `clientId`, `tenantId` and `subscriptionId` appear everywhere: in the portal, in logs, in config files. There was nothing to "recover": all it took was asking Azure for them.

```bash
# current tenant and subscription
az account show --query '{tenantId: tenantId, subscriptionId: id}' -o table

# client id of the app registration, searched by name
az ad app list --display-name "<app-registration-name>" \
  --query "[].{name: displayName, clientId: appId}" -o table
```

Only the `clientSecret` remained. And that one, by its nature, **can't be read back from anywhere**: Azure shows it to you once, at creation time, and then keeps only its hash. You can't pull it out of Azure or (cleanly) out of GitHub. So the right question wasn't "how do I read it back", but "how do I get a new one without breaking anything".

## The solution

A lost secret value can't be recovered: you add a new one **alongside** the existing one, without invalidating it.

```bash
az ad app credential reset \
  --id "<app-id>" \
  --append \
  --display-name "rotation-<yyyy-mm>" \
  --years 1
```

The flag that changes everything is `--append`: it adds a new credential and **leaves the existing ones alive**. Without `--append`, the command wipes all the existing credentials — and that's where unknown consumers break.

The path therefore becomes:

1. `--append` a new secret, with a sensible expiry date;
2. put the new value in GitHub Secrets (that's the only time you see it: save it in the right place right away);
3. check that the pipeline runs with the new credential;
4. **only afterwards**, and only when you know who uses the app, remove the old credentials.

To find out who uses it, the list of active credentials and their dates help reconstruct the picture:

```bash
az ad app credential list --id "<app-id>" \
  --query "[].{keyId: keyId, start: startDateTime, end: endDateTime}" -o table
```

and the service principal's sign-ins in Entra ID show where the authentications really come from, before you detach anything.

## The effects

- ✅ **No production credential ended up in plain text in a log.** The secret value was never "recovered": it was replaced.
- ✅ **Zero downtime for unknown consumers**, thanks to `--append`: the old credentials stay valid until I decide to remove them.
- ✅ **Four values out of five were already available** from Azure: there was no secret to recover, just some confusion about what is really sensitive.
- ⚠️ **Putting non-secret identifiers among the secrets has a hidden cost**: GitHub masks them anyway, so then in the pipeline you read `***` even when you'd need the plain value for a diagnostic log. Better to keep them as regular variables.
- ⚠️ **A lost credential is a process symptom**, not just a technical incident: if nobody knows who uses an app registration, the real problem is the lack of an inventory and of a managed expiry, not the secret itself.
- ⚠️ **The rotation has to be completed.** Leaving the old credential around "for safety" forever defeats the rotation: give yourself a date to remove it, once the consumers are mapped.

## TL;DR

> Doing an `echo` of a secret in a pipeline prints `***`; the only way to really see it is to get around the masking with an encoding — which is exfiltration, not recovery, and must not be done. But you usually don't need it: `clientId`, `tenantId` and `subscriptionId` **are not secrets** and can be read from Azure. The `clientSecret`, on the other hand, can never be read back: if you've lost it, use `az ad app credential reset --append` to add a new one alongside without invalidating the existing consumers, then clean up when you know who uses the app. ✅
{: .prompt-tip }
