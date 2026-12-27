return function(prompt, config)
    -- Get domain context if a domain is set (skip if action opts out)
    -- Priority: prompt.domain (locked) > config.features.selected_domain (user choice)
    local domain_context = nil
    local skip_domain = prompt and prompt.skip_domain
    local domain_id = (not skip_domain) and (prompt.domain or (config.features and config.features.selected_domain))
    if domain_id then
        local DomainLoader = require("domain_loader")
        -- Get custom domains from config for lookup
        local custom_domains = config.features and config.features.custom_domains or {}
        local domain = DomainLoader.getDomainById(domain_id, custom_domains)
        if domain then
            domain_context = domain.context
        end
    end
    return domain_context, domain_id
end
