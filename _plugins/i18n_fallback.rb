# frozen_string_literal: true

# Provvisorio (Task 1): le pagine generate da jekyll-archives non ricevono i `defaults`
# del front matter. Il generatore per lingua del Task 2 le sostituisce e questo file sparisce.
Jekyll::Hooks.register :site, :pre_render do |site|
  site.pages.each do |p|
    p.data["lang"] ||= "it"
    p.data["locale"] ||= "it_IT"
  end
end
