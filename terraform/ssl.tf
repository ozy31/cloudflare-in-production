# SSL/TLS lab (Part 3).
# Two hostnames point at the same real origin. A configuration rule gives each
# its own encryption mode, so the zone-wide mode stays untouched.

variable "origin_ip" {
  description = "IP of a real origin server (kept in terraform.tfvars, never committed)."
  type        = string
  sensitive   = true
}

resource "cloudflare_dns_record" "tls_flexible" {
  zone_id = local.zone_id
  name    = "tls-flexible"
  type    = "A"
  content = var.origin_ip
  proxied = true
  ttl     = 1
  comment = "SSL/TLS lab: Flexible mode via configuration rule"
}

resource "cloudflare_dns_record" "tls_strict" {
  zone_id = local.zone_id
  name    = "tls-strict"
  type    = "A"
  content = var.origin_ip
  proxied = true
  ttl     = 1
  comment = "SSL/TLS lab: Full (strict) mode via configuration rule"
}

resource "cloudflare_ruleset" "config" {
  zone_id = local.zone_id
  name    = "Configuration rules"
  kind    = "zone"
  phase   = "http_config_settings"

  rules = [
    {
      ref         = "ssl_flexible_lab"
      description = "Lab: Flexible (edge to origin over plain HTTP)"
      expression  = "http.host eq \"tls-flexible.${var.zone_name}\""
      action      = "set_config"
      action_parameters = { ssl = "flexible" }
    },
    {
      ref         = "ssl_strict_lab"
      description = "Lab: Full (strict) (origin certificate must be valid)"
      expression  = "http.host eq \"tls-strict.${var.zone_name}\""
      action      = "set_config"
      action_parameters = { ssl = "strict" }
    },
    {
      ref         = "ssl_strict_probe"
      description = "Lab: Full (strict) on one probe path of a live hostname"
      expression  = "http.host eq \"devops.${var.zone_name}\" and http.request.uri.path eq \"/__strict-probe\""
      action      = "set_config"
      action_parameters = { ssl = "strict" }
    },
  ]
}

# Zone-wide baseline: HTTPS only, no TLS 1.0/1.1.
resource "cloudflare_zone_setting" "always_use_https" {
  zone_id    = local.zone_id
  setting_id = "always_use_https"
  value      = "on"
}

resource "cloudflare_zone_setting" "min_tls_version" {
  zone_id    = local.zone_id
  setting_id = "min_tls_version"
  value      = "1.2"
}
