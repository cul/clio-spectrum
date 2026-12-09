# encoding: utf-8
require 'spec_helper'

describe LwebDocument do
  let(:response) do
    JSON.parse(File.read(Rails.root.join('spec/fixtures/google_agent_search/hours.json')))
  end

  def result_for(data)
    { 'document' => { 'derivedStructData' => data } }
  end

  describe 'built from an Agent Search result' do
    let(:document) { LwebDocument.new(response['results'].first) }

    it 'reads the link, title, and HTML snippet' do
      expect(document.url).to eq 'https://hours.library.columbia.edu/locations/math'
      expect(document.title).to eq 'Mathematics Library - Columbia University Library Hours'
      expect(document.summary).to include '<b>Hours</b>'
    end

    it 'has no mime type for a web page' do
      expect(document.mime).to be_nil
    end
  end

  describe 'mime type' do
    it 'is taken from the URL for downloadable documents' do
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/content/dam/x/report.pdf'))
      expect(document.mime).to eq 'application/pdf'
    end

    it 'prefers a mime type supplied by Google' do
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/x', 'mime' => 'application/msword'))
      expect(document.mime).to eq 'application/msword'
    end

    it 'is nil for URLs ending in a directory' do
      document = LwebDocument.new(result_for('link' => 'https://hours.library.columbia.edu/locations/'))
      expect(document.mime).to be_nil
    end
  end

  describe 'breadcrumb' do
    it 'shows the host and directories, without the file name' do
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/about/news/libraries/2000/20000701_spewack.html'))
      expect(document.breadcrumb).to eq 'library.columbia.edu › about › news › libraries › 2000'
    end

    it 'omits document file names too, which the download link shows' do
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/locations/burke/auburn/ldpd_5637394.pdf'))
      expect(document.breadcrumb).to eq 'library.columbia.edu › locations › burke › auburn'
    end

    it 'keeps a final name with no extension, which names the page' do
      document = LwebDocument.new(result_for('link' => 'https://guides.library.columbia.edu/uarchives/facultysearch'))
      expect(document.breadcrumb).to eq 'guides.library.columbia.edu › uarchives › facultysearch'
    end

    it "leaves out the website's internal storage folders" do
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/content/dam/libraryweb/locations/burke/fa/auburn/ldpd_5637394.pdf'))
      expect(document.breadcrumb).to eq 'library.columbia.edu › locations › burke › fa › auburn'
    end

    it 'keeps those folder names elsewhere in a path' do
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/libraries/content/dam/libraryweb/x.html'))
      expect(document.breadcrumb).to eq 'library.columbia.edu › libraries › content › dam › libraryweb'
    end

    it 'decodes escaped characters and ignores the query string' do
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/avery/Art%20Properties/list.pdf?x=1'))
      expect(document.breadcrumb).to eq 'library.columbia.edu › avery › Art Properties'
    end

    it 'is just the host for a file at the top of a site' do
      document = LwebDocument.new(result_for('link' => 'https://guides.library.columbia.edu/az.php'))
      expect(document.breadcrumb).to eq 'guides.library.columbia.edu'
    end

    it 'also provides the parts, for the view to join with styled separators' do
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/about/news/x.html'))
      expect(document.breadcrumb_parts).to eq ['library.columbia.edu', 'about', 'news']
    end

    it 'is just the host for a site root' do
      document = LwebDocument.new(result_for('link' => 'https://hours.library.columbia.edu/'))
      expect(document.breadcrumb).to eq 'hours.library.columbia.edu'
    end
  end

  describe 'thumbnail' do
    it 'comes from the pagemap' do
      src = 'https://encrypted-tbn0.gstatic.com/images?q=tbn:abc'
      document = LwebDocument.new(result_for('link' => 'https://library.columbia.edu/x.html',
                                              'pagemap' => { 'cse_thumbnail' => [{ 'src' => src }] }))
      expect(document.thumbnail).to eq src
    end

    it 'is nil without a pagemap, or for a non-https image' do
      expect(LwebDocument.new(result_for('link' => 'https://x.columbia.edu/a')).thumbnail).to be_nil
      document = LwebDocument.new(result_for('link' => 'https://x.columbia.edu/a',
                                              'pagemap' => { 'cse_thumbnail' => [{ 'src' => 'http://x/y.jpg' }] }))
      expect(document.thumbnail).to be_nil
    end
  end

  describe 'missing fields' do
    it 'falls back to the plain snippet' do
      document = LwebDocument.new(result_for('link' => 'https://x.columbia.edu/a', 'snippets' => [{ 'snippet' => 'plain' }]))
      expect(document.summary).to eq 'plain'
    end

    it 'tolerates a result with no snippets' do
      document = LwebDocument.new(result_for('link' => 'https://x.columbia.edu/a'))
      expect(document.summary).to be_nil
    end
  end
end
