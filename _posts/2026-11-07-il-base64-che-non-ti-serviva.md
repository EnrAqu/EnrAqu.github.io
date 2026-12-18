---
title: "Il base64 che non ti serviva (e le credenziali che credevo di aver perso)"
date: 2026-11-07 00:00:00 +0100
categories: [DevOps, Security]
tags: [github-actions, secrets, azure, entra-id, azure-dal-campo]
mermaid: true
---

# Il base64 che non ti serviva (e le credenziali che credevo di aver perso)

Confesso: sono partito con un'idea sbagliata, e per fortuna mi è stata bloccata. Questa è la storia di un vecchio "trucco" per leggere i secret da una pipeline, del perché non serve a niente, e di cosa fare davvero quando pensi di aver perso delle credenziali. 🙃

## Il problema

Scenario classico da brivido: una service principal Azure usata da una pipeline GitHub Actions. Il `clientSecret` è nei GitHub Secrets, funziona da mesi, ma **da nessuna parte è scritto il valore in chiaro** e non ricordiamo dove fosse annotato. Peggio: non sappiamo con certezza *chi altro* usa quella stessa app registration, quindi rigenerare il secret fa paura — rischiamo di rompere consumer sconosciuti.

La prima idea, la più pigra: "i secret sono già lì dentro, nella pipeline. Me li faccio ristampare dalla pipeline e li recupero". Il piano era un workflow che facesse l'`echo` dei secret e me li mostrasse nei log.

Non funziona. E il motivo per cui non funziona è esattamente il motivo per cui l'idea era sbagliata in partenza.

## L'analisi

### GitHub maschera i secret nei log

GitHub Actions registra ogni valore marcato come secret in una lista di stringhe da mascherare. Quando una di quelle stringhe comparirebbe nei log della run, viene sostituita con `***`. Quindi:

```yaml
- run: echo "${{ secrets.MY_SECRET }}"
```

nei log non stampa il valore, stampa `***`. Non è un filtro intelligente sul "sembra una password": è un match testuale sul valore esatto del secret.

E qui scatta la tentazione del vecchio trucco. Se il mascheramento è un match sulla stringa esatta, basta **trasformare** la stringa — tipicamente con una codifica base64 — e il log mostra qualcosa che GitHub non riconosce più come secret, ma che chiunque legga i log può poi ridecodificare.

```mermaid
flowchart LR
    A["secret in chiaro"] --> B{"finisce nei log?"}
    B -- "echo diretto" --> C["GitHub lo riconosce<br/>→ ***"]
    B -- "dopo una trasformazione" --> D["GitHub non lo riconosce più<br/>→ valore leggibile 💥"]
```

Chiamiamolo col suo nome: non è "recuperare un secret", è **esfiltrarlo**. La pipeline che fa questo è, nei fatti, lo strumento reale di un attacco, a prescindere dall'intenzione di chi la scrive. Chiunque abbia accesso in lettura ai log della run si porta via una credenziale di produzione. Per questo non è una cosa da costruire — nemmeno "solo su un branch", nemmeno "giusto per me".

> La mascheratura dei secret di Actions non è una misura di sicurezza forte: è una rete per gli incidenti, non un muro contro chi vuole davvero tirare fuori il valore. Trattate chiunque abbia accesso in scrittura ai workflow come qualcuno che può leggere i secret. La protezione vera sta nei permessi, negli environment con approvazione e nella rotazione, non nel `***`.
{: .prompt-warning }

### Ma soprattutto: quei valori non erano segreti

La parte più istruttiva è un'altra. Guardando i cinque "secret" che volevo recuperare, quattro non erano affatto segreti:

| Valore | È un segreto? |
|---|---|
| `AZURE_CLIENT_ID` | No, è un identificatore pubblico dell'app registration |
| `AZURE_TENANT_ID` | No, identifica il tenant Entra ID |
| `AZURE_SUBSCRIPTION_ID` | No, è l'id della subscription |
| nome di una risorsa (es. App Configuration) | No, è un nome |
| `AZURE_CLIENT_SECRET` | **Sì**, questo sì |

Erano finiti nei GitHub Secrets per comodità, ma `clientId`, `tenantId` e `subscriptionId` compaiono dappertutto: nel portale, nei log, nei file di config. Non c'era niente da "recuperare": bastava chiederli ad Azure.

```bash
# tenant e subscription correnti
az account show --query '{tenantId: tenantId, subscriptionId: id}' -o table

# client id dell'app registration, cercata per nome
az ad app list --display-name "<nome-app-registration>" \
  --query "[].{name: displayName, clientId: appId}" -o table
```

Rimaneva solo il `clientSecret`. E quello, per sua natura, **non si rilegge da nessuna parte**: Azure te lo mostra una volta sola, al momento della creazione, e poi ne conserva solo l'hash. Non lo tiri fuori né da Azure né (in modo pulito) da GitHub. Quindi la domanda giusta non era "come lo rileggo", ma "come ne ottengo uno nuovo senza rompere nulla".

## La soluzione

Il valore segreto perso non si recupera: se ne aggiunge uno nuovo **accanto** a quello esistente, senza invalidarlo.

```bash
az ad app credential reset \
  --id "<app-id>" \
  --append \
  --display-name "rotazione-<aaaa-mm>" \
  --years 1
```

Il flag che cambia tutto è `--append`: aggiunge una nuova credenziale e **lascia vive quelle già presenti**. Senza `--append`, il comando azzera tutte le credenziali esistenti — ed è lì che si rompono i consumer sconosciuti.

Il percorso diventa quindi:

1. `--append` di un secret nuovo, con una data di scadenza sensata;
2. metti il valore nuovo nei GitHub Secrets (quella è l'unica volta che lo vedi: salvalo nel posto giusto subito);
3. verifica che la pipeline giri con la credenziale nuova;
4. **solo dopo**, e solo quando sai chi usa l'app, rimuovi le vecchie credenziali.

Per scoprire chi la usa, l'elenco delle credenziali attive e le date aiutano a ricostruire il quadro:

```bash
az ad app credential list --id "<app-id>" \
  --query "[].{keyId: keyId, start: startDateTime, end: endDateTime}" -o table
```

e i sign-in della service principal in Entra ID mostrano da dove arrivano davvero le autenticazioni, prima di staccare qualcosa.

## Gli effetti

- ✅ **Nessuna credenziale di prod è finita in chiaro in un log.** Il valore segreto non è mai stato "recuperato": è stato sostituito.
- ✅ **Zero downtime per i consumer sconosciuti**, grazie a `--append`: le vecchie credenziali restano valide finché non decido io di toglierle.
- ✅ **Quattro valori su cinque erano già a disposizione** da Azure: non c'era nessun segreto da recuperare, solo un po' di confusione su cosa sia davvero sensibile.
- ⚠️ **Mettere identificatori non segreti tra i secret ha un costo nascosto**: GitHub li maschera comunque, quindi poi in pipeline leggi `***` anche quando ti servirebbe il valore in chiaro per un log diagnostico. Meglio tenerli come variabili normali.
- ⚠️ **Una credenziale persa è un sintomo di processo**, non solo un incidente tecnico: se nessuno sa chi usa un'app registration, il problema vero è la mancanza di un inventario e di una scadenza gestita, non il secret in sé.
- ⚠️ **La rotazione va completata.** Lasciare la vecchia credenziale "per sicurezza" per sempre vanifica la rotazione: datti una data per rimuoverla, una volta mappati i consumer.

## TL;DR

> Fare l'`echo` di un secret in una pipeline stampa `***`; l'unico modo per vederlo davvero è aggirare il mascheramento con una codifica — che è esfiltrazione, non recupero, e non va fatta. Ma di solito non serve: `clientId`, `tenantId` e `subscriptionId` **non sono segreti** e si leggono da Azure. Il `clientSecret`, invece, non si rilegge mai: se l'hai perso, usa `az ad app credential reset --append` per affiancarne uno nuovo senza invalidare i consumer esistenti, poi fai pulizia quando sai chi usa l'app. ✅
{: .prompt-tip }
