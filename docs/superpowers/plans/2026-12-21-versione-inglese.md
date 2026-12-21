# Versione inglese: piano di implementazione

> **Per chi esegue:** usa superpowers:executing-plans, un task alla volta. Gli step usano le checkbox (`- [ ]`).

**Obiettivo:** il sito esiste anche in inglese sotto `/en/`, con uno switch `lang --en` / `lang --it`.

**Architettura:**
- La lingua di ogni pagina viene da `lang` nel front matter, coi default per cartella.
- Un generatore locale (`_plugins/i18n_pages.rb`) crea home paginate, categorie e tag per ogni lingua, al posto di `jekyll-paginate` e `jekyll-archives`.
- Le traduzioni si collegano con `ref`.

**Stack:** Jekyll 4.4, Liquid, un plugin Ruby locale, Minitest + Nokogiri.

**Spec:** `docs/superpowers/specs/2026-12-21-versione-inglese-design.md`

## Vincoli globali

- Nessun URL di `test/fixtures/urls-before.txt` sparisce, e le pagine italiane non cambiano contenuto.
- Permalink dei post italiani invariato: `/posts/:title/`. Quelli inglesi: `/en/posts/:title/`.
- Le pagine italiane elencano solo post `lang: it`, quelle inglesi solo post `lang: en`: home, categorie, tag, archivi, about (git log), ricerca, feed.
- `view-transition-name` unico in ogni pagina.
- Animazioni dentro `prefers-reduced-motion: no-preference`; senza JS tutto resta leggibile.
- Anonimizzazione di `CLAUDE.md` anche nelle traduzioni.
- Prima di ogni commit: build + test + htmlproofer. I commit restano sul `main` locale. Nessun trailer `Co-Authored-By` o di attribuzione. **Push solo alla fine e solo su richiesta**, così online non va mai un sito tradotto a metà.

## Da guardare in review

1. **View Transitions nello switch:** IT ed EN hanno nomi uguali tra pagine diverse, ma ogni nome deve restare unico dentro la stessa pagina.
2. **Commenti Giscus esistenti:** restano attaccati agli URL italiani (pathname invariato).
3. **Date e tempo di lettura in inglese:** "18 Dec 2026", "5 min read". Niente "dic" nelle pagine inglesi.
4. **Tag con lo stesso slug nelle due lingue** (`bicep`): devono restare pagine separate e filtrate.
5. **Post futuri o `published: false`:** il generatore li deve saltare come faceva `jekyll-paginate`.

---

### Task 1: Fondamenta i18n

**File:**
- Crea: `_data/i18n.yml`, `_includes/date.html`.
- Modifica: `_config.yml` (default `lang`), `_layouts/default.html`, `_includes/nav.html`, `footer.html`, `hero.html`, `reading-time.html`, `search.html`, `post-tile.html`, `_layouts/*`.
- Rimuovi: `_includes/date-it.html` (sostituito da `date.html`).

**Interfacce:**
- `page.lang`: `it` oppure `en`.
- `site.data.i18n[page.lang].<chiave>`: testi dell'interfaccia.
- `{% include date.html date=… lang=… %}`.

- [ ] Test: `test_html_lang_follows_page` (le pagine italiane hanno `lang="it-IT"`, come oggi) e `test_i18n_keys_match` (in `i18n.yml` le chiavi `it` ed `en` sono le stesse). Eseguili: il secondo fallisce perché il file non esiste.
- [ ] Nei default di `_config.yml`: `lang: it` per tutto, `lang: en` per i path `_posts/en`, `_tabs/en`, `_projects/en`, `en`. `<html lang>`: `it-IT` oppure `en-US`, da `i18n.yml`.
- [ ] Sposta in `i18n.yml` ogni testo italiano dei layout e degli include: nav, aria-label, hero, pager, tempo di lettura, mesi, footer, ricerca.
- [ ] Verde: suite completa e htmlproofer. Le pagine italiane producono lo stesso HTML di prima, salvo `date-it` → `date`. Controllalo con un diff di `_site` prima e dopo.
- [ ] Commit: `feat(i18n): testi dell'interfaccia in _data/i18n.yml e lingua per pagina`

### Task 2: Generatore per lingua (paginazione, categorie, tag)

**File:**
- Crea: `_plugins/i18n_pages.rb`.
- Modifica: `Gemfile` e `Gemfile.lock` (via `jekyll-paginate` e `jekyll-archives`), `_config.yml`, `index.html`, `_layouts/home.html`, `category.html`, `tag.html`.

**Interfacce:**
- Produce le pagine `/`, `/page2/`, `/en/`, `/en/page2/`, `/categories/<slug>/`, `/en/categories/<slug>/`, `/tags/<slug>/`, `/en/tags/<slug>/`.
- Ogni pagina generata ha `page.lang`, `page.posts` (i post della lingua) e `page.pager` (`page`, `total_pages`, `previous_path`, `next_path`).
- Il generatore salta i post `published: false` o con data futura, perché Jekyll non li carica.

- [ ] Test, inizialmente rossi:
  - `test_pages_list_only_their_language`: ogni tessera di `/`, `/page2/` e `/categories/*/` punta a `/posts/`, ogni tessera di `/en/…` punta a `/en/posts/`.
  - `test_en_home_paginates`: `/en/` ha min(9, n) tessere.
- [ ] Per tenerli rossi in modo significativo, crea un post inglese di prova in `_posts/en/`. Va poi sostituito dalla traduzione vera nel Task 7.
- [ ] Implementa il generatore: `Jekyll::Generator`, priorità `:low`, raggruppa `site.posts.docs` per `lang`. Slug di categorie e tag con `Jekyll::Utils.slugify`, come faceva `jekyll-archives`, così gli URL vecchi restano uguali.
- [ ] Adatta `test_home_has_nine_tiles_and_page2` e i test di categorie e tag: contano solo i post italiani.
- [ ] Verde: `test_every_old_url_still_exists` più suite completa e htmlproofer.
- [ ] Commit: `feat(i18n): home, categorie e tag generati per lingua`

### Task 3: Pagine inglesi, switch e hreflang

**File:**
- Crea:
  - `en/index.html`;
  - `_tabs/en/{about,projects,categories,tags,archives}.md`, con permalink espliciti `/en/<nome>/`;
  - `_projects/en/*.md`;
  - `_includes/lang-switch.html`.
- Modifica: `_includes/head.html` (hreflang), `nav.html`, `404.html` (bilingue), `_layouts/post.html` e `post-tile.html` (nomi delle transizioni dal `ref`), `_data/categories.yml` (descrizioni in inglese).

**Interfacce:**
- `lang-switch.html` calcola `alt_url`:
  - post italiano → post inglese con `ref == page.slug`;
  - post inglese → post italiano con `slug == page.ref`;
  - pagine → stesso `ref`;
  - nessuna corrispondenza → home dell'altra lingua.

- [ ] Test, inizialmente rossi:
  - `test_lang_switch_points_to_existing_page`: su ogni pagina il link dello switch esiste in `_site`.
  - `test_hreflang_reciprocal`: se A punta a B, B punta ad A; c'è `x-default` verso l'italiano.
  - `test_en_pages_exist`: `/en/about/`, `/en/projects/`, `/en/categories/`, `/en/tags/`, `/en/archives/`.
  - `test_whoami_en_no_private_or_client_data`: stessa lista di `test_whoami_no_private_or_client_data`.
- [ ] Switch: `lang --en` sulle pagine italiane, `lang --it` su quelle inglesi, `hreflang` sul link, prima di `theme`. Su mobile non deve far uscire la nav dai 390 px: verificalo in Chromium.
- [ ] About in inglese: JSON del terminale con chiavi inglesi (`name`, `job`, `based_in`, …) e testi curati per un recruiter. Progetti tradotti.
- [ ] Nomi delle transizioni: `post-{{ ref }}`, dove `ref` è lo slug italiano, oppure `page.ref` per i post inglesi.
- [ ] Verde: suite completa, htmlproofer, `test_view_transition_names_are_unique_per_page` su tutte le pagine.
- [ ] Commit: `feat(i18n): pagine inglesi, switch lang e hreflang`

### Task 4: Ricerca, feed, Giscus e SEO per lingua

**File:**
- Crea: `en/search.json`, `_includes/atom.xml`, `feed.xml`, `en/feed.xml`.
- Modifica: `search.json`, `assets/js/search.js` (indice da `data-search-src`), `_includes/giscus.html`, `Gemfile` e `_config.yml` (via `jekyll-feed`).

- [ ] Test, inizialmente rossi:
  - `test_search_index_per_language`: `/search.json` solo URL `/posts/`, `/en/search.json` solo `/en/posts/`.
  - `test_feed_per_language`: Atom valido, con lo stesso filtro, e `/feed.xml` resta al suo posto.
  - `test_giscus_lang_follows_page`: `data-lang` vale `it` oppure `en`.
- [ ] Implementa. Il `<link rel="alternate" type="application/atom+xml">` in `head.html` punta al feed della lingua. Verifica che `jekyll-seo-tag` emetta `og:locale` `en_US` sulle pagine inglesi.
- [ ] Verde: suite completa e htmlproofer.
- [ ] Commit: `feat(i18n): ricerca, feed e commenti per lingua`

### Task 5: Animazione dello switch e avviso una tantum

**File:**
- Crea: `assets/js/lang.js`, `_sass/_lang.scss` (importato in `main.scss`).

- [ ] Test, inizialmente rossi:
  - `test_lang_switch_animation_motion_guarded`: le regole `.lang-typing` stanno solo dentro `no-preference`.
  - `test_en_notice_hidden_without_js`: l'avviso parte con `hidden` e senza JS non compare.
- [ ] `lang.js`:
  - al click sullo switch salva `sessionStorage.langSwitch = 'en_US'` (oppure `'it_IT'`);
  - nella pagina d'arrivo, se c'è quel valore, mostra per circa 600 ms la riga `$ export LANG=en_US.UTF-8` nella testata, poi la cancella;
  - avviso: solo su pagine italiane con una traduzione, se `navigator.language` inizia per `en` e `localStorage.langNotice` non è `dismissed`.
- [ ] Verifica in Chromium (desktop e 390 px, due temi): switch, transizione dell'intestazione, avviso, chiusura.
- [ ] Commit: `feat(i18n): animazione export LANG e avviso per chi legge in inglese`

### Task 6: Regole per il futuro

**File:**
- Modifica: `CLAUDE.md` e `README.md`. Il README parla ancora di Chirpy: va riscritto in breve.

- [ ] In `CLAUDE.md`:
  - sezione "Versione inglese": cartelle, `ref`, `i18n.yml`, generatore;
  - regola: ogni post nuovo nasce nelle due lingue;
  - tag inglesi e `azure-from-the-field`;
  - colonna "EN" nel registro dei post;
  - Giscus `lang` per pagina.
- [ ] Commit: `docs: regole per la versione inglese`

### Task 7: Traduzione dei post (tre blocchi)

**File:**
- Crea: `_posts/en/YYYY-MM-DD-<english-slug>.md`, stessa data e stesse categorie, tag in inglese, `ref: <slug-italiano>`.
- Rimuovi: il post di prova del Task 2.

Blocchi, uno per commit:
- **7a:** Hello World, Backpressure di Natale, app settings, database lento, WEBSITES_ENABLE_APP_SERVICE_STORAGE.
- **7b:** Un Bicep per domarli tutti, content share, ASN (flashback), base64, Evento-saga-comando.
- **7c:** revisioni APIM, approvare il deploy, bolletta di Log Analytics, Log Analytics a dieta.

Regole di traduzione:
- adattare, non tradurre parola per parola;
- stessa struttura (`## The problem` / `## The analysis` / `## The solution` / `## The effects` / `## TL;DR`);
- diagrammi Mermaid tradotti;
- codice uguale, commenti nel codice tradotti;
- link interni verso le versioni `/en/`;
- nessun numero o fatto nuovo.

- [ ] Test, inizialmente rosso: `test_every_post_has_translation`. Ogni post italiano pubblicato ha un post inglese con `ref` uguale al suo slug, e viceversa ogni `ref` esiste.
- [ ] Per ogni blocco: traduci, controlla con `grep` l'anonimizzazione (nessun nome già rimosso dall'italiano), esegui build, test e htmlproofer, poi commit (`Add traduzione inglese: <titoli>`).
- [ ] Alla fine il test è verde.

### Task 8: Verifica finale e review

- [ ] Review di tutto il ramo, da un reviewer nuovo, sui cinque punti di "Da guardare in review".
- [ ] Giro in Chromium: IT → EN → IT su un post, sulla home, sull'About e sui Progetti; ricerca in entrambe le lingue; 404.
- [ ] Prima di fare push, ti mostro il riepilogo e un paio di traduzioni da rileggere. Il push su `main`, cioè la pubblicazione, avviene solo con il tuo sì.
