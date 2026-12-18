---
name: second-brain-template
description: Progetto "second-brain-template", un template pubblico per knowledge base mantenute da un LLM (pattern LLM Wiki di Karpathy) con le skill di Claude Code. Logica, struttura, decisioni e stato.
created: 2026-10-26
updated: 2026-10-26
---

# Second Brain Template

- **Repo**: https://github.com/EnrAqu/second-brain-template (pubblica, MIT, **template repository** su GitHub, branch `main`)
- **Copia locale**: `~/Code/SecondBrainTemplate`
- **Topic GitHub**: second-brain, claude-code, llm-wiki, knowledge-base, obsidian, template
- **Identità dei commit**: `Enrico Aquilano <67903909+EnrAqu@users.noreply.github.com>`, impostata solo a livello di repo, così l'email di lavoro (config globale) non finisce nella history pubblica.

## Da dove nasce

Fonti lette il 2026-10-26:
- **Andrej Karpathy, "LLM Knowledge Bases" / LLM Wiki** (thread su X del 2026-04-03 + gist): invece del RAG, che recupera i contenuti a ogni domanda e il giorno dopo riparte da zero, l'LLM **compila** le fonti una volta sola, al momento dell'ingest, in una wiki markdown che poi mantiene. La conoscenza si accumula invece di ripartire ogni volta.
- **Aakash Gupta, "The Complete Guide to Karpathy's Second Brain"** (newsletter "AI by Aakash", 2026-04-14): tre parti (raw, wiki, schema in `CLAUDE.md`). Un ingest per volta. Quattro casi d'uso: memoria degli stakeholder, contesto dei side project ("dove ero rimasto"), onboarding del team, problemi già risolti e poi dimenticati.
- **Muh. Fani "Rama" Akbar, SecEngAI** (2026-05-17): adattamento per security engineer basato sulla repo `Ar9av/obsidian-wiki`, con le skill `/wiki-ingest`, `/ingest-url`, `/wiki-query`, `/daily-update` e `/wiki-capture`, vault Obsidian e symlink delle skill in `~/.claude/skills`.

Percorso: prima ho creato un'istanza specifica per un progetto di lavoro (cliente, non nominato qui), poi l'ho **generalizzata** in un template riusabile per qualsiasi progetto, togliendo ogni riferimento al cliente. Il template è una repo separata; l'istanza di lavoro è rimasta dov'era, intatta.

## Idea chiave

- `raw/` = cassetto delle fonti, **immutabile**: Claude legge, non modifica mai.
- `wiki/` = scritta **solo** da Claude: pagine di sintesi, entità e concetti, più un indice e un log.
- `CLAUDE.md` = lo **schema**: le regole che Claude segue in ogni sessione.
- `outputs/` = risposte salvate.
- La manutenzione noiosa (cross-link, indice, contraddizioni, freschezza) la fa l'LLM, che non si annoia. È per questo che di solito le wiki personali muoiono, e questa no.

## Struttura della repo

```
CLAUDE.md          schema (§0 Domain profile con placeholder {{…}}, compilato da /brain-setup)
README.md          quickstart
LICENSE            MIT
scripts/new-brain.sh   copia il template in una nuova cartella (rsync senza .git/.obsidian) + git init; si rifiuta se la cartella non è vuota
raw/   inbox/ notes/ meetings/ docs/ chats/ assets/
wiki/  index.md log.md overview.md glossary.md
       sources/ people/ projects/ entities/ concepts/ events/ decisions/ howtos/
outputs/
templates/  source person project entity concept event decision howto
.claude/skills/  brain-setup brain-ingest brain-query brain-capture brain-lint
```

Tipi di pagina generici: **entities** = sistemi, tool, prodotti, organizzazioni, luoghi, servizi. **events** = incidenti, milestone, meeting. **howtos** = problemi risolti (sintomo → causa → fix) o procedure.

## Regole dello schema (CLAUDE.md)

1. **Nomi file** in kebab-case. Fonti, eventi e decisioni hanno il prefisso data `YYYY-MM-DD-`.
2. **Front matter** obbligatorio: `title`, `type`, `tags`, `sources`, `created`, `updated`, `status` opzionale.
3. **Link** in stile Obsidian `[[pagina]]`, da usare in abbondanza. Un link a una pagina che non esiste ancora è ammesso: vuol dire "pagina da creare".
4. **Citazioni**: ogni affermazione non banale chiude con `([[source-slug]])`. Se viene da codice o file esterni, si cita il path.
5. **Fatti vs inferenze**: le inferenze hanno il prefisso *Inference:*. Mai inventare nomi, date, numeri o ID: quello che non si sa resta `TBD` o diventa un callout `[!question]`.
6. **Date sempre assolute.** Le pagine oltre ~400 righe si dividono in più pagine.
7. **Contraddizioni**: mai sovrascrivere in silenzio. Si aggiunge un callout `[!warning] Contradiction` con il prima, il dopo e la risoluzione, e lo si segnala nella risposta.
8. **Freschezza**: una pagina `active` ferma da 180 giorni è stale; un "Where I left off" più vecchio di 30 giorni viene segnalato.
9. **Segreti e privacy**: mai copiare password, chiavi, token o connection string: si sostituiscono con `«redacted: …»`. Le pagine sulle persone contengono solo il contesto utile. Dei dump di dati si descrive la forma, mai i record.
10. **Tag** gerarchici `gruppo/valore`; i tag di dominio li aggiunge il setup.
11. **Ingest una fonte alla volta**, salvo richiesta esplicita di batch. Il testo incollato viene prima salvato in `raw/`, perché tutto ciò che la wiki cita deve stare lì.
12. **log.md** append-only: `## [YYYY-MM-DD] op | titolo` + raw/created/updated/contradictions. Le ultime attività si vedono con `grep "^## \[" wiki/log.md | tail -5`.

## Le skill

| Skill | Cosa fa |
|---|---|
| `/brain-setup` | Se `CLAUDE.md` ha ancora i `{{…}}`, intervista il proprietario (nome, scopo, perimetro, cartelle di codice collegate, lingua, tipi di pagina extra, tag, vincoli di riservatezza) proponendo dei default. Poi compila §0 e §5, crea cartelle e template extra, sostituisce `{{DATE}}`, scrive la prima overview e logga. Verifica finale: `grep -rn "{{"` non deve trovare nulla. Infine suggerisce le prime 2–3 fonti. |
| `/brain-ingest` | 1) mette al sicuro la fonte in `raw/` (file, URL ripulito in markdown, testo incollato verbatim) e cerca segreti; 2) la legge tutta; 3) si orienta su index, overview e pagine esistenti; 4) **ne discute con te prima di scrivere** (takeaway, pagine previste, contraddizioni); 5) scrive la pagina della fonte; 6) aggiorna o crea le pagine (un problema risolto produce sempre un howto, un progetto aggiorna il suo "Where I left off"); 7) aggiorna index, overview, glossary e log; 8) fa un breve report. In modalità batch salta il punto 4. |
| `/brain-query` | Parte dall'indice e da un grep per keyword o testo d'errore, legge le pagine e segue i link per un salto. Risponde subito, cita tutto, separa il noto dall'inferito e dichiara i buchi. Poi propone di salvare la risposta in `outputs/` e di riportare gli insight nella wiki: è così che la conoscenza si accumula. |
| `/brain-capture` | Distilla la conversazione corrente in `raw/chats/` (contesto, problema, indagine, cause con l'errore esatto, modifiche, cosa è verificato e cosa no, decisioni, follow-up), mostra un riassunto di 5 righe e poi fa l'ingest. |
| `/brain-lint` | 12 controlli: front matter, link rotti, pagine orfane, drift dell'indice, raw non ingeriti, contraddizioni aperte, pagine stale, claim senza citazione, segreti, duplicati, lacune di sintesi, placeholder rimasti. Prima fa il report, poi corregge quello che può correggere in sicurezza, e scrive nel log. |

## Come si usa

```bash
~/Code/SecondBrainTemplate/scripts/new-brain.sh ~/Code/MioBrain   # oppure "Use this template" su GitHub
cd ~/Code/MioBrain && claude
> /brain-setup
```
Uso quotidiano: `/brain-ingest`, `/brain-query`, `/brain-capture` a fine sessione e `/brain-lint` una volta a settimana.
Si apre come vault Obsidian per il graph view. Per usare le skill fuori dal brain servono i symlink in `~/.claude/skills`: con più brain, linkarne solo uno oppure rinominare le skill.

## Decisioni prese

- **Repo separata invece di rendere generica l'istanza di lavoro**: l'istanza di lavoro sta su un remote aziendale e ha un nome legato al cliente.
- **Niente vector DB né RAG**: solo markdown e lettura diretta del contesto. Nessun lock-in, e funziona in Obsidian.
- **Ingest guidato, una fonte per volta**: produce pagine migliori del batch.
- **Email noreply per i commit pubblici.** **Licenza MIT.** La repo è marcata come **template** su GitHub.

## Idee per gli articoli

È una serie a parte, non `azure-dal-campo`. Proposta di tag: `second-brain`, `claude-code`. La struttura fissa problema/analisi/soluzione si adatta bene: il problema sono le note che muoiono e il RAG che riparte da zero.

1. **"Il second brain che non muore"**: il pattern LLM Wiki di Karpathy spiegato in modo semplice (raw / wiki / schema), perché le wiki personali vengono abbandonate e cosa cambia se la manutenzione la fa l'LLM. Diagramma Mermaid del flusso ingest → wiki → query → output → di nuovo nella wiki.
2. **"Da istanza a template"**: come ho costruito la repo `second-brain-template`. La struttura, lo schema in `CLAUDE.md`, le cinque skill, `new-brain.sh` e il trucco dei placeholder `{{…}}` compilati da `/brain-setup`. Cosa ho tolto per renderla generica.
3. **"Le regole che rendono la wiki affidabile"**: citazioni obbligatorie, fatti vs inferenze, contraddizioni mai sovrascritte in silenzio, `raw/` immutabile, redazione dei segreti. Perché senza queste regole l'LLM inventa.
4. **Pillola: "Pubblicare una repo senza regalare l'email di lavoro"**: identità git a livello di repo con l'email noreply di GitHub, più la repo marcata come template (`gh repo edit --template`).
5. **"30 giorni dopo"**: un resoconto onesto dopo un mese d'uso, con numeri reali (pagine, fonti, query utili). Da scrivere **solo con dati veri**.

Per ogni articolo vale l'anonimizzazione: l'istanza di lavoro si cita solo come "un progetto cliente".

## Prossimi passi possibili

- Scrivere gli articoli qui sopra.
- Aggiungere la repo alla tab Progetti (`_tabs/projects.md`).
- Eventuali estensioni: ricerca semantica quando si superano ~200 pagine, MarkItDown per i PDF, skill `/ingest-url` separata.
