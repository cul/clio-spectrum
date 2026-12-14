module Spectrum
  class SolrRepository < Blacklight::Solr::Repository
    attr_accessor :source, :solr_url

    # Blacklight search_helper has this:
    #
    # def repository_class
    #   blacklight_config.repository_class
    # end
    #
    # def repository
    #   @repository ||= repository_class.new(blacklight_config)
    # end

    # Our application controller over-rides repository_class to point
    # to this class.

    # So... this class needs to handle new() in a CLIO-specific way.

    def initialize(blacklight_config)
      @blacklight_config = blacklight_config
    end

    # ----------------------------------------------------------------
    # Path-based request routing  (app_config: solr_path_routing: true)
    #
    # Blacklight 6 and CLIO address the CLIO Solr core with
    #   select?qt=search                 searches
    #   select?qt=document&id=X          record pages
    # which relies on Solr's legacy qt dispatch.  With routing on, requests
    # use the Blacklight-standard paths instead:
    #   select                           searches (qt dropped)
    #   get?ids=X                        record pages, Solr's built-in
    #                                    real-time get handler
    # Other Solr cores (geo, dlc) and other paths are left untouched.
    #
    # Needs the clio9 configset (config/solr/configsets/clio9), which
    # answers both styles.
    # ----------------------------------------------------------------
    NON_CLIO_SOURCES = %w[geo geo_cul dlc].freeze

    def send_and_receive(path, solr_params = {})
      if solr_path_routing?
        # A SearchBuilder hands back its (cached, mutable) processed params
        # from #to_hash; other callers pass a plain Hash.
        params_hash = solr_params.is_a?(Blacklight::SearchBuilder) ? solr_params.to_hash : solr_params
        if params_hash.respond_to?(:delete)
          qt = params_hash.delete(:qt) || params_hash.delete('qt')
          path = routed_solr_path(path, qt)
          # real-time get returns a normal result list only for "ids"
          if path.to_s == 'get' && !(params_hash.key?(:ids) || params_hash.key?('ids'))
            id = params_hash.delete(:id) || params_hash.delete('id')
            params_hash['ids'] = id if id
          end
        end
      end
      super(path, solr_params)
    end

    def connection
      # Example from Blacklight Wiki:
      # https://github.com/projectblacklight/blacklight/wiki/Solr-Configuration
      # @connection ||= RSolr::Custom::Client.new :user => current_user.id
      # @connection ||= build_connection(@source, @solr_url)
      @connection ||= build_connection
    end

    protected

    def solr_path_routing?
      APP_CONFIG['solr_path_routing'] == true &&
        !NON_CLIO_SOURCES.include?(@blacklight_config.source.to_s)
    end

    # select?qt=document  ->  get      (real-time get)
    # anything else       ->  unchanged (select stays select)
    def routed_solr_path(path, qt)
      return path unless path.to_s == 'select' && qt.to_s == 'document'
      'get'
    end


    def build_connection
      source = @blacklight_config.source

      if source == 'articles' || source == 'library_web'
        begin
          raise 'WRONG'
        rescue => e
          puts e.backtrace.join("\n")
          raise
        end
      end

      url = case source
            when 'geo', 'geo_cul'
              APP_CONFIG['geo_solr_url']
            when 'dlc'
              APP_CONFIG['dlc_solr_url']
            else
              # default to our primary Solr connection.
              connection_config[:url]
      end
      RSolr.connect(connection_config.merge(adapter: connection_config[:http_adapter], url: url))
    end
  end
end
