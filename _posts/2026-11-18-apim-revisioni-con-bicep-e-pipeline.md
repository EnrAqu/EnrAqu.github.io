---
title: "Le revisioni di APIM, gestite dalla pipeline (una cartella = un'API)"
date: 2026-11-18 00:00:00 +0100
categories: [Azure, APIM]
tags: [apim, api-management, revisioni, bicep, azure-devops, ci-cd, azure-dal-campo]
mermaid: true
---

# Le revisioni di APIM, gestite dalla pipeline (una cartella = un'API)

Le revisioni di Azure API Management sono una bella feature finché qualcuno non le gestisce a mano. Poi ti ritrovi dev con le revisioni **1 e 3** (dov'è finita la 2?), nomi di API diversi tra ambienti, e qualche `sig` di Logic App committato in chiaro. ☕

Questa è la storia di come abbiamo tolto le revisioni dalle mani (e dal portale) e le abbiamo date a una pipeline, con un obiettivo preciso: **aggiungere una nuova API deve voler dire aggiungere una cartella, e basta**.

## Il problema

Due istanze di APIM gemelle, dev e prd, tier **Consumption**. Confrontandole in sola lettura sono saltate fuori un po' di cose che fanno storcere il naso:

- **Revisioni create a mano** dal portale: in dev un'API aveva le revisioni 1 e 3, senza la 2. Numeri decisi a occhio, senza un filo logico.
- **Naming incoerente:** la stessa API aveva id diversi nei due ambienti. Qualsiasi script o deploy automatico ci inciampa.
- **`serviceUrl` sbagliati** che non facevano danni solo perché una policy `set-backend-service` li sovrascriveva: una bomba a orologeria se qualcuno toglie quella policy.
- **Secret in chiaro:** i `sig` delle Logic App erano nell'URL del backend e nelle policy, quindi in git.
- **Una pipeline "copiata":** il file di pipeline esistente estendeva un template di un'altra repo e usava variable group inesistenti. Non partiva nemmeno.

Il tutto si riduce a una domanda: **come rilascio una nuova API, o una nuova versione di un'API, in modo ripetibile e sicuro, su due ambienti?**

## L'analisi

### Come funzionano davvero le revisioni

In APIM ogni revisione è una copia dell'API, identificata come `nome-api;rev=N`. Una sola revisione per volta è **current**: è quella che risponde all'URL normale. Le altre si raggiungono aggiungendo `;rev=N` al path.

Questo dà gratis due cose interessanti:

- **rollback immediato**: le revisioni vecchie restano lì, e tornare indietro vuol dire solo rendere current la precedente;
- **test a porte chiuse**: puoi provare `;rev=N` mentre gli utenti continuano a usare la current.

Il problema è solo *chi* decide il numero N e *quando* una revisione diventa current. Finché lo fa una persona dal portale, si torna alle revisioni 1 e 3.

### Le due domande che decidono tutto

**1. Chi sceglie il numero della revisione?**

| | Come funziona | Pro | Contro |
|---|---|---|---|
| **A. "ultimo + 1"** | la pipeline legge da APIM la revisione più alta e usa quella +1, **per ambiente** | numeri ordinati (1, 2, 3…) | dev e prd possono avere numeri diversi, perché in dev si rilascia più spesso |
| **B. numero di build** | la revisione prende il `Build.BuildId` | stesso numero in tutti gli ambienti | numeri alti e con buchi (1534, 1601…) |

Abbiamo scelto **A**. Il disallineamento dei numeri tra dev e prd si risolve scrivendo nella *release note* di ogni revisione il numero di build e il commit: così, guardando una revisione, sai sempre a quale rilascio corrisponde.

**2. Quando la revisione diventa current?**

Qui la discussione è stata la più lunga, perché è la differenza tra un deploy sicuro e uno che può far cadere la produzione. L'idea iniziale, bella sulla carta:

1. deploy della revisione N come **non current** (l'URL normale continua a servire la N-1);
2. test automatico sulla N via `;rev=N`;
3. solo se deploy e test passano, la N diventa current;
4. pulizia delle revisioni vecchie.

```mermaid
flowchart TD
    A[Push su main] --> B[Calcola revisione N<br/>da APIM, per ambiente]
    B --> C[Deploy di N come<br/>non current]
    C --> D{Deploy riuscito?}
    D -- no --> X[La current resta N-1<br/>utenti non toccati ✅]
    D -- sì --> E[N diventa current<br/>release note: build + commit]
    E --> F[Pulizia: tieni le ultime 10]
```

Alla fine abbiamo semplificato: **niente test automatico, la revisione diventa current appena il deploy riesce.** Il flusso resta per ambiente — dev diventa current alla fine del suo stage, prd alla fine del suo (dopo l'approvazione). Il test automatico resta una cosa che si può aggiungere domani, ma non volevo venderlo come già fatto.

> La scelta "current solo a fine deploy, per ambiente" ha un effetto da capire: dev e prd sono **indipendenti**. Dev passa alla versione nuova subito, prd solo dopo l'approvazione, che magari arriva giorni dopo. L'alternativa "tutto current solo a fine pipeline" tiene i due ambienti allineati, ma blocca dev finché nessuno approva prd. Per noi è peggio.
{: .prompt-info }

## La soluzione

### Template condivisi, cartelle per API

La promessa "una nuova API = una cartella" si ottiene scrivendo la logica **una volta sola** in template condivisi, e lasciando a ogni API solo i suoi file:

```text
pipelines/
  templates/        # validate, deploy-dev, deploy-prd: scritti una volta
  scripts/          # il calcolo della revisione, il "set current", il deploy
APIM/
  <MiaApi>/v1/
    azure-pipelines.yml     # corta: trigger sulla sua cartella
    params/dev.bicepparam
    params/prd.bicepparam
    swagger + policy
```

Aggiungere un'API vuol dire aggiungere `APIM/<MiaApi>/`, fare merge, e la pipeline parte. In Azure DevOps resta un solo passo manuale la prima volta: registrare la pipeline e creare gli environment.

> Avevo valutato una pipeline unica per tutta la repo, che individua da sola le cartelle cambiate: zero configurazione per le API nuove. L'ho scartata perché la logica "quali cartelle sono cambiate" è fragile e, se tocchi due API insieme, finiscono in un unico run con un'unica approvazione per prd. Una mini-pipeline per API costa un passo manuale in più una volta sola, ma tiene run, storico e approvazioni separati.
{: .prompt-tip }

### Il Bicep fa poco, la pipeline fa il resto

Scelta deliberata: il Bicep **distribuisce solo la revisione**. Il passaggio a current e la pulizia li fa la pipeline con `az rest`, nello stesso job. Così il numero della revisione (`apiRevision`) sparisce dai `.bicepparam` — lo calcola la pipeline e lo passa al template:

```bicep
resource api 'Microsoft.ApiManagement/service/apis@2023-05-01-preview' = {
  parent: apim
  name: '${apiId};rev=${apiRevision}'   // es. mia-api-v1;rev=2
  properties: {
    apiRevision: string(apiRevision)
    apiVersionSetId: versionSet.id
    isCurrent: false                     // la pipeline la rende current dopo
    path: apiPath
    // ...
  }
}
```

### Il calcolo del numero, con i suoi casi limite

Lo script che legge la revisione più alta è semplice, ma i casi limite sono quelli che ti fregano. Vanno gestiti e testati:

- l'API **non esiste ancora** → N = 1 (ARM risponde `200` con una lista vuota, non un `404`);
- revisioni **con buchi** (1 e 3) → l'ultima è 3, la prossima è 4;
- l'elenco **paginato** su più pagine;
- il confronto **numerico**, non testuale (`10 > 9`, non `"10" < "9"`).

Due bug trovati in review, utili da conoscere:

```powershell
# SBAGLIATO: PowerShell legge $revision?api come un'unica variabile inesistente
$uri = "...;rev=$revision?api-version=2023-05-01-preview"
# GIUSTO: delimita la variabile
$uri = "...;rev=${revision}?api-version=2023-05-01-preview"
```

Senza quelle graffe **nessuna revisione sarebbe mai diventata current**, e il deploy sarebbe fallito a ogni run. L'altro bug: un warning di `az` (tipo l'avviso di nuova versione) finiva nel JSON da parsare e rompeva il calcolo. Entrambi ora hanno un test.

> Sui comandi `az` che restituiscono JSON da leggere in pipeline: isolate l'output dai warning. Un `--only-show-errors`, o un parse che tollera righe non-JSON, evita fallimenti intermittenti e difficili da capire.
{: .prompt-warning }

### Validate che pubblica il what-if nella Summary

Lo stage di validazione gira su ogni branch: build, calcolo della prossima revisione e **what-if su dev e prd**, senza toccare niente. Lo stage ha due job gemelli, `Validate dev` e `Validate prd`, che usano lo stesso template e cambiano solo i parametri dell'ambiente:

```yaml
# validate-steps.yml — un solo file, due ambienti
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

Lo stesso script serve what-if e deploy: cambia solo `-Mode`. La parte what-if lancia `az deployment group what-if`, converte il JSON in una tabella Markdown e la pubblica nella Summary di Azure DevOps con `##vso[task.uploadsummary]`, così chi approva vede cosa cambierebbe senza aprire i log:

```powershell
# Pubblica un file Markdown nella pagina Summary della build (no-op fuori da Azure Pipelines)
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
    # ConvertTo-WhatIfSummary trasforma il JSON in una tabella "Create/Modify/Delete"
    & "$PSScriptRoot/ConvertTo-WhatIfSummary.ps1" -WhatIfJsonPath $json -OutputPath $md `
        -Title "What-if $Environment" -ApiId $apiId -Revision $revision
    Publish-Summary "whatif-$Environment" (Get-Content -LiteralPath $md -Raw)
    return
}
```

Il risultato nella Summary è una sezione per ambiente:

```text
## What-if prd
API `mia-api-v1` - revision 1
Resource changes: 8 to create, 1 to ignore.
| Create | apis/mia-api-v1 |
| Create | backends/mia-api-v1-... |
...
```

> Nota il `--no-pretty-print --output json`: il what-if "bello" a colori è illeggibile da uno script, e la colorazione ANSI sporca il parsing. Il JSON puro è l'unico formato affidabile da trasformare in tabella.
{: .prompt-tip }

### Perché il what-if su prd conta quanto quello su dev

Qui c'è il punto che tende a sfuggire. Il valore di questa pipeline **dipende tutto dal fatto che prd sia strutturalmente uguale a dev.** Se i due ambienti divergono, il "provo in dev e poi approvo prd" diventa una bugia: quello che hai validato in dev non dice più niente su cosa succederà in prd.

Il confronto iniziale tra i due ambienti lo aveva mostrato in modo concreto:

- **id delle API diversi** tra dev e prd per la stessa API: uno script che funziona in dev punta alla risorsa sbagliata in prd;
- **operations presenti solo da una parte** (una in dev, due in prd): la current di prd espone endpoint che in dev non hai mai testato;
- **`serviceUrl` sbagliati in prd**, mascherati da una policy: finché c'è la policy nessuno se ne accorge, ma è drift silenzioso;
- **risorse residue in dev** (backend, named value e un prodotto orfani) che nessuna policy usa.

Ecco perché il what-if gira su **entrambi** gli ambienti già nello stage di validazione, non solo prima del deploy di prd:

- il what-if di dev mostra cosa cambierebbe in dev;
- il what-if di prd, in parallelo, mostra cosa cambierebbe in prd **con gli stessi file**;
- se le due tabelle divergono in modo inatteso — risorse create solo da un lato, modifiche che da una parte non ci sono — è il segnale che gli ambienti sono andati alla deriva, e lo vedi *prima* di approvare.

Lo script tiene anche una piccola guardia esplicita: rifiuta di partire se il `.bicepparam` di un ambiente punta a un APIM che non è quello atteso, così non deployi per sbaglio i parametri di dev sull'istanza di prd.

```powershell
if ($parameters.apimName.value -ne $ApimName) {
    throw "apimName in $paramsFile is '$($parameters.apimName.value)', expected '$ApimName' for $Environment"
}
```

> La regola operativa: le **differenze tra dev e prd devono stare solo nei `.bicepparam`** (URL dei backend, audience JWT, tenant, IP filter), mai nella struttura dell'API. Tutto il resto — operations, policy, version set, nomi — deve essere identico, altrimenti il what-if di dev non è una prova per prd. Un what-if di prd che crea risorse che in dev esistono già è un campanello: qualcosa è stato fatto a mano da una parte sola.
{: .prompt-warning }

## Gli effetti

Il pilota è arrivato fino al deploy reale su dev, e il pattern è poi stato usato per portare sotto pipeline una vera API di produzione con 57 operations.

- ✅ **Una nuova API = una cartella.** La logica comune è scritta una volta; il deploy di dev è automatico da `main`, prd dietro approvazione.
- ✅ **Numeri di revisione ordinati**, calcolati dalla pipeline e non più a mano. I buchi (1 e 3) non si ripetono.
- ✅ **Rollback senza pipeline:** le revisioni restano in APIM, si rende current la precedente dal portale. La pulizia tiene le ultime 10.
- ✅ **Se il deploy fallisce, la current resta quella di prima:** gli utenti non vedono nulla.
- ✅ **`sig` fuori da git** e backend corretto: i secret vanno in named value o Key Vault, non nell'URL.
- ⚠️ **Due run in contemporanea possono calcolare lo stesso N.** La difesa è un **Exclusive lock** sui due environment ADO: va impostato a mano, e se ti dimentichi un doppio run sovrascrive la stessa revisione.
- ⚠️ **Le risorse condivise tra revisioni** (backend, named value, prodotto, subscription) cambiano subito, anche prima che la nuova revisione diventi current. È una proprietà delle revisioni di APIM, non un bug: un cambio di backend arriva sulla current prima del previsto. Da documentare bene.
- ⚠️ **Il what-if non valida tutto.** Lo schema dello YAML di Azure DevOps e certi vincoli del tier Consumption si vedono solo al run vero. E un what-if locale non è un deploy: la conferma arriva solo in pipeline.
- ⚠️ **Un dubbio è rimasto aperto a lungo:** se ridistribuire la subscription ne **rigenera le chiavi**. Il what-if la segnava come *Modify*, non come ricreazione, quindi le chiavi *probabilmente* restano — ma "probabilmente" non è "verificato". Si conferma solo guardando dopo il secondo deploy reale, e finché non l'ho visto non l'ho dato per scontato.

## TL;DR

> Le revisioni di APIM gestite a mano portano a numeri con buchi e ambienti disallineati. Le abbiamo date a una pipeline: numero calcolato come "ultimo + 1" per ambiente, revisione distribuita dal Bicep come **non current**, resa current solo se il deploy riesce, rollback lasciato alle revisioni vecchie e pulizia alle ultime 10. Logica comune nei template, ogni API è solo una cartella con swagger, policy e un `.bicepparam` per ambiente. Attenzione a: concorrenza fra run (Exclusive lock), risorse condivise fra revisioni che cambiano subito, e warning di `az` che inquinano il JSON. ✅
{: .prompt-tip }
