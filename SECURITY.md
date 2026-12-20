# Security Policy

## Supported versions

Only the latest release gets security fixes. Nightly builds are for testing and are not supported.

| Version | Supported |
|---|---|
| Latest release | Yes |
| Older releases | No |
| Nightly | No |

## Reporting a vulnerability

**Do not open a public issue for a security problem.**

Report it privately through GitHub's [private vulnerability reporting](https://github.com/kebabmario/glide/security/advisories/new). Include:

- a description of the issue and its impact;
- steps to reproduce, or a proof of concept;
- the affected version and macOS version.

We aim to acknowledge a report within 3 business days and to send a remediation plan within 14 days. We credit reporters in the advisory unless they ask us not to.

## Scope

Glide controls the mouse and keyboard and sends screenshots to the AI provider you configure. The following are especially relevant:

- API key handling (keys are stored in the login Keychain under the service `app.glide.keys`);
- prompt injection from on-screen content that leads to unintended actions;
- the confirmation gate before sensitive actions (send, buy, post, delete);
- the facts filter in `memory.json`, which refuses passwords, codes, keys and card numbers;
- anything that writes screenshots or keys to disk or to logs.

Issues in third-party AI providers, or in the models themselves, are out of scope. Report those to the provider.
