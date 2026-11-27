# Cloudflare WAF Rules Run in Order. Put Them in the Wrong One and You Block Your Own Users.

*Running Cloudflare in Production — Part 1*

I manage Cloudflare zones at work, and this series is what I've learned from that, checked against the current Cloudflare docs. One feature per part: what the docs say, and what tends to go wrong in real zones.

For the screenshots I use a separate test zone configured with **Terraform**. No production data is shown, and the domain in every screenshot is replaced with `example.com`.

This part is about WAF rules: the order Cloudflare runs them in, how to let trusted traffic through without opening a hole, when to block and when to challenge, and how to find out why a request was blocked.

---

## 1. One request, several rule sets, a fixed order

A request to a proxied zone passes through several security phases, always in the same order:

1. **Custom rules**: rules you write.
2. **Rate limiting rules**: request counters.
3. **Managed rules**: rule sets that Cloudflare writes and maintains.

That order matters more than any single rule. A request blocked by a custom rule never reaches the managed rules. And a custom rule can skip the later phases entirely for traffic you trust.

## 2. Custom rules: the first match ends it

Inside the custom rules phase, rules run from top to bottom, and **the first rule with a terminating action, such as Block or a challenge, ends the evaluation.** Nothing below it runs for that request.

![Custom rules list in the Cloudflare dashboard: a skip rule for a payment webhook first, then rules blocking scanner paths and attack tools, then a managed challenge for the admin area](images/01-waf-custom-rules.png)

The test zone has four rules, in this order:

1. **Skip** for a payment provider's webhook
2. **Block** paths this site never serves (`/wp-login.php`, `/.env`, `/.git`)
3. **Block** an empty user agent and known attack tools
4. **Managed Challenge** for `/admin` from outside the home country

The skip rule is first on purpose. If it were last, a webhook request with an unusual user agent would be blocked by rule 3 before the skip rule ever ran.

The number of custom rules is capped by plan, from 5 up to 1,000 on Enterprise. A short list where each rule has one clear purpose is easier to review anyway.

## 3. Skip rules: let trusted traffic through, narrowly

Sooner or later a legitimate integration gets blocked: a payment provider's webhook, a monitoring service, a partner's API client. The fix is a **Skip** rule, and the danger is making it too wide.

![Edit custom rule for the webhook: logging on, skipping all remaining custom rules, all rate limiting rules and all managed rules, and execution order set to First](images/02-skip-rule.png)

What makes a skip rule safe:

- **Match on everything you know:** path, method **and** source IP range. The provider publishes its IP list. Use it.
- **Never trust a header or user agent alone.** Anyone can send `User-Agent: PaymentProvider/1.0`. An IP range can't be faked over a TCP connection.
- **Skip only what's needed.** The skip action lets you choose: the remaining custom rules, specific phases such as rate limiting and managed rules, or specific older products. Pick the smallest set that unblocks the integration.
- **Turn on logging** for the skip rule. The dashboard says it plainly: when disabled, matched requests will not appear in the security overview. A skip you can't see is a hole you can't audit.
- **Know what it can't do.** A skip rule cannot skip IP Access Rules, which run earlier.

## 4. Block or challenge?

A challenge sounds softer than a block, so it's tempting to use it everywhere. But a challenge only works for a **browser**. A webhook, a mobile app's API call, a CLI or a server-to-server integration can't solve it, and to them a challenge is the same as a block, just harder to diagnose.

My rule of thumb:

- **Block** traffic that is never legitimate: scanner paths, attack tools, methods your API doesn't accept.
- **Managed Challenge** for human-facing pages where some suspicious traffic is expected, like a login page or an admin area. Cloudflare decides whether the visitor sees anything at all.
- **Never** challenge API, webhook or mobile app endpoints. Use rate limiting or a block for those.

## 5. Managed rules

Cloudflare deploys a managed ruleset on every zone by default. The baseline version is a subset of the full **Cloudflare Managed Ruleset**, built to catch high-impact, widely exploited vulnerabilities with as few false positives as possible.

In the test zone I still declared it in Terraform. Nothing changes in behavior, but the deployment is now visible in code, and a reviewer can see it.

Higher plans add the full Cloudflare Managed Ruleset and the OWASP Core Ruleset. Those catch more and also produce more false positives, so they need a period of watching Security Events before you trust them.

## 6. Rate limiting: start with login

Even a single rate limiting rule is worth having, and the place that needs it most is **login**. The rule in the test zone counts POST requests to `/login` per IP over 10 seconds.

![Security rules page, lower half: a rate limiting rule for POST /login, and the Cloudflare Managed Free Ruleset executing on all incoming requests](images/03-ratelimit-managed.png)

Two details:

- **Counters are per Cloudflare data center.** The counting key includes the data center (`cf.colo.id`), so the limit applies per IP per location.
- **Users behind a shared IP** (an office, a mobile carrier, a university) share one counter. Set the limit for the real worst case, not for a single person.

## 7. Why was this request blocked?

Every Cloudflare block page shows a **Ray ID**. When a user reports a block, ask for it. In **Security Events** you can filter by that Ray ID and see exactly which rule matched, in which phase, and what the request looked like.

![Security Events with one event expanded: service Custom rules, action Block, ruleset waf-custom, rule "Empty user agent or known attack tools", and the Ray ID](images/04-event-detail.png)

These events came from a few `curl` requests against the test zone. Requests to `/wp-login.php`, `/.env` and `/.git/config` were blocked by rule 2. The one expanded above was sent with an `sqlmap` user agent and blocked by rule 3. The event shows the ruleset, the exact rule, the Ray ID and the full request: path, method, user agent, ASN and country.

Two habits that save time:

- **Before enabling a new block rule, check its history.** Paste the expression into the Security Events filter or Security Analytics and look at what it would have matched in the past days.
- **Check Security Events after every deploy** that adds a new integration, path or client. That's when legitimate traffic starts looking unusual.

## 8. All of this as code

Every rule in this article is a Terraform resource. Here is the skip rule:

```hcl
resource "cloudflare_ruleset" "waf_custom" {
  zone_id = local.zone_id
  name    = "waf-custom"
  kind    = "zone"
  phase   = "http_request_firewall_custom"

  rules = [
    {
      ref        = "skip_payment_webhook"
      expression = "http.request.uri.path eq \"/webhooks/payments\" and http.request.method eq \"POST\" and ip.src in {203.0.113.0/24}"
      action     = "skip"
      action_parameters = {
        ruleset = "current"
        phases  = ["http_ratelimit", "http_request_firewall_managed"]
      }
      logging = { enabled = true }
    },
    # ... block and challenge rules follow, in order
  ]
}
```

The order of the `rules` list is the evaluation order. In a pull request, moving a rule is a visible one-line change. In the dashboard, it's a drag and drop that nobody reviews.

## Takeaways

1. **Phases run in a fixed order:** custom rules, then rate limiting, then managed rules.
2. **In custom rules, the first terminating action wins.** Skip rules for trusted traffic go first.
3. **Skip narrowly:** path, method and IP range, never a header alone, and keep logging on.
4. **Challenges are for browsers.** Never challenge APIs, webhooks or mobile apps.
5. **Managed rules are on by default.** Put your first rate limiting rule on login.
6. **Ask for the Ray ID.** Security Events tells you which rule matched and why.

All settings in this article were applied with Terraform to the test zone. The code is on GitHub: [ozy31/cloudflare-in-production](https://github.com/ozy31/cloudflare-in-production). Next in the series: **DNS**.
