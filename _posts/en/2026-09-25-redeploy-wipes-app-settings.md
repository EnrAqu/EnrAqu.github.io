---
title: "The redeploy that wipes your app settings"
date: 2026-09-25 00:00:00 +0200
categories: [Azure, Bicep]
tags: [bicep, iac, app-service, logic-apps, azure-functions, azure-from-the-field]
mermaid: true
ref: redeploy-cancella-app-settings
---

# The redeploy that wipes your app settings

You know that moment when you run a "harmless" Bicep deploy, just to add one parameter, and half an hour later someone messages you that a flow no longer starts? Yeah. This post is about that moment, and how to stop living it. ☕

## The problem

I have a group of Logic Apps (Standard) deployed by a PowerShell script that runs `New-AzResourceGroupDeployment` against a Bicep template. All in **incremental** mode, the default one, the "relaxed" one, the one that "surely won't touch anything you don't declare".

The question I asked myself before yet another deploy was simple: *does this script overwrite the app settings already on the Logic App?*

Short answer: **yes. All of them.**

## The analysis

The trick lies in a distinction the documentation doesn't exactly shout at you:

- Incremental mode **leaves alone the resources that aren't in the template**.
- But a resource that **is** in the template gets **replaced** with whatever you declare.

My module declared the site like this:

```bicep
resource logicApp 'Microsoft.Web/sites@2023-12-01' = {
  name: logicAppName
  // ...
  properties: {
    siteConfig: {
      appSettings: appSettings   // 👈 the culprit
    }
  }
}
```

And `siteConfig.appSettings` doesn't get "merged": the site's PUT replaces **the whole list**. So after the deploy you're left with:

- the platform settings that the template computes (`AzureWebJobsStorage`, `WEBSITE_CONTENTSHARE`, App Insights and friends);
- the ones written in the `.bicepparam`.

And **everything else disappears**:

- settings added by hand from the portal ("come on, I'll add it on the fly and move it into Bicep later" 🙃);
- settings created by other deploys, for example the workflow one, with the connections and the flows' parameters.

The apps most at risk were exactly the ones with no custom settings in the `.bicepparam`: on the first deploy they would have ended up with only the platform settings.

```mermaid
flowchart LR
    A["App settings on Azure<br/>(platform + manual + workflow)"] --> B{"Bicep deploy with<br/>siteConfig.appSettings"}
    B --> C["Site PUT:<br/>the list gets replaced"]
    C --> D["Only platform<br/>+ .bicepparam remain"]
    D --> E["Manual and workflow settings: gone 💨"]
```

## The solution

For Function Apps I had already solved the same problem with a small module that does a **union** between the current settings and the desired ones. I applied the same pattern to the Logic Apps.

The shared module is tiny:

```bicep
// shared/modules/union-app-settings.bicep
param appSettings object
param currentAppSettings object
param siteName string

resource site 'Microsoft.Web/sites@2022-09-01' existing = {
  name: siteName
}

resource siteconfig 'Microsoft.Web/sites/config@2022-09-01' = {
  name: 'appsettings'
  parent: site
  properties: union(currentAppSettings, appSettings)
}
```

And in the site module:

1. **I removed `appSettings` from `siteConfig`**, because that was the PUT wiping everything.
2. **I added the overlay module**, passing it the current settings read with `list()`:

```bicep
module appSettingsOverlay '../../shared/modules/union-app-settings.bicep' = {
  name: 'as-${logicAppName}'
  params: {
    siteName: logicApp.name
    appSettings: desiredAppSettings
    currentAppSettings: list(resourceId('Microsoft.Web/sites/config', logicApp.name, 'appsettings'), '2023-12-01').properties
  }
}
```

`desiredAppSettings` holds the platform settings plus the ones from the `.bicepparam`, converted from an array to an object with `toObject()`. The `list()` on the site also gives you an implicit dependency, so the overlay runs after the site exists.

The result is a `union(current, desired)`: if a key is in the template, **the template wins**; if it only exists on Azure, **it stays where it is**.

> Before running it on all the apps, try it on just one, and go through `-WhatIf` first. On arrays of app settings the ARM diff isn't the most readable thing, but it saves you from surprises.
{: .prompt-tip }

## The effects

- ✅ Settings added outside Bicep **survive** redeploys. No more flows that stop starting "for no reason".
- ✅ Function Apps and Logic Apps now follow **the same pattern**: one shared module, one behavior to remember.
- ⚠️ The union is **additive only**. If you remove a key from the `.bicepparam`, the deploy no longer deletes it from the app: you have to remove it by hand, for example with `az functionapp config appsettings delete`.
- ⚠️ On the **first creation** of a new app, the site is born without settings and receives them right after from the overlay. There's a small window in which it might not start, then it settles.
- ⚠️ It's not a license to make changes by hand. A setting that only lives in the portal is a setting someone will eventually forget. The union protects you from disaster, but the right home is still Bicep.

## TL;DR

> In incremental mode, a resource declared in the template gets replaced, and `siteConfig.appSettings` replaces **the whole** list. Take it out of `siteConfig`, read the current settings with `list()` and apply `union(current, desired)` on `Microsoft.Web/sites/config/appsettings`. Your redeploys will stop wiping the slate clean. 🧹
{: .prompt-tip }
