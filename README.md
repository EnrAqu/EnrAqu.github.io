# EnrAqu.github.io

Blog personale di Enrico Aquilano su Azure, DevOps e .NET: <https://EnrAqu.github.io>

Jekyll 4 con un tema custom ("terminale + blueprint"), pubblicato con GitHub Actions. Il sito esiste in italiano
(lingua principale) e in inglese, sotto `/en/`.

```bash
bundle install
bundle exec jekyll s                     # anteprima locale
JEKYLL_ENV=production bundle exec jekyll b
bundle exec ruby -Itest test/site_test.rb
```

Regole di scrittura, anonimizzazione, struttura del sito e versione inglese sono in [`CLAUDE.md`](CLAUDE.md).
Specifiche e piani di lavoro sono in `docs/superpowers/`.

Licenza: vedi `LICENSE`.
