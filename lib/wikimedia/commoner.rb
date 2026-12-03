require "wikimedia/commoner/version"
require "httparty"
require "json"
require "sanitize"

module Wikimedia
  class Commoner
    def initialize(base_uri = nil)
      @uri = (base_uri) ? base_uri : default_uri
    end

    class << self
      def categorised_images(term)
        new.categorised_images(term)
      end

      def details(title)
        title = URI.decode_www_form_component title
        new.details(title)
      end

      def images(term)
        new.images(term)
      end

      def search(query)
        new.search(query)
      end
    end

    def categorised_images(category)
      # get a list of titles for the given term
      uri = category_uri(category)
      response = json_get(uri)
      images = response["query"]["categorymembers"]
      if images!=[ nil ]
        titles = images.flatten.map { |image| image["title"] }
        titles.map { |title|
          if title.start_with?("Category:")
            categorised_images(title)
          else
            details(title)
          end
        }
      end
    end

    def details(title)
      m = /(File:[^#?]*)/.match(title)
      return nil unless m

      title = m[0]
      uri = info_uri(title)
      response = json_get(uri)
      return {} unless response

      pages = response["query"]["pages"].map { |page_id, page| page }
      return { description: "missing" } if pages.first["missing"]!=nil

      categories = pages.first["categories"].map { |category| category["title"] }.flatten
      categories = categories.map { |category| category.gsub(/^Category:/, "") }
      descriptionurl = pages.first["imageinfo"]&.first["descriptionurl"]
      extmetadata = pages.first["imageinfo"]&.first["extmetadata"]
      if extmetadata
        licence = extmetadata["LicenseShortName"]["value"] if extmetadata["LicenseShortName"]
        licence_url = extmetadata["LicenseUrl"]["value"].gsub("http:", "https:") if extmetadata["LicenseUrl"]
      end
      unless licence
        if categories.include? "CC-PD-Mark"
          licence = "CC-PD-Mark"
          licence_url = "https://creativecommons.org/publicdomain/mark/1.0"
        end
        if categories.include? "CC-BY-SA-4.0"
          licence = "CC-BY-SA-4.0"
          licence_url = "https://creativecommons.org/licenses/by-sa/4.0"
        end
      end
      if licence == "Public domain" && licence_url == nil
        licence_url = "https://creativecommons.org/publicdomain/mark/1.0"
      end
      config = {
        headers: { "User-Agent": "WikimediaCommoner/#{Wikimedia::Commoner::VERSION} (https://github.com/jnicho02/wikimedia-commoner/; jez.nicholson+commoner@gmail.com) wikimedia-commoner/#{Wikimedia::Commoner::VERSION}" },
        verify: false
        # , debug_output: STDOUT
      }
      party = HTTParty.get(descriptionurl, config)
      doc = Nokogiri::HTML(party.to_s)
      an = doc.xpath('//span[@id="creator"]')
      author = an.empty? ? "" : an[0].content
      if an.empty?
        an = doc.xpath('//tr[td/@id="fileinfotpl_aut"]/td')
        author = an[1].content if !an.empty? && an.size > 0
      end
      author = Sanitize.fragment(author)
      author.gsub!("\n", "")
      author.gsub!("The original uploader was ", "")
      author.gsub!("Original uploader was ", "")
      author.gsub!(" at English Wikipedia", "")
      author.gsub!(" at en.wikipedia", "")
      author.gsub!("Photograph by ", "")
      author.gsub!("Engraving by ", "")
      author_url = ""
      au = doc.xpath('//span[@id="creator"]/*/a/@href')
      au = doc.xpath('//tr[td/@id="fileinfotpl_aut"]/td/a/@href') if au.empty?
      author_url = au[0].content if !au.empty? && au.size > 0
      if author_url.start_with?("/wiki/User:")
        author_url = "https://commons.wikimedia.org#{author_url}"
      end
      description = ""
      description_element = doc.xpath('//td[@class="description"]')
      description = Sanitize.fragment(description_element[0].content)[0, 255].strip! if description_element.size > 0

      longitude = doc.xpath("//a[contains(@class, 'mw-kartographer-maplink')]/@data-lon")[0]&.value
      latitude = doc.xpath("//a[contains(@class, 'mw-kartographer-maplink')]/@data-lat")[0]&.value
      wkt = longitude ? "POINT(#{longitude} #{latitude})" : nil

      openplaques_url = doc.xpath("//a[contains(@href, 'openplaques.org/plaques')]/@href")
      openplaques_id = openplaques_url[0] ? /plaques\/(\d*)/.match(openplaques_url[0].value)[1] : nil

      url = pages.first["imageinfo"].first["url"]
      page_url = "https://commons.wikimedia.org/wiki/#{title}"

      {
        author: author,
        author_url: author_url,
        categories: categories,
        description: description,
        latitude: latitude,
        licence: licence,
        licence_url: licence_url,
        longitude: longitude,
        openplaques_id: openplaques_id,
        page_url: page_url,
        url: url,
        wkt: wkt
      }
    end

    def images(term)
      # get a list of titles for the given term
      uri = query_uri(term)
      response = json_get(uri)
      images = response["query"]["pages"].map { |page_id, page| page["images"] }
      if images != [ nil ]
        titles = images.flatten.map { |image| image["title"] }
        titles.map do |title|
          details(title)
        end
      end
    end

    def pages(category)
      # get a list of titles for the given term
      uri = category_uri(category)
      response = json_get(uri)
      pages = response["query"]["categorymembers"]
      if pages!=[ nil ]
        titles = pages.flatten.map { |page| page["title"] }
        titles.map do |title|
          if title.start_with?("Category:")
            pages(title)
          else
            details(title)
          end
        end
      end
    end

    def search(query)
      uri = search_uri(query)
      json_get(uri)[1]
    end

    private

      def category_uri(term)
        uri_for action: "query", list: "categorymembers", format: "json", cmtitle: term
      end

      def default_uri
        @default_uri ||= "https://commons.wikimedia.org/w/api.php"
      end

      def info_uri(image)
        uri_for action: "query", titles: image, prop: "imageinfo|categories", iiprop: "url|extmetadata", format: "json"
      end

      def json_get(uri)
        # https://foundation.wikimedia.org/wiki/Policy:Wikimedia_Foundation_User-Agent_Policy
        config = {
          headers: { "User-Agent": "WikimediaCommoner/#{Wikimedia::Commoner::VERSION} (https://github.com/jnicho02/wikimedia-commoner/; jez.nicholson+commoner@gmail.com) wikimedia-commoner/#{Wikimedia::Commoner::VERSION}" },
          verify: false
          # , debug_output: STDOUT
        }
        response = HTTParty.get(uri, config)
        if response.code == 200
          JSON.parse(response.body)
        else
          raise Exception.new("bad status code from Wikimedia server (#{response.code}):\n#{response.body}")
        end
      end

      def query_uri(term)
        uri_for action: "query", titles: term, prop: "images", format: "json"
      end

      def search_uri(query)
        uri_for action: "opensearch", search: query, limit: 100
      end

      def uri_for(params)
        "#{@uri}?#{URI.encode_www_form(params)}"
      end
  end
end
