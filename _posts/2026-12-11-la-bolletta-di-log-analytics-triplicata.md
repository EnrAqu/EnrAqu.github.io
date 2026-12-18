---
title: "La bolletta di Log Analytics triplicata (e nessuno ha toccato niente)"
date: 2026-12-11 00:00:00 +0100
categories: [Azure, Monitoring]
tags: [log-analytics, application-insights, logic-apps, costi, host-json, azure-dal-campo]
mermaid: true
---

# La bolletta di Log Analytics triplicata (e nessuno ha toccato niente)

C'è una frase che chi lavora su Azure ha detto almeno una volta: *"ma io non ho cambiato niente!"*. Di solito è falsa. Questa volta era vera: noi non avevamo cambiato niente. Qualcun altro sì. 🙃

È la storia di un workspace Log Analytics di **sviluppo** che nel giro di una settimana è passato da 1,6 a 5,3 GB di log al giorno, e di come è saltato fuori il colpevole.

## Il problema

Il contesto: un'integrazione con una decina di **Logic App Standard** e qualche Azure Function, tutte collegate allo stesso Application Insights (workspace-based). Uno scheduler, una Function con timer trigger, chiama i workflow ogni 30 secondi per controllare se ci sono file nuovi da elaborare. Quasi sempre non c'è niente.

A inizio dicembre qualcuno guarda il costo del workspace e strabuzza gli occhi:

| | Valore |
|---|---|
| Ingestione a novembre | ~1,6 GB/giorno |
| Ingestione a inizio dicembre | ~5,3 GB/giorno |
| Ultimi 30 giorni | ~63 GB, circa €158 |
| Proiezione al ritmo attuale | **circa €420 al mese** |

Per un ambiente di dev, senza utenti, è parecchio. Il workspace non aveva un daily cap, quindi nessuno ci aveva fatto caso finché non è arrivato il conto. ☕

> I prezzi sono calcolati sul listino pubblico pay-as-you-go (circa €2,73/GB nella nostra region, con i primi 5 GB al mese gratuiti). Non è la fattura, è una stima: per la cifra esatta fa fede Cost Management.
{: .prompt-info }

## L'analisi

### Chi scrive tutta questa roba?

Il primo passo è sempre lo stesso: chiedere al workspace quali tabelle crescono. La tabella `Usage` risponde in pochi secondi:

```sql
Usage
| where TimeGenerated > ago(30d)
| where IsBillable == true
| summarize GB = sum(Quantity) / 1024 by DataType, bin(TimeGenerated, 1d)
| render columnchart
```

`AppTraces` era cresciuta più di tutte. Poi si scende di un livello: quale app, quale categoria di log, quale messaggio.

```sql
AppTraces
| where TimeGenerated > ago(1d)
| summarize Righe = count(), MB = sum(estimate_data_size(*)) / 1024 / 1024
    by AppRoleName, Categoria = tostring(Properties.Category)
| order by MB desc
```

Il risultato è stato abbastanza netto. Circa metà del volume veniva dal **runtime delle Logic App**, e in particolare da righe come queste, circa 2 milioni al giorno:

```text
Executing 'Functions.WorkflowDispatcher' (Reason='...', Id=...)
Executed 'Functions.WorkflowDispatcher' (Succeeded, Id=..., Duration=1ms)
```

Il resto era una combinazione di altre cose: lo scheduler che chiama i workflow ogni 30 secondi (18 cron, più un polling ogni 5 secondi), i log di `HttpClient` cresciuti di circa 7 volte da fine novembre, e il fatto che il **99,97%** delle righe fosse a livello Information, senza nessun filtro né nell'`host.json` né nel `Program.cs`.

### "Prima queste righe non c'erano"

La parte interessante è il *quando*. Le righe `WorkflowDispatcher` non comparivano gradualmente: comparivano **all'improvviso, app per app**, in giorni diversi. Una il 3 dicembre, due il 4, tutte le altre l'8 mattina alla stessa ora.

Incrociando gli orari con la versione del runtime riportata nella telemetria, la corrispondenza era esatta: le righe comparivano nel momento in cui ogni app passava dal runtime `1.194.31` al `1.194.47`.

E chi l'aveva aggiornato? Nessuno di noi. Lo aveva fatto Azure, perché è esattamente quello che gli avevamo chiesto:

```json
{
  "version": "2.0",
  "extensionBundle": {
    "id": "Microsoft.Azure.Functions.ExtensionBundle.Workflows",
    "version": "[1.*, 2.0.0)"
  }
}
```

Quel range vuol dire *"dammi qualsiasi 1.x"*. Quando esce una versione nuova del bundle, le app la prendono al primo riavvio o al primo giro di aggiornamento della piattaforma, senza un deploy da parte nostra.

> Non ho trovato una nota di Microsoft che dica "da questa versione il dispatcher logga a Information". La correlazione con il cambio di versione è netta (stessi orari, app per app), ma il motivo esatto lo deduco io. Prendetelo come un'ipotesi molto solida, non come un fatto documentato.
{: .prompt-warning }

```mermaid
flowchart TD
    A["host.json: bundle [1.*, 2.0.0)"] --> B[Azure aggiorna il runtime<br/>1.194.31 → 1.194.47]
    B --> C["Il WorkflowDispatcher logga<br/>Executing/Executed a Information"]
    D[Scheduler ogni 30 s<br/>→ migliaia di run a vuoto] --> E[~19 dispatch per run]
    C --> F["~2 milioni di righe al giorno"]
    E --> F
    F --> G["Ingestione ×3 💸"]
```

### Perché costa così tanto una riga che dice "niente"?

Una singola riga costa pochissimo. Il problema è la moltiplicazione. Prendiamo la Logic App più chiacchierona, con i dati di 24 ore:

| Fattore | Valore | Da dove viene |
|---|---|---|
| Run al giorno | ~11.500 | due workflow chiamati ogni 30 secondi |
| Dispatch per run | ~19 | il runtime gestisce ogni action, ogni trigger e la contabilità della run come job separati, e ogni job passa dal dispatcher |
| Righe per dispatch | 2 | una `Executing` e una `Executed`, più circa una dependency verso lo storage, dove il runtime tiene la coda dei job |
| Peso per riga | ~1,2 KB | il messaggio è di circa 70 byte, il resto sono le colonne fisse di ogni riga di Application Insights: ruolo, istanza, operation id, versione dell'SDK, proprietà custom |

Il conto della serva torna con quello che si misura:

- 11.500 run × 19 dispatch ≈ **218.000 dispatch** al giorno, esattamente il numero di righe `Executing` trovate;
- 218.000 × 2 righe × ~1,15 KB ≈ **500 MB al giorno** di sole trace, a cui si aggiungono circa 300 MB di dependency verso lo storage;
- moltiplicato per tutte le Logic App, si arriva a circa **2,6 GB al giorno**.

E la ciliegina: la maggior parte di quei dispatch dura **0–2 ms**. Il runtime controlla la coda, non trova niente da fare e lo scrive. In pratica pagavamo 1,2 KB per leggere *"ho eseguito niente in 0 ms"*. 🔍

> Il peso di una riga non è il messaggio. Su Application Insights ogni riga si porta dietro un bel po' di colonne fisse: anche un log di 70 caratteri pesa più di un KB. Quando stimate un costo, misurate con `estimate_data_size(*)` invece di guardare la lunghezza del testo.
{: .prompt-tip }

## La soluzione

### 1. Zittire il dispatcher nell'`host.json`

Il fix principale è una riga di configurazione, uguale per tutte le Logic App:

```json
{
  "version": "2.0",
  "extensionBundle": {
    "id": "Microsoft.Azure.Functions.ExtensionBundle.Workflows",
    "version": "[1.*, 2.0.0)"
  },
  "logging": {
    "logLevel": {
      "Function.WorkflowDispatcher": "Warning"
    }
  }
}
```

Toglie le righe `Executing/Executed` del dispatcher e lascia intatte le run, le action e le `trackedProperties`, che servono ai workbook di monitoring.

### 2. Abbassare il rumore delle Function

Nello scheduler, che è una Function .NET isolated, due interventi più piccoli:

- i log di `System.Net.Http.HttpClient` portati a Warning: ogni chiamata a un workflow scriveva le sue righe di "start request / end request";
- i log del polling ("ho controllato, non c'è niente") portati a Debug.

```csharp
builder.Logging.AddFilter("System.Net.Http.HttpClient", LogLevel.Warning);
```

### 3. Stimare il risparmio con onestà

Prima di applicare tutto, ho fatto due conti con una forbice, perché non tutto era certo:

| Intervento | Caso peggiore | Caso migliore |
|---|---|---|
| Dispatcher delle Logic App a Warning | ~€143/mese | ~€208/mese |
| `HttpClient` a Warning nello scheduler | ~€24/mese | ~€24/mese |
| Log di polling a Debug | ~€7/mese | ~€14/mese |
| Metriche OpenTelemetry superflue (GC, Kestrel) | ~€10/mese | ~€24/mese |
| **Totale** | **~€185/mese** | **~€270/mese** |

Il motivo della forbice sul dispatcher: il filtro di livello toglie di sicuro le trace. Non ero sicuro che togliesse anche le **dependency verso lo storage** fatte dallo stesso dispatcher, perché il runtime potrebbe registrarle comunque. Nel caso peggiore restano.

> Il risparmio vale per GB tolto, indipendentemente dai 5 GB gratuiti: quei 5 GB sono già "consumati" dalla base, e ogni GB in meno vale il prezzo pieno.
{: .prompt-info }

## Gli effetti

Qualche giorno dopo, prima di altri interventi, il workspace era intorno ai **2,5 GB al giorno**: meno della metà del picco. Non attribuisco tutto il calo all'`host.json`, perché nel frattempo erano cambiate anche altre cose, come la frequenza di alcuni cron. Ma la voce principale è sparita.

- ✅ **Una riga di config, nessuna riga di codice** per la voce più grossa. Il deploy delle Logic App ha fatto il resto.
- ✅ **Run, action e `trackedProperties` intatte**: i workbook non si sono accorti di niente.
- ✅ **Sappiamo da dove arriva ogni GB**, con le query sopra. La prossima volta che il conto sale, ci vogliono 10 minuti per capire perché.
- ⚠️ **Il range dell'extension bundle è una scelta.** `[1.*, 2.0.0)` porta fix e novità senza far niente, ma porta anche comportamenti nuovi, come questo. Restringere il range dà più controllo, ma vuol dire seguire gli aggiornamenti a mano. Noi per ora l'abbiamo lasciato com'è: la lezione è più *"tenete d'occhio l'ingestione"* che *"bloccate le versioni"*.
- ⚠️ **Il volume segue la frequenza.** Tutto cresce in proporzione alle run: uno scheduler ogni 30 secondi in dev genera migliaia di run a vuoto al giorno, e ognuna lascia una scia di telemetria. Rallentare i cron in dev è l'intervento più efficace in assoluto, se il dev non ha bisogno di quella reattività.
- ⚠️ **Un daily cap sul workspace di dev** è una rete di sicurezza economica. Attenzione però: quando scatta, smettete di raccogliere log fino al giorno dopo, quindi non è un sostituto dei filtri.
- ⚠️ **Restava ancora parecchio**: 2,5 GB al giorno sono tanti per un dev. Il secondo giro, con un filtro direttamente sull'ingestione, è [il prossimo post]({% post_url 2026-12-18-log-analytics-a-dieta-con-le-workspace-transformation %}).

## TL;DR

> L'ingestione di Log Analytics è triplicata senza nessun deploy da parte nostra: l'extension bundle delle Logic App Standard (`[1.*, 2.0.0)`) ha portato un runtime che logga ogni `WorkflowDispatcher` a Information, circa 2 milioni di righe al giorno, quasi tutte "niente da fare in 0 ms". Fix: `"Function.WorkflowDispatcher": "Warning"` nel `host.json`, più `HttpClient` a Warning e polling a Debug nelle Function. Morale: il costo è run × righe × peso per riga, e il peso di una riga di App Insights non è il messaggio. Misurate con `Usage` ed `estimate_data_size(*)`, e mettete un daily cap sui workspace di dev. ✅
{: .prompt-tip }
