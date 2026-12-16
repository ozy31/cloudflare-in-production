# Cloudflare Said "Full" and Everything Worked. The Origin Certificate Was Invalid the Whole Time.

*Running Cloudflare in Production — Part 3*

[Part 2](https://medium.com/@aogazi31/your-cloudflare-dns-records-can-undo-everything-the-proxy-does-7e8359df21b6) ended with a strange finding: the CAA records in the dashboard aren't the ones the internet sees, because Cloudflare adds its own certificate authorities for the edge certificate. This part follows that thread into SSL/TLS.

There are two TLS connections behind every proxied request, not one. The browser talks to Cloudflare, and Cloudflare talks to your origin. The padlock in the browser only tells you about the first one. The encryption mode decides what happens on the second one, and the wrong mode can look perfectly healthy for years.

As in every part, everything here was tested on a separate test zone managed with Terraform, and the domain is replaced with `example.com`.

---

## 1. Two connections, one padlock

```
Browser ──TLS──▶ Cloudflare edge ──?──▶ Origin server
          edge certificate          encryption mode decides this part
```

- **The edge certificate** is what the browser sees. Cloudflare issues and renews it for you.
- **The encryption mode** controls the edge-to-origin connection: whether it's encrypted at all, and whether Cloudflare checks the origin's certificate.

The modes, from weakest to strongest:

| Mode | Edge → origin | Checks the origin certificate? |
|---|---|---|
| Off | HTTP | No HTTPS at all |
| Flexible | HTTP | No, the origin connection is not encrypted |
| Full | HTTPS | No. Self-signed, expired or wrong-hostname certificates are accepted |
| Full (strict) | HTTPS | Yes. Valid, unexpired, matching hostname, trusted CA or Cloudflare Origin CA |

Only **Full (strict)** actually authenticates the origin. Full encrypts the connection, but it would also happily talk to anything that answers on port 443 with any certificate.

## 2. The test: same origin, three modes

The test zone already had a real origin behind it: a small server running a few demo apps behind a reverse proxy, with the zone set to **Full**. Everything returned 200. Everything looked fine.

To compare the modes without touching the zone-wide setting, I used **configuration rules**. A configuration rule can override the SSL mode for requests that match an expression, such as one hostname or even one path:

```hcl
resource "cloudflare_ruleset" "config" {
  zone_id = local.zone_id
  name    = "Configuration rules"
  kind    = "zone"
  phase   = "http_config_settings"

  rules = [
    {
      ref         = "ssl_strict_probe"
      description = "Full (strict) on one probe path of a live hostname"
      expression  = "http.host eq \"devops.example.com\" and http.request.uri.path eq \"/__strict-probe\""
      action      = "set_config"
      action_parameters = { ssl = "strict" }
    },
  ]
}
```

The results:

```bash
$ curl -s -o /dev/null -w '%{http_code}\n' https://devops.example.com/
200        # zone mode: Full

$ curl -s -o /dev/null -w '%{http_code}\n' https://devops.example.com/__strict-probe
526        # same server, Full (strict)

$ curl -s -o /dev/null -w '%{http_code}\n' https://tls-flexible.example.com/
522        # same server, Flexible
```

Same server, three different answers.

- **526 Invalid SSL certificate.** The origin's certificate doesn't pass validation. Under Full, nobody noticed, because Full doesn't check. The app has been running with an unauthenticated origin connection the whole time.
- **522 Connection timed out.** Flexible connects to the origin on port 80. This origin only accepts HTTPS from Cloudflare, so the connection never happens. Had port 80 been open, the traffic would have gone over the internet unencrypted.
- A third hostname, pointing at the same server under Full (strict), returned **525 SSL handshake failed**: the origin had no certificate at all for that hostname, so the handshake failed before validation even started.

![Configuration rules overriding the SSL mode for single hostnames and one probe path, while the zone-wide mode stays unchanged](images/01-config-rules.png)

Nobody picked Full on purpose, either. The SSL/TLS overview says **"Automatic mode enabled"**: Cloudflare scans the origin periodically and sets the strongest mode it can without breaking the site. For this origin, that was Full, because strict would have failed. Automatic mode keeps sites up. It doesn't tell you that it settled for a mode that doesn't check the certificate. Look at which mode it chose, not just that it's on.

![SSL/TLS overview: the current encryption mode is Full, chosen by automatic mode](images/02-ssl-overview.png)

The probe path is the useful trick here. Before switching a zone to Full (strict), put strict on a single path of each hostname and request it. A 526 or 525 tells you which origins aren't ready, without any user ever seeing an error.

## 3. Why Flexible is a trap

Flexible looks like the easy option: no certificate needed on the origin, the browser still shows a padlock. Two problems:

- **The second half of the trip is plain HTTP.** Passwords, cookies and form data cross the internet unencrypted between Cloudflare and your server. The user can't see this.
- **Redirect loops.** If the origin redirects HTTP to HTTPS, which most frameworks and reverse proxies do by default, Cloudflare requests HTTP, gets redirected to HTTPS, requests HTTP again, and the browser ends with `ERR_TOO_MANY_REDIRECTS`.

If an origin truly can't serve HTTPS, the fix is to give it a certificate, not to use Flexible.

## 4. Getting to Full (strict): the Origin CA certificate

The fastest way to make an origin pass Full (strict) is a **Cloudflare Origin CA certificate**. Create it in the dashboard (SSL/TLS → Origin Server), install it on the origin, and switch the mode.

What to know before relying on it:

- **It's free and can be valid for up to 15 years.** No renewal job to forget.
- **Only Cloudflare trusts it.** Browsers don't. If someone changes the record to DNS-only (Part 2's grey cloud), every visitor gets a certificate warning. That's one more reason to review `proxied = false` changes.
- **It covers the hostnames you list,** including wildcards. A new subdomain on the same origin needs a certificate that includes it, or you get 526 again.

A publicly trusted certificate on the origin, such as Let's Encrypt, works too. It also keeps working if the record ever becomes DNS-only. The trade-off is renewal: a certificate that expires on the origin turns into a 526 at the edge.

## 5. The edge certificate covers less than you think

The default edge certificate in the test zone:

```bash
$ openssl s_client -connect devops.example.com:443 -servername devops.example.com \
    </dev/null 2>/dev/null | openssl x509 -noout -issuer -dates -ext subjectAltName
issuer=C=US, O=Let's Encrypt, CN=YE2
notBefore=Nov 18 14:21:15 2026 GMT
notAfter=Feb 16 14:21:14 2027 GMT
X509v3 Subject Alternative Name:
    DNS:*.example.com, DNS:example.com
```

Two things to notice:

- **It covers `example.com` and `*.example.com` only.** A wildcard covers one level. `devops.example.com` is covered, `api.eu.example.com` is not. A proxied record two levels deep gets a TLS error at the edge unless you add an advanced or custom edge certificate that includes it.
- **It's valid for 90 days** and comes from one of the CAs Cloudflare uses. Cloudflare renews it automatically, which is exactly why it adds its own CAA records (Part 2). Locking CAA down to a different CA would break that renewal.

## 6. The zone-wide baseline

Two settings that are safe to turn on for almost every zone:

```hcl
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
```

After applying them:

```bash
$ curl -s -o /dev/null -w '%{http_code} -> %{redirect_url}\n' http://devops.example.com/
301 -> https://devops.example.com/

$ curl --tlsv1.1 --tls-max 1.1 https://devops.example.com/
curl: (35) ... tlsv1 alert protocol version
```

- **Always Use HTTPS** answers every HTTP request with a 301 at the edge, so the origin never has to redirect, and the Flexible redirect loop can't happen.
- **Minimum TLS 1.2** refuses TLS 1.0 and 1.1. Before turning it on for a zone with old clients, such as embedded devices or very old integrations, check the traffic analytics for TLS versions first.

## 7. HSTS: the setting you can't take back

HSTS tells browsers "only ever use HTTPS for this site, for the next N seconds". It's a good setting. It's also the one with the most painful mistakes, because **the browser remembers it, not Cloudflare.** Turning it off in the dashboard doesn't help visitors who already received it.

The traps:

- **A long `max-age` on the first try.** If something breaks, browsers keep enforcing it for that long. Start with a few minutes, then a day, then raise it.
- **`includeSubDomains` without an inventory.** Every subdomain must serve valid HTTPS, including internal tools, old admin pages, and DNS-only records that run on other servers. An HTTP-only subdomain becomes unreachable for everyone who visited the main site.
- **`preload`.** The domain gets hardcoded into browsers. Getting removed takes months. Only do it once the zone has run with `includeSubDomains` and a long `max-age` without problems.

The safe order: Full (strict) everywhere, then Always Use HTTPS, then HSTS with a short `max-age`, then a longer one, then `includeSubDomains`, and preload last, if ever.

## Takeaways

1. **The padlock only covers browser to Cloudflare.** The encryption mode covers Cloudflare to origin.
2. **Full doesn't check the origin certificate.** Only Full (strict) does. A zone on Full can be "working" with an invalid origin certificate for years, and automatic mode may have chosen Full for you.
3. **Test strict on one probe path with a configuration rule** before switching the zone. 526 and 525 show which origins aren't ready.
4. **Don't use Flexible.** Give the origin a certificate instead. A Cloudflare Origin CA certificate is the fastest route.
5. **The default edge certificate covers one wildcard level.** Deeper subdomains need their own edge certificate.
6. **Always Use HTTPS and minimum TLS 1.2 are safe baselines.**
7. **HSTS lives in the browser.** Start with a short `max-age`, and add `includeSubDomains` and preload only after checking every subdomain.

Everything in this article was applied with Terraform to the test zone. The code is on GitHub: [ozy31/cloudflare-in-production](https://github.com/ozy31/cloudflare-in-production). Next in the series: **locking the origin down** so only Cloudflare can reach it.
