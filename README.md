# compass

The product files of COMPASS: the Docker Compose stack and everything a running system needs.

To set up a customer system, follow [docs/operator.md](docs/operator.md): from `git clone` to a deployed server, without
access to other repositories.
The people who work with a customer system find their guide in [docs/user.md](docs/user.md).

| Path | Content |
| --- | --- |
| `compose.yaml` | The base: Traefik, Keycloak, Frappe (CRM, Helpdesk, Raven) |
| `compose.nextcloud.yaml`, `compose.eurooffice.yaml`, `compose.backup.yaml`, `compose.compass-rag.yaml` | One file per module, chosen through `COMPOSE_FILE` after the base (Euro-Office needs Nextcloud) |
| `compose.customer.yaml` | Additions for a customer system (certificates, registry image) |
| `ansible/` | Playbook that installs a customer system on a server |
| `docs/operator.md` | The operator guide: set up, deploy and operate a customer system |
| `docs/user.md` | The user guide: sign in, the apps, the own account |
| `customer/` | `setup.sh init` creates the repository of one customer from `template/` (shared configuration, one vault per environment, optional CI workflow), `setup.sh update` changes its modules, apps, mailboxes and look; `setup.sh` also writes the env file, realm and branding of one customer; `combinations/` names the modules and apps of the reference combinations that CI tests |
| `keycloak/`, `nextcloud/`, `traefik/`, `frappe/` | Configuration of the services, the Frappe app list and the site setup |
| `frappe/customer-image.sh` | Builds the customer image: the product image plus the own apps of a customer, from private repositories |
| `branding/` | The look of a customer system |
| `backup/` | Backup and restore with local or S3 targets |
| `ci/` | Tag of the Frappe image from its inputs |

Every credential is a required variable without a default. Values come from an env file; `customer/setup.sh` writes one with generated secrets, and for a customer repository the Ansible role writes it on the server from the shared configuration and the vault.

Releases are tags (`vMAJOR.MINOR.PATCH`). Development, tests and the development stack live in a separate repository and pin a release.

The first release was cut from `libertalia-eu/COMPASS` at 6881fb32 with the file layout reorganised (the former `dev/<service>/` folders are top-level here).

## License

GNU Affero General Public License v3.0, see `LICENSE`.
