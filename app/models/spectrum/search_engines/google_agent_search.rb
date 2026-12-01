require 'net/http'
require 'json'

module Spectrum
  module SearchEngines
    # Libraries Website search, backed by Google Cloud Agent Search
    # (formerly "Vertex AI Search"), using the API-key "searchLite" method.
    #
    # LIBSYS-8376 - replaces GoogleCustomSearch.  Google discontinues the
    # Custom Search JSON API on January 1, 2027.
    #
    # Only the full Libraries Website page (/lweb) uses this class.  The
    # QuickSearch bento panel still uses Google's free Programmable Search
    # Element (cse.js), so it doesn't generate billable queries.
    #
    # Configuration (app_config.yml):
    #   google:
    #     agent_search_key:     API key, restricted to the Discovery Engine API
    #     agent_search_project: Google Cloud project ID (e.g., libraries-dlst)
    #     agent_search_engine:  Agent Search app ID
    class GoogleAgentSearch
      include Rails.application.routes.url_helpers

      ENDPOINT = 'https://discoveryengine.googleapis.com/v1/projects/%<project>s' \
                 '/locations/global/collections/default_collection' \
                 '/engines/%<engine>s/servingConfigs/default_search:searchLite'.freeze

      MAX_QUERY_LENGTH = 200
      # Results-per-page choices offered in the Display Options menu.
      # Each page of results is one billed query, whatever its size.
      # searchLite returns at most 20 per request for basic website search
      # (tested Dec 2026 - a pageSize of 25 returns 20, despite the docs).
      PAGE_SIZES = [10, 20].freeze
      DEFAULT_PAGE_SIZE = 10
      # Paging stops here - relevance falls off fast, and each page is billed.
      MAX_RESULTS = 100

      # Sort choices.  'date' is Google's inferred page date, newest first
      # (Agent Search orderBy for basic website search).  Google re-sorts
      # only the top of the relevance-ranked results, not the whole site.
      SORTS = {
        'relevance' => { label: 'Relevance', order_by: nil },
        'date'      => { label: 'Date (newest first)', order_by: 'date' }
      }.freeze
      DEFAULT_SORT = 'relevance'.freeze
      CACHE_TTL = 7.days
      OPEN_TIMEOUT = 5
      READ_TIMEOUT = 10

      # Shown to the user; details go to the log.
      ERROR_MESSAGE = 'The Libraries Website search is temporarily unavailable.'.freeze

      attr_reader :documents, :errors

      def initialize(options = {})
        raise('No query string specified') unless options['q']

        # We don't support web searches of over X characters
        options['q'] = options['q'].to_s.truncate(MAX_QUERY_LENGTH)

        @params = options
        @q = options['q']
        @rows = PAGE_SIZES.include?(options['rows'].to_i) ? options['rows'].to_i : DEFAULT_PAGE_SIZE
        @start = [(options['start'] || 1).to_i, 1].max
        @sort = SORTS.key?(options['sort']) ? options['sort'] : DEFAULT_SORT

        @documents = []
        @count = 0
        @count_exact = true
        @errors = nil

        # Skip search for certain queries
        return if @q.strip.empty?
        return if @q =~ /^\d+$/ # Skip all-numeric queries

        begin
          response = fetch_results
          @documents = Array(response['results']).map { |result| LwebDocument.new(result) }
          set_count(response['totalSize'].to_i)
        rescue StandardError => e
          Rails.logger.error "[Spectrum][GoogleAgentSearch] search failed for q=#{@q.inspect} start=#{@start} rows=#{@rows} sort=#{@sort}: #{e.class}: #{e.message}"
          @errors = ERROR_MESSAGE
          @documents = []
          @count = 0
          @count_exact = true
        end
      end

      def current_page
        ((@start - 1) / @rows) + 1
      end

      def page_size
        @rows
      end

      # used by QuickSearch for "All Results" link
      def search_path
        lweb_index_path(@params)
      end

      def constraints_with_links
        [[@q, lweb_index_path]]
      end

      def start_item
        @documents.empty? ? 0 : @start
      end

      def end_item
        @documents.empty? ? 0 : @start + @documents.size - 1
      end

      # A page shorter than requested means Google has no more results.
      def next_page?
        @documents.size == @rows && end_item < total_items && end_item < MAX_RESULTS
      end

      def previous_page?
        @start > 1
      end

      # Google's total is an estimate (often far too high) until a page
      # comes back short, which reveals the real count.
      def total_items_exact?
        @count_exact
      end

      # Paged past the last result (when an estimate promised more)
      def past_last_page?
        @documents.empty? && @start > 1
      end

      def successful?
        @errors.nil?
      end

      def total_items
        @count
      end

      def previous_page_path
        search_merge('start' => [@start - @rows, 1].max)
      end

      def next_page_path
        search_merge('start' => @start + @rows)
      end

      # List of paging options, turned into a drop-down in index_toolbar partial
      def page_size_with_links
        PAGE_SIZES.map do |page_size|
          # do math so that current first item is still on screen.
          new_page_number = (@start - 1) / page_size
          new_start_item = (new_page_number * page_size) + 1
          [search_merge('rows' => page_size, 'start' => new_start_item), page_size]
        end
      end

      # List of sort options, turned into a drop-down in index_toolbar partial.
      # Changing the sort returns to the first page.
      def sorts_with_links
        SORTS.map do |sort, options|
          [search_merge('sort' => sort, 'start' => 1), options[:label]]
        end
      end

      def current_sort
        @sort
      end

      def current_sort_name
        SORTS[@sort][:label]
      end

      private

      def set_count(total_size)
        returned = @start - 1 + @documents.size
        if @documents.size < @rows
          # Short (or empty) page: this is the end, so the count is exact.
          @count = returned
          @count_exact = true
        else
          @count = [total_size, returned].max
          @count_exact = (@count == returned)
        end
      end

      def search_merge(params = {})
        lweb_index_path(@params.merge(params))
      end

      # Cache to avoid redundant (billed) searches.
      # The key needs to include all dynamic params.
      # Failed searches raise, so errors are never cached.
      def fetch_results
        cache_key = "agentsearch:lweb:#{@q};#{@rows};#{@start};#{@sort}"
        Rails.cache.fetch(cache_key, expires_in: CACHE_TTL) do
          Rails.logger.debug "[Spectrum][GoogleAgentSearch] cache miss for #{cache_key}"
          post_search
        end
      end

      def post_search
        config = APP_CONFIG['google'] || {}
        key = config['agent_search_key']
        project = config['agent_search_project']
        engine = config['agent_search_engine']
        if [key, project, engine].any?(&:blank?)
          raise 'Agent Search is not configured (APP_CONFIG google: agent_search_key, agent_search_project, agent_search_engine)'
        end

        uri = URI(format(ENDPOINT, project: project, engine: engine))
        uri.query = URI.encode_www_form(key: key)

        # offset is zero-based, @start is one-based
        body = { query: @q, pageSize: @rows, offset: @start - 1 }
        order_by = SORTS[@sort][:order_by]
        body[:orderBy] = order_by if order_by

        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = true
        http.open_timeout = OPEN_TIMEOUT
        http.read_timeout = READ_TIMEOUT

        request = Net::HTTP::Post.new(uri.request_uri, 'Content-Type' => 'application/json')
        request.body = body.to_json
        response = http.request(request)

        unless response.is_a?(Net::HTTPSuccess)
          raise "HTTP #{response.code} from Agent Search: #{response.body.to_s.truncate(500)}"
        end

        # Keep only what we use, so the cache stays small.
        JSON.parse(response.body).slice('results', 'totalSize')
      end
    end
  end
end
