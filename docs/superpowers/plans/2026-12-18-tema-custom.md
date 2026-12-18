# Tema custom "terminale + blueprint" Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** sostituire il tema Chirpy con un tema Jekyll scritto nella repo: tessere animate, transizioni cross-document tra pagine, tema chiaro e scuro, pagine `git whoami` e `git clone`, mantenendo tutti gli URL di oggi.

**Architecture:** Jekyll 4 con plugin standard (seo-tag, feed, sitemap, archives, paginate). Layout e include Liquid nella repo, un solo foglio SCSS diviso in partial, JS vanilla in piccoli file per funzione, nessun framework. Le transizioni tra pagine usano la View Transitions API cross-document (`@view-transition` + `view-transition-name` uguali sulle due pagine). I test sono Minitest + Nokogiri sull'output di `_site`.

**Tech Stack:** Jekyll ~> 4.3, jekyll-seo-tag, jekyll-feed, jekyll-sitemap, jekyll-archives, jekyll-paginate, rouge, Sass (jekyll-sass-converter), Minitest, Nokogiri, html-proofer 5, Mermaid e Giscus da CDN.

**Spec:** `docs/superpowers/specs/2026-12-18-tema-custom-design.md`. Riferimenti visivi: `.superpowers/brainstorm/68460-1797599264/content/mix-a-c.html` (home e post) e `pagine.html` (sezioni About e Progetti; la mappa delle categorie è scartata).

## Global Constraints

- I post in `_posts/` **non si modificano**: né corpo né front matter.
- Gli URL restano quelli di oggi: post `/posts/:title/`, pagine `/:title/` (`/about/`, `/projects/`, `/categories/`, `/tags/`, `/archives/`), `/categories/<slug>/`, `/tags/<slug>/`, `/page2/`, `/feed.xml`, `/sitemap.xml`, `/404.html`. Il test di Task 1 è la fonte di verità.
- `lang: it-IT`, `timezone: Europe/Rome`, date in italiano (es. "11 dic 2026").
- Palette scura: fondo `#0d1117`, pannelli `#161b22`, bordi `#30363d`, testo `#c9d1d9`, muted `#8b949e`, azzurro `#58a6ff`, verde `#7ee787`, giallo `#ffd166`, rosa `#ff9fd6`. Tema chiaro: fondo `#f6f8fa`, tessere bianche, accenti scuriti fino al contrasto WCAG AA sul testo.
- Font: testo con font di sistema sans-serif; accenti (titoli, nav, prompt, codice) in `"JetBrains Mono", ui-monospace, "SF Mono", Menlo, monospace`. Il corpo dei post **mai** in monospace.
- Easing: `--ease: cubic-bezier(.16,1,.3,1)` per gli ingressi, `--spring: cubic-bezier(.3,1.6,.5,1)` per gli hover. Gli ingressi durano al massimo ~1 s in tutto per pagina.
- Con `prefers-reduced-motion: reduce` si spengono ingressi, digitazione, griglia che scorre, view transitions e la rivelazione circolare del tema.
- Senza JS e senza View Transitions (Firefox) tutto il contenuto è visibile e la navigazione funziona normalmente.
- Voci di menu: `~/home`, `~/categorie`, `git whoami` (→ `/about/`), `git clone` (→ `/projects/`), più ricerca e interruttore del tema.
- Anonimizzazione (CLAUDE.md): nessun nome di clienti in testi, esempi o dati.
- **Git:** commit solo se Enrico li ha autorizzati per questo lavoro (CLAUDE.md). I commit **non** devono avere la riga `Co-Authored-By` né altre attribuzioni a Claude (preferenza salvata in memoria). Si lavora sul branch `tema-custom`, mai direttamente su `main`.
- Comando di verifica, usato in ogni task: `JEKYLL_ENV=production bundle exec jekyll b && bundle exec ruby -Itest test/site_test.rb && bundle exec htmlproofer _site --disable-external --ignore-urls "/^http:\/\/127.0.0.1/,/^http:\/\/0.0.0.0/,/^http:\/\/localhost/"`. Da qui in poi lo chiamiamo **VERIFY**.

## Review Focus

1. **View Transitions non supportate o JS spento** (Firefox, lettori RSS, crawler): la pagina deve essere completa e leggibile, senza elementi lasciati a `opacity: 0` da un'animazione che non parte. → test in Task 2 (`test_entrance_animations_are_css_only_and_motion_guarded`).
2. **`view-transition-name` duplicato nella stessa pagina**: se due elementi lo condividono, il browser annulla tutta la transizione. → test in Task 4 (`test_view_transition_names_are_unique_per_page`, su tutte le pagine).
3. **Categoria o tag con spazi o maiuscole** (`Hello World`, `Azure Service Bus`, `XMas`): lo slug deve restare quello di oggi. → coperto dal test URL di Task 1.
4. **Categoria assente da `_data/categories.yml`**: il post deve usare colore ed emoji di default, non un `--c` vuoto. → test in Task 3 (`test_unknown_category_falls_back_to_default`).
5. **`localStorage` non disponibile** (Safari in navigazione privata, cookie bloccati): lo script del tema non deve lanciare eccezioni, altrimenti il tema resta incoerente. → test in Task 2 (`test_theme_bootstrap_is_inline_and_guarded`).

---

### Task 1: Rete di sicurezza: URL di oggi e test harness

**Files:**
- Create: `test/fixtures/urls-before.txt`
- Create: `test/site_test.rb`
- Modify: `Gemfile` (gruppo `:test`: `minitest ~> 5.0`, `nokogiri`)
- Modify: `.github/workflows/pages-deploy.yml` (step di test dopo la build, prima di htmlproofer)

**Interfaces:**
- Produces: in `test/site_test.rb`, classe `SiteTest < Minitest::Test` con helper `page(path) -> Nokogiri::HTML::Document` (legge `_site/<path>`, aggiungendo `index.html` se `path` finisce con `/`), `site_paths -> Array<String>` (tutti gli URL di `_site`, normalizzati come in `urls-before.txt`), `all_html_pages -> Array<[String, Nokogiri::HTML::Document]>`, `css -> String` (contenuto di `_site/assets/css/main.css`). I task successivi aggiungono i loro test a questa classe.

- [ ] **Step 1: Crea il branch** `git switch -c tema-custom`.
- [ ] **Step 2: Fotografa gli URL attuali.** Con Chirpy ancora installato: `JEKYLL_ENV=production bundle exec jekyll b`, poi elenca tutti i file `*.html`, `*.xml`, `*.json` di `_site` escluso `assets/`, normalizzati (`/x/index.html` → `/x/`), ordinati, in `test/fixtures/urls-before.txt`. Togli le voci che spariscono **di proposito**: service worker e manifest della PWA (`/sw.js`, `/app.webmanifest`, e simili se compaiono) e i file di Chirpy sotto `/assets/`.
- [ ] **Step 3: Scrivi il test** `test_every_old_url_still_exists`: per ogni riga di `urls-before.txt`, `assert site_paths.include?(url), "URL perso: #{url}"`.
- [ ] **Step 4: Esegui VERIFY.** Expected: PASS (con Chirpy ancora presente, è la verifica che la fotografia è corretta).
- [ ] **Step 5: Aggiungi il test alla CI**: in `pages-deploy.yml` uno step `bundle exec ruby -Itest test/site_test.rb` dopo la build.
- [ ] **Step 6: Checkpoint** (commit se autorizzato): `test: fotografa gli URL attuali e aggiunge i test del sito`.

---

### Task 2: Via Chirpy, layout base, temi e transizioni

**Files:**
- Modify: `Gemfile`: togli `jekyll-theme-chirpy`; aggiungi `jekyll ~> 4.3`, `jekyll-seo-tag`, `jekyll-feed`, `jekyll-sitemap`, `jekyll-archives`, `jekyll-paginate`.
- Modify: `_config.yml`: togli `theme:` e le chiavi solo di Chirpy (`pwa`, `cdn`, `assets`, `pageviews`, `theme_mode`, `compress_html`, `toc`, `analytics`); aggiungi `plugins:` con i cinque plugin; `paginate: 12`, `paginate_path: /page:num/`; `jekyll-archives` con `enabled: [categories, tags]`, `layouts: {category: category, tag: tag}`, `permalinks: {category: /categories/:name/, tag: /tags/:name/}`; in `exclude` aggiungi `docs`, `.superpowers`, `test`. Tieni `kramdown`, `defaults` (layout `post` per i post, `page` per i tab), `comments.giscus`, `social`, `github`.
- Delete: `assets/css/jekyll-theme-chirpy.scss`, `_includes/footer.html` (verrà riscritto), submodule `assets/lib` (`git submodule deinit -f assets/lib && git rm -f assets/lib`, e voce in `.gitmodules`).
- Create: `_layouts/default.html`, `_layouts/page.html`, `_includes/head.html`, `_includes/nav.html`, `_includes/footer.html`, `_includes/theme-bootstrap.html`
- Create: `assets/css/main.scss` (solo front matter vuoto + `@import`), `_sass/_tokens.scss`, `_sass/_base.scss`, `_sass/_nav.scss`, `_sass/_motion.scss`
- Create: `assets/js/theme.js`
- Create: `404.html` (layout `default`, in stile terminale: `$ cd <url>` → `bash: no such file or directory`)
- Test: `test/site_test.rb`

**Interfaces:**
- Consumes: helper di Task 1.
- Produces:
  - `_layouts/default.html`: contenitore di tutte le pagine; incolla `{{ content }}` dentro `<main id="main">`. Le pagine possono passare `page.body_class`, che finisce su `<body>`.
  - Custom property CSS (definite in `_tokens.scss` su `:root[data-theme="dark"]` e `:root[data-theme="light"]`): `--bg --panel --line --fg --muted --azure --green --yellow --pink --orange --purple --ease --spring --mono --sans`. Ogni elemento colorato per categoria legge `--c`.
  - Classe `.rise` (in `_motion.scss`): ingresso dal basso in dissolvenza; il ritardo si imposta con la custom property `--d` (es. `style="--d:.2s"`).
  - `<html data-theme="dark|light">`, impostato da `theme-bootstrap.html` prima del CSS.
  - Funzione globale `window.setTheme(theme: "dark" | "light", originEl?: Element)` in `theme.js`.

- [ ] **Step 1: Scrivi i test che falliscono:**
  - `test_html_lang_is_italian`: ogni pagina di `all_html_pages` ha `html[lang="it-IT"]`.
  - `test_nav_has_terminal_items`: in `/`, `nav a` contiene, nell'ordine, i testi `~/home`, `~/categorie`, `git whoami` (href `/about/`), `git clone` (href `/projects/`); c'è un `button[data-theme-toggle]`.
  - `test_theme_bootstrap_is_inline_and_guarded`: in `/`, il primo `<script>` di `<head>` è inline, precede ogni `link[rel=stylesheet]`, contiene `localStorage`, `prefers-color-scheme` e `try`.
  - `test_cross_document_view_transitions_enabled`: `css` contiene `@view-transition` e `navigation: auto`, dentro un blocco `@media (prefers-reduced-motion: no-preference)`.
  - `test_entrance_animations_are_css_only_and_motion_guarded`: nessun elemento di nessuna pagina ha uno `style` inline che contiene `opacity:0` o `opacity: 0`; in `css`, ogni regola con `animation:` su `.rise` sta dentro `@media (prefers-reduced-motion: no-preference)`.
  - `test_no_chirpy_left`: nessuna pagina contiene `chirpy` (case-insensitive) né riferimenti a `/assets/lib/`.
  - `test_footer_has_social_links`: il footer di `/` ha un link a `https://github.com/EnrAqu`, un `mailto:` preso da `site.social.email` e link a `/tags/`, `/archives/`, `/feed.xml`.
- [ ] **Step 2: Esegui VERIFY.** Expected: FAIL sui nuovi test.
- [ ] **Step 3: Rimuovi Chirpy** (Gemfile, `_config.yml`, submodule, file elencati sopra) ed esegui `bundle install`.
- [ ] **Step 4: Implementa layout, include, token, nav e footer.** Il fondo a griglia "blueprint" è un `background-image` su `body` (due `linear-gradient` da 1px, passo 28px) che scorre lentamente, ma solo sotto `prefers-reduced-motion: no-preference`. Su mobile (< 720px) la nav diventa una riga scorrevole orizzontalmente, non un menu a hamburger. `head.html` usa `{% seo %}` e `{% feed_meta %}`.
- [ ] **Step 5: Implementa `theme-bootstrap.html` e `theme.js`.** Il bootstrap legge `localStorage.theme` dentro un `try/catch`; se non c'è o fallisce, usa `prefers-color-scheme`. `setTheme` salva la scelta (sempre in `try/catch`) e, se esistono `document.startViewTransition` e `originEl` e il movimento è consentito, anima un `clip-path: circle()` che parte dal centro di `originEl` su `::view-transition-new(root)`. Il pulsante mostra `theme --dark` o `theme --light` (il tema verso cui si passa).
- [ ] **Step 6: Esegui VERIFY.** Expected: PASS. Il test degli URL di Task 1 può ancora fallire sulle pagine non ancora rifatte (post, categorie, tag, home, about, projects): va bene, devono esistere al più tardi alla fine di Task 7.
- [ ] **Step 7: Checkpoint**: `feat: tema base senza Chirpy, temi chiaro/scuro e view transitions`.

---

### Task 3: Pagina del post

**Files:**
- Create: `_data/categories.yml`
- Create: `_includes/post-style.html`, `_includes/reading-time.html`, `_includes/date-it.html`, `_includes/toc.html`, `_includes/mermaid.html`, `_includes/giscus.html`
- Create: `_layouts/post.html`
- Create: `_sass/_post.scss`, `_sass/_prose.scss` (testo, tabelle, callout), `_sass/_code.scss` (rouge chiaro e scuro, numeri di riga)
- Create: `assets/js/toc.js`, `assets/js/code-copy.js`
- Test: `test/site_test.rb`

**Interfaces:**
- Consumes: `default.html`, token, `.rise` (Task 2).
- Produces:
  - `_data/categories.yml`: mappa `NomeCategoria: { emoji: String, color: String (var CSS es. "var(--yellow)" o hex), desc: String }`. Voci: `Azure ☁️ azure`, `Bicep 💪 orange`, `Monitoring 📈 yellow`, `DevOps 🚀 green`, `Security 🔐 pink`, `APIM 🧩 purple`, `Functions ⚡ #79c0ff`, `SQL 🗄️ #56d4dd`, `Microservices 🧱 #ff7b72`. `XMas` e `Hello World` restano **fuori**, per esercitare il default. Default: emoji `📝`, colore `var(--muted)`.
  - `{% include post-style.html post=p %}`: produce l'attributo `style="--c:<colore>"` e imposta le variabili Liquid `post_emoji` e `post_cat` dalla **ultima** categoria del post.
  - `{% include reading-time.html content=p.content %}`: produce `"N min"` (parole / 200, arrotondato per eccesso, minimo 1).
  - `{% include date-it.html date=d %}`: produce `"11 dic 2026"` (mesi `gen feb mar apr mag giu lug ago set ott nov dic`).
  - Convenzione per le transizioni: `view-transition-name: post-{{ slug }}` sul contenitore dell'intestazione, `post-title-{{ slug }}` sul titolo, `post-icon-{{ slug }}` sull'emoji, dove `slug` è `page.slug` (o `post.slug`). La tessera della home (Task 4) usa gli stessi nomi.

- [ ] **Step 1: Scrivi i test che falliscono** (su `/posts/la-bolletta-di-log-analytics-triplicata/`, salvo dove indicato):
  - `test_post_header_has_transition_names`: `header.post-head` ha nello `style` `view-transition-name: post-la-bolletta-di-log-analytics-triplicata`; il suo `h1` ha `post-title-…`; l'emoji ha `post-icon-…`.
  - `test_post_color_comes_from_last_category`: lo `style` di `header.post-head` contiene `--c:var(--yellow)` (categorie `[Azure, Monitoring]`).
  - `test_unknown_category_falls_back_to_default`: in `/posts/hello-world/` (verifica lo slug reale in `urls-before.txt`) lo `style` contiene `--c:var(--muted)` e l'emoji è `📝`.
  - `test_body_h1_is_hidden_not_removed`: l'`h1` del corpo esiste ancora nell'HTML dentro `.post-body`, e `css` contiene una regola che lo nasconde (`.post-body > h1:first-child`).
  - `test_post_meta_italian_date_and_reading_time`: la meta contiene `11 dic 2026` e corrisponde a `/\d+ min/`.
  - `test_callouts_styled`: almeno un `blockquote.prompt-tip` nel post; `css` definisce `.prompt-tip`, `.prompt-info`, `.prompt-warning`, `.prompt-danger`.
  - `test_mermaid_only_where_needed`: il post (con `mermaid: true`) carica uno script con `mermaid` nell'URL; `/about/` no.
  - `test_giscus_configured`: c'è `script[src="https://giscus.app/client.js"]` con `data-repo="EnrAqu/EnrAqu.github.io"`, `data-mapping="pathname"`, `data-lang="it"`, presi da `site.comments.giscus`.
  - `test_toc_present`: esiste `nav.toc` (popolato via JS dagli `h2`/`h3` di `.post-body`); `toc.js` è incluso.
- [ ] **Step 2: Esegui VERIFY.** Expected: FAIL sui nuovi test.
- [ ] **Step 3: Implementa** dati, include e `post.html`: intestazione colorata (emoji, titolo, meta, categorie e tag come pill), poi `.post-body` con i figli diretti in `.rise` a cascata (ritardo `--d` crescente, solo per i primi 6 blocchi), poi Giscus. Il TOC è sticky a destra sopra i 1100px; sotto, è un `<details>` chiuso sopra il testo. `code-copy.js` aggiunge un pulsante `copia` → `copiato ✓` a ogni `div.highlighter-rouge`. Mermaid usa il tema `dark` o `default` secondo `data-theme`, e si ridisegna quando il tema cambia (evento `themechange`, emesso da `setTheme`).
- [ ] **Step 4: Esegui VERIFY.** Expected: PASS su tutti i test di Task 3.
- [ ] **Step 5: Controllo visivo**: `bundle exec jekyll s` e apri due post (uno con Mermaid e tabelle, uno con molti callout), in tutti e due i temi.
- [ ] **Step 6: Checkpoint**: `feat: layout del post con colori per categoria, TOC, codice, Mermaid e Giscus`.

---

### Task 4: Home a tessere con paginazione

**Files:**
- Create: `index.html` (layout `default`, `pagination` attivo)
- Create: `_includes/post-tile.html`, `_includes/hero.html`
- Create: `_sass/_tiles.scss`, `_sass/_hero.scss`
- Test: `test/site_test.rb`

**Interfaces:**
- Consumes: `post-style.html`, `reading-time.html`, `date-it.html`, convenzione `post-…` (Task 3).
- Produces: `{% include post-tile.html post=p index=i %}`, un `<a class="tile rise">` che porta i nomi di transizione `post-<slug>`, `post-title-<slug>`, `post-icon-<slug>`. Riusato in Task 5 per le pagine di categoria e tag.

- [ ] **Step 1: Scrivi i test che falliscono:**
  - `test_home_has_twelve_tiles_and_page2`: `/` ha 12 `a.tile`; `/page2/` ha `site.posts.size - 12` tessere; `/` ha un link a `/page2/`.
  - `test_tile_names_match_post_header`: per ogni tessera di `/`, il `view-transition-name` del suo `style` è uguale a quello di `header.post-head` della pagina a cui punta l'`href`.
  - `test_view_transition_names_are_unique_per_page`: per ogni pagina di `all_html_pages`, i valori di `view-transition-name` negli attributi `style` sono tutti diversi.
  - `test_hero_typing_text_present_without_js`: l'`h1` dell'hero contiene il testo completo (la digitazione è solo CSS, `steps()` sulla larghezza in `ch`).
- [ ] **Step 2: Esegui VERIFY.** Expected: FAIL.
- [ ] **Step 3: Implementa** hero (prompt `enrico@azure:~$ cat blog.md`, titolo `Azure dal campo_` digitato via CSS, tagline breve con 👋 da `site.tagline`, accorciata se serve: la tagline di `_config.yml` può essere riscritta) e griglia (`repeat(auto-fill, minmax(280px, 1fr))`). Hover come nel mockup: si alza, ruota di `-.4deg`, bordo e ombra del colore `--c`, emoji che ruota con `--spring`.
- [ ] **Step 4: Esegui VERIFY.** Expected: PASS.
- [ ] **Step 5: Controllo visivo**: su Chrome, clic su una tessera → il post si apre con la card che diventa l'intestazione, e "indietro" fa l'animazione inversa. Su Firefox la navigazione è normale.
- [ ] **Step 6: Checkpoint**: `feat: home a tessere con transizione verso il post`.

---

### Task 5: Categorie, tag e archivi

**Files:**
- Create: `_layouts/categories.html` (usato da `_tabs/categories.md`), `_layouts/category.html`, `_layouts/tag.html`, `_layouts/tags.html`, `_layouts/archives.html`
- Modify: `_tabs/categories.md`, `_tabs/tags.md`, `_tabs/archives.md` (solo il `layout:` nel front matter)
- Create: `_includes/category-tile.html`, `_sass/_taxonomy.scss`
- Test: `test/site_test.rb`

**Interfaces:**
- Consumes: `post-tile.html` (Task 4), `_data/categories.yml` (Task 3).
- Produces: nomi di transizione `cat-<slug>` (contenitore) e `cat-title-<slug>`, con lo slug di jekyll-archives (`{{ name | slugify }}`), uguali sulla tessera in `/categories/` e sull'intestazione di `/categories/<slug>/`.

- [ ] **Step 1: Scrivi i test che falliscono:**
  - `test_categories_page_has_one_tile_per_category`: `/categories/` ha tante `a.cat-tile` quante sono le categorie distinte di `site.posts` (calcolate nel test leggendo i front matter di `_posts/*.md`), ordinate per numero di post decrescente; la tessera `Azure` ha come etichetta `tutto Azure`.
  - `test_category_tile_matches_category_header`: per ogni tessera, il suo `view-transition-name` è uguale a quello dell'intestazione della pagina di destinazione.
  - `test_category_page_lists_its_posts`: `/categories/monitoring/` ha esattamente 2 `a.tile`.
  - `test_tags_and_archives_render`: `/tags/` elenca tutti i tag con il loro conteggio; `/tags/bicep/` ha tante tessere quanti post con quel tag; `/archives/` elenca tutti i post raggruppati per anno, in stile `git log` (data monospace + titolo).
- [ ] **Step 2: Esegui VERIFY.** Expected: FAIL.
- [ ] **Step 3: Implementa** i layout. Le tessere di categoria hanno emoji grande, nome, `N post` e la `desc` dal file dati, con lo stesso hover delle tessere dei post. Tag e archivi: stesso stile, senza effetti speciali oltre a `.rise`.
- [ ] **Step 4: Esegui VERIFY.** Expected: PASS, compreso `test_every_old_url_still_exists` per tutte le voci `/categories/` e `/tags/`.
- [ ] **Step 5: Checkpoint**: `feat: categorie a tessere, tag e archivi`.

---

### Task 6: Pagina `git whoami`

**Files:**
- Create: `_layouts/whoami.html`, `_includes/blog-gitlog.html`, `_sass/_whoami.scss`, `_sass/_terminal.scss` (finestra terminale scura in entrambi i temi, riusata in Task 7), `assets/js/whoami.js`
- Modify: `_tabs/about.md`: `layout: whoami`, `title: git whoami`; il corpo diventa il testo "umano" della spec (blockquote nella sezione "Contenuto della pagina `git whoami`"). Il JSON del terminale va nel front matter come stringa multilinea `terminal:`, copiato **alla lettera** dalla spec.
- Test: `test/site_test.rb`

**Interfaces:**
- Consumes: token, `.rise`, `date-it.html`, `post-style.html`.
- Produces: classe `.term` (finestra con i tre pallini e `<pre>`), riusata da Task 7.

- [ ] **Step 1: Scrivi i test che falliscono** (su `/about/`):
  - `test_whoami_terminal_text_present_without_js`: il `<pre>` del terminale contiene, già nell'HTML, `"mestiere": "Solution Architect & Senior .NET / Azure Engineer"` e `"carburante": "☕"`.
  - `test_whoami_counters_computed`: `[data-count]` vale, nell'ordine, il numero di post, il numero di categorie distinte e il numero di post con il tag `azure-dal-campo`, calcolati nel test dai front matter di `_posts/*.md`.
  - `test_whoami_gitlog_lists_all_posts`: `.commit` ha tanti elementi quanti post, dal più recente al più vecchio; l'ultimo ha l'etichetta `initial commit`.
  - `test_whoami_no_private_or_client_data`: il testo della pagina non contiene dati di clienti né `@`.
- [ ] **Step 2: Esegui VERIFY.** Expected: FAIL.
- [ ] **Step 3: Implementa.** `whoami.js` "ridigita" il contenuto del `<pre>`: lo svuota e lo riscrive carattere per carattere (circa 16 ms a carattere, 90 ms sugli a capo), con evidenziazione delle chiavi, delle stringhe e dei commenti `#`. Lo fa solo se il movimento è consentito; altrimenti lascia il testo com'è. Contatori da 0 al valore in ~0,9 s, avviati da un `IntersectionObserver`. Layout a due colonne sopra i 900px: terminale a sinistra; contatori, testo umano e `git log` a destra.
- [ ] **Step 4: Esegui VERIFY.** Expected: PASS.
- [ ] **Step 5: Checkpoint**: `feat: pagina git whoami`.

---

### Task 7: Pagine `git clone`

**Files:**
- Create: `_projects/BookStackDocker.md`, `_projects/Utilities.md` (front matter: `title`, `repo_url`, `languages: [{name, color}]`, `badge` (emoji), `summary`; corpo = descrizione lunga, presa da `_tabs/projects.md` di oggi; per Utilities, il TODO resta un TODO visibile solo nel sorgente, e la card mostra "Una raccolta di script di utilità.")
- Modify: `_config.yml`: collection `projects` con `output: true`, `permalink: /projects/:name/`
- Modify: `_tabs/projects.md`: `layout: projects`, `title: git clone`, corpo vuoto
- Create: `_layouts/projects.html`, `_layouts/project.html`, `_includes/repo-card.html`, `_sass/_projects.scss`, `assets/js/projects.js`
- Test: `test/site_test.rb`

**Interfaces:**
- Consumes: `.term` (Task 6), token, `.rise`.
- Produces: nomi di transizione `repo-<name>` e `repo-title-<name>` (`name` = nome del file in minuscolo), uguali sulla card in `/projects/` e sull'intestazione di `/projects/<name>/`.

- [ ] **Step 1: Scrivi i test che falliscono:**
  - `test_projects_cards_link_to_detail`: `/projects/` ha 2 `a.repo`, con href `/projects/bookstackdocker/` e `/projects/utilities/`.
  - `test_repo_card_matches_detail_header`: i `view-transition-name` corrispondono come negli altri task.
  - `test_detail_has_clone_command`: `/projects/bookstackdocker/` contiene `git clone https://github.com/EnrAqu/BookStackDocker.git` dentro `.term` e un `button[data-copy]`.
  - `test_no_fake_numbers`: nessuna pagina di progetto contiene un numero di stelle o una heatmap nell'HTML statico (gli elementi `[data-gh-stars]` e `[data-gh-heatmap]` esistono, ma sono vuoti).
- [ ] **Step 2: Esegui VERIFY.** Expected: FAIL.
- [ ] **Step 3: Implementa.** `projects.js`: effetto tilt e luce che segue il mouse sulle card (rotazione massima 8° su X e 10° su Y, disattivato sui dispositivi touch e con `reduced-motion`); copia negli appunti con feedback `copiato ✓`; stelle da `https://api.github.com/repos/EnrAqu/<repo>`, mostrate solo se la risposta è ok. Heatmap dei contributi: **fuori da questo piano**. Lascia il contenitore vuoto e nascosto, e aggiungi una riga in CLAUDE.md "Da fare".
- [ ] **Step 4: Esegui VERIFY.** Expected: PASS. Ora deve passare anche `test_every_old_url_still_exists` per intero.
- [ ] **Step 5: Checkpoint**: `feat: pagine git clone dei progetti`.

---

### Task 8: Ricerca

**Files:**
- Create: `search.json` (Liquid: `title`, `url`, `date`, `categories`, `tags`, `excerpt` di 200 caratteri senza HTML), `_includes/search.html` (dialog), `assets/js/search.js`, `_sass/_search.scss`
- Modify: `_includes/nav.html` (pulsante `⌘K`)
- Test: `test/site_test.rb`

**Interfaces:**
- Consumes: nav (Task 2), token.
- Produces: `/search.json`, che è un array JSON.

- [ ] **Step 1: Scrivi i test che falliscono:**
  - `test_search_index_valid`: `JSON.parse` di `_site/search.json` restituisce un elemento per post, con le chiavi sopra; nessun `excerpt` contiene `<`.
  - `test_search_dialog_present`: ogni pagina ha `dialog#search` con un `input[type=search]` e un `button[data-search-open]` nella nav.
- [ ] **Step 2: Esegui VERIFY.** Expected: FAIL.
- [ ] **Step 3: Implementa.** Il dialog si apre con `⌘K`, `Ctrl+K` o `/` (ignorati mentre si scrive in un campo) e si chiude con `Esc`. L'indice si carica al primo uso. La ricerca è per sottostringa, ignorando maiuscole e accenti, su titolo, categorie, tag ed estratto; i risultati sono righe in stile terminale con la stessa emoji e lo stesso colore della tessera. Navigazione con frecce e Invio.
- [ ] **Step 4: Esegui VERIFY.** Expected: PASS.
- [ ] **Step 5: Checkpoint**: `feat: ricerca`.

---

### Task 9: Rifinitura, documentazione e verifica finale

**Files:**
- Modify: `CLAUDE.md`: sezione "Sito: tecnologia e personalizzazioni" riscritta (tema custom, struttura `_layouts`/`_sass`/`assets/js`, `_data/categories.yml` da aggiornare quando nasce una categoria nuova, test `test/site_test.rb` da lanciare prima di ogni commit, sparita la nota sugli override di Chirpy e sul `Gemfile.lock`); "Da fare": heatmap dei contributi, sistemare le categorie `XMas` / `Hello World`.
- Decide: `Gemfile.lock`. Senza Chirpy, il motivo per ignorarlo è sparito: toglilo da `.gitignore` e versionalo, così CI e locale usano le stesse versioni.

- [ ] **Step 1: Esegui VERIFY.** Expected: PASS su tutto.
- [ ] **Step 2: Controllo manuale con `bundle exec jekyll s`**, in tema chiaro e scuro, con larghezza desktop e mobile (390px):
  - Chrome o Edge: transizioni home → post → indietro, categorie → categoria, progetti → dettaglio, cambio tema circolare;
  - Safari: le stesse;
  - Firefox: tutto visibile, navigazione normale;
  - macOS con "Riduci movimento" attivo: niente animazioni, tutto visibile.
- [ ] **Step 3: Aggiorna CLAUDE.md e `.gitignore`** come sopra.
- [ ] **Step 4: Esegui VERIFY.** Expected: PASS.
- [ ] **Step 5: Checkpoint**: `docs: aggiorna CLAUDE.md per il tema custom`. Il merge in `main`, che pubblica il sito, solo su richiesta esplicita di Enrico.
