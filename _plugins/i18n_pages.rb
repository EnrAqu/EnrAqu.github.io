# frozen_string_literal: true

# Pagine "per lingua": home paginata, categorie e tag.
#
# Sostituisce jekyll-paginate e jekyll-archives, che non filtrano per lingua: con loro
# la home e le categorie mescolerebbero post italiani e inglesi.
#
# - Ogni post ha `lang` (it/en) dai `defaults` di _config.yml.
# - Il prefisso degli URL di una lingua è in _data/i18n.yml (`prefix`: "" per it, "/en" per en).
# - La home è un file sorgente con `home: true` (index.html, en/index.html): il generatore gli
#   dà `posts` e `pager` e crea le pagine successive (`page2/`, `page3/`...).
# - Categorie e tag: /categories/<slug>/ e /tags/<slug>/, con lo stesso slug di jekyll-archives
#   (Jekyll::Utils.slugify), così gli URL già pubblicati non cambiano.
# - Jekyll non carica i post con data futura o `published: false`, quindi qui non ci sono.
module I18nPages
  PER_PAGE = 9

  class Generator < Jekyll::Generator
    safe true
    priority :low

    def generate(site)
      i18n = site.data["i18n"] || {}
      by_lang = site.posts.docs.sort { |a, b| b <=> a }.group_by { |p| p.data["lang"] }

      i18n.each do |lang, strings|
        posts = by_lang.fetch(lang, [])
        prefix = strings["prefix"].to_s
        common = { "lang" => lang, "locale" => strings["og_locale"] }

        common["description"] = strings["description"]
        paginate_home(site, lang, posts, prefix, strings)
        taxonomy(site, posts, prefix, common, "category", "categories", "category")
        taxonomy(site, posts, prefix, common, "tag", "tags", "tag")
      end
    end

    private

    def paginate_home(site, lang, posts, prefix, strings)
      sources = site.pages.select { |p| p.data["home"] && p.data["lang"] == lang }
      sources.each do |src|
        total = [(posts.size / PER_PAGE.to_f).ceil, 1].max
        paths = (1..total).map { |n| n == 1 ? "#{prefix}/" : "#{prefix}/page#{n}/" }
        (1..total).each do |n|
          pager = {
            "page" => n,
            "total_pages" => total,
            "previous_page" => n > 1 ? n - 1 : nil,
            "next_page" => n < total ? n + 1 : nil,
            "previous_path" => n > 1 ? paths[n - 2] : nil,
            "next_path" => n < total ? paths[n] : nil
          }
          slice = posts.slice((n - 1) * PER_PAGE, PER_PAGE) || []
          if n == 1
            src.data["posts"] = slice
            src.data["pager"] = pager
          else
            page = Jekyll::PageWithoutAFile.new(site, site.source, "#{prefix}/page#{n}".delete_prefix("/"), "index.html")
            page.content = src.content
            page.data.merge!(src.data.reject { |k, _| %w[permalink].include?(k) })
            page.data["posts"] = slice
            page.data["pager"] = pager
            page.data["ref"] = "home-page#{n}"
            page.data["description"] = strings["description"]
            page.data["title"] = strings["pager"]["page_of"].sub("%PAGE%", n.to_s).sub("%TOTAL%", total.to_s)
            site.pages << page
          end
        end
      end
    end

    # kind: "category"/"tag"; attr: chiave del front matter; layout: nome del layout
    def taxonomy(site, posts, prefix, common, kind, attr, layout)
      groups = Hash.new { |h, k| h[k] = [] }
      posts.each { |p| Array(p.data[attr]).each { |name| groups[name] << p } }
      dir_base = kind == "category" ? "categories" : "tags"
      groups.each do |name, group|
        slug = Jekyll::Utils.slugify(name)
        dir = "#{prefix}/#{dir_base}/#{slug}".delete_prefix("/")
        page = Jekyll::PageWithoutAFile.new(site, site.source, dir, "index.html")
        page.content = ""
        page.data.merge!(common)
        page.data["layout"] = layout
        page.data["type"] = kind
        page.data["ref"] = "category-#{slug}" if kind == "category"
        page.data["title"] = name
        page.data["posts"] = group
        site.pages << page
      end
    end
  end
end
