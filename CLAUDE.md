# CLAUDE.md

Blog personale di Enrico Aquilano: https://EnrAqu.github.io

## Scope

- Post tecnici su **Azure, DevOps, .NET** (e dintorni: SQL, IaC, PowerShell).
- La fonte principale sono **casi reali di lavoro**: problemi incontrati sul campo, come sono stati analizzati e risolti.
- Niente post generici "cos'è X": ogni post parte da un problema concreto.

## Stile dei post

- **Lingua: italiano.** Termini tecnici in inglese dove è naturale (deploy, app settings, timeout…).
- **Tono chill**, colloquiale, mai noioso: qualche battuta, qualche emoji (☕ 🙃 🔍 ✅ ⚠️), senza esagerare.
- **Struttura fissa** per i post da casi reali:
  1. intro breve con il gancio;
  2. `## Il problema`
  3. `## L'analisi`
  4. `## La soluzione`
  5. `## Gli effetti`, a punti con ✅ (benefici) e ⚠️ (trade-off, cose da sapere);
  6. `## TL;DR`, come callout `{: .prompt-tip }`.
- Ogni tanto anche un **"pensiero"**: nessun incidente, solo una regola o una cosa capita con il tempo, raccontata con un esempio semplice. Struttura libera con `## TL;DR` finale, tag `pensieri` (non `azure-dal-campo`).
- Usa le **feature del tema** per spezzare il testo:
  - callout `{: .prompt-tip }`, `{: .prompt-warning }`, `{: .prompt-info }`, `{: .prompt-danger }` sotto un blockquote;
  - diagrammi **Mermaid** (`mermaid: true` nel front matter) per catene causali e flussi;
  - tabelle per metriche e confronti;
  - snippet di codice reali ma generalizzati (bash/az, bicep, sql, csharp).
- **Onestà tecnica**: non inventare risultati, numeri o default non verificati. Se qualcosa non è stato confermato, dirlo ("non do per scontato…").

## Anonimizzazione (obbligatoria)

I casi vengono da progetti di clienti. Nei post **non** devono comparire:
- nomi di clienti o progetti, nome dell'azienda per cui lavoro, nomi di resource group, app, registry, database, stored procedure;
- tag di immagini, ID, URL interni, credenziali, region specifiche se non necessarie.

Usa placeholder (`<nome-function-app>`, `<nome-db>`) o descrizioni generiche ("la stored procedure dei prodotti").

## Front matter

```yaml
---
title: "Titolo del post"
date: YYYY-MM-DD 00:00:00 +0200   # +0100 in inverno
categories: [Azure, <Sottocategoria>]
tags: [tag-in-kebab-case, azure-dal-campo]
mermaid: true   # solo se il post ha diagrammi
---
```

- File: `_posts/YYYY-MM-DD-slug-in-italiano.md`. Il permalink è `/posts/:title/`, cioè lo slug del file senza la data.
- Il tag **`azure-dal-campo`** identifica la serie di post nati da incidenti reali.

## Sito: tecnologia e personalizzazioni

- Jekyll 4 con un **tema custom** ("terminale + blueprint"), senza gem di tema. Spec e piano in `docs/superpowers/`.
- `lang: it-IT`, `timezone: Europe/Rome`. La description (SEO) è in italiano in `_config.yml`; tagline e testi dell'interfaccia stanno in `_data/i18n.yml` (vedi "Versione inglese").
- **Struttura:**
  - `_plugins/`: `i18n_pages.rb` (pagine per lingua) e due piccoli hook;
  - `_layouts/`: `home`, `post`, `categories`/`category`, `tags`/`tag`, `archives`, `whoami` (About), `projects`/`project`;
  - `_includes/`: pezzi riusabili (`post-tile`, `category-tile`, `repo-card`, `nav`, `search`, `toc`, `giscus`, `mermaid`…);
  - `_sass/`: un partial per area, tutti importati da `assets/css/main.scss`. Colori e font stanno in `_tokens.scss`, per tema chiaro e scuro;
  - `assets/js/`: script piccoli e indipendenti, senza build.
- **Categorie:** colore, emoji e descrizione stanno in `_data/categories.yml`. Il colore è un token di `_tokens.scss` (un test controlla il contrasto nei due temi). Quando nasce una categoria nuova, aggiungila lì, altrimenti usa grigio e 📝. Il colore del post viene dall'**ultima** categoria.
- **Transizioni:** View Transitions tra pagine. La tessera e l'intestazione della pagina di arrivo devono avere lo stesso `view-transition-name`, unico in ogni pagina: un duplicato annulla tutta la transizione.
- **Animazioni** sempre dentro `@media (prefers-reduced-motion: no-preference)`. Senza JS ogni pagina deve restare leggibile.
- `sw.min.js` disinstalla il service worker di Chirpy dai browser dei vecchi visitatori: tienilo almeno fino a metà 2027.
- **Ricerca:** `search.json` (e `en/search.json`) + `assets/js/search.js` (`⌘K`, `Ctrl+K`, `/`).
- `Gemfile.lock` è versionato: CI e locale usano le stesse versioni.
- `jekyll s` non rilegge `_config.yml`: dopo averlo modificato, riavvialo.
- Commenti: **Giscus** sulle Discussions della repo, categoria *Announcements*, mapping `pathname`; la lingua del widget segue la pagina (`it`/`en`).
- Pagine in `_tabs/`: About (`about.md`, "git whoami": il JSON del terminale è nel front matter), Progetti (`projects.md`, "git clone"), categorie, tag e archivi. Ogni progetto è un file in `_projects/`, scritto a mano dai repo pubblici di GitHub.
- `Z-Command.MD` contiene appunti locali ed è escluso dalla build.
- `memory/` contiene file di memoria sui progetti personali (logica, decisioni, stato), uno per progetto. È esclusa dalla build ma è nella repo pubblica, quindi vale l'anonimizzazione. Indice:
  - `memory/second-brain-template.md`: template pubblico di second brain mantenuto da un LLM (pattern di Karpathy, skill di Claude Code).

## Versione inglese

Il sito è uno **specchio**: ogni pagina e ogni post esiste in italiano (lingua principale, `x-default`) e in inglese. Spec in `docs/superpowers/specs/2026-12-21-versione-inglese-design.md`.

- **URL:** l'italiano resta dov'è, l'inglese sta sotto `/en/` con slug inglesi (`/en/posts/<english-slug>/`). Nessun vecchio URL cambia.
- **Cartelle:** `_posts/en/`, `_tabs/en/`, `_projects/en/`, `en/` (home, `search.json`, `feed.xml`). `lang` (`it`/`en`) e `locale` arrivano dai `defaults` di `_config.yml`, per cartella.
- **`ref`:** collega le traduzioni. Il post inglese ha `ref: <slug-italiano>` (nome del file senza data); le pagine (`index.html`, tab, progetti) hanno lo stesso `ref` nelle due lingue. Lo switch `lang --en` / `lang --it` e gli `hreflang` si basano su questo; anche i `view-transition-name` dei post sono calcolati dal `ref`, così passando di lingua l'intestazione si trasforma.
- **Testi dell'interfaccia:** `_data/i18n.yml` (stesse chiavi in `it` ed `en`, le controlla un test). I layout li leggono con `site.data.i18n[page.lang]`: prefisso URL, mesi, titoli, aria-label, messaggi della ricerca, tagline e description delle pagine generate.
- **Generatore:** `_plugins/i18n_pages.rb` crea home paginata, categorie e tag per ogni lingua, al posto di `jekyll-paginate` e `jekyll-archives` (non filtrano per lingua). Le liste di una lingua contengono solo i post di quella lingua: home, categorie, tag, archivi, git log dell'About, ricerca, feed.
- **Categorie:** stessi slug nelle due lingue; descrizione inglese in `_data/categories.yml` (`desc_en`).
- **Tag:** nei post inglesi sono in inglese (`idempotency`, non `idempotenza`); `azure-dal-campo` diventa `azure-from-the-field`, `pensieri` diventa `thoughts`.
- **Ricerca e feed:** uno per lingua (`/search.json`, `/en/search.json`, `/feed.xml`, `/en/feed.xml`); il feed Atom è scritto a mano (`_includes/atom.xml`).
- **Giscus:** `data-lang` segue la pagina, thread separati per lingua (mapping `pathname`).
- **Switch e avviso:** `assets/js/lang.js` mostra `$ export LANG=...` dopo il cambio e, sulle pagine italiane con traduzione, una riga "Read this in English →" per chi ha il browser in inglese (chiudibile, ricordata in `localStorage`). Nessun redirect automatico.
- **404:** una sola per tutto il sito (GitHub Pages), bilingue.
- **Regola per il futuro:** ogni post nuovo nasce **nelle due lingue**, nello stesso commit. Il post inglese ha stessa data e stesse categorie, `ref`, tag in inglese, stessa struttura (`## The problem` / `## The analysis` / `## The solution` / `## The effects` / `## TL;DR`), tono chill adattato (non parola per parola), codice uguale con commenti tradotti, Mermaid tradotti, link interni verso le versioni `/en/`. L'anonimizzazione vale anche per l'inglese: si traduce solo ciò che dice il post italiano. `test_every_post_has_translation` fallisce se manca una traduzione.
- Ogni nuovo post va aggiunto al registro qui sotto, con la colonna **EN**.

## Build, verifica, deploy

```bash
bundle exec jekyll s                     # anteprima locale
JEKYLL_ENV=production bundle exec jekyll b
bundle exec ruby -Itest test/site_test.rb
bundle exec htmlproofer _site --disable-external \
  --ignore-urls "/^http:\/\/127.0.0.1/,/^http:\/\/0.0.0.0/,/^http:\/\/localhost/"
```

- `.github/workflows/pages-deploy.yml`: ogni push su un branch lancia build + test; su `main` pubblica anche il sito e controlla che online ci sia proprio quel commit (`/version.txt`).
- In Settings > Pages la sorgente deve restare **GitHub Actions**. Con "Deploy from a branch" GitHub pubblica anche i file grezzi della repo, e vince chi finisce per ultimo (successo il 2026-12-18: sito rotto).
- Prima di un commit, esegui sempre build + test + htmlproofer. `test/site_test.rb` controlla anche che nessun vecchio URL sparisca (`test/fixtures/urls-before.txt`).
- Commit e push solo su richiesta esplicita.

## Idee per i prossimi post

Dai casi reali delle ultime settimane, non ancora scritti:
- **Dry-run mode** in un'integrazione con Azure Functions: invece di scrivere sul sistema esterno, salva payload e parametri della stored procedure su file, con percorso configurabile.
- **Resilienza di una Function HTTP con DB dietro**: retry sugli errori transitori, timeout, `host.json` (`maxConcurrentRequests` e simili).
- **`-WhatIf` negli script PowerShell di deploy Bicep**: post breve, "pillola".
- **Verso il secretless**: Function verso ACR e Storage con managed identity, outbound su VNet, permessi per GitHub Actions.
- **Workbook di Application Insights** con parametri (intervallo temporale, filtri per tabella).

Serie a parte (non `azure-dal-campo`) sul **second brain con Claude Code**: la repo pubblica `second-brain-template`. Contesto completo e scaletta di 5 articoli in `memory/second-brain-template.md`; leggilo prima di scriverne uno.

Per trovarne altri: le sessioni di Claude Code sono in `~/.claude/projects/` (file `.jsonl`, una cartella per progetto).

## Da fare

- Avatar: oggi è l'identicon di GitHub (`https://github.com/EnrAqu.png`). Va caricata una foto su GitHub, oppure messa in `assets/img/`.
- Analytics: GoatCounter non è configurato (serve l'ID).
- Immagini di anteprima per i post (`image:` nel front matter).
- `_projects/utilities.md`: manca una descrizione vera di *Utilities*.
- Pagina Progetti: heatmap dei contributi GitHub.
- Categorie `XMas` e `Hello World`: accorparle o dar loro colore ed emoji.

## Registro dei post

| Data | Post | Tema | EN |
|---|---|---|---|
| 2025-11-29 | Hello World | primo post | ✅ |
| 2025-12-25 | Backpressure di Natale | backpressure con Azure Service Bus, metafora della fabbrica di Babbo Natale | ✅ |
| 2026-09-25 | Il redeploy che ti cancella le app settings | Bicep incrementale + `siteConfig.appSettings` = lista sostituita; fix con `union()` | ✅ |
| 2026-10-02 | Il database era lento ma i query plan erano perfetti | timeout -2 su Function + Azure SQL; il DB era innocente, colpa di payload e piano Consumption | ✅ |
| 2026-10-09 | WEBSITES_ENABLE_APP_SERVICE_STORAGE | Function su immagine ACR: il mount su `/home` copre `wwwroot`, 0 function caricate | ✅ |
| 2026-10-12 | Un Bicep per domarli tutti | metafora del Signore degli Anelli: un entry point con moduli vs un template per risorsa (pro/contro); caso reale: `appSettings` opzionale per singola Logic App, Key Vault reference, guard contro l'override delle settings di piattaforma | ✅ |
| 2026-10-26 | L'ordine degli addendi cambia il content share | `WEBSITE_CONTENTSHARE` calcolato dall'`index` del loop Bicep: app inserite in mezzo all'array spostano le altre su share vuoti (0 function); fix con `ContentShareIndex` fisso, tipo obbligatorio, check duplicati con `fail()`, what-if; buco negli alert | ✅ |
| 2026-11-02 | Il database era offline, gli ASN no | flashback di un caso di anni fa, senza numeri; idempotenza: un handler creava un ASN via endpoint e poi scriveva sul db; db offline + 5 tentativi = 5 ASN; fix con due handler e messaggio `AsnCreated`, scrittura ripetibile, chiave di idempotenza stabile | ✅ |
| 2026-11-07 | Il base64 che non ti serviva | recuperare secret da una pipeline GitHub con echo+base64 aggira il mascheramento = esfiltrazione; ma 4 su 5 non erano segreti (clientId/tenantId/subId si leggono da Azure); il clientSecret perso si affianca con `az ad app credential reset --append` senza rompere i consumer | ✅ |
| 2026-11-17 | Evento, saga, comando, aggregato. Ripeti. | pensiero: la regola evento → saga → comando → handler → aggregato → evento, uguale per saghe orchestrate/coreografate, broker e framework; esempio della pizza a domicilio | ✅ |
| 2026-11-18 | Le revisioni di APIM gestite dalla pipeline | revisioni APIM da pipeline (numero "ultimo+1" per ambiente, current solo se il deploy riesce, rollback via revisioni vecchie, pulizia a 10); template condivisi + una cartella per API; what-if su dev e prd nella Summary; prod deve essere strutturalmente uguale a dev perché il what-if valga | ✅ |
| 2026-11-28 | Approvare il deploy che hai visto davvero | deploy incrementale da un solo Bicep: il job preview compila template+bicepparam in JSON, ci fa il what-if e li carica come artifact; il job deploy (dietro environment GitHub con required reviewers) scarica gli STESSI JSON e li applica; così approvi il diff che hai visto; check custom per i collegamenti esterni che il what-if non vede | ✅ |
| 2026-12-11 | La bolletta di Log Analytics triplicata | ingestione da 1,6 a 5,3 GB/giorno: l'extension bundle `[1.*, 2.0.0)` aggiorna il runtime Logic App, che logga `WorkflowDispatcher` a Information; conto run × dispatch × righe × KB; fix `host.json`, `HttpClient` a Warning, polling a Debug | ✅ |
| 2026-12-18 | Log Analytics a dieta | DCR `WorkspaceTransforms` trovata nel portale e portata in Bicep (`.kql` con `loadTextContent`); regola d'oro: solo righe riuscite o sotto Warning; simulazione sui dati reali, quirk del what-if, workbook adattato; −54% e ~820 MB/giorno stimati in più (deploy finale non ancora misurato) | ✅ |

Aggiorna questa tabella a ogni nuovo post (colonna **EN**: ✅ quando esiste la traduzione).
