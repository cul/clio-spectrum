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

    describe 'advanced search' do
      def advanced(boxes, extra = {})
        adv = {}
        boxes.each_with_index do |(field, value), i|
          adv[(i + 1).to_s] = { 'field' => field, 'value' => value }
        end
        solr_params_for({ 'search_field' => 'advanced', 'adv' => adv }.merge(extra))
      end

      it 'builds one nested edismax clause for a single box' do
        solr = advanced([%w[all_fields hamlet]])
        expect(solr['defType']).to eq('lucene')
        expect(solr['q']).to eq(%q(_query_:"{!edismax mm='-10%' v=$adv_q1}"))
        expect(solr['adv_q1']).to eq('hamlet')
      end

      it "uses the field's own qf/pf, without its type= (always edismax)" do
        solr = advanced([%w[author shakespeare]])
        expect(solr['q']).to eq(%q(_query_:"{!edismax mm='-10%' qf=$author_qf pf=$author_pf v=$adv_q1}"))
        expect(solr['q']).to_not include('type=')
      end

      it 'quotes local-param values that need it, and keeps $references bare' do
        solr = advanced([%w[series_title penguin]])
        expect(solr['q']).to include('qf=title_series_txt pf=title_series_txt')
        expect(solr['q']).to include("mm='-10%'")
      end

      # NEXT-1806, NEXT-2078 - typed double quotes travel untouched
      it "keeps the user's double quotes out of the query string" do
        solr = advanced([['subject', '"rock music"'], ['all_fields', 'say "hello" there']])
        expect(solr['adv_q1']).to eq('"rock music"')
        expect(solr['adv_q2']).to eq('say "hello" there')
        expect(solr['q'].scan('"').size).to eq(4) # only the two _query_:"..." wrappers
      end

      it 'cleans each box like a basic search (?, free-standing dashes, ISBN hyphens)' do
        solr = advanced([['all_fields', 'are you listening? architecture'],
                         ['all_fields', 'huw watkins - dream'],
                         ['isbn', '978-90-04-26486-1']])
        expect(solr['adv_q1']).to eq('are you listening architecture')
        expect(solr['adv_q2']).to eq('huw watkins dream')
        expect(solr['adv_q3']).to eq('9789004264861')
      end

      # NEXT-922 - empty boxes must not be ANDed in
      it 'skips empty boxes, and boxes that clean up to nothing, and renumbers' do
        solr = advanced([['all_fields', ''], ['all_fields', '  '], ['all_fields', '?'], %w[title lear]])
        expect(solr['q']).to eq(%q(_query_:"{!edismax mm='-10%' qf=$title_qf pf=$title_pf v=$adv_q1}"))
        expect(solr['adv_q1']).to eq('lear')
        expect(solr.keys.grep(/\Aadv_q/)).to eq(['adv_q1'])
      end

      it 'searches everything (no q) when every box is empty' do
        solr = advanced([['all_fields', ''], ['title', '']])
        expect(solr['q']).to be_blank
      end

      it 'joins boxes with AND by default, OR when asked' do
        boxes = [%w[all_fields a], %w[all_fields b], %w[all_fields c]]
        expect(advanced(boxes)['q'].scan(' AND ').size).to eq(2)
        expect(advanced(boxes, 'advanced_operator' => 'OR')['q'].scan(' OR ').size).to eq(2)
        expect(advanced(boxes, 'advanced_operator' => 'or')['q']).to include(' OR ')
      end

      # NEXT-1411 - top-level mm=0 for OR must not reach the boxes
      it 'sets mm inside every box, so an OR search keeps each box strict' do
        solr = advanced([%w[all_fields a], %w[all_fields b]], 'advanced_operator' => 'OR')
        expect(solr['mm']).to eq('0')
        expect(solr['q'].scan("mm='-10%'").size).to eq(2)
      end

      it "adds a field's filters (Journal Title) without its defType" do
        solr = advanced([['journal_title', 'japan times']])
        expect(Array(solr['fq'])).to include('format:Journal\/Periodical')
        expect(solr['defType']).to eq('lucene')
      end

      it 'treats an unknown field as All Fields' do
        solr = advanced([%w[no_such_field hamlet]])
        expect(solr['q']).to eq(%q(_query_:"{!edismax mm='-10%' v=$adv_q1}"))
      end

      it 'is left alone by the basic-search clean-up and the long-query trim' do
        long = (['word'] * 60).join(' ')
        solr = advanced([['all_fields', long]])
        expect(solr['q']).to start_with('_query_:')
        expect(solr['adv_q1'].split.size).to eq(60)
      end

      it 'keeps facet filters alongside the boxes' do
        solr = advanced([%w[all_fields hamlet]], 'f' => { 'format' => ['Book'] })
        expect(Array(solr['fq']).join(' ')).to include('format:"Book"')
      end

      it 'still gets the FOIA filter when Rails applies it' do
        stub_const('APP_CONFIG', APP_CONFIG.merge('foia_exclusion' => true))
        expect(Array(advanced([%w[all_fields hamlet]])['fq'])).to include(SearchBuilder::FOIA_EXCLUSION_FQ)
      end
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
      before { stub_const('APP_CONFIG', APP_CONFIG.merge('foia_exclusion' => true)) }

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

    context 'when app_config.yml has no foia_exclusion' do
      before { stub_const('APP_CONFIG', APP_CONFIG.except('foia_exclusion')) }

      it 'lets Rails add the filter (safe on Solr 8 and on clio9)' do
        expect(Array.wrap(solr_params_for('q' => 'wiretap')['fq'])).to include(SearchBuilder::FOIA_EXCLUSION_FQ)
      end
    end

    context 'when Solr applies the FOIA exclusion (clio9, foia_exclusion: false)' do
      before { stub_const('APP_CONFIG', APP_CONFIG.merge('foia_exclusion' => false)) }

      it 'sends no FOIA filter of its own' do
        expect(Array.wrap(solr_params_for('q' => 'wiretap')['fq'])).to_not include(SearchBuilder::FOIA_EXCLUSION_FQ)
      end
    end
  end
end
