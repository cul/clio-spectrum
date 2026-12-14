
=====================================================================
configsets/clio9  -  Solr 9 configuration (carries forward to Solr 10)
=====================================================================

Files:  conf/schema.xml, conf/solrconfig.xml, conf/mapping-apostropheish.txt
Those three are the whole configset: nothing else is referenced.
(configsets/clio is an older Solr 7 experiment and is not used.)

Before loading it:
- Enable the analysis-extras module on every Solr node (ICU classes):
    SOLR_MODULES=analysis-extras         in solr.in.sh
- The schema file is schema.xml (ClassicIndexSchemaFactory, hand-edited).
- A full re-index is required.

Upload / reload exactly as below, using -confdir config/solr/configsets/clio9

Rollout:
  Phase 1  Load clio9 and re-index.  The current Rails code keeps working:
           solrconfig.xml still answers select?qt=search / qt=document.
           Solr now leaves FOIA records out unless a request sends
           foia=include (Rails does for U.S. Government Information and
           for id look-ups).  foia_exclusion in app_config.yml can stay
           true (Rails adds the same filter; harmless) and be set to false
           whenever convenient after the cutover.
  Phase 2  Set solr_path_routing: true in app_config.yml.  Rails then
           searches at /select with no qt, and fetches records from
           Solr's built-in /get?ids=...  Then, in solrconfig.xml, rename
           the "search" handler to "/select", delete the "document"
           handler and the clio_document initParams (steps in the
           solrconfig.xml header).

Checking a query:  add &debugQuery=true and read "parsedquery".
Checking analysis: Solr admin > core > Analysis, field type text_general,
  with "Verbose output", index value vs. query value.

=====================================================================
Earlier notes (Solr 7 era, SolrCloud)
=====================================================================


Here's where we keep the master copy of CLIO's Solr configuration files.
This'll be safely within the clio-spectrum github repo.

Here's how you might update the configuration for your SolrCloud cluster:

(Step 0 - make edits to the config files)

(Step 1 - upload the new config, overwriting the current config)
daisy:clio-spectrum marquis$ solr zk upconfig -zkhost localhost:2181/solr/test -confdir config/solr/configsets/clio -confname clio 
INFO  - 2019-02-15 14:04:42.025; org.apache.solr.util.configuration.SSLCredentialProviderFactory; Processing SSL Credential Provider chain: env;sysprop
Uploading /Users/marquis/src/clio-spectrum/config/solr/configsets/clio/conf for config clio to ZooKeeper at localhost:2181/solr/test

This assume that:
- You've got an ssh tunnel setup to connect to the Zookeeper servers.
  See the SysAdmin wiki page for hints.
- You have the full Solr installation sitting around somewhere, which it's 
  management script "solr" in your path.  Homebrew can do this for you.

Note that we're passing the path arg to the Zookeeper host arg - set this appropriately.

(Step 2 - reload the collection so that it reads the new config files)
daisy:clio-spectrum marquis$ curl 'http://localhost:12301/solr/admin/collections?action=RELOAD&name=clio'  

This should report back on each node that we reloaded.

(Step 3 - if you updated any indexing rules, you'll need to reindex!)


Port-restricting firewalls and unroutable networks protect us from
anyone directly accessing our Solr servers.  
But we should also add Solr-level security.



