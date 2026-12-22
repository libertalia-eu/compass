#!/usr/bin/env bash
# Creates the configuration of a customer system: an env file for docker compose and a realm file for Keycloak without
# the test users. Every secret is generated for this customer; the development values of compose.yaml and the realm file never
# reach a customer system, and --check refuses them.
#
# The customer repository: one private git repository per customer holds its configuration without secrets and two
# environments, each with its own inventory and its own vault file: local, a Linux server or virtual machine of the operator to
# try the configuration, and production, the server of the customer. Ansible writes the env file and the realm on the server
# from both; no plain-text secret is written on the operator machine.
#
#   customer/setup.sh init <name> <directory> [--registry <registry>] [--release <tag>] [--vault-id <environment>@<source>]...
#                     [--modules "<module> ..."] [--apps "<app> ..."] [--rag] [--branding <file>] [--mail <file>] [--from <env-file>]
#                     [--ci]
#                                                create the customer repository in <directory> from customer/template: the
#                                                product files as the submodule compass/ at <tag> (default: the tag of this
#                                                checkout; when <directory> holds this checkout as compass/, init adopts it as
#                                                the submodule; other files stay untouched, a path that init writes is refused),
#                                                customer.env (modules, apps and settings, the only file shared by the
#                                                environments, no secret), customer-image.json (own apps; <registry> is where
#                                                their image goes, it can be set there later), with --ci the CI workflow of the
#                                                customer image and the Compose file of its slot test (needs the private slot
#                                                tooling compass-ci-slots), and per environment the folder
#                                                environments/<environment>/ with inventory.yml, mail.env (mailboxes without
#                                                passwords), branding.env (the look, logos next to it), all edited in place, and
#                                                group_vars/all/vault.yml with its generated secrets, encrypted with the vault ID
#                                                <environment>. A --vault-id names where the password of one environment comes
#                                                from (a file outside git or a password manager script, as ansible-vault takes it);
#                                                without one, ansible-vault asks. --branding and --mail import existing files:
#                                                the look goes to every environment, the mailboxes to production, their passwords
#                                                into its vault. With --from <env-file> (an env file of the form below),
#                                                production keeps the secrets of that file and of its realm instead of new ones,
#                                                and its settings become customer.env; give the --mail and --branding files of
#                                                that customer again.
#   customer/setup.sh secret set <directory> <environment> <KEY> [--vault-id <environment>@<source>]
#                                                set one secret in the vault of the environment, for example SUPPORT_PASSWORD,
#                                                COMPASS_BACKUP_S3_KEY or compass_registry_token; the value is read without echo
#                                                (or from stdin), never from the command line
#   customer/setup.sh secrets <directory> <environment> [--vault-id <environment>@<source>] [--mail <file>]
#                                                generate new secrets for this one environment and write its vault file again
#                                                (rotation, see docs/operator.md); set the mailbox passwords and other added
#                                                secrets again with secret set, or give the mailboxes with --mail
#   customer/setup.sh update <directory> [--modules "<module> ..."] [--rag] [--apps "<app> ..."] [--mail <file>] [--branding <file>]
#                     [--ci] [--vault-id <environment>@<source>]...
#                                                change a customer repository after init: each option has the
#                                                meaning it has for init and replaces what init wrote for it; what no option
#                                                names stays. Every secret stays: the vault of an environment with a --vault-id
#                                                gets the generated secrets it lacks, and the vault of production the mailbox
#                                                passwords of --mail (it asks for its password without --vault-id). A bad option
#                                                changes nothing. Mailboxes and look are also edited in place, without update.
#                                                --ci adds the CI of init --ci later, or writes it again after a new release.
#   customer/setup.sh migrate <directory>
#                                                move a customer repository of release v0.1.44 or earlier to the look per
#                                                environment: branding/ goes to environments/<environment>/branding.env, every
#                                                environment gets a mail.env, the vaults stay as they are
#   customer/setup.sh render <directory> <environment> env|realm|css <config-dir>
#                                                print the env file, the realm or the stylesheet of the sign-in of the environment
#                                                from customer.env, the files of the environment and the secrets in the
#                                                variables of their names (COMPASS_SECRET_KEYS lists them); the Ansible role
#                                                calls it with the decrypted vault, <config-dir> is the folder of the files on
#                                                the server
#   customer/setup.sh <name> [<directory>] [--branding <file>] [--mail <file>] [--rag] [--apps "<app> ..."] [--modules "<module> ..."]
#                                                write <directory>/compass-<name>.env and <directory>/realm-libertalia.json;
#                                                with --modules only these modules besides the base, from
#                                                nextcloud, eurooffice (needs nextcloud), backup and compass-rag; without it
#                                                nextcloud, eurooffice and backup. The env file names their Compose files as
#                                                COMPOSE_FILE and holds no secret of a module that is not chosen;
#                                                with --apps only these product apps (for example "crm raven") on the
#                                                Frappe site, without it all of them;
#                                                with a branding.env (branding/branding.env.example) also the look of the
#                                                customer: stylesheet, name in the realm, colors for Nextcloud;
#                                                with a mail.env (customer/mail.env.example) the optional mailboxes
#                                                of the customer: without it, no mail is sent or fetched;
#                                                with --rag the LangDock search compass-rag runs too: the same as the
#                                                module compass-rag; without it no container and no search data exist
#   customer/setup.sh --check <env-file>     fail when the configuration holds a development value or a choice of modules
#                                            that cannot run; <env-file> may be /dev/stdin
#   customer/setup.sh --check <directory> [--vault-id <environment>@<source>]...
#                                            fail when the customer repository holds a secret that is not encrypted with Ansible
#                                            Vault and the vault ID of its environment, a development value, a mail.env or
#                                            branding.env that cannot work (a mail server without host, port or security, a
#                                            bad color, a missing logo file), or the layout before migrate; with a --vault-id
#                                            also when the vault of that environment holds a development value or lacks the
#                                            password of a mailbox with an address
#
# The generated files of the env-file form stay outside the repository by default: no secret of a customer belongs in git.
# Start the customer system in this folder with (COMPOSE_FILE in the env file picks the Compose files):
#   docker compose --env-file <directory>/compass-<name>.env up -d --wait
#
# Needs: bash, jq, openssl; init, secrets, update and a --check with --vault-id also git and ansible-vault, init --ci also docker
# compose.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# The development values of compose.yaml and the realm file (REQ-026): none of them works on a customer system.
dev_values=(
  dev-admin dev-admin-password dev-keycloak-db dev-nextcloud-db dev-nextcloud-db-root
  dev-nextcloud-secret dev-eurooffice-jwt-secret-0123456789 dev-frappe-db-root
  dev-frappe-secret
  dev-alice-password dev-bob-password dev-dora-password dev-carol-password dev-mail-password
)

die() { echo "ERROR: $*" >&2; exit 1; }

# A secret for this customer alone: 48 hexadecimal characters from the random generator of OpenSSL.
secret() { openssl rand -hex 24; }

is_dev_value() { # is_dev_value <value>: is this one of the development values (REQ-026)?
  local value="$1" v
  for v in "${dev_values[@]}"; do
    [ "$value" = "$v" ] && return 0
  done
  return 1
}

# The secrets setup.sh generates for every customer (REQ-026). The vault of an environment holds all of them, so a module chosen
# later finds its secrets; the env file names only those of the chosen modules.
generated_keys="KEYCLOAK_ADMIN_USER NEXTCLOUD_ADMIN_USER KEYCLOAK_DB_PASSWORD KEYCLOAK_ADMIN_PASSWORD NEXTCLOUD_DB_PASSWORD"
generated_keys="$generated_keys NEXTCLOUD_DB_ROOT_PASSWORD NEXTCLOUD_ADMIN_PASSWORD NEXTCLOUD_CLIENT_SECRET EUROOFFICE_JWT_SECRET"
generated_keys="$generated_keys FRAPPE_DB_ROOT_PASSWORD FRAPPE_ADMIN_PASSWORD FRAPPE_CLIENT_SECRET"
environments="local production"
# Keys the env file gets from setup.sh itself: a customer.env that sets one would change what the customer system must be.
derived_keys="KEYCLOAK_REALM_FILE COMPASS_TEST_USERS COMPASS_RESTART COMPASS_MAILBOXES BRANDING_CSS BRAND_NAME BRAND_PRIMARY BRAND_BACKGROUND"

is_secret_key() { # is_secret_key <key>: does the key name a secret, which belongs into the vault (REQ-112)?
  local key
  key="$(tr '[:lower:]' '[:upper:]' <<<"$1")"
  [[ " $generated_keys " == *" $key "* ]] || [[ "$key" =~ (PASSWORD|SECRET|TOKEN|_KEY|_KEY_ID)$ ]]
}

# generate_secrets: set the generated secrets of one customer, each to a new value (REQ-026).
generate_secrets() {
  local key value
  # The admin user names are not the fixed dev-admin either (REQ-067): a guessing attacker needs the name too.
  KEYCLOAK_ADMIN_USER="admin-$(openssl rand -hex 4)"
  NEXTCLOUD_ADMIN_USER="admin-$(openssl rand -hex 4)"
  for key in KEYCLOAK_DB_PASSWORD KEYCLOAK_ADMIN_PASSWORD NEXTCLOUD_DB_PASSWORD NEXTCLOUD_DB_ROOT_PASSWORD NEXTCLOUD_ADMIN_PASSWORD \
    NEXTCLOUD_CLIENT_SECRET EUROOFFICE_JWT_SECRET FRAPPE_DB_ROOT_PASSWORD FRAPPE_ADMIN_PASSWORD FRAPPE_CLIENT_SECRET; do
    value="$(secret)"
    is_dev_value "$value" && die "generated value collides with a development value, a customer system refuses it (REQ-026)"
    printf -v "$key" '%s' "$value"
  done
}

# The modules besides the base (REQ-109): each one is the file compose.<module>.yaml next to compose.yaml.
known_modules="nextcloud eurooffice backup compass-rag"
default_modules="nextcloud eurooffice backup"

modules_check() { # modules_check <module>...: refuse an unknown module and a choice that cannot run
  local module
  for module in "$@"; do
    [[ " $known_modules " == *" $module "* ]] || die "unknown module: $module (the modules are: $known_modules)"
  done
  if [[ " $* " == *" eurooffice "* ]] && [[ " $* " != *" nextcloud "* ]]; then
    die "the module eurooffice edits the documents of Nextcloud: choose the module nextcloud too"
  fi
}

compose_files() { # compose_files <module>...: the value of COMPOSE_FILE, the base first
  local files=compose.yaml module
  for module in "$@"; do files="$files:compose.$module.yaml"; done
  echo "$files"
}

# modules_of <file> <value of COMPOSE_FILE>: print the modules of COMPOSE_FILE, one per line, after the checks of REQ-109.
modules_of() {
  local file="$1" files="$2" module_file modules=() file_list
  # shellcheck disable=SC2086 # one word per module
  [ -n "$files" ] || die "$file: COMPOSE_FILE is missing: run customer/setup.sh again or add COMPOSE_FILE=$(compose_files $default_modules) (REQ-109)"
  IFS=: read -ra file_list <<<"$files"
  [ "${file_list[0]}" = compose.yaml ] || die "$file: COMPOSE_FILE starts with compose.yaml, the base (REQ-109)"
  for module_file in "${file_list[@]:1}"; do
    [[ "$module_file" =~ ^compose\.([a-z-]+)\.yaml$ ]] || die "$file: COMPOSE_FILE holds $module_file, not a module file compose.<module>.yaml (REQ-109)"
    modules+=("${BASH_REMATCH[1]}")
  done
  modules_check ${modules[@]+"${modules[@]}"}
  [ "${#modules[@]}" -eq 0 ] || printf '%s\n' "${modules[@]}"
}

# apps_check <app>...: the product apps (REQ-110) are the ones the release pins in frappe/apps.json; compass_sso and
# compass_admin are always installed.
apps_check() {
  local app known_apps
  [ "$#" -gt 0 ] || return 0
  known_apps="$(jq -r '.[].url | split("/") | last' "$root/frappe/apps.json" | grep -vxE 'compass_sso|compass_admin' | tr '\n' ' ')"
  for app in "$@"; do
    [[ " $known_apps" == *" $app "* ]] || die "unknown app: $app (the product apps are: ${known_apps% })"
  done
}

# erpnext_check <file> <apps> <chart>: ERPNext needs the chart of accounts the customer chose, there is no default (REQ-124).
erpnext_check() {
  [[ " $2 " == *" erpnext "* ]] || return 0
  case "$3" in SKR03 | SKR04) ;; *) die "$1: ERPNext needs COMPASS_CHART_OF_ACCOUNTS=SKR03 or SKR04, the chart of accounts the customer chose (REQ-124)" ;; esac
}

# check_env_file <env-file>: refuse a configuration that holds a development value (REQ-026). The file is read once, so it may
# be /dev/stdin.
check_env_file() {
  local file="$1" content line key value rag_image realm
  [ -r "$file" ] || die "no such file: $file"
  content="$(cat "$file")"
  while IFS= read -r line; do
    case "$line" in "" | "#"*) continue ;; esac
    key="${line%%=*}" value="${line#*=}"
    if is_dev_value "$value"; then
      die "$file: $key has the development value $value, a customer system refuses it (REQ-026)"
    fi
  done <<<"$content"
  # The Compose files are the base and known modules that can run together (REQ-109).
  modules_of "$file" "$(sed -n 's/^COMPOSE_FILE=//p' <<<"$content")" >/dev/null
  # An S3 backup target needs the keys of the customer: compose has no default for them (REQ-072).
  if grep -q '^COMPASS_BACKUP_TARGET=.*s3://' <<<"$content"; then
    for key in COMPASS_BACKUP_S3_ENDPOINT COMPASS_BACKUP_S3_KEY_ID COMPASS_BACKUP_S3_KEY; do
      grep -q "^$key=." <<<"$content" || die "$file: the backup target is S3 but $key is empty (REQ-072)"
    done
    echo "warning: $file: the backup target is S3 and backups are not encrypted: whoever reads the bucket reads password hashes and secrets (REQ-094)" >&2
  fi
  # The search runs from a version tag, never from latest or an untagged image (REQ-086).
  rag_image="$(sed -n 's/^COMPASS_RAG_IMAGE=//p' <<<"$content")"
  if [ -n "$rag_image" ]; then
    case "${rag_image##*/}" in *:latest | *:) die "$file: COMPASS_RAG_IMAGE needs a version tag, not latest (REQ-086)" ;; *:*) ;; *) die "$file: COMPASS_RAG_IMAGE has no tag (REQ-086)" ;; esac
  fi
  erpnext_check "$file" "$(sed -n 's/^COMPASS_APPS=//p' <<<"$content" | tr -d "'\"")" "$(sed -n 's/^COMPASS_CHART_OF_ACCOUNTS=//p' <<<"$content" | tr -d "'\"")"
  # The realm file of the configuration carries no development value either.
  realm="$(sed -n 's/^KEYCLOAK_REALM_FILE=//p' <<<"$content")"
  if [ -n "$realm" ] && [ -f "$realm" ] && grep -q '"dev-' "$realm"; then
    die "$realm: holds a development value, a customer system refuses it (REQ-026)"
  fi
}

# refuse_plain_secrets <file>: refuse a line of a plain-text file of the customer repository that gives a secret a value
# ("KEY=value" or "key: value"), and any development value (REQ-026, REQ-112). Empty values, Jinja references to other variables
# and values encrypted inline with Ansible Vault (!vault) pass.
refuse_plain_secrets() {
  local file="$1" line key value
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*[=:][[:space:]]*(.*)$ ]] || continue
    key="${BASH_REMATCH[2]}" value="${BASH_REMATCH[3]}"
    value="${value%%[[:space:]]#*}" # a YAML comment after the value
    if is_dev_value "$value" || is_dev_value "${value//[\"\']/}"; then
      die "$file: $key has the development value $value, a customer system refuses it (REQ-026)"
    fi
    is_secret_key "$key" || continue
    case "$value" in "" | '""' | "''" | '{{'* | '"{{'* | "'{{"* | '!vault'*) continue ;; esac
    die "$file: $key holds a secret that is not encrypted: move it into the vault of its environment (REQ-112)"
  done <"$file"
}

# old_layout_check <directory>: refuse the layout before issue #46 (one branding/ for all environments, turned on in the
# inventories): migrate moves it into the environments and keeps every secret.
old_layout_check() {
  local dir="$1" environment
  [ ! -d "$dir/branding" ] || die "$dir/branding/ is the layout before the look per environment: run compass/customer/setup.sh migrate $dir"
  for environment in $environments; do
    ! grep -qs compass_customer_branding_env "$dir/environments/$environment/inventory.yml" ||
      die "$dir/environments/$environment/inventory.yml names compass_customer_branding_env, the layout before the look per environment: run compass/customer/setup.sh migrate $dir"
  done
}

# shared_read <directory>: read the shared configuration of a customer repository (customer.env, customer-image.json) into name,
# module_list, apps and shared_lines. customer.env holds the modules (COMPOSE_FILE), the product apps (COMPASS_APPS, without
# quotes, as the slot test reads them, REQ-121) and other settings, and no secret.
shared_read() {
  local dir="$1" file="$1/customer.env" line key value modules
  [ -f "$file" ] || die "$dir is no customer repository: customer.env is missing (customer/setup.sh init creates one)"
  old_layout_check "$dir"
  [ -f "$dir/customer-image.json" ] || die "$dir: customer-image.json is missing"
  name="$(jq -r '.customer // ""' "$dir/customer-image.json")"
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "$dir/customer-image.json: customer is a label of [a-z0-9-]: $name"
  refuse_plain_secrets "$file"
  shared_lines="" apps=""
  modules="$(modules_of "$file" "$(sed -n 's/^COMPOSE_FILE=//p' "$file")")"
  module_list=()
  [ -z "$modules" ] || while IFS= read -r line; do module_list+=("$line"); done <<<"$modules"
  while IFS= read -r line; do
    case "$line" in "" | "#"*) continue ;; esac
    [[ "$line" =~ ^([A-Z][A-Z0-9_]*)=(.*)$ ]] || die "$file: not a line KEY=value: $line"
    key="${BASH_REMATCH[1]}" value="${BASH_REMATCH[2]}"
    case "$key" in
      COMPOSE_FILE) ;;
      COMPASS_APPS)
        [[ "$value" =~ ^[a-z_]*( [a-z_]+)*$ ]] || die "$file: COMPASS_APPS is app names separated by one space, without quotes (got '$value')"
        apps="$value" ;;
      COMPASS_NOREPLY_*) die "$file: $key comes from the mailboxes of an environment (environments/<environment>/mail.env)" ;;
      *)
        [[ " $derived_keys " != *" $key "* ]] || die "$file: $key is set by customer/setup.sh, remove it from customer.env"
        shared_lines="$shared_lines$line"$'\n' ;;
    esac
  done <"$file"
  # shellcheck disable=SC2086 # one word per app
  apps_check $apps
  erpnext_check "$file" "$apps" "$(sed -n 's/^COMPASS_CHART_OF_ACCOUNTS=//p' <<<"$shared_lines" | tr -d "'\"")"
}

# The mailboxes (REQ-066): one row per mailbox, "prefix|name of the Email Account|DocType that incoming mail creates". An empty
# DocType means SMTP only (no IMAP, nothing is fetched). A mailbox for another app is one more row here and its keys in the
# mail file (for example JOBS|Jobs|Job Applicant for Frappe HR); nothing else changes. NOREPLY is the sender of the system mails.
mailbox_table=(
  "SUPPORT|Support|HD Ticket"
  "SALES|Sales|CRM Lead"
  "NOREPLY|No-reply|"
)
mailbox_keys() { # mailbox_keys: every key a mail file may set, to clear them before it is read
  local row prefix proto field
  echo SMTP_HOST SMTP_PORT SMTP_SECURITY IMAP_HOST IMAP_PORT IMAP_SECURITY MAIL_PASSWORD KEYCLOAK_FROM MAIL_LOGIN SUPPORT_ADDRESS
  for row in "${mailbox_table[@]}"; do
    prefix="${row%%|*}"
    echo "${prefix}_ADDRESS ${prefix}_LOGIN ${prefix}_PASSWORD"
    for proto in SMTP IMAP; do
      for field in HOST PORT SECURITY; do echo "${prefix}_${proto}_${field}"; done
    done
  done
}
mailbox_password_keys() { # mailbox_password_keys: the password key of every mailbox, which belongs into the vault (REQ-112)
  local row
  for row in "${mailbox_table[@]}"; do printf '%s ' "${row%%|*}_PASSWORD"; done
}
is_mailbox_password_key() { [[ " $(mailbox_password_keys) " == *" $1 "* ]]; }

# server_json <file> <prefix> <protocol>: the server of a mailbox as JSON. The mailbox names its own server (PREFIX_SMTP_HOST,
# _PORT, _SECURITY, all three) or the global one (SMTP_HOST, ...) applies.
server_json() {
  local file="$1" prefix="$2" proto="$3" own="${2}_${3}_HOST" host port security scope
  if [ -n "${!own:-}" ]; then scope="${prefix}_${proto}"; else scope="$proto"; fi
  host="${scope}_HOST" port="${scope}_PORT" security="${scope}_SECURITY"
  if [ -z "${!host:-}" ] || [ -z "${!port:-}" ] || [ -z "${!security:-}" ]; then
    die "$file: $scope needs ${scope}_HOST, ${scope}_PORT and ${scope}_SECURITY"
  fi
  case "${!host}" in
    *mailpit* | *mail-mock*) die "$file: the hosts of the development stack (mailpit, mail-mock) are no mail server of a customer" ;;
  esac
  [[ "${!port}" =~ ^[0-9]+$ ]] || die "$file: ${scope}_PORT is a number"
  case "${!security}" in none | starttls | ssl) ;; *) die "$file: ${scope}_SECURITY is none, starttls or ssl" ;; esac
  jq -n --arg host "${!host}" --arg port "${!port}" --arg security "${!security}" '{host: $host, port: $port, security: $security}'
}

# mail_read <file>: load the mail file (REQ-056, REQ-066) and set mailboxes_json (the list of configured mailboxes with their
# effective servers) and refuse what cannot work on a customer system. A mailbox is configured when it has an address; none is fine.
# A password missing in the file comes from vault_<PREFIX>_PASSWORD (the vault of the environment, REQ-112); with <passwords> 0 a
# missing password is no error (--check without the vault).
mailboxes_json="[]"
mail_read() {
  local file="$1" passwords="${2:-1}" key row prefix name append_to address login password smtp imap entry
  [ -f "$file" ] || die "no such file: $file"
  for key in $(mailbox_keys); do unset "$key"; done
  # shellcheck disable=SC2046 # one word per key
  read_env_file "$file" $(mailbox_keys)
  [ -z "${MAIL_PASSWORD:-}${KEYCLOAK_FROM:-}${MAIL_LOGIN:-}" ] \
    || die "$file: MAIL_PASSWORD, MAIL_LOGIN and KEYCLOAK_FROM are now SUPPORT_PASSWORD, SUPPORT_LOGIN and NOREPLY_ADDRESS (REQ-066)"
  mailboxes_json="[]"
  for row in "${mailbox_table[@]}"; do
    IFS='|' read -r prefix name append_to <<<"$row"
    key="${prefix}_ADDRESS"; address="${!key:-}"
    [ -n "$address" ] || continue
    key="${prefix}_PASSWORD"; password="${!key:-}"
    key="vault_${prefix}_PASSWORD"; password="${password:-${!key:-}}"
    [ -n "$password" ] || [ "$passwords" = 0 ] ||
      die "$file: ${prefix}_ADDRESS is set but ${prefix}_PASSWORD is missing (a customer repository keeps it in the vault: compass/customer/setup.sh secret set <directory> <environment> ${prefix}_PASSWORD)"
    key="${prefix}_LOGIN"; login="${!key:-}"
    # Compose reads "$" and Keycloak reads "${" in values, and the list is passed as one single-quoted value.
    for entry in "$address" "$login" "$password"; do
      [[ "$entry" != *[\$\"\'\\]* ]] || die "$file: $prefix holds a character that compose or the realm would change: \$ \" ' \\"
    done
    smtp="$(server_json "$file" "$prefix" SMTP)"
    if [ -n "$append_to" ]; then imap="$(server_json "$file" "$prefix" IMAP)"; else imap=null; fi
    mailboxes_json="$(jq -c --arg name "$name" --arg append_to "$append_to" --arg address "$address" \
      --arg login "$login" --arg password "$password" --argjson smtp "$smtp" --argjson imap "$imap" --arg prefix "$prefix" \
      '. + [{prefix: $prefix, name: $name, append_to: $append_to, address: $address, login: $login, password: $password,
        smtp: $smtp, imap: $imap}]' <<<"$mailboxes_json")"
  done
}

# mail_lines_and_json: from mailboxes_json, set mail_lines (the lines of the env file) and mail_json (the SMTP server of the realm).
# Without a mailbox the variables stay empty, so no Email Account exists and the development mocks of compose.yaml do not apply.
# Without no-reply the realm keeps the development mailbox (REQ-056).
mail_lines_and_json() {
  local noreply
  mail_json=null
  mail_lines="COMPASS_MAILBOXES=''
COMPASS_NOREPLY_ADDRESS="
  [ "$mailboxes_json" != "[]" ] || return 0
  mail_lines="COMPASS_MAILBOXES='$mailboxes_json'
COMPASS_NOREPLY_ADDRESS="
  noreply="$(jq -c '.[] | select(.prefix == "NOREPLY")' <<<"$mailboxes_json")"
  [ -n "$noreply" ] || return 0
  mail_json="$(jq '{host: .smtp.host, port: .smtp.port, from: .address, fromDisplayName: "COMPASS", auth: "true",
    user: (if .login == "" then .address else .login end), password: .password,
    ssl: (.smtp.security == "ssl" | tostring), starttls: (.smtp.security == "starttls" | tostring)}' <<<"$noreply")"
  mail_lines="COMPASS_MAILBOXES='$mailboxes_json'
$(jq -r '"COMPASS_NOREPLY_ADDRESS=\(.address)
COMPASS_NOREPLY_LOGIN=\(if .login == "" then .address else .login end)
COMPASS_NOREPLY_PASSWORD=\(.password)
COMPASS_NOREPLY_SMTP_HOST=\(.smtp.host)
COMPASS_NOREPLY_SMTP_PORT=\(.smtp.port)
COMPASS_NOREPLY_SMTP_SECURITY=\(.smtp.security)"' <<<"$noreply")"
}

# branding_active <file>: does the branding.env of an environment set a value? Without one the default look applies.
branding_active() { [ -f "$1" ] && grep -qE '^BRAND_[A-Z_]+=.' "$1"; }

# environment_read <directory> <environment> [<passwords>]: read the look (branding_file and the branding values) and the
# mailboxes (mailboxes_json) of one environment of a customer repository; <passwords> as for mail_read.
environment_read() {
  local folder="$1/environments/$2"
  branding_file=""
  if branding_active "$folder/branding.env"; then
    branding_file="$folder/branding.env"
    branding_read "$branding_file"
  fi
  mailboxes_json="[]"
  [ ! -f "$folder/mail.env" ] || mail_read "$folder/mail.env" "${3:-1}"
}

has_module() { [[ " ${module_list[*]+"${module_list[*]}"} " == *" $1 "* ]]; }

# require_secrets: refuse a missing secret of the base or a chosen module, and any development value (REQ-026).
require_secrets() {
  local key needed="KEYCLOAK_ADMIN_USER KEYCLOAK_DB_PASSWORD KEYCLOAK_ADMIN_PASSWORD FRAPPE_DB_ROOT_PASSWORD FRAPPE_ADMIN_PASSWORD
    FRAPPE_CLIENT_SECRET NEXTCLOUD_CLIENT_SECRET"
  ! has_module nextcloud || needed="$needed NEXTCLOUD_ADMIN_USER NEXTCLOUD_DB_PASSWORD NEXTCLOUD_DB_ROOT_PASSWORD NEXTCLOUD_ADMIN_PASSWORD"
  ! has_module eurooffice || needed="$needed EUROOFFICE_JWT_SECRET"
  for key in $needed $extra_secret_keys; do
    [ -n "${!key:-}" ] || die "the secret $key is missing (REQ-112)"
    [[ "${!key}" != *$'\n'* ]] || die "the secret $key holds a line break"
    ! is_dev_value "${!key}" || die "$key has a development value, a customer system refuses it (REQ-026)"
  done
}

# render_env <realm-file> <stylesheet>: print the env file of the customer system from the shared configuration (name,
# module_list, apps, shared_lines), the secrets (variables of their names, extra_secret_keys besides the generated ones), the
# mailboxes (mail_lines) and the look (branding_file). The two paths name the files on the system that reads the env file.
render_env() {
  local realm_file="$1" css_file="$2" key nextcloud_lines="" eurooffice_lines="" extra_lines="" branding_lines=""
  # The secrets and settings of a module only when it is chosen (REQ-109).
  ! has_module nextcloud || nextcloud_lines="NEXTCLOUD_ADMIN_USER=$NEXTCLOUD_ADMIN_USER
NEXTCLOUD_DB_PASSWORD=$NEXTCLOUD_DB_PASSWORD
NEXTCLOUD_DB_ROOT_PASSWORD=$NEXTCLOUD_DB_ROOT_PASSWORD
NEXTCLOUD_ADMIN_PASSWORD=$NEXTCLOUD_ADMIN_PASSWORD
NEXTCLOUD_CLIENT_SECRET=$NEXTCLOUD_CLIENT_SECRET"
  ! has_module eurooffice || eurooffice_lines="EUROOFFICE_JWT_SECRET=$EUROOFFICE_JWT_SECRET"
  for key in $extra_secret_keys; do extra_lines="$extra_lines$key=${!key}"$'\n'; done
  [ -z "$branding_file" ] || branding_lines="BRANDING_CSS=$css_file
BRAND_NAME=$BRAND_NAME
BRAND_PRIMARY=$BRAND_PRIMARY
BRAND_BACKGROUND=$BRAND_BACKGROUND"
  cat <<EOF
${env_header}
# The base and the chosen modules (REQ-109).
COMPOSE_FILE=$(compose_files ${module_list[@]+"${module_list[@]}"})
KEYCLOAK_ADMIN_USER=$KEYCLOAK_ADMIN_USER
KEYCLOAK_DB_PASSWORD=$KEYCLOAK_DB_PASSWORD
KEYCLOAK_ADMIN_PASSWORD=$KEYCLOAK_ADMIN_PASSWORD
FRAPPE_DB_ROOT_PASSWORD=$FRAPPE_DB_ROOT_PASSWORD
FRAPPE_ADMIN_PASSWORD=$FRAPPE_ADMIN_PASSWORD
FRAPPE_CLIENT_SECRET=$FRAPPE_CLIENT_SECRET
${nextcloud_lines}
${eurooffice_lines}
KEYCLOAK_REALM_FILE=$realm_file
COMPASS_TEST_USERS=0
${shared_lines}${extra_lines}COMPASS_RESTART=unless-stopped
# The product apps of the Frappe site (REQ-110); empty means all. An app taken off the list stays on the site.
COMPASS_APPS='${apps}'
${mail_lines}
${branding_lines}
EOF
}

# render_realm: print the realm of the customer: the realm of the product (it holds no test user and no dev-cli client,
# REQ-093), with the secrets of this customer and its name (REQ-026). The admin of the realm master comes from
# KEYCLOAK_ADMIN_USER and KEYCLOAK_ADMIN_PASSWORD. Brute-force lockout and a password policy of 12 characters apply to customer
# realms only (REQ-067). So do login events and admin events, kept 90 days (REQ-094).
render_realm() {
  local realm
  realm="$(jq \
    --arg name "$name" \
    --arg nextcloud "$NEXTCLOUD_CLIENT_SECRET" \
    --arg frappe "$FRAPPE_CLIENT_SECRET" \
    --arg display "${BRAND_NAME:-COMPASS ($name)}" \
    --argjson mail "$mail_json" \
    '.displayName = $display | .displayNameHtml = $display
    | (if $mail == null then . else .smtpServer = $mail end)
    | .bruteForceProtected = true | .passwordPolicy = "length(12)"
    | .eventsEnabled = true | .eventsExpiration = 7776000 | .adminEventsEnabled = true | .adminEventsDetailsEnabled = true
    | (.clients[] | select(.clientId == "nextcloud") | .secret) = $nextcloud
    | (.clients[] | select(.clientId == "frappe") | .secret) = $frappe' \
    "$root/keycloak/realm-libertalia.json")"
  ! grep -q '"dev-' <<<"$realm" || die "the realm holds a development value, a customer system refuses it (REQ-026)"
  printf '%s\n' "$realm"
}

# write_branding <directory> <name>: the look of the customer of the env-file form (REQ-036): the stylesheet of the sign-in,
# copies of logo and favicon, and a branding file for branding/apply.sh (Nextcloud takes logo and favicon after the start).
write_branding() {
  local dir="$1" customer="$2" logo_copy="" favicon_copy=""
  css_file="$dir/branding-$customer.css"
  branding_render_css >"$css_file"
  [ -z "$branding_logo" ] || { logo_copy="$dir/brand-logo.${branding_logo##*.}"; cp "$branding_logo" "$logo_copy"; }
  [ -z "$branding_favicon" ] || { favicon_copy="$dir/brand-favicon.${branding_favicon##*.}"; cp "$branding_favicon" "$favicon_copy"; }
  branding_env="$dir/branding-$customer.env"
  printf '%s\n' "BRAND_NAME=$BRAND_NAME" "BRAND_PRIMARY=$BRAND_PRIMARY" "BRAND_PRIMARY_TEXT=$BRAND_PRIMARY_TEXT" \
    "BRAND_BACKGROUND=$BRAND_BACKGROUND" "BRAND_LOGO=$logo_copy" "BRAND_FAVICON=$favicon_copy" >"$branding_env"
}

# import_branding <directory> <environment>: write environments/<environment>/branding.env from the --branding file that
# branding_read read, with copies of its images next to it (logo, login-logo, favicon), so it is edited there from now on.
import_branding() {
  local folder="$1/environments/$2" line key BRAND_LOGO="" BRAND_LOGIN_LOGO="$BRAND_LOGIN_LOGO" BRAND_FAVICON=""
  [ -z "$branding_logo" ] || { BRAND_LOGO="logo.${branding_logo##*.}"; cp "$branding_logo" "$folder/$BRAND_LOGO"; }
  # branding_read gives the login logo the logo when it is unset: copy it only when the file names one of its own.
  [ -z "$BRAND_LOGIN_LOGO" ] || { BRAND_LOGIN_LOGO="login-logo.${branding_login_logo##*.}"; cp "$branding_login_logo" "$folder/$BRAND_LOGIN_LOGO"; }
  [ -z "$branding_favicon" ] || { BRAND_FAVICON="favicon.${branding_favicon##*.}"; cp "$branding_favicon" "$folder/$BRAND_FAVICON"; }
  while IFS= read -r line; do
    case "$line" in BRAND_*=*) key="${line%%=*}"; echo "$key=${!key}" ;; *) echo "$line" ;; esac
  done < <(fill_template branding.env "$2") >"$folder/branding.env"
}

refuse_inside_product() { # refuse_inside_product <directory>: a secret of a customer never goes into the product (REQ-026)
  case "$(cd "$1" && pwd -P)/" in
    "$(cd "$root" && pwd -P)"/*) die "the target directory is inside the repository: $1" ;;
  esac
}

# --- the customer repository (REQ-112) ---

vault_file() { echo "$1/environments/$2/group_vars/all/vault.yml"; } # vault_file <directory> <environment>

environment_check() { [[ " $environments " == *" $1 "* ]] || die "unknown environment: $1 (the environments are: $environments)"; }

# vault_source <environment>: where ansible-vault reads the password of the environment: the --vault-id given for it, else a prompt.
vault_source() {
  local id
  for id in ${vault_ids[@]+"${vault_ids[@]}"}; do
    [ "${id%%@*}" != "$1" ] || { echo "$id"; return 0; }
  done
  echo "$1@prompt"
}

# write_vault <directory> <environment>: encrypt the secrets of the environment (the generated ones, the extra_secret_keys and the
# mailbox passwords in vault_<PREFIX>_PASSWORD) with the vault ID of the environment into its vault file. The plain text goes to
# ansible-vault on stdin only, never into a file.
write_vault() {
  local dir="$1" environment="$2" key value file
  file="$(vault_file "$dir" "$environment")"
  mkdir -p "$(dirname "$file")"
  {
    echo "# Secrets of the environment $environment of the customer $name (REQ-112), encrypted with the vault ID $environment."
    echo "# Show or change: ansible-vault view|edit --vault-id $environment@<password file or script> <this file>"
    echo "compass_secrets:"
    for key in $generated_keys $extra_secret_keys $(mailbox_password_keys); do
      if is_mailbox_password_key "$key"; then value="vault_$key"; value="${!value:-}"; else value="${!key:-}"; fi
      [ -n "$value" ] || continue
      [[ "$value" != *[\'$'\n']* ]] || die "the secret $key holds a quote or a line break"
      echo "  $key: '$value'"
    done
  } | ansible-vault encrypt --vault-id "$(vault_source "$environment")" --encrypt-vault-id "$environment" --output "$file" 2>/dev/null ||
    die "ansible-vault could not encrypt $file with the password of $(vault_source "$environment" | sed 's/^[a-z]*@//')"
  echo "written: $file (vault ID $environment)"
}

# vault_secrets <directory> <environment>: print the decrypted secrets of the environment as KEY=value lines, into memory only.
vault_secrets() {
  local plain
  plain="$(ansible-vault view --vault-id "$(vault_source "$2")" "$(vault_file "$1" "$2")" 2>/dev/null)" ||
    die "$(vault_file "$1" "$2"): the vault password of $2 does not decrypt it"
  sed -n "s/^  \([A-Z][A-Z0-9_]*\): '\(.*\)'\$/\1=\2/p" <<<"$plain"
}

# mail_split <file> <environment directory>: write the mail file without its passwords into the environment and keep the
# passwords in vault_<PREFIX>_PASSWORD for its vault. mail_read checked the file before.
mail_split() {
  local file="$1" target="$2/mail.env" key value
  for key in $(mailbox_password_keys); do
    value="$(sed -n "s/^$key=//p" "$file" | tail -n 1)"
    printf -v "vault_$key" '%s' "$value"
  done
  grep -vE "^($(mailbox_password_keys | sed 's/ *$//; s/ /|/g'))=" "$file" >"$target" || true
  echo "written: $target (its passwords are in the vault)"
}

# old_secrets <env-file>: set the secrets of an env file from before REQ-112 and, for the secret of the client nextcloud, its realm.
# A secret of a module the customer did not choose was never written: it gets a new value, which no service uses yet.
old_secrets() {
  local file="$1" key value realm line
  generate_secrets
  for key in $generated_keys; do
    value="$(sed -n "s/^$key=//p" "$file" | tail -n 1)"
    [ -z "$value" ] || printf -v "$key" '%s' "$value"
  done
  realm="$(sed -n 's/^KEYCLOAK_REALM_FILE=//p' "$file")"
  if ! grep -q '^NEXTCLOUD_CLIENT_SECRET=.' "$file"; then
    [ -f "$realm" ] || die "$file: the realm $realm holds the secret of the client nextcloud, but it is missing"
    NEXTCLOUD_CLIENT_SECRET="$(jq -r '.clients[] | select(.clientId == "nextcloud") | .secret' "$realm")"
  fi
  # The other secrets of the file (for example the keys of an S3 backup target, REQ-072).
  extra_secret_keys=""
  while IFS= read -r line; do
    [[ "$line" =~ ^([A-Z][A-Z0-9_]*)=(.*)$ ]] || continue
    key="${BASH_REMATCH[1]}" value="${BASH_REMATCH[2]}"
    is_secret_key "$key" || continue
    [[ " $generated_keys " != *" $key "* ]] && ! is_mailbox_password_key "$key" && [[ "$key" != COMPASS_NOREPLY_* ]] || continue
    printf -v "$key" '%s' "$value"
    extra_secret_keys="$extra_secret_keys $key"
  done <"$file"
}

# old_settings <env-file>: print customer.env from the settings of an env file from before REQ-112: every line that is no secret
# and that setup.sh does not set itself, with COMPASS_APPS without quotes.
old_settings() {
  local line key
  while IFS= read -r line; do
    [[ "$line" =~ ^([A-Z][A-Z0-9_]*)=(.*)$ ]] || continue
    key="${BASH_REMATCH[1]}"
    ! is_secret_key "$key" || continue
    [[ " $derived_keys " != *" $key "* ]] && [[ "$key" != COMPASS_NOREPLY_* ]] || continue
    if [ "$key" = COMPASS_APPS ]; then line="${line//\'/}"; fi
    echo "$line"
  done <"$1"
}

# fill_template <file> <environment>: a file of customer/template with the name and the environment filled in.
fill_template() { sed -e "s/__NAME__/$name/g" -e "s/__ENVIRONMENT__/$2/g" "$root/customer/template/$1"; }

# ci_slots: print the folder of the slot tooling at the tag of customer/template/ci-slots.version: COMPASS_CI_SLOTS, else a clone
# of libertalia-eu/compass-ci-slots with the git credentials of the operator (the repository is private; only init --ci needs it).
ci_slots() {
  local tag folder
  tag="$(tr -d '[:space:]' <"$root/customer/template/ci-slots.version")"
  if [ -n "${COMPASS_CI_SLOTS:-}" ]; then
    folder="$COMPASS_CI_SLOTS"
  else
    folder="$(mktemp -d)/ci-slots"
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$tag" https://github.com/libertalia-eu/compass-ci-slots.git "$folder" >&2 ||
      die "could not clone compass-ci-slots $tag: --ci needs read access to the private repository libertalia-eu/compass-ci-slots (ask Libertalia) or COMPASS_CI_SLOTS=<checkout>; without --ci, init writes no CI"
  fi
  [ -x "$folder/generate-compose.sh" ] && [ -f "$folder/examples/forgejo/customer-image.yml" ] ||
    die "$folder is no checkout of compass-ci-slots $tag (generate-compose.sh, examples/forgejo/customer-image.yml)"
  echo "$folder"
}

# write_ci <directory>: with --ci, the CI of the customer image and its slot test (REQ-121, REQ-123): the slot tooling version of
# this release, its example workflow with the SSH URL of the repository as a variable of the repository, and the Compose file of
# the slot from customer.env. ci_slots_dir is the checkout of the slot tooling (ci_slots).
write_ci() {
  local dir="$1"
  fill_template ci-slots.version "" >"$dir/ci-slots.version"
  mkdir -p "$dir/.forgejo/workflows" "$dir/dev/coolify-ci"
  # shellcheck disable=SC2016 # the workflow reads the variable
  sed 's|^      SLOT_GIT_URL: .*|      SLOT_GIT_URL: ${{ vars.SLOT_GIT_URL }} # the SSH URL of this repository, for Coolify|' \
    "$ci_slots_dir/examples/forgejo/customer-image.yml" >"$dir/.forgejo/workflows/customer-image.yml"
  (cd "$dir" && "$ci_slots_dir/generate-compose.sh" --customer customer.env dev/coolify-ci/docker-compose.yaml >/dev/null)
}

# check_repository <directory>: refuse a secret that is not encrypted with Ansible Vault and the vault ID of its environment, and
# any development value (REQ-026, REQ-112). With a --vault-id the vault of that environment is decrypted into memory and checked.
# The look and the mailboxes of each environment are checked as setup.sh render reads them (issue #46); with a --vault-id a
# mailbox also needs its password in the vault of the environment.
check_repository() {
  local dir="$1" environment file key value passwords
  shared_read "$dir"
  for environment in $environments; do
    file="$(vault_file "$dir" "$environment")"
    [ -f "$file" ] || die "$file is missing: customer/setup.sh secrets $dir $environment writes it"
    [ "$(head -n 1 "$file")" = "\$ANSIBLE_VAULT;1.2;AES256;$environment" ] ||
      die "$file is not encrypted with Ansible Vault and the vault ID $environment (REQ-112)"
    while IFS= read -r file; do
      case "$file" in "$(vault_file "$dir" "$environment")" | *.png) ;; *) refuse_plain_secrets "$file" ;; esac
    done < <(find "$dir/environments/$environment" -type f)
  done
  for environment in $environments; do
    for key in $(mailbox_password_keys); do unset "vault_$key"; done
    passwords=0
    if [[ "$(vault_source "$environment")" != *@prompt ]]; then
      passwords=1
      while IFS='=' read -r key value; do
        ! is_dev_value "$value" || die "$(vault_file "$dir" "$environment"): $key has a development value, a customer system refuses it (REQ-026)"
        ! is_mailbox_password_key "$key" || printf -v "vault_$key" '%s' "$value"
      done < <(vault_secrets "$dir" "$environment")
    fi
    environment_read "$dir" "$environment" "$passwords"
  done
}

# --- the command line ---

# -h or --help prints the usage at the top of this file.
case "${1:-}" in -h | --help) sed -n "2,/^set -euo pipefail/{/^set /d;s/^# \{0,1\}//;p;}" "${BASH_SOURCE[0]}"; exit 0 ;; esac

# --branding <file>, --mail <file>, --rag, --apps, --modules and the options of init and --check may stand anywhere.
branding_file="" mail_file="" rag=0 apps="" modules="$default_modules" modules_given=0 apps_given=0 registry="" release="" from="" ci=0
vault_ids=() positional=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --branding) branding_file="${2:?--branding needs a file}"; shift 2 ;;
    --mail) mail_file="${2:?--mail needs a file}"; shift 2 ;;
    --rag) rag=1; shift ;;
    --ci) ci=1; shift ;;
    --apps) apps="${2:?--apps needs a list of apps}"; apps_given=1; shift 2 ;;
    --modules) modules="${2?--modules needs a list of modules}"; modules_given=1; shift 2 ;;
    --registry) registry="${2:?--registry needs a registry}"; shift 2 ;;
    --release) release="${2:?--release needs a tag}"; shift 2 ;;
    --from) from="${2:?--from needs an env file}"; shift 2 ;;
    --vault-id) vault_ids+=("${2:?--vault-id needs <environment>@<source>}"); shift 2 ;;
    *) positional+=("$1"); shift ;;
  esac
done
set -- ${positional[@]+"${positional[@]}"}
command="env-file"
case "${1:-}" in init | secrets | secret | migrate | render | update | --check) command="$1"; shift ;; esac
for id in ${vault_ids[@]+"${vault_ids[@]}"}; do environment_check "${id%%@*}"; done

if [ "$command" = --check ]; then
  target="${1:?usage: customer/setup.sh --check <env-file>|<directory> [--vault-id <environment>@<source>]...}"
  if [ -d "$target" ]; then
    # shellcheck source=branding/lib.sh
    source "$root/branding/lib.sh"
    check_repository "$target"
  else
    check_env_file "$target"
  fi
  exit 0
fi

# shellcheck source=branding/lib.sh
source "$root/branding/lib.sh"

if [ "$command" = render ]; then
  usage="usage: customer/setup.sh render <directory> <environment> env|realm <config-dir>"
  dir="${1:?$usage}" environment="${2:?$usage}" part="${3:?$usage}" config_dir="${4:?$usage}"
  environment_check "$environment"
  shared_read "$dir"
  if [ "$part" = css ]; then # the look needs no secret
    environment_read "$dir" "$environment" 0
    [ -n "$branding_file" ] || die "environments/$environment/branding.env sets no value: $environment has the default look"
    branding_render_css
    exit 0
  fi
  # The secrets come from the environment of the process: the vault that Ansible decrypted (REQ-112).
  key_list='^[A-Z0-9_ ]+$'
  [[ "${COMPASS_SECRET_KEYS:-}" =~ $key_list ]] || die "COMPASS_SECRET_KEYS names no secrets: run the playbook with the vault of $environment"
  extra_secret_keys=""
  for key in $COMPASS_SECRET_KEYS; do
    if is_mailbox_password_key "$key"; then
      printf -v "vault_$key" '%s' "${!key:-}"
    elif [[ " $generated_keys " != *" $key "* ]]; then
      extra_secret_keys="$extra_secret_keys $key"
    fi
  done
  require_secrets
  environment_read "$dir" "$environment"
  mail_lines_and_json
  env_header="# Configuration of the customer system \"$name\", environment $environment (REQ-026, REQ-112), written by Ansible from
# customer.env and the vault of the customer repository: change it there, not here."
  case "$part" in
    env) render_env "$config_dir/realm-libertalia.json" "$config_dir/branding/branding.css" ;;
    realm) render_realm ;;
    *) die "render prints env, realm or css, not $part" ;;
  esac
  exit 0
fi

if [ "$command" = secrets ]; then
  usage="usage: customer/setup.sh secrets <directory> <environment> [--vault-id <environment>@<source>] [--mail <file>]"
  dir="${1:?$usage}" environment="${2:?$usage}"
  environment_check "$environment"
  command -v ansible-vault >/dev/null || die "ansible-vault is missing (it comes with Ansible)"
  shared_read "$dir"
  if [ -n "$mail_file" ]; then
    mail_read "$mail_file"
    mail_split "$mail_file" "$dir/environments/$environment"
  else
    environment_read "$dir" "$environment" 0
  fi
  extra_secret_keys=""
  generate_secrets
  write_vault "$dir" "$environment"
  echo "The secrets of $environment are new: a running system keeps its old ones until they change in it (docs/operator.md)."
  [ -n "$mail_file" ] || jq -r --arg dir "$dir" --arg environment "$environment" \
    '.[] | "next:    compass/customer/setup.sh secret set \($dir) \($environment) \(.prefix)_PASSWORD"' <<<"$mailboxes_json"
  exit 0
fi

if [ "$command" = secret ]; then
  usage="usage: customer/setup.sh secret set <directory> <environment> <KEY> [--vault-id <environment>@<source>]"
  [ "${1:-}" = set ] || die "$usage"
  dir="${2:?$usage}" environment="${3:?$usage}" key="${4:?$usage}"
  environment_check "$environment"
  command -v ansible-vault >/dev/null || die "ansible-vault is missing (it comes with Ansible)"
  shared_read "$dir"
  [ "$key" = compass_registry_token ] || { [[ "$key" =~ ^[A-Z][A-Z0-9_]*$ ]] && is_secret_key "$key"; } ||
    die "$key is no secret: compass_registry_token, or a key in capitals that ends with PASSWORD, SECRET, TOKEN, _KEY or _KEY_ID"
  # The value comes from the terminal without echo, or from stdin; never from the command line, which the shell history keeps.
  value=""
  if [ -t 0 ]; then
    read -rsp "$key of $environment (no echo): " value || true
    echo >&2
  else
    IFS= read -r value || true
  fi
  [ -n "$value" ] || die "$key: the value is empty"
  [[ "$value" != *[\$\"\'\\]* ]] || die "$key: the value holds a character that compose or the realm would change: \$ \" ' \\"
  file="$(vault_file "$dir" "$environment")"
  plain="$(ansible-vault view --vault-id "$(vault_source "$environment")" "$file" 2>/dev/null)" ||
    die "$file: the vault password of $environment does not decrypt it"
  grep -qx 'compass_secrets:' <<<"$plain" || die "$file has no compass_secrets"
  # The secrets of the services are in compass_secrets; the token of the registry stands outside it, as the role reads it.
  new=""
  while IFS= read -r line; do
    case "$line" in "  $key:"* | "$key:"*) continue ;; esac
    new="$new$line"$'\n'
    [ "$line" != "compass_secrets:" ] || [ "$key" = compass_registry_token ] || new="$new  $key: '$value'"$'\n'
  done <<<"$plain"
  [ "$key" != compass_registry_token ] || new="$new$key: '$value'"$'\n'
  umask 077
  staged="$(mktemp -d)"
  trap 'rm -rf "$staged"' EXIT
  printf '%s' "$new" | ansible-vault encrypt --vault-id "$(vault_source "$environment")" --encrypt-vault-id "$environment" \
    --output "$staged/vault.yml" 2>/dev/null || die "ansible-vault could not encrypt $file"
  mv "$staged/vault.yml" "$file"
  echo "written: $file ($key)"
  exit 0
fi

if [ "$command" = migrate ]; then
  usage="usage: customer/setup.sh migrate <directory>"
  dir="${1:?$usage}"
  [ -f "$dir/customer.env" ] && [ -f "$dir/customer-image.json" ] || die "$dir is no customer repository: customer.env or customer-image.json is missing"
  name="$(jq -r '.customer // ""' "$dir/customer-image.json")"
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "$dir/customer-image.json: customer is a label of [a-z0-9-]: $name"
  # Every check before the first write. branding/ held only what init and update wrote; another file there stops the migration.
  old="$dir/branding/branding-$name.env"
  if [ -d "$dir/branding" ]; then
    others="$(find "$dir/branding" -type f ! -name "branding-$name.env" ! -name "branding-$name.css" ! -name 'brand-logo.*' ! -name 'brand-favicon.*')"
    [ -z "$others" ] || die "$dir/branding holds files that init did not write; move them out first: $(tr '\n' ' ' <<<"$others")"
  fi
  [ ! -f "$old" ] || branding_read "$old"
  for environment in $environments; do
    [ -f "$dir/environments/$environment/inventory.yml" ] || die "$dir/environments/$environment/inventory.yml is missing"
    ! grep -qE '^[[:space:]]*compass_customer_branding_env:' "$dir/environments/$environment/inventory.yml" || [ -f "$old" ] ||
      die "$dir/environments/$environment/inventory.yml turns on the look, but $old is missing"
  done
  # The vaults stay as they are: every secret, the mailbox passwords included, keeps its place.
  changed=0
  for environment in $environments; do
    folder="$dir/environments/$environment"
    if [ ! -f "$folder/branding.env" ]; then
      if [ -f "$old" ] && grep -qE '^[[:space:]]*compass_customer_branding_env:' "$folder/inventory.yml"; then
        import_branding "$dir" "$environment"
      else
        fill_template branding.env "$environment" >"$folder/branding.env"
      fi
      echo "written: $folder/branding.env"
      changed=1
    fi
    if [ ! -f "$folder/mail.env" ]; then
      fill_template mail.env "$environment" >"$folder/mail.env"
      echo "written: $folder/mail.env"
      changed=1
    fi
    if grep -q compass_customer_branding_env "$folder/inventory.yml"; then
      sed -i.orig -e '/compass_customer_branding_env/d' -e '/^ *# The look of the customer, from customer\/setup.sh init --branding:$/d' "$folder/inventory.yml"
      rm "$folder/inventory.yml.orig"
      echo "written: $folder/inventory.yml (without compass_customer_branding_env)"
      changed=1
    fi
  done
  if [ -d "$dir/branding" ]; then
    rm -r "$dir/branding"
    echo "removed: $dir/branding (the look is in environments/<environment>/branding.env now)"
    changed=1
  fi
  # The lines of the template .gitignore that the repository lacks, for example the vault password files *.pass.
  while IFS= read -r line; do
    case "$line" in "" | "#"*) continue ;; esac
    ! grep -qxF -- "$line" "$dir/.gitignore" 2>/dev/null || continue
    echo "$line" >>"$dir/.gitignore"
    echo "written: $dir/.gitignore ($line)"
    changed=1
  done <"$root/customer/template/.gitignore"
  [ "$changed" = 1 ] || echo "nothing to migrate: $dir has the layout per environment"
  check_repository "$dir"
  echo "next:    review with git status, compare README.md with compass/customer/template/README.md, and commit"
  exit 0
fi

if [ "$command" = update ]; then
  usage="usage: customer/setup.sh update <directory> [--modules \"<module> ...\"] [--rag] [--apps \"<app> ...\"] [--mail <file>] [--branding <file>] [--ci] [--vault-id <environment>@<source>]..."
  dir="${1:?$usage}"
  [ "$modules_given$rag$apps_given$ci" != 0000 ] || [ -n "$mail_file$branding_file" ] || die "update changes nothing without an option: $usage"
  [ -z "$from$registry$release" ] || die "--from, --registry and --release belong to init"
  command -v ansible-vault >/dev/null || die "ansible-vault is missing (it comes with Ansible)"
  # --ci adds the CI to a repository without it, or writes it again for the slot tooling of this release.
  if [ "$ci" = 1 ]; then
    command -v docker >/dev/null || die "docker is missing (update --ci writes the Compose file of the slot test with it)"
    ci_slots_dir="$(ci_slots)"
  fi
  # The options, before shared_read sets the values of the repository.
  given_modules="$modules" given_apps="$apps" given_branding="$branding_file"
  shared_read "$dir"
  before=" ${module_list[*]+"${module_list[*]}"} "
  # Every check comes before the first write: a bad option changes nothing (REQ-128).
  if [ "$modules_given$rag" != 00 ]; then
    if [ "$modules_given" = 1 ]; then read -ra wanted <<<"$given_modules"; else wanted=(${module_list[@]+"${module_list[@]}"}); fi
    [ "$rag" = 0 ] || wanted+=(compass-rag)
    modules_check ${wanted[@]+"${wanted[@]}"}
    module_list=() # in the order of known_modules, so the same choice gives the same COMPOSE_FILE
    for module in $known_modules; do [[ " ${wanted[*]+"${wanted[*]}"} " != *" $module "* ]] || module_list+=("$module"); done
  fi
  if [ "$apps_given" = 1 ]; then
    read -ra app_list <<<"$given_apps"
    apps_check ${app_list[@]+"${app_list[@]}"}
    apps="${app_list[*]+"${app_list[*]}"}"
    erpnext_check "$dir/customer.env" "$apps" "$(sed -n 's/^COMPASS_CHART_OF_ACCOUNTS=//p' <<<"$shared_lines" | tr -d "'\"")"
  fi
  [ -z "$given_branding" ] || branding_read "$given_branding"
  [ -z "$mail_file" ] || mail_read "$mail_file"
  # The vaults to change: each one with a --vault-id, and production for the mailbox passwords. Each new vault is complete in
  # memory before the first file is written: the vault of an environment gets the generated secrets it lacks and, in production,
  # the mailbox passwords of --mail; every other line of it stays (REQ-128).
  ids=(${vault_ids[@]+"${vault_ids[@]}"})
  [ -z "$mail_file" ] || [[ " ${ids[*]+"${ids[*]}"} " == *" production@"* ]] || ids+=("$(vault_source production)")
  umask 077
  staged="$(mktemp -d)"
  trap 'rm -rf "$staged"' EXIT
  [ -z "$mail_file" ] || mail_split "$mail_file" "$staged" >/dev/null
  generate_secrets
  notes=()
  for i in ${ids[@]+"${!ids[@]}"}; do
    id="${ids[$i]}" environment="${ids[$i]%%@*}" file="$(vault_file "$dir" "${ids[$i]%%@*}")"
    plain="$(ansible-vault view --vault-id "$id" "$file" 2>/dev/null)" || die "$file: the vault password of $environment does not decrypt it"
    grep -qx 'compass_secrets:' <<<"$plain" || die "$file has no compass_secrets"
    drop="" add="" added=""
    for key in $generated_keys; do
      grep -qE "^  $key: '.+'$" <<<"$plain" || { add="$add  $key: '${!key}'"$'\n'; added="$added $key"; }
    done
    if [ -n "$mail_file" ] && [ "$environment" = production ]; then
      drop="$(mailbox_password_keys)"
      for key in $drop; do
        value="vault_$key"; value="${!value:-}"
        # Only a mailbox with an address keeps a password.
        jq -e --arg prefix "${key%_PASSWORD}" 'any(.[]; .prefix == $prefix)' <<<"$mailboxes_json" >/dev/null || continue
        [ -z "$value" ] || add="$add  $key: '$value'"$'\n'
      done
    fi
    notes[i]=""
    [ -n "$add$drop" ] || continue
    new=""
    while IFS= read -r line; do
      if [[ "$line" =~ ^\ \ ([A-Z][A-Z0-9_]*): ]] && [[ " $drop " == *" ${BASH_REMATCH[1]} "* ]]; then continue; fi
      new="$new$line"$'\n'
      [ "$line" != "compass_secrets:" ] || new="$new$add"
    done <<<"$plain"
    grep -qx 'compass_secrets:' <<<"$new" || die "$file: the new vault lost compass_secrets"
    printf '%s' "$new" | ansible-vault encrypt --vault-id "$id" --encrypt-vault-id "$environment" --output "$staged/vault-$i.yml" 2>/dev/null ||
      die "ansible-vault could not encrypt $file"
    notes[i]="written: $file${added:+ (added:$added)}${drop:+ (mailbox passwords)}"
  done
  # Now every write: nothing above failed.
  for i in ${ids[@]+"${!ids[@]}"}; do
    [ -n "${notes[i]}" ] || continue
    mv "$staged/vault-$i.yml" "$(vault_file "$dir" "${ids[$i]%%@*}")"
    echo "${notes[i]}"
  done
  if [ -n "$mail_file" ]; then
    mv "$staged/mail.env" "$dir/environments/production/mail.env"
    echo "written: $dir/environments/production/mail.env (its passwords are in the vault)"
  fi
  [ "${#ids[@]}" -gt 0 ] || echo "warning: no --vault-id: the vaults are not checked for the secrets of the modules" >&2
  if [ "$modules_given$rag" != 00 ]; then
    sed -i.orig "s/^COMPOSE_FILE=.*/COMPOSE_FILE=$(compose_files ${module_list[@]+"${module_list[@]}"})/" "$dir/customer.env"
    rm "$dir/customer.env.orig"
    echo "written: $dir/customer.env (COMPOSE_FILE=$(compose_files ${module_list[@]+"${module_list[@]}"}))"
  fi
  if [ "$apps_given" = 1 ]; then
    sed -i.orig "s/^COMPASS_APPS=.*/COMPASS_APPS=$apps/" "$dir/customer.env"
    rm "$dir/customer.env.orig"
    echo "written: $dir/customer.env (COMPASS_APPS=$apps)"
  fi
  if [ -n "$given_branding" ]; then
    for environment in $environments; do
      import_branding "$dir" "$environment"
      echo "written: $dir/environments/$environment/branding.env"
    done
  fi
  if [ "$ci" = 1 ]; then
    write_ci "$dir"
    echo "written: $dir/.forgejo/workflows/customer-image.yml, $dir/dev/coolify-ci/docker-compose.yaml, $dir/ci-slots.version"
  fi
  check_repository "$dir"
  echo "next:"
  [[ "$before" == *" nextcloud "* ]] || ! has_module nextcloud || echo "  DNS: cloud.<host suffix> to the server"
  [[ "$before" == *" eurooffice "* ]] || ! has_module eurooffice || echo "  DNS: office.<host suffix> to the server"
  [ "$ci" = 1 ] || [ "$modules_given$rag$apps_given" = 000 ] || [ ! -d "$dir/.forgejo" ] || echo "  CI: ci-slots/generate-compose.sh --customer customer.env dev/coolify-ci/docker-compose.yaml"
  [ "$ci" = 0 ] || echo "  CI: set the secrets and variables of README.md on Forgejo"
  echo "  commit, then deploy: ansible-playbook -i environments/<environment>/inventory.yml compass/ansible/site.yml (docs/operator.md)"
  exit 0
fi

usage="usage: customer/setup.sh <name> [<directory>] [--branding <file>] [--mail <file>] [--rag] [--apps \"<app> ...\"] [--modules \"<module> ...\"]"
[ "$command" != init ] || usage="usage: customer/setup.sh init <name> <directory> [--registry <registry>] [--release <tag>] [--vault-id <environment>@<source>]... [--modules ...] [--apps ...] [--rag] [--branding <file>] [--mail <file>] [--from <env-file>] [--ci]"
name="${1:?$usage}"
# The name names the customer in file names and in the realm; keep it a DNS label.
[[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "the name is a label of [a-z0-9-]: $name"
shared_lines=""
if [ -n "$from" ]; then
  [ "$command" = init ] || die "--from belongs to init"
  [ "$modules_given$apps_given$rag" = 000 ] || die "--from takes the modules and apps of $from: leave out --modules, --apps and --rag"
  check_env_file "$from"
  modules="$(modules_of "$from" "$(sed -n 's/^COMPOSE_FILE=//p' "$from")" | tr '\n' ' ')"
  apps="$(sed -n "s/^COMPASS_APPS=//p" "$from" | tr -d "'")"
  ! grep -q "^COMPASS_MAILBOXES='\[" "$from" || [ -n "$mail_file" ] || die "$from has mailboxes: give their mail file with --mail"
  ! grep -q '^BRANDING_CSS=.' "$from" || [ -n "$branding_file" ] || die "$from has a look: give its branding file with --branding"
fi
read -ra app_list <<<"$apps"
apps_check ${app_list[@]+"${app_list[@]}"}
apps="${app_list[*]+"${app_list[*]}"}" # one space between the names
# The modules (REQ-109): --rag is the module compass-rag. An empty list is the base alone.
read -ra module_list <<<"$modules"
[ "$rag" = 0 ] || [[ " ${module_list[*]+"${module_list[*]}"} " == *" compass-rag "* ]] || module_list+=(compass-rag)
modules_check ${module_list[@]+"${module_list[@]}"}
# The look and the mailboxes of the customer are checked before anything is written: a bad value stops the setup (REQ-036).
[ -z "$branding_file" ] || branding_read "$branding_file"
[ -z "$mail_file" ] || mail_read "$mail_file"
umask 077 # the directory and the files carry secrets: only the owner reads them

if [ "$command" = init ]; then
  dir="${2:?$usage}"
  [ -z "$registry" ] || [[ "$registry" =~ ^[a-z0-9.-]+(:[0-9]+)?(/[a-z0-9._-]+)*$ ]] || die "--registry is the registry of the customer image, a host with an optional path, without https:// (got '$registry')"
  for tool in git ansible-vault; do command -v "$tool" >/dev/null || die "$tool is missing"; done
  [ "$ci" = 0 ] || command -v docker >/dev/null || die "docker is missing (init --ci writes the Compose file of the slot test with it)"
  release="${release:-$(git -C "$root" describe --tags --exact-match 2>/dev/null)}" || die "this checkout is at no release tag: give --release <tag>"
  git -C "$root" rev-parse -q --verify "$release^{commit}" >/dev/null || die "the product files know no release $release"
  # In place (issue #42): a folder that holds this checkout as compass/ becomes the customer repository around it.
  in_place=0
  if [ -d "$dir/compass" ] && [ "$(cd "$dir/compass" && pwd -P)" = "$(cd "$root" && pwd -P)" ]; then
    in_place=1
    [ "$(git -C "$root" rev-parse HEAD)" = "$(git -C "$root" rev-parse "$release^{commit}")" ] || die "this checkout is not at $release: check out $release or leave out --release"
    [ -z "$(git -C "$root" status --porcelain)" ] || die "this checkout has changes: the customer repository pins the release as it is"
  fi
  # Like git init, init refuses only the paths it writes itself (issue #50); every other file stays untouched and untracked.
  written="customer.env customer-image.json environments .gitignore .gitmodules README.md .git"
  [ "$in_place" = 1 ] || written="$written compass"
  [ "$ci" = 0 ] || written="$written ci-slots.version .forgejo/workflows/customer-image.yml dev/coolify-ci/docker-compose.yaml"
  conflicts=""
  for path in $written; do
    [ ! -e "$dir/$path" ] && [ ! -L "$dir/$path" ] || conflicts="$conflicts$dir/$path exists; init writes it"$'\n'
  done
  [ -z "$conflicts" ] || die "$(printf '%s' "$conflicts" | sed '2,$s/^/ERROR: /')"
  [ "$ci" = 0 ] || ci_slots_dir="$(ci_slots)"
  mkdir -p "$dir"
  refuse_inside_product "$dir"
  dir="$(cd "$dir" && pwd)"
  umask 022 # the repository holds no plain-text secret; git keeps the modes of its files
  # The pin of the release (REQ-093): the product files as a submodule at the tag. COMPASS_PRODUCT_URL replaces the public URL.
  product_url="${COMPASS_PRODUCT_URL:-https://github.com/libertalia-eu/compass}"
  git_options=()
  case "$product_url" in /*) git_options=(-c protocol.file.allow=always) ;; esac
  git init -q -b main "$dir"
  # git adds an existing repository at compass/ without a clone; absorbgitdirs moves its .git where a cloned submodule has it.
  git -C "$dir" ${git_options[@]+"${git_options[@]}"} submodule --quiet add "$product_url" compass
  if [ "$in_place" = 1 ]; then
    git -C "$dir" submodule --quiet absorbgitdirs
  else
    git -C "$dir/compass" -c advice.detachedHead=false checkout -q "$release"
  fi
  # The shared configuration: no secret, the same for every environment.
  for file in README.md .gitignore; do fill_template "$file" "" >"$dir/$file"; done
  {
    fill_template customer.env ""
    if [ -n "$from" ]; then
      old_settings "$from"
    else
      echo "COMPOSE_FILE=$(compose_files ${module_list[@]+"${module_list[@]}"})"
      echo "COMPASS_APPS=$apps"
      ! has_module backup || printf '%s\n' 'COMPASS_BACKUP_SCHEDULE="0 2 * * *"' COMPASS_BACKUP_TARGET=/backups COMPASS_BACKUP_KEEP=7
    fi
  } >"$dir/customer.env"
  jq -n --arg customer "$name" --arg registry "$registry" '{customer: $customer, registry: $registry, apps: []}' >"$dir/customer-image.json"
  # The environments (issue #46): an inventory, the mailboxes and the look each, edited in place, and the secrets of each in its
  # own vault. --branding goes to every environment, the mailboxes of --mail to production; the others get the template.
  for environment in $environments; do
    mkdir -p "$dir/environments/$environment"
    fill_template inventory.yml "$environment" >"$dir/environments/$environment/inventory.yml"
    if [ -n "$branding_file" ]; then
      import_branding "$dir" "$environment"
    else
      fill_template branding.env "$environment" >"$dir/environments/$environment/branding.env"
    fi
    for key in $(mailbox_password_keys); do unset "vault_$key"; done
    if [ "$environment" = production ] && [ -n "$mail_file" ]; then
      mail_split "$mail_file" "$dir/environments/$environment"
    else
      fill_template mail.env "$environment" >"$dir/environments/$environment/mail.env"
    fi
    extra_secret_keys=""
    if [ "$environment" = production ] && [ -n "$from" ]; then old_secrets "$from"; else generate_secrets; fi
    write_vault "$dir" "$environment"
  done
  # The password of local must not open production: refuse one password for both (REQ-112).
  if [[ "$(vault_source local)" != *@prompt ]] && [[ "$(vault_source production)" != *@prompt ]] &&
    ansible-vault view --vault-id "$(vault_source local)" "$(vault_file "$dir" production)" >/dev/null 2>&1; then
    die "the vault password of local decrypts production: choose another password for one of them and run customer/setup.sh secrets"
  fi
  [ "$ci" = 0 ] || write_ci "$dir"
  echo "written: the customer repository $name in $dir"
  echo "check:   customer/setup.sh --check $dir"
  echo "next:    fill in environments/<environment>/inventory.yml, mail.env and branding.env, and commit (compass/docs/operator.md)"
  exit 0
fi

dir="${2:-$HOME/.local/share/compass/customer-$name}"
env_file="$dir/compass-$name.env"
realm_file="$dir/realm-libertalia.json"
mkdir -p "$dir"
refuse_inside_product "$dir"
generate_secrets
extra_secret_keys=""
# Backups (REQ-072): other target (folder or s3://bucket/prefix, with the COMPASS_BACKUP_S3_* keys of the customer) and schedule:
# edit these lines, see docs/operator.md.
! has_module backup || shared_lines='COMPASS_BACKUP_SCHEDULE="0 2 * * *"
COMPASS_BACKUP_TARGET=/backups
COMPASS_BACKUP_KEEP=7
'
mail_lines_and_json
render_realm >"$realm_file"
css_file="" branding_env=""
[ -z "$branding_file" ] || write_branding "$dir" "$name"
env_header="# Configuration of the customer system \"$name\" (REQ-026), generated on $(date -u +%Y-%m-%d).
# Start and update: docker compose --env-file $env_file up -d --wait
# Check: customer/setup.sh --check $env_file"
render_env "$realm_file" "$css_file" >"$env_file"

echo "written: $env_file"
echo "written: $realm_file"
echo "check:   customer/setup.sh --check $env_file"
if [ -n "$branding_file" ]; then
  echo "written: $css_file (and $branding_env)"
  echo "after the start, logo and favicon of Nextcloud:"
  echo "         COMPOSE_ENV_FILE=$env_file BRANDING_NEXTCLOUD_ONLY=1 bash branding/apply.sh $branding_env"
fi
