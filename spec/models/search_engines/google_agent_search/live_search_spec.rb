# encoding: utf-8
require 'spec_helper'

# Live tests against Google Cloud Agent Search.
# Requires APP_CONFIG google: agent_search_key, agent_search_project,
# agent_search_engine.  Each uncached search is a billed query.
describe 'Spectrum::SearchEngines::GoogleAgentSearch (live)' do
  describe 'Libraries Website search for "books"' do
    before(:each) do
      @search_engine = Spectrum::SearchEngines::GoogleAgentSearch.new('q' => 'books')
    end

    it 'should get many items, successfully' do
      expect(@search_engine.successful?).to be true
      expect(@search_engine.total_items.to_i).to be > 100
      expect(@search_engine.documents.first.url).to match(/columbia\.edu/)
    end

    it 'should have "next" but no "prev"' do
      expect(@search_engine.previous_page?).to be false
      expect(@search_engine.next_page?).to be true
    end
  end
end
