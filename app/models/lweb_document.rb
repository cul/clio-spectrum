# A single Libraries Website search result.
#
# Built from one entry of the "results" array returned by Google Cloud
# Agent Search (see Spectrum::SearchEngines::GoogleAgentSearch).  The fields
# we use are under document.derivedStructData.
class LwebDocument
  # URLs with these extensions are web pages, not downloadable documents,
  # so they get no document icon or filename link.
  WEB_PAGE_EXTENSIONS = ['', '.html', '.htm', '.shtml', '.php', '.asp', '.aspx', '.jsp'].freeze

  attr_accessor :url, :title, :summary, :mime

  def initialize(result = nil)
    return unless result

    data = result.fetch('document', {}).fetch('derivedStructData', {})
    snippet = Array(data['snippets']).first || {}

    @url     = data['link']
    @title   = data['title']
    # Google's HTML snippet, with query terms in <b>
    @summary = snippet['htmlSnippet'] || snippet['snippet']
    @mime    = data['mime'] || mime_from_url(@url)
  end

  private

  def mime_from_url(url)
    return nil if url.blank?

    extension = File.extname(URI(url).path.to_s).downcase
    return nil if WEB_PAGE_EXTENSIONS.include?(extension)

    Rack::Mime.mime_type(extension, nil)
  rescue URI::InvalidURIError
    nil
  end
end
