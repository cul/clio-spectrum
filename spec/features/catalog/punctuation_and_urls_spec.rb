# encoding: utf-8
require 'spec_helper'

# Full-stack checks of the Rails-side fixes for punctuation tickets,
# clean search URLs, and the FOIA default.

describe 'Punctuation typed into the search box', :skip_travis do
  # NEXT-2060 - text after a "?" broke the search
  it 'treats a question mark as punctuation' do
    visit catalog_index_path(q: 'Spaces speak, are you listening? experiencing aural architecture')
    expect(page).to have_css('#documents .document.result')
  end

  # NEXT-2165 - a free-standing hyphen returned nothing
  it 'ignores a free-standing hyphen' do
    visit catalog_index_path(q: 'huw watkins - dream')
    expect(page).to have_css('#documents .document.result')
  end
end

describe 'Advanced Search with quoted phrases', :skip_travis do
  def advanced_search(*boxes)
    adv = {}
    boxes.each_with_index do |(field, value), i|
      adv[(i + 1).to_s] = { 'field' => field, 'value' => value }
    end
    visit catalog_index_path('search_field' => 'advanced', 'adv' => adv)
  end

  # NEXT-1806
  it 'works with quoted Subject and quoted All Fields' do
    advanced_search(['subject', '"rock music"'], ['all_fields', '"greatest hits"'])
    expect(page).to have_css('#documents .document.result')
  end

  # NEXT-2078
  it 'works with several quoted boxes, one of them fielded' do
    advanced_search(['subject', '"pictorial works"'], ['all_fields', '"new york"'], ['all_fields', 'music'])
    expect(page).to have_css('#documents .document.result')
  end
end

describe 'Author links', :skip_travis do
  # NEXT-1836 - the final period of "B.C." was dropped from the link
  it 'keep the final period that the author facet value has' do
    visit solr_document_path('14230900')
    click_link('Theodosius, active 1st century B.C.', match: :first)
    expect(page).to have_css('#documents .document.result')
    expect(page).to_not have_text('No results found')
  end
end

describe 'Clean search URLs', :skip_travis do
  def current_query
    URI.parse(current_url).query.to_s
  end

  it 'drops commit, utf8 and search_field=all_fields' do
    visit '/catalog?q=horse&search_field=all_fields&commit=Search&utf8=%E2%9C%93'
    expect(current_query).to eq('q=horse')
    expect(page).to have_css('#documents .document.result')
  end

  it 'keeps a fielded search_field' do
    visit '/catalog?q=horse&search_field=title&commit=Search'
    expect(current_query).to eq('q=horse&search_field=title')
  end

  it 'still runs a blank search as a search' do
    visit '/catalog?q=&search_field=all_fields&commit=Search'
    expect(current_query).to eq('q=')
    expect(page).to have_css('#documents .document.result')
  end

  it 'leaves record-page subject links without extra parameters' do
    visit solr_document_path('1246199')
    href = first(:link, 'Motion pictures and the war')[:href]
    expect(href).to_not include('commit')
  end
end

# NEXT-1645, NEXT-1694 - FOIA records.  Left out by Rails (foia_exclusion:
# true) or by the clio9 Solr config - the pages look the same either way.
describe 'FOIA documents', :skip_travis do
  it 'are left out of catalog searches, shown as NOT FOIA Document under Format' do
    visit catalog_index_path(q: 'wiretap')
    within('#facet-format') do
      expect(page).to have_text('NOT FOIA Document')
    end
    expect(page).to_not have_css('.constraints-container', text: 'FOIA')
  end

  it 'can be included by removing NOT FOIA Document' do
    visit catalog_index_path(q: 'wiretap')
    find('#facet-format a.remove[title="Include FOIA documents"]').click
    expect(current_url).to include('foia=include')
    within('#facet-format') do
      expect(page).to_not have_text('NOT FOIA Document')
      expect(page).to have_text('FOIA Document')
    end
    # echoed under "You searched for"...
    expect(page).to have_css('.constraints-container', text: 'Includes')
    expect(page).to have_css('.constraints-container', text: 'FOIA Document')
    # ...where it can be turned off again
    find('.constraints-container a[title="Leave out FOIA documents"]').click
    expect(current_url).to_not include('foia=include')
    within('#facet-format') do
      expect(page).to have_text('NOT FOIA Document')
    end
  end

  it 'are included in U.S. Government Information' do
    visit govdocs_index_path(q: 'wiretap')
    within('#facet-format') do
      expect(page).to have_text('FOIA Document')
      expect(page).to_not have_text('NOT FOIA Document')
    end
  end

  it 'drop the old f[-format][]=FOIA Document parameter from URLs' do
    visit '/catalog?q=wiretap&f%5B-format%5D%5B%5D=FOIA+Document'
    expect(URI.parse(current_url).query).to eq('q=wiretap')
    within('#facet-format') do
      expect(page).to have_text('NOT FOIA Document', count: 1)
    end
  end

  it 'leave no FOIA parameter in a search from the search box' do
    visit catalog_index_path
    within '.search_box.catalog' do
      fill_in 'q', with: 'wiretap'
      find('button[type=submit]').click
    end
    expect(URI.parse(current_url).query).to eq('q=wiretap')
  end
end
