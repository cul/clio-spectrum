
class SearchBuilder < Blacklight::SearchBuilder
  include Blacklight::Solr::SearchBuilderBehavior
  include BlacklightRangeLimit::RangeLimitBuilder

  self.default_processor_chain += [:normalize_query_punctuation]
  self.default_processor_chain += [:add_advanced_search_to_solr]
  self.default_processor_chain += [:add_debug_to_solr]
  self.default_processor_chain += [:trim_long_queries]
  self.default_processor_chain += [:clear_mm_for_boolean_or]
  self.default_processor_chain += [:validate_qt]
  self.default_processor_chain += [:add_foia_to_solr]
  # add to the beginning of the processing chain
  self.default_processor_chain.unshift(:validate_sort)
  self.default_processor_chain.unshift(:validate_pub_date)
  self.default_processor_chain.unshift(:normalize_smart_quotes)

  # These methods are passed a hash, which will
  # become the Solr request parameters.
  # Their job is to fill this hash with keys/values, based
  # on another hash - blacklight_params - which is available
  # to subclasses of Blacklight::Solr::SearchBuilder

  SMART_QUOTE_MAP = {
    "\u2018" => "'", "\u2019" => "'", "\u201A" => "'", "\u201B" => "'",
    "\u201C" => '"', "\u201D" => '"', "\u201E" => '"', "\u201F" => '"',
    "\u00AB" => '"', "\u00BB" => '"'
  }.freeze
  SMART_QUOTE_REGEX = Regexp.union(SMART_QUOTE_MAP.keys).freeze

  def normalize_smart_quotes(_solr_parameters)
    if blacklight_params[:q].is_a?(String)
      blacklight_params[:q] = blacklight_params[:q].gsub(SMART_QUOTE_REGEX, SMART_QUOTE_MAP)
    end

    if blacklight_params[:adv].is_a?(Hash)
      blacklight_params[:adv].each_value do |attrs|
        next unless attrs.is_a?(Hash) && attrs['value'].is_a?(String)
        attrs['value'] = attrs['value'].gsub(SMART_QUOTE_REGEX, SMART_QUOTE_MAP)
      end
    end
  end
  
  # Characters in typed searches that Solr reads as query syntax but
  # CLIO users mean as plain punctuation.
  #
  # NEXT-2060 - "?" is a single-character wildcard to Solr, so
  #   "are you listening? experiencing" required a word "listening" plus
  #   one more letter.  CLIO has never offered "?" wildcards: every "?"
  #   (escaped or not) becomes a space.
  # NEXT-2165 - a free-standing hyphen or plus ("Huw Watkins - Dream"),
  #   or a free-standing dash of any width, is not an operator the user
  #   meant; drop it.  A hyphen attached to a word ("-word") is still
  #   negation, and hyphens inside words are untouched.
  QUESTION_MARK_REGEX = /\\?\?/.freeze
  FREE_STANDING_DASH_REGEX = /(?<=\A|\s)[\-+‐-―−]+(?=\s|\z)/.freeze

  # A hyphenated ISBN ("978-90-04-26486-1", "0-19-511234-X") is searched
  # without its hyphens: catalog records usually carry the bare digits,
  # and Solr no longer joins the pieces back together at query time.
  # Needs 2+ hyphens and 10 or 13 characters, so dates ("1756-1791")
  # and ISSNs ("1234-567X") are left alone.
  HYPHENATED_NUMBER_REGEX = /(?<![\w-])\d[\d-]*[\dXx](?![\w-])/.freeze

  def self.dehyphenate_isbn(token)
    bare = token.delete('-')
    return token unless token.count('-') >= 2 && [10, 13].include?(bare.length)
    bare
  end

  def self.normalize_user_query(text)
    return text unless text.is_a?(String)
    text.gsub(QUESTION_MARK_REGEX, ' ')
        .gsub(FREE_STANDING_DASH_REGEX, ' ')
        .gsub(HYPHENATED_NUMBER_REGEX) { |token| dehyphenate_isbn(token) }
        .squeeze(' ')
        .strip
  end

  # Leading local params ("{!edismax qf=$title_qf pf=$title_pf}") are
  # written by Blacklight from the search-field config, not by the user.
  LOCAL_PARAMS_PREFIX_REGEX = /\A(\{![^}]*\})?(.*)\z/m.freeze
  # Machine-built queries (id lists, raw facet lookups) are left alone.
  MACHINE_QUERY_PARSERS_REGEX = /\{!(lucene|raw|term|terms|field)\b/.freeze

  def normalize_query_punctuation(solr_parameters)
    q = solr_parameters['q']
    return unless q.is_a?(String) && q.present?
    # advanced searches are normalized box-by-box in add_advanced_search_to_solr
    return if blacklight_params[:search_field] == 'advanced'

    prefix, user_text = q.match(LOCAL_PARAMS_PREFIX_REGEX).captures
    prefix ||= ''
    return if prefix =~ MACHINE_QUERY_PARSERS_REGEX

    solr_parameters['q'] = prefix + self.class.normalize_user_query(user_text)
  end

  # NEXT-1645 - FOIA documents.
  # "FOIA Document" records are left out of every search unless the request
  # carries foia=include.  The clio9 Solr config does that itself; for older
  # Solr (foia_exclusion: true in app_config.yml) Rails adds the same filter
  # here.  Either way, search URLs carry no FOIA parameter by default.
  # We ask for FOIA records:
  #   - when the URL asks for it (?foia=include)
  #   - for look-ups by id or other field values ({!lucene}id:(...)):
  #     saved lists, selected items, shelf browse must find FOIA records
  # U.S. Government Information sends it through its default_solr_params.
  FOIA_EXCLUSION_FQ = '-format:"FOIA Document"'.freeze
  # These sources search other Solr indexes, which hold no FOIA records
  # (and may have no format field)
  FOIA_FREE_SOURCES = %w[geo geo_cul dlc academic_commons ac_dissertations ac_data].freeze

  def add_foia_to_solr(solr_parameters)
    solr_parameters[:foia] = 'include' if blacklight_params[:foia] == 'include'
  end

  # The rest of the FOIA decision needs the request's final q.  Callers can
  # still replace q after the processor chain with .merge(...) - the
  # field-value look-ups of LocalSolrHelperExtension, used by the "nearby
  # on shelf" panel, do - so it is made here, on the finished parameters.
  def to_hash
    apply_foia_rules(super)
  end
  alias_method :to_h, :to_hash
  alias_method :query, :to_hash

  def apply_foia_rules(params)
    q = params[:q]
    params[:foia] = 'include' if q.is_a?(String) && q.start_with?('{!lucene}')

    reason = if params[:foia] == 'include'
               'foia=include (URL, U.S. Government Information, or a look-up)'
             elsif !foia_filter_in_rails?
               'foia_exclusion is false: Solr (clio9) leaves FOIA out'
             elsif FOIA_FREE_SOURCES.include?(blacklight_config.source.to_s)
               "#{blacklight_config.source} searches another index"
             end
    # (to_hash runs many times per search: log the decision once)
    Rails.logger.debug "[FOIA] #{reason ? "no Rails filter: #{reason}" : "Rails filter: fq #{FOIA_EXCLUSION_FQ}"}" unless @foia_logged
    @foia_logged = true
    return params if reason

    filters = Array.wrap(params[:fq])
    params[:fq] = filters + [FOIA_EXCLUSION_FQ] unless filters.include?(FOIA_EXCLUSION_FQ)
    params
  end

  # A missing foia_exclusion counts as true: Rails then adds the filter,
  # which Solr 8 needs and the clio9 config merely repeats.  Only an
  # explicit "foia_exclusion: false" leaves it to Solr.
  def foia_filter_in_rails?
    APP_CONFIG.fetch('foia_exclusion', true) != false
  end

  # NEXT-1411 - Incomplete search results
  def clear_mm_for_boolean_or(solr_parameters)
    return unless solr_parameters['q']

    solr_parameters['mm'] = '0' if solr_parameters['q'].include?(' OR ')
  end

  def validate_qt(solr_parameters)
    unless %w(search select document).include?(solr_parameters[:qt])
      if solr_parameters[:qt].present?
        Rails.logger.warn "rewriting illegal qt param ('#{solr_parameters[:qt]}') as 'search'"
      end
      solr_parameters[:qt] = 'search'
    end
  end

  def validate_sort(_solr_parameters)
    return unless blacklight_params['sort']

    blacklight_params.delete('sort') unless
      blacklight_params['sort'].match(/.* asc$/) ||
      blacklight_params['sort'].match(/.* desc$/)
  end

  def validate_pub_date(_solr_parameters)
    return unless blacklight_params['range'] &&
                  blacklight_params['range']['pub_date_sort']

    range_begin = blacklight_params['range']['pub_date_sort']['begin']
    range_end   = blacklight_params['range']['pub_date_sort']['end']

    # If they filled non-numeric into the date input boxes
    unless range_begin.present? && range_begin.match(/^\-?\d+$/)
      blacklight_params['range']['pub_date_sort'].delete('begin')
      range_begin = nil
    end

    unless range_end.present? && range_end.match(/^\-?\d+$/)
      blacklight_params['range']['pub_date_sort'].delete('end')
      range_end = nil
    end

    # If they filled the inputs boxes in the wrong order
    if range_begin.present? && range_end.present? && range_begin > range_end
      blacklight_params['range']['pub_date_sort']['begin'] = range_begin
      blacklight_params['range']['pub_date_sort']['end']   = range_begin
    end
    # raise
  end

  # NEXT-1412 - Solr OOM error
  MAX_PAGES = 100
  def page=(value)
    params_will_change!
    @page = value.to_i
    @page = 1 if @page < 1
    @page = [@page, MAX_PAGES].min
  end

  # @param [#to_i] value
  def page(value = nil)
    if value
      # self.page = value
      self.page = [value, MAX_PAGES].min
      return self
    end
    @page ||= blacklight_params[:page].blank? ? 1 : blacklight_params[:page].to_i
    @page = [@page, MAX_PAGES].min
  end

  # NEXT-1043 - Better handling of extremely long queries
  def trim_long_queries(solr_parameters)
    # If there's no 'q', don't do anything
    return unless solr_parameters['q']

    # Some generated queries OR together many, many terms.
    # These are are marked as raw lucene queries.
    # Allow these to have unlimited letters/words
    return if solr_parameters['q'].include?('{!lucene}')

    # Advanced queries composed of subqueries grow to be very, very long
    return if blacklight_params['adv'] && solr_parameters['q'].include?('_query_:')

    # Truncate queries longer than N letters
    maxLetters = 300
    if (blacklight_params['q'] || '').size > maxLetters
      ApplicationController.current.flash.now[:error] = 'Your query had too many letters and was automatically truncated.  Please retry your query using fewer search terms.'
      solr_parameters['q'] = solr_parameters['q'].first(maxLetters)
    end

    # Truncate queries longer than N words
    maxTerms = 50
    terms = (blacklight_params['q'] || '').split(' ')
    if terms.size > maxTerms
      ApplicationController.current.flash.now[:error] = 'Your query had too many words and was automatically truncated.  Please retry your query using fewer search terms.'
      solr_parameters['q'] = terms[0, maxTerms].join(' ')
    end
  end

  def add_debug_to_solr(solr_parameters)
    solr_parameters[:debugQuery] = :true if blacklight_params[:debugQuery] == 'true'
  end

  # Build the Solr query for an Advanced Search.
  #
  # Each box becomes one nested edismax query, joined with AND / OR:
  #   q        = _query_:"{!edismax mm='-10%' qf=$subject_qf pf=$subject_pf v=$adv_q1}"
  #              AND _query_:"{!edismax mm='-10%' v=$adv_q2}"
  #   adv_q1   = "pictorial works"
  #   adv_q2   = "new york"
  #
  # NEXT-1806, NEXT-2078 - the text typed in each box travels in its own
  # request parameter and is pulled in with v=$adv_qN, so nothing the user
  # typed is pasted inside the query string and their double quotes never
  # need escaping.  The outer query is parsed by the lucene parser (the one
  # that understands nested _query_ clauses); each box is parsed by edismax
  # with the same analysis, mm and phrase handling as a basic search.
  # (See "Build a query of queries":
  #   http://robotlibrarian.billdueber.com/2012/03/using-localparams-in-solr-sst-2 )
  ADVANCED_SEARCH_MM = '-10%'.freeze

  def add_advanced_search_to_solr(solr_parameters)
    # Only continue if the blacklight params indicate this is
    # an advanced search
    return unless blacklight_params[:search_field] == 'advanced' && blacklight_params[:adv].is_a?(Hash)

    solr_parameters[:qt] = blacklight_params[:qt] if blacklight_params[:qt]

    clauses = []
    advanced_search_queries(blacklight_params).each do |field_name, value|
      # NEXT-922 - skip over empty advanced-search fields (don't AND empty strings)
      typed = value
      value = self.class.normalize_user_query(value)
      if value.blank?
        Rails.logger.debug "[advanced search] skip empty box #{field_name.inspect} (typed #{typed.inspect})"
        next
      end

      param_name = "adv_q#{clauses.size + 1}"
      solr_parameters[param_name] = value

      # The search_field_def may look something like this:
      # <Blacklight::Configuration::SearchField
      #    key="journal_title",
      #    solr_parameters={:defType=>"lucene", :fq=>["format:Journal\\/Periodical"]},
      #    solr_local_parameters={:type=>"edismax", :qf=>"$title_qf", :pf=>"$title_pf"}, ...>
      search_field_def = blacklight_config.search_fields[field_name]
      Rails.logger.debug "[advanced search] box #{param_name}: field #{field_name.inspect}" \
                         "#{search_field_def ? '' : ' (not a configured search field: plain All Fields query)'}, " \
                         "typed #{typed.inspect}, searched #{value.inspect}"

      # Searching by some fields obliges us to merge in specific solr
      # parameters (e.g., a "Journal Title" search adds an fq on format).
      # defType is set once, below, for the whole advanced query.
      if search_field_def && search_field_def.solr_parameters
        search_field_def.solr_parameters.each do |key, val|
          next if key.to_s == 'defType'
          solr_parameters[key] ||= []
          solr_parameters[key] |= Array(val)
          Rails.logger.debug "[advanced search] box #{param_name}: field adds #{key}=#{Array(val).inspect}"
        end
      end

      # When boxes are joined with OR, the top-level mm=0 (see
      # clear_mm_for_boolean_or) must not leak into each box: set mm here.
      local_params = { 'mm' => ADVANCED_SEARCH_MM }
      if search_field_def && search_field_def.solr_local_parameters
        search_field_def.solr_local_parameters.each do |key, val|
          next if key.to_s == 'type'
          local_params[key.to_s] = val
        end
      end
      local_params_string = local_params.map do |key, val|
        key + '=' + solr_param_quote(val.to_s, quote: "'")
      end.join(' ')

      clauses << "_query_:\"{!edismax #{local_params_string} v=$#{param_name}}\""
    end
    if clauses.empty?
      Rails.logger.debug '[advanced search] no non-empty boxes: searching everything'
      return
    end

    requested = advanced_search_operator(blacklight_params).to_s.upcase
    operator = %w[AND OR].include?(requested) ? requested : 'AND'
    Rails.logger.debug "[advanced search] operator #{requested.inspect} not AND/OR, using AND" if operator != requested

    solr_parameters[:defType] = 'lucene'
    solr_parameters[:q] = clauses.join(" #{operator} ")
    Rails.logger.debug "[advanced search] q: #{solr_parameters[:q]}"
    Rails.logger.debug "[advanced search] fq: #{Array(solr_parameters[:fq]).inspect}"
  end

  ##
  # Add any existing facet limits, stored in app-level HTTP query
  # as :f, to solr as appropriate :fq query.
  # Local CLIO override of Blacklight method,
  # to support negative (excluded) facets
  def add_facet_fq_to_solr(solr_parameters)
    # convert a String value into an Array
    if solr_parameters[:fq].is_a? String
      solr_parameters[:fq] = [solr_parameters[:fq]]
    end

    # :fq, map from :f.
    if blacklight_params[:f]
      f_request_params = blacklight_params[:f]

      solr_parameters[:fq] ||= []

      facet_list = f_request_params.keys.map { |ff| ff.gsub(/^-/, '') }.uniq.sort

      facet_list.each do |facet_key|
        # values = Array(f_request_params[facet_key]).reject(&:empty?)
        values = Array(f_request_params[facet_key]).reject(&:blank?)

        excluded_values = Array(f_request_params["-#{facet_key}"])
        operator = blacklight_params[:f_operator] && blacklight_params[:f_operator][facet_key] || 'AND'
        solr_parameters[:fq] |= facet_value_to_fq_string(facet_key, values, excluded_values, operator)
      end
    end
  end

  # # fetch proper things for date ranges.
  # def add_range_limit_params(solr_params)
  #   ranged_facet_configs =
  #     blacklight_config.facet_fields.select { |key, config| config.range }
  #    # In ruby 1.8, hash.select returns an array of pairs, in ruby 1.9
  #    # it returns a hash. Turn it into a hash either way.
  #   ranged_facet_configs = Hash[ ranged_facet_configs] unless ranged_facet_configs.kind_of?(Hash)
  #
  #   ranged_facet_configs.each_pair do |solr_field, config|
  #    solr_params['stats'] = 'true'
  #    solr_params['stats.field'] ||= []
  #    solr_params['stats.field'] << solr_field unless
  #        solr_params['stats.field'].include?(solr_field)
  #
  #    hash = blacklight_params[:range] && blacklight_params[:range][solr_field] ?
  #              blacklight_params[:range][solr_field] :
  #              {}
  #
  #    if !hash['missing'].blank?
  #      # missing specified in request params
  #      solr_params[:fq] ||= []
  #      solr_params[:fq] << "-#{solr_field}:[* TO *]"
  #
  #    elsif !(hash['begin'].blank? && hash['end'].blank?)
  #      # specified in request params, begin and/or end, might just have one
  #      start = hash['begin'].blank? ? '*' : hash['begin']
  #      finish = hash['end'].blank? ? '*' : hash['end']
  #      fq_value = "#{solr_field}: [#{start} TO #{finish}]"
  #
  #      solr_params[:fq] ||= []
  #      solr_params[:fq] << fq_value unless solr_params[:fq].include?(fq_value)
  #
  #      if config.segments != false && start != '*' && finish != '*'
  #        # Add in our calculated segments, can only do with both boundaries.
  #        add_range_segments_to_solr!(solr_params, solr_field, start.to_i, finish.to_i)
  #      end
  #
  #    elsif config.segments != false &&
  #           boundaries = config.assumed_boundaries
  #      # assumed_boundaries in config
  #      add_range_segments_to_solr!(solr_params, solr_field, boundaries[0], boundaries[1])
  #    end
  #  end
  #
  #   solr_params
  # end

  private

  def advanced_search_operator(req_params = params)
    advanced_operator = req_params[:advanced_operator] || 'AND'
  end

  def advanced_search_queries(req_params = params)
    if req_params[:adv].is_a?(Hash)
      advanced_queries = []
      req_params[:adv].each_pair do |_i, attrs|
        advanced_queries << [attrs['field'], attrs['value']]
      end
      advanced_queries
    else
      {}
    end
  end

  def facet_value_to_fq_string(facet_field, values = [], excluded_values = [], operator = 'AND')
    values = Array.wrap(values)
    excluded_values = Array.wrap(excluded_values)

    results = []
    values.each do |value|
      results << individual_facet_value_to_fq_string(facet_field, value, operator)
    end

    excluded_values.each do |value|
      results << individual_facet_value_to_fq_string("-#{facet_field}", value, operator)
    end

    results = ["(#{results.join(' OR ')})"] if operator == 'OR'

    results
  end

  def individual_facet_value_to_fq_string(facet_field, value, operator = 'AND')
    # For mapped facets (e.g., "week_1"), we need to dig up the facet config
    # to decode back to an actual value (e.g., [2015-01-14T00:00:00Z TO *])
    # [n.b., the facet-field may be negated with a hyphen, so account for that]
    facet_config = blacklight_config.facet_fields[facet_field.sub(/^-/, '')]

    local_params = []
    local_params << "tag=#{facet_config.tag}" if facet_config && facet_config.tag

    prefix = ''
    prefix = "{!#{local_params.join(' ')}}" unless local_params.empty?

    double_slash = '\\\\'
    escaped_quote = '\"'

    subbed_value = '"' + value.gsub('\\', double_slash).gsub('"', escaped_quote) + '"'

    fq = if value == ''
           ''
         # This line maps symbolic facet values (e.g., "week_1") to
         # true values (e.g., acq_dt:[2015-01-14T00:00:00Z TO *])
         elsif facet_config && facet_config.query && facet_config.query[value]
           negator = facet_field =~ /^-/ ? '-' : ''
           negator + facet_config.query[value][:fq]
         # Handle simple inverted facet fields
         elsif facet_field =~ /^-/ || operator == 'OR'
           "#{facet_field}:#{subbed_value}"
         elsif (facet_config && facet_config.date) || (value.is_a?(TrueClass) || value.is_a?(FalseClass) || value == 'true' || value == 'false') || (value.is_a?(Integer) || (value.to_i.to_s == value if value.respond_to? :to_i)) || (value.is_a?(Float) || (value.to_f.to_s == value if value.respond_to? :to_f))
           (value.is_a?(DateTime) || value.is_a?(Date) || value.is_a?(Time))
           "#{prefix}#{facet_field}:#{value}"
         elsif value.is_a?(Range)
           "#{prefix}#{facet_field}:[#{value.first} TO #{value.last}]"
         else
           # NEXT-1107 -Pre-composed characters in facets
           # Remove "raw" to allow analyzer to normalize unicode
           # "{!raw f=#{facet_field}#{(" " + local_params.join(" ")) unless local_params.empty?}}#{value}"
           # "#{facet_field}:\"#{value}\""
           # We need the version with internal quotes/backslashes escaped
           "#{facet_field}:#{subbed_value}"
    end
  end
end
