# WAF lab for "Running Cloudflare in Production" Part 1.
# Free plan: 5 custom rules, 1 rate limiting rule (10 s period, IP-based),
# Cloudflare Free Managed Ruleset.

# Custom rules run in order and the FIRST terminating action (block,
# challenge) ends evaluation. Skip rules for trusted traffic go first.
resource "cloudflare_ruleset" "waf_custom" {
  zone_id     = local.zone_id
  name        = "waf-custom"
  description = "Custom WAF rules"
  kind        = "zone"
  phase       = "http_request_firewall_custom"

  rules = [
    {
      ref         = "skip_payment_webhook"
      description = "Payment provider webhook: skip the rest of WAF for its IP range"
      # 203.0.113.0/24 is TEST-NET-3 (documentation range), a stand-in for the
      # provider's published IP list.
      expression = "http.request.uri.path eq \"/webhooks/payments\" and http.request.method eq \"POST\" and ip.src in {203.0.113.0/24}"
      action     = "skip"
      action_parameters = {
        ruleset = "current"
        phases  = ["http_ratelimit", "http_request_firewall_managed"]
      }
      logging = { enabled = true }
      enabled = true
    },
    {
      ref         = "block_scanner_paths"
      description = "Paths this site never serves: WordPress, dotfiles, VCS"
      expression  = "http.request.uri.path in {\"/wp-login.php\" \"/xmlrpc.php\"} or starts_with(http.request.uri.path, \"/wp-admin\") or starts_with(http.request.uri.path, \"/.env\") or starts_with(http.request.uri.path, \"/.git\")"
      action      = "block"
      enabled     = true
    },
    {
      ref         = "block_attack_tools"
      description = "Empty user agent or known attack tools"
      expression  = "http.user_agent eq \"\" or lower(http.user_agent) contains \"sqlmap\" or lower(http.user_agent) contains \"nikto\""
      action      = "block"
      enabled     = true
    },
    {
      ref         = "challenge_admin_outside_country"
      description = "Admin area from outside the home country: managed challenge"
      expression  = "starts_with(http.request.uri.path, \"/admin\") and not ip.src.country in {\"TR\"}"
      action      = "managed_challenge"
      enabled     = true
    },
  ]
}

# The Free Managed Ruleset is deployed by default; declaring it makes the
# deployment visible in code.
resource "cloudflare_ruleset" "waf_managed" {
  zone_id     = local.zone_id
  name        = "waf-managed"
  description = "Managed rules"
  kind        = "zone"
  phase       = "http_request_firewall_managed"

  rules = [
    {
      ref         = "execute_free_managed"
      description = "Cloudflare Free Managed Ruleset"
      expression  = "true"
      action      = "execute"
      action_parameters = {
        id = "77454fe2d30c4220b5701f6fdfb893ba"
      }
      enabled = true
    },
  ]
}

resource "cloudflare_ruleset" "rate_limit" {
  zone_id     = local.zone_id
  name        = "rate-limit"
  description = "Rate limiting"
  kind        = "zone"
  phase       = "http_ratelimit"

  rules = [
    {
      ref         = "login_rate_limit"
      description = "Login: more than 5 POSTs in 10 s from one IP"
      expression  = "http.request.uri.path eq \"/login\" and http.request.method eq \"POST\""
      action      = "block"
      ratelimit = {
        characteristics     = ["ip.src", "cf.colo.id"]
        period              = 10
        requests_per_period = 5
        mitigation_timeout  = 10
      }
      enabled = true
    },
  ]
}
