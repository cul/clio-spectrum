require 'spec_helper'

describe 'Anchored searches', :skip_travis do
  # NEXT-1059 - "Title begins with" doesn't work with non-filing characters
  it 'should work with non-filing characters' do
    # the parser must be named: with defType=lucene a type-less {!...} means lucene
    starts_with = '{!edismax qf=$title_start_qf pf=$title_start_pf}'
    q1 = '"The Wills eye manual"'
    q2 = '"Wills eye manual"'
    q3 = '"The Wills eye manual office and emergency room"'
    q4 = '"Wills eye manual office and emergency room"'

    [q1, q2, q3, q4].each do |q|
      # {!...} local params are honored only with defType=lucene (Solr 7.2+)
      resp = solr_resp_doc_ids_only(q: "#{starts_with}#{q}", defType: 'lucene')
      ids = resp['response']['docs'].map { |doc| doc['id'] }

      # The Wills Eye Manual editions are all found, with or without "The",
      # and all rank above "Wills hospital eye manual for nurses".
      # (Exact positions shift as editions are added - 9 matches as of
      # December 2026 - so compare with the nurses' manual instead.)
      nurses = rank(resp, 4019811)
      %w[ebs111853143e ebs10463770e ebs28816358e ebs100560843e].each do |edition|
        expect(rank(resp, edition)).to be < nurses,
          "#{q}: #{edition} ranked #{rank(resp, edition)}, nurses' manual #{nurses} (#{ids.join(', ')})"
        expect(rank(resp, edition)).to be <= 10, "#{q}: #{edition} not found (#{ids.join(', ')})"
      end

      # If we ever get more in our catalog, bump this up.
      expect(resp.size).to be <= 10, "#{q} matched #{ids.join(', ')}"
    end
  end
end
