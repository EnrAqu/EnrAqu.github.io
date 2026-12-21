---
title: "One Bicep to rule them all"
date: 2026-10-12 00:00:00 +0200
categories: [Azure, Bicep]
tags: [bicep, iac, logic-apps, key-vault, app-settings, modules, azure-from-the-field]
mermaid: true
ref: un-bicep-per-domarli-tutti
---

> *One Ring to rule them all…*

Tolkien was talking about rings, but I think he'd have understood on the spot the dilemma of anyone writing Bicep: **one template per resource**, or **a single template** that governs them all through modules? 💍

In this post I tell a real case: eleven Logic App Standard instances governed by a single template. I also talk about when the Ring saves you, when it turns you into Gollum, and about a change that with eleven separate templates I would have had to make eleven times. ☕

## The problem

The project is a logistics integration: eleven Logic App Standard instances, one for each direction of the flows (outbound and inbound towards the various partners, plus a few dedicated flows). They share the same Workflow Standard plan and the same storage account for `AzureWebJobsStorage`.

The IaC structure looks like this:

```text
infra/
├── logic-app/
│   ├── logic-app.bicep          # the Ring: one entry point for all the Logic Apps
│   ├── logic-app.bicepparam     # the list of the eleven apps
│   └── modules/
│       └── logic-app.bicep      # what ONE Logic App looks like
├── function-app/                # same pattern for the Function Apps
└── shared/modules/              # modules used by more than one family
    ├── union-app-settings.bicep
    └── keyvault-access-policy.bicep
```

Each app in the `.bicepparam` was described like this:

```bicep
param logicApps = [
  {
    name: '<logic-app-1-name>'
    hostId: '<host-id-1>'
  }
  {
    name: '<logic-app-invoices-name>'
    hostId: '<host-id-invoices>'
  }
  // ... nine more
]
```

Just `name` and `hostId`. The module had a single `appSettings` variable with the platform settings (`APP_KIND`, `AzureWebJobsStorage`, `WEBSITE_CONTENTSHARE`, `AzureFunctionsWebHost__hostid`, App Insights and friends), **the same for all sites**.

Then the invoices Logic App arrived. Its workflows read their configuration with `@appsetting(...)` inside `parameters.json` and `connections.json`: twelve keys between the SFTP connection, a function key and the flow's parameters. The template had no place to put them.

And here comes the temptation of every tired Hobbit: *"Let's make a separate `logic-app-invoices.bicep`, copy the module and add the settings. Ten minutes and done."* 🙃

## The analysis

Before giving in to temptation, it's worth comparing the two approaches.

```mermaid
flowchart TB
    subgraph A["One template per app"]
        A1["invoices.bicep"] --> R1["Invoices Logic App"]
        A2["outbound-1.bicep"] --> R2["Outbound 1 Logic App"]
        A3["... nine more files"] --> R3["..."]
    end
    subgraph B["One Ring + modules"]
        P["logic-app.bicepparam<br/>(list of apps)"] --> E["logic-app.bicep"]
        E --> M["modules/logic-app.bicep"]
        M --> S1["Invoices Logic App"]
        M --> S2["Outbound 1 Logic App"]
        M --> S3["... nine more"]
    end
```

### One template per app

| ✅ Pros | ⚠️ Cons |
|---|---|
| Each file reads on its own, no jumping between modules | The common logic gets **copied** N times, and the copies drift apart |
| The *blast radius* is small: a mistake breaks a single app | A fix (security, naming, settings) has to be applied N times, and sooner or later you forget one |
| Fast, targeted deploys on a single app | Shared rules (for example host ID ≤ 32 characters) stay in the heads of the people who know them, not in the code |
| Clear ownership if different apps belong to different teams | "Identical" apps stop being identical without anyone noticing |

### One Ring + modules

| ✅ Pros | ⚠️ Cons |
|---|---|
| **A single definition** of what a Logic App looks like: fixes are made once | A mistake in the module hits **all** the apps |
| Adding an app means adding an entry to the `.bicepparam` | The deploy touches everything, and the `-WhatIf` is longer to read |
| Shared rules become code: decorators, validations, guards | "Sauron" risk: the module bloats with `if`s and flags until it's unreadable |
| The list of apps is also their documentation | There are ARM limits to keep an eye on (for example 800 resources per template) |

### When the Ring turns you into Gollum

The module approach isn't free. There's only one warning sign: **the resources governed by the Ring are no longer really of the same species.** If every app needs a different `if` branch, different extra resources or a different lifecycle (one changes every day, another once a year), you're forcing eleven different things into a single shape.

And this is where the project's structure shows its idea: **it isn't one Ring for the whole realm.** There's one entry point per family (Logic App, Function App, Key Vault…), and the truly common modules live in `shared/modules`. After all, even Sauron had handed out nineteen other rings. 💍

> The rule I use: **same species → same Ring.** If two resources differ only by *parameters*, they go in the same template. If they differ by *structure*, they deserve a separate entry point, which can still reuse the shared modules.
{: .prompt-tip }

### The invoices case

The invoices Logic App is of the same species as the others: same plan, same storage, same platform settings, same identity. Only **a few configuration values** change, so the difference is in parameters, not in structure. No fork: the Ring has to be extended.

First I took the exact list of keys from the workflow project files:

```bash
grep -oh "@appsetting('[^']*')" parameters.json connections.json | sort -u
```

| Family | Examples | Where the value goes |
|---|---|---|
| Flow configuration | `InvoicePrefix`, `resourceGroupName`, `subscriptionId`, name of the called Function App | in plain text in the `.bicepparam` |
| SFTP connection | `Sftp_sshHostAddress`, `Sftp_portNumber`, `Sftp_username`, `Sftp_rootDirectory`… | in plain text in the `.bicepparam` |
| Secrets | `Sftp_password`, `azureFunctionOperation_functionAppKey` | **Key Vault reference**, never in plain text |

Then three design decisions:

1. **Object, not array.** In the `.bicepparam` a `{ key: value }` reads much better than a list of `{ name: ..., value: ... }`.
2. **Optional.** The other ten apps must not change by a single comma.
3. **Platform settings are untouchable.** If a setting of a single app has the same name as a platform one, the deploy must **fail**. An `AzureWebJobsStorage` overwritten by mistake on an app that shares storage with ten others is not a bug you want to discover in production. ⚠️

The third point is precisely an advantage of the Ring. With eleven separate templates, "platform settings are untouchable" would be a recommendation in the README. With a single module it becomes **a rule in the code**, valid for all.

## The solution

### 1. The `.bicepparam`

Only the app that needs it gets the `appSettings` block. Secrets are Key Vault references:

```bicep
var vaultName = '<key-vault-name>'

param logicApps = [
  {
    name: '<logic-app-1-name>'
    hostId: '<host-id-1>'
    // no appSettings: it only gets the platform ones
  }
  {
    name: '<logic-app-invoices-name>'
    hostId: '<host-id-invoices>'
    appSettings: {
      InvoicePrefix: '<file-prefix>'
      invoiceFunctionAppName: '<function-app-name>'
      Sftp_sshHostAddress: '<sftp-host>'
      Sftp_portNumber: '22'
      Sftp_username: '<sftp-user>'
      // ...
      Sftp_password: '@Microsoft.KeyVault(VaultName=${vaultName};SecretName=<sftp-password-secret-name>)'
      azureFunctionOperation_functionAppKey: '@Microsoft.KeyVault(VaultName=${vaultName};SecretName=<function-key-secret-name>)'
    }
  }
]
```

Key Vault references don't require new permissions: the sites already have a system-assigned identity, `keyVaultReferenceIdentity` and a `get`/`list` access policy on the vault. This one too, by the way, is defined **only once** in the entry point, with a single call to the shared module for all the identities.

### 2. The entry point

One line is enough, thanks to the safe-access operator:

```bicep
module logicAppSites 'modules/logic-app.bicep' = [for app in logicApps: {
  name: 'la-${app.hostId}'
  params: {
    logicAppName: app.name
    hostId: app.hostId
    additionalAppSettings: app.?appSettings ?? {}
    // ...
  }
}]
```

`app.?appSettings` returns `null` if the property isn't there, and `?? {}` turns it into an empty object.

### 3. The module, with the guard

The old `appSettings` variable becomes `platformAppSettings`, and the new parameter arrives:

```bicep
@description('Extra settings for this site ({ name: value }). Platform settings cannot be overridden.')
param additionalAppSettings object = {}
```

Then the collision check:

```bicep
var platformAppSettingNames = map(platformAppSettings, s => toLower(s.name))
var overriddenPlatformSettingNames = filter(
  map(items(additionalAppSettings), item => item.key),
  key => contains(platformAppSettingNames, toLower(key))
)

// No assert: accessing a property that doesn't exist makes the deploy fail,
// and the property name becomes the error message.
var checkedAdditionalAppSettings = empty(overriddenPlatformSettingNames)
  ? additionalAppSettings
  : { none: true }['additionalAppSettings must not override platform app settings, remove: ${join(overriddenPlatformSettingNames, ', ')}']
```

Yes, it's a hack. 🙃 In the Bicep version I use (0.41) I didn't find a stable `assert`, and `@allowed` can't reference variables. Indexing an object with a nonexistent key makes the ARM evaluation fail, and the error message contains the key. So the key **is** the message.

Finally the merge, which goes to the overlay with `union()` from the [post about the redeploy that wipes app settings](/en/posts/redeploy-wipes-app-settings/):

```bicep
var desiredAppSettings = union(
  toObject(platformAppSettings, s => s.name, s => s.value),
  checkedAdditionalAppSettings
)
```

That overlay is a module in `shared/modules` too, used by both Logic Apps and Function Apps: one fix written once and two families protected.

### Verification

- `bicep build` and `bicep build-params` pass, and in the compiled JSON the extra settings show up **only** on the invoices app.
- `-WhatIf` against Azure runs without errors. One resource shows up as *unsupported*: the Key Vault access policy, whose properties depend on the identities' principal IDs. I haven't checked whether it was already so before the change, so I'm calling it neither guilty nor innocent.

## The effects

On the approach:

- ✅ The change touched **three files** (entry point, module, `.bicepparam`) instead of creating a twelfth template nearly identical to the others.
- ✅ The next app with dedicated settings requires no code: an `appSettings` block in the `.bicepparam` is enough.
- ✅ Shared rules (host ID, platform settings, overlay of existing settings) are **code**, not oral tradition.
- ⚠️ The price is the blast radius: a mistake in the module hits eleven apps. That's why `-WhatIf` has to be run **before** every deploy, not when you remember.
- ⚠️ Today the deploy takes them all along. If you needed to update just one, a filter parameter on the list would be the natural mitigation. I haven't implemented it: so far there's been no need.

On the change:

- ✅ **Zero secrets** in the `.bicepparam`: password and function key are Key Vault references.
- ✅ The other ten apps stay **exactly** as they were.
- ⚠️ The guard fires **at deploy time**, not at compile time: `bicep build-params` accepts a collision without batting an eye. I haven't yet seen it fail on a real deploy, so I don't take the exact format of the message for granted.
- ⚠️ The error message is **cryptic** (Azure will say a property doesn't exist). The "no override" rule needs to be written in the README too.
- ⚠️ Key Vault references want the secrets to **actually exist** in the vault. If they're not there, the error arrives at runtime, not at deploy.
- ⚠️ While searching the repo for the values, an SFTP password **in plain text** turned up in the `.bicepparam` of a Function App. It was out of scope and ended up on the list of things to fix. Every refactoring is also a free inspection. 🔍

## TL;DR

> Same species → same Ring. If your resources differ only by parameters, use **one entry point with one module** and a list in the `.bicepparam`, not N copied templates. You write fixes and rules once, and a new resource is one line of configuration. The price is the blast radius, and you pay it with `-WhatIf`. In the real case, giving dedicated settings to just one Logic App out of eleven cost an optional `appSettings`, `app.?appSettings ?? {}` and a guard that protects the platform settings. The twelfth copied template was never born. 💍
{: .prompt-tip }
