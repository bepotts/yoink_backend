# Database users and roles

Login users authenticate to PostgreSQL. Permission roles group privileges and
are granted to those login users. The admin, migrator, and readonly roles created
by revision `0003` use `NOLOGIN`: they cannot authenticate and have no passwords.
The API continues to use its restricted runtime login.

## Permission roles

| Development role | Production role | Purpose |
| --- | --- | --- |
| `yoink_dev_admin` | `yoink_prod_admin` | Administer application objects and delegate migrator membership |
| `yoink_dev_migrator` | `yoink_prod_migrator` | Own application tables and sequences and apply schema changes |
| `yoink_dev_readonly` | `yoink_prod_readonly` | Read application tables without writing or changing the schema |

## Login users and connections

| Login user | Purpose | Connection setting |
| --- | --- | --- |
| `yoink_dev_runtime` | Development API requests | `DATABASE_DEV_URL` |
| `yoink_prod_runtime` | Production API requests | `DATABASE_PROD_URL` |
| Separately managed migration login | Receives the environment's migrator role | `DATABASE_DEV_MIGRATOR_URL` / `DATABASE_PROD_MIGRATOR_URL` |
| Bootstrap administrator | Creates roles and transfers ownership during initial provisioning | `DATABASE_DEV_ADMIN_URL` / `DATABASE_PROD_ADMIN_URL` |

Administrator and reporting logins are managed separately and receive admin or
readonly membership as needed. Revision `0003` creates permission roles only;
it does not create these login users.

`APP_ENV` selects `development` or `production`. Use separate databases and
passwords for the two environments. Within each environment, the runtime and
administrator URLs must point to the same host, port, and database.

## Runtime permissions

Migration `0002` configures the selected runtime user to:

- Connect to the selected database and use the `public` schema.
- Read and insert rows in `public.request_logs`.
- Use sequences in the `public` schema, including generating sequence values.
- Read and insert rows in future `public` tables created by the migration owner,
  and use that owner's future sequences through default privileges.

The configured runtime user cannot update or delete rows, create tables or
temporary tables, create databases or roles, or access Alembic's existing
`alembic_version` table. It must not own database objects, belong to other roles,
or have superuser, replication, or row-security bypass privileges. The migration
rejects an existing runtime role with those memberships, ownerships, or elevated
privileges.

These permissions describe the grants established by the migration. Additional
administrator grants can change what a user can do. The migration also revokes
database privileges from `PUBLIC` and public schema creation from `PUBLIC`, which
can affect other users sharing that database.

## Bootstrap administrator permissions

The migration administrator needs permission to create and alter the runtime
login, manage grants, and create or alter application schema objects. Alembic
uses this connection to apply migrations and maintain its version table.
Production migrations support an RDS administrator without PostgreSQL superuser
access; the exact administrator privileges depend on how the database was
provisioned.

## Admin, migrator, and readonly permissions

Revision `0003` creates three `NOLOGIN` permission roles per environment. They
have no passwords and cannot connect directly. Grant them to separately managed
login users to assign access:

| Capability | Admin | Migrator | Readonly |
| --- | --- | --- | --- |
| Grant database connection and schema usage to members | Yes | Yes | Yes |
| Read application tables | Yes | Yes | Yes |
| Insert, update, and delete rows | Yes | Yes | No |
| Create, alter, and drop application tables | Yes | Yes | No |
| Maintain `alembic_version` | Yes | Yes | No |
| Grant application object permissions | Yes | Yes, as object owner | No |
| Grant migrator membership | Yes | No | No |
| Create databases or roles; superuser access | No | No | No |

The migrator owns existing `public` tables, including `alembic_version`, and
sequences. Admin inherits migrator access and can delegate migrator membership;
members of either role are trusted with schema changes. Admin also has schema
`USAGE` and `CREATE` with grant options. Readonly receives `SELECT` on existing
application tables, excluding `alembic_version`.

Future tables created by the migrator automatically grant readonly `SELECT` and
runtime `SELECT, INSERT`; future sequences grant runtime `USAGE`. Use the
migration login for later migrations. Alembic automatically uses
`SET LOCAL ROLE` when the environment's migrator role exists, ensuring consistent
ownership and default grants. In a SQL client, run
`SET ROLE yoink_dev_migrator` or `SET ROLE yoink_prod_migrator` before creating
objects so these defaults apply.

The bootstrap administrator retains migrator membership to manage transferred
objects and finish the provisioning migration. Existing roles with any of the
three new names cause migration `0003` to fail rather than silently reuse their
permissions. Role creation, ownership transfers, and grants are transactional.

Docker passes migration connections only to the one-off `migrate` service; the API service receives its runtime URL.

## Credentials and maintenance

Keep credentials in ignored environment files or deployment secrets. Migration
`0002` takes the runtime password from the selected runtime URL when it runs.
Changing that URL afterward does not rotate the database password: an
administrator must rotate the login password and update the application
configuration together.

Revision `0003` requires no additional passwords. Use the existing bootstrap
administrator connection to create the roles and transfer table ownership:

```sh
make migrate-dev
make migrate-production
```

Assign roles to existing login users using a privileged administrator connection.
For example, replace these example login names with your actual users:

```sql
GRANT yoink_dev_admin TO development_admin_login;
GRANT yoink_dev_migrator TO development_migration_login;
GRANT yoink_dev_readonly TO development_reporting_login;

GRANT yoink_prod_admin TO production_admin_login;
GRANT yoink_prod_migrator TO production_migration_login;
GRANT yoink_prod_readonly TO production_reporting_login;
```

Grant only the access each login needs. The login receiving migrator or admin
membership must be allowed to `SET ROLE` to the migrator role. Keep runtime
logins separate from these memberships.

Set `DATABASE_DEV_MIGRATOR_URL` and `DATABASE_PROD_MIGRATOR_URL` to actual login
users granted the corresponding migrator role, with the same destination and TLS
options as their runtime URL. Do not use a `NOLOGIN` role as the URL username.
Alembic prefers this connection and falls back to `DATABASE_*_ADMIN_URL` when
it is empty. Passwords belong to login users, not permission roles.

The permissions and database-role migrations cannot be downgraded. Removing
roles requires explicit administrator action and ownership transfer for objects
owned by the migrator. Login credentials and role memberships are managed
separately.

See [Database migrations](../migrations/USAGE.md) for migration commands and
environment configuration.
