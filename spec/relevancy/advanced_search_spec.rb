require 'spec_helper'

# Advanced Search, end to end at the Solr level: the parameters the
# SearchBuilder produces are sent to the test Solr as-is, and compared with
# the equivalent basic search.  A one-box advanced search is parsed by the
# same edismax, with the same fields, as the basic search, so for short
# queries (all words required either way) the two must find the same
# records.  If one of these fails, the Solr response is in the message.
describe 'Advanced Search against Solr', :skip_travis do
  let(:blacklight_config) { Spectrum::SearchEngines::Solr.generate_config('catalog') }
  let(:scope) { double('scope', blacklight_config: blacklight_config) }

  def solr_params(params)
    SearchBuilder.new(scope).with(params.with_indifferent_access).to_hash.to_h
  end

  def num_found(params)
    resp = solr_response(solr_params(params).merge(doc_ids_only).merge('rows' => 0, 'stats' => 'false'))
    resp['response']['numFound']
  end

  def basic(field, q)
    { 'q' => q, 'search_field' => field }
  end

  def advanced(boxes, extra = {})
    adv = {}
    boxes.each_with_index do |(field, value), i|
      adv[(i + 1).to_s] = { 'field' => field, 'value' => value }
    end
    { 'search_field' => 'advanced', 'adv' => adv }.merge(extra)
  end

  # one box == the basic search, for every kind of field and query
  [
    ['all_fields',    'hamlet'],
    ['all_fields',    'new york times'],
    ['all_fields',    '"new york times"'],
    ['all_fields',    'are you listening? aural architecture'],  # NEXT-2060
    ['all_fields',    'huw watkins - dream'],                     # NEXT-2165
    ['title',         'the wills eye manual'],
    ['author',        'shakespeare'],
    ['subject',       '"pictorial works"'],
    ['subject',       '"Iran-Iraq War, 1980-1988"'],
    ['journal_title', 'japan times'],
    ['series_title',  'penguin classics'],
    ['isbn',          '978-1-4615-2974-3'],
    ['location',      'Lehman Reference'],
    ['publisher',     'penguin']
  ].each do |field, q|
    it "finds the same records as a basic #{field} search for #{q}" do
      expected = num_found(basic(field, q))
      expect(expected).to be > 0, "basic #{field} search for #{q} found nothing - pick another example"
      expect(num_found(advanced([[field, q]]))).to eq(expected)
    end
  end

  it 'finds the same records for single-word boxes ANDed as for the words in one basic search' do
    expect(num_found(advanced([%w[all_fields music], %w[all_fields chicago]])))
      .to eq(num_found(basic('all_fields', 'music chicago')))
  end

  it 'finds no more with AND, and no fewer with OR, than each box alone' do
    a = %w[title jazz]
    b = %w[subject chicago]
    alone = [num_found(advanced([a])), num_found(advanced([b]))]
    both = num_found(advanced([a, b]))
    either = num_found(advanced([a, b], 'advanced_operator' => 'OR'))

    expect(both).to be <= alone.min
    expect(either).to be >= alone.max
    expect(either).to be <= alone.sum
  end

  # NEXT-1806, NEXT-2078
  it 'searches a quoted box as a phrase' do
    phrase = num_found(advanced([['all_fields', '"new york"'], %w[subject music]]))
    words = num_found(advanced([['all_fields', 'new york'], %w[subject music]]))
    expect(phrase).to be > 0
    expect(phrase).to be <= words
  end

  it 'searches several quoted boxes, one of them fielded' do
    expect(num_found(advanced([['subject', '"pictorial works"'], ['all_fields', '"new york"'],
                               %w[all_fields music]]))).to be > 0
  end

  # NEXT-922
  it 'ignores empty boxes' do
    one = num_found(advanced([%w[title hamlet]]))
    expect(num_found(advanced([['all_fields', ''], %w[title hamlet], ['author', '  ']]))).to eq(one)
  end

  it 'restricts a Journal Title box to journals' do
    all = num_found(advanced([['all_fields', 'japan times']]))
    journals = num_found(advanced([['journal_title', 'japan times']]))
    expect(journals).to be > 0
    expect(journals).to be < all
  end

  it 'combines boxes with facet filters' do
    books = num_found(advanced([%w[all_fields hamlet]], 'f' => { 'format' => ['Book'] }))
    expect(books).to be > 0
    expect(books).to be < num_found(advanced([%w[all_fields hamlet]]))
  end
end
