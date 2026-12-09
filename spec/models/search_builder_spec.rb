require 'spec_helper'

# Query clean-up and query construction done in Rails before Solr sees the
# request.  No Solr needed for these.
describe SearchBuilder do
  describe '.normalize_user_query' do
    def normalize(text)
      SearchBuilder.normalize_user_query(text)
    end

    # NEXT-2060 - "?" is a wildcard to Solr; CLIO treats it as punctuation
    it 'turns every question mark into a space' do
      expect(normalize('Spaces speak, are you listening? experiencing aural architecture'))
        .to eq('Spaces speak, are you listening experiencing aural architecture')
      expect(normalize('why patterns? feldman')).to eq('why patterns feldman')
      expect(normalize('what is calculus?')).to eq('what is calculus')
      expect(normalize('wom\\?n')).to eq('wom n')
      expect(normalize('?')).to eq('')
    end

    # NEXT-2165 - a free-standing hyphen is not an operator
    it 'drops free-standing hyphens, pluses and dashes' do
      expect(normalize('huw watkins - dream')).to eq('huw watkins dream')
      expect(normalize("a – b — c")).to eq('a b c')
      expect(normalize('x + y')).to eq('x y')
    end

    it 'keeps hyphens inside words, negation, and C++' do
      expect(normalize('Wen-Chung 1923-2019')).to eq('Wen-Chung 1923-2019')
      expect(normalize('-dream watkins')).to eq('-dream watkins')
      expect(normalize('C++ guide')).to eq('C++ guide')
    end

    it 'leaves quoted subject headings intact' do
      heading = '"Mozart, Wolfgang Amadeus, 1756-1791. Requiem, K. 626, D minor."'
      expect(normalize(heading)).to eq(heading)
    end

    it 'searches hyphenated ISBNs as bare digits' do
      expect(normalize('978-90-04-26486-1')).to eq('9789004264861')
      expect(normalize('0-19-511234-X')).to eq('019511234X')
      expect(normalize('isbn 978-0-306-40615-7 paperback')).to eq('isbn 9780306406157 paperback')
    end

    it 'leaves dates, ISSNs and call numbers alone' do
      expect(normalize('1756-1791')).to eq('1756-1791')
      expect(normalize('1234-567X')).to eq('1234-567X')
      expect(normalize('AA966 B25 R11')).to eq('AA966 B25 R11')
    end
  end

  describe 'building Solr parameters' do
    let(:blacklight_config) { Spectrum::SearchEngines::Solr.generate_config('catalog') }
    let(:scope) { double('scope', blacklight_config: blacklight_config) }

    def solr_params_for(params)
      SearchBuilder.new(scope).with(params.with_indifferent_access).to_hash
    end

    it 'cleans the user text of a basic search' do
      solr = solr_params_for('q' => 'huw watkins - dream', 'search_field' => 'all_fields')
      expect(solr['q']).to eq('huw watkins dream')
    end

    it 'cleans only the user text of a fielded search, not its local params' do
      solr = solr_params_for('q' => '"Iran-Iraq War, 1980-1988 Women." ?', 'search_field' => 'subject')
      expect(solr['q']).to start_with('{!')
      expect(solr['q']).to end_with('}"Iran-Iraq War, 1980-1988 Women."')
    end

    # NEXT-1806, NEXT-2078 - several quoted boxes, one of them fielded
    it 'puts each advanced-search box in its own parameter' do
      solr = solr_params_for(
        'search_field' => 'advanced',
        'adv' => {
          '1' => { 'field' => 'subject',    'value' => '"pictorial works"' },
          '2' => { 'field' => 'all_fields', 'value' => '"new york"' },
          '3' => { 'field' => 'all_fields', 'value' => 'music' }
        }
      )
      expect(solr['defType']).to eq('lucene')
      expect(solr['adv_q1']).to eq('"pictorial works"')
      expect(solr['adv_q2']).to eq('"new york"')
      expect(solr['adv_q3']).to eq('music')
      expect(solr['q']).to eq(
        %q(_query_:"{!edismax mm='-10%' qf=$subject_qf pf=$subject_pf v=$adv_q1}") +
        %q( AND _query_:"{!edismax mm='-10%' v=$adv_q2}") +
        %q( AND _query_:"{!edismax mm='-10%' v=$adv_q3}")
      )
    end

    it 'joins advanced-search boxes with OR only when asked, and nothing else' do
      adv = { '1' => { 'field' => 'all_fields', 'value' => 'a' },
              '2' => { 'field' => 'all_fields', 'value' => 'b' } }
      expect(solr_params_for('search_field' => 'advanced', 'adv' => adv,
                             'advanced_operator' => 'OR')['q']).to include(' OR ')
      expect(solr_params_for('search_field' => 'advanced', 'adv' => adv,
                             'advanced_operator' => 'XOR) OR (*:*')['q']).to include(' AND ')
    end

    # NEXT-1645 - FOIA
    it 'asks Solr to include FOIA records only when the URL says so' do
      expect(solr_params_for('q' => 'wiretap')['foia']).to be_nil
      expect(solr_params_for('q' => 'wiretap', 'foia' => 'include')['foia']).to eq('include')
    end

    it 'includes FOIA records in U.S. Government Information' do
      govdocs_config = Spectrum::SearchEngines::Solr.generate_config('govdocs')
      govdocs_scope = double('scope', blacklight_config: govdocs_config)
      solr = SearchBuilder.new(govdocs_scope).with({ 'q' => 'wiretap' }.with_indifferent_access).to_hash
      expect(solr['foia']).to eq('include')
    end

    context 'when Rails applies the FOIA exclusion (foia_exclusion: true)' do
      before do
        allow(APP_CONFIG).to receive(:[]).and_call_original
        allow(APP_CONFIG).to receive(:[]).with('foia_exclusion').and_return(true)
      end

      let(:foia_fq) { SearchBuilder::FOIA_EXCLUSION_FQ }

      it 'filters FOIA records out of a search with no FOIA parameter' do
        expect(Array.wrap(solr_params_for('q' => 'wiretap')['fq'])).to include(foia_fq)
        expect(Array.wrap(solr_params_for({})['fq'])).to include(foia_fq)
      end

      it 'adds the filter only once to an old URL that carries it' do
        fqs = Array.wrap(solr_params_for('q' => 'wiretap', 'f' => { '-format' => ['FOIA Document'] })['fq'])
        expect(fqs.count(foia_fq)).to eq(1)
      end

      it 'leaves the filter off with foia=include and for look-ups' do
        expect(Array.wrap(solr_params_for('q' => 'wiretap', 'foia' => 'include')['fq'])).to_not include(foia_fq)
        expect(Array.wrap(solr_params_for('q' => '{!lucene}id:(123 OR 456)')['fq'])).to_not include(foia_fq)
      end

      # nearby-on-shelf replaces q after the processor chain has run
      it 'leaves the filter off for a look-up merged in after the chain' do
        builder = SearchBuilder.new(scope).with({ 'q' => 'wiretap' }.with_indifferent_access)
                               .merge(q: '{!lucene}shelfkey:("a" OR "b")', defType: 'lucene')
        solr = builder.to_hash
        expect(Array.wrap(solr['fq'])).to_not include(foia_fq)
        expect(solr['foia']).to eq('include')
      end

      it 'leaves the filter off in U.S. Government Information and other indexes' do
        %w[govdocs geo dlc].each do |source|
          config = Spectrum::SearchEngines::Solr.generate_config(source)
          builder = SearchBuilder.new(double('scope', blacklight_config: config))
          fqs = Array.wrap(builder.with({ 'q' => 'wiretap' }.with_indifferent_access).to_hash['fq'])
          expect(fqs).to_not include(foia_fq), "#{source} got the FOIA filter"
        end
      end
    end

    context 'when Solr applies the FOIA exclusion (clio9, foia_exclusion: false)' do
      before do
        allow(APP_CONFIG).to receive(:[]).and_call_original
        allow(APP_CONFIG).to receive(:[]).with('foia_exclusion').and_return(false)
      end

      it 'sends no FOIA filter of its own' do
        expect(Array.wrap(solr_params_for('q' => 'wiretap')['fq'])).to_not include(SearchBuilder::FOIA_EXCLUSION_FQ)
      end
    end
  end
end
