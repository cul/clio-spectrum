# encoding: utf-8
require 'spec_helper'

# Offline tests - the Agent Search HTTP call is stubbed, using a recorded
# response (spec/fixtures/google_agent_search/hours.json) as the template.
# See live_search_spec.rb for tests against the real service.
#
# How Google behaves (observed for "sam smith", Dec 2026):
#   offset 0,  pageSize 10 -> 10 results, totalSize 332  (estimate)
#   offset 10, pageSize 10 -> 10 results, totalSize 332
#   offset 20, pageSize 10 ->  5 results, totalSize 25   (real count)
#   offset 30, pageSize 10 ->  0 results
#   offset 0,  pageSize 25 -> 20 results  (20 is the most per request)
describe Spectrum::SearchEngines::GoogleAgentSearch do
  let(:fixture) { JSON.parse(File.read(Rails.root.join('spec/fixtures/google_agent_search/hours.json'))) }
  let(:google_config) do
    {
      'agent_search_key'     => 'TEST-KEY',
      'agent_search_project' => 'test-project',
      'agent_search_engine'  => 'test-engine_123'
    }
  end
  let(:http_requests) { [] }

  # A response body with `count` results and the given totalSize
  def google_body(count, total_size)
    template = fixture['results'].first
    results = Array.new(count) do |i|
      result = JSON.parse(template.to_json)
      result['document']['derivedStructData']['link'] = "https://library.columbia.edu/page#{i}.html"
      result
    end
    body = { 'results' => results }
    body['totalSize'] = total_size if total_size
    body.to_json
  end

  def stub_agent_search(code: '200', body: google_body(10, 332))
    response = Net::HTTPResponse::CODE_TO_OBJ[code].new('1.1', code, 'message')
    allow(response).to receive(:body).and_return(body)
    requests = http_requests
    allow_any_instance_of(Net::HTTP).to receive(:request) do |_http, request|
      requests << request
      response
    end
  end

  def sent(index = 0)
    JSON.parse(http_requests[index].body)
  end

  before(:each) do
    stub_const('APP_CONFIG', APP_CONFIG.merge('google' => google_config))
    Rails.cache.clear
  end

  describe 'a successful search' do
    before(:each) { stub_agent_search }
    let(:search) { described_class.new('q' => 'hours') }

    it 'returns documents' do
      expect(search.successful?).to be true
      expect(search.documents.size).to eq 10
      expect(search.documents.first).to be_a LwebDocument
    end

    it 'posts the query to the configured app' do
      search
      request = http_requests.first
      expect(request.path).to include '/projects/test-project/'
      expect(request.path).to include '/engines/test-engine_123/'
      expect(request.path).to include 'default_search:searchLite?key=TEST-KEY'
      expect(sent).to eq('query' => 'hours', 'pageSize' => 10, 'offset' => 0)
    end

    it 'caches results, so a repeat search makes no second request' do
      described_class.new('q' => 'hours')
      described_class.new('q' => 'hours')
      expect(http_requests.size).to eq 1
    end
  end

  describe 'result counts' do
    it "treats Google's total as an estimate while pages are full" do
      stub_agent_search(body: google_body(10, 332))
      search = described_class.new('q' => 'sam smith')
      expect(search.total_items).to eq 332
      expect(search.total_items_exact?).to be false
      expect(search.start_item).to eq 1
      expect(search.end_item).to eq 10
      expect(search.next_page?).to be true
    end

    it 'takes a short page as the end, with an exact count' do
      stub_agent_search(body: google_body(5, 25))
      search = described_class.new('q' => 'sam smith', 'start' => '21')
      expect(search.start_item).to eq 21
      expect(search.end_item).to eq 25
      expect(search.total_items).to eq 25
      expect(search.total_items_exact?).to be true
      expect(search.next_page?).to be false
    end

    it 'ignores the estimate when a page of 20 comes back short' do
      stub_agent_search(body: google_body(13, 331))
      search = described_class.new('q' => 'sam smith', 'rows' => '20')
      expect(search.end_item).to eq 13
      expect(search.total_items).to eq 13
      expect(search.total_items_exact?).to be true
      expect(search.next_page?).to be false
    end

    it 'treats a full page that reaches the total as exact' do
      stub_agent_search(body: google_body(10, 10))
      search = described_class.new('q' => 'hours')
      expect(search.total_items_exact?).to be true
      expect(search.next_page?).to be false
    end

    it 'handles paging past the last result' do
      stub_agent_search(body: google_body(0, nil))
      search = described_class.new('q' => 'sam smith', 'start' => '31')
      expect(search.past_last_page?).to be true
      expect(search.documents).to be_empty
      expect(search.total_items).to eq 30
      expect(search.previous_page?).to be true
      expect(search.next_page?).to be false
    end

    it 'reports zero results with no paging' do
      stub_agent_search(body: google_body(0, nil))
      search = described_class.new('q' => 'zzyzx')
      expect(search.total_items).to eq 0
      expect(search.past_last_page?).to be false
      expect(search.previous_page?).to be false
      expect(search.next_page?).to be false
    end
  end

  describe 'paging' do
    before(:each) { stub_agent_search }

    it 'converts the one-based start to a zero-based offset' do
      search = described_class.new('q' => 'hours', 'start' => '21')
      expect(sent['offset']).to eq 20
      expect(search.current_page).to eq 3
      expect(search.previous_page?).to be true
      expect(search.previous_page_path).to include 'start=11'
      expect(search.next_page_path).to include 'start=31'
    end

    it 'stops offering "next" at result 100' do
      expect(described_class.new('q' => 'hours', 'start' => '81').next_page?).to be true
      expect(described_class.new('q' => 'hours', 'start' => '91').next_page?).to be false
    end
  end

  describe 'results per page' do
    it 'defaults to 10' do
      stub_agent_search
      search = described_class.new('q' => 'hours')
      expect(search.page_size).to eq 10
      expect(sent['pageSize']).to eq 10
    end

    it 'can be 20' do
      stub_agent_search(body: google_body(20, 332))
      search = described_class.new('q' => 'hours', 'rows' => '20')
      expect(search.page_size).to eq 20
      expect(sent['pageSize']).to eq 20
      expect(search.end_item).to eq 20
      expect(search.next_page_path).to include 'start=21'
    end

    it 'ignores sizes that are not offered' do
      stub_agent_search
      expect(described_class.new('q' => 'hours', 'rows' => '25').page_size).to eq 10
      expect(described_class.new('q' => 'hours', 'rows' => '500').page_size).to eq 10
    end

    it 'stops paging at 100 results with 20 per page too' do
      stub_agent_search(body: google_body(20, 332))
      expect(described_class.new('q' => 'hours', 'rows' => '20', 'start' => '61').next_page?).to be true
      expect(described_class.new('q' => 'hours', 'rows' => '20', 'start' => '81').next_page?).to be false
    end

    it 'offers 10 and 20, keeping the current first item on screen' do
      stub_agent_search
      links = described_class.new('q' => 'hours', 'start' => '31').page_size_with_links
      expect(links.map(&:last)).to eq [10, 20]
      expect(links.last.first).to include('rows=20').and include('start=21')
    end
  end

  describe 'sorting' do
    before(:each) { stub_agent_search }

    it 'defaults to relevance, with no orderBy sent' do
      search = described_class.new('q' => 'hours')
      expect(search.current_sort).to eq 'relevance'
      expect(search.current_sort_name).to eq 'Relevance'
      expect(sent).not_to have_key('orderBy')
    end

    it 'sorts by date' do
      search = described_class.new('q' => 'hours', 'sort' => 'date')
      expect(search.current_sort_name).to eq 'Date (newest first)'
      expect(sent['orderBy']).to eq 'date'
    end

    it 'treats an unknown sort as relevance' do
      search = described_class.new('q' => 'hours', 'sort' => 'bogus')
      expect(search.current_sort).to eq 'relevance'
      expect(sent).not_to have_key('orderBy')
    end

    it 'offers both sorts, each returning to the first page' do
      links = described_class.new('q' => 'hours', 'start' => '21', 'rows' => '10').sorts_with_links
      expect(links.map(&:last)).to eq ['Relevance', 'Date (newest first)']
      expect(links.last.first).to include('sort=date').and include('start=1').and include('rows=10')
    end

    it 'caches each sort separately' do
      described_class.new('q' => 'hours')
      described_class.new('q' => 'hours', 'sort' => 'date')
      expect(http_requests.size).to eq 2
    end
  end

  describe 'queries that are not searched' do
    before(:each) { stub_agent_search }

    it 'skips all-numeric queries' do
      search = described_class.new('q' => '12345')
      expect(http_requests).to be_empty
      expect(search.total_items).to eq 0
      expect(search.successful?).to be true
    end

    it 'raises an error if no query is specified' do
      expect { described_class.new }.to raise_error(RuntimeError)
    end
  end

  describe 'error handling' do
    it 'reports a failure without raising, and without exposing details' do
      stub_agent_search(code: '403', body: '{"error": {"message": "API key not valid"}}')
      search = described_class.new('q' => 'hours')
      expect(search.successful?).to be false
      expect(search.errors).to eq described_class::ERROR_MESSAGE
      expect(search.documents).to be_empty
      expect(search.total_items).to eq 0
    end

    it 'does not cache failures' do
      stub_agent_search(code: '503', body: 'unavailable')
      described_class.new('q' => 'hours')
      described_class.new('q' => 'hours')
      expect(http_requests.size).to eq 2
    end

    it 'reports missing configuration as a failure' do
      stub_const('APP_CONFIG', APP_CONFIG.merge('google' => {}))
      search = described_class.new('q' => 'hours')
      expect(search.successful?).to be false
    end
  end
end
