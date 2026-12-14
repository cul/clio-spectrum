# The CatalogController supports all catalog-based datasources:
#   Catalog, Databases, E-Journal Titles, etc.
# (plus AcademicCommons - which uses Blacklight against a diff. Solr)
# This was originally based on the Blacklight CatalogController.

class CatalogController < ApplicationController
  include ActionController::Live

  attr_accessor :source

  include BlacklightRangeLimit::ControllerOverride
  layout 'quicksearch'

  # use "prepend", or this comes AFTER included Blacklight filters,
  # (and then un-processed params are stored to session[:search])
  prepend_before_action :preprocess_search_params

  # Staff copy, paste and email search URLs: keep them short.
  # (prepended after the line above, so this runs first)
  prepend_before_action :drop_noise_search_params, only: [:index, :facet, :range_limit]

  # We want to know our datasource for any action
  before_action { @source = active_source }

  # Bring in endnote export, etc.
  include Blacklight::Marc::Catalog

  # done in application_controller
  # include Blacklight::Catalog
  # include Blacklight::Configurable

  # load last, to override any BlackLight methods included above
  include LocalSolrHelperExtension

  # When a catalog search is submitted, this is the
  # very first point of code that's hit
  def index
    # @source = active_source
    params['source'] = @source
    debug_timestamp('CatalogController#index() begin')

    # this will show the execution order of before filters:
    #   logger.debug "#{   _process_action_callbacks.map(&:filter) }"

    # An empty search ("q=") lists every record of the datasource.  (This
    # used to add commit=Search and search_field=all_fields to params, which
    # then spread to every link on the results page; see the landing-page
    # test below and DatasourcesHelper#active_query? instead.)
    empty_search = params['q'] == ''

    # items-per-page ("rows" param) should be a persisent browser setting
    if params['rows'] && (params['rows'].to_i > 1)
      # NEXT-1199 - can't get CLIO to display more than 10 records at a time
      # 'rows' and 'per_page' are redundant.
      # if we have a valid 'rows', ignore 'per_page'
      params.delete('per_page')
      # Store it, if passed
      set_browser_option('catalog_per_page', params['rows'])
    else
      # Retrieve and use previous value, if not passed
      catalog_per_page = get_browser_option('catalog_per_page')
      if catalog_per_page && (catalog_per_page.to_i > 1)
        params['rows'] = catalog_per_page
      end
    end

    # this does not execute a query - it only organizes query parameters
    # conveniently for use by the view in echoing back to the user.
    @query = Spectrum::Queries::Solr.new(params, blacklight_config)

    @filters = params[:f] || []

    # replicates has_search_parameters?() from blacklight's catalog_helper_behavior.rb
    @show_landing_pages = (params[:q].blank? && !empty_search && @filters.blank? && params[:search_field].blank?)

    # Only do the following if we have search parameters
    # (i.e., if show-landing-pages is false)
    unless @show_landing_pages

      # runs ApplicationController.blacklight_search() using the params,
      # returns the engine with embedded results
      debug_timestamp('CatalogController#index() before blacklight_search()')

      search_engine = blacklight_search(params.to_unsafe_h)
      debug_timestamp('CatalogController#index() after blacklight_search()')

      # These will only be set if the search was successful
      @response = search_engine.search
      @document_list = search_engine.documents

      # Needs to be done carefully, so that UI hit counts work correctly
      # # If the search engine returns documents which shouldn't be displayed...
      # sanitize_document_list(@document_list)
      
      # If the search was not successful, there may be errors
      @errors = search_engine.errors
      debug_timestamp('CatalogController#index() end - implicit render to follow')
    end

    # reach into search config to find possible source-specific service alert warning
    search_config = DATASOURCES_CONFIG['datasources'][@source]
    warning = search_config ? search_config['warning'] : nil

    respond_to do |format|
      format.html do
        render locals: { warning: warning, response: @response },
               layout: 'quicksearch'
      end
      format.rss  { render layout: false }
      format.atom { render layout: false }
      format.json do
        @presenter = Blacklight::JsonPresenter.new(@response,
                                                   @document_list,
                                                   facets_from_request,
                                                   blacklight_config)
      end
    end
  end

  # updates the search counter (allows the show view to paginate)
  def track
    # session[:search] = {} unless session[:search].is_a?(Hash)
    # session[:search]['counter'] = params[:counter]
    #
    # # Blacklight wants this....
    # # session[:search]['per_page'] = params[:per_page]
    # # But our per-page/rows value is persisted here:
    # session[:search]['per_page'] = get_browser_option('catalog_per_page')

    search_session['counter'] = params[:counter]
    search_session['id'] = params[:search_id]
    search_session['per_page'] = get_browser_option('catalog_per_page')

    path = case active_source
           when 'databases'
             databases_show_path
           when 'journals'
             journals_show_path
           when 'archives'
             archives_show_path
           when 'govdocs'
             govdocs_show_path
           when 'new_arrivals'
             new_arrivals_show_path
           else
             { action: 'show' }
    end

    # If there's a 'redirect' param (the original 'href' of the clicked link),
    # respect that instead.
    if params[:redirect] && (params[:redirect].starts_with?('/') || params[:redirect] =~ URI.regexp)
      path = URI.parse(params[:redirect]).path
    end

    redirect_to path, status: 303
  end

  def librarian_view_track
    session[:search]['counter'] = params[:counter]
    redirect_to action: 'librarian_view'
  end

  def show
    @response, @document = fetch params[:id]

    # If the Solr document contains holdings fields,
    # - fetch real-time circulation status
    # - build Holdings data structure

    if @document.has_marc_holdings?
      folio_availability = nil
      # Don't check Voyager circ status for non-Columbia records
      if @document.has_circ_status?
        # Voyager
        # circ_status = BackendController.circ_status(params[:id])
        # FOLIO
        folio_availability = Folio::Client.get_availability(params[:id])
      end

      # TODO:  What about bound-withs?  The blind barcode is usually that of
      # an offsite item, which would have a SCSB status.
      if @document.has_offsite_holdings?
        # Lookup SCSB availability hash (simplification of full status)
        scsb_status = BackendController.scsb_availabilities(params[:id])
        # Simple hash to map barcode to "Available"/"Unavailable"
        # {
        #   "CU18799175"  =>  "Available"
        # }
      end

      # Voyager
      # @collection = Holdings::Collection.new(@document, circ_status, scsb_status)
      # FOLIO
      @collection = Holdings::Collection.new(@document, folio_availability, scsb_status)

      @holdings = @collection.to_holdings
    end

    # In support of "nearby" / "virtual shelf browse", remember this bib
    # as our focus bib.
    session[:browse] = {} unless session[:browse].is_a?(Hash)
    session[:browse]['bib'] = @document.id
    # Need the Call Number/Shelfkey too, extract from 'item_display'
    # (If bib has multiple call-nums, default to first.)
    active_item_display = Array(@document['item_display']).first
    session[:browse]['call_number'] = get_call_number(active_item_display)
    session[:browse]['shelfkey'] = get_shelfkey(active_item_display)

    # this does not execute a query - it only organizes query parameters
    # conveniently for use by the view in echoing back to the user.
    @query = Spectrum::Queries::Solr.new(params, blacklight_config)

    add_alerts_to_documents(@document)

    # reach into search config to find possible source-specific service alert warning
    search_config = DATASOURCES_CONFIG['datasources'][active_source]
    warning = search_config ? search_config['warning'] : nil

    respond_to do |format|
      # require 'debugger'; debugger
      format.html do
        # This Blacklight function re-runs the current query, twice,
        # just to get IDs to build next/prev links.
        # NewRelic shows this one line taking 1.5% of total processing time,
        # even though it's hitting Solr's query cache.
        # raise
        setup_next_and_previous_documents
        render locals: { warning: warning }, layout: 'no_sidebar'
      end

      format.json { render json: { response: { document: @document } } }

      # Add all dynamically added (such as by document extensions)
      # export formats.
      @document.export_formats.each_key do |format_name|
        # It's important that the argument to send be a symbol;
        # if it's a string, it makes Rails unhappy for unclear reasons.
        format.send(format_name.to_sym) do
          begin
            render plain: @document.export_as(format_name),
                   layout: false
           rescue MARC::Exception
             # We get MARC::Exception when clients try to do a MARC format
             # download of a record of greater than 100,000 bytes.
             # There's no solution, we just let this fail silently.
           end
        end
      end
    end
  end

  # when a request for /catalog/BAD_DOCUMENT_ID is made, this method is executed...
  def invalid_document_id_error
    flash.now[:notice] = t('blacklight.search.errors.invalid_solr_id')
    @show_landing_pages = true

    # For .xml, .endnote, etc., don't return a webpage
    if params['format']
      render body: nil, status: :not_found
    else
      render 'spectrum/search', status: :not_found
    end
  end

  # Override Blacklight::Catalog.facet()
  #   [ Why do we need to ??? ]
  def facet
    # raise
    @facet = blacklight_config.facet_fields[params[:id]]
    return render json: nil, status: :bad_request unless @facet

    # Allow callers to pass in extra params, that won't be sanitized-out by
    # the processing that 'params' undergoes
    extra_params = params[:extra_params] || {}

    @response = get_facet_field_response(@facet.key, params, extra_params)
    @display_facet = @response.aggregations[@facet.key]

    @pagination = facet_paginator(@facet, @display_facet)

    # 2/23/2017 - turned off after two weeks of data collection (NEXT-908)
    # # 2/7/2017 - get some info on see-more sizes, hopefully to be
    # # turned off pretty soon.  Hardcode test to current limit, 500)
    # limit = (@display_facet.items.size == 501) ? ' - HIT LIMIT' : ''
    # Rails.logger.warn "FACET-SEE-MORE name: #{@display_facet.name} count: #{@display_facet.items.size}#{limit}"

    respond_to do |format|
      # Draw the facet selector for users who have javascript disabled:
      format.html { render layout: false }
      format.json { render json: render_facet_list_as_json }

      # Draw the partial for the "more" facet modal window:
      format.js { render layout: false }
    end
  end

  # Search parameters that carry no meaning:
  #   commit=Search, utf8=✓         - sent by form buttons and form_tag
  #   search_field=all_fields       - the default whenever q is given (even q=)
  #   f[-format][]=FOIA Document    - the old FOIA exclusion; every search
  #                                   now leaves FOIA out unless the URL
  #                                   says foia=include (see
  #                                   SearchBuilder#add_foia_to_solr)
  # The search forms no longer send them (clean_search_urls.js), but old
  # bookmarks, emailed links and browsers without that script still do.
  # They are dropped from params here - no redirect, no extra round trip -
  # so every link drawn on the page (facets, sort, paging, "You searched
  # for", the FOIA toggle) is built without them, and the next click lands
  # on a clean URL.
  #   empty advanced-search rows, advanced_operator=AND (the default)
  NOISE_SEARCH_PARAMS = %w[commit utf8].freeze
  FOIA_FORMAT = 'FOIA Document'.freeze

  # Blacklight::Catalog#has_search_parameters? is a controller helper_method,
  # so it - not SearchHelper#has_search_parameters? - is what views call.
  # It doesn't count an empty search ("q=", every record) as a search; that
  # used to be papered over by adding search_field=all_fields to params.
  def has_search_parameters?
    super || params['q'] == ''
  end

  def drop_noise_search_params
    dropped = NOISE_SEARCH_PARAMS.reject { |key| params.delete(key).nil? }

    if params['search_field'] == 'all_fields' && params.key?('q')
      params.delete('search_field')
      dropped << 'search_field'
    end

    # Advanced search: empty rows (the form always sends all five) and the
    # default operator.  ApplicationController#condense_advanced_search_params
    # does the same later, but Blacklight has copied params for its links
    # by then.
    if params['adv'].respond_to?(:each_pair)
      rows = []
      params['adv'].each_pair do |_row, attrs|
        next unless attrs.respond_to?(:[])
        next if attrs['field'].to_s.empty? || attrs['value'].to_s.strip.empty?
        rows << { 'field' => attrs['field'], 'value' => attrs['value'] }
      end
      if rows.size != params['adv'].keys.size
        params['adv'] = rows.each_with_index.map { |attrs, i| [(i + 1).to_s, attrs] }.to_h
        dropped << 'empty adv rows'
      end
    end
    if params['advanced_operator'] == 'AND'
      params.delete('advanced_operator')
      dropped << 'advanced_operator=AND'
    end

    # (in U.S. Government Information, or with foia=include, a FOIA
    # negation is the user's own choice: keep it)
    unless active_source == 'govdocs' || params['foia'] == 'include'
      facets = params['f']
      negated = facets.respond_to?(:key?) && facets.key?('-format') ? Array(facets['-format']) : []
      if negated.include?(FOIA_FORMAT)
        remaining = negated - [FOIA_FORMAT]
        if remaining.empty?
          facets.delete('-format')
        else
          facets['-format'] = remaining
        end
        params.delete('f') if facets.keys.empty?
        dropped << 'f[-format][]=FOIA Document'
      end
    end

    Rails.logger.debug "[clean URLs] dropped from params: #{dropped.join(', ')}" if dropped.any?
  end

  def preprocess_search_params
    # clean up any search params if necessary, possibly only for specific search fields.

    # left-anchored-title must be searched as quoted phrase.
    # strip any quotes the user put in, wrap in our own double-quotes

    # remove question marks at ends of words/phrases
    # (searches like "what is calculus?" don't expect Solr wildcard treatment )

    # Remove hyphen from wildcarded phrase (foo-bar*  =>  foo bar*)
    # NEXT-421 - quicksearch, catalog, and databases search: african-american* fails

    # cleanup for basic searches
    if q = params['q']
      if params['search_field'] == 'title_starts_with'
        unless q =~ /^".*"$/
          # q.gsub!(/"/, '\"')    # escape any double-quotes instead?
          q.delete!('"') # strip any double-quotes
          q = "\"#{q}\""
        end
      end
      q.gsub!(/(\w+)-(\w+\*)/, '\1 \2') # remove hyphen from wildcarded phrase
      params['q'] = q
    end

    # cleanup for advanced searches
    if params['adv'] && params['adv'].is_a?(Hash)
      params['adv'].each do |_rank, advanced_param|
        next unless val = advanced_param['value']
        # an empty box stays empty (wrapping it in quotes below would make
        # it a box that matches nothing)
        next if val.blank?
        if advanced_param['field'] == 'title_starts_with'
          unless val =~ /^".*"$/
            # advanced_param['value'].gsub!(/"/, '\"')    # escape any double-quotes instead?
            val.delete!('"') # strip any double-quotes
            val = "\"#{val}\""
         end
        end
        val.gsub!(/\?\s+/, ' ') # remove trailing question-marks
        val.gsub!(/\?$/, '') # remove trailing question-marks (end of line)
        val.gsub!(/(\w+)-(\w+\*)/, '\1 \2') # remove hyphen from wildcarded phrase
        advanced_param['value'] = val
      end
    end
    
    # Some browsers interact with facet input elements oddly, 
    # injecting positional keys:  'alpha' becomes ['0' => 'alpha']
    # We need to undo this.
    if params['f']
      clean_f = {}
      # loop over each facet key (author, language, etc.)
      params['f'].each_pair do |facet_key, facet_value|
        # the normal case - pass-through value as-is
        if facet_value.is_a?(Array)
          clean_f[facet_key] = facet_value
        elsif facet_value.class == ActionController::Parameters &&         
              facet_value.keys.count == 1 &&
              facet_value.values.count == 1 &&
              facet_value.keys.first.match(/^\d$/)
          # Found a postional key!  Use the value of the value
          clean_f[facet_key] = facet_value.values
        end
      end
      params['f'] = clean_f
    end
    
    # If user mixes up min and max years for pub-date search, flip them
    if params[:range] && params[:range][:pub_date_sort]
      if (range_begin = params[:range][:pub_date_sort][:begin]) &&
         (range_end   = params[:range][:pub_date_sort][:end])
         if range_begin.present? && 
            range_end.present? &&
            range_begin.to_i > range_end.to_i
           params[:range][:pub_date_sort][:begin] = range_end
           params[:range][:pub_date_sort][:end]   = range_begin
         end
      end
    end

  end

  # Override Blacklight's definition, to assign custom layout
  def librarian_view
    @response, @document = fetch params[:id]

    # Staff want to see Collection Group Designation in the librarian view
    @barcode2cgd = {}
    if @document.has_offsite_holdings?
      # Fetch full array of status hashes
      scsb_status = BackendController.scsb_status(params[:id])
      scsb_status.each do |item|
        @barcode2cgd[item['itemBarcode']] = item['collectionGroupDesignation']
      end
      # Simple hash to map barcode to "Open"/"Shared"/"Closed"
      # {
      #   "CU18799175"  =>  "Available"
      # }
    end

    respond_to do |format|
      format.html do
        # This Blacklight function re-runs the current query, twice,
        # just to get IDs to build next/prev links.
        # NewRelic shows this one line taking 1.5% of total processing time,
        # even though it's hitting Solr's query cache.
        setup_next_and_previous_documents
        # raise
        render layout: 'no_sidebar'
      end
      format.js { render layout: false }
    end
  end

  # Called via AJAX to build the hathi holdings section
  # on the item-detail page.
  def hathi_holdings
    @response, @document = fetch params[:id]

    respond_to do |format|
      format.html { render layout: false }
    end
  end

  # Override BL6 Blacklight::Catalog concern
  def validate_sms_params
    # raise
    if params[:to].blank?
      flash[:error] = I18n.t('blacklight.sms.errors.to.blank')
    elsif params[:carrier].blank?
      flash[:error] = I18n.t('blacklight.sms.errors.carrier.blank')
    elsif params[:to].gsub(/[^\d]/, '').length != 10
      flash[:error] = I18n.t('blacklight.sms.errors.to.invalid', to: params[:to])
    elsif !sms_mappings.values.include?(params[:carrier])
      flash[:error] = I18n.t('blacklight.sms.errors.carrier.invalid')
    elsif current_user.blank? && !@user_characteristics[:on_campus] && !verify_recaptcha
      flash[:error] = 'reCAPTCHA verify error'
    end

    flash[:error].blank?
  end

  # # Authenticated CUL Staff can download search results as XLS
  # def xls_form()  
  #   # build a form to collect details for the XLS format.
  #   # pass through all query params as hidden form elements.
  # 
  #   # respond_to do |format|
  #   #   format.js { render layout: false }
  #   #   format.html
  #   # end
  # end

  # # "XML Spreadsheet 2003"
  # def xls_download()
  #   params['format'] = 'xls'
  #   params['source'] = active_source
  #   search_engine = blacklight_search(params.to_unsafe_h)
  #   @response = search_engine.search
  # 
  #   respond_to do |format|
  #     format.xls do
  #       # render locals: {response: @response}, layout: false
  #       # response.headers['Content-Disposition'] = "attachment; filename=foo.xlsx"
  #       headers["Content-Type"] = "application/vnd.ms-excel"
  #       headers["Content-Disposition"] =
  #          %(attachment; filename="foo.xml")
  #       self.response_body = build_xls_enumerator()
  #     end
  #   end
  # end

# Example from:
#   https://thoughtbot.com/blog/modeling-a-paginated-api-as-a-lazy-stream
# def fetch_paginated_data(path)
#   Enumerator.new do |yielder|
#     page = 1
# 
#     loop do
#       results = fetch_data("#{path}?page=#{page}")
# 
#       if results.success?
#         results.map { |item| yielder << item }
#         page += 1
#       else
#         raise StopIteration
#       end
#     end
#   end.lazy
# end

  # def build_xls_enumerator
  #   Enumerator.new do |yielder|
  #     # initialize params for Solr query
  #     params['page'] = '1'
  #     params['rows'] = '10'
  # 
  #     yielder << x_header
  # 
  #     loop do
  #       # fetch one page of records from Solr
  #       Rails.logger.debug "==== page=#{params['page']}"
  #       search_engine = blacklight_search(params.to_unsafe_h)
  #       response = search_engine.search
  #       document_list = search_engine.documents
  # 
  #       # We've encountered some kind of problem
  #       raise StopIteration if search_engine.errors
  # 
  #       # We've read all docs for this query
  #       if response.total == 0 || document_list.size == 0
  #         yielder << xls_footer
  #         raise StopIteration
  #       end
  #       # raise StopIteration if response.total == 0
  #       # raise StopIteration if document_list.size == 0
  # 
  #       # convert SolrDocument objects to XSL, feed to enumerator
  #       search_engine.documents.each do |solr_doc|
  #         yielder << solr_doc.to_xls
  #       end
  #       
  #       # advance pagination
  #       params['page'] = (params['page'].to_i + 1).to_s
  #       # params['page'] += 1
  #       
  #     end
  # 
  #   end
  # end

#   def xls_header
#     header = <<-FOO
# <?xml version="1.0" encoding="UTF-8"?>
# <?mso-application progid="Excel.Sheet"?>
# <Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet" xmlns:x="urn:schemas-microsoft-com:office:excel" xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet" xmlns:html="https://www.w3.org/TR/html401/">
# <Worksheet ss:Name="CLIO XLS Download">
# <Table>
# <Column ss:Index="1" ss:AutoFitWidth="0" ss:Width="110"/>
# FOO
#     return header
#   end
  
#   def xls_footer
#     footer = <<-FOO
# </Table>
# </Worksheet>
# </Workbook>
#     FOO
#     return footer
#   end
      
  # def results_as_csv(response)
  #   rows = []
  #   
  #   # add header row
  #   rows <<  CSV.generate_line(SolrDocument.csv_headers)
  #   
  #   # row or rows for each document in the result set
  #   @response.documents.each do |document|
  #     # each document might become multiple rows (per holding, per item)
  #     # Whatever we get back, append to our growing array of lines of CSV output
  #     rows += document.to_csv
  #   end
  # 
  #   # final join of all individual string rows into a single very long multi-line string 
  #   return rows.join
  # end
  
  # Generate an appropriate filename for each downloaded result set.
  # Something generated based on query conditions would be complex, and collide.
  # Instead, just do date/timestamp
  def download_filename(suffix = 'txt')
    now = Time.now.strftime("%Y-%m-%d_%H%M")
    filename = "CLIO_#{now}.#{suffix}"
    return filename
  end

  # Use xlsxtream for streaming download of XLSX (not Spreadsheet XML, as in 'xls_download')
  def xlsx_download()
    # headers for streaming suggested by:
    #   https://coderwall.com/p/kad56a/streaming-large-data-responses-with-rails
    # and
    #   https://github.com/felixbuenemann/xlsxtream/issues/14
    response.headers.delete("Content-Length") # See one line above
    response.headers['X-Accel-Buffering'] = 'no' # Stop NGINX from buffering
    response.headers['Cache-Control'] = 'no-cache'                                                                

    response.headers['Content-Type'] = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
    response.headers['Content-Disposition'] = "attachment; filename=#{download_filename('xlsx')}"                 

    # initialize params for Solr query
    params['page'] = 1
    params['rows'] = 100
    # Blacklight's config is set to 100-record max rows, can't figure out override.

    params['source'] = active_source

    stream = response.stream
    stream.define_singleton_method(:<<) { |value| write(value) }

# search_engine = blacklight_search(params.to_unsafe_h)
# d = search_engine.documents.first
# raise
# d.to_xlsx('bib')
# d.to_xlsx('holding')
# d.to_xlsx('item')
    begin
      xlsx = Xlsxtream::Workbook.new(stream)
      xlsx.write_worksheet 'Sheet1' do |sheet|
        
        headers = SolrDocument.column_headers(params['level'])
        sheet << headers

        total = 0
        hits = params['rows']
        while hits >= params['rows'] && total < 10_000
          search_engine = blacklight_search(params.to_unsafe_h)
          hits = search_engine.documents.count
          total += hits

          search_engine.documents.each do |solr_doc|
            # Maybe 1 or more rows, depending on level (bib, holding, item)
            doc_rows = solr_doc.to_xlsx(params['level'])
            doc_rows.each { |row| sheet << row }
          end

          # increment page
          params['page'] = (params['page'].to_i + 1).to_s
        end

      end
      xlsx.close
    ensure
      stream.close
    end
  end

  # For MARC XML downloads
  def download
    # headers for streaming suggested by:
    #   https://coderwall.com/p/kad56a/streaming-large-data-responses-with-rails
    # and
    #   https://github.com/felixbuenemann/xlsxtream/issues/14
    response.headers.delete("Content-Length") # See one line above
    response.headers['X-Accel-Buffering'] = 'no' # Stop NGINX from buffering
    response.headers['Cache-Control'] = 'no-cache'
    
    # Headers for browser-handling
    response.headers['Content-Type'] = 'application/marcxml+xml'
    response.headers['Content-Disposition'] = "attachment; filename=#{download_filename('xml')}"                 
    
    # Setup Blacklight / Solr params
    params['page'] = 1
    params['rows'] = 100
    # params['fl'] = 'id,marc_display'
    params['source'] = active_source

    extra_params = {
      'fl'    =>  'id,marc_display',
      'sort'  =>  'id asc',
      'stats' => false,
      'facet' => false,
    }
    
    # Stream response
    stream = response.stream

    begin
      # XML Header - MARC XML collection open tag
      stream.write marcxml_header

      total = 0
      hits = params['rows']
      while hits >= params['rows'] && total < 10_000
        # # CLIO-level query
        # # search_engine = blacklight_search(params.to_unsafe_h)
        # # hits = search_engine.documents.count
        # # search_engine = blacklight_search(params.to_unsafe_h)
        # # hits = search_engine.documents.count
        # # total += hits
        # 
        # # Blacklight-level query
        # # - doesn't include marc_display
        # # - doesn't allow over-riding 'fl' param
        # # search, documents = search_results(params)
        # # hits = documents.count
        # 
        # # unapproved lower-level querying..
        # # builder = search_builder.with(params)
        # # builder.page = 1
        # # builder.rows = 1000
        # # response = repository.search(builder)
        
        # Need to use lower-level "search_builder", so that we 
        # can override 'fl' param, to include marc_display
        query = search_builder.with(params).merge(extra_params)
        solr_response = repository.search(query)
        
        hits = solr_response.documents.count
        total += hits

        solr_response.documents.each do |solr_doc|
          # stream.write solr_doc['marc_display']
          # pretty-print - does this make reporting too slow?
          stream.write solr_doc['marc_display'].
                         gsub(/<leader/, "\n    <leader").
                         gsub(/<controlfield/, "\n    <controlfield").
                         gsub(/<datafield/, "\n  <datafield").
                         gsub(/<\/datafield/, "\n  </datafield").
                         gsub(/<subfield/, "\n    <subfield").
                         gsub(/<\/record/, "\n</record")
          stream.write "\n"
        end

        # increment page
        # extra_params['page'] = (extra_params['page'].to_i + 1).to_s
        params['page'] = (params['page'].to_i + 1).to_s
      end

      # close collection tag
      stream.write marcxml_footer

    ensure
      stream.close
    end
    
  end

  def marcxml_header
    header = <<EOS
<?xml version="1.0" encoding="UTF-8"?>
<collection
  xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
  xsi:schemaLocation="http://www.loc.gov/MARC21/slim http://www.loc.gov/standards/marcxml/schema/MARC21slim.xsd"
  xmlns="http://www.loc.gov/MARC21/slim">
EOS
   return header
 end
  
  def marcxml_footer
    footer = <<EOS
</collection>
EOS
    return footer
  end
  
  
  def sanitize_document_list(document_list)
    document_list.delete_if do |document|
      document_should_be_hidden?(document)
    end
  end
  
  def document_should_be_hidden?(document)
    # Only apply these rules to valid FOLIO documents, 
    # with new FOLIO "in" bib ids, found in FOLIO
    return false unless document and document.id
    return false unless document.id.starts_with?('in')
    instance = Folio::Client.get_instance_by_hrid(document.id)
    return false if instance.empty?

    # If this instance is Suppressed or Staff Suppressed, hide it.
    return true if instance['staffSuppress'] == true
    return true if instance['discoverySuppress'] == true

    # Default is false, document should NOT be hidden
    return false
  end
  
  # NEXT-1858 - Citation File Naming
  def endnote
    @response, @documents = action_documents

    respond_to do |format|
      format.endnote do
        headers['Content-Disposition'] = 'attachment; filename="citations.ris"'
        # render the standard endnote template
        render 'catalog/endnote'  # or whatever your endnote template path is
      end
    end
  end

end

