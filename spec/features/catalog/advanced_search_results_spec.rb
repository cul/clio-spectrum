require 'spec_helper'

# Advanced Search through the whole stack: URL -> controller -> Solr ->
# results page, and what the results page then lets you do (remove a box,
# page, facet, sort, include FOIA).  No JavaScript needed.
describe 'Advanced Search results', :skip_travis do
  # What the advanced-search form sends, including the noise it used to
  # send (utf8, commit, empty rows), as an old bookmark would carry it.
  def advanced_search(boxes, extra = {})
    adv = {}
    (1..5).each do |i|
      field, value = boxes[i - 1] || ['all_fields', '']
      adv[i.to_s] = { 'field' => field, 'value' => value }
    end
    visit catalog_index_path({ 'utf8' => '✓', 'advanced_operator' => 'AND',
                               'search_field' => 'advanced', 'adv' => adv,
                               'commit' => 'Search' }.merge(extra))
  end

  def result_count
    find('.index_toolbar').text[/of\s+([\d,]+)/, 1].to_s.delete(',').to_i
  end

  def constraint_texts
    all('.constraints-container .constraint-box').map { |box| box.text.squish }
  end

  def search_links
    all('#facets a, .index_toolbar a, .constraints-container a, .pagination a')
      .map { |a| a[:href].to_s }.reject(&:blank?)
  end

  it 'shows each box under "You searched for" and finds records' do
    advanced_search([%w[title hamlet], %w[author shakespeare]])
    expect(page).to have_css('#documents .document.result')
    expect(constraint_texts.join(' | ')).to include('Title: hamlet')
    expect(constraint_texts.join(' | ')).to include('Author: shakespeare')
  end

  it 'removes one box and keeps the other' do
    advanced_search([%w[title hamlet], %w[author shakespeare]])
    both = result_count

    # several boxes share one constraint box, each with its own remove link
    within('.constraints-container span.inner-dropdown', text: 'Author: shakespeare') do
      find('a', match: :first).click
    end

    expect(constraint_texts.join(' | ')).to include('Title: hamlet')
    expect(constraint_texts.join(' | ')).to_not include('shakespeare')
    expect(result_count).to be >= both
  end

  it 'finds at least as many with "any" as with "all"' do
    advanced_search([%w[title jazz], %w[subject chicago]])
    all_count = result_count
    advanced_search([%w[title jazz], %w[subject chicago]], 'advanced_operator' => 'OR')
    expect(result_count).to be >= all_count
  end

  # NEXT-1806, NEXT-2078
  it 'searches quoted boxes as phrases and echoes the quotes' do
    advanced_search([['subject', '"pictorial works"'], ['all_fields', '"new york"']])
    expect(page).to have_css('#documents .document.result')
    expect(constraint_texts.join(' | ')).to include('"pictorial works"')
  end

  it 'ignores an empty Title Begins With box' do
    advanced_search([%w[title hamlet]])
    one_box = result_count
    advanced_search([['title_starts_with', ''], %w[title hamlet]])
    expect(result_count).to eq(one_box)
  end

  it "survives punctuation that is query syntax to Solr" do
    advanced_search([['all_fields', 'are you listening? aural architecture'],
                     ['all_fields', 'huw watkins - dream']], 'advanced_operator' => 'OR')
    expect(page).to_not have_text('No results found')
    expect(page).to have_css('#documents .document.result')
  end

  # NEXT-922 - paging through advanced results keeps the search
  it 'keeps the boxes on the next page' do
    advanced_search([%w[all_fields music], %w[subject chicago]])
    expect(result_count).to be > 25
    click_link('Next »', match: :first)
    expect(find('.index_toolbar')).to have_text('26 - 50')
    expect(constraint_texts.join(' | ')).to include('chicago')
    expect(page).to have_css('#documents .document.result')
  end

  it 'keeps the boxes when a facet value is chosen' do
    advanced_search([%w[all_fields music], %w[subject chicago]])
    before = result_count
    find('#facet-format a.facet_select', match: :first).click
    expect(constraint_texts.join(' | ')).to include('chicago')
    expect(constraint_texts.join(' | ')).to include('Format')
    expect(result_count).to be <= before
  end

  it 'leaves FOIA out by default and can include it' do
    advanced_search([%w[all_fields wiretap]])
    within('#facet-format') { expect(page).to have_text('NOT FOIA Document') }
    find('#facet-format a.remove[title="Include FOIA documents"]').click
    expect(current_url).to include('foia=include')
    expect(constraint_texts.join(' | ')).to include('wiretap')
    within('#facet-format') { expect(page).to_not have_text('NOT FOIA Document') }
  end

  it 'builds every link on the results page without commit, utf8 or empty rows' do
    advanced_search([%w[title hamlet], %w[author shakespeare]])
    links = search_links
    expect(links).to_not be_empty
    links.each do |href|
      expect(href).to_not match(/[?&](commit|utf8)=/), href
      expect(CGI.unescape(href)).to_not match(/adv\[[345]\]/), href
    end
  end
end
