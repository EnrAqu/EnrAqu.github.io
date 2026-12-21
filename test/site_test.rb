# frozen_string_literal: true

# Test sull'output di Jekyll: esegui prima `JEKYLL_ENV=production bundle exec jekyll b`.
# non dipendere dal locale del terminale (senza LANG, Ruby leggerebbe US-ASCII)
Encoding.default_external = Encoding::UTF_8

require "minitest/autorun"
require "nokogiri"
require "json"
require "yaml"
require "date"

class SiteTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SITE = File.join(ROOT, "_site")

  # --- helper ---------------------------------------------------------------

  def page(path)
    file = File.join(SITE, path)
    file = File.join(file, "index.html") if path.end_with?("/")
    assert File.exist?(file), "pagina mancante: #{path}"
    Nokogiri::HTML(File.read(file))
  end

  def site_paths
    @site_paths ||= Dir.glob("#{SITE}/**/*", File::FNM_DOTMATCH)
                       .select { |f| File.file?(f) }
                       .map { |f| f.delete_prefix(SITE).sub(%r{/index\.html\z}, "/") }
  end

  def all_html_pages
    @all_html_pages ||= Dir.glob("#{SITE}/**/*.html")
                           .reject { |f| f.include?("/assets/") }
                           .map { |f| [f.delete_prefix(SITE).sub(%r{/index\.html\z}, "/"), Nokogiri::HTML(File.read(f))] }
  end

  def css
    @css ||= File.read(File.join(SITE, "assets/css/main.css"))
  end

  # front matter dei post pubblicati, per confrontare i numeri calcolati da Jekyll
  # (che salta i post con data futura e quelli con published: false)
  def posts_front_matter
    @posts_front_matter ||= Dir.glob(File.join(ROOT, "_posts/*.md")).sort.map do |f|
      YAML.safe_load(File.read(f)[/\A---\n(.*?)\n---/m, 1], permitted_classes: [Date, Time])
    end.reject { |p| p["published"] == false || p["date"].to_time > Time.now }
  end

  def config
    @config ||= YAML.safe_load(File.read(File.join(ROOT, "_config.yml")), aliases: true)
  end

  # Blocchi `@media (prefers-reduced-motion: no-preference) { ... }` del CSS compilato,
  # e il CSS che resta fuori da quei blocchi.
  MOTION_MEDIA = /@media\s*\(\s*prefers-reduced-motion\s*:\s*no-preference\s*\)\s*\{/
  def split_motion_css
    inside = +""
    outside = +""
    rest = css.dup
    while (m = MOTION_MEDIA.match(rest))
      outside << m.pre_match
      depth = 1
      i = m.end(0)
      while depth.positive? && i < rest.size
        depth += 1 if rest[i] == "{"
        depth -= 1 if rest[i] == "}"
        i += 1
      end
      inside << rest[m.end(0)...(i - 1)]
      rest = rest[i..] || ""
    end
    outside << rest
    [inside, outside]
  end

  # --- Task 1 ---------------------------------------------------------------

  def test_every_old_url_still_exists
    File.readlines(File.join(__dir__, "fixtures/urls-before.txt"), chomp: true).each do |url|
      assert site_paths.include?(url), "URL perso: #{url}"
    end
  end

  # --- Task 2 ---------------------------------------------------------------

  def i18n
    @i18n ||= YAML.safe_load(File.read(File.join(ROOT, "_data/i18n.yml")))
  end

  # lingua di una pagina dal suo percorso: /en/... è inglese, il resto italiano
  def lang_of(path)
    path.start_with?("/en/") ? "en" : "it"
  end

  def leaf_keys(hash, prefix = "")
    hash.flat_map do |k, v|
      v.is_a?(Hash) ? leaf_keys(v, "#{prefix}#{k}.") : ["#{prefix}#{k}"]
    end
  end

  def test_html_lang_follows_page
    all_html_pages.each do |path, doc|
      next if path == "/404.html" # bilingue: lingua principale italiana
      assert_equal i18n.fetch(lang_of(path)).fetch("html_lang"), doc.at("html")&.[]("lang"), "lang sbagliato in #{path}"
    end
    assert_equal "it-IT", page("/").at("html")["lang"]
  end

  def test_i18n_keys_match
    assert_equal %w[en it], i18n.keys.sort
    assert_equal leaf_keys(i18n["it"]).sort, leaf_keys(i18n["en"]).sort
  end

  def test_nav_has_terminal_items
    links = page("/").css("nav.site-nav a")
    assert_equal ["~/home", "~/categorie", "git whoami", "git clone"], links.map { |a| a.text.strip }
    assert_equal "/about/", links[2]["href"]
    assert_equal "/projects/", links[3]["href"]
    refute_nil page("/").at("button[data-theme-toggle]")
  end

  def test_theme_bootstrap_is_inline_and_guarded
    head = page("/").at("head")
    first_script = head.at("script")
    refute_nil first_script
    assert_nil first_script["src"], "il bootstrap del tema deve essere inline"
    stylesheet = head.at("link[rel=stylesheet]")
    refute_nil stylesheet
    assert first_script.line <= stylesheet.line && head.children.index(first_script) < head.children.index(stylesheet),
           "lo script del tema deve venire prima del CSS"
    %w[localStorage prefers-color-scheme try].each { |w| assert_includes first_script.text, w }
  end

  def test_cross_document_view_transitions_enabled
    inside, outside = split_motion_css
    assert_match(/@view-transition\s*\{\s*navigation\s*:\s*auto/, inside)
    refute_includes outside, "@view-transition", "@view-transition deve stare sotto prefers-reduced-motion: no-preference"
  end

  def test_entrance_animations_are_css_only_and_motion_guarded
    all_html_pages.each do |path, doc|
      doc.css("[style]").each do |el|
        refute_match(/opacity\s*:\s*0(?![.\d])/, el["style"], "opacity:0 inline in #{path}")
      end
    end
    inside, outside = split_motion_css
    assert_match(/\.rise[^{]*\{[^}]*animation/, inside, ".rise deve animarsi solo dentro il media query")
    refute_match(/\.rise[^{]*\{[^}]*animation/, outside, ".rise ha un'animazione fuori dal media query")
  end

  # solo gli asset: un post può parlare di Chirpy
  def test_no_chirpy_left
    all_html_pages.each do |path, doc|
      doc.css("script[src], link[href]").map { |e| e["src"] || e["href"] }.each do |url|
        refute_match(%r{chirpy|/assets/lib/}i, url, "residuo di Chirpy in #{path}")
      end
    end
  end

  # Il service worker di Chirpy è ancora nel browser di chi ha visitato il vecchio sito e serve
  # la vecchia home dalla cache: solo uno script nuovo allo stesso URL lo può disinstallare.
  def test_old_service_worker_is_replaced_by_a_kill_switch
    sw = File.join(SITE, "sw.min.js")
    assert File.exist?(sw), "manca /sw.min.js"
    js = File.read(sw)
    %w[skipWaiting caches.delete unregister navigate].each { |w| assert_includes js, w }
    refute_match(/addEventListener\(\s*['"]fetch/, js, "non deve intercettare le richieste")
  end

  def test_js_only_buttons_hidden_without_js
    assert_match(/:root:not\(\[data-theme\]\)\s*\.site-tools\s*button\s*\{[^}]*display:\s*none/, css)
  end

  def luminance(hex)
    r, g, b = hex.delete("#").scan(/../).first(3).map do |c|
      v = c.to_i(16) / 255.0
      v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055)**2.4
    end
    0.2126 * r + 0.7152 * g + 0.0722 * b
  end

  def contrast(a, b)
    hi, lo = [luminance(a), luminance(b)].sort.reverse
    (hi + 0.05) / (lo + 0.05)
  end

  def test_category_colors_are_readable_in_both_themes
    colors = YAML.load_file(File.join(ROOT, "_data/categories.yml")).transform_values { |c| c["color"] }
    %w[dark light].each do |theme|
      block = css[/:root\[data-theme="?#{theme}"?\]\s*\{([^}]*)\}/, 1]
      tokens = block.scan(/(--[\w-]+):\s*(#\h{6})\b/).to_h
      colors.each do |cat, color|
        name = color[/\Avar\((--[\w-]+)\)\z/, 1]
        refute_nil name, "#{cat}: usa un token di _tokens.scss, non #{color}"
        %w[--bg --panel].each do |bg|
          ratio = contrast(tokens.fetch(name), tokens.fetch(bg))
          assert_operator ratio, :>=, 4.5, "#{cat} su #{bg}, tema #{theme}: #{ratio.round(2)}"
        end
      end
    end
  end

  # un titolo come "Perché List<string>" non deve diventare un tag
  def test_titles_are_escaped_in_templates
    Dir.glob(File.join(ROOT, "{_includes,_layouts}/*.html")).each do |f|
      refute_match(/\{\{\s*(p|page|pr)\.title\s*\}\}/, File.read(f), "titolo senza escape in #{File.basename(f)}")
    end
  end

  def test_long_words_wrap_in_lists
    %w[.archive-title .commit\ a].each do |sel|
      rules = css.scan(/(?:\A|[},])\s*#{Regexp.escape(sel)}\s*\{([^}]*)\}/).flatten.join
      assert_match(/overflow-wrap:\s*anywhere/, rules, sel)
    end
  end

  def test_footer_has_social_links
    footer = page("/").at("footer")
    refute_nil footer
    hrefs = footer.css("a").map { |a| a["href"] }
    assert_includes hrefs, "https://github.com/EnrAqu"
    assert_includes hrefs, "mailto:#{config.dig('social', 'email')}"
    %w[/tags/ /archives/ /feed.xml].each { |h| assert_includes hrefs, h }
  end

  # --- versione inglese: elenchi per lingua ---------------------------------

  def en_posts_front_matter
    @en_posts_front_matter ||= Dir.glob(File.join(ROOT, "_posts/en/*.md")).sort.map do |f|
      YAML.safe_load(File.read(f)[/\A---\n(.*?)\n---/m, 1], permitted_classes: [Date, Time])
    end.reject { |p| p["published"] == false || p["date"].to_time > Time.now }
  end

  def index_paths(glob)
    Dir.glob("#{SITE}/#{glob}/index.html").map { |f| f.delete_prefix(SITE).delete_suffix("index.html") }
  end

  def test_pages_list_only_their_language
    it_pages = ["/", "/page2/"] + index_paths("categories/*") + index_paths("tags/*")
    en_pages = ["/en/"] + index_paths("en/categories/*") + index_paths("en/tags/*")
    refute_empty en_pages.select { |p| p.start_with?("/en/categories/") }, "mancano le categorie inglesi"
    it_pages.each do |path|
      page(path).css("a.tile").each { |t| assert t["href"].start_with?("/posts/"), "tessera non italiana in #{path}: #{t['href']}" }
    end
    en_pages.each do |path|
      tiles = page(path).css("a.tile")
      refute_empty tiles, "nessuna tessera in #{path}"
      tiles.each { |t| assert t["href"].start_with?("/en/posts/"), "tessera non inglese in #{path}: #{t['href']}" }
    end
  end

  def test_en_home_paginates
    assert_equal [9, en_posts_front_matter.size].min, page("/en/").css("a.tile").size
    rest = en_posts_front_matter.size - 9
    if rest.positive?
      assert_equal [rest, 9].min, page("/en/page2/").css("a.tile").size
    else
      refute File.exist?(File.join(SITE, "en/page2/index.html")), "pagina 2 inglese senza post"
    end
  end

  # --- versione inglese: switch, hreflang, pagine ------------------------------

  SITE_URL = "https://enraqu.github.io"

  def test_lang_switch_points_to_existing_page
    all_html_pages.each do |path, doc|
      next if path == "/404.html"
      link = doc.at("a[data-lang-switch]")
      refute_nil link, "switch lingua mancante in #{path}"
      target = link["href"]
      assert site_paths.include?(target), "lo switch di #{path} porta a una pagina che non esiste: #{target}"
      assert_equal lang_of(path) == "it" ? "en" : "it", link["hreflang"], "hreflang dello switch in #{path}"
      assert_equal lang_of(path) == "it" ? "lang --en" : "lang --it", link.text.strip
    end
    assert_equal "/en/posts/hello-world/", page("/posts/hello-world/").at("a[data-lang-switch]")["href"]
    assert_equal "/posts/hello-world/", page("/en/posts/hello-world/").at("a[data-lang-switch]")["href"]
    assert_equal "/en/about/", page("/about/").at("a[data-lang-switch]")["href"]
    assert_equal "/about/", page("/en/about/").at("a[data-lang-switch]")["href"]
  end

  def test_lang_switch_works_without_js
    css_text = css
    assert_match(/:root:not\(\[data-theme\]\)\s*\.site-tools\s*button\s*\{[^}]*display:\s*none/, css_text)
    refute_match(/:root:not\(\[data-theme\]\)\s*\.site-tools\s*\{/, css_text)
  end

  def alternates(doc)
    doc.css("link[rel=alternate][hreflang]").to_h { |l| [l["hreflang"], l["href"]] }
  end

  def test_hreflang_reciprocal
    with_alternates = 0
    all_html_pages.each do |path, doc|
      alts = alternates(doc)
      next if alts.empty?
      with_alternates += 1
      assert_equal "#{SITE_URL}#{path}", alts[lang_of(path)], "manca l'hreflang a se stessa in #{path}"
      assert_equal alts["it"], alts["x-default"], "x-default deve puntare all'italiano in #{path}"
      other = alts.reject { |k, _| k == lang_of(path) || k == "x-default" }
      assert_equal 1, other.size, "una sola traduzione per #{path}"
      other_path = other.values.first.delete_prefix(SITE_URL)
      back = alternates(page(other_path))
      assert_equal "#{SITE_URL}#{path}", back[lang_of(path)], "#{other_path} non rimanda a #{path}"
    end
    assert_operator with_alternates, :>=, 6
  end

  def test_en_pages_exist
    %w[/en/ /en/about/ /en/projects/ /en/categories/ /en/tags/ /en/archives/].each do |path|
      assert site_paths.include?(path), "pagina inglese mancante: #{path}"
      assert_equal "en-US", page(path).at("html")["lang"]
    end
    assert site_paths.include?("/en/projects/bookstackdocker/")
  end

  def test_whoami_en_no_private_or_client_data
    text = page("/en/about/").css(".term, .whoami-text").text
    refute_match(/\d+\s?%|\d+\s?M\b/, text, "client figures")
    refute_match(/[\w.+-]+@[\w-]+\.\w+/, text, "email in page content")
    assert_includes text, '"job": "Solution Architect & Senior .NET / Azure Engineer"'
  end

  def test_404_is_bilingual
    text = page("/404.html").at("main").text
    assert_includes text, "la pagina non esiste"
    assert_includes text, "this page doesn't exist"
  end

  # --- versione inglese: ricerca, feed, commenti, SEO ------------------------

  def test_search_index_per_language
    it_index = JSON.parse(File.read(File.join(SITE, "search.json")))
    en_index = JSON.parse(File.read(File.join(SITE, "en/search.json")))
    assert_equal posts_front_matter.size, it_index.size
    assert_equal en_posts_front_matter.size, en_index.size
    it_index.each { |e| assert e["url"].start_with?("/posts/"), "URL non italiano nell'indice: #{e['url']}" }
    en_index.each { |e| assert e["url"].start_with?("/en/posts/"), "URL non inglese nell'indice: #{e['url']}" }
    assert_equal "/en/search.json", page("/en/").at("dialog#search")["data-index"]
    assert_equal "/search.json", page("/").at("dialog#search")["data-index"]
  end

  def test_feed_per_language
    { "/feed.xml" => ["/posts/", posts_front_matter.size], "/en/feed.xml" => ["/en/posts/", en_posts_front_matter.size] }.each do |path, (prefix, count)|
      doc = Nokogiri::XML(File.read(File.join(SITE, path))) { |c| c.strict }
      doc.remove_namespaces!
      assert_equal "feed", doc.root.name
      links = doc.xpath("//entry/link/@href").map(&:value)
      assert_equal [count, 10].min, links.size, "numero di voci in #{path}"
      links.each { |l| assert l.sub(%r{\Ahttps://[^/]+}, "").start_with?(prefix), "voce fuori lingua in #{path}: #{l}" }
    end
    assert_equal "#{SITE_URL}/feed.xml", page("/").at("link[type='application/atom+xml']")["href"]
    assert_equal "#{SITE_URL}/en/feed.xml", page("/en/").at("link[type='application/atom+xml']")["href"]
    assert_includes page("/en/").at("footer").css("a").map { |a| a["href"] }, "/en/feed.xml"
  end

  def test_giscus_lang_follows_page
    assert_equal "it", page("/posts/hello-world/").at('script[src="https://giscus.app/client.js"]')["data-lang"]
    assert_equal "en", page("/en/posts/hello-world/").at('script[src="https://giscus.app/client.js"]')["data-lang"]
    assert_equal "pathname", page("/en/posts/hello-world/").at('script[src="https://giscus.app/client.js"]')["data-mapping"]
  end

  def test_og_locale_follows_page
    assert_equal "it_IT", page("/about/").at("meta[property='og:locale']")["content"]
    assert_equal "en_US", page("/en/about/").at("meta[property='og:locale']")["content"]
    assert_equal "en_US", page("/en/posts/hello-world/").at("meta[property='og:locale']")["content"]
  end

  def test_search_js_reads_messages_from_the_page
    js = File.read(File.join(SITE, "assets/js/search.js"))
    refute_includes js, "nessun risultato"
    assert_includes js, "msgEmpty"
  end

  # --- versione inglese: animazione dello switch e avviso -------------------

  def test_lang_switch_animation_motion_guarded
    inside, outside = split_motion_css
    assert_includes inside, ".lang-typing", "le regole di .lang-typing devono stare in prefers-reduced-motion: no-preference"
    refute_includes outside, ".lang-typing", ".lang-typing fuori dal media query"
    js = File.read(File.join(SITE, "assets/js/lang.js"))
    %w[langSwitch sessionStorage prefers-reduced-motion].each { |w| assert_includes js, w }
  end

  def test_en_notice_hidden_without_js
    notice = page("/posts/hello-world/").at("[data-lang-notice]")
    refute_nil notice, "avviso mancante su un post italiano con traduzione"
    assert notice.has_attribute?("hidden"), "l'avviso deve partire nascosto"
    assert_equal "/en/posts/hello-world/", notice.at("a")["href"]
    assert_nil page("/en/posts/hello-world/").at("[data-lang-notice]"), "l'avviso è solo per le pagine italiane"
    assert_nil page("/tags/bicep/").at("[data-lang-notice]"), "niente avviso senza traduzione vera (i tag non si traducono)"
    assert_match(/\.lang-notice\[hidden\]\s*\{[^}]*display:\s*none/, css.gsub(/\s+/, " "))
  end

  def test_lang_js_on_every_page
    all_html_pages.each do |path, doc|
      next if path == "/404.html"
      assert doc.css("script[src]").any? { |s| s["src"].end_with?("/assets/js/lang.js") }, "lang.js mancante in #{path}"
    end
  end

  # --- mobile: la nav sta intera a 390 px -----------------------------------

  def test_mobile_nav_links_are_compact
    flat = css.gsub(/\s+/, "")
    media = flat[/@media\(max-width:720px\)\{(.*?)\}\}/, 1]
    refute_nil media, "manca il blocco mobile della nav"
    rule = media[/\.site-nava\{([^}]*)\}/, 1] # il CSS appiattito perde lo spazio
    refute_nil rule, "manca una regola mobile per .site-nav a"
    size = rule[/font-size:([\d.]+)px/, 1].to_f
    assert_operator size, :>=, 12.0, "font troppo piccolo per leggere"
    assert_operator size, :<, 13.0, "su mobile i link della nav devono essere più piccoli di 13px"
    assert_match(/padding:/, rule, "su mobile i link della nav devono avere meno padding")
  end

  # --- le pagine inglesi non portano metadati italiani -----------------------

  def test_en_pages_have_english_metadata
    %w[/en/ /en/archives/ /en/categories/ /en/tags/ /en/projects/ /en/about/ /en/posts/hello-world/ /en/categories/hello-world/ /en/tags/hello-world/].each do |path|
      doc = page(path)
      meta = [doc.at("title")&.text, doc.at("meta[name=description]")&.[]("content"), doc.at("meta[property='og:description']")&.[]("content")].compact.join(" ")
      refute_match(/Incidenti veri|Un angolo personale|Faccio il Solution|passa a trovarmi/i, meta, "metadati italiani in #{path}")
    end
  end

  # --- traduzioni dei post -----------------------------------------------------

  def front_matter_of(file)
    YAML.safe_load(File.read(file)[/\A---\n(.*?)\n---/m, 1], permitted_classes: [Date, Time])
  end

  def test_every_post_has_translation
    it_files = Dir.glob(File.join(ROOT, "_posts/*.md")).select { |f| (fm = front_matter_of(f))["published"] != false && fm["date"].to_time <= Time.now }
    en_files = Dir.glob(File.join(ROOT, "_posts/en/*.md"))
    en_by_ref = en_files.to_h { |f| [front_matter_of(f)["ref"], f] }
    it_slugs = it_files.map { |f| File.basename(f, ".md").sub(/\A\d{4}-\d\d-\d\d-/, "") }
    it_slugs.each { |s| assert en_by_ref.key?(s), "manca la traduzione inglese di #{s}" }
    en_by_ref.each_key { |ref| assert_includes it_slugs, ref, "ref senza post italiano: #{ref}" }
    assert_equal en_files.size, en_by_ref.size, "due post inglesi con lo stesso ref"
    it_files.each do |f|
      slug = File.basename(f, ".md").sub(/\A\d{4}-\d\d-\d\d-/, "")
      it_fm = front_matter_of(f)
      en_fm = front_matter_of(en_by_ref[slug])
      assert_equal it_fm["date"].to_s, en_fm["date"].to_s, "data diversa per #{slug}"
      assert_equal it_fm["categories"], en_fm["categories"], "categorie diverse per #{slug}"
      assert_equal it_fm["mermaid"], en_fm["mermaid"], "mermaid diverso per #{slug}"
      assert_equal Array(it_fm["tags"]).include?("azure-dal-campo"), Array(en_fm["tags"]).include?("azure-from-the-field"), "serie azure-dal-campo per #{slug}"
      refute_includes Array(en_fm["tags"]), "azure-dal-campo"
      refute_includes Array(en_fm["tags"]), "pensieri"
    end
  end

  def test_en_posts_link_inside_the_english_site
    Dir.glob("#{SITE}/en/posts/*/index.html").each do |f|
      Nokogiri::HTML(File.read(f)).css(".post-head a[href], .post-body a[href]").each do |a|
        refute_match(%r{\A(https://enraqu\.github\.io)?/(posts|tags|categories|about|projects|archives)/}i, a["href"], "link italiano in un post inglese: #{f.delete_prefix(SITE)} -> #{a['href']}")
      end
    end
  end

  # --- Task 3 ---------------------------------------------------------------

  BOLLETTA = "/posts/la-bolletta-di-log-analytics-triplicata/"

  def test_post_header_has_transition_names
    doc = page(BOLLETTA)
    slug = "la-bolletta-di-log-analytics-triplicata"
    head = doc.at("header.post-head")
    refute_nil head
    assert_includes head["style"], "view-transition-name: post-#{slug}"
    assert_includes head.at("h1")["style"], "view-transition-name: post-title-#{slug}"
    assert_includes head.at(".post-icon")["style"], "view-transition-name: post-icon-#{slug}"
  end

  def test_post_color_comes_from_last_category
    assert_includes page(BOLLETTA).at("header.post-head")["style"], "--c:var(--yellow)"
  end

  def test_unknown_category_falls_back_to_default
    head = page("/posts/hello-world/").at("header.post-head")
    assert_includes head["style"], "--c:var(--muted)"
    assert_equal "📝", head.at(".post-icon").text.strip
  end

  def test_body_h1_is_hidden_not_removed
    refute_nil page(BOLLETTA).at(".post-body > h1:first-child"), "l'H1 del corpo deve restare nell'HTML"
    assert_match(/\.post-body>h1:first-child\{[^}]*display:\s*none/, css.gsub(/\s+(?=[>{])|(?<=[>{])\s+/, ""))
  end

  def test_post_meta_italian_date_and_reading_time
    meta = page(BOLLETTA).at("header.post-head .post-meta").text
    assert_includes meta, "11 dic 2026"
    assert_match(/\d+ min/, meta)
  end

  def test_callouts_styled
    refute_nil page(BOLLETTA).at("blockquote.prompt-tip")
    %w[.prompt-tip .prompt-info .prompt-warning .prompt-danger].each { |c| assert_includes css, c }
  end

  # la regola generica dei callout non deve fissare il colore: vincerebbe sulle regole per tipo
  def test_callout_colors_not_overridden_by_generic_rule
    generic = css.scan(/blockquote\[class\^=["']?prompt-["']?\][^{]*\{([^}]*)\}/).flatten
    refute_empty generic
    generic.each { |body| refute_includes body, "--pc:", "la regola generica dei callout imposta --pc" }
    assert_match(/\.prompt-warning\{--pc:var\(--yellow\)\}/, css.gsub(/\s+/, ""))
  end

  # senza questa regola Safari su iPhone ingrandisce il codice ma non i numeri di riga
  def test_ios_does_not_inflate_text
    assert_match(/html\{[^}]*-webkit-text-size-adjust:100%/, css.gsub(/\s+/, ""))
  end

  # rouge annida un <pre> per i numeri e uno per il codice dentro il <pre> esterno:
  # il padding va solo su quello esterno, altrimenti si somma
  def test_code_padding_only_on_outer_pre
    flat = css.gsub(/\s+/, "")
    assert_match(/\.highlight>pre\{[^}]*padding:/, flat)
    refute_match(/\.highlightpre\{[^}]*padding/, flat)
  end

  def test_mermaid_zoom
    js = File.read(File.join(SITE, "assets/js/mermaid-init.js"))
    assert_includes js, "showModal"
    assert_includes js, "aria-label"
    assert_includes css, ".diagram-zoom"
  end

  def test_mermaid_only_where_needed
    assert page(BOLLETTA).css("script[src]").any? { |s| s["src"].include?("mermaid") }
    refute page("/about/").css("script[src]").any? { |s| s["src"].include?("mermaid") }
  end

  def test_giscus_configured
    s = page(BOLLETTA).at('script[src="https://giscus.app/client.js"]')
    refute_nil s
    assert_equal "EnrAqu/EnrAqu.github.io", s["data-repo"]
    assert_equal "pathname", s["data-mapping"]
    assert_equal "it", s["data-lang"]
  end

  # --- Task 4 ---------------------------------------------------------------

  def vt_name(el)
    el && el["style"].to_s[/view-transition-name:\s*([^;]+)/, 1]&.strip
  end

  def test_home_has_nine_tiles_and_page2
    assert_equal 9, page("/").css("a.tile").size
    assert_equal [posts_front_matter.size - 9, 9].min, page("/page2/").css("a.tile").size
    assert page("/").css("a").any? { |a| a["href"] == "/page2/" }, "manca il link a /page2/"
  end

  def test_tile_names_match_post_header
    (page("/").css("a.tile") + page("/page2/").css("a.tile")).each do |tile|
      head = page(tile["href"]).at("header.post-head")
      assert_equal vt_name(head), vt_name(tile), "nomi diversi per #{tile['href']}"
      assert_equal vt_name(head.at("h1")), vt_name(tile.at("h2"))
      assert_equal vt_name(head.at(".post-icon")), vt_name(tile.at(".post-icon"))
    end
  end

  def test_view_transition_names_are_unique_per_page
    all_html_pages.each do |path, doc|
      names = doc.css("[style*='view-transition-name']").map { |el| vt_name(el) }
      dupes = names.tally.select { |_, n| n > 1 }.keys
      assert_empty dupes, "view-transition-name duplicati in #{path}"
    end
  end

  def test_hero_typing_text_present_without_js
    assert_includes page("/").at(".hero h1").text, "Azure dal campo"
  end

  # --- Task 5 ---------------------------------------------------------------

  def category_counts
    posts_front_matter.flat_map { |p| Array(p["categories"]) }.tally
  end

  def test_categories_page_has_one_tile_per_category
    tiles = page("/categories/").css("a.cat-tile")
    assert_equal category_counts.size, tiles.size
    counts = tiles.map { |t| t.at(".cat-count").text[/\d+/].to_i }
    assert_equal counts.sort.reverse, counts, "tessere non ordinate per numero di post"
    azure = tiles.find { |t| t["href"] == "/categories/azure/" }
    assert_includes azure.at("h2").text, "tutto Azure"
  end

  def test_category_tile_matches_category_header
    page("/categories/").css("a.cat-tile").each do |tile|
      head = page(tile["href"]).at("header.cat-head")
      refute_nil head, "intestazione mancante in #{tile['href']}"
      assert_equal vt_name(head), vt_name(tile)
      assert_equal vt_name(head.at("h1")), vt_name(tile.at("h2"))
    end
  end

  def test_category_page_lists_its_posts
    category_counts.each do |name, count|
      slug = name.downcase.gsub(/[^\p{L}\p{N}]+/, "-")
      assert_equal count, page("/categories/#{slug}/").css("a.tile").size, name
    end
  end

  def test_tags_and_archives_render
    tag_counts = posts_front_matter.flat_map { |p| Array(p["tags"]) }.tally
    chips = page("/tags/").css("a.tag-chip")
    assert_equal tag_counts.size, chips.size
    bicep = chips.find { |c| c["href"] == "/tags/bicep/" }
    assert_includes bicep.text, tag_counts["bicep"].to_s
    assert_equal tag_counts["bicep"], page("/tags/bicep/").css("a.tile").size

    archives = page("/archives/")
    assert_equal posts_front_matter.size, archives.css("a.archive-entry").size
    years = posts_front_matter.map { |p| p["date"].to_s[0, 4] }.uniq.sort.reverse
    assert_equal years, archives.css("h2.archive-year").map { |h| h.text[/\d{4}/] }
  end

  # --- Task 6 ---------------------------------------------------------------

  def test_whoami_terminal_text_present_without_js
    pre = page("/about/").at(".term pre").text
    assert_includes pre, '"mestiere": "Solution Architect & Senior .NET / Azure Engineer"'
    assert_includes pre, '"carburante": "☕"'
  end

  def test_whoami_counters_computed
    values = page("/about/").css("[data-count]").map { |e| e["data-count"].to_i }
    dal_campo = posts_front_matter.count { |p| Array(p["tags"]).include?("azure-dal-campo") }
    assert_equal [posts_front_matter.size, category_counts.size, dal_campo], values
    # senza JS il numero vero è già scritto
    assert_equal values, page("/about/").css("[data-count]").map { |e| e.text.to_i }
  end

  def test_whoami_gitlog_lists_all_posts
    commits = page("/about/").css(".commit")
    assert_equal posts_front_matter.size, commits.size
    assert_includes commits.last.text, "initial commit"
  end

  # cifre dei clienti ed email non vanno nella pagina (i titoli dei post possono contenere numeri)
  def test_whoami_no_private_or_client_data
    text = page("/about/").css(".term, .whoami-text").text
    refute_match(/\d+\s?%|\d+\s?M\b/, text, "cifre di clienti")
    refute_match(/[\w.+-]+@[\w-]+\.\w+/, text, "email nel contenuto della pagina")
  end

  # --- Task 7 ---------------------------------------------------------------

  def test_projects_cards_link_to_detail
    hrefs = page("/projects/").css("a.repo").map { |a| a["href"] }
    expected = Dir.glob(File.join(ROOT, "_projects/*.md")).map { |f| "/projects/#{File.basename(f, '.md')}/" }
    assert_equal expected.sort, hrefs.sort
  end

  def test_repo_card_matches_detail_header
    page("/projects/").css("a.repo").each do |card|
      head = page(card["href"]).at("header.repo-head")
      refute_nil head, "intestazione mancante in #{card['href']}"
      assert_equal vt_name(head), vt_name(card)
      assert_equal vt_name(head.at("h1")), vt_name(card.at("h2"))
    end
  end

  def test_detail_has_clone_command
    doc = page("/projects/bookstackdocker/")
    assert_includes doc.at(".term").text, "git clone https://github.com/EnrAqu/BookStackDocker.git"
    refute_nil doc.at(".term button[data-copy]")
  end

  def test_no_fake_numbers
    %w[/projects/ /projects/bookstackdocker/ /projects/utilities/].each do |path|
      doc = page(path)
      stars = doc.css("[data-gh-stars]")
      refute_empty stars, "manca il segnaposto delle stelle in #{path}"
      stars.each { |s| assert_equal "", s.text.strip, "numero di stelle statico in #{path}" }
      refute doc.to_html.include?("data-gh-heatmap") && doc.at("[data-gh-heatmap]").text.strip != "", "heatmap statica in #{path}"
    end
  end

  # --- Task 8 ---------------------------------------------------------------

  def test_search_index_valid
    index = JSON.parse(File.read(File.join(SITE, "search.json")))
    assert_equal posts_front_matter.size, index.size
    keys = %w[title url date categories tags excerpt emoji color]
    index.each do |e|
      assert_empty keys - e.keys, "chiavi mancanti in #{e['url']}"
      refute_includes e["excerpt"], "<", "HTML nell'estratto di #{e['url']}"
      assert_operator e["excerpt"].size, :<=, 201
    end
  end

  def test_search_index_covers_full_text
    hit = JSON.parse(File.read(File.join(SITE, "search.json"))).find { |e| e["url"] == BOLLETTA }
    assert_includes hit["content"].to_s, "WorkflowDispatcher"
    refute_match(/1 2 3 4/, hit["content"], "numeri di riga del codice nell'indice")
  end

  def test_search_dialog_present
    all_html_pages.each do |path, doc|
      refute_nil doc.at("dialog#search input[type=search]"), "dialog di ricerca mancante in #{path}"
      refute_nil doc.at("header.site-header button[data-search-open]"), "pulsante di ricerca mancante in #{path}"
    end
  end

  def test_toc_present
    doc = page(BOLLETTA)
    refute_nil doc.at("nav.toc")
    assert doc.css("script[src]").any? { |s| s["src"].end_with?("/assets/js/toc.js") }
  end
end
