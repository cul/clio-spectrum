# To have accumulatoress to various built-in logic
# for pulling things out of MARC21, like `marc_languages`
require 'traject/macros/marc21_semantics'
extend  Traject::Macros::Marc21Semantics

# To have accumulatoress to the traject marc format/carrier classifier
require 'traject/macros/marc_format_classifier'
extend Traject::Macros::MarcFormats

# Columbia's local format classification rules
extend FormatMacro


# require 'traject/macros/marc21'
# extend  Traject::Macros::Marc21
require 'traject/indexer'
require 'traject/macros/marc21'

require 'traject_utility'

# # Try U.Mich's more detailed format classifier
# require 'traject/umich_format'
# extend Traject::UMichFormat::Macros

# shortcuts
Marc21 = Traject::Macros::Marc21
MarcFormats = Traject::Macros::MarcFormats

bibs = 0
lookups = 0

ATOZ = ('a'..'z').to_a.join('')

# # Authority counter variables
# author_variant_count = 0
# subject_variant_count = 0
# geo_variant_count = 0

# Pre-load translation maps once, not once per record
country_map = Traject::TranslationMap.new('country_map')
callnumber_map = Traject::TranslationMap.new('callnumber_map')

# # DEBUGGING
# each_record do |record, context|
#   # --- read all records but do no indexing
#   # context.skip!("bib #{record['001'].value}")
#   # --- read & skip all records except for a specific bib
#   # if record['001'].value != '402647'
#   #   context.skip!
#   # end
# end

# Not thread safe
# # Set any local variables to be used repeatedly in below logic
# recap_location_code = ''
# recap_location_name = ''
#
# each_record do |record, _context|
#   # SCSB ReCAP - re-set the value for each record
#   first_location_code = Marc21.extract_marc_from(record, '852b', first: true).first
#   if first_location_code.present? && first_location_code.match(/^scsb/)
#     recap_location_code = first_location_code
#     recap_location_name = TrajectUtility.recap_location_code_to_name(recap_location_code)
#   end
#   # broken during multi-threaded indexing
#   # # Reset authorities counter variables for each new record
#   # author_variant_count = 0
#   # subject_variant_count = 0
#   # geo_variant_count = 0
# end

# Our old version of traject doesn't yet have the built-in 'strip' macro,
# so do this ourselves
# to_field 'id', extract_marc('001', first: true)
to_field 'id', extract_marc('001', first: true) do |_record, accumulator|
  accumulator.first.strip!
end


to_field 'marc_display', serialized_marc(format: 'xml')

# This calculates a single timestamp and applies it to all records
# to_field "marc_dt", literal(Time.now.utc.iso8601)
# This calculates a timestamp for each record as it is processed
to_field 'marc_dt' do |_record, accumulator|
  accumulator << Time.now.utc.iso8601
end

# to_field "text", extract_all_marc_values(from: '050', to: '850')
to_field 'text', extract_all_marc_values(from: '010', to: '852') do |record, accumulator|
  extra_fields = []

  # 856$z - Electronic Location and Access / Public note
  extra_fields << Marc21.extract_marc_from(record, '856z')
  # 876$a - Item UUID
  extra_fields << Marc21.extract_marc_from(record, '876a')
  # 876$p - Barcode
  extra_fields << Marc21.extract_marc_from(record, '876p')
  # 876$x - CGD, or, bound-with barcode
  extra_fields << Marc21.extract_marc_from(record, '876x')
  # 891$c, $a, $e - Donor Info ('Gift', donor name, donor code)
  extra_fields << Marc21.extract_marc_from(record, '891cdae')
  # 948$A-Z - Processing Information
  extra_fields << Marc21.extract_marc_from(record, "948#{ATOZ}")
  # 955 - EBSCO HLM details (resource type and marc source)
  extra_fields << Marc21.extract_marc_from(record, '955a2')
  # 960$f - Invoice Number
  extra_fields << Marc21.extract_marc_from(record, '960f')
  # 960$u - Fund Code
  extra_fields << Marc21.extract_marc_from(record, '960u')
  # 965$a - Collection Description
  extra_fields << Marc21.extract_marc_from(record, '965a')
  # 992$a - Normalized Location Name (location facet term)
  extra_fields << Marc21.extract_marc_from(record, '992a')
  # 997$a - Law Holding Note - and CLIO Acquisition Date
  extra_fields << Marc21.extract_marc_from(record, '997a')
  # 999$i - FOLIO Instance and Item UUIDs
  extra_fields << Marc21.extract_marc_from(record, '999i')

  accumulator << extra_fields.flatten.join(' ')
end

to_field 'author_txt', extract_marc('100abcdjq:110abcdjq:111abcdjq', trim_punctuation: false)
to_field 'author_addl_txt', extract_marc('700abcdjq:710abcdjq:711abcdjq', trim_punctuation: false)
to_field 'author_facet', extract_marc("100abcdq:110abcdfgjklnpqtu:111acdefgklnpqtu:700abcdq:710abcdfgjklnpqtu:711acdefgklnpqtu", trim_punctuation: true, alternate_script: false) do |record, accumulator|
  # doubled space chars are preventing facet values from merging
  accumulator.map! {|v| v.squish}
end
to_field 'author_display', extract_marc("100abcdq:110abcdfgjklnpqtu:111acdefgjklnpqtu", trim_punctuation: true, alternate_script: false)
to_field 'author_vern_display', extract_marc("100abcdq:110abcdfgjklnpqtu:111acdefgjklnpqtu", trim_punctuation: true, alternate_script: :only)
to_field 'author_sort', marc_sortable_author

# Using the same author forms as used for author_facet,
# lookup each value to get a
to_field 'author_variant_txt' do |record, accumulator|
  # fetch all author forms from the various MARC fields
  author_fields = "100abcdq:110#{ATOZ}:111#{ATOZ}:700abcdq:710#{ATOZ}:711#{ATOZ}"
  all_authors = Marc21.extract_marc_from(record, author_fields, trim_punctuation: true, alternate_script: false).flatten.uniq

  # Lookup variants for each author
  # (Lookup each author, in one-by-one single-param queries?
  #  Or join all authors terms w/OR into a single giant Solr query?
  #  For now, try simple single-term queries. Individually faster, and maybe better caching?)
  all_variants = []
  all_authors.each do |author|
    all_variants << lookup_variants(author)
  end

  all_variants.flatten.uniq.each do |variant|
    # author_variant_count += 1
    accumulator << variant
  end
end

to_field 'title_txt', extract_marc('245afknp', trim_punctuation: false, alternate_script: true)
to_field 'title_display', extract_marc('245abfhknp', trim_punctuation: true, alternate_script: false)
to_field 'title_vern_display', extract_marc('245abfhknp', trim_punctuation: true, alternate_script: :only)
to_field 'title_filing_txt', extract_marc_filing_version('245a')
to_field 'title_filing_full_txt', extract_marc_filing_version('245ab')
to_field 'subtitle_txt', extract_marc('245b', trim_punctuation: true, alternate_script: true)
to_field 'title_first_facet', marc_sortable_title do |_record, accumulator|
  accumulator.map! do |title|
    if title.strip.first =~ /\d/
      '0-9'
    else
      title.strip.first.upcase
    end
  end
end
to_field 'title_addl_txt', extract_marc("245abnps:130#{ATOZ}:240abcdefgklmnopqrs:210ab:222ab:242abnp:243abcdefgklmnopqrs:246abcdefgnp:247abcdefgnp:505t:780#{ATOZ}:785#{ATOZ}:700gklmnoprst:710fgklmnopqrst:711fgklnpst:730abcdefgklmnopqrst:740anp", trim_punctuation: false, alternate_script: true)

# NEXT-2029 - records not found in "series" text search
# to_field 'title_series_txt', extract_marc("830#{ATOZ}", trim_punctuation: true, alternate_script: true)
# to_field 'title_series_display', extract_marc("830#{ATOZ}", trim_punctuation: true, alternate_script: false)
to_field 'title_series_txt', extract_marc("490alvx3:800#{ATOZ}:810#{ATOZ}:811#{ATOZ}:830#{ATOZ}:840ahv", trim_punctuation: true, alternate_script: true)
to_field 'title_series_display', extract_marc("490alvx3:800#{ATOZ}:810#{ATOZ}:811#{ATOZ}:830#{ATOZ}:840ahv", trim_punctuation: true, alternate_script: false)

to_field 'title_sort', marc_sortable_title do |_record, accumulator|
  accumulator.map! { |title| title.strip.gsub(/[^[:word:]\s]/, '').downcase }
end

# to_field 'subject_txt', extract_marc("600#{ATOZ}:610#{ATOZ}:611#{ATOZ}:630#{ATOZ}:648#{ATOZ}:650#{ATOZ}:651#{ATOZ}:653aa:654#{ATOZ}:655#{ATOZ}", trim_punctuation: true, alternate_script: true)

to_field 'subject_txt', extract_marc("600#{ATOZ}:610#{ATOZ}:611#{ATOZ}:630#{ATOZ}:648#{ATOZ}:650#{ATOZ}:651#{ATOZ}:653#{ATOZ}:654#{ATOZ}:655#{ATOZ}", trim_punctuation: true, alternate_script: true) do |record, accumulator|
  
  subject_tags = [ '600', '610', '611', '630', '648', '650', '651', '653', '654', '655' ]
  record.each_by_tag( subject_tags ) do |datafield|
    locally_prefered_subject_found = false
    subject_nnc = ''
    datafield.map do |subfield|
      # build up the full subject, subfield-by-subfield.
      # we don't know until we're through if we replaced any of them.
      subfield_value = Marc21.trim_punctuation(subfield.value)
      subject_nnc = subject_nnc + ' ' + (LOCAL_SUBJECTS[subfield_value] || subfield_value)

      # flag for if any loc headings were replaced by locally preferred headings
      locally_prefered_subject_found = true if LOCAL_SUBJECTS[subfield_value]
    end

    # if we found any subject within this datafield that we could replace, 
    # then add the local NNC subject string to our index field
    accumulator << subject_nnc.strip! if locally_prefered_subject_found
  end
end

# \/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\/\
# NEXT-1601 - If we have a local NNC preferred term, use it instead of the LOC term
# to_field 'subject_topic_facet', extract_marc('600abcdq:600x:610ab:610x:611ab:611x:630a:630x:650a:650x:651x:655x', trim_punctuation: true, alternate_script: false)
to_field 'subject_topic_facet' do |record, accumulator|
  subject_fields = '600abcdq:600x:610ab:610x:611ab:611x:630a:630x:650a:650x:651x:655x'
  all_subjects = Marc21.extract_marc_from(record, subject_fields, trim_punctuation: true, alternate_script: false).flatten.uniq
  all_subjects.each do |subject|
    accumulator << (LOCAL_SUBJECTS[subject] || subject)
  end
end

to_field 'subject_era_facet', extract_marc('600y:610y:611y:630y:650y:651y:655y', trim_punctuation: true, alternate_script: false)
to_field 'subject_geo_facet', extract_marc('600z:610z:611z:630z:650z:651a:651z:655z', trim_punctuation: true, alternate_script: false)
to_field 'subject_form_facet', extract_marc('600v:610v:611v:630v:650v:651v:655ab:655v', trim_punctuation: true, alternate_script: false)
to_field 'subject_form_txt', extract_marc('600v:610v:611v:630v:650v:651v:655ab:655v', trim_punctuation: true, alternate_script: false)

# Lookup subject variants, using the same subject terms as used for subject_topic_facet,
to_field 'subject_variant_txt' do |record, accumulator|
  # fetch all subject (topic) forms from the various MARC fields, but no sub-division 'x'
  subject_fields = '600abcdq:610ab:611ab:630a:650a'
  all_subjects = Marc21.extract_marc_from(record, subject_fields, trim_punctuation: true, alternate_script: false).flatten.uniq

  # Lookup variants for each subject
  all_variants = []
  all_subjects.each do |subject|
    all_variants << lookup_variants(subject)
  end

  all_variants.flatten.uniq.each do |variant|
    # subject_variant_count += 1
    accumulator << variant
  end
end

# 781z - geographic subfield divisions, need the value as query into authorities solr
# "For single subfield specifications, you force concatenation by
#  repeating the subfield specification""
to_field 'geo_subdivision_txt', extract_marc('600zz:610zz:611zz:630zz:650zz:651zz:655zz', trim_punctuation: true)

# Geo is tricky.
# A Geo term in the Bib record might look like this:
#    651 _0 ǂa Mumbai (India)
# Or like this (in 'subdivision' format):
#    6XX XX ... ǂz India ǂz Mumbai
# The Authority record (indexed to the Authorites Solr) will have multiple forms, e.g:
#    151 __ ǂa Mumbai (India)
#    451 __ ǂa Asumumbay (India)
#    551 __ ǂa Bombay (India)
#    781 _0 ǂz India ǂz Mumbai
# We need enable matches via either the Authority 151 or the Authority 781.
# So we need to index our bib fields both as singletons and as concatenations.
to_field 'geo_variant_txt' do |record, accumulator|
  geo_terms = '600z:610z:611z:630z:650z:651a:651z:655z'
  geo_subdivs = '600zz:610zz:611zz:630zz:650zz:651zz:655zz'
  geo_fields = "#{geo_terms}:#{geo_subdivs}"
  all_geo = Marc21.extract_marc_from(record, geo_fields, trim_punctuation: true, alternate_script: false).flatten.uniq

  # Lookup variants for each geo entry
  all_variants = []
  all_geo.each do |geo|
    all_variants << lookup_variants(geo)
  end

  all_variants.flatten.uniq.each do |variant|
    # geo_variant_count += 1
    accumulator << variant
  end
end

to_field 'pub_place_display', extract_marc('260a:264a', trim_punctuation: true, alternate_script: false)
to_field 'pub_name_display', extract_marc('260b:264b', trim_punctuation: true, alternate_script: false)
to_field 'pub_year_display', extract_marc('260c:264c', trim_punctuation: true, alternate_script: false)
to_field 'pub_place_txt', extract_marc('260a:264a', trim_punctuation: true, alternate_script: false)
to_field 'pub_name_txt', extract_marc('260b:264b', trim_punctuation: true, alternate_script: false)
to_field 'pub_year_txt', extract_marc('260c:264c', trim_punctuation: true, alternate_script: false)

to_field 'pub_date_txt', marc_publication_date(estimate_tolerance: 100)

to_field 'pub_country_facet' do |record, accumulator|
  if record['008']
    value = record['008'].value[15..17]
    next unless value
    # Need to pre-process country code to strip spaces, etc. before table lookup.
    country = country_map[value.gsub(/[^a-z]/, '')]
    # country may be string ("Peru") or array (["Canada", "Canada - Alberta"]),
    # support either with: .concat( Array(X) )
    accumulator.concat(Array(country))
  end
end

to_field 'language_facet', extract_marc('008[35-37]:041a:041d', translation_map: 'language_map')

# Rails rewrite of Columbia format classificaiton rules from the original Perl
# (found in lib/format_macro.rb)
to_field 'format', columbia_format

to_field 'lc_1letter_facet', extract_marc('990a') do |_record, accumulator|
  accumulator.map! do |value|
    # Traject::TranslationMap.new("callnumber_map")[value.first]
    callnumber_map[value.first]
  end
end
to_field 'lc_2letter_facet', extract_marc('990a', translation_map: 'callnumber_full_map')
to_field 'lc_subclass_facet', extract_marc('990a', translation_map: 'callnumber_full_map')

# redundant with "id" - drop this field
# to_field 'clio_id_display', extract_marc('001', first: true, trim_punctuation: true)

to_field 'acq_dt' do |record, accumulator|
  Marc21.extract_marc_from(record, '997a', trim_punctuation: true).each do |tag997a|
    # Acquisition Date ("Recently Added") should look like:  2017-08-20T00:00:00.000Z
    if tag997a =~ /[\d\-]+T[\d\:\.]+Z/
      accumulator << tag997a 
    end
  end
end

to_field 'source_facet', extract_marc('995a', trim_punctuation: true)
to_field 'source_display', extract_marc('995a', trim_punctuation: true)

to_field 'repository_facet', extract_marc('996a', trim_punctuation: true)
to_field 'repository_display', extract_marc('996a', trim_punctuation: true)

# to_field 'boost_exact', extract_marc('999a', trim_punctuation: true)
to_field 'boost_exact' do |record, accumulator|
  bib_key = Marc21.extract_marc_from(record, '001', first: true, trim_punctuation: true).first
  boost_terms = lookup_boosts(bib_key)
  boost_terms.each do |term|
    accumulator << term
  end
end

# Removed 10/2019 in NEXT-1590, use marc_display_field restrictions instead
# to_field 'database_restrictions_display', extract_marc('506a', trim_punctuation: false)
to_field 'database_discipline_facet', extract_marc('967a', translation_map: 'database_discipline_map')
to_field 'database_resource_type_facet', extract_marc('966a', translation_map: 'database_resource_type_map')

to_field 'summary_display', extract_marc("520#{ATOZ}", trim_punctuation: false)

# Searchable ISBN: consider both the 020a and 020z, as 10- or 13-digit
to_field 'isbn_txt', extract_marc('020az', separator: nil) do |_record, accumulator|
  original = accumulator.dup
  accumulator.map! { |isbn| StdNum::ISBN.allNormalizedValues(isbn) }
  accumulator << original
  accumulator.flatten!
  accumulator.uniq!
end

# Displayed ISBN - only the primary 020a, cleaned but otherwise as-given
ISBN_CLEAN = /([\- \d]*[X\d])/
to_field 'isbn_display', extract_marc('020a') do |_record, accumulator|
  accumulator.map! do |isbn|
    if clean_isbn = isbn.match(ISBN_CLEAN)
      clean_isbn[1]
    end
  end
end

ISSN_CLEAN = /(\d{4}-\d{3}[X\d])/

to_field 'issn_txt', extract_marc('022a:022l:022y:775x:776x') do |_record, accumulator|
  accumulator.map! do |issn|
    if clean_issn = issn.match(ISSN_CLEAN)
      clean_issn[1]
    end
  end
end
to_field 'issn_display', extract_marc('022a') do |_record, accumulator|
  accumulator.map! do |issn|
    if clean_issn = issn.match(ISSN_CLEAN)
      clean_issn[1]
    end
  end
end

to_field 'lccn_display', extract_marc('010a', trim_punctuation: true)
to_field 'lccn_txt', extract_marc('010a:010z', trim_punctuation: true)

OCLC_CLEAN = /^\(OCoLC\)[^0-9A-Za-z]*([0-9A-Za-z]*)[^0-9A-Za-z]*$/

to_field 'oclc_txt', extract_marc('035a') do |_record, accumulator|
  accumulator.map! do |oclc|
    if clean_oclc = oclc.match(OCLC_CLEAN)
      clean_oclc[1]
    end
  end
end
to_field 'oclc_display', extract_marc('035a') do |_record, accumulator|
  accumulator.map! do |oclc|
    if clean_oclc = oclc.match(OCLC_CLEAN)
      clean_oclc[1]
    end
  end
end

to_field 'full_publisher_display', extract_marc("260#{ATOZ}:264#{ATOZ}", trim_punctuation: false, alternate_script: false)

# LOCATION_CALL_NUMBER = /^(.*)\|DELIM\|.*/
CALL_NUMBER_ONLY = /^.* \>\> (.*)\|DELIM\|.*/

# Local field 992 is created by the exract processing.
# $b is a composite: location-label,  '>>', call-number, '|DELIM|', holdings-id
# e.g.
# Offsite - Place Request for delivery within 2 business days >> GR359 .G64 1999g|DELIM|3507870
to_field 'location_call_number_id_display', extract_marc('992b', trim_punctuation: true) do |record, accumulator|
  # Add SCSB partner location name, if there is one
  recap_location_name = TrajectUtility.recap_location_name(record)
  accumulator << recap_location_name if recap_location_name.present?
end

to_field 'location_call_number_txt', extract_marc('992b', trim_punctuation: true) do |record, accumulator|
  accumulator.map! do |value|
    value.split('|DELIM|').first
  end
  # Add SCSB partner location name, if there is one
  recap_location_name = TrajectUtility.recap_location_name(record)
  accumulator << recap_location_name if recap_location_name.present?
end

to_field 'call_number_txt', extract_marc('992b', trim_punctuation: true) do |_record, accumulator|
  accumulator.map! do |value|
    if clean_value = value.match(CALL_NUMBER_ONLY)
      clean_value[1]
    end
  end
end
to_field 'call_number_display', extract_marc('992b', trim_punctuation: true) do |_record, accumulator|
  accumulator.map! do |value|
    if clean_value = value.match(CALL_NUMBER_ONLY)
      clean_value[1]
    end
  end
end


#  If this is a ReCAP Partner record, use the pre-contructed ReCAP Location Name.
#  Otherwise - use the repeating 992$a local field
#  which should hold a clean facet-ready Location value
to_field 'location_facet' do |record, accumulator|
  recap_location_name = TrajectUtility.recap_location_name(record)
  if recap_location_name.present?
    accumulator << recap_location_name 
  else
    Marc21.extract_marc_from(record, '992a', trim_punctuation: true).each do |location|
      accumulator << location
    end
  end
end

to_field 'location_txt', extract_marc('852ab:992ab', trim_punctuation: true) do |record, accumulator|
  accumulator.map! do |value|
    value.split('|DELIM|').first
  end

  # Add SCSB partner location name, if there is one
  recap_location_name = TrajectUtility.recap_location_name(record)
  accumulator << recap_location_name if recap_location_name.present?
  # For Harvard ReCAP, add physical storage location as additional searchable value
  #   "scsbhlrecap" for ReCAP or "scsbhlhd" for Harvard Depository
  harvard_storage_location_code = TrajectUtility.harvard_storage_location_code(record)
  accumulator << ('scsbhl' + harvard_storage_location_code) if harvard_storage_location_code.present?
  
end

to_field 'url_munged_display' do |record, accumulator|
  record.fields('856').each do |field856|
    next unless field856.indicator1 == '4'
    
    # accumulator << [field856.indicator2, field856['3'], field856['u'], field856['z']].join('|||')

    field856.subfields.each do |subfield|
      if subfield.code.in?( ['u','g'] )
        accumulator << [field856.indicator2, field856['3'], subfield.value, field856['z']].join('|||')
      end
    end

  end
end


# Shelf Browse support fields

# NEXT-1150 - a 991 whose call number is the placeholder
# "No call number assigned" gives no browsable shelf position.
BROWSABLE_991 = lambda do |field991|
  field991 && field991['b'] && field991['a'].to_s !~ /\A\s*no call number/i
end

to_field 'shelfkey' do |record, accumulator|
  id = Marc21.extract_marc_from(record, '001', first: true).first
  record.fields('991').each do |field991|
    next unless BROWSABLE_991.call(field991)
    accumulator << "#{field991['b'].downcase}+#{id}"
  end
end
to_field 'reverse_shelfkey' do |record, accumulator|
  id = Marc21.extract_marc_from(record, '001', first: true).first
  record.fields('991').each do |field991|
    next unless BROWSABLE_991.call(field991)
    accumulator << TrajectUtility.reverseString("#{field991['b'].downcase}+#{id}")
  end
end

to_field 'item_display' do |record, accumulator|
  id = Marc21.extract_marc_from(record, '001', first: true).first
  record.fields('991').each do |field991|
    next unless field991 && field991['a'] && BROWSABLE_991.call(field991)
    display_call_number = field991['a']
    shelfkey = "#{field991['b'].downcase}+#{id}"
    reverse_shelfkey = TrajectUtility.reverseString("#{field991['b'].downcase}+#{id}")
    accumulator << display_call_number + ' | ' + shelfkey + ' | ' + reverse_shelfkey
  end
end

# https://wiki.library.columbia.edu/display/cliogroup/Holdings+Revision+project
# 852$0 - Traject extraction specification:  8520
to_field 'mfhd_id', extract_marc('8520')
# 876$p - Barcode, if physical.  Repeated field.
to_field 'barcode_txt', extract_marc('876p')

# Add Physical Description, for reporting
to_field 'physical_description_display', extract_marc('300abcefg3')

# Count of URLs (856 fields) within this record
to_field 'urls_i' do |record, accumulator|
  count = 0
  record.fields('856').each do |field856|
    next unless field856.indicator1 == '4'
    count += 1
  end
  accumulator << count
end

# Raw data from holdings fields within this record
to_field 'holdings_ss' do |record, accumulator|
  record.fields('852').each do |field852|
    serialized = ""
    field852.subfields.each do |subfield|
      serialized.concat("|#{subfield.code}|#{subfield.value}")
    end
    accumulator << serialized
  end
end

# Count of Holdings (852$0) within this record
to_field 'holdings_i' do |record, accumulator|
  count = 0
  record.fields('852').each do |field852|
    next unless field852 && field852['0']
    count += 1
  end
  accumulator << count
end

# Raw data from holdings fields within this record
to_field 'items_ss' do |record, accumulator|
  record.fields('876').each do |field876|
    # It's only valid if it has both an item id and a holding id
    next unless field876 && field876['0'] && field876['a']
    serialized = ""
    field876.subfields.each do |subfield|
      serialized.concat("|#{subfield.code}|#{subfield.value}")
    end
    accumulator << serialized
  end
end

# Count of Items (876$a) within this record
# (not really all that reliable...)
to_field 'items_i' do |record, accumulator|
  count = 0
  record.fields('876').each do |field876|
    # It's only valid if it has both an item id and a holding id
    next unless field876 && field876['0'] && field876['a']
    count += 1
  end
  accumulator << count
end

# Datestamp for when Authorities were filled in.
to_field 'authorities_dt' do |_record, accumulator|
  accumulator << Time.now.utc.iso8601
end


#  TODO
# ======  FOLIO  ======
# # FOLIO Instance UUID - only one per MARC record
# to_field 'instance_uuid_s', extract_marc('999i', trim_punctuation: false)
# # FOLIO MARC Bib SRS UUID - only one per MARC record
# to_field 'marc_uuid_s', extract_marc('999s', trim_punctuation: false)
# *** BUT ***
# *** from Valet...  ***
# # The FOLIO Instance ID is in the 999$i
# # BUT - we have bad data, with bogus occsional bogus 999 or even 999$i values.
# # Examine every 999$i that we find, to see if it looks like a UUID
# instance_uuid = nil
# @marc_record.each_by_tag('999')  do |field_999|
#   field_999.subfields.select { |sf| sf.code == 'i' }.each do |subfield|
#     uuid_regex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/
#     if uuid_regex.match?(field_999['i'].downcase)
#       instance_uuid = field_999['i']
#     end
#   end
# end

# ======  FOLIO  ======
# Find the first 999 with indicators f,f and subfield $i (Instance)
to_field 'instance_uuid_s' do |record, accumulator|
  record.fields('999').each do |field999|
    next unless field999.indicator1 == 'f'
    next unless field999.indicator2 == 'f'
    next unless field999['i']
    accumulator << field999['i']
    break
  end
end



# Broken during multi-threaded indexing
# # Authority Counts
# to_field 'author_variants_i' do |_record, accumulator|
#   accumulator << author_variant_count
# end
# to_field 'subject_variants_i' do |_record, accumulator|
#   accumulator << subject_variant_count
# end
# to_field 'geo_variants_i' do |_record, accumulator|
#   accumulator << geo_variant_count
# end
