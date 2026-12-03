# Your Cloudflare DNS Records Can Undo Everything the Proxy Does

*Running Cloudflare in Production — Part 2*

[Part 1](https://medium.com/@aogazi31/cloudflare-waf-rules-run-in-order-put-them-in-the-wrong-one-and-you-block-your-own-users-c6941257cca8) was about WAF rules. Every one of those rules only protects traffic that actually goes through Cloudflare. Whether it does is decided in one place: the DNS records.

This part covers what the orange cloud really changes, how a single DNS-only record can expose the origin behind it, what to publish for a domain that sends no email, and why the CAA records you see in the dashboard are not the ones the internet sees.

As in every part, the screenshots come from a separate test zone managed with Terraform, and the domain is replaced with `example.com`.

---

## 1. Proxied or DNS-only: what the orange cloud changes

Every A, AAAA and CNAME record has a proxy status.

- **Proxied (orange cloud):** a DNS query returns Cloudflare's anycast IPs, not your server's. Traffic goes through Cloudflare, so the WAF, cache and DDoS protection apply.
- **DNS-only (grey cloud):** Cloudflare answers like any DNS provider. The query returns your real IP, and traffic goes straight to your server. None of the Cloudflare features apply.

You can see the difference with `dig` against the test zone:

```bash
$ dig +short example.com          # proxied
188.114.96.0
188.114.97.0

$ dig +short vpn.example.com      # DNS-only
192.0.2.1
```

The first answer is Cloudflare. The second one is the server itself.

![DNS records page: the apex and www records proxied, vpn DNS-only pointing at the same origin IP, flagged by the recommendation "Your origin IP address is partially exposed", and the MX, SPF, DMARC and CAA records of a domain that sends no email](images/01-dns-records.png)

Two details that surprise people:

- **Proxied records always have a TTL of Auto, which is 300 seconds.** You can't change it. If you need a different TTL, the record has to be DNS-only.
- **Only HTTP and HTTPS go through the proxy**, on Cloudflare's supported ports. SSH, a VPN, a database or a mail server on a proxied name simply won't work. Those records have to be DNS-only.

## 2. One DNS-only record can expose your origin

Here's the problem with that last point. A proxied website hides its server's IP. But if `vpn.example.com` or `ssh.example.com` is DNS-only and runs **on the same server**, anyone can look up that name and get the IP of the website's origin. From there, they can send requests directly to the server and skip every WAF rule from Part 1.

The dashboard warns about this. In the test zone, `vpn` points at the same IP as the proxied apex record, and the DNS page shows a recommendation: *"Your origin IP address is partially exposed. A DNS-only record is revealing an IP address that is hidden by a proxied record."* The record also gets a warning icon in the list. The warning doesn't block anything. It's easy to scroll past.

The usual sources of an origin leak:

- **DNS-only records on the same server**, for SSH, VPN, FTP, monitoring or admin tools.
- **Mail.** MX records can't be proxied. If the mail server runs on the web server, its IP is public. An SPF record with `ip4:` entries can reveal it too.
- **History.** If the domain pointed straight at the server before it moved behind Cloudflare, that IP is still in public DNS history databases.

The fixes, from most to least important:

1. **Lock the origin down** so it only accepts HTTP traffic from Cloudflare's IP ranges, or use a tunnel so it has no open inbound ports at all. This is the only fix that also covers leaks you don't know about. It gets its own part later in the series.
2. **Move non-HTTP services to a different server or IP** than the website.
3. **Review every DNS-only record regularly.** Ask "what does this IP belong to?", not just "does this record still work?".

## 3. A domain that sends no email should say so

Most organizations own more domains than they use for email: old brands, campaign domains, typo domains, test zones. Each one can be used to send mail **in your name** unless its DNS says otherwise.

For a domain that sends and receives no email, three records close that door:

| Record | Value | Meaning |
|---|---|---|
| `MX` at `@` | `0 .` | Null MX (RFC 7505): this domain accepts no mail. |
| `TXT` at `@` | `v=spf1 -all` | No server is allowed to send mail for this domain. |
| `TXT` at `_dmarc` | `v=DMARC1; p=reject; sp=reject; adkim=s; aspf=s` | Receivers should reject any mail that claims to come from this domain or its subdomains. |

They cost nothing, and they're easy to forget because nothing breaks without them. In the test zone they're three small Terraform resources, so every new parked domain can get the same set.

For domains that **do** send mail, the same idea applies with real values: SPF lists the actual senders, every sending service signs with DKIM, and DMARC starts at `p=none` with reporting, then moves to `quarantine` and `reject` once the reports are clean.

## 4. The CAA records you see aren't all the CAA records

CAA records say which certificate authorities may issue certificates for your domain. In the test zone I added exactly one:

```
0 issue "letsencrypt.org"
```

Then I asked Cloudflare's authoritative name server what it actually serves:

```bash
$ dig +short CAA example.com @<zone name server>
0 issue "comodoca.com"
0 issue "digicert.com; cansignhttpexchanges=yes"
0 issue "letsencrypt.org"
0 issue "pki.goog; cansignhttpexchanges=yes"
0 issue "ssl.com"
0 issuewild "comodoca.com"
0 issuewild "digicert.com; cansignhttpexchanges=yes"
0 issuewild "letsencrypt.org"
0 issuewild "pki.goog; cansignhttpexchanges=yes"
0 issuewild "ssl.com"
```

One record in the dashboard, ten on the internet. This is documented behavior: when Universal SSL is on and you add any CAA record, Cloudflare adds records for the certificate authorities it uses, so it can keep renewing your edge certificate. Those records **don't appear in the dashboard**.

What this means in practice:

- If an audit or a security scanner checks your CAA policy, check it with `dig` against the real name server, not in the dashboard.
- Restricting issuance to a single CA doesn't fully work on a zone with Universal SSL. The CAs Cloudflare uses will always be allowed.
- If you need a strict CAA policy, you need to manage edge certificates differently. That belongs in the SSL/TLS part of the series.

## 5. DNSSEC: easy to turn on, easy to break later

DNSSEC signs your DNS answers, so a resolver can tell they weren't tampered with. In Cloudflare it's two steps: enable it in the zone, then add the DS record Cloudflare gives you at your **registrar**.

The second step is where it breaks later. The DS record lives at the registrar, not in Cloudflare. If the domain moves to a different DNS provider and the old DS record stays at the registrar, validating resolvers reject every answer and the domain stops resolving for a large part of the internet. The rule is: **remove the DS record first, wait for its TTL, and only then move the name servers.**

## 6. DNS as code

All records in this part are Terraform resources. The DNS-only record carries its reason in the `comment` field, which also shows up in the dashboard:

```hcl
resource "cloudflare_dns_record" "vpn" {
  zone_id = local.zone_id
  name    = "vpn"
  type    = "A"
  content = "192.0.2.1"
  proxied = false
  ttl     = 300
  comment = "DNS-only on purpose: exposes the origin, see the dashboard warning"
}
```

Two habits worth keeping:

- **Every DNS-only record gets a comment explaining why.** A grey cloud without a reason is the first thing to review.
- **Review `proxied = false` in pull requests** the way you'd review a firewall rule. Switching a record from proxied to DNS-only is a one-word change that removes all Cloudflare protection from that name.

If your zones already exist and aren't in Terraform yet, Cloudflare's `cf-terraforming` tool can generate the resources and import commands from the live zone.

## Takeaways

1. **Proxied means Cloudflare's IPs answer. DNS-only means your server's IP is public.**
2. **A DNS-only record on the same server exposes the website's origin.** Lock the origin to Cloudflare's IP ranges, so a leak doesn't matter.
3. **Domains that send no email should publish a null MX, `v=spf1 -all` and DMARC `p=reject`.**
4. **Check CAA with `dig`, not the dashboard.** With Universal SSL, Cloudflare adds its own CAs.
5. **With DNSSEC, remove the DS record at the registrar before moving DNS away.**
6. **Give every DNS-only record a comment.**

All records in this article were applied with Terraform to the test zone. The code is on GitHub: [ozy31/cloudflare-in-production](https://github.com/ozy31/cloudflare-in-production). Next in the series: **SSL/TLS**.
