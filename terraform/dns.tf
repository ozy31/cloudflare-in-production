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

# A service that can't go through the proxy (SSH, VPN, a database) has to be
# DNS-only, and then its answer is the server's real IP. If that's the same
# server as the website, the website's origin IP is public too.
resource "cloudflare_dns_record" "vpn" {
  zone_id = local.zone_id
  name    = "vpn"
  type    = "A"
  content = "192.0.2.1"
  proxied = false
  ttl     = 300
  comment = "DNS-only on purpose: exposes the origin, see the dashboard warning"
}

# This zone sends no email. Say so explicitly, so nobody can send mail in
# its name: null MX (RFC 7505), SPF that allows no sender, DMARC reject.
resource "cloudflare_dns_record" "null_mx" {
  zone_id  = local.zone_id
  name     = "@"
  type     = "MX"
  content  = "."
  priority = 0
  ttl      = 3600
  comment  = "null MX: this domain accepts no mail"
}

resource "cloudflare_dns_record" "spf" {
  zone_id = local.zone_id
  name    = "@"
  type    = "TXT"
  content = "\"v=spf1 -all\""
  ttl     = 3600
  comment = "no server may send mail for this domain"
}

resource "cloudflare_dns_record" "dmarc" {
  zone_id = local.zone_id
  name    = "_dmarc"
  type    = "TXT"
  content = "\"v=DMARC1; p=reject; sp=reject; adkim=s; aspf=s\""
  ttl     = 3600
  comment = "reject anything that claims to come from this domain"
}

# Only these CAs may issue certificates. With Universal SSL on, Cloudflare
# adds CAA records for its own CAs automatically (not shown in the dashboard).
resource "cloudflare_dns_record" "caa" {
  zone_id = local.zone_id
  name    = "@"
  type    = "CAA"
  ttl     = 3600
  data = {
    flags = 0
    tag   = "issue"
    value = "letsencrypt.org"
  }
  comment = "certificate issuance restricted"
}
