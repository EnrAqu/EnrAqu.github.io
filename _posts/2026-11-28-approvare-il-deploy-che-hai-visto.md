---
title: "Approvare il deploy che hai visto davvero (what-if + environment GitHub)"
date: 2026-11-28 00:00:00 +0100
categories: [Azure, DevOps]
tags: [github-actions, bicep, what-if, approvazioni, iac, azure-dal-campo]
mermaid: true
---

# Approvare il deploy che hai visto davvero (what-if + environment GitHub)

"Approva il deploy." Ok, ma approvare *cosa*? Nella maggior parte delle pipeline, quando clicchi "approva" stai dando il via libera a qualcosa che verrà **ricompilato e ricalcolato** nel momento del deploy, cioè a un template che nessuno ha ancora visto. Tra quello che hai guardato e quello che parte c'è un salto di fede. 🙃

Questa è la storia di come abbiamo tolto quel salto di fede: un deploy incrementale da un solo template Bicep, dove un essere umano approva **esattamente** il diff che partirà, né più né meno.

## Il problema

Il contesto: infrastruttura Azure descritta in Bicep, deployata da GitHub Actions in modalità **incrementale**. Un solo template, parametrizzato per ambiente con i `.bicepparam`. Il deploy incrementale è comodo — tocca solo quello che è cambiato — ma ha due facce scomode:

1. **Non sai in anticipo cosa toccherà.** "Incrementale" vuol dire che ARM confronta il template con lo stato reale e cambia la differenza. Ma quella differenza la scopri *dopo*, a meno di guardarla prima.
2. **L'approvazione è cieca.** Lo schema classico — job di preview, poi job di deploy dietro approvazione — di solito ricompila il Bicep nel job di deploy. Quindi tra l'anteprima e il deploy possono cambiare: un commit arrivato nel frattempo, una versione di `az bicep` diversa, un parametro risolto a runtime. Approvi A, parte B.

E in un ambiente dove avevamo già visto un redeploy [cancellare le app settings]({% post_url 2026-09-25-redeploy-cancella-app-settings %}) e un indice di loop [spostare i content share]({% post_url 2026-10-26-l-ordine-degli-addendi-cambia-il-content-share %}), "approvare alla cieca un deploy incrementale" era esattamente il tipo di rischio che volevamo chiudere.

## L'analisi

### Cosa ti dà il what-if

`az deployment group what-if` confronta il template con lo stato reale e ti dice, risorsa per risorsa, cosa verrebbe **creato, modificato, cancellato o lasciato com'è** — con, per le modifiche, il valore prima → dopo. È l'unico modo per rispondere a "cosa cambia davvero?" prima di cambiarlo.

Ma da solo non basta. Se il what-if gira in un job e il deploy in un altro che ricompila tutto, il what-if è solo un'indicazione, non una garanzia.

### L'idea: approvare un artefatto, non un'intenzione

Il punto chiave è separare **cosa viene calcolato** da **cosa viene applicato**, e congelare il primo:

```mermaid
flowchart TD
    A[Push / avvio manuale] --> B[Job preview]
    B --> C["az bicep build + build-params<br/>→ template.json + params.json"]
    C --> D["what-if su quei file<br/>→ pubblicato nella Summary"]
    D --> E["upload-artifact:<br/>i JSON compilati"]
    E --> F{Approvazione<br/>environment GitHub}
    F -- approvato --> G[Job deploy]
    G --> H["download-artifact:<br/>gli STESSI JSON"]
    H --> I["az deployment group create<br/>sugli stessi file"]
```

Il job di preview **compila** il Bicep e i `.bicepparam` in JSON, ci fa girare il what-if, e poi **carica quei JSON come artifact**. Il job di deploy non ricompila niente: **scarica gli stessi JSON** e li applica. Quello che il revisore ha approvato è, byte per byte, quello che parte.

## La soluzione

### Il job di preview: compila, mostra, congela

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

      - name: Compila il Bicep e i parametri in JSON
        run: |
          set -euo pipefail
          az bicep build-params --file "$PARAM_FILE"    --outfile "$RUNNER_TEMP/params.json"   --only-show-errors
          az bicep build        --file "$TEMPLATE_FILE" --outfile "$RUNNER_TEMP/template.json" --only-show-errors

      - name: What-if (nella Summary della run)
        run: |
          set -euo pipefail
          az deployment group what-if -g "$RESOURCE_GROUP" \
            -f "$RUNNER_TEMP/template.json" -p "@$RUNNER_TEMP/params.json" \
            --exclude-change-types Ignore | tee "$RUNNER_TEMP/whatif.txt"
          {
            echo "## What-if"; echo; echo '```'; cat "$RUNNER_TEMP/whatif.txt"; echo '```'
          } >> "$GITHUB_STEP_SUMMARY"

      # Il job di deploy applica ESATTAMENTE questi file:
      # quello che il revisore approva è quello che parte
      - name: Carica i JSON compilati
        if: env.MODE == 'deploy'
        uses: actions/upload-artifact@v4
        with:
          name: compiled
          path: |
            ${{ runner.temp }}/template.json
            ${{ runner.temp }}/params.json
          retention-days: 7
```

Due dettagli che valgono oro:

- **`--exclude-change-types Ignore`** toglie dal what-if il rumore delle risorse che esistono nel resource group ma non sono nel template: in modalità incrementale non vengono toccate, quindi elencarle non serve. Restano solo i cambiamenti veri. Una Summary leggibile è una Summary che la gente legge davvero.
- **`--only-show-errors`** sui comandi `az bicep`: i warning di `az` finirebbero mescolati all'output e, se poi lo parsi, lo rompono. (Lezione imparata a mie spese anche altrove.)

### Il job di deploy: scarica e applica, dietro approvazione

```yaml
  deploy:
    name: Deploy
    needs: preview
    if: (inputs.mode || 'deploy') == 'deploy'
    runs-on: ubuntu-latest
    environment: <nome-environment-con-approvazione>   # 👈 il gate è qui
    steps:
      - name: Scarica gli STESSI JSON compilati
        uses: actions/download-artifact@v4
        with:
          name: compiled
          path: ${{ runner.temp }}

      - uses: azure/login@v2
        with:
          creds: ${{ secrets.AZURE_CREDENTIALS }}

      - name: Deploy (incrementale, sui file approvati)
        run: |
          set -euo pipefail
          az deployment group create -g "$RESOURCE_GROUP" -n "deploy-$(date -u +%Y%m%d%H%M%S)" \
            -f "$RUNNER_TEMP/template.json" -p "@$RUNNER_TEMP/params.json" -o json
```

La riga che fa tutta la differenza è **`environment: <nome-environment>`**. In GitHub, un *environment* può avere una *protection rule* di tipo **required reviewers**: finché un revisore non approva, il job resta in pausa e non parte niente. Non serve codice: è una regola che si configura una volta nelle impostazioni del repo.

Il risultato è che il revisore, nella pagina della run, vede la Summary del what-if (cosa cambia), e solo dopo clicca "approva". E ciò che parte è l'artefatto che ha visto, non una nuova compilazione.

> L'approvazione dell'environment vale per il **job**, non per i file. Da sola non garantisce che il deploy usi gli stessi bit del what-if: quello lo garantisce il passaggio dei JSON compilati come artifact. Le due cose insieme chiudono il cerchio; una sola lascia una fessura.
{: .prompt-warning }

### "Modifico solo il necessario": è il deploy incrementale, letto bene

Qui si chiude il discorso del titolo. Deployiamo **da un solo Bicep** che descrive tutto l'ambiente, ma non riscriviamo tutto l'ambiente a ogni run: la modalità incrementale di ARM applica solo il delta tra template e stato reale. Il what-if è la **lettura anticipata di quel delta**. Quindi:

- se cambi una sola chiave in un `.bicepparam`, il what-if mostra una sola riga `Modify`, e il deploy tocca solo quella;
- se il what-if mostra `Modify` o `Delete` su qualcosa che non ti aspettavi, è un segnale di allarme da capire **prima** di approvare, non un danno da scoprire dopo.

### Una guardia in più sugli effetti collaterali

Il what-if dice cosa cambia *dentro* il template. Non dice cosa si rompe *fuori*. Nel nostro caso una risorsa aveva un collegamento esterno (un workspace che doveva puntare a una certa regola), e un deploy poteva lasciarlo disallineato senza che il what-if dicesse nulla. Abbiamo aggiunto un check esplicito che scrive un **warning nella Summary** se quel collegamento non è più valido:

```bash
if [ "${linked_id,,}" != "${expected_id,,}" ]; then
  echo "::warning::il collegamento esterno non è più valido: risorsa deployata ma inattiva"
  echo "> **Warning:** collegamento non valido, la risorsa è inattiva." >> "$GITHUB_STEP_SUMMARY"
fi
```

Il what-if copre il template; i check custom coprono quello che il template non vede.

## Gli effetti

- ✅ **Approvi il diff che hai visto.** Il deploy applica l'artefatto compilato nel preview, non una ricompilazione successiva. Niente "approvi A, parte B".
- ✅ **Il what-if è in cima alla pagina della run**, nella Summary: chi approva non deve andare a scavare nei log.
- ✅ **Il gate è una impostazione, non codice:** l'environment GitHub con *required reviewers* si configura una volta e vale per ogni run.
- ✅ **Il deploy incrementale smette di fare paura**, perché il suo delta lo leggi prima. Una `Modify` inattesa si ferma all'approvazione.
- ⚠️ **L'artifact ha una finestra di validità.** Se tra preview e approvazione passano giorni, lo stato reale di Azure può essere cambiato sotto i piedi, e l'artefatto approvato non riflette più la realtà. Per i cambi sensibili conviene rilanciare il what-if appena prima di approvare.
- ⚠️ **Il what-if non è onnisciente.** Alcune proprietà non le sa calcolare in anteprima e le segna sempre come "da cambiare" (tipicamente i valori che dipendono da proprietà di altre risorse), e i collegamenti verso risorse esterne non li vede. I check custom restano necessari.
- ⚠️ **`environment` non protegge i secret da solo.** Le *required reviewers* fermano il job, ma chi ha accesso in scrittura ai workflow può comunque esfiltrare un secret se glielo lasci fare: la protezione vera sta nei permessi del repo, non solo nel gate di approvazione.

## TL;DR

> In un deploy incrementale da un solo Bicep, "approva" spesso vuol dire dare il via libera a un template non ancora compilato. Il fix: il job di preview compila Bicep + `.bicepparam` in JSON, ci fa girare `az deployment group what-if` (con `--exclude-change-types Ignore` per leggibilità) e **carica quei JSON come artifact**; il job di deploy, dietro l'approvazione di un **environment GitHub con required reviewers**, scarica gli **stessi** JSON e li applica. Così approvi esattamente il diff che hai visto. Il what-if è la lettura anticipata del delta incrementale — e per quello che il template non vede (collegamenti esterni), aggiungi check custom che scrivono nella Summary. ✅
{: .prompt-tip }
