# encoding: utf-8
require 'spec_helper'

# Offline tests - the Agent Search HTTP call is stubbed with a recorded
# response (spec/fixtures/google_agent_search/hours.json).
# See live_search_spec.rb for tests against the real service.
describe Spectrum::SearchEngines::GoogleAgentSearch do
  let(:fixture) { File.read(Rails.root.join('spec/fixtures/google_agent_search/hours.json')) }
  let(:google_config) do
    {
      'agent_search_key'     => 'TEST-KEY',
      'agent_search_project' => 'test-project',
      'agent_search_engine'  => 'test-engine_123'
    }
  end
  let(:http_requests) { [] }

  def stub_agent_search(code: '200', body: fixture)
    response = Net::HTTPResponse::CODE_TO_OBJ[code].new('1.1', code, 'message')
    allow(response).to receive(:body).and_return(body)
    requests = http_requests
    allow_any_instance_of(Net::HTTP).to receive(:request) do |_http, request|
      requests << request
      response
    end
  end

  before(:each) do
    stub_const('APP_CONFIG', APP_CONFIG.merge('google' => google_config))
    Rails.cache.clear
  end

  describe 'a successful search' do
    before(:each) { stub_agent_search }
    let(:search) { described_class.new('q' => 'hours') }

    it 'returns documents and a total' do
      expect(search.successful?).to be true
      expect(search.documents.size).to eq 3
      expect(search.documents.first).to be_a LwebDocument
      expect(search.total_items).to eq 13_200
    end

    it 'posts the query to the configured app' do
      search
      request = http_requests.first
      expect(request.path).to include '/projects/test-project/'
      expect(request.path).to include '/engines/test-engine_123/'
      expect(request.path).to include 'default_search:searchLite?key=TEST-KEY'
      expect(JSON.parse(request.body)).to eq('query' => 'hours', 'pageSize' => 10, 'offset' => 0)
    end

    it 'pages forward but not back from the first page' do
      expect(search.previous_page?).to be false
      expect(search.next_page?).to be true
      expect(search.start_item).to eq 1
      expect(search.end_item).to eq 10
    end

    it 'caches results, so a repeat search makes no second request' do
      described_class.new('q' => 'hours')
      described_class.new('q' => 'hours')
      expect(http_requests.size).to eq 1
    end
  end

  describe 'paging' do
    before(:each) { stub_agent_search }

    it 'converts the one-based start to a zero-based offset' do
      search = described_class.new('q' => 'hours', 'start' => '21')
      expect(JSON.parse(http_requests.first.body)['offset']).to eq 20
      expect(search.current_page).to eq 3
      expect(search.previous_page?).to be true
    end

    it 'stops offering "next" after the last allowed page' do
      search = described_class.new('q' => 'hours', 'start' => '91')
      expect(search.current_page).to eq 10
      expect(search.next_page?).to be false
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
