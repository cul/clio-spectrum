require 'spec_helper'

# Path-based routing for the CLIO Solr core (app_config solr_path_routing)
describe Spectrum::SolrRepository do
  let(:repository) do
    Spectrum::SolrRepository.new(Spectrum::SearchEngines::Solr.generate_config('catalog'))
  end

  it 'sends single-record requests to real-time get' do
    expect(repository.send(:routed_solr_path, 'select', 'document')).to eq('get')
  end

  it 'keeps searches at select, with or without qt' do
    expect(repository.send(:routed_solr_path, 'select', 'search')).to eq('select')
    expect(repository.send(:routed_solr_path, 'select', nil)).to eq('select')
  end

  it 'leaves other paths alone' do
    expect(repository.send(:routed_solr_path, 'search', nil)).to eq('search')
    expect(repository.send(:routed_solr_path, 'admin/luke', nil)).to eq('admin/luke')
  end

  it 'never routes the geo or dlc cores' do
    geo = Spectrum::SolrRepository.new(Spectrum::SearchEngines::Solr.generate_config('geo'))
    allow(APP_CONFIG).to receive(:[]).and_call_original
    allow(APP_CONFIG).to receive(:[]).with('solr_path_routing').and_return(true)
    expect(geo.send(:solr_path_routing?)).to be false
    expect(repository.send(:solr_path_routing?)).to be true
  end
end
