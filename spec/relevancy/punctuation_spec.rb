# encoding: utf-8
require 'spec_helper'

# NEXT-2065 and the tickets it collects: searches that fail because of
# punctuation.  These go straight to Solr (no Rails query clean-up), so
# they test the Solr configuration.
#
# Examples marked "clio9 only" need the clio9 schema (re-indexed) and are
# skipped against older Solr configs; everything else also passes on Solr 8
# with the query-side hotfix.

describe 'Punctuation in quoted subject headings (subject links)', :skip_travis do
  # Subject links send the heading, subdivisions joined by spaces, as a
  # quoted phrase (DisplayHelper#build_subject_url).
  [
    # NEXT-2050 - hyphens in a name and in dates
    ['"Chou, Wen-Chung, 1923-2019."', 1],
    ['"Read, Gardner, 1913-2005 Bibliography."', 1],
    # NEXT-2027, NEXT-2028 - periods in "N.Y."
    ['"Chinatown (New York, N.Y.) Economic conditions."', 1],
    ['"New York (N.Y.) Economic conditions."', 1],
    ['"Fillmore East (New York, N.Y.) Catalogs."', 1],
    # NEXT-2063, NEXT-2076 - hyphenated dates followed by a subdivision
    ['"United States History Civil War, 1861-1865 Songs and music."', 1],
    ['"World War, 1939-1945 Motion pictures and the war."', 1],
    ['"Iran-Iraq War, 1980-1988 Women."', 1],
    ['"Russo-Japanese War, 1904-1905 Naval operations."', 1],
    ['"Peter I, Emperor of Russia, 1672-1725 Fiction."', 1],
    # NEXT-2172
    ['"Mozart, Wolfgang Amadeus, 1756-1791. Requiem, K. 626, D minor."', 1],
    # NEXT-2027 comments: 609 results without the quotes
    ['"Woolf, Virginia, 1882-1941 Criticism and interpretation."', 100],
    ['"MacDonald, George, 1824-1905 History and criticism."', 1]
  ].each do |heading, minimum|
    it "finds records for #{heading}" do
      resp = solr_resp_doc_ids_only(subject_search_args(heading))
      expect(resp.size).to be >= minimum
    end

    it "finds as many records for #{heading} with or without quotes" do
      count_only = { 'rows' => '0', 'fl' => 'id', 'facet' => 'false' }
      quoted = solr_response(subject_search_args(heading).merge(count_only))
      unquoted = solr_response(subject_search_args(heading.delete('"')).merge(count_only))
      expect(quoted['response']['numFound']).to be >= 1
      expect(quoted['response']['numFound']).to be <= unquoted['response']['numFound']
    end
  end
end

describe 'Punctuation in quoted All Fields searches', :skip_travis do
  # NEXT-1934 - colon spacing
  [
    '"Beck-online : die Datenbank"',
    '"Beck-online die Datenbank"',
    '"Consumer law manuals : companion web sites"',
    '"Consumer law manuals: companion web sites."',
    '"Consumer law manuals companion web sites."',
    # NEXT-2058 - hyphens and diacritics
    '"Ḥarakat al-Muqāwamah al-Islāmīyah"'
  ].each do |query|
    it "finds records for #{query}" do
      # without the colon, Solr 8 has a gap where the lone ":" was indexed
      skip_unless_clio9_schema if query == '"Beck-online die Datenbank"'
      resp = solr_resp_doc_ids_only('q' => query)
      expect(resp.size).to be >= 1
    end
  end
end

describe 'Free-standing punctuation in All Fields searches', :skip_travis do
  # NEXT-2165 - 4 results without the hyphen
  it 'ignores a free-standing hyphen (clio9 only; Rails also removes it)' do
    skip_unless_clio9_schema
    with_hyphen = solr_resp_doc_ids_only('q' => 'huw watkins - dream')
    without = solr_resp_doc_ids_only('q' => 'huw watkins dream')
    expect(without.size).to be >= 1
    expect(with_hyphen.size).to eq(without.size)
  end

  it 'ignores a free-standing colon, slash or ampersand' do
    %w[: / &].each do |mark|
      resp = solr_resp_doc_ids_only('q' => "consumer law manuals #{mark} companion web sites")
      expect(resp.size).to be >= 1
    end
  end
end

describe 'Hyphenated identifiers', :skip_travis do
  # bib 5441161, ISBN-13 9789608733008 (see isbn_spec.rb)
  it 'matches a hyphenated ISBN against the bare digits (clio9 only; Rails also removes them)' do
    skip_unless_clio9_schema
    resp = solr_resp_doc_ids_only('q' => '978-960-8733-00-8')
    expect(rank(resp, 5441161)).to be <= 2
  end
end
