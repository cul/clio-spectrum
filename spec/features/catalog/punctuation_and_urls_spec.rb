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

# The search forms no longer send commit, utf8 or search_field=all_fields
# (clean_search_urls.js; not run by these specs' driver), and old URLs that
# carry them are not redirected: the parameters are dropped on the server,
# so every link on the results page - and so the next URL - is clean.
describe 'Clean search URLs', :skip_travis do
  def page_links
    all('#facets a, .index_toolbar a, .constraints-container a, .pagination a, .search_box a')
      .map { |a| a[:href].to_s }.reject { |href| href.blank? || href.start_with?('#') }
  end

  def expect_clean_links(*unwanted)
    links = page_links
    expect(links).to_not be_empty
    links.each do |href|
      unwanted.each { |pattern| expect(CGI.unescape(href)).to_not match(pattern), href }
    end
  end

  it 'answers an old URL directly (no redirect) and builds clean links from it' do
    visit '/catalog?q=horse&search_field=all_fields&commit=Search&utf8=%E2%9C%93'
    expect(current_url).to include('commit=Search') # no redirect, no extra round trip
    expect(page).to have_css('#documents .document.result')
    expect_clean_links(/[?&](commit|utf8)=/, /search_field=all_fields/)
  end

  it 'keeps a fielded search_field in the links' do
    visit '/catalog?q=horse&search_field=title&commit=Search'
    expect(page_links.select { |href| href.include?('q=horse') })
      .to all(include('search_field=title'))
    expect_clean_links(/[?&]commit=/)
  end

  it 'still runs a blank search as a search, with clean links' do
    visit '/catalog?q=&search_field=all_fields&commit=Search'
    expect(page).to have_css('#documents .document.result')
    expect_clean_links(/[?&](commit|utf8)=/, /search_field=all_fields/)

    # (the date-range plugin's "Unknown" link carries search_field=dummy_range
    # on purpose; only the meaningless all_fields default is unwanted)
    visit '/new_arrivals?q='
    expect(page).to have_css('#documents .document.result')
    expect_clean_links(/[?&](commit|utf8)=/, /search_field=all_fields/)
  end

  it "has search forms that don't send commit or utf8" do
    visit catalog_index_path
    expect(page).to have_css('.search_boxes form', visible: :all)
    expect(page).to_not have_css('.search_boxes form input[name=utf8]', visible: :all)
    expect(page).to_not have_css('.search_boxes form [name=commit]', visible: :all)

    visit databases_index_path
    expect(page).to_not have_css('.databases_browse_by form input[name=utf8]', visible: :all)
    expect(page).to_not have_css('.databases_browse_by form [name=commit]', visible: :all)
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

  # (FOIA Document may not be among the few Format values shown, so
  # compare counts: U.S. Government Information finds what the Catalog finds
  # for the same government documents with FOIA included)
  it 'are included in U.S. Government Information' do
    count = -> { find('.index_toolbar').text[/of\s+([\d,]+)/, 1].to_s.delete(',').to_i }

    visit govdocs_index_path(q: 'wiretap')
    within('#facet-format') { expect(page).to_not have_text('NOT FOIA Document') }
    govdocs = count.call

    visit catalog_index_path(q: 'wiretap', f: { format: ['US Government Document'] }, foia: 'include')
    expect(govdocs).to eq(count.call)
  end

  it 'drop the old f[-format][]=FOIA Document parameter from the links of old URLs' do
    visit '/catalog?q=wiretap&f%5B-format%5D%5B%5D=FOIA+Document'
    within('#facet-format') do
      expect(page).to have_text('NOT FOIA Document', count: 1)
    end
    links = all('#facets a, .index_toolbar a, .constraints-container a').map { |a| CGI.unescape(a[:href].to_s) }
    expect(links.grep(/-format/)).to be_empty
    expect(page).to_not have_css('.constraints-container', text: 'FOIA')

    # ...and the FOIA toggle still works from such a URL
    find('#facet-format a.remove[title="Include FOIA documents"]').click
    expect(current_url).to include('foia=include')
    expect(CGI.unescape(current_url)).to_not include('-format')
    within('#facet-format') { expect(page).to_not have_text('NOT FOIA Document') }
  end

  it 'leave no FOIA parameter in a search from the search box' do
    visit catalog_index_path
    within '.search_box.catalog' do
      fill_in 'q', with: 'wiretap'
      find('button[type=submit]').click
    end
    expect(CGI.unescape(current_url)).to_not include('FOIA')
    within('#facet-format') { expect(page).to have_text('NOT FOIA Document') }
  end
end
