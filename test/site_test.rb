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

  # --- Task 1 ---------------------------------------------------------------

  def test_every_old_url_still_exists
    File.readlines(File.join(__dir__, "fixtures/urls-before.txt"), chomp: true).each do |url|
      assert site_paths.include?(url), "URL perso: #{url}"
    end
  end
end
