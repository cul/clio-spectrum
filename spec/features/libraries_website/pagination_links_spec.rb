require 'spec_helper'

# LIBSYS-8376 - the full Libraries Website page is server-rendered again
# (Google Cloud Agent Search), so its paging links are ours to test.
# (LIBSYS-3061 had disabled these while the page used Google's widget.)
# These are live searches; each uncached page is a billed query.

describe 'A Libraries Website search' do
  it 'will have a next link that links to lweb' do
    visit lweb_index_path('q' => 'books')
    expect(page).to have_css('.index_toolbar a', text: 'Next')
    el = all('.index_toolbar a', text: 'Next').first
    expect(el['href']).to have_text '/lweb'
  end

  it 'will be able to traverse next and previous links' do
    visit lweb_index_path('q' => 'books')

    expect(page).to_not have_css('.index_toolbar a', text: 'Previous')
    expect(page).to have_css('.index_toolbar a', text: 'Next')

    all('.index_toolbar a', text: 'Next').first.click

    expect(page).to have_css('.index_toolbar a', text: 'Previous')
    expect(page).to have_css('.index_toolbar a', text: 'Next')

    all('.index_toolbar a', text: 'Previous').first.click

    expect(page).to_not have_css('.index_toolbar a', text: 'Previous')
    expect(page).to have_css('.index_toolbar a', text: 'Next')
  end

  it 'offers a choice of 10 or 25 results per page' do
    visit lweb_index_path('q' => 'books')
    expect(page).to have_css('.index_toolbar', text: '1 - 10 of')
    all('.index_toolbar a.per_page_link', text: '25 per page').first.click
    expect(page).to have_css('.index_toolbar', text: '1 - 25 of')
  end

  it 'can sort by date' do
    visit lweb_index_path('q' => 'books')
    expect(page).to have_css('.index_toolbar .lweb_sort', text: 'Sort by Relevance')
    all('.index_toolbar a.sort_link', text: 'Date').first.click
    expect(page).to have_css('.index_toolbar .lweb_sort', text: 'Sort by Date')
    expect(page).to have_css('.result.document')
  end
end
