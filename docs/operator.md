# Set up and operate a customer system

This guide takes you from `git clone` of `compass` to a running customer system. You need no access to other
repositories of Libertalia. Only the optional CI of a customer repository needs more (see [CI](#ci-optional)).

A customer system runs on one Linux server of the customer. Its configuration is a **customer repository**: a private git
repository that you keep, one per customer. It holds the settings without secrets, and the secrets encrypted with Ansible Vault.
The product files of `compass` are a submodule of it, pinned to a release tag.

## Prerequisites

On your machine (the operator machine, macOS or Linux):

- `git`, `bash`, `jq`, `openssl`
- Ansible: the full `ansible` package, or `ansible-core` 2.22 or later plus the collections of
  `compass/ansible/requirements.yml` (see [Deploy](#5-deploy))
- An SSH key that the server accepts for `root`

For each customer:

- A server with Ubuntu 26.04 or AlmaLinux 10, reachable over SSH, with a public IPv4 address and optionally a public IPv6
  address. Ports 22, 80 and 443 must be reachable from the internet.
- A DNS domain. You choose a host suffix, for example `.acme.example`, and point names in front of it to the server (see
  [DNS](#dns)).
- An email address for Let's Encrypt: it receives the notices about the certificates (`compass_acme_email`).
- Optional: mailboxes for Helpdesk, CRM and the system mails, an S3 bucket for backups. You need no file for them before
  `init`: you fill them in after it, in the files of each environment (section 3).

The product images are public on `ghcr.io/libertalia-eu`. A deploy pulls them without a login.

### DNS

Each name must resolve directly to the public IPv4 address of the server (`compass_public_ip`) with an A record. The deploy
checks this before it starts and stops when a name resolves to another address.

Choose one of two modes:

- **IPv4 only** (`compass_public_ipv6` not set). Set no AAAA record for these names. The deploy stops when it finds one: Let's
  Encrypt prefers an AAAA record, and the certificate would fail.
- **IPv4 and IPv6** (`compass_public_ipv6` set to the public IPv6 address of the server). Each name needs the A record and an
  AAAA record to this IPv6 address. The deploy stops when an AAAA record is missing or points to another address. The smoke
  tests and the port scan then run over IPv4 and over IPv6, so the machine you deploy from needs IPv6, too.

- **No proxy or CDN.** With a proxied record (for example Cloudflare with the orange cloud), the name resolves to the proxy, and
  the deploy stops. Set such records to "DNS only". Running behind a proxy is not supported.
- **Names.** A wildcard record `*.acme.example` (A, and AAAA with IPv6) covers all of them and is the simplest way. Else set
  these records:

| Name | Needed |
| --- | --- |
| `auth.acme.example` | Always: Keycloak, the sign-in |
| `team.acme.example` | Always: the Frappe site |
| `crm.acme.example`, `support.acme.example`, `chat.acme.example` | Always: the deploy checks them, also when the app `crm`, `helpdesk` or `raven` is not installed. Only an installed app gets its route and its certificate. |
| `cloud.acme.example` | With the module `nextcloud` |
| `office.acme.example` | With the module `eurooffice` |

## 1. Get the product files

Create the folder of the customer repository and clone `compass` into it:

```bash
mkdir -p ~/customers/acme && cd ~/customers/acme
git clone --branch <release tag> https://github.com/libertalia-eu/compass
```

Use a release tag (`vMAJOR.MINOR.PATCH`). In the next step, `init` makes the folder the customer repository and this checkout
its submodule `compass/`, pinned to the tag of the checkout. Other files in the folder, for example your notes, stay as they are
and untracked: you decide at the first commit. `init` stops and names each path that it would write and that exists already
(see the table of section 2, and `.git`, `.gitignore`, `.gitmodules`, `README.md`).

## 2. Create the customer repository

Choose one vault password for each environment, `local` and `production`. Keep each password in a file outside git
(`chmod 600`) or in a password manager. Never use the same password for both: `init` refuses it. A password file must exist
before `init`. To make two random ones:

```bash
mkdir -p ~/.config/compass && chmod 700 ~/.config/compass
openssl rand -base64 32 > ~/.config/compass/acme-local.pass
openssl rand -base64 32 > ~/.config/compass/acme-production.pass
chmod 600 ~/.config/compass/acme-*.pass
```

Then create the customer repository:

```bash
compass/customer/setup.sh init acme . \
  --vault-id local@~/.config/compass/acme-local.pass \
  --vault-id production@~/.config/compass/acme-production.pass \
  --modules "nextcloud eurooffice backup" --apps "crm helpdesk raven"
```

A `--vault-id` is `<environment>@<file or script>`. A script prints the password on stdout, for example
`op read op://Customers/acme-production/password`. Without `--vault-id`, `ansible-vault` asks for the password. A `~` after
the `@` is correct: the shell leaves it, and `ansible-vault` expands it to your home folder. `compass/customer/setup.sh --help` shows
all commands and options.

| Option | Meaning |
| --- | --- |
| `<name>` | The customer name: lowercase letters, digits and dashes |
| `<directory>` | The folder that holds this checkout as `compass/` (`.` above), or a folder without `compass/`: then `init` clones `compass` into it |
| `--registry <host/path>` | Optional: where the image with own apps of the customer goes (see [Own apps](#own-apps)). Without own apps, leave it out. You can set it later in `customer-image.json`. |
| `--release <tag>` | Another release than the tag of this checkout. Only for a folder without `compass/`. |
| `--modules "<module> ..."` | The modules besides the base. Default: `nextcloud eurooffice backup`. `--modules ""` is the base alone. |
| `--rag` | Adds the module `compass-rag` |
| `--apps "<app> ..."` | The product apps. Default: all apps except ERPNext and its apps. |
| `--branding <file>` | Optional import of an existing look (see [Branding](#branding)). Without it, you fill in `branding.env` later. |
| `--mail <file>` | Optional import of an existing mail file with passwords into `production` (see [Mailboxes](#mailboxes)). Without it, you fill in `mail.env` later. |
| `--from <env file>` | Moves a customer that has an env file of `setup.sh <name>` into a customer repository and keeps its secrets |
| `--ci` | Also writes the CI workflow (see [CI](#ci-optional)) |

`init` writes:

| Path | Content |
| --- | --- |
| `compass/` | The submodule `compass` at the release tag |
| `customer.env` | Modules (`COMPOSE_FILE`), product apps (`COMPASS_APPS`) and other settings, the same for every environment. No secret. |
| `customer-image.json` | The own apps of the customer and the registry of their image |
| `environments/<environment>/inventory.yml` | Server and settings of `local` and `production`. No secret. |
| `environments/<environment>/mail.env` | The mailboxes of the environment, without their passwords. At first without a mailbox. |
| `environments/<environment>/branding.env` | The look of the environment; its logos lie next to it. At first without a value: the default look. |
| `environments/<environment>/group_vars/all/vault.yml` | All secrets of the environment, encrypted with the vault ID `<environment>`: the generated ones, mailbox passwords, S3 keys, registry token |
| `.gitignore`, `README.md`, `.gitmodules` | Git files of the customer repository |

One rule: everything of an environment lives in its folder `environments/<environment>/`, and `customer.env` is the only file
that the environments share. You edit the files in place. Secrets go only into the vault, with
`compass/customer/setup.sh secret set . <environment> <KEY>`; it asks for the value without showing it. Outside the
repository are only the vault password files.

Each environment gets its own generated secrets, for all modules, also for modules that you did not choose. So you can add a
module later without new secrets (see [Change a customer system](#change-a-customer-system)).

`local` is a Linux server or virtual machine of the operator, to try the customer configuration. `production` is the server of
the customer. `local` is optional: `init` always writes it, but without a test server you leave its inventory as it is and
deploy only `production`. `--check` does not read the inventories, so the placeholders of `local` do no harm.

### Modules

The base is `compose.yaml`: Traefik, Keycloak (sign-in) and Frappe (the apps). Each module is one more Compose file:

| Module | File | Needs | Host name |
| --- | --- | --- | --- |
| `nextcloud` | `compose.nextcloud.yaml` | | `cloud.` |
| `eurooffice` | `compose.eurooffice.yaml` | `nextcloud` | `office.` |
| `backup` | `compose.backup.yaml` | | |
| `compass-rag` | `compose.compass-rag.yaml` | | |

Without `nextcloud` the apps show no Nextcloud entry, and Traefik has no route `cloud.`. The same applies to `office.` without
`eurooffice`. **Without `backup`, nothing is backed up**: no database and no volume (see [Backup and restore](#backup-and-restore)).

### Product apps

The product apps are the ones in `frappe/apps.json` of the release: `telephony`, `crm`, `helpdesk`, `raven`, `erpnext`, `hrms`,
`erpnext_germany` and `eu_einvoice`. `compass_sso` and `compass_admin` are always installed. Frappe installs the apps that an
app needs: Helpdesk brings Telephony.

- Only an installed app gets its host name (`crm.`, `support.`, `chat.`) and its certificate.
- To add an app later, run `setup.sh update . --apps "<app> ..."` with the complete list (see
  [Change a customer system](#change-a-customer-system)) and deploy. The next start installs it.
- An app that you remove from the list stays on the site, because removal deletes its data. To remove it, make a backup, then
  run `docker compose exec frappe-backend bench --site <site> uninstall-app <app>` on the server, then remove the roles of its
  client from all users in Keycloak.

### ERPNext

ERPNext comes only when `--apps` names it or one of its apps:

- `erpnext`: accounting, selling, buying and stock
- `hrms`: Frappe HR, with employees, leave and payroll
- `erpnext_germany`: German reports, the EU VAT ID check, gapless numbering, the GDPdU export
- `eu_einvoice`: XRechnung and ZUGFeRD invoices

ERPNext gets its company at the first start from `customer.env`. Ask the customer for these values before the first deploy:

| Key in `customer.env` | Value | Default |
| --- | --- | --- |
| `COMPASS_CHART_OF_ACCOUNTS` | `SKR03` or `SKR04`, as the customer and the tax adviser chose | none: `--check` refuses ERPNext without it |
| `COMPASS_COMPANY_NAME` | The legal name of the company | `Libertalia` |
| `COMPASS_COMPANY_ABBR` | The abbreviation that ERPNext adds to account names | the first letters of the name |
| `COMPASS_FISCAL_YEAR_START` | The first day of the fiscal year, `MM-DD` | `01-01` |

The company is created once. A later change of these values does not change it: change the company in ERPNext.

With CRM installed, a deal in the status Won creates an ERPNext customer. The group CRM Admin can switch this off in the ERPNext
settings of CRM. CRM gets the currency of `COMPASS_CURRENCY` when it has none.

## 3. Fill in the environments

Edit `environments/<environment>/inventory.yml` of each environment:

| Key | Value |
| --- | --- |
| `ansible_host`, `compass_public_ip` | The public IPv4 address of the server |
| `compass_public_ipv6` | Optional: the public IPv6 address of the server, when the names have AAAA records (see [DNS](#dns)) |
| `ansible_user` | `root`, with your SSH key |
| `compass_host_suffix` | The host suffix, for example `.acme.example` |
| `compass_acme_email` | The email address for Let's Encrypt |
| `compass_auto_reboot`, `compass_auto_reboot_hour` | Optional: restart at night when an update needs it (default: no restart) |
| `compass_registry_user` | Only for an image with own apps: the user of its registry |

Mailboxes and the look are optional. Fill them in now or later, in `mail.env` and `branding.env` of the environment (see
[Mailboxes](#mailboxes) and [Branding](#branding)). As `init` wrote them, the environment has no mailbox and the default look.

## 4. Check the repository

```bash
cd ~/customers/acme
compass/customer/setup.sh --check . --vault-id production@~/.config/compass/acme-production.pass
```

`--check` refuses a secret that is not encrypted with the vault ID of its environment, any development value of the product,
a choice of modules that cannot run, ERPNext without a chart of accounts, and a `mail.env` or `branding.env` that cannot work
(a mail server without host, port or security, a bad color, a missing logo file). With `--vault-id` it also checks the vault
of that environment, and that each mailbox with an address has its password there.

Then commit the repository. The deploy does not need a push: it runs from your local copy. Push when the customer repository
has its private git server, so that the configuration is not only on your machine.

## 5. Deploy

Before the first run, the DNS names must point to the server (see [DNS](#dns)). From the root of the customer repository:

```bash
git submodule update --init
ansible-galaxy collection install -r compass/ansible/requirements.yml
ANSIBLE_CONFIG=compass/ansible/ansible.cfg ansible-playbook -i environments/production/inventory.yml compass/ansible/site.yml \
  --vault-id production@~/.config/compass/acme-production.pass
```

`ansible-galaxy` installs the collections `ansible.posix` and `community.docker` that the playbook needs beyond `ansible-core`.
With the full `ansible` package they are already there, and the command changes nothing.

The playbook:

1. Hardens the server: SSH with keys only, a firewall with 22, 80 and 443 open (IPv4 and IPv6), fail2ban (five failures in ten
   minutes lock an address out for one hour), automatic security updates of the operating system.
2. Installs Docker and copies the product files of the release to the server. The server fetches nothing from GitHub except the
   images.
3. Checks the customer repository with `setup.sh --check`, writes the env file and the Keycloak realm on the server from
   `customer.env` and the vault, and starts the system. No plain-text secret is written on your machine.
4. Runs smoke tests over HTTPS (realm, Nextcloud, Frappe, redirect from HTTP, no test users) and a port scan from outside that
   requires that only 22, 80 and 443 answer. With `compass_public_ipv6`, the certificate, the redirect and the port scan are
   checked on the IPv4 and on the IPv6 address.

Traefik gets the certificates from Let's Encrypt (HTTP-01 over port 80). For a first test, use the staging server of Let's
Encrypt: it has higher rate limits, but no browser trusts its certificates. Set in the inventory (the template has the line
commented out):

```yaml
      compass_acme_ca: https://acme-staging-v02.api.letsencrypt.org/directory
```

To switch back to the real certificates, remove the line, then remove the stored staging certificates on the server and
deploy again. Traefik keeps a certificate until it expires, also after the change of the server:

```bash
docker rm -f $(docker ps -aq --filter label=com.docker.compose.project=compass --filter label=com.docker.compose.service=traefik)
docker volume rm compass_traefik-acme
```

The admin passwords of Keycloak, Nextcloud and Frappe are in the vault:
`ansible-vault view --vault-id production@<source> environments/production/group_vars/all/vault.yml`. Agree with the customer
who gets administrator access, then continue with [After the deploy](#6-after-the-deploy).

## 6. After the deploy

### Addresses

With the host suffix `.acme.example`:

| Address | What runs there |
| --- | --- |
| `https://auth.acme.example` | Keycloak: the sign-in of all apps, and its admin console at `/admin` |
| `https://team.acme.example` | The Frappe site: the app overview `/start`, the account page `/admin`, ERPNext and HR |
| `https://crm.acme.example` | CRM, with the app `crm` |
| `https://support.acme.example` | Helpdesk, with the app `helpdesk` |
| `https://chat.acme.example` | Raven, with the app `raven` |
| `https://cloud.acme.example` | Nextcloud, with the module `nextcloud` |
| `https://office.acme.example` | Euro-Office, which Nextcloud opens for documents, with the module `eurooffice` |

### Create the first administrator of the customer

The customer system starts without users. Only the Keycloak admin of the realm `master` exists.

1. Show its name and password: `ansible-vault view --vault-id production@<source> environments/production/group_vars/all/vault.yml`
   (`KEYCLOAK_ADMIN_USER`, `KEYCLOAK_ADMIN_PASSWORD`).
2. Open `https://auth.acme.example/admin`, sign in, and switch to the realm `libertalia` (each customer system has one realm
   with this name).
3. **Users → Add user**: username, email, first and last name. Then **Credentials → Set password**, with **Temporary** on: the
   person sets an own password at the first sign-in. The password policy requires 12 characters.
4. **Groups → Join group**: `Company Admin`, and the groups of the apps the person uses (table below).

Give the person the address `https://team.acme.example` and the user guide [user.md](user.md). Keep the Keycloak admin of
`master` for yourself: it can change everything, also the realm settings.

### Groups

A person gets an app through a group. At each sign-in, the groups set the roles in the apps. Without a group, a person can
sign in but opens no app.

| Group | Gives |
| --- | --- |
| `CRM Nutzer`, `CRM Admin` | CRM: work with leads and deals; the admin also changes the settings of CRM |
| `Helpdesk Nutzer`, `Helpdesk Admin` | Helpdesk: answer tickets as an agent; the admin also manages teams and settings |
| `Raven Nutzer`, `Raven Admin` | Raven: chat; the admin also manages channels and settings |
| `ERPNext User`, `ERPNext Admin` | ERPNext: accounting, selling, buying, stock; the admin also gets the manager roles of these areas |
| `HR User`, `HR Admin` | Frappe HR; the admin also gets the role HR Manager |
| `Nextcloud Nutzer`, `Nextcloud Admin` | Nextcloud; the admin is also an administrator of Nextcloud |
| `Company Admin` | The user management of the customer at `https://team.acme.example/admin/users` |

A group of an app that is not installed gives nothing. No group gives the Frappe role System Manager.

### The user management of the customer

A member of `Company Admin` opens `https://team.acme.example/admin/users`. There the person lists, creates, deactivates,
activates and deletes users, sends a password reset and requires a second factor. In this release, groups are changed in the
Keycloak admin console (steps 2 and 4 above).

Keycloak locks an account for a while after repeated wrong passwords, and keeps login and admin events for 90 days
(**Events** in the admin console).

### Mail

Without the mailbox `NOREPLY` (see [Mailboxes](#mailboxes)) the system sends no mail: "Forgot password?" on the sign-in page and
the password reset of the user management then do not work. Set temporary passwords in the admin console instead.

### A new release

```bash
git -C compass fetch --tags && git -C compass checkout <tag>
compass/customer/setup.sh migrate .
git add compass environments .gitignore && git commit -am "Update to <tag>"
```

`migrate` moves a customer repository of release v0.1.44 or earlier to the layout of this guide: the look of `branding/` goes
to `branding.env` of each environment that had it on, every environment gets a `mail.env`, and the vaults stay as they are, with
every secret. On a repository that has the layout already, it changes nothing. Check with `git status` what it changed, then
deploy again.

## Change a customer system

Mailboxes and the look you change in place: edit `mail.env` or `branding.env` of the environment, set a new password with
`secret set`, run `--check`, commit and deploy. The modules and the product apps change with one command:

```bash
compass/customer/setup.sh update . --modules "nextcloud eurooffice backup" --apps "crm helpdesk raven" \
  --vault-id local@<source> --vault-id production@<source>
```

Give only the options that change something. Each option has the meaning it has for `init` and replaces what `init` wrote for
it: `--modules` and `--apps` are complete lists, and `--mail` is the complete set of mailboxes. The command:

- checks every option first and changes nothing when one is wrong (an unknown module or app, `eurooffice` without
  `nextcloud`, a mail or branding file that cannot work, a vault password that does not fit);
- keeps every secret of every vault. A vault with `--vault-id` gets only the generated secrets that it does not have yet;
- with `--mail <file>` (an import, see [Mailboxes](#mailboxes)), writes `environments/production/mail.env` and puts the
  passwords of its mailboxes into the vault of `production`. Without `--vault-id production@<source>`, `ansible-vault` asks
  for its password;
- with `--branding <file>` (an import, see [Branding](#branding)), writes `branding.env` of every environment again and copies
  its images next to it;
- with `--ci`, writes the CI of `init --ci` (see [CI](#ci-optional));
- runs `--check` and prints the next steps.

Then add the DNS names of new modules (`cloud.` for `nextcloud`, `office.` for `eurooffice`), commit and deploy. `--rag` is the
same as the module `compass-rag`.

Do not use `setup.sh secrets` to change a customer system: it generates all secrets again, and a running system keeps the old
ones.

- A module that you remove keeps its data in its Docker volumes on the server.
- An app that you remove stays on the site (see [Product apps](#product-apps)).

## Other settings

Set these in `customer.env` when the default does not fit:

| Key | Meaning | Default |
| --- | --- | --- |
| `COMPASS_CURRENCY` | The currency of CRM and ERPNext | `EUR` |
| `NEXTCLOUD_BINLOG_EXPIRE_SECONDS` | How long the database of Nextcloud keeps its binary logs | `604800` (7 days) |

## Mailboxes

Each environment has its mailboxes in `environments/<environment>/mail.env`, without passwords. Every mailbox is optional:
without its address, nothing is sent or fetched for it.

- `SUPPORT_*`: Helpdesk fetches it by IMAP into tickets and answers by SMTP.
- `SALES_*`: CRM fetches it by IMAP into leads.
- `NOREPLY_*`: the sender of the system mails (password reset, notifications).

To add a mailbox, fill in its address, its login if it differs, and the mail server in `mail.env` of the environment. Then put
its password into the vault of the same environment:

```bash
compass/customer/setup.sh secret set . production SUPPORT_PASSWORD \
  --vault-id production@~/.config/compass/acme-production.pass
```

The command asks for the password and does not show it. The keys are `SUPPORT_PASSWORD`, `SALES_PASSWORD` and
`NOREPLY_PASSWORD`. `--check` with `--vault-id` refuses a mailbox without its password. A test mailbox for `local` works the
same way in `environments/local/mail.env`.

To import an existing mail file with passwords (the format of `customer/mail.env.example`), give it to `init --mail <file>` or
`update . --mail <file>`: the mailboxes go to `environments/production/mail.env`, the passwords into the vault of
`production`. The file holds plain-text passwords: keep it outside the customer repository, for example in
`~/.config/compass/acme-mail.env` with `chmod 600`, and delete it after the import. The `.gitignore` of the customer
repository ignores a `mail.env` in its root, and the vault password files `*.pass`.

## Branding

Each environment has its look in `environments/<environment>/branding.env`. Fill in the name, the colors and the file names of
logo, sign-in logo and favicon, and put these svg or png files next to `branding.env`. Without any value, the environment has
the default look. Deploy: the sign-in page, Nextcloud and the apps then show the look of the customer. To try a new logo, change
`local` first, then copy the files to `production`.

To import an existing branding file (the format of `branding/branding.env.example`), give it to `init --branding <file>` or
`update . --branding <file>`: it writes `branding.env` of every environment and copies its images next to it.

## Backup and restore

The module `backup` backs up every night (default `0 2 * * *`) the databases of Keycloak, Frappe and Nextcloud and the volumes of
Nextcloud and Frappe. Without the module, nothing is backed up: add it with `setup.sh update . --modules "<module> ... backup"` (see
[Change a customer system](#change-a-customer-system)). Set in `customer.env`:

| Key | Meaning | Default |
| --- | --- | --- |
| `COMPASS_BACKUP_SCHEDULE` | Cron expression with five fields | `0 2 * * *` |
| `COMPASS_BACKUP_TARGET` | `/backups` (Docker volume `backups`, or a folder of the host with `COMPASS_BACKUP_DIR=/path`) or `s3://bucket/prefix` | `/backups` |
| `COMPASS_BACKUP_S3_ENDPOINT`, `COMPASS_BACKUP_S3_REGION` | The S3 endpoint and the optional region | |
| `COMPASS_BACKUP_KEEP` | Number of backups to keep | `7` |

The S3 keys `COMPASS_BACKUP_S3_KEY_ID` and `COMPASS_BACKUP_S3_KEY` are secrets. Add them to the vault of the environment,
each with `compass/customer/setup.sh secret set . production COMPASS_BACKUP_S3_KEY_ID --vault-id production@<source>`. You
create the bucket.

**Backups are not encrypted.** Whoever reads the bucket reads password hashes and secrets. `--check` warns for an S3 target.

A backup is complete when its last file `COMPLETE` is there. A failed run does not touch the last good backup. On the server, in
the folder of the product files:

```bash
docker compose --env-file <env file> exec backup sh /backup/backup.sh backup   # back up now
docker compose --env-file <env file> exec backup sh /backup/backup.sh list     # list the backups
compass/backup/restore.sh <env file> [<id>|latest]                             # restore
```

Restore on a system with the same env file (the same passwords). The restore stops the apps, replaces the databases and volumes
and starts them again.

## Own apps

Own Frappe apps of a customer go into a customer image: the product image of the release plus these apps. List them in
`customer-image.json`, with the registry of the image (also when `init` ran without `--registry`):

```json
{
  "customer": "acme",
  "registry": "registry.example.org/acme",
  "apps": [{ "url": "https://git.example.org/acme/acme_app", "branch": "v1.2.0" }]
}
```

Build and push the image on a machine with Docker:

```bash
docker login registry.example.org
COMPASS_GIT_TOKEN=<read token of the app repositories> compass/frappe/customer-image.sh customer-image.json
```

- The tag is `<registry>/compass-frappe:<release>-<customer>-<hash>`. After a new release, build again.
- Without own apps, nothing is built and the server runs the product image.
- The token reaches the build only as a BuildKit secret. It is in no image layer and no log.
- The product image has no C compiler: an app that needs one for a Python package cannot be built this way.

For the deploy, set `compass_registry_user` in the inventory and the token in the vault, so the server can pull the customer
image: `compass/customer/setup.sh secret set . production compass_registry_token --vault-id production@<source>`.

## Rotate the secrets

Git keeps every old encrypted copy of a vault. If a vault password leaks, `ansible-vault rekey` is not enough: the secrets
themselves must change.

1. Choose a new vault password for the environment.
2. Change the mailbox passwords at the mail provider, and the S3 keys and registry tokens at their provider.
3. `compass/customer/setup.sh secrets . <environment> --vault-id <environment>@<new source>` writes new generated secrets. It
   names the mailbox passwords to set again. Set them, the S3 keys and `compass_registry_token` again with
   `compass/customer/setup.sh secret set . <environment> <KEY> --vault-id <environment>@<new source>`.
4. The services keep some secrets from the first start: the database passwords, the admins of Keycloak, Nextcloud and Frappe,
   and the client secrets in the realm. Set each new value in its service before the deploy. This step is not tested.
5. Deploy, and commit the new vault.

## Run without a server

`customer/setup.sh <name> [<directory>]` writes an env file and a realm with new secrets (default folder
`~/.local/share/compass/customer-<name>/`), with the same options `--modules`, `--apps`, `--rag`, `--branding` and `--mail`.
Start the system with Docker Compose in the folder of the product files and check it:

```bash
docker compose --env-file <directory>/compass-<name>.env up -d --wait
customer/setup.sh --check <directory>/compass-<name>.env
```

This env file holds no secret of a module that you did not choose. To move such a customer into a customer repository, use
`init --from`.

## CI (optional)

`init --ci` also writes a Forgejo workflow that builds the customer image on a pull request, tests it on a temporary test
server, and builds it again on a merge to `main`. This CI uses the test infrastructure of Libertalia (Coolify, Hetzner) and
the private repository `libertalia-eu/compass-ci-slots`. Ask Libertalia for access. `init --ci` stops with an error without it.
The `README.md` of the customer repository lists the secrets and variables of the workflow.

To add the CI to a customer repository later, run `compass/customer/setup.sh update . --ci`. After a new release, the same
command writes the workflow, `ci-slots.version` and the Compose file of the slot again for the slot tooling of the release.
Commit the files, then set the secrets and variables on Forgejo.

Without `--ci`, build the customer image as in [Own apps](#own-apps).
