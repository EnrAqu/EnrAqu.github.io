# frozen_string_literal: true

# Test sull'output di Jekyll: esegui prima `JEKYLL_ENV=production bundle exec jekyll b`.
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

  # front matter di tutti i post, per confrontare i numeri calcolati da Jekyll
  def posts_front_matter
    @posts_front_matter ||= Dir.glob(File.join(ROOT, "_posts/*.md")).sort.map do |f|
      YAML.safe_load(File.read(f)[/\A---\n(.*?)\n---/m, 1], permitted_classes: [Date, Time])
    end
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

  def test_html_lang_is_italian
    all_html_pages.each do |path, doc|
      assert_equal "it-IT", doc.at("html")&.[]("lang"), "lang sbagliato in #{path}"
    end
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

  def test_no_chirpy_left
    all_html_pages.each do |path, doc|
      html = doc.to_html
      refute html.match?(/chirpy/i), "residuo di Chirpy in #{path}"
      refute html.include?("/assets/lib/"), "riferimento a /assets/lib/ in #{path}"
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
end
