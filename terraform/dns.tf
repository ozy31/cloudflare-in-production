# Test zone records for the "Running Cloudflare in Production" series.
# The origin is 192.0.2.1 (TEST-NET-1, reserved for documentation): nothing
# answers there, so this zone only exists to show configuration, not traffic.

resource "cloudflare_dns_record" "apex" {
  zone_id = local.zone_id
  name    = "@"
  type    = "A"
  content = "192.0.2.1"
  proxied = true
  ttl     = 1
  comment = "lab: documentation IP, no real origin"
}

resource "cloudflare_dns_record" "www" {
  zone_id = local.zone_id
  name    = "www"
  type    = "CNAME"
  content = var.zone_name
  proxied = true
  ttl     = 1
  comment = "lab"
}
