---
title: "WEBSITES_ENABLE_APP_SERVICE_STORAGE: the boolean that hides your functions"
date: 2026-10-09 00:00:00 +0200
categories: [Azure, Functions]
tags: [azure-functions, acr, docker, app-service, containers, bicep, azure-from-the-field]
mermaid: true
ref: websites-enable-app-service-storage
---

# WEBSITES_ENABLE_APP_SERVICE_STORAGE: the boolean that hides your functions

Some bugs show up one at a time, politely. And then there are the ones that arrive as a pair, one hiding behind the other, like a matryoshka doll. This is one of those: a Function App on an ACR image, a Bicep redeploy and two stacked problems. The second one was caused by a boolean I hadn't even set.

## The problem

After a redeploy, a Function App (Linux container, image on ACR) showed up as **Running** in the portal, but `/admin/host/status` answered **503**. The usual "the light is on but nobody's home".

Digging in, it turned out there were two troubles, one after the other.

**Trouble #1: the container didn't start.** In the Docker log:

```
ImagePullUnauthorizedFailure
```

The image existed, and so did the tag. The app simply had no way to authenticate against the registry: no `DOCKER_REGISTRY_SERVER_*` among the app settings. I had set them by hand in the past, and the Bicep redeploy had swept them away (because they had never been in the Bicep). Yes, it's exactly the problem I talked about in [The redeploy that wipes your app settings](/en/posts/redeploy-wipes-app-settings/): this Function App, however, hadn't yet moved to the module with the `union`. The cobbler's children go barefoot, in other words. 👞

After putting `DOCKER_REGISTRY_SERVER_URL`, `_USERNAME` and `_PASSWORD` back (the ACR admin credentials, I wanted password authentication) and restarting the app: the container finally starts. `Site started`, `WarmUpProbeSucceeded`, applause.

**Trouble #2: the container starts, but there's no trace of any function.** `az functionapp function list` returned an empty list. The new log said the host had loaded **0 functions** and was using default settings instead of the image's `host.json`.

Strange, because it was the same image that, a few minutes earlier, in a previous start, did load the functions.

## The analysis

Comparing the logs of the "good" runs with the "bad" one, the difference was this: in the good runs the host read the image's `host.json`, in the bad one it didn't. Something was **mounting something on top of `/home/site/wwwroot`**.

The Dockerfile copies the published app right there (`AzureWebJobsScriptRoot=/home/site/wwwroot`). If the platform mounts persistent storage on `/home`, that mount **covers** whatever the image put in that folder. The host looks in `wwwroot`, finds nothing: no `host.json`, no `functions.metadata`, no functions.

The culprit is `WEBSITES_ENABLE_APP_SERVICE_STORAGE`, which controls exactly this:

- **`true`**: App Service mounts persistent storage (an Azure Storage share, shared across instances) on `/home`. Files survive restarts. The flip side is that the mount **shadows** everything the image has in `/home`.
- **`false`**: no mount. `/home` is the container's filesystem, so what's in the image is what counts. The filesystem, though, is ephemeral: whatever you write at runtime is gone at restart.

```mermaid
flowchart TD
    A["Image: /home/site/wwwroot contains the app"] --> B{"WEBSITES_ENABLE_APP_SERVICE_STORAGE"}
    B -- "true" --> C["Azure Storage share mounted on /home<br/>hides the image's wwwroot"]
    C --> D["The host loads 0 functions"]
    B -- "false" --> E["No mount: the image's wwwroot counts"]
    E --> F["The host loads 5 functions"]
```

In my case the setting was **not set** after the redeploy, and the log showed the persistent mount in action. What exactly the platform does when the value is missing may depend on the app type and the platform, so I don't take a default for granted: the only certain thing is that *not* setting it left me with a covered wwwroot.

## The solution

Set it explicitly to `false` and restart:

```bash
az functionapp config appsettings set \
  --name <function-app-name> \
  --resource-group <resource-group> \
  --settings WEBSITES_ENABLE_APP_SERVICE_STORAGE=false
```

Right after the restart, all 5 functions showed up. The litmus test: a POST with an empty body to one of the endpoints answered

```
400 {"error":"The 'correlationid' header is required."}
```

which, for a function, is the polite way of saying "I'm alive and I'm rejecting your sloppy request". 🎉

Cost of the choice: `/home` is no longer persistent. That's perfectly fine for me, because the state of these functions lives in a storage account, SFTP and Oracle, and telemetry goes to Application Insights (it requires `APPLICATIONINSIGHTS_CONNECTION_STRING`). The only logs I lose are Kudu's under `/home/LogFiles`; Docker and platform startup logs keep working.

## The effects

- ✅ The host reads the image's `host.json` and loads the functions: what's in ACR is what runs.
- ✅ Predictable behavior across environments: no "ghost" files from a persistent storage getting in the way.
- ⚠️ After every deploy it's worth checking that the settings survived. Trust is good, `az functionapp config appsettings list` is better.

> **Fixes made by hand aren't fixes.** Both corrections (registry settings and this flag) lived only on the app. The next deploy that overwrites the app settings wipes them again. They need to be written into the Bicep module: the flag as `'false'`, and the registry credentials with `listCredentials()` or as secure parameters, never the password in plain text in a `.bicepparam`.
{: .prompt-warning }

## TL;DR

> Function on an ACR image + `WEBSITES_ENABLE_APP_SERVICE_STORAGE` not set to `false` = risk of the persistent storage on `/home` covering your `wwwroot`, and the host starting with **0 functions**. Set it to `false` explicitly, **in Bicep**, not just by hand. The you of the next redeploy says thanks. ☕
{: .prompt-tip }
