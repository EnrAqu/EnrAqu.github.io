# Versione inglese del sito: design

## Perché

Il pubblico in mente sono i recruiter che arrivano dal profilo, ma è soprattutto un esercizio di stile. Il sito resta quello che è: un blog personale in italiano. L'inglese è una seconda porta d'ingresso, non un sito diverso.

## Obiettivi

- **Sito specchio (opzione A):** ogni pagina e ogni post esiste anche in inglese.
- Lo switch nello stile del sito: `lang --en` / `lang --it`, accanto a `theme --light`.
- L'italiano resta la lingua principale (`x-default`). Nessun vecchio URL cambia.
- About e Progetti in inglese curati con attenzione, perché sono le pagine che guarda un recruiter.

## Non obiettivi

- Niente redirect automatico in base alla lingua del browser.
- Niente traduzione automatica nel browser e niente gem di i18n (tipo `jekyll-polyglot`).
- Niente terza lingua: la struttura la permetterebbe, ma non la prepariamo.

## Anti-obiettivi (falliremmo anche se tutto "funziona")

- Si rompe un link vecchio o un commento Giscus esistente.
- L'inglese suona tradotto parola per parola: le battute vanno adattate, il tono "chill" deve restare.
- Nelle pagine italiane compaiono post inglesi, o il contrario: home, categorie, tag, archivi, ricerca, feed.
- Nella traduzione rientra un dato che l'anonimizzazione aveva tolto.

## Approcci considerati

| | Approccio | Scelto? |
|---|---|---|
| A | Sito specchio: tutto tradotto | ✅ scelto dall'utente |
| B | Interfaccia più post scelti | no: il blog in inglese sarebbe sembrato a metà |
| C | Traduzione automatica nel browser | scartato: qualità bassa, invisibile a Google, tono perso |

## Decisioni prese (con l'utente)

- **URL:** l'italiano resta dov'è. L'inglese sta sotto `/en/`, con slug inglesi (`/en/posts/the-database-was-offline/`).
- **Collegamento tra traduzioni:** il post italiano è identificato dal suo slug. Il post inglese dichiara `ref: <slug-italiano>`. Anche le pagine (home, about…) hanno un `ref`.
- **Lingua di una pagina:** `lang` nel front matter, dato dai default per cartella (`_posts/` → `it`, `_posts/en/` → `en`).
- **Testi dell'interfaccia:** `_data/i18n.yml`, letto dai layout secondo la lingua della pagina.
- **Switch:** porta alla traduzione della pagina corrente, con una View Transition. Senza traduzione porta alla home dell'altra lingua (con l'opzione A succede solo per errore, e un test lo impedisce).
- **SEO:** `hreflang` reciproci più `x-default` verso l'italiano; `<html lang>` e `og:locale` della pagina.
- **Ricerca e feed:** uno per lingua (`/search.json` e `/en/search.json`; `/feed.xml` e `/en/feed.xml`).
- **Giscus:** thread separati per lingua (mapping `pathname`, invariato); la lingua del widget segue la pagina.

## Scelte mie (correggibili)

- **Un generatore locale in `_plugins/`** al posto di `jekyll-paginate` e `jekyll-archives`. Nessuno dei due filtra per lingua: con loro la home e le pagine delle categorie mescolerebbero italiano e inglese. Il generatore fa le pagine paginate e quelle di categorie e tag per ogni lingua. Il sito si compila già con GitHub Actions, quindi un plugin locale si può usare.
- **Feed scritto a mano** (due template Atom) al posto di `jekyll-feed`, per lo stesso motivo.
- **Categorie:** slug uguali nelle due lingue (`/categories/azure/` e `/en/categories/azure/`); le descrizioni in inglese stanno in `_data/categories.yml`.
- **Tag:** nei post inglesi i tag sono in inglese (`idempotency`, non `idempotenza`). `azure-dal-campo` diventa `azure-from-the-field`.
- **Transizione dello switch:** il post italiano e quello inglese usano gli stessi `view-transition-name` (calcolati dal `ref`): passando di lingua l'intestazione si trasforma invece di sparire.
- **Animazione:** al cambio di lingua compare per un attimo `$ export LANG=en_US.UTF-8` (oppure `it_IT`), solo con `prefers-reduced-motion: no-preference`.
- **Avviso una tantum:** su una pagina italiana, se il browser è in inglese, una riga "Read this in English →" chiudibile e ricordata in `localStorage`. Nessun redirect.
- **404:** GitHub Pages ne serve una sola, quindi diventa bilingue.
- **Da ora:** ogni post nuovo nasce nelle due lingue (regola in `CLAUDE.md`).
- **Traduzioni:** le scrivo io, adattando le battute. Tu le rileggi prima del push.

## Cosa resta a chi costruisce

Struttura interna del generatore, formato preciso di `i18n.yml`, testi inglesi dell'interfaccia.
