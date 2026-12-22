# Customer system __NAME__

The configuration of the COMPASS system of the customer __NAME__. `customer/setup.sh init` of `compass` created this
repository. The operator guide is `compass/docs/operator.md`. Secrets are only here encrypted with Ansible Vault, one vault ID per environment.

| Path | Content |
| --- | --- |
| `compass/` | The product files: submodule of `compass`, pinned to a release tag |
| `customer.env` | Modules, product apps and other settings, the same for every environment; no secret |
| `customer-image.json` | Own apps of the customer and the registry of its image |
| `environments/<environment>/inventory.yml` | Server and settings of `local` and `production`; no secret |
| `environments/<environment>/mail.env` | Mailboxes of the environment, without their passwords |
| `environments/<environment>/branding.env` | Look of the environment; its logos lie next to it |
| `environments/<environment>/group_vars/all/vault.yml` | All secrets of the environment, encrypted with the vault ID `<environment>` |
| `.forgejo/workflows/customer-image.yml`, `ci-slots.version` | With `init --ci` or `update --ci`: build the customer image, test it on a slot |
| `dev/coolify-ci/docker-compose.yaml` | With `init --ci` or `update --ci`: Compose file of the slot test, generated from `customer.env` |

## Vault passwords

Each environment has its own password; the password of `local` does not open `production`. Keep each password in a file outside
git (`chmod 600`) or in a password manager, and give it to Ansible as `--vault-id <environment>@<file or script>`. A script prints
the password on stdout, for example `op read op://Customers/__NAME__-production/password`. A random password file:
`openssl rand -base64 32 > <file> && chmod 600 <file>`.

- Check the repository: `compass/customer/setup.sh --check . [--vault-id production@<source>]`
- Set one secret, for example a mailbox password, an S3 key or `compass_registry_token` (it asks without echo):
  `compass/customer/setup.sh secret set . production SUPPORT_PASSWORD --vault-id production@<source>`
- Show the secrets: `ansible-vault view --vault-id production@<source> environments/production/group_vars/all/vault.yml`
- New secrets for one environment: `compass/customer/setup.sh secrets . <environment> --vault-id <environment>@<source>`.
  After a leak of a vault password this is not enough: see "Rotate the secrets" in `compass/docs/operator.md`.
- Mailboxes and look: edit `mail.env` and `branding.env` of the environment in place. Modules and apps, keeping every secret:
  `compass/customer/setup.sh update . [--modules "<module> ..."] [--apps "<app> ..."] --vault-id local@<source>
  --vault-id production@<source>` ("Change a customer system" in `compass/docs/operator.md`).

## Deploy

From the root of this repository, after `git submodule update --init`:

```bash
ANSIBLE_CONFIG=compass/ansible/ansible.cfg ansible-playbook -i environments/production/inventory.yml compass/ansible/site.yml \
  --vault-id production@<source>
```

Ansible writes the env file and the realm on the server from `customer.env` and the vault. No plain-text secret is written on
the operator machine. A new release: `git -C compass fetch --tags && git -C compass checkout <tag>`, `compass/customer/setup.sh migrate .`,
commit, deploy.

## CI

Only with `init --ci` or `compass/customer/setup.sh update . --ci`; it needs access to the private repository `libertalia-eu/compass-ci-slots`. A pull request builds the customer image, tests it on a slot and frees the slot; a merge to `main` builds the image the operator
deploys. Without own apps in `customer-image.json` nothing is built and the product image of the pinned release runs. After a
change of `COMPOSE_FILE` or `COMPASS_APPS`, or a new release, write the Compose file of the slot again and commit it:
`ci-slots/generate-compose.sh --customer customer.env dev/coolify-ci/docker-compose.yaml` (clone `compass-ci-slots` at the tag of
`ci-slots.version` into `ci-slots/` first).

The workflow needs these secrets and variables of the repository or its organization on Forgejo, and nothing else:

| Secret | Content |
| --- | --- |
| `HCLOUD_TOKEN` | Token of the Hetzner project of the CI and its slots (read and write) |
| `GHCR_PULL_TOKEN` | Optional, the product image is public: GitHub token with `read:packages` |
| `CI_BOT_TOKEN` | Token of the Forgejo bot user `ci-bot` with `read:repository` and `write:package`: the workflow reads the private repositories of the own apps with it (`COMPASS_GIT_TOKEN`) and writes the registry of `customer-image.json` (`REGISTRY_TOKEN`); the bot needs read access to the app repositories and write access to the packages of the customer organization |
| `CI_SLOTS_DEPLOY_KEY` | Private read-only deploy key of `libertalia-eu/compass-ci-slots` |
| `COOLIFY_TOKEN` | Token of the Coolify team of the slots, with the abilities `read`, `read:sensitive`, `write`, `deploy` and `delete`; the team owns the keys `COOLIFY_SERVER_KEY_UUID` and `SLOT_COOLIFY_KEY_UUID` |
| `COMPASS_CI_SLOT_SSH_KEY` | Private key of `ci-slots/slot-exec.sh` on the slots |

| Variable | Content |
| --- | --- |
| `GHCR_PULL_USER` | Optional: GitHub user of `GHCR_PULL_TOKEN` |
| `REGISTRY_USER` | User of `CI_BOT_TOKEN`: `ci-bot` |
| `SLOT_REGISTRY` | Host of the registry of `customer-image.json`, for example `git.example.org` |
| `SLOT_GIT_URL` | SSH URL of this repository, for example `ssh://git@git.example.org:2222/acme/__NAME__.git` |
| `SLOT_COOLIFY_KEY_UUID` | Uuid of the private key in Coolify whose public key is a read-only deploy key of this repository |
| `COOLIFY_URL` | URL of Coolify |
| `COOLIFY_SERVER_KEY_UUID` | Uuid of the private key in Coolify that reaches the slot servers |
| `HCLOUD_SSH_KEY` | Name of the public key of that private key at Hetzner |
| `COMPASS_CI_SLOT_SSH_PUBKEY` | Public key of `COMPASS_CI_SLOT_SSH_KEY` |
| `TESTING_DOMAIN` | Domain of the slot host names; optional, default `libertalia.eu` |
