# Cache rules and Tiered Cache for the cache part of the series.

resource "cloudflare_ruleset" "cache" {
  zone_id     = local.zone_id
  name        = "cache-rules"
  description = "Cache rules for the cache article"
  kind        = "zone"
  phase       = "http_request_cache_settings"

  rules = [
    {
      ref         = "cache_static_media"
      description = "Icons, images and media: long edge TTL, ignore query string"
      expression  = "http.request.uri.path.extension in {\"ico\" \"svg\" \"png\" \"jpg\" \"jpeg\" \"webp\" \"avif\" \"gif\" \"mp4\" \"webm\" \"woff2\"}"
      action      = "set_cache_settings"
      enabled     = true
      action_parameters = {
        cache = true
        edge_ttl = {
          mode    = "override_origin"
          default = 2592000 # 30 days
        }
        browser_ttl = {
          mode    = "override_origin"
          default = 86400 # 1 day
        }
        cache_key = {
          custom_key = {
            query_string = {
              # Excluding a named list (utm_*, fbclid, gclid) is not available on the
              # Free plan ("not entitled to use the custom cache key override").
              # Ignoring the whole query string is the Page Rules "Ignore Query
              # String" equivalent.
              exclude = {
                all = true
              }
            }
          }
        }
      }
    },
    {
      # LAST on purpose: when several cache rules match, the last matching rule
      # wins. Placed first, a request like /account/avatar.png with an
      # Authorization header would also match the media rule and be cached.
      ref         = "never_cache_personalized"
      description = "Never cache personalized or sensitive responses"
      expression  = "starts_with(http.request.uri.path, \"/api/\") or starts_with(http.request.uri.path, \"/account\") or starts_with(http.request.uri.path, \"/auth\") or http.cookie contains \"session\" or any(http.request.headers.names[*] == \"authorization\")"
      action      = "set_cache_settings"
      enabled     = true
      action_parameters = {
        cache = false
      }
    },
  ]
}

resource "cloudflare_tiered_cache" "smart" {
  zone_id = local.zone_id
  value   = "on"
}

# The dashboard's "Tiered Cache Topology" toggle is this setting. The Smart
# topology above has no effect while it is off.
resource "cloudflare_argo_tiered_caching" "on" {
  zone_id = local.zone_id
  value   = "on"
}
