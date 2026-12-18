# Nuovo tema del blog: via Chirpy, tema Jekyll nostro "terminale + blueprint"

Data: 2026-12-18. Stato: bozza da approvare.

## Intento

Il blog oggi è Chirpy quasi di serie: corretto, ma statico e freddo, l'opposto di quello che piace a Enrico (che detesta i siti "vecchio PHP", senza transizioni). Il rifacimento è **un esercizio grafico, fatto per divertimento**: non serve a portare traffico, quindi si può osare, purché i post restino comodi da leggere.

L'obiettivo è un sito **vivo e giocoso**, con un'identità da sviluppatore Azure/DevOps:

- base scura da terminale (mockup A) con il lato giocoso del blueprint (mockup C): griglia che scorre piano, tessere con emoji e colore per categoria, hover elastici;
- **transizioni fluide "stile Apple"**: cliccando una tessera, la card si trasforma nell'intestazione della pagina che si apre, invece di un cambio di pagina secco. È la cosa che a Enrico è piaciuta di più.

Riferimenti visivi approvati (in `.superpowers/brainstorm/`, non versionati):
- `mix-a-c.html`: home e apertura di un post;
- `pagine.html`: About e Progetti (piaciuti "da morire"). La mappa delle categorie in quella pagina invece è **scartata**.

## Obiettivi

1. **Togliere Chirpy** (gem e submodule `assets/lib`) e scrivere layout, include, CSS e JS del tema nella repo.
2. **Home**: hero con prompt, titolo che si digita, tagline con 👋, poi i post come **tessere** (emoji, colore della categoria, titolo, estratto, data, tempo di lettura) che salgono in sequenza.
3. **Post**: intestazione con lo stesso colore ed emoji della tessera, testo che entra a cascata, leggibile (sans-serif per il testo, monospace solo per gli accenti).
4. **Categorie**: una tessera per categoria (emoji, colore, numero di post), con lo stesso hover della home. Al click la tessera diventa l'intestazione della pagina della categoria, con i suoi post (sempre come tessere).
5. **About**, voce di menu **`git whoami`**: terminale che digita un `cat enrico.json`, contatori animati (post, categorie, post "dal campo"), storia del blog come `git log` a timeline. Il testo è nella sezione "Contenuto della pagina `git whoami`".
6. **Progetti**, voce di menu **`git clone`**: card dei repo con luce che segue il mouse e inclinazione 3D. Al click diventano una pagina di dettaglio con il comando `git clone` copiabile e un'anteprima del README.
7. **Transizioni tra pagine vere** con la View Transitions API cross-document: nessun framework, nessuna navigazione via JS.
8. **Rifare le funzioni di Chirpy che usiamo** (lista sotto), senza toccare i post.

## Non obiettivi

- Nessun cambio ai contenuti dei post, al permalink (`/posts/:title/`) o al front matter.
- Nessuna migrazione ad Astro o ad altri generatori; il deploy resta GitHub Pages con lo stesso workflow.
- Niente analytics in questo giro (GoatCounter resta nella lista "Da fare").
- La mappa a bolle delle categorie è esplicitamente scartata.

## Anti-obiettivi (sarebbe un fallimento anche se funziona)

- Post faticosi da leggere: animazioni che distraggono durante la lettura, testo in monospace, contrasto basso.
- Un sito che senza le View Transitions (Firefox, browser vecchi) si rompe o resta vuoto: lì deve navigare normalmente.
- Animazioni che bloccano: niente contenuto invisibile finché non finisce un'animazione lunga. Gli ingressi durano al massimo ~1 s in tutto.
- Link vecchi rotti (permalink, feed, tag e categorie).

## Vincoli

- **Jekyll su GitHub Pages via Actions** (`.github/workflows/pages-deploy.yml`): build + htmlproofer. Va adattato se cambiano le dipendenze, ma resta Actions (non la build "classica" di Pages), quindi i plugin non sono limitati alla allowlist di Pages.
- **I post usano** (dall'inventario fatto oggi):
  - callout kramdown `{: .prompt-tip }` (16), `.prompt-warning` (9), `.prompt-info` (5), `.prompt-danger` (1) su blockquote;
  - `mermaid: true` in 10 post, con blocchi ```` ```mermaid ````;
  - `{% post_url %}` (5), che è Jekyll standard;
  - blocchi di codice con rouge, con i numeri di riga attivi in `_config.yml`;
  - un `# Titolo` H1 nel corpo di ogni post, che ripete il `title` del front matter.
- **Funzioni di Chirpy in uso**, da rifare:
  - indice del post (TOC) e pulsante "copia" sui blocchi di codice;
  - ricerca;
  - commenti Giscus (config in `_config.yml`, `comments.giscus`, mapping `pathname`, lingua `it`);
  - SEO e meta social, feed Atom, sitemap;
  - pagine Categorie, Tag e Archivi (oggi da `jekyll-archives` con `enabled: [categories, tags]`, più `_tabs/archives.md`);
  - paginazione (`paginate: 10`);
  - `lang: it-IT`, `timezone: Europe/Rome`, date in italiano;
  - footer senza attribuzione del tema (`_includes/footer.html` oggi è un override).
- **Accessibilità**: con `prefers-reduced-motion: reduce` si spengono ingressi, digitazione, griglia che scorre e transizioni tra pagine.
- **Anonimizzazione** (CLAUDE.md): non riguarda il tema, ma nessun dato di clienti finisce in esempi, mockup o testi della pagina About.
- **Onestà tecnica**: nella pagina About niente fatti inventati su Enrico. I campi che non conosciamo restano segnaposto da far riempire a lui.

## Approcci considerati

1. **Rivestire Chirpy** con override dei layout e CSS custom. Teneva gratis ricerca, TOC e il resto, ma il design scelto è lontano dalla struttura di Chirpy (menu in alto invece della sidebar, tessere, pagine dedicate). In più la CI installa sempre l'ultima 7.x, perché `Gemfile.lock` è ignorato, e un aggiornamento può rompere gli override, come è già successo con la tagline.
2. **Tema Jekyll nostro** (scelto da Enrico). Controllo totale, nessuna sorpresa dagli aggiornamenti, post intatti; il costo è rifare le funzioni di Chirpy.
3. **Migrare ad Astro** come il sito di riferimento: scartato, perché è una riscrittura completa con cambio del deploy, e le transizioni si ottengono anche con Jekyll.

## Il come: decisioni prese

Decise con Enrico:
- tema nostro in Jekyll, senza Chirpy;
- stile mix A + C (`mix-a-c.html`);
- About e Progetti come in `pagine.html`, con le voci di menu `git whoami` e `git clone`;
- categorie a tessere, con la transizione tessera → pagina;
- transizioni tra pagine come nei mockup.

Mie scelte, che Enrico può correggere:
- **Navigazione in alto** con le voci in monospace (`~/home`, `~/categorie`, `git whoami`, `git clone`, più ricerca), al posto della sidebar. Su mobile diventa un menu compatto.
- **Palette e font** come nei mockup: fondo `#0d1117`, pannelli `#161b22`, accenti azzurro `#58a6ff`, verde `#7ee787`, giallo `#ffd166`, rosa `#ff9fd6`. Testo in font di sistema sans-serif, accenti in `JetBrains Mono` con fallback `ui-monospace`. Easing `cubic-bezier(.16,1,.3,1)` per gli ingressi e "spring" `cubic-bezier(.3,1.6,.5,1)` per gli hover.
- **Colore ed emoji per categoria** in un file dati (`_data/categories.yml`: nome → emoji, colore, descrizione breve), così le tessere e le intestazioni dei post li leggono dallo stesso posto. Un post prende il colore della sua categoria **più specifica, cioè l'ultima** della lista: quasi tutti i post hanno `Azure` come prima categoria, e con la prima sarebbero tutti dello stesso azzurro. Una categoria assente dal file dati usa un colore e un'emoji di default.
- **Pagina Categorie**: una tessera per ogni categoria, senza gerarchia, ordinate per numero di post. `Azure` compare come "tutto Azure". Le URL delle pagine di categoria restano quelle di oggi (`/categories/<nome>/`). Sistemare le categorie strane (`XMas`, `Hello World`) è un ritocco ai post, quindi fuori da questo lavoro.
- **Pagine di dettaglio dei progetti**: una collection `_projects`, un file per repo (nome, URL, linguaggi, descrizione breve e lunga), così ogni repo ha la sua pagina (`/projects/<repo>/`, sotto l'URL di oggi della pagina Progetti) per la transizione card → dettaglio.
- **Transizioni cross-document**: `@view-transition { navigation: auto; }` nel CSS, più `view-transition-name` unico per post (es. `post-<slug>`) sulla tessera e sull'intestazione del post, idem per categorie e repo. Nessuna libreria.
- **Tag e Archivi** restano, raggiungibili dal footer o da una riga sotto le categorie, con lo stesso stile ma senza effetti speciali.
- **TOC** come colonna sticky a destra del post su schermi larghi, e sopra il testo, richiudibile, su mobile.
- **Ricerca**: un `search.json` generato da Jekyll e un piccolo script che filtra lato client, aperto con ⌘K / `/`, in stile terminale.
- **Plugin Jekyll standard**: `jekyll-seo-tag`, `jekyll-feed`, `jekyll-sitemap`, `jekyll-archives`, `jekyll-paginate`.
- **Mermaid** caricato da CDN solo nelle pagine con `mermaid: true`, col tema scuro.
- **Progetti**: i repo vengono dalla collection `_projects`, scritta a mano come oggi la pagina. Stelle e heatmap dei contributi sono **opzionali** e lette lato client da GitHub; se la chiamata fallisce, la card resta pulita, senza numeri finti. La heatmap del mockup era finta: sul sito, o è vera o non c'è.
- **H1 duplicato nei post**: il layout mostra il `title` nell'intestazione animata, e l'H1 del corpo viene nascosto via CSS (il primo `h1` del contenuto), senza toccare i file dei post.
- **Tema chiaro e scuro** (deciso con Enrico). Lo scuro è il "terminale" dei mockup. Il chiaro è la "carta da progetto": fondo carta (`#f6f8fa`), griglia azzurra più visibile, tessere bianche e accenti scuriti quanto basta per un contrasto leggibile (almeno WCAG AA sul testo). All'inizio il sito segue `prefers-color-scheme`; l'interruttore in alto (in monospace, es. `theme --dark`) salva la scelta in `localStorage`. Il tema va applicato prima del primo paint, con uno script inline nell'`<head>`, per evitare il lampo del tema sbagliato. Il cambio di tema usa anch'esso una view transition (rivelazione circolare dal pulsante), spenta con `prefers-reduced-motion`. I blocchi "terminale" (About, `git clone`) restano scuri in entrambi i temi, perché sono finestre di terminale. Colori di Mermaid e del codice seguono il tema.
- Il vecchio `_includes/footer.html` e gli override in `assets/css/jekyll-theme-chirpy.scss` spariscono con Chirpy. Le note in CLAUDE.md su quegli override vanno aggiornate.
- **Footer**: link a GitHub e mail, come oggi nella sidebar (da `social` in `_config.yml`), più i link a Tag, Archivi e feed.
- **Paginazione**: 9 tessere per pagina in home (3 righe piene a 3 colonne). Con i 12 post di oggi la seconda pagina `/page2/` continua a esistere.
- **Via la PWA** di Chirpy (service worker, installabile): non serve a un blog personale e complica la cache durante il rifacimento.
- I numeri di riga nei blocchi di codice restano attivi, come oggi.
- `docs/` va aggiunto a `exclude` in `_config.yml`, così questo documento non finisce nel sito.

## Contenuto della pagina `git whoami`

Preso dal profilo LinkedIn di Enrico (fornito da lui), riscritto in italiano e accorciato. Il terminale digita:

```text
$ cat enrico.json
{
  "nome": "Enrico Aquilano",
  "mestiere": "Solution Architect & Senior .NET / Azure Engineer",
  "dove": "Roma",
  "cosa_faccio": "integrazioni enterprise: far parlare SAP, AS400, PIM, MES, WMS e corrieri",
  "stack": ["Logic Apps", "API Management", "Service Bus", "Functions", ".NET", "Bicep"],
  "certificazioni": ["AZ-400", "AZ-104", "AI-102", "GitHub Foundations"],
  "prima_del_cloud": "matematica (MSc Erasmus Mundus: L'Aquila → Amburgo → Barcellona)",
  "lingue": ["it", "en", "es"],
  "speaker": ["DotNetCode Italia", "#SharpCoding Conf"],
  "carburante": "☕"
}

# i problemi più interessanti stanno tra un sistema e l'altro,
# dove non sono di nessun team. qui li annoto.
$ _
```

Sotto il terminale, oppure accanto su schermi larghi, una versione "umana" breve:

> Faccio il Solution Architect: passo le giornate a far dialogare sistemi che non si sono mai parlati, per clienti di moda, lusso, banche, manifattura e retail. I problemi più interessanti stanno lì in mezzo, dove non appartengono a nessun team. Questo blog è dove li annoto: incidenti veri, come li ho analizzati e come li ho risolti. Prima del cloud c'era la matematica, e si vede quando c'è da fare i conti alla bolletta. ☕

Poi i contatori (post, categorie, post con il tag `azure-dal-campo`, calcolati da Jekyll e non scritti a mano) e il `git log` del blog, generato dai post.

Lasciati fuori di proposito: l'azienda per cui lavora, i numeri dei progetti per i clienti e la mail, che resta solo nel footer come oggi. Li aggiunge Enrico, se vuole.

## Cosa resta a chi costruisce

- Struttura dei file del tema (`_layouts`, `_includes`, `_sass` o CSS unico, `assets/js`).
- Dettagli responsive e breakpoint.
- Come calcolare il tempo di lettura (parole / ~200 al minuto va benissimo).
- Testo esatto di hero e tagline, partendo da quella attuale in `_config.yml`, che è lunga e va accorciata per l'hero.
- Stile di tabelle, codice, callout e Mermaid, coerente con la palette e leggibile.
- Verifica finale: `JEKYLL_ENV=production bundle exec jekyll b` + htmlproofer (CLAUDE.md), controllo che tutti i permalink e i feed di oggi esistano ancora (confronto degli URL di `_site` prima e dopo), prova su Chrome e Safari (con transizioni) e su Firefox (senza).
