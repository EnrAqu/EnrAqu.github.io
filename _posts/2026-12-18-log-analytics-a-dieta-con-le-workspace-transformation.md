---
title: "Log Analytics a dieta: buttare i log prima che arrivino (senza buttare gli errori)"
date: 2026-12-18 00:00:00 +0100
categories: [Azure, Monitoring]
tags: [log-analytics, data-collection-rules, kql, bicep, logic-apps, costi, azure-dal-campo]
mermaid: true
---

# Log Analytics a dieta: buttare i log prima che arrivino (senza buttare gli errori)

Nel [post precedente]({% post_url 2026-12-11-la-bolletta-di-log-analytics-triplicata %}) avevamo zittito il dispatcher delle Logic App e il workspace di dev era sceso da 5,3 a circa 2,5 GB di log al giorno. Meglio, ma ancora tanto per un ambiente senza utenti.

Il secondo giro è partito da una risorsa misteriosa trovata nel resource group del monitoring, con un nome tipo `discard-...-traces`. Nessuno sapeva bene cosa fosse. Spoiler: era la cosa giusta, solo fatta a metà. 🔍

## Il problema

Nel resource group c'era una risorsa che nei bicep del repo non esisteva. Andando a vedere:

- era una **Data Collection Rule** di tipo `WorkspaceTransforms`;
- era agganciata al workspace Log Analytics come **regola di default**, quindi attiva;
- l'aveva creata un collega dal portale il giorno prima, proprio per tagliare i costi.

Una DCR di questo tipo è un filtro **sull'ingestione**: tutto quello che arriva nel workspace passa da una query KQL prima di essere salvato, e le righe scartate non finiscono mai nelle tabelle. Quindi non si pagano come ingestione.

La regola faceva due cose:

```sql
// AppTraces: via tutte le trace dello scheduler
source
| where AppRoleName != '<nome-function-scheduler>'
```

```sql
// AppRequests: via le action riuscite più frequenti delle Logic App
source
| where not(
    (Success == true or ResultCode in ("Succeeded", "200"))
    and Name in ("Initialize_variables", "List_Files", "For_each_File", "Did_we_find_anything" /* ... 19 action */)
)
```

Funzionava? Sì. Ma sollevava tre domande:

1. **Non era nell'IaC.** Un portale è comodo, ma una regola che decide cosa vediamo nei log non può vivere solo lì.
2. **Cosa succede agli errori?** La regola sullo scheduler butta *tutto*, errori compresi.
3. **Rompe qualcosa?** Abbiamo una decina di workbook di monitoring che leggono proprio quelle tabelle.

## L'analisi

### Quanto stava già tagliando

Prima di tutto: misurare. Confrontando le ore prima e dopo la creazione della regola:

| Tabella | Prima | Dopo | Riduzione |
|---|---|---|---|
| `AppTraces` | ~60 MB/h | ~33,5 MB/h | **−44%** |
| `AppRequests` | ~46,5 MB/h | ~15 MB/h | **−68%** |
| **Totale** | ~2,5 GB/giorno | ~1,2 GB/giorno | **−54%** |

Un dettaglio utile: il filtro **non è istantaneo**. Nel nostro caso, sia alla creazione sia a ogni modifica, le righe hanno smesso di arrivare circa **un'ora dopo**. Se fate una modifica e dopo cinque minuti vedete ancora i log "vietati", non è detto che abbiate sbagliato qualcosa. ☕

> Secondo la documentazione, se una trasformazione scarta più del 50% dei dati di una tabella, la parte oltre il 50% si paga come *data processing*. Costa molto meno dell'ingestione, ma non è gratis. Non l'ho verificato in fattura: tenetene conto nei conti.
{: .prompt-info }

### Dove sta il peso adesso

Con i filtri già attivi, ho rifatto la ripartizione per app e tabella. Le Logic App valevano ancora circa **1 GB al giorno**, quasi tre quarti del workspace:

| Tabella (solo Logic App) | MB/giorno | La leggono i workbook? |
|---|---|---|
| `AppTraces` | ~616 | **No** |
| `AppRequests` | ~285 | **Sì**, ovunque: `trackedProperties`, esito, nomi delle action |
| `AppDependencies` | ~130 | **No**, solo quelle delle Function |

Il motivo è sempre la frequenza: 16 workflow ogni 30 secondi fanno circa 46.000 run al giorno, quasi tutte a vuoto. Ognuna scrive comunque 3 trace da ~3,7 KB (dispatched, start, end) più una request per ogni action.

La colonna di destra è la parte importante. Prima di proporre un filtro ho preso le query di **tutti i workbook** e ho controllato quali tabelle, app e action leggono davvero. È lì che si scopre se un filtro è innocuo o se rompe una dashboard.

E infatti: la regola già attiva rompeva una tabella di un workbook. Contava i magazzini elaborati partendo dalle `List_Files` **riuscite**, che il filtro scartava. La colonna mostrava zero, e nessuno se n'era accorto.

### La regola d'oro: mai buttare un errore

La domanda che mi è stata fatta, giustamente, è stata: *"ma in caso di errore che succede? Loggo comunque?"*

Dipende da come scrivi il filtro. Il criterio che abbiamo adottato:

- una regola può scartare solo righe **riuscite** (`Success == true`) o sotto **Warning** (`SeverityLevel < 2`, dove 0 = Verbose e 1 = Information);
- `AppExceptions` non si tocca mai;
- se una regola non rispetta il criterio, è una scelta esplicita e documentata.

La regola sullo scheduler, che butta tutto, è proprio una di queste eccezioni: su quell'app in dev non ci interessa niente, e l'abbiamo lasciata così, scritto nero su bianco nel README.

```mermaid
flowchart LR
    A[Riga in arrivo] --> B{Errore o warning?<br/>Success == false<br/>o SeverityLevel ≥ 2}
    B -- sì --> K[Tenuta ✅]
    B -- no --> C{La legge<br/>un workbook?}
    C -- sì --> K
    C -- no --> D{Rumore ad alto volume?}
    D -- sì --> X[Scartata 🗑️]
    D -- no --> K
```

## La soluzione

### 1. Portare la regola in Bicep

La DCR è una risorsa ARM normale. Se dichiari in Bicep una risorsa con **lo stesso nome nello stesso resource group**, al primo deploy passa sotto il controllo del template: non serve nessun import.

```bicep
type transformDefinition = {
  @description('Tabella del workspace, es. Microsoft-Table-AppTraces.')
  stream: string
  @description('KQL applicata a ogni riga in ingresso. L\'input si chiama source.')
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

Le query stanno in file `.kql` separati e le carica il `.bicepparam`. Si leggono molto meglio delle stringhe JSON, e una lista di action si rivede bene nelle diff:

```bicep
using 'data-collection-rules.bicep'

param dataCollectionRuleName = '<nome-dcr>'
param logAnalyticsWorkspaceName = '<nome-workspace>'

param transforms = [
  { stream: 'Microsoft-Table-AppTraces',       transformKql: loadTextContent('transforms/app-traces.kql') }
  { stream: 'Microsoft-Table-AppRequests',     transformKql: loadTextContent('transforms/app-requests.kql') }
  { stream: 'Microsoft-Table-AppDependencies', transformKql: loadTextContent('transforms/app-dependencies.kql') }
]
```

Le tabelle non elencate vengono ingerite così come sono.

Il **collegamento al workspace** invece l'ho lasciato fuori dal Bicep. È la proprietà `defaultDataCollectionRuleResourceId` del workspace, e per gestirla bisognerebbe dichiarare il workspace per intero, con il rischio di sovrascriverne sku, retention e il resto. Finché il nome della regola non cambia, il collegamento resta valido. La pipeline si limita a **controllare** che il workspace punti ancora alla regola e ad avvisare se non è così.

> Un workspace accetta **una sola** DCR di tipo `WorkspaceTransforms`. Tutti i filtri vanno nella stessa regola: se due team ne creano una a testa, vince l'ultima che viene agganciata.
{: .prompt-warning }

Il tutto sta in una cartella a sé, con una pipeline dedicata: what-if automatico al push, deploy dietro approvazione dell'environment. La regola vive in un resource group diverso da quello delle app, e non aveva senso legarla al loro ciclo di rilascio.

### 2. Due stranezze del what-if

- **Il nome della destinazione risulta sempre "cambiato".** Il what-if non riesce a calcolare in anteprima un valore che dipende da una proprietà del workspace (`customerId`). Dopo il primo deploy ho controllato: il nome è rimasto identico. È rumore.
- **Il what-if non valida la KQL.** La sintassi viene controllata solo al deploy. La buona notizia: se la query è sbagliata il deploy fallisce e resta in vigore la regola precedente, quindi non si rischia di perdere log. La cattiva: lo scopri tardi.

### 3. Simulare il filtro sui dati veri prima del deploy

Visto che il what-if non dice niente sulla logica, prima di ogni modifica ho fatto girare la condizione **al contrario** sulle ultime 24 ore di dati reali: cosa verrebbe scartato, quanto pesa, e soprattutto se ci finisce dentro qualche warning o errore.

```sql
AppTraces
| where TimeGenerated > ago(1d)
| extend Scartata = AppRoleName startswith '<prefisso-logic-app>' and SeverityLevel < 2
| summarize
    Righe = count(),
    MB = sum(estimate_data_size(*)) / 1024 / 1024,
    WarningOErrori = countif(SeverityLevel >= 2)
    by Scartata
```

Se nella riga `Scartata == true` la colonna `WarningOErrori` non è zero, il filtro è sbagliato. Facile, ma è il passaggio che dà la tranquillità di premere *deploy*.

Ad esempio, il filtro sulle trace di routing di ASP.NET Core di una Function, sulle ultime 24 ore:

| | Righe | MB | Warning o superiori |
|---|---|---|---|
| Scartate | 100.190 | 90,2 | **0** |
| Tenute | 80.219 | 62,0 | 11, cioè tutti |

### 4. Le regole nuove

Con i numeri in mano, le regole aggiunte sono state queste:

```sql
// app-traces.kql (in coda alle regole esistenti)
| where not(
    AppRoleName == '<nome-function-bridge>'
    and tostring(Properties.CategoryName) startswith 'Microsoft.AspNetCore'
    and SeverityLevel < 2
)
| where not(
    AppRoleName startswith '<prefisso-logic-app>'
    and SeverityLevel < 2
    and not(tostring(Properties.EventName) == 'WorkflowRunEnd'
            and tostring(Properties.status) !contains 'Succeeded')
)
```

```sql
// app-dependencies.kql
source
| where not(AppRoleName startswith '<prefisso-logic-app>' and Success == true)
```

```sql
// app-requests.kql (in coda alla lista di action)
| where not(
    AppRoleName startswith '<prefisso-logic-app>'
    and Success == true
    and (Name startswith 'For_each' or Name startswith 'Filter_' or Name startswith 'List_')
)
```

Due trappole incontrate per strada:

- **Le trace delle Logic App non hanno `CategoryName`**, ma `Category`. La prima ripartizione per categoria è uscita vuota per questo. Guardate sempre una riga vera prima di scrivere il filtro.
- **`Properties.status` contiene le virgolette** (`"Succeeded"` con i doppi apici dentro il valore), quindi un `==` non funziona. Da qui il `contains`.

Le `WorkflowRunEnd` con stato diverso da `Succeeded` sono tenute esplicitamente perché, in una settimana di dati, non c'era nessuna run fallita: non ho potuto vedere a che livello arriva la fine di una run fallita, e non volevo darlo per scontato. In ogni caso il fallimento resta anche in `AppRequests`, dove le action fallite sono registrate a livello Error (questo sì, verificato).

### 5. Sistemare il workbook invece di rinunciare al filtro

Per la tabella del workbook che contava le `List_Files` riuscite, l'alternativa era togliere `List_Files` dal filtro. Abbiamo fatto il contrario: abbiamo cambiato il workbook. La colonna che contava i magazzini elaborati ora conta quelli **saltati**, cioè i listing falliti, che il filtro tiene. Una diff di due righe nel JSON del workbook, e il dato è diventato anche più utile.

## Gli effetti

Simulate sulle ultime 24 ore, le regole nuove valgono:

| Regola | Scartato al giorno | Errori o warning persi |
|---|---|---|
| Trace delle Logic App sotto Warning | ~610 MB | 0 |
| Dependency riuscite delle Logic App | ~128 MB | 0 (le 2 fallite restano) |
| Action `For_each*`, `Filter_*`, `List_*` riuscite | ~83 MB | 0 |

Circa **820 MB al giorno** in meno, su un workspace che ne ingeriva circa 1,2 GB dopo il primo filtro.

> Sono stime fatte sui dati delle 24 ore precedenti. Al momento di scrivere le ultime regole sono committate ma il deploy è in attesa di approvazione: il "dopo" misurato non ce l'ho ancora, e non lo invento.
{: .prompt-warning }

- ✅ **La regola è nel repo**: ogni filtro ha una diff, una review e un README che dice cosa scarta, cosa tiene e perché.
- ✅ **Nessun errore perso** (con un'eccezione voluta e documentata), verificato con la simulazione prima di ogni deploy.
- ✅ **Nessun redeploy delle app**: si interviene in un punto solo invece di toccare l'`host.json` di una decina di Logic App.
- ✅ **I workbook sono stati controllati uno per uno**, e quello che il primo filtro aveva rotto in silenzio adesso funziona.
- ⚠️ **Le modifiche dal portale verranno sovrascritte.** Da adesso la regola si cambia nel repo. Va detto a tutto il team, compreso chi l'aveva creata.
- ⚠️ **Il filtro non è immediato**: circa un'ora, nella nostra esperienza. Verificate l'effetto con calma.
- ⚠️ **Si risparmia l'ingestione, non la telemetria.** Le app continuano a produrre e inviare quei log, e il data processing oltre il 50% scartato si paga. Il fix "pulito" resta abbassare i livelli di log alla fonte; la DCR è il fix veloce e centralizzato.
- ⚠️ **Un filtro è un'ipotesi su cosa non serve.** Oggi i workbook non leggono le trace delle Logic App; domani qualcuno potrebbe scrivere una query che le cerca e non trovare niente. Il README della cartella è lì per questo.

## TL;DR

> Una Data Collection Rule di tipo `WorkspaceTransforms` filtra i log **prima** che vengano salvati in Log Analytics, quindi prima che si paghino. L'abbiamo portata in Bicep (stessa risorsa, stesso nome: nessun import), con le query in file `.kql` caricati con `loadTextContent` e il collegamento al workspace solo verificato, non gestito. Regola d'oro: scartare solo righe riuscite o sotto Warning, e controllare prima quali dati leggono i workbook. Il what-if non valida la KQL, quindi simulate la condizione sui dati reali delle ultime 24 ore. Risultato: da ~2,5 a ~1,2 GB al giorno con la regola originale, e altri ~820 MB al giorno stimati con le regole nuove. ✅
{: .prompt-tip }
