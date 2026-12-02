# Security policy

## Reporting a vulnerability

Please do not report a security problem in a public issue, pull request or
discussion. Report it privately, through GitHub's private vulnerability
reporting:

1. Open the repository's **Security** tab.
2. Choose **Report a vulnerability**.
3. Describe the problem, the FeedzzieKit versions it affects and how to
   reproduce it.

The direct link is
<https://github.com/mikeastwoody/feedzziekit/security/advisories/new>.

The report stays private between you and the maintainers, and the answer comes
in the report's own thread. A fix ships in a new release, and the advisory is
published once that release is out.

## Before you report

- The public key an app passes to `Feedzzie.configure(apiKey:)` (`fz_pub_…`)
  is meant to ship inside the app, so finding one in an app is not a
  vulnerability. A secret key (`fz_live_…`) must never be in an app, and
  `configure` rejects it.
- Fixes go into the latest release. Update to it before you report, and say
  which version you tested.
