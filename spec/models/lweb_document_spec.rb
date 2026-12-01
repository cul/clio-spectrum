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
