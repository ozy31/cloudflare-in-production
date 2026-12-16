# Running Cloudflare in Production

A weekly article series on running Cloudflare in production: one feature per part, what the docs say, and what tends to go wrong in real zones. Every setting shown in the articles is applied with Terraform to a separate test zone, and that code is in this repository.

## Articles

| Part | Topic | Read |
|---|---|---|
| 1 | WAF rules: evaluation order, skip rules, block vs. challenge, Ray ID debugging | [Medium](https://medium.com/@aogazi31/cloudflare-waf-rules-run-in-order-put-them-in-the-wrong-one-and-you-block-your-own-users-c6941257cca8) · [source](articles/01-waf-rules/article.md) |
| 2 | DNS: proxied vs. DNS-only, origin IP leaks, email records for non-sending domains, hidden CAA records, DNSSEC | [Medium](https://medium.com/@aogazi31/your-cloudflare-dns-records-can-undo-everything-the-proxy-does-7e8359df21b6) · [source](articles/02-dns/article.md) |
| 3 | SSL/TLS: encryption modes, testing Full (strict) with configuration rules, origin and edge certificates, HSTS | [Medium](https://medium.com/@aogazi31/cloudflare-said-full-and-everything-worked-the-origin-certificate-was-invalid-the-whole-time-85feadbdbc79) · [source](articles/03-ssl-tls/article.md) |
| 4 | Locking the origin down | coming next |

## Test zone (Terraform)

```
terraform/
  versions.tf   provider, zone lookup
  dns.tf        proxied and DNS-only records (documentation IPs), null MX, SPF, DMARC, CAA
  waf.tf        custom rules (skip first), managed rules, login rate limiting
  cache.tf      cache rules and Tiered Cache
```

Run it against your own test zone:

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # set zone_name
export CLOUDFLARE_API_TOKEN=...                 # token scoped to that one zone
terraform init
terraform plan
```

The token needs zone-level read and edit for DNS, Zone WAF, Cache Rules and Zone Settings. Scope it to the test zone only.

## Screenshots

Screenshots come from the test zone. The domain, account IDs, email and IP addresses are replaced with placeholders (`example.com`, documentation IP ranges) before capture. No production configuration or data is shown.

## License

Article text and images: CC BY 4.0. Code: MIT.
