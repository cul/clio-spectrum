# A single Libraries Website search result.
#
# Built from one entry of the "results" array returned by Google Cloud
# Agent Search (see Spectrum::SearchEngines::GoogleAgentSearch).  The fields
# we use are under document.derivedStructData.
class LwebDocument
  # URLs with these extensions are web pages, not downloadable documents,
  # so they get no document icon or filename link.
  WEB_PAGE_EXTENSIONS = ['', '.html', '.htm', '.shtml', '.php', '.asp', '.aspx', '.jsp'].freeze

  BREADCRUMB_SEPARATOR = ' › '.freeze

  # Leading path parts left out of the breadcrumb - internal storage
  # structure of the Libraries website, meaningless to users.
  # e.g., library.columbia.edu/content/dam/libraryweb/locations/burke/x.pdf
  #   shows as library.columbia.edu › locations › burke
  HIDDEN_PATH_PREFIXES = [%w(content dam libraryweb)].freeze

  attr_accessor :url, :title, :summary, :mime, :thumbnail, :breadcrumb, :breadcrumb_parts

  def initialize(result = nil)
    return unless result

    data = result.fetch('document', {}).fetch('derivedStructData', {})
    snippet = Array(data['snippets']).first || {}

    @url     = data['link']
    @title   = data['title']
    # Google's HTML snippet, with query terms in <b>
    @summary = snippet['htmlSnippet'] || snippet['snippet']
    @mime    = data['mime'] || mime_from_url(@url)
    # Small preview image, hosted by Google (same as the search widget's)
    @thumbnail = thumbnail_from(data['pagemap'])
    # The page's location, without its file name:
    # e.g., ["library.columbia.edu", "about", "news", "libraries", "2000"]
    @breadcrumb_parts = breadcrumb_parts_from_url(@url)
    # e.g., "library.columbia.edu › about › news › libraries › 2000"
    @breadcrumb = @breadcrumb_parts && @breadcrumb_parts.join(BREADCRUMB_SEPARATOR)
  end

  private

  def thumbnail_from(pagemap)
    return nil unless pagemap.is_a?(Hash)

    thumbnail = Array(pagemap['cse_thumbnail']).first
    src = thumbnail.is_a?(Hash) ? thumbnail['src'].to_s : ''
    src.start_with?('https://') ? src : nil
  end

  def breadcrumb_parts_from_url(url)
    return nil if url.blank?

    uri = URI(url)
    segments = uri.path.to_s.split('/').reject(&:empty?).map do |segment|
      URI.decode_www_form_component(segment)
    end
    # Drop a final file name (uts.html, az.php, report.pdf): it's noise for
    # web pages, and documents show it in their download link.  Keep a
    # final name with no extension (uarchives/facultysearch) - on the
    # research-guide sites that's the page's name.
    segments.pop if segments.any? && !File.extname(segments.last).empty?
    HIDDEN_PATH_PREFIXES.each do |prefix|
      segments = segments.drop(prefix.size) if segments.first(prefix.size) == prefix
    end
    [uri.host, *segments].compact
  rescue URI::InvalidURIError, ArgumentError
    nil
  end

  def mime_from_url(url)
    return nil if url.blank?

    extension = File.extname(URI(url).path.to_s).downcase
    return nil if WEB_PAGE_EXTENSIONS.include?(extension)

    Rack::Mime.mime_type(extension, nil)
  rescue URI::InvalidURIError
    nil
  end
end
