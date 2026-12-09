#
# Wrapper around Stanford FolioClient
# 
# Get a FolioClient with either of:
#   folio_client = Folio::Client.new()
#   folio_client = Folio::Client.folio_client
# 
# Call the helper methods defined below:
#   Folio::Client.get_user_by_username('sam119')
# 
# Or make direct FOLIO API calls yourself:
#   location_json = Folio::Client.folio_client.get('/locations')
# 
module Folio
  class Client
    
    attr_reader :folio_client
    
    def initialize
      @folio_client ||= Folio::Client.folio_client
    end
  
    def self.get_folio_config
      # app_config should have a FOLIO stanza
      folio_config = APP_CONFIG['folio']
      raise "Cannot find 'folio' config in APP_CONFIG!" if folio_config.blank?
      
      # Return the entire stanza - whatever it holds
      return folio_config
    end
  
    def self.folio_client
      folio_config = get_folio_config
      @folio_client = FolioClient.configure(
        url: folio_config['okapi_url'],
        login_params: { 
          username: folio_config['okapi_username'], 
          password: folio_config['okapi_password']
        },
        okapi_headers: { 
          'X-Okapi-Tenant': folio_config['okapi_tenant'], 
          'User-Agent': 'FolioApiClient'
        },
        timeout: folio_config.key?('okapi_timeout') ? folio_config['okapi_timeout'] : 15
      )
      return @folio_client
    end
    
    # Mimic postman:
    #   {{baseUrl}}/users?query=(username=="sam119*" )
    def self.get_user_by_username(username)
      return nil unless username
      
      @folio_client ||= folio_client
      query = '(username == "' + username + '")'
      json_response = @folio_client.get("/users?query=#{query}")
      first_user = json_response["users"].first
      return first_user
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_user_by_username(#{username}) failed: #{e.class}: #{e.message}")
      nil
    end

    # /circulation/loans?query=(userId==5a05ac92-5512-5f1e-8198-31bcb9bf3397) sortby id
    def self.get_loans_by_user_id(user_id)
      return [] unless user_id
      
      @folio_client ||= folio_client
      query = '(status="Open") and (userId == ' + user_id + ')'
      json_response = @folio_client.get("/circulation/loans?query=#{query}&limit=1000")
      all_open_loans = json_response["loans"]
      return all_open_loans
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_loans_by_user_id(#{user_id}) failed: #{e.class}: #{e.message}")
      []
    end
    
    # /circulation/loans?query=(userId==5a05ac92-5512-5f1e-8198-31bcb9bf3397) sortby id
    def self.get_requests_by_user_id(user_id)
      return [] unless user_id

      @folio_client ||= folio_client
      query = '(status="Open*") and (requesterId == ' + user_id + ')'
      json_response = @folio_client.get("/circulation/requests?query=#{query}&limit=100")
      all_open_requests = json_response["requests"]
      return all_open_requests
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_requests_by_user_id(#{user_id}) failed: #{e.class}: #{e.message}")
      []
    end

    # FOLIO has two kinds of blocks - automated and manual
    #  {{baseUrl}}/automated-patron-blocks/04354620-5852-54e7-93e5-67b8d374528c
    #  {{baseUrl}}/manualblocks?limit=10000&query=(userId==74b140b4-636a-5476-8312-e0d1d4eaaad5)
    # Fetch both, parse each appropriately, sort/uniq the list, return list of string messages
    def self.get_blocks_by_user_id(user_id)
      return [] unless user_id

      @folio_client ||= folio_client

      all_blocks = []

      # Automated
      json_response = @folio_client.get("/automated-patron-blocks/#{user_id}")
      automated_blocks = json_response["automatedPatronBlocks"]
      automated_blocks.each do |block|
        block_message = block["message"]
        all_blocks << block_message unless all_blocks.include?(block_message)
      end

      # Manual
      query = '(userId == ' + user_id + ')'
      json_response = @folio_client.get("/manualblocks?query=#{query}&limit=100")
      manual_blocks = json_response["manualblocks"]
      manual_blocks.each do |block|
        block_message = block["patronMessage"]
        all_blocks << block_message unless all_blocks.include?(block_message)
      end

      return all_blocks
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_blocks_by_user_id(#{user_id}) failed: #{e.class}: #{e.message}")
      []
    end

    
    def self.renew_by_id(user_id:, item_id:)
      raise("Renew Error - missing user id") unless user_id
      raise("Renew Error - missing item id") unless item_id
      
      @folio_client ||= folio_client
      # It's important to keep these as string keys, not symbol keys,
      # or FolioClient will misinterpret them as keyword arguments
      params = { "itemId" => item_id, "userId" => user_id }

      # the error message, if any, is found in different places for different problems
      error_message = nil
      
      begin
        renewal_status = @folio_client.post("/circulation/renew-by-id", params)
      rescue FolioClient::ValidationError => ex
        message = ex.message.sub(/There was a validation problem with the request: /, '')
        json = JSON.parse(message)
        if json and json["errors"]
          error_message = json["errors"].first["message"]
        else
          error_message = ex.message
        end
      rescue => ex
        error_message = ex.message
      end
      
      # If any error-message was set in the rescues above, raise an exception for the caller
      raise error_message if error_message
      
      # A quiet return is a successful renewal
      return
    end


    # def self.delete_request(request_id:)
    #   return nil unless request_id
    #
    #   @folio_client ||= folio_client
    #
    #   path = "/circulation/requests/#{request_id}"
    #
    #   # Deletes aren't yet handled natively by SUL folio_client gem.
    #   # And, with_token_refresh_when_unauthorized() is a private method.
    #   # Do everything ourselves, step by step, using the Faraday connection.
    #   login_params = FolioClient.config.login_params
    #   connection = FolioClient.connection
    #   token = FolioClient::Authenticator.token(login_params, connection)
    #   response = connection.delete(path, nil, { 'x-okapi-token': token })
    # rescue StandardError => e
    #   Rails.logger.error("Folio::Client.delete_request(#{request_id}) failed: #{e.class}: #{e.message}")
    #   nil
    # end

    # Our folio_client_auth_patch.rb initializer adds the 
    # missing delete() method to the FOLIO client
    def self.delete_request(request_id:)
      return nil unless request_id

      @folio_client ||= folio_client
      @folio_client.delete("/circulation/requests/#{request_id}")
      true
    rescue StandardError => e
      Rails.logger.error("Folio::Client.delete_request(#{request_id}) failed: #{e.class}: #{e.message}")
      nil
    end
    
    
      
    # Retrieve a single FOLIO Instance JSON record for a given Voyager Bib ID
    #   {{baseUrl}}/search/instances?query=(hrid="123")&limit=1
    def self.get_instance_by_hrid(hrid)
      return {} unless hrid

      query = '(hrid="' + hrid + '")'
      path = "/search/instances?query=#{query}&limit=1"
      @folio_client ||= folio_client
      folio_response = @folio_client.get(path)
      instances = folio_response['instances']
      if instances.present?
        return instances.first
      else
        return {}
      end
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_instance_by_hrid(#{hrid}) failed: #{e.class}: #{e.message}")
      {}
    end
    
    
    
    def self.get_loan_by_item(item_uuid)
      return [] unless item_uuid
      
      query = 'itemId=="' + item_uuid + '" sortby loanDate/sort.descending'
      path = "/circulation/loans?query=#{query}&limit=1"
      @folio_client ||= folio_client
      folio_response = @folio_client.get(path)
      loan = folio_response['loans'][0]
      # error?
      return {} unless loan
      # success!
      return loan
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_loan_by_item(#{item_uuid}) failed: #{e.class}: #{e.message}")
      {}
    end
    


    # Replacement for Voyager-based circ_status
    # Given a bib id (e.g., 123, the FOLIO Instance HRID),
    # Return a structure of availability statuses,
    #   bib-id (NOT uuid) / holdings-uuid / item-uuid / status-data
    #
    # status-data needs lots of data elements...
    # { 123: {
    #     456: {
    #       789: {
    #         "itemStatus":     "Available",
    #         "itemStatusDate": "2025-05-15T06:45:11.188+00:00"
    #       }
    #     }
    # }
    #
    # Here's what Voyager circ_status returned:
    #     7814714: {
    #       holdLocation: "",
    #       itemLabel: "",
    #       requestCount: 0,
    #       statusCode: 1,
    #       statusDate: "2017-07-27",
    #       statusPatronMessage: ""
    #     }
    #
    # Use Instance-Set - a single call which joins Instance, Holdings, and Items.
    # - we only care about Item-level availability
    # - pay attention to suppresssion status during parsing!
    #   query params only apply to Instance-level suppression.
    #
    # {{baseUrl}} /inventory-view/instance-set?  
    #   instance=false&holdingsRecords=false&items=true&limit=1&
    #   query=( hrid == "12950010" not discoverySuppress=="true" )

    # REPLACED BY get_availability(), below
    # def self.Xget_availability_without_boundwith(bib_id)
    #   return {} unless bib_id
    #
    #   Rails.logger.debug("Folio::Client.get_availability_without_boundwith(#{bib_id})")
    #   availability = {}
    #   availability[bib_id] ||= {}
    #
    #   toggles = 'instance=false&holdingsRecords=false&items=true'
    #   query = '( hrid=="' + bib_id + '" not discoverySuppress=="true" )'
    #   path = "/inventory-view/instance-set?#{toggles}&query=#{query}&limit=1"
    #   @folio_client ||= folio_client
    #   folio_response = @folio_client.get(path)
    #
    #   instance_set = folio_response['instanceSets'][0]
    #
    #   # instance_id = instance_set['id']  # instance UUID - do we need it?
    #
    #   item_list = item_list = instance_set['items']
    #
    #   # Sort items by enum/chron for better user-facing display
    #   item_list = item_list.sort_by { |item| self.natural_sort_key(item) }
    #
    #   # For any items which are checked-out,
    #   # we need to find out the patron and due-date.
    #   checked_out_items = []
    #
    #   item_list.each do |item|
    #
    #     # Is this Item suppressed?  Skip it.
    #     next if item['discoverySuppress']
    #
    #     # get UUID of Holding, create empty hash (if needed)
    #     holding_id = item['holdingsRecordId']
    #     availability[bib_id][holding_id] ||= {}
    #
    #     # get the UUID of this item, create empty hash
    #     item_id = item['id']
    #     availability[bib_id][holding_id][item_id] ||= {}
    #
    #     # Now, finally, gather the data elements we care about
    #     availability[bib_id][holding_id][item_id]['itemStatus'] = item['status']['name']
    #     availability[bib_id][holding_id][item_id]['itemStatusDate'] = item['status']['date']
    #     availability[bib_id][holding_id][item_id]['itemLabel'] = self.build_item_label(item)
    #
    #
    #     checked_out_items << item_id if (item['status']['name'] == 'Checked out')
    #   end
    #
    #   # For checked-out items we need loan details
    #   # - patron-name for any status patron check-outs, due-date, etc.
    #   item_loans = get_item_loans(checked_out_items)
    #
    #   # Add loan-related details for any checked-out items
    #   availability = add_loan_details(availability, item_loans)
    #
    #   return availability
    # rescue StandardError => e
    #   Rails.logger.error("get_availability_without_boundwith(#{bib_id}) failed: #{e.class}: #{e.message}")
    #   {}
    # end


    # Replacement for Voyager-based circ_status, now includes bound-withs
    def self.get_availability(bib_id)
      return {} unless bib_id

      Rails.logger.debug("Folio::Client.get_availability(#{bib_id})")
      availability = { bib_id => {} }

      # 1. Fetch instance-set (normal holdings/items)
      instance_set = fetch_instance_set(bib_id)
      return {} unless instance_set
      # instance_items = fetch_instance_items(bib_id)
      regular_items = instance_set['items'] || []

      # 2. Collect holding IDs for bound-with lookup
      # holding_ids = instance_items.map { |it| it['holdingsRecordId'] }.compact.uniq
      all_holdings = instance_set['holdingsRecords'] || []
      all_holding_ids = all_holdings.map { |holding| holding['id']}

      # 3. Supplement with any bound-with items
      # bound_with_items = fetch_bound_with_items(holding_ids)
      bound_with_items = fetch_bound_with_items(all_holding_ids)

      # 4. Combine both item sets (regular + bound-with)
      all_items = (regular_items + bound_with_items)
                    .uniq { |it| it['id'] } # deduplicate by item UUID
                    .sort_by { |item| natural_sort_key(item) }

      # 5. Collect checked-out/available items to get loan details
      checked_out_items = []
      available_items = []

      all_items.each do |item|
        next if item['discoverySuppress']

        holding_id = item['holdingsRecordId']
        item_id    = item['id']

        availability[bib_id] ||= {}
        availability[bib_id][holding_id] ||= {}
        availability[bib_id][holding_id][item_id] ||= {}

        status = item['status'] || {}
        availability[bib_id][holding_id][item_id]['itemStatus']     = status['name']
        availability[bib_id][holding_id][item_id]['itemStatusDate'] = status['date']
        availability[bib_id][holding_id][item_id]['itemLabel']      = build_item_label(item)

        checked_out_items << item_id if status['name'] == 'Checked out'
        available_items << item_id if status['name'] == 'Available'
      end

      # 6. Fetch and merge loan details
      item_loans = get_item_loans(checked_out_items)
      item_checkins = get_item_checkins(available_items)
      add_loan_details(availability, item_loans, item_checkins)

      Rails.logger.debug("Folio::Client.get_availability(#{bib_id}) returning: #{availability}")

      return availability
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_availability(#{bib_id}) failed: #{e.class}: #{e.message}")
      {}
    end

    # -------------------------------------------------------------------
    # Helpers
    # -------------------------------------------------------------------

    # Use /inventory-view/instance-set for standard holdings/items
    def self.fetch_instance_set(bib_id)
      toggles = 'instance=false&holdingsRecords=true&items=true'
      query   = "( hrid==\"#{bib_id}\" not discoverySuppress==\"true\" )"
      path    = "/inventory-view/instance-set?#{toggles}&query=#{query}&limit=1"

      @folio_client ||= folio_client
      response = @folio_client.get(path)
      instance_set = response.dig('instanceSets', 0)
      return instance_set
      # raise
      # instance_set ? instance_set['items'] || [] : []
    rescue StandardError => e
      Rails.logger.error("Folio::Client.fetch_instance_set(#{bib_id}) failed: #{e.class}: #{e.message}")
      nil
    end

    # Fetch bound-with parts and resolve their item records
    def self.fetch_bound_with_items(holding_ids)
      return [] if holding_ids.empty?

      @folio_client ||= folio_client
      all_bound_with_items = []
      
      holding_ids.each do |holding_id|
        # Lookup bound-with parts for this holding
        holding_query = "holdingsRecordId==#{holding_id}"
        bw_path = "/inventory-storage/bound-with-parts?query=#{holding_query}"
        bw_response = @folio_client.get(bw_path)
        parts = bw_response['boundWithParts'] || []
        next if parts.blank?

        parts.each do |part|
          item_id = part['itemId']
          next if item_id.blank?

          # Retrieve the item record
          item_query = "id==#{item_id}"
          items_path = "/item-storage/items?query=#{item_query}"
          items_resp = @folio_client.get(items_path)
          items = items_resp['items'] || []
          next if items.blank?

          item = items.first
          # record the bound-with holding here, not the primary holding
          item['holdingsRecordId'] = holding_id

          all_bound_with_items << item
        end
        
      end

      all_bound_with_items
    rescue StandardError => e
      Rails.logger.error("Folio::Client.fetch_bound_with_items(#{holding_ids}) failed: #{e.class}: #{e.message}")
      []
    end



    def self.add_loan_details(availability, loans_by_item, checkins_by_item)
      # loans_by_item: { itemId => { 'dueDate' => ..., 'borrower' => ..., ... } }
      availability.each do |instance_id, holdings|
        holdings.each do |holding_id, items|
          items.each do |item_id, item_data|
            if loans_by_item.key?(item_id)
              loan = loans_by_item[item_id]
              item_data['loanDueDate'] = loan['dueDate']
              item_data['loanPatronGroup'] = loan['patronGroupAtCheckout']['name']
              
              # ONLY IF the patron-group is a STATUS PATRON GROUP,
              # THEN record the First/Last names
              # (NEVER for regular human patrons)
              status_patron_patron_groups = [
                'Avery ILUO',
                'Indefinite',
                'Missing',
                'ReCAP Facility Indefinite',
                'Resource Sharing'
              ]
              if status_patron_patron_groups.include?(item_data['loanPatronGroup'])
                item_data['loanPatronName'] = [
                  loan.dig('borrower', 'lastName').to_s.strip,
                  loan.dig('borrower', 'firstName').to_s.strip
                ].join(' ').strip
              end
            end
            if checkins_by_item.key?(item_id)
              checkin = checkins_by_item[item_id]
              item_data['returnDate'] = checkin['returnDate']              
            end
          end
        end
      end
      availability
    end


    def self.get_item_loans(item_id_list)
      return {} if item_id_list.blank?

      # If called with a single Item ID
      item_id_list = Array(item_id_list)
      @folio_client ||= folio_client
      all_loans = []

      # Process IDs in batches of 10
      item_id_list.each_slice(10) do |batch|
        item_query_clause = batch.map { |id| "itemId==#{id}" }.join(" or ")
        query = "(status=\"Open\" and ( #{item_query_clause} ) )"
        path = "/circulation/loans?query=#{query}&limit=1000"

        folio_response = @folio_client.get(path)
        loans = folio_response['loans'] || []
        all_loans.concat(loans)
      end
      
      # Convert to hash keyed by itemId
      loans_by_item = {}
      all_loans.each { |loan| loans_by_item[loan['itemId']] = loan }

      loans_by_item
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_item_loans(#{item_id_list}) failed: #{e.class}: #{e.message}")
      {}
    end

    def self.get_item_checkins(item_id_list)
      return {} if item_id_list.blank?
      item_id_list = Array(item_id_list)
      @folio_client ||= folio_client
      all_loans = []

      item_id_list.each_slice(10) do |batch|
        item_query_clause = batch.map { |id| "itemId==#{id}" }.join(" or ")
        query = "(status=\"Closed\" and (#{item_query_clause}))"
        path = "/circulation/loans?query=#{query}&orderBy=returnDate&order=desc&limit=1000"
        folio_response = @folio_client.get(path)
        loans = folio_response['loans'] || []
        all_loans.concat(loans)
      end

      checkins_by_item = {}
      all_loans.each do |loan|
        checkins_by_item[loan['itemId']] ||= loan
      end
      checkins_by_item
    rescue StandardError => e
      Rails.logger.error("Folio::Client.get_item_checkins(#{item_id_list}) failed: #{e.class}: #{e.message}")
      {}
    end


    def self.natural_sort_key(item)
      enumeration = item['enumeration'].to_s
      chronology  = item['chronology'].to_s
      enum_chron  = "#{enumeration} #{chronology}".strip.downcase

      # Split into numeric and non-numeric parts
      parts = enum_chron.split(/(\d+)/)

      parts.map do |part|
        if part =~ /^\d+$/
          part.to_i   # numeric chunk → integer
        else
          part        # non-numeric chunk → string
        end
      end
    end


    # Voyager itemLabel was:
    #     itemLabel = [
    #       item['ITEM_ENUM'],
    #       item['CHRON'],
    #       item['YEAR'],
    #       item['CAPTION'],
    #       item['FREETEXT']
    #     ].reject(&:blank?).join(' ')
    #
    # FOLIO has the following fields under "Enumeration Data" in Inventory:
    #     - Display summary
    #     - Enumeration
    #     - Chronology
    #     - Volume
    #     - Year, caption
    # But I need examples with data to see how they would look
    def self.build_item_label(item)
      enumeration      = item['enumeration'].to_s.strip
      chronology       = item['chronology'].to_s.strip
      year_caption_raw = item['yearCaption']
      volume           = item['volume'].to_s.strip
      display_summary  = item['displaySummary'].to_s.strip

      # yearCaption may be an array or a single string
      year_caption = if year_caption_raw.is_a?(Array)
                       year_caption_raw.compact.map(&:to_s).join(' ')
                     else
                       year_caption_raw.to_s
                     end

      # Build label from non-empty fields
      [enumeration, chronology, year_caption, volume, display_summary]
        .reject(&:empty?)
        .join(' ')
    end



    # # BEGIN DEAD CODE
    #
    #
    # # Replacement for Voyager-based circ_status
    # # Given a bib id (e.g., 123),
    # # Return a structure of availability statuses,
    # #   bib-id (NOT uuid) / holdings-uuid / item-uuid / status-data
    # # status-data so far is the item-status and date - but this can
    # # be expanded as needed
    # # { 123: {
    # #     456: {
    # #       789: {
    # #         "itemStatus":     "Available",
    # #         "itemStatusDate": "2025-05-15T06:45:11.188+00:00"
    # #       }
    # #     }
    # # }
    # # We'll build this up in a series of item-specific API calls, because
    # # FOLIO shortcut API endpoints often don't return clean raw data,
    # # only pre-processed opinionated display-oriented fields.
    # # Docs: https://docs.folio.org/docs/platform-essentials/item-status/itemstatus/
    # def self.get_availability_old(bib_id)
    #   return {} unless bib_id
    #
    #   Rails.logger.debug("entered get_availability(#{bib_id})")
    #   availability = {}
    #
    #   # First, fetch the FOLIO Instance
    #   instance = self.get_instance_by_hrid(bib_id)
    #   # If not found in FOLIO, return our empty availability data
    #   return availability unless instance
    #
    #   # Our instance-level key will be the MARC 001 Bib ID - NOT the FOLIO UUID
    #   availability[bib_id] = {}
    #
    #   # Next, get the list of holdings
    #   Rails.logger.debug("calling get_holdings_by_instance()...")
    #   holdings = self.get_holdings_by_instance(instance['id'])
    #   Rails.logger.debug("done.  #{holdings.size} total holdings.")
    #
    #   Rails.logger.debug("calling get_items_by_holding() for each holding...")
    #   holdings.each do |holding|
    #     holding_id = holding['id']
    #     availability[bib_id][holding_id] = {}
    #
    #     items = self.get_items_by_holding(holding_id)
    #     items.each do |item|
    #       item_id = item['id']
    #       availability[bib_id][holding_id][item_id] = {}
    #
    #       # Now, finally, gather the data elements we care about
    #       availability[bib_id][holding_id][item_id]['itemStatus'] = item['status']['name']
    #       availability[bib_id][holding_id][item_id]['itemStatusDate'] = item['status']['date']
    #     end
    #
    #   end
    #   Rails.logger.debug("done.")
    #
    #   Rails.logger.debug("returning from get_availability(#{bib_id})")
    #   return availability
    # end
    #
    #
    # # Retrieve a list of FOLIO Holdings JSON records for a given FOLIO Instance UUID
    # #   {{baseUrl}}/holdings-storage/holdings?query=(instanceId == "c3cf979d-3562-5cce-b130-88d36f4a99c6")
    # #  not discoverySuppress=="true"
    # def self.get_holdings_by_instance(instance_uuid)
    #   return [] unless instance_uuid
    #
    #   query = '(instanceId=="' + instance_uuid + '" not discoverySuppress=="true")'
    #   path = "/holdings-storage/holdings?query=#{query}&limit=1000"
    #   @folio_client ||= folio_client
    #   folio_response = @folio_client.get(path)
    #   holdings = folio_response['holdingsRecords']
    #   # error?
    #   return {} unless holdings
    #   # success!
    #   return holdings
    # end
    #
    # # Retrieve a list of all FOLIO Item JSON records for a given FOLIO Holding UUID
    # # {{baseUrl}}/inventory/items-by-holdings-id?
    # #     query=(holdingsRecordId=="d91b5d2a-d4f6-57f6-9108-35965f9fbf32")
    # def self.get_items_by_holding(holding_uuid)
    #   return nil unless holding_uuid
    #
    #   query = '(holdingsRecordId=="' + holding_uuid + '" )'
    #   path = "/inventory/items-by-holdings-id?query=#{query}&limit=1000"
    #   @folio_client ||= folio_client
    #   folio_response = @folio_client.get(path)
    #
    #   items = folio_response['items']
    #
    #   # Sort items by enum/chron for better user-facing display
    #   items = items.sort_by { |item| self.natural_sort_key(item) }
    #
    #   # remove any suppressed items
    #   items.reject! { |item| item['discoverySuppress'] == true }
    #
    #   # (1) Sometimes a FOLIO Item Status is just not very clear to patrons,
    #   # rewrite to a more understandable label
    #   item_status_replacements = {
    #     'Aged to lost'  =>  'Unavailable'
    #   }
    #
    #   # (2) Replace "Checked Out" item status with User Last/First Name,
    #   #     if user is a status patron (first/last names form a message to users)
    #   status_patron_patron_groups = [
    #     'Avery ILUO',
    #     'Indefinite',
    #     'Missing',
    #     'ReCAP Facility Indefinite',
    #     'Resource Sharing'
    #   ]
    #   # (3) For some item statuses, append the item-status-date to the display string
    #   item_status_append_date = [
    #     'Aged to lost'
    #   ]
    #
    #   # No, prefix with enum/chron for ANYTHING other than 'Available'
    #   # # (4) For some patron group check-outs, prepend the item enum/chron to the display string
    #   # patron_groups_prepend_enum_chron = [
    #   #   'Indefinite'
    #   # ]
    #
    #   # Consider each Item, rewrite item status names if appropriate
    #   items.each do |item|
    #     folio_item_status = item['status']['name']
    #
    #     # (1) simple replacements
    #     if item_status_replacements.include?(folio_item_status)
    #       item['status']['name'] = item_status_replacements[folio_item_status]
    #     end
    #
    #     # (2) status patron replacements
    #     if folio_item_status == 'Checked out'
    #       loan = self.get_loan_by_item(item['id'])
    #       loan_patron_group = loan['patronGroupAtCheckout']['name']
    #       if status_patron_patron_groups.include?(loan_patron_group)
    #         item['status']['name'] = loan['borrower']['lastName'].to_s + loan['borrower']['firstName'].to_s
    #
    #         # # (4) For some patron group check-outs, prepend the item enum/chron to the display string
    #         # if patron_groups_prepend_enum_chron.include?(loan_patron_group)
    #         #   enum  = item['enumeration'] || ''
    #         #   chron = item['chronology'] || ''
    #         #   enum_chron = "#{enum} #{chron}".strip
    #         #   if enum_chron.present?
    #         #     item['status']['name'] = "#{enum_chron} #{item['status']['name']}"
    #         #   end
    #         # end
    #
    #       end
    #     end
    #
    #     # (3) append item-status-date, for certain item statuses
    #     if item_status_append_date.include?(folio_item_status)
    #       item_status_date = item['status']['date']
    #       if item_status_date and item_status_date.start_with?(/^\d\d\d\d-\d\d-\d\d/)
    #         item['status']['name'] = item['status']['name'] + ' ' + item_status_date.gsub(/T.*/, '')
    #       end
    #     end
    #
    #     # For ANY non-"Available" status,
    #     # if there is enum/chron data, use it to prefix the status
    #     if folio_item_status != 'Available'
    #       enum  = item['enumeration'] || ''
    #       chron = item['chronology']  || ''
    #       enum_chron = "#{enum} #{chron}".strip
    #       if enum_chron.present?
    #         item['status']['name'] = "#{enum_chron} #{item['status']['name']}"
    #       end
    #     end
    #
    #     # No, not requested at this time
    #     # # For some item statuses, pre-append the item enum/chron to the display string
    #     # if item_status_prepend_enum_chron.include?(folio_item_status)
    #     #   enum  = item['enumeration'] || ''
    #     #   chron = item['chronology'] || ''
    #     #   enum_chron = "#{enum} #{chron}".strip
    #     #   if enum_chron.present?
    #     #     item['status']['name'] = "#{enum_chron} #{item['status']['name']}"
    #     #   end
    #     # end
    #
    #   end
    #
    #   # error?
    #   return {} unless items
    #   # success!
    #   return items
    # end
    #
    #
    #
    # # END DEAD CODE


  end

end


